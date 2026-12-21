//! 30-second unknown 2.4GHz HID power-cycle scanner state machine backing
//! `ob_engine_unknown_scan_step_json`.
//!
//! # Zero-TCC Invariant
//! Only Vendor-Defined HID collections (`UsagePage >= 0xFF00`, checked via
//! [`hub_core_fork::device::is_vendor_usage_page`]) are ever surfaced as scanner candidates.
//! Generic Desktop (`0x0001`) and Consumer (`0x000C`) collections are unconditionally ignored.

use std::collections::BTreeSet;

use hub_core_fork::device::{is_vendor_usage_page, LogicalDevice};
use hub_core_fork::drivers::{keychron, kysona};
use serde::{Deserialize, Serialize};

/// Default duration (`30` seconds) for the guided power-cycle unknown-device scan window.
pub const DEFAULT_UNKNOWN_SCAN_DURATION_SEC: u64 = 30;

/// Minimum allowed scan window duration (`5` seconds).
pub const MIN_UNKNOWN_SCAN_DURATION_SEC: u64 = 5;

/// Maximum allowed scan window duration (`120` seconds).
pub const MAX_UNKNOWN_SCAN_DURATION_SEC: u64 = 120;

/// Lifecycle state of the 30-second unknown 2.4GHz HID scanner.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UnknownScanStatus {
    /// No scan session is active.
    Idle,
    /// Actively observing Vendor-Defined (`>= 0xFF00`) HID candidates within the countdown window.
    Scanning,
    /// Scan countdown elapsed normally and final candidate metadata is ready.
    Completed,
    /// Scan was cancelled early by the caller.
    Stopped,
    /// Caller supplied malformed JSON or an unsupported action verb.
    Error,
}

/// Incoming JSON command payload accepted by `ob_engine_unknown_scan_step_json`.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UnknownScanCommand {
    /// Command verb: `"start"`, `"poll"`, `"step"`, `"status"`, `"stop"`, `"cancel"`, or `"reset"`.
    pub action: String,
    /// Optional countdown duration in seconds (clamped to `5..=120`, defaults to `30`).
    #[serde(default)]
    pub duration_sec: Option<u64>,
    /// Optional USB Vendor ID filter when focusing the scan on a single receiver.
    #[serde(default)]
    pub vendor_id: Option<u16>,
    /// Optional USB Product ID filter when focusing the scan on a single receiver.
    #[serde(default)]
    pub product_id: Option<u16>,
}

/// Unrecognized Vendor-Defined HID receiver candidate discovered during a scan window.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UnknownScanCandidate {
    /// Stable candidate identifier (e.g. `hid:1a2c:7fff`).
    pub id: String,
    /// USB Vendor ID.
    pub vendor_id: u16,
    /// USB Product ID.
    pub product_id: u16,
    /// Canonical uppercase hex string for `vendor_id` (e.g. `"0x1A2C"`).
    pub vendor_hex: String,
    /// Canonical uppercase hex string for `product_id` (e.g. `"0x7FFF"`).
    pub product_hex: String,
    /// Product descriptor string reported by the USB receiver.
    pub product_name: String,
    /// Manufacturer descriptor string reported by the USB receiver.
    pub manufacturer: String,
    /// Distinct Vendor-Defined HID Usage Pages (`>= 0xFF00`) exposed by this receiver.
    pub usage_pages: Vec<u16>,
    /// Number of Vendor-Defined HID collections observed on this receiver.
    pub observed_collections: usize,
    /// Diagnostic confidence tag describing why this device was surfaced.
    pub confidence: String,
    /// Estimated battery percentage (`0..=100`) if a valid reading was decoded, otherwise `None`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub estimated_capacity_pct: Option<u8>,
}

/// Serialized JSON response returned by `ob_engine_unknown_scan_step_json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UnknownScanResponse {
    /// Current state-machine status.
    pub status: UnknownScanStatus,
    /// Remaining countdown seconds (`0` when idle, stopped, completed, or errored).
    pub remaining_sec: u64,
    /// Configured total duration in seconds for the active or last scan window.
    pub duration_sec: u64,
    /// Elapsed seconds since the scan started.
    pub elapsed_sec: u64,
    /// Discovered unrecognized Vendor-Defined (`>= 0xFF00`) receiver candidates.
    pub candidates: Vec<UnknownScanCandidate>,
    /// Optional human-readable error description when `status == UnknownScanStatus::Error`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Stateful 30-second unknown-device scan coordinator.
