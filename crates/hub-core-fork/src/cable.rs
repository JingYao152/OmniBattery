//! Pairs a device's wired USB charging PID with its 2.4GHz wireless receiver PID so charging
//! state merges into a single unified card instead of duplicating device entries.

use std::sync::LazyLock;

use regex::Regex;

use crate::drivers::{razer_devices, sinowealth, table};
use crate::LogicalDevice;

/// Static mapping between a 2.4GHz dongle Product ID and its companion wired USB charging Product ID.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CablePair {
    /// USB Vendor ID shared by the dongle and wired mode.
    pub vendor_id: u16,
    /// USB Product ID of the 2.4GHz wireless receiver.
    pub dongle_pid: u16,
    /// USB Product ID exposed when the peripheral is plugged in via USB-C cable.
    pub wired_pid: u16,
}

/// Registry of explicit wired-to-2.4G PID pairs.
pub const KNOWN_CABLE_PAIRS: &[CablePair] = &[
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF503,
        wired_pid: 0xF501,
    },
    // Compx / VGN Dragonfly F1 PRO MAX (lab-verified: 1K receiver 0xF503 or 4K receiver 0xF505,
    // USB-C charging cable PID 0xF506).
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF503,
        wired_pid: 0xF506,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF505,
        wired_pid: 0xF506,
    },
    // Compx / VXE Dragonfly R1 Pro Max, Pulsar X2 V2, LAMZU Atlantis/Thorn, Zaopin Z2, GravaStar, IO Aurora.
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF58A,
        wired_pid: 0xF58C,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF508,
        wired_pid: 0xF507,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF50D,
        wired_pid: 0xF50F,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF510,
        wired_pid: 0xF50F,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF527,
        wired_pid: 0xF526,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xF54B,
        wired_pid: 0xF549,
    },
    CablePair {
        vendor_id: 0x3554,
        dongle_pid: 0xFB08,
        wired_pid: 0xFB09,
    },
    CablePair {
        vendor_id: 0x3837,
        dongle_pid: 0x600A,
        wired_pid: 0x6009,
    },
    CablePair {
        vendor_id: 0x046A,
        dongle_pid: 0x00EA,
        wired_pid: 0x00E3,
    },
    CablePair {
        vendor_id: 0x373B,
        dongle_pid: 0x11CB,
        wired_pid: 0x11CA,
    },
    CablePair {
        vendor_id: 0x373B,
        dongle_pid: 0x1204,
        wired_pid: 0x1203,
    },
];

/// Resolves the first companion 2.4GHz `dongle_pid` for a connected `wired_pid`, if known.
pub fn matching_dongle_pid(vendor_id: u16, wired_pid: u16) -> Option<u16> {
    matching_dongle_pids(vendor_id, wired_pid).next()
}

/// Yields all candidate 2.4GHz `dongle_pid`s known to pair with `(vendor_id, wired_pid)`.
///
/// Some wired peripheral PIDs (such as `0x3554:0xF506` VGN F1 PRO MAX) can pair with either the
/// stock 1K receiver (`0xF503`) or the optional 4K receiver (`0xF505`).
pub fn matching_dongle_pids(vendor_id: u16, wired_pid: u16) -> impl Iterator<Item = u16> {
    KNOWN_CABLE_PAIRS
        .iter()
        .filter(move |p| p.vendor_id == vendor_id && p.wired_pid == wired_pid)
        .map(|p| p.dongle_pid)
}

/// Returns `true` when `product` carries an explicit wireless receiver / dongle descriptor token
/// (e.g. `"VGN Mouse 2.4G Receiver"`, `"ATK 8K Dongle"`) without a wired suffix.
pub fn is_wireless_receiver_name(product: &str) -> bool {
    let lower = product.trim().to_ascii_lowercase();
    if lower.is_empty()
        || lower.contains("wired")
        || lower.contains("(cable)")
        || lower.contains("dual mode")
    {
        return false;
    }
    lower.contains("receiver")
        || lower.contains("dongle")
        || lower.contains("2.4g")
        || lower.contains("transmitter")
        || lower.contains("wireless adapter")
}

