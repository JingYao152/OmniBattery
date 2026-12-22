import AppKit
import SwiftUI

/// Pure, deterministic presentation rules for the `OmniBattery` native macOS Preferences window
/// in an `LSUIElement = true` (`.accessory` activation policy) menu-bar-only application.
///
/// Extracted as a `Sendable` namespace so window behavior, bilingual titles, and `NSStatusBarWindow`
/// safety guards are deterministically unit-tested under Swift 6 strict concurrency without spawning
/// interactive GUI sessions.
public enum SettingsWindowPresentationPolicy: Sendable {
    /// Standard content width (`630pt`) matching the Liquid Glass sidebar `SettingsView`.
    public static let defaultContentWidth: CGFloat = 630
    /// Standard content height (`520pt`) matching the Liquid Glass sidebar `SettingsView`.
    public static let defaultContentHeight: CGFloat = 520

    /// Standard AppKit window style mask for a fixed-size macOS Settings window.
    public static var styleMask: NSWindow.StyleMask {
        [.titled, .closable, .miniaturizable]
    }

    /// Window collection behavior ensuring Preferences surfaces on the currently active desktop Space
    /// or alongside full-screen apps rather than jumping to a background Space or ordering behind windows.
    public static var collectionBehavior: NSWindow.CollectionBehavior {
        [.moveToActiveSpace, .fullScreenAuxiliary]
    }

    /// Resolves the localized Preferences window title for `language`.
    ///
    /// - Parameter language: Active resolved display language.
    /// - Returns: `"OmniBattery 偏好设置"` for Simplified Chinese or `"OmniBattery Settings"` for English.
    public static func windowTitle(for language: ResolvedLanguage) -> String {
        OmniL10n.text(
            zh: "OmniBattery 偏好设置",
            en: "OmniBattery Settings",
            language: language
        )
    }

    /// Determines whether an AppKit window class belongs to a transient `MenuBarExtra` dropdown
    /// popover panel that should be ordered out before surfacing the Preferences window, while
    /// strictly protecting `NSStatusBarWindow` (which hosts the menu bar icon itself).
    ///
    /// - Parameters:
    ///   - windowClassName: Objective-C runtime class name of the candidate `NSWindow`.
    ///   - isVisible: Whether the candidate window is currently visible on screen.
    ///   - isTargetSettingsWindow: `true` when the candidate is the Preferences window itself.
    /// - Returns: `true` only for visible transient `MenuBarExtra` / popover host panels.
    public static func shouldOrderOutTransientPopoverWindow(
        windowClassName: String,
        isVisible: Bool,
        isTargetSettingsWindow: Bool
    ) -> Bool {
        guard isVisible, !isTargetSettingsWindow else { return false }
        // Never hide NSStatusBarWindow — ordering it out removes the menu bar status item itself.
        if windowClassName.contains("NSStatusBarWindow") {
            return false
        }
        return windowClassName.contains("MenuBarExtraWindow")
            || windowClassName.contains("NSPopoverWindow")
    }
}

