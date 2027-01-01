import Foundation

/// Pure-Swift, zero-regex, bounded offline developer micro-tools for cron inspection,
/// chmod conversion, unit conversion (without FX currency rates), and timezone conversion.
public enum DevMicroToolsEngine {
  private static let maxCronInputBytes = 128
  private static let maxCronSegments = 32
  private static let maxCronSearchDays = 366
  private static let maxChmodInputBytes = 64
  private static let maxUnitInputBytes = 64
  private static let maxTimezoneInputBytes = 96

  // MARK: - Cron

  private struct CronSchedule {
    let minutes: Set<Int>
    let hours: Set<Int>
    let daysOfMonth: Set<Int>
    let months: Set<Int>
    let daysOfWeek: Set<Int> // 0 = Sunday ... 6 = Saturday
    let isDayOfMonthWildcard: Bool
    let isDayOfWeekWildcard: Bool
    let minuteField: String
    let hourField: String
    let domField: String
    let monthField: String
    let dowField: String

    func matches(month: Int, day: Int, weekday: Int, hour: Int, minute: Int) -> Bool {
      guard months.contains(month), hours.contains(hour), minutes.contains(minute) else {
        return false
      }
      return matchesDay(day: day, weekday: weekday)
    }

    func matchesDay(day: Int, weekday: Int) -> Bool {
      if isDayOfMonthWildcard && isDayOfWeekWildcard {
        return true
      }
      if isDayOfMonthWildcard {
        return daysOfWeek.contains(weekday)
      }
      if isDayOfWeekWildcard {
        return daysOfMonth.contains(day)
      }
      // Standard Vixie cron: when both dom and dow are restricted, either match fires.
      return daysOfMonth.contains(day) || daysOfWeek.contains(weekday)
    }
  }

  public static func cronCandidates(
    _ expr: String,
    now: Date = Date(),
    timeZone: TimeZone = .current
  ) -> [CommandCandidateItem] {
    let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return [
        CommandCandidateItem(
          id: "cron.empty",
          title: "输入 5 字段 Cron 表达式",
          subtitle: "示例：cron */15 * * * * · cron 0 9 * * 1-5",
          badge: "Cron",
          icon: "calendar.badge.clock"
        )
      ]
    }
    guard trimmed.utf8.count <= maxCronInputBytes, !trimmed.utf8.contains(0) else {
      return [
        CommandCandidateItem(
          id: "cron.error.bounds",
          title: "Cron 表达式过长或包含非法字符",
          subtitle: "请使用标准 5 字段格式（分 时 日 月 周）",
          badge: "错误",
          icon: "exclamationmark.triangle"
        )
      ]
    }

    guard let schedule = parseCron(trimmed) else {
      return [
        CommandCandidateItem(
          id: "cron.error.syntax",
          title: "无法解析 Cron 表达式",
          subtitle: "支持 *、*/n、a、a-b、a,b、a-b/n（5 字段：分 时 日 月 周，周 0/7 为周日）",
          badge: "错误",
          icon: "exclamationmark.triangle"
        )
      ]
    }

    let normalizedExpr =
      "\(schedule.minuteField) \(schedule.hourField) \(schedule.domField) \(schedule.monthField) \(schedule.dowField)"
    let summary = summarizeCron(schedule)
    let runs = nextCronRuns(schedule, after: now, timeZone: timeZone, count: 3)

    let formatter = DateFormatter()
    formatter.calendar = gregorianCalendar(timeZone: timeZone)
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm (EEE)"

    let isoFormatter = DateFormatter()
    isoFormatter.calendar = gregorianCalendar(timeZone: timeZone)
    isoFormatter.locale = Locale(identifier: "en_US_POSIX")
    isoFormatter.timeZone = timeZone
    isoFormatter.dateFormat = "yyyy-MM-dd HH:mm"

    var items: [CommandCandidateItem] = [
      CommandCandidateItem(
        id: "cron.summary",
        title: summary,
        subtitle: runs.isEmpty
          ? "\(normalizedExpr) · 未来 366 天内无匹配执行时间"
          : "\(normalizedExpr) · ↩ 复制表达式",
        badge: "Cron",
        icon: "calendar.badge.clock",
        copyValue: normalizedExpr,
        secondaryAction: .insertCommand("/tool crontab-generator")
      )
    ]

    for (index, date) in runs.enumerated() {
      let display = formatter.string(from: date)
      let copy = isoFormatter.string(from: date)
      items.append(
        CommandCandidateItem(
          id: "cron.run.\(index)",
          title: "第 \(index + 1) 次：\(display)",
          subtitle: "时区 \(timeZone.identifier) · ↩ 复制时间",
          badge: "计划",
          icon: "clock",
          copyValue: copy
        )
      )
    }

