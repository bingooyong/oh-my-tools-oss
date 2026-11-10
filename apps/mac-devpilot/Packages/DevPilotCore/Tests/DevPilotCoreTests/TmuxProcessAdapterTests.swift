import Foundation
import Testing

@testable import DevPilotCore

private actor TmuxFakeExecutor: ProcessExecuting {
  let output: ProcessOutput
  private(set) var commands: [CommandSpec] = []

  init(output: ProcessOutput = tmuxOutput("$1|devpilot-fixture\n")) { self.output = output }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    return output
  }
}

private actor TmuxPorts: PortInspecting {
  let inspection: PortInspection
  private(set) var calls = 0

  init(_ inspection: PortInspection = .init(listeners: [])) { self.inspection = inspection }

  func inspect() async -> PortInspection {
    calls += 1
    return inspection
  }
}

private func tmuxOutput(
  _ text: String, termination: ProcessTermination = .exited(0), truncated: Bool = false,
  cleanupPending: Bool = false, outputIncomplete: Bool = false
) -> ProcessOutput {
  ProcessOutput(
    termination: termination, stdout: Data(text.utf8), stderr: Data(), truncated: truncated,
    cleanupPending: cleanupPending, outputIncomplete: outputIncomplete)
}

private func tmuxFixture(
  toolPath: String = "/usr/bin/true", enabled: Bool = true, expectedPorts: [Int] = [43123]
) throws -> (ServiceContext, ServiceDefinition) {
  let service = ServiceDefinition(
    id: "fixture.web", name: "Fixture Web", enabled: enabled,
    config: .tmuxProcess(
      .init(
        tmuxSession: "devpilot-fixture", workingDirectory: "/tmp", executable: "/usr/bin/true",
        arguments: [], unsetEnvironment: [], environment: [:], logFile: "/tmp/fixture.log",
        expectedPorts: expectedPorts, health: .init(url: "http://127.0.0.1:43123/health"))))
  let configuration = DevPilotConfiguration(
    schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(tmux: toolPath),
    services: [service])
  return (
    ServiceContext(snapshot: try ConfigSnapshot(configuration: configuration), operationID: UUID()),
    service
  )
}

private func tmuxStatus(_ evidence: ProbeEvidence) -> ServiceStatus {
  StateReducer.reduce(kind: .tmuxProcess, evidence: evidence, now: Date()).status
}

