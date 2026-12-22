//! Apple iOS / iPadOS (`diagnostics_relay` / `lockdownd`) and Apple Watch (`companion_proxy`)
//! live polling worker and 180-second charging-expiry state machine.
//!
//! # Concurrency & Network Boundaries
//! - Under the `idevice-backend` feature, [`IdeviceWorkerHandle`] owns a dedicated OS thread
//!   running a single-threaded Tokio runtime (`Builder::new_current_thread()`).
//! - All communication goes strictly through local `/var/run/usbmuxd` (covering USB and already
//!   paired LAN Wi-Fi Sync devices). No outbound internet connections or interactive device
//!   pairing prompts are ever initiated.
//! - Every per-device connection and query is wrapped in a hard
//!   [`IDEVICE_PER_DEVICE_TIMEOUT_SECS`] (`4` second) timeout so offline or sleeping LAN devices
//!   degrade silently without blocking online devices.

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::idevice_cache::IdeviceCacheStore;
use crate::snapshot::{
    ChargingState, DeviceCategory, PresenceState, TransportKind, UnifiedDeviceSnapshot,
};

/// Maximum age (`180` seconds) of an unconfirmed `companion_proxy` Apple Watch charging flag.
pub const WATCH_CHARGING_EXPIRY_SEC: u64 = 180;

/// Hard per-device async timeout (`4` seconds) for `usbmuxd` Lockdown, `diagnostics_relay`, and
/// `companion_proxy` exchanges.
pub const IDEVICE_PER_DEVICE_TIMEOUT_SECS: u64 = 4;

/// Default background polling cadence (`120` seconds) for the `idevice` worker loop.
pub const IDEVICE_DEFAULT_POLL_INTERVAL_SECS: u64 = 120;

/// Client label sent in Lockdown / `usbmuxd` protocol headers.
pub const IDEVICE_CONNECTION_LABEL: &str = "OmniBattery";

/// Lockdown preference domain controlling LAN Wi-Fi Sync (`EnableWifiConnections`).
pub const WIRELESS_LOCKDOWN_DOMAIN: &str = "com.apple.mobile.wireless_lockdown";

/// Lockdown preference key enabling `usbmuxd` Wi-Fi Sync over the local network.
pub const ENABLE_WIFI_CONNECTIONS_KEY: &str = "EnableWifiConnections";

/// Lower bound (`1000 mV`) for accepting a reported battery pack voltage from `diagnostics_relay`.
pub const MIN_VALID_VOLTAGE_MV: u32 = 1_000;

/// Upper bound (`20000 mV`) for accepting a reported battery pack voltage from `diagnostics_relay`.
pub const MAX_VALID_VOLTAGE_MV: u32 = 20_000;

/// Runtime configuration passed to [`spawn_idevice_worker`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IdeviceWorkerConfig {
    /// Periodic polling interval between background `usbmuxd` sweeps.
    pub poll_interval: Duration,
    /// Per-device hard timeout bounding every Lockdown / `diagnostics_relay` / `companion_proxy` call.
    pub per_device_timeout: Duration,
    /// Optional local JSON path (`idevice-cache.v1.json`) for persisting Apple mobile device
    /// snapshots across restarts and lock-screen Wi-Fi sleep windows.
    pub cache_path: Option<PathBuf>,
    /// When `true` (default), automatically activates Lockdown `EnableWifiConnections` on already
    /// trusted USB-connected iPhones and iPads.
    pub auto_enable_wifi_sync: bool,
}

impl Default for IdeviceWorkerConfig {
    fn default() -> Self {
        Self {
            poll_interval: Duration::from_secs(IDEVICE_DEFAULT_POLL_INTERVAL_SECS),
            per_device_timeout: Duration::from_secs(IDEVICE_PER_DEVICE_TIMEOUT_SECS),
            cache_path: None,
            auto_enable_wifi_sync: true,
        }
    }
}

/// Outcome of checking and optionally activating `com.apple.mobile.wireless_lockdown`
/// `EnableWifiConnections` during a trusted USB Lockdown session.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WifiSyncEnablementOutcome {
    /// Whether `EnableWifiConnections` is confirmed enabled after this check.
    pub wifi_sync_enabled: bool,
    /// Whether an active Lockdown `SetValue(EnableWifiConnections = true)` write was attempted.
    pub wifi_sync_enable_attempted: bool,
}

/// Evaluates the current `EnableWifiConnections` flag for a trusted USB iOS / iPadOS session and
/// invokes `apply_enable` when `auto_enable` is `true` and Wi-Fi Sync is not yet active.
///
/// - When `current_enabled == Some(true)`, returns `(wifi_sync_enabled = true, attempted = false)`
///   without issuing a redundant Lockdown write.
/// - When `auto_enable == false`, leaves the device unmodified and returns
///   `(wifi_sync_enabled = false, attempted = false)`.
/// - When `apply_enable()` succeeds (`Ok(())`), returns `(wifi_sync_enabled = true, attempted = true)`.
/// - When `apply_enable()` fails (for example `PasswordProtected` while the device is locked),
///   silently degrades to `(wifi_sync_enabled = false, attempted = true)` without interrupting
///   USB battery collection.
pub fn resolve_usb_wifi_sync_enablement<E>(
    current_enabled: Option<bool>,
    auto_enable: bool,
    apply_enable: impl FnOnce() -> Result<(), E>,
) -> WifiSyncEnablementOutcome {
    if current_enabled == Some(true) {
        return WifiSyncEnablementOutcome {
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: false,
        };
    }
    if !auto_enable {
        return WifiSyncEnablementOutcome {
            wifi_sync_enabled: false,
            wifi_sync_enable_attempted: false,
        };
    }
    match apply_enable() {
        Ok(()) => WifiSyncEnablementOutcome {
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: true,
        },
        Err(_) => WifiSyncEnablementOutcome {
            wifi_sync_enabled: false,
            wifi_sync_enable_attempted: true,
        },
    }
}

