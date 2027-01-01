# 个人数据接入、本地/联网搜索与隐私出站防火墙调研报告

> **角色**：`data-connectors`（Pattern 09 蜂群 Round 1）
> **目标**：评估 macOS（重点覆盖 Apple Silicon / arm64、macOS 14+ 及 Sequoia/Tahoe TCC 约束）下 5 大个人数据源与搜索能力的真实技术可行性、开源生态、TCC 权限与合规风险，并基于 Mac DevPilot 现有安全基座设计统一的本地 `DataConnector` / MCP 抽象与 **L0 / L1 / L2** 隐私分级出站防火墙。
> **证据标注约定**：`[实测基线]`（取自仓库源码/Spec 契约或已公开核实规格）、`[推导估算]`（基于规格参数推算的量级/成本）、`[待业务拍板]`（涉及预算、合规边界、默认等级或产品取舍的待决项）。所有开源项目均给出核实后的 GitHub URL、开源协议（License）、macOS Apple Silicon 兼容性与风险。

---

## 0. 与 Mac DevPilot 现有安全基座的对齐

经核查仓库 `.trellis/spec/mac-devpilot/native/`（`index.md`、`alfred-assistant.md`、`local-llm-and-organizer.md`、`mcp-bridge.md`、`contracts.md`）及核心源码 `GatewayContracts.swift`、`LocalInferenceGuard.swift`，Mac DevPilot 已具备一套强 fail-closed 安全基座，新增连接器**必须复用而非绕过**：

| 现有组件 | 已核实核心契约与限制 | `[实测基线]` 来源 | 对个人数据接入的直接约束 |
| --- | --- | --- | --- |
| `FileSearch` / `FileSearchMonitor` / `FileSearchPreferencesStore` | `openat + O_NOFOLLOW` 逐段校验与 `fstat`；仅允许 `/var`→`/private/var`、`/tmp`→`/private/tmp` 词法别名，禁止对用户输入调用 `realpath()`；拒绝系统根目录、整个 `~`、跨卷/远程卷、符号链接、硬链接（`nlink != 1`）、可执行文件、App 包及敏感排除清单（`~/.ssh`、`~/.aws`、`~/Library/Keychains`、`.env*`、`*.pem`、`*.key`、`*.p12`、`id_rsa*`、`.npmrc`、`.netrc`）；`devpilot.fileSearch.roots.v1` 仅存 `{id, normalizedPath, identitySnapshot}`（重启校验 `device`/`inode`/`owner`）；增量变更队列上限 `128` 路径；自定义扩展名上限 `32` 个（`1–32` UTF-8 字节）；P95 查询目标 `300 ms`、增量刷新 `100 ms` | `alfred-assistant.md` | Obsidian 直读 Vault 与本地文件搜索应直接复用这套 descriptor 校验、`FSEvents` 监控与身份快照机制；**严禁**要求整盘或整 `~` 目录授权 |
| `ClipboardSecretScanner` | `maximumScanBytes = 64 KiB`；`EXP-03` 基准 recall `1.0000`、FP `0.0000`、耗时 `< 100 ms` | `LocalInferenceGuard.swift`、`alfred-assistant.md` | 所有连接器读出内容在入推理、入 MCP、出网前必须全字段扫描；错误信息严禁泄漏命中原文或内部 `rule.rawValue` |
| `ActionOrigin` | 已核实 `.userLiteral`、`.fileSearch`（`localOnly = true`）、`.clipboardFiltered`（严格/本地受限）；含 `.sensitiveClass == .strict` 属性 | `GatewayContracts.swift`、`LocalInferenceGuard.swift` | 个人数据源需扩展显式来源枚举（**拟新增**，不得伪装成 `.userLiteral`） |
| `EgressGate` & `GatewayConnectionPolicy` | 单飞（single-flight）租约，`acquire` → `consume`（nonce + SHA-256 `bodyDigest` 双检）→ `release`；请求体上限 `16 KiB`（`maxRequestBytes = 16 * 1_024`）、SSE 帧 `64 KiB`、响应上限 `16 MiB`、事件 `4_096`、会话 `20` 轮、空闲 `30s`/会话 `120s`；**关键限制（`GatewayContracts.swift:382–389`）**：① 当前 `profile.trustClass != .onDevice && origins != [.userLiteral]` 直接抛 `strictDataRequiresOnDevice`；② `.strict` 来源即使走 `.onDevice` 也必须同时满足 `evidence.verifiedLocalModelID == profile.modelID`、`forwardingDisabled == true` 且 `!profile.modelID.lowercased().contains(":cloud")` | `GatewayContracts.swift` | 现行策略等价于“非 `.userLiteral` 一律 L0”。要落地 **L1 Redacted Summary**，必须由安全评审批准显式的脱敏出站证明机制，绝不可把连接器数据伪标为 `.userLiteral`；同时云端 TTS 与 `Realtime API` 也必须受同一套 `EgressEnvelope` 约束（`RT-001`/`RT-006`） |
| `LocalInferenceGuard` | 拒绝空输入、空 origins、`\0` 字节；扫描上限 `64 KiB`、Prompt 上限 `16 KiB`；先扫密钥后组装 Prompt；`.fileSearch`/`.clipboardFiltered`/`.strict` 仅放行 `.onDevice`；输出经 `GatewayTextSanitizer.sanitize(_:)` 净化并剥离 `\0` | `LocalInferenceGuard.swift` | L0/L1 本地摘要推理、MCP 文本输出与防提示词注入清洗应统一走该管道 |
| `ClipboardMCPServer` / `ClipboardMCPEngine` / `ClipboardMCPAccessPolicy` | 默认关闭（`mcpEnabled = false`）；`0o700` 目录 + `0o600` `AF_UNIX` socket（`sun_path < 104` UTF-8 字节）；`getpeereid` + `LOCAL_PEERPID` 校验；最多 `8` 并发客户端；NDJSON 单行上限 `1 MiB`；无 `allowSensitive` 旁路；封禁列表预过滤（先过滤再计数，上限 `100` 项）；`get_item` 对不存在/屏蔽/含密项统一返回 `"Item not found"` 防存在性预言机 | `mcp-bridge.md` | 新 Data Connector MCP Bridge 必须沿用同级 UDS 传输安全、预过滤计数、无存在性预言机及默认关闭策略 |
| `ConfirmationArbiterStore` | 全局单槽确认仲裁，`400 ms` 冷却，破坏性或信任变更动作必须按钮确认（禁止 Return 确认） | `contracts.md` §11 | 连接器写入（如 Obsidian `CompanionInbox/`）、L0→L1/L2 覆写、邮件发送/外发搜索确认统一接入单槽仲裁 |

---

## 1. Obsidian 知识库接入

### 1.1 方案对比

