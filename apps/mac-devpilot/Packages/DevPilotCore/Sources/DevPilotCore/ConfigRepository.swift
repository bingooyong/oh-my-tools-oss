import Foundation

public enum ConfigRepositoryError: Error, Equatable, Sendable {
  case missing, unsafeStorage, ioFailed, conflict, readOnly, invalidTrust, verificationFailed
  case invalidConfiguration(ConfigurationError)

  public var message: String {
    switch self {
    case .missing: "尚未创建服务配置。"
    case .unsafeStorage: "配置目录或文件权限、链接或身份不安全，已停止读取和修改。"
    case .ioFailed: "配置读写失败，未授权执行任何服务。"
    case .conflict: "配置已在其他位置修改，请重新加载后保存。"
    case .readOnly: "当前配置只读，原文件已保留。"
    case .invalidTrust: "本机服务授权记录无法验证，需要恢复授权记录。"
    case .verificationFailed: "配置写入后回读校验失败，请重新加载。"
    case .invalidConfiguration(.unsupportedSchemaVersion): "配置版本不受支持，原文已保留。"
    case .invalidConfiguration: "配置无法通过校验，原文已保留；最后可用配置仅供查看。"
    }
  }
}

public struct ConfigRepositoryState: Equatable, Sendable {
  /// Monotonic within this repository instance; consumers can discard out-of-order responses.
  public let observationSequence: UInt64
  /// May be the last-known-good document. Display only unless activeSnapshot is non-nil.
  public let snapshot: ConfigSnapshot?
  public let revision: String
  public let diagnostic: ConfigRepositoryError?
  public let unsupportedServices: [UnsupportedServiceSummary]
  public var isMissing: Bool { diagnostic == .missing }
  public var isReadOnly: Bool { diagnostic != nil }
  public var activeSnapshot: ConfigSnapshot? { isReadOnly ? nil : snapshot }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.snapshot == rhs.snapshot && lhs.revision == rhs.revision
      && lhs.diagnostic == rhs.diagnostic && lhs.unsupportedServices == rhs.unsupportedServices
  }
}

