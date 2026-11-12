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

  public init(
    status: ServiceStatus, message: String = "", canStart: Bool = false,
    canStop: Bool = false, checkedAt: Date = Date(), listenerPIDs: [Int32] = [],
    conflictingPorts: [UInt16] = []
  ) {
    self.status = status
    self.message = message
    self.canStart = canStart
    self.canStop = canStop
    self.checkedAt = checkedAt
    self.listenerPIDs = listenerPIDs
    self.conflictingPorts = conflictingPorts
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
