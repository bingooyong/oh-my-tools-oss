# Ports 原生交互验收记录

2026-11-11（Asia/Shanghai）。**G03/G04和G16a（原生菜单、键盘、视觉）通过。G16b（VoiceOver实际播报）由用户明确延后，不记PASS，不再作为本轮本地交付前置。**

## 本轮范围裁决

用户在旁白验收问题中回答：“什么场景需要旁白播报？暂时不需要”。已向用户解释旁白是macOS屏幕阅读辅助功能，随后按该指示延后实际播报验收。保留无障碍标签、背景AX隔离和既有产品行为；没有删除无障碍功能，也没有把未运行的VoiceOver验收伪报成功。来源草案及历史评审仍保留原要求。

## 隔离与源码

测试使用独立UUID的NativePortsHarness，加载产品ServiceMenuView、PortsView和SettingsWindowController，所有服务、进程、动作、扫描、登录项和审计provider均为合成实现，偏好为隔离suite。未使用用户App或真实服务作为fixture。

- `native-interactive-single-owner/harness-run.json`：实际G03/G04、确认键盘与鼠标操作；UUID294a4cfe2d664b9b821893ad2b48dfce。
- `native-interactive-panel-only/harness-run.json`：后续搜索、空态、详情、收藏与控制窗返回；UUID73c8939834c64e0c8fc629f8c6086287。
- 两实例与最终`native/harness-run.json`的三个产品Swift文件hash相同；两次后续修改仅调整测试控制窗。独立复核见`harness-review.md`。
- 启动自检产生1次模拟确认和1次取消。交互观察单独记录baseline和interactive增量；不能把启动计数当成真实菜单动作。

## 实际CUA观察

以下由主会话通过CUA实际鼠标/键盘操作观察，文字记录对应会话工具轨迹；不是自动断言或离屏预览的替代描述。关键状态另有夹具JSON佐证。

| 检查 | 实际结果与证据 |
| --- | --- |
| 同端口多PID | 43000分别显示PID42000和42001；PID42000另有IPv6 FD及43001。选中42001，确认文案只指向该PID；Tab到结束按钮后Space提交。`02-keyboard-and-exact-target.json`记录interactiveConfirmed=1、累计confirmedPIDs=[42000,42001]，第一个PID属于启动自检。 |
| 完整影响端点 | PID42000的确认列出43000/43001以及FD7/8/9的IPv4/IPv6端点，未只展示被点中的行。 |
| 默认取消/Return | 面板出现时Cancel为焦点。Return在Cancel及结束按钮聚焦时均不提交，面板保留。 |
| 键盘导航 | macOS键盘导航原始关闭；临时开启后Tab从Cancel到结束，Shift-Tab返回；Escape取消。设置随后恢复关闭。默认关闭时Tab仍可进入搜索框。 |
| 取消与背景隔离 | 两次Escape和一次鼠标Cancel合计interactiveCancelled=3，无额外确认；点击背景齿轮时确认面板保持，AX树仅包含确认内容和两个按钮。 |
| 冲突导航 | synthetic3080监听、session absent、HTTP401显示外部证据，启动入口不可用；点击“查看端口3080占用”进入PID42000详情。`03-conflict-navigation.json`记录canStartDsh=false、selectedPID=42000及start/prepareStop/stop均0。默认场景canStartDsh=true，故零启动并非缺少控制器。 |
| 搜索/空态 | 默认菜单Tab聚焦搜索，键盘输入43001只剩PID42001行；输入no-such-synthetic-process显示0项及“没有匹配的监听端口”。 |
| 详情/返回/隐私 | 打开43001详情，确认PID42001、端点及合成路径；显式展开只显示“2个参数；全部值已隐藏”与隐藏标记。点击返回保留43001搜索和单行结果。Escape未定义为详情返回快捷键，不宣称它执行了返回。 |
| 收藏 | 点43001星标后切到收藏，仍显示该匹配行和实心星标。 |
| 窗口与快捷键 | 实际菜单服务/端口切换、隐藏/重开可用；设置齿轮、保存和Command-comma重新打开已在先前实际CUA观察中核对。最终夹具的Command-Option-0可恢复隐藏控制窗，随后正常退出。 |

2026-11-11T00:49:35Z与00:52:40Z的两份关键JSON均处于isScenarioUpdating=false、isPreparing=false、isActing=false。它们记录调用结果，实际按键步骤由上表及CUA会话记录证明，不能仅凭计数反推输入行为。

## 视觉与自动检查

最新`native-ui.json/.txt`、`native/ports-native-result.json`：Swift6 warnings-as-errors编译/运行通过，9项模型检查、原生按钮hit-test/Cancel焦点/程序化确认取消、9张浅深色/空态/partial/详情/长列表/长名字/设置预览通过。真实菜单截图另在CUA会话中观察。自动报告继续保留menuHitTest=false、keyboardVerified=false、voiceOverVerified=false，因为它本身没有执行这些输入；实际菜单/键盘结果由本记录独立补充。

## VoiceOver尝试与设置恢复

本机NSWorkspace报告旁白初始关闭，字幕面板原本开启，欢迎教程原本开启。快捷键及系统设置入口均尝试；系统开关短暂变为on后又回到off，VoiceOver进程退出。临时关闭欢迎教程后仍未得到持续运行的旁白，因此恢复教程开启。没有拿AX树代替实际播报，没有修改TCC/安全权限，没有启用AppleScript控制旁白。

最终系统键盘导航与VoiceOver均恢复关闭，字幕面板和欢迎教程保持原值；旁白实用工具已退出，系统设置回到原来的网络页。用户随后明确延后旁白，故本轮不再排查或开启它。未证实启动退出的根因。

## 夹具修复与清理

旧控制窗口与真实MenuBarExtra曾分别渲染共享model，可能竞争visibility并取消确认。已移除重复产品视图，确保实际菜单唯一负责可见性。后续“打开菜单”会先隐藏控制窗口，Command-Option-0可返回，减少测试窗口干扰；不宣称它证明了CUA失焦的唯一根因。所有当前交互实例均经自己的退出按钮正常退出，无清理信号或强制结束。

历史锁屏及最初不完整观察保留在`native-screen-state.json/.txt`、`native-interactive/`和`native-interactive-final/`；它们不是本轮剩余阻塞，也不替代本轮证据。