/// Dedicated `@MainActor` AppKit window controller presenting `OmniBattery`'s `SettingsView` reliably
/// from an `LSUIElement = true` (`MenuBarExtra`) context on macOS 14 Sonoma and macOS 15+ Sequoia.
///
/// Replaces SwiftUI's `SettingsLink` inside non-activating `MenuBarExtra(.window)` panels—which
/// otherwise triggers conditional `orderFront` from a non-active application and leaves the Settings
/// window buried beneath the frontmost app or unresponsive to `⌘,`.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// Shared main-actor singleton managing the single reusable Preferences window.
    public static let shared = SettingsWindowController()

    private static let autosaveFrameName = "OmniBatterySettingsWindowV2"

    private var window: NSWindow?
    private var hostingController: NSHostingController<AnyView>?
    private var defaultsObserverToken: NSObjectProtocol?

    /// Read-only access to the underlying `NSWindow` (exposed for diagnostics and unit tests).
    public var managedWindow: NSWindow? {
        window
    }

    override private init() {
        super.init()
        defaultsObserverToken = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshWindowTitle(language: OmniL10n.shared.resolved)
            }
        }
    }

    /// Presents (or reuses and focuses) the Preferences window hosting `rootView`, cleanly dismissing
    /// any open `MenuBarExtra` popover panel and activating `OmniBattery` into the active Space.
    ///
    /// - Parameters:
    ///   - rootView: SwiftUI settings root view (typically `SettingsView(store: store)`).
    ///   - l10n: Active localization controller supplying the resolved window title language.
    ///   - dismissPopover: Optional `@MainActor` closure dismissing the calling `MenuBarExtra` view.
    public func show<Content: View>(
        rootView: Content,
        l10n: OmniL10n = .shared,
        dismissPopover: (@MainActor () -> Void)? = nil
    ) {
        dismissPopover?()
        orderOutTransientMenuBarPanels()

        let wrappedRoot = AnyView(rootView)
        let targetWindow = ensureWindow(with: wrappedRoot, language: l10n.resolved)
        activateAndBringToFront(targetWindow)

        // Re-assert activation on the next main RunLoop turn so MenuBarExtraWindow teardown
        // resignation on macOS 14/15 never steals key focus back from the Preferences window.
        DispatchQueue.main.async { [weak self, weak targetWindow] in
            guard let self, let targetWindow else { return }
            self.orderOutTransientMenuBarPanels()
            self.activateAndBringToFront(targetWindow)
        }
    }

    /// Updates the Preferences window title immediately when the user switches UI languages.
    ///
    /// - Parameter language: Newly resolved display language.
    public func refreshWindowTitle(language: ResolvedLanguage) {
        guard let window else { return }
        let expected = SettingsWindowPresentationPolicy.windowTitle(for: language)
        if window.title != expected {
            window.title = expected
        }
    }

    // MARK: - Private Window Lifecycle & Focus Helpers

    private func ensureWindow(with rootView: AnyView, language: ResolvedLanguage) -> NSWindow {
        let title = SettingsWindowPresentationPolicy.windowTitle(for: language)
        if let existingWindow = window, let existingHost = hostingController {
            existingHost.rootView = rootView
            if existingWindow.title != title {
                existingWindow.title = title
            }
            existingWindow.collectionBehavior = SettingsWindowPresentationPolicy.collectionBehavior
            return existingWindow
        }

        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = [.preferredContentSize]

        let rect = NSRect(
            x: 0,
            y: 0,
            width: SettingsWindowPresentationPolicy.defaultContentWidth,
            height: SettingsWindowPresentationPolicy.defaultContentHeight
        )
        let newWindow = NSWindow(
            contentRect: rect,
            styleMask: SettingsWindowPresentationPolicy.styleMask,
            backing: .buffered,
            defer: false
        )
        newWindow.contentViewController = host
        newWindow.title = title
        newWindow.isReleasedWhenClosed = false
        newWindow.collectionBehavior = SettingsWindowPresentationPolicy.collectionBehavior
        newWindow.tabbingMode = .disallowed
        newWindow.delegate = self
        newWindow.setContentSize(rect.size)

        if !newWindow.setFrameUsingName(Self.autosaveFrameName) {
            centerWindowOnActiveScreen(newWindow)
        }
        newWindow.setFrameAutosaveName(Self.autosaveFrameName)

        self.hostingController = host
        self.window = newWindow
        return newWindow
    }

    private func centerWindowOnActiveScreen(_ targetWindow: NSWindow) {
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen = activeScreen else {
            targetWindow.center()
            return
        }
        let visible = screen.visibleFrame
        let size = targetWindow.frame.size
        let originX = visible.midX - (size.width * 0.5)
        let originY = visible.midY - (size.height * 0.5) + (visible.height * 0.06)
        targetWindow.setFrameOrigin(NSPoint(x: round(originX), y: round(originY)))
    }

    private func orderOutTransientMenuBarPanels() {
        for candidate in NSApp.windows {
            if SettingsWindowPresentationPolicy.shouldOrderOutTransientPopoverWindow(
                windowClassName: candidate.className,
                isVisible: candidate.isVisible,
                isTargetSettingsWindow: candidate === window
            ) {
                candidate.orderOut(nil)
            }
        }
    }

    private func activateAndBringToFront(_ targetWindow: NSWindow) {
        if targetWindow.isMiniaturized {
            targetWindow.deminiaturize(nil)
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        targetWindow.makeKeyAndOrderFront(nil)
        targetWindow.orderFrontRegardless()
    }
}
