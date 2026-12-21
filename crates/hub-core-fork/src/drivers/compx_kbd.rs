//! Compx `0x13` 2.4GHz wireless keyboard protocol facade (`3554:fa09`, AULA F87/F99 Pro,
//! Lingbao K98, MCHOSE K87/G98 Pro, VGN Beiying, Royal Kludge, HATOR).
//!
//! Re-exports the full protocol implementation from [`crate::drivers::compx`] with explicit
//! dual-path interrupt-write / control-pipe-output-report (`platform::report`) fallback.

pub use super::compx::{frame, parse_frame, Compx, Parsed, REQUESTS};

/// Returns `true` when `device` matches any Compx `0x13` wireless keyboard receiver.
pub fn matches_device(device: &crate::LogicalDevice) -> bool {
    use super::Driver;
    Compx.matches(device)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::test_device;
    use crate::Reading;

    fn with_checksum(prefix: &[u8]) -> [u8; 20] {
        let mut f = [0u8; 20];
        f[..prefix.len()].copy_from_slice(prefix);
        f[19] = f[..19].iter().fold(0u8, |s, &b| s.wrapping_add(b));
        f
    }

    #[test]
    fn compx_kbd_facade_matches_and_parses_13_frames() {
        let dev = test_device(0x3554, 0xfa09, "AULA F87 Pro", &[(0xff02, 0x0002)]);
        assert!(matches_device(&dev));
        let query_reply = with_checksum(&[0x13, 0x4a, 0x01, 0x00, 0x02, 82, 0x10]);
        assert_eq!(parse_frame(&query_reply), Some(Parsed::Reading(Reading::new(82, true))));
        let push_reply = with_checksum(&[0x13, 0x0a, 0x01, 0x00, 0x04, 0x05, 64, 0x00]);
        assert_eq!(parse_frame(&push_reply), Some(Parsed::Reading(Reading::new(64, false))));
        let off_reply = with_checksum(&[0x13, 0x0a, 0x01, 0x00, 0x04, 0x02, 0x00]);
        assert_eq!(parse_frame(&off_reply), Some(Parsed::Offline));
    }
}