| 维度 | 方案 A：直读本地 Vault（`FSEvents` + descriptor 校验 + Markdown/wikilink/frontmatter + FTS5/向量） | 方案 B：Obsidian Local REST API / 社区 REST MCP | 方案 C：Obsidian 官方 CLI（v1.12+，2026-02 发布） | 方案 D：独立文件系统 MCP（如 `bitbonsai/mcpvault`） |
| --- | --- | --- | --- | --- |
| **是否依赖 Obsidian 启动** | **否**（离线/后台可用） | 是（依赖桌面端与插件运行） | 是（需 Obsidian 开启并启用 `Settings → General/CLI`） | **否** |
| **性能与增量索引** | 极快；复用 `FileSearchMonitor` + SQLite FTS5，万级笔记毫秒级检索 `[推导估算]` | 受 HTTP 往返与插件主线程限制 | 适合命令触发与单笔记操作，不适合批量建库 | 轻量，但无内建向量与统一安全策略 |
| **语法保真度** | 需自建/引入 YAML frontmatter、`[[wikilink]]`、`![[embed]]`、`#tag` 解析器 | **高**（复用 Obsidian 内部索引、Dataview/标题块 Patch） | **高**（官方原生交互：搜索、读写、追加、执行命令） | 中高（AST 感知 frontmatter 保留） |
| **TCC 权限** | **低**（用户通过系统目录选择器显式授权单个 Vault 目录，不申请 FDA） | 无额外 TCC，但需本地 HTTPS/HTTP API Key 与证书管理 | 无额外 TCC，依赖 PATH 注册的 `obsidian` 命令 | 与 A 相同，仅授权 Vault 目录 |
| **安全/隐私面** | 最高（无监听端口、复用 `O_NOFOLLOW`/敏感文件排除/硬链接拒绝） | 新增本地端口与长期 API Key 暴露面 | 存在任意命令触发面，必须严格白名单子命令 | 依赖外部 Node/npm 供应链，需独立审计 |

### 1.2 开源生态核实

| 项目 | GitHub URL | License | macOS Apple Silicon 兼容性与维护状态 | 风险评估 |
| --- | --- | --- | --- | --- |
| `coddingtonbear/obsidian-local-rest-api` | https://github.com/coddingtonbear/obsidian-local-rest-api | **MIT** | Obsidian 插件（JS/TS），Apple Silicon 原生兼容；社区生态基石 | 本地端口 + API Key 权限过宽（默认可全量 CRUD 与触发命令），须限制为只读或作用域令牌 |
| `MarkusPfundstein/mcp-obsidian` | https://github.com/MarkusPfundstein/mcp-obsidian | **MIT** | Python（`uvx` 分发），Apple Silicon 兼容；依赖 Local REST API | 需 Obsidian 常驻；非只读工具若直接暴露给 Agent 有误改风险 |
| `cyanheads/obsidian-mcp-server` | https://github.com/cyanheads/obsidian-mcp-server | **Apache-2.0** | Node.js/TypeScript，Apple Silicon 兼容；依赖 Local REST API，支持 section/frontmatter patch | 同上，且需注意 Node 依赖供应链与默认读写边界 |
| `bitbonsai/mcpvault` | https://github.com/bitbonsai/mcpvault | **MIT** | 独立进程直读文件系统，Apple Silicon 兼容，无需 Obsidian 启动 | 不复用 Mac DevPilot 的 `openat + O_NOFOLLOW` 与 `ClipboardSecretScanner`，适合参考其 AST-aware frontmatter 策略而非直接照搬 |

### 1.3 推荐架构与读写安全边界

- **主路径（推荐）**：采用 **方案 A（Mac DevPilot 原生只读直读引擎）** 为核心，直接复用 `FileSearchMonitor` + `FileSearchIndex` 的 descriptor 校验链（禁止跟随 Vault 内 symlink、`nlink != 1` 拒绝、跳过 `.obsidian/plugins` / `.obsidian/workspace*` / `.git` / `.trash` 及 `.env*`、`*.pem`、`*.key` 等硬排除文件），在应用私有 `0o700` 目录建立 **SQLite FTS5** 索引；**中文分词统一复用 `02-memory-soul-and-persona.md` 选定的零依赖方案——Apple 原生 `NaturalLanguage.NLTokenizer(unit: .word)` 预分词 + FTS5 `unicode61`**（辅以短词 `LIKE` / `trigram` 兜底，`RT-014`）；**按需可选**接入 **方案 C（官方 CLI v1.12+）** 或 **方案 B（Local REST API）** 仅用于“在 Obsidian 中定位打开某条笔记 / 调用官方语义视图”。
- **向量检索（可选增强）**：仅当 Vault 笔记数超过阈值（如 `> 2_000` 篇 `[推导估算]`）且用户启用本地 Embedding 模型时开启；向量库同样保存在应用私有 `0o700` 目录，**严禁将 Vault 文本发送到外部 Embedding API**（默认 L0）。
- **读写安全边界（硬约束）**：
  1. **默认严格只读**（`readOnly = true`），所有现有目录无写权限。
  2. **可选收件箱写入**：若用户显式开启写入，仅允许在 Vault 下专用目录 **`CompanionInbox/`** 内创建新文件（**禁止覆盖/删除/修改既有笔记**），文件名前缀含时间戳与来源标识，路径经 `openat + O_NOFOLLOW` 校验。
  3. **写入前确认**：任何写入操作须经 `ConfirmationArbiterStore` 按钮确认（单槽、非 Return 键），并默认附带 YAML frontmatter `source: mac-devpilot-companion` 与 `review_status: pending`。
  4. **敏感笔记过滤**：支持 frontmatter 标记（如 `privacy: l0` / `private: true` / `#secret`）及 `ClipboardSecretScanner` 自动命中降级为不可出站且 MCP 默认不可见。

---

## 2. 邮件（Email）接入

### 2.1 方案对比

| 维度 | Apple Mail + **MailKit** | Apple Mail + **AppleScript** | Apple Mail + **`Envelope Index` SQLite** | **IMAP / JMAP / Gmail / Outlook OAuth 独立同步** |
| --- | --- | --- | --- | --- |
| **API / 机制** | 官方沙盒扩展（Compose / Action / Content Blocker / Security 四类） | AppleEvents 遍历邮箱与邮件 | 直读 `~/Library/Mail/V10/MailData/Envelope Index`（版本号随 macOS 变化）及 `.emlx` | 直接与邮件服务器交互（IMAP+TLS 993 / JMAP RFC 8620/8621 / Gmail API / Microsoft Graph） |
| **全量检索 / 索引能力** | **不可用**（官方仅把当前触发事件对应的单封邮件交给扩展，无法遍历/建索引） | **极慢**（千封级易超时阻塞 Mail.app，比直读 SQLite 慢约 1,000× `[实测基线]`，来自社区实测报道） | **极快**（WAL 模式只读可并发于运行中的 Mail.app；**严禁写入**，否则损坏索引触发数小时重建） | **快且可控**（支持增量 `UIDVALIDITY`/`CONDSTORE` 或 JMAP `changes`、本地私有 SQLite FTS5） |
| **macOS TCC / FDA 限制** | 最低（App Extension 沙盒） | 需要 **Automation**（`com.apple.mail`）权限 | 需要 **Full Disk Access (FDA)**（`kTCCServiceSystemPolicyAllFiles`）；Sequoia / Tahoe 持续收紧，裸 CLI 难以继承 FDA | **0-TCC**（无需 FDA、无需 Automation，完全在应用私有目录存储） |
| **安全与架构副作用** | 安全但功能不足 | 易卡死主线程且依赖 Mail.app 运行 | **高**：FDA 是一刀切全盘权限，会让宿主同时获得读取 Messages、Safari 历史、Time Machine 等敏感数据的能力，直接破坏 Mac DevPilot “最小 TCC”原则 | 最小权限原则友好；仅需在 Keychain 保管只读作用域 OAuth token 或 App Password |

