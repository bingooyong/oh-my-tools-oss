# 04. macOS Computer Use、定时任务与主动关怀及 Mac DevPilot 融合工程架构

> **文档角色**：Pattern 09 蜂群成员 `agent-automation` Round 1 独立调研与工程架构设计报告。  
> **对齐基线**：Mac DevPilot native specs（`index.md`、`local-llm-and-organizer.md`、`desktop-pet.md`、`alfred-assistant.md`、`mcp-bridge.md`、`window-management.md`、`smart-break.md`、`ui-design-system.md`、`contracts.md`、`tmux-authorization.md`）及仓库根目录 `LICENSE`（GPL-3.0）。  
> **证据标注**：所有量化指标均标注 `[实测基线]`（来自仓库 spec 或已核实官方文档）、`[推导估算]` 或 `[待业务拍板]`；开源项目链接、协议与 macOS Apple Silicon 兼容性均经 `search_web` 核实。

---

## 一、macOS Computer Use 开源调研与分级执行架构

### 1.1 主流开源项目与闭源模式横向对比

本仓库根目录 `LICENSE` 为 **GPL-3.0** `[实测基线]`。因此在选型上：MIT / Apache-2.0 / BSD-3-Clause / GPL-3.0 可合规集成；**AGPL-3.0** 权重要避开或隔离；**FSL-1.1-MIT**（非 OSI 源码可见协议）不得直接打包进 GPL-3.0 发布物。

| 项目 / 模式 | GitHub URL / 官方来源 | License | 技术栈与执行机制 | macOS Apple Silicon 兼容性 | 与 Mac DevPilot 融合评估 |
| --- | --- | --- | --- | --- | --- |
| **`trycua/cua`（含 Lume）** | https://github.com/trycua/cua (`libs/lume`) | 核心 **MIT**（注意：*Cua Spaces* 等部分客户端子目录为 **FSL-1.1-MIT**，不可合入 GPL-3.0） | Apple `Virtualization.framework` 管理本地 macOS/Linux VM；提供 `cua` SDK/daemon/driver，隔离高危 GUI 操作 | **原生支持 Apple Silicon**（M1–M4）。**硬限制**：macOS 内核强制单机最多同时运行 **2 台 macOS guest VM**（`VZError.Code.virtualMachineLimitExceeded = 6`）`[实测基线]`；Linux VM 无此数量限制 | **推荐作为 V3 沙盒执行层**：只复用 MIT 核心与 `lume` CLI/API；不打包 FSL-1.1-MIT 组件 |
| **`bytedance/UI-TARS` & `UI-TARS-desktop`** | https://github.com/bytedance/UI-TARS<br>https://github.com/bytedance/UI-TARS-desktop | **Apache-2.0**（代码与 1.5 模型权重） | Electron 桌面端 + 视觉语言模型（基于 Qwen2.5-VL，think-then-act 坐标点击）；支持 `UI-TARS-1.5-7B` | 提供原生 **`arm64` `.dmg`**；官方提示需**单显示器配置**（多屏易导致坐标映射失效）`[实测基线]`。模型端有社区 MLX（6/8-bit）与 `llama.cpp` GGUF 权重 | **参考其 grounding 模型而非 Electron 壳**：Electron 会带来双份常驻内存 `[推导估算]`；更适合经 Sidecar/llama-server/MLX 调用 7B 权重做 L3 视觉兜底 |
| **`microsoft/OmniParser`** | https://github.com/microsoft/OmniParser | 仓库主干 **CC BY 4.0**；原 `icon_detect`（YOLOv8）为 **AGPL-3.0**；V2 **`icon_detect_v3`（YOLOv9-E）与 `icon_caption` 为 MIT** | UI 截图检测 + 图标语义标注（Set-of-Mark），降低通用 VLM 坐标误差 | 默认脚本强依赖 CUDA 与 `flash_attn`（无法在 Mac 原生编译）；**Apple Silicon 需社区 MPS 补丁并绕过 `flash_attn`**，且需锁定 `transformers`/`paddleocr` 版本 | **仅按需选型（避坑 AGPL）**：若启用必须只用 MIT 版 `icon_detect_v3` + `icon_caption`，并在独立 Python Sidecar 内以 MPS/CPU 降级运行 |
| **`openclaw/Peekaboo`**（原 `steipete/Peekaboo`） | https://github.com/openclaw/Peekaboo | **MIT** | Swift 原生（~90%）+ Node MCP wrapper；`ScreenCaptureKit` 抓屏 + Accessibility 树读取与元素编号标注 + 点击/输入 | **原生 Apple Silicon**，要求 **macOS 15+ (Sequoia) 与 Swift 6.2+ 工具链** `[实测基线]`（高于 Mac DevPilot 当前 macOS 14+ 基线） | **L2/L3 最佳工程参考**：可借鉴其 AX 树编号标注与 `PeekabooBridge` UDS 代理思路；直接嵌入源码需处理 macOS 14 兼容与 Swift 6.0 工具链差异 |
| **`browser-use/macOS-use` → `browser-use/ui-harness`** | https://github.com/browser-use/macOS-use（**已归档**，2026-09-25 只读）<br>后继：https://github.com/browser-use/ui-harness | **MIT**（两者均为 MIT） | 旧版依赖 `AXUIElement`/`CGEvent`；新版 `ui-harness` 使用 Go 编译原生二进制 + `UI Harness Mac Tools.app` 协同控制 Chrome（CDP）与 macOS 原生应用 | **原生 Apple Silicon**（需显式授予 helper `.app` Accessibility 与 Screen Recording TCC） | **架构借鉴**：关注 `ui-harness` 将 TCC 权限收敛到独立签名 `.app` helper 的做法，不直接依赖已归档的 `macOS-use` |
| **`AmberSahdev/Open-Interface`** | https://github.com/AmberSahdev/Open-Interface | **GPL-3.0** | 多模态 LLM（GPT-4o/Gemini）循环截图 + 键鼠模拟桌面自动化 | 提供预编译 macOS 二进制，支持 Apple Silicon；需 Accessibility 与 Screen Recording 权限 | 协议与本仓一致，但设计偏“纯视觉盲操循环”，稳定性与安全性不如 L1→L2→L3 分级执行，仅作参考 |
| **`OthersideAI/self-operating-computer`** | https://github.com/OthersideAI/self-operating-computer | **MIT** | Python 脚本循环截图 + `pyautogui` 键鼠操作，支持云端多模态及 Ollama 本地视觉模型 | 支持在 Apple Silicon 上通过 Python 运行，但需给 **Terminal/iTerm/VS Code 授予 TCC 权限**（安全面过大） | **不直接集成**：把 TCC 授给宿主终端违背最小权限原则；仅可参考其 Ollama 本地 VLM prompt 循环 |
| **`openclaw/openclaw` macOS Node** | https://github.com/openclaw/openclaw | **MIT** | 菜单栏伴侣 App（`OpenClaw.app`）+ `OPENCLAW_NODE_EXEC_HOST=app` + `PeekabooBridge` Unix socket（`~/Library/Application Support/OpenClaw/bridge.sock`） | **原生 Apple Silicon**；核心价值在于**签名 App 代理 TCC**，避免给通用 `node` 二进制开辅助功能/录屏权限 | **安全边界核心参考范式**：Mac DevPilot 的宿主 + Sidecar 架构直接对齐此模式，把 TCC 权限严格关在签名 App 内部 |
| **`microsoft/playwright-mcp`** | https://github.com/microsoft/playwright-mcp | **Apache-2.0** | 官方 Playwright MCP server，基于浏览器 **Accessibility snapshot**（而非纯像素截图）做确定性网页操作 | **支持 macOS Apple Silicon**（需 Node.js v20+，无宿主机全局 TCC 需求） | **Web 自动化的 L1 首选**：比视觉点击更快更省 token，且可作为 Sidecar 按需拉起 |
| **`ChromeDevTools/chrome-devtools-mcp`** | https://github.com/ChromeDevTools/chrome-devtools-mcp | **BSD-3-Clause**（注：早期为 Apache-2.0，现仓库已切换为 BSD-3-Clause） | Google Chrome DevTools 团队官方 MCP，基于 CDP 控制与调试本地 Chrome | **支持 macOS Apple Silicon**（需 Node.js v20+ 与本地 Chrome） | **开发者场景 L1 补充**：适合网页性能排查、Console/Network 采集与受控浏览器操作 |
| **Anthropic Computer Use / OpenAI CUA 模式** | 官方 API 协议模式（闭源云端） | 专有服务条款（按 Token 计费） | **Anthropic**：`computer` tool primitive（截图/移动/点击/键入），强调 BYO-VM 沙盒；**OpenAI**：Responses API / `computer-use-preview` 结合受控浏览器与持久化代码沙盒（如 `exec_py`） | 云端推理无本地硬件压力，端到端受限于截图上传与网络往返（单步约 `0.5s–2s` `[推导估算]`） | **抽象统一 Tool Schema**：在 Mac DevPilot 内部定义 provider-agnostic 的动作协议（支持本机 VLM、Anthropic、OpenAI 切换），并严格叠加本地 HITL 确认门 |

