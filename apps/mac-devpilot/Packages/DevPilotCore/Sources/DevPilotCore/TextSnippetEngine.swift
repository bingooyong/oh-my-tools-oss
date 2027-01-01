import Foundation

public struct TextSnippet: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public let name: String
  public let keyword: String
  public let body: String
  public let tags: [String]

  public init(
    id: UUID = UUID(),
    name: String,
    keyword: String = "",
    body: String,
    tags: [String] = []
  ) {
    self.id = id
    self.name = name
    self.keyword = keyword
    self.body = body
    self.tags = tags
  }
}

public struct TextSnippetCatalog: Codable, Equatable, Sendable {
  public static let currentVersion = 1
  public static let maxSnippets = 100
  public static let maximumEncodedBytes = 64 * 1_024

  public var version: Int
  public var snippets: [TextSnippet]

  public init(version: Int = currentVersion, snippets: [TextSnippet] = []) {
    self.version = version
    self.snippets = snippets
  }
}

/// Validates and expands local developer text snippets with single-pass non-recursive substitution
/// and secret scanning before storage or expansion output leaves the engine.
public enum TextSnippetEngine {
  public static let maxNameCharacters = 64
  public static let maxKeywordCharacters = 32
  public static let maxBodyBytes = 8_192
  public static let maxTags = 8
  public static let maxTagCharacters = 24

  public enum ExpandFailure: LocalizedError, Equatable, Sendable {
    case emptyOutput
    case outputTooLarge
    case nulCharacter
    case credentialDetected

    public var errorDescription: String? {
      switch self {
      case .emptyOutput:
        "展开后的内容为空。"
      case .outputTooLarge:
        "展开后的内容超出 64 KiB 上限。"
      case .nulCharacter:
        "内容包含非法空字符，已拒绝展开。"
      case .credentialDetected:
        "检测到疑似敏感凭据，已阻止展开以防泄露。"
      }
    }
  }

  public static func validate(_ catalog: TextSnippetCatalog) -> Bool {
    guard catalog.version == TextSnippetCatalog.currentVersion,
      catalog.snippets.count <= TextSnippetCatalog.maxSnippets
    else { return false }

    if let encoded = try? JSONEncoder().encode(catalog),
      encoded.count > TextSnippetCatalog.maximumEncodedBytes
    {
      return false
    }

    var seenIDs = Set<UUID>()
    seenIDs.reserveCapacity(catalog.snippets.count)

    for snippet in catalog.snippets {
      guard seenIDs.insert(snippet.id).inserted else { return false }
      guard isValidSnippet(snippet) else { return false }
    }
    return true
  }

  public static func isValidSnippet(_ snippet: TextSnippet) -> Bool {
    guard isValidDisplayText(snippet.name, maxCharacters: maxNameCharacters) else { return false }
    guard isValidKeyword(snippet.keyword) else { return false }
    guard isValidBody(snippet.body) else { return false }
    guard snippet.tags.count <= maxTags else { return false }

    for tag in snippet.tags {
      guard isValidDisplayText(tag, maxCharacters: maxTagCharacters) else { return false }
      if ClipboardSecretScanner.shared.firstMatch(in: tag) != nil { return false }
    }

    if ClipboardSecretScanner.shared.firstMatch(in: snippet.name) != nil { return false }
    if ClipboardSecretScanner.shared.firstMatch(in: snippet.body) != nil { return false }

    return true
  }

  /// Three clean developer starter snippets; default persisted catalogs remain empty until added.
  public static func starterSnippets() -> [TextSnippet] {
    [
      TextSnippet(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000101") ?? UUID(),
        name: "ISO 时间戳",
        keyword: "ts",
        body: "{iso8601}",
        tags: ["time", "dev"]
      ),
      TextSnippet(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000102") ?? UUID(),
        name: "Conventional Commit 提交头",
        keyword: "cc",
        body: "feat(scope): 简述改动内容\n\n原因：{clipboard}\n日期：{date}",
        tags: ["git", "commit"]
      ),
      TextSnippet(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000103") ?? UUID(),
        name: "缺陷排查清单",
        keyword: "bug",
        body: """
          ### 缺陷排查记录（{datetime}）
          - 复现步骤：
          - 预期结果：
          - 实际结果：
          - 影响范围：
          - 临时规避：
          - 根因与修复：
          """,
        tags: ["bug", "triage"]
      ),
    ]
  }

