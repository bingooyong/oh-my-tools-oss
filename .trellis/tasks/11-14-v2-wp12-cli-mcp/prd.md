# WP12 按需 CLI 与只读 stdio MCP

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.4
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

在稳定 Application Query 服务之上提供按需 CLI/MCP，避免第二套业务实现。

## Evidence and source

- [09-CLI-MCP-Bridge.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块PRD-SDD/09-CLI-MCP-Bridge.md)
- [09-CLI-MCP-SDD.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块SDD/09-CLI-MCP-SDD.md)
- [06-模块间接口契约.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/06-模块间接口契约.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP3 Agent Center 与会话监督](../11-14-v2-wp3-agents/prd.md)
- [WP4 Git Repository 与 Worktree 安全管理](../11-14-v2-wp4-worktrees/prd.md)
- [WP5 Agent 与 Worktree 并行闭环](../11-14-v2-wp5-agent-worktree/prd.md)
- [WP6 Project Workspace 与服务 DAG](../11-14-v2-wp6-workspace/prd.md)
- [WP7 本地 Container Host 管理与项目接入](../11-14-v2-wp7-containers/prd.md)
- [WP8 Environment Doctor 只读诊断](../11-14-v2-wp8-doctor/prd.md)
- [WP9 GitLab 多实例只读集成](../11-14-v2-wp9-gitlab/prd.md)
- [WP10 Log Center 有界读取与脱敏](../11-14-v2-wp10-logs/prd.md)
- [WP11 TLS 与公有证书只读诊断](../11-14-v2-wp11-tls/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 版本化 CLI read commands 与 JSON 输出
- stdio MCP schema/协议与只读工具清单
- 本地数据访问/会话权限/资源预算/取消边界 ADR
- 独立 executable target（经设计批准）与打包许可清单

## Acceptance criteria

- WP12-AC1: 无任意shell/写工具/监听端口
- WP12-AC2: stdout只含协议消息；日志stderr且脱敏
- WP12-AC3: 未登记路径/Host/超大输出/越权调用被拒绝
- WP12-AC4: 只读API不绕过原App信任/进程控制证明
- WP12-AC5: App不可用/退出/并发客户端返回明确信息且正常收尾

- 门禁：Q-002, Q-003, Q-006, Q-011, Q-013, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-009, G-009, G-010, E2E-07, E2E-08
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。


## 2026-12-10 rescoping (desktop assistant plan v2.0, owner sign-off Q-04/Q-12)

**Deferred to Track B S2.** No inbound MCP server or Presence export in Track A (Q-12). Revisit only with a concrete local consumer, as a separate helper process (DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md §2.3).
