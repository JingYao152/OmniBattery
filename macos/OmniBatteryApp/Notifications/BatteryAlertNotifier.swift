import Foundation
import UserNotifications

/// Semantic alert classification emitted by `BatteryAlertNotifier`.
public enum BatteryAlertKind: String, Codable, Equatable, Sendable {
    /// Device crossed at or below the user-configured low-battery warning threshold (default `<= 20%`).
    case lowBattery
    /// Device dropped into the critical battery band (`<= 10%`).
    case criticalBattery
    /// Previously charging device reached `100%` or `.full` while `enableChargeCompleteAlert` is enabled.
    case chargeComplete
}

/// Resolved display language for native macOS battery alert notifications.
public enum BatteryNotificationLanguage: String, Codable, Equatable, Sendable {
    /// Simplified Chinese copy (`zh-Hans`).
    case zhHans = "zh-Hans"
    /// English copy (`en`).
    case en = "en"
}

/// Immutable notification payload produced by `BatteryAlertNotifier` and delivered via
/// `NotificationPosting`.
public struct BatteryNotificationPayload: Equatable, Sendable {
    /// Unique notification request identifier.
    public let identifier: String
    /// Stable `UnifiedDeviceSnapshot.id` that triggered this alert.
    public let deviceID: String
    /// Alert severity or completion kind.
    public let kind: BatteryAlertKind
    /// Localized notification banner title.
    public let title: String
    /// Localized notification banner body.
    public let body: String

    /// Creates a `BatteryNotificationPayload`.
    public init(
        identifier: String,
        deviceID: String,
        kind: BatteryAlertKind,
        title: String,
        body: String
    ) {
        self.identifier = identifier
        self.deviceID = deviceID
        self.kind = kind
        self.title = title
        self.body = body
    }
}

/// Protocol abstracting macOS `UNUserNotificationCenter` delivery so offline unit tests can
/// capture emitted notifications deterministically without requiring a `.app` bundle.
public protocol NotificationPosting: Sendable {
    /// Delivers a single formatted battery alert notification.
    ///
    /// - Parameter payload: Localized notification content and identifier.
    func post(_ payload: BatteryNotificationPayload)
}

/// Production `NotificationPosting` implementation backed by `UNUserNotificationCenter`.
///
/// - Important: Guards against calling `UNUserNotificationCenter.current()` when running outside a
///   signed or unsigned `.app` bundle (for example when `Bundle.main.bundleIdentifier == nil` in
///   command-line test harnesses), preventing `NSInternalInconsistencyException` crashes.
public final class UserNotificationPoster: NotificationPosting, @unchecked Sendable {
    private let lock = NSLock()
    private var authorizationRequested = false

    /// Creates a production macOS notification poster.
    public init() {}

    /// Indicates whether the current process is executing inside a valid `.app` bundle safe for
    /// `UNUserNotificationCenter.current()`.
    public static var canUseSystemNotificationCenter: Bool {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            return false
        }
        return Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    /// Requests user notification permission lazily (once per process) and schedules `payload` on
    /// `UNUserNotificationCenter.current()` when running inside a valid `.app` bundle.
    ///
    /// - Parameter payload: Localized battery alert notification payload.
    public func post(_ payload: BatteryNotificationPayload) {
        guard Self.canUseSystemNotificationCenter else {
            return
        }

        let center = UNUserNotificationCenter.current()
        let shouldRequestAuth: Bool = {
            lock.lock()
            defer { lock.unlock() }
            if authorizationRequested {
                return false
            }
            authorizationRequested = true
            return true
        }()

        let enqueue: @Sendable () -> Void = {
            let content = UNMutableNotificationContent()
            content.title = payload.title
            content.body = payload.body
            content.sound = .default
            if payload.kind == .criticalBattery {
                content.interruptionLevel = .timeSensitive
            } else {
                content.interruptionLevel = .active
            }
            let request = UNNotificationRequest(
                identifier: payload.identifier,
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request) { _ in }
        }

        if shouldRequestAuth {
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                if granted {
                    enqueue()
                }
            }
        } else {
            enqueue()
        }
    }
}

/// `@MainActor` hysteresis-protected macOS notification engine evaluating unified battery snapshots
/// for low-battery warnings, critical (`<= 10%`) escalations, and optional charge-complete alerts.
///
/// Strictly exempts cold-start light-sleep placeholders (`!hasKnownReading`), offline devices
/// (`.offline`), stale readings (`isStale`), and hidden devices (`DevicePresentationPreferences`).
@MainActor
public final class BatteryAlertNotifier {
    /// Fixed critical-battery escalation threshold (`10%`).
    public static let criticalBatteryThresholdPct: Int = 10
    /// Hysteresis recovery margin (`+5%`) above `lowBatteryThresholdPct` required to re-arm alerts.
    public static let hysteresisResetMarginPct: Int = 5

