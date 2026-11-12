# Ports service Stop 边界独立复核

2026-11-11。最终结论：先前两项 P1 和一项 P2 均已解决，本次复核范围内没有剩余阻塞发现。范围为 `PortServiceStopRouter` 的提交前监听集合、确认期限，以及服务提交结果文案；不代表全部 Ports 门禁或交付验收完成。

本轮只读源码、测试及主会话生成的证据，仅更新本审查记录，没有修改产品或测试、重新编译、运行 App 或提交服务动作。源码路径以 `apps/mac-devpilot/Packages/DevPilotCore/` 为根；行号对应本次修复后快照，也提供函数名便于定位。

## P1-01：内层 controller await 后监听集合未复查 — 已解决

原问题：外层 intent 后的完整 footprint 核验先于 controller 的异步 `verifiedSnapshot`；当时提交 guard 只查配置、政策和 native stamp，内层等待期间新增或移除的次要端口不会被发现。

修复位于 `Sources/DevPilotCore/PortServiceStopRouter.swift:214` 的 `validateSubmission`。guard 在内层 controller 核验之后执行一次 `freshSnapshot(.allVisible)`，拒绝错误 scope、非 ready 或 stale 结果，比较全部已绑定 affected PIDs 的完整 socket 集合，再检查配置、政策和所有 native stamps。没有重新调用 resolver 或 controller，因此没有新增递归验证环。

`changedEvidenceDuringInnerControllerAwaitPreventsSubmission` 现有七个分支：policy、configuration、protectedPort、identity、socket、partial、wrongScope。测试在 inner-stop gate 暂停期间改变证据，恢复后断言拒绝、`didAct=false`、零 `stopCalls`、拒绝审计以及 lane 释放。最终测试日志确认七个分支均通过。

controller 在 guard 的异步调用返回后，仍同步复查完整进程 records、server、foreground group、外部 pnpm proof、期限和取消，再提交 C-c。`portsGuardSuspensionIsFollowedByFinalNativeChecks` 的 identity / group / expiry 三个分支也通过。

## P1-02：Date 回拨可延长已消费确认 — 已解决

原问题：confirm 消费 pending 时会取消回收任务；active proof 随后仅比较 Date，系统时间回拨可能延长实际有效期。

修复位于 `PortServiceStopRouter.Pending.monotonicDeadline`、`prepare`、`check` 和 `scheduleExpiry`（分别约为第 17、112、332、342 行）。私有 proof 绑定 `ContinuousClock.Instant` 期限，长度不超过 30 秒，也不超过准备时 inner confirmation 的剩余寿命。`check` 同时验证 wall clock 和 monotonic deadline；pending 清理及回收计时也包含 monotonic 期限。生产时钟默认为 `.now`，测试可注入；公开 confirmation DTO 无需扩展。

`wallClockRollbackCannotExtendConsumedServiceProof` 在 inner-stop await 中将 monotonic 时间推进 31 秒，并将 wall clock 回拨 300 秒，确认显示日期仍未到期时仍返回 expired、零 `stopCalls`、释放 lane。`monotonicExpiryReclaimsPendingLaneAfterWallClockRollback` 验证相同回拨下 pending lane 可回收，旧 token 失效。两项最终回归均通过。

## P2：submitted 与 executed 文案混用 — 已解决

原问题：`DshStopSubmissionResult.didSubmit` 表示请求已交给 executor，不能保证 tmux 实际送达 C-c；结果审计失败时的“动作已执行”文案超出了证据。

`Sources/DevPilotCore/PortActionModels.swift:52` 现为“请求已提交，但结果审计写入失败；请刷新状态。”，符合保守提交语义。controller 预提交拒绝仍返回 `didSubmit=false`；提交后失败保留 `true`，不自动重发。`auditIntentFailureZeroSignalAndResultFailureDoesNotRetry` 已同步断言并在最终测试中通过；先前因旧文案断言产生的失败已经被此次成功重跑替代。

## 验证证据及限制

原独立复核采用392/37记录；下列链接已被主会话更新为最新393/38记录，因此同步时间、计数与hash。此元数据更新不扩大原复核范围，也不代表审查者新增复核了服务整链fixture或原生交互。

- [final-core-tests.json](final-core-tests.json)：当前证据由主会话刷新，`2026-11-10T19:10:38.488313+00:00` 启动，macOS 26.6.2 / arm64，`swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`，exit 0，393 tests / 38 suites PASS。
- [final-core-tests.txt](final-core-tests.txt)：上述新增监听集合回归、两项回拨回归、controller native 复查和文案审计回归均有明确 PASS。日志 SHA-256：`a86376384b64ace48d34776d3b08d5555cfa4a13e4ac960ba5c0abbdca773c3a`。
- 最后 native/group 检查、actor 交接和 executor/tmux 提交仍非原子；本复核没有把这些已声明时间窗口当成平台身份绑定能力。
- 既有服务卡片的普通 `stop` API 保持独立。这里的 monotonic 修复绑定 Ports 外层 proof，不宣称替换旧卡片的所有期限语义。
- 本记录不覆盖真实用户服务动作、UI/VoiceOver、安装或完整 Ports 验收；这些证据由主会话单独管理。
