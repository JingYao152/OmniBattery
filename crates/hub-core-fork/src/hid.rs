//! Single-threaded HID session pool enforcing the macOS Vendor UsagePage (`>= 0xFF00`) guard.
//!
//! # Thread-Safety & Handle Lifecycle Invariants
//! - All [`Hid`] calls MUST execute on the single dedicated `hid-poller` thread that owns [`Hid`].
//! - Handles stay cached across polls keyed by collection path, with a monotonic process-wide
//!   `generation` counter ([`Hid::generation`]) incremented on every open.
//! - If a timed-out `read_timeout` returns `0` bytes (or a write times out without completing), the
//!   handle is marked busy; when forgotten or when [`Hid`] drops, busy handles are parked instead
//!   of closed so pending kernel I/O never touches freed buffers.
//! - Enumeration ([`Hid::list`] and [`Hid::list_vendor_devices`]) strictly filters
//!   `UsagePage >= 0xFF00` via [`is_vendor_usage_page`], guaranteeing zero macOS Input Monitoring
//!   TCC prompts and zero `kIOReturnExclusiveAccess` collisions.

use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

#[cfg(feature = "hw-hid")]
use hidapi::{HidApi, HidDevice, HidError};

use crate::device::{group_vendor_only, is_vendor_usage_page, LogicalDevice, RawInfo};
use crate::Res;

pub use crate::platform::report::{Failure as OwnFailure, OwnHandle};

/// Maximum number of queued input reports drained in one [`Hid::read_queued`] call.
const MAX_QUEUED_FRAMES: usize = 64;
/// Input report buffer size (larger than any supported vendor HID report).
const READ_BUFFER: usize = 4096;

/// Default time budget (`6000ms`) for transient [`Hid::send_output_report`] control transfers.
pub const OUTPUT_REPORT_LIMIT: Duration = Duration::from_millis(6000);

/// Error text returned when reading an input report fails.
pub const ERR_READ: &str = "could not read data from device";
/// Error text returned when writing an output report fails.
pub const ERR_WRITE: &str = "Cannot write to hid device";
/// Error text returned when fetching a feature report fails.
pub const ERR_GET_FEATURE: &str = "could not get feature report from device";
/// Error text returned when sending a feature report fails.
pub const ERR_SEND_FEATURE: &str = "could not send feature report to device";
/// Error text returned when a control-pipe output report fails.
pub const ERR_SEND_OUTPUT: &str = "could not send output report to device";

/// Monotonic process-wide handle generation counter.
static GENERATIONS: AtomicU64 = AtomicU64::new(0);

/// Thread-confined HID session manager owning cached `HidDevice` handles per vendor collection path.
pub struct Hid {
    #[cfg(feature = "hw-hid")]
    api: HidApi,
    #[cfg(feature = "hw-hid")]
    sessions: Sessions<HidDevice>,
    #[cfg(not(feature = "hw-hid"))]
    sessions: Sessions<()>,
}

impl Hid {
    /// Initializes the OS HID backend (`IOHIDManager` on macOS).
    ///
    /// # Errors
    /// Returns an error string if `hidapi` fails to initialize.
    pub fn new() -> Res<Self> {
        #[cfg(feature = "hw-hid")]
        {
            let api = HidApi::new().map_err(|e| format!("HID unavailable: {e}"))?;
            Ok(Hid {
                api,
                sessions: Sessions::default(),
            })
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            Ok(Hid {
                sessions: Sessions::default(),
            })
        }
    }

    /// Enumerates connected USB / 2.4GHz devices exposing at least one Vendor-Defined HID
    /// collection (`UsagePage >= 0xFF00`).
    ///
    /// Boot keyboard (`0x01:0x06`), mouse (`0x01:0x02`), and consumer (`0x0C`) collections are
    /// dropped prior to grouping so macOS never prompts for Input Monitoring TCC permissions.
    ///
    /// # Errors
    /// Returns an error string if the OS HID device list refresh fails.
    pub fn list(&mut self) -> Res<Vec<LogicalDevice>> {
        #[cfg(feature = "hw-hid")]
        {
            self.api
                .refresh_devices()
                .map_err(|e| format!("could not list HID devices: {e}"))?;
            let raw = self
                .api
                .device_list()
                .filter(|i| is_vendor_usage_page(i.usage_page()))
                .map(|i| RawInfo {
                    path: i.path().to_owned(),
                    vendor_id: i.vendor_id(),
                    product_id: i.product_id(),
                    serial: i.serial_number().unwrap_or("").to_string(),
                    product: i.product_string().unwrap_or("").to_string(),
                    manufacturer: i.manufacturer_string().unwrap_or("").to_string(),
                    usage_page: i.usage_page(),
                    usage: i.usage(),
                    interface: i.interface_number(),
                });
            Ok(group_vendor_only(raw))
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            Ok(Vec::new())
        }
    }

