import Darwin
import Foundation
import SQLite3

/// Owns the system SQLite connection and the filesystem handles for a single history store.
final class ClipboardDiskStorage {
  static let databaseName = "history.sqlite3"
  static let resetDirectoryName = ".reset"
  private static let pendingResetName = ".pending"
  private static let committedResetName = ".committed"
  private static let preparedResetName = ".prepared"
  private static let preparedTemporaryName = ".prepared.tmp"
  private static let originalPrefix = "original-"
  private static let storeFiles = [
    "\(databaseName)-journal", "\(databaseName)-wal", "\(databaseName)-shm", databaseName,
  ]
  private static let applicationID = 0x4450_4342
  private static let databaseLimit = 32 * 1024 * 1024
  private static let journalLimit = 48 * 1024 * 1024
  private static let schema = """
    CREATE TABLE clipboard_entry (
      id TEXT PRIMARY KEY NOT NULL,
      body BLOB UNIQUE NOT NULL CHECK(length(body) BETWEEN 1 AND 65536),
      copied_at REAL NOT NULL,
      source TEXT CHECK(source IS NULL OR length(source) BETWEEN 1 AND 255),
      pinned INTEGER NOT NULL CHECK(pinned IN (0, 1))
    ) STRICT
    """

  private let directory: ClipboardPrivateDirectory
  private let connection: ClipboardSQLiteConnection
  private let file: stat
  private var dataVersion: Int?

  convenience init(directory url: URL) throws {
    let directory = try ClipboardPrivateDirectory(url: url, create: true)
    try Self.recoverReset(in: directory)
    try self.init(directory: directory)
  }

  private init(directory: ClipboardPrivateDirectory, expected: stat? = nil) throws {
    self.directory = directory

    let existing = try directory.file(Self.databaseName)
    if let expected {
      guard let existing, existing.st_dev == expected.st_dev, existing.st_ino == expected.st_ino
      else { throw ClipboardHistoryError.unsafeStorage }
    }
    let isNew = existing == nil
    if isNew {
      try Self.validateAuxiliaryFiles(in: directory, allowJournal: false)
      try directory.createFile(Self.databaseName)
    }
    guard let file = try directory.file(Self.databaseName),
      file.st_size <= Self.databaseLimit
    else { throw ClipboardHistoryError.unsafeStorage }
    self.file = file
    guard isNew || file.st_size > 0 else { throw ClipboardHistoryError.storageUnavailable }
    // A failed first open may leave our newly created file empty after rollback.
    defer {
      if isNew, let current = try? directory.file(Self.databaseName), current.st_size == 0 {
        try? directory.removeFile(Self.databaseName, expected: file)
      }
    }

    // Inspect the header before opening SQLite, so an unknown store is never upgraded or recovered.
    try Self.validateHeader(in: directory, size: file.st_size)
    try Self.validateAuxiliaryFiles(in: directory, allowJournal: file.st_size > 0)

    let connection = try ClipboardSQLiteConnection(
      path: directory.canonicalURL.appendingPathComponent(
        Self.databaseName
      ).path)
    self.connection = connection
    try validateFiles()
    try connection.execute("PRAGMA trusted_schema = OFF")
    try connection.execute("PRAGMA temp_store = MEMORY")
    if isNew {
      try connection.transaction {
        try connection.execute("PRAGMA application_id = \(Self.applicationID)")
        try connection.execute("PRAGMA user_version = 1")
        try connection.execute(Self.schema)
      }
    }
    try validateSchema()
    guard try connection.string("PRAGMA journal_mode = DELETE") == "delete",
      try connection.string("PRAGMA quick_check(1)") == "ok"
    else { throw ClipboardHistoryError.storageUnavailable }
    try connection.execute("PRAGMA synchronous = FULL")
    try connection.execute("PRAGMA secure_delete = ON")
    let pageSize = try connection.integer("PRAGMA page_size")
    guard pageSize >= 512, pageSize <= 65_536 else { throw ClipboardHistoryError.unsafeStorage }
    let limit = Self.databaseLimit / pageSize
    guard try connection.integer("PRAGMA max_page_count = \(limit)") == limit else {
      throw ClipboardHistoryError.unsafeStorage
    }
    try validateFiles()
  }

