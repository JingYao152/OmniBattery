//! Wired USB-C charging companion pairing, single-card snapshot fold-in helpers, and post-unplug
//! receiver cache synchronization.
//!
//! # Thread-Safety & Determinism
//! All functions in this module are pure deterministic transformations over caller-owned slices and
//! `BTreeMap` caches with zero global mutable state or OS thread affinity assumptions.

use std::collections::{BTreeMap, BTreeSet};

use hub_core_fork::cable::{
    family_of_live, is_wired_cable_device, is_wireless_receiver_device, matching_dongle_pids,
};
use hub_core_fork::device::LogicalDevice;
use hub_core_fork::poller::CachedDeviceReading;
use hub_core_fork::DriverRegistry;

use crate::custom_profiles::CustomProfileRule;
use crate::device_naming::{extract_model_hints_from_cache, resolve_hid_model_name};
use crate::hid_cache::{HidCacheStore, PersistedHidEntry};
use crate::snapshot::{ChargingState, PresenceState, TransportKind, UnifiedDeviceSnapshot};
use crate::{classify_hid_driver, hid_device_key, unix_now};

/// Resolves `wired_index -> dongle_index` pairings across currently connected `vendor_devices`.
///
/// Pairing proceeds in three deterministic tiers:
/// 1. **Explicit PID Pairs (`KNOWN_CABLE_PAIRS`)**: Matches `(vendor_id, wired_pid)` against
///    candidate `dongle_pid`s (such as `0x3554:0xF506` `VGN F1 PRO MAX` -> `0xF503` 1K or `0xF505`
///    4K receiver), preferring sleeping/idle receivers first.
/// 2. **Model-Specific `Family` Matches**: Pairs explicit wired entries (`cable == Some(true)`)
///    with an unambiguous wireless partner sharing the same model `Family::key` (`family:*`,
///    `razer:*`, `glorious:*`), excluding multi-device hubs such as `ASUS ROG OMNI receiver`.
/// 3. **Same-Driver-on-Cable Handoff**: For vendor-wide families where both dongle and USB-C cable
///    speak the same protocol (`Family { cable: None, companion: false }`, e.g. `kysona:3554`),
///    pairs a single non-receiver charging/wired endpoint with a single receiver in that family
///    **only** when the receiver is not actively awake and discharging another peripheral.
pub(crate) fn resolve_wired_to_dongle_pairs(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
) -> BTreeMap<usize, usize> {
    struct NodeMeta {
        driver_id: Option<String>,
        family: Option<hub_core_fork::cable::Family>,
        is_wired: bool,
        is_receiver: bool,
        actively_awake_discharging: bool,
        actively_charging: bool,
    }

    let metas: Vec<NodeMeta> = vendor_devices
        .iter()
        .map(|dev| {
            let key = hid_device_key(dev);
            let (_, source_driver) = classify_hid_driver(dev);
            let driver_id = source_driver
                .strip_prefix("hub_core::")
                .filter(|d| *d != "generic")
                .map(ToOwned::to_owned);
            let family = family_of_live(dev, driver_id.as_deref());
            let is_wired = is_wired_cable_device(dev, driver_id.as_deref());
            let is_receiver = is_wireless_receiver_device(dev, driver_id.as_deref());
            let cached = cached_readings.get(&key);
            let actively_awake_discharging = cached.is_some_and(|c| {
                c.is_online
                    && !c.is_asleep
                    && c.last_reading.is_some_and(|r| r.charging != Some(true))
            });
            let actively_charging = cached.is_some_and(|c| {
                c.is_online
                    && !c.is_asleep
                    && c.last_reading.is_some_and(|r| r.charging == Some(true))
            });
            NodeMeta {
                driver_id,
                family,
                is_wired,
                is_receiver,
                actively_awake_discharging,
                actively_charging,
            }
        })
        .collect();

    let mut wired_to_dongle: BTreeMap<usize, usize> = BTreeMap::new();
    let mut claimed_dongles: BTreeSet<usize> = BTreeSet::new();

    // Tier 1: Explicit KNOWN_CABLE_PAIRS.
    for (w_idx, w_dev) in vendor_devices.iter().enumerate() {
        let candidate_pids: Vec<u16> =
            matching_dongle_pids(w_dev.vendor_id, w_dev.product_id).collect();
        if candidate_pids.is_empty()
            || wired_to_dongle.contains_key(&w_idx)
            || claimed_dongles.contains(&w_idx)
        {
            continue;
        }
        let candidates: Vec<usize> = vendor_devices
            .iter()
            .enumerate()
            .filter(|&(d_idx, d_dev)| {
                d_idx != w_idx
                    && !claimed_dongles.contains(&d_idx)
                    && !wired_to_dongle.contains_key(&d_idx)
                    && d_dev.vendor_id == w_dev.vendor_id
                    && candidate_pids.contains(&d_dev.product_id)
            })
            .map(|(d_idx, _)| d_idx)
            .collect();

        let chosen = candidates
            .iter()
            .copied()
            .find(|&d_idx| !metas[d_idx].actively_awake_discharging)
            .or_else(|| (candidates.len() == 1).then(|| candidates[0]));

        if let Some(d_idx) = chosen {
            wired_to_dongle.insert(w_idx, d_idx);
            claimed_dongles.insert(d_idx);
        }
    }

    // Tier 2: Model-specific Family with explicit cable == Some(true).
    for (w_idx, meta) in metas.iter().enumerate() {
        if wired_to_dongle.contains_key(&w_idx) || claimed_dongles.contains(&w_idx) {
            continue;
        }
        let Some(w_fam) = meta.family.as_ref().filter(|f| {
            !f.companion
                && f.cable == Some(true)
                && f.key != "family:ASUS ROG OMNI receiver"
                && (f.key.starts_with("family:")
                    || f.key.starts_with("razer:")
                    || f.key.starts_with("glorious:"))
        }) else {
            continue;
        };

        let candidates: Vec<usize> = metas
            .iter()
            .enumerate()
            .filter(|&(d_idx, d_meta)| {
                d_idx != w_idx
                    && !claimed_dongles.contains(&d_idx)
                    && !wired_to_dongle.contains_key(&d_idx)
                    && d_meta.family.as_ref().is_some_and(|df| {
                        !df.companion && df.cable != Some(true) && df.key == w_fam.key
                    })
            })
            .map(|(d_idx, _)| d_idx)
            .collect();

        let chosen = candidates
            .iter()
            .copied()
            .find(|&d_idx| !metas[d_idx].actively_awake_discharging)
            .or_else(|| (candidates.len() == 1).then(|| candidates[0]));

        if let Some(d_idx) = chosen {
            wired_to_dongle.insert(w_idx, d_idx);
            claimed_dongles.insert(d_idx);
        }
    }

    // Tier 3: Same-driver-on-cable handoff (e.g. "kysona:3554") when a single sleeping/idle
    // receiver coexists with a single charging/wired non-receiver in the same driver+vendor family.
    let mut family_keys: BTreeSet<String> = BTreeSet::new();
    for meta in &metas {
        if let Some(fam) = meta
            .family
            .as_ref()
            .filter(|f| !f.companion && f.cable.is_none() && meta.driver_id.is_some())
        {
            family_keys.insert(fam.key.clone());
        }
    }

    for fam_key in family_keys {
        let receivers: Vec<usize> = metas
            .iter()
            .enumerate()
            .filter(|&(idx, m)| {
                !claimed_dongles.contains(&idx)
                    && !wired_to_dongle.contains_key(&idx)
                    && m.is_receiver
                    && m.family.as_ref().is_some_and(|f| !f.companion && f.key == fam_key)
            })
            .map(|(idx, _)| idx)
            .collect();

        let wired_candidates: Vec<usize> = metas
            .iter()
            .enumerate()
            .filter(|&(idx, m)| {
                !claimed_dongles.contains(&idx)
                    && !wired_to_dongle.contains_key(&idx)
                    && !m.is_receiver
                    && (m.is_wired || m.actively_charging)
                    && m.family.as_ref().is_some_and(|f| !f.companion && f.key == fam_key)
            })
            .map(|(idx, _)| idx)
            .collect();

        if receivers.len() == 1
            && wired_candidates.len() == 1
            && !metas[receivers[0]].actively_awake_discharging
        {
            let d_idx = receivers[0];
            let w_idx = wired_candidates[0];
            wired_to_dongle.insert(w_idx, d_idx);
            claimed_dongles.insert(d_idx);
        }
    }

    wired_to_dongle
}

