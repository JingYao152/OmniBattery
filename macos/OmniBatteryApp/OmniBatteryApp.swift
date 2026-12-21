import AppKit
import SwiftUI
import WidgetKit

/// Primary entry point of `OmniBattery.app`, presenting an Apple Control-Center-style
/// `MenuBarExtra` window and a native macOS `Settings` scene.
@main
struct OmniBatteryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = BatteryDashboardStore()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            MenuBarStatusLabel(devices: store.snapshot.devices)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
        }
    }
}

/// Compact menu bar status item displaying an Apple hierarchical battery symbol and, when a
/// tracked peripheral falls to `<= 20%`, its tabular low-battery percentage warning.
private struct MenuBarStatusLabel: View {
    let devices: [UnifiedDeviceSnapshot]

    private var lowestAlertDevice: UnifiedDeviceSnapshot? {
        devices
            .filter {
                $0.hasKnownReading
                    && $0.presence != .offline
                    && $0.chargingState != .charging
                    && $0.capacityPct <= 20
            }
            .min(by: { $0.capacityPct < $1.capacityPct })
    }

    var body: some View {
        let lang = OmniL10n.shared.resolved
        return HStack(spacing: 4) {
            Image(systemName: lowestAlertDevice != nil ? "battery.25percent" : "battery.100percent")
                .symbolRenderingMode(.hierarchical)
            if let alert = lowestAlertDevice {
                Text("\(alert.capacityPct)%")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(accessibilityLabel(for: lang))
    }

    private func accessibilityLabel(for lang: ResolvedLanguage) -> String {
        if let alert = lowestAlertDevice {
            return OmniL10n.text(
                zh: "OmniBattery 低电量：\(alert.displayName) \(alert.capacityPct)%",
                en: "OmniBattery Low Battery: \(alert.displayName) \(alert.capacityPct)%",
                language: lang
            )
        }
        return OmniL10n.text(zh: "OmniBattery 设备电量", en: "OmniBattery", language: lang)
    }
}

/// Lifecycle delegate performing startup self-healing for `WidgetKit` extension processes.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let widgetBundleIdentifier = "com.jingyao.omnibattery.widget"

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateStaleWidgetExtensionProcesses()
    }

    /// Terminates any lingering old-version widget extension processes after in-place app updates
    /// so `chronod` never rejects timelines with `CHSErrorDomain 1050`.
    private func terminateStaleWidgetExtensionProcesses() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == Self.widgetBundleIdentifier
        }
        for proc in running {
            proc.terminate()
        }
        if !running.isEmpty {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
