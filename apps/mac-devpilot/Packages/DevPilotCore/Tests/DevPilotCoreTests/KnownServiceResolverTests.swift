import Foundation
import Testing

@testable import DevPilotCore

private func associationSocket(
  pid: Int32 = 42, port: UInt16 = 43129, name: String = "node", uid: UInt32 = 501,
  descriptor: String = "3", identity: ProcessIdentity? = nil
) -> PortSocketObservation {
  PortSocketObservation(
    pid: pid, uid: uid, processName: name, fileDescriptor: descriptor,
    address: "127.0.0.1", port: port, family: .ipv4, identity: identity)
}

private func associationIdentity(pid: Int32, seconds: TimeInterval = 1_700_000_000)
  -> ProcessIdentity
{
  ProcessIdentity(
    pid: pid, uid: 501, startedAt: Date(timeIntervalSince1970: seconds),
    executableURL: URL(fileURLWithPath: "/synthetic/bin/node"))
}

private func associationSnapshot(
  _ sockets: [PortSocketObservation], scope: PortScanScope = .allVisible,
  status: ListenerScanStatus = .ready, stale: Bool = false
) -> PortScanSnapshot {
  PortScanSnapshot(
    result: ListenerScanResult(
      scope: scope, observedAt: Date(), elapsed: .zero, sockets: sockets, status: status),
    generation: 7, isStale: stale)
}

private actor AssociationVerifier: DshAssociationVerifying {
  let sockets: Set<PortSocketObservation>
  let failure: DshLifecycleError?
  let signature: String
  let affectedPIDs: Set<Int32>
  private(set) var calls = 0

  init(
    sockets: Set<PortSocketObservation> = [associationSocket()],
    failure: DshLifecycleError? = nil, signature: String = "exact-native-session-proof",
    affectedPIDs: Set<Int32>? = nil
  ) {
    self.sockets = sockets
    self.failure = failure
    self.signature = signature
    self.affectedPIDs = affectedPIDs ?? Set(sockets.map(\.pid))
  }

  func verifyAssociation(configuration: DshLaunchConfiguration) async throws
    -> DshVerifiedAssociation
  {
    calls += 1
    if let failure { throw failure }
    return DshVerifiedAssociation(
      sessionName: "fixture", workingDirectory: configuration.workingDirectory,
      sockets: sockets, signature: signature, affectedPIDs: affectedPIDs,
      affectedIdentities: Dictionary(
        uniqueKeysWithValues: affectedPIDs.map { ($0, associationIdentity(pid: $0)) }))
  }
}

@Suite("Known service port routes")
struct KnownServiceResolverTests {
  private let configuration = try! DshLaunchConfiguration(workingDirectory: "/tmp/ports-fixture")

  @Test func samePortAndNameDoNotProveAssociation() async {
    let verifier = AssociationVerifier(failure: .unsafeSession)
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let result = await resolver.resolve(
      snapshot: associationSnapshot([associationSocket()]), configuration: configuration)
    #expect(result.isComplete)
    #expect(result.association(for: 42)?.kind == .protectedCandidate)
    #expect(result.association(for: 42)?.protectionReason == .knownServiceUnverified)
    #expect(await verifier.calls == 1)
  }

  @Test func exactFreshProofLabelsExternalAndPreservesTargetScope() async {
    let verifier = AssociationVerifier()
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let snapshot = associationSnapshot(
      [
        associationSocket(), associationSocket(port: 43130, descriptor: "4"),
      ], scope: .process(42))
    let result = await resolver.resolve(snapshot: snapshot, configuration: configuration)
    #expect(result.isComplete)
    #expect(result.snapshotID == snapshot.snapshotID)
    #expect(result.generation == 7)
    #expect(result.association(for: 42)?.kind == .externalDshVerified)
    #expect(result.association(for: 42)?.serviceID == "dsh")
    #expect(result.association(for: 42)?.displayName == "dsh · 外部核验")
    #expect(result.association(for: 42)?.signature.count == 64)
    #expect(result.verifiedDsh?.affectedPIDs == [42])
    #expect(snapshot.result.sockets.count == 2)
  }

