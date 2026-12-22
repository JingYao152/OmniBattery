import AppKit
import SwiftUI

/// Candidate battery byte telemetry entry discovered during the 30-second Vendor-Defined
/// (`0xFF00..0xFFFF`) HID power-cycle scan.
public struct CandidateBatteryByte: Identifiable, Equatable, Sendable {
    /// Stable candidate identifier (`vidPid:usagePage:reportId:offset`).
    public let id: String
    /// Detected or inferred wireless peripheral name.
    public let deviceLabel: String
    /// Formatted Vendor/Product ID string (e.g. `0x1A2C:0x7FFF`).
    public let vidPidHex: String
    /// Vendor-Defined Usage Page (`0xFF00..0xFFFF`, zero Input Monitoring TCC).
    public let usagePageHex: String
    /// Optional HID Usage identifier in hexadecimal (e.g. `0x0002`).
    public let usageHex: String?
    /// HID Report ID in hexadecimal.
    public let reportIdHex: String
    /// Optional HID report kind (`"input"` / `"feature"`).
    public let reportKind: String?
    /// Optional captured HID report read length in bytes.
    public let readLength: Int?
    /// Zero-based byte offset inside the captured HID frame.
    public let byteOffset: Int
    /// Interpreted battery percentage (`0...100`).
    public let interpretedPct: UInt8
    /// Optional paired millivolt reading if a 16-bit voltage field co-occurs.
    public let voltageMv: UInt32?
    /// Heuristic confidence score (`0.0...1.0`) based on stability and monotonic range.
    public let confidence: Double
    /// Byte array rendered as a hex frame ribbon with `byteOffset` highlighted.
    public let frameBytes: [UInt8]
    /// `true` when derived from real Rust HID telemetry; `false` for Showcase Preview demo samples.
    public let isLiveTelemetry: Bool
    /// Hardware category used to select the matching SF Symbol and preview snapshot.
    public let category: DeviceCategory

    /// Creates a candidate HID battery byte record.
    public init(
        id: String,
        deviceLabel: String,
        vidPidHex: String,
        usagePageHex: String,
        usageHex: String? = nil,
        reportIdHex: String,
        reportKind: String? = nil,
        readLength: Int? = nil,
        byteOffset: Int,
        interpretedPct: UInt8,
        voltageMv: UInt32?,
        confidence: Double,
        frameBytes: [UInt8],
        isLiveTelemetry: Bool,
        category: DeviceCategory
    ) {
        self.id = id
        self.deviceLabel = deviceLabel
        self.vidPidHex = vidPidHex
        self.usagePageHex = usagePageHex
        self.usageHex = usageHex
        self.reportIdHex = reportIdHex
        self.reportKind = reportKind
        self.readLength = readLength
        self.byteOffset = byteOffset
        self.interpretedPct = interpretedPct
        self.voltageMv = voltageMv
        self.confidence = confidence
        self.frameBytes = frameBytes
        self.isLiveTelemetry = isLiveTelemetry
        self.category = category
    }

    /// Hexadecimal string of the candidate battery byte (e.g. `0x55`).
    public var rawByteHex: String {
        let value = (byteOffset >= 0 && byteOffset < frameBytes.count) ? frameBytes[byteOffset] : interpretedPct
        return String(format: "0x%02X", value)
    }

    /// Synthesizes a preview `UnifiedDeviceSnapshot` for rendering `AppleBatteryRingGauge`.
    public func previewSnapshot() -> UnifiedDeviceSnapshot {
        UnifiedDeviceSnapshot(
            id: "candidate:\(id)",
            displayName: deviceLabel,
            category: category,
            transport: .usb24g,
            sourceDriver: "hub_core::inspector",
            capacityPct: interpretedPct,
            voltageMv: voltageMv,
            parts: nil,
            chargingState: .discharging,
            chargingConfirmedAtUnix: nil,
            presence: .online,
            lastUpdatedUnix: UInt64(Date().timeIntervalSince1970),
            isStale: false
        )
    }

    /// Returns a copy of this candidate with an updated user-confirmed or auto-recognized `deviceLabel`.
    public func withDeviceLabel(_ customLabel: String) -> CandidateBatteryByte {
        let trimmed = customLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return CandidateBatteryByte(
            id: id,
            deviceLabel: trimmed.isEmpty ? deviceLabel : trimmed,
            vidPidHex: vidPidHex,
            usagePageHex: usagePageHex,
            usageHex: usageHex,
            reportIdHex: reportIdHex,
            reportKind: reportKind,
            readLength: readLength,
            byteOffset: byteOffset,
            interpretedPct: interpretedPct,
            voltageMv: voltageMv,
            confidence: confidence,
            frameBytes: frameBytes,
            isLiveTelemetry: isLiveTelemetry,
            category: category
        )
    }

    /// Converts this candidate into a persisted `BoundUnknownHIDRule`.
    public func toBoundRule(deviceLabelOverride: String? = nil) -> BoundUnknownHIDRule {
        let resolvedLabel = deviceLabelOverride?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return BoundUnknownHIDRule(
            id: id,
            deviceLabel: (resolvedLabel?.isEmpty == false) ? resolvedLabel! : deviceLabel,
            vidPidHex: vidPidHex,
            usagePageHex: usagePageHex,
            reportIdHex: reportIdHex,
            byteOffset: byteOffset,
            confirmedPercentage: interpretedPct
        )
    }
}

/// Immutable, `Sendable` snapshot returned by `UnknownScanDriver` on `startScan` and `pollScan`.
public struct UnknownScanPollResult: Equatable, Sendable {
    /// Whether the underlying HID scan session is still actively listening.
    public let isActive: Bool
    /// Exact number of real Vendor-Defined (`0xFF00..0xFFFF`) HID frames captured so far.
    public let capturedFrameCount: Int
    /// Real candidate battery bytes scored by the scanner backend (never fabricated).
    public let candidates: [CandidateBatteryByte]
    /// Optional diagnostic status note surfaced by the scanner backend.
    public let statusMessage: String?

    /// Creates an immutable unknown-HID scan poll result.
    public init(
        isActive: Bool,
        capturedFrameCount: Int,
        candidates: [CandidateBatteryByte],
        statusMessage: String? = nil
    ) {
        self.isActive = isActive
        self.capturedFrameCount = capturedFrameCount
        self.candidates = candidates
        self.statusMessage = statusMessage
    }

    /// Honest empty poll result reporting zero captured frames and zero candidates.
    public static let emptyListening = UnknownScanPollResult(
        isActive: true,
        capturedFrameCount: 0,
        candidates: [],
        statusMessage: nil
    )
}

