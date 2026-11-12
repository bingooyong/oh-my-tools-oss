import Darwin
import DevPilotCore
import Foundation

/// Executed only inside a newly-created test bundle named MacDevPilot. This host
/// never imports production preferences, services, login items or configuration.
@main
struct ManagedRuntimeHarness {
  struct Failure: Error { let message: String }
  static func require(_ condition: Bool, _ message: String) throws {
    guard condition else { throw Failure(message: message) }
  }

  static func main() async {
    do { try await run() } catch {
      // Only stable test step identifiers are emitted, never service output/env.
      let message = (error as? Failure)?.message ?? "runtime-harness-error"
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(1)
    }
  }

  static func run() async throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 6, let pythonPort = Int(arguments[4]), let nodePort = Int(arguments[5])
    else {
      throw Failure(message: "invalid-harness-arguments")
    }
    let stage = URL(fileURLWithPath: arguments[0]).resolvingSymlinksInPath()
    let tmux = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
    let python = URL(fileURLWithPath: arguments[2]).resolvingSymlinksInPath()
    let node = URL(fileURLWithPath: arguments[3]).resolvingSymlinksInPath()
    let own = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let runner = own.deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Helpers/DevPilotRunner")
    let env = try ControlledEnvironment.make(
      homeDirectory: stage, temporaryDirectory: stage,
      userName: "fixture",
      searchDirectories: [
        node.deletingLastPathComponent(), python.deletingLastPathComponent(),
        URL(fileURLWithPath: "/usr/bin"), URL(fileURLWithPath: "/bin"),
      ])
    let lsof = URL(fileURLWithPath: "/usr/sbin/lsof")
    let executor = ProcessExecutor(
      policy: try CommandPolicy(allowedExecutableURLs: [lsof]), baseEnvironment: env)
    let inventory = PortInventoryService(scanner: try LsofListenerScanner(executor: executor))
    let suffix = UUID().uuidString.lowercased()
    let services = [
      definition(
        "python", executable: python.path, script: "server.py", port: pythonPort,
        stage: stage, suffix: suffix),
      definition(
        "node", executable: node.path, script: "server.js", port: nodePort,
        stage: stage, suffix: suffix),
    ]
    let snapshot = try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: services))
    let state = stage.appendingPathComponent("ownership")
    let controller = try ManagedTmuxController(
      tmuxURL: tmux, runnerURL: runner, stateDirectory: state,
      inventory: inventory, environment: env, socketName: "fixture-" + suffix, snapshot: snapshot)
    defer {
      // Cooperative emergency cleanup only; finite servers also self-expire.
      for name in ["python", "node", "timeout"] {
        try? Data().write(to: stage.appendingPathComponent(name + ".release"))
      }
    }
    var results: [String: Bool] = [:]
    for service in services {
      let start = await controller.start(service: service, snapshot: snapshot)
      try require(
        start.submitted && start.error == nil,
        "start-\(service.id)-\(start.error?.rawValue ?? "unknown")")
      var observation = await controller.probe(service: service)
      for _ in 0..<20 where observation.state != .running {
        try await Task.sleep(for: .milliseconds(100))
        observation = await controller.probe(service: service)
      }
      try require(observation.state == .running && observation.owned, "running-" + service.id)
      try require(
        start.observation.http == .init(statusCode: 204)
          && observation.http == .init(statusCode: 204), "http-evidence-" + service.id)
      results[service.id + "-http-evidence"] = true
      let footprint = try await controller.footprint(service: service, snapshot: snapshot)
      try require(
        footprint.root.pid == observation.processID && !footprint.sockets.isEmpty,
        "footprint-" + service.id)
      results[service.id + "-running"] = true
      let duplicate = await controller.start(service: service, snapshot: snapshot)
      try require(
        !duplicate.submitted && duplicate.error == .externalSession,
        "duplicate-refusal-" + service.id)
      results[service.id + "-duplicate-refused"] = true
    }
    // A new controller/App instance can prove ownership from disk and the exact
    // native birth stamp; the socket or service name alone never grants it.
    let restored = try ManagedTmuxController(
      tmuxURL: tmux, runnerURL: runner, stateDirectory: state,
      inventory: inventory, environment: env, socketName: "fixture-" + suffix, snapshot: snapshot)
    let removed = try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: 1,
        settings: GlobalSettings(), toolPaths: ToolPaths(), services: []))
    await restored.updateConfiguration(removed)
    let protected = try await restored.protectedFootprints()
    try require(protected.count == services.count, "removed-configuration-protection")
    results["removed-services-protected"] = true
    await restored.updateConfiguration(snapshot)
    let first = services[0]
    let stale = try await restored.prepareStop(service: first, snapshot: snapshot)
    await restored.invalidateConfiguration()
    let rejected = await restored.stop(stale, service: first, snapshot: snapshot)
    try require(!rejected.submitted, "configuration-revocation")
    await restored.updateConfiguration(snapshot)
    let invalidatedStart = await controller.start(service: first, snapshot: snapshot)
    try require(!invalidatedStart.submitted, "owned-duplicate-refusal")
    results["ownership-restored"] = await restored.probe(service: first).owned
    results["configuration-revoked-confirmation"] = true
    for service in services {
      let confirmation = try await restored.prepareStop(service: service, snapshot: snapshot)
      let stopped = await restored.stop(confirmation, service: service, snapshot: snapshot)
      try require(
        stopped.submitted && stopped.observation.state == .stopped && stopped.error == nil,
        "stop-\(service.id)-\(stopped.error?.rawValue ?? stopped.observation.state.rawValue)")
      let replay = await restored.stop(confirmation, service: service, snapshot: snapshot)
      try require(
        !replay.submitted && replay.error == .invalidRequest, "replay-refusal-" + service.id)
      results[service.id + "-stopped"] = true
      results[service.id + "-replay-refused"] = true
      if service.id == first.id {
        let other = await restored.probe(service: services[1])
        try require(other.state == .running && other.owned, "sibling-survival")
        results["sibling-survived"] = true
      }
    }
    try require(try await restored.protectedFootprints().isEmpty, "stopped-records-not-protected")
    results["stopped-records-not-protected"] = true
    let timeoutService = definition(
      "timeout", executable: python.path, script: "server.py",
      port: pythonPort, stage: stage, suffix: suffix, healthPath: "never-ready")
    let timeoutSnapshot = try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: 1,
        settings: GlobalSettings(), toolPaths: ToolPaths(), services: [timeoutService]))
    await restored.updateConfiguration(timeoutSnapshot)
    let beganTimeout = ContinuousClock.now
    let timeoutResult = await restored.start(service: timeoutService, snapshot: timeoutSnapshot)
    try require(
      timeoutResult.submitted && timeoutResult.error == .healthTimedOut
        && timeoutResult.observation.owned, "unhealthy-startup-keeps-ownership")
    try require(
      timeoutResult.observation.http == .init(statusCode: 503),
      "unhealthy-startup-preserves-http-evidence")
    results["unhealthy-startup-http-evidence"] = true
    try require(
      beganTimeout.duration(to: .now) >= .seconds(4)
        && beganTimeout.duration(to: .now) < .seconds(10), "startup-timeout-bound")
    let timeoutConfirmation = try await restored.prepareStop(
      service: timeoutService, snapshot: timeoutSnapshot)
    let timeoutStopped = await restored.stop(
      timeoutConfirmation, service: timeoutService, snapshot: timeoutSnapshot)
    try require(
      timeoutStopped.submitted && timeoutStopped.observation.state == .stopped,
      "unhealthy-owned-stop")
    results["startup-timeout-bound"] = true
    results["unhealthy-owned-stoppable"] = true
    try require(
      !FileManager.default.fileExists(atPath: stage.appendingPathComponent("INJECTION").path),
      "literal-argv")
    results["literal-argv"] = true
    results["real-user-services-touched"] = false
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(results).write(to: stage.appendingPathComponent("result.json"))
  }

  static func definition(
    _ name: String, executable: String, script: String, port: Int,
    stage: URL, suffix: String, healthPath: String = "fixture"
  ) -> ServiceDefinition {
    ServiceDefinition(
      id: "fixture." + name, name: name,
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: name + "-" + suffix, workingDirectory: stage.path, executable: executable,
          arguments: [
            stage.appendingPathComponent(script).path, String(port),
            stage.appendingPathComponent(name + ".release").path, ";", "$(touch INJECTION)",
          ],
          unsetEnvironment: ["PNPM_HOME"], environment: ["FIXTURE_LITERAL": "$(unexpanded)"],
          logFile: stage.appendingPathComponent(name + ".log").path, expectedPorts: [port],
          health: HTTPHealthConfiguration(
            url: "http://127.0.0.1:\(port)/\(healthPath)", startupTimeoutSeconds: 4,
            probeIntervalSeconds: 1))))
  }
}
