# 实施

1. 负向tests冻结共享reservation与卡片互斥、cancel/expiry、audit失败行为。
2. ServiceDashboardModel新增隔离Ports预留/prepare/stop/release桥；不发布卡片确认。
3. 新PortServiceStopRouter（至多2个实现文件+测试），绑定全部服务成员监听和内层确认；两次fresh验证和审计。
4. root串行warnings-as-errors focused tests，独立Trellis check；fake私有tmux验证归入PORT-09。

不编辑general terminator/model/audit/inventory；同事并发修改须保留。

## 实施记录（2026-11-11）

PortServiceStopRouter已绑定完整影响PID/socket、私有单次proof、共享Dashboard lane与双时钟截止；内层controller核验后guard再比较全部socket/live policy/config/native身份。DshStopSubmissionResult准确区分命令未提交与已提交。PortServiceStopRouterTests、DshLifecycleTests覆盖inner-await mutation/cancel/expiry、回拨、partial/wrongScope、audit失败及default conformer拒绝。整链private tmux集成已按E4通过；关联G03/G04/G16a原生验收已通过，G16b按用户2026-11-11明确决定DEFERRED-user，状态completed。

最新共同证据：`apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json/.txt`（393 tests / 38 suites、Swift6 warnings-as-errors、exit0）。G03/G04/G16a由PORT-07/09实际验收通过，G16b按用户决定延期。PORT-10本地打包安装已完成，证据见同目录delivery.json；本切片尚未归档。

## 整链验证（2026-11-11）

- [x] 新增`PortsServiceStopIntegrationTests`，复用既有测试工具定位/动态port/private tmux command函数，不改生产代码。
- [x] `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter PortsServiceStopIntegrationTests`实际1 test/1 suite通过；结果见`apps/mac-devpilot/docs/evidence/Ports/service-stop-integration.json/.txt`。
- [x] 核对JSON记录的readonly、双端口、intentBeforeInterrupt、submittedInterrupts=1、siblingIdentityUnchanged、allOwnedIdentitiesGone。
- [x] 父阶段G03/G04实际菜单及G16a菜单/键盘/视觉已独立取证并通过；不以E4替代原生交互。G16b按用户决定DEFERRED-user，当前必需门禁全PASS，PORT-10交付另见delivery.json。
