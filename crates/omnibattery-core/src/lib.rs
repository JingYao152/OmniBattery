#![deny(missing_docs)]
//! C-FFI aggregation engine exposing [`OmniBatteryEngine`] to Swift 6 (`MenuBarExtra` host app).
//!
//! # Architectural Invariants
//! 1. **Single-Thread HID Handle Confinement**: [`hub_core_fork::hid::Hid`] is created, polled,
//!    and dropped exclusively inside the dedicated `hid-poller` OS thread and never crosses thread
//!    or FFI boundaries.
//! 2. **Isolated Single-Threaded Tokio `idevice` Worker**: Under the `idevice-backend` feature,
//!    `/var/run/usbmuxd` queries execute on an isolated current-thread Tokio runtime with a 4-second
//!    per-device timeout, keeping HID and iOS I/O physically decoupled.
//! 3. **Panic-Free C ABI Boundary**: Every `extern "C"` entrypoint wraps its body in
//!    `std::panic::catch_unwind` so Rust panics never unwind across FFI into Swift.

pub mod custom_profiles;
pub mod hid_cache;
pub mod idevice_worker;
pub mod snapshot;
pub mod unknown_scan;

use std::collections::BTreeMap;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use custom_profiles::{CustomProfileRule, CustomProfilesStore};
use hid_cache::{HidCacheStore, PersistedHidEntry};
use hub_core_fork::cable::matching_dongle_pid;
use hub_core_fork::device::{is_vendor_usage_page, Channel, LogicalDevice};
use hub_core_fork::drivers::inspector::{ReportKind, UnknownDeviceInspector};
use hub_core_fork::hid::Hid;
use hub_core_fork::poller::{CachedDeviceReading, PollOutcome};
use hub_core_fork::DriverRegistry;
use idevice_worker::{
    spawn_idevice_worker, IdeviceWorkerConfig, IdeviceWorkerHandle,
    IDEVICE_DEFAULT_POLL_INTERVAL_SECS, IDEVICE_PER_DEVICE_TIMEOUT_SECS,
};
use serde::Deserialize;
use snapshot::{
    ChargingState, DeviceCategory, PresenceState, SnapshotAccumulator, TransportKind,
    UnifiedDeviceSnapshot,
};
use unknown_scan::{ScanByteCandidate, UnknownScanStateMachine, UnknownScanStatus};

/// Minimum cooldown (`5` seconds) between consecutive manual refresh wakeups issued via
/// [`ob_engine_trigger_refresh`].
pub const REFRESH_DEBOUNCE_SECS: u64 = 5;

/// Default background polling cadence (`30` seconds) for the `hid-poller` OS thread.
pub const HID_DEFAULT_POLL_INTERVAL_SECS: u64 = 30;

/// Minimum dynamically configurable HID polling cadence (`5` seconds).
pub const HID_MIN_POLL_INTERVAL_SECS: u64 = 5;

/// Maximum dynamically configurable HID polling cadence (`3600` seconds).
pub const HID_MAX_POLL_INTERVAL_SECS: u64 = 3600;

const SCAN_FEATURE_IDS_TO_TRY: [u8; 8] = [1, 2, 3, 4, 5, 6, 7, 8];
const SCAN_FEATURE_LENGTHS_TO_TRY: [usize; 3] = [8, 16, 32];
const SCAN_PING_PAYLOAD: [u8; 17] = [0; 17];
const SCAN_FEATURE_POLL_INTERVAL: Duration = Duration::from_millis(800);
const SCAN_PING_INTERVAL: Duration = Duration::from_millis(1000);
const SCAN_READ_BUDGET_MS: u64 = 80;

/// Outcome of evaluating [`RefreshDebounceGate::evaluate`] for a manual refresh request.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RefreshDecision {
    /// `true` when the `hid-poller` thread should be woken immediately.
    pub wake_hid: bool,
    /// `true` when the `idevice-worker` runtime should be woken immediately.
    pub wake_idevice: bool,
}

/// Deterministic 5-second debounce gate preventing rapid menu-bar clicks from flooding HID or
/// `usbmuxd` buses.
#[derive(Debug, Clone)]
pub struct RefreshDebounceGate {
    min_interval: Duration,
    last_hid_wake: Option<Instant>,
    last_idevice_wake: Option<Instant>,
}

impl Default for RefreshDebounceGate {
    fn default() -> Self {
        Self::new(Duration::from_secs(REFRESH_DEBOUNCE_SECS))
    }
}

impl RefreshDebounceGate {
    /// Creates a [`RefreshDebounceGate`] enforcing `min_interval` between accepted triggers.
    pub fn new(min_interval: Duration) -> Self {
        Self {
            min_interval,
            last_hid_wake: None,
            last_idevice_wake: None,
        }
    }

    /// Evaluates whether a refresh requested at `now` should wake `hid-poller` and/or
    /// `idevice-worker`, recording accepted trigger timestamps independently per worker.
    pub fn evaluate(&mut self, include_idevice: bool, now: Instant) -> RefreshDecision {
        let wake_hid = match self.last_hid_wake {
            Some(prev) => now.saturating_duration_since(prev) >= self.min_interval,
            None => true,
        };
        if wake_hid {
            self.last_hid_wake = Some(now);
        }

        let wake_idevice = if include_idevice {
            let allowed = match self.last_idevice_wake {
                Some(prev) => now.saturating_duration_since(prev) >= self.min_interval,
                None => true,
            };
            if allowed {
                self.last_idevice_wake = Some(now);
            }
            allowed
        } else {
            false
        };

        RefreshDecision {
            wake_hid,
            wake_idevice,
        }
    }
}

/// JSON initialization payload accepted by [`ob_engine_create`].
#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EngineConfigPayload {
    /// Localized Mac host name embedded in emitted [`snapshot::UnifiedSnapshot`] payloads.
    #[serde(default)]
    pub host_name: Option<String>,
    /// Optional initial polling cadence (seconds) for the `hid-poller` OS thread.
    #[serde(default)]
    pub hid_poll_interval_sec: Option<u64>,
    /// Optional initial polling cadence (seconds) for the `idevice` background worker.
    #[serde(default)]
    pub idevice_poll_interval_sec: Option<u64>,
    /// When `false`, skips spawning background hardware polling threads (useful in unit tests).
    #[serde(default)]
    pub start_workers: Option<bool>,
    /// Optional local JSON path (`hid-cache.v1.json`) for persisting 2.4GHz HID readings.
    #[serde(default, rename = "cachePath")]
    pub cache_path: Option<String>,
    /// Optional local JSON path (`custom-profiles.v1.json`) for persisting custom `Generic` HID rules.
    #[serde(default, rename = "customProfilesPath")]
    pub custom_profiles_path: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum HidCommand {
    PollNow,
    SetPollInterval(Duration),
    StartScan {
        session_id: u64,
        duration: Duration,
        filter_vendor_id: Option<u16>,
        filter_product_id: Option<u16>,
    },
    StopScan,
    ReloadCustomProfiles,
    Shutdown,
}

struct HidPollerHandle {
    tx: Mutex<mpsc::Sender<HidCommand>>,
    shutdown_flag: Arc<AtomicBool>,
    join_handle: Option<JoinHandle<()>>,
}

impl HidPollerHandle {
    fn send(&self, cmd: HidCommand) {
        if let Ok(tx) = self.tx.lock() {
            let _ = tx.send(cmd);
        }
    }

    fn trigger_refresh(&self) {
        self.send(HidCommand::PollNow);
    }

    fn set_poll_interval(&self, interval: Duration) {
        self.send(HidCommand::SetPollInterval(interval));
    }

    fn start_scan(
        &self,
        session_id: u64,
        duration: Duration,
        filter_vendor_id: Option<u16>,
        filter_product_id: Option<u16>,
    ) {
        self.send(HidCommand::StartScan {
            session_id,
            duration,
            filter_vendor_id,
            filter_product_id,
        });
    }

    fn stop_scan(&self) {
        self.send(HidCommand::StopScan);
    }

    fn reload_custom_profiles(&self) {
        self.send(HidCommand::ReloadCustomProfiles);
    }

    fn shutdown(&mut self) {
        self.shutdown_flag.store(true, Ordering::SeqCst);
        self.send(HidCommand::Shutdown);
        if let Some(handle) = self.join_handle.take() {
            let _ = handle.join();
        }
    }
}

impl Drop for HidPollerHandle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

struct EngineSharedState {
    accumulator: Mutex<SnapshotAccumulator>,
    debounce: Mutex<RefreshDebounceGate>,
    unknown_scan: Mutex<UnknownScanStateMachine>,
    observed_vendor_devices: Mutex<Vec<LogicalDevice>>,
    custom_profiles: Mutex<CustomProfilesStore>,
    poll_interval_sec: AtomicU64,
}

