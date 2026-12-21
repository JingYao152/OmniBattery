import Foundation

/// Single timestamped battery telemetry point persisted inside `battery-history.v1.json`.
///
/// Immutable value type safe to pass across `@MainActor` SwiftUI views, background collectors,
/// and non-isolated `WidgetKit` timeline providers (`Sendable`).
public struct BatteryHistorySample: Codable, Equatable, Sendable {
    /// Unix timestamp (seconds) when this hardware reading was observed.
    public let timestampUnix: UInt64
    /// Clamped state-of-charge percentage (`0...100`).
    public let capacityPct: UInt8
    /// Normalized charging direction at the time of sampling.
    public let chargingState: ChargingState
    /// Reachability or light-sleep presence state at the time of sampling.
    public let presence: PresenceState

    /// Creates a normalized battery history sample with `capacityPct` clamped to `0...100`.
    ///
    /// - Parameters:
    ///   - timestampUnix: Unix timestamp in seconds.
    ///   - capacityPct: Battery percentage (`0...100`; values above `100` are clamped).
    ///   - chargingState: Charging direction (`discharging`, `charging`, `full`, or `unknown`).
    ///   - presence: Reachability state (`online`, `asleep`, or `offline`).
    public init(
        timestampUnix: UInt64,
        capacityPct: UInt8,
        chargingState: ChargingState = .discharging,
        presence: PresenceState = .online
    ) {
        self.timestampUnix = timestampUnix
        self.capacityPct = min(capacityPct, 100)
        self.chargingState = chargingState
        self.presence = presence
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUnix
        case capacityPct
        case chargingState
        case presence
    }

    /// Decodes a sample defensively, clamping `capacityPct` to `0...100` and providing
    /// backward-compatible defaults when optional metadata keys are omitted.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.timestampUnix = try container.decode(UInt64.self, forKey: .timestampUnix)
        let rawPct = try container.decode(UInt8.self, forKey: .capacityPct)
        self.capacityPct = min(rawPct, 100)
        self.chargingState = try container.decodeIfPresent(ChargingState.self, forKey: .chargingState) ?? .unknown
        self.presence = try container.decodeIfPresent(PresenceState.self, forKey: .presence) ?? .online
    }
}

/// Conservative discharge rate and remaining-runtime estimate derived from a continuous
/// post-charge discharge segment.
///
/// Immutable `Sendable` value emitted only when the active segment satisfies all anti-noise
/// guardrails (`>= 3` samples, `>= 1800s` continuous discharge span, and `>= 3%` cumulative drop).
public struct DischargeEstimate: Equatable, Sendable {
    /// Conservative discharge rate in percentage points per hour (`%/h`, strictly `> 0`).
    public let drainPercentPerHour: Double
    /// Conservative estimated runtime remaining until `0%` in seconds (`>= 0`).
    public let estimatedRemainingSeconds: TimeInterval
    /// Number of samples contributing to the active discharge segment (`>= 3`).
    public let sampleCount: Int
    /// Elapsed wall-clock duration of the active discharge segment in seconds (`>= 1800`).
    public let spanSeconds: UInt64
    /// Cumulative battery percentage drop from segment start to segment end (`>= 3`).
    public let cumulativeDropPercent: Int
    /// Unix timestamp (seconds) of the first sample in the active discharge segment.
    public let segmentStartUnix: UInt64
    /// Unix timestamp (seconds) of the latest sample in the active discharge segment.
    public let segmentEndUnix: UInt64
    /// `true` when the active discharge segment spans one or more light-sleep (`.asleep`) samples.
    public let includesAsleepSamples: Bool

    /// Conservative estimated runtime remaining in hours (`estimatedRemainingSeconds / 3600`).
    public var estimatedRemainingHours: Double {
        estimatedRemainingSeconds / 3600.0
    }