/// Per-device USB / Wi-Fi Sync onboarding diagnostic record surfaced by the `"idevice_status"`
/// JSON action without altering `omnibattery_core.h`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdeviceOnboardingRecord {
    /// Apple device UDID reported by `usbmuxd`.
    pub udid: String,
    /// User-visible device name (e.g. `"iPhone"` or `"iPad Air"`).
    pub display_name: String,
    /// Optional hardware model identifier (e.g. `"iPhone14,3"`, `"iPad13,16"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub product_type: Option<String>,
    /// Semantic hardware category (`phone`, `tablet`, or `watch`).
    pub category: DeviceCategory,
    /// Most recently observed `usbmuxd` transport (`usb_wired` or `wifi_lockdown`).
    pub last_transport: TransportKind,
    /// `true` when `EnableWifiConnections` is confirmed enabled or device was reached over Wi-Fi.
    pub wifi_sync_enabled: bool,
    /// `true` when an automatic `SetValue(EnableWifiConnections = true)` call was attempted.
    #[serde(default)]
    pub wifi_sync_enable_attempted: bool,
    /// Number of active paired Apple Watches discovered via `companion_proxy` on the latest sweep.
    pub paired_watch_count: usize,
    /// Unix epoch timestamp (seconds) when this Apple mobile device was last observed live.
    pub last_seen_unix: u64,
    /// Current presence state synchronized with the sleep-grace cache (`online`, `asleep`, `offline`).
    pub presence: PresenceState,
}

/// Serialized JSON response returned by `ob_engine_unknown_scan_step_json` for the
/// `"idevice_status"` and `"set_idevice_wifi_auto_enable"` diagnostic actions.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdeviceStatusResponse {
    /// Status tag (`"ok"`).
    pub status: String,
    /// Current state of the automatic USB -> Wi-Fi Sync activation toggle.
    pub auto_enable_ios_wifi_sync: bool,
    /// Deterministically ordered list of observed Apple mobile device onboarding records.
    #[serde(default)]
    pub devices: Vec<IdeviceOnboardingRecord>,
}

/// Stateful per-Watch charging validator preventing stale `companion_proxy` charging indicators.
#[derive(Debug, Clone, Default)]
pub struct WatchChargingTracker {
    last_capacity_pct: Option<u8>,
    charging_confirmed_at_unix: Option<u64>,
}

impl WatchChargingTracker {
    /// Evaluates the effective [`ChargingState`] and last-confirmed timestamp for an Apple Watch.
    ///
    /// When `raw_companion_charging` remains `true` for more than [`WATCH_CHARGING_EXPIRY_SEC`]
    /// without either `live_power_event_seen` or an observed increase in `reported_pct`,
    /// the state degrades cleanly to [`ChargingState::Discharging`].
    pub fn resolve(
        &mut self,
        reported_pct: u8,
        raw_companion_charging: bool,
        live_power_event_seen: bool,
        now_unix: u64,
    ) -> (ChargingState, Option<u64>) {
        let pct = reported_pct.min(100);
        if !raw_companion_charging {
            self.last_capacity_pct = Some(pct);
            self.charging_confirmed_at_unix = None;
            return (ChargingState::Discharging, None);
        }

        let pct_increased = self.last_capacity_pct.is_some_and(|prev| pct > prev);
        if live_power_event_seen || pct_increased || self.charging_confirmed_at_unix.is_none() {
            self.charging_confirmed_at_unix = Some(now_unix);
        }
        self.last_capacity_pct = Some(pct);

        if let Some(confirmed_at) = self.charging_confirmed_at_unix
            && now_unix.saturating_sub(confirmed_at) <= WATCH_CHARGING_EXPIRY_SEC
        {
            let state = if pct >= 100 {
                ChargingState::Full
            } else {
                ChargingState::Charging
            };
            return (state, Some(confirmed_at));
        }

        (ChargingState::Discharging, self.charging_confirmed_at_unix)
    }
}

/// Validated battery reading parsed from an iOS / iPadOS `diagnostics_relay` or Lockdown response.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct IosBatteryReading {
    /// Strictly validated state-of-charge percentage (`0..=100`).
    pub capacity_pct: u8,
    /// Optional validated battery cell voltage in millivolts (`1000..=20000 mV`).
    pub voltage_mv: Option<u32>,
    /// Resolved charging state.
    pub charging_state: ChargingState,
    /// Diagnostic driver tag (`"idevice::diagnostics_relay"` or `"idevice::lockdown"`).
    pub source_driver: &'static str,
}

/// Raw paired Apple Watch reading fetched from `companion_proxy` prior to [`WatchChargingTracker`]
/// evaluation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawWatchReading {
    /// Paired Apple Watch UDID from `companion_proxy` `PairedDevicesArray`.
    pub udid: String,
    /// User-visible Watch name (defaults to `"Apple Watch"` when omitted).
    pub display_name: String,
    /// Strictly validated state-of-charge percentage (`0..=100`).
    pub capacity_pct: u8,
    /// Raw cached charging flag reported by `companion_proxy`.
    pub raw_companion_charging: bool,
    /// Whether an active live power-change notification corroborated charging on this cycle.
    pub live_power_event_seen: bool,
}

/// Classifies an Apple Lockdown `ProductType` / `DeviceClass` into a semantic [`DeviceCategory`].
pub fn classify_apple_product(
    product_type: Option<&str>,
    device_class: Option<&str>,
) -> DeviceCategory {
    let hint = product_type.or(device_class).unwrap_or("");
    let lower = hint.to_ascii_lowercase();
    if lower.starts_with("ipad") {
        DeviceCategory::Tablet
    } else if lower.starts_with("watch") {
        DeviceCategory::Watch
    } else if lower.starts_with("iphone") || lower.starts_with("ipod") {
        DeviceCategory::Phone
    } else if let Some(cls) = device_class {
        let cls_lower = cls.to_ascii_lowercase();
        if cls_lower.contains("ipad") {
            DeviceCategory::Tablet
        } else if cls_lower.contains("watch") {
            DeviceCategory::Watch
        } else {
            DeviceCategory::Phone
        }
    } else {
        DeviceCategory::Phone
    }
}

/// Parses a `diagnostics_relay` (`AppleSmartBattery` IORegistry or `GasGauge`) JSON dictionary.
///
/// Enforces strict `0..=100%` capacity bounds and `1000..=20000 mV` voltage bounds; returns `None`
/// when a valid percentage is absent rather than fabricating a reading.
pub fn parse_diagnostics_battery_json(value: &Value) -> Option<IosBatteryReading> {
    let dict = unwrap_battery_dict(value)?;
    let capacity_pct = extract_valid_pct(dict, &["CurrentCapacity", "BatteryCurrentCapacity"])?;
    let voltage_mv = extract_valid_voltage_mv(dict, &["Voltage", "AppleRawBatteryVoltage"]);
    let charging_state = resolve_ios_charging_state(dict, capacity_pct);

    Some(IosBatteryReading {
        capacity_pct,
        voltage_mv,
        charging_state,
        source_driver: "idevice::diagnostics_relay",
    })
}

