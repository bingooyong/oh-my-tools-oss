# 实施计划与检查清单（Pack A + 窗口极简循环）

## Phase B-1：`core-eng` — `DevPilotCore` 纯逻辑层

- [x] 新增 `KeepAwakeModels.swift`（`KeepAwakePreset`、`KeepAwakeBatteryPolicy` 严格 `Codable`、`KeepAwakePowerStatus`、`KeepAwakeStopReason`、`KeepAwakeSchedule`、`KeepAwakeCommandParser`）
- [x] 新增 `URLCleanerEngine.swift`（原始切片保留 `&&`/空值/重复/flag/`%2F`/`%26`/`+`/`#fragment`、参数名严格单次 `%XX` 解码、`utm_` 非空后缀、域名限定 `si`/`spm`、严格 `http`/`https`/禁 userinfo/8 KiB/NUL/Unicode 空白与控制字符校验）
- [x] 更新 `WindowLayoutShortcut.swift`（`supportedKeyNames` 新增 `51: "⌫"`，新增 `minimalCyclePicker` 与 6 动作 `minimalCycleBindings`）
- [x] 更新 `WindowLayoutModels.swift`（新增 `WindowLayoutCycleMode`、`WindowLayoutSettings.cycleMode` 向前升级兼容编解码、同步 `sideRepeatCyclesThirds`）
- [x] 更新 `WindowLayoutPreferences.swift`（`WindowLayoutStrictJSONValidator` 支持可选 `cycleMode`，继续拒绝重复键含 `\uXXXX`、未知键、缺失既有 10 键、显式 `null`）
- [x] 更新 `WindowLayoutGeometry.swift`（保留既有 `effectiveAction(...)` 不变，为 `.custom` 边缘轴统一应用 `windowGap`，新增 `WindowLayoutCycleState` 分离 `attemptedStepIndex` 与 `settledRect` 及 `effectiveTargetSpec(...)`）
- [x] 新增 `Tests/DevPilotCoreTests/PackACoreTests.swift` 并补充 `WindowLayoutTests.swift`
- [x] 验证：`swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter "PackA|WindowLayout"`（**28/28 PASS**；`"PackA|WindowLayout|Clipboard"` **123/123 PASS**）

## Phase B-2：`app-eng` — App 层、UI 与最小接线

- [x] 新增 `KeepAwakeController.swift`（公开 `IOPMAssertionCreateWithName` + `IOPSNotificationCreateRunLoopSource` 返回 `Bool` 降级提示 + `Unmanaged` 平衡释放 + 桌面 Mac 无电池安全处理、`ContinuousClock` + `until` 唤醒/时钟变更重检 + DST 规则、激活即查电量、`allowDisplaySleep` 就地替换不断档、`generation` 守卫、`KeepAwakeStrictJSONValidator` / `devpilot.keepAwake.preferences.v1` schema v1 / 4 KiB / fail-closed 恢复备份、默认未激活 0 断言/0 定时/0 监听、同步 `shutdown()`）
- [x] 新增 `KeepAwakeViews.swift`（`KeepAwakeMenuCardView` 对标参考截图胶囊 + `直到…` + 可展开选项 + 明确说明不含合盖防休眠；`KeepAwakeSettingsView`）
- [x] `GlobalHotKeyRegistry.swift`：新增窗口布局**组替换事务**（按 chord 索引复用 token 支持 `leftHalf ↔ rightHalf` 零抖动互换、全量校验 + 先注册新键 + 任一失败回滚 + 落盘后释放移除旧键；区分忽略应用暂停与录制挂起）
- [x] 剪贴板自动清空与 URL 净化接线：
  - `ClipboardPasteboard.swift`（新增 `clearContents() -> Int`）
  - `ClipboardPreferences.swift`（`ClipboardAutoClearDelay`、`autoClearDelay`、`autoClearOnSleepOrLock`）
  - `ClipboardController.swift`（单次延时校验 `changeCount` 且记录 `clearContents()` 返回值防重 arm、分别监听 `willSleep`/`screensDidSleep`/`com.apple.screenIsLocked`/`sessionDidResignActive`、**绝不删历史**、诚实说明 TOCTOU 边界、`shutdown()` 清理）
  - `ClipboardSettingsView.swift`（自动清空设置行、采集暂停说明与边界文案）
  - `ClipboardPanel.swift`（`.transform` 动作页按需「净化链接」按钮，前置 `ClipboardSecretScanner` 复检并说明常规复制非 transient）
