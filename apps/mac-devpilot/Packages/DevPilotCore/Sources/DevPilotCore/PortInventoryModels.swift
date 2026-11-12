import Foundation

/// Every query remains limited to listeners visible to the current process's permissions.
public enum PortScanScope: Hashable, Sendable {
  case allVisible
  case port(UInt16)
  case process(Int32)

  public var isValid: Bool {
    switch self {
    case .allVisible: true
    case .port(let port): port > 0
    case .process(let pid): pid > 1
    }
  }
}

public enum PortAddressFamily: String, Hashable, Sendable { case ipv4, ipv6 }
public enum PortTransportProtocol: String, Hashable, Sendable { case tcp }
public enum PortTCPState: String, Hashable, Sendable { case listen }
public enum ScanCoverage: Equatable, Sendable { case visibleToCurrentUser }
public enum ListenerScanStatus: Equatable, Sendable { case ready, partial, failed, cancelled }

/// Stable reasons only: neither raw stderr nor an untrusted field value belongs here.
public enum ScanIssue: String, Hashable, Sendable {
  case timedOut, cancelled, outputLimit, incomplete, permissionDenied, toolUnavailable
  case queryFailed, malformedRecord, missingField, duplicateField, duplicateRecord
  case unsupportedRecord, invalidScope, contradictoryIdentity
}

/// A socket observation is display evidence, never a signal authorization.
/// `address` contains the host only (including IPv6 brackets/zone), without the port.
public struct PortSocketObservation: Hashable, Sendable {
  public let pid: Int32
  public let uid: UInt32
  public let processName: String
  public let fileDescriptor: String
  public let address: String
  public let port: UInt16
  public let family: PortAddressFamily
  public let transportProtocol: PortTransportProtocol
  public let tcpState: PortTCPState
  public let identity: ProcessIdentity?

  public init(
    pid: Int32, uid: UInt32, processName: String, fileDescriptor: String,
    address: String, port: UInt16, family: PortAddressFamily,
    transportProtocol: PortTransportProtocol = .tcp, tcpState: PortTCPState = .listen,
    identity: ProcessIdentity? = nil
  ) {
    self.pid = pid
    self.uid = uid
    self.processName = processName
    self.fileDescriptor = fileDescriptor
    self.address = address
    self.port = port
    self.family = family
    self.transportProtocol = transportProtocol
    self.tcpState = tcpState
    self.identity = identity
  }

  public var endpoint: String { "\(address):\(port)" }

  static func conflictingIdentityPIDs(in sockets: [Self]) -> Set<Int32> {
    var identities: [Int32: ProcessIdentity] = [:]
    var uids: [Int32: UInt32] = [:]
    var conflicts = Set<Int32>()
    for socket in sockets {
      if let uid = uids[socket.pid], uid != socket.uid { conflicts.insert(socket.pid) }
      uids[socket.pid] = socket.uid
      guard let identity = socket.identity else { continue }
      if identity.pid != socket.pid || identity.uid != socket.uid {
        conflicts.insert(socket.pid)
      }
      if let previous = identities[socket.pid], !sameInstance(previous, identity) {
        conflicts.insert(socket.pid)
      }
      identities[socket.pid] = identity
    }
    return conflicts
  }

  static func sameInstance(_ lhs: ProcessIdentity, _ rhs: ProcessIdentity) -> Bool {
    lhs.pid == rhs.pid && lhs.uid == rhs.uid && lhs.startedAt == rhs.startedAt
      && lhs.executableURL == rhs.executableURL
  }
}

public struct ListenerScanResult: Equatable, Sendable {
  public let scope: PortScanScope
  public let observedAt: Date
  public let elapsed: Duration
  public let sockets: [PortSocketObservation]
  public let status: ListenerScanStatus
  public let coverage: ScanCoverage
  public let issues: [ScanIssue]

  /// Successful enumeration of the requested visible scope, not complete host visibility.
  public var isReady: Bool { status == .ready && issues.isEmpty && scope.isValid }

