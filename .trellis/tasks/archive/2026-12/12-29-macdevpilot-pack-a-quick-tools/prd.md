# MacDevPilot 效率包 A 与窗口极简循环（Pack A + Repeat Cycle）

## 1. 目标与用户价值

在不增加任何 TCC 权限（**+0 TCC**）、不引入任何常驻后台轮询或私有/提权 API 的前提下，为 MacDevPilot 补齐四项高频日常能力并收口现有设置孤岛：

1. **防休眠 Keep Awake 核心版（对标参考截图）**：一键点击预设时长胶囊（`15m / 30m / 1h / 2h / 4h / 8h / ∞ / 直到…`）防止 Mac 在编译、部署或长任务期间休眠，支持允许显示器单独休眠、低电量自动停止与菜单栏图标徽章，并可通过 `/awake` 命令操控。
2. **剪贴板定时自动清空 + 按需 URL 净化**：系统剪贴板可按延时（`1/5/15/30 分钟`）或休眠/锁屏自动清空（严格校验 `changeCount` 且**绝不删除已保存历史**）；URL 净化仅在按需调用（`cleanurl <url>` / 剪贴板动作页）时剥离常见跟踪参数，零轮询零误改。
3. **统一快捷键总览（`DevPilotShortcutSettings`）**：将分散的 `WindowLayout`（呼出面板 + 已绑定动作）与已批准 `Workflow` 全局热键汇总到「设置 → 快捷键」，提供搜索过滤、实时注册/冲突状态与一键跳转对应设置页。
4. **窗口布局连按循环升级与极简预设（“少一些快捷键”）**：在保持完整 17 键 Magnet 预设的同时，新增 `WindowLayoutCycleMode`（`.off` / `.thirds` / `.quarters`）与一键 **「极简循环预设（仅 7 键）」**，用少量方向键连按即可覆盖二分、三分、四分、三分之二与多档居中。

核心安全与性能承诺：
- **100% 公开 API、+0 TCC**：不使用 `sudoers` / `pmset disablesleep`（合盖不休眠）、不使用鼠标微动（`CGEvent`）、不使用 `CGEventTap`、不使用私有 `SkyLight`/`login.framework`。
- **默认关闭 / 未激活零开销**：Keep Awake 默认未激活（0 电源断言、0 定时器、0 电源通知源）；剪贴板自动清空默认关闭；URL 净化纯按需执行。

## 2. 已确认事实（含 `file:line`）

