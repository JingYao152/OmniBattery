import AppKit
import SwiftUI

/// `@MainActor` AppKit companion status-bar controller rendering up to two user-pinned peripherals
/// right beside the `OmniBattery` menu bar icon using SF Symbols 6 hierarchical glyphs and
/// SF Pro Rounded tabular digits (`monospacedDigit`) so menu bar width never jitters.
@MainActor
final class PinnedMenuBarStatusController: NSObject {
    /// Shared singleton lifecycle manager for the companion pinned-device status item.
    static let shared = PinnedMenuBarStatusController()

    private var statusItem: NSStatusItem?
    private weak var boundPreferences: DevicePresentationPreferences?
    private var lastDevices: [UnifiedDeviceSnapshot] = []

    private override init() {
        super.init()
    }

    /// Synchronizes the macOS menu bar companion readout with the latest device snapshot and user
    /// pinning preferences.
    ///
    /// When no pinned devices are configured (or running inside Xcode Canvas previews), any active
    /// companion `NSStatusItem` is removed cleanly from `NSStatusBar.system`.
    ///
    /// - Parameters:
    ///   - devices: Latest normalized battery snapshots from `BatteryDashboardStore`.
    ///   - preferences: Observable device presentation preference store.
    func sync(devices: [UnifiedDeviceSnapshot], preferences: DevicePresentationPreferences) {
        boundPreferences = preferences
        lastDevices = devices
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else {
            tearDownStatusItem()
            return
        }

        let byID = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let pinnedDevices: [UnifiedDeviceSnapshot] = preferences.pinnedDeviceIDs
            .prefix(AppleDesignTokens.maxPinnedMenuBarDevices)
            .compactMap { id in
                guard !preferences.isHidden(id), let dev = byID[id] else { return nil }
                return dev
            }

        guard !pinnedDevices.isEmpty else {
            tearDownStatusItem()
            return
        }

        let lang = OmniL10n.shared.resolved
        let item = ensureStatusItem()
        if let button = item.button {
            button.attributedTitle = buildAttributedTitle(for: pinnedDevices, preferences: preferences, language: lang)
            let summary = pinnedDevices
                .map { dev in
                    let readout = dev.hasKnownReading ? "\(dev.capacityPct)%" : "—"
                    return "\(preferences.resolvedName(for: dev)) \(readout)"
                }
                .joined(separator: " · ")
            button.toolTip = OmniL10n.text(
                zh: "OmniBattery 已固定外设：\(summary)",
                en: "OmniBattery Pinned: \(summary)",
                language: lang
            )
            button.setAccessibilityLabel(
                OmniL10n.text(
                    zh: "已固定外设电量：\(summary)",
                    en: "Pinned device battery levels: \(summary)",
                    language: lang
                )
            )
        }
        item.menu = buildContextMenu(for: pinnedDevices, preferences: preferences, language: lang)
    }

    /// Re-renders the companion `NSStatusItem` tooltip, accessibility label, and context menu
    /// immediately after an in-app language change even when the menu bar popover is closed.
    func refreshForLanguageChange() {
        guard let prefs = boundPreferences, statusItem != nil else { return }
        sync(devices: lastDevices, preferences: prefs)
    }

    /// Removes the companion `NSStatusItem` if currently installed.
    func tearDownStatusItem() {
        guard let existing = statusItem else { return }
        NSStatusBar.system.removeStatusItem(existing)
        statusItem = nil
    }

    private func ensureStatusItem() -> NSStatusItem {
        if let existing = statusItem {
            return existing
        }
        let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = created
        return created
    }

