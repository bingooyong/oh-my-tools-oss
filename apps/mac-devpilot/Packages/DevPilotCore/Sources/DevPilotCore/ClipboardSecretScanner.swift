import Foundation

/// Linear-time L1 secret guard for clipboard text.
///
/// Every rule is a pre-compiled `NSRegularExpression` whose repetitions are bounded and
/// possessive, and every rule is guarded by a cheap byte-level prefilter, so a 64 KiB input
/// cannot trigger nested-quantifier backtracking. The previous inline pattern list took 36 s
/// on a `eyJ-eyJ-eyJ-…` trap; `ClipboardSecretScannerTests` asserts < 100 ms per rule and per
/// adversarial input.
///
/// The scanner reports only the rule identifier that fired; matched bytes never leave it, so
/// callers cannot widen a secret's exposure while reporting a rejection.
///
/// Scope is deliberately narrow: provider-shaped tokens, structured credentials and URLs that
/// carry userinfo. Bare high-entropy strings (git SHAs, UUIDs, hex digests, base64 blobs) are
/// never rejected by `permitsText`; `looksHighEntropy(_:)` exists only as a non-blocking hint.
public struct ClipboardSecretScanner: Sendable {
  /// Rule identifiers. Raw values are stable strings used in tests and reports.
  public enum Rule: String, CaseIterable, Sendable {
    case pemPrivateKey = "pem-private-key"
    case pemBase64PrivateKey = "pem-base64-private-key"
    case dsnCredentials = "dsn-credentials"
    case urlUserinfoPassword = "url-userinfo-password"
    case urlUserinfoToken = "url-userinfo-token"
    case bearerToken = "bearer-token"
    case basicAuthToken = "basic-auth-token"
    case githubToken = "github-token"
    case gitlabToken = "gitlab-token"
    case slackToken = "slack-token"
    case slackWebhook = "slack-webhook"
    case discordWebhook = "discord-webhook"
    case feishuWebhook = "feishu-webhook"
    case dingtalkWebhook = "dingtalk-webhook"
    case telegramBotToken = "telegram-bot-token"
    case openAIKey = "openai-key"
    case anthropicKey = "anthropic-key"
    case stripeKey = "stripe-key"
    case npmToken = "npm-token"
    case pypiToken = "pypi-token"
    case huggingFaceToken = "huggingface-token"
    case googleAPIKey = "google-api-key"
    case awsAccessKeyID = "aws-access-key-id"
    case azureAccountKey = "azure-account-key"
    case jwt = "jwt"
    case otpauthURI = "otpauth-uri"
    case credentialAssignment = "credential-assignment"
    case mysqlPasswordFlag = "mysql-password-flag"
    case curlUserPassword = "curl-user-password"
    case netrcPassword = "netrc-password"

    public var identifier: String { rawValue }
  }

  /// A match result carries the rule only, never the matched text.
  public struct Match: Equatable, Sendable {
    public let rule: Rule

    public init(rule: Rule) {
      self.rule = rule
    }
  }

  /// Same bound as `ClipboardCapturePolicy.maximumTextBytes`; the scanner never reads more.
  public static let maximumScanBytes = 65_536

  public static let shared = ClipboardSecretScanner()

  /// Pre-run filters. A byte search is an order of magnitude cheaper than a regex scan, and
  /// `String.range(of:)` is grapheme-cluster based, so literal checks run on UTF-8 bytes.
  private enum Gate: Sendable {
    case none
    /// Any one of these byte strings must appear. Gates are case-sensitive and chosen so the
    /// substring is present whenever the (case-insensitive) expression can match.
    case any([Data])
    /// `key = value` needs one of `=`, `:` or the full-width `：`.
    case assignmentDelimiter
  }

