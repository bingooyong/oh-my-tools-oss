# Codex 仓库架构研究：Alfred Workflows 与 OpenAI 网关

- 研究范围：只读检查当前 `apps/mac-devpilot`、相关 Trellis 规范、Phase 0 交接和本任务 PRD；没有读取秘密文件、环境变量、用户配置内容或 Keychain。
- 研究日期：2026-12-12。
- 目标任务：为 Workflow manifest/runtime、受控任务执行和 OpenAI-compatible gateway 的设计提供已实现边界、可复用接口、约束、测试入口及未实现项证据。

## 1. 当前模块边界

### App 壳与组合根

`MacDevPilotApp` 使用 SwiftUI `MenuBarExtra(.window)`，把 service catalog、ports、Smart Break 和剪贴板入口注入菜单；Command-逗号打开 Settings（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:6-29`）。`MaintenanceApplicationCoordinator` 在主 actor 组合并持有 preferences、dashboard、catalog、login、settings、smartBreak、clipboard 和 clipboardPanel（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:85-139`），并在启动/退出时启动或同步关闭各组件（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:209-227`）。

当前没有 Workflow runtime 或 bot session controller；`@bot`、`QuickCommandPanel`、`ConfirmationArbiter`、`ActionOrigin`、`EgressGate`、OpenAI adapter 等只在规划文档出现，源码中未发现同名接口（`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:144-190`, `234-252`; 对 `apps/mac-devpilot` 源码的符号扫描结果：仓库未发现）。

### DevPilotCore 受控执行边界

Core 的 `CommandSpec` 是结构化命令请求，包含 executable URL、arguments、working directory、environment、timeout、outputLimit；`ServiceAdapter` 分离 discover/probe/supportedActions/perform（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:13-20`, `31-50`）。

`CommandPolicy` 是执行前 allowlist；`ProcessExecutor` 只运行 policy 批准的 executable，禁止 shell，要求受控 base environment，并处理 bounded stdout/stderr、timeout/cancel、子进程和 cleanup 状态（`.trellis/spec/mac-devpilot/native/processes.md:10-25`, `74-82`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:1-32`）。这可作为 Workflow action 的最低执行底座，但当前没有 manifest 到 `CommandSpec` 的转换器，也没有 Workflow sandbox/permission protocol。

`ServiceCatalogControlling` 是服务控制的 typed API：观察、启动、停止准备、确认停止、取消停止；`CatalogServiceObservation` 明确是展示证据而不是授权（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:3-19`, `94-131`）。`ServiceCatalogModel` 用稳定 service ID、配置 digest/revision、信任 ID、busy 集合和过期停止 proposal 组织并发与确认（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:4-35`, `196-255`）。未来 Workflow 若暴露 `/svc`/`/port`，应调用这些 typed APIs，不能允许模型生成自由命令行或直接 PID。

### 配置、信任和日志

`ConfigurationValidator` 只接受 schema 1，拒绝未知 schema/重复 ID/身份、危险 settings、非法路径/argv/environment、非 loopback health URL，并强制 requireConfirmationForTerminate（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:3-32`, `49-89`）。`ConfigRepository` 进行私有目录身份验证、last-good 保存、revision digest 冲突检查、完整 import decode，以及禁用服务并脱敏 argv/environment 的 export（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:74-117`, `119-179`）。

`DiagnosticRedactor` 是 Phase 0 已实现的 best-effort 诊断脱敏器，输入上限 64 KiB，预编译 header patterns，并对 key/value、URL userinfo/query 做 bounded byte scan；未知格式仍要求用户预览（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:15-52`, `68-116`）。`OperationJournal` 持有该 redactor（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift:60-85`）。这可作为 Workflow/网关诊断输出的本地脱敏组件，但不等于完整请求 body 审查或不可逆占位符 EgressGate。

### HTTP 与凭据现状

`LoopbackHTTPProbe` 只探测本机 loopback HTTP 健康状态，拒绝凭据、query 和远程 host；URLSession configuration 关闭 credential storage/cache/redirect 等（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackHTTPProbe.swift:1-19`, `45-75`；测试覆盖无凭据认证挑战：`apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/LoopbackHTTPProbeTests.swift:122-169`）。它不能作为 OpenAI 网关客户端：没有 baseURL/model/API key/POST body/SSE/Responses 能力探测接口。

