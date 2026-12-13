# Round 3 最终对抗审计报告（Gemini）— Alfred 文件搜索 / Workflows 与 OpenAI 网关

- **审计结论**：**`REVISE`**
- **审计员**：Gemini（只读独立对抗审计）
- **审计日期**：2026-12-13
- **任务 ID / 派发 ID**：`task_00ccfecd9966` / `ctx_9318396132f5`
- **基线提交**：`main @ 1e0286bb6e8c3f38a2f7eb1c0d0c67edfcc51d91`
- **只读与安全声明**：仅读取两任务规划制品、既有审计文档及仓内相关 Swift/Plist/Script 源码；未读取任何 secrets、Keychain、`.env` 或用户私有文件；未修改任何业务代码或规划文档，仅新增本审计报告。

---

## 1. 最终结论与摘要

**结论：`REVISE`（不得进入实现阶段，保持 `BLOCKED`）。**

2026-12-13 01:16–01:17 的修订补齐了上一轮 `08-referee-verdict.md` 中的部分缺口（尤其是 **B-02 Track B S3** 的范围隔离与五项解锁前置、**Responses 统一归入 P2**、两份 `task.json` 优先级统一为 `P0`、以及 `WFG` 侧 `EXP-01`/`CR-L2-006/007` 与 20 轮/凭据生命周期约束）。

但本轮修订采取了**文末追加《实现前闭环合同（2026-12-13 修订）》的方式，未清理同一文档上文的旧契约，也未对齐两任务间与仓内源码的硬事实**，导致本次必须核对的 **5 条 High 主线全部仍未闭环（5 Open High）**，且新增了多处可直接证伪的内部自相矛盾：

| 核对维度（对应旧 High） | 当前判定 | 核心未闭环原因（行号级摘要） |
| --- | :---: | --- |
| **1. A′ 单面板 / 热键 / 设置归属**（B-04） | **OPEN (High)** | `FSP/design.md:58` 规定注册“现有 `⌃Space` 入口”，但仓内 `ClipboardHotKey.swift:29-30` **明文拒绝 `⌃Space`**（`isValid == false`），且 `ClipboardPreferences.swift:9,17` 默认 `shortcut = nil`；命令词在 `/find ` vs `find`、`/wf ` vs `wf` 及是否包含 `/svc `/`port `/`tool ` 间三处互冲突；`WFG/design.md:7,25` 与 `WFG/implement.md:4` 仍保留 P0 `hotkey` 触发器，违背单热键约束。 |
| **2. 网关统一预算与 ATS / TrustClass**（B-05） | **OPEN (High)** | `WFG/design.md` 内部对 `onDevice` HTTP/ATS 存在**三方自相矛盾**（`:53` 禁绝含 `127.0.0.1` 在内的全部 HTTP；`:66` 允许 `Info.plist` 明示的 `127.0.0.1` HTTP 且未冻结 IPv6 loopback；`:12` 宣称复用接受 `localhost`/`::1`/`127/8` 且拒绝远端的 `LoopbackURLPolicy`）；`:66` 引入的机械三态 `onDevice/remoteTLS/blocked` 覆盖并破坏了 `:53` 与上游 `Q-02` 已签署的 `onDevice/privateGateway/publicCloud` 及 Strict 反 `:cloud`/回环中继保护；`:67` 要求全链路引用的 `GatewayLimits.maxRequestBytes = 16_384` 未落入 `WFG/prd.md`、`*.jsonl` 和 summary。 |
| **3. 预览同一 descriptor 身份链与硬链接 / TOCTOU**（B-06） | **OPEN (High)** | `FSP/design.md:21`（“先标准化再解析符号链接 + 逐段 `lstat`”）与 `:27`（`openat + O_NOFOLLOW` 拒绝所有符号链接）算法自相矛盾；`:18`（排除清单可配置）与 `:27,39`（硬排除不可移除、仅可追加）矛盾；`:4` 与 `FSP/implement.md:12` 仍把预览放进阶段 1/2，与 `:10,62`（P0 零正文读取、P1 预览 BLOCKED）冲突；`:27`（脱敏失败退回元数据）与 `:59`（返回 typed `previewUnavailable`）未说明 UI 退回语义；`:60` 与 `FSP/implement.md:27` 将安全负面矩阵命名为 `R-01..R-12`，与同文件 `:16` 引用的资源验收 `R-01..07` 编号冲突。 |
| **4. 性能 fixture / 证据合同**（B-07） | **OPEN (High)** | `FSP/design.md:36`（100 目录 × 1000 文件平铺、冷建 p95 ≤ 15s、100ms 心跳不得连续丢两次）与 `:61`（深度 8、最大扇出 256、含 8% 跳过项、heartbeat 间隔 ≤ 100ms、缺失冷建 15s 预算）**拓扑与指标直接冲突**；未明确 100,000 是磁盘总数还是跳过 8% 后的有效索引数；`FSP/implement.md:16` 仍缺失 `swift-format` 环境前置/`NOT_RUN` 规则；macOS 14 arm64 与 Intel 的达标/`NOT_RUN` 门禁在 `design.md:61` 与 `implement.md:16` 口径不一致。 |
| **5. 跨任务 DTO 与敏感上下文**（B-03/B-04/R2-006） | **OPEN (High)** | `FileSearchResultDTO` 字段集合在三处互不一致：`WFG/design.md:50` 限 `{opaqueID, displayName, type, generation, origin, sensitiveLevel}`；`WFG/design.md:64` 强制 `{rootID, generation, ActionOrigin, sensitiveClass, FileIdentitySnapshot, localOnly}` 且缺失即拒；`FSP/design.md:59` 列出前五项却**漏掉 `localOnly`**。`FileSearchReading` 边界在 `WFG/design.md:50`（仅 `search`）与 `FSP/design.md:59`（覆盖 result/preview/action 唯一边界）冲突。新写入的 `WFG/research/local-bot-plan-summary.md:8` 称敏感来源“unless policy explicitly authorizes a typed proposal”，混淆本地提案授权与出站 Strict 禁令。 |
| **附：旧 High B-02（Track B S3）** | **CLOSED（规划层）** | `WFG/design.md:7,60,69` 与 `WFG/implement.md:16,28,34` 已一致移除定时器/事件/唤醒实现、消除旧 `:19` 文案残留并列齐五项解锁门禁（时区/DST、租约、冲突 fail-closed、唤醒补跑、独立签署）。 |

