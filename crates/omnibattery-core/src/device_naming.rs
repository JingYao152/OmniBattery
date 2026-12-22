//! Deterministic offline peripheral model-name recognition, OEM chip-vendor noise stripping,
//! declarative protocol-table model lookup, and paired wired-to-2.4GHz model propagation.
//!
//! # Design & Safety Invariants
//! - **100% Offline & Zero I/O**: Operates purely over in-memory [`LogicalDevice`] descriptors,
//!   static `hub-core-fork` catalogs, and caller-supplied [`HidCacheStore`] snapshots.
//! - **Specificity Monotonicity**: Never overwrites an already-specific peripheral model string
//!   (score `2`, e.g. `"G502 X LIGHTSPEED"` or `"VXE R2 PRO"`) with a generic category label.

use std::collections::BTreeMap;

use hub_core_fork::cable::{family_of_live, matching_dongle_pids};
use hub_core_fork::device::LogicalDevice;
use hub_core_fork::drivers::{razer_devices, table};

use crate::hid_cache::HidCacheStore;

/// Known non-consumer radio, MCU, or USB bridge IC vendor strings that should never be prepended
/// to user-facing peripheral model names.
const OEM_CHIP_VENDORS: &[&str] = &[
    "nordic semiconductor",
    "sinowealth",
    "weltrend",
    "by tech",
    "evision",
    "generic",
    "holtek",
    "nordic",
    "pixart",
    "semico",
    "telink",
    "beken",
    "compx",
    "sonix",
    "usb",
];

/// Trailing 2.4GHz dongle/mode suffixes stripped when a meaningful brand or model stem precedes them.
const STRIPPABLE_RECEIVER_SUFFIXES: &[&str] = &[
    " 2.4g wireless receiver",
    " 2.4g wireless dongle",
    " 2.4g wireless adapter",
    " wireless receiver",
    " wireless adapter",
    " wireless dongle",
    " 2.4g receiver",
    " 2.4g dongle",
    " usb receiver",
    " 1k receiver",
    " 2k receiver",
    " 4k receiver",
    " 8k receiver",
    " 1k dongle",
    " 2k dongle",
    " 4k dongle",
    " 8k dongle",
];

/// Parenthetical transport tags stripped from declarative table entry names.
const STRIPPABLE_PAREN_TAGS: &[&str] = &[
    " (dongle)",
    " (cable)",
    " (wired)",
    " (wireless)",
    " (receiver)",
    " (2.4g)",
];

/// Returns `true` when `manufacturer` identifies an OEM MCU/RF chip vendor rather than a consumer
/// peripheral brand.
#[must_use]
pub fn is_oem_chip_vendor(manufacturer: &str) -> bool {
    let normalized = normalize_vendor_token(manufacturer);
    if normalized.is_empty() {
        return true;
    }
    OEM_CHIP_VENDORS.contains(&normalized.as_str())
}

fn normalize_vendor_token(raw: &str) -> String {
    let collapsed = collapse_whitespace(raw);
    let mut lower = collapsed.to_ascii_lowercase();
    for suffix in [
        ", inc.",
        " inc.",
        " inc",
        " co., ltd.",
        " co.,ltd.",
        " co., ltd",
        " corp.",
        " corp",
        " technology",
        " tech.",
        " electronics",
        " semiconductor",
    ] {
        if lower == "nordic semiconductor" {
            break;
        }
        if let Some(stripped) = lower.strip_suffix(suffix) {
            let trimmed = stripped.trim();
            if !trimmed.is_empty() {
                lower = trimmed.to_string();
            }
        }
    }
    lower
}