/// Opaque background polling coordinator owning the single-threaded `hid-poller` OS thread,
/// the single-threaded Tokio `idevice` worker, and the latest normalized [`snapshot::UnifiedSnapshot`].
pub struct OmniBatteryEngine {
    shared: Arc<EngineSharedState>,
    hid_worker: Option<HidPollerHandle>,
    idevice_worker: Option<IdeviceWorkerHandle>,
}

// Compile-time soundness proof: `const OmniBatteryEngine*` entrypoints may be invoked concurrently
// from multiple Swift threads (`RustCoreBridge: @unchecked Sendable`).
const _: fn() = || {
    fn assert_send_sync<T: Send + Sync>() {}
    assert_send_sync::<OmniBatteryEngine>();
};

impl Drop for OmniBatteryEngine {
    fn drop(&mut self) {
        if let Some(mut worker) = self.hid_worker.take() {
            worker.shutdown();
        }
        if let Some(mut worker) = self.idevice_worker.take() {
            worker.shutdown();
        }
    }
}

fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn unix_now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn into_c_string_ptr(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{}").expect("static valid json"))
        .into_raw()
}

struct WatchedVendorChannel {
    channel: Channel,
    listening: bool,
    supported_features: Vec<(u8, usize)>,
    next_feature_poll: Instant,
    next_ping: Instant,
}

struct WatchedUnknownDevice {
    device: LogicalDevice,
    inspector: UnknownDeviceInspector,
    channels: Vec<WatchedVendorChannel>,
}

/// Incremental, non-blocking unknown 2.4GHz HID receiver frame capture session confined strictly
/// to the single-threaded `hid-poller` OS thread.
struct ActiveHidScan {
    session_id: u64,
    deadline: Instant,
    devices: Vec<WatchedUnknownDevice>,
    captured_frames: u64,
}

impl ActiveHidScan {
    fn start(
        hid: &mut Hid,
        vendor_devices: &[LogicalDevice],
        registry: &DriverRegistry,
        session_id: u64,
        duration: Duration,
        filter_vendor_id: Option<u16>,
        filter_product_id: Option<u16>,
    ) -> Self {
        let now = Instant::now();
        let deadline = now + duration;
        let mut watched_devices = Vec::new();
        let mut captured_frames = 0u64;

        for dev in vendor_devices {
            if let Some(vid) = filter_vendor_id
                && dev.vendor_id != vid
            {
                continue;
            }
            if let Some(pid) = filter_product_id
                && dev.product_id != pid
            {
                continue;
            }
            if registry.detect(dev).is_some() {
                continue;
            }

            let mut inspector = UnknownDeviceInspector::with_default_scale(dev.clone());
            let mut channels = Vec::new();

            for ch in inspector.vendor_channels().to_vec() {
                if !is_vendor_usage_page(ch.usage_page) {
                    continue;
                }
                if hid.acquire(ch.path.as_c_str()).is_err() {
                    continue;
                }

                let mut supported_features = Vec::new();
                for report_id in SCAN_FEATURE_IDS_TO_TRY {
                    for len in SCAN_FEATURE_LENGTHS_TO_TRY {
                        if let Ok(bytes) = hid.get_feature_report_keeping_handle(
                            ch.path.as_c_str(),
                            report_id,
                            len,
                        ) {
                            supported_features.push((report_id, len));
                            if !bytes.is_empty() {
                                captured_frames += 1;
                                inspector.record_baseline_frame(
                                    ch.usage_page,
                                    ch.usage,
                                    ReportKind::Feature,
                                    &bytes,
                                );
                                inspector.observe_frame(
                                    ch.usage_page,
                                    ch.usage,
                                    ReportKind::Feature,
                                    &bytes,
                                );
                            }
                        }
                    }
                }

                channels.push(WatchedVendorChannel {
                    channel: ch,
                    listening: true,
                    supported_features,
                    next_feature_poll: Instant::now() + SCAN_FEATURE_POLL_INTERVAL,
                    next_ping: Instant::now(),
                });
            }

            if !channels.is_empty() {
                watched_devices.push(WatchedUnknownDevice {
                    device: dev.clone(),
                    inspector,
                    channels,
                });
            }
        }

        Self {
            session_id,
            deadline,
            devices: watched_devices,
            captured_frames,
        }
    }

    fn is_expired(&self) -> bool {
        Instant::now() >= self.deadline
    }

    fn tick(&mut self, hid: &mut Hid) {
        let deadline = self.deadline;
        if Instant::now() >= deadline {
            return;
        }

        let total_listening: usize = self
            .devices
            .iter()
            .map(|d| d.channels.iter().filter(|c| c.listening).count())
            .sum();

        for watched in &mut self.devices {
            for ch in &mut watched.channels {
                if Instant::now() >= deadline {
                    break;
                }
                let path = ch.channel.path.as_c_str();
                let now = Instant::now();

                if now >= ch.next_ping {
                    let _ = hid.write_keeping_handle(path, &SCAN_PING_PAYLOAD);
                    ch.next_ping = Instant::now() + SCAN_PING_INTERVAL;
                }

                if now >= ch.next_feature_poll && !ch.supported_features.is_empty() {
                    for &(report_id, len) in &ch.supported_features {
                        if let Ok(bytes) =
                            hid.get_feature_report_keeping_handle(path, report_id, len)
                            && !bytes.is_empty()
                        {
                            self.captured_frames += 1;
                            watched.inspector.observe_frame(
                                ch.channel.usage_page,
                                ch.channel.usage,
                                ReportKind::Feature,
                                &bytes,
                            );
                        }
                    }
                    ch.next_feature_poll = Instant::now() + SCAN_FEATURE_POLL_INTERVAL;
                }
            }
        }

        if total_listening == 0 {
            return;
        }

        let slice_ms = (SCAN_READ_BUDGET_MS / total_listening as u64).clamp(5, 40) as i32;
        for watched in &mut self.devices {
            for ch in watched.channels.iter_mut().filter(|c| c.listening) {
                if Instant::now() >= deadline {
                    break;
                }
                match hid.read(ch.channel.path.as_c_str(), slice_ms) {
                    Ok(frame) => {
                        if !frame.is_empty() {
                            self.captured_frames += 1;
                            watched.inspector.observe_frame(
                                ch.channel.usage_page,
                                ch.channel.usage,
                                ReportKind::Input,
                                &frame,
                            );
                        }
                    }
                    Err(_) => {
                        ch.listening = false;
                    }
                }
            }
        }
    }

    fn export_byte_candidates(&self) -> Vec<ScanByteCandidate> {
        let mut out = Vec::new();
        for watched in &self.devices {
            for cand in watched.inspector.candidates() {
                out.push(ScanByteCandidate::from_inspector(&watched.device, &cand));
            }
        }
        out.sort_by(|a, b| {
            b.changed_from_baseline
                .cmp(&a.changed_from_baseline)
                .then_with(|| (b.percent >= 5).cmp(&(a.percent >= 5)))
                .then_with(|| (b.report_kind == "input").cmp(&(a.report_kind == "input")))
                .then_with(|| a.byte_offset.cmp(&b.byte_offset))
                .then_with(|| a.vendor_id.cmp(&b.vendor_id))
                .then_with(|| a.product_id.cmp(&b.product_id))
        });
        out
    }
}

fn run_regular_hid_poll_cycle(
    hid: &mut Hid,
    registry: &DriverRegistry,
    cache_store: &mut HidCacheStore,
    cached_readings: &mut BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: &mut BTreeMap<String, u64>,
    shared: &Arc<EngineSharedState>,
    shutdown_flag: &AtomicBool,
) -> Option<Vec<LogicalDevice>> {
    let vendor_devices = hid.list_vendor_devices().ok()?;
    let custom_rules = shared
        .custom_profiles
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .snapshot_map();

    for dev in &vendor_devices {
        if shutdown_flag.load(Ordering::SeqCst) {
            break;
        }
        let key = hid_device_key(dev);
        let custom_rule = custom_rules.get(&(dev.vendor_id, dev.product_id));
        let is_builtin = registry.detect(dev).is_some();

        if !is_builtin && custom_rule.is_none() {
            cached_readings.remove(&key);
            continue;
        }

        let ever_read = cached_readings
            .get(&key)
            .is_some_and(|c| c.last_reading.is_some());
        let custom_profile = (!is_builtin).then(|| custom_rule.map(|r| &r.profile)).flatten();

        if let Some((driver_id, report)) =
            registry.poll_device_with_diagnostics(hid, dev, custom_profile, ever_read)
        {
            let outcome = report.outcome;
            cached_readings
                .entry(key.clone())
                .or_default()
                .apply_report(report);
            if let PollOutcome::Online(reading) = outcome {
                let now_ms = unix_now_ms();
                reading_timestamps.insert(key.clone(), now_ms / 1000);
                let product_name = if driver_id == "generic" {
                    custom_rule
                        .map(|r| r.device_label.clone())
                        .filter(|s| !s.trim().is_empty())
                        .unwrap_or_else(|| resolve_hid_display_name(dev, Some(driver_id)))
                } else {
                    resolve_hid_display_name(dev, Some(driver_id))
                };
                cache_store.record_reading(
                    key,
                    PersistedHidEntry {
                        reading,
                        vendor_id: dev.vendor_id,
                        product_id: dev.product_id,
                        product_name,
                        driver_id: driver_id.to_string(),
                        updated_at_ms: now_ms,
                    },
                );
            }
        }
    }

    let now_unix = unix_now();
    let snapshots = build_hid_snapshots_with_custom_rules(
        &vendor_devices,
        &cached_readings,
        Some(reading_timestamps),
        Some(&custom_rules),
        now_unix,
    );

    if let Ok(mut guard) = shared.observed_vendor_devices.lock() {
        *guard = vendor_devices.clone();
    }
    if let Ok(mut acc) = shared.accumulator.lock() {
        acc.update_hid_devices(snapshots, now_unix);
    }

    Some(vendor_devices)
}

