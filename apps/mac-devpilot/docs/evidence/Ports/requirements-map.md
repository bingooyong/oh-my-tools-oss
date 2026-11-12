# Ports 通用 TERM：需求、代码与测试映射

2026-11-11。本文只覆盖通用进程结束责任范围对 PORT-G03 / G06 / G07 / G09a / G10 / G13 / G14 的证据贡献。它不是这些完整门禁的 PASS 声明，也不替代 UI、服务路由、存储和原生集成验收。

实现文件根：`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`。
测试文件：`apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/SafeProcessTerminatorTests.swift`，含 `SafeProcessTerminatorTests` 与 `ProcessProtectionPolicyTests` 两个 suite，当前静态定义 26 项 `@Test`，部分包含参数组合和故障矩阵循环；实际发现数和结果以 root 串行执行记录为准。

## 映射

| 门禁 / 行为 | 实现位置 | 可执行回归 | 尚需结合的证据 |
| --- | --- | --- | --- |
| G03：只作用于确认的一个 PID；同 PID 全部监听端口纳入确认 | `SafeProcessTerminator.prepare` 在第一个 await 前预留 PID；`Evidence.sockets` 保存完整 process-scope socket 集合；`confirm` 比较整个 DTO 并只使用服务器持有的 proof；最后只调用一次正 PID `SIGTERM` | `confirmationIncludesEveryPortAndOnlyOnePositiveTERMFollowsIntent`；`alteredDTOConsumesProofWithoutUsingCallerFields` 的 PID/action/socket 等 8 种伪造；`prepareReservationPrecedesFirstSuspension`；`confirmKeepsLockThroughAuditAndAcceptsExplicitCancel`；`outcomeAuditKeepsReservationAndCannotResendSignal` | 同端口多 PID 的列表/选择/同面板确认属于模型和原生 UI 责任范围。此切片不单独签署完整 G03。 |
| G06：精确身份、政策、配置、端点或服务归属变化时零信号 | `Proof` 保存原始 sec/usec/realUID/effectiveUID/path、完整 socket 集合、完整 policy、配置值、association 与配置签名；`collect` 在昂贵读取前后重新读取配置/政策并使用 `freshSnapshot`；每个 await 后 `checkBoundary` 复查取消/到期/native stamp；发送前最后一次同步 stamp 与 expiry/cancel 检查 | `nativeChangeAtSuspensionRefuses` 覆盖 8 种 native 故障 × 5 种边界；`postIntentNativeChangeRefuses`；`lastNativeReadChangesBeforeSignal`；`finalNativeReadCannotOutliveConfirmationOrCancellation`；`changedSocketsAndClassificationRefuseBeforeAndAfterIntent` 的两轮 13 类故障；`pendingCancellationAndExpiryNeverSignalAndReleaseReservations`；`cancellationAndExpiryAtSuspensionRefuse` | 这些是确定性故障注入。POSIX native check 与 signal 并非原子，不能据此承诺消除内核进程复用窗口。 |
| G07：系统/控制进程、祖先、其他 UID、setuid 与未知身份受保护 | `ProcessProtectionPolicy.evaluate`；`SafeProcessTerminator.protectedAncestorPIDs` 双次读取每个祖先 metadata，任何不可见/循环/变化都 fail closed；服务归属只接受精确 snapshot 对应的 unassociated | `currentAppAncestorUnknownChainAndProtectedPortRefuse`；`protectedPathCannotBeAllowedByBenignName`；`namesNeverGrantOrRemoveNativeIdentityAuthority`；`foreignUIDAndSetUIDRefuse`；`specialIdentitiesAndUnknownMetadataRefuse`；服务候选变更由 `changedSocketsAndClassificationRefuseBeforeAndAfterIntent` 覆盖 | 主机测试进程祖先 `/usr/bin/login` 的 `proc_pidinfo` 返回 EPERM，生产代码正确拒绝。真实 TERM fixture 的控制平面祖先使用明确合成根，目标 native 身份、监听、正 PID 信号仍保持真实且专属；此点必须保留在集成证据中，不能将 fixture 当作生产祖先链成功验证。 |
| G09a：正常 TERM 宽限与不自动升级 | 公共初始化使用 5 秒 monotonic grace；每轮/每个 query 前检查 deadline，最多一个正在执行的 scanner timeout 延伸边界；没有 KILL sender/API、组信号或自动重发；proof 最多 16 个并回收过期项 | `gracePollsUntilBoundWithoutEscalation`；`postActionDistinguishesIdentityAndOriginalEndpointOccupation(.stillRunning)`；`confirmationIncludesEveryPortAndOnlyOnePositiveTERMFollowsIntent` 验证 force policy 即使设置 true 仍不允许；`expiredProofCapacityIsReclaimed`；`signalFailureIsAuditedWithoutRetry` | 真实 ignored-TERM 行为由 root 的 owned integration 记录；当前 fixture 显式使用 2 秒 grace，不能将它称为生产默认 5 秒的实测。G09b 不在本实现范围，force 必须保持不可用。 |
| G10：原进程退出、仍运行、监听释放及新 PID 替占分开报告 | `observeRound` 同时 fresh 查询原 PID 与所有原端口，检查地址/族/通配重叠，再比对 native 身份；权限/部分结果为 unverified；身份跨轮变化先重采样，不能当作 stillRunning 或 released | `postActionDistinguishesIdentityAndOriginalEndpointOccupation` 包含 exited/releasedAlive/stillRunning/new PID/wildcard/reused PID/不同地址/partial/unknown identity/扫描中退出；`identityTransitionIsRequeriedBeforeClaimingExit`；`cancellationAfterSignalReportsActionAlreadyHappened` | 新 PID 重绑原动态端点的真实集成由 root 单独执行。没有新进程的观察证据时不得将原 PID 消失等同端点释放。 |
| G13：结构化动作与输入边界 | `confirm` 不执行 shell，不接收用户命令文本；私有 proof 校验整个 DTO；policy 验证绝对本地路径、控制字符、原始出生字段和 socket 身份；动作仅固定 `SIGTERM` | `alteredDTOConsumesProofWithoutUsingCallerFields`；`specialIdentitiesAndUnknownMetadataRefuse`；`confirmationIncludesEveryPortAndOnlyOnePositiveTERMFollowsIntent` 的信号 number/PID 断言 | lsof 字段解析、未知参数与细节隐私边界属于其他 Core suites；此处不重复声称其结果。 |
| G14：意图必须先完整写入，失败零动作；结果失败如实报告且不重发 | `confirm`：consume→fresh collect→完整 intent append→再次 fresh collect→同步 native check→单 TERM；`finish` 用存储 proof 的 PID/ports/digest 写 typed outcome，持续持有锁；没有 raw argv/env/output 字段 | `auditIntentFailureZeroSignalAndResultFailureDoesNotRetry`；`confirmationIncludesEveryPortAndOnlyOnePositiveTERMFollowsIntent` 校验意图后的新扫描；`outcomeAuditKeepsReservationAndCannotResendSignal`；`signalFailureIsAuditedWithoutRetry`；`cancellationAfterSignalReportsActionAlreadyHappened` | OperationJournal 的权限、部分写入、保留策略、脱敏等由 PortAudit/Redaction suites 验证；完整 write 返回不等于 fsync/断电持久性。 |