fn collapse_whitespace(raw: &str) -> String {
    raw.replace('\u{00A0}', " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

/// Strips leading OEM chip-vendor prefixes (such as `"Compx "` or `"BY Tech "`) from `label`
/// whenever a non-empty product stem remains.
#[must_use]
pub fn strip_leading_oem_vendor(label: &str) -> String {
    let cleaned = collapse_whitespace(label);
    if cleaned.is_empty() {
        return cleaned;
    }
    let lower = cleaned.to_ascii_lowercase();
    for &oem in OEM_CHIP_VENDORS {
        if oem == "usb" || oem == "generic" {
            continue;
        }
        if lower.starts_with(oem) {
            let rest = &cleaned[oem.len()..];
            if let Some(after_sep) = rest
                .strip_prefix(' ')
                .or_else(|| rest.strip_prefix('-'))
                .or_else(|| rest.strip_prefix('_'))
            {
                let trimmed = after_sep.trim();
                if !trimmed.is_empty() {
                    return trimmed.to_string();
                }
            }
        }
    }
    cleaned
}

/// Cleans a raw USB `product` and `manufacturer` pair by omitting OEM chip-vendor noise and
/// redundant trailing 2.4GHz receiver descriptors while preserving brand and model tokens.
#[must_use]
pub fn clean_usb_product_label(product: &str, manufacturer: &str) -> String {
    let raw_product = strip_leading_oem_vendor(product);
    let mfg = collapse_whitespace(manufacturer);

    let combined = if !raw_product.is_empty() {
        if !mfg.is_empty()
            && !is_oem_chip_vendor(&mfg)
            && !raw_product
                .to_ascii_lowercase()
                .contains(&mfg.to_ascii_lowercase())
            && model_specificity_score(&raw_product) > 0
        {
            format!("{mfg} {raw_product}")
        } else {
            raw_product
        }
    } else {
        String::new()
    };

    strip_redundant_receiver_suffixes(&combined)
}

fn strip_redundant_receiver_suffixes(label: &str) -> String {
    let mut cur = collapse_whitespace(label);
    if cur.is_empty() {
        return cur;
    }

    let lower_full = cur.to_ascii_lowercase();
    if lower_full.contains("hyperpolling wireless dongle")
        || lower_full.contains("mouse dock pro")
        || lower_full.contains("rog omni receiver")
    {
        return cur;
    }

    loop {
        let lower = cur.to_ascii_lowercase();
        let mut changed = false;
        for &tag in STRIPPABLE_PAREN_TAGS {
            if lower.ends_with(tag) {
                let candidate = cur[..cur.len() - tag.len()].trim();
                if is_meaningful_stem(candidate) {
                    cur = candidate.to_string();
                    changed = true;
                    break;
                }
            }
        }
        if !changed {
            break;
        }
    }

    let lower = cur.to_ascii_lowercase();
    for &suffix in STRIPPABLE_RECEIVER_SUFFIXES {
        if lower.ends_with(suffix) {
            let candidate = cur[..cur.len() - suffix.len()].trim();
            if is_meaningful_stem(candidate) {
                return candidate.to_string();
            }
        }
    }

    cur
}

fn is_meaningful_stem(stem: &str) -> bool {
    let trimmed = stem.trim();
    if trimmed.len() < 2 {
        return false;
    }
    let lower = trimmed.to_ascii_lowercase();
    !matches!(
        lower.as_str(),
        "2.4g"
            | "2.4ghz"
            | "usb"
            | "wireless"
            | "gaming"
            | "mouse"
            | "keyboard"
            | "headset"
            | "earbuds"
            | "controller"
            | "gamepad"
            | "device"
            | "receiver"
            | "dongle"
            | "adapter"
            | "unknown"
            | "dual mode"
    )
}

/// Scores how specifically `label` identifies a concrete peripheral model:
/// - `0`: Empty or generic placeholder (`"2.4G Wireless Device"`, `"USB Receiver"`, `"Unknown device"`).
/// - `1`: Brand + generic category without a model code (`"VGN Mouse"`, `"Logitech Keyboard"`).
/// - `2`: Concrete model identifier (`"VGN F1 PRO MAX"`, `"Lofree Flow Lite84"`, `"G502 X"`).
#[must_use]
pub fn model_specificity_score(label: &str) -> u8 {
    let cleaned = collapse_whitespace(label);
    if cleaned.is_empty() {
        return 0;
    }
    let lower = cleaned.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "unknown device"
            | "usb device"
            | "usb composite device"
            | "usb input device"
            | "wireless device"
            | "2.4g device"
            | "2.4g wireless device"
            | "2.4g wireless receiver"
            | "2.4g receiver"
            | "2.4g dongle"
            | "2.4g wireless dongle"
            | "usb receiver"
            | "wireless receiver"
            | "wireless dongle"
            | "2.4g mouse"
            | "2.4g wireless mouse"
            | "2.4g keyboard"
            | "2.4g wireless keyboard"
            | "wireless mouse"
            | "wireless keyboard"
            | "wireless headset"
            | "gaming mouse"
            | "gaming keyboard"
            | "gaming headset"
            | "usb gaming mouse"
            | "usb gaming keyboard"
            | "dual mode product"
            | "2.4g dual mode product"
    ) || lower.starts_with("usb hid ")
        || lower.starts_with("2.4g device ")
    {
        return 0;
    }

    let tokens: Vec<&str> = lower.split_whitespace().collect();
    if tokens.len() == 2
        && matches!(
            tokens[1],
            "mouse"
                | "keyboard"
                | "headset"
                | "earbuds"
                | "controller"
                | "gamepad"
                | "device"
                | "product"
        )
    {
        return 1;
    }
    if tokens.len() == 3
        && tokens[1] == "gaming"
        && matches!(tokens[2], "mouse" | "keyboard" | "headset")
    {
        return 1;
    }
    if tokens.len() == 4 && tokens[1..] == ["dual", "mode", "product"] {
        return 1;
    }

    2
}

/// Looks up a concrete model name for `dev` across `hub-core-fork`'s declarative [`table`],
/// explicit [`family_of_live`] groupings, and [`razer_devices::RAZER_DEVICES`].
#[must_use]
pub fn catalog_model_name(dev: &LogicalDevice, matched_driver: Option<&str>) -> Option<String> {
    if let Some(entry) = table::find(dev) {
        let raw = entry
            .family
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(entry.name.as_str());
        let cleaned = strip_redundant_receiver_suffixes(raw);
        if model_specificity_score(&cleaned) >= 2 {
            return Some(cleaned);
        }
    }

    if let Some(fam) = family_of_live(dev, matched_driver) {
        if fam.key == "family:ASUS ROG OMNI receiver" {
            return Some("ASUS ROG Omni Receiver".to_string());
        }
        if let Some(rest) = fam.key.strip_prefix("family:") {
            let cleaned = strip_redundant_receiver_suffixes(rest);
            if model_specificity_score(&cleaned) >= 2 {
                return Some(cleaned);
            }
        }
    }

    if dev.vendor_id == 0x1532
        && let Some((_, _, raw_razer)) = razer_devices::RAZER_DEVICES
            .iter()
            .find(|(pid, _, _)| *pid == dev.product_id)
    {
        return Some(format_razer_catalog_name(raw_razer));
    }

    None
}

fn format_razer_catalog_name(raw_name: &str) -> String {
    let lower = raw_name.trim().to_ascii_lowercase();
    if lower == "mouse dock pro" {
        return "Razer Mouse Dock Pro".to_string();
    }
    if lower == "hyperpolling wireless dongle" {
        return "Razer HyperPolling Wireless Dongle".to_string();
    }

    let mut base = lower.as_str();
    for suffix in [
        " wired alt",
        " wireless alt",
        " receiver alt",
        " wired",
        " wireless",
        " receiver",
    ] {
        if let Some(stripped) = base.strip_suffix(suffix) {
            base = stripped.trim();
            break;
        }
    }

    let formatted_words: Vec<String> = base
        .split_whitespace()
        .map(|word| match word {
            "v2" | "v3" | "v4" | "se" | "tkl" | "x" | "35k" => word.to_ascii_uppercase(),
            "hyperspeed" => "HyperSpeed".to_string(),
            "deathadder" => "DeathAdder".to_string(),
            "deathstalker" => "DeathStalker".to_string(),
            "blackwidow" => "BlackWidow".to_string(),
            "blackshark" => "BlackShark".to_string(),
            other => {
                let mut chars = other.chars();
                match chars.next() {
                    Some(first) => {
                        let mut s = String::new();
                        s.push(first.to_ascii_uppercase());
                        s.push_str(chars.as_str());
                        s
                    }
                    None => String::new(),
                }
            }
        })
        .collect();

    format!("Razer {}", formatted_words.join(" "))
}

/// Builds a `(vendor_id, product_id) -> specific_model_name` hint map from persisted
/// [`HidCacheStore`] entries, propagating specific wired companion model names (such as
/// `0x3554:0xF506` `"VGN F1 PRO MAX"`) onto their paired 2.4GHz receiver PIDs (`0x3554:0xF503`).
#[must_use]
pub fn extract_model_hints_from_cache(cache_store: &HidCacheStore) -> BTreeMap<(u16, u16), String> {
    let mut hints: BTreeMap<(u16, u16), String> = BTreeMap::new();

    for entry in cache_store.entries().values() {
        let cleaned = clean_usb_product_label(&entry.product_name, "");
        if model_specificity_score(&cleaned) < 2 {
            continue;
        }
        hints.insert((entry.vendor_id, entry.product_id), cleaned.clone());
        for dongle_pid in matching_dongle_pids(entry.vendor_id, entry.product_id) {
            hints
                .entry((entry.vendor_id, dongle_pid))
                .or_insert_with(|| cleaned.clone());
        }
    }

    hints
}

/// Resolves the best user-facing display name for a Vendor-Defined HID [`LogicalDevice`],
/// combining cleaned USB descriptors, optional paired wired companion descriptors, optional
/// persisted [`HidCacheStore`] model hints, and static `hub-core-fork` catalogs.
#[must_use]
pub fn resolve_hid_model_name(
    dev: &LogicalDevice,
    matched_driver: Option<&str>,
    paired_wired_dev: Option<&LogicalDevice>,
    cached_model_hints: Option<&BTreeMap<(u16, u16), String>>,
) -> String {
    let self_cleaned = clean_usb_product_label(&dev.product, &dev.manufacturer);
    let self_score = model_specificity_score(&self_cleaned);

    // 1. Live paired USB-C wired companion model name (e.g. 0xF506 "VGN F1 PRO MAX" -> 0xF503).
    if let Some(w_dev) = paired_wired_dev {
        let wired_cleaned = clean_usb_product_label(&w_dev.product, &w_dev.manufacturer);
        let wired_score = model_specificity_score(&wired_cleaned);
        if wired_score > self_score {
            return wired_cleaned;
        }
    }

    // 2. Previously observed companion wired / cached specific model hint.
    if let Some(hints) = cached_model_hints
        && let Some(hint) = hints.get(&(dev.vendor_id, dev.product_id))
        && model_specificity_score(hint) > self_score
    {
        return hint.clone();
    }

    // 3. Declarative hub-core-fork catalog / Razer / family lookup when USB string is generic.
    if self_score < 2
        && let Some(catalog) = catalog_model_name(dev, matched_driver)
        && model_specificity_score(&catalog) > self_score
    {
        return catalog;
    }

    // 4. Cleaned USB product descriptor.
    if !self_cleaned.is_empty() {
        return self_cleaned;
    }

    // 5. Non-OEM manufacturer fallback.
    let mfg = collapse_whitespace(&dev.manufacturer);
    if !mfg.is_empty() && !is_oem_chip_vendor(&mfg) {
        return format!("{mfg} 2.4G Receiver");
    }

    // 6. Driver / VID:PID diagnostic fallback.
    if let Some(driver) = matched_driver {
        return format!("{driver} ({:04X}:{:04X})", dev.vendor_id, dev.product_id);
    }
    format!("2.4G Device {:04X}:{:04X}", dev.vendor_id, dev.product_id)
}

/// Resolves the initial candidate label surfaced by the 30-second unknown 2.4GHz HID scanner.
#[must_use]
pub fn resolve_unknown_scanner_label(dev: &LogicalDevice) -> String {
    if let Some(catalog) = catalog_model_name(dev, None) {
        return catalog;
    }
    let cleaned = clean_usb_product_label(&dev.product, &dev.manufacturer);
    if !cleaned.is_empty() && !cleaned.eq_ignore_ascii_case("unknown device") {
        return cleaned;
    }
    let mfg = collapse_whitespace(&dev.manufacturer);
    if !mfg.is_empty() && !is_oem_chip_vendor(&mfg) {
        return format!("{mfg} 2.4G {:04X}:{:04X}", dev.vendor_id, dev.product_id);
    }
    format!("USB HID {:04X}:{:04X}", dev.vendor_id, dev.product_id)
}

#[cfg(test)]
mod tests {
    use std::ffi::CString;

    use hub_core_fork::device::{group_vendor_only, RawCollectionInfo};
    use hub_core_fork::Reading;

    use super::*;
    use crate::hid_cache::PersistedHidEntry;

    fn make_dev(vid: u16, pid: u16, product: &str, manufacturer: &str, page: u16) -> LogicalDevice {
        group_vendor_only(vec![RawCollectionInfo {
            path: CString::new("test-path").unwrap(),
            vendor_id: vid,
            product_id: pid,
            serial: String::new(),
            product: product.to_string(),
            manufacturer: manufacturer.to_string(),
            usage_page: page,
            usage: 0x0001,
            interface: 1,
        }])
        .into_iter()
        .next()
        .unwrap()
    }

    #[test]
    fn strips_oem_chip_vendors_and_redundant_receiver_suffixes() {
        let vgn_dongle = make_dev(0x3554, 0xF503, "VGN Mouse 2.4G Receiver", "Compx", 0xFF02);
        assert_eq!(
            resolve_hid_model_name(&vgn_dongle, Some("kysona"), None, None),
            "VGN Mouse"
        );

        let vgn_wired = make_dev(0x3554, 0xF506, "compx VGN F1 PRO MAX", "compx", 0xFF02);
        assert_eq!(
            resolve_hid_model_name(&vgn_wired, Some("kysona"), None, None),
            "VGN F1 PRO MAX"
        );

        let generic_dongle = make_dev(0x1A2C, 0x7FFF, "2.4G Wireless Device", "", 0xFF01);
        assert_eq!(
            resolve_unknown_scanner_label(&generic_dongle),
            "2.4G Wireless Device"
        );
    }

    #[test]
    fn propagates_paired_wired_model_both_live_and_from_persisted_hid_cache() {
        let dongle = make_dev(0x3554, 0xF503, "VGN Mouse 2.4G Receiver", "Compx", 0xFF02);
        let wired = make_dev(0x3554, 0xF506, "VGN F1 PRO MAX", "compx", 0xFF02);

        assert_eq!(
            resolve_hid_model_name(&dongle, Some("kysona"), Some(&wired), None),
            "VGN F1 PRO MAX"
        );

        let mut cache_store = HidCacheStore::load(None);
        cache_store.record_reading(
            "hid:3554:f503".to_string(),
            PersistedHidEntry {
                reading: Reading::new(98, false),
                vendor_id: 0x3554,
                product_id: 0xF503,
                product_name: "Compx VGN Mouse 2.4G Receiver".to_string(),
                driver_id: "kysona".to_string(),
                updated_at_ms: 1_797_930_000_000,
            },
        );
        cache_store.record_reading(
            "hid:3554:f506".to_string(),
            PersistedHidEntry {
                reading: Reading::new(95, true),
                vendor_id: 0x3554,
                product_id: 0xF506,
                product_name: "compx VGN F1 PRO MAX".to_string(),
                driver_id: "kysona".to_string(),
                updated_at_ms: 1_797_928_000_000,
            },
        );

        let hints = extract_model_hints_from_cache(&cache_store);
        assert_eq!(
            hints.get(&(0x3554, 0xF503)).map(String::as_str),
            Some("VGN F1 PRO MAX")
        );
        assert_eq!(
            resolve_hid_model_name(&dongle, Some("kysona"), None, Some(&hints)),
            "VGN F1 PRO MAX"
        );
    }

    #[test]
    fn upgrades_generic_usb_descriptors_from_declarative_table_and_razer_catalog() {
        let lofree = make_dev(0x05AC, 0x024F, "2.4G Wireless Receiver", "", 0xFF60);
        assert_eq!(
            resolve_hid_model_name(&lofree, Some("tabled"), None, None),
            "Lofree Flow Lite84"
        );

        let razer = make_dev(0x1532, 0x00C1, "USB Receiver", "Razer", 0xFF00);
        assert_eq!(
            resolve_hid_model_name(&razer, Some("razer"), None, None),
            "Razer Viper V3 Pro"
        );

        let mchose = make_dev(0x3837, 0x600A, "2.4G Wireless Receiver", "", 0xFF00);
        assert_eq!(
            resolve_hid_model_name(&mchose, Some("mchose"), None, None),
            "MCHOSE V9 Turbo+"
        );
    }
}