/// Returns `true` when `device` is deterministically a direct USB-C wired cable identity rather
/// than a 2.4GHz wireless receiver.
pub fn is_wired_cable_device(device: &LogicalDevice, driver_id: Option<&str>) -> bool {
    let is_known_wired = KNOWN_CABLE_PAIRS
        .iter()
        .any(|p| p.vendor_id == device.vendor_id && p.wired_pid == device.product_id);
    let is_known_dongle = KNOWN_CABLE_PAIRS
        .iter()
        .any(|p| p.vendor_id == device.vendor_id && p.dongle_pid == device.product_id);
    if is_known_wired && !is_known_dongle {
        return true;
    }
    if let Some(fam) = family_of_live(device, driver_id) {
        if fam.companion {
            return false;
        }
        if let Some(cable) = fam.cable {
            return cable;
        }
    }
    let lower = device.product.trim().to_ascii_lowercase();
    lower.contains("wired") || lower.contains("(cable)")
}

/// Returns `true` when `device` represents a 2.4GHz wireless receiver / dongle endpoint eligible
/// to absorb a companion wired charging identity.
pub fn is_wireless_receiver_device(device: &LogicalDevice, driver_id: Option<&str>) -> bool {
    if is_wired_cable_device(device, driver_id) {
        return false;
    }
    let is_known_dongle = KNOWN_CABLE_PAIRS
        .iter()
        .any(|p| p.vendor_id == device.vendor_id && p.dongle_pid == device.product_id);
    if is_known_dongle {
        return true;
    }
    if let Some(fam) = family_of_live(device, driver_id) {
        if fam.companion {
            return false;
        }
        if fam.cable == Some(false) {
            return true;
        }
    }
    is_wireless_receiver_name(&device.product)
}

/// Product family grouping connecting a wireless receiver, its wired cable PID, and companion chips.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Family {
    /// Shared family identifier matching wireless and wired modes of the same hardware line.
    pub key: String,
    /// `Some(true)` for wired cable mode, `Some(false)` for wireless receiver, `None` if shared.
    pub cable: Option<bool>,
    /// `true` for auxiliary receiver sub-devices (such as radio co-processors) that are never polled.
    pub companion: bool,
}

fn fam(key: &str, cable: Option<bool>, companion: bool) -> Family {
    Family {
        key: key.to_string(),
        cable,
        companion,
    }
}

fn explicit(id: &str) -> Option<Family> {
    Some(match id {
        "3837:600a" => fam("family:MCHOSE V9 Turbo+", Some(false), false),
        "3837:6008" => fam("family:MCHOSE V9 Turbo+", Some(false), true),
        "3837:6009" => fam("family:MCHOSE V9 Turbo+", Some(true), false),
        "046a:00ea" => fam("family:CHERRY MX 3.0S Wireless", Some(false), false),
        "046a:00e3" => fam("family:CHERRY MX 3.0S Wireless", Some(true), false),
        "373b:11cb" => fam("family:ATK N9 PRO", Some(false), false),
        "373b:11ca" => fam("family:ATK N9 PRO", Some(true), false),
        "373b:1204" => fam("family:ATK N9 Ultra", Some(false), false),
        "373b:1203" => fam("family:ATK N9 Ultra", Some(true), false),
        "1d57:2015" => fam("beken:1d57", Some(true), false),
        "0b05:1ace" => fam("family:ASUS ROG OMNI receiver", Some(false), false),
        _ => return None,
    })
}

const SAME_DRIVER_ON_CABLE: [&str; 15] = [
    "kysona",
    "compx",
    "mchose-mouse",
    "sinowealth",
    "beken",
    "bitmouse",
    "yjx",
    "akko",
    "cherry",
    "rapoo",
    "gearhub",
    "bytech",
    "bloody",
    "atkHoltek",
    "controllers",
];

static RAZER_SUFFIX: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r" (wired|wireless|receiver)( alt)?$").unwrap());

fn razer_family(product_id: u16) -> Option<Family> {
    let (_, _, row_name) = razer_devices::RAZER_DEVICES
        .iter()
        .find(|(pid, _, _)| *pid == product_id)?;
    let name = if product_id == 0x00e8 {
        "naga v3 pro wireless"
    } else {
        row_name
    };
    let cable = RAZER_SUFFIX.captures(name).map(|c| &c[1] == "wired");
    Some(Family {
        key: format!("razer:{}", RAZER_SUFFIX.replace(name, "")),
        cable,
        companion: false,
    })
}

