# WP2 Proposed design

## Boundaries

目标是现有 `apps/mac-devpilot` SwiftUI/AppKit + DevPilotCore + Runner 的增量工作。Web/Tauri/Plugin SDK 独立保留。模块协作经过 Application Services 与领域事件；不访问别的 ViewModel 或私有数据库表。

## Components and contracts

- 模块注册与独立可用性/开关
- 统一 Observation envelope 与 Application Query 接口
- 可取消 EventBus/调度、操作关联及脱敏审计
- 原生主窗口/导航和轻量菜单入口
- 新增命名空间配置与 Keychain reference 边界；按批准 ADR 迁移

- 候选修改/研究范围：`apps/mac-devpilot/Packages/DevPilotCore/`
- 候选修改/研究范围：`apps/mac-devpilot/Apps/MacDevPilot/`
- 候选修改/研究范围：`apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj`

具体文件名在实施前通过仓库搜索确定；以上是作用域，不是声称已有同名新组件。

## Compatibility and safety

- 保留 macOS14 原生部署目标和 arm64/x86_64 构建矩阵；独立 ToolDock macOS12 保持原有边界。
- 保留 config.yaml/信任摘要/ManagedServices/所有原生偏好，不将源文档建议 JSON/SQLite/OhMyTools 路径强行替换现有存储。
- 现有 ProcessExecutor 是有限命令边界（最长600s），不得伪装为长期Agent supervisor 或无限日志流接口。
- 查询与授权分开；Observation 不能授予执行/Stop 权限。PID身份复核、单目标信号、tmux完整证明沿用已验证策略；不使用 Process.terminate 或进程组/后代批量信号。
- Agent 只有进程/tmux存在时 Unknown；新增证据规则不得弱化已有服务/HTTP401/403/Ports判定。
- 模块依赖缺失/权限取消/配置不受支持可独立降级；事件/网络/IO/窗口都有可取消生命周期。

## Migration and rollback

新增功能默认无自动行动；新增配置使用版本化独立命名空间，执行字段仍严格校验。任何迁移先保留原字节，再备份/逐版本/失败回滚且不产生信任。SQLite、品牌/路径迁移、新target与新依赖都须在本阶段具体设计批准后执行。

回滚优先禁用新模块/恢复本任务代码差异；不得删除用户数据、移除既有所有权保护、覆盖既有发布资产或重启生产服务。

## Deferred technical evidence

在阶段启动前核验外部API/CLI版本（适用时）、冻结跨文件契约、确定有界输出/并发/刷新预算和可测量性能指标。本轮不声称已完成这些实现调查或真实硬件验收。

## Resource boundary

刷新、订阅、网络和读流的所有者及取消边界按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)冻结。数据/任务上限在实现前确定，隐藏页面停止全量刷新；必要后台职责单列预算。
