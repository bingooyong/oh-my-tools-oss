# WP1 增量架构与兼容性 ADR

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.0
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

将源文档的 Proposed 方案与已验证 native 架构协调，冻结下一阶段共享契约。

## Evidence and source

- [01-总体技术架构SDD.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/01-总体技术架构SDD.md)
- [02-ADR技术决策.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/02-ADR技术决策.md)
- [06-模块间接口契约.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/06-模块间接口契约.md)
- [01-UI-UX设计规范.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/03-设计/01-UI-UX设计规范.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP0 现状审计与回归基线](../11-14-v2-wp0-baseline/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 现有/新增 Application Services 与模块边界
- 状态、事件、授权、运行资源与存储 ADR
- 主窗口信息架构与分阶段 UI 设计
- 按源 ADR ID 建立对照，不覆盖仓库同号 ADR

## Acceptance criteria

- WP1-AC1: 复用现有 App/Core/Runner，不替换 Web/Tauri
- WP1-AC2: 配置、品牌/路径、SQLite 与长会话监督决策有证据且经过评审
- WP1-AC3: Process-only Agent 状态保持 Unknown；Stop 不扩大信号范围
- WP1-AC4: 逐版本门禁与资源预算测量方法可执行

- WP1-AC5: 基于 WP0 冻结各场景的数字资源预算、平台差异与容差，并列明配置 watcher/偏好发布/Smart Break 的必要后台职责。

- 门禁：Q-002, Q-005, Q-012, Q-014, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-010, RTM-011, RTM-012, G-001, G-002, G-003
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。
