import CryptoKit
import Darwin
import Foundation

public enum ManagedServiceError: String, Error, Codable, Sendable {
  case invalidConfiguration, configurationChanged, busy, unsafeStorage, transportFailed
  case unauthorizedPeer, expired, invalidRequest, executableChanged, portConflict
  case externalSession, identityChanged, unsafeSession, queryFailed, cancelled, auditFailed,
    healthTimedOut
}

public struct ManagedServiceObservation: Equatable, Sendable {
  public let state: ServiceStatus
  public let owned: Bool
  public let error: ManagedServiceError?
  public let processID: Int32?
  public let conflictingPorts: [UInt16]
  public let listenerPIDs: [Int32]
  public let http: LoopbackHTTPObservation?
  public init(
    state: ServiceStatus, owned: Bool = false, error: ManagedServiceError? = nil,
    processID: Int32? = nil, conflictingPorts: [UInt16] = [], listenerPIDs: [Int32] = [],
    http: LoopbackHTTPObservation? = nil
  ) {
    self.state = state
    self.owned = owned
    self.error = error
    self.processID = processID
    self.conflictingPorts = conflictingPorts
    self.listenerPIDs = listenerPIDs
    self.http = http
  }
}

public struct ManagedServiceResult: Equatable, Sendable {
  /// A command submission is distinct from the subsequently observed service state.
  public let submitted: Bool
  public let observation: ManagedServiceObservation
  public let error: ManagedServiceError?
}

public struct ManagedServiceStopConfirmation: Equatable, Sendable, Identifiable {
  public let id: UUID
  public let serviceID: String
  public let processID: Int32
  public let ports: [UInt16]
  public let expiresAt: Date
}

struct ManagedProcessStamp: Codable, Hashable, Sendable {
  let pid: Int32
  let parent: Int32
  let uid: UInt32
  let seconds: UInt64
  let microseconds: UInt64
  let group: Int32
  let foreground: Int32
  let terminal: UInt32
  let executable: URL
  let directory: URL

  static func read(_ pid: Int32) throws -> Self {
    let before = try NativeProcessReader.bsdInfo(pid)
    let executable = try NativeProcessReader.executableURL(pid)
    let directory = try NativeProcessReader.workingDirectoryURL(pid)
    guard before.uid == getuid(), before.realUID == getuid(),
      try NativeProcessReader.bsdInfo(pid) == before,
      try NativeProcessReader.executableURL(pid) == executable
    else { throw ManagedServiceError.identityChanged }
    return Self(
      pid: pid, parent: before.parent, uid: before.uid, seconds: before.seconds,
      microseconds: before.microseconds, group: before.group, foreground: before.foreground,
      terminal: before.terminal, executable: executable, directory: directory)
  }

  func sameBirth(_ other: Self) -> Bool {
    pid == other.pid && uid == other.uid && seconds == other.seconds
      && microseconds == other.microseconds
  }

  var identity: ProcessIdentity {
    ProcessIdentity(
      pid: pid, uid: uid,
      startedAt: Date(timeIntervalSince1970: Double(seconds) + Double(microseconds) / 1_000_000),
      executableURL: executable, workingDirectoryURL: directory)
  }
}

struct ManagedIdentityProvider: IdentityProviding {
  func identity(for pid: Int32) async throws -> ProcessIdentity {
    try ManagedProcessStamp.read(pid).identity
  }
}

struct ManagedExecutableStamp: Codable, Equatable, Sendable {
  let url: URL
  let device: Int32
  let inode: UInt64
  let size: Int64
  let modifiedSeconds: Int
  let modifiedNanoseconds: Int
  let changedSeconds: Int
  let changedNanoseconds: Int

  static func read(_ url: URL) throws -> Self {
    let path = try ToolLocator.executable(at: url)
    var info = stat()
    guard lstat(path.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
      throw ManagedServiceError.executableChanged
    }
    return Self(
      url: path, device: info.st_dev, inode: info.st_ino, size: info.st_size,
      modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec,
      changedSeconds: info.st_ctimespec.tv_sec, changedNanoseconds: info.st_ctimespec.tv_nsec)
  }
  func validate() throws {
    guard try Self.read(url) == self else { throw ManagedServiceError.executableChanged }
  }
}

/// Executable capabilities are constructed only after the caller's local trust gate.
/// The wire plan additionally binds the resolved native runtime of supported Node scripts.
struct ManagedLaunchPlan: Codable, Equatable, Sendable {
  let requested: ManagedExecutableStamp
  let runtime: ManagedExecutableStamp
  let arguments: [String]
  let directory: URL
  let environment: [String: String]
  let logFile: URL