### 2.2 开源 Email MCP 生态核实

| 项目 | GitHub URL | License | 协议 / 语言 | macOS Apple Silicon 兼容性与风险 |
| --- | --- | --- | --- | --- |
| `boutquin/mcp-server-email` | https://github.com/boutquin/mcp-server-email | **MIT** | Go；多账号 IMAP/SMTP（22 工具、连接池、限流） | 原生支持 arm64（Homebrew / Go / Releases）；风险：依赖 App Password 或 XOAUTH2；含发信/批量整理工具，须默认裁剪为只读工具集 |
| `jgalea/mailbox-mcp` | https://github.com/jgalea/mailbox-mcp | **MIT** | TypeScript / Node.js（零原生依赖）；Gmail API + IMAP/SMTP + JMAP | Apple Silicon 原生兼容；亮点：内置 **AES-256-GCM 凭据加密**、**隐藏文本/Prompt Injection 剥离**与发信确认；仍需审计 Node 供应链 |
| `answerwisedev/MailIsle` | https://github.com/answerwisedev/MailIsle | **Apache-2.0** | Flutter / TS；IMAP/SMTP + JMAP + Gmail/Outlook（OAuth 2.1 + PKCE） | 跨平台客户端带内建 Streamable HTTP MCP；体积较重，适合借鉴其 OAuth 2.1+PKCE 与审计模型，不宜直接嵌入轻量菜单栏 App |
| `dhravya/apple-mcp`（亦见 `supermemoryai/apple-mcp`） | https://github.com/dhravya/apple-mcp | **MIT** | JS/TS；通过 AppleScript 访问 Apple Mail 等原生应用 | Apple Silicon 兼容；依赖 Automation 权限且受 AppleScript 性能与超时限制，**不适合**全库索引 |

### 2.3 推荐架构、凭据保管与脱敏策略

