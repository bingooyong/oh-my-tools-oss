# 实时全双工语音对话、情绪化表达、赛博女友化身与混合语音路由调研报告

> **角色**：`voice-companion`（Pattern 09 · Round 1 独立调研）
> **状态**：Round 1 完成，待 Round 2 跨报告对齐与红队审计
> **目标**：跳出“按住说话 → 语音转写文字”的工具型交互，为 Mac DevPilot 设计一套**自然呼吸、可随时打断、带情绪温度、支持本机隐私优先 + 云端深度推理混合路由**的实时语音与虚拟伴侣架构。
> **证据标签说明**：
> - `[实测基线]`：来自开源仓库官方文档、论文、模型卡或公开定价页/实测报道的基准值
> - `[推导估算]`：基于模型参数量、量化位宽、统一内存物理上限及链路阶段拆分推算的估算值
> - `[待业务拍板]`：涉及产品体验取舍、预算上限、商业授权或合规口径，需人类决策的事项

---

## 0. 执行摘要与核心结论

1. **当前阶段（2026）最适合 Mac DevPilot 的主力架构不是单一端到端 S2S 大模型，而是“Apple Silicon 超低延迟流式级联（Streaming Cascade）+ 混合云端升级路由”**。
   - 原因有三：**① 中文全双工成熟度**：`Moshi`、`PersonaPlex` 官方主力仍为英文；**② 统一内存与并发开销**：`MiniCPM-o 4.5`（9B）与 `Qwen3-Omni-30B-A3B` 对 16GB/24GB 开发机压力过大，且难以与 IDE/Docker/本地工具链共存；**③ 可控性与安全隔离**：级联架构天然契合 Mac DevPilot 的 `LocalInferenceGuard`、`ClipboardSecretScanner`、`ActionOrigin` 与 L0/L1/L2 隐私分级（纯端到端音频模型难以在“音频 token 直出”前做确定性敏感信息脱敏与工具审批）。
2. **推荐默认本机流式级联组合（中文/中英混杂最佳平衡）**：
   - **音频前端 / AEC**：`CoreAudio VoiceProcessingIO`（默认内置麦/耳机，需规避 Spatial Audio `-10875` 多声道回退陷阱）+ 可选 `WebRTC AEC3`（外放/系统音混录场景）。
   - **VAD + 语义轮次检测**：`Silero VAD`（MIT，CPU/ONNX `<1 ms` `[实测基线]`）+ `Smart-Turn v3`（BSD-2-Clause，支持中文等 23 语种，8MB INT8 ONNX / ~17MB CoreML `[实测基线]`）。
   - **唤醒词（默认关闭）**：`openWakeWord`（Apache-2.0，需自训中文词）或仅快捷键/菜单栏触发（免常驻麦克风，最符合 Mac DevPilot 隐私哲学）。
   - **流式 ASR**：`SenseVoice-Small (INT8)` via `sherpa-onnx`（非自回归、中文/粤语/英/日/韩低 RTF `[实测基线]`，Apache/FunASR 商业友好协议）；进阶档可选 `Qwen3-ASR (0.6B/1.7B)` via `qwen3-asr-mlx`（Apache-2.0）。**不推荐 `Parakeet` 作为主力**（主打英/欧语种）。
   - **陪伴脑（LLM）**：本机复用现有 `LocalLLMRuntime`（`127.0.0.1` loopback，`llama-server` Metal），或按隐私分级切换云端 DeepSeek / Claude / OpenAI Realtime / Gemini Live。
   - **情绪化 TTS**：
     - **商业友好 + 低延迟首选**：`Qwen3-TTS (0.6B / 1.7B)`（Apache-2.0，双轨流式宣称首包最低 `97 ms` `[实测基线]`，`mlx-audio` 支持）或 `CosyVoice 2/3`（Apache-2.0，宣称流式首包 `150 ms` `[实测基线]`，支持中文 18+ 方言，MLX 量化版已可用）。
     - **极致轻量兜底（16GB 机）**：`Kokoro-82M-zh`（`v1.1-zh`，Apache-2.0，~82M 参数，preset 音色无零样本克隆 `[实测基线]`）。
     - **情感/副语言天花板（注意授权边界）**：`IndexTTS-2` 主流版本采用 **`bilibili Model Use License Agreement`**（允许中小规模免费商用，仅超 `1亿 MAU` 或 `10亿元人民币年营收` 须另申书面授权，且禁高危敏感场景）；`Fish Speech / OpenAudio` 为 **`Fish Audio Community License v1.0`**（年营收 `< $500k` 可商用但禁托管为第三方商用 API，部分旧权重含研究限制）。二者仍因自定义条款/CUDA 依赖，**不作为 Mac 默认内置引擎**。
3. **化身演进路线**：先基于现有 `DevPilotPetKit` 像素桌宠做**零耦合演进**（通过只读状态/音量包络信号联动口型与情绪，严守 `DevPilotPetKit` 0-TCC 与无 `URLSession` 不变量），V2 再作为**独立可选 Companion Overlay 进程/模块**接入 VRM/3D（`three-vrm`，MIT）或 Live2D（专有 Cubism SDK 发行协议），避免污染核心包与 GPLv3 许可证边界。

---

## 1. Mac DevPilot 现有约束对齐

根据仓库规范（[index.md](../../../../.trellis/spec/mac-devpilot/native/index.md)、[local-llm-and-organizer.md](../../../../.trellis/spec/mac-devpilot/native/local-llm-and-organizer.md)、[desktop-pet.md](../../../../.trellis/spec/mac-devpilot/native/desktop-pet.md)），本方案必须严格服从以下不可妥协基线：

| 约束来源 | 核心基线 | 对语音与伴侣方案的直接约束 |
| --- | --- | --- |
| `LocalLLMRuntime` / `LocalLLMModelStore` | 存储根目录 `~/Library/Application Support/MacDevPilot/userData/`（`0o700`、`lstat` 防 symlink、SHA-256 校验）；仅允许数字回环 `127.0.0.1` / `[::1]`（禁止 `localhost` 免 TLS）；`preferNoProxies = true`；单租约（single-flight lease），默认空闲 `300s` 自动卸载 + `.warning`/`.critical` 内存压力回调立即卸载 | **语音/TTS/ASR 模型权重不得打进 `.app` 包**；Sidecar 服务仅绑定数字回环或 `0o600` Unix Domain Socket；**必须引入宿主级 `LocalComputeArbiter`** 统一仲裁 `LocalLLMRuntime` 单租约与 `mlx-audio` / `Embedding` / 夜间 Reflection 的 Metal 内存，防止各自监听内存压力互踢 |
| `LocalInferenceGuard` / `ActionOrigin` / `EgressGate` | `<= 64 KiB` 扫描 / `<= 16 KiB` Prompt 上限；`ClipboardSecretScanner` 全字段重扫；**现行 `GatewayContracts.swift:382–389` 硬性规定：`profile.trustClass != .onDevice && origins != [.userLiteral]` 直接抛 `strictDataRequiresOnDevice`**；且 `.strict` 来源即使走 `.onDevice` 也必须满足 `evidence.verifiedLocalModelID == profile.modelID`、`evidence.forwardingDisabled == true` 与 `!profile.modelID.lowercased().contains(":cloud")` | 语音转写文本、记忆快照、外部检索结果均为**非 `.userLiteral` 上下文**，当前无法直过 `EgressGate` 上云；**MVP/V1 默认严锁 `L0` 全本机**。若 V2 开放 `L1` 混合云端路由（含 LLM / Realtime API / **云端 TTS**），必须单独立项扩展 `EgressGate`（带 `redactionProofDigest` + `ConfirmationArbiterStore` nonce 的 `.redactedSummary`/`.personaContract` 白名单）并统一收敛至 `EgressEnvelope` |
| `DevPilotPetKit` | 独立 Swift Package（Swift 6，0 外部依赖，0 `DevPilotCore` 依赖）；**0-TCC 静态扫描**（禁 `CGEvent.tapCreate` / `AXUIElement` / `CGWindowListCreateImage` / `addGlobalMonitorForEvents` / `NSAppleScript` / `AXIsProcessTrusted` / `URLSession`）；仅链接 `MacDevPilot`（不进 `DevPilotRunner`）；`PetBubbleCatalog` 为编译期模板；点击仅导航不执行变异；默认 `enabled == false` | 麦克风/语音识别/WebRTC/AVAudioEngine **严禁放进 `DevPilotPetKit`**；`ClipboardController` 等独立 `swiftc` harness 文件严禁 `import DevPilotPetKit`；动态语音字幕气泡应走**独立 Opt-in `CompanionSubtitleOverlay`** |
| 许可证（仓库根目录 `LICENSE`） | 根目录为 **GNU GPL v3** | 推荐 **MIT / Apache-2.0 / BSD** 依赖；凡含 `CC-BY-NC`、`Qwen Research License`、自定义规模/托管受限条款（如 `IndexTTS-2`、`Fish Speech`）、终端托管禁用条款（`TEN-framework`）或专有 SDK（Porcupine、Live2D Cubism Core），**禁止默认打进核心安装包** |
| 默认 0-TCC & 零重复传感器 | 默认关闭零副作用（0 panels/0 tasks/0 watchers）；禁用第二套 `AVCaptureDevice` / `NSWorkspace` 监听 | 语音模块默认 `enabled == false`；**签名 `MacDevPilot.app` 宿主是唯一麦克风 TCC 持有者**，经独立二进制 PCM 通道推送给 **0-TCC Sidecar**；会议/麦克风占用状态复用现有 `SmartBreakController` 信号 |

