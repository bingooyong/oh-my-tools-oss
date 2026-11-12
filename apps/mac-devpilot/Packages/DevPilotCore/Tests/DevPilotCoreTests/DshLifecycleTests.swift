import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private let lifecyclePort: UInt16 = 43129
private let fixtureExecutable = URL(fileURLWithPath: "/usr/bin/true")

private func lifecycleOutput(_ text: String = "", code: Int32 = 0, error: String = "")
  -> ProcessOutput
{
  .init(
    termination: .exited(code), stdout: Data(text.utf8), stderr: Data(error.utf8), truncated: false)
}

private final class LifecycleClock: DomainClock, @unchecked Sendable {
  private let lock = NSLock()
  private var date = Date(timeIntervalSince1970: 1_800_000_000)
  func now() -> Date { lock.withLock { date } }
  func advance() { lock.withLock { date = date.addingTimeInterval(31) } }
}

private final class LifecycleInspector: DshProcessInspecting, @unchecked Sendable {
  private let lock = NSLock()
  private var records: [Int32: DshProcessRecord]
  private var group: [Int32]

  init(directory: URL) {
    records = [:]
    group = [20, 42]
    for (pid, parent) in [(Int32(10), Int32(1)), (20, 10), (42, 20)] {
      records[pid] = DshProcessRecord(
        pid: pid, parentPID: parent, uid: 501, startSeconds: UInt64(pid), startMicroseconds: 7,
        processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: fixtureExecutable, workingDirectory: directory)
    }
  }

  func record(for pid: Int32) throws -> DshProcessRecord {
    try lock.withLock {
      guard let record = records[pid] else { throw DshLifecycleError.unsafeSession }
      return record
    }
  }
  func members(of processGroup: Int32) throws -> [Int32] { lock.withLock { group } }
  func replace(_ record: DshProcessRecord) { lock.withLock { records[record.pid] = record } }
  func setGroup(_ values: [Int32]) { lock.withLock { group = values } }

  func changing(
    _ pid: Int32, parent: Int32? = nil, uid: UInt32? = nil, seconds: UInt64? = nil,
    group: Int32? = nil, foreground: Int32? = nil, executable: URL? = nil, directory: URL? = nil
  ) throws {
    let old = try record(for: pid)
    replace(
      DshProcessRecord(
        pid: pid, parentPID: parent ?? old.parentPID, uid: uid ?? old.uid,
        startSeconds: seconds ?? old.startSeconds, startMicroseconds: old.startMicroseconds,
        processGroup: group ?? old.processGroup, foregroundGroup: foreground ?? old.foregroundGroup,
        terminal: old.terminal, executable: executable ?? old.executable,
        workingDirectory: directory ?? old.workingDirectory))
  }
}

