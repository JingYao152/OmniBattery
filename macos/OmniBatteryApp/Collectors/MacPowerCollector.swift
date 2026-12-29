import Foundation
import IOKit
import IOKit.ps
import notify

/// Detailed `AppleSmartBattery` telemetry extracted directly from the macOS IORegistry.
///
/// Follows the 2026+ Apple Silicon compatibility rule: computes real battery health strictly from
/// `NominalChargeCapacity / DesignCapacity` and never depends on removed top-level
/// `AppleRawMaxCapacity` or percentage-locked `MaxCapacity` fields.
public struct MacBatteryDiagnostics: Sendable, Equatable {
    /// True battery health percentage (`0.0...100.0`) derived from `NominalChargeCapacity / DesignCapacity`.
    public let healthPercent: Double?
    /// Total charge/discharge cycle count reported by `AppleSmartBattery`.
    public let cycleCount: Int?
    /// Nominal full-charge capacity in milliamp-hours (`mAh`).
    public let nominalChargeCapacityMah: Int?
    /// Factory design capacity in milliamp-hours (`mAh`).
    public let designCapacityMah: Int?
    /// Live pack voltage in millivolts (`mV`).
    public let voltageMv: UInt32?
    /// `true` when an external AC adapter or USB-C power source is attached.
    public let isExternalConnected: Bool
    /// `true` when the battery pack is actively charging.
    public let isCharging: Bool
    /// `true` when `AppleSmartBattery` reports a full charge state.
    public let isFullyCharged: Bool
    /// Negotiated AC adapter wattage reported via `AdapterDetails.Watts`, when available.
    public let adapterWatts: Int?

    /// Creates a normalized Apple Silicon / Intel `AppleSmartBattery` diagnostics snapshot.
    public init(
        healthPercent: Double?,
        cycleCount: Int?,
        nominalChargeCapacityMah: Int?,
        designCapacityMah: Int?,
        voltageMv: UInt32?,
        isExternalConnected: Bool,
        isCharging: Bool,
        isFullyCharged: Bool,
        adapterWatts: Int?
    ) {
        self.healthPercent = healthPercent
        self.cycleCount = cycleCount
        self.nominalChargeCapacityMah = nominalChargeCapacityMah
        self.designCapacityMah = designCapacityMah
        self.voltageMv = voltageMv
        self.isExternalConnected = isExternalConnected
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.adapterWatts = adapterWatts
    }
}

