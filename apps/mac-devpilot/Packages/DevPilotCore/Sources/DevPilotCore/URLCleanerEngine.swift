import Foundation

public struct URLCleanerResult: Equatable, Sendable {
  public let original: String
  public let cleaned: String
  public let removedParameters: [String]

  public var didChange: Bool {
    !removedParameters.isEmpty && original != cleaned
  }

  public init(original: String, cleaned: String, removedParameters: [String]) {
    self.original = original
    self.cleaned = cleaned
    self.removedParameters = removedParameters
  }
}

public enum URLCleanerEngine {
  public static let maxInputBytes = 8_192
  public static let maxExtraTrackingParameters = 100

  public static let trackingExactNames: Set<String> = [
    "fbclid", "gclid", "gclsrc", "dclid", "msclkid", "yclid", "twclid", "igshid",
    "mc_cid", "mc_eid", "vd_source", "share_source", "share_medium", "share_session_id",
    "share_from", "share_tag", "_hsenc", "_hsmi", "hsctatracking", "mkt_tok",
    "ref_src", "ref_url", "rb_clickid", "oly_anon_id", "oly_enc_id", "vero_id",
    "s_kwcid", "wickedid", "__s", "__twitter_impression",
  ]

  public static let trackingPrefixes: [String] = ["utm_"]

  public static let domainScopedTracking: [String: Set<String>] = [
    "si": ["youtube.com", "youtu.be", "open.spotify.com"],
    "spm": ["taobao.com", "tmall.com", "alicdn.com", "alipay.com", "bilibili.com"],
  ]

  public static func isCommand(_ rawInput: String) -> Bool {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return trimmed.hasPrefix("cleanurl ") || trimmed.hasPrefix("/cleanurl ")
  }

