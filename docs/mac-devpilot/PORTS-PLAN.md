# DevPilot Ports 模块规划

2026-11-10。用户已批准创建任务并规划，且选择普通进程默认只读。规划完成并通过独立复核后，用户以目标“完成 docs/mac-devpilot/PORTS-PLAN.md”授权实施。**已完成实现、验收、打包与本地安装，分支feat/devpilot-ports；393 tests / 38 suites及四组合构建通过。新版运行于`/Applications/MacDevPilot.app`，菜单栏保持纯图标；VoiceOver实际播报按用户指示延后。**

目标是在现有菜单栏加入“服务 / 端口”两页，查看本机当前权限可见的TCP监听、搜索/详情/收藏，复用dsh停止和冲突检查。普通进程结束先在设置开启，再逐次确认；系统/他人/身份不明对象始终受保护。

## 审阅入口

| 文档 | 内容 |
| --- | --- |
| [PRD](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md) | 12项用户需求、范围和确认后的默认策略 |
| [冻结合同](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/contracts.md) | DTO兼容、偏好/备份、审计与动作提交点 |
| [技术设计](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/design.md) | 共享监听状态、身份/服务路由、终止、隐私、存储 |
| [实施计划](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/implement.md) | 顺序、文件责任、验证与回退 |
| [原生视觉](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/ui-design.md) | 400pt端口页、详情/确认、浅深/错误态和可访问性 |
| [验收矩阵](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/acceptance.md) | PORT-G01～G16与性能/审计附加条件 |
| [ADR-008](planning/ADR/008-ports-inventory-and-termination.md) | 与来源草案不同之处及依据 |
| [本地审计](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/repository-audit.md) | 实际接口、源码位置和可复用范围 |
| [平台研究](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/macos-listener-identity.md) | 官方lsof/macOS身份与信号合同及限制 |

规划结构校验：10个任务上下文、11阶段无环DAG、12项来源需求、16项验收门禁均已核对。见[独立复核](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/plan-review.md)和[结构证据](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/plan-validation.json)。这些不是产品测试结果。

## 交付顺序

1. PORT-02/03：模型、解析、扫描、共享快照和刷新。
2. PORT-04/05/08：按需详情、dsh归属/冲突、端口偏好与收藏。
3. PORT-06：复用既有DP-06，单次身份绑定确认、正常结束和审计。
4. PORT-07：原生页面接线、同面板确认与设置。
5. PORT-09/10：隔离测试、16项门禁、性能/无障碍、通用包与本地交付。

PORT-00审计及PORT-01规划由父任务承载，原8个子任务加既有DP-06下审计/服务停止切片；仍只有一个通用安全终止器。完整机器依赖见 [dag.json](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/dag.json)。

## 当前进展（2026-11-11）

- PORT-02/03/04/05/08及审计存储切片：Core实现和联合回归完成。共享scanner/inventory、按需详情、dsh外部关联、偏好/收藏、live超时与审计保留已接线。
- PORT-06：单次正常TERM、完整影响端口、审计后fresh复核与真实owned退出/忽略TERM/新PID替占验证通过；服务router使用共享lane、提交前完整端口复核和wall/monotonic双截止。G08真实router→Dashboard→controller→私有tmux整链PASS：普通终止关闭时仍可停止服务，意图审计先于单次精确pane C-c，重复请求零新命令且旁路会话身份不变。服务停止与通用TERM的Ports贡献已完成；原DP-06更广的产品聚合仍单独保留in_progress。
- PORT-07：原生列表/详情/同面板确认和设置已实现，9组模型行为及9张预览有证据；实际菜单、键盘、搜索/详情/收藏已验收；VoiceOver按用户指示延后，保留未验证。
- PORT-09：completed。最新Core记录393 tests / 38 suites、Swift6 warnings-as-errors；四组合和格式/脚本检查已通过，主会话汇总最终hash记录。G03同端口选择、G04冲突导航、G08私有tmux整链和G16a菜单/键盘/视觉PASS；G16b VoiceOver由用户2026-11-11明确延后，详见验收矩阵与native-interaction.md。
- PORT-10：已完成Release universal包与本地安装，App/Runner双架构、签名、许可、ZIP与安装哈希通过，PID20050运行在稳定路径且为accessory模式。旧App/设置私有备份保留；安装前后偏好完全一致，未开启服务自启或登录注册。全部当前必需门禁PASS，G09b为N/A-unsupported、G16b为DEFERRED-user。

代码/具名测试/证据映射在[当前验收矩阵](../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/acceptance.md)。实际记录：[Core全量](../../apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json)、[安全接线复核](../../apps/mac-devpilot/docs/evidence/Ports/final-review.md)、[合成原生检查](../../apps/mac-devpilot/docs/evidence/Ports/native-ui.json)、[G08私有tmux整链](../../apps/mac-devpilot/docs/evidence/Ports/service-stop-integration.json)。历史196/338tests不代替本次证据，截图不代替G16。

## 主要边界

- dsh标“外部核验”，经原controller停止；端口号、tmux名字或HTTP401都不是托管证明。
- 默认只读针对普通进程结束；现有服务卡片启停保持原行为。
- 强制结束默认禁用，macOS14尚无本轮证明可用的原子身份绑定能力；未验证时不可用，不简单追加kill -9。
- 基础审计必须先于信号并在写入后再次核验目标；不记录原始argv/env/token，部分扫描不显示成无端口。
- 图标菜单栏不展示名字，保留当前同面板确认修复；原生交互验收用独立fake App；VoiceOver实际播报本轮延后。
- 产品已本地交付；旧通用Runner/YAML/容器控制与远端发布不在本模块范围，相关原任务保持独立未完状态。Intel/macOS14实机运行及实际登录注册未验证。

## 2026-11-11 用户验收范围更新

用户回答“什么场景需要旁白播报？暂时不需要”。本轮仅将VoiceOver实际播报作为G16b延后；菜单、键盘、背景无障碍隔离和视觉检查仍属必需G16a并已完成。无障碍实现保留，未验证项不记PASS。此明确指示取代本计划先前要求本轮必须完成旁白播报的交付前置。

## 交付结果（2026-11-11）

- 已安装并启动：`/Applications/MacDevPilot.app`，版本0.1.0/build1，PID20050。
- 通用包：[MacDevPilot-0.1.0-macos-universal.zip](../../apps/mac-devpilot/build/Ports-20261111T020619Z/MacDevPilot-0.1.0-macos-universal.zip)。SHA256：`e9a10d512c0c6898d48924763065ee9079d1994ed396dbdb996125563830aa47`。本地ad-hoc签名，未公证或发布。
- 回退：`apps/mac-devpilot/build/Ports-20261111T020619Z/rollback/`内保存旧App与0600权限的设置备份，目录0700。
- [交付证据](../../apps/mac-devpilot/docs/evidence/Ports/delivery.json)、[完整验收聚合](../../apps/mac-devpilot/docs/evidence/Ports/verification.json)、[版本说明](../../apps/mac-devpilot/docs/RELEASE-NOTES-PORTS.md)。

端口页支持搜索、筛选、详情、收藏与冲突定位。普通进程默认只读，在设置开启后仍需逐次确认；已核验dsh使用服务停止流程。强制结束不可用。

本模块11份Trellis任务记录已归档至`.trellis/tasks/archive/2026-11/`，包含父任务、8个原子阶段及审计/服务停止切片。未提交或推送Git；原产品任务继续独立保留。
