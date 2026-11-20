import Darwin
import Dispatch
import Foundation

/// Executes only a CommandPolicy-approved process. It never invokes a shell or inherits
/// the caller's complete environment.
public struct ProcessExecutor: ProcessExecuting, Sendable {
  private let policy: CommandPolicy
  private let baseEnvironment: [String: String]
  private let terminationGrace: Duration
  private let drainGrace: Duration

  public init(
    policy: CommandPolicy,
    baseEnvironment: [String: String],
    terminationGrace: Duration = .seconds(1),
    drainGrace: Duration = .seconds(1)
  ) {
    self.policy = policy
    self.baseEnvironment = baseEnvironment
    self.terminationGrace = terminationGrace
    self.drainGrace = drainGrace
  }

  public func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    guard terminationGrace > .zero, terminationGrace <= .seconds(1), drainGrace > .zero,
      drainGrace <= .seconds(1)
    else { throw ProcessExecutionError.invalidCommand }
    try CommandPolicy.validateEnvironment(baseEnvironment)
    let normalized = try policy.validate(command)
    let environment = try mergedEnvironment(for: normalized)
    try CommandPolicy.validateEnvironment(environment)
    try policy.validateRuntime(for: normalized, environment: environment)
    let session = ProcessSession(
      command: normalized, environment: environment, terminationGrace: terminationGrace,
      drainGrace: drainGrace)

    return try await withTaskCancellationHandler {
      // Validate again immediately before launch so an executable replacement is not used
      // merely because it passed an earlier validation.
      _ = try policy.validate(normalized)
      guard try await session.start() else {
        return .init(termination: .cancelled, stdout: Data(), stderr: Data(), truncated: false)
      }
      return await session.wait(
        timeout: normalized.timeout,
        terminationGrace: terminationGrace,
        drainGrace: drainGrace)
    } onCancel: {
      session.requestCancellation()
    }
  }

  private func mergedEnvironment(for command: CommandSpec) throws -> [String: String] {
    var result = baseEnvironment
    for key in command.environment.unset { result.removeValue(forKey: key) }
    for (key, value) in command.environment.set { result[key] = value }
    guard result.allSatisfy({ !$0.key.contains("\0") && !$0.value.contains("\0") }) else {
      throw ProcessExecutionError.invalidCommand
    }
    return result
  }
}

private final class ProcessSession: @unchecked Sendable {
  private let command: CommandSpec
  private let environment: [String: String]
  private let lock = NSLock()
  private let process = Process()
  private let stdout = Pipe()
  private let stderr = Pipe()
  private let output: BoundedOutput
  private let stdoutDrainer: StreamDrainer
  private let stderrDrainer: StreamDrainer
  private var launched = false
  private var ownedPID: Int32?
  private var processIdentity: ProcessIdentityStamp?
  private var cancellationRequested = false
  private var exit: (Process.TerminationReason, Int32)?
  private var stdoutEnd: StreamEnd?
  private var stderrEnd: StreamEnd?
  private var supervisionExitWaiter: CheckedContinuation<Void, Never>?
  private var requestedTermination: ProcessTermination?
  private var continuation: CheckedContinuation<ProcessOutput, Never>?
  private var timeoutTask: Task<Void, Never>?
  private var graceTask: Task<Void, Never>?
  private var drainTask: Task<Void, Never>?
  private var supervisionTask: Task<Void, Never>?
  private var drainScheduled = false
  private var activeTerminationGrace: Duration = .seconds(1)
  private var activeDrainGrace: Duration = .seconds(1)
  private var pendingCompletion: (cleanupPending: Bool, outputIncomplete: Bool)?
  private var returned = false

  init(
    command: CommandSpec, environment: [String: String], terminationGrace: Duration,
    drainGrace: Duration
  ) {
    self.command = command
    self.environment = environment
    activeTerminationGrace = terminationGrace
    activeDrainGrace = drainGrace
    let output = BoundedOutput(limit: command.outputLimit)
    self.output = output
    stdoutDrainer = StreamDrainer(
      handle: stdout.fileHandleForReading, stream: .stdout, output: output)
    stderrDrainer = StreamDrainer(
      handle: stderr.fileHandleForReading, stream: .stderr, output: output)
    stdoutDrainer.onEnd = { [weak self] end in self?.streamEnded(.stdout, end: end) }
    stderrDrainer.onEnd = { [weak self] end in self?.streamEnded(.stderr, end: end) }
  }