fn spawn_hid_poller(
    initial_poll_interval: Duration,
    cache_path: Option<PathBuf>,
    shared: Arc<EngineSharedState>,
) -> std::io::Result<HidPollerHandle> {
    let (tx, rx) = mpsc::channel::<HidCommand>();
    let shutdown_flag = Arc::new(AtomicBool::new(false));
    let flag_for_thread = Arc::clone(&shutdown_flag);

    let join_handle = thread::Builder::new()
        .name("hid-poller".to_string())
        .spawn(move || {
            // SAFETY INVARIANT (ADR-0001): `Hid` is constructed, polled, and dropped strictly on
            // this dedicated `hid-poller` thread and never moves across threads.
            let mut hid_backend = Hid::new().ok();
            let mut cache_store = HidCacheStore::load(cache_path);
            let mut cached_readings: BTreeMap<String, CachedDeviceReading> = BTreeMap::new();
            let mut reading_timestamps: BTreeMap<String, u64> = BTreeMap::new();
            cache_store.preload_into_cache(&mut cached_readings, &mut reading_timestamps);
            let registry = DriverRegistry::new();
            let mut poll_interval = initial_poll_interval;
            let mut active_scan: Option<ActiveHidScan> = None;
            let mut next_regular_poll = Instant::now();

            loop {
                if flag_for_thread.load(Ordering::SeqCst) {
                    break;
                }

                if hid_backend.is_none() {
                    hid_backend = Hid::new().ok();
                }

                if active_scan.is_none() && Instant::now() >= next_regular_poll {
                    if let Some(hid) = hid_backend.as_mut() {
                        let _ = run_regular_hid_poll_cycle(
                            hid,
                            &registry,
                            &mut cache_store,
                            &mut cached_readings,
                            &mut reading_timestamps,
                            &shared,
                            &flag_for_thread,
                        );
                    }
                    next_regular_poll = Instant::now() + poll_interval;
                }

                if let Some(scan) = active_scan.as_mut() {
                    if let Some(hid) = hid_backend.as_mut() {
                        scan.tick(hid);
                    }
                    let captured_frames = scan.captured_frames;
                    let byte_candidates = scan.export_byte_candidates();
                    let session_id = scan.session_id;
                    let expired = scan.is_expired();

                    if let Ok(mut sm) = shared.unknown_scan.lock() {
                        sm.record_live_capture(session_id, captured_frames, byte_candidates);
                    }
                    if expired {
                        active_scan = None;
                        next_regular_poll = Instant::now();
                    }
                }

                let wait_timeout = if active_scan.is_some() {
                    Duration::from_millis(20)
                } else {
                    next_regular_poll.saturating_duration_since(Instant::now())
                };

                let first_cmd = match rx.recv_timeout(wait_timeout) {
                    Ok(cmd) => Some(cmd),
                    Err(mpsc::RecvTimeoutError::Timeout) => None,
                    Err(mpsc::RecvTimeoutError::Disconnected) => break,
                };

                let mut pending = Vec::new();
                if let Some(cmd) = first_cmd {
                    pending.push(cmd);
                }
                while let Ok(cmd) = rx.try_recv() {
                    pending.push(cmd);
                }

                let mut should_exit = false;
                for cmd in pending {
                    match cmd {
                        HidCommand::Shutdown => {
                            should_exit = true;
                            break;
                        }
                        HidCommand::PollNow | HidCommand::ReloadCustomProfiles => {
                            next_regular_poll = Instant::now();
                        }
                        HidCommand::SetPollInterval(new_interval) => {
                            poll_interval = new_interval;
                            next_regular_poll = Instant::now();
                        }
                        HidCommand::StopScan => {
                            active_scan = None;
                        }
                        HidCommand::StartScan {
                            session_id,
                            duration,
                            filter_vendor_id,
                            filter_product_id,
                        } => {
                            if hid_backend.is_none() {
                                hid_backend = Hid::new().ok();
                            }
                            if let Some(hid) = hid_backend.as_mut() {
                                let vendor_devices =
                                    hid.list_vendor_devices().unwrap_or_default();
                                if let Ok(mut guard) = shared.observed_vendor_devices.lock() {
                                    *guard = vendor_devices.clone();
                                }
                                let scan = ActiveHidScan::start(
                                    hid,
                                    &vendor_devices,
                                    &registry,
                                    session_id,
                                    duration,
                                    filter_vendor_id,
                                    filter_product_id,
                                );
                                let captured_frames = scan.captured_frames;
                                let byte_candidates = scan.export_byte_candidates();
                                if let Ok(mut sm) = shared.unknown_scan.lock() {
                                    sm.record_live_capture(
                                        session_id,
                                        captured_frames,
                                        byte_candidates,
                                    );
                                }
                                active_scan = Some(scan);
                            }
                        }
                    }
                }

                if should_exit {
                    break;
                }
            }

            // Explicit thread-local teardown before thread exit.
            drop(active_scan);
            cached_readings.clear();
            drop(hid_backend);
        })?;

    Ok(HidPollerHandle {
        tx: Mutex::new(tx),
        shutdown_flag,
        join_handle: Some(join_handle),
    })
}

/// Converts populated [`CachedDeviceReading`] entries and cold-start light-sleep placeholders
/// matching active vendor-page [`LogicalDevice`] handles into normalized [`UnifiedDeviceSnapshot`]
/// records, merging companion wired charging PIDs via [`hub_core_fork::cable::matching_dongle_pid`].
pub fn build_hid_snapshots_from_cache(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    build_hid_snapshots_with_timestamps(vendor_devices, cached_readings, None, now_unix)
}

/// Variant of [`build_hid_snapshots_from_cache`] accepting optional per-device last-reading Unix
/// timestamps so warm-started cached readings preserve their true observation age.
pub fn build_hid_snapshots_with_timestamps(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: Option<&BTreeMap<String, u64>>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    build_hid_snapshots_with_custom_rules(
        vendor_devices,
        cached_readings,
        reading_timestamps,
        None,
        now_unix,
    )
}

