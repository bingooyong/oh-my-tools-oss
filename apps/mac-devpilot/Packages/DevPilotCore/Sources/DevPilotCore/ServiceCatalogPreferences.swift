import Combine
import CryptoKit
import Foundation

public struct ServiceCatalogPreferences: Codable, Equatable, Sendable {
  public var visible: Bool
  public var autoStart: Bool
  public var favorite: Bool
  public var sortIndex: Int

  public init(
    visible: Bool = true, autoStart: Bool = false, favorite: Bool = false, sortIndex: Int = 0
  ) {
    self.visible = visible
    self.autoStart = autoStart
    self.favorite = favorite
    self.sortIndex = sortIndex
  }
}

public enum ServiceCatalogPreferencesError: Error, Equatable, Sendable {
  case invalidStoredValue, unsupportedVersion, invalidValue, conflict, readOnly, verificationFailed

  public var message: String {
    switch self {
    case .invalidStoredValue: "服务显示设置无法读取，原值已保留，自动启动已关闭。"
    case .unsupportedVersion: "服务显示设置版本较新，原值已保留，自动启动已关闭。"
    case .invalidValue: "服务显示设置格式或范围无效。"
    case .conflict: "服务显示设置已被修改，请重新加载后保存。"
    case .readOnly: "服务显示设置处于只读状态，未覆盖原值。"
    case .verificationFailed: "服务显示设置写入后校验失败，请重新加载。"
    }
  }
}

/// UI choices are keyed by a stable service ID, never by its display name or list position.
/// Corrupt and future envelopes are preserved; an absent preference never opts into startup.
@MainActor
public final class ServiceCatalogPreferencesStore: ObservableObject {
  public nonisolated static let storageKey = "devpilot.services.preferences"
  public nonisolated static let maximumBytes = 262_144
  @Published public private(set) var values: [String: ServiceCatalogPreferences] = [:]
  @Published public private(set) var revision = "missing"
  @Published public private(set) var error: ServiceCatalogPreferencesError?
  public var isReadOnly: Bool { error != nil }
  public private(set) var migrationCompleted = false

  private let defaults: UserDefaults
  private var legacyBackupBase64: String?
  private var lastRawData: Data?
  private var hasCachedMissing = false

  private static let legacyKeys: Set<String> = [
    "devpilot.maintenance.version", "devpilot.show.colima", "devpilot.show.dsh",
    "devpilot.autostart.colima", "devpilot.autostart.dsh", "devpilot.dsh.workingDirectory",
    "devpilot.dsh.skipBuild",
  ]

  public init(preferences: UserDefaults = .standard) {
    defaults = preferences
    reload()
  }

  public func preference(for serviceID: String) -> ServiceCatalogPreferences {
    guard !isReadOnly else { return ServiceCatalogPreferences() }
    return values[serviceID] ?? ServiceCatalogPreferences()
  }

  public func reload() {
    let object = defaults.object(forKey: Self.storageKey)
    if error != .verificationFailed {
      if object == nil && hasCachedMissing { return }
      if let data = object as? Data, let cached = lastRawData, data == cached { return }
    }
    let nextRevision = Self.fingerprint(object)
    // A failed write clears the in-memory values even if the persisted revision survives.
    if nextRevision == revision && error != .verificationFailed {
      lastRawData = object as? Data
      hasCachedMissing = (object == nil)
      return
    }
    var nextValues: [String: ServiceCatalogPreferences] = [:]
    var nextError: ServiceCatalogPreferencesError?
    var nextMigrationCompleted = false
    var nextLegacyBackupBase64: String?
    if let object {
      do {
        guard let data = object as? Data else {
          throw ServiceCatalogPreferencesError.invalidStoredValue
        }
        let envelope = try Self.decode(data)
        nextValues = envelope.byServiceID
        nextMigrationCompleted = envelope.migrationCompleted
        nextLegacyBackupBase64 = envelope.legacyBackupBase64
      } catch {
        nextError = error as? ServiceCatalogPreferencesError ?? .invalidStoredValue
      }
    }
    migrationCompleted = nextMigrationCompleted
    legacyBackupBase64 = nextLegacyBackupBase64
    lastRawData = object as? Data
    hasCachedMissing = (object == nil)
    // Decode before publishing: retained menu content must not see a cleared intermediate map.
    if revision != nextRevision { revision = nextRevision }
    if values != nextValues { values = nextValues }
    if error != nextError { error = nextError }
  }

  public func save(
    _ updated: [String: ServiceCatalogPreferences], expectedRevision: String
  ) throws {
    guard !isReadOnly else { throw ServiceCatalogPreferencesError.readOnly }
    guard expectedRevision == revision,
      Self.fingerprint(defaults.object(forKey: Self.storageKey)) == expectedRevision
    else { throw ServiceCatalogPreferencesError.conflict }
    try write(
      Envelope(
        schemaVersion: 1, byServiceID: updated, migrationCompleted: migrationCompleted,
        legacyBackupBase64: legacyBackupBase64))
  }

