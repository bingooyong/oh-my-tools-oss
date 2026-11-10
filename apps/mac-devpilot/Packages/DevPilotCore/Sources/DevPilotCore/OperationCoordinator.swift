import Foundation

public struct OperationHandle: Sendable {
  public let record: OperationRecord
  fileprivate let task: Task<OperationResult, Never>
  public func result() async -> OperationResult { await task.value }
}

public enum OperationSubmission: Sendable {
  case accepted(OperationHandle)
  case joined(OperationHandle)
  case busy(OperationRecord)
  case rejected(DomainError)

  public var handle: OperationHandle? {
    switch self {
    case .accepted(let handle), .joined(let handle): handle
    case .busy, .rejected: nil
    }
  }
}

public actor OperationCoordinator {
  private let clock: any DomainClock
  private var active: [String: OperationHandle] = [:]

  public init(clock: any DomainClock = SystemDomainClock()) { self.clock = clock }

  public func activeOperation(for serviceID: String) -> OperationRecord? {
    active[serviceID]?.record
  }

  public func submit(
    serviceID: String, action: ServiceAction, configDigest: ConfigurationDigest,
    execute: @escaping @Sendable (UUID) async -> OperationOutcome
  ) -> OperationSubmission {
    guard [.start, .stop, .restart].contains(action) else { return .rejected(.unsupportedAction) }
    guard !serviceID.isEmpty else { return .rejected(.invalidRequest) }
    if let handle = active[serviceID] {
      return handle.record.action == action && handle.record.configDigest == configDigest
        ? .joined(handle) : .busy(handle.record)
    }
    let record = OperationRecord(
      id: UUID(), serviceID: serviceID, action: action, configDigest: configDigest,
      requestedAt: clock.now())
    let task = Task {
      let outcome = await execute(record.id)
      let result = OperationResult(operation: record, outcome: outcome, finishedAt: clock.now())
      if active[serviceID]?.record.id == record.id { active[serviceID] = nil }
      return result
    }
    let handle = OperationHandle(record: record, task: task)
    active[serviceID] = handle
    return .accepted(handle)
  }
}