/// Decoupled `@MainActor` driver bridge injected into `UnknownDeviceScanSheet` so the UI lane
/// compiles and runs cleanly without modifying `BatteryDashboardStore.swift`, while enabling
/// 10-line injection of the real Rust FFI unknown-HID scanner during integration.
@MainActor
public struct UnknownScanDriver {
    /// Starts a 30-second Vendor-Defined HID scan session and returns the initial status.
    public let startScan: @MainActor () async -> UnknownScanPollResult
    /// Polls the active scan session for real captured frame counts and discovered candidates.
    public let pollScan: @MainActor () async -> UnknownScanPollResult
    /// Stops any in-flight scan session cleanly.
    public let stopScan: @MainActor () async -> Void
    /// Persists a user-selected candidate rule to the scanner backend (`custom-profiles.v1.json`).
    public let bindRule: @MainActor (CandidateBatteryByte) async -> Bool
    /// Removes a previously bound rule from the scanner backend.
    public let removeRule: @MainActor (BoundUnknownHIDRule) async -> Bool

    /// Creates a custom `UnknownScanDriver` backed by explicit `@MainActor` async closures.
    public init(
        startScan: @escaping @MainActor () async -> UnknownScanPollResult,
        pollScan: @escaping @MainActor () async -> UnknownScanPollResult,
        stopScan: @escaping @MainActor () async -> Void,
        bindRule: @escaping @MainActor (CandidateBatteryByte) async -> Bool,
        removeRule: @escaping @MainActor (BoundUnknownHIDRule) async -> Bool
    ) {
        self.startScan = startScan
        self.pollScan = pollScan
        self.stopScan = stopScan
        self.bindRule = bindRule
        self.removeRule = removeRule
    }

    /// Safe read-only empty fallback used when no Rust FFI scanner driver is injected.
    ///
    /// Strictly never fabricates random frame counts or injects fake sample candidates.
    public static let unavailableFallback = UnknownScanDriver(
        startScan: { .emptyListening },
        pollScan: { .emptyListening },
        stopScan: {},
        bindRule: { _ in true },
        removeRule: { _ in true }
    )
}

// MARK: - Native System Settings Inline Receiver Scanner Section

/// Native macOS System Settings (`Form(.grouped)`) inline section styled after macOS Bluetooth
/// "Nearby Devices" for scanning unrecognized 2.4GHz Vendor-Defined (`0xFF00..0xFFFF`) HID
/// receivers, selecting human-readable battery percentage candidates, and managing bound rules.
///
/// Bound to `@MainActor` via SwiftUI `View` conformance. Reuses `BatteryDashboardStore` live Rust
/// scanner controls (`startUnknownScan`, `pollUnknownScan`, `stopUnknownScan`,
/// `bindCustomHIDCandidate`, `removeCustomHIDRule`) while keeping `DevicePresentationPreferences`
/// synchronized. Strictly prohibits fabricated frames or demo samples in real hardware mode.
struct ReceiverScannerSettingsSection: View {
    private static let totalScanDuration: TimeInterval = 30.0

    /// Reactive battery dashboard store driving live Rust 2.4GHz HID scanning and rule persistence.
    @Bindable var store: BatteryDashboardStore
    /// Observable presentation preference store synchronizing local `boundHIDRules`.
    @Bindable var preferences: DevicePresentationPreferences
    /// Observable bilingual localization controller driving restart-free UI updates.
    @Bindable var l10n: OmniL10n

    @State private var isScanning = false
    @State private var hasCompletedRealScan = false
    @State private var scanStartDate: Date?
    @State private var capturedFrameCount = 0
    @State private var candidates: [CandidateBatteryByte] = []
    @State private var rawCandidatesByID: [String: UnknownScanByteCandidate] = [:]
    @State private var statusBannerText: String?
    @State private var isStatusBannerError = false
    @State private var bindingCandidateID: String?
    @State private var removingRuleID: String?
    @State private var scanLoopTask: Task<Void, Never>?

    /// Creates the native System Settings inline receiver scanner section.
    ///
    /// - Parameters:
    ///   - store: Reactive battery dashboard store.
    ///   - preferences: Presentation preference store (defaults to `.shared`).
    ///   - l10n: Observable localization controller (defaults to `.shared`).
    init(
        store: BatteryDashboardStore,
        preferences: DevicePresentationPreferences = .shared,
        l10n: OmniL10n = .shared
    ) {
        self.store = store
        self.preferences = preferences
        self.l10n = l10n
    }

    private var displayedBoundRules: [DisplayedBoundReceiverRule] {
        ReceiverScannerHelper.mergedBoundRules(
            rustRules: store.customHIDRules,
            preferenceRules: preferences.boundHIDRules
        )
    }

    var body: some View {
        Section {
            ReceiverScannerControlRow(
                l10n: l10n,
                isScanning: isScanning,
                isShowcasePreview: store.useShowcasePreview,
                scanStartDate: scanStartDate,
                totalScanDuration: Self.totalScanDuration,
                capturedFrameCount: capturedFrameCount,
                onStartScan: startScan,
                onStopScan: { stopScan(markCompleted: true) },
                onLoadShowcaseSamples: loadShowcaseDemoSamples
            )

            if !candidates.isEmpty {
                ReceiverScannerSubheaderRow(
                    title: l10n.text(zh: "发现的候选电量", en: "Discovered Battery Candidates"),
                    count: candidates.count
                )

                ForEach(candidates) { candidate in
                    ReceiverCandidateRow(
                        candidate: candidate,
                        recognizedCatalog: preferences.recognizedHardwareNames,
                        l10n: l10n,
                        isBinding: bindingCandidateID == candidate.id,
                        onBind: { filledLabel in
                            bindCandidate(candidate, filledLabel: filledLabel)
                        }
                    )
                }
            } else if hasCompletedRealScan && !isScanning {
                ReceiverScannerEmptyRow(
                    capturedFrameCount: capturedFrameCount,
                    l10n: l10n
                )
            }

            if !displayedBoundRules.isEmpty {
                ReceiverScannerSubheaderRow(
                    title: l10n.text(zh: "已绑定接收器", en: "Bound Receivers"),
                    count: displayedBoundRules.count
                )

                ForEach(displayedBoundRules) { rule in
                    ReceiverBoundRuleRow(
                        rule: rule,
                        l10n: l10n,
                        isRemoving: removingRuleID == rule.id,
                        onRemove: { removeBoundRule(rule) }
                    )
                }
            }

            if let statusBannerText {
                ReceiverScannerStatusRow(
                    message: statusBannerText,
                    isError: isStatusBannerError
                )
            }
        } header: {
            Text(l10n.text(zh: "未知 2.4GHz 接收器扫描", en: "Unknown 2.4GHz Receiver Scanner"))
        } footer: {
            Text(
                l10n.text(
                    zh: "仅监听 0xFF00–0xFFFF 厂商自定义页，绝不申请输入监控权限。",
                    en: "Listens exclusively on 0xFF00–0xFFFF Vendor-Defined HID pages; never requests Input Monitoring."
                )
            )
        }
        .onAppear {
            _ = store.reloadCustomHIDRules()
        }
        .onDisappear {
            stopScan(markCompleted: false)
        }
        .onChange(of: store.useShowcasePreview) { _, isPreview in
            if !isPreview {
                candidates.removeAll { !$0.isLiveTelemetry }
            }
        }
    }

    // MARK: - Live Store Scan Lifecycle

