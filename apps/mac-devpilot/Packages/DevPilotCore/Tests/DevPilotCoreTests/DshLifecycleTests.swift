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
  private var failures: [Int32: DshNativeInspectionFailure] = [:]
  private var delayedFailures: [Int32: (remaining: Int, failure: DshNativeInspectionFailure)] = [:]
  private var groupSnapshots: [[Int32]] = []
  private var membershipReads = 0
  private var membershipReplacement: (call: Int, record: DshProcessRecord)?
  private var churn = false
  private var disappearing: (pid: Int32, remaining: Int)?
  private var exited: [Int32: DshProcessRecord] = [:]
  private var delayedReplacements: [Int32: (remaining: Int, record: DshProcessRecord)] = [:]
  private var tornReads: [Int32: [DshTransientProcessTransition?]] = [:]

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
    try readRecord(for: pid, allowTransientTransition: false)
  }

  func recordForStart(for pid: Int32) throws -> DshProcessRecord {
    try readRecord(for: pid, allowTransientTransition: true)
  }

  private func readRecord(for pid: Int32, allowTransientTransition: Bool) throws -> DshProcessRecord
  {
    try lock.withLock {
      if var queue = tornReads[pid], !queue.isEmpty {
        let event = queue.removeFirst()
        tornReads[pid] = queue.isEmpty ? nil : queue
        if let transition = event {
          if allowTransientTransition { throw transition }
          throw DshLifecycleError.identityChanged
        }
      }
      if let pending = delayedReplacements[pid] {
        if pending.remaining == 0 {
          records[pid] = pending.record
          delayedReplacements[pid] = nil
        } else {
          delayedReplacements[pid] = (pending.remaining - 1, pending.record)
        }
      }
      if let failure = failures[pid] { throw failure }
      if let delayed = delayedFailures[pid] {
        if delayed.remaining == 0 { throw delayed.failure }
        delayedFailures[pid] = (delayed.remaining - 1, delayed.failure)
      }
      if let pending = disappearing, pending.pid == pid {
        if pending.remaining == 0 {
          exited[pid] = records.removeValue(forKey: pid)
          group.removeAll { $0 == pid }
          disappearing = nil
          throw DshNativeInspectionFailure(ProcessDetailsIssue.unavailable)
        }
        disappearing = (pid, pending.remaining - 1)
      }
      guard let record = records[pid] else { throw DshLifecycleError.unsafeSession }
      return record
    }
  }
  func members(of processGroup: Int32) throws -> [Int32] {
    lock.withLock {
      membershipReads += 1
      if let mutation = membershipReplacement, membershipReads == mutation.call {
        records[mutation.record.pid] = mutation.record
      }
      if churn { return membershipReads.isMultiple(of: 2) ? group + [60] : group }
      if !groupSnapshots.isEmpty { return groupSnapshots.removeFirst() }
      return group
    }
  }
  func hasExited(_ record: DshProcessRecord) -> Bool {
    lock.withLock { exited[record.pid] == record }
  }
  func setGroupSnapshots(_ values: [[Int32]]) { lock.withLock { groupSnapshots = values } }
  func churnGroup() { lock.withLock { churn = true } }
  func replaceOnMembershipRead(_ call: Int, record: DshProcessRecord) {
    lock.withLock { membershipReplacement = (call, record) }
  }
  func disappearAfterReads(_ pid: Int32, reads: Int) {
    lock.withLock { disappearing = (pid, reads) }
  }
  func replace(_ record: DshProcessRecord) { lock.withLock { records[record.pid] = record } }
  func setGroup(_ values: [Int32]) { lock.withLock { group = values } }
  func failRecord(_ pid: Int32, issue: ProcessDetailsIssue) {
    lock.withLock { failures[pid] = DshNativeInspectionFailure(issue) }
  }

  func failRecordAfterReads(_ pid: Int32, reads: Int, issue: ProcessDetailsIssue) {
    lock.withLock { delayedFailures[pid] = (reads, DshNativeInspectionFailure(issue)) }
  }

  func replaceAfterReads(_ pid: Int32, reads: Int, record: DshProcessRecord) {
    lock.withLock { delayedReplacements[pid] = (reads, record) }
  }

  func scheduleTornReads(_ pid: Int32, events: [DshTransientProcessTransition?]) {
    lock.withLock { tornReads[pid] = events }
  }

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
  var socketReads = 0
  var changeSocketAtRead: Int?
  var paneReads = 0
  var paneChange: (call: Int, index: Int, value: String)?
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
  func changeSocket(onRead call: Int) { changeSocketAtRead = call }
  func changePane(onRead call: Int, index: Int, value: String) {
    paneChange = (call, index, value)
  }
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
      paneReads += 1
      if let mutation = paneChange, paneReads == mutation.call {
        fields[mutation.index] = mutation.value
      }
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
      socketReads += 1
      if socketReads == changeSocketAtRead { listenerFD = "9" }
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

  @Test(arguments: [
    "serverIdentity", "rootIdentity",
    "rootDirectory", "rootTerminal", "rootExecutable",
    "listenerAncestry", "listenerIdentity", "groupEnumeration",
    "groupAncestry", "groupIdentity",
  ])
  func startPolicyRejectionDoesNotRetryOrRelaxRejection(expected: String) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    switch expected {
    case "serverIdentity": try fixture.inspector.changing(10, uid: 502)
    case "rootIdentity": try fixture.inspector.changing(20, parent: 99)
    case "rootDirectory":
      try fixture.inspector.changing(
        20, directory: fixture.directory.appendingPathComponent("other"))
    case "rootTerminal": try fixture.inspector.changing(20, foreground: 0)
    case "rootExecutable":
      try fixture.inspector.changing(20, executable: URL(fileURLWithPath: "/usr/bin/false"))
    case "listenerAncestry": try fixture.inspector.changing(42, parent: 99)
    case "listenerIdentity": try fixture.inspector.changing(42, group: 99)
    case "groupEnumeration": fixture.inspector.setGroup([20])
    case "groupAncestry": fixture.inspector.setGroup([20, 42, 60])
    case "groupIdentity":
      fixture.inspector.setGroup([20, 42, 60])
      fixture.inspector.replace(
        .init(
          pid: 60, parentPID: 20, uid: 501, startSeconds: 60, startMicroseconds: 7,
          processGroup: 99, foregroundGroup: 20, terminal: 2,
          executable: fixtureExecutable, workingDirectory: fixture.directory))
    default: Issue.record("Unexpected fixture stage")
    }
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .failed(.unsafeSession))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
    await #expect(throws: DshLifecycleError.unsafeSession) {
      try await controller.prepareStop(configuration: fixture.configuration)
    }
  }

  @Test(
    arguments: [Int32(42), 60],
    [ProcessDetailsIssue.exited, .permissionDenied, .workingDirectoryUnavailable, .unavailable])
  func initialNativeFailureNeverBecomesReadiness(pid: Int32, issue: ProcessDetailsIssue)
    async throws
  {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    if pid == 60 { fixture.inspector.setGroup([20, 42, 60]) }
    fixture.inspector.failRecord(pid, issue: issue)
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    let result = await controller.start(configuration: fixture.configuration)
    guard case .failed(let error) = result else {
      Issue.record("An unreadable process must fail Start verification")
      return
    }
    #expect(error == .unsafeSession)
    #expect(error.message.contains("服务可能已运行"))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    await #expect(throws: DshLifecycleError.unsafeSession) {
      try await controller.prepareStop(configuration: fixture.configuration)
    }
    await #expect(throws: DshLifecycleError.unsafeSession) {
      try await controller.verifyAssociation(configuration: fixture.configuration)
    }
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test(arguments: [
    ProcessDetailsIssue.exited, .permissionDenied, .workingDirectoryUnavailable, .unavailable,
  ])
  func unreadableLiveMemberDoesNotBecomeReadiness(issue: ProcessDetailsIssue) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.setGroup([20, 42, 60])
    fixture.inspector.replace(
      .init(
        pid: 60, parentPID: 20, uid: 501, startSeconds: 60, startMicroseconds: 7,
        processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: fixtureExecutable, workingDirectory: fixture.directory))
    fixture.inspector.failRecordAfterReads(60, reads: 1, issue: issue)
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    let result = await controller.start(configuration: fixture.configuration)
    guard case .failed(let error) = result else {
      Issue.record("The final proof requires readable process identities")
      return
    }
    #expect(error == .unsafeSession)
    #expect(error.message.contains("服务可能已运行"))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    await #expect(throws: DshLifecycleError.unsafeSession) {
      try await controller.prepareStop(configuration: fixture.configuration)
    }
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test(arguments: ["group", "socket"])
  func startReacquiresCompleteProofAfterFinalObservationChanges(kind: String) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let executor = LifecycleExecutor(exists: false, listeners: [])
    if kind == "group" {
      fixture.inspector.setGroupSnapshots([[20, 42], [20, 42, 60]])
    } else {
      await executor.changeSocket(onRead: 4)
    }
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .succeeded)
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
  }

  @Test func startReacquiresProofAfterVerifiedAuxiliaryMemberExits() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.setGroup([20, 42, 60])
    fixture.inspector.replace(
      .init(
        pid: 60, parentPID: 20, uid: 501, startSeconds: 60, startMicroseconds: 7,
        processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: fixtureExecutable, workingDirectory: fixture.directory))
    fixture.inspector.disappearAfterReads(60, reads: 1)
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .succeeded)
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
  }

  @Test(arguments: ["exec", "birth", "uid", "parent"])
  func finalMemberChangeMustRetainBirthUserAndAncestry(field: String) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.setGroup([20, 42, 60])
    fixture.inspector.replace(
      .init(
        pid: 60, parentPID: 20, uid: 501, startSeconds: 60, startMicroseconds: 7,
        processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: fixtureExecutable, workingDirectory: fixture.directory))
    fixture.inspector.replaceAfterReads(
      60, reads: 1,
      record: .init(
        pid: 60, parentPID: field == "parent" ? 99 : 20,
        uid: field == "uid" ? 502 : 501, startSeconds: field == "birth" ? 61 : 60,
        startMicroseconds: 7, processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: field == "exec" ? URL(fileURLWithPath: "/usr/bin/false") : fixtureExecutable,
        workingDirectory: fixture.directory))
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    let result = await controller.start(configuration: fixture.configuration)
    #expect(result == (field == "exec" ? .succeeded : .failed(.identityChanged)))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
  }

  @Test func vanishedListenerCannotUseAuxiliaryExitRecovery() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.disappearAfterReads(42, reads: 2)
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .failed(.unsafeSession))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
  }

  @Test func stopDoesNotRecoverEvenAProvenAuxiliaryExit() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.setGroup([20, 42, 60])
    fixture.inspector.replace(
      .init(
        pid: 60, parentPID: 20, uid: 501, startSeconds: 60, startMicroseconds: 7,
        processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: fixtureExecutable, workingDirectory: fixture.directory))
    fixture.inspector.disappearAfterReads(60, reads: 1)
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    await #expect(throws: DshLifecycleError.unsafeSession) {
      try await controller.prepareStop(configuration: fixture.configuration)
    }
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test(arguments: [Int32(10), 20], ["birth", "uid", "parent"])
  func startNeverRepinsAnchorAfterObservationChanges(pid: Int32, field: String) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let original = try fixture.inspector.record(for: pid)
    let replaced = DshProcessRecord(
      pid: pid, parentPID: field == "parent" ? 99 : original.parentPID,
      uid: field == "uid" ? 502 : original.uid,
      startSeconds: field == "birth" ? original.startSeconds + 1 : original.startSeconds,
      startMicroseconds: original.startMicroseconds, processGroup: original.processGroup,
      foregroundGroup: original.foregroundGroup, terminal: original.terminal,
      executable: original.executable, workingDirectory: original.workingDirectory)
    fixture.inspector.setGroupSnapshots([[20, 42], [20, 42, 60]])
    fixture.inspector.replaceOnMembershipRead(2, record: replaced)
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(
      await controller.start(configuration: fixture.configuration) == .failed(.identityChanged))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
  }

  @Test(arguments: [(4, "1"), (7, "@9"), (11, "%9"), (13, "1")])
  func startRefusesUnsafeOrReplacedPaneDuringReadiness(change: (Int, String)) async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.setGroupSnapshots([[20, 42], [20, 42, 60]])
    let executor = LifecycleExecutor(exists: false, listeners: [])
    await executor.changePane(onRead: 3, index: change.0, value: change.1)
    let controller = try fixture.controller(executor)
    #expect(
      await controller.start(configuration: fixture.configuration) == .failed(.identityChanged))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
  }

  @Test func continuousReadinessChangesUseOriginalDeadlineWithoutRespawnOrCleanup() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.churnGroup()
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .failed(.timedOut))
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
  }

  @Test func startRetriesSameBirthTransientTransitionDuringInitialRootAndAnchorChecks() async throws
  {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    let transition = DshTransientProcessTransition(
      pid: 20, parentPID: 10, uid: 501, startSeconds: 20, startMicroseconds: 7,
      reason: "executableChanged")
    // Read 1 (initial root capture): torn execve; Read 2: succeeds;
    // Read 3 (validateStartAnchor): torn terminal setup; Read 4+: succeeds.
    fixture.inspector.scheduleTornReads(
      20,
      events: [
        transition,
        nil,
        DshTransientProcessTransition(
          pid: 20, parentPID: 10, uid: 501, startSeconds: 20, startMicroseconds: 7,
          reason: "terminalChanged"),
      ])
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .succeeded)
    #expect(await controller.lastStartFailureDiagnostic == nil)
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
    #expect(
      await executor.commands.allSatisfy {
        !$0.arguments.contains("send-keys") && !$0.arguments.contains("kill-session")
      })
  }

  @Test func startRejectsMismatchedBirthTransitionAndRecordsDiagnostic() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    // Read 1 (initial root capture) succeeds; Read 2 (validateStartAnchor) sees a different birth.
    fixture.inspector.scheduleTornReads(
      20,
      events: [
        nil,
        DshTransientProcessTransition(
          pid: 20, parentPID: 10, uid: 501, startSeconds: 21, startMicroseconds: 7,
          reason: "executableChanged"),
      ])
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(
      await controller.start(configuration: fixture.configuration) == .failed(.identityChanged))
    let diagnostic = try #require(await controller.lastStartFailureDiagnostic)
    #expect(diagnostic.error == .identityChanged)
    #expect(diagnostic.stage.contains("validateStartAnchor"))
    #expect(diagnostic.detail.contains("expectedPane="))
    #expect(diagnostic.detail.contains("expectedServer="))
    #expect(diagnostic.detail.contains("expectedProcess="))
  }

  @Test func startReacquiresProofWhenRootHasSameBirthStateChangeInRecheck() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    // Root changes executable after initial anchor + first verifiedSnapshot read, keeping same birth.
    fixture.inspector.replaceAfterReads(
      20, reads: 3,
      record: .init(
        pid: 20, parentPID: 10, uid: 501, startSeconds: 20, startMicroseconds: 7,
        processGroup: 20, foregroundGroup: 20, terminal: 2,
        executable: URL(fileURLWithPath: "/bin/sh").resolvingSymlinksInPath().standardizedFileURL,
        workingDirectory: fixture.directory))
    let executor = LifecycleExecutor(exists: false, listeners: [])
    let controller = try fixture.controller(executor)
    #expect(await controller.start(configuration: fixture.configuration) == .succeeded)
    #expect(await executor.commands.filter { $0.arguments.contains("new-session") }.count == 1)
  }

  @Test func stopStillFailsClosedOnTransientProcessTransition() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.scheduleTornReads(
      20,
      events: [
        DshTransientProcessTransition(
          pid: 20, parentPID: 10, uid: 501, startSeconds: 20, startMicroseconds: 7,
          reason: "executableChanged")
      ])
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    await #expect(throws: DshLifecycleError.identityChanged) {
      try await controller.prepareStop(configuration: fixture.configuration)
    }
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
  }

  @Test func stopStillRefusesFinalObservationChanges() async throws {
    let fixture = try LifecycleFixture()
    defer { fixture.clean() }
    fixture.inspector.setGroupSnapshots([[20, 42], [20, 42, 60]])
    let executor = LifecycleExecutor()
    let controller = try fixture.controller(executor)
    await #expect(throws: DshLifecycleError.identityChanged) {
      try await controller.prepareStop(configuration: fixture.configuration)
    }
    #expect(await executor.commands.allSatisfy { !$0.arguments.contains("send-keys") })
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
  @Test func exitProofSeparatesCurrentProcessFromDefinitelyAbsentPID() throws {
    let inspector = NativeProcessInspector()
    let current = try inspector.record(for: getpid())
    #expect(!inspector.hasExited(current))
    let absent = DshProcessRecord(
      pid: Int32.max, parentPID: current.parentPID, uid: current.uid,
      startSeconds: current.startSeconds, startMicroseconds: current.startMicroseconds,
      processGroup: current.processGroup, foregroundGroup: current.foregroundGroup,
      terminal: current.terminal, executable: current.executable,
      workingDirectory: current.workingDirectory)
    #expect(inspector.hasExited(absent))
  }

  @Test func exitProofRecognizesOwnedChildNaturalExit() async throws {
    // posix_spawn avoids fork in the multithreaded Swift test process. The child exits naturally.
    var arguments = [strdup("/bin/sleep"), strdup("0.5"), nil]
    var environment = [strdup("PATH=/usr/bin:/bin"), nil]
    defer {
      for pointer in arguments + environment { free(pointer) }
    }
    var pid: pid_t = 0
    let spawned = arguments.withUnsafeMutableBufferPointer { argv in
      environment.withUnsafeMutableBufferPointer { envp in
        posix_spawn(&pid, "/bin/sleep", nil, nil, argv.baseAddress!, envp.baseAddress!)
      }
    }
    try #require(spawned == 0)
    var reaped = false
    defer {
      if !reaped {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
      }
    }
    let inspector = NativeProcessInspector()
    let captureDeadline = ContinuousClock.now.advanced(by: .milliseconds(400))
    var captured: DshProcessRecord?
    repeat {
      captured = try? inspector.record(for: pid)
      if captured != nil { break }
      try await Task.sleep(for: .milliseconds(5))
    } while ContinuousClock.now < captureDeadline
    let record = try #require(captured)
    #expect(record.parentPID == getpid())
    #expect(!inspector.hasExited(record))
    let exitDeadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !inspector.hasExited(record), ContinuousClock.now < exitDeadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(inspector.hasExited(record))
    // macOS can hide an exited child from libproc even before its parent reaps it.
    var info = proc_bsdinfo()
    errno = 0
    let bytes = proc_pidinfo(
      pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
    let readError = errno
    if bytes == 0 {
      #expect(readError == ESRCH)
    } else {
      try #require(bytes == MemoryLayout<proc_bsdinfo>.size)
      #expect(info.pbi_status == SZOMB)
      for wrongBirth in [true, false] {
        let other = DshProcessRecord(
          pid: record.pid, parentPID: record.parentPID,
          uid: wrongBirth ? record.uid : record.uid + 1,
          startSeconds: record.startSeconds + (wrongBirth ? 1 : 0),
          startMicroseconds: record.startMicroseconds, processGroup: record.processGroup,
          foregroundGroup: record.foregroundGroup, terminal: record.terminal,
          executable: record.executable, workingDirectory: record.workingDirectory)
        #expect(!inspector.hasExited(other))
      }
    }
    var status: Int32 = 0
    var waited: pid_t
    repeat { waited = waitpid(pid, &status, 0) } while waited == -1 && errno == EINTR
    reaped = waited == pid
    #expect(reaped)
    #expect(status == 0)
    #expect(inspector.hasExited(record))
  }

  @Test func protectedAndMissingPIDsAreRejected() {
    for pid: Int32 in [-1, 0, 1] {
      #expect(throws: DshLifecycleError.unsafeSession) {
        try NativeProcessInspector().record(for: pid)
      }
    }
    #expect(throws: DshNativeInspectionFailure.self) {
      try NativeProcessInspector().record(for: Int32.max)
    }
  }
}
