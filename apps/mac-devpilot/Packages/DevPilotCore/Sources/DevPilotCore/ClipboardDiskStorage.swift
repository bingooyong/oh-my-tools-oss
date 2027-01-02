import Darwin
import Foundation
import SQLite3

/// Owns the system SQLite connection and the filesystem handles for a single history store.
final class ClipboardDiskStorage {
  static let databaseName = "history.sqlite3"
  static let resetDirectoryName = ".reset"
  fileprivate static let pendingResetName = ".pending"
  fileprivate static let committedResetName = ".committed"
  private static let preparedResetName = ".prepared"
  fileprivate static let preparedTemporaryName = ".prepared.tmp"
  private static let originalPrefix = "original-"
  private static let storeFiles = [
    "\(databaseName)-journal", "\(databaseName)-wal", "\(databaseName)-shm", databaseName,
  ]
  private static let applicationID = 0x4450_4342
  private static let supportedVersions = 1...5
  private static let mebibyte = 1024 * 1024
  private static let databaseLimit =
    ClipboardHistoryRepository.diskLimitMiBRange.upperBound * mebibyte
  private static let journalLimit = 1280 * mebibyte
  private static let schemaV1 = """
    CREATE TABLE clipboard_entry (
      id TEXT PRIMARY KEY NOT NULL,
      body BLOB UNIQUE NOT NULL CHECK(length(body) BETWEEN 1 AND 65536),
      copied_at REAL NOT NULL,
      source TEXT CHECK(source IS NULL OR length(source) BETWEEN 1 AND 255),
      pinned INTEGER NOT NULL CHECK(pinned IN (0, 1))
    ) STRICT
    """
  private static let schemaV2 = """
    CREATE TABLE clipboard_entry (
      id TEXT PRIMARY KEY NOT NULL,
      kind TEXT NOT NULL CHECK(kind IN ('text', 'image')),
      content_hash TEXT UNIQUE NOT NULL CHECK(length(content_hash) = 64),
      body BLOB NOT NULL CHECK(length(body) BETWEEN 1 AND 10485760),
      pixel_width INTEGER NOT NULL CHECK(pixel_width >= 0 AND pixel_width <= 16384),
      pixel_height INTEGER NOT NULL CHECK(pixel_height >= 0 AND pixel_height <= 16384),
      copied_at REAL NOT NULL,
      source TEXT CHECK(source IS NULL OR length(source) BETWEEN 1 AND 255),
      pinned INTEGER NOT NULL CHECK(pinned IN (0, 1))
    ) STRICT
    """
  private static let schemaV2MigrationStaging = schemaV2.replacingOccurrences(
    of: "CREATE TABLE clipboard_entry (", with: "CREATE TABLE clipboard_entry_v2 (")
  private static let schemaV2Renamed = schemaV2.replacingOccurrences(
    of: "CREATE TABLE clipboard_entry (", with: "CREATE TABLE \"clipboard_entry\" (")
  private static let schemaAnnotation = """
    CREATE TABLE clipboard_annotation (
      id TEXT PRIMARY KEY NOT NULL REFERENCES clipboard_entry(id) ON DELETE CASCADE,
      metadata BLOB NOT NULL CHECK(length(metadata) BETWEEN 1 AND \(ClipboardAnnotation.maximumEncodedBytes))
    ) STRICT, WITHOUT ROWID
    """

  private let directory: ClipboardPrivateDirectory
  private let connection: ClipboardSQLiteConnection
  private let file: stat
  private var dataVersion: Int?
  private var pageLimit = 0
  private var pageIndex: ClipboardPageIndex?
  // v2/v3 have no annotations. v4/v5 add the annotation table on its first saved edit.
  private var hasAnnotationTable = false
  private(set) var isPermanent = false

  convenience init(
    directory url: URL, limitMiB: Int = ClipboardHistoryRepository.defaultDiskLimitMiB
  ) throws {
    let directory = try ClipboardPrivateDirectory(url: url, create: true)
    try Self.recoverReset(in: directory)
    try self.init(directory: directory, limitMiB: limitMiB)
  }