---

## 2. 逐项深度对抗核验

### 2.1 维度一：A′ 单面板 / 热键 / 设置归属（对应旧 High B-04）— **OPEN (High)**

**已闭环部分**：
- `WFG/design.md:50,63`、`FSP/design.md:55,58`、`FSP/implement.md:11,25`、`WFG/implement.md:25,31` 已将 `QuickCommandPanel`、`GlobalHotKeyRegistry`、`ConfirmationArbiter` 与 `SettingsWindowController` 滚动侧栏改造（替换当前 `SettingsWindowController.swift:124-131,182-187` 的五项 segmented Picker / `maxWidth: 400`）统一归属给 W0（Workflow 任务 App 集成负责人）。
- `WFG/design.md:50` 明确了与 `MacDevPilotApp.swift:184-206` 现有四路 `CombineLatest4` 的模态优先级（已有服务、端口、恢复确认或 Smart Break 时拒绝新展示；锁屏/退出撤销提案、取消流并清空敏感数据；普通失焦保留审批和在途会话；Esc 停流）。

**仍未闭环的 High 缺陷**：

1. **热键规格与仓内源码直接冲突（事实性错误）**：
   - `FSP/design.md:58` 强制规定：“`GlobalHotKeyRegistry` 只注册现有 `⌃Space` 入口”。
   - 核对仓内现有源码 `apps/mac-devpilot/Apps/MacDevPilot/ClipboardHotKey.swift:29-30`：
     ```swift
     // Spotlight's other common shortcut uses Control-Space.
     return !(keyCode == UInt16(kVK_Space) && modifiers == .control)
     ```
     现有代码**明确将 `⌃Space` 判定为非法快捷键（`isValid == false`，返回 `.unavailable`）**；同时 `ClipboardPreferences.swift:9,17` 显示现有默认快捷键为 `shortcut: ClipboardHotKey? = nil`（默认未注册全局热键，由用户在设置页配置）。按当前合同实现必然在首个单测即失败或破坏现有快捷键校验不变量。
