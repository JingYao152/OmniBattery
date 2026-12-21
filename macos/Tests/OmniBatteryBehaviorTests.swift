import Foundation

/// Thread-safe mutable box for injecting simulated preferred system languages into `@Sendable` closures.
private final class MockLanguageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var languages: [String]

    init(_ initial: [String]) {
        self.languages = initial
    }

    func get() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return languages
    }

    func set(_ next: [String]) {
        lock.lock()
        languages = next
        lock.unlock()
    }
}

/// Thread-safe in-memory `NotificationPosting` spy capturing emitted battery alert notifications
/// during offline Swift 6 behavioral unit tests.
private final class MockNotificationPoster: NotificationPosting, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [BatteryNotificationPayload] = []

    var payloads: [BatteryNotificationPayload] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func post(_ payload: BatteryNotificationPayload) {
        lock.lock()
        storage.append(payload)
        lock.unlock()
    }

    func clear() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

/// Standalone Swift 6 strict-concurrency behavioral unit tests covering:
/// 1. `AppGroupStore.shouldReloadWidget` immediate wake reload when `hasKnownReading` toggles.
/// 2. `BatteryDashboardStore.collectRefreshPassInOrder` cold-start first-frame absorption order.
/// 3. `BatteryAlertNotifier` low/critical hysteresis debounce, charging reset, and charge-complete alerts.
/// 4. `BatteryAlertNotifier` strict exemptions (`!hasKnownReading`, `.offline`, `isStale`, hidden,
///    showcase preview) and CLI bundle-less `UserNotificationPoster` safety.
/// 5. `BatteryAlertNotifier` bilingual (`zh-Hans` / `en` / `system`) copy switching.
/// 6. `BatteryDashboardStore.updatePollInterval(seconds:)` dynamic synchronization to `RustCoreBridge`.
/// 7. Custom `Generic` HID rule FFI bind / atomic reload / zero-TCC rejection / remove roundtrip.
/// 8. Unified `MenuBarLayoutPlanner` 4-mode resolution, offline pinned auto-hide, backward-compatible
///    `DevicePresentationSnapshot` decoding, `PopoverDensityPlanner` adaptive density, and Mac diagnostics export.
@MainActor
private enum OmniBatteryBehaviorTests {
    private static func makeDevice(
        id: String = "hid:3554:f503",
        displayName: String = "Compx VGN Mouse 2.4G Receiver",
        capacityPct: UInt8 = 0,
        chargingState: ChargingState = .unknown,
        presence: PresenceState = .asleep,
        lastUpdatedUnix: UInt64 = 1_797_840_000,
        isStale: Bool = false,
        hasKnownReading: Bool = false
    ) -> UnifiedDeviceSnapshot {
        UnifiedDeviceSnapshot(
            id: id,
            displayName: displayName,
            category: .mouse,
            transport: .usb24g,
            sourceDriver: "hub_core::kysona",
            capacityPct: capacityPct,
            voltageMv: nil,
            parts: nil,
            chargingState: chargingState,
            chargingConfirmedAtUnix: nil,
            presence: presence,
            lastUpdatedUnix: lastUpdatedUnix,
            isStale: isStale,
            hasKnownReading: hasKnownReading
        )
    }

