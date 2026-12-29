//! Apple iOS / iPadOS (`diagnostics_relay` / `lockdownd`) and Apple Watch (`companion_proxy`)
//! live polling worker and 180-second charging-expiry state machine.
//!
//! # Concurrency & Network Boundaries
//! - Under the `idevice-backend` feature, [`IdeviceWorkerHandle`] owns a dedicated OS thread
//!   running a single-threaded Tokio runtime (`Builder::new_current_thread()`).
//! - Device discovery and pairing-record lookups go strictly through local `/var/run/usbmuxd`
//!   (covering USB and already paired LAN Wi-Fi Sync devices). For USB devices, service tunnels
//!   use `usbmuxd` `Connect`; for LAN `Connection::Network` devices, connections use direct local
//!   TCP (`TcpProvider`, preserving IPv6 link-local `InterfaceIndex` `scope_id` from `usbmuxd`)
//!   with a `UsbmuxdProvider` fallback for non-macOS muxers. No outbound internet connections or
//!   interactive device pairing prompts are ever initiated.
//! - Every per-device connection and query is wrapped in a hard
//!   [`IDEVICE_PER_DEVICE_TIMEOUT_SECS`] (`4` second) timeout so offline or sleeping LAN devices
//!   degrade silently without blocking online devices.

use std::collections::{BTreeMap, BTreeSet};
use std::net::IpAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::bonjour_discovery::{
    BonjourMobileEndpoint, extract_wifi_mac_from_service_name, order_and_dedup_ip_candidates,
};
#[cfg(feature = "idevice-backend")]
use crate::bonjour_discovery::BonjourWatcherHandle;
use crate::idevice_cache::IdeviceCacheStore;
use crate::snapshot::{
    ChargingState, DeviceCategory, PresenceState, TransportKind, UnifiedDeviceSnapshot,
};

/// Maximum age (`180` seconds) of an unconfirmed `companion_proxy` Apple Watch charging flag.
pub const WATCH_CHARGING_EXPIRY_SEC: u64 = 180;

/// Hard per-device async timeout (`4` seconds) for `usbmuxd` Lockdown, `diagnostics_relay`, and
/// `companion_proxy` exchanges.
pub const IDEVICE_PER_DEVICE_TIMEOUT_SECS: u64 = 4;

/// Default background polling cadence (`120` seconds) for the `idevice` worker loop.
pub const IDEVICE_DEFAULT_POLL_INTERVAL_SECS: u64 = 120;

/// Client label sent in Lockdown / `usbmuxd` protocol headers.
pub const IDEVICE_CONNECTION_LABEL: &str = "OmniBattery";

/// Lockdown preference domain controlling LAN Wi-Fi Sync (`EnableWifiConnections`).
pub const WIRELESS_LOCKDOWN_DOMAIN: &str = "com.apple.mobile.wireless_lockdown";

/// Lockdown preference key enabling `usbmuxd` Wi-Fi Sync over the local network.
pub const ENABLE_WIFI_CONNECTIONS_KEY: &str = "EnableWifiConnections";

/// Lower bound (`1000 mV`) for accepting a reported battery pack voltage from `diagnostics_relay`.
pub const MIN_VALID_VOLTAGE_MV: u32 = 1_000;

/// Upper bound (`20000 mV`) for accepting a reported battery pack voltage from `diagnostics_relay`.
pub const MAX_VALID_VOLTAGE_MV: u32 = 20_000;

/// Runtime configuration passed to [`spawn_idevice_worker`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IdeviceWorkerConfig {
    /// Periodic polling interval between background `usbmuxd` sweeps.
    pub poll_interval: Duration,
    /// Per-device hard timeout bounding every Lockdown / `diagnostics_relay` / `companion_proxy` call.
    pub per_device_timeout: Duration,
    /// Optional local JSON path (`idevice-cache.v1.json`) for persisting Apple mobile device
    /// snapshots across restarts and lock-screen Wi-Fi sleep windows.
    pub cache_path: Option<PathBuf>,
    /// When `true` (default), automatically activates Lockdown `EnableWifiConnections` on already
    /// trusted USB-connected iPhones and iPads.
    pub auto_enable_wifi_sync: bool,
}

impl Default for IdeviceWorkerConfig {
    fn default() -> Self {
        Self {
            poll_interval: Duration::from_secs(IDEVICE_DEFAULT_POLL_INTERVAL_SECS),
            per_device_timeout: Duration::from_secs(IDEVICE_PER_DEVICE_TIMEOUT_SECS),
            cache_path: None,
            auto_enable_wifi_sync: true,
        }
    }
}

/// Outcome of checking and optionally activating `com.apple.mobile.wireless_lockdown`
/// `EnableWifiConnections` during a trusted USB Lockdown session.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WifiSyncEnablementOutcome {
    /// Whether `EnableWifiConnections` is confirmed enabled after this check.
    pub wifi_sync_enabled: bool,
    /// Whether an active Lockdown `SetValue(EnableWifiConnections = true)` write was attempted.
    pub wifi_sync_enable_attempted: bool,
}

/// Evaluates the current `EnableWifiConnections` flag for a trusted USB iOS / iPadOS session and
/// invokes `apply_enable` when `auto_enable` is `true` and Wi-Fi Sync is not yet active.
///
/// - When `current_enabled == Some(true)`, returns `(wifi_sync_enabled = true, attempted = false)`
///   without issuing a redundant Lockdown write.
/// - When `auto_enable == false`, leaves the device unmodified and returns
///   `(wifi_sync_enabled = false, attempted = false)`.
/// - When `apply_enable()` succeeds (`Ok(())`), returns `(wifi_sync_enabled = true, attempted = true)`.
/// - When `apply_enable()` fails (for example `PasswordProtected` while the device is locked),
///   silently degrades to `(wifi_sync_enabled = false, attempted = true)` without interrupting
///   USB battery collection.
pub fn resolve_usb_wifi_sync_enablement<E>(
    current_enabled: Option<bool>,
    auto_enable: bool,
    apply_enable: impl FnOnce() -> Result<(), E>,
) -> WifiSyncEnablementOutcome {
    if current_enabled == Some(true) {
        return WifiSyncEnablementOutcome {
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: false,
        };
    }
    if !auto_enable {
        return WifiSyncEnablementOutcome {
            wifi_sync_enabled: false,
            wifi_sync_enable_attempted: false,
        };
    }
    match apply_enable() {
        Ok(()) => WifiSyncEnablementOutcome {
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: true,
        },
        Err(_) => WifiSyncEnablementOutcome {
            wifi_sync_enabled: false,
            wifi_sync_enable_attempted: true,
        },
    }
}

/// Per-device USB / Wi-Fi Sync onboarding diagnostic record surfaced by the `"idevice_status"`
/// JSON action without altering `omnibattery_core.h`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdeviceOnboardingRecord {
    /// Apple device UDID reported by `usbmuxd`.
    pub udid: String,
    /// User-visible device name (e.g. `"iPhone"` or `"iPad Air"`).
    pub display_name: String,
    /// Optional hardware model identifier (e.g. `"iPhone14,3"`, `"iPad13,16"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub product_type: Option<String>,
    /// Optional lowercase LAN Wi-Fi MAC extracted from `_apple-mobdev2._tcp` Bonjour metadata
    /// (used for direct pair-record lookup when `usbmuxd` drops locked Wi-Fi devices).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_mac: Option<String>,
    /// Optional last verified unicast LAN IP address (IPv4 or non-link-local IPv6) used as a
    /// direct Lockdown fallback when a locked device temporarily disappears from mDNS/Bonjour
    /// `_apple-mobdev2._tcp` advertisements while still answering TCP port `62078`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_known_ip: Option<String>,
    /// Semantic hardware category (`phone`, `tablet`, or `watch`).
    pub category: DeviceCategory,
    /// Most recently observed `usbmuxd` transport (`usb_wired` or `wifi_lockdown`).
    pub last_transport: TransportKind,
    /// `true` when `EnableWifiConnections` is confirmed enabled or device was reached over Wi-Fi.
    pub wifi_sync_enabled: bool,
    /// `true` when an automatic `SetValue(EnableWifiConnections = true)` call was attempted.
    #[serde(default)]
    pub wifi_sync_enable_attempted: bool,
    /// Number of active paired Apple Watches discovered via `companion_proxy` on the latest sweep.
    pub paired_watch_count: usize,
    /// Unix epoch timestamp (seconds) when this Apple mobile device was last observed live.
    pub last_seen_unix: u64,
    /// Current presence state synchronized with the sleep-grace cache (`online`, `asleep`, `offline`).
    pub presence: PresenceState,
}

/// Persisted Apple Watch Lockdown proxy port learned from iOS `companion_proxy`
/// `StartListeningForDevices` (`GizmoAttach` -> `CompanionLockdownProxyPort`).
///
/// When a companion iPhone enters lock-screen DarkWake (`PasswordProtected == true`), iOS
/// `StartService("com.apple.companion_proxy")` sockets frequently close immediately with EOF,
/// whereas the persistent forwarded Watch Lockdown TCP port on the iPhone remains reachable and
/// answers `com.apple.mobile.battery` directly using the host's existing Watch pairing record.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WatchProxyEndpoint {
    /// Paired Apple Watch UDID (`GizmoUDIDKey`).
    pub watch_udid: String,
    /// Companion iPhone UDID hosting the forwarded Watch Lockdown TCP port.
    pub host_iphone_udid: String,
    /// Persistent TCP port on the companion iPhone forwarding Watch `lockdownd`.
    pub lockdown_proxy_port: u16,
    /// Optional last known normalized Watch display name.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display_name: Option<String>,
}

/// Serialized JSON response returned by `ob_engine_unknown_scan_step_json` for the
/// `"idevice_status"` and `"set_idevice_wifi_auto_enable"` diagnostic actions.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdeviceStatusResponse {
    /// Status tag (`"ok"`).
    pub status: String,
    /// Current state of the automatic USB -> Wi-Fi Sync activation toggle.
    pub auto_enable_ios_wifi_sync: bool,
    /// Deterministically ordered list of observed Apple mobile device onboarding records.
    #[serde(default)]
    pub devices: Vec<IdeviceOnboardingRecord>,
}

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
        let pct = reported_pct.min(100);
        if !raw_companion_charging {
            self.last_capacity_pct = Some(pct);
            self.charging_confirmed_at_unix = None;
            return (ChargingState::Discharging, None);
        }

        let pct_increased = self.last_capacity_pct.is_some_and(|prev| pct > prev);
        if live_power_event_seen || pct_increased || self.charging_confirmed_at_unix.is_none() {
            self.charging_confirmed_at_unix = Some(now_unix);
        }
        self.last_capacity_pct = Some(pct);

        if let Some(confirmed_at) = self.charging_confirmed_at_unix
            && now_unix.saturating_sub(confirmed_at) <= WATCH_CHARGING_EXPIRY_SEC
        {
            let state = if pct >= 100 {
                ChargingState::Full
            } else {
                ChargingState::Charging
            };
            return (state, Some(confirmed_at));
        }

        (ChargingState::Discharging, self.charging_confirmed_at_unix)
    }
}

/// Validated battery reading parsed from an iOS / iPadOS `diagnostics_relay` or Lockdown response.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct IosBatteryReading {
    /// Strictly validated state-of-charge percentage (`0..=100`).
    pub capacity_pct: u8,
    /// Optional validated battery cell voltage in millivolts (`1000..=20000 mV`).
    pub voltage_mv: Option<u32>,
    /// Resolved charging state.
    pub charging_state: ChargingState,
    /// Diagnostic driver tag (`"idevice::diagnostics_relay"` or `"idevice::lockdown"`).
    pub source_driver: &'static str,
}

/// Raw paired Apple Watch reading fetched from `companion_proxy` prior to [`WatchChargingTracker`]
/// evaluation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawWatchReading {
    /// Paired Apple Watch UDID from `companion_proxy` `PairedDevicesArray`.
    pub udid: String,
    /// User-visible Watch name (defaults to `"Apple Watch"` when omitted).
    pub display_name: String,
    /// Strictly validated state-of-charge percentage (`0..=100`).
    pub capacity_pct: u8,
    /// Raw cached charging flag reported by `companion_proxy`.
    pub raw_companion_charging: bool,
    /// Whether an active live power-change notification corroborated charging on this cycle.
    pub live_power_event_seen: bool,
}

/// Classifies an Apple Lockdown `ProductType` / `DeviceClass` into a semantic [`DeviceCategory`].
pub fn classify_apple_product(
    product_type: Option<&str>,
    device_class: Option<&str>,
) -> DeviceCategory {
    let hint = product_type.or(device_class).unwrap_or("");
    let lower = hint.to_ascii_lowercase();
    if lower.starts_with("ipad") {
        DeviceCategory::Tablet
    } else if lower.starts_with("watch") {
        DeviceCategory::Watch
    } else if lower.starts_with("iphone") || lower.starts_with("ipod") {
        DeviceCategory::Phone
    } else if let Some(cls) = device_class {
        let cls_lower = cls.to_ascii_lowercase();
        if cls_lower.contains("ipad") {
            DeviceCategory::Tablet
        } else if cls_lower.contains("watch") {
            DeviceCategory::Watch
        } else {
            DeviceCategory::Phone
        }
    } else {
        DeviceCategory::Phone
    }
}

/// Parses a `diagnostics_relay` (`AppleSmartBattery` IORegistry or `GasGauge`) JSON dictionary.
///
/// Enforces strict `0..=100%` capacity bounds and `1000..=20000 mV` voltage bounds; returns `None`
/// when a valid percentage is absent rather than fabricating a reading.
pub fn parse_diagnostics_battery_json(value: &Value) -> Option<IosBatteryReading> {
    let dict = unwrap_battery_dict(value)?;
    let capacity_pct = extract_valid_pct(dict, &["CurrentCapacity", "BatteryCurrentCapacity"])?;
    let voltage_mv = extract_valid_voltage_mv(dict, &["Voltage", "AppleRawBatteryVoltage"]);
    let charging_state = resolve_ios_charging_state(dict, capacity_pct);

    Some(IosBatteryReading {
        capacity_pct,
        voltage_mv,
        charging_state,
        source_driver: "idevice::diagnostics_relay",
    })
}

/// Parses a Lockdown `com.apple.mobile.battery` JSON dictionary as a fallback when
/// `diagnostics_relay` is unavailable.
pub fn parse_lockdown_battery_json(value: &Value) -> Option<IosBatteryReading> {
    let dict = unwrap_battery_dict(value)?;
    let capacity_pct = extract_valid_pct(dict, &["BatteryCurrentCapacity", "CurrentCapacity"])?;
    let voltage_mv = extract_valid_voltage_mv(dict, &["Voltage"]);
    let charging_state = resolve_ios_charging_state(dict, capacity_pct);

    Some(IosBatteryReading {
        capacity_pct,
        voltage_mv,
        charging_state,
        source_driver: "idevice::lockdown",
    })
}

/// Strictly parses a battery percentage (`0..=100`) from a JSON scalar returned by `companion_proxy`
/// or `diagnostics_relay`.
pub fn parse_strict_percentage(value: &Value) -> Option<u8> {
    if let Some(u) = value.as_u64() {
        return (u <= 100).then_some(u as u8);
    }
    if let Some(i) = value.as_i64() {
        return (0..=100).contains(&i).then_some(i as u8);
    }
    if let Some(f) = value.as_f64()
        && f.is_finite()
        && (0.0..=100.0).contains(&f)
    {
        return Some(f.round() as u8);
    }
    None
}

/// Parses a boolean flag that Apple plists may encode either as a JSON boolean or `0`/`1` integer.
pub fn parse_plist_bool(value: &Value) -> Option<bool> {
    if let Some(b) = value.as_bool() {
        return Some(b);
    }
    if let Some(i) = value.as_i64() {
        return match i {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        };
    }
    if let Some(u) = value.as_u64() {
        return match u {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        };
    }
    None
}

/// Normalizes Apple device display names by replacing non-breaking spaces (`\u{00A0}`) with
/// regular ASCII spaces and trimming leading and trailing whitespace.
pub fn normalize_apple_display_name(raw: &str) -> String {
    raw.replace('\u{00A0}', " ").trim().to_string()
}

/// Builds a normalized [`UnifiedDeviceSnapshot`] for an iPhone or iPad.
pub fn build_ios_device_snapshot(
    udid: &str,
    display_name: &str,
    category: DeviceCategory,
    transport: TransportKind,
    reading: IosBatteryReading,
    now_unix: u64,
) -> UnifiedDeviceSnapshot {
    let normalized = normalize_apple_display_name(display_name);
    let title = if normalized.is_empty() {
        match category {
            DeviceCategory::Tablet => "iPad".to_string(),
            _ => "iPhone".to_string(),
        }
    } else {
        normalized
    };

    UnifiedDeviceSnapshot {
        id: format!("idevice:ios:{udid}"),
        display_name: title,
        category,
        transport,
        source_driver: reading.source_driver.to_string(),
        capacity_pct: reading.capacity_pct,
        voltage_mv: reading.voltage_mv,
        parts: None,
        charging_state: reading.charging_state,
        charging_confirmed_at_unix: matches!(
            reading.charging_state,
            ChargingState::Charging | ChargingState::Full
        )
        .then_some(now_unix),
        presence: PresenceState::Online,
        last_updated_unix: now_unix,
        is_stale: false,
        has_known_reading: true,
        conflict_process: None,
    }
}

/// Builds a normalized [`UnifiedDeviceSnapshot`] for a paired Apple Watch after running its raw
/// charging flag through [`WatchChargingTracker`].
pub fn build_watch_device_snapshot(
    raw: &RawWatchReading,
    tracker: &mut WatchChargingTracker,
    now_unix: u64,
) -> UnifiedDeviceSnapshot {
    let (charging_state, charging_confirmed_at_unix) = tracker.resolve(
        raw.capacity_pct,
        raw.raw_companion_charging,
        raw.live_power_event_seen,
        now_unix,
    );
    let normalized = normalize_apple_display_name(&raw.display_name);
    let title = if normalized.is_empty() {
        "Apple Watch".to_string()
    } else {
        normalized
    };

    UnifiedDeviceSnapshot {
        id: format!("idevice:watch:{}", raw.udid),
        display_name: title,
        category: DeviceCategory::Watch,
        transport: TransportKind::WifiCompanion,
        source_driver: "idevice::companion_proxy".to_string(),
        capacity_pct: raw.capacity_pct.min(100),
        voltage_mv: None,
        parts: None,
        charging_state,
        charging_confirmed_at_unix,
        presence: PresenceState::Online,
        last_updated_unix: now_unix,
        is_stale: false,
        has_known_reading: true,
        conflict_process: None,
    }
}

/// Parses an iOS `companion_proxy` `StartListeningForDevices` event dictionary for a
/// `GizmoAttach` notification carrying a paired Watch UDID and persistent forwarded
/// `CompanionLockdownProxyPort` (`1..=65535`).
pub fn parse_companion_gizmo_attach_event(value: &Value) -> Option<(String, u16)> {
    let obj = value.as_object()?;
    if obj.get("Command").and_then(Value::as_str) != Some("GizmoAttach") {
        return None;
    }
    let udid = obj
        .get("GizmoUDIDKey")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())?
        .to_string();
    let raw_port = obj.get("CompanionLockdownProxyPort")?;
    let port_u64 = raw_port
        .as_u64()
        .or_else(|| raw_port.as_i64().and_then(|v| u64::try_from(v).ok()))?;
    let port = u16::try_from(port_u64).ok().filter(|&p| p > 0)?;
    Some((udid, port))
}

/// Returns deterministically ordered valid [`WatchProxyEndpoint`] records hosted by
/// `host_iphone_udid`.
pub fn select_watch_proxies_for_iphone(
    host_iphone_udid: &str,
    proxies: &BTreeMap<String, WatchProxyEndpoint>,
) -> Vec<WatchProxyEndpoint> {
    proxies
        .values()
        .filter(|ep| {
            ep.host_iphone_udid == host_iphone_udid
                && ep.lockdown_proxy_port > 0
                && !ep.watch_udid.trim().is_empty()
        })
        .cloned()
        .collect()
}

/// Builds a normalized [`UnifiedDeviceSnapshot`] for a paired Apple Watch queried directly via its
/// watchOS `lockdownd` `com.apple.mobile.battery` domain over the companion iPhone's forwarded
/// `CompanionLockdownProxyPort`.
///
/// Unlike iPhone's cached `companion_proxy` registry flags, watchOS `lockdownd` reports live
/// `BatteryIsCharging` / `ExternalConnected` / `FullyCharged` state directly from the Watch, so
/// active charging readings corroborate `live_power_event_seen = true` in [`WatchChargingTracker`].
pub fn build_watch_lockdown_device_snapshot(
    watch_udid: &str,
    display_name: &str,
    reading: IosBatteryReading,
    tracker: &mut WatchChargingTracker,
    now_unix: u64,
) -> UnifiedDeviceSnapshot {
    let is_live_charging = matches!(
        reading.charging_state,
        ChargingState::Charging | ChargingState::Full
    );
    let (charging_state, charging_confirmed_at_unix) = tracker.resolve(
        reading.capacity_pct,
        is_live_charging,
        is_live_charging,
        now_unix,
    );
    let normalized = normalize_apple_display_name(display_name);
    let title = if normalized.is_empty() {
        "Apple Watch".to_string()
    } else {
        normalized
    };

    UnifiedDeviceSnapshot {
        id: format!("idevice:watch:{watch_udid}"),
        display_name: title,
        category: DeviceCategory::Watch,
        transport: TransportKind::WifiCompanion,
        source_driver: "idevice::companion_lockdown".to_string(),
        capacity_pct: reading.capacity_pct.min(100),
        voltage_mv: reading.voltage_mv,
        parts: None,
        charging_state,
        charging_confirmed_at_unix,
        presence: PresenceState::Online,
        last_updated_unix: now_unix,
        is_stale: false,
        has_known_reading: true,
        conflict_process: None,
    }
}