    /// Compatibility alias for [`Hid::list`], returning only Vendor-Defined (`>= 0xFF00`) devices.
    ///
    /// # Errors
    /// Returns an error string if the OS HID device list refresh fails.
    pub fn list_vendor_devices(&mut self) -> Res<Vec<LogicalDevice>> {
        self.list()
    }

    /// Opens and caches a long-lived handle for `path` if not already open.
    ///
    /// # Errors
    /// Returns an error string if `path` cannot be opened by the OS HID backend.
    pub fn acquire(&mut self, path: &CStr) -> Res<()> {
        #[cfg(feature = "hw-hid")]
        {
            if self.sessions.dev(path).is_none() {
                let dev = self.api.open_path(path).map_err(|_| cannot_open(path))?;
                self.sessions.open(path, dev);
            }
            Ok(())
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            Err(cannot_open(path))
        }
    }

    /// Returns the monotonic generation ID of the currently cached handle for `path`, if open.
    pub fn generation(&self, path: &CStr) -> Option<u64> {
        self.sessions.generation(path)
    }

    #[cfg(feature = "hw-hid")]
    fn handle(&mut self, path: &CStr) -> Res<&HidDevice> {
        self.acquire(path)?;
        self.sessions.dev(path).ok_or_else(|| cannot_open(path))
    }

    /// Forgets the cached handle for `path`, closing it immediately if idle or parking it if an
    /// asynchronous read/write may still be pending in the OS driver.
    pub fn drop_handle(&mut self, path: &CStr) {
        self.sessions.drop_handle(path);
    }

    /// Reads the next input report on `path` within `timeout_ms` milliseconds.
    ///
    /// Returns `Ok(Vec::new())` on timeout (marking the handle as having a pending read so it is
    /// parked rather than closed prematurely), and drops the handle on a hard read error.
    ///
    /// # Errors
    /// Returns [`ERR_READ`] if the underlying HID read fails, or an open error if `path` cannot be
    /// acquired.
    pub fn read(&mut self, path: &CStr, timeout_ms: i32) -> Res<Vec<u8>> {
        #[cfg(feature = "hw-hid")]
        {
            let mut buf = vec![0u8; READ_BUFFER];
            let result = self.handle(path)?.read_timeout(&mut buf, timeout_ms);
            match result {
                Ok(0) => {
                    self.sessions.read_left_running(path, true);
                    Ok(Vec::new())
                }
                Ok(n) => {
                    self.sessions.read_left_running(path, false);
                    buf.truncate(n);
                    Ok(buf)
                }
                Err(_) => {
                    self.sessions.read_left_running(path, false);
                    self.sessions.drop_handle(path);
                    Err(ERR_READ.to_string())
                }
            }
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            let _ = timeout_ms;
            Err(cannot_open(path))
        }
    }

    /// Drains up to 64 already-queued input reports on `path` without blocking (`timeout_ms = 0`).
    ///
    /// # Errors
    /// Returns an error if opening or reading `path` fails.
    pub fn read_queued(&mut self, path: &CStr) -> Res<Vec<Vec<u8>>> {
        let mut frames = Vec::new();
        while frames.len() < MAX_QUEUED_FRAMES {
            let frame = self.read(path, 0)?;
            if frame.is_empty() {
                break;
            }
            frames.push(frame);
        }
        Ok(frames)
    }

    /// Writes an HID output report (`bytes[0]` = report ID) and drops the cached handle on failure.
    ///
    /// # Errors
    /// Returns [`ERR_WRITE`] on write failure or an open error if `path` cannot be acquired.
    pub fn write(&mut self, path: &CStr, bytes: &[u8]) -> Res<usize> {
        self.write_on(path, bytes, false)
    }

    /// Writes an HID output report while keeping the cached handle open even if the write is refused.
    ///
    /// Used by the generic driver and inspector pings so queued input reports remain intact.
    ///
    /// # Errors
    /// Returns [`ERR_WRITE`] on write failure or an open error if `path` cannot be acquired.
    pub fn write_keeping_handle(&mut self, path: &CStr, bytes: &[u8]) -> Res<usize> {
        self.write_on(path, bytes, true)
    }