    private enum PreferenceKey {
        static let enableLowBatteryAlert = "enableLowBatteryAlert"
        static let lowBatteryThresholdPct = "lowBatteryThresholdPct"
        static let enableChargeCompleteAlert = "enableChargeCompleteAlert"
        static let appLanguage = "appLanguage"
    }

    private struct DeviceAlertState {
        var notifiedLow: Bool = false
        var notifiedCritical: Bool = false
        var wasObservedCharging: Bool = false
        var notifiedChargeComplete: Bool = false
    }

    private let poster: any NotificationPosting
    private let defaults: UserDefaults
    private let languageDefaults: UserDefaults?
    private let isHiddenPredicate: @MainActor (String) -> Bool
    private let resolvedNameProvider: @MainActor (UnifiedDeviceSnapshot) -> String
    private let preferredLanguagesProvider: @Sendable () -> [String]
    private var statesByDeviceID: [String: DeviceAlertState] = [:]

    /// Initializes the battery alert notification engine.
    ///
    /// - Parameters:
    ///   - poster: Delivery sink implementing `NotificationPosting` (defaults to `UserNotificationPoster`).
    ///   - defaults: Preference store providing alert toggles and low-battery threshold (defaults to `.standard`).
    ///   - languageDefaults: Optional shared App Group `UserDefaults` overriding `"appLanguage"` lookup.
    ///     When `nil`, checks `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` first and
    ///     falls back to `defaults`.
    ///   - isHidden: Predicate reporting whether a device ID is hidden by the user.
    ///   - resolvedName: Closure returning the user-facing display name (honoring custom aliases).
    ///   - preferredLanguagesProvider: System preferred language list used when `appLanguage == "system"`.
    public init(
        poster: any NotificationPosting = UserNotificationPoster(),
        defaults: UserDefaults = .standard,
        languageDefaults: UserDefaults? = nil,
        isHidden: @escaping @MainActor (String) -> Bool = { DevicePresentationPreferences.shared.isHidden($0) },
        resolvedName: @escaping @MainActor (UnifiedDeviceSnapshot) -> String = { DevicePresentationPreferences.shared.resolvedName(for: $0) },
        preferredLanguagesProvider: @escaping @Sendable () -> [String] = { Locale.preferredLanguages }
    ) {
        self.poster = poster
        self.defaults = defaults
        self.languageDefaults = languageDefaults
        self.isHiddenPredicate = isHidden
        self.resolvedNameProvider = resolvedName
        self.preferredLanguagesProvider = preferredLanguagesProvider
    }

    /// Resolves the active notification language from App Group shared `UserDefaults` (`"appLanguage"`),
    /// falling back to `defaults` and system preferred languages (`"system"`).
    ///
    /// - Returns: `.zhHans` for Simplified Chinese or `.en` for English.
    public func resolveLanguage() -> BatteryNotificationLanguage {
        let appGroupDefaults = languageDefaults ?? UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)
        let rawSetting = appGroupDefaults?.string(forKey: PreferenceKey.appLanguage)
            ?? defaults.string(forKey: PreferenceKey.appLanguage)
            ?? "system"
        let normalized = rawSetting.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if normalized.hasPrefix("zh") {
            return .zhHans
        }
        if normalized.hasPrefix("en") {
            return .en
        }

