import CryptoKit
import Foundation

public enum TranslationDirection: Equatable, Sendable {
  case zhToEn
  case enToZh

  public var sourceCode: String {
    switch self {
    case .zhToEn: return "zh-CHS"
    case .enToZh: return "en"
    }
  }

  public var targetCode: String {
    switch self {
    case .zhToEn: return "en"
    case .enToZh: return "zh-CHS"
    }
  }

  public var displayBadge: String {
    switch self {
    case .zhToEn: return "中 → 英"
    case .enToZh: return "英 → 中"
    }
  }
}

/// Detects whether text is predominantly CJK to pick the natural translation direction.
public enum TranslationLanguageDetector {
  public static func detectDirection(for text: String) -> TranslationDirection {
    var cjkCount = 0
    var letterCount = 0
    for scalar in text.unicodeScalars {
      let v = scalar.value
      if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
        || (0xF900...0xFAFF).contains(v)
      {
        cjkCount += 1
      } else if scalar.properties.isAlphabetic {
        letterCount += 1
      }
    }
    return cjkCount > 0 && cjkCount * 3 >= letterCount ? .zhToEn : .enToZh
  }

  public static func llmMessages(for text: String) throws -> [OpenAIChatMessage] {
    let dir = detectDirection(for: text)
    let instruction: String
    switch dir {
    case .zhToEn:
      instruction =
        "You are a concise bilingual technical dictionary and translator. Translate the user's Chinese text into natural, idiomatic English. For single words/phrases, output the primary translation on line 1, and up to 2 short alternative senses on line 2. No preamble."
    case .enToZh:
      instruction =
        "你是简洁专业的中英技术词典与翻译助手。将用户输入的英文翻译为自然准确的中文。若为单词或短语，第 1 行输出最常用释义，第 2 行可选附 1 条简短词性/例句；长句直接输出译文。不要寒暄或多余解释。"
    }
    return [
      try OpenAIChatMessage(role: "system", content: instruction),
      try OpenAIChatMessage(role: "user", content: text),
    ]
  }
}

public enum YoudaoTranslateError: Error, Equatable, Sendable {
  case notConfigured
  case inputTooLarge
  case invalidInput
  case blockedSensitiveContent
  case networkFailure
  case apiError(String)
  case invalidResponse
}

public struct YoudaoTranslateResult: Equatable, Sendable {
  public let translation: String
  public let explains: [String]
  public let phonetic: String?
  public let direction: TranslationDirection

  public init(
    translation: String, explains: [String] = [], phonetic: String? = nil,
    direction: TranslationDirection
  ) {
    self.translation = translation
    self.explains = explains
    self.phonetic = phonetic
    self.direction = direction
  }
}

public protocol YoudaoHTTPTransport: Sendable {
  func postForm(url: URL, formBody: Data, timeout: TimeInterval) async throws -> (Data, Int)
}

public struct EphemeralYoudaoTransport: YoudaoHTTPTransport {
  private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
      nil
    }
  }

  public init() {}

  public func postForm(url: URL, formBody: Data, timeout: TimeInterval) async throws -> (Data, Int) {
    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.connectionProxyDictionary = [:]
    config.timeoutIntervalForRequest = timeout
    config.timeoutIntervalForResource = timeout

    let session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }

    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.httpBody = formBody
    request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw YoudaoTranslateError.networkFailure
    }
    return (data, http.statusCode)
  }
}

/// Optional Youdao Zhiyun v3 HTTPS translation client.
///
/// Opt-in only: requires user-configured Keychain `appKey` and `appSecret`.
/// Never places credentials in URL query strings, never logs secrets, blocks sensitive secrets
/// via `ClipboardSecretScanner`, disables proxies/cookies/redirects, and caps input at 4 KiB.
public struct YoudaoTranslateClient: Sendable {
  public static let endpointURL = URL(string: "https://openapi.youdao.com/api")!
  public static let maxInputBytes = 4 * 1_024
  public static let timeoutSeconds: TimeInterval = 15

  private let transport: any YoudaoHTTPTransport

  public init(transport: any YoudaoHTTPTransport = EphemeralYoudaoTransport()) {
    self.transport = transport
  }

  /// Official Youdao v3 input truncation: `len <= 20 ? q : q[0..<10] + len + q[len-10..<len]`.
  public static func truncatedInput(_ q: String) -> String {
    let chars = Array(q)
    guard chars.count > 20 else { return q }
    let head = String(chars.prefix(10))
    let tail = String(chars.suffix(10))
    return "\(head)\(chars.count)\(tail)"
  }

  public static func signV3(
    appKey: String, appSecret: String, query: String, salt: String, curtime: String
  ) -> String {
    let raw = appKey + truncatedInput(query) + salt + curtime + appSecret
    return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  public func translate(
    _ rawQuery: String, appKey: String, appSecret: String,
    salt: String = UUID().uuidString.lowercased(),
    now: Date = Date()
  ) async throws -> YoudaoTranslateResult {
    let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !appKey.isEmpty, !appSecret.isEmpty else { throw YoudaoTranslateError.notConfigured }
    guard !query.isEmpty, !query.contains("\0") else { throw YoudaoTranslateError.invalidInput }
    guard query.utf8.count <= Self.maxInputBytes else { throw YoudaoTranslateError.inputTooLarge }
    guard ClipboardSecretScanner.shared.firstMatch(in: query) == nil else {
      throw YoudaoTranslateError.blockedSensitiveContent
    }

    let direction = TranslationLanguageDetector.detectDirection(for: query)
    let curtime = String(Int(now.timeIntervalSince1970))
    let sign = Self.signV3(
      appKey: appKey, appSecret: appSecret, query: query, salt: salt, curtime: curtime)

    let fields: [(String, String)] = [
      ("q", query),
      ("from", direction.sourceCode),
      ("to", direction.targetCode),
      ("appKey", appKey),
      ("salt", salt),
      ("sign", sign),
      ("signType", "v3"),
      ("curtime", curtime),
    ]
    let formString = fields.map { key, value in
      "\(formEncode(key))=\(formEncode(value))"
    }.joined(separator: "&")

    let (data, statusCode) = try await transport.postForm(
      url: Self.endpointURL, formBody: Data(formString.utf8), timeout: Self.timeoutSeconds)
    guard statusCode == 200 else {
      throw YoudaoTranslateError.apiError("HTTP \(statusCode)")
    }
    guard data.count <= 256 * 1_024 else { throw YoudaoTranslateError.invalidResponse }

    struct Payload: Decodable {
      let errorCode: String
      let translation: [String]?
      let basic: Basic?
      struct Basic: Decodable {
        let phonetic: String?
        let explains: [String]?
      }
    }
    guard let decoded = try? JSONDecoder().decode(Payload.self, from: data) else {
      throw YoudaoTranslateError.invalidResponse
    }
    guard decoded.errorCode == "0" else {
      throw YoudaoTranslateError.apiError(decoded.errorCode)
    }
    let main = (decoded.translation ?? [])
      .map(GatewayTextSanitizer.sanitize)
      .filter { !$0.isEmpty }
      .joined(separator: "\n")
    guard !main.isEmpty else { throw YoudaoTranslateError.invalidResponse }
    let explains = (decoded.basic?.explains ?? []).prefix(4).map(GatewayTextSanitizer.sanitize)
    let phonetic = decoded.basic?.phonetic.map(GatewayTextSanitizer.sanitize)
    return YoudaoTranslateResult(
      translation: main, explains: explains, phonetic: phonetic, direction: direction)
  }

  private func formEncode(_ value: String) -> String {
    let allowed = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }
}
