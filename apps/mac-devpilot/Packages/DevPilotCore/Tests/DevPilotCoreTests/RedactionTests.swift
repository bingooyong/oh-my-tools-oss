import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private struct JournalFixture {
  let directory: URL

  init() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-journal-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  }

  func remove() { try? FileManager.default.removeItem(at: directory) }
}

private func journalEvent(
  output: String, serviceID: String = "fixture.service",
  timestamp: Date = Date(timeIntervalSince1970: 1_800_000_000)
) -> OperationDiagnosticEvent {
  OperationDiagnosticEvent(
    operationID: UUID(), serviceID: serviceID, action: .start, stage: .process,
    timestamp: timestamp, outcome: .succeeded, exitCode: 0, stdout: output, stderr: output,
    truncated: false, outputIncomplete: false, cleanupPending: false)
}

@Suite("Diagnostic redaction and journal")
struct RedactionTests {
  @Test func redactsKnownSecretsAndCredentialShapes() {
    let secret = "synthetic-secret-value"
    let redactor = DiagnosticRedactor(knownSecrets: [secret])
    let input = """
      Authorization: Bearer \(secret)
      Cookie: session=\(secret)
      api_key=\(secret) token: \(secret)
      https://alice:password@example.test/path?access_token=\(secret)&x=1
      """
    let result = redactor.redact(input)
    #expect(!result.text.contains(secret))
    #expect(!result.text.contains("alice:password"))
    #expect(!result.text.contains("access_token="))
    #expect(result.text.contains("<redacted>"))
  }

  @Test func redactsQuotedJSONEnvironmentNamesAndUsernameOnlyURLs() {
    let secret = "synthetic secret with spaces"
    let redactor = DiagnosticRedactor(knownSecrets: [secret])
    let input =
      "{\"api_key\": \"\(secret)\"}\nOPENAI_API_KEY=synthetic-env-secret\nhttps://alice@example.test/"
    let result = redactor.redact(input)
    #expect(!result.text.contains(secret))
    #expect(!result.text.contains("synthetic-env-secret"))
    #expect(!result.text.contains("alice@"))
  }

  @Test func redactsBareAndEscapedJSONSensitiveKeysWithoutKnownSecrets() {
    let redactor = DiagnosticRedactor()
    let samples = [
      ("token=bare-token", "bare-token"),
      ("password: bare-password", "bare-password"),
      ("{\"api_key\": \"json secret with spaces\"}", "json secret with spaces"),
      ("{\\\"api_key\\\":\\\"escaped-json-secret\\\"}", "escaped-json-secret"),
      ("password=\"alpha&beta\"", "alpha&beta"),
      ("{\"token\":\"first,second\"}", "first,second"),
      ("{\"api_key\":\"first}second\"}", "first}second"),
      ("password=\"escaped\\\"quote-tail\"", "escaped\\\"quote-tail"),
    ]
    for (input, secret) in samples {
      #expect(!redactor.redact(input).text.contains(secret))
    }
  }

  @Test func redactsCompoundSensitiveKeysWithExactOutput() {
    let redactor = DiagnosticRedactor()
    let samples = [
      ("DB_PASSWORD=supersecretvalue", "DB_PASSWORD=<redacted>"),
      ("CLIENT_SECRET=topsecret123", "CLIENT_SECRET=<redacted>"),
      ("GITHUB_TOKEN=ghp_example1234567890", "GITHUB_TOKEN=<redacted>"),
      ("auth_token: abcdef12345", "auth_token: <redacted>"),
      ("aws_secret_access_key=wJalrXUtnFEMI", "aws_secret_access_key=<redacted>"),
      ("user_session=sid-99887766", "user_session=<redacted>"),
      ("jwt_secret=mysecret", "jwt_secret=<redacted>"),
      ("mypassword=hunter2", "mypassword=<redacted>"),
      ("oauth_refresh_token=rt_999999", "oauth_refresh_token=<redacted>"),
      ("{\"client_secret\": \"s3cr3t\", \"ok\": true}", "{\"client_secret\": <redacted>"),
      ("123_key=foo", "123_key=foo"),
      ("foo_key=bar", "foo_key=<redacted>"),
    ]
    for (input, expected) in samples {
      #expect(redactor.redact(input).text == expected)
    }
  }