> **关键风险提示（macOS 15+ Sequoia 及后续版本）**：Apple 对使用 `ScreenCaptureKit` 直接抓屏的第三方 App 强制执行**约每月一次的周期性隐私复核弹窗**（`[实测基线]`，无原生永久关闭开关）。且**若 App 频繁重签/路径变动（例如非固定 `/Applications/MacDevPilot.app` 或 ad-hoc `cdhash` 变化），TCC 会每次启动重复失效弹窗**。因此，L3 视觉抓屏只能作为可选兜底层，绝不能设为默认核心路径。

---

### 1.2 三层执行优先级架构（L1 → L2 → L3）

执行路由器（`ActionExecutionRouter`）遵循**“确定性优先、语义原生其次、视觉兜底最后”**的严格降级原则，越往上越快、越稳、越安全：

```mermaid
flowchart TD
    Req["用户指令 / Cron 触发"] --> Classify["意图解析与风险分级"]
    Classify --> Gate{"是否高危动作?\n(发送/付款/删文件/安装/高危Shell/改系统设置)"}
    Gate -->|"是"| HITL["ConfirmationArbiterStore\n强制人工确认 (禁止回车误触)"]
    Gate -->|"否"| Route
    HITL -->|"用户点击批准"| Route

    Route["ActionExecutionRouter"] --> L1["L1 确定性结构化层\nMCP / CLI / REST API / WorkflowRuntime / Playwright MCP\n延迟: ~20-300ms | 稳定性: 最高 | 默认 0-TCC"]
    L1 -->|"无结构化接口 / 失败且允许降级"| L2["L2 语义原生层\nApp Intents / Shortcuts / AppleScript / AXUIElement\n延迟: ~100-800ms | 稳定性: 高 | 需 Automation 或 Accessibility"]
    L2 -->|"自绘 UI / Canvas / 跨平台客户端无 AX 树"| L3["L3 视觉兜底层\nScreenCaptureKit + VLM Grounding + CGEvent\n延迟: ~1.5-8s/步 | 稳定性: 中 | 需 Screen Recording + Accessibility 或 Lume VM"]
    L3 -->|"命中多屏/弹窗/置信度低"| Fallback["暂停并请求人工接管"]
```

| 层级 | 执行原语 | 典型适用场景 | 单步延迟量级 `[推导估算]` | TCC 权限需求 | 安全隔离与复用设计 |
| --- | --- | --- | --- | --- | --- |
| **L1 确定性结构化层** | 现有 `WorkflowRuntime`、本地/远端 MCP Server、`Playwright MCP` / `chrome-devtools-mcp`、`Process` 参数数组（禁 shell 拼接）、REST API | 文件检索与整理、Git/Docker/本地服务维护、浏览器填表与抓取、日历/待办 API、知识库写入 `CompanionInbox/` | `20–300 ms`（本地）/ `0.3–2 s`（网络 API） | **0-TCC**（仅涉及受控目录授权或显式 API token） | 复用 `WorkflowRuntime`（DAG、digest 绑定审批、256 KiB 输出上限、15s 超时）；严格遵守 `contracts.md`（`Process` 使用 `executableURL` + 参数数组，禁止字符串拼接 shell） |
| **L2 语义原生层** | Apple **App Intents / Shortcuts**（`shortcuts run` 只允许白名单名称）、受控 **AppleScript**（预编译/参数化，禁拼接用户输入）、原生 **`AXUIElement`** 树读写与动作 | 操作原生 macOS 应用（Finder、Notes、Reminders、Mail 草稿、系统媒体控制）、提取结构化窗口控件列表、基于元素 ID 的背景点击 | `100–800 ms` | **Automation**（按目标 App 单独申请）和/或 **Accessibility** | **直接复用 `WindowLayoutAXExecutor` 隔离范式**：所有 `AXUIElement` 仅存于串行队列 `[UUID: HandleRecord]` 内；仅 `Sendable` handle 跨 Actor；总预算 `1.2s`、单元素 `0.35s`（L2 多步任务按步骤重设预算但不修改系统全局超时）；校验 `proc_pidinfo` 进程代际防 PID 复用 |
| **L3 视觉兜底层** | `ScreenCaptureKit` 单帧抓图（缩放到模型最优分辨率，禁用持续录屏）+ VLM Grounding（`UI-TARS-1.5-7B` MLX/GGUF、OmniParser V2 MIT 权重、或云端 CUA）+ `CGEvent` 键鼠合成 | 无 API 且无完整 AX 树的自绘界面（如 Electron/Qt/游戏化界面/网页 Canvas）、或无法在宿主机直连的未知第三方流程 | `1.5–8 s`/步（本机 7B MLX/GGUF 或云端 CUA 视网络而定） | **宿主机**：Screen Recording + Accessibility（每月系统复核）；**VM 模式（`lume`）**：宿主机 **0 录屏/0 辅助功能** | 双模式执行：① **Lume macOS VM 沙盒模式（首选高危/探索任务）**；② **宿主机受控执行模式**（强制单步/多步上限、置信度阈值、每步前重检 Kill Switch、禁止后台静默抢焦点） |

> **统一坐标系与多显示器陷阱**：L3 在宿主机多屏环境下必须先完成 `ScreenCaptureKit` 帧像素 → `NSScreen` logical points → CoreGraphics/AX top-left 坐标系的显式映射（复用 `WindowLayoutGeometry` 的 `menuBarScreenTopY` 翻转逻辑），并限制每轮任务绑定单一 `displayID` 或 `windowID`，避免触发类似 `UI-TARS-desktop` 在多屏下坐标漂移的问题。

---

### 1.3 Human-in-the-Loop（人在回路）确认门与急停（Kill Switch）

#### 1.3.1 高危动作分级矩阵

直接复用 Mac DevPilot 现有的 **`ConfirmationArbiterStore`**（单槽位互斥、`400ms` 冷却、绑定 `owner + proposalID`、`returnKeyNotAllowed` 禁止回车误触，详见 `contracts.md` §11）：

