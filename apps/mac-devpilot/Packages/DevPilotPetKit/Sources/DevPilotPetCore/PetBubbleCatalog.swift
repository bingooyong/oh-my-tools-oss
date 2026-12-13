import Foundation

/// Immutable, compile-time localized speech bubble content.
public struct PetBubbleContent: Equatable, Sendable {
  public let tag: String
  public let text: String
  public let navigationHint: String
  public let target: PetNavigationTarget
  public let severity: PetBubbleSeverity
  public let autoShow: Bool

  public init(
    tag: String,
    text: String,
    navigationHint: String,
    target: PetNavigationTarget,
    severity: PetBubbleSeverity,
    autoShow: Bool = false
  ) {
    self.tag = tag
    self.text = text
    self.navigationHint = navigationHint
    self.target = target
    self.severity = severity
    self.autoShow = autoShow
  }
}

/// 100% compile-time template catalog.
/// Never accepts arbitrary user/log/clipboard text and never emits approval-triggering verbs.
public enum PetBubbleCatalog {
  public static let idle = PetBubbleContent(
    tag: "待机",
    text: "本机服务与环境平稳",
    navigationHint: "单击打开 MacDevPilot",
    target: .services,
    severity: .info,
    autoShow: false
  )

  public static let sleeping = PetBubbleContent(
    tag: "休眠",
    text: "空闲省电中（0 fps）",
    navigationHint: "单击唤醒",
    target: .services,
    severity: .info,
    autoShow: false
  )

  public static let workingServices = PetBubbleContent(
    tag: "运行中",
    text: "受管服务正在启动或切换",
    navigationHint: "单击查看服务状态",
    target: .services,
    severity: .info,
    autoShow: false
  )

  public static func workingAgents(count: Int) -> PetBubbleContent {
    let safeCount = max(1, count)
    return PetBubbleContent(
      tag: "AGENT",
      text: "\(safeCount) 个 Agent 正在协作执行",
      navigationHint: "单击切换到 Orca",
      target: .externalAgent,
      severity: .info,
      autoShow: false
    )
  }

  public static let externalAgentPresent = PetBubbleContent(
    tag: "ORCA",
    text: "检测到外部协作会话运行中",
    navigationHint: "单击切换到 Orca",
    target: .externalAgent,
    severity: .info,
    autoShow: false
  )

  public static let celebrating = PetBubbleContent(
    tag: "完成",
    text: "后台任务已完成",
    navigationHint: "单击查看结果",
    target: .externalAgent,
    severity: .info,
    autoShow: false
  )

  public static let breakWarning = PetBubbleContent(
    tag: "智能休息",
    text: "即将进入休息，活动一下肩颈",
    navigationHint: "单击打开休息菜单",
    target: .smartBreak,
    severity: .warning,
    autoShow: true
  )

  public static func needsApproval(
    count: Int,
    errorCount: Int = 0,
    target: PetNavigationTarget = .services
  ) -> PetBubbleContent {
    let safeCount = max(1, count)
    let safeErrors = max(0, errorCount)
    let hint: String
    switch target {
    case .externalAgent: hint = "单击切换到 Orca 查看"
    case .ports: hint = "单击前往端口面板核验"
    default: hint = "单击前往面板核验"
    }
    let text =
      safeErrors > 0
      ? "有 \(safeCount) 项待确认 · \(safeErrors) 项异常（请在面板核验）"
      : "有 \(safeCount) 项操作待确认（请在面板核验）"
    return PetBubbleContent(
      tag: "待确认",
      text: text,
      navigationHint: hint,
      target: target,
      severity: .warning,
      autoShow: true
    )
  }

  public static func combinedErrors(
    serviceCount: Int,
    portCount: Int,
    agentCount: Int,
    target: PetNavigationTarget
  ) -> PetBubbleContent {
    let safeService = max(0, serviceCount)
    let safePort = max(0, portCount)
    let safeAgent = max(0, agentCount)
    let nonZeroKinds = (safeService > 0 ? 1 : 0) + (safePort > 0 ? 1 : 0) + (safeAgent > 0 ? 1 : 0)
    if nonZeroKinds <= 1 {
      if safeService > 0 { return serviceUnhealthy(count: safeService) }
      if safePort > 0 { return portConflict(count: safePort) }
      return agentFailed(count: max(1, safeAgent))
    }
    var parts: [String] = []
    if safeService > 0 { parts.append("\(safeService) 个服务异常") }
    if safePort > 0 { parts.append("\(safePort) 个端口冲突") }
    if safeAgent > 0 { parts.append("\(safeAgent) 个 Agent 异常") }
    let total = safeService + safePort + safeAgent
    let hint: String
    switch target {
    case .ports: hint = "单击查看端口面板"
    case .externalAgent: hint = "单击切换到 Orca 查看"
    default: hint = "单击查看服务面板"
    }
    return PetBubbleContent(
      tag: "多项异常",
      text: "共 \(total) 项异常（\(parts.joined(separator: " · "))）",
      navigationHint: hint,
      target: target,
      severity: .error,
      autoShow: false
    )
  }

  public static func serviceUnhealthy(count: Int) -> PetBubbleContent {
    let safeCount = max(1, count)
    return PetBubbleContent(
      tag: "服务异常",
      text: "有 \(safeCount) 个受管服务异常",
      navigationHint: "单击查看服务面板",
      target: .services,
      severity: .error,
      autoShow: false
    )
  }

