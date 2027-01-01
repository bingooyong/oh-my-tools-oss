import Foundation

public enum ClipboardColorFormat: String, CaseIterable, Sendable {
  case hex
  case rgb
  case rgba
  case hsl

  public var title: String {
    switch self {
    case .hex: "HEX"
    case .rgb: "RGB"
    case .rgba: "RGBA"
    case .hsl: "HSL"
    }
  }
}

public struct ClipboardColorContrastRating: Equatable, Sendable {
  public let ratio: Double
  public let passesAALarge: Bool
  public let passesAANormal: Bool
  public let passesAAALarge: Bool
  public let passesAAANormal: Bool
  public let badgeText: String

  public init(ratio: Double) {
    let normalized = ratio.isFinite ? max(ratio, 1.0) : 1.0
    self.ratio = normalized
    self.passesAALarge = normalized >= 3.0
    self.passesAANormal = normalized >= 4.5
    self.passesAAALarge = normalized >= 4.5
    self.passesAAANormal = normalized >= 7.0
    if self.passesAAANormal {
      self.badgeText = "AAA"
    } else if self.passesAANormal {
      self.badgeText = "AA"
    } else if self.passesAALarge {
      self.badgeText = "AA Large"
    } else {
      self.badgeText = "Fail"
    }
  }
}

public struct ClipboardParsedColor: Equatable, Sendable {
  public static let white = ClipboardParsedColor(
    red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0, hasExplicitAlpha: false
  )
  public static let black = ClipboardParsedColor(
    red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0, hasExplicitAlpha: false
  )

  public let red: Double
  public let green: Double
  public let blue: Double
  public let alpha: Double
  public let hasExplicitAlpha: Bool

  public init(
    red: Double,
    green: Double,
    blue: Double,
    alpha: Double = 1.0,
    hasExplicitAlpha: Bool = false
  ) {
    self.red = Self.clampUnit(red)
    self.green = Self.clampUnit(green)
    self.blue = Self.clampUnit(blue)
    self.alpha = Self.clampUnit(alpha)
    self.hasExplicitAlpha = hasExplicitAlpha
  }

  /// WCAG 2.1 relative luminance computed from linearized sRGB channels.
  public var relativeLuminance: Double {
    let r = Self.linearizeSRGB(red)
    let g = Self.linearizeSRGB(green)
    let b = Self.linearizeSRGB(blue)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }

  /// WCAG 2.1 contrast ratio in `[1.0, 21.0]`.
  public func contrastRatio(against other: ClipboardParsedColor) -> Double {
    let l1 = relativeLuminance
    let l2 = other.relativeLuminance
    let lighter = max(l1, l2)
    let darker = min(l1, l2)
    return (lighter + 0.05) / (darker + 0.05)
  }

  public func wcagRating(against other: ClipboardParsedColor) -> ClipboardColorContrastRating {
    ClipboardColorContrastRating(ratio: contrastRatio(against: other))
  }

  public var contrastOnWhite: ClipboardColorContrastRating {
    wcagRating(against: .white)
  }

  public var contrastOnBlack: ClipboardColorContrastRating {
    wcagRating(against: .black)
  }

  public var recommendedTextHex: String {
    contrastOnBlack.ratio >= contrastOnWhite.ratio ? "#000000" : "#FFFFFF"
  }

  private static func linearizeSRGB(_ channel: Double) -> Double {
    let clamped = clampUnit(channel)
    if clamped <= 0.04045 {
      return clamped / 12.92
    }
    return pow((clamped + 0.055) / 1.055, 2.4)
  }