/// Native macOS power collector reading Apple Silicon / Intel `AppleSmartBattery` diagnostics
/// (`NominalChargeCapacity / DesignCapacity` health, cycle count, pack voltage) and external USB
/// HID UPS units via `IOPowerSources`, plus zero-polling passive IOKit power-change notifications.
///
/// On desktop Macs without an internal battery (such as Mac mini M4), the collector automatically
/// folds the internal Mac card and emits only attached USB HID UPS units (or an empty array when
/// no UPS is present).
public actor MacPowerCollector {
    /// Complete list of Darwin `notify` channels broadcast by macOS `powerd` for Type-4 Accessory
    /// Power Sources (`kIOPSAccNotifyAttach`, `kIOPSAccNotifyPowerSource`,
    /// `kIOPSAccNotifyPercentChange`, and `kIOPSAccNotifyTimeRemaining`).
    public nonisolated static let accessoryPowerNotificationChannels: [String] = [
        "com.apple.system.accpowersources.attach",
        "com.apple.system.accpowersources.source",
        "com.apple.system.accpowersources.percent",
        "com.apple.system.accpowersources.timeremaining",
    ]

    /// Latest `AppleSmartBattery` diagnostics sampled from IORegistry (`nil` on battery-less desktop Macs).
    public private(set) var latestDiagnostics: MacBatteryDiagnostics?

    private var monitorSession: PowerNotificationSession?

    /// Creates a new `MacPowerCollector` actor instance.
    public init() {}

    deinit {
        monitorSession?.stop()
    }

    /// Starts passive IOKit power-change monitoring via `IOServiceAddInterestNotification` (for
    /// `AppleSmartBattery` on MacBooks) and `IOPSNotificationCreateRunLoopSource` (for AC/UPS
    /// power source transitions on both MacBooks and desktop Macs such as Mac mini M4).
    ///
    /// - Parameter onChange: Sendable callback invoked whenever IOKit delivers a power state change.
    public func startMonitoring(onChange: @escaping @Sendable () -> Void) {
        monitorSession?.stop()
        let session = PowerNotificationSession(onChange: onChange)
        session.start()
        monitorSession = session
    }

    /// Stops all passive IOKit power-change notifications and releases associated kernel ports.
    public func stopMonitoring() {
        monitorSession?.stop()
        monitorSession = nil
    }

    /// Reads fresh `AppleSmartBattery` diagnostics from the macOS IORegistry.
    ///
    /// - Returns: `MacBatteryDiagnostics` on Macs with an internal battery, or `nil` on desktop
    ///   Macs without `AppleSmartBattery` (e.g. Mac mini M4).
    public func readSmartBatteryDiagnostics() -> MacBatteryDiagnostics? {
        let diag = Self.queryAppleSmartBattery()
        self.latestDiagnostics = diag
        return diag
    }

    /// Collects internal MacBook battery telemetry (enriched with `AppleSmartBattery` pack voltage
    /// and charging state) and any external USB HID UPS units reported by `IOPowerSources`.
    ///
    /// - Returns: Array of `UnifiedDeviceSnapshot` items; returns `[]` on a Mac mini M4 without UPS.
    public func collect() -> [UnifiedDeviceSnapshot] {
        let smartBattery = Self.queryAppleSmartBattery()
        self.latestDiagnostics = smartBattery

        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return []
        }

        let now = UInt64(Date().timeIntervalSince1970)
        var results: [UnifiedDeviceSnapshot] = []
        let localizedHostName = Host.current().localizedName ?? "Mac"

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any],
                  let rawName = desc[kIOPSNameKey as String] as? String,
                  let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
                  let max = desc[kIOPSMaxCapacityKey as String] as? Int,
                  max > 0
            else {
                continue
            }

            let transportType = (desc[kIOPSTransportTypeKey as String] as? String) ?? ""
            let powerType = (desc[kIOPSTypeKey as String] as? String) ?? ""
            let isInternal = transportType == (kIOPSInternalType as String)
                || powerType == (kIOPSInternalBatteryType as String)

            // On desktop Macs without AppleSmartBattery, ignore any phantom internal entries.
            if isInternal && smartBattery == nil {
                continue
            }

            let pct = UInt8(clamping: Int((Double(cur) / Double(max) * 100.0).rounded()))
            let isChargingIOPS = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            let isChargedIOPS = (desc[kIOPSIsChargedKey as String] as? Bool) ?? false
            let powerSourceState = (desc[kIOPSPowerSourceStateKey as String] as? String) ?? ""
            let onAC = powerSourceState == (kIOPSACPowerValue as String)

            let chargingState: ChargingState
            if isInternal, let diag = smartBattery {
                chargingState = Self.resolveInternalChargingState(
                    smartBattery: diag,
                    isChargingIOPS: isChargingIOPS,
                    isChargedIOPS: isChargedIOPS,
                    onAC: onAC
                )
            } else {
                if isChargedIOPS && onAC {
                    chargingState = .full
                } else if isChargingIOPS {
                    chargingState = .charging
                } else {
                    chargingState = .discharging
                }
            }

            let transport: TransportKind
            if isInternal {
                transport = .internal
            } else if transportType.localizedCaseInsensitiveContains("usb") {
                transport = .usbWired
            } else {
                transport = .internal
            }

            let displayName = isInternal ? localizedHostName : rawName
            let driverName = (isInternal && smartBattery != nil)
                ? "macos::AppleSmartBattery"
                : "macos::IOPowerSources"

            results.append(
                UnifiedDeviceSnapshot(
                    id: isInternal ? "mac:internal" : "mac:ups:\(Self.slugify(rawName))",
                    displayName: displayName,
                    category: isInternal ? .mac : .ups,
                    transport: transport,
                    sourceDriver: driverName,
                    capacityPct: pct,
                    voltageMv: isInternal ? smartBattery?.voltageMv : nil,
                    parts: nil,
                    chargingState: chargingState,
                    chargingConfirmedAtUnix: (chargingState == .charging || chargingState == .full) ? now : nil,
                    presence: .online,
                    lastUpdatedUnix: now,
                    isStale: false
                )
            )
        }
        return results
    }

    // MARK: - Pure IORegistry Extraction Helpers

    /// Parses an `AppleSmartBattery` IORegistry property dictionary into `MacBatteryDiagnostics`.
    ///
    /// Computes battery health exclusively from `NominalChargeCapacity / DesignCapacity` and
    /// never reads the deprecated top-level `AppleRawMaxCapacity` key.
    ///
    /// - Parameter properties: IORegistry property dictionary obtained from `AppleSmartBattery`.
    /// - Returns: Normalized `MacBatteryDiagnostics` snapshot.
    public nonisolated static func parseSmartBatteryProperties(
        _ properties: [String: Any]
    ) -> MacBatteryDiagnostics {
        let batteryData = properties["BatteryData"] as? [String: Any]

        let nominal = integerValue(properties["NominalChargeCapacity"])
            ?? integerValue(batteryData?["NominalChargeCapacity"])
        let design = integerValue(properties["DesignCapacity"])
            ?? integerValue(batteryData?["DesignCapacity"])
        let cycleCount = integerValue(properties["CycleCount"])
            ?? integerValue(batteryData?["CycleCount"])
        let rawVoltage = integerValue(properties["Voltage"])
            ?? integerValue(batteryData?["Voltage"])

        let healthPercent: Double?
        if let nominal, let design, nominal > 0, design > 0 {
            healthPercent = min(max((Double(nominal) / Double(design)) * 100.0, 0.0), 100.0)
        } else {
            healthPercent = nil
        }

        let voltageMv: UInt32? = (rawVoltage ?? 0) > 0 ? UInt32(clamping: rawVoltage ?? 0) : nil
        let isExternalConnected = (properties["ExternalConnected"] as? Bool) ?? false
        let isCharging = (properties["IsCharging"] as? Bool) ?? false
        let isFullyCharged = (properties["FullyCharged"] as? Bool) ?? false

        let adapterDetails = properties["AdapterDetails"] as? [String: Any]
        let adapterWatts = integerValue(adapterDetails?["Watts"])

        return MacBatteryDiagnostics(
            healthPercent: healthPercent,
            cycleCount: cycleCount,
            nominalChargeCapacityMah: nominal,
            designCapacityMah: design,
            voltageMv: voltageMv,
            isExternalConnected: isExternalConnected,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged,
            adapterWatts: adapterWatts
        )
    }

    /// Resolves the normalized `ChargingState` for an internal Mac battery from combined
    /// `AppleSmartBattery` IORegistry and `IOPowerSources` flags.
    ///
    /// `AppleSmartBattery`'s `FullyCharged` hardware flag can stay latched `true` after unplugging
    /// while the battery remains at 100%, so `.full` is only emitted when external power or active
    /// charging is confirmed (`isExternalConnected || onAC || isCharging || isChargingIOPS`).
    ///
    /// - Parameters:
    ///   - smartBattery: Parsed `AppleSmartBattery` IORegistry telemetry.
    ///   - isChargingIOPS: `kIOPSIsChargingKey` boolean from `IOPowerSources`.
    ///   - isChargedIOPS: `kIOPSIsChargedKey` boolean from `IOPowerSources`.
    ///   - onAC: `true` when `kIOPSPowerSourceStateKey == kIOPSACPowerValue`.
    /// - Returns: Normalized `ChargingState` (`.full`, `.charging`, or `.discharging`).
    public nonisolated static func resolveInternalChargingState(
        smartBattery: MacBatteryDiagnostics,
        isChargingIOPS: Bool,
        isChargedIOPS: Bool,
        onAC: Bool
    ) -> ChargingState {
        let onExternalPower = smartBattery.isExternalConnected
            || onAC
            || smartBattery.isCharging
            || isChargingIOPS
        if onExternalPower && (smartBattery.isFullyCharged || isChargedIOPS) {
            return .full
        }
        if smartBattery.isCharging || isChargingIOPS {
            return .charging
        }
        return .discharging
    }

    private nonisolated static func queryAppleSmartBattery() -> MacBatteryDiagnostics? {
        guard let matching = IOServiceMatching("AppleSmartBattery") else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        var unmanagedProps: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &unmanagedProps, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS,
              let props = unmanagedProps?.takeRetainedValue() as? [String: Any]
        else {
            return nil
        }
        return parseSmartBatteryProperties(props)
    }

    private nonisolated static func integerValue(_ raw: Any?) -> Int? {
        if let intVal = raw as? Int {
            return intVal
        }
        if let number = raw as? NSNumber {
            return number.intValue
        }
        return nil
    }

    private nonisolated static func slugify(_ raw: String) -> String {
        let lower = raw.lowercased()
        let allowed = lower.map { ch -> Character in
            ch.isLetter || ch.isNumber ? ch : "-"
        }
        return String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
    }
}

