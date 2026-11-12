# Ports 完成情况独立复核

2026-11-11，检查代理 `ports_harness_review`。**当前本地交付范围 PASS；未发现未解决的必需功能或交付问题。** 12个用户故事具备实现与验证映射；16个当前必需门禁均PASS。G09b为N/A-unsupported，G16b依据用户“暂时不需要”决定为DEFERRED-user，`voiceOverVerified=false`。

本次为有边界的独立收尾复核：复用此前完成的源码/安全边界审阅，重新核对冻结源码、测试及构建日志哈希、实际交付文件和下面的测试通过行。未重复构建、运行App、驱动UI、修改产品代码、提交或归档；实际原生鼠标/键盘操作由主会话执行，其证据在 `native-interaction.md/.json`。本代理不把自动计数、截图或AX树当作实际VoiceOver证明。

## 12个用户故事

下列故事ID来自源需求，不是Trellis同名实施阶段ID。测试名称均已在 `final-core-tests.txt` 中找到实际通过行；PORT-07引用实际原生冲突记录。

| 故事 | 实现入口 | 已核对的验证与结果 |
| --- | --- | --- |
| PORT-01 TCP LISTEN 列表 | `LsofListenerScanner / LsofListenerParser` | 结构化 lsof LISTEN 查询、必需字段与当前用户可见范围；真实自有监听扫描通过。 测试：`controlledScannerReadsOnlyOwnedListenersAndRemainsBounded`。 |
| PORT-02 本地搜索 | `PortsFiltering` | 端口、PID、Unicode 名称纯本地筛选；5000行性能测试通过。 测试：`searchesPortPIDAndUnicodeNameWithoutChangingSource`。 |
| PORT-03 按需详情 | `ProcessDetailsProvider` | 身份复核；参数折叠时不读取，展开后先隐藏敏感内容再缓存；实际详情与返回保留搜索已记录。 测试：`collapsedDetailsNeverReadArgumentsAndPreserveIndependentCwdFailure`。 |
| PORT-04 正常结束 | `SafeProcessTerminator` | 完整身份/端口单次确认，意图审计后重新核验，单个正PID TERM及有界复查；真实自有退出/忽略TERM/替占覆盖。 测试：`confirmationIncludesEveryPortAndOnlyOnePositiveTERMFollowsIntent`。 |
| PORT-05 已知服务关联与停止 | `KnownServiceResolver / PortServiceStopRouter` | 同名同端口不授予归属；已验证dsh沿原控制器路由，真实私有tmux整链通过且旁路会话保留。 测试：`secondaryPortScopeKeepsTheVerifiedListenerOnTheServiceRoute`。 |
| PORT-06 进程保护 | `ProcessProtectionPolicy / SafeProcessTerminator` | 当前App/祖先/未知身份/保护端口拒绝；PID1、UID和系统进程等保护有测试；强制能力不可用。 测试：`currentAppAncestorUnknownChainAndProtectedPortRefuse`。 |
| PORT-07 冲突导航 | `ServiceMenuView / PortsView / ServiceDashboardModel` | 实际冲突记录选择PID42000且canStartDsh=false，三个dsh动作计数均0；默认场景可启动作为对照。 证据：`native-interactive-single-owner/03-conflict-navigation.json`。 |
| PORT-08 可见时刷新与取消 | `PortsViewModel / PortInventoryService` | 关闭停止轮询和未确认准备；重开重试、分scope缓存和fresh barrier；已确认动作不被菜单关闭取消。 测试：`lastCancellationAndImmediateReopenWaitForTeardownThenRetry`。 |
| PORT-09 收藏 | `PortFavorites / PortsPreferencesStore` | 新鲜完整全局空结果才显示未占用；partial/stale为未知，首次/间断快照不误报消失；实际收藏与筛选通过。 测试：`noListenerIsNeutralOnlyWithCompleteFreshGlobalInventory`。 |
| PORT-10 动作审计 | `PortAuditEvent / OperationJournal` | typed意图先于动作、写失败零信号、结果写失败不重试；私有目录与动态保留策略测试通过。 测试：`auditIntentFailureZeroSignalAndResultFailureDoesNotRetry`。 |
| PORT-11 多监听聚合 | `PortInventoryModels / confirmation UI` | 保留FD/地址族/不同PID，确认展示进程全部端口；实际交互仅对PID42001新增一次确认。 测试：`rowGroupingPreservesFDsAndSeparatesPIDsAndPorts`。 |
| PORT-12 失败与权限降级 | `LsofListenerScanner / PortInventoryService` | ready/partial/failed/cancelled区分；仅确定的exit1无匹配为空；失败/旧缓存不能授权动作。 测试：`freshFailureNeverReturnsGoodCachedRowsAsActionEvidence`。 |

