import Carbon.HIToolbox
import Foundation

/// L0 Zero-TCC Bluetooth battery collector: reads `system_profiler SPBluetoothDataType -json`
/// (~0.1s, zero permission prompts) and exposes `isSecureEventInputActive()` for BLE HID++ guards.
public actor SystemBTCollector {
    public init() {}

    public nonisolated static func isSecureEventInputActive() -> Bool {
        IsSecureEventInputEnabled()
    }

    public func collect() -> [UnifiedDeviceSnapshot] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        proc.arguments = ["SPBluetoothDataType", "-json"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()

        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return [] }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return Self.parseSystemProfilerJSON(data)
        } catch {
            return []
        }
    }

    nonisolated static func parsePercent(_ raw: Any?) -> UInt8? {
        guard let text = raw as? String else { return nil }
        let digits = text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let val = Int(digits), (0...100).contains(val) else { return nil }
        return UInt8(val)
    }

    nonisolated static func parseSystemProfilerJSON(_ data: Data) -> [UnifiedDeviceSnapshot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPBluetoothDataType"] as? [[String: Any]]
        else {
            return []
        }
        let now = UInt64(Date().timeIntervalSince1970)
        var snapshots: [UnifiedDeviceSnapshot] = []
        for controller in items {
            guard let connectedList = controller["device_connected"] as? [[String: [String: Any]]] else {
                continue
            }
            for entry in connectedList {
                for (name, attrs) in entry {
                    let main = parsePercent(attrs["device_batteryLevelMain"])
                    let left = parsePercent(attrs["device_batteryLevelLeft"])
                    let right = parsePercent(attrs["device_batteryLevelRight"])
                    let casePct = parsePercent(attrs["device_batteryLevelCase"])
                    guard main != nil || left != nil || right != nil || casePct != nil else {
                        continue
                    }
                    let primary = main ?? [left, right].compactMap { $0 }.min() ?? casePct ?? 0
                    let parts = (left != nil || right != nil || casePct != nil)
                        ? EarbudParts(left: left, right: right, caseLevel: casePct)
                        : nil
                    let addr = (attrs["device_address"] as? String) ?? name
                    snapshots.append(
                        UnifiedDeviceSnapshot(
                            id: "bt:\(addr)",
                            displayName: name,
                            category: parts != nil ? .earbuds : .other,
                            transport: .bluetoothLe,
                            sourceDriver: "macos::SPBluetoothDataType",
                            capacityPct: primary,
                            voltageMv: nil,
                            parts: parts,
                            chargingState: .unknown,
                            chargingConfirmedAtUnix: nil,
                            presence: .online,
                            lastUpdatedUnix: now,
                            isStale: false
                        )
                    )
                }
            }
        }
        return snapshots
    }
}
