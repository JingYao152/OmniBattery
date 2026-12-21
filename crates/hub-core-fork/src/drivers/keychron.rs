//! Keychron 2.4GHz Link (`0x3434:0xD030`) Feature Report `0x51 -> 0x52` battery driver
//! (adapted from MIT-licensed `keychron-battery`).
//!
//! Complements the Keychron Nape Pro (`0x3434:0xD026/D027`) and Ultra-Link 8K (`0x3434:0xD028`)
//! entries in [`crate::drivers::table`].

use super::Driver;
use crate::{Channel, Hid, LogicalDevice, Profile, Reading, Res};

/// Keychron USB Vendor ID (`0x3434`).
pub const VENDOR_KEYCHRON: u16 = 0x3434;
/// Keychron 2.4GHz Link receiver Product ID (`0xD030`).
pub const PID_KEYCHRON_LINK: u16 = 0xD030;
/// Outgoing Feature Report ID (`0x51`) requesting battery status.
pub const REPORT_QUERY: u8 = 0x51;
/// Incoming Feature Report ID (`0x52`) carrying `[0x52, pct, fw_rev, 0x00, charging_flag, ...]`.
pub const REPORT_REPLY: u8 = 0x52;
/// Feature report payload length in bytes.
pub const FEATURE_LEN: usize = 8;

/// Keychron 2.4GHz Link receiver battery driver (`0x3434:0xD030`).
pub struct Keychron;

fn vendor_channel(device: &LogicalDevice) -> Option<&Channel> {
    device
        .channels
        .iter()
        .find(|c| crate::device::is_vendor_usage_page(c.usage_page))
}

/// Parses a Keychron `0x52` feature report reply into a [`Reading`].
///
/// Rejects truncated frames, mismatched report IDs, and out-of-range battery percentages (`> 100`).
pub fn parse_feature_reply(frame: &[u8]) -> Option<Reading> {
    if frame.len() >= 5 && frame[0] == REPORT_REPLY && frame[1] <= 100 {
        let pct = frame[1];
        let charging = frame[4] != 0;
        Some(Reading::new(pct, charging))
    } else {
        None
    }
}

impl Driver for Keychron {
    fn id(&self) -> &'static str {
        "keychron"
    }

    fn matches(&self, device: &LogicalDevice) -> bool {
        device.vendor_id == VENDOR_KEYCHRON
            && device.product_id == PID_KEYCHRON_LINK
            && vendor_channel(device).is_some()
    }

    fn read_battery(
        &self,
        hid: &mut Hid,
        device: &LogicalDevice,
        _profile: Option<&Profile>,
    ) -> Res<Reading> {
        let ch = vendor_channel(device)
            .ok_or_else(|| "no vendor HID channel on Keychron receiver".to_string())?;
        let path = ch.path.as_c_str();
        let mut req = [0u8; FEATURE_LEN];
        req[0] = REPORT_QUERY;
        hid.send_feature_report(path, &req)?;
        let reply = hid.get_feature_report(path, REPORT_REPLY, FEATURE_LEN)?;
        parse_feature_reply(&reply).ok_or_else(|| "keyboard is asleep".to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::test_device;

    #[test]
    fn matches_keychron_link_and_parses_feature_reply() {
        let dev = test_device(0x3434, 0xD030, "Keychron Link", &[(0xFF60, 0x0061)]);
        assert!(Keychron.matches(&dev));
        let other = test_device(0x3434, 0xD028, "Keychron Ultra-Link 8K", &[(0xFF60, 0x0061)]);
        assert!(!Keychron.matches(&other));

        assert_eq!(
            parse_feature_reply(&[0x52, 87, 0x01, 0x00, 0x01, 0, 0, 0]),
            Some(Reading::new(87, true))
        );
        assert_eq!(
            parse_feature_reply(&[0x52, 42, 0x01, 0x00, 0x00, 0, 0, 0]),
            Some(Reading::new(42, false))
        );
        assert_eq!(parse_feature_reply(&[0x51, 42, 0, 0, 0]), None);
    }
}
