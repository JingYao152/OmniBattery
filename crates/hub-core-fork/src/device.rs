//! Logical HID device grouping and macOS Vendor-Defined Usage Page (`>= 0xFF00`) filtering.
//!
//! A single physical USB/2.4GHz peripheral exposes multiple HID collections ("channels"). Grouping
//! them by `(vendor_id, product_id, serial)` allows drivers to inspect all safe channels together.

use std::ffi::CString;

use serde::{Deserialize, Serialize};

/// Minimum Vendor-Defined HID Usage Page (`0xFF00`), enforced on macOS to guarantee zero
/// Input Monitoring TCC prompts and zero `kIOReturnExclusiveAccess` collisions.
pub const VENDOR_USAGE_PAGE_MIN: u16 = 0xFF00;

/// Bluetooth HID service UUIDs appearing in OS HID paths (Classic HID `1124` and HID over GATT `1812`).
pub const BLUETOOTH_HID_SERVICES: [&str; 2] = [
    "00001124-0000-1000-8000-00805f9b34fb",
    "00001812-0000-1000-8000-00805f9b34fb",
];

/// A single HID collection ("interface channel") belonging to a [`LogicalDevice`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Channel {
    /// OS-specific NUL-terminated HID path passed to `HidApi::open_path`.
    pub path: CString,
    /// Primary HID Usage Page (`0` means absent).
    pub usage_page: u16,
    /// Primary HID Usage ID within `usage_page` (`0` means absent).
    pub usage: u16,
    /// USB interface index (`bInterfaceNumber`, or `-1` when unavailable).
    pub interface: i32,
}

impl Channel {
    /// Returns a lossy UTF-8 string view of the OS HID path.
    pub fn path_str(&self) -> String {
        self.path.to_string_lossy().into_owned()
    }

    /// Returns `true` when this channel's OS path references a Bluetooth HID service UUID.
    pub fn is_bluetooth(&self) -> bool {
        let path = self.path_str().to_ascii_lowercase();
        BLUETOOTH_HID_SERVICES
            .iter()
            .any(|service| path.contains(service))
    }

    /// Returns `true` when this channel belongs to a macOS-safe Vendor-Defined Usage Page (`>= 0xFF00`).
    pub const fn is_vendor_safe(&self) -> bool {
        is_vendor_usage_page(self.usage_page)
    }
}

/// Wireless child device metadata attached to a Logitech Lightspeed receiver slot.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Receiver {
    /// 1-based receiver pairing slot index (`1..=6`).
    pub slot: u8,
    /// Wireless Product ID (`wpid`) reported by the receiver pairing register.
    pub wpid: u16,
    /// Logitech HID++ device type code (`0x01` keyboard, `0x02` mouse, etc.).
    pub kind: u8,
}

/// Logical USB or 2.4GHz peripheral aggregating its discovered HID collection [`Channel`]s.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LogicalDevice {
    /// Stable decimal identifier `"vendor:product:serial"` (receiver children append `":<wpid hex4>"`).
    pub id: String,
    /// USB Vendor ID (e.g. `0x3554` for Compx).
    pub vendor_id: u16,
    /// USB Product ID (e.g. `0xF503` for VGN Mouse 2.4G Receiver).
    pub product_id: u16,
    /// Human-readable product name, trimmed with `_` converted to spaces.
    pub product: String,
    /// Human-readable manufacturer string.
    pub manufacturer: String,
    /// USB serial number string (empty when omitted by firmware).
    pub serial: String,
    /// HID collection channels belonging to this logical device.
    pub channels: Vec<Channel>,
    /// Populated when this entry represents a child device paired to a Logitech receiver.
    pub receiver: Option<Receiver>,
    /// `true` when this receiver has already been expanded into child [`LogicalDevice`] entries.
    pub expanded: bool,
    /// Companion card ID when this device is currently being read over its wired charging cable.
    pub saved_as: Option<String>,
    /// Self-reported peripheral category (`"mouse"`, `"keyboard"`, etc.) when supplied by a receiver.
    pub device_type: Option<&'static str>,
}

impl LogicalDevice {
    /// Finds a channel on `usage_page`, preferring an exact match on `usage` (`None` matches `0`)
    /// and falling back to the first channel on `usage_page`.
    pub fn find_channel(&self, usage_page: u16, usage: Option<u16>) -> Option<&Channel> {
        let target = usage.unwrap_or(0);
        let mut on_page = self
            .channels
            .iter()
            .filter(|c| c.usage_page == usage_page)
            .peekable();
        let first = on_page.peek().copied();
        self.channels
            .iter()
            .find(|c| c.usage_page == usage_page && c.usage == target)
            .or(first)
    }