    /// Creates a validated conservative discharge estimate.
    ///
    /// - Parameters:
    ///   - drainPercentPerHour: Conservative discharge slope in `%/h` (`> 0`).
    ///   - estimatedRemainingSeconds: Estimated remaining runtime to `0%` in seconds (`>= 0`).
    ///   - sampleCount: Sample count in the active segment.
    ///   - spanSeconds: Elapsed duration of the active segment in seconds.
    ///   - cumulativeDropPercent: Net percentage drop across the active segment.
    ///   - segmentStartUnix: Start timestamp of the active segment.
    ///   - segmentEndUnix: End timestamp of the active segment.
    ///   - includesAsleepSamples: Whether any sample in the segment was `.asleep`.
    public init(
        drainPercentPerHour: Double,
        estimatedRemainingSeconds: TimeInterval,
        sampleCount: Int,
        spanSeconds: UInt64,
        cumulativeDropPercent: Int,
        segmentStartUnix: UInt64,
        segmentEndUnix: UInt64,
        includesAsleepSamples: Bool
    ) {
        self.drainPercentPerHour = drainPercentPerHour
        self.estimatedRemainingSeconds = estimatedRemainingSeconds
        self.sampleCount = sampleCount
        self.spanSeconds = spanSeconds
        self.cumulativeDropPercent = cumulativeDropPercent
        self.segmentStartUnix = segmentStartUnix
        self.segmentEndUnix = segmentEndUnix
        self.includesAsleepSamples = includesAsleepSamples
    }
}

/// Top-level versioned JSON archive persisted inside `battery-history.v1.json`.
///
/// Immutable value container (`Sendable`) holding bounded per-device ring buffers keyed by
/// `UnifiedDeviceSnapshot.id`.
public struct BatteryHistoryArchive: Codable, Equatable, Sendable {
    /// Current on-disk wire-format schema version (`1`).
    public static let currentSchemaVersion: UInt32 = 1

    /// Schema version integer for forward/backward compatibility checks.
    public var schemaVersion: UInt32
    /// Unix timestamp (seconds) when this archive was last updated.
    public var updatedAtUnix: UInt64
    /// Per-device chronological ring buffers keyed by `UnifiedDeviceSnapshot.id`.
    public var seriesByDeviceID: [String: [BatteryHistorySample]]

    /// Creates a `BatteryHistoryArchive`.
    ///
    /// - Parameters:
    ///   - schemaVersion: Wire schema version (defaults to `currentSchemaVersion`).
    ///   - updatedAtUnix: Last modification Unix timestamp in seconds.
    ///   - seriesByDeviceID: Map of device identifiers to chronological sample arrays.
    public init(
        schemaVersion: UInt32 = currentSchemaVersion,
        updatedAtUnix: UInt64 = 0,
        seriesByDeviceID: [String: [BatteryHistorySample]] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAtUnix = updatedAtUnix
        self.seriesByDeviceID = seriesByDeviceID
    }

    /// Returns an empty baseline archive at `currentSchemaVersion`.
    public static func empty(updatedAtUnix: UInt64 = 0) -> BatteryHistoryArchive {
        BatteryHistoryArchive(
            schemaVersion: currentSchemaVersion,
            updatedAtUnix: updatedAtUnix,
            seriesByDeviceID: [:]
        )
    }
}

/// Pure, stateless conservative piecewise discharge slope estimator.
///
/// Safe to invoke from any concurrency domain (`Sendable`). Splits discharge segments on every
/// external-power boundary (`.charging` or `.full`) or `>= 2%` upward battery rebound, and refuses
/// to fabricate predictions whenever the trailing segment has fewer than `3` points, spans less
/// than `1800s` (30 minutes), or dropped less than `3%`.
public enum DischargeSlopeEstimator: Sendable {
    /// Minimum sample count (`3`) required inside the active discharge segment.
    public static let minimumSampleCount: Int = 3
    /// Minimum continuous discharge span (`1800s` = 30 minutes) required before emitting an estimate.
    public static let minimumDurationSeconds: UInt64 = 1_800
    /// Minimum cumulative percentage drop (`3%`) required to suppress ADC jitter and micro-fluctuations.
    public static let minimumCumulativeDropPercent: Int = 3
    /// Upward percentage rebound threshold (`2%`) that automatically starts a fresh discharge segment.
    public static let chargeReboundSplitThresholdPercent: Int = 2

