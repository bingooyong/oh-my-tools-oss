import Foundation

public enum SmartBreakDisplayStrategy: String, Codable, CaseIterable, Sendable {
  case primary, all
}

public enum SmartBreakOverlayTheme: String, Codable, CaseIterable, Equatable, Sendable {
  case breathingHalo
  case auroraDrift
  case quietStarfield
  case zenRipples

  public var displayName: String {
    switch self {
    case .breathingHalo: "呼吸光环"
    case .auroraDrift: "极光流光"
    case .quietStarfield: "静谧星空"
    case .zenRipples: "禅意水波"
    }
  }

  public var subtitle: String {
    switch self {
    case .breathingHalo: "4-7-8 节律光环，舒缓眼部与呼吸"
    case .auroraDrift: "低蓝光夜幕中缓慢流动的极光丝带"
    case .quietStarfield: "深空星尘与暖色流萤极缓视差漂移"
    case .zenRipples: "深岩水面缓散同心涟漪，纯粹安静"
    }
  }

  /// Canonical deterministic time offset used for static thumbnails and reduced-motion snapshots.
  public var previewTime: TimeInterval {
    switch self {
    case .breathingHalo: 3.2
    case .auroraDrift: 7.5
    case .quietStarfield: 11.0
    case .zenRipples: 4.0
    }
  }
}

public enum SmartBreakApplicationScope: String, Codable, CaseIterable, Sendable {
  case frontmost, running
}

public struct SmartBreakApplicationRule: Codable, Equatable, Sendable, Identifiable {
  public var bundleIdentifier: String
  public var name: String
  public var scope: SmartBreakApplicationScope
  public var id: String { bundleIdentifier }

  public init(
    bundleIdentifier: String, name: String, scope: SmartBreakApplicationScope = .frontmost
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.name = name
    self.scope = scope
  }
}

public enum SmartBreakSessionKind: String, Codable, Sendable {
  case scheduled, manualScreensaver
}

public struct SmartBreakShortcut: Codable, Equatable, Sendable {
  public var keyCode: UInt16
  public var command: Bool
  public var shift: Bool
  public var option: Bool
  public var control: Bool

  public static let defaultToggle = SmartBreakShortcut(
    keyCode: 35, command: true, shift: true, option: false, control: false)

  public static let supportedKeyNames: [UInt16: String] = [
    0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H",
    34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P",
    12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X",
    16: "Y", 6: "Z",
    29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7",
    28: "8", 25: "9",
    27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'", 43: ",",
    47: ".", 44: "/", 50: "`", 49: "Space",
    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
    98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
  ]

  private static let reservedSingleCommandKeyCodes: Set<UInt16> = [12, 13, 4, 46, 43, 48, 49]

  public init(
    keyCode: UInt16 = 35, command: Bool = true, shift: Bool = true, option: Bool = false,
    control: Bool = false
  ) {
    self.keyCode = keyCode
    self.command = command
    self.shift = shift
    self.option = option
    self.control = control
  }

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
    guard command || control || option,
      Self.supportedKeyNames[keyCode] != nil,
      !(command && !shift && !option && !control
        && Self.reservedSingleCommandKeyCodes.contains(keyCode))
    else {
      throw SmartBreakSettingsError.invalidSettings
    }
  }
}

public enum SmartBreakSettingsError: Error, Equatable, Sendable {
  case invalidSettings, unsupportedVersion, corruptStorage, recoveryRequired, conflict
  case backupFailed, verificationFailed

  public var message: String {
    switch self {
    case .invalidSettings: "智能休息设置超出范围或应用规则无效。"
    case .unsupportedVersion: "智能休息配置版本不受支持，已关闭功能并保留原数据。"
    case .corruptStorage: "智能休息配置无法读取，已关闭功能并保留原数据。"
    case .recoveryRequired: "请先确认恢复默认设置；原数据会保留在备份中。"
    case .conflict: "智能休息配置已在其他位置改变，请重新打开设置。"
    case .backupFailed: "无法保留原始配置，未覆盖数据。"
    case .verificationFailed: "智能休息配置保存后校验失败，已安全关闭。"
    }
  }
}

public struct SmartBreakSettings: Codable, Equatable, Sendable {
  public var enabled = false
  public var workIntervalMinutes = 60
  public var breakDurationMinutes = 3
  public var warningSeconds = 10
  public var showCountdown = true
  public var playCompletionSound = false
  public var forceBreakMode = true
  public var allowEarlyFinish = false
  public var suppressDuringCameraUse = true
  public var suppressDuringFullScreen = true
  public var suppressWhenExternalDisplayConnected = false
  public var pauseWhenIdle = true
  public var idleThresholdSeconds = 180
  public var resumeGraceSeconds = 120
  public var displayStrategy: SmartBreakDisplayStrategy = .primary
  public var applicationRules = Self.defaultApplicationRules
  public var shortcutEnabled = true
  public var shortcut = SmartBreakShortcut.defaultToggle
  public var screensaverCoversAllDisplays = true
  public var overlayTheme: SmartBreakOverlayTheme = .breathingHalo
  public var ambientAnimationEnabled = true
  public var v2DefaultsApplied = true

