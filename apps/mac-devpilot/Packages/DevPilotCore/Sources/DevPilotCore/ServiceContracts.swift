import Foundation

public struct ServiceContext: Sendable {
  public let snapshot: ConfigSnapshot
  public let operationID: UUID?

  public init(snapshot: ConfigSnapshot, operationID: UUID? = nil) {
    self.snapshot = snapshot
    self.operationID = operationID
  }
}

public protocol ServiceAdapter: Sendable {
  var kind: ServiceKind { get }
  func discover(context: ServiceContext) async throws -> [ServiceDefinition]
  func probe(service: ServiceDefinition, context: ServiceContext) async -> ProbeEvidence
  func supportedActions(for service: ServiceDefinition) -> Set<ServiceAction>
  func perform(_ action: ServiceAction, on service: ServiceDefinition, context: ServiceContext)
    async -> OperationOutcome
}

public struct EnvironmentDelta: Equatable, Sendable {
  public let set: [String: String]
  public let unset: Set<String>
  public init(set: [String: String] = [:], unset: Set<String> = []) {
    self.set = set
    self.unset = unset
  }
}

/// A request, not an authorization. DP-03 policy validates it before launching a held child.
public struct CommandSpec: Equatable, Sendable {
  public let executableURL: URL
  public let arguments: [String]
  public let workingDirectoryURL: URL
  public let environment: EnvironmentDelta
  public let timeout: Duration
  public let outputLimit: Int

  public init(
    executableURL: URL, arguments: [String], workingDirectoryURL: URL,
    environment: EnvironmentDelta = EnvironmentDelta(), timeout: Duration = .seconds(120),
    outputLimit: Int = 1_048_576
  ) {
    self.executableURL = executableURL
    self.arguments = arguments
    self.workingDirectoryURL = workingDirectoryURL
    self.environment = environment
    self.timeout = timeout
    self.outputLimit = outputLimit
  }
}

public enum ProcessTermination: Equatable, Sendable {
  case exited(Int32)
  case signaled(Int32)
  case timedOut, cancelled
}

public struct ProcessOutput: Equatable, Sendable {
  public let termination: ProcessTermination
  public let stdout: Data
  public let stderr: Data
  public let truncated: Bool
  public let cleanupPending: Bool
  public let outputIncomplete: Bool
  public var requiresReprobe: Bool {
    switch termination {
    case .timedOut, .cancelled, .signaled: true
    case .exited(let code): code != 0 || cleanupPending || outputIncomplete
    }
  }

  public init(
    termination: ProcessTermination, stdout: Data, stderr: Data, truncated: Bool,
    cleanupPending: Bool = false, outputIncomplete: Bool = false
  ) {
    self.termination = termination
    self.stdout = stdout
    self.stderr = stderr
    self.truncated = truncated
    self.cleanupPending = cleanupPending
    self.outputIncomplete = outputIncomplete
  }
}

public enum ProcessExecutionError: Error, Equatable, Sendable {
  case invalidCommand, executableNotAllowed, invalidExecutable, invalidWorkingDirectory,
    launchFailed, ioFailed
}

public protocol ProcessExecuting: Sendable {
  func execute(_ command: CommandSpec) async throws -> ProcessOutput
}

/// Partial process visibility is represented by absence of this complete fingerprint.
public struct ProcessIdentity: Codable, Hashable, Sendable {
  public let pid: Int32
  public let uid: UInt32
  public let startedAt: Date
  public let executableURL: URL
  public let workingDirectoryURL: URL?

  public init(
    pid: Int32, uid: UInt32, startedAt: Date, executableURL: URL, workingDirectoryURL: URL? = nil
  ) {
    self.pid = pid
    self.uid = uid
    self.startedAt = startedAt
    self.executableURL = executableURL
    self.workingDirectoryURL = workingDirectoryURL
  }
}

public struct PortListener: Codable, Hashable, Sendable {
  public let pid: Int32
  public let fileDescriptor: String
  public let address: String
  public let port: UInt16
  public let identity: ProcessIdentity?

  public init(
    pid: Int32, fileDescriptor: String, address: String, port: UInt16, identity: ProcessIdentity?
  ) {
    self.pid = pid
    self.fileDescriptor = fileDescriptor
    self.address = address
    self.port = port
    self.identity = identity
  }
}

public struct PortInspection: Equatable, Sendable {
  public let listeners: [PortListener]
  public let error: DomainError?
  public var isComplete: Bool { error == nil }

  public init(listeners: [PortListener], error: DomainError? = nil) {
    self.listeners = listeners
    self.error = error
  }
}

public protocol PortInspecting: Sendable {
  func inspect() async -> PortInspection
}

public protocol IdentityProviding: Sendable {
  func identity(for pid: Int32) async throws -> ProcessIdentity
}

public enum SignalAction: String, Codable, Sendable { case terminate, forceKill }

/// Confirmation is bound to the exact target and listener set. DP-06 must revalidate before use.
public struct ConfirmationProof: Equatable, Sendable {
  public let id: UUID
  public let target: ProcessIdentity
  public let listeners: Set<PortListener>
  public let action: SignalAction
  public let expiresAt: Date

  public init(
    id: UUID, target: ProcessIdentity, listeners: Set<PortListener>, action: SignalAction,
    expiresAt: Date
  ) {
    self.id = id
    self.target = target
    self.listeners = listeners
    self.action = action
    self.expiresAt = expiresAt
  }
}

public protocol LaunchAuthorizationConsuming: Sendable {
  /// Implementations must check the live app instance and peer, then atomically consume once.
  func consume(
    _ authorization: LaunchAuthorization, peer: ProcessIdentity, configDigest: ConfigurationDigest)
    async throws
}

@MainActor public protocol WebOpening: Sendable {
  func open(_ url: URL) async throws
}

public enum ManagedWebPolicy {
  /// Only a matching, verified Running snapshot exposes the configured loopback destination.
  public static func destination(service: ServiceDefinition, snapshot: ServiceSnapshot) throws
    -> URL
  {
    guard snapshot.service == service, service.enabled, snapshot.status == .running,
      case .tmuxProcess(let configuration) = service.config
    else { throw DomainError.unsupportedAction }
    return try LoopbackURLPolicy.validate(configuration.health.url)
  }
}
