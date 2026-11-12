import Foundation

public enum SmartBreakDisplayStrategy: String, Codable, CaseIterable, Sendable {
  case primary, all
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
  public var breakDurationMinutes = 1
  public var warningSeconds = 10
  public var showCountdown = true
  public var playCompletionSound = false
  public var forceBreakMode = true
  public var allowEarlyFinish = true
  public var suppressDuringCameraUse = true
  public var suppressDuringFullScreen = true
  public var suppressWhenExternalDisplayConnected = false
  public var pauseWhenIdle = true
  public var idleThresholdSeconds = 180
  public var resumeGraceSeconds = 120
  public var displayStrategy: SmartBreakDisplayStrategy = .primary
  public var applicationRules = Self.defaultApplicationRules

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
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, workIntervalMinutes, breakDurationMinutes, warningSeconds, showCountdown
    case playCompletionSound, forceBreakMode, allowEarlyFinish, suppressDuringCameraUse
    case suppressDuringFullScreen, suppressWhenExternalDisplayConnected, pauseWhenIdle
    case idleThresholdSeconds, resumeGraceSeconds, displayStrategy, applicationRules
  }

  public init(from decoder: Decoder) throws {
    self.init()
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
    workIntervalMinutes =
      try c.decodeIfPresent(Int.self, forKey: .workIntervalMinutes) ?? workIntervalMinutes
    breakDurationMinutes =
      try c.decodeIfPresent(Int.self, forKey: .breakDurationMinutes) ?? breakDurationMinutes
    warningSeconds = try c.decodeIfPresent(Int.self, forKey: .warningSeconds) ?? warningSeconds
    showCountdown = try c.decodeIfPresent(Bool.self, forKey: .showCountdown) ?? showCountdown
    playCompletionSound =
      try c.decodeIfPresent(Bool.self, forKey: .playCompletionSound) ?? playCompletionSound
    forceBreakMode = try c.decodeIfPresent(Bool.self, forKey: .forceBreakMode) ?? forceBreakMode
    allowEarlyFinish =
      try c.decodeIfPresent(Bool.self, forKey: .allowEarlyFinish) ?? allowEarlyFinish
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
  public var graceRemainingSeconds: TimeInterval
  public var reasons: [SmartPauseReason]
  public var pause: SmartBreakPause?
  public var sessionID: UUID?

  public init(
    phase: SmartBreakPhase = .disabled, remainingWorkSeconds: TimeInterval = 3600,
    elapsedWorkSeconds: TimeInterval = 0, remainingBreakSeconds: TimeInterval = 0,
    graceRemainingSeconds: TimeInterval = 0, reasons: [SmartPauseReason] = [],
    pause: SmartBreakPause? = nil, sessionID: UUID? = nil
  ) {
    self.phase = phase
    self.remainingWorkSeconds = remainingWorkSeconds
    self.elapsedWorkSeconds = elapsedWorkSeconds
    self.remainingBreakSeconds = remainingBreakSeconds
    self.graceRemainingSeconds = graceRemainingSeconds
    self.reasons = reasons
    self.pause = pause
    self.sessionID = sessionID
  }

  public var statusText: String {
    switch phase {
    case .disabled: "智能休息已关闭"
    case .monitoring: graceRemainingSeconds > 0 ? "恢复缓冲中" : "工作计时中"
    case .warning: "即将休息"
    case .paused: pause?.meetingMode == true ? "会议模式" : "已暂停"
    case .suppressed: reasons.first?.title ?? "暂不打扰"
    case .breakActive: "正在休息"
    case .completed: "休息完成，保持良好的工作节奏"
    case .terminated: "智能休息已停止"
    }
  }
}
