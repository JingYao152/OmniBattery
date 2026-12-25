//! Atomic on-disk cache (`idevice-cache.v1.json`) and three-tier lock-screen sleep-grace state
//! machine for Apple iOS / iPadOS (`usbmuxd`) and paired Apple Watch (`companion_proxy`) devices.
//!
//! # Concurrency & Crash-Safety Model
//! - [`IdeviceCacheStore`] is loaded synchronously during `ob_engine_create` for flicker-free cold
//!   start preheating and then moved exclusively into the single-threaded `idevice-worker` runtime.
//! - Disk flushes reuse the crate-internal atomic replacement helper (unique sibling `.tmp` file +
//!   `fsync` + `std::fs::rename`), guaranteeing crash-safe atomic replacement with zero partial
//!   JSON truncation.
//! - Missing files, malformed JSON, or unsupported schema versions silently degrade to an empty
//!   in-memory cache while keeping the configured backing path for subsequent atomic writes.
//!
//! # Three-Tier Sleep-Grace State Machine
//! When a cached Apple mobile device misses a `usbmuxd` sweep (for example because iOS entered
//! lock-screen mDNS Wi-Fi sleep):
//! 1. **Short-term sleep grace (`0..=1200s`)**: retains the last verified battery percentage with
//!    [`PresenceState::Asleep`] and `is_stale = false`. If `charging_state` was `Charging` or
//!    `Full` and more than [`WATCH_CHARGING_EXPIRY_SEC`] (`180s`) elapsed since
//!    `charging_confirmed_at_unix` (falling back to `last_updated_unix`), automatically degrades
//!    `charging_state` to [`ChargingState::Discharging`].
//! 2. **Extended offline staleness (`1201..=21600s`)**: retains the cached reading with
//!    [`PresenceState::Offline`], `is_stale = true`, and degrades any stale charging state to
//!    [`ChargingState::Discharging`].
//! 3. **Automatic eviction (`> 21600s`)**: omits the device from active snapshots and removes it
//!    from the persistent cache until the device reconnects over USB or Wi-Fi.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::hid_cache::write_bytes_atomically;
use crate::idevice_worker::{
    IdeviceOnboardingRecord, WATCH_CHARGING_EXPIRY_SEC, WatchProxyEndpoint,
};
use crate::snapshot::{ChargingState, PresenceState, UnifiedDeviceSnapshot};

/// Current wire schema version written to `idevice-cache.v1.json`.
pub const IDEVICE_CACHE_VERSION: u32 = 1;

/// Minimum interval (`60` seconds) between redundant disk flushes when a device's reading and
/// state have not changed, limiting SSD wear during frequent polling.
pub const IDEVICE_CACHE_FLUSH_INTERVAL_SECS: u64 = 60;

/// Short-term wireless lock-screen sleep grace window (`1200` seconds / 20 minutes).
///
/// Missed `usbmuxd` polls within this window emit [`PresenceState::Asleep`] with `is_stale = false`.
pub const IDEVICE_SLEEP_GRACE_SECS: u64 = 1_200;

/// Maximum offline retention window (`21600` seconds / 6 hours) before a cached Apple mobile
/// device is evicted from active snapshots.
///
/// Missed polls in `1201..=21600` seconds emit [`PresenceState::Offline`] with `is_stale = true`.
pub const IDEVICE_STALE_EXPIRY_SECS: u64 = 21_600;

/// Top-level versioned JSON document persisted to `idevice-cache.v1.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdeviceCacheFile {
    /// Cache schema version (currently [`IDEVICE_CACHE_VERSION`] = `1`).
    pub version: u32,
    /// Last verified live snapshots keyed by stable [`UnifiedDeviceSnapshot::id`].
    #[serde(default)]
    pub devices: BTreeMap<String, UnifiedDeviceSnapshot>,
    /// Optional persisted USB/Wi-Fi Sync onboarding diagnostics keyed by Apple device UDID.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub onboarding: BTreeMap<String, IdeviceOnboardingRecord>,
    /// Optional persisted Apple Watch Lockdown proxy ports learned from `companion_proxy`
    /// `StartListeningForDevices` (`GizmoAttach` -> `CompanionLockdownProxyPort`), keyed by Watch UDID.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub watch_proxies: BTreeMap<String, WatchProxyEndpoint>,
}