| 风险等级 | 涵盖动作 | 默认执行策略 | 确认 UI 与有效期 | 审计记录 |
| --- | --- | --- | --- | --- |
| **R0 只读/低风险** | 读取公开状态、查询天气/搜索、查本地已授权目录、打开应用、写入草稿箱（不发送） | 在已开启对应能力与 TCC 前提下可自动执行 | 无需弹窗；桌宠/HUD 显示简要进行态气泡 | 本地元数据环缓冲（不含敏感正文） |
| **R1 可逆本地变更** | 移动/重命名白名单目录文件、创建 Reminder/待办、写入 `CompanionInbox/`、非破坏性窗口布局 | 首次按任务模板审批后可会话级放行；跨路径/越权则升级为 R2 | 轻量确认卡或 `WorkflowRuntime` 会话级 digest 审批 | 记录操作类型、目标摘要与结果 |
| **R2 不可逆/外部副作用（强制 HITL）** | **发送消息/邮件**、**删除/覆盖文件**（尤其 `rm`/清空废纸篓）、**安装/卸载软件**（`brew`/`dmg`/`pkg`）、**执行 shell 脚本/修改配置文件**、**系统设置修改**（Network/TCC/LaunchAgents） | **强制单次人工批准**（严禁批量放行、严禁跨任务记忆跳过、严禁语音“嗯/好”在无屏确认下盲批） | `ConfirmationArbiterStore` 弹窗显示精确参数 Diff/收件人/命令全文，仅允许**鼠标点击批准按钮**（`returnKeyNotAllowed`）；默认超时 `60s` `[待业务拍板]` | 记录时间戳、审批方式、动作摘要 hash（脱敏后） |
| **R3 绝对红线 / 财务与安全凭证** | **转账/付款/下单扣款**、输入/导出银行卡密码或 Keychain 私钥、修改 `/etc/hosts`（须走现有 `ADR-HOSTS-01` 专用审批流）、关闭 SIP 或修改 TCC DB | **禁止 Agent 自动提交**：最多导航到待确认页面后立即暂停，交由用户在原 App 内亲自完成认证与支付 | 显示“请亲自完成支付/认证”接管卡片，立即释放鼠标键盘控制 | 记录触发原因与接管结果 |

> **语音确认安全规则**：即使在全双工语音对话中，用户口头说“发吧”也不得直接放行 R2/R3 动作（防止环境人声误触发、TTS 回声自激或识别错误）。语音只能将任务推进到 `pendingConfirmation` 态并播报“我已准备好给张三发邮件，请在屏幕上点一下确认”。

#### 1.3.2 急停机制（Kill Switch）

1. **零 TCC 全局急停热键**：复用 `GlobalHotKeyRegistry`（底层 Carbon `RegisterEventHotKey`，**无需 `CGEventTap` 或辅助功能权限**），建议默认绑定 **`⌃⌥⌘.`**（待确认无系统冲突 `[待业务拍板]`），用户可在 Settings → 快捷键录制并受 `HotKeyRecordingLeaseCoordinator` 仲裁。
2. **多入口急停**：Menu Bar 顶部红点按钮（一键急停）、`QuickCommandPanel` 顶部中断按钮、L3 鼠标移入屏幕急停角（opt-in，参考 PyAutoGUI fail-safe）、以及用户按下任意物理 `Esc` 连续两次（参考 `SmartBreak` 1.5s 双击 `Esc` 手感）。
3. **同步截断与进程回收**：
   - 触发急停后立即在 `MainActor` 递增全局 `automationGeneration` token，使所有排队中的 L1/L2/L3 回调与 VLM 流式响应立即失效。
   - L2 `WindowLayoutAXExecutor` 风格队列立即置位 `cancelled = true`，并在 `releaseDeadline` 内归还 EUI lease。
   - L1/Sidecar 子进程：校验已记录的 `childPID` + `proc_pidinfo` 进程代际（防止 PID 复用误杀），执行 `SIGTERM` → `3s` grace → `SIGKILL`（对齐 `LocalLLMRuntime` 卸载语义）。
   - L3 执行态：立即停止 `ScreenCaptureKit` 帧采集与 `CGEvent` 派发，恢复鼠标光标控制，并保持**“已暂停（需手动恢复）”**锁存状态，防止定时任务立刻重新拉起。

---

## 二、定时任务与主动关怀（Cron / Heartbeat）

### 2.1 自然语言 → 结构化调度规约

用户通过语音或 `QuickCommandPanel` 输入自然语言（例如：“每天早上 9 点提醒我看未读邮件摘要”“两小时后提醒我喝水”“每次我编译完且 CPU 降下来后告诉我”），经本机 `LocalLLMRuntime`（或已授权云端模型）**结构化 JSON 输出** + Swift 严格校验后持久化，**禁止保存原始自由文本让 LLM 每次盲猜**。

```json
{
  "schemaVersion": 1,
  "id": "job-9f3c2a1b",
  "title": "晨间未读邮件摘要",
  "enabled": true,
  "kind": "cron",
  "schedule": {
    "cronExpression": "0 9 * * 1-5",
    "timeZone": "Asia/Shanghai",
    "misfirePolicy": "runOnceIfWithinMinutes",
    "misfireWindowMinutes": 60
  },
  "condition": {
    "requireActiveNetwork": true,
    "respectQuietHours": true,
    "suppressInMeetingOrFullscreen": true
  },
  "action": {
    "type": "workflowRef",
    "workflowId": "wf-morning-mail-digest",
    "approvedManifestDigest": "sha256:...",
    "maxExecutionTier": "L1",
    "privacyLevel": "L0"
  },
  "delivery": {
    "channel": "petBubbleAndNotification",
    "speakIfUnmuted": false,
    "priority": "normal"
  }
}
```

三种调度原语：
1. **一次性提醒（`once`）**：绑定绝对 UTC 时间戳 + 创建时时区展示；到期触发一次后自动置为 `completed` 并归档。
2. **Cron 周期（`cron`）**：标准 5 字段表达式（分/时/日/月/周）+ 显式 IANA `timeZone`（正确处理跨时区出差与夏令时 DST）；支持 `misfirePolicy`（睡眠错过触发点后：`skip` 跳过 / `runOnceIfWithinMinutes` 窗口内补跑一次，默认防雪崩补跑）。
3. **事件触发 / 条件检查（`eventCondition`）**：低频心跳（如每 `60–300s` `[待业务拍板]` 复用单一 `DispatchSource`/`Task`）评估**纯确定性谓词**（不每分钟调 LLM 烧电/烧 token！），例如：`SmartBreak` 会话结束、电池电量低于 `20%`、已授权 `radar.v1.json` 出现 `needsApproval`、或待办文件变更。仅当谓词从 `false → true` 边沿跳变且满足冷却窗口（如默认 `>= 30 分钟`）时才唤醒 LLM 组织关怀话术。

> **安全边界**：定时任务与主动关怀**默认只能调用已预审批的 `L0/R0` 只读工作流或发送提醒**；任何涉及 `R2` 高危动作（发邮件、删文件、跑新脚本）的 Cron 到达时间后，只能弹出待审批卡片，**严禁在无人值守时静默执行**。

### 2.2 `launchd`（`SMAppService`）vs 应用内 Swift 调度器对比

| 维度 | `launchd`（`SMAppService.agent(plistName:)` / LaunchAgents） | 应用内 Swift 调度器（推荐主方案） |
| --- | --- | --- |
| **App 未运行能否触发** | 能（系统级守护或按 `StartCalendarInterval` 拉起） | 不能（依赖 `MacDevPilot.app` 菜单栏常驻，符合本产品形态） |
| **代码签名要求（关键坑点）** | **Mac DevPilot 当前本地构建使用 ad-hoc 签名**（见 `alfred-assistant.md` §3.3）。`SMAppService.agent` 强制校验 **Team ID、CMS 签名链与 Launch Constraints**，**ad-hoc 签名常直接报 `Launch Constraint Violation` / 注册失败** `[实测基线]`，并污染 BTM 数据库 | **零额外签名约束**，完美兼容本地 ad-hoc Debug/Release 与未来 Developer ID 正式签名 |
| **现有规范与生命周期对齐** | 需新增 helper/plist、`Contents/Resources/` 嵌入及卸载清理逻辑（与 `smart-break.md` §1“不新建 launchd job”相反） | **直接复用 `SmartBreakController`（单调时钟 tick、`shutdown()` 同步取消、generation 防重入）与 `WorkflowRuntime` 生命周期** |
| **系统信号与主动抑制** | `launchd` 后台拉起无 GUI/聚焦上下文，易与锁屏、全屏、会议状态脱节 | 在主进程内存直接订阅 `SmartPauseSnapshot`，零跨进程通信开销 |
| **资源开销** | 多一个常驻进程/BTM 记录 | 单一低频 `Task`（idle 时休眠至下一触发点，CPU 接近 `0%` `[推导估算]`） |

