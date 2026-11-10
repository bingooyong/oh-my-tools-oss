# 两个菜单功能的接口与交付边界（2026-11-10）

最新用户明确要求“规划并实现2个任务”：Colima start/status 维护，现有 dsh 状态维护。该指令同时授权计划和实现，延续不提交、不自动修改业务服务约束。两个任务不以原 DP-05 完整服务接管为前置；它们直接提供已有服务查询和用户显式 Colima 启动入口。

## 固定 Core API（并行文件所有权）

Colima 实现者拥有 ColimaMaintenance.swift、对应测试和必要的 ColimaAdapter 修正：
```swift
public struct ColimaMaintenanceStatus: Equatable, Sendable {
  public let status: ServiceStatus
  public let checkedAt: Date
  public let error: DomainError?
  public init(status: ServiceStatus, checkedAt: Date, error: DomainError? = nil)
}
public protocol ColimaMaintaining: Sendable {
  func refresh() async -> ColimaMaintenanceStatus
  func start() async -> OperationOutcome
}
public actor ColimaMaintenance: ColimaMaintaining {
  public init(executor: any ProcessExecuting, locator: ToolLocator, clock: any DomainClock = SystemDomainClock()) throws
}
```
仅 default profile；使用已有 ColimaAdapter/config/state/OperationCoordinator；启动需要 refresh 前置防止已运行重复调用，同一服务重复 start 合并/拒绝。刷新不执行 start/stop。缺工具 NotInstalled，未知失败保留。空 list 的首次 default 允许用户 Start（显示 Stopped/未创建语义）；不能把坏输出算 stopped。

Dsh 实现者拥有 DshStatusMonitor.swift、LoopbackHTTPProbe.swift 与相关测试：
```swift
public enum DshCheckState: String, Equatable, Sendable { case present, absent, unknown, notInstalled }
public struct DshStatusSnapshot: Equatable, Sendable {
  public let session: DshCheckState
  public let port: DshCheckState
  public let listenerPIDs: [Int32]
  public let httpStatus: Int?
  public let httpError: DomainError?
  public let checkedAt: Date
  public init(session: DshCheckState, port: DshCheckState, listenerPIDs: [Int32], httpStatus: Int?, httpError: DomainError?, checkedAt: Date)
}
public protocol DshStatusChecking: Sendable { func refresh() async -> DshStatusSnapshot }
public struct DshStatusMonitor: DshStatusChecking {
  public init(executor: any ProcessExecuting, locator: ToolLocator, clock: any DomainClock = SystemDomainClock())
}
```
默认只读 tmux -L default -N 指定精确 dshweb；lsof TCP LISTEN 3080 仅返回 PID/地址，不采集命令行/env；HTTP 用 HEAD 仅访问固定 http://127.0.0.1:3080/，独立状态，不读取 body/token/log，不跟随重定向、不使用代理/cookie/cache。HTTP 请求响应头后取消body，超时/取消有界；HTTP 200 不能证明所有权。支持注入 HTTP provider 和配置动态端口/隔离socket 供测试。默认外部服务不发信号、不 stop/restart。

UI 实现者拥有 Apps/MacDevPilot/MacDevPilotApp.swift、Core/ServiceDashboardModel.swift（可测试 MainActor ObservableObject store；避免与既有 Observation<Value> 类型冲突）、UI/Core 对应测试和必要 Xcode源引用；不改上述两类Core文件。
- 本机运行时使用 ToolLocator 为已知 colima/tmux/lsof 逐个授权 CommandPolicy 和 ControlledEnvironment，缺任何一个不使其他卡片失效。不执行shell。
- 可见菜单 .task 每10秒刷新；手动刷新；并发不重复，Colima start中不被普通refresh覆盖；无自动start。
- icon-only hammer不变。原placeholder替换为两个中文状态卡，状态色/时间、错误、disabled/progress、可访问标识。外部 dsh 标注明确，不因HTTP就显示受管。
- 设置维护 dsh工作目录（NSOpenPanel或输入），运行时默认由用户home+Code/01Code/github.com/<本机用户名>/deepseek-harness推导，不在编译代码硬编码绝对用户home；持久化该非执行偏好即可。显示并复制可靠前台启动配方（展示用shell文本不自动执行）：cd单引号安全转义目录、unset PNPM_HOME、env npm_config_verify_deps_before_run=false pnpm run dev:web --skip-build -- --patch <由目录生成绝对path>。保留源码改动后删除skip-build说明。不得读取日志/patch值/profile凭据；不提供带token URL。UI不执行服务命令，全部由Core服务负责。
- 自动验证期间保持旧App运行，产物使用独立目录。验证完成后延续用户此前“构建打包并在任务栏看到App”的交付要求，正常退出旧占位App并启动已验证的新包；保留旧包，不重启业务服务。

## 验收

必须真实编译完整界面和Core、定向测试与全量Swift tests、4组合构建、独立review。测试不真实colima start/stop、不操作用户dsh进程/端口。允许只读查询供状态功能smoke，输出仅合成/脱敏必要状态。完整DP05接管/stop/restart/持久所有权不由这两个任务宣称通过。

实现复核记录：Core 已有 Observation<Value>，观察宏产物会与模块同名冲突，因此 model 使用 Combine ObservableObject/@Published；功能接口不变。HTTP 隔离实验中 GET 在无正文时等待至超时，改用 HEAD 并保留 405 状态、不回退 GET。菜单实际 NSWindow 可见性控制轮询；取消后的快速重开等待旧查询结束后立即重试。

## 2026-11-10 用户追加：参考 CC Switch 的视觉整理

参考用户提供的紧凑原生菜单截图。调整仍归这两个功能任务，不新增服务或生命周期能力。

- 面板约 340–360pt，系统适配的浅灰/暗色材质，圆角由原生窗口与面板共同控制；内侧 14–16pt 留白。
- 面板内部标题 DevPilot + 轻量设置齿轮；菜单栏外部继续仅锤子图标。
- 主体由统一服务行组成：30–32pt 轻着色图标底、14pt 半粗标题、11–12pt 次级说明、右侧有明确语义的操作。
- Colima 保留状态、刷新、条件启用的启动/进度；dsh 保留三个独立观察，以紧凑三列/细行展示，会话/端口/HTTP 不合并为受管状态。401 显示需认证。
- PID、详细错误和归属解释可收进详情展开区；更新时间与刷新入口可见。避免一屏堆叠大段实现说明。
- 底部细分隔线、自动刷新提示和退出；不用无功能的分段开关或装饰按钮。设置窗口统一层级、代码块、复制按钮和简洁帮助。
- 不修改 Core 行为，保留 window visibility 轮询与重开回归修复。只做本次需要的局部 View 拆分。
- 验证：重新编译 App/UITests；对同一个 SwiftUI View 注入合成状态，离屏渲染浅/深色预览并人工查看；打包更新后的通用 App。不能将离屏预览称为实际菜单点击验收。