  private init(
    directory: ClipboardPrivateDirectory, expected: stat? = nil,
    limitMiB: Int = ClipboardHistoryRepository.defaultDiskLimitMiB
  ) throws {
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
    try connection.execute("PRAGMA foreign_keys = ON")
    if isNew {
      try connection.transaction {
        try connection.execute("PRAGMA application_id = \(Self.applicationID)")
        try connection.execute("PRAGMA user_version = 2")
        try connection.execute(Self.schemaV2)
      }
    }
    let schemaVersion = try validateSchema()
    isPermanent = schemaVersion == 3 || schemaVersion == 5
    hasAnnotationTable = schemaVersion >= 4
    guard try connection.string("PRAGMA journal_mode = DELETE") == "delete",
      try connection.string("PRAGMA quick_check(1)") == "ok"
    else { throw ClipboardHistoryError.storageUnavailable }
    try connection.execute("PRAGMA synchronous = FULL")
    try connection.execute("PRAGMA secure_delete = ON")
    if schemaVersion == 1 {
      try migrateV1ToV2()
      guard try validateSchema() == 2 else { throw ClipboardHistoryError.unsupportedSchema }
    }
    try configurePageLimit(limitMiB)
    try validateFiles()
  }

  func setLimitMiB(_ limitMiB: Int) throws {
    try validateFiles()
    try validateDataVersion()
    try configurePageLimit(limitMiB)
  }

  private func configurePageLimit(_ limitMiB: Int) throws {
    guard ClipboardHistoryRepository.diskLimitMiBRange.contains(limitMiB) else {
      throw ClipboardHistoryError.capacityExceeded
    }
    let pageSize = try connection.integer("PRAGMA page_size")
    let pages = try connection.integer("PRAGMA page_count")
    guard pageSize >= 512, pageSize <= 65_536 else { throw ClipboardHistoryError.unsafeStorage }
    let limit = limitMiB * Self.mebibyte / pageSize
    // SQLite cannot reduce max_page_count below the physical size. Reusable pages
    // count against neither live usage nor admission, so deletion can unblock a retry.
    let physicalLimit = max(pages, limit)
    guard try connection.integer("PRAGMA max_page_count = \(physicalLimit)") == physicalLimit else {
      throw ClipboardHistoryError.unsafeStorage
    }
    pageLimit = limit
  }

  private func livePages() throws -> Int {
    try connection.integer("PRAGMA page_count") - connection.integer("PRAGMA freelist_count")
  }

  func usage() throws -> ClipboardDiskUsage {
    try verifyStore()
    let pageSize = try connection.integer("PRAGMA page_size")
    let freePages = try connection.integer("PRAGMA freelist_count")
    guard let current = try directory.file(Self.databaseName),
      ClipboardPrivateDirectory.sameFile(current, file), freePages >= 0,
      pageSize > 0, freePages <= Int(current.st_size) / pageSize
    else {
      throw ClipboardHistoryError.unsafeStorage
    }
    try validateDataVersion()
    return ClipboardDiskUsage(
      fileBytes: Int(current.st_size),
      allocatedBytes: Int(current.st_blocks) * 512, reusableBytes: freePages * pageSize,
      fileURL: directory.canonicalURL.appendingPathComponent(Self.databaseName))
  }

