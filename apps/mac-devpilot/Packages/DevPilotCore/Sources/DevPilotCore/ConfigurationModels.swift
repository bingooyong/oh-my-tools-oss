import CryptoKit
import Foundation

public enum ConfigurationError: Error, Equatable, Sendable {
  case unsupportedSchemaVersion
  case unknownField
  case duplicateYAMLKey
  case unsupportedYAMLConstruct
  case inputTooLarge
  case inputTooComplex
  case invalidValue
  case invalidToken
  case invalidLoopbackURL
  case duplicateServiceID
  case duplicateServiceIdentity
  case safetyInvariant
  case decodingFailed
  case encodingFailed
}

public struct GlobalSettings: Codable, Equatable, Sendable {
  public let refreshSeconds: Int
  public let launchAtLogin: Bool
  public let retainManagedServicesOnQuit: Bool
  public let scanPortsOnlyWhenVisible: Bool
  public let requireConfirmationForTerminate: Bool
  public let enableForceKill: Bool
  public let maxOperationOutputBytes: Int
  public let portStopGraceSeconds: Int

  public init(
    refreshSeconds: Int = 10,
    launchAtLogin: Bool = false,
    retainManagedServicesOnQuit: Bool = true,
    scanPortsOnlyWhenVisible: Bool = true,
    requireConfirmationForTerminate: Bool = true,
    enableForceKill: Bool = false,
    maxOperationOutputBytes: Int = 1_048_576,
    portStopGraceSeconds: Int = 5
  ) {
    self.refreshSeconds = refreshSeconds
    self.launchAtLogin = launchAtLogin
    self.retainManagedServicesOnQuit = retainManagedServicesOnQuit
    self.scanPortsOnlyWhenVisible = scanPortsOnlyWhenVisible
    self.requireConfirmationForTerminate = requireConfirmationForTerminate
    self.enableForceKill = enableForceKill
    self.maxOperationOutputBytes = maxOperationOutputBytes
    self.portStopGraceSeconds = portStopGraceSeconds
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case refreshSeconds, launchAtLogin, retainManagedServicesOnQuit, scanPortsOnlyWhenVisible
    case requireConfirmationForTerminate, enableForceKill, maxOperationOutputBytes,
      portStopGraceSeconds
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(
      refreshSeconds: try container.decodeIfPresent(Int.self, forKey: .init("refreshSeconds"))
        ?? 10,
      launchAtLogin: try container.decodeIfPresent(Bool.self, forKey: .init("launchAtLogin"))
        ?? false,
      retainManagedServicesOnQuit: try container.decodeIfPresent(
        Bool.self, forKey: .init("retainManagedServicesOnQuit")) ?? true,
      scanPortsOnlyWhenVisible: try container.decodeIfPresent(
        Bool.self, forKey: .init("scanPortsOnlyWhenVisible")) ?? true,
      requireConfirmationForTerminate: try container.decodeIfPresent(
        Bool.self, forKey: .init("requireConfirmationForTerminate")) ?? true,
      enableForceKill: try container.decodeIfPresent(Bool.self, forKey: .init("enableForceKill"))
        ?? false,
      maxOperationOutputBytes: try container.decodeIfPresent(
        Int.self, forKey: .init("maxOperationOutputBytes")) ?? 1_048_576,
      portStopGraceSeconds: try container.decodeIfPresent(
        Int.self, forKey: .init("portStopGraceSeconds")) ?? 5
    )
  }
}

public struct ToolPaths: Codable, Equatable, Sendable {
  public let colima: String
  public let tmux: String
  public let pnpm: String

  public init(colima: String = "auto", tmux: String = "auto", pnpm: String = "auto") {
    self.colima = colima
    self.tmux = tmux
    self.pnpm = pnpm
  }

  private enum CodingKeys: String, CodingKey, CaseIterable { case colima, tmux, pnpm }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(
      colima: try container.decodeIfPresent(String.self, forKey: .init("colima")) ?? "auto",
      tmux: try container.decodeIfPresent(String.self, forKey: .init("tmux")) ?? "auto",
      pnpm: try container.decodeIfPresent(String.self, forKey: .init("pnpm")) ?? "auto"
    )
  }
}