  /// Call only after the corresponding initial configuration was saved and read back successfully.
  /// Existing envelopes and legacy keys are never replaced or removed by migration.
  public func migrateIfMissing(_ initial: [String: ServiceCatalogPreferences]) throws {
    guard defaults.object(forKey: Self.storageKey) == nil else {
      reload()
      return
    }
    guard revision == "missing", !isReadOnly else {
      throw ServiceCatalogPreferencesError.conflict
    }
    let legacy = Self.legacyKeys.reduce(into: [String: Any]()) { result, key in
      if let value = defaults.object(forKey: key) { result[key] = value }
    }
    let backup = try PropertyListSerialization.data(
      fromPropertyList: legacy, format: .binary, options: 0)
    try write(
      Envelope(
        schemaVersion: 1, byServiceID: initial, migrationCompleted: true,
        legacyBackupBase64: backup.base64EncodedString()))
  }

  private struct Envelope: Codable {
    let schemaVersion: Int
    let byServiceID: [String: ServiceCatalogPreferences]
    let migrationCompleted: Bool
    let legacyBackupBase64: String?
  }

  private func write(_ envelope: Envelope) throws {
    try Self.validate(envelope.byServiceID)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(envelope)
    guard data.count <= Self.maximumBytes else { throw ServiceCatalogPreferencesError.invalidValue }
    _ = try Self.decode(data)
    defaults.set(data, forKey: Self.storageKey)
    guard defaults.data(forKey: Self.storageKey) == data else {
      error = .verificationFailed
      values = [:]
      throw ServiceCatalogPreferencesError.verificationFailed
    }
    reload()
  }

  private static func decode(_ data: Data) throws -> Envelope {
    try CatalogJSONPreflight.validate(data, maximumBytes: maximumBytes)
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      Set(object.keys).isSuperset(of: ["schemaVersion", "byServiceID", "migrationCompleted"]),
      Set(object.keys).isSubset(of: [
        "schemaVersion", "byServiceID", "migrationCompleted", "legacyBackupBase64",
      ]),
      let entries = object["byServiceID"] as? [String: Any], entries.count <= 1_000
    else { throw ServiceCatalogPreferencesError.invalidStoredValue }
    for entry in entries.values {
      guard let fields = entry as? [String: Any],
        Set(fields.keys) == ["visible", "autoStart", "favorite", "sortIndex"]
      else { throw ServiceCatalogPreferencesError.invalidStoredValue }
    }
    let envelope: Envelope
    do { envelope = try JSONDecoder().decode(Envelope.self, from: data) } catch {
      throw ServiceCatalogPreferencesError.invalidStoredValue
    }
    guard envelope.schemaVersion == 1 else {
      throw ServiceCatalogPreferencesError.unsupportedVersion
    }
    if let encoded = envelope.legacyBackupBase64 {
      guard let backup = Data(base64Encoded: encoded), backup.count <= maximumBytes,
        backup.base64EncodedString() == encoded, backup.starts(with: Data("bplist00".utf8)),
        let original = try? PropertyListSerialization.propertyList(
          from: backup, options: [], format: nil) as? [String: Any],
        Set(original.keys).isSubset(of: legacyKeys)
      else { throw ServiceCatalogPreferencesError.invalidStoredValue }
    }
    try validate(envelope.byServiceID)
    return envelope
  }

  private static func validate(_ values: [String: ServiceCatalogPreferences]) throws {
    guard values.count <= 1_000 else { throw ServiceCatalogPreferencesError.invalidValue }
    for (id, preference) in values {
      guard CatalogStorageValidation.validIdentifier(id),
        (-1_000_000...1_000_000).contains(preference.sortIndex)
      else { throw ServiceCatalogPreferencesError.invalidValue }
    }
  }

  private static func fingerprint(_ object: Any?) -> String {
    guard let object else { return "missing" }
    guard
      let data = try? PropertyListSerialization.data(
        fromPropertyList: object, format: .binary, options: 0)
    else { return "invalid" }
    return CatalogStorageValidation.digest(data)
  }
}

enum CatalogStorageValidation {
  static func validIdentifier(_ value: String) -> Bool {
    (1...128).contains(value.utf8.count)
      && value.utf8.allSatisfy {
        $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0)
          || (65...90).contains($0) || (97...122).contains($0)
      }
  }

  private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

  static func digest(_ data: Data) -> String {
    let hash = SHA256.hash(data: data)
    var out = [UInt8]()
    out.reserveCapacity(64)
    for byte in hash {
      out.append(hexDigits[Int(byte >> 4)])
      out.append(hexDigits[Int(byte & 0x0F)])
    }
    return String(decoding: out, as: UTF8.self)
  }
}
