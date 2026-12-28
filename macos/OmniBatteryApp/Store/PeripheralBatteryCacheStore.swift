import Foundation

/// Single persisted wireless peripheral battery record stored in `peripheral-cache.v1.json`.
///
/// Immutable `Sendable` value capturing the last verified hardware reading for a Bluetooth
/// (`bluetooth_classic` / `bluetooth_le`) or external 2.4GHz headset (`external::headsetcontrol`)
/// device so transient multipoint HFP drops, headset standby, or closed AirPods cases never erase
/// the user's last known battery percentage.
public struct CachedPeripheralEntry: Codable, Equatable, Sendable {
    /// Canonical deduplication primary key (e.g. `"bt:cc:14:bc:d0:62:47"`).
    public var id: String
    /// Last resolved hardware display name.
    public var displayName: String
    /// Semantic hardware category (e.g. `.headset`, `.earbuds`, `.keyboard`).
    public var category: DeviceCategory
    /// Underlying wireless transport medium.
    public var transport: TransportKind
    /// Producing collector identifier (e.g. `"macos::IOPowerSourcesAccessory"`).
    public var sourceDriver: String
    /// Last verified battery percentage (`0...100`).
    public var capacityPct: UInt8
    /// Optional last verified pack voltage in millivolts (`mV`).
    public var voltageMv: UInt32?
    /// Optional split-earbud Left / Right / Case breakdown (`AirPods` / `Beats`).
    public var parts: EarbudParts?
    /// Last observed charging state while online.
    public var chargingState: ChargingState
    /// Unix timestamp (seconds) when this live hardware reading was observed.
    public var lastUpdatedUnix: UInt64

    /// Creates a persisted wireless peripheral battery cache record.
    public init(
        id: String,
        displayName: String,
        category: DeviceCategory,
        transport: TransportKind,
        sourceDriver: String,
        capacityPct: UInt8,
        voltageMv: UInt32? = nil,
        parts: EarbudParts? = nil,
        chargingState: ChargingState = .discharging,
        lastUpdatedUnix: UInt64
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.transport = transport
        self.sourceDriver = sourceDriver
        self.capacityPct = min(capacityPct, 100)
        self.voltageMv = voltageMv
        self.parts = parts
        self.chargingState = chargingState
        self.lastUpdatedUnix = lastUpdatedUnix
    }
}

/// Top-level versioned JSON document stored at `AppGroupStore.containerURL()/peripheral-cache.v1.json`.
public struct PeripheralBatteryCacheArchive: Codable, Equatable, Sendable {
    /// Current wire-format schema version (`1`).
    public static let currentSchemaVersion: UInt32 = 1

    /// Wire schema version integer for forward/backward compatibility checks.
    public var schemaVersion: UInt32
    /// Unix timestamp (seconds) when this archive was last flushed.
    public var updatedAtUnix: UInt64
    /// Cached peripheral records keyed by lowercase canonical `id`.
    public var entriesByDeviceID: [String: CachedPeripheralEntry]

    /// Creates a versioned peripheral battery cache archive.
    public init(
        schemaVersion: UInt32 = currentSchemaVersion,
        updatedAtUnix: UInt64 = 0,
        entriesByDeviceID: [String: CachedPeripheralEntry] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAtUnix = updatedAtUnix
        self.entriesByDeviceID = entriesByDeviceID
    }
}

