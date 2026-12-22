import Foundation
import Observation
import WidgetKit

/// Concrete UI display language resolved from `AppLanguage` and macOS preferred languages.
public enum ResolvedLanguage: String, Equatable, Codable, Sendable {
    /// Simplified Chinese (`zh-Hans`).
    case zhHans = "zh-Hans"
    /// English (`en`).
    case en = "en"
}

/// User-selectable interface language persisted across `OmniBattery.app`, `BatteryAlertNotifier`,
/// and `OmniBatteryWidgetExtension` under the shared `"appLanguage"` `UserDefaults` key.
public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Automatically follow the active macOS system preferred language.
    case system = "system"
    /// Force Simplified Chinese (`zh-Hans`).
    case zhHans = "zh-Hans"
    /// Force English (`en`).
    case en = "en"

    /// Shared `UserDefaults` key synchronized across App Group and `.standard`.
    public static let defaultsKey = "appLanguage"

    /// Stable SwiftUI identifier for `ForEach` and `Picker` tags.
    public var id: String { rawValue }

    /// Resolves this preference into a concrete `ResolvedLanguage`.
    ///
    /// - Parameter preferredLanguages: Ordered BCP-47 language tags (defaults to `Locale.preferredLanguages`).
    /// - Returns: `.zhHans` when explicitly Chinese or when `.system` resolves to a Chinese locale; otherwise `.en`.
    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        case .system:
            if let primary = preferredLanguages.first?.lowercased() {
                return primary.hasPrefix("zh") ? .zhHans : .en
            }
            let code = Locale.current.language.languageCode?.identifier.lowercased() ?? "en"
            return code.hasPrefix("zh") ? .zhHans : .en
        }
    }

    /// Returns the localized picker title for this language option.
    ///
    /// - Parameter language: Active resolved display language used for `"Follow System"`.
    /// - Returns: Native script label for explicit languages, or localized system-follow label.
    public func displayName(in language: ResolvedLanguage) -> String {
        switch self {
        case .system:
            return OmniL10n.text(zh: "跟随系统", en: "Follow System", language: language)
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }
}

/// Stateless, `Sendable` persistence bridge synchronizing the `"appLanguage"` preference across
/// `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)`, an atomic JSON mirror file
/// (`ui-language.v1.json` inside `AppGroupStore.containerURL()` for unsigned sandboxed widgets),
/// and `UserDefaults.standard`.
///
/// Safe to call from both `@MainActor` SwiftUI views and non-isolated `WidgetKit` timeline providers.
public enum OmniL10nStore: Sendable {
    /// Shared `UserDefaults` preference key (`"appLanguage"`).
    public static let defaultsKey = AppLanguage.defaultsKey
    /// Shared container JSON mirror filename enabling read-only sandbox language sync without `cfprefsd`.
    public static let languageMirrorFileName = "ui-language.v1.json"

    /// Wire payload stored in `ui-language.v1.json`.
    private struct LanguageMirrorPayload: Codable, Sendable {
        let schemaVersion: Int
        let appLanguage: String
    }

    /// Whether the current process runs inside an `.app` or `.appex` bundle (skipping implicit
    /// `~/Library/Group Containers` file probes in unbundled CLI test binaries to avoid macOS 15 TCC modals).
    private static var runsInsideAppOrExtensionBundle: Bool {
        let path = Bundle.main.bundlePath
        return path.hasSuffix(".app") || path.hasSuffix(".appex")
    }

    /// Resolves the shared JSON language mirror URL inside `AppGroupStore.containerURL()`.
    public static func languageMirrorURL() -> URL {
        AppGroupStore.containerURL().appendingPathComponent(languageMirrorFileName, isDirectory: false)
    }

