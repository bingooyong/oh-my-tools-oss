# DP-06 TCP 监听识别与安全终止

## 目标

可靠显示 TCP listener 与进程身份，并将信号限制在再次核验且已确认的目标。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-006, F-007。
- 前置依赖：已完成的DP-03；新增Ports的PORT-03扫描、PORT-04详情身份、PORT-05服务路由、PORT-08动作/日志策略。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-04, G-06, G-07。
- 既有核心用例：T-PORT-01, T-PORT-02, T-PORT-03, T-PORT-04。
- 本轮状态：in_progress。通用TERM、保护、审计与服务路由已经实现；最新Core全量393 tests / 38 suites通过，Ports当前必需门禁与本地交付已完成；原任务更广的G-04/G-06/G-07聚合仍待单独签署。

## 可观察验收标准

- [x] **Given** 同 PID 多端口、同端口多 IPv4/IPv6 listener；**When** 扫描与选中进程；**Then** 保留独立 listener 并汇总所有受影响端口，信号最多一次。
- [x] **Given** 确认后任一身份字段变化或无权限；**When** 发信号前再次查询；**Then** 失败封闭，signal sender 调用次数为零。
- [x] **Given** TERM 后仍监听或 PID 已重用；**When** 请求升级终止；**Then** 默认禁用KILL；只有受支持平台身份绑定能力已证明才可在新确认和新指纹复验后开放，能力不足即使开关=true也拒绝。重生明确标注。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。


## 2026-11-10 Ports计划对齐

本任务同时承接新Ports实施阶段PORT-06；父子关系仍属于原MacDevPilot任务，不复制第二个安全终止实现。新增来源及最终产品决策见 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md`，统一技术合同见其design.md，门禁见acceptance.md。

- [x] 操作锁按目标完整身份串行；UI传入DTO不能伪造授权，30秒单次proof覆盖全部监听端点、action、policy/config版本和service association。
- [x] 发送前复查真实/有效UID、精确sec/usec出生、路径、socket集合及保护/服务路由；新增端口或归属变化使旧确认失效。
- [x] currentUser不代表App所有权；dsh外部核验仍经既有DshLifecycleManaging，不直接TERM监听PID。容器/已知服务候选不明也不能回退通用信号。
- [x] 必需审计与信号同一操作：持久意图失败零信号，结果日志失败如实报告且不重发。
- [x] TERM后原身份退出与端点释放分别验证；相同端点重生新PID报告仍占用，partial复探报告不可确认。
- [x] 强制结束必须同时满足独立用户确认和已验证的平台身份绑定能力；当前未证明macOS14该能力，默认关闭且能力不足时不可用，不以POSIX kill的前置检查假称原子安全。

原F-006/F-007、G-04/G-06/G-07和T-PORT-01～04继续有效；新模块PORT-G03/G06～G10/G13～G15只增加对应证据，不补签其他DP任务。共享模型/完整scanner由PORT-02/03交付，本任务消费而不重复实现。

## 当前证据与未完成项

`SafeProcessTerminator`、`ProcessProtectionPolicy`、`PortServiceStopRouter`与`OperationJournal`已接线；实际用例覆盖见 `apps/mac-devpilot/docs/evidence/Ports/requirements-map.md`、`final-review.md`与`final-core-tests.json/.txt`。正常退出、忽略TERM及新PID替占三个owned集成均通过；fixture祖先根为明确合成，目标身份/监听/单TERM真实。

- [ ] 原G-04/G-06/G-07完整聚合与TRACEABILITY记录尚未签署，不以Ports子集替代。
- [x] Ports贡献完成：PORT-G08整链owned服务路由与G03/G04/G16a真实菜单/键盘/视觉已通过；G16b VoiceOver按用户2026-11-11明确决定DEFERRED-user，G09b N/A-unsupported且force禁用。Ports本地交付见delivery.json。原G-04/G-06/G-07完整范围未补签，本任务保持in_progress。