  @Test func secondaryPortScopeKeepsTheVerifiedListenerOnTheServiceRoute() async {
    let verifier = AssociationVerifier()
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let result = await resolver.resolve(
      snapshot: associationSnapshot(
        [associationSocket(port: 43130, descriptor: "4")], scope: .port(43130)),
      configuration: configuration)
    #expect(result.isComplete)
    #expect(result.association(for: 42)?.kind == .externalDshVerified)
    #expect(result.verifiedDsh?.affectedPIDs == [42])
    #expect(result.verifiedDsh?.sockets == [associationSocket()])
    #expect(await verifier.calls == 1)
  }

  @Test func foregroundSiblingOnAnotherPortCannotFallThroughToGenericTermination() async {
    let verifier = AssociationVerifier(affectedPIDs: [20, 42, 72])
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let sibling = associationSocket(pid: 72, port: 43130)
    for snapshot in [
      associationSnapshot([sibling], scope: .process(72)),
      associationSnapshot([associationSocket(), sibling]),
    ] {
      let result = await resolver.resolve(snapshot: snapshot, configuration: configuration)
      #expect(result.isComplete)
      #expect(result.association(for: 72)?.kind == .externalDshVerified)
      #expect(result.association(for: 72)?.serviceID == "dsh")
      #expect(result.verifiedDsh?.affectedPIDs == [20, 42, 72])
      #expect(result.verifiedDsh?.affectedIdentities[72] == associationIdentity(pid: 72))
    }
    #expect(await verifier.calls == 2)
  }

  @Test func siblingUIDAndOptionalIdentityMismatchStayProtected() async {
    let resolver = KnownServiceResolver(
      dsh: AssociationVerifier(affectedPIDs: [20, 42, 72]), port: 43129)
    for sibling in [
      associationSocket(pid: 72, port: 43130, uid: 502),
      associationSocket(
        pid: 72, port: 43130, identity: associationIdentity(pid: 72, seconds: 1_700_000_001)),
    ] {
      let result = await resolver.resolve(
        snapshot: associationSnapshot([sibling], scope: .process(72)),
        configuration: configuration)
      #expect(result.association(for: 72)?.kind == .protectedCandidate)
      #expect(result.association(for: 72)?.serviceID == "dsh")
    }
  }

  @Test func failedVerificationDoesNotProtectEveryUnrelatedNodeProcess() async {
    let verifier = AssociationVerifier(failure: .unsafeSession)
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let result = await resolver.resolve(
      snapshot: associationSnapshot(
        [associationSocket(pid: 72, port: 43130)], scope: .process(72)),
      configuration: configuration)
    #expect(result.isComplete)
    #expect(result.association(for: 72)?.kind == .unassociated)
    #expect(result.verifiedDsh == nil)
    #expect(await verifier.calls == 1)
  }

  @Test func invalidVerifiedFootprintCannotGrantAServiceRoute() async {
    let verifier = AssociationVerifier(affectedPIDs: [20])
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let result = await resolver.resolve(
      snapshot: associationSnapshot([associationSocket()]), configuration: configuration)
    #expect(result.association(for: 42)?.kind == .protectedCandidate)
    #expect(result.verifiedDsh == nil)
  }

  @Test func unverifiedKnownCandidateNeverFallsBackToGenericTermination() async {
    let verifier = AssociationVerifier()
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let result = await resolver.resolve(
      snapshot: associationSnapshot([associationSocket(port: 43130, name: "dsh-worker")]),
      configuration: configuration)
    #expect(result.association(for: 42)?.kind == .protectedCandidate)
    #expect(result.association(for: 42)?.serviceID == "dsh")
  }

