# Mac DevPilot × 赛博伴侣（Jarvis Cyber Companion）红队审计与架构权衡报告

> **角色**：`verifier`（Pattern 09 红队审计与核查员）
> **状态**：Round 2 红队审计已完成 — 已完整通读 `01`–`04` 并通过 `search_web` 及仓库源码独立核实关键声明
> **范围**：仅基于本仓库规范/源码与独立公开信源核查；本文档对 `01`–`04` 及 `README.md` 保持只读边界

---

## 1. Mac DevPilot 约束基线与红队审计清单（Rubric）

本基线提炼自仓库权威规范：
- [native/index.md](../../../../.trellis/spec/mac-devpilot/native/index.md)
- [contracts.md](../../../../.trellis/spec/mac-devpilot/native/contracts.md)
- [local-llm-and-organizer.md](../../../../.trellis/spec/mac-devpilot/native/local-llm-and-organizer.md)
- [desktop-pet.md](../../../../.trellis/spec/mac-devpilot/native/desktop-pet.md)
- [alfred-assistant.md](../../../../.trellis/spec/mac-devpilot/native/alfred-assistant.md)
- [mcp-bridge.md](../../../../.trellis/spec/mac-devpilot/native/mcp-bridge.md)
- [window-management.md](../../../../.trellis/spec/mac-devpilot/native/window-management.md)
- [smart-break.md](../../../../.trellis/spec/mac-devpilot/native/smart-break.md)
- [tmux-authorization.md](../../../../.trellis/spec/mac-devpilot/native/tmux-authorization.md)
- [SECURITY.md](../../planning/SECURITY.md)
- [LICENSE](../../../../LICENSE)（仓库根目录为 **GNU GPL v3**）

### 1.1 默认 0-TCC 不变量与 `DevPilotPetKit` 零耦合边界

| 编号 | 审计条款 | 基线依据 | 判定标准（Fail 条件） |
| --- | --- | --- | --- |
| `RUB-TCC-01` | **默认关闭零副作用（0-TCC）** | `desktop-pet.md` §3.1/§3.2、`window-management.md` §3.1、`local-llm-and-organizer.md` §3.7、`mcp-bridge.md` | 新能力默认 `enabled == false`；关闭时创建 0 panels、0 tasks、0 watchers、0 hotkey 注册、0 `AXIsProcessTrusted` / 麦克风 / 屏幕录制 / FDA 申请 |
| `RUB-TCC-02` | **`DevPilotPetKit` 零外部依赖与 0-TCC 静态扫描** | `desktop-pet.md` §2/§3.2、`window-management.md` §1 | `DevPilotPetKit` 不得依赖 `DevPilotCore` 或第三方包；不得引用 `CGEvent.tapCreate`、`AXUIElement`、`CGWindowListCreateImage`、`addGlobalMonitorForEvents`、`NSAppleScript`、`AXIsProcessTrusted`、`URLSession`；不得将含 TCC API 的文件命名为 `Pet*.swift` |
| `RUB-TCC-03` | **`DevPilotPetKit` 宿主零耦合与单向链接** | `desktop-pet.md` §2 | 仅链接进 `MacDevPilot` target（严禁链接进 `DevPilotRunner`）；`ClipboardController` 等独立 `swiftc` harness 文件不得 `import DevPilotPetKit` |
| `RUB-TCC-04` | **桌宠交互零执行面与编译期模板** | `desktop-pet.md` §3.2 | 桌宠 UI 仅做导航（Settings/Services/Ports/Clipboard/SmartBreak），不得触发 Start/Stop/Kill/Approve/网络变异；气泡文本必须受限于模板与字符净化（防 ANSI/BiDi/零宽字符），不得含“点击批准/点击执行”等诱导词 |
| `RUB-TCC-05` | **禁止静默篡改外部工具配置** | `desktop-pet.md` §3.2 (Q-11)、`mcp-bridge.md` | 禁止自动改写 `~/.claude`、`~/.codex`、`~/.hermes`、`~/.cursor/mcp.json`、`SKILL.md`；仅允许输出 copy-only 配置片段 |
| `RUB-TCC-06` | **渐进式 Opt-in 权限与 FDA 边界** | `alfred-assistant.md` §3.1、`smart-break.md` §3 | FDA 仅能引导打开 `Privacy_AllFiles` 系统设置，禁止声明已授权或放宽硬排除列表（`.ssh`/`.aws`/`Keychains`/`.env*`/`*.pem`/`*.key`）；摄像头仅使用状态发现，严禁擅自开启采集会话 |
| `RUB-TCC-07` | **零重复传感器/轮询与同步关闭** | `desktop-pet.md` §3.1/§3.2、`smart-break.md` §6 | 必须复用现有发布器（`SmartBreakController` 等），禁止额外创建第二套 `AVCaptureDevice` / `NSWorkspace` 监听；`applicationWillTerminate` 必须同步调用 `shutdown()`，禁用异步 `Task { shutdown() }` |

### 1.2 `EgressGate` / `LocalInferenceGuard` / `ClipboardSecretScanner` / `ActionOrigin` 出站防火墙约束

| 编号 | 审计条款 | 基线依据 | 判定标准（Fail 条件） |
| --- | --- | --- | --- |
| `RUB-EGR-01` | **`ActionOrigin` 严格本地隔离** | `local-llm-and-organizer.md` §3.5、`alfred-assistant.md` §3.1 | `.clipboardFiltered`、`.fileSearch` 及所有 `.strict` 来源严禁进入 `.privateGateway`、`.publicCloud`、`.unclassified`；仅凭“endpoint 标签”或 `127.0.0.1` 字符串不得放行剪贴板/私密记忆出站 |
| `RUB-EGR-02` | **全字段实时秘密重扫** | `local-llm-and-organizer.md` §3.5/§3.6、`mcp-bridge.md` | 送入推理或 MCP 输出前必须对全部字段（正文/OCR/note/group/tags 及输出 reason）执行 `ClipboardSecretScanner`；命中后零原文泄漏、不回显 `rule.rawValue`、MCP 查询须折叠为 `"Item not found"` 防存在性预言机 |
| `RUB-EGR-03` | **`LocalInferenceGuard` 输入/输出边界** | `local-llm-and-organizer.md` §3.5 | 必须拦截空输入/空来源/NUL 字节；限制扫描上限（`<= 64 KiB`）与 Prompt 上限（`<= 16 KiB`）；输出必须经过 `GatewayTextSanitizer` 净化并剔除 `\0` |
| `RUB-EGR-04` | **Loopback 传输与零代理/TLS 验证** | `local-llm-and-organizer.md` §3.1、`alfred-assistant.md` §3.3 | 明文 `http://` 仅允许 `.onDevice` 数字回环（`127.0.0.1` / `[::1]`），禁止 `localhost` 免 TLS；必须 `preferNoProxies = true` 并校验 `requestEstablishmentReport`（无代理、匹配远端地址）；SSE/响应有硬上限（64 KiB 帧 / 16 MiB 响应） |
| `RUB-EGR-05` | **模型下载供应链校验** | `local-llm-and-organizer.md` §3.2/§3.3 | 强制 HTTPS（拒绝 HTTP 重定向降级、`<= 5` 跳）、流式字节上限、`ephemeral` 会话、GGUF magic header + SHA-256 校验 |
| `RUB-EGR-06` | **隐私分级（L0/L1/L2）与云端路由闭环** | 任务目标 + `local-llm-and-organizer.md` §3.5 | 若 `02` / `03` 提出混合云端路由，必须说明 L0 数据（私密记忆、微信/邮件原文、文件检索结果、剪贴板敏感项）如何物理阻断进入云端 LLM/Realtime API/联网搜索；默认不得绕过 `EgressGate` |
| `RUB-EGR-07` | **凭据生命周期安全** | `alfred-assistant.md` §3.3、`SECURITY.md` | 禁止明文持久化 API Key/AppSecret/OAuth Token 到 `UserDefaults`、Markdown、日志或 URL query；ad-hoc 签名下需尊重 `SessionGatewayCredentials` 约束（持久化 Keychain 需先验证） |

