//! Single-threaded HID session manager enforcing the macOS Vendor UsagePage (`>= 0xFF00`) guard.

use crate::device::{group_vendor_only, is_vendor_usage_page, LogicalDevice, RawCollectionInfo};
use crate::Res;

/// Thread-confined HID manager wrapping `hidapi::HidApi`.
///
/// Must only be accessed from the dedicated `hid-poller` thread.
#[derive(Default)]
pub struct Hid {
    #[cfg(feature = "hw-hid")]
    api: Option<hidapi::HidApi>,
}

impl Hid {
    /// Initializes the OS HID backend.
    ///
    /// # Errors
    /// Returns an error string if the underlying OS `IOHIDManager` fails to initialize.
    pub fn new() -> Res<Self> {
        #[cfg(feature = "hw-hid")]
        {
            let api = hidapi::HidApi::new().map_err(|e| format!("HID unavailable: {e}"))?;
            Ok(Self { api: Some(api) })
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            Ok(Self::default())
        }
    }

    /// Enumerates logical USB / 2.4GHz HID devices exposing at least one Vendor-Defined collection (`>= 0xFF00`).
    ///
    /// # Errors
    /// Returns an error if the OS device list refresh fails.
    pub fn list_vendor_devices(&mut self) -> Res<Vec<LogicalDevice>> {
        #[cfg(feature = "hw-hid")]
        {
            let api = self
                .api
                .as_mut()
                .ok_or_else(|| "HID uninitialized".to_string())?;
            api.refresh_devices()
                .map_err(|e| format!("could not list HID devices: {e}"))?;
            let raw = api
                .device_list()
                .filter(|info| is_vendor_usage_page(info.usage_page()))
                .map(|info| RawCollectionInfo {
                    path: info.path().to_owned(),
                    vendor_id: info.vendor_id(),
                    product_id: info.product_id(),
                    serial: info.serial_number().unwrap_or("").to_string(),
                    product: info.product_string().unwrap_or("").to_string(),
                    manufacturer: info.manufacturer_string().unwrap_or("").to_string(),
                    usage_page: info.usage_page(),
                    usage: info.usage(),
                    interface: info.interface_number(),
                });
            Ok(group_vendor_only(raw))
        }
        #[cfg(not(feature = "hw-hid"))]
        {
            Ok(Vec::new())
        }
    }
}
