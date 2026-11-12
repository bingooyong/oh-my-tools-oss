import Foundation
import Testing

@testable import DevPilotCore

private actor DshFakeExecutor: ProcessExecuting {
  private let tmux: ProcessOutput
  private let lsof: ProcessOutput
  private let fails: Bool
  private let lsofMissing: Bool
  private(set) var commands: [CommandSpec] = []

  init(
    tmux: ProcessOutput = dshOutput("$1|dshweb\n"),
    lsof: ProcessOutput = dshOutput(
      "p42\0cnode\0u501\0\nf3\0tIPv4\0PTCP\0n127.0.0.1:43123\0TST=LISTEN\0\n"),
    fails: Bool = false, lsofMissing: Bool = false
  ) {
    self.tmux = tmux
    self.lsof = lsof
    self.fails = fails
    self.lsofMissing = lsofMissing
  }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    if fails { throw ProcessExecutionError.launchFailed }
    if lsofMissing && !command.arguments.contains("list-sessions") {
      throw ProcessExecutionError.invalidExecutable
    }
    return command.arguments.contains("list-sessions") ? tmux : lsof
  }
}

private actor DshFakeHTTP: LoopbackHTTPProbing {
  let observation: LoopbackHTTPObservation
  private(set) var ports: [UInt16] = []

  init(_ observation: LoopbackHTTPObservation = .init(statusCode: 200)) {
    self.observation = observation
  }

  func probe(port: UInt16) async -> LoopbackHTTPObservation {
    ports.append(port)
    return observation
  }
}

private struct DshClock: DomainClock {
  func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) }
}

private func dshOutput(
  _ text: String, stderr: String = "", termination: ProcessTermination = .exited(0),
  truncated: Bool = false, cleanupPending: Bool = false, outputIncomplete: Bool = false
) -> ProcessOutput {
  ProcessOutput(
    termination: termination, stdout: Data(text.utf8), stderr: Data(stderr.utf8),
    truncated: truncated, cleanupPending: cleanupPending, outputIncomplete: outputIncomplete)
}

private func dshMonitor(
  executor: DshFakeExecutor = DshFakeExecutor(), http: DshFakeHTTP = DshFakeHTTP(),
  tmuxExecutableURL: URL? = URL(fileURLWithPath: "/usr/bin/true"),
  inventory: (any PortInventoryProviding)? = nil
) throws -> DshStatusMonitor {
  DshStatusMonitor(
    executor: executor, locator: try ToolLocator(searchDirectories: []), clock: DshClock(),
    httpProbe: http, socketName: "devpilot-dsh-fixture", port: 43123,
    tmuxExecutableURL: tmuxExecutableURL, inventory: inventory)
}

