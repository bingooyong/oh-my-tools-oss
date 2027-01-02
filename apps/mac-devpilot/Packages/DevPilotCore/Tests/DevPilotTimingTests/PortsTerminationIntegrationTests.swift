import Darwin
import Foundation
import Testing

@testable import DevPilotCore

/// Even an incorrect production terminator cannot turn this test's injected
/// capability into a signal for an unowned process, a group, or an escalation.
private final class OwnedTERMSignal: @unchecked Sendable {
  struct Call: Codable, Sendable {
    let pid: Int32
    let number: Int32
    let sent: Bool
  }

  private let lock = NSLock()
  private let owned: OwnedPortFixture.Record
  private let executable: URL
  private var calls: [Call] = []

  init(fixture: OwnedPortFixture) {
    owned = fixture.record
    executable = fixture.executableURL.resolvingSymlinksInPath().standardizedFileURL
  }

  func send(_ pid: Int32, _ number: Int32) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard calls.isEmpty, pid > 1, pid == owned.pid, number == SIGTERM,
      owned.port != 3080, owned.secondPort != 3080,
      let actual = try? NativeProcessMetadataInspector().stamp(for: pid),
      actual.pid == owned.pid,
      actual.realUID == owned.realUID, actual.effectiveUID == owned.effectiveUID,
      actual.realUID == getuid(), actual.effectiveUID == geteuid(),
      actual.startSeconds == owned.startSeconds,
      actual.startMicroseconds == owned.startMicroseconds,
      actual.executableURL == executable
    else {
      calls.append(Call(pid: pid, number: number, sent: false))
      return false
    }
    // This is the only signal in this test file. Exact native identity and owned
    // positive PID are checked synchronously immediately above; no await occurs.
    let sent = Darwin.kill(pid, SIGTERM) == 0
    calls.append(Call(pid: pid, number: number, sent: sent))
    return sent
  }

  func recordedCalls() -> [Call] {
    lock.lock()
    defer { lock.unlock() }
    return calls
  }

  var didSend: Bool { recordedCalls().contains(where: \.sent) }
}

private actor OwnedTerminationAudit: PortAuditRecording {
  private(set) var events: [PortAuditEvent] = []
  func append(_ event: PortAuditEvent) async throws {
    _ = try JSONEncoder().encode(event)
    events.append(event)
  }
}

/// The service classification is intentionally synthetic. The kernel identity,
/// LISTEN scan, actual TERM, and endpoint reoccupation remain real and owned.
private struct OwnedUnassociatedResolver: KnownServiceResolving {
  let pid: Int32
  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    ServiceAssociationResult(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: "owned-term-fixture-config",
      associations: [
        pid: PortServiceAssociation(
          pid: pid, kind: .unassociated, signature: "owned-term-fixture-association")
      ], isComplete: true)
  }
}

/// A CLI test runner can descend from a root-owned login process whose BSD
/// metadata macOS refuses to expose. Keep the real test-process identity, but
/// make that one process an explicit synthetic ancestry root. Production's
/// fail-closed ancestor policy is unchanged and covered by the pure safety suite.
/// All target stamps, listener scans, and the final signal capability remain real.
private struct OwnedTerminationInspector: NativeProcessMetadataInspecting {
  private let native = NativeProcessMetadataInspector()
  private let testProcessID = ProcessInfo.processInfo.processIdentifier

  func stamp(for pid: Int32) throws -> NativeIdentityStamp {
    try native.stamp(for: pid)
  }

  func metadata(for pid: Int32) throws -> NativeProcessMetadata {
    guard pid == testProcessID else { throw ProcessDetailsIssue.unavailable }
    return NativeProcessMetadata(
      stamp: try native.stamp(for: pid), parentPID: 1,
      workingDirectoryURL: nil, workingDirectoryIssue: .workingDirectoryUnavailable)
  }
}