    private static func makeSnapshot(_ devices: [UnifiedDeviceSnapshot], ts: UInt64 = 1_797_840_000) -> UnifiedSnapshot {
        UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: ts,
            hostName: "TestMac",
            devices: devices
        )
    }

    private static func makeIsolatedDefaults(_ suffix: String) -> (UserDefaults, String) {
        let suiteName = "com.jingyao.omnibattery.tests.\(suffix).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            fputs("[FAIL] \(message)\n", stderr)
            exit(1)
        }
    }

    /// 1. Verifies that toggling `hasKnownReading` from `false` to `true` immediately wakes `chronod`
    /// even when `capacityPct` delta is `< 2%`, `presence`/`chargingState` are unchanged, and the
    /// 15-minute quiet interval has not elapsed.
    private static func testShouldReloadWidgetOnHasKnownReadingWake() {
        let baseUnix: UInt64 = 1_797_840_000
        let prev = makeSnapshot(
            [
                makeDevice(
                    capacityPct: 0,
                    chargingState: .unknown,
                    presence: .asleep,
                    lastUpdatedUnix: baseUnix,
                    hasKnownReading: false
                )
            ],
            ts: baseUnix
        )

        let woke = makeSnapshot(
            [
                makeDevice(
                    capacityPct: 1,
                    chargingState: .unknown,
                    presence: .asleep,
                    lastUpdatedUnix: baseUnix + 10,
                    hasKnownReading: true
                )
            ],
            ts: baseUnix + 10
        )
        expect(
            AppGroupStore.shouldReloadWidget(previous: prev, next: woke),
            "shouldReloadWidget must return true when hasKnownReading transitions false -> true"
        )

        let minorDelta = makeSnapshot(
            [
                makeDevice(
                    capacityPct: 2,
                    chargingState: .unknown,
                    presence: .asleep,
                    lastUpdatedUnix: baseUnix + 20,
                    hasKnownReading: true
                )
            ],
            ts: baseUnix + 20
        )
        expect(
            !AppGroupStore.shouldReloadWidget(previous: woke, next: minorDelta),
            "shouldReloadWidget must remain throttled for <2% delta when hasKnownReading is unchanged"
        )
        print("[PASS] testShouldReloadWidgetOnHasKnownReadingWake")
    }

    /// 2. Verifies that `collectRefreshPassInOrder` triggers Rust refresh first, awaits asynchronous
    /// collectors next, and reads the Rust snapshot *last* so first-frame HID results arriving
    /// during the async wait are absorbed in the very first refresh pass.
    private static func testColdStartFirstFrameAbsorptionOrder() async {
        var events: [String] = []
        var rustFrameReady = false
        let firstFrameDevice = makeDevice(
            capacityPct: 84,
            chargingState: .discharging,
            presence: .online,
            hasKnownReading: true
        )

        let result = await BatteryDashboardStore.collectRefreshPassInOrder(
            triggerRustRefresh: {
                events.append("triggerRust")
            },
            collectAsyncCollectors: {
                events.append("asyncStart")
                try? await Task.sleep(for: .milliseconds(15))
                rustFrameReady = true
                events.append("asyncEnd")
                return ([], [], [], [], nil)
            },
            readRustSnapshot: {
                events.append("readRust")
                return rustFrameReady ? [firstFrameDevice] : []
            },
            applyMacDiagnostics: { _ in
                events.append("applyDiag")
            }
        )

        expect(
            events == ["triggerRust", "asyncStart", "asyncEnd", "applyDiag", "readRust"],
            "Unexpected refresh execution order: \(events)"
        )
        expect(
            result.rustDevices.count == 1 && result.rustDevices.first?.id == firstFrameDevice.id,
            "First refresh pass must absorb hid-poller first frame produced during async collector wait"
        )
        print("[PASS] testColdStartFirstFrameAbsorptionOrder")
    }

    /// 3. Verifies low-battery hysteresis debounce (`20% <-> 19%` no spam, `<= 10%` critical alert
    /// fires once, re-arms only at `.charging` or `>= min(100, threshold + 5)`), plus optional
    /// charge-complete notification behavior.
    private static func testNotificationHysteresisLowCriticalAndChargeComplete() {
        let (defaults, suiteName) = makeIsolatedDefaults("hysteresis")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "enableLowBatteryAlert")
        defaults.set(20, forKey: "lowBatteryThresholdPct")
        defaults.set(false, forKey: "enableChargeCompleteAlert")
        defaults.set("zh-Hans", forKey: "appLanguage")

        let poster = MockNotificationPoster()
        let notifier = BatteryAlertNotifier(
            poster: poster,
            defaults: defaults,
            languageDefaults: defaults,
            isHidden: { _ in false },
            resolvedName: { $0.displayName }
        )

        func eval(_ pct: UInt8, _ charging: ChargingState = .discharging) {
            let dev = makeDevice(
                id: "hid:3554:f503",
                displayName: "VGN Mouse",
                capacityPct: pct,
                chargingState: charging,
                presence: .online,
                hasKnownReading: true
            )
            notifier.evaluate(snapshot: makeSnapshot([dev]))
        }

        // 20% -> low alert #1; oscillation 21/19/24/19 must NOT refire.
        eval(20)
        eval(21)
        eval(19)
        eval(24)
        eval(19)
        expect(poster.payloads.count == 1 && poster.payloads[0].kind == .lowBattery,
               "Expected exactly 1 lowBattery alert during 20/21/19/24/19 hysteresis band, got \(poster.payloads.count)")

        // Drop to 10% -> critical alert #2; oscillation 11/9/15/8 must NOT refire.
        eval(10)
        eval(11)
        eval(9)
        eval(15)
        eval(8)
        expect(poster.payloads.count == 2 && poster.payloads[1].kind == .criticalBattery,
               "Expected 1 additional criticalBattery alert at <=10%, got \(poster.payloads.count)")

        // Recover to 25% (threshold + 5) -> resets state machine; drop to 19% fires low alert #3.
        eval(25)
        eval(19)
        expect(poster.payloads.count == 3 && poster.payloads[2].kind == .lowBattery,
               "Expected hysteresis reset at 25% followed by lowBattery alert at 19%, got \(poster.payloads.count)")

        // Plugging in (.charging) also resets state machine; unplugging at 18% fires low alert #4.
        eval(18, .charging)
        eval(18, .discharging)
        expect(poster.payloads.count == 4 && poster.payloads[3].kind == .lowBattery,
               "Expected charging transition to reset hysteresis state, got \(poster.payloads.count)")

        // Charge-complete alert: disabled by default -> no alert when reaching 100%.
        eval(95, .charging)
        eval(100, .full)
        expect(poster.payloads.count == 4, "Charge-complete alert must remain off by default")

        // Enable charge-complete alert: cold full does not spam; charging 96% -> 100% fires once.
        defaults.set(true, forKey: "enableChargeCompleteAlert")
        eval(100, .full)
        expect(poster.payloads.count == 4, "Already-full device must not re-fire chargeComplete")

        eval(96, .discharging)
        eval(96, .charging)
        eval(100, .full)
        eval(100, .full)
        expect(poster.payloads.count == 5 && poster.payloads[4].kind == .chargeComplete,
               "Expected exactly 1 chargeComplete alert on charging -> full transition, got \(poster.payloads.count)")

        print("[PASS] testNotificationHysteresisLowCriticalAndChargeComplete")
    }

    /// 4. Verifies strict exemptions for cold-start asleep placeholders, offline, stale, hidden,
    /// and showcase preview snapshots, and verifies `UserNotificationPoster` does not crash when
    /// running outside a `.app` bundle.
    private static func testNotificationExemptionsAndBundlelessSafety() {
        let (defaults, suiteName) = makeIsolatedDefaults("exemptions")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "enableLowBatteryAlert")
        defaults.set(20, forKey: "lowBatteryThresholdPct")

        let poster = MockNotificationPoster()
        let notifier = BatteryAlertNotifier(
            poster: poster,
            defaults: defaults,
            languageDefaults: defaults,
            isHidden: { $0 == "hid:hidden:0001" },
            resolvedName: { $0.displayName }
        )

        let exemptDevices: [UnifiedDeviceSnapshot] = [
            // Cold-start light-sleep placeholder (0%, hasKnownReading = false).
            makeDevice(id: "hid:asleep:0001", capacityPct: 0, chargingState: .unknown, presence: .asleep, hasKnownReading: false),
            // Offline device at 8%.
            makeDevice(id: "hid:offline:0001", capacityPct: 8, chargingState: .discharging, presence: .offline, hasKnownReading: true),
            // Stale device at 12%.
            makeDevice(id: "hid:stale:0001", capacityPct: 12, chargingState: .discharging, presence: .online, isStale: true, hasKnownReading: true),
            // Hidden device at 10%.
            makeDevice(id: "hid:hidden:0001", capacityPct: 10, chargingState: .discharging, presence: .online, hasKnownReading: true),
        ]
        notifier.evaluate(snapshot: makeSnapshot(exemptDevices))
        expect(poster.payloads.isEmpty, "Exempt devices must never trigger notifications, got \(poster.payloads)")

        // Showcase preview mode must also emit zero notifications even for a 9% online device.
        let showcaseLow = makeDevice(id: "bt:dualsense", capacityPct: 9, chargingState: .discharging, presence: .online, hasKnownReading: true)
        notifier.evaluate(snapshot: makeSnapshot([showcaseLow]), isShowcasePreview: true)
        expect(poster.payloads.isEmpty, "Showcase preview mode must not emit system notifications")

        // Production poster must detect CLI environment (no .app bundle) and safely no-op.
        expect(!UserNotificationPoster.canUseSystemNotificationCenter,
               "CLI test binary must not claim a valid .app bundle for UNUserNotificationCenter")
        UserNotificationPoster().post(
            BatteryNotificationPayload(
                identifier: "cli.safety.test",
                deviceID: "hid:test",
                kind: .lowBattery,
                title: "Safety Check",
                body: "Must not crash without .app bundle"
            )
        )
        print("[PASS] testNotificationExemptionsAndBundlelessSafety")
    }

    /// 5. Verifies bilingual Chinese/English notification copy selection via shared `appLanguage`
    /// (`"en"`, `"zh-Hans"`, and `"system"` fallback).
    private static func testNotificationBilingualCopySwitching() {
        let (defaults, suiteName) = makeIsolatedDefaults("bilingual")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "enableLowBatteryAlert")
        defaults.set(true, forKey: "enableChargeCompleteAlert")
        defaults.set(20, forKey: "lowBatteryThresholdPct")

        let poster = MockNotificationPoster()
        let simulatedSystemLanguages = MockLanguageBox(["en-US"])
        let notifier = BatteryAlertNotifier(
            poster: poster,
            defaults: defaults,
            languageDefaults: defaults,
            isHidden: { _ in false },
            resolvedName: { $0.displayName },
            preferredLanguagesProvider: { simulatedSystemLanguages.get() }
        )

        // Explicit English.
        defaults.set("en", forKey: "appLanguage")
        notifier.evaluate(snapshot: makeSnapshot([
            makeDevice(id: "dev:1", displayName: "AirPods Pro", capacityPct: 15, chargingState: .discharging, presence: .online, hasKnownReading: true)
        ]))
        expect(poster.payloads.count == 1, "Expected 1 English lowBattery notification")
        expect(poster.payloads[0].title == "AirPods Pro Battery Low" && poster.payloads[0].body.contains("15% remaining"),
               "Unexpected English lowBattery copy: \(poster.payloads[0])")

        // Explicit Simplified Chinese.
        defaults.set("zh-Hans", forKey: "appLanguage")
        notifier.evaluate(snapshot: makeSnapshot([
            makeDevice(id: "dev:1", displayName: "AirPods Pro", capacityPct: 8, chargingState: .discharging, presence: .online, hasKnownReading: true)
        ]))
        expect(poster.payloads.count == 2, "Expected 1 Chinese criticalBattery notification")
        expect(poster.payloads[1].title == "AirPods Pro 电量严重不足" && poster.payloads[1].body.contains("8%"),
               "Unexpected Chinese criticalBattery copy: \(poster.payloads[1])")

        // System fallback: zh-Hans-CN -> Chinese; en-US -> English.
        defaults.set("system", forKey: "appLanguage")
        simulatedSystemLanguages.set(["zh-Hans-CN"])
        expect(notifier.resolveLanguage() == .zhHans, "system + zh-Hans-CN must resolve to .zhHans")
        simulatedSystemLanguages.set(["en-US"])
        expect(notifier.resolveLanguage() == .en, "system + en-US must resolve to .en")

        notifier.evaluate(snapshot: makeSnapshot([
            makeDevice(id: "dev:1", displayName: "AirPods Pro", capacityPct: 95, chargingState: .charging, presence: .online, hasKnownReading: true)
        ]))
        notifier.evaluate(snapshot: makeSnapshot([
            makeDevice(id: "dev:1", displayName: "AirPods Pro", capacityPct: 100, chargingState: .full, presence: .online, hasKnownReading: true)
        ]))
        expect(poster.payloads.count == 3 && poster.payloads[2].title == "AirPods Pro Fully Charged",
               "Unexpected English chargeComplete copy: \(poster.payloads.last.map(String.init(describing:)) ?? "nil")")

        print("[PASS] testNotificationBilingualCopySwitching")
    }

    /// 6. Verifies `BatteryDashboardStore.updatePollInterval(seconds:)` clamps and synchronizes
    /// the polling interval to `RustCoreBridge`.
    private static func testDynamicPollIntervalSyncToRust() {
        let (defaults, suiteName) = makeIsolatedDefaults("poll-sync")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bridge = RustCoreBridge(
            hostName: "TestMac",
            cachePath: nil,
            customProfilesPath: nil,
            startWorkers: false
        )
        let store = BatteryDashboardStore(
            defaults: defaults,
            rustBridge: bridge,
            alertNotifier: BatteryAlertNotifier(poster: MockNotificationPoster(), defaults: defaults, languageDefaults: defaults),
            startBackgroundTasks: false
        )
        expect(store.pollIntervalSeconds == 60 && store.rustAppliedPollIntervalSeconds == 60,
               "Initial poll interval must default to 60s across Swift and Rust")

        store.updatePollInterval(seconds: 30)
        expect(store.pollIntervalSeconds == 30 && store.rustAppliedPollIntervalSeconds == 30,
               "updatePollInterval(30) must synchronize to Rust (got \(String(describing: store.rustAppliedPollIntervalSeconds)))")

        store.updatePollInterval(seconds: 120)
        expect(store.pollIntervalSeconds == 120 && store.rustAppliedPollIntervalSeconds == 120,
               "updatePollInterval(120) must synchronize to Rust")

        // Sub-minimum value clamps to 15s on both Swift and Rust.
        store.updatePollInterval(seconds: 3)
        expect(store.pollIntervalSeconds == 15 && store.rustAppliedPollIntervalSeconds == 15,
               "updatePollInterval(3) must clamp to 15s across Swift and Rust")

        print("[PASS] testDynamicPollIntervalSyncToRust")
    }

    /// 7. Verifies full FFI roundtrip for custom `Generic` HID rules: zero-TCC rejection of `< 0xFF00`,
    /// atomic persistence to `custom-profiles.v1.json`, reload across fresh engine instances, and removal.
    private static func testCustomHIDRuleFFIBindReloadAndRemoveRoundtrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-swift-ffi-rules-\(UUID().uuidString)", isDirectory: true)
        let profilesPath = tempDir.appendingPathComponent("custom-profiles.v1.json").path
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (defaults, suiteName) = makeIsolatedDefaults("ffi-rules")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Session 1: verify < 0xFF00 is rejected and valid 0xFF01 rule persists atomically.
        do {
            let bridge = RustCoreBridge(
                hostName: "TestMac",
                cachePath: nil,
                customProfilesPath: profilesPath,
                startWorkers: false
            )
            let store = BatteryDashboardStore(
                defaults: defaults,
                rustBridge: bridge,
                alertNotifier: BatteryAlertNotifier(poster: MockNotificationPoster(), defaults: defaults, languageDefaults: defaults),
                startBackgroundTasks: false
            )

            let badProfile = CustomHIDProfile(
                usagePage: 0x0001,
                usage: 0x0006,
                reportKind: "input",
                reportId: 0x04,
                readLength: 4,
                trigger: nil,
                byteOffset: 2
            )
            let badResp = store.bindCustomHIDRule(
                vendorID: 0x1A2C,
                productID: 0x7FFF,
                deviceLabel: "Blocked Desktop Keyboard",
                profile: badProfile
            )
            expect(badResp?.status == .error && store.customHIDRules.isEmpty,
                   "Non-vendor UsagePage (< 0xFF00) must be rejected by Rust FFI")

            let candidate = UnknownScanByteCandidate(
                vendorId: 0x1A2C,
                productId: 0x7FFF,
                vendorHex: "0x1A2C",
                productHex: "0x7FFF",
                productName: "2.4G Wireless Keyboard",
                usagePage: 0xFF01,
                usage: 0x0001,
                reportKind: "input",
                reportId: 0x04,
                readLength: 4,
                byteOffset: 2,
                rawValue: 0x4B,
                percent: 75,
                sampleHex: "04 01 4b 00",
                changedFromBaseline: true
            )
            let bindResp = store.bindCustomHIDCandidate(candidate)
            expect(bindResp != nil && bindResp?.status != .error, "Valid vendor-page rule bind must succeed")
            expect(store.customHIDRules.count == 1 && store.customHIDRules[0].id == "hid:1a2c:7fff",
                   "Bound rule must appear in store.customHIDRules")
            expect(FileManager.default.fileExists(atPath: profilesPath),
                   "custom-profiles.v1.json must exist on disk after bind")

            let files = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
            expect(!files.contains(where: { $0.hasSuffix(".tmp") }),
                   "Atomic persistence must leave zero stray .tmp files: \(files)")
        }

        // Session 2: fresh RustCoreBridge + store reloads rule from disk, then removes it.
        do {
            let bridge2 = RustCoreBridge(
                hostName: "TestMac",
                cachePath: nil,
                customProfilesPath: profilesPath,
                startWorkers: false
            )
            let store2 = BatteryDashboardStore(
                defaults: defaults,
                rustBridge: bridge2,
                alertNotifier: BatteryAlertNotifier(poster: MockNotificationPoster(), defaults: defaults, languageDefaults: defaults),
                startBackgroundTasks: false
            )
            let reloaded = store2.reloadCustomHIDRules()
            expect(reloaded.count == 1 && reloaded[0].profile.byteOffset == 2 && reloaded[0].profile.usagePage == 0xFF01,
                   "Fresh RustCoreBridge must reload persisted custom-profiles.v1.json rule")

            let removeResp = store2.removeCustomHIDRule(ruleID: "hid:1a2c:7fff")
            expect(removeResp != nil && removeResp?.status != .error && store2.customHIDRules.isEmpty,
                   "removeCustomHIDRule must clear rule from memory and disk")
        }

        // Session 3: confirm removal persisted across restarts.
        let bridge3 = RustCoreBridge(
            hostName: "TestMac",
            cachePath: nil,
            customProfilesPath: profilesPath,
            startWorkers: false
        )
        expect(bridge3.listCustomHIDRules().isEmpty,
               "Removed custom rule must remain absent on subsequent engine restart")

        print("[PASS] testCustomHIDRuleFFIBindReloadAndRemoveRoundtrip")
    }

    /// 8. Verifies `MenuBarLayoutPlanner` across all 4 `MenuBarDisplayStyle` modes, offline pinned
    /// auto-hiding, cold-start `"—"` dimming, legacy JSON backward-compatible decoding,
    /// `PopoverDensityPlanner` 1–3 device anti-duplication rules, and Mac diagnostics export.
    private static func testMenuBarLayoutAndAdaptivePopoverDensity() throws {
        let mouseAsleepCold = makeDevice(
            id: "hid:mouse",
            displayName: "VGN Mouse",
            capacityPct: 0,
            chargingState: .unknown,
            presence: .asleep,
            hasKnownReading: false
        )
        let kbdOnline = UnifiedDeviceSnapshot(
            id: "hid:kbd",
            displayName: "2.4G Keyboard",
            category: .keyboard,
            transport: .usb24g,
            sourceDriver: "hub_core::inspector",
            capacityPct: 68,
            voltageMv: 3920,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: 1_797_840_010,
            isStale: false,
            hasKnownReading: true
        )
        let watchLow = UnifiedDeviceSnapshot(
            id: "idevice:watch",
            displayName: "Apple Watch",
            category: .watch,
            transport: .wifiCompanion,
            sourceDriver: "idevice::companion_proxy",
            capacityPct: 16,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: 1_797_840_012,
            isStale: false,
            hasKnownReading: true
        )
        let headsetOffline = UnifiedDeviceSnapshot(
            id: "hid:headset",
            displayName: "Cloud III Headset",
            category: .headset,
            transport: .usb24g,
            sourceDriver: "hub_core::hyperx",
            capacityPct: 54,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .offline,
            lastUpdatedUnix: 1_797_830_000,
            isStale: true,
            hasKnownReading: true
        )

        let devices = [mouseAsleepCold, kbdOnline, watchLow, headsetOffline]

        // 8a. Backward-compatible decoding from legacy v0.1.1 JSON without menuBarStyle keys.
        let legacyJSON = Data(#"{"pinnedDeviceIDs":["hid:mouse"],"customAliases":{"hid:mouse":"主力鼠标"}}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(DevicePresentationSnapshot.self, from: legacyJSON)
        expect(
            decodedLegacy.menuBarStyle == .smartCompact && decodedLegacy.hideOfflinePinnedInMenuBar == true,
            "Legacy DevicePresentationSnapshot JSON must default to .smartCompact and hideOfflinePinnedInMenuBar=true"
        )

        // 8b. smartCompact with pinned cold-start asleep mouse renders "—" dimmed inline.
        let smartPinned = MenuBarLayoutPlanner.resolve(devices: devices, preferences: decodedLegacy)
        expect(
            smartPinned.items.count == 1
                && smartPinned.items[0].readoutText == "—"
                && smartPinned.items[0].isDimmed
                && !smartPinned.items[0].isLowAlert
                && smartPinned.items[0].displayName == "主力鼠标",
            "Pinned cold-start asleep device must render dimmed '—' with custom alias"
        )

        // 8c. smartCompact with NO pinned devices surfaces lowest online low-battery alert (16% Watch).
        let smartUnpinnedAlert = MenuBarLayoutPlanner.resolve(
            devices: devices,
            preferences: DevicePresentationSnapshot(menuBarStyle: .smartCompact)
        )
        expect(
            smartUnpinnedAlert.items.count == 1
                && smartUnpinnedAlert.items[0].id == "idevice:watch"
                && smartUnpinnedAlert.items[0].readoutText == "16%"
                && smartUnpinnedAlert.items[0].isLowAlert,
            "Unpinned smartCompact must surface lowest active low-battery device"
        )

        // 8d. smartCompact with NO pinned devices and NO low battery renders pure icon fallback (0 items).
        let smartHealthy = MenuBarLayoutPlanner.resolve(
            devices: [mouseAsleepCold, kbdOnline],
            preferences: DevicePresentationSnapshot(menuBarStyle: .smartCompact)
        )
        expect(
            smartHealthy.items.isEmpty && smartHealthy.fallbackSystemIcon == "battery.100percent",
            "Healthy unpinned smartCompact must collapse to clean battery.100percent icon"
        )

        // 8e. hideOfflinePinnedInMenuBar hides offline pinned headset, while false keeps it dimmed.
        let offlineHiddenLayout = MenuBarLayoutPlanner.resolve(
            devices: devices,
            preferences: DevicePresentationSnapshot(
                pinnedDeviceIDs: ["hid:headset"],
                menuBarStyle: .pinnedInline,
                hideOfflinePinnedInMenuBar: true
            )
        )
        expect(offlineHiddenLayout.items.isEmpty, "Offline pinned device must auto-hide when hideOfflinePinnedInMenuBar=true")

        let offlineShownLayout = MenuBarLayoutPlanner.resolve(
            devices: devices,
            preferences: DevicePresentationSnapshot(
                pinnedDeviceIDs: ["hid:headset"],
                menuBarStyle: .pinnedInline,
                hideOfflinePinnedInMenuBar: false
            )
        )
        expect(
            offlineShownLayout.items.count == 1 && offlineShownLayout.items[0].isDimmed,
            "Offline pinned device must render dimmed when hideOfflinePinnedInMenuBar=false"
        )

        // 8f. iconOnly and lowestDevice modes.
        let iconOnlyLayout = MenuBarLayoutPlanner.resolve(
            devices: devices,
            preferences: DevicePresentationSnapshot(
                pinnedDeviceIDs: ["hid:kbd"],
                menuBarStyle: .iconOnly
            )
        )
        expect(
            iconOnlyLayout.items.isEmpty && iconOnlyLayout.fallbackSystemIcon == "battery.25percent",
            "iconOnly must emit 0 inline items while preserving low-battery fallback icon"
        )

        let lowestLayout = MenuBarLayoutPlanner.resolve(
            devices: [mouseAsleepCold, kbdOnline],
            preferences: DevicePresentationSnapshot(menuBarStyle: .lowestDevice)
        )
        expect(
            lowestLayout.items.count == 1 && lowestLayout.items[0].id == "hid:kbd" && lowestLayout.items[0].readoutText == "68%",
            "lowestDevice must ignore !hasKnownReading devices and pick lowest known online reading"
        )

        // 8g. PopoverDensityPlanner avoids 1-3 device ring+card duplication.
        expect(!PopoverDensityPlanner.shouldShowFeaturedRings(visibleDeviceCount: 1), "1 device must hide 4-ring strip")
        expect(!PopoverDensityPlanner.shouldShowFeaturedRings(visibleDeviceCount: 3), "3 devices must hide 4-ring strip")
        expect(PopoverDensityPlanner.shouldShowFeaturedRings(visibleDeviceCount: 4), "4 devices must show 4-ring strip")
        expect(
            !PopoverDensityPlanner.shouldShowCategoryFilters(
                visibleDeviceCount: 3,
                availableFilterCount: 4,
                selectedFilter: .all
            ),
            "3 devices on .all filter must hide category capsule bar"
        )
        expect(
            PopoverDensityPlanner.shouldShowCategoryFilters(
                visibleDeviceCount: 2,
                availableFilterCount: 3,
                selectedFilter: .lowBattery
            ),
            "Non-.all active filter must remain visible so user can reset back to .all"
        )

        // 8h. Mac diagnostics clipboard export includes health, cycle count, mAh, and adapter wattage.
        let macSnap = UnifiedDeviceSnapshot(
            id: "mac:internal",
            displayName: "MacBook Pro",
            category: .mac,
            transport: .internal,
            sourceDriver: "macos::AppleSmartBattery",
            capacityPct: 88,
            voltageMv: 12180,
            parts: nil,
            chargingState: .charging,
            chargingConfirmedAtUnix: 1_797_840_000,
            presence: .online,
            lastUpdatedUnix: 1_797_840_000,
            isStale: false
        )
        let diagText = AppleDesignTokens.diagnosticSummary(
            for: macSnap,
            macDiagnostics: .showcaseSample,
            language: .en
        )
        expect(
            diagText.contains("Battery Health: 96.4%")
                && diagText.contains("Cycle Count: 68")
                && diagText.contains("Capacity: 6018 / 6240 mAh")
                && diagText.contains("Adapter Power: 70 W"),
            "Mac diagnostic export must include AppleSmartBattery health, cycles, capacity, and adapter power"
        )

        print("[PASS] testMenuBarLayoutAndAdaptivePopoverDensity")
    }

    static func runAll() async {
        testShouldReloadWidgetOnHasKnownReadingWake()
        await testColdStartFirstFrameAbsorptionOrder()
        testNotificationHysteresisLowCriticalAndChargeComplete()
        testNotificationExemptionsAndBundlelessSafety()
        testNotificationBilingualCopySwitching()
        testDynamicPollIntervalSyncToRust()
        testCustomHIDRuleFFIBindReloadAndRemoveRoundtrip()
        do {
            try testMenuBarLayoutAndAdaptivePopoverDensity()
        } catch {
            fputs("[FAIL] testMenuBarLayoutAndAdaptivePopoverDensity threw: \(error)\n", stderr)
            exit(1)
        }
        print("ALL SWIFT 6 BEHAVIOR TESTS PASSED (8/8).")
    }
}

@main
struct OmniBatteryBehaviorTestsRunner {
    static func main() async {
        await OmniBatteryBehaviorTests.runAll()
    }
}