  func start() async throws -> Bool {
    let wasCancelled = Task.isCancelled
    return try await Task.detached(priority: .userInitiated) { [self] in
      if wasCancelled {
        requestCancellation()
        return false
      }
      return try startBlocking()
    }.value
  }

  private func startBlocking() throws -> Bool {
    lock.lock()
    let cancelledBeforeLaunch = cancellationRequested
    lock.unlock()
    guard !cancelledBeforeLaunch else { return false }
    process.executableURL = command.executableURL
    process.arguments = command.arguments
    process.currentDirectoryURL = command.workingDirectoryURL
    process.environment = environment
    process.standardOutput = stdout
    process.standardError = stderr
    do {
      try stdoutDrainer.start()
      try stderrDrainer.start()
      process.terminationHandler = { [weak self] task in
        self?.processExited(reason: task.terminationReason, status: task.terminationStatus)
      }
      lock.lock()
      guard !cancellationRequested else {
        lock.unlock()
        stdoutDrainer.stop()
        stderrDrainer.stop()
        return false
      }
      do {
        try process.run()
      } catch {
        lock.unlock()
        throw error
      }
      launched = true
      ownedPID = process.processIdentifier
      processIdentity = ProcessIdentityStamp.read(for: process.processIdentifier)
      let shouldTerminate = cancellationRequested
      lock.unlock()
      if shouldTerminate {
        beginTermination(
          .cancelled, grace: configuredTerminationGrace(), drainGrace: configuredDrainGrace())
      }
      return true
    } catch {
      stdoutDrainer.stop()
      stderrDrainer.stop()
      throw ProcessExecutionError.launchFailed
    }
  }

  func requestCancellation() {
    lock.lock()
    cancellationRequested = true
    let shouldTerminate = launched && process.isRunning && (ownedPID ?? 0) > 0
    lock.unlock()
    if shouldTerminate {
      beginTermination(
        .cancelled, grace: configuredTerminationGrace(), drainGrace: configuredDrainGrace())
    }
  }

  func wait(timeout: Duration, terminationGrace: Duration, drainGrace: Duration) async
    -> ProcessOutput
  {
    await withCheckedContinuation { continuation in
      lock.lock()
      self.continuation = continuation
      activeTerminationGrace = terminationGrace
      activeDrainGrace = drainGrace
      let shouldCancel = cancellationRequested
      let pending = self.pendingCompletion
      lock.unlock()
      if let pending {
        finish(
          cleanupPending: pending.cleanupPending,
          outputIncomplete: pending.outputIncomplete)
        return
      }
      if shouldCancel {
        beginTermination(.cancelled, grace: terminationGrace, drainGrace: drainGrace)
      } else {
        let task = Task.detached(priority: .utility) { [weak self] in
          do { try await Task.sleep(for: timeout) } catch { return }
          self?.beginTermination(.timedOut, grace: terminationGrace, drainGrace: drainGrace)
        }
        lock.lock()
        timeoutTask = task
        lock.unlock()
      }
      evaluate(drainGrace: drainGrace)
    }
  }

  private func processExited(reason: Process.TerminationReason, status: Int32) {
    lock.lock()
    exit = (reason, status)
    let waiter = supervisionExitWaiter
    supervisionExitWaiter = nil
    lock.unlock()
    waiter?.resume()
    evaluate(drainGrace: configuredDrainGrace())
  }

  private func streamEnded(_ stream: OutputStream, end: StreamEnd) {
    lock.lock()
    switch stream {
    case .stdout: stdoutEnd = end
    case .stderr: stderrEnd = end
    }
    lock.unlock()
    evaluate(drainGrace: configuredDrainGrace())
  }

  private func configuredDrainGrace() -> Duration {
    lock.lock()
    defer { lock.unlock() }
    return activeDrainGrace
  }

  private func configuredTerminationGrace() -> Duration {
    lock.lock()
    defer { lock.unlock() }
    return activeTerminationGrace
  }

