//! Atomic on-disk cache (`hid-cache.v1.json`) persisting the last verified 2.4GHz HID battery
//! reading per stable device key across engine restarts.
//!
//! # Concurrency & Safety Model
//! [`HidCacheStore`] is owned exclusively by the single-threaded `hid-poller` OS thread and never
//! shared across threads. Disk flushes write to a unique sibling temporary file in the same
//! directory followed by `fsync` + `std::fs::rename`, guaranteeing crash-safe atomic replacement
//! without partial JSON truncation.

use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use hub_core_fork::poller::CachedDeviceReading;
use hub_core_fork::Reading;
use serde::{Deserialize, Serialize};

/// Current wire schema version written to `hid-cache.v1.json`.
pub const HID_CACHE_VERSION: u32 = 1;

/// Minimum interval (`60` seconds) between redundant disk flushes when a device's reading has not
/// changed, preventing unnecessary SSD wear during frequent polling.
pub const HID_CACHE_FLUSH_INTERVAL_MS: u64 = 60_000;

static TMP_FILE_SEQ: AtomicU64 = AtomicU64::new(0);

/// Single persisted 2.4GHz HID battery reading record stored inside [`HidCacheFile`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PersistedHidEntry {
    /// Most recent verified [`Reading`] received while the peripheral was awake.
    pub reading: Reading,
    /// USB Vendor ID of the 2.4GHz receiver.
    pub vendor_id: u16,
    /// USB Product ID of the 2.4GHz receiver.
    pub product_id: u16,
    /// Resolved user-visible product name captured alongside the reading.
    pub product_name: String,
    /// Identifier of the `hub-core-fork` driver that produced the reading (e.g. `"kysona"`).
    pub driver_id: String,
    /// Unix epoch timestamp in milliseconds when this reading was observed.
    pub updated_at_ms: u64,
}

/// Top-level versioned JSON document stored in `hid-cache.v1.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HidCacheFile {
    /// Cache schema version (currently [`HID_CACHE_VERSION`] = `1`).
    pub version: u32,
    /// Persisted device readings keyed by stable `hid_device_key`.
    #[serde(default)]
    pub devices: BTreeMap<String, PersistedHidEntry>,
}

/// Stateful single-threaded manager for `hid-cache.v1.json` warm-start preloading and throttled
/// atomic disk persistence.
#[derive(Debug, Clone)]
pub struct HidCacheStore {
    path: Option<PathBuf>,
    devices: BTreeMap<String, PersistedHidEntry>,
    flush_interval_ms: u64,
    last_flushed_ms: BTreeMap<String, u64>,
}

impl HidCacheStore {
    /// Creates an empty [`HidCacheStore`] bound to an optional backing file path.
    pub fn empty(path: Option<PathBuf>) -> Self {
        Self {
            path,
            devices: BTreeMap::new(),
            flush_interval_ms: HID_CACHE_FLUSH_INTERVAL_MS,
            last_flushed_ms: BTreeMap::new(),
        }
    }

    /// Overrides the unchanged-reading disk flush throttle interval in milliseconds.
    pub fn with_flush_interval_ms(mut self, interval_ms: u64) -> Self {
        self.flush_interval_ms = interval_ms;
        self
    }

    /// Loads persisted 2.4GHz HID readings from `path` during engine startup.
    ///
    /// If `path` is `None`, does not exist, cannot be read, contains malformed JSON, or carries an
    /// unsupported schema version, silently degrades to an empty in-memory cache while preserving
    /// `path` so future awake readings can atomically replace the file.
    pub fn load(path: Option<PathBuf>) -> Self {
        let mut store = Self::empty(path);
        let Some(ref file_path) = store.path else {
            return store;
        };
        let Ok(raw) = fs::read_to_string(file_path) else {
            return store;
        };
        let Ok(parsed) = serde_json::from_str::<HidCacheFile>(&raw) else {
            return store;
        };
        if parsed.version != HID_CACHE_VERSION {
            return store;
        }
        for (key, entry) in &parsed.devices {
            store.last_flushed_ms.insert(key.clone(), entry.updated_at_ms);
        }
        store.devices = parsed.devices;
        store
    }