  private struct CompiledRule: Sendable {
    let rule: Rule
    let expression: NSRegularExpression
    let gate: Gate
    /// Capture group holding the candidate value, when the rule validates its shape.
    let valueGroup: Int?
    /// Capture group holding a credential *name* (assignment and URL-userinfo rules only).
    let nameGroup: Int?
    /// `(name, value, precedingCharacter)` shape check. `name` is empty when the rule has no
    /// name group; the preceding character distinguishes an assignment from a path segment.
    let validate: (@Sendable (String, String, Character?) -> Bool)?
  }

  /// One prepared scan: the bounded text, its UTF-16 range and its UTF-8 bytes.
  private struct ScanText: Sendable {
    let text: String
    let range: NSRange
    let bytes: Data
  }

  private let rules: [CompiledRule]

  public init() {
    rules = Self.buildRules()
  }

  /// Rule identifiers in evaluation order; used by tests to prove every rule compiled.
  public var ruleIdentifiers: [String] { rules.map(\.rule.identifier) }

  /// First rule that matches, or `nil`. Callers use this as the accept/reject gate.
  public func firstMatch(in text: String) -> Match? {
    guard let scan = Self.prepare(text) else { return nil }
    for rule in rules where ruleMatches(rule, in: scan) {
      return Match(rule: rule.rule)
    }
    return nil
  }

  /// Every rule that matches, in evaluation order. Diagnostic use only.
  public func matchingRules(in text: String) -> [Rule] {
    guard let scan = Self.prepare(text) else { return [] }
    return rules.filter { ruleMatches($0, in: scan) }.map(\.rule)
  }

  /// True when one specific rule matches. Used by the corpus report and the per-rule
  /// performance gate so a rule cannot hide behind a neighbouring rule's match.
  func matches(rule: Rule, in text: String) -> Bool {
    guard let scan = Self.prepare(text) else { return false }
    let candidates = rules.filter { $0.rule == rule }
    guard !candidates.isEmpty else { return false }
    return candidates.contains { ruleMatches($0, in: scan) }
  }

  /// Non-blocking hint for the UI. Never used by `permitsText`.
  ///
  /// Returns true for a token-ish run of at least 24 characters that carries both letters and
  /// digits, is not pure hex (SHA/UUID-like), and reaches 4 bits of Shannon entropy per
  /// character. Base64 image payloads can return true; nothing is rejected because of it.
  public func looksHighEntropy(_ text: String) -> Bool {
    let bounded = Self.bounded(text)
    var runStart = bounded.startIndex
    var index = bounded.startIndex
    while index <= bounded.endIndex {
      let isTokenCharacter =
        index < bounded.endIndex && Self.isEntropyTokenCharacter(bounded[index])
      if isTokenCharacter {
        index = bounded.index(after: index)
        continue
      }
      if bounded.distance(from: runStart, to: index) >= 24,
        Self.hasHighEntropy(bounded[runStart..<index])
      {
        return true
      }
      guard index < bounded.endIndex else { break }
      index = bounded.index(after: index)
      runStart = index
    }
    return false
  }

  // MARK: - Rule set

