import Foundation

public struct DiagnosticPreview: Codable, Equatable, Sendable {
  public let text: String
  public let requiresUserPreview: Bool
  public let droppedIncompleteTail: Bool

  public init(text: String, requiresUserPreview: Bool = true, droppedIncompleteTail: Bool = false) {
    self.text = text
    self.requiresUserPreview = requiresUserPreview
    self.droppedIncompleteTail = droppedIncompleteTail
  }
}

/// Best-effort redaction for diagnostic drafts. Unknown secret formats still require user preview.
public struct DiagnosticRedactor: Sendable {
  private static let maximumInputBytes = 65_536
  private static let maximumKnownSecretCount = 128
  private static let maximumKnownSecretBytesPerValue = 8_192
  private static let maximumKnownSecretBytes = 65_536
  private static let headerPatterns: [NSRegularExpression] = [
    #"(?i)(authorization\s*:\s*(?:bearer\s++|basic\s++)?)[^\s\r\n]++"#,
    #"(?i)((?:set-cookie|cookie)\s*:\s*)[^\r\n]++"#,
  ].compactMap { try? NSRegularExpression(pattern: $0) }
  private let knownSecrets: [String]
  private let omitOutputForRedactionCapacity: Bool

  public init(knownSecrets: [String] = []) {
    let nonEmptySecrets = knownSecrets.filter { !$0.isEmpty }
    let totalBytes = nonEmptySecrets.reduce(into: 0) { $0 += $1.utf8.count }
    omitOutputForRedactionCapacity =
      nonEmptySecrets.count > Self.maximumKnownSecretCount
      || nonEmptySecrets.contains { $0.utf8.count > Self.maximumKnownSecretBytesPerValue }
      || totalBytes > Self.maximumKnownSecretBytes
    self.knownSecrets = omitOutputForRedactionCapacity ? [] : nonEmptySecrets
  }

  public func redact(_ input: String, truncated: Bool = false) -> DiagnosticPreview {
    guard !omitOutputForRedactionCapacity else {
      return DiagnosticPreview(text: "<diagnostic output omitted: redaction capacity exceeded>")
    }
    let bounded = String(decoding: input.utf8.prefix(Self.maximumInputBytes), as: UTF8.self)
    let wasBounded = input.utf8.count > Self.maximumInputBytes
    let text = Self.completeLines(in: bounded, dropFinalLine: truncated || wasBounded)
    return DiagnosticPreview(
      text: Self.redact(text.text, knownSecrets: knownSecrets), droppedIncompleteTail: text.dropped)
  }

  public func redactOutput(_ data: Data, truncated: Bool) -> DiagnosticPreview {
    redact(
      String(decoding: data.prefix(Self.maximumInputBytes), as: UTF8.self),
      truncated: truncated || data.count > Self.maximumInputBytes)
  }

  private static func redact(_ text: String, knownSecrets: [String]) -> String {
    var result = text
    for secret in knownSecrets.sorted(by: { $0.utf8.count > $1.utf8.count }) {
      result = result.replacingOccurrences(of: secret, with: "<redacted>")
    }
    for expression in Self.headerPatterns {
      result = replace(expression: expression, in: result)
    }
    result = redactKeyValues(in: result)
    result = redactURLs(in: result)
    return result
  }

  private static func redactKeyValues(in text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      let bytes = Array(line.utf8)
      var i = 0
      while i < bytes.count {
        while i < bytes.count, !isKeyByte(bytes[i]) { i += 1 }
        let start = i
        while i < bytes.count, isKeyByte(bytes[i]) { i += 1 }
        guard i > start else { continue }
        var separator = i
        while separator < bytes.count, bytes[separator] == 32 || bytes[separator] == 9 || bytes[separator] == 34 || bytes[separator] == 39 || bytes[separator] == 92 { separator += 1 }
        guard separator < bytes.count, bytes[separator] == 58 || bytes[separator] == 61 else { continue }
        let key = String(decoding: bytes[start..<i], as: UTF8.self).lowercased().replacingOccurrences(of: "-", with: "_")
        let normalized = key.split(separator: "_").joined(separator: "_")
        guard ["api_key", "apikey", "access_token", "accesstoken", "refresh_token", "refreshtoken", "token", "secret", "password", "session", "key"].contains(normalized) || normalized.hasSuffix("_api_key") else { continue }
        var prefixEnd = separator + 1
        while prefixEnd < bytes.count, bytes[prefixEnd] == 32 || bytes[prefixEnd] == 9 { prefixEnd += 1 }
        return String(decoding: bytes[..<prefixEnd], as: UTF8.self) + "<redacted>"
      }
      return String(line)
    }.joined(separator: "\n")
  }

  private static func isKeyByte(_ byte: UInt8) -> Bool {
    (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 95 || byte == 45
  }

  private static func redactURLs(in text: String) -> String {
    var output = String(); output.reserveCapacity(text.utf8.count)
    let bytes = Array(text.utf8); var i = 0
    while i < bytes.count {
      guard isKeyByte(bytes[i]), (i == 0 || !isKeyByte(bytes[i - 1])) else { output.append(Character(UnicodeScalar(bytes[i]))); i += 1; continue }
      let start = i; while i < bytes.count, isSchemeByte(bytes[i]) { i += 1 }
      guard i + 2 < bytes.count, bytes[i] == 58, bytes[i + 1] == 47, bytes[i + 2] == 47 else { output.append(Character(UnicodeScalar(bytes[start]))); i = start + 1; continue }
      let authorityStart = i + 3; var end = authorityStart
      while end < bytes.count, bytes[end] > 32, bytes[end] != 47, bytes[end] != 63, bytes[end] != 35 { end += 1 }
      let authority = Array(bytes[authorityStart..<end])
      output.append(contentsOf: String(decoding: Array(bytes[start..<authorityStart]), as: UTF8.self))
      if let at = authority.lastIndex(of: 64) { output.append(contentsOf: String(decoding: authority[(at + 1)...], as: UTF8.self)) } else { output.append(contentsOf: String(decoding: authority, as: UTF8.self)) }
      i = end
      while i < bytes.count, bytes[i] != 32, bytes[i] != 10, bytes[i] != 13, bytes[i] != 9, bytes[i] != 63 { output.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
      if i < bytes.count, bytes[i] == 63 { while i < bytes.count, bytes[i] != 35, bytes[i] > 32 { i += 1 }; output.append("?<redacted>") }
    }
    return output
  }

  private static func isSchemeByte(_ byte: UInt8) -> Bool {
    isKeyByte(byte) || byte == 43 || byte == 46
  }

  private static func completeLines(in text: String, dropFinalLine: Bool) -> (
    text: String, dropped: Bool
  ) {
    guard dropFinalLine else { return (text, false) }
    guard let boundary = text.lastIndex(of: "\n") else { return ("", true) }
    return (String(text[...boundary]), true)
  }

  private static func replace(expression: NSRegularExpression, in text: String) -> String {
    let range = NSRange(text.startIndex..., in: text)
    let matches = expression.matches(in: text, range: range)
    var result = text
    for match in matches.reversed() {
      guard let fullRange = Range(match.range, in: result) else { continue }
      let replacement: String
      if match.numberOfRanges > 1, let prefixRange = Range(match.range(at: 1), in: result) {
        replacement = String(result[prefixRange]) + "<redacted>"
      } else {
        replacement = "<redacted>"
      }
      result.replaceSubrange(fullRange, with: replacement)
    }
    return result
  }
}
