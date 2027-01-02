import Darwin
import Foundation

public enum CompanionScheduleError: Error, Equatable, Sendable {
  case invalidExpression
  case invalidSchedule
  case duplicateID
  case unsupportedVersion(Int)
  case corrupted
  case unsafeStorage
  case storageBusy
  case readFailed
  case writeFailed
  case writeConflict
  case sizeLimit
}

/// Numeric five-field cron. Sunday is 0 or 7; restricted day-of-month and
/// day-of-week fields use cron's OR rule. Names, macros and seconds are rejected.
public struct CompanionCronExpression: Equatable, Sendable {
  public let expression: String
  private let fields: [Field]

  private struct Field: Equatable, Sendable {
    let values: Set<Int>
    let wildcard: Bool

    init(_ text: Substring, bounds: ClosedRange<Int>, sunday: Bool = false) throws {
      var result: Set<Int> = []
      for item in text.split(separator: ",", omittingEmptySubsequences: false) {
        let parts = item.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { throw CompanionScheduleError.invalidExpression }
        let step = try parts.count == 2 ? Self.number(parts[1]) : 1
        guard step > 0, step <= bounds.upperBound - bounds.lowerBound + 1 else {
          throw CompanionScheduleError.invalidExpression
        }
        let range: ClosedRange<Int>
        if parts[0] == "*" {
          range = bounds
        } else {
          let endpoints = parts[0].split(separator: "-", omittingEmptySubsequences: false)
          guard (1...2).contains(endpoints.count) else {
            throw CompanionScheduleError.invalidExpression
          }
          let first = try Self.number(endpoints[0])
          let last =
            try endpoints.count == 2
            ? Self.number(endpoints[1]) : (parts.count == 2 ? bounds.upperBound : first)
          guard bounds.contains(first), bounds.contains(last), first <= last else {
            throw CompanionScheduleError.invalidExpression
          }
          range = first...last
        }
        for value in stride(from: range.lowerBound, through: range.upperBound, by: step) {
          result.insert(sunday && value == 7 ? 0 : value)
        }
      }
      guard !result.isEmpty else { throw CompanionScheduleError.invalidExpression }
      values = result
      wildcard = text == "*"
    }

    private static func number(_ text: Substring) throws -> Int {
      guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(text)
      else {
        throw CompanionScheduleError.invalidExpression
      }
      return value
    }
  }

  public init(_ expression: String) throws {
    guard expression.utf8.count <= 256,
      expression.utf8.allSatisfy({ $0 == 32 || $0 == 9 || (42...57).contains($0) })
    else { throw CompanionScheduleError.invalidExpression }
    let parts = expression.split(whereSeparator: { $0 == " " || $0 == "\t" })
    guard parts.count == 5 else { throw CompanionScheduleError.invalidExpression }
    fields = try [
      Field(parts[0], bounds: 0...59), Field(parts[1], bounds: 0...23),
      Field(parts[2], bounds: 1...31), Field(parts[3], bounds: 1...12),
      Field(parts[4], bounds: 0...7, sunday: true),
    ]
    self.expression = parts.joined(separator: " ")
    let maximumDays = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    if fields[4].wildcard {
      guard
        fields[3].values.contains(where: { month in
          fields[2].values.contains(where: { $0 <= maximumDays[month - 1] })
        })
      else { throw CompanionScheduleError.invalidExpression }
    }
  }

  /// Matches the local calendar minute; seconds do not change cron membership.
  public func matches(_ date: Date, in timeZone: TimeZone) -> Bool {
    guard date.timeIntervalSince1970.isFinite else { return false }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return matches(calendar.dateComponents([.month, .day, .weekday, .hour, .minute], from: date))
  }

  private func matches(_ parts: DateComponents) -> Bool {
    guard let month = parts.month, let day = parts.day, let weekday = parts.weekday,
      let hour = parts.hour, let minute = parts.minute,
      fields[3].values.contains(month), fields[1].values.contains(hour),
      fields[0].values.contains(minute)
    else { return false }
    let dayMatches = fields[2].values.contains(day)
    let weekdayMatches = fields[4].values.contains(weekday - 1)
    if fields[2].wildcard { return weekdayMatches }
    if fields[4].wildcard { return dayMatches }
    return dayMatches || weekdayMatches
  }