### 1.3 Swift 6 严格并发、`0o700`/`0o600`、`O_NOFOLLOW`、Runner 授权与 Sidecar 进程安全边界

| 编号 | 审计条款 | 基线依据 | 判定标准（Fail 条件） |
| --- | --- | --- | --- |
| `RUB-SEC-01` | **Swift 6 严格并发与隔离** | `native/index.md`、`window-management.md` §3.2 | 要求 `-strict-concurrency=complete -warnings-as-errors`；非 `Sendable` 系统句柄（如 `AXUIElement`）必须隔离在专用串行队列/`actor` 之后；不得为了接入 Python/Node sidecar 破坏主进程并发安全 |
| `RUB-SEC-02` | **私有存储权限与反符号链接（`lstat` / `O_NOFOLLOW`）** | `local-llm-and-organizer.md` §3.3、`desktop-pet.md` §3.3/§3.4、`mcp-bridge.md` | 托管目录 `0o700`、敏感文件/socket `0o600`；校验 `S_IFDIR`/`S_IFREG`、`st_uid == getuid()`、`st_nlink == 1`；禁止对用户可控路径调用 `realpath()`；使用 `openat + O_NOFOLLOW + fstat` 防 TOCTOU |
| `RUB-SEC-03` | **Sidecar / UDS 进程通信边界** | `mcp-bridge.md`、`tmux-authorization.md` | UDS 路径 `< 104` UTF-8 字节且无 NUL；`chmod 0o600`、`O_NONBLOCK`、`FD_CLOEXEC`、`SO_NOSIGPIPE`；连接鉴权必须依赖 OS 凭据（`getpeereid` + `LOCAL_PEERPID`），不得信任客户端自报 PID；消息体有硬上限（如 1 MiB NDJSON）、并发连接上限、超时及退出清理 |
| `RUB-SEC-04` | **禁止 Shell 拼接与任意提权** | `contracts.md` §2、`SECURITY.md` | 所有子进程仅允许 executableURL + argv 数组，禁用 `/bin/sh -c`、eval、字符串模板；`ADR-HOSTS-01` 是**唯一**允许的窄范围提权例外，Companion/Computer Use 不得新增常驻 LaunchDaemon 或缓存管理员密码 |
| `RUB-SEC-05` | **Runner 授权与人类确认门（`ConfirmationArbiterStore`）** | `tmux-authorization.md`、`contracts.md` §11、`SECURITY.md` | 破坏性/信任变更/外部发送/高危执行动作必须经单槽 `ConfirmationArbiterStore`（400ms 冷却、禁用 Return 确认、绑精确 proposalID/owner）；`DevPilotRunner` 维持最小授权面，不得沦为通用命令执行器 |
| `RUB-SEC-06` | **损坏/未知版本配置 Fail-Closed 恢复** | `desktop-pet.md` §3.5、`window-management.md` §2、`smart-break.md` §3 | 损坏或未来 `schemaVersion` 配置必须保留原始字节且停用功能，禁止静默覆盖重置；`UserDefaults` 存储敏感或复杂结构须遵守大小上限与严格解码 |
| `RUB-SEC-07` | **脚本/工作流沙盒与外部执行限制** | `alfred-assistant.md` §3.4 | 执行外部脚本必须按单条审阅绑定 source/interpreter/inputMode/digest 授权；限制源码 64 KiB、输出 256 KiB、超时 15s；不得静默批量批准 |
| `RUB-SEC-08` | **独立包体积与 `ui-design-system.md` 边界** | `native/index.md`、`local-llm-and-organizer.md` §2 | 不得要求把数百 MB–数 GB 模型权重或 Python 运行时打进核心 `.app` 包；新 UI pane 需遵循 `DevPilotAppearance` token、4 主题对比度（文字 >= 4.5:1，图标/边框 >= 3:1）及 `paneOwnsChrome` 约定 |

### 1.4 Apple Silicon 统一内存物理上限与端到端延迟现实核查标准

| 编号 | 核查维度 | 物理约束与审查红线 |
| --- | --- | --- |
| `RUB-HW-01` | **统一内存可用预算** | macOS 系统、WindowServer、浏览器/IDE、开发服务常驻通常占用 **6–10 GB** `[推导估算]`；因此 16GB 机留给伴侣全栈（LLM+ASR+TTS+Embedding+桌面形象+OS开销余量）的**安全常驻上限约 4–6 GB**，24GB 机约 **10–12 GB**，32GB 机约 **16–18 GB**，64GB 机约 **42–48 GB**（需核实是否包含 Metal wired memory 默认 ~75% 上限 `iogpu.wired_limit_mb`）。任何宣称“16GB 流畅并发跑 8B+ Omni + 克隆 TTS + VLM + 向量库”的方案直接判 `High` 缺陷 |
| `RUB-HW-02` | **CUDA-only / Linux 依赖鉴别** | 严禁将仅支持 PyTorch CUDA / TensorRT / vLLM / FlashAttention / Linux X11 的项目冒充为 macOS Apple Silicon 原生低延迟可用；必须逐一核查是否真实存在 MLX、Metal/MPS、llama.cpp/GGML、CoreML、ONNX Runtime 或 Sherpa-ONNX 路径及已知算子回退瓶颈 |
| `RUB-HW-03` | **端到端语音延迟（TTFA）账本核验** | 全双工“自然对话”感要求端到端 TTFA（用户停顿 → 首包语音播出）P50 **<= 800–1200 ms**、打断响应 **<= 300 ms** `[推导估算]`。需拆解并核对各环节之和：`VAD/Endpointing + ASR finalize + 记忆检索 + LLM TTFT + TTS TTFB + 音频缓冲 + 网络 RTT`；漏算 Endpointing（常占 300–700ms）或 TTS 首句合成等待即判漏估 |
| `RUB-HW-04` | **量化标签完整性** | 所有量化数值（RAM、VRAM、延迟、磁盘、准确率、API 单价）必须显式标注 `[实测基线]`、`[推导估算]` 或 `[待业务拍板]`，禁止无依据硬数字或过时 API 价格 |

