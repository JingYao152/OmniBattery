//! Transient HID report handles on a bounded worker thread (macOS & cross-platform replacement for
//! `hub-core/src/win/report.rs`).
//!
//! Some 2.4GHz receivers ignore plain interrupt writes while on battery power (e.g. Compx `0x13`
//! keyboards) or require explicit control-pipe `send_output_report` / `get_input_report` calls
//! (e.g. Audeze Maxwell, Sony Pulse 3D, Elecom). [`OwnHandle`] opens a transient handle on its own
//! worker thread bounded by a deadline so a stalled device never blocks or invalidates the main
//! single-threaded [`crate::Hid`] session handle.

use std::ffi::CStr;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use crate::Res;

/// Default hard timeout (`2000ms`) for standalone control-pipe output report transfers.
pub const CONTROL_REPORT_TIMEOUT: Duration = Duration::from_millis(2000);

/// Why a call on an [`OwnHandle`] failed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Failure {
    /// The HID collection path could not be opened.
    CannotOpen,
    /// The OS or device refused the HID report transfer.
    Refused,
    /// The overall exchange deadline elapsed before the transfer returned.
    TimedOut,
}

/// One synchronous HID transfer sent to the [`OwnHandle`] worker thread.
enum Call {
    /// Plain output report write (`HidDevice::write`).
    Write(Vec<u8>),
    /// Control-pipe input report fetch (`HidDevice::get_input_report`).
    GetInputReport(Vec<u8>),
    /// Control-pipe output report transfer (`HidDevice::send_output_report`).
    SetOutputReport(Vec<u8>),
}

/// Device abstraction owned by the [`OwnHandle`] worker thread; dropping it closes the handle.
trait Device: Send + 'static {
    /// Executes one blocking report call, returning `Some(buffer)` on success or `None` on error.
    fn call(&mut self, call: Call) -> Option<Vec<u8>>;
}

/// Optional cancellation hook invoked when a worker call exceeds its deadline.
type Cancel = fn(&JoinHandle<()>);

/// A transient HID collection handle opened for one bounded exchange.
///
/// The underlying OS handle lives exclusively on a dedicated worker thread and is only closed
/// after its in-flight call finishes, preventing use-after-free on stalled USB transfers.
pub struct OwnHandle {
    calls: Sender<Call>,
    answers: Receiver<Option<Vec<u8>>>,
    worker: JoinHandle<()>,
    cancel: Cancel,
    deadline: Instant,
    stuck: bool,
}

impl OwnHandle {
    /// Opens `path` on a transient worker thread for an exchange bounded by `limit`.
    ///
    /// # Errors
    /// Returns [`Failure::CannotOpen`] if the collection cannot be opened, or [`Failure::TimedOut`]
    /// if opening exceeds `limit`.
    pub fn open(path: &CStr, limit: Duration) -> Result<OwnHandle, Failure> {
        let path_owned = path.to_owned();
        start(move || imp::open(&path_owned), imp::cancel, limit)
    }

    /// Writes `report` verbatim on the transient handle.
    ///
    /// # Errors
    /// Returns [`Failure::Refused`] if the device rejects the write or [`Failure::TimedOut`] if the
    /// exchange deadline is exceeded.
    pub fn write(&mut self, report: &[u8]) -> Result<(), Failure> {
        self.ask(Call::Write(report.to_vec())).map(|_| ())
    }

    /// Requests input report `report_id` into a `length`-byte buffer (`report_id` at byte `0`).
    ///
    /// # Errors
    /// Returns [`Failure::Refused`] if the device rejects the request or [`Failure::TimedOut`] if
    /// the exchange deadline is exceeded.
    pub fn get_input_report(&mut self, report_id: u8, length: usize) -> Result<Vec<u8>, Failure> {
        let mut buffer = vec![0u8; length.max(1)];
        buffer[0] = report_id;
        self.ask(Call::GetInputReport(buffer))
    }

    /// Sends `report` verbatim as a control-pipe HID Output Report (`IOHIDDeviceSetReport`).
    ///
    /// # Errors
    /// Returns [`Failure::Refused`] if the transfer is rejected or [`Failure::TimedOut`] if the
    /// exchange deadline is exceeded.
    pub fn send_output_report(&mut self, report: &[u8]) -> Result<(), Failure> {
        self.ask(Call::SetOutputReport(report.to_vec())).map(|_| ())
    }

    /// Remaining budget before this exchange's deadline.
    pub fn time_left(&self) -> Duration {
        self.deadline.saturating_duration_since(Instant::now())
    }

