import Foundation

public enum ClipboardSplitDelimiter: Equatable, Hashable, Sendable {
  case newline
  case comma
  case semicolon
  case tab
  case custom(String)

  public var title: String {
    switch self {
    case .newline: "换行"
    case .comma: "逗号"
    case .semicolon: "分号"
    case .tab: "制表符"
    case .custom(let separator): "自定义（\(separator)）"
    }
  }
}

public struct ClipboardSplitResult: Equatable, Sendable {
  public let segments: [String]
  public let skippedEmptyCount: Int
  public let skippedSecretCount: Int
  public let truncatedCount: Int

  public init(
    segments: [String],
    skippedEmptyCount: Int,
    skippedSecretCount: Int,
    truncatedCount: Int
  ) {
    self.segments = segments
    self.skippedEmptyCount = skippedEmptyCount
    self.skippedSecretCount = skippedSecretCount
    self.truncatedCount = truncatedCount
  }
}

public enum ClipboardQueueSplitter {
  public static let maximumInputBytes = ClipboardCapturePolicy.maximumTextBytes
  public static let maximumItems = 50

  public static func split(
    _ text: String,
    delimiter: ClipboardSplitDelimiter,
    maxItems: Int = 50,
    trimWhitespace: Bool = true
  ) -> ClipboardSplitResult? {
    guard !text.isEmpty,
      text.utf8.count <= maximumInputBytes,
      !text.utf8.contains(0)
    else { return nil }

    let rawParts: [String]
    switch delimiter {
    case .newline:
      rawParts = splitNewlines(text)
    case .comma:
      rawParts = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    case .semicolon:
      rawParts = text.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
    case .tab:
      rawParts = text.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    case .custom(let separator):
      guard !separator.isEmpty, !separator.utf8.contains(0) else { return nil }
      rawParts = text.components(separatedBy: separator)
    }

    var skippedEmptyCount = 0
    var skippedSecretCount = 0
    var safeSegments: [String] = []
    safeSegments.reserveCapacity(rawParts.count)

    for raw in rawParts {
      let segment = trimWhitespace ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
      if segment.isEmpty {
        skippedEmptyCount += 1
        continue
      }
      if ClipboardSecretScanner.shared.firstMatch(in: segment) != nil {
        skippedSecretCount += 1
        continue
      }
      safeSegments.append(segment)
    }

    let limit = min(max(0, maxItems), maximumItems)
    let truncatedCount = max(0, safeSegments.count - limit)
    let segments = Array(safeSegments.prefix(limit))

    return ClipboardSplitResult(
      segments: segments,
      skippedEmptyCount: skippedEmptyCount,
      skippedSecretCount: skippedSecretCount,
      truncatedCount: truncatedCount
    )
  }

  private static func splitNewlines(_ text: String) -> [String] {
    var parts: [String] = []
    var start = text.startIndex
    for index in text.indices where text[index].isNewline {
      parts.append(String(text[start..<index]))
      start = text.index(after: index)
    }
    parts.append(String(text[start...]))
    return parts
  }
}