/// Pure deterministic three-tier evolution of a cached Apple mobile device snapshot when the
/// device did not respond to the latest `usbmuxd` sweep at `now_unix`.
///
/// Returns `Some(evolved)` for `0..=IDEVICE_STALE_EXPIRY_SECS` (`21600s`) and `None` once the
/// device exceeds `IDEVICE_STALE_EXPIRY_SECS` and should be evicted.
pub fn evolve_cached_idevice_snapshot(
    cached: &UnifiedDeviceSnapshot,
    now_unix: u64,
) -> Option<UnifiedDeviceSnapshot> {
    let elapsed = now_unix.saturating_sub(cached.last_updated_unix);
    if elapsed > IDEVICE_STALE_EXPIRY_SECS {
        return None;
    }

    let mut evolved = cached.clone();
    if elapsed <= IDEVICE_SLEEP_GRACE_SECS {
        evolved.presence = PresenceState::Asleep;
        evolved.is_stale = false;
        if matches!(
            evolved.charging_state,
            ChargingState::Charging | ChargingState::Full
        ) {
            let confirmed_at = evolved
                .charging_confirmed_at_unix
                .unwrap_or(evolved.last_updated_unix);
            if now_unix.saturating_sub(confirmed_at) > WATCH_CHARGING_EXPIRY_SEC {
                evolved.charging_state = ChargingState::Discharging;
            }
        }
    } else {
        evolved.presence = PresenceState::Offline;
        evolved.is_stale = true;
        if matches!(
            evolved.charging_state,
            ChargingState::Charging | ChargingState::Full
        ) {
            evolved.charging_state = ChargingState::Discharging;
        }
    }

    Some(evolved)
}

/// Stateful single-owner manager for `idevice-cache.v1.json` startup preheating, three-tier
/// lock-screen sleep-grace evolution, and throttled atomic disk persistence.
#[derive(Debug, Clone)]
pub struct IdeviceCacheStore {
    path: Option<PathBuf>,
    devices: BTreeMap<String, UnifiedDeviceSnapshot>,
    onboarding: BTreeMap<String, IdeviceOnboardingRecord>,
    watch_proxies: BTreeMap<String, WatchProxyEndpoint>,
    pending_live_onboarding_udids: BTreeSet<String>,
    flush_interval_secs: u64,
    last_flushed_unix: BTreeMap<String, u64>,
    onboarding_dirty: bool,
    watch_proxies_dirty: bool,
}

impl IdeviceCacheStore {
    /// Creates an empty [`IdeviceCacheStore`] bound to an optional backing file path.
    pub fn empty(path: Option<PathBuf>) -> Self {
        Self {
            path,
            devices: BTreeMap::new(),
            onboarding: BTreeMap::new(),
            watch_proxies: BTreeMap::new(),
            pending_live_onboarding_udids: BTreeSet::new(),
            flush_interval_secs: IDEVICE_CACHE_FLUSH_INTERVAL_SECS,
            last_flushed_unix: BTreeMap::new(),
            onboarding_dirty: false,
            watch_proxies_dirty: false,
        }
    }

    /// Overrides the unchanged-reading disk flush throttle interval in seconds.
    pub fn with_flush_interval_secs(mut self, interval_secs: u64) -> Self {
        self.flush_interval_secs = interval_secs;
        self
    }

    /// Loads persisted Apple mobile device snapshots and onboarding metadata from `path`.
    ///
    /// Silently degrades to an empty in-memory cache when `path` is `None`, missing, unreadable,
    /// contains malformed JSON, or carries an unsupported schema version (`version != 1`), while
    /// retaining `path` so future live readings atomically replace the file.
    pub fn load(path: Option<PathBuf>) -> Self {
        let mut store = Self::empty(path);
        let Some(ref file_path) = store.path else {
            return store;
        };
        let Ok(raw) = fs::read_to_string(file_path) else {
            return store;
        };
        let Ok(parsed) = serde_json::from_str::<IdeviceCacheFile>(&raw) else {
            return store;
        };
        if parsed.version != IDEVICE_CACHE_VERSION {
            return store;
        }

        for (key, mut snapshot) in parsed.devices {
            if key.trim().is_empty()
                || snapshot.id.trim().is_empty()
                || snapshot.capacity_pct > 100
            {
                continue;
            }
            snapshot.id = key.clone();
            store
                .last_flushed_unix
                .insert(key.clone(), snapshot.last_updated_unix);
            store.devices.insert(key, snapshot);
        }

        for (udid, mut rec) in parsed.onboarding {
            if udid.trim().is_empty() || rec.udid.trim().is_empty() {
                continue;
            }
            rec.udid = udid.clone();
            store.onboarding.insert(udid, rec);
        }

        for (watch_udid, mut ep) in parsed.watch_proxies {
            if watch_udid.trim().is_empty()
                || ep.watch_udid.trim().is_empty()
                || ep.host_iphone_udid.trim().is_empty()
                || ep.lockdown_proxy_port == 0
            {
                continue;
            }
            ep.watch_udid = watch_udid.clone();
            store.watch_proxies.insert(watch_udid, ep);
        }

        store
    }

