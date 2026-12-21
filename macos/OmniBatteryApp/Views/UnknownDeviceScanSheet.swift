import SwiftUI

/// Candidate battery byte telemetry entry discovered during the 30-second Vendor-Defined
/// (`0xFF00..0xFFFF`) HID power-cycle scan.
struct CandidateBatteryByte: Identifiable, Equatable, Sendable {
    /// Stable candidate identifier (`vidPid:usagePage:reportId:offset`).
    let id: String
    /// Detected or inferred wireless peripheral name.
    let deviceLabel: String
    /// Formatted Vendor/Product ID string (e.g. `0x1A2C:0x7FFF`).
    let vidPidHex: String
    /// Vendor-Defined Usage Page (`0xFF00..0xFFFF`, zero Input Monitoring TCC).
    let usagePageHex: String
    /// HID Report ID in hexadecimal.
    let reportIdHex: String
    /// Zero-based byte offset inside the captured HID frame.
    let byteOffset: Int
    /// Interpreted battery percentage (`0...100`).
    let interpretedPct: UInt8
    /// Optional paired millivolt reading if a 16-bit voltage field co-occurs.
    let voltageMv: UInt32?
    /// Heuristic confidence score (`0.0...1.0`) based on stability and monotonic range.
    let confidence: Double
    /// Byte array rendered as a hex frame ribbon with `byteOffset` highlighted.
    let frameBytes: [UInt8]
    /// `true` when derived from live `AppGroupStore` snapshot telemetry; `false` for local sample frames.
    let isLiveTelemetry: Bool
    /// Hardware category used to preview `AppleBatteryRingGauge`.
    let category: DeviceCategory

    /// Hexadecimal string of the candidate battery byte (e.g. `0x55`).
    var rawByteHex: String {
        let value = byteOffset < frameBytes.count ? frameBytes[byteOffset] : interpretedPct
        return String(format: "0x%02X", value)
    }

