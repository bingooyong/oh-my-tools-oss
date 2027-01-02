import Darwin
import Foundation
import Testing
import XCTest

@testable import DevPilotCore

private final class ProcessFixtureBundleMarker: NSObject {}

func processFixtureExecutableURL() throws -> URL {
  // SwiftPM can load the tests into a separate runner. Resolve the bundle
  // from a class defined in the tests to find the fixture built alongside it.
  let bundle = Bundle(for: ProcessFixtureBundleMarker.self).bundleURL
  let fixture = bundle.deletingLastPathComponent().appendingPathComponent("ProcessFixture")
  guard bundle.pathExtension == "xctest", FileManager.default.isExecutableFile(atPath: fixture.path)
  else {
    throw ProcessExecutionError.invalidExecutable
  }
  return fixture
}

private func temporaryDirectory() throws -> URL {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  return directory
}

private func executor(for fixture: URL) throws -> ProcessExecutor {
  let policy = try CommandPolicy(allowedExecutableURLs: [fixture])
  return ProcessExecutor(
    policy: policy,
    baseEnvironment: ["PATH": "/usr/bin:/bin", "LANG": "C"],
    terminationGrace: .milliseconds(50),
    drainGrace: .milliseconds(50))
}

@Suite("Process executor", .serialized, .timeLimit(.minutes(1)))
struct ProcessExecutorTests {
  @Test func preservesLiteralArgumentsAndControlledEnvironment() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let command = CommandSpec(
      executableURL: fixture,
      arguments: ["echo", "a b", "'quotes'", "; touch never", "$(nope)", "雪"],
      workingDirectoryURL: directory,
      environment: .init(set: ["PROCESS_FIXTURE_VALUE": "synthetic-value"]))

    let output = try await executor(for: fixture).execute(command)
    let text = String(decoding: output.stdout, as: UTF8.self)
    #expect(output.termination == .exited(0))
    let expectedDirectory =
      directory.path.hasPrefix("/var/") ? "/private\(directory.path)" : directory.path
    #expect(text.contains("cwd=\(expectedDirectory)"))
    #expect(text.contains("env=synthetic-value"))
    #expect(text.contains("argv[0]=a b"))
    #expect(text.contains("argv[1]='quotes'"))
    #expect(text.contains("argv[2]=; touch never"))
    #expect(text.contains("argv[3]=$(nope)"))
    #expect(text.contains("argv[4]=雪"))
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("never").path))
  }

  @Test func drainsBothStreamsWithSharedBoundedCapture() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let command = CommandSpec(
      executableURL: fixture, arguments: ["flood"], workingDirectoryURL: directory,
      timeout: .seconds(5), outputLimit: 8_192)
    let output = try await executor(for: fixture).execute(command)
    #expect(output.termination == .exited(0))
    #expect(output.truncated)
    #expect(output.stdout.count + output.stderr.count <= 8_192)
    #expect(!output.outputIncomplete)
  }

  @Test func preservesNonzeroExitWithoutTreatingItAsAState() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = try await executor(for: fixture).execute(
      CommandSpec(
        executableURL: fixture, arguments: ["exit"], workingDirectoryURL: directory))
    #expect(output.termination == .exited(7))
    #expect(String(decoding: output.stderr, as: UTF8.self).contains("synthetic nonzero"))
    #expect(output.requiresReprobe)
  }

  @Test func timeoutOnlyTerminatesTheOwnedProcess() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let clock = ContinuousClock()
    let startedAt = clock.now
    let output = try await executor(for: fixture).execute(
      CommandSpec(
        executableURL: fixture, arguments: ["hang"], workingDirectoryURL: directory,
        timeout: .milliseconds(50)))
    #expect(output.termination == .timedOut)
    #expect(!output.cleanupPending)
    #expect(output.requiresReprobe)
    #expect(clock.now - startedAt < .seconds(1))
  }

  @Test func cancellationOnlyTerminatesTheOwnedProcess() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let executor = try executor(for: fixture)
    let task = Task {
      try await executor.execute(
        CommandSpec(
          executableURL: fixture, arguments: ["hang"], workingDirectoryURL: directory,
          timeout: .seconds(5)))
    }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    let output = try await task.value
    #expect(output.termination == .cancelled)
    #expect(!output.cleanupPending)
    #expect(output.requiresReprobe)
  }

  @Test func cancellationBeforeLaunchDoesNotStartTheFixture() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appendingPathComponent("started")
    let gate = LaunchGate()
    let executor = try executor(for: fixture)
    let task = Task {
      await gate.wait()
      return try await executor.execute(
        CommandSpec(
          executableURL: fixture, arguments: ["touch", marker.path], workingDirectoryURL: directory)
      )
    }
    task.cancel()
    await gate.open()
    let output = try await task.value
    #expect(output.termination == .cancelled)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
  }

  @Test func timeoutReportsCleanupPendingWhenOwnedProcessIgnoresTerm() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appendingPathComponent("fixture-cleaned-up")
    let clock = ContinuousClock()
    let startedAt = clock.now
    let output = try await executor(for: fixture).execute(
      CommandSpec(
        executableURL: fixture, arguments: ["ignore-term", marker.path],
        workingDirectoryURL: directory,
        timeout: .milliseconds(50)))
    #expect(output.termination == .timedOut)
    #expect(output.cleanupPending)
    #expect(output.requiresReprobe)
    #expect(clock.now - startedAt < .seconds(1))
    try await Task.sleep(for: .milliseconds(300))
    #expect(FileManager.default.fileExists(atPath: marker.path))
  }

  @Test func inheritedPipeDoesNotKeepCompletedChildWaitUnbounded() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let clock = ContinuousClock()
    let startedAt = clock.now
    let output = try await executor(for: fixture).execute(
      CommandSpec(
        executableURL: fixture, arguments: ["inherited-pipe"], workingDirectoryURL: directory))
    #expect(output.termination == .exited(0))
    #expect(output.outputIncomplete)
    #expect(output.requiresReprobe)
    #expect(clock.now - startedAt < .seconds(1))
  }

  @Test func timeoutDoesNotSignalDescendantHeldByTheFixture() async throws {
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let ready = directory.appendingPathComponent("descendant-ready")
    let release = directory.appendingPathComponent("descendant-release")
    let marker = directory.appendingPathComponent("descendant-survived")
    let output = try await executor(for: fixture).execute(
      CommandSpec(
        executableURL: fixture,
        arguments: ["term-parent-with-descendant", ready.path, release.path, marker.path],
        workingDirectoryURL: directory, timeout: .seconds(2)))
    #expect(FileManager.default.fileExists(atPath: ready.path))
    #expect(output.termination == .timedOut)
    #expect(output.outputIncomplete)
    try Data().write(to: release)
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !FileManager.default.fileExists(atPath: marker.path), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(FileManager.default.fileExists(atPath: marker.path))
  }
}

