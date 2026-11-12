# Ports 验收矩阵

状态：PORT-09当前范围验收通过（2026-11-11），PORT-10本地打包/安装已完成。G03/G04实际菜单证据已完成；G16a菜单/键盘/视觉PASS。用户回答“什么场景需要旁白播报？暂时不需要”，因此本轮G16b VoiceOver为DEFERRED-user，保持未验证且不作为本地交付前置。来源草案保留原G01–G16编号。

证据E1：`apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json/.txt`，2026-11-10T19:10:38.488313+00:00开始，macOS26.6.2 arm64，`swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`，393 tests / 38 suites，exit0。E2：同目录`lsof/result.json`，受控lsof4.91双栈/ESTABLISHED排除/clean exit1实录。E3：`native-ui.json`、`native/ports-native-result.json`，9组模型行为、AppKit按钮/焦点、9预览；不等于真实菜单/键盘/VoiceOver。E4：同目录`service-stop-integration.json/.txt`，2026-11-10T19:09:50.031294Z，实际`PortsServiceStopIntegrationTests.readonlyPortsRoutesThroughRealControllerAndPrivateTmuxOnce`，1 test/1 suite、2.382秒、Swift6 warnings-as-errors、exit0；真实router→Dashboard→controller→私有tmux整链。统一源码hash与构建元数据见同目录verification.json；实际交互与用户范围裁决见native-interaction.md/.json；历史锁屏已解除。E5：native-interactive-single-owner/02-keyboard-and-exact-target.json与03-conflict-navigation.json，配合主会话实际CUA轨迹及harness-review.md；E6：native-interactive-panel-only/harness-run.json对应实际搜索/空态/详情/收藏验证。