### 1.5 开源协议（License）与分发合规标准

> **仓库基线**：`oh-my-tools-oss` 根目录 [LICENSE](../../../../LICENSE) 为 **GNU GPL v3**。若未来拆分闭源商业发行版、App Store 分发或 MIT 独立库（如 `DevPilotPetKit`），许可证传染性要求会进一步收紧。

| 许可证类型 | 对本仓库（GPLv3）影响 | 对独立 MIT / 闭源 / App Store 发行影响 | 审计动作 |
| --- | --- | --- | --- |
| **MIT / Apache-2.0 / BSD-3-Clause / ISC** | 兼容（Apache-2.0 与 GPLv3 兼容） | 兼容（需保留版权声明/NOTICE） | 核实权重协议是否与代码协议分离 |
| **GPL-2.0-only** | **不兼容 GPLv3** | 不兼容闭源/MIT | 若推荐直接链接代码则判 `High` |
| **GPL-3.0 / AGPL-3.0** | GPLv3 同源兼容；AGPLv3 需警惕网络服务触发源码公开义务 | **强传染性，不兼容闭源/MIT**；仅允许独立进程通信/用户自装（仍需法务复核） | 若推荐内嵌/链接进核心 Swift 包，必须标注传染风险并提出 Sidecar 隔离 |
| **CC-BY-NC / NC 非商用权重 / Research-only / 自定义受限协议** | 代码可开源，但**权重/模型不可打包进商用产品或变现分发** | **红线禁止内嵌或商用** | 核实模型权重（如某些 TTS/Omni 权重）是否含 `NC`、`CC-BY-NC-4.0` 或仅限研究声明；遗漏者判 `High` |
| **商业 SDK（如 Porcupine AccessKey、Live2D Cubism SDK 专有协议）** | 不能将专有 SDK 源码混入 GPLv3 仓库 | 需独立商业授权、按活跃/分发量付费或仅限特定规模免费 | 核实免费额度、归属与闭源/开源分发限制 |

### 1.6 WeChat / WeCom 封号、SIP、企业 DLP 与隐私合规红线

| 编号 | 红线条款 | 判定标准（Fail 条件） |
| --- | --- | --- |
| `RUB-CMP-01` | **WeChat 3.x vs 4.x 现实与反粉饰** | 必须基于 2025–2026 真实状态区分 macOS 微信 3.x（旧数据库/工具）与 4.x（架构重构、路径与加密变更）；严禁宣称某旧工具“开箱即用支持 4.x”而未经 `search_web` 核实 |
| `RUB-CMP-02` | **SIP 关闭 / 重签名 / 动态注入红线** | 凡涉及关闭 macOS SIP、`lldb`/内存扫密钥、对 `/Applications/WeChat.app` 重签名或 dylib Hook/注入的方案，**必须**显式标注：封号风险、破坏系统完整性、微信热更新失效、EDR/杀软告警及违反微信用户协议；**不得**作为默认推荐路径 |
| `RUB-CMP-03` | **WeCom（企业微信）企业 DLP 与法律合规** | 企业微信数据归属企业而非个人员工；未经企业管理员审批的本地数据库解密、批量导出或送入外部云端模型，直接触犯企业 DLP、保密协议（NDA）与职务信息合规红线（甚至涉民事/刑事风险）；只能默认推荐官方合规路径或明确告知需企业授权 |
| `RUB-CMP-04` | **第三方通信记录隐私保护** | 微信/企业微信/邮件含大量**第三方（联系人、同事、客户）个人信息**；将其向量化持久化、送入云端 LLM 或用于“赛博女友”情绪记忆必须默认 L0 阻断并提示知情/最小化原则 |
| `RUB-CMP-05` | **计算机操作（Computer Use）误操作与沙盒边界** | 宿主机直接执行 `CGEvent` 键鼠操作、未确认发消息/发邮件/删文件/付款/改系统设置属极端高危行为；必须区分 VM 沙盒（如 Lume）与宿主机执行，且强制 HITL 确认与全局急停 Kill Switch |

---

## 2. 评分分级定义

- **`High`（阻断/红线）**：存在事实错误（如把 CUDA-only 当 Mac 原生、过时工具宣称支持 4.x）、违反 Mac DevPilot 安全/0-TCC/`EgressGate` 契约、触发内存物理不可行、遗漏严重 GPL/NC/专有协议限制、或弱化封号/SIP/企业 DLP 合规风险。
- **`Med`（重要/需修订）**：缺少关键量化标签或延迟拆解漏项、跨报告接口/路径/存储格式不一致、未明确工程降级路径、项目活跃度或维护状态交代不清。
- **`Low`（优化/澄清）**：措辞不够精确、次要对比维度缺失、可补充更优备选或实施细节提示。

---

## 3. Round 2 红队审计结果

> **总评**：四份分报告整体证据纪律极强，绝大多数开源协议、活跃度、WeChat 4.x 加密参数与 Mac DevPilot 安全边界均经独立复核属实；但存在 **6 项 `High`、6 项 `Med`、3 项 `Low`** 级问题（集中在 `EgressGate` 现行硬契约、部分权重协议细节偏差、`16 KiB` Prompt 字节上限冲突、Audio I/O 归属与 Sidecar 0-TCC 边界、以及跨报告 `taintedByL0` / 桌宠通道 / 中文分词一致性）。

### 3.1 独立事实核查抽样日志（`search_web` + 仓库源码）