- [x] `DevPilotShortcutSettings.swift`：新增可选 `windowLayout`（封装 `@ObservedObject` 子视图实时刷新）/ 跳转回调、搜索过滤框（含 `panelKeys` 过滤隐藏）、冲突计数横幅（含 `clipboard.hotKeyStatus`）、窗口布局与工作流快捷键只读聚合分组
- [x] `WindowLayoutCoordinator.swift` / `WindowLayoutSettingsView.swift`：切至 `effectiveTargetSpec(...)`（最小尺寸拒写仍推进游标防卡死）、`cycleMode` 选择器、一键「极简循环预设（仅 7 键）」与「完整 Magnet 预设（17 键）」走组替换事务
- [x] 最小 DI 与路由接线：
  - `ServiceMenuView.swift`（可选 `keepAwakeQuickCard: (() -> AnyView)? = nil`）
  - `SettingsWindowController.swift`（`SettingsPane.keepAwake` 与可选 `keepAwakeSettingsBuilder: (() -> AnyView)? = nil`）
  - `AlfredCommandCoordinator.swift`（`workflowShortcutSummaries()`、内联 `/awake` 与 `cleanurl ` 路由；`Return` 与 `⌘C` 均走 `copyCleanedURLIfSafe`）
  - `MacDevPilotApp.swift`（构造 `KeepAwakeController`、菜单栏激活徽章、全部 DI 与 `shutdown()`）
  - `MacDevPilot.xcodeproj/project.pbxproj`（唯一编辑者，登记 `KeepAwakeController.swift` 与 `KeepAwakeViews.swift`）
- [x] 确认零 `Pet*.swift` / `DevPilotPetKit` 改动、零 `sudoers` / `pmset` / `CGEventTap` / 私有框架引入

## Phase B-3：`verifier` — 隔离 Harness、回归与双架构验证

- [x] 新增 `Tests/NativePackAHarness/*` 与 `scripts/verify-pack-a.py`（Fake IOKit/Power/Pasteboard/NotificationCenter，含 `KeepAwake*.swift` / `URLCleaner*.swift` / `Pet*.swift` 静态 TCC/私有框架扫描，验证全部新不变量 + 9 张 Dark/Light PNG 截图核验）
- [x] 运行 `python3 apps/mac-devpilot/scripts/verify-pack-a.py`（审计后 **11/11 PASS**，`renderStatus: PASS`）
- [x] 运行 `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter "PackA|WindowLayout"`（**28/28 PASS**；`"PackA|WindowLayout|Clipboard"` **123/123 PASS**）
- [x] 运行既有回归：`verify-window-layout.py`（**19/19 PASS**）、`verify-pet-companion.py`（**PASS**）、`verify-clipboard-sampler.py`（**PASS**）、`verify-smart-break.py`（**PASS**）、`verify-alfred-assistant.py`（**PASS**）、`DevPilotPetKit`（**18/18 PASS**）；注：`verify-settings-window.py` 审计前于 `01:41:23Z` **PASS**，审计后重试因宿主 macOS 拒绝为 `LSUIElement` harness 抢占前台（`active=false, policy=1`）未在 2.5s 内成为 key window，待空闲前台环境复跑
- [x] 运行双架构构建：`apps/mac-devpilot/scripts/verify.sh build && bundle && smoke`（审计后 **4/4 build + bundle + smoke 全 PASS**）

## Phase C：代码审计与收尾

- [x] `red-team` 执行 Pattern 05 跨家族只读代码审计（**APPROVED，0 open High/Med** — `pack-a-code-review-01.md` + `-02.md`）
- [x] 修复全部 **PA01–PA08**（1 High + 5 Med + 2 Low）并重跑受影响测试（非阻塞项 `KeepAwakeController.swift:852–868` 已记录）
- [x] 新建 `.trellis/spec/mac-devpilot/native/keep-awake-and-quick-tools.md`，更新 `window-management.md` 与 `index.md`

## 回滚点

1. 运行时：停止 Keep Awake 立即释放断言；自动清空默认关闭；URL 净化零后台状态。
2. 数据：剪贴板与窗口布局偏好均向前升级兼容，保存时保持 `cycleMode` 与 `sideRepeatCyclesThirds` 语义一致（不宣称旧版二进制降级兼容）。
3. 代码：全部新增视图经可选 DI 注入（默认 `nil`），可无痛回退。