public struct ColimaConfiguration: Codable, Equatable, Sendable {
  public let profile: String

  public init(profile: String) { self.profile = profile }

  private enum CodingKeys: String, CodingKey, CaseIterable { case profile }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(profile: try container.decode(String.self, forKey: .init("profile")))
  }
}

public struct ServiceSafety: Codable, Equatable, Sendable {
  public let requireManagedOwnershipForStop: Bool
  public let rejectExternalPortOccupant: Bool

  public init(requireManagedOwnershipForStop: Bool = true, rejectExternalPortOccupant: Bool = true)
  {
    self.requireManagedOwnershipForStop = requireManagedOwnershipForStop
    self.rejectExternalPortOccupant = rejectExternalPortOccupant
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case requireManagedOwnershipForStop, rejectExternalPortOccupant
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(
      requireManagedOwnershipForStop: try container.decodeIfPresent(
        Bool.self, forKey: .init("requireManagedOwnershipForStop")) ?? true,
      rejectExternalPortOccupant: try container.decodeIfPresent(
        Bool.self, forKey: .init("rejectExternalPortOccupant")) ?? true
    )
  }
}

public struct HTTPHealthConfiguration: Codable, Equatable, Sendable {
  public let type: String
  public let url: String
  public let allowedStatusRanges: [String]
  public let startupTimeoutSeconds: Int
  public let probeIntervalSeconds: Int

  public init(
    type: String = "http",
    url: String,
    allowedStatusRanges: [String] = ["200-399"],
    startupTimeoutSeconds: Int = 90,
    probeIntervalSeconds: Int = 2
  ) {
    self.type = type
    self.url = url
    self.allowedStatusRanges = allowedStatusRanges
    self.startupTimeoutSeconds = startupTimeoutSeconds
    self.probeIntervalSeconds = probeIntervalSeconds
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case type, url, allowedStatusRanges, startupTimeoutSeconds, probeIntervalSeconds
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(
      type: try container.decodeIfPresent(String.self, forKey: .init("type")) ?? "http",
      url: try container.decode(String.self, forKey: .init("url")),
      allowedStatusRanges: try container.decodeIfPresent(
        [String].self, forKey: .init("allowedStatusRanges")) ?? ["200-399"],
      startupTimeoutSeconds: try container.decodeIfPresent(
        Int.self, forKey: .init("startupTimeoutSeconds")) ?? 90,
      probeIntervalSeconds: try container.decodeIfPresent(
        Int.self, forKey: .init("probeIntervalSeconds")) ?? 2
    )
  }
}

public struct TmuxProcessConfiguration: Codable, Equatable, Sendable {
  public let tmuxSession: String
  public let workingDirectory: String
  public let executable: String
  public let arguments: [String]
  public let unsetEnvironment: [String]
  public let environment: [String: String]
  public let logFile: String
  public let expectedPorts: [Int]
  public let health: HTTPHealthConfiguration
  public let safety: ServiceSafety

