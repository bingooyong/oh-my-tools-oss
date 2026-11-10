import Foundation

public enum StateReducer {
  public static func reduce(
    kind: ServiceKind, evidence: ProbeEvidence, phase: LifecyclePhase = .idle, now: Date
  ) -> ProbeResult {
    func result(_ status: ServiceStatus, _ error: DomainError? = nil) -> ProbeResult {
      ProbeResult(status: status, evidence: evidence, checkedAt: now, error: error)
    }
    switch evidence.tool {
    case .value(.missing): return result(.notInstalled, .missingTool)
    case .unavailable(let error): return result(.unknown, error)
    case .value(.available): break
    }
    if kind == .colima {
      switch evidence.colima {
      case .unavailable(let error): return result(.unknown, error)
      case .value(let state):
        switch state {
        case .running: return result(.running)
        case .stopped: return result(.stopped)
        case .starting: return result(.starting)
        case .stopping: return result(.stopping)
        case .broken: return result(.broken)
        }
      }
    }

    // Query failures never turn into an inferred absence, even during start/stop.
    if let error = [
      evidence.session.error, evidence.ownership.error, evidence.listener.error,
      evidence.health.error,
    ]
    .compactMap({ $0 }).first {
      return result(.unknown, error)
    }
    guard case .value(let session) = evidence.session,
      case .value(let listener) = evidence.listener,
      case .value(let health) = evidence.health
    else { return result(.unknown, .notObserved) }
    if case .value(.conflicting) = evidence.ownership {
      return result(.unknown, .contradictoryEvidence)
    }
    if session {
      if case .value(.external) = evidence.ownership { return result(.external) }
      if listener == .external { return result(.portConflict) }
      if listener == .unverified { return result(.external) }
      guard case .value(.managed) = evidence.ownership else {
        return result(.unknown, .ownershipMismatch)
      }
      if listener == .absent && health == .healthy {
        return result(.unknown, .contradictoryEvidence)
      }
      if phase == .stopping { return result(.stopping) }
      if listener == .managed {
        switch health {
        case .healthy: return result(.running)
        case .unhealthy: return result(.unhealthy)
        case .notChecked: return result(.unknown, .notObserved)
        }
      }
      if case .starting(let deadline) = phase {
        return now < deadline ? result(.starting) : result(.failed, .timedOut)
      }
      return result(.unhealthy)
    }
    switch listener {
    case .external, .unverified: return result(.external)
    case .managed: return result(.unknown, .contradictoryEvidence)
    case .absent:
      return health == .healthy ? result(.unknown, .contradictoryEvidence) : result(.stopped)
    }
  }
}

/// Startup/reload has only a probe capability. Cached operation records cannot be replayed here.
public struct ReadOnlyReconciler: Sendable {
  private let clock: any DomainClock
  public init(clock: any DomainClock = SystemDomainClock()) { self.clock = clock }

  public func reconcile(
    service: ServiceDefinition, probe: @Sendable (ServiceDefinition) async -> ProbeEvidence
  ) async -> ServiceSnapshot {
    let evidence = await probe(service)
    return ServiceSnapshot(
      service: service,
      probe: StateReducer.reduce(kind: service.kind, evidence: evidence, now: clock.now()))
  }
}