/// Deduplicates transport entries sharing a UDID, preferring USB (`is_usb == true`) over Wi-Fi.
pub fn deduplicate_by_udid_prefer_usb<T>(
    items: Vec<T>,
    udid_of: impl Fn(&T) -> &str,
    is_usb: impl Fn(&T) -> bool,
) -> Vec<T> {
    let mut selected: BTreeMap<String, T> = BTreeMap::new();
    for item in items {
        let key = udid_of(&item).to_string();
        match selected.get(&key) {
            Some(existing) if is_usb(existing) && !is_usb(&item) => {}
            _ => {
                selected.insert(key, item);
            }
        }
    }
    selected.into_values().collect()
}

/// Returns `true` when `addr` is an IPv6 unicast link-local address (`fe80::/10`), which requires
/// a non-zero BSD interface `scope_id` (`sin6_scope_id`) when connecting via TCP on macOS.
pub fn is_ipv6_link_local(addr: std::net::Ipv6Addr) -> bool {
    (addr.segments()[0] & 0xffc0) == 0xfe80
}

/// Groups discovered `usbmuxd` entries by UDID and orders candidate transports per device.
///
/// - Priority `0` represents USB: whenever a USB entry is present for a UDID, all Wi-Fi network
///   entries for that same UDID are discarded so the wired transport is polled exclusively.
/// - For Wi-Fi-only UDIDs (for example dual-stack IPv4 + IPv6 link-local Bonjour records), all
///   network candidates are retained and sorted ascending by priority (typically IPv4 = `1`,
///   IPv6 global/ULA = `2`, IPv6 link-local = `3`) so fallback endpoints can be tried in order.
pub fn group_usbmuxd_candidates_by_udid<T>(
    items: Vec<T>,
    udid_of: impl Fn(&T) -> &str,
    priority_of: impl Fn(&T) -> u8,
) -> Vec<Vec<T>> {
    let mut grouped: BTreeMap<String, Vec<(u8, T)>> = BTreeMap::new();
    for item in items {
        let prio = priority_of(&item);
        grouped
            .entry(udid_of(&item).to_string())
            .or_default()
            .push((prio, item));
    }

    grouped
        .into_values()
        .map(|mut candidates| {
            candidates.sort_by_key(|(prio, _)| *prio);
            if candidates.first().is_some_and(|(prio, _)| *prio == 0) {
                // USB takes exclusive priority over any Wi-Fi entries for the same UDID.
                candidates.truncate(1);
            }
            candidates.into_iter().map(|(_, item)| item).collect()
        })
        .collect()
}

/// Computes the connection-phase timeout budget for a single `usbmuxd` transport candidate.
///
/// When fallback candidates remain (`remaining_candidates > 1`), splits the remaining per-device
/// timeout across candidates (capped at `1_500ms`) for the initial TCP + Lockdown handshake so an
/// unreachable IPv4/IPv6 endpoint fails fast without halving the post-connect `diagnostics_relay`
/// and `companion_proxy` query budget once a candidate connects.
pub fn resolve_candidate_connect_budget(
    remaining: Duration,
    remaining_candidates: usize,
) -> Duration {
    if remaining_candidates <= 1 {
        return remaining;
    }
    let divisor = u32::try_from(remaining_candidates)
        .unwrap_or(u32::MAX)
        .max(1);
    (remaining / divisor).min(Duration::from_millis(1_500))
}

/// Parsed LAN metadata extracted from a raw macOS `usbmuxd` XML plist `ListDevices` response.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct UsbmuxdListMetadata {
    /// Positive BSD `InterfaceIndex` values keyed by `DeviceID` (required as IPv6 `scope_id`).
    pub scopes: BTreeMap<u32, u32>,
    /// Lowercase LAN Wi-Fi MAC addresses keyed by `DeviceID`, parsed from `EscapedFullServiceName`.
    pub wifi_macs_by_device_id: BTreeMap<u32, String>,
    /// Lowercase LAN Wi-Fi MAC addresses keyed by device UDID (`SerialNumber`).
    pub wifi_macs_by_udid: BTreeMap<String, String>,
}

/// Extracts `InterfaceIndex` scopes and LAN Wi-Fi MAC mappings from a raw macOS `usbmuxd` XML
/// plist `ListDevices` response.
///
/// Tolerates arbitrary XML whitespace, key ordering, nested `<dict>` structures, and malformed
/// payloads.
pub fn parse_usbmuxd_list_devices_metadata(xml: &str) -> UsbmuxdListMetadata {
    let mut meta = UsbmuxdListMetadata::default();
    let bytes = xml.as_bytes();
    let mut pos = 0usize;

    let mut pending_key: Option<&str> = None;
    let mut awaiting_device_list_array = false;
    let mut in_device_list_array = false;
    let mut array_depth = 0usize;
    let mut dict_depth = 0usize;

    let mut cur_device_id: Option<u32> = None;
    let mut cur_interface_index: Option<u32> = None;
    let mut cur_udid: Option<String> = None;
    let mut cur_wifi_mac: Option<String> = None;

    while pos < bytes.len() {
        let Some(rel_open) = xml[pos..].find('<') else {
            break;
        };
        let open = pos + rel_open;
        let Some(rel_close) = xml[open + 1..].find('>') else {
            break;
        };
        let close = open + 1 + rel_close;
        let tag = xml[open + 1..close].trim();
        pos = close + 1;

        if tag.starts_with('?') || tag.starts_with('!') {
            continue;
        }

        if tag == "key" {
            if let Some(rel_end) = xml[pos..].find("</key>") {
                let key_text = xml[pos..pos + rel_end].trim();
                pending_key = Some(key_text);
                awaiting_device_list_array = !in_device_list_array && key_text == "DeviceList";
                pos += rel_end + "</key>".len();
            }
            continue;
        }

        if tag == "array" {
            if awaiting_device_list_array {
                awaiting_device_list_array = false;
                in_device_list_array = true;
                array_depth = 1;
                dict_depth = 0;
            } else if in_device_list_array {
                array_depth += 1;
            }
            pending_key = None;
            continue;
        }

        if tag == "array/" {
            awaiting_device_list_array = false;
            pending_key = None;
            continue;
        }

        if tag == "/array" {
            if in_device_list_array {
                array_depth = array_depth.saturating_sub(1);
                if array_depth == 0 {
                    in_device_list_array = false;
                    dict_depth = 0;
                }
            }
            pending_key = None;
            continue;
        }

        if !in_device_list_array {
            awaiting_device_list_array = false;
            pending_key = None;
            continue;
        }

        if tag == "dict" {
            dict_depth += 1;
            if array_depth == 1 && dict_depth == 1 {
                cur_device_id = None;
                cur_interface_index = None;
                cur_udid = None;
                cur_wifi_mac = None;
            }
            pending_key = None;
            continue;
        }

        if tag == "/dict" {
            if array_depth == 1 && dict_depth == 1 {
                if let (Some(dev_id), Some(if_idx)) = (cur_device_id, cur_interface_index)
                    && if_idx > 0
                {
                    meta.scopes.insert(dev_id, if_idx);
                }
                if let Some(mac) = cur_wifi_mac.take() {
                    if let Some(dev_id) = cur_device_id {
                        meta.wifi_macs_by_device_id.insert(dev_id, mac.clone());
                    }
                    if let Some(udid) = cur_udid.take() {
                        meta.wifi_macs_by_udid.insert(udid, mac);
                    }
                }
                cur_device_id = None;
                cur_interface_index = None;
                cur_udid = None;
            }
            dict_depth = dict_depth.saturating_sub(1);
            pending_key = None;
            continue;
        }

        if tag == "integer" {
            if let Some(rel_end) = xml[pos..].find("</integer>") {
                let raw_num = xml[pos..pos + rel_end].trim();
                if array_depth == 1 && (dict_depth == 1 || dict_depth == 2) {
                    if let Ok(val) = raw_num.parse::<u32>() {
                        match pending_key {
                            Some("DeviceID") if cur_device_id.is_none() || dict_depth == 1 => {
                                cur_device_id = Some(val);
                            }
                            Some("InterfaceIndex") => {
                                cur_interface_index = Some(val);
                            }
                            _ => {}
                        }
                    }
                }
                pos += rel_end + "</integer>".len();
            }
            pending_key = None;
            continue;
        }

        if tag == "string" {
            if let Some(rel_end) = xml[pos..].find("</string>") {
                let raw_str = xml[pos..pos + rel_end].trim();
                if array_depth == 1 && (dict_depth == 1 || dict_depth == 2) {
                    match pending_key {
                        Some("SerialNumber") if !raw_str.is_empty() => {
                            cur_udid = Some(raw_str.to_string());
                        }
                        Some("EscapedFullServiceName") => {
                            if let Some(mac) = extract_wifi_mac_from_service_name(raw_str) {
                                cur_wifi_mac = Some(mac);
                            }
                        }
                        _ => {}
                    }
                }
                pos += rel_end + "</string>".len();
            }
            pending_key = None;
            continue;
        }

        if !tag.starts_with('/') {
            pending_key = None;
        }
    }

    meta
}

/// Extracts a `DeviceID -> InterfaceIndex` map from a raw macOS `usbmuxd` XML plist `ListDevices`
/// response so IPv6 link-local (`fe80::/10`) Wi-Fi devices receive a valid BSD `scope_id`.
///
/// Tolerates arbitrary XML whitespace, key ordering, nested `<dict>` structures, and malformed
/// payloads (returning only complete positive `(device_id, interface_index)` pairs).
pub fn parse_usbmuxd_list_devices_scopes(xml: &str) -> BTreeMap<u32, u32> {
    parse_usbmuxd_list_devices_metadata(xml).scopes
}

/// Ranks candidate paired Apple device UDIDs for an unauthenticated Bonjour `_apple-mobdev2._tcp`
/// endpoint using deterministic tiers:
/// 1. Exact case-insensitive `wifi_mac` match against `known_records`.
/// 2. Exact match on both normalized `display_name` and `product_type`.
/// 3. Exact match on `product_type`.
/// 4. Exact match on normalized `display_name`.
/// 5. Remaining known records sharing the semantic [`DeviceCategory`] inferred from
///    `pre_session_product_type`.
///
/// Excludes any UDID already present in `already_polled_udids` and preserves deterministic order.
pub fn resolve_candidate_udids_for_bonjour(
    wifi_mac: Option<&str>,
    pre_session_name: Option<&str>,
    pre_session_product_type: Option<&str>,
    known_records: &[IdeviceOnboardingRecord],
    already_polled_udids: &BTreeSet<String>,
) -> Vec<String> {
    let mut ranked: Vec<String> = Vec::new();
    let mut seen: BTreeSet<String> = BTreeSet::new();

    let mut push_unique = |udid: &str| {
        if !udid.trim().is_empty()
            && !already_polled_udids.contains(udid)
            && seen.insert(udid.to_string())
        {
            ranked.push(udid.to_string());
        }
    };

    let target_mac = wifi_mac
        .map(|m| m.trim().to_ascii_lowercase())
        .filter(|m| !m.is_empty());
    let target_name = pre_session_name
        .map(normalize_apple_display_name)
        .filter(|n| !n.is_empty());
    let target_product = pre_session_product_type
        .map(str::trim)
        .filter(|p| !p.is_empty());

    // Tier 1: Exact LAN Wi-Fi MAC match.
    if let Some(ref mac) = target_mac {
        for rec in known_records {
            if rec
                .wifi_mac
                .as_deref()
                .is_some_and(|m| m.eq_ignore_ascii_case(mac))
            {
                push_unique(&rec.udid);
            }
        }
    }

    // Tier 2: Exact match on both normalized display name and product type.
    if let (Some(name), Some(pt)) = (target_name.as_deref(), target_product) {
        for rec in known_records {
            if normalize_apple_display_name(&rec.display_name) == name
                && rec.product_type.as_deref() == Some(pt)
            {
                push_unique(&rec.udid);
            }
        }
    }

    // Tier 3: Exact match on hardware product type.
    if let Some(pt) = target_product {
        for rec in known_records {
            if rec.product_type.as_deref() == Some(pt) {
                push_unique(&rec.udid);
            }
        }
    }

    // Tier 4: Exact match on normalized display name.
    if let Some(name) = target_name.as_deref() {
        for rec in known_records {
            if normalize_apple_display_name(&rec.display_name) == name {
                push_unique(&rec.udid);
            }
        }
    }

    // Tier 5: Remaining paired devices in the same semantic hardware category.
    if let Some(pt) = target_product {
        let inferred_category = classify_apple_product(Some(pt), None);
        for rec in known_records {
            if rec.category == inferred_category {
                push_unique(&rec.udid);
            }
        }
    }

    ranked
}

/// Unicast cached-IP fallback target for a known Wi-Fi Sync device that is temporarily absent
/// from both `usbmuxd` and Bonjour `_apple-mobdev2._tcp` advertisements.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CachedIpFallbackTarget {
    /// Apple device UDID whose host pairing record will authenticate the direct Lockdown session.
    pub udid: String,
    /// Last verified unicast LAN IP address (IPv4 or non-link-local IPv6).
    pub ip: IpAddr,
    /// Optional lowercase LAN Wi-Fi MAC preserved from onboarding metadata.
    pub wifi_mac: Option<String>,
}

/// Per-device exponential backoff state for [`CachedIpFallbackTarget`] probes so truly off-LAN
/// or deep-radio-off devices do not repeatedly block polling sweeps.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct CachedIpBackoffState {
    /// Number of consecutive failed cached-IP probes since the last live reading.
    pub consecutive_failures: u32,
    /// Earliest Unix timestamp (seconds) at which the next cached-IP probe is allowed.
    pub next_retry_unix: u64,
}

/// Returns `true` when `ip` is a routable unicast LAN address safe to persist and probe across
/// sweeps without an interface-specific BSD `scope_id`.
pub fn is_cacheable_lan_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            !v4.is_loopback()
                && !v4.is_unspecified()
                && !v4.is_broadcast()
                && !v4.is_multicast()
                && !v4.is_link_local()
        }
        IpAddr::V6(v6) => {
            !v6.is_loopback()
                && !v6.is_unspecified()
                && !v6.is_multicast()
                && !is_ipv6_link_local(v6)
        }
    }
}

/// Computes the cooldown duration (in seconds) after `consecutive_failures` cached-IP misses:
/// 1st miss -> `0s` (retry on next sweep to mask transient DTIM/mDNS drops), 2nd -> `120s`,
/// 3rd -> `300s`, 4th+ -> `600s`.
pub fn cached_ip_backoff_cooldown_secs(consecutive_failures: u32) -> u64 {
    match consecutive_failures {
        0 | 1 => 0,
        2 => 120,
        3 => 300,
        _ => 600,
    }
}

/// Records a failed cached-IP probe for `udid` at `now_unix`, advancing its cooldown schedule.
pub fn record_cached_ip_failure(
    backoff: &mut BTreeMap<String, CachedIpBackoffState>,
    udid: String,
    now_unix: u64,
) {
    let entry = backoff.entry(udid).or_default();
    entry.consecutive_failures = entry.consecutive_failures.saturating_add(1);
    let cooldown = cached_ip_backoff_cooldown_secs(entry.consecutive_failures);
    entry.next_retry_unix = now_unix.saturating_add(cooldown);
}

/// Selects known Wi-Fi Sync devices eligible for direct unicast Lockdown probing on their last
/// verified LAN IP when temporarily absent from both `usbmuxd` and Bonjour discovery.
pub fn select_cached_ip_fallback_targets(
    known_onboarding: &BTreeMap<String, IdeviceOnboardingRecord>,
    covered_udids: &BTreeSet<String>,
    covered_ips: &BTreeSet<IpAddr>,
    backoff: &BTreeMap<String, CachedIpBackoffState>,
    now_unix: u64,
) -> Vec<CachedIpFallbackTarget> {
    let mut targets = Vec::new();
    for (udid, rec) in known_onboarding {
        if udid.trim().is_empty() || covered_udids.contains(udid) || !rec.wifi_sync_enabled {
            continue;
        }
        if rec.last_seen_unix > 0
            && now_unix.saturating_sub(rec.last_seen_unix)
                > crate::idevice_cache::IDEVICE_STALE_EXPIRY_SECS
        {
            continue;
        }
        let Some(ip) = rec
            .last_known_ip
            .as_deref()
            .and_then(|raw| raw.trim().parse::<IpAddr>().ok())
            .filter(|&ip| is_cacheable_lan_ip(ip))
        else {
            continue;
        };
        if covered_ips.contains(&ip) {
            continue;
        }
        if let Some(state) = backoff.get(udid)
            && now_unix < state.next_retry_unix
        {
            continue;
        }
        targets.push(CachedIpFallbackTarget {
            udid: udid.clone(),
            ip,
            wifi_mac: rec.wifi_mac.clone(),
        });
    }
    targets
}

/// Filters Bonjour `_apple-mobdev2._tcp` endpoints down to devices not already represented in the
/// current `usbmuxd` `ListDevices` snapshot (for example locked iPads rejected by `usbmuxd`'s
/// `heartbeat` preflight with `kAMDPasswordProtectedError`), merging duplicate multi-interface
/// advertisements for the same device.
pub fn filter_unpolled_bonjour_endpoints(
    endpoints: Vec<BonjourMobileEndpoint>,
    usbmuxd_ips: &BTreeSet<IpAddr>,
    usbmuxd_wifi_macs: &BTreeSet<String>,
    usbmuxd_udids: &BTreeSet<String>,
    known_onboarding: &BTreeMap<String, IdeviceOnboardingRecord>,
) -> Vec<BonjourMobileEndpoint> {
    let mut covered_macs: BTreeSet<String> = usbmuxd_wifi_macs
        .iter()
        .map(|m| m.to_ascii_lowercase())
        .collect();
    for udid in usbmuxd_udids {
        if let Some(mac) = known_onboarding
            .get(udid)
            .and_then(|rec| rec.wifi_mac.as_deref())
        {
            covered_macs.insert(mac.to_ascii_lowercase());
        }
    }

    let mut merged: BTreeMap<(String, u32), BonjourMobileEndpoint> = BTreeMap::new();
    for ep in endpoints {
        let clean_addrs = order_and_dedup_ip_candidates(ep.addresses);
        if clean_addrs.is_empty() {
            continue;
        }
        let mac_norm = ep.wifi_mac.as_deref().map(str::to_ascii_lowercase);
        if mac_norm
            .as_deref()
            .is_some_and(|m| covered_macs.contains(m))
        {
            continue;
        }
        if clean_addrs.iter().any(|ip| usbmuxd_ips.contains(ip)) {
            continue;
        }

        let base_key = mac_norm
            .clone()
            .unwrap_or_else(|| ep.service_name.to_ascii_lowercase());
        // Merge duplicate advertisements on the same interface (or when one entry has `if_idx == 0`),
        // while keeping distinct positive interfaces separate so IPv6 link-local addresses never
        // inherit the wrong BSD `scope_id`.
        let merge_target_key = if ep.interface_index == 0 {
            merged
                .keys()
                .find(|(k, _)| k == &base_key)
                .cloned()
                .unwrap_or_else(|| (base_key.clone(), 0))
        } else if merged.contains_key(&(base_key.clone(), ep.interface_index)) {
            (base_key.clone(), ep.interface_index)
        } else if let Some(zero_entry) = merged.remove(&(base_key.clone(), 0)) {
            let promoted_key = (base_key.clone(), ep.interface_index);
            merged.insert(promoted_key.clone(), zero_entry);
            promoted_key
        } else {
            (base_key.clone(), ep.interface_index)
        };

        match merged.get_mut(&merge_target_key) {
            Some(existing) => {
                let mut combined = existing.addresses.clone();
                combined.extend(clean_addrs);
                existing.addresses = order_and_dedup_ip_candidates(combined);
                if existing.interface_index == 0 && ep.interface_index > 0 {
                    existing.interface_index = ep.interface_index;
                }
            }
            None => {
                merged.insert(
                    merge_target_key,
                    BonjourMobileEndpoint {
                        service_name: ep.service_name,
                        wifi_mac: mac_norm,
                        interface_index: ep.interface_index,
                        addresses: clean_addrs,
                    },
                );
            }
        }
    }

    merged.into_values().collect()
}

