# MacDevPilot 原生像素风桌面宠物伴侣规划（v1.0）

> **规划来源**：多智能体并行编排 Run `run_b37549413085`（Worker 1 Codex GPT 原生 macOS 架构与功耗设计 + Worker 2 Claude 产品 UX、多 Agent 信号集成与对抗安全审计 + Coordinator 综合裁决）。
> **锚定基线**：本地 `main @ 3f03e4b`（Phase 0 已合并交付），严格遵循 [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md](./DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md) v2.0 威胁模型、攻击面预算与已签署决策 `Q-01 .. Q-12`。
> **证据口径**：`[实测基线]`（已核验源码与既有测试）/ `[工程估算]`（落地前须实测验证）/ `[待用户拍板]`（编码前需确认 `DP-1 .. DP-5`）。

---

## 1. 产品定位与核心原则

### 1.1 为什么做，以及为什么不能做成“两天就关掉的装饰品”
开发者喜欢 `Clawd on Desk`、`Clawdi`、`Clyde`、`OpenPets` 这类 AI Agent 桌面宠物，本质不是为了看一张 GIF，而是**低信息密度、可余光扫视、不抢焦点的状态锚点**——回答“后台的 Agent / 本地服务现在是活着在干活、出异常了，还是在等我拍板？”。

大多数桌面宠物在 48 小时内被关掉，原因高度一致：
1. **无真实信号的空转动画**（白耗 CPU/内存）；
2. **过度表演与刷屏气泡**（打断编码心流）；
3. **抢焦点 / 遮挡窗口 / 误触点击**；
4. **越权改外部配置文件**（静默写 `~/.claude/settings.json`、`~/.codex/*` 造成多工具冲突）或**弹出伪造审批按钮**破坏安全边界。

### 1.2 MacDevPilot 桌宠的独特定位
定位为 **MacDevPilot 本机运维与多 Agent 态势的原生像素具象化薄壳**（内置原创像素方块吉祥物 **Pip**），而非重造独立的 Electron/WebView 宠物应用：
- **唯一职责**：将本机可信状态（Services、Ports、Clipboard Secret Guard、Smart Break、以及后续 Orca Radar 只读态势）压缩成桌面角落一个可扫视的像素角色。
- **六条硬红线（违反即不合入）**：
  1. **0 新增进程 / 0 Electron / 0 WebView**：纯 Swift 6 + AppKit `NSPanel` + `CALayer`。
  2. **0 新增 TCC 权限**：不申请 Accessibility、Screen Recording、Input Monitoring、Automation。
  3. **0 新增确认面 / 点击只导航不执行**：点击宠物只打开 MacDevPilot 既有面板或激活 Orca，**永不直接执行 `stop` / `kill` / `approve` / 网络请求**。
  4. **气泡 100% 编译期常量模板**：严禁渲染剪贴板原文、`DiagnosticPreview.text`、命令参数或模型自由文本；参数仅限受控枚举（服务名白名单 / 端口号 / `ClipboardSecretScanner.Rule`）。
  5. **默认关闭、静默零功耗**：关闭时 `0` 窗口、`0` 定时器、`0` 订阅；可见且处于 `idle` / `sleeping` 时 **0 fps 静态帧**；**绝不自建轮询定时器**。
  6. **严格遵守 `Q-11` 与原创版权**：Track A 零修改任何外部 Agent（Claude/Codex/Orca/Hermes）配置；绝不复制 Anthropic Clawd 或第三方商业/社区受版权保护的精灵图与商标。

---

## 2. 系统架构与模块边界

