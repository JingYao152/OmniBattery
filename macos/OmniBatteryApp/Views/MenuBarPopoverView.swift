import AppKit
import SwiftUI

/// Primary Apple Control-Center-style popover presenting a 4-ring quick summary Bento card,
/// detailed interactive `AppleGlassDeviceCard` rows, and one-tap 2.4GHz unknown-device scanning.
struct MenuBarPopoverView: View {
    @Bindable var store: BatteryDashboardStore
    @State private var showUnknownScanSheet = false

    private var lowBatteryCount: Int {
        store.snapshot.devices.filter {
            $0.presence != .offline && $0.chargingState != .charging && $0.capacityPct <= 20
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if !store.snapshot.devices.isEmpty {
                featuredRingsStrip
            }

            deviceCardsSection

            footerBar
        }
        .padding(AppleDesignTokens.modulePadding)
        .frame(width: AppleDesignTokens.popoverWidth)
        .sheet(isPresented: $showUnknownScanSheet) {
            UnknownDeviceScanSheet()
        }
    }

    // MARK: - Control Center Top Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("设备电量")
                        .font(.system(size: 14, weight: .semibold))
                    if lowBatteryCount > 0 {
                        Text("\(lowBatteryCount) 低电量")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color(nsColor: .systemOrange))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color(nsColor: .systemOrange).opacity(0.16))
                            )
                    }
                }
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                store.useShowcasePreview.toggle()
            } label: {
                Image(systemName: store.useShowcasePreview ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                    .font(.system(size: 12.5, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .help(store.useShowcasePreview ? "退出 Apple HIG 预览数据并切回真机采集" : "预览 Apple HIG 全生态卡片视觉效果")

            Button {
                showUnknownScanSheet = true
            } label: {
                Image(systemName: "sensor.tag.radiowaves.forward.fill")
                    .font(.system(size: 12.5, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .help("30 秒未知 2.4G 接收器特征扫描向导")

            Button {
                Task { await store.refreshNow(userInitiated: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12.5, weight: .medium))
                    .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                    .animation(
                        store.isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                        value: store.isRefreshing
                    )
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .help("立即刷新全部通道")
        }
    }

    private var subtitleText: String {
        if store.useShowcasePreview {
            return "Apple HIG 设计预览模式 · \(store.snapshot.devices.count) 台设备"
        }
        return "\(store.snapshot.hostName) · \(store.snapshot.devices.count) 台在线外设"
    }

    // MARK: - Iconic Apple 4-Ring Bento Strip

    private var featuredRingsStrip: some View {
        AppleGlassSurface {
            HStack(spacing: 0) {
                ForEach(Array(store.snapshot.devices.prefix(4))) { dev in
                    VStack(spacing: 6) {
                        AppleBatteryRingGauge(device: dev, diameter: 46, lineWidth: 4.4)
                        Text("\(dev.capacityPct)%")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(dev.displayName)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 68)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 6)
        }
    }

    // MARK: - Device Detail Rows / Empty State

    @ViewBuilder
    private var deviceCardsSection: some View {
        if store.snapshot.devices.isEmpty {
            AppleGlassSurface {
                VStack(spacing: 8) {
                    Image(systemName: "battery.100percent.bolt")
                        .font(.system(size: 26, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text("暂未检测到活动电量快照")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("移动 2.4G 鼠标唤醒接收器，或点击右上角星标按钮预览 Apple HIG 卡片布局。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .padding(.horizontal, 14)
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(store.snapshot.devices) { dev in
                        AppleGlassDeviceCard(device: dev)
                    }
                }
            }
            .frame(maxHeight: 310)
        }
    }

    // MARK: - Translucent Action Footer

    private var footerBar: some View {
        HStack {
            SettingsLink {
                Label("偏好设置…", systemImage: "gearshape")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("退出")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }
}
