import SwiftUI
import WidgetKit

/// Timeline entry delivering a versioned `UnifiedSnapshot` to macOS Sonoma / Sequoia desktop widgets.
struct OmniBatteryTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: UnifiedSnapshot
}

/// Sandboxed `TimelineProvider` reading atomic JSON snapshots written by `OmniBattery.app` inside
/// the `group.com.jingyao.omnibattery` App Group container.
struct OmniBatteryTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> OmniBatteryTimelineEntry {
        OmniBatteryTimelineEntry(date: .now, snapshot: previewSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (OmniBatteryTimelineEntry) -> Void) {
        let snap = AppGroupStore.readSnapshot() ?? (context.isPreview ? previewSnapshot() : .empty())
        completion(OmniBatteryTimelineEntry(date: .now, snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OmniBatteryTimelineEntry>) -> Void) {
        let snap = AppGroupStore.readSnapshot() ?? .empty()
        let entry = OmniBatteryTimelineEntry(date: .now, snapshot: snap)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func previewSnapshot() -> UnifiedSnapshot {
        UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: UInt64(Date().timeIntervalSince1970),
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices()
        )
    }
}

/// Adaptive Apple HIG desktop widget view rendering:
/// - `systemSmall`: Iconic Apple 2×2 4-ring battery grid (`AppleBatteryRingGauge`).
/// - `systemMedium`: 4-device horizontal ring strip with tabular percentages and names.
/// - `systemLarge`: Up to 8 devices with transport pills, voltage (`mV`), and L/R/Case status.
struct OmniBatteryWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: OmniBatteryTimelineEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallFourRingGrid
            case .systemMedium:
                mediumHorizontalStrip
            default:
                largeDashboardList
            }
        }
        .containerBackground(.ultraThinMaterial, for: .widget)
    }

    // MARK: - Small (2x2 Apple Batteries Ring Grid)

    private var smallFourRingGrid: some View {
        let slots = paddedDevices(count: 4)
        return VStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 14) {
                    ForEach(0..<2, id: \.self) { col in
                        let idx = row * 2 + col
                        if let dev = slots[idx] {
                            AppleBatteryRingGauge(device: dev, diameter: 50, lineWidth: 5.0)
                        } else {
                            emptyRingPlaceholder(diameter: 50, lineWidth: 5.0)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Medium (4-Column Ring + Tabular Readout)

    private var mediumHorizontalStrip: some View {
        let slots = paddedDevices(count: 4)
        return HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { idx in
                VStack(spacing: 7) {
                    if let dev = slots[idx] {
                        AppleBatteryRingGauge(device: dev, diameter: 52, lineWidth: 5.0)
                        Text("\(dev.capacityPct)%")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(dev.displayName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 72)
                    } else {
                        emptyRingPlaceholder(diameter: 52, lineWidth: 5.0)
                        Text("—")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                        Text("空闲槽位")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Large (Full Multi-Device Control Center Bento)

    private var largeDashboardList: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("全生态电量", systemImage: "battery.100percent")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.snapshot.hostName)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            if entry.snapshot.devices.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text("启动 OmniBattery 菜单栏主程序以同步 2.4G 与 Apple 设备电量")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                Spacer()
            } else {
                ForEach(Array(entry.snapshot.devices.prefix(7))) { dev in
                    let tint = AppleDesignTokens.batteryTint(
                        percentage: dev.capacityPct,
                        chargingState: dev.chargingState,
                        presence: dev.presence,
                        isStale: dev.isStale
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: AppleDesignTokens.symbolName(for: dev.category))
                                .font(.system(size: 12.5, weight: .medium))
                                .symbolRenderingMode(.hierarchical)
                                .frame(width: 18)
                            Text(dev.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            AppleMicroPill(AppleDesignTokens.transportBadgeTitle(for: dev.transport))
                            Spacer()
                            Text("\(dev.capacityPct)%")
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        AppleBatteryCapsuleBar(percentage: dev.capacityPct, tint: tint)
                    }
                    .padding(.vertical, 2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(4)
    }

    private func paddedDevices(count: Int) -> [UnifiedDeviceSnapshot?] {
        var list: [UnifiedDeviceSnapshot?] = Array(entry.snapshot.devices.prefix(count)).map { Optional($0) }
        while list.count < count {
            list.append(nil)
        }
        return list
    }

    private func emptyRingPlaceholder(diameter: CGFloat, lineWidth: CGFloat) -> some View {
        Circle()
            .stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            .frame(width: diameter, height: diameter)
    }
}

/// Sandboxed macOS desktop widget bundle exposing Small, Medium, and Large Apple HIG battery views.
@main
struct OmniBatteryWidget: Widget {
    let kind: String = "OmniBatteryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: OmniBatteryTimelineProvider()) { entry in
            OmniBatteryWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("OmniBattery 全设备电量")
        .description("采用 Apple 原生圆环与控制中心毛玻璃风格，统一展示 Mac、iPhone、Watch、AirPods 与 2.4G 外设电量。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
