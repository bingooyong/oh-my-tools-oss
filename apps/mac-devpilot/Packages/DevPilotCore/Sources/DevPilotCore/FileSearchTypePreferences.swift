import Foundation

public enum FileSearchTypeGroup: String, CaseIterable, Codable, Sendable {
  case text, code, data, office, image, media, archive, extensionless

  public var title: String {
    switch self {
    case .text: "文本"
    case .code: "代码"
    case .data: "数据"
    case .office: "办公与 PDF"
    case .image: "图片"
    case .media: "音视频"
    case .archive: "压缩包"
    case .extensionless: "无扩展名"
    }
  }

  public var extensions: [String] {
    switch self {
    case .text: ["txt", "md", "markdown", "rtf", "log", "rst", "tex"]
    case .code:
      [
        "swift", "py", "js", "ts", "jsx", "tsx", "vue", "html", "css", "go", "rs", "java", "c", "h",
        "cpp", "rb", "sh", "zsh", "sql",
      ]
    case .data: ["json", "jsonl", "csv", "tsv", "xml", "yaml", "yml", "toml", "plist"]
    case .office:
      [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "odt",
        "ods", "odp",
      ]
    case .image: ["png", "jpg", "jpeg", "heic", "gif", "webp", "svg", "bmp", "tif", "tiff", "avif"]
    case .media: ["mp3", "wav", "aac", "flac", "m4a", "mp4", "mov", "mkv", "avi", "webm", "m4v"]
    case .archive: ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "xz", "zst"]
    case .extensionless: [""]
    }
  }
}

public struct FileSearchTypePreferences: Equatable, Sendable, Codable {
  public var groups: Set<FileSearchTypeGroup>
  public let custom: Set<String>

  public init() {
    groups = []
    custom = []
  }

  public init(groups: Set<FileSearchTypeGroup>, customText: String) throws {
    guard customText.utf8.count <= 4096 else { throw FileSearchQueryError.invalidText }
    let parts = customText.split { $0.isWhitespace || ",，、;；".contains($0) }
    try self.init(groups: groups, custom: Set(parts.map(String.init)))
  }

  private init(groups: Set<FileSearchTypeGroup>, custom: Set<String>) throws {
    self.groups = groups
    self.custom = try Self.normalized(custom, limit: 32, allowEmpty: false)
  }

  static func normalized(_ values: Set<String>, limit: Int = 256, allowEmpty: Bool = true) throws
    -> Set<String>
  {
    guard values.count <= limit else { throw FileSearchQueryError.invalidText }
    return try Set(
      values.map { value in
        if value.isEmpty && allowEmpty { return "" }
        guard value.utf8.count <= 128 else { throw FileSearchQueryError.invalidText }
        let folded = FileSearchPath.fold(value)
        let ext = folded.hasPrefix(".") ? String(folded.dropFirst()) : folded
        guard (1...32).contains(ext.utf8.count),
          ext.allSatisfy({
            $0.isLetter || $0.isNumber || "_+-".contains($0)
          })
        else { throw FileSearchQueryError.invalidText }
        return ext
      })
  }

  // An empty set means all eligible files. The empty string matches extensionless files only.
  public var fileExtensions: Set<String> { custom.union(groups.flatMap(\.extensions)) }
  public var customText: String { custom.sorted().joined(separator: ", ") }
  public var summary: String {
    var names = FileSearchTypeGroup.allCases.filter(groups.contains).map(\.title)
    if !custom.isEmpty { names.append("自定义 \(custom.count) 种") }
    return names.isEmpty ? "全部类型" : names.joined(separator: "、")
  }

  private enum CodingKeys: CodingKey { case groups, custom }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      groups: container.decode(Set<FileSearchTypeGroup>.self, forKey: .groups),
      custom: container.decode(Set<String>.self, forKey: .custom))
  }
}
