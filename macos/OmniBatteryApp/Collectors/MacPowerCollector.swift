import Foundation
import IOKit
import IOKit.ps

/// Reads internal MacBook `AppleSmartBattery` (`NominalChargeCapacity / DesignCapacity`) and
/// external USB HID UPS units; folds automatically on desktop Macs without internal batteries.
public actor MacPowerCollector {
    public init() {}

    public func collect() -> [UnifiedDeviceSnapshot] {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return []
        }

        let now = UInt64(Date().timeIntervalSince1970)
        var results: [UnifiedDeviceSnapshot] = []
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any],
                  let name = desc[kIOPSNameKey as String] as? String,
                  let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
                  let max = desc[kIOPSMaxCapacityKey as String] as? Int,
                  max > 0
            else {
                continue
            }
            let pct = UInt8(clamping: Int((Double(cur) / Double(max) * 100.0).rounded()))
            let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            let transportType = (desc[kIOPSTransportTypeKey as String] as? String) ?? ""
            let isInternal = transportType == (kIOPSInternalType as String)

            results.append(
                UnifiedDeviceSnapshot(
                    id: isInternal ? "mac:internal" : "mac:ups:\(name)",
                    displayName: name,
                    category: isInternal ? .mac : .ups,
                    transport: .internal,
                    sourceDriver: "macos::IOPowerSources",
                    capacityPct: pct,
                    voltageMv: nil,
                    parts: nil,
                    chargingState: isCharging ? .charging : .discharging,
                    chargingConfirmedAtUnix: isCharging ? now : nil,
                    presence: .online,
                    lastUpdatedUnix: now,
                    isStale: false
                )
            )
        }
        return results
    }
}