- `ServiceMenuView`（`apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:23-25, 44, 674-686, 802`）：已采用可选 `petQuickBar` / `windowLayoutQuickBar`（默认 `nil`）注入模式；`MenuTab` 为 `[.services, .ports, .smartBreak]`。
- `SettingsWindowController`（`apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:89, 113, 320-350, 513-531`）：13 个 `SettingsPane` 均采用 `(() -> AnyView)? = nil` 可选 DI，未注入时自动隐藏对应侧栏项且不破坏既有 harness。
- `DevPilotAppearance.swift:3-95`：已内置 4 套主题、浅/深/跟随系统、3 档密度与 3 档菜单栏宽度（400/480/540），无需重复建设。
- `DevPilotShortcutSettings.swift:1-120`：目前仅展示 4 个启动器（剪贴板历史、快捷命令、文件搜索、前台屏保），尚未聚合 `WindowLayout` 与已批准 `Workflow` 快捷键；全仓仅 `MacDevPilotApp.swift:272` 与 `Tests/VisualV21Harness/V21SettingsFixtures.swift:28` 两处调用点。
- `ClipboardPreferences.swift:4-47, 78-105`：`ClipboardSettings` 的 `init(from:)` 已通过 `value(_:default:)` 支持新增可选 v1 字段（缺失时继承默认值，显式 `null` 拒绝）；存储键为 `devpilot.clipboard.preferences.v1`（`64 * 1024` 字节内联上限校验，无独立 `validate()`/`maxStoredBytes` 成员）。
- `ClipboardPasteboard.swift:42-52`：`ClipboardPasteboard` 协议当前含 `changeCount`、`permission`、`snapshot()`、`restore(...)`，尚无 `clearContents()` 方法；`ClipboardPanel.swift:668-678` 已具备 `.applyTransform` 动作页，调用 `deliver(...)` 执行常规复制/粘贴（不附带 transient/concealed 标记）。
- `AlfredCommandCoordinator.swift:130-132, 577-605, 672-679, 705-732`：已维护 `workflowHotKeys` 与 `workflowHotKeyErrors`，且在 `.clipboardSearch` 分支支持内联 `/pet` 与 `/win` 路由（无需修改 `PanelMode` 或 `BuiltInToolsEngine.emptyStateCatalog()` 既有断言）。
- `WindowLayoutModels.swift:294, 362-440`、`WindowLayoutPreferences.swift:241-330`：`WindowLayoutSettings` 当前固定校验 10 个字段并通过 `WindowLayoutStrictJSONValidator`（纯 Swift RFC 8259 原始 UTF-8 解析器，不使用 `JSONSerialization`）严格拒绝重复键（含 `\uXXXX`）、未知键、缺失键与显式 `null`。
- `WindowLayoutShortcut.swift:24-65`：`supportedKeyNames` 当前不含 `Delete/Backspace` 键码 `51`（新增极简预设 `⌃⌥⌫` 撤销前必须补充）。
- `WindowLayoutGeometry.swift:317-349` 与 `WindowLayoutTests.swift:310-376`：既有 `effectiveAction(...)` 已受单元测试覆盖，需保持签名与语义兼容；`WindowLayoutGeometry.targetRect(for:)` 与 `accepts(...)` 已完整支持 `.custom(WindowLayoutCustomSpec)` 的 `.left/.right/.top/.bottom/.center` 轴。
- `WindowLayoutCoordinator.swift:628-636`：执行布局时读取 `store.settings.sideRepeatCyclesThirds` 并调用 `effectiveAction(...)`；`WindowLayoutPickerPanel.swift:412-435` 对 `WindowLayoutAction` 有穷尽 `switch`。
- `NativePetHarness.swift:364-410`：0-TCC 静态扫描覆盖 `Packages/DevPilotPetKit/Sources/**/*.swift` 与 `Apps/MacDevPilot/Pet*.swift`。本期所有新增文件不得命名 `Pet*.swift` 且不改动 `DevPilotPetKit`。

## 3. 功能需求

### FR-1：Keep Awake 核心版（0 TCC、纯公开 IOKit）
- 后端使用公开 `IOKit.pwr_mgt`：`IOPMAssertionCreateWithName` / `IOPMAssertionRelease`（`kIOPMAssertionTypePreventUserIdleSystemSleep` 与可选 `kIOPMAssertionTypePreventUserIdleDisplaySleep`）。
- **明确不含**：`sudoers` / `pmset disablesleep` 合盖不休眠、鼠标微动（`CGEvent`）。
- **时长胶囊预设**：`15 分钟`、`30 分钟`、`1 小时`、`2 小时`、`4 小时`、`8 小时`、`∞（持续）`、`直到…`（本地时间选择器，若选定时间早于当前时刻则默认顺延至次日同一时刻）。再次点击当前激活胶囊立即停止。
- **选项**：
  - `允许显示器休眠`（默认 `false`，即默认同时防系统休眠与防显示器休眠；开启后仅持系统防休眠断言）。
  - `低电量自动停止`（默认 `true`，阈值默认 `20%`，可配置 `10% / 15% / 20% / 25% / 30%`）：仅在激活期间注册事件驱动的 `IOPSNotificationCreateRunLoopSource` + `IOPSCopyPowerSourcesInfo` 读取电源状态（**0 轮询**；无电池的桌面 Mac 视为 `isOnBattery = false`）；激活当下立即读取一次状态，若通知源注册失败则明确展示降级警告；当处于电池供电且电量 `<= 阈值` 时自动释放断言并记录停止原因。
  - `状态栏图标徽章`（默认 `true`）：仅在激活时于 `MenuBarIcon` 右上角显示静态语义徽章与无障碍标签（不跑常驻每秒文本计时器，避免空闲唤醒）。
