//! Cross-language normalized snapshot schema shared across Rust, C-FFI, Swift `MenuBarExtra`,
//! and the sandboxed `WidgetKit` desktop widget extension.

use hub_core_fork::Parts;
use serde::{Deserialize, Serialize};

/// Current wire-format schema version written to `snapshot.v1.json`.
pub const SNAPSHOT_SCHEMA_VERSION: u32 = 1;

/// High-level device category driving SF Symbols 6 glyph selection in the Apple HIG frontend.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DeviceCategory {
    /// Host MacBook internal battery.
    Mac,
    /// External USB HID Uninterruptible Power Supply.
    Ups,
    /// Apple iPhone.
    Phone,
    /// Apple iPad.
    Tablet,
    /// Paired Apple Watch.
    Watch,
    /// True-wireless earbuds with optional Left / Right / Case breakdown (e.g. AirPods).
    Earbuds,
    /// Over-ear wireless headset (Bluetooth or 2.4GHz USB dongle).
    Headset,
    /// Wireless mouse (2.4GHz or Bluetooth).
    Mouse,
    /// Wireless keyboard (2.4GHz or Bluetooth).
    Keyboard,
    /// Wireless trackpad (e.g. Magic Trackpad).
    Trackpad,
    /// Gamepad / wireless controller.
    Controller,
    /// Uncategorized wireless accessory.
    Other,
}

/// Physical or logical transport over which the battery reading was acquired.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TransportKind {
    /// Direct internal SMBus / IOKit power bus.
    Internal,
    /// 2.4GHz proprietary USB HID wireless receiver.
    Usb24g,
    /// Direct USB-C charging / data cable.
    UsbWired,
    /// iOS / iPadOS Wi-Fi Lockdown (`usbmuxd`).
    WifiLockdown,
    /// watchOS `companion_proxy` relayed via paired iPhone.
    WifiCompanion,
    /// Classic Bluetooth BR/EDR / HFP.
    BluetoothClassic,
    /// Bluetooth Low Energy (Continuity `0x004C` or GATT `0x180F`).
    BluetoothLe,
    /// Cross-host reading synced from a LAN / EasyTier companion node.
    RemoteLan,
}

/// Normalized charging state of a tracked battery.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ChargingState {
    /// Actively receiving charge.
    Charging,
    /// Running on battery power.
    Discharging,
    /// Fully charged (`100%`) on external power.
    Full,
    /// Protocol does not report charging direction.
    Unknown,
}

/// Live reachability state of a tracked wireless device.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PresenceState {
    /// Device is awake and responding to live polls.
    Online,
    /// Device entered power-saving light sleep; displaying cached battery reading.
    Asleep,
    /// Device or receiver is disconnected.
    Offline,
}

/// Single normalized battery card record consumed by the SwiftUI frontend and WidgetKit.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UnifiedDeviceSnapshot {
    /// Stable deduplication primary key (e.g. `hid:3554:f503:vgn-mouse`).
    pub id: String,
    /// User-visible device display title.
    pub display_name: String,
    /// Semantic hardware category for icon and sorting priority.
    pub category: DeviceCategory,
    /// Underlying transport badge type.
    pub transport: TransportKind,
    /// Diagnostic identifier of the driver that produced this reading.
    pub source_driver: String,
    /// State-of-charge percentage (`0..=100`).
    pub capacity_pct: u8,
    /// Optional raw cell voltage in millivolts (`mV`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub voltage_mv: Option<u32>,
    /// Optional per-earbud and charging-case percentages.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parts: Option<Parts>,
    /// Current charging direction.
    pub charging_state: ChargingState,
    /// Unix timestamp (seconds) when charging was last confirmed by a live power event or `%` rise.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub charging_confirmed_at_unix: Option<u64>,
    /// Current reachability / light-sleep state.
    pub presence: PresenceState,
    /// Unix timestamp (seconds) of the last successful hardware read.
    pub last_updated_unix: u64,
    /// `true` when the reading exceeded its staleness threshold without refresh.
    pub is_stale: bool,
}

/// Top-level versioned snapshot payload serialized across FFI and written to App Group storage.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UnifiedSnapshot {
    /// Wire schema version (`1`).
    pub schema_version: u32,
    /// Unix timestamp (seconds) when this aggregate snapshot was produced.
    pub generated_at_unix: u64,
    /// Localized name of the originating host machine.
    pub host_name: String,
    /// Ordered collection of normalized device battery records.
    pub devices: Vec<UnifiedDeviceSnapshot>,
}

impl UnifiedSnapshot {
    /// Creates an empty version-1 [`UnifiedSnapshot`] stamped with `host_name` and `now_unix`.
    pub fn empty(host_name: impl Into<String>, now_unix: u64) -> Self {
        Self {
            schema_version: SNAPSHOT_SCHEMA_VERSION,
            generated_at_unix: now_unix,
            host_name: host_name.into(),
            devices: Vec::new(),
        }
    }
}