/// Variant of [`build_hid_snapshots_with_timestamps`] that also consults bound
/// [`CustomProfileRule`] labels for `hub_core::generic` devices.
pub fn build_hid_snapshots_with_custom_rules(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: Option<&BTreeMap<String, u64>>,
    custom_rules: Option<&BTreeMap<(u16, u16), CustomProfileRule>>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    let mut wired_dongle_keys: Vec<(u16, u16)> = Vec::new();
    for dev in vendor_devices {
        if let Some(dongle_pid) = matching_dongle_pid(dev.vendor_id, dev.product_id) {
            wired_dongle_keys.push((dev.vendor_id, dongle_pid));
        }
    }

    let mut out = Vec::new();
    for dev in vendor_devices {
        let key = hid_device_key(dev);
        let Some(cached) = cached_readings.get(&key) else {
            continue;
        };

        let is_wired_companion_present = wired_dongle_keys
            .iter()
            .any(|&(vid, pid)| vid == dev.vendor_id && pid == dev.product_id);

        let transport = if is_wired_companion_present {
            TransportKind::UsbWired
        } else {
            TransportKind::Usb24g
        };

        let (category, source_driver) = classify_hid_driver(dev);
        let matched_driver = source_driver
            .strip_prefix("hub_core::")
            .filter(|d| *d != "generic");
        let display_name = if matched_driver.is_none() {
            custom_rules
                .and_then(|map| map.get(&(dev.vendor_id, dev.product_id)))
                .map(|r| r.device_label.trim())
                .filter(|label| !label.is_empty())
                .map(ToOwned::to_owned)
                .unwrap_or_else(|| resolve_hid_display_name(dev, None))
        } else {
            resolve_hid_display_name(dev, matched_driver)
        };

        match cached.last_reading {
            Some(reading) => {
                let presence = if !cached.is_online {
                    PresenceState::Offline
                } else if cached.is_asleep {
                    PresenceState::Asleep
                } else {
                    PresenceState::Online
                };

                let capacity_pct = reading.capacity.min(100);
                let charging_state =
                    match (reading.charging, is_wired_companion_present, capacity_pct) {
                        (_, true, 100..) | (Some(true), _, 100..) => ChargingState::Full,
                        (_, true, _) | (Some(true), _, _) => ChargingState::Charging,
                        (Some(false), false, _) => ChargingState::Discharging,
                        (None, false, _) => ChargingState::Unknown,
                    };

                let last_updated_unix = reading_timestamps
                    .and_then(|map| map.get(&key).copied())
                    .filter(|&ts| ts > 0)
                    .unwrap_or(now_unix);

                out.push(UnifiedDeviceSnapshot {
                    id: key,
                    display_name,
                    category,
                    transport,
                    source_driver,
                    capacity_pct,
                    voltage_mv: reading.voltage_mv,
                    parts: reading.parts,
                    charging_state,
                    charging_confirmed_at_unix: matches!(
                        charging_state,
                        ChargingState::Charging | ChargingState::Full
                    )
                    .then_some(last_updated_unix),
                    presence,
                    last_updated_unix,
                    is_stale: !cached.is_online,
                    has_known_reading: true,
                    conflict_process: cached.conflict_process.clone(),
                });
            }
            None if cached.is_online && cached.is_asleep => {
                out.push(UnifiedDeviceSnapshot {
                    id: key,
                    display_name,
                    category,
                    transport,
                    source_driver,
                    capacity_pct: 0,
                    voltage_mv: None,
                    parts: None,
                    charging_state: ChargingState::Unknown,
                    charging_confirmed_at_unix: None,
                    presence: PresenceState::Asleep,
                    last_updated_unix: now_unix,
                    is_stale: false,
                    has_known_reading: false,
                    conflict_process: cached.conflict_process.clone(),
                });
            }
            None if cached.conflict_process.is_some() => {
                out.push(UnifiedDeviceSnapshot {
                    id: key,
                    display_name,
                    category,
                    transport,
                    source_driver,
                    capacity_pct: 0,
                    voltage_mv: None,
                    parts: None,
                    charging_state: ChargingState::Unknown,
                    charging_confirmed_at_unix: None,
                    presence: PresenceState::Offline,
                    last_updated_unix: now_unix,
                    is_stale: true,
                    has_known_reading: false,
                    conflict_process: cached.conflict_process.clone(),
                });
            }
            None => continue,
        }
    }
    out
}

fn resolve_hid_display_name(dev: &LogicalDevice, matched_driver: Option<&str>) -> String {
    let product = dev.product.trim();
    let manufacturer = dev.manufacturer.trim();
    if !product.is_empty() {
        if !manufacturer.is_empty()
            && !product
                .to_ascii_lowercase()
                .contains(&manufacturer.to_ascii_lowercase())
        {
            return format!("{manufacturer} {product}");
        }
        return product.to_string();
    }
    if !manufacturer.is_empty() {
        return format!("{manufacturer} 2.4G Receiver");
    }
    if let Some(driver) = matched_driver {
        return format!("{driver} ({:04X}:{:04X})", dev.vendor_id, dev.product_id);
    }
    format!("2.4G Device {:04X}:{:04X}", dev.vendor_id, dev.product_id)
}

/// Produces the stable deduplication key for a Vendor-Defined HID [`LogicalDevice`].
pub fn hid_device_key(dev: &LogicalDevice) -> String {
    if dev.serial.is_empty() {
        format!("hid:{:04x}:{:04x}", dev.vendor_id, dev.product_id)
    } else {
        format!(
            "hid:{:04x}:{:04x}:{}",
            dev.vendor_id, dev.product_id, dev.serial
        )
    }
}

fn classify_hid_driver(dev: &LogicalDevice) -> (DeviceCategory, String) {
    let matched_driver = DriverRegistry::new().detect(dev).map(|d| d.id());
    let driver_tag = match matched_driver {
        Some(id) => format!("hub_core::{id}"),
        None => "hub_core::generic".to_string(),
    };

    if let Some(dtype) = dev.device_type {
        let cat = match dtype {
            "mouse" => DeviceCategory::Mouse,
            "keyboard" => DeviceCategory::Keyboard,
            "headset" => DeviceCategory::Headset,
            "earbuds" => DeviceCategory::Earbuds,
            "controller" | "gamepad" => DeviceCategory::Controller,
            _ => DeviceCategory::Other,
        };
        if cat != DeviceCategory::Other {
            return (cat, driver_tag);
        }
    }

    match matched_driver {
        Some("kysona" | "mchose-mouse" | "bitmouse" | "darmoshark" | "zowie" | "msi-gm41" | "bloody") => {
            return (DeviceCategory::Mouse, driver_tag);
        }
        Some("compx" | "keychron" | "cherry" | "mchose") => {
            return (DeviceCategory::Keyboard, driver_tag);
        }
        Some("inzone") => {
            return (DeviceCategory::Earbuds, driver_tag);
        }
        Some("barracuda-x" | "pulse3d" | "audeze" | "turtle-beach" | "kraken-serial") => {
            return (DeviceCategory::Headset, driver_tag);
        }
        Some("playstation" | "nintendo" | "controllers") => {
            return (DeviceCategory::Controller, driver_tag);
        }
        _ => {}
    }

    let lower = dev.product.to_ascii_lowercase();
    if lower.contains("mouse") {
        (DeviceCategory::Mouse, driver_tag)
    } else if lower.contains("keyboard") || lower.contains("kbd") {
        (DeviceCategory::Keyboard, driver_tag)
    } else if lower.contains("headset") || lower.contains("audio") {
        (DeviceCategory::Headset, driver_tag)
    } else {
        (DeviceCategory::Other, driver_tag)
    }
}

/// Creates and initializes an [`OmniBatteryEngine`] from a UTF-8 JSON configuration string.
///
/// Spawns the isolated single-threaded `hid-poller` OS thread and (when compiled with
/// `idevice-backend`) the single-threaded Tokio `idevice` worker thread.
///
/// # Safety
/// `config_json` must either be `NULL` or point to a valid NUL-terminated UTF-8 C string.
/// The returned pointer must be released via [`ob_engine_destroy`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_create(config_json: *const c_char) -> *mut OmniBatteryEngine {
    catch_unwind(AssertUnwindSafe(|| {
        let cfg = if config_json.is_null() {
            EngineConfigPayload::default()
        } else {
            // SAFETY: caller upholds NUL-terminated C string contract when non-null.
            let raw = unsafe { CStr::from_ptr(config_json) }.to_string_lossy();
            serde_json::from_str::<EngineConfigPayload>(&raw).unwrap_or_default()
        };

        let host_name = cfg
            .host_name
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "macOS-Host".to_string());
        let hid_poll_sec = cfg
            .hid_poll_interval_sec
            .unwrap_or(HID_DEFAULT_POLL_INTERVAL_SECS)
            .clamp(HID_MIN_POLL_INTERVAL_SECS, HID_MAX_POLL_INTERVAL_SECS);
        let hid_poll_interval = Duration::from_secs(hid_poll_sec);
        let idevice_poll_interval = Duration::from_secs(
            cfg.idevice_poll_interval_sec
                .unwrap_or(IDEVICE_DEFAULT_POLL_INTERVAL_SECS)
                .clamp(15, 3600),
        );
        let start_workers = cfg.start_workers.unwrap_or(true);
        let cache_path = cfg
            .cache_path
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .map(PathBuf::from);
        let custom_profiles_path = cfg
            .custom_profiles_path
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .map(PathBuf::from);

        let custom_profiles = CustomProfilesStore::load(custom_profiles_path);

        let shared = Arc::new(EngineSharedState {
            accumulator: Mutex::new(SnapshotAccumulator::new(host_name, unix_now())),
            debounce: Mutex::new(RefreshDebounceGate::default()),
            unknown_scan: Mutex::new(UnknownScanStateMachine::new()),
            observed_vendor_devices: Mutex::new(Vec::new()),
            custom_profiles: Mutex::new(custom_profiles),
            poll_interval_sec: AtomicU64::new(hid_poll_sec),
        });

        let hid_worker = if start_workers {
            spawn_hid_poller(hid_poll_interval, cache_path, Arc::clone(&shared)).ok()
        } else {
            None
        };

        let idevice_worker = if start_workers {
            let shared_for_idevice = Arc::clone(&shared);
            spawn_idevice_worker(
                IdeviceWorkerConfig {
                    poll_interval: idevice_poll_interval,
                    per_device_timeout: Duration::from_secs(IDEVICE_PER_DEVICE_TIMEOUT_SECS),
                },
                Arc::new(move |devices| {
                    if let Ok(mut acc) = shared_for_idevice.accumulator.lock() {
                        acc.update_idevice_devices(devices, unix_now());
                    }
                }),
            )
            .ok()
        } else {
            None
        };

        Box::into_raw(Box::new(OmniBatteryEngine {
            shared,
            hid_worker,
            idevice_worker,
        }))
    }))
    .unwrap_or(ptr::null_mut())
}

