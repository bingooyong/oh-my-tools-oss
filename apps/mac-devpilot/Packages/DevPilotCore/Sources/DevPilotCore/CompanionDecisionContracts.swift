import Foundation

public enum DecisionBundleKind: String, Codable, CaseIterable, Sendable {
  case intentAndBrainRouting, voiceTurnAndEmotion, privacyAndEgressAssist, memoryRerankAndPromotion
  case heartbeatInterruptionGate, computerUseRiskAndLayer, replyQualityAndSafetyReview
}

public enum DecisionDegradedReason: String, Codable, Error, Sendable {
  case none, cloudDisabledByUser, taintedByL0, nonUserLiteralOrigin, secretDetected
  case payloadTooLarge, offlineOrNetworkError, timeout, http429RateLimited, http5xxServerError
  case circuitBreakerOpen, malformedResponse, lowConfidence, egressPolicyRejected, missingCredential
  case busy, missingContext
}

public enum DecisionEngineKind: String, Codable, Sendable {
  case jevCloud, localRule, localSmallLLM
}

extension DecisionBundleKind {
  var primaryQuestion: String {
    switch self {
    case .intentAndBrainRouting: "primary_intent"
    case .voiceTurnAndEmotion: "voice_mode"
    case .privacyAndEgressAssist: "suggested_max_tier"
    case .memoryRerankAndPromotion: "rel_mem_0"
    case .heartbeatInterruptionGate: "delivery_channel"
    case .computerUseRiskAndLayer: "jev_risk_hint"
    case .replyQualityAndSafetyReview: "persona_alignment"
    }
  }
}

public struct DecisionReceipt: Codable, Equatable, Sendable {
  public let confidence: Double?
  public let requestID: UUID
  public let bundle: DecisionBundleKind
  public let engineUsed: DecisionEngineKind
  public let modelID: String
  public let region: JevRegion
  public let latencyMs: Double
  public let degradedReason: DecisionDegradedReason
  public let attempted: Bool
  public let inputTokens: Int?
  public let taintedByL0: Bool
  public let timestamp: Date
  public let priceVersion: String
  public var estimatedUSD: Double? {
    guard attempted else { return 0 }
    return inputTokens.map { Double($0) * (region == .usOnly ? 0.0462 : 0.042) / 1_000_000 }
  }
}

public enum DecisionJSONValue: Equatable, Sendable, Encodable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case object([String: Self])
  case array([Self])
  case null

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .string(let value): try c.encode(value)
    case .number(let value): try c.encode(value)
    case .bool(let value): try c.encode(value)
    case .object(let value): try c.encode(value)
    case .array(let value): try c.encode(value)
    case .null: try c.encodeNil()
    }
  }

  subscript(_ key: String) -> Self? {
    guard case .object(let fields) = self else { return nil }
    return fields[key]
  }

  func inspect(depth: Int = 0) throws {
    guard depth < 10 else { throw DecisionDegradedReason.payloadTooLarge }
    switch self {
    case .object(let fields):
      for (key, value) in fields {
        try Self.string(key).inspect(depth: depth + 1)
        try value.inspect(depth: depth + 1)
      }
    case .array(let values):
      for value in values { try value.inspect(depth: depth + 1) }
    case .string(let text):
      guard text.utf8.count <= GatewayLimits.maxRequestBytes, !text.utf8.contains(0)
      else { throw DecisionDegradedReason.payloadTooLarge }
      if LocalRuleAndLLMDecisionFallback.sensitive(text) {
        throw DecisionDegradedReason.secretDetected
      }
    case .number(let n):
      guard n.isFinite else { throw DecisionDegradedReason.missingContext }
    case .bool, .null: break
    }
  }
}

enum SystemOneQuestion: Sendable, Encodable {
  case choice(String, [String: String])
  case score(String, [String])
  case noul(String, [String: String])

  enum Key: String, CodingKey { case type, instructions, criteria }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Key.self)
    switch self {
    case .choice(let text, let options):
      try c.encode("choice", forKey: .type)
      try c.encode(text, forKey: .instructions)
      try c.encode(options, forKey: .criteria)
    case .score(let text, let levels):
      try c.encode("score", forKey: .type)
      try c.encode(text, forKey: .instructions)
      try c.encode(levels, forKey: .criteria)
    case .noul(let text, let criteria):
      try c.encode("noul", forKey: .type)
      try c.encode(text, forKey: .instructions)
      if !criteria.isEmpty { try c.encode(criteria, forKey: .criteria) }
    }
  }
}

public struct SystemOneRequest: Sendable, Encodable {
  public let model = "jev-1.14.0"
  public let state: DecisionJSONValue
  let questions: [String: SystemOneQuestion]
  public let bundle: DecisionBundleKind
  enum CodingKeys: CodingKey { case model, state, questions }

  public init(bundle: DecisionBundleKind, state: DecisionJSONValue) {
    self.bundle = bundle
    self.state = state
    questions = bundle.questions
  }

  public static func routing(_ text: String) -> Self {
    Self(
      bundle: .intentAndBrainRouting,
      state: .object([
        "turn": .object([
          "userText": .string(text), "inputModality": .string("text"),
          "activeMode": .string("companion"), "recentTopics": .array([]),
        ]),
        "capabilities": .object([
          "webSearchEnabled": .bool(false), "computerUseEnabled": .bool(false),
          "cloudBrainEnabled": .bool(false), "connectorsEnabled": .array([]),
        ]),
      ]))
  }

