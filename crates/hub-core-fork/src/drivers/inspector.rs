//! 30-second unknown 2.4GHz HID receiver differential scanner (`UnknownDeviceInspector`) and
//! live frame capture engine (macOS zero-TCC safe).
//!
//! # Zero-TCC Security Invariant
//! Unlike Windows capture tools that also probe standard desktop collections (`0x01`, `0x07`,
//! `0x0C`, `0x0D`), this macOS-hardened inspector strictly filters to Vendor-Defined HID Usage
//! Pages (`UsagePage >= 0xFF00`) via [`crate::device::is_vendor_usage_page`]. No `< 0xFF00`
//! collection is ever opened, read, written, or queried for feature reports.

use std::collections::{BTreeMap, HashMap};
use std::ffi::CStr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use super::exchange::{scale, sleep_ms};
use crate::device::is_vendor_usage_page;
use crate::{Channel, Hid, LogicalDevice, Profile, Res};

/// Default 30-second scan window (`30_000ms`), long enough for a user to power-cycle a wireless
/// peripheral so event-driven receivers emit their startup battery frame.
pub const CAPTURE_MS: u64 = 30_000;
const FEATURE_POLL_MS: u64 = 800;
const PING_MS: u64 = 1000;
const READ_SLICE_MS: u64 = 100;
const FEATURE_IDS_TO_TRY: [u8; 8] = [1, 2, 3, 4, 5, 6, 7, 8];
const FEATURE_LENGTHS_TO_TRY: [usize; 3] = [8, 16, 32];
const PROGRESS_MS: u64 = 1000;
const PING: [u8; 17] = [0; 17];

/// HID report transport category recorded during a live capture.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ReportKind {
    /// Retrieved via `get_feature_report`.
    Feature,
    /// Received asynchronously via `read_timeout`.
    Input,
}

impl ReportKind {
    /// Returns the wire string (`"feature"` or `"input"`) used by [`Profile::report_kind`].
    pub const fn as_profile_str(self) -> &'static str {
        match self {
            ReportKind::Feature => "feature",
            ReportKind::Input => "input",
        }
    }
}

/// One deduplicated HID frame captured during an inspection window.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Frame {
    /// Vendor-Defined HID Usage Page (`>= 0xFF00`).
    #[serde(default, skip_serializing_if = "is_absent")]
    pub usage_page: u16,
    /// HID Usage ID within `usage_page` (`0` when absent).
    #[serde(default, skip_serializing_if = "is_absent")]
    pub usage: u16,
    /// Whether this frame came from a feature report or an input report.
    pub report_kind: ReportKind,
    /// Report ID (byte `0` of `bytes`).
    pub report_id: u8,
    /// Raw report payload including the leading report ID.
    pub bytes: Vec<u8>,
    /// Space-separated lowercase two-digit hexadecimal rendering of `bytes`.
    pub hex: String,
    /// Number of times this exact frame was observed during the capture window.
    pub count: u64,
    /// Epoch timestamp in milliseconds when first observed.
    pub first_seen: u64,
    /// Epoch timestamp in milliseconds when last observed.
    pub last_seen: u64,
}

fn is_absent(v: &u16) -> bool {
    *v == 0
}

/// Linear conversion scale mapping raw HID byte values into `0..=100%`.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScaleConfig {
    /// Raw byte value representing `0%` (default `0.0`).
    pub scale_min: f64,
    /// Raw byte value representing `100%` (default `100.0`).
    pub scale_max: f64,
}

impl Default for ScaleConfig {
    fn default() -> Self {
        Self {
            scale_min: 0.0,
            scale_max: 100.0,
        }
    }
}

impl ScaleConfig {
    /// Constructs a custom linear scale (e.g. `0.0..=10.0` for tenths or `0.0..=255.0` for 8-bit).
    pub const fn new(scale_min: f64, scale_max: f64) -> Self {
        Self {
            scale_min,
            scale_max,
        }
    }

    /// Evaluates whether `raw` falls inside the valid non-zero battery range for this scale and
    /// converts it to a `1..=100` percentage.
    pub fn evaluate_candidate(&self, raw: u8) -> Option<u8> {
        if self.scale_max <= self.scale_min {
            return None;
        }
        let v = raw as f64;
        if v <= self.scale_min || v > self.scale_max {
            return None;
        }
        let pct = scale(v, self.scale_min, self.scale_max);
        (1..=100).contains(&pct).then_some(pct)
    }
}