/// Thread-safe, crash-resilient persistent cache (`peripheral-cache.v1.json`) retaining the last
/// verified battery reading for wireless Bluetooth peripherals and external 2.4GHz headsets across
/// transient HFP/AVRCP drops, headset standby, closed charging cases, and app restarts.
///
/// ### Concurrency & Lock Ordering
/// Safe to share across concurrency domains (`@unchecked Sendable`): serializes atomic disk writes
/// through outer `ioLock` and protects in-memory state with inner `lock` (never acquiring `ioLock`
/// while holding `lock`), matching `BatteryHistoryStore`.
public final class PeripheralBatteryCacheStore: @unchecked Sendable {
    /// Default JSON filename inside `AppGroupStore.containerURL()`.
    public static let defaultFileName = "peripheral-cache.v1.json"
    /// Active Bluetooth ACL grace window (`300s` = 5 minutes): when a Bluetooth device remains
    /// present in `SPBluetoothDataType.device_connected` (e.g. multipoint phone call temporarily
    /// steals HFP while A2DP stays connected), keep `presence = .online` up to `300s`, then `.asleep`.
    public static let connectedActiveGraceSeconds: UInt64 = 300
    /// Freshness window (`3600s` = 1 hour) before a cached reading is flagged `isStale = true`.
    public static let staleThresholdSeconds: UInt64 = 3_600
    /// Maximum retention window (`259_200s` = 72 hours) before an unseen offline device expires.
    public static let maxRetentionSeconds: UInt64 = 72 * 3_600
    /// Minimum interval (`60s`) between disk flushes when cached values have not changed.
    public static let unchangedFlushIntervalSeconds: UInt64 = 60

    private let ioLock = NSLock()
    private let lock = NSLock()
    private let fileURL: URL?
    private let autoPersist: Bool
    private var entriesByKey: [String: CachedPeripheralEntry] = [:]
    private var lastFlushedUnix: UInt64 = 0
    private var needsLegacyCompactionFlush: Bool = false

    /// Creates a `PeripheralBatteryCacheStore` and loads any valid on-disk `peripheral-cache.v1.json`.
    ///
    /// Legacy ephemeral `ble:continuity:*` entries persisted by earlier builds are purged immediately
    /// on load and compacted out of `peripheral-cache.v1.json` on the first reconciliation pass.
    ///
    /// - Parameters:
    ///   - fileURL: Backing JSON file URL (defaults to `AppGroupStore.containerURL()/peripheral-cache.v1.json`).
    ///   - autoPersist: When `true`, loads existing disk state on init and atomically persists updates.
    public init(
        fileURL: URL? = PeripheralBatteryCacheStore.defaultFileURL(),
        autoPersist: Bool = true
    ) {
        self.fileURL = fileURL
        self.autoPersist = autoPersist
        if autoPersist, let url = fileURL {
            let loaded = Self.loadEntries(from: url)
            self.entriesByKey = loaded.entries
            self.needsLegacyCompactionFlush = loaded.prunedLegacyEntries
        }
    }

    /// Resolves the default `peripheral-cache.v1.json` path inside the shared App Group container.
    public static func defaultFileURL() -> URL {
        AppGroupStore.containerURL().appendingPathComponent(defaultFileName, isDirectory: false)
    }

    /// Evaluates whether `device` belongs to a wireless Bluetooth or external 2.4GHz headset channel
    /// managed by `PeripheralBatteryCacheStore` (excluding internal Mac/UPS, Rust `hid-cache`,
    /// `idevice`, and unbound ephemeral `ble:continuity:*` advertisements).
    ///
    /// - Parameter device: Candidate hardware snapshot.
    /// - Returns: `true` if `device` carries a verified wireless peripheral reading eligible for caching.
    public static func isCacheEligible(_ device: UnifiedDeviceSnapshot) -> Bool {
        guard device.hasKnownReading, (0...100).contains(device.capacityPct) else {
            return false
        }
        if isEphemeralContinuityEntry(id: device.id, sourceDriver: device.sourceDriver) {
            return false
        }
        if device.sourceDriver.hasPrefix("hub_core::")
            || device.sourceDriver.hasPrefix("idevice::")
            || device.sourceDriver.hasPrefix("macos::AppleSmartBattery")
            || device.sourceDriver == "macos::IOPowerSources"
        {
            return false
        }
        if device.transport == .bluetoothClassic || device.transport == .bluetoothLe {
            return true
        }
        if device.sourceDriver.hasPrefix("external::headsetcontrol") {
            return true
        }
        return false
    }

    /// Tests whether `(id, sourceDriver)` represents an unbound ephemeral Continuity BLE broadcast
    /// (`ble:continuity:*` or `macos::ContinuityBLE` without a verified canonical `bt:<mac>` ID)
    /// that must never be persisted for 72 hours.
    public static func isEphemeralContinuityEntry(id: String, sourceDriver: String) -> Bool {
        if id.lowercased().hasPrefix("ble:continuity:") {
            return true
        }
        if sourceDriver == "macos::ContinuityBLE" && !isCanonicalBluetoothMACID(id) {
            return true
        }
        return false
    }