    /// Returns `true` when `state` represents an external-power / non-discharging state
    /// (`.charging` or `.full`) that must reset any active discharge segment.
    public static func isExternalPowerState(_ state: ChargingState) -> Bool {
        state == .charging || state == .full
    }

    /// Extracts the trailing continuous non-charging discharge segment from `samples`.
    ///
    /// Samples are sorted chronologically by `timestampUnix` (preserving input order for ties).
    /// Any sample in an external-power state (`chargingState == .charging` or `.full`) terminates
    /// prior segments and is excluded; any upward jump `>= 2%` relative to the previous point or
    /// the current segment minimum starts a fresh segment at the rebounding sample.
    ///
    /// - Parameter samples: Historical samples for a single device.
    /// - Returns: Trailing continuous discharge segment, or `[]` when the latest state is `.charging` or `.full`.
    public static func activeDischargeSegment(from samples: [BatteryHistorySample]) -> [BatteryHistorySample] {
        guard !samples.isEmpty else { return [] }

        let ordered = samples.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.timestampUnix != rhs.element.timestampUnix {
                    return lhs.element.timestampUnix < rhs.element.timestampUnix
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        var segment: [BatteryHistorySample] = []
        var segmentMinPct: UInt8 = 100

        for sample in ordered {
            if isExternalPowerState(sample.chargingState) {
                segment.removeAll(keepingCapacity: true)
                segmentMinPct = 100
                continue
            }

            if let previous = segment.last {
                let stepRise = Int(sample.capacityPct) - Int(previous.capacityPct)
                let troughRise = Int(sample.capacityPct) - Int(segmentMinPct)
                if stepRise >= chargeReboundSplitThresholdPercent
                    || troughRise >= chargeReboundSplitThresholdPercent
                {
                    segment = [sample]
                    segmentMinPct = sample.capacityPct
                    continue
                }
            }

            segment.append(sample)
            if sample.capacityPct < segmentMinPct {
                segmentMinPct = sample.capacityPct
            }
        }

        return segment
    }

    /// Computes a conservative discharge rate and remaining-runtime estimate from `samples`.
    ///
    /// Evaluates both the net endpoint drain rate and the ordinary least-squares (OLS) linear
    /// regression slope over the trailing discharge segment, selecting the faster (more
    /// conservative) positive drain rate so remaining runtime is never over-promised.
    ///
    /// - Parameter samples: Historical samples for a single device.
    /// - Returns: A `DischargeEstimate` when all guardrails pass, or `nil` when data is insufficient,
    ///   currently charging, recently reset by a `>= 2%` rebound, or showing `< 3%` drop.
    public static func estimate(from samples: [BatteryHistorySample]) -> DischargeEstimate? {
        let segment = activeDischargeSegment(from: samples)
        guard segment.count >= minimumSampleCount,
              let first = segment.first,
              let last = segment.last,
              last.timestampUnix > first.timestampUnix
        else {
            return nil
        }

        let spanSeconds = last.timestampUnix - first.timestampUnix
        guard spanSeconds >= minimumDurationSeconds else {
            return nil
        }

        let dropPercent = Int(first.capacityPct) - Int(last.capacityPct)
        guard dropPercent >= minimumCumulativeDropPercent else {
            return nil
        }

        let spanHours = Double(spanSeconds) / 3600.0
        guard spanHours > 0 else { return nil }

        let endpointDrainPctPerHour = Double(dropPercent) / spanHours
        let olsDrainPctPerHour = ordinaryLeastSquaresDrainRate(in: segment, originUnix: first.timestampUnix)
        let conservativeDrainPctPerHour = max(endpointDrainPctPerHour, max(0.0, olsDrainPctPerHour))
        guard conservativeDrainPctPerHour.isFinite, conservativeDrainPctPerHour > 0 else {
            return nil
        }

        let remainingHours = Double(last.capacityPct) / conservativeDrainPctPerHour
        let remainingSeconds = max(0.0, remainingHours * 3600.0)
        guard remainingSeconds.isFinite else { return nil }

        return DischargeEstimate(
            drainPercentPerHour: conservativeDrainPctPerHour,
            estimatedRemainingSeconds: remainingSeconds,
            sampleCount: segment.count,
            spanSeconds: spanSeconds,
            cumulativeDropPercent: dropPercent,
            segmentStartUnix: first.timestampUnix,
            segmentEndUnix: last.timestampUnix,
            includesAsleepSamples: segment.contains(where: { $0.presence == .asleep })
        )
    }

    private static func ordinaryLeastSquaresDrainRate(
        in segment: [BatteryHistorySample],
        originUnix: UInt64
    ) -> Double {
        let count = Double(segment.count)
        guard count >= 2 else { return 0 }

        var sumX = 0.0
        var sumY = 0.0
        for sample in segment {
            sumX += Double(sample.timestampUnix - originUnix) / 3600.0
            sumY += Double(sample.capacityPct)
        }
        let meanX = sumX / count
        let meanY = sumY / count

        var numerator = 0.0
        var denominator = 0.0
        for sample in segment {
            let dx = (Double(sample.timestampUnix - originUnix) / 3600.0) - meanX
            let dy = Double(sample.capacityPct) - meanY
            numerator += dx * dy
            denominator += dx * dx
        }

        guard denominator > 0 else { return 0 }
        let slopePctPerHour = numerator / denominator
        return -slopePctPerHour
    }
}

/// Pure local, offline ring-buffer battery history store backed by atomic JSON persistence
/// (`battery-history.v1.json`) inside the shared App Group container.
///
/// Concurrency safety: All mutable in-memory state (`archive`, `recoveredFromCorruption`) is
/// synchronized by `lock`, and all disk I/O (`reloadFromDisk`, atomic writes) is serialized by a
/// dedicated `ioLock` using strict lock ordering (`ioLock` outer, `lock` inner) so concurrent
/// callers can never overwrite newer disk state with a stale snapshot. Safe to share across
/// `@MainActor` SwiftUI stores, background polling tasks, and non-isolated `WidgetKit` timeline
/// providers (`@unchecked Sendable`).
public final class BatteryHistoryStore: @unchecked Sendable {
    /// Versioned JSON filename persisted inside `AppGroupStore.containerURL()`.
    public static let historyFileName = "battery-history.v1.json"
    /// Maximum number of retained samples per device (`96` points).
    public static let maxSamplesPerDevice: Int = 96
    /// Sliding retention horizon in seconds (`72h` = `259_200s`).
    public static let retentionWindowSeconds: UInt64 = 72 * 3600
    /// Minimum elapsed interval (`900s` = 15 minutes) to record an unchanged battery percentage.
    public static let minimumSampleIntervalSeconds: UInt64 = 900
    /// Minimum battery percentage delta (`1%`) that immediately qualifies a new sample.
    public static let minimumSampleDeltaPercent: Int = 1