  func readEntries() throws -> [ClipboardEntry] {
    try validateFiles()
    var entries: [ClipboardEntry] = []
    var bytes = 0
    var regularCount = 0
    var pinnedCount = 0
    let rowLimit =
      ClipboardHistoryRepository.maximumRegularEntries
      + ClipboardHistoryRepository.maximumPinnedEntries + 1
    let version = try connection.integer("PRAGMA data_version")
    try connection.statement(
      "SELECT id, body, copied_at, source, pinned FROM clipboard_entry LIMIT \(rowLimit)"
    ) { query in
      while let row = try query.next() {
        guard let rawID = row.text(at: 0), let id = UUID(uuidString: rawID),
          rawID == id.uuidString,
          let body = row.data(at: 1, maximum: ClipboardCapturePolicy.maximumTextBytes),
          let timestamp = row.real(at: 2), timestamp.isFinite,
          let pinned = row.integer(at: 4), pinned == 0 || pinned == 1
        else { throw ClipboardHistoryError.storageUnavailable }
        let text = String(decoding: body, as: UTF8.self)
        guard text.utf8.elementsEqual(body) else {
          throw ClipboardHistoryError.storageUnavailable
        }
        let source = row.text(at: 3)
        if !row.isNull(at: 3)
          && (source == nil || ClipboardHistoryRepository.validBundleID(source) != source)
        {
          throw ClipboardHistoryError.storageUnavailable
        }
        // Defense in depth for rows read from a user editable file. Treat it as a storage fault.
        guard ClipboardCapturePolicy.permitsText(text) else {
          throw ClipboardHistoryError.storageUnavailable
        }
        bytes += body.count
        if pinned == 1 {
          pinnedCount += 1
        } else {
          regularCount += 1
        }
        guard bytes <= ClipboardHistoryRepository.maximumTextBytes,
          pinnedCount <= ClipboardHistoryRepository.maximumPinnedEntries,
          regularCount <= ClipboardHistoryRepository.maximumRegularEntries
        else { throw ClipboardHistoryError.storageUnavailable }
        entries.append(
          ClipboardEntry(
            id: id, text: text, copiedAt: Date(timeIntervalSinceReferenceDate: timestamp),
            sourceBundleID: source, isPinned: pinned == 1, isPersisted: true))
      }
    }
    guard Set(entries.map(\.id)).count == entries.count,
      try connection.integer("PRAGMA data_version") == version
    else {
      throw ClipboardHistoryError.storageUnavailable
    }
    dataVersion = version
    return entries
  }