2. **精确命令词 / 模式前缀在两任务及上游规划间三处冲突**：
   - `FSP/design.md:58`：注册 `find`、`wf`、`@bot` 三个 keyword（**无前导 `/`，无尾随空格**），直接违背上游 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:147-148` 的“精确命令词 + 紧随空格”防劫持规则（输入 `find readme` 将劫持剪贴板检索，回退引入已否决的 `BF-R2-006`）。
   - `WFG/design.md:50`：写为精确 `/find `、`/wf `、`@bot `（有前导 `/` 与尾随空格），但 `WFG/design.md:63` 又退回 `wf`/`@bot`（无 `/`）；且两者均未说明与上游 Phase 1a 已冻结的 `/svc `、`/port `、`/tool `（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:147`）以及 `FSP/design.md:45-46` 内部子命令（文件模式首字符空格、`open `、`find `）之间的路由优先级。
3. **单热键约束与 P0 Workflow 快捷键触发器残余冲突**：
   - `WFG/design.md:7,25` 与 `WFG/implement.md:4` 仍写明“P0 只允许显式关键词、菜单和**手动快捷键（hotkey）触发**”。
   - 这与 `FSP/design.md:58`、`WFG/design.md:50,63` 的“唯一全局热键”冲突：未明确 P0 是否禁止 per-workflow 全局热键（仅支持打开统一面板后输入 `/wf <keyword>` 或面板内局部快捷键）。

---

### 2.2 维度二：网关统一预算与 ATS / TrustClass（对应旧 High B-05）— **OPEN (High)**

**已闭环部分**：
- 预算数值在 `WFG/design.md:12,65,67` 与 `WFG/implement.md:11,28,32` 已对齐为：请求正文 ≤ 16 KiB（`GatewayLimits.maxRequestBytes = 16_384`）、单 SSE 帧 ≤ 64 KiB、响应正文 ≤ 16 MiB、事件 ≤ 4096、空闲 ≤ 30s、总时长 ≤ 120s、单飞 1 个、FIFO 等待 ≤ 8、禁止 3xx、不记录 `Location`。
- Responses API 在 `WFG/prd.md:9,16` 与 `WFG/design.md:12,20` 已统一归属 P2，消除了上一轮的阶段冲突。

**仍未闭环的 High 缺陷**：

1. **`onDevice` 的 HTTP/ATS 策略在 `WFG/design.md` 内部出现三方自相矛盾**：
   - `WFG/design.md:53`：“`onDevice` 只接受字面回环 HTTPS，**HTTP 全部停用，含 `localhost`、`::1` 和 `127.0.0.1`**，`Info.plist` 现有 ATS 例外限既有探针。”
   - `WFG/design.md:66`（新修订）：“`onDevice` 仅限 loopback IP 的 HTTPS **或受 `Info.plist` 明确列出的 loopback HTTP**……`Info.plist` 例外只覆盖 `127.0.0.1`，IPv6 loopback 的 ATS 行为必须在发布检查中明确为 blocked 或单独声明”。
   - `WFG/design.md:12`：“P0 的 `GatewayURLPolicy` 复用 `LoopbackURLPolicy`……ATS 保持现有 `127.0.0.1` 例外，`localhost`/`::1` HTTP 在未完成发布签署前 BLOCKED。”
   - 核对仓内实际代码：`apps/mac-devpilot/Apps/MacDevPilot/Info.plist:25-35` 仅对 `127.0.0.1` 开启 `NSExceptionAllowsInsecureHTTPLoads = true`（不含 `NSAllowsLocalNetworking`，不含 `localhost`/`::1`）；`ConfigurationValidation.swift:183-212` 的 `LoopbackURLPolicy` 同时放行 `http`/`https` 下的 `localhost`、`::1` 和整个 `127.0.0.0/8`，且**拒绝所有远端主机**。
   - 结果：实现者无法判断 `http://127.0.0.1` 究竟是允许（`:12,66`）还是禁绝（`:53`）；`::1` 究竟是未定（`:66`）还是 blocked（`:12,53`、`WFG/implement.md:33`）；以及 `GatewayURLPolicy` 究竟如何“复用”只允许回环的 `LoopbackURLPolicy` 来支持远端 HTTPS。