    fn ask(&mut self, call: Call) -> Result<Vec<u8>, Failure> {
        let left = self.time_left();
        if self.stuck || left.is_zero() {
            return Err(Failure::TimedOut);
        }
        if self.calls.send(call).is_err() {
            return Err(Failure::Refused);
        }
        match self.answers.recv_timeout(left) {
            Ok(Some(answer)) => Ok(answer),
            Ok(None) | Err(RecvTimeoutError::Disconnected) => Err(Failure::Refused),
            Err(RecvTimeoutError::Timeout) => {
                self.stuck = true;
                (self.cancel)(&self.worker);
                Err(Failure::TimedOut)
            }
        }
    }
}

/// Sends a single control-pipe HID Output Report (`IOHIDDeviceSetReport` via `hidapi`) on a
/// transient handle bounded by `timeout`.
///
/// # Errors
/// Returns an error string if the device cannot be opened, rejects the report, or exceeds `timeout`.
pub fn send_control_output_report(path: &CStr, frame: &[u8], timeout: Duration) -> Res<()> {
    let mut own = OwnHandle::open(path, timeout).map_err(|f| match f {
        Failure::CannotOpen => "cannot open hid path".to_string(),
        Failure::Refused => "could not send output report to device".to_string(),
        Failure::TimedOut => "timeout sending control output report".to_string(),
    })?;
    own.send_output_report(frame).map_err(|f| match f {
        Failure::CannotOpen => "cannot open hid path".to_string(),
        Failure::Refused => "could not send output report to device".to_string(),
        Failure::TimedOut => "timeout sending control output report".to_string(),
    })
}

fn start<D: Device>(
    open: impl FnOnce() -> Option<D> + Send + 'static,
    cancel: Cancel,
    limit: Duration,
) -> Result<OwnHandle, Failure> {
    let deadline = Instant::now() + limit;
    let (calls, incoming) = mpsc::channel::<Call>();
    let (outgoing, answers) = mpsc::channel::<Option<Vec<u8>>>();
    let worker = std::thread::Builder::new()
        .name("hid-own-handle".into())
        .spawn(move || {
            let Some(mut device) = open() else {
                let _ = outgoing.send(None);
                return;
            };
            if outgoing.send(Some(Vec::new())).is_err() {
                return;
            }
            while let Ok(call) = incoming.recv() {
                let answer = device.call(call);
                if outgoing.send(answer).is_err() {
                    break;
                }
            }
        })
        .map_err(|_| Failure::CannotOpen)?;
    match answers.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
        Ok(Some(_)) => Ok(OwnHandle {
            calls,
            answers,
            worker,
            cancel,
            deadline,
            stuck: false,
        }),
        Ok(None) | Err(RecvTimeoutError::Disconnected) => Err(Failure::CannotOpen),
        Err(RecvTimeoutError::Timeout) => {
            cancel(&worker);
            Err(Failure::TimedOut)
        }
    }
}

#[cfg(feature = "hw-hid")]
mod imp {
    use std::ffi::CString;
    use std::thread::JoinHandle;

    use hidapi::{HidApi, HidDevice};

    use super::{Call, Device};

    /// Live `hidapi` handle confined to the [`super::OwnHandle`] worker thread.
    pub struct LiveDevice(HidDevice);

    pub fn open(path: &CString) -> Option<LiveDevice> {
        let api = HidApi::new().ok()?;
        let dev = api.open_path(path).ok()?;
        Some(LiveDevice(dev))
    }

    impl Device for LiveDevice {
        fn call(&mut self, call: Call) -> Option<Vec<u8>> {
            match call {
                Call::Write(report) => self.0.write(&report).ok().map(|_| report),
                Call::GetInputReport(mut buffer) => {
                    self.0.get_input_report(&mut buffer).ok().map(|_| buffer)
                }
                Call::SetOutputReport(report) => {
                    self.0.send_output_report(&report).ok().map(|_| report)
                }
            }
        }
    }

    pub fn cancel(_worker: &JoinHandle<()>) {}
}

#[cfg(not(feature = "hw-hid"))]
mod imp {
    use std::ffi::CString;
    use std::thread::JoinHandle;

    use super::{Call, Device};

    pub enum LiveDevice {}

    pub fn open(_path: &CString) -> Option<LiveDevice> {
        None
    }

    impl Device for LiveDevice {
        fn call(&mut self, _call: Call) -> Option<Vec<u8>> {
            match *self {}
        }
    }

    pub fn cancel(_worker: &JoinHandle<()>) {}
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;
    use std::sync::{Arc, Mutex};

    use super::*;

    type Log = Arc<Mutex<Vec<String>>>;