  func apply(from previous: [ClipboardEntry], to next: [ClipboardEntry]) throws {
    let previousByID = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
    let nextByID = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0) })
    let removals = previous.filter { nextByID[$0.id] == nil }
    let updates = next.filter { previousByID[$0.id] != $0 }
    try validateFiles()
    guard !removals.isEmpty || !updates.isEmpty else {
      try validateDataVersion()
      return
    }
    try connection.transaction {
      try validateDataVersion()
      try connection.statement("DELETE FROM clipboard_entry WHERE id = ?") { query in
        for entry in removals {
          try query.bind(entry.id.uuidString, at: 1)
          try query.runAndReset()
        }
      }
      try connection.statement(
        """
        INSERT INTO clipboard_entry (id, body, copied_at, source, pinned)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          copied_at = excluded.copied_at, source = excluded.source, pinned = excluded.pinned
        """
      ) { query in
        for entry in updates {
          try query.bind(entry.id.uuidString, at: 1)
          try query.bind(Data(entry.text.utf8), at: 2)
          try query.bind(entry.copiedAt.timeIntervalSinceReferenceDate, at: 3)
          try query.bind(entry.sourceBundleID, at: 4)
          try query.bind(Int32(entry.isPinned ? 1 : 0), at: 5)
          try query.runAndReset()
        }
      }
      try validateFiles()
    }
  }

  private func validateDataVersion() throws {
    guard let dataVersion, try connection.integer("PRAGMA data_version") == dataVersion else {
      throw ClipboardHistoryError.storageUnavailable
    }
  }

  static func removeExisting(directory url: URL) throws {
    guard try ClipboardPrivateDirectory.exists(at: url) else { return }
    let directory = try ClipboardPrivateDirectory(url: url, create: false)
    try recoverReset(in: directory)
    // Validate all paths before deleting malformed local data.
    for (name, expected) in try existingFiles(in: directory) {
      try directory.removeFile(name, expected: expected)
    }
  }

  static func reset(directory url: URL) throws -> ClipboardDiskStorage {
    let directory = try ClipboardPrivateDirectory(url: url, create: true)
    try recoverReset(in: directory)
    let originals = try existingFiles(in: directory)
    let staging = try directory.createResetDirectory()
    var moved: [(name: String, status: stat)] = []

    // Keep the live files intact while SQLite creates and verifies the replacement.
    let preparedFile: stat
    do {
      let prepared = try ClipboardDiskStorage(directory: staging)
      guard try prepared.readEntries().isEmpty else {
        throw ClipboardHistoryError.storageUnavailable
      }
      preparedFile = prepared.file
    }
    try staging.writeAtomically(Self.identityData(preparedFile), named: preparedResetName)
    try validateAuxiliaryFiles(in: staging, allowJournal: false)
    try Task.checkCancellation()

    var installed = false
    do {
      for (name, status) in originals {
        try directory.moveFile(name, expected: status, to: staging, as: "original-\(name)")
        moved.append((name, status))
      }
      try Task.checkCancellation()
      try staging.moveFile(databaseName, expected: preparedFile, to: directory, as: databaseName)
      installed = true
      // Reopen at the live path so SQLite will place its rollback journal alongside the store.
      let replacement = try ClipboardDiskStorage(directory: directory, expected: preparedFile)
      guard try replacement.readEntries().isEmpty else {
        throw ClipboardHistoryError.storageUnavailable
      }
      try Task.checkCancellation()
      try staging.markResetCommitted()
      // The replacement is durable once the committed marker is visible. Cleanup is
      // deliberately best effort so an interrupted cleanup is completed on the next open.
      try? Self.finalizeCommittedReset(in: directory)
      return replacement
    } catch {
      if installed {
        if let current = try? directory.file(databaseName), let current,
          Self.sameFile(current, preparedFile)
        {
          try? directory.removeFile(databaseName, expected: current)
        }
      }
      for (name, status) in moved.reversed() {
        if try? directory.file(name) == nil {
          try? staging.moveFile("original-\(name)", expected: status, to: directory, as: name)
        }
      }
      // A failure restoring any file leaves the private staging directory available for
      // recovery. The pending marker remains authoritative until all originals are restored.
      throw error
    }
  }

  private enum ResetPhase: Equatable {
    case pending
    case committed
    case unmarked
  }

  private static func recoverReset(in directory: ClipboardPrivateDirectory) throws {
    guard let staging = try directory.resetDirectory() else { return }
    let phase = try resetPhase(in: staging)
    switch phase {
    case .committed:
      try finalizeCommittedReset(in: directory)
    case .pending:
      try rollbackPendingReset(in: directory, staging: staging)
    case .unmarked:
      // A process can be killed after creating the directory and before creating its
      // atomic state marker. Only an otherwise empty or fully validated prepared store
      // can be discarded without touching the live history.
      try recoverUnmarkedReset(in: directory, staging: staging)
    }
  }

  private static func resetPhase(in staging: ClipboardPrivateDirectory) throws -> ResetPhase {
    let names = Set(try staging.names())
    let hasPending = names.contains(pendingResetName)
    let hasCommitted = names.contains(committedResetName)
    guard !(hasPending && hasCommitted) else { throw ClipboardHistoryError.unsafeStorage }
    if hasPending {
      guard let marker = try staging.directoryEntry(pendingResetName),
        ClipboardPrivateDirectory.isPrivate(marker, kind: S_IFDIR, mode: 0o700)
      else { throw ClipboardHistoryError.unsafeStorage }
      guard names.allSatisfy({
        $0 == ".lock" || $0 == pendingResetName || $0 == preparedResetName
          || $0 == preparedTemporaryName || $0 == databaseName
          || $0 == "\(databaseName)-journal"
          || isOriginalName($0)
      }) else { throw ClipboardHistoryError.unsafeStorage }
      return .pending
    }
    if hasCommitted {
      guard let marker = try staging.directoryEntry(committedResetName),
        ClipboardPrivateDirectory.isPrivate(marker, kind: S_IFDIR, mode: 0o700)
      else { throw ClipboardHistoryError.unsafeStorage }
      guard names.allSatisfy({
        $0 == ".lock" || $0 == committedResetName || $0 == preparedResetName
          || $0 == preparedTemporaryName || isOriginalName($0)
      }) else { throw ClipboardHistoryError.unsafeStorage }
      return .committed
    }
    guard names.allSatisfy({
      $0 == ".lock" || $0 == preparedResetName || $0 == preparedTemporaryName
        || $0 == databaseName || $0 == "\(databaseName)-journal"
        || isOriginalName($0)
    }) else { throw ClipboardHistoryError.unsafeStorage }
    return .unmarked
  }

  private static func isOriginalName(_ name: String) -> Bool {
    guard name.hasPrefix(originalPrefix) else { return false }
    return storeFiles.contains(name.replacingOccurrences(of: originalPrefix, with: ""))
  }

  private static func rollbackPendingReset(
    in directory: ClipboardPrivateDirectory, staging: ClipboardPrivateDirectory
  ) throws {
    let stagedOriginals = try originalFiles(in: staging)
    let prepared = try preparedIdentity(in: staging)
    if prepared == nil, !stagedOriginals.isEmpty {
      // The current protocol records the replacement identity before moving any original.
      // Without it, a live database could be an unrelated user file. Preserve everything.
      throw ClipboardHistoryError.unsafeStorage
    }
    if stagedOriginals.isEmpty {
      try validatePreparedStoreIfPresent(staging: staging)
    }

    if let prepared {
      if let live = try directory.file(databaseName), Self.sameFile(live, prepared) {
        try directory.removeFile(databaseName, expected: live)
      } else if let live = try directory.file(databaseName), stagedOriginals.contains(where: {
        $0.name == databaseName
      }) {
        // There is no original database to restore. Do not remove an unrelated live file.
        throw ClipboardHistoryError.unsafeStorage
      }
    }

    for (name, status) in stagedOriginals.reversed() {
      guard try directory.file(name) == nil else { throw ClipboardHistoryError.unsafeStorage }
      try staging.moveFile("\(originalPrefix)\(name)", expected: status, to: directory, as: name)
    }
    try removePendingReset(in: directory, staging: staging)
  }

  private static func recoverUnmarkedReset(
    in directory: ClipboardPrivateDirectory, staging: ClipboardPrivateDirectory
  ) throws {
    let names = Set(try staging.names())
    guard names.subtracting([".lock"]).isEmpty else {
      throw ClipboardHistoryError.unsafeStorage
    }
    let stagedOriginals = try originalFiles(in: staging)
    if !stagedOriginals.isEmpty {
      // Legacy interrupted resets did not have an identity marker. A valid empty live
      // database is the only case where removing it is safe enough to restore originals.
      guard stagedOriginals.contains(where: { $0.name == databaseName }),
        let live = try directory.file(databaseName),
        try isEmptyValidDatabase(in: directory, expected: live)
      else { throw ClipboardHistoryError.unsafeStorage }
      try directory.removeFile(databaseName, expected: live)
      for (name, status) in stagedOriginals.reversed() {
        guard try directory.file(name) == nil else { throw ClipboardHistoryError.unsafeStorage }
        try staging.moveFile("\(originalPrefix)\(name)", expected: status, to: directory, as: name)
      }
    } else {
      try validatePreparedStoreIfPresent(staging: staging)
    }
    try removePendingReset(in: directory, staging: staging)
  }

  private static func finalizeCommittedReset(in directory: ClipboardPrivateDirectory) throws {
    guard let staging = try directory.resetDirectory() else { return }
    guard try resetPhase(in: staging) == .committed else {
      throw ClipboardHistoryError.unsafeStorage
    }
    guard let live = try directory.file(databaseName), try isValidDatabase(in: directory, expected: live)
    else { throw ClipboardHistoryError.storageUnavailable }
    let originals = try originalFiles(in: staging)
    for (name, status) in originals {
      try staging.removeFile("\(originalPrefix)\(name)", expected: status)
    }
    if let status = try staging.file(preparedResetName) {
      try staging.removeFile(preparedResetName, expected: status)
    }
    if let status = try staging.file(preparedTemporaryName) {
      try staging.removeFile(preparedTemporaryName, expected: status)
    }
    try staging.removeDirectory(committedResetName)
    if let status = try staging.file(".lock") {
      try staging.removeFile(".lock", expected: status)
    }
    directory.removeResetDirectory(expected: staging.identity)
  }

  private static func removePendingReset(
    in directory: ClipboardPrivateDirectory, staging: ClipboardPrivateDirectory
  ) throws {
    if let status = try staging.file(preparedResetName) {
      try staging.removeFile(preparedResetName, expected: status)
    }
    if let status = try staging.file(preparedTemporaryName) {
      try staging.removeFile(preparedTemporaryName, expected: status)
    }
    if let status = try staging.file(databaseName) {
      try staging.removeFile(databaseName, expected: status)
    }
    if let status = try staging.file("\(databaseName)-journal") {
      try staging.removeFile("\(databaseName)-journal", expected: status)
    }
    try staging.removeDirectory(pendingResetName)
    if let status = try staging.file(".lock") {
      try staging.removeFile(".lock", expected: status)
    }
    directory.removeResetDirectory(expected: staging.identity)
  }

  private static func originalFiles(in staging: ClipboardPrivateDirectory)
    throws -> [(name: String, status: stat)]
  {
    try storeFiles.compactMap { name in
      let stagedName = "\(originalPrefix)\(name)"
      return try staging.file(stagedName).map { (name, $0) }
    }
  }

  private static func preparedIdentity(in staging: ClipboardPrivateDirectory) throws -> stat? {
    guard let status = try staging.file(preparedResetName) else { return nil }
    let data = try staging.data(of: preparedResetName, maximum: 128)
    guard let value = String(data: data, encoding: .utf8),
      let parts = parseIdentity(value), status.st_size == off_t(data.count)
    else { throw ClipboardHistoryError.unsafeStorage }
    return parts
  }

  private static func parseIdentity(_ value: String) -> stat? {
    let fields = value.split(separator: ":", omittingEmptySubsequences: false)
    guard fields.count == 2, fields[1].hasSuffix("\n"),
      let device = UInt64(fields[0]), let inode = UInt64(fields[1].dropLast())
    else { return nil }
    var result = stat()
    result.st_dev = dev_t(device)
    result.st_ino = ino_t(inode)
    return result
  }

  private static func identityData(_ value: stat) -> Data {
    Data("\(UInt64(value.st_dev)):\(UInt64(value.st_ino))\n".utf8)
  }

  private static func validatePreparedStoreIfPresent(staging: ClipboardPrivateDirectory) throws {
    guard let prepared = try staging.file(databaseName) else { return }
    let storage = try ClipboardDiskStorage(directory: staging, expected: prepared)
    guard try storage.readEntries().isEmpty else { throw ClipboardHistoryError.storageUnavailable }
  }

  private static func isValidDatabase(
    in directory: ClipboardPrivateDirectory, expected: stat
  ) throws -> Bool {
    let storage = try ClipboardDiskStorage(directory: directory, expected: expected)
    _ = try storage.readEntries()
    return true
  }

  private static func isEmptyValidDatabase(
    in directory: ClipboardPrivateDirectory, expected: stat
  ) throws -> Bool {
    let storage = try ClipboardDiskStorage(directory: directory, expected: expected)
    return try storage.readEntries().isEmpty
  }

  private static func existingFiles(in directory: ClipboardPrivateDirectory) throws
    -> [(name: String, status: stat)]
  {
    try storeFiles.compactMap { name in try directory.file(name).map { (name, $0) } }
  }

  private func validateFiles() throws {
    guard let current = try directory.file(Self.databaseName),
      current.st_dev == file.st_dev, current.st_ino == file.st_ino,
      current.st_size <= Self.databaseLimit
    else { throw ClipboardHistoryError.unsafeStorage }
    try Self.validateAuxiliaryFiles(in: directory, allowJournal: true)
  }

  private static func validateHeader(in directory: ClipboardPrivateDirectory, size: off_t) throws {
    guard size > 0 else { return }
    let header = try directory.header(of: databaseName, length: 100)
    guard header.count == 100,
      header.prefix(16).elementsEqual("SQLite format 3\0".utf8)
    else { throw ClipboardHistoryError.storageUnavailable }
    func bigEndianInteger(at offset: Int) -> Int {
      header[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
    }
    guard bigEndianInteger(at: 60) == 1, bigEndianInteger(at: 68) == applicationID else {
      throw ClipboardHistoryError.unsupportedSchema
    }
  }

  private static func validateAuxiliaryFiles(
    in directory: ClipboardPrivateDirectory, allowJournal: Bool
  ) throws {
    guard try directory.file("\(databaseName)-wal") == nil,
      try directory.file("\(databaseName)-shm") == nil
    else { throw ClipboardHistoryError.unsafeStorage }
    if let journal = try directory.file("\(databaseName)-journal") {
      guard allowJournal, journal.st_size <= journalLimit else {
        throw ClipboardHistoryError.unsafeStorage
      }
    }
  }

  private func validateSchema() throws {
    guard try connection.integer("PRAGMA application_id") == Self.applicationID,
      try connection.integer("PRAGMA user_version") == 1
    else { throw ClipboardHistoryError.unsupportedSchema }
    let query = "SELECT sql FROM sqlite_master WHERE name NOT GLOB 'sqlite_*' LIMIT 2"
    try connection.statement(query) { statement in
      guard try statement.next()?.text(at: 0) == Self.schema,
        try statement.next() == nil
      else { throw ClipboardHistoryError.unsupportedSchema }
    }
  }
}