**架构决策建议**：
- **MVP / V1**：**仅使用应用内 Swift 调度器**（持久化 JSON Envelope 于 `~/Library/Application Support/MacDevPilot/companion/schedules.json`，`0o600`/`0o700` + `schemaVersion: 1`），随 `MacDevPilot.app` 菜单栏进程运行；同时可把“登录时启动”与常规设置对齐。
- **V2 / V3（可选）**：仅当项目具备稳定 **Apple Developer ID 正式签名与公证** 后，才引入 `SMAppService.agent` 作为**可选唤醒器**（仅负责在 App 被意外退出时按需拉起主 App，不直接执行任务或申请 TCC）。

### 2.3 主动关怀抑制规则（对齐 `SmartBreak` 公开系统信号）

严禁私自爬取系统日志、窗口标题或未公开 API。严格复用 `SmartBreak` 已验证的公开信号，并**诚实标记 macOS 公开 API 不可观测的盲区**：

| 抑制条件 | 数据来源 / API | 可观测性与可靠性 | 抑制动作 |
| --- | --- | --- | --- |
| **标准全屏应用**（游戏/视频/演示） | 复用 `SmartBreak` 的 `currentSystemPresentationOptions`（无需 AX） | 高（公开 API `[实测基线]`） | 抑制语音播报、桌宠主动冒泡与非紧急弹窗；紧急/手动闹钟可改为仅 Menu Bar 角标 |
| **会议 / 摄像头 / 麦克风占用** | 摄像头复用 `SmartBreak` `AVCaptureDevice` 状态（只查状态不捕获画面）；麦克风可用公开 CoreAudio device-in-use 属性 `[推导估算]` + 应用规则列表（如 Zoom/腾讯会议/Teams） | 中高（注意：**全局屏幕共享**在 macOS 公开 API 中**不可观测** `[实测基线]`，需配合手动“会议模式”兜底） | **硬静音**主动语音与弹窗，仅记录到历史/收件箱等待会议结束 |
| **显示器镜像（外接投屏演示）** | 复用 `SmartBreak` 的 `CGGetOnlineDisplayList` 镜像组成员检查 | 高（公开 API `[实测基线]`） | 视同演示场景，抑制带有个人记忆/私密提示的气泡与语音（防社死泄露） |
| **低电量 / 节能模式** | 复用 Pack A 公共 IOKit 低电量事件通知 | 高（公开 API `[实测基线]`） | 暂停非必要 Heartbeat 轮询与本机 `LocalLLMRuntime` / VLM 预热，避免加速耗电 |
| **免打扰时段（Quiet Hours）** | 应用内用户配置（如 `23:00–08:00` `[待业务拍板]`）；**注：系统级 Focus/DND 状态在公开 API 下不可靠/不可观测** `[实测基线]` | 应用内配置完全可靠；系统 DND 需标明局限 | 时段内抑制主动语音与普通提醒；仅保留用户显式设定的闹钟 |
| **锁屏 / 系统睡眠 / 长空闲** | 复用 `SmartBreak` 的睡眠与空闲检测（`NSWorkspace` 通知 + HID idle time） | **睡眠/空闲可靠；精确锁屏事件在 `SmartBreak` spec 中已标注为不可观测** `[实测基线]` | 睡眠或长空闲（如 `> 10 min` `[待业务拍板]`）期间冻结普通关怀并降为 `0 FPS`，唤醒后给予恢复缓冲期（参考 `SmartBreak` `resumeGraceSeconds >= 120s`），**严禁把错过的关怀一次性倾泻轰炸用户** |

---

## 三、Mac DevPilot 融合工程架构设计

### 3.1 现有模块精确复用矩阵

以下 14 个模块全部基于已阅读的 `.trellis/spec/mac-devpilot/native/*.md` 事实逐一映射：