/// Propagates live wired companion battery percentages and voltages into their paired 2.4GHz
/// receiver's in-memory [`CachedDeviceReading`] and persistent [`HidCacheStore`] entry (normalizing
/// the stored receiver charging flag to `Some(false)`) so unplugging the USB-C charging cable
/// preserves the newly charged battery level while the peripheral naps on 2.4GHz.
pub(crate) fn sync_wired_readings_into_dongle_cache(
    vendor_devices: &[LogicalDevice],
    registry: &DriverRegistry,
    custom_rules: &BTreeMap<(u16, u16), CustomProfileRule>,
    cache_store: &mut HidCacheStore,
    cached_readings: &mut BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: &mut BTreeMap<String, u64>,
) {
    let pairs = resolve_wired_to_dongle_pairs(vendor_devices, cached_readings);
    for (w_idx, d_idx) in pairs {
        let w_dev = &vendor_devices[w_idx];
        let d_dev = &vendor_devices[d_idx];
        let w_key = hid_device_key(w_dev);
        let d_key = hid_device_key(d_dev);

        let Some(w_reading) = cached_readings
            .get(&w_key)
            .filter(|wc| wc.is_online && !wc.is_asleep)
            .and_then(|wc| wc.last_reading)
        else {
            continue;
        };

        let existing_d_reading = cached_readings.get(&d_key).and_then(|dc| dc.last_reading);
        let synced_reading = hub_core_fork::Reading {
            capacity: w_reading.capacity,
            charging: Some(false),
            voltage_mv: w_reading
                .voltage_mv
                .or_else(|| existing_d_reading.and_then(|r| r.voltage_mv)),
            parts: w_reading
                .parts
                .or_else(|| existing_d_reading.and_then(|r| r.parts)),
        };

        let d_entry = cached_readings.entry(d_key.clone()).or_default();
        if !d_entry.is_online {
            d_entry.is_online = true;
            d_entry.is_asleep = true;
        }
        d_entry.last_reading = Some(synced_reading);

        let ts_sec = reading_timestamps
            .get(&w_key)
            .copied()
            .filter(|&t| t > 0)
            .unwrap_or_else(unix_now);
        reading_timestamps.insert(d_key.clone(), ts_sec);

        let d_builtin = registry.detect(d_dev).map(|d| d.id());
        let d_custom = custom_rules.get(&(d_dev.vendor_id, d_dev.product_id));
        if d_builtin.is_none() && d_custom.is_none() {
            continue;
        }
        let cached_hints = extract_model_hints_from_cache(cache_store);
        let driver_id = d_builtin.unwrap_or("generic");
        let product_name = if driver_id == "generic" {
            d_custom
                .map(|r| r.device_label.clone())
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| {
                    resolve_hid_model_name(
                        d_dev,
                        Some(driver_id),
                        Some(w_dev),
                        Some(&cached_hints),
                    )
                })
        } else {
            resolve_hid_model_name(d_dev, Some(driver_id), Some(w_dev), Some(&cached_hints))
        };

        cache_store.record_reading(
            d_key,
            PersistedHidEntry {
                reading: synced_reading,
                vendor_id: d_dev.vendor_id,
                product_id: d_dev.product_id,
                product_name,
                driver_id: driver_id.to_string(),
                updated_at_ms: ts_sec.saturating_mul(1000),
            },
        );
    }
}