    /// Tests whether `deviceID` is a canonical 6-byte Bluetooth MAC identifier (`bt:xx:xx:xx:xx:xx:xx`).
    public static func isCanonicalBluetoothMACID(_ deviceID: String) -> Bool {
        let lower = deviceID.lowercased()
        guard lower.hasPrefix("bt:") else { return false }
        let parts = lower.dropFirst(3).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6 else { return false }
        return parts.allSatisfy { segment in
            segment.count == 2 && segment.allSatisfy(\.isHexDigit)
        }
    }

    /// Returns a point-in-time snapshot of all currently cached peripheral entries.
    public func allEntries() -> [CachedPeripheralEntry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(entriesByKey.values)
    }

    /// Updates the persistent cache with fresh online readings from `liveDevices` and synthesizes
    /// honest retained snapshots (`.online` within active-ACL grace, `.asleep` on sustained ACL
    /// HFP loss or 2.4G headset dongle standby, or `.offline` when disconnected) for any previously
    /// tracked wireless peripheral absent from the current poll pass.
    ///
    /// - Parameters:
    ///   - liveDevices: Deduplicated snapshots gathered from active collectors on this pass.
    ///   - bluetoothInventory: Latest connected & paired Bluetooth inventory from `SystemBTCollector`.
    ///   - standbyHeadsetIDs: Canonical IDs of USB 2.4G headset receivers reporting `BATTERY_UNAVAILABLE`.
    ///   - enableHeadsetCLI: Whether the external `headsetcontrol` collector is currently enabled.
    ///   - nowUnix: Reference Unix timestamp in seconds.
    /// - Returns: Enriched device array containing all `liveDevices` plus retained cached peripherals.
    public func reconcile(
        liveDevices: [UnifiedDeviceSnapshot],
        bluetoothInventory: BluetoothInventorySnapshot,
        standbyHeadsetIDs: Set<String> = [],
        enableHeadsetCLI: Bool = false,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [UnifiedDeviceSnapshot] {
        let standbyLower = Set(standbyHeadsetIDs.map { $0.lowercased() })

        var archiveToFlush: PeripheralBatteryCacheArchive?
        var synthesized: [UnifiedDeviceSnapshot] = []

        lock.lock()
        var mutatedStructureOrValue = false
        var touchedTimestamp = false

        // 1. Prune expired (> 72h), legacy unbound `ble:continuity:*`, or explicitly unpaired Bluetooth MAC entries first.
        for (key, entry) in Array(entriesByKey) {
            if Self.isEphemeralContinuityEntry(id: entry.id, sourceDriver: entry.sourceDriver) {
                entriesByKey.removeValue(forKey: key)
                mutatedStructureOrValue = true
                continue
            }
            let age = nowUnix >= entry.lastUpdatedUnix ? (nowUnix - entry.lastUpdatedUnix) : 0
            if age > Self.maxRetentionSeconds {
                entriesByKey.removeValue(forKey: key)
                mutatedStructureOrValue = true
                continue
            }
            if bluetoothInventory.isAuthoritativeProfilerRead,
               Self.isCanonicalBluetoothMACID(entry.id),
               !bluetoothInventory.connectedCanonicalIDs.contains(key),
               !bluetoothInventory.pairedCanonicalIDs.contains(key)
            {
                entriesByKey.removeValue(forKey: key)
                mutatedStructureOrValue = true
            }
        }

        // 2. Record fresh online wireless readings into the cache (collapsing cross-channel name/family aliases).
        var representedCacheKeys: Set<String> = []
        for dev in liveDevices {
            if let matchedKey = findMatchingCacheKey(for: dev) {
                representedCacheKeys.insert(matchedKey)
            }
            guard Self.isCacheEligible(dev), dev.presence == .online, !dev.isStale else {
                continue
            }
            let canonicalKey = dev.id.lowercased()
            // If an L1 Continuity broadcast matched an existing canonical bt:<mac> cache key, avoid
            // spawning a second duplicate cache record under the ephemeral CBPeripheral UUID.
            if dev.sourceDriver == "macos::ContinuityBLE",
               let existingKey = findMatchingCacheKey(for: dev),
               existingKey != canonicalKey,
               var existingEntry = entriesByKey[existingKey]
            {
                let nextParts = dev.parts ?? existingEntry.parts
                let valueChanged = existingEntry.capacityPct != dev.capacityPct
                    || existingEntry.parts != nextParts
                    || existingEntry.chargingState != dev.chargingState
                existingEntry.capacityPct = min(dev.capacityPct, 100)
                existingEntry.parts = nextParts
                existingEntry.chargingState = dev.chargingState
                existingEntry.lastUpdatedUnix = dev.lastUpdatedUnix
                entriesByKey[existingKey] = existingEntry
                representedCacheKeys.insert(existingKey)
                if valueChanged {
                    mutatedStructureOrValue = true
                } else {
                    touchedTimestamp = true
                }
                continue
            }

            let prev = entriesByKey[canonicalKey]
            let mergedParts = dev.parts ?? prev?.parts
            let updatedEntry = CachedPeripheralEntry(
                id: dev.id,
                displayName: dev.displayName,
                category: dev.category != .other ? dev.category : (prev?.category ?? .other),
                transport: dev.transport,
                sourceDriver: dev.sourceDriver,
                capacityPct: dev.capacityPct,
                voltageMv: dev.voltageMv ?? prev?.voltageMv,
                parts: mergedParts,
                chargingState: dev.chargingState,
                lastUpdatedUnix: dev.lastUpdatedUnix
            )
            if let prev {
                if prev.displayName != updatedEntry.displayName
                    || prev.category != updatedEntry.category
                    || prev.transport != updatedEntry.transport
                    || prev.sourceDriver != updatedEntry.sourceDriver
                    || prev.capacityPct != updatedEntry.capacityPct
                    || prev.voltageMv != updatedEntry.voltageMv
                    || prev.parts != updatedEntry.parts
                    || prev.chargingState != updatedEntry.chargingState
                {
                    mutatedStructureOrValue = true
                } else if prev.lastUpdatedUnix != updatedEntry.lastUpdatedUnix {
                    touchedTimestamp = true
                }
            } else {
                mutatedStructureOrValue = true
            }
            entriesByKey[canonicalKey] = updatedEntry
            representedCacheKeys.insert(canonicalKey)
        }

        // 3. Synthesize retained snapshots for cached devices missing from this live poll pass.
        for (key, entry) in entriesByKey where !representedCacheKeys.contains(key) {
            if entry.sourceDriver.hasPrefix("external::headsetcontrol") && !enableHeadsetCLI {
                continue
            }

            let age = nowUnix >= entry.lastUpdatedUnix ? (nowUnix - entry.lastUpdatedUnix) : 0
            let isStale = age > Self.staleThresholdSeconds
            let resolvedPresence: PresenceState
            if bluetoothInventory.connectedCanonicalIDs.contains(key) {
                resolvedPresence = age <= Self.connectedActiveGraceSeconds ? .online : .asleep
            } else if standbyLower.contains(key) {
                resolvedPresence = .asleep
            } else {
                resolvedPresence = .offline
            }

            // Refresh display name if SPBluetoothDataType has an updated user alias.
            var resolvedName = entry.displayName
            let resolvedCategory = entry.category
            if let btIdentity = bluetoothInventory.byCanonicalID[key] {
                if !btIdentity.displayName.isEmpty {
                    resolvedName = btIdentity.displayName
                }
            }

            synthesized.append(
                UnifiedDeviceSnapshot(
                    id: entry.id,
                    displayName: resolvedName,
                    category: resolvedCategory,
                    transport: entry.transport,
                    sourceDriver: entry.sourceDriver,
                    capacityPct: entry.capacityPct,
                    voltageMv: entry.voltageMv,
                    parts: entry.parts,
                    // Never keep a stale charging bolt once live battery telemetry has stopped arriving.
                    chargingState: .discharging,
                    chargingConfirmedAtUnix: nil,
                    presence: resolvedPresence,
                    lastUpdatedUnix: entry.lastUpdatedUnix,
                    isStale: isStale,
                    hasKnownReading: true,
                    conflictProcess: nil
                )
            )
        }

        let throttleElapsed = nowUnix >= lastFlushedUnix + Self.unchangedFlushIntervalSeconds
        if autoPersist && fileURL != nil
            && (mutatedStructureOrValue || needsLegacyCompactionFlush || (touchedTimestamp && throttleElapsed))
        {
            lastFlushedUnix = nowUnix
            needsLegacyCompactionFlush = false
            archiveToFlush = PeripheralBatteryCacheArchive(
                schemaVersion: PeripheralBatteryCacheArchive.currentSchemaVersion,
                updatedAtUnix: nowUnix,
                entriesByDeviceID: entriesByKey
            )
        }
        lock.unlock()

        if let archiveToFlush, let url = fileURL {
            persistAtomically(archiveToFlush, to: url)
        }

        return liveDevices + synthesized
    }

    // MARK: - Cross-Channel Matching & Atomic I/O Helpers

    private func findMatchingCacheKey(for liveDevice: UnifiedDeviceSnapshot) -> String? {
        // Unbound ephemeral `ble:continuity:*` advertisements must never hijack or suppress
        // a paired `bt:<mac>` cache entry; verified Continuity readings are already bound to
        // their canonical `bt:<mac>` identity upstream by `BatteryDashboardStore`.
        guard !Self.isEphemeralContinuityEntry(
            id: liveDevice.id,
            sourceDriver: liveDevice.sourceDriver
        ) else {
            return nil
        }

        let exactKey = liveDevice.id.lowercased()
        if entriesByKey[exactKey] != nil {
            return exactKey
        }

        let liveNormName = Self.normalizedAlphanumeric(liveDevice.displayName)
        if !liveNormName.isEmpty {
            for (key, entry) in entriesByKey {
                if Self.areCategoriesCompatible(entry.category, liveDevice.category),
                   Self.normalizedAlphanumeric(entry.displayName) == liveNormName
                {
                    return key
                }
            }
        }

        return nil
    }

    private static func areCategoriesCompatible(_ lhs: DeviceCategory, _ rhs: DeviceCategory) -> Bool {
        if lhs == rhs || lhs == .other || rhs == .other {
            return true
        }
        return (lhs == .earbuds && rhs == .headset) || (lhs == .headset && rhs == .earbuds)
    }

    private static func normalizedAlphanumeric(_ raw: String) -> String {
        raw.lowercased()
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    private func persistAtomically(_ archive: PeripheralBatteryCacheArchive, to url: URL) {
        ioLock.lock()
        defer { ioLock.unlock() }
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(archive)
            try data.write(to: url, options: .atomic)
        } catch {
            // Degrade silently on read-only/transient disk errors without disrupting UI polling.
        }
    }

    private static func loadEntries(
        from url: URL
    ) -> (entries: [String: CachedPeripheralEntry], prunedLegacyEntries: Bool) {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PeripheralBatteryCacheArchive.self, from: data),
              decoded.schemaVersion == PeripheralBatteryCacheArchive.currentSchemaVersion
        else {
            return ([:], false)
        }
        var normalized: [String: CachedPeripheralEntry] = [:]
        var prunedLegacyEntries = false
        for (_, entry) in decoded.entriesByDeviceID {
            if isEphemeralContinuityEntry(id: entry.id, sourceDriver: entry.sourceDriver) {
                prunedLegacyEntries = true
                continue
            }
            let key = entry.id.lowercased()
            normalized[key] = CachedPeripheralEntry(
                id: entry.id,
                displayName: entry.displayName,
                category: entry.category,
                transport: entry.transport,
                sourceDriver: entry.sourceDriver,
                capacityPct: min(entry.capacityPct, 100),
                voltageMv: entry.voltageMv,
                parts: entry.parts,
                chargingState: entry.chargingState,
                lastUpdatedUnix: entry.lastUpdatedUnix
            )
        }
        return (normalized, prunedLegacyEntries)
    }
}