    private func startScan() {
        stopScan(markCompleted: false)
        statusBannerText = nil
        isStatusBannerError = false
        hasCompletedRealScan = false
        candidates = []
        rawCandidatesByID = [:]
        capturedFrameCount = 0
        scanStartDate = Date()
        isScanning = true

        scanLoopTask = Task { @MainActor in
            let initial = store.startUnknownScan(durationSec: Int(Self.totalScanDuration))
            guard !Task.isCancelled else { return }
            applyStepResponse(initial)

            guard let initial, initial.status == .scanning else {
                isScanning = false
                hasCompletedRealScan = true
                return
            }

            let start = Date()
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed >= Self.totalScanDuration {
                    let finalResp = store.stopUnknownScan()
                    if let finalResp {
                        applyStepResponse(finalResp)
                    }
                    isScanning = false
                    hasCompletedRealScan = true
                    break
                }

                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { break }

                let poll = store.pollUnknownScan()
                guard !Task.isCancelled else { break }
                applyStepResponse(poll)

                if poll?.status != .scanning {
                    isScanning = false
                    hasCompletedRealScan = true
                    break
                }
            }
        }
    }

    private func stopScan(markCompleted: Bool) {
        let wasScanning = isScanning
        scanLoopTask?.cancel()
        scanLoopTask = nil
        isScanning = false
        if wasScanning {
            if markCompleted {
                hasCompletedRealScan = true
            }
            if let finalResp = store.stopUnknownScan() {
                applyStepResponse(finalResp)
            }
        }
    }

    private func applyStepResponse(_ response: UnknownScanStepResponse?) {
        guard let response else {
            capturedFrameCount = 0
            candidates = []
            rawCandidatesByID = [:]
            return
        }
        capturedFrameCount = Int(response.capturedFrames)
        var rawMap: [String: UnknownScanByteCandidate] = [:]
        rawMap.reserveCapacity(response.byteCandidates.count)
        let mapped = response.byteCandidates.map { item -> CandidateBatteryByte in
            rawMap[item.id] = item
            return ReceiverScannerHelper.mapByteCandidate(item)
        }
        rawCandidatesByID = rawMap
        candidates = mapped

        if let err = response.error, !err.isEmpty {
            isStatusBannerError = true
            statusBannerText = err
        }
    }

    private func bindCandidate(_ candidate: CandidateBatteryByte, filledLabel: String) {
        guard bindingCandidateID == nil else { return }
        bindingCandidateID = candidate.id
        let trimmedLabel = filledLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLabel = trimmedLabel.isEmpty ? candidate.deviceLabel : trimmedLabel

        Task { @MainActor in
            defer { bindingCandidateID = nil }

            if let raw = rawCandidatesByID[candidate.id] {
                let resp = store.bindCustomHIDCandidate(raw, deviceLabel: effectiveLabel)
                guard let resp, resp.status != .error else {
                    isStatusBannerError = true
                    statusBannerText = resp?.error ?? l10n.text(
                        zh: "绑定「\(effectiveLabel)」失败，请重试",
                        en: "Failed to bind “\(effectiveLabel)”. Please retry."
                    )
                    return
                }
                preferences.saveBoundHIDRule(candidate.toBoundRule(deviceLabelOverride: effectiveLabel))
                stopScan(markCompleted: false)
                isStatusBannerError = false
                statusBannerText = l10n.text(
                    zh: "已绑定「\(effectiveLabel)」(Offset #\(candidate.byteOffset) · \(candidate.interpretedPct)%)",
                    en: "Bound “\(effectiveLabel)” (Offset #\(candidate.byteOffset) · \(candidate.interpretedPct)%)"
                )
                await store.refreshNow(userInitiated: false)
                return
            }

            if !candidate.isLiveTelemetry {
                guard store.useShowcasePreview else {
                    candidates.removeAll { !$0.isLiveTelemetry }
                    return
                }
                preferences.saveBoundHIDRule(candidate.toBoundRule(deviceLabelOverride: effectiveLabel))
                isStatusBannerError = false
                statusBannerText = l10n.text(
                    zh: "已保存预览绑定「\(effectiveLabel)」(\(candidate.interpretedPct)%)",
                    en: "Saved preview binding for “\(effectiveLabel)” (\(candidate.interpretedPct)%)"
                )
                return
            }

            guard let (vid, pid) = ReceiverScannerHelper.parseVidPidHex(candidate.vidPidHex),
                  let usagePage = ReceiverScannerHelper.parseHexUInt16(candidate.usagePageHex),
                  let reportId = ReceiverScannerHelper.parseHexUInt8(candidate.reportIdHex)
            else {
                isStatusBannerError = true
                statusBannerText = l10n.text(
                    zh: "无法解析「\(effectiveLabel)」的 HID 描述符",
                    en: "Unable to parse HID descriptor for “\(effectiveLabel)”"
                )
                return
            }

            let usageVal = candidate.usageHex.flatMap(ReceiverScannerHelper.parseHexUInt16)
            let isInput = (candidate.reportKind ?? "input").lowercased() != "feature"
            let profile = CustomHIDProfile(
                usagePage: usagePage,
                usage: (usageVal == 0) ? nil : usageVal,
                reportKind: isInput ? "input" : "feature",
                reportId: reportId,
                readLength: candidate.readLength ?? max(candidate.frameBytes.count, candidate.byteOffset + 1),
                trigger: isInput ? Array(repeating: 0, count: 17) : nil,
                byteOffset: candidate.byteOffset
            )
            let resp = store.bindCustomHIDRule(
                vendorID: vid,
                productID: pid,
                deviceLabel: effectiveLabel,
                profile: profile
            )
            guard let resp, resp.status != .error else {
                isStatusBannerError = true
                statusBannerText = resp?.error ?? l10n.text(
                    zh: "绑定「\(effectiveLabel)」失败，请重试",
                    en: "Failed to bind “\(effectiveLabel)”. Please retry."
                )
                return
            }
            preferences.saveBoundHIDRule(candidate.toBoundRule(deviceLabelOverride: effectiveLabel))
            stopScan(markCompleted: false)
            isStatusBannerError = false
            statusBannerText = l10n.text(
                zh: "已绑定「\(effectiveLabel)」(Offset #\(candidate.byteOffset) · \(candidate.interpretedPct)%)",
                en: "Bound “\(effectiveLabel)” (Offset #\(candidate.byteOffset) · \(candidate.interpretedPct)%)"
            )
            await store.refreshNow(userInitiated: false)
        }
    }

    private func removeBoundRule(_ rule: DisplayedBoundReceiverRule) {
        guard removingRuleID == nil else { return }
        removingRuleID = rule.id

        Task { @MainActor in
            defer { removingRuleID = nil }

            if rule.rustRuleID != nil {
                let resp = store.removeCustomHIDRule(
                    ruleID: rule.rustRuleID,
                    vendorID: rule.vendorID,
                    productID: rule.productID
                )
                guard let resp, resp.status != .error else {
                    isStatusBannerError = true
                    statusBannerText = resp?.error ?? l10n.text(
                        zh: "移除「\(rule.deviceLabel)」失败，请重试",
                        en: "Failed to remove “\(rule.deviceLabel)”. Please retry."
                    )
                    return
                }
                for prefID in rule.preferenceRuleIDs {
                    preferences.removeBoundHIDRule(id: prefID)
                }
                isStatusBannerError = false
                statusBannerText = l10n.text(
                    zh: "已移除「\(rule.deviceLabel)」",
                    en: "Removed “\(rule.deviceLabel)”"
                )
                await store.refreshNow(userInitiated: false)
                return
            }

            for prefID in rule.preferenceRuleIDs {
                preferences.removeBoundHIDRule(id: prefID)
            }
            isStatusBannerError = false
            statusBannerText = l10n.text(
                zh: "已移除「\(rule.deviceLabel)」",
                en: "Removed “\(rule.deviceLabel)”"
            )
        }
    }

    /// Loads illustrative demo candidates **strictly** when `store.useShowcasePreview == true`.
    private func loadShowcaseDemoSamples() {
        guard store.useShowcasePreview else { return }
        statusBannerText = nil
        isStatusBannerError = false
        rawCandidatesByID = [:]
        candidates = ReceiverScannerHelper.showcaseDemoCandidates(l10n: l10n)
    }
}

