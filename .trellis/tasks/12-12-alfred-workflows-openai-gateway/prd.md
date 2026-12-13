# Alfred Workflows 与 OpenAI 网关规划

## 目标
规划 Alfred 风格 Workflows、常用任务和自动化任务，并提供 OpenAI-compatible 自定义网关、模型列表、API Key、流式响应和任务执行边界。

## 当前已确认
- Alfred Workflows 由触发器、输入、动作、自动化、用户界面、工具和输出对象组成，支持导入、变量、脚本和调试。
- 本项目已有 `@bot` 只读文本诊断方向、命令策略、秘密扫描、设置与服务目录，可作为受控执行边界。
- P0 提供自定义地址、密钥管理、模型刷新与手填、Chat Completions、SSE、超时和错误分类。Responses 属 P2。
- REA 仅用于证据获取和行为重建，不能把未经许可的 Alfred 实现或闭源内容带入仓库。
- 当前源码没有 `ConfirmationArbiter`、`GlobalHotKeyRegistry`、`EgressGate` 或 Workflow runtime，它们必须列为本任务新建的 P0 契约或显式前置依赖。

## 设计约束
- W0 先交付共享入口。W1 使用 GatewayLimits.maxRequestBytes = 16_384，仅 GET /v1/models 瞬时 5xx 可重试一次。
- 开源方案只作研究样本。LiteLLM 元数据为 `NOASSERTION`，HKUDS/nanobot 记录为 MIT 样本，均不作为运行时依赖。
- P0 只实现手动触发、Chat Completions、`/v1/models`、非流式与 SSE 流式、Keychain 引用和一个出站 HTTPS。Responses、定时器、Webhook、MCP 入站和任意脚本全部延期。

## 规划验收
- 形成 `design.md`、`implement.md`、`implement.jsonl`、`check.jsonl`。
- 明确 Workflow manifest、触发器/动作契约、执行状态、取消/并发/沙箱、网关协议与凭据生命周期。
- 异构复核记录见 `../12-12-alfred-audit/rounds/`。权限越界、数据泄漏、无法执行的冲突为 High，须清零。Medium 指派阶段及验证，缺审计通道记 NOT_RUN。

## 门禁
P0 从 W0 开始，手动触发后自动完成多步任务，W1 接通网关。P1 提供可视化编辑、导入导出与文件联动。定时触发按 Track B S3 单独准入。

两任务入口、授权、来源、DTO 和累计预算统一见 [W0 合同](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md)。
