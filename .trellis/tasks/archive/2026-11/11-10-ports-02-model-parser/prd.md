# PORT-02 监听模型与字段解析

## 目标

建立保留FD/地址族/覆盖状态的兼容监听合同，并解析lsof字段流。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-01；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] 旧ProcessIdentity必填身份不被弱化，旧PortInspecting消费者可适配；所有调用处严格编译。
- [x] NUL字段/LF集合层级、PID/UID/FD/族/TCP LISTEN和IPv6按fixture解析；不同PID不合并。
- [x] 缺字段、溢出、输出截断、非监听、重复冲突明确partial/failed，不能静默变成零条ready。

对应门禁：PORT-G01, PORT-G02, PORT-G03, PORT-G05, PORT-G13。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务已实施并完成限定Core验收；完整模块及原生交互门禁仍由PORT-09汇总。

## 实施状态（2026-11-11）

状态：completed，仅表示本阶段实现及所列Core证据通过，不签署完整Ports交付门禁。

实现：`PortInventoryModels / LsofListenerParser / LegacyPortInspector`。

实际回归：PortInventoryModelsTests.oldCodableFixturePreservesExactShapeAndRequiredIdentity、rowGroupingPreservesFDsAndSeparatesPIDsAndPorts；LsofListenerParserTests.realMacFieldShapePreservesRepeatedTCPInformationAndBothFamilies、nonListenersAndOtherProtocolsAreExplicitlyRejected。

证据位于 `apps/mac-devpilot/docs/evidence/Ports/`：02-tests.json、lsof/result.json、final-core-tests.json。最新全量Core记录为392 tests / 37 suites、Swift6 warnings-as-errors、exit0；各门禁的完整/待验部分见父acceptance.md。
