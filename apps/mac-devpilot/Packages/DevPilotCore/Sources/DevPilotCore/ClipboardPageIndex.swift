import Foundation
import SQLite3

/// Connection-local metadata, rebuilt from validated rows on open. Keeps both saved
/// and session rows in one ordered SQL index without copying text or PNGs into SQLite.
final class ClipboardPageIndex {
  private let connection: ClipboardSQLiteConnection
  private var rows: [String: ClipboardEntry] = [:]
  private var lastMatch: (filter: ClipboardPageFilter, ids: [String])?
  private var search = ""

  init(connection: ClipboardSQLiteConnection) throws {
    self.connection = connection
    try connection.execute(
      """
      CREATE TEMP TABLE clipboard_page (
        id TEXT PRIMARY KEY NOT NULL,
        kind TEXT NOT NULL,
        category TEXT NOT NULL,
        source_key TEXT NOT NULL,
        copied_at REAL NOT NULL,
        pinned INTEGER NOT NULL
      ) WITHOUT ROWID;
      CREATE INDEX temp.clipboard_page_order ON clipboard_page(copied_at DESC, id);
      """)
    // The disk store owns both the connection and this index. The function only runs
    // synchronously from page(), and SQLite does not retain or release the index.
    try ClipboardSQLiteConnection.check(
      sqlite3_create_function_v2(
        connection.database, "clipboard_matches_search", 1, SQLITE_UTF8 | SQLITE_DIRECTONLY,
        Unmanaged.passUnretained(self).toOpaque(),
        { context, _, values in
          guard let context, let values,
            let storage = sqlite3_user_data(context), let id = sqlite3_value_text(values[0])
          else { return }
          let index = Unmanaged<ClipboardPageIndex>.fromOpaque(storage).takeUnretainedValue()
          if Task.isCancelled {
            sqlite3_result_error_code(context, SQLITE_INTERRUPT)
            return
          }
          let entry = index.rows[String(cString: id)]
          let matches =
            entry.map {
              ClipboardCapturePolicy.matchesSearch($0.searchableText, query: index.search)
            } ?? false
          sqlite3_result_int(context, matches ? 1 : 0)
        }, nil, nil, nil))
  }

  func write(removals: [ClipboardEntry], updates: [ClipboardEntry]) throws {
    try connection.statement("DELETE FROM temp.clipboard_page WHERE id = ?") { query in
      for entry in removals {
        try query.bind(entry.id.uuidString, at: 1)
        try query.runAndReset()
      }
    }
    try connection.statement(
      """
      INSERT OR REPLACE INTO temp.clipboard_page
        (id, kind, category, source_key, copied_at, pinned)
      VALUES (?, ?, ?, ?, ?, ?)
      """
    ) { query in
      for entry in updates {
        try Task.checkCancellation()
        try query.bind(entry.id.uuidString, at: 1)
        try query.bind(entry.kind.rawValue, at: 2)
        try query.bind(entry.category.rawValue, at: 3)
        try query.bind(entry.sourceKey, at: 4)
        try query.bind(entry.copiedAt.timeIntervalSinceReferenceDate, at: 5)
        try query.bind(Int32(entry.isPinned ? 1 : 0), at: 6)
        try query.runAndReset()
      }
    }
  }

  func publish(removals: [ClipboardEntry], updates: [ClipboardEntry]) {
    lastMatch = nil
    for entry in removals { rows.removeValue(forKey: entry.id.uuidString) }
    for entry in updates { rows[entry.id.uuidString] = entry.withoutPersistedImage() }
  }

  func page(offset: Int, limit: Int, filter: ClipboardPageFilter) throws -> (
    entries: [ClipboardEntry], total: Int
  ) {
    if let since = filter.since, since.timeIntervalSinceReferenceDate.isNaN { return ([], 0) }
    var conditions: [String] = []
    var arguments: [String] = []
    if filter.pinnedOnly { conditions.append("pinned = 1") }
    if let kind = filter.kind {
      conditions.append("kind = ?")
      arguments.append(kind.rawValue)
    }
    if let category = filter.category {
      conditions.append("category = ?")
      arguments.append(category.rawValue)
    }
    if let sourceKey = filter.sourceKey {
      conditions.append("source_key = ?")
      arguments.append(sourceKey)
    }
    if filter.since != nil { conditions.append("copied_at >= ?") }
    if !filter.query.isEmpty { conditions.append("clipboard_matches_search(id)") }
    let predicate = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")

    search = filter.query
    defer { search = "" }
    func bindFilters(_ statement: ClipboardSQLiteStatement) throws -> Int32 {
      var index: Int32 = 1
      for argument in arguments {
        try statement.bind(argument, at: index)
        index += 1
      }
      if let since = filter.since {
        try statement.bind(since.timeIntervalSinceReferenceDate, at: index)
        index += 1
      }
      return index
    }

    // Keep only the last filtered ordering. Repeated deep pages then avoid rerunning
    // the Unicode search function for every preceding row and every COUNT.
    if !conditions.isEmpty {
      if lastMatch?.filter != filter {
        let ids = try connection.statement(
          "SELECT id FROM temp.clipboard_page \(predicate) ORDER BY copied_at DESC, id"
        ) { statement in
          _ = try bindFilters(statement)
          var ids: [String] = []
          while let row = try statement.next() {
            try Task.checkCancellation()
            guard let id = row.text(at: 0) else { throw ClipboardHistoryError.storageUnavailable }
            ids.append(id)
          }
          return ids
        }
        lastMatch = (filter, ids)
      }
      guard let ids = lastMatch?.ids else { throw ClipboardHistoryError.storageUnavailable }
      let matches = try ids.dropFirst(offset).prefix(limit).map { id in
        guard let entry = rows[id] else { throw ClipboardHistoryError.storageUnavailable }
        return entry
      }
      return (matches, ids.count)
    }
    let total = rows.count
    guard limit > 0, offset < total else { return ([], total) }
    let entries = try connection.statement(
      """
      SELECT id FROM temp.clipboard_page
      ORDER BY copied_at DESC, id LIMIT ? OFFSET ?
      """
    ) { statement in
      try statement.bind(limit, at: 1)
      try statement.bind(offset, at: 2)
      var entries: [ClipboardEntry] = []
      while let row = try statement.next() {
        try Task.checkCancellation()
        guard let id = row.text(at: 0), let entry = rows[id] else {
          throw ClipboardHistoryError.storageUnavailable
        }
        entries.append(entry)
      }
      return entries
    }
    return (entries, total)
  }
}
