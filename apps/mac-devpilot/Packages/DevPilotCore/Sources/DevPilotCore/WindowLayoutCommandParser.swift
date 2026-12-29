import Foundation

public struct WindowLayoutCommandCandidate: Equatable, Identifiable, Sendable {
  public let id: String
  public let spec: WindowLayoutTargetSpec
  public let title: String
  public let subtitle: String
  public let symbolName: String
  public let badge: String

  public init(
    id: String,
    spec: WindowLayoutTargetSpec,
    title: String,
    subtitle: String,
    symbolName: String,
    badge: String
  ) {
    self.id = id
    self.spec = spec
    self.title = title
    self.subtitle = subtitle
    self.symbolName = symbolName
    self.badge = badge
  }
}

public enum WindowLayoutCommandParser {
  private static let commandPrefix = "/win"

  public static func isCommand(_ rawInput: String) -> Bool {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    return lower == commandPrefix || lower.hasPrefix(commandPrefix + " ")
  }

  public static func parseSpec(_ rawQuery: String) -> WindowLayoutTargetSpec? {
    let raw = rawBody(from: rawQuery)
    guard !raw.isEmpty else { return nil }

    let aliasQuery = aliasNormalized(raw)
    if let action = exactAction(for: aliasQuery) {
      return .action(action)
    }

    let tokens = raw.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    guard tokens.count == 2,
      let axis = parseAxis(tokens[0]),
      let fraction = parseFractionOrPercent(tokens[1])
    else {
      return nil
    }

    if let preset = canonicalPreset(axis: axis, token: tokens[1]) {
      return .action(preset)
    }

    let spec = WindowLayoutCustomSpec(axis: axis, fraction: fraction)
    return spec.isValid ? .custom(spec) : nil
  }

  public static func candidates(for rawInput: String) -> [WindowLayoutCommandCandidate] {
    let raw = rawBody(from: rawInput)
    let query = aliasNormalized(raw)
    guard !query.isEmpty else {
      return defaultOrderedActions.map(makeCandidate(for:))
    }

    var results: [WindowLayoutCommandCandidate] = []
    var includedActions = Set<WindowLayoutAction>()

    if let parsed = parseSpec(raw) {
      switch parsed {
      case .action(let action):
        results.append(makeCandidate(for: action))
        includedActions.insert(action)
      case .custom(let custom):
        results.append(makeCustomCandidate(for: custom))
      }
    }

    let scored: [(action: WindowLayoutAction, score: Int, order: Int)] =
      defaultOrderedActions.enumerated().compactMap { index, action in
        guard !includedActions.contains(action),
          let score = matchScore(query: query, action: action)
        else {
          return nil
        }
        return (action, score, index)
      }
      .sorted { lhs, rhs in
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        return lhs.order < rhs.order
      }

    for entry in scored {
      results.append(makeCandidate(for: entry.action))
    }
    return results
  }

  private static let defaultOrderedActions: [WindowLayoutAction] = [
    .leftHalf,
    .rightHalf,
    .topHalf,
    .bottomHalf,
    .maximize,
    .center,
    .topLeft,
    .topRight,
    .bottomLeft,
    .bottomRight,
    .leftThird,
    .centerThird,
    .rightThird,
    .leftTwoThirds,
    .rightTwoThirds,
    .centerHalf,
    .centerTwoThirds,
    .nextDisplay,
    .previousDisplay,
    .restore,
  ]

