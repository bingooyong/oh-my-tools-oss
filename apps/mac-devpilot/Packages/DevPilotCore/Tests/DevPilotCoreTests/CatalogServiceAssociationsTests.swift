import Foundation
import Testing

@testable import DevPilotCore

private func catalogAssociationIdentity(_ pid: Int32) -> ProcessIdentity {
  ProcessIdentity(
    pid: pid, uid: 501, startedAt: Date(timeIntervalSince1970: 1_700_000_000),
    executableURL: URL(fileURLWithPath: "/synthetic/bin/node"),
    workingDirectoryURL: URL(fileURLWithPath: "/synthetic/project"))
}

private func catalogAssociationSocket(_ pid: Int32, port: UInt16 = 45123) -> PortSocketObservation {
  PortSocketObservation(
    pid: pid, uid: 501, processName: "node", fileDescriptor: "3", address: "127.0.0.1",
    port: port, family: .ipv4, identity: catalogAssociationIdentity(pid))
}

private func catalogAssociationSnapshot(_ pids: [Int32], stale: Bool = false) -> PortScanSnapshot {
  PortScanSnapshot(
    result: ListenerScanResult(
      scope: .allVisible, observedAt: Date(), elapsed: .zero,
      sockets: pids.map { catalogAssociationSocket($0) }, status: .ready),
    generation: 9, isStale: stale)
}

private struct CatalogBaseAssociations: KnownServiceResolving {
  var dshPIDs: Set<Int32> = []
  var wrongSnapshot = false

  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    let proof: DshVerifiedAssociation? =
      dshPIDs.isEmpty
      ? nil
      : DshVerifiedAssociation(
        sessionName: "synthetic-dsh", workingDirectory: URL(fileURLWithPath: "/synthetic/project"),
        sockets: Set(dshPIDs.map { catalogAssociationSocket($0) }),
        signature: "synthetic-dsh-proof",
        affectedPIDs: dshPIDs,
        affectedIdentities: Dictionary(
          uniqueKeysWithValues: dshPIDs.map { ($0, catalogAssociationIdentity($0)) }))
    return ServiceAssociationResult(
      snapshotID: wrongSnapshot ? UUID() : snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: "base-signature",
      associations: Dictionary(
        uniqueKeysWithValues: Set(snapshot.result.sockets.map(\.pid)).map { pid in
          (
            pid,
            PortServiceAssociation(
              pid: pid, kind: dshPIDs.contains(pid) ? .externalDshVerified : .unassociated,
              serviceID: dshPIDs.contains(pid) ? "dsh" : nil, signature: "base-\(pid)")
          )
        }), isComplete: true, verifiedDsh: proof)
  }
}

private actor CatalogAssociationConfiguration {
  private let first: ConfigSnapshot?
  private let next: ConfigSnapshot?
  private var reads = 0

  init(first: ConfigSnapshot?, next: ConfigSnapshot?) {
    self.first = first
    self.next = next
  }

  func read() -> ConfigSnapshot? {
    defer { reads += 1 }
    return reads == 0 ? first : next
  }
}