- **主路径（推荐）**：**独立只读本地增量同步引擎**，优先 **JMAP（RFC 8620/8621，Fastmail/Stalwart 等）** 与 **Gmail / Outlook OAuth 2.0（PKCE，申请最小只读 scope 如 `gmail.readonly` / `Mail.Read`）**，次选标准 **IMAP over TLS（993）**；Apple Mail `Envelope Index` 仅保留为“用户自愿且已明确理解 FDA 风险后手动开启”的实验性只读导入源，**绝不在默认路径请求 FDA**。
- **凭据保管（对齐 Mac DevPilot 约束）**：
  - 正式签名版使用 **macOS Keychain**（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`，绑定账号 ID + 服务器指纹 + `endpointRevision`）；注意现有 `alfred-assistant.md` 指出：**ad-hoc 签名构建持久化 Keychain 需通过 EXP-01 验证**，未通过前仅允许会话内存保管（`SessionGatewayCredentials` 同款策略）。
  - 严禁将 OAuth refresh token、App Password 写入 `UserDefaults`、SQLite 明文、日志或 MCP 响应。
- **附件与敏感正文脱敏策略**：
  1. **附件默认不自动下载/解析正文**：仅索引元数据（文件名、MIME、大小、SHA-256），用户显式触发且通过白名单（PDF/TXT/MD，体积上限如 `10 MiB` `[待业务拍板]`）后才在本地解析；拒绝可执行文件、宏文档、加密压缩包。
  2. **HTML → 纯文本净化 + Prompt Injection 防护**：邮件是外部不可信输入（untrusted data），必须剥离隐藏 CSS（`display:none`、同色字）、零宽/BiDi 控制字符（复用 `GatewayTextSanitizer`），**严禁邮件内容直接触发任何工具调用或写入动作**。
  3. **敏感邮件自动降级为 L0 / 拦截**：匹配账单/银行/税务/法务/招聘/验证码/重置密码关键词或 `ClipboardSecretScanner` 命中（如 API Key、密码、JWT）的邮件，自动标为 L0 且对 MCP 隐藏；摘要前强制遮蔽邮箱地址、电话、验证码、卡号、链接 Query Token。
  4. **禁止静默发信**：任何 SMTP/API 发信、转发、归档删除能力默认**不注册**，后续如需草稿箱功能，仅支持创建 Draft 且走 `ConfirmationArbiterStore` 确认。

---

## 3. 微信聊天记录（WeChat macOS）

> **重要合规与风控声明**：本节仅从技术架构、风险与数据主权角度如实核查。**绝不粉饰封号风险、SIP 风险、平台法务风险或安全软件告警。**

### 3.1 2025–2026 macOS 微信 `3.x` 与 `4.x` 架构真实变化

macOS 微信自 `4.0` 起进行了跨平台底层重构，本地存储路径、加密算法与密钥获取难度均发生根本性变化（以下加密参数经多源技术核查为 `[实测基线]`）：

| 对比项 | WeChat 3.x（旧版） | WeChat 4.x（4.0 / 4.1 / 4.2+） |
| --- | --- | --- |
| **沙盒数据路径** | `~/Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat/.../<MD5_hash>/Message/` | `~/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/<wxid>/db_storage/`（直接采用 `wxid` 标识，分库：`message/message_0.db`~`message_5.db`、`contact/contact.db`、`session/session.db`） |
| **加密框架** | WCDB / **SQLCipher v3** | WCDB / **SQLCipher v4** |
| **Page Size** | `1024` 字节 | **`4096` 字节** |
| **KDF 迭代次数** | `64,000` | **`256,000`** |
| **KDF 算法** | `PBKDF2-SHA1` | **`PBKDF2-SHA512`** |
| **HMAC 算法** | `HMAC-SHA1`（`20` 字节） | **`HMAC-SHA512`（`64` 字节）** |
| **Reserve 区大小** | `48` 字节 | **`80` 字节**（`IV 16 B + HMAC 64 B`） |
| **密钥提取难度** | 旧版内存特征扫描 | **4.0.x**：早期部分版本内存暂存 `x'<64hex_enc_key><32hex_salt>'`；**4.1+**：不再稳定明文留存 raw key，仅留 passphrase，需通过 `lldb` 动态断点拦截 `CCKeyDerivationPBKDF` / `sqlite3_key` 等密码学函数并结合首页 HMAC 校验派生 |
| **SIP / 重签名 / 更新失效** | 通常需关闭 SIP 或 `task_for_pid` | 官方 `WeChat.app` 含 **Hardened Runtime** 与签名校验；Apple Silicon 上自动提取密钥通常需要**关闭/调整 SIP** 或对 `WeChat.app` 执行 `sudo codesign --force --deep --sign -` **Ad-hoc 重签名**（且需使用官网 DMG 而非 App Store 版）及终端 FDA 权限；**每次微信自动更新或 macOS 升级后，签名被覆盖、内存偏移/符号失效，提取流程必须重做** |

### 3.2 开源项目生态核实（含删库与法务风险事实）

| 项目 | GitHub URL | License | macOS 4.x / Apple Silicon 状态 | 真实维护状态与法律/技术风险 |
| --- | --- | --- | --- | --- |
| `sjzar/chatlog` | https://github.com/sjzar/chatlog | 历史曾为 Apache-2.0（现代码已清空） | 曾支持 3.x / 4.0（macOS 需 SIP/lldb） | **已于 2025 年 10 月因收到微信官方合规通知主动删库停更**，仓库仅剩关停声明；**不可作为产品依赖** |
| `xaoyaoo/PyWxDump` | https://github.com/xaoyaoo/PyWxDump | 历史为 **MIT** | **不支持 macOS**（依赖 `pymem`/`pywin32`，仅 Windows） | 仓库含律师函/“删库”警示公告，要求停止使用并删除本地副本；**法律风险极高且平台不符，严禁采用** |
| `hicccc77/WeFlow` | https://github.com/hicccc77/WeFlow | **CC BY-NC-SA 4.0** | 支持 macOS Apple Silicon（arm64）与 WeChat 4.0/4.1/4.2+，独立 Rust 引擎 + WAL 快照只读挂载 | 社区关注度极高（17.5k+ stars）；**风险**：① **NC 非商业协议**（若 Mac DevPilot 未来含商业化/闭源分发则协议不兼容）；② 自动取钥仍需配合 SIP 指南及官网 DMG；③ 同类生态随时面临合规通知下架风险 |
| `BlueMatthew/WechatExporter` | https://github.com/BlueMatthew/WechatExporter | **GPL-2.0**（需核实具体 release 为 `or-later` 还是 `only`） | 跨平台 C++ 工具，读取 **iTunes/Finder 未加密 iOS 备份**（`AppDomain-com.tencent.xin`）；macOS arm64 通常需 **Rosetta 2** 运行 Intel 二进制，读备份目录需 FDA | **不碰 macOS 微信进程与签名**，安全系数高于内存取钥；但更新缓慢，依赖未加密 iPhone 本地备份。**许可证红线（`RT-007`）**：本仓根目录为 **GPLv3**——`GPL-2.0-only` 与 GPLv3 **不兼容**，仅 `GPL-2.0-or-later` 兼容；因此**仅作导出格式参考，严禁内嵌任何源码**（若未来允许用户外部自装调用，须先核查目标 release 确切子句） |
| `TANGandXUE/wcdb-key-tool` | https://github.com/TANGandXUE/wcdb-key-tool | **MIT** | 跨平台 Python（含 `wcdb_key_tool_macos.py`），针对 4.0.x 内存扫描及 4.1+ LLDB 动态断点 + PBKDF2 | 技术参考价值高；依赖重签名/SIP/调试附加与 FDA，微信升级即可能失效，且具备同类的平台违约与封号风险 |
| `vpcoderli/wxq` | https://github.com/vpcoderli/wxq | **未声明 License**（视同保留全部权利） | Python + SQLCipher 4 解密 + macOS 内存取钥 + MCP Server | **无显式开源协议，不得商用或复制代码**；依赖进程内存读取，存在平台/更新失效风险 |
| `Lipsum-Takumi/wxkit` | https://github.com/Lipsum-Takumi/wxkit | **MIT** | BYOK（Bring Your Own Key）本地 CLI + JSONL 导出 + macOS AppleScript 发消息 + MCP | 将取钥解耦给用户自带密钥（BYOK），架构较克制；但读 `~/Library/Containers/` 仍需 FDA，发消息部分涉及 AppleScript 自动化风控风险 |

### 3.3 三个接入等级对比（Tier A / Tier B / Tier C）

| 接入等级 | 实现机制 | 封号 / 风控风险 | SIP / 重签名 / FDA 要求 | 安全软件告警 / 更新脆弱性 | 法律与服务协议风险 | 对 Mac DevPilot 的定位 |
| --- | --- | --- | --- | --- | --- | --- |
| **Tier A：用户主动导出 / 备份导入** | 用户通过微信官方「备份/迁移/导出」或将**已导出的 TXT/JSONL/HTML/CSV/MD** 或未加密 iOS 备份文件主动拖入/选取导入 | **无**（零接触运行中微信客户端） | **0-TCC**（仅标准文件选择器读取用户选中文件；若直接扫 Finder 备份目录才需 FDA） | 无告警；不受微信小版本热更新破坏进程偏移影响 | 最低（用户自主备份个人持有数据） | **唯一默认推荐、允许内置到 Mac DevPilot 发行版** |
| **Tier B：隔离的本地只读离线解密同步** | 用户自行通过外部工具取得本地 DB 密钥（BYOK），Mac DevPilot 仅在隔离副本/WAL 快照上执行 SQLCipher 4 **只读离线解密**，不启动调试器、不修改 `WeChat.app` | **低～中**（若取钥过程未重签名/未注入则运行期特征小；但外部取钥步骤本身仍可能触发检测） | 若只读 `db_storage` 副本仍需 **FDA**（或用户手动复制副本后选取则 0-TCC）；**取钥本身仍由外部环境承担 SIP/重签名代价** | 外部取钥工具随微信更新频繁失效；杀毒软件/EDR 可能告警外部脚本 | **中～高**（`chatlog`/`PyWxDump` 关停警示表明生态存在明确平台合规压力） | **不内置取钥代码**；是否提供通用 BYOK/离线 SQLCipher 导入器需 `[待业务拍板]` 法务评审 |
| **Tier C：运行时 Hook / 动态注入 / 自动重签名** | 对 `/Applications/WeChat.app` 执行 `codesign` 重签名、注入 `dylib`、`DYLD_INSERT_LIBRARIES`、`lldb`/Frida 动态附加或改 `Bundle ID` 多开 | **极高**（服务端/客户端可检测签名篡改、已加载 dylib 特征、异常客户端指纹；轻则“环境异常/限制登录”，重则**永久封号**） | 破坏 Hardened Runtime；部分方案需**关闭 SIP**，整机暴露于恶意代码提权风险 | EDR/Gatekeeper 强告警；微信每次自动更新即闪退/失效 | **极高**（明确违反微信软件许可与服务协议；曾有外挂导致敏感信息泄露先例） | **坚决禁止（HARD NO）**，绝不集成到 Mac DevPilot |

---

## 4. 企业微信聊天记录（WeCom macOS）

### 4.1 本地加密数据库现实 vs 官方开放能力

| 方案路径 | 技术事实与路径 | 成本与门槛 | 是否依赖管理员/企业审批 | 合规与风险等级 |
| --- | --- | --- | --- | --- |
| **macOS 本地数据库逆向（`WXWork`）** | 常见容器路径：`~/Library/Containers/com.tencent.xinWeChatCorp/Data/Library/Application Support/WXWork/` 或旧版 `~/Library/Containers/com.tencent.WeWorkMac/`；底层同样基于 **WCDB + SQLCipher（AES-256）**，`message.db`/`user.db`/`session.db` 全库加密，密钥通过 `CCKeyDerivationPBKDF` 等运行时动态派生 | 需逆向/Frida Hook + FDA + 随版本维护偏移 | 无审批（**即违规绕过**） | **红线禁止**（违反企业 DLP、保密协议及企微风控，存在封停企业/个人账号与解雇/诉讼风险） |
| **官方群机器人 Webhook / 智能机器人** | 通过群机器人 Webhook 推送通知，或通过回调 API / 长连接接收@机器人消息与互动 | 免费（受频率限制） | 需群主/管理员允许添加机器人（**仅能看到主动发给机器人的消息，无法读取历史全量聊天**） | **合规推荐**（适合作为伴侣“主动推送/受控收集”通道） |
| **官方自建应用（API 回调 / 通知）** | 通过企业自建应用 + OAuth + 消息回调接口对接审批、待办、日程及指定交互消息 | 企业内部免费开发 | **必须企业管理员配置并授权可见范围** | **合规推荐**（最小权限、可审计） |
| **官方会话内容存档 API** | 官方服务端 SDK（Linux/Windows 等环境，持续更新 OpenSSL 支持），支持分页拉取并解密文本/图片/文件/语音/视频/小程序/撤回消息 | **2026-01-22 调价后官方标准价** `[实测基线]`：**办公版 ~400 元/员工/年**、**服务版 ~900 元/员工/年**、**企业版 ~1,800 元/员工/年**（含音视频录音） | **仅限已完成企业认证的企业管理员购买开通**；**严禁个人私自开通**；且官方强制**双端告知**（员工知情同意 + 外部客户弹窗/标识提示，外部未同意则不存档） | **企业级唯一合法全量存档通道**（但属于服务端企业治理能力，而非个人桌面伴侣随意抓取通道） |
| **用户主动授权转发 / 剪贴板收集 / 选定文本 Handoff** | 用户在企微内手动复制需要让 AI 协助的片段，通过 Mac DevPilot 现有 `Clipboard handoff` / 快捷键传入；或主动转发至已授权的自建应用/机器人 | 免费、零额外基础设施 | 个人操作（但仍须受公司保密制度约束，**涉密内容严禁上云**） | **可控**（默认进入 **L0 Local-Only**，经 `ClipboardSecretScanner` + 本地模型处理） |

### 4.2 企业 DLP、NDA 与合规红线（不可逾越）

1. **所有权红线**：企业微信中的工作聊天记录、客户信息、合同报价、源代码片段、内部架构讨论通常属于**雇主/企业数据资产**，受劳动合同、NDA（保密协议）、信息安全制度及企业 DLP 策略约束。**未经企业书面授权，将公司聊天记录批量导出、解密、同步到个人设备存储或上传至外部云端 LLM，构成严重违规甚至违法（侵犯商业秘密 / 违反数据出境或客户隐私条款）。**
2. **DLP 与终端监控现实**：受管 Mac 企业设备通常部署 MDM、EDR、文件外发审计与剪贴板/网络 DLP；尝试对 `WeCom.app` 做 `lldb`/Frida 注入、关闭 SIP 或读取容器目录会立即触发安全告警。
3. **结论（硬边界）**：Mac DevPilot **绝不实现任何企业微信本地 DB 解密/Hook/抓包功能**；对企业微信数据仅提供两条合法通道：
   - **个人日常模式**：用户主动复制/转发片段 → 进入 **L0 Local-Only**（仅限本机 `llama-server`/Apple on-device 推理，严禁出网，严禁默认存入持久化知识库）。
   - **企业授权模式**：企业 IT 管理员明确部署的官方自建应用/群机器人/（如已合规采购且经法务批准的）会话存档代理网关，通过 `privateGateway` 信任等级接入。

---

## 5. 联网搜索 & 本地文件搜索

### 5.1 开源 / 低成本联网搜索与 Search MCP 对比

> 注：以下外部 API 价格基于 2025–2026 公开定价核实为 `[实测基线]`（厂商可能随时调整）；按 **个人中度使用 3,000 次搜索/月** 测算的月成本标注为 `[推导估算]`。

| 方案 | 协议 / License | 官方定价模型（核实 `[实测基线]`） | 月均 3,000 次搜索成本 `[推导估算]` | 隐私与数据留存 | 对应开源 MCP Server（均为 **MIT**） |
| --- | --- | --- | --- | --- | --- |
| **SearXNG（自建/本地）** | **AGPL-3.0**（强传染：改源码对外提供网络服务须开源）<br>https://github.com/searxng/searxng | 软件 **免费开源**；仅自建 VPS/容器成本（VPS 约 `$5–$30/月`）或纯本机 Docker/Colima 零云费 | **本机 $0** / 廉价 VPS ~$5 | **最高**（元搜索聚合、不跟踪用户、无商业搜索商账号绑定；但上游引擎仍见查询词且易遇限流/CAPTCHA） | `ihor-sokoliuk/mcp-searxng`<br>https://github.com/ihor-sokoliuk/mcp-searxng (**MIT**) |
| **Tavily API** | 闭源 SaaS | Researcher 免费 **`1,000 credits/月`**；Project `$30/月`（`4,000 credits`）；Pay-As-You-Go `$0.008/credit`（Basic 1 credit / Advanced 2 credits） | 约 **`$16/月`**（按超出部分 PAYG 计）或 `$30/月` 套餐 | 查询词发往 Tavily；专为 AI Agent 优化，含正文摘录与 Extract/Crawl | `tavily-ai/tavily-mcp`<br>https://github.com/tavily-ai/tavily-mcp (**MIT**) |
| **Brave Search API** | 闭源 SaaS | 每月 **`$5` 免费额度**（约 `1,000` 次，需绑卡）；Search `$5.00 / 1,000` 次（含 LLM Context/Web/News/Image） | 约 **`$10/月`**（扣 `$5` 免费额度后） | 独立索引、隐私导向较强；**条款限制长期缓存与用于训练/评测第三方 AI 模型** | `brave/brave-search-mcp-server`<br>https://github.com/brave/brave-search-mcp-server (**MIT**) |
| **Exa API** | 闭源 SaaS | Starter 每月 **`$10` 免费额度**（无需绑卡，约 `2,500` 次 Lite）；Search Lite `$4/1k`、Auto `$7/1k`、Deep `$12–$15/1k`、Contents `$1/1k 页` | Lite 约 **`$2/月`**；Auto 约 **`$11/月`** | 查询词发往 Exa；神经/语义搜索质量高，适合技术文档与深度研究 | `exa-labs/exa-mcp-server`<br>https://github.com/exa-labs/exa-mcp-server (**MIT**) |

- **Apple Silicon 兼容性**：上述 4 个 MCP Server 均为 Node.js/TypeScript 实现，原生兼容 arm64；SearXNG 可通过本机 Colima（Mac DevPilot 既有强项！）或 Docker 容器运行，注意若部署在本地 `127.0.0.1` 仅作“本地聚合器”，**上游请求仍会访问公网搜索引擎**，因此搜索**查询词本身**依然属于出站数据！
- **推荐组合策略** `[待业务拍板]`：默认启用 **Brave Search API** 或 **Exa Starter**（低成本、无需维护反爬/CAPTCHA），高隐私或开发者场景支持可选切换至 **Colima 本地 SearXNG**（注意：AGPL-3.0 仅在“分发修改后的 SearXNG 或对外 SaaS 化”时触发源码公开义务，本地独立进程调用通常不污染 Swift App 许可证，但发布前仍需确认）。

### 5.2 与 Mac DevPilot 现有 `FileSearch`、`ClipboardSecretScanner`、`ActionOrigin` 的融合方案

1. **本地文件搜索不另起炉灶**：继续使用 `FileSearchIndex` / `FileSearchMonitor`（authorized roots、`openat + O_NOFOLLOW`、`devpilot.fileSearch.roots.v1`、`ActionOrigin.fileSearch`）。在其上增加一层**统一检索路由器（Unified Search Router）**：
   - 本地查询（`find ` / `/find ` / Obsidian / 本地已授权 Email 索引）并行扇出、按来源分组展示，**零网络请求**。
   - 联网查询（拟定前缀 `/web `，**默认 feature flag OFF**，与 `/ask `、`/do `、`/cron ` 统一由 `PanelRouter` 登记，确保与 `/find `、`/wf `、`/svc `、`/port `、`/tool `、`@bot ` 无冲突，`RT-015`）**绝不自动混入本地搜索词**：避免用户在查本地文件名（如 `公司财报_2026Q1_底稿.pdf` 或含 Token 的片段）时，查询词被静默发往 Brave/Tavily/Exa/SearXNG！
2. **搜索查询词出站防火墙（Query Egress Guard）**：
   - 任何联网搜索查询发送前，必须通过 `ClipboardSecretScanner.shared.firstMatch(in:)` + **长度上限（如 `512` 字符 `[推导估算]`）** + **本地路径/绝对路径检测（拒绝 `/Users/`、`~/`, `.env`）** + **来源检查（禁止来自 L0 数据源的未脱敏文本直接作为联网搜索 query）**。
   - 搜索结果返回后标记为 **外部不可信内容（untrusted web content）**，经过 `GatewayTextSanitizer.sanitize(_:)`、剥离 HTML/脚本/隐藏指令，并以 `<untrusted_data source="webSearch" origin="webSearchResult">` 标签包裹后才允许进入上下文，防止 **Indirect Prompt Injection** 诱导 AI 读本地 L0 数据并借下一轮联网搜索 URL 参数外带（Data Exfiltration）！
3. **会话级 `taintedByL0` 防外带污点锁（Session-Level Anti-Exfiltration Lock，`RT-009`）**：
   - 与 `02-memory-soul-and-persona.md` 统一采用**会话级 `taintedByL0` 污点标记**（替代原“单回合熔断”，防止 L0 片段滞留在 Working Memory 后跨回合借搜索 URL 或云端 API 外带）：一旦当前会话读取了任意 **L0 Local-Only** 数据源或记忆，整个会话即标为 `taintedByL0 = true`，**自动拦截该会话后续所有联网搜索、云端 LLM、云端 `Realtime API` 与云端 TTS（如 Fish Audio）调用**（`RT-006`），直至用户显式清空 Working Memory、开启剥离 L0 的干净云端分支，或经 `ConfirmationArbiterStore` 单次审批并预览即将发出的 exact payload。

---

## 6. 统一本地 `DataConnector` / MCP 抽象与隐私分级出站防火墙

### 6.1 统一 `DataConnector` Protocol 抽象（Swift 6 / Strict Concurrency）

为保持 `DevPilotCore` 纯净与零耦合（遵循 `index.md` 与 `local-llm-and-organizer.md` 的设计原则），新增连接器层应定义为异步 `Sendable` 协议，每个数据源作为独立适配器实现：

```swift
public enum DataSourceKind: String, Codable, CaseIterable, Sendable {
  case obsidian
  case email
  case wechat
  case wecom
  case localFiles
  case webSearch
}