---

## 2. 端到端本机语音/全模态模型（S2S / Omni）调研

> 调研口径：重点核实 **GitHub 真实仓库、代码 vs 权重协议分离、中文全双工能力、Apple Silicon（MLX / llama.cpp / Metal / MPS）真实可用性**，严格剔除“把 Linux CUDA-only 当作 Mac 原生”的虚假宣传。

| 模型 | GitHub 仓库 | 参数量 | 代码 / 权重协议 | 中文对话与全双工 | Apple Silicon 真实路径与内存 | 结论 |
| --- | --- | --- | --- | --- | --- | --- |
| **Moshi** (Kyutai) | [`kyutai-labs/moshi`](https://github.com/kyutai-labs/moshi) | ~7.6B `[实测基线]` | MLX/Python: **MIT**；Rust: **Apache-2.0**；权重: **CC-BY-4.0** `[实测基线]` | **真全双工**（12.5 Hz Mimi codec，理论 `160 ms` / 实测 ~`200 ms` `[实测基线]`）；**主力为英文**，原生中文弱 | **官方 MLX 支持 (`moshi_mlx`)**：BF16 ~16GB / q8 ~8GB / **q4 ~4GB** `[实测基线]` | 英文技术标杆，**不适合中文赛博女友主力** |
| **PersonaPlex** (NVIDIA) | [`NVIDIA/personaplex`](https://github.com/NVIDIA/personaplex)；社区 MLX: [`mu-hashmi/personaplex-mlx`](https://github.com/mu-hashmi/personaplex-mlx) | 7B（基于 Moshi 架构）`[实测基线]` | 代码: **MIT**；权重: **NVIDIA Open Model License**（含 CC-BY-4.0 基础）`[实测基线]` | **真全双工**（~80ms/frame 预算 `[实测基线]`，角色声纹/人格控制强）；**v1 主打英文** | 官方仅 CUDA（建议 >=24GB VRAM `[实测基线]`）；社区 `personaplex-mlx` 存在**长会话 KV cache `O(n^2)` 内存泄漏风险**（需预分配/定时清理 `[实测基线]`） | 实验级，**暂不作为 Mac 生产默认** |
| **Qwen2.5-Omni-7B** | [`QwenLM/Qwen2.5-Omni`](https://github.com/QwenLM/Qwen2.5-Omni) | 7B dense `[实测基线]` | 7B: **Apache-2.0**；注意 `Qwen/Qwen2.5-Omni-3B` 现行确为 **`Qwen Research License`（严格非商用）** `[实测基线]` | **中英双语极强**，Thinker-Talker 流式语音/视频理解与语音输出 | `transformers` 路径可在 Mac MPS 慢速跑；`mlx` / `llama.cpp` 对**端到端音频输出 Talker** 长期滞后，非开箱即用低延迟路径 `[实测基线]` | 离线多模态可用，实时 S2S 生态尚不成熟；**禁将 3B 变体用于商用发行** |
| **Qwen3-Omni** | [`QwenLM/Qwen3-Omni`](https://github.com/QwenLM/Qwen3-Omni) | `30B-A3B`（总参 ~35.3B，激活 ~3B）`[实测基线]` | **Apache-2.0** `[实测基线]` | **中英及多语种顶尖**，Thinker-Talker MoE 端到端音视频流式交互 | **内存门槛高**：4-bit 量化估算仍需 **~18–22GB** `[推导估算]`，仅 32GB/64GB Mac 可尝试；且原生 MLX 端到端音频流式工具链仍在社区演进中 | 适合 **64GB 顶配实验**或云端 API 部署，非笔记本日常方案 |
| **MiniCPM-o 2.6 / 4.5** | [`OpenBMB/MiniCPM-o`](https://github.com/OpenBMB/MiniCPM-o) | 4.5 为 **9B**（Qwen3-8B + SigLip2 + Whisper-medium + CosyVoice2 组成）`[实测基线]` | **Apache-2.0**（代码与权重）`[实测基线]` | **中文极强，支持实时全双工**音视频直播流与打断 | **Apple Silicon 友好度最高的全模态家族**：有 `llama.cpp` (`tools/mtmd`) Metal 与 `mlx-vlm` 社区 4-bit 权重（如 `MiniCPM-o-4_5-MLX-4bit`），估算 4-bit 占 **~6–8GB** `[推导估算]` | **最值得关注的单模型全模态备选**（适合 24GB+ Mac 演进路线） |
| **GLM-4-Voice** | [`zai-org/GLM-4-Voice`](https://github.com/zai-org/GLM-4-Voice)（原 `THUDM/GLM-4-Voice`） | 9B `[实测基线]` | 代码: **Apache-2.0**；权重: **GLM-4-Voice License**（商用需登记申请并遵守署名条款）`[实测基线]` | 中文对话/方言/情绪韵律表现好，偏半双工/轮次对话 | 官方基于 PyTorch，**无官方 MLX 支持**；仅社区零散转换脚本 | 权重协议有登记约束 + Mac 生态弱，不推荐 |
| **Ultravox** | [`fixie-ai/ultravox`](https://github.com/fixie-ai/ultravox) | 多规格（依赖底座 LLM） | 开源许可（代码多为 MIT/Apache，权重依底座 LLM 而异，需逐卡核实） | 偏 **Audio→Text**（原生语音理解直接进 LLM），**不原生输出语音**（仍需外接 TTS） | 可通过社区 `mlx-lm-omni` 等在 Apple Silicon 运行 `[实测基线]` | 本质是“省掉 ASR”的半级联方案，非真 S2S |
| **Step-Audio / Step-Audio 2** | [`stepfun-ai/Step-Audio`](https://github.com/stepfun-ai/Step-Audio) / [`stepfun-ai/Step-Audio2`](https://github.com/stepfun-ai/Step-Audio2) | `Step-Audio-2-mini`: **~8.3B** `[实测基线]` | 代码/2-mini 权重: **Apache-2.0**（初代部分检查点曾含非商用约束，以对应模型卡为准）`[实测基线]` | **中文与全双工极强**，原生感知笑声/叹气/情绪并支持工具调用 | **CUDA/vLLM-Omni 主导**，最低显存 **16.6–20GB VRAM**（推荐 24GB+ NVIDIA GPU）`[实测基线]`；无官方 MLX | 服务端部署佳，**Mac 本机暂不适用** |
| **LLaMA-Omni** | [`ictnlp/LLaMA-Omni`](https://github.com/ictnlp/LLaMA-Omni) | 基于 Llama-3.1-8B | 代码: **Apache-2.0**；权重: **非商用/学术研究** `[实测基线]` | 英文为主，低延迟 S2S | CUDA/PyTorch 为主，Mac 无原生加速 | 权重非商用 + 英文为主，淘汰 |
| **Freeze-Omni** | [`VITA-MLLM/Freeze-Omni`](https://github.com/VITA-MLLM/Freeze-Omni) | 依冻结底座 LLM | 代码开源；权重受自定义 Acceptable Use Policy 约束 `[实测基线]` | 块级状态预测支持双工打断 | CUDA 为主，无官方 MLX | 生态小、协议自定义，观望 |
| **Kimi-Audio** | [`MoonshotAI/Kimi-Audio`](https://github.com/MoonshotAI/Kimi-Audio) | 7B `[实测基线]` | 代码: **MIT**；权重沿用 Qwen-2.5-7B **Apache-2.0** `[实测基线]` | 中文音频理解与对话强，流式 flow-matching 解码 | **Linux CUDA/Docker 绑定**，自定义算子无原生 MPS/MLX 支持 `[实测基线]` | Mac 无法开箱即用，淘汰 |
| **Baichuan-Omni-1.5** | [`baichuan-inc/Baichuan-Omni-1.5`](https://github.com/baichuan-inc/Baichuan-Omni-1.5) | ~7B 级底座 | **Apache-2.0** `[实测基线]` | 中英全模态双向交互 | 偏服务端 NVIDIA GPU 部署，无官方 MLX 加速 | 适合远程私有 GPU 服务器，不适合本机 |
| **VITA-1.5** | [`VITA-MLLM/VITA`](https://github.com/VITA-MLLM/VITA) | 8B `[实测基线]` | **Apache-2.0** `[实测基线]` | 实时视听交互 | Linux/CUDA 集群导向，无官方 MLX | 适合远程部署，不适合本机 |

### 端到端 S2S 调研小结

- **能在 Apple Silicon 上顺滑跑起来的真全双工 S2S，目前仅 `Moshi (moshi_mlx q4, ~4GB)` 与 `MiniCPM-o 4.5 (MLX-4bit / llama.cpp mtmd, ~6–8GB [推导估算])` 具备现实可用性**。其中 `Moshi` 缺中文，`MiniCPM-o 4.5` 是唯一值得在 **24GB+/32GB+** 档位作为“V2 全模态实验后端”预留接口的开源 Apache-2.0 模型。
- `Step-Audio 2`、`Kimi-Audio`、`Qwen3-Omni`、`Baichuan-Omni-1.5`、`VITA-1.5`、`PersonaPlex` 虽能力出众，但在 2026 年对普通 Mac 用户而言要么是 **CUDA-only**，要么是 **统一内存吃紧**，必须老实归类为“云端/自建 Linux GPU 节点可选后端”。

---

## 3. Apple Silicon 超低延迟流式级联方案（Streaming Cascade）

流式级联将对话拆分为 `AEC → VAD/Turn → (Wake) → Streaming ASR → Companion LLM → Emotional TTS → Audio Out`，优点是**中文准确率高、情绪可控、易插入隐私脱敏与工具审批、可独立热替换并按内存档位缩放**。

### 3.1 VAD 与智能轮次检测（Turn-Taking）

| 组件 | GitHub 仓库 | License | 模型体积 / 延迟 | 中文支持 | Apple Silicon 兼容性 | 推荐定位 |
| --- | --- | --- | --- | --- | --- | --- |
| **Silero VAD** | [`snakers4/silero-vad`](https://github.com/snakers4/silero-vad) | **MIT** | ~2 MB，CPU/ONNX `<1 ms`/chunk `[实测基线]` | 语言无关（声学级） | **原生极佳**（ONNX Runtime / CoreML / CPU） | **必选第一级声学门控** |
| **Smart-Turn v3** (Pipecat) | [`pipecat-ai/smart-turn`](https://github.com/pipecat-ai/smart-turn) | **BSD-2-Clause** | ONNX INT8 ~**8 MB**（FP32 ~32 MB）；CoreML ~**17 MB**；桌面 CPU 约 **12 ms**、CoreML/ANE 仅数毫秒 `[实测基线]` | **原生支持中文等 23 语种**（基于 Whisper-Tiny encoder 韵律分析，不依赖 ASR 文本）`[实测基线]` | **原生极佳**（ONNX CPU / CoreML ANE） | **必选第二级语义停顿判断**，仅在 Silero 检测到停顿时触发一次 |

**为什么必须“Silero + Smart-Turn”双级联动？**
- 仅靠 Silero 静音阈值（如 500–800ms）会导致经典痛点：用户思考时停顿 0.6s（“我今天想……嗯……做个重构”）就被抢话打断；把阈值调大到 1.5s 又显得呆滞。
- 加入 **Smart-Turn v3** 后，直接在声学波形层面识别“句子语义与语调是否未完”，**显著降低抢话率并缩短正常句尾等待（Endpointing 可压到 200–350ms 探测 + ~12ms 推理 `[推导估算]`）**。
- **语义打断检测（Semantic Barge-in）**：用户说出“嗯”“啊”“好的”等短促附和时，通过 `Silero 持续时长 (>250ms)` + `ASR 首词是否为附和词表（Backchannel Lexicon）` 判断是**真打断**（立即掐断 TTS 播报）还是**倾听附和**（仅轻微 ducking 音量 3–6dB，继续说完）。

### 3.2 唤醒词（Wake Word）

| 方案 | GitHub / 来源 | License | 中文支持 | Apple Silicon 资源 | 结论 |
| --- | --- | --- | --- | --- | --- |
| **快捷键 / 菜单栏 / 桌宠点击** | Mac DevPilot 原生 Carbon Hotkey（复用现有热键租约） | 自有 GPLv3 | 天然支持 | **0 MB / 0% 持续麦占用** | **默认开启模式**（最符合 0-TCC 原则） |
| **openWakeWord** | [`dscripka/openWakeWord`](https://github.com/dscripka/openWakeWord) | **Apache-2.0** | 引擎支持训练中文词，但**官方预训练模型以英文为主**，中文需合成数据自训 `[实测基线]` | CPU/ONNX 极轻量，单帧 `<1 ms` `[推导估算]`，常驻 ~20–50 MB `[推导估算]` | **Opt-in 开源首选**（需后续自训中文昵称唤醒词） |
| **Porcupine** (Picovoice) | [`Picovoice/porcupine`](https://github.com/Picovoice/porcupine) | **专有商业 SDK**（免费档限个人/小规模；商业企业档公开报价曾达 **$6,000+/年** `[实测基线]`） | 原生内置普通话 `[实测基线]` | `<1 MB` RAM，极低 CPU `[实测基线]` | **不推荐默认集成**（专有 AccessKey 与 GPLv3/开源分发冲突） |

### 3.3 流式 ASR（中文与中英混杂）

| 方案 | GitHub 仓库 | License（代码/权重） | Apple Silicon 路径 | 中文 & 中英混杂 | 延迟/RTF 特征 | 推荐定位 |
| --- | --- | --- | --- | --- | --- | --- |
| **SenseVoice-Small (INT8)** via **`sherpa-onnx`** | [`k2-fsa/sherpa-onnx`](https://github.com/k2-fsa/sherpa-onnx) + [`FunAudioLLM/SenseVoice`](https://github.com/FunAudioLLM/SenseVoice) | `sherpa-onnx`: **Apache-2.0**；代码: **MIT**；权重: **FunASR Model License v1.1**（**允许商用**，需署名）`[实测基线]` | Native arm64 ONNX Runtime（CPU/多线程，无需 Python 依赖，有 Swift 绑定） | **中文/粤语/英/日/韩极佳**，单次前向同时输出**情绪标签与声音事件**（笑声/哭声/掌声）`[实测基线]` | 非自回归，RTF `<0.1–0.2` `[实测基线]`；配合 VAD 段落结束即出结果（~`50–150 ms` `[推导估算]`） | **🏆 默认首选 ASR**（轻量、商用友好、顺带给陪伴脑情绪感知标签！） |
| **Qwen3-ASR (0.6B / 1.7B)** | [`QwenLM/Qwen3-ASR`](https://github.com/QwenLM/Qwen3-ASR)（MLX 社区: `qwen3-asr-mlx`） | **Apache-2.0** `[实测基线]` | Native MLX（macOS 14+，可经 JSONL bridge 给 Swift） | 中文、方言、中英混杂极强 | 0.6B 低延迟；占统一内存 ~0.5–1.5GB（4/8-bit `[推导估算]`） | **高准确度进阶档**（24GB+ Mac 推荐） |
| **FunASR** | [`modelscope/FunASR`](https://github.com/modelscope/FunASR) | 工具链: **MIT**；模型权重按各自协议 `[实测基线]` | 偏 Python/PyTorch（Mac 上建议走 ONNX 导出即 `sherpa-onnx`） | 中文生态最全（含 Paraformer-streaming） | 流式好，但 Python 栈偏重 | 适合离线选型/模型导出，不直接嵌入宿主 |
| **WhisperKit** | [`argmaxinc/WhisperKit`](https://github.com/argmaxinc/WhisperKit) | **MIT**（Pro SDK 另有商业版）`[实测基线]` | **纯 Swift + CoreML / ANE**，Mac 原生体验最佳 | 中英好，但 Tiny/Base 中文错字率高于 SenseVoice，需 Small/Large | 自回归，流式延迟中等（~300–800ms `[推导估算]`） | 纯 Swift 零 Sidecar 备选 |
| **whisper.cpp** | [`ggml-org/whisper.cpp`](https://github.com/ggml-org/whisper.cpp) | **MIT** `[实测基线]` | Metal GPU / CoreML，可复用 `llama.cpp` 构建经验 | 同 Whisper 家族 | 中等（chunked window） | 离线长音频转写备选 |
| **MLX-Whisper** | [`ml-explore/mlx-examples`](https://github.com/ml-explore/mlx-examples) | **MIT** `[实测基线]` | Apple MLX GPU | 同 Whisper 家族 | 更适合批处理/整段，非极低延迟流式 `[实测基线]` | 离线会议纪要场景 |
| **Parakeet (NVIDIA)** | NVIDIA NGC / CoreML 社区移植 | 按具体检查点 | CoreML / ANE（`>30x` RT `[实测基线]`） | **主打英文与欧洲语种**（另有少量台语/繁体专项模型，不适合大陆普通话通用混杂）`[实测基线]` | 英文极快 | **不推荐作为中文主力 ASR** |

> **亮点设计**：`SenseVoice-Small` 原生附带 `<|HAPPY|>` / `<|SAD|>` / `<|ANGRY|>` / `<|LAUGHTER|>` / `<|BGM|>` 等富文本标签，可以直接把“用户现在听起来很累/笑了/很烦躁”作为上下文元信息注入陪伴脑 prompt，无需额外跑一个独立情绪分类模型！

### 3.4 情绪化 / 拟人化 TTS（核心“温度感”引擎）

| 引擎 | GitHub 仓库 | 代码 / 权重 License | 中文自然度 & 副语言（笑/叹/停顿） | 零样本克隆 | Apple Silicon (MLX / MPS) | 首包延迟（TTFA）与内存 | 结论 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Qwen3-TTS (0.6B / 1.7B)** | [`QwenLM/Qwen3-TTS`](https://github.com/QwenLM/Qwen3-TTS) | **Apache-2.0**（代码与权重）`[实测基线]` | **10 语种 + 方言**；支持自然语言指令控制语气、情绪、节奏、口音 | ✅ 3 秒参考音频 | ✅ **`mlx-audio` 原生 MLX**（3/4/6/8-bit 量化）`[实测基线]` | 官方双轨流式宣称最低 **`97 ms`**（GPU 基线 `[实测基线]`）；MLX 4/8-bit 估算 **`180–450 ms`**、内存 **0.8–2.5 GB** `[推导估算]` | **🏆 主力推荐 #1**（商用安全、MLX 原生、指令情绪控制） |
| **CosyVoice 2 / Fun-CosyVoice 3 (0.5B)** | [`FunAudioLLM/CosyVoice`](https://github.com/FunAudioLLM/CosyVoice)（镜像 `QwenAudio/CosyVoice`） | **Apache-2.0**（注意：示例参考音频仅限演示）`[实测基线]` | **中文天花板梯队**：3 代支持 9 语种 + **18+ 中文方言/口音**、拼音纠错、双向流式 | ✅ | ✅ **`mlx-audio` / 社区 MLX 4-bit**（如 `CosyVoice3-0.5B-MLX-4bit`）及 `CosyVoice-mps` `[实测基线]` | 官方流式宣称最低 **`150 ms`** `[实测基线]`；MLX 估算 **`220–500 ms`**、内存 **~0.8–1.8 GB** `[推导估算]` | **🏆 主力推荐 #2**（中文方言与拟真口语极强、商用安全） |
| **Kokoro-82M (`v1.1-zh`)** | [`hexgrad/kokoro`](https://github.com/hexgrad/kokoro) + [`hexgrad/misaki`](https://github.com/hexgrad/misaki) | **Apache-2.0** `[实测基线]` | 100 预设中文音色（`zf_*`/`zm_*`），自然度不错但**情绪起伏弱于前两者** | ❌（仅预设音色） | ✅ `mlx-audio` / `Kokoro-82M-zh-MLX`（Metal 比 CPU 快 10x `[实测基线]`） | ~82M 参数，内存 **~0.3–0.6 GB**，TTFA **`80–200 ms`** `[推导估算]` | **16GB 机轻量极速兜底 / 系统播报音** |
| **Fish Speech / OpenAudio (S1/S2)** | [`fishaudio/fish-speech`](https://github.com/fishaudio/fish-speech) | **`Fish Audio Community License v1.0`**（年营收 `< $500k` 可商用，禁托管为第三方商用 API；部分旧权重如 S2-Pro 受 `Fish Audio Research License` 约束）`[实测基线]` | **副语言极强**：支持行内标签控制笑声、哭腔、叹气、耳语、停顿，中英混杂顶级 | ✅ | `mlx-audio` 有部分社区支持，主力仍为 PyTorch/CUDA | 内存 ~2–4 GB，MPS/MLX 延迟波动 `[推导估算]` | 拟人度极高，**因社区/托管限制条款，仅建议用户自装或改调 Fish Audio 云端 API（严禁送 `L0` 文本）** |
| **IndexTTS / IndexTTS-2** | [`index-tts/index-tts`](https://github.com/index-tts/index-tts) | 主流 v2/2.5 统一采用 **`bilibili Model Use License Agreement`**（**允许中小规模免费商用**；仅上月 `MAU > 1 亿` 或上年度 `营收 > 10 亿元人民币` 须另申书面商业授权，且禁高危敏感场景；早期 v1.5 曾用 Apache-2.0）`[实测基线]` | 汉字-拼音混合建模、精细停顿与**音色-情绪解耦**极强 | ✅ | 主力 CUDA，社区桥接为主，非原生低延迟 MLX `[实测基线]` | 非流式/高开销，Mac 上估算 TTFA `>800 ms` `[推导估算]` | 适合离线精修/二次配音；虽中小商用合法，但 **Mac 实时低延迟仍不理想** |
| **F5-TTS** | [`SWivid/F5-TTS`](https://github.com/SWivid/F5-TTS) | 代码: **MIT**；官方预训练权重: **CC-BY-NC-4.0**（Emilia 数据集）`[实测基线]` | 中英零样本克隆强，但长文本情绪控制弱于 CosyVoice 3 / IndexTTS-2 | ✅ | PyTorch MPS (`PYTORCH_ENABLE_MPS_FALLBACK=1`) | 非自回归 flow-matching，MPS 估算 **`600–1500 ms`** `[推导估算]` | 权重 NC 红线 + 流式劣势，不推荐默认 |
| **GPT-SoVITS** | [`RVC-Boss/GPT-SoVITS`](https://github.com/RVC-Boss/GPT-SoVITS) | 代码: **MIT**（用户自混底模/素材需另行核实版权）`[实测基线]` | **二次元/角色少样本微调之王**（普通话/粤语/英/日/韩） | ✅（极少样本微调最佳） | PyTorch MPS 可跑，但官方主攻 CUDA | 内存 ~2–4 GB，MPS 流式一般 `[推导估算]` | **可选“用户导入私有音色”路线**（非默认内置） |
| **Chatterbox Multilingual** | [`resemble-ai/chatterbox`](https://github.com/resemble-ai/chatterbox) | **MIT**（注：仓库已转向社区归档/研究状态 `[实测基线]`） | v3 支持普通话（`zh-cmn`），带夸张度控制 | ✅ | PyTorch MPS 为主 | 偏中等延迟 `[推导估算]` | 活跃度下降，优先级低于 Qwen3-TTS / CosyVoice 3 |

---

## 4. 实时对话与伴侣开源框架对比

| 框架 | GitHub 仓库 | 技术栈 | License | macOS Apple Silicon | 核心定位与复用价值 |
| --- | --- | --- | --- | --- | --- |
| **Pipecat** | [`pipecat-ai/pipecat`](https://github.com/pipecat-ai/pipecat) | Python 帧级 Pipeline（`Frame` processors） | **BSD-2-Clause** `[实测基线]` | **极佳**（原生集成 Silero VAD、Smart-Turn v3、本地 MLX/Ollama、OpenAI Realtime、Gemini Live） | **🏆 推荐作为 Companion Sidecar 编排内核**（轻量、协议干净、易切本机/云端） |
| **mlx-audio** | [`Blaizzy/mlx-audio`](https://github.com/Blaizzy/mlx-audio) | Python + **Swift Package** + OpenAI 兼容 API 服务 | **MIT**（框架本体；具体模型权重各自协议）`[实测基线]` | **Apple Silicon 一等公民**（3/4/6/8-bit MLX，含 TTS/STT/STS） | **🏆 推荐作为 Apple Silicon 本地音频推理后端**（可评估 Swift 原生包或独立 Python Sidecar） |
| **sherpa-onnx** | [`k2-fsa/sherpa-onnx`](https://github.com/k2-fsa/sherpa-onnx) | C++ / ONNX Runtime / **Swift 绑定** | **Apache-2.0** `[实测基线]` | **极佳**（纯 C++/arm64 无 Python 依赖，低功耗） | **🏆 推荐嵌入 Sidecar 或独立 Swift 音频 Worker 跑 Silero + SenseVoice** |
| **LiveKit Agents** | [`livekit/agents`](https://github.com/livekit/agents) | Python / Node.js + WebRTC Room | **Apache-2.0** `[实测基线]` | **极佳**（本地 dev 可跑，但完整架构需 LiveKit Server/WebRTC） | 若未来扩展手机端远程语音通话（Mac↔iPhone），再升级引入 LiveKit |
| **Open-LLM-VTuber** | [`Open-LLM-VTuber/Open-LLM-VTuber`](https://github.com/Open-LLM-VTuber/Open-LLM-VTuber) | Python 后端 + Web/Electron 前端 | 后端: **MIT**（部分定制版有变动）；前端 `Web`: **Open-LLM-VTuber License 1.0（非商用限制）**；Live2D 另受专有协议约束 `[实测基线]` | **支持**（PyTorch MPS / Ollama） | **仅作参考设计**（打断/Live2D 联动思路佳，但前端非商用协议与 Electron 重量不适合直接合入） |
| **Project AIRI** | [`moeru-ai/airi`](https://github.com/moeru-ai/airi) | TypeScript / Tauri / WebGPU / WebAudio | **MIT** `[实测基线]` | **一等公民**（WebGPU 跑 Live2D/VRM） | **极佳的化身渲染层参考**（MIT 协议干净；V2 若上 3D VRM 可借鉴或独立外挂） |
| **TEN Framework** | [`TEN-framework/ten-framework`](https://github.com/TEN-framework/ten-framework) | C++ / Python / Go 图架构（Agora 背景） | **Apache-2.0 + 附加限制条款**（第 1 条**明确禁止在终端用户设备 End User devices 上托管 TEN Framework 及其衍生作品**，且禁与 Agora 竞争）`[实测基线]` | 一般（macOS 构建 C++ 扩展较繁琐 `[实测基线]`） | **直接出局**（附加条款禁止客户端本地托管，违背桌面端本地伴侣定位） |

---

## 5. 全双工体验与“赛博女友”化身演进设计

### 5.1 全双工对话工程五大关键机制

```mermaid
flowchart LR
    subgraph HOST["签名 MacDevPilot.app 宿主（唯一 TCC 持有者）"]
        MIC["Mic 输入 (CoreAudio)"] --> AEC["AEC 回声消除\n(VoiceProcessingIO / WebRTC AEC3)"]
        SPK["扬声器输出"]
        GUARD["EgressEnvelope + EgressGate\n(ActionOrigin / SecretScanner / taintedByL0)"]
        ARB["LocalComputeArbiter\n(统一 Metal 内存优先级仲裁)"]
        PET["化身层\n(DevPilotPetKit 内存回调 / CompanionSubtitleOverlay)"]
    end

    subgraph SIDECAR["0-TCC Companion Sidecar（UDS 控制面 + 二进制 PCM 数据面）"]
        VAD["Silero VAD\n(<1ms ONNX)"] -->|"检测到停顿"| TURN["Smart-Turn v3\n(中文韵律完结判断)"]
        VAD -->|"用户插话 >250ms"| BARGE["打断路由器\n(区分真打断 vs 嗯/哦附和)"]
        TURN --> ASR["SenseVoice-Small (INT8)\n文本 + 情绪/笑声标签"]
        TTS["情绪化 TTS\n(Qwen3-TTS / CosyVoice 3 MLX)"]
    end

    AEC -->|"UDS 二进制 PCM"| VAD
    ASR --> GUARD
    GUARD -->|"L0 / taintedByL0"| LOCAL["本机陪伴脑\n(LocalLLMRuntime 127.0.0.1)"]
    GUARD -->|"L1/L2 (非 tainted，V2 白名单)"| CLOUD["云端脑\n(DeepSeek / Claude / Realtime)"]
    LOCAL --> TTS
    CLOUD --> TTS
    TTS -->|"UDS 二进制 PCM + RMS 振幅"| SPK
    TTS -->|"内存态只读 lip-sync / emotion"| PET
    BARGE -->|"立即停播 & 清空队列 (<150ms)"| TTS
    ARB -.->|"租约协调 / 卸载信号"| LOCAL
    ARB -.->|"租约协调 / 卸载信号"| TTS
```

> **进程安全硬边界**：麦克风采集与 `VoiceProcessingIO` / `WebRTC AEC3` **严禁下沉至 Python Sidecar**，必须留在签名 `MacDevPilot.app` 宿主机内，确保 Sidecar 永远保持 **0-TCC**（与 `04-computer-use-cron-and-integration.md` §3.2 严格对齐）。控制面沿用 `1 MiB` NDJSON；高频 PCM 音频流走独立长度前缀二进制帧或独立 UDS 通道。

1. **AEC（回声消除）双轨方案**：
   - **默认模式（内置麦 / AirPods / 头戴耳机）**：使用 `AVAudioEngine` `inputNode.setVoiceProcessingEnabled(true)`（底层 `kAudioUnitSubType_VoiceProcessingIO`）。
     - **已知 macOS 深坑 `[实测基线]`**：当外接或 AirPods 开启 Spatial Audio 多声道配置时，VPIO 内部聚合设备可能因要求 2 声道而抛出 **`err = -10875`** 初始化失败；同时 VPIO 在双向同时说话时倾向于过度压制（半双工倾向）。
     - **降级保护**：捕获 `-10875` 后自动弹窗提示并切换至耳机模式或软件 AEC3，避免静音/崩溃。
   - **进阶模式（外放扬声器 / 需同时采集系统音频）**：引入 **WebRTC AEC3**（通过 C++/ObjC 封装 `webrtc-xcframework`），以播报流/系统音作 reference signal，处理 100–300ms 房间回声尾音并做输入输出时钟漂移补偿（Clock Drift Compensation）。
2. **随时打断（Barge-in）**：
   - 从检测到用户真说话到停止扬声器输出的目标延迟 **`<= 150–300 ms`** `[推导估算]`。
   - 实现要求：TTS 播放器维持小缓冲环形队列（20–40ms 帧），收到 `interrupt` 信号后**立刻 fade-out 30ms + flush 队列 + 取消上游 LLM/TTS 生成流**，并将“用户打断前的已播出文本截断位置”回写至工作记忆，防止模型误以为自己说完了整句话。
3. **情绪韵律控制（Prosody & Non-Verbal）**：
   - 陪伴脑在流式输出时附带轻量结构化控制头（如 `<emotion=warm, speed=0.95, breath=soft>`，不朗读给用户听），映射为：
     - `Qwen3-TTS` 的自然语言风格指令（如“温柔、语速稍慢、带一点笑意”）；
     - `CosyVoice 3` 的 instruct 文本与标点停顿注入；
     - `Fish Speech`（用户自装）的行内副语言标签。
   - **长句拆块策略**：首句按逗号/顿号/短句切分（6–14 个汉字即送 TTS），最大化压低 TTFA；后续句按完整意群切分保证韵律连贯。
4. **轻声、停顿与拟人回应（Backchanneling）**：
   - 当用户连续倾诉超过 `2.5–4 s` 且出现轻停顿时，可随机、克制地触发极短本地预缓存音频（如“嗯”“唔，我在听”“真的吗”等 0-LLM 延迟素材，单轮最多 1 次，避免烦人 `[待业务拍板]`）。
   - 深夜（如 23:00–07:00）自动将音量增益、语速与音色参数切至“轻声/耳语”预设（联动 `HEARTBEAT.md` 作息配置）。
5. **主动开口机制（Proactive Voice）**：
   - **绝不随意突然出声吓人**。必须经过统一抑制门（与 `agent-automation` 团队对齐复用 `SmartBreakController` 公开系统信号）：
     - 全屏应用 / 演示模式 / 会议或麦克风被他用 / 低电量 / 锁屏睡眠 / 免打扰时段 → **强制静音或降级为桌宠视觉气泡**。
     - 默认仅在“低打扰窗口”（如番茄钟休息、久坐提醒、早晨首次唤醒）由用户显式开启 `[待业务拍板]`，优先使用“轻声问候”或可一键静音（Menubar 紧急静音热键）。

### 5.2 虚拟形象三条路线对比

| 维度 | 路线 A：`DevPilotPetKit` 像素桌宠演进 | 路线 B：Live2D（2.5D 立绘） | 路线 C：VRM / 3D（`three-vrm`） |
| --- | --- | --- | --- |
| **许可与商业化** | **100% 自有**（GPLv3 仓库；4 套内置 `.petpack` 原创素材） | **专有协议**：`Cubism Core` 非开源，需注册 **Release License**；年营收 `<1000 万日元` 可用免费独立档（须挂 Logo），超额付费 `[实测基线]` | **MIT 极度干净**（`three-vrm` / Three.js；角色 `.vrm` 模型需确认单独素材协议）`[实测基线]` |
| **Apple Silicon 开销** | **极低**：`<1% CPU`、`<30 MB RAM`（0–8 FPS Nearest-neighbor `[实测基线]`） | 中等：约 `50–150 MB RAM`、`5–12% GPU`（WebView/Metal `[推导估算]`） | 较高：约 `150–400 MB RAM`、`10–25% GPU`（WebGPU/WebGL `[推导估算]`） |
| **情绪与口型同步（Lip-sync）** | 支持扩展 **4 档嘴型帧**（闭/微张/半张/张大，基于 TTS RMS 音量包络）+ 情绪帧映射（开心/害羞/思考/困倦/生气/倾听/说话） | 参数极细腻（音量/元音频谱驱动 `ParamMouthOpenY` + 眨眼/呼吸/腮红） | Blendshape 丰富（`aa`/`ih`/`ou`/`ee`/`oh` 元音口型 + 视线追踪 + 物理发丝） |
| **对 Mac DevPilot 耦合风险** | **最低**——**严守零耦合边界**（见下） | 需独立渲染宿主（如 WKWebView/Tauri），包体与复杂度大增 | 需独立渲染宿主（可参考 `moeru-ai/airi`），功耗较高 |
| **推荐阶段** | **MVP / V1 默认** | **V2/V3 可选皮肤插件**（用户自备 `.moc3` 模型） | **V2/V3 推荐高拟真可选皮肤**（协议最干净） |

> **关键不变量守卫（如何扩展 `DevPilotPetKit` 而不违反 `desktop-pet.md`）**：
> - `DevPilotPetKit` 本身保持 **0 外部依赖、0 `URLSession`、0 麦克风/TCC、仅链接 `MacDevPilot`**；
> - `PetCompanionBridge` 仅接收只读、不含原文隐私的状态枚举（`listening` / `thinking` / `speaking(amplitude: 0...1)` / `emotion`），**禁止**向 `DevPilotPetKit` 传任何原始语音、剪贴板内容或可执行动作；
> - 若需显示**动态语音字幕气泡**（超越 `PetBubbleCatalog` 编译期模板），建议在 App 层新增一个**独立 `CompanionSubtitleOverlay`**（默认关闭、严格净化 ANSI/BiDi/零宽字符、不进 `DevPilotPetKit` 包），从而不破坏 `PetBubbleCatalog` 的零注入安全保证。

---

## 6. 本机 + 云端混合语音路由策略与成本估算

### 6.1 分级路由矩阵（严格对齐 `GatewayContracts.swift:382–389` 与 `taintedByL0`）

> **现行源码硬边界**：当前 `GatewayConnectionPolicy.validate` 规定：`profile.trustClass != .onDevice && origins != [.userLiteral]` 会直接抛出 `strictDataRequiresOnDevice`；且 `.strict` 来源即使走 `.onDevice` 也必须验证 `verifiedLocalModelID == profile.modelID`、`forwardingDisabled == true`、`!modelID.contains(":cloud")`。因此 **MVP/V1 默认将所有记忆/连接器/私密会话锁死在 `L0` 全本机**；下表中的 `L1/L2` 混合云端路径须待 V2 扩展 `EgressGate`（支持 `EgressEnvelope` + `.redactedSummary`/`.personaContract` 白名单与 `ConfirmationArbiterStore` nonce）后方可启用。

> **云端 TTS 与 Realtime API 硬红线**：任何 **`L0` 数据或处于会话级 `taintedByL0 == true` 污点态的会话**，均**严禁将待朗读回复文本发往云端 TTS（如 `Fish Audio`），也严禁向云端 `Realtime API` 透传音频流或工具返回值**。命中后必须强制走本机 `LocalLLMRuntime` + 本机 TTS。

| 场景类型 | 隐私级别 | 推荐路由 | 理由 |
| --- | --- | --- | --- |
| 日常问候、情绪陪伴、打断附和、晚安哄睡、私密倾诉 | **L0 Local-Only** | **全本机**：`SenseVoice-Small` → `LocalLLMRuntime`（过 `verifiedLocalModelID` 校验）→ `Qwen3-TTS / CosyVoice 3 MLX` | 零出站、零 API 费用、延迟稳定、绝对私密 |
| 涉及剪贴板、本地文件、微信/企微/邮件原文的语音提问（触发会话级 **`taintedByL0 = true`**） | **L0 Local-Only**（`.clipboardFiltered` / `.fileSearch` / `.strict` 强制） | **硬阻断所有云端出口**（含云端 LLM、联网搜索、**云端 TTS**、Realtime API）：强制走 `LocalLLMRuntime` + 本机 TTS；跨回合持续锁定，直到用户显式开启清空 L0 的干净分支 | 对齐 `GatewayContracts.swift`、`LocalInferenceGuard` 与 `taintedByL0` 防外带锁 |
| 编程架构讨论、复杂排障、长文档总结（纯用户字面提问、未触碰 L0） | **L1 / L2**（V2 启用白名单） | **混合级联**：本机 `SenseVoice`（过 `ClipboardSecretScanner` + `EgressEnvelope`）→ **云端 `DeepSeek` / `Claude Sonnet`** → **本机** `Qwen3-TTS / CosyVoice 3` | 兼顾**顶级智商 + 极低成本 + 本机音色一致性**（且音频不出本机！） |
| 极致拟真英文/双语实时电话模式（用户主动开启“电话模式”，非 `taintedByL0`） | **L2 Cloud-Allowed**（显式授权 + 免密提示） | **云端原生 S2S**：`Gemini Live API`（高性价比）或 `OpenAI Realtime API`（低延迟拟真） | 省去本机大算力发热，适合长通话/外出/16GB 低配机；**必须弹窗告知音频流直达云端，且会话内禁用 L0 工具注入** |

### 6.2 云端 API 官方参考定价与月度成本测算

> **定价核实提示**：以下单价来自 2026 年公开文档/定价摘要 `[实测基线]`；API 价格变动频繁，上线前须再次复核 `[待业务拍板]`。假设普通重度个人用户画像：**每天 30 分钟实时语音对话（含陪伴+问答，每月约 900 分钟），单次提问平均输入 800 tokens / 输出 250 tokens，TTS 约 150 汉字/分钟（约 450 UTF-8 字节/分钟）**。

| 方案 | 公开参考单价 `[实测基线]` | 等效每分钟估算 `[推导估算]` | 月度估算（30 分钟/天）[推导估算] | 优劣势 |
| --- | --- | --- | --- | --- |
| **全本机级联**（SenseVoice + LocalLLM + Qwen3-TTS） | API `$0`（仅电费） | **`$0.00` / min** | **`$0` / 月** | 绝对隐私、零账单；受限于本机内存与风扇 |
| **混合级联 · 经济档**（本机 ASR/TTS + `DeepSeek V4.1 Flash`） | 峰时 `$0.30/$1.20` per 1M tokens；闲时 `$0.15/$0.60` | **`~$0.001–$0.003` / min**（按每分钟 ~4 轮估算） | **`~$1–$3` / 月** | 性价比王者，中文表达自然，音频不出机 |
| **混合级联 · 高智档**（本机 ASR/TTS + `Claude Sonnet`） | `$2.00` 入 / `$10.00` 出 per 1M tokens（Cache Hit 约 `$0.10–$0.20`） | **`~$0.01–$0.02` / min**（开 prompt cache 后显著降低） | **`~$9–$18` / 月** | 深度任务与情感共情均顶级 |
| **混合级联 + 云端情感 TTS**（`Fish Audio s3-pro / s2.1-pro`） | `$15.00` per 1M UTF-8 bytes（旗舰 `drama-3`: `$50.00`） | 额外 **`+$0.0068` / min**（drama-3 `+$0.0225` / min；**含标签/标点计费**） | 额外 **`+$6` / 月**（drama-3 `+$20` / 月） | 无本机 GPU 负担、副语言顶尖；但**仅限非 `L0` / 非 `taintedByL0` 文本出站**；**注意按 UTF-8 字节计费（`[whisper]`/`[laugh]` 标签、换行、标点均计费，中文同信息量约英文 2–3×）** |
| **云端原生 `Gemini Live API`** | 音频入 `~$3.00` / 出 `~$12.00` per 1M tokens（参考 `~$0.005` 入 / `~$0.018` 出 per min） | **`~$0.03–$0.05` / min**（多轮滚动上下文会抬高输入） | **`~$27–$45` / 月** | 端到端全双工极低延迟，性价比明显高于 OpenAI Realtime |
| **云端原生 `OpenAI Realtime API`**（`gpt-realtime-2.1` / `mini`） | Flagship 音频入 `$32`（cached `$0.40`）/ 出 `$64` per 1M；Mini `$10/$20` per 1M | Flagship **`~$0.08–$0.25` / min**；Mini 约为其 30%（**`~$0.025–$0.075` / min**） | Flagship **`~$72–$225` / 月**；Mini **`~$22–$68` / 月** | 拟人度标杆，但长会话重传历史与打断废 token 极易爆账单 |

**防爆账单硬策略**：
- 云端 Realtime 会话必须设 **单次通话上限（如 15 分钟提醒）、每日预算硬帽（`[待业务拍板]`）、静音自动断连、上下文滑动裁剪**。
- 当本机电量/网络/内存充足时，日常闲聊默认走 **本机级联** 或 **混合级联（本机 ASR/TTS + DeepSeek Flash）**，将月费稳控在 `$0–$5` `[推导估算]`。

---

## 7. Apple Silicon 统一内存与端到端延迟预算表

> **物理内存红线前提**：macOS + WindowServer + 浏览器/IDE + 本地开发服务常驻通常占用 **6–10 GB** `[推导估算]`；此外 Apple Silicon 默认 Metal wired memory 上限约总内存 **~75%**（未调整 `iogpu.wired_limit_mb` 前）。严禁把伴侣模型预算排满物理总内存。

### 7.1 四档 Mac 统一内存分配与推荐组合

| Mac 档位 | 伴侣安全常驻上限 `[推导估算]` | 推荐组合 | 分模块常驻内存估算 `[推导估算]` | 伴侣总常驻 / 峰值估算 `[推导估算]` | 是否可与重度 IDE/Docker 共存 |
| --- | --- | --- | --- | --- | --- |
| **16 GB**（M1/M2/M3/M4） | **4–6 GB** | **混合轻装档（强烈建议 LLM 上云）**：`Silero` + `Smart-Turn v3 (INT8)` + `SenseVoice-Small (INT8)` + `Kokoro-82M-zh MLX` + 像素桌宠；**LLM 优先走 DeepSeek Flash/Claude**（仅离线 L0 时懒加载 `1.5B–3B Q4_K_M`，单任务用完卸载） | 音频前端/AEC ~0.1G；VAD+Turn ~0.08G；SenseVoice ~0.35G；Kokoro ~0.45G；桌宠 ~0.03G；*(可选 3B Q4 LLM ~2.2G)* | 纯混合：**~1.0 / 1.5 GB**；全本机 3B：**~3.2 / 4.2 GB** | ✅（混合档极轻松；全本机 3B 略紧，忌再开 8B 模型或重型 VRM） |
| **24 GB**（M3/M4 Pro） | **10–12 GB** | **甜点全本机级联档**：`Silero` + `Smart-Turn v3 (CoreML)` + `SenseVoice-Small` + **`LocalLLM 7B/8B Q4_K_M`** + **`Qwen3-TTS 0.6B (4/8-bit MLX)` 或 `CosyVoice 3 (0.5B MLX-4bit)`** + 像素桌宠 | 音频前端 ~0.15G；VAD+Turn ~0.1G；SenseVoice ~0.4G；LLM 8B Q4 ~5.5G；TTS 0.6B/0.5B ~1.0G；记忆/向量库 ~0.4G；桌宠 ~0.05G | **~7.6 / 9.5 GB** | ✅（仍留 ~14GB 给系统/IDE/浏览器） |
| **32 GB**（M1/M2/M3/M4 Pro/Max） | **16–18 GB** | **高情感全本机旗舰档**：`Silero` + `Smart-Turn v3` + **`Qwen3-ASR 0.6B/1.7B MLX`** + **`LocalLLM 8B–14B Q4_K_M`** + **`Qwen3-TTS 1.7B MLX` / `CosyVoice 3`** + 像素桌宠或 VRM Overlay *(可选实验 `MiniCPM-o 4.5 MLX-4bit` ~7G)* | ASR ~1.2G；LLM 14B Q4 ~9.5G；TTS 1.7B ~2.2G；记忆/嵌入 ~0.8G；VRM/桌面形象 ~0.3G；缓冲/框架 ~0.5G | **~14.5 / 17.5 GB** | ✅（日常开发无压力，Docker 需控内存） |
| **64 GB**（Max/Ultra） | **42–48 GB** | **工作室无妥协档**：`Qwen3-ASR 1.7B` + **`LocalLLM 32B Q4_K_M`**（或实验 `Qwen3-Omni-30B-A3B 4-bit` ~20G）+ **`Qwen3-TTS 1.7B`** + VRM 3D 化身 + 全套本地向量记忆 | ASR ~1.5G；LLM 32B Q4 ~20G；TTS 1.7B ~2.5G；Embedding/Reranker ~2.0G；VRM ~0.4G；框架 ~1.0G | **~27.4 / 33.0 GB** | ✅（余量极其充裕） |

### 7.2 端到端语音延迟（TTFA）全链路拆解预算

> **口径定义**：`TTFA`（Time To First Audio）= **用户说完最后一个字的瞬间 → 扬声器播出第一个有效语音采样**。**绝不遗漏 Endpointing 等待时间！** 目标体验红线：自然聊天感 P50 **`<= 800–1200 ms`**，打断响应 **`<= 300 ms`** `[推导估算]`。

| 链路阶段 | 本机级联（24GB M3/M4 Pro · 8B Q4 + Qwen3-TTS 0.6B）P50 / P95 `[推导估算]` | 混合级联（本机 ASR/TTS + 云端 DeepSeek Flash）P50 / P95 `[推导估算]` | 云端原生（Gemini Live / OpenAI Realtime）P50 / P95 `[推导估算]` | 优化手段 |
| --- | --- | --- | --- | --- |
| 1. AEC + 采集帧缓冲 | `20 / 40 ms` | `20 / 40 ms` | `20 / 40 ms` | 20ms 固定帧长 |
| 2. VAD + **Endpointing** + Smart-Turn v3 | **`280 / 550 ms`** | **`280 / 550 ms`** | `250 / 500 ms` *(服务端)* | 用 Smart-Turn 替代长静音等待（省 300ms+） |
| 3. Streaming ASR Finalize（SenseVoice） | `60 / 130 ms` | `60 / 130 ms` | `0 ms` *(端到端融合)* | 非自回归 INT8；提前增量送入 |
| 4. 记忆检索（`CompanionMoodSnapshot` + FTS5/vec）+ SecretScan | **`5–50 ms` / `80 ms`**（冷启动仅走 FTS5 `<5 ms` + 冻结快照；热模型混合检索 `<=50 ms`，超时降级 FTS5） | `5–50 ms` / `80 ms` | `0–50 ms` | 严格服从与 `memory-soul` 约定的 `<150 tokens` 注入预算 |
| 5. LLM TTFT（首字生成，含网络 RTT） | `150 / 350 ms` | `260 / 600 ms` *(直连/低延迟节点；**中国大陆跨境访问海外节点需另加 `150–400 ms` RTT** `[推导估算]`)* | `180 / 450 ms` *(海外低延迟区；**中国大陆跨境另加 `150–400 ms` RTT** `[推导估算]`)* | 保持 KV Cache 预热、控 System Prompt 长度 |
| 6. 首短句攒字（6–10 汉字）+ **TTS TTFB** | **`220 / 480 ms`** | **`220 / 480 ms`** | `0 ms` *(已含)* | 流式首句激进切块 + MLX 4/8-bit 常驻 |
| 7. 音频解码与播放抖动缓冲 | `30 / 60 ms` | `30 / 60 ms` | `40 / 120 ms` | 环形缓冲预热 30ms |
| **端到端总 TTFA（理想直连 / 低 RTT）** | **`785 ms` / `1,690 ms`** | **`895 ms` / `1,940 ms`** | **`490 ms` / `1,110 ms`** | **均达 P50 自然对话阈值（≤1200ms）** |
| **跨境 + 误判尾延迟提示** | 若 **`Smart-Turn v3` 句中误判未完**，单次另增 **`+500–800 ms`** 静默等待 `[推导估算]` | 大陆跨境海外 API P50 升至 **`~1,045–1,295 ms`** `[推导估算]` | 大陆跨境海外 API P50 升至 **`~640–890 ms`** `[推导估算]` | 优先本机 LLM 或低 RTT 国内节点 |
| **用户打断响应（Barge-in → 停声）** | **`120–220 ms`** | **`120–220 ms`** | `200–450 ms` | 本机本地截断队列最干脆 |

> **关键风险提示**：如果本机 **32GB 以下**机器在没有统一仲裁的情况下同时跑 `llama-server` 和 `PyTorch MPS` 版大型 TTS（如 F5-TTS），会出现 Metal GPU 命令队列争抢乃至 `.warning` 内存压力互相卸载，导致 P95 延迟飙升至 `3–5s` `[推导估算]`。**必须强制执行宿主级 `LocalComputeArbiter`（优先级：前台语音 ASR/TTS > 前台 LLM > 后台 Embedding > 夜间 Reflection > V3 VLM）与 MLX 优先策略。**

---

## 8. 开源协议（License）与商业分发风险清单

Mac DevPilot 所在仓库根目录为 **GNU GPL v3**。下表区分“可直接随开源版本集成”、“需 Sidecar 隔离”与“严禁打包分发”：

| 等级 | 项目 / 组件 | 协议特征 | 对本仓库（GPLv3）与未来商业/App Store 分发的影响 |
| --- | --- | --- | --- |
| 🟢 安全（推荐内置/默认推荐） | `Silero VAD`、`moshi_mlx`(代码)、`WhisperKit`、`whisper.cpp`、`mlx-audio`(代码)、`GPT-SoVITS`(代码) | **MIT** | 兼容 GPLv3、MIT 独立库与商业闭源（须核对所加载权重协议） |
| 🟢 安全（推荐内置/默认推荐） | `Pipecat`、`Smart-Turn v3` | **BSD-2-Clause** | 同上 |
| 🟢 安全（推荐内置/默认推荐） | `sherpa-onnx`、`Qwen3-TTS`、`Qwen3-ASR`、`CosyVoice 2/3`、`Kokoro`、`MiniCPM-o 4.5`、`openWakeWord`、`LiveKit Agents` | **Apache-2.0** | 兼容 GPLv3 及商业发行（注意保留 NOTICE；CosyVoice 演示参考音频仅限测试） |
| 🟡 注意（需署名/登记/规模阈值/核对权重） | `SenseVoiceSmall` 权重（FunASR v1.1）、`Moshi` 权重（CC-BY-4.0）、`GLM-4-Voice` 权重（商用需登记申请）、`PersonaPlex` 权重（NVIDIA Open Model License）、`IndexTTS-2`（`bilibili Model Use License Agreement`：允许中小商用，`>1亿 MAU` 或 `>10亿元年营收` 须另申且禁高危敏感场景）、`Fish Speech / OpenAudio`（`Community License v1.0`：`< $500k` 年营收可商用，禁托管第三方 API） | 自定义开源/署名/规模/托管限制条款 | 允许符合条件的小规模商用或个人使用，但**发行前须逐个 Model Card 与营收/托管条款审计，不作为默认内置依赖** |
| 🔴 红线（严禁默认打包/托管） | `Qwen2.5-Omni-3B`（**`Qwen Research License`，严格非商用**）、`F5-TTS` 官方权重（**`CC-BY-NC-4.0`**）、`LLaMA-Omni` 权重（学术研究）、`Open-LLM-VTuber-Web`（非商用 1.0）、`TEN-framework`（**附加条款明令禁止在终端用户设备托管**）、`Porcupine`（专有商业 SDK）、`Live2D Cubism Core`（专有 Release 协议） | **NC / Research-only / 终端禁用 / 专有付费** | **禁止打进安装包或默认下载清单**；商业化前须采购独立授权或直接替换 |

---

## 9. 分阶段落地建议与跨模块待对齐接口问题

### 9.1 推荐演进路径（供 `agent-automation` 汇总对齐）

- **MVP（零污染验证）**：快捷键按需唤起 → `Silero + Smart-Turn v3` → `SenseVoice-Small (sherpa-onnx)` → `LocalLLMRuntime` / `DeepSeek Flash` → `Qwen3-TTS 0.6B (mlx-audio)` + `CoreAudio VPIO`（含 `-10875` 兜底）+ `DevPilotPetKit` 现有 `speaking/listening` 状态联动。
- **V1（有温度的全双工伴侣）**：补全 `Barge-in` 截断回写、轻声/深夜模式、克制 Backchanneling、独立 `CompanionSubtitleOverlay`、`SmartBreakController` 主动开口抑制、`16GB/24GB/32GB/64GB` 自动档位推荐器与云端预算硬上限。
- **V2（化身与高级路由升级）**：接入 `CosyVoice 3` 方言/情感预设、可选 **VRM 3D (`three-vrm`)** 独立渲染进程、可选 `Gemini Live / OpenAI Realtime` 显式授权电话模式、以及 `MiniCPM-o 4.5 MLX-4bit` 实验后端。

### 9.2 跨模块接口对齐结论（Round 2 收敛）

1. **【与 `@memory-soul`】双向契约已对齐（`CompanionTurnEvent` + `CompanionMoodSnapshot`）**：
   - 入库：`CompanionTurnEvent { turnID, mode, userEmotion, assistantEmotion, spokenTextTruncated, voiceMode, privacyTier, taintedByL0 }`；
   - 注入：`CompanionMoodSnapshot { mode, warmth, tone, moodEMA, openLoopHint }`（`< 150 tokens`）；
   - 首句记忆检索硬预算：**冷启动仅走 FTS5 `<5 ms` + 冻结快照；热模型混合检索 `<=50 ms`**（超时即降级 FTS5）。
2. **【与 `@data-connectors` & `@verifier`】统一 `EgressEnvelope` + 会话级 `taintedByL0`**：
   - 对齐 `GatewayContracts.swift:382–389`：MVP/V1 默认严锁 `L0` 全本机（含 `.onDevice` `verifiedLocalModelID` 校验）；
   - 统一 `EgressEnvelope` 覆盖 **LLM、Realtime API、联网搜索、云端 TTS、Cron 与 L1–L3 参数**；任何 `L0` 或 `taintedByL0 == true` 会话**硬禁流向云端 TTS 与云端 `Realtime API`**，命中后自动回退本机 LLM + 本机 TTS 提示。
3. **【与 `@agent-automation`】Audio 归属 0-TCC 边界 + `LocalComputeArbiter` + 桌宠内存回调**：
   - **麦克风采集与 `CoreAudio VPIO` / `WebRTC AEC3` 留在签名 `MacDevPilot.app` 宿主**，经独立 UDS 二进制数据面推送 PCM 给 **0-TCC Sidecar**（控制面保持 `1 MiB` NDJSON + `SidecarHandshake` nonce/PID 代际校验）；
   - 宿主级 **`LocalComputeArbiter`** 统一仲裁内存优先级（`前台语音 ASR/TTS > 前台 LLM > 后台 Embedding > 夜间 Reflection > V3 VLM`）；
   - 主动开口复用 `SmartBreakController` 既有公开抑制信号；高频说话/口型/情绪振幅**仅走内存态 `PetCompanionBridge` 可选回调（严禁写 `radar.v1.json`）**，动态字幕走 App 层独立 `CompanionSubtitleOverlay`。
