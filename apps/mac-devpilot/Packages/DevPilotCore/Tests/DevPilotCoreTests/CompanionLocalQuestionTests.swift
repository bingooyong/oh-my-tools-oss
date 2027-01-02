import Foundation
import Testing

@testable import DevPilotCore

struct CompanionLocalQuestionTests {
  @Test func localClock() {
    let now = Date(timeIntervalSince1970: 0)
    #expect(CompanionLocalQuestion.clockReply("请问北京时间几点了呀？", name: "小智", at: now) == "北京时间是08:00")
    for question in [
      "几点", "几点啦", "小智，小智，现在幾點鐘了？", "请问现在是几点了呀", "你能告诉我现在几点了吗", "几点了", "帮我看一下时间",
      "报时", "请报个时", "报一下时间", "What time is it?",
    ] {
      #expect(CompanionLocalQuestion.clockReply(question, name: "小智")?.hasPrefix("现在是") == true)
    }
    for question in ["明天几点开会", "天气怎么样", "什么时间出门", "你觉得几点睡好", "纽约几点了"] {
      #expect(CompanionLocalQuestion.clockReply(question, name: "小智") == nil)
    }
  }

  @Test func followUpAndConsent() throws {
    var conversation = WeatherDialogue()
    func ask(_ text: String) -> WeatherDialogue.Action? { conversation.next(text, name: "小智") }
    guard case .say(let notice) = ask("今天天气怎么样？") else {
      Issue.record("missing city")
      return
    }
    #expect(notice.contains("城市") && notice.contains("Open-Meteo"))
    guard case .fetch(let first) = ask("北京") else {
      Issue.record("missing query")
      return
    }
    #expect(first.cityName == "北京" && first.day == 0)
    #expect(ask("那明天呢？") == .fetch(.init(city: first.city, day: 1)))
    #expect(ask("要带伞吗？") == .fetch(.init(city: first.city, day: 1)))
    guard case .say = ask("火星天气如何") else {
      Issue.record("used stale city")
      return
    }
    #expect(ask("为什么会下雨") == nil)
    #expect(ask("天气预报是怎么做出来的") == nil)
    #expect(ask("明天呢") == nil)
    #expect(ask("你为什么觉得冷") == nil)
    conversation = .init()
    guard case .say(let permission) = ask("小智，北京明天会下雨吗？") else {
      Issue.record("no consent")
      return
    }
    #expect(permission.contains("Open-Meteo"))
    #expect(ask("可以。") == .fetch(.init(city: first.city, day: 1)))
    conversation = .init()
    _ = ask("北京天气")
    #expect(ask("不用了") == .say("好的，不查天气。"))
    #expect(ask("可以") == nil)
    let request = try WeatherService.request(first)
    let endpoint = try #require(request.url)
    #expect(endpoint.host == "api.open-meteo.com" && endpoint.scheme == "https")
    #expect(
      endpoint.query?.contains("latitude=39.91") == true
        && endpoint.query?.contains("longitude=116.4") == true)
    #expect(
      request.httpBody == nil && !request.httpShouldHandleCookies
        && request.allHTTPHeaderFields?.isEmpty != false)
    #expect(WeatherCity.catalog.count >= 350)
  }

  @Test func forecastBoundaries() throws {
    let city = try #require(WeatherCity.catalog["北京"])
    let now = Date(timeIntervalSince1970: 0)
    let json = """
      {"timezone":"Asia/Shanghai","current":{"time":"1970-01-01T08:00","temperature_2m":8.6,"weather_code":1},
      "daily":{"time":["1970-01-01","1970-01-02","1970-01-03"],"weather_code":[2,61,null],
      "temperature_2m_min":[-2.1,2],"temperature_2m_max":[10.1,9],"precipitation_probability_max":[null,80]}}
      """
    func render(_ day: Int, at: Date, source: String) throws -> String {
      try WeatherService.render(Data(source.utf8), query: .init(city: city, day: day), now: at)
    }
    #expect(try render(0, at: now, source: json) == "北京现在大部晴朗，9度，今天多云，-2到10度。")
    #expect(try render(1, at: now, source: json) == "北京明天有小雨，2到9度。最高降水概率80%。")
    #expect(throws: WeatherService.Failure.self) { try render(2, at: now, source: json) }
    #expect(throws: WeatherService.Failure.self) {
      try render(0, at: now.addingTimeInterval(86400), source: json)
    }
    #expect(throws: WeatherService.Failure.self) {
      try render(
        0, at: now, source: json.replacingOccurrences(of: "Asia/Shanghai", with: "invalid"))
    }
    #expect(throws: WeatherService.Failure.self) {
      try render(1, at: now, source: json.replacingOccurrences(of: "61", with: "123"))
    }
  }
}