    thread_local! {
        static CANCELS: Cell<usize> = const { Cell::new(0) };
    }

    fn count_cancel(_worker: &JoinHandle<()>) {
        CANCELS.with(|c| c.set(c.get() + 1));
    }

    fn cancels() -> usize {
        CANCELS.with(Cell::get)
    }

    struct Fake {
        log: Log,
        gate: Option<Receiver<()>>,
        delay: Duration,
        refuse: usize,
        calls: usize,
    }

    impl Fake {
        fn note(&self, what: String) {
            self.log.lock().unwrap().push(what);
        }
    }

    impl Device for Fake {
        fn call(&mut self, call: Call) -> Option<Vec<u8>> {
            let (name, mut buffer) = match call {
                Call::Write(b) => ("write", b),
                Call::GetInputReport(b) => ("get", b),
                Call::SetOutputReport(b) => ("set", b),
            };
            self.note(format!("{name} started"));
            if let Some(gate) = &self.gate {
                let _ = gate.recv();
            }
            std::thread::sleep(self.delay);
            self.note(format!("{name} returned"));
            self.calls += 1;
            if self.calls <= self.refuse {
                return None;
            }
            if name == "get" && buffer.len() > 1 {
                buffer[1] = 50;
            }
            Some(buffer)
        }
    }

    impl Drop for Fake {
        fn drop(&mut self) {
            self.note("closed".into());
        }
    }

    fn fake(log: &Log) -> Fake {
        Fake {
            log: Arc::clone(log),
            gate: None,
            delay: Duration::ZERO,
            refuse: 0,
            calls: 0,
        }
    }

    fn entries(log: &Log) -> Vec<String> {
        log.lock().unwrap().clone()
    }

    fn shows_up(log: &Log, entry: &str) -> bool {
        let until = Instant::now() + Duration::from_secs(1);
        while Instant::now() < until {
            if entries(log).iter().any(|e| e == entry) {
                return true;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        false
    }

    #[test]
    fn calls_answer_in_order_and_dropping_closes_the_handle() {
        let log = Log::default();
        let device = fake(&log);
        let mut own = start(move || Some(device), count_cancel, Duration::from_secs(5)).unwrap();
        assert_eq!(
            own.get_input_report(3, 8),
            Ok(vec![3, 50, 0, 0, 0, 0, 0, 0])
        );
        assert_eq!(own.write(&[6, 7, 0x80]), Ok(()));
        assert_eq!(own.send_output_report(&[0x13, 5, 1]), Ok(()));
        assert_eq!(own.get_input_report(7, 0), Ok(vec![7]));
        drop(own);
        assert!(shows_up(&log, "closed"));
        let calls: Vec<String> = entries(&log)
            .into_iter()
            .filter(|e| e.ends_with("started"))
            .collect();
        assert_eq!(
            calls,
            ["get started", "write started", "set started", "get started"]
        );
        assert_eq!(cancels(), 0);
    }

    #[test]
    fn a_refused_call_fails_and_the_handle_stays_usable() {
        let log = Log::default();
        let mut device = fake(&log);
        device.refuse = 1;
        let mut own = start(move || Some(device), count_cancel, Duration::from_secs(5)).unwrap();
        assert_eq!(own.send_output_report(&[0x13]), Err(Failure::Refused));
        assert_eq!(own.send_output_report(&[0x13]), Ok(()));
        assert!(!entries(&log).contains(&"closed".to_string()));
    }

    #[test]
    fn a_collection_that_does_not_open() {
        let started = Instant::now();
        assert!(matches!(
            start(|| None::<Fake>, count_cancel, Duration::from_secs(5)),
            Err(Failure::CannotOpen)
        ));
        assert!(started.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn a_stuck_call_times_out_and_its_handle_closes_only_after_it_returned() {
        let log = Log::default();
        let (release, gate) = mpsc::channel();
        let mut device = fake(&log);
        device.gate = Some(gate);
        let begun = Instant::now();
        let mut own =
            start(move || Some(device), count_cancel, Duration::from_millis(200)).unwrap();
        assert_eq!(own.get_input_report(0xb0, 8), Err(Failure::TimedOut));
        assert!(begun.elapsed() >= Duration::from_millis(190));
        assert_eq!(cancels(), 1);
        assert_eq!(own.write(&[1]), Err(Failure::TimedOut));
        drop(own);
        std::thread::sleep(Duration::from_millis(40));
        assert_eq!(entries(&log), ["get started"]);
        release.send(()).unwrap();
        assert!(shows_up(&log, "closed"));
        assert_eq!(entries(&log), ["get started", "get returned", "closed"]);
    }
}