/// Parses a Lockdown `com.apple.mobile.battery` JSON dictionary as a fallback when
/// `diagnostics_relay` is unavailable.
pub fn parse_lockdown_battery_json(value: &Value) -> Option<IosBatteryReading> {
    let dict = unwrap_battery_dict(value)?;
    let capacity_pct = extract_valid_pct(dict, &["BatteryCurrentCapacity", "CurrentCapacity"])?;
    let voltage_mv = extract_valid_voltage_mv(dict, &["Voltage"]);
    let charging_state = resolve_ios_charging_state(dict, capacity_pct);

    Some(IosBatteryReading {
        capacity_pct,
        voltage_mv,
        charging_state,
        source_driver: "idevice::lockdown",
    })
}

/// Strictly parses a battery percentage (`0..=100`) from a JSON scalar returned by `companion_proxy`
/// or `diagnostics_relay`.
pub fn parse_strict_percentage(value: &Value) -> Option<u8> {
    if let Some(u) = value.as_u64() {
        return (u <= 100).then_some(u as u8);
    }
    if let Some(i) = value.as_i64() {
        return (0..=100).contains(&i).then_some(i as u8);
    }
    if let Some(f) = value.as_f64()
        && f.is_finite()
        && (0.0..=100.0).contains(&f)
    {
        return Some(f.round() as u8);
    }
    None
}

/// Parses a boolean flag that Apple plists may encode either as a JSON boolean or `0`/`1` integer.
pub fn parse_plist_bool(value: &Value) -> Option<bool> {
    if let Some(b) = value.as_bool() {
        return Some(b);
    }
    if let Some(i) = value.as_i64() {
        return match i {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        };
    }
    if let Some(u) = value.as_u64() {
        return match u {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        };
    }
    None
}

/// Builds a normalized [`UnifiedDeviceSnapshot`] for an iPhone or iPad.
pub fn build_ios_device_snapshot(
    udid: &str,
    display_name: &str,
    category: DeviceCategory,
    transport: TransportKind,
    reading: IosBatteryReading,
    now_unix: u64,
) -> UnifiedDeviceSnapshot {
    let title = if display_name.trim().is_empty() {
        match category {
            DeviceCategory::Tablet => "iPad".to_string(),
            _ => "iPhone".to_string(),
        }
    } else {
        display_name.trim().to_string()
    };

    UnifiedDeviceSnapshot {
        id: format!("idevice:ios:{udid}"),
        display_name: title,
        category,
        transport,
        source_driver: reading.source_driver.to_string(),
        capacity_pct: reading.capacity_pct,
        voltage_mv: reading.voltage_mv,
        parts: None,
        charging_state: reading.charging_state,
        charging_confirmed_at_unix: matches!(
            reading.charging_state,
            ChargingState::Charging | ChargingState::Full
        )
        .then_some(now_unix),
        presence: PresenceState::Online,
        last_updated_unix: now_unix,
        is_stale: false,
        has_known_reading: true,
        conflict_process: None,
    }
}

/// Builds a normalized [`UnifiedDeviceSnapshot`] for a paired Apple Watch after running its raw
/// charging flag through [`WatchChargingTracker`].
pub fn build_watch_device_snapshot(
    raw: &RawWatchReading,
    tracker: &mut WatchChargingTracker,
    now_unix: u64,
) -> UnifiedDeviceSnapshot {
    let (charging_state, charging_confirmed_at_unix) = tracker.resolve(
        raw.capacity_pct,
        raw.raw_companion_charging,
        raw.live_power_event_seen,
        now_unix,
    );
    let title = if raw.display_name.trim().is_empty() {
        "Apple Watch".to_string()
    } else {
        raw.display_name.trim().to_string()
    };

    UnifiedDeviceSnapshot {
        id: format!("idevice:watch:{}", raw.udid),
        display_name: title,
        category: DeviceCategory::Watch,
        transport: TransportKind::WifiCompanion,
        source_driver: "idevice::companion_proxy".to_string(),
        capacity_pct: raw.capacity_pct.min(100),
        voltage_mv: None,
        parts: None,
        charging_state,
        charging_confirmed_at_unix,
        presence: PresenceState::Online,
        last_updated_unix: now_unix,
        is_stale: false,
        has_known_reading: true,
        conflict_process: None,
    }
}

/// Deduplicates transport entries sharing a UDID, preferring USB (`is_usb == true`) over Wi-Fi.
pub fn deduplicate_by_udid_prefer_usb<T>(
    items: Vec<T>,
    udid_of: impl Fn(&T) -> &str,
    is_usb: impl Fn(&T) -> bool,
) -> Vec<T> {
    let mut selected: BTreeMap<String, T> = BTreeMap::new();
    for item in items {
        let key = udid_of(&item).to_string();
        match selected.get(&key) {
            Some(existing) if is_usb(existing) && !is_usb(&item) => {}
            _ => {
                selected.insert(key, item);
            }
        }
    }
    selected.into_values().collect()
}

fn unwrap_battery_dict(value: &Value) -> Option<&serde_json::Map<String, Value>> {
    let obj = value.as_object()?;
    for nested_key in ["GasGauge", "AppleSmartBattery", "IORegistry", "BatteryData"] {
        if let Some(nested) = obj.get(nested_key).and_then(Value::as_object)
            && (nested.contains_key("CurrentCapacity")
                || nested.contains_key("BatteryCurrentCapacity"))
        {
            return Some(nested);
        }
    }
    Some(obj)
}

fn extract_valid_pct(dict: &serde_json::Map<String, Value>, keys: &[&str]) -> Option<u8> {
    for key in keys {
        if let Some(val) = dict.get(*key) {
            return parse_strict_percentage(val);
        }
    }
    None
}

fn extract_valid_voltage_mv(dict: &serde_json::Map<String, Value>, keys: &[&str]) -> Option<u32> {
    for key in keys {
        if let Some(val) = dict.get(*key) {
            let mv = val
                .as_u64()
                .and_then(|v| u32::try_from(v).ok())
                .or_else(|| val.as_i64().and_then(|v| u32::try_from(v).ok()));
            if let Some(mv) = mv
                && (MIN_VALID_VOLTAGE_MV..=MAX_VALID_VOLTAGE_MV).contains(&mv)
            {
                return Some(mv);
            }
        }
    }
    None
}

fn resolve_ios_charging_state(
    dict: &serde_json::Map<String, Value>,
    capacity_pct: u8,
) -> ChargingState {
    let fully_charged = dict.get("FullyCharged").and_then(parse_plist_bool);
    let is_charging = dict
        .get("IsCharging")
        .or_else(|| dict.get("BatteryIsCharging"))
        .and_then(parse_plist_bool);
    let external_connected = dict.get("ExternalConnected").and_then(parse_plist_bool);

    if fully_charged == Some(true)
        || (capacity_pct >= 100
            && (is_charging == Some(true) || external_connected == Some(true)))
    {
        ChargingState::Full
    } else if is_charging == Some(true) {
        ChargingState::Charging
    } else if is_charging == Some(false) {
        ChargingState::Discharging
    } else {
        ChargingState::Unknown
    }
}