// MARK: - Backward-Compatible Thin Sheet Wrapper

/// Thin native macOS grouped-form sheet wrapper preserving the legacy `UnknownDeviceScanSheet`
/// signature for cross-lane compatibility while presenting the same restrained Bluetooth
/// "Nearby Devices" scanner experience without oversized rings or promotional badges.
///
/// Bound to `@MainActor` via SwiftUI `View` conformance. Never fabricates frame counts or inserts
/// hardcoded sample candidates during real hardware scans; demo samples are strictly restricted to
/// `isShowcasePreview == true`.
struct UnknownDeviceScanSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Observable preference store persisting locally bound unknown-HID byte rules.
    @Bindable var preferences: DevicePresentationPreferences
    /// Observable bilingual localization controller.
    @Bindable var l10n: OmniL10n
    /// `true` only when the parent dashboard is in Apple HIG Showcase Preview mode.
    let isShowcasePreview: Bool
    /// Injected real or fallback scanner driver.
    let driver: UnknownScanDriver

    private static let totalScanDuration: TimeInterval = 30.0

    @State private var isScanning = false
    @State private var hasCompletedRealScan = false
    @State private var scanStartDate: Date?
    @State private var capturedFrameCount = 0
    @State private var candidates: [CandidateBatteryByte] = []
    @State private var statusBannerText: String?
    @State private var isStatusBannerError = false
    @State private var bindingCandidateID: String?
    @State private var removingRuleID: String?
    @State private var scanLoopTask: Task<Void, Never>?
    @State private var stopScanTask: Task<Void, Never>?

    /// Creates the unknown 2.4GHz HID scanner sheet.
    ///
    /// - Parameters:
    ///   - preferences: Presentation preference store for persisting bound rules.
    ///   - l10n: Observable localization controller (defaults to `.shared`).
    ///   - isShowcasePreview: Enables manual demo sample loading only in Showcase Preview mode.
    ///   - driver: Injected `UnknownScanDriver` (defaults to `.unavailableFallback`).
    init(
        preferences: DevicePresentationPreferences = .shared,
        l10n: OmniL10n = .shared,
        isShowcasePreview: Bool = false,
        driver: UnknownScanDriver = .unavailableFallback
    ) {
        self.preferences = preferences
        self.l10n = l10n
        self.isShowcasePreview = isShowcasePreview
        self.driver = driver
    }

    private var displayedBoundRules: [DisplayedBoundReceiverRule] {
        ReceiverScannerHelper.mergedBoundRules(
            rustRules: [],
            preferenceRules: preferences.boundHIDRules
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ReceiverScannerControlRow(
                        l10n: l10n,
                        isScanning: isScanning,
                        isShowcasePreview: isShowcasePreview,
                        scanStartDate: scanStartDate,
                        totalScanDuration: Self.totalScanDuration,
                        capturedFrameCount: capturedFrameCount,
                        onStartScan: startScan,
                        onStopScan: { stopScan(markCompleted: true) },
                        onLoadShowcaseSamples: loadShowcaseDemoSamples
                    )

                    if !candidates.isEmpty {
                        ReceiverScannerSubheaderRow(
                            title: l10n.text(zh: "发现的候选电量", en: "Discovered Battery Candidates"),
                            count: candidates.count
                        )

                        ForEach(candidates) { candidate in
                            ReceiverCandidateRow(
                                candidate: candidate,
                                recognizedCatalog: preferences.recognizedHardwareNames,
                                l10n: l10n,
                                isBinding: bindingCandidateID == candidate.id,
                                onBind: { filledLabel in
                                    bindCandidate(candidate, filledLabel: filledLabel)
                                }
                            )
                        }
                    } else if hasCompletedRealScan && !isScanning {
                        ReceiverScannerEmptyRow(
                            capturedFrameCount: capturedFrameCount,
                            l10n: l10n
                        )
                    }

                    if !displayedBoundRules.isEmpty {
                        ReceiverScannerSubheaderRow(
                            title: l10n.text(zh: "已绑定接收器", en: "Bound Receivers"),
                            count: displayedBoundRules.count
                        )

                        ForEach(displayedBoundRules) { rule in
                            ReceiverBoundRuleRow(
                                rule: rule,
                                l10n: l10n,
                                isRemoving: removingRuleID == rule.id,
                                onRemove: { removeBoundRule(rule) }
                            )
                        }
                    }

                    if let statusBannerText {
                        ReceiverScannerStatusRow(
                            message: statusBannerText,
                            isError: isStatusBannerError
                        )
                    }
                } header: {
                    Text(l10n.text(zh: "未知 2.4GHz 接收器扫描", en: "Unknown 2.4GHz Receiver Scanner"))
                } footer: {
                    Text(
                        l10n.text(
                            zh: "仅监听 0xFF00–0xFFFF 厂商自定义页，绝不申请输入监控权限。",
                            en: "Listens exclusively on 0xFF00–0xFFFF Vendor-Defined HID pages; never requests Input Monitoring."
                        )
                    )
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button(l10n.text(zh: "关闭", en: "Close")) {
                    stopScan(markCompleted: false)
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 480, height: 400)
        .onDisappear {
            stopScan(markCompleted: false)
        }
        .onChange(of: isShowcasePreview) { _, isPreview in
            if !isPreview {
                candidates.removeAll { !$0.isLiveTelemetry }
            }
        }
    }

    // MARK: - Driver-Backed Scan Lifecycle

    private func startScan() {
        stopScan(markCompleted: false)
        statusBannerText = nil
        isStatusBannerError = false
        hasCompletedRealScan = false
        candidates = []
        capturedFrameCount = 0
        scanStartDate = Date()
        isScanning = true

        scanLoopTask = Task { @MainActor in
            if let pendingStop = stopScanTask {
                await pendingStop.value
                stopScanTask = nil
            }
            guard !Task.isCancelled else { return }

            let initial = await driver.startScan()
            guard !Task.isCancelled else { return }
            applyPollResult(initial)
            if !initial.isActive {
                isScanning = false
                hasCompletedRealScan = true
                return
            }

            let start = Date()
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed >= Self.totalScanDuration {
                    await driver.stopScan()
                    isScanning = false
                    hasCompletedRealScan = true
                    break
                }

                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { break }

                let poll = await driver.pollScan()
                guard !Task.isCancelled else { break }
                applyPollResult(poll)

                if !poll.isActive {
                    isScanning = false
                    hasCompletedRealScan = true
                    break
                }
            }
        }
    }

    private func stopScan(markCompleted: Bool) {
        let wasScanning = isScanning
        scanLoopTask?.cancel()
        scanLoopTask = nil
        isScanning = false
        if wasScanning {
            if markCompleted {
                hasCompletedRealScan = true
            }
            let stopClosure = driver.stopScan
            let previousStop = stopScanTask
            stopScanTask = Task { @MainActor in
                await previousStop?.value
                await stopClosure()
            }
        }
    }

    private func applyPollResult(_ result: UnknownScanPollResult) {
        capturedFrameCount = max(0, result.capturedFrameCount)
        candidates = result.candidates
        if let msg = result.statusMessage, !msg.isEmpty {
            isStatusBannerError = true
            statusBannerText = msg
        }
    }

    private func bindCandidate(_ candidate: CandidateBatteryByte, filledLabel: String) {
        guard bindingCandidateID == nil else { return }
        bindingCandidateID = candidate.id
        let trimmedLabel = filledLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLabel = trimmedLabel.isEmpty ? candidate.deviceLabel : trimmedLabel
        let namedCandidate = candidate.withDeviceLabel(effectiveLabel)

        Task { @MainActor in
            defer { bindingCandidateID = nil }

            if !namedCandidate.isLiveTelemetry {
                guard isShowcasePreview else {
                    candidates.removeAll { !$0.isLiveTelemetry }
                    return
                }
                preferences.saveBoundHIDRule(namedCandidate.toBoundRule())
                isStatusBannerError = false
                statusBannerText = l10n.text(
                    zh: "已保存预览绑定「\(effectiveLabel)」(\(namedCandidate.interpretedPct)%)",
                    en: "Saved preview binding for “\(effectiveLabel)” (\(namedCandidate.interpretedPct)%)"
                )
                return
            }

            let bound = await driver.bindRule(namedCandidate)
            guard bound else {
                isStatusBannerError = true
                statusBannerText = l10n.text(
                    zh: "绑定「\(effectiveLabel)」失败，请重试",
                    en: "Failed to bind “\(effectiveLabel)”. Please retry."
                )
                return
            }
            preferences.saveBoundHIDRule(namedCandidate.toBoundRule())
            stopScan(markCompleted: false)
            isStatusBannerError = false
            statusBannerText = l10n.text(
                zh: "已绑定「\(effectiveLabel)」(Offset #\(namedCandidate.byteOffset) · \(namedCandidate.interpretedPct)%)",
                en: "Bound “\(effectiveLabel)” (Offset #\(namedCandidate.byteOffset) · \(namedCandidate.interpretedPct)%)"
            )
        }
    }

    private func removeBoundRule(_ rule: DisplayedBoundReceiverRule) {
        guard removingRuleID == nil else { return }
        removingRuleID = rule.id

        Task { @MainActor in
            defer { removingRuleID = nil }
            if let existing = preferences.boundHIDRules.first(where: { rule.preferenceRuleIDs.contains($0.id) }) {
                _ = await driver.removeRule(existing)
            }
            for prefID in rule.preferenceRuleIDs {
                preferences.removeBoundHIDRule(id: prefID)
            }
            isStatusBannerError = false
            statusBannerText = l10n.text(
                zh: "已移除「\(rule.deviceLabel)」",
                en: "Removed “\(rule.deviceLabel)”"
            )
        }
    }

    /// Loads illustrative demo candidates **strictly** when `isShowcasePreview == true`.
    private func loadShowcaseDemoSamples() {
        guard isShowcasePreview else { return }
        statusBannerText = nil
        isStatusBannerError = false
        candidates = ReceiverScannerHelper.showcaseDemoCandidates(l10n: l10n)
    }
}

