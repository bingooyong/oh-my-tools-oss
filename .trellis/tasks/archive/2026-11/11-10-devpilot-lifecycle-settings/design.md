# 启停与设置：实施合同

用户明确授权规划并实现，并要求安装运行。沿用现有Swift6/macOS14工程、工具授权、状态复探和原生视觉，无新依赖。

## 决策与边界

本轮只操作已知Colima default和固定dshweb服务模板，不开放任意命令/导入YAML执行。dsh通过tmux多参数直启受限模板：固定/usr/bin/env -i，白名单环境（PNPM_HOME不存在、npm_config_verify_deps_before_run=false）、已定位并校验的pnpm绝对路径、固定run dev:web参数、可选skip-build、由工作目录生成的绝对patch路径。所有动态参数拒绝tmux命令/format元字符；不拼接shell。旧Runner仍metadata-only，既有通用授权broker/IPC计划不被冒充完成。详见ADR-007。

停止dsh是用户确认的精确会话控制，不推导管理所有权。校验默认server、精确dshweb、一窗口一pane且未共享/未attached、当前用户、起始时间、cwd、前台进程和listener父链。prepare保存内存快照并返回30秒确认摘要；confirm重新验证，过期/身份或配置变化拒绝。发送固定C-c至核验pane，等待独立状态消失；不发送PID组信号、不kill-server、不按端口强杀。只有同一已死pane且监听已消失时才可清理残留精确会话；不退出时报告未完成。dsh源码已有正常Ctrl-C阶段清理，测试只用隔离资源。

## 并行接口（必须保持，需修改先报告主会话）

Dsh lane拥有DshLifecycleModels.swift、DshLifecycleController.swift、NativeProcessInspector.swift及其测试/隔离fixture：

```swift
public struct DshLaunchConfiguration: Equatable, Sendable {
  public let workingDirectory: URL
  public let skipBuild: Bool
  public init(workingDirectory: String, skipBuild: Bool = true) throws
}
public enum DshLifecycleError: String, Error, Equatable, Sendable {
  case invalidConfiguration, missingWorkingDirectory, missingPatch, missingTool
  case portInUse, sessionAlreadyExists, unsafeSession, identityChanged
  case confirmationExpired, busy, queryFailed, timedOut, cancelled
  case startFailed, stopIncomplete, notRunning
}
public enum DshOperationResult: Equatable, Sendable {
  case succeeded
  case failed(DshLifecycleError)
}
public struct DshStopConfirmation: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let sessionName: String
  public let workingDirectory: String
  public let listenerPIDs: [Int32]
  public let expiresAt: Date
  public init(id: UUID = UUID(), sessionName: String, workingDirectory: String,
              listenerPIDs: [Int32], expiresAt: Date)
}
public protocol DshLifecycleManaging: Sendable {
  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult
  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation
  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async -> DshOperationResult
}
public actor DshLifecycleController: DshLifecycleManaging {
  public init(executor: any ProcessExecuting, locator: ToolLocator,
              environment: [String: String], clock: any DomainClock = SystemDomainClock())
}
```

内部可注入身份/端口/socket/session/port/clock供测试，生产API默认dshweb/3080。已有DshStatusMonitor不改变公共API；需要复用listener parser时内部扩展。新controller不得根据返回码宣称启动/停止成功；必须复探。

Model lane拥有ColimaMaintenance.swift/Tests、ServiceDashboardModel.swift/Tests、MaintenancePreferences.swift/Tests、LoginItemModel.swift/Tests：