    /// Returns `true` when this device exposes a channel matching `(usage_page, usage)`.
    pub fn has_collection(&self, usage_page: u16, usage: u16) -> bool {
        self.channels
            .iter()
            .any(|c| c.usage_page == usage_page && c.usage == usage)
    }

    /// Looks up the exact [`Channel`] matching `(usage_page, usage)`.
    pub fn channel(&self, usage_page: u16, usage: u16) -> Option<&Channel> {
        self.channels
            .iter()
            .find(|c| c.usage_page == usage_page && c.usage == usage)
    }

    /// Returns `true` when all channels of this device are reached over Bluetooth HID.
    pub fn is_bluetooth(&self) -> bool {
        !self.channels.is_empty() && self.channels.iter().all(Channel::is_bluetooth)
    }

    /// Formats the device's USB IDs as lowercase `"vvvv:pppp"`.
    pub fn id_hex(&self) -> String {
        format!("{:04x}:{:04x}", self.vendor_id, self.product_id)
    }
}

/// User-calibrated or inspector-discovered battery extraction rule for the generic HID driver.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Profile {
    /// Target Vendor-Defined HID Usage Page (`>= 0xFF00`).
    pub usage_page: u16,
    /// Optional target Usage ID within `usage_page`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub usage: Option<u16>,
    /// Report transport kind: `"feature"` or `"input"`.
    pub report_kind: String,
    /// HID Report ID (`0` for unnumbered reports).
    pub report_id: u8,
    /// Buffer length requested when reading a feature report.
    #[serde(default)]
    pub read_length: usize,
    /// Optional output trigger frame written before waiting for an input reply.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub trigger: Option<Vec<u8>>,
    /// Zero-based byte offset within the raw HID report (index `0` is the report ID).
    pub byte_offset: usize,
    /// Raw byte value corresponding to `0%`.
    pub scale_min: f64,
    /// Raw byte value corresponding to `100%`.
    pub scale_max: f64,
}

/// Unfiltered raw collection metadata returned by `hidapi` enumeration.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawInfo {
    /// OS-specific HID device path used by `HidApi::open_path`.
    pub path: CString,
    /// USB Vendor ID.
    pub vendor_id: u16,
    /// USB Product ID.
    pub product_id: u16,
    /// USB serial number string (empty when omitted).
    pub serial: String,
    /// Product descriptor string reported by the USB device.
    pub product: String,
    /// Manufacturer descriptor string reported by the USB device.
    pub manufacturer: String,
    /// Primary HID Usage Page.
    pub usage_page: u16,
    /// Primary HID Usage ID.
    pub usage: u16,
    /// USB interface index (`bInterfaceNumber`).
    pub interface: i32,
}

/// Compatibility alias for [`RawInfo`].
pub type RawCollectionInfo = RawInfo;

/// Returns `true` strictly for Vendor-Defined HID collections (`0xFF00..=0xFFFF`).
#[inline]
pub const fn is_vendor_usage_page(usage_page: u16) -> bool {
    usage_page >= VENDOR_USAGE_PAGE_MIN
}

/// Computes a fallback display name when USB firmware omits a product string.
///
/// Known Razer PIDs (`0x1532`) resolve to `"Razer <Model Name>"`; all other IDs return
/// `"Unknown device"`.
pub fn fallback_name(vendor_id: u16, product_id: u16) -> String {
    let razer = if vendor_id == 0x1532 {
        crate::drivers::razer_devices::RAZER_DEVICES
            .iter()
            .find(|(pid, _, _)| *pid == product_id)
    } else {
        None
    };
    let Some((_, _, name)) = razer else {
        return "Unknown device".to_string();
    };
    let word = |c: char| c.is_ascii_alphanumeric() || c == '_';
    let mut out = String::from("Razer ");
    let mut previous_word = false;
    for c in name.chars() {
        out.push(if word(c) && !previous_word {
            c.to_ascii_uppercase()
        } else {
            c
        });
        previous_word = word(c);
    }
    out
}