- **时钟、休眠与生命周期安全**：
  - 默认未激活（0 断言、0 定时器、0 电源通知源、0 偏好写入）。
  - 相对时长（`15m..8h`）使用跨休眠单调时钟（`ContinuousClock`）计算到期；`直到…` 使用绝对 `Date` 并在系统唤醒（`NSWorkspace.didWakeNotification`）与系统时钟变更（`NSSystemClockDidChange`）时立即重算到期；夏令时采用 `.nextTimePreservingSmallerComponents` + `.first`（缺失时刻顺延到下一个有效时刻，重复时刻取首次）。
  - 偏好 `devpilot.keepAwake.preferences.v1`（`schemaVersion: 1`，`4,096` 字节上限，fail-closed 保留原值 + 独立备份键，不持久化“正在激活”态）。
  - 切换时长/选项时先创建新断言成功再释放旧断言；到期、低电量触发、用户停止、应用 `shutdown()` 时**同步**释放断言、取消单次到期任务、移除 `CFRunLoopSource`；进程正常/终止退出绝不遗留断言。
- **入口**：
  - 菜单栏弹窗：可选 DI 注入紧凑型 `KeepAwakeCard`（对标参考截图，胶囊行 + 可展开选项 + 明确说明“不含合盖防休眠”）。
  - 设置面板：可选 DI 注入「防休眠」侧栏页（`SettingsPane.keepAwake`）。
  - QuickCommand：内联 `/awake` 命令（`/awake` 展示状态与快捷时长、`/awake 15m|30m|1h|2h|4h|8h|inf|off`、支持中文 `防休眠` 过滤）。

### FR-2：剪贴板定时自动清空 + 按需 URL 净化
- **剪贴板定时自动清空（向后兼容 `ClipboardSettings`）**：
  - 新增字段：`autoClearDelay: ClipboardAutoClearDelay = .off`（`.off` / `.oneMinute` / `.fiveMinutes` / `.fifteenMinutes` / `.thirtyMinutes`）、`autoClearOnSleepOrLock: Bool = false`。
  - 旧版 `devpilot.clipboard.preferences.v1` 缺失上述字段时安全回落为 `.off` / `false`；显式 `null` 或未知枚举进入恢复态（沿用既有 fail-closed 策略）。
  - 延时清空语义：复用现有剪贴板采样周期（当采集处于暂停或关闭状态时，UI 明确提示延时清空仅在监控活跃时自动重设；开启/保存延时选项时立即对当前剪贴板启动一次单次定时任务），记录 `targetChangeCount`；到期前校验 `pasteboard.changeCount == targetChangeCount`，若已变化则放弃本次清空。**坦诚说明边界**：macOS `NSPasteboard` 不提供跨进程原子 compare-and-clear，检查与 `clearContents()` 之间存在极窄 TOCTOU 竞态窗口（不可宣称绝对“绝不误清”）。清空后记录返回的最新 `changeCount`，防止自身清空触发新一轮定时。
  - 休眠/锁屏清空：仅在 `autoClearOnSleepOrLock == true` 时分别响应 `NSWorkspace.willSleepNotification`、`NSWorkspace.screensDidSleepNotification`、分布式锁屏通知 `com.apple.screenIsLocked` 及 `NSWorkspace.sessionDidResignActiveNotification` 清空系统剪贴板（`shutdown()` 时完整注销）。
  - **绝对安全边界**：仅调用系统剪贴板 `clearContents()`，**绝不删除** MacDevPilot 本地或内存已保存的剪贴板历史条目！
