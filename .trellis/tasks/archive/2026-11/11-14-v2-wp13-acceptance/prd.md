# WP13 跨模块集成与全量验收

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.4 (final)
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

最终 V2.4 汇总 G/RTM/Q/E2E 证据并独立审核；V2.0–V2.3 门禁由 WP2/WP5/WP8/WP10 持有，最终验收读取其报告而非替代。

## Evidence and source

- [01-测试策略与验收门禁.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/04-质量/01-测试策略与验收门禁.md)
- [03-端到端验收场景.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/04-质量/03-端到端验收场景.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP5 Agent 与 Worktree 并行闭环](../11-14-v2-wp5-agent-worktree/prd.md)
- [WP7 本地 Container Host 管理与项目接入](../11-14-v2-wp7-containers/prd.md)
- [WP8 Environment Doctor 只读诊断](../11-14-v2-wp8-doctor/prd.md)
- [WP9 GitLab 多实例只读集成](../11-14-v2-wp9-gitlab/prd.md)
- [WP10 Log Center 有界读取与脱敏](../11-14-v2-wp10-logs/prd.md)
- [WP11 TLS 与公有证书只读诊断](../11-14-v2-wp11-tls/prd.md)
- [WP12 按需 CLI 与只读 stdio MCP](../11-14-v2-wp12-cli-mcp/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- Q-001–016 与 E2E-01–08 验收报告
- P1压力/性能基准与真实硬件/可访问性检查
- 安全审查、未执行/失败/豁免清单
- 核对前四阶段门禁证据并执行最终 V2.4 的全量验收与性能预算

## Acceptance criteria

- WP13-AC1: P0失败不得发布/合并
- WP13-AC2: Mock/源码/历史结果不可代替本轮真实集成
- WP13-AC3: arm64运行与x86_64编译分开，Intel/macOS14实机明确
- WP13-AC4: 所有测试仅操作独立测试拥有资源
- WP13-AC5: 物理SmartBreak/VoiceOver/菜单hit-test保留独立验收

- 门禁：Q-001, Q-002, Q-003, Q-004, Q-005, Q-006, Q-007, Q-008, Q-009, Q-010, Q-011, Q-012, Q-013, Q-014, Q-015, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-001, RTM-002, RTM-003, RTM-004, RTM-005, RTM-006, RTM-007, RTM-008, RTM-009, RTM-010, RTM-011, RTM-012, G-001, G-002, G-003, G-004, G-005, G-006, G-007, G-008, G-009, G-010, E2E-01, E2E-02, E2E-03, E2E-04, E2E-05, E2E-06, E2E-07, E2E-08
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。
