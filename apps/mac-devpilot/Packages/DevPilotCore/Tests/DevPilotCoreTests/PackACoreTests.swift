import Foundation
import Testing

@testable import DevPilotCore

@Suite("Pack A KeepAwake and URLCleaner core logic")
struct PackACoreTests {
  // MARK: - KeepAwake

  @Test func keepAwakePresetsLabelsAndDurations() {
    #expect(KeepAwakePreset.builtInPills.count == 7)
    #expect(KeepAwakePreset.minutes(15).shortLabel == "15分钟")
    #expect(KeepAwakePreset.minutes(60).shortLabel == "1小时")
    #expect(KeepAwakePreset.minutes(480).shortLabel == "8小时")
    #expect(KeepAwakePreset.indefinite.shortLabel == "∞")
    #expect(KeepAwakePreset.minutes(30).durationSeconds() == 1_800)
    #expect(KeepAwakePreset.indefinite.durationSeconds() == nil)
  }

  @Test func keepAwakeScheduleNextOccurrenceRollsOverToNextDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))

    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 14, minute: 30))
    )

    // Future time on same day
    let sameDay = try #require(
      KeepAwakeSchedule.nextOccurrence(hour: 18, minute: 0, after: now, calendar: calendar)
    )
    let sameComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: sameDay)
    #expect(sameComps.day == 29 && sameComps.hour == 18 && sameComps.minute == 0)

    // Already passed time -> rolls to tomorrow
    let nextDay = try #require(
      KeepAwakeSchedule.nextOccurrence(hour: 9, minute: 15, after: now, calendar: calendar)
    )
    let nextComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: nextDay)
    #expect(nextComps.day == 30 && nextComps.hour == 9 && nextComps.minute == 15)

    // Exact current time -> strictly after -> next day
    let exactRoll = try #require(
      KeepAwakeSchedule.nextOccurrence(hour: 14, minute: 30, after: now, calendar: calendar)
    )
    #expect(calendar.component(.day, from: exactRoll) == 30)

    // Invalid clock times
    #expect(KeepAwakeSchedule.nextOccurrence(hour: 24, minute: 0, after: now, calendar: calendar) == nil)
    #expect(KeepAwakeSchedule.nextOccurrence(hour: 10, minute: 60, after: now, calendar: calendar) == nil)
  }

  @Test func keepAwakeBatteryPolicyValidationAndStopLogic() throws {
    let defaultPolicy = KeepAwakeBatteryPolicy()
    try defaultPolicy.validate()
    #expect(defaultPolicy.stopOnLowBattery)
    #expect(defaultPolicy.thresholdPercent == 20)

    #expect(throws: KeepAwakeConfigError.invalidThreshold(17)) {
      try KeepAwakeBatteryPolicy(stopOnLowBattery: true, thresholdPercent: 17).validate()
    }

    // PA02: strict decoding rejects unknown keys, missing keys, and explicit null
    for badJSON in [
      #"{"stopOnLowBattery":true,"thresholdPercent":20,"extra":1}"#,
      #"{"stopOnLowBattery":null,"thresholdPercent":20}"#,
      #"{"stopOnLowBattery":true,"thresholdPercent":null}"#,
      #"{"stopOnLowBattery":true}"#,
      #"{"stopOnLowBattery":true,"thresholdPercent":17}"#,
    ] {
      #expect(throws: (any Error).self) {
        try JSONDecoder().decode(KeepAwakeBatteryPolicy.self, from: Data(badJSON.utf8))
      }
    }
    let decoded = try JSONDecoder().decode(
      KeepAwakeBatteryPolicy.self,
      from: Data(#"{"stopOnLowBattery":false,"thresholdPercent":15}"#.utf8)
    )
    #expect(decoded == KeepAwakeBatteryPolicy(stopOnLowBattery: false, thresholdPercent: 15))

    // Battery at/below threshold -> stop
    #expect(
      KeepAwakeSchedule.shouldStopForBattery(
        policy: defaultPolicy,
        power: KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 20)
      )
    )
    #expect(
      KeepAwakeSchedule.shouldStopForBattery(
        policy: defaultPolicy,
        power: KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 12)
      )
    )
    // Above threshold -> keep going
    #expect(
      !KeepAwakeSchedule.shouldStopForBattery(
        policy: defaultPolicy,
        power: KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 21)
      )
    )
    // Plugged into AC -> never stop even if low
    #expect(
      !KeepAwakeSchedule.shouldStopForBattery(
        policy: defaultPolicy,
        power: KeepAwakePowerStatus(isOnBattery: false, batteryPercent: 5)
      )
    )
    // Desktop Mac (no battery) -> never stop
    #expect(
      !KeepAwakeSchedule.shouldStopForBattery(
        policy: defaultPolicy,
        power: KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
      )
    )
    // Disabled policy -> never stop
    #expect(
      !KeepAwakeSchedule.shouldStopForBattery(
        policy: KeepAwakeBatteryPolicy(stopOnLowBattery: false, thresholdPercent: 20),
        power: KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 5)
      )
    )
  }

  @Test func keepAwakeCommandParserHandlesPresetsClockTimesAndInvalid() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 10, minute: 0))
    )

    #expect(KeepAwakeCommandParser.isCommand("/awake"))
    #expect(KeepAwakeCommandParser.isCommand("/awake 30m"))
    #expect(KeepAwakeCommandParser.isCommand("/AWAKE off"))
    #expect(!KeepAwakeCommandParser.isCommand("/awaken"))
    #expect(!KeepAwakeCommandParser.isCommand("awake 30m"))

    #expect(KeepAwakeCommandParser.parse("/awake", now: now, calendar: calendar) == .status)
    #expect(KeepAwakeCommandParser.parse("/awake 15m", now: now, calendar: calendar) == .activate(.minutes(15)))
    #expect(KeepAwakeCommandParser.parse("/awake 30m", now: now, calendar: calendar) == .activate(.minutes(30)))
    #expect(KeepAwakeCommandParser.parse("/awake 1h", now: now, calendar: calendar) == .activate(.minutes(60)))
    #expect(KeepAwakeCommandParser.parse("/awake 2h", now: now, calendar: calendar) == .activate(.minutes(120)))
    #expect(KeepAwakeCommandParser.parse("/awake 4h", now: now, calendar: calendar) == .activate(.minutes(240)))
    #expect(KeepAwakeCommandParser.parse("/awake 8h", now: now, calendar: calendar) == .activate(.minutes(480)))
    #expect(KeepAwakeCommandParser.parse("/awake inf", now: now, calendar: calendar) == .activate(.indefinite))
    #expect(KeepAwakeCommandParser.parse("/awake ∞", now: now, calendar: calendar) == .activate(.indefinite))
    #expect(KeepAwakeCommandParser.parse("/awake off", now: now, calendar: calendar) == .stop)
    #expect(KeepAwakeCommandParser.parse("/awake 停止", now: now, calendar: calendar) == .stop)

    let target = try #require(KeepAwakeSchedule.nextOccurrence(hour: 18, minute: 30, after: now, calendar: calendar))
    #expect(KeepAwakeCommandParser.parse("/awake 18:30", now: now, calendar: calendar) == .activate(.until(target)))

    for bad in ["/awake 0m", "/awake 999h", "/awake 25:00", "/awake bogus", "/awake -15m"] {
      #expect(KeepAwakeCommandParser.parse(bad, now: now, calendar: calendar) == nil)
    }

    #expect(!KeepAwakeCommandParser.candidates(for: "/awake", now: now, calendar: calendar).isEmpty)
    #expect(
      KeepAwakeCommandParser.candidates(for: "/awake 防休眠", now: now, calendar: calendar)
        .contains(where: { $0.insertCommandText == "/awake 30m" })
    )
  }

  // MARK: - URLCleaner

  @Test func urlCleanerPreservesRawSlicesEncodingAndFragment() throws {
    #expect(URLCleanerEngine.isCommand("cleanurl https://example.com"))
    #expect(URLCleanerEngine.isCommand("/cleanurl https://example.com"))
    #expect(!URLCleanerEngine.isCommand("https://example.com"))
    #expect(URLCleanerEngine.extractArgument("cleanurl https://example.com?a=1") == "https://example.com?a=1")

    // Preserves &&, empty values, duplicate params, flags, %2F, %26, +, and #fragment
    let complex =
      "https://example.com/search?a=1&&empty=&dup=1&dup=2&flag&redirect=https%3A%2F%2Ffoo.com%3Fx%3D1%26y%3D2&q=hello+world&utm_source=news&fbclid=abc123#section-2"
    let cleaned = try #require(URLCleanerEngine.clean(complex))
    #expect(cleaned.didChange)
    #expect(cleaned.removedParameters == ["utm_source", "fbclid"])
    #expect(
      cleaned.cleaned
        == "https://example.com/search?a=1&&empty=&dup=1&dup=2&flag&redirect=https%3A%2F%2Ffoo.com%3Fx%3D1%26y%3D2&q=hello+world#section-2"
    )

    // All params stripped removes trailing '?' while preserving #fragment
    let allRemoved = try #require(
      URLCleanerEngine.clean("https://example.com/post?utm_medium=email&gclid=xyz#top")
    )
    #expect(allRemoved.cleaned == "https://example.com/post#top")
    #expect(allRemoved.removedParameters == ["utm_medium", "gclid"])

    // Empty utm_ suffix preserved
    let emptyUtm = try #require(URLCleanerEngine.clean("https://example.com/?utm_=keep&utm_source=drop"))
    #expect(emptyUtm.cleaned == "https://example.com/?utm_=keep")
    #expect(emptyUtm.removedParameters == ["utm_source"])

    // Strict single-pass %XX name decoding: %75tm_source == utm_source (stripped), invalid %ZZ preserved
    let encodedName = try #require(
      URLCleanerEngine.clean("https://example.com/?%75tm_source=drop&bad%ZZname=keep&ok=1")
    )
    #expect(encodedName.cleaned == "https://example.com/?bad%ZZname=keep&ok=1")
    #expect(encodedName.removedParameters == ["utm_source"])
  }

  @Test func urlCleanerScopesAmbiguousParamsAndHandlesIDNAndIPv6() throws {
    // `si` stripped on YouTube & Spotify, preserved on generic domains
    let yt = try #require(URLCleanerEngine.clean("https://www.youtube.com/watch?v=abc&si=share123"))
    #expect(yt.cleaned == "https://www.youtube.com/watch?v=abc")
    let genericSi = try #require(URLCleanerEngine.clean("https://example.com/api?si=biz-id"))
    #expect(!genericSi.didChange)
    #expect(genericSi.cleaned == "https://example.com/api?si=biz-id")

    // `spm` stripped on Bilibili / Taobao, preserved elsewhere
    let bili = try #require(URLCleanerEngine.clean("https://www.bilibili.com/video/BV1?spm=a1&vd_source=xyz"))
    #expect(bili.cleaned == "https://www.bilibili.com/video/BV1")
    let genericSpm = try #require(URLCleanerEngine.clean("https://app.internal.org/view?spm=req42"))
    #expect(!genericSpm.didChange)

    // IDN & IPv6 literals supported
    let idn = try #require(URLCleanerEngine.clean("https://例え.jp/path?id=1&utm_campaign=spring"))
    #expect(idn.cleaned == "https://例え.jp/path?id=1")
    let ipv6 = try #require(URLCleanerEngine.clean("http://[::1]:8080/items?ok=1&fbclid=zzz"))
    #expect(ipv6.cleaned == "http://[::1]:8080/items?ok=1")
  }

  @Test func urlCleanerRejectsUnsafeAndInvalidInputs() {
    let oversized = "https://example.com/?" + String(repeating: "a", count: URLCleanerEngine.maxInputBytes)
    for bad in [
      "",
      "not a url",
      "javascript:alert(1)",
      "file:///etc/passwd",
      "data:text/html,<script>",
      "https://user:pass@example.com/?utm_source=x",
      "https://user@example.com/?utm_source=x",
      "https://example.com/a b?utm_source=x",
      "https://example.com/\0bad?utm_source=x",
      "https://example.com/\n?utm_source=x",
      "https://example.com/\u{00A0}space?utm_source=x",
      "https://example.com/\u{0085}nel?utm_source=x",
      "https://example.com/\u{2028}line?utm_source=x",
      oversized,
    ] {
      #expect(URLCleanerEngine.clean(bad) == nil)
    }
  }

  @Test func urlCleanerNormalizesCapsAndFiltersExtraTrackingParameters() throws {
    let cleaned = try #require(
      URLCleanerEngine.clean(
        "https://example.com/item?id=42&%72ef=mail&Campaign_ID=x&utm_source=news&keep=1",
        extraTrackingParameters: [
          "  REF  ", "campaign_id", "", "   ", "has space", "has\nnewline", "has\0nul",
          "has\u{00A0}nbsp",
        ]
      )
    )
    #expect(cleaned.didChange)
    #expect(cleaned.cleaned == "https://example.com/item?id=42&keep=1")
    #expect(cleaned.removedParameters == ["ref", "Campaign_ID", "utm_source"])

    // Cap at 100 unique valid normalized entries (deterministic sorted prefix) and ignore invalid entries.
    var extras = Set((0..<105).map { String(format: "p%03d", $0) })
    extras.insert("  P000  ") // duplicate after normalization
    extras.insert("bad param")
    extras.insert("")
    let cappedURL =
      "https://example.com/?p000=drop&p099=drop&p100=keep&p104=keep"
    let cappedResult = try #require(URLCleanerEngine.clean(cappedURL, extraTrackingParameters: extras))
    #expect(cappedResult.cleaned == "https://example.com/?p100=keep&p104=keep")
    #expect(cappedResult.removedParameters == ["p000", "p099"])
    #expect(URLCleanerEngine.maxExtraTrackingParameters == 100)
  }
}