- **按需 URL 净化（纯 `DevPilotCore`，0 轮询）**：
  - 提供 `URLCleanerEngine.clean(_ raw: String) -> URLCleanerResult?`：
    - 仅接受合法 `http` / `https` URL（含 IDN 域名、IPv6 字面量、端口、路径、百分号编码与 `#fragment`）；拒绝 `javascript:`、`file:`、`data:`、userinfo（`user:pass@`）、含控制字符/NUL/嵌入空白、无 host 或超过 `8,192` UTF-8 字节的输入。
    - 基于**原始查询切片重建**（保留 `&&`、空值 `a=&b=`、重复参数、无 `=` flag 参数、`%2F`/`%26`/`+` 与原始 `#fragment`）；仅对参数名执行单次严格 `%XX` 解码（含非法 `%ZZ` 的参数名保守保留不改写）。
    - 通用跟踪参数：`utm_<非空后缀>`、`fbclid`、`gclid`、`gclsrc`、`dclid`、`msclkid`、`yclid`、`twclid`、`igshid`、`mc_cid`、`mc_eid`、`vd_source`、`share_source`、`share_medium`、`share_session_id`、`share_from`、`share_tag`、`_hsenc`、`_hsmi`、`hsctatracking`、`mkt_tok`、`ref_src`、`ref_url`、`rb_clickid`、`oly_anon_id`、`oly_enc_id`、`vero_id`、`s_kwcid`、`wickedid`、`__s`、`__twitter_impression`。
    - **域名限定易歧义参数**：`si` 仅在 `youtube.com`/`youtu.be`/`open.spotify.com`（及其子域）剥离；`spm` 仅在 `taobao.com`/`tmall.com`/`alicdn.com`/`alipay.com`/`bilibili.com`（及其子域）剥离，避免误伤通用业务参数。
    - 全部查询参数被剥离时同步移除末尾孤立的 `?`；`utm_=` 空后缀原样保留。
  - 入口与复制策略：
    - QuickCommand 内联命令：`cleanurl <url>`（展示净化前后对比与移除参数列表，复制走既有受控复制路径并经过秘密扫描）。
    - 剪贴板面板动作页：当选定文本可被 URL 净化器缩短时，在 `.transform` 动作页显示「净化链接（移除 N 个参数）」操作；**明确说明**：`.applyTransform` 调用 `deliver(...)` 属常规剪贴板复制（不附带 transient/concealed 标记），且复制前须经 `ClipboardSecretScanner` 复检，命中敏感规则时拒绝并提示用户确认。

### FR-3：统一快捷键总览（`DevPilotShortcutSettings`）
- 保持原有 4 个全局启动器（剪贴板历史、快捷命令、文件搜索、前台屏保）的录制与冲突遮罩语义不变。
- 新增可选聚合视图区域（参数默认 `nil`，不破坏 `V21SettingsFixtures.swift`）：
  - **窗口布局快捷键**：展示呼出面板（`⌃⌥Space`）及全部已绑定的布局动作快捷键（实时显示已注册/挂起/冲突状态），提供「前往窗口布局设置」按钮。
  - **工作流快捷键**：展示已启用且已批准的自定义工作流快捷键、触发关键词与注册状态/错误信息，提供「前往工作流设置」按钮。
  - **搜索过滤框**：按功能名、分组名、关键词或快捷键显示文本实时过滤列表（启动器 + 窗口布局 + 工作流 + 面板内快捷键）。
  - **冲突提示汇总**：若任一模块存在重复或注册失败组合键，顶部给出简洁醒目的警告计数与跳转引导。

