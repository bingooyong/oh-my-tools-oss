import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private struct PortAuditFixture {
  let directory: URL
  init() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-port-audit-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  }
  func remove() { try? FileManager.default.removeItem(at: directory) }
  func write(_ name: String, bytes: Int = 20, date: Date? = nil) throws {
    let url = directory.appendingPathComponent(name)
    var data = Data(repeating: 120, count: bytes)
    if !data.isEmpty { data[data.count - 1] = 10 }
    try data.write(to: url)
    var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
    if let date { attributes[.modificationDate] = date }
    try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
  }
  func exists(_ name: String) -> Bool {
    FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
  }
}

private func portAuditEvent(
  action: PortAuditAction = .terminate, pid: Int32 = 4_242, ports: [UInt16] = [4_123, 4_124],
  digest: String? = String(repeating: "a", count: 64), association: PortAuditAssociationID? = nil,
  stage: PortAuditStage = .intent, outcome: PortAuditOutcome = .pending,
  reason: PortAuditReason = .confirmed, durationMs: Int = 0
) -> PortAuditEvent {
  PortAuditEvent(
    operationID: UUID(), timestamp: Date(timeIntervalSince1970: 1_800_000_000), action: action,
    ports: ports, pid: pid, identityDigest: digest, associationID: association,
    stage: stage, outcome: outcome, reason: reason, durationMs: durationMs)
}

private func legacyAuditEvent() -> OperationDiagnosticEvent {
  OperationDiagnosticEvent(
    operationID: UUID(), serviceID: "fixture.service", action: .start, stage: .process,
    timestamp: Date(timeIntervalSince1970: 1_800_000_000), outcome: .succeeded, exitCode: 0,
    stdout: "token=synthetic-old-secret", stderr: "", truncated: false,
    outputIncomplete: false, cleanupPending: false)
}

