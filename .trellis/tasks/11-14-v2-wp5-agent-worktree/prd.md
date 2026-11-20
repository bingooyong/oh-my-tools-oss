# WP5 Agent 与 Worktree 并行闭环

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.1
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

建立 Task/Project/Worktree/Agent 关联并验证多 Agent 目录与身份隔离。

## Evidence and source

- [03-版本路线图.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/00-总纲/03-版本路线图.md)
- [06-模块间接口契约.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/06-模块间接口契约.md)
- [03-端到端验收场景.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/04-质量/03-端到端验收场景.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP3 Agent Center 与会话监督](../11-14-v2-wp3-agents/prd.md)
- [WP4 Git Repository 与 Worktree 安全管理](../11-14-v2-wp4-worktrees/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 应用服务级关联与幂等启动入口
- 退出/失败不自动删除 Worktree 的恢复流程
- 独立任务 E2E 证据与冲突保护

## Acceptance criteria

- WP5-AC1: 两个不同 Worktree/分支启动不同 Provider（有安装时）
- WP5-AC2: Stop 一个会话不影响另一个或外部进程
- WP5-AC3: 3–5 会话压力测试登记为 P1
- WP5-AC4: 工作树有变更时保留，清理须确认

- 门禁：Q-003, Q-004, Q-005, Q-006, Q-014, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-001, RTM-002, G-003, G-004, G-005, E2E-01
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。

## GATE-V21 — V2.1 阶段验收与本地候选

本工作包拥有该阶段门禁，任务关闭前执行累计适用 P0/资源/兼容验收并生成本地候选证据。前置工作包：WP0, WP1, WP2, WP3, WP4, WP5；前一门禁：GATE-V20。禁用功能需证明无法触发，未上线功能不计成功验收。

- [ ] 汇总累计适用 Q/RTM/E2E，确认 P0 无失败或缺证据，Q-016 符合冻结预算。
- [ ] 记录 Debug/Release 与两架构构建、签名/helper/配置兼容、本地候选校验；平台实测与编译分列。
- [ ] 更新本阶段报告、限制与回滚信息；前一门禁未通过时不接受本阶段。

WP13/WP14 不需在本阶段启动，它们仅承担最终 V2.4 汇总。公开发布/安装另需具体授权。