  /// Missing spring-forward minutes are skipped. The default fall-back policy
  /// fires the first occurrence; `.both` gives each UTC offset its own instance.
  public func nextOccurrence(
    after date: Date, in timeZone: TimeZone,
    repeatedTimePolicy: CompanionScheduleRepeatedTimePolicy = .first
  ) -> Date? {
    occurrence(
      from: date, through: Date(timeIntervalSince1970: 253_402_300_800),
      in: timeZone, forward: true, repeated: repeatedTimePolicy
    )
  }

  fileprivate func latestOccurrence(
    at date: Date, after lowerBound: Date, in timeZone: TimeZone,
    repeatedTimePolicy: CompanionScheduleRepeatedTimePolicy
  ) -> Date? {
    occurrence(
      from: date, through: lowerBound, in: timeZone, forward: false, repeated: repeatedTimePolicy)
  }

  private func occurrence(
    from date: Date, through bound: Date, in timeZone: TimeZone,
    forward: Bool, repeated: CompanionScheduleRepeatedTimePolicy
  ) -> Date? {
    guard date.timeIntervalSince1970.isFinite, bound.timeIntervalSince1970.isFinite else {
      return nil
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    var day = calendar.startOfDay(for: date)
    // A Gregorian cycle bounds even sparse leap-day expressions.
    for _ in 0...146_097 {
      guard let interval = calendar.dateInterval(of: .day, for: day) else { return nil }
      if forward ? interval.start > bound : interval.end <= bound { return nil }
      let components = calendar.dateComponents([.month, .day, .weekday], from: day)
      var probe = components
      probe.hour = fields[1].values.first
      probe.minute = fields[0].values.first
      if matches(probe) {
        let start =
          forward ? max(interval.start, date) : min(interval.end.addingTimeInterval(-1), date)
        guard let minute = calendar.dateInterval(of: .minute, for: start) else { return nil }
        var candidate = minute.start
        if forward && candidate <= date { candidate = candidate.addingTimeInterval(60) }
        while candidate >= interval.start && candidate < interval.end {
          if forward ? candidate > bound : candidate <= bound { break }
          let parts = calendar.dateComponents(
            [.month, .day, .weekday, .hour, .minute], from: candidate)
          if matches(parts),
            acceptsRepeatedMinute(
              candidate, interval: interval, calendar: calendar, policy: repeated)
          {
            return candidate
          }
          candidate = candidate.addingTimeInterval(forward ? 60 : -60)
        }
      }
      guard let nextDay = calendar.date(byAdding: .day, value: forward ? 1 : -1, to: day),
        nextDay != day
      else {
        return nil
      }
      day = calendar.startOfDay(for: nextDay)
    }
    return nil
  }

  private func acceptsRepeatedMinute(
    _ date: Date, interval: DateInterval, calendar: Calendar,
    policy: CompanionScheduleRepeatedTimePolicy
  ) -> Bool {
    if policy == .both { return true }
    let zone = calendar.timeZone
    let repeatedSeconds =
      zone.secondsFromGMT(for: interval.start)
      - zone.secondsFromGMT(for: interval.end.addingTimeInterval(-1))
    if repeatedSeconds <= 0 { return true }
    // Foundation's repeatedTimePolicy does not consistently select the last
    // minute in non-hour transitions (for example Australia/Lord_Howe).
    let other = date.addingTimeInterval(
      Double(policy == .first ? -repeatedSeconds : repeatedSeconds))
    let units: Set<Calendar.Component> = [.era, .year, .month, .day, .hour, .minute]
    return calendar.dateComponents(units, from: date) != calendar.dateComponents(units, from: other)
  }
}

public enum CompanionScheduleRepeatedTimePolicy: String, Codable, Sendable {
  case first, last, both
}

public enum CompanionScheduleMisfirePolicy: String, Codable, Sendable {
  /// Only the current calendar minute is eligible.
  case skip
  /// Coalesce missed occurrences into the most recent one, without an age limit.
  case runOnce
  case runOnceIfWithinMinutes
}

public struct CompanionScheduleQuietHours: Codable, Equatable, Sendable {
  public let startMinute: Int
  public let endMinute: Int