@Suite("Ports typed audit and bounded retention", .serialized)
struct PortAuditTests {
  @Test func newAuditRoundTripsAllFieldsWithoutLegacyPayloadSlots() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let event = portAuditEvent()
    try await journal.append(event)
    let bytes = try Data(contentsOf: fixture.directory.appendingPathComponent("current.jsonl"))
    #expect(bytes.last == 10)
    let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(
      Set(object.keys) == [
        "recordType", "schemaVersion", "operationID", "timestamp", "action", "ports", "pid",
        "identityDigest", "associationID", "stage", "outcome", "reason", "durationMs",
      ])
    #expect(object["recordType"] as? String == "portAudit")
    #expect(object["associationID"] is NSNull)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    #expect(try decoder.decode(PortAuditEvent.self, from: bytes) == event)
    #expect(await journal.recentPortEvents() == [event])
    #expect(await journal.recentEvents().isEmpty)
    #expect(await journal.preview().text.isEmpty)
    #expect(await journal.portPreview().text.contains("portAudit"))
  }

  @Test func refusalBeforeIdentityIncludesExplicitNullFields() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    try await journal.append(
      portAuditEvent(
        pid: 1, ports: [], digest: nil, stage: .result, outcome: .refused, reason: .protectedProcess
      ))
    let bytes = try Data(contentsOf: fixture.directory.appendingPathComponent("current.jsonl"))
    let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(object["identityDigest"] is NSNull)
    #expect(object["associationID"] is NSNull)
    var missing = object
    missing.removeValue(forKey: "identityDigest")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    #expect(throws: DecodingError.self) {
      try decoder.decode(PortAuditEvent.self, from: JSONSerialization.data(withJSONObject: missing))
    }
  }

  @Test func invalidIntentAndArbitrarySecretStringsNeverReachStorageOrPreview() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let invalid = [
      portAuditEvent(pid: 0), portAuditEvent(pid: 1), portAuditEvent(ports: []),
      portAuditEvent(ports: [0]), portAuditEvent(ports: [4_123, 4_123]),
      portAuditEvent(digest: nil), portAuditEvent(digest: "synthetic-unmarked-secret"),
      portAuditEvent(digest: "https://user:secret@example.test/?token=synthetic"),
      portAuditEvent(outcome: .succeeded), portAuditEvent(reason: .invalidProof),
      portAuditEvent(durationMs: -1), portAuditEvent(action: .serviceStop),
      portAuditEvent(action: .forceKill),
    ]
    for event in invalid {
      await #expect(throws: OperationJournalError.invalidStorage) {
        try await journal.append(event)
      }
    }
    #expect(!fixture.exists("current.jsonl"))
    #expect(await journal.recentPortEvents().isEmpty)
    #expect(await journal.portPreview().text.isEmpty)
  }

  @Test func serviceIntentRequiresKnownAssociationAndForceCanOnlyBeRefused() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    try await journal.append(portAuditEvent(action: .serviceStop, association: .dsh))
    try await journal.append(
      portAuditEvent(
        action: .forceKill, digest: nil, stage: .result, outcome: .refused,
        reason: .unsupportedCapability))
    await #expect(throws: OperationJournalError.invalidStorage) {
      try await journal.append(
        portAuditEvent(
          action: .forceKill, stage: .result, outcome: .succeeded, reason: .targetExited))
    }
    #expect(await journal.recentPortEvents().count == 2)
  }

  @Test func legacySchemaAndPreviewRemainCompatibleWhenEventsInterleave() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let legacy = legacyAuditEvent()
    try await journal.append(legacy)
    try await journal.append(portAuditEvent())
    let data = try Data(contentsOf: fixture.directory.appendingPathComponent("current.jsonl"))
    let lines = data.split(separator: 10).map { Data($0) }
    #expect(lines.count == 2)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(OperationDiagnosticEvent.self, from: lines[0])
    #expect(decoded.operationID == legacy.operationID && decoded.serviceID == legacy.serviceID)
    #expect(decoded.stdout == "token=<redacted>")
    let object = try #require(JSONSerialization.jsonObject(with: lines[0]) as? [String: Any])
    #expect(object["recordType"] == nil && object["ports"] == nil)
    #expect(await journal.recentEvents().count == 1)
    #expect(await journal.recentPortEvents().count == 1)
    #expect(!(await journal.preview().text).contains("portAudit"))
    #expect(!(await journal.portPreview().text).contains("synthetic-old-secret"))
  }

  @Test func capacityFailureDoesNotPublishAnUnwrittenIntent() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory, maximumFileBytes: 512)
    let event = portAuditEvent(ports: Array(1...128))
    await #expect(throws: OperationJournalError.invalidStorage) { try await journal.append(event) }
    #expect(!fixture.exists("current.jsonl"))
    #expect(await journal.recentPortEvents().isEmpty)
  }

  @Test func failedResultAppendKeepsExactlyThePreviouslyWrittenIntent() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let intent = portAuditEvent()
    try await journal.append(intent)
    let before = try Data(contentsOf: fixture.directory.appendingPathComponent("current.jsonl"))
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o400],
      ofItemAtPath: fixture.directory.appendingPathComponent("current.jsonl").path)
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.append(
        portAuditEvent(
          stage: .result, outcome: .succeeded, reason: .listenersReleased))
    }
    #expect(
      try Data(contentsOf: fixture.directory.appendingPathComponent("current.jsonl")) == before)
    #expect(await journal.recentPortEvents() == [intent])
  }

  @Test func previousPartialRecordIsPreservedAndCannotJoinANewIntent() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let partial = Data("{\"operationID\":\"synthetic-partial".utf8)
    let url = fixture.directory.appendingPathComponent("current.jsonl")
    try partial.write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.append(portAuditEvent())
    }
    #expect(try Data(contentsOf: url) == partial)
    #expect(await journal.recentPortEvents().isEmpty)
  }

  @Test func unknownAuditSchemaOrActionIsRejectedOnDecode() throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let object = try #require(
      JSONSerialization.jsonObject(with: encoder.encode(portAuditEvent())) as? [String: Any])
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    for (key, value) in [("schemaVersion", 2 as Any), ("action", "unsupported-action" as Any)] {
      var changed = object
      changed[key] = value
      #expect(throws: DecodingError.self) {
        try decoder.decode(
          PortAuditEvent.self, from: JSONSerialization.data(withJSONObject: changed))
      }
    }
  }

  @Test func newEventsRotateWithPrivatePermissionsAndBoundedMemory() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(
      directory: fixture.directory, maximumInMemoryEvents: 2, maximumFileBytes: 1_024,
      maximumFiles: 2)
    for _ in 0..<12 { try await journal.append(portAuditEvent()) }
    #expect(await journal.recentPortEvents().count == 2)
    let files = try FileManager.default.contentsOfDirectory(
      at: fixture.directory, includingPropertiesForKeys: nil)
    #expect(files.count == 2)
    for file in files {
      let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
      #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
      #expect((attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 1_024)
    }
  }

  @Test func retentionRemovesOnlyExpiredCanonicalFiles() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let now = Date()
    let old = now.addingTimeInterval(-8 * 86_400)
    try fixture.write("journal-1.jsonl", date: old)
    try fixture.write("journal-15.jsonl", date: old)
    try fixture.write("unrelated.jsonl", date: old)
    try fixture.write("journal-999.jsonl", date: old)
    try fixture.write("current.jsonl", date: now)
    try await journal.applyRetentionPolicy(.init(), now: now)
    #expect(!fixture.exists("journal-1.jsonl") && !fixture.exists("journal-15.jsonl"))
    #expect(fixture.exists("current.jsonl"))
    #expect(fixture.exists("unrelated.jsonl") && fixture.exists("journal-999.jsonl"))
  }

  @Test func retentionBoundsTotalOwnedBytesAndRetainsNewestHistory() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let now = Date()
    try fixture.write("current.jsonl", bytes: 400_000, date: now)
    try fixture.write("journal-1.jsonl", bytes: 400_000, date: now.addingTimeInterval(-10))
    try fixture.write("journal-2.jsonl", bytes: 400_000, date: now.addingTimeInterval(-20))
    try fixture.write("unrelated.jsonl", bytes: 1_100_000, date: now.addingTimeInterval(-30))
    try await journal.applyRetentionPolicy(.init(days: 7, maximumBytes: 1_048_576), now: now)
    #expect(fixture.exists("current.jsonl") && fixture.exists("journal-1.jsonl"))
    #expect(!fixture.exists("journal-2.jsonl"))
    #expect(fixture.exists("unrelated.jsonl"))
    try await journal.append(portAuditEvent())
    let files = try FileManager.default.contentsOfDirectory(
      at: fixture.directory, includingPropertiesForKeys: [.fileSizeKey]
    )
    .filter { $0.lastPathComponent != "unrelated.jsonl" }
    let total = try files.reduce(0) {
      try $0 + $1.resourceValues(forKeys: [.fileSizeKey]).fileSize!
    }
    #expect(total <= 1_048_576)
  }

  @Test func invalidRetentionPolicyDoesNotDeleteOrChangeFiles() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    try fixture.write("journal-1.jsonl", date: Date(timeIntervalSince1970: 0))
    for policy in [
      PortAuditRetentionPolicy(days: 0), .init(days: 31), .init(maximumBytes: 1_048_575),
      .init(maximumBytes: 16_777_217),
    ] {
      await #expect(throws: OperationJournalError.invalidStorage) {
        try await journal.applyRetentionPolicy(policy)
      }
    }
    #expect(fixture.exists("journal-1.jsonl"))
  }

  @Test func retentionPreflightsAllOwnedNamesBeforeDeletingAnyExpiredFile() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    try fixture.write("journal-1.jsonl", date: Date(timeIntervalSince1970: 0))
    try fixture.write("unrelated.jsonl")
    try FileManager.default.createSymbolicLink(
      at: fixture.directory.appendingPathComponent("journal-15.jsonl"),
      withDestinationURL: fixture.directory.appendingPathComponent("unrelated.jsonl"))
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.applyRetentionPolicy(.init())
    }
    #expect(fixture.exists("journal-1.jsonl") && fixture.exists("unrelated.jsonl"))
  }

  @Test func retentionRejectsHardLinksAndChangedDirectoryIdentity() async throws {
    let fixture = try PortAuditFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    try fixture.write("unrelated.jsonl")
    try FileManager.default.linkItem(
      at: fixture.directory.appendingPathComponent("unrelated.jsonl"),
      to: fixture.directory.appendingPathComponent("journal-15.jsonl"))
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.applyRetentionPolicy(.init())
    }
    try FileManager.default.removeItem(
      at: fixture.directory.appendingPathComponent("journal-15.jsonl"))
    let moved = fixture.directory.appendingPathExtension("moved")
    defer { try? FileManager.default.removeItem(at: moved) }
    try FileManager.default.moveItem(at: fixture.directory, to: moved)
    try FileManager.default.createDirectory(
      at: fixture.directory, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.applyRetentionPolicy(.init())
    }
  }
}