/// Groups raw HID enumeration entries into [`LogicalDevice`]s preserving first-seen order.
pub fn group(raw: impl IntoIterator<Item = RawInfo>) -> Vec<LogicalDevice> {
    let mut out: Vec<LogicalDevice> = Vec::new();
    for info in raw {
        let id = format!("{}:{}:{}", info.vendor_id, info.product_id, info.serial);
        let channel = Channel {
            path: info.path,
            usage_page: info.usage_page,
            usage: info.usage,
            interface: info.interface,
        };
        if let Some(d) = out.iter_mut().find(|d| d.id == id) {
            d.channels.push(channel);
        } else {
            let trimmed = crate::js::trim(&info.product);
            let product = if trimmed.is_empty() {
                fallback_name(info.vendor_id, info.product_id)
            } else {
                trimmed.to_string()
            };
            out.push(LogicalDevice {
                id,
                vendor_id: info.vendor_id,
                product_id: info.product_id,
                product: product.replace('_', " "),
                manufacturer: info.manufacturer,
                serial: info.serial,
                channels: vec![channel],
                receiver: None,
                expanded: false,
                saved_as: None,
                device_type: None,
            });
        }
    }
    out
}

/// Filters out all non-vendor collections (`UsagePage < 0xFF00`) and groups remaining vendor
/// channels into [`LogicalDevice`] entries.
pub fn group_vendor_only(raw: impl IntoIterator<Item = RawInfo>) -> Vec<LogicalDevice> {
    group(raw.into_iter().filter(|item| is_vendor_usage_page(item.usage_page)))
}

/// Builds a synthetic [`LogicalDevice`] for unit tests with channels `p0`, `p1`, ...
pub fn test_device(
    vendor_id: u16,
    product_id: u16,
    product: &str,
    channels: &[(u16, u16)],
) -> LogicalDevice {
    LogicalDevice {
        id: format!("{vendor_id}:{product_id}:"),
        vendor_id,
        product_id,
        product: product.to_string(),
        manufacturer: String::new(),
        serial: String::new(),
        channels: channels
            .iter()
            .enumerate()
            .map(|(i, (page, usage))| Channel {
                path: CString::new(format!("p{i}")).unwrap(),
                usage_page: *page,
                usage: *usage,
                interface: -1,
            })
            .collect(),
        receiver: None,
        expanded: false,
        saved_as: None,
        device_type: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn raw(path: &str, serial: &str, page: u16, usage: u16) -> RawInfo {
        RawInfo {
            path: CString::new(path).unwrap(),
            vendor_id: 0x3554,
            product_id: 0xf58a,
            serial: serial.into(),
            product: "VXE_NordicMouse".into(),
            manufacturer: "Compx".into(),
            usage_page: page,
            usage,
            interface: 1,
        }
    }

    #[test]
    fn filters_out_boot_keyboard_and_mouse_collections_preserving_vgn_vendor_pages() {
        let raw_items = vec![
            RawInfo {
                path: CString::new("dev-kbd").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".into(),
                manufacturer: "Compx".into(),
                usage_page: 0x0001,
                usage: 0x0002,
                interface: 0,
            },
            RawInfo {
                path: CString::new("dev-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".into(),
                manufacturer: "Compx".into(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawInfo {
                path: CString::new("dev-ff01").unwrap(),
                vendor_id: 0x1A2C,
                product_id: 0x7FFF,
                serial: String::new(),
                product: "2.4G Wireless Device".into(),
                manufacturer: String::new(),
                usage_page: 0xFF01,
                usage: 0x0001,
                interface: 2,
            },
        ];

        let grouped = group_vendor_only(raw_items);
        assert_eq!(grouped.len(), 2);
        let vgn = grouped
            .iter()
            .find(|d| d.vendor_id == 0x3554 && d.product_id == 0xF503)
            .unwrap();
        assert_eq!(vgn.channels.len(), 1);
        assert!(vgn.has_collection(0xFF02, 0x0002));
        assert!(!vgn.has_collection(0x0001, 0x0002));
    }

    #[test]
    fn collections_of_one_product_become_one_device() {
        let devices = group(vec![
            raw("a", "", 0x01, 0x02),
            raw("b", "", 0xff02, 0x02),
            raw("c", "X", 0x01, 0x02),
        ]);
        assert_eq!(devices.len(), 2);
        assert_eq!(devices[0].id, "13652:62858:");
        assert_eq!(devices[0].channels.len(), 2);
        assert_eq!(devices[0].product, "VXE NordicMouse");
        assert_eq!(devices[0].find_channel(0xff02, None).unwrap().path_str(), "b");
    }

    #[test]
    fn find_channel_matches_exact_usage_then_falls_back_to_page() {
        let d = test_device(1, 2, "x", &[(0xff00, 0x01), (0xff00, 0x00), (0xff00, 0x02)]);
        assert_eq!(d.find_channel(0xff00, Some(0x02)).unwrap().path_str(), "p2");
        assert_eq!(d.find_channel(0xff00, Some(0x07)).unwrap().path_str(), "p0");
        assert_eq!(d.find_channel(0xff00, None).unwrap().path_str(), "p1");
        assert!(d.find_channel(0xff01, None).is_none());
    }
}
