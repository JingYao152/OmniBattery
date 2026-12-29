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
/// 9. `BatteryHistoryStore` 96-point/72h ring buffer, steady discharge estimation, and bilingual
///    `BatterySparklineFormatter` / `BatterySparklineGeometry` projections.
/// 10. `DischargeSlopeEstimator` charging-event and `>= 2%` upward rebound segment resets.
/// 11. `BatteryHistoryStore` light-sleep spans, cold-start placeholder filtering, and `< 3%` / `< 30m` / `< 3pts` suppression.
/// 12. `BatteryHistoryStore` atomic `battery-history.v1.json` persistence (zero `.tmp` residue) and corrupt-JSON recovery.
/// 13. Rust FFI `conflictProcess` JSON decoding, cross-channel merge preservation, and showcase sparkline wiring.
/// 14. L0 `SystemBTCollector` BLE Accessory Power Sources (`IOPSCopyPowerSourcesByType(4)` & `pmset -g accps` fallback),
///     composite-HID keyboard category correction via `SPBluetoothDataType`, and AirPods `parts` preservation.
/// 15. `LSUIElement` Preferences window presentation policy and 4-channel `powerd` accessory notifications.
/// 16. MAC-indexed empty-name `IOPowerSources` headset recovery and `PeripheralBatteryCacheStore` disconnect retention.
/// 17. `DeviceNameRecognizer` & `DevicePresentationPreferences` automatic peripheral model-name recognition,
///     BLE protocol/slot suffix stripping, cross-transport `SPBluetoothDataType` `0xVID:0xPID` resolution,
///     scanner candidate auto-fill naming, and custom alias precedence.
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
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-swift-poll-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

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
            historyStore: BatteryHistoryStore(fileURL: tempDir.appendingPathComponent(BatteryHistoryStore.historyFileName), autoPersist: false),
            peripheralCacheStore: PeripheralBatteryCacheStore(fileURL: tempDir.appendingPathComponent(PeripheralBatteryCacheStore.defaultFileName), autoPersist: false),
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
                historyStore: BatteryHistoryStore(fileURL: tempDir.appendingPathComponent(BatteryHistoryStore.historyFileName), autoPersist: false),
                peripheralCacheStore: PeripheralBatteryCacheStore(fileURL: tempDir.appendingPathComponent(PeripheralBatteryCacheStore.defaultFileName), autoPersist: false),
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
                historyStore: BatteryHistoryStore(fileURL: tempDir.appendingPathComponent(BatteryHistoryStore.historyFileName), autoPersist: false),
                peripheralCacheStore: PeripheralBatteryCacheStore(fileURL: tempDir.appendingPathComponent(PeripheralBatteryCacheStore.defaultFileName), autoPersist: false),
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

    /// 9. Verifies `BatteryHistoryStore` eligibility filtering (`hasKnownReading && presence != .offline`),
    /// `>= 1%` / `>= 900s` sampling rules, `96`-point & `72h` ring-buffer eviction, steady linear
    /// discharge slope estimation, and bilingual `BatterySparklineFormatter` / geometry projections.
    private static func testHistoryRingBufferAndSteadyDischargeEstimation() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-history-steady-\(UUID().uuidString)", isDirectory: true)
        let historyURL = tempDir.appendingPathComponent(BatteryHistoryStore.historyFileName)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = BatteryHistoryStore(fileURL: historyURL, autoPersist: false)
        let t0: UInt64 = 1_797_840_000
        let devID = "hid:3554:f503:steady"

        // Reject unknown readings and offline snapshots.
        expect(
            !store.record(device: makeDevice(id: devID, capacityPct: 0, chargingState: .unknown, presence: .asleep, lastUpdatedUnix: t0, hasKnownReading: false)),
            "Cold-start !hasKnownReading device must not be recorded in BatteryHistoryStore"
        )
        expect(
            !store.record(device: makeDevice(id: devID, capacityPct: 80, chargingState: .discharging, presence: .offline, lastUpdatedUnix: t0, hasKnownReading: true)),
            "Offline device must not be recorded in BatteryHistoryStore"
        )
        expect(store.samples(for: devID).isEmpty, "Rejected devices must leave history empty")

        // Record initial point and verify <1% & <900s deduplication.
        expect(
            store.record(device: makeDevice(id: devID, capacityPct: 80, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0, hasKnownReading: true)),
            "First valid reading must be recorded"
        )
        expect(
            !store.record(device: makeDevice(id: devID, capacityPct: 80, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 300, hasKnownReading: true)),
            "Identical % within <900s must be deduplicated"
        )
        // Out-of-order timestamp must be rejected.
        expect(
            !store.record(device: makeDevice(id: devID, capacityPct: 79, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 - 60, hasKnownReading: true)),
            "Out-of-order timestamp preceding latest sample must be rejected"
        )

        // Steady discharge: 80% @ 0s -> 78% @ 1800s -> 76% @ 3600s -> 74% @ 5400s (4.0%/h, 18.5h left).
        expect(store.record(device: makeDevice(id: devID, capacityPct: 78, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 1_800, hasKnownReading: true)), "Sample 2 must record")
        expect(store.record(device: makeDevice(id: devID, capacityPct: 76, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 3_600, hasKnownReading: true)), "Sample 3 must record")
        expect(store.record(device: makeDevice(id: devID, capacityPct: 74, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 5_400, hasKnownReading: true)), "Sample 4 must record")

        let estimate = store.estimateDischarge(for: devID)
        expect(estimate != nil, "Steady 1.5h / 6% discharge must produce a DischargeEstimate")
        if let est = estimate {
            expect(abs(est.drainPercentPerHour - 4.0) < 0.001, "Expected 4.0%/h drain, got \(est.drainPercentPerHour)")
            expect(abs(est.estimatedRemainingSeconds - 66_600.0) < 1.0, "Expected 66600s (18.5h) remaining, got \(est.estimatedRemainingSeconds)")
            expect(est.sampleCount == 4 && est.spanSeconds == 5_400 && est.cumulativeDropPercent == 6 && !est.includesAsleepSamples,
                   "Unexpected steady discharge metadata: \(est)")

            // Bilingual formatting checks.
            let zhRate = BatterySparklineFormatter.dischargeRateText(for: est, language: .zhHans)
            let enRate = BatterySparklineFormatter.dischargeRateText(for: est, language: .en)
            let zhRem = BatterySparklineFormatter.remainingTimeText(for: est, language: .zhHans)
            let enRem = BatterySparklineFormatter.remainingTimeText(for: est, language: .en)
            expect(zhRate == "-4.0%/小时" && enRate == "-4.0%/h", "Unexpected rate labels: zh=\(zhRate), en=\(enRate)")
            expect(zhRem == "约 18 小时 30 分" && enRem == "~18h 30m left", "Unexpected remaining labels: zh=\(zhRem), en=\(enRem)")

            let zhSummary = BatterySparklineFormatter.compactSummaryText(for: est, language: .zhHans)
            let enSummary = BatterySparklineFormatter.compactSummaryText(for: est, language: .en)
            expect(zhSummary == "约 18 小时 30 分 · -4.0%/小时" && enSummary == "~18h 30m left · -4.0%/h",
                   "Unexpected compact summaries: zh=\(String(describing: zhSummary)), en=\(String(describing: enSummary))")
        }
        expect(BatterySparklineFormatter.compactSummaryText(for: nil, language: .en) == nil,
               "Nil estimate must format to nil compact summary")

        // Multi-day formatting & sparkline normalized geometry.
        let slowEstimate = DischargeEstimate(
            drainPercentPerHour: 0.5,
            estimatedRemainingSeconds: (48.0 + 6.0) * 3600.0,
            sampleCount: 10,
            spanSeconds: 21_600,
            cumulativeDropPercent: 3,
            segmentStartUnix: t0,
            segmentEndUnix: t0 + 21_600,
            includesAsleepSamples: true
        )
        expect(
            BatterySparklineFormatter.remainingTimeText(for: slowEstimate, language: .zhHans) == "约 2 天 6 小时"
                && BatterySparklineFormatter.remainingTimeText(for: slowEstimate, language: .en) == "~2d 6h left",
            "Multi-day runtime formatting mismatch"
        )
        let points = BatterySparklineGeometry.normalizedPoints(from: store.samples(for: devID))
        expect(
            points.count == 4
                && abs(points[0].x - 0.0) < 0.0001
                && abs(points[0].y - 0.20) < 0.0001
                && abs(points[3].x - 1.0) < 0.0001
                && abs(points[3].y - 0.26) < 0.0001,
            "Normalized sparkline points must project onto fixed 0..100% scale: \(points)"
        )

        // Verify 96-point ring-buffer cap and 72h sliding-window eviction.
        let capDevID = "hid:cap:96"
        for idx in 0..<110 {
            let ts = t0 + UInt64(idx * 900)
            let pct = UInt8(max(10, 100 - (idx % 2 == 0 ? 0 : 1)))
            store.record(device: makeDevice(id: capDevID, capacityPct: pct, chargingState: .discharging, presence: .online, lastUpdatedUnix: ts, hasKnownReading: true))
        }
        let capped = store.samples(for: capDevID)
        expect(capped.count == BatteryHistoryStore.maxSamplesPerDevice, "Ring buffer must cap at 96 samples, got \(capped.count)")
        expect(capped.first?.timestampUnix == t0 + UInt64(14 * 900), "Ring buffer must evict oldest samples FIFO")

        // Advance > 72h beyond the oldest retained sample to verify partial sliding-window eviction.
        let oldestRetainedTs = t0 + UInt64(14 * 900)
        let latestRetainedTs = t0 + UInt64(109 * 900)
        let partialPruneTs = oldestRetainedTs + BatteryHistoryStore.retentionWindowSeconds + 1_800
        store.record(device: makeDevice(id: capDevID, capacityPct: 55, chargingState: .discharging, presence: .online, lastUpdatedUnix: partialPruneTs, hasKnownReading: true))
        let partialPruned = store.samples(for: capDevID)
        expect(partialPruned.allSatisfy { $0.timestampUnix + BatteryHistoryStore.retentionWindowSeconds >= partialPruneTs },
               "72h sliding window must evict expired samples")
        expect(partialPruned.count == 95 && partialPruned.first?.timestampUnix == oldestRetainedTs + 1_800,
               "Expected 2 oldest samples evicted and 1 new sample appended (95 total), got \(partialPruned.count)")

        // Advance > 72h beyond the latest prior sample so only the fresh sample remains.
        let farFutureTs = latestRetainedTs + BatteryHistoryStore.retentionWindowSeconds + 3_600
        store.record(device: makeDevice(id: capDevID, capacityPct: 50, chargingState: .discharging, presence: .online, lastUpdatedUnix: farFutureTs, hasKnownReading: true))
        let pruned = store.samples(for: capDevID)
        expect(pruned.allSatisfy { $0.timestampUnix + BatteryHistoryStore.retentionWindowSeconds >= farFutureTs },
               "72h sliding window must evict all expired samples")
        expect(pruned.count == 2 && pruned.last?.timestampUnix == farFutureTs,
               "Expected partialPruneTs and farFutureTs to remain (2 total), got \(pruned.count)")

        print("[PASS] testHistoryRingBufferAndSteadyDischargeEstimation")
    }

    /// 10. Verifies that `.charging` transitions and `>= 2%` upward percentage rebounds automatically
    /// split discharge segments and reject stale pre-charge slope carryover.
    private static func testHistoryChargingResetAndReboundSegmentation() {
        let t0: UInt64 = 1_797_850_000
        let devID = "hid:3554:f503:charge-reset"
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-history-charge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = BatteryHistoryStore(fileURL: tempDir.appendingPathComponent("battery-history.v1.json"), autoPersist: false)

        // Pre-charge steady discharge: 90% -> 87% -> 84% over 1h -> valid 6%/h estimate.
        store.record(device: makeDevice(id: devID, capacityPct: 90, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0, hasKnownReading: true))
        store.record(device: makeDevice(id: devID, capacityPct: 87, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 1_800, hasKnownReading: true))
        store.record(device: makeDevice(id: devID, capacityPct: 84, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 3_600, hasKnownReading: true))
        expect(store.estimateDischarge(for: devID) != nil, "Pre-charge discharge segment must produce estimate")

        // User plugs in cable (even with same % and <900s elapsed) -> immediate reset to nil.
        expect(
            store.record(device: makeDevice(id: devID, capacityPct: 84, chargingState: .charging, presence: .online, lastUpdatedUnix: t0 + 3_900, hasKnownReading: true)),
            "Transitioning into .charging must record boundary sample"
        )
        expect(store.estimateDischarge(for: devID) == nil, "Charging state must return nil discharge estimate")

        // Unplug at 95%: only 2 points / <1800s -> must still return nil (no leak from pre-charge segment).
        store.record(device: makeDevice(id: devID, capacityPct: 95, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 5_400, hasKnownReading: true))
        store.record(device: makeDevice(id: devID, capacityPct: 93, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 6_300, hasKnownReading: true))
        expect(store.estimateDischarge(for: devID) == nil, "Post-charge segment with <3 points / <1800s must return nil")

        // Accumulate >=3 points, >=1800s, >=3% drop after charge: 95% -> 93% -> 91% over 3600s (4%/h).
        store.record(device: makeDevice(id: devID, capacityPct: 91, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 9_000, hasKnownReading: true))
        let postChargeEst = store.estimateDischarge(for: devID)
        expect(postChargeEst != nil, "Valid post-charge segment must emit new estimate")
        if let est = postChargeEst {
            expect(est.segmentStartUnix == t0 + 5_400 && est.cumulativeDropPercent == 4 && abs(est.drainPercentPerHour - 4.0) < 0.01,
                   "Post-charge estimate must reflect only post-charge segment (4%/h), got \(est)")
        }

        // Undetected charging (chargingState == .unknown) with >=2% upward rebound splits segment.
        let reboundSamples: [BatteryHistorySample] = [
            BatteryHistorySample(timestampUnix: t0, capacityPct: 80, chargingState: .unknown, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 1_800, capacityPct: 76, chargingState: .unknown, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 3_600, capacityPct: 72, chargingState: .unknown, presence: .online),
            // +2% rebound starts a brand-new segment at t0 + 4500.
            BatteryHistorySample(timestampUnix: t0 + 4_500, capacityPct: 74, chargingState: .unknown, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 5_400, capacityPct: 73, chargingState: .unknown, presence: .online),
        ]
        expect(DischargeSlopeEstimator.estimate(from: reboundSamples) == nil,
               ">=2% upward rebound must split segment and suppress prediction until new segment matures")

        let postReboundMature = reboundSamples + [
            BatteryHistorySample(timestampUnix: t0 + 8_100, capacityPct: 70, chargingState: .unknown, presence: .online),
        ]
        let reboundEst = DischargeSlopeEstimator.estimate(from: postReboundMature)
        expect(reboundEst != nil && reboundEst?.segmentStartUnix == t0 + 4_500 && reboundEst?.cumulativeDropPercent == 4,
               "Matured post-rebound segment must start at rebound sample (74% -> 70%), got \(String(describing: reboundEst))")

        // Multi-hour AC `.full` plateau (100% .full -> unplug 100% .discharging within <900s) must reset
        // cleanly and never emit premature (<30m) or plateau-diluted runtime predictions.
        let macID = "mac:internal:full-plateau"
        store.record(device: makeDevice(id: macID, capacityPct: 100, chargingState: .full, presence: .online, lastUpdatedUnix: t0, hasKnownReading: true))
        store.record(device: makeDevice(id: macID, capacityPct: 100, chargingState: .full, presence: .online, lastUpdatedUnix: t0 + 3_600, hasKnownReading: true))
        store.record(device: makeDevice(id: macID, capacityPct: 100, chargingState: .full, presence: .online, lastUpdatedUnix: t0 + 7_200, hasKnownReading: true))
        expect(store.estimateDischarge(for: macID) == nil, "AC .full plateau must not produce a discharge estimate")

        // Unplug 2 minutes later at 100% (.full -> .discharging boundary must be recorded even when <900s & 0% delta).
        expect(
            store.record(device: makeDevice(id: macID, capacityPct: 100, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 7_320, hasKnownReading: true)),
            "Unplugging from .full to .discharging must record boundary sample"
        )
        // Quick 3% drop within 15 minutes of unplugging must STILL return nil (<1800s post-unplug span).
        store.record(device: makeDevice(id: macID, capacityPct: 98, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 7_740, hasKnownReading: true))
        store.record(device: makeDevice(id: macID, capacityPct: 97, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 8_220, hasKnownReading: true))
        expect(store.estimateDischarge(for: macID) == nil,
               "Unplugging after multi-hour .full plateau must NOT emit premature <30m estimate")

        // Once 30+ minutes elapse post-unplug (7320 -> 9120 = 1800s, 100% -> 94% = 6% drop -> 12%/h),
        // estimate must reflect pure post-unplug drain (12%/h), never diluted by the prior 2h .full plateau.
        store.record(device: makeDevice(id: macID, capacityPct: 94, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 9_120, hasKnownReading: true))
        let postFullEst = store.estimateDischarge(for: macID)
        expect(postFullEst != nil, "Matured post-.full discharge segment must produce an estimate")
        if let est = postFullEst {
            expect(est.segmentStartUnix == t0 + 7_320 && est.spanSeconds == 1_800 && est.drainPercentPerHour >= 11.9,
                   "Post-.full estimate must exclude AC plateau and report ~12%/h, got \(est)")
        }

        // Charge-limit `.full` at 80% immediately suppresses prior discharge estimate.
        store.record(device: makeDevice(id: macID, capacityPct: 80, chargingState: .full, presence: .online, lastUpdatedUnix: t0 + 10_000, hasKnownReading: true))
        expect(store.estimateDischarge(for: macID) == nil, "Transitioning to .full at charge limit must clear discharge estimate")

        // Formatter defensive safety against non-finite synthetic values.
        let nonFiniteEstimate = DischargeEstimate(
            drainPercentPerHour: .infinity,
            estimatedRemainingSeconds: .nan,
            sampleCount: 3,
            spanSeconds: 1_800,
            cumulativeDropPercent: 3,
            segmentStartUnix: t0,
            segmentEndUnix: t0 + 1_800,
            includesAsleepSamples: false
        )
        expect(
            BatterySparklineFormatter.dischargeRateText(for: nonFiniteEstimate, language: .en) == "-0.00%/h"
                && BatterySparklineFormatter.remainingTimeText(for: nonFiniteEstimate, language: .en) == "<1m left",
            "Formatter must safely guard non-finite DischargeEstimate inputs without trapping"
        )

        print("[PASS] testHistoryChargingResetAndReboundSegmentation")
    }

    /// 11. Verifies light-sleep span continuity (`.asleep` with `hasKnownReading == true`), cold-start
    /// asleep placeholder immunity (`hasKnownReading == false`), and strict suppression for `< 3%`
    /// micro-fluctuations, `< 1800s` spans, and `< 3` samples.
    private static func testHistoryLightSleepSpanAndMicroFluctuationSuppression() {
        let t0: UInt64 = 1_797_860_000
        let devID = "hid:3554:f503:sleep"
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-history-sleep-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = BatteryHistoryStore(fileURL: tempDir.appendingPathComponent("battery-history.v1.json"), autoPersist: false)

        // <3% micro-fluctuation over 2 hours (85% -> 84% -> 85% -> 83%, net drop 2%) must return nil.
        let microFluctuation: [BatteryHistorySample] = [
            BatteryHistorySample(timestampUnix: t0, capacityPct: 85, chargingState: .discharging, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 1_800, capacityPct: 84, chargingState: .discharging, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 3_600, capacityPct: 85, chargingState: .discharging, presence: .asleep),
            BatteryHistorySample(timestampUnix: t0 + 7_200, capacityPct: 83, chargingState: .discharging, presence: .online),
        ]
        expect(DischargeSlopeEstimator.estimate(from: microFluctuation) == nil,
               "Net <3% drop (2%) must return nil to suppress ADC micro-fluctuations")

        // <1800s short span (5% drop over 20m) must return nil.
        let shortSpan: [BatteryHistorySample] = [
            BatteryHistorySample(timestampUnix: t0, capacityPct: 85, chargingState: .discharging, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 600, capacityPct: 82, chargingState: .discharging, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 1_200, capacityPct: 80, chargingState: .discharging, presence: .online),
        ]
        expect(DischargeSlopeEstimator.estimate(from: shortSpan) == nil,
               "Discharge span <1800s (1200s) must return nil even when drop >=3%")

        // <3 samples (2 points over 1h with 5% drop) must return nil.
        let twoPointsOnly: [BatteryHistorySample] = [
            BatteryHistorySample(timestampUnix: t0, capacityPct: 85, chargingState: .discharging, presence: .online),
            BatteryHistorySample(timestampUnix: t0 + 3_600, capacityPct: 80, chargingState: .discharging, presence: .online),
        ]
        expect(DischargeSlopeEstimator.estimate(from: twoPointsOnly) == nil,
               "Segment with <3 samples must return nil")

        // Light-sleep span: online -> asleep (known cached reading) -> ignored cold-start placeholder -> wake online.
        store.record(device: makeDevice(id: devID, capacityPct: 90, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0, hasKnownReading: true))
        store.record(device: makeDevice(id: devID, capacityPct: 89, chargingState: .discharging, presence: .asleep, lastUpdatedUnix: t0 + 3_600, hasKnownReading: true))
        // Flat asleep heartbeat at >=900s interval records sample, still <3% drop -> nil.
        store.record(device: makeDevice(id: devID, capacityPct: 89, chargingState: .discharging, presence: .asleep, lastUpdatedUnix: t0 + 7_200, hasKnownReading: true))
        // Cold-start asleep 0% placeholder must be ignored without corrupting the curve.
        expect(
            !store.record(device: makeDevice(id: devID, capacityPct: 0, chargingState: .unknown, presence: .asleep, lastUpdatedUnix: t0 + 8_100, hasKnownReading: false)),
            "Cold-start asleep placeholder must not pollute active history"
        )
        expect(store.estimateDischarge(for: devID) == nil, "Only 1% drop during light sleep must still return nil")

        // Mouse wakes at 3h with 86% (4% net drop across 3h including sleep).
        store.record(device: makeDevice(id: devID, capacityPct: 86, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 10_800, hasKnownReading: true))
        let sleepSpanEst = store.estimateDischarge(for: devID)
        expect(sleepSpanEst != nil, "Continuous discharge spanning light sleep with >=3% drop & >=1800s must estimate")
        if let est = sleepSpanEst {
            expect(est.includesAsleepSamples && est.cumulativeDropPercent == 4 && est.spanSeconds == 10_800,
                   "Expected light-sleep span estimate with includesAsleepSamples=true, got \(est)")
            expect(est.drainPercentPerHour >= (4.0 / 3.0) - 0.001,
                   "Conservative drain rate must be at least endpoint rate (1.33%/h), got \(est.drainPercentPerHour)")
        }

        print("[PASS] testHistoryLightSleepSpanAndMicroFluctuationSuppression")
    }

    /// 12. Verifies atomic `battery-history.v1.json` persistence with zero `.tmp` residue, reload
    /// roundtrip across fresh `BatteryHistoryStore` instances, and graceful fallback on corrupt JSON
    /// or unsupported schema versions.
    private static func testHistoryAtomicPersistenceAndCorruptRecovery() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-history-persist-\(UUID().uuidString)", isDirectory: true)
        let historyURL = tempDir.appendingPathComponent(BatteryHistoryStore.historyFileName)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let t0: UInt64 = 1_797_870_000
        let devID = "bt:airpods-pro-2"

        // Session 1: write samples atomically and verify zero stray .tmp files.
        do {
            let store = BatteryHistoryStore(fileURL: historyURL, autoPersist: true)
            expect(!store.didRecoverFromCorruptFile, "Missing initial file must not be flagged as corruption")

            let snap1 = makeSnapshot([makeDevice(id: devID, displayName: "AirPods Pro", capacityPct: 88, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0, hasKnownReading: true)], ts: t0)
            let snap2 = makeSnapshot([makeDevice(id: devID, displayName: "AirPods Pro", capacityPct: 85, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 1_800, hasKnownReading: true)], ts: t0 + 1_800)
            let snap3 = makeSnapshot([makeDevice(id: devID, displayName: "AirPods Pro", capacityPct: 82, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 3_600, hasKnownReading: true)], ts: t0 + 3_600)

            expect(store.record(snapshot: snap1) == 1 && store.record(snapshot: snap2) == 1 && store.record(snapshot: snap3) == 1,
                   "Batch snapshot recording must persist each eligible update")

            expect(FileManager.default.fileExists(atPath: historyURL.path), "battery-history.v1.json must exist on disk")
            let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            expect(files == [BatteryHistoryStore.historyFileName] && !files.contains(where: { $0.hasSuffix(".tmp") }),
                   "Atomic persistence must leave zero .tmp residue, found: \(files)")
        }

        // Session 2: fresh store reloads identical points and estimate.
        do {
            let reloaded = BatteryHistoryStore(fileURL: historyURL, autoPersist: true)
            expect(!reloaded.didRecoverFromCorruptFile, "Valid persisted JSON must load cleanly")
            let loadedSamples = reloaded.samples(for: devID)
            expect(loadedSamples.count == 3 && loadedSamples.first?.capacityPct == 88 && loadedSamples.last?.capacityPct == 82,
                   "Reloaded history samples mismatch: \(loadedSamples)")
            let est = reloaded.estimateDischarge(for: devID)
            expect(est != nil && abs((est?.drainPercentPerHour ?? 0) - 6.0) < 0.01,
                   "Reloaded store must reproduce 6.0%/h discharge estimate, got \(String(describing: est))")
        }

        // Session 3: corrupt JSON on disk gracefully falls back to empty archive and self-heals on next write.
        try Data("{corrupt-json-truncated".utf8).write(to: historyURL, options: .atomic)
        let recovered = BatteryHistoryStore(fileURL: historyURL, autoPersist: true)
        expect(recovered.didRecoverFromCorruptFile && recovered.samples(for: devID).isEmpty,
               "Corrupt JSON must degrade gracefully to empty archive with didRecoverFromCorruptFile=true")

        expect(
            recovered.record(device: makeDevice(id: devID, capacityPct: 75, chargingState: .discharging, presence: .online, lastUpdatedUnix: t0 + 5_400, hasKnownReading: true)),
            "Recovered store must accept new samples and self-heal file on disk"
        )
        let healed = BatteryHistoryStore(fileURL: historyURL, autoPersist: false)
        expect(!healed.didRecoverFromCorruptFile && healed.samples(for: devID).count == 1 && healed.samples(for: devID)[0].capacityPct == 75,
               "Self-healed battery-history.v1.json must reload cleanly")

        // Session 4: unsupported future schemaVersion degrades gracefully without crashing.
        try Data(#"{"schemaVersion":99,"updatedAtUnix":0,"seriesByDeviceID":{}}"#.utf8).write(to: historyURL, options: .atomic)
        let futureSchemaStore = BatteryHistoryStore(fileURL: historyURL, autoPersist: false)
        expect(futureSchemaStore.didRecoverFromCorruptFile && futureSchemaStore.archiveSnapshot.seriesByDeviceID.isEmpty,
               "Unsupported schemaVersion must gracefully fall back to empty v1 archive")

        let finalFiles = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        expect(!finalFiles.contains(where: { $0.hasSuffix(".tmp") }),
               "No stray .tmp files may remain after recovery writes: \(finalFiles)")

        print("[PASS] testHistoryAtomicPersistenceAndCorruptRecovery")
    }

    /// 13. Verifies cross-lane integration of Rust FFI `conflictProcess` JSON decoding, multi-channel
    /// merge preservation, diagnostic export, and `BatteryDashboardStore` history/showcase sparkline wiring.
    private static func testConflictProcessDecodeMergeAndStoreHistoryWiring() throws {
        let rawJSON = Data(#"""
        {
          "id": "hid:046d:c547",
          "displayName": "PRO X SUPERLIGHT 2",
          "category": "mouse",
          "transport": "usb_2_4g",
          "sourceDriver": "hub_core::hidpp",
          "capacityPct": 0,
          "chargingState": "unknown",
          "presence": "offline",
          "lastUpdatedUnix": 1797870000,
          "isStale": true,
          "hasKnownReading": false,
          "conflictProcess": "lghub_agent"
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(UnifiedDeviceSnapshot.self, from: rawJSON)
        expect(decoded.conflictProcess == "lghub_agent" && !decoded.hasKnownReading,
               "Swift UnifiedDeviceSnapshot must decode optional conflictProcess from Rust FFI JSON")

        let btFallback = UnifiedDeviceSnapshot(
            id: "bt:pro-x-superlight-2",
            displayName: "PRO X SUPERLIGHT 2",
            category: .mouse,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 72,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: 1_797_870_010,
            isStale: false,
            hasKnownReading: true
        )
        let merged = BatteryDashboardStore.mergeAndDeduplicate([decoded, btFallback])
        expect(merged.count == 1 && merged[0].conflictProcess == "lghub_agent" && merged[0].capacityPct == 72,
               "mergeAndDeduplicate must preserve conflictProcess metadata across channels")

        let diagReport = AppleDesignTokens.diagnosticSummary(for: decoded, language: .en)
        expect(diagReport.contains("HID Conflict Process: lghub_agent"),
               "diagnosticSummary must include HID Conflict Process when present")

        let showcaseDev = AppleDesignTokens.showcaseDevices(nowUnix: 1_797_880_000)[0]
        let showcaseCurve = AppleDesignTokens.showcaseHistorySamples(for: showcaseDev, nowUnix: 1_797_880_000)
        expect(showcaseCurve.count >= 4 && DischargeSlopeEstimator.estimate(from: showcaseCurve) != nil,
               "Showcase history trajectory must yield a valid discharge estimate for expanded drawer preview")

        print("[PASS] testConflictProcessDecodeMergeAndStoreHistoryWiring")
    }

    /// 14. Verifies L0 zero-TCC BLE Accessory Power Source parsing (`AULA-S99-5.2-1` real hardware fixture),
    /// composite NKRO+MouseKeys category override (`SPBluetoothDataType.device_minorType` `"Keyboard"` beating
    /// `powerd` `"Accessory Category": "Mouse"`), duplicate-name MAC ambiguity rejection, internal/UPS filtering,
    /// AirPods `EarbudParts` preservation during L0 merge, and `pmset -g accps` fallback parsing.
    private static func testBLEAccessoryPowerSourceAndCategoryCorrection() {
        let now: UInt64 = 1_797_929_000
        let profilerJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "AULA-S99-5.2-1": {
                    "device_address": "DE:8B:59:5B:70:CF",
                    "device_firmwareVersion": "0.0.1",
                    "device_minorType": "Keyboard",
                    "device_productID": "0x7FFF",
                    "device_services": "0x400000 < BLE >",
                    "device_vendorID": "0x1A2C"
                  }
                },
                {
                  "Dup-Controller": {
                    "device_address": "AA:BB:CC:DD:EE:01",
                    "device_minorType": "Gamepad"
                  }
                },
                {
                  "Dup-Controller": {
                    "device_address": "AA:BB:CC:DD:EE:02",
                    "device_minorType": "Gamepad"
                  }
                }
              ]
            }
          ]
        }
        """#.utf8)

        // 14a. SPBluetoothDataType without device_batteryLevel* emits 0 profiler battery snapshots,
        // while extractConnectedBluetoothMetadata captures unambiguous MAC + minorType and drops duplicates.
        expect(
            SystemBTCollector.parseSystemProfilerJSON(profilerJSON, nowUnix: now).isEmpty,
            "BLE keyboard omitting device_batteryLevel* in SPBluetoothDataType must not emit a 0% phantom snapshot"
        )
        let metadata = SystemBTCollector.extractConnectedBluetoothMetadata(profilerJSON)
        expect(
            metadata["aula-s99-5.2-1"] == ConnectedBluetoothMetadata(address: "DE:8B:59:5B:70:CF", minorType: "Keyboard"),
            "extractConnectedBluetoothMetadata must capture MAC and minorType for AULA-S99-5.2-1"
        )
        expect(
            metadata["dup-controller"] == nil,
            "Duplicate connected Bluetooth display names must be omitted to prevent cross-device MAC collisions"
        )

        // 14b. Exact IOPSCopyPowerSourcesByType(4) dictionary from live Mac mini M4 + AULA-S99-5.2-1 hardware:
        // powerd tags composite keyboard+mouse BLE HID descriptors as "Accessory Category": "Mouse",
        // which must be corrected to .keyboard via SPBluetoothDataType's device_minorType ("Keyboard").
        let aulaAccessoryDesc: [String: Any] = [
            "Power Source ID": 25_105_291,
            "Power Source State": "Battery Power",
            "Transport Type": "Bluetooth LE",
            "Type": "Accessory Source",
            "Vendor ID": 6700,
            "Product ID": 32767,
            "Name": "AULA-S99-5.2-1",
            "Accessory Category": "Mouse",
            "Low Warn Level": 20,
            "Max Capacity": 100,
            "Accessory Identifier": "E18767A6-BFD4-82A0-FE8B-46FF81A6D7B0",
            "Vendor ID Source": 2,
            "Current Capacity": 86,
        ]
        guard let aulaSnap = SystemBTCollector.parseAccessoryPowerSourceDescription(
            aulaAccessoryDesc,
            connectedMetadata: metadata,
            nowUnix: now
        ) else {
            expect(false, "parseAccessoryPowerSourceDescription must decode AULA-S99-5.2-1 dictionary")
            return
        }
        expect(
            aulaSnap.id == "bt:de:8b:59:5b:70:cf"
                && aulaSnap.displayName == "AULA-S99-5.2-1"
                && aulaSnap.category == .keyboard
                && aulaSnap.transport == .bluetoothLe
                && aulaSnap.capacityPct == 86
                && aulaSnap.chargingState == .discharging
                && aulaSnap.presence == .online
                && aulaSnap.hasKnownReading,
            "AULA-S99-5.2-1 accessory snapshot mismatch: \(aulaSnap)"
        )

        // 14c. True BLE mouse without SPBluetoothDataType minorType still honors "Accessory Category": "Mouse",
        // and internal / UPS power sources are strictly rejected from SystemBTCollector.
        let unnamedMouseDesc: [String: Any] = [
            "Power Source State": "AC Power",
            "Is Charging": true,
            "Transport Type": "Bluetooth LE",
            "Type": "Accessory Source",
            "Name": "M720 Triathlon",
            "Accessory Category": "Mouse",
            "Max Capacity": 100,
            "Current Capacity": 64,
            "Accessory Identifier": "1122-3344",
        ]
        let mouseSnap = SystemBTCollector.parseAccessoryPowerSourceDescription(
            unnamedMouseDesc,
            connectedMetadata: [:],
            nowUnix: now
        )
        expect(
            mouseSnap?.id == "bt:acc:1122-3344"
                && mouseSnap?.category == .mouse
                && mouseSnap?.chargingState == .charging
                && mouseSnap?.capacityPct == 64,
            "BLE mouse without SPBluetoothDataType entry must fall back to Accessory Category Mouse and charging state"
        )

        let internalDesc: [String: Any] = [
            "Transport Type": "Internal",
            "Type": "InternalBattery",
            "Name": "InternalBattery-0",
            "Max Capacity": 100,
            "Current Capacity": 99,
        ]
        expect(
            SystemBTCollector.parseAccessoryPowerSourceDescription(internalDesc, nowUnix: now) == nil,
            "Internal MacBook battery dictionaries must never be emitted by SystemBTCollector"
        )

        // 14d. L0 merge preserves AirPods split EarbudParts & min(left, right) primary percentage
        // while keeping newly discovered BLE keyboards.
        let airPodsProfiler = UnifiedDeviceSnapshot(
            id: "bt:11:22:33:44:55:66",
            displayName: "AirPods Pro",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 78,
            voltageMv: nil,
            parts: EarbudParts(left: 78, right: 84, caseLevel: 92),
            chargingState: .unknown,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let airPodsAccessoryDup = UnifiedDeviceSnapshot(
            id: "bt:11:22:33:44:55:66",
            displayName: "AirPods Pro",
            category: .headset,
            transport: .bluetoothLe,
            sourceDriver: "macos::IOPowerSourcesAccessory",
            capacityPct: 92,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let mergedL0 = SystemBTCollector.mergeL0BluetoothSnapshots(
            profilerDevices: [airPodsProfiler],
            accessoryDevices: [aulaSnap, airPodsAccessoryDup],
            ioregDevices: []
        )
        let mergedAirPods = mergedL0.first(where: { $0.id == "bt:11:22:33:44:55:66" })
        expect(
            mergedL0.count == 2
                && mergedAirPods?.parts == EarbudParts(left: 78, right: 84, caseLevel: 92)
                && mergedAirPods?.capacityPct == 78
                && mergedAirPods?.category == .earbuds
                && mergedAirPods?.chargingState == .discharging,
            "mergeL0BluetoothSnapshots must preserve AirPods parts, category, and min-bud capacityPct"
        )

        // 14e. pmset -g accps fallback parses live macOS output verbatim.
        let pmsetRaw = """
        Now drawing from 'AC Power'
         -AULA-S99-5.2-1 (id=25105291)\t86%; discharging
        """
        let pmsetSnaps = SystemBTCollector.parsePmsetAccessoryOutput(
            pmsetRaw,
            connectedMetadata: metadata,
            nowUnix: now
        )
        expect(
            pmsetSnaps.count == 1
                && pmsetSnaps[0].id == "bt:de:8b:59:5b:70:cf"
                && pmsetSnaps[0].category == .keyboard
                && pmsetSnaps[0].capacityPct == 86
                && pmsetSnaps[0].chargingState == .discharging,
            "parsePmsetAccessoryOutput must parse tab-delimited pmset -g accps output with metadata enrichment"
        )

        print("[PASS] testBLEAccessoryPowerSourceAndCategoryCorrection")
    }

    /// 15. Verifies `LSUIElement` Preferences window presentation policy (active-Space + full-screen
    /// auxiliary collection behavior, bilingual title switching, `NSStatusBarWindow` protection)
    /// and complete 4-channel `powerd` accessory Darwin notification registration.
    private static func testSettingsWindowPresentationPolicyAndFourChannelPowerNotifications() {
        expect(
            SettingsWindowPresentationPolicy.windowTitle(for: .zhHans) == "OmniBattery 偏好设置"
                && SettingsWindowPresentationPolicy.windowTitle(for: .en) == "OmniBattery Settings",
            "SettingsWindowPresentationPolicy must resolve bilingual Chinese and English window titles"
        )
        let behavior = SettingsWindowPresentationPolicy.collectionBehavior
        expect(
            behavior.contains(.moveToActiveSpace) && behavior.contains(.fullScreenAuxiliary),
            "Settings window collectionBehavior must move to active Space and support full-screen Spaces"
        )
        let mask = SettingsWindowPresentationPolicy.styleMask
        expect(
            mask.contains(.titled) && mask.contains(.closable) && mask.contains(.miniaturizable),
            "Settings window styleMask must include titled, closable, and miniaturizable"
        )

        // Never orderOut NSStatusBarWindow (which hosts the menu bar status icon itself) or target window.
        expect(
            !SettingsWindowPresentationPolicy.shouldOrderOutTransientPopoverWindow(
                windowClassName: "NSStatusBarWindow",
                isVisible: true,
                isTargetSettingsWindow: false
            ),
            "NSStatusBarWindow must NEVER be ordered out when opening Settings"
        )
        expect(
            !SettingsWindowPresentationPolicy.shouldOrderOutTransientPopoverWindow(
                windowClassName: "_NSPopoverWindow",
                isVisible: true,
                isTargetSettingsWindow: true
            ),
            "Target Settings window itself must never be ordered out"
        )
        expect(
            !SettingsWindowPresentationPolicy.shouldOrderOutTransientPopoverWindow(
                windowClassName: "SwiftUI.MenuBarExtraWindow",
                isVisible: false,
                isTargetSettingsWindow: false
            ),
            "Already-hidden popover windows must not be ordered out redundantly"
        )
        expect(
            SettingsWindowPresentationPolicy.shouldOrderOutTransientPopoverWindow(
                windowClassName: "SwiftUI.MenuBarExtraWindow",
                isVisible: true,
                isTargetSettingsWindow: false
            )
                && SettingsWindowPresentationPolicy.shouldOrderOutTransientPopoverWindow(
                    windowClassName: "_NSPopoverWindow",
                    isVisible: true,
                    isTargetSettingsWindow: false
                ),
            "Visible MenuBarExtraWindow and _NSPopoverWindow panels must be ordered out cleanly"
        )

        let powerChannels = Set(MacPowerCollector.accessoryPowerNotificationChannels)
        expect(
            powerChannels.contains("com.apple.system.accpowersources.attach")
                && powerChannels.contains("com.apple.system.accpowersources.source")
                && powerChannels.contains("com.apple.system.accpowersources.percent")
                && powerChannels.contains("com.apple.system.accpowersources.timeremaining"),
            "MacPowerCollector must subscribe to all 4 macOS powerd accessory Darwin channels: \(powerChannels)"
        )

        print("[PASS] testSettingsWindowPresentationPolicyAndFourChannelPowerNotifications")
    }

    /// 16. Verifies MAC-indexed empty-name `IOPowerSources` headset recovery, `system_profiler`
    /// timeout metadata degradation, 2.4G `headsetcontrol` `BATTERY_UNAVAILABLE` standby tracking,
    /// and `PeripheralBatteryCacheStore` three-tier disconnect retention + atomic disk persistence.
    private static func testHeadsetEmptyNameMACRecoveryAndPeripheralDisconnectCacheLifecycle() throws {
        let baseUnix: UInt64 = 1_797_930_000
        let profilerConnectedJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "AULA-S99-5.2-1": {
                    "device_address": "DE:8B:59:5B:70:CF",
                    "device_minorType": "Keyboard"
                  }
                },
                {
                  "EDIFIER W820NB 双金标版": {
                    "device_address": "CC:14:BC:D0:62:47",
                    "device_minorType": "Headset"
                  }
                },
                {
                  "鏡妖的AirPods Pro": {
                    "device_address": "20:E2:A8:4A:93:D6",
                    "device_minorType": "Headphones"
                  }
                }
              ],
              "device_not_connected": []
            }
          ]
        }
        """#.utf8)

        let inventory = SystemBTCollector.extractBluetoothInventory(profilerConnectedJSON)
        expect(
            inventory.isAuthoritativeProfilerRead
                && inventory.connectedCanonicalIDs.contains("bt:cc:14:bc:d0:62:47")
                && inventory.connectedCanonicalIDs.contains("bt:20:e2:a8:4a:93:d6")
                && inventory.byCanonicalID["bt:cc:14:bc:d0:62:47"]?.displayName == "EDIFIER W820NB 双金标版",
            "extractBluetoothInventory must index connected headsets by canonical MAC"
        )

        // 16a. Empty Name in IOPSCopyPowerSourcesByType(4) recovered via Accessory Identifier MAC.
        let emptyNameEdifierDesc: [String: Any] = [
            "Power Source ID": 10_425_228,
            "Power Source State": "Battery Power",
            "Transport Type": "Bluetooth",
            "Type": "Accessory Source",
            "Name": "",
            "Accessory Category": "Headphone",
            "Accessory Identifier": "CC:14:BC:D0:62:47",
            "Max Capacity": 100,
            "Current Capacity": 90,
        ]
        guard let recoveredEdifier = SystemBTCollector.parseAccessoryPowerSourceDescription(
            emptyNameEdifierDesc,
            inventory: inventory,
            nowUnix: baseUnix
        ) else {
            expect(false, "Empty-name IOPowerSources headset with valid MAC must be recovered via Bluetooth inventory")
            return
        }
        expect(
            recoveredEdifier.id == "bt:cc:14:bc:d0:62:47"
                && recoveredEdifier.displayName == "EDIFIER W820NB 双金标版"
                && recoveredEdifier.category == .headset
                && recoveredEdifier.transport == .bluetoothClassic
                && recoveredEdifier.capacityPct == 90,
            "Recovered empty-name headset mismatch: \(recoveredEdifier)"
        )

        // 16b. Timeout-degraded inventory retains MAC/name tables without asserting live connection or unpair authority.
        let timeoutInventory = inventory.degradedForTimeoutFallback()
        expect(
            !timeoutInventory.isAuthoritativeProfilerRead
                && timeoutInventory.connectedCanonicalIDs.isEmpty
                && timeoutInventory.byCanonicalID["bt:cc:14:bc:d0:62:47"]?.displayName == "EDIFIER W820NB 双金标版",
            "Timeout-degraded inventory must keep MAC lookup while disabling unpair pruning"
        )
        let recoveredDuringTimeout = SystemBTCollector.parseAccessoryPowerSourceDescription(
            emptyNameEdifierDesc,
            inventory: timeoutInventory,
            nowUnix: baseUnix + 10
        )
        expect(
            recoveredDuringTimeout?.id == "bt:cc:14:bc:d0:62:47" && recoveredDuringTimeout?.category == .headset,
            "Timeout-degraded inventory must still recover headset ID and category"
        )

        // 16c. HeadsetCLIBridge distinguishes live readings vs attached 2.4G standby receivers (BATTERY_UNAVAILABLE).
        let headsetStandbyJSON = Data(#"""
        {
          "devices": [
            {
              "status": "success",
              "device": "SteelSeries Arctis Nova 7",
              "id_vendor": "0x1038",
              "id_product": "0x2202",
              "battery": {
                "status": "BATTERY_UNAVAILABLE",
                "level": -1
              }
            }
          ]
        }
        """#.utf8)
        let standbyCLIResult = HeadsetCLIBridge.parseHeadsetControlResult(headsetStandbyJSON, nowUnix: baseUnix)
        let expectedArctisID = "headset:1038:2202:steelseries-arctis-nova-7"
        expect(
            standbyCLIResult.devices.isEmpty
                && standbyCLIResult.standbyReceiverIDs == [expectedArctisID],
            "BATTERY_UNAVAILABLE must not emit a 0% card and must record standbyReceiverIDs: \(standbyCLIResult)"
        )

        // 16d. PeripheralBatteryCacheStore 3-tier disconnect retention, charging reset, persistence & unpair pruning.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-periph-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cacheURL = tempDir.appendingPathComponent(PeripheralBatteryCacheStore.defaultFileName)
        let cacheStore = PeripheralBatteryCacheStore(fileURL: cacheURL, autoPersist: true)

        var edifierCharging = recoveredEdifier
        edifierCharging.chargingState = .charging
        edifierCharging.chargingConfirmedAtUnix = baseUnix

        let airPodsOnline = UnifiedDeviceSnapshot(
            id: "bt:20:e2:a8:4a:93:d6",
            displayName: "鏡妖的AirPods Pro",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 78,
            voltageMv: nil,
            parts: EarbudParts(left: 78, right: 84, caseLevel: 92),
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: baseUnix,
            isStale: false
        )
        let arctisOnline = UnifiedDeviceSnapshot(
            id: expectedArctisID,
            displayName: "SteelSeries Arctis Nova 7",
            category: .headset,
            transport: .usb24g,
            sourceDriver: "external::headsetcontrol",
            capacityPct: 65,
            voltageMv: 3890,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: baseUnix,
            isStale: false
        )

        let seeded = cacheStore.reconcile(
            liveDevices: [edifierCharging, airPodsOnline, arctisOnline],
            bluetoothInventory: inventory,
            standbyHeadsetIDs: [],
            enableHeadsetCLI: true,
            nowUnix: baseUnix
        )
        expect(seeded.count == 3, "Initial live pass must preserve 3 online devices")
        expect(FileManager.default.fileExists(atPath: cacheURL.path), "peripheral-cache.v1.json must be persisted")
        let residualTemps = (try FileManager.default.contentsOfDirectory(atPath: tempDir.path))
            .filter { $0 != PeripheralBatteryCacheStore.defaultFileName }
        expect(residualTemps.isEmpty, "Atomic cache write must leave zero .tmp files, found \(residualTemps)")

        // Multipoint HFP drop (EDIFIER still in device_connected), AirPods in closed case (device_not_connected),
        // and 2.4G Arctis dongle in standby (BATTERY_UNAVAILABLE):
        let disconnectedAirPodsJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "EDIFIER W820NB 双金标版": {
                    "device_address": "CC:14:BC:D0:62:47",
                    "device_minorType": "Headset"
                  }
                }
              ],
              "device_not_connected": [
                {
                  "鏡妖的AirPods Pro": {
                    "device_address": "20:E2:A8:4A:93:D6",
                    "device_minorType": "Headphones"
                  }
                }
              ]
            }
          ]
        }
        """#.utf8)
        let partialInventory = SystemBTCollector.extractBluetoothInventory(disconnectedAirPodsJSON)

        // At +120s (<= 300s active ACL grace): EDIFIER stays .online (90%, discharging), Arctis is .asleep (65%),
        // AirPods is .offline (78% + parts intact).
        let at120 = cacheStore.reconcile(
            liveDevices: [],
            bluetoothInventory: partialInventory,
            standbyHeadsetIDs: standbyCLIResult.standbyReceiverIDs,
            enableHeadsetCLI: true,
            nowUnix: baseUnix + 120
        )
        let edifier120 = at120.first(where: { $0.id == "bt:cc:14:bc:d0:62:47" })
        let airPods120 = at120.first(where: { $0.id == "bt:20:e2:a8:4a:93:d6" })
        let arctis120 = at120.first(where: { $0.id == expectedArctisID })
        expect(
            edifier120?.presence == .online
                && edifier120?.capacityPct == 90
                && edifier120?.chargingState == .discharging
                && edifier120?.isStale == false,
            "ACL-connected headset within 300s grace must remain .online with cleared charging flag: \(String(describing: edifier120))"
        )
        expect(
            arctis120?.presence == .asleep && arctis120?.capacityPct == 65,
            "2.4G standby receiver headset must retain 65% in .asleep state: \(String(describing: arctis120))"
        )
        expect(
            airPods120?.presence == .offline
                && airPods120?.capacityPct == 78
                && airPods120?.parts == EarbudParts(left: 78, right: 84, caseLevel: 92)
                && airPods120?.hasKnownReading == true,
            "Disconnected AirPods must retain 78% and L/R/Case parts in .offline state: \(String(describing: airPods120))"
        )

        // At +4000s (> 300s grace & > 3600s stale threshold): ACL-connected EDIFIER transitions to .asleep + isStale.
        let at4000 = cacheStore.reconcile(
            liveDevices: [],
            bluetoothInventory: partialInventory,
            standbyHeadsetIDs: [],
            enableHeadsetCLI: false,
            nowUnix: baseUnix + 4_000
        )
        let edifier4000 = at4000.first(where: { $0.id == "bt:cc:14:bc:d0:62:47" })
        expect(
            edifier4000?.presence == .asleep && edifier4000?.isStale == true,
            "ACL-connected headset past 300s/3600s without HFP frame must be .asleep + isStale"
        )
        expect(
            at4000.first(where: { $0.id == expectedArctisID }) == nil,
            "Disabling enableExternalHeadsetCLI must hide cached headsetcontrol entries"
        )

        // Cold-start reload from disk + explicit unpair pruning (EDIFIER removed from system Bluetooth):
        let reloadedStore = PeripheralBatteryCacheStore(fileURL: cacheURL, autoPersist: true)
        expect(reloadedStore.allEntries().count == 3, "Reloaded cache must restore 3 persisted entries")

        let unpairedEdifierJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [],
              "device_not_connected": [
                {
                  "鏡妖的AirPods Pro": {
                    "device_address": "20:E2:A8:4A:93:D6",
                    "device_minorType": "Headphones"
                  }
                }
              ]
            }
          ]
        }
        """#.utf8)
        let afterUnpair = reloadedStore.reconcile(
            liveDevices: [],
            bluetoothInventory: SystemBTCollector.extractBluetoothInventory(unpairedEdifierJSON),
            nowUnix: baseUnix + 600
        )
        expect(
            afterUnpair.count == 1 && afterUnpair.first?.id == "bt:20:e2:a8:4a:93:d6",
            "Explicitly unpaired Bluetooth MAC headset must be pruned while paired AirPods remain cached: \(afterUnpair)"
        )

        // Corrupt JSON recovery must degrade gracefully without throwing.
        try Data("{corrupt-json".utf8).write(to: cacheURL, options: .atomic)
        let recoveredCorruptStore = PeripheralBatteryCacheStore(fileURL: cacheURL, autoPersist: true)
        expect(
            recoveredCorruptStore.allEntries().isEmpty,
            "Corrupt peripheral-cache.v1.json must degrade gracefully to an empty cache"
        )

        print("[PASS] testHeadsetEmptyNameMACRecoveryAndPeripheralDisconnectCacheLifecycle")
    }

    /// 17. Verifies `DeviceNameRecognizer` BLE suffix normalization (`AULA-S99-5.2-1` -> `AULA S99`,
    /// `AULA-F87Pro 5.0` -> `AULA F87Pro`), personalized & edition name preservation
    /// (`EDIFIER W820NB 双金标版`, `鏡妖的AirPods Pro`, `WH-1000XM5`), cross-transport `SPBluetoothDataType`
    /// `0xVID:0xPID` catalog extraction (`0x1A2C:0x7FFF` -> `AULA S99`), unknown 2.4GHz scanner candidate
    /// auto-fill naming, and `DevicePresentationPreferences` toggle & custom-alias precedence.
    private static func testAutomaticDeviceNameRecognitionAndScannerAutoFill() throws {
        // 17a. BLE multi-host slot / protocol suffixes and OEM chip vendor prefixes.
        expect(
            DeviceNameRecognizer.cleanHardwareName("AULA-S99-5.2-1") == "AULA S99",
            "Expected AULA-S99-5.2-1 -> AULA S99, got \(DeviceNameRecognizer.cleanHardwareName("AULA-S99-5.2-1"))"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("AULA-F87Pro 5.0 ") == "AULA F87Pro",
            "Expected AULA-F87Pro 5.0 -> AULA F87Pro, got \(DeviceNameRecognizer.cleanHardwareName("AULA-F87Pro 5.0 "))"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("NuPhy Air75 V2-BT1") == "NuPhy Air75 V2",
            "Expected NuPhy Air75 V2-BT1 -> NuPhy Air75 V2"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("MX Master 3S BLE") == "MX Master 3S",
            "Expected MX Master 3S BLE -> MX Master 3S"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("Compx VGN Mouse 2.4G Receiver") == "VGN Mouse",
            "Expected Compx VGN Mouse 2.4G Receiver -> VGN Mouse"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("compx VGN F1 PRO MAX") == "VGN F1 PRO MAX",
            "Expected compx VGN F1 PRO MAX -> VGN F1 PRO MAX"
        )

        // 17b. Preserves clean product editions, hyphenated model codes, and personalized Apple names.
        expect(
            DeviceNameRecognizer.cleanHardwareName("EDIFIER W820NB 双金标版") == "EDIFIER W820NB 双金标版",
            "Must preserve localized product edition name verbatim"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("WH-1000XM5") == "WH-1000XM5",
            "Must preserve legitimate hyphenated model identifiers"
        )
        expect(
            DeviceNameRecognizer.cleanHardwareName("鏡妖的AirPods Pro") == "鏡妖的AirPods Pro",
            "Must preserve user-personalized Apple peripheral names"
        )

        // 17c. Cross-transport SPBluetoothDataType 0xVID:0xPID extraction & collision rejection.
        let profilerJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "AULA-S99-5.2-1": {
                    "device_address": "DE:8B:59:5B:70:CF",
                    "device_minorType": "Keyboard",
                    "device_vendorID": "0x1A2C",
                    "device_productID": "0x7FFF"
                  }
                }
              ],
              "device_not_connected": [
                {
                  "Spoofed-Kbd-A": {
                    "device_vendorID": "0x05AC",
                    "device_productID": "0x024F"
                  }
                },
                {
                  "Collision-One": {
                    "device_vendorID": "0x9999",
                    "device_productID": "0x0001"
                  }
                },
                {
                  "Collision-Two": {
                    "device_vendorID": "0x9999",
                    "device_productID": "0x0001"
                  }
                }
              ]
            }
          ]
        }
        """#.utf8)
        let catalog = DeviceNameRecognizer.extractBluetoothVIDPIDCatalog(from: profilerJSON)
        expect(
            catalog["0x1A2C:0x7FFF"] == "AULA S99",
            "Expected 0x1A2C:0x7FFF -> AULA S99 in cross-transport catalog, got \(catalog)"
        )
        expect(
            catalog["0x05AC:0x024F"] == nil && catalog["0x9999:0x0001"] == nil,
            "Apple shared VID 0x05AC and ambiguous colliding VID:PIDs must be excluded from catalog"
        )

        // 17d. Unknown 2.4GHz scanner candidate auto-fill naming (cross-transport + vendor fallback).
        let recognizedAula = DeviceNameRecognizer.recognizeScannerCandidateName(
            rawProductName: "2.4G Wireless Device",
            vidPidHex: "0x1A2C:0x7FFF",
            category: .keyboard,
            recognizedCatalog: catalog,
            language: .zhHans
        )
        expect(
            recognizedAula == "AULA S99",
            "Scanner candidate 0x1A2C:0x7FFF must auto-fill AULA S99 from cross-transport catalog, got \(recognizedAula)"
        )

        let keychronFallback = DeviceNameRecognizer.recognizeScannerCandidateName(
            rawProductName: "2.4G Wireless Device",
            vidPidHex: "0x3434:0xD030",
            category: .keyboard,
            recognizedCatalog: [:],
            language: .en
        )
        expect(
            keychronFallback == "Keychron 2.4G Wireless Keyboard",
            "Generic 0x3434 receiver must synthesize Keychron brand fallback, got \(keychronFallback)"
        )

        // 17e. DevicePresentationPreferences auto-recognition toggle, backward-compatible JSON decode,
        // and custom user alias supremacy.
        let legacyData = Data(#"{"pinnedDeviceIDs":[],"customAliases":{}}"#.utf8)
        let legacySnap = try JSONDecoder().decode(DevicePresentationSnapshot.self, from: legacyData)
        expect(
            legacySnap.autoRecognizeDeviceNames == true && legacySnap.recognizedHardwareNames.isEmpty,
            "Legacy JSON without autoRecognizeDeviceNames must default to true"
        )

        let prefs = DevicePresentationPreferences(initial: legacySnap, shouldPersist: false)
        prefs.mergeRecognizedHardwareNames(catalog)
        let aulaBT = UnifiedDeviceSnapshot(
            id: "bt:de:8b:59:5b:70:cf",
            displayName: "AULA-S99-5.2-1",
            category: .keyboard,
            transport: .bluetoothLe,
            sourceDriver: "macos::IOPowerSourcesAccessory",
            capacityPct: 89,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: 1_797_930_000,
            isStale: false
        )
        let genericAulaDongle = UnifiedDeviceSnapshot(
            id: "hid:1a2c:7fff",
            displayName: "2.4G Wireless Device",
            category: .keyboard,
            transport: .usb24g,
            sourceDriver: "hub_core::generic",
            capacityPct: 88,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: 1_797_930_000,
            isStale: false
        )
        expect(
            prefs.resolvedName(for: aulaBT) == "AULA S99"
                && prefs.resolvedName(for: genericAulaDongle) == "AULA S99",
            "Auto-recognition must resolve both BLE AULA-S99-5.2-1 and 2.4G hid:1a2c:7fff to AULA S99"
        )

        // Turning off autoRecognizeDeviceNames restores raw hardware names while keeping recognizedNameSuggestion available for UI auto-fill.
        prefs.autoRecognizeDeviceNames = false
        expect(
            prefs.resolvedName(for: aulaBT) == "AULA-S99-5.2-1"
                && prefs.recognizedNameSuggestion(for: aulaBT) == "AULA S99",
            "Disabling autoRecognizeDeviceNames must display raw name while preserving UI auto-fill suggestion"
        )

        // Custom user alias always wins regardless of autoRecognizeDeviceNames.
        prefs.autoRecognizeDeviceNames = true
        prefs.setAlias("实验室主力键盘", for: aulaBT.id)
        expect(
            prefs.resolvedName(for: aulaBT) == "实验室主力键盘",
            "Explicit user custom alias must always override auto-recognized name"
        )

        print("[PASS] testAutomaticDeviceNameRecognitionAndScannerAutoFill")
    }

    /// 18. Verifies Liquid Glass design system enhancements: `OmniL10nStore` atomic `ui-language.v1.json`
    /// fallback for unsigned sandboxed widgets, full-catalog `AppleDesignTokens.isAppleEcosystemDevice`
    /// (`DeviceFilterCategory.appleEcosystem`), device-specific SF Symbols (`Apple Pencil`, `Mac mini`),
    /// and compact ring label trimming.
    private static func testLiquidGlassTaxonomyCompactLabelsAndLanguageMirror() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-l10n-mirror-\(UUID().uuidString)", isDirectory: true)
        let mirrorURL = tempDir.appendingPathComponent(OmniL10nStore.languageMirrorFileName)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (writerDefaults, writerSuite) = makeIsolatedDefaults("l10n-writer")
        let (emptyStandard, emptySuite) = makeIsolatedDefaults("l10n-empty-std")
        defer {
            writerDefaults.removePersistentDomain(forName: writerSuite)
            emptyStandard.removePersistentDomain(forName: emptySuite)
        }

        OmniL10nStore.saveLanguage(
            .en,
            reloadWidgets: false,
            groupDefaults: writerDefaults,
            standardDefaults: writerDefaults,
            mirrorURL: mirrorURL
        )
        expect(FileManager.default.fileExists(atPath: mirrorURL.path), "ui-language.v1.json must be written atomically")
        let sandboxLoadedEn = OmniL10nStore.loadLanguage(
            groupDefaults: nil,
            standardDefaults: emptyStandard,
            mirrorURL: mirrorURL
        )
        expect(sandboxLoadedEn == .en, "Sandboxed reader with nil groupDefaults must resolve .en from ui-language.v1.json")

        OmniL10nStore.saveLanguage(
            .zhHans,
            reloadWidgets: false,
            groupDefaults: writerDefaults,
            standardDefaults: writerDefaults,
            mirrorURL: mirrorURL
        )
        let sandboxLoadedZh = OmniL10nStore.loadLanguage(
            groupDefaults: nil,
            standardDefaults: emptyStandard,
            mirrorURL: mirrorURL
        )
        expect(sandboxLoadedZh == .zhHans, "Sandboxed reader must observe live switch to .zhHans via ui-language.v1.json")

        let now: UInt64 = 1_797_930_000
        let pencil = UnifiedDeviceSnapshot(
            id: "bt:apple-pencil",
            displayName: "Apple\u{00A0}Pencil",
            category: .other,
            transport: .bluetoothLe,
            sourceDriver: "macos::IOPowerSourcesAccessory",
            capacityPct: 100,
            voltageMv: nil,
            parts: nil,
            chargingState: .full,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let macMini = UnifiedDeviceSnapshot(
            id: "mac:mini",
            displayName: "鏡妖的Mac mini",
            category: .mac,
            transport: .internal,
            sourceDriver: "macos::AppleSmartBattery",
            capacityPct: 100,
            voltageMv: nil,
            parts: nil,
            chargingState: .full,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let magicTrackpad = UnifiedDeviceSnapshot(
            id: "bt:trackpad",
            displayName: "妙控板",
            category: .trackpad,
            transport: .bluetoothClassic,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 74,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let airPods = UnifiedDeviceSnapshot(
            id: "bt:airpods",
            displayName: "AirPods Pro",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 89,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let vgnMouse = makeDevice(
            id: "hid:3554:f503",
            displayName: "Compx VGN Mouse 2.4G Receiver",
            capacityPct: 95,
            chargingState: .discharging,
            presence: .online,
            lastUpdatedUnix: now,
            hasKnownReading: true
        )

        expect(AppleDesignTokens.isAppleEcosystemDevice(pencil), "Apple Pencil (with NBSP) must match Apple ecosystem")
        expect(AppleDesignTokens.isAppleEcosystemDevice(macMini), "Mac mini must match Apple ecosystem")
        expect(AppleDesignTokens.isAppleEcosystemDevice(magicTrackpad), "妙控板 must match Apple ecosystem")
        expect(DeviceFilterCategory.appleEcosystem.matches(airPods), "AirPods Pro must match .appleEcosystem filter")
        expect(!DeviceFilterCategory.appleEcosystem.matches(vgnMouse), "Third-party VGN 2.4G mouse must not match .appleEcosystem")

        expect(AppleDesignTokens.symbolName(for: pencil) == "pencil.and.outline", "Apple Pencil must map to pencil.and.outline")
        expect(AppleDesignTokens.symbolName(for: macMini) == "macmini.fill", "Mac mini must map to macmini.fill")
        expect(AppleDesignTokens.symbolName(for: vgnMouse) == "computermouse.fill", "VGN Mouse must map to computermouse.fill")
        expect(
            AppleDesignTokens.compactRingLabel(for: "Compx VGN Mouse 2.4G Receiver") == "VGN Mouse",
            "compactRingLabel must trim Compx prefix and 2.4G Receiver suffix"
        )

        print("[PASS] testLiquidGlassTaxonomyCompactLabelsAndLanguageMirror")
    }

    /// 19. Verifies zero-TCC `AppleEcosystemDiscovery` deterministic parsing of `devicectl` JSON
    /// and `SPBluetoothDataType` (including `Apple\u{00A0}Watch` NBSP and `Apple Pencil`
    /// `0x004C:0x014C` with `device_minorType = "Keyboard"`), non-Apple filtering, direct
    /// `devicectl` executable resolution, and four-state onboarding reconciliation.
    private static func testAppleEcosystemDiscoveryAndReconciliation() {
        let now: UInt64 = 1_797_931_000
        let devicectlJSON = Data(#"""
        {
          "result": {
            "devices": [
              {
                "connectionProperties": { "pairingState": "paired", "transportType": "localNetwork" },
                "deviceProperties": { "name": "鏡妖的iPhone", "osVersionNumber": "18.4" },
                "hardwareProperties": { "udid": "00008110-001A2B3C4D5E", "productType": "iPhone14,3", "deviceType": "iPhone" }
              },
              {
                "connectionProperties": { "pairingState": "paired", "transportType": "wired" },
                "deviceProperties": { "name": "鏡妖的iPad Air", "osVersionNumber": "18.4" },
                "hardwareProperties": { "udid": "00008103-009F8E7D6C5B", "productType": "iPad13,16", "deviceType": "iPad" }
              },
              {
                "connectionProperties": { "pairingState": "unpaired" },
                "deviceProperties": { "name": "Unpaired Guest iPhone", "osVersionNumber": "18.0" },
                "hardwareProperties": { "udid": "00008110-UNPAIRED", "productType": "iPhone16,1", "deviceType": "iPhone" }
              }
            ]
          }
        }
        """#.utf8)

        let coreRecords = AppleEcosystemDiscovery.parseDevicectlJSON(devicectlJSON)
        expect(
            coreRecords.count == 2
                && coreRecords[0].displayName == "鏡妖的iPhone"
                && coreRecords[0].modelDisplayName == "iPhone 13 Pro Max"
                && coreRecords[0].category == .phone
                && coreRecords[0].osVersion == "18.4"
                && coreRecords[1].displayName == "鏡妖的iPad Air"
                && coreRecords[1].modelDisplayName == "iPad Air"
                && coreRecords[1].category == .tablet,
            "parseDevicectlJSON must decode paired iPhone/iPad with human-readable models and skip unpaired devices: \(coreRecords)"
        )
        expect(
            AppleEcosystemDiscovery.parseDevicectlJSON(Data("not-json".utf8)).isEmpty,
            "Malformed devicectl JSON must silently degrade to empty array"
        )

        let btJSON = Data("""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "鏡妖的AirPods Pro": {
                    "device_address": "AA:BB:CC:11:22:33",
                    "device_vendorID": "0x004C",
                    "device_productID": "0x200E",
                    "device_minorType": "Headphones"
                  }
                },
                {
                  "AULA-S99-5.2-1": {
                    "device_address": "DE:8B:59:5B:70:CF",
                    "device_vendorID": "0x1A2C",
                    "device_productID": "0x7FFF",
                    "device_minorType": "Keyboard"
                  }
                }
              ],
              "device_not_connected": [
                {
                  "鏡妖的Apple\u{00A0}Watch": {
                    "device_address": "AA:BB:CC:44:55:66",
                    "device_vendorID": "0x004C",
                    "device_minorType": "Watch"
                  }
                },
                {
                  "Apple Pencil": {
                    "device_address": "AA:BB:CC:77:88:99",
                    "device_vendorID": "0x004C",
                    "device_productID": "0x014C",
                    "device_minorType": "Keyboard"
                  }
                }
              ]
            }
          ]
        }
        """.utf8)

        let btRecords = AppleEcosystemDiscovery.parseSPBluetoothAppleDevices(btJSON)
        expect(
            btRecords.count == 3,
            "parseSPBluetoothAppleDevices must include only the 3 Apple ecosystem devices and exclude AULA keyboard: \(btRecords)"
        )
        let watchRec = btRecords.first(where: { $0.category == .watch })
        let pencilRec = btRecords.first(where: { $0.displayName == "Apple Pencil" })
        expect(
            watchRec?.displayName == "鏡妖的Apple Watch",
            "NBSP \\u{00A0} in Apple Watch name must normalize cleanly: \(String(describing: watchRec))"
        )
        expect(
            pencilRec?.category == .other,
            "Apple Pencil with device_minorType=Keyboard must resolve to .other, got \(String(describing: pencilRec?.category))"
        )

        let initialInventory = AppleEcosystemDiscovery.reconcileAppleInventory(
            activeDevices: [],
            ideviceStatus: nil,
            coreDevices: coreRecords,
            bluetoothDevices: btRecords
        )
        let initialIPhone = initialInventory.first(where: { $0.udid == "00008110-001A2B3C4D5E" })
        let initialIPad = initialInventory.first(where: { $0.udid == "00008103-009F8E7D6C5B" })
        let initialWatch = initialInventory.first(where: { $0.category == .watch })
        let initialPencil = initialInventory.first(where: { $0.displayName == "Apple Pencil" })
        expect(
            initialIPhone?.onboardingState == .needsFirstUSBWiFiActivation
                && initialIPad?.onboardingState == .needsFirstUSBWiFiActivation
                && initialWatch?.onboardingState == .needsFirstUSBWiFiActivation
                && initialPencil?.onboardingState == .bluetoothStandby
                && initialPencil?.symbolName == "applepencil",
            "Initial inventory must classify unactivated iPhone/iPad/Watch as .needsFirstUSBWiFiActivation and Pencil as .bluetoothStandby: \(initialInventory)"
        )

        let liveIPhoneSnap = UnifiedDeviceSnapshot(
            id: "idevice:ios:00008110-001A2B3C4D5E",
            displayName: "鏡妖的iPhone",
            category: .phone,
            transport: .wifiLockdown,
            sourceDriver: "idevice::diagnostics_relay",
            capacityPct: 88,
            voltageMv: 4180,
            parts: nil,
            chargingState: .charging,
            chargingConfirmedAtUnix: now,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let asleepWatchSnap = UnifiedDeviceSnapshot(
            id: "idevice:watch:watch-udid-01",
            displayName: "鏡妖的Apple Watch",
            category: .watch,
            transport: .wifiCompanion,
            sourceDriver: "idevice::companion_proxy",
            capacityPct: 64,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .asleep,
            lastUpdatedUnix: now - 300,
            isStale: false
        )
        let liveAirPodsSnap = UnifiedDeviceSnapshot(
            id: "bt:aa:bb:cc:11:22:33",
            displayName: "鏡妖的AirPods Pro",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 91,
            voltageMv: nil,
            parts: EarbudParts(left: 93, right: 91, caseLevel: 70),
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )

        let reconciled = AppleEcosystemDiscovery.reconcileAppleInventory(
            activeDevices: [liveIPhoneSnap, asleepWatchSnap, liveAirPodsSnap],
            ideviceStatus: nil,
            coreDevices: coreRecords,
            bluetoothDevices: btRecords
        )
        expect(reconciled.count == 5, "Reconciled Apple inventory must deduplicate cleanly to 5 devices, got \(reconciled.count): \(reconciled)")
        let recIPhone = reconciled.first(where: { $0.udid == "00008110-001A2B3C4D5E" })
        let recAirPods = reconciled.first(where: { $0.category == .earbuds })
        let recWatch = reconciled.first(where: { $0.category == .watch })
        let recIPad = reconciled.first(where: { $0.udid == "00008103-009F8E7D6C5B" })
        let recPencil = reconciled.first(where: { $0.displayName == "Apple Pencil" })
        expect(
            recIPhone?.onboardingState == .activeLive && recIPhone?.capacityPct == 88
                && recAirPods?.onboardingState == .activeLive && recAirPods?.capacityPct == 91
                && recWatch?.onboardingState == .sleepingCached && recWatch?.capacityPct == 64
                && recIPad?.onboardingState == .needsFirstUSBWiFiActivation
                && recPencil?.onboardingState == .bluetoothStandby,
            "Four-state Apple ecosystem reconciliation mismatch: \(reconciled)"
        )

        expect(
            AppleEcosystemDiscovery.resolveDevicectlURL(
                developerDirEnv: nil,
                xcodeSelectOutput: nil,
                isExecutable: { _ in false }
            ) == nil,
            "resolveDevicectlURL must return nil silently when neither Xcode nor CLT is installed"
        )
        let resolvedFromXcodeSelect = AppleEcosystemDiscovery.resolveDevicectlURL(
            developerDirEnv: nil,
            xcodeSelectOutput: "/Applications/Xcode.app/Contents/Developer\n",
            isExecutable: { $0 == "/Applications/Xcode.app/Contents/Developer/usr/bin/devicectl" }
        )
        expect(
            resolvedFromXcodeSelect?.path == "/Applications/Xcode.app/Contents/Developer/usr/bin/devicectl",
            "resolveDevicectlURL must resolve direct devicectl path from xcode-select output: \(String(describing: resolvedFromXcodeSelect))"
        )

        let customNamedBTJSON = Data("""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "Desk Mouse": {
                    "device_address": "11:22:33:44:55:AA",
                    "device_vendorID": "0x004C",
                    "device_productID": "0x0269",
                    "device_minorType": "Mouse"
                  }
                }
              ],
              "device_not_connected": [
                {
                  "妙控板": {
                    "device_address": "11:22:33:44:55:BB",
                    "device_vendorID": "0x004C"
                  }
                }
              ]
            }
          ]
        }
        """.utf8)
        let customBTRecords = AppleEcosystemDiscovery.parseSPBluetoothAppleDevices(customNamedBTJSON)
        let deskMouseSnap = UnifiedDeviceSnapshot(
            id: "bt:11:22:33:44:55:aa",
            displayName: "Desk Mouse",
            category: .mouse,
            transport: .bluetoothClassic,
            sourceDriver: "macos::IORegistryHID",
            capacityPct: 76,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let customReconciled = AppleEcosystemDiscovery.reconcileAppleInventory(
            activeDevices: [deskMouseSnap],
            ideviceStatus: nil,
            coreDevices: [],
            bluetoothDevices: customBTRecords
        )
        let recDeskMouse = customReconciled.first(where: { $0.bluetoothAddress == "11:22:33:44:55:aa" })
        let recTrackpad = customReconciled.first(where: { $0.bluetoothAddress == "11:22:33:44:55:bb" })
        expect(
            recDeskMouse?.onboardingState == .activeLive && recDeskMouse?.capacityPct == 76,
            "Custom-renamed 0x004C Bluetooth peripheral must reconcile to .activeLive via MAC: \(customReconciled)"
        )
        expect(
            recTrackpad?.category == .trackpad && recTrackpad?.onboardingState == .bluetoothStandby,
            "Chinese 妙控板 without minorType must resolve to .trackpad: \(String(describing: recTrackpad))"
        )

        print("[PASS] testAppleEcosystemDiscoveryAndReconciliation")
    }

    /// 20. Verifies `SystemBTCollector` prevents `Apple Pencil` (`device_minorType = "Keyboard"`)
    /// from being misclassified as `.keyboard`, and verifies `BatteryDashboardStore.mergeAndDeduplicate`
    /// folds `.earbuds` and `.headset` (AirPods Max / Beats) L0+L1 `ContinuityBLE` pairs into one card
    /// with complementary `parts.case` inheritance while never falsely collapsing distinct models.
    private static func testApplePencilCategoryFixAndAudioL0L1ComplementaryMerge() {
        let now: UInt64 = 1_797_931_100

        let pencilProfilerJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "Apple Pencil": {
                    "device_address": "12:34:56:78:9A:BC",
                    "device_vendorID": "0x004C",
                    "device_productID": "0x014C",
                    "device_minorType": "Keyboard",
                    "device_batteryLevelMain": "84%"
                  }
                }
              ]
            }
          ]
        }
        """#.utf8)
        let pencilProfilerSnaps = SystemBTCollector.parseSystemProfilerJSON(pencilProfilerJSON, nowUnix: now)
        expect(
            pencilProfilerSnaps.count == 1 && pencilProfilerSnaps[0].category == .other,
            "SystemBTCollector.parseSystemProfilerJSON must classify Apple Pencil (minorType=Keyboard) as .other: \(pencilProfilerSnaps)"
        )

        let pencilMeta = SystemBTCollector.extractConnectedBluetoothMetadata(pencilProfilerJSON)
        let pencilAccessoryDesc: [String: Any] = [
            "Power Source State": "Battery Power",
            "Transport Type": "Bluetooth LE",
            "Type": "Accessory Source",
            "Vendor ID": 0x004C,
            "Product ID": 0x014C,
            "Name": "Apple Pencil",
            "Accessory Category": "Keyboard",
            "Max Capacity": 100,
            "Current Capacity": 84,
        ]
        let pencilAccessorySnap = SystemBTCollector.parseAccessoryPowerSourceDescription(
            pencilAccessoryDesc,
            connectedMetadata: pencilMeta,
            nowUnix: now
        )
        expect(
            pencilAccessorySnap?.category == .other && pencilAccessorySnap?.capacityPct == 84,
            "SystemBTCollector.parseAccessoryPowerSourceDescription must classify Apple Pencil as .other: \(String(describing: pencilAccessorySnap))"
        )

        let airPodsL0 = UnifiedDeviceSnapshot(
            id: "bt:aa:bb:cc:11:22:33",
            displayName: "鏡妖的AirPods Pro",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 91,
            voltageMv: nil,
            parts: EarbudParts(left: 93, right: 91, caseLevel: nil),
            chargingState: .unknown,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let airPodsL1 = UnifiedDeviceSnapshot(
            id: "ble:continuity:1420:11111111-2222-3333-4444-555555555555",
            displayName: "AirPods Pro (2nd Gen)",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::ContinuityBLE",
            capacityPct: 90,
            voltageMv: nil,
            parts: EarbudParts(left: 90, right: 90, caseLevel: 70),
            chargingState: .charging,
            chargingConfirmedAtUnix: now,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        for pair in [[airPodsL0, airPodsL1], [airPodsL1, airPodsL0]] {
            let merged = BatteryDashboardStore.mergeAndDeduplicate(pair)
            expect(
                merged.count == 1
                    && merged[0].displayName == "鏡妖的AirPods Pro"
                    && merged[0].capacityPct == 91
                    && merged[0].parts == EarbudParts(left: 93, right: 91, caseLevel: 70)
                    && merged[0].chargingState == .charging,
                "AirPods Pro L0+L1 complementary merge mismatch: \(merged)"
            )
        }

        let airPodsMaxL0 = UnifiedDeviceSnapshot(
            id: "bt:11:22:33:aa:bb:cc",
            displayName: "JingYao 的 AirPods Max",
            category: .headset,
            transport: .bluetoothClassic,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 84,
            voltageMv: nil,
            parts: nil,
            chargingState: .unknown,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let airPodsMaxL1 = UnifiedDeviceSnapshot(
            id: "ble:continuity:1f20:aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            displayName: "AirPods Max (USB-C)",
            category: .headset,
            transport: .bluetoothLe,
            sourceDriver: "macos::ContinuityBLE",
            capacityPct: 80,
            voltageMv: nil,
            parts: nil,
            chargingState: .charging,
            chargingConfirmedAtUnix: now,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let mergedMax = BatteryDashboardStore.mergeAndDeduplicate([airPodsMaxL0, airPodsMaxL1])
        expect(
            mergedMax.count == 1
                && mergedMax[0].displayName == "JingYao 的 AirPods Max"
                && mergedMax[0].capacityPct == 84
                && mergedMax[0].chargingState == .charging,
            "AirPods Max (.headset) L0+L1 folding mismatch: \(mergedMax)"
        )

        let beatsL0 = UnifiedDeviceSnapshot(
            id: "bt:44:55:66:aa:bb:cc",
            displayName: "我的 Beats Studio Pro",
            category: .headset,
            transport: .bluetoothClassic,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 77,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let beatsL1 = UnifiedDeviceSnapshot(
            id: "ble:continuity:1720:bbbbbbbb-cccc-dddd-eeee-ffffffffffff",
            displayName: "Beats Studio Pro",
            category: .headset,
            transport: .bluetoothLe,
            sourceDriver: "macos::ContinuityBLE",
            capacityPct: 80,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let mergedBeats = BatteryDashboardStore.mergeAndDeduplicate([beatsL0, beatsL1])
        expect(
            mergedBeats.count == 1 && mergedBeats[0].displayName == "我的 Beats Studio Pro" && mergedBeats[0].capacityPct == 77,
            "Beats Studio Pro (.headset) L0+L1 folding mismatch: \(mergedBeats)"
        )

        let plainAirPods = UnifiedDeviceSnapshot(
            id: "bt:99:88:77:66:55:44",
            displayName: "AirPods (3rd Gen)",
            category: .earbuds,
            transport: .bluetoothLe,
            sourceDriver: "macos::SPBluetoothDataType",
            capacityPct: 60,
            voltageMv: nil,
            parts: EarbudParts(left: 60, right: 62, caseLevel: 80),
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let nonCollapsed = BatteryDashboardStore.mergeAndDeduplicate([plainAirPods, airPodsL1])
        expect(
            nonCollapsed.count == 2,
            "Distinct AirPods vs AirPods Pro models must remain separate cards, got \(nonCollapsed.count)"
        )

        print("[PASS] testApplePencilCategoryFixAndAudioL0L1ComplementaryMerge")
    }

    /// 21. Verifies `IDeviceBridgeStatus` wire decoding against the Lane 1 schema, live C-FFI
    /// `"idevice_status"` / `"set_idevice_wifi_auto_enable"` roundtrip, and
    /// `BatteryDashboardStore.setAutoEnableIOSWiFiSync` persistence across fresh store instances.
    private static func testIDeviceWiFiAutoSyncBridgeAndStoreState() throws {
        let wireJSON = Data(#"""
        {
          "status": "ok",
          "autoEnableIosWifiSync": true,
          "devices": [
            {
              "udid": "00008110-001A2B3C4D5E",
              "displayName": "鏡妖的iPhone",
              "productType": "iPhone14,3",
              "category": "phone",
              "lastTransport": "usb_wired",
              "wifiSyncEnabled": true,
              "pairedWatchCount": 1,
              "lastSeenUnix": 1797930000,
              "presence": "online"
            }
          ]
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(IDeviceBridgeStatus.self, from: wireJSON)
        expect(
            decoded.isSupported
                && decoded.autoEnableIosWifiSync
                && decoded.devices.count == 1
                && decoded.devices[0].udid == "00008110-001A2B3C4D5E"
                && decoded.devices[0].lastTransport == .usbWired
                && decoded.devices[0].wifiSyncEnabled == true
                && decoded.devices[0].pairedWatchCount == 1
                && decoded.devices[0].presence == .online,
            "IDeviceBridgeStatus JSON decode mismatch: \(decoded)"
        )

        let (defaults, suiteName) = makeIsolatedDefaults("idevice-wifi-sync")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bridge = RustCoreBridge(
            hostName: "TestMac",
            cachePath: nil,
            customProfilesPath: nil,
            ideviceCachePath: nil,
            autoEnableIosWifiSync: true,
            startWorkers: false
        )
        let store = BatteryDashboardStore(
            defaults: defaults,
            rustBridge: bridge,
            alertNotifier: BatteryAlertNotifier(poster: MockNotificationPoster(), defaults: defaults, languageDefaults: defaults),
            startBackgroundTasks: false
        )
        expect(
            store.autoEnableIOSWiFiSync == true,
            "autoEnableIOSWiFiSync must default to true on fresh UserDefaults"
        )

        let initialBridgeStatus = bridge.queryIDeviceStatus()
        expect(
            initialBridgeStatus.isSupported && initialBridgeStatus.autoEnableIosWifiSync == true,
            "Integrated Rust FFI idevice_status must report status == ok and autoEnableIosWifiSync == true: \(initialBridgeStatus)"
        )

        store.setAutoEnableIOSWiFiSync(false)
        expect(
            store.autoEnableIOSWiFiSync == false
                && defaults.object(forKey: RustCoreBridge.autoEnableIOSWiFiSyncDefaultsKey) != nil
                && defaults.bool(forKey: RustCoreBridge.autoEnableIOSWiFiSyncDefaultsKey) == false
                && store.ideviceBridgeStatus?.autoEnableIosWifiSync == false,
            "setAutoEnableIOSWiFiSync(false) must persist to UserDefaults and update bridge status"
        )

        let bridge2 = RustCoreBridge(
            hostName: "TestMac",
            cachePath: nil,
            customProfilesPath: nil,
            ideviceCachePath: nil,
            autoEnableIosWifiSync: RustCoreBridge.defaultAutoEnableIOSWiFiSync(from: defaults),
            startWorkers: false
        )
        let store2 = BatteryDashboardStore(
            defaults: defaults,
            rustBridge: bridge2,
            alertNotifier: BatteryAlertNotifier(poster: MockNotificationPoster(), defaults: defaults, languageDefaults: defaults),
            startBackgroundTasks: false
        )
        expect(
            store2.autoEnableIOSWiFiSync == false,
            "Fresh BatteryDashboardStore must restore persisted autoEnableIosWifiSync == false"
        )

        print("[PASS] testIDeviceWiFiAutoSyncBridgeAndStoreState")
    }

    /// 22. Verifies `AppGroupStore` macOS 15 Sequoia unsigned container resolution (stripping App Sandbox
    /// `/Library/Containers/<bundle-id>/Data` prefixes so `OmniBattery.app` and `OmniBatteryWidgetExtension`
    /// converge on `<realHome>/Library/Application Support/OmniBattery`) and `OmniL10nStore` direct
    /// mirror file decoding.
    private static func testUnsignedAppGroupRealHomeResolutionAndLanguageMirrorHelper() throws {
        let sandboxedHome = "/Users/jingyao/Library/Containers/com.jingyao.omnibattery.widget/Data"
        let stripped = AppGroupStore.realUserHomeDirectoryURL(fromHomePath: sandboxedHome)
        expect(
            stripped.path == "/Users/jingyao",
            "realUserHomeDirectoryURL must strip App Sandbox /Library/Containers/... suffix, got \(stripped.path)"
        )
        let plainHome = AppGroupStore.realUserHomeDirectoryURL(fromHomePath: "/Users/jingyao")
        expect(
            plainHome.path == "/Users/jingyao",
            "realUserHomeDirectoryURL must preserve unsandboxed home directory verbatim, got \(plainHome.path)"
        )
        expect(
            AppGroupStore.hasProvisionedAppGroupEntitlement() == false,
            "Unprovisioned CLI test binary must report hasProvisionedAppGroupEntitlement() == false"
        )
        expect(
            AppGroupStore.containerURL().path.hasSuffix("/Library/Application Support/OmniBattery"),
            "Unsigned containerURL() must resolve to <realHome>/Library/Application Support/OmniBattery, got \(AppGroupStore.containerURL().path)"
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-mirror-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mirrorURL = tempDir.appendingPathComponent(OmniL10nStore.languageFileName)
        OmniL10nStore.mirrorLanguageToFile(.en, at: mirrorURL)
        expect(
            OmniL10nStore.loadLanguageFromMirrorFile(at: mirrorURL) == .en,
            "loadLanguageFromMirrorFile must decode mirrored .en language payload"
        )
        try Data(#"{"schemaVersion":99,"appLanguage":"en"}"#.utf8).write(to: mirrorURL, options: .atomic)
        expect(
            OmniL10nStore.loadLanguageFromMirrorFile(at: mirrorURL) == nil,
            "Unsupported ui-language.v1.json schemaVersion must return nil"
        )

        print("[PASS] testUnsignedAppGroupRealHomeResolutionAndLanguageMirrorHelper")
    }

    /// 23. Verifies `BatteryDashboardStore.rustSyncFingerprints(for:)` is order-independent and
    /// immediately detects newly arrived Apple Watch / iPhone readings or status transitions without
    /// churning on identical snapshots.
    private static func testRustSnapshotSyncFingerprintChangeDetection() {
        let now: UInt64 = 1_798_182_000
        let iphone = UnifiedDeviceSnapshot(
            id: "idevice:ios:00008110-test",
            displayName: "鏡妖的iPhone",
            category: .phone,
            transport: .wifiLockdown,
            sourceDriver: "idevice::diagnostics_relay",
            capacityPct: 73,
            voltageMv: 3978,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )
        let watch = UnifiedDeviceSnapshot(
            id: "idevice:watch:00008301-test",
            displayName: "鏡妖的Apple Watch",
            category: .watch,
            transport: .wifiCompanion,
            sourceDriver: "idevice::companion_proxy",
            capacityPct: 92,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now + 1,
            isStale: false
        )

        let beforeWatch = BatteryDashboardStore.rustSyncFingerprints(for: [iphone])
        let afterWatchA = BatteryDashboardStore.rustSyncFingerprints(for: [iphone, watch])
        let afterWatchB = BatteryDashboardStore.rustSyncFingerprints(for: [watch, iphone])
        expect(
            beforeWatch != afterWatchA,
            "Arrival of paired Apple Watch must change rustSyncFingerprints"
        )
        expect(
            afterWatchA == afterWatchB,
            "rustSyncFingerprints must be order-independent for identical device sets"
        )

        var watchDroppedPct = watch
        watchDroppedPct.capacityPct = 91
        let afterDrop = BatteryDashboardStore.rustSyncFingerprints(for: [iphone, watchDroppedPct])
        expect(
            afterDrop != afterWatchA,
            "Battery percentage change must be detected by rustSyncFingerprints"
        )

        print("[PASS] testRustSnapshotSyncFingerprintChangeDetection")
    }

    /// 24. Verifies strict Apple Continuity `0x07` frame validation (25-byte length, `0x01` paired
    /// action, known Apple/Beats model whitelist, valid `0...10`/`0x0F` nibbles), `SystemBTCollector`
    /// VID/PID inventory extraction, paired-owner gating + canonical `bt:<mac>` rebinding in
    /// `BatteryDashboardStore.filterAndBindContinuityBLEDevices`, and `PeripheralBatteryCacheStore`
    /// rejection + automatic on-disk purge of legacy `ble:continuity:*` ghost entries.
    private static func testContinuityBLEStrictParserPairedOwnershipAndGhostCachePurge() throws {
        let now: UInt64 = 1_798_458_200

        func makeProximityFrame(
            msgLen: UInt8 = 0x19,
            action: UInt8 = 0x01,
            modelHi: UInt8,
            modelLo: UInt8,
            status: UInt8 = 0x20,
            batteryLR: UInt8 = 0x98,
            chargeAndCase: UInt8 = 0x17,
            lidCounter: UInt8 = 0x02,
            prefixTLV: [UInt8] = []
        ) -> Data {
            var bytes: [UInt8] = [0x4C, 0x00]
            bytes.append(contentsOf: prefixTLV)
            bytes.append(0x07)
            bytes.append(msgLen)
            var payload: [UInt8] = [action, modelHi, modelLo, status, batteryLR, chargeAndCase, lidCounter]
            if Int(msgLen) > payload.count {
                payload.append(contentsOf: Array(repeating: 0x00, count: Int(msgLen) - payload.count))
            } else if Int(msgLen) < payload.count {
                payload = Array(payload.prefix(Int(msgLen)))
            }
            bytes.append(contentsOf: payload)
            return Data(bytes)
        }

        // 24a. Valid 25-byte paired AirPods Pro 1 (0x0E20) frame decodes accurately.
        let validAirPodsPro1 = makeProximityFrame(
            modelHi: 0x0E,
            modelLo: 0x20,
            status: 0x20, // isFlipped == false -> left=low(8 -> 80%), right=high(9 -> 90%)
            batteryLR: 0x98,
            chargeAndCase: 0x47 // case=7 (70%), chargeMask=0x04 (case charging)
        )
        let parsedPro1 = ContinuityBLECollector.parseContinuityProximityFrame(validAirPodsPro1)
        expect(
            parsedPro1?.modelID == 0x0E20
                && parsedPro1?.modelName == "AirPods Pro"
                && parsedPro1?.leftPct == 80
                && parsedPro1?.rightPct == 90
                && parsedPro1?.casePct == 70
                && parsedPro1?.isCaseCharging == true
                && parsedPro1?.isLeftCharging == false,
            "Valid 25-byte paired AirPods Pro 1 frame must decode accurately: \(String(describing: parsedPro1))"
        )

        // Valid AirPods Pro 2 (0x1420) frame preceded by a Nearby Info TLV (0x10 len 5).
        let prefixedPro2 = makeProximityFrame(
            modelHi: 0x14,
            modelLo: 0x20,
            status: 0x20,
            batteryLR: 0xAA,
            chargeAndCase: 0x0F, // case absent (0x0F)
            prefixTLV: [0x10, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05]
        )
        let parsedPro2 = ContinuityBLECollector.parseContinuityProximityFrame(prefixedPro2)
        expect(
            parsedPro2?.modelID == 0x1420
                && parsedPro2?.leftPct == 100
                && parsedPro2?.rightPct == 100
                && parsedPro2?.casePct == nil,
            "Prefixed TLV + valid AirPods Pro 2 frame must decode accurately: \(String(describing: parsedPro2))"
        )

        // 24b. Reject malformed / non-Proximity-Pairing / unknown-model / invalid-nibble frames.
        let shortFrame = makeProximityFrame(msgLen: 0x09, modelHi: 0x0E, modelLo: 0x20)
        expect(
            ContinuityBLECollector.parseContinuityProximityFrame(shortFrame) == nil,
            "Short 0x07 frame (msgLen != 25) must be rejected"
        )

        let setupModeFrame = makeProximityFrame(action: 0x00, modelHi: 0x0E, modelLo: 0x20)
        let otherActionFrame = makeProximityFrame(action: 0x07, modelHi: 0x0E, modelLo: 0x20)
        expect(
            ContinuityBLECollector.parseContinuityProximityFrame(setupModeFrame) == nil
                && ContinuityBLECollector.parseContinuityProximityFrame(otherActionFrame) == nil,
            "Non-0x01 action Continuity 0x07 frames must be rejected"
        )

        for unknownBytes: (UInt8, UInt8) in [(0x0D, 0xA6), (0x92, 0x63), (0x1D, 0x72), (0x33, 0x7B)] {
            let ghostFrame = makeProximityFrame(modelHi: unknownBytes.0, modelLo: unknownBytes.1)
            expect(
                ContinuityBLECollector.parseContinuityAdvertisement(
                    ghostFrame,
                    peripheralID: "21ed6373-303c-c7ea-862e-05c9f19bf7c9",
                    nowUnix: now
                ) == nil,
                "Unknown Continuity model ID must be rejected instead of generating Apple Audio (0xXXXX)"
            )
        }

        let invalidNibbleFrame = makeProximityFrame(
            modelHi: 0x0E,
            modelLo: 0x20,
            batteryLR: 0xB8, // high nibble 0x0B is invalid (only 0..10 or 0x0F allowed)
            chargeAndCase: 0x07
        )
        expect(
            ContinuityBLECollector.parseContinuityProximityFrame(invalidNibbleFrame) == nil,
            "Invalid battery nibble (0x0B..0x0E) must be rejected"
        )

        // 24c. SystemBTCollector VID/PID extraction & paired-owner gating / canonical binding.
        let pairedBTJSON = Data(#"""
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "AULA-S99-5.2-1": {
                    "device_address": "DE:8B:59:5B:70:CF",
                    "device_vendorID": "0x1A2C",
                    "device_productID": "0x7FFF",
                    "device_minorType": "Keyboard"
                  }
                }
              ],
              "device_not_connected": [
                {
                  "鏡妖的AirPods Pro": {
                    "device_address": "20:E2:A8:4A:93:D6",
                    "device_vendorID": "0x004C",
                    "device_productID": "0x200E",
                    "device_minorType": "Headphones"
                  }
                }
              ]
            }
          ]
        }
        """#.utf8)
        let btInventory = SystemBTCollector.extractBluetoothInventory(pairedBTJSON)
        let pairedAirPods = btInventory.byCanonicalID["bt:20:e2:a8:4a:93:d6"]
        expect(
            pairedAirPods?.vendorID == 0x004C && pairedAirPods?.productID == 0x200E,
            "extractBluetoothInventory must populate vendorID/productID for paired AirPods: \(String(describing: pairedAirPods))"
        )

        let ownAirPodsPro1Snap = ContinuityBLECollector.parseContinuityAdvertisement(
            validAirPodsPro1,
            peripheralID: "11111111-2222-3333-4444-555555555555",
            nowUnix: now
        )!
        let strangerAirPodsPro2Snap = ContinuityBLECollector.parseContinuityAdvertisement(
            prefixedPro2,
            peripheralID: "99999999-8888-7777-6666-555555555555",
            nowUnix: now
        )!
        let strangerAirPods4Snap = ContinuityBLECollector.parseContinuityAdvertisement(
            makeProximityFrame(modelHi: 0x19, modelLo: 0x20, batteryLR: 0x88, chargeAndCase: 0x09),
            peripheralID: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            nowUnix: now
        )!
        let connectedGATTKeyboard = UnifiedDeviceSnapshot(
            id: "ble:gatt:e18767a6-bfd4-82a0-fe8b-46ff81a6d7b0",
            displayName: "AULA-S99-5.2-1",
            category: .keyboard,
            transport: .bluetoothLe,
            sourceDriver: "macos::CoreBluetoothGATT",
            capacityPct: 85,
            voltageMv: nil,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: now,
            isStale: false
        )

        let gated = BatteryDashboardStore.filterAndBindContinuityBLEDevices(
            [ownAirPodsPro1Snap, strangerAirPodsPro2Snap, strangerAirPods4Snap, connectedGATTKeyboard],
            bluetoothInventory: btInventory
        )
        expect(
            gated.count == 2,
            "Only user's own AirPods Pro 1 and connected GATT keyboard should pass ownership gate, got \(gated)"
        )
        let reboundAirPods = gated.first(where: { $0.sourceDriver == "macos::ContinuityBLE" })
        expect(
            reboundAirPods?.id == "bt:20:e2:a8:4a:93:d6"
                && reboundAirPods?.displayName == "鏡妖的AirPods Pro"
                && reboundAirPods?.parts == EarbudParts(left: 80, right: 90, caseLevel: 70),
            "User's own Continuity AirPods Pro 1 must rebind to canonical bt:<mac> and custom name: \(String(describing: reboundAirPods))"
        )
        expect(
            gated.contains(where: { $0.id == connectedGATTKeyboard.id }),
            "Connected CoreBluetoothGATT peripherals must pass through untouched"
        )

        // Tier 2 fallback when SPBluetoothDataType omits device_productID for paired AirPods.
        let noPIDInventory = BluetoothInventorySnapshot(
            connectedByName: [:],
            byCanonicalID: [
                "bt:20:e2:a8:4a:93:d6": BluetoothDeviceIdentity(
                    canonicalID: "bt:20:e2:a8:4a:93:d6",
                    displayName: "鏡妖的AirPods Pro",
                    address: "20:E2:A8:4A:93:D6",
                    minorType: "Headphones",
                    vendorID: nil,
                    productID: nil
                ),
            ],
            connectedCanonicalIDs: [],
            pairedCanonicalIDs: ["bt:20:e2:a8:4a:93:d6"],
            isAuthoritativeProfilerRead: true
        )
        let tier2Bound = BatteryDashboardStore.filterAndBindContinuityBLEDevices(
            [strangerAirPodsPro2Snap, strangerAirPods4Snap],
            bluetoothInventory: noPIDInventory
        )
        expect(
            tier2Bound.count == 1 && tier2Bound[0].id == "bt:20:e2:a8:4a:93:d6",
            "Missing-PID paired AirPods Pro should bind via family token while still blocking AirPods 4: \(tier2Bound)"
        )

        // Multiple identical paired models: bind to uniquely connected pair, else emit model-scoped ephemeral ID.
        let dualPairedInventory = BluetoothInventorySnapshot(
            connectedByName: [:],
            byCanonicalID: [
                "bt:aa:aa:aa:aa:aa:01": BluetoothDeviceIdentity(
                    canonicalID: "bt:aa:aa:aa:aa:aa:01",
                    displayName: "Work AirPods Pro",
                    address: "AA:AA:AA:AA:AA:01",
                    minorType: "Headphones",
                    vendorID: 0x004C,
                    productID: 0x2014
                ),
                "bt:aa:aa:aa:aa:aa:02": BluetoothDeviceIdentity(
                    canonicalID: "bt:aa:aa:aa:aa:aa:02",
                    displayName: "Home AirPods Pro",
                    address: "AA:AA:AA:AA:AA:02",
                    minorType: "Headphones",
                    vendorID: 0x004C,
                    productID: 0x2014
                ),
            ],
            connectedCanonicalIDs: [],
            pairedCanonicalIDs: ["bt:aa:aa:aa:aa:aa:01", "bt:aa:aa:aa:aa:aa:02"],
            isAuthoritativeProfilerRead: true
        )
        let dualUnconnected = BatteryDashboardStore.filterAndBindContinuityBLEDevices(
            [strangerAirPodsPro2Snap],
            bluetoothInventory: dualPairedInventory
        )
        expect(
            dualUnconnected.count == 1 && dualUnconnected[0].id == "ble:continuity:1420",
            "Ambiguous dual paired identical models must collapse to model-scoped ephemeral ID: \(dualUnconnected)"
        )

        // 24d. PeripheralBatteryCacheStore refuses unbound ble:continuity:* and purges legacy ghost cache on load/reconcile.
        expect(
            !PeripheralBatteryCacheStore.isCacheEligible(strangerAirPodsPro2Snap),
            "Unbound ble:continuity:* snapshot must never be eligible for 72h disk caching"
        )
        expect(
            !PeripheralBatteryCacheStore.isCacheEligible(dualUnconnected[0]),
            "Model-scoped ephemeral ble:continuity:1420 snapshot must never be eligible for 72h disk caching"
        )
        expect(
            PeripheralBatteryCacheStore.isCacheEligible(reboundAirPods!),
            "Canonical bt:<mac>-bound Continuity snapshot must remain eligible to refresh user's paired AirPods cache"
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-ghost-purge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let cacheURL = tempDir.appendingPathComponent(PeripheralBatteryCacheStore.defaultFileName)

        let legacyArchive = PeripheralBatteryCacheArchive(
            schemaVersion: PeripheralBatteryCacheArchive.currentSchemaVersion,
            updatedAtUnix: now - 60,
            entriesByDeviceID: [
                "ble:continuity:0da6:b5ed3ff1-793e-396a-d5be-bd59f9dc9036": CachedPeripheralEntry(
                    id: "ble:continuity:0da6:b5ed3ff1-793e-396a-d5be-bd59f9dc9036",
                    displayName: "Apple Audio (0x0DA6)",
                    category: .earbuds,
                    transport: .bluetoothLe,
                    sourceDriver: "macos::ContinuityBLE",
                    capacityPct: 60,
                    parts: EarbudParts(left: 80, right: 60, caseLevel: 0),
                    chargingState: .charging,
                    lastUpdatedUnix: now - 300
                ),
                "ble:continuity:9263:5f327974-0342-5b91-f5ea-6e49c74b5bef": CachedPeripheralEntry(
                    id: "ble:continuity:9263:5f327974-0342-5b91-f5ea-6e49c74b5bef",
                    displayName: "Apple Audio (0x9263)",
                    category: .earbuds,
                    transport: .bluetoothLe,
                    sourceDriver: "macos::ContinuityBLE",
                    capacityPct: 10,
                    parts: EarbudParts(left: nil, right: nil, caseLevel: 10),
                    chargingState: .charging,
                    lastUpdatedUnix: now - 60
                ),
                "bt:20:e2:a8:4a:93:d6": CachedPeripheralEntry(
                    id: "bt:20:e2:a8:4a:93:d6",
                    displayName: "鏡妖的AirPods Pro",
                    category: .earbuds,
                    transport: .bluetoothLe,
                    sourceDriver: "macos::SPBluetoothDataType",
                    capacityPct: 80,
                    parts: EarbudParts(left: 80, right: 82, caseLevel: 60),
                    chargingState: .discharging,
                    lastUpdatedUnix: now - 600
                ),
            ]
        )
        try JSONEncoder().encode(legacyArchive).write(to: cacheURL, options: .atomic)

        let purgedStore = PeripheralBatteryCacheStore(fileURL: cacheURL, autoPersist: true)
        expect(
            purgedStore.allEntries().count == 1 && purgedStore.allEntries().first?.id == "bt:20:e2:a8:4a:93:d6",
            "Loading legacy cache must immediately purge all ble:continuity:* ghost entries: \(purgedStore.allEntries())"
        )

        let afterReconcile = purgedStore.reconcile(
            liveDevices: [strangerAirPodsPro2Snap],
            bluetoothInventory: btInventory,
            nowUnix: now
        )
        expect(
            afterReconcile.contains(where: { $0.id == "bt:20:e2:a8:4a:93:d6" })
                && !purgedStore.allEntries().contains(where: { $0.id.hasPrefix("ble:continuity:") }),
            "Reconcile must never persist unbound ble:continuity:* entries back into cache"
        )

        let compactedData = try Data(contentsOf: cacheURL)
        let compactedArchive = try JSONDecoder().decode(PeripheralBatteryCacheArchive.self, from: compactedData)
        expect(
            compactedArchive.entriesByDeviceID.count == 1
                && compactedArchive.entriesByDeviceID["bt:20:e2:a8:4a:93:d6"] != nil,
            "Compacted peripheral-cache.v1.json on disk must contain zero legacy ble:continuity:* entries: \(compactedArchive.entriesByDeviceID.keys)"
        )

        print("[PASS] testContinuityBLEStrictParserPairedOwnershipAndGhostCachePurge")
    }

    /// 25. Verifies `MacPowerCollector.resolveInternalChargingState` requires confirmed external
    /// power before emitting `.full` so an unplugged 100% MacBook with a latched `FullyCharged`
    /// hardware flag never displays a charging bolt badge.
    private static func testMacInternalFullyChargedRequiresExternalPower() {
        let unpluggedLatchedFull = MacBatteryDiagnostics(
            healthPercent: 98.0,
            cycleCount: 120,
            nominalChargeCapacityMah: 5000,
            designCapacityMah: 5100,
            voltageMv: 12550,
            isExternalConnected: false,
            isCharging: false,
            isFullyCharged: true,
            adapterWatts: nil
        )
        expect(
            MacPowerCollector.resolveInternalChargingState(
                smartBattery: unpluggedLatchedFull,
                isChargingIOPS: false,
                isChargedIOPS: true,
                onAC: false
            ) == .discharging,
            "Unplugged internal battery with latched FullyCharged=true must report .discharging, not .full"
        )

        let pluggedFull = MacBatteryDiagnostics(
            healthPercent: 98.0,
            cycleCount: 120,
            nominalChargeCapacityMah: 5000,
            designCapacityMah: 5100,
            voltageMv: 12600,
            isExternalConnected: true,
            isCharging: false,
            isFullyCharged: true,
            adapterWatts: 67
        )
        expect(
            MacPowerCollector.resolveInternalChargingState(
                smartBattery: pluggedFull,
                isChargingIOPS: false,
                isChargedIOPS: true,
                onAC: true
            ) == .full,
            "Plugged-in internal battery with ExternalConnected=true and FullyCharged=true must report .full"
        )

        let activelyCharging = MacBatteryDiagnostics(
            healthPercent: 98.0,
            cycleCount: 120,
            nominalChargeCapacityMah: 5000,
            designCapacityMah: 5100,
            voltageMv: 12400,
            isExternalConnected: true,
            isCharging: true,
            isFullyCharged: false,
            adapterWatts: 67
        )
        expect(
            MacPowerCollector.resolveInternalChargingState(
                smartBattery: activelyCharging,
                isChargingIOPS: true,
                isChargedIOPS: false,
                onAC: true
            ) == .charging,
            "Actively charging internal battery must report .charging"
        )

        print("[PASS] testMacInternalFullyChargedRequiresExternalPower")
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
            testHistoryRingBufferAndSteadyDischargeEstimation()
            testHistoryChargingResetAndReboundSegmentation()
            testHistoryLightSleepSpanAndMicroFluctuationSuppression()
            try testHistoryAtomicPersistenceAndCorruptRecovery()
            try testConflictProcessDecodeMergeAndStoreHistoryWiring()
            testBLEAccessoryPowerSourceAndCategoryCorrection()
            testSettingsWindowPresentationPolicyAndFourChannelPowerNotifications()
            try testHeadsetEmptyNameMACRecoveryAndPeripheralDisconnectCacheLifecycle()
            try testAutomaticDeviceNameRecognitionAndScannerAutoFill()
            testLiquidGlassTaxonomyCompactLabelsAndLanguageMirror()
            testAppleEcosystemDiscoveryAndReconciliation()
            testApplePencilCategoryFixAndAudioL0L1ComplementaryMerge()
            try testIDeviceWiFiAutoSyncBridgeAndStoreState()
            try testUnsignedAppGroupRealHomeResolutionAndLanguageMirrorHelper()
            testRustSnapshotSyncFingerprintChangeDetection()
            try testContinuityBLEStrictParserPairedOwnershipAndGhostCachePurge()
            testMacInternalFullyChargedRequiresExternalPower()
        } catch {
            fputs("[FAIL] Behavioral test threw: \(error)\n", stderr)
            exit(1)
        }
        print("ALL SWIFT 6 BEHAVIOR TESTS PASSED (25/25).")
    }
}

@main
struct OmniBatteryBehaviorTestsRunner {
    static func main() async {
        await OmniBatteryBehaviorTests.runAll()
    }
}