2. **三态 `TrustClass` 枚举与 Strict 防中继不变量被新修订破坏**：
   - `WFG/design.md:53` 与上游已签署合同 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:237-240` 明确采用用户显式分类的三态：**`onDevice` / `privateGateway` / `publicCloud`**（区分私网主机+地址授权与公网排除私网，且 Strict 要求核验本地模型及无转发证据，显式阻断未知中继、代理、仅用户声明及 `:cloud`）。
   - `WFG/design.md:66`（新修订）改写为**“机械三态判定”**：**`onDevice` / `remoteTLS` / `blocked`**。这不仅与同文件 `:53` 的三态枚举名直接冲突、静默丢弃了 `privateGateway` vs `publicCloud` 隔离，更严重的是把 `onDevice` 退化为纯 URL 形态判定（“loopback IP 的 HTTPS 或 `Info.plist` 列出的 loopback HTTP”），直接击穿 `:53` 防止本地 Ollama `:cloud` 或 `127.0.0.1` 反向代理绕过 Strict 门禁的核心安全防线。
3. **单一常量引用合同未兑现 & 重试范围细节残留歧义**：
   - `WFG/design.md:67` 强制要求“所有 PRD、design、implement、jsonl 和验收报告必须引用同一常量 `GatewayLimits.maxRequestBytes = 16_384`”，但 `WFG/prd.md`、`WFG/implement.jsonl`、`WFG/check.jsonl` 与 `WFG/research/local-bot-plan-summary.md` 均未出现该常量（`WFG/prd.md` 甚至未写 16 KiB）。
   - `WFG/design.md:12,65` 泛称“重试最多 1 次”，而 `:57` 限定“仅模型列表（`GET /v1/models`）瞬时 5xx 可重试一次”。应在 `:65` 与 `WFG/implement.md:32` 显式统一：非幂等 `POST /v1/chat/completions` 严禁自动重试或写明唯一允许条件。

---

### 2.3 维度三：预览同一 descriptor 身份链与硬链接 / TOCTOU（对应旧 High B-06）— **OPEN (High)**

**已闭环部分**：
- `FSP/design.md:27,59` 明确引入逐段 `openat + O_NOFOLLOW`、`fstat` 同设备比对、仅针对普通文件 `nlink > 1` 的硬链接限制，以及 P1 预览复用同一 descriptor chain 执行身份复核、硬排除、限长 UTF-8 读取、脱敏与读取后复核（禁止传原始 URL 给预览器）。
- `FSP/design.md:38-39` 明确了不可移除的硬排除列表及 `NSWorkspace` 末次检查后残余 TOCTOU 窗口。

**仍未闭环的 High 缺陷**：

1. **路径遍历算法在 `FSP/design.md` 内部自相矛盾**：
   - `FSP/design.md:21` 仍保留旧文案：“所有路径先标准化，**再解析符号链接**并按 path components 判定边界……枚举逐段 `lstat`”。
   - `FSP/design.md:27` 改为：“先检查原始分量……再从已验证目录描述符逐段 `openat + O_NOFOLLOW`、`fstat` 比对同设备，**拒绝所有符号链接**”。
   - “解析符号链接”与“`O_NOFOLLOW` 拒绝所有符号链接”完全互斥，必须在文档中删除 `:21` 的旧表述并冻结唯一判定顺序（原始分量校验 → 锚定已验 root dirfd → 逐段 `openat(O_NOFOLLOW)` + `fstat` 同设备 + 每级分量规范化/大小写折叠硬排除 → 节点类型与 `nlink == 1` 检查）。
2. **硬排除可否由用户移除在同文件内部矛盾**：
   - `FSP/design.md:18` 仍称“默认排除应用支持目录中的凭据、Keychain 导出、构建缓存和 `.git` 等敏感/高噪声目录，**排除清单可配置**且必须显式展示”，未区分“不可移除的敏感硬排除”与“仅可追加的用户排除”（与 `:27,39` 冲突）。
3. **P0/P1 预览边界、脱敏失败语义与打开类型校验未闭合**：
   - `FSP/design.md:4`（“第一阶段……支持……预览”）与 `FSP/implement.md:12`（阶段 2 原生接入写“预览和焦点恢复”）仍将预览放在 P0 主流程，与 `FSP/design.md:10,48,62` 及 `FSP/implement.md:22,26`（P0 零正文读取、仅元数据；P1 预览 BLOCKED）冲突。
   - `FSP/design.md:27` 写脱敏“**失败退回元数据**”，而 `:59` 写“任一检查失败返回 **typed `previewUnavailable`，不得回退到 URL 或正文**”。需明确统一为：底层 provider 返回 typed `previewUnavailable`（零正文字节返回），UI 层捕获该错误并仅展示既有元数据卡片。
   - `FSP/design.md:25` 规定“拒绝……可执行文件打开。仅允许普通文本、图片和 PDF 文档打开”，但未冻结 P0 在“零正文读取”约束下如何判定非可执行与允许类型（须明确基于 `fstat` 普通文件 + 无执行权限位 `st_mode & 0o111 == 0` + 非 bundle 目录 + 显式 UTType 白名单）。
   - 未明确普通文件 `nlink > 1` 在枚举阶段被跳过时是否计入 skipped 并触发 `incomplete` 状态（与 2.4 性能夹具含 1% `nlink > 1` 直接耦合）。
4. **负面矩阵编号冲突**：
   - `FSP/design.md:60` 与 `FSP/implement.md:27` 将 12 项路径/硬链接/TOCTOU 负面矩阵命名为 **`R-01..R-12`**，与 `FSP/implement.md:16` 同文件引用的 `docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md` 资源验收 **`R-01..07`** 发生直接命名空间冲突（建议安全矩阵改名为 `FS-SEC-01..12`）。

---

### 2.4 维度四：性能 fixture / 证据合同（对应旧 High B-07）— **OPEN (High)**

**已闭环部分**：
- `FSP/design.md:32,34,61` 已明确索引快照上限（100,000 条或 64 MiB 先到为准）、冷/热采样量（`N=30`）、单结果名/路径 UTF-8 ≤ 8 KiB、报告输出路径及记录 `phys_footprint`、样本数、失败样本与 `commit SHA`。
- `FSP/implement.md:16` 已补充 `docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md R-01..07` 资源验收引用。

**仍未闭环的 High 缺陷**：

1. **同一文档内存在两套互相矛盾的 10 万文件 fixture 拓扑与心跳指标**：
   - `FSP/design.md:36`：“**夹具为 100 个目录各 1000 个中英文混合短文件名**，另测深层树与超限……**冷建 p95 目标 15 秒内**……**主线程 100ms 心跳不得连续丢两次**。”
   - `FSP/design.md:61`：“**性能 fixture 固定为 100,000 个文件，深度 8、最大扇出 256、Unicode 名称 10%、目录 symlink 2%、普通文件 nlink>1 1%、硬排除命中 5%**。冷启动重建 N=30，热查询 N=30……**heartbeat 间隔≤100ms**。”
   - 矛盾点：(a) 100 目录 × 1000 文件（深度 2、扇出 1000）与“深度 8、最大扇出 256”在数学上互斥；(b) `:61` 丢掉了 `:36` 的冷建 p95 ≤ 15 秒预算；(c) `:61` 的“heartbeat 间隔 ≤ 100ms”要求单次 100ms 定时周期零抖动，既不现实又与 `:36` 的“不得连续丢两次”直接冲突；(d) `:61` 中有 2% dir symlink + 1% `nlink>1` + 5% 硬排除 = 8% 跳过项，未明确 100,000 是磁盘总项数还是跳过后入索引的有效条目数，以及基准树是否预期进入 `incomplete` 状态。
2. **验收命令环境前置与跨架构门禁仍未闭合**：
   - 上一轮 `08-referee-verdict.md:13` 明确指出的 **`swift-format` 环境前置 / `NOT_RUN` 规则**（对应 `PHASE0-HANDOFF.md:48` 本机未安装 `swift-format` 的事实）在 `FSP/implement.md:16` 中仍然缺失。
   - `FSP/design.md:61` 要求“统一记录 macOS 14 arm64 与 Intel”，而 `FSP/implement.md:16` 写“macOS 14、Intel 单独留证”，未明确：本机当前 macOS arm64 与 macOS 14 / Intel 是否各自独立满足 p95 门禁，以及无对应硬件时如何在 `performance.json` 规范标记 `NOT_RUN`（而非静默省略）。
   - `FSP/implement.md:16`（资源 `R-01..07`）与 `:27`（安全矩阵 `R-01..R-12`）编号碰撞，且安全矩阵证据文件名/schema 未与 `performance.json` 区分定义。

---

### 2.5 维度五：跨任务 DTO 与敏感上下文（对应旧 High B-03/B-04/R2-006 及 R2-003）— **OPEN (High)**

**已闭环部分**：
- 两任务均已明确 `FileSearchReading` / `FileSearchQueryDTO` / `FileSearchResultDTO` 由 W0 在 P0 先行定义冻结，P1 再由文件搜索提供实现并接入 Workflow；且明确文件搜索结果携带 `ActionOrigin.fileSearch` 并在网关侧二次 fail-closed。

**仍未闭环的 High 缺陷**：

1. **`FileSearchResultDTO` 字段契约在三处互不一致（直接导致跨任务编译/协议破坏）**：
   - `WFG/design.md:50`：输出**限**“不透明 ID、显示名、类型、`generation`、`origin` 与敏感级别”（刻意省略路径、`rootID`、`FileIdentitySnapshot`、`localOnly`）。
   - `WFG/design.md:64`（新修订）：字段**必须包含** `rootID`、`generation`、`ActionOrigin`、`sensitiveClass`、`FileIdentitySnapshot` 和 **`localOnly`**，“网关拒绝缺少这些字段的 file-search origin”。
   - `FSP/design.md:59`（新修订）：列出 `rootID`、`generation`、`ActionOrigin.fileSearch`、`FileIdentitySnapshot` 和 `sensitiveClass`——**漏掉了 `WFG/design.md:64` 强制校验的 `localOnly` 字段**！
2. **`FileSearchReading` 协议职责范围跨任务冲突**：
   - `WFG/design.md:50` 将 `FileSearchReading` 定义为仅含单个只读查询方法 `search(FileSearchQueryDTO) async throws -> [FileSearchResultDTO]` 的跨任务桥接协议。
   - `FSP/design.md:59` 将 `FileSearchReading` 宣称为覆盖 **result / preview / action** 的“唯一读取边界”（要求 P1 本地预览也走 `FileSearchReading`），但两份文档均未在 `FileSearchReading` 上定义 `preview` 或 `validate` 方法，且 `FSP/implement.md:4` 仍并行定义 `FileSearchProvider`、`PreviewProvider`、`FileActionExecutor`。
3. **敏感上下文禁止外发策略被新写入的摘要文件与机械 TrustClass 双重弱化**：
   - `WFG/research/local-bot-plan-summary.md:8`（01:17 新建，已被 `WFG/implement.jsonl:2` 与 `check.jsonl:2` 注入）写入：
     > `Sensitive origins remain local-only unless policy explicitly authorizes a typed proposal.`
     该句把 **Phase 1c 本地动作审批（`ProposalDTO`）** 误写成了 **允许敏感来源绕过 `local-only` 出站的例外条件**，直接违背 `WFG/design.md:55`（文件名、路径、预览、剪贴板、日志、截图一律归 Strict，禁止发往非 `onDevice` 远端）和 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:240`。
   - 叠加 2.2 中 `WFG/design.md:66` 将 `onDevice` 退化为机械 loopback URL 判定，敏感文件搜索上下文不再受“禁止发往本地 `:cloud` / 未知回环中继”的硬保障。

