# Incremental native design — Proposed

## Evidence and authority

Source: imported overall SDD/ADR/contracts; actual implementation anchors are in `research/repository-baseline.md`, source conflicts in `research/source-requirements.md`。本文件为规划设计，未将来源Proposed ADR改成已接受决策。优先保留已验证的native架构和安全契约。

## Architecture

```mermaid
flowchart TD
  Menu[Existing icon-only menu and Settings] --> Query[Application Queries and projections]
  Window[New native Workbench window] --> Query
  Transport[Later CLI and stdio MCP] --> Query
  Query --> Domain[Versioned snapshots / events / errors]
  Actions[Explicit UI actions] --> Policy[Trust / confirmation / identity / audit]
  Policy --> UseCases[Application coordinators]
  UseCases --> Adapters[Built-in Agent / Git / Docker / GitLab / Log / TLS adapters]
  UseCases --> Existing[Existing service / Colima / Ports controllers]
  Adapters --> Infra[Finite executor / owned session supervisor / config / Keychain]
  Existing --> Infra
```

边界落实在现有 `Packages/DevPilotCore` 和 `Apps/MacDevPilot`；Runner仍是内部授权传输，不暴露为公共CLI。后续CLI/MCP独立可执行target须先冻结访问架构，不增加常驻HTTP监听或第二套可写配置业务。模块不能跨VM、私有表或内部Adapter调用。

## Reuse map

| Existing | Incremental change | Avoid |
| --- | --- | --- |
| ToolLocator/CommandPolicy/ProcessExecutor | 新Adapter的有限命令校验复用 | 去掉600s上限支持长期会话 |
| ConfigRepository/service-trust/ManagedServices | 保持权威YAML，新增命名空间与版本适配 | 改文件名/覆盖trust/将未知字段授信 |
| ServiceCatalogModel/LocalServiceCatalogRuntime | 只读Query投影，项目/原生主窗口入口 | 新UI绕过Stop身份/owner/proposal校验 |
| DomainModels/StateReducer/Observation | 明确V2 envelope和legacy adapter | 同名类型冲突或修改既有Codable结构 |
| OperationJournal/redaction | 事件/audit适配，后续来源受限日志接口 | 原始业务输出写入event/DB/UI |
| Ports/SmartBreak | 复用原有状态/窗口控制，增加查询入口 | 全局kill、自动操作服务或新的敏感传感器 |

## Local ADR inventory

这些是本规划独立ID，不能覆盖仓库既有ADR-001等编号。

| ID | Recommendation | Readiness / owning phase |
| --- | --- | --- |
| V2-ADR-001 | Native MacDevPilot 增量宿主，保留 Web/Tauri/SDK 独立边界、既有 bundle/macOS 支持 | 宿主由本轮用户目标明确；增量契约 WP1 评审 |
| V2-ADR-002 | 显式Application Query和Observation/Event envelope，已发布DTO用adapter | Proposed, WP1冻结 / WP2实现 |
| V2-ADR-003 | config.yaml仍权威；新增设置/索引用独立版本化边界，SQLite只在必要性和迁移评审后采用 | Proposed, WP1/WP2；无本轮依赖授权 |
| V2-ADR-004 | 有限命令与Agent长会话/TTY supervisor分开，精确身份和bounded cleanup不变 | Required research, WP1/WP3；未证明模式禁用 |
| V2-ADR-005 | 全局状态仅按来源证据、TTL；Agent存活不等于任务活跃 | Proposed source reconciliation, WP1/WP2/WP3 |
| V2-ADR-006 | 内置声明式Adapter；不联通Web插件权限或任意动态native代码 | Proposed, WP1/WP2 |
| V2-ADR-007 | 查询/安全写/危险操作权力分开；官方Provider Stop也需独立证明 | Proposed source reconciliation, WP1/feature tasks |
| V2-ADR-008 | Workspace冻结抽象Container Service，WP7后完成真实集成 | Proposed, WP1/WP6/WP7 |
| V2-ADR-009 | CLI/MCP按需stdio只读，共享query服务；读取范围、App不在线策略和IPC先设计 | Required research, WP12 before activation |
| V2-ADR-010 | 原生工作台显式打开，菜单图标/设置保留；主窗口关闭/退出/Dock行为先验收 | Proposed, WP1/WP2 |

