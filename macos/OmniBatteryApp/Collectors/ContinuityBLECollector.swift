import CoreBluetooth
import Foundation

/// Decoded Apple Continuity Proximity Pairing (`0x004C`, TLV Type `0x07`) advertisement payload.
///
/// Represents open-lid or in-use battery telemetry broadcast by AirPods and Beats audio devices
/// in `10%` granularity (`0...10` nibbles, with `0x0F` indicating an absent/disconnected bud or case).
public struct ContinuityProximityReading: Sendable, Equatable {
    /// Raw 16-bit Apple model identifier extracted from the Proximity Pairing frame (e.g. `0x1420`).
    public let modelID: UInt16
    /// Human-readable model name mapped from `modelID`.
    public let modelName: String
    /// Hardware category (`.earbuds` for split AirPods/Beats, `.headset` for over-ear AirPods Max/Beats).
    public let category: DeviceCategory
    /// Left earbud battery percentage (`0...100`), or `nil` if unavailable.
    public let leftPct: UInt8?
    /// Right earbud battery percentage (`0...100`), or `nil` if unavailable.
    public let rightPct: UInt8?
    /// Charging case battery percentage (`0...100`), or `nil` if unavailable.
    public let casePct: UInt8?
    /// `true` when the left earbud charging bit is asserted.
    public let isLeftCharging: Bool
    /// `true` when the right earbud charging bit is asserted.
    public let isRightCharging: Bool
    /// `true` when the charging case charging bit is asserted.
    public let isCaseCharging: Bool
    /// Raw lid-open counter byte emitted by Apple charging cases.
    public let lidCounter: UInt8

    /// Creates a decoded Apple Continuity Proximity Pairing reading.
    public init(
        modelID: UInt16,
        modelName: String,
        category: DeviceCategory,
        leftPct: UInt8?,
        rightPct: UInt8?,
        casePct: UInt8?,
        isLeftCharging: Bool,
        isRightCharging: Bool,
        isCaseCharging: Bool,
        lidCounter: UInt8
    ) {
        self.modelID = modelID
        self.modelName = modelName
        self.category = category
        self.leftPct = leftPct
        self.rightPct = rightPct
        self.casePct = casePct
        self.isLeftCharging = isLeftCharging
        self.isRightCharging = isRightCharging
        self.isCaseCharging = isCaseCharging
        self.lidCounter = lidCounter
    }
}