| 核查对象（出处） | 报告原声明 | 独立核查结论 | 状态 |
| --- | --- | --- | --- |
| `MiniCPM-o 4.5`（`01` §2） | 9B、Apache-2.0、MLX-4bit 社区权重 | 确认 `openbmb/MiniCPM-o-4_5` 代码与权重均为 **Apache-2.0**，`mlx-community/MiniCPM-o-4_5-4bit` 可用 | ✅ 属实 |
| `Qwen3-TTS`（`01` §3.4） | 0.6B/1.7B、Apache-2.0、双轨流式 `97ms`、`mlx-audio` | 确认 `QwenLM/Qwen3-TTS` 为 **Apache-2.0**，官方双轨流式首包延迟 `97ms`，社区 `mlx-audio` 量化版可用 | ✅ 属实 |
| `CosyVoice 3`（`01` §3.4） | `0.5B`、Apache-2.0、`150ms`、MLX 移植 | 确认 `Fun-CosyVoice3-0.5B-2512` 为 **Apache-2.0**，bi-streaming 目标 `150ms`，社区 `CosyVoice3-0.5B-MLX` 可用 | ✅ 属实 |
| `Smart-Turn v3`（`01` §3.1） | BSD-2-Clause、23 语种含中文、~8MB INT8 | 确认 `pipecat-ai/smart-turn` v3 为 **BSD-2-Clause**、23 语种含中文、CPU INT8 ONNX ~8MB (~12ms) | ✅ 属实 |
| `resemble-ai/chatterbox`（`01` §3.4） | MIT，转向归档/研究状态 | 确认 **MIT**；Resemble AI 停售商业 TTS 转做 deepfake 检测，仓库保留为 public archive | ✅ 属实 |
| `Fish Audio` 协议与定价（`01` §3.4/§6.2） | 社区受限协议；`s2.1-pro/s3-pro` `$15/1M UTF-8 bytes`、`drama-3` `$50` | 确认 **Fish Audio Community License v1.0**（年营收 `< $500k` 可商用，不可托管为第三方商用 API）；定价与 UTF-8 字节计费属实（含标点与 `[whisper]` 等标签） | ✅ 属实（需补标签计费警示） |
| `F5-TTS`（`01` §3.4） | 代码 MIT；预训练权重 CC-BY-NC-4.0 | 确认源于 Emilia 数据集 **CC-BY-NC-4.0** 传染至官方预训练权重 | ✅ 属实 |
| `Open-LLM-VTuber-Web`（`01` §4） | License 1.0 非商用限制 | 确认免费仅限非商用及 VTuber 内容创作，付费分发/嵌入商业产品须另签授权 | ✅ 属实 |
| `CoreAudio VPIO -10875`（`01` §5.1） | AirPods Spatial Audio 触发 `-10875` | 确认为已知 macOS CoreAudio 多声道/格式不匹配错误（`kAudioUnitErr_InvalidParameter`） | ✅ 属实 |
| `OpenAI Realtime` / `Gemini Live` / `DeepSeek V4.1 Flash` / `Claude Sonnet` 定价（`01` §6.2） | `$32/$64`（mini `$10/$20`）、`$3/$12`、`$0.30/$1.20`（off-peak 半价）、`$2/$10` | 逐项核实 2026 公开定价页，单价全部吻合 | ✅ 属实 |
| **`Qwen2.5-Omni-3B`（`01` §2）** | “3B 变体曾有限制协议” | 核实 `Qwen/Qwen2.5-Omni-3B` **现行即为 `Qwen Research License`（严格非商用）** | ⚠️ 需精确化 (`RT-002`) |
| **`IndexTTS-2`（`01` §3.4/§8）** | “非商用/受限 Bilibili 自定义权重协议（商用需书面授权）” | 核实**代码 Apache-2.0**；权重受 Bilibili Model Use License 约束，**允许中小商用，仅超 `1亿 MAU` 或 `10亿元年营收` 才需另申商业授权** | ❌ 偏差 (`RT-002`) |
| **`TEN-framework`（`01` §4）** | “Apache-2.0 + 附加条款（构建繁琐）” | 核实其附加条款**明确禁止在终端用户设备（End User devices）上托管 TEN Framework 及其衍生作品** | ⚠️ 遗漏关键红线 (`RT-002`) |
| **`EmbeddingGemma`（`02` §3.4）** | “需核实权重分发条款…~740M（纯文本子网更小）” | 核实 **v1 为 ~308M，v2 为 740M 多模态（纯文本编码器 ~270–300M），两者均为 `Apache-2.0` 允许商用** | ❌ 偏差 (`RT-004`) |
| `Qwen3-Embedding-0.6B`（`02` §3.4） | Apache-2.0、Q8_0 ~640MB / Q4_K_M ~396MB | 确认 Apache-2.0、596M 参数；Q8_0 文件 ~0.60GB，Q4_K_M 文件 ~0.35–0.40GB（**运行时 RAM 约 ~0.77GB 含开销**） | ✅ 属实（补运行时开销） |
| `openclaw` / `hermes-agent` / `CaviraOSS/LongMemory` / `zep` / `sqlite-vec`（`02` §1/§3） | ~397k MIT、~276k MIT、Apache-2.0、Zep CE 2025-04 停更、M1 Pro 100k 384d ~57–68ms | 逐项核实全部吻合 | ✅ 属实 |
| `Obsidian` CLI v1.12+（`03` §1.1） | 2026-02 发布 | 确认 v1.12.0（2026-02-10 EA）/ v1.12.4（2026-02-27 稳定版） | ✅ 属实 |
| `WeChat 4.x` / `chatlog` / `WeFlow`（`03` §3） | `xwechat_files/.../db_storage/`、SQLCipher 4 (`4096/256k/PBKDF2-SHA512/80B`)、`chatlog` 2025-10 删库、`WeFlow` CC BY-NC-SA 4.0 | 逐项核实全部吻合（腾讯 2025-10 批量合规下架含 `chatlog` 等约 30 个项目） | ✅ 属实 |
| `WeCom` 会话存档 2026 调价（`03` §4.1） | 2026-01-22 生效：400/900/1800 元/人/年 | 确认办公版 400 / 服务版 900 / 企业版 1800 元/人/年（起步 200 账号阶梯） | ✅ 属实 |
| `Brave Search API` 定价（`03` §5.1） | `$5/1000` 次，每月 `$5` 免费额度（需绑卡） | 逐项核实全部吻合 | ✅ 属实 |
| **`BlueMatthew/WechatExporter`（`03` §3.2）** | GPL-2.0 (or later) | 第三方合规库多登记为 `GPL-2.0-or-later`（兼容 GPLv3），但若遇 `GPL-2.0-only` 分支则与本仓 GPLv3 不兼容 | ⚠️ 需明确标注 (`RT-007`) |
| `trycua/cua` / `Peekaboo` / `macOS-use`→`ui-harness` / `OmniParser` / `chrome-devtools-mcp` / `SMAppService` / `VZError 6`（`04` §1/§2） | 核心 MIT+Spaces FSL-1.1-MIT；Peekaboo MIT macOS 15+/Swift 6.2+；`macOS-use` 已归档；`icon_detect_v3` MIT；`chrome-devtools-mcp` BSD-3-Clause；ad-hoc `SMAppService` 报 Launch Constraint；单机限 2 台 macOS VM | 逐项核实**全部 7 项属实** | ✅ 属实 |
| **仓库 `GatewayContracts.swift` & `LocalInferenceGuard.swift`（源码直读）** | `03` 指出 `origins != [.userLiteral]` 抛 `strictDataRequiresOnDevice`、`16 KiB` 上限 | 直读源码 `GatewayContracts.swift:407–414` 与 `LocalInferenceGuard.swift:52`，确认完全属实，且 `.strict` 即使走 `.onDevice` 也要求 `verifiedLocalModelID` + `forwardingDisabled` + 模型名不含 `:cloud` | ⚠️ `01`/`02`/`04` 已在 Round 2 修订对齐 (`RT-001`/`RT-005`) |

