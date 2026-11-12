# PORT-06 服务停止外层确认与共享锁

已批准Ports实现的责任切片，前置PORT-03/04/05/08与audit已验证。只实现端口页dsh Stop，不发通用TERM、不扩大控制对象。

## 验收

- [x] 完整影响PID/全部端点绑定并显示，包含过滤隐藏的secondary ports；E1纯矩阵与E4真实双动态端口确认通过。
- [x] Ports与服务卡片共用Dashboard lane，准备不发布pendingDshStop，取消/关闭/过期释放锁；旧proof不重放，E1和E4验证。
- [x] 审计失败零服务命令；意图后fresh外层复核，controller内层核验后再检查完整socket/live policy/config/native与双时钟截止；E1负向矩阵通过。
- [x] 普通结束默认关闭仍允许真实服务Stop；E4实际router→Dashboard→真实controller→private tmux，journal intent先于单次C-c，replay无第二次提交，旁路会话及server原始身份不变。
- [x] 实际集成仅自有PID/动态port/private socket；没有通用terminator，release-file cleanup后全部owned身份退出，E4记录native birth与扫描范围。
- [x] DshStopSubmissionResult区分零命令拒绝与命令已提交；结果审计失败用“请求已提交”表达，不保证C-c送达。
- [x] 关联G03实际菜单选择、G04冲突导航及G16a菜单/键盘/视觉已通过，见native-interaction.md/.json；G16b VoiceOver按用户2026-11-11明确“暂时不需要”延期为DEFERRED-user，不记PASS。本切片completed，尚未归档。

保留真实服务与安装App，不把它们当测试fixture。所有测试fake或有限自有private tmux。完整门禁另由PORT-09负责。

## 实施记录（2026-11-11）

PortServiceStopRouter已绑定完整影响PID/socket、私有单次proof、共享Dashboard lane与双时钟截止；内层controller核验后guard再比较全部socket/live policy/config/native身份。DshStopSubmissionResult准确区分命令未提交与已提交。PortServiceStopRouterTests、DshLifecycleTests覆盖inner-await mutation/cancel/expiry、回拨、partial/wrongScope、audit失败及default conformer拒绝。E4整链private tmux集成已通过；关联G03/G04/G16a实际原生验收与最终aggregate已通过，本切片completed。

最新共同证据：`apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json/.txt`（393 tests / 38 suites、Swift6 warnings-as-errors、exit0）。G03/G04/G16a由PORT-07/09实际验收通过，G16b按用户决定延期。PORT-10本地打包安装已完成，证据见同目录delivery.json；本切片尚未归档。

E4证据：`apps/mac-devpilot/docs/evidence/Ports/service-stop-integration.json/.txt`，2026-11-10T19:09:50.031294Z，1 test/1 suite、2.382秒、exit0。实际用例：`PortsServiceStopIntegrationTests.readonlyPortsRoutesThroughRealControllerAndPrivateTmuxOnce`。E1为父验收矩阵的Core全量记录；加入该用例后的全量已在2026-11-10T19:10:38.488313Z开始运行，393 tests / 38 suites、exit0。
