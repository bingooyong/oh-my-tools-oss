# 目录授权、内存索引与完全磁盘访问审计

- 审计日期：2026-12-13
- 当前工作树：`/Users/example/orca/workspaces/oh-my-tools/alfred-phase1`
- 当前分支：`codex/alfred-phase1`
- 基线提交：`7a8f0b1`，本轮还包含未提交的完全磁盘访问设置入口和文案修订
- 范围：核对每目录授权是否真实、是否存在索引、Spotlight 是否接入，以及完全磁盘访问是否可以由应用自动添加

## 当前结论

1. 每目录授权是应用内的真实允许列表。用户通过 `NSOpenPanel` 选择目录。应用保存目录 ID、规范化路径和身份快照，并在启动、重建索引、查询和文件动作前重新验证设备、inode、owner、权限以及祖先目录绑定。
2. 当前存在索引。它是每个已授权根目录的内存元数据索引，由 `FileSearchIndex` actor 管理，索引文件名、相对路径、类型、排序时间和身份快照。索引不读取文件正文，不写入磁盘，退出应用后关闭并清空，重启后依据保存的根目录重新扫描。
3. 当前没有 `NSMetadataQuery` 或 Spotlight provider。`FileSearchProvider` 是可替换协议，现行实现是有界的本地目录枚举。Spotlight 只能作为后续候选 provider，并且必须继续限制在已授权根目录内。
4. 当前没有自动启用完全磁盘访问。应用不能替用户授予 macOS 隐私权限。本轮已加入“打开完全磁盘访问设置”入口，它只打开系统设置，不扩大搜索范围，也不关闭敏感硬排除。用户即使在系统设置中授权，仍需在应用内手动添加搜索目录。
5. 当前安装包尚未包含本轮未提交的入口。待本轮提交、构建、安装后，必须重新记录安装包可执行文件哈希，不能沿用历史 `install-evidence.json` 或旧进程记录。

## 代码证据

### 每目录授权和身份复核

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileIdentity.swift:20-72` 定义 `FileSearchRoot`。`authorize(directory:)` 规范化目录、保存 root ID、设备/inode/owner/权限快照和祖先身份链。`open()` 在后续操作中重新打开并核对根身份。
- `FileIdentity.swift:83-112` 拒绝系统根、整个主目录、远程路径别名和敏感根路径。`/var` 与 `/tmp` 只做固定的 macOS 根级词法改写，不解析用户控制的符号链接。
- `FileIdentity.swift:193-315` 使用 `openat`、`O_NOFOLLOW`、`fstat`、`fstatat` 和设备校验。符号链接、普通文件硬链接、跨卷、远程卷、Finder alias、包目录和身份变化都会失败或跳过。
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPreferencesStore.swift:119-208` 的 `FileSearchPreferencesStore` 只保存根目录元数据，不保存索引条目。恢复时由 `AlfredCommandCoordinator.restoreSavedRoots()` 重新构造 `FileSearchRoot`，身份不匹配的根进入 `permissionDenied`。
- `apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:545-625` 负责恢复、选择、保存、重建和撤销根目录。`NSOpenPanel` 只允许选择一个目录，随后立即建立对应内存索引。

### 索引和生命周期

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearch.swift:120-230` 定义 `FileSearchIndex` actor。默认上限为 100,000 条、深度 64、估算 64 MiB。重建和查询带 generation，关闭会取消任务、失效动作票据并清空 catalog。
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearchCatalog.swift:1-137` 构建紧凑的元数据数组。目录流最多并行两个游标，遇到敏感项、符号链接、硬链接、不可访问项、容量上限或扫描上限时跳过并报告 `incomplete`。
- `AlfredCommandCoordinator.swift:673-704` 将索引状态展示为“元数据索引”，退出路径会关闭所有 index actor。`AlfredSettingsViews.swift:30-34` 明确告知用户索引驻内存、不会读取正文、退出后清空，Spotlight 尚未接入。

### 完全磁盘访问入口

- `AlfredCommandCoordinator.swift:576-588` 的 `openFullDiskAccessSettings()` 通过
  `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles` 请求打开系统设置。打开失败只显示手动操作提示。
- `AlfredSettingsViews.swift:40-48` 说明完全磁盘访问由 macOS 控制，并提供可访问性标识为
  `devpilot.fileSearch.openFullDiskAccessSettings` 的按钮。
- 该入口不会检测或宣称权限已授予，不会把主目录或全盘自动加入 `FileSearchPreferencesStore`，也不会移除 `.ssh`、Keychains、`.env*`、私钥、`.p12`、`.npmrc` 或 `.netrc` 等硬排除。

## Spotlight 后续边界

Apple 的 `NSMetadataQuery` 是 Spotlight 元数据查询 API，但当前项目没有使用它。若后续增加 provider，必须把每个已授权根目录作为显式 scope，只返回现有 `FileSearchResultDTO` 元数据。Spotlight 命中只是候选，不能直接授予打开、Finder 定位、复制路径或工作流传递权限。所有动作仍需重新执行 descriptor、`fstat`、身份、路径和敏感来源校验。

索引不可用、查询被取消或 provider 返回不完整时，UI 应显示 provider 状态并保留已验证的本地根范围。不能因为 Spotlight 可用或完全磁盘访问已开启，就隐式扩大到主目录或全盘。

## 完全磁盘访问决策

保留两层边界。

- 默认路径是用户逐目录添加的 allowlist 和内存索引。
- 完全磁盘访问只作为 macOS 系统设置中的用户操作引导，不是应用能力开关。即使用户在系统设置中打开权限，应用仍不会自动索引全盘，仍需用户选择根目录，且硬排除和动作时身份复核继续生效。

如果将来要提供“全盘搜索”产品模式，必须另立任务并冻结以下合同：用户可见范围与取消方式、硬排除名单、索引持久化和加密、权限变化和撤销、Spotlight/枚举 provider 选择、网络网关禁止外传、性能预算及 macOS 版本验证。在这些合同完成前，不应以完全磁盘访问替代目录授权。

## 验证边界

- 已验证：代码静态路径、Core 合成测试、严格 `swift-format`、`git diff --check` 和 arm64 Debug 构建。
- 待验证：独立 GUI 会话点击按钮、用户实际在系统设置中授予权限、真实用户目录搜索、Spotlight 查询、Finder 交接、VoiceOver、macOS 14 和 Intel。
- 本审计未读取真实 API Key、Keychain、用户文件或敏感目录内容，也未修改系统隐私权限。

## 外部参考

- Apple Support，Full Disk Access 由用户在 System Settings > Privacy & Security 中管理，应用不能自行授予。见 <https://support.apple.com/guide/mac-help/change-privacy-security-settings-on-mac-mchl211c911f/mac>。
- Apple Developer，`NSMetadataQuery` 用于查询 Spotlight metadata。见 <https://developer.apple.com/documentation/foundation/nsmetadataquery>。
