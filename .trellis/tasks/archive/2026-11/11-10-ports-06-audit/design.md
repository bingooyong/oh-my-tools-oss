# 技术设计

沿用父Ports research/contracts.md §C与已实现PortAuditRetentionPolicy。文件责任为新PortAuditEvent.swift、现有OperationJournal.swift、相关测试；不改UI、控制器、偏好存储。typed事件包括operationID/timestamp/action/ports/pid/identityDigest/associationID/stage/outcome/reason/durationMs。事件reason/outcome使用封闭枚举或受约束类型，不能插入原始诊断。journal提供独立append重载与读取新事件接口，不把新事件伪装成serviceID/stdout；旧preview保持旧行为，兼容旧行。

保留策略days1...30、maxBytes1MiB...16MiB；默认7days/3MiB；使用同journal安全FD边界，仅清既有约定命名文件。先检查全部相关存储，禁止跟随链接。根会话随后将policy用于生产runtime。

此为已冻结审计设计的责任拆分，主会话已审阅；无新的产品取舍。