    /// Returns a read-only view of all currently cached live device snapshots.
    pub fn entries(&self) -> &BTreeMap<String, UnifiedDeviceSnapshot> {
        &self.devices
    }

    /// Returns a read-only view of all persisted onboarding diagnostic records keyed by UDID.
    pub fn onboarding_entries(&self) -> &BTreeMap<String, IdeviceOnboardingRecord> {
        &self.onboarding
    }

    /// Returns a read-only view of all persisted Apple Watch Lockdown proxy endpoints keyed by
    /// Watch UDID.
    pub fn watch_proxy_entries(&self) -> &BTreeMap<String, WatchProxyEndpoint> {
        &self.watch_proxies
    }

    /// Merges newly discovered Apple Watch Lockdown proxy port metadata into the cache, preserving
    /// any previously known display name when omitted and marking the store dirty on change.
    pub fn merge_watch_proxy_endpoints(&mut self, endpoints: Vec<WatchProxyEndpoint>) {
        for mut ep in endpoints {
            if ep.watch_udid.trim().is_empty()
                || ep.host_iphone_udid.trim().is_empty()
                || ep.lockdown_proxy_port == 0
            {
                continue;
            }
            if let Some(prev) = self.watch_proxies.get(&ep.watch_udid) {
                let incoming_generic = ep
                    .display_name
                    .as_deref()
                    .is_none_or(|n| n.trim().is_empty() || n.trim() == "Apple Watch");
                if incoming_generic && prev.display_name.is_some() {
                    ep.display_name = prev.display_name.clone();
                }
            }
            let changed = match self.watch_proxies.get(&ep.watch_udid) {
                None => true,
                Some(prev) => prev != &ep,
            };
            if changed {
                self.watch_proxies_dirty = true;
            }
            self.watch_proxies.insert(ep.watch_udid.clone(), ep);
        }
    }

    /// Computes read-only startup warm-load snapshots from cached disk entries at `now_unix`
    /// without mutating or rewriting the backing file.
    pub fn preload_snapshots(&self, now_unix: u64) -> Vec<UnifiedDeviceSnapshot> {
        self.devices
            .values()
            .filter_map(|cached| evolve_cached_idevice_snapshot(cached, now_unix))
            .collect()
    }

    /// Merges newly observed live USB / Wi-Fi onboarding records into the cache and marks the
    /// store dirty whenever diagnostic metadata changed.
    pub fn merge_onboarding_records(&mut self, records: Vec<IdeviceOnboardingRecord>) {
        self.pending_live_onboarding_udids.clear();
        for mut rec in records {
            if rec.udid.trim().is_empty() {
                continue;
            }
            self.pending_live_onboarding_udids.insert(rec.udid.clone());
            if let Some(prev) = self.onboarding.get(&rec.udid) {
                // Preserve previously learned hardware model / LAN Wi-Fi MAC metadata when a
                // subsequent USB or partial poll omits those optional fields.
                if rec.product_type.is_none() {
                    rec.product_type = prev.product_type.clone();
                }
                if rec.wifi_mac.is_none() {
                    rec.wifi_mac = prev.wifi_mac.clone();
                }
                if rec.last_known_ip.is_none() {
                    rec.last_known_ip = prev.last_known_ip.clone();
                }
            }
            let changed = match self.onboarding.get(&rec.udid) {
                None => true,
                Some(prev) => {
                    prev.display_name != rec.display_name
                        || prev.product_type != rec.product_type
                        || prev.wifi_mac != rec.wifi_mac
                        || prev.last_known_ip != rec.last_known_ip
                        || prev.category != rec.category
                        || prev.last_transport != rec.last_transport
                        || prev.wifi_sync_enabled != rec.wifi_sync_enabled
                        || prev.wifi_sync_enable_attempted != rec.wifi_sync_enable_attempted
                        || prev.paired_watch_count != rec.paired_watch_count
                }
            };
            if changed {
                self.onboarding_dirty = true;
            }
            self.onboarding.insert(rec.udid.clone(), rec);
        }
    }

