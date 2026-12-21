//! Stateful poller classification preserving the last valid battery reading when a 2.4GHz
//! peripheral enters light sleep (`Asleep`) without sending display-waking traffic.

use crate::diagnostics;
use crate::platform::processes;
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

/// Structured outcome of a single vendor HID poll including optional read-only vendor driver
/// conflict diagnostics when the exchange timed out or failed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PollReport {
    /// Classified reachability outcome (`Online`, `Asleep`, or `Offline`).
    pub outcome: PollOutcome,
    /// Read-only name of a running official vendor driver process that may be contending for the
    /// shared HID interface when this poll timed out or failed.
    pub conflict_process: Option<String>,
}

impl PollReport {
    /// Creates a [`PollReport`] with no detected conflicting vendor process.
    pub const fn without_conflict(outcome: PollOutcome) -> Self {
        Self {
            outcome,
            conflict_process: None,
        }
    }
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

/// Evaluates a raw driver poll result alongside pure read-only vendor process conflict matching
/// against an explicit `running_processes` slice.
///
/// Successful reads always clear `conflict_process`. Failures (other than receivers that
/// inherently report no battery level) check `running_processes` for official vendor suites
/// matching `(vendor_id, driver_id)`.
pub fn diagnose_poll_result_with_processes<S: AsRef<str>>(
    result: crate::Res<Reading>,
    ever_read: bool,
    vendor_id: u16,
    driver_id: Option<&str>,
    running_processes: &[S],
) -> PollReport {
    match result {
        Ok(reading) => PollReport::without_conflict(PollOutcome::Online(reading)),
        Err(err) => {
            let outcome = classify_error(&err, ever_read);
            let conflict_process = if diagnostics::NO_LEVEL.is_match(&err) {
                None
            } else {
                processes::detect_vendor_conflict_in(vendor_id, driver_id, running_processes)
            };
            PollReport {
                outcome,
                conflict_process,
            }
        }
    }
}

/// Evaluates a raw driver poll result alongside read-only vendor process conflict detection via
/// [`processes::detect_vendor_conflict`] (using the injected process list when set, or a cached
/// read-only OS snapshot otherwise).
pub fn diagnose_poll_result(
    result: crate::Res<Reading>,
    ever_read: bool,
    vendor_id: u16,
    driver_id: Option<&str>,
) -> PollReport {
    match result {
        Ok(reading) => PollReport::without_conflict(PollOutcome::Online(reading)),
        Err(err) => {
            let outcome = classify_error(&err, ever_read);
            let conflict_process = if diagnostics::NO_LEVEL.is_match(&err) {
                None
            } else {
                processes::detect_vendor_conflict(vendor_id, driver_id)
            };
            PollReport {
                outcome,
                conflict_process,
            }
        }
    }
}

/// Per-device reading cache retaining the last known percentage across light-sleep cycles and
/// optional read-only conflicting vendor driver diagnostics on poll failures/timeouts.
#[derive(Debug, Clone, Default)]
pub struct CachedDeviceReading {
    /// Most recent verified [`Reading`], retained while `is_asleep` is `true`.
    pub last_reading: Option<Reading>,
    /// `true` when the wireless peripheral is currently napping on battery power.
    pub is_asleep: bool,
    /// `true` when the 2.4GHz USB receiver is present on the USB bus.
    pub is_online: bool,
    /// Read-only name of a conflicting vendor driver process detected during the latest failed or
    /// timed-out poll, cleared automatically on the next successful [`PollOutcome::Online`] read.
    pub conflict_process: Option<String>,
}

impl CachedDeviceReading {
    /// Transitions cached device state according to a new [`PollOutcome`].
    pub fn apply(&mut self, outcome: PollOutcome) {
        match outcome {
            PollOutcome::Online(reading) => {
                self.last_reading = Some(reading);
                self.is_asleep = false;
                self.is_online = true;
                self.conflict_process = None;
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

    /// Transitions cached device state from a [`PollReport`], updating `conflict_process`
    /// atomically alongside reachability state.
    pub fn apply_report(&mut self, report: PollReport) {
        self.apply(report.outcome);
        self.conflict_process = report.conflict_process;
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

    #[test]
    fn diagnoses_vendor_conflict_on_timeout_and_clears_on_recovery() {
        let procs = vec!["lghub_agent", "Razer Synapse 3", "iCUE", "SteelSeries GG"];
        let mut cache = CachedDeviceReading::default();

        // Cold-start timeout with G Hub running surfaces Offline + conflict_process.
        let report = diagnose_poll_result_with_processes(
            Err("timeout waiting for battery response".into()),
            false,
            0x046D,
            Some("hidpp"),
            &procs,
        );
        assert_eq!(report.outcome, PollOutcome::Offline);
        assert_eq!(report.conflict_process.as_deref(), Some("lghub_agent"));
        cache.apply_report(report);
        assert_eq!(cache.conflict_process.as_deref(), Some("lghub_agent"));

        // Recovery clears conflict_process and stores live reading.
        let ok = diagnose_poll_result_with_processes(
            Ok(Reading::new(91, false)),
            false,
            0x046D,
            Some("hidpp"),
            &procs,
        );
        assert_eq!(ok.conflict_process, None);
        cache.apply_report(ok);
        assert_eq!(cache.conflict_process, None);
        assert_eq!(cache.last_reading.unwrap().capacity, 91);

        // Subsequent timeout preserves last reading, marks Asleep, and attaches conflict_process.
        let asleep_conflict = diagnose_poll_result_with_processes(
            Err("timeout waiting for battery response".into()),
            true,
            0x046D,
            Some("hidpp"),
            &procs,
        );
        assert_eq!(asleep_conflict.outcome, PollOutcome::Asleep);
        assert_eq!(asleep_conflict.conflict_process.as_deref(), Some("lghub_agent"));
        cache.apply_report(asleep_conflict);
        assert!(cache.is_asleep);
        assert_eq!(cache.last_reading.unwrap().capacity, 91);
        assert_eq!(cache.conflict_process.as_deref(), Some("lghub_agent"));

        // Receiver that inherently exposes no battery level does not flag a false process conflict.
        let no_level = diagnose_poll_result_with_processes(
            Err("mouse gives no battery level over this receiver".into()),
            false,
            0x046D,
            Some("hidpp"),
            &procs,
        );
        assert_eq!(no_level.outcome, PollOutcome::Asleep);
        assert_eq!(no_level.conflict_process, None);
    }
}
