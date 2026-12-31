# Codex 仓库架构研究：Alfred 文件搜索复刻

- 研究范围：只读检查当前 `apps/mac-devpilot`、相关 Trellis 规范、Phase 0 交接和本任务 PRD；没有读取秘密文件、用户凭据、Keychain 内容或真实业务配置。
- 研究日期：2026-12-12。
- 目标任务：为本任务的 `design.md` / `implement.md` 提供已实现边界、可复用接口、约束、测试入口和依赖关系。

## 1. 当前模块边界

### App 壳与生命周期

`MacDevPilotApp` 是 SwiftUI `MenuBarExtra(.window)` 菜单栏入口；菜单同时把 `ServiceCatalogModel`、`PortsViewModel`、`SmartBreakController` 和剪贴板打开动作注入 `ServiceMenuView`，设置入口使用 Command-逗号（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:6-29`）。

`MaintenanceApplicationCoordinator` 是主 actor 的组合根，构造维护偏好、服务 dashboard/catalog、登录项、Smart Break、`ClipboardController`、`ClipboardPanelController` 和 `SettingsWindowController`；剪贴板目录位于 `~/Library/Application Support/MacDevPilot/Clipboard`（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:85-139`）。这意味着文件搜索若加入 App，应在组合根接入独立模型/面板，不能把文件搜索状态塞入剪贴板 repository 或服务 catalog。

Coordinator 已有展示仲裁：Smart Break 警告/休息、服务停止确认、端口确认或设置恢复确认出现时，剪贴板面板关闭；应用退出同步关闭面板、停止剪贴板和取消后台任务（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:184-227`）。文件搜索面板若复用该入口，必须明确与这些确认面的优先级，不能在窗口失焦时取消正在进行的高危确认。

### Clipboard 面板现状

现有 `ClipboardPanelController` 是一个独立 `NSWindowController`，创建 780×520 的 `NSPanel`、搜索输入框和 SwiftUI split-pane `ClipboardHistoryView`；面板关闭使用 `animationBehavior = .none`，并保留键盘事件处理（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:8-126`）。

其键盘契约是剪贴板专用：Escape 关闭、Command-C/Command-1…9 复制、Return 复制、上下箭头移动；输入法 marked text 时不拦截候选导航（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:181-249`）。因此它可复用为“无动画、焦点回退、键盘事件交给 AppKit”的面板壳参考，但 `ClipboardPanelSelection`、`results` 和 `copySelected()` 都绑定 `ClipboardEntry`，不能直接当作通用文件搜索模型（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:174-293`）。

面板复制成功后的严格顺序是：先 `orderOut`、恢复上一个窗口/应用焦点，再拆 contentView、close、清理全尺寸预览；复制失败则保留面板（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:135-167`, `252-259`）。该顺序是可复用的交互约束，文件动作也应把失败留在面板内，不能以“打开失败”导致整个面板状态被静默清除。

### DevPilotCore 与运行时

`Packages/DevPilotCore` 是 macOS 14+、Swift 6 的独立 SPM library，依赖 Yams 固定 revision；测试 target 在同一 package 内（`apps/mac-devpilot/Packages/DevPilotCore/Package.swift:1-21`）。Core 包含配置、服务 catalog、进程执行、端口审计、剪贴板存储/策略、Smart Break 等领域组件；App 层包含 AppKit/SwiftUI 面板、Pasteboard、HotKey 和 Settings。

服务 catalog 的公共边界是 `ServiceCatalogControlling`：`updateConfiguration`、`observe`、`start`、`prepareStop`、`stop`、`cancelStop`；观察结果明确是展示证据而非授权（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:3-19`, `94-131`）。`ServiceCatalogModel` 以稳定 service ID 管理加载、配置刷新、可见服务、单服务并发、信任 revision 和停止提案（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:4-35`, `65-118`, `196-255`）。文件搜索不应复用 service catalog 的 `ServiceDefinition` 作为文件条目；可复用的是“稳定 ID + 快照/revision + 展示证据与执行能力分离”的边界思想。

## 2. 可复用接口和适配模式

### 通用面板/输入

- `ClipboardPanelController` 的 `NSPanel` 创建、焦点快照/回退、同步 dismiss 顺序和 AppKit `NSEvent` 路由可作为文件搜索面板的壳层参考（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:8-126`, `135-167`, `181-249`）。
- `ClipboardPanelSelection` 的 query/filter/selected-ID 状态形状可作为参考，但必须换成文件搜索专用的 `FileSearchQuery`、scope、sort、preview 和 action 状态（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:281-293`）。
- `MaintenanceApplicationCoordinator.showClipboard()` 的 modal guard 可作为新面板接入点参考（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:182-206`）。

### 受控执行/文件动作