  private static let exactAliasTable: [String: WindowLayoutAction] = [
    "left": .leftHalf,
    "left half": .leftHalf,
    "lefthalf": .leftHalf,
    "lh": .leftHalf,
    "左": .leftHalf,
    "左半": .leftHalf,
    "左半屏": .leftHalf,
    "right": .rightHalf,
    "right half": .rightHalf,
    "righthalf": .rightHalf,
    "rh": .rightHalf,
    "右": .rightHalf,
    "右半": .rightHalf,
    "右半屏": .rightHalf,
    "top": .topHalf,
    "top half": .topHalf,
    "tophalf": .topHalf,
    "th": .topHalf,
    "上": .topHalf,
    "上半": .topHalf,
    "上半屏": .topHalf,
    "bottom": .bottomHalf,
    "bottom half": .bottomHalf,
    "bottomhalf": .bottomHalf,
    "bh": .bottomHalf,
    "下": .bottomHalf,
    "下半": .bottomHalf,
    "下半屏": .bottomHalf,
    "top left": .topLeft,
    "topleft": .topLeft,
    "upper left": .topLeft,
    "tl": .topLeft,
    "nw": .topLeft,
    "左上": .topLeft,
    "左上角": .topLeft,
    "top right": .topRight,
    "topright": .topRight,
    "upper right": .topRight,
    "tr": .topRight,
    "ne": .topRight,
    "右上": .topRight,
    "右上角": .topRight,
    "bottom left": .bottomLeft,
    "bottomleft": .bottomLeft,
    "lower left": .bottomLeft,
    "bl": .bottomLeft,
    "sw": .bottomLeft,
    "左下": .bottomLeft,
    "左下角": .bottomLeft,
    "bottom right": .bottomRight,
    "bottomright": .bottomRight,
    "lower right": .bottomRight,
    "br": .bottomRight,
    "se": .bottomRight,
    "右下": .bottomRight,
    "右下角": .bottomRight,
    "left third": .leftThird,
    "leftthird": .leftThird,
    "first third": .leftThird,
    "lt": .leftThird,
    "左三分": .leftThird,
    "左三分之一": .leftThird,
    "center third": .centerThird,
    "centerthird": .centerThird,
    "middle third": .centerThird,
    "ct": .centerThird,
    "中三分": .centerThird,
    "中间三分之一": .centerThird,
    "right third": .rightThird,
    "rightthird": .rightThird,
    "last third": .rightThird,
    "rt": .rightThird,
    "右三分": .rightThird,
    "右三分之一": .rightThird,
    "left two thirds": .leftTwoThirds,
    "lefttwothirds": .leftTwoThirds,
    "first two thirds": .leftTwoThirds,
    "l23": .leftTwoThirds,
    "左三分之二": .leftTwoThirds,
    "right two thirds": .rightTwoThirds,
    "righttwothirds": .rightTwoThirds,
    "last two thirds": .rightTwoThirds,
    "r23": .rightTwoThirds,
    "右三分之二": .rightTwoThirds,
    "max": .maximize,
    "maximize": .maximize,
    "full": .maximize,
    "fill": .maximize,
    "最大": .maximize,
    "最大化": .maximize,
    "铺满": .maximize,
    "占满": .maximize,
    "center": .center,
    "centered": .center,
    "mid": .center,
    "居中": .center,
    "正中": .center,
    "center half": .centerHalf,
    "centerhalf": .centerHalf,
    "ch": .centerHalf,
    "居中半宽": .centerHalf,
    "居中半屏": .centerHalf,
    "center two thirds": .centerTwoThirds,
    "centertwothirds": .centerTwoThirds,
    "c23": .centerTwoThirds,
    "居中三分之二": .centerTwoThirds,
    "next": .nextDisplay,
    "next display": .nextDisplay,
    "nextdisplay": .nextDisplay,
    "next screen": .nextDisplay,
    "nd": .nextDisplay,
    "下一屏": .nextDisplay,
    "下个屏幕": .nextDisplay,
    "移到下一屏": .nextDisplay,
    "prev": .previousDisplay,
    "previous": .previousDisplay,
    "previous display": .previousDisplay,
    "previousdisplay": .previousDisplay,
    "prev screen": .previousDisplay,
    "pd": .previousDisplay,
    "上一屏": .previousDisplay,
    "上个屏幕": .previousDisplay,
    "移到上一屏": .previousDisplay,
    "undo": .restore,
    "restore": .restore,
    "back": .restore,
    "revert": .restore,
    "撤销": .restore,
    "还原": .restore,
    "恢复": .restore,
  ]

