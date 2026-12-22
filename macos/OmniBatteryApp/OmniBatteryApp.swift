import AppKit
import SwiftUI
import WidgetKit

/// Primary entry point of `OmniBattery.app`, presenting an Apple Control-Center-style
/// `MenuBarExtra` window with a unified single-slot status bar label and a native macOS `Settings` scene.
@main
struct OmniBatteryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = BatteryDashboardStore()

    var body: some Scene {
        let _ = appDelegate.bind(store: store)
        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            MenuBarStatusLabel(
                devices: store.snapshot.devices,
                preferences: DevicePresentationPreferences.shared,
                l10n: OmniL10n.shared
            )
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
        }
    }
}

/// Unified single-slot menu bar status label rendering all four `MenuBarDisplayStyle` modes
/// (`smartCompact`, `iconOnly`, `lowestDevice`, `pinnedInline`) inside `MenuBarExtra` so left-clicking
/// any pinned peripheral or low-battery readout opens `MenuBarPopoverView` directly without spawning
/// a second notched-bar-consuming `NSStatusItem`.
private struct MenuBarStatusLabel: View {
    let devices: [UnifiedDeviceSnapshot]
    @Bindable var preferences: DevicePresentationPreferences
    @Bindable var l10n: OmniL10n
    @AppStorage("lowBatteryThresholdPct") private var lowBatteryThresholdPct = 20

    private var layout: MenuBarResolvedLayout {
        MenuBarLayoutPlanner.resolve(
            devices: devices,
            preferences: preferences.snapshotValue,
            lowBatteryThresholdPct: lowBatteryThresholdPct
        )
    }

    var body: some View {
        let lang = l10n.resolved
        let resolved = layout
        return HStack(spacing: 5) {
            if resolved.items.isEmpty {
                Image(systemName: resolved.fallbackSystemIcon)
                    .symbolRenderingMode(.hierarchical)
            } else {
                ForEach(resolved.items) { item in
                    HStack(spacing: 2.5) {
                        Image(systemName: item.symbolName)
                            .font(.system(size: 11.5, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                        Text(item.readoutText)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(textColor(for: item))
                        if item.isCharging {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9, weight: .bold))
                        }
                    }
                }
            }
        }
        .accessibilityLabel(accessibilityLabel(for: resolved, language: lang))
    }

    private func textColor(for item: MenuBarResolvedItem) -> Color {
        if item.isDimmed {
            return .secondary
        }
        if item.isCriticalAlert {
            return Color(nsColor: .systemRed)
        }
        if item.isLowAlert {
            return Color(nsColor: .systemOrange)
        }
        return .primary
    }

    private func accessibilityLabel(
        for resolved: MenuBarResolvedLayout,
        language lang: ResolvedLanguage
    ) -> String {
        guard !resolved.items.isEmpty else {
            return OmniL10n.text(zh: "OmniBattery 设备电量", en: "OmniBattery", language: lang)
        }
        let summary = resolved.items
            .map { "\($0.displayName) \($0.readoutText)" }
            .joined(separator: ", ")
        return OmniL10n.text(
            zh: "OmniBattery：\(summary)",
            en: "OmniBattery: \(summary)",
            language: lang
        )
    }
}

/// Lifecycle delegate performing startup self-healing for `WidgetKit` extension processes and
/// surfacing the Preferences window when the user reopens `OmniBattery.app` from Finder / Spotlight.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let widgetBundleIdentifier = "com.jingyao.omnibattery.widget"
    private weak var store: BatteryDashboardStore?

    /// Binds the active `BatteryDashboardStore` so app-reopen events can present `SettingsView`.
    func bind(store: BatteryDashboardStore) {
        self.store = store
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        PinnedMenuBarStatusController.shared.tearDownStatusItem()
        terminateStaleWidgetExtensionProcesses()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let store {
            SettingsWindowController.shared.show(rootView: SettingsView(store: store))
        }
        return true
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
