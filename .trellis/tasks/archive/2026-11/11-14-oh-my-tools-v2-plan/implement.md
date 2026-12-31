# Work-package roadmap — not started

## Current delivery and activation boundary

本轮只完成导入、研究、规划和校验。全部任务planning。下一候选WP0；经后续批准其最新计划后启动该子任务，母任务不直接实施模块。其他工作包是backlog，开始前需各自收敛和阶段评审。不能把父子关系当作依赖系统。

## Work packages

| WP | Task | Release | Depends on |
| --- | --- | --- | --- |
| WP0 | [现状审计与回归基线](../11-14-v2-wp0-baseline/prd.md) | V2.0 | — |
| WP1 | [增量架构与兼容性 ADR](../11-14-v2-wp1-architecture/prd.md) | V2.0 | WP0 |
| WP2 | [共用底座与原生主窗口](../11-14-v2-wp2-foundation/prd.md) | V2.0 | WP1 |
| WP3 | [Agent Center 与会话监督](../11-14-v2-wp3-agents/prd.md) | V2.1 | WP2 |
| WP4 | [Git Repository 与 Worktree 安全管理](../11-14-v2-wp4-worktrees/prd.md) | V2.1 | WP2 |
| WP5 | [Agent 与 Worktree 并行闭环](../11-14-v2-wp5-agent-worktree/prd.md) | V2.1 | WP3, WP4 |
| WP6 | [Project Workspace 与服务 DAG](../11-14-v2-wp6-workspace/prd.md) | V2.2 | WP2 |
| WP7 | [本地 Container Host 管理与项目接入](../11-14-v2-wp7-containers/prd.md) | V2.2 | WP6 |
| WP8 | [Environment Doctor 只读诊断](../11-14-v2-wp8-doctor/prd.md) | V2.2 | WP2, WP6, WP7 |
| WP9 | [GitLab 多实例只读集成](../11-14-v2-wp9-gitlab/prd.md) | V2.3 | WP2 |
| WP10 | [Log Center 有界读取与脱敏](../11-14-v2-wp10-logs/prd.md) | V2.3 | WP2, WP3, WP7 |
| WP11 | [TLS 与公有证书只读诊断](../11-14-v2-wp11-tls/prd.md) | V2.4 | WP2 |
| WP12 | [按需 CLI 与只读 stdio MCP](../11-14-v2-wp12-cli-mcp/prd.md) | V2.4 | WP3, WP4, WP5, WP6, WP7, WP8, WP9, WP10, WP11 |
| WP13 | [跨模块集成与全量验收](../11-14-v2-wp13-acceptance/prd.md) | V2.4 最终 | WP5, WP7, WP8, WP9, WP10, WP11, WP12 |
| WP14 | [发布构建与文档收口](../11-14-v2-wp14-delivery/prd.md) | V2.4 最终 | WP13 |

```mermaid
flowchart TD
  WP0 --> WP1
  WP1 --> WP2
  WP2 --> WP3
  WP2 --> WP4
  WP3 --> WP5
  WP4 --> WP5
  WP2 --> WP6
  WP6 --> WP7
  WP2 --> WP8
  WP6 --> WP8
  WP7 --> WP8
  WP2 --> WP9
  WP2 --> WP10
  WP3 --> WP10
  WP7 --> WP10
  WP2 --> WP11
  WP3 --> WP12
  WP4 --> WP12
  WP5 --> WP12
  WP6 --> WP12
  WP7 --> WP12
  WP8 --> WP12
  WP9 --> WP12
  WP10 --> WP12
  WP11 --> WP12
  WP5 --> WP13
  WP7 --> WP13
  WP8 --> WP13
  WP9 --> WP13
  WP10 --> WP13
  WP11 --> WP13
  WP12 --> WP13
  WP13 --> WP14
```

原始28条边全部保留；额外WP6→WP8、WP7→WP8、WP3→WP10、WP7→WP10、WP5→WP12是本地完整集成依赖。WP6先冻结容器接口，WP7实现接口；禁止反向增加WP7→WP6造成循环。版本顺序优先V2.0→2.1→2.2→2.3→2.4，DAG边仅描述最低技术依赖。

## Ordered execution checklist

