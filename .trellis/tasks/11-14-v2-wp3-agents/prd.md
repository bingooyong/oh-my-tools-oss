# WP3 Agent Center 与会话监督

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.1
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

按 Provider 能力发现、启动和观察已登记 Agent，保持元数据及证据可见性。

## Evidence and source

- [01-Agent管理中心.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块PRD-SDD/01-Agent管理中心.md)
- [01-Agent-Center-SDD.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块SDD/01-Agent-Center-SDD.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP2 共用底座与原生主窗口](../11-14-v2-wp2-foundation/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- Provider Registry、版本/能力矩阵与安全启动模板
- 长期会话监督/TTY 边界，区别有限命令执行器
- 会话元数据索引、Unknown/结构化状态解析
- 原生列表、终端跳转、确认 Stop 与可靠通知

## Acceptance criteria

- WP3-AC1: Provider 缺失/版本不支持/路径改变正确降级
- WP3-AC2: 无私有会话格式写入、无全文对话抓取
- WP3-AC3: 仅存活或 tmux 存在不显示可信 Agent 活跃
- WP3-AC4: PID 复用与外部会话不可获得 Stop 权限
- WP3-AC5: 长会话取消/退出/pipe 生命周期有真实隔离证据

- 门禁：Q-002, Q-003, Q-005, Q-006, Q-013, Q-014, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-001, G-003, G-004, G-005, G-008, E2E-01, E2E-08
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。
