import Foundation

/// Standalone Swift 6 strict-concurrency behavioral unit tests covering:
/// 1. `AppGroupStore.shouldReloadWidget` immediate wake reload when `hasKnownReading` toggles
///    (even within the 15-minute quiet window and `< 2%` capacity delta).
/// 2. `BatteryDashboardStore.collectRefreshPassInOrder` ordering invariant ensuring
///    `rustBridge.readSnapshot()` executes *after* asynchronous collector `await`s so cold-start
///    first-pass refreshes absorb `hid-poller`'s initial frame directly.
@MainActor
private enum OmniBatteryBehaviorTests {
    private static func makeDevice(
        id: String = "hid:3554:f503",
        displayName: String = "Compx VGN Mouse 2.4G Receiver",
        capacityPct: UInt8 = 0,
        chargingState: ChargingState = .unknown,
        presence: PresenceState = .asleep,
        lastUpdatedUnix: UInt64 = 1_797_840_000,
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
            isStale: false,
            hasKnownReading: hasKnownReading
        )
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            fputs("[FAIL] \(message)\n", stderr)
            exit(1)
        }
    }

    /// Verifies that toggling `hasKnownReading` from `false` to `true` immediately wakes `chronod`
    /// even when `capacityPct` delta is `< 2%`, `presence`/`chargingState` are unchanged, and the
    /// 15-minute quiet interval has not elapsed.
    private static func testShouldReloadWidgetOnHasKnownReadingWake() {
        let baseUnix: UInt64 = 1_797_840_000
        let prev = UnifiedSnapshot(
            schemaVersion: 1,
            generatedAtUnix: baseUnix,
            hostName: "TestMac",
            devices: [
                makeDevice(
                    capacityPct: 0,
                    chargingState: .unknown,
                    presence: .asleep,
                    lastUpdatedUnix: baseUnix,
                    hasKnownReading: false
                )
            ]
        )

        // Same presence/chargingState, only 10s elapsed, capacityPct delta = 1% (< 2%),
        // but hasKnownReading transitioned false -> true.
        let woke = UnifiedSnapshot(
            schemaVersion: 1,
            generatedAtUnix: baseUnix + 10,
            hostName: "TestMac",
            devices: [
                makeDevice(
                    capacityPct: 1,
                    chargingState: .unknown,
                    presence: .asleep,
                    lastUpdatedUnix: baseUnix + 10,
                    hasKnownReading: true
                )
            ]
        )
        expect(
            AppGroupStore.shouldReloadWidget(previous: prev, next: woke),
            "shouldReloadWidget must return true when hasKnownReading transitions false -> true"
        )

        // Control: identical hasKnownReading=true with 1% delta and 10s elapsed must stay throttled.
        let minorDelta = UnifiedSnapshot(
            schemaVersion: 1,
            generatedAtUnix: baseUnix + 20,
            hostName: "TestMac",
            devices: [
                makeDevice(
                    capacityPct: 2,
                    chargingState: .unknown,
                    presence: .asleep,
                    lastUpdatedUnix: baseUnix + 20,
                    hasKnownReading: true
                )
            ]
        )
        expect(
            !AppGroupStore.shouldReloadWidget(previous: woke, next: minorDelta),
            "shouldReloadWidget must remain throttled for <2% delta when hasKnownReading is unchanged"
        )
        print("[PASS] testShouldReloadWidgetOnHasKnownReadingWake")
    }

    /// Verifies that `collectRefreshPassInOrder` triggers Rust refresh first, awaits asynchronous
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
                // Simulate hid-poller completing its first frame while async collectors run.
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

    static func runAll() async {
        testShouldReloadWidgetOnHasKnownReadingWake()
        await testColdStartFirstFrameAbsorptionOrder()
        print("ALL SWIFT 6 P2 BEHAVIOR TESTS PASSED (2/2).")
    }
}

@main
struct OmniBatteryBehaviorTestsRunner {
    static func main() async {
        await OmniBatteryBehaviorTests.runAll()
    }
}
