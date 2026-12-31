# 文件搜索默认目录与授权调研

## 当前实现证据

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPreferencesStore.swift:119-207` 的 `FileSearchPreferencesStore` 只持久化 v1 `{id, normalizedPath, identitySnapshot}`，最多 16 个根，不保存索引。
- `apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:1035-1077` 启动时仅恢复已保存根，使用身份快照校验并把失效根标为权限或身份问题。没有 Documents、Downloads、Desktop、Pictures 的建议模型。
- `apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:1080-1118` 的授权路径来自 `NSOpenPanel`，并经过 `FileSearchRoot.authorize` 的敏感路径、符号链接和范围约束。
- 当前 Xcode 配置没有 App Sandbox entitlement，现有安全边界是应用内授权根和身份复核，不能把“默认目录”实现为后台自动访问。

## 推荐模型

增加非授权的 `FileSearchSuggestedRoot`，通过 `FileManager.url(for:in:appropriateFor:create:)` 动态计算 Documents、Downloads、Desktop、Pictures。建议模型只提供显示名称、路径、存在性和来源标识，不写入授权根，不启动扫描，不读取目录内容。

用户点击建议项后仍走现有 `NSOpenPanel` 和授权校验。确认后保存原有 v1 元数据。失效状态在运行时计算。

建议目录默认只包含本地标准目录。整盘、主目录、远程卷沿用既有拒绝策略。

## 验收矩阵

- 首次打开设置只显示建议项，未点击确认前无目录访问、无索引任务。
- 用户确认 Documents 或 Downloads 后跨重启保留 UUID、规范化路径和身份快照。
- 目录不存在、权限撤销、身份变化都保留配置并显示恢复入口。
- v1 配置迁移后原目录、快捷键和启用状态字节语义不变。
- 建议目录只在点击后定位，不创建目录、不自动授权。
