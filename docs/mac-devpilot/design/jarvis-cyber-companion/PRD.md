# Mac DevPilot × 赛博伴侣（Jarvis Cyber Companion）总纲 PRD

> **版本**：**v1.1 Audited**（`Pattern 05` `APPROVED` + `Pattern 11` Orca 跨厂商对抗审计 `GLM-5.4` vs `GPT-6.3-Astra` → **`77` 项去重有效缺陷 `12 High / 55 Med / 10 Low` 定向修补后可进 `MVP-01`**）  
> **协作模式**：`Pattern 03（并行规格设计）` + `Pattern 05（只读审查与批评）` + `Pattern 11（跨厂商对抗审计）`  
> **目标基线**：`oh-my-tools-oss / apps/mac-devpilot`（Swift 6、macOS 14+、仓库根目录 `LICENSE` 为 **GNU GPL v3**、空闲基线 **`~0.1%` CPU / `~37 CSW/s` / `36 MB` 内存** `[实测基线]`）  
> **实现前源码锚点**（行号对应审计时的版本，实施后按类型与方法名定位）：
> - `WorkflowContracts.swift:136–161`（`SensitiveClass` 仅 `standard`/`strict`；`ActionOrigin: String` 原始值枚举位于 **`:142`**，证明字段外置独立 DTO）
> - `GatewayContracts.swift:399–414`（`enum GatewayConnectionPolicy` `:399`；`.localOnly` 阻断 `:404–406`；非 `.userLiteral` 上云抛 `strictDataRequiresOnDevice` `:407–409`；`.strict` `.onDevice` 校验 `:410–414`）
> - `GatewayContracts.swift:470–569`（`EgressGate` 为单槽具体 `actor`，`EgressLease` 构造 `fileprivate`，`:525` 硬限 16 KiB，**`:526–533`** 硬编码路径白名单）
> - `GatewayTransport.swift:153–163`（`PeerBoundGatewayTransport.send` 硬编码 `GET /models`、`POST /chat/completions`）
> - `GatewayTLSTransport.swift:108–139`（`GatewayTLSTarget` 硬编码 `models` / `chat/completions`，且 `POST` 强制 `headers.count == 3` 含 `Accept`）
> - `GatewayHTTPReader.swift:47–59`（非 2xx 丢弃响应头与正文，当前丢失 429 `Retry-After`）
> - `LocalInferenceGuard.swift:51–53`（`maxPromptBytes = 16 KiB` `:52`、`maxScanBytes = 64 KiB` `:53`）
> - `SettingsWindowController.swift:301`（`contentMinSize = NSSize(width: 720, height: 520)`）  
> **证据标注**：`[实测基线]` / `[推导估算]` / `[待业务拍板]`。  
> 原审计阶段仅交付设计和 Delta Spec。2027-01-01 用户确认定稿后继续实现 `MVP-01` 至 `MVP-08`。§9 记录最终取舍，V1–V3 保留为后续规划。

---

## 1. 执行摘要与协作模式说明

本 PRD 承接已完成红队闭环的调研基线（[research/README.md](../../research/jarvis-cyber-companion/README.md)），并融合用户最新拍板的两项核心要求：

1. **引入 TypeSafe AI Jev（System One）作为快决策层**：把“意图与脑路由 / 情绪与语气 / 隐私辅助提示 / 记忆重排与晋升筛选 / 主动关怀打扰门控 / Computer Use 风险评估 / 回复质量复核”从脆弱的 LLM Prompt-and-Parse 剥离出来，交给**类型化、概率校准、并行推测扇出（Parallel Speculative Fan-Out）**的 System-1 原语层；同时明确 Jev 是**闭源云端模型（`.publicCloud`）**，发送前拒绝时外发 0 字节，已发送后超时或失败时不重试。两者均回退 `LocalRuleAndLLMDecisionFallback`。
2. **引入可配置多形态赛博助手形象引擎**：支持 **`sciFiBreathingOrb`（呼吸语音科技光团）**、**`pixelPet`（像素桌宠）**、**`vrm3DCompanion`（3D 动态女仆管家 / 虚拟伴侣）** 与 **`minimalMenuBar`（极简菜单栏隐身模式）** 实时热切换且不断开语音流，同时支持 3 套人设预设（`cyber_girlfriend` / `maid_butler_3d` / `jarvis_orb`）联动或解耦混搭。

**协作与审查闭环**：Phase 1 由 5 位专家并行产出 `01`–`05` 规格书（`Pattern 03`）→ `@verifier` 执行 `Pattern 05` 只读跨文档一致性审查并给出 `APPROVED`（[06-critic-review.md](./06-critic-review.md)）→ Orca 跨厂商对抗审计 `Pattern 11`（`zcode/GLM-5.4` vs `codex/gpt-6.3-astra` + Gemini 独立裁判，[adversarial-audit-ledger.md](./audit-glm-gpt/adversarial-audit-ledger.md)）揭露 `77` 项真实源码级阻断与细节缺陷 → 按 §9 追加规划裁决。审计记录只证明设计阶段的结论，工程验收独立记录。

---

## 2. 已锁定决策总表（D1–D8 + Jev + 多形态形象）

