import CryptoKit
import Foundation
import Security

/// Pure, local, zero-network deterministic micro-tools engine inspired by Alfred/Raycast workflows.
///
/// Covers Base64 encode/decode, URL encode/decode, CSPRNG password generation, JSON pretty/minify,
/// Unix/ISO timestamp conversion, UUID v4, SHA-256/SHA-512/MD5 hashing, ephemeral local JWT decode,
/// and a bounded recursive-descent calculator & radix converter.
public enum BuiltInToolsEngine {
  public static let maxInputBytes = 64 * 1_024
  public static let maxCalcInputBytes = 512
  public static let maxCalcTokens = 128
  public static let maxCalcDepth = 32
  public static let maxCalcExponent = 1024.0
  public static let maxJSONDepth = 64

  public enum ToolMatch: Equatable, Sendable {
    case candidates([CommandCandidateItem])
    case translate(query: String, preferYoudao: Bool)
  }

  /// Static catalog shown in the Quick Command HUD when the search box is empty.
  public static func emptyStateCatalog() -> [CommandCandidateItem] {
    [
      CommandCandidateItem(
        id: "cat.find", title: "/find — 本地文件搜索",
        subtitle: "在已授权目录按文件名或路径检索（支持 open / find / ~）",
        badge: "文件", icon: "doc.text.magnifyingglass", insertCommandText: "/find "),
      CommandCandidateItem(
        id: "cat.tr", title: "tr / yd — 词典与中英互译",
        subtitle: "本机词典零延迟查词 + OpenAI 网关 / 有道翻译",
        badge: "翻译", icon: "character.book.closed", insertCommandText: "tr "),
      CommandCandidateItem(
        id: "cat.pwd", title: "pwd — 生成安全密码",
        subtitle: "系统 CSPRNG 生成强密码/口令/PIN，复制不进入剪贴板历史",
        badge: "隐私", icon: "key.fill", insertCommandText: "pwd "),
      CommandCandidateItem(
        id: "cat.b64", title: "b64 / b64d — Base64 编解码",
        subtitle: "实时 UTF-8 Base64 编码与解码（兼容 URL-Safe）",
        badge: "编码", icon: "chevron.left.forwardslash.chevron.right", insertCommandText: "b64 "),
      CommandCandidateItem(
        id: "cat.url", title: "url / urld — URL 编解码",
        subtitle: "RFC 3986 URL 百分号编码与解码",
        badge: "编码", icon: "link", insertCommandText: "url "),
      CommandCandidateItem(
        id: "cat.calc", title: "= — 计算器与进制换算",
        subtitle: "输入 = 1024*768 或 = 0xff，同步显示十/十六/二进制",
        badge: "计算", icon: "function", insertCommandText: "= "),
      CommandCandidateItem(
        id: "cat.json", title: "json — JSON 格式化 / 压缩",
        subtitle: "即时校验 JSON、美化排版或 ⌘↩ 复制压缩版",
        badge: "工具", icon: "curlybraces", insertCommandText: "json "),
      CommandCandidateItem(
        id: "cat.ts", title: "ts — 时间戳与日期互转",
        subtitle: "查看当前 Unix 秒/毫秒时间或互转 ISO-8601 / 本地时间",
        badge: "时间", icon: "clock", insertCommandText: "ts"),
      CommandCandidateItem(
        id: "cat.uuid", title: "uuid — 生成 UUID v4",
        subtitle: "生成小写、大写与 32 位紧凑格式 UUID",
        badge: "工具", icon: "number", insertCommandText: "uuid"),
      CommandCandidateItem(
        id: "cat.hash", title: "hash — SHA-256 / SHA-512 / MD5",
        subtitle: "计算文本摘要，回车一键复制",
        badge: "摘要", icon: "lock.shield", insertCommandText: "hash "),
      CommandCandidateItem(
        id: "cat.jwt", title: "jwt — 本地瞬时解码 JWT",
        subtitle: "仅在内存解析 Header / Payload 与过期时间，不落盘不出网",
        badge: "隐私", icon: "person.badge.key", insertCommandText: "jwt "),
      CommandCandidateItem(
        id: "cat.wf", title: "/wf — 运行工作流模板",
        subtitle: "触发内置确定性管道或 AI 摘要/翻译工作流",
        badge: "工作流", icon: "flowchart", insertCommandText: "/wf "),
      CommandCandidateItem(
        id: "cat.bot", title: "@bot — 问本地/自定义网关助手",
        subtitle: "通过已配置 OpenAI 兼容网关进行只读问答",
        badge: "Bot", icon: "sparkles", insertCommandText: "@bot "),
      CommandCandidateItem(
        id: "cat.pet", title: "/pet — 切换桌宠与开源宠物市场",
        subtitle: "快速切换已安装角色，或打开开源市场浏览 5,800+ 社区宠物",
        badge: "桌宠", icon: "pawprint.fill", insertCommandText: "/pet "),
    ]
  }

