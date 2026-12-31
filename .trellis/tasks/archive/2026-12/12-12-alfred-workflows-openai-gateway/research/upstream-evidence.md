# 上游方案取证 · 2026-12-13

以下记录来自 GitHub 固定提交的源文件。仓库名和提交可用于在 GitHub 的 blob 视图按路径复查。仅参考架构与行为，交付采用 Swift 原生实现。

|仓库与提交|核对位置|设计取舍|
|---|---|---|
|HKUDS/nanobot `72b971d825d9d43474b2206cb374665e75a747c3`|`nanobot/config/schema.py` 274–282、`nanobot/providers/openai_compat_provider.py` 419–430、`nanobot/cron/service.py` 189|借鉴独立的提供方配置、兼容适配器和调度服务。设置保存端点、模型与凭据引用。切换端点时清除原模型列表和旧授权，测试用两个假端点断言密钥隔离。手动触发后自动执行多步流程，定时服务留给 Track B S3。|
|BerriAI/litellm `0af4bd633f9a48d633b904e8f176f74b5ef8d17d`|README.md 46–48|参考统一模型接口。只连接用户选择的网关，维持 W0 零新增服务进程预算。|
|FlowiseAI/Flowise `9291856d1ea4a4ceea9f8fef8ce14f4f6c81e8eb`|README.md 22|P1 可视化编辑参考，P0 通过内置模板运行。|
|n8n-io/n8n `306b2f2e34db7363bac9cd46dbd5599dddd9a949`|README.md 3–14|参考画布和节点连接体验。执行范围受本地动作注册表约束，排除自定义脚本。|
|morluto/rea `4acbc17e9058441e635265adefe10b968f2d8fe8`|README.md 59–60、134|原生分析依赖外部分析工具。本次 Alfred 行为依据公开文档，原生二进制分析缺少可用后端，标为 NOT_RUN。|
