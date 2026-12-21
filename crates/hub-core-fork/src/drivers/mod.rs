//! 2.4GHz vendor HID battery driver registry covering 40+ peripheral brands (ported from
//! MIT-licensed `battery-hub` `v3.0.0-beta.2` plus Keychron Link `0x51/0x52` and the 30-second
//! [`inspector::UnknownDeviceInspector`]).
//!
//! Drivers are evaluated in deterministic priority order via [`KNOWN`] or [`DriverRegistry`]; the
//! first matching driver claims the device.

use crate::poller::{diagnose_poll_result, PollOutcome, PollReport};
use crate::{Hid, LogicalDevice, Profile, Reading, Res};

/// Shared HID request/response exchange and voltage-scaling helpers.
pub mod exchange;

/// Akko / Telink wireless keyboard and mouse driver.
pub mod akko;
/// ATK Holtek wireless peripheral driver.
pub mod atk_holtek;
/// ATK virtual COM-port headset driver (framing & non-Windows stub).
pub mod atk_serial;
/// Audeze Maxwell wireless headset driver.
pub mod audeze;
/// Razer Barracuda X wireless headset driver.
pub mod barracuda_x;
/// Beken 2.4GHz broadcast/poll wireless mouse and keyboard driver.
pub mod beken;
/// Bitmouse / OEM wireless mouse driver.
pub mod bitmouse;
/// A4Tech Bloody wireless mouse driver.
pub mod bloody;
/// BY Tech wireless keyboard driver.
pub mod bytech;
/// BY Tech 8K wireless receiver driver (AULA / OEM keyboards).
pub mod bytech_8k;
/// CHERRY wireless keyboard and mouse driver.
pub mod cherry;
/// Compx `0x13` 2.4GHz wireless keyboard driver (`3554:fa09`, AULA, Lingbao, MCHOSE, VGN, RK).
pub mod compx;
/// Facade over [`compx`] exposing explicit Compx `0x13` keyboard helpers.
pub mod compx_kbd;
/// Multi-brand 2.4GHz wireless gamepad controller driver.
pub mod controllers;
/// CORSAIR NXP wireless keyboard/mouse driver.
pub mod corsair_nxp;
/// Darmoshark 2.4GHz wireless mouse driver.
pub mod darmoshark;
/// ELECOM wireless mouse/trackball driver.
pub mod elecom;
/// GearHub OEM wireless mouse driver.
pub mod gearhub;
/// Profile-driven generic HID driver backed by [`inspector::UnknownDeviceInspector`] rules.
pub mod generic;
/// Logitech HID++ 1.0 / 2.0 wireless mouse, keyboard, and receiver driver.
pub mod hidpp;
/// 30-second unknown 2.4GHz receiver differential scanner (`UnknownDeviceInspector`).
pub mod inspector;
/// Sony INZONE wireless headset and earbuds driver.
pub mod inzone;
/// Keychron 2.4GHz Link (`0x3434:0xD030`) Feature Report `0x51 -> 0x52` driver.
pub mod keychron;
/// Razer Kraken V3 Pro virtual COM-port driver (framing & non-Windows stub).
pub mod kraken_serial;
/// Compx / VXE / VGN / Kysona shared 17-byte wireless mouse driver (`0x3554:0xF503`, etc.).
pub mod kysona;
/// Logitech Lightspeed / Unifying / Bolt multi-slot receiver expansion helpers.
pub mod lightspeed;
/// Logitech F2 / ASTRO wireless headset driver.
pub mod logitech_f2;
pub mod mchose;
/// MCHOSE wireless mouse driver.
pub mod mchose_mouse;
/// MSI Clutch GM41 wireless mouse driver.
pub mod msi_gm41;
/// Nintendo Switch Pro Controller / Joy-Con HID battery driver.
pub mod nintendo;
/// Sony PlayStation DualShock 4 / DualSense HID battery driver.
pub mod playstation;
/// Sony PULSE 3D / PULSE Elite wireless headset driver.
pub mod pulse3d;
/// Rapoo 2.4GHz / NearLink wireless mouse and keyboard driver.
pub mod rapoo;
/// Razer HyperSpeed / 90-byte feature report wireless peripheral driver.
pub mod razer;
/// Static Razer USB PID catalog for matching and fallback product naming.
pub mod razer_devices;
/// ASUS ROG OMNI multi-device 2.4GHz receiver driver.
pub mod rog_omni;
/// Sinowealth / Glorious wireless mouse driver.
pub mod sinowealth;
/// Declarative multi-vendor HID device tables (`devices1..4.rs` + shared protocol parsers).
pub mod table;
pub mod tabled;
/// Turtle Beach Burst II Air wireless mouse driver.
pub mod turtle_beach;
/// YJX / MCHOSE G3 wireless mouse driver.
pub mod yjx;
/// BenQ ZOWIE DW wireless mouse driver.
pub mod zowie;