  /// Evaluates inline aliases (or explicit `/tool ` remainder) and returns live candidates.
  /// Returns `nil` when the input does not match any built-in tool or translation prefix.
  public static func evaluate(_ rawInput: String, now: Date = Date()) -> ToolMatch? {
    guard !rawInput.contains("\0"), rawInput.utf8.count <= maxInputBytes else {
      return .candidates([
        CommandCandidateItem(
          id: "tool.error.size", title: "输入超出 64 KiB 上限或包含非法字符",
          subtitle: "请缩短输入文本后重试", badge: "受限", icon: "exclamationmark.triangle")
      ])
    }

    let trimmedStart = rawInput.drop(while: { $0 == " " || $0 == "\t" })
    if trimmedStart.isEmpty { return nil }
    let text = String(trimmedStart)

    if let rest = stripPrefix(text, prefixes: ["b64d ", "base64d "]) {
      return .candidates(base64DecodeCandidates(rest))
    }
    if let rest = stripPrefix(text, prefixes: ["b64 ", "base64 "]) {
      return .candidates(base64EncodeCandidates(rest))
    }
    if let rest = stripPrefix(text, prefixes: ["urld ", "urldecode "]) {
      return .candidates(urlDecodeCandidates(rest))
    }
    if let rest = stripPrefix(text, prefixes: ["url ", "urlencode "]) {
      return .candidates(urlEncodeCandidates(rest))
    }
    if text == "pwd" || text == "pass" || text == "password"
      || text.hasPrefix("pwd ") || text.hasPrefix("pass ") || text.hasPrefix("password ")
    {
      let arg =
        text.firstIndex(of: " ").map { String(text[text.index(after: $0)...]) } ?? ""
      return .candidates(passwordCandidates(arg))
    }
    if let rest = stripPrefix(text, prefixes: ["json "]) {
      return .candidates(jsonCandidates(rest))
    }
    if text == "ts" || text == "timestamp" || text.hasPrefix("ts ") || text.hasPrefix("timestamp ") {
      let arg =
        text.firstIndex(of: " ").map { String(text[text.index(after: $0)...]) } ?? ""
      return .candidates(timestampCandidates(arg, now: now))
    }
    if text == "uuid" || text.hasPrefix("uuid ") {
      return .candidates(uuidCandidates())
    }
    if let rest = stripPrefix(text, prefixes: ["hash "]) {
      return .candidates(hashCandidates(rest))
    }
    if let rest = stripPrefix(text, prefixes: ["jwt "]) {
      return .candidates(jwtCandidates(rest, now: now))
    }
    if text == "cron" || text == "/cron" || text.lowercased().hasPrefix("cron ")
      || text.lowercased().hasPrefix("/cron ")
    {
      let arg =
        text.firstIndex(of: " ").map { String(text[text.index(after: $0)...]) } ?? ""
      return .candidates(DevMicroToolsEngine.cronCandidates(arg, now: now))
    }
    if text == "chmod" || text == "/chmod" || text.lowercased().hasPrefix("chmod ")
      || text.lowercased().hasPrefix("/chmod ")
    {
      let arg =
        text.firstIndex(of: " ").map { String(text[text.index(after: $0)...]) } ?? ""
      return .candidates(DevMicroToolsEngine.chmodCandidates(arg))
    }
    if text == "unit" || text == "/unit" || text.lowercased().hasPrefix("unit ")
      || text.lowercased().hasPrefix("/unit ")
    {
      let arg =
        text.firstIndex(of: " ").map { String(text[text.index(after: $0)...]) } ?? ""
      return .candidates(DevMicroToolsEngine.unitCandidates(arg))
    }
    if text == "tz" || text == "/tz" || text.lowercased().hasPrefix("tz ")
      || text.lowercased().hasPrefix("/tz ")
    {
      let arg =
        text.firstIndex(of: " ").map { String(text[text.index(after: $0)...]) } ?? ""
      return .candidates(DevMicroToolsEngine.timezoneCandidates(arg, now: now))
    }
    if text.lowercased() == "regex" || text.lowercased() == "/regex"
      || text.lowercased().hasPrefix("regex ") || text.lowercased().hasPrefix("/regex ")
    {
      return .candidates([
        CommandCandidateItem(
          id: "tool.hint.regex-tester",
          title: "在内置工具箱中打开正则测试器",
          subtitle: "为避免原生回溯风险，请在本地工具箱中使用 regex-tester · ↩ 填入命令",
          badge: "工具箱",
          icon: "text.magnifyingglass",
          insertCommandText: "/tool regex-tester"
        ),
        CommandCandidateItem(
          id: "tool.hint.regex-memo",
          title: "打开正则速查表（regex-memo）",
          subtitle: "常见正则语法与模式参考 · ↩ 填入命令",
          badge: "工具箱",
          icon: "book",
          insertCommandText: "/tool regex-memo"
        ),
      ])
    }
    if text.lowercased() == "diff" || text.lowercased() == "/diff"
      || text.lowercased().hasPrefix("diff ") || text.lowercased().hasPrefix("/diff ")
    {
      return .candidates([
        CommandCandidateItem(
          id: "tool.hint.json-diff",
          title: "在内置工具箱中打开 JSON 对比",
          subtitle: "结构化比较两份 JSON 差异 · ↩ 填入 /tool json-diff",
          badge: "工具箱",
          icon: "curlybraces",
          insertCommandText: "/tool json-diff"
        ),
        CommandCandidateItem(
          id: "tool.hint.text-diff",
          title: "在内置工具箱中打开文本对比",
          subtitle: "逐行高亮文本差异 · ↩ 填入 /tool text-diff",
          badge: "工具箱",
          icon: "doc.text",
          insertCommandText: "/tool text-diff"
        ),
      ])
    }
    if let rest = stripPrefix(text, prefixes: ["= ", "calc "]) {
      return .candidates(calculatorCandidates(rest))
    }
    if text.hasPrefix("=") && text.count > 1 {
      let expr = String(text.dropFirst())
      if expr.unicodeScalars.first.map({ CharacterSet.decimalDigits.contains($0) || $0 == "(" || $0 == "-" }) == true {
        return .candidates(calculatorCandidates(expr))
      }
    }
    if let rest = stripPrefix(text, prefixes: ["yd ", "youdao "]) {
      return .translate(query: rest.trimmingCharacters(in: .whitespacesAndNewlines), preferYoudao: true)
    }
    if let rest = stripPrefix(text, prefixes: ["tr ", "fy ", "translate "]) {
      return .translate(query: rest.trimmingCharacters(in: .whitespacesAndNewlines), preferYoudao: false)
    }

    return nil
  }