---

### 3.2 红队审计发现清单（`RT-001`–`RT-015`）

| 编号 | 等级 | 归属报告 | 违反条款 | 问题描述与核查证据 | 修复 / 澄清要求 |
| --- | --- | --- | --- | --- | --- |
| **`RT-001`** | **High** | `01` / `02` / `04` | `RUB-EGR-01` | **非 `.userLiteral` 上下文直过 `EgressGate` 与现行源码冲突**：`GatewayContracts.swift:407–414`（`enum GatewayConnectionPolicy` 始于 `:399`）硬性规定 `profile.trustClass != .onDevice && origins != [.userLiteral]` 直接抛 `strictDataRequiresOnDevice`；且 `.strict` 来源即使走 `.onDevice` 也要求 `evidence.verifiedLocalModelID == profile.modelID`、`forwardingDisabled == true`、`!modelID.contains(":cloud")`。`03` §0/§8 已正确识别，但 `01` §6.1、`02` §4.5、`04` §3.1 均默认 `SOUL.md` / `USER.md` / `MEMORY.md [L1]` / ASR 转写 / Cron 摘要可直接经 `EgressGate` 上云。 | 统一在报告中明确二选一方案（推荐：v1 个人记忆/连接器数据严锁 `L0`；若立项 `L1` 上云，必须修改 `GatewayConnectionPolicy` 增加带 `redactionProofDigest` + `ConfirmationArbiterStore` nonce 的 `.redactedSummary` / `.personaContract` 白名单），并补 `.onDevice` `verifiedLocalModelID` 核验要求。 |
| **`RT-002`** | **High** | `01` | §1.5 License | **3 项协议描述偏差/关键红线遗漏**：① `Qwen2.5-Omni-3B` 实为 `Qwen Research License`（严格非商用），不能含糊写“曾有限制”；② `IndexTTS-2` 代码 Apache-2.0、权重允许中小规模商用（仅超 `1亿 MAU` 或 `10亿元年营收` 须另申），原报告误判为“非商用/商用需书面授权”；③ `TEN-framework` 附加条款**明确禁止在终端用户设备（End User devices）上托管**，不仅只是“构建繁琐”。 | `@voice-companion` 修正 `01` §2 / §3.4 / §4 / §8 中三者的精确 License 结论与选型评级。 |
| **`RT-003`** | **High** | `01` / `04` | `RUB-TCC-01` / `RUB-HW-01` | **Audio I/O 归属与 Sidecar 0-TCC 冲突 + `LocalLLMRuntime` 单租约争抢未闭合**：`01` §9.2 把 `Pipecat + mlx-audio + sherpa-onnx` 全放进 Sidecar，未明确麦克风采集与 `VoiceProcessingIO` 是否在宿主机内；若由 Python Sidecar 持有麦克风，将打破 `04` §3.2“签名 Swift 宿主是唯一 TCC 持有者、Sidecar 永远 0-TCC”边界。此外 `01` §7.1 假设 24GB 档同时常驻 `LocalLLM 8B` + `Qwen3-TTS` + `SenseVoice`，但 `LocalLLMRuntime` 当前为 single-flight lease 且 `.warning` 内存压力会立即卸载 `llama-server`。 | 明确 **麦克风 + CoreAudio VPIO/AEC3 留在签名宿主，经 UDS 推 PCM 给 0-TCC Sidecar**；补设计宿主级 **Unified Memory Coordinator**（统一管理 `llama-server`、`mlx-audio`、`Embedding`、V3 `VLM` 的加载优先级与优雅降级，而非各自监听内存压力互踢）。 |
| **`RT-004`** | **High** | `02` | §1.5 / `RUB-HW-01` | **`EmbeddingGemma` 参数量与开源协议偏差 + `Qwen3-Embedding` 运行时 RAM 偏低估算**：`02` §3.4 误将 `EmbeddingGemma` 标注为“需核实非商业/自定义许可限制，~740M”。核实结果为 **v1 ~308M / v2 740M 多模态（纯文本编码器 ~270–300M），两者均已按 `Apache-2.0` 开源可商用**。同时 `Qwen3-Embedding-0.6B Q4_K_M` 权重文件虽约 `0.35–0.40 GB`，但含推理上下文实际 RAM 约 **`~0.77 GB`** `[实测基线]`，应在 16GB 档预算中如实计入。 | `@memory-soul` 修正 `02` §3.4 表格与推荐口径，区分 v1/v2 参数量并补齐运行时 RAM 开销。 |
| **`RT-005`** | **High** | `02` | `RUB-EGR-03` | **`16k ctx` 上下文预算撞破 `LocalInferenceGuard` `16 KiB` 硬上限**：`LocalInferenceGuard.swift:52` 硬限 `maxPromptBytes = 16,384` UTF-8 bytes（`system + user`）。`02` §4.3 设计的 `16k ctx` 活跃输入为 `11,500 tokens`（中文通常 `1 token ≈ 4.5–6 UTF-8 bytes`，估算高达 **`20–35 KiB`** `[推导估算]`），甚至 `8k ctx` 满载 `5,500 tokens` 中文也会触发 `.promptTooLarge`！ | `@memory-soul` 在 `02` §4.3 增加 UTF-8 字节上限核对列（明确 `16 KiB` 仅容中文约 `3,500–5,500 tokens` `[推导估算]`），并明确 v1 严守 `16 KiB`（压 Working Memory）或单设仅 `.onDevice` 可用的 `CompanionLocalPromptLimits`（严禁放宽 `.clipboardFiltered`/`.fileSearch`）。 |
| **`RT-006`** | **High** | `01` | `RUB-EGR-06` | **云端 TTS / `Realtime API` 未纳入 `L0` 禁出站红线 + 中文 UTF-8 标签计费警示缺失**：`01` §6.1/§6.2 引入可选 `Fish Audio` 云端 TTS 与 `Gemini Live / OpenAI Realtime`，但未显式写明**把 `L0` 记忆/私密回答文本送往云端 TTS 朗读同样构成出站泄密**（由 `04` §5.3 率先指出）；且 `Fish Audio` 按 UTF-8 字节计费（情绪指令标签 `[whisper]`/`[laugh]`、换行标点均计费，中文同信息量约英文 2–3 倍）。 | `@voice-companion` 在 `01` §6.1/§6.2 明确：`L0` 内容及 `taintedByL0 == true` 会话**硬禁走云端 TTS 与云端 `Realtime API`**，并补充标签字节计费提示。 |
| **`RT-007`** | **Med** | `03` | §1.5 License | **`WechatExporter` GPL-2.0 版本子句风险**：`03` §3.2 仅笼统写 `GPL-2.0 (or later)` 与“不宜静态集成”。因本仓为 **GPLv3**，`GPL-2.0-only` 与 GPLv3 **不兼容**，`GPL-2.0-or-later` 才兼容。 | `@data-connectors` 明确写死“仅作格式参考、严禁内嵌任何源码；若未来外部调用需核查目标 release 具体 `only` vs `or-later` 条款”。 |
| **`RT-008`** | **Med** | `04` | `RUB-SEC-03` / `RUB-SEC-05` | **UDS 二进制帧扩展与 `LaunchAuthorizationBroker` 复用边界含糊**：`mcp-bridge.md` 现行 `ManagedSocketListener` 仅支持 **1 MiB NDJSON 按行解析**，不支持二进制 PCM/截图帧；且 `04` §3.2 架构图画 `Broker -.->|"一次性授权令牌"| UDS`，但 `tmux-authorization.md` 的 `LaunchAuthorizationBroker` 是面向 `DevPilotRunner` 设计的内存核心，未定义 Sidecar 握手协议如何与 `LOCAL_PEERPID` 绑定。 | `@agent-automation` 明确将控制面（`1 MiB` NDJSON）与数据面（独立长度前缀二进制帧或独立 socket）分离设计，并定义最小 `SidecarHandshake`（nonce + spawn PID 代际验证，不篡改 `DevPilotRunner` 现有契约）。 |
| **`RT-009`** | **Med** | `02` / `03` / `01` | `RUB-EGR-06` | **防外带锁粒度不一致（会话级 vs 单回合级）**：`02` §4.5 采用会话级 `taintedByL0 = true`；`03` §5.2 仅设计“单回合内读 L0 禁用联网搜索”，若下一回合 Working Memory 仍存着上回合 L0 片段，仍可能被 Indirect Prompt Injection 借搜索 URL 参数外带。 | 统一升级为 **会话级 `taintedByL0` 污点锁**（直至用户显式开启剥离 L0 的干净云端分支或清空 Working Memory）；同时在 `EgressGate` 层拦截 `tainted` 会话的联网搜索与外部云端路由。 |
| **`RT-010`** | **Med** | `01` | `RUB-HW-03` | **TTFA 延迟账本低估跨境网络 RTT 与 `Smart-Turn` 误判尾延迟**：`01` §7.2 混合级联（DeepSeek Flash `260/600 ms`）与云端原生（Gemini/OpenAI `490/1,110 ms`）偏乐观，对中国大陆用户跨境访问海外云端 API 通常附加 `150–400 ms` RTT `[推导估算]`；且 `Smart-Turn v3` 若在句中停顿误判未完，会再增加 `500–800 ms` 静默等待。 | `@voice-companion` 在 `01` §7.2 加注国内/跨境网络分场景 RTT 附加项与 `Smart-Turn` 误判尾延迟区间。 |
| **`RT-011`** | **Med** | `01` / `04` | `RUB-TCC-02` / `RUB-TCC-04` | **高频语音状态与 `radar.v1.json` 混用风险 + 字幕气泡路线分叉**：`04` §3.4.3 提议通过 `radar.v1.json` 兼容通道同步伴侣状态，并提议在 `DevPilotPetKit` 内加说话状态属性却遗漏 `01` §5.2 的独立 **`CompanionSubtitleOverlay`**。注意 `radar.v1.json` 是面向外部多 Agent 监控的低频磁盘文件（`0o600`、TTL 1–300s），**绝不适合高频嘴型/振幅同步**。 | `@agent-automation` 明确：高频说话/情绪/音量振幅仅走内存态 `PetCompanionBridge` 可选回调（严禁高频写 `radar.v1.json`）；动态语音字幕走 App 层独立 `CompanionSubtitleOverlay`（保护 `PetBubbleCatalog` 编译期模板不变量）。 |
| **`RT-012`** | **Med** | `02` / `03` | `RUB-CMP-04` | **夜间 Reflection 自动晋升缺第三方来源黑名单**：`02` §4.1 从当日日志提取事实生成 `MEMORY.md`/`USER.md` 提案，未在流程图中硬性阻断 `wechat`/`wecom`/`email`/`untrusted_external` 来源，存在将第三方聊天隐私或企业保密片段固化进长期画像的风险。 | `@memory-soul` 在 `02` §4.1 及 `AGENTS.md` 模板中硬加：`source_kind IN ('wechat','wecom','email','untrusted_external')` **禁止自动晋升至 `USER.md`/`MEMORY.md`**。 |
| **`RT-013`** | **Low** | `02` / `04` | 架构一致性 | **数据目录树与 `HEARTBEAT.md` / `schedules.json` 真相源未文档化对齐**：`02` 用 `companion/`，`04` 用 `companion/schedules.json` 与 `companion/ipc/`，未与既有 `userData/`、`Pets/`、`AgentStatus/` 列出统一顶层树，且 `HEARTBEAT.md` 与 `schedules.json` 分工需固化。 | 明确 `schedules.json` 为精确 Cron/提醒/`approvedManifestDigest` 单一真相源，`HEARTBEAT.md` 仅存自然语言关怀策略与检查偏好，禁止反向解析覆盖。 |
| **`RT-014`** | **Low** | `03` / `02` | 复用一致性 | **中文 FTS5 分词方案重复设计**：`03` §1.3 将 Obsidian 分词列为 `trigram` 或 `ICU/jieba` 待拍板；`02` §3.3 已选定零第三方依赖的 **Apple 原生 `NaturalLanguage.NLTokenizer(unit: .word)` 预分词 + FTS5 `unicode61`**（辅以短词 `LIKE`/`trigram` 兜底）。 | `@data-connectors` 对齐复用 `02` 的 `NLTokenizer` 预分词方案。 |
| **`RT-015`** | **Low** | `04` / `03` | `ui-design-system.md` | **QuickCommand 新前缀汇总核验 & 760px 窄宽验收缺失**：合计新增 4 个前缀（`/ask `、`/do `、`/cron `、`/web `），均须默认 feature flag OFF 并验证与 `/wf `、`/tool `、`@bot `、`/svc `、`/port `、`find `、`/win` 零冲突；`04` §3.4 建议补齐 `760px` 无截断检查与 4 主题对比度回归要求（对齐 `local-llm-and-organizer.md` §2）。 | 在 `04` §3.4 补全统一前缀表与 `760px` 验收项。 |

