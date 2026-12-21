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
    /// Hardware category used to preview `AppleBatteryRingGauge`.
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

    /// Converts this candidate into a persisted `BoundUnknownHIDRule`.
    public func toBoundRule() -> BoundUnknownHIDRule {
        BoundUnknownHIDRule(
            id: id,
            deviceLabel: deviceLabel,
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

/// Apple Setup-Assistant-style sheet guiding the user through a 30-second power-cycle scan on
/// Vendor-Defined HID Usage Pages (`0xFF00..0xFFFF`) for unrecognized 2.4GHz wireless receivers.
///
/// Never fabricates frame counts or inserts hardcoded sample candidates during real hardware scans;
/// demo samples are strictly restricted to `isShowcasePreview == true`.
struct UnknownDeviceScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    @State private var selectedCandidateID: String?
    @State private var statusBannerText: String?
    @State private var isStatusBannerError = false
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

    private var lang: ResolvedLanguage {
        l10n.resolved
    }

    private var selectedCandidate: CandidateBatteryByte? {
        candidates.first { $0.id == selectedCandidateID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            countdownAndGuideCard

            if !candidates.isEmpty {
                candidatesSection
            } else if hasCompletedRealScan && !isScanning {
                honestEmptyScanResultCard
            }

            if !preferences.boundHIDRules.isEmpty {
                savedRulesSection
            }

            if let statusBannerText {
                HStack(spacing: 6) {
                    Image(systemName: isStatusBannerError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(nsColor: isStatusBannerError ? .systemOrange : .systemGreen))
                    Text(statusBannerText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            footerActions
        }
        .padding(20)
        .frame(width: 480)
        .onDisappear {
            stopScan()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(nsColor: .systemBlue).opacity(0.14))
                    .frame(width: 42, height: 42)
                Image(systemName: "sensor.tag.radiowaves.forward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color(nsColor: .systemBlue))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(l10n.text(zh: "未知 2.4G 接收器特征扫描向导", en: "Unknown 2.4G Receiver Scanner"))
                        .font(.system(size: 15, weight: .semibold))
                    AppleMicroPill(
                        l10n.text(zh: "零 TCC", en: "Zero TCC"),
                        systemImage: "checkmark.shield",
                        tint: Color(nsColor: .systemGreen),
                        isTintedBackground: true
                    )
                }
                Text(
                    l10n.text(
                        zh: "仅监听 0xFF00–0xFFFF 厂商自定义集合 · 绝不触发输入监控权限",
                        en: "Listens only on 0xFF00–0xFFFF vendor pages · Never triggers Input Monitoring"
                    )
                )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 30s Smooth Circular Countdown & Setup Steps

    private var countdownAndGuideCard: some View {
        AppleGlassSurface {
            HStack(alignment: .center, spacing: 16) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isScanning)) { timeline in
                    let remaining = remainingTime(at: timeline.date)
                    let progress = max(0, min(1, remaining / Self.totalScanDuration))
                    countdownRingView(remaining: remaining, progress: progress)
                }

                VStack(alignment: .leading, spacing: 8) {
                    stepRow(
                        index: "1",
                        title: l10n.text(zh: "保持 2.4G 接收器连接 Mac", en: "Keep Your 2.4G Receiver Plugged In"),
                        detail: l10n.text(
                            zh: "自动过滤 0xFF00–0xFFFF 厂商自定义页，不读取按键或鼠标坐标。",
                            en: "Filters 0xFF00–0xFFFF vendor pages automatically without reading input events."
                        )
                    )
                    stepRow(
                        index: "2",
                        title: l10n.text(zh: "开始扫描后拨动外设电源开关", en: "Power-Cycle the Peripheral While Scanning"),
                        detail: l10n.text(
                            zh: "捕获外设上电握手瞬间广播的真实候选电量字节。",
                            en: "Captures live battery telemetry bytes broadcast during wireless wake-up."
                        )
                    )
                    stepRow(
                        index: "3",
                        title: l10n.text(zh: "点选下方候选字节卡片并绑定", en: "Select a Candidate Byte and Bind"),
                        detail: l10n.text(
                            zh: "本地持久化偏移规则，后续自动静默读取电量。",
                            en: "Saves the byte-offset rule locally for automatic future battery polling."
                        )
                    )
                }
            }
            .padding(14)
        }
    }

    private func countdownRingView(remaining: TimeInterval, progress: Double) -> some View {
        let ringTint: Color = {
            if !candidates.isEmpty && !isScanning {
                return Color(nsColor: .systemGreen)
            }
            if isScanning && remaining <= 5.0 && candidates.isEmpty {
                return Color(nsColor: .systemOrange)
            }
            return Color(nsColor: .systemBlue)
        }()

        let wholeSeconds = Int(ceil(remaining))
        let stateLabel: String = {
            if isScanning {
                return l10n.text(zh: "监听中", en: "Scanning")
            }
            if !candidates.isEmpty {
                return l10n.text(zh: "已捕获", en: "Found")
            }
            if hasCompletedRealScan {
                return l10n.text(zh: "已完成", en: "Finished")
            }
            return l10n.text(zh: "待机", en: "Ready")
        }()

        return VStack(spacing: 6) {
            ZStack {
                if isScanning && !reduceMotion {
                    Circle()
                        .stroke(ringTint.opacity(0.18), lineWidth: 1.5)
                        .frame(width: 96, height: 96)
                        .scaleEffect(0.95 + 0.08 * sin(remaining * 3.5))
                }

                Circle()
                    .stroke(
                        Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09),
                        lineWidth: 6.5
                    )

                Circle()
                    .trim(from: 0, to: isScanning ? progress : 1.0)
                    .stroke(
                        ringTint,
                        style: StrokeStyle(lineWidth: 6.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                VStack(spacing: 1) {
                    Text("\(wholeSeconds)s")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isScanning ? .primary : .secondary)
                    Text(stateLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isScanning ? ringTint : .secondary)
                }
            }
            .frame(width: 86, height: 86)

            Text(
                isScanning || hasCompletedRealScan
                    ? l10n.text(
                        zh: "已采 \(capturedFrameCount) 帧",
                        en: "\(capturedFrameCount) \(capturedFrameCount == 1 ? "frame" : "frames")"
                    )
                    : l10n.text(zh: "30 秒窗口", en: "30s Window")
            )
                .font(.system(size: 10, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(width: 96)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            l10n.text(zh: "30 秒未知接收器扫描倒计时", en: "30-second unknown receiver scan countdown")
        )
        .accessibilityValue(
            isScanning
                ? l10n.text(
                    zh: "剩余 \(wholeSeconds) 秒，已捕获 \(capturedFrameCount) 帧",
                    en: "\(wholeSeconds) seconds remaining, \(capturedFrameCount) frames captured"
                )
                : l10n.text(zh: "未在扫描", en: "Not scanning")
        )
    }

    // MARK: - Honest Real-Mode Empty State

    private var honestEmptyScanResultCard: some View {
        AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            style: .recessed
        ) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 18, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        l10n.text(
                            zh: "未捕获到电量特征帧",
                            en: "No Battery Telemetry Frames Captured"
                        )
                    )
                        .font(.system(size: 12.5, weight: .semibold))

                    Text(
                        l10n.text(
                            zh: "本次扫描共采集 \(capturedFrameCount) 帧，未检测到外设发送电量特征字节，或该公版 2.4G 接收器固件不支持通过厂商 HID 页上报电量。可尝试重新拨动外设电源开关或切换充电线后再次扫描。",
                            en: "Captured \(capturedFrameCount) frames during the scan without detecting any battery telemetry byte. The peripheral may not have broadcast battery status during the scan, or this generic 2.4G receiver firmware does not expose HID battery reporting."
                        )
                    )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
        }
    }

    // MARK: - Candidate Battery Byte Interactive Cards

    private var candidatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n.text(zh: "候选电量字节（点击选中绑定）", en: "Candidate Battery Bytes (Select to Bind)"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                AppleMicroPill(
                    l10n.text(
                        zh: "\(candidates.count) 项候选",
                        en: "\(candidates.count) \(candidates.count == 1 ? "Candidate" : "Candidates")"
                    ),
                    tint: Color(nsColor: .systemBlue),
                    isTintedBackground: true
                )
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 7) {
                    ForEach(candidates) { candidate in
                        CandidateByteCard(
                            candidate: candidate,
                            isSelected: candidate.id == selectedCandidateID,
                            language: lang
                        ) {
                            if reduceMotion {
                                selectedCandidateID = candidate.id
                            } else {
                                withAnimation(.snappy(duration: 0.16)) {
                                    selectedCandidateID = candidate.id
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 196)
        }
    }

    // MARK: - Saved Local Rules

    private var savedRulesSection: some View {
        AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            style: .recessed
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(
                        l10n.text(zh: "已绑定本地 HID 规则", en: "Bound Local HID Rules"),
                        systemImage: "checkmark.seal.fill"
                    )
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .systemGreen))
                    Spacer()
                    AppleMicroPill("\(preferences.boundHIDRules.count)")
                }

                ForEach(preferences.boundHIDRules.prefix(2)) { rule in
                    HStack(spacing: 6) {
                        Text(rule.deviceLabel)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        AppleMicroPill("\(rule.vidPidHex)")
                        AppleMicroPill("Offset #\(rule.byteOffset) · \(rule.confirmedPercentage)%")
                        Spacer()
                        Button {
                            Task {
                                _ = await driver.removeRule(rule)
                                preferences.removeBoundHIDRule(id: rule.id)
                                isStatusBannerError = false
                                statusBannerText = l10n.text(
                                    zh: "已移除「\(rule.deviceLabel)」的本地规则",
                                    en: "Removed local rule for “\(rule.deviceLabel)”"
                                )
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(l10n.text(zh: "移除此本地绑定规则", en: "Remove local binding rule"))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Footer Controls

    private var footerActions: some View {
        HStack(spacing: 8) {
            if isShowcasePreview && !isScanning && candidates.isEmpty {
                Button {
                    loadShowcaseDemoSamples()
                } label: {
                    Label(
                        l10n.text(zh: "载入预览演示样本", en: "Load Preview Samples"),
                        systemImage: "sparkles.rectangle.stack"
                    )
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help(
                    l10n.text(
                        zh: "仅在 Showcase 预览模式下可用：载入示例特征帧以预览绑定卡片",
                        en: "Showcase Preview only: load sample frames to inspect the binding UI"
                    )
                )
            }

            Spacer()

            Button(l10n.text(zh: "关闭", en: "Close")) {
                stopScan()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            if let selected = selectedCandidate {
                Button {
                    Task {
                        let bound = await driver.bindRule(selected)
                        guard bound else {
                            isStatusBannerError = true
                            statusBannerText = l10n.text(
                                zh: "保存「\(selected.deviceLabel)」规则失败，请重试",
                                en: "Failed to save rule for “\(selected.deviceLabel)”. Please retry."
                            )
                            return
                        }
                        preferences.saveBoundHIDRule(selected.toBoundRule())
                        stopScan()
                        isStatusBannerError = false
                        statusBannerText = l10n.text(
                            zh: "已保存「\(selected.deviceLabel)」Offset #\(selected.byteOffset) (\(selected.interpretedPct)%) 本地规则",
                            en: "Saved local rule for “\(selected.deviceLabel)” Offset #\(selected.byteOffset) (\(selected.interpretedPct)%)"
                        )
                    }
                } label: {
                    Label(
                        l10n.text(zh: "绑定并保存规则", en: "Bind & Save Rule"),
                        systemImage: "checkmark.circle.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemGreen))
            }

            Button(
                isScanning
                    ? l10n.text(zh: "停止扫描", en: "Stop Scan")
                    : l10n.text(zh: "开始 30 秒扫描", en: "Start 30s Scan")
            ) {
                if isScanning {
                    stopScan()
                } else {
                    startScan()
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func stepRow(index: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(index)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(Color(nsColor: .systemBlue))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color(nsColor: .systemBlue).opacity(0.14)))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Scan Lifecycle & Real Driver Polling

    private func remainingTime(at date: Date) -> TimeInterval {
        guard isScanning, let start = scanStartDate else {
            return Self.totalScanDuration
        }
        return max(0, Self.totalScanDuration - date.timeIntervalSince(start))
    }

    private func startScan() {
        stopScan()
        statusBannerText = nil
        isStatusBannerError = false
        hasCompletedRealScan = false
        candidates = []
        selectedCandidateID = nil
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

    private func stopScan() {
        let wasScanning = isScanning
        scanLoopTask?.cancel()
        scanLoopTask = nil
        isScanning = false
        if wasScanning {
            hasCompletedRealScan = true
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
        if let current = selectedCandidateID,
           !candidates.contains(where: { $0.id == current }) {
            selectedCandidateID = candidates.first?.id
        } else if selectedCandidateID == nil {
            selectedCandidateID = candidates.first?.id
        }
        if let msg = result.statusMessage, !msg.isEmpty {
            statusBannerText = msg
        }
    }

    /// Loads illustrative demo candidates **strictly** when `isShowcasePreview == true`.
    private func loadShowcaseDemoSamples() {
        guard isShowcasePreview else { return }
        let samples: [CandidateBatteryByte] = [
            CandidateBatteryByte(
                id: "0x1A2C:0x7FFF:0xFF01:0x06:4",
                deviceLabel: l10n.text(zh: "2.4G 无线机械键盘（预览样本）", en: "2.4G Wireless Keyboard (Demo)"),
                vidPidHex: "0x1A2C:0x7FFF",
                usagePageHex: "0xFF01",
                usageHex: "0x0001",
                reportIdHex: "0x06",
                reportKind: "input",
                readLength: 8,
                byteOffset: 4,
                interpretedPct: 64,
                voltageMv: 3910,
                confidence: 0.94,
                frameBytes: [0x06, 0x01, 0xA0, 0x00, 0x40, 0x0F, 0x46, 0x2B],
                isLiveTelemetry: false,
                category: .keyboard
            ),
            CandidateBatteryByte(
                id: "0x1A2C:0x7FFF:0xFF01:0x06:6",
                deviceLabel: l10n.text(zh: "2.4G 无线机械键盘（预览样本）", en: "2.4G Wireless Keyboard (Demo)"),
                vidPidHex: "0x1A2C:0x7FFF",
                usagePageHex: "0xFF01",
                usageHex: "0x0001",
                reportIdHex: "0x06",
                reportKind: "input",
                readLength: 8,
                byteOffset: 6,
                interpretedPct: 70,
                voltageMv: nil,
                confidence: 0.72,
                frameBytes: [0x06, 0x01, 0xA0, 0x00, 0x40, 0x0F, 0x46, 0x2B],
                isLiveTelemetry: false,
                category: .keyboard
            ),
        ]
        candidates = samples
        selectedCandidateID = samples.first?.id
    }
}

/// Interactive card displaying a candidate HID battery byte offset, confidence score, and
/// highlighted raw hex payload ribbon.
private struct CandidateByteCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let candidate: CandidateBatteryByte
    let isSelected: Bool
    let language: ResolvedLanguage
    let onSelect: () -> Void

    private var confidenceTint: Color {
        candidate.confidence >= 0.85 ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange)
    }

    var body: some View {
        Button(action: onSelect) {
            AppleGlassSurface(
                cornerRadius: 12,
                isHighlighted: isSelected || isHovered
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                        AppleBatteryRingGauge(
                            device: candidate.previewSnapshot(),
                            diameter: 32,
                            lineWidth: 3.2,
                            language: language
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(candidate.deviceLabel)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                AppleMicroPill(candidate.vidPidHex)
                                AppleMicroPill(candidate.usagePageHex)
                            }
                            HStack(spacing: 5) {
                                AppleMicroPill(
                                    "Offset #\(candidate.byteOffset) · \(candidate.rawByteHex) → \(candidate.interpretedPct)%",
                                    tint: Color.accentColor,
                                    isTintedBackground: true
                                )
                                AppleMicroPill(
                                    OmniL10n.text(
                                        zh: "置信度 \(Int(candidate.confidence * 100))%",
                                        en: "Confidence \(Int(candidate.confidence * 100))%",
                                        language: language
                                    ),
                                    tint: confidenceTint,
                                    isTintedBackground: true
                                )
                                AppleMicroPill(
                                    candidate.isLiveTelemetry
                                        ? OmniL10n.text(zh: "实测 HID", en: "Live HID", language: language)
                                        : OmniL10n.text(zh: "预览样本", en: "Demo Sample", language: language)
                                )
                            }
                        }

                        Spacer(minLength: 4)

                        Text("\(candidate.interpretedPct)%")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }

                    hexFrameRibbon
                }
                .padding(10)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.2)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var hexFrameRibbon: some View {
        HStack(spacing: 4) {
            Text("HID \(candidate.reportIdHex):")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            ForEach(Array(candidate.frameBytes.enumerated()), id: \.offset) { offset, byte in
                let isTarget = offset == candidate.byteOffset
                Text(String(format: "%02X", byte))
                    .font(.system(size: 10, weight: isTarget ? .bold : .regular, design: .monospaced))
                    .foregroundStyle(isTarget ? Color.white : .secondary)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 2)
                    .background {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(
                                isTarget
                                    ? Color.accentColor
                                    : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
                            )
                    }
            }

            Spacer(minLength: 4)

            if let mv = candidate.voltageMv {
                Text("\(mv) mV")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035))
        }
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Unknown 2.4G Scan Sheet — Preview Mode") {
    UnknownDeviceScanSheet(
        preferences: DevicePresentationPreferences(shouldPersist: false),
        l10n: OmniL10n(initial: .zhHans, shouldPersist: false),
        isShowcasePreview: true
    )
}