// MARK: - Shared Native Grouped Settings Rows

/// Deduplicated display model merging persisted Rust `CustomHIDRule` entries with local
/// `DevicePresentationPreferences.boundHIDRules` records.
private struct DisplayedBoundReceiverRule: Identifiable, Equatable, Sendable {
    /// Stable deduplication key (canonical uppercase `0xVID:0xPID` or rule ID fallback).
    let id: String
    /// User-visible peripheral label.
    let deviceLabel: String
    /// Canonical `0xVID:0xPID` string.
    let vidPidHex: String
    /// Vendor-Defined Usage Page string (e.g. `0xFF01`).
    let usagePageHex: String
    /// HID Report ID in hexadecimal (e.g. `0x06`).
    let reportIdHex: String
    /// Zero-based payload byte offset holding battery percentage.
    let byteOffset: Int
    /// Optional battery percentage recorded at bind time from local preferences.
    let confirmedPercentage: UInt8?
    /// Canonical Rust rule identifier (`hid:vid:pid`) when backed by `custom-profiles.v1.json`.
    let rustRuleID: String?
    /// Parsed USB Vendor ID, when available.
    let vendorID: UInt16?
    /// Parsed USB Product ID, when available.
    let productID: UInt16?
    /// Matching local `DevicePresentationPreferences.boundHIDRules` identifiers to remove in sync.
    let preferenceRuleIDs: [String]
    /// Inferred hardware category used for the row's SF Symbol icon.
    let category: DeviceCategory
}

