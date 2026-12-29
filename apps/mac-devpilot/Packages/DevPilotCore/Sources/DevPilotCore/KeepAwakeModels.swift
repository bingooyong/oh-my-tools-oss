import Foundation

public enum KeepAwakePreset: Equatable, Hashable, Sendable, Identifiable {
  case minutes(Int)
  case indefinite
  case until(Date)

  public static let builtInPills: [KeepAwakePreset] = [
    .minutes(15),
    .minutes(30),
    .minutes(60),
    .minutes(120),
    .minutes(240),
    .minutes(480),
    .indefinite,
  ]

  public var id: String {
    switch self {
    case .minutes(let value):
      "minutes:\(value)"
    case .indefinite:
      "indefinite"
    case .until(let date):
      "until:\(Int64(date.timeIntervalSince1970.rounded()))"
    }
  }

  public var shortLabel: String {
    switch self {
    case .minutes(let value):
      if value % 60 == 0, value >= 60 {
        return "\(value / 60)小时"
      }
      return "\(value)分钟"
    case .indefinite:
      return "∞"
    case .until(let date):
      return "直到 \(Self.formatHourMinute(date))"
    }
  }

  public func durationSeconds(relativeTo now: Date = Date()) -> TimeInterval? {
    switch self {
    case .minutes(let value):
      guard value > 0 else { return nil }
      return TimeInterval(value * 60)
    case .indefinite:
      return nil
    case .until(let date):
      return max(0, date.timeIntervalSince(now))
    }
  }

  private static func formatHourMinute(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar.current
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
  }
}

public enum KeepAwakeConfigError: Error, Equatable, Sendable {
  case invalidThreshold(Int)
  case invalidFormat(String)
}

public struct KeepAwakeBatteryPolicy: Equatable, Codable, Sendable {
  public static let supportedThresholds: [Int] = [10, 15, 20, 25, 30]

  public var stopOnLowBattery: Bool
  public var thresholdPercent: Int

  public init(stopOnLowBattery: Bool = true, thresholdPercent: Int = 20) {
    self.stopOnLowBattery = stopOnLowBattery
    self.thresholdPercent = thresholdPercent
  }

  public func validate() throws {
    guard Self.supportedThresholds.contains(thresholdPercent) else {
      throw KeepAwakeConfigError.invalidThreshold(thresholdPercent)
    }
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case stopOnLowBattery
    case thresholdPercent
  }

  private struct DynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  public init(from decoder: Decoder) throws {
    let rawContainer = try decoder.container(keyedBy: DynamicKey.self)
    let allowedKeys = Set(CodingKeys.allCases.map(\.rawValue))
    for key in rawContainer.allKeys {
      guard allowedKeys.contains(key.stringValue) else {
        throw KeepAwakeConfigError.invalidFormat("未知字段: \(key.stringValue)")
      }
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    stopOnLowBattery = try container.decode(Bool.self, forKey: .stopOnLowBattery)
    thresholdPercent = try container.decode(Int.self, forKey: .thresholdPercent)
    try validate()
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(stopOnLowBattery, forKey: .stopOnLowBattery)
    try container.encode(thresholdPercent, forKey: .thresholdPercent)
  }
}

public struct KeepAwakePowerStatus: Equatable, Sendable {
  public let isOnBattery: Bool
  public let batteryPercent: Int?

  public init(isOnBattery: Bool, batteryPercent: Int?) {
    self.isOnBattery = isOnBattery
    self.batteryPercent = batteryPercent
  }
}

public enum KeepAwakeStopReason: String, Equatable, Sendable {
  case userStopped
  case expired
  case lowBattery
  case shutdown
  case assertionFailed
}

public enum KeepAwakeSchedule {
  /// Returns the next occurrence of `(hour, minute)` strictly after `now`.
  /// Uses `.nextTimePreservingSmallerComponents` and `.first` for deterministic DST handling.
  public static func nextOccurrence(
    hour: Int,
    minute: Int,
    after now: Date,
    calendar: Calendar = .current
  ) -> Date? {
    guard (0...23).contains(hour), (0...59).contains(minute) else {
      return nil
    }
    var components = DateComponents()
    components.hour = hour
    components.minute = minute
    components.second = 0
    return calendar.nextDate(
      after: now,
      matching: components,
      matchingPolicy: .nextTimePreservingSmallerComponents,
      repeatedTimePolicy: .first,
      direction: .forward
    )
  }

  public static func shouldStopForBattery(
    policy: KeepAwakeBatteryPolicy,
    power: KeepAwakePowerStatus
  ) -> Bool {
    guard policy.stopOnLowBattery,
      power.isOnBattery,
      let percent = power.batteryPercent
    else {
      return false
    }
    return percent <= policy.thresholdPercent
  }
}

public enum KeepAwakeCommandParser {
  public enum Command: Equatable, Sendable {
    case status
    case activate(KeepAwakePreset)
    case stop
  }

  private static let commandPrefix = "/awake"

  public static func isCommand(_ rawInput: String) -> Bool {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return trimmed == commandPrefix || trimmed.hasPrefix(commandPrefix + " ")
  }

  public static func parse(_ rawInput: String, now: Date = Date(), calendar: Calendar = .current)
    -> Command?
  {
    let body = rawBody(from: rawInput).lowercased()
    if body.isEmpty {
      return .status
    }

    switch body {
    case "off", "stop", "end", "cancel", "关闭", "停止", "取消":
      return .stop
    case "inf", "forever", "always", "∞", "持续", "永久", "一直":
      return .activate(.indefinite)
    case "status", "状态":
      return .status
    default:
      break
    }

    // Explicit clock time HH:mm (e.g. "22:30")
    if let timeTarget = parseClockTime(body, after: now, calendar: calendar) {
      return .activate(.until(timeTarget))
    }

    // Duration forms: "15m", "30", "1h", "2h", "4h", "8h", etc.
    if let minutes = parseMinutes(body) {
      return .activate(.minutes(minutes))
    }

    return nil
  }