    /// Returns a read-only view of all currently cached device entries.
    pub fn entries(&self) -> &BTreeMap<String, PersistedHidEntry> {
        &self.devices
    }

    /// Prepopulates the `hid-poller` in-memory `cached_readings` and per-device Unix timestamp
    /// maps from persisted disk entries so asleep receivers retain their last known battery level
    /// immediately on cold start.
    pub fn preload_into_cache(
        &self,
        cached_readings: &mut BTreeMap<String, CachedDeviceReading>,
        reading_timestamps: &mut BTreeMap<String, u64>,
    ) {
        for (key, entry) in &self.devices {
            cached_readings
                .entry(key.clone())
                .or_insert_with(|| CachedDeviceReading {
                    last_reading: Some(entry.reading),
                    is_asleep: true,
                    is_online: false,
                    conflict_process: None,
                });
            reading_timestamps
                .entry(key.clone())
                .or_insert(entry.updated_at_ms / 1000);
        }
    }

    /// Records a newly observed awake reading for `key` and atomically persists `hid-cache.v1.json`
    /// when the reading/metadata changed or the flush throttle interval has elapsed.
    ///
    /// Returns `true` when an atomic disk write succeeded during this call, or `false` when no
    /// backing path is configured, the write was throttled, or I/O failed gracefully.
    pub fn record_reading(&mut self, key: String, entry: PersistedHidEntry) -> bool {
        let changed = match self.devices.get(&key) {
            None => true,
            Some(prev) => {
                prev.reading != entry.reading
                    || prev.vendor_id != entry.vendor_id
                    || prev.product_id != entry.product_id
                    || prev.product_name != entry.product_name
                    || prev.driver_id != entry.driver_id
            }
        };

        let throttle_elapsed = self
            .last_flushed_ms
            .get(&key)
            .is_none_or(|&prev_ms| entry.updated_at_ms.saturating_sub(prev_ms) >= self.flush_interval_ms);

        let updated_at_ms = entry.updated_at_ms;
        self.devices.insert(key.clone(), entry);

        if !(changed || throttle_elapsed) || self.path.is_none() {
            return false;
        }

        if self.flush_atomic().is_ok() {
            self.last_flushed_ms.insert(key, updated_at_ms);
            true
        } else {
            false
        }
    }

    /// Atomically serializes the current cache map to disk via a sibling temporary file and
    /// `std::fs::rename`.
    ///
    /// # Errors
    /// Returns any filesystem error encountered while creating parent directories, writing/syncing
    /// the temporary file, or renaming it onto the destination path.
    pub fn flush_atomic(&self) -> io::Result<()> {
        let Some(ref target_path) = self.path else {
            return Ok(());
        };
        let payload = HidCacheFile {
            version: HID_CACHE_VERSION,
            devices: self.devices.clone(),
        };
        let bytes = serde_json::to_vec_pretty(&payload)
            .map_err(|err| io::Error::new(io::ErrorKind::InvalidData, err))?;
        write_bytes_atomically(target_path, &bytes)
    }
}

