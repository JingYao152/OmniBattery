//! Device category icon classification heuristics ported from upstream `battery-hub`.

/// Canonical device icon kind identifiers recognized by the UI layer.
pub const TRAY_KINDS: [&str; 9] = [
    "mouse",
    "keyboard",
    "headset",
    "controller",
    "mic",
    "speaker",
    "camera",
    "pen",
    "plug",
];

/// Infers a canonical icon category (`"mouse"`, `"keyboard"`, `"headset"`, `"controller"`, or
/// `"plug"`) from a device's product descriptor and matched driver ID.
pub fn icon_for(product: &str, driver_id: &str) -> &'static str {
    let p = product.to_lowercase();
    if matches!(driver_id, "mchose" | "audeze" | "inzone")
        || p.contains("headset")
        || p.contains("headphone")
        || p.contains("earbud")
        || p.contains("buds")
        || razer_headset(&p)
    {
        return "headset";
    }
    if driver_id == "playstation" || p.contains("xbox") {
        return "controller";
    }
    if driver_id == "kysona" || p.contains("mouse") || is_mx_mouse(&p) {
        return "mouse";
    }
    if p.contains("keyboard") {
        return "keyboard";
    }
    if is_g_model(&p) {
        return "mouse";
    }
    if p.contains("controller") || p.contains("gamepad") || p.contains("dualsense") {
        return "controller";
    }
    "plug"
}

fn razer_headset(p: &str) -> bool {
    static RE: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| {
        regex::Regex::new(r"\b(barracuda|blackshark|kraken|nari)\b").unwrap()
    });
    RE.is_match(p)
}

fn is_mx_mouse(p: &str) -> bool {
    static RE: std::sync::LazyLock<regex::Regex> =
        std::sync::LazyLock::new(|| regex::Regex::new(r"\bmx (master|anywhere)\b").unwrap());
    RE.is_match(p)
}

fn is_g_model(p: &str) -> bool {
    static RE: std::sync::LazyLock<regex::Regex> =
        std::sync::LazyLock::new(|| regex::Regex::new(r"\b(g|gpro) ?\d{3}\b").unwrap());
    RE.is_match(p)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn icons_match_expected_categories() {
        assert_eq!(icon_for("DualSense Wireless Controller", "playstation"), "controller");
        assert_eq!(icon_for("VXE NordicMouse 1K Dongle", "kysona"), "mouse");
        assert_eq!(icon_for("MCHOSE V9 Turbo+", "mchose"), "headset");
        assert_eq!(icon_for("Razer Barracuda X Chroma", "tabled"), "headset");
        assert_eq!(icon_for("G913 TKL LIGHTSPEED Wireless RGB Mechanical Gaming Keyboard", "hidpp"), "keyboard");
        assert_eq!(icon_for("G502 X LIGHTSPEED", "hidpp"), "mouse");
    }
}
