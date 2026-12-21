## ADDED Requirements

### Requirement: 桌面小组件诚实缓存状态降噪与高对比无障碍适配
`OmniBatteryWidgetExtension` 的 Small、Medium 与 Large 三尺寸桌面小组件 SHALL 与主面板保持一致的诚实状态视觉层级与无障碍对比度：对未唤醒占位读数（`!hasKnownReading`）统一显示中性灰色 `"—"`，对浅休眠（`.asleep`）、离线缓存（`.offline`）与过期读数（`isStale`）将百分比置为次级灰度并标注简洁状态或相对账龄，且在 macOS 开启“降低透明度”或“增加对比度”时自动回退高对比不透明语义底色与清晰描边。

#### Scenario: 桌面小组件对浅休眠与未唤醒外设保持诚实降噪
- **WHEN** 桌面小组件渲染处于 `.asleep` 缓存态或 `!hasKnownReading` 冷启动态的 2.4G 外设
- **THEN** 未唤醒占位设备显示中性 `"—"`（绝不触发红色低电告警），浅休眠缓存设备将百分比置为次级灰度并展示紧凑状态标签
