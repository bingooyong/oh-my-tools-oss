# DevPilot 剪贴板 Core 回归对照

2026-12-03（Asia/Shanghai），macOS 27.3（26C5047e），Apple Silicon，Xcode 27.2（27B52），Swift 6.4.2，Swift Testing 2403，部署目标 macOS 14。用 `git archive` 从 `main` 的 `de83c35b3b252f92ad7c32acdf50e12d1963df52` 导出未改动的 Core。工作树中基线已有的 Core 源码、测试和 Package.swift 无变化，新增为三份 Clipboard Swift 文件和 `ClipboardHistoryTests.swift`。两份 Core 用独立构建目录，以 warnings-as-errors 编译。测试使用各自拥有的合成资源和临时服务实例。

| 验证 | 基线 | 剪贴板分支 | 结论 |
| --- | --- | --- | --- |
| 剪贴板定向测试 | — | 13 项通过，退出 0。以后同批加入其他回归执行时，该套用例也全部通过。 | Core 剪贴板逻辑有直接测试证据。 |
| dsh 与 Ports 较大筛选 | 第二次构建成功，53 项通过，退出 0。 | 第一轮在并行编译基线期间到达 160 秒外层限制。串行复跑在 110 秒外层限制前输出了 dsh 失败及剪贴板套件通过，未输出整组最终结果。 | 进一步缩小筛选后逐项对照。 |
| 7 个原失败相关用例，串行先基线后分支 | 退出 1。dsh 真实夹具的同名测试未通过兄弟窗口存续检查（181、182 行）。Ports 5,000 条筛选 p95 为 451.93 ms，超过 300 ms。 | 退出 1。dsh 真实夹具启动超时（148 行），部分合成 dsh 测试失败。Ports 同一断言失败，p95 为 561.23 ms。该批中两边均通过独立 Ports 停止夹具。 | 相同的 Ports 断言在基线复现。dsh 真实夹具两边不稳，失败观测出现在不同步骤。 |
| dsh 最终读数变化测试，交替单独执行两轮 | 退出码 0、1。第二轮 group 变体在 540 行失败。 | 退出码 1、1。第一轮 group 和 socket 变体在 540 行失败，第二轮仅 group 失败。 | group 变体的精确断言在两边复现。当前样本未在基线复现 socket 变体的失败。 |
| Dashboard 启动请求与菜单查询合并，隔离运行同一用例 | 145 秒到期，退出 124。 | 145 秒到期，退出 124。 | 精确选定的用例在两边均未正常退出。 |

纯 dsh 夹具给启动和停止设置 30 ms 与 15 ms 预算。控制器以真实 `ContinuousClock` 判断启动证明是否超期，注入的 `LifecycleClock` 提供另一条业务日期路径。短预算与同一二进制时过时败相符。单测内联期待表达式显示 `<not evaluated>`，现有日志没有给出该纯用例单次的底层错误。真实 dsh 夹具的对照日志记录启动结果为 `.failed(.timedOut)`。

Dashboard 两轮外层超时后，SwiftPM 自建进程组中的 `swiftpm-testing-helper` 曾成为孤儿。分别核对完整测试 bundle 路径、准确筛选、PID 和父进程后，结束这两个拥有的夹具进程。起始全量运行在同一 Dashboard 用例报告两个 60 秒内部超时，整套未正常返回。

## 复核命令

`CORE` 指当前树的 `apps/mac-devpilot/Packages/DevPilotCore` 或上述提交导出的同名目录。运行比较时使用 `--skip-build`，避免把编译计入测试限额。

```bash
gtimeout --kill-after=5s 240s swift build --build-tests -j 4 --package-path "$CORE" -Xswiftc -warnings-as-errors
gtimeout --kill-after=5s 90s swift test --skip-build --package-path "$CORE" -Xswiftc -warnings-as-errors --no-parallel --filter startReacquiresCompleteProofAfterFinalObservationChanges
gtimeout --kill-after=5s 145s swift test --skip-build --package-path "$CORE" -Xswiftc -warnings-as-errors --no-parallel --filter startupJoiningMenuOwnedQueriesStartsBothServicesOnce
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Clipboard
```

原始日志当时写入 `/private/tmp/devpilot-core-baseline.dtTymD/`，当前工作会话中该临时目录已不可用。源码锚点为 `DshLifecycleTests.swift:267,540`、`DshLifecycleController.swift:237–260`、`DshLifecycleIntegrationTests.swift:148,181`、`PortsFilteringTests.swift:133`、`ServiceDashboardModelTests.swift:539`。
