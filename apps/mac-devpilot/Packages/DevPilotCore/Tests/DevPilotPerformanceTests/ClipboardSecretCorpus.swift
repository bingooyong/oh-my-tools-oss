import Foundation

@testable import DevPilotCore

/// One labelled sample in the EXP-03 synthetic corpus.
///
/// All values are synthetic: `EXAMPLE` markers, repeated digits and reserved `.invalid`
/// hosts. Nothing here is a live credential, and no sample reproduces a real provider
/// checksum (GitHub push protection and similar scanners treat these as fake).
struct ClipboardSecretSample: Sendable {
  let id: String
  /// Positive samples: the rule family the sample exercises. Negative samples: the
  /// look-alike category (git-sha, uuid, hash, base64, url, prose, code, chinese, markdown,
  /// config).
  let label: String
  let text: String
}

enum ClipboardSecretCorpus {
  static let positives: [ClipboardSecretSample] = positiveSamples()
  static let negatives: [ClipboardSecretSample] = negativeSamples()

  // MARK: - Synthetic value builders

  private static func awsAccessKeyID(_ suffix: String = "0") -> String {
    "AKIA" + String(("EXAMPLE" + suffix + "0000000000").prefix(16))
  }

  private static func googleAPIKey(_ suffix: String = "0") -> String {
    "AIza" + String(("EXAMPLE" + suffix + String(repeating: "0", count: 40)).prefix(35))
  }

  private static func jwt(_ payloadMarker: String) -> String {
    // Synthetic RFC 7519 shape: base64url(header).base64url(payload).base64url(signature).
    "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ\(payloadMarker)" + "In0.EXAMPLEsignature0000000000"
  }

  private static func hexDigest(seed: UInt64, length: Int) -> String {
    let alphabet = Array("0123456789abcdef")
    var state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    var result = ""
    while result.count < length {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      result.append(alphabet[Int((state >> 33) % 16)])
    }
    return result
  }

  private static func uuid(seed: UInt64) -> String {
    let value = hexDigest(seed: seed, length: 32)
    let characters = Array(value)
    return [
      String(characters[0..<8]), String(characters[8..<12]), String(characters[12..<16]),
      String(characters[16..<20]), String(characters[20..<32]),
    ].joined(separator: "-")
  }

  // MARK: - Positives