#[derive(Debug, Clone)]
pub struct UnknownScanStateMachine {
    status: UnknownScanStatus,
    started_at_unix: Option<u64>,
    duration_sec: u64,
    last_elapsed_sec: u64,
    filter_vendor_id: Option<u16>,
    filter_product_id: Option<u16>,
    candidates: Vec<UnknownScanCandidate>,
}

impl Default for UnknownScanStateMachine {
    fn default() -> Self {
        Self::new()
    }
}

impl UnknownScanStateMachine {
    /// Creates a fresh idle [`UnknownScanStateMachine`].
    pub fn new() -> Self {
        Self {
            status: UnknownScanStatus::Idle,
            started_at_unix: None,
            duration_sec: DEFAULT_UNKNOWN_SCAN_DURATION_SEC,
            last_elapsed_sec: 0,
            filter_vendor_id: None,
            filter_product_id: None,
            candidates: Vec::new(),
        }
    }

    /// Parses an optional raw JSON action payload and advances the state machine at `now_unix`.
    ///
    /// Passing `None` or a whitespace-only string is treated as a read-only `"status"` query.
    pub fn step_json(
        &mut self,
        raw_action_json: Option<&str>,
        observed_vendor_devices: &[LogicalDevice],
        now_unix: u64,
    ) -> UnknownScanResponse {
        let command = match raw_action_json.map(str::trim) {
            None | Some("") => UnknownScanCommand {
                action: "status".to_string(),
                duration_sec: None,
                vendor_id: None,
                product_id: None,
            },
            Some(raw) => match serde_json::from_str::<UnknownScanCommand>(raw) {
                Ok(cmd) => cmd,
                Err(err) => {
                    return UnknownScanResponse {
                        status: UnknownScanStatus::Error,
                        remaining_sec: 0,
                        duration_sec: self.duration_sec,
                        elapsed_sec: self.last_elapsed_sec,
                        candidates: Vec::new(),
                        error: Some(format!("invalid action json: {err}")),
                    };
                }
            },
        };

        self.step_command(&command, observed_vendor_devices, now_unix)
    }

    /// Executes a parsed [`UnknownScanCommand`] against `observed_vendor_devices` at `now_unix`.
    pub fn step_command(
        &mut self,
        command: &UnknownScanCommand,
        observed_vendor_devices: &[LogicalDevice],
        now_unix: u64,
    ) -> UnknownScanResponse {
        match command.action.trim().to_ascii_lowercase().as_str() {
            "start" => {
                let duration = command
                    .duration_sec
                    .unwrap_or(DEFAULT_UNKNOWN_SCAN_DURATION_SEC)
                    .clamp(MIN_UNKNOWN_SCAN_DURATION_SEC, MAX_UNKNOWN_SCAN_DURATION_SEC);
                self.status = UnknownScanStatus::Scanning;
                self.started_at_unix = Some(now_unix);
                self.duration_sec = duration;
                self.last_elapsed_sec = 0;
                self.filter_vendor_id = command.vendor_id;
                self.filter_product_id = command.product_id;
                self.refresh_candidates(observed_vendor_devices);
                self.snapshot_response(now_unix)
            }
            "poll" | "step" | "status" => {
                if self.status == UnknownScanStatus::Scanning {
                    self.refresh_candidates(observed_vendor_devices);
                    let elapsed = now_unix.saturating_sub(self.started_at_unix.unwrap_or(now_unix));
                    self.last_elapsed_sec = elapsed.min(self.duration_sec);
                    if elapsed >= self.duration_sec {
                        self.status = UnknownScanStatus::Completed;
                    }
                }
                self.snapshot_response(now_unix)
            }
            "stop" | "cancel" => {
                if self.status == UnknownScanStatus::Scanning {
                    let elapsed = now_unix.saturating_sub(self.started_at_unix.unwrap_or(now_unix));
                    self.last_elapsed_sec = elapsed.min(self.duration_sec);
                    self.status = UnknownScanStatus::Stopped;
                }
                self.snapshot_response(now_unix)
            }
            "reset" => {
                self.status = UnknownScanStatus::Idle;
                self.started_at_unix = None;
                self.duration_sec = DEFAULT_UNKNOWN_SCAN_DURATION_SEC;
                self.last_elapsed_sec = 0;
                self.filter_vendor_id = None;
                self.filter_product_id = None;
                self.candidates.clear();
                self.snapshot_response(now_unix)
            }
            other => UnknownScanResponse {
                status: UnknownScanStatus::Error,
                remaining_sec: 0,
                duration_sec: self.duration_sec,
                elapsed_sec: self.last_elapsed_sec,
                candidates: Vec::new(),
                error: Some(format!("unsupported unknown-scan action: '{other}'")),
            },
        }
    }