/// Callback invoked whenever the background `idevice` worker produces a refreshed device slice.
pub type IdeviceSnapshotCallback = Arc<dyn Fn(Vec<UnifiedDeviceSnapshot>) + Send + Sync>;

/// Handle to the background single-threaded Tokio `idevice` polling worker.
///
/// Calling [`IdeviceWorkerHandle::shutdown`] (or dropping the handle) signals immediate cancellation
/// of any in-flight `usbmuxd` Future and joins the dedicated worker thread cleanly.
#[cfg(feature = "idevice-backend")]
pub struct IdeviceWorkerHandle {
    wake_notify: Arc<tokio::sync::Notify>,
    poll_interval_secs: Arc<AtomicU64>,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
    shutdown_tx: tokio::sync::watch::Sender<bool>,
    join_handle: Option<std::thread::JoinHandle<()>>,
}

#[cfg(feature = "idevice-backend")]
impl IdeviceWorkerHandle {
    /// Signals the background `idevice` worker to run an immediate `usbmuxd` refresh sweep.
    pub fn trigger_refresh(&self) {
        self.wake_notify.notify_one();
    }

    /// Dynamically updates the periodic `usbmuxd` polling interval (clamped to `15..=3600` seconds)
    /// and immediately wakes the worker once so the new cadence takes effect right away.
    pub fn set_poll_interval(&self, interval: Duration) {
        let clamped = interval.as_secs().clamp(15, 3600);
        self.poll_interval_secs.store(clamped, Ordering::Relaxed);
        self.wake_notify.notify_one();
    }

    /// Returns the currently active `usbmuxd` polling interval.
    pub fn poll_interval(&self) -> Duration {
        Duration::from_secs(self.poll_interval_secs.load(Ordering::Relaxed))
    }

    /// Atomically updates the USB -> Wi-Fi Sync auto-enable toggle and immediately wakes the
    /// worker so any connected USB iOS/iPadOS device reflects the new policy right away.
    pub fn set_auto_enable_wifi_sync(&self, enabled: bool) {
        self.auto_enable_wifi_sync.store(enabled, Ordering::Release);
        self.wake_notify.notify_one();
    }

    /// Returns the current value of the USB -> Wi-Fi Sync auto-enable toggle.
    pub fn auto_enable_wifi_sync(&self) -> bool {
        self.auto_enable_wifi_sync.load(Ordering::Acquire)
    }

    /// Returns a deterministically ordered snapshot of observed Apple mobile device onboarding
    /// records.
    pub fn onboarding_records(&self) -> Vec<IdeviceOnboardingRecord> {
        self.onboarding_records
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .cloned()
            .collect()
    }

    /// Gracefully cancels any in-flight async `usbmuxd` operations and joins the worker thread.
    pub fn shutdown(&mut self) {
        let _ = self.shutdown_tx.send(true);
        self.wake_notify.notify_waiters();
        if let Some(handle) = self.join_handle.take() {
            let _ = handle.join();
        }
    }
}

#[cfg(feature = "idevice-backend")]
impl Drop for IdeviceWorkerHandle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

/// Spawns the dedicated single-threaded Tokio `idevice` polling worker when the `idevice-backend`
/// Cargo feature is enabled.
///
/// # Errors
/// Returns an [`std::io::Error`] if the OS refuses to spawn the background worker thread.
#[cfg(feature = "idevice-backend")]
pub fn spawn_idevice_worker(
    config: IdeviceWorkerConfig,
    on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    let cache_store = IdeviceCacheStore::load(config.cache_path.clone());
    let auto_enable_wifi_sync = Arc::new(AtomicBool::new(config.auto_enable_wifi_sync));
    let onboarding_records = Arc::new(Mutex::new(cache_store.onboarding_entries().clone()));
    spawn_idevice_worker_with_shared(
        config,
        cache_store,
        auto_enable_wifi_sync,
        onboarding_records,
        on_snapshot,
    )
}

/// Spawns the dedicated single-threaded Tokio `idevice` polling worker using a preloaded
/// [`IdeviceCacheStore`] and shared atomic Wi-Fi Sync toggle / onboarding diagnostic map.
///
/// # Errors
/// Returns an [`std::io::Error`] if the OS refuses to spawn the background worker thread.
#[cfg(feature = "idevice-backend")]
pub fn spawn_idevice_worker_with_shared(
    config: IdeviceWorkerConfig,
    mut cache_store: IdeviceCacheStore,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
    on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    let wake_notify = Arc::new(tokio::sync::Notify::new());
    let poll_interval_secs = Arc::new(AtomicU64::new(
        config.poll_interval.as_secs().clamp(15, 3600),
    ));
    let (shutdown_tx, mut shutdown_rx) = tokio::sync::watch::channel(false);
    let wake_for_thread = Arc::clone(&wake_notify);
    let interval_for_thread = Arc::clone(&poll_interval_secs);
    let auto_enable_for_thread = Arc::clone(&auto_enable_wifi_sync);
    let onboarding_for_thread = Arc::clone(&onboarding_records);

    let join_handle = std::thread::Builder::new()
        .name("idevice-worker".to_string())
        .spawn(move || {
            let Ok(runtime) = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
            else {
                return;
            };

            runtime.block_on(async move {
                let mut watch_trackers: BTreeMap<String, WatchChargingTracker> = BTreeMap::new();

                loop {
                    if *shutdown_rx.borrow() {
                        break;
                    }

                    let auto_enable = auto_enable_for_thread.load(Ordering::Acquire);
                    let polled_opt = tokio::select! {
                        biased;
                        _ = wait_for_shutdown(&mut shutdown_rx) => None,
                        polled = poll_usbmuxd_once(
                            config.per_device_timeout,
                            auto_enable,
                            &mut watch_trackers,
                        ) => Some(polled),
                    };

                    match polled_opt {
                        Some((live_devices, live_onboarding)) => {
                            let now = unix_now();
                            cache_store.merge_onboarding_records(live_onboarding);
                            let resolved =
                                cache_store.resolve_cached_idevice_snapshots(live_devices, now);
                            if let Ok(mut guard) = onboarding_for_thread.lock() {
                                *guard = cache_store.onboarding_entries().clone();
                            }
                            on_snapshot(resolved);
                        }
                        None => break,
                    }

                    let sleep_duration = Duration::from_secs(
                        interval_for_thread.load(Ordering::Relaxed).clamp(15, 3600),
                    );
                    tokio::select! {
                        biased;
                        _ = wait_for_shutdown(&mut shutdown_rx) => break,
                        _ = wake_for_thread.notified() => {}
                        _ = tokio::time::sleep(sleep_duration) => {}
                    }
                }
            });
        })?;

    Ok(IdeviceWorkerHandle {
        wake_notify,
        poll_interval_secs,
        auto_enable_wifi_sync,
        onboarding_records,
        shutdown_tx,
        join_handle: Some(join_handle),
    })
}