| 现有模块 | 所属 Target / 规范出处 | 在赛博伴侣中的复用方式 | 严禁打破的不变量 |
| --- | --- | --- | --- |
| **`DevPilotCore`** | SPM Core Library (`index.md`) | 新增纯 Swift 无 IO 领域子模块（调度解析/Cron 计算、R0–R3 风险分级器、动作协议 DTO、Sidecar 帧解析、抑制策略纯函数），便于 `swift test` 独立单测 | 严禁引入 AppKit、TCC API 或网络副作用；遵守 Swift 6 `-strict-concurrency=complete -warnings-as-errors` |
| **`DevPilotPetKit`** | 独立 SPM (`DevPilotPetCore` + `DevPilotPetUI`, `desktop-pet.md`) | 复用 `PetStageCoordinator` / `PetSpriteLayer` 作为赛博伴侣默认低成本视觉化身（支持气泡、状态切换、未来可选扩展说话/倾听动画帧或叠加音频波形指示） | **严禁引入 `DevPilotCore` 或任何 TCC/网络 API**（`CGEvent`/`AXUIElement`/`URLSession`/`AVAudioEngine`）；继续保持 `enabled == false` 零开销、`verify-pet-companion.py` 0-TCC 静态扫描全绿、导航-only 不直接执行变更 |
| **`LocalLLMRuntime`** | `DevPilotCore` (`local-llm-and-organizer.md`) | 复用单租约（single-flight lease）、`llama-server` 参数生成（`arm64` `--ngl 99`）、`30s` watchdog + `300s` 空闲卸载（`SIGTERM`→`3s`→`SIGKILL`）、内存压力卸载及外部 Ollama `/api/tags` 探测 | 维持 `lstat` 非 symlink / `st_uid == getuid()` / SHA-256 校验；不私自绑定非 loopback 地址；注意若并发跑语音 LLM + VLM 需协调单租约与统一内存预算 |
| **`LoopbackLocalGatewayTransport`** | `DevPilotCore` (`local-llm-and-organizer.md`) | 复用其零代理 `NWConnection`（`preferNoProxies = true`、`requestEstablishmentReport` 校验）通信本机 `127.0.0.1`/`[::1]` 推理后端（如本机 llama-server、Ollama、可选本地 Sidecar HTTP） | 仅允许 `.onDevice` 数字 loopback 明文 HTTP；严禁用于 `localhost` 字符串或公网/私网地址；强制 `Accept-Encoding: identity` 与 `Connection: close` |
| **`LocalInferenceGuard`** | `DevPilotCore` (`local-llm-and-organizer.md`) | 复用输入校验（空/NUL 拒绝、64 KiB 扫描/16 KiB prompt 上限）、`ActionOrigin` 隔离（`.clipboardFiltered`/`.fileSearch` 严禁出本机）及输出 ANSI/BiDi 净化 | 严禁绕过 `LocalInferenceGuard` 将剪贴板或本地文件正文直接送往云端或语音 TTS 服务日志 |
| **`OpenAICompatibleGateway`** | `DevPilotCore` (`alfred-assistant.md`) | 作为云端深度推理、复杂工具规划、以及兼容 API 语音/多模态路由的统一出口（复用 `ALF-001` peer 校验、SSE 64 KiB 帧上限、16 MiB 响应上限、20 轮会话窗口） | ad-hoc 构建维持 `SessionGatewayCredentials`；仅在通过 `EXP-01` 签名验证后再启用持久化 Keychain |
| **`EgressGate`** | `DevPilotCore` (`alfred-assistant.md`、`GatewayContracts.swift:405–412`) | 作为**所有个人数据（记忆/邮件/微信/Obsidian/剪贴板/文件）出站前唯一网关**。**现行源码硬约束**：`GatewayConnectionPolicy.validate` 对 `profile.trustClass != .onDevice && origins != [.userLiteral]` 直接抛 `strictDataRequiresOnDevice`，且 `.strict` 即使走 `.onDevice` 也要求 `evidence.verifiedLocalModelID == profile.modelID`、`evidence.forwardingDisabled == true` 且 `!modelID.lowercased().contains(":cloud")`。拟统一升级为 **`EgressEnvelope`**（含 `origin`、`privacyTier: L0\|L1\|L2`、`sourceConnectorID?`、`redactionProofDigest?`），统一覆盖 LLM、Realtime API、联网搜索、**云端 TTS**、Cron 通知及 L1–L3 动作参数 | v1 默认个人数据/记忆全 `L0`（严禁上云，严禁放宽现行硬限）；任何 `taintedByL0 == true` 会话无条件阻断云端 LLM/Realtime/搜索/云端 TTS；`L1 .redactedSummary` 须单独立项经安全评审与 `ConfirmationArbiterStore` 确认后才可试点放开 |
| **`ClipboardSecretScanner`** | `DevPilotCore` (`local-llm-and-organizer.md`、`mcp-bridge.md`) | 复用于：① 发送前扫描用户 prompt / 记忆写入 / 语音转写文本中的密钥；② 扫描模型输出、MCP 返回值与拟执行 shell 命令，防止把 API Key/Cookie/密码朗读或发送 | 保持 `EXP-03` 零漏报/零误报基线；错误信息中禁止回显匹配原文或内部 `rule.rawValue` |
| **`WorkflowRuntime`** | `DevPilotCore` (`alfred-assistant.md`) | 作为 **L1 执行引擎**，承载可编排 DAG、digest 绑定审批、256 KiB 输出上限、15s 执行超时与 Run Script 子进程身份校验取消 | 延续“单脚本单独审阅，不进批量审批”；禁止未审阅动态生成任意 shell 自动执行 |
| **`ClipboardMCPServer`** | `DevPilotCore` (`mcp-bridge.md`) | **直接复用其 `ManagedSocket` / `ManagedSocketListener` 安全实现**作为 Swift 宿主 ↔ Companion Sidecar 通信底座；同时可作为伴侣读取近期剪贴板上下文的只读数据源 | 保留 `0o700` 目录 + `0o600` socket + `getpeereid`/`LOCAL_PEERPID` + 无 `allowSensitive` 绕过 + pre-count blocklist + `"Item not found"` 防探测oracle |
| **`WindowLayoutAXExecutor`** | `Apps/MacDevPilot` (`window-management.md`) | **直接复用其 `AXUIElement` 隔离执行范式**构建 L2 语义原生自动化执行器（串行队列 handle UUID 表、动态 deadline 不改全局超时、owner-token 状态租约、PID 代际校验） | 不把 `AXUIElement` 引用泄漏到 `MainActor` 或 `DevPilotPetKit`；默认关闭零 AX 调用；禁私有 `_AXUIElementGetWindow` |
| **`SmartBreakController`** | `Apps/MacDevPilot` (`smart-break.md`) | 复用公开系统信号采集器（全屏、摄像头状态、镜像显示器、空闲、睡眠）作为主动关怀抑制输入，并参考其单调时钟 tick + 同步 `shutdown()` 范式设计 Cron 调度器 | 不增加第二个 `AVCaptureDevice` discovery session 或重复 `NSWorkspace` 监听（见 `desktop-pet.md` §3.2 约束） |
| **`QuickCommandPanel`** | `Apps/MacDevPilot` (`alfred-assistant.md`) | 作为文字/轻量命令唤醒入口，复用 `PanelRouter`、`.nonactivatingPanel`、`hasMarkedText()` IME 守卫与 `onBeforePresentAsync` 前置捕获机制 | 保留既有 W0 精确前缀（`/wf `、`/tool `、`@bot `、`/svc `、`/port `、`find `、`/win`）与焦点归还契约，不破坏现有行为 |
| **`DevPilotAppearance`** | `Apps/MacDevPilot` (`ui-design-system.md`) | 复用全部语义 token（`DevPilotTypography`、`DevPilotMetrics`、`DevPilotSettingsCardBox`、`DevPilotSettingsRow`、`DevPilotStatusBadge`、`DevPilotButtonStyle`）与 4 套主题调色板 | 禁止在 Settings 卡片内用 ad-hoc `.caption`/`.headline`、0px inset 卡片或泄露内部 Swift 类型名 |

---

### 3.2 Swift 宿主 + 本地 Companion Sidecar 进程通信边界

#### 为什么引入独立 Sidecar，而不是把 Python/Node 塞进 Swift 主进程

- **技术生态 reality**：高质量本机流式 ASR/TTS（MLX / `sherpa-onnx`）、可选 VLM Grounding（MLX `UI-TARS-1.5-7B`）、`Playwright MCP` / `chrome-devtools-mcp`、`SearXNG` 等高度依赖 Python/Node 生态。
- **隔离优势**：避免 Python GIL/C++ 崩溃/内存泄漏拖垮菜单栏宿主，保持 Swift 6 主进程严格并发干净，且保证 `DevPilotPetKit` 与现有 Core 模块零污染。

```mermaid
flowchart LR
    subgraph Host["MacDevPilot.app (签名 Swift 6 宿主 — 唯一 TCC 持有者)"]
        UI["Settings / QuickCommand / MenuBar / PetCompanionBridge / CompanionSubtitleOverlay"]
        Gate["EgressGate (EgressEnvelope + taintedByL0) + LocalInferenceGuard + ClipboardSecretScanner"]
        Arbiter["ConfirmationArbiterStore (R2/R3 人工门)"]
        Compute["LocalComputeArbiter (统一内存与租约仲裁)"]
        AudioHost["Audio I/O 宿主 (麦克风 + CoreAudio VPIO/AEC3)"]
        Sched["CompanionScheduler + SmartPauseSignals"]
        TCCExec["L2 AX/AppleScript Executor & L3 SCK/CGEvent Executor"]
        UDSCtrl["控制面 UDS: control.sock\n0o700 dir / 0o600 / 1 MiB NDJSON\ngetpeereid + LOCAL_PEERPID + SidecarHandshake"]
        UDSData["数据面 UDS: data.sock\n0o600 / 长度前缀二进制帧\n(PCM 音频流 / 单帧缩放截图)"]
    end

    subgraph Sidecar["Companion Sidecar (独立低权限子进程，永远 0-TCC)"]
        ASR_TTS["语音推理引擎 (sherpa-onnx / mlx-audio)"]
        Mem["记忆索引 (SQLite+FTS5+NLTokenizer+vec / Reflection)"]
        MCPHost["L1 MCP 客户端 (Playwright / CDP / Connectors)"]
        VLM["可选 VLM Grounding (UI-TARS / OmniParser MIT)"]
    end

    subgraph Runner["DevPilotRunner (Contents/Helpers/)"]
        Run["受控服务进程启动器 (维持 LaunchAuthorizationBroker 既有窄边界)"]
    end

    UI <--> Gate
    UI <--> Arbiter
    Sched --> Gate
    Sched --> Compute
    AudioHost <--> UDSData
    TCCExec <--> UDSCtrl
    TCCExec -.->|"L3 单帧截图"| UDSData
    Compute -.->|"加载/卸载/降级指令"| UDSCtrl
    Gate <--> UDSCtrl
    UDSCtrl <-->|"NDJSON + SidecarHandshake\n(nonce + PID 代际 + O_NOFOLLOW)"| Sidecar
    UDSData <-->|"PCM <= 64 KiB / 截图 <= 8 MiB"| Sidecar
```

#### 宿主级统一内存仲裁（`LocalComputeArbiter`）与音频 I/O 归属