| 编号 | 决策项 | 已锁定结论 |
| --- | --- | --- |
| **D1** | 默认硬件档位与云端预算 | **16GB 混合轻装档**为默认推荐（本机 ASR/TTS + 云端 `DeepSeek Flash` `~$1–$3/月` `[推导估算]`），24GB/32GB+ 支持甜点全本机级联；高价云端 Realtime 默认关 |
| **D2** | `EgressGate` `.redactedSummary` (L1) | **MVP/V1 个人数据与记忆全锁 `L0` 本机（零例外）**；V2 经安全评审完备后再试点带 `redactionProofDigest` + `ConfirmationArbiterStore` nonce 的 `.redactedSummary` / `.personaContract` |
| **D3** | WeChat macOS 4.x 接入策略 | **仅内置 Tier A**（用户主动导出/备份文件导入，零 SQLCipher 解密入口、零取钥代码、严禁 Tier C Hook/重签名/关 SIP） |
| **D4** | 联网搜索默认后端 | **Exa / Brave Search API 为默认**（Exa 每月 `$10` 免绑卡 / Brave `$5` 免费额度），开发者可选切换 Colima 本地 SearXNG（AGPL-3.0 容器隔离） |
| **D5** | 正式 Apple Developer ID 签名 | **V1 → V2 前推进正式签名**，以解锁持久化 Keychain（`EXP-01`）、稳定 TCC（防重签弹窗死循环）与可选 `SMAppService` 唤醒器 |
| **D6** | 全局急停热键 / 静默时段 / 主动关怀上限 | 急停热键默认 `⌃⌥⌘.`（Carbon 0-TCC，可录制）；静默时段 `23:30–08:30`；每日非预设关怀 默认 2 次（可调 1–3）；R2 确认超时 `60s`（均保留用户在 Settings 调整） |
| **D7** | 开源协议与商业化合规 | 本仓根目录为 **GNU GPL v3**；只合入 MIT / Apache-2.0 / BSD 兼容依赖；杜绝 `FSL-1.1-MIT` / `AGPL-3.0` / `CC-BY-NC` / `Qwen Research License` / `TEN` 终端禁用条款 / 未授权 VRoid 预设网格；**`google/embeddinggemma-300m` 官方为 `license=gemma`（非 Apache-2.0），移出已核准随包权重清单**（默认推荐 `Qwen3-Embedding-0.6B` Apache-2.0，`BL-026`） |
| **D8** | 虚拟化身演进路线 | 升级为**多形态可配置引擎**：`sciFiBreathingOrb`（默认零素材低耗）+ `pixelPet`（既有 `DevPilotPetKit` 内存联动）+ `vrm3DCompanion`（**`WKWebView` + `@pixiv/three-vrm` MIT**，零内置角色资产）+ `minimalMenuBar`（暂缓 Live2D 专有 SDK） |
| **NEW-1** | **Jev System-1 快决策层** | Opt-in 云端 `.publicCloud`（默认关）；**单调安全不变量（只升不降）**；`taintedByL0`/密钥/非 `.userLiteral`/离线等发送前拒绝为 0 字节，已发送超时为 0 重试，均本地回退 |
| **NEW-2** | **默认 0-TCC 与能耗红线** | 伴侣总开关默认 `enabled == false`（0 panel / 0 WebView / 0 task / 0 socket / 0 TCC）；**签名 `MacDevPilot.app` 宿主是唯一 TCC 持有者**，Sidecar 永远 **0-TCC**；空闲/隐藏态 **`0 FPS`** 守住 `~0.1%` CPU 基线 |

---

## 3. 端到端系统架构图

