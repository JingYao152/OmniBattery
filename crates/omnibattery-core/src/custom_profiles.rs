//! Atomic on-disk persistence (`custom-profiles.v1.json`) for user-bound unknown 2.4GHz HID
//! battery rules driven by [`hub_core_fork::drivers::generic::Generic`].
//!
//! # Zero-TCC & Crash-Safety Invariants
//! 1. **Vendor-Defined Usage Page Guard**: Every persisted or newly bound [`Profile`] MUST target
//!    a Vendor-Defined HID Usage Page (`UsagePage >= 0xFF00`, validated via
//!    [`hub_core_fork::device::is_vendor_usage_page`]). Any rule targeting `< 0xFF00` is rejected
//!    on bind and discarded on load so macOS Input Monitoring TCC prompts can never be triggered.
//! 2. **Atomic Disk Replacement**: Flushes serialize to a unique sibling `.tmp` file in the same
//!    directory, invoke `File::sync_all`, and atomically swap via `std::fs::rename`.
//! 3. **Silent Degradation**: Missing files, corrupt JSON, or unsupported schema versions degrade
//!    gracefully to an empty rule table without panicking while retaining the configured path for
//!    future atomic saves.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::PathBuf;

use hub_core_fork::device::is_vendor_usage_page;
use hub_core_fork::Profile;
use serde::{Deserialize, Serialize};

use crate::hid_cache::write_bytes_atomically;

/// Current wire schema version written to `custom-profiles.v1.json`.
pub const CUSTOM_PROFILES_VERSION: u32 = 1;

/// Single user-confirmed unknown 2.4GHz receiver binding rule backed by a [`Profile`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CustomProfileRule {
    /// Stable canonical rule identifier (`"hid:<vid4>:<pid4>"`).
    pub id: String,
    /// USB Vendor ID of the bound receiver.
    pub vendor_id: u16,
    /// USB Product ID of the bound receiver.
    pub product_id: u16,
    /// Canonical uppercase hex string for `vendor_id` (e.g. `"0x1A2C"`).
    pub vendor_hex: String,
    /// Canonical uppercase hex string for `product_id` (e.g. `"0x7FFF"`).
    pub product_hex: String,
    /// User-visible device label associated with this receiver.
    pub device_label: String,
    /// Calibrated extraction profile consumed by [`hub_core_fork::drivers::generic::Generic`].
    pub profile: Profile,
    /// Unix epoch timestamp (seconds) when this rule was saved.
    pub saved_at_unix: u64,
}

impl CustomProfileRule {
    /// Produces the canonical rule identifier for a `(vendor_id, product_id)` pair.
    pub fn canonical_id(vendor_id: u16, product_id: u16) -> String {
        format!("hid:{vendor_id:04x}:{product_id:04x}")
    }
}

/// Top-level versioned JSON document stored in `custom-profiles.v1.json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CustomProfilesFile {
    /// Schema version (currently [`CUSTOM_PROFILES_VERSION`] = `1`).
    pub version: u32,
    /// Bound custom HID receiver rules.
    #[serde(default)]
    pub rules: Vec<CustomProfileRule>,
}

/// Thread-safe-compatible in-memory and atomic on-disk store for `custom-profiles.v1.json`.
#[derive(Debug, Clone)]
pub struct CustomProfilesStore {
    path: Option<PathBuf>,
    rules: BTreeMap<(u16, u16), CustomProfileRule>,
}

impl CustomProfilesStore {
    /// Creates an empty [`CustomProfilesStore`] bound to an optional backing file path.
    pub fn empty(path: Option<PathBuf>) -> Self {
        Self {
            path,
            rules: BTreeMap::new(),
        }
    }

    /// Loads persisted custom HID rules from `path` during engine startup.
    ///
    /// Silently degrades to an empty store when `path` is `None`, missing, unreadable, contains
    /// malformed JSON, or carries an unsupported schema version. Rules violating
    /// `UsagePage >= 0xFF00` are skipped.
    pub fn load(path: Option<PathBuf>) -> Self {
        let mut store = Self::empty(path);
        let Some(ref file_path) = store.path else {
            return store;
        };
        let Ok(raw) = fs::read_to_string(file_path) else {
            return store;
        };
        let Ok(parsed) = serde_json::from_str::<CustomProfilesFile>(&raw) else {
            return store;
        };
        if parsed.version != CUSTOM_PROFILES_VERSION {
            return store;
        }
        for mut rule in parsed.rules {
            if !is_vendor_usage_page(rule.profile.usage_page) {
                continue;
            }
            if normalize_and_validate_profile(&mut rule.profile).is_err() {
                continue;
            }
            rule.id = CustomProfileRule::canonical_id(rule.vendor_id, rule.product_id);
            rule.vendor_hex = format!("0x{:04X}", rule.vendor_id);
            rule.product_hex = format!("0x{:04X}", rule.product_id);
            store
                .rules
                .insert((rule.vendor_id, rule.product_id), rule);
        }
        store
    }