---

## 3. 上一轮 Medium / 治理与上下文索引核查

| 类别 | 当前状态 | 核查证据 |
| --- | :---: | --- |
| **B-02 / R2-009（Track B S3）** | **规划层已闭环（S3 本身保持 BLOCKED/needs-decision）** | `WFG/design.md:7,60,69` 与 `WFG/implement.md:16,28,34` 一致排除实现并列齐五项签署前提。 |
| **R2-015（`@bot` 20 轮 / 凭据状态机 / `EXP-01` / `CR-L2-006/007`）** | **基本闭环（微瑕）** | `WFG/design.md:14,55`、`WFG/implement.md:25,34` 已补齐阻塞门禁与核心生命周期；仅 `export-deny`/`migrate` 状态名可在 `:55` 补全一句。 |
| **R2-017（IME / 空格 / 键盘矩阵）** | **部分闭环（受维度一命令词冲突阻塞）** | `FSP/design.md:45-46,55` 已补 IME、空格、导航键、`⌘C` transienttype/自写标记与焦点交还；但需与统一面板 `/find ` 路由消歧。 |
| **R2-013 / R2-014 / R2-020（JSONL 与 Research 卫生）** | **仍未闭环 (Medium)** | `FSP/implement.jsonl` 与 `FSP/check.jsonl` 仍停留在 `00:08` 未更新；两任务的 `check.jsonl` 均未引用 `08-referee-verdict.md` 与 `adversarial-audit-ledger.md`；两任务的 `implement.jsonl` 均未交叉引用对方 `design.md` 及 `docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md`；`FSP/research/codex-file-search.md:69,104-111,148,156,166` 仍含旧 bookmark/独立面板方案；两份 `prd.md` 仍写死审计供应商且缺严重度与轮次路径口径。 |
| **R2-012（开源许可台账）** | **仍未闭环 (Medium)** | `WFG/design.md:17` 仍缺 Flowise、n8n、HKUDS/nanobot、morluto/rea 的 URL/commit/LICENSE hash 与禁装条款。 |
| **R2-019 / R2-021（跨任务信任面总账与签署）** | **needs-decision (Medium)** | `FSP/design.md:25` 与 `WFG/design.md:38-45` 已分别说明，但尚未合并为单一跨任务信任面签署台账并落盘签署人。 |