pub(crate) fn write_bytes_atomically(target_path: &Path, bytes: &[u8]) -> io::Result<()> {
    let parent = target_path.parent().unwrap_or_else(|| Path::new("."));
    if !parent.as_os_str().is_empty() {
        fs::create_dir_all(parent)?;
    }
    let file_name = target_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("hid-cache.v1.json");
    let seq = TMP_FILE_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_path = parent.join(format!(".{file_name}.{}.{seq}.tmp", std::process::id()));

    let write_res = (|| -> io::Result<()> {
        let mut file = File::create(&tmp_path)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        Ok(())
    })();

    if let Err(err) = write_res {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    if let Err(err) = fs::rename(&tmp_path, target_path) {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn unique_temp_cache_path(label: &str) -> (PathBuf, PathBuf) {
        let seq = TMP_FILE_SEQ.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "omnibattery-hid-cache-test-{}-{}-{seq}",
            label,
            std::process::id()
        ));
        let path = dir.join("hid-cache.v1.json");
        (dir, path)
    }

    fn sample_entry(capacity: u8, voltage_mv: Option<u32>, updated_at_ms: u64) -> PersistedHidEntry {
        let mut reading = Reading::new(capacity, false);
        if let Some(mv) = voltage_mv {
            reading = reading.with_voltage(mv);
        }
        PersistedHidEntry {
            reading,
            vendor_id: 0x3554,
            product_id: 0xF503,
            product_name: "Compx VGN Mouse 2.4G Receiver".to_string(),
            driver_id: "kysona".to_string(),
            updated_at_ms,
        }
    }

    #[test]
    fn atomic_persist_and_reload_restores_cached_reading_without_leftover_tmp() {
        let (dir, path) = unique_temp_cache_path("roundtrip");
        let mut writer = HidCacheStore::load(Some(path.clone()));
        assert!(writer.entries().is_empty());

        let wrote = writer.record_reading(
            "hid:3554:f503".to_string(),
            sample_entry(84, Some(4030), 1_797_838_900_000),
        );
        assert!(wrote);
        assert!(path.exists());

        // Verify no stray .tmp files remain after atomic rename.
        let leftover_tmp = fs::read_dir(&dir)
            .unwrap()
            .filter_map(|e| e.ok())
            .any(|e| e.file_name().to_string_lossy().ends_with(".tmp"));
        assert!(!leftover_tmp);

        // Reload in a fresh store simulating engine cold restart.
        let reloaded = HidCacheStore::load(Some(path.clone()));
        assert_eq!(reloaded.entries().len(), 1);
        let entry = reloaded.entries().get("hid:3554:f503").unwrap();
        assert_eq!(entry.reading.capacity, 84);
        assert_eq!(entry.reading.voltage_mv, Some(4030));
        assert_eq!(entry.driver_id, "kysona");
        assert_eq!(entry.updated_at_ms, 1_797_838_900_000);

        let mut cached = BTreeMap::new();
        let mut timestamps = BTreeMap::new();
        reloaded.preload_into_cache(&mut cached, &mut timestamps);
        assert_eq!(cached["hid:3554:f503"].last_reading.unwrap().capacity, 84);
        assert_eq!(timestamps["hid:3554:f503"], 1_797_838_900);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn unchanged_reading_is_throttled_until_interval_or_value_changes() {
        let (dir, path) = unique_temp_cache_path("throttle");
        let mut store = HidCacheStore::load(Some(path)).with_flush_interval_ms(60_000);

        assert!(store.record_reading(
            "hid:3554:f503".to_string(),
            sample_entry(84, Some(4030), 1_000_000)
        ));
        // Same reading 10s later -> throttled (no redundant disk write).
        assert!(!store.record_reading(
            "hid:3554:f503".to_string(),
            sample_entry(84, Some(4030), 1_010_000)
        ));
        // Voltage changed 15s later -> written immediately.
        assert!(store.record_reading(
            "hid:3554:f503".to_string(),
            sample_entry(84, Some(4015), 1_015_000)
        ));
        // Unchanged reading 60s later -> throttle expired -> written.
        assert!(store.record_reading(
            "hid:3554:f503".to_string(),
            sample_entry(84, Some(4015), 1_075_000)
        ));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn corrupt_or_unsupported_version_cache_degrades_gracefully_and_recovers() {
        let (dir, path) = unique_temp_cache_path("corrupt");
        fs::create_dir_all(&dir).unwrap();
        fs::write(&path, "{truncated-invalid-json").unwrap();

        let mut store = HidCacheStore::load(Some(path.clone()));
        assert!(store.entries().is_empty());

        // Subsequent valid reading atomically overwrites the corrupt file.
        assert!(store.record_reading(
            "hid:3554:f503".to_string(),
            sample_entry(91, Some(4120), 1_797_839_000_000)
        ));
        let recovered = HidCacheStore::load(Some(path.clone()));
        assert_eq!(recovered.entries()["hid:3554:f503"].reading.capacity, 91);

        // Unsupported schema version also degrades cleanly.
        fs::write(&path, r#"{"version":999,"devices":{}}"#).unwrap();
        let unsupported = HidCacheStore::load(Some(path));
        assert!(unsupported.entries().is_empty());

        let _ = fs::remove_dir_all(&dir);
    }
}