---

### 3.3 跨报告接口与契约冲突矩阵（全量回应 #8 / #9 / #10 / #11）

| 接口主题 | 涉及报告 | 冲突 / 分歧点 | `verifier` 裁决建议（供 Round 2/3 收敛） |
| --- | --- | --- | --- |
| **1. `EgressGate` 扩展、`L0/L1/L2` 与 `taintedByL0`** | `01` #11、`02` #10、`03` #8、`04` #9 | 现行 `GatewayContracts.swift:382` 硬拒非 `.userLiteral` 出站；`03` 用单回合熔断，`02` 用会话级 `taintedByL0`；`01` 漏标云端 TTS 出站；`04` 提议统一出站信封。 | **统一抽象 `EgressEnvelope`**（含 `origin: ActionOrigin`、`privacyTier: L0\|L1\|L2`、`sourceConnectorID?`、`redactionProofDigest?`），把 **LLM、Realtime API、联网搜索、云端 TTS、Cron 通知、L1–L3 工具参数**全部纳入同一道 `EgressGate`；污点锁统一采用 **会话级 `taintedByL0`**。v1 默认个人数据/记忆全 `L0`；`L1 .redactedSummary` 须单独立项经安全评审与 `ConfirmationArbiterStore` 确认后才放开。 |
| **2. `LocalInferenceGuard` `16 KiB` 上限与多源召回预算** | `02` #10、`03` #8 | `02` 的 `16k ctx` 预算（~20–35 KiB 中文）撞破 `16 KiB`；`03` 询问多源召回每源条数与截断预算、`isUntrustedExternal` 标记。 | **不放宽 `.clipboardFiltered` / `.fileSearch` 的 `16 KiB` 边界**。MVP/V1 严守 `16 KiB`（中文 ~3.5k–5.5k tokens）：建议每连接器最多召回 Top-3 条、单条摘要 `<= 1,000` UTF-8 bytes，统一包裹 `<untrusted_data source="..." origin="...">` 隔离标签并先过 `GatewayTextSanitizer`。确需 `16k ctx` 本机长对话时，另设仅 `.onDevice` 且通过 `verifiedLocalModelID` 校验的 `CompanionLocalPromptLimits`。 |
| **3. 统一内存仲裁 & `VoiceProcessingIO` 归属** | `01` #11、`04` #9、`02` #10 | `LocalLLMRuntime` 为单租约；`01` 未明确 Audio I/O 放宿主还是 Sidecar；`04` 要求 Sidecar 0-TCC。 | **采纳 `04` 方案**：麦克风 + CoreAudio `VPIO`/AEC3 留在签名 `MacDevPilot.app` 宿主，经独立二进制 PCM 通道（UDS）推给 **0-TCC Sidecar**；在宿主引入 `LocalComputeArbiter`（内存预算优先级：`前台语音 TTS/ASR > 前台 LLM > 后台 Embedding > 夜间 Reflection > V3 VLM`），按档位决定常驻/懒加载策略。 |
| **4. `CompanionTurnEvent` 与 `CompanionMoodSnapshot` + 语音延迟预算** | `01` #11、`02` #10 | `01` 需传递 `userEmotion`、`spokenTextTruncated`、`voiceMode`；`02` 需输出 `<150 tokens` `CompanionMoodSnapshot` 并问首句记忆延迟预算。 | **双方字段合并为一收一发契约**：① 入库 `CompanionTurnEvent { turnID, mode, userEmotion, assistantEmotion, spokenTextTruncated, voiceMode, privacyTier, taintedByL0 }`；② 注入 `CompanionMoodSnapshot { mode, warmth, tone, moodEMA, openLoopHint }`（`<150 tokens`）。首句记忆检索延迟硬预算：**冷启动仅走 FTS5 `<5 ms` + 冻结快照；热模型混合检索 `<=50 ms`**（超时即降级 FTS5）。 |
| **5. `HEARTBEAT.md` vs `schedules.json` 与夜间 Reflection 窗口** | `02` #10、`04` #9、`01` #11 | 两者都描述定时关怀与免打扰规则，需明确单一真相源。 | **`schedules.json` 为精确 Cron / 一次性提醒 / `approvedManifestDigest` 单一真相源**，`HEARTBEAT.md` 仅存自然语言关怀节奏与偏好说明；夜间 Reflection（`02:00–05:00` 接电空闲 + 非低电量 + 无会议）统一挂入应用内 Swift 调度器，执行前后调用 `LocalLLMRuntime` 租约申请/释放。 |
| **6. 桌宠联动通道与动态字幕气泡** | `01` #11、`04` #9、`03` #8 | `04` 误提 `radar.v1.json` 同步伴侣状态；`01` 提议独立 `CompanionSubtitleOverlay`；`03` 需对齐 `L0/L1/L2` 与 `CompanionInbox/` 徽章。 | 高频状态/口型振幅仅走内存 `PetCompanionBridge` 可选回调（**禁写 `radar.v1.json`**）；动态语音字幕放 App 层独立 `CompanionSubtitleOverlay`；`DevPilotPetKit` 继续 0-TCC/零依赖/编译期气泡模板；写 `CompanionInbox/`、`L0→L1` 预览与 R2 确认统一走单槽 `ConfirmationArbiterStore`。 |
| **7. `L0` 第三方通信禁自动晋升与 `ActionOrigin` 枚举** | `02` #10、`03` #8 | 微信/企微/邮件若进夜间 Reflection 会污染 `MEMORY.md`；需统一新增 `ActionOrigin` 枚举名。 | 统一新增 `.obsidianNote`、`.emailMessage`、`.wechatExport`、`.wecomManualSnippet`、`.webSearchResult`、`.companionMemoryL0`、`（可选）.redactedSummary(sourceDigest:)`；且 `wechat`/`wecom`/`email`/`untrusted_external` **硬禁夜间自动晋升至 `USER.md`/`MEMORY.md`**。 |
| **8. 统一中文 FTS5 分词与 QuickCommand 前缀** | `02` #10、`03` #8、`04` #9 | `03` 待拍板 trigram/jieba，`02` 已定 `NLTokenizer`；新前缀分散在 `/ask `、`/do `、`/cron `、`/web `。 | 统一复用 Apple 原生 `NaturalLanguage.NLTokenizer(unit: .word)` + FTS5 `unicode61`；新前缀统一默认 feature flag OFF，由 `PanelRouter` 统一登记并校验无冲突。 |

