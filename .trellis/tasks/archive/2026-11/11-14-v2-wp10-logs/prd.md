# WP10 Log Center 有界读取与脱敏

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.3
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

从用户明确登记的 File/Process/Container 来源流式读取和检索日志。

## Evidence and source

- [07-Log-Center.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块PRD-SDD/07-Log-Center.md)
- [07-Log-Center-SDD.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块SDD/07-Log-Center-SDD.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP2 共用底座与原生主窗口](../11-14-v2-wp2-foundation/prd.md)
- [WP3 Agent Center 与会话监督](../11-14-v2-wp3-agents/prd.md)
- [WP7 本地 Container Host 管理与项目接入](../11-14-v2-wp7-containers/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- LogSource Registry 与可取消 bounded tail 接口
- 轮转/截断/超长行/背压/搜索/过滤
- 脱敏内存展示、预览与用户控制导出
- 与 Agent/Service/Container/Application Services 关联

## Acceptance criteria

- WP10-AC1: 不扫描 Home，不自动读取生产 dsh 日志
- WP10-AC2: 文件/消息/总缓冲/保留上限在实现前确定并压测
- WP10-AC3: 敏感内容在UI/持久化/导出前统一脱敏
- WP10-AC4: 轮转/文件替换/symlink/取消/退出不泄漏FD

- 门禁：Q-003, Q-006, Q-009, Q-013, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-007, G-003, G-005, G-008, E2E-03, E2E-08
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。

## GATE-V23 — V2.3 阶段验收与本地候选

本工作包拥有该阶段门禁，任务关闭前执行累计适用 P0/资源/兼容验收并生成本地候选证据。前置工作包：WP0, WP1, WP2, WP3, WP4, WP5, WP6, WP7, WP8, WP9, WP10；前一门禁：GATE-V22。禁用功能需证明无法触发，未上线功能不计成功验收。

- [ ] 汇总累计适用 Q/RTM/E2E，确认 P0 无失败或缺证据，Q-016 符合冻结预算。
- [ ] 记录 Debug/Release 与两架构构建、签名/helper/配置兼容、本地候选校验；平台实测与编译分列。
- [ ] 更新本阶段报告、限制与回滚信息；前一门禁未通过时不接受本阶段。

WP13/WP14 不需在本阶段启动，它们仅承担最终 V2.4 汇总。公开发布/安装另需具体授权。


## 2026-12-10 rescoping (desktop assistant plan v2.0, owner sign-off Q-04/Q-12)

**Reduced.** Log Center becomes only a bounded, redacted read-only input source for the Phase 1b @bot (DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md §2.2). No standalone Log Center window. Depends on the linear DiagnosticRedactor from 12-10-desktop-assistant-phase0.