    /// Backing JSON file URL for atomic persistence.
    public let fileURL: URL

    private let ioLock = NSLock()
    private let lock = NSLock()
    private let autoPersist: Bool
    private var archive: BatteryHistoryArchive
    private var recoveredFromCorruption: Bool

    /// Resolves the default shared `battery-history.v1.json` path inside `AppGroupStore.containerURL()`.
    public static func defaultFileURL() -> URL {
        AppGroupStore.containerURL().appendingPathComponent(historyFileName, isDirectory: false)
    }

    /// Initializes a local ring-buffer history store, loading and sanitizing any existing archive at
    /// `fileURL` and gracefully falling back to an empty archive if the file is absent or corrupt.
    ///
    /// - Parameters:
    ///   - fileURL: Target JSON file path (defaults to `defaultFileURL()`).
    ///   - autoPersist: When `true`, mutating `record(...)` calls atomically persist changes to disk.
    public init(fileURL: URL = BatteryHistoryStore.defaultFileURL(), autoPersist: Bool = true) {
        self.fileURL = fileURL
        self.autoPersist = autoPersist
        let (loaded, wasCorrupt) = Self.loadArchiveWithStatus(from: fileURL)
        self.archive = loaded
        self.recoveredFromCorruption = wasCorrupt
    }

