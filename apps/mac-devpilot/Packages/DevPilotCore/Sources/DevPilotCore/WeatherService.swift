import Foundation

/// Only a catalogue entry can be sent. Never interpolate a transcript or GPS location.
struct WeatherCity: Equatable, Sendable {
  let name: String
  let latitude: Double
  let longitude: Double
}

public struct WeatherQuery: Equatable, Sendable {
  let city: WeatherCity
  public let day: Int
  public var cityName: String { city.name }
}

public struct WeatherDialogue: Sendable {
  public enum Action: Equatable, Sendable {
    case say(String)
    case fetch(WeatherQuery)
  }

  private var last: WeatherQuery?
  private var pendingDay: Int?
  private var pendingCity: WeatherCity?
  private var allowed = false
  private var following = false

  public init() {}

  public var awaitingResponse: Bool { pendingDay != nil }

  /// A model can propose a city and day. Only the user's next turn can grant consent.
  public mutating func propose(city: String?, day: Int) -> Action {
    interrupt()
    guard (0...2).contains(day) else { return .say("目前只能查今天、明天和后天。") }
    guard let name = city, let selected = WeatherCity.catalog[name] else {
      last = nil
      pendingDay = day
      return .say(allowed ? "想查哪个城市？" : disclosure + "同意的话，请说城市名。")
    }
    if allowed { return fetch(selected, day: day) }
    pendingDay = day
    pendingCity = selected
    return .say("查" + name + "的天气，" + disclosure + "可以吗？")
  }