/// Returns `true` when a raw `usbmuxd` `Listen` XML plist message represents a `MessageType`
/// `"Attached"` device arrival event (USB plug-in or Wi-Fi Bonjour wake-up).
pub fn is_usbmuxd_attached_event_xml(xml: &str) -> bool {
    let mut pos = 0usize;
    let bytes = xml.as_bytes();
    let mut expecting_message_type = false;

    while pos < bytes.len() {
        let Some(rel_open) = xml[pos..].find('<') else {
            break;
        };
        let open = pos + rel_open;
        let Some(rel_close) = xml[open + 1..].find('>') else {
            break;
        };
        let close = open + 1 + rel_close;
        let tag = xml[open + 1..close].trim();
        pos = close + 1;

        if tag.starts_with('?') || tag.starts_with('!') {
            continue;
        }

        if tag == "key" {
            if let Some(rel_end) = xml[pos..].find("</key>") {
                let key_text = xml[pos..pos + rel_end].trim();
                expecting_message_type = key_text == "MessageType";
                pos += rel_end + "</key>".len();
            }
            continue;
        }

        if tag == "string" {
            if let Some(rel_end) = xml[pos..].find("</string>") {
                let val_text = xml[pos..pos + rel_end].trim();
                if expecting_message_type {
                    return val_text == "Attached";
                }
                pos += rel_end + "</string>".len();
            }
            expecting_message_type = false;
            continue;
        }

        if !tag.starts_with('/') {
            expecting_message_type = false;
        }
    }

    false
}

fn unwrap_battery_dict(value: &Value) -> Option<&serde_json::Map<String, Value>> {
    let obj = value.as_object()?;
    // Prefer the top-level dictionary whenever it already exposes capacity keys: iOS
    // `AppleSmartBattery` IORegistry dictionaries contain top-level `CurrentCapacity`,
    // `IsCharging`, `ExternalConnected`, `FullyCharged`, and `Voltage`, alongside a nested
    // `BatteryData` sub-dictionary that also has `CurrentCapacity` without `IsCharging`/`Voltage`.
    if obj.contains_key("CurrentCapacity") || obj.contains_key("BatteryCurrentCapacity") {
        return Some(obj);
    }
    for nested_key in ["GasGauge", "AppleSmartBattery", "IORegistry", "BatteryData"] {
        if let Some(nested) = obj.get(nested_key).and_then(Value::as_object)
            && (nested.contains_key("CurrentCapacity")
                || nested.contains_key("BatteryCurrentCapacity"))
        {
            return Some(nested);
        }
    }
    Some(obj)
}

fn extract_valid_pct(dict: &serde_json::Map<String, Value>, keys: &[&str]) -> Option<u8> {
    for key in keys {
        if let Some(val) = dict.get(*key) {
            return parse_strict_percentage(val);
        }
    }
    None
}

fn extract_valid_voltage_mv(dict: &serde_json::Map<String, Value>, keys: &[&str]) -> Option<u32> {
    for key in keys {
        if let Some(val) = dict.get(*key) {
            let mv = val
                .as_u64()
                .and_then(|v| u32::try_from(v).ok())
                .or_else(|| val.as_i64().and_then(|v| u32::try_from(v).ok()));
            if let Some(mv) = mv
                && (MIN_VALID_VOLTAGE_MV..=MAX_VALID_VOLTAGE_MV).contains(&mv)
            {
                return Some(mv);
            }
        }
    }
    None
}

fn resolve_ios_charging_state(
    dict: &serde_json::Map<String, Value>,
    capacity_pct: u8,
) -> ChargingState {
    let fully_charged = dict.get("FullyCharged").and_then(parse_plist_bool);
    let is_charging = dict
        .get("IsCharging")
        .or_else(|| dict.get("BatteryIsCharging"))
        .and_then(parse_plist_bool);
    let external_connected = dict.get("ExternalConnected").and_then(parse_plist_bool);

    // On iOS / iPadOS / watchOS (`AppleSmartBattery` IORegistry and `com.apple.mobile.battery`),
    // `FullyCharged` is a gas-gauge cell latch that remains `true` after unplugging while the
    // battery is still at 100%. Because `ChargingState::Full` represents an active external-power
    // state across OmniBattery (bolt badge, charge-complete alerts, discharge history reset),
    // only report `Full` when external power is confirmed (`ExternalConnected == true` or
    // `IsCharging == true`).
    let on_external_power = external_connected == Some(true) || is_charging == Some(true);

    if on_external_power && (fully_charged == Some(true) || capacity_pct >= 100) {
        ChargingState::Full
    } else if is_charging == Some(true) {
        ChargingState::Charging
    } else if is_charging == Some(false) || external_connected == Some(false) {
        ChargingState::Discharging
    } else {
        ChargingState::Unknown
    }
}

/// Callback invoked whenever the background `idevice` worker produces a refreshed device slice.
pub type IdeviceSnapshotCallback = Arc<dyn Fn(Vec<UnifiedDeviceSnapshot>) + Send + Sync>;

/// Handle to the background single-threaded Tokio `idevice` polling worker.
///
/// Calling [`IdeviceWorkerHandle::shutdown`] (or dropping the handle) signals immediate cancellation
/// of any in-flight `usbmuxd` Future and joins the dedicated worker thread cleanly.
#[cfg(feature = "idevice-backend")]
pub struct IdeviceWorkerHandle {
    wake_notify: Arc<tokio::sync::Notify>,
    poll_interval_secs: Arc<AtomicU64>,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
    shutdown_tx: tokio::sync::watch::Sender<bool>,
    join_handle: Option<std::thread::JoinHandle<()>>,
}

#[cfg(feature = "idevice-backend")]
impl IdeviceWorkerHandle {
    /// Signals the background `idevice` worker to run an immediate `usbmuxd` refresh sweep.
    pub fn trigger_refresh(&self) {
        self.wake_notify.notify_one();
    }

    /// Dynamically updates the periodic `usbmuxd` polling interval (clamped to `15..=3600` seconds)
    /// and immediately wakes the worker once so the new cadence takes effect right away.
    pub fn set_poll_interval(&self, interval: Duration) {
        let clamped = interval.as_secs().clamp(15, 3600);
        self.poll_interval_secs.store(clamped, Ordering::Relaxed);
        self.wake_notify.notify_one();
    }

    /// Returns the currently active `usbmuxd` polling interval.
    pub fn poll_interval(&self) -> Duration {
        Duration::from_secs(self.poll_interval_secs.load(Ordering::Relaxed))
    }

    /// Atomically updates the USB -> Wi-Fi Sync auto-enable toggle and immediately wakes the
    /// worker so any connected USB iOS/iPadOS device reflects the new policy right away.
    pub fn set_auto_enable_wifi_sync(&self, enabled: bool) {
        self.auto_enable_wifi_sync.store(enabled, Ordering::Release);
        self.wake_notify.notify_one();
    }

    /// Returns the current value of the USB -> Wi-Fi Sync auto-enable toggle.
    pub fn auto_enable_wifi_sync(&self) -> bool {
        self.auto_enable_wifi_sync.load(Ordering::Acquire)
    }

    /// Returns a deterministically ordered snapshot of observed Apple mobile device onboarding
    /// records.
    pub fn onboarding_records(&self) -> Vec<IdeviceOnboardingRecord> {
        self.onboarding_records
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .cloned()
            .collect()
    }

    /// Gracefully cancels any in-flight async `usbmuxd` operations and joins the worker thread.
    pub fn shutdown(&mut self) {
        let _ = self.shutdown_tx.send(true);
        self.wake_notify.notify_waiters();
        if let Some(handle) = self.join_handle.take() {
            let _ = handle.join();
        }
    }
}

#[cfg(feature = "idevice-backend")]
impl Drop for IdeviceWorkerHandle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

/// Spawns the dedicated single-threaded Tokio `idevice` polling worker when the `idevice-backend`
/// Cargo feature is enabled.
///
/// # Errors
/// Returns an [`std::io::Error`] if the OS refuses to spawn the background worker thread.
#[cfg(feature = "idevice-backend")]
pub fn spawn_idevice_worker(
    config: IdeviceWorkerConfig,
    on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    let cache_store = IdeviceCacheStore::load(config.cache_path.clone());
    let auto_enable_wifi_sync = Arc::new(AtomicBool::new(config.auto_enable_wifi_sync));
    let onboarding_records = Arc::new(Mutex::new(cache_store.onboarding_entries().clone()));
    spawn_idevice_worker_with_shared(
        config,
        cache_store,
        auto_enable_wifi_sync,
        onboarding_records,
        on_snapshot,
    )
}

/// Spawns the dedicated single-threaded Tokio `idevice` polling worker using a preloaded
/// [`IdeviceCacheStore`] and shared atomic Wi-Fi Sync toggle / onboarding diagnostic map.
///
/// # Errors
/// Returns an [`std::io::Error`] if the OS refuses to spawn the background worker thread.
#[cfg(feature = "idevice-backend")]
pub fn spawn_idevice_worker_with_shared(
    config: IdeviceWorkerConfig,
    mut cache_store: IdeviceCacheStore,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
    on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    let wake_notify = Arc::new(tokio::sync::Notify::new());
    let poll_interval_secs = Arc::new(AtomicU64::new(
        config.poll_interval.as_secs().clamp(15, 3600),
    ));
    let (shutdown_tx, mut shutdown_rx) = tokio::sync::watch::channel(false);
    let wake_for_thread = Arc::clone(&wake_notify);
    let interval_for_thread = Arc::clone(&poll_interval_secs);
    let auto_enable_for_thread = Arc::clone(&auto_enable_wifi_sync);
    let onboarding_for_thread = Arc::clone(&onboarding_records);

    let join_handle = std::thread::Builder::new()
        .name("idevice-worker".to_string())
        .spawn(move || {
            let Ok(runtime) = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
            else {
                return;
            };

            runtime.block_on(async move {
                let mut watch_trackers: BTreeMap<String, WatchChargingTracker> = BTreeMap::new();
                let mut stale_watch_proxy_udids: BTreeSet<String> = BTreeSet::new();
                let mut cached_ip_backoff: BTreeMap<String, CachedIpBackoffState> = BTreeMap::new();
                let watch_names: Arc<Mutex<BTreeMap<String, String>>> = Arc::new(Mutex::new(
                    cache_store
                        .entries()
                        .iter()
                        .filter_map(|(id, snap)| {
                            let udid = id.strip_prefix("idevice:watch:")?;
                            let normalized = normalize_apple_display_name(&snap.display_name);
                            (!udid.is_empty() && !normalized.is_empty() && normalized != "Apple Watch")
                                .then(|| (udid.to_string(), normalized))
                        })
                        .collect(),
                ));
                let listen_handle = tokio::spawn(watch_usbmuxd_attachments(
                    Arc::clone(&wake_for_thread),
                    shutdown_rx.clone(),
                ));
                let mut bonjour_watcher = BonjourWatcherHandle::spawn(Arc::clone(&wake_for_thread));

                loop {
                    if *shutdown_rx.borrow() {
                        break;
                    }

                    let auto_enable = auto_enable_for_thread.load(Ordering::Acquire);
                    let bonjour_endpoints = bonjour_watcher
                        .as_ref()
                        .map(BonjourWatcherHandle::snapshot_endpoints)
                        .unwrap_or_default();
                    let known_onboarding = cache_store.onboarding_entries().clone();
                    let known_watch_proxies = cache_store.watch_proxy_entries().clone();
                    let stale_proxies_snapshot = stale_watch_proxy_udids.clone();
                    let sweep_now = unix_now();
                    let polled_opt = tokio::select! {
                        biased;
                        _ = wait_for_shutdown(&mut shutdown_rx) => None,
                        polled = poll_usbmuxd_once(
                            config.per_device_timeout,
                            auto_enable,
                            &mut watch_trackers,
                            Arc::clone(&watch_names),
                            bonjour_endpoints,
                            known_onboarding,
                            known_watch_proxies,
                            stale_proxies_snapshot,
                            &cached_ip_backoff,
                            sweep_now,
                        ) => Some(polled),
                    };

                    match polled_opt {
                        Some((
                            live_devices,
                            live_onboarding,
                            learned_watch_proxies,
                            newly_stale_proxies,
                            attempted_cached_ip_udids,
                        )) => {
                            let now = unix_now();
                            let polled_udids: BTreeSet<String> = live_onboarding
                                .iter()
                                .map(|rec| rec.udid.clone())
                                .collect();
                            for udid in &polled_udids {
                                cached_ip_backoff.remove(udid);
                            }
                            for udid in attempted_cached_ip_udids {
                                if !polled_udids.contains(&udid) {
                                    record_cached_ip_failure(&mut cached_ip_backoff, udid, now);
                                }
                            }
                            for udid in newly_stale_proxies {
                                stale_watch_proxy_udids.insert(udid);
                            }
                            for ep in &learned_watch_proxies {
                                stale_watch_proxy_udids.remove(&ep.watch_udid);
                            }
                            cache_store.merge_watch_proxy_endpoints(learned_watch_proxies);
                            cache_store.merge_onboarding_records(live_onboarding);
                            let resolved =
                                cache_store.resolve_cached_idevice_snapshots(live_devices, now);
                            cached_ip_backoff
                                .retain(|udid, _| cache_store.onboarding_entries().contains_key(udid));
                            if let Ok(mut guard) = onboarding_for_thread.lock() {
                                *guard = cache_store.onboarding_entries().clone();
                            }
                            on_snapshot(resolved);
                        }
                        None => break,
                    }

                    let sleep_duration = Duration::from_secs(
                        interval_for_thread.load(Ordering::Relaxed).clamp(15, 3600),
                    );
                    tokio::select! {
                        biased;
                        _ = wait_for_shutdown(&mut shutdown_rx) => break,
                        _ = wake_for_thread.notified() => {}
                        _ = tokio::time::sleep(sleep_duration) => {}
                    }
                }

                listen_handle.abort();
                if let Some(ref mut watcher) = bonjour_watcher {
                    watcher.shutdown();
                }
            });
        })?;

    Ok(IdeviceWorkerHandle {
        wake_notify,
        poll_interval_secs,
        auto_enable_wifi_sync,
        onboarding_records,
        shutdown_tx,
        join_handle: Some(join_handle),
    })
}

/// Lightweight no-op handle compiled when the `idevice-backend` Cargo feature is disabled.
#[cfg(not(feature = "idevice-backend"))]
pub struct IdeviceWorkerHandle {
    poll_interval_secs: AtomicU64,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
}

#[cfg(not(feature = "idevice-backend"))]
impl IdeviceWorkerHandle {
    /// No-op refresh trigger when compiled without `idevice-backend`.
    pub fn trigger_refresh(&self) {}

    /// Records the updated polling interval when compiled without `idevice-backend`.
    pub fn set_poll_interval(&self, interval: Duration) {
        self.poll_interval_secs
            .store(interval.as_secs().clamp(15, 3600), Ordering::Relaxed);
    }

    /// Returns the currently recorded polling interval when compiled without `idevice-backend`.
    pub fn poll_interval(&self) -> Duration {
        Duration::from_secs(self.poll_interval_secs.load(Ordering::Relaxed))
    }

    /// Updates the USB -> Wi-Fi Sync auto-enable toggle when compiled without `idevice-backend`.
    pub fn set_auto_enable_wifi_sync(&self, enabled: bool) {
        self.auto_enable_wifi_sync.store(enabled, Ordering::Release);
    }

    /// Returns the recorded USB -> Wi-Fi Sync auto-enable toggle when compiled without
    /// `idevice-backend`.
    pub fn auto_enable_wifi_sync(&self) -> bool {
        self.auto_enable_wifi_sync.load(Ordering::Acquire)
    }

    /// Returns observed onboarding records when compiled without `idevice-backend`.
    pub fn onboarding_records(&self) -> Vec<IdeviceOnboardingRecord> {
        self.onboarding_records
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .cloned()
            .collect()
    }

    /// No-op shutdown when compiled without `idevice-backend`.
    pub fn shutdown(&mut self) {}
}

/// Returns a no-op [`IdeviceWorkerHandle`] when compiled without the `idevice-backend` feature.
///
/// # Errors
/// Never returns an error when `idevice-backend` is disabled.
#[cfg(not(feature = "idevice-backend"))]
pub fn spawn_idevice_worker(
    config: IdeviceWorkerConfig,
    on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    let cache_store = IdeviceCacheStore::load(config.cache_path.clone());
    let auto_enable_wifi_sync = Arc::new(AtomicBool::new(config.auto_enable_wifi_sync));
    let onboarding_records = Arc::new(Mutex::new(cache_store.onboarding_entries().clone()));
    spawn_idevice_worker_with_shared(
        config,
        cache_store,
        auto_enable_wifi_sync,
        onboarding_records,
        on_snapshot,
    )
}

/// Returns a no-op [`IdeviceWorkerHandle`] wired to caller-supplied shared state when compiled
/// without the `idevice-backend` feature.
///
/// # Errors
/// Never returns an error when `idevice-backend` is disabled.
#[cfg(not(feature = "idevice-backend"))]
pub fn spawn_idevice_worker_with_shared(
    config: IdeviceWorkerConfig,
    _cache_store: IdeviceCacheStore,
    auto_enable_wifi_sync: Arc<AtomicBool>,
    onboarding_records: Arc<Mutex<BTreeMap<String, IdeviceOnboardingRecord>>>,
    _on_snapshot: IdeviceSnapshotCallback,
) -> std::io::Result<IdeviceWorkerHandle> {
    Ok(IdeviceWorkerHandle {
        poll_interval_secs: AtomicU64::new(config.poll_interval.as_secs().clamp(15, 3600)),
        auto_enable_wifi_sync,
        onboarding_records,
    })
}

#[cfg(feature = "idevice-backend")]
async fn wait_for_shutdown(shutdown_rx: &mut tokio::sync::watch::Receiver<bool>) {
    loop {
        if *shutdown_rx.borrow() {
            return;
        }
        if shutdown_rx.changed().await.is_err() {
            return;
        }
    }
}

#[cfg(feature = "idevice-backend")]
fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

#[cfg(feature = "idevice-backend")]
#[derive(Debug, Clone)]
enum PolledWatchReading {
    CompanionProxy(RawWatchReading),
    DirectLockdown {
        udid: String,
        display_name: String,
        reading: IosBatteryReading,
    },
}

#[cfg(feature = "idevice-backend")]
#[derive(Debug, Clone)]
struct PolledIosBundle {
    ios_device: Option<UnifiedDeviceSnapshot>,
    watches: Vec<PolledWatchReading>,
    learned_watch_proxies: Vec<WatchProxyEndpoint>,
    stale_watch_proxy_udids: Vec<String>,
    onboarding: IdeviceOnboardingRecord,
}

#[cfg(feature = "idevice-backend")]
fn usbmuxd_transport_priority(connection: &idevice::usbmuxd::Connection) -> u8 {
    match connection {
        idevice::usbmuxd::Connection::Usb => 0,
        idevice::usbmuxd::Connection::Network(std::net::IpAddr::V4(_)) => 1,
        idevice::usbmuxd::Connection::Network(std::net::IpAddr::V6(v6))
            if !is_ipv6_link_local(*v6) =>
        {
            2
        }
        idevice::usbmuxd::Connection::Network(std::net::IpAddr::V6(_)) => 3,
        idevice::usbmuxd::Connection::Unknown(_) => u8::MAX,
    }
}

#[cfg(feature = "idevice-backend")]
const MAX_USBMUXD_PLIST_BYTES: usize = 1024 * 1024;

#[cfg(feature = "idevice-backend")]
async fn read_usbmuxd_plist_xml<R: tokio::io::AsyncRead + Unpin>(sock: &mut R) -> Option<String> {
    use tokio::io::AsyncReadExt;

    let mut resp_header = [0u8; 16];
    sock.read_exact(&mut resp_header).await.ok()?;
    let resp_len = u32::from_le_bytes(resp_header[0..4].try_into().unwrap_or([0; 4])) as usize;
    if resp_len <= 16 || resp_len - 16 > MAX_USBMUXD_PLIST_BYTES {
        return None;
    }
    let mut body = vec![0u8; resp_len - 16];
    sock.read_exact(&mut body).await.ok()?;
    String::from_utf8(body).ok()
}

