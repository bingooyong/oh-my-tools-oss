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
  private let inventory: (any PortInventoryProviding)?

  public init(
    executor: any ProcessExecuting, locator: ToolLocator,
    clock: any DomainClock = SystemDomainClock(),
    httpProbe: any LoopbackHTTPProbing = LoopbackHTTPProbe(),
    inventory: (any PortInventoryProviding)? = nil
  ) {
    self.init(
      executor: executor, locator: locator, clock: clock, httpProbe: httpProbe,
      socketName: "default", port: 3080, tmuxExecutableURL: nil, inventory: inventory)
  }

  /// Tests use only synthetic executors and their own socket/port, never the user's dsh.
  init(
    executor: any ProcessExecuting, locator: ToolLocator,
    clock: any DomainClock = SystemDomainClock(), httpProbe: any LoopbackHTTPProbing,
    socketName: String, port: UInt16, tmuxExecutableURL: URL?,
    inventory: (any PortInventoryProviding)? = nil
  ) {
    self.executor = executor
    self.locator = locator
    self.clock = clock
    self.httpProbe = httpProbe
    self.socketName = socketName
    self.port = port
    self.tmuxExecutableURL = tmuxExecutableURL
    if let inventory {
      self.inventory = inventory
    } else if let scanner = try? LsofListenerScanner(executor: executor, clock: clock) {
      self.inventory = PortInventoryService(scanner: scanner, clock: clock)
    } else {
      self.inventory = nil
    }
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
    guard !Task.isCancelled, port != 0, let inventory else { return (.unknown, []) }
    let snapshot = await inventory.snapshot(refresh: true, scope: .port(port))
    guard !Task.isCancelled, !snapshot.isStale, snapshot.result.scope == .port(port) else {
      return (.unknown, [])
    }
    guard snapshot.result.isReady,
      snapshot.result.sockets.allSatisfy({ $0.port == port && $0.pid > 1 })
    else {
      return (snapshot.result.issues.contains(.toolUnavailable) ? .notInstalled : .unknown, [])
    }
    let pids = Set(snapshot.result.sockets.map(\.pid)).sorted()
    return (pids.isEmpty ? .absent : .present, pids)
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