/// Top `LabeledContent` scan control row matching macOS System Settings Bluetooth "Nearby Devices".
private struct ReceiverScannerControlRow: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Observable bilingual localization controller.
    @Bindable var l10n: OmniL10n
    /// Indicates whether a 30-second Vendor-Defined HID scan is currently running.
    let isScanning: Bool
    /// Enables the lightweight demo candidate trigger strictly in Showcase Preview mode.
    let isShowcasePreview: Bool
    /// Timestamp when the active scan started (`nil` when idle).
    let scanStartDate: Date?
    /// Total scan countdown duration in seconds.
    let totalScanDuration: TimeInterval
    /// Exact count of real Vendor-Defined HID frames captured in the current session.
    let capturedFrameCount: Int
    /// Action invoked when the user clicks "Scan Receivers…".
    let onStartScan: () -> Void
    /// Action invoked when the user clicks "Stop".
    let onStopScan: () -> Void
    /// Action invoked in Showcase Preview mode to load illustrative sample candidates.
    let onLoadShowcaseSamples: () -> Void

    private var secondaryForeground: Color {
        colorSchemeContrast == .increased ? Color.primary.opacity(0.84) : Color.secondary
    }

    var body: some View {
        LabeledContent {
            if isScanning {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)

                    TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
                        let wholeSeconds = remainingWholeSeconds(at: timeline.date)
                        Text(
                            l10n.text(
                                zh: "\(wholeSeconds)s · \(capturedFrameCount) 帧",
                                en: "\(wholeSeconds)s · \(capturedFrameCount) \(capturedFrameCount == 1 ? "frame" : "frames")"
                            )
                        )
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(secondaryForeground)
                        .accessibilityLabel(
                            l10n.text(
                                zh: "正在扫描，剩余 \(wholeSeconds) 秒，已捕获 \(capturedFrameCount) 帧",
                                en: "Scanning, \(wholeSeconds) seconds remaining, \(capturedFrameCount) frames captured"
                            )
                        )
                    }

                    Button(l10n.text(zh: "停止", en: "Stop"), action: onStopScan)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 6) {
                    if isShowcasePreview {
                        Button(l10n.text(zh: "加载演示候选", en: "Load Demo"), action: onLoadShowcaseSamples)
                            .controlSize(.small)
                            .help(
                                l10n.text(
                                    zh: "仅在预览模式下可用：载入示例候选以检查绑定与原始报文折叠",
                                    en: "Showcase Preview only: load sample candidates to inspect binding and raw hex disclosure"
                                )
                            )
                    }

                    Button(l10n.text(zh: "扫描接收器…", en: "Scan Receivers…"), action: onStartScan)
                        .controlSize(.small)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.text(zh: "附近未识别 2.4G 接收器", en: "Nearby Unrecognized 2.4G Receivers"))
                Text(
                    l10n.text(
                        zh: "在 30 秒扫描期内拨动一次未识别 2.4G 外设电源开关",
                        en: "Toggle an unrecognized 2.4G peripheral's power switch during the 30s scan"
                    )
                )
                .font(.caption)
                .foregroundStyle(secondaryForeground)
            }
        }
    }

    private func remainingWholeSeconds(at date: Date) -> Int {
        guard isScanning, let start = scanStartDate else {
            return Int(totalScanDuration)
        }
        let remaining = max(0, totalScanDuration - date.timeIntervalSince(start))
        return Int(ceil(remaining))
    }
}

/// Compact inline subheader separating candidate results and bound receiver rules inside a Section.
private struct ReceiverScannerSubheaderRow: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Localized subheader title.
    let title: String
    /// Item count displayed in rounded monospaced digits.
    let count: Int

    private var secondaryForeground: Color {
        colorSchemeContrast == .increased ? Color.primary.opacity(0.84) : Color.secondary
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(secondaryForeground)
            Spacer()
            Text("\(count)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryForeground)
        }
    }
}

/// Native macOS settings row presenting a discovered candidate battery percentage with an
/// auto-recognized, pre-filled editable device name input field, right-side percentage + "Bind"
/// action, and collapsed-by-default raw hex disclosure.
private struct ReceiverCandidateRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Candidate battery byte telemetry entry.
    let candidate: CandidateBatteryByte
    /// Cross-transport `"0xVID:0xPID"` model catalog for auto-recognizing paired 2.4GHz peripherals.
    let recognizedCatalog: [String: String]
    /// Observable bilingual localization controller.
    @Bindable var l10n: OmniL10n
    /// Disables the Bind button while persistence is in flight.
    let isBinding: Bool
    /// Invoked with the filled device name when the user confirms binding this candidate percentage.
    let onBind: (String) -> Void

    @State private var draftDeviceLabel = ""
    @State private var hasManualEdit = false
    @State private var isRawHexExpanded = false
    @FocusState private var isNameFieldFocused: Bool

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var secondaryForeground: Color {
        isHighContrast ? Color.primary.opacity(0.84) : Color.secondary
    }

    private var autoRecognizedLabel: String {
        guard candidate.isLiveTelemetry else { return candidate.deviceLabel }
        return DeviceNameRecognizer.recognizeScannerCandidateName(
            rawProductName: candidate.deviceLabel,
            vidPidHex: candidate.vidPidHex,
            category: candidate.category,
            recognizedCatalog: recognizedCatalog,
            language: l10n.resolved
        )
    }

    private var canRefillRecognizedLabel: Bool {
        draftDeviceLabel.trimmingCharacters(in: .whitespacesAndNewlines) != autoRecognizedLabel
    }

    private var wasUpgradedFromRawDescriptor: Bool {
        autoRecognizedLabel != candidate.deviceLabel
    }

    private var effectiveCategory: DeviceCategory {
        let label = draftDeviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty {
            let inferred = ReceiverScannerHelper.inferCategory(from: label)
            if inferred != .mouse || label.lowercased().contains("mouse") || label.contains("鼠标") {
                return inferred
            }
        }
        return candidate.category
    }

    var body: some View {
        let fieldShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: AppleDesignTokens.symbolName(for: effectiveCategory))
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isHighContrast ? Color.primary : Color.secondary)
                    .frame(width: 22, alignment: .center)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        TextField(autoRecognizedLabel, text: $draftDeviceLabel)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium))
                            .focused($isNameFieldFocused)
                            .onChange(of: draftDeviceLabel) { _, newValue in
                                if newValue != autoRecognizedLabel {
                                    hasManualEdit = true
                                }
                            }
                            .onSubmit {
                                commitBind()
                            }
                            .accessibilityLabel(
                                l10n.text(
                                    zh: "绑定设备名称（已自动识别填写）",
                                    en: "Bound Device Name (Auto-filled)"
                                )
                            )
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background {
                                if reduceTransparency {
                                    fieldShape.fill(Color(nsColor: .textBackgroundColor))
                                } else {
                                    fieldShape.fill(
                                        Color(nsColor: .textBackgroundColor)
                                            .opacity(colorScheme == .dark ? 0.55 : 0.78)
                                    )
                                }
                            }
                            .overlay {
                                fieldShape.strokeBorder(
                                    isNameFieldFocused
                                        ? Color.accentColor.opacity(isHighContrast ? 0.95 : 0.72)
                                        : Color.primary.opacity(isHighContrast ? 0.34 : (colorScheme == .dark ? 0.20 : 0.14)),
                                    lineWidth: isNameFieldFocused ? 1.2 : 0.5
                                )
                            }

                        if canRefillRecognizedLabel {
                            Button {
                                hasManualEdit = false
                                draftDeviceLabel = autoRecognizedLabel
                            } label: {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help(
                                l10n.text(
                                    zh: "自动识别并填入「\(autoRecognizedLabel)」",
                                    en: "Auto-Fill “\(autoRecognizedLabel)”"
                                )
                            )
                            .accessibilityLabel(
                                l10n.text(zh: "自动识别设备名", en: "Auto-Fill Device Name")
                            )
                        }

                        if !candidate.isLiveTelemetry {
                            Text(l10n.text(zh: "预览样本", en: "Demo"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(secondaryForeground)
                        }
                    }

                    HStack(spacing: 6) {
                        Text("\(candidate.vidPidHex) · Report \(candidate.reportIdHex) · Offset #\(candidate.byteOffset)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(secondaryForeground)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if wasUpgradedFromRawDescriptor && !canRefillRecognizedLabel {
                            Text(l10n.text(zh: "已自动识别", en: "Auto-filled"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .help(
                                    l10n.text(
                                        zh: "原始 USB 描述符：\(candidate.deviceLabel)",
                                        en: "Raw USB descriptor: \(candidate.deviceLabel)"
                                    )
                                )
                        }
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2.5) {
                    Text("\(candidate.interpretedPct)%")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    AppleBatteryCapsuleBar(
                        percentage: candidate.interpretedPct,
                        tint: Color(nsColor: .systemGreen),
                        height: 4
                    )
                    .frame(width: 44)
                }

                Button(l10n.text(zh: "绑定", en: "Bind"), action: commitBind)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isBinding)
            }

            DisclosureGroup(isExpanded: $isRawHexExpanded) {
                rawHexPayloadView
                    .padding(.top, 4)
            } label: {
                Text(l10n.text(zh: "查看原始报文", en: "Raw Hex"))
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryForeground)
            }
            .padding(.leading, 32)
        }
        .padding(.vertical, 2)
        .onAppear {
            if draftDeviceLabel.isEmpty {
                draftDeviceLabel = autoRecognizedLabel
            }
        }
        .onChange(of: autoRecognizedLabel) { _, updated in
            if !hasManualEdit {
                draftDeviceLabel = updated
            }
        }
    }

    private func commitBind() {
        let trimmed = draftDeviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        onBind(trimmed.isEmpty ? autoRecognizedLabel : trimmed)
    }

    private var rawHexPayloadView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("UsagePage \(candidate.usagePageHex)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(secondaryForeground)

                if let kind = candidate.reportKind, !kind.isEmpty {
                    Text(kind.uppercased())
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(secondaryForeground)
                }

                Text("\(candidate.rawByteHex) → \(candidate.interpretedPct)%")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.primary)

                Spacer(minLength: 4)

                if let mv = candidate.voltageMv {
                    Text("\(mv) mV")
                        .font(.system(size: 10, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(secondaryForeground)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(candidate.frameBytes.enumerated()), id: \.offset) { offset, byte in
                        let isTarget = offset == candidate.byteOffset
                        Text(String(format: "%02X", byte))
                            .font(.system(size: 10, weight: isTarget ? .bold : .regular, design: .monospaced))
                            .foregroundStyle(isTarget ? Color.white : secondaryForeground)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 2)
                            .background {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(byteChipFill(isTarget: isTarget))
                            }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(rawHexContainerFill)
        }
        .overlay {
            if isHighContrast || reduceTransparency {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(isHighContrast ? 0.34 : 0.14),
                        lineWidth: isHighContrast ? 1.0 : 0.5
                    )
            }
        }
    }

    private var rawHexContainerFill: Color {
        if reduceTransparency {
            return Color(nsColor: .controlBackgroundColor)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035)
    }

    private func byteChipFill(isTarget: Bool) -> Color {
        if isTarget {
            return Color.accentColor
        }
        if reduceTransparency {
            return Color(nsColor: .windowBackgroundColor)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06)
    }
}