/// Candidate battery byte offset discovered by [`UnknownDeviceInspector`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BatteryCandidate {
    /// Vendor-Defined Usage Page (`>= 0xFF00`) where this candidate was seen.
    pub usage_page: u16,
    /// Usage ID within `usage_page`.
    pub usage: u16,
    /// Transport kind (`input` or `feature`).
    pub report_kind: ReportKind,
    /// Report ID (`bytes[0]`).
    pub report_id: u8,
    /// Observed report length in bytes.
    pub read_length: usize,
    /// Zero-based byte offset holding the candidate battery value (`>= 1`).
    pub byte_offset: usize,
    /// Raw byte observed at `byte_offset`.
    pub raw_value: u8,
    /// Linearly scaled battery percentage (`1..=100`).
    pub percent: u8,
    /// `true` when this offset changed relative to the pre-power-cycle baseline frame.
    pub changed_from_baseline: bool,
    /// Number of observations matching this candidate.
    pub observation_count: u64,
    /// Hex dump of the full frame where this candidate was captured.
    pub sample_hex: String,
}

/// Persisted local binding rule linking an unknown receiver to a confirmed [`Profile`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InspectorRule {
    /// USB Vendor ID of the bound receiver.
    pub vendor_id: u16,
    /// USB Product ID of the bound receiver.
    pub product_id: u16,
    /// Human-readable product name at binding time.
    pub product: String,
    /// Generic driver extraction profile ready for [`crate::drivers::generic::Generic`].
    pub profile: Profile,
}

type BaselineKey = (u16, u16, ReportKind, u8);
type CandidateKey = (u16, u16, ReportKind, u8, usize);

/// 30-second differential scan state machine for unknown 2.4GHz HID receivers.
///
/// Strictly confines all observation and hardware polling to `UsagePage >= 0xFF00` channels,
/// extracts candidate byte offsets falling in `1..=100` (or custom [`ScaleConfig`]), prioritizes
/// bytes that change across power-cycling relative to idle baselines, and exports persistent
/// [`InspectorRule`] profiles readable by [`crate::drivers::generic::Generic`].
pub struct UnknownDeviceInspector {
    device: LogicalDevice,
    vendor_channels: Vec<Channel>,
    scale: ScaleConfig,
    baselines: HashMap<BaselineKey, Vec<u8>>,
    candidates: BTreeMap<CandidateKey, BatteryCandidate>,
    captured_frames: Vec<Frame>,
}

impl UnknownDeviceInspector {
    /// Creates an inspector for `device` with a configurable linear [`ScaleConfig`].
    ///
    /// Any `< 0xFF00` channels present on `device` are stripped immediately to uphold macOS
    /// zero-TCC isolation.
    pub fn new(device: LogicalDevice, scale: ScaleConfig) -> Self {
        let vendor_channels = device
            .channels
            .iter()
            .filter(|c| is_vendor_usage_page(c.usage_page))
            .cloned()
            .collect();
        Self {
            device,
            vendor_channels,
            scale,
            baselines: HashMap::new(),
            candidates: BTreeMap::new(),
            captured_frames: Vec::new(),
        }
    }

    /// Creates an inspector using the standard `0..=100` percentage scale.
    pub fn with_default_scale(device: LogicalDevice) -> Self {
        Self::new(device, ScaleConfig::default())
    }

    /// Returns the filtered Vendor-Defined (`>= 0xFF00`) channels eligible for scanning.
    pub fn vendor_channels(&self) -> &[Channel] {
        &self.vendor_channels
    }

    /// Returns all raw frames recorded by [`Self::scan_live`].
    pub fn captured_frames(&self) -> &[Frame] {
        &self.captured_frames
    }

    /// Records an idle / pre-power-cycle baseline frame for differential comparison.
    ///
    /// Silently ignores frames from non-vendor pages (`< 0xFF00`) or empty payloads.
    pub fn record_baseline_frame(
        &mut self,
        usage_page: u16,
        usage: u16,
        report_kind: ReportKind,
        bytes: &[u8],
    ) {
        if !is_vendor_usage_page(usage_page) || bytes.is_empty() {
            return;
        }
        let key = (usage_page, usage, report_kind, bytes[0]);
        self.baselines.insert(key, bytes.to_vec());
    }

