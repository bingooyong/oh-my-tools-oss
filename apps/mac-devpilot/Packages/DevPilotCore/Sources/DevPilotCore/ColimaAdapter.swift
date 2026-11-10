import Foundation

public enum ColimaAdapterError: Error, Equatable, Sendable {
  case malformedList
  case malformedStatus
  case duplicateProfile
  case invalidProfile
  case commandFailed
  case invalidOperationTimeout
}

public struct ColimaProfileRecord: Equatable, Sendable {
  public let name: String
  public let status: String
  public let state: Observation<ColimaState>

  public init(name: String, status: String, state: Observation<ColimaState>) {
    self.name = name
    self.status = status
    self.state = state
  }
}

public enum ColimaListParser {
  public static func parse(_ data: Data) throws -> [ColimaProfileRecord] {
    // Colima emits no bytes when no profiles have been created.
    guard !data.isEmpty else { return [] }
    guard let text = String(data: data, encoding: .utf8) else {
      throw ColimaAdapterError.malformedList
    }
    let decoder = JSONDecoder()
    let records: [RawRecord]
    if let array = try? decoder.decode([RawRecord].self, from: data) {
      records = array
    } else {
      let lines =
        text
        .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        .map(String.init)
      guard !lines.isEmpty else { throw ColimaAdapterError.malformedList }
      records = try lines.map { line in
        guard let lineData = line.data(using: .utf8) else {
          throw ColimaAdapterError.malformedList
        }
        do { return try decoder.decode(RawRecord.self, from: lineData) } catch {
          throw ColimaAdapterError.malformedList
        }
      }
    }
    var seen = Set<String>()
    return try records.map { raw in
      guard let name = raw.name, !name.isEmpty, name.utf8.count <= 128,
        ColimaProfileName.isSafe(name), let status = raw.status, !status.isEmpty
      else { throw ColimaAdapterError.malformedList }
      let profile = try ColimaProfileName(upstreamRawValue: name)
      guard seen.insert(profile.key).inserted else { throw ColimaAdapterError.duplicateProfile }
      return ColimaProfileRecord(name: name, status: status, state: Self.state(for: status))
    }
  }

  private static func state(for status: String) -> Observation<ColimaState> {
    switch status {
    case "Running": .value(.running)
    case "Stopped": .value(.stopped)
    case "Starting": .value(.starting)
    case "Stopping": .value(.stopping)
    case "Broken": .value(.broken)
    default: .unavailable(.malformedOutput)
    }
  }

  private struct RawRecord: Decodable {
    let name: String?
    let status: String?
  }
}

public enum ColimaStatusParser {
  public static func validate(_ data: Data) throws {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard String(data: data, encoding: .utf8) != nil,
      let status = try? decoder.decode(Status.self, from: data),
      !status.displayName.isEmpty, !status.driver.isEmpty, !status.arch.isEmpty,
      !status.runtime.isEmpty, status.cpu >= 0, status.memory >= 0, status.disk >= 0
    else { throw ColimaAdapterError.malformedStatus }
  }

  // These are the typed fields emitted by Colima 0.10.1. Empty mount_type and zero
  // resources are possible when upstream cannot load ancillary instance details.
  private struct Status: Decodable {
    let displayName: String
    let driver: String
    let arch: String
    let runtime: String
    let mountType: String
    let kubernetes: Bool
    let cpu: Int
    let memory: Int64
    let disk: Int64
  }
}

public struct ColimaProfileName: Equatable, Hashable, Sendable {
  public let argument: String
  public let key: String
  public let displayName: String

  public init(rawValue: String) throws {
    guard !rawValue.isEmpty, rawValue.utf8.count <= 128, Self.isSafe(rawValue) else {
      throw ColimaAdapterError.invalidProfile
    }
    argument =
      rawValue == "default" || rawValue == "colima"
      ? "colima" : rawValue.hasPrefix("colima-") ? rawValue : "colima-\(rawValue)"
    key = argument
    displayName = Self.displayName(for: argument)
  }