### FR-4：窗口布局连按循环升级与极简预设
- **向前升级兼容扩展 `WindowLayoutSettings`**（显式声明为向前兼容；旧版二进制因严格拒绝未知 `cycleMode` 字段与键码 `51`，**不宣称降级安全**）：
  - 新增 `public enum WindowLayoutCycleMode: String, Codable, CaseIterable, Sendable { case off, thirds, quarters }`，默认 `.off`。
  - 旧版 JSON（无 `cycleMode` 字段）解码时自动推导：`cycleMode = sideRepeatCyclesThirds ? .thirds : .off`；新版 JSON 若含 `cycleMode`，以 `cycleMode` 为准并同步内存中的 `sideRepeatCyclesThirds = (cycleMode != .off)`；保存时同时写入两字段保持语义一致（旧版二进制严格拒绝未知键与键码 `51`，不宣称降级兼容）。
  - `WindowLayoutStrictJSONValidator` 保持零妥协：继续逐层拒绝重复键（含 `\uXXXX`）、未知键、缺失既有 10 个必需键、显式 `null` 及非法 `cycleMode` 枚举值。
- **循环序列（采用 `.custom(WindowLayoutCustomSpec)` 目标，不污染 20 个 `WindowLayoutAction` 与设置行）**：
  - `.off`：不循环，重复执行原动作。
  - `.thirds`（保持与既有 `sideRepeatCyclesThirds` 完全一致）：
    - `leftHalf`: `1/2 → 2/3 → 1/3 → 回环`
    - `rightHalf`: `1/2 → 2/3 → 1/3 → 回环`
    - `topHalf`: `1/2 → maximize → 回环`
  - `.quarters`（极简全覆盖循环）：
    - `leftHalf`: `left 1/2 → left 2/3 → left 1/3 → left 1/4 → left 3/4 → 回环`
    - `rightHalf`: `right 1/2 → right 2/3 → right 1/3 → right 1/4 → right 3/4 → 回环`
    - `topHalf`: `top 1/2 → top 1/3 → top 2/3 → top 1/4 → 回环`
    - `bottomHalf`: `bottom 1/2 → bottom 1/3 → bottom 2/3 → bottom 1/4 → 回环`
    - `maximize`: `maximize → center 80% → center 60% → 回环`
  - **防卡死步进**：将“已尝试的循环步进游标”与 `settledRect` 分离——当 `1/4` 因窗口最小尺寸限制被拒绝/夹紧时，仍推进游标，下次连按平滑进入 `3/4` 或回环，不会永远卡在 `1/4`；用户切换动作或手动拖移超过 `8pt`（相对上次已确认帧）时归零。
  - 边缘 `.custom` 轴（`.left/.right/.top/.bottom`）与内置二分/三分保持一致的 `windowGap` 扣减规则（`.center` 豁免）。
- **一键预设按钮（`WindowLayoutSettingsView`）**：
  - 新增 `51: "⌫"`（Delete/Backspace）至 `WindowLayoutShortcut.supportedKeyNames`。
  - **「极简循环预设（仅 7 键）」**：`picker = ⌃⌥Space`、`leftHalf = ⌃⌥←`、`rightHalf = ⌃⌥→`、`topHalf = ⌃⌥↑`、`bottomHalf = ⌃⌥↓`、`maximize = ⌃⌥Return`、`restore = ⌃⌥⌫`，自动设 `cycleMode = .quarters`（其余动作解绑，UI 提示可按需追加第 8 键 `⌃⌥⌘→` 移到下一屏）。
  - **「完整 Magnet 预设（17 键）」**：恢复 `WindowLayoutShortcut.defaultBindings`（17 键）与 `defaultPicker`。
  - 预设切换执行**组替换事务**：先全量校验 + 逐个注册所有新增/变更组合键（保持旧键活跃）；任一失败立即回滚新键并保留原设置与原热键；全部注册成功后再 `store.save(next)`（若保存失败亦回滚新键）；仅在落盘提交后释放被移除的旧键。

## 4. 可测试验收标准

