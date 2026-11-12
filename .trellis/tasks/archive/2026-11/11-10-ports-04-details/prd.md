# PORT-04 按需进程详情与隐私

## 目标

按需提供可信身份及独立可用的详情，防止PID复用或命令行秘密进入界面。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-03；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] 完整身份保持精确birth、真实/有效UID、路径；cwd/argv不可见不伪造值。
- [x] 详情仅用户选择/展开触发，前后identity一致；旧PID响应不会覆盖新进程，缓存有界且按身份失效。
- [x] 未允许的参数值默认隐藏，合成秘密在UI/日志cache均不出现；目录/Web打开只有已验证安全目标。

对应门禁：PORT-G06, PORT-G07, PORT-G13, PORT-G14。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务已实施并完成限定Core验收；完整模块及原生交互门禁仍由PORT-09汇总。

## 实施状态（2026-11-11）

状态：completed，仅表示本阶段实现及所列Core证据通过，不签署完整Ports交付门禁。

实现：`NativeProcessReader / ProcessDetailsProvider / ProcessArgumentRedactor`。

实际回归：ProcessDetailsTests.identityChangeDuringMetadataOrArgumentsDropsEntireResponse、directoryOpenRechecksIdentityAndRequiresExistingLocalDirectory、webDestinationRequiresExplicitFreshSuccessfulLoopbackEvidence；ProcessArgumentPrivacyTests.environmentBytesAreNotParsedOrPublished、emptyArgvZeroNeverShiftsParsingIntoSyntheticEnvironment。

证据位于 `apps/mac-devpilot/docs/evidence/Ports/`：04-05-audit-tests.json、final-core-tests.json、native-ui.json。最新全量Core记录为392 tests / 37 suites、Swift6 warnings-as-errors、exit0；各门禁的完整/待验部分见父acceptance.md。