`CommandSpec` 是结构化命令请求，含 executable URL、argv、工作目录、环境变更、timeout、outputLimit；`ServiceAdapter` 的 `discover/probe/supportedActions/perform` 分离发现、观察和动作（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:13-20`, `31-50`）。这适合指导“打开文件、在 Finder 显示、复制路径”等动作的 typed intent，但当前仓库没有文件动作协议。

`CommandPolicy` 负责允许的 executable URL、环境和 token 约束；`ProcessExecutor` 只执行 policy 批准的进程，禁止 shell 组合，并有输出上限、超时/取消和子进程监督（`.trellis/spec/mac-devpilot/native/processes.md:10-25`, `74-82`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:1-32`）。文件搜索 MVP 应优先使用 `NSWorkspace`/Finder API 或 typed AppKit action；若未来需要 CLI（如 `mdfind`），必须通过 `CommandPolicy` + `ProcessExecutor`，不能拼接 shell 字符串。

### 配置、快照和故障闭合

配置模型以 schema 版本、全局设置、工具路径和服务定义组成；`ConfigurationValidator` 拒绝未知 schema、重复 ID/身份、越界输出/超时、未确认停止等危险值（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationModels.swift:21-55`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:3-32`, `49-89`）。`ConfigRepository` 先验证私有目录身份，保留 last-good、使用 revision digest 做冲突检测，导入前完整解码，导出时禁用服务并脱敏 argv/environment（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:74-117`, `119-179`）。文件搜索的索引范围/排除目录/排序配置应采用独立版本化设置和 fail-closed 恢复，不能把用户路径直接塞入现有服务 YAML。

### 当前剪贴板可复用的协议

`ClipboardPasteboard` 是可注入的 main-actor 协议，抽象 changeCount、权限、snapshot、文本/图片 restore；`ClipboardBoardSnapshot` 只把受控读取闭包交给 controller（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPasteboard.swift:16-49`）。这为文件搜索测试所需的 fake board/fixture 注入提供了模式，但不应让文件搜索读取系统剪贴板内容。

`ClipboardHistoryRepository` 是 actor，串行化 list/record/pin/retention/disk 操作，并按 kind 过滤查询；`ClipboardEntry.searchableText` 和 `ClipboardCapturePolicy.matchesSearch` 仅实现大小写不敏感的简单字符串搜索（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift:169-193`, `267-277`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:101-111`）。这只能复用“actor + 查询 DTO + 可注入时钟/ID”的形状，不能当作文件索引：没有路径层级、通配、内容索引、Spotlight、权限书签或排序接口。

## 3. 文件搜索目标能力的仓库现状

- 文件搜索/目录导航/预览/文件动作的产品接口：**仓库未发现**。`apps/mac-devpilot` 中没有 `FileSearch`、`QuickCommandPanel`、文件索引 actor、Spotlight/`NSMetadataQuery`、安全作用域书签或 Finder/open-file action abstraction（截至本研究扫描的源码与测试）。
- 通用命令面板：**仓库未发现**。Phase 1a 计划中的 `QuickCommandPanel` 只在规划文档出现，尚未实现（`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:250-267`; `PHASE0-HANDOFF.md:63-67`）。
- 现有剪贴板搜索是历史条目字符串匹配，不支持文件路径层级或内容全文索引（`ClipboardHistoryRepository.swift:267-277`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:106-111`）。
- Spotlight/`NSMetadataQuery` 适配：**仓库未发现**；需要在新任务中单独研究 macOS 14/15 API、索引可用性、权限失败与取消。
- 最近文档/文件缓冲区/沙箱 security-scoped bookmark：**仓库未发现**。
- 当前 App 是 accessory 菜单栏应用，状态项只显示图标并保留 accessibility label（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:32-59`）；文件搜索入口需要沿用该产品形态，不能假设已有 Dock 主窗口。

## 4. 任务规范与安全约束

- 剪贴板捕获默认关闭；`captureKind` 只接受单条 eligible item，拒绝 concealed/transient/autogenerated、密码管理器来源、`public.file-url`/promised file、RTFD、PDF；图片尺寸、像素和 bytes 有上限（`.trellis/spec/mac-devpilot/native/clipboard.md:1-19`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:9-38`, `44-99`）。因此“从剪贴板复制文件路径”不能被误当作文件内容采集；文件搜索应有自己的输入来源和权限边界。
- 文本捕获上限 64 KiB，统一经过 `ClipboardSecretScanner`；扫描器只返回 rule ID，不返回匹配明文，规则预编译且有 64 KiB/<100 ms 对抗测试约束（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:101-104`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:3-16`, `54-115`; `.trellis/spec/mac-devpilot/native/clipboard.md:160-167`）。文件内容预览若未来读取文本，应单独定义 byte cap、encoding、secret redaction 和“不落盘”策略，不应直接把文件内容写入剪贴板历史。
- Phase 0 图片 sanitizer 严格遍历 PNG，移除文本/EXIF/未知 ancillary chunks，并拒绝包含 `otpauth://` 或 `otpauth-migration://` QR 的图像（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardImageSanitizer.swift:5-30`, `82-102`; `.trellis/spec/mac-devpilot/native/clipboard.md:169-173`）。这条门禁只约束剪贴板图片存储，不能推断文件预览已经具备相同保护。
- 进程/命令执行必须通过 policy、结构化 argv、受控环境、输出上限和有限 fixture；严禁真实生产 dsh/Colima/3080 作为测试夹具（`.trellis/spec/mac-devpilot/native/processes.md:10-25`, `74-82`）。
- 文件搜索的“打开/显示 Finder”应区分只读观察与动作；任何 shell/脚本动作都必须显式授权并绑定 typed target，不能把搜索结果路径拼成任意命令。