  private static func buildRules() -> [CompiledRule] {
    let rules: [CompiledRule?] = [
      // Private keys: PEM headers and PGP blocks. The header set is an explicit alternation so
      // there is no nested repetition, and the base64 form used by kubeconfig is separate.
      compiled(
        .pemPrivateKey,
        #"-----BEGIN (?:(?:RSA|DSA|EC|OPENSSH|ENCRYPTED|PGP) )?PRIVATE KEY(?: BLOCK)?-----"#,
        options: [.caseInsensitive], anyOf: ["PRIVATE KEY", "private key"]),
      compiled(
        .pemBase64PrivateKey,
        // base64 of "-----BEGIN RSA|EC|PRIVATE|OPENSSH|ENCRYPTED PRIVATE KEY"; certificates
        // (BDRV…), public keys (BQVU…) and other base64 blobs are deliberately excluded.
        #"\bLS0tLS1CRUdJTi(?:BSU0Eg|BFQy|BQU|BPUE|BFTk)[A-Za-z0-9+/]{8,}={0,2}"#,
        literal: "LS0tLS1CRUdJTi"),

      // Connection strings and URL userinfo. A bare `scheme://host` never matches; a password
      // form is always a credential, and a username-only form only when it is long and
      // token-shaped (so `https://git@github.com` stays ordinary).
      compiled(
        .dsnCredentials,
        #"(?i)\b(?:postgres(?:ql)?|mysql|mariadb|mongodb(?:\+srv)?|redis|rediss|amqp|amqps)://"#
          + #"(?:[^\s"'`<>/?#@:]{0,64}:[^\s"'`<>/?#@]{1,256}@"#
          + #"|(?=[A-Za-z0-9._~%+-]{16,77}@)[A-Za-z0-9._~%+-]{16,77}@)"#,
        literal: "://"),
      compiled(
        .urlUserinfoPassword,
        // Every colon-form userinfo is a credential, even when the password reads like the word
        // "password" or "secret": a literal value there is exactly what a placeholder URL leaks.
        #"://([^\s/?#@:]{0,64}):([^\s/?#@]{1,256})@"#,
        literal: "://"),
      compiled(
        .urlUserinfoToken,
        #"://([A-Za-z0-9._~%+-]{16,77})@"#,
        literal: "://", valueGroup: 1,
        validate: { _, value, _ in containsDigit(value) }),

      // Authorization header values. `Bearer authentication` and `Basic authentication` are
      // English, not credentials: the token must be 16+ token characters and carry a digit or
      // padding. Hyphens are part of base64url bearer tokens, so they are accepted here.
      compiled(
        .bearerToken,
        #"\bBearer[ \t]+([A-Za-z0-9_.~+/=\-]{16,4096}+)"#,
        options: [.caseInsensitive], anyOf: ["earer", "EARER"],
        valueGroup: 1,
        // A digit, or a long hyphen-free token run, is the token signal; a hyphenated English
        // phrase after "Bearer " must stay prose.
        validate: { _, value, _ in
          containsDigit(value) || (value.count >= 40 && !value.contains("-"))
        }),
      compiled(
        .basicAuthToken,
        #"\bBasic[ \t]+([A-Za-z0-9+/=]{16,1024}+)"#,
        options: [.caseInsensitive], anyOf: ["asic", "ASIC"],
        valueGroup: 1,
        // Base64 of `user:1234` contains no digits, so padding also counts as a token signal.
        validate: { _, value, _ in containsDigit(value) || value.contains("=") }),

      // Provider tokens. Each prefix is distinctive on its own, so these rules need no
      // digit heuristic (which also keeps `sk-notification-service-consumer-v2` out: the
      // dash-free 32+ body cannot match). There is no `EXAMPLE`-marker exemption and no
      // AWS-docs-style allowlist: synthetic values such as `sk-proj-EXAMPLEabc…` match exactly
      // like live keys, which is why the corpus can use EXAMPLE markers safely.
      // `github_pat_` does not contain the substring "gh", so the fine-grained form needs its
      // own expression and prefilter. Both report the same rule identifier.
      compiled(.githubToken, #"\bgh[pousr]_[A-Za-z0-9]{20,255}+"#, literal: "gh"),
      compiled(.githubToken, #"\bgithub_pat_[A-Za-z0-9_]{20,255}+"#, literal: "github_pat_"),
      compiled(.gitlabToken, #"\bglpat-[A-Za-z0-9_-]{20,255}+"#, literal: "glpat-"),
      compiled(.slackToken, #"\bxox[baprse]-[A-Za-z0-9-]{10,255}+"#, literal: "xox"),
      compiled(
        .openAIKey,
        #"(?<![A-Za-z0-9_-])sk-(?:[A-Za-z0-9]{32,200}+|(?:proj|svcacct|admin)-[A-Za-z0-9_-]{20,300}+)"#,
        literal: "sk-"),
      compiled(
        .anthropicKey,
        #"(?<![A-Za-z0-9_-])sk-ant-(?:api[0-9]{2}-|admin[0-9]{2}-)?[A-Za-z0-9_-]{20,300}+"#,
        literal: "sk-ant-"),
      compiled(
        .stripeKey,
        #"(?<![A-Za-z0-9_])(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,200}+"#,
        anyOf: ["_live_", "_test_"]),
      compiled(
        .stripeKey, #"(?<![A-Za-z0-9_])whsec_[A-Za-z0-9+/=]{20,255}+"#, literal: "whsec_"),
      compiled(.npmToken, #"\bnpm_[A-Za-z0-9]{30,200}+"#, literal: "npm_"),
      compiled(.pypiToken, #"\bpypi-AgEIcHlwaS5vcmc[A-Za-z0-9_-]{20,300}+"#, literal: "pypi-"),
      compiled(.huggingFaceToken, #"\bhf_[A-Za-z0-9]{30,200}+"#, literal: "hf_"),
      compiled(.googleAPIKey, #"(?<![A-Za-z0-9_-])AIza[0-9A-Za-z_-]{30,45}"#, literal: "AIza"),
      compiled(
        .awsAccessKeyID,
        #"\b(?:AKIA|ASIA|ABIA|ACCA|AGPA|AIDA|AIPA|ANPA|ANVA|APKA|AROA)[A-Z0-9]{16}\b"#,
        literal: "A"),
      compiled(
        .azureAccountKey,
        #"(?i)\baccount[_-]?key[ \t]{0,4}=[ \t]{0,4}[A-Za-z0-9+/]{16,}={0,2}"#,
        literal: "ccount"),

      // JWTs. Header and payload runs are bounded and possessive: the previous pattern was
      // quadratic on `eyJ-eyJ-eyJ…` (36 s for 64 KiB). Bounds cover real-world JWTs.
      compiled(
        .jwt,
        #"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{6,128}+\.eyJ[A-Za-z0-9_-]{6,4096}+\.(?:[A-Za-z0-9_-]{8,8192}+)?"#,
        literal: "eyJ"),

      // Webhook URLs. Host plus path fingerprint, so a bare host mention stays ordinary.
      compiled(
        .slackWebhook,
        #"hooks\.slack\.com/services/[A-Za-z0-9_/-]{8,200}"#,
        options: [.caseInsensitive], literal: "hooks.slack.com"),
      compiled(
        .discordWebhook,
        #"discord(?:app)?\.com/api/webhooks/[0-9]{8,32}/[A-Za-z0-9_-]{20,200}"#,
        options: [.caseInsensitive], literal: "discord"),
      compiled(
        .feishuWebhook,
        #"open\.(?:feishu\.cn|larksuite\.com)/open-apis/bot/v2/hook/[A-Za-z0-9_-]{8,200}"#,
        options: [.caseInsensitive], literal: "open."),
      compiled(
        .dingtalkWebhook,
        #"oapi\.dingtalk\.com/robot/send\?access_token=[A-Za-z0-9]{16,200}"#,
        options: [.caseInsensitive], literal: "dingtalk.com"),
      compiled(
        .telegramBotToken,
        #"api\.telegram\.org/bot[0-9]{6,12}:[A-Za-z0-9_-]{20,200}"#,
        options: [.caseInsensitive], literal: "api.telegram.org"),

      // TOTP seeds are always a credential; a bare scheme mention is not a URI.
      compiled(
        .otpauthURI, #"otpauth://[^\s"'<>]{8,2048}"#, options: [.caseInsensitive],
        literal: "otpauth"),

      // key = value / key: value. The pattern proposes a name and a value; the Swift
      // validators decide whether this is a credential or a type, placeholder, expression or
      // documentation line. `=` is excluded from the value body so a run of `a=a=a=…` cannot
      // rescan a long value at every offset, and `(?:=+)?` keeps base64 padding visible.
      compiled(
        .credentialAssignment,
        #"(?<![A-Za-z0-9_.])([A-Za-z_\u4e00-\u9fa5][A-Za-z0-9_.\-\u4e00-\u9fa5]{0,63})"#
          + #"["']?[ \t]{0,4}[:=：][ \t]{0,4}["']?([^\s"',;()\[\]{}<>`\\&?#|:=]{8,256})(?:=+)?"#,
        gate: .assignmentDelimiter, nameGroup: 1, valueGroup: 2,
        validate: { name, value, preceding in
          isAssignmentCredential(name: name, value: value, preceding: preceding)
        }),

      // Command-line credentials: `mysql -p…`, `curl -u user:…`, and `.netrc` password lines.
      compiled(
        .mysqlPasswordFlag,
        #"(?i)\b(?:mysql|mysqldump|mariadb)\b[^\n]{0,120}?\s-p([^\s"']{4,256}+)"#,
        literal: "-p", valueGroup: 1,
        validate: { _, value, _ in containsDigit(value) && containsLetter(value) }),
      compiled(
        .curlUserPassword,
        #"(?i)\bcurl\b[^\n]{0,120}?\s-u[ \t]+[A-Za-z0-9._-]{1,64}:([^\s"']{6,256}+)"#,
        literal: "curl", valueGroup: 1,
        validate: { _, value, _ in containsDigit(value) }),
      compiled(
        .netrcPassword,
        #"(?i)(?<![A-Za-z])password[ \t]+([^\s"']{8,256}+)"#,
        literal: "password", valueGroup: 1,
        validate: { _, value, _ in containsDigit(value) && containsLetter(value) }),
    ]
    return rules.compactMap { $0 }
  }

  private static func compiled(
    _ rule: Rule, _ pattern: String, options: NSRegularExpression.Options = [],
    literal: String? = nil, anyOf literals: [String] = [], gate: Gate = .none,
    nameGroup: Int? = nil, valueGroup: Int? = nil,
    validate: (@Sendable (String, String, Character?) -> Bool)? = nil
  ) -> CompiledRule? {
    guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else {
      return nil
    }
    let resolvedGate: Gate
    if let literal {
      resolvedGate = .any([Data(literal.utf8)])
    } else if !literals.isEmpty {
      resolvedGate = .any(literals.map { Data($0.utf8) })
    } else {
      resolvedGate = gate
    }
    return CompiledRule(
      rule: rule, expression: expression, gate: resolvedGate,
      valueGroup: valueGroup, nameGroup: nameGroup, validate: validate)
  }

  // MARK: - Matching

  private func ruleMatches(_ compiled: CompiledRule, in scan: ScanText) -> Bool {
    switch compiled.gate {
    case .none:
      break
    case .any(let needles):
      guard needles.contains(where: { scan.bytes.range(of: $0) != nil }) else { return false }
    case .assignmentDelimiter:
      let delimiters = [Data("=".utf8), Data(":".utf8), Data("：".utf8)]
      guard delimiters.contains(where: { scan.bytes.range(of: $0) != nil }) else { return false }
    }
    guard let validate = compiled.validate, let valueGroup = compiled.valueGroup else {
      return compiled.expression.firstMatch(in: scan.text, range: scan.range) != nil
    }
    var matched = false
    compiled.expression.enumerateMatches(in: scan.text, range: scan.range) { match, _, stop in
      guard let match, let value = Self.substring(scan.text, match, group: valueGroup) else {
        return
      }
      let name = compiled.nameGroup.flatMap { Self.substring(scan.text, match, group: $0) } ?? ""
      let preceding = Self.precedingCharacter(scan.text, matchRange: match.range(at: 0))
      guard validate(name, value, preceding) else { return }
      matched = true
      stop.pointee = true
    }
    return matched
  }

  private static func prepare(_ text: String) -> ScanText? {
    let bounded = bounded(text)
    guard !bounded.isEmpty else { return nil }
    return ScanText(
      text: bounded,
      range: NSRange(bounded.startIndex..<bounded.endIndex, in: bounded),
      bytes: Data(bounded.utf8))
  }

  private static func precedingCharacter(_ text: String, matchRange: NSRange) -> Character? {
    guard let range = Range(matchRange, in: text), range.lowerBound > text.startIndex else {
      return nil
    }
    return text[text.index(before: range.lowerBound)]
  }

  private static func substring(
    _ text: String, _ match: NSTextCheckingResult, group: Int
  ) -> String? {
    guard group < match.numberOfRanges else { return nil }
    let range = match.range(at: group)
    guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
    return String(text[swiftRange])
  }

  private static func bounded(_ text: String) -> String {
    guard text.utf8.count > maximumScanBytes else { return text }
    return String(decoding: text.utf8.prefix(maximumScanBytes), as: UTF8.self)
  }

  // MARK: - Shape helpers

  private static func containsDigit(_ value: String) -> Bool {
    value.contains(where: { $0.isNumber })
  }

  private static func containsLetter(_ value: String) -> Bool {
    value.contains(where: { $0.isLetter })
  }

  // MARK: - Credential name and value validation

  private static let credentialNameWords: Set<String> = [
    "password", "passwd", "pwd", "passphrase", "secret", "secrets", "token",
    "credential", "credentials", "apikey", "apisecret", "accesskey", "secretkey",
    "privatekey", "accountkey", "clientsecret", "accesstoken", "refreshtoken",
    "authtoken", "bearertoken", "sessiontoken", "masterkey", "signingkey",
  ]

  private static let credentialNamePairs: Set<String> = [
    "apikey", "apisecret", "accesskey", "secretkey", "privatekey", "accountkey",
    "clientsecret", "accesstoken", "refreshtoken", "authtoken", "bearertoken",
    "sessiontoken", "secretaccesskey", "masterkey", "signingkey",
  ]

  private static let credentialNameSuffixes = [
    "password", "passwd", "passphrase", "pwd", "secret", "token", "apikey",
    "accesskey", "privatekey", "accountkey", "credential", "credentials",
  ]

  /// Qualifiers that turn a credential-shaped name into pagination or telemetry plumbing, so
  /// `next_page_token` and `trace_token` stay ordinary while `github_token` is a credential.
  private static let nonSecretQualifiers: Set<String> = [
    "page", "next", "cursor", "continuation", "pagination", "request", "trace", "span",
    "correlation", "idempotency",
  ]

  /// Trailing name segments that describe a credential rather than hold it: `token_expiry`,
  /// `secret_backend`, `password_min_length` and `api_key_env_var` are configuration metadata.
  /// These words are never credential words themselves, so `secret_key` and `private_key` stay
  /// credentials while `secret_name` and `token_budget` do not.
  private static let nonSecretNameSuffixes: Set<String> = [
    "name", "names", "type", "types", "kind", "mode", "modes", "url", "uri", "path", "paths",
    "endpoint", "host", "port", "header", "headers", "field", "fields", "label", "labels",
    "hint", "help", "description", "desc", "docs", "doc", "policy", "policies", "format",
    "pattern", "prefix", "suffix", "id", "ids", "index", "count", "counts", "limit", "length",
    "size", "width", "height", "age", "days", "seconds", "minutes", "hours", "ms", "ttl",
    "timeout", "interval", "expiry", "expires", "expiration", "enabled", "required", "version",
    "algorithm", "backend", "provider", "store", "storage", "source", "env", "var", "variable",
    "file", "files", "dir", "folder", "mapping", "budget", "quota", "capacity", "rate", "usage",
    "hash", "digest", "salt", "template", "placeholder", "prompt", "message", "text",
    "score", "strength", "entropy", "complexity", "quality", "rating",
  ]

  /// True when the match is a credential assignment rather than a path segment of an ARN or a
  /// URL (`arn:aws:…:secret:example-AbCdEf`). The `.npmrc` form `:_authToken=` keeps working
  /// because its name starts with an underscore.
  static func isAssignmentCredential(name: String, value: String, preceding: Character?) -> Bool {
    if preceding == ":", !name.hasPrefix("_") { return false }
    guard isCredentialName(name), isCredentialValue(value) else { return false }
    // A metadata-shaped name (`token_expiry`, `secret_backend`, `password_min_length`) is
    // configuration when the value is obviously configuration; a passphrase under such a name is
    // still a credential.
    if isMetadataName(name) { return !isConfigurationValue(value) }
    return true
  }

  /// Names such as `password`, `DB_PASSWORD`, `aws_secret_access_key`, `OPENAI_API_KEY`,
  /// `client_secret`, `apiKey` and `密码` are credentials; `tokenizer`, `max_tokens`,
  /// `sort_key`, `apiKeyField` and `passwordHash` are not.
  static func isCredentialName(_ rawName: String) -> Bool {
    if rawName.contains("密码") || rawName.contains("口令") || rawName.contains("令牌") {
      return true
    }
    let lowered = rawName.lowercased()
    let segments = lowered.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." })
      .map(String.init)
    guard !segments.isEmpty else { return false }
    for index in segments.indices {
      let segment = segments[index]
      guard credentialNameWords.contains(segment) else { continue }
      if index > 0 && nonSecretQualifiers.contains(segments[index - 1]) { continue }
      return true
    }
    if credentialNamePairs.contains(segments.joined()) { return true }
    if segments.count > 1 {
      for index in 1..<segments.count
      where credentialNamePairs.contains(segments[index - 1] + segments[index]) {
        return true
      }
    }
    // CamelCase names collapse into one segment, so fall back to a strong suffix match.
    guard segments.count == 1 else { return false }
    return credentialNameSuffixes.contains { lowered.hasSuffix($0) }
  }

  /// True when the name's trailing segment describes a credential instead of holding it.
  static func isMetadataName(_ rawName: String) -> Bool {
    let lowered = rawName.lowercased()
    let segments = lowered.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." })
      .map(String.init)
    guard let lastSegment = segments.last else { return false }
    if nonSecretNameSuffixes.contains(lastSegment) { return true }
    return segments.count == 1 && nonSecretNameSuffixes.contains { lowered.hasSuffix($0) }
  }

  /// A metadata-shaped credential name is only exempt when its value is obviously configuration:
  /// a number, a duration, a boolean, or a short enum-like identifier. Passphrases such as
  /// `hunter2hunter2`, `correcthorsebatterystaple` and `Zx9!longsecretvalue` stay sensitive.
  static func isConfigurationValue(_ rawValue: String) -> Bool {
    let value = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    guard (1...32).contains(value.count) else { return false }
    let lowered = value.lowercased()
    if ["true", "false", "yes", "no", "on", "off", "null", "nil", "none", "enabled", "disabled"]
      .contains(lowered)
    {
      return true
    }
    if value.allSatisfy({ $0.isNumber || $0 == "." }), value.contains(where: { $0.isNumber }) {
      return true
    }
    if isDurationValue(lowered) { return true }
    var hasSeparator = false
    var hasLetter = false
    var hasDigit = false
    for character in value {
      if character == "-" || character == "_" {
        hasSeparator = true
      } else if character.isLetter {
        hasLetter = true
      } else if character.isNumber {
        hasDigit = true
      } else {
        return false
      }
    }
    if hasDigit && hasLetter && !hasSeparator { return false }
    if !hasSeparator {
      // Single unseparated words under a metadata name must be known configuration terms
      // or camelCase code identifiers (e.g. scorePassword), not arbitrary passphrases
      // such as `token_mode=supersecretpass`.
      let knownConfigWords: Set<String> = [
        "development", "production", "staging", "automatic", "keychain", "vault",
        "strict", "relaxed", "local", "remote", "memory", "disk", "default",
        "bearer", "basic", "oauth", "jwt", "manual", "auto", "daily", "weekly", "monthly",
      ]
      if knownConfigWords.contains(lowered) { return true }
      // Allow camelCase function/symbol names (internal uppercase after lowercase, e.g. scorePassword)
      // when pure ASCII letters of modest length.
      if value.count <= 24, !hasDigit,
        let first = value.first, first.isLowercase,
        value.dropFirst().contains(where: { $0.isUppercase }),
        value.allSatisfy({ $0.isLetter })
      {
        return true
      }
      return false
    }
    return hasLetter || hasDigit
  }

  private static func isDurationValue(_ value: String) -> Bool {
    for unit in ["ms", "s", "m", "h", "d", "w"] where value.hasSuffix(unit) {
      let number = String(value.dropLast(unit.count))
      if !number.isEmpty,
        number.allSatisfy({ $0.isNumber || $0 == "." }),
        number.contains(where: { $0.isNumber })
      {
        return true
      }
    }
    return false
  }

  private static let placeholderValues: Set<String> = [
    "changeme", "changeit", "change_me", "placeholder", "example", "examples",
    "password", "passwd", "secret", "token", "redacted", "dummy", "testing",
    "string", "number", "integer", "boolean", "object", "array", "null", "nil",
    "none", "true", "false", "undefined", "required", "optional", "todo", "fixme",
    "notset", "unset", "empty", "yourpassword", "your_password", "your-secret",
    "your_secret", "your-token", "your_token", "insert-password", "enter-password",
  ]

  private static let propertyChainPattern = try? NSRegularExpression(
    pattern: #"^[A-Za-z_$][A-Za-z0-9_$]{0,63}(?:\.[A-Za-z_$][A-Za-z0-9_$]{0,63}){1,8}$"#)

  /// Value shape test for `key = value` and `.netrc` rules.
  ///
  /// Any value that is not an explicit placeholder, expression, path or URL is treated as
  /// sensitive once it meets the length bound. That deliberately includes all-lowercase
  /// passphrases such as `correcthorsebatterystaple`: shape heuristics (digit, symbol, mixed
  /// case) let those through, and a passphrase has no required shape.
  static func isCredentialValue(_ rawValue: String) -> Bool {
    let value = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    guard value.utf8.count >= 8, value.utf8.count <= 256 else { return false }
    let lowered = value.lowercased()
    if placeholderValues.contains(lowered) { return false }
    guard let firstCharacter = value.first else { return false }
    if "<$%{([/-\\`".contains(firstCharacter) { return false }
    if value.contains("://") { return false }
    if value.allSatisfy({ character in
      character == "x" || character == "X" || character == "*" || character == "."
        || character == "0" || character == "-" || character == "_"
    }) {
      // Mask and filler runs (`********`, `xxxxxxxx`, `00000000`) are not secrets.
      return false
    }
    if propertyChainPattern?.firstMatch(
      in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)) != nil
    {
      // `process.env.API_KEY_2`, `self.config.token` and similar property chains are code.
      return false
    }
    return true
  }

  // MARK: - Entropy hint

  private static func isEntropyTokenCharacter(_ character: Character) -> Bool {
    character.isLetter || character.isNumber || "+/=_-".contains(character)
  }

  private static func hasHighEntropy(_ run: Substring) -> Bool {
    let characters = Array(run)
    var counts: [Character: Int] = [:]
    for character in characters {
      counts[character, default: 0] += 1
    }
    let total = Double(characters.count)
    var entropy = 0.0
    for count in counts.values {
      let probability = Double(count) / total
      entropy -= probability * log2(probability)
    }
    guard entropy >= 4.0,
      characters.contains(where: { $0.isNumber }),
      characters.contains(where: { $0.isLetter })
    else { return false }
    let isHex = characters.allSatisfy { $0.isHexDigit }
    return !isHex
  }
}