  /// The PID comes only from this held Process after run(). A positive PID avoids
  /// process-group semantics; this executor never uses Process.terminate(), which
  /// Foundation documents as signaling subtasks too.
  private func beginTermination(
    _ termination: ProcessTermination, grace: Duration = .seconds(1),
    drainGrace: Duration = .seconds(1)
  ) {
    lock.lock()
    guard requestedTermination == nil, exit == nil, !returned else {
      lock.unlock()
      return
    }
    requestedTermination = termination
    lock.unlock()
    sendTerminationSignalIfOwned()
    let task = Task.detached(priority: .utility) { [weak self] in
      do { try await Task.sleep(for: grace) } catch { return }
      self?.terminationGraceElapsed(drainGrace: drainGrace)
    }
    lock.lock()
    graceTask = task
    lock.unlock()
  }

  private func terminationGraceElapsed(drainGrace: Duration) {
    lock.lock()
    let stillRunning = exit == nil
    lock.unlock()
    guard stillRunning else {
      evaluate(drainGrace: drainGrace)
      return
    }
    let supervision = Task.detached(priority: .utility) { [self] in
      await waitForProcessExit()
      do { try await Task.sleep(for: drainGrace) } catch { return }
      stdoutDrainer.stop()
      stderrDrainer.stop()
    }
    lock.lock()
    supervisionTask = supervision
    lock.unlock()
    finish(cleanupPending: true, outputIncomplete: true)
  }

  /// Keep the session and its pipe drainers alive after a bounded timeout return.
  /// `Process.terminationHandler` is the authoritative exit notification, so a
  /// TERM-resistant child does not require a recurring `isRunning` check.
  private func waitForProcessExit() async {
    await withCheckedContinuation { continuation in
      lock.lock()
      if exit != nil {
        lock.unlock()
        continuation.resume()
        return
      }
      supervisionExitWaiter = continuation
      lock.unlock()
    }
  }

  private func evaluate(drainGrace: Duration) {
    lock.lock()
    let hasExited = exit != nil
    let streamsFinished = stdoutEnd != nil && stderrEnd != nil
    let streamsIncomplete = stdoutEnd == .incomplete || stderrEnd == .incomplete
    let hasReturned = returned
    lock.unlock()
    guard hasExited, !hasReturned else { return }
    if streamsFinished {
      finish(
        cleanupPending: false,
        outputIncomplete: streamsIncomplete)
    } else {
      lock.lock()
      guard !drainScheduled else {
        lock.unlock()
        return
      }
      drainScheduled = true
      lock.unlock()
      let task = Task.detached(priority: .utility) { [weak self] in
        do { try await Task.sleep(for: drainGrace) } catch { return }
        self?.drainGraceElapsed()
      }
      lock.lock()
      drainTask = task
      lock.unlock()
    }
  }

  private func drainGraceElapsed() {
    stdoutDrainer.stop()
    stderrDrainer.stop()
    finish(cleanupPending: false, outputIncomplete: true)
  }

  private func finish(cleanupPending: Bool, outputIncomplete: Bool) {
    lock.lock()
    guard !returned else {
      lock.unlock()
      return
    }
    guard let continuation else {
      pendingCompletion = (cleanupPending, outputIncomplete)
      lock.unlock()
      return
    }
    returned = true
    self.continuation = nil
    let timeoutTask = timeoutTask
    let graceTask = graceTask
    let drainTask = drainTask
    self.timeoutTask = nil
    self.graceTask = nil
    self.drainTask = nil
    let requestedTermination = requestedTermination
    let exit = exit
    lock.unlock()
    timeoutTask?.cancel()
    graceTask?.cancel()
    drainTask?.cancel()
    let termination: ProcessTermination
    if let requestedTermination {
      termination = requestedTermination
    } else if let exit {
      termination = exit.0 == .exit ? .exited(exit.1) : .signaled(exit.1)
    } else {
      termination = .cancelled
    }
    let captured = output.snapshot()
    continuation.resume(
      returning: ProcessOutput(
        termination: termination, stdout: captured.stdout, stderr: captured.stderr,
        truncated: captured.truncated, cleanupPending: cleanupPending,
        outputIncomplete: outputIncomplete))
  }

