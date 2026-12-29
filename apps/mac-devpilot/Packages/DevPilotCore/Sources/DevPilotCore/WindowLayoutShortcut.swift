import Foundation

public struct WindowLayoutShortcut: Codable, Equatable, Hashable, Sendable {
  public var keyCode: UInt16
  public var command: Bool
  public var shift: Bool
  public var option: Bool
  public var control: Bool

  public init(
    keyCode: UInt16,
    command: Bool = false,
    shift: Bool = false,
    option: Bool = false,
    control: Bool = false
  ) {
    self.keyCode = keyCode
    self.command = command
    self.shift = shift
    self.option = option
    self.control = control
  }

  public static let supportedKeyNames: [UInt16: String] = [
    0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H",
    34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P",
    12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X",
    16: "Y", 6: "Z",
    29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7",
    28: "8", 25: "9",
    27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'", 43: ",",
    47: ".", 44: "/", 50: "`",
    36: "Return", 49: "Space", 51: "⌫",
    123: "←", 124: "→", 125: "↓", 126: "↑",
    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
    98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
  ]

  private static let reservedSingleCommandKeyCodes: Set<UInt16> = [12, 13, 4, 46, 43, 48, 49]

  /// Default Loop quick-layout picker trigger: `⌃⌥Space`.
  public static let defaultPicker = WindowLayoutShortcut(
    keyCode: 49, command: false, shift: false, option: true, control: true
  )

  /// Minimal repeat-cycle picker trigger (`⌃⌥Space`).
  public static let minimalCyclePicker: WindowLayoutShortcut = .defaultPicker

  /// Minimal 6-action repeat-cycle bindings (+ `minimalCyclePicker` = 7 keys total).
  public static let minimalCycleBindings: [WindowLayoutAction: WindowLayoutShortcut] = [
    .leftHalf: WindowLayoutShortcut(keyCode: 123, option: true, control: true),
    .rightHalf: WindowLayoutShortcut(keyCode: 124, option: true, control: true),
    .topHalf: WindowLayoutShortcut(keyCode: 126, option: true, control: true),
    .bottomHalf: WindowLayoutShortcut(keyCode: 125, option: true, control: true),
    .maximize: WindowLayoutShortcut(keyCode: 36, option: true, control: true),
    .restore: WindowLayoutShortcut(keyCode: 51, option: true, control: true),
  ]

  /// Default 17 Magnet/Vorssaint-style global shortcuts (`⌃⌥` chords, no DevPilot conflict).
  public static let defaultBindings: [WindowLayoutAction: WindowLayoutShortcut] = [
    .leftHalf: WindowLayoutShortcut(keyCode: 123, option: true, control: true),
    .rightHalf: WindowLayoutShortcut(keyCode: 124, option: true, control: true),
    .topHalf: WindowLayoutShortcut(keyCode: 126, option: true, control: true),
    .bottomHalf: WindowLayoutShortcut(keyCode: 125, option: true, control: true),
    .topLeft: WindowLayoutShortcut(keyCode: 32, option: true, control: true),
    .topRight: WindowLayoutShortcut(keyCode: 34, option: true, control: true),
    .bottomLeft: WindowLayoutShortcut(keyCode: 38, option: true, control: true),
    .bottomRight: WindowLayoutShortcut(keyCode: 40, option: true, control: true),
    .maximize: WindowLayoutShortcut(keyCode: 36, option: true, control: true),
    .center: WindowLayoutShortcut(keyCode: 8, option: true, control: true),
    .restore: WindowLayoutShortcut(keyCode: 15, option: true, control: true),
    .leftThird: WindowLayoutShortcut(keyCode: 2, option: true, control: true),
    .centerThird: WindowLayoutShortcut(keyCode: 3, option: true, control: true),
    .rightThird: WindowLayoutShortcut(keyCode: 5, option: true, control: true),
    .leftTwoThirds: WindowLayoutShortcut(keyCode: 14, option: true, control: true),
    .rightTwoThirds: WindowLayoutShortcut(keyCode: 17, option: true, control: true),
    .nextDisplay: WindowLayoutShortcut(keyCode: 124, command: true, option: true, control: true),
  ]

  public var keyLabel: String {
    Self.supportedKeyNames[keyCode] ?? "Key \(keyCode)"
  }

  public var displayTitle: String {
    var result = ""
    if control { result += "⌃" }
    if option { result += "⌥" }
    if shift { result += "⇧" }
    if command { result += "⌘" }
    result += keyLabel
    return result
  }

  public func validate() throws {
    guard command || control || option else {
      throw WindowLayoutPreferencesError.invalidSettings("快捷键必须包含 ⌘、⌥ 或 ⌃ 修饰键")
    }
    guard Self.supportedKeyNames[keyCode] != nil else {
      throw WindowLayoutPreferencesError.invalidSettings("不支持的按键代码: \(keyCode)")
    }
    if command && !shift && !option && !control && Self.reservedSingleCommandKeyCodes.contains(keyCode) {
      throw WindowLayoutPreferencesError.invalidSettings("不可占用系统保留的单 ⌘ 快捷键: \(displayTitle)")
    }
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case keyCode, command, shift, option, control
  }

  private struct DynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  public init(from decoder: Decoder) throws {
    let allContainer = try decoder.container(keyedBy: DynamicKey.self)
    let allowed = Set(CodingKeys.allCases.map(\.rawValue))
    for key in allContainer.allKeys {
      guard allowed.contains(key.stringValue) else {
        throw WindowLayoutPreferencesError.invalidSettings("快捷键包含未知字段: \(key.stringValue)")
      }
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    keyCode = try container.decode(UInt16.self, forKey: .keyCode)
    command = try container.decode(Bool.self, forKey: .command)
    shift = try container.decode(Bool.self, forKey: .shift)
    option = try container.decode(Bool.self, forKey: .option)
    control = try container.decode(Bool.self, forKey: .control)
    try validate()
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(keyCode, forKey: .keyCode)
    try container.encode(command, forKey: .command)
    try container.encode(shift, forKey: .shift)
    try container.encode(option, forKey: .option)
    try container.encode(control, forKey: .control)
  }
}