```mermaid
flowchart LR
    subgraph Host["MacDevPilot.app (签名 Swift 6 宿主 — 唯一 TCC 持有者)"]
        AudioHost["Audio Host\n(麦克风 + CoreAudio VPIO/AEC3)"]
        Avatar["Configurable Avatar Engine\n(Orb / PixelPet / VRM WKWebView / Minimal)"]
        SubOverlay["CompanionSubtitleOverlay\n(独立动态字幕, 默认关, 已净化)"]
        UI["Settings (.companion) / QuickCommand\n(/ask /do /cron /web) / MenuBar"]
        JevClient["Jev System-1 Client\n(.publicCloud, jev-1.14.0, 300-600ms 熔断)"]
        Fallback["LocalRuleAndLLMDecisionFallback\n(零泄漏本地规则 / 小模型)"]
        Egress["EgressGate (LLM=1) + 4槽 Jev EgressGate 池\n(EgressEnvelope + taintedByL0)"]
        MemStore["actor CompanionMemoryStore\n(SQLite 唯一连接所有者: WAL + FTS5 secure-delete)"]
        Secret["ClipboardSecretScanner\n(64 KiB 扫描, 无原文报错)"]
        Arbiter["ConfirmationArbiterStore\n(仅 R2 与待批 R1 鼠标点击, 禁回车)"]
        Compute["LocalComputeArbiter\n(统一 Metal 内存与租约优先级)"]
        Sched["CompanionScheduler\n(schedules.json + SmartBreak 抑制)"]
        Exec["L1 Workflow/MCP + L2 AX/AppleScript\n+ L3 SCK/CGEvent & 两段急停"]
        UDS["双通道 UDS\n(control.sock 1MiB NDJSON + data.sock 二进制帧)"]
    end

    subgraph Cloud["外部云端服务 (仅非 L0 且非 taintedByL0)"]
        JevAPI["TypeSafe AI Jev\n(POST /v1/systemone)"]
        CloudLLM["System-2 云端 LLM / Search\n(DeepSeek / Claude / Exa / Brave)"]
    end

    subgraph Sidecar["0-TCC Companion Sidecar (独立子进程)"]
        Voice["Silero + Smart-Turn v3\n+ SenseVoice + mlx-audio TTS"]
        Conn["DataConnectors\n(Obsidian / Email / WeChat Tier A / WeCom L0)"]
        VLM["V3 可选 VLM / Lume VM"]
    end

    subgraph CorePkg["既有隔离边界 (零改动 / 不标整个 DevPilotCore 无网络)"]
        PetKit["DevPilotPetKit (0-TCC / 零外部依赖)"]
        LocalLLM["LocalLLMRuntime (127.0.0.1 loopback)"]
        Runner["DevPilotRunner (既有窄授权边界)"]
    end

    AudioHost <-->|"PCM <= 64 KiB"| UDS
    UDS <--> Voice
    UDS <--> Conn
    UDS <--> VLM
    MemStore <--> UI
    MemStore -.->|"V1 Sidecar 仅收发检索/写入请求"| UDS
    Voice -.->|"内存态 RMS/情绪 (<=12Hz)"| Avatar
    Voice -.->|"流式字幕"| SubOverlay
    Avatar -.->|"仅 pixelPet 模式"| PetKit
    UI <--> JevClient
    JevClient -->|"允许出站"| Egress
    JevClient -.->|"tainted / 密钥 / 超时 / 关"| Fallback
    Egress --> Secret
    Egress -->|"POST /systemone"| JevAPI
    Egress -->|"POST /chat/completions"| CloudLLM
    Compute --> LocalLLM
    Compute -.->|"优先级仲裁"| UDS
    Sched --> JevClient
    Sched --> Exec
    Exec -->|"待批 R1 / R2"| Arbiter
    Exec -->|"R3 禁止提交"| Manual["人工接管"]
```

> **核心隔离铁律**：① `DevPilotPetKit` 与 `DevPilotRunner` 零改动；② `control.sock`（`0o700` 目录 / `0o600` socket / `1 MiB` NDJSON + 32B nonce `SidecarHandshake` + `getpeereid` + `LOCAL_PEERPID`）与 `data.sock`（长度前缀二进制 PCM `<= 64 KiB` / L3 截图 `<= 8 MiB`）彻底分离；③ **`LocalComputeArbiter` 优先级**：`前台语音 ASR/TTS > 前台对话 LLM > 后台 Embedding > 夜间 Reflection > V3 VLM`。

---

## 4. Jev System-1 决策矩阵与隐私边界总览

- **端点与定性**：默认 `POST https://api.typesafe.ai/v1/systemone`（`$0.042 / 1M input tokens`，output free `[实测基线]`）；美区驻留 `https://api.us.typesafe.ai/v1/systemone`（`1.1×` = `$0.0462 / 1M` `[实测基线]`）；默认固定模型版本 **`jev-1.14.0`**（开发调试才用 `jev-latest`）；**闭源云端权重，无本机部署**，强制归类 `.publicCloud`。
- **统一校准阈值**：隐私收紧 **`>= 0.40`**、记忆重排上限 **`Top-8`**、记忆晋升提案 **`>= 0.75`**（待真实数据回归校准 `[待业务拍板]`）。
- **原语精度契约**：`choice`（分布与 `confidence`）、`score`（加权期望与 `confidence`）、`noul`（`[0,1]` 概率，**API 无独立 `confidence` 字段**，DTO 禁止伪造）。
- **3 处路径白名单 + 4 槽 `EgressGate` 池（`BF-001`/`BL-001`/`BF-004`/`BL-024`）**：`EgressGate` 为**单槽具体 `actor`**（`EgressLease` 构造 `fileprivate`），非协议；因此须采用 **4 个单槽 `EgressGate` 池**（绑定槽与 lease）或在 `GatewayContracts.swift` 内实现多槽并发。且 Delta 必须同时覆盖 **3 处硬编码路径校验**：① `EgressGate.acquire` (`GatewayContracts.swift:526–533`)、② `PeerBoundGatewayTransport.send` (`GatewayTransport.swift:153–163`)、③ `GatewayTLSTarget` (`GatewayTLSTransport.swift:108–139`，补齐 `Accept: application/json` 请求头，`headers.count == 3`)，精确绑定集合 **`{"https://api.typesafe.ai/v1", "https://api.us.typesafe.ai/v1"}`** + `POST /systemone`。
- **凭据、限流与熔断细节（`BF-002`/`003`/`009`/`010`/`BL-006`/`BF-R2-009`）**：① 凭据改用公开 `GatewayCredentialStoring` + 独立 `InMemoryGatewayCredentialStore`（切区重新录入/清除）；② `GatewayHTTPReader.swift:47–59` 当前丢失 `Retry-After`，须单独保留并校验该头；③ 严格区分**发送前拒绝/熔断跳过（0 字节）**与**已发送超时/429/5xx（0 重试并回退）**；④ MVP/V1 个人记忆全 `L0` 时云端重排合资格数为 **`0`**；⑤ 诚实披露 `Connection: close` 跨境冷连（`R=150 ms`）TCP+TLS1.3+首字节约 **`490 ms`** `[推导估算]`，且 System-2 启动不盲等非关键 Jev 包；⑥ `HEARTBEAT` `suppress` 显式约定为**零展示零播报**。
- **7 个并行推测决策包与单调安全不变量**：

