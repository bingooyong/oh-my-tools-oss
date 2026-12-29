import Foundation

public enum WindowLayoutAction: String, CaseIterable, Codable, Hashable, Sendable {
  case leftHalf
  case rightHalf
  case topHalf
  case bottomHalf
  case topLeft
  case topRight
  case bottomLeft
  case bottomRight
  case leftThird
  case centerThird
  case rightThird
  case leftTwoThirds
  case rightTwoThirds
  case maximize
  case center
  case centerHalf
  case centerTwoThirds
  case nextDisplay
  case previousDisplay
  case restore

  public static let pickerDefaultActions: [WindowLayoutAction] = [
    .leftHalf,
    .rightHalf,
    .topHalf,
    .bottomHalf,
    .topLeft,
    .topRight,
    .bottomLeft,
    .bottomRight,
    .leftThird,
    .centerThird,
    .rightThird,
    .leftTwoThirds,
    .rightTwoThirds,
    .maximize,
    .center,
    .nextDisplay,
    .previousDisplay,
    .restore,
  ]

  public var displayNameZH: String {
    switch self {
    case .leftHalf: "左半屏"
    case .rightHalf: "右半屏"
    case .topHalf: "上半屏"
    case .bottomHalf: "下半屏"
    case .topLeft: "左上角"
    case .topRight: "右上角"
    case .bottomLeft: "左下角"
    case .bottomRight: "右下角"
    case .leftThird: "左三分之一"
    case .centerThird: "中三分之一"
    case .rightThird: "右三分之一"
    case .leftTwoThirds: "左三分之二"
    case .rightTwoThirds: "右三分之二"
    case .maximize: "最大化"
    case .center: "居中"
    case .centerHalf: "居中半宽"
    case .centerTwoThirds: "居中三分之二"
    case .nextDisplay: "移到下一屏"
    case .previousDisplay: "移到上一屏"
    case .restore: "撤销 / 还原"
    }
  }

  public var displayNameEN: String {
    switch self {
    case .leftHalf: "Left Half"
    case .rightHalf: "Right Half"
    case .topHalf: "Top Half"
    case .bottomHalf: "Bottom Half"
    case .topLeft: "Top Left"
    case .topRight: "Top Right"
    case .bottomLeft: "Bottom Left"
    case .bottomRight: "Bottom Right"
    case .leftThird: "First Third"
    case .centerThird: "Center Third"
    case .rightThird: "Last Third"
    case .leftTwoThirds: "First Two Thirds"
    case .rightTwoThirds: "Last Two Thirds"
    case .maximize: "Maximize"
    case .center: "Center"
    case .centerHalf: "Center Half"
    case .centerTwoThirds: "Center Two Thirds"
    case .nextDisplay: "Next Display"
    case .previousDisplay: "Previous Display"
    case .restore: "Restore"
    }
  }

  public var symbolName: String {
    switch self {
    case .leftHalf: "rectangle.lefthalf.filled"
    case .rightHalf: "rectangle.righthalf.filled"
    case .topHalf: "rectangle.tophalf.filled"
    case .bottomHalf: "rectangle.bottomhalf.filled"
    case .topLeft: "rectangle.inset.topleft.filled"
    case .topRight: "rectangle.inset.topright.filled"
    case .bottomLeft: "rectangle.inset.bottomleft.filled"
    case .bottomRight: "rectangle.inset.bottomright.filled"
    case .leftThird, .centerThird, .rightThird: "rectangle.split.3x1"
    case .leftTwoThirds, .rightTwoThirds: "rectangle.split.2x1"
    case .maximize: "rectangle.fill"
    case .center, .centerHalf, .centerTwoThirds: "rectangle.center.inset.filled"
    case .nextDisplay, .previousDisplay: "display.2"
    case .restore: "arrow.uturn.backward"
    }
  }