/// Lightweight no-op handle compiled when the `idevice-backend` Cargo feature is disabled.
#[cfg(not(feature = "idevice-backend"))]
pub struct IdeviceWorkerHandle {
    poll_interval_secs: AtomicU64,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
}

#[cfg(not(feature = "idevice-backend"))]
impl IdeviceWorkerHandle {
    /// No-op refresh trigger when compiled without `idevice-backend`.
    pub fn trigger_refresh(&self) {}

    /// Records the updated polling interval when compiled without `idevice-backend`.
    pub fn set_poll_interval(&self, interval: Duration) {
        self.poll_interval_secs
            .store(interval.as_secs().clamp(15, 3600), Ordering::Relaxed);
    }

    /// Returns the currently recorded polling interval when compiled without `idevice-backend`.
    pub fn poll_interval(&self) -> Duration {
        Duration::from_secs(self.poll_interval_secs.load(Ordering::Relaxed))
    }

    /// Updates the USB -> Wi-Fi Sync auto-enable toggle when compiled without `idevice-backend`.
    pub fn set_auto_enable_wifi_sync(&self, enabled: bool) {
        self.auto_enable_wifi_sync.store(enabled, Ordering::Release);
    }

    /// Returns the recorded USB -> Wi-Fi Sync auto-enable toggle when compiled without
    /// `idevice-backend`.
    pub fn auto_enable_wifi_sync(&self) -> bool {
        self.auto_enable_wifi_sync.load(Ordering::Acquire)
    }

    /// Returns observed onboarding records when compiled without `idevice-backend`.
    pub fn onboarding_records(&self) -> Vec<IdeviceOnboardingRecord> {
        self.onboarding_records
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .cloned()
            .collect()
    }

    /// No-op shutdown when compiled without `idevice-backend`.
    pub fn shutdown(&mut self) {}
}

/// Returns a no-op [`IdeviceWorkerHandle`] when compiled without the `idevice-backend` feature.
///
/// # Errors
/// Never returns an error when `idevice-backend` is disabled.
#[cfg(not(feature = "idevice-backend"))]
pub fn spawn_idevice_worker(
    config: IdeviceWorkerConfig,
    on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    let cache_store = IdeviceCacheStore::load(config.cache_path.clone());
    let auto_enable_wifi_sync = Arc::new(AtomicBool::new(config.auto_enable_wifi_sync));
    let onboarding_records = Arc::new(Mutex::new(cache_store.onboarding_entries().clone()));
    spawn_idevice_worker_with_shared(
        config,
        cache_store,
        auto_enable_wifi_sync,
        onboarding_records,
        on_snapshot,
    )
}

/// Returns a no-op [`IdeviceWorkerHandle`] wired to caller-supplied shared state when compiled
/// without the `idevice-backend` feature.
///
/// # Errors
/// Never returns an error when `idevice-backend` is disabled.
#[cfg(not(feature = "idevice-backend"))]
pub fn spawn_idevice_worker_with_shared(
    config: IdeviceWorkerConfig,
    _cache_store: IdeviceCacheStore,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
    _on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    Ok(IdeviceWorkerHandle {
        poll_interval_secs: AtomicU64::new(config.poll_interval.as_secs().clamp(15, 3600)),
        auto_enable_wifi_sync,
        onboarding_records,
    })
}

#[cfg(feature = "idevice-backend")]
async fn wait_for_shutdown(shutdown_rx: &mut tokio::sync::watch::Receiver<bool>) {
    loop {
        if *shutdown_rx.borrow() {
            return;
        }
        if shutdown_rx.changed().await.is_err() {
            return;
        }
    }
}

#[cfg(feature = "idevice-backend")]
fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

#[cfg(feature = "idevice-backend")]
#[derive(Debug, Clone)]
struct PolledIosBundle {
    ios_device: Option<UnifiedDeviceSnapshot>,
    watches: Vec<RawWatchReading>,
    onboarding: IdeviceOnboardingRecord,
}

#[cfg(feature = "idevice-backend")]
async fn poll_usbmuxd_once(
    per_device_timeout: Duration,
    auto_enable_wifi_sync: bool,
    watch_trackers: &mut BTreeMap<String, WatchChargingTracker>,
) -> (Vec<UnifiedDeviceSnapshot>, Vec<IdeviceOnboardingRecord>) {
    let addr = idevice::usbmuxd::UsbmuxdAddr::default();
    let raw_devices = match tokio::time::timeout(per_device_timeout, async {
        let mut conn = addr.connect(0).await?;
        conn.get_devices().await
    })
    .await
    {
        Ok(Ok(devs)) => devs,
        Ok(Err(_)) | Err(_) => return (Vec::new(), Vec::new()),
    };

    let deduped = deduplicate_by_udid_prefer_usb(
        raw_devices,
        |d| d.udid.as_str(),
        |d| matches!(d.connection_type, idevice::usbmuxd::Connection::Usb),
    );

    let bundles = poll_devices_with_timeout(deduped, per_device_timeout, move |dev| {
        let addr_clone = addr.clone();
        async move { poll_single_usbmuxd_device(dev, addr_clone, auto_enable_wifi_sync).await }
    })
    .await;

    let now_unix = unix_now();
    let mut snapshots = Vec::new();
    let mut onboarding = Vec::new();
    for bundle in bundles {
        onboarding.push(bundle.onboarding);
        if let Some(ios) = bundle.ios_device {
            snapshots.push(ios);
        }
        for watch in &bundle.watches {
            let tracker = watch_trackers.entry(watch.udid.clone()).or_default();
            snapshots.push(build_watch_device_snapshot(watch, tracker, now_unix));
        }
    }
    (snapshots, onboarding)
}