private final class ClipboardPrivateDirectory {
  let canonicalURL: URL
  private let url: URL
  private let descriptor: Int32
  private let lock: Int32
  let identity: stat

  init(url: URL, create: Bool) throws {
    guard PathResolver.isAbsoluteFileURL(url) else { throw ClipboardHistoryError.unsafeStorage }
    self.url = url.standardizedFileURL
    if create, try !Self.exists(at: self.url) {
      guard mkdir(self.url.path, 0o700) == 0 || errno == EEXIST else {
        throw ClipboardHistoryError.storageUnavailable
      }
    }
    let descriptor = open(self.url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw ClipboardHistoryError.unsafeStorage }
    var directory = stat()
    guard fstat(descriptor, &directory) == 0,
      Self.isPrivate(directory, kind: S_IFDIR, mode: 0o700)
    else {
      _ = close(descriptor)
      throw ClipboardHistoryError.unsafeStorage
    }
    // SQLite's no-follow flag rejects symlinks in every ancestor, including macOS /var.
    // Use the canonical spelling of the already opened directory and recheck both paths.
    var path = stat()
    var canonicalPath = stat()
    guard lstat(self.url.path, &path) == 0, Self.sameFile(path, directory),
      let resolvedPath = realpath(self.url.path, nil)
    else {
      _ = close(descriptor)
      throw ClipboardHistoryError.unsafeStorage
    }
    let canonicalURL = URL(fileURLWithPath: String(cString: resolvedPath), isDirectory: true)
    free(resolvedPath)
    guard lstat(canonicalURL.path, &canonicalPath) == 0,
      Self.sameFile(canonicalPath, directory)
    else {
      _ = close(descriptor)
      throw ClipboardHistoryError.unsafeStorage
    }
    let lock = openat(
      descriptor, ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
    guard lock >= 0 else {
      _ = close(descriptor)
      throw ClipboardHistoryError.unsafeStorage
    }
    var status = stat()
    guard fstat(lock, &status) == 0, Self.privateFile(status),
      flock(lock, LOCK_EX | LOCK_NB) == 0
    else {
      _ = close(lock)
      _ = close(descriptor)
      throw ClipboardHistoryError.unsafeStorage
    }
    self.descriptor = descriptor
    self.lock = lock
    self.canonicalURL = canonicalURL
    identity = directory
    try validateIdentity()
  }

  deinit {
    _ = close(lock)
    _ = close(descriptor)
  }

  static func exists(at url: URL) throws -> Bool {
    var status = stat()
    if lstat(url.path, &status) == 0 { return true }
    guard errno == ENOENT else { throw ClipboardHistoryError.unsafeStorage }
    return false
  }

  func file(_ name: String) throws -> stat? {
    try validateIdentity()
    var status = stat()
    if fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) != 0 {
      guard errno == ENOENT else { throw ClipboardHistoryError.unsafeStorage }
      return nil
    }
    guard Self.privateFile(status) else { throw ClipboardHistoryError.unsafeStorage }
    return status
  }

