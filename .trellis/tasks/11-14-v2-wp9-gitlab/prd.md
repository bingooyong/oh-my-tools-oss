# WP9 GitLab 多实例只读集成

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.3
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

对用户登记 GitLab Host 提供 Projects/MR/Pipeline/Jobs 只读聚合。

## Evidence and source

- [06-GitLab集成.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块PRD-SDD/06-GitLab集成.md)
- [06-GitLab-SDD.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块SDD/06-GitLab-SDD.md)
- [05-安全与隐私设计.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/05-安全与隐私设计.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP2 共用底座与原生主窗口](../11-14-v2-wp2-foundation/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 实例登记与 Keychain Token reference
- 有界 URLSession 客户端/host/redirect/cancel/pagination/rate-limit
- 缓存 Stale、原生 Inbox 和浏览器跳转

## Acceptance criteria

- WP9-AC1: 401/403/429/分页/超时/重定向/不可信TLS正确映射
- WP9-AC2: 仅已登记 Host，无任何远端写请求
- WP9-AC3: Token 不进入URL/argv/日志/普通配置/截图
- WP9-AC4: Keychain取消/拒绝降级；测试用合成值和独立测试实例

- 门禁：Q-003, Q-006, Q-008, Q-013, Q-014, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-006, RTM-011, G-003, G-007, G-008, E2E-05
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。