/// Concurrently executes `poll_fn` across `devices` on the current Tokio runtime, wrapping each
/// individual device future in `per_device_timeout` so an unreachable device silently degrades
/// without delaying online peers.
#[cfg(feature = "idevice-backend")]
pub(crate) async fn poll_devices_with_timeout<D, R, F, Fut>(
    devices: Vec<D>,
    per_device_timeout: Duration,
    poll_fn: F,
) -> Vec<R>
where
    D: Send + 'static,
    R: Send + 'static,
    F: Fn(D) -> Fut + Send + Sync + 'static,
    Fut: std::future::Future<Output = Option<R>> + Send + 'static,
{
    let poll_fn = Arc::new(poll_fn);
    let mut join_set = tokio::task::JoinSet::new();

    for device in devices {
        let f = Arc::clone(&poll_fn);
        join_set.spawn(async move {
            tokio::time::timeout(per_device_timeout, f(device))
                .await
                .unwrap_or_default()
        });
    }

    let mut collected = Vec::new();
    while let Some(joined) = join_set.join_next().await {
        if let Ok(Some(item)) = joined {
            collected.push(item);
        }
    }
    collected
}

#[cfg(feature = "idevice-backend")]
async fn poll_single_usbmuxd_device(
    device: idevice::usbmuxd::UsbmuxdDevice,
    addr: idevice::usbmuxd::UsbmuxdAddr,
    auto_enable_wifi_sync: bool,
) -> Option<PolledIosBundle> {
    use idevice::companion_proxy::CompanionProxy;
    use idevice::diagnostics_relay::DiagnosticsRelayClient;
    use idevice::lockdown::LockdownClient;
    use idevice::provider::IdeviceProvider;
    use idevice::IdeviceService;

    let transport = match device.connection_type {
        idevice::usbmuxd::Connection::Usb => TransportKind::UsbWired,
        idevice::usbmuxd::Connection::Network(_) => TransportKind::WifiLockdown,
        idevice::usbmuxd::Connection::Unknown(_) => return None,
    };

    let provider = device.to_provider(addr, IDEVICE_CONNECTION_LABEL);
    // Read existing host pair record only — never initiates interactive pairing prompts.
    let pairing_file = provider.get_pairing_file().await.ok()?;

    let mut lockdown = LockdownClient::connect(&provider).await.ok()?;
    lockdown.start_session(&pairing_file).await.ok()?;

    let wifi_outcome = match device.connection_type {
        idevice::usbmuxd::Connection::Usb => {
            let current_wifi = lockdown
                .get_value(
                    Some(ENABLE_WIFI_CONNECTIONS_KEY),
                    Some(WIRELESS_LOCKDOWN_DOMAIN),
                )
                .await
                .ok()
                .and_then(|v| serde_json::to_value(&v).ok())
                .and_then(|v| parse_plist_bool(&v));

            if current_wifi == Some(true) || !auto_enable_wifi_sync {
                resolve_usb_wifi_sync_enablement(current_wifi, auto_enable_wifi_sync, || {
                    Ok::<(), ()>(())
                })
            } else {
                // Silent degradation on PasswordProtected / lock-screen rejection so USB battery
                // polling always proceeds uninterrupted.
                let set_res = lockdown
                    .set_value(
                        ENABLE_WIFI_CONNECTIONS_KEY,
                        true.into(),
                        Some(WIRELESS_LOCKDOWN_DOMAIN),
                    )
                    .await;
                resolve_usb_wifi_sync_enablement(current_wifi, auto_enable_wifi_sync, || set_res)
            }
        }
        idevice::usbmuxd::Connection::Network(_) => WifiSyncEnablementOutcome {
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: false,
        },
        idevice::usbmuxd::Connection::Unknown(_) => return None,
    };

    let display_name = lockdown
        .get_value(Some("DeviceName"), None)
        .await
        .ok()
        .and_then(|v| serde_json::to_value(&v).ok())
        .and_then(|v| v.as_str().map(ToOwned::to_owned))
        .unwrap_or_default();
    let product_type = lockdown
        .get_value(Some("ProductType"), None)
        .await
        .ok()
        .and_then(|v| serde_json::to_value(&v).ok())
        .and_then(|v| v.as_str().map(ToOwned::to_owned));
    let device_class = lockdown
        .get_value(Some("DeviceClass"), None)
        .await
        .ok()
        .and_then(|v| serde_json::to_value(&v).ok())
        .and_then(|v| v.as_str().map(ToOwned::to_owned));
    let category = classify_apple_product(product_type.as_deref(), device_class.as_deref());

    let mut reading = None;
    if let Ok(mut diag) = DiagnosticsRelayClient::connect(&provider).await {
        if let Ok(Some(dict)) = diag.ioregistry(None, Some("AppleSmartBattery"), None).await
            && let Ok(val) = serde_json::to_value(&dict)
        {
            reading = parse_diagnostics_battery_json(&val);
        }
        if reading.is_none()
            && let Ok(Some(dict)) = diag.ioregistry(None, None, Some("AppleSmartBattery")).await
            && let Ok(val) = serde_json::to_value(&dict)
        {
            reading = parse_diagnostics_battery_json(&val);
        }
        if reading.is_none()
            && let Ok(Some(dict)) = diag.gasguage().await
            && let Ok(val) = serde_json::to_value(&dict)
        {
            reading = parse_diagnostics_battery_json(&val);
        }
        let _ = diag.goodbye().await;
    }

    if reading.is_none()
        && let Ok(val) = lockdown
            .get_value(None, Some("com.apple.mobile.battery"))
            .await
        && let Ok(json_val) = serde_json::to_value(&val)
    {
        reading = parse_lockdown_battery_json(&json_val);
    }

    let _ = lockdown.stop_session().await;

    let now_unix = unix_now();
    let ios_device = reading.map(|r| {
        build_ios_device_snapshot(&device.udid, &display_name, category, transport, r, now_unix)
    });

    // Bound `companion_proxy` to a sub-timeout so a slow Watch relay over Wi-Fi never causes
    // the outer 4-second per-device timeout to discard an already-collected iPhone/iPad reading.
    let watches = tokio::time::timeout(Duration::from_millis(1_500), async {
        let mut found = Vec::new();
        if let Ok(mut proxy) = CompanionProxy::connect(&provider).await
            && let Ok(watch_udids) = proxy.get_device_registry().await
        {
            for watch_udid in watch_udids {
                if let Ok(active_val) = proxy.get_value(&watch_udid, "IsActive").await
                    && let Ok(json_val) = serde_json::to_value(&active_val)
                    && parse_plist_bool(&json_val) == Some(false)
                {
                    continue;
                }

                let pct = match proxy
                    .get_value(&watch_udid, "BatteryCurrentCapacity")
                    .await
                    .ok()
                    .and_then(|v| serde_json::to_value(&v).ok())
                    .and_then(|v| parse_strict_percentage(&v))
                {
                    Some(p) => p,
                    None => continue,
                };

                let raw_charging = proxy
                    .get_value(&watch_udid, "BatteryIsCharging")
                    .await
                    .ok()
                    .and_then(|v| serde_json::to_value(&v).ok())
                    .and_then(|v| parse_plist_bool(&v))
                    .unwrap_or(false);

                let watch_name = match proxy.get_value(&watch_udid, "DeviceName").await {
                    Ok(v) => serde_json::to_value(&v)
                        .ok()
                        .and_then(|j| j.as_str().map(ToOwned::to_owned)),
                    Err(_) => proxy
                        .get_value(&watch_udid, "name")
                        .await
                        .ok()
                        .and_then(|v| serde_json::to_value(&v).ok())
                        .and_then(|j| j.as_str().map(ToOwned::to_owned)),
                }
                .unwrap_or_else(|| "Apple Watch".to_string());

                found.push(RawWatchReading {
                    udid: watch_udid,
                    display_name: watch_name,
                    capacity_pct: pct,
                    raw_companion_charging: raw_charging,
                    live_power_event_seen: false,
                });
            }
        }
        found
    })
    .await
    .unwrap_or_default();

    let normalized_display_name = if display_name.trim().is_empty() {
        match category {
            DeviceCategory::Tablet => "iPad".to_string(),
            DeviceCategory::Watch => "Apple Watch".to_string(),
            _ => "iPhone".to_string(),
        }
    } else {
        display_name.trim().to_string()
    };

    let onboarding = IdeviceOnboardingRecord {
        udid: device.udid.clone(),
        display_name: normalized_display_name,
        product_type,
        category,
        last_transport: transport,
        wifi_sync_enabled: wifi_outcome.wifi_sync_enabled,
        wifi_sync_enable_attempted: wifi_outcome.wifi_sync_enable_attempted,
        paired_watch_count: watches.len(),
        last_seen_unix: now_unix,
        presence: PresenceState::Online,
    };

    Some(PolledIosBundle {
        ios_device,
        watches,
        onboarding,
    })
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn expires_stale_apple_watch_charging_flag_after_180_seconds() {
        let mut tracker = WatchChargingTracker::default();
        let (s1, c1) = tracker.resolve(65, true, true, 1_000);
        assert_eq!(s1, ChargingState::Charging);
        assert_eq!(c1, Some(1_000));

        let (s2, c2) = tracker.resolve(65, true, false, 1_120);
        assert_eq!(s2, ChargingState::Charging);
        assert_eq!(c2, Some(1_000));

        let (s3, _) = tracker.resolve(65, true, false, 1_185);
        assert_eq!(s3, ChargingState::Discharging);
    }

    #[test]
    fn watch_capacity_increase_renews_charging_confirmation_window() {
        let mut tracker = WatchChargingTracker::default();
        let (s1, c1) = tracker.resolve(65, true, false, 1_000);
        assert_eq!(s1, ChargingState::Charging);
        assert_eq!(c1, Some(1_000));

        // Capacity climbs from 65% to 66% at t+150s -> renews confirmation timestamp.
        let (s2, c2) = tracker.resolve(66, true, false, 1_150);
        assert_eq!(s2, ChargingState::Charging);
        assert_eq!(c2, Some(1_150));

        // Still within 180s of t=1150 at t=1320.
        let (s3, _) = tracker.resolve(66, true, false, 1_320);
        assert_eq!(s3, ChargingState::Charging);

        // Past 180s from t=1150 at t=1331 -> degrades to discharging.
        let (s4, _) = tracker.resolve(66, true, false, 1_331);
        assert_eq!(s4, ChargingState::Discharging);
    }

    #[test]
    fn watch_discharging_to_charging_transition_arms_fresh_window_without_pct_rise() {
        let mut tracker = WatchChargingTracker::default();

        // Observed worn & discharging at 80%.
        let (s0, c0) = tracker.resolve(80, false, false, 1_000);
        assert_eq!(s0, ChargingState::Discharging);
        assert_eq!(c0, None);

        // Placed on puck later at 75% (lower than prior 80%, no live power event).
        let (s1, c1) = tracker.resolve(75, true, false, 1_500);
        assert_eq!(s1, ChargingState::Charging);
        assert_eq!(c1, Some(1_500));

        // Still valid within 180s, then degrades if stuck true past 180s without % rise.
        let (s2, _) = tracker.resolve(75, true, false, 1_680);
        assert_eq!(s2, ChargingState::Charging);
        let (s3, c3) = tracker.resolve(75, true, false, 1_681);
        assert_eq!(s3, ChargingState::Discharging);
        assert_eq!(c3, Some(1_500));

        // Subsequent stuck-true polls MUST NOT falsely re-arm the expired window.
        let (s4, _) = tracker.resolve(75, true, false, 1_900);
        assert_eq!(s4, ChargingState::Discharging);

        // 100% discharging -> 100% charging -> Full, then expires after >180s.
        let mut full_tracker = WatchChargingTracker::default();
        assert_eq!(
            full_tracker.resolve(100, false, false, 2_000),
            (ChargingState::Discharging, None)
        );
        assert_eq!(
            full_tracker.resolve(100, true, false, 2_100),
            (ChargingState::Full, Some(2_100))
        );
        assert_eq!(
            full_tracker.resolve(100, true, false, 2_281),
            (ChargingState::Discharging, Some(2_100))
        );
    }

    #[test]
    fn diagnostics_parser_enforces_strict_percentage_and_voltage_bounds() {
        let valid = json!({
            "CurrentCapacity": 82,
            "Voltage": 4125,
            "IsCharging": true,
            "ExternalConnected": true,
            "FullyCharged": false
        });
        let parsed = parse_diagnostics_battery_json(&valid).unwrap();
        assert_eq!(parsed.capacity_pct, 82);
        assert_eq!(parsed.voltage_mv, Some(4125));
        assert_eq!(parsed.charging_state, ChargingState::Charging);
        assert_eq!(parsed.source_driver, "idevice::diagnostics_relay");

        let out_of_range = json!({
            "CurrentCapacity": 140,
            "Voltage": 4100
        });
        assert!(parse_diagnostics_battery_json(&out_of_range).is_none());

        let missing_capacity = json!({
            "Voltage": 4100,
            "IsCharging": false
        });
        assert!(parse_diagnostics_battery_json(&missing_capacity).is_none());

        let bogus_voltage = json!({
            "GasGauge": {
                "CurrentCapacity": 100,
                "Voltage": 999_999,
                "FullyCharged": true
            }
        });
        let parsed_full = parse_diagnostics_battery_json(&bogus_voltage).unwrap();
        assert_eq!(parsed_full.capacity_pct, 100);
        assert_eq!(parsed_full.voltage_mv, None);
        assert_eq!(parsed_full.charging_state, ChargingState::Full);
    }

    #[test]
    fn deduplication_prefers_usb_over_wifi_for_same_udid() {
        let items = vec![
            ("udid-1", false, "wifi"),
            ("udid-1", true, "usb"),
            ("udid-2", false, "wifi"),
        ];
        let deduped = deduplicate_by_udid_prefer_usb(items, |x| x.0, |x| x.1);
        assert_eq!(deduped.len(), 2);
        assert_eq!(deduped[0], ("udid-1", true, "usb"));
        assert_eq!(deduped[1], ("udid-2", false, "wifi"));
    }

    #[test]
    fn product_classifier_distinguishes_iphone_ipad_and_watch() {
        assert_eq!(
            classify_apple_product(Some("iPhone16,2"), None),
            DeviceCategory::Phone
        );
        assert_eq!(
            classify_apple_product(Some("iPad14,3"), None),
            DeviceCategory::Tablet
        );
        assert_eq!(
            classify_apple_product(Some("Watch7,5"), None),
            DeviceCategory::Watch
        );
    }

    #[cfg(feature = "idevice-backend")]
    #[test]
    fn offline_wifi_iphone_timeout_does_not_block_online_ipad_refresh() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();

        let results = rt.block_on(async {
            let targets = vec![
                ("offline-wifi-iphone", false),
                ("online-wifi-ipad", true),
            ];
            poll_devices_with_timeout(
                targets,
                Duration::from_millis(80),
                |(udid, online)| async move {
                    if !online {
                        // Simulates an unreachable LAN Wi-Fi iPhone hanging past the timeout.
                        std::future::pending::<Option<UnifiedDeviceSnapshot>>().await
                    } else {
                        tokio::time::sleep(Duration::from_millis(10)).await;
                        Some(build_ios_device_snapshot(
                            udid,
                            "iPad Pro",
                            DeviceCategory::Tablet,
                            TransportKind::WifiLockdown,
                            IosBatteryReading {
                                capacity_pct: 78,
                                voltage_mv: Some(3980),
                                charging_state: ChargingState::Discharging,
                                source_driver: "idevice::diagnostics_relay",
                            },
                            1_700_000_000,
                        ))
                    }
                },
            )
            .await
        });

        assert_eq!(results.len(), 1);
        assert_eq!(results[0].id, "idevice:ios:online-wifi-ipad");
        assert_eq!(results[0].capacity_pct, 78);
        assert_eq!(results[0].category, DeviceCategory::Tablet);
        assert_eq!(IDEVICE_PER_DEVICE_TIMEOUT_SECS, 4);
    }

    #[test]
    fn usb_wifi_sync_enablement_covers_already_enabled_disabled_success_and_lockscreen_reject() {
        // 1) Already enabled -> no redundant Lockdown write.
        let mut writes = 0usize;
        let already = resolve_usb_wifi_sync_enablement(Some(true), true, || {
            writes += 1;
            Ok::<(), &str>(())
        });
        assert_eq!(
            already,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
            }
        );
        assert_eq!(writes, 0);

        // 2) Auto-enable toggle off -> skips write even when disabled on device.
        let skipped = resolve_usb_wifi_sync_enablement(Some(false), false, || {
            writes += 1;
            Ok::<(), &str>(())
        });
        assert_eq!(
            skipped,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: false,
                wifi_sync_enable_attempted: false,
            }
        );
        assert_eq!(writes, 0);

        // 3) Auto-enable on and unset/false -> performs Lockdown SetValue and succeeds.
        let enabled = resolve_usb_wifi_sync_enablement(None, true, || {
            writes += 1;
            Ok::<(), &str>(())
        });
        assert_eq!(
            enabled,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: true,
            }
        );
        assert_eq!(writes, 1);

        // 4) Auto-enable on, device locked (`PasswordProtected`) -> silent degradation.
        let rejected = resolve_usb_wifi_sync_enablement(Some(false), true, || {
            writes += 1;
            Err("PasswordProtected")
        });
        assert_eq!(
            rejected,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: false,
                wifi_sync_enable_attempted: true,
            }
        );
        assert_eq!(writes, 2);
    }

    #[test]
    fn idevice_status_response_serializes_expected_camel_case_wire_schema() {
        let resp = IdeviceStatusResponse {
            status: "ok".to_string(),
            auto_enable_ios_wifi_sync: true,
            devices: vec![IdeviceOnboardingRecord {
                udid: "00008110-test".to_string(),
                display_name: "Test iPhone".to_string(),
                product_type: Some("iPhone14,3".to_string()),
                category: DeviceCategory::Phone,
                last_transport: TransportKind::UsbWired,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: true,
                paired_watch_count: 1,
                last_seen_unix: 1_797_930_000,
                presence: PresenceState::Online,
            }],
        };

        let val = serde_json::to_value(&resp).unwrap();
        assert_eq!(val["status"], "ok");
        assert_eq!(val["autoEnableIosWifiSync"], true);
        assert_eq!(val["devices"][0]["udid"], "00008110-test");
        assert_eq!(val["devices"][0]["displayName"], "Test iPhone");
        assert_eq!(val["devices"][0]["productType"], "iPhone14,3");
        assert_eq!(val["devices"][0]["category"], "phone");
        assert_eq!(val["devices"][0]["lastTransport"], "usb_wired");
        assert_eq!(val["devices"][0]["wifiSyncEnabled"], true);
        assert_eq!(val["devices"][0]["wifiSyncEnableAttempted"], true);
        assert_eq!(val["devices"][0]["pairedWatchCount"], 1);
        assert_eq!(val["devices"][0]["lastSeenUnix"], 1_797_930_000);
        assert_eq!(val["devices"][0]["presence"], "online");
    }

    #[cfg(feature = "idevice-backend")]
    #[test]
    fn idevice_worker_spawns_wakes_and_shuts_down_gracefully() {
        let called = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let called_clone = Arc::clone(&called);
        let mut handle = spawn_idevice_worker(
            IdeviceWorkerConfig {
                poll_interval: Duration::from_secs(60),
                per_device_timeout: Duration::from_millis(200),
                cache_path: None,
                auto_enable_wifi_sync: true,
            },
            Arc::new(move |_devices| {
                called_clone.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            }),
        )
        .unwrap();

        assert!(handle.auto_enable_wifi_sync());
        handle.set_auto_enable_wifi_sync(false);
        assert!(!handle.auto_enable_wifi_sync());
        handle.trigger_refresh();
        handle.shutdown();
    }
}