- ColimaMaintaining增加`stop() async -> OperationOutcome`，可为旧测试fake提供默认unsupported扩展但真实actor必须实现。running可stop、stopped幂等；复用coordinator和adapter，不增加真实测试动作。
- `MaintenancePreferences` Equatable/Sendable，公开可变字段：showColima=true/showDsh=true/autoStartColima=false/autoStartDsh=false/dshWorkingDirectory=现有推导/dshSkipBuild=true；提供public init默认值。
- `@MainActor MaintenancePreferencesStore: ObservableObject`，`@Published public var values: MaintenancePreferences`（保存合法变更；非法启动字段不成为自动执行来源），`init(preferences: UserDefaults = .standard)`。保留devpilot.dsh.workingDirectory旧键；snapshot字段只表达已知服务，不扩展任意argv。推荐`saveDshConfiguration(workingDirectory: String, skipBuild: Bool) throws`用于显式表单保存。
- `@MainActor LoginItemControlling`：`var status: LoginItemStatus { get }`，`func setEnabled(_ enabled: Bool) async throws`，`func openSystemSettings()`；LoginItemStatus四种notRegistered/enabled/requiresApproval/notFound。
- `@MainActor LoginItemModel: ObservableObject`：status/isUpdating/errorMessage；init(controller:)；refresh()只读；setEnabled(_:) async串行并复读实际状态；openSystemSettings()转发显式动作。App lane提供真实SMAppService adapter。
- Dashboard保留旧public API；新增isStoppingColima/canStopColima/stopColima()，同样的操作task独立于菜单；旧isStartingColima、colimaStartError兼容可为计算属性。
- Dashboard init增加可选`dshLifecycle: (any DshLifecycleManaging)? = nil`；新增isStartingDsh/isStoppingDsh/isPreparingDshStop/dshOperationError/pendingDshStop/canStartDsh/canStopDsh；`startDsh(configuration:) -> Task<Void,Never>?`、`prepareDshStop(configuration:) -> Task<Void,Never>?`、`confirmDshStop(configuration:) -> Task<Void,Never>?`、`cancelDshStop()`。确认操作用当前已保存配置交给controller比对，不读取表单草稿。
- `runStartupActions(preferences: MaintenancePreferences) async`同App实例只执行一次，调用相同preflight/action路径，跳过已运行；只启用明确opt-in的服务。menu显示、保存偏好、切换开关不立即启动，不自动停止任何服务。
- `pollWhileVisible(showColima: Bool = true, showDsh: Bool = true)`仅查询显示组件；隐藏不取消已明确触发的操作。旧refresh()仍可全部刷新。
- `LocalMaintenanceServices`增加dshLifecycle；factory创建真实DshLifecycleController并传入同一ControlledEnvironment，缺工具仍局部失败。
- `DshLaunchRecipe.foregroundCommand(workingDirectory: String, skipBuild: Bool = true)`保留原转义和cd&&链，配方与执行器flags一致。

App lane拥有Apps/MacDevPilot/*.swift、Xcode工程source refs、UITests及必要App级fixture：

- root共享preferences/dashboard/login/presenter；gear和Command+,用同一显式SettingsWindowController，NSApp.activate + retained NSWindow/NSHostingView/makeKeyAndOrderFront；不依赖原SettingsLink，不切换Dock策略。设置可关闭重开且复用。
- 实现`SystemLoginItemController`遵守上述protocol，SMAppService.mainApp register/unregister/status，错误/待批准准确显示；初始化不改变系统登录项。
- 设置分组：登录启动、显示组件、每服务随App启动、dsh工作目录+skip-build保存+配方。默认不启用登录/服务自启，界面清楚“下次DevPilot启动生效”。
- 菜单按组件开关显示，全部隐藏仍有齿轮/空态；启动/停止/进度/错误有明确控制。dsh停止确认展示精确会话/目录，cancel零动作。
- .task id包括真实窗口可见性与显示选择，保留重开取消回归。app launch协调器调用一次startup pass，不把自动启动绑定menu onAppear。
- 保持350pt、图标菜单、浅/深色与折叠信息；内部view保留fake可注入以便离屏预览。
- App与Core代码无编译竞态：所有代理先不执行Swift编译/测试，主会话串行完成。

## 验证与交付

1. 定向Core/negative tests和隔离tmux前后台树验证；不操作真实dshweb/3080、实际Colima生命周期或实际系统登录项。
2. 独立test-owned App harness调用真实SettingsWindowController开关重开，检查isVisible/frame/复用及fake设置；不依赖AX权限驱动用户App。
3. Core全量、4配置/架构App构建、UITests编译、格式、独立Trellis review和浅/深色UI预览。
4. 本地universal/ad-hoc bundle与ZIP校验；安装/Applications/MacDevPilot.app（不可写则~/Applications），保留旧安装；正常退出当前App、启动安装副本。默认自启设置关闭使交付不触发业务服务动作。
5. 记录证据、实际限制、HANDOFF与归档。无commit/push/发布。
