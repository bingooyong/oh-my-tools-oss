# MacDevPilot 原生窗口管理功能（Window Management）

## 1. 目标与用户价值

为 MacDevPilot 提供原生、低开销、可恢复的 macOS 窗口管理能力，覆盖四种日常操作入口，帮助开发者在不切换工具链的前提下快速排版窗口：

1. **Loop 风格快捷布局呼出面板 + 实时半透明预览**：通过全局快捷键呼出非激活式视觉布局选择器，浏览常用预设并在目标屏幕上实时预览目标矩形，确认即移动/缩放，取消不改动窗口。
2. **QuickCommand `/win` 内联命令**：在现有 `⇧⌘Space` 工作台中直接输入 `/win` 或 `/win <查询/动作>`（支持中英文模糊搜索、分数与百分比语法），立即对呼出面板前的前台外部窗口执行布局。
3. **Magnet / Vorssaint 风格可定制全局快捷键矩阵与菜单栏快捷操作**：支持为常用预设逐项绑定/解绑/恢复默认全局快捷键，提供同向连按循环（可选）、多屏迁移、每窗口位置撤销/恢复，并在菜单栏弹窗内提供一键布局快捷面板。
4. **设置与恢复体验**：新增独立「设置 → 窗口布局」面板（通过可选 DI 注入），集中展示辅助功能（Accessibility）授权状态与系统设置跳转、启用开关、间距设置、快捷键矩阵、忽略应用列表与异常配置备份恢复。

核心产品原则：
- **默认关闭、零隐性打扰**：首次启动默认 `enabled = false`；关闭时零全局快捷键注册、零定时轮询、零 Accessibility API 调用、零权限弹窗。
- **零空闲 CPU**：本期不安装 `CGEventTap` 鼠标拖拽边缘监听，不启动后台轮询线程或辅助进程。
- **安全可恢复**：绝不误动 DevPilot 面板/Desktop/Dock/菜单栏/全屏或忽略应用；配置损坏时 fail-closed 保留原始字节直到用户确认重置。

## 2. 已确认事实（含 `file:line`）