  public mutating func next(_ raw: String, name: String, delegateAmbiguity: Bool = false) -> Action?
  {
    guard raw.utf8.count <= 384 else {
      interrupt()
      return nil
    }
    var text = CompanionLocalQuestion.normalized(raw, name: name)
    if following || pendingDay != nil {
      if text.hasPrefix("那么") {
        text.removeFirst(2)
      } else if text.hasPrefix("那") {
        text.removeFirst()
      }
    }
    let confirming = pendingDay != nil
    if confirming && ["取消", "不用", "不查", "不", "算", "不要", "拒绝", "不同意"].contains(text) {
      interrupt()
      return .say("好的，不查天气。")
    }
    let confirmation = raw.filter { !$0.isPunctuation && !$0.isWhitespace }
    let yes = [
      "好", "好的", "是", "是的", "可以", "确认", "同意", "允许", "行", "查询", "查", "查吧", "对", "对的",
      "可以的", "可以啊", "可以呀",
    ]
    if let day = pendingDay, yes.contains(confirmation) || yes.contains(text) {
      guard let city = pendingCity else { return .say("你想查哪个城市？") }
      return fetch(city, day: day)
    }

    if text.range(of: #"^(?:为什么|为何|怎么会|我喜欢|我不喜欢|我讨厌|什么是|解释|翻译|写一|讲讲)"#, options: .regularExpression)
      != nil
    {
      interrupt()
      return nil
    }
    let pattern =
      #"(?:天气(?:预报|情况)?(?:如何|好不好|怎么样|怎样|咋样|怎么|好|是什么样|是什么|是多少|如何了)?"#
      + #"|(?:会不会|会|有没有|有|要不要|要|需不需要|需要)?(?:下雨|降雨|下雪|雨|雪|带伞|带雨伞|打伞)"#
      + #"|(?:气温|温度)(?:是|有)?(?:多少度|多少|几度|怎么样)?|(?:有)?几度|冷不冷|热不热|冷|热|降雨概率(?:是多少)?)$"#
    let forecast = text.range(of: pattern, options: .regularExpression)
    var place = forecast.map { String(text[..<$0.lowerBound]) } ?? text
    var day: Int?
    for (word, index) in [("今天", 0), ("现在", 0), ("明天", 1), ("后天", 2)] where place.contains(word) {
      place = place.replacingOccurrences(of: word, with: "")
      day = index
      break
    }
    place = place.trimmingCharacters(in: CharacterSet(charactersIn: "的"))
    if place.hasSuffix("市") { place.removeLast() }
    let local = ["", "这里", "这边", "本地", "当地", "我这", "我这里"].contains(place)
    let specified = WeatherCity.catalog[place]
    if confirming && forecast == nil && specified == nil && !local,
      place.range(of: #"^[\p{Han}]{2,5}$"#, options: .regularExpression) != nil,
      !["为什么", "什么", "怎么", "你", "我", "聊", "换个"].contains(where: place.contains)
    {
      pendingCity = nil
      return .say("没认出城市，请换个城市名，或者说「取消」。")
    }
    guard
      forecast != nil || ((confirming || following) && (specified != nil || (day != nil && local)))
    else {
      interrupt()
      return nil
    }
    guard local || specified != nil else {
      if delegateAmbiguity
        || (!text.contains("天气") && !text.contains("气温") && !text.contains("温度")
          && !text.contains("伞") && !text.contains("下雨") && !text.contains("下雪"))
      {
        interrupt()
        return nil
      }
      interrupt()
      last = nil
      pendingDay = day ?? 0
      return .say("没认出城市或日期。请说城市名，只支持今天、明天和后天。" + disclosure)
    }
    let index =
      day ?? pendingDay ?? (forecast == nil || !text.contains("天气") ? last?.day : nil) ?? 0
    guard let city = specified ?? pendingCity ?? last?.city else {
      pendingDay = index
      return .say(allowed ? "想查哪个城市？" : disclosure + "同意的话，请说城市名。")
    }
    if !allowed && (!confirming || pendingCity != nil) {
      pendingDay = index
      pendingCity = city
      return .say("查\(city.name)的天气，" + disclosure + "可以吗？")
    }
    return fetch(city, day: index)
  }

  private var disclosure: String {
    allowed ? "" : "本场查询只向 Open-Meteo 发送城市中心坐标。"
  }

  public mutating func interrupt() {
    pendingDay = nil
    pendingCity = nil
    following = false
  }

  private mutating func fetch(_ city: WeatherCity, day: Int) -> Action {
    interrupt()
    allowed = true
    following = true
    let query = WeatherQuery(city: city, day: day)
    last = query
    return .fetch(query)
  }
}

public enum WeatherService {
  enum Failure: Error { case unavailable }

  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }

  static func request(_ query: WeatherQuery) throws -> URLRequest {
    let city = query.city
    var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
    url?.queryItems = [
      .init(name: "latitude", value: String(city.latitude)),
      .init(name: "longitude", value: String(city.longitude)),
      .init(name: "current", value: "temperature_2m,weather_code"),
      .init(
        name: "daily",
        value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
      .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "3"),
    ]
    guard let endpoint = url?.url else { throw Failure.unavailable }
    var request = URLRequest(url: endpoint, timeoutInterval: 6)
    request.httpShouldHandleCookies = false
    return request
  }

  public static func answer(_ query: WeatherQuery) async throws -> String {
    try Task.checkCancellation()
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 8
    let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(for: request(query))
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.mimeType == "application/json", http.expectedContentLength <= 32_768
    else { throw Failure.unavailable }
    var body = Data()
    for try await byte in bytes {
      guard body.count < 32_768 else { throw Failure.unavailable }
      body.append(byte)
    }
    try Task.checkCancellation()
    return try render(body, query: query, now: Date())
  }

  private struct Forecast: Decodable {
    struct Current: Decodable {
      let time: String
      let temperature: Double
      let code: Int
      enum CodingKeys: String, CodingKey {
        case time
        case temperature = "temperature_2m"
        case code = "weather_code"
      }
    }
    struct Daily: Decodable {
      let time: [String]
      let codes: [Int?]
      let highs: [Double?]
      let lows: [Double?]
      let chances: [Int?]?
      enum CodingKeys: String, CodingKey {
        case time
        case codes = "weather_code"
        case highs = "temperature_2m_max"
        case lows = "temperature_2m_min"
        case chances = "precipitation_probability_max"
      }
    }
    let timezone: String
    let current: Current?
    let daily: Daily
  }

  static func render(_ data: Data, query: WeatherQuery, now: Date) throws -> String {
    let payload = try JSONDecoder().decode(Forecast.self, from: data)
    guard let zone = TimeZone(identifier: payload.timezone) else { throw Failure.unavailable }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.calendar = calendar
    clock.timeZone = zone
    clock.dateFormat = "yyyy-MM-dd"
    let d = payload.daily
    let i = query.day
    let days = ["今天", "明天", "后天"]
    guard days.indices.contains(i), let target = calendar.date(byAdding: .day, value: i, to: now),
      d.time.indices.contains(i), d.time[i] == clock.string(from: target),
      d.codes.indices.contains(i), let code = d.codes[i], let sky = weather(code),
      d.lows.indices.contains(i), let low = d.lows[i],
      d.highs.indices.contains(i), let high = d.highs[i],
      low >= -100, high <= 70, low <= high
    else { throw Failure.unavailable }
    var result = query.cityName + days[i] + sky
    clock.dateFormat = "yyyy-MM-dd'T'HH:mm"
    if i == 0, let current = payload.current, let time = clock.date(from: current.time),
      abs(time.timeIntervalSince(now)) < 5400, (-100...70).contains(current.temperature),
      let currentSky = weather(current.code)
    {
      result = "\(query.cityName)现在\(currentSky)，\(Int(current.temperature.rounded()))度，今天\(sky)"
    }
    result += "，\(Int(low.rounded()))到\(Int(high.rounded()))度。"
    if let chances = d.chances, chances.indices.contains(i),
      let chance = chances[i], (0...100).contains(chance)
    {
      result += "最高降水概率\(chance)%。"
    }
    return result
  }

  private static func weather(_ code: Int) -> String? {
    switch code {
    case 0: "晴"
    case 1: "大部晴朗"
    case 2: "多云"
    case 3: "阴天"
    case 45, 48: "有雾"
    case 51, 53, 55: "有毛毛雨"
    case 56, 57, 66, 67: "有冻雨"
    case 61: "有小雨"
    case 63: "有中雨"
    case 65: "有大雨"
    case 71, 73, 75, 77, 85, 86: "有雪"
    case 80, 81, 82: "有阵雨"
    case 95: "有雷雨"
    case 96, 99: "有雷雨和冰雹"
    default: nil
    }
  }
}