private actor LifecycleExecutor: ProcessExecuting {
  var exists: Bool
  var listeners: [Int32]
  var fields = [
    "10", "$0", "fixture", "100", "0", "1", "0", "@0", "0", "1", "1", "%0", "20", "0", "0",
  ]
  var commandFailure: String?
  var keepSessionAfterInterrupt = false
  var remainOnExit = false
  var omitListenerOnStart = false
  var delayStart = false
  var listenerFD = "3"
  private var exitRace: (panes: ProcessOutput, recheck: ProcessOutput)?
  private var hasInterrupted = false
  private var postRaceListing: ProcessOutput?
  private(set) var commands: [CommandSpec] = []

  init(exists: Bool = true, listeners: [Int32] = [42]) {
    self.exists = exists
    self.listeners = listeners
  }
  func changeField(_ index: Int, _ value: String) { fields[index] = value }
  func fail(_ command: String) { commandFailure = command }
  func ignoreInterrupt() { keepSessionAfterInterrupt = true }
  func retainDeadPane() { remainOnExit = true }
  func suppressListener() { omitListenerOnStart = true }
  func delayNewSession() { delayStart = true }
  func changeListenerFD() { listenerFD = "9" }
  func exitBetweenSessionAndPaneQueries(panes: ProcessOutput, recheck: ProcessOutput) {
    exitRace = (panes, recheck)
  }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    let arguments = command.arguments
    if let commandFailure, arguments.contains(commandFailure) {
      return lifecycleOutput("", code: 2, error: "synthetic failure\n")
    }
    if arguments.contains("list-sessions") {
      if let postRaceListing { return postRaceListing }
      return exists
        ? lifecycleOutput("$0|fixture\n") : lifecycleOutput("", code: 1, error: "no sessions\n")
    }
    if arguments.contains("list-panes") {
      if hasInterrupted, let exitRace {
        self.exitRace = nil
        postRaceListing = exitRace.recheck
        exists = false
        listeners = []
        return exitRace.panes
      }
      return lifecycleOutput(fields.joined(separator: "|") + "\n")
    }
    if arguments.contains("-F0pcuftPnT") {
      return listeners.isEmpty
        ? lifecycleOutput("", code: 1)
        : lifecycleOutput(
          listeners.map {
            "p\($0)\0cfixture\0u501\0\nf\(listenerFD)\0tIPv4\0PTCP\0n127.0.0.1:\(lifecyclePort)\0TST=LISTEN\0\n"
          }.joined())
    }
    if arguments.contains("new-session") {
      if delayStart { try await Task.sleep(for: .milliseconds(40)) }
      exists = true
      listeners = omitListenerOnStart ? [] : [42]
      return lifecycleOutput(fields.joined(separator: "|") + "\n")
    }
    if arguments.contains("send-keys") {
      hasInterrupted = true
      if exitRace != nil { return lifecycleOutput() }
      if !keepSessionAfterInterrupt {
        exists = remainOnExit
        listeners = []
        if remainOnExit { fields[13] = "1" }
      }
      return lifecycleOutput()
    }
    if arguments.contains("kill-session") {
      exists = false
      return lifecycleOutput()
    }
    throw DshLifecycleError.queryFailed
  }
}

private struct LifecycleFixture {
  let directory: URL
  let configuration: DshLaunchConfiguration
  let inspector: LifecycleInspector
  let environment: [String: String]

  init() throws {
    let requestedDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
      "dsh-test-" + UUID().uuidString, isDirectory: true
    )
    try FileManager.default.createDirectory(
      at: requestedDirectory.appendingPathComponent("tmp"), withIntermediateDirectories: true)
    directory = requestedDirectory.resolvingSymlinksInPath().standardizedFileURL
    try Data("fixture".utf8).write(
      to: directory.appendingPathComponent("tmp/fix-connection.patch.yml"))
    try Data(#"{"scripts":{"dev:web":"fixture"}}"#.utf8).write(
      to: directory.appendingPathComponent("package.json"))
    configuration = try DshLaunchConfiguration(workingDirectory: directory.path)
    inspector = LifecycleInspector(directory: directory)
    environment = try ControlledEnvironment.make(
      homeDirectory: directory, temporaryDirectory: directory, userName: "fixture",
      searchDirectories: [URL(fileURLWithPath: "/usr/bin"), URL(fileURLWithPath: "/bin")])
  }
  func clean() { try? FileManager.default.removeItem(at: directory) }

  func standalonePnpm(
    store: String = ".local/share/pnpm", version: String = "11.16.0",
    hash: String = String(repeating: "a", count: 64)
  ) throws -> URL {
    let package = directory.appendingPathComponent(
      "\(store)/store/v11/links/@pnpm/exe/\(version)/\(hash)/node_modules/@pnpm/exe")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    let executable = package.appendingPathComponent("pnpm")
    try FileManager.default.copyItem(at: fixtureExecutable, to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    try JSONSerialization.data(withJSONObject: ["name": "@pnpm/exe", "version": version]).write(
      to: package.appendingPathComponent("package.json"))
    return executable
  }

  func controller(
    _ executor: LifecycleExecutor, clock: LifecycleClock = LifecycleClock(),
    inventory: (any PortInventoryProviding)? = nil
  ) throws
    -> DshLifecycleController
  {
    var options = DshLifecycleOptions()
    options.socketName = "fixture-socket"
    options.sessionName = "fixture"
    options.port = lifecyclePort
    options.tmuxURL = fixtureExecutable
    options.pnpmURL = fixtureExecutable
    options.nodeURL = fixtureExecutable
    options.startTimeout = .milliseconds(30)
    options.stopTimeout = .milliseconds(15)
    options.pollInterval = .milliseconds(1)
    return DshLifecycleController(
      executor: executor, locator: try ToolLocator(searchDirectories: []), environment: environment,
      clock: clock, inspector: inspector, options: options, userID: 501, inventory: inventory)
  }
}