## 横向约束与验证

- 普通进程结束默认关闭；设置开启后仍须目标确认。现有服务卡片启停独立；没有force兜底。菜单栏只显示图标，既有设置和组件显示保存行为保留。
- 非法/未知偏好原始数据保留并需显式恢复；扫描超时和审计保留使用最新设置；详情先隐藏参数再暴露/缓存。没有采集业务日志、原始业务argv或环境。
- 冻结证据：393测试/38 suites、Swift6 warnings-as-errors，Debug/Release × arm64/x86_64；严格Swift格式、Ruff lint/format、ShellCheck、plist及C夹具检查通过。重新匹配105份源码、9份预览与15份命令输出的SHA-256，没有漂移。未因本次文档更新重复产品测试。
- 原生9项模型检查/9张预览与实际菜单验收各有独立记录。实际确认使用基线差值：累计 `[42000,42001]` 仅后者为本次交互确认；取消、Return不提交、Tab/ShiftTab/Space/Escape、搜索、详情、收藏、设置及背景输入隔离均由主会话归档。
- 真实私有tmux链路验证Router→Dashboard→Controller，意图先于一次精确pane C-c，重放零新命令且旁路会话保留。通用TERM自有目标退出/忽略/替占通过；测试运行器祖先链使用合成数据，真实目标身份/监听/TERM保持实测，生产失败关闭。

## 实际交付复核

- 已重新读取ZIP并验证完整性、5,642,102字节和SHA-256 `e9a10d512c0c6898d48924763065ee9079d1994ed396dbdb996125563830aa47`。App、Runner、Info.plist及两份许可共5组文件在ZIP、安装目录和记录间完全一致。
- Release universal构建日志hash和exit0匹配。`delivery.json` 的签名、App/Runner双架构、bundle-only helper拒绝测试均exit0；本次读取安装文件确认交付后未漂移。
- `ps -p 20050 -o pid=,comm=` 新鲜确认运行路径为 `/Applications/MacDevPilot.app/Contents/MacOS/MacDevPilot`。accessory policy1、完整偏好不变、服务自启关闭、登录注册未变采用主会话交付时的记录；本代理没有再激活App或改设置。
- 两份旧bundle可执行文件hash均匹配记录。回滚目录0700、偏好备份0600，备份仍存在。本地ad-hoc交付，未公证/发布。

详见 `evidence-consistency.json`、`delivery.json`、`delivery-build.json`。Trellis归档由主会话完成，记录在 `closure.json`；本代理只修正文档及证据。原DP06保持in_progress，因为其更广泛的G-04/G-06/G-07产品聚合不是本次Ports完成项。

## 修正与保留限制

已修正PORT06/07/09滞后的原生/交付状态、原DP06的Ports贡献说明，以及旧证据一致性记录的“原生门禁未完成”。没有产品源码修正或新增设计决定。

VoiceOver延后且未验证；强制结束不可用；Intel/macOS14实机运行与真实登录注册未验证；只覆盖当前用户可见TCP LISTEN；身份复核到POSIX信号/服务提交仍有非原子窗口。图标方案仅设计资产，已交付App仍使用原图标。这些限制保留在交付说明中，不宣称原通用Runner/YAML等产品任务完成。
