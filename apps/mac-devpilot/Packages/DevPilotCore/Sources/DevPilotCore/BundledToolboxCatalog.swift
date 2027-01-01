import Foundation

public struct BundledToolboxEntry: Identifiable, Equatable, Sendable {
  public var id: String { slug }
  public let slug: String
  public let title: String
  public let subtitle: String
  public let keywords: [String]

  public init(slug: String, title: String, subtitle: String, keywords: [String]) {
    self.slug = slug
    self.title = title
    self.subtitle = subtitle
    self.keywords = keywords
  }
}

/// Curated offline catalog of verified ToolDock web tool slugs for quick command routing.
public enum BundledToolboxCatalog {
  public static let entries: [BundledToolboxEntry] = [
    BundledToolboxEntry(
      slug: "regex-tester",
      title: "正则测试器",
      subtitle: "在线测试与调试正则表达式匹配结果",
      keywords: ["regex", "regexp", "match", "正则"]
    ),
    BundledToolboxEntry(
      slug: "json-diff",
      title: "JSON 差异对比",
      subtitle: "结构化高亮两份 JSON 文档的增删改",
      keywords: ["json", "diff", "compare", "对比"]
    ),
    BundledToolboxEntry(
      slug: "text-diff",
      title: "文本差异对比",
      subtitle: "逐行比较两段文本或代码差异",
      keywords: ["text", "diff", "compare", "对比"]
    ),
    BundledToolboxEntry(
      slug: "yaml-to-json-converter",
      title: "YAML 转 JSON",
      subtitle: "将 YAML 配置快速转换为 JSON",
      keywords: ["yaml", "yml", "json", "convert"]
    ),
    BundledToolboxEntry(
      slug: "json-to-yaml-converter",
      title: "JSON 转 YAML",
      subtitle: "将 JSON 数据转换为 YAML 格式",
      keywords: ["json", "yaml", "yml", "convert"]
    ),
    BundledToolboxEntry(
      slug: "json-to-toml",
      title: "JSON 转 TOML",
      subtitle: "将 JSON 对象转换为 TOML 配置",
      keywords: ["json", "toml", "convert"]
    ),
    BundledToolboxEntry(
      slug: "toml-to-json",
      title: "TOML 转 JSON",
      subtitle: "将 TOML 配置解析为 JSON",
      keywords: ["toml", "json", "convert"]
    ),
    BundledToolboxEntry(
      slug: "json-to-xml",
      title: "JSON 转 XML",
      subtitle: "将 JSON 数据转换为 XML 文档",
      keywords: ["json", "xml", "convert"]
    ),
    BundledToolboxEntry(
      slug: "json-to-csv",
      title: "JSON 转 CSV",
      subtitle: "将 JSON 数组导出为 CSV 表格",
      keywords: ["json", "csv", "table", "export"]
    ),
    BundledToolboxEntry(
      slug: "sql-prettify",
      title: "SQL 格式化",
      subtitle: "美化与缩进 SQL 查询语句",
      keywords: ["sql", "format", "prettify", "格式化"]
    ),
    BundledToolboxEntry(
      slug: "crontab-generator",
      title: "Crontab 生成器",
      subtitle: "可视化配置与解释 Cron 定时表达式",
      keywords: ["cron", "crontab", "schedule", "定时"]
    ),
    BundledToolboxEntry(
      slug: "chmod-calculator",
      title: "Chmod 权限计算器",
      subtitle: "交互式勾选与换算 Unix 文件权限",
      keywords: ["chmod", "permission", "octal", "权限"]
    ),
    BundledToolboxEntry(
      slug: "color-converter",
      title: "颜色格式转换",
      subtitle: "在 HEX、RGB、HSL、HWB 等格式间互转",
      keywords: ["color", "hex", "rgb", "hsl", "颜色"]
    ),
    BundledToolboxEntry(
      slug: "jwt-parser",
      title: "JWT 解析器",
      subtitle: "本地解码并查看 JWT Header 与 Payload",
      keywords: ["jwt", "token", "decode", "parse"]
    ),
    BundledToolboxEntry(
      slug: "ipv4-subnet-calculator",
      title: "IPv4 子网计算器",
      subtitle: "计算 CIDR 网段、掩码、广播与可用 IP 范围",
      keywords: ["ipv4", "ip", "cidr", "subnet", "子网"]
    ),
    BundledToolboxEntry(
      slug: "docker-run-to-docker-compose-converter",
      title: "Docker Run 转 Compose",
      subtitle: "将 docker run 命令转为 docker-compose.yml",
      keywords: ["docker", "compose", "yaml", "container"]
    ),
    BundledToolboxEntry(
      slug: "date-time-converter",
      title: "日期时间转换",
      subtitle: "互转时间戳、ISO-8601、UTC 与常见日期格式",
      keywords: ["date", "time", "timestamp", "iso", "时间"]
    ),
    BundledToolboxEntry(
      slug: "integer-base-converter",
      title: "进制转换器",
      subtitle: "在二进制、八进制、十进制、十六进制间互转",
      keywords: ["base", "radix", "hex", "bin", "oct", "进制"]
    ),
    BundledToolboxEntry(
      slug: "html-entities",
      title: "HTML 实体编解码",
      subtitle: "转义或还原 HTML 特殊字符实体",
      keywords: ["html", "entity", "escape", "unescape"]
    ),
    BundledToolboxEntry(
      slug: "http-status-codes",
      title: "HTTP 状态码速查",
      subtitle: "查阅 1xx–5xx 状态码含义与使用场景",
      keywords: ["http", "status", "code", "404", "500"]
    ),
    BundledToolboxEntry(
      slug: "hash-text",
      title: "文本哈希计算",
      subtitle: "计算 MD5、SHA-1、SHA-256、SHA-512 等摘要",
      keywords: ["hash", "sha256", "md5", "digest", "摘要"]
    ),
    BundledToolboxEntry(
      slug: "hmac-generator",
      title: "HMAC 生成器",
      subtitle: "基于密钥生成消息认证码",
      keywords: ["hmac", "sha256", "signature", "mac"]
    ),
    BundledToolboxEntry(
      slug: "bcrypt",
      title: "Bcrypt 哈希",
      subtitle: "本地生成与校验 Bcrypt 密码哈希",
      keywords: ["bcrypt", "password", "hash"]
    ),
    BundledToolboxEntry(
      slug: "encryption",
      title: "对称加解密",
      subtitle: "本地执行 AES / TripleDES / RC4 等加解密",
      keywords: ["encrypt", "decrypt", "aes", "cipher", "加密"]
    ),
    BundledToolboxEntry(
      slug: "2fa",
      title: "2FA 令牌工具",
      subtitle: "本地管理 TOTP 二次验证动态口令",
      keywords: ["2fa", "totp", "otp", "mfa", "验证码"]
    ),
    BundledToolboxEntry(
      slug: "cpa-sub2api-converter",
      title: "CPA / sub2api 转换器",
      subtitle: "本地转换 CPA 与 sub2api 账号配置对象",
      keywords: ["cpa", "sub2api", "json", "convert"]
    ),
    BundledToolboxEntry(
      slug: "git-memo",
      title: "Git 速查表",
      subtitle: "常用 Git 分支、变基、回滚与排查命令",
      keywords: ["git", "memo", "cheat", "速查"]
    ),
    BundledToolboxEntry(
      slug: "emoji-picker",
      title: "Emoji 选择器",
      subtitle: "按关键词检索并复制 Emoji 字符",
      keywords: ["emoji", "unicode", "icon", "表情"]
    ),
    BundledToolboxEntry(
      slug: "url-parser",
      title: "URL 解析器",
      subtitle: "拆解协议、主机、路径与查询参数",
      keywords: ["url", "uri", "query", "parse"]
    ),
    BundledToolboxEntry(
      slug: "regex-memo",
      title: "正则速查表",
      subtitle: "常用正则元字符、量词与分组速查",
      keywords: ["regex", "memo", "cheat", "速查"]
    ),
    BundledToolboxEntry(
      slug: "markdown-to-html",
      title: "Markdown 转 HTML",
      subtitle: "将 Markdown 文本渲染导出为 HTML",
      keywords: ["markdown", "md", "html", "convert"]
    ),
  ]

