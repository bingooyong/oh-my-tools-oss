# Workflows 与 OpenAI 网关设计

## 目标
两任务入口、授权、来源、DTO 和累计预算统一见 [W0 合同](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md)。 W0 交付后并行开发本地 DAG 和文件搜索。

## Manifest 与运行时
v1 manifest 含版本、稳定 ID、名称、手动触发器、节点、边、输入 schema、变量、权限和超时。P0 仅通过 `/wf ` 或菜单触发内置模板。运行记录仅保留 runID、状态、节点计数、耗时和错误分类，内存环形上限 20 条，退出清除。

导入采用严格解码、最大 256 KiB、最多 32 节点、64 条边、64 个变量、无环 DAG、未知字段拒绝和版本迁移。导入 manifest 只能引用本地已存在的 GatewayProfile ID，不得内嵌 baseURL、key 或 trust class。导入后默认 disabled，启用需设置页人工审阅。runtime 单飞默认并发 1，额外触发排队上限 8，支持取消、超时、背压和应用退出清理。`ConfirmationArbiter` 是本任务 P0 新建的共享组件，先覆盖文件/服务危险动作，Return 不能绕过确认。

## OpenAI-compatible gateway
GatewayProfile 保存 baseURL、模型 ID、凭据引用、超时、流式开关、分类与能力缓存。GatewayURLPolicy 独立验证，仅参考 LoopbackURLPolicy 语法检查。拒绝 userinfo、query、fragment、编码主机和所有 HTTP。URLSession ephemeral 禁用 proxy、cookie、缓存、凭据存储。所有 3xx 拒绝，禁止记录 Location。

W1 新建 EgressGate，所有探测、刷新和会话共用一个在途槽，竞争返回 busy。GatewayLimits.maxRequestBytes = 16_384，最终请求正文超限拒绝。单 SSE 帧 64 KiB、累计响应 16 MiB、4096 事件、空闲 30 秒、总计 120 秒（含重试）。超限立即取消，流式缺 [DONE] 返回协议错误。

工作流中接入模型节点时，先校验输入字段的 UTF-8 字节数，再对包含模型、历史、系统提示和当前输入的最终 JSON 正文执行 16 KiB 上限。超限直接拒绝，发送次数为零。响应在传输层遵守上文的帧、事件和总字节限制。解码后的模型文本还受单节点 256 KiB、全图剩余 1 MiB 预算限制，先达到的限制生效。超限时取消请求并令节点失败。仅当响应完整且所有预算通过时才向下游交付。验证时分别构造输入合规但 JSON 超限、响应合规但节点超限和全图剩余额度不足三种情形。

生产凭据依赖 EXP-01 与 CR-L2-006/007。输出清洗 ANSI/BiDi 并以 Text(verbatim:) 显示。脱敏占位符不可逆。

## 开源方案取舍
LiteLLM（GitHub API 2026-12-12，license.spdx_id=`NOASSERTION`）适合研究 OpenAI 兼容路由、模型映射、虚拟 key 和网关能力，但不能直接嵌入而不做许可证审查。Flowise、n8n 适合作为 workflow UX/节点类型参考，体量和运行时边界超出本地 MVP。本次选取 HKUDS/nanobot 的提供方配置、兼容适配器与独立调度服务作为研究样本，见[固定提交与证据](research/upstream-evidence.md)。第一阶段实现本地 typed runtime 和单一 HTTP adapter，不引入第三方 runtime。

## 优先级
P0 是共享 `ConfirmationArbiter`、manifest、确定性常用任务、手动入口、单一 OpenAI Chat Completions adapter、Keychain 引用、取消/超时/脱敏和审计。P1 是文件搜索调用、导入导出和节点 UI。Track B S3 再评估定时自动化。P2 是 Responses、多 provider 原生协议、并行 fan-out、远程 webhook、MCP 入站和任意脚本节点。

## Alfred 行为映射
| 目标行为 | 公开证据 | MVP 实现 | 限制 | 重建测试 |
| --- | --- | --- | --- | --- |
| Keyword/Hotkey trigger | Alfred Workflows 文档 | `/wf ` 或菜单 | 共享面板入口 | trigger tests |
| Inputs/Actions/Outputs | Alfred object types | typed nodes | 无自由 shell | manifest tests |
| Automations | Alfred 5 文档 | Track B extension point | 不注册 timer | scope test |
| Variables | Alfred workflow docs | typed bounded variables | 禁止 shell interpolation | decoder tests |
| Import/debug | Alfred workflow docs | P0 运行摘要，P1 导入 | 逐项授权 | import tests |

