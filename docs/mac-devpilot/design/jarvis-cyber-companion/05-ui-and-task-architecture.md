# 05. 原生 UI 架构、模块零耦合落位、定时任务与 Computer Use 安全状态机规格书

> **文档角色**：Pattern 03 并行设计阶段 · `@agent-automation` 交付规格书。  
> **状态**：Phase 1 设计定稿草案（不修改任何仓库源码，供 `PRD.md` 汇总与 `@verifier` Pattern 05 批评审查）。  
> **严格对齐基线**：
> - [ui-design-system.md](../../../../.trellis/spec/mac-devpilot/native/ui-design-system.md) 与 [DevPilotAppearance.swift](../../../../apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift)
> - [SettingsWindowController.swift](../../../../apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift)
> - [desktop-pet.md](../../../../.trellis/spec/mac-devpilot/native/desktop-pet.md) 与 [verify-pet-companion.py](../../../../apps/mac-devpilot/scripts/verify-pet-companion.py)
> - [window-management.md](../../../../.trellis/spec/mac-devpilot/native/window-management.md)、[smart-break.md](../../../../.trellis/spec/mac-devpilot/native/smart-break.md)、[mcp-bridge.md](../../../../.trellis/spec/mac-devpilot/native/mcp-bridge.md)、[alfred-assistant.md](../../../../.trellis/spec/mac-devpilot/native/alfred-assistant.md)
> - 精确源码行号：`GatewayContracts.swift:407–414`（`enum GatewayConnectionPolicy` 始于 `:399`，`.localOnly` 检查位于 `:405`）；`LocalInferenceGuard.swift:52–53`（`enum LocalInferenceGuard` 始于 `:51`，`maxPromptBytes = 16 KiB`、`maxScanBytes = 64 KiB`）；`HANDOFF.md` 常驻闲置基线 **`~0.1%` CPU / `~37 CSW/s` / `36 MB` 内存 / `5` 线程** `[实测基线]`。
> - **证据标签**：`[实测基线]` / `[推导估算]` / `[待业务拍板]`。

---

## 1. 原生 Settings `.companion` 页面 UI 规格

### 1.1 宿主归属与页面头部

- **宿主契约**：`.companion` 作为**通用子页面**挂载在 `SettingsWindowController` 现有 `ScrollView` 内，**不加入 `paneOwnsChrome`**。
  - 子视图根节点仅使用 `.frame(maxWidth: .infinity, alignment: .leading)`，**严禁重复写 `.frame(maxWidth: 996)` 或硬编码 `42pt`/`24pt` 外边距**。
  - 最小支持内容宽度：`720pt`（`SettingsWindowController.swift:301` `contentMinSize = NSSize(width: 720, height: 520)`），**重点验收真实最小窗口 `720pt`（内容区约 `600pt` `[推导估算]`）、`760pt` 与 `1160pt` 断点两侧零截断**（`BL-020`）。
- **Sidebar 注册与唯一 SF Symbol**：
  - `SettingsPane.companion`，中文标签：**`伴侣`**。
  - 推荐 SF Symbol：**`waveform.and.mic`**（已核查 `ui-design-system.md` §3 列出的 15 个已占用图标零冲突；编译前须复核与 `SettingsPane.hosts` 实际图标不重名）。
  - 归属分组：`SettingsContent.navGroups` 第 2 组（紧邻 `.pet`：`[.clipboard, .fileSearch, .smartBreak, .keepAwake, .windowLayout, .pet, .companion]`）。
- **页头组件**：使用共享 `DevPilotSettingsTitle`（`52×52pt` / 圆角 `13pt` / `22pt` 中等白字 SF Symbol / 渐变底色取 `palette.primary`）：
  - 标题：`伴侣`
  - 副标题：`管理形象外观、记忆人格、语音决策与安全边界。`
  - 右上角：主总开关（`Toggle("启用赛博伴侣", ...).toggleStyle(.switch).labelsHidden().tint(palette.primary)`）+ 状态徽章 `DevPilotStatusBadge`（关闭时显示 `已关闭` + `moon.zzz` + `palette.muted`；开启时显示 `运行中` / `已静音` / `需权限` / `已急停`）。
- **4 子分区导航控件（关键设计系统约束）**：
  - **`ui-design-system.md` §4 硬性规定：`.pickerStyle(.segmented)` 仅限 ≤3 个短选项**。因此 **4 个子分区禁止使用 `.segmented`**，改用自定义轻量胶囊选项卡栏（`CompanionTabBar`，对齐 `PetSettingsView` 的 3-tab 风格，采用 `palette.well` 底槽 + `palette.raised` 选中态 + `palette.accent` 描边 + 图标+文字，保证 `760pt` 下单行完整显示不换行）：
    1. **形象工坊**（`sparkles.rectangle.stack`）
    2. **灵魂与记忆**（`book.closed`）
    3. **语音与决策**（`waveform`）
    4. **数据与安全**（`shield.checkered`）

---

### 1.2 四个子分区详细布局与控件规范

#### 分区 ①：形象工坊（Avatar Studio）

1. **形态选择网格（`DevPilotSettingsSection(title: "伴侣形态")`）**：
   - 使用 `ViewThatFits(in: .horizontal)` 实现响应式网格（对齐 `DevPilotAppearanceSettings.themeGrid`）：`minWidth: 660` 时 **4 列**，窄宽（`< 660pt`）自动折为 **2 列**。
   - **静态预览不变量（守住 `HANDOFF.md` `~0.1%` CPU 基线）**：所有形态卡片缩略图必须为**纯静态渲染帧（零 `TimelineView`、零预览定时器）**；仅主桌面悬浮化身窗口在可见、未遮挡、未处于空闲稳态时按需驱动动画。
   - 4 张形态卡片（选中态使用 `2pt` `palette.accent` 描边 + `checkmark.circle.fill` 图标，绝不只靠颜色区分）：
     - **呼吸光团**（`sciFiBreathingOrb`）：零素材发光球体，随音量与主题色彩律动；徽章 `零素材`。
     - **像素桌宠**（`pixelPet`）：复用现有像素桌宠角色，极低能耗；徽章 `低耗`。
     - **3D 动态女仆管家**（`vrm3DCompanion`）：支持 VRM 1.0 骨骼动画与口型同步；徽章 `可选导入`。
     - **极简模式**（`minimalMenuBar`）：仅在菜单栏显示状态图标与文字提示；徽章 `隐身`。