  @Test func preservesUTF8AndCRLFWhileRedactingURLsAndHeaders() {
    let redactor = DiagnosticRedactor()
    let input =
      "启动失败: 配置错误 🚀 — 详情\n"
      + "访问 https://example.com/文档/测试?foo=bar 失败\n"
      + "Authorization: Bearer abcdef\n"
      + "Cookie: sid=xyz\n"
      + "https://alice:s3cr3t@example.com/api\n"
      + "https://example.com/path?foo=bar#section\n"
      + "https://example.com/path?\n"
      + "https://example.com/path#frag?notquery=1\n"
      + "password=secret\r\nnext=ok\r\n"
    let expected =
      "启动失败: 配置错误 🚀 — 详情\n"
      + "访问 https://example.com/文档/测试<redacted> 失败\n"
      + "Authorization: Bearer <redacted>\n"
      + "Cookie: <redacted>\n"
      + "https://<redacted>example.com/api\n"
      + "https://example.com/path<redacted>#section\n"
      + "https://example.com/path?\n"
      + "https://example.com/path#frag?notquery=1\n"
      + "password=<redacted>\r\nnext=ok\r\n"
    #expect(redactor.redact(input).text == expected)
    #expect(redactor.redact("123://user:pass@host/path").text == "123://user:pass@host/path")
  }

  @Test func truncationDropsUnterminatedTailBeforeRedaction() {
    let redactor = DiagnosticRedactor(knownSecrets: ["synthetic-tail-secret"])
    let output = redactor.redactOutput(
      Data("safe line\npartial=synthetic-tail-secret".utf8), truncated: true)
    #expect(output.text == "safe line\n")
    #expect(output.droppedIncompleteTail)
    #expect(!output.text.contains("synthetic-tail-secret"))
    let direct = redactor.redact("safe line\npartial=synthetic-tail-secret", truncated: true)
    #expect(direct.text == "safe line\n")
    #expect(direct.droppedIncompleteTail)
  }

  @Test func boundsKnownSecretCapacityWithoutLeakingLargeKnownSecretPrefixes() {
    let largeSecret = String(repeating: "s", count: 8_193)
    let redactor = DiagnosticRedactor(knownSecrets: [largeSecret])
    let preview = redactor.redact(String(largeSecret.prefix(128)))
    #expect(!preview.text.contains(String(largeSecret.prefix(128))))
    #expect(preview.text.contains("redaction capacity exceeded"))
  }

  @Test func retainsCompleteLinesWhenInputLimitSplitsUTF8() {
    var bytes = Data("safe line\n".utf8)
    bytes.append(contentsOf: repeatElement(0x78, count: 65_536 - bytes.count - 1))
    bytes.append(contentsOf: "é".utf8)
    let preview = DiagnosticRedactor().redactOutput(bytes, truncated: false)
    #expect(preview.text == "safe line\n")
    #expect(preview.droppedIncompleteTail)
  }

