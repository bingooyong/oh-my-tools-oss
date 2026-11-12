# Ports 执行计划

## 本轮状态

PORT-00审计至PORT-10本地交付均已完成；用户以目标“完成 docs/mac-devpilot/PORTS-PLAN.md”授权的范围已实现、验证并安装。本次必需PORT-G01–G08、G09a、G10–G15、G16a全部PASS；G09b为N/A-unsupported且force不可用；G16b按2026-11-11用户决定记DEFERRED-user，未验证且不记PASS。完整任务映射见dag.json，门禁见acceptance.md，安装/包/回退见`apps/mac-devpilot/docs/evidence/Ports/delivery.json`。

## 阶段与依赖

| 阶段 | Trellis任务 | 前置/输出 |
| --- | --- | --- |
| PORT-00/01 | 当前父任务 | 本地审计、需求裁决、ADR、设计和上下文；最终规划审查 |
| PORT-02 | 11-10-ports-02-model-parser | 冻结兼容DTO/解析合同及隔离lsof格式实录 |
| PORT-03 | 11-10-ports-03-inventory | 02后：受控扫描、coverage、共享快照/取消/过滤 |
| PORT-04 | 11-10-ports-04-details | 03后：身份、详情、隐私边界 |
| PORT-05 | 11-10-ports-05-service-routing | 03后：无副作用dsh关联、冲突、共享控制路由 |
| PORT-08 | 11-10-ports-08-preferences | 02后：namespaced偏好/恢复/策略/收藏 |
| PORT-06 | **复用11-09-dp-06-ports-safety** | 03/04/05/08后：同一安全终止器与必需审计，不建竞品实现 |
| PORT-07 | 11-10-ports-07-native-ui | 04/05/06/08后完整接线；早期可先做合成布局准备但不宣称阶段完成 |
| PORT-09 | 11-10-ports-09-acceptance | 06/07/08后：16项门禁、性能/真实隔离/原生UI |
| PORT-10 | 11-10-ports-10-delivery | 09限定验收通过后：本地通用包/安装回退/文档 |

```mermaid
flowchart LR
  P00[00审计] --> P01[01合同/ADR]
  P01 --> P02[02模型/解析]
  P02 --> P03[03扫描/缓存]
  P02 --> P08[08偏好]
  P03 --> P04[04详情]
  P03 --> P05[05关联/冲突]
  P04 --> P06[06复用DP-06]
  P05 --> P06
  P08 --> P06
  P06 --> P07[07原生UI]
  P07 --> P09[09验收]
  P08 --> P09
  P06 --> P09
  P09 --> P10[10本地交付]
```

PORT-04/05独立研究/实现可并行；共用模型先冻结。PORT-08可与03并行；实施时各lane有明确文件owner。UI/Xcode单一owner，底层NativeProcessInspector改动由详情owner协调dsh回归。SwiftPM/Xcode命令由主会话串行运行。

实施调度结果：PORT-02/03/04/05/08、审计与服务停止切片、PORT-07/09/10均完成。运行时共享注入与fresh-snapshot barrier由393 tests / 38 suites联合回归覆盖；G08实际私有tmux整链、原生菜单/键盘及最终通用包交付均有证据。原DP-06的Ports贡献完成，原任务更广产品聚合继续保留未完状态。

## 规划完成门禁

- [x] 原始输入完整留存，本地审计和官方平台研究有文件证据。
- [x] 避免重复ProcessIdentity/ServiceRegistry/终止器；归属查询不调用prepareStop。
- [x] 源故事12项、阶段11项、门禁16项、原DP-06边界已映射。
- [x] 用户确认普通进程默认只读；设置开启后仍逐次确认。
- [x] 独立计划审查OKAY，无阻断设计缺口（research/plan-review.md）。
- [x] PRD收敛重读；10个任务三份文档和真实上下文manifest均验证。
- [x] 最终规划摘要与审阅入口已准备；用户后续完整目标已授权实施并实际启动，当前已交付。

## 实施检查节奏

各子任务implement.md约3个小切片，每次约1–5个实现文件+针对性测试；超过则先再拆。Trellis implement/check子代理承接实现和复核，主会话整合、调度、文档、串行编译。保留已有四个dirty文件的菜单内确认修复，实施前核对其基线。禁止旧future path误导新增未入target代码。

必须先建立负向测试和隔离fixture再写信号实现。没有已验证的目标身份/策略/审计/确认，不开放危险按钮；UI可在fake数据下设计，不将fake provider当生产证明。

## 实际验证入口

以下入口已用于本轮Core/构建/静态验证，最新结果以父acceptance.md及最终证据为准：

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'Port|Lsof|SafeProcessTerminator|ProcessDetails'
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel
apps/mac-devpilot/scripts/verify.sh build
apps/mac-devpilot/scripts/verify.sh bundle
python3 apps/mac-devpilot/scripts/verify-settings-window.py
xcrun swift-format lint --strict --recursive apps/mac-devpilot/Apps apps/mac-devpilot/Packages/DevPilotCore/Sources apps/mac-devpilot/Packages/DevPilotCore/Tests apps/mac-devpilot/Tests
ruff check apps/mac-devpilot/scripts
ruff format --check apps/mac-devpilot/scripts
shellcheck apps/mac-devpilot/scripts/*.sh
plutil -lint apps/mac-devpilot/Apps/MacDevPilot/Info.plist apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj
git diff --check
```

Port/Lsof/SafeProcessTerminator等suite已发现并运行；最新全量393 tests / 38 suites通过。`PortsServiceStopIntegrationTests.readonlyPortsRoutesThroughRealControllerAndPrivateTmuxOnce`专项1 test / 1 suite通过，证据为 `apps/mac-devpilot/docs/evidence/Ports/service-stop-integration.json`。Ports独立fake harness（`python3 apps/mac-devpilot/scripts/verify-ports-ui.py`）已通过9组模型检查并生成9张预览，G03/G04及G16a的真实菜单/键盘/视觉记录见同目录native-interaction.md；G16b VoiceOver按用户决定延期，最终门禁结果由acceptance.md和verification.json聚合。不伪造 `verify.sh integration --suite ports` 已可用（当前verify只接受一个suite，all/integration仍BLOCKED）。UI目标可build-for-testing，但不能运行当前生产App UITest当通过。

运行时integration必须动态端口、自有有限helper、独立tmux socket，teardown持有创建记录和birth；不扫描dump真实命令行/日志，也不驱动正在运行的用户App。将性能和最低系统/Intel实机未验项如实记录。

## 风险与回退点

- Parser/权限不可靠：返回partial/failed而非空闲，保留只读功能。
- 服务关联不可靠：保留外部/未知，不回退按PID终止已知服务候选。
- 安全强制API最低版本不明：能力关闭，不能用私有接口或第二次弹窗替代身份保证。
- 原生面板确认失焦：同面板NSButton与fake真实menu harness；不得回退独立alert。
- 坏/未知偏好：保留原值、禁用危险动作；升级和显式恢复有备份。
- 安装：先校验新包、保留旧包，后正常退出旧App；已开启自启时不能把自动化重启当纯UI烟雾。

本模块限定验收不补签通用DP-05/08、完整DP-07/09/10或远端发布。本模块已完成package/install；本模块11份任务记录已本地归档。无commit/push/publication；延期和平台限制见acceptance.md。
