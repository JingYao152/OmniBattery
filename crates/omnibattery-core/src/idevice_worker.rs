//! Apple iOS / iPadOS (`diagnostics_relay`) and Apple Watch (`companion_proxy`) coordinator.
//!
//! Enforces the deterministic 180-second Watch charging expiry rule so cached companion-registry
//! charging flags do not remain stuck after Apple Watch is removed from its magnetic puck.

use crate::snapshot::ChargingState;

/// Maximum age (`180` seconds) of an unconfirmed `companion_proxy` Apple Watch charging flag.
pub const WATCH_CHARGING_EXPIRY_SEC: u64 = 180;

/// Stateful per-Watch charging validator preventing stale `companion_proxy` charging indicators.
#[derive(Debug, Clone, Default)]
pub struct WatchChargingTracker {
    last_capacity_pct: Option<u8>,
    charging_confirmed_at_unix: Option<u64>,
}

impl WatchChargingTracker {
    /// Evaluates the effective [`ChargingState`] and last-confirmed timestamp for an Apple Watch.
    ///
    /// When `raw_companion_charging` remains `true` for more than [`WATCH_CHARGING_EXPIRY_SEC`]
    /// without either `live_power_event_seen` or an observed increase in `reported_pct`,
    /// the state degrades cleanly to [`ChargingState::Discharging`].
    pub fn resolve(
        &mut self,
        reported_pct: u8,
        raw_companion_charging: bool,
        live_power_event_seen: bool,
        now_unix: u64,
    ) -> (ChargingState, Option<u64>) {
        if !raw_companion_charging {
            self.last_capacity_pct = Some(reported_pct);
            self.charging_confirmed_at_unix = None;
            return (ChargingState::Discharging, None);
        }

        let pct_increased = self
            .last_capacity_pct
            .is_some_and(|prev| reported_pct > prev);
        if live_power_event_seen || pct_increased || self.last_capacity_pct.is_none() {
            self.charging_confirmed_at_unix = Some(now_unix);
        }
        self.last_capacity_pct = Some(reported_pct);

        if let Some(confirmed_at) = self.charging_confirmed_at_unix {
            if now_unix.saturating_sub(confirmed_at) <= WATCH_CHARGING_EXPIRY_SEC {
                let state = if reported_pct >= 100 {
                    ChargingState::Full
                } else {
                    ChargingState::Charging
                };
                return (state, Some(confirmed_at));
            }
        }

        (ChargingState::Discharging, self.charging_confirmed_at_unix)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expires_stale_apple_watch_charging_flag_after_180_seconds() {
        let mut tracker = WatchChargingTracker::default();
        let (s1, _) = tracker.resolve(65, true, true, 1_000);
        assert_eq!(s1, ChargingState::Charging);

        let (s2, _) = tracker.resolve(65, true, false, 1_120);
        assert_eq!(s2, ChargingState::Charging);

        let (s3, _) = tracker.resolve(65, true, false, 1_185);
        assert_eq!(s3, ChargingState::Discharging);
    }
}