  func createFile(_ name: String) throws {
    try validateIdentity()
    let fd = openat(descriptor, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw ClipboardHistoryError.storageUnavailable }
    defer { _ = close(fd) }
    var status = stat()
    guard fstat(fd, &status) == 0, Self.privateFile(status) else {
      throw ClipboardHistoryError.unsafeStorage
    }
  }

  func removeFile(_ name: String, expected: stat) throws {
    guard let current = try file(name), Self.sameFile(current, expected) else {
      throw ClipboardHistoryError.unsafeStorage
    }
    guard unlinkat(descriptor, name, 0) == 0 else {
      throw ClipboardHistoryError.storageUnavailable
    }
  }

  func resetDirectory() throws -> ClipboardPrivateDirectory? {
    try validateIdentity()
    var status = stat()
    if fstatat(descriptor, ClipboardDiskStorage.resetDirectoryName, &status, AT_SYMLINK_NOFOLLOW)
      != 0
    {
      guard errno == ENOENT else { throw ClipboardHistoryError.unsafeStorage }
      return nil
    }
    guard Self.isPrivate(status, kind: S_IFDIR, mode: 0o700) else {
      throw ClipboardHistoryError.unsafeStorage
    }
    let staging = try ClipboardPrivateDirectory(
      url: canonicalURL.appendingPathComponent(ClipboardDiskStorage.resetDirectoryName, isDirectory: true),
      create: false)
    guard Self.sameFile(staging.identity, status) else {
      throw ClipboardHistoryError.unsafeStorage
    }
    return staging
  }