  public init(startMinute: Int = 23 * 60 + 30, endMinute: Int = 8 * 60 + 30) throws {
    guard (0..<1440).contains(startMinute), (0..<1440).contains(endMinute) else {
      throw CompanionScheduleError.invalidSchedule
    }
    self.startMinute = startMinute
    self.endMinute = endMinute
  }

  public func contains(_ date: Date, in timeZone: TimeZone) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    if startMinute == endMinute { return false }
    return startMinute < endMinute
      ? (startMinute..<endMinute).contains(minute)
      : minute >= startMinute || minute < endMinute
  }
}

/// Text reminders only. This DTO cannot represent a workflow, executable or script.
public struct CompanionSchedule: Codable, Equatable, Identifiable, Sendable {
  public let id: String
  public var enabled: Bool
  private let kind: String
  fileprivate var schedule: Timing
  fileprivate var suppression: Suppression
  private let action: Action
  private let delivery: Delivery

  public var title: String { action.title ?? message }
  public var message: String { action.message }
  public var expression: String { schedule.cronExpression }
  public var timeZoneIdentifier: String { schedule.timeZone }
  public var misfirePolicy: CompanionScheduleMisfirePolicy { schedule.misfirePolicy }
  public var lastFiredInstanceID: String? { schedule.lastFiredInstanceID }
  public var lastEvaluatedAt: Date { schedule.lastEvaluatedAt }

  fileprivate struct Timing: Codable, Equatable, Sendable {
    let cronExpression: String
    let timeZone: String
    let misfirePolicy: CompanionScheduleMisfirePolicy
    let misfireWindowMinutes: Int
    let repeatedTimePolicy: CompanionScheduleRepeatedTimePolicy
    let createdAt: Date
    var lastEvaluatedAt: Date
    var lastFiredInstanceID: String?
    var lastFiredAt: Date?
    var lastDeliveredAt: Date?
  }

  fileprivate struct Suppression: Codable, Equatable, Sendable {
    let respectQuietHours: Bool
    var quietHours: CompanionScheduleQuietHours
    let suppressInMeetingOrFullscreen: Bool
    let skipOnLowBattery: Bool
    let cooldownMinutes: Int
  }

  private struct Action: Codable, Equatable, Sendable {
    let type: String
    let message: String
    let title: String?
  }

  private struct Delivery: Codable, Equatable, Sendable {
    let defaultChannel: String
    let allowJevGate: Bool
    let priority: String
  }

  public init(
    id: String = UUID().uuidString, expression: String, message: String,
    timeZone: TimeZone, now: Date, enabled: Bool = true,
    misfirePolicy: CompanionScheduleMisfirePolicy = .runOnceIfWithinMinutes,
    misfireWindowMinutes: Int = 60,
    repeatedTimePolicy: CompanionScheduleRepeatedTimePolicy = .first,
    quietHours: CompanionScheduleQuietHours? = nil, respectQuietHours: Bool = true,
    cooldownMinutes: Int = 0, title: String? = nil
  ) throws {
    let cron = try CompanionCronExpression(expression)
    self.id = id
    self.enabled = enabled
    kind = "cron"
    schedule = Timing(
      cronExpression: cron.expression, timeZone: timeZone.identifier,
      misfirePolicy: misfirePolicy, misfireWindowMinutes: misfireWindowMinutes,
      repeatedTimePolicy: repeatedTimePolicy, createdAt: now, lastEvaluatedAt: now
    )
    suppression = Suppression(
      respectQuietHours: respectQuietHours,
      quietHours: try quietHours ?? CompanionScheduleQuietHours(),
      suppressInMeetingOrFullscreen: true, skipOnLowBattery: true, cooldownMinutes: cooldownMinutes
    )
    action = Action(type: "textReminder", message: message, title: title)
    delivery = Delivery(defaultChannel: "silentBubble", allowJevGate: false, priority: "normal")
    try validate()
  }