    /// `true` when the most recent disk load encountered unreadable or malformed JSON and
    /// gracefully degraded to an empty history archive.
    public var didRecoverFromCorruptFile: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recoveredFromCorruption
    }

    /// Returns an immutable value snapshot of the current in-memory history archive.
    public var archiveSnapshot: BatteryHistoryArchive {
        lock.lock()
        defer { lock.unlock() }
        return archive
    }

    /// Reloads the archive from `fileURL`, gracefully falling back to an empty archive if missing
    /// or corrupt. Serialized by `ioLock` so reloads never interleave with in-flight writes.
    ///
    /// - Returns: The loaded (and sanitized) `BatteryHistoryArchive`.
    @discardableResult
    public func reloadFromDisk() -> BatteryHistoryArchive {
        ioLock.lock()
        defer { ioLock.unlock() }

        let (loaded, wasCorrupt) = Self.loadArchiveWithStatus(from: fileURL)
        lock.lock()
        archive = loaded
        recoveredFromCorruption = wasCorrupt
        lock.unlock()
        return loaded
    }

    /// Evaluates and conditionally appends a battery sample for `device` into its per-device
    /// `96`-point / `72h` ring buffer.
    ///
    /// Sampling contract:
    /// - Rejects devices where `!device.hasKnownReading || device.presence == .offline`.
    /// - Rejects out-of-order samples whose timestamp precedes the device's latest recorded sample.
    /// - Records a point when no prior sample exists, `|Δ%| >= 1%`, elapsed time `>= 900s`, or the
    ///   device enters/exits an external-power state (`.charging` or `.full`) so charging and
    ///   unplugging boundaries split discharge segments cleanly.
    ///
    /// - Parameters:
    ///   - device: Normalized hardware battery snapshot.
    ///   - timestampUnix: Optional timestamp override (defaults to `device.lastUpdatedUnix`, or
    ///     current wall-clock Unix time when `device.lastUpdatedUnix == 0`).
    ///   - persist: Optional persistence override (defaults to the store's `autoPersist` setting).
    /// - Returns: `true` if the ring buffer was mutated; `false` if the sample was skipped.
    @discardableResult
    public func record(
        device: UnifiedDeviceSnapshot,
        at timestampUnix: UInt64? = nil,
        persist: Bool? = nil
    ) -> Bool {
        guard device.hasKnownReading, device.presence != .offline else {
            return false
        }

        let effectiveTimestamp = timestampUnix
            ?? (device.lastUpdatedUnix > 0
                ? device.lastUpdatedUnix
                : UInt64(max(0, Date().timeIntervalSince1970)))

        let candidate = BatteryHistorySample(
            timestampUnix: effectiveTimestamp,
            capacityPct: device.capacityPct,
            chargingState: device.chargingState,
            presence: device.presence
        )

        let shouldWrite = persist ?? autoPersist

        lock.lock()
        let mutated = appendSampleLocked(
            candidate,
            for: device.id,
            pruningReferenceUnix: effectiveTimestamp
        )
        if mutated {
            archive.updatedAtUnix = max(archive.updatedAtUnix, effectiveTimestamp)
        }
        lock.unlock()

        if mutated && shouldWrite {
            try? persistLatestSerialized()
        }
        return mutated
    }

    /// Records all eligible devices from an aggregate `UnifiedSnapshot` and performs at most one
    /// serialized atomic disk write for the batch.
    ///
    /// - Parameters:
    ///   - snapshot: Aggregate snapshot produced by collectors.
    ///   - persist: Optional persistence override (defaults to the store's `autoPersist` setting).
    /// - Returns: Count of devices whose ring buffer was updated.
    @discardableResult
    public func record(snapshot: UnifiedSnapshot, persist: Bool? = nil) -> Int {
        let shouldWrite = persist ?? autoPersist
        let fallbackNowUnix = snapshot.generatedAtUnix > 0
            ? snapshot.generatedAtUnix
            : UInt64(max(0, Date().timeIntervalSince1970))
        var updatedCount = 0

        lock.lock()
        for device in snapshot.devices {
            guard device.hasKnownReading, device.presence != .offline else {
                continue
            }
            let effectiveTimestamp = device.lastUpdatedUnix > 0
                ? device.lastUpdatedUnix
                : fallbackNowUnix
            let pruningRef = max(fallbackNowUnix, effectiveTimestamp)
            let sample = BatteryHistorySample(
                timestampUnix: effectiveTimestamp,
                capacityPct: device.capacityPct,
                chargingState: device.chargingState,
                presence: device.presence
            )
            if appendSampleLocked(sample, for: device.id, pruningReferenceUnix: pruningRef) {
                updatedCount += 1
                archive.updatedAtUnix = max(archive.updatedAtUnix, effectiveTimestamp)
            }
        }
        if updatedCount > 0 {
            archive.updatedAtUnix = max(archive.updatedAtUnix, fallbackNowUnix)
        }
        lock.unlock()

        if updatedCount > 0 && shouldWrite {
            try? persistLatestSerialized()
        }
        return updatedCount
    }