private actor UnguardedLifecycle: DshLifecycleManaging {
  private(set) var ordinaryStopCalls = 0
  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult { .succeeded }
  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation {
    DshStopConfirmation(
      sessionName: "fixture", workingDirectory: configuration.workingDirectory.path,
      listenerPIDs: [42], expiresAt: Date().addingTimeInterval(30))
  }
  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async
    -> DshOperationResult
  {
    ordinaryStopCalls += 1
    return .succeeded
  }
}

@Suite("Fixed dsh lifecycle")
struct DshLifecycleTests {
  @Test func portsDefaultImplementationRefusesWithoutCallingOrdinaryStop() async throws {
    let lifecycle = UnguardedLifecycle()
    let configuration = try DshLaunchConfiguration(workingDirectory: "/tmp/unguarded-fixture")
    let confirmation = try await lifecycle.prepareStop(configuration: configuration)
    let result = await lifecycle.stopForPorts(confirmation, configuration: configuration) {
      Issue.record("Unsupported controller must refuse without invoking the Ports guard")
    }
    #expect(result == DshStopSubmissionResult(result: .failed(.unsafeSession), didSubmit: false))
    #expect(await lifecycle.ordinaryStopCalls == 0)
  }

  @Test func portsGuardRunsAfterFreshTerminalReadsAndRefusesBeforeSendKeys() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    let preparedCommands = await executor.commands.count
    let result = await controller.stopForPorts(confirmation, configuration: fixture.configuration) {
      let commands = await executor.commands
      #expect(commands.count > preparedCommands)
      #expect(!commands.contains { $0.arguments.contains("send-keys") })
      throw PortActionError(reason: .policyChanged)
    }
    #expect(!result.didSubmit)
    #expect(!(await executor.commands.contains { $0.arguments.contains("send-keys") }))
    let replay = await controller.stopForPorts(confirmation, configuration: fixture.configuration) {
    }
    #expect(!replay.didSubmit && replay.result == .failed(.confirmationExpired))
  }

  @Test(arguments: ["identity", "group", "expiry"])
  func portsGuardSuspensionIsFollowedByFinalNativeChecks(change: String) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let clock = LifecycleClock()
    let controller = try fixture.controller(executor, clock: clock)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    let result = await controller.stopForPorts(confirmation, configuration: fixture.configuration) {
      switch change {
      case "identity": try fixture.inspector.changing(42, seconds: 99)
      case "group": fixture.inspector.setGroup([20, 42, 43])
      default: clock.advance()
      }
    }
    #expect(!result.didSubmit)
    #expect(!(await executor.commands.contains { $0.arguments.contains("send-keys") }))
  }

  @Test(arguments: [false, true])
  func portsCommandSubmissionIsDistinguishedFromTmuxSuccess(fails: Bool) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    if fails { await executor.fail("send-keys") }
    let result = await controller.stopForPorts(confirmation, configuration: fixture.configuration) {
    }
    #expect(result.didSubmit)
    #expect(result.result == (fails ? .failed(.queryFailed) : .succeeded))
    #expect(await executor.commands.filter { $0.arguments.contains("send-keys") }.count == 1)
  }

  @Test func configurationPreservesLiteralPathsAndRejectsTmuxSyntax() throws {
    let path = "/tmp/space and 'quote'/项目"
    #expect(try DshLaunchConfiguration(workingDirectory: path).workingDirectory.path == path)
    #expect(
      try DshLaunchConfiguration(workingDirectory: "/tmp/project/../fixture", skipBuild: false)
        .workingDirectory.path == "/tmp/fixture")
    for invalid in [
      "", "relative", "~/project", "/tmp/;x", "/tmp/#{x}", "/tmp/#(x)", "/tmp/${HOME}", "/tmp/a\nb",
      "/tmp/a\0b",
    ] {
      #expect(throws: DshLifecycleError.invalidConfiguration) {
        try DshLaunchConfiguration(workingDirectory: invalid)
      }
    }
  }

  @Test func startUsesFixedCleanEnvironmentAndReprovesListenerAncestry() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    // OS cwd paths do not encode Foundation's trailing directory marker.
    let observedDirectory = URL(fileURLWithPath: fixture.directory.path, isDirectory: false)
    try fixture.inspector.changing(20, directory: observedDirectory)
    try fixture.inspector.changing(42, directory: observedDirectory)
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .succeeded)
    let command = try #require(
      await executor.commands.first { $0.arguments.contains("new-session") })
    let args = command.arguments
    #expect(args.contains("/usr/bin/env"))
    #expect(args.contains("-i"))
    #expect(args.contains("npm_config_verify_deps_before_run=false"))
    #expect(args.contains("COREPACK_ENABLE_NETWORK=0"))
    #expect(args.contains("COREPACK_ENABLE_DOWNLOAD_PROMPT=0"))
    #expect(!args.contains { $0.hasPrefix("PNPM_HOME=") })
    #expect(
      Array(args.suffix(6)) == [
        "run", "dev:web", "--skip-build", "--", "--patch",
        fixture.directory.appendingPathComponent("tmp/fix-connection.patch.yml").path,
      ])
    #expect(command.workingDirectoryURL.path == fixture.directory.path)
    #expect(await executor.commands.contains { $0.arguments.contains("list-panes") })
  }

  @Test func skipBuildCanBeDisabled() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    let configuration = try DshLaunchConfiguration(
      workingDirectory: fixture.directory.path, skipBuild: false)
    #expect(await controller.start(configuration: configuration) == .succeeded)
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("--skip-build") })
  }

  @Test func existingSessionOccupiedPortAndUnknownStateNeverStart() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    for (exists, listeners, expected) in [
      (true, [Int32(42)], DshLifecycleError.sessionAlreadyExists),
      (false, [Int32(42)], DshLifecycleError.portInUse),
    ] {
      let executor = LifecycleExecutor(exists: exists, listeners: listeners)
      #expect(
        await (try fixture.controller(executor)).start(configuration: fixture.configuration)
          == .failed(expected))
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("new-session") })
    }
    let executor = LifecycleExecutor(exists: false, listeners: [])
    await executor.fail("list-sessions")
    #expect(
      await (try fixture.controller(executor)).start(configuration: fixture.configuration)
        == .failed(.queryFailed))
    #expect(await executor.commands.count == 1)
  }

  @Test func missingPatchFailsWithoutExecutingAnyCommand() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    try FileManager.default.removeItem(
      at: fixture.directory.appendingPathComponent("tmp/fix-connection.patch.yml"))
    let executor = LifecycleExecutor(exists: false, listeners: [])
    #expect(
      await (try fixture.controller(executor)).start(configuration: fixture.configuration)
        == .failed(.missingPatch))
    #expect(await executor.commands.isEmpty)
  }

  @Test func repeatedStartsJoinAndNeverTreatMissingReadinessAsSuccess() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor(exists: false, listeners: [])
    await executor.delayNewSession()
    let controller = try fixture.controller(executor)
    async let a = controller.start(configuration: fixture.configuration)
    async let b = controller.start(configuration: fixture.configuration)
    #expect(await [a, b] == [.succeeded, .succeeded])
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    let missing = LifecycleExecutor(exists: false, listeners: [])
    await missing.suppressListener()
    #expect(
      await (try fixture.controller(missing)).start(configuration: fixture.configuration)
        == .failed(.timedOut))
    #expect(await missing.commands.allSatisfy { !$0.arguments.contains("kill-session") })
  }

  @Test func stopRequiresPreparedConfirmationThenSendsOneExactInterrupt() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    #expect(confirmation.listenerPIDs == [42])
    #expect(confirmation.workingDirectory == fixture.directory.path)
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
    #expect(await controller.stop(confirmation, configuration: fixture.configuration) == .succeeded)
    let commands = await executor.commands
    #expect(
      commands.filter { $0.arguments.contains("send-keys") }.map(\.arguments) == [
        ["-f", "/dev/null", "-L", "fixture-socket", "-N", "send-keys", "-t", "%0", "C-c"]
      ])
    #expect(
      commands.allSatisfy {
        !$0.arguments.contains("kill-server") && !$0.arguments.contains("kill-session")
      })
    #expect(
      await controller.stop(confirmation, configuration: fixture.configuration)
        == .failed(.confirmationExpired))
  }

  @Test func stopRechecksSessionDisappearanceBetweenListingAndPaneQuery() async throws {
    let cases = [
      (
        "can't find session: $0\n", lifecycleOutput("$1|sibling\n")
      ),
      (
        "no server running on /tmp/tmux-501/fixture-socket\n",
        lifecycleOutput("", code: 1, error: "no sessions\n")
      ),
    ]
    for (paneError, recheck) in cases {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
      await executor.exitBetweenSessionAndPaneQueries(
        panes: lifecycleOutput("", code: 1, error: paneError), recheck: recheck)

      let stopped = await controller.stop(confirmation, configuration: fixture.configuration)
      #expect(stopped == .succeeded)
      let commands = await executor.commands
      let interrupt = try #require(commands.firstIndex { $0.arguments.contains("send-keys") })
      let queries = commands.dropFirst(interrupt + 1).map(\.arguments)
      try #require(queries.count == 4)
      #expect(queries[0].contains("list-sessions"))
      #expect(queries[1].contains("list-panes"))
      #expect(queries[2].contains("list-sessions"))
      #expect(queries[3].contains("-F0pcuftPnT"))
      #expect(commands.filter { $0.arguments.contains("send-keys") }.count == 1)
      #expect(commands.allSatisfy { !$0.arguments.contains("kill-session") })
      #expect(
        queries.prefix(3).allSatisfy {
          $0.starts(with: ["-f", "/dev/null", "-L", "fixture-socket", "-N"])
        })
    }
  }

  @Test func stopRefusesReusedSessionNameOrIDAfterPaneDisappears() async throws {
    for listing in ["$0|fixture\n", "$1|fixture\n", "$0|renamed\n"] {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
      await executor.exitBetweenSessionAndPaneQueries(
        panes: lifecycleOutput("", code: 1, error: "can't find session: $0\n"),
        recheck: lifecycleOutput(listing))

      let stopped = await controller.stop(confirmation, configuration: fixture.configuration)
      #expect(stopped == .failed(.identityChanged))
      #expect(await executor.commands.filter { $0.arguments.contains("send-keys") }.count == 1)
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("kill-session") })
    }
  }

  @Test func stopDoesNotRecheckUnknownOrIncompletePaneFailuresAsAbsence() async throws {
    let failures = [
      lifecycleOutput("", code: 1, error: "permission denied\n"),
      lifecycleOutput("", code: 1, error: "can't find session: $9\n"),
      lifecycleOutput("", code: 1, error: "no server running on /tmp/tmux-501/other-socket\n"),
      lifecycleOutput("", code: 2, error: "can't find session: $0\n"),
      lifecycleOutput("unexpected", code: 1, error: "can't find session: $0\n"),
      ProcessOutput(
        termination: .exited(1), stdout: Data(), stderr: Data("can't find session: $0\n".utf8),
        truncated: true),
    ]
    for output in failures {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
      await executor.exitBetweenSessionAndPaneQueries(
        panes: output, recheck: lifecycleOutput("$1|sibling\n"))

      let stopped = await controller.stop(confirmation, configuration: fixture.configuration)
      #expect(stopped == .failed(.queryFailed))
      let commands = await executor.commands
      let interrupt = try #require(commands.firstIndex { $0.arguments.contains("send-keys") })
      #expect(commands.dropFirst(interrupt + 1).count == 2)
      #expect(commands.allSatisfy { !$0.arguments.contains("kill-session") })
    }
  }

  @Test func stopRejectsFailedOrIncompleteDisappearanceRecheck() async throws {
    let failures = [
      lifecycleOutput("", code: 2, error: "synthetic failure\n"),
      lifecycleOutput("", code: 1, error: "no server running on /tmp/tmux-501/other-socket\n"),
      lifecycleOutput("$1|sibling"),
      ProcessOutput(
        termination: .exited(0), stdout: Data("$1|sibling\n".utf8), stderr: Data(), truncated: true),
    ]
    for recheck in failures {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
      await executor.exitBetweenSessionAndPaneQueries(
        panes: lifecycleOutput("", code: 1, error: "can't find session: $0\n"), recheck: recheck)

      let stopped = await controller.stop(confirmation, configuration: fixture.configuration)
      #expect(stopped == .failed(.queryFailed))
      let commands = await executor.commands
      let interrupt = try #require(commands.firstIndex { $0.arguments.contains("send-keys") })
      #expect(commands.dropFirst(interrupt + 1).count == 3)
      #expect(commands.filter { $0.arguments.contains("send-keys") }.count == 1)
      #expect(commands.allSatisfy { !$0.arguments.contains("kill-session") })
    }
  }

  @Test func associationObservationNeverReplacesPreparedStopAndBindsSocketDetails() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    let first = try await controller.verifyAssociation(configuration: fixture.configuration)
    let second = try await controller.verifyAssociation(configuration: fixture.configuration)
    #expect(first == second)
    #expect(first.listenerPIDs == [42])
    #expect(first.affectedPIDs == [20, 42])
    #expect(!first.affectedPIDs.contains(10))
    #expect(Set(first.affectedIdentities.keys) == first.affectedPIDs)
    #expect(first.affectedIdentities[42]?.uid == 501)
    #expect(first.affectedIdentities[42]?.workingDirectoryURL == fixture.directory)
    #expect(first.sockets.first?.fileDescriptor == "3")
    #expect(first.signature.count == 64)
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
    #expect(await controller.stop(confirmation, configuration: fixture.configuration) == .succeeded)
    #expect(await executor.commands.filter { $0.arguments.contains("send-keys") }.count == 1)
  }

  @Test func changedListenerFDInvalidatesOldStopWithoutReplacingItDuringObservation() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    let original = try await controller.verifyAssociation(configuration: fixture.configuration)
    await executor.changeListenerFD()
    let changed = try await controller.verifyAssociation(configuration: fixture.configuration)
    #expect(original.signature != changed.signature)
    #expect(
      await controller.stop(confirmation, configuration: fixture.configuration)
        == .failed(.identityChanged))
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test func failedAssociationObservationAlsoPreservesPendingConfirmation() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    try fixture.inspector.changing(42, parent: 1)
    await #expect(throws: DshLifecycleError.unsafeSession) {
      try await controller.verifyAssociation(configuration: fixture.configuration)
    }
    try fixture.inspector.changing(42, parent: 20)
    #expect(await controller.stop(confirmation, configuration: fixture.configuration) == .succeeded)
    #expect(await executor.commands.filter { $0.arguments.contains("send-keys") }.count == 1)
  }

  @Test func incompleteSharedInventoryBlocksStartAndDoesNotRunIndependentLsof() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let inventory = LifecycleIncompleteInventory()
    let controller = try fixture.controller(executor, inventory: inventory)
    #expect(await controller.start(configuration: fixture.configuration) == .failed(.queryFailed))
    #expect(await executor.commands.count == 1)
    #expect(await executor.commands.allSatisfy { $0.arguments.contains("list-sessions") })
  }

  @Test func confirmationExpiresAndConfigurationChangesInvalidateIt() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    let clock = LifecycleClock()
    let controller = try fixture.controller(executor, clock: clock)
    let expired = try await controller.prepareStop(configuration: fixture.configuration)
    clock.advance()
    #expect(
      await controller.stop(expired, configuration: fixture.configuration)
        == .failed(.confirmationExpired))
    let changed = try await controller.prepareStop(configuration: fixture.configuration)
    let other = try DshLaunchConfiguration(
      workingDirectory: fixture.directory.path, skipBuild: false)
    #expect(await controller.stop(changed, configuration: other) == .failed(.identityChanged))
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test func changedProcessOrSessionIdentityPreventsInterrupt() async throws {
    for process in [true, false] {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
      if process {
        try fixture.inspector.changing(42, seconds: 999)
      } else {
        await executor.changeField(3, "101")
      }
      #expect(
        await controller.stop(confirmation, configuration: fixture.configuration)
          == .failed(.identityChanged))
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
    }
  }

  @Test func unsafeSessionLayoutsRefuseBeforeInterrupt() async throws {
    for (index, value) in [
      (4, "1"), (5, "2"), (6, "1"), (8, "1"), (9, "2"), (10, "2"), (13, "1"), (14, "1"),
    ] {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executor = LifecycleExecutor()
      await executor.changeField(index, value)
      let controller = try fixture.controller(executor)
      await #expect(throws: DshLifecycleError.unsafeSession) {
        try await controller.prepareStop(configuration: fixture.configuration)
      }
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
    }
  }

  @Test func unrelatedListenerWrongUserDirectoryAndForegroundFailClosed() async throws {
    for scenario in 0..<5 {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      switch scenario {
      case 0: try fixture.inspector.changing(42, parent: 1)
      case 1: try fixture.inspector.changing(42, uid: 502)
      case 2: try fixture.inspector.changing(42, directory: URL(fileURLWithPath: "/tmp/elsewhere"))
      case 3: try fixture.inspector.changing(42, group: 99)
      default: fixture.inspector.setGroup([20, 42, 999])
      }
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      await #expect(throws: DshLifecycleError.unsafeSession) {
        try await controller.prepareStop(configuration: fixture.configuration)
      }
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
    }
  }

  @Test func shellRootWithProvenForegroundChildIsEligible() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    try fixture.inspector.changing(20, foreground: 42, executable: URL(fileURLWithPath: "/bin/zsh"))
    try fixture.inspector.changing(42, group: 42, foreground: 42)
    fixture.inspector.setGroup([42])
    let controller = try fixture.controller(LifecycleExecutor())
    #expect(
      try await controller.prepareStop(configuration: fixture.configuration).listenerPIDs == [42])
  }

  @Test func fixedHomeStandalonePnpmRootIsEligibleOnlyForConfirmedStop() async throws {
    for store in [".local/share/pnpm", "Library/pnpm"] {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executable = try fixture.standalonePnpm(store: store)
      try fixture.inspector.changing(20, executable: executable)
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
      #expect(
        await controller.stop(confirmation, configuration: fixture.configuration) == .succeeded)
      #expect(await executor.commands.filter { $0.arguments.contains("send-keys") }.count == 1)
      let starting = LifecycleExecutor(exists: false, listeners: [])
      #expect(
        await (try fixture.controller(starting)).start(configuration: fixture.configuration)
          == .failed(.unsafeSession))
      let command = try #require(
        await starting.commands.first { $0.arguments.contains("new-session") })
      #expect(!command.arguments.contains(executable.path))
    }
  }

  @Test func standalonePnpmRejectsWrongLayoutMetadataAndNonNativeFiles() async throws {
    for scenario in 0..<6 {
      let fixture = try LifecycleFixture()
      defer { fixture.clean() }
      let executable = try fixture.standalonePnpm(
        store: scenario == 0 ? "other/pnpm" : ".local/share/pnpm",
        version: scenario == 1 ? "011.16.0" : "11.16.0",
        hash: String(repeating: "a", count: scenario == 2 ? 63 : 64))
      switch scenario {
      case 3:
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
      case 4:
        try Data(#"{"name":"another-package","version":"11.16.0"}"#.utf8).write(
          to: executable.deletingLastPathComponent().appendingPathComponent("package.json"))
      case 5:
        try FileManager.default.removeItem(at: executable)
        try FileManager.default.createSymbolicLink(
          at: executable, withDestinationURL: fixtureExecutable)
      default: break
      }
      try fixture.inspector.changing(20, executable: executable)
      let executor = LifecycleExecutor()
      let controller = try fixture.controller(executor)
      await #expect(throws: DshLifecycleError.unsafeSession) {
        try await controller.prepareStop(configuration: fixture.configuration)
      }
      #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
    }
  }

  @Test func standalonePnpmReplacementInvalidatesPreparedStop() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executable = try fixture.standalonePnpm()
    try fixture.inspector.changing(20, executable: executable)
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    let file = try FileHandle(forWritingTo: executable)
    try file.seekToEnd()
    try file.write(contentsOf: Data([0]))
    try file.close()
    #expect(
      await controller.stop(confirmation, configuration: fixture.configuration)
        == .failed(.identityChanged))
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test func stopDoesNotClaimSuccessOrForceKillWhenListenerPersists() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    await executor.ignoreInterrupt()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    #expect(
      await controller.stop(confirmation, configuration: fixture.configuration)
        == .failed(.stopIncomplete))
    #expect(await executor.commands.filter { $0.arguments.contains("send-keys") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("kill-session") && !$0.arguments.contains("kill-server")
      })
  }

  @Test func onlyVerifiedDeadPaneWithoutListenerCanBeCleanedUp() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor()
    await executor.retainDeadPane()
    let controller = try fixture.controller(executor)
    let confirmation = try await controller.prepareStop(configuration: fixture.configuration)
    #expect(await controller.stop(confirmation, configuration: fixture.configuration) == .succeeded)
    #expect(
      await executor.commands.filter { $0.arguments.contains("kill-session") }.map(\.arguments) == [
        ["-f", "/dev/null", "-L", "fixture-socket", "-N", "kill-session", "-t", "$0"]
      ])
  }

  @Test func paneParserRejectsIncompleteAmbiguousAndNonCanonicalMetadata() {
    let valid = "10|$0|fixture|100|0|1|0|@0|0|1|1|%0|20|0|0\n"
    for value in [
      valid + valid, String(valid.dropLast()), valid.replacingOccurrences(of: "$0", with: "$00"),
      valid.replacingOccurrences(of: "|fixture|", with: "|fixture-extra|"), "",
    ] {
      #expect(throws: DshLifecycleError.unsafeSession) {
        try DshPaneSnapshot.parse(Data(value.utf8), expectedName: "fixture")
      }
    }
  }
}

private struct LifecycleIncompleteInventory: PortInventoryProviding {
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    PortScanSnapshot(
      result: ListenerScanResult(
        scope: scope, observedAt: Date(), elapsed: .zero, sockets: [],
        status: .partial, issues: [.permissionDenied]), generation: 1)
  }
}

@Suite("Native process metadata")
struct NativeProcessInspectorTests {
  @Test func readsCurrentTestProcessWithoutArgumentsOrEnvironment() throws {
    let record = try NativeProcessInspector().record(for: getpid())
    #expect(record.pid == getpid())
    #expect(record.uid == getuid())
    #expect(record.parentPID == getppid())
    #expect(record.startSeconds > 0)
    #expect(record.executable.path.hasPrefix("/"))
    #expect(
      record.workingDirectory
        == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath())
  }
  @Test func protectedAndMissingPIDsAreRejected() {
    for pid: Int32 in [-1, 0, 1, Int32.max] {
      #expect(throws: DshLifecycleError.unsafeSession) {
        try NativeProcessInspector().record(for: pid)
      }
    }
  }
}