## 工作流数据流
P0 内置模板复用 Phase 1a 工具，支持一次触发后自动执行“解析 JSON → 格式化 → 展示”和“自由文本 → 翻译或摘要 → 展示”。模型输出仅作文本，复制需点击，写入 org.nspasteboard.transienttype 与自写 marker。P1 设置页支持从空白或模板创建、拖拽连线、参数检查、分支、逐步调试、停用与导出。仅支持本地 v1 JSON，未知版本只读保留，拒绝脚本和原生 Alfred 包。每次编辑、导入、版本或能力变化撤销旧授权，按摘要与节点逐项重新授权。输入声明不能授予能力。单个图最多一个模型节点，P0 队列 FIFO 满 8 返回 busy，出队重验版本和授权，取消后丢弃迟到事件。全图限时 120 秒，每节点输出最多 256 KiB，累计 1 MiB。

## 确认与来源绑定
Phase 1c 才允许本地构造 ProposalDTO，绑定 sourceRunID、ActionOrigin、localSnapshotID、typed action ID 与 endpoint revision。执行前复核服务 ID 或 PID 和出生时间，保护 Orca、Hermes、OpenClaw、limactl、ollama。模型无 registry 访问权。
## 网关连接与授权
设置页提供地址、分类、SecureField、测试连接、刷新模型、手填模型和流式开关。用户逐个指定 onDevice、privateGateway 或 publicCloud，默认未分类拒绝。后两者仅接受授权 HTTPS 普通自由问答，私网须明确授权到具体主机和地址，公网排除私网。解析、连接目标或 TLS 身份无法验证时拒绝，始终拒绝链路本地和元数据地址。onDevice 只接受字面回环 HTTPS，HTTP 全部停用，含 localhost、::1 和 127.0.0.1，Info.plist 现有 ATS 例外限既有探针。Strict 需核验本地模型及无转发证据，未知中继、代理、仅用户声明、:cloud 全阻断。无证据时敏感请求保持禁用。每次连接前复核，地址、模型、分类或凭据变化递增 revision，取消在途，清空缓存、会话和批准。禁止跨地址复用密钥。

CredentialStore 按配置 ID 和端点摘要隔离 Keychain。轮换先验证新引用再切换，失败保留旧引用。删除失败禁用并待清理。禁止明文回退。会话最多 20 轮内存，一键清空，退出清除。文件来源按 W0 在请求构造前拒绝。

地址最长 2048 字节，拒绝路径穿越、编码分隔符和重复版本段，保留网关前缀，末尾补齐一次 /v1。显式 GET models 读 data[].id，404/405 可手填。POST chat/completions 带 model、messages、stream 和独立 Bearer 头。扫描各字段及最终序列化字节，批准绑定方法、规范 URL、模型、revision、来源、完整 body SHA-256 和一次性 nonce，传输层只取原批准字节。按需拉取 AsyncBytes，处理拆包 UTF-8、多行 data、注释和 CRLF。只取 choices[0].message.content 或 delta.content，usage 可选，拒绝工具调用。鉴权、限流、协议、断流、超限、取消及超时分别返回类型错误，仅模型列表瞬时 5xx 可重试一次。禁止日志记录正文、头、Location 或原始错误。

## 预算账本与 Track B
Track B S3 独立签署前禁用定时器、Cron、事件和唤醒。解锁需明确时区/DST、租约、冲突拒绝、唤醒补跑及资源隐私审查。探针优先 DevPilotCore 编译期内置，禁止绕过 CommandPolicy 运行脚本。P2 扩展须重新评估预算。

按 [W0 总预算与命令表](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md) 验收，1a 两类、1b 起三类确认面，同时单槽。路由先尊重 marked text、纯检索锁定和当前目标模式，目标模式的普通文本始终交给当前模式，只有默认剪贴板模式且未锁定纯检索时才解析全局前缀并允许剪贴板回落。范围批准前禁用 `/find ` 和 `/wf `，流程无独立热键。仅进入文件模式后解析 `find ` 定位子命令。