| 决策包 | 原语组合 | 下游消费 | 硬安全 / 单调不变量 | 本地回退 |
| --- | --- | --- | --- | --- |
| 1. 意图与脑路由 | `choice` + `noul` | 闲聊/记忆/数据/搜索/Cron/L1–L3/本地 vs 云端脑 | 遇 `taintedByL0` 禁派云端脑与联网搜索 | 关键词 + 模式锁定 |
| 2. 语音轮次与情绪表达 | `choice` + `noul` | `voiceMode`（normal/whisper）、情绪、backchannel、手势 | 仅控制表达，不改任何执行权限 | `SenseVoice` 标签 + 默认规则 |
| 3. 隐私与出站分级辅助 | `noul` + `choice` | 辅助标定风险提示 | **只升不降**：绝不可将代码判定 `L0`/密钥降级放行 | `ClipboardSecretScanner` + 词表 |
| 4. 记忆相关性重排与晋升 | 并行 `score` + `noul` | 候选排序 + 夜间提案筛选 | **DB `CHECK` 硬锁** `wechat`/`wecom`/`email`/`untrusted_external` 禁自动晋升 | FTS5 BM25 + 规则评分 |
| 5. `HEARTBEAT` 打扰门控 | `noul` + `choice` | 是否开口 + 语音/静默气泡/角标/推迟 | 硬抑制未过或含 `L0` 数据时**零调用 Jev** | 纯 `SmartBreak` 抑制规则 |
| 6. Computer Use 风险与层级 | `choice` + `choice` | 选择 L1/L2/L3 与风险提示 | **`effectiveRisk = max(ruleRisk, jevRisk)`**；高置信度亦不豁免 R2 鼠标确认 / R3 禁自动提交 | 确定性 `CompanionRiskClassifier` |
| 7. 回复质量与安全复核 | 并行 `noul` | 检查 AI 腔/说教/情感绑架/注入风险 | 仅作二次提示/拦截重写，不绕过 `GatewayTextSanitizer` | 正则/模板过滤 |

- **预算与时限**（按 01 §4.1 原审计输入单价推算）。默认关闭，费用为零。全包假设下按 30 天计算日常约 `$0.18–0.23`，重度美区约 `$0.49`，不构成月费上限。MVP 不把本机记忆与后台心跳算作云请求。超时可选 300 / 450（默认）/ 600 ms，超时立即回退。

---

## 5. 可配置多形态形象引擎与 Settings `.companion` UI 总览

### 5.1 四形态形象与 3 套人设预设

| 形态 (`AvatarForm`) | 核心技术 | 默认资源 / 协议 | 内存估算 `[推导估算]` | 活跃 / 空闲 FPS | 对应默认人设预设 (`personaBinding`: 联动 / 解耦) |
| --- | --- | --- | --- | --- | --- |
| **`sciFiBreathingOrb`** | SwiftUI `Canvas` 多层径向渐变（零 `.blur()`） | **0 外部素材** | `+8–18 MB` | `24–30` / **`0 FPS`**（10s 余韵后） | `jarvis_orb`（曜光 · 极客科技光团） |
| **`pixelPet`** | `PetCompanionBridge` 内存回调（`<= 12 Hz`）+ 独立字幕浮层 | 复用 4 套原创 `.petpack` | `+20–30 MB` `[实测基线]` | `6–8` / **`0 FPS`**（15s 后） | `cyber_girlfriend`（林夕 · 赛博女友） |
| **`vrm3DCompanion`** | **`WKWebView` + `@pixiv/three-vrm` (MIT) + `three-vrm-animation` (MIT)** | **不内置模型**；安全导入 `.vrm`（`<= 80 MiB`） | `+160–340 MB` | `30` / `15` 或 **`0 FPS`** 节能 | `maid_butler_3d`（星璃 · 3D 动态女仆管家） |
| **`minimalMenuBar`** | 原生 `NSStatusItem` / `MenuBarExtra` | 仅 SF Symbol | `+0–2 MB` | 仅状态切换 | 任意预设 |

- **`WKWebView` 安全基线**：禁用私有 `allowFileAccessFromFileURLs`，强制 `WKURLSchemeHandler` (`devpilot-vrm://`) + `WKWebsiteDataStore.nonPersistent()` + 零外网 CSP（禁 `http:`/`https:`/`ws:`/`wss:`）+ 导航拦截 + `.vrm` `openat/O_NOFOLLOW`/glTF 2.0 魔数/`VRMC_vrm` 校验。**相比 `RealityKit`/`VRMKit`，`WKWebView + three-vrm` 在 macOS 14 透明窗、MToon 排序、SpringBone 与进程崩溃隔离上全面胜出且 100% MIT 许可洁净**。

### 5.2 原生 Settings `.companion` 页面（遵守 `ui-design-system.md`）