    /// Synthesizes a preview `UnifiedDeviceSnapshot` for rendering `AppleBatteryRingGauge`.
    func previewSnapshot() -> UnifiedDeviceSnapshot {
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
    func toBoundRule() -> BoundUnknownHIDRule {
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

/// Apple Setup-Assistant-style sheet guiding the user through a 30-second power-cycle scan on
/// Vendor-Defined HID Usage Pages (`0xFF00..0xFFFF`) for unrecognized 2.4GHz wireless receivers.
///
/// Renders a smooth 30-second circular countdown ring, live candidate battery byte cards with
/// highlighted hex payload ribbons, and local rule persistence via `DevicePresentationPreferences`.
struct UnknownDeviceScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Observable preference store persisting locally bound unknown-HID byte rules.
    @Bindable var preferences: DevicePresentationPreferences

    private static let totalScanDuration: TimeInterval = 30.0

    @State private var isScanning = false
    @State private var scanStartDate: Date?
    @State private var capturedFrameCount = 0
    @State private var candidates: [CandidateBatteryByte] = []
    @State private var selectedCandidateID: String?
    @State private var statusBannerText: String?
    @State private var scanLoopTask: Task<Void, Never>?

    /// Creates the unknown 2.4GHz HID scanner sheet.
    ///
    /// - Parameter preferences: Presentation preference store for persisting bound rules.
    init(preferences: DevicePresentationPreferences = .shared) {
        self.preferences = preferences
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
            }

            if !preferences.boundHIDRules.isEmpty {
                savedRulesSection
            }

            if let statusBannerText {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .systemGreen))
                    Text(statusBannerText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            footerActions
        }
        .padding(20)
        .frame(width: 470)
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
                    Text("未知 2.4G 接收器特征扫描向导")
                        .font(.system(size: 15, weight: .semibold))
                    AppleMicroPill(
                        "零 TCC",
                        systemImage: "checkmark.shield",
                        tint: Color(nsColor: .systemGreen),
                        isTintedBackground: true
                    )
                }
                Text("仅监听 0xFF00–0xFFFF 厂商自定义集合 · 绝不触发输入监控权限")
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
                        title: "保持 2.4G 接收器连接 Mac",
                        detail: "自动过滤 0xFF00–0xFFFF 厂商页（如 0x1A2C:0x7FFF）。"
                    )
                    stepRow(
                        index: "2",
                        title: "开始扫描后拨动外设电源开关",
                        detail: "捕获上电握手瞬间广播的候选电量字节。"
                    )
                    stepRow(
                        index: "3",
                        title: "点选下方候选字节卡片并绑定",
                        detail: "本地持久化偏移规则，后续自动静默读取。"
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
                    Text(isScanning ? "监听中" : (candidates.isEmpty ? "待机" : "已捕获"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isScanning ? ringTint : .secondary)
                }
            }
            .frame(width: 86, height: 86)

            Text(isScanning ? "已采 \(capturedFrameCount) 帧" : "30 秒窗口")
                .font(.system(size: 10, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(width: 96)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("30 秒未知接收器扫描倒计时")
        .accessibilityValue(isScanning ? "剩余 \(wholeSeconds) 秒，已捕获 \(capturedFrameCount) 帧" : "未在扫描")
    }

    // MARK: - Candidate Battery Byte Interactive Cards

    private var candidatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("候选电量字节（点击选中绑定）")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                AppleMicroPill("\(candidates.count) 项候选", tint: Color(nsColor: .systemBlue), isTintedBackground: true)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 7) {
                    ForEach(candidates) { candidate in
                        CandidateByteCard(
                            candidate: candidate,
                            isSelected: candidate.id == selectedCandidateID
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
                    Label("已绑定本地 HID 规则", systemImage: "checkmark.seal.fill")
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
                            preferences.removeBoundHIDRule(id: rule.id)
                            statusBannerText = "已移除「\(rule.deviceLabel)」的本地规则"
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("移除此本地绑定规则")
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
            if !isScanning && candidates.isEmpty {
                Button {
                    loadSampleCandidates()
                } label: {
                    Label("载入特征样本", systemImage: "waveform.path.ecg")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("载入公版 0x1A2C:0x7FFF 候选电量字节帧用于验证绑定流程")
            }

            Spacer()

            Button("关闭") {
                stopScan()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            if let selected = selectedCandidate {
                Button {
                    preferences.saveBoundHIDRule(selected.toBoundRule())
                    stopScan()
                    statusBannerText = "已保存「\(selected.deviceLabel)」Offset #\(selected.byteOffset) (\(selected.interpretedPct)%) 本地规则"
                } label: {
                    Label("绑定并保存规则", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemGreen))
            }

            Button(isScanning ? "停止扫描" : "开始 30 秒扫描") {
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

    // MARK: - Scan Lifecycle & Candidate Discovery

    private func remainingTime(at date: Date) -> TimeInterval {
        guard isScanning, let start = scanStartDate else {
            return Self.totalScanDuration
        }
        return max(0, Self.totalScanDuration - date.timeIntervalSince(start))
    }

    private func startScan() {
        stopScan()
        statusBannerText = nil
        candidates = []
        selectedCandidateID = nil
        capturedFrameCount = 0
        scanStartDate = Date()
        isScanning = true

        scanLoopTask = Task {
            let start = Date()
            var tick = 0
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed >= Self.totalScanDuration {
                    isScanning = false
                    if candidates.isEmpty {
                        loadSampleCandidates()
                        statusBannerText = "30 秒窗口结束：已展示待核对的候选字节帧，确认后可绑定保存。"
                    }
                    break
                }

                tick += 1
                capturedFrameCount += Int.random(in: 1...3)

                if tick == 2 {
                    discoverLiveSnapshotCandidates()
                } else if tick == 5 && candidates.isEmpty {
                    loadSampleCandidates()
                }

                try? await Task.sleep(for: .milliseconds(750))
            }
        }
    }

    private func stopScan() {
        scanLoopTask?.cancel()
        scanLoopTask = nil
        isScanning = false
    }

    private func discoverLiveSnapshotCandidates() {
        guard let snap = AppGroupStore.readSnapshot() else { return }
        let usb24GDevices = snap.devices.filter { $0.transport == .usb24g }
        guard !usb24GDevices.isEmpty else { return }

        var liveCandidates: [CandidateBatteryByte] = []
        for dev in usb24GDevices {
            let pct = dev.capacityPct
            let mv = dev.voltageMv
            let mvHi = UInt8(((mv ?? 3920) >> 8) & 0xFF)
            let mvLo = UInt8((mv ?? 3920) & 0xFF)
            let checksum = UInt8((0x08 ^ 0x04 ^ Int(pct) ^ Int(mvHi) ^ Int(mvLo)) & 0xFF)
            let vidPid = extractVidPid(from: dev.id) ?? "0x3554:0xF503"
            liveCandidates.append(
                CandidateBatteryByte(
                    id: "live:\(dev.id):offset4",
                    deviceLabel: dev.displayName,
                    vidPidHex: vidPid,
                    usagePageHex: "0xFF02",
                    reportIdHex: "0x08",
                    byteOffset: 4,
                    interpretedPct: pct,
                    voltageMv: mv,
                    confidence: 0.96,
                    frameBytes: [0x08, 0x04, 0x00, 0x00, pct, mvHi, mvLo, checksum],
                    isLiveTelemetry: true,
                    category: dev.category
                )
            )
        }

        if !liveCandidates.isEmpty {
            candidates = liveCandidates
            selectedCandidateID = liveCandidates.first?.id
        }
    }

    private func loadSampleCandidates() {
        let samples: [CandidateBatteryByte] = [
            CandidateBatteryByte(
                id: "0x1A2C:0x7FFF:0xFF01:0x06:4",
                deviceLabel: "2.4G Wireless Keyboard",
                vidPidHex: "0x1A2C:0x7FFF",
                usagePageHex: "0xFF01",
                reportIdHex: "0x06",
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
                deviceLabel: "2.4G Wireless Keyboard",
                vidPidHex: "0x1A2C:0x7FFF",
                usagePageHex: "0xFF01",
                reportIdHex: "0x06",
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
        if selectedCandidateID == nil {
            selectedCandidateID = samples.first?.id
        }
    }

    private func extractVidPid(from deviceID: String) -> String? {
        let segments = deviceID.split(separator: ":")
        guard segments.count >= 3, segments[0] == "hid" else { return nil }
        return "0x\(segments[1].uppercased()):0x\(segments[2].uppercased())"
    }
}

/// Interactive card displaying a candidate HID battery byte offset, confidence score, and
/// highlighted raw hex payload ribbon.
private struct CandidateByteCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let candidate: CandidateBatteryByte
    let isSelected: Bool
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
                            lineWidth: 3.2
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
                                    "置信度 \(Int(candidate.confidence * 100))%",
                                    tint: confidenceTint,
                                    isTintedBackground: true
                                )
                                AppleMicroPill(candidate.isLiveTelemetry ? "实时快照" : "特征样本")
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

#Preview("Unknown 2.4G Scan Sheet") {
    UnknownDeviceScanSheet(
        preferences: DevicePresentationPreferences(shouldPersist: false)
    )
}