Keychain/CredentialStore/凭据生命周期抽象：**仓库未发现**。Phase 0 交接明确 `EXP-01`（Keychain ACL 弹窗实测）仍 `NOT_RUN`，且测试必须使用临时/内存隔离 MockCredentialStore、禁止读取用户登录 Keychain（`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:206-214`; `docs/mac-devpilot/PHASE0-HANDOFF.md:37-49`）。因此 gateway 设计不能假设已有安全存储；必须先定义凭据协议、存取/删除/迁移、日志禁止项和测试 fake。

## 2. 可复用接口和适配模式

### Workflow action 可复用的 typed contracts

- `CommandSpec` + `CommandPolicy` + `ProcessExecutor`：结构化 argv、允许路径、受控环境、超时/输出上限和取消（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:31-50`; `.trellis/spec/mac-devpilot/native/processes.md:10-25`）。
- `ServiceAdapter` / `ServiceCatalogControlling`：把 discover/probe/action 和 UI 展示证据、信任授权分离（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:13-20`, `94-106`）。
- `ServiceCatalogModel.start/prepareStop/confirmStop`：single-flight/busy、revision/digest、提案过期和动作不受菜单显隐取消（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:196-255`；`.trellis/spec/mac-devpilot/native/service-catalog.md:143-188`）。
- `OperationCoordinator`：现有操作协调器可用于 single-flight/取消/状态管理的参考；但 Workflow manifest、step graph、retry policy 和 persist-free history 均未发现（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationCoordinator.swift:1-200`）。
- `DiagnosticRedactor`：用于诊断输出写入前的 bounded redaction；未知 secret 仍保留 user preview 语义（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:15-52`）。
- `ClipboardSecretScanner`：30 条预编译规则、只返回 rule ID，涵盖 OpenAI/Anthropic 等 provider token、JWT、URL/DSN credentials 等（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:3-16`, `18-64`）。它是剪贴板采集 gate，不是完整 JSON/HTTP body gate。
- `ConfigRepository`：revision/last-good/conflict/import/export 的配置存储模式可借鉴 Workflow manifest；现有 schema 仅描述服务配置（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:74-179`）。

### 网络流接口的设计约束（规划，不是当前实现）

Phase 1b 规划要求单一 OpenAI-compatible HTTPS adapter 使用 `URLSession.shared.bytes(for:)` 的 pull 型 `AsyncBytes`，内置 WHATWG SSE 行状态机，解析 `event:`、多行 `data:` 和 `[DONE]`，单在途请求、16 KiB 正文上限、响应字符/时长预算、Esc 立即取消和最多一次短退避（`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:165-190`）。这些是目标约束，源码中没有实现；**`AsyncThrowingStream`、SSE parser、Responses API probe、gateway error taxonomy 均仓库未发现**。

Phase 1b 还规划完整序列化请求 body 的 `SHA-256 <= 16 KiB`、每轮不可逆随机占位符、`Text(verbatim:)` 与控制字符/BiDi/ANSI 清洗、审批后 hash 复核；三态 `EndpointTrustClass`（onDevice/privateGateway/publicCloud）并要求涉及剪贴板/日志/截图的 Strict 模式只允许显式 onDevice（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:234-240`）。这些同样是待实现安全合同，不可写成现有能力。

### Workflow manifest/runtime 的仓库现状

