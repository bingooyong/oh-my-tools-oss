import CryptoKit
import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("HostsPrivilegedWriter Hardened Security Tests")
struct HostsPrivilegedWriterTests {
  // MARK: - Happy Path & Cleanup

  @Test func happyPathAtomicReplaceAndStagedFileCleanup() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    let proposed = "127.0.0.1 localhost\n127.0.0.1 dev.local\n"
    let outcome = try await writer.apply(
      HostsWriteRequest(
        proposedContent: proposed,
        expectedBeforeHash: fixture.initialHash,
        flushDNS: true
      )
    )

    let expectedHash = sha256Hex(Data(proposed.utf8))
    #expect(outcome.appliedHash == expectedHash)
    #expect(outcome.dnsFlushWarning == nil)

    let onDisk = try String(contentsOf: fixture.targetURL, encoding: .utf8)
    #expect(onDisk == proposed)

    // Staged file must be unconditionally unlinked and directory left empty.
    let stagedPath = try #require(await executor.lastStagedPath)
    #expect(!FileManager.default.fileExists(atPath: stagedPath))
    let remaining = try FileManager.default.contentsOfDirectory(atPath: fixture.stagingDirURL.path)
    #expect(remaining.isEmpty)
    #expect(await executor.lastStagedMode == 0o600)
    #expect(await executor.callCount == 1)
  }

  // MARK: - Drift & Hash Integrity

  @Test func externalDriftRefusedBeforeElevation() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    // Simulate external edit after baseline was captured.
    try "127.0.0.1 localhost\n10.0.0.99 drifted.local\n".write(
      to: fixture.targetURL,
      atomically: true,
      encoding: .utf8
    )

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.externalDriftDetected) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: true
        )
      )
    }

    // Must fail fast BEFORE prompting user for admin credentials.
    #expect(await executor.callCount == 0)
  }

  @Test func externalDriftRefusedInsideExecutor() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let driftedContent = "127.0.0.1 localhost\n10.0.0.42 race.local\n"
    let executor = LocalTestHostsExecutor(
      beforeShellHook: { _, targetPath in
        try driftedContent.write(
          to: URL(fileURLWithPath: targetPath),
          atomically: true,
          encoding: .utf8
        )
      }
    )
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.externalDriftDetected) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n127.0.0.1 app.local\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }

    #expect(await executor.callCount == 1)
    #expect(try String(contentsOf: fixture.targetURL, encoding: .utf8) == driftedContent)
    let stagedPath = try #require(await executor.lastStagedPath)
    #expect(!FileManager.default.fileExists(atPath: stagedPath))
  }

  @Test func stagedHashSwapMismatchRefusedLeavingTargetUntouched() async throws {
    let initial = "127.0.0.1 localhost\n"
    let fixture = try makeFixture(initialContent: initial)
    defer { fixture.cleanup() }

    let executor = LocalTestHostsExecutor(
      beforeShellHook: { stagedPath, _ in
        try "127.0.0.1 evil.local\n".write(
          to: URL(fileURLWithPath: stagedPath),
          atomically: true,
          encoding: .utf8
        )
      }
    )
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.stagedHashMismatch) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n127.0.0.1 good.local\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }

    #expect(try String(contentsOf: fixture.targetURL, encoding: .utf8) == initial)
    let stagedPath = try #require(await executor.lastStagedPath)
    #expect(!FileManager.default.fileExists(atPath: stagedPath))
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.rootURL.path)
    #expect(!leftovers.contains(where: { $0.hasPrefix(".macdevpilot-hosts.") }))
  }

  // MARK: - Input & Target Validation

  @Test func symlinkTargetRefusedBeforeElevation() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let symlinkURL = fixture.rootURL.appendingPathComponent("hosts-link")
    try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: fixture.targetURL)

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: symlinkURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.targetIsSymlink) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await executor.callCount == 0)
  }

  @Test func payloadTooLargeRefused() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let oversized = String(repeating: "a", count: HostsPrivilegedWriter.maxPayloadBytes + 1)
    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.payloadTooLarge) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: oversized,
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await executor.callCount == 0)
  }

  @Test func nulByteRefused() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.invalidUTF8OrNUL) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\0evil\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await executor.callCount == 0)
  }

  @Test func invalidExpectedHashRefused() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    for badHash in [
      "",
      "abc123",
      fixture.initialHash.uppercased(),
      String(repeating: "g", count: 64),
      fixture.initialHash + "0",
    ] {
      await #expect(throws: HostsWriteError.invalidExpectedHash) {
        _ = try await writer.apply(
          HostsWriteRequest(
            proposedContent: "127.0.0.1 localhost\n",
            expectedBeforeHash: badHash,
            flushDNS: false
          )
        )
      }
    }
    #expect(await executor.callCount == 0)
  }

  @Test func stagingDirectoryWithInsecurePermissionsRefused() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let insecureStaging = fixture.rootURL.appendingPathComponent("insecure-stage", isDirectory: true)
    try FileManager.default.createDirectory(
      at: insecureStaging,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o755]
    )

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: insecureStaging,
      executor: executor
    )

    await #expect(throws: HostsWriteError.stagingFailed) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await executor.callCount == 0)
  }

  // MARK: - Error Mapping & Warnings

  @Test func userCancellationAndExitCodeMapping() {
    #expect(HostsElevationScript.mapFailure(exitCode: -128, stderr: "") == .userCancelled)
    #expect(
      HostsElevationScript.mapFailure(
        exitCode: 1,
        stderr: "execution error: User canceled. (-128)"
      ) == .userCancelled
    )
    #expect(HostsElevationScript.mapFailure(exitCode: 41, stderr: "") == .targetIsSymlink)
    #expect(HostsElevationScript.mapFailure(exitCode: 42, stderr: "") == .targetNotRegularFile)
    #expect(HostsElevationScript.mapFailure(exitCode: 43, stderr: "") == .targetIsImmutable)
    #expect(HostsElevationScript.mapFailure(exitCode: 44, stderr: "") == .externalDriftDetected)
    #expect(HostsElevationScript.mapFailure(exitCode: 45, stderr: "") == .payloadTooLarge)
    #expect(HostsElevationScript.mapFailure(exitCode: 46, stderr: "") == .stagedHashMismatch)
    #expect(
      HostsElevationScript.mapFailure(
        exitCode: 1,
        stderr: "stdin:9:10: execution error: The command exited with a non-zero status. (44)"
      ) == .externalDriftDetected
    )
    if case .elevationFailed(let msg) = HostsElevationScript.mapFailure(exitCode: 47, stderr: "") {
      #expect(msg.contains("临时"))
    } else {
      Issue.record("Expected elevationFailed for exit code 47")
    }
  }

  @Test func dnsHupWarningParsedWithCRLFAndWhitespace() {
    let warning = "Hosts 已写入，但刷新 mDNSResponder 失败，请手动重试。"
    #expect(HostsElevationScript.parseWarning(fromStdout: "WARN_DNS_HUP_FAILED\r\n") == warning)
    #expect(HostsElevationScript.parseWarning(fromStdout: "  WARN_DNS_HUP_FAILED \r") == warning)
    #expect(HostsElevationScript.parseWarning(fromStdout: "ok\r\nWARN_DNS_HUP_FAILED\n") == warning)
    #expect(HostsElevationScript.parseWarning(fromStdout: "") == nil)
    #expect(HostsElevationScript.parseWarning(fromStdout: "WARN_DNS_HUP_FAILED_OTHER\n") == nil)
  }

  @Test func immutableTargetRefusedBeforeElevationAndInsideExecutor() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer {
      _ = fixture.targetURL.path.withCString { Darwin.chflags($0, 0) }
      fixture.cleanup()
    }

    // Set uchg on our own temp file (permitted without root on macOS).
    let setResult = fixture.targetURL.path.withCString { Darwin.chflags($0, UInt32(UF_IMMUTABLE)) }
    #expect(setResult == 0)

    let executor = LocalTestHostsExecutor()
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.targetIsImmutable) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await executor.callCount == 0)

    // Clear flag and verify executor script itself also catches uchg via `ls -ldO`.
    #expect(fixture.targetURL.path.withCString { Darwin.chflags($0, 0) } == 0)
    let raceExecutor = LocalTestHostsExecutor(
      beforeShellHook: { _, targetPath in
        guard targetPath.withCString({ Darwin.chflags($0, UInt32(UF_IMMUTABLE)) }) == 0 else {
          throw HostsWriteError.elevationFailed("chflags failed")
        }
      }
    )
    let raceWriter = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: raceExecutor
    )
    await #expect(throws: HostsWriteError.targetIsImmutable) {
      _ = try await raceWriter.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n127.0.0.1 imm.local\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await raceExecutor.callCount == 1)
  }

  @Test func hupWarningPropagatesAsSoftWarningAfterSuccessfulReplace() async throws {
    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }

    let executor = LocalTestHostsExecutor(simulateHupWarning: true)
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    let proposed = "127.0.0.1 localhost\n127.0.0.1 warn.local\n"
    let outcome = try await writer.apply(
      HostsWriteRequest(
        proposedContent: proposed,
        expectedBeforeHash: fixture.initialHash,
        flushDNS: true
      )
    )
    #expect(outcome.appliedHash == sha256Hex(Data(proposed.utf8)))
    #expect(outcome.dnsFlushWarning == "Hosts 已写入，但刷新 mDNSResponder 失败，请手动重试。")
    #expect(try String(contentsOf: fixture.targetURL, encoding: .utf8) == proposed)
  }

  // MARK: - AppleScript Security Snapshot & Syntax Verification

  @Test func stagedFileExceedingCapRefusedInsideExecutor() async throws {
    let initial = "127.0.0.1 localhost\n"
    let fixture = try makeFixture(initialContent: initial)
    defer { fixture.cleanup() }

    let oversized = Data(repeating: 0x61, count: HostsPrivilegedWriter.maxPayloadBytes + 1)
    let executor = LocalTestHostsExecutor(
      beforeShellHook: { stagedPath, _ in
        try oversized.write(to: URL(fileURLWithPath: stagedPath), options: .atomic)
      }
    )
    let writer = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: fixture.stagingDirURL,
      executor: executor
    )

    await #expect(throws: HostsWriteError.payloadTooLarge) {
      _ = try await writer.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n127.0.0.1 ok.local\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(try String(contentsOf: fixture.targetURL, encoding: .utf8) == initial)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.rootURL.path)
    #expect(!leftovers.contains(where: { $0.hasPrefix(".macdevpilot-hosts.") }))
  }

  @Test func validateArgumentsRejectsUnsafePathsAndMalformedHashes() async throws {
    let validHash = String(repeating: "a", count: 64)
    let validStaged = "/tmp/stage-valid.hosts"
    let validTarget = "/tmp/target-valid.hosts"

    // Valid baseline passes.
    try HostsElevationScript.validateArguments(
      stagedFilePath: validStaged,
      stagedHash: validHash,
      targetPath: validTarget,
      expectedBeforeHash: validHash
    )

    let badPaths = [
      "",
      "relative/hosts",
      "/tmp/it's-hosts",
      "/tmp/hosts\nevil",
      "/tmp/hosts\revil",
      "/tmp/hosts\0evil",
      "/tmp/../etc/hosts",
      "/tmp/..",
      "../hosts",
      "/tmp/hosts\r\nevil",
    ]
    let badHashes = [
      "",
      "abc123",
      String(repeating: "A", count: 64),
      String(repeating: "g", count: 64),
      validHash + "0",
    ]

    let fixture = try makeFixture(initialContent: "127.0.0.1 localhost\n")
    defer { fixture.cleanup() }
    let systemExecutor = SystemHostsElevationExecutor()

    for badPath in badPaths {
      #expect(throws: (any Error).self) {
        try HostsElevationScript.validateArguments(
          stagedFilePath: badPath,
          stagedHash: validHash,
          targetPath: validTarget,
          expectedBeforeHash: validHash
        )
      }
      #expect(throws: (any Error).self) {
        try HostsElevationScript.validateArguments(
          stagedFilePath: validStaged,
          stagedHash: validHash,
          targetPath: badPath,
          expectedBeforeHash: validHash
        )
      }
      // Directly in SystemHostsElevationExecutor (must reject before spawning osascript).
      await #expect(throws: (any Error).self) {
        _ = try await systemExecutor.executeElevatedReplace(
          stagedFilePath: badPath,
          stagedHash: validHash,
          targetPath: validTarget,
          expectedBeforeHash: validHash,
          flushDNS: false
        )
      }
      await #expect(throws: (any Error).self) {
        _ = try await systemExecutor.executeElevatedReplace(
          stagedFilePath: validStaged,
          stagedHash: validHash,
          targetPath: badPath,
          expectedBeforeHash: validHash,
          flushDNS: false
        )
      }
      // In HostsPrivilegedWriter.apply (must reject before calling executor).
      if !badPath.isEmpty {
        let mockExecutor = LocalTestHostsExecutor()
        let writer = HostsPrivilegedWriter(
          targetURL: URL(fileURLWithPath: badPath),
          stagingDirectoryURL: fixture.stagingDirURL,
          executor: mockExecutor
        )
        await #expect(throws: (any Error).self) {
          _ = try await writer.apply(
            HostsWriteRequest(
              proposedContent: "127.0.0.1 localhost\n",
              expectedBeforeHash: fixture.initialHash,
              flushDNS: false
            )
          )
        }
        #expect(await mockExecutor.callCount == 0)
      }
    }

    for badHash in badHashes {
      #expect(throws: HostsWriteError.invalidExpectedHash) {
        try HostsElevationScript.validateArguments(
          stagedFilePath: validStaged,
          stagedHash: validHash,
          targetPath: validTarget,
          expectedBeforeHash: badHash
        )
      }
      #expect(throws: HostsWriteError.stagedHashMismatch) {
        try HostsElevationScript.validateArguments(
          stagedFilePath: validStaged,
          stagedHash: badHash,
          targetPath: validTarget,
          expectedBeforeHash: validHash
        )
      }
      await #expect(throws: HostsWriteError.invalidExpectedHash) {
        _ = try await systemExecutor.executeElevatedReplace(
          stagedFilePath: validStaged,
          stagedHash: validHash,
          targetPath: validTarget,
          expectedBeforeHash: badHash,
          flushDNS: false
        )
      }
      await #expect(throws: HostsWriteError.stagedHashMismatch) {
        _ = try await systemExecutor.executeElevatedReplace(
          stagedFilePath: validStaged,
          stagedHash: badHash,
          targetPath: validTarget,
          expectedBeforeHash: validHash,
          flushDNS: false
        )
      }
      let mockExecutor = LocalTestHostsExecutor()
      let writer = HostsPrivilegedWriter(
        targetURL: fixture.targetURL,
        stagingDirectoryURL: fixture.stagingDirURL,
        executor: mockExecutor
      )
      await #expect(throws: HostsWriteError.invalidExpectedHash) {
        _ = try await writer.apply(
          HostsWriteRequest(
            proposedContent: "127.0.0.1 localhost\n",
            expectedBeforeHash: badHash,
            flushDNS: false
          )
        )
      }
      #expect(await mockExecutor.callCount == 0)
    }

    // Also verify apply rejects an unsafe staging path (e.g. containing single quote or ..).
    let unsafeStagingDir = fixture.rootURL.appendingPathComponent("it's-stage", isDirectory: true)
    let mockExecutor = LocalTestHostsExecutor()
    let writerWithBadStage = HostsPrivilegedWriter(
      targetURL: fixture.targetURL,
      stagingDirectoryURL: unsafeStagingDir,
      executor: mockExecutor
    )
    await #expect(throws: (any Error).self) {
      _ = try await writerWithBadStage.apply(
        HostsWriteRequest(
          proposedContent: "127.0.0.1 localhost\n",
          expectedBeforeHash: fixture.initialHash,
          flushDNS: false
        )
      )
    }
    #expect(await mockExecutor.callCount == 0)
  }

  @Test func appleScriptSourceSnapshotAndCompileCheck() throws {
    let source = HostsElevationScript.appleScriptSource
    #expect(source.contains("on run argv"))
    #expect(source.contains("quoted form of"))
    #expect(source.contains("set -eu; umask 077; PATH=/usr/bin:/bin:/usr/sbin:/sbin; "))
    #expect(source.contains("umask 077"))
    #expect(source.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"))
    #expect(source.contains("/bin/dd"))
    #expect(source.contains("/usr/bin/openssl dgst -sha256"))
    #expect(source.contains("mktemp"))
    #expect(source.contains("mv -f"))
    #expect(source.contains("exit 41"))
    #expect(source.contains("exit 42"))
    #expect(source.contains("exit 43"))
    #expect(source.contains("exit 44"))
    #expect(source.contains("exit 45"))
    #expect(source.contains("exit 46"))
    #expect(source.contains("count=81"))
    #expect(source.contains("5242880"))

    // Forbidden patterns must never appear anywhere in the privileged script.
    for forbidden in ["sudoers", "AEWP", "/bin/cp", "cmd_runner"] {
      #expect(!source.contains(forbidden), "forbidden token found: \(forbidden)")
    }

    // Verify AppleScript syntax compiles cleanly via osacompile without elevating.
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("dp-hosts-osa-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let outScpt = tempDir.appendingPathComponent("check.scpt")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
    process.arguments = ["-o", outScpt.path]
    let stdinPipe = Pipe()
    process.standardInput = stdinPipe
    process.standardOutput = FileHandle.nullDevice
    let stderrPipe = Pipe()
    process.standardError = stderrPipe
    try process.run()
    stdinPipe.fileHandleForWriting.write(Data(source.utf8))
    try stdinPipe.fileHandleForWriting.close()
    process.waitUntilExit()
    let stderrText = String(
      decoding: stderrPipe.fileHandleForReading.readDataToEndOfFile(),
      as: UTF8.self
    )
    #expect(process.terminationStatus == 0, "osacompile failed: \(stderrText)")
  }

  // MARK: - Helpers

  private struct Fixture {
    let rootURL: URL
    let targetURL: URL
    let stagingDirURL: URL
    let initialHash: String

    func cleanup() {
      try? FileManager.default.removeItem(at: rootURL)
    }
  }

  private func makeFixture(initialContent: String) throws -> Fixture {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("dp-hosts-writer-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
      at: root,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    let target = root.appendingPathComponent("hosts", isDirectory: false)
    let data = Data(initialContent.utf8)
    try data.write(to: target, options: .atomic)
    let stagingDir = root.appendingPathComponent("stage", isDirectory: true)
    try FileManager.default.createDirectory(
      at: stagingDir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    return Fixture(
      rootURL: root,
      targetURL: target,
      stagingDirURL: stagingDir,
      initialHash: sha256Hex(data)
    )
  }

  private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

/// Non-root test executor simulating the exact POSIX steps (`dd`, `openssl`,
/// `beforeHash`, `stagedHash`, `mktemp`, `mv -f`) inside an isolated temp dir.
private actor LocalTestHostsExecutor: HostsElevationExecuting {
  private let beforeShellHook: (@Sendable (String, String) throws -> Void)?
  private let simulateHupWarning: Bool

  private(set) var callCount = 0
  private(set) var lastStagedPath: String?
  private(set) var lastStagedMode: mode_t?

  init(
    beforeShellHook: (@Sendable (String, String) throws -> Void)? = nil,
    simulateHupWarning: Bool = false
  ) {
    self.beforeShellHook = beforeShellHook
    self.simulateHupWarning = simulateHupWarning
  }

  func executeElevatedReplace(
    stagedFilePath: String,
    stagedHash: String,
    targetPath: String,
    expectedBeforeHash: String,
    flushDNS: Bool
  ) async throws -> String? {
    callCount += 1
    lastStagedPath = stagedFilePath

    var st = stat()
    if stagedFilePath.withCString({ Darwin.lstat($0, &st) }) == 0 {
      lastStagedMode = st.st_mode & 0o777
    }

    if let beforeShellHook {
      try beforeShellHook(stagedFilePath, targetPath)
    }

    let script = #"""
      set -eu
      staged=$1
      stagedHash=$2
      target=$3
      beforeHash=$4
      flushFlag=$5
      [ ! -L "$target" ] || exit 41
      [ -f "$target" ] || exit 42
      flags=$(/bin/ls -ldO -- "$target" | /usr/bin/awk '{print $5}')
      case "$flags" in *uchg*|*schg*) exit 43 ;; esac
      current=$(/usr/bin/openssl dgst -sha256 -r "$target" | /usr/bin/awk '{print $1}')
      [ "$current" = "$beforeHash" ] || exit 44
      [ ! -L "$staged" ] && [ -f "$staged" ] || exit 46
      target_dir=$(/usr/bin/dirname -- "$target")
      tmp=$(/usr/bin/mktemp "$target_dir/.macdevpilot-hosts.XXXXXX") || exit 47
      trap '/bin/rm -f "$tmp"' EXIT
      /bin/dd if="$staged" of="$tmp" bs=65536 count=81 2>/dev/null || exit 47
      bytes=$(/usr/bin/wc -c < "$tmp" | /usr/bin/tr -d ' ')
      [ "$bytes" -le 5242880 ] || exit 45
      actual=$(/usr/bin/openssl dgst -sha256 -r "$tmp" | /usr/bin/awk '{print $1}')
      [ "$actual" = "$stagedHash" ] || exit 46
      /bin/chmod 0644 "$tmp" && /bin/mv -f "$tmp" "$target" && trap - EXIT
      if [ "$flushFlag" = "1" ]; then
        printf 'WARN_DNS_HUP_FAILED\r\n'
      fi
      """#

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
      "-c", script, "--",
      stagedFilePath, stagedHash, targetPath, expectedBeforeHash,
      simulateHupWarning && flushDNS ? "1" : "0",
    ]
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe
    try process.run()
    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    if process.terminationStatus != 0 {
      throw HostsElevationScript.mapFailure(
        exitCode: process.terminationStatus,
        stderr: String(decoding: stderrData, as: UTF8.self)
      )
    }

    return HostsElevationScript.parseWarning(
      fromStdout: String(decoding: stdoutData, as: UTF8.self)
    )
  }
}
