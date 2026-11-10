import Foundation

public struct ColimaMaintenanceStatus: Equatable, Sendable {
  public let status: ServiceStatus
  public let checkedAt: Date
  public let error: DomainError?

  public init(status: ServiceStatus, checkedAt: Date, error: DomainError? = nil) {
    self.status = status
    self.checkedAt = checkedAt
    self.error = error
  }
}

public protocol ColimaMaintaining: Sendable {
  func refresh() async -> ColimaMaintenanceStatus
  func start() async -> OperationOutcome
  func stop() async -> OperationOutcome
}

extension ColimaMaintaining {
  public func stop() async -> OperationOutcome { .failed(.unsupportedAction) }
}

/// Default-profile maintenance. Construction and refresh never change the VM.
public actor ColimaMaintenance: ColimaMaintaining {
  private let adapter: ColimaAdapter
  private let service: ServiceDefinition
  private let snapshot: ConfigSnapshot
  private let clock: any DomainClock
  private let coordinator: OperationCoordinator

  public init(
    executor: any ProcessExecuting, locator: ToolLocator,
    clock: any DomainClock = SystemDomainClock(), colimaOverride: URL? = nil
  ) throws {
    if let colimaOverride, !PathResolver.isAbsoluteFileURL(colimaOverride) {
      throw ToolLocatorError.invalidOverride
    }
    let service = ServiceDefinition(
      id: "colima", name: "Colima (default)", config: .colima(.init(profile: "colima")))
    self.service = service
    self.snapshot = try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(),
        toolPaths: ToolPaths(colima: colimaOverride?.path ?? "auto"), services: [service]))
    self.adapter = try ColimaAdapter(executor: executor, locator: locator, clock: clock)
    self.clock = clock
    self.coordinator = OperationCoordinator(clock: clock)
  }

  public func refresh() async -> ColimaMaintenanceStatus {
    let evidence = await adapter.probe(
      service: service, context: ServiceContext(snapshot: snapshot))
    let probe = StateReducer.reduce(kind: .colima, evidence: evidence, now: clock.now())
    return ColimaMaintenanceStatus(
      status: probe.status, checkedAt: probe.checkedAt, error: probe.error)
  }

  public func start() async -> OperationOutcome {
    await perform(.start)
  }

  public func stop() async -> OperationOutcome {
    await perform(.stop)
  }

  private func perform(_ action: ServiceAction) async -> OperationOutcome {
    let adapter = adapter
    let service = service
    let snapshot = snapshot
    let clock = clock
    // The preflight is part of the shared operation, so repeated clicks share
    // both the read and the eventual command. Opposing actions cannot overlap.
    let submission = await coordinator.submit(
      serviceID: service.id, action: action, configDigest: snapshot.digest
    ) { operationID in
      let context = ServiceContext(snapshot: snapshot, operationID: operationID)
      let evidence = await adapter.probe(service: service, context: context)
      let probe = StateReducer.reduce(kind: .colima, evidence: evidence, now: clock.now())
      switch (action, probe.status) {
      case (.start, .running), (.stop, .stopped):
        return .succeeded(exitCode: nil)
      case (.start, .stopped), (.stop, .running):
        return await adapter.perform(action, on: service, context: context)
      default:
        return .failed(probe.error ?? .unsupportedAction)
      }
    }
    switch submission {
    case .accepted(let handle), .joined(let handle):
      return await handle.result().outcome
    case .rejected(let error):
      return .failed(error)
    case .busy:
      return .failed(.unsupportedAction)
    }
  }
}
