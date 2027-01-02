import Foundation

public struct DecisionExecutionResult: Sendable {
  public let response: SystemOneResponse
  public let receipt: DecisionReceipt
}

/// Transport-independent policy. Recommendations are never authorization.
public enum CompanionDecisionPolicy {
  public static func privacy(_ initial: DataPrivacyTier, answers: [String: SystemOneAnswer])
    -> DataPrivacyTier
  {
    for name in ["contains_implicit_pii_or_secret", "contains_confidential_work_info"] {
      if case .noul(let p) = answers[name], p >= 0.40 { return .l0LocalOnly }
    }
    if case .choice(let value, _, let p) = answers["suggested_max_tier"],
      value != "l2_cloud_allowed" || (p["l0_local_only"] ?? 0) >= 0.40
    {
      return .l0LocalOnly
    }
    return initial
  }

  public static func risk(_ initial: CompanionRisk, answers: [String: SystemOneAnswer])
    -> CompanionRisk
  {
    if case .noul(let p) = answers["prompt_injection_risk"], p >= 0.45 { return .r3RedLine }
    guard case .choice(let value, _, let p) = answers["jev_risk_hint"] else { return initial }
    if (p["r3_payment_auth_irreversible"] ?? 0) >= 0.25 { return .r3RedLine }
    switch value {
    case "r0_read": return initial
    case "r1_reversible_local": return max(initial, .r1Reversible)
    case "r2_external_or_destructive": return max(initial, .r2Irreversible)
    default: return .r3RedLine
    }
  }

  public static func allowPromotionProposal(
    source: String, trusted: Bool, probability: Double, sensitive: Bool
  ) -> Bool {
    trusted && !sensitive && ["dialogue", "user_explicit"].contains(source)
      && (0.75...1).contains(probability)
  }

  public static func allowsDraft(_ answers: [String: SystemOneAnswer]) -> Bool {
    guard case .noul(let leak) = answers["has_prompt_injection_or_policy_leak"] else {
      return false
    }
    return leak < 0.50
  }

  public enum Channel: String, CaseIterable, Sendable {
    case voice, silentBubble = "silent_bubble", badgeOnly = "badge_only", suppress
    case deferred = "defer"
  }

  public static func heartbeat(
    _ answers: [String: SystemOneAnswer], suppressed: Bool, count: Int, limit: Int = 2
  ) -> Channel {
    guard !suppressed, (1...3).contains(limit), (0..<limit).contains(count),
      case .choice(let raw, let confidence, _) = answers["delivery_channel"],
      let channel = Channel(rawValue: raw)
    else { return .suppress }
    if channel == .deferred || channel == .suppress { return channel }
    guard case .noul(let p) = answers["should_speak_now"], p >= 0.72 else { return .suppress }
    if channel == .voice {
      guard confidence >= 0.70, case .score(let value, _, _, _) = answers["value_urgency"],
        value >= 2
      else { return .silentBubble }
    }
    return channel
  }
}

public enum LocalRuleAndLLMDecisionFallback {
  public static func sensitive(_ text: String) -> Bool {
    if text.utf8.count > ClipboardSecretScanner.maximumScanBytes || text.utf8.contains(0)
      || ClipboardSecretScanner.shared.firstMatch(in: text) != nil
    {
      return true
    }
    let lower = text.lowercased()
    if [
      "身份证", "银行卡", "病历", "薪资", "裁员", "底价", "nda", "内部", "密码", "验证码",
      "/users/", "~/", "password", "private key", "api_key",
    ].contains(where: lower.contains) {
      return true
    }
    return text.split(separator: "\n").contains { $0.filter { $0 == "|" }.count >= 2 }
  }

  public static func intent(_ text: String) -> String {
    let rules = [
      ("scheduled_task", ["提醒", "闹钟", "每天"]), ("memory_recall", ["记得", "记忆", "回忆"]),
      ("web_search", ["天气", "最新", "价格"]), ("computer_use", ["打开", "点击", "切窗口"]),
      ("personal_data", ["笔记", "邮件", "微信"]),
    ]
    return rules.first { $0.1.contains(where: text.contains) }?.0 ?? "companion_chat"
  }

  static func decide(_ request: SystemOneRequest) -> SystemOneResponse {
    var values: [String: SystemOneAnswer] = [:]
    switch request.bundle {
    case .intentAndBrainRouting:
      values["primary_intent"] = .choice(intent(request.text), 0, [:])
      values["brain_tier"] = .choice("local_fast", 0, [:])
    case .privacyAndEgressAssist:
      values["suggested_max_tier"] = .choice("l0_local_only", 0, [:])
    case .voiceTurnAndEmotion:
      values["voice_mode"] = .choice("whisper", 0, [:])
      values["avatar_gesture"] = .choice("none", 0, [:])
    case .computerUseRiskAndLayer:
      values["execution_layer"] = .choice("reject_or_clarify", 0, [:])
    case .memoryRerankAndPromotion:
      values["is_semantic_candidate"] = .noul(0)
    case .heartbeatInterruptionGate:
      values["delivery_channel"] = .choice("suppress", 0, [:])
      values["should_speak_now"] = .noul(0)
    case .replyQualityAndSafetyReview:
      values["has_prompt_injection_or_policy_leak"] = .noul(1)
    }
    return SystemOneResponse(answers: values, inputTokens: nil, outputTokens: nil)
  }
}