/// Maintains a passive `/var/run/usbmuxd` `Listen` session so macOS `usbmuxd` continuously browses
/// LAN `_apple-mobdev2._tcp` Bonjour advertisements and immediately wakes the polling worker when
/// an iPhone or iPad wakes on Wi-Fi or attaches over USB.
#[cfg(feature = "idevice-backend")]
async fn watch_usbmuxd_attachments(
    wake_notify: Arc<tokio::sync::Notify>,
    mut shutdown_rx: tokio::sync::watch::Receiver<bool>,
) {
    use tokio::io::AsyncWriteExt;

    const LISTEN_PLIST: &[u8] = concat!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n",
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" ",
        "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n",
        "<plist version=\"1.0\"><dict>",
        "<key>ClientVersionString</key><string>OmniBattery</string>",
        "<key>MessageType</key><string>Listen</string>",
        "<key>ProgName</key><string>OmniBattery</string>",
        "<key>kLibUSBMuxVersion</key><integer>3</integer>",
        "</dict></plist>"
    )
    .as_bytes();
    const INITIAL_BURST_SUPPRESS: Duration = Duration::from_secs(1);
    const ATTACH_DEBOUNCE: Duration = Duration::from_secs(5);
    const RECONNECT_BACKOFF: Duration = Duration::from_secs(5);

    let addr = idevice::usbmuxd::UsbmuxdAddr::default();
    let mut last_woke_at: Option<tokio::time::Instant> = None;

    loop {
        if *shutdown_rx.borrow() {
            break;
        }

        let sock_opt = tokio::select! {
            biased;
            _ = wait_for_shutdown(&mut shutdown_rx) => None,
            res = addr.to_socket() => res.ok(),
        };

        let Some(mut sock) = sock_opt else {
            tokio::select! {
                biased;
                _ = wait_for_shutdown(&mut shutdown_rx) => break,
                _ = tokio::time::sleep(RECONNECT_BACKOFF) => continue,
            }
        };

        let total_len = (16 + LISTEN_PLIST.len()) as u32;
        let mut header = [0u8; 16];
        header[0..4].copy_from_slice(&total_len.to_le_bytes());
        header[4..8].copy_from_slice(&1u32.to_le_bytes());
        header[8..12].copy_from_slice(&8u32.to_le_bytes());
        header[12..16].copy_from_slice(&0u32.to_le_bytes());

        if sock.write_all(&header).await.is_err() || sock.write_all(LISTEN_PLIST).await.is_err() {
            tokio::select! {
                biased;
                _ = wait_for_shutdown(&mut shutdown_rx) => break,
                _ = tokio::time::sleep(RECONNECT_BACKOFF) => continue,
            }
        }

        let subscribed_at = tokio::time::Instant::now();
        loop {
            let xml_opt = tokio::select! {
                biased;
                _ = wait_for_shutdown(&mut shutdown_rx) => return,
                xml = read_usbmuxd_plist_xml(&mut sock) => xml,
            };
            let Some(xml) = xml_opt else {
                break;
            };
            if is_usbmuxd_attached_event_xml(&xml) {
                let now = tokio::time::Instant::now();
                let past_initial_burst =
                    now.saturating_duration_since(subscribed_at) >= INITIAL_BURST_SUPPRESS;
                let past_debounce = last_woke_at
                    .is_none_or(|prev| now.saturating_duration_since(prev) >= ATTACH_DEBOUNCE);
                if past_initial_burst && past_debounce {
                    last_woke_at = Some(now);
                    wake_notify.notify_one();
                }
            }
        }

        tokio::select! {
            biased;
            _ = wait_for_shutdown(&mut shutdown_rx) => break,
            _ = tokio::time::sleep(RECONNECT_BACKOFF) => {}
        }
    }
}

#[cfg(feature = "idevice-backend")]
async fn fetch_usbmuxd_list_metadata(addr: &idevice::usbmuxd::UsbmuxdAddr) -> UsbmuxdListMetadata {
    use tokio::io::AsyncWriteExt;

    const LIST_DEVICES_PLIST: &[u8] = concat!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n",
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" ",
        "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n",
        "<plist version=\"1.0\"><dict>",
        "<key>ClientVersionString</key><string>OmniBattery</string>",
        "<key>MessageType</key><string>ListDevices</string>",
        "<key>ProgName</key><string>OmniBattery</string>",
        "<key>kLibUSBMuxVersion</key><integer>3</integer>",
        "</dict></plist>"
    )
    .as_bytes();

    let Ok(mut sock) = addr.to_socket().await else {
        return UsbmuxdListMetadata::default();
    };
    let total_len = (16 + LIST_DEVICES_PLIST.len()) as u32;
    let mut header = [0u8; 16];
    header[0..4].copy_from_slice(&total_len.to_le_bytes());
    header[4..8].copy_from_slice(&1u32.to_le_bytes());
    header[8..12].copy_from_slice(&8u32.to_le_bytes());
    header[12..16].copy_from_slice(&0u32.to_le_bytes());

    if sock.write_all(&header).await.is_err() || sock.write_all(LIST_DEVICES_PLIST).await.is_err() {
        return UsbmuxdListMetadata::default();
    }

    let Some(xml) = read_usbmuxd_plist_xml(&mut sock).await else {
        return UsbmuxdListMetadata::default();
    };
    parse_usbmuxd_list_devices_metadata(&xml)
}

#[cfg(feature = "idevice-backend")]
enum PollTarget {
    Usbmuxd {
        candidates: Vec<idevice::usbmuxd::UsbmuxdDevice>,
        extra_network_addrs: Vec<(IpAddr, Option<u32>)>,
    },
    Bonjour(BonjourMobileEndpoint),
    CachedIp(CachedIpFallbackTarget),
}

#[cfg(feature = "idevice-backend")]
fn bundle_priority(bundle: &PolledIosBundle) -> (u8, u8, u8, u8) {
    let usb_rank = u8::from(bundle.onboarding.last_transport == TransportKind::UsbWired);
    let reading_rank = u8::from(bundle.ios_device.is_some());
    let watch_rank = u8::from(!bundle.watches.is_empty());
    let voltage_rank = u8::from(
        bundle
            .ios_device
            .as_ref()
            .is_some_and(|d| d.voltage_mv.is_some()),
    );
    (usb_rank, reading_rank, watch_rank, voltage_rank)
}

#[cfg(feature = "idevice-backend")]
#[allow(clippy::too_many_arguments)]
async fn poll_usbmuxd_once(
    per_device_timeout: Duration,
    auto_enable_wifi_sync: bool,
    watch_trackers: &mut BTreeMap<String, WatchChargingTracker>,
    watch_names: Arc<Mutex<BTreeMap<String, String>>>,
    bonjour_endpoints: Vec<BonjourMobileEndpoint>,
    known_onboarding: BTreeMap<String, IdeviceOnboardingRecord>,
    known_watch_proxies: BTreeMap<String, WatchProxyEndpoint>,
    stale_watch_proxy_udids: BTreeSet<String>,
    cached_ip_backoff: &BTreeMap<String, CachedIpBackoffState>,
    sweep_now_unix: u64,
) -> (
    Vec<UnifiedDeviceSnapshot>,
    Vec<IdeviceOnboardingRecord>,
    Vec<WatchProxyEndpoint>,
    Vec<String>,
    Vec<String>,
) {
    let addr = idevice::usbmuxd::UsbmuxdAddr::default();
    let raw_devices = match tokio::time::timeout(per_device_timeout, async {
        let mut conn = addr.connect(0).await?;
        conn.get_devices().await
    })
    .await
    {
        Ok(Ok(devs)) => devs,
        Ok(Err(_)) | Err(_) => Vec::new(),
    };

    let known_devices: Vec<idevice::usbmuxd::UsbmuxdDevice> = raw_devices
        .into_iter()
        .filter(|d| !matches!(d.connection_type, idevice::usbmuxd::Connection::Unknown(_)))
        .collect();
    let grouped = group_usbmuxd_candidates_by_udid(
        known_devices,
        |d| d.udid.as_str(),
        |d| usbmuxd_transport_priority(&d.connection_type),
    );

    let has_network_usbmuxd = grouped.iter().flatten().any(|dev| {
        matches!(
            dev.connection_type,
            idevice::usbmuxd::Connection::Network(_)
        )
    });
    let usbmuxd_meta = if has_network_usbmuxd {
        Arc::new(
            tokio::time::timeout(
                Duration::from_millis(1_000),
                fetch_usbmuxd_list_metadata(&addr),
            )
            .await
            .unwrap_or_default(),
        )
    } else {
        Arc::new(UsbmuxdListMetadata::default())
    };

    let mut usbmuxd_ips: BTreeSet<IpAddr> = BTreeSet::new();
    let mut usbmuxd_udids: BTreeSet<String> = BTreeSet::new();
    for group in &grouped {
        for dev in group {
            usbmuxd_udids.insert(dev.udid.clone());
            if let idevice::usbmuxd::Connection::Network(ip) = dev.connection_type {
                usbmuxd_ips.insert(ip);
            }
        }
    }
    let usbmuxd_wifi_macs: BTreeSet<String> = usbmuxd_meta
        .wifi_macs_by_udid
        .values()
        .chain(usbmuxd_meta.wifi_macs_by_device_id.values())
        .map(|m| m.to_ascii_lowercase())
        .collect();

    let mut targets: Vec<PollTarget> = Vec::new();
    for candidates in grouped {
        let mut extra_network_addrs: Vec<(IpAddr, Option<u32>)> = Vec::new();
        let is_usb_group = candidates
            .first()
            .is_some_and(|d| matches!(d.connection_type, idevice::usbmuxd::Connection::Usb));
        if !is_usb_group {
            let group_udid = candidates.first().map(|d| d.udid.as_str()).unwrap_or("");
            let group_mac = usbmuxd_meta
                .wifi_macs_by_udid
                .get(group_udid)
                .cloned()
                .or_else(|| {
                    candidates.iter().find_map(|d| {
                        usbmuxd_meta.wifi_macs_by_device_id.get(&d.device_id).cloned()
                    })
                });
            let group_ips: BTreeSet<IpAddr> = candidates
                .iter()
                .filter_map(|d| match d.connection_type {
                    idevice::usbmuxd::Connection::Network(ip) => Some(ip),
                    _ => None,
                })
                .collect();

            // Augment `usbmuxd` Wi-Fi devices with any additional Bonjour-resolved LAN addresses
            // (for example IPv4 alongside an IPv6 link-local `usbmuxd` entry) for faster connect.
            for ep in &bonjour_endpoints {
                let mac_match = group_mac.as_deref().is_some_and(|gm| {
                    ep.wifi_mac
                        .as_deref()
                        .is_some_and(|em| em.eq_ignore_ascii_case(gm))
                });
                let ip_match = ep.addresses.iter().any(|ip| group_ips.contains(ip));
                if mac_match || ip_match {
                    let scope = (ep.interface_index > 0).then_some(ep.interface_index);
                    for &ip in &ep.addresses {
                        if !group_ips.contains(&ip)
                            && !extra_network_addrs.iter().any(|(existing, _)| *existing == ip)
                        {
                            extra_network_addrs.push((ip, scope));
                        }
                    }
                }
            }
            extra_network_addrs.sort_by_key(|(ip, _)| match ip {
                IpAddr::V4(_) => 1u8,
                IpAddr::V6(v6) if !is_ipv6_link_local(*v6) => 2u8,
                IpAddr::V6(_) => 3u8,
            });
        }
        targets.push(PollTarget::Usbmuxd {
            candidates,
            extra_network_addrs,
        });
    }

    let unpolled_bonjour = filter_unpolled_bonjour_endpoints(
        bonjour_endpoints,
        &usbmuxd_ips,
        &usbmuxd_wifi_macs,
        &usbmuxd_udids,
        &known_onboarding,
    );
    let mut covered_udids = usbmuxd_udids.clone();
    let mut covered_ips = usbmuxd_ips.clone();
    for ep in &unpolled_bonjour {
        for &ip in &ep.addresses {
            covered_ips.insert(ip);
        }
        if let Some(mac) = ep.wifi_mac.as_deref() {
            for (udid, rec) in &known_onboarding {
                if rec
                    .wifi_mac
                    .as_deref()
                    .is_some_and(|m| m.eq_ignore_ascii_case(mac))
                {
                    covered_udids.insert(udid.clone());
                }
            }
        }
    }
    for ep in unpolled_bonjour {
        targets.push(PollTarget::Bonjour(ep));
    }

    let cached_ip_targets = select_cached_ip_fallback_targets(
        &known_onboarding,
        &covered_udids,
        &covered_ips,
        cached_ip_backoff,
        sweep_now_unix,
    );
    let attempted_cached_ip_udids: Vec<String> = cached_ip_targets
        .iter()
        .map(|target| target.udid.clone())
        .collect();
    for target in cached_ip_targets {
        targets.push(PollTarget::CachedIp(target));
    }

    let known_records_vec: Arc<Vec<IdeviceOnboardingRecord>> =
        Arc::new(known_onboarding.values().cloned().collect());
    let usbmuxd_udids_arc = Arc::new(usbmuxd_udids);
    let known_watch_proxies_arc = Arc::new(known_watch_proxies);
    let stale_watch_proxies_arc = Arc::new(stale_watch_proxy_udids);

    let bundles = poll_devices_with_timeout(targets, per_device_timeout, move |target| {
        let addr_clone = addr.clone();
        let meta_clone = Arc::clone(&usbmuxd_meta);
        let watch_names_clone = Arc::clone(&watch_names);
        let known_records_clone = Arc::clone(&known_records_vec);
        let usbmuxd_udids_clone = Arc::clone(&usbmuxd_udids_arc);
        let known_watch_proxies_clone = Arc::clone(&known_watch_proxies_arc);
        let stale_watch_proxies_clone = Arc::clone(&stale_watch_proxies_arc);
        async move {
            let device_deadline = tokio::time::Instant::now() + per_device_timeout;
            match target {
                PollTarget::Usbmuxd {
                    candidates,
                    extra_network_addrs,
                } => {
                    poll_usbmuxd_device_candidates(
                        candidates,
                        extra_network_addrs,
                        addr_clone,
                        &meta_clone,
                        auto_enable_wifi_sync,
                        device_deadline,
                        watch_names_clone,
                        &known_watch_proxies_clone,
                        &stale_watch_proxies_clone,
                    )
                    .await
                }
                PollTarget::Bonjour(endpoint) => {
                    poll_bonjour_device_endpoint(
                        endpoint,
                        addr_clone,
                        &known_records_clone,
                        &usbmuxd_udids_clone,
                        device_deadline,
                        watch_names_clone,
                        &known_watch_proxies_clone,
                        &stale_watch_proxies_clone,
                    )
                    .await
                }
                PollTarget::CachedIp(cached_target) => {
                    poll_cached_ip_device(
                        cached_target,
                        addr_clone,
                        device_deadline,
                        watch_names_clone,
                        &known_watch_proxies_clone,
                        &stale_watch_proxies_clone,
                    )
                    .await
                }
            }
        }
    })
    .await;

    let mut deduped_bundles: BTreeMap<String, PolledIosBundle> = BTreeMap::new();
    for bundle in bundles {
        let udid = bundle.onboarding.udid.clone();
        match deduped_bundles.get(&udid) {
            Some(existing) if bundle_priority(existing) >= bundle_priority(&bundle) => {}
            _ => {
                deduped_bundles.insert(udid, bundle);
            }
        }
    }

    let now_unix = unix_now();
    let mut snapshots = Vec::new();
    let mut onboarding = Vec::new();
    let mut learned_watch_proxies = Vec::new();
    let mut stale_proxies = Vec::new();
    for bundle in deduped_bundles.into_values() {
        onboarding.push(bundle.onboarding);
        learned_watch_proxies.extend(bundle.learned_watch_proxies);
        stale_proxies.extend(bundle.stale_watch_proxy_udids);
        if let Some(ios) = bundle.ios_device {
            snapshots.push(ios);
        }
        for watch in &bundle.watches {
            match watch {
                PolledWatchReading::CompanionProxy(raw) => {
                    let tracker = watch_trackers.entry(raw.udid.clone()).or_default();
                    snapshots.push(build_watch_device_snapshot(raw, tracker, now_unix));
                }
                PolledWatchReading::DirectLockdown {
                    udid,
                    display_name,
                    reading,
                } => {
                    let tracker = watch_trackers.entry(udid.clone()).or_default();
                    snapshots.push(build_watch_lockdown_device_snapshot(
                        udid,
                        display_name,
                        *reading,
                        tracker,
                        now_unix,
                    ));
                }
            }
        }
    }
    (
        snapshots,
        onboarding,
        learned_watch_proxies,
        stale_proxies,
        attempted_cached_ip_udids,
    )
}

#[cfg(feature = "idevice-backend")]
#[allow(clippy::too_many_arguments)]
async fn poll_usbmuxd_device_candidates(
    candidates: Vec<idevice::usbmuxd::UsbmuxdDevice>,
    extra_network_addrs: Vec<(IpAddr, Option<u32>)>,
    addr: idevice::usbmuxd::UsbmuxdAddr,
    usbmuxd_meta: &UsbmuxdListMetadata,
    auto_enable_wifi_sync: bool,
    device_deadline: tokio::time::Instant,
    watch_names: Arc<Mutex<BTreeMap<String, String>>>,
    known_watch_proxies: &BTreeMap<String, WatchProxyEndpoint>,
    stale_watch_proxy_udids: &BTreeSet<String>,
) -> Option<PolledIosBundle> {
    // Build a unified ordered list of transport candidates, placing Bonjour-resolved IPv4
    // endpoints ahead of IPv6 link-local `usbmuxd` entries when available.
    let mut ordered_candidates: Vec<(idevice::usbmuxd::UsbmuxdDevice, Option<u32>, Option<String>)> =
        Vec::new();

    if let Some(template) = candidates.first() {
        let base_mac = usbmuxd_meta
            .wifi_macs_by_udid
            .get(&template.udid)
            .cloned()
            .or_else(|| {
                candidates.iter().find_map(|d| {
                    usbmuxd_meta.wifi_macs_by_device_id.get(&d.device_id).cloned()
                })
            });

        for (ip, scope) in extra_network_addrs {
            ordered_candidates.push((
                idevice::usbmuxd::UsbmuxdDevice {
                    connection_type: idevice::usbmuxd::Connection::Network(ip),
                    udid: template.udid.clone(),
                    device_id: template.device_id,
                },
                scope,
                base_mac.clone(),
            ));
        }
        for device in candidates {
            let scope = usbmuxd_meta.scopes.get(&device.device_id).copied();
            let mac = usbmuxd_meta
                .wifi_macs_by_device_id
                .get(&device.device_id)
                .cloned()
                .or_else(|| base_mac.clone());
            ordered_candidates.push((device, scope, mac));
        }
        ordered_candidates.sort_by_key(|(dev, _, _)| usbmuxd_transport_priority(&dev.connection_type));
        let mut seen_conns: Vec<idevice::usbmuxd::Connection> = Vec::new();
        ordered_candidates.retain(|(dev, _, _)| {
            if seen_conns.contains(&dev.connection_type) {
                false
            } else {
                seen_conns.push(dev.connection_type.clone());
                true
            }
        });
    }

    let total = ordered_candidates.len();
    for (idx, (device, scope_id, wifi_mac)) in ordered_candidates.into_iter().enumerate() {
        let now = tokio::time::Instant::now();
        let remaining = device_deadline.saturating_duration_since(now);
        if remaining.is_zero() {
            break;
        }
        let remaining_candidates = total - idx;
        let connect_budget = resolve_candidate_connect_budget(remaining, remaining_candidates);
        if let Some(bundle) = poll_single_usbmuxd_device(
            device,
            addr.clone(),
            scope_id,
            wifi_mac,
            auto_enable_wifi_sync,
            connect_budget,
            device_deadline,
            Arc::clone(&watch_names),
            known_watch_proxies,
            stale_watch_proxy_udids,
        )
        .await
        {
            return Some(bundle);
        }
    }
    None
}

#[cfg(feature = "idevice-backend")]
enum CompanionQueryOutcome {
    Value(Value),
    Unavailable,
    /// `lockdown.start_service` itself timed out mid-frame, leaving the shared `LockdownClient`
    /// stream desynchronized; callers MUST stop reusing `lockdown` immediately.
    LockdownTainted,
}

#[cfg(feature = "idevice-backend")]
enum CompanionRegistryOutcome {
    Devices(Vec<String>),
    Unavailable,
    LockdownTainted,
}

#[cfg(feature = "idevice-backend")]
enum CompanionListenOutcome {
    AttachedPorts(BTreeMap<String, u16>),
    Unavailable,
    LockdownTainted,
}

#[cfg(feature = "idevice-backend")]
enum WatchDirectProxyOutcome {
    Reading {
        display_name: String,
        reading: IosBatteryReading,
    },
    /// Either no host pairing record existed or the Watch did not answer within budget.
    Unavailable,
    /// Connecting to the cached forwarded port failed (for example `ConnectionRefused` after an
    /// iPhone reboot reallocated `CompanionLockdownProxyPort`), signaling port re-discovery.
    PortStale,
}

#[cfg(feature = "idevice-backend")]
async fn query_companion_device_registry_bounded(
    lockdown: &mut idevice::lockdown::LockdownClient,
    provider: &dyn idevice::provider::IdeviceProvider,
    pairing_file: &idevice::pairing_file::PairingFile,
    legacy: bool,
    budget: Duration,
) -> CompanionRegistryOutcome {
    use idevice::IdeviceService;
    use idevice::companion_proxy::CompanionProxy;

    if budget.is_zero() {
        return CompanionRegistryOutcome::Unavailable;
    }
    let deadline = tokio::time::Instant::now() + budget;

    let (port, ssl) = match tokio::time::timeout(
        budget,
        lockdown.start_service(CompanionProxy::service_name()),
    )
    .await
    {
        Ok(Ok(res)) => res,
        Ok(Err(_)) => return CompanionRegistryOutcome::Unavailable,
        Err(_) => return CompanionRegistryOutcome::LockdownTainted,
    };

    let ephemeral_budget = deadline.saturating_duration_since(tokio::time::Instant::now());
    if ephemeral_budget.is_zero() {
        return CompanionRegistryOutcome::Unavailable;
    }
    match tokio::time::timeout(ephemeral_budget, async {
        let mut stream = provider.connect(port).await.ok()?;
        if ssl {
            stream.start_session(pairing_file, legacy).await.ok()?;
        }
        let mut proxy = CompanionProxy::from_stream(stream).await.ok()?;
        proxy.get_device_registry().await.ok()
    })
    .await
    {
        Ok(Some(udids)) => CompanionRegistryOutcome::Devices(udids),
        Ok(None) | Err(_) => CompanionRegistryOutcome::Unavailable,
    }
}

