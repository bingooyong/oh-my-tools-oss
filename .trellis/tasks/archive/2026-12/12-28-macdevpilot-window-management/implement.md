# 实施计划与检查清单

## Phase B-1：`core-eng` — `DevPilotCore` 纯逻辑层

- [x] 新增 `WindowLayoutModels.swift`（动作枚举、预设元数据、Rect、Display、CustomSpec、TargetSpec、Settings）
- [x] 新增 `WindowLayoutGeometry.swift`（`menuBarScreenTopY`、`appKitToAX`/`axToAppKit`、`normalizeDisplays` 镜像去重与确定性排序、`screenGap`/`windowGap` 统一取整、可用空间 `<80` 拒绝、`center 10%` 夹紧 `80×80`、跨屏保持尺寸夹紧、Stage Manager 单次预留、同向循环、精确 `accepts` 含 `restoreReference`）
- [x] 新增 `WindowLayoutHistory.swift`（`WindowLayoutProcessIncarnation.launchTimeMicros > 0` 非可选、上层持可选 `incarnation?` 禁 `0` 哨兵、唯一无歧义 `windowID` 键、每窗口 20 帧有界栈、`peek`/`commitPop`、`>=1pt` 变化过滤、按需修剪）
- [x] 新增 `WindowLayoutCommandParser.swift`（`/win` 前缀判断、分数/百分比矩形解析、中英文模糊检索、非法输入拒绝）
- [x] 新增 `WindowLayoutShortcut.swift`（含方向键 `123..126` / `Return` `36` / `Space` `49` / `F1-F12` 的独立键表、校验、`defaultPicker` + 17 项 `defaultBindings`）
- [x] 新增 `WindowLayoutPreferences.swift`（`@MainActor` + `baseline`/`revision` 并发与外部修改保护、`bindings` JSON 对象自定义 `Codable`、自定义原始 UTF-8 JSON 预校验器逐层拒绝重复键（含 `\uXXXX` 转义等价键）/未知键/显式 `null`/非有限数、`devpilot.windowManagement.preferences.v1` schema v1、64 KiB 上限、fail-closed 保留原值、`recoveryBackup` 1 MiB 上限拒绝重置策略与读回校验）
- [x] 新增 `Tests/DevPilotCoreTests/WindowLayoutTests.swift` 覆盖全部黄金 JSON、重复键（顶层/`settings`/`bindings` 及 `\uXXXX` 转义等价键）、几何边界、并发/冲突、严格解码与撤销语义用例
- [x] 验证：`swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`（Xcode 27.3：780/782 通过，含 `WindowLayout` **17/17 PASS**；仅 2 项既有 `IntegrationTools.find()` 环境用例失败）

## Phase B-2：`app-eng` — App 层、AX 引擎、UI 与最小接线

- [x] 在 `GlobalHotKeyRegistry.swift` 扩展 `Owner.windowPicker` / `Owner.windowLayout(WindowLayoutAction)`、`WindowLayoutHotKeyControlling` 协议、`makeWindowLayoutAdapter()`、逻辑占位与活跃注册分离、**先注册新键成功再释放旧键**原子替换、共享 `beginRecordingLease` / `endRecordingLease` 租约
- [x] 在 `ClipboardSettingsView.swift`（`ClipboardHotKeyRecorder`）与 `SmartBreakViews.swift`（SmartBreak 录制器）增加最小录制回调接入共享挂起租约
- [x] 新增 `WindowLayoutAXEngine.swift`（协议抽象支持注入 Fake、**独立串行后台执行器独占 `AXUIElement` 并仅对外暴露 `Sendable` `WindowLayoutTargetHandle` + `1.2s` 总截止时间 + `0.35s` 单元素超时**、公开 API 唯一 CG 匹配窗口 ID、`proc_pidinfo` → `launchDate` → `nil` 进程实例解析、严格角色白名单 `kAXWindowRole`/`kAXStandardWindowSubrole`/精确 `layer == 0`/fail-closed、实例级 owner-token 幂等 `AXEnhancedUserInterface` 租约区分 `false` 与错误并读回确认、事务性 `pos→size→pos` + `0.15s×2` 拓扑感知 settle）
- [x] 新增 `WindowLayoutCoordinator.swift`（默认关闭零热键零 `AXIsProcessTrusted` 零 AX、按需 TCC 检查、偏好 `onStateDidChange` 原子对账、冲突回滚、忽略应用同时挂起热键与 `windowPicker` 且拒绝 `/win`/菜单栏、菜单栏前台为外部应用时解析实时聚焦窗口而仅在 DevPilot 为前台时回退激活前快照、`peek → apply → commitPop` 撤销与部分失败保留可恢复项、条件焦点恢复、同步 `shutdown()`）
- [x] 新增 `WindowLayoutPickerPanel.swift`（Loop 风格 press-to-toggle 非激活选择面板 + `ignoresMouseEvents = true` 半透明实时预览浮层，尊重 `accessibilityDisplayShouldReduceMotion`）
- [x] 新增 `WindowLayoutSettingsView.swift`（总开关、Accessibility 授权卡与手动跳转/刷新、间距滑块、快捷键矩阵与录制/清除/重置、忽略应用管理、异常恢复二次确认与 1 MiB 备份超限引导、紧凑 `WindowLayoutMenuQuickBarView`，并已修复深色模式快捷键胶囊对比度）
- [x] 最小接线：
  - `SettingsWindowController.swift`：新增 `SettingsPane.windowLayout` 与可选 `windowLayoutSettingsBuilder: (() -> AnyView)? = nil`
  - `ServiceMenuView.swift`：新增可选 `windowLayoutQuickBar: (() -> AnyView)? = nil`
  - `QuickCommandPanel.swift`：新增 `onBeforePresent` / `onBeforePresentAsync` 同步/异步窗口捕获回调（受 `canCaptureBeforePresent` 门禁保护）及只读捕获目标透传
  - `AlfredCommandCoordinator.swift`：在 `.clipboardSearch` 增加 `/win` 内联路由（仿 `/pet`）与外部回调
  - `MacDevPilotApp.swift`：构造 `WindowLayoutCoordinator` 并接线 `Settings`、`ServiceMenu`、`AlfredCommandCoordinator`、共享录制租约与 `shutdown()`
  - `MacDevPilot.xcodeproj/project.pbxproj`：登记全部新增 `WindowLayout*.swift`（保持唯一编辑者，`plutil -lint` OK）
