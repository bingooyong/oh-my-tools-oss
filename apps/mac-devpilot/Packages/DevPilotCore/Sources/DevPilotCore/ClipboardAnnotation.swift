import Foundation

public struct ClipboardAnnotation: Equatable, Codable, Sendable {
  public var isFavorite: Bool
  public var group: String
  public var tags: [String]
  public var note: String
  public var ocrText: String

  public init(
    isFavorite: Bool = false, group: String = "", tags: [String] = [], note: String = "",
    ocrText: String = ""
  ) {
    self.isFavorite = isFavorite
    self.group = group
    self.tags = tags
    self.note = note
    self.ocrText = ocrText
  }

  // Bound scanning and serialized storage even when a grapheme contains many scalars.
  static let maximumTextBytes = ClipboardSecretScanner.maximumScanBytes
  static let maximumEncodedBytes = maximumTextBytes * 6 + 512

  func validatedStructure(for kind: ClipboardEntryKind) throws -> Self {
    guard tags.count <= 16 else { throw ClipboardHistoryError.invalidText }
    let fields = [group, note, ocrText] + tags
    guard fields.reduce(0, { $0 + $1.utf8.count }) <= Self.maximumTextBytes,
      note.count <= 2048, ocrText.utf8.count <= 16_384, ocrText.isEmpty || kind == .image
    else { throw ClipboardHistoryError.invalidText }

    var result = self
    result.group = group.trimmingCharacters(in: .whitespacesAndNewlines)
    result.tags = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard result.group.count <= 64,
      result.tags.allSatisfy({ !$0.isEmpty && $0.count <= 32 })
    else { throw ClipboardHistoryError.invalidText }

    return result
  }

  func validated(for kind: ClipboardEntryKind) throws -> Self {
    let result = try validatedStructure(for: kind)
    let fields = [result.group, result.note, result.ocrText] + result.tags
    // Scan each field independently so secret detection has no dependence on adjacent fields.
    if fields.contains(where: {
      !$0.isEmpty && ClipboardSecretScanner.shared.firstMatch(in: $0) != nil
    }) {
      throw ClipboardHistoryError.invalidText
    }
    return result
  }
}