    /// Feeds one observed vendor HID frame into the differential extractor and returns all
    /// candidate battery offsets extracted from this frame.
    ///
    /// Non-vendor usage pages (`< 0xFF00`) and all-zero feature reports are rejected.
    pub fn observe_frame(
        &mut self,
        usage_page: u16,
        usage: u16,
        report_kind: ReportKind,
        bytes: &[u8],
    ) -> Vec<BatteryCandidate> {
        if !is_vendor_usage_page(usage_page) || bytes.len() < 2 {
            return Vec::new();
        }
        // Ignore all-zero feature payloads (except the leading report ID).
        if report_kind == ReportKind::Feature && bytes[1..].iter().all(|&b| b == 0) {
            return Vec::new();
        }
        let report_id = bytes[0];
        let hex = format_hex(bytes);
        let baseline = self
            .baselines
            .get(&(usage_page, usage, report_kind, report_id));

        let mut extracted = Vec::new();
        for (offset, &raw) in bytes.iter().enumerate().skip(1) {
            let Some(percent) = self.scale.evaluate_candidate(raw) else {
                continue;
            };
            let changed_from_baseline = match baseline {
                Some(base) => base.get(offset).copied() != Some(raw),
                None => false,
            };
            let key = (usage_page, usage, report_kind, report_id, offset);
            let entry = self
                .candidates
                .entry(key)
                .and_modify(|c| {
                    c.raw_value = raw;
                    c.percent = percent;
                    c.read_length = bytes.len();
                    c.changed_from_baseline |= changed_from_baseline;
                    c.observation_count += 1;
                    c.sample_hex = hex.clone();
                })
                .or_insert_with(|| BatteryCandidate {
                    usage_page,
                    usage,
                    report_kind,
                    report_id,
                    read_length: bytes.len(),
                    byte_offset: offset,
                    raw_value: raw,
                    percent,
                    changed_from_baseline,
                    observation_count: 1,
                    sample_hex: hex.clone(),
                });
            extracted.push(entry.clone());
        }
        extracted
    }

    /// Processes a batch of captured [`Frame`]s into the candidate table in ascending
    /// chronological order (`last_seen`, then `first_seen`) so newer power-on readings overwrite
    /// older pre-power-cycle readings instead of the reverse.
    pub fn observe_captured_frames(&mut self, frames: &[Frame]) {
        let mut chronological: Vec<&Frame> = frames.iter().collect();
        chronological.sort_by_key(|f| (f.last_seen, f.first_seen));
        for frame in chronological {
            self.observe_frame(
                frame.usage_page,
                frame.usage,
                frame.report_kind,
                &frame.bytes,
            );
        }
    }

    /// Returns all discovered [`BatteryCandidate`]s ranked by likelihood:
    /// 1. Changed relative to idle baseline (`changed_from_baseline == true`).
    /// 2. Non-flag percentages (`>= 5%` ranked ahead of `1..=4`, which are commonly status/mode flags).
    /// 3. Input reports ahead of feature reports.
    /// 4. Lower byte offset for deterministic ordering.
    pub fn candidates(&self) -> Vec<BatteryCandidate> {
        let mut out: Vec<BatteryCandidate> = self.candidates.values().cloned().collect();
        out.sort_by(|a, b| {
            b.changed_from_baseline
                .cmp(&a.changed_from_baseline)
                .then_with(|| (b.percent >= 5).cmp(&(a.percent >= 5)))
                .then_with(|| (b.report_kind == ReportKind::Input).cmp(&(a.report_kind == ReportKind::Input)))
                .then_with(|| a.byte_offset.cmp(&b.byte_offset))
        });
        out
    }

    /// Converts a user-confirmed [`BatteryCandidate`] into a persistent [`InspectorRule`] backed
    /// by a [`Profile`] compatible with [`crate::drivers::generic::Generic`].
    pub fn bind_candidate(&self, candidate: &BatteryCandidate) -> InspectorRule {
        let profile = Profile {
            usage_page: candidate.usage_page,
            usage: (candidate.usage != 0).then_some(candidate.usage),
            report_kind: candidate.report_kind.as_profile_str().to_string(),
            report_id: candidate.report_id,
            read_length: candidate.read_length,
            trigger: (candidate.report_kind == ReportKind::Input).then(|| PING.to_vec()),
            byte_offset: candidate.byte_offset,
            scale_min: self.scale.scale_min,
            scale_max: self.scale.scale_max,
        };
        InspectorRule {
            vendor_id: self.device.vendor_id,
            product_id: self.device.product_id,
            product: self.device.product.clone(),
            profile,
        }
    }