1. **Core 单元测试（`DevPilotCoreTests`）**：
   - `KeepAwakeModelsTests`：时长计算（预设/自定义/次日顺延 `直到…`/∞）、低电量阈值校验与自动停止判定、`/awake` 命令解析（`15m/30m/1h/2h/4h/8h/inf/off`/中文/非法参数）。
   - `URLCleanerTests`：原始切片重建保留 `&&`/空值/重复/flag/`%2F`/`%26`/`+`/`#fragment`、单次严格 `%XX` 参数名解码、`utm_` 空后缀保留、域名限定 `si`/`spm`（非目标域保留）、全剥离去除孤立 `?`、保留 IDN 与 IPv6、拒绝 `javascript:`/`file:`/`data:`/userinfo/超长/含 NUL 输入。
   - `WindowLayoutTests`（补充）：`cycleMode` 缺失旧 JSON 兼容解码（`true→.thirds`, `false→.off`）、显式 `null`/非法枚举/重复键（含 `\uXXXX`）拒绝、`.quarters` 与 `.thirds` 完整回环、窗口偏移 `> 8pt` 归零、极简 7 键预设（含 `51: "⌫"`）校验通过且零冲突。
   - `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` 全通过（17+ 新增用例全绿，注意既有 2 个 `IntegrationTools.find()` 环境用例另行标注）。
2. **隔离 Harness 验证**：
   - `verify-pack-a.py` + `NativePackAHarness`（注入 Fake `IOPMAssertion` 后端、Fake 电源信息源、Fake `ClipboardPasteboard`、Fake `NotificationCenter`）：
     - Keep Awake：默认 0 断言/0 定时器/0 电源源；激活创建对应断言（允许显示器休眠切换正确断言类型）；点同一胶囊停止并同步释放；低电量仅在电池且 `<= 阈值` 时停止；`shutdown()` 同步释放全部资源；`直到…` 到期自动停止。
     - Clipboard Auto-Clear：延时触发且 `changeCount` 未变 → 清空系统剪贴板**且历史条数不变**，自身清空返回值不重 arm；`changeCount` 已变 → 放弃清空；分别验证睡眠/锁屏/会话失活触发清空；默认关闭零定时；旧偏好无新字段正常加载。
     - URL Cleaner：QuickCommand `cleanurl` 与剪贴板 `.transform` 动作正确产出干净 URL 并经过秘密检测。
     - Unified Shortcuts：搜索过滤、聚合 `WindowLayout`（实时响应变更）与已批准 `Workflow` 状态与冲突统计、`V21SettingsFixtures` 无参编译兼容。
     - WindowLayout Cycle & Preset：极简 7 键预设组替换事务（中途冲突回滚零分裂）、`.quarters` 连按回环（含 `1/4` 最小尺寸拒写推进不卡死）、边缘 `.custom` `windowGap` 一致性、`accepts` 校验与 `KeepAwake*.swift`/`URLCleaner*.swift` 静态 TCC/私有框架扫描。
   - 既有回归：`verify-window-layout.py`、`verify-pet-companion.py`（含 0-TCC 静态扫描）、`verify-settings-window.py`、`verify-smart-break.py`、`verify-alfred-assistant.py` 全通过。
   - `verify.sh build`（Debug/Release `arm64` + `x86_64`）与 `bundle`/`smoke` 全通过。
3. **跨家族只读审查**：Pattern 11 设计审计与 Pattern 05 实现审计均 0 open High。

## 5. 非目标（Out of Scope）

- 不做 `sudoers` / `pmset disablesleep` 合盖不休眠、不做鼠标微动保持唤醒。
- 不做 `0.8s` 剪贴板轮询改写 URL、不做 `CGEventTap` 全局键盘片段展开。
- 不在本期做 Features Hub 模块中心、设置侧栏全局搜索、菜单栏拖拽排序、全局非敏配置导出/导入（留待包 B）。
- 不在本期做锁屏/深色模式私有 API 快捷开关、Scratchpad 便签、清废纸篓、系统温度/风扇监控（留待包 C 或不做）。
- 不修改 `DevPilotPetKit` 或任何 `Pet*.swift` 文件，不破坏 `BuiltInToolsEngine` 既有输出契约与 `PanelMode` 穷尽枚举。