/// Returns a heap-allocated NUL-terminated UTF-8 JSON string of the latest [`snapshot::UnifiedSnapshot`].
///
/// # Safety
/// `engine` must either be `NULL` or a live pointer returned by [`ob_engine_create`].
/// Non-null returned strings must be freed with [`ob_string_free`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_read_snapshot_json(
    engine: *const OmniBatteryEngine,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        // SAFETY: `engine` was created by `ob_engine_create` and has not been destroyed.
        let eng = unsafe { &*engine };
        let snap = eng
            .shared
            .accumulator
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .build_snapshot();
        let json = serde_json::to_string(&snap).unwrap_or_else(|_| "{}".to_string());
        into_c_string_ptr(json)
    }))
    .unwrap_or(ptr::null_mut())
}

/// Triggers an immediate debounced (`5` second window) refresh cycle on the background workers.
///
/// # Safety
/// `engine` must either be `NULL` or a live pointer returned by [`ob_engine_create`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_trigger_refresh(
    engine: *const OmniBatteryEngine,
    include_idevice: bool,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return;
        }
        // SAFETY: `engine` is a valid live handle.
        let eng = unsafe { &*engine };
        let decision = {
            let mut gate = eng
                .shared
                .debounce
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            gate.evaluate(include_idevice, Instant::now())
        };

        if decision.wake_hid
            && let Some(hid) = eng.hid_worker.as_ref()
        {
            hid.trigger_refresh();
        }
        if decision.wake_idevice
            && let Some(idevice) = eng.idevice_worker.as_ref()
        {
            idevice.trigger_refresh();
        }
        if (decision.wake_hid || decision.wake_idevice)
            && let Ok(mut acc) = eng.shared.accumulator.lock()
        {
            acc.touch(unix_now());
        }
    }));
}

/// Advances or inspects the 30-second unknown 2.4GHz HID scanner state machine, manages custom
/// `Generic` HID rules (`custom-profiles.v1.json`), and updates dynamic polling intervals.
///
/// Accepts optional JSON commands:
/// - `{"action":"start"|"poll"|"step"|"status"|"stop"|"cancel"|"reset"}` (or `NULL` for status)
/// - `{"action":"bind_rule","vendorId":...,"productId":...,"deviceLabel":...,"profile":{...}}`
/// - `{"action":"remove_rule","ruleId":"hid:..."}` or `{"action":"remove_rule","vendorId":...,"productId":...}`
/// - `{"action":"list_rules"}`
/// - `{"action":"set_poll_interval","intervalSec":30}`
///
/// # Safety
/// `engine` must either be `NULL` or a live pointer returned by [`ob_engine_create`];
/// `action_json` must be `NULL` or a valid NUL-terminated C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_unknown_scan_step_json(
    engine: *const OmniBatteryEngine,
    action_json: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        // SAFETY: `engine` is a valid live handle created by `ob_engine_create`.
        let eng = unsafe { &*engine };

        let raw_action = if action_json.is_null() {
            None
        } else {
            // SAFETY: caller guarantees `action_json` is a valid NUL-terminated C string.
            Some(unsafe { CStr::from_ptr(action_json) }.to_string_lossy())
        };

        let now = unix_now();
        let command = match UnknownScanStateMachine::parse_command(raw_action.as_deref()) {
            Ok(cmd) => cmd,
            Err(err) => {
                let rules = eng
                    .shared
                    .custom_profiles
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .list_rules();
                let resp = eng
                    .shared
                    .unknown_scan
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .error_response(err, rules);
                let json = serde_json::to_string(&resp)
                    .unwrap_or_else(|_| r#"{"status":"error","candidates":[]}"#.to_string());
                return into_c_string_ptr(json);
            }
        };

        let verb = command.action.trim().to_ascii_lowercase();
        let response = match verb.as_str() {
            "bind_rule" => {
                let (vendor_id, product_id, profile) =
                    match (command.vendor_id, command.product_id, command.profile) {
                        (Some(vid), Some(pid), Some(prof)) => (vid, pid, prof),
                        _ => {
                            let rules = eng
                                .shared
                                .custom_profiles
                                .lock()
                                .unwrap_or_else(|e| e.into_inner())
                                .list_rules();
                            let resp = eng
                                .shared
                                .unknown_scan
                                .lock()
                                .unwrap_or_else(|e| e.into_inner())
                                .error_response(
                                    "bind_rule requires vendorId, productId, and profile"
                                        .to_string(),
                                    rules,
                                );
                            let json = serde_json::to_string(&resp).unwrap_or_else(|_| {
                                r#"{"status":"error","candidates":[]}"#.to_string()
                            });
                            return into_c_string_ptr(json);
                        }
                    };

                let label = command.device_label.unwrap_or_default();
                let upsert_res = {
                    let mut store = eng
                        .shared
                        .custom_profiles
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    let res = store.upsert_rule(vendor_id, product_id, label, profile, now);
                    let rules = store.list_rules();
                    (res, rules)
                };

                match upsert_res {
                    (Ok(_), rules) => {
                        if let Some(hid) = eng.hid_worker.as_ref() {
                            hid.reload_custom_profiles();
                        }
                        eng.shared
                            .unknown_scan
                            .lock()
                            .unwrap_or_else(|e| e.into_inner())
                            .snapshot_with_extras(now, rules, None)
                    }
                    (Err(err), rules) => eng
                        .shared
                        .unknown_scan
                        .lock()
                        .unwrap_or_else(|e| e.into_inner())
                        .error_response(err, rules),
                }
            }
            "remove_rule" => {
                let remove_res = {
                    let mut store = eng
                        .shared
                        .custom_profiles
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    let res = store.remove_rule(
                        command.rule_id.as_deref(),
                        command.vendor_id,
                        command.product_id,
                    );
                    let rules = store.list_rules();
                    (res, rules)
                };

                match remove_res {
                    (Ok(_), rules) => {
                        if let Some(hid) = eng.hid_worker.as_ref() {
                            hid.reload_custom_profiles();
                        }
                        eng.shared
                            .unknown_scan
                            .lock()
                            .unwrap_or_else(|e| e.into_inner())
                            .snapshot_with_extras(now, rules, None)
                    }
                    (Err(err), rules) => eng
                        .shared
                        .unknown_scan
                        .lock()
                        .unwrap_or_else(|e| e.into_inner())
                        .error_response(err, rules),
                }
            }
            "list_rules" => {
                let rules = eng
                    .shared
                    .custom_profiles
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .list_rules();
                let current_interval = eng.shared.poll_interval_sec.load(Ordering::Relaxed);
                eng.shared
                    .unknown_scan
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .snapshot_with_extras(now, rules, Some(current_interval))
            }
            "set_poll_interval" => {
                let rules = eng
                    .shared
                    .custom_profiles
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .list_rules();
                match command.interval_sec {
                    Some(raw_secs) => {
                        let clamped =
                            raw_secs.clamp(HID_MIN_POLL_INTERVAL_SECS, HID_MAX_POLL_INTERVAL_SECS);
                        eng.shared
                            .poll_interval_sec
                            .store(clamped, Ordering::Relaxed);
                        if let Some(hid) = eng.hid_worker.as_ref() {
                            hid.set_poll_interval(Duration::from_secs(clamped));
                        }
                        if let Some(idevice) = eng.idevice_worker.as_ref() {
                            idevice.set_poll_interval(Duration::from_secs(clamped));
                        }
                        eng.shared
                            .unknown_scan
                            .lock()
                            .unwrap_or_else(|e| e.into_inner())
                            .snapshot_with_extras(now, rules, Some(clamped))
                    }
                    None => eng
                        .shared
                        .unknown_scan
                        .lock()
                        .unwrap_or_else(|e| e.into_inner())
                        .error_response(
                            "set_poll_interval requires intervalSec".to_string(),
                            rules,
                        ),
                }
            }
            _ => {
                let observed = eng
                    .shared
                    .observed_vendor_devices
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .clone();
                let rules = eng
                    .shared
                    .custom_profiles
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .list_rules();

                let (mut resp, active_session) = {
                    let mut sm = eng
                        .shared
                        .unknown_scan
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    let resp = sm.step_command(&command, &observed, now);
                    let active = sm.active_session_info();
                    (resp, active)
                };
                resp.custom_rules = rules;

                if let Some(hid) = eng.hid_worker.as_ref() {
                    match verb.as_str() {
                        "start" => {
                            if let Some(info) = active_session {
                                hid.start_scan(
                                    info.session_id,
                                    Duration::from_secs(info.duration_sec),
                                    info.filter_vendor_id,
                                    info.filter_product_id,
                                );
                            }
                        }
                        "stop" | "cancel" | "reset" => {
                            hid.stop_scan();
                        }
                        _ => {
                            if resp.status == UnknownScanStatus::Completed {
                                hid.stop_scan();
                            }
                        }
                    }
                }

                resp
            }
        };

        let json = serde_json::to_string(&response)
            .unwrap_or_else(|_| r#"{"status":"error","candidates":[]}"#.to_string());
        into_c_string_ptr(json)
    }))
    .unwrap_or(ptr::null_mut())
}

