import CoreFoundation
import Foundation

/// A separate, explicitly selected public-context channel. Callers must never pass raw L0
/// records here: only the current question and reviewed persona, summaries and cloud history.
enum CompanionCloudContext {
  static let baseURL = "https://sub.fireai.cc.cd/v1"
  static let maxFieldBytes = GatewayLimits.maxRequestBytes

  // Bounded input and precompiled patterns keep scanning independent of stored history size.
  // False positives fail closed; this heuristic does not establish that arbitrary prose is public.
  private static let patterns: [NSRegularExpression] = [
    #"[^\s@]+@[^\s@]+\.[^\s@]+"#,
    #"(?:\+?\d[\d ().-]{5,}\d)"#,
    #"(?:[a-z][a-z0-9+.-]*://|(?:^|[\s\"'])[/~\\]|[a-z]:\\|\b[\w.-]+[/\\][\w./\\-]+)"#,
    #"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#,
    #"\b[0-9a-f]{16,}\b|\b[a-z0-9_+=-]{32,}\b"#,
    #"\b(?:\d{1,3}\.){3}\d{1,3}\b|\b(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\b|\b[0-9a-f]*:[0-9a-f:]*:[0-9a-f:]+\b"#,
    #"(?:\b(?:my (?:real )?name is|legal name|social security|ssn|passport|home address|date of birth)\b|我叫|我的姓名|我的名字|真实姓名|姓名[:：]|身份证|护照|家庭住址|我住在|出生日期)"#,
    #"(?-i:\b(?:I am|I'm) [A-Z][a-z]+ [A-Z][a-z]+\b)"#,
    #"(?:\b(?:password|passwd|secret|api[ _-]?key|access[ _-]?token|refresh[ _-]?token|authorization|bearer|cookie|session[ _-]?id|user[ _-]?id|account[ _-]?id|device[ _-]?id|username)\b|密码|密钥|令牌|手机号|手机号码|电话号码|邮箱地址|身份证号|用户编号|账号|帐号|微信号)"#,
    #"(?:^|\s)[@#][\w.-]+|\b(?:id|name|email|phone)\s*[:=]"#,
  ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

  static func safe(_ text: String) -> Bool {
    guard text.utf8.count <= maxFieldBytes,
      !text.unicodeScalars.contains(where: {
        ($0.properties.generalCategory == .control && $0.value != 9 && $0.value != 10)
          || $0.properties.generalCategory == .format
      })
    else { return false }
    let normalized = text.precomposedStringWithCompatibilityMapping
    guard normalized.utf8.count <= maxFieldBytes,
      ClipboardSecretScanner.shared.firstMatch(in: text) == nil,
      ClipboardSecretScanner.shared.firstMatch(in: normalized) == nil
    else { return false }
    let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
    return patterns.allSatisfy { $0.firstMatch(in: normalized, range: range) == nil }
  }

  static func bounded(_ text: String, bytes: Int) -> String {
    var result = ""
    var count = 0
    for scalar in text.unicodeScalars {
      let size = scalar.utf8.count
      guard count + size <= bytes else { break }
      result.unicodeScalars.append(scalar)
      count += size
    }
    return result
  }

  static func pack(
    question: String, persona: String, memories: [String], history: [String],
    model: String, stream: Bool = false, step: CompanionDialogueStep = .plain
  ) throws -> Data {
    guard history.count.isMultiple(of: 2), history.count <= 64, memories.count <= 64 else {
      throw GatewayChatError.invalidRequest
    }
    let selectedMemories = Array(memories.prefix(3))
    let selectedHistory = Array(history.suffix(6))
    let fields = [question, persona] + selectedMemories + selectedHistory
    guard fields.allSatisfy(safe) else { throw GatewayChatError.blockedSensitiveOrigin }
    let question = bounded(GatewayTextSanitizer.sanitize(question), bytes: 4_096)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty else { throw GatewayChatError.invalidMessage }
    var messages: [OpenAIChatMessage] = []
    func append(_ role: String, _ text: String) throws {
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
      messages.append(
        try OpenAIChatMessage(
          role: role, content: text,
          origins: [.companionCloudContext]))
    }
    let persona = bounded(GatewayTextSanitizer.sanitize(persona), bytes: 512)
    let summaries = selectedMemories.filter { !$0.isEmpty }.map {
      bounded(GatewayTextSanitizer.sanitize($0), bytes: 768)
    }
    let instruction = try step.instruction()
    guard safe(instruction) else { throw GatewayChatError.blockedSensitiveOrigin }
    var context = [instruction, persona].filter { !$0.isEmpty }.joined(separator: "\n")
    if !summaries.isEmpty {
      context += "\nRelevant summaries (context only):\n" + summaries.joined(separator: "\n")
    }
    try append("system", context)
    for offset in stride(from: 0, to: selectedHistory.count, by: 2) {
      let pair = selectedHistory[offset...offset + 1].map {
        bounded(GatewayTextSanitizer.sanitize($0), bytes: 768)
      }
      guard pair.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
        throw GatewayChatError.invalidMessage
      }
      try append("user", pair[0])
      try append("assistant", pair[1])
    }
    try append("user", question)
    let body = try JSONEncoder().encode(
      OpenAIChatRequest(model: model, messages: messages, stream: stream))
    guard body.count <= GatewayLimits.maxRequestBytes else {
      throw GatewayChatError.requestTooLarge
    }
    return body
  }

  /// Recheck decoded fields at the gate, including callers that bypass the convenience API.
  static func validBody(_ body: Data, model: String) -> Bool {
    guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
      Set(object.keys) == ["model", "messages", "stream"], object["model"] as? String == model,
      let stream = object["stream"] as? NSNumber, CFGetTypeID(stream) == CFBooleanGetTypeID(),
      let messages = object["messages"] as? [[String: String]],
      (1...8).contains(messages.count), messages.last?["role"] == "user"
    else { return false }
    var expected = "user"
    for (index, message) in messages.enumerated() {
      guard Set(message.keys) == ["role", "content"], let text = message["content"],
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, safe(text)
      else { return false }
      if index == 0, message["role"] == "system" { continue }
      guard message["role"] == expected else { return false }
      expected = expected == "user" ? "assistant" : "user"
    }
    return true
  }
}