- **注册位置**：`SettingsPane.companion`（中文 `伴侣`，唯一 SF Symbol **`waveform.and.mic`**，挂载通用 `ScrollView`，不进 `paneOwnsChrome`）。
- **4 子分区胶囊 Tab Bar**（遵守 `.pickerStyle(.segmented)` `≤ 3` 项规则，禁 4 项 segmented）：
  1. **形象工坊**：4→2 列 `ViewThatFits` 形态卡片网格（**静态零定时器缩略图**守住 `~0.1%` CPU 基线）+ 自定义 `.vrm` 导入 + 大小/置顶/穿透/`autoHideAtEdge`/全屏会议隐藏/空闲 `0 FPS`（光团 `10s`/桌宠 `15s`）/字幕浮层（**默认关**）开关。
  2. **灵魂与记忆**：3 项人设预设（`.segmented`）+ 形态联动开关 + 6 份 Markdown 文档卡片（MVP/V1 下 `SOUL.md`/`IDENTITY.md` 亦锁本机）+ 记忆维护与批量遗忘列表（**仅此处允许 checkbox**，第三方来源带 `禁止自动写入` 锁定徽章）。
  3. **语音与决策**：语音/唤醒/ASR/TTS/氛围/打断/AEC 配置（未排期提供方置灰标“规划中 · 不可选”，`BL-033`）+ **Jev 快速决策**（Opt-in 开关+首次外发告知 `BL-012`、全球/美区 `1.1×` 区域选择、状态徽章、会话态 Key、超时、预算提醒、脱敏 tokens/费用/降级统计）+ 16/24/32/64GB 档位推荐卡。
  4. **数据与安全**：6 类连接器开关与隐私徽章 + `schedules.json`（含 `lastFiredInstanceID`）定时任务与静默时段 + 渐进式 TCC 健康引导（FDA 仅跳转设置）+ Carbon 急停热键录制 + `立即急停` 与锁存恢复 + V3 Lume VM 沙盒开关。
- **合规硬约束**：全部复用 `DevPilotSettingsCardBox` / `DevPilotSettingsRow` / `DevPilotSettingsDivider` / `DevPilotTypography` / `DevPilotStatusBadge` / `DevPilotButtonStyle`；**真实最小窗口 `720pt`（内容区 `~600pt` `[推导估算]`）、`760pt` 与 `1160pt` 断点零截断**；4 套主题 sRGB 对比度（正文 `≥ 4.5:1`，图标/边框 `≥ 3.0:1`）；UI 文案零内部 Swift 类型名泄漏；全部 `accessibilityIdentifier` 规范化落地（见 [05 §1.4](./05-ui-and-task-architecture.md)）。

---

## 6. 精确源码 Delta 汇总

| 目标文件 / 包 | 精确行号锚点 | 拟议增量变更（Phase 1 仅规划，不改代码） | 兼容性保护 |
| --- | --- | --- | --- |
| `WorkflowContracts.swift` | `SensitiveClass :136–139`；`ActionOrigin :142` | 保留 `String` 原始值枚举（不可带关联值，`BF-007`）；证明字段外置独立 DTO；新增 `.obsidianNote`/`.emailMessage`/`.wechatExport`/`.wecomManualSnippet`/`.companionMemoryL0`（`localOnly = false, sensitiveClass = .strict`）及 `.webSearchResult`（**当前仅本机综合，`BF-006`**）；V2 再增 `.redactedSummary` / `.personaContract` | 既有 `.clipboardFiltered` / `.fileSearch` 行为 100% 不变 |
| `GatewayContracts.swift` | `enum :399–414`；`EgressGate :470–569`（`:525` 16 KiB、`:526–533` 白名单） | ① 维持 `:404–414` 阻断不动；② 采用 **4 个单槽 `EgressGate` 池**（或多槽改造，`BF-004`）；③ 新增窄白名单 `EgressEndpointMode.jevSystemOne`（`{"https://api.typesafe.ai/v1", "https://api.us.typesafe.ai/v1"}` + `POST /systemone`）；Web Search/云端 TTS 未单列契约前 UI 禁标可用（`BF-005`） | 其他 profile 仍仅允许 `GET /models` 与 `POST /chat/completions`；LLM 流不阻塞 Jev |
| `GatewayTransport.swift` / `GatewayTLSTransport.swift` / `GatewayHTTPReader.swift` | `:153–163` / `:108–139` / `:47–59` | ① **3 处联动放行** `POST /systemone` 并补 `Accept: application/json` 头（`BF-001`）；② `GatewayHTTPReader` 单独保留并校验 429 `Retry-After`（仍丢弃正文，`BF-002`） | `wireBytes` 正负例离线回归 |
| `LocalInferenceGuard.swift` / `OpenAICompatibleGateway.swift` / `LoopbackLocalGatewayTransport.swift` | `:51–53` / `:11–16` / `:133` | **MVP/V1 端到端统一 `16 KiB`**（真实发送编码器计算序列化 `Data` 字节，`BF-023`）；轨道 B `48 KiB` 明确仅 **V2 同步改造消息/审批/loopback 传输全链路后开放**（`BF-008`） | 既有 `LocalLLMTests` / `ClipboardOrganizerTests` 零影响 |
| `SettingsWindowController.swift` | `init` / `navGroups` / `hasPane` / `windowWillClose` | 新增可选 `companionSettingsBuilder: (() -> AnyView)? = nil` 与 `SettingsPane.companion`（`waveform.and.mic`）；`windowWillClose` 同步清理预览与确认 | 传 `nil` 时侧栏与布局零变化，全部既有 harness 零改动通过 |
| `GlobalHotKeyRegistry.swift` / `ServiceMenuView.swift` / `QuickCommandPanel.swift` / `MacDevPilotApp.swift` | 组合根接线 | 新增 `.companionKillSwitch` owner（共用 `HotKeyRecordingLeaseCoordinator`）；可选 `companionQuickBar`；仅开启时接入 `/ask `、`/cron `，`/do `、`/web ` 随后续阶段开放 | 零 `import DevPilotPetKit` 扩散 |
| `DevPilotPetKit/*` / `DevPilotRunner/*` / 既有 harness 目标文件 | — | **零修改**（含 TCC/WebKit/Audio 宿主文件一律命名为 `Companion*.swift`，**禁 `Pet*.swift`**） | `verify-pet-companion.py` 0-TCC 静态扫描 100% 干净 |