/// Releases a heap-allocated UTF-8 C string returned by this library.
///
/// # Safety
/// `ptr` must either be `NULL` or a pointer previously returned by [`ob_engine_read_snapshot_json`]
/// or [`ob_engine_unknown_scan_step_json`] that has not yet been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_string_free(ptr: *mut c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            // SAFETY: `ptr` was allocated via `CString::into_raw` in this crate.
            unsafe {
                drop(CString::from_raw(ptr));
            }
        }
    }));
}

/// Stops background workers gracefully and destroys the [`OmniBatteryEngine`] instance.
///
/// # Safety
/// `engine` must either be `NULL` or an owned pointer returned by [`ob_engine_create`] that
/// has not yet been destroyed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_destroy(engine: *mut OmniBatteryEngine) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !engine.is_null() {
            // SAFETY: `engine` was allocated via `Box::into_raw` in `ob_engine_create`.
            unsafe {
                drop(Box::from_raw(engine));
            }
        }
    }));
}

#[cfg(test)]
mod tests {
    use hub_core_fork::device::{group_vendor_only, Profile, RawCollectionInfo};
    use hub_core_fork::poller::PollOutcome;
    use hub_core_fork::Reading;
    use snapshot::UnifiedSnapshot;
    use unknown_scan::{UnknownScanResponse, UnknownScanStatus};

    use super::*;

    #[test]
    fn ffi_create_read_refresh_destroy_roundtrip() {
        let cfg = CString::new(r#"{"hostName":"Mac-mini-M4"}"#).unwrap();
        unsafe {
            let eng = ob_engine_create(cfg.as_ptr());
            assert!(!eng.is_null());

            ob_engine_trigger_refresh(eng, false);
            let raw_json = ob_engine_read_snapshot_json(eng);
            assert!(!raw_json.is_null());

            let parsed: UnifiedSnapshot =
                serde_json::from_str(&CStr::from_ptr(raw_json).to_string_lossy()).unwrap();
            assert_eq!(parsed.schema_version, 1);
            assert_eq!(parsed.host_name, "Mac-mini-M4");

            ob_string_free(raw_json);
            ob_engine_destroy(eng);
        }
    }

    #[test]
    fn refresh_debounce_gate_enforces_five_second_window_independently() {
        let mut gate = RefreshDebounceGate::default();
        let t0 = Instant::now();

        // First HID-only refresh succeeds.
        assert_eq!(
            gate.evaluate(false, t0),
            RefreshDecision {
                wake_hid: true,
                wake_idevice: false,
            }
        );

        // 2s later: HID is debounced, while first iDevice trigger is still permitted.
        assert_eq!(
            gate.evaluate(true, t0 + Duration::from_secs(2)),
            RefreshDecision {
                wake_hid: false,
                wake_idevice: true,
            }
        );

        // 4s after t0: both HID (4s < 5s) and iDevice (2s < 5s) are suppressed.
        assert_eq!(
            gate.evaluate(true, t0 + Duration::from_secs(4)),
            RefreshDecision {
                wake_hid: false,
                wake_idevice: false,
            }
        );

        // 5s after t0: HID is allowed again, iDevice (3s since t+2s) is still debounced.
        assert_eq!(
            gate.evaluate(true, t0 + Duration::from_secs(5)),
            RefreshDecision {
                wake_hid: true,
                wake_idevice: false,
            }
        );

        // 7s after t0: iDevice (5s since t+2s) is allowed again.
        assert_eq!(
            gate.evaluate(true, t0 + Duration::from_secs(7)),
            RefreshDecision {
                wake_hid: false,
                wake_idevice: true,
            }
        );
    }

    #[test]
    fn ffi_unknown_scan_step_routes_start_poll_stop_reset_and_error() {
        let cfg = CString::new(r#"{"hostName":"Mac-mini-M4","startWorkers":false}"#).unwrap();
        unsafe {
            let eng = ob_engine_create(cfg.as_ptr());
            assert!(!eng.is_null());

            // Inject an unrecognized vendor-page receiver (`0x1A2C:0x7FFF`, `0xFF01`).
            {
                let eng_ref = &*eng;
                let mut guard = eng_ref.shared.observed_vendor_devices.lock().unwrap();
                *guard = group_vendor_only(vec![RawCollectionInfo {
                    path: CString::new("dev-ff01").unwrap(),
                    vendor_id: 0x1A2C,
                    product_id: 0x7FFF,
                    serial: String::new(),
                    product: "2.4G Wireless Device".to_string(),
                    manufacturer: String::new(),
                    usage_page: 0xFF01,
                    usage: 0x0001,
                    interface: 2,
                }]);
            }

            let idle_ptr = ob_engine_unknown_scan_step_json(eng, ptr::null());
            let idle: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(idle_ptr).to_string_lossy()).unwrap();
            assert_eq!(idle.status, UnknownScanStatus::Idle);
            ob_string_free(idle_ptr);

            let start_cmd = CString::new(r#"{"action":"start","durationSec":30}"#).unwrap();
            let start_ptr = ob_engine_unknown_scan_step_json(eng, start_cmd.as_ptr());
            let started: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(start_ptr).to_string_lossy()).unwrap();
            assert_eq!(started.status, UnknownScanStatus::Scanning);
            assert_eq!(started.candidates.len(), 1);
            assert_eq!(started.candidates[0].vendor_hex, "0x1A2C");
            ob_string_free(start_ptr);

            let stop_cmd = CString::new(r#"{"action":"stop"}"#).unwrap();
            let stop_ptr = ob_engine_unknown_scan_step_json(eng, stop_cmd.as_ptr());
            let stopped: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(stop_ptr).to_string_lossy()).unwrap();
            assert_eq!(stopped.status, UnknownScanStatus::Stopped);
            ob_string_free(stop_ptr);

            let bad_cmd = CString::new("invalid-json").unwrap();
            let bad_ptr = ob_engine_unknown_scan_step_json(eng, bad_cmd.as_ptr());
            let errored: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(bad_ptr).to_string_lossy()).unwrap();
            assert_eq!(errored.status, UnknownScanStatus::Error);
            ob_string_free(bad_ptr);

            assert!(ob_engine_unknown_scan_step_json(ptr::null(), ptr::null()).is_null());
            ob_engine_destroy(eng);
        }
    }

    #[test]
    fn ffi_bind_list_remove_custom_rule_and_set_poll_interval_roundtrip() {
        let dir = std::env::temp_dir().join(format!(
            "omnibattery-ffi-custom-rules-test-{}",
            std::process::id()
        ));
        let profiles_path = dir.join("custom-profiles.v1.json");
        let cfg_str = format!(
            r#"{{"hostName":"Mac-mini-M4","startWorkers":false,"customProfilesPath":"{}"}}"#,
            profiles_path.display()
        );
        let cfg = CString::new(cfg_str).unwrap();

        unsafe {
            // Session 1: bind a valid vendor-page rule, reject a <0xFF00 rule, and update poll interval.
            let eng = ob_engine_create(cfg.as_ptr());
            assert!(!eng.is_null());

            let bad_rule_cmd = CString::new(
                r#"{"action":"bind_rule","vendorId":6700,"productId":32767,"deviceLabel":"Bad","profile":{"usagePage":1,"usage":6,"reportKind":"input","reportId":4,"readLength":4,"trigger":null,"byteOffset":2,"scaleMin":0,"scaleMax":100}}"#,
            )
            .unwrap();
            let bad_ptr = ob_engine_unknown_scan_step_json(eng, bad_rule_cmd.as_ptr());
            let bad_resp: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(bad_ptr).to_string_lossy()).unwrap();
            assert_eq!(bad_resp.status, UnknownScanStatus::Error);
            assert!(bad_resp.error.unwrap().contains("0xFF00"));
            ob_string_free(bad_ptr);

            let bind_cmd = CString::new(
                r#"{"action":"bind_rule","vendorId":6700,"productId":32767,"deviceLabel":"Custom 2.4G Keyboard","profile":{"usagePage":65281,"usage":1,"reportKind":"input","reportId":4,"readLength":4,"trigger":[0,0,0,0],"byteOffset":2,"scaleMin":0,"scaleMax":100}}"#,
            )
            .unwrap();
            let bind_ptr = ob_engine_unknown_scan_step_json(eng, bind_cmd.as_ptr());
            let bind_resp: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(bind_ptr).to_string_lossy()).unwrap();
            assert_ne!(bind_resp.status, UnknownScanStatus::Error);
            assert_eq!(bind_resp.custom_rules.len(), 1);
            assert_eq!(bind_resp.custom_rules[0].id, "hid:1a2c:7fff");
            assert_eq!(bind_resp.custom_rules[0].device_label, "Custom 2.4G Keyboard");
            ob_string_free(bind_ptr);

