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
/// `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)`, the shared container JSON mirror
/// (`ui-language.v1.json`, readable by ad-hoc unsigned sandboxed widgets without `cfprefsd` App Group
/// authorization), and `UserDefaults.standard`.
///
/// Safe to call from both `@MainActor` SwiftUI views and non-isolated `WidgetKit` timeline providers.
public enum OmniL10nStore: Sendable {
    /// Shared `UserDefaults` preference key (`"appLanguage"`).
    public static let defaultsKey = AppLanguage.defaultsKey

    /// Versioned JSON mirror filename stored inside `AppGroupStore.containerURL()`.
    public static let languageFileName = "ui-language.v1.json"

    private struct LanguageMirrorPayload: Codable, Sendable {
        let schemaVersion: Int
        let appLanguage: String
    }

    /// Resolves the shared JSON language mirror URL inside `AppGroupStore.containerURL()`.
    ///
    /// - Returns: File URL pointing to `<container>/ui-language.v1.json`.
    public static func languageFileURL() -> URL {
        AppGroupStore.containerURL().appendingPathComponent(languageFileName, isDirectory: false)
    }

    /// Reads the persisted `AppLanguage` using a deterministic fallback chain:
    /// 1. `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)`
    /// 2. `AppGroupStore.containerURL()/ui-language.v1.json` (sandboxed unsigned widget fallback)
    /// 3. `UserDefaults.standard`
    /// 4. `.system`
    ///
    /// - Returns: Stored `AppLanguage`, or `.system` when unset or unrecognized.
    public static func loadLanguage() -> AppLanguage {
        if let raw = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)?.string(forKey: defaultsKey),
           let parsed = AppLanguage(rawValue: raw) {
            return parsed
        }
        if let mirrored = loadLanguageFromMirrorFile() {
            return mirrored
        }
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let parsed = AppLanguage(rawValue: raw) {
            return parsed
        }
        return .system
    }

    /// Reads and decodes `AppLanguage` directly from the shared JSON mirror file (`ui-language.v1.json`).
    ///
    /// - Parameter fileURL: Target JSON mirror file URL (defaults to `languageFileURL()`).
    /// - Returns: Decoded `AppLanguage` when valid schema v1 JSON is present, otherwise `nil`.
    public static func loadLanguageFromMirrorFile(at fileURL: URL = languageFileURL()) -> AppLanguage? {
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? JSONDecoder().decode(LanguageMirrorPayload.self, from: data),
              payload.schemaVersion == 1,
              let parsed = AppLanguage(rawValue: payload.appLanguage)
        else {
            return nil
        }
        return parsed
    }

    /// Persists `language` to App Group `UserDefaults`, `UserDefaults.standard`, and atomically
    /// mirrors `{"schemaVersion": 1, "appLanguage": "<rawValue>"}` to `ui-language.v1.json` inside
    /// `AppGroupStore.containerURL()`, optionally triggering an immediate
    /// `WidgetCenter.shared.reloadAllTimelines()`.
    ///
    /// Disk write errors are silently ignored so unit tests and Xcode Canvas previews never fail.
    ///
    /// - Parameters:
    ///   - language: New interface language selection.
    ///   - reloadWidgets: When `true` (and not inside Xcode Canvas previews), immediately reloads
    ///     all `OmniBatteryWidget` timelines so desktop widgets reflect the new language.
    public static func saveLanguage(_ language: AppLanguage, reloadWidgets: Bool = true) {
        if let groupDefaults = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier) {
            groupDefaults.set(language.rawValue, forKey: defaultsKey)
        }
        UserDefaults.standard.set(language.rawValue, forKey: defaultsKey)

        mirrorLanguageToFile(language)

        if reloadWidgets,
           ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Atomically mirrors `language` to `AppGroupStore.containerURL()/ui-language.v1.json` without
    /// mutating `UserDefaults` or reloading `WidgetKit` timelines.
    ///
    /// - Parameter language: Language preference to mirror for sandboxed unsigned widgets.
    public static func mirrorLanguageToFile(_ language: AppLanguage) {
        let payload = LanguageMirrorPayload(schemaVersion: 1, appLanguage: language.rawValue)
        if let data = try? JSONEncoder().encode(payload) {
            let dir = AppGroupStore.containerURL()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: languageFileURL(), options: .atomic)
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

    /// Loads and resolves the active `ResolvedLanguage` via the shared `UserDefaults` and
    /// `ui-language.v1.json` fallback chain.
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
        let loaded = initial ?? (shouldPersist ? OmniL10nStore.loadLanguage() : .system)
        self.language = loaded
        if shouldPersist,
           ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
           !FileManager.default.fileExists(atPath: OmniL10nStore.languageFileURL().path)
        {
            OmniL10nStore.mirrorLanguageToFile(loaded)
        }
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
