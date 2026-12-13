# Round 22 完全磁盘访问与目录范围复核

- 审计日期：2026-12-13
- 工作树：`/Users/example/orca/workspaces/oh-my-tools/alfred-phase1`
- 分支：`codex/alfred-phase1`
- 基线提交：`7a8f0b1ba9e80743389439418d35869e4e5b55ea`
- 范围：目录允许列表是否真实、是否存在索引、完全磁盘访问入口是否扩大范围、敏感排除和动作前身份复核是否仍然生效。

## 裁决

**APPROVE（技术实现），附非阻断运行验收项。**

当前产品实现了应用内的目录允许列表和内存元数据索引。这个允许列表是真实的应用边界和身份校验链，但它不等同于 macOS 的 TCC 文件授权。MacDevPilot 当前是非沙箱应用，未使用 security-scoped bookmark 或新增 entitlements。完全磁盘访问入口只负责把用户带到系统设置，应用不会自行授予权限、检测系统设置页面是否已授权，也不会因为用户打开该权限就自动索引全盘或主目录。

## Findings（已修复）

### 1. 应用内允许列表与系统权限文案混淆

- 文件：`apps/mac-devpilot/Apps/MacDevPilot/AlfredSettingsViews.swift:20-47`
- 问题：原状态和按钮文案把应用内目录范围写成“授权目录”，容易让用户理解为 macOS 已授予目录访问权限。
- 修复：将设置标题和按钮改为“搜索范围（应用内允许列表）”与“添加搜索目录”，明确索引只驻内存、Spotlight 尚未接入，并单独说明完全磁盘访问由 macOS 控制。

### 2. 运行状态文案继续使用“已授权目录”

- 文件：`apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:30,576-709,721-830`
- 问题：状态栏、空结果、失败、目录身份变化和动作失效提示仍把应用范围描述为系统授权。
- 修复：统一为“搜索目录”“应用内目录”“重新选择目录”等表述，并保留系统权限失败时的手动路径提示。

### 3. 研究记录保留了实现前的旧快照

- 文件：`.trellis/tasks/12-12-alfred-file-search/research/permissions-spotlight-audit.md:1-60`
- 问题：原记录称当前工作树没有 FileSearch App/Core 实现，和当前共享工作树已经存在的 `FileSearchIndex`、`FileSearchCatalog`、`AlfredCommandCoordinator` 实现不一致。
- 修复：更新工作树、分支、实现状态、索引生命周期和完全磁盘访问结论，保留后续 Spotlight 和全盘模式的边界建议。

## 当前实现证据

### 目录边界

- `FileSearchRoot.authorize(directory:)` 在 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileIdentity.swift:20-60` 规范化用户选择的目录，保存 root ID、根目录身份快照和祖先身份链。恢复时使用保存的快照重新打开目录，身份不匹配会失败。
- `FileSearchDescriptor.root(at:expected:)` 在 `FileIdentity.swift:190-215` 从文件系统根目录开始逐段打开并检查目录身份、owner 和权限。用户目录替换或祖先目录替换会进入失败路径。
- `FileSearchDescriptor.openChild` 与 `checkBinding` 在 `FileIdentity.swift:249-315` 使用 `openat`、`O_NOFOLLOW`、`fstatat`、`fstat` 和设备校验。符号链接、普通文件硬链接、跨卷、远程卷、Finder alias、包目录和身份变化会失败或跳过。
- `FileSearchPreferencesStore` 在 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPreferencesStore.swift:119-205` 只保存 `{id, normalizedPath, identitySnapshot}`，不保存索引条目。`AlfredCommandCoordinator.restoreSavedRoots()` 在 `AlfredCommandCoordinator.swift:545-571` 重新构造根并为失效根显示 `permissionDenied`。
- `chooseFileSearchRoot()` 在 `AlfredCommandCoordinator.swift:590-608` 使用 `NSOpenPanel` 选择单个目录。它把目录加入应用内搜索范围，并没有声称获得 macOS 的永久 TCC 授权。

### 索引

- `FileSearchIndex` actor 位于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearch.swift:120-230`。它在内存中管理 `FileSearchCatalog`，重建和查询带 generation，关闭时取消任务、失效动作票据并清空 catalog。
- `FileSearchCatalog.build` 位于 `FileSearchCatalog.swift:67-137`。它执行有界异步目录枚举，保存文件名、相对路径、类型、排序时间和身份快照等元数据，不读取文件正文。
- `FileSearchPreferencesStore` 不序列化 catalog。退出路径会关闭 index actor，重启只恢复根目录元数据并重新扫描。
- 当前源码未发现 `NSMetadataQuery`、Spotlight provider、持久化文件索引数据库或自动全盘发现路径。Spotlight 可用不代表 MacDevPilot 已经查询 Spotlight。

### 完全磁盘访问入口

- `openFullDiskAccessSettings()` 位于 `AlfredCommandCoordinator.swift:576-588`，使用 `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles` 尝试打开系统设置。打开失败时显示手动路径。
- 设置入口位于 `AlfredSettingsViews.swift:40-47`，accessibility identifier 为 `devpilot.fileSearch.openFullDiskAccessSettings`。
- 成功打开系统设置后只显示“授权由 macOS 完成，返回后仍需手动添加搜索目录”。代码没有把主目录或系统根目录加入 `FileSearchPreferencesStore`，也没有移除 `.ssh`、Keychains、`.env*`、私钥、`.p12`、`.npmrc` 或 `.netrc` 等硬排除。
- 文件动作在 `FileSearch.swift:249-276` 重新打开根目录、重新打开索引命中的目标并执行动作前的身份校验。`FileActionExecutor.perform` 在 `FileAction.swift:68-91` 再次执行 descriptor binding 检查和动作票据检查。

## Findings（未修复）

### 1. 真实 GUI 与 TCC 授权仍未运行

独立 GUI 会话中的设置按钮点击、系统设置页面是否成功跳转、用户实际授予完全磁盘访问后的能力探测均为 **NOT_RUN**。当前产品没有能力状态探测，也不会把“打开设置页面”当作授权结果。

### 2. 真实用户目录与 Spotlight 运行验收仍未运行

真实用户目录选择、目录撤权、Finder 交接、Spotlight 查询、VoiceOver、macOS 14 和 Intel 验收均为 **NOT_RUN**。当前没有 Spotlight provider，因此 Spotlight 运行验收只能在后续 provider 任务中进行。

### 3. 全盘搜索仍未作为产品能力开放

如果未来要提供“全盘搜索”模式，需要单独冻结用户可见范围、取消方式、硬排除、索引持久化与加密、权限撤销、网关禁止外传、性能预算和系统版本验收。当前完全磁盘访问按钮不能替代这项产品决策。

## Verification

- `xcrun swift-format lint --strict apps/mac-devpilot/Apps/MacDevPilot/AlfredSettingsViews.swift apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift` — **PASS**，exit 0。
- `git diff --check` — **PASS**，exit 0。
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter FileSearch` — **PASS**，14 tests in 3 suites。`FileSearchPerformanceTests` 与 `syntheticMetadataSearch()` 按测试标记跳过。
- `xcodebuild -project apps/mac-devpilot/MacDevPilot.xcodeproj -scheme MacDevPilot -configuration Debug -sdk macosx -arch arm64 CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/macdevpilot-fda-settings-check build` — **PASS**，exit 0，输出包含 `** BUILD SUCCEEDED **`。
- 本轮未执行安装、签名、独立 GUI 点击、系统隐私权限变更或真实用户文件读取。
- 本轮未读取 API Key、Keychain、用户文件或敏感目录内容。