    /// Returns all currently bound rules sorted deterministically by `(vendor_id, product_id)`.
    pub fn list_rules(&self) -> Vec<CustomProfileRule> {
        self.rules.values().cloned().collect()
    }

    /// Returns a cloned map keyed by `(vendor_id, product_id)` suitable for lock-free polling on
    /// the `hid-poller` OS thread.
    pub fn snapshot_map(&self) -> BTreeMap<(u16, u16), CustomProfileRule> {
        self.rules.clone()
    }

    /// Looks up a bound rule matching `(vendor_id, product_id)`.
    pub fn get(&self, vendor_id: u16, product_id: u16) -> Option<&CustomProfileRule> {
        self.rules.get(&(vendor_id, product_id))
    }

    /// Validates, inserts or replaces a custom rule for `(vendor_id, product_id)`, and atomically
    /// flushes `custom-profiles.v1.json` when a backing path is configured.
    ///
    /// # Errors
    /// Returns a descriptive error if `profile` violates the zero-TCC `UsagePage >= 0xFF00` guard,
    /// specifies an unsupported `report_kind` or zero-length feature report, or fails atomic disk
    /// persistence (rolling back in-memory state on I/O failure).
    pub fn upsert_rule(
        &mut self,
        vendor_id: u16,
        product_id: u16,
        device_label: String,
        mut profile: Profile,
        saved_at_unix: u64,
    ) -> Result<CustomProfileRule, String> {
        normalize_and_validate_profile(&mut profile)?;

        let label = device_label.trim();
        let resolved_label = if label.is_empty() {
            format!("2.4G Device {:04X}:{:04X}", vendor_id, product_id)
        } else {
            label.to_string()
        };

        let rule = CustomProfileRule {
            id: CustomProfileRule::canonical_id(vendor_id, product_id),
            vendor_id,
            product_id,
            vendor_hex: format!("0x{vendor_id:04X}"),
            product_hex: format!("0x{product_id:04X}"),
            device_label: resolved_label,
            profile,
            saved_at_unix,
        };

        let key = (vendor_id, product_id);
        let previous = self.rules.insert(key, rule.clone());
        if let Err(err) = self.flush_atomic() {
            match previous {
                Some(old) => {
                    self.rules.insert(key, old);
                }
                None => {
                    self.rules.remove(&key);
                }
            }
            return Err(format!("failed to persist custom profile rule: {err}"));
        }

        Ok(rule)
    }

    /// Removes a bound rule matching `rule_id` or `(vendor_id, product_id)` and atomically
    /// flushes the updated rule set to disk.
    ///
    /// Returns `Ok(true)` when a matching rule existed and was removed, or `Ok(false)` if no
    /// matching rule was found.
    ///
    /// # Errors
    /// Returns an error if neither `rule_id` nor both `(vendor_id, product_id)` were supplied, or
    /// if atomic disk persistence fails (rolling back the removal in memory).
    pub fn remove_rule(
        &mut self,
        rule_id: Option<&str>,
        vendor_id: Option<u16>,
        product_id: Option<u16>,
    ) -> Result<bool, String> {
        let target_key = if let (Some(vid), Some(pid)) = (vendor_id, product_id) {
            Some((vid, pid))
        } else if let Some(id) = rule_id.map(str::trim).filter(|s| !s.is_empty()) {
            self.rules
                .iter()
                .find(|(_, rule)| rule.id.eq_ignore_ascii_case(id))
                .map(|(&key, _)| key)
        } else {
            return Err(
                "remove_rule requires either ruleId or both vendorId and productId".to_string(),
            );
        };

        let Some(key) = target_key else {
            return Ok(false);
        };
        let Some(removed) = self.rules.remove(&key) else {
            return Ok(false);
        };

        if let Err(err) = self.flush_atomic() {
            self.rules.insert(key, removed);
            return Err(format!("failed to persist custom profile removal: {err}"));
        }
        Ok(true)
    }

    /// Atomically serializes the current custom profile rules to disk via a sibling `.tmp` file,
    /// `fsync`, and `std::fs::rename`.
    ///
    /// # Errors
    /// Returns any filesystem I/O error encountered during directory creation, write, sync, or rename.
    pub fn flush_atomic(&self) -> io::Result<()> {
        let Some(ref target_path) = self.path else {
            return Ok(());
        };
        let payload = CustomProfilesFile {
            version: CUSTOM_PROFILES_VERSION,
            rules: self.list_rules(),
        };
        let bytes = serde_json::to_vec_pretty(&payload)
            .map_err(|err| io::Error::new(io::ErrorKind::InvalidData, err))?;
        write_bytes_atomically(target_path, &bytes)
    }
}

