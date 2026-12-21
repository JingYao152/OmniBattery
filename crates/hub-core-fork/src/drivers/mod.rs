//! Vendor driver registry baseline (`Compx/VGN kysona` + `Keychron 0x51/0x52` + Unknown Scanner).
//!
//! Additional vendor drivers from `battery-hub` `v3.0.0-beta.2` plug into this module inside
//! parallel **Lane A (`lane-a-hid-24g-drivers`)**.

use crate::device::LogicalDevice;
use crate::poller::PollOutcome;
use crate::Reading;

/// Compx / VGN / VXE / Kysona shared 17-byte wireless mouse protocol on `0xFF02/0x0002`.
pub mod kysona {
    use super::*;

    /// Compx USB Vendor ID (`0x3554`).
    pub const VENDOR_COMPX: u16 = 0x3554;
    /// Command Vendor Usage Page (`0xFF02`).
    pub const USAGE_PAGE_CMD: u16 = 0xFF02;
    /// Command Usage ID (`0x0002`).
    pub const USAGE_CMD: u16 = 0x0002;
    /// Fixed 17-byte HID report frame length (Report ID `0x08` + 16 payload bytes).
    pub const FRAME_LEN: usize = 17;

    /// Online / light-sleep status query frame (`CMD_STATUS`, trailing checksum `0x4A`).
    pub const STATUS_REQUEST: [u8; FRAME_LEN] =
        [0x08, 0x03, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x4A];
    /// Battery percentage + charging + big-endian millivolt query frame (`BATTERY_REPORT_ID`, checksum `0x49`).
    pub const BATTERY_REQUEST: [u8; FRAME_LEN] =
        [0x08, 0x04, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x49];

    /// Returns `true` when `device` matches the Compx mouse receiver layout (`0xFF02/0x0002` + `0xFF04/0x0002`).
    pub fn matches(device: &LogicalDevice) -> bool {
        device.vendor_id == VENDOR_COMPX
            && device.has_collection(USAGE_PAGE_CMD, USAGE_CMD)
            && device.has_collection(0xFF04, 0x0002)
    }

    /// Parses a 17-byte `CMD_STATUS` reply; returns `Some(true)` if awake, `Some(false)` if in light sleep.
    pub fn parse_status_reply(frame: &[u8]) -> Option<bool> {
        if frame.len() >= 7 && frame[0] == 0x08 && frame[1] == 0x03 {
            Some(frame[6] == 1)
        } else {
            None
        }
    }

    /// Parses a 17-byte `BATTERY_REPORT_ID` reply into percentage, charging flag, and big-endian `mV`.
    pub fn parse_battery_reply(frame: &[u8]) -> Option<PollOutcome> {
        if frame.len() >= 10 && frame[0] == 0x08 && frame[1] == 0x04 {
            let pct = frame[6].min(100);
            let charging = frame[7] == 1;
            let mv = u16::from_be_bytes([frame[8], frame[9]]) as u32;
            Some(PollOutcome::Online(Reading::new(pct, charging).with_voltage(mv)))
        } else {
            None
        }
    }
}

/// Keychron 2.4GHz Link (`0x3434:0xD030`) Feature Report `0x51 -> 0x52` protocol (adapted from MIT `keychron-battery`).
pub mod keychron {
    use super::*;

    /// Keychron USB Vendor ID (`0x3434`).
    pub const VENDOR_KEYCHRON: u16 = 0x3434;
    /// Outgoing Feature Report ID (`0x51`) requesting battery status.
    pub const REPORT_QUERY: u8 = 0x51;
    /// Incoming Feature Report ID (`0x52`) carrying `[0x52, pct, fw_rev, 0x00, charging_flag, ...]`.
    pub const REPORT_REPLY: u8 = 0x52;

    /// Parses a Keychron `0x52` feature report reply into a [`Reading`].
    pub fn parse_feature_reply(frame: &[u8]) -> Option<Reading> {
        if frame.len() >= 5 && frame[0] == REPORT_REPLY {
            let pct = frame[1].min(100);
            let charging = frame[4] != 0;
            Some(Reading::new(pct, charging))
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use std::ffi::CString;

    use super::*;
    use crate::device::{group_vendor_only, RawCollectionInfo};

    #[test]
    fn matches_and_parses_local_compx_vgn_3554_f503_receiver() {
        let dev = group_vendor_only(vec![
            RawCollectionInfo {
                path: CString::new("p1").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".into(),
                manufacturer: "Compx".into(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("p2").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".into(),
                manufacturer: "Compx".into(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
        ])
        .pop()
        .unwrap();

        assert!(kysona::matches(&dev));
        let reply = [
            0x08, 0x04, 0, 0, 0, 0, 88, 0, 0x0F, 0xC8, 0, 0, 0, 0, 0, 0, 0,
        ];
        assert_eq!(
            kysona::parse_battery_reply(&reply),
            Some(PollOutcome::Online(Reading::new(88, false).with_voltage(4040)))
        );
    }
}
