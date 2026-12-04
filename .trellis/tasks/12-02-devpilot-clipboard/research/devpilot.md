# Research: DevPilot 剪贴板模块接入

- Query: 核对原生架构、剪贴板接触面、权限、空闲性能与验收入口。
- Scope: mixed，DevPilot 代码与本机 Xcode 的公开 AppKit SDK 声明。
- Date: 2026-12-02

## Findings

### 当前实现与接入点

| 部位 | 已观察到的实现 | 对规划的影响 |
| --- | --- | --- |
| 剪贴板 | Ports 复制端口和 PID 时清空系统剪贴板，再写入 `.string`。搜索 App、Core 和原生规范未找到剪贴板历史、系统观察器、全局热键、AX 粘贴或事件注入。 [PortsView.swift，第 514 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift) | 现有端口复制是明确的功能回归用例。历史项回写与用户按下 Ports 复制属于两种操作，排除前者的反馈循环时应保留后者的普通复制语义。 |
| App 生命周期 | `DevPilotAppDelegate` 持有 `@MainActor` `MaintenanceApplicationCoordinator`，启动和终止分别进入 `runStartupActions()` 与 `shutdown()`。Smart Break 在协调器内构建、注入菜单和设置，状态独立于弹层寿命。 [MacDevPilotApp.swift，第 60、83、126、172 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift) | 剪贴板控制器适合由协调器持有。启停、睡眠或会话边界、终止和重入由功能控制器集中管理，View 仅发送用户意图并展示投影。 |
| 菜单与设置 | `MenuBarExtra(.window)` 使用单枚图标。现有 `ServiceMenuView` 为服务、端口、休息三页。设置使用单个持有的原生窗口，四段分类选择器固定为 310pt。 [MacDevPilotApp.swift，第 9、30 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift) · [ServiceMenuView.swift，第 33、57、82 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift) · [SettingsWindowController.swift，第 44、82、110、163 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift) | 菜单可提供一个打开独立历史面板的入口，并保留服务确认的交互隔离。增加剪贴板设置时验证分段选择器在中文、辅助功能字号下的布局以及键盘焦点。 |
| 面板与资源所有权 | 设置通过 `makeKeyAndOrderFront` 和显式激活让 accessory App 的窗口取得焦点。Smart Break 具有 `NSPanel`、Space 行为、Escape 与关闭测试样例，控制器有可注入的时钟和监测器。 [SettingsWindowController.swift，第 82 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift) · [BreakOverlayCoordinator.swift，第 104、145、174 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/BreakOverlayCoordinator.swift) · [SmartBreakController.swift，第 59、82、98、235 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift) | 历史搜索需要可获键盘焦点的独立窗口。测试 Escape、焦点回退、无目标时行为，以及与 Smart Break 全屏和高优先级确认面板的并存。现有休息遮罩的 Space 级别与窗口类型服务于另一套交互，复用生命周期管理思路即可。 |
| 本地存储 | 协调器初始化位于 `~/Library/Application Support/MacDevPilot` 的服务配置。Smart Break 用版本化、可注入的 `UserDefaults` 保存有界偏好及状态，服务配置有权限限为 `0700`/`0600` 的文件创建、身份校验和完整替换实现。 [MacDevPilotApp.swift，第 106 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift) · [Smart Break 原生规范](../../../spec/mac-devpilot/native/smart-break.md) · [ConfigRepositoryStorage.swift，第 13、46、87、144 行](../../../../apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepositoryStorage.swift) | 功能开关与保留期可使用独立、有版本的偏好。内容存储若纳入产品范围，应有私有目录、独立版本、删除与失效契约，并以临时存储注入测试；服务仓库的读取上限和冲突语义仅是设计参考。 |
| Build | Swift 6、完整并发检查、warnings-as-errors，macOS 14 起。Xcode App 显式登记 Swift 源文件，Core 由本地 SPM 管理，当前只引入 Yams。 [Info.plist，第 17、21 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/Info.plist) · [project.pbxproj，第 9、66、87、103 行](../../../../apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj) · [Package.swift，第 1 行](../../../../apps/mac-devpilot/Packages/DevPilotCore/Package.swift) | 纯策略与 Apple framework 适配可分在 Core 和 App。新增 App 文件时同步 Xcode 源文件阶段及手列源文件的原生 harness，维持当前架构和发布契约。 |

### 对 macOS 行为的约束

