//! Cross-language normalized snapshot schema shared across Rust, C-FFI, Swift `MenuBarExtra`,
//! and the sandboxed `WidgetKit` desktop widget extension.
//!
//! # Concurrency Model
//! [`SnapshotAccumulator`] maintains disjoint partitions for the `hid-poller` thread and the
//! `idevice-worker` runtime so independent refresh cycles never clobber one another's devices.

use std::collections::BTreeMap;

use hub_core_fork::Parts;
use serde::{Deserialize, Serialize};

/// Current wire-format schema version written to `snapshot.v1.json`.
pub const SNAPSHOT_SCHEMA_VERSION: u32 = 1;

const fn default_true() -> bool {
    true
}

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
    #[serde(rename = "usb_2_4g")]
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
    /// `true` when `capacity_pct` reflects a live or persisted hardware battery reading; `false`
    /// for cold-start light-sleep receiver placeholders awaiting first peripheral wake.
    #[serde(default = "default_true", rename = "hasKnownReading")]
    pub has_known_reading: bool,
    /// Optional read-only name of a running official vendor driver process (such as `lghub_agent`,
    /// `Razer Synapse 3`, `iCUE`, or `SteelSeries GG`) detected when the latest 2.4GHz HID poll
    /// timed out or failed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub conflict_process: Option<String>,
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

/// Partitioned multi-collector aggregator merging 2.4GHz HID and Apple `idevice` snapshots
/// deterministically without cross-worker clobbering.
#[derive(Debug, Clone)]
pub struct SnapshotAccumulator {
    host_name: String,
    generated_at_unix: u64,
    hid_devices: Vec<UnifiedDeviceSnapshot>,
    idevice_devices: Vec<UnifiedDeviceSnapshot>,
}

impl SnapshotAccumulator {
    /// Creates an empty [`SnapshotAccumulator`] initialized with `host_name` and `now_unix`.
    pub fn new(host_name: impl Into<String>, now_unix: u64) -> Self {
        Self {
            host_name: host_name.into(),
            generated_at_unix: now_unix,
            hid_devices: Vec::new(),
            idevice_devices: Vec::new(),
        }
    }

    /// Replaces the 2.4GHz HID device partition and updates the snapshot timestamp.
    pub fn update_hid_devices(&mut self, devices: Vec<UnifiedDeviceSnapshot>, now_unix: u64) {
        self.hid_devices = devices;
        self.generated_at_unix = self.generated_at_unix.max(now_unix);
    }

    /// Replaces the `idevice` (iPhone / iPad / Apple Watch) device partition and updates the timestamp.
    pub fn update_idevice_devices(&mut self, devices: Vec<UnifiedDeviceSnapshot>, now_unix: u64) {
        self.idevice_devices = devices;
        self.generated_at_unix = self.generated_at_unix.max(now_unix);
    }

    /// Advances the snapshot's `generated_at_unix` timestamp without altering device partitions.
    pub fn touch(&mut self, now_unix: u64) {
        self.generated_at_unix = self.generated_at_unix.max(now_unix);
    }

    /// Materializes a deterministically ordered, deduplicated [`UnifiedSnapshot`] across all workers.
    pub fn build_snapshot(&self) -> UnifiedSnapshot {
        let mut by_id: BTreeMap<String, UnifiedDeviceSnapshot> = BTreeMap::new();
        for dev in self
            .hid_devices
            .iter()
            .chain(self.idevice_devices.iter())
        {
            by_id.insert(dev.id.clone(), dev.clone());
        }
        UnifiedSnapshot {
            schema_version: SNAPSHOT_SCHEMA_VERSION,
            generated_at_unix: self.generated_at_unix,
            host_name: self.host_name.clone(),
            devices: by_id.into_values().collect(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_device(id: &str, transport: TransportKind, pct: u8) -> UnifiedDeviceSnapshot {
        UnifiedDeviceSnapshot {
            id: id.to_string(),
            display_name: id.to_string(),
            category: DeviceCategory::Mouse,
            transport,
            source_driver: "test".to_string(),
            capacity_pct: pct,
            voltage_mv: None,
            parts: None,
            charging_state: ChargingState::Discharging,
            charging_confirmed_at_unix: None,
            presence: PresenceState::Online,
            last_updated_unix: 1_000,
            is_stale: false,
            has_known_reading: true,
            conflict_process: None,
        }
    }

    #[test]
    fn legacy_snapshot_without_has_known_reading_defaults_to_true() {
        let legacy_json = r#"{
            "id": "hid:3554:f503",
            "displayName": "Compx VGN Mouse 2.4G Receiver",
            "category": "mouse",
            "transport": "usb_2_4g",
            "sourceDriver": "hub_core::kysona",
            "capacityPct": 84,
            "chargingState": "discharging",
            "presence": "asleep",
            "lastUpdatedUnix": 1700000000,
            "isStale": false
        }"#;
        let decoded: UnifiedDeviceSnapshot = serde_json::from_str(legacy_json).unwrap();
        assert!(decoded.has_known_reading);
        assert_eq!(decoded.capacity_pct, 84);
        assert_eq!(decoded.conflict_process, None);
    }

    #[test]
    fn conflict_process_is_omitted_when_none_and_roundtrips_when_some() {
        let mut dev = sample_device("hid:046d:c547", TransportKind::Usb24g, 72);
        let json_without = serde_json::to_string(&dev).unwrap();
        assert!(!json_without.contains("conflictProcess"));

        dev.conflict_process = Some("lghub_agent".to_string());
        let json_with = serde_json::to_string(&dev).unwrap();
        assert!(json_with.contains("\"conflictProcess\":\"lghub_agent\""));

        let decoded: UnifiedDeviceSnapshot = serde_json::from_str(&json_with).unwrap();
        assert_eq!(decoded.conflict_process.as_deref(), Some("lghub_agent"));
    }

    #[test]
    fn usb_24g_serializes_matching_swift_transport_wire_name() {
        let json = serde_json::to_string(&TransportKind::Usb24g).unwrap();
        assert_eq!(json, "\"usb_2_4g\"");
        let parsed: TransportKind = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed, TransportKind::Usb24g);
    }

    #[test]
    fn accumulator_merges_hid_and_idevice_partitions_independently() {
        let mut acc = SnapshotAccumulator::new("Mac-mini-M4", 1_000);
        acc.update_hid_devices(
            vec![sample_device("hid:3554:f503", TransportKind::Usb24g, 84)],
            1_010,
        );
        acc.update_idevice_devices(
            vec![sample_device(
                "idevice:ios:abc",
                TransportKind::WifiLockdown,
                91,
            )],
            1_020,
        );

        let snap = acc.build_snapshot();
        assert_eq!(snap.generated_at_unix, 1_020);
        assert_eq!(snap.devices.len(), 2);
        assert_eq!(snap.devices[0].id, "hid:3554:f503");
        assert_eq!(snap.devices[1].id, "idevice:ios:abc");

        // Updating HID partition preserves iDevice entries intact.
        acc.update_hid_devices(Vec::new(), 1_030);
        let snap2 = acc.build_snapshot();
        assert_eq!(snap2.devices.len(), 1);
        assert_eq!(snap2.devices[0].id, "idevice:ios:abc");
    }
}