  public static func candidates(for rawInput: String, now: Date = Date(), calendar: Calendar = .current)
    -> [CommandCandidateItem]
  {
    let body = rawBody(from: rawInput).lowercased()
    let entries: [(command: String, title: String, subtitle: String, badge: String, icon: String, keywords: [String])] = [
      ("/awake off", "停止防休眠", "立即释放电源断言，恢复系统休眠", "OFF", "moon.zzz", ["off", "stop", "关闭", "停止", "取消"]),
      ("/awake 15m", "防休眠 15 分钟", "保持 Mac 唤醒 15 分钟", "15m", "cup.and.saucer.fill", ["15", "15m", "15分钟", "防休眠"]),
      ("/awake 30m", "防休眠 30 分钟", "保持 Mac 唤醒 30 分钟", "30m", "cup.and.saucer.fill", ["30", "30m", "30分钟", "防休眠"]),
      ("/awake 1h", "防休眠 1 小时", "保持 Mac 唤醒 1 小时", "1h", "cup.and.saucer.fill", ["1h", "60", "60m", "1小时", "防休眠"]),
      ("/awake 2h", "防休眠 2 小时", "保持 Mac 唤醒 2 小时", "2h", "cup.and.saucer.fill", ["2h", "120", "120m", "2小时", "防休眠"]),
      ("/awake 4h", "防休眠 4 小时", "保持 Mac 唤醒 4 小时", "4h", "cup.and.saucer.fill", ["4h", "240", "240m", "4小时", "防休眠"]),
      ("/awake 8h", "防休眠 8 小时", "保持 Mac 唤醒 8 小时", "8h", "cup.and.saucer.fill", ["8h", "480", "480m", "8小时", "防休眠"]),
      ("/awake inf", "持续防休眠", "保持唤醒直到手动停止或低电量自动停", "∞", "infinity", ["inf", "forever", "∞", "持续", "永久", "一直"]),
    ]

    var results: [CommandCandidateItem] = []

    if !body.isEmpty, let parsed = parse(body, now: now, calendar: calendar) {
      if case .activate(let preset) = parsed,
        !entries.contains(where: { $0.command == canonicalCommand(for: preset) })
      {
        results.append(
          CommandCandidateItem(
            id: "awake:custom:\(preset.id)",
            title: "防休眠 \(preset.shortLabel)",
            subtitle: "执行 \(canonicalCommand(for: preset))",
            badge: "SET",
            icon: "cup.and.saucer.fill",
            insertCommandText: canonicalCommand(for: preset)
          )
        )
      }
    }

    for entry in entries {
      if body.isEmpty
        || entry.title.lowercased().contains(body)
        || entry.command.lowercased().contains(body)
        || entry.keywords.contains(where: { $0.contains(body) || body.contains($0) })
      {
        results.append(
          CommandCandidateItem(
            id: "awake:\(entry.command)",
            title: entry.title,
            subtitle: entry.subtitle,
            badge: entry.badge,
            icon: entry.icon,
            insertCommandText: entry.command
          )
        )
      }
    }
    return results
  }

  private static func canonicalCommand(for preset: KeepAwakePreset) -> String {
    switch preset {
    case .minutes(let value):
      value % 60 == 0 && value >= 60 ? "/awake \(value / 60)h" : "/awake \(value)m"
    case .indefinite:
      "/awake inf"
    case .until(let date):
      "/awake \(preset.shortLabel.replacingOccurrences(of: "直到 ", with: ""))"
        .isEmpty ? "/awake \(date.timeIntervalSince1970)" : "/awake \(preset.shortLabel.replacingOccurrences(of: "直到 ", with: ""))"
    }
  }

  private static func rawBody(from rawInput: String) -> String {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    if lower == commandPrefix {
      return ""
    }
    if lower.hasPrefix(commandPrefix + " ") {
      return String(trimmed.dropFirst(commandPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return trimmed
  }

  private static func parseMinutes(_ text: String) -> Int? {
    if text.hasSuffix("m") {
      let digits = text.dropLast()
      guard isDigits(digits), let minutes = Int(digits), (1...1_440).contains(minutes) else {
        return nil
      }
      return minutes
    }
    if text.hasSuffix("h") {
      let digits = text.dropLast()
      guard isDigits(digits), let hours = Int(digits), (1...24).contains(hours) else {
        return nil
      }
      return hours * 60
    }
    if isDigits(Substring(text)), let minutes = Int(text), (1...1_440).contains(minutes) {
      return minutes
    }
    return nil
  }

  private static func parseClockTime(_ text: String, after now: Date, calendar: Calendar) -> Date? {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2,
      (1...2).contains(parts[0].count),
      parts[1].count == 2,
      isDigits(parts[0]),
      isDigits(parts[1]),
      let hour = Int(parts[0]),
      let minute = Int(parts[1])
    else {
      return nil
    }
    return KeepAwakeSchedule.nextOccurrence(hour: hour, minute: minute, after: now, calendar: calendar)
  }

  private static func isDigits(_ slice: Substring) -> Bool {
    !slice.isEmpty && slice.utf8.allSatisfy { (48...57).contains($0) }
  }
}