---

## 7. 可执行工程任务拆解（MVP → V1 → V2 → V3）

> 工期总览 `[推导估算]`：MVP **2–3 周** → V1 **4–6 周** → V2 **4–6 周** → V3 **5–8 周**（1 名熟悉 Swift 6 + Python/AI 工具链工程师；不含 Developer ID 申请与人工真机验收排期）。

### Phase MVP：0-TCC 纯文本、记忆、光团/桌宠、Jev 接入与基础 Cron（2–3 周）

| ID | 任务与目标路径 | 依赖 | 并行泳道 | 验证命令 / 验收门禁 |
| --- | --- | --- | --- | --- |
| `MVP-01` | 纯领域模型、Cron 解析、`CompanionRiskClassifier`、`EgressEnvelope`、`taintedByL0`、急停代次与取消语义（`DevPilotCore/Companion*.swift`） | 无 | A（Core） | `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter Companion` |
| `MVP-02` | 增量 Delta：`WorkflowContracts.swift:142` 新枚举 + **4 槽 `EgressGate` 池** + **3 处路径白名单联动**（`GatewayContracts`/`GatewayTransport`/`GatewayTLSTransport` + `Accept` 头 + `Retry-After`） | `MVP-01` | A（Core） | `NEG-EGR-01..05`（两区 `wireBytes` 正例、非 `.userLiteral`/`taintedByL0` **0 字节**、**4 并发 Jev + 第 5 个溢出断言**、Cloud LLM 长流并发不 `.busy`） |
| `MVP-03` | `CompanionDecisionEngine`（默认 `jev-1.14.0` + 公开 `GatewayCredentialStoring`/`InMemoryGatewayCredentialStore`）+ `LocalRuleAndLLMDecisionFallback` + 7 决策包 DTO | `MVP-02` | A（Core） | 离线断言：R2/R3 不可降级、`noul` 无伪造 `confidence`、区分发送前 0 字节 vs 已发送 0 重试、System-2 不盲等非关键 Jev |
| `MVP-04` | **Swift 宿主 `actor CompanionMemoryStore`（SQLite 唯一连接所有者，脱离 Sidecar 可测）** + DDL v1 + **FTS5 表级 `secure-delete`** + 动态遗忘事务 + 真实编码器字节测算（`16 KiB` 端到端） | `MVP-01` | B（Memory） | `MEM-T01..T10`（先只读检版本再切 WAL、`*_data` 块字节扫描无残余并注不承诺 SSD 擦除、v1/v2/v3 遗忘清孤立实体与 `turn_events`、`< 5ms` FTS5） |
| `MVP-05` | 3 套人设预设模板**确定性投影装配**（适配 `Slot 1 = 1,536 B`，`BF-022`）+ `SOUL.md`–`HEARTBEAT.md` 原子写与 `backups/` | `MVP-04` | B（Memory） | 3 套原始模板均通过默认轨道装配测试；损坏/未来 `schemaVersion` 保留原字节 Fail-Closed；零外部目录触碰 |
| `MVP-06` | `CompanionOrbView`（`sciFiBreathingOrb`）+ 内存态 `PetCompanionBridge` + `CompanionSubtitleOverlay`（默认关）+ `minimalMenuBar` | `MVP-01` | C（UI/Avatar） | `verify-pet-companion.py` 0-TCC 扫描 PASS；空闲 10–15s 后 `0 FPS`；禁高频写 `radar.v1.json` |
| `MVP-07` | Settings `.companion`（4 胶囊 Tab、静态零定时器预览、全 `accessibilityIdentifier`、未排期提供方不可选）+ `schedules.json`（含 `lastFiredInstanceID`）+ `/ask ` `/cron `、急停锁存与 Carbon 注册（默认关闭时不注册） | `MVP-03..06` | C（UI/Avatar） | 新建 `verify-companion-ui.py`：**`720pt`（内容区 `~600pt`）/`760pt`/`1160pt` 无截断**、4 主题 sRGB 对比度达标、零内部类名泄漏、隐藏窗口 `0 FPS` |
| `MVP-08` | 既有全套回归与默认关闭 0-TCC 检查 | `MVP-07` | D（QA） | `verify-pet-companion.py`、`verify-ports-ui.py`、`verify-settings-window.py`、`verify-smart-break.py`、`verify-clipboard-sampler.py`、`verify-alfred-assistant.py`、`verify-window-layout.py`、`verify-local-llm.py` 全绿；默认关闭 0 进程/0 定时器 |