    private func buildAttributedTitle(
        for pinnedDevices: [UnifiedDeviceSnapshot],
        preferences: DevicePresentationPreferences,
        language lang: ResolvedLanguage
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
        let roundedFont: NSFont
        if let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) {
            let tabularRoundedDesc = roundedDesc.addingAttributes([
                .featureSettings: [
                    [
                        NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                        NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
                    ],
                ],
            ])
            roundedFont = NSFont(descriptor: tabularRoundedDesc, size: 12.0) ?? baseFont
        } else {
            roundedFont = baseFont
        }

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            .applying(.preferringHierarchical())
        let boltConfig = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)

        for (index, dev) in pinnedDevices.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: "  ", attributes: [.font: roundedFont]))
            }

            let symbolName = AppleDesignTokens.symbolName(for: dev.category)
            if let image = NSImage(
                systemSymbolName: symbolName,
                accessibilityDescription: preferences.resolvedName(for: dev)
            )?.withSymbolConfiguration(symbolConfig) {
                image.isTemplate = true
                let attachment = NSTextAttachment()
                attachment.image = image
                attachment.bounds = CGRect(
                    x: 0,
                    y: -2.0,
                    width: image.size.width,
                    height: image.size.height
                )
                result.append(NSAttributedString(attachment: attachment))
            }

            let pctText = dev.hasKnownReading ? " \(dev.capacityPct)%" : " —"
            var textAttributes: [NSAttributedString.Key: Any] = [.font: roundedFont]
            if !dev.hasKnownReading || dev.presence == .offline || dev.isStale {
                textAttributes[.foregroundColor] = NSColor.secondaryLabelColor
            } else if dev.chargingState != .charging && dev.capacityPct <= 10 {
                textAttributes[.foregroundColor] = NSColor.systemRed
            } else if dev.chargingState != .charging && dev.capacityPct <= 20 {
                textAttributes[.foregroundColor] = NSColor.systemOrange
            }
            result.append(NSAttributedString(string: pctText, attributes: textAttributes))

            if dev.hasKnownReading && dev.presence != .offline && !dev.isStale && dev.chargingState == .charging,
               let bolt = NSImage(
                   systemSymbolName: "bolt.fill",
                   accessibilityDescription: OmniL10n.text(zh: "充电中", en: "Charging", language: lang)
               )?.withSymbolConfiguration(boltConfig) {
                bolt.isTemplate = true
                let boltAttachment = NSTextAttachment()
                boltAttachment.image = bolt
                boltAttachment.bounds = CGRect(
                    x: 1.5,
                    y: -1.0,
                    width: bolt.size.width,
                    height: bolt.size.height
                )
                result.append(NSAttributedString(attachment: boltAttachment))
            }
        }

        return result
    }

    private func buildContextMenu(
        for pinnedDevices: [UnifiedDeviceSnapshot],
        preferences: DevicePresentationPreferences,
        language lang: ResolvedLanguage
    ) -> NSMenu {
        let menu = NSMenu(title: OmniL10n.text(zh: "已固定外设", en: "Pinned Devices", language: lang))

        let header = NSMenuItem(
            title: OmniL10n.text(
                zh: "已固定到菜单栏（最多 \(AppleDesignTokens.maxPinnedMenuBarDevices) 台）",
                en: "Pinned to Menu Bar (Up to \(AppleDesignTokens.maxPinnedMenuBarDevices))",
                language: lang
            ),
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        for dev in pinnedDevices {
            let name = preferences.resolvedName(for: dev)
            let status = AppleDesignTokens.statusDescription(for: dev, language: lang)
            let readout = dev.hasKnownReading ? "\(dev.capacityPct)%" : "—"
            let info = NSMenuItem(title: "\(name)  \(readout) · \(status)", action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)

            let unpinItem = NSMenuItem(
                title: OmniL10n.text(zh: "取消固定「\(name)」", en: "Unpin “\(name)”", language: lang),
                action: #selector(handleUnpinSingle(_:)),
                keyEquivalent: ""
            )
            unpinItem.target = self
            unpinItem.representedObject = dev.id
            menu.addItem(unpinItem)
        }

        if pinnedDevices.count > 1 {
            menu.addItem(.separator())
            let clearAll = NSMenuItem(
                title: OmniL10n.text(zh: "取消全部固定", en: "Unpin All", language: lang),
                action: #selector(handleUnpinAll(_:)),
                keyEquivalent: ""
            )
            clearAll.target = self
            menu.addItem(clearAll)
        }

        return menu
    }

    @objc private func handleUnpinSingle(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let prefs = boundPreferences else { return }
        prefs.unpin(id)
        sync(devices: lastDevices, preferences: prefs)
    }

    @objc private func handleUnpinAll(_ sender: NSMenuItem) {
        boundPreferences?.unpinAll()
        tearDownStatusItem()
    }
}
