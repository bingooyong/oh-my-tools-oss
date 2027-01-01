# Mac DevPilot × 赛博伴侣（Jarvis Cyber Companion）联合调研总报告

> **定位**：Pattern 09 多智能体蜂群联合调研与红队审计收敛总报告（Round 1 独立调研 → Round 2 红队核查与接口对齐 → Round 3 总纲汇总）。  
> **基准仓库**：`oh-my-tools-oss / apps/mac-devpilot`（Swift 6、macOS 14+、仓库根目录 `LICENSE` 为 **GNU GPL v3**）。  
> **源码精确核对基准**：
> - `GatewayContracts.swift:399–412`（`GatewayConnectionPolicy.validate`：`profile.trustClass != .onDevice && origins != [.userLiteral]` 直接抛 `strictDataRequiresOnDevice`；`.strict` 来源走 `.onDevice` 亦须满足 `evidence.verifiedLocalModelID == profile.modelID`、`evidence.forwardingDisabled == true`、`!profile.modelID.lowercased().contains(":cloud")`）
> - `LocalInferenceGuard.swift:51–52`（`maxPromptBytes = 16 KiB`、`maxScanBytes = 64 KiB`）
>  
> **证据标注**：`[实测基线]`（来自仓库源码/Spec、官方模型卡/定价页或已核实开源文档）、`[推导估算]`（基于硬件、参数量与链路拆分推算）、`[待业务拍板]`（产品取舍、预算或合规签字项）。  
> **分报告导航**：详见文末 [§9 分报告导航](#9-分报告导航)。

---

## 1. 核心结论

要打造真正**有温度、能自然呼吸打断、记得住小事、又守得住隐私与执行红线**的“赛博女朋友 + Jarvis 个人助理”，彻底超越“按住说话 → 语音转写文字”的工具模式，本团队联合收敛出 6 条核心架构结论：

1. **语音主架构：流式级联 + 混合云端升级（非单一端到端 S2S）**。2026 年 Apple Silicon 上，英文向 `Moshi`/`PersonaPlex` 缺中文，`Step-Audio 2`/`Kimi-Audio` 仍为 CUDA 主导。默认首选 **`CoreAudio VPIO`（或 `WebRTC AEC3`）→ `Silero VAD` + `Smart-Turn v3` → `SenseVoice-Small (INT8)` → 本机 `LocalLLMRuntime` / 云端 `DeepSeek Flash` / `Claude Sonnet` → `Qwen3-TTS` / `CosyVoice 3`（MLX）**，既低延迟带情绪感知标签，又天然支持敏感数据拦截与 HITL 确认。
2. **人格与记忆：Markdown-First 真值源 + 单文件嵌入式 `SQLite`**。以 `SOUL.md`、`IDENTITY.md`、`USER.md`、`AGENTS.md`、`MEMORY.md`、`HEARTBEAT.md` 托管灵魂与规则，搭配 **`SQLite + FTS5（Apple NLTokenizer 预分词）+ sqlite-vec + 轻量双时间 Entity-Relation 表`**；拒绝引入 Docker/Neo4j 等重型外部守护进程。
3. **个人数据与合规：严守 0-TCC 优先与企业/平台红线**。Obsidian 原生只读直读、Email 独立只读 OAuth/JMAP/IMAP、**WeChat macOS 4.x 仅内置 Tier A（主动导出/备份导入）且严禁 Tier C（Hook/重签名/关 SIP）**、**WeCom 严禁逆向本地 DB**（仅人工复制 L0 或企业授权官方应用/Webhook）。
4. **隐私出站总闸门：统一 `EgressEnvelope` + 会话级 `taintedByL0`**。受 `GatewayContracts.swift:405–412` 现行硬约束限制，**MVP/V1 默认将所有个人记忆/连接器数据严锁 `L0 Local-Only`**；任何 `L0` 或 `taintedByL0 == true` 会话**硬禁流向云端 LLM、联网搜索、`Realtime API` 及云端 TTS（如 Fish Audio）**。
5. **macOS 执行分层与安全边界**：遵循 **L1 确定性结构化 → L2 语义原生（复用 `WindowLayoutAXExecutor` 隔离与超时）→ L3 视觉兜底（`ScreenCaptureKit` + VLM + `CGEvent`，优先 `lume` macOS VM）**。所有 TCC 权限（麦克风/辅助功能/录屏/Automation）**仅由签名宿主 `MacDevPilot.app` 持有**，Sidecar 永远保持 **0-TCC**；R2/R3 高危动作强制走 `ConfirmationArbiterStore` 单次鼠标点击（禁止回车与语音盲批）+ Carbon 全局急停热键。
6. **最小侵入融合 Mac DevPilot**：默认全部新能力 `enabled == false`（保持安装即 0-TCC 基线）；高频伴侣与口型状态仅走内存态 `PetCompanionBridge`（**严禁高频写 `radar.v1.json`**），动态字幕走 App 层独立 `CompanionSubtitleOverlay`，全面保护 `DevPilotPetKit` 0-TCC / 零耦合 / 静态气泡模板不变量。

---

## 2. 六大领域开源项目对比总表

> **许可证兼容基线**：本仓库根目录为 **GNU GPL v3**。MIT / Apache-2.0 / BSD-2/3-Clause / GPLv3 可兼容集成；**GPL-2.0-only** 不兼容 GPLv3；**AGPL-3.0** 存在强网络传染义务（需隔离或避开）；**FSL-1.1-MIT / CC-BY-NC / `Qwen Research License` / 终端托管禁用条款 / 专有商业 SDK** 严禁直接打入核心发布包。

| 领域 | 代表项目 / GitHub URL | License（含 GPLv3 兼容性） | macOS Apple Silicon 兼容性 | 推荐等级 |
| --- | --- | --- | --- | --- |
| **语音 · S2S / Omni** | [`OpenBMB/MiniCPM-o`](https://github.com/OpenBMB/MiniCPM-o) (`4.5`, 9B) | **Apache-2.0**（兼容） | ✅ MLX 4-bit / `llama.cpp mtmd`（~6–8 GB `[推导估算]`） | 🟡 V2 实验备选（24GB+） |
| **语音 · S2S / Omni** | [`kyutai-labs/moshi`](https://github.com/kyutai-labs/moshi) | 代码 MIT/Apache-2.0；权重 CC-BY-4.0（兼容） | ✅ `moshi_mlx` q4 ~4 GB `[实测基线]`，但**缺中文** | ⚪ 不作中文主力 |
| **语音 · S2S / Omni** | [`QwenLM/Qwen2.5-Omni`](https://github.com/QwenLM/Qwen2.5-Omni) (7B / 3B) | 7B Apache-2.0；**3B 为 `Qwen Research License`（严禁商用）** | ⚠️ MPS 慢，MLX Talker 滞后 | 🔴 禁打包 3B 权重 |
| **语音 · S2S / Omni** | [`stepfun-ai/Step-Audio2`](https://github.com/stepfun-ai/Step-Audio2) / [`MoonshotAI/Kimi-Audio`](https://github.com/MoonshotAI/Kimi-Audio) | Apache-2.0 / MIT（兼容） | ❌ **Linux CUDA 主导**，无原生 MLX | ⚪ 仅限远端 GPU |
| **语音 · VAD / Turn** | [`snakers4/silero-vad`](https://github.com/snakers4/silero-vad) + [`pipecat-ai/smart-turn`](https://github.com/pipecat-ai/smart-turn) v3 | **MIT** + **BSD-2-Clause**（兼容） | ✅ ONNX / CoreML（~8MB INT8，含中文 23 语种 `[实测基线]`） | 🟢 **默认必选** |
| **语音 · ASR** | [`k2-fsa/sherpa-onnx`](https://github.com/k2-fsa/sherpa-onnx) + [`FunAudioLLM/SenseVoice`](https://github.com/FunAudioLLM/SenseVoice) | Apache-2.0 / MIT / FunASR v1.1（允许商用，需署名） | ✅ 原生 arm64 ONNX，非自回归 + 情绪/笑声标签 | 🟢 **默认首选 ASR** |
| **语音 · ASR** | [`QwenLM/Qwen3-ASR`](https://github.com/QwenLM/Qwen3-ASR) / [`argmaxinc/WhisperKit`](https://github.com/argmaxinc/WhisperKit) | Apache-2.0 / MIT（兼容） | ✅ `qwen3-asr-mlx` / 纯 Swift CoreML | 🟢 进阶 / 纯 Swift 备选 |
| **语音 · TTS** | [`QwenLM/Qwen3-TTS`](https://github.com/QwenLM/Qwen3-TTS) (0.6B/1.7B) | **Apache-2.0**（兼容） | ✅ `mlx-audio` 原生 MLX（官方双轨流式 `97 ms` `[实测基线]`） | 🟢 **默认首选 #1** |
| **语音 · TTS** | [`FunAudioLLM/CosyVoice`](https://github.com/FunAudioLLM/CosyVoice) (`Fun-CosyVoice3-0.5B`) | **Apache-2.0**（兼容；演示音频仅测试） | ✅ MLX 4-bit（官方流式 `150 ms` `[实测基线]`，18+ 方言） | 🟢 **默认首选 #2** |
| **语音 · TTS** | [`hexgrad/kokoro`](https://github.com/hexgrad/kokoro) (`v1.1-zh`) | **Apache-2.0**（兼容） | ✅ MLX（~82M，0.3–0.6 GB `[推导估算]`） | 🟢 16GB 轻量兜底 |
| **语音 · TTS** | [`index-tts/index-tts`](https://github.com/index-tts/index-tts) (v2/2.5) / [`fishaudio/fish-speech`](https://github.com/fishaudio/fish-speech) | IndexTTS-2：`bilibili` 协议（**中小商用免费，>`1亿 MAU`/10亿元营收须另申**）；Fish：`Community v1.0`（`< $500k` 营收可用，禁托管第三方 API） | ⚠️ CUDA 为主 / MPS 波动 | 🟡 仅自装或云端 API |
| **语音 · TTS（红线）** | [`SWivid/F5-TTS`](https://github.com/SWivid/F5-TTS) 权重 | 代码 MIT；**权重 CC-BY-NC-4.0（禁商用）** | ⚠️ PyTorch MPS | 🔴 禁默认内置 |
| **语音 · 框架** | [`pipecat-ai/pipecat`](https://github.com/pipecat-ai/pipecat) + [`Blaizzy/mlx-audio`](https://github.com/Blaizzy/mlx-audio) | **BSD-2-Clause** + **MIT**（兼容） | ✅ Apple Silicon 一等公民 | 🟢 **Sidecar 推荐内核** |
| **语音 · 框架（红线）** | [`TEN-framework/ten-framework`](https://github.com/TEN-framework/ten-framework) / `Open-LLM-VTuber-Web` / `Porcupine` / `Live2D Core` | TEN **禁终端用户设备托管**；Web 端非商用 1.0；Porcupine/Live2D 专有协议 | — | 🔴 **直接出局 / 禁默认集成** |
| **化身 · 3D** | [`moeru-ai/airi`](https://github.com/moeru-ai/airi)（`three-vrm` 生态） | **MIT**（兼容） | ✅ WebGPU / WebGL（独立宿主渲染） | 🟡 V2 可选皮肤 |
| **记忆与人格** | [`openclaw/openclaw`](https://github.com/openclaw/openclaw) / [`NousResearch/hermes-agent`](https://github.com/NousResearch/hermes-agent) / [`zeroclaw-labs/zeroclaw`](https://github.com/zeroclaw-labs/zeroclaw) | **MIT** / **MIT** / **MIT OR Apache-2.0**（兼容） | ✅ 原生 ARM64（借鉴其 Markdown 规范、预算与 SQLite 混合检索） | 🟢 **核心架构蓝本** |
| **记忆与人格** | [`asg017/sqlite-vec`](https://github.com/asg017/sqlite-vec) | **MIT / Apache-2.0**（兼容） | ✅ C 扩展支持 Apple Silicon NEON SIMD | 🟢 **主向量检索引擎** |
| **记忆 · Embedding** | `Qwen3-Embedding-0.6B` / `EmbeddingGemma` (v1 ~308M, v2 740M 多模态纯文本 ~270–300M) | **Apache-2.0**（两者均允许商用） | ✅ `llama.cpp` GGUF / MLX（Qwen3 Q4_K_M 运行时 RAM ~0.77 GB `[实测基线]`） | 🟢 **默认双语 Embedding** |
| **记忆 · 慎用/淘汰** | [`getzep/graphiti`](https://github.com/getzep/graphiti) / [`khoj-ai/khoj`](https://github.com/khoj-ai/khoj) / `mem0` OpenMemory MCP | Graphiti Apache-2.0；**Khoj AGPL-3.0（强传染）**；OpenMemory MCP 已于 2026 年初下线（改看 [`CaviraOSS/LongMemory`](https://github.com/CaviraOSS/LongMemory)） | ⚠️ Graphiti 需 Docker + Neo4j（Zep CE 2025-04 停更） | ⚪ 淘汰/仅借鉴思想 |
| **数据 · Obsidian** | [`coddingtonbear/obsidian-local-rest-api`](https://github.com/coddingtonbear/obsidian-local-rest-api) / [`bitbonsai/mcpvault`](https://github.com/bitbonsai/mcpvault) | **MIT**（兼容） | ✅ ARM64（推荐优先直读原生 Vault，CLI v1.12+ / REST 可选） | 🟢 按需参考 |
| **数据 · Email** | [`jgalea/mailbox-mcp`](https://github.com/jgalea/mailbox-mcp) / [`boutquin/mcp-server-email`](https://github.com/boutquin/mcp-server-email) | **MIT**（兼容） | ✅ ARM64（优先独立只读 JMAP/OAuth/IMAP；借鉴 Prompt Injection 剥离） | 🟢 参考/裁剪只读 |
| **数据 · WeChat** | [`hicccc77/WeFlow`](https://github.com/hicccc77/WeFlow) / [`BlueMatthew/WechatExporter`](https://github.com/BlueMatthew/WechatExporter) / `sjzar/chatlog` / `PyWxDump` | WeFlow **CC BY-NC-SA 4.0**；WechatExporter **GPL-2.0**（仅 `or-later` 兼容 GPLv3，`only` 不兼容）；`chatlog` **2025-10 删库**；`PyWxDump` 含律师函且仅 Windows | WeFlow ARM64 4.x（需 SIP）；WechatExporter 读 iOS 未加密备份（多需 Rosetta 2） | 🔴 **仅自建 Tier A 导入器，禁内嵌源码** |
| **搜索** | [`brave/brave-search-mcp-server`](https://github.com/brave/brave-search-mcp-server) / [`exa-labs/exa-mcp-server`](https://github.com/exa-labs/exa-mcp-server) / [`tavily-ai/tavily-mcp`](https://github.com/tavily-ai/tavily-mcp) / [`searxng/searxng`](https://github.com/searxng/searxng) | 3 个 MCP 均为 **MIT**；**SearXNG 本体 AGPL-3.0**（独立容器隔离） | ✅ Node ARM64 / Colima 本地容器 | 🟢 Brave/Exa 默认，SearXNG 可选 |
| **Computer Use** | [`trycua/cua`](https://github.com/trycua/cua) (`libs/lume`) | 核心 **MIT**（Cua Spaces 为 **FSL-1.1-MIT**，禁打包） | ✅ 原生 `Virtualization.framework`（**单机硬限 ≤2 台 macOS guest VM** `[实测基线]`） | 🟢 **V3 沙盒首选** |
| **Computer Use** | [`openclaw/Peekaboo`](https://github.com/openclaw/Peekaboo) / [`browser-use/ui-harness`](https://github.com/browser-use/ui-harness) | **MIT**（兼容；旧 `macOS-use` 已于 2026-09-25 归档） | ✅ ARM64（Peekaboo 需 **macOS 15+ / Swift 6.2+** `[实测基线]`） | 🟢 L2/L3 工程范式参考 |
| **Computer Use** | [`bytedance/UI-TARS`](https://github.com/bytedance/UI-TARS) / [`microsoft/OmniParser`](https://github.com/microsoft/OmniParser) | UI-TARS **Apache-2.0**；OmniParser **须避开 YOLOv8 AGPL-3.0**，仅用 V2 MIT `icon_detect_v3` | UI-TARS-1.5-7B 支持 MLX/GGUF（desktop 需单屏 `[实测基线]`）；OmniParser 需 MPS 补丁绕过 `flash_attn` | 🟡 V3 L3 Grounding 选型 |
| **Computer Use · Web** | [`microsoft/playwright-mcp`](https://github.com/microsoft/playwright-mcp) / [`ChromeDevTools/chrome-devtools-mcp`](https://github.com/ChromeDevTools/chrome-devtools-mcp) | **Apache-2.0** / **BSD-3-Clause**（兼容） | ✅ Node v20+ ARM64，0 宿主机全局 TCC | 🟢 **V1 L1 Web 首选** |

---

## 3. Mac DevPilot 融合工程架构

### 3.1 总体进程边界与双通道 IPC 架构

核心安全原则：**签名后的 `MacDevPilot.app` 宿主是唯一 TCC 持有者（麦克风 / VPIO / Accessibility / ScreenCaptureKit / CGEvent / Automation），Companion Sidecar 永远保持 0-TCC**。绝不把通用 `python3` / `node` 加入系统 TCC 白名单，也不扩张 `DevPilotRunner` 现有窄授权面。

```mermaid
flowchart LR
    subgraph Host["MacDevPilot.app (签名 Swift 6 宿主 — 唯一 TCC 持有者)"]
        UI["Settings (.companion) / QuickCommand (/ask /do /cron /web) / MenuBar"]
        PetBridge["内存态 PetCompanionBridge (严禁高频写 radar.v1.json)"]
        SubOverlay["独立 CompanionSubtitleOverlay (保护 PetBubbleCatalog)"]
        Gate["EgressGate (EgressEnvelope + taintedByL0) + LocalInferenceGuard + ClipboardSecretScanner"]
        Arbiter["ConfirmationArbiterStore (R2/R3 人工门, 禁回车)"]
        Compute["LocalComputeArbiter (统一内存与租约仲裁)"]
        AudioHost["Audio I/O 宿主 (麦克风 + CoreAudio VPIO/AEC3)"]
        Sched["应用内 Swift 调度器 (schedules.json + SmartBreak 抑制)"]
        TCCExec["L2 AX/AppleScript Executor & L3 SCK/CGEvent Executor"]
        UDSCtrl["控制面 control.sock (0o700 dir / 0o600 / 1 MiB NDJSON + SidecarHandshake)"]
        UDSData["数据面 data.sock (0o600 / 长度前缀二进制 PCM & 单帧截图)"]
    end

    subgraph Sidecar["0-TCC Companion Sidecar (独立低权限子进程)"]
        Voice["Silero + Smart-Turn v3 + SenseVoice + mlx-audio TTS"]
        Mem["记忆引擎 (SQLite + FTS5 NLTokenizer + sqlite-vec)"]
        MCP["L1 MCP 客户端 (Playwright / CDP / Connectors)"]
        VLM["V3 可选 VLM Grounding (UI-TARS / OmniParser MIT)"]
    end

    subgraph Ext["既有隔离组件"]
        PetKit["DevPilotPetKit (0-TCC / 零外部依赖)"]
        LLM["LocalLLMRuntime (127.0.0.1 loopback)"]
        Runner["DevPilotRunner (既有窄授权边界不变)"]
    end

    UI <--> Gate
    UI <--> Arbiter
    Sched --> Gate
    Sched --> Compute
    AudioHost <--> UDSData
    TCCExec <--> UDSCtrl
    TCCExec -.->|"L3 缩放截图 <= 8 MiB"| UDSData
    Compute -.->|"优先级加载/卸载"| UDSCtrl
    Compute --> LLM
    Gate <--> UDSCtrl
    PetBridge --> PetKit
    Voice -.->|"只读口型/情绪振幅"| PetBridge
    Voice -.->|"动态字幕 (已净化)"| SubOverlay
    UDSCtrl <-->|"getpeereid + LOCAL_PEERPID + 32B nonce"| Sidecar
    UDSData <-->|"PCM <= 64 KiB"| Sidecar
```

- **`LocalComputeArbiter` 优先级**：`前台语音 ASR/TTS > 前台对话 LLM > 后台 Embedding > 夜间 Reflection > V3 VLM Grounding`（防止与 `LocalLLMRuntime` 单租约及 `.warning` 内存压力互踢）。
- **`SidecarHandshake`**：经一次性匿名管道向子进程传递 32B `SystemRandomNumberGenerator` nonce（禁走 argv/日志/磁盘），校验 `getpeereid`、`LOCAL_PEERPID == spawnedPID`、`proc_pidinfo` 代际与 nonce 一致后方放行；`applicationWillTerminate` 时同步 `stop()`、立即 `unlink` socket 并 `SIGTERM → 3s → SIGKILL` 回收。

### 3.2 统一数据目录树

```text
~/Library/Application Support/MacDevPilot/
├── userData/                 # [既有] LocalLLMModelStore (models/, runtime/llama-server/, 0o700)
├── Pets/                     # [既有] 已导入 .petpack 像素包
├── AgentStatus/              # [既有] radar.v1.json (低频外部多 Agent 状态，严禁高频写伴侣口型)
└── companion/                # [新增] 伴侣根目录 (0o700, lstat 非 symlink, st_uid == getuid())
    ├── SOUL.md / IDENTITY.md / USER.md / AGENTS.md / MEMORY.md / HEARTBEAT.md   # 真值源 (0o600)
    ├── schedules.json        # 精确 Cron / 一次性提醒 / approvedManifestDigest 单一真相源 (0o600)
    ├── memory/               # 按天情景日志 YYYY-MM-DD.md (0o700/0o600)
    ├── state/                # relationship.json + companion-memory.db (WAL, 0o600)
    ├── backups/              # 滚动快照，最多 14 份 (0o700)
    └── ipc/                  # control.sock + data.sock (0o700 目录, 路径 < 104 UTF-8 bytes)
```

### 3.3 现有 14 个核心模块复用矩阵

| 现有模块 | 复用方式 | 严禁打破的不变量 |
| --- | --- | --- |
| `DevPilotCore` | 承载纯 Swift 领域逻辑（Cron/抑制/R0–R3 分级/`EgressEnvelope`/DTO） | 禁引入 AppKit/TCC/网络；Swift 6 `-warnings-as-errors` |
| `DevPilotPetKit` | 内存态 `PetCompanionBridge` 驱动现有状态与可选嘴型帧 | 0-TCC 静态扫描全绿、零 `DevPilotCore` 依赖、仅链 `MacDevPilot` |
| `LocalLLMRuntime` | 复用单租约、`llama-server` 参数、`300s` 空闲卸载与内存压力钩子 | 仅数字 loopback；`lstat` + SHA-256 校验 |
| `LoopbackLocalGatewayTransport` | 对接本机 `llama-server` / Ollama / 可选本地 SearXNG | `preferNoProxies = true`；禁 `localhost` 免 TLS |
| `LocalInferenceGuard` | 严守 `64 KiB` 扫描 / `16 KiB` Prompt（`LocalInferenceGuard.swift:51–52`）与输出净化 | 禁放宽 `.clipboardFiltered` / `.fileSearch` 限制 |
| `OpenAICompatibleGateway` | 云端深度推理路由（SSE `64 KiB` / 响应 `16 MiB`） | ad-hoc 维持 `SessionGatewayCredentials` |
| `EgressGate` | 升级支持统一 `EgressEnvelope` + 会话级 `taintedByL0` | 遵守 `GatewayContracts.swift:405–412` 硬限 |
| `ClipboardSecretScanner` | 扫 prompt、记忆写入、查询词、转写文本、MCP 输出与拟执行命令 | 维持 `EXP-03` 零漏报/零误报；报错禁回显原文/rule ID |
| `WorkflowRuntime` | L1 执行引擎（DAG、digest 审批、`256 KiB` 输出、`15s` 超时） | 禁未审阅脚本批量审批 |
| `ClipboardMCPServer` | 复用 `ManagedSocket` 安全模式构建 `control.sock` & Connector MCP | `0o700`/`0o600`、`getpeereid`、防存在性预言机 |
| `WindowLayoutAXExecutor` | 复用串行 handle UUID 表、动态 deadline 与 EUI lease 构建 L2 AX 执行器 | `AXUIElement` 禁泄漏至 `MainActor`/`DevPilotPetKit` |
| `SmartBreakController` | 复用全屏/摄像头状态/镜像显示器/空闲/睡眠公开信号 + 单调时钟调度范式 | 禁新建第二个 `AVCaptureDevice`/`NSWorkspace` 监听 |
| `QuickCommandPanel` | 统一登记 4 新前缀（`/ask `、`/do `、`/cron `、`/web `，**默认全 OFF**） | 保留既有 W0 路由、IME 守卫与焦点归还 |
| `DevPilotAppearance` | Settings `.companion`（唯一 SF Symbol：`waveform.and.mic` 或 `bubble.left.and.waveform`） | 遵守 `DevPilotSettingsCardBox`、4 主题对比度、禁泄漏类名 |

> **定时任务决策**：MVP/V1 采用**应用内 Swift 调度器**（完美兼容当前 ad-hoc 签名，避免 `SMAppService.agent` 触发 `Launch Constraint Violation` `[实测基线]`）；V2 取得 Apple Developer ID 正式签名后才评估可选 `SMAppService` 唤醒器。诚实标注：macOS 公开 API **不可观测**全局屏幕共享、系统 Focus/DND 与精确锁屏状态。

---

## 4. 人格体系（Markdown-First）与 5 层长期记忆总览

| 核心文件 | 核心职责与注入策略 | 默认隐私级 | 关键规则 |
| --- | --- | --- | --- |
| **`SOUL.md`** | 核心气质、价值观、反 AI 腔说话习惯、双模式底层性格；Slot #1 冻结注入保 Prompt Cache | `L2`（语义） | 禁止情感勒索/愧疚绑架；上云须等 `.personaContract` 白名单 |
| **`IDENTITY.md`** | 昵称、角色设定、视觉/音色元数据、双模式（`companion`/`assistant`）权重 | `L2`（语义） | 禁存 API Key/真实姓名；切模式只改语气与表情，不改权限 |
| **`USER.md`** | 画像、作息、偏好、雷区、纪念日；精选摘要常驻（参考 `<= 1,375` 字符） | `L1`（敏感行标 `[L0]`） | MVP/V1 严锁本机 `L0`；雷区含“吐槽时别立刻说教” |
| **`AGENTS.md`** | 工具权限、隐私红线、强制 HITL 确认与防污染纪律；常驻置顶 | `L2`（语义） | 最高优先级，不可被网页/邮件/聊天内容覆盖 |
| **`MEMORY.md`** | 长期精选记忆索引与人工可读事实（参考 `<= 2,200` 字符）；**仅 1v1 私密会话注入** | **`L0`（默认 fail-closed）** | **`wechat`/`wecom`/`email`/`untrusted_external` 硬禁夜间自动晋升** |
| **`HEARTBEAT.md`** | 自然语言主动关怀偏好、静默时段与检查清单；仅触发时按需加载 | `L0` | **精确 Cron 与 `approvedManifestDigest` 以 `schedules.json` 为单一真相源**，禁反向解析覆盖 |

- **5 层记忆模型**：① Working（内存环形缓冲）→ ② Episodic（`memory/YYYY-MM-DD.md` + `episodes`）→ ③ Semantic User Profile（`USER.md`/`MEMORY.md` + 双时间 `facts`/`entities`/`relations`）→ ④ Procedural（习惯与工作流模板）→ ⑤ Emotional & Relationship State（`state/relationship.json`，用可解释的 `warmth_tone` / `recent_mood_ema` / `open_loops` / `milestones` 替代游戏化好感度数值）。
- **检索与分词**：单文件 `SQLite (WAL) + FTS5 (Apple NaturalLanguage.NLTokenizer 预分词 + unicode61) + sqlite-vec`；**首句语音检索硬预算**：冷启动仅走 FTS5 **`< 5 ms`**，热模型混合检索 **`<= 50 ms`**（超时自动降级 FTS5）。
- **Prompt 字节上限对齐**：`LocalInferenceGuard.swift:51` 硬限 `16 KiB`（中文约 `3.5k–5.5k tokens` `[推导估算]`）。MVP/V1 走轨道 A（严守 `<= 16 KiB`，每连接器 `Top-3`、单条 `<= 1,000 B`、`<untrusted_data>` 包裹）；若未来需要 `16k ctx` 满载长对话，单设仅 `.onDevice` 可用的 `CompanionLocalPromptLimits`，绝不放宽 `.clipboardFiltered`/`.fileSearch`。
- **跨模块双向契约**：入库 `CompanionTurnEvent { turnID, mode, userEmotion, assistantEmotion, spokenTextTruncated, voiceMode, privacyTier, taintedByL0 }`；注入 `CompanionMoodSnapshot { mode, warmth, tone, moodEMA, openLoopHint }`（`< 150 tokens`）。

---

## 5. 个人数据接入与隐私红线分级表

遵循**木桶效应（Lowest-Common-Denominator Rule）**：只要会话混入哪怕 1 条 `L0` 记录，整条会话立即置 `taintedByL0 = true`，**阻断云端 LLM、联网搜索、云端 `Realtime API` 与云端 TTS**。

| 数据源 | 推荐接入路径 | 默认隐私级 | 覆写规则与红线 | TCC 权限 |
| --- | --- | --- | --- | --- |
| **本地文件（`FileSearch`）** | 复用 `FileSearchMonitor` + `openat/O_NOFOLLOW` | **L0 Local-Only** | 契约硬锁 `localOnly = true`，不可自动上云 | 目录选择器（无 FDA） |
| **Obsidian 知识库** | 原生只读直读 Vault + `NLTokenizer` FTS5（可选写入限定 `CompanionInbox/` 并经确认门） | **L0 Local-Only** | 跳过 `.env*`/密钥文件与 `privacy: l0`；V2 可逐笔记覆写 L1 脱敏摘要 | 目录选择器（无 FDA） |
| **邮件（Email）** | 独立只读 JMAP / Gmail / Outlook OAuth 2.0 PKCE + IMAP/TLS 993（附件默认不解析） | **L0 Local-Only** | 剥离隐藏 CSS 防 Prompt Injection；账单/银行/验证码硬锁 L0；禁静默发信 | 独立同步 **0-TCC**（Apple Mail SQLite 需 FDA，不默认） |
| **微信（WeChat 4.x）** | **Tier A** 主动导出 / 备份文件导入（SQLCipher 4：`4096/256k/PBKDF2-SHA512/80B`） | **L0 Local-Only** | **严禁 Tier C（Hook/重签名/关 SIP，高封号/更新即崩）**；第三方聊天禁夜间自动晋升 | Tier A **0-TCC**（Tier B 读容器需 FDA） |
| **企业微信（WeCom）** | 用户主动复制片段（L0）或企业管理员授权官方群机器人/自建应用 | **L0 Local-Only** | **严禁逆向 `WXWork` 本地 DB**（DLP/NDA 红线；官方会话存档 2026 调价后 400/900/1800 元/人/年 `[实测基线]` 且限管理员双端告知） | **0-TCC** |
| **联网搜索（Web）** | Brave / Exa / Tavily API（或 Colima 本地 SearXNG AGPL-3.0 容器） | **L2 Cloud-Allowed** | 仅限独立输入无敏感查询词；发送前过 `ClipboardSecretScanner` + 本地路径拦截；`taintedByL0` 会话硬熔断 | **0-TCC** |

---

## 6. Apple Silicon 统一内存、TTFA 延迟与云端 API 成本估算

> 物理前提：macOS + WindowServer + IDE/浏览器通常常驻 **6–10 GB** `[推导估算]`；默认 Metal wired memory 约总内存 **~75%**。以下成本按个人重度使用（**30 分钟/天语音 ≈ 900 分钟/月**）估算。

### 6.1 四档统一内存分配与推荐组合

| Mac 档位 | 伴侣安全上限 `[推导估算]` | 推荐组合 | 总常驻 / 峰值估算 `[推导估算]` | 开发工具共存度 |
| --- | --- | --- | --- | --- |
| **16 GB** | **4–6 GB** | **混合轻装档**：`Silero` + `Smart-Turn v3` + `SenseVoice-Small` + `Kokoro-82M-zh` + 像素桌宠 + 云端 `DeepSeek Flash`（离线 L0 懒加载 3B Q4） | 混合：**~1.0 / 1.5 GB**；全本机 3B：**~3.2 / 4.2 GB** | ✅ 极轻松 |
| **24 GB** | **10–12 GB** | **甜点全本机档**：`SenseVoice-Small` + `LocalLLM 7B/8B Q4` + `Qwen3-TTS 0.6B` / `CosyVoice 3 MLX-4bit` + 像素桌宠 | **~7.6 / 9.5 GB** | ✅ 舒适 |
| **32 GB** | **16–18 GB** | **旗舰全本机档**：`Qwen3-ASR 0.6B/1.7B` + `LocalLLM 8B–14B Q4` + `Qwen3-TTS 1.7B` + 桌宠/可选 VRM *(可选 `MiniCPM-o 4.5`)* | **~14.5 / 17.5 GB** | ✅ 良好（控 Docker） |
| **64 GB** | **42–48 GB** | **工作室无妥协档**：`Qwen3-ASR 1.7B` + `LocalLLM 32B Q4`（或实验 `Qwen3-Omni 4-bit`）+ `Qwen3-TTS 1.7B` + VRM 3D | **~27.4 / 33.0 GB** | ✅ 充裕 |

### 6.2 端到端延迟（TTFA，含 Endpointing）与月度 API 成本

| 模式 | P50 / P95 TTFA（理想直连 `[推导估算]`） | 跨境与尾延迟提示 `[推导估算]` | 打断响应 `[推导估算]` | 月度 API 成本（30 min/天 `[推导估算]`） |
| --- | --- | --- | --- | --- |
| **全本机级联（24GB · 8B + Qwen3-TTS）** | **`785 ms / 1,690 ms`** | 若 `Smart-Turn v3` 句中误判未完，另增 **`+500–800 ms`** | **`120–220 ms`** | **`$0 / 月`** |
| **混合级联 · 经济档（+ DeepSeek V4.1 Flash）** | **`895 ms / 1,940 ms`** | 大陆跨境海外节点另加 **`+150–400 ms` RTT**（P50 ~1,045–1,295 ms） | **`120–220 ms`** | **`~$1–$3 / 月`**（峰时 `$0.30/$1.20` `[实测基线]`） |
| **混合级联 · 高智档（+ Claude Sonnet）** | 同上量级（受网络波动） | 同上跨境 RTT | **`120–220 ms`** | **`~$9–$18 / 月`**（`$2/$10` + Cache `[实测基线]`） |
| **叠加云端情感 TTS（Fish Audio `s3-pro` / `drama-3`）** | 视网络（非 L0 专属） | **按 UTF-8 字节计费（`[whisper]`/`[laugh]` 标签、标点、换行均计费，中文同信息量约英文 2–3×）** | 同上 | 额外 **`+$6`（drama-3 `+$20`）/ 月**（`$15`/`$50` per 1M bytes `[实测基线]`） |
| **云端原生 `Gemini Live API`** | **`490 ms / 1,110–1,160 ms`** | 大陆跨境另加 **`+150–400 ms` RTT**（P50 ~640–890 ms） | `200–450 ms` | **`~$27–$45 / 月`**（`$3/$12` `[实测基线]`） |
| **云端原生 `OpenAI Realtime API`** | 同上量级 | 同上跨境 RTT | `200–450 ms` | Flagship **`~$72–$225 / 月`**；Mini **`~$22–$68 / 月`** `[实测基线]` |

> **搜索附加月费估算（3,000 次/月 `[推导估算]`）**：Colima 本地 SearXNG **`$0`**；Exa Lite **`~$2`**（免绑卡 `$10` 免费额度）；Brave Search **`~$10`**（扣 `$5` 免费额度）；Tavily **`~$16–$30`**。

---

## 7. 分阶段路线图（MVP → V1 → V2 → V3）与验收门禁

| 阶段 | 核心目标 | 关键交付 | 工期 `[推导估算]` | 核心验收门禁（Exit Gate） |
| --- | --- | --- | --- | --- |
| **MVP** | **0-TCC** 纯文本 + 记忆 + 基础 Cron 闭环 | 6 份 Markdown 模板 + SQLite/FTS5(`NLTokenizer`)/`sqlite-vec` + `schedules.json` 应用内调度器 + `SmartBreak` 抑制 + `/ask ` `/cron ` + Settings `.companion` | **2–3 周** | Swift 6 `-warnings-as-errors` 通过；`verify-pet-companion.py` 0-TCC 全绿；严守 `16 KiB` Prompt；L0/密钥 100% 拦截；未开启 0 进程/0 定时器 |
| **V1** | 全双工语音 + 安全 Sidecar + L1 自动化 | 双通道 UDS（`control.sock`/`data.sock` + `SidecarHandshake`）+ `LocalComputeArbiter` + 宿主麦克风/`VPIO` + 0-TCC 语音 Sidecar + `CompanionSubtitleOverlay` + Playwright/CDP MCP + `ConfirmationArbiterStore` R2/R3 + Carbon 急停热键 | **4–6 周** | UDS 负向安全测试全绿（symlink/UID/PID/nonce 重放/超限帧/退出 unlink）；Barge-in 与急停 `< 300 ms` `[推导估算]` 真机实测；R2 回车不可批准；**`760px` 窄宽无截断 + 4 主题 sRGB 对比度达标**（正文 `>= 4.5:1`，图标/描边 `>= 3:1`） |
| **V2** | 个人数据连接器 + L2 语义原生自动化 | Obsidian / 独立只读 Email / WeChat Tier A / `/web ` 搜索 + 夜间 Reflection（禁第三方来源自动晋升）+ L2（App Intents/参数化 AppleScript/AX 隔离执行器）+ 可选 VRM 3D / 正式签名后可选 `SMAppService` | **4–6 周** | `L0` 及 `taintedByL0` 云端 0 字节出站；L2 AX 超时/EUI lease 归还；Apple Events 单项拒签优雅降级；72h Cron 与主动抑制稳定性通过 |
| **V3** | L3 视觉兜底 + `lume` macOS VM 沙盒 | `trycua/cua`（仅 MIT/`lume`，单机 ≤2 台 VM）+ 宿主机受控 `ScreenCaptureKit`（提示 **macOS 15+ 每月一次复核弹窗**）+ `UI-TARS-1.5-7B`/MIT `OmniParser V2` + `CGEvent` | **5–8 周** | 高危探索默认入 VM（宿主机 0 污染）；多屏坐标换算校验通过；遇支付/验证码 100% 触发 R3 人工接管；GPLv3 依赖审计零 NC/AGPL/FSL 混入 |

---

## 8. Top 5 核心架构权衡与待用户拍板决策（D1–D8）

### Top 5 权衡（Tradeoffs）
1. **全本机零泄密 vs 混合云端高智/省内存**：16GB 机默认走混合级联 + `L0` 自动回退本机小模型；24GB/32GB+ 解锁甜点全本机级联。
2. **`L1 Redacted Summary` 实用性 vs `EgressGate` 简洁绝对安全**：MVP/V1 严守 `L0` 全本机（零例外）；V2 安全评审完备后再试点带 `redactionProofDigest` + 人工确认的 `.redactedSummary`。
3. **确定性 L1/L2 工具操控 vs L3 视觉通用性**：严格按 L1 → L2 → L3 降级；L3 延至 V3 且高危任务默认进 `lume` VM。
4. **Markdown-First 透明灵魂 vs 重型图数据库多跳推理**：采用 `6 份 0o600 Markdown + 单文件 SQLite (FTS5 + vec + 双时间表)`，零守护进程、易审计易彻底遗忘。
5. **“全量了解我” vs 封号 / SIP / 企业 DLP 合规底线**：WeChat 仅内置 Tier A、WeCom 严禁逆向，坚决拒绝 Tier C。

### 待用户拍板决策清单 `[待业务拍板]`

| 编号 | 决策事项 | 选项摘要 | 团队推荐默认 |
| --- | --- | --- | --- |
| **D1** | 默认硬件档位与云端预算 | A 全本机（24GB+）；B 16GB 混合轻装（DeepSeek Flash `~$1–3/月`）；C 可选云端 Realtime | **选 B（高配支持 A，C 默认关）** |
| **D2** | 是否立项 `EgressGate` `.redactedSummary` (L1) | A v1 全程个人数据 `L0`；B 立项开放带证明与确认门的 L1 通道 | **MVP/V1 选 A，V2 评审后试点 B** |
| **D3** | WeChat Tier B（BYOK 离线解密）是否保留 | A 彻底只做 Tier A；B 提供 BYOK 离线只读导入（不含取钥） | **默认选 A** |
| **D4** | 联网搜索默认后端 | A Brave（`$5` 免费额需绑卡）；B Exa（`$10` 免费额免绑卡）；C Colima 本地 SearXNG（AGPL-3.0） | **B 或 A 默认，C 开发者可选** |
| **D5** | 正式 Apple Developer ID 签名排期 | 决定持久化 Keychain（`EXP-01`）、稳定 TCC（防重签弹窗循环）与 `SMAppService` | **V1→V2 前完成正式签名** |
| **D6** | 全局急停热键、静默时段与主动关怀上限 | 急停热键（拟 `⌃⌥⌘.`）；静默时段（拟 `23:30–08:30`）；非预设关怀上限（拟 `<= 2–3` 次/天）；R2 超时（拟 `60s`） | **待按个人习惯拍板** |
| **D7** | 未来分发协议与商业化边界 | 本仓现为 **GPLv3**；若未来有闭源/App Store 计划须严控上游协议 | **立项前锁定协议策略** |
| **D8** | V2 虚拟化身路线 | A 持续深化像素桌宠；B 可选 VRM 3D（`three-vrm`，MIT）；C Live2D（专有 Cubism SDK） | **MVP/V1 选 A，V2 可选 B（暂缓 C）** |

---

## 9. 分报告导航

- [01. 实时全双工语音对话、情绪化表达、赛博女友化身与混合语音路由调研](./01-voice-and-companion.md)（`@voice-companion`）
- [02. 人格体系、长期记忆架构与关系连续性设计](./02-memory-soul-and-persona.md)（`@memory-soul`）
- [03. 个人数据接入（Obsidian/邮件/微信/企微）、搜索与隐私出站防火墙](./03-personal-data-connectors.md)（`@data-connectors`）
- [04. macOS Computer Use、定时任务与主动关怀及 Mac DevPilot 融合工程架构](./04-computer-use-cron-and-integration.md)（`@agent-automation`）
- [05. 红队审计与架构权衡报告（Rubric、`RT-001`–`RT-015` 与冲突裁决）](./05-redteam-audit-and-tradeoffs.md)（`@verifier`）