    /// Returns `true` while a scan countdown is currently active.
    pub fn is_scanning(&self) -> bool {
        self.status == UnknownScanStatus::Scanning
    }

    fn refresh_candidates(&mut self, observed_vendor_devices: &[LogicalDevice]) {
        let mut discovered = Vec::new();
        for dev in observed_vendor_devices {
            if let Some(vid) = self.filter_vendor_id
                && dev.vendor_id != vid
            {
                continue;
            }
            if let Some(pid) = self.filter_product_id
                && dev.product_id != pid
            {
                continue;
            }
            if is_known_builtin_driver(dev) {
                continue;
            }

            let pages: Vec<u16> = dev
                .channels
                .iter()
                .map(|c| c.usage_page)
                .filter(|&page| is_vendor_usage_page(page))
                .collect::<BTreeSet<u16>>()
                .into_iter()
                .collect();
            if pages.is_empty() {
                continue;
            }

            let observed_collections = dev
                .channels
                .iter()
                .filter(|c| is_vendor_usage_page(c.usage_page))
                .count();
            let id = if dev.serial.is_empty() {
                format!("hid:{:04x}:{:04x}", dev.vendor_id, dev.product_id)
            } else {
                format!(
                    "hid:{:04x}:{:04x}:{}",
                    dev.vendor_id, dev.product_id, dev.serial
                )
            };
            let product_name = if dev.product.trim().is_empty() {
                format!("USB HID {:04X}:{:04X}", dev.vendor_id, dev.product_id)
            } else {
                dev.product.clone()
            };

            discovered.push(UnknownScanCandidate {
                id,
                vendor_id: dev.vendor_id,
                product_id: dev.product_id,
                vendor_hex: format!("0x{:04X}", dev.vendor_id),
                product_hex: format!("0x{:04X}", dev.product_id),
                product_name,
                manufacturer: dev.manufacturer.clone(),
                usage_pages: pages,
                observed_collections,
                confidence: "vendor_collection_detected".to_string(),
                estimated_capacity_pct: None,
            });
        }
        discovered.sort_by(|a, b| a.id.cmp(&b.id));
        self.candidates = discovered;
    }

    fn snapshot_response(&self, now_unix: u64) -> UnknownScanResponse {
        let (elapsed_sec, remaining_sec) = match self.status {
            UnknownScanStatus::Scanning => {
                let elapsed = now_unix
                    .saturating_sub(self.started_at_unix.unwrap_or(now_unix))
                    .min(self.duration_sec);
                (elapsed, self.duration_sec.saturating_sub(elapsed))
            }
            UnknownScanStatus::Completed => (self.duration_sec, 0),
            UnknownScanStatus::Stopped => (self.last_elapsed_sec, 0),
            UnknownScanStatus::Idle | UnknownScanStatus::Error => (0, 0),
        };

        UnknownScanResponse {
            status: self.status,
            remaining_sec,
            duration_sec: self.duration_sec,
            elapsed_sec,
            candidates: self.candidates.clone(),
            error: None,
        }
    }
}

fn is_known_builtin_driver(device: &LogicalDevice) -> bool {
    kysona::matches(device) || device.vendor_id == keychron::VENDOR_KEYCHRON
}

#[cfg(test)]
mod tests {
    use std::ffi::CString;

    use hub_core_fork::device::{group_vendor_only, RawCollectionInfo};

    use super::*;