| 门禁 | 行为 | 责任阶段 | 输入/故障 | 可观察结果 | 当前状态 | 代码 → 实际用例 → 证据/缺项 |
| --- | --- | --- | --- | --- | --- | --- |
| PORT-G01 | TCP LISTEN筛选 | PORT-02/03 | IPv4/IPv6合成记录混入ESTABLISHED；隔离lsof实录 | 只接受LISTEN，查询过滤和解析双重检查；非监听记录无动作资格 | PASS | `LsofListenerScanner`/`LsofListenerParser` → `realMacFieldShapePreservesRepeatedTCPInformationAndBothFamilies`、`nonListenersAndOtherProtocolsAreExplicitlyRejected`；E1+E2真实双栈与ESTABLISHED排除。 |
| PORT-G02 | 双栈/同PID多FD | PORT-02 | 同实例同port、IPv4/IPv6、重复FD/新增FD、旧PID重用 | 行汇总正确；保留socket细节，identity换代不继承选择 | PASS | `PortInventoryModels` → `rowGroupingPreservesFDsAndSeparatesPIDsAndPorts`、`unknownBirthNeverKeepsSelectionAcrossSnapshots`、`contradictoryKnownBirthsNeverMergeUnderAnObservedPIDKey`；parser重复FD回归；E1+E2。 |
| PORT-G03 | 同端口多PID | PORT-02/06/07 | 多个合成PID共享端口；选定一个目标 | 独立行/确认，仅一个精确目标发送一次信号 | PASS | E1模型与安全终止具名回归；E5实际菜单选PID42001，Tab/Space确认仅增加一次调用，累计[42000,42001]首项为启动自检。PID42000确认另显示全部43000/43001及双栈FD。真实信号边界由隔离Core集成证明。 |
| PORT-G04 | 外部占3080 | PORT-05 | fake3080、session absent、HTTP401 | 不误标管理；Start零调用；导航占用详情 | PASS | E1关联/冲突回归；E5实际菜单从查看3080占用进入PID42000详情，canStartDsh=false、dshStart/prepareStop/stopCalls均0；默认场景具备启动能力作为对照。 |
| PORT-G05 | 权限/超时/坏输出 | PORT-02/03 | stderr、exit1各形状、截断、超限、管道不完整、部分记录 | partial/failed与可见范围空态不同；保留带时间的旧快照，不作全局空闲结论 | PASS | scanner typed transport失败矩阵、parser半记录/缺字段、`PortInventoryServiceTests.freshFailureNeverReturnsGoodCachedRowsAsActionEvidence`均过E1；E2仅验证特定干净exit1可表无可见监听。 |
| PORT-G06 | PID复用/exec/身份变化 | PORT-04/06 | 在每个await/确认/发送前更换birth/UID/path/listener/association | 拒绝、消费或失效旧proof，signal调用为零；精确原始出生字段比较 | PASS | `SafeProcessTerminatorTests.nativeChangeAtSuspensionRefuses`、`postIntentNativeChangeRefuses`、`lastNativeReadChangesBeforeSignal`、`finalNativeReadCannotOutliveConfirmationOrCancellation`；router inner-await mutation及双时钟回拨矩阵；E1。明确保留POSIX/命令提交非原子竞态。 |
| PORT-G07 | 保护策略 | PORT-04/06 | PID1、App、自身祖先、system路径、他人UID、setuid、unknown/container候选 | 拒绝且零信号，无sudo/权限提升入口 | PASS | `ProcessProtectionPolicyTests`路径/UID/setuid/特殊身份矩阵、`currentAppAncestorUnknownChainAndProtectedPortRefuse`及resolver候选/代理拒绝；E1。真实TERM夹具只将测试运行器祖先根合成，生产祖先未知继续拒绝。 |
| PORT-G08 | 服务停止路由 | PORT-05/06/07 | fake控制器和私有tmux/dynamic-port已知服务fixture | 经DshLifecycleManaging确认流程，不给listener发通用TERM；刷新不消耗pending proof | PASS | E1中router共享lane/审计/inner-await/回拨负向矩阵通过；E4实际`readonlyPortsRoutesThroughRealControllerAndPrivateTmuxOnce`证明默认普通终止关闭、完整双动态端口确认、真实journal intent先于单次精确pane C-c、replay零新命令、sibling/server birth不变与全部owned身份退出。测试allVisible只投影自有PID集合，底层lsof仅own PID/port；没有通用terminator。 |
| PORT-G09 | TERM无效与强制门禁 | PORT-06 | 有限寿命忽略TERM helper；强制开关=true但平台能力=false | 无自动KILL，能力不足独立拒绝；G09a能力不足zero KILL为必需PASS；G09b仅拟交付force时必需，否则N/A-unsupported并保持功能不可用 | G09a PASS；G09b N/A-unsupported | `gracePollsUntilBoundWithoutEscalation`和`ignoredTERMLeavesOwnedTargetRunningWithoutEscalation`过E1；实际仅一次SIGTERM且sibling不变，无KILL路径。真实ignore fixture采用2秒宽限，生产默认5秒由纯测试核验；force产品不可用，未测强制成功。 |
| PORT-G10 | 退出后重生/被替占 | PORT-06 | 自有监督fixture在新PID重绑相同地址端口 | 区分原进程退出与端点仍占用；报reoccupied，不称端口释放 | PASS | `newOwnedPIDOnOriginalEndpointIsReportedReoccupied`实际同动态端点新PID，输出reason=reoccupied；`postActionDistinguishesIdentityAndOriginalEndpointOccupation`/`identityTransitionIsRequeriedBeforeClaimingExit`覆盖不完整/变更；E1。 |
| PORT-G11 | 显示与并发 | PORT-03/07 | 快速切Tab/隐藏/重开/刷新；查询与已确认动作交错 | 无旧快照覆盖，无多次启动；最后观察者取消查询，动作独立；主线程无同步IO | PASS（Core+VM） | `PortInventoryServiceTests`取消/reopen/fresh-flight/generation/scopes/有界waiter；E3的visibility-refresh-and-hidden-stop、late-preparation-released-once、confirmed-action-survives-hide-once与late-details均过。真实菜单输入可达性仍由G16验收。 |
| PORT-G12 | 偏好兼容 | PORT-08 | 缺失/旧版/损坏/未知schema、非法type/范围/端口 | 旧maintenance键不变；坏数据保留，只读安全回退；显式恢复先备份；收藏不赋ownership | PASS | `PortsPreferencesTests`缺失/严格类型/未知schema/原值备份/外部冲突/大备份拒绝，`PortFavoritesTests`，E3 settings-conflict-and-explicit-recovery；E1+E3。 |
| PORT-G13 | 输入边界 | PORT-02/04/06 | 空格/引号/Unicode/控制字符、argv超限、NUL/路径变化 | 结构化固定命令零shell；非法拒绝，未知命令不获授权 | PASS | parser名称/endpoint/数值边界、`fileURLValidationRejectsEncodedNULWithoutRejectingLiteralPercentNames`、`configurationPreservesLiteralPathsAndRejectsTmuxSyntax`、隐私buffer上限及伪造confirmation矩阵；E1。 |
| PORT-G14 | 隐私/审计 | PORT-04/06/08 | 合成token/URI/query/未标记参数、raw blob/环境；日志权限和IO失败 | raw argv从未进入UI/cache/journal；审计必需字段存在；意图写失败零信号；结果写失败如实报告 | PASS | `ProcessArgumentPrivacyTests.environmentBytesAreNotParsedOrPublished`、`emptyArgvZeroNeverShiftsParsingIntoSyntheticEnvironment`；PortAudit typed/legacy/permission/link/partial-write/retention；`auditIntentFailureZeroSignalAndResultFailureDoesNotRetry`及router提交结果回归；E1。结果审计失败统一说“请求已提交”。 |
| PORT-G15 | 真实Mac隔离集成 | PORT-02/03/06/09 | 仅测试自有localhost进程/动态端口/private tmux，记录PID和birth | 开始/结束/清理全有身份记录；旁路helper不受影响；真实dsh/Colima/3080不被触碰 | PASS（已执行隔离场景） | E1：`controlledScannerReadsOnlyOwnedListenersAndRemainsBounded`、3项PortsTerminationIntegrationTests、private-tmux DshLifecycleIntegrationTests。动态port、own PID/birth/sibling与release-file cleanup有记录；无生产App/dsh/Colima/3080操作。E4另补Ports服务停止真实整链及完整owned cleanup。 |
| PORT-G16a | 原生菜单/键盘/视觉 | PORT-07/09 | 真实fake App菜单、键盘、浅深/空态/长列表/长名字/确认 | 实际交互与视觉分别有证据 | PASS | E3九张预览；E5/E6实际菜单切换、选择/详情/返回/搜索/空态/收藏、确认/取消、Escape、Tab/Shift-Tab、Return不提交及背景输入/AX隔离；native-interaction.md记录步骤、系统键盘导航临时开启并恢复。 |
| PORT-G16b | VoiceOver实际播报 | PORT-07/09 | 系统旁白导航及播报 | 保留未验证，不用AX树或截图代替 | DEFERRED-user | 用户2026-11-11明确表示“什么场景需要旁白播报？暂时不需要”；本轮本地交付不要求此项。尝试后系统VoiceOver自行退出，未验证播报；相关设置恢复，功能未删减。 |

