import SwiftUI

/// Apple Setup-Assistant-style sheet guiding the user through a 30-second power-cycle scan on
/// Vendor-Defined HID Usage Pages (`0xFF00..0xFFFF`) for unrecognized 2.4GHz wireless receivers.
struct UnknownDeviceScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var remainingSeconds: Int = 30
    @State private var isScanning: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                    Text("未知 2.4G 接收器特征扫描向导")
                        .font(.system(size: 15, weight: .semibold))
                    Text("零 TCC 输入监控权限 · 仅监听 0xFF00–0xFFFF 厂商自定义集合")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            AppleGlassSurface {
                VStack(alignment: .leading, spacing: 10) {
                    stepRow(index: "1", title: "保持 2.4G USB 接收器插在 Mac 上", detail: "例如 0x1A2C:0x7FFF (UsagePage 0xFF01) 等公版接收器。")
                    Divider()
                    stepRow(index: "2", title: "点击「开始 30 秒扫描」后拨动设备电源开关", detail: "许多 2.4G 键鼠仅在上电握手瞬间广播完整电量字节。")
                    Divider()
                    stepRow(index: "3", title: "核对候选百分比并保存本地规则", detail: "匹配成功后自动持久化至本地设备表，后续静默读取。")
                }
                .padding(12)
            }

            HStack {
                if isScanning {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在监听厂商 HID 帧（剩余 \(remainingSeconds)s）…")
                        .font(.system(size: 12, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isScanning ? "停止扫描" : "开始 30 秒扫描") {
                    isScanning.toggle()
                    if isScanning {
                        remainingSeconds = 30
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 430)
    }

    private func stepRow(index: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Color(nsColor: .systemBlue))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color(nsColor: .systemBlue).opacity(0.14)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