  func createResetDirectory() throws -> ClipboardPrivateDirectory {
    try validateIdentity()
    let name = ClipboardDiskStorage.resetDirectoryName
    guard mkdirat(descriptor, name, 0o700) == 0 else {
      throw ClipboardHistoryError.storageUnavailable
    }
    var created = stat()
    guard fstatat(descriptor, name, &created, AT_SYMLINK_NOFOLLOW) == 0,
      Self.isPrivate(created, kind: S_IFDIR, mode: 0o700)
    else { throw ClipboardHistoryError.unsafeStorage }
    do {
      let staging = try ClipboardPrivateDirectory(
        url: canonicalURL.appendingPathComponent(name, isDirectory: true), create: false)
      guard Self.sameFile(staging.identity, created) else {
        throw ClipboardHistoryError.unsafeStorage
      }
      try staging.createDirectory(ClipboardDiskStorage.pendingResetName)
      return staging
    } catch {
      removeResetDirectory(expected: created)
      throw error
    }
  }

  func moveFile(
    _ name: String, expected: stat, to destination: ClipboardPrivateDirectory, as newName: String
  ) throws {
    guard let current = try file(name), Self.sameFile(current, expected),
      try destination.file(newName) == nil
    else { throw ClipboardHistoryError.unsafeStorage }
    guard renameatx_np(descriptor, name, destination.descriptor, newName, UInt32(RENAME_EXCL)) == 0
    else { throw ClipboardHistoryError.storageUnavailable }
  }

  func removeResetFiles(_ names: [String]) {
    for name in names {
      if let status = try? file(name) {
        try? removeFile(name, expected: status)
      }
    }
  }

  func names() throws -> [String] {
    try validateIdentity()
    return try FileManager.default.contentsOfDirectory(
      at: canonicalURL, includingPropertiesForKeys: nil, options: [])
    .map(\.lastPathComponent)
  }

  func createDirectory(_ name: String) throws {
    try validateIdentity()
    guard mkdirat(descriptor, name, 0o700) == 0 else {
      throw ClipboardHistoryError.storageUnavailable
    }
    var status = stat()
    guard fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0,
      Self.isPrivate(status, kind: S_IFDIR, mode: 0o700)
    else { throw ClipboardHistoryError.unsafeStorage }
  }

  func removeDirectory(_ name: String) throws {
    try validateIdentity()
    var status = stat()
    guard fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0,
      Self.isPrivate(status, kind: S_IFDIR, mode: 0o700)
    else { throw ClipboardHistoryError.unsafeStorage }
    guard unlinkat(descriptor, name, AT_REMOVEDIR) == 0 else {
      throw ClipboardHistoryError.storageUnavailable
    }
  }