### Phase V1：全双工语音 Sidecar、双通道 UDS、3D VRM 与 L1 自动化（4–6 周）

| ID | 任务与目标路径 | 依赖 | 并行泳道 | 验证命令 / 验收门禁 |
| --- | --- | --- | --- | --- |
| `V1-01` | `CompanionSidecarSupervisor` + 双通道 UDS（`control.sock` `1 MiB` NDJSON + `data.sock` 二进制帧）+ `SidecarHandshake` + `LocalComputeArbiter` | `MVP-08` | A（Infra） | UDS 负向安全测试全绿（symlink/UID/PID 伪造/nonce 重放/超限帧/退出立即 unlink） |
| `V1-02` | `CompanionAudioHost`（麦克风 + `CoreAudio VPIO` 含 `-10875` 降级）+ 0-TCC 语音 Sidecar（`Silero`+`Smart-Turn v3`+`SenseVoice`+`mlx-audio` `Qwen3-TTS`/`Kokoro`） | `V1-01` | B（Voice） | 先验急停停采停播，再启用音频。首项 Opt-in TCC 仅麦克风；端到端 Barge-in 打断 `< 300ms` `[推导估算]` 真机实测；`taintedByL0` 硬禁云端 TTS |
| `V1-03` | `CompanionVRMHostView`（`WKWebView` + `three-vrm` MIT + `devpilot-vrm://` + 零外网 CSP）+ `.vrm` `O_NOFOLLOW`/glTF 预检导入 | `MVP-06`（语音联验还需 `V1-02`） | C（Avatar） | 禁用 `allowFileAccessFromFileURLs`；断网与恶意 URL 拦截测试；`<= 80 MiB` 超限/symlink 拒绝；**`webViewWebContentProcessDidTerminate` 60s 内连续 2 次崩溃降级 `sciFiBreathingOrb` 且不中断语音** |
| `V1-04` | L1 执行器（`WorkflowRuntime` + `Playwright MCP`/`chrome-devtools-mcp`）+ `ConfirmationArbiterStore` R2 确认、R3 人工接管 + 扩展急停清理（`.companionKillSwitch`） | `V1-01` | A（Auto） | R2 回车不可批准且语音禁盲批；**两段急停时钟**（首段同步锁存/撤调度/停采停播 `< 300ms` `[推导估算]`，后台异步子进程回收单独计时，`BF-026`） |

### Phase V2：个人数据连接器、向量记忆与 L2 语义原生自动化（4–6 周）

| ID | 任务与目标路径 | 依赖 | 并行泳道 | 验证命令 / 验收门禁 |
| --- | --- | --- | --- | --- |
| `V2-01` | `DataConnector` 实现（**同步取消/资源释放 + 退出前异步收敛，`BF-027`**）：Obsidian 只读、独立只读 Email、WeChat Tier A、WeCom 手动 L0、`/web `（仅本机综合） | `V1-04` | A（Data） | `NEG-CON-01..05` + `NEG-MCP-01`；`L0`/`taintedByL0` 云端 0 字节；第三方源零自动晋升；满足 `smart-break.md:159` 同步退出 |
| `V2-02` | SQLite Migration v2/v3（`sqlite-vec >= v0.1.6` `PARTITION KEY` + 双时间 `entities`/`relations` + 夜间 Reflection）+ **全链路改造轨道 B `48 KiB`（`OpenAICompatibleGateway`/`GatewayContracts:525`/`LoopbackLocalGatewayTransport:133`，`BF-008`）** | `MVP-04`, `V2-01` | B（Memory） | 热混合检索 `<= 50ms`（RRF 归一化后加权）；`20 KiB` 单/多条轨道 B 回归；Reflection 完成即 `releaseLease` |
| `V2-03` | L2 语义原生执行器（白名单 `App Intents`/参数化 AppleScript/复用 `WindowLayoutAXExecutor` 隔离机制的 `AXUIElement`） | `V1-04` | C（Auto） | `1.2s`/`0.35s` deadline 超时退出、EUI lease 归还；Apple Events 单项拒签优雅降级 |
| `V2-04` | （取得 Developer ID 签名后）Keychain `EXP-01` 验证、可选 `SMAppService` 唤醒器、以及经安全评审试点 `.redactedSummary` (L1) | 签名就绪 | D（Release） | 在 `apps/mac-devpilot` 下 `scripts/build-app.sh --configuration Release --signing-profile developer-id` + `python3 scripts/smoke.py --bundle-only build/MacDevPilot.app` + 72h Cron 与抑制稳定性验证 |

### Phase V3：L3 视觉兜底与 `lume` macOS VM 沙盒（5–8 周）