- [ ] 用户评审母规划；只批准下一阶段，不自动推进全部backlog。
- [ ] WP0 刷新工具链/旧功能隔离测试基线和物理验收缺口；测量资源矩阵并保留历史 83% CPU 开放问题。
- [ ] WP1收敛共享接口、配置/历史/生命周期/窗口/预算ADR，再展示WP2最终方案。
- [ ] WP2增量补齐底座与主窗口，先通过V2.0适用Q门禁。
- [ ] WP3/WP4分开冻结长期Agent/Worktree安全契约，再做WP5独立工作区闭环。
- [ ] WP6受权Service DAG，再WP7本地容器实接、WP8只读Doctor。
- [ ] WP9只读GitLab、WP10受限来源日志闭环。
- [ ] WP11公有证书/TLS、WP12共享服务上只读stdio transport。
- [ ] V2.0–V2.3 由 WP2/WP5/WP8/WP10 在关闭前完成各自累计验收/本地候选门禁；不提前启动最终任务。
- [ ] V2.4 由 WP13 核对前四阶段报告并执行全量 RTM/Q/E2E，WP14 生成精确来源候选包与文档；远端发布/真实安装另需明确授权。

## Milestone gates

| Milestone | Mandatory Q coverage | End-to-end / special evidence |
| --- | --- | --- |
| V2.0 | Q001/002/003/005/006/012/013/014/015/016 | 新主窗口/模块降级/旧功能回归/退出；Agent尚未实现的退出路径不算PASS |
| V2.1 | 继承V2.0 + Q004 | E2E01，3–5 Agents压力（P1），精确身份、Worktree安全、Agent退出 |
| V2.2 | 继承 + Q007 | E2E02/04；Doctor独立报告，日志关联完整E2E03在WP10后 |
| V2.3 | 继承 + Q008/009 | E2E03/05，鉴权/限流/分页与有界脱敏日志 |
| V2.4 | 全Q001–016 | E2E01–08，TLS错误分期、MCP协议/权限与App退出 |

### Gate ownership and prerequisites

| Gate | 验收 / 本地候选 owner | 累计前置工作包 | 前一门禁 |
| --- | --- | --- | --- |
| GATE-V20 | WP2 / WP2 | WP0–WP2 | — |
| GATE-V21 | WP5 / WP5 | WP0–WP5 | GATE-V20 |
| GATE-V22 | WP8 / WP8 | WP0–WP8 | GATE-V21 |
| GATE-V23 | WP10 / WP10 | WP0–WP10 | GATE-V22 |
| GATE-V24 | WP13 / WP14 | WP0–WP12；候选另需 WP13 | GATE-V23 |

这些门禁与模块技术 DAG 分开记录于 `task-dag.json.milestone_gates`，各中间 owner 的 PRD/implement 有验收和候选清单。工作包完成技术实现不代表门禁通过，门禁未通过不得关闭对应交付或接受下一阶段。所有门禁保持 PLANNED，失败/缺证据阻断本地候选接受；公开发布仍单独授权。

Q-016 覆盖全部工作包。资源测量、数字预算冻结及模块责任见[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)，来源 46 个验收 ID 的数量不变。

禁用/未上线功能的相关成功场景标N/A并测试能力不可触发，不能标PASS。每次发布适用P0失败/缺证据阻断发布/合并；P1失败登记影响和明确豁免。Intel/macOS14/VoiceOver/物理Smart Break结果单列，不以编译或Mock替代。

## Validation commands and scope

本轮校验：源 ZIP/清单 hash、所有任务上下文、父子链接、33 边模块 DAG、5 个阶段门禁、46 追溯 ID、相对文件链接、仅文档任务变更及 `git diff --check`。可复跑 `python3 docs/oh-my-tools-v2/validate-plan.py`；详情见 `research/plan-validation.json`。没有运行产品测试/build。

未来native代码：定向Swift Testing → `bash apps/mac-devpilot/scripts/verify.sh unit` →按影响 `build` → `bundle`；具体序列已写各子任务。现有 `verify.sh all/contract/integration/ui` 显式BLOCKED；旧 `native-ui` 不得启动生产App当夹具。真实UI用独立test-owned harness。

外部接口在归属WP开始前查官方版本证据，CLI/API变化不能靠回忆补全；所有集成fixture有资源ownership、有限时间/输出和清理证明。Web/Tauri未变更无需本轮运行pnpm/cargo测试；原生Swift测试不在pnpm test:all里。

## Coordination and finish

未来trellis-implement按有界作用域实施；trellis-check独立复核；main协调接口/工程共享owner、规格更新、提交和阶段收口。只有通过该阶段实际门禁并明确缺口才标已完成，不将本轮backlog创建视作功能验收。