---

## 4. 解除 `REVISE` 进入 `APPROVE` 的最小修订清单

修订时**禁止仅在文末追加新段落**，必须原地删除/改写上文矛盾条款，使两任务文档内部及跨任务完全自洽：

1. **A′ 入口与热键唯一化**：
   - 删除 `FSP/design.md:58` 中“`⌃Space`”错误断言，改写为：`GlobalHotKeyRegistry` 复用现有 `ClipboardPreferences` 中用户配置的唯一全局热键（默认 `nil`、保留 `ClipboardHotKey.isValid` 对 `⌃Space` 等系统冲突键的拒绝语义），不注册第二个全局热键。
   - 统一两任务命令前缀为精确命令词 + 尾随空格：`/svc `、`/port `、`/tool `、`/find `、`/wf `、`@bot `（对齐 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:147`），明确进入 `/find ` 模式后与子命令 `open `/首字符空格的消歧规则。
   - 在 `WFG/design.md:7,25` 与 `WFG/implement.md:4` 明确 P0 无 per-workflow 全局热键（仅统一面板内 `/wf ` keyword 与菜单触发）。
2. **网关 ATS 与三态 TrustClass 唯一化**：
   - 在 `WFG/design.md:12,53,66` 删除自相矛盾段落，统一保留上游签署的三态枚举 **`onDevice` / `privateGateway` / `publicCloud`**（未分类默认拒绝），明确 Strict 必须校验“字面回环 + 本地模型/无转发证据 + 非 `:cloud` + 无代理”，绝不以纯 URL 机械放行 `onDevice`。
   - 对 `http://127.0.0.1` 做出唯一二选一决策（推荐与 `:53` 对齐：网关全面禁用 HTTP，仅允许 HTTPS，`Info.plist` 现有 `127.0.0.1` 例外仅限既有 `LoopbackHTTPProbe`；或明确声明网关 P0 允许且仅允许 `http://127.0.0.1`，彻底禁用 `localhost`/`::1` HTTP），并说明 `GatewayURLPolicy` 仅复用 `LoopbackURLPolicy` 的 URL 语法校验而非其主机白名单。
   - 将 `GatewayLimits.maxRequestBytes = 16_384` 及“仅 `GET /v1/models` 瞬时 5xx 可重试 1 次”同步到 `WFG/prd.md`、`WFG/design.md`、`WFG/implement.md` 与 `local-bot-plan-summary.md`。
