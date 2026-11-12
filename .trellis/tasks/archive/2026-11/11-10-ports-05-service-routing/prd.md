# PORT-05 服务关联与端口冲突

## 目标

以实时证据关联dsh并路由既有Stop，提升冲突信息而不冒认所有权。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-03；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] 同端口/名称/HTTP401从不证明归属；dsh外部核验与managed分别表达。
- [x] 后台归属查询不调用prepareStop、不替换/消耗已有pending proof；真Stop复用同controller与单飞状态。
- [x] 外部占3080显示冲突与详情入口；fresh preflight保留；核验不明的服务/容器候选不可绕过通用结束。

对应门禁：PORT-G04, PORT-G08, PORT-G10, PORT-G11。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务已实施并完成限定Core验收；完整模块及原生交互门禁仍由PORT-09汇总。

## 实施状态（2026-11-11）

状态：completed，仅表示本阶段实现及所列Core证据通过，不签署完整Ports交付门禁。

实现：`KnownServiceResolver / DshLifecycleController.verifyAssociation / shared inventory / ServiceMenuView conflict entry`。

实际回归：KnownServiceResolverTests.samePortAndNameDoNotProveAssociation、foregroundSiblingOnAnotherPortCannotFallThroughToGenericTermination、unverifiedKnownCandidateNeverFallsBackToGenericTermination；DshLifecycleTests归属/预检查回归；PortServiceStopRouterTests共享锁回归。

证据位于 `apps/mac-devpilot/docs/evidence/Ports/`：04-05-audit-tests.json、final-core-tests.json。最新全量Core记录为392 tests / 37 suites、Swift6 warnings-as-errors、exit0；各门禁的完整/待验部分见父acceptance.md。
