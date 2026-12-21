//! Virtual COM port framing helpers and non-Windows stub (replaces `hub-core/src/win/serial.rs`).
//!
//! Per Lane A design non-goals, Windows COM-port serial drivers (`atk-serial`, `kraken-serial`)
//! keep their pure framing/parsing helpers and tests while returning [`Failure::Failed`] when
//! invoked on macOS without a Windows serial registry.

use std::time::Duration;

/// Parameters for a USB virtual COM-port request/response exchange.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Exchange {
    /// USB Vendor ID of the dongle owning the virtual COM port.
    pub vid: u16,
    /// USB Product ID of the dongle owning the virtual COM port.
    pub pid: u16,
    /// Raw request payloads sent sequentially, each padded or truncated to `frame_length`.
    pub requests: Vec<Vec<u8>>,
    /// Serial baud rate (default `9600`).
    pub baud: u32,
    /// Per-request reply timeout in milliseconds (default `800`).
    pub timeout_ms: u64,
    /// Fixed outgoing frame length in bytes (default `64`).
    pub frame_length: usize,
    /// Optional expected reply prefix; when empty, 64-byte command-echo framing is used.
    pub reply_prefix: Vec<u8>,
    /// Expected length of a complete reply starting at `reply_prefix` (default `64`).
    pub reply_length: usize,
    /// Whether to assert DTR/RTS lines before writing.
    pub dtr: bool,
}

impl Exchange {
    /// Constructs an [`Exchange`] with default serial parameters for `vid:pid`.
    pub fn new(vid: u16, pid: u16, requests: Vec<Vec<u8>>) -> Self {
        Exchange {
            vid,
            pid,
            requests,
            baud: 9600,
            timeout_ms: 800,
            frame_length: 64,
            reply_prefix: Vec::new(),
            reply_length: 64,
            dtr: false,
        }
    }
}

/// Failure classifications for a serial port exchange.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Failure {
    /// No active virtual COM port belongs to the requested USB `vid:pid`.
    NoPort,
    /// The port could not be opened because another program holds it exclusively.
    Busy,
    /// Transport failure, timeout, or unsupported host platform.
    Failed,
}

/// Maximum total duration budget (`8000ms`) allowed for a single serial exchange.
pub const BUDGET: Duration = Duration::from_millis(8000);

/// Executes a serial exchange (returns [`Failure::Failed`] on macOS/non-Windows hosts).
///
/// # Errors
/// Always returns `Err(Failure::Failed)` on non-Windows platforms.
pub fn exchange(_x: &Exchange) -> Result<Vec<Vec<u8>>, Failure> {
    Err(Failure::Failed)
}

/// Pads with zeros or truncates `request` to exactly `frame_length` bytes.
pub fn frame(request: &[u8], frame_length: usize) -> Vec<u8> {
    let mut f = vec![0u8; frame_length];
    let n = request.len().min(frame_length);
    f[..n].copy_from_slice(&request[..n]);
    f
}

/// Returns `true` when `got` contains a complete reply to `frame`.
///
/// When `prefix` is empty, checks for any 64-byte chunk echoing bytes `1` and `2` of `frame`;
/// otherwise searches for `prefix` with at least `reply_length` bytes available from that offset.
pub fn reply_complete(got: &[u8], frame: &[u8], prefix: &[u8], reply_length: usize) -> bool {
    if prefix.is_empty() {
        return got
            .chunks_exact(64)
            .any(|f| Some(&f[1]) == frame.get(1) && Some(&f[2]) == frame.get(2));
    }
    if got.len() < reply_length {
        return false;
    }
    (0..=got.len() - reply_length)
        .any(|at| prefix.iter().enumerate().all(|(k, b)| got.get(at + k) == Some(b)))
}

/// Returns `true` when a USB registry key starts with `VID_xxxx&PID_xxxx` (case-insensitive).
pub fn is_device_key(name: &str, vid: u16, pid: u16) -> bool {
    let want = format!("VID_{vid:04X}&PID_{pid:04X}");
    name.len() >= want.len()
        && name.as_bytes()[..want.len()].eq_ignore_ascii_case(want.as_bytes())
}

/// Selects the first candidate port name that appears in `present` (case-insensitive).
pub fn choose_port(candidates: &[String], present: &[String]) -> Option<String> {
    candidates
        .iter()
        .find(|c| present.iter().any(|p| p.eq_ignore_ascii_case(c)))
        .cloned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requests_become_whole_frames() {
        assert_eq!(frame(&[0x02, 0x00, 0x04], 64).len(), 64);
        assert_eq!(&frame(&[0x02, 0x00, 0x04], 64)[..4], &[0x02, 0x00, 0x04, 0x00]);
        assert_eq!(frame(&[1, 2, 3, 4], 2), vec![1, 2]);
        let kraken = frame(&[0x01, 0xf3, 0xff, 0x18, 0x02, 0x20, 0x24], 28);
        assert_eq!(kraken.len(), 28);
        assert!(kraken[7..].iter().all(|&b| b == 0));
    }

    #[test]
    fn a_64_byte_frame_echoing_the_request_completes_it() {
        let request = frame(&[0x02, 0x00, 0x03], 64);
        let reply = |cmd: u8, sub: u8| {
            let mut f = vec![0u8; 64];
            f[0] = 0x5a;
            f[1] = cmd;
            f[2] = sub;
            f
        };
        assert!(!reply_complete(&[], &request, &[], 64));
        assert!(!reply_complete(&reply(0x00, 0x03)[..63], &request, &[], 64));
        assert!(reply_complete(&reply(0x00, 0x03), &request, &[], 64));
        assert!(!reply_complete(&reply(0x00, 0x04), &request, &[], 64));
        let both = [reply(0x11, 0x01), reply(0x00, 0x03)].concat();
        assert!(reply_complete(&both, &request, &[], 64));
    }

    #[test]
    fn a_prefixed_reply_completes_once_whole() {
        let prefix = [0x04, 0x0e, 0x1c, 0x01, 0xf3, 0xff, 0x00, 0x02, 0x20, 0x24];
        let request = frame(&[0x01, 0xf3, 0xff, 0x18, 0x02, 0x20, 0x24], 28);
        let mut reply = prefix.to_vec();
        reply.resize(31, 0);
        assert!(reply_complete(&reply, &request, &prefix, 31));
        assert!(!reply_complete(&reply[..30], &request, &prefix, 31));
        let late = [vec![0x04, 0xff, 0x01, 0xe8], reply].concat();
        assert!(reply_complete(&late, &request, &prefix, 31));
    }

    #[test]
    fn device_keys_and_ports() {
        assert!(is_device_key("VID_373B&PID_11CB", 0x373b, 0x11cb));
        assert!(is_device_key("vid_1532&pid_052c&mi_04", 0x1532, 0x052c));
        assert!(!is_device_key("VID_373B&PID_11CA", 0x373b, 0x11cb));
        let s = |v: &[&str]| v.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        assert_eq!(
            choose_port(&s(&["COM7", "COM5"]), &s(&["COM1", "com5"])),
            Some("COM5".into())
        );
    }
}