    /// Reconciles live `usbmuxd` / `companion_proxy` device readings with cached snapshots at
    /// `now_unix` using the three-tier lock-screen sleep-grace state machine, evicting entries
    /// older than [`IDEVICE_STALE_EXPIRY_SECS`] and atomically persisting changes when needed.
    ///
    /// Returns the deterministically ordered active [`UnifiedDeviceSnapshot`] slice ready for
    /// [`crate::snapshot::SnapshotAccumulator::update_idevice_devices`].
    pub fn resolve_cached_idevice_snapshots(
        &mut self,
        live_devices: Vec<UnifiedDeviceSnapshot>,
        now_unix: u64,
    ) -> Vec<UnifiedDeviceSnapshot> {
        let mut live_by_id: BTreeMap<String, UnifiedDeviceSnapshot> = BTreeMap::new();
        for mut dev in live_devices {
            if dev.id.trim().is_empty() {
                continue;
            }
            dev.capacity_pct = dev.capacity_pct.min(100);
            dev.presence = PresenceState::Online;
            dev.is_stale = false;
            if dev.last_updated_unix == 0 {
                dev.last_updated_unix = now_unix;
            }
            live_by_id.insert(dev.id.clone(), dev);
        }

        let mut output: BTreeMap<String, UnifiedDeviceSnapshot> = BTreeMap::new();
        let mut changed_or_evicted = self.onboarding_dirty || self.watch_proxies_dirty;
        let mut throttle_elapsed = false;

        for (id, live) in &live_by_id {
            let entry_changed = match self.devices.get(id) {
                None => true,
                Some(prev) => snapshot_metadata_changed(prev, live),
            };
            if entry_changed {
                changed_or_evicted = true;
            }
            let flush_due = self.last_flushed_unix.get(id).is_none_or(|&prev_unix| {
                now_unix.saturating_sub(prev_unix) >= self.flush_interval_secs
            });
            if flush_due {
                throttle_elapsed = true;
            }
            self.devices.insert(id.clone(), live.clone());
            output.insert(id.clone(), live.clone());
        }

        let cached_only_ids: Vec<String> = self
            .devices
            .keys()
            .filter(|id| !live_by_id.contains_key(*id))
            .cloned()
            .collect();

        let mut evicted_ids = Vec::new();
        for id in cached_only_ids {
            if let Some(cached) = self.devices.get(&id) {
                match evolve_cached_idevice_snapshot(cached, now_unix) {
                    Some(evolved) => {
                        output.insert(id, evolved);
                    }
                    None => {
                        evicted_ids.push(id);
                    }
                }
            }
        }

        if !evicted_ids.is_empty() {
            changed_or_evicted = true;
            for id in evicted_ids {
                self.devices.remove(&id);
                self.last_flushed_unix.remove(&id);
            }
        }

        // Keep onboarding presence synchronized with the evolved snapshot tier and live sweep set.
        let live_onboarding = std::mem::take(&mut self.pending_live_onboarding_udids);
        for (udid, rec) in &mut self.onboarding {
            let ios_key = format!("idevice:ios:{udid}");
            if let Some(snap) = output.get(&ios_key) {
                rec.presence = snap.presence;
            } else if live_onboarding.contains(udid) {
                rec.presence = PresenceState::Online;
            } else if now_unix.saturating_sub(rec.last_seen_unix) > IDEVICE_SLEEP_GRACE_SECS {
                rec.presence = PresenceState::Offline;
            } else {
                rec.presence = PresenceState::Asleep;
            }
        }

        if (changed_or_evicted || throttle_elapsed)
            && self.path.is_some()
            && self.flush_atomic().is_ok()
        {
            for id in live_by_id.keys() {
                self.last_flushed_unix.insert(id.clone(), now_unix);
            }
            self.onboarding_dirty = false;
            self.watch_proxies_dirty = false;
        }

        output.into_values().collect()
    }