/// No query can widen to the host inventory: the only permitted scopes are the
/// target PID and the two dynamically allocated ports owned when the test began.
private actor OwnedTerminationInventory: PortInventoryProviding {
  private let target: OwnedPortFixture
  private let scanner: LsofListenerScanner
  private let signal: OwnedTERMSignal
  private let startsReplacement: Bool
  private var generation: UInt64 = 0
  private var replacementAttempted = false
  private(set) var replacement: OwnedPortFixture?
  private(set) var scopes: [String] = []

  init(target: OwnedPortFixture, signal: OwnedTERMSignal, startsReplacement: Bool) throws {
    self.target = target
    self.signal = signal
    self.startsReplacement = startsReplacement
    let lsof = URL(fileURLWithPath: "/usr/sbin/lsof")
    let executor = ProcessExecutor(
      policy: try CommandPolicy(allowedExecutableURLs: [lsof]),
      baseEnvironment: ["PATH": "/usr/bin:/bin:/usr/sbin", "LANG": "C"])
    scanner = try LsofListenerScanner(executor: executor)
  }

  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    await freshSnapshot(scope: scope)
  }

  func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot {
    let permitted: Bool
    switch scope {
    case .process(let pid):
      permitted = pid == target.record.pid
      scopes.append("process:\(pid)")
    case .port(let port):
      permitted = port != 3080 && [target.record.port, target.record.secondPort].contains(port)
      scopes.append("port:\(port)")
    case .allVisible:
      permitted = false
      scopes.append("forbidden-all-visible")
    }
    guard permitted else {
      Issue.record("Termination integration attempted to scan outside its owned PID/ports")
      return failedSnapshot(scope)
    }
    if startsReplacement && signal.didSend && !replacementAttempted {
      replacementAttempted = true
      do {
        // Wait for the owned target's normal TERM exit before asking the owned
        // replacement to bind its original port. Never race-bind or clear a port.
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await target.isRunning {
          guard .now < deadline else { throw ProcessExecutionError.launchFailed }
          try await Task.sleep(for: .milliseconds(10))
        }
        replacement = try await OwnedPortFixture.launch(
          port: target.record.port, lifetimeMilliseconds: 30_000)
      } catch {
        Issue.record("Owned replacement could not become ready")
        return failedSnapshot(scope)
      }
    }
    let result = await scanner.scan(scope: scope)
    generation += 1
    return PortScanSnapshot(result: result, generation: generation)
  }

  func finishReplacement() async {
    if let replacement { await replacement.finish() }
  }

  private func failedSnapshot(_ scope: PortScanScope) -> PortScanSnapshot {
    generation += 1
    return PortScanSnapshot(
      result: ListenerScanResult(
        scope: scope, observedAt: Date(), elapsed: .zero, sockets: [],
        status: .failed, issues: [.queryFailed]), generation: generation)
  }
}

private struct OwnedTerminationEvidence: Codable {
  let scenario: String
  let target: OwnedPortFixture.Record
  let sibling: OwnedPortFixture.Record
  let replacement: OwnedPortFixture.Record?
  let calls: [OwnedTERMSignal.Call]
  let reason: String
  let outcome: String
  let didAct: Bool
  let siblingIdentityUnchanged: Bool
  let targetRunningAfterAction: Bool
  let replacementRunningAfterAction: Bool
  let auditStages: [String]
  let scanScopes: [String]
  let ancestryEvidence: String
  let cleanup: String
  let allOwnedHelpersExited: Bool
}

@Suite("Ports owned TERM integration", .serialized, .timeLimit(.minutes(1)))
struct PortsTerminationIntegrationTests {
  @Test func oneTERMExitsOwnedTargetAndPreservesSibling() async throws {
    let evidence = try await run(scenario: "normal")
    #expect(evidence.didAct && evidence.reason == "targetExited")
    #expect(!evidence.targetRunningAfterAction)
    #expect(evidence.siblingIdentityUnchanged)
    #expect(evidence.calls.count == 1 && evidence.calls.first?.sent == true)
    #expect(evidence.calls.first?.number == SIGTERM)
    #expect(evidence.allOwnedHelpersExited)
  }

  @Test func ignoredTERMLeavesOwnedTargetRunningWithoutEscalation() async throws {
    let evidence = try await run(scenario: "ignores-term")
    #expect(evidence.didAct && evidence.reason == "stillRunning")
    #expect(evidence.scanScopes.contains("port:\(evidence.target.port)"))
    #expect(evidence.scanScopes.contains("port:\(evidence.target.secondPort)"))
    #expect(evidence.targetRunningAfterAction && evidence.siblingIdentityUnchanged)
    #expect(evidence.calls.count == 1 && evidence.calls.first?.number == SIGTERM)
    #expect(evidence.calls.first?.sent == true)
    #expect(evidence.allOwnedHelpersExited)
  }

  @Test func newOwnedPIDOnOriginalEndpointIsReportedReoccupied() async throws {
    let evidence = try await run(scenario: "reoccupied")
    let replacement = try #require(evidence.replacement)
    #expect(replacement.pid != evidence.target.pid)
    #expect(replacement.port == evidence.target.port)
    #expect(evidence.didAct && evidence.reason == "reoccupied")
    #expect(!evidence.targetRunningAfterAction && evidence.replacementRunningAfterAction)
    #expect(evidence.siblingIdentityUnchanged)
    #expect(evidence.calls.count == 1 && evidence.calls.first?.pid == evidence.target.pid)
    #expect(evidence.calls.first?.number == SIGTERM && evidence.calls.first?.sent == true)
    #expect(evidence.allOwnedHelpersExited)
  }

