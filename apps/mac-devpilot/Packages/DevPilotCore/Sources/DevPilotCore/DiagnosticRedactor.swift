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
    let bytes = Array(text.utf8)
    var output: [UInt8] = []
    output.reserveCapacity(bytes.count)
    var lineStart = 0
    while lineStart < bytes.count {
      let lineEnd = bytes[lineStart...].firstIndex(of: 0x0A) ?? bytes.count
      let contentEnd = bytes[lineStart..<lineEnd].last == 0x0D ? lineEnd - 1 : lineEnd
      var i = lineStart
      var redacted = false
      while i < contentEnd {
        guard isASCIIKeyStart(bytes[i]), i == lineStart || !isKeyByte(bytes[i - 1]) else {
          i += 1
          continue
        }
        let keyStart = i
        while i < contentEnd, isKeyByte(bytes[i]) { i += 1 }
        var separator = i
        while separator < contentEnd,
          bytes[separator] == 32 || bytes[separator] == 9 || bytes[separator] == 34
            || bytes[separator] == 39 || bytes[separator] == 92
        {
          separator += 1
        }
        guard separator < contentEnd, bytes[separator] == 58 || bytes[separator] == 61 else {
          continue
        }
        let key = String(decoding: bytes[keyStart..<i], as: UTF8.self).lowercased()
        guard sensitiveKey(key) else { continue }
        var valueStart = separator + 1
        while valueStart < contentEnd, bytes[valueStart] == 32 || bytes[valueStart] == 9 {
          valueStart += 1
        }
        output.append(contentsOf: bytes[lineStart..<valueStart])
        output.append(contentsOf: Self.redactedBytes)
        redacted = true
        break
      }
      if !redacted {
        output.append(contentsOf: bytes[lineStart..<lineEnd])
      } else {
        output.append(contentsOf: bytes[contentEnd..<lineEnd])
      }
      if lineEnd < bytes.count {
        output.append(0x0A)
      }
      lineStart = lineEnd + (lineEnd < bytes.count ? 1 : 0)
    }
    return String(decoding: output, as: UTF8.self)
  }

  private static let redactedBytes = Array("<redacted>".utf8)

  private static func isASCIIKeyStart(_ byte: UInt8) -> Bool {
    (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
  }

  private static func isKeyByte(_ byte: UInt8) -> Bool {
    (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 95 || byte == 45
  }

  private static func sensitiveKey(_ key: String) -> Bool {
    [
      "api_key", "api-key", "apikey", "access_token", "access-token", "accesstoken",
      "refresh_token", "refresh-token", "refreshtoken", "token", "secret", "password",
      "session", "key",
    ].contains { key == $0 || key.hasSuffix($0) }
  }

  private static func redactURLs(in text: String) -> String {
    let bytes = Array(text.utf8)
    var output: [UInt8] = []
    output.reserveCapacity(bytes.count)
    var i = 0
    while i < bytes.count {
      guard isASCIIKeyStart(bytes[i]), i == 0 || !isSchemeByte(bytes[i - 1]) else {
        output.append(bytes[i])
        i += 1
        continue
      }
      let schemeStart = i
      while i < bytes.count, isSchemeByte(bytes[i]) { i += 1 }
      guard i + 2 < bytes.count, bytes[i] == 58, bytes[i + 1] == 47, bytes[i + 2] == 47 else {
        output.append(contentsOf: bytes[schemeStart..<i])
        continue
      }
      let authorityStart = i + 3
      var authorityEnd = authorityStart
      while authorityEnd < bytes.count, !isURLBoundary(bytes[authorityEnd]) {
        authorityEnd += 1
      }
      output.append(contentsOf: bytes[schemeStart..<authorityStart])
      if let at = bytes[authorityStart..<authorityEnd].lastIndex(of: 64) {
        output.append(contentsOf: Self.redactedBytes)
        output.append(contentsOf: bytes[(at + 1)..<authorityEnd])
      } else {
        output.append(contentsOf: bytes[authorityStart..<authorityEnd])
      }
      i = authorityEnd
      while i < bytes.count, bytes[i] != 63, bytes[i] != 35, !isWhitespace(bytes[i]) {
        output.append(bytes[i])
        i += 1
      }
      if i < bytes.count, bytes[i] == 63 {
        let queryStart = i
        var queryEnd = i + 1
        while queryEnd < bytes.count, bytes[queryEnd] != 35, !isWhitespace(bytes[queryEnd]) {
          queryEnd += 1
        }
        if queryEnd > queryStart + 1 {
          output.append(contentsOf: Self.redactedBytes)
          i = queryEnd
        } else {
          output.append(63)
          i += 1
        }
      }
    }
    return String(decoding: output, as: UTF8.self)
  }

  private static func isSchemeByte(_ byte: UInt8) -> Bool {
    isKeyByte(byte) || byte == 43 || byte == 46
  }

  private static func isURLBoundary(_ byte: UInt8) -> Bool {
    byte == 47 || byte == 63 || byte == 35 || isWhitespace(byte)
  }

  private static func isWhitespace(_ byte: UInt8) -> Bool {
    byte == 32 || byte == 9 || byte == 10 || byte == 13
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
