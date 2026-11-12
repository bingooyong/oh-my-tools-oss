import Foundation

public enum ServiceFieldID: String, CaseIterable, Hashable, Sendable {
  case id, name, enabled, profile, tmuxSession, workingDirectory, executable, arguments
  case skipBuild, unsetEnvironment, environment, logFile, expectedPorts
  case healthURL, healthStatusRanges, startupTimeoutSeconds, probeIntervalSeconds
  case requireManagedOwnershipForStop, rejectExternalPortOccupant
}

public enum ServiceFieldControl: Equatable, Sendable {
  case text, path, toggle, stringList, ports, keyValueList, loopbackURL
  case integer(range: ClosedRange<Int>)
}

public enum ServiceFieldGroup: String, CaseIterable, Hashable, Sendable {
  case identity = "基本信息"
  case launch = "启动配置"
  case environment = "环境"
  case health = "健康检查"
  case safety = "安全策略"
}

public enum ServiceFieldSensitivity: Equatable, Sendable {
  case ordinary, sensitive
}

public struct ServiceFieldDescriptor: Identifiable, Equatable, Sendable {
  public let id: ServiceFieldID
  public let label: String
  public let group: ServiceFieldGroup
  public let control: ServiceFieldControl
  public let required: Bool
  public let readOnly: Bool
  public let sensitivity: ServiceFieldSensitivity
  public let help: String?

  public init(
    id: ServiceFieldID, label: String, group: ServiceFieldGroup,
    control: ServiceFieldControl, required: Bool = true, readOnly: Bool = false,
    sensitivity: ServiceFieldSensitivity = .ordinary, help: String? = nil
  ) {
    self.id = id
    self.label = label
    self.group = group
    self.control = control
    self.required = required
    self.readOnly = readOnly
    self.sensitivity = sensitivity
    self.help = help
  }
}

/// The application ships these descriptors; imported configuration supplies values only.
public struct ServiceEditorDescriptor: Equatable, Sendable {
  public let kind: ServiceKind
  public let title: String
  public let symbolName: String
  public let fields: [ServiceFieldDescriptor]

  public static func forKind(_ kind: ServiceKind) -> Self {
    let common: [ServiceFieldDescriptor] = [
      .init(
        id: .id, label: "服务 ID", group: .identity, control: .text, readOnly: true,
        help: "稳定标识；修改显示名称不会改变 ID。"),
      .init(id: .name, label: "显示名称", group: .identity, control: .text),
      .init(id: .enabled, label: "启用服务", group: .identity, control: .toggle),
    ]
    switch kind {
    case .colima:
      return Self(
        kind: kind, title: "Colima", symbolName: "shippingbox",
        fields: common + [
          .init(id: .profile, label: "Profile", group: .launch, control: .text)
        ])
    case .tmuxProcess:
      return Self(
        kind: kind, title: "后台进程", symbolName: "terminal",
        fields: common + [
          .init(id: .tmuxSession, label: "tmux 会话", group: .launch, control: .text),
          .init(id: .workingDirectory, label: "工作目录", group: .launch, control: .path),
          .init(id: .executable, label: "可执行程序", group: .launch, control: .text),
          .init(
            id: .arguments, label: "启动参数", group: .launch, control: .stringList,
            required: false, sensitivity: .sensitive,
            help: "每项是一个原样参数，不解析 Shell 命令。"),
          .init(id: .logFile, label: "日志文件", group: .launch, control: .path),
          .init(
            id: .unsetEnvironment, label: "移除环境变量", group: .environment,
            control: .stringList, required: false),
          .init(
            id: .environment, label: "环境变量", group: .environment,
            control: .keyValueList, required: false, sensitivity: .sensitive),
          .init(
            id: .expectedPorts, label: "预期端口", group: .health, control: .ports,
            required: false),
          .init(id: .healthURL, label: "本机检查地址", group: .health, control: .loopbackURL),
          .init(
            id: .healthStatusRanges, label: "允许的 HTTP 状态范围", group: .health,
            control: .stringList, help: "例如 200-399；每项为一个闭区间。"),
          .init(
            id: .startupTimeoutSeconds, label: "启动等待（秒）", group: .health,
            control: .integer(range: 1...600)),
          .init(
            id: .probeIntervalSeconds, label: "检查间隔（秒）", group: .health,
            control: .integer(range: 1...60)),
          .init(
            id: .requireManagedOwnershipForStop, label: "停止前验证所有权", group: .safety,
            control: .toggle, readOnly: true),
          .init(
            id: .rejectExternalPortOccupant, label: "拒绝占用外部进程端口", group: .safety,
            control: .toggle, readOnly: true),
        ])
    }
  }

  public static func forService(_ service: ServiceDefinition) -> Self {
    let base = forKind(service.kind)
    guard case .tmuxProcess(let configuration) = service.config,
      ServiceCatalogRecipes.hasDshArguments(
        executable: configuration.executable, arguments: configuration.arguments)
    else { return base }
    var fields = base.fields
    let position = fields.firstIndex(where: { $0.id == .arguments }) ?? fields.count
    fields.insert(
      .init(
        id: .skipBuild, label: "跳过构建", group: .launch, control: .toggle,
        help: "修改源码后关闭；此开关只调整 --skip-build 参数。"), at: position)
    return Self(kind: base.kind, title: base.title, symbolName: base.symbolName, fields: fields)
  }
}