| ID | 任务与目标路径 | 依赖 | 并行泳道 | 验证命令 / 验收门禁 |
| --- | --- | --- | --- | --- |
| `V3-01` | `trycua/cua`（仅 MIT 核心/`lume`，单机 ≤2 台 macOS guest VM）沙盒适配器 | `V2-03` | A（Sandbox） | 高危探索默认跑在 VM，宿主机 0 文件/TCC 污染；超 2 台 VM 优雅报限额 |
| `V3-02` | 宿主机受控 L3：`ScreenCaptureKit` 单帧（提示 macOS 15+ 每月复核弹窗）+ `UI-TARS-1.5-7B` 或按具体代码和权重逐项过 D7 的 `OmniParser V2`（未核准的权重禁用） + `CGEvent` + 多屏坐标换算 | `V3-01` | B（Vision） | 多屏/Retina 坐标精度校验；遇付款/登录/验证码 100% 进 R3 人工接管；GPLv3 依赖审计零 NC/AGPL/FSL 混入 |

---

## 8. 文档导航

- **详细设计规格（Phase 1）**：
  - [01. TypeSafe AI Jev System-1 决策引擎与本地零泄漏回退架构](./01-jev-decision-engine.md)（`@jev-architect`）
  - [02. 可配置多形态赛博助手形象引擎与语音管线详细规格书](./02-configurable-avatar-and-voice-spec.md)（`@voice-companion`）
  - [03. 记忆存储、Prompt Packer、多形态人设预设与 Jev 决策对接规格书](./03-memory-persona-spec.md)（`@memory-soul`）
  - [04. 个人数据连接器、统一出站信封与 `EgressGate` 增量工程规格](./04-connectors-egress-spec.md)（`@data-connectors`）
  - [05. 原生 UI 架构、模块零耦合落位、定时任务与 Computer Use 安全状态机规格书](./05-ui-and-task-architecture.md)（`@agent-automation`）
  - [06. Pattern 05 只读批评与审查报告](./06-critic-review.md)（`@verifier`，`APPROVED`）
  - [Stage 3 · Pattern 11 跨厂商对抗审计裁判台账（GLM-5.4 vs GPT-6.3-Astra）](./audit-glm-gpt/adversarial-audit-ledger.md)（`REVISE → v1.1` 定向修补收敛）
- **调研基线（已红队闭环）**：
  - [../../research/jarvis-cyber-companion/README.md](../../research/jarvis-cyber-companion/README.md)

## 9. JEV 规划裁决（2027-01-01）

沿用项目的判断、证据、价值与代价记录法。优先用户控制、可恢复性与零隐式外发，再考虑便利和延迟。以下裁决承接[独立裁判台账 §6](./audit-glm-gpt/adversarial-audit-ledger.md)，保留历史票型。产品的 Jev 服务另按 §4 显式开启。

| 编号 | 判断 | 证据 | 用户价值与代价 | 验收 |
| --- | --- | --- | --- | --- |
| `BL-002` | MVP/V1 仅 FTS5，V2 由本机 Sidecar 算向量，Swift 独占 SQLite | 03 §2 迁移表、`LoopbackLocalGatewayTransport.swift:122–140` | 无新增监听端口，暂缺语义召回 | 无扩展仍可搜索，模型或维度不匹配不入缓存 |
| `BL-007` | 重启、闲置、切换人设均保留污点，仅显式新建或确认清空可换代 | 04 §3.3、D2 | 杜绝旧上下文复用，恢复异常需手动新建 | 污染后重启、旧请求晚到、损坏快照均拒发 |
| `BL-008` | 像素桌宠复用现有相位，发声映射 `.working`。四档 RMS 另列 V2 可选研究 | `PetSignal.swift:4–14`、02 §2.2 | 保持旧包兼容，暂不提供像素口型 | PetKit 零变更，15 秒后停帧，无音频和正文入桥 |
| `BL-027` | MVP/V1 无邮箱同步。V2 优先 JMAP/IMAP 只读，Gmail 暂不开放 | 04 §2 Email、D2 | 邮件只留本机，减少首批服务商 | 宿主拒绝未核准服务，邮件禁止自动晋升 |
| `BL-036` | 全局用 Carbon，双 Esc 仅限伴侣窗口。无人值守仅预批 R0，R1 排队、R2 逐次确认、R3 只移交。Top-8 按合格候选计，非预设心跳阈值 0.72 | 05 §3、01 §2.2 与 §4.1、`GlobalHotKeyRegistry.swift:301–312` | 不监听其他应用键盘，后台变更需要用户在场 | 0/1/8/9 条候选，0.71/0.72 分界，五渠道，拒绝、超时、急停和重启均不自动执行 |

### 交付顺序

MVP-01 定义契约，MVP-02 → 03、04 → 05、06 三路并行，MVP-07 汇合，MVP-08 统一回归。伴侣默认关闭。启用后通过 `/ask` 本机回答，`/cron` 管理用户明确设置的周期提醒。主动关怀开关仅控制这些提醒的投递。非预设心跳、每日关怀上限及 0.72 门槛保留给后续版本。用户须新建干净会话、选择区域、同意使用 Jev 并提供本次运行的内存凭据，才可并行分类本次明确提交的问题。引入本机文档、记忆或历史前撤销未发送的云请求。分类不触发执行器，费用统计仅保留月度汇总。未接入的执行器、连接器、语音和 3D 入口保持不可用。MVP-07 先完成急停与过期任务失效，V1-04 扩充执行器回收，避免让 MVP 反向依赖 V1。V1–V3 保留为后续规划。