2. **自定义 3D 模型导入（`DevPilotSettingsCardBox` 自由区 `18pt` 内边距）**：
   - 仅在选中或展开 `3D 动态女仆管家` 区域时突出显示（也可随时切换）：
     - `DevPilotSettingsRow`：`导入本地 .vrm 模型`（副标题：`仅读取你选中的单个文件，不联网下载，不自动修改原文件。`）+ 按钮 `选择 .vrm…`（`DevPilotButtonStyle(prominent: false)`）。
     - 已导入模型列表（卡片内 `DevPilotSettingsDivider()` 分隔）：显示文件名、许可证提示徽章（`个人本地` / `需核实授权`）、大小与 `设为当前` / `移除` 按钮。
     - 安全边界说明文案（不含内部 Swift 类名）：拒绝符号链接、超出大小上限的模型或含外部远程脚本的资源；建议优先使用允许个人或商用分发的原创模型。
3. **显示与省电选项（`DevPilotSettingsCardBox` 行列表，`horizontalPadding: 18, verticalPadding: 0`）**：
   - `化身大小`：`.pickerStyle(.menu)`，`width: 210pt`（`小 96pt` / `标准 136pt` / `大 180pt` / `超大 220pt`）。
   - `窗口置顶`：`Toggle` `.switch`。
   - `空闲时点击穿透`：`Toggle` `.switch`（默认关，方便拖拽定位）。
   - `边缘自动隐藏`：`Toggle` `.switch`（默认开；对应存储字段 **`autoHideAtEdge: Bool`**，对齐 `02` `AvatarAppearanceProfile`，`BF-R2-006`）。
   - `全屏应用或会议中自动隐藏`：`Toggle` `.switch`（默认开，联动智能休息公开系统信号）。
   - `空闲自动静止省电`：`Toggle` `.switch`（默认开：光团静默 `10 秒` / 像素桌宠静默 `15 秒` 后降至静态 `0 FPS`，遵循系统“减弱动态效果”设置）。
   - `显示独立字幕浮层`：`Toggle` `.switch`（**默认关**，按需开启独立展示实时语音字幕，不影响静态桌宠气泡）。

#### 分区 ②：灵魂与记忆（Soul & Memory）

1. **人设预设（`DevPilotSettingsSection(title: "性格预设")`）**：
   - **3 项短选项**，合规使用 `.pickerStyle(.segmented)`（`≤ 3` 选项）：`赛博女友` / `女仆管家` / `极客助手`。
   - 开关行：`切换形态时同步切换性格预设`（`Toggle` `.switch`，默认开；用户可关掉实现“3D 女仆外观 + 赛博女友语气”或“光团外观 + 严谨助理语气”自由混搭）。
   - 双模式偏好：`.pickerStyle(.menu)`，`width: 210pt`（`自动切换` / `锁定陪伴` / `锁定助理`）。
2. **核心文档卡片（`DevPilotSettingsSection(title: "灵魂与规则文档")`）**：
   - `DevPilotSettingsCardBox` 行列表展示 6 份 Markdown 文档（中文名 + 文件名 `DevPilotTypography.monoSmall` + 隐私级 `DevPilotStatusBadge` + `编辑` 按钮）：
     - `性格与价值观` (`SOUL.md`) — 徽章 `不含隐私`（**MVP/V1 仍锁本机处理**，待 V2 开放 `.personaContract` 白名单后再随云端下发）
     - `角色名片` (`IDENTITY.md`) — 徽章 `不含隐私`（**MVP/V1 仍锁本机处理**，待 V2 开放 `.personaContract` 白名单）
     - `关于你的画像` (`USER.md`) — 徽章 `本机默认`
     - `安全与确认规则` (`AGENTS.md`) — 徽章 `最高优先`
     - `长期精选记忆` (`MEMORY.md`) — 徽章 `仅本机`
     - `关怀节奏偏好` (`HEARTBEAT.md`) — 徽章 `仅本机`
   - 底部次级按钮：`在访达中打开目录` / `恢复默认模板`（后者必走二次确认）。
3. **记忆管理与彻底遗忘（`DevPilotSettingsSection(title: "记忆维护")`）**：
   - 统计摘要行：记忆条数、索引磁盘占用、上次夜间整理时间与状态徽章（`空闲` / `等待接电` / `已完成`）。
   - 操作行：`立即整理记忆`（仅本机模型空闲执行）、`查看待审提案`（展开列表审阅）、`导出备份`（不含敏感密钥）。
   - **批量清理/遗忘列表（唯一允许使用 Checkbox 的位置，符合 `ui-design-system.md` §4）**：展开抽屉后允许勾选多条记忆条目点击 `彻底遗忘`，并附带单条 `仅本机 / 可脱敏` 状态徽章。**微信、企业微信、邮件等第三方来源标有 `禁止自动写入` 锁定徽章**。

#### 分区 ③：语音与决策（Voice & Jev Decision）

