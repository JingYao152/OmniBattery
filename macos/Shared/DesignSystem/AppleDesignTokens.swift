import AppKit
import SwiftUI

/// Single-source-of-truth Apple Human Interface Guidelines (HIG) design tokens shared across
/// `OmniBattery.app` (`MenuBarExtra` Control Center popover) and `OmniBatteryWidgetExtension`.
///
/// Uses 100% first-party macOS dynamic semantic colors, vibrancy materials, continuous squircle
/// geometry, and SF Pro Rounded tabular digits.
public enum AppleDesignTokens {
    // MARK: - Layout & Geometry (Apple 4pt Spatial Grid)

    /// Standard Control Center menu bar popover width (`340pt`).
    public static let popoverWidth: CGFloat = 340
    /// Outer padding matching macOS Control Center modules (`14pt`).
    public static let modulePadding: CGFloat = 14
    /// Continuous corner radius for Control Center module cards (`14pt`).
    public static let cardCornerRadius: CGFloat = 14
    /// Continuous corner radius for transport and earbud micro-pills (`7pt`).
    public static let pillCornerRadius: CGFloat = 7
    /// Specular inner hairline stroke width (`0.5pt`).
    public static let hairlineWidth: CGFloat = 0.5

    // MARK: - Semantic Battery Color Mapping

    /// Resolves the dynamic Apple system semantic color for a device's battery state.
    ///
    /// - Parameters:
    ///   - percentage: Clamped state-of-charge (`0...100`).
    ///   - chargingState: Current charging direction.
    ///   - presence: Live reachability or light-sleep status.
    ///   - isStale: Whether the reading has exceeded its freshness window.
    /// - Returns: Dynamic `Color` adapting automatically to Light Mode, Dark Mode, and High Contrast.
    public static func batteryTint(
        percentage: UInt8,
        chargingState: ChargingState,
        presence: PresenceState,
        isStale: Bool
    ) -> Color {
        if presence == .offline || isStale {
            return .secondary
        }
        if chargingState == .charging || chargingState == .full {
            return Color(nsColor: .systemGreen)
        }
        switch percentage {
        case 0...10:
            return Color(nsColor: .systemRed)
        case 11...20:
            return Color(nsColor: .systemOrange)
        default:
            return Color(nsColor: .systemGreen)
        }
    }

    // MARK: - SF Symbols 6 Glyph & Transport Label Mapping

    /// Maps a `DeviceCategory` to its canonical SF Symbols 6 hierarchical symbol name.
    public static func symbolName(for category: DeviceCategory) -> String {
        switch category {
        case .mac:
            return "laptopcomputer"
        case .ups:
            return "bolt.batteryblock.fill"
        case .phone:
            return "iphone"
        case .tablet:
            return "ipad"
        case .watch:
            return "applewatch"
        case .earbuds:
            return "airpodspro"
        case .headset:
            return "headphones"
        case .mouse:
            return "computermouse.fill"
        case .keyboard:
            return "keyboard.fill"
        case .trackpad:
            return "rectangle.and.hand.point.up.left.fill"
        case .controller:
            return "gamecontroller.fill"
        case .other:
            return "dot.radiowaves.left.and.right"
        }
    }

    /// Maps a `TransportKind` to a compact user-facing Apple badge label.
    public static func transportBadgeTitle(for transport: TransportKind) -> String {
        switch transport {
        case .internal:
            return "内置"
        case .usb24g:
            return "2.4G"
        case .usbWired:
            return "USB-C"
        case .wifiLockdown, .wifiCompanion:
            return "Wi-Fi"
        case .bluetoothClassic:
            return "BT"
        case .bluetoothLe:
            return "BLE"
        case .remoteLan:
            return "跨机"
        }
    }

    // MARK: - Showcase Sample Dataset (Design Preview & Xcode Canvas)

    /// Realistic showcase dataset modeling the developer's Mac mini M4 desk setup
    /// (`Compx VGN 2.4G Mouse`, `iPhone`, `Apple Watch`, `AirPods Pro`, `2.4G Keyboard`).
    public static func showcaseDevices(nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)) -> [UnifiedDeviceSnapshot] {
        [
            UnifiedDeviceSnapshot(
                id: "hid:3554:f503:vgn-dragonfly",
                displayName: "VGN 蜻蜓无线鼠标",
                category: .mouse,
                transport: .usb24g,
                sourceDriver: "hub_core::kysona",
                capacityPct: 85,
                voltageMv: 4045,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .asleep,
                lastUpdatedUnix: nowUnix - 18,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "bt:airpods-pro-2",
                displayName: "AirPods Pro",
                category: .earbuds,
                transport: .bluetoothLe,
                sourceDriver: "macos::SPBluetoothDataType",
                capacityPct: 89,
                voltageMv: nil,
                parts: EarbudParts(left: 92, right: 89, caseLevel: 76),
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 5,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "idevice:iphone-wifi",
                displayName: "iPhone",
                category: .phone,
                transport: .wifiLockdown,
                sourceDriver: "idevice::diagnostics_relay",
                capacityPct: 94,
                voltageMv: 4290,
                parts: nil,
                chargingState: .charging,
                chargingConfirmedAtUnix: nowUnix,
                presence: .online,
                lastUpdatedUnix: nowUnix - 12,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "idevice:apple-watch",
                displayName: "Apple Watch",
                category: .watch,
                transport: .wifiCompanion,
                sourceDriver: "idevice::companion_proxy",
                capacityPct: 18,
                voltageMv: nil,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 25,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "hid:1a2c:7fff:24g-kbd",
                displayName: "2.4G 无线机械键盘",
                category: .keyboard,
                transport: .usb24g,
                sourceDriver: "hub_core::inspector",
                capacityPct: 64,
                voltageMv: 3910,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 30,
                isStale: false
            ),
        ]
    }
}