    fn write_on(&mut self, path: &CStr, bytes: &[u8], keep: bool) -> Res<usize> {
        #[cfg(feature = "hw-hid")]
        {
            let result = self.handle(path)?.write(bytes);
            result.map_err(|e| {
                if write_left_running(&e) {
                    self.sessions.write_left_running(path);
                }
                if !keep {
                    self.sessions.drop_handle(path);
                }
                ERR_WRITE.to_string()
            })
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            let _ = (bytes, keep);
            Err(cannot_open(path))
        }
    }

    /// Reads feature report `report_id` into a `length`-byte buffer, dropping the handle on failure.
    ///
    /// # Errors
    /// Returns [`ERR_GET_FEATURE`] if the device refuses the feature report.
    pub fn get_feature_report(&mut self, path: &CStr, report_id: u8, length: usize) -> Res<Vec<u8>> {
        self.get_feature_report_on(path, report_id, length, false)
    }

    /// Reads feature report `report_id` while keeping the cached handle open when refused.
    ///
    /// # Errors
    /// Returns [`ERR_GET_FEATURE`] if the device refuses the feature report.
    pub fn get_feature_report_keeping_handle(
        &mut self,
        path: &CStr,
        report_id: u8,
        length: usize,
    ) -> Res<Vec<u8>> {
        self.get_feature_report_on(path, report_id, length, true)
    }

    fn get_feature_report_on(
        &mut self,
        path: &CStr,
        report_id: u8,
        length: usize,
        keep: bool,
    ) -> Res<Vec<u8>> {
        #[cfg(feature = "hw-hid")]
        {
            let mut buf = vec![0u8; length.max(1)];
            buf[0] = report_id;
            let result = self.handle(path)?.get_feature_report(&mut buf);
            match result {
                Ok(n) => {
                    buf.truncate(n);
                    Ok(buf)
                }
                Err(_) => {
                    if !keep {
                        self.sessions.drop_handle(path);
                    }
                    Err(ERR_GET_FEATURE.to_string())
                }
            }
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            let _ = (report_id, length, keep);
            Err(cannot_open(path))
        }
    }

    /// Sends a feature report (`bytes[0]` = report ID), dropping the cached handle on failure.
    ///
    /// # Errors
    /// Returns [`ERR_SEND_FEATURE`] if the transfer fails.
    pub fn send_feature_report(&mut self, path: &CStr, bytes: &[u8]) -> Res<()> {
        #[cfg(feature = "hw-hid")]
        {
            let result = self.handle(path)?.send_feature_report(bytes);
            result.map_err(|_| {
                self.sessions.drop_handle(path);
                ERR_SEND_FEATURE.to_string()
            })
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            let _ = bytes;
            Err(cannot_open(path))
        }
    }

    /// Sends an output report over the USB control pipe (`IOHIDDeviceSetReport`) on a transient
    /// [`OwnHandle`] bounded by [`OUTPUT_REPORT_LIMIT`], leaving long-lived reading handles untouched.
    ///
    /// # Errors
    /// Returns [`ERR_SEND_OUTPUT`] if opening, writing, or timing out fails.
    pub fn send_output_report(&self, path: &CStr, bytes: &[u8]) -> Res<()> {
        OwnHandle::open(path, OUTPUT_REPORT_LIMIT)
            .and_then(|mut own| own.send_output_report(bytes))
            .map_err(|_| ERR_SEND_OUTPUT.to_string())
    }

    /// Requests an input report over the USB control pipe (`IOHIDDeviceGetReport`) on a transient
    /// [`OwnHandle`] bounded by `limit`.
    ///
    /// # Errors
    /// Returns [`OwnFailure`] if opening, reading, or timing out fails.
    pub fn get_input_report(
        &self,
        path: &CStr,
        report_id: u8,
        length: usize,
        limit: Duration,
    ) -> Result<Vec<u8>, OwnFailure> {
        OwnHandle::open(path, limit)?.get_input_report(report_id, length)
    }
}

fn cannot_open(path: &CStr) -> String {
    format!("cannot open device with path {}", path.to_string_lossy())
}

#[cfg(feature = "hw-hid")]
fn write_left_running(e: &HidError) -> bool {
    matches!(
        e,
        HidError::HidApiError { message } if message.starts_with("hid_write/WaitForSingleObject")
    )
}

/// One open handle and flags tracking whether an OS I/O operation may still be pending on it.
struct Session<D> {
    dev: D,
    read_running: bool,
    write_running: bool,
    generation: u64,
}

