//! Read-only input report listener for broadcast-only 2.4GHz receivers (e.g. Beken `1d57:fa60`).
//!
//! Nothing is ever written to the collection. On macOS with `hw-hid`, opens the vendor collection
//! via `hidapi` and passively collects incoming input reports until `listen_ms` expires.

use std::ffi::CStr;

/// Failure reasons returned by [`read_only`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Failure {
    /// The HID collection could not be opened for reading.
    CannotOpen,
    /// The collection exposes no readable input report.
    NoInputReport,
}

/// Passively collects input reports arriving on `path` within `listen_ms`, oldest first.
///
/// # Errors
/// Returns [`Failure::CannotOpen`] if the HID path cannot be opened or `hw-hid` is disabled.
pub fn read_only(path: &CStr, listen_ms: u64) -> Result<Vec<Vec<u8>>, Failure> {
    imp::read_only(path, listen_ms)
}

#[cfg(feature = "hw-hid")]
mod imp {
    use std::ffi::CStr;
    use std::time::{Duration, Instant};

    use super::Failure;

    const BUF_SIZE: usize = 256;

    pub fn read_only(path: &CStr, listen_ms: u64) -> Result<Vec<Vec<u8>>, Failure> {
        let api = hidapi::HidApi::new().map_err(|_| Failure::CannotOpen)?;
        let dev = api.open_path(path).map_err(|_| Failure::CannotOpen)?;
        let stop_at = Instant::now() + Duration::from_millis(listen_ms);
        let mut frames = Vec::new();
        let mut buf = vec![0u8; BUF_SIZE];
        loop {
            let left = stop_at.saturating_duration_since(Instant::now()).as_millis();
            if left == 0 {
                break;
            }
            let slice = left.min(100) as i32;
            match dev.read_timeout(&mut buf, slice) {
                Ok(0) => {}
                Ok(n) => frames.push(buf[..n].to_vec()),
                Err(_) => break,
            }
        }
        Ok(frames)
    }
}

#[cfg(not(feature = "hw-hid"))]
mod imp {
    use std::ffi::CStr;

    use super::Failure;

    pub fn read_only(_path: &CStr, _listen_ms: u64) -> Result<Vec<Vec<u8>>, Failure> {
        Err(Failure::CannotOpen)
    }
}
