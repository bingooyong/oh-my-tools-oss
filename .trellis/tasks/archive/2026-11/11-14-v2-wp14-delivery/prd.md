# WP14 发布构建与文档收口

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.4 (final)
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

基于明确版本与已通过门禁交付本地候选包；远端发布与安装需独立授权。

## Evidence and source

- [02-发布与运行保障.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/04-质量/02-发布与运行保障.md)
- [01-Trellis任务DAG.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/05-执行/01-Trellis任务DAG.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP13 跨模块集成与全量验收](../11-14-v2-wp13-acceptance/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 准确源码/构建/版本 provenance 与 universal candidate
- bundle/helper/licenses/signature/payload/checksum核验
- 迁移/安装/使用/回滚文档与发布说明
- Developer ID/公证/CI可用性真实状态

## Acceptance criteria

- WP14-AC1: 不覆盖既有tag/资产，不影响ToolDock Latest
- WP14-AC2: 来源为同一干净源码版本，签名等级真实
- WP14-AC3: 发布payload无配置/信任/日志/偏好/secret
- WP14-AC4: 旧用户App/原配置不用于自动化测试
- WP14-AC5: 签名/公证/CI缺失明确BLOCKED或本地候选状态

- 门禁：Q-001, Q-003, Q-006, Q-012, Q-015, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-012
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。
