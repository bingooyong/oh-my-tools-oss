# 修复边界

保持状态机判定与执行权限原样，只修复观测信息从 runtime 到服务卡片丢失的问题。复用 LoopbackHTTPObservation(statusCode:error:)，给 CatalogServiceObservation 和 ManagedServiceObservation 增加可选默认空的 HTTP 诊断；转发 managed probe、启动等待结果和 legacy snapshot 的 HTTP 结果。

在目录观测的展示属性集中生成状态标题与解释；只有健康异常状态可被401/403细分，避免覆盖端口冲突/外部进程/工具缺失等更高优先级状态。原有message和操作错误继续优先，HTTP辅助诊断不能修改canStart/canStop。卡片采用该展示属性。

预期文件：ServiceCatalogRuntime.swift（DTO与展示）、ManagedServiceModels.swift（传输字段）、ManagedTmuxController.swift（透传）、LocalServiceCatalogRuntime.swift（两种runtime桥接）、ServiceMenuView.swift（显示）；对应测试和现有隔离设置harness。避免新框架、新状态机枚举或配置schema迁移。若实现需要明显扩大边界，先向主代理报告。