  fileprivate init(upstreamRawValue rawValue: String) throws {
    guard !rawValue.isEmpty, rawValue.utf8.count <= 128, Self.isSafe(rawValue) else {
      throw ColimaAdapterError.invalidProfile
    }
    guard rawValue == "default" || rawValue == "colima" || rawValue.hasPrefix("colima-") else {
      throw ColimaAdapterError.invalidProfile
    }
    argument =
      rawValue == "default" || rawValue == "colima"
      ? "colima" : rawValue.hasPrefix("colima-") ? rawValue : "colima-\(rawValue)"
    key = argument
    displayName = Self.displayName(for: argument)
  }

  private static func displayName(for argument: String) -> String {
    argument == "colima" ? "default" : String(argument.dropFirst("colima-".count))
  }

  fileprivate static func isSafe(_ value: String) -> Bool {
    value.utf8.allSatisfy {
      $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0)
        || (97...122).contains($0)
    }
  }
}

private actor ColimaProfileLocks {
  private var active: Set<String> = []
  private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

  func acquire(_ key: String) async {
    if active.insert(key).inserted { return }
    await withCheckedContinuation { continuation in
      waiters[key, default: []].append(continuation)
    }
  }

  func release(_ key: String) {
    if var queue = waiters[key], !queue.isEmpty {
      let continuation = queue.removeFirst()
      if queue.isEmpty { waiters[key] = nil } else { waiters[key] = queue }
      continuation.resume()
      return
    }
    active.remove(key)
  }
}

public struct ColimaAdapter: ServiceAdapter, Sendable {
  public let kind: ServiceKind = .colima
  private let executor: any ProcessExecuting
  private let locator: ToolLocator
  private let workingDirectoryURL: URL
  private let clock: any DomainClock
  private let locks: ColimaProfileLocks
  private let operationTimeout: Duration

  public init(
    executor: any ProcessExecuting,
    locator: ToolLocator = try! ToolLocator(),
    workingDirectoryURL: URL = URL(fileURLWithPath: "/"),
    clock: any DomainClock = SystemDomainClock(),
    operationTimeout: Duration = .seconds(120)
  ) throws {
    guard operationTimeout > .zero, operationTimeout <= .seconds(120) else {
      throw ColimaAdapterError.invalidOperationTimeout
    }
    self.executor = executor
    self.locator = locator
    self.workingDirectoryURL = workingDirectoryURL
    self.clock = clock
    self.operationTimeout = operationTimeout
    self.locks = ColimaProfileLocks()
  }

  public func discover(context: ServiceContext) async throws -> [ServiceDefinition] {
    let tool = try locateTool(context: context)
    let output = try await execute(
      tool: tool, arguments: ["list", "--json"], timeout: .seconds(30))
    guard Self.queryError(output) == nil else {
      throw ColimaAdapterError.commandFailed
    }
    return try ColimaListParser.parse(output.stdout).map { record in
      let profile = try ColimaProfileName(rawValue: record.name)
      return ServiceDefinition(
        id: profile.key,
        name: "Colima (\(profile.displayName))",
        config: .colima(ColimaConfiguration(profile: profile.argument)))
    }
  }