## 5. 与剪贴板和 Phase 0 的依赖关系

1. **共享面板交互，不共享数据存储**：可复用剪贴板面板的 AppKit window lifecycle、同步关闭、焦点 handback、IME marked-text 检测和缓存 revision；文件搜索应拥有独立 model/repository/index actor（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:8-20`, `181-219`, `340-357`）。
2. **共享安全思维，不共享秘密扫描结论**：文件内容搜索/预览若触及敏感内容，必须复用或适配 Phase 0 的 bounded redaction 规则，但不能把“剪贴板 `permitsText` 通过”当作文件读取授权（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:101-111`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:15-52`）。
3. **共享 off-main 约束**：剪贴板图片 normalize 和 preview decode 明确移出主 actor，并在 await 后复查 generation/changeCount/permission（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:624-679`; `.trellis/spec/mac-devpilot/native/clipboard.md:85-132`）。文件索引、内容搜索和预览也应采用可取消后台任务、generation/revision 防 stale publish 的模式。
4. **共享 Phase 0 验收门禁**：Phase 0 已合并 L1 DiagnosticRedactor、L2 ClipboardSecretScanner、L3 PNG/QR sanitizer、L4 signing matrix；Core 592 tests/54 suites、签名脚本 39 tests、clipboard sampler 53 assertions 已通过，但 EXP-01 Keychain GUI 测量仍 NOT_RUN（`docs/mac-devpilot/PHASE0-HANDOFF.md:10-20`, `37-49`）。新任务不能把这些结果扩展成“文件搜索已安全”或“Keychain 已验证”。
5. **共享资源/窗口仲裁**：Coordinator 会在 Smart Break/服务/端口/恢复确认时关闭剪贴板面板（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:192-205`）；文件搜索面板必须纳入同一仲裁策略，避免覆盖确认面或在确认执行中被失焦销毁。

## 6. 测试入口和已知限制

- Core 单元测试位于 `apps/mac-devpilot/Packages/DevPilotCore/Tests`；Xcode UI/集成测试位于 `Tests`，测试 README 说明 SPM 只发现 package 内的 Core tests（`apps/mac-devpilot/Tests/README.md:1-5`）。
- 基础验证入口：`scripts/verify.sh unit` 执行 `swift test --package-path Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`；`build` 构建 Debug/Release × arm64/x86_64；`native-ui` 运行 `MacDevPilotUITests`；`all/contract/integration/ui` 当前明确返回 BLOCKED（`apps/mac-devpilot/scripts/verify.sh:19-38`, `49-64`; `scripts/verify-native-ui.sh:16-24`）。
- 现有剪贴板专用入口：`verify-clipboard-sampler.py` 编译 `ClipboardController.swift`、`ClipboardHotKey.swift`、`ClipboardPasteboard.swift`、`ClipboardPreferences.swift` 加 `NativeClipboardHarness`，要求先有 Core Debug library（`apps/mac-devpilot/scripts/verify-clipboard-sampler.py:1-18`, `20-65`）。
- 相关 Core 测试文件包括 `ClipboardHistoryTests.swift`、`ClipboardSecretScannerTests.swift`、`ClipboardImageSanitizerTests.swift` 以及 redaction/process/config tests；文件搜索新增测试应优先放在 DevPilotCoreTests，涉及 AppKit 面板再新增独立 Native harness，而不是驱动用户安装 App。
- 真实全局快捷键、macOS 14 硬件、沙箱/权限书签和 retained-panel 长稳 CPU 尚未由现有剪贴板 harness 证明（`.trellis/spec/mac-devpilot/native/clipboard.md:64-75`）。文件搜索的 Spotlight 权限、实际 Finder/预览行为也属于独立验收门，不能用现有单测或离屏截图替代。

## 7. 面向后续设计的结论

- 先设计独立的 `FileSearchIndex`/`FileSearchQuery`/`FileSearchResult`/`FileAction` 协议和可注入 fake；不要复用 `ClipboardHistoryRepository` 的文本条目模型。
- 先复用 `ClipboardPanelController` 的 panel/focus/IME/keyboard 经验，再抽取通用 shell；当前仓库没有已经抽象出的 `QuickCommandPanel`。
- 将索引发现、查询、预览和动作拆开：索引/搜索可取消且 bounded，预览只读，动作使用 typed target + `NSWorkspace` 或 `CommandPolicy`，失败保留可见错误。
- 明确 MVP 的权限/排除目录/性能预算/取消语义，再决定 Spotlight 与文件枚举的适配；这些能力在仓库中均未实现，属于新设计和新测试范围。
