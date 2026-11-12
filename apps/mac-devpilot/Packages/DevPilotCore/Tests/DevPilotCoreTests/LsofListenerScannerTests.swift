import Foundation
import Testing

@testable import DevPilotCore

private actor ScannerExecutor: ProcessExecuting {
  let output: ProcessOutput
  var commands: [CommandSpec] = []
  var failure: ProcessExecutionError?

  init(_ output: ProcessOutput, failure: ProcessExecutionError? = nil) {
    self.output = output
    self.failure = failure
  }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    if let failure { throw failure }
    return output
  }
}

private let scannerBytes = Data(
  "p4242\0csynthetic listener\0u501\0\nf3\0tIPv4\0PTCP\0n127.0.0.1:43123\0TST=LISTEN\0TQR=0\0TQS=0\0\n"
    .utf8)

private func scannerOutput(
  code: Int32 = 0, stdout: Data = scannerBytes, stderr: Data = Data(),
  termination: ProcessTermination? = nil, truncated: Bool = false,
  incomplete: Bool = false, cleanup: Bool = false
) -> ProcessOutput {
  ProcessOutput(
    termination: termination ?? .exited(code), stdout: stdout, stderr: stderr,
    truncated: truncated, cleanupPending: cleanup, outputIncomplete: incomplete)
}

@Suite("controlled lsof listener scanning")
struct LsofListenerScannerTests {
  @Test func capturesFixedArgumentsAndBoundsForEachScope() async throws {
    let executor = ScannerExecutor(scannerOutput())
    let scanner = try LsofListenerScanner(executor: executor)
    for scope: PortScanScope in [.allVisible, .port(43123), .process(4242)] {
      let result = await scanner.scan(scope: scope)
      #expect(result.isReady)
      #expect(result.sockets.count == 1)
      #expect(result.scope == scope)
      #expect(result.coverage == .visibleToCurrentUser)
    }
    let commands = await executor.commands
    #expect(commands.count == 3)
    for command in commands {
      #expect(command.executableURL.path == "/usr/sbin/lsof")
      #expect(command.timeout == .seconds(3))
      #expect(command.outputLimit == 2 * 1_024 * 1_024)
      #expect(command.environment == EnvironmentDelta())
      #expect(command.arguments.contains("-F0pcuftPnT"))
      #expect(!command.arguments.contains("-w"))
    }
    #expect(
      commands[0].arguments == ["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-Ts", "-F0pcuftPnT"])
    #expect(commands[1].arguments[3] == "-iTCP:43123")
    #expect(commands[2].arguments.suffix(3) == ["-a", "-p", "4242"])
  }

  @Test func emptyMeansOnlyVerifiedNoMatchShape() async throws {
    for (code, expected): (Int32, ListenerScanStatus) in [(1, .ready), (0, .failed), (2, .failed)] {
      let result = await
        (try LsofListenerScanner(
          executor: ScannerExecutor(scannerOutput(code: code, stdout: Data()))))
        .scan(scope: .allVisible)
      #expect(result.status == expected)
      #expect(result.sockets.isEmpty)
    }
    let warning = await
      (try LsofListenerScanner(
        executor: ScannerExecutor(
          scannerOutput(code: 1, stdout: Data(), stderr: Data("permission denied: synthetic".utf8)))
      ))
      .scan(scope: .allVisible)
    #expect(warning.status == .failed)
    #expect(warning.issues.contains(.permissionDenied))
    #expect(!warning.isReady)
  }

  @Test func incompleteAndWarningOutputNeverAuthorizesAbsence() async throws {
    let outputs: [ProcessOutput] = [
      scannerOutput(truncated: true), scannerOutput(incomplete: true), scannerOutput(cleanup: true),
      scannerOutput(stderr: Data("synthetic warning".utf8)), scannerOutput(code: 1),
      scannerOutput(stdout: scannerBytes + Data("f4\0tIPv6\0".utf8)),
    ]
    for output in outputs {
      let result = await (try LsofListenerScanner(executor: ScannerExecutor(output)))
        .scan(scope: .allVisible)
      #expect(result.status == .partial)
      #expect(!result.isReady)
      #expect(result.sockets.count == 1)
      #expect(!result.issues.isEmpty)
    }
  }

  @Test func timeoutAndCancellationKeepTheirOwnStatus() async throws {
    for (termination, status, issue): (ProcessTermination, ListenerScanStatus, ScanIssue) in [
      (.timedOut, .failed, .timedOut), (.cancelled, .cancelled, .cancelled),
    ] {
      let result = await
        (try LsofListenerScanner(
          executor: ScannerExecutor(
            scannerOutput(termination: termination)))).scan(scope: .allVisible)
      #expect(result.status == status)
      #expect(result.issues.contains(issue))
      #expect(!result.isReady)
    }
  }

  @Test func invalidScopeAndAlreadyCancelledRequestDoNotExecute() async throws {
    let executor = ScannerExecutor(scannerOutput())
    let scanner = try LsofListenerScanner(executor: executor)
    for scope: PortScanScope in [.port(0), .process(0), .process(-1), .process(1)] {
      #expect(await scanner.scan(scope: scope).issues == [.invalidScope])
    }
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await scanner.scan(scope: .allVisible)
    }
    #expect(await cancelled.value.status == .cancelled)
    #expect(await executor.commands.isEmpty)
  }

  @Test func timeoutUpdatesAreValidatedAndApplyToNextCommand() async throws {
    let executor = ScannerExecutor(scannerOutput())
    #expect(throws: LsofScannerConfigurationError.invalidTimeout) {
      try LsofListenerScanner(executor: executor, scanTimeoutSeconds: 0)
    }
    let scanner = try LsofListenerScanner(executor: executor)
    try await scanner.setScanTimeoutSeconds(10)
    do {
      try await scanner.setScanTimeoutSeconds(11)
      Issue.record("Out-of-range timeout accepted")
    } catch { #expect(error as? LsofScannerConfigurationError == .invalidTimeout) }
    _ = await scanner.scan(scope: .allVisible)
    #expect(await executor.commands.first?.timeout == .seconds(10))
  }

  @Test func wrongScopeAndToolFailureStayTyped() async throws {
    let wrong = await (try LsofListenerScanner(executor: ScannerExecutor(scannerOutput())))
      .scan(scope: .process(9999))
    #expect(wrong.status == .failed)
    #expect(wrong.issues == [.invalidScope])
    #expect(wrong.sockets.isEmpty)
    let missing = await
      (try LsofListenerScanner(
        executor: ScannerExecutor(
          scannerOutput(), failure: .invalidExecutable))).scan(scope: .allVisible)
    #expect(missing.issues == [.toolUnavailable])
  }

  @Test func byteLimitIncludesBothStreams() async throws {
    let oversized = scannerOutput(
      stderr: Data(repeating: 65, count: LsofListenerParser.maximumBytes))
    let result = await (try LsofListenerScanner(executor: ScannerExecutor(oversized)))
      .scan(scope: .allVisible)
    #expect(result.status == .partial)
    #expect(result.issues.contains(.outputLimit))
  }
}