#[cfg(feature = "idevice-backend")]
async fn discover_companion_watch_proxy_ports_bounded(
    lockdown: &mut idevice::lockdown::LockdownClient,
    provider: &dyn idevice::provider::IdeviceProvider,
    pairing_file: &idevice::pairing_file::PairingFile,
    legacy: bool,
    needed_udids: &BTreeSet<String>,
    budget: Duration,
) -> CompanionListenOutcome {
    use idevice::IdeviceService;
    use idevice::companion_proxy::CompanionProxy;

    if budget.is_zero() || needed_udids.is_empty() {
        return CompanionListenOutcome::Unavailable;
    }
    let deadline = tokio::time::Instant::now() + budget;

    let (port, ssl) = match tokio::time::timeout(
        budget,
        lockdown.start_service(CompanionProxy::service_name()),
    )
    .await
    {
        Ok(Ok(res)) => res,
        Ok(Err(_)) => return CompanionListenOutcome::Unavailable,
        Err(_) => return CompanionListenOutcome::LockdownTainted,
    };

    let ephemeral_budget = deadline.saturating_duration_since(tokio::time::Instant::now());
    if ephemeral_budget.is_zero() {
        return CompanionListenOutcome::Unavailable;
    }
    let discovered = tokio::time::timeout(ephemeral_budget, async {
        let mut stream = provider.connect(port).await.ok()?;
        if ssl {
            stream.start_session(pairing_file, legacy).await.ok()?;
        }
        let proxy = CompanionProxy::from_stream(stream).await.ok()?;
        let mut events = proxy.listen_for_devices().await.ok()?;
        let mut ports: BTreeMap<String, u16> = BTreeMap::new();
        for _ in 0..6 {
            let step_budget = deadline
                .saturating_duration_since(tokio::time::Instant::now())
                .min(Duration::from_millis(120));
            if step_budget.is_zero() {
                break;
            }
            match tokio::time::timeout(step_budget, events.next()).await {
                Ok(Ok(dict)) => {
                    if let Ok(json_val) = serde_json::to_value(&dict)
                        && let Some((udid, proxy_port)) =
                            parse_companion_gizmo_attach_event(&json_val)
                    {
                        ports.insert(udid, proxy_port);
                        if needed_udids.iter().all(|u| ports.contains_key(u)) {
                            break;
                        }
                    }
                }
                Ok(Err(_)) | Err(_) => break,
            }
        }
        Some(ports)
    })
    .await
    .ok()
    .flatten();

    match discovered {
        Some(ports) if !ports.is_empty() => CompanionListenOutcome::AttachedPorts(ports),
        _ => CompanionListenOutcome::Unavailable,
    }
}

#[cfg(feature = "idevice-backend")]
async fn poll_watch_via_lockdown_proxy_bounded(
    addr: &idevice::usbmuxd::UsbmuxdAddr,
    provider: &dyn idevice::provider::IdeviceProvider,
    proxy_endpoint: &WatchProxyEndpoint,
    cached_name: Option<String>,
    budget: Duration,
) -> WatchDirectProxyOutcome {
    use idevice::lockdown::LockdownClient;

    if budget.is_zero() || proxy_endpoint.lockdown_proxy_port == 0 {
        return WatchDirectProxyOutcome::Unavailable;
    }
    let deadline = tokio::time::Instant::now() + budget;

    let pair_budget = deadline
        .saturating_duration_since(tokio::time::Instant::now())
        .min(Duration::from_millis(250));
    let Some(watch_pairing) = tokio::time::timeout(
        pair_budget,
        fetch_pairing_file_from_usbmuxd(addr, &proxy_endpoint.watch_udid),
    )
    .await
    .ok()
    .flatten() else {
        return WatchDirectProxyOutcome::Unavailable;
    };

    let connect_budget = deadline
        .saturating_duration_since(tokio::time::Instant::now())
        .min(Duration::from_millis(1_000));
    if connect_budget.is_zero() {
        return WatchDirectProxyOutcome::Unavailable;
    }
    let stream = match tokio::time::timeout(
        connect_budget,
        provider.connect(proxy_endpoint.lockdown_proxy_port),
    )
    .await
    {
        Ok(Ok(s)) => s,
        Ok(Err(_)) => return WatchDirectProxyOutcome::PortStale,
        Err(_) => return WatchDirectProxyOutcome::Unavailable,
    };

    let session_budget = deadline.saturating_duration_since(tokio::time::Instant::now());
    if session_budget.is_zero() {
        return WatchDirectProxyOutcome::Unavailable;
    }

    // Bound only session authentication and the primary battery read under `session_budget` so
    // an already-collected Watch battery reading is never discarded by an optional `DeviceName`
    // or `StopSession` timeout.
    let auth_and_battery = tokio::time::timeout(session_budget, async {
        let mut watch_lockdown = LockdownClient::new(stream);
        watch_lockdown.start_session(&watch_pairing).await.ok()?;

        let battery_val = watch_lockdown
            .get_value(None, Some("com.apple.mobile.battery"))
            .await
            .ok()?;
        let battery_json = serde_json::to_value(&battery_val).ok()?;
        let reading = parse_lockdown_battery_json(&battery_json)?;
        Some((watch_lockdown, reading))
    })
    .await
    .ok()
    .flatten();

    let Some((mut watch_lockdown, reading)) = auth_and_battery else {
        return WatchDirectProxyOutcome::Unavailable;
    };

    let mut watch_lockdown_tainted = false;
    let resolved_name = if let Some(name) = cached_name
        .or_else(|| proxy_endpoint.display_name.clone())
        .map(|n| normalize_apple_display_name(&n))
        .filter(|n| !n.is_empty() && n != "Apple Watch")
    {
        name
    } else {
        let name_budget = deadline
            .saturating_duration_since(tokio::time::Instant::now())
            .min(Duration::from_millis(350));
        let queried = if name_budget.is_zero() {
            None
        } else {
            match tokio::time::timeout(
                name_budget,
                watch_lockdown.get_value(Some("DeviceName"), None),
            )
            .await
            {
                Ok(Ok(v)) => serde_json::to_value(&v)
                    .ok()
                    .and_then(|j| j.as_str().map(normalize_apple_display_name))
                    .filter(|s| !s.is_empty()),
                Ok(Err(_)) => None,
                Err(_) => {
                    watch_lockdown_tainted = true;
                    None
                }
            }
        };
        queried.unwrap_or_else(|| "Apple Watch".to_string())
    };

    if !watch_lockdown_tainted {
        let stop_budget = deadline
            .saturating_duration_since(tokio::time::Instant::now())
            .min(Duration::from_millis(100));
        if !stop_budget.is_zero() {
            let _ = tokio::time::timeout(stop_budget, watch_lockdown.stop_session()).await;
        }
    }

    WatchDirectProxyOutcome::Reading {
        display_name: resolved_name,
        reading,
    }
}

#[cfg(feature = "idevice-backend")]
async fn query_companion_proxy_value_bounded(
    lockdown: &mut idevice::lockdown::LockdownClient,
    provider: &dyn idevice::provider::IdeviceProvider,
    pairing_file: &idevice::pairing_file::PairingFile,
    legacy: bool,
    watch_udid: &str,
    key: &str,
    budget: Duration,
) -> CompanionQueryOutcome {
    use idevice::IdeviceService;
    use idevice::companion_proxy::CompanionProxy;

    if budget.is_zero() {
        return CompanionQueryOutcome::Unavailable;
    }
    let deadline = tokio::time::Instant::now() + budget;

    // 1. Run `start_service` on the shared `LockdownClient`; if this step times out, signal
    //    `LockdownTainted` so the caller never reads misaligned plist framing from `lockdown`.
    let (port, ssl) = match tokio::time::timeout(
        budget,
        lockdown.start_service(CompanionProxy::service_name()),
    )
    .await
    {
        Ok(Ok(res)) => res,
        Ok(Err(_)) => return CompanionQueryOutcome::Unavailable,
        Err(_) => return CompanionQueryOutcome::LockdownTainted,
    };

    // 2. Bound only the ephemeral per-request `CompanionProxy` socket/TLS exchange with the
    //    remaining budget; cancelling this ephemeral connection never taints `lockdown`.
    let ephemeral_budget = deadline.saturating_duration_since(tokio::time::Instant::now());
    if ephemeral_budget.is_zero() {
        return CompanionQueryOutcome::Unavailable;
    }
    match tokio::time::timeout(ephemeral_budget, async {
        let mut stream = provider.connect(port).await.ok()?;
        if ssl {
            stream.start_session(pairing_file, legacy).await.ok()?;
        }
        let mut proxy = CompanionProxy::from_stream(stream).await.ok()?;
        let val = proxy.get_value(watch_udid, key).await.ok()?;
        serde_json::to_value(&val).ok()
    })
    .await
    {
        Ok(Some(v)) => CompanionQueryOutcome::Value(v),
        Ok(None) | Err(_) => CompanionQueryOutcome::Unavailable,
    }
}

/// Concurrently executes `poll_fn` across `devices` on the current Tokio runtime, wrapping each
/// individual device future in `per_device_timeout` so an unreachable device silently degrades
/// without delaying online peers.
#[cfg(feature = "idevice-backend")]
pub(crate) async fn poll_devices_with_timeout<D, R, F, Fut>(
    devices: Vec<D>,
    per_device_timeout: Duration,
    poll_fn: F,
) -> Vec<R>
where
    D: Send + 'static,
    R: Send + 'static,
    F: Fn(D) -> Fut + Send + Sync + 'static,
    Fut: std::future::Future<Output = Option<R>> + Send + 'static,
{
    let poll_fn = Arc::new(poll_fn);
    let mut join_set = tokio::task::JoinSet::new();

    for device in devices {
        let f = Arc::clone(&poll_fn);
        join_set.spawn(async move {
            tokio::time::timeout(per_device_timeout, f(device))
                .await
                .unwrap_or_default()
        });
    }

    let mut collected = Vec::new();
    while let Some(joined) = join_set.join_next().await {
        if let Ok(Some(item)) = joined {
            collected.push(item);
        }
    }
    collected
}

#[cfg(feature = "idevice-backend")]
async fn fetch_pairing_file_from_usbmuxd(
    addr: &idevice::usbmuxd::UsbmuxdAddr,
    udid: &str,
) -> Option<idevice::pairing_file::PairingFile> {
    let mut conn = addr.connect(0).await.ok()?;
    conn.get_pair_record(udid).await.ok()
}

/// Polls a Bonjour-discovered `_apple-mobdev2._tcp` endpoint directly over TCP Lockdown (`62078`),
/// bypassing macOS `usbmuxd`'s `heartbeat` preflight which discards locked iPads with
/// `kAMDPasswordProtectedError` (`0xe800001a`).
///
/// Only uses existing host pairing records read from `/var/run/usbmuxd` (`ReadPairRecord`) and
/// never initiates interactive pairing prompts.
#[cfg(feature = "idevice-backend")]
#[allow(clippy::too_many_arguments)]
async fn poll_bonjour_device_endpoint(
    endpoint: BonjourMobileEndpoint,
    addr: idevice::usbmuxd::UsbmuxdAddr,
    known_records: &[IdeviceOnboardingRecord],
    already_polled_udids: &BTreeSet<String>,
    deadline: tokio::time::Instant,
    watch_names: Arc<Mutex<BTreeMap<String, String>>>,
    known_watch_proxies: &BTreeMap<String, WatchProxyEndpoint>,
    stale_watch_proxy_udids: &BTreeSet<String>,
) -> Option<PolledIosBundle> {
    use idevice::IdeviceService;
    use idevice::lockdown::LockdownClient;
    use idevice::provider::{IdeviceProvider, TcpProvider};

    if endpoint.addresses.is_empty() || known_records.is_empty() {
        return None;
    }

    // Fast path: if `endpoint.wifi_mac` already maps to a known paired UDID, fetch that exact
    // pair record once and skip pre-session metadata probing.
    let direct_udid = endpoint.wifi_mac.as_deref().and_then(|mac| {
        known_records
            .iter()
            .find(|rec| {
                !already_polled_udids.contains(&rec.udid)
                    && rec
                        .wifi_mac
                        .as_deref()
                        .is_some_and(|m| m.eq_ignore_ascii_case(mac))
            })
            .map(|rec| rec.udid.clone())
    });

    let mut bootstrap_udids: Vec<String> = Vec::new();
    if let Some(ref udid) = direct_udid {
        bootstrap_udids.push(udid.clone());
    } else {
        for rec in known_records {
            if !already_polled_udids.contains(&rec.udid) {
                bootstrap_udids.push(rec.udid.clone());
            }
        }
    }

    let mut bootstrap_pair: Option<(String, idevice::pairing_file::PairingFile)> = None;
    for udid in bootstrap_udids {
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        if remaining.is_zero() {
            break;
        }
        if let Ok(Some(pf)) = tokio::time::timeout(
            Duration::from_millis(400).min(remaining),
            fetch_pairing_file_from_usbmuxd(&addr, &udid),
        )
        .await
        {
            bootstrap_pair = Some((udid, pf));
            break;
        }
    }
    let (bootstrap_udid, bootstrap_pairing) = bootstrap_pair?;

    let total_ips = endpoint.addresses.len();
    for (idx, ip) in endpoint.addresses.iter().copied().enumerate() {
        let now = tokio::time::Instant::now();
        let remaining = deadline.saturating_duration_since(now);
        if remaining.is_zero() {
            break;
        }
        let connect_budget = resolve_candidate_connect_budget(remaining, total_ips - idx);
        let scope_id = match ip {
            IpAddr::V6(v6) if is_ipv6_link_local(v6) && endpoint.interface_index > 0 => {
                Some(endpoint.interface_index)
            }
            _ => None,
        };

        let probe_provider = TcpProvider {
            addr: ip,
            scope_id,
            pairing_file: bootstrap_pairing.clone(),
            label: IDEVICE_CONNECTION_LABEL.to_string(),
        };

        let auth_attempt: Option<(
            String,
            idevice::pairing_file::PairingFile,
            Box<dyn IdeviceProvider>,
            LockdownClient,
            bool,
        )> = tokio::time::timeout(connect_budget, async {
            let mut lockdown = LockdownClient::connect(&probe_provider).await.ok()?;

            if let Some(ref udid) = direct_udid {
                let legacy = lockdown.start_session(&bootstrap_pairing).await.ok()?;
                return Some((
                    udid.clone(),
                    bootstrap_pairing.clone(),
                    Box::new(probe_provider) as Box<dyn IdeviceProvider>,
                    lockdown,
                    legacy,
                ));
            }

            // Unmapped MAC (first run after upgrade or rotated Private Wi-Fi Address): inspect
            // unauthenticated Lockdown `DeviceName` / `ProductType` to select the exact pair record.
            let pre_name = lockdown
                .get_value(Some("DeviceName"), None)
                .await
                .ok()
                .and_then(|v| serde_json::to_value(&v).ok())
                .and_then(|v| v.as_str().map(ToOwned::to_owned));
            let pre_product = lockdown
                .get_value(Some("ProductType"), None)
                .await
                .ok()
                .and_then(|v| serde_json::to_value(&v).ok())
                .and_then(|v| v.as_str().map(ToOwned::to_owned));

            let candidate_udids = resolve_candidate_udids_for_bonjour(
                endpoint.wifi_mac.as_deref(),
                pre_name.as_deref(),
                pre_product.as_deref(),
                known_records,
                already_polled_udids,
            );

            let mut open_lockdown = Some(lockdown);
            for cand_udid in candidate_udids {
                let pair_file = if cand_udid == bootstrap_udid {
                    bootstrap_pairing.clone()
                } else {
                    match fetch_pairing_file_from_usbmuxd(&addr, &cand_udid).await {
                        Some(pf) => pf,
                        None => continue,
                    }
                };
                let cand_provider = TcpProvider {
                    addr: ip,
                    scope_id,
                    pairing_file: pair_file.clone(),
                    label: IDEVICE_CONNECTION_LABEL.to_string(),
                };
                let mut cand_lockdown = match open_lockdown.take() {
                    Some(existing) => existing,
                    None => match LockdownClient::connect(&cand_provider).await {
                        Ok(l) => l,
                        Err(_) => return None,
                    },
                };
                if let Ok(legacy) = cand_lockdown.start_session(&pair_file).await {
                    return Some((
                        cand_udid,
                        pair_file,
                        Box::new(cand_provider) as Box<dyn IdeviceProvider>,
                        cand_lockdown,
                        legacy,
                    ));
                }
            }
            None
        })
        .await
        .ok()
        .flatten();

        if let Some((udid, pairing_file, provider, lockdown, legacy)) = auth_attempt {
            let wifi_outcome = WifiSyncEnablementOutcome {
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
            };
            let last_known_ip = is_cacheable_lan_ip(ip).then(|| ip.to_string());
            return query_authenticated_lockdown_bundle(
                udid,
                TransportKind::WifiLockdown,
                endpoint.wifi_mac,
                last_known_ip,
                wifi_outcome,
                &addr,
                pairing_file,
                provider,
                lockdown,
                legacy,
                deadline,
                watch_names,
                known_watch_proxies,
                stale_watch_proxy_udids,
            )
            .await;
        }
    }

    None
}

#[cfg(feature = "idevice-backend")]
#[allow(clippy::too_many_arguments)]
async fn poll_cached_ip_device(
    target: CachedIpFallbackTarget,
    addr: idevice::usbmuxd::UsbmuxdAddr,
    deadline: tokio::time::Instant,
    watch_names: Arc<Mutex<BTreeMap<String, String>>>,
    known_watch_proxies: &BTreeMap<String, WatchProxyEndpoint>,
    stale_watch_proxy_udids: &BTreeSet<String>,
) -> Option<PolledIosBundle> {
    use idevice::IdeviceService;
    use idevice::lockdown::LockdownClient;
    use idevice::provider::{IdeviceProvider, TcpProvider};

    let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
    if remaining.is_zero() {
        return None;
    }

    let pairing_file = tokio::time::timeout(
        Duration::from_millis(400).min(remaining),
        fetch_pairing_file_from_usbmuxd(&addr, &target.udid),
    )
    .await
    .ok()??;

    let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
    if remaining.is_zero() {
        return None;
    }

    let tcp_provider = TcpProvider {
        addr: target.ip,
        scope_id: None,
        pairing_file: pairing_file.clone(),
        label: IDEVICE_CONNECTION_LABEL.to_string(),
    };

    // Keep the unicast connect + TLS StartSession budget tight so off-LAN or deep-sleep devices
    // fail quickly while still allowing locked Wi-Fi DTIM wakeups (typically ~10-200ms). Mutual
    // TLS authentication against `target.udid`'s pairing file guarantees DHCP IP reassignment can
    // never misattribute another device's battery reading.
    let connect_budget = Duration::from_millis(1_500).min(remaining);
    let (provider, lockdown, legacy): (Box<dyn IdeviceProvider>, LockdownClient, bool) =
        tokio::time::timeout(connect_budget, async {
            let mut lockdown = LockdownClient::connect(&tcp_provider).await.ok()?;
            let legacy = lockdown.start_session(&pairing_file).await.ok()?;
            Some((
                Box::new(tcp_provider) as Box<dyn IdeviceProvider>,
                lockdown,
                legacy,
            ))
        })
        .await
        .ok()??;

    let wifi_outcome = WifiSyncEnablementOutcome {
        wifi_sync_enabled: true,
        wifi_sync_enable_attempted: false,
    };
    query_authenticated_lockdown_bundle(
        target.udid,
        TransportKind::WifiLockdown,
        target.wifi_mac,
        Some(target.ip.to_string()),
        wifi_outcome,
        &addr,
        pairing_file,
        provider,
        lockdown,
        legacy,
        deadline,
        watch_names,
        known_watch_proxies,
        stale_watch_proxy_udids,
    )
    .await
}

