import Foundation

/// Local text transformations for clipboard history previews.
public enum ClipboardTextTransform: String, CaseIterable, Codable, Sendable {
  case trim
  case uppercase
  case lowercase
  case singleLine
  case collapseBlankLines
  case uniqueLines
  case jsonPretty
  case jsonCompact
  case urlEncode
  case urlDecode
  case base64Encode
  case base64Decode

  public var title: String {
    switch self {
    case .trim: "去除首尾空白"
    case .uppercase: "转为大写"
    case .lowercase: "转为小写"
    case .singleLine: "合并为单行"
    case .collapseBlankLines: "合并空行"
    case .uniqueLines: "去除重复行"
    case .jsonPretty: "美化 JSON"
    case .jsonCompact: "压缩 JSON"
    case .urlEncode: "URL 编码"
    case .urlDecode: "URL 解码"
    case .base64Encode: "Base64 编码"
    case .base64Decode: "Base64 解码"
    }
  }

  enum Failure: LocalizedError, Equatable, Sendable {
    case emptyInput
    case emptyOutput
    case inputTooLarge
    case outputTooLarge
    case nulCharacter
    case invalidJSON
    case jsonTooDeep
    case invalidURL
    case invalidBase64
    case invalidUTF8
    case credentialDetected

    var errorDescription: String? {
      switch self {
      case .emptyInput: "没有可转换的文本。"
      case .emptyOutput: "转换结果为空。"
      case .inputTooLarge: "原文超过 64 KiB，无法转换。"
      case .outputTooLarge: "转换结果超过 64 KiB。"
      case .nulCharacter: "文本含有 NUL 字符，无法转换。"
      case .invalidJSON: "JSON 语法无效。"
      case .jsonTooDeep: "JSON 嵌套超过 \(BuiltInToolsEngine.maxJSONDepth) 层。"
      case .invalidURL: "URL 百分号编码无效。"
      case .invalidBase64: "Base64 编码无效。"
      case .invalidUTF8: "解码结果不是有效的 UTF-8 文本。"
      case .credentialDetected: "解码结果疑似含有凭据，已阻止显示。"
      }
    }
  }

  private static let maximumBytes = ClipboardCapturePolicy.maximumTextBytes
  private static let urlUnreserved = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

  public func apply(_ text: String) throws -> String {
    guard !text.isEmpty else { throw Failure.emptyInput }
    guard text.utf8.count <= Self.maximumBytes else { throw Failure.inputTooLarge }
    guard !text.utf8.contains(0) else { throw Failure.nulCharacter }

    let output: String
    switch self {
    case .trim:
      output = text.trimmingCharacters(in: .whitespacesAndNewlines)
    case .uppercase:
      output = text.uppercased()
    case .lowercase:
      output = text.lowercased()
    case .singleLine:
      output = String(text.map { $0.isNewline ? " " : $0 })
    case .collapseBlankLines:
      output = Self.collapsingBlankLines(text)
    case .uniqueLines:
      output = Self.removingDuplicateLines(text)
    case .jsonPretty, .jsonCompact:
      output = try Self.formatJSON(text, pretty: self == .jsonPretty)
    case .urlEncode:
      guard let encoded = text.addingPercentEncoding(withAllowedCharacters: Self.urlUnreserved)
      else { throw Failure.invalidURL }
      output = encoded
    case .urlDecode:
      guard let decoded = text.removingPercentEncoding else { throw Failure.invalidURL }
      output = decoded
    case .base64Encode:
      output = Data(text.utf8).base64EncodedString()
    case .base64Decode:
      output = try Self.decodeBase64(text)
    }

    guard !output.isEmpty else { throw Failure.emptyOutput }
    guard output.utf8.count <= Self.maximumBytes else { throw Failure.outputTooLarge }
    guard !output.utf8.contains(0) else { throw Failure.nulCharacter }
    if self == .urlDecode || self == .base64Decode {
      guard ClipboardSecretScanner.shared.firstMatch(in: output) == nil else {
        throw Failure.credentialDetected
      }
    }
    return output
  }