  public static func privacy(_ text: String) -> Self {
    Self(
      bundle: .privacyAndEgressAssist,
      state: .object([
        "payload": .object([
          "text": .string(text), "targetAction": .string("companion_chat"),
          "isQueryForWebSearch": .bool(false),
        ]),
        "policy": .object([
          "codeBaselineTier": .string("l2CloudAllowed"), "userStrictPrivacyMode": .bool(false),
        ]),
      ]))
  }

  var text: String {
    if case .string(let s) = state["turn"]?["userText"] ?? state["payload"]?["text"] { return s }
    return ""
  }

  func validatedBody() throws -> Data {
    try state.inspect()
    // Only host-constructed MVP states may cross the boundary. Never strip an
    // unaccounted-for field (e.g. recalled history) and relabel it as user input.
    switch bundle {
    case .intentAndBrainRouting:
      guard !text.isEmpty, state == Self.routing(text).state else {
        throw DecisionDegradedReason.missingContext
      }
    case .privacyAndEgressAssist:
      guard !text.isEmpty, state == Self.privacy(text).state else {
        throw DecisionDegradedReason.missingContext
      }
    case .computerUseRiskAndLayer:
      guard case .bool = state["action"]?["untrustedTextSeenRecently"],
        state["policy"]?["codeRiskFloor"] != nil
      else { throw DecisionDegradedReason.missingContext }
      throw DecisionDegradedReason.nonUserLiteralOrigin
    case .memoryRerankAndPromotion, .heartbeatInterruptionGate, .voiceTurnAndEmotion,
      .replyQualityAndSafetyReview:
      throw DecisionDegradedReason.nonUserLiteralOrigin
    }
    let bytes = try JSONEncoder().encode(self)
    guard bytes.count <= GatewayLimits.maxRequestBytes else {
      throw DecisionDegradedReason.payloadTooLarge
    }
    return bytes
  }
}

public enum SystemOneAnswer: Equatable, Sendable {
  case choice(String, Double, [String: Double])
  case score(Double, Double, [String: String], [String: Double])
  case noul(Double)

  public var confidence: Double? {
    switch self {
    case .choice(_, let confidence, _), .score(_, let confidence, _, _): confidence
    case .noul: nil
    }
  }

  private struct Wire: Decodable {
    let type: String
    let choice: String?
    let confidence, score, noul: Double?
    let probabilities: [String: Double]?
    let legend: [String: String]?
  }

  static func decode(_ data: Data, question: SystemOneQuestion) throws -> Self {
    let raw = try JSONDecoder().decode(Wire.self, from: data)
    let invalid = DecisionDegradedReason.malformedResponse
    let keys = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?.count
    if case .noul = question {
      guard keys == 2, raw.type == "noul", let p = raw.noul, (0...1).contains(p) else {
        throw invalid
      }
      return .noul(p)
    }
    guard let c = raw.confidence, (0...1).contains(c), let p = raw.probabilities,
      p.values.allSatisfy({ (0...1).contains($0) }), abs(p.values.reduce(0, +) - 1) < 0.0001
    else { throw invalid }
    switch question {
    case .choice(_, let options):
      guard keys == 4, raw.type == "choice", let value = raw.choice,
        Set(p.keys) == Set(options.keys),
        let best = p[value], best == p.values.max()
      else { throw invalid }
      return .choice(value, c, p)
    case .score(_, let levels):
      let expected = Dictionary(
        uniqueKeysWithValues: levels.enumerated().map { (String($0.offset), $0.element) })
      guard keys == 5, raw.type == "score", let value = raw.score, raw.legend == expected,
        Set(p.keys) == Set(expected.keys), (0...Double(levels.count - 1)).contains(value)
      else { throw invalid }
      let weighted = levels.indices.reduce(0.0) { $0 + Double($1) * (p[String($1)] ?? 0) }
      guard abs(value - weighted) < 0.001 else { throw invalid }
      return .score(value, c, expected, p)
    case .noul: throw invalid
    }
  }
}

public struct SystemOneResponse: Sendable {
  public let answers: [String: SystemOneAnswer]
  public let inputTokens: Int?
  public let outputTokens: Int?

  static func decode(_ bytes: Data, for request: SystemOneRequest) throws -> Self {
    try CatalogJSONPreflight.validate(
      bytes, maximumBytes: GatewayLimits.maxFrameBytes, allowFractionalNumbers: true)
    guard let raw = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      raw["model"] as? String == request.model,
      let answers = raw["answers"] as? [String: Any],
      Set(answers.keys) == Set(request.questions.keys)
    else { throw DecisionDegradedReason.malformedResponse }
    var parsed: [String: SystemOneAnswer] = [:]
    for (key, question) in request.questions {
      guard let object = answers[key] as? [String: Any] else {
        throw DecisionDegradedReason.malformedResponse
      }
      parsed[key] = try SystemOneAnswer.decode(
        JSONSerialization.data(withJSONObject: object), question: question)
    }
    var input: Int?
    var output: Int?
    if raw["usage"] != nil {
      guard let usage = raw["usage"] as? [String: Any] else {
        throw DecisionDegradedReason.malformedResponse
      }
      struct Usage: Decodable { let input_tokens, output_tokens: Int }
      let counts = try JSONDecoder().decode(
        Usage.self, from: JSONSerialization.data(withJSONObject: usage))
      guard (0...64000).contains(counts.input_tokens), counts.output_tokens >= 0
      else { throw DecisionDegradedReason.malformedResponse }
      input = counts.input_tokens
      output = counts.output_tokens
    }
    return Self(answers: parsed, inputTokens: input, outputTokens: output)
  }
}