  fileprivate func validate() throws {
    guard !title.isEmpty, title.utf8.count <= 4096, !title.utf8.contains(0),
      !id.isEmpty, id.utf8.count <= 128,
      id.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
          || $0 == 95
      }),
      !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      message.utf8.count <= 4096, !message.utf8.contains(0), kind == "cron",
      action.type == "textReminder", delivery.defaultChannel == "silentBubble",
      !delivery.allowJevGate, delivery.priority == "normal",
      TimeZone(identifier: schedule.timeZone) != nil,
      (1...525_600).contains(schedule.misfireWindowMinutes),
      (0...525_600).contains(suppression.cooldownMinutes),
      suppression.suppressInMeetingOrFullscreen, suppression.skipOnLowBattery,
      Self.validDate(schedule.createdAt), Self.validDate(schedule.lastEvaluatedAt),
      schedule.lastEvaluatedAt >= schedule.createdAt
    else { throw CompanionScheduleError.invalidSchedule }
    _ = try CompanionCronExpression(expression)
    _ = try CompanionScheduleQuietHours(
      startMinute: suppression.quietHours.startMinute, endMinute: suppression.quietHours.endMinute
    )
    if let fired = schedule.lastFiredAt {
      guard Self.validDate(fired), fired > schedule.createdAt, fired <= schedule.lastEvaluatedAt,
        let zone = TimeZone(identifier: schedule.timeZone),
        schedule.lastFiredInstanceID == Self.instanceID(at: fired, in: zone),
        let delivered = schedule.lastDeliveredAt, Self.validDate(delivered),
        delivered >= fired, delivered <= schedule.lastEvaluatedAt
      else { throw CompanionScheduleError.invalidSchedule }
    } else if schedule.lastFiredInstanceID != nil || schedule.lastDeliveredAt != nil {
      throw CompanionScheduleError.invalidSchedule
    }
  }

  fileprivate static func validDate(_ date: Date) -> Bool {
    date.timeIntervalSince1970.isFinite && date >= Date(timeIntervalSince1970: 0)
      && date < Date(timeIntervalSince1970: 253_402_300_800)
  }

  public static func instanceID(at date: Date, in timeZone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    let offset = timeZone.secondsFromGMT(for: date)
    return String(
      format: "%04d-%02d-%02dT%02d:%02d%@%02d:%02d",
      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0,
      offset < 0 ? "-" : "+", abs(offset) / 3600, abs(offset) % 3600 / 60
    )
  }
}

public struct CompanionScheduleEvaluation: Sendable {
  public let schedules: [CompanionSchedule]
  public let messages: [String]
}

/// Pure evaluation: the caller persists the returned schedules before delivery.
public enum CompanionScheduleEngine {
  public static func evaluate(
    _ schedules: [CompanionSchedule], at now: Date, suppressed: Bool
  ) throws -> CompanionScheduleEvaluation {
    guard CompanionSchedule.validDate(now) else { throw CompanionScheduleError.invalidSchedule }
    var updated = schedules
    var messages: [String] = []
    for index in updated.indices {
      try updated[index].validate()
      var job = updated[index]
      guard now > job.schedule.lastEvaluatedAt else { continue }
      let previous = job.schedule.lastEvaluatedAt
      job.schedule.lastEvaluatedAt = now
      defer { updated[index] = job }
      guard job.enabled, !suppressed, let zone = TimeZone(identifier: job.timeZoneIdentifier) else {
        continue
      }
      let quiet = job.suppression.quietHours
      if job.suppression.respectQuietHours && quiet.contains(now, in: zone) { continue }
      var lowerBound = previous
      switch job.schedule.misfirePolicy {
      case .skip:
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if let minute = calendar.dateInterval(of: .minute, for: now) {
          lowerBound = max(lowerBound, minute.start.addingTimeInterval(-0.001))
        }
      case .runOnce: break
      case .runOnceIfWithinMinutes:
        lowerBound = max(
          lowerBound,
          now.addingTimeInterval(-Double(job.schedule.misfireWindowMinutes) * 60 - 0.001))
      }
      let cron = try CompanionCronExpression(job.expression)
      guard
        let occurrence = cron.latestOccurrence(
          at: now, after: lowerBound, in: zone, repeatedTimePolicy: job.schedule.repeatedTimePolicy
        )
      else { continue }
      if job.suppression.respectQuietHours && quiet.contains(occurrence, in: zone) { continue }
      let instanceID = CompanionSchedule.instanceID(at: occurrence, in: zone)
      guard instanceID != job.schedule.lastFiredInstanceID else { continue }
      if let delivered = job.schedule.lastDeliveredAt,
        now.timeIntervalSince(delivered) < Double(job.suppression.cooldownMinutes) * 60
      {
        continue
      }
      job.schedule.lastFiredInstanceID = instanceID
      job.schedule.lastFiredAt = occurrence
      job.schedule.lastDeliveredAt = now
      messages.append(job.message)
    }
    return CompanionScheduleEvaluation(schedules: updated, messages: messages)
  }
}