/// Resolves the [`Family`] connecting a receiver and its wired charging cable mode.
pub fn family_of(
    vendor_id: u16,
    product_id: u16,
    product: &str,
    driver_id: Option<&str>,
) -> Option<Family> {
    let hex = format!("{vendor_id:04x}:{product_id:04x}");
    if let Some(f) = explicit(&hex) {
        return Some(f);
    }
    if driver_id == Some("sinowealth") && vendor_id == sinowealth::GLORIOUS {
        if let Some(index) = sinowealth::GLORIOUS_MODELS
            .iter()
            .position(|pair| pair.contains(&product_id))
        {
            return Some(Family {
                key: format!("glorious:{index}"),
                cable: Some(sinowealth::GLORIOUS_MODELS[index][0] == product_id),
                companion: false,
            });
        }
    }
    match driver_id {
        Some("tabled") => {
            let probe = crate::device::test_device(vendor_id, product_id, product, &[]);
            let entry = table::find(&probe)?;
            let key = match &entry.family {
                Some(f) => f.clone(),
                None => entry
                    .name
                    .strip_suffix(" (cable)")
                    .unwrap_or(&entry.name)
                    .to_string(),
            };
            Some(Family {
                key: format!("family:{key}"),
                cable: entry.wired.then_some(true),
                companion: false,
            })
        }
        Some("darmoshark") => Some(fam("family:Darmoshark", Some(false), false)),
        Some("zowie") => Some(fam(
            "family:ZOWIE DW",
            Some(product_id == crate::drivers::zowie::CABLE),
            false,
        )),
        Some("turtle-beach") => Some(fam(
            "family:Turtle Beach Burst II Air",
            Some(product_id == crate::drivers::turtle_beach::CABLE),
            false,
        )),
        Some("razer") => razer_family(product_id),
        Some(d) if SAME_DRIVER_ON_CABLE.contains(&d) => Some(Family {
            key: format!("{d}:{vendor_id:04x}"),
            cable: None,
            companion: false,
        }),
        _ => None,
    }
}

/// Convenience wrapper calling [`family_of`] on a live [`LogicalDevice`].
pub fn family_of_live(device: &LogicalDevice, driver_id: Option<&str>) -> Option<Family> {
    family_of(device.vendor_id, device.product_id, &device.product, driver_id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_and_same_driver_families() {
        let f = family_of(0x3837, 0x6009, "MCHOSE V9 Turbo+ HEADSET", None).unwrap();
        assert_eq!(f.key, "family:MCHOSE V9 Turbo+");
        assert_eq!(f.cable, Some(true));
        let f = family_of(0x3554, 0xf58a, "VXE", Some("kysona")).unwrap();
        assert_eq!(f, fam("kysona:3554", None, false));
        assert!(family_of(0x1234, 1, "", Some("playstation")).is_none());
        assert_eq!(
            family_of(0x0b05, 0x1ace, "", Some("rog-omni")),
            Some(fam("family:ASUS ROG OMNI receiver", Some(false), false))
        );
        assert_eq!(
            family_of(0x0b05, 0x1b63, "", Some("tabled")).map(|f| f.key).as_deref(),
            Some("family:ASUS ROG OMNI receiver")
        );
    }

    #[test]
    fn every_cable_entry_in_the_table_has_a_wireless_partner_in_its_family() {
        let key = |e: &table::Entry| {
            family_of(e.vendor_id, e.product_ids[0], "", Some("tabled")).map(|f| f.key)
        };
        let darmoshark = family_of(0x1915, 0xff10, "", Some("darmoshark")).map(|f| f.key);
        let omni = family_of(0x0b05, 0x1ace, "", Some("rog-omni")).map(|f| f.key);
        let all = table::devices();
        let lonely: Vec<&str> = all
            .iter()
            .filter(|e| e.wired)
            .filter(|e| !all.iter().any(|o| !o.wired && key(o) == key(e)))
            .filter(|e| key(e) != darmoshark && key(e) != omni)
            .map(|e| e.name.as_str())
            .collect();
        assert_eq!(lonely, Vec::<&str>::new());
    }

    #[test]
    fn vgn_f1_pro_max_wired_cable_pairs_with_1k_and_4k_receivers_and_classifies_roles() {
        let pids: Vec<u16> = matching_dongle_pids(0x3554, 0xF506).collect();
        assert_eq!(pids, vec![0xF503, 0xF505]);
        assert_eq!(matching_dongle_pid(0x3554, 0xF506), Some(0xF503));

        let dongle = crate::device::test_device(
            0x3554,
            0xF503,
            "VGN Mouse 2.4G Receiver",
            &[(0xFF02, 0x0002)],
        );
        let wired = crate::device::test_device(
            0x3554,
            0xF506,
            "VGN F1 PRO MAX",
            &[(0xFF02, 0x0002)],
        );
        assert!(is_wireless_receiver_device(&dongle, Some("kysona")));
        assert!(!is_wired_cable_device(&dongle, Some("kysona")));
        assert!(is_wired_cable_device(&wired, Some("kysona")));
        assert!(!is_wireless_receiver_device(&wired, Some("kysona")));
    }
}
