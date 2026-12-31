import Combine
import DevPilotCore
import Foundation

struct LocalLLMPreferences: Codable, Equatable, Sendable {
  enum BackendMode: String, Codable, CaseIterable, Sendable {
    case managedLlamaServer
    case externalOllama

    var title: String {
      switch self {
      case .managedLlamaServer: "托管 llama-server（推荐）"
      case .externalOllama: "外部 Ollama (127.0.0.1:11434)"
      }
    }
  }

  var backendMode: BackendMode = .managedLlamaServer
  var enableOllamaFallback: Bool = true
  var activeModelID: String?
  var ollamaModelName: String = "qwen2.5:3b"
  var idleTimeoutSeconds: Int = 300
  var preferLocalBot: Bool = false
  var useChinaMirror: Bool = false

  enum CodingKeys: String, CodingKey {
    case backendMode
    case enableOllamaFallback
    case activeModelID
    case ollamaModelName
    case idleTimeoutSeconds
    case preferLocalBot
    case useChinaMirror
  }

  init() {}

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    backendMode =
      try container.decodeIfPresent(BackendMode.self, forKey: .backendMode) ?? .managedLlamaServer
    enableOllamaFallback =
      try container.decodeIfPresent(Bool.self, forKey: .enableOllamaFallback) ?? true
    activeModelID = try container.decodeIfPresent(String.self, forKey: .activeModelID)
    ollamaModelName =
      try container.decodeIfPresent(String.self, forKey: .ollamaModelName) ?? "qwen2.5:3b"
    idleTimeoutSeconds =
      try container.decodeIfPresent(Int.self, forKey: .idleTimeoutSeconds) ?? 300
    preferLocalBot = try container.decodeIfPresent(Bool.self, forKey: .preferLocalBot) ?? false
    useChinaMirror = try container.decodeIfPresent(Bool.self, forKey: .useChinaMirror) ?? false
  }

  static let idleTimeoutOptions: [(seconds: Int, label: String)] = [
    (60, "60 秒（1 分钟）"),
    (180, "180 秒（3 分钟）"),
    (300, "300 秒（5 分钟 · 默认）"),
    (600, "600 秒（10 分钟）"),
    (1800, "1800 秒（30 分钟）"),
  ]
}

@MainActor
final class LocalLLMPreferencesStore: ObservableObject {
  private static let storageKey = "MacDevPilot.localLLM.preferences.v1"
  private let userDefaults: UserDefaults

  @Published var values: LocalLLMPreferences {
    didSet { save() }
  }

  init(userDefaults: UserDefaults = .standard) {
    self.userDefaults = userDefaults
    if let data = userDefaults.data(forKey: Self.storageKey),
      let decoded = try? JSONDecoder().decode(LocalLLMPreferences.self, from: data)
    {
      self.values = decoded
    } else {
      self.values = LocalLLMPreferences()
    }
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(values) else { return }
    userDefaults.set(data, forKey: Self.storageKey)
  }
}

struct LocalLoopbackCredentials: GatewayCredentialStoring {
  func credential(for key: GatewayCredentialKey) async throws -> String {
    try Task.checkCancellation()
    return "local"
  }
}
