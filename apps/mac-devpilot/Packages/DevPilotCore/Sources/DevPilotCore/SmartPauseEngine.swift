import Foundation

public enum SmartPauseReason: String, Codable, Sendable, CaseIterable {
  case camera, meetingApplication, displayMirroring, externalDisplay, fullScreen, idle
  case systemSleep, inactiveSession, cameraUnavailable, displayUnavailable, activityUnavailable

  public var title: String {
    switch self {
    case .camera: "摄像头正在使用"
    case .meetingApplication: "会议或排除应用正在使用"
    case .displayMirroring: "正在镜像投屏"
    case .externalDisplay: "已连接外接显示器"
    case .fullScreen: "前台应用正在全屏"
    case .idle: "已离开电脑，视为自然休息"
    case .systemSleep: "系统或显示器正在休眠"
    case .inactiveSession: "当前用户会话未激活"
    case .cameraUnavailable: "摄像头状态不可用，暂不打扰"
    case .displayUnavailable: "显示器状态不可用，暂不打扰"
    case .activityUnavailable: "工作场景暂不可确认"
    }
  }
}

/// Snapshot contains only coarse capability signals; no media, titles or app usage history.
public struct SmartPauseSnapshot: Equatable, Sendable {
  public var observedAt: TimeInterval = 0
  public var cameraInUse: Bool?
  public var displayMirroring: Bool?
  public var externalDisplayConnected: Bool?
  public var fullScreen: Bool?
  public var frontmostBundleIdentifier: String?
  public var runningBundleIdentifiers: Set<String> = []
  public var idleSeconds: TimeInterval?
  public var systemSleeping = false
  public var sessionActive = true
  public var presentationBlocked = false

  public init() {}
}

public enum SmartPauseEngine {
  public static func reasons(
    settings: SmartBreakSettings, signals: SmartPauseSnapshot, now: TimeInterval
  ) -> [SmartPauseReason] {
    var result: [SmartPauseReason] = []
    if signals.systemSleeping { result.append(.systemSleep) }
    if !signals.sessionActive { result.append(.inactiveSession) }
    if signals.displayMirroring == true { result.append(.displayMirroring) }
    if signals.displayMirroring == nil || signals.presentationBlocked {
      result.append(.displayUnavailable)
    }
    if settings.suppressWhenExternalDisplayConnected {
      if signals.externalDisplayConnected == true { result.append(.externalDisplay) }
      if signals.externalDisplayConnected == nil { result.append(.displayUnavailable) }
    }
    if settings.suppressDuringCameraUse {
      if let inUse = signals.cameraInUse {
        if inUse { result.append(.camera) }
      } else {
        result.append(.cameraUnavailable)
      }
    }
    if settings.suppressDuringFullScreen {
      if let fullScreen = signals.fullScreen {
        if fullScreen { result.append(.fullScreen) }
      } else {
        result.append(.activityUnavailable)
      }
    }
    if settings.applicationRules.contains(where: { rule in
      rule.scope == .frontmost
        ? rule.bundleIdentifier == signals.frontmostBundleIdentifier
        : signals.runningBundleIdentifiers.contains(rule.bundleIdentifier)
    }) {
      result.append(.meetingApplication)
    }
    if !settings.applicationRules.isEmpty && signals.frontmostBundleIdentifier == nil {
      result.append(.activityUnavailable)
    }
    if settings.pauseWhenIdle {
      if let idle = signals.idleSeconds, idle.isFinite, idle >= 0 {
        if idle >= Double(settings.idleThresholdSeconds) { result.append(.idle) }
      } else {
        result.append(.activityUnavailable)
      }
    }
    if !now.isFinite || !signals.observedAt.isFinite || signals.observedAt > now
      || now - signals.observedAt > 15
    {
      result.append(.activityUnavailable)
    }
    var seen = Set<SmartPauseReason>()
    return result.filter { seen.insert($0).inserted }
  }
}