1. **语音交互（`DevPilotSettingsSection(title: "语音与打断")`）**：
   - `启用全双工语音`（`Toggle` `.switch`，默认关；开启时引导按需申请麦克风权限）。
   - `唤醒方式`：`.pickerStyle(.menu)`，`width: 210pt`（`仅快捷键或菜单栏` [默认，零常驻麦] / `自定义唤醒词（实验）`）。
   - `语音识别引擎`：`.pickerStyle(.menu)`，`width: 210pt`（`SenseVoice 本机` [默认]；未完成适配排期的 `Qwen3-ASR` / `WhisperKit` 仅标为“规划中 · 不可选”，不呈现可用态，`BL-033`）。
   - `语音合成音色`：`.pickerStyle(.menu)`，`width: 210pt`（`Qwen3-TTS 0.6B 本机` / `CosyVoice 3 本机` / `Kokoro 轻量本机`；未完成网关契约适配前**云端情感音色置灰不可选**，`BF-005` / `BL-033`）。
   - `声音氛围`：`.pickerStyle(.segmented)`（`≤3` 项）：`自动` / `标准` / `轻声`。
   - `允许随时说话打断`（`Toggle` `.switch`，默认开）、`克制倾听回应（嗯/我在听）`（`Toggle` `.switch`，默认开）。
   - `回声消除模式`：`.pickerStyle(.menu)`，`width: 210pt`（`系统语音处理（推荐）` / `软件回声消除（外放用）`）。
2. **智能决策层（`DevPilotSettingsSection(title: "快速决策引擎")`）**：
   - `启用云端快速决策（Jev）`（`Toggle` `.switch`，默认关，Opt-in；**首次开启弹窗告知外发字段范围与目标端点** `api.typesafe.ai` / `api.us.typesafe.ai`、`BL-012`；开关下方常驻说明：`开启并设置密钥后，符合条件的下一次提问可能将输入原文和必要选项发送到所选区域。后台心跳和记忆排序在本机处理。一旦会话触及本机私密记忆、剪贴板、文件或聊天记录，会自动停止联网并切换回本机规则。`）。
   - 状态徽章：`仅本机回退中`（`lock.shield`） / `云端可用`（`cloud`） / `超时降级`（`exclamationmark.triangle`）。
   - 凭据行：`API 密钥`（SecureField + `本次会话使用` / `清除`；明确标注：`当前测试签名版本仅在本次会话内存中保管，退出后清除` — 独立 `InMemoryGatewayCredentialStore`，换区需重新输入）。
   - `服务区域`：`.pickerStyle(.segmented)`（`≤ 3` 项）：`全球自动` / `美国节点 (1.1×)`（对应 `https://api.typesafe.ai/v1/systemone` 与 `https://api.us.typesafe.ai/v1/systemone`）。
   - `决策超时上限`：`.pickerStyle(.menu)`，`width: 210pt`（`300 毫秒` / `450 毫秒` [默认] / `600 毫秒` `[推导估算]`）。
   - `月度预算提醒`：`.pickerStyle(.menu)`，`width: 210pt`（`$1` / `$3` [默认] / `$5` / `$15` / `自定义` `[待业务拍板]`）。
   - `本月决策统计`（只读脱敏汇总行）：展示**估算输入 tokens / 估算费用 / 降级原因分布（私密会话 / 密钥拦截 / 超时 / 离线）**，绝不含任何原文或命中规则名。
3. **本机资源档位（`DevPilotSettingsSection(title: "硬件与内存档位")`）**：
   - 自动检测物理内存并高亮推荐档位卡片（`16 GB 轻装混合` / `24 GB 甜点全本机` / `32 GB 旗舰全本机` / `64 GB 工作室全量`），显示预计常驻内存与“前台语音优先于后台整理”资源仲裁说明。

#### 分区 ④：数据与安全（Connectors, Cron & Safety）

1. **个人数据源连接器（`DevPilotSettingsSection(title: "个人数据源")`）**：
   - `DevPilotSettingsCardBox` 行列表（全部默认关闭，独立开关 + 隐私徽章 + `配置` 按钮）：
     - `本地授权目录` — 徽章 `仅本机`（复用文件搜索授权，无完全磁盘访问）
     - `Obsidian 笔记库` — 徽章 `仅本机`（默认只读，可选仅写入 `CompanionInbox/`）
     - `电子邮箱` — 徽章 `仅本机`（V2 前不可选，Gmail 未核准时隐藏，独立只读同步，不默认读取 Apple Mail 私有库）
     - `微信聊天导入` — 徽章 `仅导入文件`（主动导出导入，无注入/无重签名）
     - `企业微信片段` — 徽章 `仅本机`（仅手动复制或管理员授权接口）
     - `联网搜索` — 徽章 `可出站（仅本机综合）`（`.pickerStyle(.menu)`：`Exa` / `Brave` / `本地 SearXNG` / `关闭`；未适配契约的 `Tavily` 暂标“规划中 · 不可选”，且搜索结果当前仅在本机综合，`BF-005`/`BF-006`/`BL-033`）
2. **定时任务与主动关怀（`DevPilotSettingsSection(title: "定时任务与主动关怀")`）**：
   - `启用主动关怀`（`Toggle` `.switch`，默认关）。
   - `静默时段`（起始/结束时间选择器，默认 `23:30–08:30`）。
   - `每日非预设关怀上限`：`.pickerStyle(.menu)`，`width: 210pt`（`1 次` / `2 次` [默认] / `3 次`）。
   - `场景自动静音说明行`：列出已联动信号（全屏应用、摄像头占用、外接镜像投屏、低电量、睡眠/长空闲），并诚实加注：`系统原生专注模式、全局屏幕共享与精确锁屏暂无法通过公开接口可靠感知，演示或开会时可使用菜单栏“会议模式”。`
   - 任务清单卡：展示 `schedules.json` 中的一次性提醒 / 周期任务 / 条件触发任务（含启用 switch、上次执行徽章、来源标签与 `删除` 按钮），右上角 `新增任务` 打开精简表单弹窗。
3. **系统权限按需申请（`DevPilotSettingsSection(title: "系统权限")`）**：
   - 逐项展示真实 TCC 状态徽章（`未开启` / `已授权` / `已拒绝` / `仅手动`）+ `前往设置` / `请求授权` 按钮：
     - `麦克风`（仅语音对话开启时）
     - `辅助功能`（仅原生应用操作时；与窗口布局共享）
     - `屏幕录制`（仅视觉兜底或屏幕问答时；**附注：macOS 15+ 系统约每月弹出一次复核提示**）
     - `自动化（按应用）`（仅 Mail/Reminders/Notes 等连接器单独申请）
     - `完全磁盘访问（可选引导）`（仅打开系统设置页，不声明已授权，默认无需开启）