## State, events and operations

- Snapshot明确source、observedAt/expiresAt、confidence、lastError和schemaVersion；失效转Stale/Unknown。事件信封含eventID/type/version/time/sourceModule/correlationID，payload无Secret。
- Query接口按来源ServiceQuerying/ProjectQuerying/AgentSessionQuerying/WorktreeQuerying/PortQuerying/DiagnosticRunning设计；UUID与现有String ID映射先冻结，不能暗改已有public身份。
- Query可取消、不授信/不预备Stop。动作先有绑定目标/摘要/owner/proposal/到期的权力，审计intent，再最后复核，沿用现有单目标执行。
- EventBus为有界短期事件投递，不作为数据库队列；订阅者幂等、失败隔离、可取消。UI负责展示和用户动作，执行/IO不进入View。

## Config and persistence

旧MacDevPilot/config.yaml、previous/last-good YAML、service-trust.json、ManagedServices和全部偏好是兼容基线。严格执行配置拒绝未知字段/类型；新的展示性JSON可保留未知字段，但不得导致旧安全边界宽松解码。任何不受支持/损坏数据保留原字节、display-only last-good，零行动。

项目 `.ohmytools/project.yaml` 是新增版本化配置，不覆盖服务文件；canonical root/cwd/executable、引用Keychain、信任摘要和授权变更必须独立校验。迁移先备份原字节，逐版本验证，原子发布/冲突拒绝和失败回滚；导入/迁移/模块开启不自动产生启动或信任。

Keychain仅保存凭证；索引/报告存必要元数据。SQLite选择/应用支持路径变更/CLI命名/包ID变更均留待具体ADR且需对应范围批准；本轮不新增库。

## Lifecycle contract and unresolved technical risk

保留现有已登记detach服务在App退出时的语义，不能因统一“退出清理”批量Stop用户原有服务。新polls/subscriptions/tail/network/window均绑定App、可取消并在退出清理。

长Agent启动模式必须证明由本App监督的身份、TTY/terminal引用和安全退出；无法保证的detach/忽略TERM模式保持不支持，或在后续产品范围评审中明确用户接管语义。不得以新的进程树信号去满足“无残留”。cleanupPending必须保留为失败/未完成证据，不能在Q-003伪报PASS。已有服务生命周期和新增Agent生命周期分开验收。

## Network and resource limits

GitLab只配置Host/HTTPS/Keychain、分页、限流、取消及不跨host带认证；TLS/Doctor/MCP网络读工具仍限用户明确输入/登记范围。只读不等于任意内网扫描许可。

继承所有现有字节/时间/文件限制。新日志缓冲、CLI/MCP 消息、Provider 解析、并发/TTL/刷新、SQLite 保留在 WP0 测基线/WP1 分配预算/对应 WP 冻结。未量化的性能预算明确为阶段准入项，不编造绝对 CPU/RAM 指标。

具体测量与关闭页面/取消/退出要求见[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)。既有配置 watcher 每 2 秒刷新、偏好发布和 Smart Break 的 tick/传感器是 WP0 需测量的路径，不是已确认的 83% 根因；未来调度以模块可用性、可见性、必要后台职责、取消及预算为边界。

V2.0–V2.3 的验收/本地候选门禁由关闭该阶段的 WP2/WP5/WP8/WP10 持有，累计依赖和前一门禁单独写入 `task-dag.json.milestone_gates`。模块技术依赖仍保留原始图；WP13/WP14 仅为最终 V2.4 验收交付，因此中间版本不需要提前启动尚未满足依赖的最终任务。

## Rollback and release boundaries

回滚优先禁用新模块/回滚本阶段代码，保持原始数据/信任/所有权保护与老UI。Xcode/SPM共享文件单一owner；未来并行实现使用独立Worktree和明确模块ownership。平台/签名/发布前缀与Tauri更新机制各自保留，现有发布资产不可覆盖。