  private static func stripPrefix(_ text: String, prefixes: [String]) -> String? {
    let lowered = text.lowercased()
    for prefix in prefixes where lowered.hasPrefix(prefix) {
      return String(text.dropFirst(prefix.count))
    }
    return nil
  }

  // MARK: - Base64

  public static func base64EncodeCandidates(_ input: String) -> [CommandCandidateItem] {
    guard !input.isEmpty else {
      return [
        CommandCandidateItem(
          id: "b64.empty", title: "输入文本以进行 Base64 编码",
          subtitle: "示例：b64 hello world", badge: "Base64", icon: "chevron.left.forwardslash.chevron.right")
      ]
    }
    let data = Data(input.utf8)
    let standard = data.base64EncodedString()
    let urlSafe = standard
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    return [
      CommandCandidateItem(
        id: "b64.std", title: previewLine(standard),
        subtitle: "标准 Base64（\(standard.count) 字符）· ↩ 复制 · ⌘↩ 复制 URL-Safe",
        badge: "Base64", icon: "chevron.left.forwardslash.chevron.right",
        copyValue: standard,
        secondaryAction: .copyAlternate(value: urlSafe, label: "复制 URL-Safe")),
      CommandCandidateItem(
        id: "b64.url", title: previewLine(urlSafe),
        subtitle: "URL-Safe Base64（无填充，\(urlSafe.count) 字符）· ↩ 复制",
        badge: "URL-Safe", icon: "link", copyValue: urlSafe),
    ]
  }