  private func sendTerminationSignalIfOwned() {
    lock.lock()
    let pid = ownedPID
    let identity = processIdentity
    let isRunning = process.isRunning
    lock.unlock()
    guard let pid, pid > 0, isRunning, let identity,
      let freshIdentity = ProcessIdentityStamp.read(for: pid), freshIdentity == identity
    else {
      return
    }
    _ = Darwin.kill(pid, SIGTERM)
  }
}

private enum OutputStream: Sendable {
  case stdout, stderr
}

private enum StreamEnd: Sendable, Equatable {
  case complete, incomplete
}

/// Holds at most the configured total output budget while dispatch readers continue to drain pipes.
private final class BoundedOutput: @unchecked Sendable {
  private let limit: Int
  private let lock = NSLock()
  private var stdout = Data()
  private var stderr = Data()
  private var capturedCount = 0
  private var truncated = false

  init(limit: Int) {
    self.limit = limit
  }

  func append(_ data: Data, to stream: OutputStream) {
    guard !data.isEmpty else { return }
    lock.lock()
    defer { lock.unlock() }
    let count = min(data.count, max(0, limit - capturedCount))
    if count > 0 {
      switch stream {
      case .stdout: stdout.append(data.prefix(count))
      case .stderr: stderr.append(data.prefix(count))
      }
      capturedCount += count
    }
    if count < data.count { truncated = true }
  }

  func snapshot() -> (stdout: Data, stderr: Data, truncated: Bool) {
    lock.lock()
    defer { lock.unlock() }
    return (stdout, stderr, truncated)
  }
}

private final class StreamDrainer: @unchecked Sendable {
  private let handle: FileHandle
  private let stream: OutputStream
  private let output: BoundedOutput
  private let lock = NSLock()
  private var channel: DispatchIO?
  private var ended: StreamEnd?
  var onEnd: (@Sendable (StreamEnd) -> Void)?

  init(handle: FileHandle, stream: OutputStream, output: BoundedOutput) {
    self.handle = handle
    self.stream = stream
    self.output = output
  }

  func start() throws {
    let descriptor = Darwin.fcntl(handle.fileDescriptor, F_DUPFD_CLOEXEC, 0)
    guard descriptor >= 0 else { throw ProcessExecutionError.ioFailed }
    do {
      try handle.close()
    } catch {
      _ = Darwin.close(descriptor)
      throw ProcessExecutionError.ioFailed
    }
    let queue = DispatchQueue(label: "DevPilotCore.ProcessExecutor.\(stream)")
    let channel = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: queue) {
      [weak self] _ in
      _ = Darwin.close(descriptor)
      self?.channelClosed()
    }
    channel.setLimit(highWater: 16_384)
    channel.setLimit(lowWater: 1)
    lock.lock()
    self.channel = channel
    lock.unlock()
    channel.read(offset: 0, length: .max, queue: queue) { [weak self] done, data, error in
      guard let self else { return }
      if let data { output.append(Data(data), to: stream) }
      if done { finish(error == 0 ? .complete : .incomplete) }
    }
  }

  func stop() {
    lock.lock()
    let channel = channel
    lock.unlock()
    channel?.close(flags: .stop)
  }

  private func finish(_ result: StreamEnd) {
    lock.lock()
    guard ended == nil else {
      lock.unlock()
      return
    }
    ended = result
    let channel = channel
    lock.unlock()
    channel?.close()
  }

  /// EOF is not cleanup completion. DispatchIO runs this only after queued reads
  /// finish and the duplicated pipe descriptor has been closed above. Announcing
  /// a stream end earlier lets a successful execute() return with its pipes open.
  private func channelClosed() {
    lock.lock()
    let result = ended ?? .incomplete
    ended = result
    channel = nil
    lock.unlock()
    onEnd?(result)
  }
}

private struct ProcessIdentityStamp: Equatable, Sendable {
  let startSeconds: UInt64
  let startMicroseconds: UInt64

  static func read(for pid: Int32) -> ProcessIdentityStamp? {
    var info = proc_bsdinfo()
    let size = proc_pidinfo(
      pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
    guard size == MemoryLayout<proc_bsdinfo>.size else { return nil }
    guard info.pbi_start_tvsec > 0 else { return nil }
    return ProcessIdentityStamp(
      startSeconds: info.pbi_start_tvsec,
      startMicroseconds: info.pbi_start_tvusec)
  }
}