  public init(
    tmuxSession: String,
    workingDirectory: String,
    executable: String,
    arguments: [String],
    unsetEnvironment: [String],
    environment: [String: String],
    logFile: String,
    expectedPorts: [Int],
    health: HTTPHealthConfiguration,
    safety: ServiceSafety = ServiceSafety()
  ) {
    self.tmuxSession = tmuxSession
    self.workingDirectory = workingDirectory
    self.executable = executable
    self.arguments = arguments
    self.unsetEnvironment = unsetEnvironment
    self.environment = environment
    self.logFile = logFile
    self.expectedPorts = expectedPorts
    self.health = health
    self.safety = safety
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case tmuxSession, workingDirectory, executable, arguments, unsetEnvironment, environment
    case logFile, expectedPorts, health, safety
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(
      tmuxSession: try container.decode(String.self, forKey: .init("tmuxSession")),
      workingDirectory: try container.decode(String.self, forKey: .init("workingDirectory")),
      executable: try container.decode(String.self, forKey: .init("executable")),
      arguments: try container.decodeIfPresent([String].self, forKey: .init("arguments")) ?? [],
      unsetEnvironment: try container.decodeIfPresent(
        [String].self, forKey: .init("unsetEnvironment")) ?? [],
      environment: try container.decodeIfPresent(
        [String: String].self, forKey: .init("environment")) ?? [:],
      logFile: try container.decode(String.self, forKey: .init("logFile")),
      expectedPorts: try container.decodeIfPresent([Int].self, forKey: .init("expectedPorts"))
        ?? [],
      health: try container.decode(HTTPHealthConfiguration.self, forKey: .init("health")),
      safety: try container.decodeIfPresent(ServiceSafety.self, forKey: .init("safety"))
        ?? ServiceSafety()
    )
  }
}

public enum ServiceConfiguration: Codable, Equatable, Sendable {
  case colima(ColimaConfiguration)
  case tmuxProcess(TmuxProcessConfiguration)

  public var kind: ServiceKind {
    switch self {
    case .colima: return .colima
    case .tmuxProcess: return .tmuxProcess
    }
  }

  private enum CodingKeys: String, CodingKey { case kind, configuration }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(ServiceKind.self, forKey: .kind) {
    case .colima:
      self = .colima(try container.decode(ColimaConfiguration.self, forKey: .configuration))
    case .tmuxProcess:
      self = .tmuxProcess(
        try container.decode(TmuxProcessConfiguration.self, forKey: .configuration))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(kind, forKey: .kind)
    switch self {
    case .colima(let configuration): try container.encode(configuration, forKey: .configuration)
    case .tmuxProcess(let configuration):
      try container.encode(configuration, forKey: .configuration)
    }
  }
}

public struct DevPilotConfiguration: Codable, Equatable, Sendable {
  public let schemaVersion: Int
  public let settings: GlobalSettings
  public let toolPaths: ToolPaths
  public let services: [ServiceDefinition]

  public init(
    schemaVersion: Int, settings: GlobalSettings, toolPaths: ToolPaths,
    services: [ServiceDefinition]
  ) {
    self.schemaVersion = schemaVersion
    self.settings = settings
    self.toolPaths = toolPaths
    self.services = services
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case schemaVersion, settings, toolPaths, services
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    try rejectUnknownKeys(container, allowed: CodingKeys.allCases.map(\.rawValue))
    self.init(
      schemaVersion: try container.decode(Int.self, forKey: .init("schemaVersion")),
      settings: try container.decodeIfPresent(GlobalSettings.self, forKey: .init("settings"))
        ?? GlobalSettings(),
      toolPaths: try container.decodeIfPresent(ToolPaths.self, forKey: .init("toolPaths"))
        ?? ToolPaths(),
      services: try container.decodeIfPresent([ServiceDefinition].self, forKey: .init("services"))
        ?? []
    )
  }
}

public struct ConfigurationDigest: Codable, Equatable, Hashable, Sendable {
  public let rawValue: String

  public init(rawValue: String) { self.rawValue = rawValue }

  static func make(for configuration: DevPilotConfiguration) throws -> ConfigurationDigest {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(configuration) else {
      throw ConfigurationError.encodingFailed
    }
    return ConfigurationDigest(
      rawValue: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
  }
}

public struct ConfigSnapshot: Equatable, Sendable {
  public let configuration: DevPilotConfiguration
  public let digest: ConfigurationDigest