- [x] 确保零 `Pet*.swift` 命名与零 `DevPilotPetKit` 改动
- [x] 确认 `xcodebuild` Debug 构建通过（Swift 6 `-warnings-as-errors`，`Debug-arm64` / `Debug-x86_64` / `Release-arm64` / `Release-x86_64` 全部 exit `0`）

## Phase B-3：`verifier` — 隔离 Harness、回归与双架构验证

- [x] 新增 `apps/mac-devpilot/Tests/NativeWindowLayoutHarness/` 与 `apps/mac-devpilot/scripts/verify-window-layout.py`（Fake AX + 临时 `UserDefaults` suite，覆盖关闭态 0-AX/0-`AXIsProcessTrusted`/0-hotkey、EUI owner-token 并发取消与进程复用保护、`proc_pidinfo`→`launchDate`→`nil` 进程实例回退、角色白名单拒绝 `AXSheet`/非 `0` CG layer/混合层/`>=80×80`、忽略应用同时拦截热键/`windowPicker`/`/win`/菜单栏、原子“先新后旧”热键替换与回滚、跨录制器共享挂起租约、Loop 预览与 Reduce Motion、`/win` W1→W2 不可变目标捕获保护、菜单栏外部前台同应用 W1→W2 实时解析与 DevPilot 前台快照回退、部分失败保留撤销与 `restore` peek→apply→commitPop、显示拓扑变更取消 settle、`reload()` 进入 `requiresRecovery` 原子注销、以及 Round 1/2 全部回归断言与浅/深色渲染核验）
- [x] 运行：`python3 apps/mac-devpilot/scripts/verify-window-layout.py`（Xcode 27.3：**19/19 PASS**，`settingsViewRender: PASS`）
- [x] 运行 Core 完整测试：`apps/mac-devpilot/scripts/verify.sh unit`（Xcode 27.3：780/782 PASS，含 `WindowLayout` **17/17 PASS**；仅 2 项既有 `IntegrationTools.find()` 环境用例失败）
- [x] 运行既有回归门禁（Xcode 27.3 全数 PASS）：
  - `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors`（**18/18 PASS**）
  - `python3 apps/mac-devpilot/scripts/verify-pet-companion.py`（**PASS**，含 0-TCC 静态扫描）
  - `python3 apps/mac-devpilot/scripts/verify-settings-window.py`（**PASS**）
  - `python3 apps/mac-devpilot/scripts/verify-smart-break.py`（**PASS**）
  - `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py`（**PASS**）
- [x] 运行双架构构建、打包与冒烟（`Debug` + `Release`，`arm64` + `x86_64`）：`apps/mac-devpilot/scripts/verify.sh build`（4/4 PASS）、`verify.sh bundle`（PASS）、`verify.sh smoke`（PASS）
- [ ] 真机辅助功能（AX）与多显示器物理热键验收

## Phase C：审查门禁与收尾

- [x] `red-team` 执行 Pattern 05 跨家族只读代码审计（两轮修订 + 8 项 R2 加固后 **APPROVED，0 open High/Med**）
- [x] 发现的 High/Med 问题已由对应所有权角色修复并重跑验证（`C11` `ClipboardController.swift:282–288` 登记为既有代码后续跟进项）
- [x] 更新 `.trellis/spec/mac-devpilot/native/window-management.md` 并在 `.trellis/spec/mac-devpilot/native/index.md` 添加索引指针

## 回滚点

1. **运行时回滚**：设置中关闭「窗口布局」总开关，立即注销全部热键/监听并释放 EUI 挂起记录。
2. **数据回滚**：异常存储值始终保留原字节；重置前写入 `devpilot.windowManagement.recoveryBackup` 并读回校验。
3. **代码回滚**：仅回退本次新增 `WindowLayout*.swift` 与 8 个现有最小接线文件（及 `project.pbxproj`）中的增量改动，不波及既有工具与用户数据。