4. **安全红线与全局急停（`DevPilotSettingsSection(title: "安全与急停")`）**：
   - `全局急停快捷键`：内联快捷键录制按钮（复用 `HotKeyRecordingLeaseCoordinator`，默认 `⌃⌥⌘.`，仅在所有任务停止后允许录制，录制时暂停调度并挂起热键，恢复注册失败保持锁存并支持 `Esc` 取消）。
   - `立即急停所有任务` 按钮（高对比 `palette.danger` 描边/文本，带图标 `octagon.fill`）+ 当前急停锁存状态提示（`已锁存暂停` 时提供 `确认恢复` 按钮）。
   - `高危动作强制点击确认`：锁定只读状态徽章 `强制开启`（副标题：`发消息、发邮件、删文件、安装软件、执行脚本、改系统设置一律需鼠标点击确认，不支持回车或口头放行；转账与安全凭据变更禁止自动提交。`）。
   - `高危视觉任务优先在沙盒虚拟机运行`（`Toggle` `.switch`，默认开，标注 `V3 能力 · 单机最多 2 台 macOS 虚拟机`）。

---

### 1.3 四套主题 sRGB 对比度与文案卫生

- **严格引用 `DevPilotAppearance.swift` 四套色板**（正文 `text`/`sub`/徽章/按钮目标 **`≥ 4.5:1`**，关键图标/描边/选中框/开关滑块目标 **`≥ 3.0:1`**，并启用 `increasedContrast` 自动提亮 `sub`/`muted`）：
  - `midnight`（夜航 Dark）：`window #121521` / `panel #1D2131` / `text #F2F5FF` / `sub #C2C9DC` / `muted #939DB6` / `accent #A3AEFF` / `primary #4B59DF`
  - `daylight`（晴空 Light）：`window #F7F9FD` / `panel #FFFFFF` / `text #19213A` / `sub #43516C` / `muted #53627D` / `accent #2455CF` / `primary #315BDA`
  - `pine`（松林 Dark）：`window #0E1B20` / `panel #172B30` / `text #F0FBF9` / `sub #B6D0D1` / `muted #8BAAAA` / `accent #64D6BE` / `primary #0D796D`
  - `dusk`（暮紫 Dark）：`window #1C1724` / `panel #2B2336` / `text #FBF3FF` / `sub #D4C2E0` / `muted #AD9BBE` / `accent #DAAFFB` / `primary #894BC9`
- **禁止泄漏的内部 Swift 类型名（UI 文案卫生检查词表）**：
  - 严禁出现在任何标题、副标题、徽章、弹窗或空状态中：`CompanionDecisionEngine`、`LocalRuleAndLLMDecisionFallback`、`EgressEnvelope`、`EgressGate`、`GatewayConnectionPolicy`、`LocalInferenceGuard`、`ClipboardSecretScanner`、`ConfirmationArbiterStore`、`LocalComputeArbiter`、`ManagedSocketListener`、`WindowLayoutAXExecutor`、`CompanionSidecarSupervisor`、`HotKeyRecordingLeaseCoordinator`、`AvatarRendererProtocol`、`SettingsWindowController`、`DevPilotPetKit`、`taintedByL0`（界面上统一称“含本机私密数据”或“仅本机会话”）。
  - 允许保留用户有认知的产品/协议词：`Jev`、`VRM`、`Obsidian`、`IMAP`、`JMAP`、`Exa`、`Brave`、`Tavily`、`SearXNG`、`SenseVoice`、`Qwen3-TTS`、`CosyVoice 3`、`Kokoro`、`macOS`、`127.0.0.1`。

---

### 1.4 完整 `accessibilityIdentifier` 规范表