/// L1 Opt-In Continuity BLE (`0x004C` / Type `0x07`) & GATT Battery Service (`0x180F` / `0x2A19`) collector.
///
/// **Zero-TCC Guarantee**: Disabled by default (`enableL1ContinuityBLE == false`). No
/// `CBCentralManager` instance is allocated until `setEnabled(true)` is explicitly called by user
/// preference, ensuring zero macOS Bluetooth privacy dialogs on first launch.
public actor ContinuityBLECollector {
    /// Apple Inc. Bluetooth SIG Company Identifier (`0x004C`, little-endian `[0x4C, 0x00]`).
    public static let appleCompanyID: UInt16 = 0x004C
    /// Apple Continuity Proximity Pairing TLV message type (`0x07`).
    public static let proximityPairingMessageType: UInt8 = 0x07
    /// Required Apple Continuity Proximity Pairing TLV payload byte length (`0x19` = 25 bytes).
    public static let proximityPairingPayloadLength: Int = 25
    /// Paired-mode action byte (`payload[0] == 0x01`) for Apple Continuity Proximity Pairing frames.
    ///
    /// Rejects setup/unpaired beacons (`0x00`) and non-Proximity-Pairing encrypted Continuity `0x07`
    /// frames whose random bytes would otherwise be misinterpreted as fake `Apple Audio (0xXXXX)` IDs.
    public static let proximityPairingPairedAction: UInt8 = 0x01
    /// Minimum BLE RSSI (`-68 dBm`, desk proximity) required to accept passive Continuity broadcasts.
    public static let minimumContinuityRSSI: Int = -68
    /// Standard BLE GATT Battery Service UUID (`0x180F`).
    public static let batteryServiceUUIDString = "180F"
    /// Standard BLE GATT Battery Level Characteristic UUID (`0x2A19`).
    public static let batteryLevelCharacteristicUUIDString = "2A19"
    /// Freshness window (`120s`) before an unseen Continuity open-lid broadcast expires.
    public static let continuityFreshnessSeconds: UInt64 = 120

    private var isEnabled: Bool = false
    private var isPausedForSleep: Bool = false
    private var session: CoreBluetoothSession?

    /// Creates a new L1 opt-in `ContinuityBLECollector` actor (disabled by default, zero TCC).
    public init() {}

    deinit {
        session?.stop()
    }

    /// Enables or disables the L1 `CoreBluetooth` Continuity & GATT `0x180F` collector.
    ///
    /// - Parameter enabled: When `true`, lazily initializes `CBCentralManager`, begins passive
    ///   Apple Continuity `0x004C` advertisement listening, and subscribes to connected GATT
    ///   `0x180F` peripherals. When `false`, tears down `CBCentralManager` completely.
    public func setEnabled(_ enabled: Bool) {
        guard self.isEnabled != enabled else { return }
        self.isEnabled = enabled
        if enabled {
            let newSession = CoreBluetoothSession()
            self.session = newSession
            if !isPausedForSleep {
                newSession.start()
            }
        } else {
            session?.stop()
            session = nil
        }
    }

    /// Pauses active BLE scanning while the Mac enters system sleep to eliminate idle radio wakeups.
    public func pauseForSleep() {
        isPausedForSleep = true
        session?.pauseScanning()
    }

    /// Resumes L1 Continuity & GATT `0x180F` monitoring after the Mac wakes from sleep, provided
    /// L1 collection is currently enabled by the user.
    public func resumeFromSleep() {
        isPausedForSleep = false
        guard isEnabled else { return }
        if session == nil {
            session = CoreBluetoothSession()
        }
        session?.resumeScanning()
    }

    /// Returns all fresh L1 snapshots combining Continuity `0x004C` (Type `0x07`) broadcasts and
    /// connected GATT `0x180F` (`0x2A19`) subscriptions.
    ///
    /// - Parameter nowUnix: Current Unix timestamp in seconds used to filter expired broadcasts.
    /// - Returns: Active L1 BLE snapshots, or `[]` when L1 collection is disabled.
    public func collect(nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)) -> [UnifiedDeviceSnapshot] {
        guard isEnabled, let session else { return [] }
        session.refreshConnectedGATTPeripherals()
        return session.snapshots(
            nowUnix: nowUnix,
            continuityFreshnessSeconds: Self.continuityFreshnessSeconds
        )
    }

    /// Returns currently cached snapshots from connected GATT `0x180F` peripherals (and active L1
    /// Continuity readings) when L1 collection is enabled.
    ///
    /// Preserved for backward compatibility with callers invoking `collectConnectedGATT()`.
    public func collectConnectedGATT() -> [UnifiedDeviceSnapshot] {
        collect()
    }

    // MARK: - Pure Apple Continuity 0x004C / Type 0x07 Parser

    /// Parses raw `CBAdvertisementDataManufacturerDataKey` bytes for an Apple Continuity
    /// `0x004C` Proximity Pairing (Type `0x07`) TLV frame.
    ///
    /// Layout after the 2-byte little-endian Company ID (`4C 00`):
    /// - `tlv[0]`: Type `0x07`
    /// - `tlv[1]`: Payload length (`0x19` = 25 bytes strictly required)
    /// - `payload[0]`: Paired-mode action byte (`0x01` strictly required)
    /// - `payload[1...2]`: 16-bit big-endian known Apple/Beats audio model ID
    /// - `payload[3]`: Status byte (`(status & 0x20) == 0` indicates flipped primary/secondary nibbles)
    /// - `payload[4]`: High/low nibbles encoding Left & Right battery levels (`0...10` → `0...100%`, `0x0F` = absent)
    /// - `payload[5]`: High nibble = charging bitmask (`L`/`R`/`Case`), low nibble = Case battery (`0...10`, `0x0F` = absent)
    /// - `payload[6]`: Lid-open counter
    ///
    /// - Parameter manufacturerData: Raw manufacturer data bytes from a BLE advertisement.
    /// - Returns: A decoded `ContinuityProximityReading`, or `nil` if the frame is not a valid paired Apple audio `0x07` payload.
    public nonisolated static func parseContinuityProximityFrame(
        _ manufacturerData: Data
    ) -> ContinuityProximityReading? {
        let bytes = [UInt8](manufacturerData)
        guard bytes.count >= 4 + proximityPairingPayloadLength else { return nil }

        // Little-endian Apple Company ID 0x004C -> [0x4C, 0x00].
        let companyID = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
        guard companyID == appleCompanyID else { return nil }

        // Walk Continuity TLV entries starting at byte 2 to locate Type 0x07 safely.
        var offset = 2
        while offset + 2 <= bytes.count {
            let msgType = bytes[offset]
            let msgLen = Int(bytes[offset + 1])
            let payloadStart = offset + 2
            guard msgLen > 0, payloadStart + msgLen <= bytes.count else {
                break
            }

            if msgType == proximityPairingMessageType {
                guard msgLen == proximityPairingPayloadLength,
                      bytes[payloadStart] == proximityPairingPairedAction
                else {
                    offset = payloadStart + msgLen
                    continue
                }

                let modelID = (UInt16(bytes[payloadStart + 1]) << 8) | UInt16(bytes[payloadStart + 2])
                guard let modelInfo = resolveAppleAudioModel(modelID) else {
                    offset = payloadStart + msgLen
                    continue
                }

                let status = bytes[payloadStart + 3]
                let batteryLR = bytes[payloadStart + 4]
                let chargeAndCase = bytes[payloadStart + 5]
                let lidCounter = bytes[payloadStart + 6]

                let isFlipped = (status & 0x20) == 0
                let highNib = (batteryLR >> 4) & 0x0F
                let lowNib = batteryLR & 0x0F

                let leftRaw = isFlipped ? highNib : lowNib
                let rightRaw = isFlipped ? lowNib : highNib
                let caseRaw = chargeAndCase & 0x0F
                let chargeMask = (chargeAndCase >> 4) & 0x0F

                // Every battery nibble in a genuine Apple Proximity Pairing frame is 0...10 or 0x0F.
                guard isValidBatteryNibble(leftRaw),
                      isValidBatteryNibble(rightRaw),
                      isValidBatteryNibble(caseRaw)
                else {
                    offset = payloadStart + msgLen
                    continue
                }

                let leftPct = decodeBatteryNibble(leftRaw)
                let rightPct = decodeBatteryNibble(rightRaw)
                let casePct = decodeBatteryNibble(caseRaw)

                guard leftPct != nil || rightPct != nil || casePct != nil else {
                    offset = payloadStart + msgLen
                    continue
                }

                let isLeftCharging = (chargeMask & (isFlipped ? 0x01 : 0x02)) != 0
                let isRightCharging = (chargeMask & (isFlipped ? 0x02 : 0x01)) != 0
                let isCaseCharging = (chargeMask & 0x04) != 0

                return ContinuityProximityReading(
                    modelID: modelID,
                    modelName: modelInfo.name,
                    category: modelInfo.category,
                    leftPct: leftPct,
                    rightPct: rightPct,
                    casePct: casePct,
                    isLeftCharging: isLeftCharging,
                    isRightCharging: isRightCharging,
                    isCaseCharging: isCaseCharging,
                    lidCounter: lidCounter
                )
            }

            offset = payloadStart + msgLen
        }
        return nil
    }

    /// Extracts the 16-bit big-endian Continuity model ID from a `ble:continuity:<4hex>...` snapshot ID.
    ///
    /// - Parameter id: Snapshot identifier (e.g. `"ble:continuity:1420:<uuid>"`).
    /// - Returns: Parsed 16-bit model identifier (e.g. `0x1420`), or `nil` if malformed.
    public nonisolated static func continuityModelID(fromSnapshotID id: String) -> UInt16? {
        let lower = id.lowercased()
        guard lower.hasPrefix("ble:continuity:") else { return nil }
        let remainder = lower.dropFirst("ble:continuity:".count)
        let modelHex = remainder.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first
        guard let modelHex, modelHex.count == 4 else { return nil }
        return UInt16(modelHex, radix: 16)
    }

    /// Converts a Continuity `0x07` wire-order model ID (e.g. `0x0E20` for AirPods Pro) into the
    /// host-order Bluetooth Product ID reported by macOS `SPBluetoothDataType` (`0x200E`).
    ///
    /// - Parameter modelID: Big-endian 16-bit model identifier extracted from a Continuity `0x07` frame.
    /// - Returns: Byte-swapped Apple Bluetooth Product ID (`0x20XX`).
    public nonisolated static func bluetoothProductID(forContinuityModelID modelID: UInt16) -> UInt16 {
        modelID.byteSwapped
    }

    /// Converts an Apple Continuity `0x004C` (Type `0x07`) manufacturer payload directly into a
    /// `UnifiedDeviceSnapshot`.
    ///
    /// - Parameters:
    ///   - manufacturerData: Raw BLE manufacturer advertisement payload.
    ///   - peripheralID: Stable identifier string (e.g. `CBPeripheral.identifier.uuidString`).
    ///   - fallbackName: Optional advertised local name used when model lookup is generic.
    ///   - nowUnix: Current Unix timestamp in seconds.
    /// - Returns: A normalized `UnifiedDeviceSnapshot`, or `nil` if the packet is not valid Continuity `0x07`.
    public nonisolated static func parseContinuityAdvertisement(
        _ manufacturerData: Data,
        peripheralID: String,
        fallbackName: String? = nil,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> UnifiedDeviceSnapshot? {
        guard let reading = parseContinuityProximityFrame(manufacturerData) else {
            return nil
        }

        let primaryPct: UInt8
        if reading.category == .headset {
            primaryPct = reading.leftPct ?? reading.rightPct ?? reading.casePct ?? 0
        } else {
            primaryPct = [reading.leftPct, reading.rightPct].compactMap { $0 }.min()
                ?? reading.casePct
                ?? 0
        }

        let parts: EarbudParts?
        if reading.category == .earbuds {
            parts = EarbudParts(
                left: reading.leftPct,
                right: reading.rightPct,
                caseLevel: reading.casePct
            )
        } else {
            parts = nil
        }

        let anyCharging = reading.isLeftCharging || reading.isRightCharging || reading.isCaseCharging
        let chargingState: ChargingState = anyCharging ? .charging : .discharging
        let displayName = (fallbackName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? fallbackName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : reading.modelName
        let modelHex = String(format: "%04x", reading.modelID)

        return UnifiedDeviceSnapshot(
            id: "ble:continuity:\(modelHex):\(peripheralID.lowercased())",
            displayName: displayName,
            category: reading.category,
            transport: .bluetoothLe,
            sourceDriver: "macos::ContinuityBLE",
            capacityPct: primaryPct,
            voltageMv: nil,
            parts: parts,
            chargingState: chargingState,
            chargingConfirmedAtUnix: anyCharging ? nowUnix : nil,
            presence: .online,
            lastUpdatedUnix: nowUnix,
            isStale: false
        )
    }

    /// Resolves a known 16-bit big-endian Apple/Beats Continuity model ID to its marketing name
    /// and hardware category, returning `nil` for unknown or non-audio identifiers.
    ///
    /// - Parameter modelID: Big-endian 16-bit model identifier extracted from a Continuity `0x07` frame.
    /// - Returns: Known Apple/Beats model name and category, or `nil` when unrecognized.
    public nonisolated static func appleAudioModelInfo(
        for modelID: UInt16
    ) -> (name: String, category: DeviceCategory)? {
        resolveAppleAudioModel(modelID)
    }

    private nonisolated static func isValidBatteryNibble(_ nibble: UInt8) -> Bool {
        nibble <= 10 || nibble == 0x0F
    }

    private nonisolated static func decodeBatteryNibble(_ nibble: UInt8) -> UInt8? {
        guard nibble <= 10 else { return nil }
        return UInt8(min(Int(nibble) * 10, 100))
    }

    private nonisolated static func resolveAppleAudioModel(_ modelID: UInt16) -> (name: String, category: DeviceCategory)? {
        switch modelID {
        case 0x0220: return ("AirPods (1st Gen)", .earbuds)
        case 0x0F20: return ("AirPods (2nd Gen)", .earbuds)
        case 0x1320: return ("AirPods (3rd Gen)", .earbuds)
        case 0x1920: return ("AirPods 4", .earbuds)
        case 0x1B20: return ("AirPods 4 (ANC)", .earbuds)
        case 0x0E20: return ("AirPods Pro", .earbuds)
        case 0x1420: return ("AirPods Pro (2nd Gen)", .earbuds)
        case 0x2420: return ("AirPods Pro (2nd Gen, USB-C)", .earbuds)
        case 0x2720: return ("AirPods Pro (3rd Gen)", .earbuds)
        case 0x0A20: return ("AirPods Max", .headset)
        case 0x1F20: return ("AirPods Max (USB-C)", .headset)
        case 0x0320: return ("Powerbeats3", .earbuds)
        case 0x0520: return ("BeatsX", .earbuds)
        case 0x0620: return ("Beats Solo3", .headset)
        case 0x0920: return ("Beats Studio3", .headset)
        case 0x0B20: return ("Powerbeats Pro", .earbuds)
        case 0x1D20: return ("Powerbeats Pro 2", .earbuds)
        case 0x2020: return ("Powerbeats 4", .earbuds)
        case 0x0C20: return ("Beats Solo Pro", .headset)
        case 0x1020: return ("Beats Flex", .earbuds)
        case 0x1120: return ("Beats Studio Buds", .earbuds)
        case 0x1220: return ("Beats Fit Pro", .earbuds)
        case 0x1620: return ("Beats Studio Buds+", .earbuds)
        case 0x1720: return ("Beats Studio Pro", .headset)
        case 0x2520: return ("Beats Solo Buds", .earbuds)
        case 0x2620: return ("Beats Solo 4", .headset)
        default: return nil
        }
    }
}

// MARK: - Opt-In CoreBluetooth Session (Isolated on Dedicated Serial Queue)

private final class CoreBluetoothSession: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private let batteryServiceUUID = CBUUID(string: ContinuityBLECollector.batteryServiceUUIDString)
    private let batteryLevelCharUUID = CBUUID(string: ContinuityBLECollector.batteryLevelCharacteristicUUIDString)

    private let bleQueue = DispatchQueue(label: "com.jingyao.omnibattery.corebluetooth", qos: .utility)
    private let cacheLock = NSLock()

    // Owned exclusively on `bleQueue`.
    private var centralManager: CBCentralManager?
    private var trackedPeripherals: [UUID: CBPeripheral] = [:]
    private var isScanPaused = false
    private var isStopped = false

    // Synchronized via `cacheLock` for lock-free reads from `ContinuityBLECollector`.
    private var continuityByModelOrID: [String: UnifiedDeviceSnapshot] = [:]
    private var gattByPeripheralID: [UUID: UnifiedDeviceSnapshot] = [:]

    func start() {
        bleQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            self.isScanPaused = false
            if self.centralManager == nil {
                self.centralManager = CBCentralManager(
                    delegate: self,
                    queue: self.bleQueue,
                    options: [CBCentralManagerOptionShowPowerAlertKey: false]
                )
            } else if self.centralManager?.state == .poweredOn {
                self.beginActiveCollection()
            }
        }
    }

    func pauseScanning() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.isScanPaused = true
            self.centralManager?.stopScan()
        }
    }

    func resumeScanning() {
        bleQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            self.isScanPaused = false
            if self.centralManager == nil {
                self.centralManager = CBCentralManager(
                    delegate: self,
                    queue: self.bleQueue,
                    options: [CBCentralManagerOptionShowPowerAlertKey: false]
                )
            } else if self.centralManager?.state == .poweredOn {
                self.beginActiveCollection()
            }
        }
    }

    func refreshConnectedGATTPeripherals() {
        bleQueue.async { [weak self] in
            guard let self, !self.isStopped, !self.isScanPaused,
                  let central = self.centralManager,
                  central.state == .poweredOn
            else {
                return
            }
            self.subscribeConnectedGATTPeripherals(using: central)
        }
    }

    func stop() {
        // Capture `self` strongly for this one-shot teardown block so `CoreBluetoothSession`
        // stays alive until `bleQueue` finishes stopping scans and releasing `CBCentralManager`.
        bleQueue.async {
            self.isStopped = true
            self.isScanPaused = true
            if let central = self.centralManager {
                central.stopScan()
                for peripheral in self.trackedPeripherals.values {
                    peripheral.delegate = nil
                    if peripheral.state == .connected || peripheral.state == .connecting {
                        central.cancelPeripheralConnection(peripheral)
                    }
                }
                central.delegate = nil
            }
            self.trackedPeripherals.removeAll()
            self.centralManager = nil

            self.cacheLock.lock()
            self.continuityByModelOrID.removeAll()
            self.gattByPeripheralID.removeAll()
            self.cacheLock.unlock()
        }
    }

    func snapshots(nowUnix: UInt64, continuityFreshnessSeconds: UInt64) -> [UnifiedDeviceSnapshot] {
        cacheLock.lock()
        defer { cacheLock.unlock() }

        // Prune expired Continuity open-lid broadcasts.
        continuityByModelOrID = continuityByModelOrID.filter { _, snap in
            nowUnix <= snap.lastUpdatedUnix + continuityFreshnessSeconds
        }

        return Array(gattByPeripheralID.values) + Array(continuityByModelOrID.values)
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !isStopped else { return }
        switch central.state {
        case .poweredOn:
            if !isScanPaused {
                beginActiveCollection()
            }
        default:
            central.stopScan()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard !isStopped, !isScanPaused else { return }
        // Ignore far-away AirPods from neighboring desks/rooms (< -68 dBm) to prevent noisy false cards.
        let rssiValue = RSSI.intValue
        guard rssiValue != 127, rssiValue >= ContinuityBLECollector.minimumContinuityRSSI else { return }

        guard let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data else {
            return
        }
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let now = UInt64(Date().timeIntervalSince1970)
        guard let snapshot = ContinuityBLECollector.parseContinuityAdvertisement(
            manufacturerData,
            peripheralID: peripheral.identifier.uuidString,
            fallbackName: localName,
            nowUnix: now
        ) else {
            return
        }

        // Key by model ID so periodic BLE RPA UUID rotations overwrite in place instead of spawning duplicates.
        let cacheKey: String
        if let modelID = ContinuityBLECollector.continuityModelID(fromSnapshotID: snapshot.id) {
            cacheKey = String(format: "ble:continuity:%04x", modelID)
        } else {
            cacheKey = snapshot.id
        }

        cacheLock.lock()
        continuityByModelOrID[cacheKey] = snapshot
        cacheLock.unlock()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !isStopped else { return }
        peripheral.delegate = self
        peripheral.discoverServices([batteryServiceUUID])
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        trackedPeripherals.removeValue(forKey: peripheral.identifier)
        cacheLock.lock()
        gattByPeripheralID.removeValue(forKey: peripheral.identifier)
        cacheLock.unlock()
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else { return }
        for service in services where service.uuid == batteryServiceUUID {
            peripheral.discoverCharacteristics([batteryLevelCharUUID], for: service)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard error == nil, let characteristics = service.characteristics else { return }
        for characteristic in characteristics where characteristic.uuid == batteryLevelCharUUID {
            if characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
            if characteristic.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil,
              characteristic.uuid == batteryLevelCharUUID,
              let data = characteristic.value,
              let rawLevel = data.first,
              rawLevel <= 100
        else {
            return
        }

        let now = UInt64(Date().timeIntervalSince1970)
        let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false ? peripheral.name!.trimmingCharacters(in: .whitespacesAndNewlines) : "BLE Peripheral"
        let snapshot = UnifiedDeviceSnapshot(
            id: "ble:gatt:\(peripheral.identifier.uuidString.lowercased())",
            displayName: name,
            category: Self.inferCategory(from: name),
            transport: .bluetoothLe,
            sourceDriver: "macos::CoreBluetoothGATT",
            capacityPct: rawLevel,
            voltageMv: nil,
            parts: nil,
            chargingState: .unknown,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )

        cacheLock.lock()
        gattByPeripheralID[peripheral.identifier] = snapshot
        cacheLock.unlock()
    }

    // MARK: - Private BLE Helpers

    private func beginActiveCollection() {
        guard let central = centralManager, central.state == .poweredOn else { return }
        subscribeConnectedGATTPeripherals(using: central)
        // Passive advertisement scan strictly filtered in `didDiscover` for Apple 0x004C Type 0x07 frames.
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    private func subscribeConnectedGATTPeripherals(using central: CBCentralManager) {
        let connected = central.retrieveConnectedPeripherals(withServices: [batteryServiceUUID])
        let activeIDs = Set(connected.map(\.identifier))

        // Drop peripherals that are no longer connected to macOS.
        for id in Array(trackedPeripherals.keys) where !activeIDs.contains(id) {
            trackedPeripherals.removeValue(forKey: id)
            cacheLock.lock()
            gattByPeripheralID.removeValue(forKey: id)
            cacheLock.unlock()
        }

        for peripheral in connected {
            trackedPeripherals[peripheral.identifier] = peripheral
            peripheral.delegate = self
            switch peripheral.state {
            case .connected:
                if let batteryService = peripheral.services?.first(where: { $0.uuid == batteryServiceUUID }),
                   let levelChar = batteryService.characteristics?.first(where: { $0.uuid == batteryLevelCharUUID })
                {
                    peripheral.readValue(for: levelChar)
                } else {
                    peripheral.discoverServices([batteryServiceUUID])
                }
            case .disconnected:
                central.connect(peripheral, options: nil)
            default:
                break
            }
        }
    }

    private static func inferCategory(from name: String) -> DeviceCategory {
        let lower = name.lowercased()
        if lower.contains("pencil") || lower.contains("stylus") || lower.contains("手写笔") {
            return .other
        }
        if lower.contains("iphone") {
            return .phone
        }
        if lower.contains("ipad") {
            return .tablet
        }
        if lower.contains("apple watch") {
            return .watch
        }
        if lower.contains("airpods max") || lower.contains("headset") || lower.contains("headphone") {
            return .headset
        }
        if lower.contains("airpods") || lower.contains("buds") || lower.contains("earbud") {
            return .earbuds
        }
        if lower.contains("keyboard") || lower.contains("kbd") || lower.contains("键盘") {
            return .keyboard
        }
        if lower.contains("trackpad") || lower.contains("触控板") {
            return .trackpad
        }
        if lower.contains("mouse") || lower.contains("鼠标") {
            return .mouse
        }
        if lower.contains("controller") || lower.contains("gamepad") || lower.contains("xbox")
            || lower.contains("dualsense") || lower.contains("手柄")
        {
            return .controller
        }
        return .other
    }
}
