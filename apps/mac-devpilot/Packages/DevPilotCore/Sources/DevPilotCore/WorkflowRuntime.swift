import CryptoKit
import Foundation

public enum WorkflowRunStatus: String, Sendable {
  case queued, running, succeeded, failed, cancelled, timedOut
}

public enum WorkflowRuntimeError: Error, Equatable, Sendable {
  case busy, disabled, unauthorized, cancelled, timedOut, invalidInput
  case unsupportedAction, invalidJSON, outputTooLarge, unknown
  case scriptFailed(String)
}

/// The history owns metadata only. Output belongs to the caller of run().
public struct WorkflowRunRecord: Equatable, Sendable {
  public let runID: UUID
  public let status: WorkflowRunStatus
  public let nodeCount: Int
  public let elapsed: Duration
  public let error: WorkflowRuntimeError?
}

public struct WorkflowRunResult: Equatable, Sendable {
  public let record: WorkflowRunRecord
  public let output: String
  public let origins: Set<ActionOrigin>
  public var status: WorkflowRunStatus { record.status }
  public var runID: UUID { record.runID }
}

public struct WorkflowExecutionContext: Sendable {
  public let runID: UUID
  public let workflowID: UUID
  public let origins: Set<ActionOrigin>
  public let variables: [String: String]
}

public protocol WorkflowActionExecuting: Sendable {
  func execute(
    _ action: WorkflowAction, input: String, context: WorkflowExecutionContext
  ) async throws -> String
}

public struct DeterministicWorkflowActionExecutor: WorkflowActionExecuting {
  public init() {}

  public func execute(
    _ action: WorkflowAction, input: String, context: WorkflowExecutionContext
  ) async throws -> String {
    try Task.checkCancellation()
    guard input.utf8.count <= WorkflowLimits.maxNodeOutputBytes else {
      throw WorkflowRuntimeError.outputTooLarge
    }
    switch action {
    case .input, .identity, .output:
      return input
    case .trimLines:
      let normalized = input.replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
      let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map { line in
        guard let last = line.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(line[...last])
      }
      return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    case .parseJSON, .formatJSON, .minifyJSON:
      guard
        let object = try? JSONSerialization.jsonObject(
          with: Data(input.utf8), options: .fragmentsAllowed)
      else { throw WorkflowRuntimeError.invalidJSON }
      if action == .parseJSON { return input }
      let options: JSONSerialization.WritingOptions =
        action == .formatJSON
        ? [.fragmentsAllowed, .prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        : [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]
      guard
        let data = try? JSONSerialization.data(withJSONObject: object, options: options)
      else { throw WorkflowRuntimeError.invalidJSON }
      return String(decoding: data, as: UTF8.self)
    case .timestamp:
      let seconds: Double
      if input.isEmpty {
        seconds = Date().timeIntervalSince1970
      } else {
        guard let value = Double(input), value.isFinite, abs(value) < 253_402_300_800 else {
          throw WorkflowRuntimeError.invalidInput
        }
        seconds = value
      }
      return ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: seconds))
    case .base64Encode:
      return Data(input.utf8).base64EncodedString()
    case .base64Decode:
      guard let decoded = BuiltInToolsEngine.decodeBase64Flexible(input),
        let text = String(data: decoded, encoding: .utf8)
      else { throw WorkflowRuntimeError.invalidInput }
      return text
    case .urlEncode:
      let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
      guard let encoded = input.addingPercentEncoding(withAllowedCharacters: allowed) else {
        throw WorkflowRuntimeError.invalidInput
      }
      return encoded
    case .urlDecode:
      guard let decoded = input.removingPercentEncoding else {
        throw WorkflowRuntimeError.invalidInput
      }
      return decoded
    case .hashSHA256:
      return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    case .runScript(let script):
      do {
        return try await script.run(input: input)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        throw WorkflowRuntimeError.scriptFailed(String(error.localizedDescription.prefix(4096)))
      }
    case .gateway:
      throw WorkflowRuntimeError.unsupportedAction
    }
  }
}