  public static func isValidSlug(_ slug: String) -> Bool {
    let bytes = slug.utf8
    guard bytes.count >= 1, bytes.count <= 64 else { return false }
    guard !slug.contains(".."), !slug.contains("/") else { return false }
    guard bytes.first != UInt8(ascii: "-"), bytes.last != UInt8(ascii: "-") else { return false }

    for byte in bytes {
      let isLower = (0x61...0x7A).contains(byte)
      let isDigit = (0x30...0x39).contains(byte)
      let isHyphen = byte == 0x2D
      if !(isLower || isDigit || isHyphen) {
        return false
      }
    }
    return true
  }

  public static func entry(for slug: String) -> BundledToolboxEntry? {
    guard isValidSlug(slug) else { return nil }
    return entries.first { $0.slug == slug }
  }

  public static func search(_ query: String) -> [BundledToolboxEntry] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return entries }
    let needle = trimmed.lowercased()

    var scored: [(entry: BundledToolboxEntry, rank: Int, index: Int)] = []
    for (idx, entry) in entries.enumerated() {
      let lowerSlug = entry.slug.lowercased()
      let lowerTitle = entry.title.lowercased()

      let rank: Int?
      if lowerSlug == needle {
        rank = 0
      } else if lowerSlug.hasPrefix(needle) {
        rank = 1
      } else if entry.keywords.contains(where: { $0.lowercased() == needle }) {
        rank = 2
      } else if lowerTitle.contains(needle) {
        rank = 3
      } else if entry.keywords.contains(where: { $0.lowercased().contains(needle) }) {
        rank = 4
      } else if lowerSlug.contains(needle) {
        rank = 5
      } else if entry.subtitle.lowercased().contains(needle) {
        rank = 6
      } else {
        rank = nil
      }

      if let rank {
        scored.append((entry, rank, idx))
      }
    }

    return scored
      .sorted { lhs, rhs in
        if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        return lhs.index < rhs.index
      }
      .map(\.entry)
  }
}