- **音频 I/O 归属（消除 TCC 越界）**：**麦克风采集与 `CoreAudio VoiceProcessingIO`（含 AirPods Spatial Audio `-10875` 降级与 AEC3）强制留在签名宿主 `MacDevPilot.app` 内**，通过独立数据面 UDS（`data.sock`）向 **0-TCC Sidecar** 推送/接收 PCM 帧；Sidecar 不直接打开麦克风设备。
- **`LocalComputeArbiter` 调度优先级**（解决 `LocalLLMRuntime` 单租约与 `mlx-audio`/Embedding/VLM 互踢问题）：
  1. **前台语音 ASR / TTS**（最低延迟保障，不可被后台任务挤占）；
  2. **前台对话 LLM**（经 `LocalLLMRuntime` 单租约调度，或低内存档回退已授权云端模型）；
  3. **后台 Embedding**（冷启/检索走 FTS5 零额外内存，热模型按需加载）；
  4. **夜间 Reflection**（仅接电空闲且无前台语音时申请租约，结束后立即 `releaseLease`）；
  5. **V3 VLM Grounding**（`32GB+` 档或空闲窗口独占加载，触发 `.warning` 内存压力时最先卸载）。

#### 统一数据目录树（对齐既有 Mac DevPilot 规范）

```text
~/Library/Application Support/MacDevPilot/
├── userData/                 # [既有] LocalLLMModelStore (models/, runtime/llama-server/, 0o700)
├── Pets/                     # [既有] 已导入 .petpack 像素包
├── AgentStatus/              # [既有] radar.v1.json (外部多 Agent 低频状态，严禁高频写伴侣口型)
└── companion/                # [新增] 伴侣根目录 (0o700, lstat 非 symlink, st_uid == getuid())
    ├── SOUL.md / IDENTITY.md / USER.md / AGENTS.md / MEMORY.md / HEARTBEAT.md   # Markdown 真值源 (0o600)
    ├── schedules.json        # 精确 Cron / 一次性提醒 / approvedManifestDigest 单一真相源 (0o600)
    ├── memory.sqlite         # SQLite + FTS5 (NLTokenizer) + sqlite-vec + 双时间表 (0o600)
    └── ipc/                  # 私有 IPC 目录 (0o700, 路径总长 < 104 UTF-8 bytes)
        ├── control.sock      # 控制面 NDJSON (0o600, 1 MiB 上限)
        └── data.sock         # 二进制数据面 (0o600, 长度前缀 PCM/截图帧)
```

> **`HEARTBEAT.md` 与 `schedules.json` 分工**：`schedules.json` 是精确 Cron 表达式、时区、触发时间与 `approvedManifestDigest` 的**唯一真相源（Single Source of Truth）**；`HEARTBEAT.md` 仅保存自然语言关怀策略偏好与检查清单，**禁止反向解析覆盖 `schedules.json`**。

#### 传输协议与安全硬约束（对比 UDS vs Loopback HTTP）

| 机制 | Unix Domain Socket（**首选：宿主 ↔ Sidecar**） | Loopback HTTP（`127.0.0.1` + `NWConnection`） |
| --- | --- | --- |
| **适用范围** | 宿主 ↔ 本地 Companion Sidecar 控制面与音频/帧流 | 对接本机已有服务（`llama-server`、Ollama、可选独立 `SearXNG`） |
| **复用基线** | 直接复用 `ClipboardMCPServer` 的 `ManagedSocket` / `ManagedSocketListener` | 直接复用 `LoopbackLocalGatewayTransport`（`preferNoProxies = true`） |
| **同机认证** | 内核级 **`getpeereid`（`uid == getuid()`）+ `LOCAL_PEERPID`（校验等于宿主 spawn 的子进程 `pid` 及代际，绝不轻信客户端自报 PID）** | 仅靠 loopback + ephemeral bearer token（无内核 peer PID 保障，存在同机其他进程探测面） |
| **文件系统防篡改** | 私有目录 `~/Library/Application Support/MacDevPilot/companion/ipc/`（mode `0o700`，`lstat` 校验 `S_IFDIR`、`st_uid == getuid()`、记录 `inode`）；socket 路径 `< 104` UTF-8 字节、无 NUL、`chmod 0o600`、`O_NOFOLLOW`、`SO_NOSIGPIPE`、`FD_CLOEXEC` | 不涉及 socket 文件 |
| **消息上限与背压** | **双通道分离**（不破坏现行 `ManagedSocketListener` 的纯文本 NDJSON 契约）：① **控制面 `control.sock`** 沿用 **`1 MiB` NDJSON 按行上限**；② **数据面 `data.sock`** 采用独立长度前缀二进制帧（PCM 音频帧 `<= 64 KiB`、L3 单帧缩放截图 `<= 8 MiB` `[推导估算]`，带魔数与序列号）；两通道合计最大并发连接 `<= 4`，非阻塞读写处理 `EINTR`/`EAGAIN`/`EWOULDBLOCK` 与有界超时 | 沿用 `GatewayLimits.maxRequestBytes` / SSE `64 KiB` 帧上限 |
| **与 `DevPilotRunner` 关系 & `SidecarHandshake`** | **不扩展 `DevPilotRunner`，也不复用面向 Runner 的 `LaunchAuthorizationBroker`**（维持 `tmux-authorization.md` 既有窄授权面）。宿主内 `CompanionSidecarSupervisor` 通过 `Process`（参数数组、无 shell）拉起 Sidecar，并执行最小 **`SidecarHandshake`**：经一次性匿名管道传入 `32` 字节 `SystemRandomNumberGenerator` nonce（不经命令行 argv、不写日志/磁盘）→ Sidecar 连接 `control.sock` 首帧回传 nonce + `protocolVersion` → 宿主同时校验 `getpeereid`、`LOCAL_PEERPID == spawnedPID`、`proc_pidinfo` 进程代际与一次性 nonce 匹配后才放行（失败即断链并回收进程） | 无需变动 Runner |
| **生命周期清理** | `applicationWillTerminate` 时同步 `stop()`：取消 accept/read 任务、关闭 fd、验证目录 `inode/uid/mode` 后立即 `unlink` socket，并向 Sidecar 发送 `SIGTERM` → `3s` → `SIGKILL` | 仅需关闭连接与卸载被托管子进程 |

> **关键安全原则（对齐 `OpenClaw` PeekabooBridge 教训）**：Companion Sidecar（无论 Python 还是 Node）**本身永远是 0-TCC 沙盒化工人进程**。需要麦克风、辅助功能、`ScreenCaptureKit`、`CGEvent`、Apple Events 时，Sidecar 只能发结构化 RPC 请求给**签名后的 `MacDevPilot.app` 宿主**，由宿主完成风险分级、`ConfirmationArbiterStore` 审批、Kill Switch 检查后代为执行。

---

### 3.3 渐进式 Opt-in macOS TCC 权限模型

默认安装与首次启动：**所有伴侣能力关闭，严格保持 0-TCC 基线**。每项 TCC 权限与具体功能强绑定，仅在用户于 Settings 显式拨开开关并点击“授权”时触发申请；拒签或撤销后仅优雅降级对应能力，绝不阻断 Mac DevPilot 其他功能或弹窗死循环。

