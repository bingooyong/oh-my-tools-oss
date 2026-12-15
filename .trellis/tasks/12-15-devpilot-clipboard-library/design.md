# 决策与接口

## 第一性原理与 JEV 决策记录

沿用仓库桌宠方案的决策记录方式，按判断、证据与用户价值比较。最高优先级是用户可控和已有内容可恢复，其次是可检索与资源透明。以本地 PasteMemo 8b8383f 的 README_zh、StorageUsage、StorageCleaner、MainWindowView 对照 0499b76。

|判断|证据|价值和代价|
|---|---|---|
|磁盘统计与内容统计分列|SQLite 删除后保留空闲页，原库还混有会话项|按文件和页实测，区分内容净值、分配与可复用量，避免虚报释放|
|采用磁盘永久策略和安全写入上限|原 trimmed 同时按时间、条数、字节淘汰，readEntries 还在启动检查预算|跳过全部自动淘汰，达到上限拒绝新写并允许手工整理。保留现有文件保护和有界内存。仅取消时间或盲目增大数据库均会损害用户数据|
|把长期模式标记与数据写入同一事务|偏好与 SQLite 可能单独恢复|启动先识别受保护库，避免旧偏好触发删除。确认切回后才允许有限保留|
|在 Core 对已接收数据派生互斥类型|Entry 仅有 text/image，来源可能未知|一次分类并按来源聚合，面板快捷键复用同一结果。无需重新读取剪贴板或推断文件权限|
|优先时间筛选、容量分布与删除预览|参考产品包含导出、自动化、MCP 和文件处理|本期聚焦本地检索与可控保存，跨应用共享和备份需独立的隐私与恢复设计|

## 所有权

Core 的 ClipboardHistoryRepository、ClipboardDiskStorage 和新增分类统计类型负责策略、身份校验、事务与只读统计。App 的 ClipboardController 负责偏好与状态同步，ClipboardSettingsView 管理确认及展示，ClipboardPanel 复用 ClipboardEntry.category 和 sourceKey。保持当前 v1 偏好及旧表迁移路径。使用合成 Core 测试与隔离 AppKit harness 验证。
