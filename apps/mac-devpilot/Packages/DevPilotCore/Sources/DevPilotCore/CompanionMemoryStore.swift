import Darwin
import Foundation
import SQLite3

/// Errors deliberately contain no SQL text, memory content, or filesystem paths.
public enum CompanionStorageError: Error, Sendable, Equatable {
  case closed
  case invalidInput
  case unsafeFilesystem
  case storeInUse
  case unsupportedSchemaVersion(Int)
  case corruptStore
  case sqlite(Int32)
  /// Logical deletion committed; callers must surface this and retry physical cleanup.
  case physicalErasureDeferred(CompanionMemoryStore.ForgetStatus)
}

/// The host's sole SQLite owner. Construct only after companion opt-in; initialization performs I/O.
/// No network, model, external profile, Markdown, or background task is started here.
public actor CompanionMemoryStore {
  /// This build creates v1 only, but understands the optional v2/v3 deletion contracts.
  public nonisolated static let supportedSchemaVersion = 3

  public struct Record: Sendable, Equatable {
    public let id: String
    public let text: String
    public let summary: String
    public let privacyTier: String
    public let createdAt: Date
  }

  public enum ForgetStatus: Sendable, Equatable {
    case complete
    case checkpointDeferred
    case maintenanceDeferred
  }

  public struct ForgetReceipt: Sendable, Equatable {
    public let deletedCount: Int
    public let status: ForgetStatus
    public let logFrames: Int32
    public let checkpointedFrames: Int32
    /// Markdown, snapshots, and prompt working memory have separate owners; never claim their erasure.
    public let externalArtifactsPurged: Bool
  }

  public struct Diagnostics: Sendable, Equatable {
    public let schemaVersion: Int
    public let itemCount: Int
    public let ftsSecureDeleteEnabled: Bool
    public let sqliteVersion: String
  }

  private var connection: CompanionMemoryConnection?

  public init(url: URL) throws {
    connection = try CompanionMemoryConnection(url: url)
  }

  /// Explicit user memories are local-only (L0). Reject oversized input instead of silently truncating it.
  public func remember(_ text: String, now: Date) throws -> String {
    try remember(text, now: now, sourceTurnID: nil)
  }

  /// Optional provenance must reference an existing host-owned turn; foreign keys enforce this atomically.
  public func remember(_ text: String, now: Date, sourceTurnID: String?) throws -> String {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      text.utf8.count <= 4096, !text.contains("\0"), now.timeIntervalSince1970.isFinite,
      abs(now.timeIntervalSince1970) < 253_402_300_800,
      sourceTurnID.map({ !$0.isEmpty && $0.utf8.count <= 128 && !$0.contains("\0") }) ?? true
    else { throw CompanionStorageError.invalidInput }
    let db = try requireConnection()
    let timestamp = Int64(now.timeIntervalSince1970)
    let digest = CompanionMemorySHA256.hex(Array(text.utf8))
    let tokens = Self.tokens(text).joined(separator: " ")
    guard tokens.utf8.count <= 8192 else { throw CompanionStorageError.invalidInput }
    return try db.transaction {
      // Exact byte equality disambiguates even a hypothetical digest collision.
      if let existing = try db.rows(
        "SELECT id FROM memory_items WHERE content_sha256=? AND content=? AND deleted_tombstone=0 AND archived=0 AND valid_to IS NULL LIMIT 1",
        [.text(digest), .text(text)]
      ).first?.first {
        if let sourceTurnID { try Self.link(existing, turn: sourceTurnID, at: timestamp, db: db) }
        return existing
      }
      let id = Self.uuidV7(now: now)
      let summary = Self.prefix(text, bytes: 240)
      try db.execute(
        """
        INSERT INTO memory_items
          (id,layer,content,summary_short,tokens_fts,privacy_tier,origin_raw,source_kind,trust_level,
           content_sha256,created_at,last_accessed_at,valid_from)
        VALUES (?,'semantic',?,?,?,'L0','userLiteral','user_explicit','user_explicit',?,?,?,?)
        """,
        [
          .text(id), .text(text), .text(summary), .text(tokens), .text(digest),
          .integer(timestamp), .integer(timestamp), .integer(timestamp),
        ]
      )
      try db.execute(
        "INSERT INTO memory_fts(id,tokens_fts) VALUES (?,?)", [.text(id), .text(tokens)])
      try db.execute(
        "INSERT INTO memory_fts_trigram(id,content_short) VALUES (?,?)",
        [.text(id), .text(summary)])
      if let sourceTurnID { try Self.link(id, turn: sourceTurnID, at: timestamp, db: db) }
      return id
    }
  }

  public func search(_ query: String, limit: Int) throws -> [String] {
    try searchRecords(query, limit: limit).map(\.text)
  }

  /// Literal query syntax: FTS operators supplied by the user never become executable MATCH syntax.
  /// Reads do not update access counters, keeping the retrieval path read-only and latency bounded.
  public func searchRecords(_ query: String, limit: Int) throws -> [Record] {
    guard query.utf8.count <= 1024, !query.contains("\0"), (0...100).contains(limit) else {
      throw CompanionStorageError.invalidInput
    }
    let db = try requireConnection()
    let words = Self.tokens(query)
    guard words.count <= 128 else { throw CompanionStorageError.invalidInput }
    guard limit > 0, !words.isEmpty else { return [] }
    let isHanQuery = query.unicodeScalars.allSatisfy {
      Self.isHan($0) || CharacterSet.whitespaces.contains($0)
    }
    let match =
      isHanQuery
      ? "\"" + words.joined(separator: " ") + "\""
      : words.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(
        separator: " AND ")
    let columns = "m.id,m.content,m.summary_short,m.privacy_tier,m.created_at"
    let active = "m.deleted_tombstone=0 AND m.archived=0 AND m.valid_to IS NULL"
    var rows = try db.rows(
      "SELECT \(columns) FROM memory_fts JOIN memory_items m ON m.id=memory_fts.id WHERE memory_fts MATCH ? AND \(active) ORDER BY bm25(memory_fts),m.created_at DESC,m.id LIMIT ?",
      [.text(match), .integer(Int64(limit))]
    )
    if rows.count < limit, query.count >= 3 {
      let literal = "\"" + query.replacingOccurrences(of: "\"", with: "\"\"") + "\""
      let extra = try db.rows(
        "SELECT \(columns) FROM memory_fts_trigram JOIN memory_items m ON m.id=memory_fts_trigram.id WHERE memory_fts_trigram MATCH ? AND \(active) ORDER BY bm25(memory_fts_trigram),m.created_at DESC,m.id LIMIT ?",
        [.text(literal), .integer(Int64(limit))]
      )
      var seen = Set(rows.map { $0[0] })
      for row in extra where seen.insert(row[0]).inserted && rows.count < limit { rows.append(row) }
    }
    return try rows.map(Self.record)
  }

  /// Explicit export only. Never silently truncate a backup to the UI's recent window.
  public func exportMemories() throws -> [String] {
    let db = try requireConnection()
    let rows = try db.rows(
      "SELECT content FROM memory_items WHERE deleted_tombstone=0 ORDER BY created_at,id")
    return rows.map { $0[0] }
  }

  public func record(id: String) throws -> Record? {
    try Self.validateID(id)
    return try requireConnection().rows(
      "SELECT id,content,summary_short,privacy_tier,created_at FROM memory_items WHERE id=? AND deleted_tombstone=0 AND archived=0 AND valid_to IS NULL",
      [.text(id)]
    ).first.map(Self.record)
  }

  /// Candidates only. The host still requires explicit sharing consent, relevance, and
  /// screening of the full record before projecting a short preference for the gateway.
  public func explicitPreferences() throws -> [Record] {
    try requireConnection().rows(
      """
      SELECT id,content,summary_short,privacy_tier,created_at FROM memory_items
      WHERE deleted_tombstone=0 AND archived=0 AND valid_to IS NULL
      AND origin_raw='userLiteral' AND source_kind='user_explicit' AND trust_level='user_explicit'
      AND privacy_tier='L0' ORDER BY created_at DESC,id DESC LIMIT 100
      """
    ).map(Self.record)
  }

  /// Newest active local memories for Settings and explicit review; never loads archived history.
  public func recent(limit: Int) throws -> [Record] {
    guard (0...100).contains(limit) else { throw CompanionStorageError.invalidInput }
    return try requireConnection().rows(
      """
      SELECT id,content,summary_short,privacy_tier,created_at FROM memory_items
      WHERE deleted_tombstone=0 AND archived=0 AND valid_to IS NULL
      ORDER BY created_at DESC,id DESC LIMIT ?
      """,
      [.integer(Int64(limit))]
    ).map(Self.record)
  }

  public func diagnostics() throws -> Diagnostics {
    let db = try requireConnection()
    return try Diagnostics(
      schemaVersion: db.schemaVersion, itemCount: db.scalarInt("SELECT count(*) FROM memory_items"),
      ftsSecureDeleteEnabled: db.secureFTS, sqliteVersion: String(cString: sqlite3_libversion())
    )
  }

  /// Success means checkpoint + VACUUM + a second checked checkpoint actually completed.
  /// Software erasure cannot remove APFS snapshots, SSD wear-leveling history, or external backups.
  public func forget(id: String) throws {
    let receipt = try forgetDetailed(id: id)
    if receipt.status != .complete {
      throw CompanionStorageError.physicalErasureDeferred(receipt.status)
    }
  }

  public func forgetAll() throws {
    let receipt = try forgetAllDetailed()
    if receipt.status != .complete {
      throw CompanionStorageError.physicalErasureDeferred(receipt.status)
    }
  }

  public func forgetDetailed(id: String) throws -> ForgetReceipt {
    try Self.validateID(id)
    return try erase(id: id)
  }

  public func forgetAllDetailed() throws -> ForgetReceipt { try erase(id: nil) }

  /// Retry after other read sessions release their WAL snapshots. Does not repeat logical deletion.
  public func retryPhysicalErasure() throws -> ForgetReceipt {
    let db = try requireConnection()
    return try db.finishErasure(deletedCount: 0)
  }

  public func close() {
    connection = nil  // The connection's nonisolated resource owner closes SQLite and descriptors.
  }

  private func requireConnection() throws -> CompanionMemoryConnection {
    guard let connection else { throw CompanionStorageError.closed }
    try connection.validateFiles()
    return connection
  }

  private func erase(id: String?) throws -> ForgetReceipt {
    let db = try requireConnection()
    try db.validateSchema()
    let tables = try db.tableNames()
    let deleted = try db.transaction {
      try db.execute(
        "CREATE TEMP TABLE IF NOT EXISTS companion_forget_targets(id TEXT PRIMARY KEY,digest TEXT NOT NULL) WITHOUT ROWID"
      )
      try db.execute("DELETE FROM companion_forget_targets")
      if let id {
        try db.execute(
          "INSERT INTO companion_forget_targets SELECT id,content_sha256 FROM memory_items WHERE id=?",
          [.text(id)])
      } else {
        try db.execute(
          "INSERT INTO companion_forget_targets SELECT id,content_sha256 FROM memory_items")
      }
      let count = try db.scalarInt("SELECT count(*) FROM companion_forget_targets")
      let targets = "SELECT id FROM companion_forget_targets"
      if id == nil {
        try db.execute("DELETE FROM turn_events")
        try db.execute("DELETE FROM reflection_proposals")
      } else {
        try db.execute(
          """
          UPDATE turn_events SET user_text='',assistant_text='',spoken_text_truncated=NULL,
            user_emotion=NULL,assistant_emotion=NULL,redacted_by_forget=1,reflected=1
          WHERE turn_id IN (SELECT turn_id FROM memory_item_sources WHERE memory_item_id IN (\(targets)))
          """
        )
        try db.execute("DELETE FROM reflection_proposals WHERE candidate_item_id IN (\(targets))")
      }
      if tables.contains("relations") {
        try db.execute(
          id == nil
            ? "DELETE FROM relations" : "DELETE FROM relations WHERE source_item_id IN (\(targets))"
        )
      }
      if tables.contains("entities") {
        if id == nil || !tables.contains("relations") {
          try db.execute("DELETE FROM entities")
        } else {
          try db.execute(
            "DELETE FROM entities WHERE NOT EXISTS(SELECT 1 FROM relations WHERE subject_id=entities.id OR object_entity_id=entities.id)"
          )
        }
      }
      if tables.contains("memory_vec") {
        try db.execute(
          id == nil ? "DELETE FROM memory_vec" : "DELETE FROM memory_vec WHERE id IN (\(targets))")
      }
      if tables.contains("embedding_cache") {
        try db.execute(
          id == nil
            ? "DELETE FROM embedding_cache"
            : "DELETE FROM embedding_cache WHERE text_sha256 IN (SELECT digest FROM companion_forget_targets)"
        )
      }
      for table in ["memory_fts", "memory_fts_trigram"] {
        try db.execute(
          id == nil ? "DELETE FROM \(table)" : "DELETE FROM \(table) WHERE id IN (\(targets))")
      }
      try db.execute("DELETE FROM memory_item_sources WHERE memory_item_id IN (\(targets))")
      try db.execute(
        id == nil ? "DELETE FROM memory_items" : "DELETE FROM memory_items WHERE id IN (\(targets))"
      )
      if id == nil {
        try db.execute("DELETE FROM mood_timeline")
        try db.execute("DELETE FROM meta_kv WHERE key='last_reflection_at'")
      }
      if !db.secureFTS {
        for table in ["memory_fts", "memory_fts_trigram"] {
          try db.execute("INSERT INTO \(table)(\(table)) VALUES('rebuild')")
        }
      }
      try db.execute(
        "INSERT INTO forget_audit(scope,deleted_count,snapshots_purged,target_digest,executed_at) VALUES (?,?,0,?,?)",
        [
          .text(id == nil ? "full_reset" : "single"), .integer(Int64(count)),
          .text(CompanionMemorySHA256.hex(Array((id ?? "full_reset").utf8))),
          .integer(Int64(Date().timeIntervalSince1970)),
        ]
      )
      try db.execute("DELETE FROM companion_forget_targets")
      // Survives a crash between logical deletion and physical maintenance.
      try db.setMetadata("physical_erasure_pending", value: "1")
      return count
    }
    return try db.finishErasure(deletedCount: deleted)
  }

  private static func link(
    _ id: String, turn: String, at timestamp: Int64, db: CompanionMemoryConnection
  ) throws {
    try db.execute(
      "INSERT OR IGNORE INTO memory_item_sources(memory_item_id,turn_id,created_at) VALUES (?,?,?)",
      [.text(id), .text(turn), .integer(timestamp)])
  }

  private static func validateID(_ id: String) throws {
    guard !id.isEmpty, id.utf8.count <= 128, !id.contains("\0") else {
      throw CompanionStorageError.invalidInput
    }
  }

  private static func record(_ row: [String]) throws -> Record {
    guard row.count == 5, let timestamp = Double(row[4]), timestamp.isFinite else {
      throw CompanionStorageError.corruptStore
    }
    return Record(
      id: row[0], text: row[1], summary: row[2], privacyTier: row[3],
      createdAt: Date(timeIntervalSince1970: timestamp))
  }

  private static func prefix(_ text: String, bytes: Int) -> String {
    var result = ""
    var size = 0
    for scalar in text.unicodeScalars {
      let next = scalar.utf8.count
      guard size + next <= bytes else { break }
      result.unicodeScalars.append(scalar)
      size += next
    }
    return result
  }

  /// Foundation-only tokenizer: Han characters are separate positional tokens, making Chinese
  /// phrase MATCH deterministic without adding a NaturalLanguage framework dependency.
  private static func tokens(_ text: String) -> [String] {
    var result: [String] = []
    var word = ""
    for scalar in text.lowercased().unicodeScalars {
      if isHan(scalar) {
        if !word.isEmpty {
          result.append(word)
          word = ""
        }
        result.append(String(scalar))
      } else if CharacterSet.alphanumerics.contains(scalar)
        || CharacterSet.nonBaseCharacters.contains(scalar) || scalar == "_"
      {
        word.unicodeScalars.append(scalar)
      } else if !word.isEmpty {
        result.append(word)
        word = ""
      }
    }
    if !word.isEmpty { result.append(word) }
    return result
  }

  private static func isHan(_ scalar: Unicode.Scalar) -> Bool {
    (0x3400...0x4DBF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
      || (0xF900...0xFAFF).contains(scalar.value) || (0x20000...0x323AF).contains(scalar.value)
  }

  private static func uuidV7(now: Date) -> String {
    var bytes = withUnsafeBytes(of: UUID().uuid) { Array($0) }
    let milliseconds = UInt64(max(0, now.timeIntervalSince1970 * 1000))
    for index in 0..<6 {
      bytes[index] = UInt8(truncatingIfNeeded: milliseconds >> ((5 - index) * 8))
    }
    bytes[6] = (bytes[6] & 0x0F) | 0x70
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    let hex = bytes.map { String(format: "%02x", $0) }
    return hex[0..<4].joined() + "-" + hex[4..<6].joined() + "-" + hex[6..<8].joined()
      + "-" + hex[8..<10].joined() + "-" + hex[10..<16].joined()
  }
}

private enum CompanionSQLiteValue {
  case text(String)
  case integer(Int64)
}

/// Not Sendable: constructed in the actor initializer, used only in actor-isolated methods, and
/// released by ARC. Its own deinit, rather than an actor deinit, owns non-Sendable C resources.
private final class CompanionMemoryConnection {
  private var handle: OpaquePointer?
  private let directory: Int32
  private let file: Int32
  private let path: String
  private let name: String
  private let parentPath: String
  private(set) var schemaVersion = 1
  private(set) var secureFTS = false

  init(url: URL) throws {
    guard url.isFileURL, url.query == nil, url.fragment == nil,
      url.host == nil || url.host == "" || url.host == "localhost",
      !url.path.contains("\0"), !url.pathComponents.contains(".."),
      url.lastPathComponent.utf8.count <= 200, !url.lastPathComponent.isEmpty
    else { throw CompanionStorageError.invalidInput }
    // macOS publishes these system aliases; do not resolve arbitrary user-controlled symlinks.
    var resolved = url.path
    if resolved.hasPrefix("/var/") || resolved.hasPrefix("/tmp/") {
      resolved = "/private" + resolved
    }
    path = resolved
    name = URL(fileURLWithPath: resolved).lastPathComponent
    parentPath = URL(fileURLWithPath: resolved).deletingLastPathComponent().path
    let directoryFD = try Self.openDirectory(parentPath, create: true)
    directory = directoryFD
    var fileFD: Int32 = -1
    do {
      try Self.checkSidecars(directory: directoryFD, name: name)
      fileFD = openat(directoryFD, name, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
      if fileFD < 0, errno == ENOENT {
        fileFD = openat(
          directoryFD, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
      }
      guard fileFD >= 0 else { throw CompanionStorageError.unsafeFilesystem }
      try Self.validateRegular(fileFD)
      // Lock the private store directory, never the DB inode: Apple's SQLite VFS may use flock.
      // This also keeps a second host store from opening another database in this state directory.
      guard flock(directoryFD, LOCK_EX | LOCK_NB) == 0 else {
        throw CompanionStorageError.storeInUse
      }
      file = fileFD
    } catch {
      if fileFD >= 0 { Darwin.close(fileFD) }
      Darwin.close(directoryFD)
      throw error
    }
    // All stored properties are initialized. If setup throws, deinit owns both
    // descriptors and the SQLite handle. Closing here too can close a reused fd.
    try prepareDatabase()
  }

  private func prepareDatabase() throws {
    var info = stat()
    guard fstat(file, &info) == 0 else { throw CompanionStorageError.unsafeFilesystem }
    if info.st_size > 0 {
      schemaVersion = try probeVersion()
    }
    try openSQLite()
    if info.st_size > 0 { try validateSchema() }
    try execute("PRAGMA busy_timeout=5000")
    guard try rows("PRAGMA journal_mode=WAL").first?.first == "wal" else {
      throw CompanionStorageError.corruptStore
    }
    for sql in [
      "PRAGMA synchronous=FULL", "PRAGMA foreign_keys=ON", "PRAGMA temp_store=MEMORY",
      "PRAGMA secure_delete=ON", "PRAGMA wal_autocheckpoint=1000", "PRAGMA cache_size=-16384",
    ] {
      try execute(sql)
    }
    if info.st_size == 0 {
      try transaction {
        try executeScript(Self.schemaV1)
        try execute(
          "INSERT INTO schema_migrations(version,name,applied_at,checksum) VALUES (1,'core_fts5_proposals',?,?)",
          [
            .integer(Int64(Date().timeIntervalSince1970)),
            .text(CompanionMemorySHA256.hex(Array(Self.schemaV1.utf8))),
          ])
        try setMetadata("embedding_model_id", value: "none")
        try setMetadata("embedding_dim", value: "0")
        try setMetadata("memory_db_status", value: "ok")
      }
    }
    try validateSchema()
    try verifyIndexes()
    try configureSecureDelete()
    try validateFiles()
    if try rows("SELECT value FROM meta_kv WHERE key='physical_erasure_pending'").first?.first
      == "1"
    {
      let receipt = try finishErasure(deletedCount: 0)
      guard receipt.status == .complete else {
        throw CompanionStorageError.physicalErasureDeferred(receipt.status)
      }
    }
  }

  deinit {
    if let handle { sqlite3_close_v2(handle) }
    Darwin.close(file)
    _ = flock(directory, LOCK_UN)
    Darwin.close(directory)
  }

  private func openSQLite() throws {
    var pointer: OpaquePointer?
    let result = sqlite3_open_v2(
      path, &pointer, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
    guard result == SQLITE_OK, let pointer else {
      if let pointer { sqlite3_close_v2(pointer) }
      throw CompanionStorageError.sqlite(result)
    }
    handle = pointer
    sqlite3_extended_result_codes(pointer, 1)
    sqlite3_limit(pointer, SQLITE_LIMIT_LENGTH, 1_048_576)
    sqlite3_limit(pointer, SQLITE_LIMIT_SQL_LENGTH, 131_072)
    // VACUUM internally attaches one temporary database, so an attached limit of zero breaks erasure.
    sqlite3_limit(pointer, SQLITE_LIMIT_ATTACHED, 1)
    // Apple's system SQLite omits loadable extensions; never enable or dynamically load one.
    try validateFiles()
  }

  /// Probe an isolated snapshot when WAL exists: a READONLY live connection can still create SHM.
  /// immutable=1 is safe only without WAL. Source descriptors remain pinned and are never modified.
  private func probeVersion() throws -> Int {
    let walFD = openat(directory, name + "-wal", O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    var temporary: URL?
    let probePath: String
    if walFD >= 0 {
      defer { Darwin.close(walFD) }
      try Self.validateRegular(walFD)
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "companion-probe-" + UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      temporary = root
      do {
        let target = root.appendingPathComponent("probe.db")
        try Self.copyDescriptor(file, to: target.path)
        try Self.copyDescriptor(walFD, to: target.path + "-wal")
        probePath =
          target.path.hasPrefix("/var/") || target.path.hasPrefix("/tmp/")
          ? "/private" + target.path : target.path
      } catch {
        try? FileManager.default.removeItem(at: root)
        throw error
      }
    } else {
      guard errno == ENOENT else { throw CompanionStorageError.unsafeFilesystem }
      var components = URLComponents(
        url: URL(fileURLWithPath: path), resolvingAgainstBaseURL: false)
      components?.queryItems = [
        URLQueryItem(name: "mode", value: "ro"), URLQueryItem(name: "immutable", value: "1"),
      ]
      guard let uri = components?.string else { throw CompanionStorageError.invalidInput }
      probePath = uri
    }
    defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
    var probe: OpaquePointer?
    let result = sqlite3_open_v2(
      probePath, &probe,
      SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
    defer { if let probe { sqlite3_close_v2(probe) } }
    guard result == SQLITE_OK, let probe else { throw CompanionStorageError.sqlite(result) }
    let version = try Self.version(probe)
    guard version <= CompanionMemoryStore.supportedSchemaVersion else {
      throw CompanionStorageError.unsupportedSchemaVersion(version)
    }
    guard version >= 1 else { throw CompanionStorageError.corruptStore }
    return version
  }

  private static func version(_ pointer: OpaquePointer) throws -> Int {
    var statement: OpaquePointer?
    guard
      sqlite3_prepare_v2(pointer, "SELECT MAX(version) FROM schema_migrations", -1, &statement, nil)
        == SQLITE_OK,
      let statement
    else { throw CompanionStorageError.corruptStore }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_step(statement) == SQLITE_ROW, sqlite3_column_type(statement, 0) == SQLITE_INTEGER
    else {
      throw CompanionStorageError.corruptStore
    }
    let version = sqlite3_column_int64(statement, 0)
    guard version > 0, version <= Int64(Int.max) else { throw CompanionStorageError.corruptStore }
    return Int(version)
  }

  func validateSchema() throws {
    guard let handle else { throw CompanionStorageError.closed }
    let actual = try Self.version(handle)
    guard actual <= CompanionMemoryStore.supportedSchemaVersion else {
      throw CompanionStorageError.unsupportedSchemaVersion(actual)
    }
    guard actual == schemaVersion else { throw CompanionStorageError.corruptStore }
    let required: Set<String> = [
      "schema_migrations", "meta_kv", "memory_items", "memory_fts", "memory_fts_trigram",
      "turn_events", "memory_item_sources", "reflection_proposals", "mood_timeline", "forget_audit",
    ]
    guard try required.isSubset(of: tableNames()) else { throw CompanionStorageError.corruptStore }
  }

  func tableNames() throws -> Set<String> {
    Set(try rows("SELECT name FROM sqlite_master WHERE type='table'").map { $0[0] })
  }

  private func configureSecureDelete() throws {
    let version = sqlite3_libversion_number()
    secureFTS = version >= 3_042_000
    if secureFTS {
      for table in ["memory_fts", "memory_fts_trigram"] {
        // A failure on a runtime claiming support is corruption, not a reason to weaken deletion.
        try execute("INSERT INTO \(table)(\(table),rank) VALUES('secure-delete',1)")
      }
    }
    try setMetadata("fts_secure_delete", value: secureFTS ? "enabled" : "rebuild_fallback")
  }

  private func verifyIndexes() throws {
    for table in ["memory_fts", "memory_fts_trigram"] {
      let content = table == "memory_fts" ? "tokens_fts" : "content_short"
      let source = table == "memory_fts" ? "tokens_fts" : "summary_short"
      guard
        try scalarInt("SELECT count(*) FROM \(table)")
          == scalarInt("SELECT count(*) FROM memory_items"),
        try scalarInt(
          "SELECT count(*) FROM (SELECT id,\(source) FROM memory_items EXCEPT SELECT id,\(content) FROM \(table))"
        ) == 0,
        try scalarInt(
          "SELECT count(*) FROM (SELECT id FROM \(table) GROUP BY id HAVING count(*)<>1)") == 0
      else { throw CompanionStorageError.corruptStore }
      try execute("INSERT INTO \(table)(\(table)) VALUES('integrity-check')")
    }
    guard try rows("PRAGMA quick_check(1)").first?.first == "ok",
      try rows("PRAGMA foreign_key_check").isEmpty
    else {
      throw CompanionStorageError.corruptStore
    }
  }

  func setMetadata(_ key: String, value: String) throws {
    try execute(
      "INSERT INTO meta_kv(key,value,updated_at) VALUES (?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at",
      [.text(key), .text(value), .integer(Int64(Date().timeIntervalSince1970))])
  }

  func transaction<T>(_ body: () throws -> T) throws -> T {
    try validateFiles()
    try execute("BEGIN IMMEDIATE")
    do {
      let value = try body()
      try validateFiles()
      try execute("COMMIT")
      try validateFiles()
      return value
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }

  func finishErasure(deletedCount: Int) throws -> CompanionMemoryStore.ForgetReceipt {
    let first = try checkpoint()
    guard first.status == .complete else { return receipt(deletedCount, first) }
    do {
      try execute("VACUUM")
    } catch CompanionStorageError.sqlite(let code)
      where (code & 0xFF) == SQLITE_BUSY || (code & 0xFF) == SQLITE_LOCKED
    {
      return .init(
        deletedCount: deletedCount, status: .maintenanceDeferred,
        logFrames: first.logFrames, checkpointedFrames: first.checkpointedFrames,
        externalArtifactsPurged: false)
    }
    // Clear the persistent marker before the final checkpoint, so success leaves no extra WAL write.
    try setMetadata("physical_erasure_pending", value: "0")
    let last = try checkpoint()
    if last.status != .complete { try setMetadata("physical_erasure_pending", value: "1") }
    try validateFiles()
    return receipt(deletedCount, last)
  }

  private func receipt(_ count: Int, _ checkpoint: CompanionMemoryStore.ForgetReceipt)
    -> CompanionMemoryStore.ForgetReceipt
  {
    .init(
      deletedCount: count, status: checkpoint.status, logFrames: checkpoint.logFrames,
      checkpointedFrames: checkpoint.checkpointedFrames, externalArtifactsPurged: false)
  }

  private func checkpoint() throws -> CompanionMemoryStore.ForgetReceipt {
    guard let handle else { throw CompanionStorageError.closed }
    var log: Int32 = -1
    var checkpointed: Int32 = -1
    // SQLite documents frame outputs as undefined for a nil database name. Check main explicitly.
    let result = sqlite3_wal_checkpoint_v2(
      handle, "main", SQLITE_CHECKPOINT_TRUNCATE, &log, &checkpointed)
    let status: CompanionMemoryStore.ForgetStatus
    if result == SQLITE_OK, log >= 0, log == checkpointed {
      status = .complete
    } else if (result & 0xFF) == SQLITE_BUSY || (result & 0xFF) == SQLITE_LOCKED
      || (result == SQLITE_OK && log != checkpointed)
    {
      status = .checkpointDeferred
    } else {
      throw CompanionStorageError.sqlite(result == SQLITE_OK ? SQLITE_ERROR : result)
    }
    return .init(
      deletedCount: 0, status: status, logFrames: log, checkpointedFrames: checkpointed,
      externalArtifactsPurged: false)
  }

  func execute(_ sql: String, _ values: [CompanionSQLiteValue] = []) throws {
    let statement = try prepare(sql, values)
    defer { sqlite3_finalize(statement) }
    var result = sqlite3_step(statement)
    while result == SQLITE_ROW { result = sqlite3_step(statement) }
    guard result == SQLITE_DONE else { throw CompanionStorageError.sqlite(result) }
  }

  func rows(_ sql: String, _ values: [CompanionSQLiteValue] = []) throws -> [[String]] {
    let statement = try prepare(sql, values)
    defer { sqlite3_finalize(statement) }
    var result: [[String]] = []
    var status = sqlite3_step(statement)
    while status == SQLITE_ROW {
      var row: [String] = []
      for column in 0..<sqlite3_column_count(statement) {
        if let text = sqlite3_column_text(statement, column) {
          let length = Int(sqlite3_column_bytes(statement, column))
          row.append(
            String(decoding: UnsafeBufferPointer(start: text, count: length), as: UTF8.self))
        } else {
          row.append("")
        }
      }
      result.append(row)
      guard result.count <= 100_000 else { throw CompanionStorageError.corruptStore }
      status = sqlite3_step(statement)
    }
    guard status == SQLITE_DONE else { throw CompanionStorageError.sqlite(status) }
    return result
  }

  func scalarInt(_ sql: String) throws -> Int {
    guard let first = try rows(sql).first?.first, let value = Int(first) else {
      throw CompanionStorageError.corruptStore
    }
    return value
  }

  private func prepare(_ sql: String, _ values: [CompanionSQLiteValue]) throws -> OpaquePointer {
    guard let handle else { throw CompanionStorageError.closed }
    var statement: OpaquePointer?
    let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
    guard result == SQLITE_OK, let statement else {
      if let statement { sqlite3_finalize(statement) }
      throw CompanionStorageError.sqlite(result)
    }
    do {
      guard sqlite3_bind_parameter_count(statement) == values.count else {
        throw CompanionStorageError.corruptStore
      }
      for (offset, value) in values.enumerated() {
        let status: Int32
        switch value {
        case .text(let text):
          status = text.withCString {
            sqlite3_bind_text(
              statement, Int32(offset + 1), $0, -1,
              unsafeBitCast(-1, to: sqlite3_destructor_type.self))
          }
        case .integer(let integer):
          status = sqlite3_bind_int64(statement, Int32(offset + 1), integer)
        }
        guard status == SQLITE_OK else { throw CompanionStorageError.sqlite(status) }
      }
      return statement
    } catch {
      sqlite3_finalize(statement)
      throw error
    }
  }

  private func executeScript(_ sql: String) throws {
    guard let handle else { throw CompanionStorageError.closed }
    let result = sqlite3_exec(handle, sql, nil, nil, nil)
    guard result == SQLITE_OK else { throw CompanionStorageError.sqlite(result) }
  }

  func validateFiles() throws {
    let current = try Self.openDirectory(parentPath, create: false)
    defer { Darwin.close(current) }
    var pinned = stat()
    var actual = stat()
    guard fstat(directory, &pinned) == 0, fstat(current, &actual) == 0,
      pinned.st_dev == actual.st_dev, pinned.st_ino == actual.st_ino,
      fstat(file, &pinned) == 0,
      fstatat(directory, name, &actual, AT_SYMLINK_NOFOLLOW) == 0,
      pinned.st_dev == actual.st_dev, pinned.st_ino == actual.st_ino
    else { throw CompanionStorageError.unsafeFilesystem }
    try Self.validateRegular(file)
    try Self.checkSidecars(directory: directory, name: name)
  }

  private static func openDirectory(_ path: String, create: Bool) throws -> Int32 {
    guard path.hasPrefix("/") else { throw CompanionStorageError.unsafeFilesystem }
    let parts = path.split(separator: "/").map(String.init)
    guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else {
      throw CompanionStorageError.unsafeFilesystem
    }
    var descriptor = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard descriptor >= 0 else { throw CompanionStorageError.unsafeFilesystem }
    do {
      for (index, part) in parts.enumerated() {
        var next = openat(descriptor, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if next < 0, errno == ENOENT, create {
          guard mkdirat(descriptor, part, 0o700) == 0 || errno == EEXIST else {
            throw CompanionStorageError.unsafeFilesystem
          }
          next = openat(descriptor, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard next >= 0 else { throw CompanionStorageError.unsafeFilesystem }
        Darwin.close(descriptor)
        descriptor = next
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
          info.st_uid == getuid() || info.st_uid == 0
        else { throw CompanionStorageError.unsafeFilesystem }
        let privateParent = index == parts.count - 1
        if privateParent {
          guard info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else {
            throw CompanionStorageError.unsafeFilesystem
          }
        } else {
          let rootSticky = info.st_uid == 0 && info.st_mode & S_ISVTX != 0
          guard info.st_mode & 0o022 == 0 || rootSticky else {
            throw CompanionStorageError.unsafeFilesystem
          }
        }
      }
      return descriptor
    } catch {
      Darwin.close(descriptor)
      throw error
    }
  }

  private static func validateRegular(_ descriptor: Int32) throws {
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), info.st_nlink == 1, info.st_mode & 0o777 == 0o600
    else { throw CompanionStorageError.unsafeFilesystem }
  }

  private static func checkSidecars(directory: Int32, name: String) throws {
    for suffix in ["-wal", "-shm", "-journal"] {
      let descriptor = openat(directory, name + suffix, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
      if descriptor < 0 {
        guard errno == ENOENT else { throw CompanionStorageError.unsafeFilesystem }
      } else {
        defer { Darwin.close(descriptor) }
        try validateRegular(descriptor)
      }
    }
  }

  private static func copyDescriptor(_ source: Int32, to path: String) throws {
    var before = stat()
    guard fstat(source, &before) == 0 else { throw CompanionStorageError.unsafeFilesystem }
    let target = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard target >= 0 else { throw CompanionStorageError.unsafeFilesystem }
    defer { Darwin.close(target) }
    var buffer = [UInt8](repeating: 0, count: 65_536)
    var position: off_t = 0
    while position < before.st_size {
      let count = pread(
        source, &buffer, Int(min(off_t(buffer.count), before.st_size - position)), position)
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { throw CompanionStorageError.unsafeFilesystem }
      try buffer.withUnsafeBytes { bytes in
        var written = 0
        while written < count {
          let result = Darwin.write(
            target, bytes.baseAddress!.advanced(by: written), count - written)
          if result < 0, errno == EINTR { continue }
          guard result > 0 else { throw CompanionStorageError.unsafeFilesystem }
          written += result
        }
      }
      position += off_t(count)
    }
    var after = stat()
    guard fstat(source, &after) == 0, before.st_size == after.st_size,
      before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
      before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec
    else { throw CompanionStorageError.storeInUse }
  }

  private static let schemaV1 = """
    CREATE TABLE IF NOT EXISTS schema_migrations (
        version      INTEGER PRIMARY KEY,
        name         TEXT NOT NULL,
        applied_at   INTEGER NOT NULL,        -- Unix epoch seconds (UTC)
        checksum     TEXT NOT NULL            -- SHA-256 of migration SQL
    ) STRICT;

    CREATE TABLE IF NOT EXISTS meta_kv (
        key          TEXT PRIMARY KEY,
        value        TEXT NOT NULL,
        updated_at   INTEGER NOT NULL
    ) STRICT;

    CREATE TABLE IF NOT EXISTS memory_items (
        id                 TEXT PRIMARY KEY,  -- UUIDv7 lowercase
        layer              TEXT NOT NULL CHECK (layer IN ('episodic','semantic','procedural')),
        content            TEXT NOT NULL CHECK (length(CAST(content AS BLOB)) <= 4096),       -- 库内 UTF-8 硬上限（BL-028）
        summary_short      TEXT NOT NULL CHECK (length(CAST(summary_short AS BLOB)) <= 240),  -- 库内 UTF-8 硬上限（BL-028）
        tokens_fts         TEXT NOT NULL CHECK (length(CAST(tokens_fts AS BLOB)) <= 8192),    -- Swift NLTokenizer(.word) 空格分词
        privacy_tier       TEXT NOT NULL DEFAULT 'L0'
                           CHECK (privacy_tier IN ('L0','L1','L2')),
        origin_raw         TEXT NOT NULL,     -- 映射 ActionOrigin rawValue
        source_kind        TEXT NOT NULL
                           CHECK (source_kind IN (
                               'user_explicit','dialogue','reflection',
                               'obsidian','local_files','email','wechat','wecom',
                               'web_search','clipboard','untrusted_external'
                           )),
        trust_level        TEXT NOT NULL DEFAULT 'untrusted_external'
                           CHECK (trust_level IN ('user_explicit','trusted_local','untrusted_external')),
        source_ref         TEXT,              -- 例：'memory/2027-01-01.md#L12-L18'
        content_sha256     TEXT NOT NULL,     -- 精确去重与遗忘哈希计数
        confidence         REAL NOT NULL DEFAULT 0.70 CHECK (confidence >= 0.0 AND confidence <= 1.0),
        importance         REAL NOT NULL DEFAULT 0.50 CHECK (importance >= 0.0 AND importance <= 1.0),
        access_count       INTEGER NOT NULL DEFAULT 0 CHECK (access_count >= 0),
        embedding_model_id TEXT,              -- NULL 表示尚未向量化（仅 FTS5 可检索）
        created_at         INTEGER NOT NULL,
        last_accessed_at   INTEGER NOT NULL,
        valid_from         INTEGER NOT NULL,
        valid_to           INTEGER,           -- NULL = 当前有效；非 NULL = 已被新事实取代
        superseded_by      TEXT REFERENCES memory_items(id) ON DELETE SET NULL,
        archived           INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0,1)),
        deleted_tombstone  INTEGER NOT NULL DEFAULT 0 CHECK (deleted_tombstone IN (0,1)),
        CHECK (valid_to IS NULL OR valid_to >= valid_from)
    ) STRICT;

    CREATE VIRTUAL TABLE IF NOT EXISTS memory_fts USING fts5(
        id UNINDEXED,
        tokens_fts,
        tokenize='unicode61 remove_diacritics 2'
    );

    CREATE VIRTUAL TABLE IF NOT EXISTS memory_fts_trigram USING fts5(
        id UNINDEXED,
        content_short,
        tokenize='trigram'
    );


    CREATE TABLE IF NOT EXISTS turn_events (
        turn_id               TEXT PRIMARY KEY,
        session_id            TEXT NOT NULL,
        mode                  TEXT NOT NULL CHECK (mode IN ('companion','assistant')),
        voice_mode            TEXT NOT NULL CHECK (voice_mode IN ('text','normal','whisper','muted_playback')),
        user_text             TEXT NOT NULL CHECK (length(CAST(user_text AS BLOB)) <= 8192),
        assistant_text        TEXT NOT NULL CHECK (length(CAST(assistant_text AS BLOB)) <= 16384),
        spoken_text_truncated TEXT CHECK (spoken_text_truncated IS NULL OR length(CAST(spoken_text_truncated AS BLOB)) <= 16384),
        user_emotion          TEXT,           -- SenseVoice 产出的情绪/笑声标签
        assistant_emotion     TEXT,           -- 陪伴脑控制头情绪
        privacy_tier          TEXT NOT NULL DEFAULT 'L0' CHECK (privacy_tier IN ('L0','L1','L2')),
        tainted_by_l0         INTEGER NOT NULL DEFAULT 1 CHECK (tainted_by_l0 IN (0,1)),
        redacted_by_forget    INTEGER NOT NULL DEFAULT 0 CHECK (redacted_by_forget IN (0,1)), -- 遗忘时若仅擦除关联文本置 1
        reflected             INTEGER NOT NULL DEFAULT 0 CHECK (reflected IN (0,1)),
        created_at            INTEGER NOT NULL
    ) STRICT;

    CREATE TABLE IF NOT EXISTS memory_item_sources (
        memory_item_id     TEXT NOT NULL REFERENCES memory_items(id) ON DELETE CASCADE,
        turn_id            TEXT NOT NULL REFERENCES turn_events(turn_id) ON DELETE CASCADE,
        created_at         INTEGER NOT NULL,
        PRIMARY KEY (memory_item_id, turn_id)
    ) STRICT;
    CREATE INDEX IF NOT EXISTS idx_mem_sources_turn
        ON memory_item_sources (turn_id);

    CREATE TABLE IF NOT EXISTS mood_timeline (
        bucket_date        TEXT NOT NULL,     -- 'YYYY-MM-DD'
        period             TEXT NOT NULL CHECK (period IN ('am','pm','night')),
        mood_label         TEXT NOT NULL,     -- 'calm'|'happy'|'tired'|'stressed'|'focused'
        valence            REAL NOT NULL CHECK (valence >= -1.0 AND valence <= 1.0),
        arousal            REAL NOT NULL CHECK (arousal >= 0.0 AND arousal <= 1.0),
        sample_count       INTEGER NOT NULL DEFAULT 1,
        updated_at         INTEGER NOT NULL,
        PRIMARY KEY (bucket_date, period)
    ) STRICT;

    CREATE TABLE IF NOT EXISTS reflection_proposals (
        id                 TEXT PRIMARY KEY,
        target_file        TEXT NOT NULL CHECK (target_file IN ('USER.md','MEMORY.md')),
        action             TEXT NOT NULL CHECK (action IN ('add','update','merge','archive','supersede')),
        candidate_item_id  TEXT REFERENCES memory_items(id) ON DELETE CASCADE,
        proposed_markdown  TEXT NOT NULL CHECK (length(CAST(proposed_markdown AS BLOB)) <= 2200),
        rationale          TEXT NOT NULL CHECK (length(CAST(rationale AS BLOB)) <= 1024),
        source_kind        TEXT NOT NULL,
        trust_level        TEXT NOT NULL CHECK (trust_level IN ('user_explicit','trusted_local')),
        privacy_tier       TEXT NOT NULL DEFAULT 'L0' CHECK (privacy_tier IN ('L0','L1','L2')),
        decision_engine    TEXT NOT NULL CHECK (decision_engine IN ('jev_cloud','local_rule','local_small_llm')),
        status             TEXT NOT NULL DEFAULT 'pending'
                           CHECK (status IN ('pending','approved','rejected','expired')),
        created_at         INTEGER NOT NULL,
        resolved_at        INTEGER,
        CHECK (source_kind NOT IN ('wechat','wecom','email','web_search','clipboard','untrusted_external'))
    ) STRICT;

    CREATE TABLE IF NOT EXISTS forget_audit (
        id                 INTEGER PRIMARY KEY AUTOINCREMENT,
        scope              TEXT NOT NULL CHECK (scope IN ('single','topic','timerange','connector','full_reset')),
        deleted_count      INTEGER NOT NULL CHECK (deleted_count >= 0),
        snapshots_purged   INTEGER NOT NULL CHECK (snapshots_purged IN (0,1)),
        target_digest      TEXT,              -- SHA-256(scope_key)，不可逆
        executed_at        INTEGER NOT NULL
    ) STRICT;

    CREATE INDEX IF NOT EXISTS idx_mem_active_privacy
        ON memory_items (deleted_tombstone, archived, valid_to, privacy_tier, layer, last_accessed_at DESC);
    CREATE INDEX IF NOT EXISTS idx_mem_dedup_hash
        ON memory_items (content_sha256) WHERE deleted_tombstone = 0;
    CREATE INDEX IF NOT EXISTS idx_mem_source_kind
        ON memory_items (source_kind, created_at DESC) WHERE deleted_tombstone = 0;
    CREATE INDEX IF NOT EXISTS idx_turns_unreflected
        ON turn_events (reflected, created_at ASC) WHERE reflected = 0;
    CREATE INDEX IF NOT EXISTS idx_turns_session
        ON turn_events (session_id, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_proposals_status
        ON reflection_proposals (status, created_at DESC);
    """
}

/// Small, dependency-free SHA-256 for content identity and audit digests; never used for key material.
private enum CompanionMemorySHA256 {
  private static let constants: [UInt32] = [
    0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5, 0x3956_c25b, 0x59f1_11f1, 0x923f_82a4,
    0xab1c_5ed5,
    0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3, 0x72be_5d74, 0x80de_b1fe, 0x9bdc_06a7,
    0xc19b_f174,
    0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc, 0x2de9_2c6f, 0x4a74_84aa, 0x5cb0_a9dc,
    0x76f9_88da,
    0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7, 0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351,
    0x1429_2967,
    0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc, 0x5338_0d13, 0x650a_7354, 0x766a_0abb, 0x81c2_c92e,
    0x9272_2c85,
    0xa2bf_e8a1, 0xa81a_664b, 0xc24b_8b70, 0xc76c_51a3, 0xd192_e819, 0xd699_0624, 0xf40e_3585,
    0x106a_a070,
    0x19a4_c116, 0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5, 0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f,
    0x682e_6ff3,
    0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208, 0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7,
    0xc671_78f2,
  ]

  static func hex(_ input: [UInt8]) -> String {
    var bytes = input
    let bitCount = UInt64(bytes.count) * 8
    bytes.append(0x80)
    while bytes.count % 64 != 56 { bytes.append(0) }
    for shift in stride(from: 56, through: 0, by: -8) {
      bytes.append(UInt8(truncatingIfNeeded: bitCount >> shift))
    }
    var state: [UInt32] = [
      0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a, 0x510e_527f, 0x9b05_688c, 0x1f83_d9ab,
      0x5be0_cd19,
    ]
    for offset in stride(from: 0, to: bytes.count, by: 64) {
      var words = [UInt32](repeating: 0, count: 64)
      for index in 0..<16 {
        let start = offset + index * 4
        words[index] =
          UInt32(bytes[start]) << 24 | UInt32(bytes[start + 1]) << 16
          | UInt32(bytes[start + 2]) << 8 | UInt32(bytes[start + 3])
      }
      for index in 16..<64 {
        let x = words[index - 15]
        let y = words[index - 2]
        let s0 = rotate(x, 7) ^ rotate(x, 18) ^ (x >> 3)
        let s1 = rotate(y, 17) ^ rotate(y, 19) ^ (y >> 10)
        words[index] = words[index - 16] &+ s0 &+ words[index - 7] &+ s1
      }
      var a = state[0]
      var b = state[1]
      var c = state[2]
      var d = state[3]
      var e = state[4]
      var f = state[5]
      var g = state[6]
      var h = state[7]
      for index in 0..<64 {
        let sum1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
        let choice = (e & f) ^ (~e & g)
        let t1 = h &+ sum1 &+ choice &+ constants[index] &+ words[index]
        let sum0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
        let majority = (a & b) ^ (a & c) ^ (b & c)
        h = g
        g = f
        f = e
        e = d &+ t1
        d = c
        c = b
        b = a
        a = t1 &+ sum0 &+ majority
      }
      for (index, value) in [a, b, c, d, e, f, g, h].enumerated() {
        state[index] = state[index] &+ value
      }
    }
    return state.map { String(format: "%08x", $0) }.joined()
  }

  private static func rotate(_ value: UInt32, _ count: UInt32) -> UInt32 {
    (value >> count) | (value << (32 - count))
  }
}