  private static func collapsingBlankLines(_ text: String) -> String {
    var lines: [(content: Substring, separator: Character?)] = []
    var start = text.startIndex
    for index in text.indices where text[index].isNewline {
      lines.append((text[start..<index], text[index]))
      start = text.index(after: index)
    }
    if start < text.endIndex {
      lines.append((text[start...], nil))
    }

    var result = ""
    result.reserveCapacity(text.utf8.count)
    var index = 0
    while index < lines.count {
      let line = lines[index]
      if line.content.allSatisfy(\.isWhitespace) {
        var runEnd = index + 1
        while runEnd < lines.count && lines[runEnd].content.allSatisfy(\.isWhitespace) {
          runEnd += 1
        }
        if runEnd - index >= 2 {
          if let separator = line.separator {
            result.append(separator)
          }
        } else {
          result.append(contentsOf: line.content)
          if let separator = line.separator {
            result.append(separator)
          }
        }
        index = runEnd
      } else {
        result.append(contentsOf: line.content)
        if let separator = line.separator {
          result.append(separator)
        }
        index += 1
      }
    }
    return result
  }

  private static func removingDuplicateLines(_ text: String) -> String {
    var seen = Set<Data>()
    var start = text.startIndex
    var lastRetainedSeparator: Character?
    var result = ""
    for end in text.indices where text[end].isNewline {
      let line = text[start..<end]
      if seen.insert(Data(line.utf8)).inserted {
        if let separator = lastRetainedSeparator {
          appendLineSeparator(separator, to: &result)
        }
        result.append(contentsOf: line)
        lastRetainedSeparator = text[end]
      }
      start = text.index(after: end)
    }
    let finalLine = text[start...]
    if finalLine.isEmpty || seen.insert(Data(finalLine.utf8)).inserted {
      if let separator = lastRetainedSeparator {
        appendLineSeparator(
          finalLine.isEmpty ? text[text.index(before: start)] : separator, to: &result)
      }
      result.append(contentsOf: finalLine)
    }
    return result
  }

  private static func appendLineSeparator(_ separator: Character, to result: inout String) {
    // Removing a line can leave a CR and LF adjacent. Keep both line breaks.
    if result.last == "\r", separator == "\n" { result.append("\n") }
    result.append(separator)
  }

  private static func decodeBase64(_ text: String) throws -> String {
    let encoded = text.filter { !$0.isWhitespace }
    guard let bytes = BuiltInToolsEngine.decodeBase64Flexible(encoded) else {
      throw Failure.invalidBase64
    }
    let canonical = bytes.base64EncodedString()
    let urlSafe = canonical.replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
    let padding = CharacterSet(charactersIn: "=")
    guard
      encoded == canonical || encoded == canonical.trimmingCharacters(in: padding)
        || encoded == urlSafe || encoded == urlSafe.trimmingCharacters(in: padding)
    else { throw Failure.invalidBase64 }
    let decoded = String(decoding: bytes, as: UTF8.self)
    guard decoded.utf8.elementsEqual(bytes) else {
      throw Failure.invalidUTF8
    }
    return decoded
  }

  // Keep the original JSON tokens so formatting preserves number precision and duplicate keys.
  private static func formatJSON(_ text: String, pretty: Bool) throws -> String {
    var output: [UInt8] = []
    output.reserveCapacity(text.utf8.count)
    var depth = 0
    var inString = false
    var escaped = false
    var previous: UInt8?

    for byte in text.utf8 {
      if inString {
        if escaped {
          escaped = false
        } else if byte == 0x5C {  // \
          escaped = true
        } else if byte == 0x22 {  // "
          inString = false
          previous = byte
        }
      } else {
        switch byte {
        case 0x09, 0x0A, 0x0D, 0x20:
          continue
        case 0x7D, 0x5D:  // } ]
          guard previous != 0x2C else { throw Failure.invalidJSON }
          depth = max(0, depth - 1)
          if pretty, previous != 0x7B, previous != 0x5B {
            appendJSONIndent(to: &output, depth: depth)
          }
        default:
          if pretty, previous == 0x7B || previous == 0x5B || previous == 0x2C {
            appendJSONIndent(to: &output, depth: depth)
          }
          if pretty, previous == 0x3A { output.append(0x20) }
          if byte == 0x7B || byte == 0x5B {  // { [
            depth += 1
            guard depth <= BuiltInToolsEngine.maxJSONDepth else { throw Failure.jsonTooDeep }
          }
          inString = byte == 0x22
        }
        previous = byte
      }
      output.append(byte)
      guard output.count <= maximumBytes else { throw Failure.outputTooLarge }
    }

    // Validate the original because removing whitespace could merge invalid adjacent tokens.
    guard
      (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)) != nil
    else { throw Failure.invalidJSON }
    return String(decoding: output, as: UTF8.self)
  }

  private static func appendJSONIndent(to output: inout [UInt8], depth: Int) {
    output.append(0x0A)
    output.append(contentsOf: repeatElement(0x20, count: depth * 2))
  }
}