  @Test func mismatchInUIDDescriptorOrPIDRemainsProtected() async {
    let resolver = KnownServiceResolver(dsh: AssociationVerifier(), port: 43129)
    for socket in [
      associationSocket(uid: 502), associationSocket(descriptor: "9"), associationSocket(pid: 72),
    ] {
      let result = await resolver.resolve(
        snapshot: associationSnapshot([socket]), configuration: configuration)
      #expect(result.association(for: socket.pid)?.kind == .protectedCandidate)
    }
  }

  @Test func busyAndInvalidConfigurationKeepServiceProtected() async {
    let verifier = AssociationVerifier(failure: .busy)
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let snapshot = associationSnapshot([associationSocket()])
    let busy = await resolver.resolve(snapshot: snapshot, configuration: configuration)
    #expect(busy.association(for: 42)?.protectionReason == .serviceBusy)
    let invalid = await resolver.resolve(snapshot: snapshot, configuration: nil)
    #expect(invalid.association(for: 42)?.protectionReason == .invalidConfiguration)
    #expect(await verifier.calls == 1)
  }

  @Test func containerProxyNamesOnlyRestrictAndNeverCallServiceVerifier() async {
    let verifier = AssociationVerifier()
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    for name in [
      "com.docker.backend", "vpnkit", "gvproxy", "qemu-system-aarch64", "colima", "vfkit",
    ] {
      let result = await resolver.resolve(
        snapshot: associationSnapshot([associationSocket(name: name)]), configuration: configuration
      )
      #expect(result.association(for: 42)?.kind == .protectedCandidate)
      #expect(result.association(for: 42)?.protectionReason == .containerProxy)
    }
    #expect(await verifier.calls == 0)
  }

  @Test func partialStaleAndScopeMismatchFailClosedWithoutVerification() async {
    let verifier = AssociationVerifier()
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    for snapshot in [
      associationSnapshot([associationSocket()], status: .partial),
      associationSnapshot([associationSocket()], stale: true),
      associationSnapshot([associationSocket()], scope: .process(72)),
      associationSnapshot([associationSocket()], scope: .port(12345)),
    ] {
      let result = await resolver.resolve(snapshot: snapshot, configuration: configuration)
      #expect(!result.isComplete)
      #expect(result.association(for: 42)?.kind == .protectedCandidate)
      #expect(result.association(for: 42)?.protectionReason == .incompleteScan)
    }
    #expect(await verifier.calls == 0)
  }

  @Test func unrelatedTargetNeedsNoDshQueryEvenWhenDshConfigurationIsInvalid() async {
    let verifier = AssociationVerifier(failure: .unsafeSession)
    let resolver = KnownServiceResolver(dsh: verifier, port: 43129)
    let result = await resolver.resolve(
      snapshot: associationSnapshot([associationSocket(port: 43130)], scope: .process(42)),
      configuration: nil)
    #expect(result.isComplete)
    #expect(result.association(for: 42)?.kind == .unassociated)
    #expect(result.association(for: 42)?.serviceID == nil)
    #expect(await verifier.calls == 0)
  }

  @Test func signaturesAreStableAndChangeWithConfigurationOrVerifiedIdentity() async throws {
    let resolver = KnownServiceResolver(dsh: AssociationVerifier(), port: 43129)
    let snapshot = associationSnapshot([associationSocket()])
    let first = await resolver.resolve(snapshot: snapshot, configuration: configuration)
    let same = await resolver.resolve(snapshot: snapshot, configuration: configuration)
    #expect(first == same)
    let changedConfiguration = try DshLaunchConfiguration(
      workingDirectory: configuration.workingDirectory.path, skipBuild: false)
    let changed = await resolver.resolve(snapshot: snapshot, configuration: changedConfiguration)
    #expect(first.configurationSignature != changed.configurationSignature)
    #expect(first.association(for: 42)?.signature != changed.association(for: 42)?.signature)
    let newIdentity = await KnownServiceResolver(
      dsh: AssociationVerifier(signature: "new-native-birth"), port: 43129
    )
    .resolve(snapshot: snapshot, configuration: configuration)
    #expect(first.association(for: 42)?.signature != newIdentity.association(for: 42)?.signature)
  }
}
