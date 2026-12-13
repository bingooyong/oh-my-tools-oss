# Round 1 Blue Team 架构审计报告

- **审计角色**: Blue Team 架构审计员（Antigravity / Gemini 4 Neon）
- **审计日期**: 2026-12-12
- **基线核验**: `main @ 1e0286bb6e8c3f38a2f7eb1c0d0c67edfcc51d91`（与 `.trellis/tasks/12-12-alfred-audit-baseline.md:4` 一致；工作区既有 `.qoder/repowiki/**` 脏改未触碰，未修改任何业务代码）
- **审计范围**:
  - `.trellis/tasks/12-12-alfred-audit-baseline.md`
  - `.trellis/tasks/12-12-alfred-file-search/{prd.md,design.md,implement.md,implement.jsonl,check.jsonl,task.json,research/*.md}`
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/{prd.md,design.md,implement.md,implement.jsonl,check.jsonl,task.json,research/*.md}`
  - 源码与既有基线交叉核验：`apps/mac-devpilot/**`、`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`、`docs/mac-devpilot/PHASE0-HANDOFF.md`、`.trellis/spec/mac-devpilot/native/{index,contracts,processes,clipboard,release}.md`
- **最终裁决**: **REVISE**（7 High / 3 Medium / 1 Low）

---

## 1. 四维审计总览

| 审计维度 | 判定 | 核心结论 |
| :--- | :---: | :--- |
| **1. 范围可实现性** | **FAIL** | Task 1 强制使用 `security-scoped bookmark`，但 `MacDevPilot` 是无沙箱/无 entitlements 的原生开发工具，运行时必败或破坏既有服务控制（`B-01`）；Task 2 未处理 `Info.plist` ATS 仅放行 `127.0.0.1` 的现状，`http://localhost`/`[::1]` 端侧网关无法连通（`B-05`）；Task 1 `/` 与 `~` 语义与“仅授权根目录”冲突，且冷枚举 10 万文件无法满足排序后 `p95 <= 300ms`（`B-06`, `B-07`）。 |
| **2. 与现有模块及 Phase 0 安全预算一致性** | **FAIL** | Task 2 把已明确划归 Track B `S3` 的定时器/自动化、剪贴板/文件触发器直接塞进实施阶段 3，违背 2026-12-10 已签署的 `Q-01..Q-12` 与 Phase 1b 攻击面预算（`B-02`）；两任务面板/热键/设置页设计与 `Q-01` (`A′`)、`CombineLatest4` 仲裁及 `SettingsPane` 400pt 分段控件直接冲突（`B-04`）；Task 2 依赖不存在的 `ConfirmationArbiter`，并忽略 `EXP-01 NOT_RUN` 与 Phase 0 L2 残余 `CR-L2-006/007`（`B-03`）。 |
| **3. 依赖明确性** | **FAIL** | Task 2 假定 `ConfirmationArbiter` 已存在（`B-03`）；Task 2 Stage 3 调用“本地文件搜索”却未定义跨任务 Core 协议与顺序依赖（`B-04`）；两任务的 `implement.jsonl`/`check.jsonl` 均遗漏 `clipboard.md`、`release.md`、`PHASE0-HANDOFF.md`、`SECURITY.md` 等强制合同（`B-10`）。 |
| **4. 验收可证伪性** | **FAIL** | Task 2 缺少全部量化上限（manifest/节点/边/变量/body 字节/重试/超时），无法证伪（`B-07`）；Task 1 10 万文件基准缺少冷热缓存/目录拓扑/排序口径/样本量 `N` 定义，且要求本机未安装的 `Swift format`（`B-07`）；两任务均未纳入 `R-01..R-07` 资源门禁（`phys_footprint` / 空闲 CPU），且缺少研究阶段要求的五列 REA 行为映射表（`B-11`）。 |

---

## 2. 缺陷清单（Findings）

### B-01 [High] — Task 1 强制要求 Security-Scoped Bookmark，与无沙箱/无 Entitlements 的 MacDevPilot 架构根本冲突

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/design.md:7`（`FileSearchRoot 持有稳定 ID、用户选择的 URL、bookmark 数据...`）
  - `.trellis/tasks/12-12-alfred-file-search/design.md:18`（`持久化 security-scoped bookmark，使用期间成对调用 start/stopAccessingSecurityScopedResource`）
  - `.trellis/tasks/12-12-alfred-file-search/implement.md:4,11`
  - 参考研究已明确标为未验证项：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:69,156`
- **核验事实**:
  - `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:114-117` 未配置任何 `CODE_SIGN_ENTITLEMENTS`，仓库内不存在任何 `.entitlements` 文件；
  - `apps/mac-devpilot/scripts/build-app.sh:57-66` 与 `.trellis/spec/mac-devpilot/native/release.md:29` 明确签名不带 entitlements；
  - `MacDevPilot` 必须运行在 **非 App Sandbox** 环境下，才能执行 `tmux`、`colima`、`lsof`、`DevPilotRunner` 及跨进程 `SafeProcessTerminator`。
- **影响**: Phase 1/2 根目录持久化在运行时直接报错不可实现；若为满足该设计强行开启 App Sandbox，将一次性摧毁现有全部服务托管与端口管理功能。
- **反例**:
  - 在无 `com.apple.security.app-sandbox` 与 `com.apple.security.files.bookmarks.app-scope` 的当前 `MacDevPilot.app` 中，用户经 `NSOpenPanel` 选定 `~/Code` 后调用 `url.bookmarkData(options: .withSecurityScope, ...)`，macOS 直接抛出 `NSCocoaErrorDomain Code=256`，导致所有根目录授权均失败；反之开启 App Sandbox 后，`LocalServiceCatalogRuntime` 与 `LsofListenerScanner` 立即因沙箱拒绝 `exec`/`lsof`/跨目录访问而瘫痪。
- **修复**:
  1. 在 `design.md:7,18` 删除强制 `security-scoped bookmark` 要求，明确 `MacDevPilot` 保持非沙箱形态；
  2. 改用标准非沙箱 `URL.bookmarkData(options: [], ...)`（用于追踪重命名/卷身份）+ 规范化 `realpath`/device+inode 校验 + 应用层显式授权根白名单；
  3. 对受 macOS TCC 保护的目录（Desktop/Documents/Downloads/iCloud Drive）按 `EPERM`/`NSFileReadNoPermissionError` 进入 `permissionDenied` 并引导用户前往系统设置授权。

---

### B-02 [High] — Task 2 将 Track B `S3` 定时器与事件触发器塞入实施范围，直接违背已签署的 `Q-01..Q-12` 与 Phase 0/Track A 安全预算

- **位置**:
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:7`（`触发器分为关键词、热键、剪贴板/文件事件和定时器`）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:20`（`P1 是定时自动化、文件搜索调用、导入导出和节点 UI`）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:13-16`（阶段 3 实现导入、文件搜索调用、定时器及运行记录）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/prd.md:4,19`
- **核验事实**:
  - `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:42,125,133,266,292` 记录项目所有者已于 `2026-12-10` 签署 `Q-01..Q-12`：
    - Track A 明确非目标：`禁用 Cron/Heartbeat`（`:42,125`）；
    - **`S3` 定时触发与 Precheck 属于 Track B 条件准入轨**（`:133`），必须在 Track A 1b 稳定发布后单独立项，并先定义时区/DST/租约/`fail-closed` 冲突语义与独立合规签署；
    - Phase 1b 攻击面预算硬上限为 `Outbound = 1 (单 HTTPS), Inbound = 0, Subprocess 种类增量 = 0, 确认面 <= 3`，且内存历史 `<= 20 轮、不落盘`（`:266`）。
  - 同时 `design.md:20` 将定时自动化/导入导出标为 `P1`，但 `implement.md:13-16` 未做阶段门控隔离，直接将其纳入同一任务的阶段 3。
- **影响**: 绕过项目所有者签署边界，提前引入高风险后台调度、睡眠唤醒漂移、剪贴板事件自动触发外发等 Track B 攻击面，破坏 Phase 0/Track A 的攻击面预算与单调演进顺序。
- **反例**:
  - 开发者按 `implement.md:14-16` 落地剪贴板事件触发器与定时 Workflow：用户在未完成 Track A 1a/1b 稳定性门禁与 `S3` 时区/DST/租约设计前，就能导入一个绑定剪贴板事件或定时触发的 Workflow，使 App 在后台持续轮询/定时唤醒并增加未审批的自动触发链路，直接违反 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:42,133,266`。
- **修复**:
  1. 将 `implement.md` 收敛至 **P0（对齐 Track A Phase 1b/1c 预算）**：仅包含显式触发的确定性任务、单一 OpenAI-compatible 网关适配器、Keychain 凭据抽象、`EgressGate`、取消/超时与内存态审计；
  2. 将定时器/自动化（`S3`）、剪贴板/文件事件自动触发、外部 Workflow 图导入导出明确移出 `implement.md` 阶段 1–3，标为 Track B 后置任务并列出硬解锁条件（Track A 1b 稳定 + 时区/DST/睡眠唤醒/租约 `fail-closed` 规范 + 业主新增合规签署）；
  3. 同步对齐 `design.md:7,20` 与 `implement.md` 的阶段切分。

---

### B-03 [High] — Task 2 宣称依赖“既有 `ConfirmationArbiter`”，忽略该模块不存在以及 `EXP-01 NOT_RUN` / L2 残余缺陷

- **位置**:
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:9`（`高危动作进入既有 ConfirmationArbiter，Return 不能绕过确认`）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:9,22`（`实现 Keychain/fake credential store`；`依赖 Phase 0 secret scanner/redactor 和现有 CommandPolicy/ConfirmationArbiter`）
  - 对比同任务研究证据：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/research/codex-repo-architecture.md:13,33,65-66`
- **核验事实**:
  - 源码核验（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/` 与 `apps/mac-devpilot/Apps/MacDevPilot/`）：**仓库中不存在 `ConfirmationArbiter`**，也不存在 `GlobalHotKeyRegistry`、`QuickCommandPanel`、`EgressGate`、`ActionOrigin` 或 `CredentialStore`；当前仅有分散的 3 处局部确认态（`ServiceCatalogModel.pendingStop`、`PortsViewModel.pendingConfirmation`、`PortsSettingsDraft.recoveryConfirmation`）。
  - `docs/mac-devpilot/PHASE0-HANDOFF.md:47` 与 `.trellis/spec/mac-devpilot/native/release.md:30` 明确：`EXP-01`（`self-signed` 连续重编 Keychain ACL 弹窗实测）仍为 **`NOT_RUN`**，且 `build-app.sh` 默认仍为 `adhoc`。
  - `docs/mac-devpilot/PHASE0-HANDOFF.md:31,65` 明确：Phase 0 L2 `ClipboardSecretScanner` 仍遗留 2 条 Medium 缺陷——`CR-L2-006`（`token_mode=supersecretpass` 命中短词配置豁免）与 `CR-L2-007`（OpenAI/Anthropic 规则要求含数字，全字母 key 未单独命中）。
- **影响**: 实施阶段出现虚假前置依赖导致无法接线或私建第 4 套模态确认面（违背 `SEC-015` 确认面 `<= 3` 预算）；在 `EXP-01` 未跑通前落地生产 Keychain 会复现 `SEC-001` 重编反复弹窗；直接复用当前 L2 扫描器放行出站会漏放全字母 OpenAI/Anthropic Key。
- **反例**:
  - 开发者按 `implement.md:22` 查找 `ConfirmationArbiter` 无果，临时在 Workflow 面板里新写一个独立确认弹窗，导致同时可出现服务停机 + 端口终止 + Workflow 确认重叠；同时默认 `adhoc` 重编 App 后，每次构建都因 `cdhash` 漂移触发 Keychain 访问弹窗，且全字母合成 OpenAI key 绕过 `ClipboardSecretScanner`（`CR-L2-007`）被直接送往外部网关。
- **修复**:
  1. 修正 `design.md:9` 与 `implement.md:22`：明确 `ConfirmationArbiter` 尚未实现，必须在 Phase 1a 前置任务中交付或作为 Task 2 Stage 1 的显式前置模块先冻结并统一接入既有服务/端口确认槽；
  2. 将 `EXP-01`（使用 `--signing-profile self-signed` 在交互式 GUI 会话连续重编 2 次验证 0 次重复弹窗）列为生产 Keychain 凭据存储的阻塞门禁；
  3. 将收口 `CR-L2-006` 与 `CR-L2-007` 列为 `EgressGate` 复用 `ClipboardSecretScanner` 规则集的前置条件。

---

### B-04 [High] — 跨任务架构冲突：独立面板/多热键违背 `Q-01` (`A′`) 契约、窗口仲裁缺口、设置分段控件溢出与跨任务协议未定义

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/design.md:11` & `implement.md:10-11`（注入独立 `FileSearchModel`、`FileSearchPanelController`、新增设置 pane）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:7` & `implement.md:14-15`（热键触发、workflow UI、常用任务包含 `本地文件搜索调用`）
  - `.trellis/tasks/12-12-alfred-file-search/research/codex-repo-architecture.md:15,78`
- **核验事实**:
  - **热键与入口冲突**: `Q-01`（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:120,144-152,292`）已签署采用 `A′` 单热键融合 `QuickCommandPanel` + 唯一 `GlobalHotKeyRegistry`；而当前源码 `apps/mac-devpilot/Apps/MacDevPilot/ClipboardHotKey.swift:95-182` 的 `SystemClipboardHotKey` 仅支持单组 `EventHotKeyID`（硬编码 `signature = 0x4450_4342`），并不具备多热键注册表能力。
  - **模态仲裁缺口**: `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:184-207` 仅对 `clipboardPanel` 做了 `showClipboard()` 守卫与 `CombineLatest4` 关闭监听；新增 `FileSearchPanelController` 和 Workflow 面板未定义互斥关闭、焦点恢复冲突与对 Smart Break / 服务 / 端口 / 恢复确认面的让位机制。
  - **设置窗口 UI 溢出**: `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:124-131,182-187` 将 `SettingsPane.allCases`（现已 5 项：`通用/服务/端口/智能休息/剪贴板`）放入水平 `.pickerStyle(.segmented)` 且硬限制 `.frame(minWidth: 310, idealWidth: 365, maxWidth: 400)`。两任务各加 1 个 pane 后达 7 项，每项不足 57pt，必然发生中文标签截断。
  - **跨任务隐式依赖**: Task 2 `implement.md:15` 依赖调用本地文件搜索，但 Task 1 与 Task 2 均未定义共享 Core 协议（如 `FileSearchProviding`）、只读 DTO 或交付先后顺序，Task 2 `implement.jsonl` 也未引用 Task 1 任何文件。
- **影响**: 两任务合并进 `MacDevPilot` 时必然产生热键架构分叉、面板遮挡高危确认窗、设置页 UI 崩坏和跨模块接口返工。
- **反例**:
  - 用户打开 `FileSearchPanel` 时 Smart Break 休息遮罩或服务停机确认触发：`MacDevPilotApp.swift:192-207` 只关闭 `clipboardPanel`，`FileSearchPanel` 保持前置遮挡确认界面；同时打开设置窗时，7 个分段按钮被挤压在 `400pt` 内，`文件搜索`/`工作流` 文字全部变成省略号；此外 Task 2 阶段 3 尝试接入文件搜索时无共享协议可依赖。
- **修复**:
  1. 明确两任务与 `Q-01`（`QuickCommandPanel` + `GlobalHotKeyRegistry`）的关系：要么统一作为 `QuickCommandPanel` 的模式/Provider 接入，要么在重新获得所有者对 `Q-01` 的变更签署后再立项独立 `FileSearchPanel`，并先抽取公共 `PanelPresentationCoordinator` 与 `GlobalHotKeyRegistry`；
  2. 将 `SettingsWindowController.swift:182-187` 的导航升级方案（如左侧 Sidebar 或解除 `400pt` 限制的 Tab 结构）写入前置 UI 改造清单；
  3. 明确 Task 1 → Task 2 的单向 Core 依赖：由 Task 1 阶段 1 在 `DevPilotCore` 冻结只读 `FileSearchQuerying` 协议与 DTO，Task 2 仅在需要时依赖该只读协议并更新 `implement.jsonl`。

---

### B-05 [High] — Task 2 网关设计未对齐 `Info.plist` ATS 限制、`URLSession` 代理/重定向泄露面与 `responses` 协议分裂

- **位置**:
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:12,14`（`协议模式 chatCompletions|responses`，`只允许 HTTPS 或明确的本机 onDevice endpoint，禁止自动跟随跨主机重定向`，`完整序列化 body 做大小限制、敏感上下文检查和 SHA-256 绑定`）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:10-11`（仅列出 `OpenAI Chat Completions adapter`）
- **核验事实**:
  - `apps/mac-devpilot/Apps/MacDevPilot/Info.plist:25-35` 当前 ATS 仅对字面 `127.0.0.1` 配置了 `NSExceptionAllowsInsecureHTTPLoads = true`，**未放行 `localhost` 或 `[::1]`，也未配置 `NSAllowsLocalNetworking`**（对比 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:239`）；
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackHTTPProbe.swift:38,50-66,156-164` 采用 `localhost -> 127.0.0.1` 规范化 + `URLSessionConfiguration.ephemeral` + `connectionProxyDictionary = [:]` + 禁用 cookie/cache/credentialStorage + **拒绝一切重定向**；
  - `design.md:12` 仅“禁止自动跟随**跨主机**重定向”（默认 `URLSession` 同主机重定向可转发 `Authorization` 头或发生协议降级），且未要求禁用系统代理（`onDevice` 流量会被 Clash/公司代理劫持出网）与未覆盖 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:240,266` 的 Ollama `:cloud` 标签/回环中继阻断、不可逆每轮随机占位符及 `Text(verbatim:)` + BiDi/ANSI 清洗；
  - `design.md:12` 声明支持 `chatCompletions|responses`，但 `implement.md:10` 只实现 `Chat Completions adapter`，范围自相矛盾。
- **影响**: 本机 `http://localhost:11434`（Ollama 默认地址）等 `onDevice` 端点首次配置即因 ATS 报错不可用；启用系统代理或遇 302 重定向时敏感上下文/API Key 存在静默外泄风险；`responses` 协议交付归属不清。
- **反例**:
  - 反例 1：用户按 Ollama 文档填写 `http://localhost:11434` 为 `onDevice` 端点，App 发起 `/v1/models` 时直接被 ATS 拦截返回 `NSURLErrorAppTransportSecurityRequiresHTTPS (-1022)`。
  - 反例 2：用户开启全局 HTTP 代理并将 `http://127.0.0.1:11434` 配为 `onDevice`（或选择 `qwen3:cloud` 模型），若网关直接使用默认 `URLSession.shared.bytes(for:)` 而未清零 `connectionProxyDictionary` 与校验模型 `:cloud` 策略，剪贴板/日志上下文将经代理或云端转发泄露，违背 `Q-02` / `SEC-018`。
  - 反例 3：网关收到同主机 `302 -> http://...` 降级重定向，因设计仅禁止“跨主机重定向”而被允许，导致明文传输 `Authorization: Bearer`。
- **修复**:
  1. 在 `design.md:12` 明确独立 `ephemeral` `URLSession` 配置：禁用 cookie/cache/credentialStorage，**禁止一切自动重定向**（`willPerformHTTPRedirection` 一律返回 `nil`），对 `onDevice` 端点强制 `connectionProxyDictionary = [:]`、字面回环地址校验/规范化（`localhost -> 127.0.0.1` 或在 `Info.plist` 启用 `NSAllowsLocalNetworking` 且严禁 `NSAllowsArbitraryLoads`），并落实 Strict 模式拦截 `:cloud` 远程模型标签与非本机转发；
  2. 在 `design.md:14` 补齐 `EgressGate` 完整合同：`16 KiB` 完整序列化 JSON body 上限、不可逆每轮随机占位符（`<REDACTED_SECRET_#N>`）、`Text(verbatim:)` + 控制字符/BiDi/ANSI 清洗、用户审批与 `SHA-256` 一致性绑定、单在途请求、最多 1 次退避重试；
  3. 明确 `responses` 协议归属：P0 仅冻结配置枚举并实现 `chatCompletions`（对 `responses` 返回显式 `unsupportedProtocolMode` 错误），将 `responses` 实现与测试明确归入 P1/P2，或在 `implement.md:10,19` 补全其实现与验证。

---

### B-06 [High] — Task 1 查询语义（`/`、`~`）与“仅授权根目录”矛盾，且缺少符号链接逃逸与敏感文件自动预览防护

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/design.md:4,9,10,18`（`第一阶段只搜索用户明确授权的根目录`；`解析 /、~、相对路径、* 前缀通配`；`排除应用支持目录中的凭据、Keychain 导出、构建缓存和 .git`）
  - `.trellis/tasks/12-12-alfred-file-search/implement.md:4-6`
  - 对比研究文档接口命名不一致：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:78-108`
- **核验事实**:
  - `MacDevPilot` 无沙箱，进程在 OS 层面可直接枚举 `/` 与 `~`。`design.md:9` 要求支持 `/` 和 `~` 导航，但未定义当 `/` 或 `~` 不在已授权根目录列表中时的行为边界；
  - `design.md:18` 仅排除敏感**目录**（`应用支持目录中的凭据、Keychain 导出、构建缓存、.git`），未排除授权开发目录内极常见的敏感**文件**（`.env*`、`*.pem`、`*.key`、`*.p12`、`id_rsa*`、`.npmrc`、`credentials.json`），且未要求文本预览接入 Phase 0 `ClipboardSecretScanner`/`DiagnosticRedactor`，也未要求图片预览遵循 `.trellis/spec/mac-devpilot/native/clipboard.md:26` 的 off-main ImageIO 位图物化；
  - `design.md:10` 要求动作前“重新验证 root、URL 身份、权限和符号链接边界”，但未声明枚举期是否禁止跟随目录符号链接，也未像 `.trellis/spec/mac-devpilot/native/processes.md:30` 那样诚实记录 `NSWorkspace.open`/`activateFileViewerSelecting` 基于路径调用的残余 POSIX TOCTOU 边界；
  - `design.md:7-10`（`FileSearchRoot`/`FileSearchResult`/`PreviewProvider`/`FileActionExecutor`）与 `research/codex-file-search.md:78-108`（`AuthorizedRoot`/`FileSearchItem`/`FilePermissionStore`）命名及 `generation` 签名均未对齐冻结。
- **影响**: 存在越界读取未授权目录、经符号链接逃逸至 `~/.ssh` 等敏感路径、以及箭头选中 `.env` 即自动在预览窗渲染/缓存真实密钥的风险。
- **反例**:
  - 反例 1：用户仅授权 `~/Code/demo`，在面板输入 `~/` 或 `/`；若按 Alfred 习惯直接列举 `~/`，无沙箱的 `FileManager` 将直接列出 `~/.ssh`、`~/.aws` 等未授权目录，彻底击穿 `design.md:4` 边界。
  - 反例 2：用户授权的 `~/Code/demo` 根目录存在 `.env` 和符号链接 `notes -> ~/.ssh/id_rsa`。用户浏览结果时选中 `.env`，`PreviewProvider` 按 `design.md:21` 自动读取最多 `256 KiB` 文本直接展示真实密钥；或跟随 `notes` 符号链接读取授权根外文件。
- **修复**:
  1. 冻结 `/` 与 `~` 在阶段 1 的严格语义：任何路径解析结果经 `realpath` 规范化后，必须严格落在某条已授权 `FileSearchRoot` 前缀之内；输入 `/` 或 `~` 仅筛选已授权根或其子路径，未授权时显示空态与“前往设置添加目录”引导，严禁直接枚举 `/` 或 `~`；
  2. 冻结符号链接策略：枚举期不跟随目录符号链接，任何 `realpath` 指向授权根外的符号链接一律拒绝预览与打开；并在设计中显式记录路径到 `NSWorkspace` 的残余 TOCTOU 边界；
  3. 增加默认敏感文件名/扩展名预览阻断清单（`.env*`、`*.pem`、`*.key`、`*.p12`、`*.kdbx`、`id_rsa*`、`.npmrc`、`.netrc`），命中时仅展示图标和元数据、绝不自动读取正文；普通文本预览接入有界脱敏/不落盘，图片预览遵循 `clipboard.md:26` 的 off-main ImageIO 降采样与 `totalCostLimit`；
  4. 在 `design.md` 中冻结统一的 Swift 6 `Sendable` 协议签名（统一 `generation: UInt64` 传递方式，消除与研究文档的命名分歧）。

---

### B-07 [High] — 两任务验收标准与性能/安全预算不可证伪，且包含冲突或本机缺失的校验门禁

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/design.md:8,15,21`（有界异步目录枚举 + 10 万文件树首批 20 条 `p95 <= 300ms`、增量 `<= 100ms`、缓存 `<= 64MiB`）
  - `.trellis/tasks/12-12-alfred-file-search/implement.md:16`（要求运行 `Swift format`，无具体命令）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:9,12,14`（无具体数值的 `大小/节点/边/变量上限`、`超时`、`大小限制`）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:11,19`（无具体数值的 `重试上限`、`manifest fuzz/limits`）
- **核验事实**:
  - **10 万文件冷枚举 vs 排序语义冲突**: `design.md:8` 选择“有界异步目录枚举”而非预先索引，但 `design.md:9` 要求排序（Name/Creation/Modified），`design.md:21` 要求 10 万文件树首批 20 条 `p95 <= 300ms`。对冷文件系统进行全量枚举并全局排序在 300ms 内物理不可达；若改为流式返回未排序前 20 条，则违背排序契约与确定性截断。此外未规定 10 万树的目录深度、冷/热缓存、`p95` 样本数 `N`、主线程 100ms 心跳断言（研究文档 `:117` 有但设计丢弃）及 `64 MiB` 的统计口径（`phys_footprint` 还是结构体估算）。
  - **缺失工具与未列真实命令**: `docs/mac-devpilot/PHASE0-HANDOFF.md:48` 明确本机未安装 `swift-format`；`apps/mac-devpilot/scripts/verify.sh:56-59` 明确 `all/contract/integration/ui` 返回 `BLOCKED (exit 2)`。两任务 `implement.md` 均未列出精确可执行命令（如 `apps/mac-devpilot/scripts/verify.sh unit` / `build` / `bundle`）。
  - **Task 2 零量化上限**: `workflows/design.md:9,12,14` 未给出任何一项数字门禁（manifest 字节上限、节点/边/变量/DAG 深度上限、请求 body 上限、响应字符/时长上限、重试上限、内存历史轮数上限），导致 `manifest fuzz/limits` 与安全门禁完全不可证伪。
  - **遗漏仓库既有资源验收合同**: 两任务均未引用 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:284` 的 `R-01..R-07`（区分 `RSS`/`phys_footprint`、面板开关 10 次回落 `R-03`、关闭后空闲 CPU 回归）。
- **影响**: 验收阶段无法客观判分，极易通过弱化夹具或随意放宽阈值“纸面通过”。
- **反例**:
  - 反例 1：Task 2 实现者把 manifest 上限设为 `50 MiB`、节点上限 `10,000`、body 上限 `2 MiB`、重试 `10` 次，仍完全符合当前 `design.md:9,14` 与 `implement.md:11` 的文字描述，却严重突破 `16 KiB` / 最多 1 次重试的安全预算。
  - 反例 2：Task 1 基准测试在热缓存下用 `FileManager.enumerator` 拿到任意顺序的前 20 条即提前 `break`（耗时 8ms），宣称通过 `p95 <= 300ms`，而目录尾部精确匹配项完全不可见。
- **修复**:
  1. 在 `file-search/design.md:21` 明确“内存索引构建（冷/热耗时预算）”与“索引就绪后排序查询（首批 20 条 `<= 300ms`、增量 `<= 100ms`）”两套独立指标；冻结合成树参数（10 万条目、深度/分支比、冷/热口径、`N >= 30`）、主线程 100ms 心跳检查和 `R-01..R-07` `phys_footprint`/空闲 CPU 门禁；
  2. 在 `workflows/design.md` 补全量化预算表（如：manifest `<= 64 KiB`、节点 `<= 32`、边 `<= 64`、变量 `<= 32`、无环 DAG、单次运行输出 `<= 64 KiB`、完整序列化请求 body `<= 16 KiB`、单在途请求、最多 1 次退避重试、内存会话 `<= 20` 轮、确认按钮 `400 ms` 冷却、`EXP-03`/`EXP-06` 达标）；
  3. 在两任务 `implement.md` 写出精确验证命令（`apps/mac-devpilot/scripts/verify.sh unit`、`verify.sh build`、`verify.sh bundle`、`git diff --check`），将 `swift-format` 标为环境前置检查项（缺失时如实记录 `NOT_RUN`，不得虚报通过）。

---

### B-08 [Medium] — Task 1 未明确索引持久化策略与 `fail-closed` 恢复合同，且“关闭面板取消枚举”与索引生命周期自相矛盾

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/design.md:7,15,21`（`索引版本`；`idle -> authorizing -> indexing -> ready`；`面板关闭取消未完成查询、预览和枚举`）
  - `.trellis/tasks/12-12-alfred-file-search/implement.md:11`（`索引状态和重建操作`）
  - 对比研究文档：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:36-38,152`
- **核验事实**:
  - `design.md` 一方面定义了 `索引版本` 与“索引状态和重建操作”，另一方面未说明阶段 1 索引究竟是纯内存还是磁盘 SQLite、根目录配置存于 `UserDefaults` 还是 `~/Library/Application Support/MacDevPilot/FileSearch/`（0700/0600）、以及遇到未知 schema 版本或损坏文件时是否遵循 `ClipboardDiskStorage.swift` / `ConfigRepository.swift` 的 `fail-closed` 原字节保留原则；
  - `design.md:15` 规定“面板关闭取消未完成查询、预览和枚举”，但若根目录索引构建（`indexing`）也归属“枚举”并随失焦/Esc 被取消，10 万文件大目录在用户正常切换窗口时永远无法进入 `ready`。
- **影响**: 产生持久化边界模糊、潜在违背 `fail-closed` 存盘约束、以及大目录反复冷启动枚举导致 CPU/IO 抖动。
- **反例**:
  - 用户授权 10 万文件仓库后打开搜索面板触发 `indexing`，200ms 后按 `Esc` 切回终端，面板关闭触发取消；每次重新呼出都从 0 重新枚举，永远达不到 `ready` 态与增量 `<= 100ms` 目标。
- **修复**:
  1. 在 `design.md` 明确阶段 1 存储架构：根目录与排除清单采用版本化私有 JSON（`0700/0600`，复用 `CatalogPrivateDirectory` 语义，未知版本/损坏只读保留原字节并提供显式重置）；索引本身明确选择“阶段 1 纯内存快照（支持手动/显式重建）”或“独立版本化 SQLite（含 `application_id`/`user_version` 校验与损坏只读保留）”；
  2. 将**瞬时查询/预览任务**（面板关闭立即取消）与**有界根目录索引构建任务**（支持独立进度、显式取消/移除根目录/App 退出时取消，且受空闲禁持续扫描约束）的生命周期解耦。

---

### B-09 [Medium] — Task 2 缺少 DAG 无环/导入隔离、`ActionOrigin` 污点传播、生态进程白名单与剪贴板回写 `transienttype` 约束

- **位置**:
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:4,7,9,14`
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:15-16`
- **核验事实**:
  - `design.md:7,9` 定义了节点、边、变量和导入，但未要求图必须为 **DAG（解码期拓扑检测拒绝环路）**，未规定导入的 manifest 禁止自带 `baseURL`/凭据/信任等级且默认禁用直至用户审阅启用（对比 `ConfigRepository` 导入/导出信任模型），也未定义变量插值的转义/类型隔离；
  - `design.md` 与 `implement.md` 未继承 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:244-249` 的 `ActionOrigin` 跨轮来源传播真值表与高危生态进程保护白名单（`Orca`/`Hermes`/`OpenClaw`/`limactl`/`ollama`）；
  - `implement.md:15` 的常用任务模板（`JSON 转换、时间戳、Base64/URL`）与 Phase 1a 微工具重叠（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:250-252`），却未要求回写系统剪贴板时附加 `org.nspasteboard.transienttype` 与自写 marker，也没有对齐 `Q-07`（如 `/tool jwt` 瞬态读取与不入历史契约）；
  - `implement.md:16` 提到“运行记录只保留 bounded metadata”，但未说明运行记录是否落盘，若落盘将与 Phase 1b `内存 ≤ 20 轮、不落盘` 冲突。
- **影响**: 存在循环图无限扣费 DoS、恶意导入 manifest 篡改网关端点/提示词、AI 提案越权终止宿主机生态进程、以及任务输出污染剪贴板历史等安全隐患。
- **反例**:
  - 反例 1：导入包含环路 `A -> B -> A`（其中 `B` 为模型节点）的 manifest，运行时不断循环调用外部网关直至超时耗尽额度。
  - 反例 2：Workflow 将解码后的敏感字符串写回系统剪贴板却未附带 `org.nspasteboard.transienttype`，被 `ClipboardController` 当成外部复制采集入 `history.sqlite3`。
- **修复**:
  1. 在 `design.md` 冻结 manifest 安全不变量：强校验无环 DAG；导入 manifest 仅可引用本地已存在的 `GatewayProfile.id`（严禁内嵌 `baseURL`/Key/TrustClass），导入后默认 `disabled` 需人工审阅启用；变量强类型、禁止 shell 插值；
  2. 显式纳入 `ActionOrigin` 来源真值表与生态保护白名单（禁止提案卡生成针对 `Orca`/`Hermes`/`OpenClaw`/`limactl`/`ollama` 的终止动作）；
  3. 明确所有回写系统剪贴板的 Workflow/微工具动作必须附带 `org.nspasteboard.transienttype` 与自写 marker，并与 Phase 1a 微工具共享同一实现避免重复造轮子；
  4. 明确运行记录仅内存有界环形缓冲（`<= 20` 条，一键清空，不落盘任何 prompt/响应/剪贴板正文）。

---

### B-10 [Medium] — 两任务 `implement.jsonl` / `check.jsonl` / `task.json` 遗漏关键安全规范，且 `prd.md` 与 `baseline.md` 存在元数据缺口

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/implement.jsonl:1-4`、`check.jsonl:1-3`、`task.json:7-9,23`、`prd.md:11-14,19`
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.jsonl:1-5`、`check.jsonl:1-3`、`task.json:7-9,23`、`prd.md:12-15,20`
  - `.trellis/tasks/12-12-alfred-audit-baseline.md:5-6,8`
- **核验事实**:
  - `file-search/implement.jsonl` 与 `check.jsonl` 均未注入 `.trellis/spec/mac-devpilot/native/clipboard.md`（面板无动画关闭、IME 与 off-main 预览合同）、`.trellis/spec/mac-devpilot/native/release.md`（无 entitlements 签名事实）、`docs/mac-devpilot/PHASE0-HANDOFF.md` 及 `docs/mac-devpilot/planning/SECURITY.md`；
  - `workflows/implement.jsonl` 与 `check.jsonl` 均未注入 `docs/mac-devpilot/PHASE0-HANDOFF.md`（含 `EXP-01 NOT_RUN` 与 `CR-L2-006/007`）、`.trellis/spec/mac-devpilot/native/clipboard.md`、`.trellis/spec/mac-devpilot/native/release.md` 及 `.trellis/spec/mac-devpilot/native/service-catalog.md`；
  - 两个 `task.json` 的 `dev_type`、`scope`、`package` 均为 `null`，`relatedFiles` 均为空数组；
  - 两个 `prd.md` 仍保留原始 `待研究` 段落未区分“已查明”与“仍待拍板”（`codex-file-search.md:154-162` 的 7 条未验证项未升格为 `design.md` 决策门）；
  - `12-12-alfred-audit-baseline.md:5` 的范围说明未包含审计目录本身（`.trellis/tasks/12-12-alfred-audit/**`）及实际参与审计的异构模型名册/轮次产物约定（对比两任务 PRD 写死的 `Antigravity/Gemini Neon、MiniMax-M4、Codex`）。
- **影响**: 下游实施与检查 Agent 通过 Trellis JSONL 加载上下文时，会自动遗漏 Phase 0 遗留风险与签名/剪贴板安全合同，增加回归风险。
- **反例**:
  - 实施 Agent 按 `workflows/implement.jsonl` 启动编码，因上下文中缺少 `PHASE0-HANDOFF.md` 和 `release.md`，误以为 `EXP-01` 已通过且 `ClipboardSecretScanner` 无残余缺陷，直接交付生产 Keychain 存取与未补丁扫描器。
- **修复**:
  1. 补齐两任务的 `implement.jsonl` 与 `check.jsonl`，注入 `clipboard.md`、`release.md`、`PHASE0-HANDOFF.md`、`docs/mac-devpilot/planning/SECURITY.md`（Task 2 另加 `service-catalog.md` 与 Task 1 冻结契约）；
  2. 填充两任务 `task.json` 的 `package: "mac-devpilot"`、`scope` 与 `relatedFiles`；
  3. 更新两任务 `prd.md` 将“待研究”拆分为“已核实”与“待决策门禁”，并在 `12-12-alfred-audit-baseline.md` 补充审计产物清单与实际参审角色/模型口径。

---

### B-11 [Low] — 缺少研究文档承诺的 REA 五列行为追踪表与精确键位映射

- **位置**:
  - `.trellis/tasks/12-12-alfred-file-search/prd.md:4,7,9`
  - `.trellis/tasks/12-12-alfred-file-search/design.md:24`
  - `.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:63`
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/prd.md:7,10`
- **核验事实**:
  - `codex-file-search.md:63` 提出每个 Alfred 行为应维护“目标行为、观察证据、实现假设、限制、重建测试”五列表；但两任务的 `design.md` 均未落地该追踪表，导致 PRD 提及的 `open`/`find`/`in` 关键词、`⌘⇧I` 预览开关、Reveal in Finder 快捷键、以及 Workflow 对象类型与 MVP/P1/P2 之间缺少一一对应。
- **影响**: 键盘交互和 Alfred 行为对标边界模糊，易在 UI 评审阶段返工。
- **反例**:
  - `file-search/prd.md:7` 提及关键词搜索与 Finder 显示，但 `file-search/design.md:9-11` 与 `implement.md:12` 只写了 `上下/左右/Return/Escape`，未定义触发“在 Finder 中显示”、“复制路径”和“切换预览”的具体快捷键（例如 `⌘↩`、`⌘C`、`⌘⇧I`）。
- **修复**: 在 `file-search/design.md` 与 `workflows/design.md` 各补充一张精简的五列行为与键位映射表，逐项标注 `MVP` / `Deferred` / `Out of Scope` 及对应重建测试。

---

## 3. 修订放行条件（Exit Criteria for Round 2）

满足以下全部条件后，Blue Team 可在 Round 2 转为 **APPROVE**：

1. **所有 7 条 High（`B-01` .. `B-07`）全部在对应 `design.md` / `implement.md` / `prd.md` 中闭环**，不得以口头说明替代文档修订；
2. 明确裁定并落盘 **2 项跨任务架构拍板**：
   - `Q-01` 对齐方式（纳入 `QuickCommandPanel` + `GlobalHotKeyRegistry`，或取得所有者对独立面板/多热键的新增签署并设计公共 `PanelPresentationCoordinator`）；
   - Task 2 范围收敛（严格遵守已签 `Q-01..Q-12` 将定时/事件触发移出 P0 至 Track B `S3`，或取得所有者显式变更签署）；
3. 补齐全部量化验收阈值（Task 1 冷/热索引与排序查询口径 + `R-01..R-07`；Task 2 manifest/body/retry/timeout/session 数值上限 + `EXP-01`/`EXP-03`/`EXP-06` 门禁）及可执行验证命令；
4. 同步修复 `B-08`、`B-09`、`B-10`（含 `implement.jsonl`/`check.jsonl` 注入补全）与 `B-11`。