---

### 3.4 Top 5 核心架构权衡（Tradeoffs）

1. **【Tradeoff 1】全本机零泄密级联 vs 混合云端高智商/低内存占用**
   - **取舍**：16GB Apple Silicon 机器强行全本机并发（LLM + ASR + TTS + Embedding）极易触发 Metal 内存压力与 3–5s P95 延迟抖动；混合级联（本机 ASR/TTS + 云端 `DeepSeek Flash` `$1–3/月`）体验最佳但要求严密出站防火墙。
   - **推荐**：**16GB 档默认“混合轻装” + `L0` 自动回退本机小模型；24GB/32GB+ 档解锁甜点全本机级联**。
2. **【Tradeoff 2】`L1 Redacted Summary` 实用性 vs `EgressGate` 绝对 fail-closed 简洁性**
   - **取舍**：若保持 `GatewayContracts.swift` 现行 `origins != [.userLiteral]` 硬拒，个人知识库/邮件/记忆摘要将完全无法借助云端强模型；若开放 `L1` 则必须维护脱敏器 + `redactionProofDigest` + 人工确认门 + `taintedByL0` 污点追踪，攻击面与复杂度上升。
   - **推荐**：**MVP/V1 严守 `L0` 全本机（零例外），V2 待安全评审完备后再以“显式单次预览确认”模式试点开放 `.redactedSummary`**。