    /// Returns retained chronological samples for `deviceID`, optionally filtered against `nowUnix`
    /// using the `72h` sliding window.
    ///
    /// - Parameters:
    ///   - deviceID: Target `UnifiedDeviceSnapshot.id`.
    ///   - nowUnix: Optional current Unix timestamp to drop samples older than `72h` at read time.
    /// - Returns: Chronologically ordered `[BatteryHistorySample]` (at most `96` points).
    public func samples(for deviceID: String, nowUnix: UInt64? = nil) -> [BatteryHistorySample] {
        lock.lock()
        let raw = archive.seriesByDeviceID[deviceID] ?? []
        lock.unlock()

        guard let nowUnix else { return raw }
        let cutoff = Self.windowCutoff(for: nowUnix)
        return raw.filter { $0.timestampUnix >= cutoff }
    }

    /// Computes a conservative discharge estimate for `deviceID` from its retained ring buffer.
    ///
    /// - Parameters:
    ///   - deviceID: Target `UnifiedDeviceSnapshot.id`.
    ///   - nowUnix: Optional current Unix timestamp to enforce the `72h` sliding window at read time.
    /// - Returns: A `DischargeEstimate` when all guardrails pass, otherwise `nil`.
    public func estimateDischarge(for deviceID: String, nowUnix: UInt64? = nil) -> DischargeEstimate? {
        DischargeSlopeEstimator.estimate(from: samples(for: deviceID, nowUnix: nowUnix))
    }

    /// Atomically persists the latest in-memory archive to `fileURL` without leaving `.tmp` residue.
    ///
    /// Serialized by `ioLock` so concurrent writers always persist the newest state monotonically.
    ///
    /// - Throws: File-system or JSON encoding errors if the destination directory is not writable.
    public func persist() throws {
        try persistLatestSerialized()
    }

    /// Removes all history for `deviceID`, optionally persisting the update atomically.
    ///
    /// - Parameters:
    ///   - deviceID: Target `UnifiedDeviceSnapshot.id`.
    ///   - persist: Optional persistence override (defaults to `autoPersist`).
    public func removeHistory(for deviceID: String, persist: Bool? = nil) {
        let shouldWrite = persist ?? autoPersist

        lock.lock()
        let removed = archive.seriesByDeviceID.removeValue(forKey: deviceID) != nil
        lock.unlock()

        if removed && shouldWrite {
            try? persistLatestSerialized()
        }
    }

    /// Serializes disk persistence via `ioLock` (outer) -> `lock` (inner), always reading the
    /// freshest `archive` snapshot right before writing so out-of-order stale writes are impossible.
    private func persistLatestSerialized() throws {
        ioLock.lock()
        defer { ioLock.unlock() }

        lock.lock()
        let latest = archive
        lock.unlock()

        try Self.writeArchiveAtomically(latest, to: fileURL)
    }

    /// Reads and sanitizes a `BatteryHistoryArchive` from `url`, gracefully returning an empty
    /// archive if the file does not exist or contains corrupt JSON.
    ///
    /// - Parameter url: File URL to read (defaults to `defaultFileURL()`).
    /// - Returns: Decoded and sanitized archive, or an empty archive on error.
    public static func loadArchive(from url: URL = defaultFileURL()) -> BatteryHistoryArchive {
        loadArchiveWithStatus(from: url).archive
    }

