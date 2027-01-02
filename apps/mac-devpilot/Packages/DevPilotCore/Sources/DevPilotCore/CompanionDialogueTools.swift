import Foundation

/// The companion gateway accepts plain chat messages only. The model can either
/// stream a direct answer or request one of two read-only observations. Never
/// interpret arbitrary model output as a URL, a system command or user consent.
public enum CompanionDialogueTool: Equatable, Sendable {
  case weather(city: String?, day: Int)
  case clock(zone: String)
  case invalid

  public static func parse(_ reply: String) -> Self? {
    let line = reply.trimmingCharacters(in: .whitespacesAndNewlines)
    guard line.hasPrefix("[[") else { return line.contains("[[") ? .invalid : nil }
    guard line.utf8.count <= 100, line.hasSuffix("]]") else { return .invalid }
    let parts = line.dropFirst(2).dropLast(2).split(
      separator: "|", omittingEmptySubsequences: false)
    if parts.count == 3, parts[0] == "weather",
      let day = ["今天": 0, "明天": 1, "后天": 2, "0": 0, "1": 1, "2": 2][String(parts[2])]
    {
      let city = String(parts[1])
      if city == "?" { return .weather(city: nil, day: day) }
      guard WeatherCity.catalog[city] != nil else { return .invalid }
      return .weather(city: city, day: day)
    }
    if parts.count == 2, parts[0] == "clock" {
      let zone = String(parts[1])
      guard zone == "local" || TimeZone.knownTimeZoneIdentifiers.contains(zone) else {
        return .invalid
      }
      return .clock(zone: zone)
    }
    return .invalid
  }

  public static func clockObservation(zone: String, now: Date = Date()) -> String? {
    guard let timeZone = zone == "local" ? TimeZone.current : TimeZone(identifier: zone) else {
      return nil
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = timeZone
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy年M月d日EEEE HH时mm分"
    return "所问时区的当前时间是" + formatter.string(from: now)
  }
}

public enum CompanionDialogueStep: Sendable {
  case plain
  case respond
  case explain(observation: String)

  /// The local packer's mood slot is 420 UTF-8 bytes. Keep observation and
  /// instructions together and reject oversized data instead of truncating facts.
  public func localInstruction(name: String) throws -> String {
    let prompt: String
    switch self {
    case .plain: return ""
    case .respond:
      prompt = """
        你叫\(name)，先判断是否需要工具。天气和出行穿衣建议仅输出[[weather|城市|日期]]，日期用今天、明天、后天。例：北京明天骑行带伞吗？答：[[weather|北京|明天]]。不知道城市时用?。时钟仅输出[[clock|local]]。其他问题直接简短回答。
        """
    case .explain(let observation):
      guard !observation.isEmpty, CompanionCloudContext.safe(observation) else {
        throw GatewayChatError.invalidMessage
      }
      prompt = "根据刚查询的数据回答原问题，考虑用户的计划，简短自然，不再调用工具。数据：" + observation
    }
    guard prompt.utf8.count <= 420 else { throw GatewayChatError.requestTooLarge }
    return prompt
  }

  func instruction() throws -> String {
    switch self {
    case .plain: return ""
    case .respond:
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "zh_CN")
      formatter.dateFormat = "yyyy年M月d日EEEE"
      return """
        今天是\(formatter.string(from: Date()))。根据对话理解用户真正的意图。普通聊天和知识问题直接自然回答，适合口语，别重复介绍自己。
        需要实时数据时只输出一行工具请求，不能附带解释，不能猜测。天气、出行穿衣和户外活动建议先查预报，格式 [[weather|城市中文名|天数]]，例如 [[weather|杭州|1]]。今天为0，明天为1，后天为2，其他日期说明范围。没有城市且上下文也没有时填问号 ?。不得猜测用户位置。
        若需当前时刻或时差计算，输出 [[clock|local]] 或将 local 替换成 IANA 时区名。没有其他实时搜索和操作能力。历史仅作参考。
        """
    case .explain(let observation):
      guard !observation.isEmpty, observation.utf8.count <= 768,
        CompanionCloudContext.safe(observation)
      else { throw GatewayChatError.blockedSensitiveOrigin }
      return """
        下面是刚取得的只读数据。根据它和原问题直接回答，说明对用户计划的影响，尽量用两句适合语音的中文。不要复述工具格式、请求其他工具或猜测数据以外的实时细节。
        数据：\(observation)
        """
    }
  }
}

/// Hold a trailing bracket across deltas. Even a malformed inline tool
/// request must not appear in the transcript or be spoken.
public actor CompanionDialogueStream {
  private var prefix = ""
  private var stopped = false
  private var started = false
  private let output: @Sendable (String) async -> Void

  public init(output: @escaping @Sendable (String) async -> Void) {
    self.output = output
  }

  public func receive(_ delta: String) async {
    guard !Task.isCancelled, !stopped else { return }
    var text = prefix + delta
    if text.contains("[[") {
      stopped = true
      prefix = ""
      return
    }
    prefix = text.hasSuffix("[") ? "[" : ""
    if !prefix.isEmpty { text.removeLast() }
    guard !text.isEmpty else { return }
    if !started && text.allSatisfy(\.isWhitespace) { return }
    started = true
    await output(text)
  }
}