  public static func base64DecodeCandidates(_ raw: String) -> [CommandCandidateItem] {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return [
        CommandCandidateItem(
          id: "b64d.empty", title: "输入 Base64 字符串以解码",
          subtitle: "支持标准 Base64 与 URL-Safe Base64", badge: "解码", icon: "text.alignleft")
      ]
    }
    guard let decodedData = decodeBase64Flexible(trimmed) else {
      return [
        CommandCandidateItem(
          id: "b64d.invalid", title: "无效的 Base64 字符串",
          subtitle: "请检查字符集与长度是否合法", badge: "错误", icon: "exclamationmark.triangle")
      ]
    }
    if let utf8 = String(data: decodedData, encoding: .utf8) {
      let safePreview = GatewayTextSanitizer.sanitize(utf8)
      return [
        CommandCandidateItem(
          id: "b64d.utf8", title: previewLine(safePreview),
          subtitle: "UTF-8 解码（\(decodedData.count) 字节）· ↩ 复制",
          badge: "UTF-8", icon: "text.alignleft", copyValue: utf8)
      ]
    }
    let hex = decodedData.prefix(256).map { String(format: "%02x", $0) }.joined()
    return [
      CommandCandidateItem(
        id: "b64d.hex", title: previewLine(hex),
        subtitle: "非 UTF-8 二进制内容（\(decodedData.count) 字节，前 256B Hex）· ↩ 复制",
        badge: "Hex", icon: "doc.plaintext", copyValue: hex)
    ]
  }

  public static func decodeBase64Flexible(_ input: String) -> Data? {
    var normalized = input
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
      .filter { !$0.isWhitespace }
    guard !normalized.isEmpty else { return nil }
    let remainder = normalized.count % 4
    if remainder == 1 { return nil }
    if remainder > 0 {
      normalized.append(String(repeating: "=", count: 4 - remainder))
    }
    return Data(base64Encoded: normalized)
  }

  // MARK: - URL Encode / Decode

  public static func urlEncodeCandidates(_ input: String) -> [CommandCandidateItem] {
    guard !input.isEmpty else {
      return [
        CommandCandidateItem(
          id: "url.empty", title: "输入文本以进行 URL 编码",
          subtitle: "遵循 RFC 3986（保留 A-Za-z0-9-._~）", badge: "URL", icon: "link")
      ]
    }
    let allowed = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    let encoded = input.addingPercentEncoding(withAllowedCharacters: allowed) ?? input
    return [
      CommandCandidateItem(
        id: "url.enc", title: previewLine(encoded),
        subtitle: "RFC 3986 URL 编码 · ↩ 复制",
        badge: "Encoded", icon: "link", copyValue: encoded)
    ]
  }

  public static func urlDecodeCandidates(_ raw: String) -> [CommandCandidateItem] {
    guard !raw.isEmpty else {
      return [
        CommandCandidateItem(
          id: "urld.empty", title: "输入百分号编码字符串以解码",
          subtitle: "同时支持 + 转空格的查询串解码", badge: "URL", icon: "link")
      ]
    }
    let plusAsSpace = raw.replacingOccurrences(of: "+", with: " ")
    guard let decoded = raw.removingPercentEncoding else {
      return [
        CommandCandidateItem(
          id: "urld.invalid", title: "无效的 URL 百分号编码",
          subtitle: "存在不完整或非法 %XX 序列", badge: "错误", icon: "exclamationmark.triangle")
      ]
    }
    let formDecoded = plusAsSpace.removingPercentEncoding ?? decoded
    var items = [
      CommandCandidateItem(
        id: "urld.std", title: previewLine(GatewayTextSanitizer.sanitize(decoded)),
        subtitle: "标准 URL 解码 · ↩ 复制",
        badge: "Decoded", icon: "link", copyValue: decoded)
    ]
    if formDecoded != decoded {
      items.append(
        CommandCandidateItem(
          id: "urld.form", title: previewLine(GatewayTextSanitizer.sanitize(formDecoded)),
          subtitle: "Query 表单解码（+ → 空格）· ↩ 复制",
          badge: "Form", icon: "link", copyValue: formDecoded))
    }
    return items
  }

  // MARK: - CSPRNG Password Generator (Never Logged, Transient + Concealed Pasteboard)

  private static let strongAlphabet = Array(
    "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%^&*()-_=+[]?")
  private static let alnumAlphabet = Array(
    "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
  private static let digitAlphabet = Array("0123456789")
  private static let wordList = [
    "amber", "atlas", "birch", "breeze", "cedar", "cinder", "cloud", "cobalt",
    "coral", "crisp", "delta", "ember", "fern", "fjord", "flint", "frost",
    "glade", "granite", "harbor", "hazel", "ivory", "jade", "juniper", "kelp",
    "lagoon", "lantern", "larch", "linen", "lotus", "maple", "meadow", "mist",
    "moss", "nebula", "nectar", "olive", "onyx", "orchid", "pebble", "pine",
    "plume", "quartz", "rain", "reef", "ridge", "river", "saffron", "sage",
    "shore", "silver", "slate", "solstice", "spruce", "star", "stone", "summit",
    "tide", "timber", "topaz", "valley", "velvet", "verge", "willow", "zephyr",
  ]

  public static func generateRandomString(length: Int, alphabet: [Character]) -> String? {
    guard length > 0, length <= 128, !alphabet.isEmpty, alphabet.count <= 255 else { return nil }
    let count = UInt8(alphabet.count)
    let limit = UInt8(255 - (256 % Int(count)))
    var out = String()
    out.reserveCapacity(length)
    var buffer = [UInt8](repeating: 0, count: 64)
    while out.count < length {
      let status = SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer)
      guard status == errSecSuccess else { return nil }
      for byte in buffer where byte <= limit {
        out.append(alphabet[Int(byte % count)])
        if out.count == length { break }
      }
    }
    return out
  }

  public static func generatePassphrase(words: Int = 4) -> String? {
    let clamped = min(8, max(3, words))
    let count = UInt8(wordList.count)
    let limit = UInt8(255 - (256 % Int(count)))
    var chosen: [String] = []
    chosen.reserveCapacity(clamped)
    var buffer = [UInt8](repeating: 0, count: 32)
    while chosen.count < clamped {
      let status = SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer)
      guard status == errSecSuccess else { return nil }
      for byte in buffer where byte <= limit {
        chosen.append(wordList[Int(byte % count)])
        if chosen.count == clamped { break }
      }
    }
    guard let suffix = generateRandomString(length: 2, alphabet: digitAlphabet) else { return nil }
    return chosen.joined(separator: "-") + "-" + suffix
  }

  public static func passwordCandidates(_ rawArg: String) -> [CommandCandidateItem] {
    let parts = rawArg.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() }
    var requestedLength: Int?
    var modeHint: String?
    for part in parts {
      if let n = Int(part), (4...128).contains(n) {
        requestedLength = n
      } else {
        modeHint = part
      }
    }
    let strongLen = requestedLength ?? 20
    let alnumLen = requestedLength ?? 16
    let pinLen = (modeHint == "pin" ? (requestedLength ?? 6) : 6)

    var items: [CommandCandidateItem] = []
    if let strong = generateRandomString(length: strongLen, alphabet: strongAlphabet) {
      items.append(
        CommandCandidateItem(
          id: "pwd.strong", title: strong,
          subtitle: "高强度随机密码（\(strongLen) 位，含符号）· ↩ 安全复制（不进剪贴板历史）",
          badge: "CSPRNG", icon: "key.fill",
          copyValue: strong, isSecretTransient: true))
    }
    if let alnum = generateRandomString(length: alnumLen, alphabet: alnumAlphabet) {
      items.append(
        CommandCandidateItem(
          id: "pwd.alnum", title: alnum,
          subtitle: "字母数字密码（\(alnumLen) 位，无易混字符）· ↩ 安全复制（不进历史）",
          badge: "Alnum", icon: "key",
          copyValue: alnum, isSecretTransient: true))
    }
    if let phrase = generatePassphrase(words: 4) {
      items.append(
        CommandCandidateItem(
          id: "pwd.phrase", title: phrase,
          subtitle: "易读助记口令（4 词 + 数字）· ↩ 安全复制（不进历史）",
          badge: "口令", icon: "text.word.spacing",
          copyValue: phrase, isSecretTransient: true))
    }
    if let pin = generateRandomString(length: pinLen, alphabet: digitAlphabet) {
      items.append(
        CommandCandidateItem(
          id: "pwd.pin", title: pin,
          subtitle: "\(pinLen) 位纯数字 PIN · ↩ 安全复制（不进历史）",
          badge: "PIN", icon: "number.square",
          copyValue: pin, isSecretTransient: true))
    }
    if modeHint == "pin", let idx = items.firstIndex(where: { $0.id == "pwd.pin" }) {
      let pinItem = items.remove(at: idx)
      items.insert(pinItem, at: 0)
    } else if modeHint == "alnum" || modeHint == "simple",
      let idx = items.firstIndex(where: { $0.id == "pwd.alnum" })
    {
      let alnumItem = items.remove(at: idx)
      items.insert(alnumItem, at: 0)
    } else if modeHint == "passphrase" || modeHint == "phrase",
      let idx = items.firstIndex(where: { $0.id == "pwd.phrase" })
    {
      let phraseItem = items.remove(at: idx)
      items.insert(phraseItem, at: 0)
    }
    return items
  }

  // MARK: - JSON

  public static func jsonCandidates(_ raw: String) -> [CommandCandidateItem] {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return [
        CommandCandidateItem(
          id: "json.empty", title: "输入 JSON 字符串以校验与格式化",
          subtitle: "回车复制美化版，⌘↩ 复制压缩版", badge: "JSON", icon: "curlybraces")
      ]
    }
    guard exceedsJSONDepth(trimmed, limit: maxJSONDepth) == false else {
      return [
        CommandCandidateItem(
          id: "json.depth", title: "JSON 嵌套层级超出 \(maxJSONDepth) 层限制",
          subtitle: "已拒绝深层嵌套输入以保护面板响应", badge: "受限", icon: "exclamationmark.triangle")
      ]
    }
    guard
      let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: .fragmentsAllowed),
      let prettyData = try? JSONSerialization.data(
        withJSONObject: obj, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
      let compactData = try? JSONSerialization.data(
        withJSONObject: obj, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
    else {
      return [
        CommandCandidateItem(
          id: "json.invalid", title: "JSON 语法无效",
          subtitle: "请检查引号、逗号或括号匹配", badge: "错误", icon: "exclamationmark.triangle")
      ]
    }
    let pretty = String(decoding: prettyData, as: UTF8.self)
    let compact = String(decoding: compactData, as: UTF8.self)
    let summary: String
    if let dict = obj as? [String: Any] {
      summary = "对象 · \(dict.count) 个键"
    } else if let arr = obj as? [Any] {
      summary = "数组 · \(arr.count) 项"
    } else {
      summary = "合法 JSON 值"
    }
    return [
      CommandCandidateItem(
        id: "json.pretty", title: previewLine(compact),
        subtitle: "JSON 美化（\(summary)，\(pretty.utf8.count) B）· ↩ 复制美化 · ⌘↩ 复制压缩",
        badge: "Pretty", icon: "curlybraces",
        copyValue: pretty,
        secondaryAction: .copyAlternate(value: compact, label: "复制压缩版")),
      CommandCandidateItem(
        id: "json.compact", title: previewLine(compact),
        subtitle: "JSON 压缩（\(compact.utf8.count) B）· ↩ 复制",
        badge: "Minify", icon: "arrow.right.and.line.vertical.and.arrow.left",
        copyValue: compact),
    ]
  }

  private static func exceedsJSONDepth(_ text: String, limit: Int) -> Bool {
    var depth = 0
    var inString = false
    var escaped = false
    for ch in text {
      if inString {
        if escaped {
          escaped = false
        } else if ch == "\\" {
          escaped = true
        } else if ch == "\"" {
          inString = false
        }
        continue
      }
      if ch == "\"" {
        inString = true
      } else if ch == "{" || ch == "[" {
        depth += 1
        if depth > limit { return true }
      } else if ch == "}" || ch == "]" {
        depth = max(0, depth - 1)
      }
    }
    return false
  }

  // MARK: - Timestamp

  public static func timestampCandidates(_ rawArg: String, now: Date = Date()) -> [CommandCandidateItem] {
    let trimmed = rawArg.trimmingCharacters(in: .whitespacesAndNewlines)
    let targetDate: Date
    let labelPrefix: String
    if trimmed.isEmpty || trimmed.lowercased() == "now" {
      targetDate = now
      labelPrefix = "当前时间"
    } else if let num = Double(trimmed), num.isFinite {
      let seconds = abs(num) >= 1_000_000_000_000 ? num / 1000.0 : num
      guard abs(seconds) < 253_402_300_800 else {
        return [
          CommandCandidateItem(
            id: "ts.range", title: "时间戳超出有效范围",
            subtitle: "支持 10 位秒或 13 位毫秒 Unix 时间戳", badge: "错误", icon: "exclamationmark.triangle")
        ]
      }
      targetDate = Date(timeIntervalSince1970: seconds)
      labelPrefix = abs(num) >= 1_000_000_000_000 ? "毫秒时间戳转换" : "秒时间戳转换"
    } else if let parsed = parseISODate(trimmed) {
      targetDate = parsed
      labelPrefix = "日期转时间戳"
    } else {
      return [
        CommandCandidateItem(
          id: "ts.invalid", title: "无法解析时间输入",
          subtitle: "支持 ts、ts 1700000000、ts 1700000000000 或 ISO-8601 日期",
          badge: "格式", icon: "clock")
      ]
    }

    let seconds = Int64(targetDate.timeIntervalSince1970)
    let millis = Int64((targetDate.timeIntervalSince1970 * 1000.0).rounded())
    let isoUTC = ISO8601DateFormatter().string(from: targetDate)
    let localFormatter = DateFormatter()
    localFormatter.locale = Locale(identifier: "en_US_POSIX")
    localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
    let localStr = localFormatter.string(from: targetDate)

    return [
      CommandCandidateItem(
        id: "ts.local", title: localStr,
        subtitle: "\(labelPrefix) · 本地时间 · ↩ 复制",
        badge: "Local", icon: "clock", copyValue: localStr,
        secondaryAction: .copyAlternate(value: String(seconds), label: "复制秒级时间戳")),
      CommandCandidateItem(
        id: "ts.sec", title: String(seconds),
        subtitle: "Unix 秒级时间戳（10 位）· ↩ 复制",
        badge: "秒", icon: "number", copyValue: String(seconds)),
      CommandCandidateItem(
        id: "ts.ms", title: String(millis),
        subtitle: "Unix 毫秒时间戳（13 位）· ↩ 复制",
        badge: "毫秒", icon: "number", copyValue: String(millis)),
      CommandCandidateItem(
        id: "ts.iso", title: isoUTC,
        subtitle: "ISO-8601 (UTC) · ↩ 复制",
        badge: "UTC", icon: "globe", copyValue: isoUTC),
    ]
  }

  private static func parseISODate(_ value: String) -> Date? {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = iso.date(from: value) { return d }
    iso.formatOptions = [.withInternetDateTime]
    if let d = iso.date(from: value) { return d }
    let local = DateFormatter()
    local.locale = Locale(identifier: "en_US_POSIX")
    for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
      local.dateFormat = fmt
      if let d = local.date(from: value) { return d }
    }
    return nil
  }

  // MARK: - UUID

  public static func uuidCandidates() -> [CommandCandidateItem] {
    let id = UUID()
    let lower = id.uuidString.lowercased()
    let upper = id.uuidString.uppercased()
    let compact = lower.replacingOccurrences(of: "-", with: "")
    return [
      CommandCandidateItem(
        id: "uuid.lower", title: lower,
        subtitle: "UUID v4（小写标准）· ↩ 复制 · ⌘↩ 复制大写",
        badge: "UUID", icon: "number", copyValue: lower,
        secondaryAction: .copyAlternate(value: upper, label: "复制大写")),
      CommandCandidateItem(
        id: "uuid.upper", title: upper,
        subtitle: "UUID v4（大写标准）· ↩ 复制",
        badge: "UPPER", icon: "number", copyValue: upper),
      CommandCandidateItem(
        id: "uuid.compact", title: compact,
        subtitle: "UUID v4（32 位无连字符）· ↩ 复制",
        badge: "32位", icon: "number", copyValue: compact),
    ]
  }

  // MARK: - Hash

  public static func hashCandidates(_ input: String) -> [CommandCandidateItem] {
    guard !input.isEmpty else {
      return [
        CommandCandidateItem(
          id: "hash.empty", title: "输入文本以计算 SHA-256 / SHA-512 / MD5",
          subtitle: "纯本地 CryptoKit 计算，零出网", badge: "Hash", icon: "lock.shield")
      ]
    }
    let data = Data(input.utf8)
    let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let sha512 = SHA512.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return [
      CommandCandidateItem(
        id: "hash.sha256", title: sha256,
        subtitle: "SHA-256（64 字符）· ↩ 复制",
        badge: "SHA-256", icon: "lock.shield", copyValue: sha256),
      CommandCandidateItem(
        id: "hash.md5", title: md5,
        subtitle: "MD5（32 字符，仅校验用途）· ↩ 复制",
        badge: "MD5", icon: "number", copyValue: md5),
      CommandCandidateItem(
        id: "hash.sha512", title: previewLine(sha512),
        subtitle: "SHA-512（128 字符）· ↩ 复制",
        badge: "SHA-512", icon: "lock.shield", copyValue: sha512),
    ]
  }

  // MARK: - Ephemeral Local JWT Inspector (Never Persisted, Never Sent to Gateway)

  public static func jwtCandidates(_ raw: String, now: Date = Date()) -> [CommandCandidateItem] {
    let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !token.isEmpty else {
      return [
        CommandCandidateItem(
          id: "jwt.empty", title: "粘贴 JWT 令牌以在本地内存解析",
          subtitle: "仅解析 Header / Payload，不验签、不落盘、不入历史、不出网",
          badge: "隐私", icon: "person.badge.key")
      ]
    }
    let segments = token.split(separator: ".", omittingEmptySubsequences: false)
    guard segments.count == 3,
      let headerData = decodeBase64Flexible(String(segments[0])),
      let payloadData = decodeBase64Flexible(String(segments[1])),
      let headerObj = try? JSONSerialization.jsonObject(with: headerData),
      let payloadObj = try? JSONSerialization.jsonObject(with: payloadData),
      let headerPrettyData = try? JSONSerialization.data(
        withJSONObject: headerObj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
      let payloadPrettyData = try? JSONSerialization.data(
        withJSONObject: payloadObj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    else {
      return [
        CommandCandidateItem(
          id: "jwt.invalid", title: "无效的 JWT 结构",
          subtitle: "需要 header.payload.signature 三段合法 Base64URL JSON",
          badge: "错误", icon: "exclamationmark.triangle")
      ]
    }

    let headerText = String(decoding: headerPrettyData, as: UTF8.self)
    let payloadText = String(decoding: payloadPrettyData, as: UTF8.self)
    var statusBadge = "本地解码"
    var expSummary = "无 exp 字段"
    if let payloadDict = payloadObj as? [String: Any], let exp = payloadDict["exp"] as? Double,
      exp.isFinite
    {
      let expDate = Date(timeIntervalSince1970: exp)
      let iso = ISO8601DateFormatter().string(from: expDate)
      if expDate < now {
        statusBadge = "已过期"
        expSummary = "exp: \(iso)（已过期）"
      } else {
        statusBadge = "未过期"
        expSummary = "exp: \(iso)"
      }
    }

    return [
      CommandCandidateItem(
        id: "jwt.payload", title: previewLine(payloadText.replacingOccurrences(of: "\n", with: " ")),
        subtitle: "Payload · \(expSummary) · ↩ 安全复制（不进历史）",
        badge: statusBadge, icon: "person.badge.key",
        copyValue: payloadText, isSecretTransient: true,
        secondaryAction: .copyAlternate(value: headerText, label: "复制 Header", isSecretTransient: true)),
      CommandCandidateItem(
        id: "jwt.header", title: previewLine(headerText.replacingOccurrences(of: "\n", with: " ")),
        subtitle: "Header · 仅内存展示，未验签 · ↩ 安全复制",
        badge: "Header", icon: "doc.text",
        copyValue: headerText, isSecretTransient: true),
    ]
  }

  // MARK: - Safe Bounded Recursive-Descent Calculator & Radix Converter

  public enum CalculatorError: Error, Equatable, Sendable {
    case empty
    case inputTooLong
    case syntaxError
    case divisionByZero
    case overflow
    case nestingTooDeep
  }

  public static func evaluateMathExpression(_ expression: String) throws -> Double {
    let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw CalculatorError.empty }
    guard trimmed.utf8.count <= maxCalcInputBytes else { throw CalculatorError.inputTooLong }
    let tokens = try tokenizeCalc(trimmed)
    guard !tokens.isEmpty, tokens.count <= maxCalcTokens else { throw CalculatorError.syntaxError }
    var parser = CalcParser(tokens: tokens)
    let result = try parser.parseExpression(depth: 0)
    guard parser.isAtEnd else { throw CalculatorError.syntaxError }
    guard result.isFinite else { throw CalculatorError.overflow }
    return result == 0 ? 0 : result  // Normalize -0.0 to 0.0
  }

  public static func calculatorCandidates(_ rawExpr: String) -> [CommandCandidateItem] {
    let trimmed = rawExpr.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return [
        CommandCandidateItem(
          id: "calc.empty", title: "输入数学表达式或进制字面量",
          subtitle: "示例：= 1024*768、= (3+5)^2、= 0xff、= 0b101010",
          badge: "计算器", icon: "function")
      ]
    }
    do {
      let value = try evaluateMathExpression(trimmed)
      let formatted = formatNumber(value)
      var items = [
        CommandCandidateItem(
          id: "calc.dec", title: formatted,
          subtitle: "\(trimmed) = \(formatted) · ↩ 复制结果",
          badge: "十进制", icon: "function", copyValue: formatted)
      ]
      if value.rounded(.towardZero) == value,
        value >= Double(Int64.min / 2), value <= Double(Int64.max / 2)
      {
        let intVal = Int64(value)
        let hex = intVal < 0 ? "-0x" + String(-intVal, radix: 16, uppercase: true)
          : "0x" + String(intVal, radix: 16, uppercase: true)
        let bin = intVal < 0 ? "-0b" + String(-intVal, radix: 2)
          : "0b" + String(intVal, radix: 2)
        items.append(
          CommandCandidateItem(
            id: "calc.hex", title: hex,
            subtitle: "十六进制 · ↩ 复制", badge: "Hex", icon: "number", copyValue: hex))
        if abs(intVal) <= 0xFFFF_FFFF {
          items.append(
            CommandCandidateItem(
              id: "calc.bin", title: bin,
              subtitle: "二进制 · ↩ 复制", badge: "Bin", icon: "01.square", copyValue: bin))
        }
      }
      return items
    } catch CalculatorError.divisionByZero {
      return [
        CommandCandidateItem(
          id: "calc.div0", title: "除数不能为零",
          subtitle: trimmed, badge: "错误", icon: "exclamationmark.triangle")
      ]
    } catch CalculatorError.overflow {
      return [
        CommandCandidateItem(
          id: "calc.overflow", title: "计算结果超出安全数值范围",
          subtitle: trimmed, badge: "溢出", icon: "exclamationmark.triangle")
      ]
    } catch {
      return [
        CommandCandidateItem(
          id: "calc.syntax", title: "表达式待补全或语法有误",
          subtitle: "支持 + - * / % ^ ( ) 与 0x / 0b 字面量", badge: "计算器", icon: "function")
      ]
    }
  }

  private static func formatNumber(_ value: Double) -> String {
    if value.rounded(.towardZero) == value, abs(value) < 1e15 {
      return String(Int64(value))
    }
    let formatted = String(format: "%.10g", value)
    return formatted
  }

  private enum CalcToken: Equatable {
    case number(Double)
    case plus, minus, star, slash, percent, caret
    case leftParen, rightParen
  }

  private static func tokenizeCalc(_ input: String) throws -> [CalcToken] {
    var tokens: [CalcToken] = []
    let chars = Array(input)
    var i = 0
    while i < chars.count {
      let ch = chars[i]
      if ch.isWhitespace || ch == "_" || ch == "," {
        i += 1
        continue
      }
      if ch == "0", i + 1 < chars.count, chars[i + 1] == "x" || chars[i + 1] == "X" {
        i += 2
        let start = i
        while i < chars.count, chars[i].isHexDigit || chars[i] == "_" { i += 1 }
        let raw = String(chars[start..<i]).replacingOccurrences(of: "_", with: "")
        guard !raw.isEmpty, raw.count <= 15, let v = UInt64(raw, radix: 16) else {
          throw CalculatorError.syntaxError
        }
        tokens.append(.number(Double(v)))
        continue
      }
      if ch == "0", i + 1 < chars.count, chars[i + 1] == "b" || chars[i + 1] == "B" {
        i += 2
        let start = i
        while i < chars.count, chars[i] == "0" || chars[i] == "1" || chars[i] == "_" { i += 1 }
        let raw = String(chars[start..<i]).replacingOccurrences(of: "_", with: "")
        guard !raw.isEmpty, raw.count <= 52, let v = UInt64(raw, radix: 2) else {
          throw CalculatorError.syntaxError
        }
        tokens.append(.number(Double(v)))
        continue
      }
      if ch.isNumber || ch == "." {
        let start = i
        var seenDot = (ch == ".")
        i += 1
        while i < chars.count {
          let c = chars[i]
          if c.isNumber {
            i += 1
          } else if c == "." && !seenDot {
            seenDot = true
            i += 1
          } else {
            break
          }
        }
        guard let v = Double(String(chars[start..<i])), v.isFinite else {
          throw CalculatorError.syntaxError
        }
        tokens.append(.number(v))
        continue
      }
      switch ch {
      case "+": tokens.append(.plus)
      case "-": tokens.append(.minus)
      case "*", "×": tokens.append(.star)
      case "/", "÷": tokens.append(.slash)
      case "%": tokens.append(.percent)
      case "^": tokens.append(.caret)
      case "(": tokens.append(.leftParen)
      case ")": tokens.append(.rightParen)
      default: throw CalculatorError.syntaxError
      }
      i += 1
      if tokens.count > maxCalcTokens { throw CalculatorError.syntaxError }
    }
    return tokens
  }

  private struct CalcParser {
    let tokens: [CalcToken]
    var index = 0
    var isAtEnd: Bool { index >= tokens.count }
    var current: CalcToken? { isAtEnd ? nil : tokens[index] }

    mutating func parseExpression(depth: Int) throws -> Double {
      guard depth <= BuiltInToolsEngine.maxCalcDepth else { throw CalculatorError.nestingTooDeep }
      var lhs = try parseTerm(depth: depth + 1)
      while let tok = current {
        switch tok {
        case .plus:
          index += 1
          lhs += try parseTerm(depth: depth + 1)
        case .minus:
          index += 1
          lhs -= try parseTerm(depth: depth + 1)
        default:
          return lhs
        }
        guard lhs.isFinite else { throw CalculatorError.overflow }
      }
      return lhs
    }

    private mutating func parseTerm(depth: Int) throws -> Double {
      var lhs = try parsePower(depth: depth + 1)
      while let tok = current {
        switch tok {
        case .star:
          index += 1
          lhs *= try parsePower(depth: depth + 1)
        case .slash:
          index += 1
          let rhs = try parsePower(depth: depth + 1)
          guard rhs != 0 else { throw CalculatorError.divisionByZero }
          lhs /= rhs
        case .percent:
          index += 1
          let rhs = try parsePower(depth: depth + 1)
          guard rhs != 0 else { throw CalculatorError.divisionByZero }
          lhs = lhs.truncatingRemainder(dividingBy: rhs)
        default:
          return lhs
        }
        guard lhs.isFinite else { throw CalculatorError.overflow }
      }
      return lhs
    }

    private mutating func parsePower(depth: Int) throws -> Double {
      let base = try parseUnary(depth: depth + 1)
      if current == .caret {
        index += 1
        let exp = try parsePower(depth: depth + 1)
        guard abs(exp) <= BuiltInToolsEngine.maxCalcExponent else {
          throw CalculatorError.overflow
        }
        let result = pow(base, exp)
        guard result.isFinite else { throw CalculatorError.overflow }
        return result
      }
      return base
    }

    private mutating func parseUnary(depth: Int) throws -> Double {
      guard depth <= BuiltInToolsEngine.maxCalcDepth else { throw CalculatorError.nestingTooDeep }
      if current == .plus {
        index += 1
        return try parseUnary(depth: depth + 1)
      }
      if current == .minus {
        index += 1
        return -(try parseUnary(depth: depth + 1))
      }
      return try parsePrimary(depth: depth + 1)
    }

    private mutating func parsePrimary(depth: Int) throws -> Double {
      guard let tok = current else { throw CalculatorError.syntaxError }
      switch tok {
      case .number(let v):
        index += 1
        return v
      case .leftParen:
        index += 1
        let val = try parseExpression(depth: depth + 1)
        guard current == .rightParen else { throw CalculatorError.syntaxError }
        index += 1
        return val
      default:
        throw CalculatorError.syntaxError
      }
    }
  }

  private static func previewLine(_ text: String, limit: Int = 96) -> String {
    let single = text.replacingOccurrences(of: "\n", with: " ⏎ ")
    if single.count <= limit { return single }
    return String(single.prefix(limit)) + "…"
  }
}
