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
    for pattern in [
      #"(?i)(authorization\s*:\s*(?:bearer\s+|basic\s+)?)[^\s\r\n]+"#,
      #"(?i)((?:set-cookie|cookie)\s*:\s*)[^\r\n]+"#,
      #"(?im)((?:\\?[\"']?(?:(?:[a-z][a-z0-9_-]*)(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|session|key)|api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|session|key)\\?[\"']?)\s*(?:=|:)\s*)[^\r\n]*"#,
      #"([a-zA-Z][a-zA-Z0-9+.-]*://)[^/@\s]+@"#,
      #"([a-zA-Z][a-zA-Z0-9+.-]*://[^\s?#]+)\?[^\s#]+"#,
    ] {
      result = replace(pattern: pattern, in: result)
    }
    return result
  }

  private static func completeLines(in text: String, dropFinalLine: Bool) -> (
    text: String, dropped: Bool
  ) {
    guard dropFinalLine else { return (text, false) }
    guard let boundary = text.lastIndex(of: "\n") else { return ("", true) }
    return (String(text[...boundary]), true)
  }

  private static func replace(pattern: String, in text: String) -> String {
    guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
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