  @Test func journalSanitizesBeforeMemoryDiskAndPreview() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let secret = "synthetic-journal-secret"
    let journal = try OperationJournal(
      directory: fixture.directory, knownSecrets: [secret], maximumInMemoryEvents: 4,
      maximumFileBytes: 4_096, maximumFiles: 2)
    let event = journalEvent(
      output: "Authorization: Bearer \(secret) https://u:p@host.test/?token=\(secret)")
    try await journal.append(event)
    let stored = await journal.recentEvents()
    #expect(stored.count == 1)
    #expect(!stored[0].stdout.contains(secret))
    #expect(!stored[0].stderr.contains(secret))
    let preview = await journal.preview()
    #expect(preview.requiresUserPreview)
    #expect(!preview.text.contains(secret))
    let disk = try String(
      contentsOf: fixture.directory.appendingPathComponent("current.jsonl"), encoding: .utf8)
    #expect(!disk.contains(secret))
    #expect(disk.contains("fixture.service"))
  }

  @Test func journalSanitizesSensitiveServiceIdentifier() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let secret = "synthetic-service-secret"
    let journal = try OperationJournal(directory: fixture.directory, knownSecrets: [secret])
    try await journal.append(journalEvent(output: "safe", serviceID: secret))
    let stored = await journal.recentEvents()
    #expect(stored[0].serviceID == "<redacted-service-id>")
    let disk = try String(
      contentsOf: fixture.directory.appendingPathComponent("current.jsonl"), encoding: .utf8)
    #expect(!disk.contains(secret))
    #expect(!(await journal.preview()).text.contains(secret))
  }

  @Test func journalUsesPrivatePermissionsAndRotatesWithinBounds() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(
      directory: fixture.directory, maximumInMemoryEvents: 2, maximumFileBytes: 1_024,
      maximumFiles: 2
    )
    for index in 0..<12 {
      try await journal.append(
        journalEvent(output: String(repeating: "x", count: 200), serviceID: "fixture.\(index)"))
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: fixture.directory.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    let files = try FileManager.default.contentsOfDirectory(
      at: fixture.directory, includingPropertiesForKeys: nil
    )
    .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
    #expect(files.count <= 2)
    #expect(await journal.recentEvents().count == 2)
    for file in files {
      let fileAttributes = try FileManager.default.attributesOfItem(atPath: file.path)
      #expect((fileAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
      #expect((fileAttributes[.size] as? NSNumber)?.intValue ?? 0 <= 1_024)
    }
  }

  @Test func journalDropsIncompleteOutputTailBeforePersistence() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    let event = OperationDiagnosticEvent(
      operationID: UUID(), serviceID: "fixture.service", action: .start, stage: .process,
      timestamp: Date(timeIntervalSince1970: 1_800_000_000), outcome: .failed, exitCode: 1,
      stdout: "complete line\npartial-secret", stderr: "complete line\npartial-secret",
      truncated: false, outputIncomplete: true, cleanupPending: false)
    try await journal.append(event)
    let stored = await journal.recentEvents()
    #expect(stored[0].stdout == "complete line\n")
    #expect(stored[0].stderr == "complete line\n")
  }

  @Test func journalRotationRetainsMostRecentFiles() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(
      directory: fixture.directory, maximumInMemoryEvents: 8, maximumFileBytes: 1_100,
      maximumFiles: 3)
    for index in 0..<4 {
      try await journal.append(
        journalEvent(output: String(repeating: "x", count: 250), serviceID: "fixture.\(index)"))
    }
    let contents = try FileManager.default.contentsOfDirectory(
      at: fixture.directory, includingPropertiesForKeys: nil
    )
    .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
    .reduce(into: "") { result, file in
      result += (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }
    #expect(!contents.contains("fixture.0"))
    #expect(contents.contains("fixture.1"))
    #expect(contents.contains("fixture.2"))
    #expect(contents.contains("fixture.3"))
  }

  @Test func journalRejectsLinksAndDirectoryReplacement() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-outside-\(UUID()).jsonl")
    try Data("outside".utf8).write(to: outside)
    defer { try? FileManager.default.removeItem(at: outside) }
    try FileManager.default.createSymbolicLink(
      at: fixture.directory.appendingPathComponent("current.jsonl"), withDestinationURL: outside)
    #expect(throws: OperationJournalError.unsafeStorage) {
      try OperationJournal(directory: fixture.directory)
    }
    try FileManager.default.removeItem(
      at: fixture.directory.appendingPathComponent("current.jsonl"))
    let journal = try OperationJournal(directory: fixture.directory)
    let moved = fixture.directory.deletingLastPathComponent().appendingPathComponent(
      "moved-\(UUID())")
    defer { try? FileManager.default.removeItem(at: moved) }
    try FileManager.default.moveItem(at: fixture.directory, to: moved)
    try FileManager.default.createDirectory(
      at: fixture.directory, withIntermediateDirectories: false)
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.append(journalEvent(output: "safe"))
    }
    #expect(
      !FileManager.default.fileExists(
        atPath: fixture.directory.appendingPathComponent("current.jsonl").path))
    #expect(
      !FileManager.default.fileExists(atPath: moved.appendingPathComponent("current.jsonl").path))
  }

  @Test func journalRejectsHardLinkedCurrentFile() throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let source = fixture.directory.appendingPathComponent("source.jsonl")
    try Data("safe".utf8).write(to: source)
    try FileManager.default.linkItem(
      at: source, to: fixture.directory.appendingPathComponent("current.jsonl"))
    #expect(throws: OperationJournalError.unsafeStorage) {
      try OperationJournal(directory: fixture.directory)
    }
  }

  @Test func journalRejectsDirectoryWithRelaxedPermissionsAfterInitialization() async throws {
    let fixture = try JournalFixture()
    defer { fixture.remove() }
    let journal = try OperationJournal(directory: fixture.directory)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: fixture.directory.path)
    await #expect(throws: OperationJournalError.unsafeStorage) {
      try await journal.append(journalEvent(output: "safe"))
    }
  }
}