/// Converts populated [`CachedDeviceReading`] entries and cold-start light-sleep placeholders
/// matching active vendor-page [`LogicalDevice`] handles into normalized [`UnifiedDeviceSnapshot`]
/// records, folding companion wired charging PIDs into their paired 2.4GHz receiver card.
pub fn build_hid_snapshots_from_cache(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    build_hid_snapshots_with_timestamps(vendor_devices, cached_readings, None, now_unix)
}

/// Variant of [`build_hid_snapshots_from_cache`] accepting optional per-device last-reading Unix
/// timestamps so warm-started cached readings preserve their true observation age.
pub fn build_hid_snapshots_with_timestamps(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: Option<&BTreeMap<String, u64>>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    build_hid_snapshots_with_custom_rules(
        vendor_devices,
        cached_readings,
        reading_timestamps,
        None,
        now_unix,
    )
}

/// Variant of [`build_hid_snapshots_with_timestamps`] that also consults bound
/// [`CustomProfileRule`] labels for `hub_core::generic` devices.
pub fn build_hid_snapshots_with_custom_rules(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: Option<&BTreeMap<String, u64>>,
    custom_rules: Option<&BTreeMap<(u16, u16), CustomProfileRule>>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    build_hid_snapshots_with_custom_rules_and_hints(
        vendor_devices,
        cached_readings,
        reading_timestamps,
        custom_rules,
        None,
        now_unix,
    )
}