  func readEntries() throws -> [ClipboardEntry] {
    try validateFiles()
    var entries: [ClipboardEntry] = []
    var textBytes = 0
    var imageBytes = 0
    var regularCount = 0
    var regularImageCount = 0
    var pinnedCount = 0
    let rowLimit =
      isPermanent
      ? ClipboardHistoryRepository.libraryEntries + 1
      : ClipboardHistoryRepository.maximumRegularEntries
        + ClipboardHistoryRepository.maximumPinnedEntries + 1
    let imageLimit =
      isPermanent
      ? ClipboardHistoryRepository.libraryImageBytes
      : ClipboardHistoryRepository.maximumTotalImageBytes
    let textLimit =
      isPermanent
      ? ClipboardHistoryRepository.libraryTextBytes : ClipboardHistoryRepository.maximumTextBytes
    let version = try connection.integer("PRAGMA data_version")
    if hasAnnotationTable {
      let orphans = try connection.integer(
        """
        SELECT EXISTS (
          SELECT 1 FROM clipboard_annotation
          WHERE NOT EXISTS (SELECT 1 FROM clipboard_entry WHERE id = clipboard_annotation.id)
        )
        """)
      guard orphans == 0 else { throw ClipboardHistoryError.storageUnavailable }
    }
    let annotationColumn = hasAnnotationTable ? "annotation.metadata" : "NULL"
    let annotationJoin =
      hasAnnotationTable
      ? "LEFT JOIN clipboard_annotation AS annotation USING (id)" : ""
    let decoder = JSONDecoder()
    try connection.statement(
      """
      SELECT clipboard_entry.rowid, id, kind, content_hash, length(body),
             CASE WHEN kind = 'text' THEN body END,
             pixel_width, pixel_height, copied_at, source, pinned, \(annotationColumn)
      FROM clipboard_entry \(annotationJoin) LIMIT \(rowLimit)
      """
    ) { query in
      while let row = try query.next() {
        try Task.checkCancellation()
        guard let rowID = row.integer(at: 0), let rawID = row.text(at: 1),
          let id = UUID(uuidString: rawID), rawID == id.uuidString,
          let rawKind = row.text(at: 2), let kind = ClipboardEntryKind(rawValue: rawKind),
          let contentHash = row.text(at: 3), contentHash.utf8.count == 64,
          contentHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
          let bytes = row.integer(at: 4), bytes > 0,
          let pixelWidth = row.integer(at: 6), let pixelHeight = row.integer(at: 7),
          let timestamp = row.real(at: 8), timestamp.isFinite,
          let pinned = row.integer(at: 10), pinned == 0 || pinned == 1
        else { throw ClipboardHistoryError.storageUnavailable }
        let source = row.text(at: 9)
        if !row.isNull(at: 9)
          && (source == nil || ClipboardHistoryRepository.validBundleID(source) != source)
        {
          throw ClipboardHistoryError.storageUnavailable
        }

        let isPinned = pinned == 1
        let text: String
        switch kind {
        case .text:
          guard pixelWidth == 0, pixelHeight == 0,
            let body = row.data(at: 5, maximum: ClipboardCapturePolicy.maximumTextBytes),
            body.count == bytes
          else { throw ClipboardHistoryError.storageUnavailable }
          text = String(decoding: body, as: UTF8.self)
          // Historical text is validated as data, independently of the current capture scanner.
          guard text.utf8.elementsEqual(body),
            ClipboardEntry.contentHashHex(forText: text) == contentHash
          else { throw ClipboardHistoryError.storageUnavailable }
          textBytes += bytes
        case .image:
          guard (24...ClipboardCapturePolicy.maximumImageBytes).contains(bytes),
            let header = try connection.imageHeader(rowID: rowID, size: bytes),
            ClipboardCapturePolicy.permitsImage(
              pngData: header, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
          else { throw ClipboardHistoryError.storageUnavailable }
          text = ""
          imageBytes += bytes
        }
        let annotation: ClipboardAnnotation
        if !row.isNull(at: 11) {
          guard let data = row.data(at: 11, maximum: ClipboardAnnotation.maximumEncodedBytes),
            let stored = try? decoder.decode(ClipboardAnnotation.self, from: data),
            stored != ClipboardAnnotation(),
            (try? stored.validatedStructure(for: kind)) == stored
          else { throw ClipboardHistoryError.storageUnavailable }
          annotation = stored
        } else {
          annotation = .init()
        }
        let entry = ClipboardEntry(
          id: id, kind: kind, text: text, image: nil,
          copiedAt: Date(timeIntervalSinceReferenceDate: timestamp), sourceBundleID: source,
          isPinned: isPinned, isPersisted: true, contentBytes: bytes,
          imageWidth: pixelWidth, imageHeight: pixelHeight, contentHashHex: contentHash,
          annotation: annotation)
        if isPinned {
          pinnedCount += 1
        } else {
          regularCount += 1
          if kind == .image {
            regularImageCount += 1
          }
        }
        guard textBytes <= textLimit,
          imageBytes <= imageLimit,
          pinnedCount <= ClipboardHistoryRepository.maximumPinnedEntries,
          entries.count < rowLimit - 1,
          isPermanent || regularCount <= ClipboardHistoryRepository.maximumRegularEntries,
          isPermanent || regularImageCount <= ClipboardHistoryRepository.maximumImageEntries
        else { throw ClipboardHistoryError.storageUnavailable }
        entries.append(entry)
      }
    }
    guard Set(entries.map(\.id)).count == entries.count,
      Set(entries.map(\.contentHashHex)).count == entries.count,
      try connection.integer("PRAGMA data_version") == version
    else {
      throw ClipboardHistoryError.storageUnavailable
    }
    dataVersion = version
    return entries
  }

  func image(for entry: ClipboardEntry) throws -> ClipboardImage {
    try validateFiles()
    try validateDataVersion()
    let image = try connection.statement("SELECT body FROM clipboard_entry WHERE id = ?") { query in
      try query.bind(entry.id.uuidString, at: 1)
      guard
        let body = try query.next()?.data(at: 0, maximum: ClipboardCapturePolicy.maximumImageBytes),
        body.count == entry.contentBytes,
        ClipboardCapturePolicy.permitsImage(
          pngData: body, pixelWidth: entry.imageWidth, pixelHeight: entry.imageHeight),
        ClipboardEntry.contentHashHex(forImageData: body) == entry.contentHashHex
      else { throw ClipboardHistoryError.storageUnavailable }
      return ClipboardImage(
        pngData: body, pixelWidth: entry.imageWidth, pixelHeight: entry.imageHeight)
    }
    try validateDataVersion()
    return image
  }

  func startPaging(_ entries: [ClipboardEntry]) throws {
    let index = try ClipboardPageIndex(connection: connection)
    try connection.transaction {
      try validateDataVersion()
      try index.write(removals: [], updates: entries)
    }
    index.publish(removals: [], updates: entries)
    pageIndex = index
  }

  func page(offset: Int, limit: Int, filter: ClipboardPageFilter) throws -> (
    entries: [ClipboardEntry], total: Int
  ) {
    try validateFiles()
    try validateDataVersion()
    guard let pageIndex else { throw ClipboardHistoryError.storageUnavailable }
    let result = try pageIndex.page(offset: offset, limit: limit, filter: filter)
    try Task.checkCancellation()
    try validateDataVersion()
    return result
  }

  func apply(from previous: [ClipboardEntry], to next: [ClipboardEntry], permanent: Bool = false)
    throws
  {
    func saved(_ rows: [ClipboardEntry]) -> [ClipboardEntry] {
      rows.map {
        var entry = $0
        entry.isPersisted = true
        return entry
      }
    }
    try applyHistory(from: saved(previous), to: saved(next), permanent: permanent)
  }

  func applyHistory(
    from previous: [ClipboardEntry], to next: [ClipboardEntry], permanent: Bool = false,
    replacingSavedRows: Bool = false
  ) throws {
    let previousByID = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
    let nextByID = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0) })
    let removals = previous.filter { nextByID[$0.id] == nil }
    let updates = next.filter { previousByID[$0.id] != $0.withoutPersistedImage() }
    let diskRemovals = previous.filter {
      $0.isPersisted && (replacingSavedRows || nextByID[$0.id]?.isPersisted != true)
    }
    let diskUpdates = (replacingSavedRows ? next : updates).filter(\.isPersisted)
    let inserts = diskUpdates.filter {
      replacingSavedRows || previousByID[$0.id]?.isPersisted != true
    }
    let annotationUpdates = diskUpdates.filter {
      let prior: ClipboardAnnotation =
        if !replacingSavedRows, let previous = previousByID[$0.id], previous.isPersisted {
          previous.annotation
        } else { .init() }
      return prior != $0.annotation
    }
    let needsAnnotationTable =
      (hasAnnotationTable || !annotationUpdates.isEmpty)
      && next.contains { $0.isPersisted && $0.annotation != ClipboardAnnotation() }
    try validateFiles()
    guard replacingSavedRows || permanent != isPermanent || !removals.isEmpty || !updates.isEmpty
    else {
      try validateDataVersion()
      return
    }

    try connection.transaction {
      try validateDataVersion()
      let before = try livePages()
      if needsAnnotationTable && !hasAnnotationTable {
        try connection.execute(Self.schemaAnnotation)
      } else if hasAnnotationTable && !needsAnnotationTable {
        try connection.execute("DROP TABLE clipboard_annotation")
      }
      if isPermanent != permanent || hasAnnotationTable != needsAnnotationTable {
        let version = (needsAnnotationTable ? 4 : 2) + (permanent ? 1 : 0)
        try connection.execute("PRAGMA user_version = \(version)")
      }
      try connection.statement("DELETE FROM clipboard_entry WHERE id = ?") { query in
        for entry in diskRemovals {
          try query.bind(entry.id.uuidString, at: 1)
          try query.runAndReset()
        }
      }
      if !replacingSavedRows {
        try writeMetadata(diskUpdates.filter { previousByID[$0.id]?.isPersisted == true })
      }
      try writeNew(inserts)
      if needsAnnotationTable && !annotationUpdates.isEmpty {
        try writeAnnotations(annotationUpdates)
      }
      let after = try livePages()
      if after > pageLimit && (!inserts.isEmpty || after > before) {
        throw ClipboardHistoryError.capacityExceeded
      }
      try pageIndex?.write(removals: removals, updates: updates)
      try validateFiles()
    }
    isPermanent = permanent
    hasAnnotationTable = needsAnnotationTable
    pageIndex?.publish(removals: removals, updates: updates)
  }

  private func writeAnnotations(_ entries: [ClipboardEntry]) throws {
    let encoder = JSONEncoder()
    let empty = ClipboardAnnotation()
    try connection.statement("DELETE FROM clipboard_annotation WHERE id = ?") { query in
      for entry in entries where entry.annotation == empty {
        try Task.checkCancellation()
        try query.bind(entry.id.uuidString, at: 1)
        try query.runAndReset()
      }
    }
    try connection.statement(
      "INSERT OR REPLACE INTO clipboard_annotation (id, metadata) VALUES (?, ?)"
    ) { query in
      for entry in entries where entry.annotation != empty {
        try Task.checkCancellation()
        try query.bind(entry.id.uuidString, at: 1)
        try query.bind(encoder.encode(entry.annotation), at: 2)
        try query.runAndReset()
      }
    }
  }

  private func writeMetadata(_ entries: [ClipboardEntry]) throws {
    try connection.statement(
      "UPDATE clipboard_entry SET copied_at = ?, source = ?, pinned = ? WHERE id = ?"
    ) { query in
      for entry in entries {
        try query.bind(entry.copiedAt.timeIntervalSinceReferenceDate, at: 1)
        try query.bind(entry.sourceBundleID, at: 2)
        try query.bind(Int32(entry.isPinned ? 1 : 0), at: 3)
        try query.bind(entry.id.uuidString, at: 4)
        try query.runAndReset()
      }
    }
  }

  private func writeNew(_ entries: [ClipboardEntry]) throws {
    try connection.statement(
      """
      INSERT INTO clipboard_entry (
        id, kind, content_hash, body, pixel_width, pixel_height, copied_at, source, pinned
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      """
    ) { query in
      for entry in entries {
        try Task.checkCancellation()
        let body: Data
        switch entry.kind {
        case .text:
          body = Data(entry.text.utf8)
        case .image:
          guard let image = entry.image else { throw ClipboardHistoryError.storageUnavailable }
          body = image.pngData
        }
        try query.bind(entry.id.uuidString, at: 1)
        try query.bind(entry.kind.rawValue, at: 2)
        try query.bind(entry.contentHashHex, at: 3)
        try query.bind(body, at: 4)
        try query.bind(Int32(entry.imageWidth), at: 5)
        try query.bind(Int32(entry.imageHeight), at: 6)
        try query.bind(entry.copiedAt.timeIntervalSinceReferenceDate, at: 7)
        try query.bind(entry.sourceBundleID, at: 8)
        try query.bind(Int32(entry.isPinned ? 1 : 0), at: 9)
        try query.runAndReset()
      }
    }
  }

  private func validateDataVersion() throws {
    guard let dataVersion, try connection.integer("PRAGMA data_version") == dataVersion else {
      throw ClipboardHistoryError.storageUnavailable
    }
  }

  func verifyStore() throws {
    try validateFiles()
    try validateDataVersion()
  }

  static func reset(directory url: URL) throws -> ClipboardDiskStorage {
    let directory = try ClipboardPrivateDirectory(url: url, create: true)
    try recoverReset(in: directory)
    let originals = try existingFiles(in: directory)
    let staging = try directory.createResetDirectory()

    let replacement: ClipboardDiskStorage
    do {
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

      for (name, status) in originals {
        try directory.moveFile(name, expected: status, to: staging, as: "\(originalPrefix)\(name)")
      }
      try Task.checkCancellation()
      try staging.moveFile(databaseName, expected: preparedFile, to: directory, as: databaseName)
      // Reopen at the live path so SQLite will place its rollback journal alongside the store.
      let opened = try ClipboardDiskStorage(directory: directory, expected: preparedFile)
      guard try opened.readEntries().isEmpty else {
        throw ClipboardHistoryError.storageUnavailable
      }
      try Task.checkCancellation()
      try staging.markResetCommitted()
      replacement = opened
    } catch {
      // Keep the pending marker if rollback cannot complete so the next open can retry.
      try? Self.rollbackPendingReset(in: directory, staging: staging)
      throw error
    }

    // The marker rename commits the reset. A later open can finish interrupted cleanup.
    try? Self.finalizeCommittedReset(in: directory, staging: staging)
    return replacement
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
      try finalizeCommittedReset(in: directory, staging: staging)
    case .pending:
      try rollbackPendingReset(in: directory, staging: staging)
    case .unmarked:
      // Directory creation and removal can be interrupted with only the lock present.
      try removeResetDirectory(in: directory, staging: staging)
    }
  }

  private static func resetPhase(in staging: ClipboardPrivateDirectory) throws -> ResetPhase {
    let names = Set(try staging.names())
    let hasPending = names.contains(pendingResetName)
    let hasCommitted = names.contains(committedResetName)
    guard !(hasPending && hasCommitted) else { throw ClipboardHistoryError.unsafeStorage }
    if hasPending {
      try staging.validateEmptyDirectory(pendingResetName)
      guard
        names.allSatisfy({
          $0 == ".lock" || $0 == pendingResetName || $0 == preparedResetName
            || $0 == preparedTemporaryName || $0 == databaseName
            || $0 == "\(databaseName)-journal"
            || isOriginalName($0)
        })
      else { throw ClipboardHistoryError.unsafeStorage }
      return .pending
    }
    if hasCommitted {
      try staging.validateEmptyDirectory(committedResetName)
      guard
        names.allSatisfy({
          $0 == ".lock" || $0 == committedResetName || $0 == preparedResetName
            || $0 == preparedTemporaryName || isOriginalName($0)
        })
      else { throw ClipboardHistoryError.unsafeStorage }
      return .committed
    }
    guard names == [".lock"] else { throw ClipboardHistoryError.unsafeStorage }
    return .unmarked
  }

  private static func isOriginalName(_ name: String) -> Bool {
    guard name.hasPrefix(originalPrefix) else { return false }
    return storeFiles.contains(String(name.dropFirst(originalPrefix.count)))
  }

  private static func rollbackPendingReset(
    in directory: ClipboardPrivateDirectory, staging: ClipboardPrivateDirectory
  ) throws {
    guard try resetPhase(in: staging) == .pending else {
      throw ClipboardHistoryError.unsafeStorage
    }
    let stagedOriginals = try originalFiles(in: staging)
    let prepared = try preparedIdentity(in: staging)
    let preparedTemporary = try staging.file(preparedTemporaryName)
    let stagedDatabase = try staging.file(databaseName)
    let journalName = "\(databaseName)-journal"
    let stagedJournal = try staging.file(journalName)
    try validateAuxiliaryFiles(in: staging, allowJournal: prepared == nil)

    if let prepared {
      if let stagedDatabase, !ClipboardPrivateDirectory.sameFile(stagedDatabase, prepared) {
        throw ClipboardHistoryError.unsafeStorage
      }
    } else {
      guard stagedOriginals.isEmpty else { throw ClipboardHistoryError.unsafeStorage }
      if let stagedDatabase, stagedDatabase.st_size > 0 {
        // A complete, empty replacement may exist before its identity marker is written.
        // Preserve atypical files, including a nonempty database with a journal.
        guard stagedJournal == nil else { throw ClipboardHistoryError.unsafeStorage }
        let storage = try ClipboardDiskStorage(directory: staging, expected: stagedDatabase)
        guard try storage.readEntries().isEmpty else { throw ClipboardHistoryError.unsafeStorage }
      }
    }

    let live = try directory.file(databaseName)
    let installed =
      if let live, let prepared {
        ClipboardPrivateDirectory.sameFile(live, prepared)
      } else {
        false
      }
    for (name, _) in stagedOriginals where name != databaseName || !installed {
      guard try directory.file(name) == nil else { throw ClipboardHistoryError.unsafeStorage }
    }
    if let live, installed {
      try validateAuxiliaryFiles(in: directory, allowJournal: false)
      try directory.removeFile(databaseName, expected: live)
    }
    for (name, status) in stagedOriginals.reversed() {
      try staging.moveFile("\(originalPrefix)\(name)", expected: status, to: directory, as: name)
    }
    if let stagedJournal {
      try staging.removeFile(journalName, expected: stagedJournal)
    }
    if let stagedDatabase {
      try staging.removeFile(databaseName, expected: stagedDatabase)
    }
    if let preparedTemporary {
      try staging.removeFile(preparedTemporaryName, expected: preparedTemporary)
    }
    if let status = try staging.file(preparedResetName) {
      try staging.removeFile(preparedResetName, expected: status)
    }
    try staging.removeDirectory(pendingResetName)
    try removeResetDirectory(in: directory, staging: staging)
  }

  private static func finalizeCommittedReset(
    in directory: ClipboardPrivateDirectory, staging: ClipboardPrivateDirectory
  ) throws {
    guard try resetPhase(in: staging) == .committed else {
      throw ClipboardHistoryError.unsafeStorage
    }
    let originals = try originalFiles(in: staging)
    let preparedTemporary = try staging.file(preparedTemporaryName)
    guard let live = try directory.file(databaseName) else {
      throw ClipboardHistoryError.storageUnavailable
    }
    if let prepared = try preparedIdentity(in: staging) {
      guard ClipboardPrivateDirectory.sameFile(live, prepared) else {
        throw ClipboardHistoryError.unsafeStorage
      }
    } else if !originals.isEmpty {
      throw ClipboardHistoryError.unsafeStorage
    }
    let storage = try ClipboardDiskStorage(directory: directory, expected: live)
    _ = try storage.readEntries()

    for (name, status) in originals {
      try staging.removeFile("\(originalPrefix)\(name)", expected: status)
    }
    if let preparedTemporary {
      try staging.removeFile(preparedTemporaryName, expected: preparedTemporary)
    }
    if let status = try staging.file(preparedResetName) {
      try staging.removeFile(preparedResetName, expected: status)
    }
    try staging.removeDirectory(committedResetName)
    try removeResetDirectory(in: directory, staging: staging)
  }

  private static func removeResetDirectory(
    in directory: ClipboardPrivateDirectory, staging: ClipboardPrivateDirectory
  ) throws {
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
      let device = dev_t(fields[0]), let inode = ino_t(fields[1].dropLast())
    else { return nil }
    var result = stat()
    result.st_dev = device
    result.st_ino = inode
    return result
  }

  private static func identityData(_ value: stat) -> Data {
    Data("\(value.st_dev):\(value.st_ino)\n".utf8)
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
    let userVersion = bigEndianInteger(at: 60)
    guard supportedVersions.contains(userVersion), bigEndianInteger(at: 68) == applicationID else {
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

  @discardableResult
  private func validateSchema() throws -> Int {
    guard try connection.integer("PRAGMA application_id") == Self.applicationID else {
      throw ClipboardHistoryError.unsupportedSchema
    }
    let userVersion = try connection.integer("PRAGMA user_version")
    guard Self.supportedVersions.contains(userVersion) else {
      throw ClipboardHistoryError.unsupportedSchema
    }
    let query = "SELECT sql FROM sqlite_master WHERE name NOT GLOB 'sqlite_*' ORDER BY name DESC"
    try connection.statement(query) { statement in
      guard let sql = try statement.next()?.text(at: 0) else {
        throw ClipboardHistoryError.unsupportedSchema
      }
      switch userVersion {
      case 1:
        guard sql == Self.schemaV1 else { throw ClipboardHistoryError.unsupportedSchema }
      case 2...5:
        guard sql == Self.schemaV2 || sql == Self.schemaV2Renamed else {
          throw ClipboardHistoryError.unsupportedSchema
        }
      default:
        throw ClipboardHistoryError.unsupportedSchema
      }
      if userVersion >= 4 {
        guard try statement.next()?.text(at: 0) == Self.schemaAnnotation else {
          throw ClipboardHistoryError.unsupportedSchema
        }
      }
      guard try statement.next() == nil else { throw ClipboardHistoryError.unsupportedSchema }
    }
    return userVersion
  }

  private func migrateV1ToV2() throws {
    try connection.transaction {
      let migrated = try readV1Entries()
      try connection.execute(Self.schemaV2MigrationStaging)
      try connection.statement(
        """
        INSERT INTO clipboard_entry_v2 (
          id, kind, content_hash, body, pixel_width, pixel_height, copied_at, source, pinned
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
      ) { query in
        for entry in migrated {
          try query.bind(entry.id.uuidString, at: 1)
          try query.bind(ClipboardEntryKind.text.rawValue, at: 2)
          try query.bind(entry.contentHashHex, at: 3)
          try query.bind(Data(entry.text.utf8), at: 4)
          try query.bind(Int32(0), at: 5)
          try query.bind(Int32(0), at: 6)
          try query.bind(entry.copiedAt.timeIntervalSinceReferenceDate, at: 7)
          try query.bind(entry.sourceBundleID, at: 8)
          try query.bind(Int32(entry.isPinned ? 1 : 0), at: 9)
          try query.runAndReset()
        }
      }
      try connection.execute("DROP TABLE clipboard_entry")
      try connection.execute("ALTER TABLE clipboard_entry_v2 RENAME TO clipboard_entry")
      try connection.execute("PRAGMA user_version = 2")
      try validateFiles()
    }
  }

  private func readV1Entries() throws -> [ClipboardEntry] {
    var entries: [ClipboardEntry] = []
    var bytes = 0
    var regularCount = 0
    var pinnedCount = 0
    let rowLimit =
      ClipboardHistoryRepository.maximumRegularEntries
      + ClipboardHistoryRepository.maximumPinnedEntries + 1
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
        guard !body.isEmpty, text.utf8.elementsEqual(body) else {
          throw ClipboardHistoryError.storageUnavailable
        }
        let source = row.text(at: 3)
        if !row.isNull(at: 3)
          && (source == nil || ClipboardHistoryRepository.validBundleID(source) != source)
        {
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
            id: id, kind: .text, text: text, image: nil,
            copiedAt: Date(timeIntervalSinceReferenceDate: timestamp),
            sourceBundleID: source, isPinned: pinned == 1, isPersisted: true))
      }
    }
    guard Set(entries.map(\.id)).count == entries.count,
      Set(entries.map(\.contentHashHex)).count == entries.count
    else {
      throw ClipboardHistoryError.storageUnavailable
    }
    return entries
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
    // close alone leaves flock held while a concurrent child still has a pre-exec
    // reference to this open file description. End ownership before releasing the fd.
    _ = flock(lock, LOCK_UN)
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
      url: canonicalURL.appendingPathComponent(
        ClipboardDiskStorage.resetDirectoryName, isDirectory: true),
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

  func names() throws -> [String] {
    try validateIdentity()
    return try FileManager.default.contentsOfDirectory(
      at: canonicalURL, includingPropertiesForKeys: nil, options: []
    )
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

  func validateEmptyDirectory(_ name: String) throws {
    try validateIdentity()
    guard let status = try directoryEntry(name),
      Self.isPrivate(status, kind: S_IFDIR, mode: 0o700),
      try FileManager.default.contentsOfDirectory(
        atPath: canonicalURL.appendingPathComponent(name).path
      ).isEmpty
    else { throw ClipboardHistoryError.unsafeStorage }
  }

  func markResetCommitted() throws {
    try validateEmptyDirectory(ClipboardDiskStorage.pendingResetName)
    guard try directoryEntry(ClipboardDiskStorage.committedResetName) == nil
    else { throw ClipboardHistoryError.unsafeStorage }
    guard
      renameatx_np(
        descriptor, ClipboardDiskStorage.pendingResetName,
        descriptor, ClipboardDiskStorage.committedResetName,
        UInt32(RENAME_EXCL)) == 0
    else { throw ClipboardHistoryError.storageUnavailable }
    // The marker is already committed for process restart, even if flushing it fails.
    _ = fsync(descriptor)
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
          let count = Darwin.write(
            fd, bytes.baseAddress!.advanced(by: written), bytes.count - written)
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

  static func sameFile(_ first: stat, _ second: stat) -> Bool {
    first.st_dev == second.st_dev && first.st_ino == second.st_ino
  }
}

final class ClipboardSQLiteConnection {
  let database: OpaquePointer

  init(path: String) throws {
    var opened: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
    let result = sqlite3_open_v2(path, &opened, flags, nil)
    guard result == SQLITE_OK, let opened else {
      if let opened { sqlite3_close(opened) }
      throw ClipboardHistoryError.storageUnavailable
    }
    database = opened
    sqlite3_limit(
      database, SQLITE_LIMIT_LENGTH, Int32(ClipboardCapturePolicy.maximumImageBytes + 64 * 1024))
  }

  deinit { sqlite3_close(database) }

  func imageHeader(rowID: Int, size: Int) throws -> Data? {
    var blob: OpaquePointer?
    try Self.check(
      sqlite3_blob_open(database, "main", "clipboard_entry", "body", Int64(rowID), 0, &blob))
    guard let blob else { throw ClipboardHistoryError.storageUnavailable }
    defer { sqlite3_blob_close(blob) }
    guard sqlite3_blob_bytes(blob) == size else { return nil }
    var header = Data(count: 24)
    try header.withUnsafeMutableBytes { bytes in
      try Self.check(sqlite3_blob_read(blob, bytes.baseAddress, Int32(bytes.count), 0))
    }
    return header
  }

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

  static func check(_ result: Int32, expected: Int32 = SQLITE_OK) throws {
    if result == SQLITE_FULL { throw ClipboardHistoryError.capacityExceeded }
    if result == SQLITE_INTERRUPT, Task.isCancelled { throw CancellationError() }
    guard result == expected else { throw ClipboardHistoryError.storageUnavailable }
  }
}

struct ClipboardSQLiteStatement {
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
          pointer, index, $0, Int32(text.utf8.count),
          unsafeBitCast(-1, to: sqlite3_destructor_type.self))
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

  func bind(_ number: Int, at index: Int32) throws {
    try ClipboardSQLiteConnection.check(sqlite3_bind_int64(pointer, index, Int64(number)))
  }
}