3. **预览 descriptor 链、硬排除与负面矩阵唯一化**：
   - 改写 `FSP/design.md:21`，删除“解析符号链接”与单独 `lstat` 描述，统一为 `:27` 的原始分量检查 → 已验 root dirfd → 逐段 `openat + O_NOFOLLOW` + `fstat` 同设备 + 大小写折叠硬排除 + 普通文件 `nlink == 1` 检查；明确跳过项如何触发 `incomplete`。
   - 改写 `FSP/design.md:18` 区分“不可移除的敏感硬排除”与“仅可追加的用户排除”。
   - 改写 `FSP/design.md:4` 与 `FSP/implement.md:12`，把正文预览彻底归入 P1；统一 `:27` 与 `:59` 为“provider 返回 typed `previewUnavailable`，UI 仅保留元数据卡片且零正文读取”；明确 P0 打开白名单通过 `fstat`（普通文件、无执行位、非 bundle）+ UTType 零正文判定。
   - 将路径安全负面矩阵重命名为 `FS-SEC-01..12`，消除与资源验收 `R-01..07` 的编号冲突。
4. **性能 fixture 与验收命令唯一化**：
   - 删除 `FSP/design.md:36` 的旧平铺拓扑与冲突心跳句，与 `:61` 合并为唯一拓扑定义（明确深度 8、最大扇出 256、100,000 计磁盘总数还是有效索引数、冷建 p95 ≤ 15s、热查首批 ≤ 300ms / 增量 ≤ 100ms、主线程 100ms 心跳不得连续丢两次、明确 `macOS 14 arm64` 与 `Intel` 独立记录及无硬件时的 `NOT_RUN` 字段规范）。
   - 在 `FSP/implement.md:16` 补充 `swift-format` 环境前置与缺失时标 `NOT_RUN` 规则，并区分 `performance.json` 与 `security-matrix.json` 证据路径。
