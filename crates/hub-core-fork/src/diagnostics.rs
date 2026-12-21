//! Error classification helpers matching upstream `battery-hub` diagnostic regexes.
//!
//! Distinguishes normal peripheral idle states (light sleep, powered off, awaiting first report)
//! from unexpected transport errors.

use std::sync::LazyLock;

use regex::Regex;

/// Matches messages indicating a peripheral is disconnected, waiting, off, or in light sleep.
pub static ASLEEP: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)^(not connected|waiting\b)|\bis (off|asleep)$").unwrap());

/// Matches messages indicating a host OS setting currently disables telemetry.
pub static TURNED_OFF_IN_SETTINGS: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"in Settings$").unwrap());

/// Matches legacy Python-dependency error texts.
pub static NEEDS_PYTHON: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^needs Python").unwrap());

/// Matches timeout or non-answering receiver error texts.
pub static NO_ANSWER: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)timeout|timed out|not answering").unwrap());

/// Matches receivers that respond without reporting a battery level.
pub static NO_LEVEL: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r" no battery level ").unwrap());

/// Matches messages indicating the wireless device is powered off or not answering.
pub static OFF_OR_ASLEEP: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)\bis (off|not answering)$").unwrap());

/// Returns `true` when `error` represents an expected idle or sleep condition rather than a
/// transport failure.
pub fn is_expected_failure(error: &str, ever_read: bool) -> bool {
    ASLEEP.is_match(error)
        || TURNED_OFF_IN_SETTINGS.is_match(error)
        || NO_LEVEL.is_match(error)
        || (NO_ANSWER.is_match(error) && ever_read)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expected_failures() {
        assert!(is_expected_failure("mouse is asleep", false));
        assert!(is_expected_failure("headset is off", false));
        assert!(is_expected_failure("not connected", false));
        assert!(is_expected_failure("waiting for device to report", false));
        assert!(is_expected_failure("timeout waiting for battery response", true));
        assert!(!is_expected_failure("timeout waiting for battery response", false));
        assert!(!is_expected_failure("Cannot write to hid device", true));
    }

    #[test]
    fn a_receiver_that_gives_no_battery_level_is_an_expected_answer() {
        assert!(is_expected_failure("mouse gives no battery level over this receiver", false));
        assert!(is_expected_failure("keyboard gives no battery level over its 2.4 GHz dongle", false));
        assert!(!is_expected_failure("no battery level", false));
    }
}
