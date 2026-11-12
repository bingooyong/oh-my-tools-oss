import Foundation

public enum LsofScannerConfigurationError: Error, Equatable, Sendable {
  case invalidTimeout, invalidWorkingDirectory
}

/// The executor must hold a CommandPolicy grant for the fixed /usr/sbin/lsof executable.
public actor LsofListenerScanner: ListenerScanning {
  private let executor: any ProcessExecuting
  private let workingDirectoryURL: URL
  private let clock: any DomainClock
  private var scanTimeoutSeconds: Int
  private let timeoutProvider: (@Sendable () async -> Int)?

  public init(
    executor: any ProcessExecuting, workingDirectoryURL: URL = URL(fileURLWithPath: "/"),
    scanTimeoutSeconds: Int = 3, clock: any DomainClock = SystemDomainClock(),
    timeoutProvider: (@Sendable () async -> Int)? = nil
  ) throws {
    guard (1...10).contains(scanTimeoutSeconds) else {
      throw LsofScannerConfigurationError.invalidTimeout
    }
    guard PathResolver.isAbsoluteFileURL(workingDirectoryURL) else {
      throw LsofScannerConfigurationError.invalidWorkingDirectory
    }
    self.executor = executor
    self.workingDirectoryURL = workingDirectoryURL
    self.scanTimeoutSeconds = scanTimeoutSeconds
    self.clock = clock
    self.timeoutProvider = timeoutProvider
  }

  /// Applies to subsequent scans. An in-flight command keeps its captured timeout.
  public func setScanTimeoutSeconds(_ seconds: Int) throws {
    guard (1...10).contains(seconds) else { throw LsofScannerConfigurationError.invalidTimeout }
    scanTimeoutSeconds = seconds
  }

  public func scan(scope: PortScanScope) async -> ListenerScanResult {
    let started = ContinuousClock.now
    guard scope.isValid else { return failure(scope, issue: .invalidScope, started: started) }
    guard !Task.isCancelled else { return failure(scope, issue: .cancelled, started: started) }
    let timeout = await timeoutProvider?() ?? scanTimeoutSeconds
    guard (1...10).contains(timeout) else {
      return failure(scope, issue: .queryFailed, started: started)
    }
    guard !Task.isCancelled else { return failure(scope, issue: .cancelled, started: started) }
    var arguments = ["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-Ts", "-F0pcuftPnT"]
    switch scope {
    case .allVisible: break
    case .port(let port): arguments[3] = "-iTCP:\(port)"
    case .process(let pid): arguments += ["-a", "-p", String(pid)]
    }
    let command = CommandSpec(
      executableURL: URL(fileURLWithPath: "/usr/sbin/lsof"), arguments: arguments,
      workingDirectoryURL: workingDirectoryURL, timeout: .seconds(timeout),
      outputLimit: LsofListenerParser.maximumBytes)
    do {
      let output = try await executor.execute(command)
      return classify(output, scope: scope, started: started)
    } catch is CancellationError {
      return failure(scope, issue: .cancelled, started: started)
    } catch {
      if Task.isCancelled { return failure(scope, issue: .cancelled, started: started) }
      let unavailable =
        (error as? ProcessExecutionError) == .invalidExecutable
        || (error as? ProcessExecutionError) == .executableNotAllowed
      return failure(scope, issue: unavailable ? .toolUnavailable : .queryFailed, started: started)
    }
  }

  private func classify(
    _ output: ProcessOutput, scope: PortScanScope, started: ContinuousClock.Instant
  )
    -> ListenerScanResult
  {
    let parsed = LsofListenerParser.parse(output.stdout)
    let sockets = parsed.sockets.filter { socket in
      switch scope {
      case .allVisible: true
      case .port(let port): socket.port == port
      case .process(let pid): socket.pid == pid
      }
    }
    var issues = parsed.issues
    func add(_ issue: ScanIssue) { if !issues.contains(issue) { issues.append(issue) } }
    if sockets.count != parsed.sockets.count { add(.invalidScope) }
    if output.truncated
      || output.stdout.count + output.stderr.count > LsofListenerParser.maximumBytes
    {
      add(.outputLimit)
    }
    if output.outputIncomplete || output.cleanupPending { add(.incomplete) }
    if !output.stderr.isEmpty {
      // Classify a bounded diagnostic in parser-only memory; never publish raw stderr.
      let diagnostic = String(decoding: output.stderr.prefix(4_096), as: UTF8.self).lowercased()
      add(
        diagnostic.contains("permission denied") || diagnostic.contains("operation not permitted")
          ? .permissionDenied : .queryFailed)
    }
    let status: ListenerScanStatus
    if Task.isCancelled || output.termination == .cancelled {
      add(.cancelled)
      status = .cancelled
    } else if output.termination == .timedOut {
      add(.timedOut)
      status = .failed
    } else {
      switch output.termination {
      case .exited(0):
        if output.stdout.isEmpty { add(.incomplete) }
      case .exited(1) where output.stdout.isEmpty && output.stderr.isEmpty:
        // Confirmed on lsof 4.91 with a still-alive owned helper after closing its sockets.
        break
      default: add(.queryFailed)
      }
      status = issues.isEmpty ? .ready : sockets.isEmpty ? .failed : .partial
    }
    return ListenerScanResult(
      scope: scope, observedAt: clock.now(), elapsed: started.duration(to: ContinuousClock.now),
      sockets: sockets,
      status: status, issues: issues)
  }

  private func failure(_ scope: PortScanScope, issue: ScanIssue, started: ContinuousClock.Instant)
    -> ListenerScanResult
  {
    ListenerScanResult(
      scope: scope, observedAt: clock.now(), elapsed: started.duration(to: ContinuousClock.now),
      sockets: [],
      status: issue == .cancelled ? .cancelled : .failed, issues: [issue])
  }
}