/// 隐私分级：严格遵循最小出站原则，数值越高允许范围越大，越需要显式授权
public enum DataPrivacyTier: Int, Codable, Comparable, Sendable {
  /// 严禁出本机：仅允许 .onDevice 推理，禁止发往 privateGateway / publicCloud / 联网搜索
  case l0LocalOnly = 0
  /// 脱敏摘要后可上云：仅经本地 L0 清洗 + SecretScanner + 规则/本地模型脱敏且生成可审计摘要证明后可上云
  case l1RedactedSummary = 1
  /// 允许直连云端：可直接作为云端搜索/推理输入（仍须过 SecretScanner 硬阻断与长度限制）
  case l2CloudAllowed = 2

  public static func < (lhs: DataPrivacyTier, rhs: DataPrivacyTier) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

public struct ConnectorRecord: Identifiable, Sendable {
  public let id: String                  // 内部稳定 ID（MCP 暴露时须做防 oracle 校验）
  public let source: DataSourceKind
  public let origin: ActionOrigin        // 绑定来源溯源，供 EgressGate / LocalInferenceGuard 强校验
  public let effectiveTier: DataPrivacyTier
  public let isUntrustedExternal: Bool   // 邮件正文 / 网页结果 / 聊天记录均为 true（防 Prompt Injection）
  public let title: String
  public let content: String
  public let timestamp: Date?
  public let redactionProofDigest: String? // 仅当经本地脱敏流水线生成 L1 摘要时非空
}

public struct ConnectorQuery: Sendable {
  public let text: String
  public let limit: Int
  public let since: Date?
  public let includeSensitive: Bool = false // 硬编码默认 false；MCP 桥永不提供 bypass
}

public struct ConnectorHealth: Sendable {
  public let state: String               // disabled / ready / degraded / permissionDenied
  public let readOnly: Bool
  public let requiredTCC: [String]       // 例如 ["FilePicker"] / ["FullDiskAccess"] / []
  public let diagnostic: String?         // 不含任何原文或敏感规则 ID
}

public protocol DataConnector: Actor {
  var kind: DataSourceKind { get }
  var defaultPrivacyTier: DataPrivacyTier { get }
  var defaultReadOnly: Bool { get }
  func health() async -> ConnectorHealth
  func search(_ query: ConnectorQuery) async throws -> [ConnectorRecord]
  func fetch(id: String) async throws -> ConnectorRecord?
}
```

> **拟新增 `ActionOrigin` 与多源召回预算对齐（`RT-001` / `RT-012` / `RT-014`）**：
> 1. 在保持 `.userLiteral`、`.fileSearch`、`.clipboardFiltered` 不变的基础上，与 `02`/`04`/`05` 统一拟新增 `.obsidianNote`、`.emailMessage`、`.wechatExport`、`.wecomManualSnippet`、`.webSearchResult`、`.companionMemoryL0` 及（V2 安全评审通过后可选开放的）`.redactedSummary(sourceDigest:)`；同时 `GatewayConnectionPolicy` 与 `EgressGate` **在 v1 默认拒绝所有非 `.userLiteral` 出站**，且 `.strict` 来源即使走 `.onDevice` 也必须满足 `verifiedLocalModelID == profile.modelID`、`forwardingDisabled == true` 与 `!modelID.contains(":cloud")`。
> 2. **多源召回预算（对齐 `LocalInferenceGuard` `16 KiB` 上限）**：MVP/V1 严守 `maxPromptBytes = 16 KiB`（中文约 `3.5k–5.5k tokens` `[推导估算]`），不放宽 `.clipboardFiltered` / `.fileSearch` 边界；建议**每连接器最多召回 Top-3 条、单条摘要 `<= 1,000` UTF-8 bytes**，所有外部/不可信来源统一经 `GatewayTextSanitizer` 净化后以 `<untrusted_data source="..." origin="...">` 标签包裹。
> 3. **第三方通信禁夜间自动晋升（`RT-012`）**：向 `02-memory-soul-and-persona.md` 的记忆入库信封显式传递 `source_kind` 与 `trustLevel`，`source_kind IN ('wechat', 'wecom', 'email', 'untrusted_external')` **硬禁夜间 Reflection 自动晋升写入 `USER.md` / `MEMORY.md`**。

### 6.2 统一本地 MCP 抽象策略（对齐 `mcp-bridge.md`）

- 复用 `ClipboardMCPServer` 的 `0o700` 目录 + `0o600` `AF_UNIX` socket + `getpeereid`/`LOCAL_PEERPID` + `1 MiB` NDJSON 上限 + `8` 并发上限 + 默认关闭开关。
- **不将外部 Node/Python MCP Server 直接暴露给所有本地数据**：所有个人数据源由 `DevPilotCore` 统一做 **先过滤（敏感/黑名单/L0 隔离）→ 再计数/分页 → 再防存在性预言机（统一 `"Item not found"`）**，然后通过单一受控本地 UDS MCP Bridge 按数据源独立开关暴露只读工具（`obsidian_search`、`email_search`、`wechat_export_search` 等）。
- **外部搜索 MCP**（Brave/Exa/Tavily/SearXNG）仅作为“无状态出站工具”，不持有本地数据源读取权限，且受 §5.2 防外带熔断器约束。

### 6.3 隐私分级出站防火墙矩阵（5 大数据源默认级别与覆写规则）

| 数据源 | 默认接入方式 | 默认隐私分级 | 是否允许用户覆写为更高一级 | 覆写前置条件与硬限制 | 对应 TCC 权限 |
| --- | --- | --- | --- | --- | --- |
| **本地文件（`FileSearch`）** | 既有 authorized-root 只读索引 | **L0 Local-Only** | **默认禁止**（契约锁定 `.fileSearch` 为 `localOnly = true`） | 若需外发某段内容，只能由用户手动选中 → 本地脱敏生成单次草稿 → 二次确认 | 仅系统目录选择器（无 FDA） |
| **Obsidian 知识库** | 直读本地 Vault（只读，可选 `CompanionInbox/` 写入确认） | **L0 Local-Only** | 可逐 Vault / 逐笔记覆写至 **L1 Redacted Summary** `[待业务拍板]` | ① 排除 `privacy: l0` / `#secret` / `.env*` 等笔记；② 必须先在本地跑 `ClipboardSecretScanner` + PII 脱敏并向用户预览脱敏后文本；③ 永不允许批量默设为 L2 | 仅系统目录选择器（无 FDA） |
| **邮件（Email）** | 独立只读 OAuth/JMAP/IMAP 同步（Apple Mail SQLite 仅实验可选） | **L0 Local-Only** | 可按账号/发件人标签覆写至 **L1 Redacted Summary** `[待业务拍板]` | ① 银行/法务/账单/验证码/含密邮件硬锁 **L0**；② 附件默认不出站；③ 须经 `ConfirmationArbiterStore` 确认并逐次展示脱敏摘要 | 独立同步：**0-TCC**；Apple Mail SQLite：FDA（不默认） |
| **微信聊天记录（WeChat）** | **Tier A** 主动导出文件导入（禁止 Tier C） | **L0 Local-Only** | **仅限单次手动选段降级/脱敏至 L1**（禁止全库默认升至 L1/L2） | ① 涉及他人聊天隐私（第三方 PII/群聊他人发言）；② 必须先本地匿名化昵称/微信号/手机号并弹出 exact preview 按钮确认 | Tier A：**0-TCC**（文件选择器）；Tier B 读容器：FDA |
| **企业微信聊天记录（WeCom）** | 用户主动复制/转发片段 或 企业管理员授权官方应用/Webhook | **L0 Local-Only** | **默认硬锁禁止升至公有云 L2**；L1 仅限企业批准的 **`privateGateway`** `[待业务拍板]` | 受企业 DLP 与 NDA 约束；未经企业 IT/法务书面批准，严禁升至 `publicCloud` | 主动复制/官方 Webhook：**0-TCC** |
| **联网搜索（Web Search）** | Brave / Exa / Tavily API 或 Colima 本地 SearXNG | **L2 Cloud-Allowed**（仅限独立输入的无敏感查询词） | 支持用户降级为“仅本地 SearXNG”或“完全关闭” | ① 若 query 来自剪贴板/L0 数据源则**强制降级为阻断**；② 过 `ClipboardSecretScanner` + 路径检测；③ 回合内读过 L0 数据即触发防外带熔断 | **0-TCC** |

### 6.4 出站防火墙管道（Egress Pipeline）

```text
[数据源] ─▶ (1) 不可信数据标记 + HTML/BiDi/NUL 净化 (GatewayTextSanitizer)
         ─▶ (2) 全字段敏感扫描 (ClipboardSecretScanner, <= 64 KiB, rule-free 报错)
         ─▶ (3) 分级判定 (取会话内所有 origins 的最低 Tier：min(tier_i))
              ├── L0 Local-Only ──▶ 仅允许 .onDevice (LoopbackLocalGatewayTransport / Apple on-device,
              │                     需 verifiedLocalModelID + forwardingDisabled + 无 :cloud)
              │                     （同时置会话级 taintedByL0 = true：硬禁联网搜索/云端 LLM/Realtime/云端 TTS）
              ├── L1 Redacted Summary ──▶ 本地脱敏 (正则+本地 LLM) ─▶ 用户预览+ConfirmationArbiterStore 确认
              │                           ─▶ 签发带 redactionProofDigest 的 .redactedSummary
              │                           ─▶ 再次过 SecretScanner ─▶ EgressGate (16 KiB + SHA-256 绑定)
              └── L2 Cloud-Allowed ──▶ 过 SecretScanner + 路径/长度校验 ─▶ EgressGate ─▶ HTTPS Direct TLS
```

**关键原则**：**木桶效应（Lowest-Common-Denominator Rule）**——一次推理/总结只要混入哪怕 1 条 `L0` 记录，整个请求上下文的有效等级立即降为 `L0`，绝不允许通过拼接或摘要绕过。

---

## 7. 分阶段落地建议与待业务拍板项

| 阶段 | 建议范围 | 关键验收门禁 |
| --- | --- | --- |
| **Phase 1（0-TCC 闭环）** | ① Obsidian 原生只读直读引擎 + FTS5 + `CompanionInbox/` 写入确认；② 统一 `DataConnector` 协议与 L0 默认防火墙；③ 联网搜索（Brave/Exa 或本地 SearXNG）+ 查询词防外带熔断；④ 微信 Tier A 导出文件导入器（TXT/JSONL/HTML/CSV） | 全量 `ClipboardSecretScanner` 回归、L0 阻断测试、防外带熔断测试、UDS MCP 权限与防预言机测试、0 新增 TCC 弹窗 |
| **Phase 2（低 TCC 扩展）** | 独立只读 Email 同步（JMAP / Gmail / Outlook OAuth 2.0 PKCE + 本地 FTS5 + 隐藏文本/Prompt Injection 剥离）；L1 本地脱敏摘要 + `ConfirmationArbiterStore` 预览确认流 | 凭据不落盘（或通过 EXP-01 Keychain 验收）、附件白名单与敏感邮件 L0 硬锁验证 |
| **Phase 3（企业/高审慎评估）** | 仅在企业管理员与法务书面批准后，对接企微官方自建应用/群机器人/私有网关；评估是否引入微信 Tier B BYOK 离线只读导入（**永不做 Tier C**） | 法务与 DLP 书面合规签字、开源 License 审查（规避 AGPL/CC BY-NC-SA/GPL-2.0/无协议风险） |

**待业务拍板清单 `[待业务拍板]`**：
1. **搜索后端默认选型与月度预算**：优先零自建的 Brave/Exa 免费额度，还是引导开发者通过 Colima 一键起本地 SearXNG？
2. **Obsidian 中文分词方案**：SQLite FTS5 `trigram`（零外部依赖但短词召回略弱）还是内嵌轻量分词字典？
3. **微信 Tier B（BYOK 离线解密）边界**：鉴于 `chatlog` 关停与 `PyWxDump` 律师函风险，产品上是否**彻底只保留 Tier A**（最合规），不提供任何 SQLCipher 解密入口？
4. **L1 脱敏出站机制是否立项**：是否允许在 `EgressGate` 现有 `origins != [.userLiteral]` 硬约束上开出经安全评审的 `.redactedSummary` 例外通道，还是 v1 全程维持“所有个人数据严格 L0 Local-Only”？
5. **Keychain 持久化前置条件**：正式版签名/公证（解决 `EXP-01`）完成前，Email OAuth token 是否只做内存会话态？

---

## 8. 需要与其他团队对齐的 3 个跨模块接口问题

1. **与安全/网关核心模块（及 `EgressGate` 维护者）对齐（Round 2 已收敛）**：`GatewayContracts.swift:382–389` 硬拒所有非 `.userLiteral` 出站，且 `.strict` 走 `.onDevice` 亦须 `verifiedLocalModelID` + `forwardingDisabled` + 无 `:cloud`。MVP/V1 个人数据全锁 L0；V2 评审通过后再以带 `redactionProofDigest` + `ConfirmationArbiterStore` nonce 的统一 `EgressEnvelope`（覆盖 LLM/Realtime/搜索/云端 TTS/Cron）试点开放 `.redactedSummary`。防外带锁已统一升级为 **会话级 `taintedByL0`**。
2. **与本地模型 / 记忆 / 伴侣编排模块对齐（Round 2 已收敛）**：MVP/V1 严守 `LocalInferenceGuard` `64 KiB` 扫描 / `16 KiB` Prompt 上限，每连接器默认 Top-3、单条 `<= 1,000 B`、统一 `<untrusted_data source="..." origin="...">` 包裹；Obsidian 中文 FTS5 复用 `02` 的 `NLTokenizer` 预分词；`wechat`/`wecom`/`email`/`untrusted_external` 硬禁夜间自动晋升至 `USER.md`/`MEMORY.md`。
3. **与桌面 Pet / QuickCommand UI 模块对齐（Round 2 已收敛）**：`CompanionInbox/` 写入、L0→L1 脱敏预览与阻断提示共用单槽 `ConfirmationArbiterStore`（`400 ms` 冷却、禁止 Return 确认），对齐多来源 `L0/L1/L2` 徽章展示与默认关闭的 `/web ` 前缀（与 `/ask `、`/do `、`/cron ` 统一由 `PanelRouter` 登记，避免与现有前缀冲突）。

---

## 参考核实链接（均经 `search_web` 或仓库源码核实）

- Obsidian Local REST API: https://github.com/coddingtonbear/obsidian-local-rest-api (MIT)
- `mcp-obsidian`: https://github.com/MarkusPfundstein/mcp-obsidian (MIT)
- `obsidian-mcp-server`: https://github.com/cyanheads/obsidian-mcp-server (Apache-2.0)
- `mcpvault`: https://github.com/bitbonsai/mcpvault (MIT)
- `mcp-server-email`: https://github.com/boutquin/mcp-server-email (MIT)
- `mailbox-mcp`: https://github.com/jgalea/mailbox-mcp (MIT)
- `MailIsle`: https://github.com/answerwisedev/MailIsle (Apache-2.0)
- `apple-mcp`: https://github.com/dhravya/apple-mcp (MIT)
- `chatlog` (已于 2025-10 删库): https://github.com/sjzar/chatlog
- `WeFlow`: https://github.com/hicccc77/WeFlow (CC BY-NC-SA 4.0)
- `WechatExporter`: https://github.com/BlueMatthew/WechatExporter (GPL-2.0)
- `PyWxDump` (仅 Windows，含律师函/删库公告): https://github.com/xaoyaoo/PyWxDump
- `wcdb-key-tool`: https://github.com/TANGandXUE/wcdb-key-tool (MIT)
- `wxq` (无显式 License): https://github.com/vpcoderli/wxq
- `wxkit`: https://github.com/Lipsum-Takumi/wxkit (MIT)
- `SearXNG`: https://github.com/searxng/searxng (AGPL-3.0)
- `mcp-searxng`: https://github.com/ihor-sokoliuk/mcp-searxng (MIT)
- `tavily-mcp`: https://github.com/tavily-ai/tavily-mcp (MIT)
- `brave-search-mcp-server`: https://github.com/brave/brave-search-mcp-server (MIT)
- `exa-mcp-server`: https://github.com/exa-labs/exa-mcp-server (MIT)
