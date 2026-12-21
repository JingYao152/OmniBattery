//! macOS replacement for `hub-core/src/win/report.rs`: executes transient control-pipe
//! Output / Input report transfers (`IOHIDDeviceSetReport` / `IOHIDDeviceGetReport` via `hidapi`)
//! on a bounded worker thread so a stalled receiver never blocks the main poller thread.

use std::ffi::CStr;
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use crate::Res;

/// Default hard timeout (`2000ms`) for control-pipe output report transfers.
pub const CONTROL_REPORT_TIMEOUT: Duration = Duration::from_millis(2000);

/// Sends a control-pipe HID Output Report (`HidD_SetOutputReport` / `IOHIDDeviceSetReport`)
/// on a dedicated transient handle bounded by `timeout`.
///
/// # Errors
/// Returns an error if the device cannot be opened, rejects the report, or exceeds `timeout`.
pub fn send_control_output_report(path: &CStr, frame: &[u8], timeout: Duration) -> Res<()> {
    #[cfg(feature = "hw-hid")]
    {
        let path_owned = path.to_owned();
        let payload = frame.to_vec();
        let (tx, rx) = mpsc::channel();
        thread::spawn(move || {
            let res = hidapi::HidApi::new()
                .map_err(|e| format!("HID unavailable: {e}"))
                .and_then(|api| {
                    api.open_path(&path_owned)
                        .map_err(|e| format!("cannot open hid path: {e}"))
                })
                .and_then(|dev| {
                    dev.send_output_report(&payload)
                        .map_err(|e| format!("could not send output report to device: {e}"))
                });
            let _ = tx.send(res);
        });
        match rx.recv_timeout(timeout) {
            Ok(res) => res,
            Err(_) => Err("timeout sending control output report".into()),
        }
    }
    #[cfg(not(feature = "hw-hid"))]
    {
        let _ = (path, frame, timeout);
        Err("hw-hid feature disabled".into())
    }
}
