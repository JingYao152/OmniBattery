import CoreBluetooth
import Foundation

/// L1 Opt-In Continuity BLE (`0x004C` / `0x07`) & GATT `0x180F` collector.
/// Disabled by default so first-launch experience triggers zero Bluetooth TCC permission dialogs.
public actor ContinuityBLECollector {
    private var isEnabled: Bool = false

    public init() {}

    public func setEnabled(_ enabled: Bool) {
        self.isEnabled = enabled
    }

    public func collectConnectedGATT() -> [UnifiedDeviceSnapshot] {
        guard isEnabled else { return [] }
        return []
    }
}
