# MacDevPilot 后续模块规划

日期：2026-11-14。状态：Trellis planning，模块尚未实施。

以现有 `apps/mac-devpilot` 原生应用为宿主，保留图标菜单、Services、Ports、Settings 和 Smart Break。新增工作台由用户主动打开；各模块按需加载，共用查询与安全执行边界。原始需求见[文档包目录](../Oh-My-Tools-V2.0-Documentation/README.md)，执行依据为[Trellis 母规划](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/prd.md)。

## 模块与可验收结果

| 阶段 / 工作包 | 模块 | 首期功能 | 验收结果 |
| --- | --- | --- | --- |
| V2.0 / WP0–WP2 | 共用底座与原生工作台 | 旧功能基线、资源预算、模块注册、统一查询/事件、原生导航和配置兼容 | 旧功能回归；损坏配置保留；缺失模块正确降级；窗口关闭与退出释放新资源 |
| V2.1 / [WP3](../../.trellis/tasks/11-14-v2-wp3-agents/prd.md) | Agent Center | Provider 能力检测、安全启动模板、长期会话监督、状态列表、终端跳转、确认 Stop | 仅进程存活显示 Unknown；外部会话不能获得 Stop 权限；长期运行和退出有隔离证据 |
| V2.1 / [WP4](../../.trellis/tasks/11-14-v2-wp4-worktrees/prd.md) | Git / Worktree | 仓库登记、创建工作树、dirty/untracked/unmerged 检查、Diff 概览、删除确认 | 主仓库、脏工作树和活跃会话受到保护；删除前复核；不自动 merge/push |
| V2.1 / [WP5](../../.trellis/tasks/11-14-v2-wp5-agent-worktree/prd.md) | Agent + Worktree 闭环 | 在独立分支与工作树中运行多个 Agent，保留失败后的工作现场 | 两个会话互不影响；停止一个不影响另一个；有改动的工作树保留 |
| V2.2 / [WP6](../../.trellis/tasks/11-14-v2-wp6-workspace/prd.md) | Project Workspace | 项目配置、服务依赖 DAG、受权启动/停止、服务与端口关联 | 依赖失败阻断下游；退出码与健康证据分开；仅补偿本次启动且能证明所有权的资源 |
| V2.2 / [WP7](../../.trellis/tasks/11-14-v2-wp7-containers/prd.md) | Container | 本地 Docker Host、容器状态/端口/logs/stats、项目容器接入 | 使用隔离测试容器；不切换用户 context；删除有确认；inspect/env 不泄露秘密 |
| V2.2 / [WP8](../../.trellis/tasks/11-14-v2-wp8-doctor/prd.md) | Environment Doctor | 工具/版本/端口/服务只读诊断、Finding、建议与报告 | 区分权限拒绝、未知、陈旧与失败；报告有证据；建议不自动执行 |
| V2.3 / [WP9](../../.trellis/tasks/11-14-v2-wp9-gitlab/prd.md) | GitLab | 多实例登记、Keychain 引用、MR/Pipeline 只读 Inbox、浏览器跳转 | 401/403/429、分页、超时正确显示；无远端写入；认证不跨 Host |
| V2.3 / [WP10](../../.trellis/tasks/11-14-v2-wp10-logs/prd.md) | Log Center | 已登记来源的有界 tail、轮转、过滤/搜索、脱敏预览与导出 | 大文件、超长行、背压不突破预算；关闭页面释放读取资源；不扫描 Home |
| V2.4 / [WP11](../../.trellis/tasks/11-14-v2-wp11-tls/prd.md) | TLS / PKI Inspector | 公有 PEM/DER 解析、明确目标的 DNS/TCP/TLS 探测与报告 | 主机名、有效期、信任、链缺失及各阶段失败分开；不读取私钥或关闭系统校验 |
| V2.4 / [WP12](../../.trellis/tasks/11-14-v2-wp12-cli-mcp/prd.md) | CLI / MCP Bridge | 按需 CLI JSON 查询、只读 stdio MCP、共享应用查询服务 | stdout 仅协议；无写工具/任意 shell/监听端口；取消、越权、超限与 App 不在线正确收尾 |

九个业务模块为 Agent、Worktree、Workspace、Container、Doctor、GitLab、Log、TLS 和 CLI/MCP；WP5 是跨模块工作流，WP0–WP2 是共用底座。

## 依赖与优先顺序

先完成 [WP0 基线](../../.trellis/tasks/11-14-v2-wp0-baseline/prd.md)，再由 [WP1](../../.trellis/tasks/11-14-v2-wp1-architecture/prd.md) 冻结接口、资源预算和兼容性 ADR，之后实施 [WP2](../../.trellis/tasks/11-14-v2-wp2-foundation/prd.md)。WP3/WP4 可在共享契约冻结后分开推进，WP5 负责闭环。WP6 先冻结容器接口，WP7 实接，WP8 再形成完整项目诊断；Log Center 等待 Agent 与 Container 的来源契约。CLI/MCP 最后接入稳定查询服务。

完整依赖见[15 个工作包及 DAG](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/implement.md)。V2.0–V2.3 的适用集成与本地候选门禁分别由 WP2/WP5/WP8/WP10 承担，前一阶段门禁通过后再接受下一阶段；[WP13](../../.trellis/tasks/11-14-v2-wp13-acceptance/prd.md)/[WP14](../../.trellis/tasks/11-14-v2-wp14-delivery/prd.md) 承担最终 V2.4 全量验收与交付。远端发布仍需具体授权。

## 资源与兼容性要求

此前约 83% CPU 的报告仍需在 WP0 跟踪。短时低占用不能替代原因定位或长时验收；测量矩阵与各工作包责任见[资源验收方案](RESOURCE-ACCEPTANCE.md)。新增模块必须有刷新频率、并发、取消、缓冲和保留预算，隐藏页面不得继续全量刷新；Agent 或容器业务进程 CPU 与 App 自身开销分别报告。

复用现有有限 ProcessExecutor、配置/信任存储、审计、Colima/tmux/Ports 控制与 Smart Break 生命周期。Agent 长会话需要独立监督设计，不能通过移除有限执行器的 600 秒上限实现。保留 macOS 14+ 与双架构构建，旧数据、bundle ID 和既有服务退出语义；SQLite、存储迁移和新增依赖在所属阶段单独评审。

本轮保留原始导入文档，更新现有 16 个 planning 任务。后续先评审 WP0 的最终方案；实施、真实服务操作、应用安装及发布分别按相应范围推进。
