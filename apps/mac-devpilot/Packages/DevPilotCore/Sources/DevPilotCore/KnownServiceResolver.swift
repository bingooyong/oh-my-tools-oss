import CryptoKit
import Foundation

/// Fresh terminal/session/listener evidence. It never represents DevPilot launch ownership.
public struct DshVerifiedAssociation: Equatable, Sendable {
  public let sessionName: String
  public let workingDirectory: URL
  public let sockets: Set<PortSocketObservation>
  /// Every verified process in the terminal proof, including members listening
  /// on other ports. The shared tmux server is deliberately excluded.
  public let affectedPIDs: Set<Int32>
  /// Display-compatible identities for joining observations. The signature also
  /// binds the original integer birth fields; these Dates never authorize signals.
  public let affectedIdentities: [Int32: ProcessIdentity]
  public let signature: String
  public var listenerPIDs: [Int32] { Set(sockets.map(\.pid)).sorted() }

  public init(
    sessionName: String, workingDirectory: URL, sockets: Set<PortSocketObservation>,
    signature: String, affectedPIDs: Set<Int32>, affectedIdentities: [Int32: ProcessIdentity]
  ) {
    self.sessionName = sessionName
    self.workingDirectory = workingDirectory
    self.sockets = sockets
    self.affectedPIDs = affectedPIDs
    self.affectedIdentities = affectedIdentities
    self.signature = signature
  }
}

public protocol DshAssociationVerifying: Sendable {
  /// A read-only observation: never prepares, replaces or consumes a Stop confirmation.
  func verifyAssociation(configuration: DshLaunchConfiguration) async throws
    -> DshVerifiedAssociation
}

public enum PortServiceAssociationKind: String, Equatable, Sendable {
  case unassociated, externalDshVerified, protectedCandidate
}

public enum PortServiceProtectionReason: String, Equatable, Sendable {
  case incompleteScan, knownServiceUnverified, serviceBusy, containerProxy, invalidConfiguration
}

/// Display/route classification, not signal authority. DP-06 must obtain fresh evidence again.
public struct PortServiceAssociation: Equatable, Sendable {
  public let pid: Int32
  public let kind: PortServiceAssociationKind
  public let serviceID: String?
  public let signature: String
  public let protectionReason: PortServiceProtectionReason?

  public var displayName: String? {
    switch kind {
    case .unassociated: nil
    case .externalDshVerified: "dsh · 外部核验"
    case .protectedCandidate:
      protectionReason == .containerProxy ? "容器代理 · 受保护" : "服务归属未核验 · 受保护"
    }
  }

  public init(
    pid: Int32, kind: PortServiceAssociationKind, serviceID: String? = nil,
    signature: String, protectionReason: PortServiceProtectionReason? = nil
  ) {
    self.pid = pid
    self.kind = kind
    self.serviceID = serviceID
    self.signature = signature
    self.protectionReason = protectionReason
  }
}

public struct ServiceAssociationResult: Equatable, Sendable {
  public let snapshotID: UUID
  public let generation: UInt64
  public let configurationSignature: String
  public let associations: [Int32: PortServiceAssociation]
  /// Supplies the complete process footprint to the service router. It must
  /// freshly inspect every affected PID's sockets before preparing an action.
  public let verifiedDsh: DshVerifiedAssociation?
  /// Complete classification of this scan's visible targets, not proof of host-wide coverage.
  /// A failed known-service verification is a complete protected-candidate classification.
  public let isComplete: Bool

  public init(
    snapshotID: UUID, generation: UInt64, configurationSignature: String,
    associations: [Int32: PortServiceAssociation], isComplete: Bool,
    verifiedDsh: DshVerifiedAssociation? = nil
  ) {
    self.snapshotID = snapshotID
    self.generation = generation
    self.configurationSignature = configurationSignature
    self.associations = associations
    self.verifiedDsh = verifiedDsh
    self.isComplete = isComplete
  }

  public func association(for pid: Int32) -> PortServiceAssociation? { associations[pid] }
}

public protocol KnownServiceResolving: Sendable {
  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
}

/// Fixed known-service routes only. Process names and port numbers can restrict an action;
/// they never grant ownership or permission to stop a process.
public struct KnownServiceResolver: KnownServiceResolving {
  private let dsh: any DshAssociationVerifying
  private let port: UInt16

  public init(dsh: any DshAssociationVerifying, port: UInt16 = 3080) {
    self.dsh = dsh
    self.port = port
  }