- `WorkflowManifest`、触发器/动作/变量/导入格式、runtime、step status、sandbox、concurrency、cancellation：**仓库未发现**。
- `OpenAICompatibleGateway`、`GatewayClient`、`ModelCatalog`、`SSEDecoder`、`ResponsesCapabilityProbe`、`APIKeyStore`、`EndpointTrustClass`、`EgressGate`、`ActionOrigin`：**仓库未发现**。
- 现有 `ServiceDefinition`/YAML codec 仅服务 catalog，不能直接作为 Workflow manifest；其 schema/validator 还要求服务动作的确认和安全字段（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:3-32`, `49-89`）。

## 3. 与剪贴板及 Phase 0 的依赖关系

1. **入口共享但模式必须显式区分**：Phase 1a 规划要求 `QuickCommandPanel` 通过精确命令词加空格切换 `/svc `、`/port `、`/tool `、`@bot `；普通文本（如 `/etc/hosts`、`@gmail`）仍回到剪贴板历史，且可用 `⌃Tab`/`⌘K`/Mode Chip 显式切回纯剪贴板检索（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:144-152`）。当前代码没有该面板或模式 router，只有剪贴板专用 panel (`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:8-20`, `181-219`)。
2. **剪贴板数据不能直接成为网关上下文**：现有 `ClipboardController` 在主 actor 管理 settings/entries/status，并注入 repository、pasteboard、hotkey、frontmost provider；capture 默认由 settings 控制，关闭/权限失败/存储失败会停止采集（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:34-104`, `106-163`）。任何 @bot 上下文必须通过规划中的过滤/来源 DTO，不能直接读 SQLite 或 pasteboard。
3. **Phase 0 L1/L2 必须作为前置门**：`ClipboardSecretScanner` 统一拦截新文本，`DiagnosticRedactor` 限制诊断输出；规则只返回 ID/脱敏文本，不暴露匹配 secret（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:3-16`, `54-115`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:38-65`）。网关必须对拼装后的完整序列化 body 再做独立 EgressGate，不能只扫描源剪贴板条目；这一点由规划明确要求（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:234-236`）。
4. **图片/QR 门禁不是网关审查替代品**：Phase 0 sanitizer 去除 PNG 文本/EXIF/未知 ancillary chunks，并拒绝 `otpauth` QR（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardImageSanitizer.swift:5-30`, `82-102`）；这保护剪贴板落盘，不代表 workflow 上传/网关 body 已安全。
5. **Phase 0 交付状态必须如实继承**：L1/L3/L4 最终审查 APPROVE，L2 仍有 2 个 Med 残余；Core 592 tests/54 suites、签名 39 tests、clipboard sampler 53 assertions 通过，EXP-01 Keychain GUI 未运行（`docs/mac-devpilot/PHASE0-HANDOFF.md:24-49`）。新任务应保留这些残余与未运行项，不能宣称 gateway 或凭据生命周期已验证。
6. **确认面和执行生命周期**：规划中的 `ConfirmationArbiter` 负责单一 `{owner, proposal}` 确认槽；隐藏面板不应取消已提交动作，Esc/停止只取消当前网络 Task，危险动作必须按钮确认且不绑定 Return（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:154-163`）。当前 App 只有服务停止/端口确认状态，没有全局 arbiter（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:17-19`, `219-255`; 符号扫描：仓库未发现）。

## 4. 安全、网络和执行边界

- 目标 Phase 1a 预算是零出网、零新增 subprocess；Phase 1b 允许一个单 HTTPS outbound、零 inbound、零新增 subprocess，内存历史最多 20 轮且一键清空、不落盘（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:262-267`）。这些是规划验收目标，不是当前实现状态。
- Info.plist 第 25–35 行 NSExceptionDomains 仅含 127.0.0.1 的 NSExceptionAllowsInsecureHTTPLoads。网关仅接受 HTTPS，信任分类与来源规则见 W0 和 design.md。
- 所有模型提案动作必须映射到本地确定性快照，模型不得覆盖 serviceID/PID/birthTimestamp 或注入自由命令行；危险生态进程白名单受保护；该提案卡闭环属于 Phase 1c 规划（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:242-249`, `262-267`）。
- 现有配置校验强制 `requireConfirmationForTerminate` 且限制 loopback health URL、argv/environment 规模（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:26-89`）；Workflow action 不能通过导入 manifest 关闭这些安全不变量。
- HTTP probe 明确不发送浏览器登录凭据、不保留 URL credentials/cache/redirect；网关若需要 API key，必须创建新的显式凭据协议和 body/header redaction，不能扩展 `LoopbackHTTPProbe` 的健康探测语义（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackHTTPProbe.swift:1-19`, `45-75`; `apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/LoopbackHTTPProbeTests.swift:122-169`）。

## 5. 测试入口和证据边界

- Core 单测入口：`scripts/verify.sh unit` 运行 `swift test --package-path Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`；Debug/Release × arm64/x86_64 构建由 `verify.sh build` 执行（`apps/mac-devpilot/scripts/verify.sh:19-38`）。
- Native UI 入口：`verify-native-ui.sh` 编译并运行 `MacDevPilotUITests`；当前 `verify.sh all/contract/integration/ui` 明确返回 BLOCKED，不能把 scaffold/build 通过当作完整产品验收（`scripts/verify-native-ui.sh:16-24`; `verify.sh:49-64`）。
- 测试布局：Core tests 在 `apps/mac-devpilot/Packages/DevPilotCore/Tests`，UI/integration harness 在 `Tests`（`apps/mac-devpilot/Tests/README.md:1-5`）。现有可参考测试包括 `ProcessExecutorTests.swift`、`RunnerRequestTests.swift`、`ManagedRuntimeTests.swift`、`ServiceCatalogModelTests.swift`、`LoopbackHTTPProbeTests.swift`、`ProcessArgumentPrivacyTests.swift`、`RedactionTests.swift` 和 Phase 0 `ClipboardSecretScannerTests.swift`。
- 剪贴板 sampler 是独立 fake board/hotkey/source/isolated defaults 夹具，先要求 Core Debug library，再编译四个 App clipboard source 和 `NativeClipboardHarness`，不应读取或写入真实用户历史（`scripts/verify-clipboard-sampler.py:1-18`, `20-65`）。
- Workflow/gateway 新增测试应至少覆盖：manifest strict decode/unknown fields/size limits；触发器匹配与动作 typed mapping；single-flight/cancel/timeout/backpressure；API key 不进入日志/历史；baseURL/redirect/host/trust class；SSE `event/data/[DONE]`；完整 body hash 与审批后变更拒绝；20 轮内存上限和 clear；不可执行模型自由命令。当前这些测试文件/fixtures：**仓库未发现**。
- 真实 Keychain ACL、真实 cloud/onDevice 端点、实际网络流式响应、真实 IME/菜单/VoiceOver、Intel/macOS14 运行均不由现有 Core 测试证明；需要独立隔离验收，且不得用真实生产服务或秘密作为 fixture（`docs/mac-devpilot/PHASE0-HANDOFF.md:37-49`; `.trellis/spec/mac-devpilot/native/processes.md:74-82`）。

## 6. 后续设计结论

- 先定义独立的 Workflow manifest、trigger/action DTO、runtime state、cancellation/concurrency/sandbox 和 import/export contract；不能把服务 YAML 或 `CommandSpec` 直接暴露给模型。
- OpenAI-compatible gateway 应以单一 client actor/struct + typed endpoint/model/key config + URLSession bytes/SSE decoder 为边界，并在发送前串接 body-bound EgressGate；当前不存在可直接复用的 gateway client。
- 凭据存储应先引入可注入协议（生产 Keychain、测试内存 fake），明确 key 生命周期、删除/轮换、日志和 crash/diagnostic 禁止项；Phase 0 的 EXP-01 未验证不能被当成凭据方案已验收。
- Workflow action 只能调用本地 typed service/port APIs 或 policy-approved executors；任何高危动作进入单一 ConfirmationArbiter/Proposal card，Return 不得提交。
- 将剪贴板/日志/截图作为 `ActionOrigin`/敏感上下文来源，先做每轮完整 body 审查与 endpoint trust 决策；不要只依赖剪贴板 scanner 或 redactor 的局部结果。
