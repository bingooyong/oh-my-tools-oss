# Ports 原生测试夹具独立复核

2026-11-11（Asia/Shanghai）。复核范围：`Tests/NativePortsHarness/NativePortsHarness.swift` 的单一菜单展示、控制窗口收起/恢复、模拟能力和交互计数。**未发现本次夹具修改中的阻塞问题；本记录不签署 G16 或模块交付。**

## 范围与独立性

本复核由未编写上述夹具修复的 `ports_harness_review` 检查代理执行。只读源码、任务合同及主会话生成的证据，运行格式/差异检查，并写入本记录；没有修改产品或夹具源码、构建、启动 App、操作 VoiceOver 或更改用户设置。主会话独占串行编译和 CUA 验收。

复核源码 SHA-256：

```text
NativePortsHarness.swift
fedea3916d1ccaf26a580cbe259a8a3201e86ec3e65f65afbb9bba4042133918
```

该 hash 同时匹配当前源码、`native/harness-run.json` 的自动检查实例，以及 `native-interactive-panel-only/harness-run.json` 的交互实例。后者 UUID 为 `73c8939834c64e0c8fc629f8c6086287`。

## 核对结果

1. **只有一个交互页面负责可见性。** 控制窗口仅包含说明、场景、设置、打开菜单和退出按钮；唯一的 `ServiceMenuView` 位于真实 `MenuBarExtra(.window)`。控制窗口不再渲染共享 `PortsViewModel` 的第二份产品页面。启动时的程序化检查/预览仍单独运行，结束时将模型置为不可见。
2. **收起和返回不绕过产品状态。** `openOwnStatusItem()` 仅遍历 `NSApplication.shared.windows`，找到本 App 的 `NSStatusBarButton` 后，先 `control?.orderOut(nil)`，再点击该状态按钮。没有直接构造确认窗口、写入选择或修改产品 `setVisible`。`⌘⌥0` 只调用 `reopenControlWindow()`，将已保留的控制窗口置前并激活本测试 App；它不提交动作，也不替换产品键盘处理。没有找到状态按钮时不会先隐藏控制窗口。
3. **能力图仍完全模拟。** scanner 只过滤内存中的合成端点；details 返回合成身份/隐藏参数，打开目录拒绝；普通结束只消费内存 proof 并累计计数；audit 为模拟接收器。Colima、dsh 与登录项均为本文件中的 fake，没有生产 runtime、原生进程读取、系统信号、命令执行或真实登录注册。
4. **冲突的零启动证据有实际对照。** Dashboard 注入了 fake `dshLifecycle`，默认会话/端口缺失时允许 Start；冲突场景返回端口存在和合成 PID42000，使产品 `canStartDsh` 为 false。fake 的 start/prepareStop/stop 分别计数并返回失败，不操作 tmux、网络或系统进程。
5. **场景和动作计数有清楚边界。** `setScenario` 防止并行场景切换，取消未确认操作、清理占用导航，再更新合成扫描/状态并显式刷新，不再写入可见性。启动自动检查的一次确认/取消被保存为基线；交互增量为累计数减基线，`confirmedPIDs` 保留完整累计序列。观察记录跨 actor 读取而非原子快照，验收应使用 `isScenarioUpdating=false`、`isPreparing=false`、`isActing=false` 的稳定记录并结合实际操作轨迹。

这些变动只改善测试控制界面，不放宽产品确认、保护策略或动作许可。无需为控制窗口布局另外增加镜像测试；现有模型和原生自动检查应继续通过，实际菜单/键盘/VoiceOver 单独验收。

## 已核对的证据及限制

- **格式：PASS。** 本代理执行 `xcrun swift-format lint --strict apps/mac-devpilot/Tests/NativePortsHarness/NativePortsHarness.swift` 与对应 `git diff --check`，均 exit0。
- **编译及自动检查：PASS，采用主会话新记录。** `native-ui.json` 记录 `2026-11-11T01:14:23.432758+00:00` 启动、macOS26.6.2 arm64、14.887秒、exit0。验证脚本以 Swift6 和 warnings-as-errors 编译夹具后运行。`native/ports-native-result.json` 明确为9项模型检查、原生按钮/焦点/程序化确认取消和9张预览通过。已实际核对日志 SHA-256：`a8cc0028ff5e6cc0a49273883d15eb97ff637a6aebd78988ad3427030cc9b2be`。
- **G03/G04 部分实录可保留。** `native-interactive-single-owner/02-keyboard-and-exact-target.json` 是稳定状态，基线1次确认后交互仅增加1次，累计 PID序列为 `[42000,42001]`；`03-conflict-navigation.json` 为 conflict、选中 PID42000、`canStartDsh=false`，三个 dsh 动作计数仍为0。这些 JSON 证明相应模型/调用状态；实际按键和菜单步骤由主会话 CUA 记录补充，不能从计数反推出全部交互。
- 两个交互实例和最新自动实例的 `ServiceMenuView.swift`、`PortsView.swift`、`SettingsWindowController.swift` 及 `PortsViewModelChecks.swift` hash 一致。控制窗收起/返回没有改变这些产品代码或已有 G03/G04 行为，但不能把先前未执行的操作补记为通过。
- 主会话报告在最终实例实际完成了搜索43001/空结果、PID42001详情、显式隐藏参数、返回保留搜索以及收藏筛选；本代理未亲自驱动这些操作，具体原生轨迹仍由主会话归档。
- **G16 VoiceOver 仍未验证。** 自动报告保留 `voiceOverVerified=false`。主会话观察到系统 VoiceOver 启动后退出，未获得完整导航/播报证据；本复核没有将 AX 树、普通键盘或截图替代 VoiceOver。原因诊断、用户设置恢复及最终门禁状态由主会话负责。

无待修复的夹具源码发现；未打包、安装或归档。