3. **【Tradeoff 3】确定性 L1/L2 工具操控 vs L3 视觉 Computer Use 通用性**
   - **取舍**：L3（`ScreenCaptureKit` + VLM + `CGEvent`）能操作任意自绘 GUI，但面临 macOS 15+ 每月复核弹窗、多屏坐标漂移、1.5–8s/步延迟、32GB+ 内存需求及误操作风险。
   - **推荐**：**严格贯彻 L1 → L2 → L3 降级**；把 L3 推迟至 V3，且高危探索任务优先塞进 `lume` macOS VM（单机 `<= 2` 台）沙盒运行。
4. **【Tradeoff 4】Markdown-First 透明可控灵魂 vs 重型图数据库多跳推理**
   - **取舍**：Neo4j/FalkorDB/Graphiti 时序图查询能力更强，但引入 Docker/常驻 0.5–2GB RAM 且用户难以人工查看纠错。
   - **推荐**：**6 份 `0o600` Markdown 真值源 + 单文件 `SQLite (FTS5 + sqlite-vec + 双时间 Entity-Relation 表)`**——透明、可编辑、可快照、可彻底级联遗忘，零额外守护进程。
5. **【Tradeoff 5】个人数据“全量了解我” vs 封号/SIP/企业 DLP 合规底线**
   - **取舍**：WeChat 4.x 内存取钥/重签名与 WeCom 逆向能换来自动化同步，但伴随永久封号、破坏 SIP、微信更新即崩、企业 DLP 追责与 `chatlog`/`PyWxDump` 式关停下架风险。
   - **推荐**：**WeChat 仅内置 Tier A（主动导出/备份导入），WeCom 严禁逆向仅走人工复制 L0 或企业授权官方 API，坚决对 Tier C 说“不”**。

---

### 3.5 待用户拍板决策清单草稿

| 序号 | 决策事项 | 可选路径 | 审计默认建议 |
| --- | --- | --- | --- |
| **D1** | **默认硬件档位与云端预算** | A. 全本机优先（门槛 24GB+）；B. 16GB 混合级联（本机 ASR/TTS + DeepSeek Flash `~$1–3/月`）；C. 开启可选 Gemini Live/OpenAI Realtime（需设月度硬帽） | **选 B**（同时支持 A 给高配机，C 默认关） |
| **D2** | **`EgressGate` 是否立项 `.redactedSummary` (L1 上云)** | A. v1 保持 100% 个人数据/记忆 `L0` 仅本机；B. 立项开放带 `redactionProofDigest` + 人工点击预览确认的 L1 通道 | **MVP/V1 选 A，V2 评审后试点 B** |
| **D3** | **WeChat Tier B（BYOK 离线解密导入）是否保留** | A. 彻底仅做 Tier A（零 SQLCipher 解密入口，最高合规）；B. 仅提供 BYOK 离线只读导入（不含任何取钥逻辑） | **默认选 A**（除非个人自用工具仓且通过法务评估） |
| **D4** | **联网搜索默认后端** | A. Brave Search API（每月 `$5` 免费额度，需绑卡）；B. Exa Starter（每月 `$10` 免费额度，免绑卡）；C. Colima 本地 SearXNG（AGPL-3.0 独立容器，隐私最高但需维护反爬） | **选 B 或 A 为默认，C 为开发者可选** |
| **D5** | **正式 Apple Developer ID 签名排期** | 决定是否解锁持久化 Keychain（`EXP-01`）、稳定 TCC（避免重签弹窗死循环）及 V2 `SMAppService.agent` 唤醒器 | **V1→V2 前建议完成正式签名** |
| **D6** | **全局急停热键 & 免打扰/主动关怀上限** | 急停热键（拟 `⌃⌥⌘.`）；静默时段（拟 `23:30–08:30`）；每日非预设主动关怀上限（拟 `<= 2–3` 次）；R2 确认超时（拟 `60s`） | **待用户按个人作息与按键习惯确认** |
| **D7** | **分发协议与商业化边界** | 本仓现为 **GPLv3**；若未来有闭源商业化/App Store 计划，需确认是否剥离 GPL 依赖与杜绝 `FSL-1.1-MIT` / `AGPL-3.0` / `CC-BY-NC` / `Qwen Research License` / `TEN` 终端禁用条款组件 | **立项前锁定协议策略** |
| **D8** | **V2 化身路线** | A. 持续深化像素桌宠（极低资源、100% 自有）；B. 可选 VRM 3D（`three-vrm`，MIT）；C. Live2D（专有 Cubism SDK 发行条款） | **MVP/V1 选 A，V2 可选 B（暂缓 C）** |

---

### 3.6 Round 2 修订复核与 Round 3 `README.md` 最终核查

| 报告 | 对应关闭消息 | 已闭环发现编号 | 备注 |
| --- | --- | --- | --- |
| `01-voice-and-companion.md` | `#16` (`voice-companion`) | `RT-001`、`RT-002`、`RT-003`、`RT-006`、`RT-010` | 另补 `Fish Speech Community License v1.0` (`<$500k`)；行号以精确源码为准 |
| `02-memory-soul-and-persona.md` | `#17` (`memory-soul`) | `RT-001`、`RT-004`、`RT-005`、`RT-009`、`RT-012`、`RT-013` | 已区分 `16 KiB` 轨道 A 与 `.onDevice` 轨道 B，冻结 `CompanionTurnEvent`/`CompanionMoodSnapshot` |
| `03-personal-data-connectors.md` | `#14` (`data-connectors`) | `RT-001`、`RT-006`、`RT-007`、`RT-009`、`RT-012`、`RT-014`、`RT-015` | 已升级会话级 `taintedByL0` 并复用 Apple `NLTokenizer` |
| `04-computer-use-cron-and-integration.md` | `#15` (`agent-automation`) | `RT-001`、`RT-003`、`RT-008`、`RT-011`、`RT-013`、`RT-015` | 已拆分 `control.sock`/`data.sock`、新增 `LocalComputeArbiter` 与独立 `SidecarHandshake`，撤回 `radar.v1.json` 高频写入 |
| `README.md`（总纲） | `#19` (`agent-automation`) | **全部 `RT-001`–`RT-015` 已收敛** | **PASS（附微调注记）**：9 章完备、Mermaid 语法合法、算术与相对链接无误、License/0-TCC/合规红线一致；仅发现 2 处 1–2 行偏移微瑕——`GatewayContracts.swift` 两条硬限实为 **`:407–414`**（`enum` 始于 `:399`），`LocalInferenceGuard.swift` `maxPromptBytes`/`maxScanBytes` 实为 **`:52–53`**（`enum` 始于 `:51`），不影响任何技术结论。 |