/// Native macOS settings row displaying a bound custom 2.4GHz HID receiver with a "Remove" button.
private struct ReceiverBoundRuleRow: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Deduplicated bound receiver rule metadata.
    let rule: DisplayedBoundReceiverRule
    /// Observable bilingual localization controller.
    @Bindable var l10n: OmniL10n
    /// Disables the Remove button while persistence is in flight.
    let isRemoving: Bool
    /// Invoked when the user clicks "Remove".
    let onRemove: () -> Void

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var secondaryForeground: Color {
        isHighContrast ? Color.primary.opacity(0.84) : Color.secondary
    }

    private var metadataLine: String {
        if let pct = rule.confirmedPercentage {
            return "\(rule.vidPidHex) · Report \(rule.reportIdHex) · Offset #\(rule.byteOffset) · \(pct)%"
        }
        return "\(rule.vidPidHex) · Report \(rule.reportIdHex) · Offset #\(rule.byteOffset)"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: AppleDesignTokens.symbolName(for: rule.category))
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isHighContrast ? Color.primary : Color.secondary)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.deviceLabel)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)

                Text(metadataLine)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(secondaryForeground)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button(l10n.text(zh: "移除", en: "Remove"), action: onRemove)
                .controlSize(.small)
                .disabled(isRemoving)
        }
        .padding(.vertical, 1)
    }
}

/// Honest inline empty state rendered when a real hardware scan completes with zero candidates.
private struct ReceiverScannerEmptyRow: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Exact number of real frames observed during the completed scan.
    let capturedFrameCount: Int
    /// Observable bilingual localization controller.
    @Bindable var l10n: OmniL10n

    private var secondaryForeground: Color {
        colorSchemeContrast == .increased ? Color.primary.opacity(0.84) : Color.secondary
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(secondaryForeground)
                .padding(.top, 1)

            Text(
                l10n.text(
                    zh: "本次共采集 \(capturedFrameCount) 帧，未发现电量特征字节。外设可能未在扫描期唤醒，或接收器固件不支持厂商 HID 电量上报。",
                    en: "Captured \(capturedFrameCount) frames with no battery byte detected. The peripheral may not have woken during the scan, or this receiver firmware does not expose vendor HID battery telemetry."
                )
            )
            .font(.caption)
            .foregroundStyle(secondaryForeground)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}