- Xcode macOS 27.2 SDK 的 `NSPasteboard.h` 第 159–170 行区分系统剪贴板和具名／唯一剪贴板，公开 `changeCount`，`accessBehavior` 从 macOS 15.4 起可用。第 57–70 行说明系统剪贴板的程序化访问可触发系统提示，`.default`、`.ask`、`.alwaysAllow`、`.alwaysDeny` 是不同的平台行为。产品需保留 macOS 14 路径，并实测较新系统上允许、询问、禁止和撤销后的降级。功能开关由用户主动开启，在实际访问前说明系统可能提示的条件。 [Apple NSPasteboard](https://developer.apple.com/documentation/appkit/nspasteboard) · [Apple accessBehavior](https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior)
- `NSWorkspace.shared.frontmostApplication` 的公开语义是当前接收按键的应用。用它推断复制来源只能作为提示或尽力信息，轮询延迟、后台工具、自动化等场景会让前台应用与写入者不同。排除特定来源、敏感类型标记与临时暂停的能力均应按实际可取得信号设计，受保护条目的工件可用完全合成数据覆盖。 [Apple frontmostApplication](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication) · [DevPilot 安全约束，第 33 行](../../../../docs/mac-devpilot/planning/SECURITY.md)
- 建议关闭状态没有定时器、读取和快捷键活动。启用后用单个可取消观察器先检查 `changeCount`。相同计数不读取内容、不写存储、不更新 SwiftUI。发生变化时限制读取种类、数量和字节；检查读取前后计数，拒绝跨写入拼出的条目；历史回写只跳过本次自身写入，不能跳过并发的外部复制。轮询之间的连续覆盖本来就可能丢掉中间值；采用采样延迟和可观测行为约束验收，避免承诺全量事件。 [Apple changeCount](https://developer.apple.com/documentation/appkit/nspasteboard/changecount) · [DevPilot service catalog idle publication contract](../../../spec/mac-devpilot/native/service-catalog.md)
- 键盘快捷键首先验证注册冲突，菜单按钮是独立入口。复制回剪贴板可把 `Cmd+V` 留给用户执行。直接粘贴涉及窗口激活、输入焦点、目标进程身份、权限与取消，若纳入范围需单独定义和实测，不以程序化点击覆盖跨应用键盘验收。 [SettingsWindowController.swift，第 82 行](../../../../apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift) · [当前 UI 测试状态](../../../../apps/mac-devpilot/Tests/UITests/MacDevPilotUITests.swift)

### 验收入口和性能证据

现有空闲规范要求无变化零发布，并覆盖菜单从未打开和窗口创建后已关闭但 SwiftUI 仍被持有的两种状态。历史任务的设计门槛为平均 CPU <2% 单核、无重复高峰、无显著 RSS 增长，每段至少 10 分钟。旧任务实测结果分别为 1.080% 和 0.873%，来自 macOS 26.6.2 Apple Silicon 上当时的 Release。建议新功能记录同构建下禁用与启用、面板从未打开和开关过一次的测试，附上 CPU、峰值、RSS、样本时长、配置以及粘贴板调用和发布计数。报告驻留的整个进程 CPU、工具精度与隔离条件。 [规范](../../../spec/mac-devpilot/native/service-catalog.md) · [既有性能门槛与验证](../../11-18-macdevpilot-idle-cpu-loop/design.md) · [既有实测](../../11-18-macdevpilot-idle-cpu-loop/verification.md)

下列命令是当前可用的实现阶段入口。定向测试示例中的测试名和剪贴板专用 harness 需在本任务实现后加入。计划阶段没有运行测试、App 或性能采样。

```bash
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Clipboard
apps/mac-devpilot/scripts/verify.sh unit
python3 apps/mac-devpilot/scripts/verify-settings-window.py
python3 apps/mac-devpilot/scripts/verify-ports-ui.py
python3 apps/mac-devpilot/scripts/verify-smart-break.py
apps/mac-devpilot/scripts/verify.sh build
apps/mac-devpilot/scripts/verify.sh bundle
apps/mac-devpilot/scripts/build-app.sh --configuration Release --local
python3 .trellis/tasks/11-18-macdevpilot-idle-cpu-loop/research/measure-idle.py <owned-pid> <output.csv> --seconds 600
```

- 三个原生回归 harness 会单独编译 App 的手列源文件，均依赖已构建的 Debug Core 静态库。检查 Settings、Ports 和 Smart Break 的源文件清单，更新所有受直接类型引用影响的 harness。 [verify-settings-window.py，第 31、51 行](../../../../apps/mac-devpilot/scripts/verify-settings-window.py) · [verify-ports-ui.py，第 30、50 行](../../../../apps/mac-devpilot/scripts/verify-ports-ui.py) · [verify-smart-break.py，第 33、51 行](../../../../apps/mac-devpilot/scripts/verify-smart-break.py)
- `verify.sh build` 构建 Debug / Release × arm64 / x86_64。`verify.sh bundle` 检查 App bundle 与 Runner 合同。`verify.sh all|contract|integration|ui` 仍会明确退出 2，Xcode UITest 当前故意阻断生产 App 自动启动。剪贴板 UI 需要新的隔离 fixture，测试数据用唯一命名剪贴板或假适配器、临时目录、独立 defaults suite。真实系统剪贴板、全局热键、辅助功能权限、第三方 App、macOS 14 与较新系统的实机验证单独记录。 [verify.sh，第 19、23、49 行](../../../../apps/mac-devpilot/scripts/verify.sh) · [smoke.py，第 1 行](../../../../apps/mac-devpilot/scripts/smoke.py) · [MacDevPilotUITests.swift，第 5 行](../../../../apps/mac-devpilot/Tests/UITests/MacDevPilotUITests.swift)

## Caveats / Not Found

- 当前仅有代码与 SDK 静态证据。系统剪贴板权限触发时机、快捷键兼容性、焦点与跨系统表现需在设计的技术验证阶段实测。
- 组合测试从本任务合成数据与隔离资源起步。实际安装 App 读取已有服务自启偏好，直接运行会改变测试边界。剪贴板原文、可反查摘要、当前窗口标题与用户应用数据均无须进入验收工件。 [原生入口与质量规范](../../../spec/mac-devpilot/native/index.md) · [原生合同](../../../spec/mac-devpilot/native/contracts.md) · [安全约束](../../../../docs/mac-devpilot/planning/SECURITY.md)