  private static func rawBody(from rawInput: String) -> String {
    let text = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = text.lowercased()
    if lower == commandPrefix {
      return ""
    }
    if lower.hasPrefix(commandPrefix + " ") {
      return String(text.dropFirst(commandPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return text
  }

  private static func aliasNormalized(_ raw: String) -> String {
    raw
      .replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: "_", with: " ")
      .lowercased()
      .split(whereSeparator: { $0.isWhitespace })
      .joined(separator: " ")
  }

  private static func exactAction(for query: String) -> WindowLayoutAction? {
    exactAliasTable[query]
  }

  private static func parseAxis(_ token: String) -> WindowLayoutCustomSpec.Axis? {
    switch token {
    case "left", "l", "左", "左侧": .left
    case "right", "r", "右", "右侧": .right
    case "top", "t", "上", "顶部": .top
    case "bottom", "b", "下", "底部": .bottom
    case "center", "c", "mid", "居中", "中间": .center
    default: nil
    }
  }

  private static func canonicalPreset(
    axis: WindowLayoutCustomSpec.Axis,
    token: String
  ) -> WindowLayoutAction? {
    switch (axis, token) {
    case (.left, "1/2"): .leftHalf
    case (.right, "1/2"): .rightHalf
    case (.top, "1/2"): .topHalf
    case (.bottom, "1/2"): .bottomHalf
    case (.left, "1/3"): .leftThird
    case (.center, "1/3"): .centerThird
    case (.right, "1/3"): .rightThird
    case (.left, "2/3"): .leftTwoThirds
    case (.right, "2/3"): .rightTwoThirds
    case (.center, "1/2"): .centerHalf
    case (.center, "2/3"): .centerTwoThirds
    default: nil
    }
  }

  private static func parseFractionOrPercent(_ token: String) -> Double? {
    if token.hasSuffix("%") {
      let numeric = String(token.dropLast())
      guard isUnsignedDecimal(numeric),
        let percent = Double(numeric),
        percent.isFinite,
        percent >= 10,
        percent <= 100
      else {
        return nil
      }
      return percent / 100.0
    }

    let parts = token.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2,
      isUnsignedInteger(parts[0]),
      isUnsignedInteger(parts[1]),
      let numerator = Double(parts[0]),
      let denominator = Double(parts[1]),
      denominator > 0,
      numerator > 0
    else {
      return nil
    }
    let ratio = numerator / denominator
    guard ratio.isFinite, ratio >= 0.10, ratio <= 1.00 else {
      return nil
    }
    return ratio
  }

  private static func isUnsignedInteger(_ slice: Substring) -> Bool {
    !slice.isEmpty && slice.utf8.allSatisfy { (48...57).contains($0) }
  }

  private static func isUnsignedDecimal(_ text: String) -> Bool {
    guard !text.isEmpty else { return false }
    var dotSeen = false
    var digitsSeen = 0
    for byte in text.utf8 {
      if (48...57).contains(byte) {
        digitsSeen += 1
      } else if byte == 46, !dotSeen {
        dotSeen = true
      } else {
        return false
      }
    }
    return digitsSeen > 0 && !text.hasPrefix(".") && !text.hasSuffix(".")
  }

  private static func matchScore(query: String, action: WindowLayoutAction) -> Int? {
    let haystacks = [
      action.displayNameZH.lowercased(),
      action.displayNameEN.lowercased(),
      action.rawValue.lowercased(),
    ] + action.searchKeywords.map {
      $0.replacingOccurrences(of: "-", with: " ").lowercased()
    }

    var best = 0
    for candidate in haystacks {
      if candidate == query {
        best = max(best, 100)
      } else if candidate.hasPrefix(query) {
        best = max(best, 80)
      } else if candidate.contains(query) {
        best = max(best, 60)
      } else if isSubsequence(query, of: candidate) {
        best = max(best, 25)
      }
    }
    return best > 0 ? best : nil
  }

  private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
    guard !needle.isEmpty, needle.count <= haystack.count else { return false }
    var needleIndex = needle.startIndex
    var haystackIndex = haystack.startIndex
    while needleIndex < needle.endIndex, haystackIndex < haystack.endIndex {
      if needle[needleIndex] == haystack[haystackIndex] {
        needleIndex = needle.index(after: needleIndex)
      }
      haystackIndex = haystack.index(after: haystackIndex)
    }
    return needleIndex == needle.endIndex
  }

  private static func makeCandidate(for action: WindowLayoutAction) -> WindowLayoutCommandCandidate {
    WindowLayoutCommandCandidate(
      id: "action:\(action.rawValue)",
      spec: .action(action),
      title: action.displayNameZH,
      subtitle: action.displayNameEN,
      symbolName: action.symbolName,
      badge: badge(for: action)
    )
  }

  private static func makeCustomCandidate(
    for custom: WindowLayoutCustomSpec
  ) -> WindowLayoutCommandCandidate {
    let percent = Int((custom.fraction * 100.0).rounded())
    let axisLabelZH: String
    let axisLabelEN: String
    let symbolName: String
    switch custom.axis {
    case .left:
      axisLabelZH = "左侧"
      axisLabelEN = "Left"
      symbolName = "rectangle.lefthalf.filled"
    case .right:
      axisLabelZH = "右侧"
      axisLabelEN = "Right"
      symbolName = "rectangle.righthalf.filled"
    case .top:
      axisLabelZH = "顶部"
      axisLabelEN = "Top"
      symbolName = "rectangle.tophalf.filled"
    case .bottom:
      axisLabelZH = "底部"
      axisLabelEN = "Bottom"
      symbolName = "rectangle.bottomhalf.filled"
    case .center:
      axisLabelZH = "居中"
      axisLabelEN = "Center"
      symbolName = "rectangle.center.inset.filled"
    }
    return WindowLayoutCommandCandidate(
      id: "custom:\(axisLabelEN.lowercased()):\(percent)",
      spec: .custom(custom),
      title: "\(axisLabelZH) \(percent)%",
      subtitle: "\(axisLabelEN) \(percent)% · 自定义矩形",
      symbolName: symbolName,
      badge: "\(percent)%"
    )
  }

  private static func badge(for action: WindowLayoutAction) -> String {
    switch action {
    case .leftHalf, .rightHalf, .topHalf, .bottomHalf, .centerHalf: "1/2"
    case .topLeft, .topRight, .bottomLeft, .bottomRight: "1/4"
    case .leftThird, .centerThird, .rightThird: "1/3"
    case .leftTwoThirds, .rightTwoThirds, .centerTwoThirds: "2/3"
    case .maximize: "MAX"
    case .center: "80%"
    case .nextDisplay: "NEXT"
    case .previousDisplay: "PREV"
    case .restore: "UNDO"
    }
  }
}