    /// Atomically encodes and writes `archive` to `url` (`Data.WritingOptions.atomic`), ensuring
    /// parent directories exist and zero `.tmp` files remain in the target directory.
    ///
    /// - Parameters:
    ///   - archive: History archive to write.
    ///   - url: Destination file URL (defaults to `defaultFileURL()`).
    /// - Throws: Directory creation, JSON encoding, or atomic write errors.
    public static func writeArchiveAtomically(
        _ archive: BatteryHistoryArchive,
        to url: URL = defaultFileURL()
    ) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(archive)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Internal Helpers

    private static func loadArchiveWithStatus(from url: URL) -> (archive: BatteryHistoryArchive, recoveredFromCorruption: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (.empty(), false)
        }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(BatteryHistoryArchive.self, from: data),
              decoded.schemaVersion == BatteryHistoryArchive.currentSchemaVersion
        else {
            return (.empty(), true)
        }

        var sanitizedSeries: [String: [BatteryHistorySample]] = [:]
        for (deviceID, samples) in decoded.seriesByDeviceID {
            let normalized = sanitizeSeries(samples)
            if !normalized.isEmpty {
                sanitizedSeries[deviceID] = normalized
            }
        }

        let sanitized = BatteryHistoryArchive(
            schemaVersion: BatteryHistoryArchive.currentSchemaVersion,
            updatedAtUnix: decoded.updatedAtUnix,
            seriesByDeviceID: sanitizedSeries
        )
        return (sanitized, false)
    }

    private static func sanitizeSeries(_ samples: [BatteryHistorySample]) -> [BatteryHistorySample] {
        guard !samples.isEmpty else { return [] }
        let ordered = samples.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.timestampUnix != rhs.element.timestampUnix {
                    return lhs.element.timestampUnix < rhs.element.timestampUnix
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        guard let latestUnix = ordered.last?.timestampUnix else { return [] }
        let cutoff = windowCutoff(for: latestUnix)
        let withinWindow = ordered.filter { $0.timestampUnix >= cutoff }
        if withinWindow.count <= maxSamplesPerDevice {
            return withinWindow
        }
        return Array(withinWindow.suffix(maxSamplesPerDevice))
    }

    private static func windowCutoff(for referenceUnix: UInt64) -> UInt64 {
        referenceUnix > retentionWindowSeconds ? (referenceUnix - retentionWindowSeconds) : 0
    }

    private func appendSampleLocked(
        _ sample: BatteryHistorySample,
        for deviceID: String,
        pruningReferenceUnix: UInt64
    ) -> Bool {
        var series = archive.seriesByDeviceID[deviceID] ?? []

        if let last = series.last {
            if sample.timestampUnix < last.timestampUnix {
                return false
            }

            let deltaPct = abs(Int(sample.capacityPct) - Int(last.capacityPct))
            let deltaSec = sample.timestampUnix - last.timestampUnix
            let externalPowerBoundaryChanged = DischargeSlopeEstimator.isExternalPowerState(sample.chargingState)
                != DischargeSlopeEstimator.isExternalPowerState(last.chargingState)

            guard deltaPct >= Self.minimumSampleDeltaPercent
                || deltaSec >= Self.minimumSampleIntervalSeconds
                || externalPowerBoundaryChanged
            else {
                return false
            }

            if sample.timestampUnix == last.timestampUnix {
                series[series.count - 1] = sample
            } else {
                series.append(sample)
            }
        } else {
            series.append(sample)
        }

        let cutoff = Self.windowCutoff(for: max(pruningReferenceUnix, sample.timestampUnix))
        if series.first.map({ $0.timestampUnix < cutoff }) == true {
            series.removeAll { $0.timestampUnix < cutoff }
        }
        if series.count > Self.maxSamplesPerDevice {
            series.removeFirst(series.count - Self.maxSamplesPerDevice)
        }

        if series.isEmpty {
            archive.seriesByDeviceID.removeValue(forKey: deviceID)
        } else {
            archive.seriesByDeviceID[deviceID] = series
        }
        return true
    }
}
