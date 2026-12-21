//! Stateful poller classification preserving the last valid battery reading when a 2.4GHz
//! peripheral enters light sleep (`Asleep`) without sending display-waking traffic.

use crate::diagnostics;
use crate::Reading;

/// Outcome of a single vendor HID poll exchange against a 2.4GHz receiver.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PollOutcome {
    /// Peripheral is awake and returned a fresh battery reading.
    Online(Reading),
    /// Receiver is plugged in, but the wireless peripheral is in light sleep (e.g. after 10s idle).
    Asleep,
    /// Receiver was unplugged or failed communication unexpectedly.
    Offline,
}

/// Classifies a driver error string into [`PollOutcome::Asleep`] or [`PollOutcome::Offline`].
///
/// Expected idle/sleep states (`"mouse is asleep"`, `"keyboard is off"`, `"not connected"`,
/// `"waiting ..."`, or a timeout after the device previously reported) map to [`PollOutcome::Asleep`]
/// so UI cards preserve the last known battery percentage instead of blanking out.
pub fn classify_error(error: &str, ever_read: bool) -> PollOutcome {
    if diagnostics::is_expected_failure(error, ever_read)
        || diagnostics::OFF_OR_ASLEEP.is_match(error)
    {
        PollOutcome::Asleep
    } else {
        PollOutcome::Offline
    }
}

/// Per-device reading cache retaining the last known percentage across light-sleep cycles.
#[derive(Debug, Clone, Default)]
pub struct CachedDeviceReading {
    /// Most recent verified [`Reading`], retained while `is_asleep` is `true`.
    pub last_reading: Option<Reading>,
    /// `true` when the wireless peripheral is currently napping on battery power.
    pub is_asleep: bool,
    /// `true` when the 2.4GHz USB receiver is present on the USB bus.
    pub is_online: bool,
}

impl CachedDeviceReading {
    /// Transitions cached device state according to a new [`PollOutcome`].
    pub fn apply(&mut self, outcome: PollOutcome) {
        match outcome {
            PollOutcome::Online(reading) => {
                self.last_reading = Some(reading);
                self.is_asleep = false;
                self.is_online = true;
            }
            PollOutcome::Asleep => {
                self.is_asleep = true;
                self.is_online = true;
            }
            PollOutcome::Offline => {
                self.is_asleep = false;
                self.is_online = false;
            }
        }
    }

    /// Applies a raw [`crate::Res<Reading>`] directly by classifying errors against whether this
    /// device has previously produced a valid reading.
    pub fn apply_result(&mut self, result: crate::Res<Reading>) -> PollOutcome {
        let outcome = match result {
            Ok(reading) => PollOutcome::Online(reading),
            Err(err) => classify_error(&err, self.last_reading.is_some()),
        };
        self.apply(outcome);
        outcome
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_last_valid_level_across_mouse_light_sleep() {
        let mut cache = CachedDeviceReading::default();
        cache.apply(PollOutcome::Online(Reading::new(84, false).with_voltage(4030)));
        cache.apply(PollOutcome::Asleep);
        assert!(cache.is_asleep);
        assert!(cache.is_online);
        assert_eq!(cache.last_reading.unwrap().capacity, 84);
        assert_eq!(cache.last_reading.unwrap().voltage_mv, Some(4030));
    }

    #[test]
    fn classifies_driver_sleep_and_disconnect_messages() {
        assert_eq!(classify_error("mouse is asleep", false), PollOutcome::Asleep);
        assert_eq!(classify_error("timeout waiting for battery response", true), PollOutcome::Asleep);
        assert_eq!(classify_error("Cannot write to hid device", true), PollOutcome::Offline);
    }
}