/// Unified trait implemented by every 2.4GHz vendor HID battery protocol driver.
pub trait Driver: Sync {
    /// Stable canonical driver identifier (e.g. `"kysona"`, `"compx"`, `"hidpp"`, `"razer"`).
    fn id(&self) -> &'static str;

    /// Returns `true` when this driver claims `device`.
    fn matches(&self, device: &LogicalDevice) -> bool;

    /// Executes one battery poll against `device` on the single-threaded [`Hid`] session.
    ///
    /// # Errors
    /// Returns a descriptive error string classified by [`crate::diagnostics::is_expected_failure`].
    fn read_battery(
        &self,
        hid: &mut Hid,
        device: &LogicalDevice,
        profile: Option<&Profile>,
    ) -> Res<Reading>;

    /// Returns `true` if the driver can query a persistent hardware identity (e.g. Bluetooth MAC).
    fn needs_identify(&self) -> bool {
        false
    }

    /// Queries a stable cross-transport identity string (such as `"mac:<hex>"` or `"logi:..."`).
    ///
    /// # Errors
    /// Returns an error if identification is unsupported or HID I/O fails.
    fn identify(&self, _hid: &mut Hid, _device: &LogicalDevice) -> Res<Option<String>> {
        Err("identify is not supported".into())
    }

    /// Returns `true` when this device reappears under a different USB PID on its charging cable.
    fn has_wired_identity(&self) -> bool {
        false
    }

    /// Returns `true` for event-driven streaming receivers rather than request/response polling.
    fn event_driven(&self) -> bool {
        false
    }

    /// Returns `true` for slow-responding dongles requiring a 20-second poll timeout budget.
    fn slow(&self) -> bool {
        false
    }
}

/// Ordered registry of all built-in vendor drivers (first matching driver wins).
pub static KNOWN: &[&dyn Driver] = &[
    &atk_serial::AtkSerial,
    &kraken_serial::KrakenSerial,
    &compx::Compx,
    &kysona::Kysona,
    &mchose::Mchose,
    &mchose_mouse::MchoseMouse,
    &sinowealth::Sinowealth,
    &beken::Beken,
    &bitmouse::Bitmouse,
    &yjx::Yjx,
    &cherry::Cherry,
    &akko::Akko,
    &rapoo::Rapoo,
    &gearhub::Gearhub,
    &bytech::Bytech,
    &bytech_8k::Bytech8k,
    &msi_gm41::MsiGm41,
    &bloody::Bloody,
    &darmoshark::Darmoshark,
    &zowie::Zowie,
    &turtle_beach::TurtleBeach,
    &corsair_nxp::CorsairNxp,
    &atk_holtek::AtkHoltek,
    &rog_omni::RogOmni,
    &keychron::Keychron,
    &tabled::Tabled,
    &audeze::Audeze,
    &barracuda_x::BarracudaX,
    &logitech_f2::LogitechF2,
    &pulse3d::Pulse3d,
    &razer::Razer,
    &inzone::Inzone,
    &playstation::PlayStation,
    &nintendo::Nintendo,
    &controllers::Controllers,
    &elecom::Elecom,
    &hidpp::Hidpp,
];

/// Returns the first built-in [`Driver`] claiming `device`, if any.
pub fn detect(device: &LogicalDevice) -> Option<&'static dyn Driver> {
    KNOWN.iter().copied().find(|d| d.matches(device))
}

/// Looks up a driver by [`Driver::id`], falling back to [`generic::Generic`] for calibrated rules.
pub fn by_id(id: &str) -> &'static dyn Driver {
    KNOWN
        .iter()
        .copied()
        .find(|d| d.id() == id)
        .unwrap_or(&generic::Generic)
}