// /dev/fd covers the entire process. SwiftPM runs XCTest separately from the
// Swift Testing suites whose concurrent subprocesses also open pipes.
final class ProcessExecutorDescriptorTests: XCTestCase {
  func testRepeatedCommandsCloseTheirPipeDescriptors() async throws {
    executionTimeAllowance = 60
    let fixture = try processFixtureExecutableURL()
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let executor = try executor(for: fixture)
    let command = CommandSpec(
      executableURL: fixture, arguments: ["echo"], workingDirectoryURL: directory)
    // Initialize Foundation/Dispatch before measuring steady-state ownership.
    // Descriptor snapshots reveal only types, never paths or user data.
    _ = try await executor.execute(command)
    let typesBefore = try descriptorTypes()
    let pipesBefore = typesBefore.values.filter { $0 == "pipe" }.count
    for _ in 0..<4 {
      for _ in 0..<12 {
        let output = try await executor.execute(command)
        XCTAssertEqual(output.termination, .exited(0))
        XCTAssertFalse(output.cleanupPending)
        XCTAssertFalse(output.outputIncomplete)
        let typesAfter = try descriptorTypes()
        XCTAssertLessThanOrEqual(typesAfter.values.filter { $0 == "pipe" }.count, pipesBefore)
      }
    }
  }

  private func descriptorTypes() throws -> [Int32: String] {
    var types: [Int32: String] = [:]
    for raw in try FileManager.default.contentsOfDirectory(atPath: "/dev/fd") {
      guard let descriptor = Int32(raw) else { continue }
      var info = stat()
      guard Darwin.fstat(descriptor, &info) == 0 else { continue }
      switch info.st_mode & S_IFMT {
      case S_IFIFO: types[descriptor] = "pipe"
      case S_IFSOCK: types[descriptor] = "socket"
      case S_IFREG: types[descriptor] = "file"
      case S_IFCHR: types[descriptor] = "character"
      default: types[descriptor] = "other"
      }
    }
    return types
  }
}

private actor LaunchGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var opened = false

  func wait() async {
    guard !opened else { return }
    await withCheckedContinuation { continuation in self.continuation = continuation }
  }

  func open() {
    opened = true
    continuation?.resume()
    continuation = nil
  }
}