    /// Runs a live vendor-only scan on `hid` for `duration_ms` (typically [`CAPTURE_MS`] = 30s),
    /// collecting input and non-zero feature frames and returning ranked [`BatteryCandidate`]s.
    ///
    /// # Errors
    /// Propagates fatal HID session errors (unopenable channels are skipped cleanly).
    pub fn scan_live(
        &mut self,
        hid: &mut Hid,
        duration_ms: u64,
        on_progress: &mut dyn FnMut(&[Frame]),
        cancel: &AtomicBool,
    ) -> Res<Vec<BatteryCandidate>> {
        let vendor_only_device = LogicalDevice {
            channels: self.vendor_channels.clone(),
            ..self.device.clone()
        };
        let frames = capture_for(hid, &vendor_only_device, duration_ms, on_progress, cancel)?;
        self.observe_captured_frames(&frames);
        self.captured_frames = frames;
        Ok(self.candidates())
    }
}

fn format_hex(bytes: &[u8]) -> String {
    bytes
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<Vec<_>>()
        .join(" ")
}

type Key = (u16, u16, ReportKind, u8, String);

trait Session {
    fn acquire(&mut self, path: &CStr) -> Res<()>;
    fn read(&mut self, path: &CStr, timeout_ms: i32) -> Res<Vec<u8>>;
    fn write(&mut self, path: &CStr, bytes: &[u8]) -> Res<usize>;
    fn get_feature_report(&mut self, path: &CStr, report_id: u8, length: usize) -> Res<Vec<u8>>;
    fn now_ms(&mut self) -> u64;
    fn sleep(&mut self, ms: u64);
}

struct Live<'h> {
    hid: &'h mut Hid,
    epoch_ms: u64,
    started: Instant,
}

impl Session for Live<'_> {
    fn acquire(&mut self, path: &CStr) -> Res<()> {
        self.hid.acquire(path)
    }
    fn read(&mut self, path: &CStr, timeout_ms: i32) -> Res<Vec<u8>> {
        self.hid.read(path, timeout_ms)
    }
    fn write(&mut self, path: &CStr, bytes: &[u8]) -> Res<usize> {
        self.hid.write_keeping_handle(path, bytes)
    }
    fn get_feature_report(&mut self, path: &CStr, report_id: u8, length: usize) -> Res<Vec<u8>> {
        self.hid
            .get_feature_report_keeping_handle(path, report_id, length)
    }
    fn now_ms(&mut self) -> u64 {
        self.epoch_ms + self.started.elapsed().as_millis() as u64
    }
    fn sleep(&mut self, ms: u64) {
        sleep_ms(ms)
    }
}

#[derive(Default)]
struct Seen {
    frames: Vec<Frame>,
    index: HashMap<Key, usize>,
}

impl Seen {
    fn record(
        &mut self,
        channel: &Channel,
        report_kind: ReportKind,
        report_id: u8,
        bytes: Vec<u8>,
        now: u64,
    ) {
        let hex = format_hex(&bytes);
        let key = (channel.usage_page, channel.usage, report_kind, report_id, hex);
        if let Some(&i) = self.index.get(&key) {
            let existing = &mut self.frames[i];
            existing.count += 1;
            existing.last_seen = now;
        } else {
            self.frames.push(Frame {
                usage_page: channel.usage_page,
                usage: channel.usage,
                report_kind,
                report_id,
                bytes,
                hex: key.4.clone(),
                count: 1,
                first_seen: now,
                last_seen: now,
            });
            self.index.insert(key, self.frames.len() - 1);
        }
    }

    fn snapshot(&self) -> Vec<Frame> {
        let mut out = self.frames.clone();
        out.sort_by(|a, b| b.last_seen.cmp(&a.last_seen));
        out
    }
}

struct Watch<'d> {
    channel: &'d Channel,
    listening: bool,
    supported: Vec<(u8, usize)>,
    next_feature_poll: u64,
    next_ping: u64,
}