  func markResetCommitted() throws {
    guard let pending = try directoryEntry(ClipboardDiskStorage.pendingResetName),
      try directoryEntry(ClipboardDiskStorage.committedResetName) == nil,
      Self.isPrivate(pending, kind: S_IFDIR, mode: 0o700)
    else { throw ClipboardHistoryError.unsafeStorage }
    guard renameatx_np(
      descriptor, ClipboardDiskStorage.pendingResetName,
      descriptor, ClipboardDiskStorage.committedResetName,
      UInt32(RENAME_EXCL)) == 0
    else { throw ClipboardHistoryError.storageUnavailable }
    guard fsync(descriptor) == 0 else { throw ClipboardHistoryError.storageUnavailable }
  }

  func writeAtomically(_ data: Data, named name: String) throws {
    let temporary = ClipboardDiskStorage.preparedTemporaryName
    if let current = try file(temporary) {
      try removeFile(temporary, expected: current)
    }
    try createFile(temporary)
    let fd = openat(descriptor, temporary, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { throw ClipboardHistoryError.storageUnavailable }
    do {
      try data.withUnsafeBytes { bytes in
        var written = 0
        while written < bytes.count {
          let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: written), bytes.count - written)
          guard count > 0 else { throw ClipboardHistoryError.storageUnavailable }
          written += count
        }
      }
      guard fsync(fd) == 0 else { throw ClipboardHistoryError.storageUnavailable }
      _ = close(fd)
    } catch {
      _ = close(fd)
      throw error
    }
    guard renameatx_np(descriptor, temporary, descriptor, name, UInt32(RENAME_EXCL)) == 0 else {
      throw ClipboardHistoryError.storageUnavailable
    }
    guard fsync(descriptor) == 0 else { throw ClipboardHistoryError.storageUnavailable }
  }

  func data(of name: String, maximum: Int) throws -> Data {
    guard let expected = try file(name) else { throw ClipboardHistoryError.unsafeStorage }
    let fd = openat(descriptor, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw ClipboardHistoryError.unsafeStorage }
    defer { _ = close(fd) }
    var status = stat()
    guard fstat(fd, &status) == 0, Self.privateFile(status), Self.sameFile(status, expected),
      status.st_size >= 0, status.st_size <= off_t(maximum)
    else { throw ClipboardHistoryError.unsafeStorage }
    var result = Data(count: Int(status.st_size))
    let count = result.withUnsafeMutableBytes { bytes in
      pread(fd, bytes.baseAddress, bytes.count, 0)
    }
    guard count == result.count else { throw ClipboardHistoryError.storageUnavailable }
    return result
  }

  private func directoryEntry(_ name: String) throws -> stat? {
    var status = stat()
    if fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) != 0 {
      guard errno == ENOENT else { throw ClipboardHistoryError.unsafeStorage }
      return nil
    }
    return status
  }

  func removeResetDirectory(expected: stat) {
    guard (try? validateIdentity()) != nil else { return }
    let name = ClipboardDiskStorage.resetDirectoryName
    var status = stat()
    if fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0,
      Self.isPrivate(status, kind: S_IFDIR, mode: 0o700), Self.sameFile(status, expected)
    {
      _ = unlinkat(descriptor, name, AT_REMOVEDIR)
    }
  }

  func header(of name: String, length: Int) throws -> Data {
    guard let expected = try file(name) else { throw ClipboardHistoryError.unsafeStorage }
    let fd = openat(descriptor, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw ClipboardHistoryError.unsafeStorage }
    defer { _ = close(fd) }
    var status = stat()
    guard fstat(fd, &status) == 0, Self.privateFile(status), Self.sameFile(status, expected) else {
      throw ClipboardHistoryError.unsafeStorage
    }
    var header = Data(count: length)
    let count = header.withUnsafeMutableBytes { bytes in
      pread(fd, bytes.baseAddress, bytes.count, 0)
    }
    guard count >= 0 else { throw ClipboardHistoryError.storageUnavailable }
    return header.prefix(count)
  }

  private func validateIdentity() throws {
    var path = stat()
    var canonicalPath = stat()
    var lockPath = stat()
    var heldLock = stat()
    guard lstat(url.path, &path) == 0, Self.isPrivate(path, kind: S_IFDIR, mode: 0o700),
      Self.sameFile(path, identity),
      lstat(canonicalURL.path, &canonicalPath) == 0, Self.sameFile(canonicalPath, identity),
      fstatat(descriptor, ".lock", &lockPath, AT_SYMLINK_NOFOLLOW) == 0,
      fstat(lock, &heldLock) == 0, Self.privateFile(lockPath), Self.sameFile(lockPath, heldLock)
    else { throw ClipboardHistoryError.unsafeStorage }
  }

  private static func isPrivate(_ status: stat, kind: mode_t, mode: mode_t) -> Bool {
    status.st_mode & S_IFMT == kind && status.st_mode & 0o7777 == mode
      && status.st_uid == geteuid()
  }

  private static func privateFile(_ status: stat) -> Bool {
    isPrivate(status, kind: S_IFREG, mode: 0o600) && status.st_nlink == 1
      && status.st_size >= 0
  }

  private static func sameFile(_ first: stat, _ second: stat) -> Bool {
    first.st_dev == second.st_dev && first.st_ino == second.st_ino
  }
}

