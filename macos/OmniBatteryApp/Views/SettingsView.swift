import ServiceManagement
import SwiftUI

/// Native macOS grouped preferences window following Apple Human Interface Guidelines (`TabView`
/// with SF Symbols tabs and `.formStyle(.grouped)`).
struct SettingsView: View {
    @Bindable var store: BatteryDashboardStore
    @AppStorage("enableL1ContinuityBLE") private var enableL1ContinuityBLE = false
    @AppStorage("enableExternalHeadsetCLI") private var enableExternalHeadsetCLI = false
    @AppStorage("pollIntervalSec") private var pollIntervalSec = 60
    @AppStorage("lowBatteryThresholdPct") private var lowBatteryThresholdPct = 20
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }

            channelsTab
                .tabItem {
                    Label("采集通道", systemImage: "antenna.radiowaves.left.and.right")
                }

            privacyTab
                .tabItem {
                    Label("隐私与合规", systemImage: "checkmark.shield")
                }
        }
        .frame(width: 480, height: 340)
    }

    private var generalTab: some View {
        Form {
            Section("系统集成") {
                Toggle("登录 macOS 时自动启动 OmniBattery", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        if enabled {
                            try? SMAppService.mainApp.register()
                        } else {
                            try? SMAppService.mainApp.unregister()
                        }
                    }

                Picker("低电量预警阈值", selection: $lowBatteryThresholdPct) {
                    Text("10%").tag(10)
                    Text("15%").tag(15)
                    Text("20%（Apple 默认）").tag(20)
                    Text("30%").tag(30)
                }

                Toggle("启用 Apple HIG 视觉预览数据集（Showcase Demo）", isOn: $store.useShowcasePreview)
            }
        }
        .formStyle(.grouped)
    }

    private var channelsTab: some View {
        Form {
            Section("2.4GHz 厂商 HID 与 iOS Wi-Fi 轮询") {
                Picker("后台轮询周期", selection: $pollIntervalSec) {
                    Text("30 秒").tag(30)
                    Text("60 秒（推荐）").tag(60)
                    Text("120 秒（极低功耗）").tag(120)
                }
            }

            Section("可选增强通道（按需授权）") {
                Toggle("L1 蓝牙增强：AirPods 开盖未连接广播与 BLE 1% 实时订阅", isOn: $enableL1ContinuityBLE)
                Toggle("外部耳机桥：调用本机 Homebrew headsetcontrol (-o json)", isOn: $enableExternalHeadsetCLI)
            }
        }
        .formStyle(.grouped)
    }

    private var privacyTab: some View {
        Form {
            Section("零遥测与零输入监控担保") {
                LabeledContent("HID 过滤边界", value: "仅厂商自定义页 (0xFF00–0xFFFF)")
                LabeledContent("输入监控 TCC 权限", value: "零申请")
                LabeledContent("外网遥测符号", value: "0 (纯本地离线运行)")
                LabeledContent("开源许可证", value: "MIT License")
            }
        }
        .formStyle(.grouped)
    }
}