  public init() {}

  public static let defaultApplicationRules: [SmartBreakApplicationRule] = [
    .init(bundleIdentifier: "us.zoom.xos", name: "Zoom"),
    .init(bundleIdentifier: "com.microsoft.teams2", name: "Microsoft Teams"),
    .init(bundleIdentifier: "com.microsoft.teams", name: "Microsoft Teams (经典版)"),
    .init(bundleIdentifier: "com.cisco.webexmeetingsapp", name: "Webex Meetings"),
    .init(bundleIdentifier: "com.cisco.webexteams", name: "Webex"),
    .init(bundleIdentifier: "com.apple.FaceTime", name: "FaceTime"),
    .init(bundleIdentifier: "com.hnc.Discord", name: "Discord"),
  ]

  public func validate() throws {
    guard (15...240).contains(workIntervalMinutes), (1...10).contains(breakDurationMinutes),
      (0...60).contains(warningSeconds), (60...3600).contains(idleThresholdSeconds),
      (120...600).contains(resumeGraceSeconds), applicationRules.count <= 128,
      Set(applicationRules.map(\.bundleIdentifier)).count == applicationRules.count
    else { throw SmartBreakSettingsError.invalidSettings }
    for rule in applicationRules {
      let bytes = rule.bundleIdentifier.utf8
      guard (3...255).contains(bytes.count), rule.bundleIdentifier.contains("."),
        bytes.allSatisfy({
          (48...57).contains($0) || (65...90).contains($0)
            || (97...122).contains($0) || $0 == 45 || $0 == 46
        }),
        !rule.bundleIdentifier.hasPrefix("."), !rule.bundleIdentifier.hasSuffix("."),
        !rule.bundleIdentifier.contains(".."),
        (1...128).contains(rule.name.utf8.count),
        !rule.name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
      else { throw SmartBreakSettingsError.invalidSettings }
    }
    try shortcut.validate()
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, workIntervalMinutes, breakDurationMinutes, warningSeconds, showCountdown
    case playCompletionSound, forceBreakMode, allowEarlyFinish, suppressDuringCameraUse
    case suppressDuringFullScreen, suppressWhenExternalDisplayConnected, pauseWhenIdle
    case idleThresholdSeconds, resumeGraceSeconds, displayStrategy, applicationRules
    case shortcutEnabled, shortcut, screensaverCoversAllDisplays
    case overlayTheme, ambientAnimationEnabled, v2DefaultsApplied
  }

  public init(from decoder: Decoder) throws {
    self.init()
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let hasV2 = try c.decodeIfPresent(Bool.self, forKey: .v2DefaultsApplied) ?? false
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
    workIntervalMinutes =
      try c.decodeIfPresent(Int.self, forKey: .workIntervalMinutes) ?? workIntervalMinutes
    if let rawBreakMinutes = try c.decodeIfPresent(Int.self, forKey: .breakDurationMinutes) {
      breakDurationMinutes = (!hasV2 && rawBreakMinutes == 1) ? 3 : rawBreakMinutes
    }
    warningSeconds = try c.decodeIfPresent(Int.self, forKey: .warningSeconds) ?? warningSeconds
    showCountdown = try c.decodeIfPresent(Bool.self, forKey: .showCountdown) ?? showCountdown
    playCompletionSound =
      try c.decodeIfPresent(Bool.self, forKey: .playCompletionSound) ?? playCompletionSound
    forceBreakMode = try c.decodeIfPresent(Bool.self, forKey: .forceBreakMode) ?? forceBreakMode
    allowEarlyFinish =
      try c.decodeIfPresent(Bool.self, forKey: .allowEarlyFinish) ?? allowEarlyFinish
    if !hasV2 {
      forceBreakMode = true
      allowEarlyFinish = false
    }
    suppressDuringCameraUse =
      try c.decodeIfPresent(Bool.self, forKey: .suppressDuringCameraUse) ?? suppressDuringCameraUse
    suppressDuringFullScreen =
      try c.decodeIfPresent(Bool.self, forKey: .suppressDuringFullScreen)
      ?? suppressDuringFullScreen
    suppressWhenExternalDisplayConnected =
      try c.decodeIfPresent(Bool.self, forKey: .suppressWhenExternalDisplayConnected)
      ?? suppressWhenExternalDisplayConnected
    pauseWhenIdle = try c.decodeIfPresent(Bool.self, forKey: .pauseWhenIdle) ?? pauseWhenIdle
    idleThresholdSeconds =
      try c.decodeIfPresent(Int.self, forKey: .idleThresholdSeconds) ?? idleThresholdSeconds
    resumeGraceSeconds =
      try c.decodeIfPresent(Int.self, forKey: .resumeGraceSeconds) ?? resumeGraceSeconds
    displayStrategy =
      try c.decodeIfPresent(SmartBreakDisplayStrategy.self, forKey: .displayStrategy)
      ?? displayStrategy
    applicationRules =
      try c.decodeIfPresent([SmartBreakApplicationRule].self, forKey: .applicationRules)
      ?? applicationRules
    shortcutEnabled =
      try c.decodeIfPresent(Bool.self, forKey: .shortcutEnabled) ?? shortcutEnabled
    shortcut = try c.decodeIfPresent(SmartBreakShortcut.self, forKey: .shortcut) ?? shortcut
    screensaverCoversAllDisplays =
      try c.decodeIfPresent(Bool.self, forKey: .screensaverCoversAllDisplays)
      ?? screensaverCoversAllDisplays
    if c.contains(.overlayTheme) {
      overlayTheme = try c.decode(SmartBreakOverlayTheme.self, forKey: .overlayTheme)
    }
    if c.contains(.ambientAnimationEnabled) {
      ambientAnimationEnabled = try c.decode(Bool.self, forKey: .ambientAnimationEnabled)
    }
    v2DefaultsApplied = true
    try validate()
  }
}