  private func run(scenario: String) async throws -> OwnedTerminationEvidence {
    let ignoresTerm = scenario == "ignores-term"
    let target = try await OwnedPortFixture.launch(
      ignoresTerm: ignoresTerm, lifetimeMilliseconds: 30_000)
    var sibling: OwnedPortFixture?
    var inventory: OwnedTerminationInventory?
    do {
      let other = try await OwnedPortFixture.launch(lifetimeMilliseconds: 30_000)
      sibling = other
      let native = NativeProcessMetadataInspector()
      let targetBefore = try native.stamp(for: target.record.pid)
      let siblingBefore = try native.stamp(for: other.record.pid)
      try requireOwned(targetBefore, fixture: target)
      try requireOwned(siblingBefore, fixture: other)
      let signal = OwnedTERMSignal(fixture: target)
      let scans = try OwnedTerminationInventory(
        target: target, signal: signal, startsReplacement: scenario == "reoccupied")
      inventory = scans
      let audit = OwnedTerminationAudit()
      var settings = PortsPreferences()
      settings.enableTermination = true
      let policy = PortsPolicySnapshot(settings: settings, revision: "owned-test", isValid: true)
      let terminator = SafeProcessTerminator(
        inventory: scans, associations: OwnedUnassociatedResolver(pid: target.record.pid),
        audit: audit, policy: { policy }, inspector: OwnedTerminationInspector(),
        signal: { signal.send($0, $1) },
        gracePeriod: ignoresTerm ? .seconds(2) : .seconds(5), pollInterval: .seconds(1),
        // The ignored-TERM fixture needs one complete, real scan of both endpoints
        // followed by expiry. A partial second scan at the deadline is unverified.
        // SafeProcessTerminatorTests separately exercises repeated grace polling.
        sleep: { interval in try await Task.sleep(for: ignoresTerm ? .seconds(2) : interval) })
      let confirmation = try await terminator.prepare(pid: target.record.pid)
      #expect(Set(confirmation.ports) == [target.record.port, target.record.secondPort])
      let result = await terminator.confirm(confirmation)
      #expect(!result.auditWriteFailed)
      #expect(await terminator.confirm(confirmation).reason == .invalidProof)
      let targetRunning = await target.isRunning
      let siblingRunning = await other.isRunning
      let siblingAfter = try native.stamp(for: other.record.pid)
      let siblingUnchanged = siblingRunning && siblingBefore == siblingAfter
      let replacement = await scans.replacement
      let replacementRunning: Bool
      if let replacement {
        replacementRunning = await replacement.isRunning
        try requireOwned(native.stamp(for: replacement.record.pid), fixture: replacement)
      } else {
        replacementRunning = false
      }
      if ignoresTerm {
        #expect(try native.stamp(for: target.record.pid) == targetBefore)
      }
      let stages = await audit.events.map { $0.stage.rawValue }
      #expect(stages == ["intent", "result"])
      await target.finish()
      await other.finish()
      await scans.finishReplacement()
      let targetExited = await !target.isRunning
      let siblingExited = await !other.isRunning
      let replacementExited: Bool
      if let replacement {
        replacementExited = await !replacement.isRunning
      } else {
        replacementExited = true
      }
      let evidence = OwnedTerminationEvidence(
        scenario: scenario, target: target.record, sibling: other.record,
        replacement: replacement?.record, calls: signal.recordedCalls(),
        reason: result.reason.rawValue, outcome: result.outcome.rawValue, didAct: result.didAct,
        siblingIdentityUnchanged: siblingUnchanged,
        targetRunningAfterAction: targetRunning,
        replacementRunningAfterAction: replacementRunning,
        auditStages: stages, scanScopes: await scans.scopes,
        ancestryEvidence:
          "synthetic parent=1 for real test-process stamp; production ancestry policy covered by pure tests",
        cleanup: "private release files; awaited finite owned helper exits; no cleanup signals",
        allOwnedHelpersExited: targetExited && siblingExited && replacementExited)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      print("Ports TERM evidence: " + String(decoding: try encoder.encode(evidence), as: UTF8.self))
      return evidence
    } catch {
      await target.finish()
      if let sibling { await sibling.finish() }
      if let inventory { await inventory.finishReplacement() }
      throw error
    }
  }

  private func requireOwned(_ stamp: NativeIdentityStamp, fixture: OwnedPortFixture) throws {
    let record = fixture.record
    try #require(
      stamp.pid == record.pid && stamp.realUID == record.realUID
        && stamp.effectiveUID == record.effectiveUID
        && stamp.startSeconds == record.startSeconds
        && stamp.startMicroseconds == record.startMicroseconds
        && stamp.executableURL
          == fixture.executableURL.resolvingSymlinksInPath().standardizedFileURL
    )
    try #require(record.port != 3080 && record.secondPort != 3080)
  }
}