public actor WorkflowRuntime {
  private struct Grant: Equatable {
    let id = UUID()
    let digest: String
    let importID: UUID?
  }

  private struct PendingRun {
    let id: UUID
    let manifest: WorkflowManifest
    let input: String
    let grant: Grant?
    let origins: Set<ActionOrigin>
    let continuation: CheckedContinuation<WorkflowRunResult, Error>
  }

  private struct Flight {
    let run: PendingRun
    let start: ContinuousClock.Instant
    let deadline: ContinuousClock.Instant
    let task: Task<Void, Never>
    let timeout: Task<Void, Never>
    var completed = 0
    var responded = false
  }

  private let executor: any WorkflowActionExecuting
  private var active: Flight?
  private var queue: [PendingRun] = []
  private var history: [WorkflowRunRecord] = []
  private var grants: [UUID: Grant] = [:]
  private var stopped = false

  public init(executor: any WorkflowActionExecuting = DeterministicWorkflowActionExecutor()) {
    self.executor = executor
  }

  /// Called by the local review UI. A manifest's declarations are never grants.
  public func approve(
    _ manifest: WorkflowManifest, reviewedDigest: String, approvedNodeIDs: Set<UUID>,
    permissions: Set<WorkflowPermission>
  ) throws {
    guard !stopped, !reviewedDigest.isEmpty, reviewedDigest == manifest.stableDigest,
      approvedNodeIDs == Set(manifest.nodes.map(\.id)), permissions == manifest.permissions
    else { throw WorkflowRuntimeError.unauthorized }
    revoke(workflowID: manifest.id)
    grants[manifest.id] = Grant(digest: reviewedDigest, importID: manifest.importID)
  }

  public func revoke(workflowID: UUID) {
    grants[workflowID] = nil
    for pending in queue where pending.manifest.id == workflowID { cancel(runID: pending.id) }
    if let active, active.run.manifest.id == workflowID { cancel(runID: active.run.id) }
  }

  public func run(
    _ manifest: WorkflowManifest, input: String, origin: ActionOrigin = .userLiteral,
    runID: UUID = UUID()
  ) async throws -> WorkflowRunResult {
    guard !stopped else { throw WorkflowRuntimeError.disabled }
    guard !Task.isCancelled else { throw WorkflowRuntimeError.cancelled }
    guard active?.run.id != runID, !queue.contains(where: { $0.id == runID }),
      queue.count < WorkflowLimits.maxQueuedRuns
    else { throw WorkflowRuntimeError.busy }
    try validate(input: input, schema: manifest.inputSchema)
    let grant = try authorization(for: manifest)
    let result = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<WorkflowRunResult, Error>) in
        guard !Task.isCancelled else {
          continuation.resume(throwing: WorkflowRuntimeError.cancelled)
          return
        }
        queue.append(
          PendingRun(
            id: runID, manifest: manifest, input: input, grant: grant,
            origins: [origin], continuation: continuation))
        startNext()
      }
    } onCancel: {
      Task { await self.cancel(runID: runID) }
    }
    guard !Task.isCancelled else { throw WorkflowRuntimeError.cancelled }
    return result
  }

  public func cancel(runID: UUID) {
    if active?.run.id == runID {
      interrupt(with: .cancelled)
    } else if let index = queue.firstIndex(where: { $0.id == runID }) {
      let run = queue.remove(at: index)
      respond(to: run, result: .failure(.cancelled), completed: 0, elapsed: .zero)
    }
  }

  public func cancelAll() {
    for pending in queue { cancel(runID: pending.id) }
    interrupt(with: .cancelled)
  }

  public func shutdown() {
    stopped = true
    cancelAll()
    grants.removeAll()
    clearHistory()
  }

  public var activeRunID: UUID? { active?.run.id }
  public var queuedRunIDs: [UUID] { queue.map(\.id) }
  public func recentRuns() -> [WorkflowRunRecord] { history }
  public func clearHistory() { history.removeAll() }

  private func authorization(for manifest: WorkflowManifest) throws -> Grant? {
    if manifest.importID == nil && manifest.permissions.isEmpty { return nil }
    guard let grant = grants[manifest.id], grant.digest == manifest.stableDigest,
      grant.importID == manifest.importID
    else { throw WorkflowRuntimeError.unauthorized }
    return grant
  }

  private func validate(input: String, schema: [String: WorkflowInputField]) throws {
    guard !input.contains("\0"), input.utf8.count <= WorkflowLimits.maxNodeOutputBytes else {
      throw WorkflowRuntimeError.invalidInput
    }
    if schema.isEmpty { return }
    let fields: [String: String]
    if schema.count == 1, let key = schema.keys.first {
      fields = [key: input]
    } else {
      guard let decoded = try? JSONDecoder().decode([String: String].self, from: Data(input.utf8)),
        Set(decoded.keys).isSubset(of: schema.keys)
      else { throw WorkflowRuntimeError.invalidInput }
      fields = decoded
    }
    for (name, field) in schema {
      let value = fields[name] ?? ""
      if !field.required && value.isEmpty { continue }
      guard !value.isEmpty, !value.contains("\0"), value.utf8.count <= field.maxBytes else {
        throw WorkflowRuntimeError.invalidInput
      }
      if field.type == .json,
        (try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed))
          == nil
      {
        throw WorkflowRuntimeError.invalidJSON
      }
    }
  }

  private func startNext() {
    guard active == nil, !stopped else { return }
    while !queue.isEmpty {
      let run = queue.removeFirst()
      do {
        guard try authorization(for: run.manifest) == run.grant else {
          throw WorkflowRuntimeError.unauthorized
        }
      } catch {
        respond(to: run, result: .failure(.unauthorized), completed: 0, elapsed: .zero)
        continue
      }
      let start = ContinuousClock.now
      let deadline = start.advanced(by: .seconds(run.manifest.timeoutSeconds))
      let timeout = Task {
        do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
        if active?.run.id == run.id { interrupt(with: .timedOut) }
      }
      let task = Task {
        do {
          let output = try await execute(run)
          finish(.success(output))
        } catch is CancellationError {
          finish(.failure(.cancelled))
        } catch {
          finish(.failure(error as? WorkflowRuntimeError ?? .unknown))
        }
      }
      active = Flight(run: run, start: start, deadline: deadline, task: task, timeout: timeout)
      return
    }
  }

  private struct Output {
    let text: String
    let origins: Set<ActionOrigin>
  }

  private func execute(_ run: PendingRun) async throws -> Output {
    let manifest = run.manifest
    var values: [UUID: String] = [:]
    var origins = run.origins
    var bytes = 0
    for node in manifest.executionOrder {
      try Task.checkCancellation()
      guard let active, ContinuousClock.now < active.deadline else {
        throw WorkflowRuntimeError.timedOut
      }
      let inputs = manifest.edges.filter { $0.to == node.id }.compactMap { values[$0.from] }
      let input = inputs.isEmpty ? run.input : inputs.joined(separator: "\n")
      guard input.utf8.count <= WorkflowLimits.maxNodeOutputBytes else {
        throw WorkflowRuntimeError.outputTooLarge
      }
      if case .gateway = node.action, origins.contains(.fileSearch) {
        throw WorkflowRuntimeError.unauthorized
      }
      let context = WorkflowExecutionContext(
        runID: run.id, workflowID: manifest.id,
        origins: origins, variables: manifest.variables)
      let output = try await executor.execute(node.action, input: input, context: context)
      try Task.checkCancellation()
      if case .gateway = node.action { origins.insert(.modelProposal) }
      let size = output.utf8.count
      guard size <= WorkflowLimits.maxNodeOutputBytes,
        size <= WorkflowLimits.maxRunOutputBytes - bytes
      else { throw WorkflowRuntimeError.outputTooLarge }
      bytes += size
      values[node.id] = output
      self.active?.completed += 1
    }
    let parents = Set(manifest.edges.map(\.from))
    let outputs = manifest.nodes.filter { !parents.contains($0.id) }.compactMap { values[$0.id] }
    let text = outputs.joined(separator: "\n")
    guard text.utf8.count <= WorkflowLimits.maxRunOutputBytes else {
      throw WorkflowRuntimeError.outputTooLarge
    }
    return Output(text: text, origins: origins)
  }

  // Resume promptly, but keep the flight occupied until a slow executor has actually drained.
  private func interrupt(with error: WorkflowRuntimeError) {
    guard let active, !active.responded else { return }
    self.active?.responded = true
    active.task.cancel()
    active.timeout.cancel()
    respond(
      to: active.run, result: .failure(error), completed: active.completed,
      elapsed: active.start.duration(to: .now))
  }

  private func finish(_ result: Result<Output, WorkflowRuntimeError>) {
    guard let active else { return }
    active.timeout.cancel()
    if !active.responded {
      let now = ContinuousClock.now
      respond(
        to: active.run, result: now >= active.deadline ? .failure(.timedOut) : result,
        completed: active.completed, elapsed: active.start.duration(to: now))
    }
    self.active = nil
    startNext()
  }

  private func respond(
    to run: PendingRun, result: Result<Output, WorkflowRuntimeError>,
    completed: Int, elapsed: Duration
  ) {
    let status: WorkflowRunStatus
    let error: WorkflowRuntimeError?
    switch result {
    case .success:
      status = .succeeded
      error = nil
    case .failure(let failure):
      // Diagnostics belong to the caller. Never retain script output in history.
      if case .scriptFailed = failure { error = .scriptFailed("") } else { error = failure }
      switch failure {
      case .cancelled: status = .cancelled
      case .timedOut: status = .timedOut
      default: status = .failed
      }
    }
    let record = WorkflowRunRecord(
      runID: run.id, status: status, nodeCount: completed,
      elapsed: elapsed, error: error)
    history.append(record)
    if history.count > WorkflowLimits.maxRunHistory { history.removeFirst() }
    run.continuation.resume(
      with: result.map {
        WorkflowRunResult(record: record, output: $0.text, origins: $0.origins)
      })
  }
}
