import Darwin
import Foundation

public enum DiagnosticStage: String, Codable, Sendable {
  case policy, launch, process, probe, cleanup
}

public enum DiagnosticOutcome: String, Codable, Sendable {
  case succeeded, failed, cancelled, timedOut
}

public struct OperationDiagnosticEvent: Codable, Equatable, Sendable, Identifiable {
  public let operationID: UUID
  public var id: UUID { operationID }
  public let serviceID: String
  public let action: ServiceAction
  public let stage: DiagnosticStage
  public let timestamp: Date
  public let outcome: DiagnosticOutcome
  public let exitCode: Int32?
  public let stdout: String
  public let stderr: String
  public let truncated: Bool
  public let outputIncomplete: Bool
  public let cleanupPending: Bool

  public init(
    operationID: UUID, serviceID: String, action: ServiceAction, stage: DiagnosticStage,
    timestamp: Date,
    outcome: DiagnosticOutcome, exitCode: Int32?, stdout: String, stderr: String, truncated: Bool,
    outputIncomplete: Bool, cleanupPending: Bool
  ) {
    self.operationID = operationID
    self.serviceID = serviceID
    self.action = action
    self.stage = stage
    self.timestamp = timestamp
    self.outcome = outcome
    self.exitCode = exitCode
    self.stdout = stdout
    self.stderr = stderr
    self.truncated = truncated
    self.outputIncomplete = outputIncomplete
    self.cleanupPending = cleanupPending
  }
}

public enum OperationJournalError: Error, Equatable, Sendable {
  case invalidStorage, unsafeStorage, ioFailed
}