            let poll_cmd = CString::new(r#"{"action":"set_poll_interval","intervalSec":45}"#).unwrap();
            let poll_ptr = ob_engine_unknown_scan_step_json(eng, poll_cmd.as_ptr());
            let poll_resp: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(poll_ptr).to_string_lossy()).unwrap();
            assert_eq!(poll_resp.poll_interval_sec, Some(45));
            ob_string_free(poll_ptr);

            ob_engine_destroy(eng);

            // Session 2: reload from custom-profiles.v1.json, list, then remove.
            let eng2 = ob_engine_create(cfg.as_ptr());
            assert!(!eng2.is_null());

            let list_cmd = CString::new(r#"{"action":"list_rules"}"#).unwrap();
            let list_ptr = ob_engine_unknown_scan_step_json(eng2, list_cmd.as_ptr());
            let listed: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(list_ptr).to_string_lossy()).unwrap();
            assert_eq!(listed.custom_rules.len(), 1);
            assert_eq!(listed.custom_rules[0].profile.byte_offset, 2);
            ob_string_free(list_ptr);

            let rm_cmd = CString::new(r#"{"action":"remove_rule","ruleId":"hid:1a2c:7fff"}"#).unwrap();
            let rm_ptr = ob_engine_unknown_scan_step_json(eng2, rm_cmd.as_ptr());
            let removed: UnknownScanResponse =
                serde_json::from_str(&CStr::from_ptr(rm_ptr).to_string_lossy()).unwrap();
            assert!(removed.custom_rules.is_empty());
            ob_string_free(rm_ptr);

            ob_engine_destroy(eng2);
        }

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn custom_generic_rule_populates_generic_snapshot_label_and_driver() {
        let devices = group_vendor_only(vec![RawCollectionInfo {
            path: CString::new("custom-ff01").unwrap(),
            vendor_id: 0x1A2C,
            product_id: 0x7FFF,
            serial: String::new(),
            product: String::new(),
            manufacturer: String::new(),
            usage_page: 0xFF01,
            usage: 0x0001,
            interface: 2,
        }]);

        let mut cached = BTreeMap::new();
        let mut entry = CachedDeviceReading::default();
        entry.apply(PollOutcome::Online(Reading::level(75)));
        cached.insert("hid:1a2c:7fff".to_string(), entry);

        let mut rules = BTreeMap::new();
        rules.insert(
            (0x1A2C, 0x7FFF),
            CustomProfileRule {
                id: "hid:1a2c:7fff".to_string(),
                vendor_id: 0x1A2C,
                product_id: 0x7FFF,
                vendor_hex: "0x1A2C".to_string(),
                product_hex: "0x7FFF".to_string(),
                device_label: "My 2.4G Keyboard".to_string(),
                profile: Profile {
                    usage_page: 0xFF01,
                    usage: Some(0x0001),
                    report_kind: "input".to_string(),
                    report_id: 0x04,
                    read_length: 4,
                    trigger: None,
                    byte_offset: 2,
                    scale_min: 0.0,
                    scale_max: 100.0,
                },
                saved_at_unix: 1_797_850_000,
            },
        );

        let snapshots = build_hid_snapshots_with_custom_rules(
            &devices,
            &cached,
            None,
            Some(&rules),
            1_797_850_100,
        );
        assert_eq!(snapshots.len(), 1);
        assert_eq!(snapshots[0].display_name, "My 2.4G Keyboard");
        assert_eq!(snapshots[0].source_driver, "hub_core::generic");
        assert_eq!(snapshots[0].capacity_pct, 75);
        assert!(snapshots[0].has_known_reading);
    }