impl<D> Session<D> {
    fn busy(&self) -> bool {
        self.read_running || self.write_running
    }
}

/// Cached open handles keyed by path, plus parked busy handles leaked safely until process exit.
struct Sessions<D> {
    open: HashMap<CString, Session<D>>,
    parked: Vec<D>,
}

impl<D> Default for Sessions<D> {
    fn default() -> Self {
        Sessions {
            open: HashMap::new(),
            parked: Vec::new(),
        }
    }
}

impl<D> Sessions<D> {
    #[allow(dead_code)]
    fn dev(&self, path: &CStr) -> Option<&D> {
        self.open.get(path).map(|s| &s.dev)
    }

    fn generation(&self, path: &CStr) -> Option<u64> {
        self.open.get(path).map(|s| s.generation)
    }

    #[allow(dead_code)]
    fn open(&mut self, path: &CStr, dev: D) -> u64 {
        self.drop_handle(path);
        let generation = GENERATIONS.fetch_add(1, Ordering::Relaxed) + 1;
        self.open.insert(
            path.to_owned(),
            Session {
                dev,
                read_running: false,
                write_running: false,
                generation,
            },
        );
        generation
    }

    #[allow(dead_code)]
    fn read_left_running(&mut self, path: &CStr, running: bool) {
        if let Some(s) = self.open.get_mut(path) {
            s.read_running = running;
        }
    }

    #[allow(dead_code)]
    fn write_left_running(&mut self, path: &CStr) {
        if let Some(s) = self.open.get_mut(path) {
            s.write_running = true;
        }
    }

    fn drop_handle(&mut self, path: &CStr) {
        if let Some(s) = self.open.remove(path) {
            if s.busy() {
                self.parked.push(s.dev);
            }
        }
    }
}

impl<D> Drop for Sessions<D> {
    fn drop(&mut self) {
        for (_, s) in self.open.drain() {
            if s.busy() {
                std::mem::forget(s.dev);
            }
        }
        for dev in self.parked.drain(..) {
            std::mem::forget(dev);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;
    use std::rc::Rc;

    use super::*;

    type Log = Rc<RefCell<Vec<&'static str>>>;

    struct Probe {
        name: &'static str,
        log: Log,
    }

    impl Drop for Probe {
        fn drop(&mut self) {
            self.log.borrow_mut().push(self.name);
        }
    }

    fn probe(name: &'static str, log: &Log) -> Probe {
        Probe {
            name,
            log: Rc::clone(log),
        }
    }

    fn closed(log: &Log) -> Vec<&'static str> {
        log.borrow().clone()
    }

    #[test]
    fn a_handle_that_replaces_a_parked_one_has_no_read_pending() {
        let log = Log::default();
        let mut s = Sessions::default();
        s.open(c"p", probe("first", &log));
        s.read_left_running(c"p", true);
        s.drop_handle(c"p");
        assert_eq!(closed(&log), Vec::<&str>::new());
        assert_eq!(s.parked.len(), 1);
        s.open(c"p", probe("second", &log));
        s.drop_handle(c"p");
        assert_eq!(closed(&log), ["second"]);
        assert_eq!(s.parked.len(), 1);
    }

    #[test]
    fn dropping_parks_the_busy_handles_and_closes_the_rest() {
        let log = Log::default();
        let mut s = Sessions::default();
        s.open(c"reading", probe("reading", &log));
        s.read_left_running(c"reading", true);
        s.open(c"writing", probe("writing", &log));
        s.write_left_running(c"writing");
        s.open(c"idle", probe("idle", &log));
        s.open(c"parked", probe("parked", &log));
        s.read_left_running(c"parked", true);
        s.drop_handle(c"parked");
        drop(s);
        assert_eq!(closed(&log), ["idle"]);
    }

    #[test]
    fn every_open_gets_a_new_generation() {
        let log = Log::default();
        let mut s = Sessions::default();
        assert_eq!(s.generation(c"a"), None);
        let a1 = s.open(c"a", probe("a1", &log));
        assert_eq!(s.generation(c"a"), Some(a1));
        let b = s.open(c"b", probe("b", &log));
        assert_ne!(a1, b);
        s.drop_handle(c"a");
        assert_eq!(s.generation(c"a"), None);
        let a2 = s.open(c"a", probe("a2", &log));
        assert!(a2 > a1);
        let a3 = s.open(c"a", probe("a3", &log));
        assert!(a3 > a2);
        assert_eq!(closed(&log), ["a1", "a2"]);
    }
}
