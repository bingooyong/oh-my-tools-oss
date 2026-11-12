import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("Managed service runtime", .serialized, .timeLimit(.minutes(1)))
struct ManagedRuntimeTests {
  private func directory() throws -> URL {
    let result = FileManager.default.temporaryDirectory.appendingPathComponent(
      "managed-test-\(UUID())"
    )
    .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(
      at: result, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    return result
  }

  private func environment(_ directory: URL) throws -> [String: String] {
    try ControlledEnvironment.make(
      homeDirectory: directory, temporaryDirectory: directory,
      userName: "fixture",
      searchDirectories: [URL(fileURLWithPath: "/usr/bin"), URL(fileURLWithPath: "/bin")])
  }

  private func service(
    _ directory: URL, executable: String = "/usr/bin/true", arguments: [String] = []
  ) -> ServiceDefinition {
    ServiceDefinition(
      id: "fixture.generic", name: "Generic",
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: "fixture-generic", workingDirectory: directory.path, executable: executable,
          arguments: arguments, unsetEnvironment: [], environment: [:],
          logFile: directory.appendingPathComponent("output.log").path,
          expectedPorts: [54_321],
          health: HTTPHealthConfiguration(url: "http://127.0.0.1:54321/health"))))
  }

  @Test func requestParserOnlyAcceptsBoundedPrivateLaunchAddress() throws {
    let id = UUID().uuidString.lowercased()
    let path = "/private/tmp/dp-\(getuid())-\(id)/s"
    #expect(
      try RunnerRequestParser.parse(arguments: ["--managed-launch", id, "--socket", path])
        == .managedLaunch(requestID: UUID(uuidString: id)!, socketPath: path))
    for args in [
      ["--managed-launch", id.uppercased(), "--socket", path],
      ["--managed-launch", id, "--socket", "/tmp/arbitrary.sock"],
      ["--managed-launch", id, "--socket", path, ";", "kill-server"],
      ["--managed-launch", "$(touch)", "--socket", path],
    ] {
      #expect(throws: RunnerRequestError.unsupportedArguments) {
        try RunnerRequestParser.parse(arguments: args)
      }
    }
  }

  @Test func planPreservesLiteralArgumentsAndRejectsInterpreterEnvironment() throws {
    let dir = try directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let arguments = [";", "$(touch should-not-exist)", "quote'\"", "a b"]
    let plan = try ManagedLaunchPlan.make(
      service: service(dir, arguments: arguments), environment: environment(dir))
    #expect(plan.arguments == arguments)
    #expect(plan.environment["PATH"] == "/usr/bin:/bin")
    try plan.validate()
    var env = try environment(dir)
    env["NODE_OPTIONS"] = "--require untrusted.js"
    #expect(throws: (any Error).self) {
      try ManagedLaunchPlan.make(service: service(dir), environment: env)
    }
    #expect(
      !FileManager.default.fileExists(atPath: dir.appendingPathComponent("should-not-exist").path))
  }

  @Test func approvedExecutableReplacementIsRejected() throws {
    let dir = try directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let copy = dir.appendingPathComponent("tool")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: copy)
    let plan = try ManagedLaunchPlan.make(
      service: service(dir, executable: copy.path), environment: environment(dir))
    try plan.validate()
    try FileManager.default.removeItem(at: copy)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/false"), to: copy)
    #expect(throws: ManagedServiceError.executableChanged) { try plan.validate() }
  }

  @Test func socketAuthenticatesOSPeerAndFramesLiteralData() async throws {
    let listener = try ManagedSocketListener(requestID: UUID())
    let client = try ManagedSocket.connect(path: listener.path)
    let server = try await managedIO { try listener.accept() }
    #expect(try server.peer().pid == getpid())
    #expect(try client.peer().uid == getuid())
    let request = ManagedHandshake(requestID: UUID(), phase: "; $(literal)")
    try client.send(request)
    let received = try await managedIO { try server.receive(ManagedHandshake.self) }
    #expect(received.requestID == request.requestID)
    #expect(received.phase == request.phase)
    var info = stat()
    #expect(lstat(listener.path, &info) == 0)
    #expect(info.st_mode & 0o777 == 0o600)
  }

  @Test func oversizedFrameIsRejectedBeforeReadingPayload() async throws {
    let listener = try ManagedSocketListener(requestID: UUID())
    let client = try ManagedSocket.connect(path: listener.path)
    let server = try await managedIO { try listener.accept() }
    let bytes: [UInt8] = [0xff, 0xff, 0xff, 0xff]
    #expect(
      bytes.withUnsafeBytes { Darwin.write(client.descriptor, $0.baseAddress, $0.count) } == 4)
    await #expect(throws: ManagedServiceError.invalidRequest) {
      try await managedIO { try server.receive(ManagedHandshake.self) }
    }
  }

  @Test func abandonedSocketReadCancelsWithoutWaitingForDeadline() async throws {
    let listener = try ManagedSocketListener(requestID: UUID())
    let client = try ManagedSocket.connect(path: listener.path)
    let server = try await managedIO { try listener.accept() }
    let reader = Task { try await managedIO { try server.receive(ManagedHandshake.self) } }
    try await Task.sleep(for: .milliseconds(30))
    let began = ContinuousClock.now
    reader.cancel()
    await #expect(throws: CancellationError.self) { try await reader.value }
    #expect(began.duration(to: .now) < .seconds(1))
    _ = client
  }

  @Test func partialHeaderExpires() async throws {
    var fds = [Int32](repeating: -1, count: 2)
    #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
    let first = try ManagedSocket(
      descriptor: fds[0], deadline: .now.advanced(by: .milliseconds(120)))
    let second = try ManagedSocket(descriptor: fds[1], deadline: .now.advanced(by: .seconds(1)))
    var byte: UInt8 = 0
    #expect(Darwin.write(second.descriptor, &byte, 1) == 1)
    await #expect(throws: ManagedServiceError.expired) {
      try await managedIO { try first.receive(ManagedHandshake.self) }
    }
  }

  @Test func metadataHostCannotUseRunnerLaunchEntryPoint() {
    #expect(throws: ManagedServiceError.unauthorizedPeer) {
      try ManagedRunner.run(requestID: UUID(), socketPath: "/tmp/no-connection")
    }
  }

  @Test func unsafeOwnershipDirectoryIsRejectedAndUnchanged() throws {
    let dir = try directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let link = dir.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir)
    #expect(throws: ManagedServiceError.unsafeStorage) {
      try ManagedOwnershipStore(directory: link)
    }
    #expect(chmod(dir.path, 0o755) == 0)
    #expect(throws: ManagedServiceError.unsafeStorage) { try ManagedOwnershipStore(directory: dir) }
    var info = stat()
    #expect(lstat(dir.path, &info) == 0)
    #expect(info.st_mode & 0o777 == 0o755)
  }

  @Test func unsafeOwnershipFileRefusesReadAndReplacement() throws {
    let dir = try directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try ManagedOwnershipStore(directory: dir)
    let current = try ManagedProcessStamp.read(getpid())
    let runtime = try ManagedExecutableStamp.read(current.executable)
    let record = ManagedOwnershipRecord(
      serviceID: "fixture.generic", executionDigest: "digest",
      socketName: "fixture", sessionName: "fixture", sessionID: "$1", windowID: "@1", paneID: "%1",
      created: 1, server: current, runner: current, runtime: runtime, directory: dir,
      active: current)
    try store.save(record)
    #expect(try store.load(serviceID: record.serviceID) == record)
    let files = try FileManager.default.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: nil)
    let file = try #require(files.first)
    #expect(chmod(file.path, 0o644) == 0)
    #expect(throws: ManagedServiceError.unsafeStorage) {
      try store.load(serviceID: record.serviceID)
    }
    #expect(throws: ManagedServiceError.unsafeStorage) { try store.save(record) }
  }

  @Test func staleConfigurationCannotSubmitLaunch() async throws {
    let dir = try directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let definition = service(dir)
    let snapshot = try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: [definition]
      ))
    let controller = try ManagedTmuxController(
      tmuxURL: URL(fileURLWithPath: "/usr/bin/true"),
      runnerURL: URL(fileURLWithPath: "/usr/bin/true"), stateDirectory: dir,
      inventory: ManagedEmptyInventory(), environment: environment(dir))
    let result = await controller.start(service: definition, snapshot: snapshot)
    #expect(result.error == .configurationChanged)
    #expect(!result.submitted)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("output.log").path))
  }

  @Test func configuredHTTPRejectsRemoteAndCredentials() async {
    for url in ["https://example.com/", "http://127.0.0.1/?token=secret", "http://u:p@127.0.0.1/"] {
      #expect(await LoopbackHTTPProbe().probe(url: url).error == .invalidRequest)
    }
  }
}

private struct ManagedEmptyInventory: PortInventoryProviding {
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    PortScanSnapshot(
      result: .init(
        scope: scope, observedAt: Date(), elapsed: .zero,
        sockets: [], status: .ready), generation: 1)
  }
}
