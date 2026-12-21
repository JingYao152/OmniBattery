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

pub mod idevice_worker;
pub mod snapshot;
pub mod unknown_scan;

use std::collections::BTreeMap;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use hub_core_fork::cable::matching_dongle_pid;
use hub_core_fork::device::LogicalDevice;
use hub_core_fork::hid::Hid;
use hub_core_fork::poller::CachedDeviceReading;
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
use unknown_scan::UnknownScanStateMachine;

/// Minimum cooldown (`5` seconds) between consecutive manual refresh wakeups issued via
/// [`ob_engine_trigger_refresh`].
pub const REFRESH_DEBOUNCE_SECS: u64 = 5;

/// Default background polling cadence (`30` seconds) for the `hid-poller` OS thread.
pub const HID_DEFAULT_POLL_INTERVAL_SECS: u64 = 30;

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

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct EngineConfigPayload {
    #[serde(default)]
    host_name: Option<String>,
    #[serde(default)]
    hid_poll_interval_sec: Option<u64>,
    #[serde(default)]
    idevice_poll_interval_sec: Option<u64>,
    #[serde(default)]
    start_workers: Option<bool>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum HidCommand {
    PollNow,
    Shutdown,
}

struct HidPollerHandle {
    tx: Mutex<mpsc::Sender<HidCommand>>,
    shutdown_flag: Arc<AtomicBool>,
    join_handle: Option<JoinHandle<()>>,
}

impl HidPollerHandle {
    fn trigger_refresh(&self) {
        if let Ok(tx) = self.tx.lock() {
            let _ = tx.send(HidCommand::PollNow);
        }
    }

    fn shutdown(&mut self) {
        self.shutdown_flag.store(true, Ordering::SeqCst);
        if let Ok(tx) = self.tx.lock() {
            let _ = tx.send(HidCommand::Shutdown);
        }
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

fn into_c_string_ptr(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{}").expect("static valid json"))
        .into_raw()
}

fn spawn_hid_poller(
    poll_interval: Duration,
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
            let mut cached_readings: BTreeMap<String, CachedDeviceReading> = BTreeMap::new();
            let registry = DriverRegistry::new();

            loop {
                if flag_for_thread.load(Ordering::SeqCst) {
                    break;
                }

                if hid_backend.is_none() {
                    hid_backend = Hid::new().ok();
                }

                if let Some(hid) = hid_backend.as_mut()
                    && let Ok(vendor_devices) = hid.list_vendor_devices()
                {
                    for dev in &vendor_devices {
                        if flag_for_thread.load(Ordering::SeqCst) {
                            break;
                        }
                        let key = hid_device_key(dev);
                        let ever_read = cached_readings
                            .get(&key)
                            .is_some_and(|c| c.last_reading.is_some());
                        if let Some((_driver_id, outcome)) =
                            registry.poll_device(hid, dev, None, ever_read)
                        {
                            cached_readings.entry(key).or_default().apply(outcome);
                        }
                    }

                    let now_unix = unix_now();
                    let snapshots =
                        build_hid_snapshots_from_cache(&vendor_devices, &cached_readings, now_unix);

                    if let Ok(mut guard) = shared.observed_vendor_devices.lock() {
                        *guard = vendor_devices;
                    }
                    if let Ok(mut acc) = shared.accumulator.lock() {
                        acc.update_hid_devices(snapshots, now_unix);
                    }
                }

                match rx.recv_timeout(poll_interval) {
                    Ok(HidCommand::Shutdown) | Err(mpsc::RecvTimeoutError::Disconnected) => break,
                    Ok(HidCommand::PollNow) | Err(mpsc::RecvTimeoutError::Timeout) => {
                        // Drain any coalesced PollNow commands without losing a trailing Shutdown.
                        while let Ok(cmd) = rx.try_recv() {
                            if cmd == HidCommand::Shutdown {
                                drop(hid_backend);
                                return;
                            }
                        }
                    }
                }
            }

            // Explicit thread-local teardown before thread exit.
            cached_readings.clear();
            drop(hid_backend);
        })?;

    Ok(HidPollerHandle {
        tx: Mutex::new(tx),
        shutdown_flag,
        join_handle: Some(join_handle),
    })
}

/// Converts any populated [`CachedDeviceReading`] entries matching active vendor-page
/// [`LogicalDevice`] handles into normalized [`UnifiedDeviceSnapshot`] records, merging companion
/// wired charging PIDs via [`hub_core_fork::cable::matching_dongle_pid`].
pub fn build_hid_snapshots_from_cache(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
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
        let Some(reading) = cached.last_reading else {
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

        let presence = if !cached.is_online {
            PresenceState::Offline
        } else if cached.is_asleep {
            PresenceState::Asleep
        } else {
            PresenceState::Online
        };

        let capacity_pct = reading.capacity.min(100);
        let charging_state = match (reading.charging, is_wired_companion_present, capacity_pct) {
            (_, true, 100..) | (Some(true), _, 100..) => ChargingState::Full,
            (_, true, _) | (Some(true), _, _) => ChargingState::Charging,
            (Some(false), false, _) => ChargingState::Discharging,
            (None, false, _) => ChargingState::Unknown,
        };

        let (category, source_driver) = classify_hid_driver(dev);
        let display_name = if dev.product.trim().is_empty() {
            format!("2.4G Device {:04X}:{:04X}", dev.vendor_id, dev.product_id)
        } else {
            dev.product.trim().to_string()
        };

        out.push(UnifiedDeviceSnapshot {
            id: key,
            display_name,
            category,
            transport,
            source_driver,
            capacity_pct: reading.capacity.min(100),
            voltage_mv: reading.voltage_mv,
            parts: reading.parts,
            charging_state,
            charging_confirmed_at_unix: matches!(
                charging_state,
                ChargingState::Charging | ChargingState::Full
            )
            .then_some(now_unix),
            presence,
            last_updated_unix: now_unix,
            is_stale: !cached.is_online,
        });
    }
    out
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
        let hid_poll_interval = Duration::from_secs(
            cfg.hid_poll_interval_sec
                .unwrap_or(HID_DEFAULT_POLL_INTERVAL_SECS)
                .clamp(5, 300),
        );
        let idevice_poll_interval = Duration::from_secs(
            cfg.idevice_poll_interval_sec
                .unwrap_or(IDEVICE_DEFAULT_POLL_INTERVAL_SECS)
                .clamp(15, 600),
        );
        let start_workers = cfg.start_workers.unwrap_or(true);

        let shared = Arc::new(EngineSharedState {
            accumulator: Mutex::new(SnapshotAccumulator::new(host_name, unix_now())),
            debounce: Mutex::new(RefreshDebounceGate::default()),
            unknown_scan: Mutex::new(UnknownScanStateMachine::new()),
            observed_vendor_devices: Mutex::new(Vec::new()),
        });

        let hid_worker = if start_workers {
            spawn_hid_poller(hid_poll_interval, Arc::clone(&shared)).ok()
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

/// Advances or inspects the 30-second unknown 2.4GHz HID scanner state machine.
///
/// Accepts optional JSON commands such as `{"action":"start"}`, `{"action":"poll"}`,
/// `{"action":"stop"}`, `{"action":"reset"}`, or `NULL` for a status query.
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

        let observed = eng
            .shared
            .observed_vendor_devices
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();

        let response = eng
            .shared
            .unknown_scan
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .step_json(raw_action.as_deref(), &observed, unix_now());

        if response.status == unknown_scan::UnknownScanStatus::Scanning
            && let Some(hid) = eng.hid_worker.as_ref()
        {
            hid.trigger_refresh();
        }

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
    use hub_core_fork::device::{group_vendor_only, RawCollectionInfo};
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
    }
}