struct Scan<'a, S: Session> {
    s: S,
    deadline: u64,
    cancel: &'a AtomicBool,
    seen: Seen,
    on_progress: &'a mut dyn FnMut(&[Frame]),
    next_progress: u64,
}

impl<S: Session> Scan<'_, S> {
    fn over(&mut self) -> bool {
        self.s.now_ms() >= self.deadline || self.cancel.load(Ordering::SeqCst)
    }

    fn tick(&mut self) {
        let now = self.s.now_ms();
        if now >= self.next_progress {
            if !self.seen.frames.is_empty() {
                (self.on_progress)(&self.seen.snapshot());
            }
            self.next_progress = now + PROGRESS_MS;
        }
    }

    fn read_feature(&mut self, channel: &Channel, id: u8, len: usize) -> bool {
        let ok = match self.s.get_feature_report(channel.path.as_c_str(), id, len) {
            Ok(bytes) => {
                let now = self.s.now_ms();
                self.seen
                    .record(channel, ReportKind::Feature, id, bytes, now);
                true
            }
            Err(_) => false,
        };
        self.tick();
        ok
    }
}

/// Captures distinct input and feature frames on `device`'s Vendor-Defined (`>= 0xFF00`) channels
/// for [`CAPTURE_MS`] (`30s`), invoking `on_progress` roughly once per second.
///
/// # Errors
/// Never returns an error under normal operation; unopenable collections are skipped cleanly.
pub fn capture(
    hid: &mut Hid,
    device: &LogicalDevice,
    on_progress: &mut dyn FnMut(&[Frame]),
    cancel: &AtomicBool,
) -> Res<Vec<Frame>> {
    capture_for(hid, device, CAPTURE_MS, on_progress, cancel)
}

/// Captures distinct input and feature frames on `device`'s Vendor-Defined (`>= 0xFF00`) channels
/// for a caller-specified `duration_ms`.
///
/// # Errors
/// Never returns an error under normal operation; unopenable collections are skipped cleanly.
pub fn capture_for(
    hid: &mut Hid,
    device: &LogicalDevice,
    duration_ms: u64,
    on_progress: &mut dyn FnMut(&[Frame]),
    cancel: &AtomicBool,
) -> Res<Vec<Frame>> {
    let epoch_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let live = Live {
        hid,
        epoch_ms,
        started: Instant::now(),
    };
    Ok(capture_with(live, device, duration_ms, true, on_progress, cancel))
}