/// Concise inline feedback line surfaced after binding, removing, or encountering a scanner error.
private struct ReceiverScannerStatusRow: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Localized feedback text.
    let message: String
    /// `true` when reporting an error or validation refusal; `false` for confirmation feedback.
    let isError: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(nsColor: isError ? .systemOrange : .systemGreen))

            Text(message)
                .font(.caption)
                .foregroundStyle(colorSchemeContrast == .increased ? Color.primary : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Pure Mapping, Deduplication & Preview Helpers

/// Stateless, `Sendable` helpers mapping Rust scanner responses, deduplicating bound rules,
/// and generating strictly gated Showcase Preview demo candidates.
private enum ReceiverScannerHelper: Sendable {
    /// Converts a live Rust `UnknownScanByteCandidate` into a UI `CandidateBatteryByte`.
    static func mapByteCandidate(_ item: UnknownScanByteCandidate) -> CandidateBatteryByte {
        let bytes = parseSampleHexBytes(item.sampleHex)
        let confidence = item.changedFromBaseline
            ? min(0.98, 0.88 + Double(min(item.observationCount, 5)) * 0.02)
            : min(0.84, 0.68 + Double(min(item.observationCount, 5)) * 0.03)
        return CandidateBatteryByte(
            id: item.id,
            deviceLabel: item.productName,
            vidPidHex: "\(item.vendorHex):\(item.productHex)",
            usagePageHex: String(format: "0x%04X", item.usagePage),
            usageHex: item.usage == 0 ? nil : String(format: "0x%04X", item.usage),
            reportIdHex: String(format: "0x%02X", item.reportId),
            reportKind: item.reportKind,
            readLength: item.readLength,
            byteOffset: item.byteOffset,
            interpretedPct: item.percent,
            voltageMv: nil,
            confidence: confidence,
            frameBytes: bytes.isEmpty ? [item.reportId, item.rawValue] : bytes,
            isLiveTelemetry: true,
            category: inferCategory(from: item.productName)
        )
    }

    /// Merges and deduplicates persisted Rust `CustomHIDRule` entries with local
    /// `BoundUnknownHIDRule` entries by canonical uppercase `0xVID:0xPID`.
    static func mergedBoundRules(
        rustRules: [CustomHIDRule],
        preferenceRules: [BoundUnknownHIDRule]
    ) -> [DisplayedBoundReceiverRule] {
        var result: [DisplayedBoundReceiverRule] = []
        var coveredVidPids = Set<String>()

        for rustRule in rustRules {
            let vidPid = "\(rustRule.vendorHex):\(rustRule.productHex)"
            let key = vidPid.uppercased()
            coveredVidPids.insert(key)

            let matchingPrefs = preferenceRules.filter { $0.vidPidHex.uppercased() == key }
            result.append(
                DisplayedBoundReceiverRule(
                    id: key,
                    deviceLabel: rustRule.deviceLabel,
                    vidPidHex: vidPid,
                    usagePageHex: String(format: "0x%04X", rustRule.profile.usagePage),
                    reportIdHex: String(format: "0x%02X", rustRule.profile.reportId),
                    byteOffset: rustRule.profile.byteOffset,
                    confirmedPercentage: matchingPrefs.first?.confirmedPercentage,
                    rustRuleID: rustRule.id,
                    vendorID: rustRule.vendorId,
                    productID: rustRule.productId,
                    preferenceRuleIDs: matchingPrefs.map(\.id),
                    category: inferCategory(from: rustRule.deviceLabel)
                )
            )
        }

        for prefRule in preferenceRules {
            let key = prefRule.vidPidHex.uppercased()
            guard !coveredVidPids.contains(key) else { continue }
            coveredVidPids.insert(key)

            let matchingPrefs = preferenceRules.filter { $0.vidPidHex.uppercased() == key }
            let parsed = parseVidPidHex(prefRule.vidPidHex)
            result.append(
                DisplayedBoundReceiverRule(
                    id: key.isEmpty ? prefRule.id : key,
                    deviceLabel: prefRule.deviceLabel,
                    vidPidHex: prefRule.vidPidHex,
                    usagePageHex: prefRule.usagePageHex,
                    reportIdHex: prefRule.reportIdHex,
                    byteOffset: prefRule.byteOffset,
                    confirmedPercentage: prefRule.confirmedPercentage,
                    rustRuleID: nil,
                    vendorID: parsed?.0,
                    productID: parsed?.1,
                    preferenceRuleIDs: matchingPrefs.map(\.id),
                    category: inferCategory(from: prefRule.deviceLabel)
                )
            )
        }

        return result
    }

    /// Parses a whitespace-delimited hexadecimal byte dump into `[UInt8]`.
    static func parseSampleHexBytes(_ hex: String) -> [UInt8] {
        hex.split(whereSeparator: \.isWhitespace).compactMap { token in
            let cleaned = (token.hasPrefix("0x") || token.hasPrefix("0X"))
                ? String(token.dropFirst(2))
                : String(token)
            return UInt8(cleaned, radix: 16)
        }
    }

    /// Parses a canonical `"0xVID:0xPID"` string into `(UInt16, UInt16)`.
    static func parseVidPidHex(_ raw: String) -> (UInt16, UInt16)? {
        let parts = raw.split(separator: ":")
        guard parts.count == 2,
              let vid = parseHexUInt16(String(parts[0])),
              let pid = parseHexUInt16(String(parts[1]))
        else {
            return nil
        }
        return (vid, pid)
    }

    /// Parses a hexadecimal `UInt16` token with optional `0x` prefix.
    static func parseHexUInt16(_ raw: String) -> UInt16? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = (trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X"))
            ? String(trimmed.dropFirst(2))
            : trimmed
        return UInt16(stripped, radix: 16)
    }

    /// Parses a hexadecimal `UInt8` token with optional `0x` prefix.
    static func parseHexUInt8(_ raw: String) -> UInt8? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = (trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X"))
            ? String(trimmed.dropFirst(2))
            : trimmed
        return UInt8(stripped, radix: 16)
    }

    /// Infers a matching `DeviceCategory` SF Symbol classification from a USB product name.
    static func inferCategory(from productName: String) -> DeviceCategory {
        let lower = productName.lowercased()
        if lower.contains("keyboard") || lower.contains("kbd") || lower.contains("键盘") {
            return .keyboard
        }
        if lower.contains("headset") || lower.contains("headphone") || lower.contains("耳机") {
            return .headset
        }
        if lower.contains("controller") || lower.contains("gamepad") || lower.contains("手柄") {
            return .controller
        }
        if lower.contains("trackpad") || lower.contains("触控板") {
            return .trackpad
        }
        return .mouse
    }

    /// Builds illustrative sample candidates **exclusively** for Showcase Preview UI inspection.
    @MainActor
    static func showcaseDemoCandidates(l10n: OmniL10n) -> [CandidateBatteryByte] {
        [
            CandidateBatteryByte(
                id: "0x1A2C:0x7FFF:0xFF01:0x06:4",
                deviceLabel: l10n.text(zh: "2.4G 无线机械键盘", en: "2.4G Wireless Keyboard"),
                vidPidHex: "0x1A2C:0x7FFF",
                usagePageHex: "0xFF01",
                usageHex: "0x0001",
                reportIdHex: "0x06",
                reportKind: "input",
                readLength: 8,
                byteOffset: 4,
                interpretedPct: 75,
                voltageMv: 3980,
                confidence: 0.94,
                frameBytes: [0x06, 0x01, 0xA0, 0x00, 0x4B, 0x0F, 0x8C, 0x2B],
                isLiveTelemetry: false,
                category: .keyboard
            ),
            CandidateBatteryByte(
                id: "0x1A2C:0x7FFF:0xFF01:0x06:6",
                deviceLabel: l10n.text(zh: "2.4G 无线鼠标", en: "2.4G Wireless Mouse"),
                vidPidHex: "0x1A2C:0x7FFF",
                usagePageHex: "0xFF01",
                usageHex: "0x0001",
                reportIdHex: "0x06",
                reportKind: "input",
                readLength: 8,
                byteOffset: 6,
                interpretedPct: 64,
                voltageMv: nil,
                confidence: 0.78,
                frameBytes: [0x06, 0x01, 0xA0, 0x00, 0x4B, 0x0F, 0x40, 0x2B],
                isLiveTelemetry: false,
                category: .mouse
            ),
        ]
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Settings Inline Receiver Scanner — Showcase Mode") {
    let store = BatteryDashboardStore(startBackgroundTasks: false)
    let prefs = DevicePresentationPreferences(shouldPersist: false)
    let l10n = OmniL10n(initial: .zhHans, shouldPersist: false)
    Form {
        ReceiverScannerSettingsSection(store: store, preferences: prefs, l10n: l10n)
    }
    .formStyle(.grouped)
    .frame(width: 500, height: 340)
    .onAppear {
        store.useShowcasePreview = true
    }
}

#Preview("Unknown 2.4G Scan Sheet — Preview Mode") {
    UnknownDeviceScanSheet(
        preferences: DevicePresentationPreferences(shouldPersist: false),
        l10n: OmniL10n(initial: .zhHans, shouldPersist: false),
        isShowcasePreview: true
    )
}
