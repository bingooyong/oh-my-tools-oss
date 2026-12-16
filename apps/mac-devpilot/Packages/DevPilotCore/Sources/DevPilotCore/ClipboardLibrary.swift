import Foundation

public enum ClipboardContentCategory: String, CaseIterable, Sendable {
  case text, link, code, color, image

  public var title: String {
    switch self {
    case .text: "文本"
    case .link: "链接"
    case .code: "代码"
    case .color: "颜色"
    case .image: "图片"
    }
  }

  static func classify(_ text: String) -> Self {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.hasPrefix("#"), [4, 5, 7, 9].contains(value.utf8.count),
      value.dropFirst().allSatisfy(\.isHexDigit)
    {
      return .color
    }
    let prefix = value.prefix(8).lowercased()
    if prefix.hasPrefix("https://") || prefix.hasPrefix("http://"),
      value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
      let url = URL(string: value, encodingInvalidCharacters: false), url.host?.isEmpty == false
    {
      return .link
    }
    if value.hasPrefix("```") || value.hasPrefix("#!/") { return .code }
    if value.hasPrefix("{") || value.hasPrefix("["),
      (try? JSONSerialization.jsonObject(with: Data(value.utf8))) != nil
    {
      return .code
    }
    let opening = value.prefix(128)
    if [
      "func ", "class ", "struct ", "def ", "function ", "const ", "let ", "var ", "import ",
      "public func ", "private func ",
    ].contains(where: { opening.hasPrefix($0) }),
      opening.contains(where: { "{(=;".contains($0) }) || value.contains("\n")
    {
      return .code
    }
    if opening.lowercased().hasPrefix("select "), value.localizedCaseInsensitiveContains(" from ") {
      return .code
    }
    return .text
  }
}

extension ClipboardEntry {
  public var sourceKey: String { sourceBundleID?.lowercased() ?? "" }
}

struct ClipboardPageFilter: Equatable {
  let query: String
  let pinnedOnly: Bool
  var kind: ClipboardEntryKind?
  var category: ClipboardContentCategory? = nil
  var sourceKey: String? = nil
  var since: Date? = nil
  var favoritesOnly: Bool = false
  var group: String? = nil
  var tag: String? = nil

  var needsMetadataMatch: Bool {
    favoritesOnly || group != nil || tag != nil || !query.isEmpty
  }

  func matches(_ entry: ClipboardEntry) -> Bool {
    (!pinnedOnly || entry.isPinned)
      && (kind == nil || kind == entry.kind)
      && (category == nil || category == entry.category)
      && (sourceKey == nil || sourceKey == entry.sourceKey)
      && (since.map { entry.copiedAt >= $0 } ?? true)
      && matchesMetadata(entry)
  }

  func matchesMetadata(_ entry: ClipboardEntry) -> Bool {
    (!favoritesOnly || entry.annotation.isFavorite)
      && (group == nil || group == entry.annotation.group)
      && (tag.map(entry.annotation.tags.contains) ?? true)
      && (query.isEmpty || ClipboardCapturePolicy.matchesSearch(entry.searchableText, query: query))
  }
}

public struct ClipboardDiskUsage: Equatable, Sendable {
  public let fileBytes: Int
  public let allocatedBytes: Int
  public let reusableBytes: Int
  public let fileURL: URL
}

public struct ClipboardUsage: Equatable, Sendable {
  public struct Total: Equatable, Sendable {
    public private(set) var count = 0
    public private(set) var bytes = 0

    fileprivate mutating func add(_ entry: ClipboardEntry) {
      count += 1
      bytes += entry.contentBytes
    }
  }

  public private(set) var all = Total()
  public private(set) var saved = Total()
  public private(set) var pinned = Total()
  public private(set) var categories: [ClipboardContentCategory: Total] = [:]
  public private(set) var sources: [String: Total] = [:]

  public init(_ entries: [ClipboardEntry]) {
    for entry in entries {
      all.add(entry)
      if entry.isPersisted { saved.add(entry) }
      if entry.isPinned { pinned.add(entry) }
      categories[entry.category, default: Total()].add(entry)
      sources[entry.sourceKey, default: Total()].add(entry)
    }
  }
}

public struct ClipboardRetentionPreview: Sendable, Equatable {
  public let retention: ClipboardRetention
  let removals: Set<UUID>
  public let bytes: Int
  public var count: Int { removals.count }
}