  public var searchKeywords: [String] {
    switch self {
    case .leftHalf:
      ["left", "left-half", "left half", "lh", "left 1/2", "左", "左半", "左半屏", "左侧"]
    case .rightHalf:
      ["right", "right-half", "right half", "rh", "right 1/2", "右", "右半", "右半屏", "右侧"]
    case .topHalf:
      ["top", "top-half", "top half", "th", "top 1/2", "上", "上半", "上半屏", "顶部"]
    case .bottomHalf:
      ["bottom", "bottom-half", "bottom half", "bh", "bottom 1/2", "下", "下半", "下半屏", "底部"]
    case .topLeft:
      ["top-left", "top left", "upper left", "tl", "nw", "左上", "左上角"]
    case .topRight:
      ["top-right", "top right", "upper right", "tr", "ne", "右上", "右上角"]
    case .bottomLeft:
      ["bottom-left", "bottom left", "lower left", "bl", "sw", "左下", "左下角"]
    case .bottomRight:
      ["bottom-right", "bottom right", "lower right", "br", "se", "右下", "右下角"]
    case .leftThird:
      ["left-third", "left third", "first third", "left 1/3", "lt", "左三分", "三分", "左三分之一", "1/3"]
    case .centerThird:
      ["center-third", "center third", "middle third", "center 1/3", "ct", "中三分", "三分", "中间三分之一", "1/3"]
    case .rightThird:
      ["right-third", "right third", "last third", "right 1/3", "rt", "右三分", "三分", "右三分之一", "1/3"]
    case .leftTwoThirds:
      ["left-two-thirds", "left two thirds", "first two thirds", "left 2/3", "l23", "左三分之二", "三分", "2/3"]
    case .rightTwoThirds:
      ["right-two-thirds", "right two thirds", "last two thirds", "right 2/3", "r23", "右三分之二", "三分", "2/3"]
    case .maximize:
      ["max", "maximize", "full", "fill", "最大化", "最大", "铺满", "全屏铺满", "占满"]
    case .center:
      ["center", "centered", "mid", "middle", "居中", "正中", "中间"]
    case .centerHalf:
      ["center-half", "center half", "ch", "居中半宽", "居中半屏", "居中"]
    case .centerTwoThirds:
      ["center-two-thirds", "center two thirds", "c23", "居中三分之二", "居中", "三分", "2/3"]
    case .nextDisplay:
      ["next", "next-display", "next display", "next-screen", "nd", "下一屏", "下个屏幕", "屏幕", "屏"]
    case .previousDisplay:
      ["prev", "previous", "previous-display", "previous display", "prev-screen", "pd", "上一屏", "上个屏幕", "屏幕", "屏"]
    case .restore:
      ["undo", "restore", "back", "revert", "撤销", "还原", "恢复", "撤回"]
    }
  }

  /// Next/previous display and restore do not have a fixed screen-fraction preview template.
  public var isFrameless: Bool {
    switch self {
    case .nextDisplay, .previousDisplay, .restore:
      true
    default:
      false
    }
  }

  /// Actions that ignore internal inter-window gap (`windowGap`).
  public var exemptsWindowGap: Bool {
    switch self {
    case .maximize, .center, .centerHalf, .centerTwoThirds, .nextDisplay, .previousDisplay, .restore:
      true
    default:
      false
    }
  }
}

public struct WindowLayoutRect: Equatable, Codable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public var minX: Double { x }
  public var maxX: Double { x + width }
  public var minY: Double { y }
  public var maxY: Double { y + height }
  public var midX: Double { x + width / 2.0 }
  public var midY: Double { y + height / 2.0 }

  public var isFinite: Bool {
    x.isFinite && y.isFinite && width.isFinite && height.isFinite
  }

  public var isValidPositiveSize: Bool {
    isFinite && width > 0 && height > 0
  }

  public func intersection(with other: WindowLayoutRect) -> WindowLayoutRect? {
    guard isFinite, other.isFinite else { return nil }
    let left = max(minX, other.minX)
    let right = min(maxX, other.maxX)
    let bottom = max(minY, other.minY)
    let top = min(maxY, other.maxY)
    guard right > left, top > bottom else { return nil }
    return WindowLayoutRect(x: left, y: bottom, width: right - left, height: top - bottom)
  }
}

public struct WindowLayoutDisplay: Equatable, Sendable {
  public static let defaultStageManagerStripWidth: Double = 148

  public let id: UInt32
  public let frame: WindowLayoutRect
  public let visibleFrame: WindowLayoutRect
  public let isPrimaryOrigin: Bool

  public init(
    id: UInt32,
    frame: WindowLayoutRect,
    visibleFrame: WindowLayoutRect,
    isPrimaryOrigin: Bool? = nil
  ) {
    self.id = id
    self.frame = frame
    self.visibleFrame = visibleFrame
    self.isPrimaryOrigin = isPrimaryOrigin ?? (abs(frame.x) < 0.5 && abs(frame.y) < 0.5)
  }

  /// Applies a single Stage Manager strip reservation when constructing display snapshots.
  /// Call this at most once per display snapshot; `WindowLayoutGeometry.targetRect` never deducts it again.
  public static func reservingStageManagerStrip(
    in visibleFrame: WindowLayoutRect,
    stripWidth: Double = defaultStageManagerStripWidth,
    onTrailingEdge: Bool = false
  ) -> WindowLayoutRect {
    guard visibleFrame.isValidPositiveSize, stripWidth.isFinite, stripWidth > 0 else {
      return visibleFrame
    }
    let reserved = min(stripWidth, visibleFrame.width)
    let remainingWidth = max(0, visibleFrame.width - reserved)
    let nextX = onTrailingEdge ? visibleFrame.x : visibleFrame.x + reserved
    return WindowLayoutRect(
      x: nextX,
      y: visibleFrame.y,
      width: remainingWidth,
      height: visibleFrame.height
    )
  }
}