private final class ClipboardSQLiteConnection {
  private let database: OpaquePointer

  init(path: String) throws {
    var opened: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
    let result = sqlite3_open_v2(path, &opened, flags, nil)
    guard result == SQLITE_OK, let opened else {
      if let opened { sqlite3_close(opened) }
      throw ClipboardHistoryError.storageUnavailable
    }
    database = opened
    sqlite3_limit(database, SQLITE_LIMIT_LENGTH, 131_072)
  }

  deinit { sqlite3_close(database) }

  func execute(_ sql: String) throws {
    try Self.check(sqlite3_exec(database, sql, nil, nil, nil))
  }

  func statement<T>(_ sql: String, use: (ClipboardSQLiteStatement) throws -> T) throws -> T {
    var prepared: OpaquePointer?
    try Self.check(sqlite3_prepare_v2(database, sql, -1, &prepared, nil))
    guard let prepared else { throw ClipboardHistoryError.storageUnavailable }
    defer { sqlite3_finalize(prepared) }
    return try use(ClipboardSQLiteStatement(pointer: prepared))
  }

  func string(_ sql: String) throws -> String? {
    try statement(sql) { try $0.next()?.text(at: 0) }
  }

  func integer(_ sql: String) throws -> Int {
    try statement(sql) {
      guard let result = try $0.next()?.integer(at: 0) else {
        throw ClipboardHistoryError.storageUnavailable
      }
      return result
    }
  }

  func transaction(_ updates: () throws -> Void) throws {
    try Task.checkCancellation()
    try execute("BEGIN IMMEDIATE")
    do {
      try updates()
      try Task.checkCancellation()
      try execute("COMMIT")
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }

  fileprivate static func check(_ result: Int32, expected: Int32 = SQLITE_OK) throws {
    guard result == expected else { throw ClipboardHistoryError.storageUnavailable }
  }
}

private struct ClipboardSQLiteStatement {
  let pointer: OpaquePointer

  func next() throws -> Self? {
    let status = sqlite3_step(pointer)
    if status == SQLITE_DONE { return nil }
    try ClipboardSQLiteConnection.check(status, expected: SQLITE_ROW)
    return self
  }

  func runAndReset() throws {
    try ClipboardSQLiteConnection.check(sqlite3_step(pointer), expected: SQLITE_DONE)
    try ClipboardSQLiteConnection.check(sqlite3_reset(pointer))
    try ClipboardSQLiteConnection.check(sqlite3_clear_bindings(pointer))
  }

  func isNull(at index: Int32) -> Bool { sqlite3_column_type(pointer, index) == SQLITE_NULL }

  func integer(at index: Int32) -> Int? {
    guard sqlite3_column_type(pointer, index) == SQLITE_INTEGER else { return nil }
    return Int(sqlite3_column_int64(pointer, index))
  }

  func real(at index: Int32) -> Double? {
    let type = sqlite3_column_type(pointer, index)
    guard type == SQLITE_FLOAT || type == SQLITE_INTEGER else { return nil }
    return sqlite3_column_double(pointer, index)
  }

  func text(at index: Int32) -> String? {
    guard sqlite3_column_type(pointer, index) == SQLITE_TEXT,
      let pointer = sqlite3_column_text(pointer, index)
    else { return nil }
    // Statement-owned bytes remain valid until the next SQLite call that advances the statement.
    let count = Int(sqlite3_column_bytes(self.pointer, index))
    return String(bytes: UnsafeBufferPointer(start: pointer, count: count), encoding: .utf8)
  }

  func data(at index: Int32, maximum: Int) -> Data? {
    guard sqlite3_column_type(pointer, index) == SQLITE_BLOB else { return nil }
    let count = Int(sqlite3_column_bytes(pointer, index))
    guard count > 0, count <= maximum, let bytes = sqlite3_column_blob(pointer, index) else {
      return nil
    }
    return Data(bytes: bytes, count: count)
  }

  func bind(_ text: String?, at index: Int32) throws {
    let result: Int32
    if let text {
      result = text.withCString {
        sqlite3_bind_text(
          pointer, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
      }
    } else {
      result = sqlite3_bind_null(pointer, index)
    }
    try ClipboardSQLiteConnection.check(result)
  }

  func bind(_ data: Data, at index: Int32) throws {
    try data.withUnsafeBytes { bytes in
      try ClipboardSQLiteConnection.check(
        sqlite3_bind_blob(
          pointer, index, bytes.baseAddress, Int32(bytes.count),
          unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
    }
  }

  func bind(_ number: Double, at index: Int32) throws {
    try ClipboardSQLiteConnection.check(sqlite3_bind_double(pointer, index, number))
  }

  func bind(_ number: Int32, at index: Int32) throws {
    try ClipboardSQLiteConnection.check(sqlite3_bind_int(pointer, index, number))
  }
}
