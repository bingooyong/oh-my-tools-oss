import Darwin
import Foundation

public enum DshCheckState: String, Equatable, Sendable {
  case present, absent, unknown, notInstalled
}

/// These independent observations do not establish service identity or DevPilot ownership.
public struct DshStatusSnapshot: Equatable, Sendable {
  public let session: DshCheckState
  public let port: DshCheckState
  public let listenerPIDs: [Int32]
  public let httpStatus: Int?
  public let httpError: DomainError?
  public let checkedAt: Date

  public init(
    session: DshCheckState, port: DshCheckState, listenerPIDs: [Int32], httpStatus: Int?,
    httpError: DomainError?, checkedAt: Date
  ) {
    self.session = session
    self.port = port
    self.listenerPIDs = listenerPIDs
    self.httpStatus = httpStatus
    self.httpError = httpError
    self.checkedAt = checkedAt
  }
}

public protocol DshStatusChecking: Sendable {
  func refresh() async -> DshStatusSnapshot
}

public struct DshStatusMonitor: DshStatusChecking {
  private let executor: any ProcessExecuting
  private let locator: ToolLocator
  private let clock: any DomainClock
  private let httpProbe: any LoopbackHTTPProbing
  private let socketName: String
  private let port: UInt16
  private let tmuxExecutableURL: URL?
  private let lsofExecutableURL: URL

  public init(
    executor: any ProcessExecuting, locator: ToolLocator,
    clock: any DomainClock = SystemDomainClock(),
    httpProbe: any LoopbackHTTPProbing = LoopbackHTTPProbe()
  ) {
    self.init(
      executor: executor, locator: locator, clock: clock, httpProbe: httpProbe,
      socketName: "default", port: 3080, tmuxExecutableURL: nil,
      lsofExecutableURL: URL(fileURLWithPath: "/usr/sbin/lsof"))
  }

  /// Tests use only synthetic executors and their own socket/port, never the user's dsh.
  init(
    executor: any ProcessExecuting, locator: ToolLocator,
    clock: any DomainClock = SystemDomainClock(), httpProbe: any LoopbackHTTPProbing,
    socketName: String, port: UInt16, tmuxExecutableURL: URL?, lsofExecutableURL: URL
  ) {
    self.executor = executor
    self.locator = locator
    self.clock = clock
    self.httpProbe = httpProbe
    self.socketName = socketName
    self.port = port
    self.tmuxExecutableURL = tmuxExecutableURL
    self.lsofExecutableURL = lsofExecutableURL
  }

  public func refresh() async -> DshStatusSnapshot {
    async let session = sessionState()
    async let listeners = listenerState()
    async let http = httpProbe.probe(port: port)
    let observations = await (session, listeners, http)
    return DshStatusSnapshot(
      session: observations.0, port: observations.1.state, listenerPIDs: observations.1.pids,
      httpStatus: observations.2.statusCode, httpError: observations.2.error,
      checkedAt: clock.now())
  }

  private func sessionState() async -> DshCheckState {
    guard !Task.isCancelled else { return .unknown }
    do {
      let tool = try locator.locate("tmux", override: tmuxExecutableURL)
      let output = try await executor.execute(
        TmuxCommandBuilder.list(executable: tool.executableURL, socket: socketName))
      guard isComplete(output) else { return .unknown }
      if output.termination == .exited(1), output.stdout.isEmpty,
        knownMissingSession(output.stderr)
      {
        return .absent
      }
      guard output.termination == .exited(0), output.stderr.isEmpty else { return .unknown }
      let sessions = try TmuxSessionListParser.parse(output.stdout)
      return sessions.contains { $0.sessionName == "dshweb" } ? .present : .absent
    } catch ToolLocatorError.notFound {
      return .notInstalled
    } catch {
      return .unknown
    }
  }