@Suite("Catalog Ports managed-service protection")
struct CatalogServiceAssociationsTests {
  private func configuration(name: String = "Synthetic", disabled: Bool = false) throws
    -> ConfigSnapshot
  {
    let service = ServiceDefinition(
      id: "ordinary", name: name, enabled: !disabled, config: .colima(.init(profile: "synthetic")))
    return try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: [service]))
  }

  private func footprint(serviceID: String = "removed.service", pids: [Int32] = [51, 52])
    -> ManagedServiceFootprint
  {
    ManagedServiceFootprint(
      serviceID: serviceID, root: catalogAssociationIdentity(pids[0]),
      processes: pids.map(catalogAssociationIdentity),
      sockets: pids.map { catalogAssociationSocket($0) })
  }

  @Test func removedAndDisabledManagedMembersStayProtectedOnEveryPort() async throws {
    for disabled in [false, true] {
      let current = try configuration(disabled: disabled)
      let ownership = footprint()
      let resolver = CatalogServiceAssociations(
        base: CatalogBaseAssociations(), protectedFootprints: { [ownership] },
        configuration: { current })
      let snapshot = catalogAssociationSnapshot([51, 52, 70])
      let result = await resolver.resolve(snapshot: snapshot, configuration: nil)
      #expect(result.isComplete)
      #expect(result.association(for: 51)?.kind == .protectedCandidate)
      #expect(result.association(for: 52)?.kind == .protectedCandidate)
      #expect(result.association(for: 52)?.serviceID == "removed.service")
      #expect(result.association(for: 70)?.kind == .unassociated)
      #expect(result.verifiedDsh == nil)
      #expect(result.snapshotID == snapshot.snapshotID)
    }
  }

  @Test func explicitEmptyInventoryAllowsUnrelatedPortsWithoutGrantingAServiceRoute() async throws {
    let current = try configuration()
    let resolver = CatalogServiceAssociations(
      base: CatalogBaseAssociations(), protectedFootprints: { [] }, configuration: { current })
    let result = await resolver.resolve(
      snapshot: catalogAssociationSnapshot([70]), configuration: nil)
    #expect(result.isComplete)
    #expect(result.association(for: 70)?.kind == .unassociated)
  }

  @Test func unknownOwnershipProtectsOrdinaryTargetsAndPreservesVerifiedDshRoute() async throws {
    let current = try configuration()
    let resolver = CatalogServiceAssociations(
      base: CatalogBaseAssociations(dshPIDs: [80]),
      protectedFootprints: { throw ManagedServiceError.unsafeStorage }, configuration: { current })
    let result = await resolver.resolve(
      snapshot: catalogAssociationSnapshot([70, 80]), configuration: nil)
    #expect(result.isComplete)
    #expect(result.association(for: 70)?.kind == .protectedCandidate)
    #expect(result.association(for: 80)?.kind == .externalDshVerified)
    #expect(result.verifiedDsh?.affectedPIDs == [80])
  }

  @Test func malformedFootprintCannotBeTreatedAsManagedAbsence() async throws {
    let current = try configuration()
    let malformed = ManagedServiceFootprint(
      serviceID: "synthetic", root: catalogAssociationIdentity(51), processes: [], sockets: [])
    let resolver = CatalogServiceAssociations(
      base: CatalogBaseAssociations(), protectedFootprints: { [malformed] },
      configuration: { current })
    let result = await resolver.resolve(
      snapshot: catalogAssociationSnapshot([51, 70]), configuration: nil)
    #expect(result.associations.values.allSatisfy { $0.kind == .protectedCandidate })
  }

  @Test func missingOrChangedConfigurationRevokesAllRoutesIncludingDsh() async throws {
    let initial = try configuration()
    let changed = try configuration(name: "Changed")
    for (first, next) in [(nil, initial), (initial, nil), (initial, changed)]
      as [(ConfigSnapshot?, ConfigSnapshot?)]
    {
      let configuration = CatalogAssociationConfiguration(first: first, next: next)
      let resolver = CatalogServiceAssociations(
        base: CatalogBaseAssociations(dshPIDs: [80]), protectedFootprints: { [] },
        configuration: { await configuration.read() })
      let result = await resolver.resolve(
        snapshot: catalogAssociationSnapshot([70, 80]), configuration: nil)
      #expect(!result.isComplete)
      #expect(result.associations.values.allSatisfy { $0.kind == .protectedCandidate })
      #expect(result.verifiedDsh == nil)
    }
  }

  @Test func staleScanAndMismatchedBaseSnapshotNeverAllowTermination() async throws {
    let current = try configuration()
    for mismatch in [false, true] {
      let resolver = CatalogServiceAssociations(
        base: CatalogBaseAssociations(wrongSnapshot: mismatch),
        protectedFootprints: { [] }, configuration: { current })
      let result = await resolver.resolve(
        snapshot: catalogAssociationSnapshot([70], stale: !mismatch), configuration: nil)
      #expect(!result.isComplete)
      #expect(result.association(for: 70)?.protectionReason == .incompleteScan)
    }
  }

  @Test func conflictingManagedAndDshFootprintsCannotGrantEitherStopRoute() async throws {
    let current = try configuration()
    let managed = footprint(pids: [51, 80])
    let resolver = CatalogServiceAssociations(
      base: CatalogBaseAssociations(dshPIDs: [80, 81]),
      protectedFootprints: { [managed] }, configuration: { current })
    let result = await resolver.resolve(
      snapshot: catalogAssociationSnapshot([80, 81]), configuration: nil)
    #expect(result.associations.values.allSatisfy { $0.kind == .protectedCandidate })
    #expect(result.verifiedDsh == nil)
  }

  @Test func configurationDigestParticipatesInConfirmationSignature() async throws {
    let first = try configuration()
    let second = try configuration(name: "Changed")
    let one = CatalogServiceAssociations(
      base: CatalogBaseAssociations(), protectedFootprints: { [] }, configuration: { first })
    let two = CatalogServiceAssociations(
      base: CatalogBaseAssociations(), protectedFootprints: { [] }, configuration: { second })
    let snapshot = catalogAssociationSnapshot([70])
    let before = await one.resolve(snapshot: snapshot, configuration: nil)
    let after = await two.resolve(snapshot: snapshot, configuration: nil)
    #expect(before.configurationSignature != after.configurationSignature)
    #expect(before.association(for: 70)?.signature != after.association(for: 70)?.signature)
  }
}