| 区域 | `accessibilityIdentifier` | 控件类型 | 说明 |
| --- | --- | --- | --- |
| 侧栏入口 | `devpilot.settings.pane.companion` | Button | 打开 `伴侣` 设置页（对齐 `SettingsWindowController.swift` 侧栏命名规范） |
| 页头 | `devpilot.companion.enabledToggle` | Switch | 伴侣总开关 |
| 页头 | `devpilot.companion.statusBadge` | Badge | 综合状态（关闭/运行中/已静音/需权限/已急停） |
| 分区切换 | `devpilot.companion.tab.avatar` / `.soul` / `.voice` / `.safety` | Button | 4 个子分区切换 |
| 形象工坊 | `devpilot.companion.avatar.card.sciFiBreathingOrb` / `.pixelPet` / `.vrm3DCompanion` / `.minimalMenuBar` | Button | 形态卡片（带 `.isSelected` trait） |
| 形象工坊 | `devpilot.companion.avatar.importVRM` | Button | 本地导入 `.vrm` 文件 |
| 形象工坊 | `devpilot.companion.avatar.vrmRow.<id>` | Row | 已导入自定义模型行 |
| 形象工坊 | `devpilot.companion.avatar.scalePicker` | Menu Picker | 化身尺寸 |
| 形象工坊 | `devpilot.companion.avatar.alwaysOnTop` / `.clickThrough` / `.autoHideEdge` / `.hideInFullscreen` / `.idleZeroFPS` / `.subtitleOverlay` | Switch | 显示与降耗开关 |
| 灵魂与记忆 | `devpilot.companion.persona.presetPicker` | Segmented | 赛博女友 / 女仆管家 / 极客助手 |
| 灵魂与记忆 | `devpilot.companion.persona.syncWithAvatar` | Switch | 形象与性格联动 |
| 灵魂与记忆 | `devpilot.companion.persona.modePicker` | Menu Picker | 自动 / 锁定陪伴 / 锁定助理 |
| 灵魂与记忆 | `devpilot.companion.docs.row.<filename>` / `.openFolder` / `.resetDefaults` | Row / Button | 6 份 Markdown 文档管理 |
| 灵魂与记忆 | `devpilot.companion.memory.reflectNow` / `.reviewProposals` / `.forgetSelected` | Button | 记忆整理/审阅/彻底遗忘 |
| 灵魂与记忆 | `devpilot.companion.memory.item.<id>.checkbox` | Checkbox | 批量遗忘勾选框 |
| 语音与决策 | `devpilot.companion.voice.enabledToggle` / `.wakeModePicker` / `.asrPicker` / `.ttsPicker` / `.voiceModePicker` / `.bargeInToggle` / `.backchannelToggle` / `.aecPicker` | Switch / Picker | 语音链路控制 |
| 语音与决策 | `devpilot.companion.jev.enabledToggle` / `.statusBadge` / `.regionPicker` / `.apiKeyField` / `.saveKeyButton` / `.clearKeyButton` / `.timeoutPicker` / `.budgetPicker` / `.usageStatsRow` | Switch / Badge / Segmented / Input / Button / Picker / Row | Jev 快速决策配置（含区域选择与脱敏统计） |
| 语音与决策 | `devpilot.companion.hardware.tierCard.<gb>` | Card | 16/24/32/64GB 推荐档位 |
| 数据与安全 | `devpilot.companion.connector.<kind>.toggle` / `.configure` | Switch / Button | 6 类数据源独立开关 |
| 数据与安全 | `devpilot.companion.search.providerPicker` | Menu Picker | 搜索后端选择 |
| 数据与安全 | `devpilot.companion.cron.proactiveToggle` / `.quietStart` / `.quietEnd` / `.dailyLimitPicker` / `.addJobButton` / `.jobRow.<id>` | Switch / Picker / Button / Row | 定时任务与主动关怀 |
| 数据与安全 | `devpilot.companion.tcc.<permission>.badge` / `.actionButton` | Badge / Button | TCC 权限健康与引导 |
| 数据与安全 | `devpilot.companion.safety.killSwitchRecorder` / `.killSwitchNow` / `.resumeAfterStop` / `.vmSandboxToggle` | Recorder / Button / Switch | 急停热键、立刻急停、恢复、VM 沙盒 |
| 菜单栏快捷栏 | `devpilot.menu.companion.muteToggle` / `.meetingModeToggle` / `.killSwitchButton` / `.pendingConfirmBadge` | Button / Toggle | `ServiceMenuView` 精简伴侣快捷栏 |
| 字幕浮层 | `devpilot.companion.subtitleOverlay` | Panel | App 层独立动态字幕窗口 |

---

## 2. SwiftPM / Xcode 模块落位与零耦合方案

### 2.1 Target 归属与单向依赖 DAG

严格遵守 `desktop-pet.md` §2 与 `verify-pet-companion.py` 静态扫描规则：**`DevPilotPetKit` 保持零外部依赖、零 `DevPilotCore` 依赖、零 TCC、零网络；含 TCC/WebKit/Audio API 的 App 文件绝不命名为 `Pet*.swift`；`DevPilotRunner` 零修改。**

```mermaid
flowchart TD
    Core["DevPilotCore (SPM)\n无 AppKit / 无 TCC (含纯领域契约与既有传输层)\n新增: CompanionModels / CronSchedule /\nRiskClassifier / EgressEnvelope / JevDTOs"]
    PetCore["DevPilotPetCore (SPM)\n零变更 (MVP 仅复用现有 PetPhase)"]
    PetUI["DevPilotPetUI (SPM)\n零变更 (0-TCC 规范与扫描 100% 干净)"]
    App["MacDevPilot.app (Xcode Target — 唯一 TCC 持有者)\n含 SQLite 唯一连接 actor CompanionMemoryStore\n及 Companion*.swift (避免 Pet*.swift 混入 TCC)"]
    Runner["DevPilotRunner (Contents/Helpers/)\n零修改 — 维持既有窄授权边界"]

    App --> Core
    App --> PetCore
    App --> PetUI
    PetUI --> PetCore
```

### 2.2 文件落位清单（规划，不创建源码）

| 目标层 | 拟新增文件 | 职责边界 |
| --- | --- | --- |
| `Packages/DevPilotCore/Sources/DevPilotCore/` | `CompanionModels.swift`、`CompanionSchedule.swift`、`CompanionRiskClassifier.swift`、`CompanionDecisionContracts.swift`、`CompanionEgressEnvelope.swift`、`CompanionAvatarProfile.swift` | 纯 Swift 6 `Sendable` 模型、Cron 解析/DST/错失策略、R0–R3 确定性规则分级、`EgressEnvelope`、`taintedByL0` 状态、Jev 请求/响应 DTO 与单调安全合并函数（可 `swift test` 独立秒级回归） |
| `Apps/MacDevPilot/`（**严禁 `Pet*.swift` 命名**） | `CompanionSettingsView.swift`、`CompanionAvatarCoordinator.swift`、`CompanionOrbView.swift`、`CompanionVRMHostView.swift`、`CompanionSubtitleOverlay.swift`、`CompanionAudioHost.swift`、`CompanionSidecarSupervisor.swift`、`CompanionDecisionClient.swift`、`CompanionScheduler.swift`、`CompanionActionExecutor.swift`、`CompanionComputeArbiter.swift`、`CompanionHostBridge.swift` | UI 视图（纯 SwiftUI）、4 形态化身渲染宿主、`WKWebView`/`three-vrm` 隔离桥接、麦克风/`VPIO` 音频宿主、双通道 UDS（`control.sock`/`data.sock`）监督器、Jev HTTPS 客户端与本地回退、应用内调度器、L2 AX/AppleScript 与 L3 `ScreenCaptureKit`/`CGEvent` 宿主执行器、统一内存仲裁器 |
| 既有 App 文件最小改动点 | `SettingsWindowController.swift`、`ServiceMenuView.swift`、`QuickCommandPanel.swift`、`GlobalHotKeyRegistry.swift`、`MacDevPilotApp.swift` | 全部通过**可选参数默认 `nil`** 注入（如 `companionSettingsBuilder: (() -> AnyView)? = nil`、`companionQuickBar: (() -> AnyView)? = nil`），**零 `import DevPilotPetKit` 扩散** |
| **绝不修改** | `ClipboardController.swift`、`ClipboardPasteboard.swift`、`SmartBreakController.swift`、`DevPilotPetKit/*`、`DevPilotRunner/*` | 保护现有独立 `xcrun swiftc` harnesses 与 0-TCC 边界 |

