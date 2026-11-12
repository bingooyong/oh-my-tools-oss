import Foundation

/// Adds every recorded managed service's footprint to the existing Ports protection boundary.
/// This classification only restricts ordinary TERM; it grants no generic service Stop route.
public struct CatalogServiceAssociations: KnownServiceResolving {
  public typealias Footprints = @Sendable () async throws -> [ManagedServiceFootprint]
  public typealias Configuration = @Sendable () async -> ConfigSnapshot?

  private let base: any KnownServiceResolving
  private let protectedFootprints: Footprints
  private let configuration: Configuration

  public init(
    base: any KnownServiceResolving,
    protectedFootprints: @escaping Footprints,
    configuration: @escaping Configuration
  ) {
    self.base = base
    self.protectedFootprints = protectedFootprints
    self.configuration = configuration
  }

  public func resolve(snapshot: PortScanSnapshot, configuration dsh: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    let initial = await configuration()
    let original = await base.resolve(snapshot: snapshot, configuration: dsh)
    let visiblePIDs = Set(snapshot.result.sockets.map(\.pid))
    guard !Task.isCancelled, !snapshot.isStale, snapshot.result.isReady,
      Self.matchesScope(snapshot), original.isComplete,
      original.snapshotID == snapshot.snapshotID, original.generation == snapshot.generation,
      !original.configurationSignature.isEmpty,
      visiblePIDs.allSatisfy({
        original.associations[$0]?.pid == $0
          && original.associations[$0]?.signature.isEmpty == false
      })
    else {
      return Self.denied(snapshot, reason: .incompleteScan)
    }
    guard let initial else { return Self.denied(snapshot, reason: .invalidConfiguration) }
    var footprints: [ManagedServiceFootprint] = []
    var available = true
    do {
      footprints = try await protectedFootprints()
      guard Self.valid(footprints) else { throw ManagedServiceError.identityChanged }
    } catch {
      available = false
      footprints = []
    }
    guard let current = await configuration(), !Task.isCancelled, current.digest == initial.digest
    else {
      return Self.denied(snapshot, reason: .invalidConfiguration)
    }
    let footprintSignature = Self.digest(
      footprints.sorted { $0.serviceID < $1.serviceID }.flatMap { footprint in
        [footprint.serviceID]
          + footprint.processes.sorted { $0.pid < $1.pid }.flatMap {
            [
              String($0.pid), String($0.uid), String($0.startedAt.timeIntervalSince1970),
              $0.executableURL.path, $0.workingDirectoryURL?.path ?? "",
            ]
          }
      })
    let signature = Self.digest([
      original.configurationSignature, current.digest.rawValue,
      available ? footprintSignature : "managed-evidence-unavailable",
    ])
    var memberships: [Int32: Set<String>] = [:]
    for footprint in footprints {
      for process in footprint.processes {
        memberships[process.pid, default: []].insert(footprint.serviceID)
      }
    }
    var associations: [Int32: PortServiceAssociation] = [:]
    var dshConflicted = false
    for pid in visiblePIDs {
      guard let existing = original.associations[pid] else { continue }
      if let services = memberships[pid], !services.isEmpty {
        if existing.kind == .externalDshVerified { dshConflicted = true }
        associations[pid] = Self.protected(
          pid: pid, reason: .knownServiceUnverified,
          signature: Self.digest([signature, existing.signature] + services.sorted()),
          serviceID: services.count == 1 ? services.first : nil)
      } else if !available && existing.kind == .unassociated {
        // Failure cannot establish the absence of an orphaned/disabled managed process.
        associations[pid] = Self.protected(
          pid: pid, reason: .knownServiceUnverified,
          signature: Self.digest([signature, existing.signature]))
      } else {
        // Keep the independently verified dsh route and existing container protection.
        associations[pid] = PortServiceAssociation(
          pid: existing.pid, kind: existing.kind, serviceID: existing.serviceID,
          signature: Self.digest([signature, existing.signature]),
          protectionReason: existing.protectionReason)
      }
    }
    if let proof = original.verifiedDsh,
      !proof.affectedPIDs.isDisjoint(with: Set(memberships.keys))
    {
      dshConflicted = true
    }
    if dshConflicted {
      for (pid, association) in associations where association.kind == .externalDshVerified {
        associations[pid] = Self.protected(
          pid: pid, reason: .knownServiceUnverified, signature: association.signature,
          serviceID: association.serviceID)
      }
    }
    return ServiceAssociationResult(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: signature, associations: associations, isComplete: true,
      verifiedDsh: dshConflicted ? nil : original.verifiedDsh)
  }

  private static func valid(_ footprints: [ManagedServiceFootprint]) -> Bool {
    guard footprints.count <= 1_000,
      Set(footprints.map(\.serviceID)).count == footprints.count,
      footprints.reduce(0, { $0 + $1.processes.count }) <= 16_384
    else { return false }
    return footprints.allSatisfy { footprint in
      guard CatalogStorageValidation.validIdentifier(footprint.serviceID), footprint.root.pid > 1,
        !footprint.processes.isEmpty, footprint.processes.contains(footprint.root),
        Set(footprint.processes.map(\.pid)).count == footprint.processes.count,
        footprint.sockets.count <= 65_536
      else { return false }
      let processes = Dictionary(uniqueKeysWithValues: footprint.processes.map { ($0.pid, $0) })
      return footprint.processes.allSatisfy {
        $0.pid > 1 && $0.startedAt.timeIntervalSince1970.isFinite
          && PathResolver.isAbsoluteFileURL($0.executableURL)
          && ($0.workingDirectoryURL.map(PathResolver.isAbsoluteFileURL) ?? true)
      }
        && footprint.sockets.allSatisfy { socket in
          guard let process = processes[socket.pid], process.uid == socket.uid else { return false }
          return socket.identity.map { PortSocketObservation.sameInstance($0, process) } ?? true
        }
    }
  }

  private static func matchesScope(_ snapshot: PortScanSnapshot) -> Bool {
    snapshot.result.sockets.allSatisfy { socket in
      guard socket.pid > 0, socket.port > 0 else { return false }
      switch snapshot.result.scope {
      case .allVisible: return true
      case .process(let pid): return pid == socket.pid
      case .port(let port): return port == socket.port
      }
    }
  }

  private static func denied(
    _ snapshot: PortScanSnapshot, reason: PortServiceProtectionReason
  ) -> ServiceAssociationResult {
    let signature = digest(["catalog-unavailable", reason.rawValue])
    let associations = Dictionary(
      uniqueKeysWithValues: Set(snapshot.result.sockets.map(\.pid)).map { pid in
        (pid, protected(pid: pid, reason: reason, signature: signature))
      })
    return ServiceAssociationResult(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: signature, associations: associations, isComplete: false)
  }

  private static func protected(
    pid: Int32, reason: PortServiceProtectionReason, signature: String, serviceID: String? = nil
  ) -> PortServiceAssociation {
    PortServiceAssociation(
      pid: pid, kind: .protectedCandidate, serviceID: serviceID,
      signature: digest([signature, String(pid), reason.rawValue]), protectionReason: reason)
  }

  private static func digest(_ strings: [String]) -> String {
    var data = Data()
    for string in strings {
      data.append(contentsOf: "\(string.utf8.count):".utf8)
      data.append(contentsOf: string.utf8)
    }
    return CatalogStorageValidation.digest(data)
  }
}