  public init(configuration: DevPilotConfiguration) throws {
    try ConfigurationValidator.validate(configuration)
    self.configuration = configuration
    self.digest = try ConfigurationDigest.make(for: configuration)
  }
}

extension ServiceDefinition: Codable {
  private enum CodingKeys: String, CodingKey, CaseIterable {
    case id, kind, name, enabled, profile, tmuxSession, workingDirectory, executable, arguments
    case unsetEnvironment, environment, logFile, expectedPorts, health, safety
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    let kind = try container.decode(ServiceKind.self, forKey: .init("kind"))
    let common = ["id", "kind", "name", "enabled"]
    switch kind {
    case .colima:
      try rejectUnknownKeys(container, allowed: common + ["profile"])
      self.init(
        id: try container.decode(String.self, forKey: .init("id")),
        name: try container.decode(String.self, forKey: .init("name")),
        enabled: try container.decodeIfPresent(Bool.self, forKey: .init("enabled")) ?? true,
        config: .colima(
          ColimaConfiguration(profile: try container.decode(String.self, forKey: .init("profile"))))
      )
    case .tmuxProcess:
      try rejectUnknownKeys(
        container,
        allowed: common + [
          "tmuxSession", "workingDirectory", "executable", "arguments", "unsetEnvironment",
          "environment",
          "logFile", "expectedPorts", "health", "safety",
        ])
      self.init(
        id: try container.decode(String.self, forKey: .init("id")),
        name: try container.decode(String.self, forKey: .init("name")),
        enabled: try container.decodeIfPresent(Bool.self, forKey: .init("enabled")) ?? true,
        config: .tmuxProcess(
          TmuxProcessConfiguration(
            tmuxSession: try container.decode(String.self, forKey: .init("tmuxSession")),
            workingDirectory: try container.decode(String.self, forKey: .init("workingDirectory")),
            executable: try container.decode(String.self, forKey: .init("executable")),
            arguments: try container.decodeIfPresent([String].self, forKey: .init("arguments"))
              ?? [],
            unsetEnvironment: try container.decodeIfPresent(
              [String].self, forKey: .init("unsetEnvironment")) ?? [],
            environment: try container.decodeIfPresent(
              [String: String].self, forKey: .init("environment")) ?? [:],
            logFile: try container.decode(String.self, forKey: .init("logFile")),
            expectedPorts: try container.decodeIfPresent([Int].self, forKey: .init("expectedPorts"))
              ?? [],
            health: try container.decode(HTTPHealthConfiguration.self, forKey: .init("health")),
            safety: try container.decodeIfPresent(ServiceSafety.self, forKey: .init("safety"))
              ?? ServiceSafety()
          )
        )
      )
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: StrictCodingKey.self)
    try container.encode(id, forKey: .init("id"))
    try container.encode(kind, forKey: .init("kind"))
    try container.encode(name, forKey: .init("name"))
    try container.encode(enabled, forKey: .init("enabled"))
    switch config {
    case .colima(let configuration):
      try container.encode(configuration.profile, forKey: .init("profile"))
    case .tmuxProcess(let configuration):
      try container.encode(configuration.tmuxSession, forKey: .init("tmuxSession"))
      try container.encode(configuration.workingDirectory, forKey: .init("workingDirectory"))
      try container.encode(configuration.executable, forKey: .init("executable"))
      try container.encode(configuration.arguments, forKey: .init("arguments"))
      try container.encode(configuration.unsetEnvironment, forKey: .init("unsetEnvironment"))
      try container.encode(configuration.environment, forKey: .init("environment"))
      try container.encode(configuration.logFile, forKey: .init("logFile"))
      try container.encode(configuration.expectedPorts, forKey: .init("expectedPorts"))
      try container.encode(configuration.health, forKey: .init("health"))
      try container.encode(configuration.safety, forKey: .init("safety"))
    }
  }
}

struct StrictCodingKey: CodingKey, Hashable {
  let stringValue: String
  let intValue: Int?

  init(_ stringValue: String) {
    self.stringValue = stringValue
    intValue = nil
  }
  init?(stringValue: String) { self.init(stringValue) }
  init?(intValue: Int) { return nil }
}

private func rejectUnknownKeys(
  _ container: KeyedDecodingContainer<StrictCodingKey>,
  allowed: [String]
) throws {
  guard container.allKeys.allSatisfy({ allowed.contains($0.stringValue) }) else {
    throw ConfigurationError.unknownField
  }
}
