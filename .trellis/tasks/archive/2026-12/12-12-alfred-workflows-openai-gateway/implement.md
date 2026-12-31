# Workflows 与 OpenAI 网关实施计划

## 阶段 1 共享契约
1. 按 W0 合同先交付入口、仲裁、设置、来源和 DTO。覆盖两套 Carbon 迁移失败回滚、纯检索、未完成前缀与菜单路径。随后冻结 manifest 和 typed errors。
2. 实现严格 JSON 解码、迁移、大小限制、版本和审计摘要。
3. 实现内存 runtime、单飞、取消、超时、背压和 deterministic action registry。

## 阶段 2 网关
1. 先实现 fake CredentialStore，真实 Keychain 和网络接入遵循下方门禁。
2. 实现 GatewayURLPolicy、Q-02 trust class、EgressGate、零重定向 delegate、ephemeral session、请求/响应大小与时间预算、能力探测、OpenAI Chat Completions adapter 和 SSE 解码。P0 不实现 Responses。新增 negative tests 覆盖 userinfo/query/fragment、localhost/::1 ATS、代理、DNS/重定向变化、未满足 Q-02 onDevice 条件时阻塞和 100% Strict 拦截。
3. 验证 GatewayLimits.maxRequestBytes = 16_384 的边界和批准字节一致性，仅 GET /v1/models 瞬时 5xx 可重试一次，POST 零重试。

## 阶段 3 UI 与自动化
1. P0 增加 workflow 列表、启停、手动运行入口、运行状态、取消和调试摘要。P1 增加节点编辑器与导入导出，导入默认 disabled，需人工逐项授权。
2. 增加常用任务模板，如文本整理、JSON 转换、时间戳、Base64/URL。文件搜索调用延后到共享 FileSearchQueryDTO/FileSearchResultDTO 契约和 P1 只读权限交付后。
3. 定时器、剪贴板/文件事件和睡眠唤醒不在本任务实现，运行记录只保留最多 20 条 bounded metadata 的内存环形缓冲。

## 阶段 4 验收
覆盖 Core 单测、manifest fuzz/limits、SSE synthetic stream、Keychain fake、policy negative cases、全量构建和真实独立 GUI/网络测试。真实云端、Keychain ACL、VoiceOver、Intel/macOS14 单独留证。

## 依赖与禁止
依赖 Phase 0 secret scanner/redactor 和现有 CommandPolicy。`ConfirmationArbiter`、ActionOrigin 和本地文件搜索调用协议由本任务 P0 先交付，文件搜索任务随后消费稳定协议。不得修改外部 Agent 配置，不得引入监听端口、MCP 入站、任意脚本执行或自动上传剪贴板内容。

## 共享交付顺序
从 apps/mac-devpilot 执行。W0 先冻结来源、只读 DTO、入口和仲裁，App 负责人独占工程文件，测试冲突释放、IME、窄窗侧栏、四类模态竞争及 Return 连击。随后并行文件 Core 与本地 DAG，W1 实现网关策略、单飞、传输和设置。EXP-01 真实签名 ACL 未验证及 CR-L2-006/007 合成回归未通过前只用 fake。P1 集成测试需验证授权随编辑失效和混入文件来源时所有网关零请求，其余敏感混合来源零远端请求。按 R-01..07 记录空闲、开关十次和对话内存基线。

## 验收命令与门禁
先运行 `swift test --package-path Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Workflow`、`bash scripts/verify.sh unit`、`bash scripts/verify.sh build`、`git diff --check`。EgressGate 负例必须覆盖 16 KiB 请求、64 KiB 帧、16 MiB 响应、4096 事件、无 DONE、超时、取消、所有 3xx、userinfo/query/fragment、代理、DNS 变化、未满足 Q-02 onDevice 条件时阻塞和文件搜索 origin。Keychain 实机、外部云端、VoiceOver、Intel/macOS14 和 Track B S3 保持 BLOCKED 直到各自签署。

## W1 验收证据
- W0 先提交入口、设置布局、确认仲裁和共享 FileSearch DTO，W1 不得重复实现这些边界。
- EgressGate 测试必须从 `GatewayLimits` 常量读取 16KiB request、64KiB frame、16MiB response，覆盖三态 trust、ATS、proxy、DNS/endpoint revision、所有 3xx、无 DONE、超时、取消和 file-search sensitive origin。
- ATS 现有例外仅限既有探针，网关所有 HTTP 均拒绝。连接前须能把验证过的地址绑定到实际传输，单独 DNS 预查不足以放行。缺少绑定能力时禁用该端点。验证 IPv4/IPv6、未知中继、代理、无转发证据缺失和文件来源全部零请求。
- `EXP-01`、`CR-L2-006/007`、Keychain 实机和 Track B S3 在证据未签署前标为 BLOCKED，不能用 fake 或静态检查宣称完成。

运行 `xcrun --find swift-format` 后对变更 Swift 文件执行 `xcrun swift-format lint --strict`，缺工具记录 NOT_RUN 及原因。资源证据按 R-01..07 分项记录同配置基线、实测、差值和状态。

按 [W0 总预算与命令表](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md) 验收，1a 两类、1b 起三类确认面，同时单槽。实现与验收必须先验证 marked text、纯检索锁定和当前目标模式的优先级，目标模式的普通输入保留在当前模式，默认剪贴板回落只允许发生在未锁定的默认剪贴板模式。范围批准前禁用 `/find ` 和 `/wf `，流程无独立热键。仅进入文件模式后解析 `find ` 定位子命令。