@Suite("tmux read-only adapter")
struct TmuxProcessAdapterTests {
  @Test func lifecycleActionsHaveNoExecutionCapability() async throws {
    let (context, service) = try tmuxFixture()
    let executor = TmuxFakeExecutor()
    let ports = TmuxPorts()
    let adapter = try TmuxProcessAdapter(
      executor: executor, socketName: "devpilot-fixture-socket", portInspector: ports)
    #expect(adapter.supportedActions(for: service) == [.refresh, .details])
    for action in [ServiceAction.start, .stop, .restart] {
      #expect(
        await adapter.perform(action, on: service, context: context) == .failed(.unsupportedAction))
    }
    #expect(await executor.commands.isEmpty)
    #expect(await ports.calls == 0)
  }

  @Test func queryUsesExplicitSocketNoServerStartAndControlledConfig() throws {
    let command = try TmuxCommandBuilder.list(
      executable: URL(fileURLWithPath: "/usr/bin/true"), socket: "fixture-socket")
    #expect(
      command.arguments == [
        "-f", "/dev/null", "-L", "fixture-socket", "-N", "list-sessions", "-F",
        "#{session_id}|#{session_name}",
      ])
    #expect(command.workingDirectoryURL == URL(fileURLWithPath: "/"))
    for socket in [
      "", ".", "..", "../default", "a/b", "a\0b", "a b", String(repeating: "a", count: 129),
    ] {
      #expect(throws: TmuxProcessAdapterError.invalidSocket) {
        try TmuxProcessAdapter(executor: TmuxFakeExecutor(), socketName: socket)
      }
    }
    #expect(throws: TmuxProcessAdapterError.invalidExecutable) {
      try TmuxCommandBuilder.list(
        executable: URL(string: "https://example.invalid/tmux")!, socket: "fixture-socket")
    }
  }

  @Test func parserPreservesExactIdentities() throws {
    // Format verified against tmux 3.6a by scripts/verify-tmux-argv.py.
    let actualFormat = try TmuxSessionListParser.parse(Data("$0|dp05-primary\n".utf8))
    #expect(actualFormat.first?.sessionID == "$0")
    #expect(actualFormat.first?.sessionName == "dp05-primary")
    let sessions = try TmuxSessionListParser.parse(Data("$0|fixture\n$12|user session\n".utf8))
    #expect(sessions.map(\.sessionID) == ["$0", "$12"])
    #expect(sessions.map(\.sessionName) == ["fixture", "user session"])
  }

  @Test func parserRejectsMissingAmbiguousAndIncompleteFields() {
    let invalid = [
      "", "\n", "fixture\n", "$0_dp05-primary\n", "$1|fixture", "$1|fixture\n\n",
      "$1|fixture|extra\n",
      "$1|fixture\n$1|other\n", "$1|fixture\n$2|fixture\n", "$x|fixture\n",
      "$-1|fixture\n", "$01|fixture\n", "1|fixture\n", "$1|\n", "$1|bad\0name\n",
      "$1|fixture\r\n", "$18446744073709551616|fixture\n",
    ]
    for text in invalid {
      #expect(throws: TmuxProcessAdapterError.malformedSessionOutput) {
        try TmuxSessionListParser.parse(Data(text.utf8))
      }
    }
    for data in [Data([0xFF, 0x0A]), Data(repeating: 0x41, count: 65_537)] {
      #expect(throws: TmuxProcessAdapterError.malformedSessionOutput) {
        try TmuxSessionListParser.parse(data)
      }
    }
  }

  @Test func disabledOrDifferentServiceNeverQueries() async throws {
    let (context, service) = try tmuxFixture()
    let (disabledContext, disabled) = try tmuxFixture(enabled: false)
    let substituted = ServiceDefinition(
      id: service.id, name: "Changed definition", config: service.config)
    let executor = TmuxFakeExecutor()
    let adapter = try TmuxProcessAdapter(executor: executor, socketName: "fixture-socket")
    #expect(adapter.supportedActions(for: disabled).isEmpty)
    #expect(try await adapter.discover(context: disabledContext).isEmpty)
    #expect(
      await adapter.probe(service: disabled, context: disabledContext).tool
        == .unavailable(.invalidRequest))
    #expect(
      await adapter.probe(service: substituted, context: context).tool
        == .unavailable(.invalidRequest))
    #expect(await executor.commands.isEmpty)
  }

  @Test func discoverOnlyListsConfiguredEnabledTmuxServices() async throws {
    let (context, service) = try tmuxFixture()
    let executor = TmuxFakeExecutor()
    let adapter = try TmuxProcessAdapter(executor: executor, socketName: "fixture-socket")
    #expect(try await adapter.discover(context: context) == [service])
    #expect(await executor.commands.isEmpty)
  }

  @Test func exactExternalSessionNeverBecomesManaged() async throws {
    let (context, service) = try tmuxFixture()
    let adapter = try TmuxProcessAdapter(
      executor: TmuxFakeExecutor(), socketName: "fixture-socket", portInspector: TmuxPorts())
    let evidence = await adapter.probe(service: service, context: context)
    #expect(evidence.session == .value(true))
    #expect(evidence.ownership == .value(.external))
    #expect(evidence.health == .value(.notChecked))
    #expect(tmuxStatus(evidence) == .external)
  }

  @Test func prefixAndUnrelatedNamesCannotMatchTarget() async throws {
    let (context, service) = try tmuxFixture()
    for name in ["devpilot-fixture-extra", "devpilot-fixture2", "devpilot", "other"] {
      let adapter = try TmuxProcessAdapter(
        executor: TmuxFakeExecutor(output: tmuxOutput("$3|\(name)\n")),
        socketName: "fixture-socket", portInspector: TmuxPorts())
      let evidence = await adapter.probe(service: service, context: context)
      #expect(evidence.session == .value(false))
      #expect(evidence.ownership == .value(.insufficient))
      #expect(tmuxStatus(evidence) == .stopped)
    }
  }

  @Test func unownedPortDoesNotBecomeManagedWithMatchingSession() async throws {
    let (context, service) = try tmuxFixture()
    let identities: [ProcessIdentity?] = [
      nil,
      ProcessIdentity(
        pid: 42, uid: 501, startedAt: Date(timeIntervalSince1970: 1_800_000_000),
        executableURL: URL(fileURLWithPath: "/usr/bin/fixture")),
    ]
    for identity in identities {
      let listener = PortListener(
        pid: 42, fileDescriptor: "fixture", address: "127.0.0.1", port: 43123, identity: identity)
      let adapter = try TmuxProcessAdapter(
        executor: TmuxFakeExecutor(), socketName: "fixture-socket",
        portInspector: TmuxPorts(.init(listeners: [listener])))
      let evidence = await adapter.probe(service: service, context: context)
      #expect(evidence.listener == .value(identity == nil ? .unverified : .external))
      #expect(evidence.ownership == .value(.external))
      #expect(evidence.health == .value(.notChecked))
      #expect(tmuxStatus(evidence) == .external)
    }
  }

  @Test func portFailureOrMissingInspectorKeepsUnknown() async throws {
    let (context, service) = try tmuxFixture()
    let failed = try TmuxProcessAdapter(
      executor: TmuxFakeExecutor(), socketName: "fixture-socket",
      portInspector: TmuxPorts(.init(listeners: [], error: .queryFailed)))
    let evidence = await failed.probe(service: service, context: context)
    #expect(evidence.listener == .unavailable(.queryFailed))
    #expect(tmuxStatus(evidence) == .unknown)
    let absent = try TmuxProcessAdapter(executor: TmuxFakeExecutor(), socketName: "fixture-socket")
    #expect(tmuxStatus(await absent.probe(service: service, context: context)) == .unknown)
  }

  @Test func missingServerAndFailedQueriesNeverBecomeStopped() async throws {
    let (context, service) = try tmuxFixture()
    for termination in [ProcessTermination.exited(1), .signaled(15), .timedOut, .cancelled] {
      let ports = TmuxPorts()
      let adapter = try TmuxProcessAdapter(
        executor: TmuxFakeExecutor(output: tmuxOutput("", termination: termination)),
        socketName: "fixture-socket", portInspector: ports)
      let evidence = await adapter.probe(service: service, context: context)
      #expect(tmuxStatus(evidence) == .unknown)
      #expect(evidence.session.error != nil)
      #expect(await ports.calls == 0)
    }
  }

  @Test func incompleteOrMalformedQueryNeverBecomesStopped() async throws {
    let (context, service) = try tmuxFixture()
    let outputs = [
      tmuxOutput("devpilot-fixture\n"), tmuxOutput("$1|devpilot-fixture\n", truncated: true),
      tmuxOutput("$1|devpilot-fixture\n", outputIncomplete: true),
      tmuxOutput("$1|devpilot-fixture\n", cleanupPending: true),
    ]
    for output in outputs {
      let adapter = try TmuxProcessAdapter(
        executor: TmuxFakeExecutor(output: output), socketName: "fixture-socket",
        portInspector: TmuxPorts())
      let evidence = await adapter.probe(service: service, context: context)
      #expect(evidence.session == .unavailable(.malformedOutput))
      #expect(tmuxStatus(evidence) == .unknown)
    }
  }

  @Test func missingToolNeverInvokesExecutor() async throws {
    let (context, service) = try tmuxFixture(toolPath: "auto")
    let executor = TmuxFakeExecutor()
    let adapter = try TmuxProcessAdapter(
      executor: executor, socketName: "fixture-socket", locator: ToolLocator(searchDirectories: []))
    #expect(
      await adapter.probe(service: service, context: context).tool == .unavailable(.missingTool))
    #expect(await executor.commands.isEmpty)
  }

  @Test func automaticToolSearchUsesOnlyExplicitDirectories() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createSymbolicLink(
      at: directory.appendingPathComponent("tmux"),
      withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
    let (context, service) = try tmuxFixture(toolPath: "auto")
    let executor = TmuxFakeExecutor()
    let adapter = try TmuxProcessAdapter(
      executor: executor, socketName: "fixture-socket",
      locator: ToolLocator(searchDirectories: [directory]), portInspector: TmuxPorts())
    #expect(await adapter.probe(service: service, context: context).session == .value(true))
    #expect(await executor.commands.first?.executableURL == URL(fileURLWithPath: "/usr/bin/true"))

    let (invalidContext, invalidService) = try tmuxFixture(
      toolPath: directory.appendingPathComponent("missing").path)
    #expect(
      await adapter.probe(service: invalidService, context: invalidContext).tool
        == .unavailable(.queryFailed))
    #expect(await executor.commands.count == 1)
  }
}