| macOS TCC 权限 | 对应赛博伴侣功能 | 默认状态 | 申请时机 | 拒绝/撤销后的降级策略 | 代码隔离位置 |
| --- | --- | --- | --- | --- | --- |
| **无（0-TCC 基线）** | 文本对话、本机 `LocalLLMRuntime`、像素桌宠、`QuickCommandPanel`、L1 MCP、应用内 Cron、Playwright MCP、全屏/空闲/电量抑制 | 仅伴侣文字入口可选开启 | 无需系统弹窗 | 完整可用“纯文本伴侣 + 确定性工具助理” | `DevPilotCore` / `DevPilotPetKit` / `CompanionSidecar` |
| **Microphone（麦克风）** | 全双工语音对话、唤醒词监听、语音备忘 | **关闭** | 用户显式开启“语音对话”开关时 | 降级为纯文本输入；保留 TTS 播报输出 | `Apps/MacDevPilot` 语音宿主模块（**禁入 `DevPilotPetKit`**） |
| **Speech Recognition（语音识别）** | 仅当用户选择 Apple 原生 `SFSpeechRecognizer` 时需要 | **关闭** | 选择 Apple 识别引擎时 | 默认改用本机 Sidecar `whisper`/`SenseVoice`/`sherpa-onnx`（只需麦克风，不额外弹语音识别 TCC） | `Apps/MacDevPilot` |
| **Accessibility（辅助功能）** | L2 `AXUIElement` 语义读写操作、L3 `CGEvent` 键鼠注入（注：与现有窗口布局共享同一宿主 TCC） | **关闭** | 开启“原生应用语义操控”或“桌面操控”时 | 降级为仅 L1（MCP/CLI/Workflow/Playwright），并在结果中提示“需要辅助功能权限才能直接操作该应用界面” | `Apps/MacDevPilot` 复用 `WindowLayoutAXExecutor` 隔离模式 |
| **Screen Recording（屏幕录制）** | L3 视觉兜底抓屏（`ScreenCaptureKit`）、“看看我屏幕上这个报错”问答 | **关闭** | 显式开启“视觉兜底 / 屏幕理解”时（**同时提示 macOS 15+ 每月会系统弹窗复核一次**） | 降级为仅 L1/L2，或提示用户手动拖拽截图粘贴（无需录屏权限） | `Apps/MacDevPilot` 视觉捕获宿主 |
| **Automation（自动化 / Apple Events）** | 按目标 App（Mail、Reminders、Notes、Finder 等）发 AppleScript 读写 | **关闭** | 用户为某具体连接器点击“连接 Mail / Reminders”时按需触发 | 改走 IMAP/JMAP（Mail）或用户手动导出/草稿粘贴；每项 App 独立状态展示，不连坐其他连接器 | `Apps/MacDevPilot` L2 适配器 |
| **Full Disk Access（完全磁盘访问）** | **非默认路径**：仅在用户坚持让工具访问 Apple Mail `Envelope Index` 或受保护系统目录时 | **关闭** | 复用 `AlfredCommandCoordinator.openFullDiskAccessSettings()` **只引导打开 `Privacy_AllFiles` 页面，不宣称已授权** | 首选 IMAP/JMAP 与 `NSOpenPanel` 显式单目录授权（复用 `FileSearch` 思路），绝大多数用户**无需开 FDA** | 仅 Settings 引导链接，无默认扫描 |

---

### 3.4 UI 融合点建议（严格遵守 `ui-design-system.md`，不改动现有代码）

已核查 `ui-design-system.md` §3 当前已占用的 **15 个** `SettingsPane` SF Symbol：
`gearshape`、`server.rack`、`wrench.and.screwdriver`、`network`、`leaf`、`list.clipboard`、`pawprint`、`cup.and.saucer`、`macwindow.on.rectangle`、`doc.text.magnifyingglass`、`flowchart`、`sparkles`、`cpu`、`paintpalette`、`keyboard`。

1. **Settings 新 Pane：`伴侣`（`.companion`）**
   - **唯一 SF Symbol**：建议使用 **`waveform.and.mic`** 或 **`bubble.left.and.waveform`**（待最终在 macOS 14 SF Symbols 集合核验可用性，且确认与上述 15 个零冲突）。
   - **布局契约**：子视图仅用 `.frame(maxWidth: .infinity, alignment: .leading)`（不重复写 `maxWidth: 996` 或 `42pt`/`24pt` 外边距）；卡片全部使用 `DevPilotSettingsCardBox`（`18pt` inset）；字号统一 `DevPilotTypography`（禁 `.caption`/`.headline`）；开关统一 `.toggleStyle(.switch).labelsHidden().tint(palette.primary)`；状态用 `DevPilotStatusBadge(text:systemImage:color:)`（如“已连接 / 已静音 / 需权限 / 沙盒中”），配图标+文字，兼顾 `midnight`/`daylight`/`pine`/`dusk` 四主题对比度（正文 ≥4.5:1，图标/描边 ≥3:1）。
   - **分区规划**：① 伴侣与双模式开关（赛博女友温度 ↔ 严谨助理）与语音/静音；② 隐私与出站分级（`L0/L1/L2` 总览 + 连接器开关）；③ 自动化与 TCC 权限健康检查（每项独立 Opt-in 与降级说明）；④ 定时任务与主动关怀（列表、免打扰时段、抑制规则）；⑤ 安全与急停（急停热键、Lume VM 沙盒开关、高危确认规则）。
   - **文案卫生**：严禁在 UI 暴露 `ConfirmationArbiterStore`、`ManagedSocketListener`、`WindowLayoutAXExecutor`、`LocalInferenceGuard` 等内部 Swift 类型名。
2. **`QuickCommandPanel` 唤醒（统一前缀汇总）**
   - 汇总全部 4 个伴侣新增前缀（**默认全部 feature flag OFF**，零干扰既有 W0 路由 `/wf `、`/tool `、`@bot `、`/svc `、`/port `、`find `、`/win`）：

   | 新前缀 | 归属能力 | 默认状态 | 备注 |
   | --- | --- | --- | --- |
   | `/ask ` | 伴侣对话 / 查记忆 | OFF | 严格遵守 `taintedByL0` 污点锁与 `EgressEnvelope` |
   | `/do ` | 分级自动化任务（L1→L2→L3） | OFF | 命中 R2/R3 必经 `ConfirmationArbiterStore` |
   | `/cron ` | 自然语言创建定时任务 | OFF | 解析后落库 `schedules.json` 单一真相源 |
   | `/web ` | 联网搜索（来自 `03` 规划） | OFF | 仅在当前会话未 `taintedByL0` 时放行外部查询 |

   - 全部前缀在 `PanelRouter` 统一登记，严格遵循选中模式锁定、`hasMarkedText()` 中文输入法守卫与 `onBeforePresentAsync`。
3. **桌宠（`DevPilotPetKit`）状态联动与独立字幕浮层**
   - **严禁高频写 `radar.v1.json`**（`radar.v1.json` 仅用于外部多 Agent 低频状态文件监控，TTL `1–300s`）。高频伴侣状态（`idle` / `working` / `needsApproval` / `errorUnhealthy` / `sleeping`）、说话态与音量振幅**仅走内存态 `PetCompanionBridge` 可选回调**，保持 `DevPilotPetKit` 0-TCC / 零依赖不变量。
   - **动态语音字幕独立层**：为严格保护 `PetBubbleCatalog` 的 **100% 编译期静态模板与零原文泄漏不变量**，实时流式语音字幕与回答摘要**不写入桌宠气泡**，而是由 App 层独立的 **`CompanionSubtitleOverlay`**（非激活浮层、遵循 `reduceMotion` 与四主题对比度）承载；桌宠气泡仅显示“正在聆听/思考中/等待确认”等静态模板状态。
4. **Menu Bar 快速控件 & UI 验收门禁**
   - 在现有 `ServiceMenuView` 增加精简伴侣快捷栏（可折叠/默认关）：① **一键静音语音**；② **暂停主动关怀 1 小时 / 会议模式**；③ **高显眼“急停自动化”按钮**（带当前运行步骤计数）；④ 显示最近待确认 R2 动作角标并跳转主窗口审批（不在狭小 popover 内误触批准高危动作）。
   - **UI 验收门禁**（对齐 `local-llm-and-organizer.md` §2 与 `ui-design-system.md`）：Settings 新 pane 必须在 **`760px` 最小宽度**下确认关键按钮/标签零截断，并在 `midnight` / `daylight` / `pine` / `dusk` 四主题下验证 rendered sRGB 对比度（正文 `>= 4.5:1`，图标/描边 `>= 3:1`）及 `accessibilityIdentifier` 稳定性。

---

