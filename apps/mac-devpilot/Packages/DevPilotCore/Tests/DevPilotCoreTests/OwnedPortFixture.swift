import Darwin
import Foundation

@testable import DevPilotCore

/// A finite helper exclusively created by the calling test. Never discovers or
/// signals another process for cleanup; the release file requests a normal exit.
actor OwnedPortFixture {
  struct Record: Codable, Sendable {
    let pid: Int32
    let realUID: UInt32
    let effectiveUID: UInt32
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let port: UInt16
    let secondPort: UInt16
  }

  let record: Record
  let executableURL: URL
  let directory: URL
  private let process: Process
  private let release: URL

  private init(
    record: Record, executableURL: URL, directory: URL, process: Process, release: URL
  ) {
    self.record = record
    self.executableURL = executableURL
    self.directory = directory
    self.process = process
    self.release = release
  }

  static func launch(
    ignoresTerm: Bool = false, port: UInt16 = 0, lifetimeMilliseconds: Int = 8_000
  ) async throws -> OwnedPortFixture {
    guard port != 3080, (100...30_000).contains(lifetimeMilliseconds) else {
      throw ProcessExecutionError.invalidCommand
    }
    let executable = try fixtureExecutable()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-port-fixture-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let ready = directory.appendingPathComponent("ready.json")
    let release = directory.appendingPathComponent("release")
    let process = Process()
    process.executableURL = executable
    process.currentDirectoryURL = directory
    process.environment = ["PATH": "/usr/bin:/bin", "LANG": "C"]
    process.arguments = [
      "port-listen", ready.path, release.path, ignoresTerm ? "ignore" : "normal",
      String(port), String(lifetimeMilliseconds),
    ]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
      for _ in 0..<200 {
        if let data = try? Data(contentsOf: ready),
          let record = try? JSONDecoder().decode(Record.self, from: data),
          record.pid == process.processIdentifier, record.realUID == getuid(),
          record.effectiveUID == geteuid(), record.port > 0, record.secondPort > 0,
          record.startSeconds > 0, record.startMicroseconds < 1_000_000,
          process.isRunning
        {
          return OwnedPortFixture(
            record: record, executableURL: executable, directory: directory,
            process: process, release: release)
        }
        guard process.isRunning else { throw ProcessExecutionError.launchFailed }
        try await Task.sleep(for: .milliseconds(10))
      }
      throw ProcessExecutionError.launchFailed
    } catch {
      // Preserve the original failure while waiting for the finite helper naturally.
      try? Data().write(to: release)
      await waitForExit(process)
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
  }

  var isRunning: Bool { process.isRunning }

  func finish() async {
    try? Data().write(to: release)
    // The child has a hard maximum lifetime; teardown never broadens to PID/name cleanup.
    await Self.waitForExit(process)
    try? FileManager.default.removeItem(at: directory)
  }

  private static func waitForExit(_ process: Process) async {
    // A cancelled test still sleeps between checks; cleanup must not spin until
    // the child's finite deadline merely because its caller was cancelled.
    await Task.detached {
      while process.isRunning { try? await Task.sleep(for: .milliseconds(10)) }
    }.value
  }

  private static func fixtureExecutable() throws -> URL {
    for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
      let candidate = bundle.bundleURL.deletingLastPathComponent()
        .appendingPathComponent("ProcessFixture")
      if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
    }
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let candidate = package.appendingPathComponent(".build/out/Products/Debug/ProcessFixture")
    guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
      throw ProcessExecutionError.invalidExecutable
    }
    return candidate
  }
}
