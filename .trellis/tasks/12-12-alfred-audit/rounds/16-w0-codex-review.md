# Round 16 — Codex W0 implementation review

**审计日期：2026-12-13**

**范围：** 只检查当前工作树中 W0 相关差异，以及现有 Clipboard、Smart Break、Settings、Ports/Service confirmation 代码。未修改业务代码，未提交，也未回滚其他改动。

## 结论

**REVISE。** 当前差异可以编译，Core 工作流契约测试通过，Xcode 工程也包含三个新增 App 源文件，但 W0 运行集成仍有两个 High/Medium 级缺口和一个用户可见回归。`/find` 与 `/wf` 默认关闭的静态保证存在。真实面板路由、热键生命周期和四类确认竞争尚未运行验收。

## Findings

### H1 — 新建 ConfirmationArbiter 没有接入现有确认流程

`MaintenanceApplicationCoordinator` 只创建并保留了 `confirmationArbiter`，没有把它传给 `ServiceCatalogModel`、`PortsViewModel`、设置恢复确认或任何 confirmation overlay（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:143-150`）。现有服务和端口流程仍分别维护自己的 `pendingStop` / `pendingConfirmation`，并直接执行各自的 `confirm()`，例如 `PortsViewModel.confirm()` 在 `apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:341-357`。因此 W0 所要求的“全局单槽、owner/proposal 绑定、400ms 冷却、危险动作禁止 Return”只存在于未使用的 App 类型和另一个未接入的 DevPilotCore 值类型，不能阻止服务与端口确认同时存在，也不能统一 Return 语义。

**影响：** 设计宣称的跨服务、端口、工作流确认互斥没有实现。W0 应保持未验收，直到所有危险确认入口共享同一实例并以 proposal ID/owner 完成批准、取消和失焦生命周期绑定。

### M1 — 快速面板提交的剪贴板查询文本被丢弃

`QuickCommandPanelController.submit()` 将纯剪贴板路由的余串传给 `onSearch`（`apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:220-228`），但协调器闭包忽略该参数并只调用无参数的 `clipboardPanel.show()`（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:188`）。`ClipboardPanelController.show()` 每次新建面板并重置 `selection.query`，所以用户在共享面板中输入 `foo` 后按 Return，打开的是空查询历史，用户输入没有被保留（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:27-45`）。

**影响：** 新入口不能完成“共享面板纯剪贴板检索”的基本行为。需要让面板入口接收并应用查询文本，或在打开后显式设置搜索字段并重新筛选。

### M2 — 统一热键注册器吞掉系统占用错误，破坏已有 Clipboard 状态反馈

`GlobalHotKeyRegistry.replaceClipboard` 将所有 `replace` 失败映射为 `.unavailable`（`apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:73-85`）。`register()` 没有把 `eventHotKeyExistsErr` 暴露给调用者（`apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:138-150`）。原 `SystemClipboardHotKey` 会把该错误映射为 `.conflict`，而 Clipboard 设置界面针对 `.conflict` 与 `.unavailable` 显示不同的恢复提示。用户尝试设置一个被其他应用占用的组合键时，现在会看到“无法注册”而非“已被占用”。旧注册会尝试恢复，但状态仍错误地报告为 unavailable。

### M3 — Carbon registry handler 假定回调必在主线程

`GlobalHotKeyRegistry.eventHandler` 无条件调用 `MainActor.assumeIsolated`（`apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:173-189`）。现有 Clipboard handler 明确要求 `Thread.isMainThread`，Smart Break handler则在非主线程转发到 `Task { @MainActor ... }`（`ClipboardHotKey.swift:154-176`、`SmartBreakDetectors.swift:273-303`）。如果 Carbon 将应用事件回调投递到非主线程，新的 registry 会以未满足隔离前提执行主 actor 闭包。需要保留主线程快速路径，并在其他线程异步转发，同时继续用 registration ID 丢弃已注销的迟到事件。

## Scope gates

- `QuickCommandPanel` 默认初始化 `extensionsApproved = false`，协调器也使用默认构造，因此 `/find ` 与 `/wf ` 在当前 W0 App 入口不会被识别。Core `PanelFeatureFlags` 默认值同样为 false，相关测试通过。
- 新增三个文件已同时出现在 `PBXFileReference`、MacDevPilot group 和 `PBXSourcesBuildPhase` 中。无工程成员缺失，且 no-signing Debug Xcode build 通过。
- `git diff --check` 通过。没有执行真实菜单点击、全局热键、IME marked-text、确认竞争或安装 App 验收，因此这些行为仍是 **NOT_RUN**。

## Verification

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Workflow` — **PASS**, 9 tests.
- `xcodebuild -project apps/mac-devpilot/MacDevPilot.xcodeproj -scheme MacDevPilot -configuration Debug -sdk macosx -derivedDataPath /tmp/alfred-w0-review build CODE_SIGNING_ALLOWED=NO` — **PASS**, arm64/x86_64 compilation completed.
- `git diff --check -- apps/mac-devpilot/Apps/MacDevPilot apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj apps/mac-devpilot/Packages/DevPilotCore` — **PASS**.