    /// Reads the persisted `AppLanguage`, checking the shared App Group suite first, then the atomic
    /// `ui-language.v1.json` container mirror, and finally `.standard`.
    ///
    /// - Parameters:
    ///   - groupDefaults: Optional App Group `UserDefaults` override for isolated unit testing.
    ///   - standardDefaults: Fallback process `UserDefaults` (defaults to `.standard`).
    ///   - mirrorURL: Optional `ui-language.v1.json` URL override for isolated unit testing.
    /// - Returns: Stored `AppLanguage`, or `.system` when unset or unrecognized.
    public static func loadLanguage(
        groupDefaults: UserDefaults? = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier),
        standardDefaults: UserDefaults = .standard,
        mirrorURL: URL? = nil
    ) -> AppLanguage {
        if let raw = groupDefaults?.string(forKey: defaultsKey),
           let parsed = AppLanguage(rawValue: raw) {
            return parsed
        }
        if let targetURL = mirrorURL ?? (runsInsideAppOrExtensionBundle ? languageMirrorURL() : nil),
           let data = try? Data(contentsOf: targetURL),
           let payload = try? JSONDecoder().decode(LanguageMirrorPayload.self, from: data),
           payload.schemaVersion == 1,
           let parsed = AppLanguage(rawValue: payload.appLanguage) {
            return parsed
        }
        if let raw = standardDefaults.string(forKey: defaultsKey),
           let parsed = AppLanguage(rawValue: raw) {
            return parsed
        }
        return .system
    }

    /// Persists `language` to App Group `UserDefaults`, the atomic `ui-language.v1.json` container
    /// mirror, and `UserDefaults.standard`, optionally triggering `WidgetCenter.shared.reloadAllTimelines()`.
    ///
    /// - Parameters:
    ///   - language: New interface language selection.
    ///   - reloadWidgets: When `true` (and not inside Xcode Canvas previews), immediately reloads
    ///     all `OmniBatteryWidget` timelines so desktop widgets reflect the new language.
    ///   - groupDefaults: Optional App Group `UserDefaults` override for isolated unit testing.
    ///   - standardDefaults: Process `UserDefaults` (defaults to `.standard`).
    ///   - mirrorURL: Optional `ui-language.v1.json` URL override for isolated unit testing.
    public static func saveLanguage(
        _ language: AppLanguage,
        reloadWidgets: Bool = true,
        groupDefaults: UserDefaults? = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier),
        standardDefaults: UserDefaults = .standard,
        mirrorURL: URL? = nil
    ) {
        groupDefaults?.set(language.rawValue, forKey: defaultsKey)
        standardDefaults.set(language.rawValue, forKey: defaultsKey)

        if let targetURL = mirrorURL ?? (runsInsideAppOrExtensionBundle ? languageMirrorURL() : nil) {
            let payload = LanguageMirrorPayload(schemaVersion: 1, appLanguage: language.rawValue)
            if let encoded = try? JSONEncoder().encode(payload) {
                let parent = targetURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                try? encoded.write(to: targetURL, options: .atomic)
            }
        }

        if reloadWidgets,
           ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Resolves `language` against `preferredLanguages` into a concrete `ResolvedLanguage`.
    ///
    /// - Parameters:
    ///   - language: Selected `AppLanguage`.
    ///   - preferredLanguages: Ordered BCP-47 language identifiers.
    /// - Returns: Resolved `.zhHans` or `.en`.
    public static func resolvedLanguage(
        for language: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        language.resolved(preferredLanguages: preferredLanguages)
    }

    /// Loads and resolves the active `ResolvedLanguage` directly from shared `UserDefaults`.
    ///
    /// - Parameter preferredLanguages: Ordered BCP-47 language identifiers.
    /// - Returns: Resolved `.zhHans` or `.en`.
    public static func currentResolvedLanguage(
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        loadLanguage().resolved(preferredLanguages: preferredLanguages)
    }
}

/// `@MainActor` observable runtime localization engine enabling instant, restart-free
/// Chinese (`zh-Hans`) and English (`en`) switching across `OmniBattery.app`, AppKit menu bar
/// items, and `OmniBatteryWidgetExtension`.
@MainActor
@Observable
public final class OmniL10n {
    /// Shared app-wide localization controller synchronized with App Group `UserDefaults`.
    public static let shared = OmniL10n()

    /// Active user-selected language (`system`, `zhHans`, or `en`).
    ///
    /// Mutating this property immediately persists `"appLanguage"` to both the shared App Group
    /// suite and `.standard`, reloads `WidgetKit` timelines, and triggers SwiftUI re-rendering
    /// across all observing views without restarting the app.
    public var language: AppLanguage {
        didSet {
            guard shouldPersist, !suppressDidSetPersistence, language != oldValue else { return }
            OmniL10nStore.saveLanguage(language, reloadWidgets: true)
        }
    }

    private let shouldPersist: Bool
    private var suppressDidSetPersistence = false

    /// Creates a localization controller.
    ///
    /// - Parameters:
    ///   - initial: Optional initial language override (defaults to reading `OmniL10nStore.loadLanguage()`).
    ///   - shouldPersist: Set to `false` in SwiftUI `#Preview` blocks to avoid mutating `UserDefaults`.
    public init(initial: AppLanguage? = nil, shouldPersist: Bool = true) {
        self.shouldPersist = shouldPersist
        self.language = initial ?? (shouldPersist ? OmniL10nStore.loadLanguage() : .system)
    }

    /// Concrete resolved language (`zhHans` or `en`) derived from `language` and macOS preferences.
    public var resolved: ResolvedLanguage {
        language.resolved()
    }

    /// `true` when the active resolved language is Simplified Chinese.
    public var isChinese: Bool {
        resolved == .zhHans
    }

    /// Selects the localized string matching the active resolved language while registering an
    /// Observation dependency on `language` for instant SwiftUI updates.
    ///
    /// - Parameters:
    ///   - zh: Simplified Chinese copy following macOS native terminology.
    ///   - en: English copy following Apple macOS Batteries / Control Center terminology.
    /// - Returns: Localized string for the active resolved language.
    public func text(zh: String, en: String) -> String {
        Self.text(zh: zh, en: en, language: resolved)
    }

    /// Non-isolated bilingual selector usable from pure `Sendable` helpers and `WidgetKit` providers.
    ///
    /// - Parameters:
    ///   - zh: Simplified Chinese copy.
    ///   - en: English copy.
    ///   - language: Resolved language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Localized string matching `language`.
    public nonisolated static func text(
        zh: String,
        en: String,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        switch language {
        case .zhHans:
            return zh
        case .en:
            return en
        }
    }

    /// Updates `language` explicitly with control over whether `WidgetKit` timelines reload.
    ///
    /// - Parameters:
    ///   - newLanguage: Target language preference.
    ///   - reloadWidgets: Whether to immediately call `WidgetCenter.shared.reloadAllTimelines()`.
    public func setLanguage(_ newLanguage: AppLanguage, reloadWidgets: Bool = true) {
        let changed = (newLanguage != language)
        suppressDidSetPersistence = true
        language = newLanguage
        suppressDidSetPersistence = false
        if shouldPersist && changed {
            OmniL10nStore.saveLanguage(newLanguage, reloadWidgets: reloadWidgets)
        }
    }
}