## 四、分阶段工程路线图（MVP → V1 → V2 → V3）

> 以下工作量均为面向 1 名熟悉 Swift 6 + Python/AI 工具链的工程师的 **`[推导估算]`**，不含 Apple Developer ID 申请周期与人工真机验收排期。

| 阶段 | 核心目标 | 交付范围 | 前置依赖与关键风险 | 工作量 `[推导估算]` | 验收门禁（Exit Gate） |
| --- | --- | --- | --- | --- | --- |
| **MVP（纯文本 + 记忆 + 基础 Cron，0 新 TCC）** | 跑通“有记忆、懂你、可提醒”的赛博伴侣最小闭环，严格保持 **0-TCC** | • Markdown 人格体系（`SOUL`/`IDENTITY`/`USER`/`AGENTS`/`MEMORY`/`HEARTBEAT`）<br>• 应用内 Swift 调度器（`once` + `cron`）与 `SmartBreak` 抑制联动<br>• 接入 `LocalLLMRuntime` + `OpenAICompatibleGateway` + `EgressGate`<br>• `/ask ` / `/cron ` 入口 + Settings `.companion` 基础版 + 桌宠状态联动 | 依赖与 `memory-soul` 冻结文件 schema；无新 TCC 风险 | **2–3 周** | • `DevPilotCore` 全量单测（含 Cron/DST/抑制边界）Swift 6 `-warnings-as-errors` 通过<br>• `verify-pet-companion.py` 0-TCC 静态扫描 100% 通过<br>• 未开启时 0 进程、0 定时器、0 磁盘高频写入<br>• 含密钥文本 100% 被 `ClipboardSecretScanner` + `EgressGate` 拦截 |
| **V1（全双工语音 Sidecar + 确定性 L1 自动化）** | 引入可打断自然语音对话 + 安全 UDS Sidecar + L1 浏览器/工具执行 | • 实现 `CompanionSidecarSupervisor`、控制面 `control.sock`（`1 MiB` NDJSON + `SidecarHandshake`）、数据面 `data.sock`（二进制 PCM 帧）与宿主 **`LocalComputeArbiter`**<br>• 宿主持有麦克风/`CoreAudio VPIO` + 集成流式 ASR/TTS 0-TCC Sidecar（`sherpa-onnx` / `mlx-audio`）<br>• 接入 `Playwright MCP` / `chrome-devtools-mcp` 与 `WorkflowRuntime`（L1）及独立 `CompanionSubtitleOverlay`<br>• 接入 `ConfirmationArbiterStore`（R2/R3 强确认）+ 碳热键全局急停<br>• 首项 Opt-in TCC：Microphone | 依赖 `voice-companion` 确定语音栈与 `16GB/24GB` 内存预算；风险：声学回声消除（AEC）调优与音频断流 | **4–6 周** | • UDS 负向安全测试矩阵全绿（symlink/越权/非匹配 PID/nonce 重放/超限帧/退出立即 unlink）<br>• 实测端到端 Barge-in 打断与 Kill Switch `< 300ms` 生效 `[推导估算]`（V1 真机实测门禁）<br>• R2 动作回车键不可批准（`returnKeyNotAllowed`）且语音“嗯”不误放行<br>• `760px` 无截断与桌面四主题 sRGB 对比度视觉审查符合 `ui-design-system.md` |
| **V2（个人数据连接器 + L2 语义原生自动化）** | “充分了解我” + 稳定操作 macOS 原生应用 | • 接入 `data-connectors`（Obsidian Vault、IMAP/JMAP Email、搜索、合规级 WeChat 导入）+ 统一 `L0/L1/L2` 防火墙<br>• 实现 L2 执行器：白名单 `App Intents`/`Shortcuts`、参数化 AppleScript、复用 `WindowLayoutAXExecutor` 隔离机制的 `AXUIElement` 执行器<br>• 夜间 Reflection 记忆巩固 + 主动关怀事件谓词<br>• （可选，若获 Developer ID 签名）`SMAppService.agent` 崩溃/退出唤醒器 | 依赖稳定签名以避免每次更新 TCC 失效；WeChat/WeCom 合规红线需业务拍板 | **4–6 周** | • `L0` 数据在模拟云端路由下 0 字节出站<br>• L2 `AXUIElement` 执行器满足 deadline 超时退出与 EUI lease 归还测试<br>• Apple Events 按 App 单独拒签后可优雅降级，不拖垮其他模块<br>• 连续 72 小时 Cron + 主动抑制稳定性测试（含全屏/会议/睡眠/低电量） |
| **V3（L3 视觉兜底 + Lume macOS VM 沙盒）** | 覆盖无 API / 无 AX 的长尾 GUI 任务，同时把高危探索关进 VM | • 集成 `trycua/cua`（仅 MIT 核心/`lume`）提供可选本地 macOS VM 沙盒（严守单机 ≤2 台上限）<br>• 集成宿主机受控 L3：`ScreenCaptureKit` 单帧 + VLM grounding（`UI-TARS-1.5-7B` MLX/GGUF 或 MIT 版 OmniParser V2 或云端 CUA）+ `CGEvent`<br>• 多步任务轨迹回放、单步置信度门控与人工接管 | 硬件要求高（建议 `32GB+` 统一内存跑本机 VLM 或 VM `[推导估算]`）；macOS 15+ 每月一次录屏复核弹窗限制 | **5–8 周** | • 高危探索默认运行在 Lume VM，宿主机 0 文件/TCC 污染<br>• 宿主机 L3 多屏/Retina 坐标换算误差测试通过<br>• 遇支付/登录/验证码 100% 触发 R3 人工接管停机<br>• GPL-3.0 依赖审计确认零 FSL-1.1-MIT / AGPL-3.0 权重混入发布包 |

---

## 五、需要与其他团队对齐的跨模块接口问题

> **Round 2 跨模块对齐结论**：已根据 `verifier` #13 红队审计同步修订 `EgressEnvelope`（`GatewayContracts.swift:405–412`）、`LocalComputeArbiter` + 宿主 Audio I/O 归属、`SidecarHandshake` 与双 UDS 分离、内存态 `PetCompanionBridge` + `CompanionSubtitleOverlay`（禁高频写 `radar.v1.json`）、统一目录树与 `schedules.json` 真相源、以及 QuickCommand 4 新前缀与 `760px` 四主题验收门禁。

1. **致 `@voice-companion`（统一内存仲裁 & 音频归属 — 已对齐）**：
   - 双方统一由宿主 `MacDevPilot.app` 持有麦克风与 `CoreAudio VPIO`/AEC3（通过 `data.sock` 推 PCM 给 0-TCC Sidecar），并由宿主 **`LocalComputeArbiter`** 统一仲裁 `LocalLLMRuntime` 单租约、`mlx-audio`、Embedding 与 V3 VLM 内存优先级；动态字幕归 App 层 `CompanionSubtitleOverlay`。
2. **致 `@memory-soul`（调度真相源 & 夜间 Reflection — 已对齐）**：
   - 固化 **`schedules.json`** 为精确 Cron 与 `approvedManifestDigest` 单一真相源，`HEARTBEAT.md` 仅作关怀偏好/清单（禁反向解析覆盖）；夜间 Reflection（`02:00–05:00` 接电空闲 + 非低电量 + 无会议）统一挂在应用内 Swift 调度器并经 `LocalComputeArbiter` 申请/释放 `LocalLLMRuntime` 租约。
3. **致 `@data-connectors` & `@verifier`（统一出站信封 — 已对齐）**：
   - 基于现行 `GatewayContracts.swift:405–412` 硬约束，统一收敛 **`EgressEnvelope`** 与**会话级 `taintedByL0` 污点锁**，将 LLM、Realtime API、联网搜索、**云端 TTS**、Cron 通知及 L1–L3 动作参数全部纳入同一道 `EgressGate`（v1 默认个人数据/记忆全 `L0` 禁出站）。