  public func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    let configurationSignature = Self.digest([
      "dsh", String(port), configuration?.workingDirectory.path ?? "unavailable",
      configuration.map { String($0.skipBuild) } ?? "unavailable",
    ])
    let grouped = Dictionary(grouping: snapshot.result.sockets, by: \.pid)
    var complete =
      !Task.isCancelled && !snapshot.isStale && snapshot.result.isReady && port > 0
      && Self.matchesScope(snapshot)
    var verified: DshVerifiedAssociation?
    var observedServiceMembers = Set<Int32>()
    var reason: PortServiceProtectionReason = .knownServiceUnverified
    // A service member can listen only on a secondary port under an ordinary
    // executable name. Verify once before classifying any non-proxy target.
    if complete, grouped.values.contains(where: { !$0.contains(where: Self.isContainerProxy) }) {
      if let configuration {
        do {
          let proof = try await dsh.verifyAssociation(configuration: configuration)
          observedServiceMembers = proof.affectedPIDs
            .union(proof.affectedIdentities.keys).union(proof.sockets.map(\.pid))
          if !proof.signature.isEmpty, !proof.sockets.isEmpty,
            proof.affectedPIDs.allSatisfy({ $0 > 1 }),
            Set(proof.affectedIdentities.keys) == proof.affectedPIDs,
            proof.affectedIdentities.allSatisfy({ $0.key == $0.value.pid }),
            proof.sockets.allSatisfy({
              $0.port == port && Self.matchesMember($0, in: proof)
            })
          {
            verified = proof
          }
        } catch {
          if error as? DshLifecycleError == .busy { reason = .serviceBusy }
        }
      } else {
        reason = .invalidConfiguration
      }
    }
    complete = complete && !Task.isCancelled
    if !complete { verified = nil }
    var associations: [Int32: PortServiceAssociation] = [:]
    for (pid, sockets) in grouped {
      let isProxy = sockets.contains(where: Self.isContainerProxy)
      if !complete || isProxy {
        associations[pid] = Self.protected(
          pid, reason: complete ? .containerProxy : .incompleteScan,
          configuration: configurationSignature)
      } else if let verified, verified.affectedPIDs.contains(pid) {
        let observed = Set(sockets.filter { $0.port == port })
        let expected = Set(verified.sockets.filter { $0.pid == pid })
        let includesConfiguredPort: Bool
        switch snapshot.result.scope {
        case .allVisible, .process: includesConfiguredPort = true
        case .port(let scopedPort): includesConfiguredPort = scopedPort == port
        }
        if !includesConfiguredPort || expected == observed,
          sockets.allSatisfy({ Self.matchesMember($0, in: verified) })
        {
          associations[pid] = PortServiceAssociation(
            pid: pid, kind: .externalDshVerified, serviceID: "dsh",
            signature: Self.digest([verified.signature, String(pid), configurationSignature]))
        } else {
          associations[pid] = Self.protected(
            pid, reason: .knownServiceUnverified,
            configuration: configurationSignature, serviceID: "dsh")
        }
      } else if observedServiceMembers.contains(pid)
        || sockets.contains(where: { $0.port == port || Self.isDshName($0.processName) })
      {
        associations[pid] = Self.protected(
          pid, reason: reason, configuration: configurationSignature, serviceID: "dsh")
      } else {
        associations[pid] = PortServiceAssociation(
          pid: pid, kind: .unassociated,
          signature: Self.digest(["unassociated", String(pid), configurationSignature]))
      }
    }
    return ServiceAssociationResult(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: configurationSignature, associations: associations,
      isComplete: complete, verifiedDsh: verified)
  }

  private static func matchesMember(
    _ socket: PortSocketObservation, in proof: DshVerifiedAssociation
  ) -> Bool {
    guard let identity = proof.affectedIdentities[socket.pid], identity.pid == socket.pid,
      identity.uid == socket.uid
    else { return false }
    return socket.identity.map { PortSocketObservation.sameInstance($0, identity) } ?? true
  }

  private static func matchesScope(_ snapshot: PortScanSnapshot) -> Bool {
    snapshot.result.sockets.allSatisfy { socket in
      guard socket.pid > 0, socket.port > 0 else { return false }
      switch snapshot.result.scope {
      case .allVisible: return true
      case .process(let pid): return socket.pid == pid
      case .port(let port): return socket.port == port
      }
    }
  }

  private static func isDshName(_ name: String) -> Bool {
    let name = name.lowercased()
    return name == "dsh" || name.hasPrefix("dsh-") || name.hasPrefix("deepseek-harness")
  }

  private static func isContainerProxy(_ socket: PortSocketObservation) -> Bool {
    let names = [
      socket.processName.lowercased(),
      socket.identity?.executableURL.lastPathComponent.lowercased() ?? "",
    ]
    return names.contains { name in
      [
        "com.docker.backend", "docker-proxy", "vpnkit", "gvproxy", "socket_vmnet", "vfkit",
        "krunkit", "colima", "limavm",
      ].contains(name)
        || name.hasPrefix("qemu-system-") || name.hasPrefix("lima-")
    }
  }

  private static func protected(
    _ pid: Int32, reason: PortServiceProtectionReason, configuration: String,
    serviceID: String? = nil
  ) -> PortServiceAssociation {
    PortServiceAssociation(
      pid: pid, kind: .protectedCandidate, serviceID: serviceID,
      signature: digest(["protected", String(pid), reason.rawValue, configuration]),
      protectionReason: reason)
  }

  private static func digest(_ values: [String]) -> String {
    // Length prefixes preserve exact boundaries without allowing names/paths to inject fields.
    var data = Data()
    for value in values {
      data.append(Data("\(value.utf8.count):".utf8))
      data.append(Data(value.utf8))
    }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