    #[test]
    fn hid_cache_conversion_preserves_asleep_reading_and_merges_wired_cable_charging() {
        let devices = group_vendor_only(vec![
            RawCollectionInfo {
                path: CString::new("vgn-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("vgn-ff04").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("vgn-wired").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF501,
                serial: String::new(),
                product: "VGN Mouse Wired".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
        ]);

        let mut cached = BTreeMap::new();
        let mut entry = CachedDeviceReading::default();
        entry.apply(PollOutcome::Online(Reading::new(84, false).with_voltage(4030)));
        entry.apply(PollOutcome::Asleep);
        cached.insert("hid:3554:f503".to_string(), entry);

        let snapshots = build_hid_snapshots_from_cache(&devices, &cached, 1_700_000_000);
        assert_eq!(snapshots.len(), 1);
        let mouse = &snapshots[0];
        assert_eq!(mouse.id, "hid:3554:f503");
        assert_eq!(mouse.capacity_pct, 84);
        assert_eq!(mouse.voltage_mv, Some(4030));
        assert_eq!(mouse.presence, PresenceState::Asleep);
        assert_eq!(mouse.transport, TransportKind::UsbWired);
        assert_eq!(mouse.charging_state, ChargingState::Charging);
        assert_eq!(mouse.source_driver, "hub_core::kysona");
        assert!(mouse.has_known_reading);
    }

    #[test]
    fn cold_start_asleep_receiver_without_history_emits_unknown_reading_placeholder() {
        let devices = group_vendor_only(vec![RawCollectionInfo {
            path: CString::new("vgn-ff02").unwrap(),
            vendor_id: 0x3554,
            product_id: 0xF503,
            serial: String::new(),
            product: "VGN Mouse 2.4G Receiver".to_string(),
            manufacturer: "Compx".to_string(),
            usage_page: 0xFF02,
            usage: 0x0002,
            interface: 1,
        }]);

        let mut cached = BTreeMap::new();
        let mut entry = CachedDeviceReading::default();
        entry.apply(PollOutcome::Asleep);
        cached.insert("hid:3554:f503".to_string(), entry);

        let snapshots = build_hid_snapshots_from_cache(&devices, &cached, 1_797_838_900);
        assert_eq!(snapshots.len(), 1);
        let mouse = &snapshots[0];
        assert_eq!(mouse.id, "hid:3554:f503");
        assert_eq!(mouse.display_name, "Compx VGN Mouse 2.4G Receiver");
        assert_eq!(mouse.category, DeviceCategory::Mouse);
        assert_eq!(mouse.transport, TransportKind::Usb24g);
        assert_eq!(mouse.source_driver, "hub_core::kysona");
        assert_eq!(mouse.capacity_pct, 0);
        assert_eq!(mouse.voltage_mv, None);
        assert_eq!(mouse.charging_state, ChargingState::Unknown);
        assert_eq!(mouse.presence, PresenceState::Asleep);
        assert_eq!(mouse.last_updated_unix, 1_797_838_900);
        assert!(!mouse.is_stale);
        assert!(!mouse.has_known_reading);
    }

    #[test]
    fn persisted_awake_reading_hydrates_asleep_snapshot_after_restart() {
        let devices = group_vendor_only(vec![RawCollectionInfo {
            path: CString::new("vgn-ff02").unwrap(),
            vendor_id: 0x3554,
            product_id: 0xF503,
            serial: String::new(),
            product: "VGN Mouse 2.4G Receiver".to_string(),
            manufacturer: "Compx".to_string(),
            usage_page: 0xFF02,
            usage: 0x0002,
            interface: 1,
        }]);

        let dir = std::env::temp_dir().join(format!(
            "omnibattery-engine-restart-test-{}",
            std::process::id()
        ));
        let cache_path = dir.join("hid-cache.v1.json");

        // Session 1: awake reading persisted atomically.
        {
            let mut store = HidCacheStore::load(Some(cache_path.clone()));
            assert!(store.record_reading(
                "hid:3554:f503".to_string(),
                PersistedHidEntry {
                    reading: Reading::new(84, false).with_voltage(4030),
                    vendor_id: 0x3554,
                    product_id: 0xF503,
                    product_name: "Compx VGN Mouse 2.4G Receiver".to_string(),
                    driver_id: "kysona".to_string(),
                    updated_at_ms: 1_797_838_000_000,
                },
            ));
        }

        // Session 2: cold restart loads cache; receiver responds Asleep.
        let reloaded = HidCacheStore::load(Some(cache_path));
        let mut cached = BTreeMap::new();
        let mut timestamps = BTreeMap::new();
        reloaded.preload_into_cache(&mut cached, &mut timestamps);
        cached
            .entry("hid:3554:f503".to_string())
            .or_default()
            .apply(PollOutcome::Asleep);

        let snapshots = build_hid_snapshots_with_timestamps(
            &devices,
            &cached,
            Some(&timestamps),
            1_797_838_900,
        );
        assert_eq!(snapshots.len(), 1);
        let mouse = &snapshots[0];
        assert!(mouse.has_known_reading);
        assert_eq!(mouse.capacity_pct, 84);
        assert_eq!(mouse.voltage_mv, Some(4030));
        assert_eq!(mouse.presence, PresenceState::Asleep);
        assert_eq!(mouse.last_updated_unix, 1_797_838_000);
        assert!(!mouse.is_stale);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn ffi_create_accepts_optional_cache_path_payload() {
        let dir = std::env::temp_dir().join(format!(
            "omnibattery-ffi-cache-path-test-{}",
            std::process::id()
        ));
        let cache_path = dir.join("hid-cache.v1.json");
        let cfg_str = format!(
            r#"{{"hostName":"Mac-mini-M4","startWorkers":false,"cachePath":"{}"}}"#,
            cache_path.display()
        );
        let cfg = CString::new(cfg_str).unwrap();
        unsafe {
            let eng = ob_engine_create(cfg.as_ptr());
            assert!(!eng.is_null());
            ob_engine_destroy(eng);
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn injected_vendor_processes_surface_conflict_process_in_snapshot_json() {
        use hub_core_fork::platform::processes;
        use hub_core_fork::poller::diagnose_poll_result;

        // Serialize access to the global injected process list inside this test.
        processes::set_running_processes(Some(vec![
            "/Applications/lghub.app/Contents/MacOS/lghub_agent".to_string(),
            "Razer Synapse 3".to_string(),
            "iCUE".to_string(),
            "SteelSeries GG".to_string(),
        ]));

        let devices = group_vendor_only(vec![
            // Logitech Lightspeed receiver (0x046D) -> matches G Hub (`lghub_agent`)
            RawCollectionInfo {
                path: CString::new("logi-ff00").unwrap(),
                vendor_id: 0x046D,
                product_id: 0xC547,
                serial: "logi1".to_string(),
                product: "PRO X SUPERLIGHT Receiver".to_string(),
                manufacturer: "Logitech".to_string(),
                usage_page: 0xFF00,
                usage: 0x0002,
                interface: 2,
            },
            // Razer HyperSpeed dongle (0x1532) -> matches `Razer Synapse 3`
            RawCollectionInfo {
                path: CString::new("razer-ff00").unwrap(),
                vendor_id: 0x1532,
                product_id: 0x00B2,
                serial: "rzr1".to_string(),
                product: "Razer Viper V2 Pro".to_string(),
                manufacturer: "Razer".to_string(),
                usage_page: 0xFF00,
                usage: 0x0001,
                interface: 1,
            },
            // Corsair receiver (0x1B1C) -> matches `iCUE`
            RawCollectionInfo {
                path: CString::new("corsair-ff42").unwrap(),
                vendor_id: 0x1B1C,
                product_id: 0x1B7A,
                serial: "crs1".to_string(),
                product: "CORSAIR SLIPSTREAM Receiver".to_string(),
                manufacturer: "Corsair".to_string(),
                usage_page: 0xFF42,
                usage: 0x0001,
                interface: 1,
            },
            // SteelSeries receiver (0x1038) -> matches `SteelSeries GG`
            RawCollectionInfo {
                path: CString::new("ss-ffc0").unwrap(),
                vendor_id: 0x1038,
                product_id: 0x12E0,
                serial: "ss1".to_string(),
                product: "Arctis Nova Pro Wireless".to_string(),
                manufacturer: "SteelSeries".to_string(),
                usage_page: 0xFFC0,
                usage: 0x0001,
                interface: 3,
            },
            // Compx VGN receiver (0x3554) -> no matching official conflicting process
            RawCollectionInfo {
                path: CString::new("vgn-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: "vgn1".to_string(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
        ]);

        let mut cached = BTreeMap::new();

        // 1) Logitech has a cached reading, then times out -> preserves 78% + Asleep + lghub_agent.
        let mut logi = CachedDeviceReading::default();
        logi.apply_report(diagnose_poll_result(
            Ok(hub_core_fork::Reading::new(78, false)),
            false,
            0x046D,
            Some("hidpp"),
        ));
        logi.apply_report(diagnose_poll_result(
            Err("timeout waiting for battery response".into()),
            true,
            0x046D,
            Some("hidpp"),
        ));
        cached.insert("hid:046d:c547:logi1".to_string(), logi);

        // 2) Razer cold-start poll refused/timed out -> Offline placeholder + Razer Synapse 3.
        let mut razer = CachedDeviceReading::default();
        razer.apply_report(diagnose_poll_result(
            Err("Cannot open hid device".into()),
            false,
            0x1532,
            Some("razer"),
        ));
        cached.insert("hid:1532:00b2:rzr1".to_string(), razer);

        // 3) Corsair cold-start poll timed out -> Offline placeholder + iCUE.
        let mut corsair = CachedDeviceReading::default();
        corsair.apply_report(diagnose_poll_result(
            Err("timeout waiting for battery response".into()),
            false,
            0x1B1C,
            Some("corsair-nxp"),
        ));
        cached.insert("hid:1b1c:1b7a:crs1".to_string(), corsair);

        // 4) SteelSeries cold-start not answering -> Asleep placeholder + SteelSeries GG.
        let mut steelseries = CachedDeviceReading::default();
        steelseries.apply_report(diagnose_poll_result(
            Err("headset is not answering".into()),
            false,
            0x1038,
            Some("tabled"),
        ));
        cached.insert("hid:1038:12e0:ss1".to_string(), steelseries);

        // 5) Compx VGN healthy online reading -> no conflict_process field in JSON.
        let mut vgn = CachedDeviceReading::default();
        vgn.apply_report(diagnose_poll_result(
            Ok(hub_core_fork::Reading::new(84, false)),
            false,
            0x3554,
            Some("kysona"),
        ));
        cached.insert("hid:3554:f503:vgn1".to_string(), vgn);

        let snapshots = build_hid_snapshots_from_cache(&devices, &cached, 1_797_900_000);
        processes::set_running_processes(None);

        assert_eq!(snapshots.len(), 5);

        let by_id: BTreeMap<&str, &UnifiedDeviceSnapshot> =
            snapshots.iter().map(|s| (s.id.as_str(), s)).collect();

        let logi_snap = by_id["hid:046d:c547:logi1"];
        assert_eq!(logi_snap.capacity_pct, 78);
        assert_eq!(logi_snap.presence, PresenceState::Asleep);
        assert!(logi_snap.has_known_reading);
        assert_eq!(logi_snap.conflict_process.as_deref(), Some("lghub_agent"));

        let razer_snap = by_id["hid:1532:00b2:rzr1"];
        assert_eq!(razer_snap.presence, PresenceState::Offline);
        assert!(!razer_snap.has_known_reading);
        assert_eq!(
            razer_snap.conflict_process.as_deref(),
            Some("Razer Synapse 3")
        );

        let corsair_snap = by_id["hid:1b1c:1b7a:crs1"];
        assert_eq!(corsair_snap.conflict_process.as_deref(), Some("iCUE"));

        let ss_snap = by_id["hid:1038:12e0:ss1"];
        assert_eq!(ss_snap.presence, PresenceState::Asleep);
        assert_eq!(ss_snap.conflict_process.as_deref(), Some("SteelSeries GG"));

        let vgn_snap = by_id["hid:3554:f503:vgn1"];
        assert_eq!(vgn_snap.conflict_process, None);
        let vgn_json = serde_json::to_string(vgn_snap).unwrap();
        assert!(!vgn_json.contains("conflictProcess"));

        let logi_json = serde_json::to_string(logi_snap).unwrap();
        assert!(logi_json.contains("\"conflictProcess\":\"lghub_agent\""));

        // Verify recovery clears conflict_process from JSON.
        cached
            .get_mut("hid:046d:c547:logi1")
            .unwrap()
            .apply_report(diagnose_poll_result(
                Ok(hub_core_fork::Reading::new(79, false)),
                true,
                0x046D,
                Some("hidpp"),
            ));
        let recovered = build_hid_snapshots_from_cache(&devices, &cached, 1_797_900_030);
        let logi_recovered = recovered
            .iter()
            .find(|s| s.id == "hid:046d:c547:logi1")
            .unwrap();
        assert_eq!(logi_recovered.presence, PresenceState::Online);
        assert_eq!(logi_recovered.capacity_pct, 79);
        assert_eq!(logi_recovered.conflict_process, None);
        assert!(!serde_json::to_string(logi_recovered)
            .unwrap()
            .contains("conflictProcess"));
    }
}
