import Foundation
import Testing

@testable import DevPilotCore

private actor RuntimePortsPolicy {
  var value = PortsPolicySnapshot(settings: PortsPreferences(), revision: "initial", isValid: true)
  func current() -> PortsPolicySnapshot { value }
  func update(timeout: Int = 3, retention: Int = 7, valid: Bool = true) {
    var settings = PortsPreferences()
    settings.scanTimeoutSeconds = timeout
    settings.auditRetentionDays = retention
    value = PortsPolicySnapshot(settings: settings, revision: UUID().uuidString, isValid: valid)
  }
}

private actor RuntimePortsExecutor: ProcessExecuting {
  private(set) var timeouts: [Duration] = []
  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    timeouts.append(command.timeout)
    return ProcessOutput(termination: .exited(1), stdout: Data(), stderr: Data(), truncated: false)
  }
}

@Suite("Ports runtime settings consumption")
struct PortsRuntimeSettingsTests {
  @Test func freshInstallCreatesPrivateAuditParentAndAppends() async throws {
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: support) }
    let policy = RuntimePortsPolicy()
    let audit = LocalMaintenanceRuntime.makePortAudit(
      policy: { await policy.current() }, supportDirectory: support)
    let event = PortAuditEvent(
      operationID: UUID(), timestamp: Date(), action: .terminate, ports: [43123], pid: 4242,
      identityDigest: String(repeating: "a", count: 64), stage: .intent,
      outcome: .pending, reason: .confirmed, durationMs: 0)
    try await audit.append(event)
    let parent = support.appendingPathComponent("MacDevPilot")
    let attributes = try FileManager.default.attributesOfItem(atPath: parent.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    let data = try Data(contentsOf: parent.appendingPathComponent("PortsAudit/current.jsonl"))
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(PortAuditEvent.self, from: data)
    #expect(decoded.operationID == event.operationID)
  }

  @Test(arguments: [false, true])
  func unsafeAuditParentIsNotFollowedOrRepaired(symlink: Bool) async throws {
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: support) }
    let parent = support.appendingPathComponent("MacDevPilot")
    let destination = support.appendingPathComponent("unrelated")
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    if symlink {
      try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: destination)
    } else {
      try FileManager.default.createDirectory(
        at: parent, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o755])
    }
    let policy = RuntimePortsPolicy()
    let audit = LocalMaintenanceRuntime.makePortAudit(
      policy: { await policy.current() }, supportDirectory: support)
    let event = PortAuditEvent(
      operationID: UUID(), timestamp: Date(), action: .terminate, ports: [43123], pid: 4242,
      identityDigest: String(repeating: "a", count: 64), stage: .intent,
      outcome: .pending, reason: .confirmed, durationMs: 0)
    await #expect(throws: OperationJournalError.ioFailed) { try await audit.append(event) }
    #expect(
      !FileManager.default.fileExists(atPath: parent.appendingPathComponent("PortsAudit").path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    if !symlink {
      let attributes = try FileManager.default.attributesOfItem(atPath: parent.path)
      #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o755)
    }
  }

  @Test func savedTimeoutIsReadForEveryScanAndInvalidTimeoutDoesNotExecute() async throws {
    let policy = RuntimePortsPolicy()
    let executor = RuntimePortsExecutor()
    let scanner = try LsofListenerScanner(
      executor: executor, timeoutProvider: { await policy.current().settings.scanTimeoutSeconds })
    #expect(await scanner.scan(scope: .process(4242)).isReady)
    await policy.update(timeout: 8)
    #expect(await scanner.scan(scope: .process(4242)).isReady)
    await policy.update(timeout: 11)
    #expect(await scanner.scan(scope: .process(4242)).issues == [.queryFailed])
    #expect(await executor.timeouts == [.seconds(3), .seconds(8)])
  }

  @Test func auditUsesFreshRetentionAndRejectsInvalidStoragePolicy() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = try OperationJournal(directory: directory)
    let policy = RuntimePortsPolicy()
    let audit = ConfiguredPortAudit(journal: journal, policy: { await policy.current() })
    let event = PortAuditEvent(
      operationID: UUID(), timestamp: Date(), action: .terminate, ports: [43123], pid: 4242,
      identityDigest: String(repeating: "a", count: 64), stage: .intent,
      outcome: .pending, reason: .confirmed, durationMs: 0)
    try await audit.append(event)
    let old = directory.appendingPathComponent("journal-1.jsonl")
    try FileManager.default.copyItem(at: directory.appendingPathComponent("current.jsonl"), to: old)
    try FileManager.default.setAttributes(
      [.modificationDate: Date().addingTimeInterval(-10 * 86_400)], ofItemAtPath: old.path)
    await policy.update(retention: 30)
    try await audit.append(event)
    #expect(FileManager.default.fileExists(atPath: old.path))
    await policy.update(retention: 1)
    try await audit.append(event)
    #expect(!FileManager.default.fileExists(atPath: old.path))
    let before = try Data(contentsOf: directory.appendingPathComponent("current.jsonl"))
    await policy.update(valid: false)
    await #expect(throws: OperationJournalError.invalidStorage) { try await audit.append(event) }
    #expect(try Data(contentsOf: directory.appendingPathComponent("current.jsonl")) == before)
    #expect(await journal.recentPortEvents().count == 3)
  }
}