public enum SmartBreakPhase: String, Sendable {
  case disabled, monitoring, warning, paused, suppressed, breakActive, completed, terminated
}

public struct SmartBreakPause: Codable, Equatable, Sendable {
  public var until: Date?
  public var meetingMode: Bool
  public init(until: Date?, meetingMode: Bool = false) {
    self.until = until
    self.meetingMode = meetingMode
  }
}

public enum SmartBreakOutcome: String, Codable, Sendable {
  case completed, earlyFinish, emergencyExit, snoozed, interrupted
}

public struct SmartBreakHistoryEntry: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public let endedAt: Date
  public let durationSeconds: TimeInterval
  public let outcome: SmartBreakOutcome
  public init(
    id: UUID = UUID(), endedAt: Date, durationSeconds: TimeInterval, outcome: SmartBreakOutcome
  ) {
    self.id = id
    self.endedAt = endedAt
    self.durationSeconds = durationSeconds
    self.outcome = outcome
  }
}

public struct SmartBreakSnapshot: Equatable, Sendable {
  public var phase: SmartBreakPhase
  public var remainingWorkSeconds: TimeInterval
  public var elapsedWorkSeconds: TimeInterval
  public var remainingBreakSeconds: TimeInterval
  public var elapsedBreakSeconds: TimeInterval
  public var graceRemainingSeconds: TimeInterval
  public var reasons: [SmartPauseReason]
  public var pause: SmartBreakPause?
  public var sessionID: UUID?
  public var sessionKind: SmartBreakSessionKind?

  public init(
    phase: SmartBreakPhase = .disabled, remainingWorkSeconds: TimeInterval = 3600,
    elapsedWorkSeconds: TimeInterval = 0, remainingBreakSeconds: TimeInterval = 0,
    graceRemainingSeconds: TimeInterval = 0, reasons: [SmartPauseReason] = [],
    pause: SmartBreakPause? = nil, sessionID: UUID? = nil,
    elapsedBreakSeconds: TimeInterval = 0, sessionKind: SmartBreakSessionKind? = nil
  ) {
    self.phase = phase
    self.remainingWorkSeconds = remainingWorkSeconds
    self.elapsedWorkSeconds = elapsedWorkSeconds
    self.remainingBreakSeconds = remainingBreakSeconds
    self.elapsedBreakSeconds = elapsedBreakSeconds
    self.graceRemainingSeconds = graceRemainingSeconds
    self.reasons = reasons
    self.pause = pause
    self.sessionID = sessionID
    self.sessionKind = sessionKind
  }

  public var statusText: String {
    switch phase {
    case .disabled: "智能休息已关闭"
    case .monitoring: graceRemainingSeconds > 0 ? "恢复缓冲中" : "工作计时中"
    case .warning: "即将休息"
    case .paused: pause?.meetingMode == true ? "会议模式" : "已暂停"
    case .suppressed: reasons.first?.title ?? "暂不打扰"
    case .breakActive: sessionKind == .manualScreensaver ? "前台屏保中" : "正在休息"
    case .completed: "休息完成，保持良好的工作节奏"
    case .terminated: "智能休息已停止"
    }
  }
}
