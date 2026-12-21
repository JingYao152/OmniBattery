//! Logical HID device grouping and macOS Vendor-Defined Usage Page (`>= 0xFF00`) filtering.

use std::collections::BTreeMap;
use std::ffi::CString;

use serde::{Deserialize, Serialize};

/// Minimum Vendor-Defined HID Usage Page (`0xFF00`), enforced on macOS to guarantee zero
/// Input Monitoring TCC prompts and zero `kIOReturnExclusiveAccess` collisions.
pub const VENDOR_USAGE_PAGE_MIN: u16 = 0xFF00;

/// Unfiltered raw collection metadata returned by `hidapi` enumeration.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawCollectionInfo {
    /// OS-specific HID device path used by `HidApi::open_path`.
    pub path: CString,
    /// USB / HID Vendor ID (e.g. `0x3554` for Compx).
    pub vendor_id: u16,
    /// USB / HID Product ID (e.g. `0xF503` for VGN Mouse 2.4G Receiver).
    pub product_id: u16,
    /// USB serial number string (empty when omitted by dongle firmware).
    pub serial: String,
    /// Product descriptor string reported by the USB device.
    pub product: String,
    /// Manufacturer descriptor string reported by the USB device.
    pub manufacturer: String,
    /// Primary HID Usage Page (`0x0001` Generic Desktop vs `0xFF00..=0xFFFF` Vendor-Defined).
    pub usage_page: u16,
    /// Primary HID Usage ID within `usage_page`.
    pub usage: u16,
    /// USB interface index (`bInterfaceNumber`).
    pub interface: i32,
}

/// Verified Vendor-Defined HID collection channel safe to open without macOS TCC prompts.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VendorChannel {
    /// Vendor-Defined Usage Page (`>= 0xFF00`).
    pub usage_page: u16,
    /// Usage ID within `usage_page`.
    pub usage: u16,
    /// USB interface index (`bInterfaceNumber`).
    pub interface: i32,
    /// NUL-terminated OS HID collection path bytes.
    pub path_bytes: Vec<u8>,
}

/// Logical USB / 2.4GHz peripheral aggregating all of its safe Vendor-Defined HID channels.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LogicalDevice {
    /// USB Vendor ID.
    pub vendor_id: u16,
    /// USB Product ID.
    pub product_id: u16,
    /// Human-readable product name.
    pub product: String,
    /// Human-readable manufacturer name.
    pub manufacturer: String,
    /// Device serial string.
    pub serial: String,
    /// All `>= 0xFF00` vendor channels belonging to this logical device.
    pub channels: Vec<VendorChannel>,
}

impl LogicalDevice {
    /// Returns `true` when this device exposes the requested `(usage_page, usage)` vendor collection.
    pub fn has_collection(&self, usage_page: u16, usage: u16) -> bool {
        self.channels
            .iter()
            .any(|c| c.usage_page == usage_page && c.usage == usage)
    }

    /// Looks up the [`VendorChannel`] matching `(usage_page, usage)`.
    pub fn channel(&self, usage_page: u16, usage: u16) -> Option<&VendorChannel> {
        self.channels
            .iter()
            .find(|c| c.usage_page == usage_page && c.usage == usage)
    }
}

/// Returns `true` strictly for Vendor-Defined HID collections (`0xFF00..=0xFFFF`).
#[inline]
pub const fn is_vendor_usage_page(usage_page: u16) -> bool {
    usage_page >= VENDOR_USAGE_PAGE_MIN
}

/// Filters out Generic Desktop (`0x0001` mouse/keyboard) and Consumer (`0x000C`) collections
/// and groups remaining vendor collections by `(vendor_id, product_id, serial)`.
pub fn group_vendor_only(raw: impl IntoIterator<Item = RawCollectionInfo>) -> Vec<LogicalDevice> {
    let mut map: BTreeMap<(u16, u16, String), LogicalDevice> = BTreeMap::new();
    for item in raw {
        if !is_vendor_usage_page(item.usage_page) {
            continue;
        }
        let key = (item.vendor_id, item.product_id, item.serial.clone());
        let entry = map.entry(key).or_insert_with(|| LogicalDevice {
            vendor_id: item.vendor_id,
            product_id: item.product_id,
            product: item.product.clone(),
            manufacturer: item.manufacturer.clone(),
            serial: item.serial.clone(),
            channels: Vec::new(),
        });
        entry.channels.push(VendorChannel {
            usage_page: item.usage_page,
            usage: item.usage,
            interface: item.interface,
            path_bytes: item.path.into_bytes_with_nul(),
        });
    }
    map.into_values().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn filters_out_boot_keyboard_and_mouse_collections_preserving_vgn_vendor_pages() {
        let raw = vec![
            RawCollectionInfo {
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
            RawCollectionInfo {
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
            RawCollectionInfo {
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

        let grouped = group_vendor_only(raw);
        assert_eq!(grouped.len(), 2);
        let vgn = grouped
            .iter()
            .find(|d| d.vendor_id == 0x3554 && d.product_id == 0xF503)
            .unwrap();
        assert_eq!(vgn.channels.len(), 1);
        assert!(vgn.has_collection(0xFF02, 0x0002));
        assert!(!vgn.has_collection(0x0001, 0x0002));
    }
}