// MARK: - Passive IOKit Power Notification Session

private struct SendableRefcon: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
}

private final class PowerCallbackBox: @unchecked Sendable {
    let handler: @Sendable () -> Void

    init(handler: @escaping @Sendable () -> Void) {
        self.handler = handler
    }
}

private let smartBatteryInterestCallback: IOServiceInterestCallback = { refcon, _, _, _ in
    guard let refcon else { return }
    let box = Unmanaged<PowerCallbackBox>.fromOpaque(refcon).takeUnretainedValue()
    box.handler()
}

private let powerSourceRunLoopCallback: IOPowerSourceCallbackType = { context in
    guard let context else { return }
    let box = Unmanaged<PowerCallbackBox>.fromOpaque(context).takeUnretainedValue()
    box.handler()
}

private final class PowerNotificationSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.jingyao.omnibattery.iokit.power", qos: .utility)
    private let lock = NSLock()
    private let onChange: @Sendable () -> Void

    private var notifyPort: IONotificationPortRef?
    private var batteryNotification: io_object_t = IO_OBJECT_NULL
    private var smartBatteryRefcon: SendableRefcon?

    private var iopsRunLoopSource: CFRunLoopSource?
    private var iopsRefcon: SendableRefcon?
    private var accessoryNotifyTokens: [Int32] = []
    private var isStopped = false

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func start() {
        queue.async { [weak self] in
            self?.registerSmartBatteryInterest()
            self?.registerAccessoryPowerNotifications()
        }
        DispatchQueue.main.async { [weak self] in
            self?.registerPowerSourcesRunLoop()
        }
    }

    func stop() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        isStopped = true
        let notification = batteryNotification
        batteryNotification = IO_OBJECT_NULL
        let port = notifyPort
        notifyPort = nil
        let smartRefcon = smartBatteryRefcon
        smartBatteryRefcon = nil

        let rlSource = iopsRunLoopSource
        iopsRunLoopSource = nil
        let iopsRef = iopsRefcon
        iopsRefcon = nil
        let notifyTokens = accessoryNotifyTokens
        accessoryNotifyTokens.removeAll()
        lock.unlock()

        for token in notifyTokens {
            notify_cancel(token)
        }

        if notification != IO_OBJECT_NULL {
            IOObjectRelease(notification)
        }
        if let port {
            IONotificationPortDestroy(port)
        }
        if let smartRefcon {
            // Release after draining the dispatch queue so no in-flight interest callback touches it.
            queue.async {
                Unmanaged<PowerCallbackBox>.fromOpaque(smartRefcon.pointer).release()
            }
        }
        if rlSource != nil || iopsRef != nil {
            DispatchQueue.main.async {
                if let rlSource {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), rlSource, .defaultMode)
                    CFRunLoopSourceInvalidate(rlSource)
                }
                if let iopsRef {
                    Unmanaged<PowerCallbackBox>.fromOpaque(iopsRef.pointer).release()
                }
            }
        }
    }

    private func registerSmartBatteryInterest() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        lock.unlock()

        guard let matching = IOServiceMatching("AppleSmartBattery") else { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(service) }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, queue)

        let box = PowerCallbackBox(handler: onChange)
        let refcon = SendableRefcon(pointer: Unmanaged.passRetained(box).toOpaque())

        var notification: io_object_t = IO_OBJECT_NULL
        let kr = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            smartBatteryInterestCallback,
            refcon.pointer,
            &notification
        )

        guard kr == KERN_SUCCESS else {
            Unmanaged<PowerCallbackBox>.fromOpaque(refcon.pointer).release()
            IONotificationPortDestroy(port)
            return
        }

        lock.lock()
        if isStopped {
            lock.unlock()
            IOObjectRelease(notification)
            IONotificationPortDestroy(port)
            Unmanaged<PowerCallbackBox>.fromOpaque(refcon.pointer).release()
            return
        }
        notifyPort = port
        batteryNotification = notification
        smartBatteryRefcon = refcon
        lock.unlock()
    }

    private func registerPowerSourcesRunLoop() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        lock.unlock()

        let box = PowerCallbackBox(handler: onChange)
        let refcon = SendableRefcon(pointer: Unmanaged.passRetained(box).toOpaque())
        guard let source = IOPSNotificationCreateRunLoopSource(powerSourceRunLoopCallback, refcon.pointer)?.takeRetainedValue() else {
            Unmanaged<PowerCallbackBox>.fromOpaque(refcon.pointer).release()
            return
        }

        lock.lock()
        if isStopped {
            lock.unlock()
            CFRunLoopSourceInvalidate(source)
            Unmanaged<PowerCallbackBox>.fromOpaque(refcon.pointer).release()
            return
        }
        iopsRunLoopSource = source
        iopsRefcon = refcon
        lock.unlock()

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func registerAccessoryPowerNotifications() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        lock.unlock()

        let channels = MacPowerCollector.accessoryPowerNotificationChannels
        let callback = onChange
        var registered: [Int32] = []

        for channel in channels {
            var token: Int32 = 0
            let status = notify_register_dispatch(channel, &token, queue) { _ in
                callback()
            }
            if status == NOTIFY_STATUS_OK {
                registered.append(token)
            }
        }

        guard !registered.isEmpty else { return }
        lock.lock()
        if isStopped {
            lock.unlock()
            for token in registered {
                notify_cancel(token)
            }
            return
        }
        accessoryNotifyTokens.append(contentsOf: registered)
        lock.unlock()
    }
}