### 2.3 保证既有独立 `xcrun swiftc` Harnesses 全绿的隔离策略

| 现有验证脚本 | 隔离保护措施 |
| --- | --- |
| `verify-pet-companion.py` / `verify-pet-market.py` | 零新增 `DevPilotPetKit` 依赖与禁用 API；**区分规范与检测集（`BL-034`）**：`desktop-pet.md` §3.2 禁用全部 7 类 TCC/网络 API，而 `verify-pet-companion.py:79–105` 实际递归扫描 `DevPilotPetKit` 包与 App 顶层 `Pet*` 前缀 Swift 文件（含 TCC/WebKit/Audio 宿主文件一律用 `Companion*` 前缀避开误触） |
| `verify-settings-window.py` | `SettingsWindowController.init` 新增 `companionSettingsBuilder: (() -> AnyView)? = nil`（默认 `nil` 时 `hasPane(.companion) == false`，侧栏与布局零变化） |
| `verify-clipboard-sampler.py` / `verify-clipboard-preview.py` / `verify-smart-break.py` / `verify-ports-ui.py` | 不修改这些 harness 编译列表中的任何 Swift 文件的 import 集合，仅通过既有 publisher/可选回调在 `MacDevPilotApp.swift` 集中接线 |
| `verify-alfred-assistant.py` / `verify-window-layout.py` / `verify-local-llm.py` | QuickCommand 4 新前缀默认 feature flag OFF；`LocalInferenceGuard` 既有 `.clipboardFiltered`/`.fileSearch` 16 KiB 逻辑不放宽；`GlobalHotKeyRegistry` 新增 `.companionKillSwitch` owner 遵循同一 `HotKeyRecordingLeaseCoordinator` 仲裁 |
| 新增独立验证脚本（建议） | `verify-companion-ui.py`（隔离 `UserDefaults` + 4 主题 + `760pt` 渲染 + `accessibilityIdentifier` + 隐藏窗口 `0 FPS`）与 `verify-companion-security.py`（双通道 UDS 负向矩阵、`taintedByL0` 零字节拦截、Jev 不可降级 R2/R3、Kill Switch 截断） |

---

## 3. 定时任务（`schedules.json`）+ L1–L3 Computer Use 对接 Jev System-1 与 R2 确认与 R3 移交

### 3.1 `schedules.json` 精确规约（单一真相源）

- 存放路径：`~/Library/Application Support/MacDevPilot/companion/schedules.json`（`0o600` 文件、`0o700` 目录、`lstat` + `O_NOFOLLOW` + 原子写 + 最大 `256 KiB`、`schemaVersion: 1`）。
- 损坏或未来 `schemaVersion` 遵循 **Fail-Closed**：保留原字节不覆盖、停用调度器并在 UI 提示显式恢复。
- **与 `HEARTBEAT.md` 严格解耦**：`schedules.json` 承载所有精确 Cron、一次性时间戳、时区、错失策略与 `approvedManifestDigest`；`HEARTBEAT.md` 仅提供自然语言关怀风格与检查清单偏好，**禁止反向解析覆盖 `schedules.json`**。

```json
{
  "schemaVersion": 1,
  "updatedAt": "2027-01-01T10:00:00Z",
  "jobs": [
    {
      "id": "job-morning-digest",
      "title": "晨间未读邮件摘要",
      "enabled": true,
      "kind": "cron",
      "schedule": {
        "cronExpression": "0 9 * * 1-5",
        "timeZone": "Asia/Shanghai",
        "misfirePolicy": "runOnceIfWithinMinutes",
        "misfireWindowMinutes": 60,
        "lastFiredInstanceID": "2027-01-01T09:00+08:00"
      },
      "suppression": {
        "respectQuietHours": true,
        "suppressInMeetingOrFullscreen": true,
        "skipOnLowBattery": true,
        "cooldownMinutes": 30
      },
      "action": {
        "type": "workflowRef",
        "workflowId": "wf-morning-mail-digest",
        "approvedManifestDigest": "sha256:0000000000000000000000000000000000000000000000000000000000000000",
        "maxExecutionTier": "L1",
        "privacyTier": "L0"
      },
      "delivery": {
        "defaultChannel": "silentBubble",
        "allowJevGate": false,
        "priority": "normal"
      }
    }
  ]
}
```

> **主动关怀（`HEARTBEAT`）与 Jev 打扰门控协作**：
> 1. MVP 只在主动关怀已开启且存在启用的预设提醒时，由一个 `Task` 对齐下一分钟边界。精确预约按各自的静默时段、会议、全屏、睡眠和电量规则执行，不消耗非预设关怀额度。以下非预设心跳策略留待后续版本，开口门槛为 `0.72`。每 `60–300s` 单一低频 `Task` 先运行**纯本地确定性抑制检查**（复用 `SmartBreak` `currentSystemPresentationOptions`、`AVCaptureDevice` discovery 状态、`CGGetOnlineDisplayList` 镜像、Pack A IOKit 低电量、睡眠/空闲、`quietHours`、每日上限）。距上次互动不足 20 分钟也抑制，默认每日 2 次。任一硬抑制命中即直接跳过，**零 LLM/零 Jev 调用**。
> 2. 后台心跳无 `.userLiteral`，MVP/V1 仅本机。调用方按 01 包 5 执行。`suppress` 和 `defer` 当次零触达。精确预约独立配送。未启用或急停时不调度。
> 3. **隐私硬底线**：凡涉及 `L0` 记忆或个人聊天/邮件摘要的主动关怀，`allowJevGate` 强制为 `false`，直接走本地规则 + 本机通知渠道。
> 4. **无人值守**仅执行已预批且摘要一致的 R0。R1 不继承交互会话授权，排队等待一次点击，R2 逐项确认，R3 只移交。MVP 不接入变更执行器，未支持操作直接拒绝。超时、关窗、重启及急停作废待批项。