  static func make(
    service: ServiceDefinition, environment: [String: String],
    toolPaths: ToolPaths = ToolPaths()
  ) throws -> Self {
    guard case .tmuxProcess(let config) = service.config,
      let home = environment["HOME"], let path = environment["PATH"]
    else { throw ManagedServiceError.invalidConfiguration }
    let resolver = try PathResolver(homeDirectory: URL(fileURLWithPath: home))
    let directory = try resolver.resolvePath(config.workingDirectory).resolvingSymlinksInPath()
    let locator = try ToolLocator(
      searchDirectories: path.split(separator: ":").map {
        URL(fileURLWithPath: String($0), isDirectory: true)
      })
    let executable: URL
    if config.executable == "pnpm", toolPaths.pnpm != "auto" {
      executable = try resolver.resolvePath(toolPaths.pnpm, workingDirectory: directory)
    } else if config.executable.contains("/") || config.executable.contains("${") {
      executable = try resolver.resolvePath(config.executable, workingDirectory: directory)
    } else {
      executable = try locator.locate(config.executable).executableURL
    }
    let policy = try CommandPolicy(allowedExecutableURLs: [executable])
    let command = try policy.validate(
      CommandSpec(
        executableURL: executable,
        arguments: resolver.resolveArguments(config.arguments, workingDirectory: directory),
        workingDirectoryURL: directory,
        environment: EnvironmentDelta(set: config.environment, unset: Set(config.unsetEnvironment)),
        timeout: .seconds(30), outputLimit: 8_192))
    var resolvedEnvironment = environment
    for key in command.environment.unset { resolvedEnvironment.removeValue(forKey: key) }
    for (key, value) in command.environment.set { resolvedEnvironment[key] = value }
    try CommandPolicy.validateEnvironment(resolvedEnvironment)
    try policy.validateRuntime(for: command, environment: resolvedEnvironment)
    var runtime = command.executableURL
    var arguments = command.arguments
    let file = try FileHandle(forReadingFrom: runtime)
    let header = try file.read(upToCount: 256) ?? Data()
    try file.close()
    if header.starts(with: [35, 33]) {
      guard let end = header.firstIndex(of: 10),
        let line = String(data: header.prefix(upTo: end), encoding: .utf8)
      else { throw ManagedServiceError.invalidConfiguration }
      let parts = line.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
      if parts == ["/usr/bin/env", "node"] {
        guard let resolvedPath = resolvedEnvironment["PATH"] else {
          throw ManagedServiceError.invalidConfiguration
        }
        runtime = try ToolLocator(
          searchDirectories: resolvedPath.split(separator: ":").map {
            URL(fileURLWithPath: String($0), isDirectory: true)
          }
        ).locate("node").executableURL
      } else if parts.count == 1 {
        runtime = try ToolLocator.executable(at: URL(fileURLWithPath: String(parts[0])))
      } else {
        throw ManagedServiceError.invalidConfiguration
      }
      arguments.insert(command.executableURL.path, at: 0)
    }
    return Self(
      requested: try .read(command.executableURL), runtime: try .read(runtime),
      arguments: arguments, directory: command.workingDirectoryURL,
      environment: resolvedEnvironment,
      logFile: try resolver.resolvePath(config.logFile, workingDirectory: directory))
  }

  func validate() throws {
    try requested.validate()
    try runtime.validate()
    let policy = try CommandPolicy(allowedExecutableURLs: [runtime.url])
    _ = try policy.validate(
      CommandSpec(
        executableURL: runtime.url, arguments: arguments,
        workingDirectoryURL: directory, environment: EnvironmentDelta(set: environment),
        timeout: .seconds(30), outputLimit: 8_192))
    guard PathResolver.isAbsoluteFileURL(logFile) else {
      throw ManagedServiceError.invalidConfiguration
    }
  }
}

struct ManagedLaunchEnvelope: Codable, Sendable {
  let requestID: UUID
  let configuration: DevPilotConfiguration
  let serviceID: String
  let authorization: LaunchAuthorization
  let plan: ManagedLaunchPlan
  let baseEnvironment: [String: String]
}

struct ManagedHandshake: Codable, Sendable {
  let requestID: UUID
  let phase: String
}

struct ManagedOwnershipRecord: Codable, Equatable, Sendable {
  let serviceID: String
  let executionDigest: String
  let socketName: String
  let sessionName: String
  let sessionID: String
  let windowID: String
  let paneID: String
  let created: UInt64
  let server: ManagedProcessStamp
  let runner: ManagedProcessStamp
  let runtime: ManagedExecutableStamp
  let directory: URL
  var active: ManagedProcessStamp?

  func matches(_ pane: DshPaneSnapshot) -> Bool {
    pane.safeLayout && !pane.dead && pane.serverPID == server.pid && pane.sessionName == sessionName
      && pane.sessionID == sessionID && pane.windowID == windowID && pane.paneID == paneID
      && pane.created == created && pane.panePID == runner.pid
  }
}

public struct ManagedServiceFootprint: Sendable {
  public let serviceID: String
  public let root: ProcessIdentity
  public let processes: [ProcessIdentity]
  public let sockets: [PortSocketObservation]
}