5. **跨任务 DTO 与敏感上下文唯一化**：
   - 在 `WFG/design.md:50,64` 与 `FSP/design.md:59` 冻结完全一致的 Swift 级别 DTO 字段与方法签名：明确 `FileSearchReading` 仅负责跨任务只读查询（`search(FileSearchQueryDTO) async throws -> [FileSearchResultDTO]`），本地 P1 预览协议由 `FSP` 的 `FilePreviewReading`（复用同一 descriptor chain 与 `FileIdentitySnapshot`）承担，或显式把 `preview` 纳入 `FileSearchReading` 并说明 Workflow 不得调用；对齐 `FileSearchResultDTO` 字段清单（统一是否包含 `localOnly`、`rootID`、`FileIdentitySnapshot`）。
   - 修正 `WFG/research/local-bot-plan-summary.md:8`，明确敏感来源（clipboard/log/screenshot/file-search）始终仅限 `onDevice`，`ProposalDTO` 仅用于本地确定性动作审批、绝不放行敏感数据出站。
   - 同步更新 `FSP/implement.jsonl`、`FSP/check.jsonl`、`WFG/implement.jsonl`、`WFG/check.jsonl`，补入跨任务 `design.md`、`docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md` 及本轮审计台账引用。

---

*本报告仅审计规划一致性与可执行性，不代表任何业务实现、静态检查或运行验收已完成。*