---

### 3.2 对接 Jev System-1 的 Computer Use 执行状态机

**核心单调安全不变量（Monotonic Safety Invariant）**：

```swift
// 伪代码契约（Swift 6 纯函数，放 DevPilotCore/CompanionRiskClassifier.swift）
// 1. 代码确定性规则先判定 baseline 风险与禁止条件（不可绕过）
let ruleAssessment = CompanionRiskClassifier.classifyRule(action)
// 2. 若允许调用 Jev（非 taintedByL0 && 无密钥命中 && Jev 开启 && 未超时），获取 System-1 判定
let jevAssessment: JevActionJudgment? = await decisionEngine.evaluateIfAllowed(action)
// 3. 单调合并：Jev 只能升级/收紧风险，永远不能把 R2/R3 降级！
let effectiveRisk = max(ruleAssessment.risk, jevAssessment?.suggestedRisk ?? .r0ReadOnly)
// 4. 任何 R2 强制单次鼠标确认（returnKeyNotAllowed）；任何 R3 禁止自动提交
let requiresClickApproval = effectiveRisk == .r2Irreversible || (isUnattended && effectiveRisk == .r1Reversible)
let forbidsAutoCommit = (effectiveRisk == .r3RedLine)
```

- **高置信度也不豁免**：即使 Jev 返回 `confidence = 0.999`、`shouldAutoExecute = 0.99`，只要 `effectiveRisk >= .r2Irreversible`，**代码硬门控直接忽略其放行倾向**。
- **零字节回退条件**：当以下任一情况发生时，**0 字节送往 `https://api.typesafe.ai/v1/systemone`**，立即切换本地规则/小模型：
  - `session.taintedByL0 == true` 或当前动作参数含 `L0` 来源；
  - `ClipboardSecretScanner.shared.firstMatch(in:)` 命中；
  - 用户关闭 Jev 或处于离线/无 Key 状态；
  - 熔断器已在发送前开启。
- **已发送失败**。HTTP 429、5xx 或发送后超时记录一次尝试、零重试，立即本地回退。

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Classifying: 用户指令 / Cron 到达
    Classifying --> GuardBlocked: 密钥命中 / 非法路径 / 越权参数
    Classifying --> RuleAndJev: 确定性规则分级 (ruleRisk) + 可选 Jev System-1 (仅允许升级)
    RuleAndJev --> ManualTakeover: effectiveRisk == R3 (付款/转账/改 TCC/Keychain)
    RuleAndJev --> WaitingConfirmation: effectiveRisk == R2 (发消息/删文件/装软件/高危 Shell/改设置)
    RuleAndJev --> WaitingConfirmation: R1 unattended or no session grant
    RuleAndJev --> Routing: authorized R0 or interactive R1 with grant
    WaitingConfirmation --> Routing: ConfirmationArbiterStore 鼠标点击批准 (禁 Return / 禁语音盲批)
    WaitingConfirmation --> Cancelled: 超时 (60s) / 拒绝 / 关闭面板
    Routing --> ExecutingL1: L1 MCP / CLI / WorkflowRuntime / Playwright
    Routing --> ExecutingL2: L2 App Intents / 参数化 AppleScript / AX 隔离执行器
    Routing --> ExecutingL3: L3 Lume VM 或宿主机 SCK + VLM + CGEvent
    ExecutingL1 --> ExecutingL2: 无结构化接口且允许降级 (二次风险重检)
    ExecutingL2 --> ExecutingL3: 无 AX 树且用户已开启 L3 (二次风险重检)
    ExecutingL1 --> Succeeded: 执行完成且通过结果校验
    ExecutingL2 --> Succeeded: 执行完成并归还 EUI Lease
    ExecutingL3 --> Succeeded: 目标达成
    ExecutingL3 --> ManualTakeover: 置信度低 / 遇验证码 / 遇登录或支付页
    ExecutingL1 --> EmergencyStopped: Kill Switch / 急停热键
    ExecutingL2 --> EmergencyStopped: Kill Switch / 急停热键
    ExecutingL3 --> EmergencyStopped: Kill Switch / 急停热键
    WaitingConfirmation --> EmergencyStopped: Kill Switch / 急停热键
    EmergencyStopped --> Idle: 仅用户手动点击“确认恢复”解除锁存
    Succeeded --> Idle
    Cancelled --> Idle
    ManualTakeover --> Idle
    GuardBlocked --> Idle