/// Lazy I/O keeps construction/default-off startup inert. Every operation reloads
/// under an advisory directory lock; corruption latches this actor closed until
/// the host explicitly recovers the file and constructs a new store.
public actor CompanionScheduleStore {
  public static let maximumFileBytes = 256 * 1024
  public static let maximumSchedules = 256
  private let url: URL
  private var blocked: CompanionScheduleError?
  private var originalData: Data?

  private struct Document: Codable {
    let schemaVersion: Int
    var updatedAt: Date
    var jobs: [CompanionSchedule]
  }

  public init(url: URL) { self.url = url }

  public func add(expression: String, message: String, timeZone: TimeZone, now: Date) throws {
    try add(
      CompanionSchedule(expression: expression, message: message, timeZone: timeZone, now: now))
  }

  /// Advanced construction configures misfire, DST repetition, quiet hours and cooldown.
  public func add(_ schedule: CompanionSchedule) throws {
    try schedule.validate()
    try transaction(create: true) { directory in
      var document = try load(directory)
      guard !document.jobs.contains(where: { $0.id == schedule.id }) else {
        throw CompanionScheduleError.duplicateID
      }
      guard document.jobs.count < Self.maximumSchedules else {
        throw CompanionScheduleError.sizeLimit
      }
      document.jobs.append(schedule)
      document.updatedAt = max(document.updatedAt, schedule.schedule.createdAt)
      try save(document, directory: directory)
    }
  }

  /// At-most-once delivery: commit consumed instances before returning text.
  /// Suppressed/disabled/quiet occurrences are consumed, never queued for release.
  public func due(at now: Date, suppressed: Bool) throws -> [String] {
    guard CompanionSchedule.validDate(now) else { throw CompanionScheduleError.invalidSchedule }
    return try transaction(create: false) { directory in
      guard let directory else { return [] }
      var document = try load(directory)
      let result = try CompanionScheduleEngine.evaluate(
        document.jobs, at: now, suppressed: suppressed)
      if document.jobs != result.schedules {
        document.jobs = result.schedules
        document.updatedAt = max(document.updatedAt, now)
        try save(document, directory: directory)
      }
      return result.messages
    }
  }

  public func setEnabled(id: String, enabled: Bool, now: Date) throws {
    guard CompanionSchedule.validDate(now) else { throw CompanionScheduleError.invalidSchedule }
    try transaction(create: false) { directory in
      guard let directory else { throw CompanionScheduleError.invalidSchedule }
      var document = try load(directory)
      guard let index = document.jobs.firstIndex(where: { $0.id == id })
      else { throw CompanionScheduleError.invalidSchedule }
      document.jobs[index].enabled = enabled
      document.jobs[index].schedule.lastEvaluatedAt = max(document.jobs[index].lastEvaluatedAt, now)
      document.updatedAt = max(document.updatedAt, now)
      try save(document, directory: directory)
    }
  }

  public func updateQuietHours(_ hours: CompanionScheduleQuietHours) throws {
    try transaction(create: false) { directory in
      guard let directory else { return }
      var document = try load(directory)
      guard document.jobs.contains(where: { $0.suppression.quietHours != hours }) else { return }
      for index in document.jobs.indices { document.jobs[index].suppression.quietHours = hours }
      try save(document, directory: directory)
    }
  }

  public func remove(id: String) throws {
    try transaction(create: false) { directory in
      guard let directory else { return }
      var document = try load(directory)
      let count = document.jobs.count
      document.jobs.removeAll(where: { $0.id == id })
      if count != document.jobs.count { try save(document, directory: directory) }
    }
  }

  public func list() throws -> [CompanionSchedule] {
    try transaction(create: false) { directory in
      guard let directory else { return [] }
      return try load(directory).jobs
    }
  }

  private func transaction<T>(create: Bool, _ operation: (Int32?) throws -> T) throws -> T {
    if let blocked { throw blocked }
    guard url.isFileURL, url.host == nil || url.host == "localhost",
      url.path.hasPrefix("/"), !url.path.utf8.contains(0),
      !url.lastPathComponent.isEmpty, url.lastPathComponent != ".", url.lastPathComponent != ".."
    else { throw CompanionScheduleError.unsafeStorage }
    let parent = url.deletingLastPathComponent().standardizedFileURL
    var status = stat()
    if lstat(parent.path, &status) != 0 {
      guard errno == ENOENT else { throw CompanionScheduleError.unsafeStorage }
      if !create { return try operation(nil) }
      do {
        try FileManager.default.createDirectory(
          at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
      } catch { throw CompanionScheduleError.writeFailed }
      guard lstat(parent.path, &status) == 0 else { throw CompanionScheduleError.unsafeStorage }
    }
    guard Self.privateDirectory(status) else { throw CompanionScheduleError.unsafeStorage }
    let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard directory >= 0 else { throw CompanionScheduleError.unsafeStorage }
    defer { _ = close(directory) }
    var held = stat()
    guard fstat(directory, &held) == 0, Self.privateDirectory(held), Self.sameIdentity(status, held)
    else {
      throw CompanionScheduleError.unsafeStorage
    }
    guard flock(directory, LOCK_EX | LOCK_NB) == 0 else { throw CompanionScheduleError.storageBusy }
    defer { _ = flock(directory, LOCK_UN) }
    do { return try operation(directory) } catch let error as CompanionScheduleError {
      switch error {
      case .corrupted, .unsupportedVersion: blocked = error
      default: break
      }
      throw error
    }
  }

  private func load(_ directory: Int32?) throws -> Document {
    guard let directory, let data = try read(directory) else {
      originalData = nil
      return Document(schemaVersion: 1, updatedAt: Date(timeIntervalSince1970: 0), jobs: [])
    }
    originalData = data
    do {
      let json = try JSONSerialization.jsonObject(with: data)
      guard let root = json as? [String: Any], let version = root["schemaVersion"] as? Int else {
        throw CompanionScheduleError.corrupted
      }
      guard version == 1 else { throw CompanionScheduleError.unsupportedVersion(version) }
      try Self.checkKeys(root, allowed: ["schemaVersion", "updatedAt", "jobs"])
      guard let jobs = root["jobs"] as? [[String: Any]], jobs.count <= Self.maximumSchedules else {
        throw CompanionScheduleError.corrupted
      }
      for job in jobs {
        try Self.checkKeys(
          job, allowed: ["id", "enabled", "kind", "schedule", "suppression", "action", "delivery"])
        for (name, keys) in [
          (
            "schedule",
            [
              "cronExpression", "timeZone", "misfirePolicy", "misfireWindowMinutes",
              "repeatedTimePolicy", "createdAt", "lastEvaluatedAt", "lastFiredInstanceID",
              "lastFiredAt", "lastDeliveredAt",
            ]
          ),
          (
            "suppression",
            [
              "respectQuietHours", "quietHours", "suppressInMeetingOrFullscreen",
              "skipOnLowBattery", "cooldownMinutes",
            ]
          ),
          ("action", ["type", "message", "title"]),
          ("delivery", ["defaultChannel", "allowJevGate", "priority"]),
        ] {
          guard let child = job[name] as? [String: Any] else {
            throw CompanionScheduleError.corrupted
          }
          try Self.checkKeys(child, allowed: Set(keys))
        }
        if let suppression = job["suppression"] as? [String: Any],
          let quiet = suppression["quietHours"] as? [String: Any]
        {
          try Self.checkKeys(quiet, allowed: ["startMinute", "endMinute"])
        }
      }
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .custom { decoder in
        let text = try decoder.singleValueContainer().decode(String.self)
        if let date = try? Date(
          text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        {
          return date
        }
        return try Date(text, strategy: .iso8601)
      }
      let document = try decoder.decode(Document.self, from: data)
      guard CompanionSchedule.validDate(document.updatedAt),
        Set(document.jobs.map(\.id)).count == document.jobs.count
      else {
        throw CompanionScheduleError.corrupted
      }
      for job in document.jobs { try job.validate() }
      return document
    } catch let error as CompanionScheduleError {
      if case .unsupportedVersion = error { throw error }
      throw CompanionScheduleError.corrupted
    } catch { throw CompanionScheduleError.corrupted }
  }

  private static func checkKeys(_ object: [String: Any], allowed: Set<String>) throws {
    guard Set(object.keys).isSubset(of: allowed) else { throw CompanionScheduleError.corrupted }
  }

  private func read(_ directory: Int32) throws -> Data? {
    var before = stat()
    if fstatat(directory, url.lastPathComponent, &before, AT_SYMLINK_NOFOLLOW) != 0 {
      if errno == ENOENT { return nil }
      throw CompanionScheduleError.readFailed
    }
    guard Self.privateFile(before) else { throw CompanionScheduleError.unsafeStorage }
    guard before.st_size <= Self.maximumFileBytes else { throw CompanionScheduleError.corrupted }
    let file = openat(
      directory, url.lastPathComponent, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard file >= 0 else { throw CompanionScheduleError.unsafeStorage }
    defer { _ = close(file) }
    var held = stat()
    guard fstat(file, &held) == 0, Self.privateFile(held), Self.sameIdentity(before, held) else {
      throw CompanionScheduleError.unsafeStorage
    }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 8192)
    while true {
      let count = Darwin.read(file, &buffer, buffer.count)
      if count < 0 && errno == EINTR { continue }
      guard count >= 0 else { throw CompanionScheduleError.readFailed }
      if count == 0 { break }
      guard data.count + count <= Self.maximumFileBytes else {
        throw CompanionScheduleError.corrupted
      }
      data.append(contentsOf: buffer[..<count])
    }
    var after = stat()
    guard fstat(file, &after) == 0, Self.privateFile(after), Self.sameIdentity(held, after),
      held.st_size == after.st_size, data.count == after.st_size,
      held.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
      held.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
      held.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
      held.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec
    else { throw CompanionScheduleError.readFailed }
    return data
  }

  private func save(_ document: Document, directory: Int32?) throws {
    guard let directory else { throw CompanionScheduleError.writeFailed }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var container = encoder.singleValueContainer()
      try container.encode(
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
    let data: Data
    do { data = try encoder.encode(document) } catch { throw CompanionScheduleError.writeFailed }
    guard data.count <= Self.maximumFileBytes else { throw CompanionScheduleError.sizeLimit }
    let temporary = ".schedules-" + UUID().uuidString
    let file = openat(
      directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard file >= 0 else { throw CompanionScheduleError.writeFailed }
    defer {
      _ = close(file)
      _ = unlinkat(directory, temporary, 0)
    }
    guard fchmod(file, 0o600) == 0 else { throw CompanionScheduleError.writeFailed }
    try data.withUnsafeBytes { bytes in
      var written = 0
      while written < bytes.count {
        let count = Darwin.write(
          file, bytes.baseAddress!.advanced(by: written), bytes.count - written)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { throw CompanionScheduleError.writeFailed }
        written += count
      }
    }
    guard fsync(file) == 0 else { throw CompanionScheduleError.writeFailed }
    var parent = stat()
    var held = stat()
    guard lstat(url.deletingLastPathComponent().standardizedFileURL.path, &parent) == 0,
      fstat(directory, &held) == 0, Self.privateDirectory(parent), Self.sameIdentity(parent, held)
    else { throw CompanionScheduleError.unsafeStorage }
    // Revalidate the destination; never replace an unsafe file even after loading.
    guard try read(directory) == originalData else { throw CompanionScheduleError.writeConflict }
    guard renameat(directory, temporary, directory, url.lastPathComponent) == 0,
      fsync(directory) == 0
    else {
      throw CompanionScheduleError.writeFailed
    }
  }

  private static func privateDirectory(_ status: stat) -> Bool {
    status.st_mode & S_IFMT == S_IFDIR && status.st_uid == geteuid()
      && status.st_mode & 0o7777 == 0o700
  }

  private static func privateFile(_ status: stat) -> Bool {
    status.st_mode & S_IFMT == S_IFREG && status.st_uid == geteuid()
      && status.st_nlink == 1 && status.st_mode & 0o7777 == 0o600 && status.st_size >= 0
  }

  private static func sameIdentity(_ lhs: stat, _ rhs: stat) -> Bool {
    lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino
  }
}