public struct WindowLayoutCustomSpec: Equatable, Sendable {
  public enum Axis: Equatable, Sendable {
    case left, right, top, bottom, center
  }

  public let axis: Axis
  public let fraction: Double

  public init(axis: Axis, fraction: Double) {
    self.axis = axis
    self.fraction = fraction
  }

  public var isValid: Bool {
    fraction.isFinite && fraction >= 0.10 && fraction <= 1.00
  }
}

public enum WindowLayoutTargetSpec: Equatable, Sendable {
  case action(WindowLayoutAction)
  case custom(WindowLayoutCustomSpec)
}

public enum WindowLayoutCycleMode: String, CaseIterable, Codable, Sendable {
  case off
  case thirds
  case quarters

  public var displayNameZH: String {
    switch self {
    case .off: "关闭"
    case .thirds: "三分循环"
    case .quarters: "四分循环（1/2 → 1/4 → 3/4）"
    }
  }
}

public struct WindowLayoutSettings: Codable, Equatable, Sendable {
  public static let maxScreenGap: Double = 32
  public static let maxWindowGap: Double = 32
  public static let maxIgnoredBundleIdentifiers = 128

  public var enabled: Bool
  public var pickerEnabled: Bool
  public var pickerShortcut: WindowLayoutShortcut
  public var previewEnabled: Bool
  public var sideRepeatCyclesThirds: Bool {
    didSet {
      if sideRepeatCyclesThirds && cycleMode == .off {
        cycleMode = .thirds
      } else if !sideRepeatCyclesThirds && cycleMode != .off {
        cycleMode = .off
      }
    }
  }
  public var cycleMode: WindowLayoutCycleMode {
    didSet {
      let enabled = (cycleMode != .off)
      if sideRepeatCyclesThirds != enabled {
        sideRepeatCyclesThirds = enabled
      }
    }
  }
  public var screenGap: Double
  public var windowGap: Double
  public var reserveStageManagerStrip: Bool
  public var bindings: [WindowLayoutAction: WindowLayoutShortcut]
  public var ignoredBundleIdentifiers: [String]

  public init(
    enabled: Bool = false,
    pickerEnabled: Bool = true,
    pickerShortcut: WindowLayoutShortcut = .defaultPicker,
    previewEnabled: Bool = true,
    sideRepeatCyclesThirds: Bool? = nil,
    cycleMode: WindowLayoutCycleMode? = nil,
    screenGap: Double = 0,
    windowGap: Double = 0,
    reserveStageManagerStrip: Bool = false,
    bindings: [WindowLayoutAction: WindowLayoutShortcut] = WindowLayoutShortcut.defaultBindings,
    ignoredBundleIdentifiers: [String] = []
  ) {
    self.enabled = enabled
    self.pickerEnabled = pickerEnabled
    self.pickerShortcut = pickerShortcut
    self.previewEnabled = previewEnabled
    if let cycleMode {
      self.cycleMode = cycleMode
      self.sideRepeatCyclesThirds = (cycleMode != .off)
    } else if let sideRepeatCyclesThirds {
      self.sideRepeatCyclesThirds = sideRepeatCyclesThirds
      self.cycleMode = sideRepeatCyclesThirds ? .thirds : .off
    } else {
      self.cycleMode = .quarters
      self.sideRepeatCyclesThirds = true
    }
    self.screenGap = screenGap
    self.windowGap = windowGap
    self.reserveStageManagerStrip = reserveStageManagerStrip
    self.bindings = bindings
    self.ignoredBundleIdentifiers = ignoredBundleIdentifiers
  }

  public static func isValidBundleIdentifier(_ bundleIdentifier: String) -> Bool {
    let bytes = bundleIdentifier.utf8
    guard (3...255).contains(bytes.count),
      bundleIdentifier.contains("."),
      !bundleIdentifier.hasPrefix("."),
      !bundleIdentifier.hasSuffix("."),
      !bundleIdentifier.contains("..")
    else {
      return false
    }
    return bytes.allSatisfy {
      (48...57).contains($0)
        || (65...90).contains($0)
        || (97...122).contains($0)
        || $0 == 45
        || $0 == 46
    }
  }