```

### 3.3 层级迁移与审批/超时约束矩阵

| 风险 / 层级 | 触发与迁移条件 | 审批要求 | 超时 / 取消 / 资源回收 |
| --- | --- | --- | --- |
| **R0 只读** | 查本地已授权目录、公开搜索（未 `taintedByL0`）、只读状态 | 自动执行（若对应能力与 TCC 已启用） | 默认 `15s`（对齐 `WorkflowRuntime`） |
| **R1 可逆本地变更** | 移动白名单文件、写入 `CompanionInbox/`、创建待办 | 仅交互式可在首次模板确认后会话放行，无人值守逐次排队；跨边界自动升 R2 | 单步 `15s`，保存可逆记录 |
| **R2 不可逆/外部副作用** | 发消息/邮件、删文件、装软件、跑新脚本、改系统设置 | **强制 `ConfirmationArbiterStore` 单次鼠标点击批准**（`400ms` 冷却、`returnKeyNotAllowed`、精确 diff 预览、超时 `60s`）；**Jev 不可降级或豁免** | 审批前零执行；拒绝或超时即释放槽位 |
| **R3 绝对红线** | 转账/付款/下单、输入卡号/密钥、改 TCC DB、关 SIP | **禁止自动提交**：最多停在待处理页交由人工接管 | 立即释放键盘鼠标控制权 |
| **L1 → L2 → L3 降级** | 仅在上层确认无接口或失败且用户开启下层 TCC/沙盒时允许 | **每次跨层降级前重新执行 `max(ruleRisk, jevRisk)` 校验**；L3 高危探索默认进 `lume` VM（单机 `≤ 2` 台） | L2 复用 `WindowLayoutAXExecutor`（总预算 `1.2s`、单元素 `0.35s`、owner-token EUI lease）；L3 限制单任务最大步数 |

---

### 3.4 全局急停（Kill Switch）与同步关机契约

1. **零 TCC 全局急停热键**：复用 `GlobalHotKeyRegistry`（Carbon `RegisterEventHotKey`，无需 `CGEventTap`），新增 `.companionKillSwitch` owner，默认 **`⌃⌥⌘.`**，录制受 `HotKeyRecordingLeaseCoordinator` 仲裁。
2. **多入口急停**：Menu Bar `立即急停` 按钮、Settings 安全分区 `立即急停所有任务` 按钮、QuickCommand 中断按钮、L3 可选屏幕急停角、以及仅在伴侣自有窗口有焦点时接受两次非重复 `Esc`（1.5s 内，失焦清零，录制期只取消录制，不监听其他应用）。
3. **两段急停时钟（`BF-026`，避免同步等待进程/AX 突破 `< 300ms`）**：
   - **第一段（`MainActor` 同步原子截断，目标 `< 300 ms` `[推导估算]`，绝不等待子进程退出或 AX 超时）**：
     - 每个 await 返回、执行及发布结果前重验捕获的代次。恢复也不得复活旧请求，回收未完成前禁止恢复。
     1. 递增 `automationGeneration` 并置位 `isEmergencyStopLatched = true`（锁存后 Cron/Heartbeat 无法自动复活，必须用户显式点击“确认恢复”）；
     2. 立即清空 `ConfirmationArbiterStore` 中属于 companion 的待确认提案；
     3. 停止采集（麦克风 / `ScreenCaptureKit` / `CGEvent` 派发）并立即停止 TTS 播放缓冲（`30ms` fade-out + flush）。
   - **第二段（后台异步收敛，独立记录回收完成时间，不计入首段 `< 300 ms` 预算）**：
     1. 置位 L2 串行队列 `cancelled = true` 并在 `releaseDeadline` 内归还全部 EUI lease；
     2. 校验 `spawnedPID` + `proc_pidinfo` 代际防 PID 复用，异步终止 L1 子进程 / Sidecar 执行句柄（`SIGTERM → 3s → SIGKILL`）。
4. **`applicationWillTerminate` 同步清理（对齐 `smart-break.md:159`）**：
   - 在 `AppDelegate.applicationWillTerminate` **同步**调用 `companionCoordinator.shutdown()`（**禁止 `Task { shutdown() }`**）：仅做幂等同步兜底（关闭字幕/化身/WebView 窗口、注销 Carbon 急停热键、置位取消令牌、关闭 `control.sock`/`data.sock` 并在校验目录 `inode/uid/mode` 后立即 `unlink` socket 文件、发送 `SIGTERM`）。可等待阶段应在退出前先异步收敛各 `actor` 工作（`BF-027`）。

---

## 4. 验收与测试矩阵

| 类别 | 关键测试 / 验收断言 |
| --- | --- |
| **UI 与设计系统** | `SettingsPane.companion` 在真实最小窗口 **`720pt`（内容区约 `600pt` `[推导估算]`）**、`760pt` 及 `1160pt` 断点两侧关键标签/按钮零截断；未排期提供方不呈现可用态；4 套主题（`midnight`/`daylight`/`pine`/`dusk`）正文 sRGB 对比度 `≥ 4.5:1`、图标/边框 `≥ 3.0:1`；4 分区采用自定义 Tab Bar（无 4 项 `.segmented`）；布尔项全为 `.switch`（仅批量遗忘用 checkbox）；UI 文案零内部 Swift 类型名泄漏；全部 `accessibilityIdentifier` 可定位 |
| **能耗与生命周期** | 伴侣默认关闭时 **0 panels / 0 tasks / 0 sockets / 0 TCC**；隐藏 Retained Settings 后所有缩略图与预览 **0 定时器 / 0 FPS**；桌面化身空闲稳态（光团 `10s` / 像素桌宠 `15s`）后 settles 到静态 `0 FPS`；实测空闲 CPU 维持接近 `HANDOFF.md` **`~0.1%`** 基线 `[推导估算]` |
| **零耦合与回归** | `verify-pet-companion.py` 静态 0-TCC 扫描 100% 干净（零 `Pet*.swift` 新增 TCC 文件）；`DevPilotCore` 全量单测 Swift 6 `-strict-concurrency=complete -warnings-as-errors` 通过；既有 `verify-settings-window.py`、`verify-smart-break.py`、`verify-clipboard-sampler.py`、`verify-ports-ui.py`、`verify-alfred-assistant.py`、`verify-window-layout.py`、`verify-local-llm.py` 零改动通过 |
| **Jev 单调安全负向测试** | 模拟 `ruleRisk = R2` + `jevRisk = R0 (confidence = 0.999)` → 断言 `effectiveRisk == R2` 且必须经 `ConfirmationArbiterStore` 鼠标点击；模拟 `ruleRisk = R3` → 断言禁止自动提交；模拟 `taintedByL0 == true` 或密钥命中 → 断言 **0 字节发往 `api.typesafe.ai`** 且 `engineUsed == .localRule` |
| **调度与急停测试** | `schedules.json` 损坏/未来 `schemaVersion` 保留原字节 Fail-Closed；DST 切换、睡眠 `misfirePolicy` 与 **`lastFiredInstanceID`** 防跨重启重复补跑准确；全屏/会议/镜像/低电量硬抑制零出声；急停**两段独立计时**：首段同步锁存/撤调度/停采停播 **`< 300ms`** `[推导估算]`，后台异步子进程回收与 EUI lease 归还单独记录完成时间，Cron 不复活 |