```mermaid
flowchart LR
    subgraph Sources["可信本地信号源（0 新增轮询）"]
        SVC["ServiceCatalogModel (服务健康/待确认)"]
        PORT["PortInventoryService (端口冲突/待确认)"]
        CLIP["ClipboardSecretScanner (仅 Rule ID)"]
        BRK["SmartBreakController (警告/休息/锁屏/全屏)"]
        ORCA["Orca 存在性 (MVP) / Phase 2 Radar 只读 DTO"]
    end

    subgraph Core["DevPilotCore（纯 Swift 6 Sendable，0 AppKit）"]
        BRIDGE["PetSignalBridge (等值门控适配器)"]
        REDUCER["PetReducer (优先级 + 迟滞 + 防回放)"]
        CATALOG["PetBubbleCatalog (编译期常量模板)"]
        PREF["PetPreferencesStore (v1 有界 UserDefaults)"]
        PACK["PetPackValidator (PNG 逐块校验 / 仅像素)"]
    end

    subgraph App["Apps/MacDevPilot（薄 @MainActor 壳）"]
        CTRL["PetCompanionController (生命周期 + 单步进时钟)"]
        PANEL["PetPanelController (无边框 NSPanel / 贴边微露 / 穿透)"]
        LAYER["PetSpriteLayer (CALayer .nearest + contentsRect)"]
        UI["ServiceMenuView + SettingsWindowController (.pet)"]
    end

    SVC --> BRIDGE
    PORT --> BRIDGE
    CLIP --> BRIDGE
    BRK --> BRIDGE
    ORCA -.-> BRIDGE
    BRIDGE --> REDUCER
    REDUCER --> CATALOG
    REDUCER --> CTRL
    PREF --> CTRL
    PACK --> LAYER
    CTRL --> PANEL
    PANEL --> LAYER
    UI --> CTRL
```

