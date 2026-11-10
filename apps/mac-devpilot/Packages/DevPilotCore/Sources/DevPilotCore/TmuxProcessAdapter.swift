import Foundation

public struct TmuxSessionIdentity: Equatable, Sendable {
  public let sessionID: String
  public let sessionName: String
}

public enum TmuxProcessAdapterError: Error, Equatable, Sendable {
  case invalidSocket, invalidExecutable, malformedSessionOutput
}

/// Parses the exact list-sessions format selected below. Names alone are not identities.
/// tmux 3.6a sanitizes literal tabs to underscores; the isolated fixture verifies `|`.
/// A session name containing this delimiter is ambiguous and is rejected.
public enum TmuxSessionListParser {
  public static func parse(_ data: Data) throws -> [TmuxSessionIdentity] {
    guard data.count <= 64 * 1_024, !data.isEmpty,
      let text = String(data: data, encoding: .utf8), text.last == "\n"
    else { throw TmuxProcessAdapterError.malformedSessionOutput }

    var ids = Set<String>()
    var names = Set<String>()
    return try text.dropLast().split(separator: "\n", omittingEmptySubsequences: false).map {
      line in
      let fields = line.split(separator: "|", omittingEmptySubsequences: false)
      guard fields.count == 2 else { throw TmuxProcessAdapterError.malformedSessionOutput }
      let id = String(fields[0])
      let name = String(fields[1])
      let digits = id.dropFirst()
      guard id.first == "$", let number = UInt64(digits), String(number) == digits,
        !name.isEmpty, name.utf8.count <= 128,
        name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
        ids.insert(id).inserted, names.insert(name).inserted
      else { throw TmuxProcessAdapterError.malformedSessionOutput }
      return TmuxSessionIdentity(sessionID: id, sessionName: name)
    }
  }
}

/// Only the read-only query is available until the Runner handshake and ownership
/// transport are implemented. No lifecycle command can be built through this API.
public enum TmuxCommandBuilder {
  public static func list(executable: URL, socket: String) throws -> CommandSpec {
    try validateSocket(socket)
    guard PathResolver.isAbsoluteFileURL(executable) else {
      throw TmuxProcessAdapterError.invalidExecutable
    }
    return CommandSpec(
      executableURL: executable,
      arguments: [
        "-f", "/dev/null", "-L", socket, "-N", "list-sessions", "-F",
        "#{session_id}|#{session_name}",
      ],
      workingDirectoryURL: URL(fileURLWithPath: "/"), timeout: .seconds(10),
      outputLimit: 64 * 1_024)
  }

  fileprivate static func validateSocket(_ socket: String) throws {
    guard (1...128).contains(socket.utf8.count), socket != ".", socket != "..",
      socket.utf8.allSatisfy({
        $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0)
          || (65...90).contains($0) || (97...122).contains($0)
      })
    else { throw TmuxProcessAdapterError.invalidSocket }
  }
}

/// Read-only DP-05 slice. Existing sessions and listeners remain external because
/// the App/Runner handshake, persistent records and live ownership are not wired.
public struct TmuxProcessAdapter: ServiceAdapter, Sendable {
  public let kind: ServiceKind = .tmuxProcess

  private let executor: any ProcessExecuting
  private let locator: ToolLocator
  private let portInspector: (any PortInspecting)?
  private let socketName: String

  public init(
    executor: any ProcessExecuting, socketName: String,
    locator: ToolLocator = try! ToolLocator(), portInspector: (any PortInspecting)? = nil
  ) throws {
    try TmuxCommandBuilder.validateSocket(socketName)
    self.executor = executor
    self.locator = locator
    self.portInspector = portInspector
    self.socketName = socketName
  }

  public func discover(context: ServiceContext) async throws -> [ServiceDefinition] {
    context.snapshot.configuration.services.filter { $0.enabled && $0.kind == .tmuxProcess }
  }

  public func supportedActions(for service: ServiceDefinition) -> Set<ServiceAction> {
    service.enabled && service.kind == .tmuxProcess ? [.refresh, .details] : []
  }

  public func probe(service: ServiceDefinition, context: ServiceContext) async -> ProbeEvidence {
    guard service.enabled, context.snapshot.configuration.services.contains(service),
      case .tmuxProcess(let configuration) = service.config
    else { return ProbeEvidence(tool: .unavailable(.invalidRequest)) }

    let tool: LocatedTool
    do {
      let path = context.snapshot.configuration.toolPaths.tmux
      tool = try locator.locate(
        "tmux", override: path == "auto" ? nil : URL(fileURLWithPath: path))
    } catch let error as ToolLocatorError {
      return ProbeEvidence(tool: .unavailable(error == .notFound ? .missingTool : .queryFailed))
    } catch {
      return ProbeEvidence(tool: .unavailable(.queryFailed))
    }

    do {
      let output = try await executor.execute(
        TmuxCommandBuilder.list(executable: tool.executableURL, socket: socketName))
      guard case .exited(0) = output.termination else {
        let error: DomainError
        switch output.termination {
        case .timedOut: error = .timedOut
        case .cancelled: error = .cancelled
        case .exited, .signaled: error = .queryFailed
        }
        return ProbeEvidence(tool: .value(.available), session: .unavailable(error))
      }
      guard !output.truncated, !output.outputIncomplete, !output.cleanupPending else {
        return ProbeEvidence(tool: .value(.available), session: .unavailable(.malformedOutput))
      }
      let sessions = try TmuxSessionListParser.parse(output.stdout)
      let exists = sessions.contains { $0.sessionName == configuration.tmuxSession }
      return ProbeEvidence(
        tool: .value(.available), session: .value(exists),
        ownership: .value(exists ? .external : .insufficient),
        listener: await listenerState(configuration: configuration), health: .value(.notChecked))
    } catch is TmuxProcessAdapterError {
      return ProbeEvidence(tool: .value(.available), session: .unavailable(.malformedOutput))
    } catch {
      return ProbeEvidence(tool: .value(.available), session: .unavailable(.queryFailed))
    }
  }

  public func perform(
    _ action: ServiceAction, on service: ServiceDefinition, context: ServiceContext
  ) async -> OperationOutcome {
    // Fail closed until DP-06/DP-08 and the Runner transport supply the required proofs.
    .failed(.unsupportedAction)
  }

  private func listenerState(configuration: TmuxProcessConfiguration) async
    -> Observation<ListenerState>
  {
    guard !configuration.expectedPorts.isEmpty, let portInspector else {
      return .unavailable(.notObserved)
    }
    let inspection = await portInspector.inspect()
    if let error = inspection.error { return .unavailable(error) }
    let listeners = inspection.listeners.filter {
      configuration.expectedPorts.contains(Int($0.port))
    }
    guard !listeners.isEmpty else { return .value(.absent) }
    return .value(listeners.contains { $0.identity == nil } ? .unverified : .external)
  }
}