fn normalize_and_validate_profile(profile: &mut Profile) -> Result<(), String> {
    if !is_vendor_usage_page(profile.usage_page) {
        return Err(format!(
            "usagePage 0x{:04X} is below 0xFF00; only Vendor-Defined HID pages are permitted",
            profile.usage_page
        ));
    }
    let normalized_kind = profile.report_kind.trim().to_ascii_lowercase();
    if normalized_kind != "input" && normalized_kind != "feature" {
        return Err(format!(
            "unsupported reportKind '{}'; expected 'input' or 'feature'",
            profile.report_kind
        ));
    }
    if normalized_kind == "feature" && profile.read_length == 0 {
        return Err("feature report profile requires readLength > 0".to_string());
    }
    if !profile.scale_min.is_finite() || !profile.scale_max.is_finite() {
        return Err("profile scaleMin and scaleMax must be finite numbers".to_string());
    }
    profile.report_kind = normalized_kind;
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicU64, Ordering};

    use super::*;

    static TEST_SEQ: AtomicU64 = AtomicU64::new(0);

    fn unique_temp_profiles_path(label: &str) -> (PathBuf, PathBuf) {
        let seq = TEST_SEQ.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "omnibattery-custom-profiles-test-{}-{}-{seq}",
            label,
            std::process::id()
        ));
        let path = dir.join("custom-profiles.v1.json");
        (dir, path)
    }

    fn sample_profile(usage_page: u16) -> Profile {
        Profile {
            usage_page,
            usage: Some(0x0001),
            report_kind: "input".to_string(),
            report_id: 0x04,
            read_length: 4,
            trigger: Some(vec![0u8; 17]),
            byte_offset: 2,
            scale_min: 0.0,
            scale_max: 100.0,
        }
    }

    #[test]
    fn atomic_upsert_reload_and_remove_roundtrip_leaves_no_tmp_files() {
        let (dir, path) = unique_temp_profiles_path("roundtrip");
        let mut store = CustomProfilesStore::load(Some(path.clone()));
        assert!(store.list_rules().is_empty());

        let saved = store
            .upsert_rule(
                0x1A2C,
                0x7FFF,
                "2.4G Wireless Keyboard".to_string(),
                sample_profile(0xFF01),
                1_797_850_000,
            )
            .unwrap();
        assert_eq!(saved.id, "hid:1a2c:7fff");
        assert_eq!(saved.vendor_hex, "0x1A2C");
        assert_eq!(saved.product_hex, "0x7FFF");
        assert!(path.exists());

        let has_leftover_tmp = fs::read_dir(&dir)
            .unwrap()
            .filter_map(|e| e.ok())
            .any(|e| e.file_name().to_string_lossy().ends_with(".tmp"));
        assert!(!has_leftover_tmp);

        let mut reloaded = CustomProfilesStore::load(Some(path.clone()));
        assert_eq!(reloaded.list_rules().len(), 1);
        assert_eq!(reloaded.get(0x1A2C, 0x7FFF).unwrap().profile.byte_offset, 2);

        assert!(reloaded.remove_rule(Some("hid:1a2c:7fff"), None, None).unwrap());
        assert!(reloaded.list_rules().is_empty());

        let after_remove = CustomProfilesStore::load(Some(path));
        assert!(after_remove.list_rules().is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn rejects_non_vendor_usage_pages_and_degrades_gracefully_on_corrupt_json() {
        let (dir, path) = unique_temp_profiles_path("guard");
        fs::create_dir_all(&dir).unwrap();
        fs::write(&path, "{broken-json").unwrap();

        let mut store = CustomProfilesStore::load(Some(path.clone()));
        assert!(store.list_rules().is_empty());

        let err = store
            .upsert_rule(
                0x1A2C,
                0x7FFF,
                "Bad Desktop Rule".to_string(),
                sample_profile(0x0001),
                1_797_850_001,
            )
            .unwrap_err();
        assert!(err.contains("0xFF00"));

        // Corrupt file on disk is cleanly overwritten once a valid rule is bound.
        store
            .upsert_rule(
                0x1A2C,
                0x7FFF,
                "Good Vendor Rule".to_string(),
                sample_profile(0xFF01),
                1_797_850_002,
            )
            .unwrap();
        let reloaded = CustomProfilesStore::load(Some(path));
        assert_eq!(reloaded.list_rules().len(), 1);

        let _ = fs::remove_dir_all(&dir);
    }
}