  private static func positiveSamples() -> [ClipboardSecretSample] {
    var samples: [ClipboardSecretSample] = []
    func add(_ family: ClipboardSecretScanner.Rule, _ id: String, _ text: String) {
      samples.append(ClipboardSecretSample(id: id, label: family.rawValue, text: text))
    }

    // PEM private keys.
    add(
      .pemPrivateKey, "pem-openssh-keygen",
      """
      $ ssh-keygen -t ed25519 -f ~/.ssh/example_deploy
      Generating public/private ed25519 key pair.
      -----BEGIN OPENSSH PRIVATE KEY-----
      b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
      EXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLE
      -----END OPENSSH PRIVATE KEY-----
      """)
    add(
      .pemPrivateKey, "pem-python-string",
      "config = (\n-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLE\n-----END RSA PRIVATE KEY-----\n)"
    )
    add(
      .pemPrivateKey, "pem-json-escaped",
      #"{"service_account":{"private_key":"-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQEXAMPLE\n-----END PRIVATE KEY-----\n"}}"#
    )
    add(
      .pemPrivateKey, "pem-k8s-secret-yaml",
      """
      apiVersion: v1
      kind: Secret
      metadata:
        name: example-tls
      stringData:
        tls.key: |
          -----BEGIN EC PRIVATE KEY-----
          MHcCAQEEIBEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLE
          -----END EC PRIVATE KEY-----
      """)
    add(
      .pemPrivateKey, "pem-corrupt-log",
      "2026-12-10T09:31:02Z ERROR keychain load failed: -----BEGIN ENCRYPTED PRIVATE KEY----- block is corrupt"
    )
    add(
      .pemPrivateKey, "pem-patch-diff",
      """
      diff --git a/deploy/example.pem b/deploy/example.pem
      +-----BEGIN DSA PRIVATE KEY-----
      +MIIBSwIBADCCASsGByqGSM44BAEwggEeAoGBAEXAMPLEEXAMPLEEXAMPLE
      """)

    // base64-wrapped private keys (kubeconfig form).
    add(
      .pemBase64PrivateKey, "pem-base64-kubeconfig",
      """
      apiVersion: v1
      kind: Config
      users:
      - name: example
        user:
          client-key-data: LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQpFWEFNUExFLUVYQU1QTEUtRVhBTVBMRQo=
      """)
    add(
      .pemBase64PrivateKey, "pem-base64-json",
      #"{"user":"example","client-key-data":"LS0tLS1CRUdJTiBQUklWQVRFIEtFWS0tLS0tCkVYQU1QTEUtRVhBTVBMRQo="}"#
    )
    add(
      .pemBase64PrivateKey, "pem-base64-log",
      "2026-12-10T09:31:02Z DEBUG decoded client-key-data=LS0tLS1CRUdJTiBFTkNSWVBURUQgUFJJVkFURSBLRVktLS0tLQo="
    )
    add(
      .pemBase64PrivateKey, "pem-base64-chat",
      "把这个 kubeconfig 的 client-key-data 发我：LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
    )

    // DSN and URL credentials.
    add(
      .dsnCredentials, "dsn-postgres",
      "$ psql postgres://exampleuser:EXAMPLE-password-9@db.example.invalid:5432/app")
    add(
      .dsnCredentials, "dsn-postgresql-uppercase",
      "DATABASE_URL=POSTGRESQL://exampleuser:EXAMPLE-password-9@db.example.invalid:5432/app")
    add(
      .dsnCredentials, "dsn-mysql", "mysql://root:EXAMPLERoot9@mysql.example.invalid:3306/orders")
    add(
      .dsnCredentials, "dsn-mongodb",
      "mongodb://appuser:EXAMPLEpass123@mongo.example.invalid:27017/analytics")
    add(
      .dsnCredentials, "dsn-mongodb-srv",
      "MONGODB_URI=mongodb+srv://appuser:EXAMPLEpass123@cluster.example.invalid/app")
    add(
      .dsnCredentials, "dsn-redis", "redis://:EXAMPLEredispass9@cache.example.invalid:6379/0")
    add(
      .dsnCredentials, "dsn-amqp", "amqp://guest:EXAMPLEGuest9@rabbit.example.invalid:5672/")
    add(
      .dsnCredentials, "dsn-log",
      "WARN reconnect failed for rediss://cache:EXAMPLEcache9@cache.example.invalid:6380/0")

    add(
      .urlUserinfoPassword, "url-git-clone",
      "$ git clone https://EXAMPLE-user:EXAMPLE-token-1234@git.example.invalid/team/repo.git")
    add(
      .urlUserinfoPassword, "url-curl",
      "$ curl -v https://alice:EXAMPLEalice9@proxy.example.invalid:8080/api/status")
    add(
      .urlUserinfoPassword, "url-json",
      #"{"endpoint":"https://svc:EXAMPLEsvc9@internal.example.invalid/v1/items"}"#)
    add(
      .urlUserinfoPassword, "url-chat",
      "这个测试地址带密码：https://bob:EXAMPLEbob9@staging.example.invalid/health 别外传")
    // CR-L2-003: every colon-form userinfo is a credential, including literal word passwords.
    add(
      .urlUserinfoPassword, "url-colon-git-password",
      "$ git clone https://git:password@github.com/example/repo.git")
    add(
      .urlUserinfoPassword, "url-colon-git-secret",
      "https://git:secret@github.com/example/repo.git")
    add(
      .urlUserinfoPassword, "url-colon-user-example",
      "https://user:example@example.invalid/path")
    add(
      .urlUserinfoPassword, "url-colon-placeholder-word",
      "2026-12-10T09:31:02Z WARN fetch https://alice:changeme@example.invalid/v1 failed")
    add(
      .urlUserinfoPassword, "url-colon-token-word",
      #"{"remote":"https://git:token@git.example.invalid/team/repo.git"}"#)
    add(
      .urlUserinfoToken, "url-token-registry",
      "https://EXAMPLE0000000000000000000000abcd@registry.example.invalid/v2/")
    add(
      .urlUserinfoToken, "url-token-files",
      "$ curl -O https://EXAMPLEtoken000000000000001234@files.example.invalid/report.pdf")
    add(
      .urlUserinfoToken, "url-token-json",
      #"{"archive":"https://0123456789abcdef0123456789abcdef@internal.example.invalid/x"}"#)

    // Authorization header values.
    add(
      .bearerToken, "bearer-curl",
      #"$ curl -H "Authorization: Bearer EXAMPLEbearer0000000000123" https://api.example.invalid/v1/items"#
    )
    add(
      .bearerToken, "bearer-json",
      #"{"headers":{"authorization":"Bearer EXAMPLE0000000000000000000000AB"}}"#)
    add(
      .bearerToken, "bearer-log",
      "2026-12-10T09:31:02Z WARN upstream 401 authorization=Bearer EXAMPLE0000000000000000123 path=/v1/items"
    )
    add(
      .bearerToken, "bearer-chinese",
      "接口要带这个头：Authorization: Bearer EXAMPLE00000000000000000042")
    add(
      .bearerToken, "bearer-lowercase",
      "authorization: bearer example0000000000000000000042")
    add(
      .bearerToken, "bearer-padding", "Authorization: Bearer EXAMPLE0000000000000000+/=")
    add(
      .bearerToken, "bearer-yaml",
      """
      apiVersion: example/v1
      metadata:
        name: example
      headers:
        authorization: Bearer EXAMPLE0000000000000000009001
      """)
    add(
      .basicAuthToken, "basic-curl",
      #"$ curl -H "Authorization: Basic RVhBTVBMRTpFWEFNUExFMTIzNA==" https://api.example.invalid/v1"#
    )
    add(
      .basicAuthToken, "basic-log",
      "2026-12-10T09:31:02Z DEBUG Authorization: Basic RVhBTVBMRTpFWEFNUExFMTIzNDU2Nzg=")
    add(
      .basicAuthToken, "basic-json",
      #"{"header":"Authorization: Basic RVhBTVBMRTpFWEFNUExFMTIzNA=="}"#)

    // GitHub, GitLab, Slack tokens.
    add(
      .githubToken, "github-ghp-env", "GITHUB_TOKEN=ghp_EXAMPLE0000000000000000000000A1B2")
    add(
      .githubToken, "github-ghp-dotenv",
      """
      GH_TOKEN=ghp_EXAMPLE0000000000000000000000C3D4
      GH_ORG=example-org
      """)
    add(
      .githubToken, "github-ghp-json",
      #"{"github":{"token":"ghp_EXAMPLE0000000000000000000000E5F6"}}"#)
    add(
      .githubToken, "github-ghp-log",
      "remote: invalid credentials for ghp_EXAMPLE0000000000000000000000A1B2 rejected")
    add(
      .githubToken, "github-fine-grained",
      "GH_PAT=github_pat_EXAMPLE0000000000000000000000000000000000000000000000000000_AB12")
    add(
      .githubToken, "github-gho-chat",
      "我之前的 oauth token 是 gho_EXAMPLE0000000000000000000000A7B8 已经撤销了")
    add(
      .githubToken, "github-ghs-actions",
      "2026-12-10T09:31:02Z INFO using ghs_EXAMPLE0000000000000000000000C9D0 for the job")
    add(
      .gitlabToken, "gitlab-env", "GITLAB_TOKEN=glpat-EXAMPLE0000000000000000000")
    add(
      .gitlabToken, "gitlab-ci-yaml",
      """
      variables:
        GITLAB_TOKEN: glpat-EXAMPLE0000000000000000001
      """)
    add(
      .gitlabToken, "gitlab-log",
      "2026-12-10T09:31:02Z ERROR clone failed with glpat-EXAMPLE0000000000000000002")
    add(
      .gitlabToken, "gitlab-chat", "这个 runner 用的是 glpat-EXAMPLE0000000000000000003，记得换掉")
    add(
      .slackToken, "slack-xoxb-env",
      "SLACK_BOT_TOKEN=xoxb-EXAMPLE-000000000000-000000000000-EXAMPLE000000000000000000000000")
    add(
      .slackToken, "slack-xoxp-json",
      #"{"slack":{"user_token":"xoxp-EXAMPLE-000000000000-000000000001"}}"#)
    add(
      .slackToken, "slack-xoxr-log",
      "2026-12-10T09:31:02Z DEBUG refresh token xoxr-EXAMPLE-000000000002 accepted")
    add(
      .slackToken, "slack-xoxe-chat", "把 xoxe-EXAMPLE-000000000003 配到环境变量里")

    // Webhooks.
    add(
      .slackWebhook, "slack-webhook-curl",
      #"$ curl -X POST -H 'Content-type: application/json' -d '{"text":"deploy done"}' https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000000"#
    )
    add(
      .slackWebhook, "slack-webhook-json",
      #"{"slack_webhook":"https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000001"}"#
    )
    add(
      .slackWebhook, "slack-webhook-log",
      "2026-12-10T09:31:02Z INFO notifier posted to https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000002"
    )
    add(
      .slackWebhook, "slack-webhook-yaml",
      """
      notifications:
        slack: https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000003
      """)
    add(
      .slackWebhook, "slack-webhook-chat",
      "新群的 webhook 是这个 https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000004"
    )
    add(
      .feishuWebhook, "feishu-webhook-json",
      #"{"webhook":"https://open.feishu.cn/open-apis/bot/v2/hook/EXAMPLE0000-0000-0000-0000-EXAMPLE00000"}"#
    )
    add(
      .feishuWebhook, "feishu-webhook-env",
      "FEISHU_HOOK=https://open.feishu.cn/open-apis/bot/v2/hook/EXAMPLE0001-0000-0000-0000-EXAMPLE00001"
    )
    add(
      .feishuWebhook, "feishu-webhook-log",
      "2026-12-10T09:31:02Z INFO posted alert to https://open.feishu.cn/open-apis/bot/v2/hook/EXAMPLE0002-0000-0000-0000-EXAMPLE00002"
    )
    add(
      .feishuWebhook, "lark-webhook-chat",
      "用这个 lark webhook：https://open.larksuite.com/open-apis/bot/v2/hook/EXAMPLE0003-0000-0000-0000-EXAMPLE00003"
    )
    add(
      .feishuWebhook, "feishu-webhook-yaml",
      """
      alerts:
        - type: feishu
          url: https://open.feishu.cn/open-apis/bot/v2/hook/EXAMPLE0004-0000-0000-0000-EXAMPLE00004
      """)
    add(
      .dingtalkWebhook, "dingtalk-webhook-json",
      #"{"hook":"https://oapi.dingtalk.com/robot/send?access_token=EXAMPLE0000000000000000000000000000000000000000"}"#
    )
    add(
      .dingtalkWebhook, "dingtalk-webhook-env",
      "DINGTALK_HOOK=https://oapi.dingtalk.com/robot/send?access_token=EXAMPLE0000000000000000000000000000000000000001"
    )
    add(
      .dingtalkWebhook, "dingtalk-webhook-log",
      "2026-12-10T09:31:02Z INFO dingtalk https://oapi.dingtalk.com/robot/send?access_token=EXAMPLE0000000000000000000000000000000000000002"
    )
    add(
      .dingtalkWebhook, "dingtalk-webhook-chat",
      "钉钉机器人：https://oapi.dingtalk.com/robot/send?access_token=EXAMPLE0000000000000000000000000000000000000003"
    )
    add(
      .discordWebhook, "discord-webhook-json",
      #"{"webhook":"https://discord.com/api/webhooks/123456789012345678/EXAMPLE0000000000000000000000000000"}"#
    )
    add(
      .discordWebhook, "discordapp-webhook-log",
      "2026-12-10T09:31:02Z INFO discordapp https://discordapp.com/api/webhooks/123456789012345679/EXAMPLE0000000000000000000000000001"
    )
    add(
      .discordWebhook, "discord-webhook-env",
      "DISCORD_HOOK=https://discord.com/api/webhooks/123456789012345680/EXAMPLE0000000000000000000000000002"
    )
    add(
      .discordWebhook, "discord-webhook-chat",
      "discord 的 webhook：https://discord.com/api/webhooks/123456789012345681/EXAMPLE0000000000000000000000000003"
    )
    add(
      .telegramBotToken, "telegram-webhook-json",
      #"{"url":"https://api.telegram.org/bot123456789:EXAMPLE000000000000000000000000000"}"#)
    add(
      .telegramBotToken, "telegram-curl",
      "$ curl https://api.telegram.org/bot1234567890:EXAMPLE000000000000000000000000001/getUpdates")
    add(
      .telegramBotToken, "telegram-log",
      "2026-12-10T09:31:02Z ERROR telegram api.telegram.org/bot123456789:EXAMPLE000000000000000000000000002 failed"
    )
    add(
      .telegramBotToken, "telegram-chat",
      "机器人 token：https://api.telegram.org/bot123456789:EXAMPLE000000000000000000000000003")

    // Provider keys.
    add(
      .openAIKey, "openai-env",
      "OPENAI_API_KEY=sk-EXAMPLE000000000000000000000000000000000000000")
    add(
      .openAIKey, "openai-dotenv",
      """
      OPENAI_API_KEY=sk-EXAMPLE000000000000000000000000000000000000001
      OPENAI_ORG=org-example
      """)
    add(
      .openAIKey, "openai-json",
      #"{"openai":{"api_key":"sk-EXAMPLE000000000000000000000000000000000000002"}}"#)
    add(
      .openAIKey, "openai-log",
      "2026-12-10T09:31:02Z WARN request with sk-EXAMPLE000000000000000000000000000000000000003 throttled"
    )
    add(
      .openAIKey, "openai-project-key",
      "OPENAI_API_KEY=sk-proj-EXAMPLE00000000000000000000000000000000004")
    add(
      .openAIKey, "openai-svcacct-chat",
      "新的 key 在这：sk-svcacct-EXAMPLE000000000000000000000000000000005")
    add(
      .anthropicKey, "anthropic-env",
      "ANTHROPIC_API_KEY=sk-ant-api03-EXAMPLE00000000000000000000000000000000006")
    add(
      .anthropicKey, "anthropic-json",
      #"{"anthropic":{"api_key":"sk-ant-api03-EXAMPLE00000000000000000000000000000000007"}}"#)
    add(
      .anthropicKey, "anthropic-log",
      "2026-12-10T09:31:02Z WARN sk-ant-admin01-EXAMPLE000000000000000000000000000000008 rejected")
    add(
      .anthropicKey, "anthropic-chat",
      "claude 的 key：sk-ant-api03-EXAMPLE00000000000000000000000000000000009")
    add(
      .stripeKey, "stripe-env", "STRIPE_SECRET_KEY=sk_live_EXAMPLE0000000000000000000009")
    add(
      .stripeKey, "stripe-json",
      #"{"stripe":{"secret":"sk_live_EXAMPLE0000000000000000000010"}}"#)
    add(
      .stripeKey, "stripe-restricted", "STRIPE_KEY=rk_live_EXAMPLE0000000000000000000011")
    add(
      .stripeKey, "stripe-test", "stripe_key: sk_test_EXAMPLE0000000000000000000012")
    add(
      .stripeKey, "stripe-log",
      "2026-12-10T09:31:02Z ERROR charge failed for sk_live_EXAMPLE0000000000000000000013")
    add(
      .npmToken, "npm-npmrc",
      """
      //registry.npmjs.org/:_authToken=npm_EXAMPLE00000000000000000000000000013
      registry=https://registry.npmjs.org/
      """)
    add(
      .npmToken, "npm-env",
      "NPM_TOKEN=npm_EXAMPLE00000000000000000000000000014")
    add(
      .npmToken, "npm-log",
      "2026-12-10T09:31:02Z ERROR publish failed with npm_EXAMPLE00000000000000000000000000015")
    add(
      .npmToken, "npm-chat", "npm 的 token 是 npm_EXAMPLE00000000000000000000000000016，别提交")
    add(
      .pypiToken, "pypi-pypirc",
      """
      [pypi]
      username = __token__
      password = pypi-AgEIcHlwaS5vcmcEXAMPLE0000000000000000000017
      """)
    add(
      .pypiToken, "pypi-twine-log",
      "2026-12-10T09:31:02Z INFO uploading with pypi-AgEIcHlwaS5vcmcEXAMPLE0000000000000000000018")
    add(
      .pypiToken, "pypi-env",
      "PYPI_API_TOKEN=pypi-AgEIcHlwaS5vcmcEXAMPLE0000000000000000000019")
    add(
      .pypiToken, "pypi-chat",
      "PyPI token：pypi-AgEIcHlwaS5vcmcEXAMPLE0000000000000000000020")
    add(
      .huggingFaceToken, "huggingface-env", "HF_TOKEN=hf_EXAMPLE0000000000000000000000000021")
    add(
      .huggingFaceToken, "huggingface-json",
      #"{"hf":{"token":"hf_EXAMPLE0000000000000000000000000022"}}"#)
    add(
      .huggingFaceToken, "huggingface-log",
      "2026-12-10T09:31:02Z DEBUG hf_EXAMPLE0000000000000000000000000023 authenticated")
    add(
      .huggingFaceToken, "huggingface-chat",
      "huggingface 的 token 是 hf_EXAMPLE0000000000000000000000000024")
    add(
      .googleAPIKey, "google-curl",
      "$ curl 'https://maps.example.invalid/api?key=\(googleAPIKey("1"))'")
    add(
      .googleAPIKey, "google-json", #"{"google":{"api_key":"\#(googleAPIKey())"}}"#)
    add(
      .googleAPIKey, "google-log",
      "2026-12-10T09:31:02Z WARN quota exceeded for key \(googleAPIKey("2"))")
    add(
      .googleAPIKey, "google-env", "GOOGLE_API_KEY=\(googleAPIKey("3"))")
    add(
      .googleAPIKey, "google-chat", "地图 key 是 \(googleAPIKey("4"))，只能本地调试用")
    add(
      .awsAccessKeyID, "aws-credentials-file",
      """
      [default]
      aws_access_key_id = \(awsAccessKeyID("1"))
      aws_secret_access_key = EXAMPLEwJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
      """)
    add(
      .awsAccessKeyID, "aws-env", "AWS_ACCESS_KEY_ID=\(awsAccessKeyID("2"))")
    add(
      .awsAccessKeyID, "aws-json",
      #"{"AccessKeyId":"\#(awsAccessKeyID("3"))","SecretAccessKey":"EXAMPLEsecret","Token":"EXAMPLE"}"#
    )
    add(
      .awsAccessKeyID, "aws-sts-log",
      "2026-12-10T09:31:02Z INFO STS session for \(awsAccessKeyID("4")) created")
    add(
      .awsAccessKeyID, "aws-chat", "临时凭证的 access key id 是 \(awsAccessKeyID("5"))")
    add(
      .azureAccountKey, "azure-connection-string",
      "DefaultEndpointsProtocol=https;AccountName=example;AccountKey=EXAMPLEbase64PLUS+slash/0123456789EXAMPLE==;EndpointSuffix=core.windows.net"
    )
    add(
      .azureAccountKey, "azure-connection-string-env",
      "AZURE_STORAGE_CONNECTION_STRING=DefaultEndpointsProtocol=https;AccountName=example;AccountKey=EXAMPLEbase64PLUS+slash/0123456789EXAMPL2==;EndpointSuffix=core.windows.net"
    )
    add(
      .azureAccountKey, "azure-account-key-log",
      "2026-12-10T09:31:02Z DEBUG storage AccountKey=EXAMPLEbase64PLUS+slash/0123456789EXAMPL3== loaded"
    )
    add(
      .azureAccountKey, "azure-account-key-config",
      """
      storage:
        account: example
        account-key: EXAMPLEbase64PLUS+slash/0123456789EXAMPL4==
      """)

    // JWTs.
    add(
      .jwt, "jwt-authorization", "Authorization: Bearer \(jwt("abc123"))")
    add(
      .jwt, "jwt-json",
      #"{"access_token":"\#(jwt("json1"))","token_type":"Bearer"}"#)
    add(
      .jwt, "jwt-log",
      "2026-12-10T09:31:02Z WARN expired token \(jwt("log01")) in request")
    add(
      .jwt, "jwt-chat", "把 token 贴这里：\(jwt("chat1"))")
    add(
      .jwt, "jwt-cookie",
      "Cookie: session=\(jwt("cook1")); theme=dark")
    add(
      .jwt, "jwt-env", "ACCESS_TOKEN=\(jwt("env01"))")

    // TOTP provisioning URIs.
    add(
      .otpauthURI, "otpauth-chat",
      "扫码链接 otpauth://totp/Example:alice@example.invalid?secret=JBSWY3DPEHPK3PXP&issuer=Example")
    add(
      .otpauthURI, "otpauth-qr-log",
      "2026-12-10T09:31:02Z DEBUG QR payload otpauth://totp/Example:bob@example.invalid?secret=JBSWY3DPEHPK3PXQ&issuer=Example"
    )
    add(
      .otpauthURI, "otpauth-env",
      "OTP_URI=otpauth://totp/Example:carol@example.invalid?secret=JBSWY3DPEHPK3PXR&issuer=Example")
    add(
      .otpauthURI, "otpauth-yaml",
      """
      totp:
        uri: otpauth://totp/Example:dave@example.invalid?secret=JBSWY3DPEHPK3PXS&issuer=Example
      """)
    add(
      .otpauthURI, "otpauth-markdown",
      "1. Open the authenticator\n2. Import `otpauth://totp/Example:erin@example.invalid?secret=JBSWY3DPEHPK3PXT&issuer=Example`"
    )
    add(
      .otpauthURI, "otpauth-hotp",
      "otpauth://hotp/Example:frank@example.invalid?secret=JBSWY3DPEHPK3PXU&counter=1")

    // Credential assignments.
    add(.credentialAssignment, "assign-env-db-password", "DB_PASSWORD=EXAMPLEpass123")
    add(
      .credentialAssignment, "assign-dotenv-block",
      """
      APP_ENV=production
      DB_HOST=db.example.invalid
      DB_PORT=5432
      DB_PASSWORD=EXAMPLEpass123
      """)
    add(
      .credentialAssignment, "assign-json-password",
      #"{"username":"alice","password":"EXAMPLEpass123","remember":false}"#)
    add(
      .credentialAssignment, "assign-yaml-password",
      """
      database:
        host: db.example.invalid
        password: EXAMPLEpass123
      """)
    add(
      .credentialAssignment, "assign-logfmt",
      "2026-12-10T09:31:02Z WARN auth failed user=alice password=EXAMPLEpass123 attempt=3")
    add(
      .credentialAssignment, "assign-chinese-password", "数据库密码：EXAMPLEpass123")
    add(
      .credentialAssignment, "assign-aws-secret",
      "export AWS_SECRET_ACCESS_KEY=EXAMPLEwJalrXUtnFEMI/K7MDENG/bPxRfiCY")
    add(
      .credentialAssignment, "assign-token-query",
      "https://api.example.invalid/v1/items?api_key=EXAMPLE0000abcd&page=2")
    add(
      .credentialAssignment, "assign-js-const", #"const apiKey = "EXAMPLE0000abcd";"#)
    add(
      .credentialAssignment, "assign-npmrc-token",
      "//registry.example.invalid/:_authToken=EXAMPLE0000abcd")
    add(
      .credentialAssignment, "assign-client-secret",
      "client_secret: EXAMPLE0000abcd")
    add(
      .credentialAssignment, "assign-odbc-pwd",
      "Driver=Example;Server=db.example.invalid;Uid=sa;Pwd=EXAMPLEpass123;")
    add(
      .credentialAssignment, "assign-header-key",
      "x-api-key: EXAMPLE0000abcd")
    add(
      .credentialAssignment, "assign-shell-export-passwd",
      "export PASSWD=EXAMPLEpass123")
    add(
      .credentialAssignment, "assign-json-escaped",
      #"{"token":"EXAMPLEpass123","note":"escaped \"quotes\" ok"}"#)
    // CR-L2-001: a passphrase has no required shape, so all-lowercase values are credentials.
    add(
      .credentialAssignment, "assign-lowercase-passphrase",
      "password=correcthorsebatterystaple")
    add(
      .credentialAssignment, "assign-lowercase-secret",
      "secret=longalllowercasevalue")
    add(
      .credentialAssignment, "assign-lowercase-token",
      "token=aaaaaaaaaaaaaaaaaaaaaaaa")
    add(
      .credentialAssignment, "assign-json-lowercase-passphrase",
      #"{"username":"alice","password":"correcthorsebatterystaple","remember":false}"#)
    add(
      .credentialAssignment, "assign-logfmt-lowercase-password",
      "2026-12-10T09:31:02Z WARN auth failed user=alice password=letmeinplease attempt=3")
    add(
      .credentialAssignment, "assign-chinese-lowercase-password",
      "数据库密码：zhegehouchangmima")
    add(
      .credentialAssignment, "assign-quoted-lowercase-passphrase",
      "db_password: 'correcthorsebatterystaple'")
    // CR-L2-004: a metadata-shaped name does not exempt a passphrase-shaped value.
    add(
      .credentialAssignment, "assign-metadata-passphrase",
      "password_min_length=hunter2hunter2")
    add(
      .credentialAssignment, "assign-metadata-lowercase-passphrase",
      "password_strength_score=correcthorsebatterystaple")
    add(
      .credentialAssignment, "assign-metadata-symbol-passphrase",
      "secret_backend=Zx9!longsecretvalue")
    // CR-L2-005: the `example-` prefix is not a placeholder marker for `name=value`.
    add(
      .credentialAssignment, "assign-example-prefixed-value",
      "password=example-Hunter2Hunter2")

    // Command-line credentials.
    add(
      .mysqlPasswordFlag, "mysql-flag",
      "$ mysql -u root -pEXAMPLEmysql9 orders")
    add(
      .mysqlPasswordFlag, "mysqldump-flag",
      """
      $ mysqldump -u backup -pEXAMPLEbackup9 --single-transaction app > /tmp/example.sql
      """)
    add(
      .mysqlPasswordFlag, "mysql-flag-chat", "我一般直接 mysql -uroot -pEXAMPLEmysql9 进库")
    add(
      .curlUserPassword, "curl-user",
      "$ curl -u alice:EXAMPLEcurl9 https://api.example.invalid/v1/status")
    add(
      .curlUserPassword, "curl-user-silent",
      "$ curl --silent -u ci:EXAMPLEci9 https://ci.example.invalid/builds")
    add(
      .curlUserPassword, "curl-user-chat", "用 curl -u bot:EXAMPLEbot9 就能测")
    add(
      .netrcPassword, "netrc-line",
      "machine registry.example.invalid login ci password EXAMPLEnetrc9")
    add(
      .netrcPassword, "netrc-file",
      """
      machine files.example.invalid
        login alice
        password EXAMPLEnetrc9
      """)
    add(
      .netrcPassword, "netrc-log",
      "2026-12-10T09:31:02Z DEBUG parsed machine example.invalid login ci password EXAMPLEnetrc9")

    // Mixed realistic blobs.
    add(
      .bearerToken, "mixed-multi-secret",
      """
      $ ./deploy.sh
      export DB_PASSWORD=EXAMPLEpass123
      export SLACK_WEBHOOK=https://hooks.slack.com/services/T00EXAMPLE/B00EXAMPLE/EXAMPLE0000000000000000000005
      curl -H "Authorization: Bearer EXAMPLE0000000000000000000042" https://deploy.example.invalid/hook
      """)
    add(
      .credentialAssignment, "mixed-chinese-log",
      "连接失败：host=db.example.invalid 密码：EXAMPLEpass123 重试 3 次")
    add(
      .pemPrivateKey, "mixed-pem-in-yaml-block",
      """
      deploy:
        key: |
          -----BEGIN OPENSSH PRIVATE KEY-----
          EXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLE
          -----END OPENSSH PRIVATE KEY-----
      """)

    return samples
  }

  // MARK: - Negatives

  private static func negativeSamples() -> [ClipboardSecretSample] {
    var samples: [ClipboardSecretSample] = []
    func add(_ category: String, _ id: String, _ text: String) {
      samples.append(ClipboardSecretSample(id: id, label: category, text: text))
    }

    // Git object names.
    for index in 0..<9 {
      let sha = hexDigest(seed: UInt64(1_000 + index), length: 40)
      let texts = [
        "$ git log --oneline -1\n\(sha) chore: tidy workspace",
        "$ git rev-parse HEAD\n\(sha)",
        "commit \(sha)\nAuthor: Example <example@example.invalid>",
        "https://example.invalid/compare/\(sha)..main",
        "\(sha) refs/heads/main",
        "* \(sha) fix(clipboard): keep entry order",
        "$ git show --stat \(sha)",
        "parent \(sha)",
        "object \(sha)\ntype commit",
      ]
      add("git-sha", "neg-git-sha-\(index)", texts[index])
    }

    // UUIDs.
    for index in 0..<9 {
      let value = uuid(seed: UInt64(2_000 + index))
      let texts = [
        "request_id=\(value) status=200 latency_ms=41",
        #"{"trace_id":"\#(value)","span":"get-items"}"#,
        "https://example.invalid/api/items/\(value)",
        "INSERT INTO items (id) VALUES ('\(value)');",
        "session_id: \(value)\nexpires_in: 3600",
        "$ uuidgen\n\(value)",
        "Attachment \(value).png uploaded",
        "correlation-id: \(value)",
        "| trace | `\(value)` |",
      ]
      add("uuid", "neg-uuid-\(index)", texts[index])
    }

    // Digests and checksums.
    for index in 0..<9 {
      let sha256 = hexDigest(seed: UInt64(3_000 + index), length: 64)
      let sha1 = hexDigest(seed: UInt64(4_000 + index), length: 40)
      let md5 = hexDigest(seed: UInt64(5_000 + index), length: 32)
      let texts = [
        "sha256: \(sha256)",
        "checksum=\(sha256)",
        "content_hash=\(sha256)",
        "digest: sha256:\(sha256)",
        "\(sha1)  example.tar.gz",
        "md5sum: \(md5)",
        "ETag: \"\(md5)\"",
        #"{"hash":"\#(sha256)","size":1024}"#,
        "https://example.invalid/blobs/\(sha256)",
      ]
      add("hash", "neg-hash-\(index)", texts[index])
    }

    // Base64 and binary blobs.
    add(
      "base64", "neg-base64-png",
      "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=="
    )
    add(
      "base64", "neg-base64-jpeg",
      "data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q=="
    )
    add(
      "base64", "neg-base64-inline",
      "logo=\"iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAYAAACqaXHeAAAEXAMPLEEXAMPLE\"")
    add(
      "base64", "neg-base64-gzip",
      "payload: H4sIAAAAAAAAA8tIzcnJBwCGphA4CQAAAA==")
    add(
      "base64", "neg-base64-text",
      "The base64 of the title is RVhBTVBMRQBUaXRsZQ== and it decodes to EXAMPLE@Title.")
    add(
      "base64", "neg-certificate-base64",
      "client-certificate-data: LS0tLS1CRUdJTiBDRVJUSUZJQ0FURS0tLS0tCkVYQU1QTEUtQ0VSVAo=")
    add(
      "base64", "neg-base64-audio",
      "SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjU4LjI5LjEwMAAAAAAAAAAAAAAA//tQxAADB8AhSmxhIIEVCSi")
    add(
      "base64", "neg-base64-urlsafe",
      "state=eyJhbGciOiJub25lIn0 (compressed, unsigned)")

    // URLs without credentials.
    add("url", "neg-url-docs", "https://example.invalid/docs/api/authentication")
    add("url", "neg-url-github-pr", "https://github.com/example-org/example-repo/pull/42")
    add("url", "neg-url-scp-git", "git@github.com:example-org/example-repo.git")
    add(
      "url", "neg-url-ssh-scheme", "ssh://git@example.invalid/example-org/example-repo.git")
    add("url", "neg-url-short-user", "https://user@example.invalid/profile")
    add("url", "neg-url-port", "http://example.invalid:8080/health")
    add(
      "url", "neg-url-query", "https://example.invalid/api/items?page=2&sort=created_at&token=abc")
    add(
      "url", "neg-url-slack-host-only",
      "Slack posts go to https://hooks.slack.com/ and are configured in the workspace settings.")
    add(
      "url", "neg-url-feishu-host-only",
      "The Feishu bot endpoint lives under https://open.feishu.cn/open-apis/bot/v2/hook/ for each app."
    )
    add(
      "url", "neg-url-discord-host-only",
      "Create a channel webhook under https://discord.com/api/webhooks/ in server settings.")
    add("url", "neg-url-otpauth-word", "The otpauth:// scheme is documented in the spec.")
    add("url", "neg-url-mailto", "mailto:example@example.invalid")
    add("url", "neg-url-markdown", "[the guide](https://example.invalid/guides/secrets)")
    add(
      "url", "neg-url-git-plus-ssh", "git+ssh://example.invalid/path@revision")
    add("url", "neg-url-file", "file:///Users/example/projects/example-app/README.md")

    // English prose that mentions credentials.
    add(
      "prose", "neg-prose-bearer",
      "The gateway supports Bearer authentication for all REST endpoints.")
    add(
      "prose", "neg-prose-bearer-token",
      "Send the bearer token in the Authorization header; tokens expire after one hour.")
    add("prose", "neg-prose-token", "Your token expired, so please sign in again.")
    add("prose", "neg-prose-password", "Forgot your password? Use the reset link below.")
    add(
      "prose", "neg-prose-secret", "Keep the secret in your password manager, not in the repo.")
    add(
      "prose", "neg-prose-api-key",
      "Rotate every API key after a team member leaves the project.")
    add(
      "prose", "neg-prose-sk-service",
      "Please deploy sk-notification-service-consumer-v2 to staging first.")
    add(
      "prose", "neg-prose-webhook",
      "The webhook retries three times before the delivery is marked failed.")
    add(
      "prose", "neg-prose-jwt",
      "A JWT has three dot-separated parts: header, payload and signature.")
    add(
      "prose", "neg-prose-dsn",
      "A DSN is written as scheme://host/database and usually omits credentials.")
    add(
      "prose", "neg-prose-pem",
      "Never commit a private key; generate a new pair and rotate the old one.")
    add(
      "prose", "neg-prose-credential-rotation",
      "Credential rotation runs on the first Monday of every quarter.")
    add(
      "prose", "neg-prose-long",
      "The clipboard history stores recent text and image copies locally, is disabled until you opt in, and keeps at most the configured number of entries. Nothing leaves the machine, and the panel restores an entry with the normal paste command."
    )
    add(
      "prose", "neg-prose-secret-santa",
      "We are doing secret santa again this year; the draw happens on Friday.")
    add(
      "prose", "neg-prose-password-policy",
      "The password policy requires twelve characters, one digit and one symbol.")

    // Code identifiers and expressions.
    add("code", "neg-code-api-key-field", "let apiKeyField = state.apiKeyField")
    add("code", "neg-code-password-hash", "const passwordHash = await hash(password)")
    add("code", "neg-code-max-tokens", "max_tokens = 4096\ntemperature = 0.2")
    add("code", "neg-code-tokenizer", "tokenizer: cl100k_base\ncontext_window: 128000")
    add(
      "code", "neg-code-process-env",
      #"{"password":"string","token":"string","apiKey":"string"}"#)
    add(
      "code", "neg-code-process-env-js",
      #"const password = process.env.DB_PASSWORD;"#)
    add(
      "code", "neg-code-getenv", #"token = os.Getenv("EXAMPLE_TOKEN")"#)
    add(
      "code", "neg-code-go-struct",
      "type Credentials struct {\n\tPassword string\n\tToken string\n}")
    add(
      "code", "neg-code-ts-interface",
      "interface Credentials {\n  password: string\n  apiKey?: string\n}")
    add("code", "neg-code-swift-property", "private let passwordField = NSSecureTextField()")
    add("code", "neg-code-guard", "if (!token) { return redirect(\"/login\") }")
    add(
      "code", "neg-code-method-call",
      "func validatePassword(_ password: String) -> Bool { !password.isEmpty }")
    add(
      "code", "neg-code-token-count", "token_count = tokenizer.count(tokens)\nmaxTokenCount = 8192")
    add("code", "neg-code-sort-key", #"{"monkey":"banana","sort_key":"createdAt"}"#)
    add("code", "neg-code-secret-name", "secretName: \"example-app-secret\"")
    add(
      "code", "neg-code-password-policy-const",
      "passwordPolicy = PasswordPolicy(minLength: 12, requiresDigit: true)")
    add(
      "code", "neg-code-client-secret-file",
      "clientSecretFile = Path(\"/run/secrets/client_secret\")")
    add(
      "code", "neg-code-auth-token-url",
      "authTokenURL = URL(string: \"https://login.example.invalid/oauth/token\")")
    add(
      "code", "neg-code-context-value",
      "token = ctx.Value(\"token\").(string)")
    add(
      "code", "neg-code-header-const",
      "header = \"Authorization\"\nscheme = \"Bearer\"\nseparator = \" \"")

    // Chinese prose.
    add("chinese", "neg-zh-token-expired", "这个接口的 token 需要每 24 小时刷新一次，过期会返回 401。")
    add("chinese", "neg-zh-password-policy", "密码至少要十二位，并且包含数字和符号。")
    add("chinese", "neg-zh-reset", "忘记密码可以在设置里重新设置。")
    add("chinese", "neg-zh-secret-project", "这是团队的秘密项目，先不要对外公布。")
    add("chinese", "neg-zh-log-hygiene", "日志里不要打印密码和令牌，避免泄露。")
    add("chinese", "neg-zh-webhook-doc", "在群里添加机器人后，把 webhook 地址复制到配置文件。")
    add("chinese", "neg-zh-dsn-doc", "连接串的格式是 协议://主机/数据库，通常不带账号密码。")
    add("chinese", "neg-zh-markdown-table", "| 字段 | 说明 |\n| --- | --- |\n| 用户名 | 登录名 |")
    add("chinese", "neg-zh-otp-doc", "验证器扫描二维码后会把 otpauth 链接保存到本地。")
    add("chinese", "neg-zh-rotation", "密钥轮换每月执行一次，由值班同学负责。")

    // Markdown documents.
    add(
      "markdown", "neg-md-auth-section",
      """
      # Example API

      ## Authentication

      Send the token in the `Authorization` header. See the table for scopes.

      | Scope | Description |
      | --- | --- |
      | read | Read-only access |
      """)
    add(
      "markdown", "neg-md-typescript-fence",
      """
      ```ts
      type Credentials = {
        password: string;
        apiKey?: string;
      };
      ```
      """)
    add(
      "markdown", "neg-md-shell-fence",
      """
      ```sh
      pnpm install
      pnpm test
      pnpm build
      ```
      """)
    add(
      "markdown", "neg-md-checklist",
      "- [x] Rotate the password\n- [ ] Update the webhook URL\n- [ ] Remove the old token")
    add(
      "markdown", "neg-md-image",
      "![architecture](https://docs.example.invalid/assets/architecture.png)")
    add(
      "markdown", "neg-md-footnote",
      "The scanner is best effort.[^1]\n\n[^1]: See the security guide for the exact scope.")
    add(
      "markdown", "neg-md-link-anchor",
      "[jump to rotation](#password-rotation)\n\n## Password rotation")
    add(
      "markdown", "neg-md-badge",
      "[![build](https://example.invalid/badge.svg)](https://example.invalid/ci)")
    add(
      "markdown", "neg-md-quote",
      "> \"A shared password is not a secret, it is a rumour.\" — example")
    add(
      "markdown", "neg-md-html-input",
      #"<input type="password" name="password" autocomplete="current-password">"#)

    // Configuration values that are not secrets.
    add("config", "neg-config-timeout", "timeout = 30000\nmax_retries: 5\nport = 8080")
    add("config", "neg-config-pwd", "PWD=/Users/example/projects/example-app")
    add("config", "neg-config-home", "HOME=/Users/example\nSHELL=/bin/zsh")
    add(
      "config", "neg-config-path", "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    add("config", "neg-config-region", "AWS_REGION=us-east-1\nAWS_PROFILE=example")
    add(
      "config", "neg-config-versions",
      "node_version=20.11.1\npnpm_version=9.11.0\nswift_version=6.0")
    add("config", "neg-config-node-env", "NODE_ENV=production\nLOG_LEVEL=debug")
    add(
      "config", "neg-config-base-url",
      "base_url: https://example.invalid/api\napi_version: v2")
    add(
      "config", "neg-config-token-name",
      "token_name: EXAMPLE_BUILD_TOKEN\ntoken_ttl_seconds: 3600")
    add(
      "config", "neg-config-secret-rotation",
      "secret_rotation_days: 30\nsecret_name: example-app-secret")
    add(
      "config", "neg-config-pagination",
      #"{"next_page_token":"CAESExamplePageToken0000000000001","items":[]}"#)
    add(
      "config", "neg-config-cursor",
      #"{"cursor":"eyJpZCI6MTIzNDU2Nzg5MCwib2Zmc2V0Ijo0MH0="}"#)
    add(
      "config", "neg-config-secret-ref",
      "password: ${DB_PASSWORD}\napi_key: $(OPENAI_API_KEY)")
    add(
      "config", "neg-config-placeholder",
      "password: \"\"\npassword_hint: 请输入密码\nsecret: null")
    add(
      "config", "neg-config-asterisks", "password = ********\ntoken = <your-token-here>")
    add(
      "config", "neg-config-strings", "password: string\napi_key: string\ntoken: string")
    add(
      "config", "neg-config-identifiers",
      "password_hash = \"$2b$12$EXAMPLEONLYONLYONLYONLY\"")
    add(
      "config", "neg-config-ssh-keyscan",
      "example.invalid ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEEXAMPLEEXAMPLE")
    add(
      "config", "neg-config-public-key-pem",
      "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAEXAMPLE\n-----END PUBLIC KEY-----"
    )
    add(
      "config", "neg-config-certificate-pem",
      "-----BEGIN CERTIFICATE-----\nMIIBszCCARygAwIBAgIUEXAMPLEEXAMPLEEXAMPLE\n-----END CERTIFICATE-----"
    )
    add(
      "config", "neg-config-hex-colors",
      "--color-accent: #3f2a91;\n--color-surface: #f4f4f5;\nbackground: #1a2b3c;")
    add(
      "config", "neg-config-semver", ">=1.2.3 <2.0.0 || ^3.1.0")
    add(
      "config", "neg-config-date", "2026-12-10T08:15:00Z\n2026-12-10T16:15:00+0800")
    add("config", "neg-config-ulid", "01JEXAMPLE0000000000000000A1")
    add(
      "config", "neg-config-http-log", "GET /v1/items?page=2 200 12ms - 4.2kb")
    add(
      "config", "neg-config-ansi",
      "\u{1B}[32mINFO\u{1B}[0m build completed in 12.4s with 0 warnings")
    add(
      "config", "neg-config-stack-trace",
      "at ClipboardCapturePolicy.permitsText(_:) (ClipboardCapturePolicy.swift:108)")
    add(
      "config", "neg-config-diff-hunk",
      "@@ -12,7 +12,9 @@ func permitsText(_ text: String) -> Bool {\n-  let ok = true\n+  let ok = false"
    )
    add(
      "config", "neg-config-license",
      "// Copyright (c) 2026 Example. SPDX-License-Identifier: MIT")
    add(
      "config", "neg-config-json-log",
      #"{"level":"info","msg":"server listening","addr":":8080","pid":4242}"#)
    add(
      "config", "neg-config-secret-arn",
      "secret_arn: arn:aws:secretsmanager:us-east-1:000000000000:secret:example-AbCdEf")
    add(
      "config", "neg-config-docker-tag",
      "image: example/api:1.4.2-EXAMPLE\npull_policy: always")

    // Additional labelled look-alikes to keep every negative family represented more than once.
    add(
      "git-sha", "neg-git-sha-extra-0",
      "$ git log -1 --format=%H\n3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b")
    add(
      "git-sha", "neg-git-sha-extra-1",
      "bisect: bad commit 0f1e2d3c4b5a69788796a5b4c3d2e1f001234567")
    add(
      "git-sha", "neg-git-sha-extra-2",
      "https://example.invalid/commit/a1b2c3d4e5f60718293a4b5c6d7e8f9012345678.diff")
    add(
      "uuid", "neg-uuid-extra-0", #"{"job_id":"6f9a1c2e-3b4d-4e5f-8a9b-0c1d2e3f4a65"}"#)
    add(
      "uuid", "neg-uuid-extra-1", "queue message 6f9a1c2e-3b4d-4e5f-8a9b-0c1d2e3f4a66 acked")
    add(
      "uuid", "neg-uuid-extra-2", "span_id=6f9a1c2e-3b4d-4e5f-8a9b-0c1d2e3f4a67 parent=none")
    add(
      "hash", "neg-hash-extra-0",
      "sha256sum example.iso\n3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b3f2a9c1b8e7d4a6f0b5c2d9e  example.iso"
    )
    add(
      "hash", "neg-hash-extra-1",
      "hmac_sha256 = 3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d9e0f1a2b3f2a9c1b8e7d4a6f0b5c2d9f")
    add(
      "hash", "neg-hash-extra-2", "fingerprint: SHA256:3f2a9c1b8e7d4a6f0b5c2d9e1a4b7c8d")
    add(
      "base64", "neg-base64-extra-0",
      "avatar: iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAEXAMPLEAAAA")
    add(
      "base64", "neg-base64-extra-1",
      "// 4oBEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLE")
    add(
      "url", "neg-url-extra-0", "https://example.invalid/blog/2026/12/clipboard-privacy")
    add(
      "url", "neg-url-extra-1",
      "https://example.invalid/api/v1/items/6f9a1c2e-3b4d-4e5f-8a9b-0c1d2e3f4a68")
    add(
      "url", "neg-url-extra-2", "ftp://example.invalid/pub/example.tar.gz")
    add(
      "url", "neg-url-extra-3",
      "https://example.invalid/oauth/authorize?client_id=example&scope=read")
    add(
      "prose", "neg-prose-extra-0",
      "The password manager extension blocks clipboard capture for its own windows.")
    add(
      "prose", "neg-prose-extra-1",
      "Token budgets are configured per model and per request in the dashboard.")
    add(
      "prose", "neg-prose-extra-2",
      "Secrets are stored in the system keychain and never written to the journal.")
    add(
      "code", "neg-code-extra-0",
      "struct PasswordField: View {\n  @State private var password = \"\"\n}")
    add(
      "code", "neg-code-extra-1",
      "let apiKeyField = \"apiKeyField\"\nlet tokenField = \"tokenField\"")
    add(
      "code", "neg-code-extra-2",
      "func rotateCredentials(secretName: String) async throws -> Credential")
    add(
      "code", "neg-code-extra-3",
      "password_strength_score = scorePassword(password, policy: policy)")
    add(
      "chinese", "neg-zh-extra-0", "复制普通文本和图片都会进历史记录，不会上传到服务器。")
    add(
      "chinese", "neg-zh-extra-1", "这个页面的密码输入框没有开启剪贴板采集。")
    add(
      "config", "neg-config-extra-0",
      "max_password_attempts: 5\npassword_lockout_minutes: 15")
    add(
      "config", "neg-config-extra-1",
      "token_bucket_capacity: 100\ntoken_bucket_refill_per_second: 10")
    add(
      "config", "neg-config-extra-2",
      "clipboard_retention_days = 7\nclipboard_max_entries = 500")

    // CR-L2-002: passwordless DSNs are ordinary connection strings, not credentials.
    add("config", "neg-dsn-passwordless-postgres", "postgres://alice@db.example.invalid/app")
    add(
      "config", "neg-dsn-passwordless-postgresql",
      "DATABASE_URL=postgresql://alice@db.example.invalid:5432/app?sslmode=require")
    add("config", "neg-dsn-passwordless-mysql", "mysql://root@mysql.example.invalid/app")
    add(
      "config", "neg-dsn-passwordless-mongodb",
      "mongodb://mongo.example.invalid:27017/app")
    add("config", "neg-dsn-passwordless-redis", "redis://cache.example.invalid:6379/0")
    add("config", "neg-dsn-passwordless-amqp", "amqp://rabbit.example.invalid:5672/")
    add(
      "config", "neg-dsn-passwordless-mongodb-srv",
      "mongodb+srv://cluster.example.invalid/app?retryWrites=true")

    // CR-L2-001 look-alikes: credential-shaped names whose trailing segment is metadata.
    add("config", "neg-config-secret-backend", "secret_backend = \"keychain\"")
    add("config", "neg-config-token-expiry", "token_expiry = 1765000000")
    add("config", "neg-config-password-min-length", "password_min_length = 12")
    add(
      "config", "neg-config-secret-provider",
      "secret_provider: aws_secrets_manager")
    add("config", "neg-config-token-budget", "token_budget = 128000")
    add(
      "config", "neg-config-api-key-env-name",
      "api_key_env_name = EXAMPLE_API_KEY")
    add(
      "config", "neg-config-password-field-name",
      "password_field_name = account_password")
    // CR-L2-004 keepers: metadata names with clearly configuration-shaped values.
    add("config", "neg-config-token-expiry-seconds", "token_expiry=3600")
    add("config", "neg-config-secret-backend-vault", "secret_backend=vault")

    return samples
  }
}