  public func probe(service: ServiceDefinition, context: ServiceContext) async -> ProbeEvidence {
    guard case .colima(let configuration) = service.config,
      let profile = try? ColimaProfileName(rawValue: configuration.profile)
    else {
      return ProbeEvidence(tool: .unavailable(.missingTool))
    }
    do {
      let tool = try locateTool(context: context)
      let output = try await execute(
        tool: tool, arguments: ["list", "--json"], timeout: .seconds(30))
      if let error = Self.queryError(output) {
        return ProbeEvidence(tool: .value(.available), colima: .unavailable(error))
      }
      let records = try ColimaListParser.parse(output.stdout)
      guard
        let record = records.first(where: {
          (try? ColimaProfileName(upstreamRawValue: $0.name).key) == profile.key
        })
      else {
        if profile.key == "colima" {
          return ProbeEvidence(tool: .value(.available), colima: .value(.stopped))
        }
        return ProbeEvidence(
          tool: .value(.available), colima: .unavailable(.malformedOutput))
      }
      guard case .value(.running) = record.state else {
        return ProbeEvidence(tool: .value(.available), colima: record.state)
      }
      let detail = try await execute(
        tool: tool, arguments: ["status", "--profile", profile.argument, "--json"],
        timeout: .seconds(30))
      if let error = Self.queryError(detail) {
        return ProbeEvidence(tool: .value(.available), colima: .unavailable(error))
      }
      try ColimaStatusParser.validate(detail.stdout)
      return ProbeEvidence(tool: .value(.available), colima: record.state)
    } catch let error as ColimaAdapterError {
      return ProbeEvidence(
        tool: .value(.available),
        colima: .unavailable(
          [.malformedList, .malformedStatus, .invalidProfile, .duplicateProfile].contains(error)
            ? .malformedOutput : .queryFailed))
    } catch let error as ToolLocatorError {
      return ProbeEvidence(tool: error == .notFound ? .value(.missing) : .unavailable(.queryFailed))
    } catch is CancellationError {
      return ProbeEvidence(tool: .value(.available), colima: .unavailable(.cancelled))
    } catch {
      return ProbeEvidence(tool: .value(.available), colima: .unavailable(.queryFailed))
    }
  }

  public func supportedActions(for service: ServiceDefinition) -> Set<ServiceAction> {
    service.kind == .colima ? [.start, .stop, .restart, .refresh, .details] : []
  }

  public func perform(
    _ action: ServiceAction, on service: ServiceDefinition, context: ServiceContext
  ) async -> OperationOutcome {
    guard case .colima(let configuration) = service.config,
      let profile = try? ColimaProfileName(rawValue: configuration.profile),
      [.start, .stop, .restart].contains(action)
    else { return .failed(.unsupportedAction) }
    guard let tool = try? locateTool(context: context) else {
      return .failed(.missingTool)
    }
    await locks.acquire(profile.key)
    defer { Task { await locks.release(profile.key) } }
    for operation in action == .restart ? [ServiceAction.stop, .start] : [action] {
      do {
        let output = try await execute(
          tool: tool, arguments: [operation.rawValue, "--profile", profile.argument],
          timeout: operationTimeout)
        guard output.termination == .exited(0), !output.cleanupPending, !output.outputIncomplete
        else {
          _ = await probe(service: service, context: context)
          if case .timedOut = output.termination { return .failed(.timedOut) }
          if case .cancelled = output.termination { return .cancelled }
          return .failed(.queryFailed)
        }
        let evidence = await probe(service: service, context: context)
        guard case .value(let state) = evidence.colima else {
          return .failed(evidence.colima.error ?? .queryFailed)
        }
        let expected: ColimaState = operation == .start ? .running : .stopped
        guard state == expected else { return .failed(.contradictoryEvidence) }
      } catch {
        _ = await probe(service: service, context: context)
        return error is CancellationError ? .cancelled : .failed(.queryFailed)
      }
    }
    return .succeeded(exitCode: 0)
  }

  private func locateTool(context: ServiceContext) throws -> LocatedTool {
    let configured = context.snapshot.configuration.toolPaths.colima
    if configured == "auto" { return try locator.locate("colima") }
    return try locator.locate("colima", override: URL(fileURLWithPath: configured))
  }

  private static func queryError(_ output: ProcessOutput) -> DomainError? {
    switch output.termination {
    case .timedOut: return .timedOut
    case .cancelled: return .cancelled
    case .exited(0):
      return output.truncated || output.outputIncomplete || output.cleanupPending
        ? .malformedOutput : nil
    default: return .queryFailed
    }
  }

  private func execute(tool: LocatedTool, arguments: [String], timeout: Duration) async throws
    -> ProcessOutput
  {
    try await executor.execute(
      CommandSpec(
        executableURL: tool.executableURL, arguments: arguments,
        workingDirectoryURL: workingDirectoryURL, timeout: timeout))
  }
}