        let systemPrimary = preferredLanguagesProvider().first?.lowercased() ?? "en"
        return systemPrimary.hasPrefix("zh") ? .zhHans : .en
    }

    /// Evaluates every device in `snapshot` against hysteresis low-battery, critical-battery, and
    /// optional charge-complete alert rules, posting qualifying notifications via `poster`.
    ///
    /// - Parameters:
    ///   - snapshot: Newly committed unified battery snapshot.
    ///   - isShowcasePreview: When `true`, skips all notification evaluation for demo preview data.
    /// - Returns: Ordered array of `BatteryNotificationPayload` notifications emitted on this pass.
    @discardableResult
    public func evaluate(
        snapshot: UnifiedSnapshot,
        isShowcasePreview: Bool = false
    ) -> [BatteryNotificationPayload] {
        guard !isShowcasePreview else {
            return []
        }

        let lowAlertEnabled = readLowBatteryAlertEnabled()
        let thresholdPct = readLowBatteryThresholdPct()
        let effectiveCriticalThresholdPct = min(thresholdPct, Self.criticalBatteryThresholdPct)
        let resetThresholdPct = min(100, thresholdPct + Self.hysteresisResetMarginPct)
        let chargeCompleteEnabled = readChargeCompleteAlertEnabled()
        let language = resolveLanguage()

        var emitted: [BatteryNotificationPayload] = []

        for device in snapshot.devices {
            // Strict exemptions: never alert on unknown cold-start sleep placeholders,
            // offline devices, stale cached snapshots, or hidden devices.
            guard device.hasKnownReading,
                  device.presence != .offline,
                  !device.isStale,
                  !isHiddenPredicate(device.id)
            else {
                continue
            }

            var state = statesByDeviceID[device.id] ?? DeviceAlertState()
            let pct = Int(device.capacityPct)
            let isCharging = device.chargingState == .charging
            let isFull = device.chargingState == .full
            let isChargingOrFull = isCharging || isFull
            let displayName = resolvedNameProvider(device)

            // 1. Low-battery & critical-battery hysteresis state machine.
            if isChargingOrFull || pct >= resetThresholdPct {
                state.notifiedLow = false
                state.notifiedCritical = false
            } else if lowAlertEnabled {
                if pct <= effectiveCriticalThresholdPct {
                    if !state.notifiedCritical {
                        let payload = Self.makePayload(
                            deviceID: device.id,
                            displayName: displayName,
                            percentage: pct,
                            kind: .criticalBattery,
                            language: language
                        )
                        poster.post(payload)
                        emitted.append(payload)
                        state.notifiedCritical = true
                        state.notifiedLow = true
                    }
                } else if pct <= thresholdPct {
                    if !state.notifiedLow {
                        let payload = Self.makePayload(
                            deviceID: device.id,
                            displayName: displayName,
                            percentage: pct,
                            kind: .lowBattery,
                            language: language
                        )
                        poster.post(payload)
                        emitted.append(payload)
                        state.notifiedLow = true
                    }
                }
            }

            // 2. Optional charge-complete notification (only after observing active charging).
            if isFull || (isCharging && pct >= 100) {
                if state.wasObservedCharging && !state.notifiedChargeComplete {
                    if chargeCompleteEnabled {
                        let payload = Self.makePayload(
                            deviceID: device.id,
                            displayName: displayName,
                            percentage: 100,
                            kind: .chargeComplete,
                            language: language
                        )
                        poster.post(payload)
                        emitted.append(payload)
                    }
                    state.notifiedChargeComplete = true
                }
            } else if isCharging {
                state.wasObservedCharging = true
                state.notifiedChargeComplete = false
            } else {
                state.wasObservedCharging = false
                state.notifiedChargeComplete = false
            }

            statesByDeviceID[device.id] = state
        }

        return emitted
    }

    /// Resets stored hysteresis state for a single device or all tracked devices.
    ///
    /// - Parameter deviceID: Optional device identifier to clear (`nil` resets every device).
    public func resetState(for deviceID: String? = nil) {
        if let deviceID {
            statesByDeviceID.removeValue(forKey: deviceID)
        } else {
            statesByDeviceID.removeAll()
        }
    }

    private func readLowBatteryAlertEnabled() -> Bool {
        if let value = defaults.object(forKey: PreferenceKey.enableLowBatteryAlert) as? Bool {
            return value
        }
        return true
    }

    private func readLowBatteryThresholdPct() -> Int {
        let stored = defaults.integer(forKey: PreferenceKey.lowBatteryThresholdPct)
        return (5...50).contains(stored) ? stored : 20
    }

    private func readChargeCompleteAlertEnabled() -> Bool {
        if let value = defaults.object(forKey: PreferenceKey.enableChargeCompleteAlert) as? Bool {
            return value
        }
        return false
    }

    private static func makePayload(
        deviceID: String,
        displayName: String,
        percentage: Int,
        kind: BatteryAlertKind,
        language: BatteryNotificationLanguage
    ) -> BatteryNotificationPayload {
        let identifier = "omnibattery.\(kind.rawValue).\(deviceID)"
        switch (kind, language) {
        case (.lowBattery, .zhHans):
            return BatteryNotificationPayload(
                identifier: identifier,
                deviceID: deviceID,
                kind: kind,
                title: "\(displayName) 电量偏低",
                body: "当前剩余 \(percentage)%，请及时充电。"
            )
        case (.lowBattery, .en):
            return BatteryNotificationPayload(
                identifier: identifier,
                deviceID: deviceID,
                kind: kind,
                title: "\(displayName) Battery Low",
                body: "\(percentage)% remaining. Connect a charger soon."
            )
        case (.criticalBattery, .zhHans):
            return BatteryNotificationPayload(
                identifier: identifier,
                deviceID: deviceID,
                kind: kind,
                title: "\(displayName) 电量严重不足",
                body: "当前仅剩 \(percentage)%，请立即充电以免断电。"
            )
        case (.criticalBattery, .en):
            return BatteryNotificationPayload(
                identifier: identifier,
                deviceID: deviceID,
                kind: kind,
                title: "\(displayName) Battery Critically Low",
                body: "Only \(percentage)% remaining. Charge immediately."
            )
        case (.chargeComplete, .zhHans):
            return BatteryNotificationPayload(
                identifier: identifier,
                deviceID: deviceID,
                kind: kind,
                title: "\(displayName) 已充满电",
                body: "电池已充至 100%，可拔除充电器。"
            )
        case (.chargeComplete, .en):
            return BatteryNotificationPayload(
                identifier: identifier,
                deviceID: deviceID,
                kind: kind,
                title: "\(displayName) Fully Charged",
                body: "Battery reached 100%."
            )
        }
    }
}