  public func validate() throws {
    guard screenGap.isFinite, (0...Self.maxScreenGap).contains(screenGap) else {
      throw WindowLayoutPreferencesError.invalidSettings("screenGap 超出有效范围 (0...32)")
    }
    guard windowGap.isFinite, (0...Self.maxWindowGap).contains(windowGap) else {
      throw WindowLayoutPreferencesError.invalidSettings("windowGap 超出有效范围 (0...32)")
    }
    try pickerShortcut.validate()
    for shortcut in bindings.values {
      try shortcut.validate()
    }
    guard ignoredBundleIdentifiers.count <= Self.maxIgnoredBundleIdentifiers else {
      throw WindowLayoutPreferencesError.invalidSettings("忽略应用列表超过上限 (128)")
    }
    var seen = Set<String>()
    for bundleID in ignoredBundleIdentifiers {
      guard Self.isValidBundleIdentifier(bundleID) else {
        throw WindowLayoutPreferencesError.invalidSettings("忽略应用包含无效的 Bundle ID")
      }
      guard seen.insert(bundleID).inserted else {
        throw WindowLayoutPreferencesError.invalidSettings("忽略应用包含重复的 Bundle ID")
      }
    }
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case enabled
    case pickerEnabled
    case pickerShortcut
    case previewEnabled
    case sideRepeatCyclesThirds
    case cycleMode
    case screenGap
    case windowGap
    case reserveStageManagerStrip
    case bindings
    case ignoredBundleIdentifiers
  }

  private struct DynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init?(stringValue: String) {
      self.stringValue = stringValue
    }

    init?(intValue: Int) {
      nil
    }
  }

  public init(from decoder: Decoder) throws {
    let allContainer = try decoder.container(keyedBy: DynamicKey.self)
    let allowedKeys = Set(CodingKeys.allCases.map(\.rawValue))
    for key in allContainer.allKeys {
      guard allowedKeys.contains(key.stringValue) else {
        throw WindowLayoutPreferencesError.invalidSettings("包含未知字段: \(key.stringValue)")
      }
    }

    let container = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try container.decode(Bool.self, forKey: .enabled)
    pickerEnabled = try container.decode(Bool.self, forKey: .pickerEnabled)
    pickerShortcut = try container.decode(WindowLayoutShortcut.self, forKey: .pickerShortcut)
    previewEnabled = try container.decode(Bool.self, forKey: .previewEnabled)
    sideRepeatCyclesThirds = try container.decode(Bool.self, forKey: .sideRepeatCyclesThirds)
    if container.contains(.cycleMode) {
      let decodedMode = try container.decode(WindowLayoutCycleMode.self, forKey: .cycleMode)
      cycleMode = decodedMode
      sideRepeatCyclesThirds = (decodedMode != .off)
    } else if sideRepeatCyclesThirds {
      cycleMode = .thirds
    } else {
      // Legacy v1 payloads had `false` as the only default before `cycleMode` existed;
      // upgrade them to quarter cycling (`1/2 -> 1/4 -> 3/4`). Explicit `"cycleMode": "off"` stays `.off`.
      cycleMode = .quarters
      sideRepeatCyclesThirds = true
    }
    screenGap = try container.decode(Double.self, forKey: .screenGap)
    windowGap = try container.decode(Double.self, forKey: .windowGap)
    reserveStageManagerStrip = try container.decode(Bool.self, forKey: .reserveStageManagerStrip)

    let bindingsContainer = try container.nestedContainer(keyedBy: DynamicKey.self, forKey: .bindings)
    var decodedBindings: [WindowLayoutAction: WindowLayoutShortcut] = [:]
    for key in bindingsContainer.allKeys {
      guard let action = WindowLayoutAction(rawValue: key.stringValue) else {
        throw WindowLayoutPreferencesError.invalidSettings("未知布局动作键: \(key.stringValue)")
      }
      decodedBindings[action] = try bindingsContainer.decode(WindowLayoutShortcut.self, forKey: key)
    }
    bindings = decodedBindings

    ignoredBundleIdentifiers = try container.decode([String].self, forKey: .ignoredBundleIdentifiers)
    try validate()
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(enabled, forKey: .enabled)
    try container.encode(pickerEnabled, forKey: .pickerEnabled)
    try container.encode(pickerShortcut, forKey: .pickerShortcut)
    try container.encode(previewEnabled, forKey: .previewEnabled)
    try container.encode(cycleMode != .off, forKey: .sideRepeatCyclesThirds)
    try container.encode(cycleMode, forKey: .cycleMode)
    try container.encode(screenGap, forKey: .screenGap)
    try container.encode(windowGap, forKey: .windowGap)
    try container.encode(reserveStageManagerStrip, forKey: .reserveStageManagerStrip)

    var bindingsContainer = container.nestedContainer(keyedBy: DynamicKey.self, forKey: .bindings)
    let sortedEntries = bindings.sorted { $0.key.rawValue < $1.key.rawValue }
    for (action, shortcut) in sortedEntries {
      guard let key = DynamicKey(stringValue: action.rawValue) else { continue }
      try bindingsContainer.encode(shortcut, forKey: key)
    }

    try container.encode(ignoredBundleIdentifiers, forKey: .ignoredBundleIdentifiers)
  }
}