#[cfg(feature = "idevice-backend")]
#[allow(clippy::too_many_arguments)]
async fn poll_single_usbmuxd_device(
    device: idevice::usbmuxd::UsbmuxdDevice,
    addr: idevice::usbmuxd::UsbmuxdAddr,
    network_scope_id: Option<u32>,
    wifi_mac: Option<String>,
    auto_enable_wifi_sync: bool,
    connect_budget: Duration,
    deadline: tokio::time::Instant,
    watch_names: Arc<Mutex<BTreeMap<String, String>>>,
    known_watch_proxies: &BTreeMap<String, WatchProxyEndpoint>,
    stale_watch_proxy_udids: &BTreeSet<String>,
) -> Option<PolledIosBundle> {
    use idevice::IdeviceService;
    use idevice::lockdown::LockdownClient;
    use idevice::provider::{IdeviceProvider, TcpProvider};

    let transport = match device.connection_type {
        idevice::usbmuxd::Connection::Usb => TransportKind::UsbWired,
        idevice::usbmuxd::Connection::Network(_) => TransportKind::WifiLockdown,
        idevice::usbmuxd::Connection::Unknown(_) => return None,
    };

    let connection_type = device.connection_type.clone();
    let last_known_ip = match &connection_type {
        idevice::usbmuxd::Connection::Network(ip) if is_cacheable_lan_ip(*ip) => {
            Some(ip.to_string())
        }
        _ => None,
    };
    let udid = device.udid.clone();

    // Bound only the initial pair-record + TCP/USB Lockdown handshake by `connect_budget` so
    // unreachable dual-stack candidates fail fast while a connected endpoint retains the full
    // remaining `deadline` for `diagnostics_relay` and `companion_proxy` queries.
    let addr_for_connect = addr.clone();
    let (pairing_file, provider, mut lockdown, legacy): (
        idevice::pairing_file::PairingFile,
        Box<dyn IdeviceProvider>,
        LockdownClient,
        bool,
    ) = tokio::time::timeout(connect_budget, async move {
        let usbmux_provider = device.to_provider(addr_for_connect, IDEVICE_CONNECTION_LABEL);
        // Read existing host pair record only — never initiates interactive pairing prompts.
        let pairing_file = usbmux_provider.get_pairing_file().await.ok()?;

        // On macOS, native `/var/run/usbmuxd` rejects `MessageType: Connect` with `BadDevice` for
        // `ConnectionType: Network` devices; Wi-Fi devices must be contacted over direct local TCP
        // (preserving `InterfaceIndex` as `scope_id` for IPv6 link-local addresses). Fall back to
        // `UsbmuxdProvider` if direct TCP fails to retain compatibility with `usbmuxd2` / `netmuxd`.
        let (provider, mut lockdown): (Box<dyn IdeviceProvider>, LockdownClient) =
            match connection_type {
                idevice::usbmuxd::Connection::Usb => {
                    let lockdown = LockdownClient::connect(&usbmux_provider).await.ok()?;
                    (Box::new(usbmux_provider), lockdown)
                }
                idevice::usbmuxd::Connection::Network(ip) => {
                    let scope_id = match ip {
                        std::net::IpAddr::V6(v6) if is_ipv6_link_local(v6) => {
                            network_scope_id.filter(|&id| id > 0)
                        }
                        _ => None,
                    };
                    let tcp_provider = TcpProvider {
                        addr: ip,
                        scope_id,
                        pairing_file: pairing_file.clone(),
                        label: IDEVICE_CONNECTION_LABEL.to_string(),
                    };
                    match LockdownClient::connect(&tcp_provider).await {
                        Ok(lockdown) => (Box::new(tcp_provider), lockdown),
                        Err(_) => {
                            let lockdown = LockdownClient::connect(&usbmux_provider).await.ok()?;
                            (Box::new(usbmux_provider), lockdown)
                        }
                    }
                }
                idevice::usbmuxd::Connection::Unknown(_) => return None,
            };

        let legacy = lockdown.start_session(&pairing_file).await.ok()?;
        Some((pairing_file, provider, lockdown, legacy))
    })
    .await
    .ok()??;

    let wifi_outcome = match transport {
        TransportKind::UsbWired => {
            let current_wifi = lockdown
                .get_value(
                    Some(ENABLE_WIFI_CONNECTIONS_KEY),
                    Some(WIRELESS_LOCKDOWN_DOMAIN),
                )
                .await
                .ok()
                .and_then(|v| serde_json::to_value(&v).ok())
                .and_then(|v| parse_plist_bool(&v));

            if current_wifi == Some(true) || !auto_enable_wifi_sync {
                resolve_usb_wifi_sync_enablement(current_wifi, auto_enable_wifi_sync, || {
                    Ok::<(), ()>(())
                })
            } else {
                // Silent degradation on PasswordProtected / lock-screen rejection so USB battery
                // polling always proceeds uninterrupted.
                let set_res = lockdown
                    .set_value(
                        ENABLE_WIFI_CONNECTIONS_KEY,
                        true.into(),
                        Some(WIRELESS_LOCKDOWN_DOMAIN),
                    )
                    .await;
                resolve_usb_wifi_sync_enablement(current_wifi, auto_enable_wifi_sync, || set_res)
            }
        }
        TransportKind::WifiLockdown => WifiSyncEnablementOutcome {
            wifi_sync_enabled: true,
            wifi_sync_enable_attempted: false,
        },
        _ => return None,
    };

    query_authenticated_lockdown_bundle(
        udid,
        transport,
        wifi_mac,
        last_known_ip,
        wifi_outcome,
        &addr,
        pairing_file,
        provider,
        lockdown,
        legacy,
        deadline,
        watch_names,
        known_watch_proxies,
        stale_watch_proxy_udids,
    )
    .await
}

