import Foundation
import Testing

@testable import DevPilotCore

@Suite("Clipboard secret scanner", .serialized)
struct ClipboardSecretScannerTests {
  private let scanner = ClipboardSecretScanner()

  // MARK: - Rule set

  @Test func everyDeclaredRuleCompiles() {
    // Some identifiers are intentionally produced by more than one expression (stripe live/test,
    // GitHub classic/fine-grained), so compare as a set and require every case to appear.
    #expect(
      Set(scanner.ruleIdentifiers) == Set(ClipboardSecretScanner.Rule.allCases.map(\.identifier)))
    for rule in ClipboardSecretScanner.Rule.allCases {
      #expect(scanner.ruleIdentifiers.contains(rule.identifier), "rule \(rule.identifier) missing")
    }
  }

  @Test func eachRuleMatchesItsOwnCredentialShape() {
    let samples: [(ClipboardSecretScanner.Rule, String)] = [
      (
        .pemPrivateKey,
        "-----BEGIN RSA PRIVATE KEY-----\nEXAMPLEEXAMPLE\n-----END RSA PRIVATE KEY-----"
      ),
      (
        .pemBase64PrivateKey,
        "client-key-data: LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQpFWEFNUExFCg=="
      ),
      (.dsnCredentials, "postgres://exampleuser:EXAMPLE-pass-9@db.example.invalid:5432/app"),
      (.urlUserinfoPassword, "https://alice:EXAMPLEpass9@example.invalid/path"),
      (.urlUserinfoToken, "https://EXAMPLEtoken00000000000000001234@files.example.invalid/x"),
      (.bearerToken, "Authorization: Bearer EXAMPLE0000000000000000001234"),
      (.basicAuthToken, "Authorization: Basic RVhBTVBMRTpFWEFNUExFMTIzNA=="),
      (.githubToken, "token ghp_EXAMPLE0000000000000000000000AB"),
      (.gitlabToken, "token glpat-EXAMPLE0000000000000000000"),
      (.slackToken, "token xoxb-EXAMPLE-000000000000-000000000000-EXAMPLE00000000"),
      (
        .slackWebhook,
        "https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000000"
      ),
      (
        .discordWebhook,
        "https://discord.com/api/webhooks/123456789012345678/EXAMPLE0000000000000000000000000000"
      ),
      (
        .feishuWebhook,
        "https://open.feishu.cn/open-apis/bot/v2/hook/EXAMPLE0000-1111-2222-3333-EXAMPLE000000"
      ),
      (
        .dingtalkWebhook,
        "https://oapi.dingtalk.com/robot/send?access_token=EXAMPLE00000000000000000000000000000000000000"
      ),
      (
        .telegramBotToken,
        "https://api.telegram.org/bot123456789:EXAMPLE000000000000000000000000000/sendMessage"
      ),
      (.openAIKey, "OPENAI_API_KEY=sk-EXAMPLE000000000000000000000000000000000000000"),
      (.openAIKey, "OPENAI_API_KEY=sk-proj-EXAMPLE0000000000000000000000"),
      (
        .anthropicKey,
        "ANTHROPIC_API_KEY=sk-ant-api03-EXAMPLE00000000000000000000000000000000000000"
      ),
      (.stripeKey, "STRIPE_SECRET_KEY=sk_live_EXAMPLE00000000000000001234"),
      (.stripeKey, "STRIPE_WEBHOOK_SECRET=whsec_EXAMPLE0000000000000000abcd"),
      (.npmToken, "//registry.npmjs.org/:_authToken=npm_EXAMPLE0000000000000000000000000000"),
      (.pypiToken, "password = pypi-AgEIcHlwaS5vcmcEXAMPLE0000000000000000000"),
      (.huggingFaceToken, "HUGGING_FACE_HUB_TOKEN=hf_EXAMPLE00000000000000000000000000"),
      (.googleAPIKey, "GOOGLE_API_KEY=AIzaEXAMPLE0000000000000000000000000"),
      (.awsAccessKeyID, "aws_access_key_id = AKIAEXAMPLE000000000"),
      (.azureAccountKey, "AccountKey=EXAMPLEbase64PLUS+slash/0123456789EXAMPLE==;"),
      (
        .jwt,
        "Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJFWEFNUExFLTEyMyJ9.EXAMPLEsignature0000000000"
      ),
      (
        .otpauthURI,
        "otpauth://totp/Example:alice@example.invalid?secret=JBSWY3DPEHPK3PXP&issuer=Example"
      ),
      (.credentialAssignment, "DB_PASSWORD=EXAMPLEpass123"),
      (.mysqlPasswordFlag, "mysql -u root -pEXAMPLEmysql9 orders"),
      (.curlUserPassword, "curl -u alice:EXAMPLEcurl9 https://api.example.invalid/v1/status"),
      (.netrcPassword, "machine registry.example.invalid login ci password EXAMPLEnetrc9"),
    ]
    for (rule, text) in samples {
      let matched = scanner.matches(rule: rule, in: text)
      if !matched { print("EXP-03 conformance miss: \(rule.identifier) sample=\(text)") }
      #expect(matched, "rule \(rule.identifier) missed its own shape")
    }
  }

  @Test func auditLookalikesAndBareEntropyAreNotRejected() {
    let benign = [
      // The two false positives the round-1 audit measured against the old six rules.
      "The gateway supports Bearer authentication for all REST endpoints.",
      "Please deploy sk-notification-service-consumer-v2 to staging first.",
      // Bare high entropy: git SHAs, UUIDs, hex digests, base64 images.
      "3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b",
      "git rev-parse HEAD 3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b",
      "6f9a1c2e-3b4d-4e5f-8a9b-0c1d2e3f4a5b",
      "sha256: 3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b3f2a9c1b8e7d4a6f0b5c2d9e",
      "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==",
      // Ordinary URLs, including the git@ form and a short userinfo.
      "https://example.invalid/docs/api",
      "git@github.com:example-org/example-repo.git",
      "https://user@example.invalid/profile",
      "https://api.example.invalid/v1/items?page=2&sort=created",
      "https://hooks.slack.com/",
      // "token"/"password" as words and identifiers.
      "The token expired after fifteen minutes.",
      "Password reset instructions were emailed.",
      "let apiKeyField = state.apiKeyField",
      "max_tokens = 4096",
      "tokenizer: cl100k_base",
      "password: string",
      "const password = process.env.DB_PASSWORD",
      "这个接口的 token 需要每 24 小时刷新一次。",
      "| field | type |\n| --- | --- |\n| token | string |",
    ]
    for text in benign {
      #expect(scanner.firstMatch(in: text) == nil, "unexpected rejection: \(text)")
      #expect(ClipboardCapturePolicy.permitsText(text), "permitsText rejected: \(text)")
    }
  }

  @Test func crossFamilyCriticRoundOneFormsAreRejected() {
    // Exact strings from phase0-review/01-gpt-critic-l2-l4.md (CR-L2-001 and CR-L2-003).
    let rejected = [
      "password=correcthorsebatterystaple",
      "secret=longalllowercasevalue",
      "token=aaaaaaaaaaaaaaaaaaaaaaaa",
      "https://git:password@github.com/example/repo.git",
      "https://git:secret@github.com/example/repo.git",
      "https://git:EXAMPLEpass9@github.com/example/repo.git",
      "https://user:changeme@example.invalid/path",
      "postgres://alice:EXAMPLEpass9@db.example.invalid/app",
      "redis://:EXAMPLEredispass9@cache.example.invalid:6379/0",
    ]
    for text in rejected {
      #expect(!ClipboardCapturePolicy.permitsText(text), "not rejected: \(text)")
    }
    // Exact strings for CR-L2-002 and the intentional username-only allowance.
    let accepted = [
      "postgres://alice@db.example.invalid/app",
      "postgresql://alice@db.example.invalid:5432/app?sslmode=require",
      "mysql://root@mysql.example.invalid/app",
      "mongodb://mongo.example.invalid:27017/app",
      "redis://cache.example.invalid:6379/0",
      "amqp://rabbit.example.invalid:5672/",
      "https://git@github.com/example/repo.git",
      "https://user@example.invalid/profile",
    ]
    for text in accepted {
      #expect(ClipboardCapturePolicy.permitsText(text), "unexpectedly rejected: \(text)")
    }
  }

  @Test func crossFamilyCriticRoundTwoFormsAreHandled() {
    // Exact strings from the round-2 probe (CR-L2-004 and CR-L2-005).
    let rejected = [
      "password_min_length=hunter2hunter2",
      "password_strength_score=correcthorsebatterystaple",
      "secret_backend=Zx9!longsecretvalue",
      "password=example-Hunter2Hunter2",
    ]
    for text in rejected {
      #expect(!ClipboardCapturePolicy.permitsText(text), "not rejected: \(text)")
    }
    let accepted = [
      "token_expiry=3600",
      "password_min_length=12",
      "secret_backend=vault",
      "secret_backend=keychain",
      "token_expiry=1765000000",
      "secret_provider=aws_secrets_manager",
    ]
    for text in accepted {
      #expect(ClipboardCapturePolicy.permitsText(text), "unexpectedly rejected: \(text)")
    }
    // The ARN tail that motivated the original example- exemption stays accepted.
    #expect(
      ClipboardCapturePolicy.permitsText(
        "secret_arn: arn:aws:secretsmanager:us-east-1:000000000000:secret:example-AbCdEf"))
  }

  @Test func metadataAndLetterOnlyProvidersFailClosed() {
    let letters = String(repeating: "EXAMPLE", count: 6)
    for prefix in ["sk-", "sk-proj-", "sk-svcacct-", "sk-admin-", "sk-ant-"] {
      #expect(scanner.firstMatch(in: prefix + letters) != nil)
    }
    #expect(scanner.firstMatch(in: "token_mode=supersecretpass") != nil)
    #expect(scanner.firstMatch(in: "token_mode=super-secret-word") != nil)
    #expect(scanner.firstMatch(in: "token_mode=EXAMPLE_BUILD_TOKEN") != nil)
    #expect(scanner.firstMatch(in: "password_hint=production") != nil)
    #expect(scanner.firstMatch(in: "secret_name=supersecretexample") != nil)
    #expect(scanner.firstMatch(in: "password_strength_score=scorePassword") != nil)
    #expect(scanner.firstMatch(in: "password_strength_score=scorePassword(input)") == nil)
    #expect(scanner.firstMatch(in: "token_mode=production") == nil)
    #expect(scanner.firstMatch(in: "sk-notification-service-consumer-v2") == nil)
  }

  @Test func auditRegressionFormsAreRejected() {
    // The 18 of 21 synthetic forms the round-1 audit measured as missed, plus the three
    // that already worked, expressed as expressions of the required rule families.
    let rejected = [
      "aws_secret_access_key = EXAMPLEwJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
      "STRIPE_KEY=sk_live_EXAMPLE00000000000000001234",
      "GOOGLE_API_KEY=AIzaEXAMPLE0000000000000000000000000",
      "https://api.telegram.org/bot123456789:EXAMPLE000000000000000000000000000/x",
      "DB_PASSWORD=EXAMPLEpass123",
      "otpauth://totp/Example:alice?secret=JBSWY3DPEHPK3PXP",
      "curl -u alice:EXAMPLEcurl9 https://api.example.invalid",
      "mysql -u root -pEXAMPLERoot9 app",
      "machine api.example.invalid login bob password EXAMPLEnetrc9",
      "GITLAB_TOKEN=glpat-EXAMPLE0000000000000000000",
      "client-key-data: LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQpFWEFNUExFCg==",
      "{\"password\":\"EXAMPLEjsonPass01\"}",
      "https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000000",
      "https://discord.com/api/webhooks/123456789012345678/EXAMPLE0000000000000000000000000000",
      "https://open.feishu.cn/open-apis/bot/v2/hook/EXAMPLE0000-1111-2222-3333-EXAMPLE000000",
      "数据库密码：EXAMPLEpass123",
      "Server=db.example.invalid;Database=app;Uid=sa;Pwd=EXAMPLEodbcPass01;",
      "OPENAI_API_KEY=sk-proj-EXAMPLE0000000000000000000000",
      "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJFWEFNUExFLTEyMyJ9.EXAMPLEsignature0000000000",
      #"{"private_key":"-----BEGIN PRIVATE KEY-----\nMIIEEXAMPLE\n-----END PRIVATE KEY-----"}"#,
      "-----BEGIN OPENSSH PRIVATE KEY-----\nEXAMPLE\n-----END OPENSSH PRIVATE KEY-----",
      "Authorization: Bearer EXAMPLE0000000000000000001234",
      "ghp_EXAMPLE0000000000000000000000AB",
    ]
    for text in rejected {
      #expect(!ClipboardCapturePolicy.permitsText(text), "not rejected: \(text)")
    }
  }

  // MARK: - EXP-03 corpus baseline

  @Test("EXP-03 synthetic corpus recall and false-positive baseline")
  func syntheticCorpusMeetsBaseline() {
    let positives = ClipboardSecretCorpus.positives
    let negatives = ClipboardSecretCorpus.negatives
    #expect(positives.count >= 150)
    #expect(negatives.count >= 150)

    var misses: [ClipboardSecretSample] = []
    var familyTotals: [String: (hits: Int, total: Int)] = [:]
    for sample in positives {
      let matched = scanner.firstMatch(in: sample.text) != nil
      var totals = familyTotals[sample.label] ?? (hits: 0, total: 0)
      totals.total += 1
      totals.hits += matched ? 1 : 0
      familyTotals[sample.label] = totals
      if !matched { misses.append(sample) }
    }

    var falsePositives: [(sample: ClipboardSecretSample, rule: ClipboardSecretScanner.Rule)] = []
    for sample in negatives {
      if let match = scanner.firstMatch(in: sample.text) {
        falsePositives.append((sample, match.rule))
      }
    }

    let recall = 1 - Double(misses.count) / Double(positives.count)
    let falsePositiveRate = Double(falsePositives.count) / Double(negatives.count)

    let recallText = String(format: "%.4f", recall)
    let falsePositiveText = String(format: "%.4f", falsePositiveRate)
    let summary =
      "EXP-03 L1 baseline: positives=\(positives.count) recall=\(recallText)"
      + " misses=\(misses.count) | negatives=\(negatives.count)"
      + " false-positive-rate=\(falsePositiveText) false-positives=\(falsePositives.count)"
    print(summary)
    for (family, totals) in familyTotals.sorted(by: { $0.key < $1.key })
    where totals.hits < totals.total {
      print("EXP-03 rule-level miss: \(family) \(totals.hits)/\(totals.total)")
    }
    for sample in misses {
      print("EXP-03 missed sample: [\(sample.label)] \(sample.id)")
    }
    for (sample, rule) in falsePositives {
      print("EXP-03 false positive: [\(sample.label)] \(sample.id) via \(rule.identifier)")
    }

    #expect(recall >= 0.97, "recall \(recall) below 0.97")
    #expect(falsePositiveRate <= 0.02, "false positive rate \(falsePositiveRate) above 0.02")
  }

  @Test func corpusPositivesSurvivePolicyAndNegativesEnterHistory() async throws {
    // The scanner is wired into the policy, and the policy is the single gate used by the
    // controller, repository and disk loader.
    for sample in ClipboardSecretCorpus.positives {
      #expect(!ClipboardCapturePolicy.permitsText(sample.text), "policy accepted \(sample.id)")
    }
    for sample in ClipboardSecretCorpus.negatives {
      #expect(ClipboardCapturePolicy.permitsText(sample.text), "policy rejected \(sample.id)")
    }
  }

  // MARK: - Performance

  @Test func adversarialInputsStayFast() {
    let adversarial: [(String, String)] = [
      ("jwt-prefix", bulk("eyJ")),
      ("scheme-separator", bulk("://")),
      ("assignment", bulk("password=")),
      ("bearer", bulk("Bearer ")),
      ("account-key", bulk("AccountKey=")),
      ("aws-prefix", bulk("AKIA")),
      ("long-run", bulk("a")),
      ("separators", bulk("=:@.")),
      ("base64", bulk("iVBORw0KGgoAAAANSUhEUgAA")),
      ("mixed-case", bulk("AbCdEf0123456789")),
      ("url-userinfo", bulk("://EXAMPLE0000000000@")),
      ("otpauth", bulk("otpauth://")),
      ("chinese", bulk("这是普通的中文说明，没有凭据内容。")),
    ]
    let clock = ContinuousClock()
    var slowest = Duration.zero
    for (label, text) in adversarial {
      #expect(text.utf8.count <= 65_536)
      #expect(text.utf8.count >= 32_768, "\(label) is too small to be adversarial")
      let elapsed = clock.measure { _ = scanner.firstMatch(in: text) }
      slowest = max(slowest, elapsed)
      print("EXP-03 perf \(label): \(milliseconds(elapsed)) ms on 64 KiB")
      #expect(elapsed < .milliseconds(100), "\(label) took \(milliseconds(elapsed)) ms")
    }
    print("EXP-03 perf slowest input: \(milliseconds(slowest)) ms")
  }

  @Test func everyRuleStaysFastOnItsOwnAdversarialSeed() {
    let clock = ContinuousClock()
    var slowest: (ClipboardSecretScanner.Rule, Duration) = (.pemPrivateKey, .zero)
    for rule in ClipboardSecretScanner.Rule.allCases {
      let text = bulk(Self.adversarialSeed(for: rule))
      #expect(text.utf8.count <= 65_536)
      let elapsed = clock.measure { _ = scanner.matches(rule: rule, in: text) }
      if elapsed > slowest.1 {
        slowest = (rule, elapsed)
      }
      print("EXP-03 perf rule \(rule.identifier): \(milliseconds(elapsed)) ms")
      #expect(elapsed < .milliseconds(100), "\(rule.identifier) took \(milliseconds(elapsed)) ms")
    }
    print(
      "EXP-03 perf slowest single rule: \(slowest.0.identifier) \(milliseconds(slowest.1)) ms")
  }

  // MARK: - Entropy hint

  @Test func highEntropyHintIsAdvisoryAndIgnoresHexIdentifiers() {
    let base64 = String(repeating: "QWxhZGRpbjpPcGVuU2VzYW1l", count: 8)
    let token = "EXAMPLEq8Zr2LmN4pRs6TuV0wXy"
    #expect(!scanner.looksHighEntropy("normal prose about clipboard history"))
    #expect(!scanner.looksHighEntropy("3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b"))
    #expect(!scanner.looksHighEntropy("6f9a1c2e-3b4d-4e5f-8a9b-0c1d2e3f4a5b"))
    #expect(!scanner.looksHighEntropy("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"))
    #expect(!scanner.looksHighEntropy("example.invalid/path"))
    #expect(scanner.looksHighEntropy(base64))
    #expect(scanner.looksHighEntropy(token))
    // The hint must never be the reason a value is rejected.
    #expect(ClipboardCapturePolicy.permitsText(base64))
    #expect(ClipboardCapturePolicy.permitsText("payload " + base64))
  }

  // MARK: - Bounds and encoding

  @Test func scannerStopsAtTheAdoptedTextLimit() {
    let secret = "ghp_EXAMPLE0000000000000000000000AB"
    let prefix = String(repeating: "a", count: 65_536)
    #expect(scanner.firstMatch(in: prefix + secret) == nil)
    #expect(scanner.firstMatch(in: String(repeating: "a", count: 1_000) + " " + secret) != nil)
    #expect(!ClipboardCapturePolicy.permitsText(prefix + secret))
  }

  @Test func offsetsStayCorrectAfterMultibyteText() {
    let text = "会议记录：先把测试用的假 token 贴出来 Authorization: Bearer EXAMPLE0000000000000000001234 然后删掉"
    #expect(scanner.firstMatch(in: text) == .init(rule: .bearerToken))
    #expect(!ClipboardCapturePolicy.permitsText(text))
    let chineseOnly = "这是一段普通的中文说明，没有需要拦截的凭据内容，可以正常进入历史记录。"
    #expect(scanner.firstMatch(in: chineseOnly) == nil)
    #expect(ClipboardCapturePolicy.permitsText(chineseOnly))
  }

  @Test func emptyAndWhitespaceOnlyTextHasNoMatch() {
    #expect(scanner.firstMatch(in: "") == nil)
    #expect(scanner.firstMatch(in: "   \n\t  ") == nil)
    #expect(scanner.matchingRules(in: "").isEmpty)
    #expect(!ClipboardCapturePolicy.permitsText(""))
  }

  // MARK: - Helpers

  /// Repeats `unit` up to (never past) the 64 KiB adopted text limit.
  private func bulk(_ unit: String) -> String {
    var text = String(repeating: unit, count: 65_536 / max(unit.utf8.count, 1) + 2)
    while text.utf8.count > 65_536 { text.removeLast() }
    return text
  }

  private func milliseconds(_ duration: Duration) -> String {
    let components = duration.components
    let value =
      Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1_000_000_000_000_000
    return String(format: "%.2f", value)
  }

  private static func adversarialSeed(for rule: ClipboardSecretScanner.Rule) -> String {
    switch rule {
    case .pemPrivateKey: return "-----BEGIN AAAA "
    case .pemBase64PrivateKey: return "LS0tLS1CRUdJTiBSU0Eg"
    case .dsnCredentials: return "postgres://"
    case .urlUserinfoPassword: return "://u:p@"
    case .urlUserinfoToken: return "://EXAMPLE0000000000@"
    case .bearerToken: return "Bearer "
    case .basicAuthToken: return "Basic "
    case .githubToken: return "ghp_"
    case .gitlabToken: return "glpat-"
    case .slackToken: return "xoxb-"
    case .slackWebhook: return "hooks.slack.com/services/"
    case .discordWebhook: return "discord.com/api/webhooks/"
    case .feishuWebhook: return "open.feishu.cn/open-apis/bot/v2/hook/"
    case .dingtalkWebhook: return "oapi.dingtalk.com/robot/send?access_token="
    case .telegramBotToken: return "api.telegram.org/bot123456789:"
    case .openAIKey: return "sk-"
    case .anthropicKey: return "sk-ant-api03-"
    case .stripeKey: return "sk_live_"
    case .npmToken: return "npm_"
    case .pypiToken: return "pypi-AgEIcHlwaS5vcmc"
    case .huggingFaceToken: return "hf_"
    case .googleAPIKey: return "AIza"
    case .awsAccessKeyID: return "AKIA"
    case .azureAccountKey: return "AccountKey="
    case .jwt: return "eyJ"
    case .otpauthURI: return "otpauth://"
    case .credentialAssignment: return "password="
    case .mysqlPasswordFlag: return "mysql -pEXAMPLE9"
    case .curlUserPassword: return "curl -u a:EXAMPLE9 "
    case .netrcPassword: return "password EXAMPLE9 "
    }
  }
}