    return items
  }

  private static func parseCron(_ expr: String) -> CronSchedule? {
    let fields = expr.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    guard fields.count == 5 else { return nil }

    guard let minutes = parseCronField(fields[0], min: 0, max: 59, wrapSevenToZero: false),
      let hours = parseCronField(fields[1], min: 0, max: 23, wrapSevenToZero: false),
      let dom = parseCronField(fields[2], min: 1, max: 31, wrapSevenToZero: false),
      let months = parseCronField(fields[3], min: 1, max: 12, wrapSevenToZero: false),
      let dow = parseCronField(fields[4], min: 0, max: 7, wrapSevenToZero: true)
    else {
      return nil
    }

    return CronSchedule(
      minutes: minutes.values,
      hours: hours.values,
      daysOfMonth: dom.values,
      months: months.values,
      daysOfWeek: dow.values,
      isDayOfMonthWildcard: dom.isWildcard,
      isDayOfWeekWildcard: dow.isWildcard,
      minuteField: fields[0],
      hourField: fields[1],
      domField: fields[2],
      monthField: fields[3],
      dowField: fields[4]
    )
  }

  private static func parseCronField(
    _ field: String,
    min minVal: Int,
    max maxVal: Int,
    wrapSevenToZero: Bool
  ) -> (values: Set<Int>, isWildcard: Bool)? {
    guard !field.isEmpty else { return nil }
    let segments = field.split(separator: ",", omittingEmptySubsequences: false)
    guard segments.count >= 1, segments.count <= maxCronSegments else { return nil }

    let isWildcard = field == "*"
    var result = Set<Int>()

    for rawSegment in segments {
      let segment = String(rawSegment)
      guard !segment.isEmpty else { return nil }

      let slashParts = segment.split(separator: "/", omittingEmptySubsequences: false)
      guard slashParts.count == 1 || slashParts.count == 2 else { return nil }

      let step: Int
      if slashParts.count == 2 {
        guard let parsedStep = parseStrictUInt(String(slashParts[1]), max: maxVal),
          parsedStep >= 1
        else { return nil }
        step = parsedStep
      } else {
        step = 1
      }

      let rangePart = String(slashParts[0])
      let start: Int
      let end: Int

      if rangePart == "*" {
        start = minVal
        end = maxVal
      } else if rangePart.contains("-") {
        let bounds = rangePart.split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2,
          let a = parseStrictUInt(String(bounds[0]), max: maxVal),
          let b = parseStrictUInt(String(bounds[1]), max: maxVal),
          a >= minVal, b <= maxVal, a <= b
        else { return nil }
        start = a
        end = b
      } else {
        guard let single = parseStrictUInt(rangePart, max: maxVal),
          single >= minVal, single <= maxVal
        else { return nil }
        start = single
        end = slashParts.count == 2 ? maxVal : single
      }

      var current = start
      while current <= end {
        let normalized = (wrapSevenToZero && current == 7) ? 0 : current
        result.insert(normalized)
        current += step
      }
    }

    guard !result.isEmpty else { return nil }
    return (result, isWildcard)
  }

  private static func nextCronRuns(
    _ schedule: CronSchedule,
    after now: Date,
    timeZone: TimeZone,
    count: Int
  ) -> [Date] {
    let calendar = gregorianCalendar(timeZone: timeZone)
    let sortedHours = schedule.hours.sorted()
    let sortedMinutes = schedule.minutes.sorted()

    // Start at the next whole minute strictly after `now`.
    let baseSeconds = floor(now.timeIntervalSince1970 / 60.0) * 60.0 + 60.0
    var cursor = Date(timeIntervalSince1970: baseSeconds)
    let limit = cursor.addingTimeInterval(Double(maxCronSearchDays) * 86_400.0)

    var results: [Date] = []
    var guardSteps = 0
    let maxGuardSteps = maxCronSearchDays + 64

    while cursor <= limit && results.count < count && guardSteps < maxGuardSteps {
      guardSteps += 1
      let comps = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: cursor)
      guard let year = comps.year,
        let month = comps.month,
        let day = comps.day,
        let calendarWeekday = comps.weekday,
        let hour = comps.hour,
        let minute = comps.minute
      else { break }

      let cronWeekday = calendarWeekday - 1 // Calendar: 1=Sun..7=Sat -> Cron: 0=Sun..6=Sat

      if schedule.months.contains(month) && schedule.matchesDay(day: day, weekday: cronWeekday) {
        for h in sortedHours {
          if h < hour { continue }
          for m in sortedMinutes {
            if h == hour && m < minute { continue }
            var target = DateComponents()
            target.year = year
            target.month = month
            target.day = day
            target.hour = h
            target.minute = m
            target.second = 0
            if let candidate = calendar.date(from: target), candidate >= Date(timeIntervalSince1970: baseSeconds) {
              if candidate <= limit {
                results.append(candidate)
                if results.count == count { return results }
              }
            }
          }
        }
      }

      // Advance to 00:00 of the next calendar day.
      guard let nextDayStart = calendar.nextDate(
        after: cursor,
        matching: DateComponents(hour: 0, minute: 0, second: 0),
        matchingPolicy: .nextTime,
        direction: .forward
      ) else { break }
      cursor = nextDayStart
    }

    return results
  }

  private static func summarizeCron(_ s: CronSchedule) -> String {
    let timePart: String
    if s.minuteField.hasPrefix("*/") && s.hourField == "*" {
      let step = String(s.minuteField.dropFirst(2))
      timePart = "每 \(step) 分钟"
    } else if s.minuteField == "*" && s.hourField == "*" {
      timePart = "每分钟"
    } else if s.hours.count == 1 && s.minutes.count == 1,
      let h = s.hours.first, let m = s.minutes.first
    {
      timePart = String(format: "%02d:%02d", h, m)
    } else if s.minutes.count == 1 && s.hourField == "*", let m = s.minutes.first {
      timePart = "每小时第 \(m) 分"
    } else if s.hourField.hasPrefix("*/") && s.minutes.count == 1, let m = s.minutes.first {
      let step = String(s.hourField.dropFirst(2))
      timePart = "每 \(step) 小时第 \(m) 分"
    } else {
      timePart = "分[\(s.minuteField)] 时[\(s.hourField)]"
    }

    if s.monthField == "*" && s.isDayOfMonthWildcard && s.isDayOfWeekWildcard {
      if s.minuteField.hasPrefix("*/") && s.hourField == "*" {
        return "\(timePart)执行一次"
      }
      if s.minuteField == "*" && s.hourField == "*" {
        return "每分钟执行一次"
      }
      return "每天 \(timePart) 执行"
    }

    var parts: [String] = []
    if s.monthField != "*" {
      parts.append("每年 \(s.monthField) 月")
    }
    if !s.isDayOfMonthWildcard {
      parts.append("每月 \(s.domField) 日")
    }
    if !s.isDayOfWeekWildcard {
      if s.daysOfWeek == Set([1, 2, 3, 4, 5]) {
        parts.append("工作日")
      } else if s.daysOfWeek == Set([0, 6]) {
        parts.append("周末")
      } else {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let labels = s.daysOfWeek.sorted().map { "周\(names[$0])" }.joined(separator: "/")
        parts.append("每\(labels)")
      }
    }
    parts.append("\(timePart) 执行")
    return parts.joined(separator: " ")
  }

  // MARK: - Chmod

  public static func chmodCandidates(_ arg: String) -> [CommandCandidateItem] {
    let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return [
        CommandCandidateItem(
          id: "chmod.empty",
          title: "输入八进制或符号权限",
          subtitle: "示例：chmod 755 · chmod 0644 · chmod 4755 · chmod rwxr-xr-x",
          badge: "Chmod",
          icon: "lock.square"
        )
      ]
    }
    guard trimmed.utf8.count <= maxChmodInputBytes, !trimmed.utf8.contains(0) else {
      return [chmodErrorItem()]
    }

    guard let parsed = parseChmod(trimmed) else {
      return [chmodErrorItem()]
    }

    let (special, owner, group, other) = parsed
    let octal = special == 0
      ? String(format: "%d%d%d", owner, group, other)
      : String(format: "%d%d%d%d", special, owner, group, other)
    let symbolic = formatSymbolic(special: special, owner: owner, group: group, other: other)
    let command = "chmod \(octal) <path>"
    let breakdown = chmodBreakdown(special: special, owner: owner, group: group, other: other)

    return [
      CommandCandidateItem(
        id: "chmod.octal",
        title: octal,
        subtitle: "八进制权限（符号：\(symbolic)）· ↩ 复制 · ⌘↩ 复制命令",
        badge: "八进制",
        icon: "lock.square",
        copyValue: octal,
        secondaryAction: .copyAlternate(value: command, label: "复制 chmod 命令")
      ),
      CommandCandidateItem(
        id: "chmod.symbolic",
        title: symbolic,
        subtitle: "符号权限表示（\(octal)）· ↩ 复制",
        badge: "符号",
        icon: "textformat.abc",
        copyValue: symbolic
      ),
      CommandCandidateItem(
        id: "chmod.command",
        title: command,
        subtitle: "命令行模板 · ↩ 复制",
        badge: "命令",
        icon: "terminal",
        copyValue: command
      ),
      CommandCandidateItem(
        id: "chmod.breakdown",
        title: breakdown,
        subtitle: "权限明细说明",
        badge: "说明",
        icon: "list.bullet",
        copyValue: breakdown
      ),
    ]
  }

  private static func parseChmod(_ input: String) -> (Int, Int, Int, Int)? {
    let bytes = Array(input.utf8)
    // Octal: 3 or 4 digits in 0...7
    if (bytes.count == 3 || bytes.count == 4) && bytes.allSatisfy({ (0x30...0x37).contains($0) }) {
      let digits = bytes.map { Int($0 - 0x30) }
      if digits.count == 3 {
        return (0, digits[0], digits[1], digits[2])
      }
      return (digits[0], digits[1], digits[2], digits[3])
    }

    // Symbolic: 9 chars (rwxr-xr-x) or 10 chars with leading file type (-rwxr-xr-x)
    let perms: [UInt8]
    if bytes.count == 9 {
      perms = bytes
    } else if bytes.count == 10 {
      let typeByte = bytes[0]
      let validTypes: Set<UInt8> = [
        UInt8(ascii: "-"), UInt8(ascii: "d"), UInt8(ascii: "l"),
        UInt8(ascii: "c"), UInt8(ascii: "b"), UInt8(ascii: "p"), UInt8(ascii: "s"),
      ]
      guard validTypes.contains(typeByte) else { return nil }
      perms = Array(bytes[1...9])
    } else {
      return nil
    }

    var special = 0
    var owner = 0
    var group = 0
    var other = 0

    // Owner
    switch perms[0] {
    case UInt8(ascii: "r"): owner |= 4
    case UInt8(ascii: "-"): break
    default: return nil
    }
    switch perms[1] {
    case UInt8(ascii: "w"): owner |= 2
    case UInt8(ascii: "-"): break
    default: return nil
    }
    switch perms[2] {
    case UInt8(ascii: "x"): owner |= 1
    case UInt8(ascii: "s"): owner |= 1; special |= 4
    case UInt8(ascii: "S"): special |= 4
    case UInt8(ascii: "-"): break
    default: return nil
    }

    // Group
    switch perms[3] {
    case UInt8(ascii: "r"): group |= 4
    case UInt8(ascii: "-"): break
    default: return nil
    }
    switch perms[4] {
    case UInt8(ascii: "w"): group |= 2
    case UInt8(ascii: "-"): break
    default: return nil
    }
    switch perms[5] {
    case UInt8(ascii: "x"): group |= 1
    case UInt8(ascii: "s"): group |= 1; special |= 2
    case UInt8(ascii: "S"): special |= 2
    case UInt8(ascii: "-"): break
    default: return nil
    }

    // Other
    switch perms[6] {
    case UInt8(ascii: "r"): other |= 4
    case UInt8(ascii: "-"): break
    default: return nil
    }
    switch perms[7] {
    case UInt8(ascii: "w"): other |= 2
    case UInt8(ascii: "-"): break
    default: return nil
    }
    switch perms[8] {
    case UInt8(ascii: "x"): other |= 1
    case UInt8(ascii: "t"): other |= 1; special |= 1
    case UInt8(ascii: "T"): special |= 1
    case UInt8(ascii: "-"): break
    default: return nil
    }

    return (special, owner, group, other)
  }

  private static func formatSymbolic(special: Int, owner: Int, group: Int, other: Int) -> String {
    func triplet(_ bits: Int, specialBit: Bool, lower: Character, upper: Character) -> String {
      let r: Character = (bits & 4) != 0 ? "r" : "-"
      let w: Character = (bits & 2) != 0 ? "w" : "-"
      let x: Character
      if specialBit {
        x = (bits & 1) != 0 ? lower : upper
      } else {
        x = (bits & 1) != 0 ? "x" : "-"
      }
      return String([r, w, x])
    }

    return triplet(owner, specialBit: (special & 4) != 0, lower: "s", upper: "S")
      + triplet(group, specialBit: (special & 2) != 0, lower: "s", upper: "S")
      + triplet(other, specialBit: (special & 1) != 0, lower: "t", upper: "T")
  }

  private static func chmodBreakdown(special: Int, owner: Int, group: Int, other: Int) -> String {
    func describe(_ bits: Int) -> String {
      var names: [String] = []
      if (bits & 4) != 0 { names.append("读") }
      if (bits & 2) != 0 { names.append("写") }
      if (bits & 1) != 0 { names.append("执行") }
      return names.isEmpty ? "无" : names.joined(separator: "/")
    }

    var text = "所有者：\(describe(owner)) · 用户组：\(describe(group)) · 其他：\(describe(other))"
    var specials: [String] = []
    if (special & 4) != 0 { specials.append("SUID") }
    if (special & 2) != 0 { specials.append("SGID") }
    if (special & 1) != 0 { specials.append("Sticky") }
    if !specials.isEmpty {
      text += " · 特殊位：\(specials.joined(separator: "/"))"
    }
    return text
  }

  private static func chmodErrorItem() -> CommandCandidateItem {
    CommandCandidateItem(
      id: "chmod.error",
      title: "无效的权限格式",
      subtitle: "支持 3-4 位八进制（如 755、4755）或符号格式（如 rwxr-xr-x、-rw-r--r--）",
      badge: "错误",
      icon: "exclamationmark.triangle"
    )
  }

  // MARK: - Unit Conversion (offline only, zero FX currency rates)

  private enum UnitCategory {
    case dataSize
    case time
    case css
    case temperature
    case length
  }

  private struct UnitDef {
    let symbol: String
    let label: String
    let category: UnitCategory
    let factorToBase: Double // unused for temperature
  }

  private static let dataUnits: [UnitDef] = [
    UnitDef(symbol: "B", label: "Byte", category: .dataSize, factorToBase: 1),
    UnitDef(symbol: "KB", label: "KB (10³)", category: .dataSize, factorToBase: 1_000),
    UnitDef(symbol: "MB", label: "MB (10⁶)", category: .dataSize, factorToBase: 1_000_000),
    UnitDef(symbol: "GB", label: "GB (10⁹)", category: .dataSize, factorToBase: 1_000_000_000),
    UnitDef(symbol: "TB", label: "TB (10¹²)", category: .dataSize, factorToBase: 1_000_000_000_000),
    UnitDef(symbol: "KiB", label: "KiB (2¹⁰)", category: .dataSize, factorToBase: 1_024),
    UnitDef(symbol: "MiB", label: "MiB (2²⁰)", category: .dataSize, factorToBase: 1_048_576),
    UnitDef(symbol: "GiB", label: "GiB (2³⁰)", category: .dataSize, factorToBase: 1_073_741_824),
    UnitDef(symbol: "TiB", label: "TiB (2⁴⁰)", category: .dataSize, factorToBase: 1_099_511_627_776),
  ]

  private static let timeUnits: [UnitDef] = [
    UnitDef(symbol: "ns", label: "纳秒", category: .time, factorToBase: 1e-9),
    UnitDef(symbol: "us", label: "微秒", category: .time, factorToBase: 1e-6),
    UnitDef(symbol: "ms", label: "毫秒", category: .time, factorToBase: 1e-3),
    UnitDef(symbol: "s", label: "秒", category: .time, factorToBase: 1),
    UnitDef(symbol: "m", label: "分钟", category: .time, factorToBase: 60),
    UnitDef(symbol: "h", label: "小时", category: .time, factorToBase: 3_600),
    UnitDef(symbol: "d", label: "天", category: .time, factorToBase: 86_400),
  ]

  private static let cssUnits: [UnitDef] = [
    UnitDef(symbol: "px", label: "像素", category: .css, factorToBase: 1),
    UnitDef(symbol: "rem", label: "rem (16px 基准)", category: .css, factorToBase: 16),
    UnitDef(symbol: "pt", label: "磅 (pt)", category: .css, factorToBase: 96.0 / 72.0),
  ]

  private static let temperatureUnits: [UnitDef] = [
    UnitDef(symbol: "C", label: "摄氏度", category: .temperature, factorToBase: 1),
    UnitDef(symbol: "F", label: "华氏度", category: .temperature, factorToBase: 1),
    UnitDef(symbol: "K", label: "开尔文", category: .temperature, factorToBase: 1),
  ]

  private static let lengthUnits: [UnitDef] = [
    UnitDef(symbol: "mm", label: "毫米", category: .length, factorToBase: 0.001),
    UnitDef(symbol: "cm", label: "厘米", category: .length, factorToBase: 0.01),
    UnitDef(symbol: "m", label: "米", category: .length, factorToBase: 1),
    UnitDef(symbol: "km", label: "千米", category: .length, factorToBase: 1_000),
    UnitDef(symbol: "in", label: "英寸", category: .length, factorToBase: 0.0254),
    UnitDef(symbol: "ft", label: "英尺", category: .length, factorToBase: 0.3048),
  ]

  private static let currencySymbols: Set<String> = [
    "usd", "cny", "rmb", "eur", "gbp", "jpy", "hkd", "twd", "krw", "cad", "aud", "sgd", "chf",
  ]

  public static func unitCandidates(_ arg: String) -> [CommandCandidateItem] {
    let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return [
        CommandCandidateItem(
          id: "unit.empty",
          title: "输入数值与单位（纯离线换算）",
          subtitle: "支持存储(B/KB/MiB)、时间(ns/ms/s/h/d)、CSS(px/rem/pt)、温度(C/F/K)、长度(mm/cm/m/km/in/ft)",
          badge: "换算",
          icon: "arrow.left.arrow.right"
        )
      ]
    }
    guard trimmed.utf8.count <= maxUnitInputBytes, !trimmed.utf8.contains(0) else {
      return [unitErrorItem("输入过长或包含非法字符")]
    }

    guard let (value, fromToken, targetToken) = parseUnitQuery(trimmed) else {
      return [unitErrorItem("示例：unit 1024 MiB · unit 2.5 h · unit 32 px · unit 100 C · unit 1 GiB to MiB")]
    }
    guard value.isFinite, abs(value) <= 1e15 else {
      return [unitErrorItem("数值超出安全计算范围")]
    }

    let lowerFrom = fromToken.lowercased()
    if currencySymbols.contains(lowerFrom)
      || (targetToken.map { currencySymbols.contains($0.lowercased()) } == true)
    {
      return [
        CommandCandidateItem(
          id: "unit.currency.unsupported",
          title: "不支持汇率换算",
          subtitle: "内置单位换算保持完全离线，不包含静态汇率表",
          badge: "离线",
          icon: "nosign"
        )
      ]
    }

    let matchingSources = lookupUnits(fromToken)
    guard !matchingSources.isEmpty else {
      return [unitErrorItem("未识别单位「\(fromToken)」")]
    }

    var results: [CommandCandidateItem] = []

    if let targetToken {
      let matchingTargets = lookupUnits(targetToken)
      for src in matchingSources {
        if let dst = matchingTargets.first(where: { $0.category == src.category }) {
          let converted = convertUnit(value, from: src, to: dst)
          let formatted = formatNumber(converted)
          let line = "\(formatted) \(dst.symbol)"
          results.append(
            CommandCandidateItem(
              id: "unit.target.\(src.category).\(dst.symbol)",
              title: line,
              subtitle: "\(formatNumber(value)) \(src.symbol) → \(dst.label) · ↩ 复制",
              badge: dst.symbol,
              icon: "arrow.left.arrow.right",
              copyValue: line
            )
          )
        }
      }
      if results.isEmpty {
        return [unitErrorItem("单位「\(fromToken)」与「\(targetToken)」类型不兼容")]
      }
      return results
    }

    for src in matchingSources {
      let siblings = units(for: src.category).filter { $0.symbol != src.symbol }
      for dst in siblings {
        let converted = convertUnit(value, from: src, to: dst)
        let formatted = formatNumber(converted)
        let line = "\(formatted) \(dst.symbol)"
        results.append(
          CommandCandidateItem(
            id: "unit.\(src.category).\(dst.symbol)",
            title: line,
            subtitle: "\(formatNumber(value)) \(src.symbol) = \(formatted) \(dst.label) · ↩ 复制",
            badge: dst.symbol,
            icon: "arrow.left.arrow.right",
            copyValue: formatted
          )
        )
      }
    }

    return results
  }

  private static func parseUnitQuery(_ input: String) -> (Double, String, String?)? {
    // Parse leading number: optional +/-, digits, optional decimal, optional exponent
    let chars = Array(input)
    var i = 0
    if i < chars.count && (chars[i] == "+" || chars[i] == "-") {
      i += 1
    }
    var hasDigit = false
    while i < chars.count && chars[i].isASCII && chars[i].isNumber {
      hasDigit = true
      i += 1
    }
    if i < chars.count && chars[i] == "." {
      i += 1
      while i < chars.count && chars[i].isASCII && chars[i].isNumber {
        hasDigit = true
        i += 1
      }
    }
    guard hasDigit else { return nil }
    if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
      let expStart = i
      i += 1
      if i < chars.count && (chars[i] == "+" || chars[i] == "-") {
        i += 1
      }
      var hasExpDigit = false
      while i < chars.count && chars[i].isASCII && chars[i].isNumber {
        hasExpDigit = true
        i += 1
      }
      if !hasExpDigit {
        i = expStart
      }
    }

    let numberText = String(chars[0..<i])
    guard let value = Double(numberText), value.isFinite else { return nil }

    let rest = String(chars[i...]).trimmingCharacters(in: .whitespaces)
    guard !rest.isEmpty else { return nil }

    let tokens = rest.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    if tokens.count == 1 {
      return (value, tokens[0], nil)
    }
    if tokens.count == 3 && (tokens[1].lowercased() == "to" || tokens[1] == "->") {
      return (value, tokens[0], tokens[2])
    }
    if tokens.count == 2 {
      return (value, tokens[0], tokens[1])
    }
    return nil
  }

  private static func lookupUnits(_ raw: String) -> [UnitDef] {
    let lower = raw.lowercased()
    var matches: [UnitDef] = []

    switch lower {
    case "b", "byte", "bytes": matches.append(dataUnits[0])
    case "kb": matches.append(dataUnits[1])
    case "mb": matches.append(dataUnits[2])
    case "gb": matches.append(dataUnits[3])
    case "tb": matches.append(dataUnits[4])
    case "kib": matches.append(dataUnits[5])
    case "mib": matches.append(dataUnits[6])
    case "gib": matches.append(dataUnits[7])
    case "tib": matches.append(dataUnits[8])
    case "ns": matches.append(timeUnits[0])
    case "us", "µs", "μs": matches.append(timeUnits[1])
    case "ms": matches.append(timeUnits[2])
    case "s", "sec": matches.append(timeUnits[3])
    case "min": matches.append(timeUnits[4])
    case "h", "hr": matches.append(timeUnits[5])
    case "d", "day": matches.append(timeUnits[6])
    case "px": matches.append(cssUnits[0])
    case "rem": matches.append(cssUnits[1])
    case "pt": matches.append(cssUnits[2])
    case "c", "°c", "celsius": matches.append(temperatureUnits[0])
    case "f", "°f", "fahrenheit": matches.append(temperatureUnits[1])
    case "k", "kelvin": matches.append(temperatureUnits[2])
    case "mm": matches.append(lengthUnits[0])
    case "cm": matches.append(lengthUnits[1])
    case "km": matches.append(lengthUnits[3])
    case "in", "inch": matches.append(lengthUnits[4])
    case "ft", "foot", "feet": matches.append(lengthUnits[5])
    case "m":
      // Ambiguous between meter (length) and minute (time) -> offer both.
      matches.append(lengthUnits[2])
      matches.append(timeUnits[4])
    default:
      break
    }

    return matches
  }

  private static func units(for category: UnitCategory) -> [UnitDef] {
    switch category {
    case .dataSize: dataUnits
    case .time: timeUnits
    case .css: cssUnits
    case .temperature: temperatureUnits
    case .length: lengthUnits
    }
  }

  private static func convertUnit(_ value: Double, from: UnitDef, to: UnitDef) -> Double {
    if from.category == .temperature {
      let celsius: Double
      switch from.symbol {
      case "C": celsius = value
      case "F": celsius = (value - 32.0) * 5.0 / 9.0
      case "K": celsius = value - 273.15
      default: celsius = value
      }
      switch to.symbol {
      case "C": return celsius
      case "F": return celsius * 9.0 / 5.0 + 32.0
      case "K": return celsius + 273.15
      default: return celsius
      }
    }
    return value * from.factorToBase / to.factorToBase
  }

  private static func formatNumber(_ value: Double) -> String {
    guard value.isFinite else { return "NaN" }
    if value == 0 { return "0" }
    let absVal = abs(value)
    if absVal >= 1e12 || absVal < 1e-6 {
      return String(format: "%.6g", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    while text.hasSuffix("0") {
      text.removeLast()
    }
    if text.hasSuffix(".") {
      text.removeLast()
    }
    return text == "-0" ? "0" : text
  }

  private static func unitErrorItem(_ subtitle: String) -> CommandCandidateItem {
    CommandCandidateItem(
      id: "unit.error",
      title: "无法完成单位换算",
      subtitle: subtitle,
      badge: "错误",
      icon: "exclamationmark.triangle"
    )
  }

  // MARK: - Timezone Conversion

  private struct KnownZone {
    let identifier: String
    let label: String
    let aliases: [String]
  }

  private static let knownZones: [KnownZone] = [
    KnownZone(identifier: "UTC", label: "UTC", aliases: ["utc"]),
    KnownZone(identifier: "GMT", label: "GMT", aliases: ["gmt"]),
    KnownZone(
      identifier: "Asia/Shanghai", label: "北京 / 上海",
      aliases: ["cst", "asia/shanghai", "shanghai", "beijing", "bj", "pek", "china", "cn"]
    ),
    KnownZone(
      identifier: "Asia/Tokyo", label: "东京",
      aliases: ["jst", "asia/tokyo", "tokyo", "tyo", "jp", "japan"]
    ),
    KnownZone(
      identifier: "America/Los_Angeles", label: "旧金山 / 洛杉矶",
      aliases: ["pst", "pdt", "pt", "america/los_angeles", "sf", "sfo", "la", "lax", "sanfrancisco", "losangeles"]
    ),
    KnownZone(
      identifier: "America/New_York", label: "纽约",
      aliases: ["est", "edt", "et", "america/new_york", "nyc", "ny", "jfk", "newyork"]
    ),
    KnownZone(
      identifier: "Europe/Berlin", label: "柏林",
      aliases: ["cet", "cest", "europe/berlin", "berlin", "ber", "de", "germany"]
    ),
    KnownZone(
      identifier: "Europe/London", label: "伦敦",
      aliases: ["london", "lon", "bst", "europe/london", "uk"]
    ),
    KnownZone(
      identifier: "Asia/Singapore", label: "新加坡",
      aliases: ["singapore", "sg", "sgt", "sin", "asia/singapore"]
    ),
  ]

  private static let defaultOverviewIdentifiers = [
    "UTC",
    "Asia/Shanghai",
    "Asia/Tokyo",
    "America/Los_Angeles",
    "America/New_York",
    "Europe/London",
    "Europe/Berlin",
    "Asia/Singapore",
  ]

  public static func timezoneCandidates(_ arg: String, now: Date = Date()) -> [CommandCandidateItem] {
    let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.utf8.count <= maxTimezoneInputBytes, !trimmed.utf8.contains(0) else {
      return [tzErrorItem("输入过长或包含非法字符")]
    }

    if trimmed.isEmpty || trimmed.lowercased() == "now" {
      return defaultOverviewIdentifiers.compactMap { id in
        guard let resolved = resolveTimeZone(id) else { return nil }
        return timezoneItem(
          date: now,
          zone: resolved.zone,
          canonicalID: resolved.canonicalID,
          label: resolved.label,
          referenceDate: now
        )
      }
    }

    let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)

    // Pattern: HH:mm <from> to <to> | HH:mm <from> -> <to> | HH:mm <from>
    if let (hour, minute) = parseTimeOfDay(tokens[0]) {
      let fromToken = tokens.count >= 2 ? tokens[1] : TimeZone.current.identifier
      guard let from = resolveTimeZone(fromToken) else {
        return [tzErrorItem("未识别源时区「\(fromToken)」")]
      }
      guard let sourceDate = dateForTimeOfDay(hour: hour, minute: minute, in: from.zone, relativeTo: now) else {
        return [tzErrorItem("无法构造时间 \(tokens[0])")]
      }

      if tokens.count >= 4 && (tokens[2].lowercased() == "to" || tokens[2] == "->") {
        let toToken = tokens[3]
        guard let to = resolveTimeZone(toToken) else {
          return [tzErrorItem("未识别目标时区「\(toToken)」")]
        }
        return [
          timezoneItem(
            date: sourceDate,
            zone: to.zone,
            canonicalID: to.canonicalID,
            label: to.label,
            referenceDate: sourceDate,
            referenceZone: from.zone
          ),
          timezoneItem(
            date: sourceDate,
            zone: from.zone,
            canonicalID: from.canonicalID,
            label: from.label,
            referenceDate: sourceDate,
            referenceZone: from.zone
          ),
        ]
      }

      if tokens.count == 2 {
        var list = [
          timezoneItem(
            date: sourceDate,
            zone: from.zone,
            canonicalID: from.canonicalID,
            label: from.label,
            referenceDate: sourceDate,
            referenceZone: from.zone
          )
        ]
        for id in defaultOverviewIdentifiers where id != from.canonicalID {
          if let resolved = resolveTimeZone(id) {
            list.append(
              timezoneItem(
                date: sourceDate,
                zone: resolved.zone,
                canonicalID: resolved.canonicalID,
                label: resolved.label,
                referenceDate: sourceDate,
                referenceZone: from.zone
              )
            )
          }
        }
        return list
      }
    }

    // Single timezone lookup: e.g. `tz UTC`, `tz Tokyo`, `tz Asia/Shanghai`
    if let target = resolveTimeZone(trimmed) {
      var list = [
        timezoneItem(
          date: now,
          zone: target.zone,
          canonicalID: target.canonicalID,
          label: target.label,
          referenceDate: now
        )
      ]
      for id in defaultOverviewIdentifiers where id != target.canonicalID {
        if let resolved = resolveTimeZone(id) {
          list.append(
            timezoneItem(
              date: now,
              zone: resolved.zone,
              canonicalID: resolved.canonicalID,
              label: resolved.label,
              referenceDate: now
            )
          )
        }
      }
      return list
    }

    return [tzErrorItem("示例：tz now · tz Tokyo · tz UTC · tz 09:30 Beijing to SF")]
  }

  private static func resolveTimeZone(
    _ raw: String
  ) -> (zone: TimeZone, canonicalID: String, label: String)? {
    let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let known = knownZones.first(where: { $0.aliases.contains(lower) }),
      let zone = TimeZone(identifier: known.identifier)
    {
      return (zone, known.identifier, known.label)
    }
    guard let zone = TimeZone(identifier: raw) else { return nil }
    return (zone, zone.identifier, zone.identifier)
  }

  private static func parseTimeOfDay(_ token: String) -> (Int, Int)? {
    let parts = token.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2,
      let hour = parseStrictUInt(String(parts[0]), max: 23),
      let minute = parseStrictUInt(String(parts[1]), max: 59)
    else { return nil }
    return (hour, minute)
  }

  private static func dateForTimeOfDay(
    hour: Int,
    minute: Int,
    in zone: TimeZone,
    relativeTo now: Date
  ) -> Date? {
    let calendar = gregorianCalendar(timeZone: zone)
    var comps = calendar.dateComponents([.year, .month, .day], from: now)
    comps.hour = hour
    comps.minute = minute
    comps.second = 0
    return calendar.date(from: comps)
  }

  private static func timezoneItem(
    date: Date,
    zone: TimeZone,
    canonicalID: String,
    label: String,
    referenceDate: Date,
    referenceZone: TimeZone? = nil
  ) -> CommandCandidateItem {
    let formatter = DateFormatter()
    formatter.calendar = gregorianCalendar(timeZone: zone)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = "HH:mm"
    let timeText = formatter.string(from: date)

    let fullFormatter = DateFormatter()
    fullFormatter.calendar = gregorianCalendar(timeZone: zone)
    fullFormatter.locale = Locale(identifier: "en_US_POSIX")
    fullFormatter.timeZone = zone
    fullFormatter.dateFormat = "yyyy-MM-dd HH:mm"
    let fullText = fullFormatter.string(from: date)

    let offset = formatUTCOffset(zone.secondsFromGMT(for: date))
    let dayNote = dayDeltaNote(date: date, targetZone: zone, referenceDate: referenceDate, referenceZone: referenceZone)
    let title = dayNote.isEmpty ? "\(timeText) · \(label)" : "\(timeText)（\(dayNote)）· \(label)"

    return CommandCandidateItem(
      id: "tz.\(canonicalID)",
      title: title,
      subtitle: "\(fullText) (\(offset)) · \(canonicalID) · ↩ 复制",
      badge: offset,
      icon: "globe",
      copyValue: "\(fullText) \(offset)"
    )
  }

  private static func dayDeltaNote(
    date: Date,
    targetZone: TimeZone,
    referenceDate: Date,
    referenceZone: TimeZone?
  ) -> String {
    guard let referenceZone else { return "" }
    let refCal = gregorianCalendar(timeZone: referenceZone)
    let dstCal = gregorianCalendar(timeZone: targetZone)
    let refDay = refCal.dateComponents([.year, .month, .day], from: referenceDate)
    let dstDay = dstCal.dateComponents([.year, .month, .day], from: date)
    guard let rY = refDay.year, let rM = refDay.month, let rD = refDay.day,
      let dY = dstDay.year, let dM = dstDay.month, let dD = dstDay.day
    else { return "" }

    let rTuple = (rY, rM, rD)
    let dTuple = (dY, dM, dD)
    if dTuple > rTuple { return "次日" }
    if dTuple < rTuple { return "前日" }
    return ""
  }

  private static func formatUTCOffset(_ seconds: Int) -> String {
    if seconds == 0 { return "UTC" }
    let sign = seconds >= 0 ? "+" : "-"
    let absSeconds = abs(seconds)
    let hours = absSeconds / 3_600
    let minutes = (absSeconds % 3_600) / 60
    if minutes == 0 {
      return "UTC\(sign)\(hours)"
    }
    return String(format: "UTC%@%d:%02d", sign, hours, minutes)
  }

  private static func tzErrorItem(_ subtitle: String) -> CommandCandidateItem {
    CommandCandidateItem(
      id: "tz.error",
      title: "无法解析时区查询",
      subtitle: subtitle,
      badge: "错误",
      icon: "exclamationmark.triangle"
    )
  }

  // MARK: - Shared Helpers

  private static func gregorianCalendar(timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  private static func parseStrictUInt(_ text: String, max maxValue: Int) -> Int? {
    guard !text.isEmpty, text.utf8.count <= 4 else { return nil }
    var value = 0
    for byte in text.utf8 {
      guard (0x30...0x39).contains(byte) else { return nil }
      value = value * 10 + Int(byte - 0x30)
      if value > maxValue { return nil }
    }
    return value
  }
}
