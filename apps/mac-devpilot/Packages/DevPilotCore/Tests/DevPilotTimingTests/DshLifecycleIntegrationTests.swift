import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private let supervisedNodeFixture = #"""
  #!/usr/bin/env node
  const fs = require('node:fs');
  const net = require('node:net');
  const { spawn } = require('node:child_process');
  const path = require('node:path');
  const config = JSON.parse(fs.readFileSync('fixture.json', 'utf8'));
  if (process.argv[2] === '--child') {
    const server = net.createServer(socket => socket.end('HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n'));
    server.listen(config.port, '127.0.0.1', () => {
      fs.writeFileSync('listener-ready.json', JSON.stringify({pid: process.pid}));
    });
    process.on('SIGINT', () => server.close(() => process.exit(0)));
    setInterval(() => {
      if (!fs.existsSync(__dirname) || fs.existsSync('release-service')) process.exit(0);
    }, 50);
    setTimeout(() => process.exit(1), 30000);
  } else {
    const args = process.argv.slice(2);
    fs.writeFileSync('launch-receipt.json', JSON.stringify({
      argv: args, pnpmHome: process.env.PNPM_HOME || null,
      staleMarker: process.env.DEVPILOT_STALE_FIXTURE || null,
      verifyDeps: process.env.npm_config_verify_deps_before_run,
      corepackNetwork: process.env.COREPACK_ENABLE_NETWORK,
      corepackPrompt: process.env.COREPACK_ENABLE_DOWNLOAD_PROMPT,
      directory: process.cwd(), pid: process.pid,
    }));
    const child = spawn(process.execPath, [__filename, '--child'], { stdio: 'inherit' });
    process.on('SIGINT', () => {});
    child.on('exit', () => process.exit(0));
    setTimeout(() => process.exit(1), 32000);
  }
  """#

struct IntegrationTools: Sendable {
  let tmux: URL
  let node: URL
  let lsof: URL

  static func find() throws -> Self? {
    let defaultDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
      .split(separator: ":")
      .map(String.init)
      .filter { $0.hasPrefix("/") && !$0.contains(":") }
    var unique: [URL] = []
    var seen = Set<String>()
    for dir in (defaultDirs + pathDirs).prefix(32) where seen.insert(dir).inserted {
      unique.append(URL(fileURLWithPath: dir, isDirectory: true))
    }
    let locator = try ToolLocator(searchDirectories: unique)
    guard let tmux = try? locator.locate("tmux"), let node = try? locator.locate("node") else {
      return nil
    }
    return Self(
      tmux: tmux.executableURL, node: node.executableURL,
      lsof: URL(fileURLWithPath: "/usr/sbin/lsof"))
  }
}

func availableFixturePort() throws -> UInt16 {
  let descriptor = socket(AF_INET, SOCK_STREAM, 0)
  guard descriptor >= 0 else { throw DshLifecycleError.queryFailed }
  defer { close(descriptor) }
  var address = sockaddr_in()
  address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
  address.sin_family = sa_family_t(AF_INET)
  address.sin_addr.s_addr = inet_addr("127.0.0.1")
  let bound = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
  }
  guard bound == 0 else { throw DshLifecycleError.queryFailed }
  var length = socklen_t(MemoryLayout<sockaddr_in>.size)
  let queried = withUnsafeMutablePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
  }
  guard queried == 0 else { throw DshLifecycleError.queryFailed }
  let port = UInt16(bigEndian: address.sin_port)
  guard port > 0, port != 3080 else { throw DshLifecycleError.invalidConfiguration }
  return port
}

func isolatedTmuxCommand(_ tool: URL, socket: String, _ arguments: [String]) -> CommandSpec {
  .init(
    executableURL: tool, arguments: ["-f", "/dev/null", "-L", socket] + arguments,
    workingDirectoryURL: URL(fileURLWithPath: "/"), timeout: .seconds(3), outputLimit: 65_536)
}

// tmux reports new-session before the pane finishes exec. Sampling during
// env -> node can legitimately fail the native inspector's double read.
// Wait only for the fixture's exec receipt. Readiness, PID and listener
// checks still run against the real process through the production controller.
private struct FixtureLaunchExecutor: ProcessExecuting {
  let base: ProcessExecutor
  let receipt: URL

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    let output = try await base.execute(command)
    if command.arguments.contains("new-session"), output.termination == .exited(0) {
      let deadline = ContinuousClock.now.advanced(by: .seconds(5))
      while !FileManager.default.fileExists(atPath: receipt.path) {
        guard ContinuousClock.now < deadline else { throw DshLifecycleError.timedOut }
        try await Task.sleep(for: .milliseconds(10))
      }
    }
    return output
  }
}

@Suite("Isolated real dsh lifecycle", .serialized)
struct DshLifecycleIntegrationTests {
  @Test func fixedLaunchClearsStaleServerEnvironmentAndConfirmedStopPreservesSibling() async throws
  {
    let tools = try #require(
      try IntegrationTools.find(), "This macOS integration requires installed tmux and node")
    let requestedRoot = URL(fileURLWithPath: "/tmp").appendingPathComponent(
      "dpl-" + UUID().uuidString.prefix(8), isDirectory: true
    )
    try FileManager.default.createDirectory(
      at: requestedRoot.appendingPathComponent("service ' literal/tmp"),
      withIntermediateDirectories: true)
    let root = requestedRoot.resolvingSymlinksInPath().standardizedFileURL
    let directory = root.appendingPathComponent("service ' literal", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = directory.appendingPathComponent("pnpm-fixture.js")
    try Data(supervisedNodeFixture.utf8).write(to: fixture)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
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
    environment["PNPM_HOME"] = "/synthetic/stale/pnpm"
    environment["DEVPILOT_STALE_FIXTURE"] = "must-not-reach-child"
    let executor = ProcessExecutor(
      policy: try CommandPolicy(allowedExecutableURLs: [tools.tmux, tools.lsof]),
      baseEnvironment: environment)
    let socketName = "lifecycle"
    // A fixed five-second sleep can expire during the two four-second lifecycle operations.
    // Keep the sibling alive through the identity check, even on a busy build host.
    let siblingScript = root.appendingPathComponent("sibling.js")
    let releaseSibling = root.appendingPathComponent("release-sibling")
    let siblingSource = """
      const fs = require('node:fs');
      setInterval(() => {
        if (!fs.existsSync(__dirname) || fs.existsSync(__dirname + '/release-sibling')) process.exit(0);
      }, 50);
      setTimeout(() => process.exit(1), 30000);
      """
    try Data(siblingSource.utf8).write(to: siblingScript)
    let sibling = try await executor.execute(
      isolatedTmuxCommand(
        tools.tmux, socket: socketName,
        [
          "new-session", "-d", "-s", "sibling", "-P", "-F", "#{session_id}|#{pane_id}|#{pane_pid}",
          "--", tools.node.path, siblingScript.path,
        ]))
    try #require(sibling.termination == .exited(0))
    let siblingIdentity = sibling.stdout
    var options = DshLifecycleOptions()
    options.socketName = socketName
    options.sessionName = "fixture"
    options.port = port
    options.tmuxURL = tools.tmux
    options.nodeURL = tools.node
    options.pnpmURL = fixture
    options.startTimeout = .seconds(4)
    options.stopTimeout = .seconds(4)
    options.pollInterval = .milliseconds(30)
    let controller = DshLifecycleController(
      executor: FixtureLaunchExecutor(
        base: executor, receipt: directory.appendingPathComponent("launch-receipt.json")),
      locator: try ToolLocator(searchDirectories: searchPaths),
      environment: environment,
      inspector: NativeProcessInspector(), options: options)
    let configuration = try DshLaunchConfiguration(workingDirectory: directory.path)
    let start = await controller.start(configuration: configuration)
    #expect(start == .succeeded)
    if start == .succeeded {
      let receipt = try #require(
        try JSONSerialization.jsonObject(
          with: Data(contentsOf: directory.appendingPathComponent("launch-receipt.json")))
          as? [String: Any])
      #expect(receipt["pnpmHome"] is NSNull)
      #expect(receipt["staleMarker"] is NSNull)
      #expect(receipt["verifyDeps"] as? String == "false")
      #expect(receipt["corepackNetwork"] as? String == "0")
      #expect(receipt["corepackPrompt"] as? String == "0")
      let reportedDirectory = try #require(receipt["directory"] as? String)
      // Foundation can shorten /private/tmp to /tmp; Node reports the physical cwd.
      // Compare the directory itself instead of these equivalent path spellings.
      var reportedIdentity = stat()
      var expectedIdentity = stat()
      try #require(stat(reportedDirectory, &reportedIdentity) == 0)
      try #require(stat(directory.path, &expectedIdentity) == 0)
      #expect(reportedIdentity.st_dev == expectedIdentity.st_dev)
      #expect(reportedIdentity.st_ino == expectedIdentity.st_ino)
      #expect(
        receipt["argv"] as? [String] == [
          "run", "dev:web", "--skip-build", "--", "--patch",
          directory.appendingPathComponent("tmp/fix-connection.patch.yml").path,
        ])
      let confirmation = try await controller.prepareStop(configuration: configuration)
      #expect(!confirmation.listenerPIDs.isEmpty)
      let stopped = await controller.stop(confirmation, configuration: configuration)
      #expect(stopped == .succeeded)
      let preserved = try await executor.execute(
        isolatedTmuxCommand(
          tools.tmux, socket: socketName,
          ["-N", "list-panes", "-t", "=sibling", "-F", "#{session_id}|#{pane_id}|#{pane_pid}"]))
      #expect(preserved.termination == .exited(0))
      #expect(preserved.stdout == siblingIdentity)
    }
    try Data().write(to: directory.appendingPathComponent("release-service"))
    try Data().write(to: releaseSibling)
    // Every fixture has a finite lifetime. No cleanup command can target a user server/process.
    let deadline = ContinuousClock.now.advanced(by: .seconds(9))
    var vanished = false
    repeat {
      let sessions = try await executor.execute(
        isolatedTmuxCommand(
          tools.tmux, socket: socketName,
          ["-N", "list-sessions"]))
      if sessions.termination == .exited(1) {
        vanished = true
        break
      }
      try await Task.sleep(for: .milliseconds(100))
    } while ContinuousClock.now < deadline
    #expect(vanished)
  }
}
