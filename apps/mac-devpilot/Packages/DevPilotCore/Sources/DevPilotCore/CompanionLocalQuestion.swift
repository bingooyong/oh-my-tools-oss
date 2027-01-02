import Foundation

public enum CompanionLocalQuestion {
  // Match a whole question so a request such as “我明天几点出门” stays a question.
  static func normalized(_ raw: String, name: String) -> String {
    let compact = raw.lowercased().filter { !$0.isPunctuation && !$0.isWhitespace }
    var value =
      compact.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? compact
    let address = name.lowercased()
    if !address.isEmpty {
      for _ in 0..<2 where value.hasPrefix(address) && value.count > address.count {
        value.removeFirst(address.count)
      }
    }
    value = value.replacingOccurrences(
      of: #"^(?:嗯|哎|喂|你好|嗨)?(?:我想问一下|我想问问|我想知道|请问一下|请问|请|麻烦你|麻烦|你能不能|你能|能不能|能否|可以|你知道)?"#
        + #"(?:给我|帮我|告诉我|跟我说|查一查|查询)?(?:看一看|看看|看|查查|查|说说|说|报(?=一下|时间)|告诉我)?(?:一下|下(?=时间|现在|几点|天气))?"#,
      with: "", options: .regularExpression)
    return value.replacingOccurrences(
      of: #"(?:来着|好不好|可以吗|行吗|[了啦呀啊呢吧嘛吗呐哈哇么哦哎诶])+$"#,
      with: "", options: .regularExpression)
  }

  public static func clockReply(_ raw: String, name: String, at now: Date = Date()) -> String? {
    guard raw.utf8.count <= 384 else { return nil }
    let text = normalized(raw, name: name)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    let beijing = text.contains("北京")
    if beijing { formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") }
    if text.range(
      of: #"^(?:(?:现在|此刻|目前|这会儿|已经|都|是|的|当地|本地|北京时间|北京|时间){0,5}"#
        + #"(?:几点(?:几分|钟|多|钟几分)?|极点|吉点|几时|什么时间|多少点|多少时间|时间|报时|报个时|时刻)"#
        + #"|whatstime|whattimeisit(?:now)?|whatsthetime|timeplease)$"#,
      options: .regularExpression) != nil
    {
      formatter.dateFormat = "HH:mm"
      return (beijing ? "北京时间是" : "现在是") + formatter.string(from: now)
    }
    if text.range(
      of: #"^(?:今天|现在)?(?:是)?(?:几号|星期几|礼拜几|周几|几月几[号日]|日期|什么日期)$"#,
      options: .regularExpression) != nil
    {
      formatter.dateFormat = "M月d日EEEE"
      return "今天是" + formatter.string(from: now)
    }
    return nil
  }
}