## 验证命令与状态

推荐的针对性命令，由 root 串行执行：

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore \
  -Xswiftc -warnings-as-errors --no-parallel \
  --filter 'SafeProcessTerminator|ProcessProtectionPolicy'
```

本责任人仅执行严格 `xcrun swift-format lint --strict` 与 `git diff --check`，两者已通过。编译和测试交给 root 统一执行；最后同步 expiry/cancel 两分支回归尚待新的 root 结果，不能沿用更早的成功计数。联合证据预期位于同目录 `safety-runtime-tests.json` / `.txt`，应核对实际时间、源码及 exit code。

## 明确限制

- 所有扫描只证明当前权限可见范围；无法据此承诺 root 隐藏进程不存在。
- POSIX 信号前的精确 native 核验与 signal 不是同一个原子内核操作。配置和政策来源也跨 actor，读取前后严格比较仍不能排除最后一次读取之后的并发外部修改。
- 五秒是正常结束宽限；扫描器有独立超时。宽限到期后不再开始新 query，一个已经运行的 query 仍可能按自己的超时结束；不完整轮次报告 unverified。
- proof 最多 16 个，单目标最多 512 个 socket / 32 个端口。超限请求拒绝，不截断影响范围后授权。
- 原生 TERM 集成的 signal capability 另行限制为测试自己创建、即时 native 身份匹配的有限寿命 helper；业务服务、默认 tmux socket、真实 3080、用户 App 都不是测试对象。