  public func formatted(_ format: ClipboardColorFormat) -> String {
    let r = Self.toByte(red)
    let g = Self.toByte(green)
    let b = Self.toByte(blue)
    let a = Self.toByte(alpha)

    switch format {
    case .hex:
      if a < 255 {
        return String(format: "#%02X%02X%02X%02X", r, g, b, a)
      }
      return String(format: "#%02X%02X%02X", r, g, b)
    case .rgb:
      return "rgb(\(r), \(g), \(b))"
    case .rgba:
      return "rgba(\(r), \(g), \(b), \(Self.formatAlpha(alpha)))"
    case .hsl:
      let (h, s, l) = Self.rgbToHSL(red: red, green: green, blue: blue)
      let hue = (Int(h.rounded()) % 360 + 360) % 360
      let sat = Int((s * 100.0).rounded())
      let light = Int((l * 100.0).rounded())
      return "hsl(\(hue), \(sat)%, \(light)%)"
    }
  }

  private static func clampUnit(_ value: Double) -> Double {
    guard value.isFinite else { return 0.0 }
    return min(max(value, 0.0), 1.0)
  }

  private static func toByte(_ unit: Double) -> Int {
    min(max(Int((unit * 255.0).rounded()), 0), 255)
  }

  private static func formatAlpha(_ alpha: Double) -> String {
    let clamped = clampUnit(alpha)
    if clamped == 0.0 { return "0" }
    if clamped == 1.0 { return "1" }
    var text = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clamped)
    while text.hasSuffix("0") {
      text.removeLast()
    }
    if text.hasSuffix(".") {
      text.removeLast()
    }
    return text
  }

  private static func rgbToHSL(red: Double, green: Double, blue: Double) -> (Double, Double, Double) {
    let maxChannel = max(red, green, blue)
    let minChannel = min(red, green, blue)
    let delta = maxChannel - minChannel
    let lightness = (maxChannel + minChannel) / 2.0

    guard delta > 0 else {
      return (0.0, 0.0, lightness)
    }

    let denom = 1.0 - abs(2.0 * lightness - 1.0)
    let saturation = denom > 0 ? min(max(delta / denom, 0.0), 1.0) : 0.0
    let hue: Double
    if maxChannel == red {
      let segment = ((green - blue) / delta).truncatingRemainder(dividingBy: 6.0)
      hue = 60.0 * (segment < 0 ? segment + 6.0 : segment)
    } else if maxChannel == green {
      hue = 60.0 * ((blue - red) / delta + 2.0)
    } else {
      hue = 60.0 * ((red - green) / delta + 4.0)
    }
    return (hue, saturation, lightness)
  }
}

public enum ClipboardColorParser {
  public static let maxInputBytes = 128

  public static func parse(_ raw: String) -> ClipboardParsedColor? {
    guard raw.utf8.count <= maxInputBytes else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      !trimmed.utf8.contains(where: { $0 < 0x20 || $0 == 0x7F })
    else { return nil }

    if trimmed.hasPrefix("#") {
      return parseHex(trimmed)
    }
    return parseFunctional(trimmed)
  }

  private static func parseHex(_ value: String) -> ClipboardParsedColor? {
    let bytes = Array(value.utf8.dropFirst())
    switch bytes.count {
    case 3, 4:
      guard let r = hexNibble(bytes[0]),
        let g = hexNibble(bytes[1]),
        let b = hexNibble(bytes[2])
      else { return nil }
      if bytes.count == 4 {
        guard let a = hexNibble(bytes[3]) else { return nil }
        return ClipboardParsedColor(
          red: Double(r * 17) / 255.0,
          green: Double(g * 17) / 255.0,
          blue: Double(b * 17) / 255.0,
          alpha: Double(a * 17) / 255.0,
          hasExplicitAlpha: true
        )
      }
      return ClipboardParsedColor(
        red: Double(r * 17) / 255.0,
        green: Double(g * 17) / 255.0,
        blue: Double(b * 17) / 255.0
      )
    case 6, 8:
      guard let r = hexByte(bytes[0], bytes[1]),
        let g = hexByte(bytes[2], bytes[3]),
        let b = hexByte(bytes[4], bytes[5])
      else { return nil }
      if bytes.count == 8 {
        guard let a = hexByte(bytes[6], bytes[7]) else { return nil }
        return ClipboardParsedColor(
          red: Double(r) / 255.0,
          green: Double(g) / 255.0,
          blue: Double(b) / 255.0,
          alpha: Double(a) / 255.0,
          hasExplicitAlpha: true
        )
      }
      return ClipboardParsedColor(
        red: Double(r) / 255.0,
        green: Double(g) / 255.0,
        blue: Double(b) / 255.0
      )
    default:
      return nil
    }
  }

