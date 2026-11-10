import Foundation
import Testing

@testable import DevPilotCore

@Suite("Domain state evidence")
struct DomainStateTests {
  let instant = Date(timeIntervalSince1970: 1_800_000_000)

  func evidence(
    session: Observation<Bool> = .value(true),
    ownership: Observation<OwnershipVerdict> = .value(.managed),
    listener: Observation<ListenerState> = .value(.managed),
    health: Observation<HTTPHealthState> = .value(.healthy)
  ) -> ProbeEvidence {
    ProbeEvidence(
      tool: .value(.available), session: session, ownership: ownership,
      listener: listener, health: health)
  }

  @Test func requiresIndependentRunningEvidence() {
    let verified = evidence()
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: verified, now: instant).status == .running)
    let invalid: [ProbeEvidence] = [
      evidence(session: .unavailable(.queryFailed)),
      evidence(ownership: .value(.insufficient)),
      evidence(ownership: .value(.external)),
      evidence(listener: .value(.unverified)),
      evidence(health: .unavailable(.timedOut)),
    ]
    for sample in invalid {
      let result = StateReducer.reduce(kind: .tmuxProcess, evidence: sample, now: instant)
      #expect(result.status != .running)
      #expect(result.evidence == sample)
    }
  }

  @Test func absenceIsStoppedOnlyWhenQueriesSucceed() {
    let absent = evidence(
      session: .value(false), ownership: .value(.stale), listener: .value(.absent),
      health: .value(.notChecked))
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: absent, now: instant).status == .stopped)
    let failed = evidence(
      session: .unavailable(.malformedOutput), listener: .value(.absent),
      health: .value(.notChecked))
    let result = StateReducer.reduce(kind: .tmuxProcess, evidence: failed, now: instant)
    #expect(result.status == .unknown)
    #expect(result.error == .malformedOutput)
    let ownershipFailure = evidence(
      session: .value(false), ownership: .unavailable(.queryFailed), listener: .value(.absent),
      health: .value(.notChecked))
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: ownershipFailure, now: instant).status
        == .unknown)
    let contradiction = evidence(session: .value(false))
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: contradiction, now: instant).status
        == .unknown)
  }

  @Test func externalEvidenceCannotBeAdoptedByHealth() {
    let samples: [(ProbeEvidence, ServiceStatus)] = [
      (evidence(ownership: .value(.external)), .external),
      (evidence(listener: .value(.external)), .portConflict),
      (
        evidence(session: .value(false), ownership: .value(.stale), listener: .value(.external)),
        .external
      ),
      (evidence(listener: .value(.unverified)), .external),
      (evidence(ownership: .value(.conflicting)), .unknown),
    ]
    for (sample, expected) in samples {
      #expect(
        StateReducer.reduce(kind: .tmuxProcess, evidence: sample, now: instant).status == expected)
    }
  }

  @Test func startingDeadlineAndStoppingAreEvidenceBound() {
    let sample = evidence(listener: .value(.absent), health: .value(.notChecked))
    let phase = LifecyclePhase.starting(deadline: instant.addingTimeInterval(90))
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: sample, phase: phase, now: instant).status
        == .starting)
    #expect(
      StateReducer.reduce(
        kind: .tmuxProcess, evidence: sample, phase: phase, now: instant.addingTimeInterval(90)
      )
      .status == .failed)
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: sample, phase: .stopping, now: instant)
        .status == .stopping)
    let timedOut = evidence(health: .unavailable(.timedOut))
    #expect(
      StateReducer.reduce(kind: .tmuxProcess, evidence: timedOut, phase: phase, now: instant).status
        == .unknown)
    #expect(
      StateReducer.reduce(
        kind: .tmuxProcess, evidence: evidence(health: .value(.unhealthy)), now: instant
      ).status
        == .unhealthy)
  }

  @Test func colimaUsesParsedStateAndNeverOperationExit() {
    for state in ColimaState.allCases {
      let sample = ProbeEvidence(tool: .value(.available), colima: .value(state))
      #expect(
        StateReducer.reduce(kind: .colima, evidence: sample, now: instant).status.rawValue
          == state.rawValue)
    }
    let sample = ProbeEvidence(tool: .value(.available), colima: .unavailable(.malformedOutput))
    #expect(StateReducer.reduce(kind: .colima, evidence: sample, now: instant).status == .unknown)
    let missing = ProbeEvidence(tool: .value(.missing))
    #expect(
      StateReducer.reduce(kind: .colima, evidence: missing, now: instant).status == .notInstalled)
  }

  @Test func launchContractRejectsInvalidLifetimeAndRedactsNonce() throws {
    let nonce = Data(repeating: 0x42, count: 32)
    let authorization = try LaunchAuthorization(
      appInstanceID: UUID(), operationID: UUID(), serviceID: "test.web",
      configDigest: ConfigurationDigest(rawValue: "synthetic-digest"),
      issuedAt: instant, expiresAt: instant.addingTimeInterval(30), nonce: nonce)
    #expect(authorization.action == .start)
    #expect(!String(reflecting: authorization).contains(nonce.base64EncodedString()))
    let encoded = try JSONEncoder().encode(authorization)
    #expect(try JSONDecoder().decode(LaunchAuthorization.self, from: encoded) == authorization)
    let altered = Data(
      String(decoding: encoded, as: UTF8.self).replacingOccurrences(
        of: "\"start\"", with: "\"stop\""
      ).utf8)
    #expect(throws: DomainError.invalidRequest) {
      try JSONDecoder().decode(LaunchAuthorization.self, from: altered)
    }
    #expect(throws: DomainError.invalidRequest) {
      try LaunchAuthorization(
        appInstanceID: UUID(), operationID: UUID(), serviceID: "test.web",
        configDigest: ConfigurationDigest(rawValue: "synthetic-digest"),
        issuedAt: instant, expiresAt: instant.addingTimeInterval(31), nonce: nonce)
    }
  }

  @Test func stateMatrixNeverClaimsUnprovenRunningOrStopped() {
    for session in [true, false] {
      for ownership in OwnershipVerdict.allCases {
        for listener in ListenerState.allCases {
          for health in HTTPHealthState.allCases {
            let sample = evidence(
              session: .value(session), ownership: .value(ownership), listener: .value(listener),
              health: .value(health))
            let result = StateReducer.reduce(kind: .tmuxProcess, evidence: sample, now: instant)
            if result.status == .running {
              #expect(
                session && ownership == .managed && listener == .managed && health == .healthy)
            }
            if result.status == .stopped {
              #expect(!session && listener == .absent && health != .healthy)
            }
          }
        }
      }
    }
  }

  @Test func openWebRequiresCurrentVerifiedServiceDefinition() throws {
    func service(url: String) -> ServiceDefinition {
      ServiceDefinition(
        id: "fixture.web", name: "Fixture",
        config: .tmuxProcess(
          .init(
            tmuxSession: "fixture", workingDirectory: "/tmp/fixture", executable: "pnpm",
            arguments: [], unsetEnvironment: [], environment: [:],
            logFile: "/tmp/fixture/output.log",
            expectedPorts: [8000], health: .init(url: url))))
    }
    let original = service(url: "http://127.0.0.1:8000/")
    let snapshot = ServiceSnapshot(
      service: original,
      probe: StateReducer.reduce(kind: .tmuxProcess, evidence: evidence(), now: instant))
    #expect(
      try ManagedWebPolicy.destination(service: original, snapshot: snapshot).host == "127.0.0.1")
    #expect(throws: DomainError.unsupportedAction) {
      try ManagedWebPolicy.destination(
        service: service(url: "http://127.0.0.1:8001/"), snapshot: snapshot)
    }
    #expect(throws: DomainError.unsupportedAction) {
      try ManagedWebPolicy.destination(
        service: original, snapshot: .reconciling(serviceID: original.id))
    }
  }
}