### 2.1 `DevPilotCore`（纯逻辑、无 AppKit、`swift test` 100% 单测覆盖）
位于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`：
- `PetSignal.swift`：`Sendable, Equatable` 枚举，仅承载有界元数据（状态枚举、数量、稳定 ID、`ClipboardSecretScanner.Rule`、时间戳），**绝不包含剪贴板原文、日志正文、路径或凭据**。
- `PetState.swift`：`PetPhase`、`PetBubbleTemplateKey`、角标计数、冷却截止时间、休眠原因、单调版本号 `revision`。
- `PetReducer.swift`：纯函数 `reduce(state:signal:at:preferences:) -> PetState`，内置完整优先级仲裁、防抖迟滞、事件合并计数与异常时钟跳变保护。
- `PetBubbleCatalog.swift`：编译期常量中文/英文模板表 + 白名单格式化器（剥离控制符与 BiDi 双向控制符，长度上限 60 字符）。
- `PetPreferences.swift`：复用 `SmartBreakPreferences.swift:6-149` 的 `Data` 信封（`schemaVersion = 1`、字节上限、损坏字节保留 fail-closed、显式重置），默认 `enabled = false`、`clickThrough = true`、`miniEdgePeek = true`、`muted = false`、`hideInFullscreen = true`。
- `PetPack.swift` / `PetPackRendererModel.swift`：Foundation-only 精灵图元数据与离散帧选择模型；预留 `8×9` / `8×11` / `32×32` 网格协议与安全校验器（复刻 `ClipboardImageSanitizer.swift:26-79` 的 PNG 逐块边界检验）。
- `PetSignalBridge.swift`：将 `ServiceCatalogModel`、`PortInventoryService`、`ClipboardCapturePolicy`、`SmartBreakScheduler` DTO 纯函数映射为 `PetSignal`。

### 2.2 `Apps/MacDevPilot`（薄 `@MainActor` AppKit 壳）
遵循 `MacDevPilotApp.swift:62-83, 209-227` 的应用生命周期（与菜单栏 popover 解耦，由 `MaintenanceApplicationCoordinator` 统一启动与 `applicationWillTerminate` 同步销毁）：
- `PetCompanionController.swift`：持有 Core 状态、`PetPanelController` 与**唯一低频帧步进任务**（仅在活跃动画态运行，非活跃态立即取消）。
- `PetPanelController.swift`：创建并管理单一无边框透明 `NSPanel`（默认主屏），处理拖拽吸附、边缘微露（Mini Edge-Peek，平时仅露 `10–12 pt` 像素小脑袋/耳朵，悬停或点击平滑滑出）、屏幕拓扑变更重钳制。
- `PetSpriteLayer.swift`：`CALayer` 渲染，`magnificationFilter = .nearest`、`minificationFilter = .nearest`、`drawsAsynchronously = false`、单张 `CGImage` + `contentsRect` 整数格步进（绝不重建 SwiftUI 视图树或反复解码 `NSImage`）。
- `PetBubbleView.swift`：受控只读轻量气泡，`Text(verbatim:)`，仅在悬停、`S1` 首次出现或单击时显示（非悬停 `<= 6 s` 自动收起）。
- `PetSettingsView.swift` & `ServiceMenuView.swift`：接入现有 `SettingsWindowController.swift:45-130` 新增 `.pet` 分页（带一键实时预览与开关），在 `ServiceMenuView.swift:7-61` 提供快捷显隐/静音/Mini 模式切换，不新建独立主窗口。

---

## 3. 状态机、优先级与防打扰交互设计

### 3.1 9 态优先级矩阵（全部由本地可信枚举驱动）

| 优先级 | 状态 | 本地触发源 | 动画帧率 `[工程估算]` | 气泡策略 |
| :---: | :--- | :--- | :---: | :--- |
| **100** | `needsApproval` (`S1`) | `pendingStop != nil` / `ports.pendingConfirmation != nil` / 未来 `@bot` 提案待批 / Phase 2 Radar `waitingOnHuman` | `6 fps`（举牌/挥手） | **唯一允许主动短气泡（`<= 6 s`）**；文案固定为“有 N 项操作待确认”，永不写“点击批准” |
| **80** | `errorUnhealthy` (`S2`) | `ServiceStatus ∈ {unhealthy, failed, broken, portConflict}` | `6 fps` 突闪 `<= 5 s` 后静态警示 | 默认仅角标红点；悬停显示“N 个服务异常” |
| **70** | `secretBlocked` (`S3`) | `ClipboardSecretScanner.Match.rule` 或 `otpauth` QR 拦截 | `8 fps` 护盾动作（`4 s`） | 仅显示规则类别标签（如“已拦截疑似 GitHub Token”），**零原文** |
| **60** | `breakWarning` (`S4`) | `SmartBreakSnapshot.phase == .warning` | `6 fps`（伸懒腰提醒） | 悬停或短提示“即将进入休息” |
| **55** | `resting` (`S5`) | `phase == .breakActive` 或 `.manualScreensaver` | **隐藏 `orderOut`（0 fps）** | 绝不打扰，严格让位给 `BreakOverlayCoordinator` |
| **40** | `working` (`S6`) | 服务启动中 / `@bot` 流式中 / Phase 2 Radar `working`（MVP 仅 Orca 存在性小徽标） | `6 fps`（敲键盘/思考） | 不主动弹气泡，仅姿态表达 |
| **30** | `celebrating` (`S7`) | （MVP 可选关闭）单次工作单元完成，按稳定 ID 去重仅播一次 | `8 fps`（`<= 2.5 s`） | 不弹气泡 |
| **10** | `idle` (`S8`) | 无活跃信号 | **0 fps 静态帧** | 静默；支持点击穿透 |
| **0** | `sleeping` (`S9`) | 无信号且无交互 `>= 5 min`，或锁屏 / 休眠 / 全屏避让 | **0 fps 静态缩团 / 隐藏** | 释放非当前帧缓存 |

### 3.2 防抖迟滞与防刷屏规则（全量进入 Core 单测）
- **升级即时（`0 ms`）**：高危状态（`S1` / `S2` / `S3`）立即覆盖低优先级状态。
- **进入去抖（`0.5 s`）**：瞬态 `working` 需持续 `>= 0.5 s` 才切换姿态，消除毫秒级闪烁。
- **降级最短停留**：`S2` `>= 8 s`、`S3` `>= 4 s`、`S6` `>= 1.5 s`、`S7` `>= 2.5 s`；降级过渡防抖 `>= 3 s`。
- **挂起不回放**：被高优先级压制的旧气泡到期后直接丢弃，绝不在解锁或审批结束后连弹积压消息。
- **60 s 同类合并**：60 秒内重复触发同类事件合并计数（如“已拦截 3 个疑似凭据”）。

### 3.3 原生 `NSPanel` 与共存规则
- **窗口标记**（复用 `BreakOverlayCoordinator.swift:116-145` 与 `ClipboardPanel.swift:82-135` 经验）：
  `styleMask = [.borderless, .nonactivatingPanel]`、`level = .floating`、`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`、`isOpaque = false`、`backgroundColor = .clear`、`hasShadow = false`、`animationBehavior = .none`、`hidesOnDeactivate = false`。
- **交互与防遮挡**：
  - **单击**：打开对应既有面板（Services / Ports / Clipboard / Smart Break，或 `NSRunningApplication.activate` 切到 Orca）——**永不执行写操作**。
  - **拖拽**：临时允许命中测试，松手后自动吸附到最近屏幕边角并保存位置（仅 1 个枚举/坐标）。
  - **边缘微露（Mini Mode，默认推荐）**：贴边仅露约 `10–12 pt` 像素轮廓，鼠标移近滑出查看状态。
  - **全屏与演示避让**：复用 `SmartBreakDetectors.swift:99-203` 已有全屏/锁屏/休眠信号转发（**绝不重复创建 5 秒 `AVCaptureDevice.DiscoverySession` 轮询**），支持一键“演示模式隐藏 30 分钟”。
  - **剪贴板面板共存**：`ClipboardHistoryPanel` 保持层级高于桌宠，重叠时自动暂隐桌宠并在关闭后恢复。

---

## 4. 多 Agent 信号接入分层（零破坏 `Q-11`）

| 信号层 | 接入机制 | 新增攻击面 / 子进程 | 归属阶段 |
| :--- | :--- | :---: | :--- |
| **Tier 0 · MacDevPilot 进程内** | 订阅现有 `ServiceCatalogModel` / `PortInventoryService` / `ClipboardSecretScanner` / `SmartBreakController`（严格等值门控） | `0` / `0` | **MVP (`M2`) 全部交付** |
| **Tier 1a · Orca 存在性** | `NSWorkspace.runningApplications` 检查 Orca Bundle ID + 点击 `activate` 切换（不承诺切到特定 tab） | `0` / `0` | **MVP (`M2`)** |
| **Tier 1b · Orca Worker 态势** | 复用 Phase 2 Radar (`OD-4 A−`) 写入 MacDevPilot 私有目录的只读投影 `radar.v1.json`（`0700/0600`、`<= 64 KiB`、`schemaVersion` 严格校验、仅影响显示态） | `0` / `0` | **Phase 2 Radar 就绪后增量接入** |
| **Tier 2 · 外部 CLI（Claude / Codex / Hermes）** | **严禁静默改写 `~/.claude`/`~/.codex` 配置（`Q-11`）**；亦不在 MVP 读外部会话日志（`Q-08` 免责边界）。如需支持，仅作为 Track B `S4` 显式用户手动安装的只读状态事件桥，且严格拒绝任何含执行字段的载荷 | Track B 独立审批 | **MVP 排除（归 Track B `S4`）** |

---

## 5. 美术规范与 `PetPack` v1 资产管道

1. **原创内置角色（规避版权与商标风险）**：
   - 不复制 Anthropic 的 `Clawd` 像素字节或命名；内置 MacDevPilot 原创高辨识度像素方块吉祥物 **Pip**（粗黑外描边 + 2.5D 方块头 + 灵动大眼 + 可切换内置装扮，如热带花衬衫 / 极客连帽衫 / 宇航头盔），整数倍缩放（`32×32` 源图按 `2×–4×` 最近邻采样渲染），浅色/深色模式均清晰锐利。
2. **标准精灵表格式（`PetPack` v1，向后兼容开源 `8×9` / `8×11` 社区网格）**：
   - 包结构：`*.petpack/{pet.json, sprites.png, preview.png, LICENSE}`；支持任意整数倍单元格网格（`8×9`、`8×11`、`16×16`、`32×32`），按行索引映射到核心状态。
   - **安全校验（复用 Phase 0 `ClipboardImageSanitizer` 模式）**：
     - **仅限像素，不可改行为或气泡文案**；
     - 仅允许 PNG（拒绝 SVG/GIF/WebP/脚本/可执行文件），单图 `<= 2 MiB`、`<= 512×512 px`、`<= 256` 格；解码前强制逐块剥离 `tEXt/iTXt/zTXt/eXIf` 与未知辅助块；
     - 拒绝符号链接、硬链接、`..` 路径穿越与目录外路径；校验通过后再原子移入 `~/Library/Application Support/MacDevPilot/Pets/<id>/`（`0700`）。
   - **MVP 策略**：MVP 内部直接按 `PetPack` v1 契约加载内置原创资产，**暂不开放外部第三方包导入 UI**；待 MVP 留存与性能验收通过后，在 `M3` 解锁受控导入器。

---

## 6. 性能预算、安全防线与零 TCC 验收

### 6.1 资源预算 `[工程估算]`（按 `R-01 .. R-07` 同构建分组实测）
| 运行模式 | CPU 增量目标 | 附加 RSS | 附加 `phys_footprint` |
| :--- | :---: | :---: | :---: |
| 关闭 / 隐藏（默认） | `0.00%` | `0 MiB` | `0 MiB` |
| 可见静态（`idle` / `sleeping`，`0 fps`） | `<= 0.05%` | `<= 2 MiB` | `<= 3 MiB` |
| 活跃动画（`6 fps`） | `<= 0.35%` 均值 | `<= 4 MiB` | `<= 6 MiB` |
| 短促突发（`8–10 fps`，`<= 5 s`） | `<= 0.75%` 均值 | `<= 5 MiB` | `<= 8 MiB` |

### 6.2 对抗性安全与 0-TCC 静态门禁
- **零泄密**：气泡严禁消费 `DiagnosticPreview.text`、`history.sqlite3` 原文或匹配密钥前几位；仅消费 `ClipboardSecretScanner.Match.rule` 枚举。
- **零欺骗**：模板表禁用“点击批准 / 点击执行”动词；点击行为静态限定为面板导航或 `NSRunningApplication.activate`。
- **0-TCC CI 静态检查**：宠物源码目录禁止出现 `CGEvent.tapCreate`、`AXUIElement`、`CGWindowListCreateImage`、`addGlobalMonitorForEvents`、`NSAppleScript`、`URLSession`。

---

## 7. 实施路线图与垂直切片（建议作为独立模块 `Phase 2b`）

不挤占 Phase 1a 的确认面与工具交付预算，攻击面增量全零（出网 `0` / 入站 `0` / 子进程 `0` / 确认面 `0` / TCC `0`），Phase 0 之后即可独立立项并行推进：

| 里程碑 | 交付范围 | 核心门禁 |
| :--- | :--- | :--- |
| **M0 · Core 契约与默认关闭壳** | `PetSignal` / `PetState` / `PetReducer` / `PetBubbleCatalog` / `PetPreferences` / `PetPack` + 全量单测 + 空壳 `PetCompanionController` | `swift test -warnings-as-errors` 全绿；默认关闭 `0` 窗口/`0` 定时器；损坏偏好保留原字节 fail-closed；气泡文本 100% 命中常量表 |
| **M1 · 原生浮窗与内置原创精灵** | `PetPanelController` + `PetSpriteLayer` + 原创 `macdevpilot-pip.petpack`（多套内置装扮）+ `NativePetHarness` | `CALayer.nearest` 整数缩放；`idle`/`sleeping` `0` 定时器；拖拽吸附/边缘微露/空间切换/同步销毁通过夹具 |
| **M2 · Tier 0 & Tier 1a 信号接线** | 接入 Services / Ports / Secret Guard / Smart Break（复用 `SmartBreakDetectors` 转发）+ Orca 存在性 + Settings `.pet` 面板与菜单栏开关 | 0 新增 `AVCaptureDevice` / 0 新增轮询；全屏与 BreakOverlay 强制隐藏；`ClipboardHistoryPanel` 焦点零回归 |
| **M3 · Phase 2 Radar 接入 & 可选自定义包** | 消费 `radar.v1.json` 显示 Orca 多 Worker 真实状态；按需开放受控 `.petpack` 导入器（PNG 逐块校验 + 仅像素） | 非法 DTO/恶意 PNG/symlink/脚本 100% fail-closed；50 包浏览内存回落基线 |
| **M4 · 资源与发布验收** | 同 Release 包执行 `R-01..R-07`（含闭窗 5 分钟回落与 2h 长稳）+ 0-TCC 实机核验，产出 `verification.json` | 满足 §6.1 预算且 7 天留存自评达标；不达标优先做减法 |

---

## 8. 自主决策签署记录（第一性原理 + JEV 模型，2026-12-13）

> 用户授权按第一性原理与 JEV 模型自主决策，并将桌宠设计为**高可扩展、可集成的独立通用模块**。以下 `DP-1 .. DP-5` 与模块化架构已冻结实施：

1. **独立可复用 Swift Package (`apps/mac-devpilot/Packages/DevPilotPetKit/`)**：拆分 `DevPilotPetCore`（零 AppKit、零 MacDevPilot 领域耦合）与 `DevPilotPetUI`（纯 AppKit 渲染舞台，通过 `PetNavigationDelegate` 协议解耦），任何 macOS 应用或 Agent 工具均可直接集成。
2. **`DP-1` 立即独立开工**：创建分支 `feat/macdevpilot-desktop-pet`（基于 `main @ 1e0286b`）与 Trellis 任务 `.trellis/tasks/12-13-macdevpilot-desktop-pet/`，采用 `agent-design-patterns` 并行 + 跨家族审查模式全链路交付。
3. **`DP-2` 默认关闭 + 一键预览启用**：`PetPreferences.default.enabled = false` 保持零空耗契约，并在菜单栏与设置 `.pet` 页提供一键开启与实时动态预览。
4. **`DP-3` 4 套原创内置像素包**：`devpilot.pip.aloha`（热带花衬衫）、`devpilot.pip.hoodie`（极客蓝卫衣）、`devpilot.pip.astro`（宇航头盔）与 `devpilot.nyan.bit`（极简像素猫），经 `Bundle.module` 随模块自带，100% 原创无版权风险。
5. **`DP-4` Tier 0 + Tier 1a + 开放只读 `radar.v1.json` 桥**：内置 `DispatchSource` 文件监控读取 `~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json`（`0700/0600`、`<= 64 KiB`、零轮询、零子进程），附零依赖 `scripts/devpilot-pet-emit.py` 供 Orca / Claude Code / Codex / Hermes 按需显式推送只读状态，严格遵守 `Q-11` 不静默改写外部配置。
6. **`DP-5` 同期交付安全 `.petpack` 导入器**：兼容开源 `8×9` / `8×11` / `16×16` / `32×32` 网格，仅允许像素 PNG（逐块剥离 `tEXt/iTXt/zTXt/eXIf`、拒绝符号链接/路径穿越/脚本、禁止改写文案与行为）。
