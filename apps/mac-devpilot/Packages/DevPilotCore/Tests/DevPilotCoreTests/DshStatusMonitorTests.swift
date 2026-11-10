import Foundation
import Testing

@testable import DevPilotCore

private actor DshFakeExecutor: ProcessExecuting {
  private let tmux: ProcessOutput
  private let lsof: ProcessOutput
  private let fails: Bool
  private(set) var commands: [CommandSpec] = []

  init(
    tmux: ProcessOutput = dshOutput("$1|dshweb\n"),
    lsof: ProcessOutput = dshOutput("p42\nf3\nn127.0.0.1:43123\n"), fails: Bool = false
  ) {
    self.tmux = tmux
    self.lsof = lsof
    self.fails = fails
  }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    if fails { throw ProcessExecutionError.launchFailed }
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
  lsofExecutableURL: URL = URL(fileURLWithPath: "/usr/bin/true")
) throws -> DshStatusMonitor {
  DshStatusMonitor(
    executor: executor, locator: try ToolLocator(searchDirectories: []), clock: DshClock(),
    httpProbe: http, socketName: "devpilot-dsh-fixture", port: 43123,
    tmuxExecutableURL: tmuxExecutableURL, lsofExecutableURL: lsofExecutableURL)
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
        $0.arguments == ["-nP", "-a", "-iTCP:43123", "-sTCP:LISTEN", "-Fpn"]
      })
    #expect(commands.allSatisfy { $0.timeout <= .seconds(10) && $0.outputLimit == 65_536 })
  }

  @Test func missingToolsDoNotSuppressIndependentHTTP() async throws {
    let executor = DshFakeExecutor()
    let status = await
      (try dshMonitor(
        executor: executor, tmuxExecutableURL: nil,
        lsofExecutableURL: URL(fileURLWithPath: "/devpilot-missing-fixture/lsof"))).refresh()
    #expect(status.session == .notInstalled)
    #expect(status.port == .notInstalled)
    #expect(status.listenerPIDs.isEmpty)
    #expect(status.httpStatus == 200)
    #expect(await executor.commands.isEmpty)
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

  @Test func listenerParserDeduplicatesPIDsAndAcceptsNumericAddresses() throws {
    let text = """
      p42
      f3
      n127.0.0.1:43123
      f4
      n[::1]:43123
      p21
      f9
      n*:43123
      f10
      n[fe80::1%lo0]:43123

      """
    #expect(try DshListenerParser.parse(Data(text.utf8), port: 43123) == [21, 42])
  }

  @Test func listenerParserRejectsPartialUnknownAndWrongPortRecords() {
    let invalid = [
      "", "p42\n", "p42\nf3\n", "p42\nf3\nn127.0.0.1:43123",
      "p42\nn127.0.0.1:43123\n", "n127.0.0.1:43123\n", "f3\nn*:43123\n",
      "p42\nf3\nn127.0.0.1:43123\n\n", "p42\nf3\nf4\nn*:43123\n",
      "p42\nf3\nn*:43123\np43\n", "p42\np43\nf3\nn*:43123\n",
      "p42\nf3\nnlocalhost:43123\n", "p42\nf3\nn127.0.0.1:43124\n",
      "p42\nf3\nn127.0.0.1:043123\n", "p42\nf3\nn999.0.0.1:43123\n",
      "p42\nf3\nn[bad]:43123\n", "p42\nf3\nn[::1%]:43123\n",
      "p42\nf3\nn[::1%bad/name]:43123\n", "p0\nf3\nn*:43123\n",
      "p-42\nf3\nn*:43123\n", "p042\nf3\nn*:43123\n",
      "p2147483648\nf3\nn*:43123\n", "p42\nf-3\nn*:43123\n",
      "p42\nf03\nn*:43123\n", "p42\ncfixture\nf3\nn*:43123\n",
    ]
    for text in invalid {
      #expect(throws: DomainError.malformedOutput) {
        try DshListenerParser.parse(Data(text.utf8), port: 43123)
      }
    }
    for data in [Data([0xFF, 0x0A]), Data(repeating: 0x41, count: 65_537)] {
      #expect(throws: DomainError.malformedOutput) {
        try DshListenerParser.parse(data, port: 43123)
      }
    }
  }
}
