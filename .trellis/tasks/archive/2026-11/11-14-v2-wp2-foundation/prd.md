# WP2 共用底座与原生主窗口

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.0
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

在现有执行器、配置、审计与服务目录上补齐模块注册、版本化查询/事件和主窗口。

## Evidence and source

- [03-领域模型与事件契约.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/03-领域模型与事件契约.md)
- [04-配置与扩展机制.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/04-配置与扩展机制.md)
- [05-安全与隐私设计.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/05-安全与隐私设计.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP1 增量架构与兼容性 ADR](../11-14-v2-wp1-architecture/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 模块注册与独立可用性/开关
- 统一 Observation envelope 与 Application Query 接口
- 可取消 EventBus/调度、操作关联及脱敏审计
- 原生主窗口/导航和轻量菜单入口
- 新增命名空间配置与 Keychain reference 边界；按批准 ADR 迁移

## Acceptance criteria

- WP2-AC1: 旧 config.yaml/信任/所有权/偏好原字节保留且不自动授信
- WP2-AC2: 损坏、新版本、未知执行字段均不产生行动
- WP2-AC3: 旧 UI/HTTP401/403/Stop 证明/Ports/Smart Break 回归
- WP2-AC4: 退出取消所有新订阅/任务/窗口
- WP2-AC5: 依赖/模块缺失显示 Unknown 或配置引导
- WP2-AC6: 无新常驻 helper，无 shell 拼接

- 门禁：Q-001, Q-002, Q-003, Q-005, Q-006, Q-012, Q-013, Q-014, Q-015, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-010, RTM-011, RTM-012, G-001, G-002, G-003, G-004, G-005, G-006, G-007, G-008, E2E-08
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。

## GATE-V20 — V2.0 阶段验收与本地候选

本工作包拥有该阶段门禁，任务关闭前执行累计适用 P0/资源/兼容验收并生成本地候选证据。前置工作包：WP0, WP1, WP2；前一门禁：无（首期）。禁用功能需证明无法触发，未上线功能不计成功验收。

- [ ] 汇总累计适用 Q/RTM/E2E，确认 P0 无失败或缺证据，Q-016 符合冻结预算。
- [ ] 记录 Debug/Release 与两架构构建、签名/helper/配置兼容、本地候选校验；平台实测与编译分列。
- [ ] 更新本阶段报告、限制与回滚信息；前一门禁未通过时不接受本阶段。

WP13/WP14 不需在本阶段启动，它们仅承担最终 V2.4 汇总。公开发布/安装另需具体授权。