  /// Single-pass non-recursive placeholder expansion.
  ///
  /// Supported placeholders: `{date}`, `{time}`, `{datetime}`, `{iso8601}`, `{ts}`, `{uuid}`,
  /// `{clipboard}`. Unknown placeholders stay literal, and substituted clipboard content is never
  /// rescanned so `{clipboard}` containing `{uuid}` remains literal.
  public static func expand(
    _ snippet: TextSnippet,
    clipboardText: String? = nil,
    now: Date = Date(),
    timeZone: TimeZone = .current,
    uuidProvider: () -> String = { UUID().uuidString.lowercased() }
  ) throws -> String {
    let body = snippet.body
    guard !body.utf8.contains(0) else { throw ExpandFailure.nulCharacter }
    if let clipboardText, clipboardText.utf8.contains(0) {
      // Only reject NUL from clipboard if it actually gets expanded into the output.
      if body.contains("{clipboard}") {
        throw ExpandFailure.nulCharacter
      }
    }

    let maxBytes = TextSnippetCatalog.maximumEncodedBytes
    var output = ""
    output.reserveCapacity(min(body.utf8.count, maxBytes))
    var outputBytes = 0

    var cachedDate: String?
    var cachedTime: String?
    var cachedDateTime: String?
    var cachedISO8601: String?
    var cachedTimestamp: String?

    func appendChecked(_ chunk: String) throws {
      let chunkBytes = chunk.utf8.count
      guard chunkBytes <= maxBytes - outputBytes else {
        throw ExpandFailure.outputTooLarge
      }
      if chunk.utf8.contains(0) {
        throw ExpandFailure.nulCharacter
      }
      output.append(chunk)
      outputBytes += chunkBytes
    }

    let maxTokenNameLength = 9 // "clipboard".count
    var index = body.startIndex
    while index < body.endIndex {
      let ch = body[index]
      if ch == "{" {
        let nameStart = body.index(after: index)
        var scan = nameStart
        var scanned = 0
        var closeIndex: String.Index?
        while scan < body.endIndex && scanned <= maxTokenNameLength {
          let sCh = body[scan]
          if sCh == "}" {
            closeIndex = scan
            break
          }
          if sCh == "{" {
            break
          }
          scan = body.index(after: scan)
          scanned += 1
        }

        if let close = closeIndex {
          let token = String(body[nameStart..<close])
          let replacement: String?
          switch token {
          case "date":
            if cachedDate == nil {
              cachedDate = formatDate(now, format: "yyyy-MM-dd", timeZone: timeZone)
            }
            replacement = cachedDate
          case "time":
            if cachedTime == nil {
              cachedTime = formatDate(now, format: "HH:mm:ss", timeZone: timeZone)
            }
            replacement = cachedTime
          case "datetime":
            if cachedDateTime == nil {
              cachedDateTime = formatDate(now, format: "yyyy-MM-dd HH:mm:ss", timeZone: timeZone)
            }
            replacement = cachedDateTime
          case "iso8601":
            if cachedISO8601 == nil {
              cachedISO8601 = formatISO8601(now, timeZone: timeZone)
            }
            replacement = cachedISO8601
          case "ts":
            if cachedTimestamp == nil {
              cachedTimestamp = String(Int64(now.timeIntervalSince1970))
            }
            replacement = cachedTimestamp
          case "uuid":
            replacement = uuidProvider()
          case "clipboard":
            replacement = clipboardText ?? ""
          default:
            replacement = nil
          }

          if let replacement {
            try appendChecked(replacement)
            index = body.index(after: close)
            continue
          }
        }
      }

      try appendChecked(String(ch))
      index = body.index(after: index)
    }

    guard !output.isEmpty else { throw ExpandFailure.emptyOutput }
    guard outputBytes <= maxBytes else { throw ExpandFailure.outputTooLarge }
    guard !output.utf8.contains(0) else { throw ExpandFailure.nulCharacter }
    guard ClipboardSecretScanner.shared.firstMatch(in: output) == nil else {
      throw ExpandFailure.credentialDetected
    }
    return output
  }

  public static func filter(_ snippets: [TextSnippet], query: String) -> [TextSnippet] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return snippets }
    let needle = trimmed.lowercased()

    var scored: [(snippet: TextSnippet, rank: Int, originalIndex: Int)] = []
    for (idx, snippet) in snippets.enumerated() {
      let lowerKeyword = snippet.keyword.lowercased()
      let lowerName = snippet.name.lowercased()

      let rank: Int?
      if !lowerKeyword.isEmpty && lowerKeyword == needle {
        rank = 0
      } else if !lowerKeyword.isEmpty && lowerKeyword.hasPrefix(needle) {
        rank = 1
      } else if lowerName.hasPrefix(needle) {
        rank = 2
      } else if lowerName.contains(needle) {
        rank = 3
      } else if snippet.tags.contains(where: { $0.lowercased().contains(needle) }) {
        rank = 4
      } else if !lowerKeyword.isEmpty && lowerKeyword.contains(needle) {
        rank = 5
      } else if snippet.body.lowercased().contains(needle) {
        rank = 6
      } else {
        rank = nil
      }

      if let rank {
        scored.append((snippet, rank, idx))
      }
    }

    return scored
      .sorted { lhs, rhs in
        if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        return lhs.originalIndex < rhs.originalIndex
      }
      .map(\.snippet)
  }

  // MARK: - Validation helpers

  private static func isValidDisplayText(_ value: String, maxCharacters: Int) -> Bool {
    let count = value.count
    guard count >= 1, count <= maxCharacters else { return false }
    guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    return !containsControlCharacter(value)
  }

  private static func isValidKeyword(_ value: String) -> Bool {
    let bytes = value.utf8
    guard bytes.count <= maxKeywordCharacters else { return false }
    for byte in bytes {
      let isLower = (0x61...0x7A).contains(byte)
      let isDigit = (0x30...0x39).contains(byte)
      let isPunct = byte == 0x2E || byte == 0x5F || byte == 0x2D // . _ -
      if !(isLower || isDigit || isPunct) {
        return false
      }
    }
    return true
  }

  private static func isValidBody(_ value: String) -> Bool {
    let bytes = value.utf8
    guard bytes.count >= 1, bytes.count <= maxBodyBytes else { return false }
    return !bytes.contains(0)
  }

  private static func containsControlCharacter(_ value: String) -> Bool {
    value.unicodeScalars.contains { scalar in
      scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value)
    }
  }

  // MARK: - Formatting helpers

  private static func formatDate(_ date: Date, format: String, timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = format
    return formatter.string(from: date)
  }

  private static func formatISO8601(_ date: Date, timeZone: TimeZone) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = timeZone
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: date)
  }
}