  public static func extractArgument(_ rawInput: String) -> String? {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    let prefixLength: Int
    if lower.hasPrefix("/cleanurl ") {
      prefixLength = "/cleanurl ".count
    } else if lower.hasPrefix("cleanurl ") {
      prefixLength = "cleanurl ".count
    } else {
      return nil
    }
    let arg = String(trimmed.dropFirst(prefixLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    return arg.isEmpty ? nil : arg
  }

  /// Cleans tracking parameters using raw query-slice reconstruction so percent-encoding,
  /// `&&` empty segments, empty values, duplicates, flag parameters, `+`, and `#fragment`
  /// are preserved byte-for-byte.
  public static func clean(
    _ rawInput: String,
    extraTrackingParameters: Set<String> = []
  ) -> URLCleanerResult? {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= maxInputBytes else {
      return nil
    }
    guard !trimmed.utf8.contains(where: { $0 <= 0x20 || $0 == 0x7F }),
      !trimmed.unicodeScalars.contains(where: {
        CharacterSet.whitespacesAndNewlines.contains($0)
          || CharacterSet.controlCharacters.contains($0)
      })
    else {
      return nil
    }

    let normalizedExtras = normalizeExtraParameters(extraTrackingParameters)

    // Split fragment at first '#' (preserve verbatim).
    let beforeFragment: String
    let fragmentSuffix: String
    if let hashIndex = trimmed.firstIndex(of: "#") {
      beforeFragment = String(trimmed[..<hashIndex])
      fragmentSuffix = String(trimmed[hashIndex...])
    } else {
      beforeFragment = trimmed
      fragmentSuffix = ""
    }

    // Split query at first '?'.
    let basePart: String
    let rawQuery: String?
    if let qIndex = beforeFragment.firstIndex(of: "?") {
      basePart = String(beforeFragment[..<qIndex])
      rawQuery = String(beforeFragment[beforeFragment.index(after: qIndex)...])
    } else {
      basePart = beforeFragment
      rawQuery = nil
    }

    guard let lowerHost = validatedHost(fromBaseURL: basePart) else {
      return nil
    }

    guard let rawQuery, !rawQuery.isEmpty else {
      return URLCleanerResult(original: trimmed, cleaned: trimmed, removedParameters: [])
    }

    let segments = rawQuery.split(separator: "&", omittingEmptySubsequences: false)
    var keptSegments: [String] = []
    var removedParameters: [String] = []

    for rawSegment in segments {
      let segment = String(rawSegment)
      if segment.isEmpty {
        keptSegments.append(segment)
        continue
      }

      let rawName: String
      if let eqIndex = segment.firstIndex(of: "=") {
        rawName = String(segment[..<eqIndex])
      } else {
        rawName = segment
      }

      guard let decodedName = strictSinglePassPercentDecode(rawName) else {
        // Conservatively keep segments whose parameter name contains invalid %ZZ escapes.
        keptSegments.append(segment)
        continue
      }

      let lowerName = decodedName.lowercased()
      if shouldStripParameter(
        lowerName: lowerName,
        lowerHost: lowerHost,
        extraTracking: normalizedExtras
      ) {
        removedParameters.append(decodedName)
      } else {
        keptSegments.append(segment)
      }
    }

    guard !removedParameters.isEmpty else {
      return URLCleanerResult(original: trimmed, cleaned: trimmed, removedParameters: [])
    }

    let cleaned: String
    if keptSegments.isEmpty {
      cleaned = basePart + fragmentSuffix
    } else {
      cleaned = basePart + "?" + keptSegments.joined(separator: "&") + fragmentSuffix
    }

    return URLCleanerResult(
      original: trimmed,
      cleaned: cleaned,
      removedParameters: removedParameters
    )
  }

  private static func validatedHost(fromBaseURL base: String) -> String? {
    let lower = base.lowercased()
    let afterScheme: Substring
    if lower.hasPrefix("https://") {
      afterScheme = base.dropFirst("https://".count)
    } else if lower.hasPrefix("http://") {
      afterScheme = base.dropFirst("http://".count)
    } else {
      return nil
    }

    let authority: Substring
    if let slashIndex = afterScheme.firstIndex(of: "/") {
      authority = afterScheme[..<slashIndex]
    } else {
      authority = afterScheme
    }

    guard !authority.isEmpty else { return nil }
    // Reject userinfo (`user@`, `user:pass@`, or bare `@`).
    guard !authority.contains("@") else { return nil }

    let hostPart: Substring
    if authority.hasPrefix("[") {
      guard let closeBracket = authority.firstIndex(of: "]") else {
        return nil
      }
      let inside = authority[authority.index(after: authority.startIndex)..<closeBracket]
      guard !inside.isEmpty, inside.contains(":") else {
        return nil
      }
      let afterBracket = authority[authority.index(after: closeBracket)...]
      if !afterBracket.isEmpty {
        guard afterBracket.hasPrefix(":"), isValidPort(afterBracket.dropFirst()) else {
          return nil
        }
      }
      hostPart = authority[...closeBracket]
    } else {
      if let colonIndex = authority.firstIndex(of: ":") {
        hostPart = authority[..<colonIndex]
        let port = authority[authority.index(after: colonIndex)...]
        guard isValidPort(port) else {
          return nil
        }
      } else {
        hostPart = authority
      }
    }

    guard !hostPart.isEmpty else { return nil }
    return hostPart.lowercased()
  }

  private static func isValidPort(_ port: Substring) -> Bool {
    guard !port.isEmpty, port.utf8.allSatisfy({ (48...57).contains($0) }),
      let value = Int(port),
      (1...65_535).contains(value)
    else {
      return false
    }
    return true
  }

  private static func normalizeExtraParameters(_ rawParameters: Set<String>) -> Set<String> {
    guard !rawParameters.isEmpty else { return [] }
    var normalizedSet = Set<String>()
    for raw in rawParameters {
      let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !normalized.isEmpty else { continue }
      guard !normalized.utf8.contains(where: { $0 <= 0x20 || $0 == 0x7F }),
        !normalized.unicodeScalars.contains(where: {
          CharacterSet.whitespacesAndNewlines.contains($0)
            || CharacterSet.controlCharacters.contains($0)
        })
      else { continue }
      normalizedSet.insert(normalized)
    }
    if normalizedSet.count <= maxExtraTrackingParameters {
      return normalizedSet
    }
    return Set(normalizedSet.sorted().prefix(maxExtraTrackingParameters))
  }

  private static func shouldStripParameter(
    lowerName: String,
    lowerHost: String,
    extraTracking: Set<String>
  ) -> Bool {
    if trackingExactNames.contains(lowerName) || extraTracking.contains(lowerName) {
      return true
    }
    for prefix in trackingPrefixes {
      if lowerName.hasPrefix(prefix), lowerName.count > prefix.count {
        return true
      }
    }
    if let domains = domainScopedTracking[lowerName] {
      let host = lowerHost.hasSuffix(".") ? String(lowerHost.dropLast()) : lowerHost
      return domains.contains(where: { host == $0 || host.hasSuffix("." + $0) })
    }
    return false
  }

  private static func strictSinglePassPercentDecode(_ input: String) -> String? {
    let bytes = Array(input.utf8)
    var output: [UInt8] = []
    output.reserveCapacity(bytes.count)
    var index = 0
    while index < bytes.count {
      let byte = bytes[index]
      if byte == 0x25 { // '%'
        guard index + 2 < bytes.count,
          let high = hexNibble(bytes[index + 1]),
          let low = hexNibble(bytes[index + 2])
        else {
          return nil
        }
        output.append((high << 4) | low)
        index += 3
      } else {
        output.append(byte)
        index += 1
      }
    }
    return String(bytes: output, encoding: .utf8)
  }

  private static func hexNibble(_ byte: UInt8) -> UInt8? {
    switch byte {
    case 0x30...0x39: byte - 0x30
    case 0x41...0x46: byte - 0x41 + 10
    case 0x61...0x66: byte - 0x61 + 10
    default: nil
    }
  }
}