@Suite("dsh independent read-only status")
struct DshStatusMonitorTests {
  @Test func queryUsesOnlyReadOnlyBoundedCommands() async throws {
    let executor = DshFakeExecutor()
    let http = DshFakeHTTP()
    let status = await (try dshMonitor(executor: executor, http: http)).refresh()
    #expect(status.session == .present)
    #expect(status.port == .present)
    #expect(status.listenerPIDs == [42])
    #expect(status.httpStatus == 200)
    #expect(status.httpError == nil)
    #expect(status.checkedAt == DshClock().now())
    #expect(await http.ports == [43123])
    let commands = await executor.commands
    #expect(commands.count == 2)
    #expect(
      commands.contains {
        $0.arguments == [
          "-f", "/dev/null", "-L", "devpilot-dsh-fixture", "-N", "list-sessions", "-F",
          "#{session_id}|#{session_name}",
        ]
      })
    #expect(
      commands.contains {
        $0.arguments == ["-nP", "+c", "0", "-iTCP:43123", "-sTCP:LISTEN", "-Ts", "-F0pcuftPnT"]
      })
    #expect(commands.allSatisfy { $0.timeout <= .seconds(10) })
    #expect(commands.first { $0.arguments.contains("-F0pcuftPnT") }?.outputLimit == 2_097_152)
  }

  @Test func missingToolsDoNotSuppressIndependentHTTP() async throws {
    let executor = DshFakeExecutor(lsofMissing: true)
    let status = await (try dshMonitor(executor: executor, tmuxExecutableURL: nil)).refresh()
    #expect(status.session == .notInstalled)
    #expect(status.port == .notInstalled)
    #expect(status.listenerPIDs.isEmpty)
    #expect(status.httpStatus == 200)
    #expect(await executor.commands.count == 1)
  }

  @Test func sessionNamesMustMatchExactly() async throws {
    for name in ["dshweb2", "dshweb-backup", "dsh", "other"] {
      let executor = DshFakeExecutor(tmux: dshOutput("$12|\(name)\n"))
      let status = await (try dshMonitor(executor: executor)).refresh()
      #expect(status.session == .absent)
      #expect(status.port == .present)
      #expect(status.httpStatus == 200)
    }
  }

  @Test func onlyKnownMissingServerDiagnosticsMeanAbsent() async throws {
    for diagnostic in [
      "no sessions\n",
      "no server running on /private/tmp/tmux-501/devpilot-dsh-fixture\n",
      "error connecting to /private/tmp/tmux-501/devpilot-dsh-fixture (No such file or directory)\n",
    ] {
      let executor = DshFakeExecutor(
        tmux: dshOutput("", stderr: diagnostic, termination: .exited(1)))
      #expect(await (try dshMonitor(executor: executor)).refresh().session == .absent)
    }
    for diagnostic in [
      "", "permission denied\n", "no server running on /tmp/wrong-socket\n",
      "no server running on /tmp/devpilot-dsh-fixture\nextra\n",
      "error connecting to /tmp/devpilot-dsh-fixture (Permission denied)\n",
    ] {
      let executor = DshFakeExecutor(
        tmux: dshOutput("", stderr: diagnostic, termination: .exited(1)))
      #expect(await (try dshMonitor(executor: executor)).refresh().session == .unknown)
    }
  }

  @Test func incompleteFailedOrMalformedSessionQueryRemainsUnknown() async throws {
    let outputs = [
      dshOutput(""), dshOutput("dshweb\n"), dshOutput("$1|dshweb"),
      dshOutput("$1|dshweb\n", stderr: "warning\n"),
      dshOutput("$1|dshweb\n", truncated: true),
      dshOutput("$1|dshweb\n", outputIncomplete: true),
      dshOutput("$1|dshweb\n", cleanupPending: true),
      dshOutput("", stderr: "no sessions\n", termination: .exited(1), truncated: true),
      dshOutput("$1|dshweb\n", termination: .timedOut),
      dshOutput("$1|dshweb\n", termination: .cancelled),
      dshOutput("$1|dshweb\n", termination: .signaled(15)),
    ]
    for output in outputs {
      let status = await (try dshMonitor(executor: DshFakeExecutor(tmux: output))).refresh()
      #expect(status.session == .unknown)
      #expect(status.port == .present)
      #expect(status.httpStatus == 200)
    }
  }

  @Test func noListenersRequiresTheExactEmptyExitOneResult() async throws {
    let status = await
      (try dshMonitor(
        executor: DshFakeExecutor(lsof: dshOutput("", termination: .exited(1))))).refresh()
    #expect(status.port == .absent)
    #expect(status.listenerPIDs.isEmpty)
    for output in [
      dshOutput(""), dshOutput("", stderr: "warning\n", termination: .exited(1)),
      dshOutput("", termination: .exited(2)), dshOutput("", termination: .timedOut),
      dshOutput("", termination: .cancelled), dshOutput("", termination: .signaled(15)),
      dshOutput("", termination: .exited(1), truncated: true),
      dshOutput("", termination: .exited(1), outputIncomplete: true),
      dshOutput("", termination: .exited(1), cleanupPending: true),
      dshOutput("p42\nf3\nn127.0.0.1:43123\n", termination: .exited(1)),
    ] {
      let status = await (try dshMonitor(executor: DshFakeExecutor(lsof: output))).refresh()
      #expect(status.port == .unknown)
      #expect(status.listenerPIDs.isEmpty)
      #expect(status.session == .present)
    }
  }

  @Test func executionAndHTTPFailuresRemainIndependent() async throws {
    let http = DshFakeHTTP(.init(error: .timedOut))
    let status = await (try dshMonitor(http: http)).refresh()
    #expect(status.session == .present)
    #expect(status.port == .present)
    #expect(status.httpStatus == nil)
    #expect(status.httpError == .timedOut)
    let failed = await (try dshMonitor(executor: DshFakeExecutor(fails: true))).refresh()
    #expect(failed.session == .unknown)
    #expect(failed.port == .unknown)
    #expect(failed.httpStatus == 200)
  }

  @Test func sharedInventoryIsTheOnlyListenerSource() async throws {
    let socket = PortSocketObservation(
      pid: 72, uid: 501, processName: "fixture", fileDescriptor: "4",
      address: "127.0.0.1", port: 43123, family: .ipv4)
    let inventory = DshMonitorInventory(sockets: [socket])
    let executor = DshFakeExecutor()
    let result = await (try dshMonitor(executor: executor, inventory: inventory)).refresh()
    #expect(result.session == .present)
    #expect(result.port == .present)
    #expect(result.listenerPIDs == [72])
    #expect(await executor.commands.count == 1)
    #expect(await inventory.queries == [.port(43123)])
  }

  @Test func partialStaleAndWrongScopeNeverProvePresenceOrAbsence() async throws {
    for scenario in 0..<4 {
      let inventory = DshMonitorInventory(
        sockets: [], status: scenario == 0 ? .partial : .ready,
        stale: scenario == 1, scope: scenario == 2 ? .allVisible : .port(43123),
        issues: scenario == 3 ? [.permissionDenied] : [])
      let status = await (try dshMonitor(inventory: inventory)).refresh()
      #expect(status.port == .unknown)
      #expect(status.listenerPIDs.isEmpty)
      #expect(status.session == .present)
      #expect(status.httpStatus == 200)
    }
  }
}

private actor DshMonitorInventory: PortInventoryProviding {
  let sockets: [PortSocketObservation]
  let status: ListenerScanStatus
  let stale: Bool
  let scope: PortScanScope
  let issues: [ScanIssue]
  private(set) var queries: [PortScanScope] = []

  init(
    sockets: [PortSocketObservation], status: ListenerScanStatus = .ready, stale: Bool = false,
    scope: PortScanScope = .port(43123), issues: [ScanIssue] = []
  ) {
    self.sockets = sockets
    self.status = status
    self.stale = stale
    self.scope = scope
    self.issues = issues
  }

  func snapshot(refresh: Bool, scope requested: PortScanScope) async -> PortScanSnapshot {
    queries.append(requested)
    #expect(refresh)
    return PortScanSnapshot(
      result: ListenerScanResult(
        scope: scope, observedAt: Date(), elapsed: .zero, sockets: sockets,
        status: status, issues: issues), generation: 1, isStale: stale)
  }
}