/// Variant of [`build_hid_snapshots_with_custom_rules`] that additionally consults persisted
/// `(vendor_id, product_id) -> model_name` hints from [`HidCacheStore`] so 2.4GHz receivers
/// retain their paired wired companion's concrete model name after cable unplugging.
pub fn build_hid_snapshots_with_custom_rules_and_hints(
    vendor_devices: &[LogicalDevice],
    cached_readings: &BTreeMap<String, CachedDeviceReading>,
    reading_timestamps: Option<&BTreeMap<String, u64>>,
    custom_rules: Option<&BTreeMap<(u16, u16), CustomProfileRule>>,
    cached_model_hints: Option<&BTreeMap<(u16, u16), String>>,
    now_unix: u64,
) -> Vec<UnifiedDeviceSnapshot> {
    let wired_to_dongle = resolve_wired_to_dongle_pairs(vendor_devices, cached_readings);
    let mut dongle_to_wired: BTreeMap<usize, usize> = BTreeMap::new();
    for (&w_idx, &d_idx) in &wired_to_dongle {
        dongle_to_wired.insert(d_idx, w_idx);
    }

    let mut out = Vec::new();
    for (idx, dev) in vendor_devices.iter().enumerate() {
        if wired_to_dongle.contains_key(&idx) {
            continue;
        }
        let key = hid_device_key(dev);
        let paired_wired_dev = dongle_to_wired.get(&idx).map(|&w_idx| &vendor_devices[w_idx]);
        let paired_wired_key = paired_wired_dev.map(hid_device_key);
        let paired_wired_cached = paired_wired_key.as_ref().and_then(|wk| cached_readings.get(wk));
        let dongle_cached = cached_readings.get(&key);
        if dongle_cached.is_none() && paired_wired_cached.is_none() {
            continue;
        }

        let is_wired_companion_present = paired_wired_dev.is_some();
        let (category, source_driver) = classify_hid_driver(dev);
        let matched_driver = source_driver.strip_prefix("hub_core::").filter(|d| *d != "generic");
        let transport = if is_wired_companion_present || is_wired_cable_device(dev, matched_driver) {
            TransportKind::UsbWired
        } else {
            TransportKind::Usb24g
        };
        let display_name = if matched_driver.is_none() {
            custom_rules
                .and_then(|map| map.get(&(dev.vendor_id, dev.product_id)))
                .map(|r| r.device_label.trim())
                .filter(|label| !label.is_empty())
                .map(ToOwned::to_owned)
                .unwrap_or_else(|| {
                    resolve_hid_model_name(dev, None, paired_wired_dev, cached_model_hints)
                })
        } else {
            resolve_hid_model_name(dev, matched_driver, paired_wired_dev, cached_model_hints)
        };

        let live_wired_reading = paired_wired_cached
            .filter(|wc| wc.is_online && !wc.is_asleep)
            .and_then(|wc| wc.last_reading);

        if let Some(w_reading) = live_wired_reading {
            let fallback_dongle = dongle_cached.and_then(|dc| dc.last_reading);
            let capacity_pct = w_reading.capacity.min(100);
            let charging_state = if capacity_pct >= 100 {
                ChargingState::Full
            } else {
                ChargingState::Charging
            };
            let last_updated_unix = paired_wired_key
                .as_ref()
                .and_then(|wk| reading_timestamps.and_then(|map| map.get(wk).copied()))
                .or_else(|| reading_timestamps.and_then(|map| map.get(&key).copied()))
                .filter(|&ts| ts > 0)
                .unwrap_or(now_unix);

            out.push(UnifiedDeviceSnapshot {
                id: key,
                display_name,
                category,
                transport,
                source_driver,
                capacity_pct,
                voltage_mv: w_reading
                    .voltage_mv
                    .or_else(|| fallback_dongle.and_then(|r| r.voltage_mv)),
                parts: w_reading
                    .parts
                    .or_else(|| fallback_dongle.and_then(|r| r.parts)),
                charging_state,
                charging_confirmed_at_unix: Some(last_updated_unix),
                presence: PresenceState::Online,
                last_updated_unix,
                is_stale: false,
                has_known_reading: true,
                conflict_process: None,
            });
            continue;
        }

        let Some(cached) = dongle_cached.or(paired_wired_cached) else {
            continue;
        };
        match cached.last_reading {
            Some(reading) => {
                let presence = if !cached.is_online {
                    PresenceState::Offline
                } else if cached.is_asleep {
                    PresenceState::Asleep
                } else {
                    PresenceState::Online
                };
                let capacity_pct = reading.capacity.min(100);
                let charging_state =
                    match (reading.charging, is_wired_companion_present, capacity_pct) {
                        (_, true, 100..) | (Some(true), _, 100..) => ChargingState::Full,
                        (_, true, _) | (Some(true), _, _) => ChargingState::Charging,
                        (Some(false), false, _) => ChargingState::Discharging,
                        (None, false, _) => ChargingState::Unknown,
                    };
                let last_updated_unix = reading_timestamps
                    .and_then(|map| map.get(&key).copied())
                    .filter(|&ts| ts > 0)
                    .unwrap_or(now_unix);
                out.push(UnifiedDeviceSnapshot {
                    id: key,
                    display_name,
                    category,
                    transport,
                    source_driver,
                    capacity_pct,
                    voltage_mv: reading.voltage_mv,
                    parts: reading.parts,
                    charging_state,
                    charging_confirmed_at_unix: matches!(
                        charging_state,
                        ChargingState::Charging | ChargingState::Full
                    )
                    .then_some(last_updated_unix),
                    presence,
                    last_updated_unix,
                    is_stale: !cached.is_online,
                    has_known_reading: true,
                    conflict_process: cached.conflict_process.clone(),
                });
            }
            None if cached.is_online && cached.is_asleep => {
                let charging_state = if is_wired_companion_present {
                    ChargingState::Charging
                } else {
                    ChargingState::Unknown
                };
                out.push(UnifiedDeviceSnapshot {
                    id: key,
                    display_name,
                    category,
                    transport,
                    source_driver,
                    capacity_pct: 0,
                    voltage_mv: None,
                    parts: None,
                    charging_state,
                    charging_confirmed_at_unix: is_wired_companion_present.then_some(now_unix),
                    presence: PresenceState::Asleep,
                    last_updated_unix: now_unix,
                    is_stale: false,
                    has_known_reading: false,
                    conflict_process: cached.conflict_process.clone(),
                });
            }
            None if cached.conflict_process.is_some() => {
                out.push(UnifiedDeviceSnapshot {
                    id: key,
                    display_name,
                    category,
                    transport,
                    source_driver,
                    capacity_pct: 0,
                    voltage_mv: None,
                    parts: None,
                    charging_state: ChargingState::Unknown,
                    charging_confirmed_at_unix: None,
                    presence: PresenceState::Offline,
                    last_updated_unix: now_unix,
                    is_stale: true,
                    has_known_reading: false,
                    conflict_process: cached.conflict_process.clone(),
                });
            }
            None => continue,
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;
    use std::ffi::CString;

    use hub_core_fork::device::{group_vendor_only, RawCollectionInfo};
    use hub_core_fork::poller::{CachedDeviceReading, PollOutcome};
    use hub_core_fork::{DriverRegistry, Reading};

    use super::*;
    use crate::hid_cache::HidCacheStore;
    use crate::snapshot::{ChargingState, PresenceState, TransportKind};
    use crate::{build_hid_snapshots_from_cache, build_hid_snapshots_with_timestamps};

    #[test]
    fn vgn_f1_pro_max_wired_f506_folds_into_f503_receiver_and_persists_post_unplug_level() {
        let both_connected = group_vendor_only(vec![
            RawCollectionInfo {
                path: CString::new("vgn-f503-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("vgn-f503-ff04").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("vgn-f506-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF506,
                serial: String::new(),
                product: "VGN F1 PRO MAX".to_string(),
                manufacturer: "compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("vgn-f506-ff04").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF506,
                serial: String::new(),
                product: "VGN F1 PRO MAX".to_string(),
                manufacturer: "compx".to_string(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
        ]);

        let mut cached = BTreeMap::new();
        let mut dongle_entry = CachedDeviceReading::default();
        dongle_entry.apply(PollOutcome::Online(Reading::new(20, false).with_voltage(3603)));
        dongle_entry.apply(PollOutcome::Asleep);
        cached.insert("hid:3554:f503".to_string(), dongle_entry);

        let mut wired_entry = CachedDeviceReading::default();
        wired_entry.apply(PollOutcome::Online(Reading::new(50, true).with_voltage(3867)));
        cached.insert("hid:3554:f506".to_string(), wired_entry);

        let mut timestamps = BTreeMap::new();
        timestamps.insert("hid:3554:f503".to_string(), 1_797_926_450);
        timestamps.insert("hid:3554:f506".to_string(), 1_797_926_750);

        let registry = DriverRegistry::new();
        let empty_rules = BTreeMap::new();
        let mut cache_store = HidCacheStore::load(None);
        sync_wired_readings_into_dongle_cache(
            &both_connected,
            &registry,
            &empty_rules,
            &mut cache_store,
            &mut cached,
            &mut timestamps,
        );

        let snapshots = build_hid_snapshots_with_timestamps(
            &both_connected,
            &cached,
            Some(&timestamps),
            1_797_926_750,
        );
        assert_eq!(
            snapshots.len(),
            1,
            "wired 0xF506 and receiver 0xF503 must collapse into a single card"
        );
        let merged = &snapshots[0];
        assert_eq!(merged.id, "hid:3554:f503");
        assert_eq!(merged.display_name, "VGN F1 PRO MAX");
        assert_eq!(merged.capacity_pct, 50);
        assert_eq!(merged.voltage_mv, Some(3867));
        assert_eq!(merged.presence, PresenceState::Online);
        assert_eq!(merged.transport, TransportKind::UsbWired);
        assert_eq!(merged.charging_state, ChargingState::Charging);
        assert_eq!(merged.last_updated_unix, 1_797_926_750);

        // Simulate unplugging USB-C cable while mouse remains asleep on 2.4G.
        let post_hints = extract_model_hints_from_cache(&cache_store);
        let dongle_only = vec![both_connected[0].clone()];
        let after_unplug = build_hid_snapshots_with_custom_rules_and_hints(
            &dongle_only,
            &cached,
            Some(&timestamps),
            None,
            Some(&post_hints),
            1_797_926_780,
        );
        assert_eq!(after_unplug.len(), 1);
        let unplugged = &after_unplug[0];
        assert_eq!(unplugged.id, "hid:3554:f503");
        assert_eq!(unplugged.display_name, "VGN F1 PRO MAX");
        assert_eq!(unplugged.capacity_pct, 50);
        assert_eq!(unplugged.voltage_mv, Some(3867));
        assert_eq!(unplugged.presence, PresenceState::Asleep);
        assert_eq!(unplugged.transport, TransportKind::Usb24g);
        assert_eq!(unplugged.charging_state, ChargingState::Discharging);
    }

    #[test]
    fn two_independent_active_compx_mice_do_not_falsely_merge_and_standalone_wired_uses_usb_wired() {
        let two_mice = group_vendor_only(vec![
            RawCollectionInfo {
                path: CString::new("mouse-a-dongle-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("mouse-a-dongle-ff04").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF503,
                serial: String::new(),
                product: "VGN Mouse 2.4G Receiver".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("mouse-b-unmapped-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF599,
                serial: String::new(),
                product: "VXE R2 PRO".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("mouse-b-unmapped-ff04").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF599,
                serial: String::new(),
                product: "VXE R2 PRO".to_string(),
                manufacturer: "Compx".to_string(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
        ]);

        let mut cached = BTreeMap::new();
        let mut active_dongle = CachedDeviceReading::default();
        active_dongle.apply(PollOutcome::Online(Reading::new(82, false).with_voltage(4015)));
        cached.insert("hid:3554:f503".to_string(), active_dongle);

        let mut other_charging = CachedDeviceReading::default();
        other_charging.apply(PollOutcome::Online(Reading::new(45, true).with_voltage(3840)));
        cached.insert("hid:3554:f599".to_string(), other_charging);

        let snapshots = build_hid_snapshots_from_cache(&two_mice, &cached, 1_797_926_800);
        assert_eq!(
            snapshots.len(),
            2,
            "awake discharging 2.4G mouse must not merge with an unrelated unmapped charging mouse"
        );

        let standalone_wired = group_vendor_only(vec![
            RawCollectionInfo {
                path: CString::new("vgn-f506-only-ff02").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF506,
                serial: String::new(),
                product: "VGN F1 PRO MAX".to_string(),
                manufacturer: "compx".to_string(),
                usage_page: 0xFF02,
                usage: 0x0002,
                interface: 1,
            },
            RawCollectionInfo {
                path: CString::new("vgn-f506-only-ff04").unwrap(),
                vendor_id: 0x3554,
                product_id: 0xF506,
                serial: String::new(),
                product: "VGN F1 PRO MAX".to_string(),
                manufacturer: "compx".to_string(),
                usage_page: 0xFF04,
                usage: 0x0002,
                interface: 1,
            },
        ]);
        let mut wired_cache = BTreeMap::new();
        let mut w = CachedDeviceReading::default();
        w.apply(PollOutcome::Online(Reading::new(100, true).with_voltage(4200)));
        wired_cache.insert("hid:3554:f506".to_string(), w);

        let solo = build_hid_snapshots_from_cache(&standalone_wired, &wired_cache, 1_797_926_900);
        assert_eq!(solo.len(), 1);
        assert_eq!(solo[0].id, "hid:3554:f506");
        assert_eq!(solo[0].transport, TransportKind::UsbWired);
        assert_eq!(solo[0].charging_state, ChargingState::Full);
    }
}