  private static func parseFunctional(_ value: String) -> ClipboardParsedColor? {
    guard value.hasSuffix(")"),
      let openIndex = value.firstIndex(of: "(")
    else { return nil }

    let name = value[..<openIndex].lowercased()
    guard name == "rgb" || name == "rgba" || name == "hsl" || name == "hsla" else {
      return nil
    }

    let innerStart = value.index(after: openIndex)
    let innerEnd = value.index(before: value.endIndex)
    let inner = value[innerStart..<innerEnd]
    guard !inner.contains("("), !inner.contains(")") else { return nil }

    let body = inner.trimmingCharacters(in: .whitespaces)
    guard !body.isEmpty else { return nil }

    let components: [String]
    let alphaToken: String?

    if body.contains(",") {
      guard !body.contains("/") else { return nil }
      let parts = body.split(separator: ",", omittingEmptySubsequences: false).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard parts.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isWhitespace) }) else {
        return nil
      }
      if name == "rgba" || name == "hsla" {
        guard parts.count == 4 else { return nil }
        components = Array(parts[0..<3])
        alphaToken = parts[3]
      } else {
        guard parts.count == 3 || parts.count == 4 else { return nil }
        components = Array(parts[0..<3])
        alphaToken = parts.count == 4 ? parts[3] : nil
      }
    } else {
      let slashParts = body.split(separator: "/", omittingEmptySubsequences: false)
      guard slashParts.count == 1 || slashParts.count == 2 else { return nil }
      let colorTokens = slashParts[0].split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
      guard colorTokens.count == 3 else { return nil }
      components = colorTokens

      if slashParts.count == 2 {
        let trimmedAlpha = slashParts[1].trimmingCharacters(in: .whitespaces)
        guard !trimmedAlpha.isEmpty, !trimmedAlpha.contains(where: \.isWhitespace) else {
          return nil
        }
        alphaToken = trimmedAlpha
      } else {
        if name == "rgba" || name == "hsla" {
          return nil
        }
        alphaToken = nil
      }
    }

    let alpha: Double
    let hasExplicitAlpha: Bool
    if let alphaToken {
      guard let parsedAlpha = parseAlpha(alphaToken) else { return nil }
      alpha = parsedAlpha
      hasExplicitAlpha = true
    } else {
      alpha = 1.0
      hasExplicitAlpha = false
    }

    if name == "rgb" || name == "rgba" {
      let percentFlags = components.map { $0.hasSuffix("%") }
      guard percentFlags.allSatisfy({ $0 == percentFlags[0] }) else { return nil }
      let isPercentage = percentFlags[0]
      guard let r = parseRGBChannel(components[0], isPercentage: isPercentage),
        let g = parseRGBChannel(components[1], isPercentage: isPercentage),
        let b = parseRGBChannel(components[2], isPercentage: isPercentage)
      else { return nil }
      return ClipboardParsedColor(
        red: r,
        green: g,
        blue: b,
        alpha: alpha,
        hasExplicitAlpha: hasExplicitAlpha
      )
    } else {
      guard let hue = parseHue(components[0]),
        let sat = parsePercentageUnit(components[1]),
        let light = parsePercentageUnit(components[2])
      else { return nil }
      let (r, g, b) = hslToRGB(hue: hue, saturation: sat, lightness: light)
      return ClipboardParsedColor(
        red: r,
        green: g,
        blue: b,
        alpha: alpha,
        hasExplicitAlpha: hasExplicitAlpha
      )
    }
  }

  private static func parseRGBChannel(_ token: String, isPercentage: Bool) -> Double? {
    if isPercentage {
      return parsePercentageUnit(token)
    }
    guard let value = parseStrictDecimal(token), value >= 0.0, value <= 255.0 else {
      return nil
    }
    return value / 255.0
  }

  private static func parseAlpha(_ token: String) -> Double? {
    if token.hasSuffix("%") {
      return parsePercentageUnit(token)
    }
    guard let value = parseStrictDecimal(token), value >= 0.0, value <= 1.0 else {
      return nil
    }
    return value
  }

  private static func parseHue(_ token: String) -> Double? {
    let lower = token.lowercased()
    let numberToken: String
    if lower.hasSuffix("deg") {
      numberToken = String(lower.dropLast(3))
    } else {
      numberToken = lower
    }
    guard let value = parseStrictDecimal(numberToken), value >= 0.0, value <= 360.0 else {
      return nil
    }
    return value
  }

  private static func parsePercentageUnit(_ token: String) -> Double? {
    guard token.hasSuffix("%") else { return nil }
    let numeric = String(token.dropLast())
    guard let value = parseStrictDecimal(numeric), value >= 0.0, value <= 100.0 else {
      return nil
    }
    return value / 100.0
  }

  private static func parseStrictDecimal(_ token: String) -> Double? {
    guard !token.isEmpty else { return nil }
    let bytes = Array(token.utf8)
    var index = 0
    if bytes[index] == 0x2B || bytes[index] == 0x2D { // '+' or '-'
      index += 1
      guard index < bytes.count else { return nil }
    }

    var digitsBeforeDot = 0
    while index < bytes.count && (0x30...0x39).contains(bytes[index]) {
      digitsBeforeDot += 1
      index += 1
    }

    var digitsAfterDot = 0
    var hasDot = false
    if index < bytes.count && bytes[index] == 0x2E { // '.'
      hasDot = true
      index += 1
      while index < bytes.count && (0x30...0x39).contains(bytes[index]) {
        digitsAfterDot += 1
        index += 1
      }
    }

    guard index == bytes.count else { return nil }
    if hasDot {
      guard digitsAfterDot > 0 else { return nil }
    } else {
      guard digitsBeforeDot > 0 else { return nil }
    }

    guard let value = Double(token), value.isFinite else { return nil }
    return value
  }

  private static func hslToRGB(hue: Double, saturation: Double, lightness: Double) -> (Double, Double, Double) {
    let normalizedHue = hue.truncatingRemainder(dividingBy: 360.0)
    let h = normalizedHue < 0 ? normalizedHue + 360.0 : normalizedHue
    let chroma = (1.0 - abs(2.0 * lightness - 1.0)) * saturation
    let x = chroma * (1.0 - abs((h / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
    let m = lightness - chroma / 2.0

    let (r1, g1, b1): (Double, Double, Double)
    switch h {
    case 0..<60: (r1, g1, b1) = (chroma, x, 0.0)
    case 60..<120: (r1, g1, b1) = (x, chroma, 0.0)
    case 120..<180: (r1, g1, b1) = (0.0, chroma, x)
    case 180..<240: (r1, g1, b1) = (0.0, x, chroma)
    case 240..<300: (r1, g1, b1) = (x, 0.0, chroma)
    default: (r1, g1, b1) = (chroma, 0.0, x)
    }

    return (
      min(max(r1 + m, 0.0), 1.0),
      min(max(g1 + m, 0.0), 1.0),
      min(max(b1 + m, 0.0), 1.0)
    )
  }

  private static func hexByte(_ high: UInt8, _ low: UInt8) -> UInt8? {
    guard let hi = hexNibble(high), let lo = hexNibble(low) else { return nil }
    return (hi << 4) | lo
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
