import Foundation

/// Display evidence and capabilities; these never authorize a service operation.
public struct CatalogServiceObservation: Equatable, Sendable {
  public let status: ServiceStatus
  public let message: String
  public let canStart: Bool
  public let canStop: Bool
  public let checkedAt: Date
  public let listenerPIDs: [Int32]
  public let conflictingPorts: [UInt16]
  public let http: LoopbackHTTPObservation?

  public init(
    status: ServiceStatus, message: String = "", canStart: Bool = false,
    canStop: Bool = false, checkedAt: Date = Date(), listenerPIDs: [Int32] = [],
    conflictingPorts: [UInt16] = [], http: LoopbackHTTPObservation? = nil
  ) {
    self.status = status
    self.message = message
    self.canStart = canStart
    self.canStop = canStop
    self.checkedAt = checkedAt
    self.listenerPIDs = listenerPIDs
    self.conflictingPorts = conflictingPorts
    self.http = http
  }

  /// Presentation only: authentication responses never change health or action capabilities.
  public var statusTitle: String {
    if status == .unhealthy, http?.error == nil {
      if http?.statusCode == 401 { return "需要认证" }
      if http?.statusCode == 403 { return "访问受限" }
    }
    return switch status {
    case .running: "运行中"
    case .stopped: "未运行"
    case .starting: "启动中"
    case .stopping: "停止中"
    case .unhealthy: "健康检查异常"
    case .notInstalled: "工具未安装"
    case .external: "外部服务"
    case .portConflict: "端口冲突"
    case .failed, .broken: "运行异常"
    case .reconciling: "检查中"
    case .unknown: "状态未知"
    }
  }

  public var detailMessage: String {
    guard message.isEmpty else { return message }
    guard status == .unhealthy, let http else { return "" }
    if let error = http.error {
      return switch error {
      case .timedOut: "HTTP 健康检查超时。"
      case .cancelled: "HTTP 健康检查已取消。"
      default: "无法完成 HTTP 健康检查。"
      }
    }
    guard let code = http.statusCode else { return "" }
    return switch code {
    case 401: "HTTP 401：服务已响应，需要认证。健康检查不携带浏览器登录凭据。"
    case 403: "HTTP 403：服务已响应，但拒绝当前健康检查的访问。"
    case 405: "HTTP 405：服务不支持 HEAD 健康检查。"
    default: "HTTP \(code)：未通过配置的健康检查。"
    }
  }
}

public struct CatalogStopProposal: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let serviceID: String
  public let message: String
  public let expiresAt: Date

  public init(id: UUID = UUID(), serviceID: String, message: String, expiresAt: Date) {
    self.id = id
    self.serviceID = serviceID
    self.message = message
    self.expiresAt = expiresAt
  }
}

public struct CatalogOperationOutcome: Equatable, Sendable {
  public let succeeded: Bool
  public let message: String

  public init(succeeded: Bool, message: String) {
    self.succeeded = succeeded
    self.message = message
  }
}

/// The UI consumes a single service-ID API. Drivers retain all execution proofs.
public protocol ServiceCatalogControlling: Sendable {
  func updateConfiguration(_ snapshot: ConfigSnapshot?) async
  func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogOperationOutcome
  func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  func stop(_ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot)
    async -> CatalogOperationOutcome
  func cancelStop(_ proposal: CatalogStopProposal) async
}

public struct UnavailableServiceCatalogRuntime: ServiceCatalogControlling {
  public init() {}
  public func updateConfiguration(_ snapshot: ConfigSnapshot?) async {}
  public func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    .init(status: .unknown, message: "服务运行环境不可用")
  }
  public func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogOperationOutcome
  {
    .init(succeeded: false, message: "服务运行环境不可用")
  }
  public func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    throw DomainError.unsupportedAction
  }
  public func stop(
    _ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot
  ) async -> CatalogOperationOutcome {
    .init(succeeded: false, message: "服务运行环境不可用")
  }
  public func cancelStop(_ proposal: CatalogStopProposal) async {}
}