  private func listenerState() async -> (state: DshCheckState, pids: [Int32]) {
    guard !Task.isCancelled, port != 0 else { return (.unknown, []) }
    do {
      let tool = try locator.locate("lsof", override: lsofExecutableURL)
      let output = try await executor.execute(
        CommandSpec(
          executableURL: tool.executableURL,
          arguments: ["-nP", "-a", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fpn"],
          workingDirectoryURL: URL(fileURLWithPath: "/"), timeout: .seconds(3),
          outputLimit: 64 * 1_024))
      guard isComplete(output), output.stderr.isEmpty else { return (.unknown, []) }
      if output.termination == .exited(1), output.stdout.isEmpty { return (.absent, []) }
      guard output.termination == .exited(0) else { return (.unknown, []) }
      let pids = try DshListenerParser.parse(output.stdout, port: port)
      return (.present, pids)
    } catch ToolLocatorError.invalidOverride {
      let missing =
        PathResolver.isAbsoluteFileURL(lsofExecutableURL)
        && !FileManager.default.fileExists(atPath: lsofExecutableURL.path)
      return (missing ? .notInstalled : .unknown, [])
    } catch {
      return (.unknown, [])
    }
  }

  private func isComplete(_ output: ProcessOutput) -> Bool {
    !output.truncated && !output.outputIncomplete && !output.cleanupPending
  }

  private func knownMissingSession(_ data: Data) -> Bool {
    guard data.count <= 2_048, let text = String(data: data, encoding: .utf8) else {
      return false
    }
    if text == "no sessions\n" { return true }
    for (prefix, suffix) in [
      ("no server running on ", "\n"),
      ("error connecting to ", " (No such file or directory)\n"),
    ] {
      guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { continue }
      let path = text.dropFirst(prefix.count).dropLast(suffix.count)
      if path.hasPrefix("/"), path.hasSuffix("/\(socketName)"),
        path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
      {
        return true
      }
    }
    return false
  }
}

/// macOS lsof emits `f` records even with -Fpn. Require complete PID/FD/address groups.
enum DshListenerParser {
  static func parse(_ data: Data, port: UInt16) throws -> [Int32] {
    guard port != 0, !data.isEmpty, data.count <= 64 * 1_024,
      let text = String(data: data, encoding: .utf8), text.last == "\n"
    else { throw DomainError.malformedOutput }
    var currentPID: Int32?
    var pendingDescriptor = false
    var processHasListener = false
    var pids = Set<Int32>()
    for line in text.dropLast().split(separator: "\n", omittingEmptySubsequences: false) {
      let value = line.dropFirst()
      switch line.first {
      case "p":
        guard !pendingDescriptor, currentPID == nil || processHasListener,
          let pid = Int32(value), pid > 0, String(pid) == value
        else { throw DomainError.malformedOutput }
        currentPID = pid
        processHasListener = false
      case "f":
        guard currentPID != nil, !pendingDescriptor,
          let descriptor = Int32(value), descriptor >= 0, String(descriptor) == value
        else { throw DomainError.malformedOutput }
        pendingDescriptor = true
      case "n":
        guard let currentPID, pendingDescriptor, validAddress(String(value), port: port) else {
          throw DomainError.malformedOutput
        }
        pids.insert(currentPID)
        pendingDescriptor = false
        processHasListener = true
      default: throw DomainError.malformedOutput
      }
    }
    guard processHasListener, !pendingDescriptor else { throw DomainError.malformedOutput }
    return pids.sorted()
  }

  private static func validAddress(_ value: String, port: UInt16) -> Bool {
    guard value.utf8.count <= 256, let colon = value.lastIndex(of: ":"),
      value[value.index(after: colon)...] == String(port)
    else { return false }
    let host = String(value[..<colon])
    if host == "*" { return true }
    var ipv4 = in_addr()
    if host.withCString({ inet_pton(AF_INET, $0, &ipv4) }) == 1 { return true }
    guard host.first == "[", host.last == "]" else { return false }
    let parts = host.dropFirst().dropLast().split(separator: "%", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count) else { return false }
    if parts.count == 2 {
      let zone = parts[1]
      guard (1...32).contains(zone.utf8.count),
        zone.utf8.allSatisfy({
          $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0)
            || (65...90).contains($0) || (97...122).contains($0)
        })
      else { return false }
    }
    var ipv6 = in6_addr()
    return String(parts[0]).withCString { inet_pton(AF_INET6, $0, &ipv6) } == 1
  }
}