/// Facade dispatching device matching, driver lookup, and stateful [`PollOutcome`] reads across
/// all built-in drivers and calibrated [`Profile`]s.
#[derive(Debug, Default, Clone, Copy)]
pub struct DriverRegistry;

impl DriverRegistry {
    /// Creates a new [`DriverRegistry`] backed by [`KNOWN`] and [`generic::Generic`].
    pub const fn new() -> Self {
        Self
    }

    /// Returns the number of registered built-in protocol drivers.
    pub fn driver_count(&self) -> usize {
        KNOWN.len()
    }

    /// Returns the number of declarative device entries loaded in [`table`].
    pub fn table_entry_count(&self) -> usize {
        table::devices().len()
    }

    /// Resolves the first matching built-in driver for `device`.
    pub fn detect(&self, device: &LogicalDevice) -> Option<&'static dyn Driver> {
        detect(device)
    }

    /// Looks up a driver by its canonical string ID, defaulting to [`generic::Generic`].
    pub fn by_id(&self, id: &str) -> &'static dyn Driver {
        by_id(id)
    }

    /// Polls `device` via its matched built-in driver (or `profile` via [`generic::Generic`]) and
    /// classifies the result into [`PollOutcome`].
    pub fn poll_device(
        &self,
        hid: &mut Hid,
        device: &LogicalDevice,
        profile: Option<&Profile>,
        ever_read: bool,
    ) -> Option<(&'static str, PollOutcome)> {
        self.poll_device_with_diagnostics(hid, device, profile, ever_read)
            .map(|(driver_id, report)| (driver_id, report.outcome))
    }

    /// Polls `device` via its matched built-in driver (or `profile` via [`generic::Generic`]) and
    /// returns a full [`PollReport`] including read-only vendor driver conflict diagnostics when
    /// the poll timed out or failed.
    pub fn poll_device_with_diagnostics(
        &self,
        hid: &mut Hid,
        device: &LogicalDevice,
        profile: Option<&Profile>,
        ever_read: bool,
    ) -> Option<(&'static str, PollReport)> {
        let driver: &'static dyn Driver = if let Some(d) = self.detect(device) {
            d
        } else if profile.is_some() {
            &generic::Generic
        } else {
            return None;
        };
        let report = diagnose_poll_result(
            driver.read_battery(hid, device, profile),
            ever_read,
            device.vendor_id,
            Some(driver.id()),
        );
        Some((driver.id(), report))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::test_device;

    #[test]
    fn ids_are_unique_and_include_all_ported_drivers_plus_keychron() {
        let ids: Vec<&str> = KNOWN.iter().map(|d| d.id()).collect();
        assert_eq!(
            ids,
            [
                "atk-serial",
                "kraken-serial",
                "compx",
                "kysona",
                "mchose",
                "mchose-mouse",
                "sinowealth",
                "beken",
                "bitmouse",
                "yjx",
                "cherry",
                "akko",
                "rapoo",
                "gearhub",
                "bytech",
                "bytech-8k",
                "msi-gm41",
                "bloody",
                "darmoshark",
                "zowie",
                "turtle-beach",
                "corsair-nxp",
                "atkHoltek",
                "rog-omni",
                "keychron",
                "tabled",
                "audeze",
                "barracuda-x",
                "logitech-f2",
                "pulse3d",
                "razer",
                "inzone",
                "playstation",
                "nintendo",
                "controllers",
                "elecom",
                "hidpp",
            ]
        );
        assert_eq!(by_id("nope").id(), "generic");
        let reg = DriverRegistry::new();
        assert_eq!(reg.driver_count(), 37);
        assert!(reg.table_entry_count() >= 50);
    }

    #[test]
    fn matches_and_parses_local_compx_vgn_3554_f503_receiver() {
        let dev = test_device(
            0x3554,
            0xF503,
            "VGN Mouse 2.4G Receiver",
            &[(0xFF02, 0x0002), (0xFF04, 0x0002)],
        );
        assert_eq!(detect(&dev).map(|d| d.id()), Some("kysona"));
        let reply = [
            0x08, 0x04, 0, 0, 0, 0, 88, 0, 0x0F, 0xC8, 0, 0, 0, 0, 0, 0, 0,
        ];
        assert_eq!(
            kysona::parse_battery_reply(&reply),
            Some(PollOutcome::Online(
                Reading::new(88, false).with_voltage(4040)
            ))
        );
    }
}