- 仓库工程基线：`apps/mac-devpilot/MacDevPilot.xcodeproj` 为 Swift 6.0、`SWIFT_STRICT_CONCURRENCY = complete`、`SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`、`MACOSX_DEPLOYMENT_TARGET = 14.0`，Release 构建 `arm64` + `x86_64`（`scripts/build-app.sh:59`, `scripts/verify.sh:27-33`）。
- 应用权限与策略：`apps/mac-devpilot/Apps/MacDevPilot/Info.plist:19-24` 已声明 `LSUIElement = true` 与 `LSMinimumSystemVersion = 14.0`；Auxiliary 辅助功能权限无需额外 entitlement，通过 `AXIsProcessTrusted()` / `AXIsProcessTrustedWithOptions(...)` 按需检测与引导。
- 现有全局热键中心：`apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:12-18, 58, 155-159, 202-204, 231-232` 使用单一 Carbon `DPHK` 事件处理器、`kEventHotKeyExclusive` 和 `canUse(_:for:)` 进行内部冲突仲裁，目前仅监听 `kEventHotKeyPressed`，且 `Owner` 枚举包含 `.clipboard`、`.smartBreak`、`.quickCommand`、`.fileSearch`、`.workflow(UUID)`。另外，`replace(...)`（`170-183`）当前先注销旧热键再注册新热键，需在窗口管理接线时升级为“先注册新键成功再释放旧键”。
- 现有快捷键键表限制：`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartBreakSettings.swift:72-86` 中 `SmartBreakShortcut.supportedKeyNames` 不含方向键（`123..126`）和 `Return`（`36`），`defaultToggle` 位于 `72-73`；不可直接修改以免影响 SmartBreak 既有校验。
- 现有快捷默认值无冲突：剪贴板 `⌘1`（`ClipboardHotKey.swift:5`），快捷命令 `⇧⌘Space`（`CommandPreferencesStore.swift:442`），文件搜索 `` ⌥` ``（`CommandPreferencesStore.swift:444`），智能休息 `⇧⌘P`（`SmartBreakSettings.swift:72-73`），与窗口管理默认 `⌃⌥` 组合键不冲突。
- 现有录制器差距：`ClipboardHotKeyRecorder`（`ClipboardSettingsView.swift:1331-1372`）使用私有 `isRecording` 且无外部挂起回调；`SmartBreak` 录制器位于 `SmartBreakViews.swift:1645-1672`。两者均需接入共享录制挂起租约。
- 焦点捕获基础设施：`PanelFocusTarget`（`ClipboardPanel.swift:54-91`）仅在面板显示前捕获 `application`（未捕获具体 `AX` 窗口），`MenuWindowVisibility.publishVisibility()`（`ServiceMenuView.swift:855-872`）为异步 `Task` 派发。窗口管理必须独立在显示前同步捕获不可变窗口目标（仅在 `enabled == true` 时启用）。
- `/pet` 内联路由范式：`AlfredCommandCoordinator.swift:685-690, 994-1028` 在 `.clipboardSearch`（且 `!clipboardSearchLocked`）分支直接处理 `/pet` 与 `/pet <query>`，无需改动 `PanelMode`（`WorkflowContracts.swift:4-12`）及所有穷尽 `switch` 测试。
- `BuiltInToolsEngine` 契约：`BuiltInToolsEngine.swift:22-83` 定义空态目录；`BuiltInToolsAndTranslationTests.swift` 锁定既有工具输出与数量契约。
- DI 与现有 harness 兼容性：
  - `SettingsWindowController` / `SettingsView`（`SettingsWindowController.swift:83-86, 107-110, 305-336, 485-502`）对 `petSettingsBuilder`、`fileSearchSettingsBuilder`、`workflowSettingsBuilder`、`gatewaySettingsBuilder` 采用 `(() -> AnyView)? = nil` 可选注入模式。
  - `ServiceMenuView`（`ServiceMenuView.swift:23, 265-282, 669, 790`）对 `petQuickBar`、可选入口和 `MenuTab` 采用可选参数默认 `nil`，现有 `NativeSettingsHarness` / `NativePortsHarness` / `VisualV21Harness` 无需破坏性改动。
- 桌宠 0-TCC 静态扫描边界：`apps/mac-devpilot/Tests/NativePetHarness/NativePetHarness.swift:364-410` 扫描 `Packages/DevPilotPetKit/Sources/**/*.swift` 与 `Apps/MacDevPilot/Pet*.swift`，禁止出现 `CGEvent.tapCreate`、`AXUIElement`、`CGWindowListCreateImage`、`addGlobalMonitorForEvents`、`NSAppleScript`。窗口管理代码不得命名 `Pet*.swift` 且不得进入 `DevPilotPetKit`。
- 本地参考实现已验证事实（来源：`vorssaint-utils` 与 `loop`）：
  - 主屏原点翻转：`menuBarScreenTopY` 取 `origin ≈ (0, 0)` 的屏幕 `.frame.maxY`（`WindowLayoutService.swift:2810-2827`），避免依赖 `NSScreen.screens.first`；Loop 同时在多屏 Dock 偏移下修正 `CGDisplayBounds` 与 `visibleFrame`（`NSScreen+Extensions.swift:60-76`）。
  - Electron/Chromium 动画兼容：Vorssaint（`EnhancedUserInterfaceSuspension.swift:12-38`）与 Loop（`Window.swift:640-677`）均挂起应用级 `AXEnhancedUserInterface`；需注意 Vorssaint 的 `resume()`（`36-38`）不做读回校验且 `isEnabled`（`30-33`）将 AX 错误映射为 `false`。DevPilot 采用更严格契约：基于进程实例与 owner token 幂等租约，区分 `false` 与 AX 错误，并读回确认恢复结果。
  - 位置/尺寸写入序列：`position → size → position` 并配合最小尺寸读回与 8pt 容差（`WindowLayoutService.swift:797-866`, `WindowLayoutSupport.swift:376, 832-935`）。需注意 Vorssaint 对 `accepts(.restore)` 返回 `false` 且 `.leftHalf` 容差可能放行全宽矩形，DevPilot 在核心几何层收紧精确边界与 `restore` 验收。
  - macOS 15+ Sequoia 系统原生贴边平铺默认开启（参考假设，含 Separate Spaces 例外）：`com.apple.WindowManager` 的 `EnableTilingByEdgeDrag`、`EnableTopTilingByEdgeDrag`、`EnableTilingOptionAccelerator` 缺失时默认为 `true`（`WindowGestureSupport.swift:648-661`）。

## 3. 功能需求

### FR-1：核心预设矩阵与几何计算（`DevPilotCore` 纯逻辑）
- 支持以下内置布局动作（无 AppKit/AX/TCC 依赖，全量单元测试可覆盖）：
  - **二分**：`leftHalf`、`rightHalf`、`topHalf`、`bottomHalf`
  - **四分角**：`topLeft`、`topRight`、`bottomLeft`、`bottomRight`
  - **三分列**：`leftThird`、`centerThird`、`rightThird`
  - **三分之二**：`leftTwoThirds`、`rightTwoThirds`
  - **居中与最大化**：`maximize`、`center`（默认 80% 宽高居中，可选自定义百分比 `10...100`）、`centerHalf`、`centerTwoThirds`、`restore`（撤销上一帧）
  - **多屏迁移**：`nextDisplay`、`previousDisplay`（按空间排序并环绕，保持当前尺寸并夹紧到目标屏幕可见区，若源窗口铺满则目标屏保持最大化）
  - **自定义分数/百分比矩形**：支持水平/垂直方向 + 分数（`1/2`、`1/3`、`2/3`、`1/4`、`3/4`）或百分比（`10%...100%`）解析，例如 `/win left 1/2`、`/win right 2/3`、`/win center 80%`、`/win top 1/3`。
- 支持外边距（`screenGap`: `0...32` pt，默认 `0`）与窗口间距（`windowGap`: `0...32` pt，默认 `0`），仅在相邻内部边缘扣减 `windowGap / 2`，`maximize`/`center`/`restore`/`nextDisplay`/`previousDisplay` 不扣减内部缝隙。
- 支持 AppKit ↔ AX 坐标无损往返转换，正确处理负 X/Y 副屏、上下左右 Dock 偏移及可选 Stage Manager 预留条（若启用且非自动隐藏）。
- 支持中英文模糊搜索与别名匹配（如 `左半` / `left` / `lh`、`右上` / `top-right` / `tr`、`最大化` / `max`、`居中` / `center`、`下一屏` / `next`、`撤销` / `undo` / `restore`）。

### FR-2：Loop 风格快捷布局呼出面板与实时预览
- 提供独立可配置全局快捷键（默认 `⌃⌥Space`，支持启用/禁用与重新录制）呼出视觉布局面板。
- 呼出**前**立即捕获目标外部应用 PID 与窗口信息（绝不指向 DevPilot 自身面板、Desktop、Dock、`AXFloatingWindow`、`.sheet`、极小窗口 `<= 80×80` 或忽略列表应用）。
- **交互模式（v1 零 `CGEventTap`）**：采用 press-to-toggle 呼出非激活式浮动 `NSPanel`（`.borderless` + `.nonactivatingPanel` + `.canJoinAllSpaces`），支持：
  - 鼠标悬停/点击预设扇区或卡片；
  - 键盘方向键 / `Tab` 移动选择，`↩` 执行，`Esc` 取消并关闭；
  - 若无可用目标窗口或无辅助功能权限，面板中央明确提示原因并提供打开系统设置入口（非弹窗轰炸）。
- **实时半透明预览层**：独立的 `ignoresMouseEvents = true` 非激活浮层（层级低于选择器面板），高亮即将落位的目标屏幕矩形；遵循 `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`（开启减少动态效果时零动画瞬时切换）。

### FR-3：QuickCommand `/win` 内联命令
- 在现有 `QuickCommandPanel` 的 `.clipboardSearch`（非 `clipboardSearchLocked`）模式下，采用与 `/pet` 一致的内联路由处理 `/win` 与 `/win <查询>`。
- 必须覆盖命令：
  - `/win`（展示常用预设、最近动作与撤销项）
  - `/win left 1/2`、`/win right 2/3`、`/win top-left`、`/win max`、`/win center 80%`、`/win next`、`/win undo`
  - 中英文关键词模糊过滤（例如 `/win 左`、`/win 三分`、`/win 居中`、`/win 屏`）
- 仅在 `windowManagement.enabled == true` 且非 `requiresRecovery` 时执行窗口操作；关闭或未授权时候选行清晰展示“前往设置开启 / 授权辅助功能”引导动作（不静默失败、不自动弹 TCC 授权对话框）。
- **焦点契约**：执行 `/win` 命令时必须使用 `QuickCommandPanelController` 在面板出现**前**同步捕获的不可变外部窗口目标（`capturedWindowTarget`；若 `enabled == false` 则跳过捕获，保持 0-AX），绝不能仅依赖 `PanelFocusTarget` 在执行时重新查询窗口（防止 W1→W2 切换竞态），也不得对 `QuickCommandPanel` 或 DevPilot 自身窗口执行缩放。执行后仅在 DevPilot 仍持有前台焦点时恢复至目标应用。

### FR-4：Magnet / Vorssaint 风格全局快捷键矩阵、循环与撤销栈
- 默认分配 17 个不与 DevPilot 现有快捷键冲突的 `⌃⌥` 组合键：
  - `⌃⌥←/→/↑/↓`（左/右/上/下半屏）
  - `⌃⌥U/I/J/K`（左上/右上/左下/右下四分角）
  - `⌃⌥Return`（最大化）、`⌃⌥C`（居中）、`⌃⌥R`（撤销/恢复）
  - `⌃⌥D/F/G`（左/中/右三分列）、`⌃⌥E/T`（左/右三分之二）
  - `⌃⌥⌘→`（下一屏）
  - 呼出面板默认：`⌃⌥Space`
  - 其余预设（`previousDisplay`、`centerHalf`、`centerTwoThirds` 等）默认**未绑定**，避免无故占用系统组合键。
- 所有绑定均通过现有 `GlobalHotKeyRegistry` 统一仲裁，与剪贴板、快捷命令、文件搜索、智能休息、工作流快捷键互斥检测；通过**共享录制挂起租约**覆盖所有录制器（含 `ClipboardHotKeyRecorder` 与 `SmartBreak` 录制器），挂起期间保留逻辑占位表不削弱冲突检测，结束/取消/`Esc`/失焦后按原有效状态恢复。
- 切换绑定采用“先注册新键成功再释放旧键”原子策略，冲突或失败时保留旧键且明确向 UI 反馈回滚状态。
- 当当前前台应用在忽略列表中时，**同时挂起 `windowLayout` 动作热键与 `windowPicker`**，`/win` 与菜单栏亦明确拒绝操作并提示“该应用已在忽略列表中”。
- **可选同向连按循环**（`sideRepeatCyclesThirds`，默认关闭）：开启且上一动作同侧、当前帧与上次结算帧误差 `<= 8pt` 时，`leftHalf → leftTwoThirds → leftThird`（右侧对称），`topHalf` 连按两次 → `maximize`。
- **每窗口撤销/恢复历史**：内存级有界环形栈（每窗口最多 20 帧，键含 `(pid, launchTime, cgWindowID)`），跳过变化 `< 1pt` 的近似帧；仅在显式触发窗口布局动作时按需清理已退出窗口键，零定时清理。

### FR-5：菜单栏快捷面板（Menu Bar Quick Actions）
- 在 `ServiceMenuView` 通过可选参数（默认 `nil`）注入紧凑型「窗口布局」快捷操作区（可切换/展示二分、四分、三分、最大化、居中、下一屏、撤销及打开快捷选择器/设置入口）。
- 不得破坏 `ServiceMenuView` 现有调用点（`V21RestFixtures`、`V21ServicesFixtures`、`NativePortsHarness`、`NativeSettingsHarness`）。
- 菜单栏操作前必须先捕获外部前台应用窗口并在不抢夺焦点的前提下执行，执行失败时在弹窗内给出简洁状态提示。

### FR-6：设置面板（Settings → 窗口布局）
- 通过 `SettingsWindowController` / `SettingsView` 的可选 `windowLayoutSettingsBuilder: (() -> AnyView)? = nil` 注入。
- 内容覆盖：
  1. 总开关（默认关闭），清晰说明关闭时零热键、零轮询、零 AX 调用。
  2. 辅助功能（Accessibility）状态卡：实时显示“已授权 / 未授权 / 已关闭未检测”，提供“打开系统设置 → 隐私与安全性 → 辅助功能”按钮与手动刷新状态按钮（仅用户主动点击时触发系统提示）。
  3. 视觉呼出面板开关与触发快捷键录制、预览开关与外/内间距滑块。
  4. 布局快捷键矩阵（逐项录制、清除、单项/全局恢复默认、冲突提示与自动回滚）。
  5. 忽略应用列表（按 bundle identifier 添加/选择运行中应用/移除）。
  6. 异常恢复区（仅在 `requiresRecovery == true` 时显示）：说明原始配置已保留备份，需用户明确二次确认后才可重置。

### FR-7：AX 执行可靠性与隐私安全不变量
- 所有 AX 调用均在**独立串行后台执行器**（非 MainActor）执行，单元素消息超时 `0.35s`（绝不修改 system-wide 元素超时），整次操作设总截止时间 `1.2s` 并在消息间检查取消与代际号。
- `AXEnhancedUserInterface` 采用**进程实例（PID + 启动时间戳）与 owner token 幂等租约**：仅当明确读到 `true` 并由本模块翻转为 `false` 时才记录待恢复状态（区分 `false` 与 AX 错误）；仅在该实例最后一个 owner 释放且进程实例未复用时写回 `true` 并读回确认。
- 事务性 `position → size → position` 序列（最多 3 次尝试，容差 8pt）与可取消的短时 settle 读回（`0.15s × 2`，绑定显示拓扑代际号）：操作前捕获原始帧，部分失败时尝试回退并保留可撤销记录；`restore` 采用 `peek → apply → commitPop`，失败绝不丢弃撤销项。
- **白名单目标校验（fail-closed）**：强制要求 `kAXRoleAttribute == kAXWindowRole`、`kAXSubroleAttribute == kAXStandardWindowSubrole`、拒绝 `AXSheet`/`AXDialog`/`AXSystemDialog`/`AXFloatingWindow`/modal、要求 CG 窗口层精确等于 `kCGNormalWindowLevel` (`0`)、排除 DevPilot 自身、Desktop、Dock、画中画/通知中心、`<= 80×80`、不可写 `position`/`size`、最小化及全屏窗口，任何关键属性读取失败均拒绝操作。
- 仅使用公开 API（不引入私有 `_AXUIElementGetWindow`）：若 CG 窗口匹配唯一则记录 `windowID` 供撤销历史使用；若 `0` 或多于 `1` 个歧义匹配或进程启动时间不可验证，则跳过历史记录与持久化租约（不使用 `0` 哨兵值）。
- 不读取窗口标题内容上报或落盘，不引入网络请求，不持久化窗口历史或应用快照。

### FR-8：持久化与 Fail-Closed 恢复
- `@MainActor` 序列化存储于 `UserDefaults` 的 `devpilot.windowManagement.preferences.v1`（`Data` JSON envelope，`schemaVersion: 1`，读取上限 `65,536` 字节，`bindings` 固定为以 `WindowLayoutAction.rawValue` 为键的 JSON 对象）。
- 严格解码：通过自定义原始 UTF-8 JSON 预校验器在 `JSONDecoder` 之前**逐层拒绝重复键**（含 `\uXXXX` 转义等价键），并拒绝未知键、缺失键、显式 `null`、未知枚举、非有限浮点数及越界参数。
- 写入前校验 `baseline` 防止并发/外部修改被覆盖；写入后读回校验；任何 `reload`/`save`/`reset` 均触发协调器原子对账（若进入 `requiresRecovery` 立即停用热键与监听）。
- 备份键：`devpilot.windowManagement.recoveryBackup`（保留原始属性列表值/字节，上限 `1,048,576` 字节，读回校验通过前绝不覆盖原键）；达到 1 MiB 上限且无法安全保留原备份时拒绝重置并提示用户手工导出/备份，绝不静默丢弃旧备份。
- 缺失键时返回默认关闭配置（`enabled = false`，零写入、零热键、零 TCC）。

## 4. 可测试验收标准

1. **Core 单元测试（`DevPilotCoreTests`）**：
   - AppKit ↔ AX 往返转换在主屏、左侧负 X 副屏、下方负 Y 副屏、多屏 Dock 偏移下误差 `<= 0.001pt`。
   - 所有内置预设几何计算、`screenGap`/`windowGap`（内部边缘半间距、最大化/居中豁免、可用空间 `< 80×80` 拒绝、`center 10%` 夹紧到 `80×80`）、镜像屏去重、确定性排序、跨屏保持尺寸夹紧、同向循环、精确 `accepts`（`leftHalf` 拒绝全宽矩形、`restore` 对照 `savedRect`）与 20 帧有界撤销栈断言全部通过。
   - `/win` 命令解析覆盖 `left 1/2`、`right 2/3`、`top-left`、`max`、`center 80%`、`next`、`undo`、非法输入/越界百分比拒绝、中英文模糊搜索。
   - `WindowLayoutPreferencesStore` 覆盖缺失默认关闭、JSON 对象黄金样本 round-trip、未知/重复键/显式 `null`/未知枚举/损坏/未知版本/超大载荷/非法类型进入 `requiresRecovery` 且保留原字节、`baseline` 冲突拒绝覆盖、1 MiB 备份上限拒绝重置、备份校验失败阻止重置、确认重置后恢复默认。
   - `WindowLayoutShortcut` 覆盖方向键/Return/空格/字母支持、单 `⌘` 保留键拦截、无修饰键拒绝，且 `SmartBreakShortcut` 既有测试零回退。
2. **App / Harness 与静态门禁**：
   - `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` 通过。
   - 隔离 Window Management harness 验证：默认关闭零热键/零 `AXIsProcessTrusted`/零 AX 调用、跨录制器共享挂起租约（含 `ClipboardHotKeyRecorder` 与 `SmartBreak`）、原子“先新后旧”热键替换与回滚、Loop 呼出面板与预览浮层 `ignoresMouseEvents` / Reduce Motion、`/win` 使用面板呼出前同步捕获的不可变窗口目标（W1→W2 切换竞态保护）且不缩放 DevPilot 自身面板、菜单栏在前台为外部应用时解析实时聚焦窗口（覆盖同应用 W1→W2 切换）且仅在 DevPilot 为前台时回退至激活前快照、角色白名单（拒绝 `AXRole=AXSheet` 与非 `0` CG layer）、忽略应用同时跳过热键/`windowPicker`/`/win`/菜单栏、EUI owner token 并发取消不误恢复与进程复用保护、部分失败保留撤销与 `restore` peek→apply→commitPop、显示拓扑变更取消 delayed settle、`reload()` 进入 `requiresRecovery` 原子注销热键、`SettingsWindowController` / `ServiceMenuView` 未注入可选构建器时兼容旧行为。
   - 既有回归通过：`verify-pet-companion.py`（含 0-TCC 静态扫描无违规）、`verify-settings-window.py`、`verify-smart-break.py`、`verify-alfred-assistant.py`。
   - Xcode `Debug` 与 `Release` 构建通过（`arm64` + `x86_64`，Swift 6 `-warnings-as-errors`）。
3. **跨家族只读代码审计**：Pattern 05 审查无未解决 High 问题。

## 5. 非目标（Out of Scope，本期不做）

- **Phase 2 延后**：`CGEventTap` 拖拽到屏幕边缘吸附（避免常驻全局鼠标 tap 破坏零空闲 CPU，避免与 macOS 15+ Sequoia 默认开启的系统原生贴边平铺冲突，降低 TCC 输入监听足迹）。
- **Phase 2 延后**：长按修饰键触发 Loop 径向手势（需要监听 `kEventHotKeyReleased` 或全局修饰键状态）；本期采用 `⌃⌥Space` press-to-toggle 呼出视觉面板 + 键盘/鼠标选择。
- **本期不做**：自定义拖拽网格编辑器（如 Magnet `Custom Command #01` GUI 画格子）、脚本/URL Scheme/AppleScript 自动化触发、窗口规则自动监听（按应用启动自动排版）、跨设备云同步、窗口快照持久化到磁盘。
- **本期不做**：改写 `BuiltInToolsEngine` 既有工具行为或破坏 `PanelMode` 穷尽枚举；不修改 `DevPilotPetKit` 源码。