    fn sample_vendor_devices() -> Vec<LogicalDevice> {
        group_vendor_only(vec![
            RawCollectionInfo {
                path: CString::new("vgn-ff02").unwrap(),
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
                path: CString::new("vgn-ff04").unwrap(),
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
                path: CString::new("unknown-ff01").unwrap(),
                vendor_id: 0x1A2C,
                product_id: 0x7FFF,
                serial: String::new(),
                product: "2.4G Wireless Device".to_string(),
                manufacturer: String::new(),
                usage_page: 0xFF01,
                usage: 0x0001,
                interface: 2,
            },
        ])
    }

    #[test]
    fn full_30s_scan_lifecycle_surfaces_only_unrecognized_vendor_candidates() {
        let mut sm = UnknownScanStateMachine::new();
        let devices = sample_vendor_devices();

        let idle = sm.step_json(None, &devices, 1_000);
        assert_eq!(idle.status, UnknownScanStatus::Idle);
        assert!(idle.candidates.is_empty());

        let started = sm.step_json(Some(r#"{"action":"start"}"#), &devices, 1_000);
        assert_eq!(started.status, UnknownScanStatus::Scanning);
        assert_eq!(started.remaining_sec, 30);
        assert_eq!(started.candidates.len(), 1);
        assert_eq!(started.candidates[0].vendor_hex, "0x1A2C");
        assert_eq!(started.candidates[0].product_hex, "0x7FFF");
        assert_eq!(started.candidates[0].usage_pages, vec![0xFF01]);

        let mid = sm.step_json(Some(r#"{"action":"poll"}"#), &devices, 1_012);
        assert_eq!(mid.status, UnknownScanStatus::Scanning);
        assert_eq!(mid.elapsed_sec, 12);
        assert_eq!(mid.remaining_sec, 18);

        let done = sm.step_json(Some(r#"{"action":"step"}"#), &devices, 1_030);
        assert_eq!(done.status, UnknownScanStatus::Completed);
        assert_eq!(done.remaining_sec, 0);
        assert_eq!(done.elapsed_sec, 30);
        assert_eq!(done.candidates.len(), 1);

        let reset = sm.step_json(Some(r#"{"action":"reset"}"#), &devices, 1_035);
        assert_eq!(reset.status, UnknownScanStatus::Idle);
        assert!(reset.candidates.is_empty());
    }

    #[test]
    fn stop_and_invalid_json_return_structured_non_panicking_responses() {
        let mut sm = UnknownScanStateMachine::new();
        let devices = sample_vendor_devices();

        let _ = sm.step_json(Some(r#"{"action":"start","durationSec":20}"#), &devices, 2_000);
        let stopped = sm.step_json(Some(r#"{"action":"stop"}"#), &devices, 2_005);
        assert_eq!(stopped.status, UnknownScanStatus::Stopped);
        assert_eq!(stopped.elapsed_sec, 5);
        assert_eq!(stopped.remaining_sec, 0);

        let bad_json = sm.step_json(Some("{not valid json"), &devices, 2_006);
        assert_eq!(bad_json.status, UnknownScanStatus::Error);
        assert!(bad_json.error.is_some());

        let unknown_verb = sm.step_json(Some(r#"{"action":"explode"}"#), &devices, 2_007);
        assert_eq!(unknown_verb.status, UnknownScanStatus::Error);
        assert!(unknown_verb
            .error
            .unwrap()
            .contains("unsupported unknown-scan action"));
    }

    #[test]
    fn vendor_and_product_filters_narrow_discovered_candidates() {
        let mut sm = UnknownScanStateMachine::new();
        let devices = sample_vendor_devices();

        let filtered_out = sm.step_json(
            Some(r#"{"action":"start","vendorId":1,"productId":2}"#),
            &devices,
            3_000,
        );
        assert_eq!(filtered_out.status, UnknownScanStatus::Scanning);
        assert!(filtered_out.candidates.is_empty());

        let matched = sm.step_json(
            Some(r#"{"action":"start","vendorId":6700,"productId":32767}"#),
            &devices,
            3_001,
        );
        assert_eq!(matched.candidates.len(), 1);
        assert_eq!(matched.candidates[0].id, "hid:1a2c:7fff");
    }
}