fn capture_with<S: Session>(
    s: S,
    device: &LogicalDevice,
    duration_ms: u64,
    ping_outputs: bool,
    on_progress: &mut dyn FnMut(&[Frame]),
    cancel: &AtomicBool,
) -> Vec<Frame> {
    let mut scan = Scan {
        s,
        deadline: 0,
        cancel,
        seen: Seen::default(),
        on_progress,
        next_progress: 0,
    };
    let start = scan.s.now_ms();
    scan.deadline = start + duration_ms;
    scan.next_progress = start + PROGRESS_MS;

    // Hard zero-TCC macOS guard: ONLY Vendor-Defined Usage Pages (>= 0xFF00) are ever opened.
    let mut watches = Vec::new();
    for channel in &device.channels {
        if scan.over() {
            break;
        }
        if !is_vendor_usage_page(channel.usage_page) {
            continue;
        }
        if scan.s.acquire(channel.path.as_c_str()).is_err() {
            continue;
        }
        watches.push(Watch {
            channel,
            listening: true,
            supported: Vec::new(),
            next_feature_poll: 0,
            next_ping: 0,
        });
    }

    for id in FEATURE_IDS_TO_TRY {
        for len in FEATURE_LENGTHS_TO_TRY {
            for w in watches.iter_mut() {
                if scan.over() {
                    break;
                }
                if scan.read_feature(w.channel, id, len) {
                    w.supported.push((id, len));
                }
            }
        }
    }
    let now = scan.s.now_ms();
    for w in watches.iter_mut() {
        w.next_feature_poll = now + FEATURE_POLL_MS;
    }

    while !watches.is_empty() && !scan.over() {
        for w in watches.iter_mut() {
            if scan.over() {
                break;
            }
            let path = w.channel.path.as_c_str();
            if ping_outputs && scan.s.now_ms() >= w.next_ping {
                let _ = scan.s.write(path, &PING);
                w.next_ping = scan.s.now_ms() + PING_MS;
            }
            if scan.s.now_ms() >= w.next_feature_poll {
                for &(id, len) in &w.supported {
                    scan.read_feature(w.channel, id, len);
                }
                w.next_feature_poll = scan.s.now_ms() + FEATURE_POLL_MS;
            }
        }

        let listening = watches.iter().filter(|w| w.listening).count();
        if listening == 0 {
            if !scan.over() {
                scan.s.sleep(READ_SLICE_MS);
            }
            scan.tick();
            continue;
        }
        let slice = (READ_SLICE_MS / listening as u64).max(1) as i32;
        for w in watches.iter_mut().filter(|w| w.listening) {
            if scan.over() {
                break;
            }
            match scan.s.read(w.channel.path.as_c_str(), slice) {
                Ok(frame) => {
                    if let Some(&report_id) = frame.first() {
                        let now = scan.s.now_ms();
                        scan.seen
                            .record(w.channel, ReportKind::Input, report_id, frame, now);
                    }
                }
                Err(_) => w.listening = false,
            }
            scan.tick();
        }
    }

    scan.seen.snapshot()
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;

    use super::*;
    use crate::device::test_device;
    use crate::hid::{ERR_GET_FEATURE, ERR_READ, ERR_WRITE};

    type ReadFn = Box<dyn FnMut(&mut Counts) -> Res<Vec<u8>>>;
    type FeatureFn = Box<dyn FnMut(u8, usize) -> Res<Vec<u8>>>;

    #[derive(Default, Debug)]
    struct Counts {
        reads: usize,
        writes: Vec<(String, Vec<u8>)>,
        feature_calls: usize,
        reads_by_path: HashMap<String, usize>,
    }

    struct Fake<'c> {
        read: ReadFn,
        feature: FeatureFn,
        write_error: bool,
        open_error: Option<&'static str>,
        clock: u64,
        counts: Counts,
        cancel_at_read: Option<(usize, &'c AtomicBool)>,
        log: &'c Cell<usize>,
    }

    const T0: u64 = 1_764_000_000_000;

    impl<'c> Fake<'c> {
        fn new(
            log: &'c Cell<usize>,
            read: impl FnMut(&mut Counts) -> Res<Vec<u8>> + 'static,
            feature: impl FnMut(u8, usize) -> Res<Vec<u8>> + 'static,
        ) -> Self {
            Fake {
                read: Box::new(read),
                feature: Box::new(feature),
                write_error: false,
                open_error: None,
                clock: T0,
                counts: Counts::default(),
                cancel_at_read: None,
                log,
            }
        }
    }

    impl Session for &mut Fake<'_> {
        fn acquire(&mut self, _path: &CStr) -> Res<()> {
            self.open_error.map_or(Ok(()), |e| Err(e.to_string()))
        }
        fn read(&mut self, path: &CStr, timeout_ms: i32) -> Res<Vec<u8>> {
            self.counts.reads += 1;
            *self
                .counts
                .reads_by_path
                .entry(path.to_string_lossy().into_owned())
                .or_default() += 1;
            self.clock += timeout_ms as u64;
            if let Some((n, flag)) = self.cancel_at_read {
                if self.counts.reads == n {
                    flag.store(true, Ordering::SeqCst);
                }
            }
            (self.read)(&mut self.counts)
        }
        fn write(&mut self, path: &CStr, bytes: &[u8]) -> Res<usize> {
            self.counts
                .writes
                .push((path.to_string_lossy().into_owned(), bytes.to_vec()));
            if self.write_error {
                Err(ERR_WRITE.into())
            } else {
                Ok(bytes.len())
            }
        }
        fn get_feature_report(&mut self, _path: &CStr, report_id: u8, length: usize) -> Res<Vec<u8>> {
            self.counts.feature_calls += 1;
            (self.feature)(report_id, length)
        }
        fn now_ms(&mut self) -> u64 {
            self.clock
        }
        fn sleep(&mut self, ms: u64) {
            self.log.set(self.log.get() + 1);
            self.clock += ms;
        }
    }

    fn scan(fake: &mut Fake, device: &LogicalDevice, cancel: &AtomicBool) -> Vec<Frame> {
        capture_with(fake, device, CAPTURE_MS, true, &mut |_| {}, cancel)
    }

    fn one(page: u16, usage: u16) -> LogicalDevice {
        test_device(1, 2, "x", &[(page, usage)])
    }

    fn invalid(_: u8, _: usize) -> Res<Vec<u8>> {
        Err(ERR_GET_FEATURE.into())
    }

    #[test]
    fn openspec_scenario_unknown_1a2c_7fff_power_cycle_extracts_offset_2_at_75_percent() {
        let dev = test_device(
            0x1A2C,
            0x7FFF,
            "2.4G Wireless Device",
            &[(0x0001, 0x0006), (0xFF01, 0x0001)],
        );
        let mut inspector = UnknownDeviceInspector::with_default_scale(dev);
        // Zero-TCC guard stripped 0x0001:0x0006, keeping only 0xFF01:0x0001.
        assert_eq!(inspector.vendor_channels().len(), 1);
        assert_eq!(inspector.vendor_channels()[0].usage_page, 0xFF01);

        // Baseline idle frame before power cycling.
        inspector.record_baseline_frame(0xFF01, 0x0001, ReportKind::Input, &[0x04, 0x01, 0x00, 0x00]);
        // Power-on broadcast frame from OpenSpec scenario: [0x04, 0x01, 0x4B, 0x00] (0x4B == 75%).
        inspector.observe_frame(0xFF01, 0x0001, ReportKind::Input, &[0x04, 0x01, 0x4B, 0x00]);

        let candidates = inspector.candidates();
        assert!(!candidates.is_empty());
        assert_eq!(candidates[0].byte_offset, 2);
        assert_eq!(candidates[0].raw_value, 0x4B);
        assert_eq!(candidates[0].percent, 75);
        assert!(candidates[0].changed_from_baseline);

        // Binding converts candidate into a persistent Profile readable by generic::frame_to_reading.
        let rule = inspector.bind_candidate(&candidates[0]);
        assert_eq!(rule.vendor_id, 0x1A2C);
        assert_eq!(rule.product_id, 0x7FFF);
        let json = serde_json::to_string(&rule).unwrap();
        let restored: InspectorRule = serde_json::from_str(&json).unwrap();
        let reading =
            crate::drivers::generic::frame_to_reading(&[0x04, 0x01, 0x4B, 0x00], &restored.profile)
                .unwrap();
        assert_eq!(reading.capacity, 75);
    }

    #[test]
    fn custom_scale_config_converts_tenths_and_rejects_non_vendor_pages() {
        let dev = test_device(0x25A7, 0xFA4A, "Tenths Receiver", &[(0xFF02, 0x0002)]);
        let mut inspector = UnknownDeviceInspector::new(dev, ScaleConfig::new(0.0, 10.0));
        // Non-vendor page frames are strictly rejected.
        assert!(inspector
            .observe_frame(0x0001, 0x0002, ReportKind::Input, &[0x01, 0x07])
            .is_empty());
        // All-zero feature report is ignored.
        assert!(inspector
            .observe_frame(0xFF02, 0x0002, ReportKind::Feature, &[0x03, 0x00, 0x00])
            .is_empty());
        // Tenths value 7 -> 70%.
        let found = inspector.observe_frame(0xFF02, 0x0002, ReportKind::Input, &[0x09, 0x07]);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].percent, 70);
    }

    #[test]
    fn non_vendor_collections_are_never_opened_read_or_written_on_macos() {
        let sleeps = Cell::new(0);
        let mut fake = Fake::new(
            &sleeps,
            |_| panic!("must not read standard collection"),
            |_, _| panic!("must not query feature report on standard collection"),
        );
        let device = test_device(0x1A2C, 0x7FFF, "2.4G Wireless", &[(0x0001, 0x0006), (0x000C, 0x0001)]);
        let frames = scan(&mut fake, &device, &AtomicBool::new(false));
        assert!(frames.is_empty());
        assert_eq!(fake.counts.reads, 0);
        assert_eq!(fake.counts.feature_calls, 0);
        assert!(fake.counts.writes.is_empty());
    }

    #[test]
    fn a_collection_with_no_input_reports_keeps_having_its_feature_reports_polled() {
        let sleeps = Cell::new(0);
        let mut fake = Fake::new(
            &sleeps,
            |_| Err(ERR_READ.into()),
            |id, len| {
                if id == 3 && len == 8 {
                    Ok(vec![3, 90, 0, 0, 0, 0, 0, 0])
                } else {
                    invalid(id, len)
                }
            },
        );
        let frames = scan(&mut fake, &one(0xff04, 2), &AtomicBool::new(false));
        assert_eq!(frames.len(), 1);
        assert!((35..=40).contains(&frames[0].count));
        assert_eq!(fake.counts.reads, 1);
    }

    #[test]
    fn a_cancelled_scan_stops_right_away_and_keeps_what_it_saw() {
        let sleeps = Cell::new(0);
        let cancel = AtomicBool::new(false);
        let mut fake = Fake::new(&sleeps, |_| Ok(vec![1, 50, 0, 0]), invalid);
        fake.cancel_at_read = Some((5, &cancel));
        let frames = scan(&mut fake, &one(0xff00, 1), &cancel);
        assert!(fake.counts.reads <= 6);
        assert_eq!(frames.len(), 1);
    }

    #[test]
    fn a_full_scan_reads_about_300_times_and_ends_at_30_seconds() {
        let sleeps = Cell::new(0);
        let mut fake = Fake::new(&sleeps, |_| Ok(vec![]), invalid);
        scan(&mut fake, &one(0xff00, 1), &AtomicBool::new(false));
        assert_eq!(fake.counts.reads, 300);
        assert_eq!(fake.clock - T0, CAPTURE_MS);
        assert_eq!(fake.counts.feature_calls, 24);
    }

    #[test]
    fn vendor_collections_get_a_17_byte_zero_ping_every_second_even_if_refused() {
        let sleeps = Cell::new(0);
        let mut fake = Fake::new(&sleeps, |_| Ok(vec![2, 64]), invalid);
        fake.write_error = true;
        let frames = scan(&mut fake, &one(0xff00, 1), &AtomicBool::new(false));
        assert_eq!(fake.counts.writes.len(), 30);
        assert!(fake.counts.writes.iter().all(|(_, b)| b == &vec![0u8; 17]));
        assert_eq!(frames.len(), 1);
        assert!(frames[0].count >= 290);
    }

    #[test]
    fn observe_captured_frames_applies_chronological_order_so_newer_frame_wins() {
        let dev = test_device(0x1A2C, 0x7FFF, "2.4G Wireless Device", &[(0xFF01, 0x0001)]);
        let mut inspector = UnknownDeviceInspector::with_default_scale(dev);
        // Simulate newest-first snapshot returned by capture_for().
        let newest_first = vec![
            Frame {
                usage_page: 0xFF01,
                usage: 0x0001,
                report_kind: ReportKind::Input,
                report_id: 0x04,
                bytes: vec![0x04, 0x01, 0x4B, 0x00],
                hex: "04 01 4b 00".into(),
                count: 1,
                first_seen: T0 + 2000,
                last_seen: T0 + 2000,
            },
            Frame {
                usage_page: 0xFF01,
                usage: 0x0001,
                report_kind: ReportKind::Input,
                report_id: 0x04,
                bytes: vec![0x04, 0x01, 0x28, 0x00],
                hex: "04 01 28 00".into(),
                count: 1,
                first_seen: T0 + 500,
                last_seen: T0 + 500,
            },
        ];
        inspector.observe_captured_frames(&newest_first);
        let c = inspector
            .candidates()
            .into_iter()
            .find(|c| c.byte_offset == 2)
            .unwrap();
        assert_eq!(c.raw_value, 0x4B);
        assert_eq!(c.percent, 75);
        assert_eq!(c.observation_count, 2);
    }

    #[test]
    fn frames_serialize_to_expected_camel_case_json() {
        let channel = Channel {
            path: c"p".to_owned(),
            usage_page: 0xff00,
            usage: 1,
            interface: 0,
        };
        let mut seen = Seen::default();
        seen.record(&channel, ReportKind::Feature, 3, vec![3, 0xab, 0], T0);
        let json = serde_json::to_value(&seen.snapshot()[0]).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "usagePage": 65280, "usage": 1, "reportKind": "feature", "reportId": 3,
                "bytes": [3, 171, 0], "hex": "03 ab 00", "count": 1, "firstSeen": T0, "lastSeen": T0,
            })
        );
    }
}
