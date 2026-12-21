//! Stateful poller classification preserving the last valid battery reading when a 2.4GHz
//! peripheral enters light sleep (`Asleep`) without sending display-waking traffic.

use crate::Reading;

/// Outcome of a single vendor HID poll exchange against a 2.4GHz receiver.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PollOutcome {
    /// Peripheral is awake and returned a fresh battery reading.
    Online(Reading),
    /// Receiver is plugged in, but the wireless peripheral is in light sleep (e.g. after 10s idle).
    Asleep,
    /// Receiver was unplugged or failed communication twice consecutively.
    Offline,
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
}