## 性能和审计附加检查

- 已有E1测量：seed42、5000行、25样本，本次p95=19.703958ms（<300ms）；机器/OS见E1。要求：5000条合成socket行，端口/PID/名称本地过滤p95<300ms；固定seed、数据量、硬件/OS和采样次数必须入报告，不把子进程扫描算成本地过滤。
- 已有E1测量：冷/热各20次，p95分别20.595958/20.326875ms，最大21.590917/20.495542ms，0超时。冷指新scanner实例，未清OS缓存。要求：冷/热扫描各至少20次，报告p50/p95/最大/超时次数；p95<2秒是目标而非保证。超时后UI能重试，菜单交互不等待扫描。
- 高负荷时output cap仍排空，最多单个scope扫描在途；连续刷新有界内存/FD，菜单隐藏停止周期查询。
- 审计记录timestamp/action/ports/pid/identityDigest/associationID/outcome/reason/durationMs；伪造confirmation/replay/expiry/config变化、journal权限/符号链接/满盘、用户取消都要覆盖。
- 真实集成helper有限寿命；cleanup仅对本次拥有且birth匹配的对象，不按名字/端口kill，不使用kill-server。

## 结果口径

每项记录 `command, UTC, OS/arch/toolVersion, exitCode, testCount, expected/actual, evidencePath, sourceHash`。zero tests、缺失fixture、不可用权限、未实施API或未跑UI均不得算PASS。STOP/TERM可用不代表可强制结束。PORT-G09细分普通结束保护和条件性force能力；macOS14未证明force能力时G09b明确N/A-unsupported且产品不可用；G09a仍必须PASS。

196/338tests记录仅历史基线；本次以E1的393tests最新通过记录及追加集成为准。最终模块门禁不替代完整通用DP-05/08/09产品验收，Intel交叉编译不等于Intel实机。


本轮交付条件（用户2026-11-11更新）：G01–G08、G09a、G10–G15、G16a全部PASS才进入PORT-10；必需项FAIL/BLOCKED仍阻塞。G09b为N/A-unsupported且force禁用；G16b为DEFERRED-user，不记PASS，也不以其阻止本轮本地交付。后续旁白要求需另行实际验收。

## 本地交付

2026-11-11，Release universal（arm64/x86_64）App与Runner、ad-hoc签名、许可、helper拒绝非法请求及ZIP完整性通过；已安装`/Applications/MacDevPilot.app`并核验PID20050、accessory模式与构建哈希一致。完整设置保持不变，Colima/dsh自启仍关闭，未变更登录注册。旧App和私有设置备份可用于回退。证据：`apps/mac-devpilot/docs/evidence/Ports/delivery.json`及`delivery-build.json/.txt`。