/// The sole file boundary for service definitions and local execution-plan approvals.
/// None of its methods perform discovery, service actions or login registration.
public actor ConfigRepository {
  public static let configurationFileName = "config.yaml"
  public static let backupFileName = "config.previous.yaml"
  public static let lastGoodFileName = "config.last-good.yaml"
  public static let trustFileName = "service-trust.json"

  private let storage: CatalogPrivateDirectory
  private var lastGood: ConfigSnapshot?
  private var lastGoodLoaded = false
  private var raw: Data?
  private var observationSequence: UInt64 = 0
  private var configurationCache: (data: Data, result: ConfigurationCacheResult)?
  private var trustCache: (data: Data, envelope: TrustEnvelope)?
  private var invalidTrustData: Data?
  private var executionDigestsCache:
    (
      configurationDigest: ConfigurationDigest, values: [String: String]
    )?
  private var trustedServiceIDsCache:
    (
      configurationDigest: ConfigurationDigest, trustData: Data, ids: Set<String>
    )?
  private var statLoadCache:
    (
      configStat: CatalogPrivateDirectory.FileStatSignature?,
      lastGoodStat: CatalogPrivateDirectory.FileStatSignature?,
      trustStat: CatalogPrivateDirectory.FileStatSignature?,
      diagnostic: ConfigRepositoryError?,
      revision: String,
      unsupportedServices: [UnsupportedServiceSummary]
    )?
  private var statTrustedCache:
    (
      expectedRevision: String,
      configStat: CatalogPrivateDirectory.FileStatSignature,
      trustStat: CatalogPrivateDirectory.FileStatSignature?,
      ids: Set<String>
    )?

  private enum ConfigurationCacheResult {
    case active(ConfigSnapshot)
    case rejected(ConfigRepositoryError, [UnsupportedServiceSummary])
  }

  public init(directory: URL) throws {
    storage = try CatalogPrivateDirectory(directory: directory)
  }

  public func load() -> ConfigRepositoryState {
    observationSequence &+= 1
    do {
      try storage.validateIdentity()
      let configStat = try storage.statSignature(Self.configurationFileName)
      let lastGoodStat = try storage.statSignature(Self.lastGoodFileName)
      let trustStat = try storage.statSignature(Self.trustFileName)
      if lastGoodLoaded, let cached = statLoadCache,
        cached.configStat == configStat,
        cached.lastGoodStat == lastGoodStat,
        cached.trustStat == trustStat
      {
        return state(
          diagnostic: cached.diagnostic,
          revision: cached.revision,
          unsupportedServices: cached.unsupportedServices
        )
      }
      if !lastGoodLoaded {
        if let data = try storage.read(Self.lastGoodFileName),
          let configuration = try? ConfigurationCodec.decode(data)
        {
          lastGood = try ConfigSnapshot(configuration: configuration)
        }
        lastGoodLoaded = true
      }
      raw = try storage.read(Self.configurationFileName)
      guard let data = raw else {
        try reconcileTrust(with: nil)
        statLoadCache = (
          configStat: try? storage.statSignature(Self.configurationFileName),
          lastGoodStat: try? storage.statSignature(Self.lastGoodFileName),
          trustStat: try? storage.statSignature(Self.trustFileName),
          diagnostic: .missing,
          revision: "missing",
          unsupportedServices: []
        )
        statTrustedCache = nil
        return state(diagnostic: .missing, revision: "missing")
      }
      let revision = CatalogStorageValidation.digest(data)
      let cached = configurationCache?.data == data ? configurationCache?.result : nil
      let result = cached ?? decodeConfiguration(data)
      if cached == nil { configurationCache = (data, result) }
      switch result {
      case .rejected(let diagnostic, let unsupported):
        try reconcileTrust(with: nil)
        statLoadCache = (
          configStat: try? storage.statSignature(Self.configurationFileName),
          lastGoodStat: try? storage.statSignature(Self.lastGoodFileName),
          trustStat: try? storage.statSignature(Self.trustFileName),
          diagnostic: diagnostic,
          revision: revision,
          unsupportedServices: unsupported
        )
        statTrustedCache = nil
        return state(diagnostic: diagnostic, revision: revision, unsupportedServices: unsupported)
      case .active(let snapshot):
        try reconcileTrust(with: snapshot)
        let previous = try storage.read(Self.lastGoodFileName)
        if previous != data {
          try storage.replace(data, named: Self.lastGoodFileName, expected: previous)
        }
        guard try storage.read(Self.configurationFileName) == data else {
          throw ConfigRepositoryError.conflict
        }
        lastGood = snapshot
        statLoadCache = (
          configStat: try? storage.statSignature(Self.configurationFileName),
          lastGoodStat: try? storage.statSignature(Self.lastGoodFileName),
          trustStat: try? storage.statSignature(Self.trustFileName),
          diagnostic: nil,
          revision: revision,
          unsupportedServices: []
        )
        return state(diagnostic: nil, revision: revision)
      }
    } catch {
      // Unsafe storage must not leak its raw bytes through an earlier successful read.
      raw = nil
      statLoadCache = nil
      statTrustedCache = nil
      return state(
        diagnostic: error as? ConfigRepositoryError ?? .ioFailed, revision: "unavailable")
    }
  }

  /// Exclusively installs the first configuration; a concurrently created file is never replaced.
  @discardableResult
  public func initializeIfMissing(_ configuration: DevPilotConfiguration) throws
    -> ConfigRepositoryState
  {
    let current = load()
    if !current.isMissing { return current }
    let data = try ConfigurationCodec.encode(configuration)
    try storage.replace(data, named: Self.configurationFileName, expected: nil)
    return try verifySaved(data)
  }

  @discardableResult
  public func save(_ configuration: DevPilotConfiguration, expectedRevision: String) throws
    -> ConfigRepositoryState
  {
    let data = try ConfigurationCodec.encode(configuration)
    return try commit(data, expectedRevision: expectedRevision, clearApprovals: false)
  }

  /// Import validates the entire document before writing and never imports or creates approval.
  @discardableResult
  public func importConfiguration(_ data: Data, expectedRevision: String) throws
    -> ConfigRepositoryState
  {
    _ = try ConfigurationCodec.decode(data)
    return try commit(data, expectedRevision: expectedRevision, clearApprovals: true)
  }

  /// An explicit source-editor boundary; callers must not log or preview these sensitive bytes.
  public func rawDocument() -> Data? {
    _ = load()
    return raw
  }

  /// A disabled, redacted template. All argv and environment values need review/replacement.
  /// No local approval, PID, runtime identity or ownership metadata is included.
  public func exportConfiguration() throws -> Data {
    guard let snapshot = load().activeSnapshot else { throw ConfigRepositoryError.readOnly }
    let configuration = snapshot.configuration
    let services = configuration.services.map { service in
      let config: ServiceConfiguration
      switch service.config {
      case .colima: config = service.config
      case .tmuxProcess(let process):
        config = .tmuxProcess(
          TmuxProcessConfiguration(
            tmuxSession: process.tmuxSession, workingDirectory: process.workingDirectory,
            executable: process.executable, arguments: process.arguments.map { _ in "<redacted>" },
            unsetEnvironment: process.unsetEnvironment,
            environment: process.environment.mapValues { _ in "<redacted>" },
            logFile: process.logFile, expectedPorts: process.expectedPorts,
            health: process.health, safety: process.safety))
      }
      return ServiceDefinition(id: service.id, name: service.name, enabled: false, config: config)
    }
    return try ConfigurationCodec.encode(
      DevPilotConfiguration(
        schemaVersion: configuration.schemaVersion, settings: configuration.settings,
        toolPaths: configuration.toolPaths, services: services))
  }

  public func approve(serviceID: String, expectedRevision: String) throws {
    let snapshot = try requireCurrent(expectedRevision)
    guard let service = snapshot.configuration.services.first(where: { $0.id == serviceID }) else {
      throw ConfigRepositoryError.conflict
    }
    let (data, envelope) = try readTrust()
    var approvals = envelope.approvals
    approvals[serviceID] = try ServiceExecutionDigest.make(
      service: service, toolPaths: snapshot.configuration.toolPaths
    ).rawValue
    try writeTrust(approvals, expected: data)
    // Recheck the source after the approval write. A concurrent edit cannot become trusted.
    guard
      try storage.read(Self.configurationFileName).map(CatalogStorageValidation.digest)
        == expectedRevision
    else {
      try reconcileTrust(with: nil)
      throw ConfigRepositoryError.conflict
    }
  }

  public func revoke(serviceID: String, expectedRevision: String) throws {
    _ = try requireCurrent(expectedRevision)
    let (data, envelope) = try readTrust()
    var approvals = envelope.approvals
    approvals.removeValue(forKey: serviceID)
    if approvals != envelope.approvals { try writeTrust(approvals, expected: data) }
  }

  public func isTrusted(serviceID: String, expectedRevision: String) -> Bool {
    trustedServiceIDs(expectedRevision: expectedRevision).contains(serviceID)
  }

  /// One fresh source/trust check for list refresh; it does not authorize a future operation.
  public func trustedServiceIDs(expectedRevision: String) -> Set<String> {
    do {
      try storage.validateIdentity()
      if let configStat = try storage.statSignature(Self.configurationFileName),
        let trustStat = try? storage.statSignature(Self.trustFileName),
        let cached = statTrustedCache,
        cached.expectedRevision == expectedRevision,
        cached.configStat == configStat,
        cached.trustStat == trustStat
      {
        return cached.ids
      }
      let snapshot = try requireCurrent(expectedRevision)
      let (data, envelope) = try readTrust()
      let trusted = try trustedServiceIDs(
        snapshot: snapshot, approvals: envelope.approvals, trustData: data)
      guard
        try storage.read(Self.configurationFileName).map(CatalogStorageValidation.digest)
          == expectedRevision
      else { return [] }
      if let configStat = try storage.statSignature(Self.configurationFileName) {
        statTrustedCache = (
          expectedRevision: expectedRevision,
          configStat: configStat,
          trustStat: try? storage.statSignature(Self.trustFileName),
          ids: trusted
        )
      }
      return trusted
    } catch {
      statTrustedCache = nil
      return []
    }
  }

  private func state(
    diagnostic: ConfigRepositoryError?, revision: String,
    unsupportedServices: [UnsupportedServiceSummary] = []
  ) -> ConfigRepositoryState {
    ConfigRepositoryState(
      observationSequence: observationSequence,
      snapshot: lastGood, revision: revision, diagnostic: diagnostic,
      unsupportedServices: unsupportedServices)
  }

  private func requireCurrent(_ expectedRevision: String) throws -> ConfigSnapshot {
    let current = load()
    guard current.revision == expectedRevision else { throw ConfigRepositoryError.conflict }
    guard let snapshot = current.activeSnapshot else { throw ConfigRepositoryError.readOnly }
    return snapshot
  }

  private func decodeConfiguration(_ data: Data) -> ConfigurationCacheResult {
    do {
      return .active(try ConfigSnapshot(configuration: ConfigurationCodec.decode(data)))
    } catch {
      let inspection = try? ConfigurationCodec.inspectDocument(data)
      let unsupported =
        inspection?.services.filter {
          inspection?.schemaVersion != 1 || ServiceKind(rawValue: $0.kind) == nil
        } ?? []
      let diagnostic: ConfigurationError =
        inspection.map { $0.schemaVersion != 1 } == true
        ? .unsupportedSchemaVersion : (error as? ConfigurationError ?? .decodingFailed)
      return .rejected(.invalidConfiguration(diagnostic), unsupported)
    }
  }

  private func commit(_ data: Data, expectedRevision: String, clearApprovals: Bool) throws
    -> ConfigRepositoryState
  {
    let current = load()
    guard current.revision == expectedRevision else { throw ConfigRepositoryError.conflict }
    guard !current.isReadOnly || current.isMissing else { throw ConfigRepositoryError.readOnly }
    let original = raw
    if clearApprovals { try reconcileTrust(with: nil) }
    if let original {
      let previous = try storage.read(Self.backupFileName)
      try storage.replace(original, named: Self.backupFileName, expected: previous)
    }
    try storage.replace(data, named: Self.configurationFileName, expected: original)
    return try verifySaved(data)
  }

  private func verifySaved(_ data: Data) throws -> ConfigRepositoryState {
    statLoadCache = nil
    statTrustedCache = nil
    let result = load()
    guard result.activeSnapshot != nil, result.revision == CatalogStorageValidation.digest(data)
    else { throw ConfigRepositoryError.verificationFailed }
    return result
  }

  private struct TrustEnvelope: Codable {
    let schemaVersion: Int
    let approvals: [String: String]
  }

  private func readTrust() throws -> (Data?, TrustEnvelope) {
    guard let data = try storage.read(Self.trustFileName) else {
      return (nil, TrustEnvelope(schemaVersion: 1, approvals: [:]))
    }
    if let cache = trustCache, cache.data == data { return (data, cache.envelope) }
    if invalidTrustData == data { throw ConfigRepositoryError.invalidTrust }
    do {
      try CatalogJSONPreflight.validate(data, maximumBytes: 262_144)
      guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
        Set(root.keys) == ["schemaVersion", "approvals"]
      else { throw ConfigRepositoryError.invalidTrust }
      let envelope = try JSONDecoder().decode(TrustEnvelope.self, from: data)
      guard envelope.schemaVersion == 1, envelope.approvals.count <= 1_000,
        envelope.approvals.allSatisfy({ id, digest in
          CatalogStorageValidation.validIdentifier(id) && digest.utf8.count == 64
            && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        })
      else { throw ConfigRepositoryError.invalidTrust }
      trustCache = (data, envelope)
      invalidTrustData = nil
      return (data, envelope)
    } catch {
      invalidTrustData = data
      throw ConfigRepositoryError.invalidTrust
    }
  }

  private func writeTrust(_ approvals: [String: String], expected: Data?) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(TrustEnvelope(schemaVersion: 1, approvals: approvals))
    guard data.count <= 262_144 else { throw ConfigRepositoryError.invalidTrust }
    try storage.replace(data, named: Self.trustFileName, expected: expected)
    trustCache = (data, TrustEnvelope(schemaVersion: 1, approvals: approvals))
    invalidTrustData = nil
    trustedServiceIDsCache = nil
    statLoadCache = nil
    statTrustedCache = nil
  }

  private func reconcileTrust(with snapshot: ConfigSnapshot?) throws {
    let (data, envelope) = try readTrust()
    guard let snapshot else {
      if !envelope.approvals.isEmpty { try writeTrust([:], expected: data) }
      return
    }
    guard !envelope.approvals.isEmpty else { return }
    let digests = try executionDigests(for: snapshot)
    let retained = envelope.approvals.filter { digests[$0.key] == $0.value }
    if retained != envelope.approvals { try writeTrust(retained, expected: data) }
  }

  private func trustedServiceIDs(
    snapshot: ConfigSnapshot, approvals: [String: String], trustData: Data?
  ) throws -> Set<String> {
    guard !approvals.isEmpty else { return [] }
    if let trustData, let cache = trustedServiceIDsCache,
      cache.configurationDigest == snapshot.digest, cache.trustData == trustData
    {
      return cache.ids
    }
    var trusted = Set<String>()
    let digests = try executionDigests(for: snapshot)
    for service in snapshot.configuration.services where service.enabled {
      guard let approval = approvals[service.id], let digest = digests[service.id] else { continue }
      if approval == digest { trusted.insert(service.id) }
    }
    if let trustData { trustedServiceIDsCache = (snapshot.digest, trustData, trusted) }
    return trusted
  }

  private func executionDigests(for snapshot: ConfigSnapshot) throws -> [String: String] {
    if let cache = executionDigestsCache, cache.configurationDigest == snapshot.digest {
      return cache.values
    }
    let values = try Dictionary(
      uniqueKeysWithValues: snapshot.configuration.services.map { service in
        (
          service.id,
          try ServiceExecutionDigest.make(
            service: service, toolPaths: snapshot.configuration.toolPaths
          ).rawValue
        )
      })
    executionDigestsCache = (snapshot.digest, values)
    return values
  }
}