public actor OperationJournal: PortAuditRecording {
  private let directoryURL: URL
  private let directoryFD: Int32
  private let directoryDevice: UInt64
  private let directoryInode: UInt64
  private let maximumInMemoryEvents: Int
  private let maximumFileBytes: Int
  private let maximumFiles: Int
  private let redactor: DiagnosticRedactor
  private var events: [OperationDiagnosticEvent] = []
  private var portEvents: [PortAuditEvent] = []
  private var retentionPolicy = PortAuditRetentionPolicy()

  private var effectiveMaximumFileBytes: Int {
    min(maximumFileBytes, retentionPolicy.maximumBytes / maximumFiles)
  }

  public init(
    directory: URL, knownSecrets: [String] = [], maximumInMemoryEvents: Int = 100,
    maximumFileBytes: Int = 1_048_576, maximumFiles: Int = 3
  ) throws {
    guard PathResolver.isAbsoluteFileURL(directory), (1...1_000).contains(maximumInMemoryEvents),
      (512...16_777_216).contains(maximumFileBytes), (1...16).contains(maximumFiles)
    else { throw OperationJournalError.invalidStorage }
    try Self.prepareDirectory(directory)
    let openedDirectory = try Self.openAndValidateDirectory(directory, maximumFiles: maximumFiles)
    directoryFD = openedDirectory.fileDescriptor
    directoryURL = directory
    directoryDevice = openedDirectory.device
    directoryInode = openedDirectory.inode
    self.maximumInMemoryEvents = maximumInMemoryEvents
    self.maximumFileBytes = maximumFileBytes
    self.maximumFiles = maximumFiles
    redactor = DiagnosticRedactor(knownSecrets: knownSecrets)
  }

  deinit { _ = close(directoryFD) }

  public func append(_ event: OperationDiagnosticEvent) throws {
    let sanitized = sanitize(event)
    let data: Data
    do {
      data = try makeEncoder().encode(sanitized) + Data([10])
    } catch { throw OperationJournalError.ioFailed }
    try persist(data)
    events.append(sanitized)
    if events.count > maximumInMemoryEvents {
      events.removeFirst(events.count - maximumInMemoryEvents)
    }
  }

  /// The complete write must return before the caller proceeds with any action.
  /// Result-write failure is reported to the caller; this journal never retries an action.
  public func append(_ event: PortAuditEvent) throws {
    guard event.isValid else { throw OperationJournalError.invalidStorage }
    let data: Data
    do {
      data = try makeEncoder().encode(event) + Data([10])
    } catch { throw OperationJournalError.invalidStorage }
    try persist(data)
    portEvents.append(event)
    if portEvents.count > maximumInMemoryEvents {
      portEvents.removeFirst(portEvents.count - maximumInMemoryEvents)
    }
  }

  public func recentPortEvents() -> [PortAuditEvent] { portEvents }

  /// Apply the current settings and write in one actor turn. A policy failure
  /// cannot leave a successful intent for the action controller to consume.
  public func append(_ event: PortAuditEvent, retentionPolicy: PortAuditRetentionPolicy) throws {
    guard event.isValid else { throw OperationJournalError.invalidStorage }
    try applyRetentionPolicy(retentionPolicy)
    try append(event)
  }

  /// Separate preview preserves the schema and behavior of the original diagnostic preview.
  public func portPreview() -> DiagnosticPreview {
    let lines = portEvents.compactMap { event -> String? in
      guard let data = try? makeEncoder().encode(event) else { return nil }
      return String(data: data, encoding: .utf8)
    }
    return DiagnosticPreview(text: lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n"))
  }

  /// Applies only to this journal's fixed current.jsonl / journal-1...15.jsonl names.
  /// File modification times govern disk retention; arbitrary event dates cannot retain files.
  public func applyRetentionPolicy(_ policy: PortAuditRetentionPolicy, now: Date = Date()) throws {
    guard policy.isValid, now.timeIntervalSince1970.isFinite else {
      throw OperationJournalError.invalidStorage
    }
    try validateDirectoryIdentity()
    try prune(policy: policy, now: now, reservingBytes: 0)
    retentionPolicy = policy
    let earliest = now.addingTimeInterval(-Double(policy.days) * 86_400)
    events.removeAll { $0.timestamp < earliest }
    portEvents.removeAll { $0.timestamp < earliest }
  }

  private func persist(_ data: Data) throws {
    try validateDirectoryIdentity()
    guard data.count <= effectiveMaximumFileBytes else {
      throw OperationJournalError.invalidStorage
    }
    // Validate every owned name before deleting anything or appending. Reserve the
    // complete next record so successful appends cannot exceed the total byte budget.
    try prune(policy: retentionPolicy, now: Date(), reservingBytes: data.count)
    try rotateIfNeeded(forAdditionalBytes: data.count)
    try Self.append(data, directoryFD: directoryFD)
  }

  private struct FileRecord {
    let name: String
    let size: Int
    let modifiedAt: Date
  }

  private static var ownedFileNames: [String] {
    ["current.jsonl"] + (1..<16).map { "journal-\($0).jsonl" }
  }

  private func prune(policy: PortAuditRetentionPolicy, now: Date, reservingBytes: Int) throws {
    let files = try Self.ownedFileNames.compactMap {
      try Self.fileRecord(named: $0, directoryFD: directoryFD)
    }
    let earliest = now.addingTimeInterval(-Double(policy.days) * 86_400)
    var retained: [FileRecord] = []
    for file in files {
      if file.modifiedAt < earliest {
        try Self.removeIfPresent(named: file.name, directoryFD: directoryFD)
      } else {
        retained.append(file)
      }
    }
    // Oldest first; the current file is retained last when timestamps tie.
    retained.sort {
      if $0.modifiedAt != $1.modifiedAt { return $0.modifiedAt < $1.modifiedAt }
      if $0.name == "current.jsonl" { return false }
      if $1.name == "current.jsonl" { return true }
      return $0.name.localizedStandardCompare($1.name) == .orderedDescending
    }
    var total = retained.reduce(UInt64(0)) { $0 + UInt64($1.size) } + UInt64(reservingBytes)
    for file in retained where total > UInt64(policy.maximumBytes) {
      try Self.removeIfPresent(named: file.name, directoryFD: directoryFD)
      total -= UInt64(file.size)
    }
  }

  public func recentEvents() -> [OperationDiagnosticEvent] { events }

  public func preview() -> DiagnosticPreview {
    let lines = events.compactMap { event -> String? in
      guard let data = try? makeEncoder().encode(event) else { return nil }
      return String(data: data, encoding: .utf8)
    }
    return DiagnosticPreview(text: lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n"))
  }

  private func sanitize(_ event: OperationDiagnosticEvent) -> OperationDiagnosticEvent {
    let incompleteOutput = event.truncated || event.outputIncomplete || event.cleanupPending
    let stdout = redactor.redact(event.stdout, truncated: incompleteOutput).text
    let stderr = redactor.redact(event.stderr, truncated: incompleteOutput).text
    let redactedServiceID = redactor.redact(event.serviceID).text
    return OperationDiagnosticEvent(
      operationID: event.operationID, serviceID: Self.safeIdentifier(redactedServiceID),
      action: event.action,
      stage: event.stage, timestamp: event.timestamp, outcome: event.outcome,
      exitCode: event.exitCode,
      stdout: stdout, stderr: stderr, truncated: event.truncated,
      outputIncomplete: event.outputIncomplete,
      cleanupPending: event.cleanupPending)
  }

  private func rotateIfNeeded(forAdditionalBytes count: Int) throws {
    let size = try Self.fileSize(named: "current.jsonl", directoryFD: directoryFD)
    guard size + count > effectiveMaximumFileBytes, size > 0 else { return }
    if maximumFiles == 1 {
      try Self.removeIfPresent(named: "current.jsonl", directoryFD: directoryFD)
      return
    }
    try Self.removeIfPresent(named: "journal-\(maximumFiles - 1).jsonl", directoryFD: directoryFD)
    for index in stride(from: maximumFiles - 2, through: 1, by: -1) {
      let old = "journal-\(index).jsonl"
      let next = "journal-\(index + 1).jsonl"
      try Self.renameIfPresent(from: old, to: next, directoryFD: directoryFD)
    }
    try Self.renameIfPresent(from: "current.jsonl", to: "journal-1.jsonl", directoryFD: directoryFD)
  }

  private static func safeIdentifier(_ value: String) -> String {
    if value.contains("<redacted>") { return "<redacted-service-id>" }
    let bounded = String(decoding: value.utf8.prefix(128), as: UTF8.self)
    return bounded.unicodeScalars.allSatisfy { scalar in
      scalar.value <= 127
        && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar == "."
          || scalar == "-" || scalar == "_")
    }
      ? bounded : "<invalid-service-id>"
  }

  private func validateDirectoryIdentity() throws {
    var status = stat()
    guard lstat(directoryURL.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFDIR,
      status.st_uid == getuid(), (status.st_mode & 0o777) == 0o700,
      UInt64(status.st_dev) == directoryDevice,
      UInt64(status.st_ino) == directoryInode
    else { throw OperationJournalError.unsafeStorage }
  }

  private static func prepareDirectory(_ directory: URL) throws {
    let manager = FileManager.default
    if !manager.fileExists(atPath: directory.path) {
      try manager.createDirectory(
        at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
  }

  private static func openAndValidateDirectory(_ directory: URL, maximumFiles: Int) throws -> (
    fileDescriptor: Int32, device: UInt64, inode: UInt64
  ) {
    let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { throw OperationJournalError.unsafeStorage }
    do {
      var status = stat()
      guard fstat(fd, &status) == 0, (status.st_mode & S_IFMT) == S_IFDIR,
        status.st_uid == getuid()
      else { throw OperationJournalError.unsafeStorage }
      guard fchmod(fd, 0o700) == 0 else { throw OperationJournalError.ioFailed }
      try validateExistingFiles(directoryFD: fd, maximumFiles: maximumFiles)
      return (fd, UInt64(status.st_dev), UInt64(status.st_ino))
    } catch {
      _ = close(fd)
      if let journalError = error as? OperationJournalError { throw journalError }
      throw OperationJournalError.ioFailed
    }
  }

  private static func validateExistingFiles(directoryFD: Int32, maximumFiles: Int) throws {
    try validateFile(named: "current.jsonl", directoryFD: directoryFD, allowMissing: true)
    guard maximumFiles > 1 else { return }
    for index in 1..<maximumFiles {
      try validateFile(
        named: "journal-\(index).jsonl", directoryFD: directoryFD, allowMissing: true)
    }
  }

  private static func validateFile(named name: String, directoryFD: Int32, allowMissing: Bool)
    throws
  {
    var status = stat()
    if fstatat(directoryFD, name, &status, AT_SYMLINK_NOFOLLOW) != 0 {
      if allowMissing && errno == ENOENT { return }
      throw OperationJournalError.ioFailed
    }
    guard (status.st_mode & S_IFMT) == S_IFREG, status.st_nlink == 1,
      status.st_uid == getuid(), (status.st_mode & 0o777) == 0o600
    else {
      throw OperationJournalError.unsafeStorage
    }
  }

  private static func fileSize(named name: String, directoryFD: Int32) throws -> Int {
    try fileRecord(named: name, directoryFD: directoryFD)?.size ?? 0
  }

  private static func fileRecord(named name: String, directoryFD: Int32) throws -> FileRecord? {
    var status = stat()
    if fstatat(directoryFD, name, &status, AT_SYMLINK_NOFOLLOW) != 0 {
      if errno == ENOENT { return nil }
      throw OperationJournalError.ioFailed
    }
    guard (status.st_mode & S_IFMT) == S_IFREG, status.st_nlink == 1,
      status.st_uid == getuid(), (status.st_mode & 0o777) == 0o600,
      (0...16_777_216).contains(status.st_size)
    else {
      throw OperationJournalError.unsafeStorage
    }
    return FileRecord(
      name: name, size: Int(status.st_size),
      modifiedAt: Date(
        timeIntervalSince1970: Double(status.st_mtimespec.tv_sec)
          + Double(status.st_mtimespec.tv_nsec) / 1_000_000_000))
  }

  private static func append(_ data: Data, directoryFD: Int32) throws {
    try validateFile(named: "current.jsonl", directoryFD: directoryFD, allowMissing: true)
    let fd = openat(
      directoryFD, "current.jsonl", O_RDWR | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw OperationJournalError.unsafeStorage }
    defer { _ = close(fd) }
    var status = stat()
    guard fstat(fd, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG, status.st_nlink == 1,
      status.st_uid == getuid(), (status.st_mode & 0o777) == 0o600
    else {
      throw OperationJournalError.unsafeStorage
    }
    guard fchmod(fd, 0o600) == 0 else { throw OperationJournalError.ioFailed }
    if status.st_size > 0 {
      var finalByte: UInt8 = 0
      guard pread(fd, &finalByte, 1, status.st_size - 1) == 1 else {
        throw OperationJournalError.ioFailed
      }
      // A prior partial write/crash must not be joined to a new successful intent.
      guard finalByte == 10 else { throw OperationJournalError.unsafeStorage }
    }
    try data.withUnsafeBytes { bytes in
      guard var address = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
        throw OperationJournalError.ioFailed
      }
      var remaining = bytes.count
      while remaining > 0 {
        let result = write(fd, address, remaining)
        if result < 0 && errno == EINTR { continue }
        guard result > 0 else { throw OperationJournalError.ioFailed }
        remaining -= result
        address = address.advanced(by: result)
      }
    }
  }

  private static func renameIfPresent(from old: String, to new: String, directoryFD: Int32) throws {
    try validateFile(named: old, directoryFD: directoryFD, allowMissing: true)
    var status = stat()
    guard fstatat(directoryFD, old, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
      if errno == ENOENT { return }
      throw OperationJournalError.ioFailed
    }
    try removeIfPresent(named: new, directoryFD: directoryFD)
    guard renameat(directoryFD, old, directoryFD, new) == 0 else {
      throw OperationJournalError.ioFailed
    }
  }

  private static func removeIfPresent(named name: String, directoryFD: Int32) throws {
    try validateFile(named: name, directoryFD: directoryFD, allowMissing: true)
    guard unlinkat(directoryFD, name, 0) == 0 || errno == ENOENT else {
      throw OperationJournalError.ioFailed
    }
  }
}

private func makeEncoder() -> JSONEncoder {
  let encoder = JSONEncoder()
  encoder.dateEncodingStrategy = .iso8601
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  return encoder
}