  public init(
    scope: PortScanScope, observedAt: Date, elapsed: Duration,
    sockets: [PortSocketObservation], status: ListenerScanStatus,
    coverage: ScanCoverage = .visibleToCurrentUser, issues: [ScanIssue] = []
  ) {
    self.scope = scope
    self.observedAt = observedAt
    self.elapsed = elapsed
    self.sockets = sockets
    let hasConflictingIdentity = !PortSocketObservation.conflictingIdentityPIDs(in: sockets).isEmpty
    self.status = hasConflictingIdentity && status == .ready ? .partial : status
    self.coverage = coverage
    self.issues =
      hasConflictingIdentity && !issues.contains(.contradictoryIdentity)
      ? issues + [.contradictoryIdentity] : issues
  }
}

public protocol ListenerScanning: Sendable {
  func scan(scope: PortScanScope) async -> ListenerScanResult
}

public struct PortScanSnapshot: Equatable, Sendable {
  public let result: ListenerScanResult
  public let generation: UInt64
  public let snapshotID: UUID
  public let isStale: Bool

  public init(
    result: ListenerScanResult, generation: UInt64, snapshotID: UUID = UUID(),
    isStale: Bool = false
  ) {
    self.result = result
    self.generation = generation
    self.snapshotID = snapshotID
    self.isStale = isStale
  }

  /// Without exact native birth evidence, row identity is deliberately local to this snapshot.
  public var rows: [PortRow] { PortRow.group(snapshot: self) }
}

public enum PortRowKey: Hashable, Sendable {
  case verified(pid: Int32, startSeconds: UInt64, startMicroseconds: UInt64, port: UInt16)
  case observed(snapshotID: UUID, pid: Int32, port: UInt16)
}

public struct PortRow: Identifiable, Equatable, Sendable {
  public let id: PortRowKey
  public let sockets: [PortSocketObservation]

  public var pid: Int32 { sockets[0].pid }
  public var port: UInt16 { sockets[0].port }
  public var processName: String { sockets[0].processName }
  public var uid: UInt32 { sockets[0].uid }

  /// Internal construction guarantees nonempty rows and preserves every socket/FD observation.
  static func group(
    snapshot: PortScanSnapshot, identities: [Int32: NativeIdentityStamp] = [:]
  ) -> [PortRow] {
    var rows: [PortRowKey: [PortSocketObservation]] = [:]
    let conflicts = PortSocketObservation.conflictingIdentityPIDs(in: snapshot.result.sockets)
    for socket in snapshot.result.sockets {
      // Preserve contradictory raw observations in the scan, but never combine process instances.
      guard !conflicts.contains(socket.pid) else { continue }
      let key: PortRowKey
      if let stamp = identities[socket.pid], stamp.pid == socket.pid,
        stamp.effectiveUID == socket.uid,
        socket.identity.map({ PortSocketObservation.sameInstance($0, stamp.identity()) }) ?? true
      {
        key = .verified(
          pid: socket.pid, startSeconds: stamp.startSeconds,
          startMicroseconds: stamp.startMicroseconds, port: socket.port)
      } else {
        key = .observed(snapshotID: snapshot.snapshotID, pid: socket.pid, port: socket.port)
      }
      rows[key, default: []].append(socket)
    }
    return rows.map { PortRow(id: $0.key, sockets: $0.value) }.sorted {
      if $0.port != $1.port { return $0.port < $1.port }
      return $0.pid < $1.pid
    }
  }
}

/// Native providers preserve these integer fields; do not reconstruct them from a display Date.
/// Construction and live validation belong to the native identity provider, not the UI.
struct NativeIdentityStamp: Hashable, Sendable {
  let pid: Int32
  let realUID: UInt32
  let effectiveUID: UInt32
  let startSeconds: UInt64
  let startMicroseconds: UInt64
  let executableURL: URL

  func identity(workingDirectoryURL: URL? = nil) -> ProcessIdentity {
    ProcessIdentity(
      pid: pid, uid: effectiveUID,
      startedAt: Date(
        timeIntervalSince1970: Double(startSeconds) + Double(startMicroseconds) / 1_000_000),
      executableURL: executableURL, workingDirectoryURL: workingDirectoryURL)
  }
}