    /// Atomically serializes the current `idevice` cache document to disk via a unique sibling
    /// temporary file, `fsync`, and `std::fs::rename`.
    ///
    /// # Errors
    /// Returns any filesystem error encountered while creating parent directories, writing/syncing
    /// the temporary file, or renaming it onto the destination path.
    pub fn flush_atomic(&self) -> io::Result<()> {
        let Some(ref target_path) = self.path else {
            return Ok(());
        };
        let payload = IdeviceCacheFile {
            version: IDEVICE_CACHE_VERSION,
            devices: self.devices.clone(),
            onboarding: self.onboarding.clone(),
            watch_proxies: self.watch_proxies.clone(),
        };
        let bytes = serde_json::to_vec_pretty(&payload)
            .map_err(|err| io::Error::new(io::ErrorKind::InvalidData, err))?;
        write_bytes_atomically(target_path, &bytes)
    }
}

fn snapshot_metadata_changed(
    prev: &UnifiedDeviceSnapshot,
    next: &UnifiedDeviceSnapshot,
) -> bool {
    prev.display_name != next.display_name
        || prev.category != next.category
        || prev.transport != next.transport
        || prev.source_driver != next.source_driver
        || prev.capacity_pct != next.capacity_pct
        || prev.voltage_mv != next.voltage_mv
        || prev.parts != next.parts
        || prev.charging_state != next.charging_state
        || prev.presence != next.presence
        || prev.has_known_reading != next.has_known_reading
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicU64, Ordering};

    use super::*;
    use crate::snapshot::{DeviceCategory, TransportKind};

    static TEST_DIR_SEQ: AtomicU64 = AtomicU64::new(0);

    fn unique_temp_cache_path(label: &str) -> (PathBuf, PathBuf) {
        let seq = TEST_DIR_SEQ.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "omnibattery-idevice-cache-test-{}-{}-{seq}",
            label,
            std::process::id()
        ));
        let path = dir.join("idevice-cache.v1.json");
        (dir, path)
    }

    fn sample_ios_snapshot(
        udid: &str,
        pct: u8,
        charging: ChargingState,
        last_updated_unix: u64,
        charging_confirmed_at_unix: Option<u64>,
    ) -> UnifiedDeviceSnapshot {
        UnifiedDeviceSnapshot {
            id: format!("idevice:ios:{udid}"),
            display_name: "Test iPhone".to_string(),
            category: DeviceCategory::Phone,
            transport: TransportKind::WifiLockdown,
            source_driver: "idevice::diagnostics_relay".to_string(),
            capacity_pct: pct,
            voltage_mv: Some(4080),
            parts: None,
            charging_state: charging,
            charging_confirmed_at_unix,
            presence: PresenceState::Online,
            last_updated_unix,
            is_stale: false,
            has_known_reading: true,
            conflict_process: None,
        }
    }

    #[test]
    fn three_tier_sleep_grace_transitions_and_eviction_match_spec_boundaries() {
        let (dir, path) = unique_temp_cache_path("three-tier");
        let mut store = IdeviceCacheStore::load(Some(path.clone()));

        // t = 1000: live online reading 88% discharging.
        let t1000 = store.resolve_cached_idevice_snapshots(
            vec![sample_ios_snapshot(
                "00008110-test",
                88,
                ChargingState::Discharging,
                1_000,
                None,
            )],
            1_000,
        );
        assert_eq!(t1000.len(), 1);
        assert_eq!(t1000[0].id, "idevice:ios:00008110-test");
        assert_eq!(t1000[0].capacity_pct, 88);
        assert_eq!(t1000[0].presence, PresenceState::Online);
        assert!(!t1000[0].is_stale);

        // t = 1300 (300s elapsed, <= 1200s): missed poll -> Asleep, is_stale = false, keeps 88% @ t=1000.
        let t1300 = store.resolve_cached_idevice_snapshots(Vec::new(), 1_300);
        assert_eq!(t1300.len(), 1);
        assert_eq!(t1300[0].capacity_pct, 88);
        assert_eq!(t1300[0].last_updated_unix, 1_000);
        assert_eq!(t1300[0].presence, PresenceState::Asleep);
        assert!(!t1300[0].is_stale);

        // Exact boundary t = 2200 (1200s elapsed): still Asleep, is_stale = false.
        let t2200 = store.resolve_cached_idevice_snapshots(Vec::new(), 2_200);
        assert_eq!(t2200.len(), 1);
        assert_eq!(t2200[0].presence, PresenceState::Asleep);
        assert!(!t2200[0].is_stale);

        // Restart simulation at t = 1300 from idevice-cache.v1.json preserves identical state.
        let reloaded = IdeviceCacheStore::load(Some(path.clone()));
        let warm = reloaded.preload_snapshots(1_300);
        assert_eq!(warm.len(), 1);
        assert_eq!(warm[0].id, "idevice:ios:00008110-test");
        assert_eq!(warm[0].capacity_pct, 88);
        assert_eq!(warm[0].last_updated_unix, 1_000);
        assert_eq!(warm[0].presence, PresenceState::Asleep);
        assert!(!warm[0].is_stale);

        // Exact boundary t = 2201 (1201s elapsed) & t = 2500 (1500s): Offline + is_stale = true.
        let t2201 = store.resolve_cached_idevice_snapshots(Vec::new(), 2_201);
        assert_eq!(t2201.len(), 1);
        assert_eq!(t2201[0].presence, PresenceState::Offline);
        assert!(t2201[0].is_stale);

        let t2500 = store.resolve_cached_idevice_snapshots(Vec::new(), 2_500);
        assert_eq!(t2500.len(), 1);
        assert_eq!(t2500[0].capacity_pct, 88);
        assert_eq!(t2500[0].presence, PresenceState::Offline);
        assert!(t2500[0].is_stale);

        // Exact upper retention boundary t = 22600 (21600s elapsed): still Offline + is_stale = true.
        let t22600 = store.resolve_cached_idevice_snapshots(Vec::new(), 22_600);
        assert_eq!(t22600.len(), 1);
        assert_eq!(t22600[0].presence, PresenceState::Offline);
        assert!(t22600[0].is_stale);

        // t = 23000 (22000s > 21600s): automatically evicted from active snapshots and cache file.
        let t23000 = store.resolve_cached_idevice_snapshots(Vec::new(), 23_000);
        assert!(t23000.is_empty());
        assert!(store.entries().is_empty());

        let reloaded_after_evict = IdeviceCacheStore::load(Some(path));
        assert!(reloaded_after_evict.entries().is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn unconfirmed_charging_state_degrades_after_180_seconds_during_sleep_grace() {
        let cached = sample_ios_snapshot(
            "charging-test",
            72,
            ChargingState::Charging,
            1_000,
            Some(1_000),
        );

        // Within 180s (t = 1180): stays Charging while Asleep.
        let s_180 = evolve_cached_idevice_snapshot(&cached, 1_180).unwrap();
        assert_eq!(s_180.presence, PresenceState::Asleep);
        assert!(!s_180.is_stale);
        assert_eq!(s_180.charging_state, ChargingState::Charging);

        // Past 180s (t = 1181): degrades to Discharging while still Asleep.
        let s_181 = evolve_cached_idevice_snapshot(&cached, 1_181).unwrap();
        assert_eq!(s_181.presence, PresenceState::Asleep);
        assert!(!s_181.is_stale);
        assert_eq!(s_181.charging_state, ChargingState::Discharging);

        // Full state without explicit charging_confirmed_at_unix falls back to last_updated_unix.
        let full_cached = sample_ios_snapshot("full-test", 100, ChargingState::Full, 2_000, None);
        let full_180 = evolve_cached_idevice_snapshot(&full_cached, 2_180).unwrap();
        assert_eq!(full_180.charging_state, ChargingState::Full);
        let full_181 = evolve_cached_idevice_snapshot(&full_cached, 2_181).unwrap();
        assert_eq!(full_181.charging_state, ChargingState::Discharging);

        // Offline window also always degrades Charging/Full to Discharging.
        let offline = evolve_cached_idevice_snapshot(&full_cached, 3_500).unwrap();
        assert_eq!(offline.presence, PresenceState::Offline);
        assert!(offline.is_stale);
        assert_eq!(offline.charging_state, ChargingState::Discharging);
    }

    #[test]
    fn atomic_persistence_has_no_leftover_tmp_and_throttles_unchanged_writes() {
        let (dir, path) = unique_temp_cache_path("atomic-throttle");
        let mut store = IdeviceCacheStore::load(Some(path.clone())).with_flush_interval_secs(60);

        store.resolve_cached_idevice_snapshots(
            vec![sample_ios_snapshot(
                "iphone-1",
                85,
                ChargingState::Discharging,
                1_000,
                None,
            )],
            1_000,
        );
        assert!(path.exists());
        let leftover_tmp = fs::read_dir(&dir)
            .unwrap()
            .filter_map(|e| e.ok())
            .any(|e| e.file_name().to_string_lossy().ends_with(".tmp"));
        assert!(!leftover_tmp);

        let mtime_1 = fs::metadata(&path).unwrap().modified().unwrap();
        let content_1 = fs::read_to_string(&path).unwrap();

        // 20s later with identical capacity/state -> throttled (file not rewritten).
        store.resolve_cached_idevice_snapshots(
            vec![sample_ios_snapshot(
                "iphone-1",
                85,
                ChargingState::Discharging,
                1_020,
                None,
            )],
            1_020,
        );
        assert_eq!(fs::read_to_string(&path).unwrap(), content_1);
        assert_eq!(fs::metadata(&path).unwrap().modified().unwrap(), mtime_1);

        // 25s later with changed capacity (84%) -> flushed immediately.
        store.resolve_cached_idevice_snapshots(
            vec![sample_ios_snapshot(
                "iphone-1",
                84,
                ChargingState::Discharging,
                1_025,
                None,
            )],
            1_025,
        );
        let reloaded = IdeviceCacheStore::load(Some(path.clone()));
        assert_eq!(reloaded.entries()["idevice:ios:iphone-1"].capacity_pct, 84);
        assert_eq!(
            reloaded.entries()["idevice:ios:iphone-1"].last_updated_unix,
            1_025
        );

        // 60s later (t = 1085) with unchanged 84% -> throttle elapsed -> flushed with new timestamp.
        store.resolve_cached_idevice_snapshots(
            vec![sample_ios_snapshot(
                "iphone-1",
                84,
                ChargingState::Discharging,
                1_085,
                None,
            )],
            1_085,
        );
        let reloaded_2 = IdeviceCacheStore::load(Some(path));
        assert_eq!(
            reloaded_2.entries()["idevice:ios:iphone-1"].last_updated_unix,
            1_085
        );

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn corrupt_or_unsupported_version_cache_degrades_silently_and_heals() {
        let (dir, path) = unique_temp_cache_path("corrupt");
        fs::create_dir_all(&dir).unwrap();
        fs::write(&path, "{broken-json-truncated").unwrap();

        let mut store = IdeviceCacheStore::load(Some(path.clone()));
        assert!(store.entries().is_empty());

        // Subsequent valid reading atomically heals the corrupt cache file.
        store.resolve_cached_idevice_snapshots(
            vec![sample_ios_snapshot(
                "ipad-air",
                93,
                ChargingState::Discharging,
                5_000,
                None,
            )],
            5_000,
        );
        let recovered = IdeviceCacheStore::load(Some(path.clone()));
        assert_eq!(recovered.entries()["idevice:ios:ipad-air"].capacity_pct, 93);

        // Unsupported schema version degrades silently.
        fs::write(&path, r#"{"version":42,"devices":{}}"#).unwrap();
        let unsupported = IdeviceCacheStore::load(Some(path));
        assert!(unsupported.entries().is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn clock_skew_and_paired_watch_coexistence_behave_deterministically() {
        let mut store = IdeviceCacheStore::empty(None);
        let iphone = sample_ios_snapshot("iphone-clock", 90, ChargingState::Discharging, 5_000, None);
        let watch = UnifiedDeviceSnapshot {
            id: "idevice:watch:watch-1".to_string(),
            display_name: "Apple Watch".to_string(),
            category: DeviceCategory::Watch,
            transport: TransportKind::WifiCompanion,
            source_driver: "idevice::companion_proxy".to_string(),
            capacity_pct: 64,
            voltage_mv: None,
            parts: None,
            charging_state: ChargingState::Charging,
            charging_confirmed_at_unix: Some(5_000),
            presence: PresenceState::Online,
            last_updated_unix: 5_000,
            is_stale: false,
            has_known_reading: true,
            conflict_process: None,
        };

        // Backward clock skew (now < last_updated_unix) stays safely in Asleep without underflow.
        let skewed = evolve_cached_idevice_snapshot(&iphone, 4_900).unwrap();
        assert_eq!(skewed.presence, PresenceState::Asleep);
        assert!(!skewed.is_stale);

        let live = store.resolve_cached_idevice_snapshots(vec![iphone, watch], 5_000);
        assert_eq!(live.len(), 2);

        // Both iPhone and paired Watch survive lock-screen sleep at t = 5200 (200s); Watch charging degrades.
        let asleep = store.resolve_cached_idevice_snapshots(Vec::new(), 5_200);
        assert_eq!(asleep.len(), 2);
        let w_asleep = asleep.iter().find(|d| d.id == "idevice:watch:watch-1").unwrap();
        assert_eq!(w_asleep.presence, PresenceState::Asleep);
        assert_eq!(w_asleep.charging_state, ChargingState::Discharging);
        assert!(!w_asleep.is_stale);

        // Both evict cleanly past 21600s.
        let evicted = store.resolve_cached_idevice_snapshots(Vec::new(), 27_000);
        assert!(evicted.is_empty());
    }

    #[test]
    fn onboarding_merge_persists_and_preserves_wifi_mac_across_partial_updates() {
        let (dir, path) = unique_temp_cache_path("wifi-mac");
        let mut store = IdeviceCacheStore::load(Some(path.clone()));

        store.merge_onboarding_records(vec![IdeviceOnboardingRecord {
            udid: "00008103-ipad".to_string(),
            display_name: "iPad Air".to_string(),
            product_type: Some("iPad13,16".to_string()),
            wifi_mac: Some("b6:48:27:ca:73:f8".to_string()),
            last_known_ip: Some("192.168.118.90".to_string()),
            category: DeviceCategory::Tablet,
            last_transport: TransportKind::WifiLockdown,
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: false,
            paired_watch_count: 0,
            last_seen_unix: 1_000,
            presence: PresenceState::Online,
        }]);
        store.resolve_cached_idevice_snapshots(Vec::new(), 1_000);

        // Subsequent USB poll omits `wifi_mac` and `product_type`; both MUST be preserved.
        store.merge_onboarding_records(vec![IdeviceOnboardingRecord {
            udid: "00008103-ipad".to_string(),
            display_name: "iPad Air".to_string(),
            product_type: None,
            wifi_mac: None,
            last_known_ip: None,
            category: DeviceCategory::Tablet,
            last_transport: TransportKind::UsbWired,
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: false,
            paired_watch_count: 0,
            last_seen_unix: 1_100,
            presence: PresenceState::Online,
        }]);
        store.resolve_cached_idevice_snapshots(Vec::new(), 1_100);

        let reloaded = IdeviceCacheStore::load(Some(path));
        let rec = reloaded.onboarding_entries().get("00008103-ipad").unwrap();
        assert_eq!(rec.wifi_mac.as_deref(), Some("b6:48:27:ca:73:f8"));
        assert_eq!(rec.last_known_ip.as_deref(), Some("192.168.118.90"));
        assert_eq!(rec.product_type.as_deref(), Some("iPad13,16"));
        assert_eq!(rec.last_transport, TransportKind::UsbWired);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn watch_proxy_endpoints_persist_atomically_and_preserve_display_name() {
        let (dir, path) = unique_temp_cache_path("watch-proxy");
        let mut store = IdeviceCacheStore::load(Some(path.clone()));

        store.merge_watch_proxy_endpoints(vec![
            WatchProxyEndpoint {
                watch_udid: "00008301-watch".to_string(),
                host_iphone_udid: "00008110-iphone".to_string(),
                lockdown_proxy_port: 63_650,
                display_name: Some("User's Apple Watch".to_string()),
            },
            // Invalid port 0 entry MUST be ignored.
            WatchProxyEndpoint {
                watch_udid: "00008301-invalid".to_string(),
                host_iphone_udid: "00008110-iphone".to_string(),
                lockdown_proxy_port: 0,
                display_name: None,
            },
        ]);
        store.resolve_cached_idevice_snapshots(Vec::new(), 1_000);

        // Port update omitting display_name or passing generic "Apple Watch" MUST preserve
        // previously learned display_name.
        store.merge_watch_proxy_endpoints(vec![WatchProxyEndpoint {
            watch_udid: "00008301-watch".to_string(),
            host_iphone_udid: "00008110-iphone".to_string(),
            lockdown_proxy_port: 64_100,
            display_name: Some("Apple Watch".to_string()),
        }]);
        store.resolve_cached_idevice_snapshots(Vec::new(), 1_005);

        let reloaded = IdeviceCacheStore::load(Some(path));
        assert_eq!(reloaded.watch_proxy_entries().len(), 1);
        let ep = reloaded
            .watch_proxy_entries()
            .get("00008301-watch")
            .unwrap();
        assert_eq!(ep.host_iphone_udid, "00008110-iphone");
        assert_eq!(ep.lockdown_proxy_port, 64_100);
        assert_eq!(ep.display_name.as_deref(), Some("User's Apple Watch"));

        let _ = fs::remove_dir_all(&dir);
    }
}
