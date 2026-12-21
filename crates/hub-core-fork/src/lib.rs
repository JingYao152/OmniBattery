#![deny(missing_docs)]
//! Pruned macOS-safe 2.4GHz USB HID battery driver layer (adapted from `battery-hub` `hub-core`,
//! MIT `v3.0.0-beta.2`).
//!
//! # Architectural Invariants
//! 1. **Single-Thread Handle Confinement**: All `HidDevice` handles stay strictly confined to the
//!    dedicated poller thread that owns [`hid::Hid`]. Handles with pending timed-out reads are never
//!    closed across threads.
//! 2. **Zero Input Monitoring TCC Prompts**: On macOS, only Vendor-Defined HID Usage Pages
//!    (`>= 0xFF00`) are enumerated or opened via [`device::is_vendor_usage_page`], guaranteeing zero
//!    macOS Input Monitoring prompts and zero `kIOReturnExclusiveAccess` collisions.
//! 3. **Zero Telemetry & Zero Windows Dependencies**: All Windows-only WinRT/COM/cfgmgr32 layers
//!    and HTTP diagnostic relays have been pruned; macOS control-pipe transfers use [`platform::report`].

pub mod cable;
pub mod device;
pub mod diagnostics;
pub mod drivers;
pub mod hid;
pub mod icons;
pub mod identity;
pub(crate) mod js;
pub mod platform;
pub mod poller;
pub mod unconfirmed;

pub use device::{Channel, LogicalDevice, Profile, Receiver};
pub use drivers::DriverRegistry;
pub use hid::Hid;

use serde::{Deserialize, Serialize};

/// Standard driver result type mapping recoverable HID/protocol errors to descriptive messages.
pub type Res<T> = Result<T, String>;

/// Per-component battery percentages (`0..=100`) for split wireless earbuds and charging cases.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct Parts {
    /// Left earbud battery percentage (`0..=100`), when reported.
    pub left: Option<u8>,
    /// Right earbud battery percentage (`0..=100`), when reported.
    pub right: Option<u8>,
    /// Charging case battery percentage (`0..=100`), when reported.
    #[serde(rename = "case")]
    pub case: Option<u8>,
}

/// Normalized single-device battery reading emitted by a 2.4GHz vendor HID driver.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Reading {
    /// Clamped state-of-charge percentage (`0..=100`).
    pub capacity: u8,
    /// Explicit charging flag (`None` when the hardware protocol omits charging bits).
    pub charging: Option<bool>,
    /// Optional cell voltage in millivolts (`mV`), e.g. `4045` for Li-ion 2.4G mice.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub voltage_mv: Option<u32>,
    /// Optional per-earbud and charging-case breakdown.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parts: Option<Parts>,
}

impl Reading {
    /// Constructs a [`Reading`] with an explicit charging flag and capacity clamped to `0..=100`.
    pub fn new(capacity: u8, charging: bool) -> Self {
        Self {
            capacity: capacity.min(100),
            charging: Some(charging),
            voltage_mv: None,
            parts: None,
        }
    }

    /// Constructs a [`Reading`] for protocols that report percentage without a charging flag.
    pub fn level(capacity: u8) -> Self {
        Self {
            capacity: capacity.min(100),
            charging: None,
            voltage_mv: None,
            parts: None,
        }
    }

    /// Attaches a raw battery pack voltage in millivolts (`mV`) to this reading.
    pub fn with_voltage(mut self, mv: u32) -> Self {
        self.voltage_mv = Some(mv);
        self
    }
}
