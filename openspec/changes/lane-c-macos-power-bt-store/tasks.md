# Tasks

## 1. 采集器完善与异步超时加固

- [ ] 1.1 在 `macos/OmniBatteryApp/Collectors/SystemBTCollector.swift` 与 `HeadsetCLIBridge.swift` 中补齐非阻塞子进程 `<= 3s` 超时保护与 `headsetcontrol -o json` JSON 解码，附完整 Apple DocC 注释。
- [ ] 1.2 在 `macos/OmniBatteryApp/Collectors/ContinuityBLECollector.swift` 实现按需开启的 Apple Continuity `0x004C`（Type `0x07`）左右耳/充电盒电量字节解析器。

## 2. Store 睡眠唤醒联动与预提交校验

- [ ] 2.1 在 `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift` 接入可配置周期轮询协程与 `NSWorkspace` 睡眠暂停/唤醒重采监听。
- [ ] 2.2 运行 `./scripts/verify-all.sh` 确保全部 6 道 Google Presubmit 门禁退出码为 `0`。