#[cfg(feature = "idevice-backend")]
#[allow(clippy::too_many_arguments)]
async fn query_authenticated_lockdown_bundle(
    udid: String,
    transport: TransportKind,
    wifi_mac: Option<String>,
    last_known_ip: Option<String>,
    wifi_outcome: WifiSyncEnablementOutcome,
    usbmuxd_addr: &idevice::usbmuxd::UsbmuxdAddr,
    pairing_file: idevice::pairing_file::PairingFile,
    provider: Box<dyn idevice::provider::IdeviceProvider>,
    mut lockdown: idevice::lockdown::LockdownClient,
    legacy: bool,
    deadline: tokio::time::Instant,
    watch_names: Arc<Mutex<BTreeMap<String, String>>>,
    known_watch_proxies: &BTreeMap<String, WatchProxyEndpoint>,
    stale_watch_proxy_udids: &BTreeSet<String>,
) -> Option<PolledIosBundle> {
    use idevice::IdeviceService;
    use idevice::diagnostics_relay::DiagnosticsRelayClient;

    let display_name = lockdown
        .get_value(Some("DeviceName"), None)
        .await
        .ok()
        .and_then(|v| serde_json::to_value(&v).ok())
        .and_then(|v| v.as_str().map(ToOwned::to_owned))
        .unwrap_or_default();
    let product_type = lockdown
        .get_value(Some("ProductType"), None)
        .await
        .ok()
        .and_then(|v| serde_json::to_value(&v).ok())
        .and_then(|v| v.as_str().map(ToOwned::to_owned));
    let device_class = lockdown
        .get_value(Some("DeviceClass"), None)
        .await
        .ok()
        .and_then(|v| serde_json::to_value(&v).ok())
        .and_then(|v| v.as_str().map(ToOwned::to_owned));
    let category = classify_apple_product(product_type.as_deref(), device_class.as_deref());

    let mut reading = None;
    let mut lockdown_tainted = false;

    // Bound `diagnostics_relay` so a stalled or locked-EOF service on a waking iPhone never
    // starves the `com.apple.mobile.battery` fallback or paired Apple Watch polling.
    let remaining_for_diag = deadline.saturating_duration_since(tokio::time::Instant::now());
    let diag_budget = if category == DeviceCategory::Phone {
        (remaining_for_diag / 2).min(Duration::from_millis(1_200))
    } else {
        remaining_for_diag
            .saturating_sub(Duration::from_millis(400))
            .min(Duration::from_millis(1_800))
    };
    if !diag_budget.is_zero() {
        let diag_deadline = tokio::time::Instant::now() + diag_budget;
        match tokio::time::timeout(
            diag_budget,
            lockdown.start_service(DiagnosticsRelayClient::service_name()),
        )
        .await
        {
            Ok(Ok((port, ssl))) => {
                let diag_ephemeral_budget =
                    diag_deadline.saturating_duration_since(tokio::time::Instant::now());
                if !diag_ephemeral_budget.is_zero() {
                    reading = tokio::time::timeout(diag_ephemeral_budget, async {
                        let mut stream = provider.connect(port).await.ok()?;
                        if ssl {
                            stream.start_session(&pairing_file, legacy).await.ok()?;
                        }
                        let mut diag = DiagnosticsRelayClient::from_stream(stream).await.ok()?;
                        let mut found = None;
                        if let Ok(Some(dict)) =
                            diag.ioregistry(None, Some("AppleSmartBattery"), None).await
                            && let Ok(val) = serde_json::to_value(&dict)
                        {
                            found = parse_diagnostics_battery_json(&val);
                        }
                        if found.is_none()
                            && let Ok(Some(dict)) =
                                diag.ioregistry(None, None, Some("AppleSmartBattery")).await
                            && let Ok(val) = serde_json::to_value(&dict)
                        {
                            found = parse_diagnostics_battery_json(&val);
                        }
                        if found.is_none()
                            && let Ok(Some(dict)) = diag.gasguage().await
                            && let Ok(val) = serde_json::to_value(&dict)
                        {
                            found = parse_diagnostics_battery_json(&val);
                        }
                        let _ = diag.goodbye().await;
                        found
                    })
                    .await
                    .ok()
                    .flatten();
                }
            }
            Ok(Err(_)) => {}
            Err(_) => {
                lockdown_tainted = true;
            }
        }
    }

    if reading.is_none() && !lockdown_tainted {
        let fallback_budget = deadline
            .saturating_duration_since(tokio::time::Instant::now())
            .min(Duration::from_millis(600));
        if !fallback_budget.is_zero() {
            match tokio::time::timeout(
                fallback_budget,
                lockdown.get_value(None, Some("com.apple.mobile.battery")),
            )
            .await
            {
                Ok(Ok(val)) => {
                    if let Ok(json_val) = serde_json::to_value(&val) {
                        reading = parse_lockdown_battery_json(&json_val);
                    }
                }
                Ok(Err(_)) => {}
                Err(_) => {
                    lockdown_tainted = true;
                }
            }
        }
    }

    let now_unix = unix_now();
    let ios_device = reading.map(|r| {
        build_ios_device_snapshot(&udid, &display_name, category, transport, r, now_unix)
    });

    // Bound paired Apple Watch polling to the remaining device deadline minus a safety margin
    // (capped at 3.2s) so a slow Watch relay over Wi-Fi never causes the outer per-device timeout
    // to discard an already-collected iPhone/iPad reading.
    //
    // Note: iOS `com.apple.companion_proxy` is a one-request-per-connection service — the daemon
    // closes the TCP stream immediately after serving a single `GetDeviceRegistry` or
    // `GetValueFromRegistry` command. Each command therefore opens a fresh service stream over the
    // existing Lockdown session rather than reusing a closed stream. Furthermore, while the
    // companion iPhone is locked (`PasswordProtected == true`) during DarkWake windows, iOS often
    // closes `com.apple.companion_proxy` service sockets with immediate EOF even though the
    // persistent forwarded Watch Lockdown port (`CompanionLockdownProxyPort`, learned once via
    // `StartListeningForDevices` `GizmoAttach`) continues answering `com.apple.mobile.battery`
    // directly with the host's Watch pairing record.
    const WATCH_SAFETY_MARGIN: Duration = Duration::from_millis(200);
    let watch_budget = deadline
        .saturating_duration_since(tokio::time::Instant::now())
        .saturating_sub(WATCH_SAFETY_MARGIN)
        .min(Duration::from_millis(3_200));

    let mut watches: Vec<PolledWatchReading> = Vec::new();
    let mut polled_watch_udids: BTreeSet<String> = BTreeSet::new();
    let mut learned_watch_proxies: Vec<WatchProxyEndpoint> = Vec::new();
    let mut stale_watch_proxies_out: Vec<String> = Vec::new();
    let mut companion_timed_out = false;

    if category == DeviceCategory::Phone && !watch_budget.is_zero() {
        let watch_deadline = tokio::time::Instant::now() + watch_budget;
        let mut host_proxies = select_watch_proxies_for_iphone(&udid, known_watch_proxies);
        // Reserve sufficient fallback time for direct Watch Lockdown proxy polling whenever a
        // cached proxy port exists so slow/stalled `companion_proxy` RPCs cannot starve it.
        let proxy_fallback_reserve = Duration::from_millis(1_500).min(watch_budget / 2);

        if !lockdown_tainted {
            // Reserve sufficient budget for the direct Watch Lockdown proxy fallback whenever we
            // already know a forwarded proxy port for this iPhone.
            let registry_cap = if host_proxies.is_empty() {
                Duration::from_millis(1_200)
            } else {
                Duration::from_millis(800)
            };
            let registry_budget = watch_deadline
                .saturating_duration_since(tokio::time::Instant::now())
                .saturating_sub(if host_proxies.is_empty() {
                    Duration::ZERO
                } else {
                    proxy_fallback_reserve
                })
                .min(registry_cap);

            let watch_udids = match query_companion_device_registry_bounded(
                &mut lockdown,
                &*provider,
                &pairing_file,
                legacy,
                registry_budget,
            )
            .await
            {
                CompanionRegistryOutcome::Devices(udids) => udids,
                CompanionRegistryOutcome::Unavailable => Vec::new(),
                CompanionRegistryOutcome::LockdownTainted => {
                    lockdown_tainted = true;
                    companion_timed_out = true;
                    Vec::new()
                }
            };

            let check_active = watch_udids.len() > 1;
            let mut resolved_watch_names_this_sweep: BTreeMap<String, String> = BTreeMap::new();
            for watch_udid in &watch_udids {
                if lockdown_tainted {
                    break;
                }
                let has_unpolled_proxy_fallback = host_proxies
                    .iter()
                    .any(|ep| !polled_watch_udids.contains(&ep.watch_udid));
                let active_reserve = if has_unpolled_proxy_fallback {
                    proxy_fallback_reserve
                } else {
                    Duration::ZERO
                };
                if check_active {
                    let active_budget = watch_deadline
                        .saturating_duration_since(tokio::time::Instant::now())
                        .saturating_sub(active_reserve);
                    if active_budget.is_zero() {
                        break;
                    }
                    match query_companion_proxy_value_bounded(
                        &mut lockdown,
                        &*provider,
                        &pairing_file,
                        legacy,
                        watch_udid,
                        "IsActive",
                        active_budget,
                    )
                    .await
                    {
                        CompanionQueryOutcome::Value(active_val)
                            if parse_plist_bool(&active_val) == Some(false) =>
                        {
                            continue;
                        }
                        CompanionQueryOutcome::LockdownTainted => {
                            lockdown_tainted = true;
                            companion_timed_out = true;
                            break;
                        }
                        _ => {}
                    }
                }

                let pct_budget = watch_deadline
                    .saturating_duration_since(tokio::time::Instant::now())
                    .saturating_sub(active_reserve);
                if pct_budget.is_zero() {
                    break;
                }
                let pct = match query_companion_proxy_value_bounded(
                    &mut lockdown,
                    &*provider,
                    &pairing_file,
                    legacy,
                    watch_udid,
                    "BatteryCurrentCapacity",
                    pct_budget,
                )
                .await
                {
                    CompanionQueryOutcome::Value(v) => match parse_strict_percentage(&v) {
                        Some(p) => p,
                        None => continue,
                    },
                    CompanionQueryOutcome::Unavailable => continue,
                    CompanionQueryOutcome::LockdownTainted => {
                        lockdown_tainted = true;
                        companion_timed_out = true;
                        break;
                    }
                };

                let charging_budget = watch_deadline
                    .saturating_duration_since(tokio::time::Instant::now())
                    .min(Duration::from_millis(800));
                let raw_charging = match query_companion_proxy_value_bounded(
                    &mut lockdown,
                    &*provider,
                    &pairing_file,
                    legacy,
                    watch_udid,
                    "BatteryIsCharging",
                    charging_budget,
                )
                .await
                {
                    CompanionQueryOutcome::Value(v) => parse_plist_bool(&v).unwrap_or(false),
                    CompanionQueryOutcome::Unavailable => false,
                    CompanionQueryOutcome::LockdownTainted => {
                        lockdown_tainted = true;
                        companion_timed_out = true;
                        false
                    }
                };

                let cached_name = watch_names
                    .lock()
                    .ok()
                    .and_then(|guard| guard.get(watch_udid).cloned());
                let watch_name = if let Some(name) = cached_name {
                    name
                } else if lockdown_tainted {
                    "Apple Watch".to_string()
                } else {
                    let name_budget = watch_deadline
                        .saturating_duration_since(tokio::time::Instant::now())
                        .min(Duration::from_millis(700));
                    let name_deadline = tokio::time::Instant::now() + name_budget;
                    let queried = match query_companion_proxy_value_bounded(
                        &mut lockdown,
                        &*provider,
                        &pairing_file,
                        legacy,
                        watch_udid,
                        "DeviceName",
                        name_budget,
                    )
                    .await
                    {
                        CompanionQueryOutcome::Value(j) => j
                            .as_str()
                            .map(normalize_apple_display_name)
                            .filter(|s| !s.is_empty()),
                        CompanionQueryOutcome::LockdownTainted => {
                            lockdown_tainted = true;
                            companion_timed_out = true;
                            None
                        }
                        CompanionQueryOutcome::Unavailable => None,
                    };
                    let queried = if queried.is_some() || lockdown_tainted {
                        queried
                    } else {
                        let fallback_budget = name_deadline
                            .saturating_duration_since(tokio::time::Instant::now());
                        match query_companion_proxy_value_bounded(
                            &mut lockdown,
                            &*provider,
                            &pairing_file,
                            legacy,
                            watch_udid,
                            "name",
                            fallback_budget,
                        )
                        .await
                        {
                            CompanionQueryOutcome::Value(j) => j
                                .as_str()
                                .map(normalize_apple_display_name)
                                .filter(|s| !s.is_empty()),
                            CompanionQueryOutcome::LockdownTainted => {
                                lockdown_tainted = true;
                                companion_timed_out = true;
                                None
                            }
                            CompanionQueryOutcome::Unavailable => None,
                        }
                    };
                    if let Some(ref resolved) = queried
                        && let Ok(mut guard) = watch_names.lock()
                    {
                        guard.insert(watch_udid.clone(), resolved.clone());
                    }
                    queried.unwrap_or_else(|| "Apple Watch".to_string())
                };

                resolved_watch_names_this_sweep.insert(watch_udid.clone(), watch_name.clone());
                polled_watch_udids.insert(watch_udid.clone());
                watches.push(PolledWatchReading::CompanionProxy(RawWatchReading {
                    udid: watch_udid.clone(),
                    display_name: watch_name,
                    capacity_pct: pct,
                    raw_companion_charging: raw_charging,
                    live_power_event_seen: false,
                }));
            }

            // One-time / post-reboot discovery of `CompanionLockdownProxyPort` via a brief
            // `StartListeningForDevices` burst whenever a paired Watch lacks a cached port or was
            // flagged stale. Steady-state polls skip this step with zero extra round-trips.
            if !lockdown_tainted && !watch_udids.is_empty() {
                let needed_udids: BTreeSet<String> = watch_udids
                    .iter()
                    .filter(|w_udid| {
                        stale_watch_proxy_udids.contains(*w_udid)
                            || !known_watch_proxies.get(*w_udid).is_some_and(|ep| {
                                ep.host_iphone_udid == udid && ep.lockdown_proxy_port > 0
                            })
                    })
                    .cloned()
                    .collect();
                let listen_budget = watch_deadline
                    .saturating_duration_since(tokio::time::Instant::now())
                    .min(Duration::from_millis(450));
                if !needed_udids.is_empty() && listen_budget >= Duration::from_millis(150) {
                    match discover_companion_watch_proxy_ports_bounded(
                        &mut lockdown,
                        &*provider,
                        &pairing_file,
                        legacy,
                        &needed_udids,
                        listen_budget,
                    )
                    .await
                    {
                        CompanionListenOutcome::AttachedPorts(ports) => {
                            for (w_udid, proxy_port) in ports {
                                let name = resolved_watch_names_this_sweep
                                    .get(&w_udid)
                                    .cloned()
                                    .or_else(|| {
                                        watch_names
                                            .lock()
                                            .ok()
                                            .and_then(|g| g.get(&w_udid).cloned())
                                    })
                                    .map(|n| normalize_apple_display_name(&n))
                                    .filter(|n| !n.is_empty() && n != "Apple Watch");
                                let learned = WatchProxyEndpoint {
                                    watch_udid: w_udid,
                                    host_iphone_udid: udid.clone(),
                                    lockdown_proxy_port: proxy_port,
                                    display_name: name,
                                };
                                if let Some(existing) = host_proxies
                                    .iter_mut()
                                    .find(|ep| ep.watch_udid == learned.watch_udid)
                                {
                                    existing.lockdown_proxy_port = learned.lockdown_proxy_port;
                                    if learned.display_name.is_some() {
                                        existing.display_name = learned.display_name.clone();
                                    }
                                } else {
                                    host_proxies.push(learned.clone());
                                }
                                learned_watch_proxies.push(learned);
                            }
                        }
                        CompanionListenOutcome::LockdownTainted => {
                            lockdown_tainted = true;
                            companion_timed_out = true;
                        }
                        CompanionListenOutcome::Unavailable => {}
                    }
                }
            }
        }

        // Fallback: for any known Watch hosted by this iPhone that `companion_proxy` could not
        // query (typically because locked-iPhone DarkWake closed `com.apple.companion_proxy` with
        // immediate EOF), poll watchOS `lockdownd` directly on its persisted
        // `CompanionLockdownProxyPort` using the host's existing Watch pairing record.
        for proxy_ep in host_proxies {
            if polled_watch_udids.contains(&proxy_ep.watch_udid) {
                continue;
            }
            let proxy_budget = watch_deadline.saturating_duration_since(tokio::time::Instant::now());
            if proxy_budget < Duration::from_millis(350) {
                break;
            }
            let cached_name = watch_names
                .lock()
                .ok()
                .and_then(|guard| guard.get(&proxy_ep.watch_udid).cloned());
            match poll_watch_via_lockdown_proxy_bounded(
                usbmuxd_addr,
                &*provider,
                &proxy_ep,
                cached_name,
                proxy_budget,
            )
            .await
            {
                WatchDirectProxyOutcome::Reading {
                    display_name: watch_name,
                    reading: watch_reading,
                } => {
                    if !watch_name.is_empty()
                        && watch_name != "Apple Watch"
                        && let Ok(mut guard) = watch_names.lock()
                    {
                        guard.insert(proxy_ep.watch_udid.clone(), watch_name.clone());
                    }
                    polled_watch_udids.insert(proxy_ep.watch_udid.clone());
                    watches.push(PolledWatchReading::DirectLockdown {
                        udid: proxy_ep.watch_udid,
                        display_name: watch_name,
                        reading: watch_reading,
                    });
                }
                WatchDirectProxyOutcome::PortStale => {
                    stale_watch_proxies_out.push(proxy_ep.watch_udid);
                }
                WatchDirectProxyOutcome::Unavailable => {}
            }
        }
    }

    // Only issue a graceful Lockdown StopSession when the stream was not interrupted mid-flight
    // by a `companion_proxy` or `start_service` timeout and enough deadline budget remains.
    if !companion_timed_out && !lockdown_tainted {
        let stop_budget = deadline
            .saturating_duration_since(tokio::time::Instant::now())
            .saturating_sub(Duration::from_millis(50))
            .min(Duration::from_millis(150));
        if !stop_budget.is_zero() {
            let _ = tokio::time::timeout(stop_budget, lockdown.stop_session()).await;
        }
    }

    let normalized_name = normalize_apple_display_name(&display_name);
    let normalized_display_name = if normalized_name.is_empty() {
        match category {
            DeviceCategory::Tablet => "iPad".to_string(),
            DeviceCategory::Watch => "Apple Watch".to_string(),
            _ => "iPhone".to_string(),
        }
    } else {
        normalized_name
    };

    let onboarding = IdeviceOnboardingRecord {
        udid,
        display_name: normalized_display_name,
        product_type,
        wifi_mac,
        last_known_ip,
        category,
        last_transport: transport,
        wifi_sync_enabled: wifi_outcome.wifi_sync_enabled,
        wifi_sync_enable_attempted: wifi_outcome.wifi_sync_enable_attempted,
        paired_watch_count: watches.len(),
        last_seen_unix: now_unix,
        presence: PresenceState::Online,
    };

    Some(PolledIosBundle {
        ios_device,
        watches,
        learned_watch_proxies,
        stale_watch_proxy_udids: stale_watch_proxies_out,
        onboarding,
    })
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn expires_stale_apple_watch_charging_flag_after_180_seconds() {
        let mut tracker = WatchChargingTracker::default();
        let (s1, c1) = tracker.resolve(65, true, true, 1_000);
        assert_eq!(s1, ChargingState::Charging);
        assert_eq!(c1, Some(1_000));

        let (s2, c2) = tracker.resolve(65, true, false, 1_120);
        assert_eq!(s2, ChargingState::Charging);
        assert_eq!(c2, Some(1_000));

        let (s3, _) = tracker.resolve(65, true, false, 1_185);
        assert_eq!(s3, ChargingState::Discharging);
    }

    #[test]
    fn watch_capacity_increase_renews_charging_confirmation_window() {
        let mut tracker = WatchChargingTracker::default();
        let (s1, c1) = tracker.resolve(65, true, false, 1_000);
        assert_eq!(s1, ChargingState::Charging);
        assert_eq!(c1, Some(1_000));

        // Capacity climbs from 65% to 66% at t+150s -> renews confirmation timestamp.
        let (s2, c2) = tracker.resolve(66, true, false, 1_150);
        assert_eq!(s2, ChargingState::Charging);
        assert_eq!(c2, Some(1_150));

        // Still within 180s of t=1150 at t=1320.
        let (s3, _) = tracker.resolve(66, true, false, 1_320);
        assert_eq!(s3, ChargingState::Charging);

        // Past 180s from t=1150 at t=1331 -> degrades to discharging.
        let (s4, _) = tracker.resolve(66, true, false, 1_331);
        assert_eq!(s4, ChargingState::Discharging);
    }

    #[test]
    fn watch_discharging_to_charging_transition_arms_fresh_window_without_pct_rise() {
        let mut tracker = WatchChargingTracker::default();

        // Observed worn & discharging at 80%.
        let (s0, c0) = tracker.resolve(80, false, false, 1_000);
        assert_eq!(s0, ChargingState::Discharging);
        assert_eq!(c0, None);

        // Placed on puck later at 75% (lower than prior 80%, no live power event).
        let (s1, c1) = tracker.resolve(75, true, false, 1_500);
        assert_eq!(s1, ChargingState::Charging);
        assert_eq!(c1, Some(1_500));

        // Still valid within 180s, then degrades if stuck true past 180s without % rise.
        let (s2, _) = tracker.resolve(75, true, false, 1_680);
        assert_eq!(s2, ChargingState::Charging);
        let (s3, c3) = tracker.resolve(75, true, false, 1_681);
        assert_eq!(s3, ChargingState::Discharging);
        assert_eq!(c3, Some(1_500));

        // Subsequent stuck-true polls MUST NOT falsely re-arm the expired window.
        let (s4, _) = tracker.resolve(75, true, false, 1_900);
        assert_eq!(s4, ChargingState::Discharging);

        // 100% discharging -> 100% charging -> Full, then expires after >180s.
        let mut full_tracker = WatchChargingTracker::default();
        assert_eq!(
            full_tracker.resolve(100, false, false, 2_000),
            (ChargingState::Discharging, None)
        );
        assert_eq!(
            full_tracker.resolve(100, true, false, 2_100),
            (ChargingState::Full, Some(2_100))
        );
        assert_eq!(
            full_tracker.resolve(100, true, false, 2_281),
            (ChargingState::Discharging, Some(2_100))
        );
    }

    #[test]
    fn diagnostics_parser_enforces_strict_percentage_and_voltage_bounds() {
        let valid = json!({
            "CurrentCapacity": 82,
            "Voltage": 4125,
            "IsCharging": true,
            "ExternalConnected": true,
            "FullyCharged": false
        });
        let parsed = parse_diagnostics_battery_json(&valid).unwrap();
        assert_eq!(parsed.capacity_pct, 82);
        assert_eq!(parsed.voltage_mv, Some(4125));
        assert_eq!(parsed.charging_state, ChargingState::Charging);
        assert_eq!(parsed.source_driver, "idevice::diagnostics_relay");

        let out_of_range = json!({
            "CurrentCapacity": 140,
            "Voltage": 4100
        });
        assert!(parse_diagnostics_battery_json(&out_of_range).is_none());

        let missing_capacity = json!({
            "Voltage": 4100,
            "IsCharging": false
        });
        assert!(parse_diagnostics_battery_json(&missing_capacity).is_none());

        let bogus_voltage = json!({
            "GasGauge": {
                "CurrentCapacity": 100,
                "Voltage": 999_999,
                "ExternalConnected": true,
                "FullyCharged": true
            }
        });
        let parsed_full = parse_diagnostics_battery_json(&bogus_voltage).unwrap();
        assert_eq!(parsed_full.capacity_pct, 100);
        assert_eq!(parsed_full.voltage_mv, None);
        assert_eq!(parsed_full.charging_state, ChargingState::Full);
    }

    #[test]
    fn ios_parser_requires_external_power_for_fully_charged_state() {
        // Real iPadOS/iOS `com.apple.mobile.battery` payload after unplugging at 100%:
        // the gas gauge still latches `FullyCharged = true` while `ExternalConnected = false`
        // and `BatteryIsCharging = false`. Must report `Discharging` (never `Full` / bolt badge).
        let unplugged_lockdown = json!({
            "BatteryCurrentCapacity": 100,
            "BatteryIsCharging": false,
            "ExternalChargeCapable": false,
            "ExternalConnected": false,
            "FullyCharged": true,
            "GasGaugeCapability": true,
            "HasBattery": true
        });
        let parsed_unplugged = parse_lockdown_battery_json(&unplugged_lockdown).unwrap();
        assert_eq!(parsed_unplugged.capacity_pct, 100);
        assert_eq!(parsed_unplugged.charging_state, ChargingState::Discharging);

        // `AppleSmartBattery` IORegistry payload unplugged at 100% with latched `FullyCharged`.
        let unplugged_ioreg = json!({
            "CurrentCapacity": 100,
            "Voltage": 4240,
            "IsCharging": false,
            "ExternalConnected": false,
            "FullyCharged": true
        });
        let parsed_ioreg = parse_diagnostics_battery_json(&unplugged_ioreg).unwrap();
        assert_eq!(parsed_ioreg.capacity_pct, 100);
        assert_eq!(parsed_ioreg.voltage_mv, Some(4240));
        assert_eq!(parsed_ioreg.charging_state, ChargingState::Discharging);

        // `ExternalConnected = false` without an explicit `IsCharging` key must also discharge.
        let unplugged_no_charging_key = json!({
            "CurrentCapacity": 100,
            "ExternalConnected": false,
            "FullyCharged": true
        });
        assert_eq!(
            parse_diagnostics_battery_json(&unplugged_no_charging_key)
                .unwrap()
                .charging_state,
            ChargingState::Discharging
        );

        // Without external-power confirmation (`ExternalConnected` / `IsCharging` both absent),
        // `FullyCharged = true` alone must not fabricate an external-power `Full` state.
        let ambiguous_full = json!({
            "CurrentCapacity": 100,
            "FullyCharged": true
        });
        assert_eq!(
            parse_diagnostics_battery_json(&ambiguous_full)
                .unwrap()
                .charging_state,
            ChargingState::Unknown
        );

        // Plugged-in at 100% (trickle/done) and plugged-in at 80% Charge Limit (`FullyCharged = true`)
        // both confirm external power and report `ChargingState::Full`.
        let plugged_full_100 = json!({
            "BatteryCurrentCapacity": 100,
            "BatteryIsCharging": false,
            "ExternalConnected": true,
            "FullyCharged": true
        });
        assert_eq!(
            parse_lockdown_battery_json(&plugged_full_100)
                .unwrap()
                .charging_state,
            ChargingState::Full
        );

        let plugged_charge_limit_80 = json!({
            "BatteryCurrentCapacity": 80,
            "BatteryIsCharging": false,
            "ExternalConnected": true,
            "FullyCharged": true
        });
        assert_eq!(
            parse_lockdown_battery_json(&plugged_charge_limit_80)
                .unwrap()
                .charging_state,
            ChargingState::Full
        );

        // Plugged-in at 100% while still topping off (`IsCharging = true`, `FullyCharged = false`).
        let plugged_topping_off = json!({
            "BatteryCurrentCapacity": 100,
            "BatteryIsCharging": true,
            "ExternalConnected": true,
            "FullyCharged": false
        });
        assert_eq!(
            parse_lockdown_battery_json(&plugged_topping_off)
                .unwrap()
                .charging_state,
            ChargingState::Full
        );
    }

    #[test]
    fn deduplication_prefers_usb_over_wifi_for_same_udid() {
        let items = vec![
            ("udid-1", false, "wifi"),
            ("udid-1", true, "usb"),
            ("udid-2", false, "wifi"),
        ];
        let deduped = deduplicate_by_udid_prefer_usb(items, |x| x.0, |x| x.1);
        assert_eq!(deduped.len(), 2);
        assert_eq!(deduped[0], ("udid-1", true, "usb"));
        assert_eq!(deduped[1], ("udid-2", false, "wifi"));
    }

    #[test]
    fn product_classifier_distinguishes_iphone_ipad_and_watch() {
        assert_eq!(
            classify_apple_product(Some("iPhone16,2"), None),
            DeviceCategory::Phone
        );
        assert_eq!(
            classify_apple_product(Some("iPad14,3"), None),
            DeviceCategory::Tablet
        );
        assert_eq!(
            classify_apple_product(Some("Watch7,5"), None),
            DeviceCategory::Watch
        );
    }

    #[cfg(feature = "idevice-backend")]
    #[test]
    fn offline_wifi_iphone_timeout_does_not_block_online_ipad_refresh() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();

        let results = rt.block_on(async {
            let targets = vec![
                ("offline-wifi-iphone", false),
                ("online-wifi-ipad", true),
            ];
            poll_devices_with_timeout(
                targets,
                Duration::from_millis(80),
                |(udid, online)| async move {
                    if !online {
                        // Simulates an unreachable LAN Wi-Fi iPhone hanging past the timeout.
                        std::future::pending::<Option<UnifiedDeviceSnapshot>>().await
                    } else {
                        tokio::time::sleep(Duration::from_millis(10)).await;
                        Some(build_ios_device_snapshot(
                            udid,
                            "iPad Pro",
                            DeviceCategory::Tablet,
                            TransportKind::WifiLockdown,
                            IosBatteryReading {
                                capacity_pct: 78,
                                voltage_mv: Some(3980),
                                charging_state: ChargingState::Discharging,
                                source_driver: "idevice::diagnostics_relay",
                            },
                            1_700_000_000,
                        ))
                    }
                },
            )
            .await
        });

        assert_eq!(results.len(), 1);
        assert_eq!(results[0].id, "idevice:ios:online-wifi-ipad");
        assert_eq!(results[0].capacity_pct, 78);
        assert_eq!(results[0].category, DeviceCategory::Tablet);
        assert_eq!(IDEVICE_PER_DEVICE_TIMEOUT_SECS, 4);
    }

    #[test]
    fn usb_wifi_sync_enablement_covers_already_enabled_disabled_success_and_lockscreen_reject() {
        // 1) Already enabled -> no redundant Lockdown write.
        let mut writes = 0usize;
        let already = resolve_usb_wifi_sync_enablement(Some(true), true, || {
            writes += 1;
            Ok::<(), &str>(())
        });
        assert_eq!(
            already,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
            }
        );
        assert_eq!(writes, 0);

        // 2) Auto-enable toggle off -> skips write even when disabled on device.
        let skipped = resolve_usb_wifi_sync_enablement(Some(false), false, || {
            writes += 1;
            Ok::<(), &str>(())
        });
        assert_eq!(
            skipped,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: false,
                wifi_sync_enable_attempted: false,
            }
        );
        assert_eq!(writes, 0);

        // 3) Auto-enable on and unset/false -> performs Lockdown SetValue and succeeds.
        let enabled = resolve_usb_wifi_sync_enablement(None, true, || {
            writes += 1;
            Ok::<(), &str>(())
        });
        assert_eq!(
            enabled,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: true,
            }
        );
        assert_eq!(writes, 1);

        // 4) Auto-enable on, device locked (`PasswordProtected`) -> silent degradation.
        let rejected = resolve_usb_wifi_sync_enablement(Some(false), true, || {
            writes += 1;
            Err("PasswordProtected")
        });
        assert_eq!(
            rejected,
            WifiSyncEnablementOutcome {
                wifi_sync_enabled: false,
                wifi_sync_enable_attempted: true,
            }
        );
        assert_eq!(writes, 2);
    }

    #[test]
    fn idevice_status_response_serializes_expected_camel_case_wire_schema() {
        let resp = IdeviceStatusResponse {
            status: "ok".to_string(),
            auto_enable_ios_wifi_sync: true,
            devices: vec![IdeviceOnboardingRecord {
                udid: "00008110-test".to_string(),
                display_name: "Test iPhone".to_string(),
                product_type: Some("iPhone14,3".to_string()),
                wifi_mac: None,
                last_known_ip: None,
                category: DeviceCategory::Phone,
                last_transport: TransportKind::UsbWired,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: true,
                paired_watch_count: 1,
                last_seen_unix: 1_797_930_000,
                presence: PresenceState::Online,
            }],
        };

        let val = serde_json::to_value(&resp).unwrap();
        assert_eq!(val["status"], "ok");
        assert_eq!(val["autoEnableIosWifiSync"], true);
        assert_eq!(val["devices"][0]["udid"], "00008110-test");
        assert_eq!(val["devices"][0]["displayName"], "Test iPhone");
        assert_eq!(val["devices"][0]["productType"], "iPhone14,3");
        assert_eq!(val["devices"][0]["category"], "phone");
        assert_eq!(val["devices"][0]["lastTransport"], "usb_wired");
        assert_eq!(val["devices"][0]["wifiSyncEnabled"], true);
        assert_eq!(val["devices"][0]["wifiSyncEnableAttempted"], true);
        assert_eq!(val["devices"][0]["pairedWatchCount"], 1);
        assert_eq!(val["devices"][0]["lastSeenUnix"], 1_797_930_000);
        assert_eq!(val["devices"][0]["presence"], "online");
    }

    #[cfg(feature = "idevice-backend")]
    #[test]
    fn idevice_worker_spawns_wakes_and_shuts_down_gracefully() {
        let called = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let called_clone = Arc::clone(&called);
        let mut handle = spawn_idevice_worker(
            IdeviceWorkerConfig {
                poll_interval: Duration::from_secs(60),
                per_device_timeout: Duration::from_millis(200),
                cache_path: None,
                auto_enable_wifi_sync: true,
            },
            Arc::new(move |_devices| {
                called_clone.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            }),
        )
        .unwrap();

        assert!(handle.auto_enable_wifi_sync());
        handle.set_auto_enable_wifi_sync(false);
        assert!(!handle.auto_enable_wifi_sync());
        handle.trigger_refresh();
        handle.shutdown();
    }

    #[test]
    fn ipv6_link_local_detector_matches_fe80_slash_10_only() {
        use std::net::Ipv6Addr;

        assert!(is_ipv6_link_local(
            "fe80::c22c:5cff:fe06:88d6".parse::<Ipv6Addr>().unwrap()
        ));
        assert!(is_ipv6_link_local("febf::1".parse::<Ipv6Addr>().unwrap()));
        assert!(!is_ipv6_link_local("fec0::1".parse::<Ipv6Addr>().unwrap()));
        assert!(!is_ipv6_link_local("fd7a::1".parse::<Ipv6Addr>().unwrap()));
        assert!(!is_ipv6_link_local("::1".parse::<Ipv6Addr>().unwrap()));
    }

    #[test]
    fn group_usbmuxd_candidates_prefers_usb_exclusively_and_orders_network_ipv4_first() {
        let items = vec![
            ("udid-usb", 3u8, "wifi-v6-ll"),
            ("udid-usb", 0u8, "usb"),
            ("udid-usb", 1u8, "wifi-v4"),
            ("udid-wifi", 3u8, "wifi-v6-ll"),
            ("udid-wifi", 2u8, "wifi-v6-global"),
            ("udid-wifi", 1u8, "wifi-v4"),
        ];

        let grouped = group_usbmuxd_candidates_by_udid(items, |x| x.0, |x| x.1);
        assert_eq!(grouped.len(), 2);

        let usb_group = grouped
            .iter()
            .find(|g| g.first().is_some_and(|x| x.0 == "udid-usb"))
            .unwrap();
        assert_eq!(usb_group.len(), 1);
        assert_eq!(usb_group[0].2, "usb");

        let wifi_group = grouped
            .iter()
            .find(|g| g.first().is_some_and(|x| x.0 == "udid-wifi"))
            .unwrap();
        let order: Vec<&str> = wifi_group.iter().map(|x| x.2).collect();
        assert_eq!(order, vec!["wifi-v4", "wifi-v6-global", "wifi-v6-ll"]);
    }

    #[test]
    fn parses_macos_usbmuxd_list_devices_interface_index_scopes() {
        let xml = r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>DeviceList</key>
  <array>
    <dict>
      <key>DeviceID</key>
      <integer>1</integer>
      <key>MessageType</key>
      <string>Attached</string>
      <key>Properties</key>
      <dict>
        <key>ConnectionType</key>
        <string>USB</string>
        <key>SerialNumber</key>
        <string>00008110-USB</string>
      </dict>
    </dict>
    <dict>
      <key>Properties</key>
      <dict>
        <key>ConnectionType</key>
        <string>Network</string>
        <key>InterfaceIndex</key>
        <integer>16</integer>
        <key>DeviceID</key>
        <integer>7</integer>
        <key>SerialNumber</key>
        <string>00008110-WIFI-V6</string>
      </dict>
      <key>DeviceID</key>
      <integer>7</integer>
    </dict>
    <dict>
      <key>DeviceID</key>
      <integer>9</integer>
      <key>Properties</key>
      <dict>
        <key>ConnectionType</key>
        <string>Network</string>
        <key>InterfaceIndex</key>
        <integer>0</integer>
      </dict>
    </dict>
  </array>
</dict>
</plist>"#;

        let scopes = parse_usbmuxd_list_devices_scopes(xml);
        assert_eq!(scopes.len(), 1);
        assert_eq!(scopes.get(&7), Some(&16));
        assert!(!scopes.contains_key(&1));
        assert!(!scopes.contains_key(&9));

        // Malformed / truncated XML and consecutive unrelated keys degrade cleanly without panic.
        assert!(parse_usbmuxd_list_devices_scopes("<plist><dict><key>DeviceList").is_empty());
        assert!(
            parse_usbmuxd_list_devices_scopes(
                "<plist><dict><key>DeviceList</key><key>Other</key><array><dict><key>DeviceID</key><integer>5</integer><key>InterfaceIndex</key><integer>16</integer></dict></array></dict></plist>"
            )
            .is_empty()
        );
    }

    #[test]
    fn diagnostics_parser_preserves_top_level_charging_and_voltage_when_battery_data_nested() {
        // Real iOS `AppleSmartBattery` IORegistry payloads expose top-level `CurrentCapacity`,
        // `IsCharging`, `ExternalConnected`, `FullyCharged`, and `Voltage`, plus a nested
        // `BatteryData` sub-dictionary that also contains `CurrentCapacity` without `IsCharging`
        // or `Voltage`. The parser MUST keep top-level fields instead of descending into
        // `BatteryData`.
        let payload = json!({
            "CurrentCapacity": 73,
            "IsCharging": false,
            "ExternalConnected": false,
            "FullyCharged": false,
            "Voltage": 3984,
            "BatteryData": {
                "CurrentCapacity": 73,
                "FullyCharged": false
            }
        });
        let parsed = parse_diagnostics_battery_json(&payload).unwrap();
        assert_eq!(parsed.capacity_pct, 73);
        assert_eq!(parsed.voltage_mv, Some(3984));
        assert_eq!(parsed.charging_state, ChargingState::Discharging);
        assert_eq!(parsed.source_driver, "idevice::diagnostics_relay");
    }

    #[test]
    fn normalizes_non_breaking_space_in_watch_and_ios_display_names() {
        let mut tracker = WatchChargingTracker::default();
        let watch = build_watch_device_snapshot(
            &RawWatchReading {
                udid: "00008301-watch".to_string(),
                display_name: "鏡妖的Apple\u{00A0}Watch".to_string(),
                capacity_pct: 93,
                raw_companion_charging: false,
                live_power_event_seen: false,
            },
            &mut tracker,
            1_798_181_000,
        );
        assert_eq!(watch.display_name, "鏡妖的Apple Watch");

        let ios = build_ios_device_snapshot(
            "00008110-ios",
            "  User's\u{00A0}iPad Air  ",
            DeviceCategory::Tablet,
            TransportKind::WifiLockdown,
            IosBatteryReading {
                capacity_pct: 92,
                voltage_mv: Some(4071),
                charging_state: ChargingState::Discharging,
                source_driver: "idevice::diagnostics_relay",
            },
            1_798_181_000,
        );
        assert_eq!(ios.display_name, "User's iPad Air");
    }

    #[test]
    fn detects_usbmuxd_attached_events_only() {
        let attached = r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>DeviceID</key><integer>17</integer><key>MessageType</key><string>Attached</string></dict></plist>"#;
        let detached = r#"<plist version="1.0"><dict><key>DeviceID</key><integer>17</integer><key>MessageType</key><string>Detached</string></dict></plist>"#;
        let result = r#"<plist version="1.0"><dict><key>MessageType</key><string>Result</string><key>Number</key><integer>0</integer></dict></plist>"#;
        assert!(is_usbmuxd_attached_event_xml(attached));
        assert!(!is_usbmuxd_attached_event_xml(detached));
        assert!(!is_usbmuxd_attached_event_xml(result));
        assert!(!is_usbmuxd_attached_event_xml("<plist><dict><key>MessageType"));
    }

    #[test]
    fn candidate_connect_budget_caps_multi_candidate_handshake_without_starving_single_candidate() {
        assert_eq!(
            resolve_candidate_connect_budget(Duration::from_secs(4), 1),
            Duration::from_secs(4)
        );
        assert_eq!(
            resolve_candidate_connect_budget(Duration::from_secs(4), 2),
            Duration::from_millis(1_500)
        );
        assert_eq!(
            resolve_candidate_connect_budget(Duration::from_secs(4), 4),
            Duration::from_secs(1)
        );
        assert_eq!(
            resolve_candidate_connect_budget(Duration::from_millis(900), 2),
            Duration::from_millis(450)
        );
    }

    #[test]
    fn parses_usbmuxd_list_devices_metadata_scopes_and_wifi_macs() {
        let xml = r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>DeviceList</key>
  <array>
    <dict>
      <key>DeviceID</key>
      <integer>109</integer>
      <key>Properties</key>
      <dict>
        <key>ConnectionType</key>
        <string>Network</string>
        <key>EscapedFullServiceName</key>
        <string>AA:E4:F2:B5:32:9E@fe80::a8e4:f2ff:feb5:329e-supportsRP-26._apple-mobdev2._tcp.local.</string>
        <key>InterfaceIndex</key>
        <integer>16</integer>
        <key>SerialNumber</key>
        <string>00008110-001C5D9C0A46801E</string>
      </dict>
    </dict>
    <dict>
      <key>DeviceID</key>
      <integer>12</integer>
      <key>Properties</key>
      <dict>
        <key>ConnectionType</key>
        <string>USB</string>
        <key>SerialNumber</key>
        <string>00008103-001E193214D0801E</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>"#;

        let meta = parse_usbmuxd_list_devices_metadata(xml);
        assert_eq!(meta.scopes.get(&109), Some(&16));
        assert_eq!(
            meta.wifi_macs_by_device_id.get(&109).map(String::as_str),
            Some("aa:e4:f2:b5:32:9e")
        );
        assert_eq!(
            meta.wifi_macs_by_udid
                .get("00008110-001C5D9C0A46801E")
                .map(String::as_str),
            Some("aa:e4:f2:b5:32:9e")
        );
        assert!(!meta.wifi_macs_by_device_id.contains_key(&12));
    }

    #[test]
    fn resolves_bonjour_candidate_udids_across_mac_and_metadata_tiers() {
        let records = vec![
            IdeviceOnboardingRecord {
                udid: "00008110-iphone".to_string(),
                display_name: "鏡妖的iPhone".to_string(),
                product_type: Some("iPhone14,3".to_string()),
                wifi_mac: Some("aa:e4:f2:b5:32:9e".to_string()),
                last_known_ip: Some("192.168.118.5".to_string()),
                category: DeviceCategory::Phone,
                last_transport: TransportKind::WifiLockdown,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
                paired_watch_count: 1,
                last_seen_unix: 1_000,
                presence: PresenceState::Online,
            },
            IdeviceOnboardingRecord {
                udid: "00008103-ipad-air".to_string(),
                display_name: "鏡妖的iPad Air".to_string(),
                product_type: Some("iPad13,16".to_string()),
                wifi_mac: None,
                last_known_ip: None,
                category: DeviceCategory::Tablet,
                last_transport: TransportKind::WifiLockdown,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
                paired_watch_count: 0,
                last_seen_unix: 900,
                presence: PresenceState::Asleep,
            },
            IdeviceOnboardingRecord {
                udid: "00008120-ipad-pro".to_string(),
                display_name: "Studio iPad".to_string(),
                product_type: Some("iPad14,3".to_string()),
                wifi_mac: None,
                last_known_ip: None,
                category: DeviceCategory::Tablet,
                last_transport: TransportKind::WifiLockdown,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
                paired_watch_count: 0,
                last_seen_unix: 800,
                presence: PresenceState::Asleep,
            },
        ];

        let mut already_polled = BTreeSet::new();
        already_polled.insert("00008110-iphone".to_string());

        // Legacy cache entry without `wifi_mac` matches exact `(DeviceName, ProductType)` first
        // even when the device reports a non-breaking space in `DeviceName`, and excludes iPhone.
        let ipad_ranked = resolve_candidate_udids_for_bonjour(
            Some("b6:48:27:ca:73:f8"),
            Some("鏡妖的iPad\u{00A0}Air"),
            Some("iPad13,16"),
            &records,
            &already_polled,
        );
        assert_eq!(
            ipad_ranked,
            vec![
                "00008103-ipad-air".to_string(),
                "00008120-ipad-pro".to_string()
            ]
        );

        // Exact MAC match takes Tier 1 precedence over metadata.
        let mac_ranked = resolve_candidate_udids_for_bonjour(
            Some("AA:E4:F2:B5:32:9E"),
            None,
            None,
            &records,
            &BTreeSet::new(),
        );
        assert_eq!(mac_ranked, vec!["00008110-iphone".to_string()]);
    }

    #[test]
    fn filters_unpolled_bonjour_endpoints_and_keeps_locked_ipad_only() {
        use std::net::{Ipv4Addr, Ipv6Addr};

        let iphone_v4 = IpAddr::V4(Ipv4Addr::new(192, 168, 118, 5));
        let iphone_v6 = IpAddr::V6("fe80::3:adf7:3543:1207".parse::<Ipv6Addr>().unwrap());
        let ipad_v4 = IpAddr::V4(Ipv4Addr::new(192, 168, 118, 90));
        let ipad_v6 = IpAddr::V6("fe80::8ab:df6d:23dc:43ef".parse::<Ipv6Addr>().unwrap());

        let endpoints = vec![
            BonjourMobileEndpoint {
                service_name: "aa:e4:f2:b5:32:9e@fe80::1".to_string(),
                wifi_mac: Some("aa:e4:f2:b5:32:9e".to_string()),
                interface_index: 16,
                addresses: vec![iphone_v4, iphone_v6],
            },
            BonjourMobileEndpoint {
                service_name: "b6:48:27:ca:73:f8@fe80::2".to_string(),
                wifi_mac: Some("b6:48:27:ca:73:f8".to_string()),
                interface_index: 16,
                addresses: vec![ipad_v6],
            },
            BonjourMobileEndpoint {
                service_name: "b6:48:27:ca:73:f8@fe80::2".to_string(),
                wifi_mac: Some("B6:48:27:CA:73:F8".to_string()),
                interface_index: 0,
                addresses: vec![ipad_v4],
            },
        ];

        let mut usbmuxd_ips = BTreeSet::new();
        usbmuxd_ips.insert(iphone_v6);
        let mut usbmuxd_macs = BTreeSet::new();
        usbmuxd_macs.insert("aa:e4:f2:b5:32:9e".to_string());
        let mut usbmuxd_udids = BTreeSet::new();
        usbmuxd_udids.insert("00008110-iphone".to_string());

        let filtered = filter_unpolled_bonjour_endpoints(
            endpoints,
            &usbmuxd_ips,
            &usbmuxd_macs,
            &usbmuxd_udids,
            &BTreeMap::new(),
        );

        assert_eq!(filtered.len(), 1);
        assert_eq!(filtered[0].wifi_mac.as_deref(), Some("b6:48:27:ca:73:f8"));
        assert_eq!(filtered[0].interface_index, 16);
        assert_eq!(filtered[0].addresses, vec![ipad_v4, ipad_v6]);
    }

    #[test]
    fn parses_companion_gizmo_attach_event_and_rejects_invalid_or_unrelated_events() {
        let attach = json!({
            "Command": "GizmoAttach",
            "GizmoUDIDKey": "00008301-188CDD80260B402E",
            "CompanionLockdownProxyPort": 63650
        });
        assert_eq!(
            parse_companion_gizmo_attach_event(&attach),
            Some(("00008301-188CDD80260B402E".to_string(), 63_650))
        );

        let paired = json!({
            "Command": "GizmoPaired",
            "GizmoUDIDKey": "00008301-188CDD80260B402E"
        });
        assert_eq!(parse_companion_gizmo_attach_event(&paired), None);

        let zero_port = json!({
            "Command": "GizmoAttach",
            "GizmoUDIDKey": "00008301-188CDD80260B402E",
            "CompanionLockdownProxyPort": 0
        });
        assert_eq!(parse_companion_gizmo_attach_event(&zero_port), None);

        let overflow_port = json!({
            "Command": "GizmoAttach",
            "GizmoUDIDKey": "00008301-188CDD80260B402E",
            "CompanionLockdownProxyPort": 70000
        });
        assert_eq!(parse_companion_gizmo_attach_event(&overflow_port), None);
    }

    #[test]
    fn selects_watch_proxies_for_matching_iphone_and_builds_lockdown_watch_snapshot() {
        let mut proxies = BTreeMap::new();
        proxies.insert(
            "00008301-watch-a".to_string(),
            WatchProxyEndpoint {
                watch_udid: "00008301-watch-a".to_string(),
                host_iphone_udid: "00008110-iphone-a".to_string(),
                lockdown_proxy_port: 63_650,
                display_name: Some("鏡妖的Apple\u{00A0}Watch".to_string()),
            },
        );
        proxies.insert(
            "00008301-watch-b".to_string(),
            WatchProxyEndpoint {
                watch_udid: "00008301-watch-b".to_string(),
                host_iphone_udid: "00008110-iphone-b".to_string(),
                lockdown_proxy_port: 63_651,
                display_name: None,
            },
        );

        let selected = select_watch_proxies_for_iphone("00008110-iphone-a", &proxies);
        assert_eq!(selected.len(), 1);
        assert_eq!(selected[0].watch_udid, "00008301-watch-a");
        assert_eq!(selected[0].lockdown_proxy_port, 63_650);

        let mut tracker = WatchChargingTracker::default();
        let charging_snap = build_watch_lockdown_device_snapshot(
            "00008301-watch-a",
            "鏡妖的Apple\u{00A0}Watch",
            IosBatteryReading {
                capacity_pct: 86,
                voltage_mv: None,
                charging_state: ChargingState::Charging,
                source_driver: "idevice::lockdown",
            },
            &mut tracker,
            1_000,
        );
        assert_eq!(charging_snap.id, "idevice:watch:00008301-watch-a");
        assert_eq!(charging_snap.display_name, "鏡妖的Apple Watch");
        assert_eq!(charging_snap.category, DeviceCategory::Watch);
        assert_eq!(charging_snap.transport, TransportKind::WifiCompanion);
        assert_eq!(charging_snap.source_driver, "idevice::companion_lockdown");
        assert_eq!(charging_snap.capacity_pct, 86);
        assert_eq!(charging_snap.charging_state, ChargingState::Charging);
        assert_eq!(charging_snap.charging_confirmed_at_unix, Some(1_000));

        // Direct watchOS Lockdown reporting `Charging` past 180s renews confirmation rather than
        // expiring like iPhone's stale `companion_proxy` cache.
        let still_charging = build_watch_lockdown_device_snapshot(
            "00008301-watch-a",
            "鏡妖的Apple Watch",
            IosBatteryReading {
                capacity_pct: 86,
                voltage_mv: None,
                charging_state: ChargingState::Charging,
                source_driver: "idevice::lockdown",
            },
            &mut tracker,
            1_250,
        );
        assert_eq!(still_charging.charging_state, ChargingState::Charging);
        assert_eq!(still_charging.charging_confirmed_at_unix, Some(1_250));

        // Removing from charger immediately transitions to Discharging.
        let discharging = build_watch_lockdown_device_snapshot(
            "00008301-watch-a",
            "",
            IosBatteryReading {
                capacity_pct: 86,
                voltage_mv: None,
                charging_state: ChargingState::Discharging,
                source_driver: "idevice::lockdown",
            },
            &mut tracker,
            1_300,
        );
        assert_eq!(discharging.display_name, "Apple Watch");
        assert_eq!(discharging.charging_state, ChargingState::Discharging);
        assert_eq!(discharging.charging_confirmed_at_unix, None);
    }

    #[test]
    fn validates_cacheable_lan_ips_and_rejects_link_local_or_loopback() {
        assert!(is_cacheable_lan_ip("192.168.118.90".parse().unwrap()));
        assert!(is_cacheable_lan_ip("10.0.0.42".parse().unwrap()));
        assert!(is_cacheable_lan_ip("fd00::1234".parse().unwrap()));

        assert!(!is_cacheable_lan_ip("127.0.0.1".parse().unwrap()));
        assert!(!is_cacheable_lan_ip("0.0.0.0".parse().unwrap()));
        assert!(!is_cacheable_lan_ip("169.254.10.20".parse().unwrap()));
        assert!(!is_cacheable_lan_ip("255.255.255.255".parse().unwrap()));
        assert!(!is_cacheable_lan_ip("224.0.0.251".parse().unwrap()));
        assert!(!is_cacheable_lan_ip("fe80::b448:27ff:feca:73f8".parse().unwrap()));
        assert!(!is_cacheable_lan_ip("::1".parse().unwrap()));
    }

    #[test]
    fn selects_cached_ip_fallback_targets_and_enforces_exponential_backoff() {
        let now = 50_000u64;
        let mut onboarding = BTreeMap::new();
        onboarding.insert(
            "00008103-ipad".to_string(),
            IdeviceOnboardingRecord {
                udid: "00008103-ipad".to_string(),
                display_name: "iPad Air".to_string(),
                product_type: Some("iPad13,16".to_string()),
                wifi_mac: Some("b6:48:27:ca:73:f8".to_string()),
                last_known_ip: Some("192.168.118.90".to_string()),
                category: DeviceCategory::Tablet,
                last_transport: TransportKind::WifiLockdown,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
                paired_watch_count: 0,
                last_seen_unix: now - 180,
                presence: PresenceState::Asleep,
            },
        );
        onboarding.insert(
            "00008110-iphone".to_string(),
            IdeviceOnboardingRecord {
                udid: "00008110-iphone".to_string(),
                display_name: "iPhone".to_string(),
                product_type: Some("iPhone14,3".to_string()),
                wifi_mac: Some("aa:e4:f2:b5:32:9e".to_string()),
                last_known_ip: Some("192.168.118.5".to_string()),
                category: DeviceCategory::Phone,
                last_transport: TransportKind::WifiLockdown,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
                paired_watch_count: 1,
                last_seen_unix: now - 60,
                presence: PresenceState::Online,
            },
        );
        onboarding.insert(
            "00008199-stale".to_string(),
            IdeviceOnboardingRecord {
                udid: "00008199-stale".to_string(),
                display_name: "Old iPad".to_string(),
                product_type: None,
                wifi_mac: None,
                last_known_ip: Some("192.168.118.99".to_string()),
                category: DeviceCategory::Tablet,
                last_transport: TransportKind::WifiLockdown,
                wifi_sync_enabled: true,
                wifi_sync_enable_attempted: false,
                paired_watch_count: 0,
                last_seen_unix: 100, // > 6h stale
                presence: PresenceState::Offline,
            },
        );

        let mut covered_udids = BTreeSet::new();
        covered_udids.insert("00008110-iphone".to_string());
        let covered_ips = BTreeSet::new();
        let mut backoff = BTreeMap::new();

        // Only the unpolled non-stale iPad is selected.
        let targets = select_cached_ip_fallback_targets(
            &onboarding,
            &covered_udids,
            &covered_ips,
            &backoff,
            now,
        );
        assert_eq!(targets.len(), 1);
        assert_eq!(targets[0].udid, "00008103-ipad");
        assert_eq!(targets[0].ip, "192.168.118.90".parse::<IpAddr>().unwrap());

        // 1st failure has 0s cooldown (allows immediate next-sweep retry).
        record_cached_ip_failure(&mut backoff, "00008103-ipad".to_string(), now);
        assert_eq!(backoff["00008103-ipad"].consecutive_failures, 1);
        assert_eq!(backoff["00008103-ipad"].next_retry_unix, now);
        assert_eq!(
            select_cached_ip_fallback_targets(
                &onboarding,
                &covered_udids,
                &covered_ips,
                &backoff,
                now,
            )
            .len(),
            1
        );

        // 2nd failure triggers 120s cooldown.
        record_cached_ip_failure(&mut backoff, "00008103-ipad".to_string(), now + 60);
        assert_eq!(backoff["00008103-ipad"].consecutive_failures, 2);
        assert_eq!(backoff["00008103-ipad"].next_retry_unix, now + 180);
        assert!(
            select_cached_ip_fallback_targets(
                &onboarding,
                &covered_udids,
                &covered_ips,
                &backoff,
                now + 120,
            )
            .is_empty()
        );
        assert_eq!(
            select_cached_ip_fallback_targets(
                &onboarding,
                &covered_udids,
                &covered_ips,
                &backoff,
                now + 180,
            )
            .len(),
            1
        );

        // 3rd -> 300s, 4th -> 600s cap.
        record_cached_ip_failure(&mut backoff, "00008103-ipad".to_string(), now + 180);
        assert_eq!(backoff["00008103-ipad"].next_retry_unix, now + 480);
        record_cached_ip_failure(&mut backoff, "00008103-ipad".to_string(), now + 480);
        assert_eq!(backoff["00008103-ipad"].next_retry_unix, now + 1_080);
    }
}
