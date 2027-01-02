import Foundation
import Testing

@testable import DevPilotCore

struct CompanionScheduleTests {
  private func date(_ iso: String) throws -> Date { try Date(iso, strategy: .iso8601) }

  private func location() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("CompanionSchedule-\(UUID().uuidString)", isDirectory: true)
      .appendingPathComponent("schedules.json")
  }

  @Test(arguments: [
    "", "@daily", "60 * * * *", "0 24 * * *", "* * 31 4 *", "0 0 1 0 *", "0 0 * * 8",
    "1,,2 * * * *", "*/0 * * * *", "3-1 * * * *", "0 0 * * MON", "* * * * * *",
    "0 0 * * *\n", "0 0 * * *;echo", "０ 0 * * *", String(repeating: "1", count: 260),
  ])
  func invalidExpressions(_ text: String) {
    #expect(throws: CompanionScheduleError.invalidExpression) {
      try CompanionCronExpression(text)
    }
  }

  @Test func numericListsStepsSundayAndRestrictedDaysUseLocalTime() throws {
    let sunday = try date("2024-01-07T01:15:59Z")
    let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let cron = try CompanionCronExpression("  0-30/15\t9,16  8 * 7 ")
    #expect(cron.expression == "0-30/15 9,16 8 * 7")
    #expect(cron.matches(sunday, in: shanghai))
    #expect(!cron.matches(sunday, in: .gmt))
    #expect(cron.matches(sunday.addingTimeInterval(86400), in: shanghai))
    #expect(!cron.matches(sunday.addingTimeInterval(172800), in: shanghai))
    #expect(!cron.matches(sunday.addingTimeInterval(60), in: shanghai))
    #expect(try CompanionCronExpression("15 9 * * 0").matches(sunday, in: shanghai))
    let leap = try CompanionCronExpression("0 0 29 2 *")
    let previous = try date("2096-02-29T00:00:00Z")
    let next = try date("2104-02-29T00:00:00Z")
    #expect(leap.nextOccurrence(after: previous, in: .gmt) == next)
  }

  @Test func missingAndRepeatedMinutesRespectDSTPolicy() throws {
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    let spring = try CompanionCronExpression("30 2 * * *")
    let beforeGap = try date("2024-03-10T05:00:00Z")
    let nextDay = try date("2024-03-11T06:30:00Z")
    #expect(spring.nextOccurrence(after: beforeGap, in: zone) == nextDay)
    let fall = try CompanionCronExpression("30 1 * * *")
    let before = try date("2024-11-03T04:00:00Z")
    let early = try date("2024-11-03T05:30:00Z")
    let late = try date("2024-11-03T06:30:00Z")
    #expect(fall.nextOccurrence(after: before, in: zone) == early)
    #expect(fall.nextOccurrence(after: before, in: zone, repeatedTimePolicy: .last) == late)
    #expect(fall.nextOccurrence(after: early, in: zone, repeatedTimePolicy: .both) == late)
    #expect(CompanionSchedule.instanceID(at: early, in: zone) == "2024-11-03T01:30-04:00")
    #expect(CompanionSchedule.instanceID(at: late, in: zone) == "2024-11-03T01:30-05:00")
  }

  @Test func missedJobsCoalesceAndHonorExactWindow() throws {
    let start = try date("2024-01-01T08:59:00Z")
    func job(_ policy: CompanionScheduleMisfirePolicy) throws -> CompanionSchedule {
      try CompanionSchedule(
        expression: "0 9 * * *", message: policy.rawValue, timeZone: .gmt,
        now: start, misfirePolicy: policy, misfireWindowMinutes: 10)
    }
    let jobs = try [job(.skip), job(.runOnce), job(.runOnceIfWithinMinutes)]
    let cutoff = try date("2024-01-03T09:10:00Z")
    let current = try CompanionScheduleEngine.evaluate(jobs, at: cutoff, suppressed: false)
    #expect(current.messages == ["runOnce", "runOnceIfWithinMinutes"])
    #expect(current.schedules[1].lastFiredInstanceID == "2024-01-03T09:00+00:00")
    let late = try CompanionScheduleEngine.evaluate(
      jobs, at: cutoff.addingTimeInterval(1), suppressed: false)
    #expect(late.messages == ["runOnce"])
    let repeatCheck = try CompanionScheduleEngine.evaluate(
      current.schedules, at: cutoff.addingTimeInterval(1), suppressed: false)
    #expect(repeatCheck.messages.isEmpty)
  }

  @Test func quietHoursCoverOccurrenceAndDeliveryAndRespectCooldown() throws {
    let start = try date("2024-01-01T23:29:00Z")
    let quietStart = start.addingTimeInterval(60)
    let quietEnd = try date("2024-01-02T08:30:00Z")
    let quiet = try CompanionScheduleQuietHours()
    #expect(!quiet.contains(start, in: .gmt))
    #expect(quiet.contains(quietStart, in: .gmt))
    #expect(quiet.contains(quietEnd.addingTimeInterval(-1), in: .gmt))
    #expect(!quiet.contains(quietEnd, in: .gmt))
    let nightly = try CompanionSchedule(
      expression: "30 23 * * *", message: "nightly", timeZone: .gmt, now: start,
      misfirePolicy: .runOnce)
    for now in [quietStart, quietEnd] {
      let result = try CompanionScheduleEngine.evaluate([nightly], at: now, suppressed: false)
      #expect(result.messages.isEmpty)
    }
    let periodic = try CompanionSchedule(
      expression: "* * * * *", message: "periodic", timeZone: .gmt, now: start,
      respectQuietHours: false, cooldownMinutes: 2)
    var jobs = [periodic]
    for minute in 1...3 {
      let result = try CompanionScheduleEngine.evaluate(
        jobs, at: start.addingTimeInterval(Double(minute * 60)), suppressed: false)
      #expect(result.messages == (minute == 2 ? [] : ["periodic"]))
      jobs = result.schedules
    }
  }

  @Test func privateStoreSurvivesRestartWithoutReplayingSuppressedOrDisabledRuns() async throws {
    let url = location()
    let directory = url.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CompanionScheduleStore(url: url)
    let start = try date("2024-01-01T09:00:00Z")
    func tick(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute * 60)) }
    #expect(try await store.list().isEmpty)
    #expect(try await store.due(at: start, suppressed: false).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: directory.path))
    let job = try CompanionSchedule(
      expression: "* * * * *", message: "休息一下", timeZone: .gmt, now: start, title: "休息")
    try await store.add(job)
    await #expect(throws: CompanionScheduleError.duplicateID) { try await store.add(job) }
    for (path, mode) in [(directory, 0o700), (url, 0o600)] {
      let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
      #expect(attributes[.posixPermissions] as? Int == mode)
    }
    #expect(try await store.due(at: tick(1), suppressed: false) == ["休息一下"])
    let restarted = CompanionScheduleStore(url: url)
    let persisted = try #require(try await restarted.list().first)
    #expect(persisted.title == "休息")
    #expect(persisted.lastFiredInstanceID == "2024-01-01T09:01+00:00")
    #expect(try await restarted.due(at: tick(1), suppressed: false).isEmpty)
    #expect(try await restarted.due(at: start, suppressed: false).isEmpty)
    #expect(try await restarted.due(at: tick(2), suppressed: true).isEmpty)
    #expect(try await store.due(at: tick(2).addingTimeInterval(5), suppressed: false).isEmpty)
    try await store.setEnabled(id: job.id, enabled: false, now: tick(2))
    #expect(try await restarted.due(at: tick(3), suppressed: false).isEmpty)
    try await restarted.setEnabled(id: job.id, enabled: true, now: tick(5))
    #expect(try await store.due(at: tick(5).addingTimeInterval(5), suppressed: false).isEmpty)
    try await store.updateQuietHours(.init(startMinute: 540, endMinute: 547))
    #expect(try await restarted.due(at: tick(6), suppressed: false).isEmpty)
    #expect(try await restarted.due(at: tick(7), suppressed: false) == ["休息一下"])
    try await store.remove(id: job.id)
    #expect(try await restarted.list().isEmpty)
  }

  @Test(arguments: ["{", #"{"schemaVersion":99}"#, #"{"schemaVersion":1,"jobs":[],"unknown":7}"#])
  func invalidDocumentPreservedAndLatched(_ document: String) async throws {
    let url = location()
    let directory = url.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let data = Data(document.utf8)
    try data.write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    let store = CompanionScheduleStore(url: url)
    let expected: CompanionScheduleError =
      document.contains("99") ? .unsupportedVersion(99) : .corrupted
    await #expect(throws: expected) { try await store.list() }
    await #expect(throws: expected) { try await store.remove(id: "synthetic") }
    #expect(try Data(contentsOf: url) == data)
    try FileManager.default.removeItem(at: url)
    await #expect(throws: expected) { try await store.list() }
    #expect(try await CompanionScheduleStore(url: url).list().isEmpty)
  }
}
