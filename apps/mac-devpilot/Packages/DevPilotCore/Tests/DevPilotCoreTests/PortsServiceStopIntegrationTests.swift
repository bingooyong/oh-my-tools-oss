import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private let portsServiceFixtureScript = #"""
  #!/usr/bin/env node
  const fs = require('node:fs');
  const net = require('node:net');
  const { spawn } = require('node:child_process');
  const config = JSON.parse(fs.readFileSync('fixture.json', 'utf8'));
  if (process.argv[2] === '--sibling') {
    fs.writeFileSync('sibling-ready.json', JSON.stringify({pid: process.pid}));
    setInterval(() => { if (fs.existsSync('release-sibling')) process.exit(0); }, 20);
    setTimeout(() => process.exit(0), 30000);
  } else if (process.argv[2] === '--child') {
    const servers = [net.createServer(socket => socket.end()), net.createServer(socket => socket.end())];
    let ready = 0;
    let exiting = false;
    const finish = () => {
      if (exiting) return;
      exiting = true;
      let remaining = servers.length;
      for (const server of servers) server.close(() => { if (--remaining === 0) process.exit(0); });
      setTimeout(() => process.exit(0), 500);
    };
    servers.forEach((server, index) => server.listen(index === 0 ? config.port : 0, '127.0.0.1', () => {
      if (++ready === servers.length) fs.writeFileSync('listener-ready.json', JSON.stringify({
        pid: process.pid, ports: servers.map(server => server.address().port),
      }));
    }));
    process.on('SIGINT', finish);
    setInterval(() => { if (fs.existsSync('release-service')) finish(); }, 20);
    setTimeout(finish, 30000);
  } else {
    const child = spawn(process.execPath, [__filename, '--child'], {stdio: 'inherit'});
    process.on('SIGINT', () => {});
    child.on('exit', () => process.exit(0));
    setTimeout(() => process.exit(0), 32000);
  }
  """#

/// A real executor with a test-owned capability fence. Even a faulty controller
/// cannot query the user's tmux socket or send C-c to the sibling pane.
private actor PortsOwnedServiceExecutor: ProcessExecuting {
  let base: ProcessExecutor
  let tools: IntegrationTools
  let socketName: String
  let port: UInt16
  let audit: OperationJournal
  private var ownedPIDs = Set<Int32>()
  private var servicePane: String?
  private var serverStamp: NativeIdentityStamp?
  private(set) var submittedInterrupts = 0
  private(set) var intentObservedBeforeInterrupt = false

  init(
    base: ProcessExecutor, tools: IntegrationTools, socketName: String, port: UInt16,
    audit: OperationJournal
  ) {
    self.base = base
    self.tools = tools
    self.socketName = socketName
    self.port = port
    self.audit = audit
  }

  func bindOwned(pids: Set<Int32>, servicePane: String, serverStamp: NativeIdentityStamp) {
    ownedPIDs = pids
    self.servicePane = servicePane
    self.serverStamp = serverStamp
  }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    let arguments = command.arguments
    if command.executableURL == tools.tmux {
      guard let socketIndex = arguments.firstIndex(of: "-L"),
        arguments.indices.contains(socketIndex + 1), arguments[socketIndex + 1] == socketName,
        !arguments.contains("kill-server")
      else { throw ProcessExecutionError.invalidCommand }
      if arguments.contains("send-keys") {
        guard submittedInterrupts == 0, let servicePane, let serverStamp,
          Array(arguments.suffix(4)) == ["send-keys", "-t", servicePane, "C-c"],
          try NativeProcessMetadataInspector().stamp(for: serverStamp.pid) == serverStamp
        else { throw ProcessExecutionError.invalidCommand }
        let events = await audit.recentPortEvents()
        guard events.last?.stage == .intent, events.last?.action == .serviceStop else {
          throw ProcessExecutionError.invalidCommand
        }
        // Recheck the owned server after the audit actor hop too.
        guard try NativeProcessMetadataInspector().stamp(for: serverStamp.pid) == serverStamp else {
          throw ProcessExecutionError.invalidCommand
        }
        intentObservedBeforeInterrupt = true
        submittedInterrupts += 1
      }
    } else if command.executableURL == tools.lsof {
      let pidIsOwned: Bool
      if let index = arguments.firstIndex(of: "-p"), arguments.indices.contains(index + 1),
        let pid = Int32(arguments[index + 1])
      {
        pidIsOwned = arguments.contains("-a") && ownedPIDs.contains(pid)
      } else {
        pidIsOwned = false
      }
      guard port != 3080, pidIsOwned || arguments.contains("-iTCP:\(port)") else {
        throw ProcessExecutionError.invalidCommand
      }
    } else {
      throw ProcessExecutionError.executableNotAllowed
    }
    return try await base.execute(command)
  }
}

/// The production router needs an all-visible scope. This test projects only
/// its verified owned process set into that scope, using real per-PID lsof reads.
/// It never performs a host-wide scan; scope projection is explicitly test-only.
private actor PortsOwnedServiceInventory: PortInventoryProviding {
  let scanner: LsofListenerScanner
  let port: UInt16
  private var stamps: [Int32: NativeIdentityStamp] = [:]
  private var generation: UInt64 = 0
  private(set) var actualScanScopes: [String] = []

  init(scanner: LsofListenerScanner, port: UInt16) {
    self.scanner = scanner
    self.port = port
  }

  func bindOwned(_ stamps: [Int32: NativeIdentityStamp]) { self.stamps = stamps }
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    await freshSnapshot(scope: scope)
  }
  func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot {
    let started = ContinuousClock.now
    let result: ListenerScanResult
    switch scope {
    case .allVisible:
      var sockets: [PortSocketObservation] = []
      var ready = !stamps.isEmpty
      for (pid, stamp) in stamps.sorted(by: { $0.key < $1.key }) {
        guard (try? NativeProcessMetadataInspector().stamp(for: pid)) == stamp else {
          ready = false
          break
        }
        actualScanScopes.append("process:\(pid)")
        let scan = await scanner.scan(scope: .process(pid))
        ready = ready && scan.isReady
        sockets += scan.sockets
      }
      result = ListenerScanResult(
        scope: scope, observedAt: Date(), elapsed: started.duration(to: .now), sockets: sockets,
        status: ready ? .ready : .failed, issues: ready ? [] : [.queryFailed])
    case .port(let requested) where requested == port && requested != 3080:
      actualScanScopes.append("port:\(port)")
      result = await scanner.scan(scope: scope)
    case .process(let pid) where stamps[pid] != nil:
      actualScanScopes.append("process:\(pid)")
      result = await scanner.scan(scope: scope)
    default:
      Issue.record("Owned service integration rejected an out-of-scope inventory request")
      result = ListenerScanResult(
        scope: scope, observedAt: Date(), elapsed: .zero, sockets: [], status: .failed,
        issues: [.invalidScope])
    }
    generation += 1
    return PortScanSnapshot(result: result, generation: generation)
  }
}

private struct PortsServiceNoColima: ColimaMaintaining {
  func refresh() async -> ColimaMaintenanceStatus { .init(status: .unknown, checkedAt: Date()) }
  func start() async -> OperationOutcome { .failed(.unsupportedAction) }
  func stop() async -> OperationOutcome { .failed(.unsupportedAction) }
}

private struct PortsServiceNoHTTP: LoopbackHTTPProbing {
  func probe(port: UInt16) async -> LoopbackHTTPObservation {
    LoopbackHTTPObservation(statusCode: nil, error: .invalidRequest)
  }
}

@MainActor
@Suite("Ports owned service stop integration", .serialized, .timeLimit(.minutes(1)))
struct PortsServiceStopIntegrationTests {
  @Test func readonlyPortsRoutesThroughRealControllerAndPrivateTmuxOnce() async throws {
    let tools = try #require(
      try IntegrationTools.find(), "Owned tmux integration requires tmux and node")
    let requestedRoot = URL(fileURLWithPath: "/tmp").appendingPathComponent(
      "dpp-" + UUID().uuidString.prefix(8), isDirectory: true)
    try FileManager.default.createDirectory(
      at: requestedRoot, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let root = requestedRoot.resolvingSymlinksInPath().standardizedFileURL
    var fixturesMayBeRunning = false
    defer {
      if !fixturesMayBeRunning { try? FileManager.default.removeItem(at: root) }
    }
    let directory = root.appendingPathComponent("service", isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory.appendingPathComponent("tmp"), withIntermediateDirectories: true)
    let script = directory.appendingPathComponent("pnpm-fixture.js")
    try Data(portsServiceFixtureScript.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    try Data(#"{"scripts":{"dev:web":"fixture"}}"#.utf8).write(
      to: directory.appendingPathComponent("package.json"))
    try Data("synthetic: true\n".utf8).write(
      to: directory.appendingPathComponent("tmp/fix-connection.patch.yml"))
    let port = try availableFixturePort()
    try JSONSerialization.data(withJSONObject: ["port": port]).write(
      to: directory.appendingPathComponent("fixture.json"))
    var searchPaths = [
      tools.node.deletingLastPathComponent(), tools.tmux.deletingLastPathComponent(),
      tools.lsof.deletingLastPathComponent(), URL(fileURLWithPath: "/usr/bin"),
      URL(fileURLWithPath: "/bin"),
    ]
    var seenSearchPaths = Set<String>()
    searchPaths = searchPaths.filter { seenSearchPaths.insert($0.path).inserted }
    var environment = try ControlledEnvironment.make(
      homeDirectory: root, temporaryDirectory: root, userName: "fixture",
      searchDirectories: searchPaths)
    environment["TMUX_TMPDIR"] = root.path
    let journal = try OperationJournal(directory: root.appendingPathComponent("audit"))
    let socketName = "ports-owned"
    let executor = PortsOwnedServiceExecutor(
      base: ProcessExecutor(
        policy: try CommandPolicy(allowedExecutableURLs: [tools.tmux, tools.lsof]),
        baseEnvironment: environment),
      tools: tools, socketName: socketName, port: port, audit: journal)
    let inventory = PortsOwnedServiceInventory(
      scanner: try LsofListenerScanner(executor: executor), port: port)
    let native = NativeProcessMetadataInspector()
    var ownedStamps: [Int32: NativeIdentityStamp] = [:]
    do {
      fixturesMayBeRunning = true
      let sibling = try await executor.execute(
        isolatedTmuxCommand(
          tools.tmux, socket: socketName,
          [
            "new-session", "-d", "-s", "sibling", "-c", directory.path,
            "-P", "-F", "#{pid}|#{pane_pid}", "--", tools.node.path, script.path, "--sibling",
          ]))
      try #require(sibling.termination == .exited(0))
      let fields = String(decoding: sibling.stdout, as: UTF8.self).trimmingCharacters(
        in: .whitespacesAndNewlines
      ).split(separator: "|")
      try #require(fields.count == 2)
      let serverPID = try #require(Int32(fields[0]))
      let siblingPID = try #require(Int32(fields[1]))
      let siblingReady = try await waitForFixtureRecord(
        directory.appendingPathComponent("sibling-ready.json"))
      try #require((siblingReady["pid"] as? NSNumber)?.int32Value == siblingPID)
      let serverStamp = try native.stamp(for: serverPID)
      let siblingStamp = try native.stamp(for: siblingPID)
      ownedStamps[serverPID] = serverStamp
      ownedStamps[siblingPID] = siblingStamp
      var options = DshLifecycleOptions()
      options.socketName = socketName
      options.sessionName = "dshweb"
      options.port = port
      options.tmuxURL = tools.tmux
      options.nodeURL = tools.node
      options.pnpmURL = script
      options.startTimeout = .seconds(6)
      options.stopTimeout = .seconds(6)
      options.pollInterval = .milliseconds(30)
      let locator = try ToolLocator(searchDirectories: searchPaths)
      let controller = DshLifecycleController(
        executor: executor, locator: locator, environment: environment,
        inspector: NativeProcessInspector(), options: options, inventory: inventory)
      let configuration = try DshLaunchConfiguration(workingDirectory: directory.path)
      let startResult = await controller.start(configuration: configuration)
      let startDiagnostic = await controller.lastStartFailureDiagnostic?.description ?? "none"
      try #require(
        startResult == .succeeded,
        "controller.start failed with \(startResult) (diagnostic: \(startDiagnostic))")
      let listenerReady = try await waitForFixtureRecord(
        directory.appendingPathComponent("listener-ready.json"))
      let association = try await controller.verifyAssociation(configuration: configuration)
      let listenerPID = try #require((listenerReady["pid"] as? NSNumber)?.int32Value)
      try #require(association.listenerPIDs == [listenerPID])
      let readyPorts = try #require(listenerReady["ports"] as? [UInt16])
      try #require(readyPorts.count == 2 && Set(readyPorts).count == 2)
      try #require(readyPorts.contains(port) && !readyPorts.contains(3080))
      let serviceStamps = try Dictionary(
        uniqueKeysWithValues: association.affectedPIDs.map {
          ($0, try native.stamp(for: $0))
        })
      ownedStamps.merge(serviceStamps) { first, _ in first }
      let paneResult = try await executor.execute(
        isolatedTmuxCommand(
          tools.tmux, socket: socketName,
          [
            "-N", "list-panes", "-t", "=dshweb", "-F", "#{pane_id}",
          ]))
      try #require(paneResult.termination == .exited(0))
      let paneID = String(decoding: paneResult.stdout, as: UTF8.self).trimmingCharacters(
        in: .whitespacesAndNewlines)
      try #require(paneID.hasPrefix("%") && !paneID.contains("\n"))
      await executor.bindOwned(
        pids: association.affectedPIDs, servicePane: paneID, serverStamp: serverStamp)
      await inventory.bindOwned(serviceStamps)
      let dashboard = ServiceDashboardModel(
        colima: PortsServiceNoColima(),
        dsh: DshStatusMonitor(
          executor: executor, locator: locator, httpProbe: PortsServiceNoHTTP(),
          socketName: socketName, port: port, tmuxExecutableURL: tools.tmux, inventory: inventory),
        dshLifecycle: controller)
      let settings = PortsPreferences()
      let policy = PortsPolicySnapshot(
        settings: settings, revision: "owned-readonly", isValid: true)
      #expect(!policy.permitsTermination)
      let router = PortServiceStopRouter(
        inventory: inventory, associations: KnownServiceResolver(dsh: controller, port: port),
        audit: journal, dispatcher: dashboard, policy: { policy }, configuration: { configuration })
      let pid = try #require(association.listenerPIDs.first)
      let confirmation = try await router.prepare(pid: pid)
      #expect(confirmation.action == .serviceStop && confirmation.ports.contains(port))
      #expect(confirmation.ports.count == 2 && !confirmation.ports.contains(3080))
      #expect(Set(confirmation.ports) == Set(readyPorts))
      #expect(dashboard.pendingDshStop == nil && dashboard.reserveDshForPorts() == nil)
      let result = await router.confirm(confirmation)
      #expect(result.didAct && result.outcome == .succeeded && !result.auditWriteFailed)
      #expect(await executor.submittedInterrupts == 1)
      #expect(await executor.intentObservedBeforeInterrupt)
      #expect(await router.confirm(confirmation).reason == .invalidProof)
      #expect(await executor.submittedInterrupts == 1)
      #expect(try native.stamp(for: siblingPID) == siblingStamp)
      #expect(try native.stamp(for: serverPID) == serverStamp)
      let events = await journal.recentPortEvents()
      #expect(events.map(\.stage) == [.intent, .result])
      #expect(
        events.allSatisfy {
          $0.action == .serviceStop && $0.operationID == confirmation.id
            && $0.ports == confirmation.ports
        })
      #expect(events.last?.outcome == .succeeded)
      let reservation = try #require(dashboard.reserveDshForPorts())
      dashboard.releaseDshForPorts(reservation)
      let cleanup = await finishOwned(
        executor: executor, tools: tools, socketName: socketName, directory: directory,
        stamps: ownedStamps)
      #expect(cleanup)
      let identities = ownedStamps.values.sorted(by: { $0.pid < $1.pid }).map {
        [
          "pid": UInt64($0.pid), "realUID": UInt64($0.realUID),
          "effectiveUID": UInt64($0.effectiveUID),
          "startSeconds": $0.startSeconds, "startMicroseconds": $0.startMicroseconds,
        ]
      }
      let evidence: [String: Any] = [
        "route":
          "PortServiceStopRouter -> ServiceDashboardModel -> DshLifecycleController -> private tmux",
        "genericTerminationEnabled": false, "genericTerminatorInstantiated": false,
        "submittedInterrupts": await executor.submittedInterrupts,
        "intentBeforeInterrupt": await executor.intentObservedBeforeInterrupt,
        "auditStages": events.map { $0.stage.rawValue }, "result": result.outcome.rawValue,
        "confirmedPorts": confirmation.ports, "ownedIdentities": identities,
        "actualScanScopes": await inventory.actualScanScopes,
        "allVisibleProjection": "owned process set only; actual lsof uses PID/owned-port scopes",
        "siblingIdentityUnchanged": true, "allOwnedIdentitiesGone": cleanup,
        "cleanup":
          "private release files and awaited finite helpers; no cleanup signals or kill-server",
      ]
      print(
        "Ports service stop evidence: "
          + String(
            decoding: try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]),
            as: UTF8.self))
      if cleanup {
        fixturesMayBeRunning = false
        try FileManager.default.removeItem(at: root)
      }
    } catch {
      let cleaned = await finishOwned(
        executor: executor, tools: tools, socketName: socketName, directory: directory,
        stamps: ownedStamps)
      if cleaned {
        fixturesMayBeRunning = false
        try? FileManager.default.removeItem(at: root)
      }
      throw error
    }
  }

  private func waitForFixtureRecord(_ file: URL) async throws -> [String: Any] {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    repeat {
      if let data = try? Data(contentsOf: file),
        let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        return record
      }
      try await Task.sleep(for: .milliseconds(20))
    } while .now < deadline
    throw DshLifecycleError.timedOut
  }

  private func finishOwned(
    executor: PortsOwnedServiceExecutor, tools: IntegrationTools, socketName: String,
    directory: URL, stamps: [Int32: NativeIdentityStamp]
  ) async -> Bool {
    // Cleanup outlives cancellation, uses only release files and read-only queries,
    // and retains the fixture directory if its finite helpers cannot be verified gone.
    await Task.detached {
      try? Data().write(to: directory.appendingPathComponent("release-service"))
      try? Data().write(to: directory.appendingPathComponent("release-sibling"))
      let deadline = ContinuousClock.now.advanced(by: .seconds(35))
      repeat {
        let gone = stamps.values.allSatisfy { stamp in
          do {
            return try NativeProcessMetadataInspector().stamp(for: stamp.pid) != stamp
          } catch let issue as ProcessDetailsIssue { return issue == .exited } catch {
            return false
          }
        }
        let sessions = try? await executor.execute(
          isolatedTmuxCommand(tools.tmux, socket: socketName, ["-N", "list-sessions"]))
        if gone && sessions?.termination == .exited(1) { return true }
        try? await Task.sleep(for: .milliseconds(50))
      } while .now < deadline
      return false
    }.value
  }
}