  public static func portConflict(count: Int) -> PetBubbleContent {
    let safeCount = max(1, count)
    return PetBubbleContent(
      tag: "端口冲突",
      text: "发现 \(safeCount) 个端口占用冲突",
      navigationHint: "单击查看端口面板",
      target: .ports,
      severity: .error,
      autoShow: false
    )
  }

  public static func agentFailed(count: Int) -> PetBubbleContent {
    let safeCount = max(1, count)
    return PetBubbleContent(
      tag: "任务异常",
      text: "有 \(safeCount) 个外部 Agent 任务失败",
      navigationHint: "单击切换到 Orca 查看",
      target: .externalAgent,
      severity: .error,
      autoShow: false
    )
  }

  public static func secretBlocked(ruleID: String, count: Int) -> PetBubbleContent {
    let label = ruleLabel(for: ruleID)
    let safeCount = max(1, count)
    let text = safeCount > 1 ? "已拦截 \(label)（近 1 分钟共 \(safeCount) 次）" : "已拦截疑似凭据（\(label)）"
    return PetBubbleContent(
      tag: "密钥守卫",
      text: text,
      navigationHint: "仅显示规则类型 · 单击查看剪贴板设置",
      target: .clipboard,
      severity: .shield,
      autoShow: true
    )
  }

  /// Strips ANSI CSI sequences, ASCII/C1 control chars, and Unicode BiDi controls, clamping to 60 characters.
  public static func sanitizeDisplayLabel(_ value: String, maxLength: Int = 60) -> String {
    let strippedANSI = stripANSISequences(value)
    var result = ""
    result.reserveCapacity(min(maxLength, strippedANSI.count))
    for scalar in strippedANSI.unicodeScalars {
      let v = scalar.value
      if v < 0x20 || (0x7F...0x9F).contains(v)
        || (0x202A...0x202E).contains(v)
        || (0x2066...0x2069).contains(v)
        || v == 0x200B || v == 0x200C || v == 0x200D
        || v == 0x200E || v == 0x200F || v == 0x061C
        || v == 0x2060 || v == 0xFEFF
      {
        continue
      }
      result.unicodeScalars.append(scalar)
      if result.count >= maxLength { break }
    }
    return result.trimmingCharacters(in: .whitespaces)
  }

  private static func stripANSISequences(_ text: String) -> String {
    var output = ""
    output.reserveCapacity(text.count)
    var index = text.startIndex
    while index < text.endIndex {
      let ch = text[index]
      if ch == "\u{1B}" {
        let next = text.index(after: index)
        guard next < text.endIndex else { break }
        let introducer = text[next]
        if introducer == "[" {
          // CSI sequence: ESC [ ... final byte 0x40..0x7E
          var cursor = text.index(after: next)
          while cursor < text.endIndex {
            let scalar = text[cursor].unicodeScalars.first?.value ?? 0
            cursor = text.index(after: cursor)
            if (0x40...0x7E).contains(scalar) { break }
          }
          index = cursor
          continue
        } else if introducer == "]" || introducer == "P" || introducer == "^" || introducer == "_" {
          // OSC / DCS / PM / APC string terminated by BEL (0x07) or ST (ESC \)
          var cursor = text.index(after: next)
          while cursor < text.endIndex {
            let current = text[cursor]
            cursor = text.index(after: cursor)
            if current == "\u{07}" { break }
            if current == "\u{1B}", cursor < text.endIndex, text[cursor] == "\\" {
              cursor = text.index(after: cursor)
              break
            }
          }
          index = cursor
          continue
        }
        index = text.index(after: next)
        continue
      }
      output.append(ch)
      index = text.index(after: index)
    }
    return output
  }

  /// Compile-time allowlisted display names for `ClipboardSecretScanner.Rule` raw values.
  public static func ruleLabel(for ruleID: String) -> String {
    switch ruleID {
    case "pem-private-key", "pem-base64-private-key": "私钥 PEM"
    case "dsn-credentials": "数据库连接凭据"
    case "url-userinfo-password", "url-userinfo-token": "URL 凭据"
    case "bearer-token": "Bearer Token"
    case "basic-auth-token": "Basic 认证凭据"
    case "github-token": "GitHub Token"
    case "gitlab-token": "GitLab Token"
    case "slack-token": "Slack Token"
    case "slack-webhook": "Slack Webhook"
    case "discord-webhook": "Discord Webhook"
    case "feishu-webhook": "飞书 Webhook"
    case "dingtalk-webhook": "钉钉 Webhook"
    case "telegram-bot-token": "Telegram Bot Token"
    case "openai-key": "OpenAI 密钥"
    case "anthropic-key": "Anthropic 密钥"
    case "stripe-key": "Stripe 密钥"
    case "npm-token": "npm Token"
    case "pypi-token": "PyPI Token"
    case "huggingface-token": "Hugging Face Token"
    case "google-api-key": "Google API 密钥"
    case "aws-access-key-id": "AWS Access Key"
    case "azure-account-key": "Azure Account Key"
    case "jwt": "JWT 令牌"
    case "otpauth-uri", "otpauth-qr": "2FA 种子 / 二维码"
    case "credential-assignment": "密码 / 密钥赋值"
    case "mysql-password-flag", "curl-user-password", "netrc-password": "命令行密码凭据"
    default: "敏感凭据"
    }
  }
}
