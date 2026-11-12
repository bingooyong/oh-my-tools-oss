import Combine
import CryptoKit
import Foundation

/// Draft values are validated as a whole before publishing or persistence.
public struct PortsPreferences: Equatable, Sendable {
  public var enabled = true
  public var refreshOnOpen = true
  public var refreshIntervalSeconds = 10
  public var scanTimeoutSeconds = 3
  public var showSystemProcesses = true
  public var showIPv6 = true
  public var showLoopback = true
  public var enableTermination = false
  public var allowForceKill = false
  public var favorites: [UInt16] = []
  public var protectedPorts: [UInt16] = []
  public var defaultFilter: PortListFilter = .all
  public var showAssociatedFirst = true
  public var auditRetentionDays = 7
  public var auditMaximumBytes = 3_145_728

  public init() {}

  public var auditRetentionPolicy: PortAuditRetentionPolicy {
    // Only a validated settings snapshot is published by PortsPreferencesStore.
    PortAuditRetentionPolicy(days: auditRetentionDays, maximumBytes: auditMaximumBytes)
  }

  func validate() throws {
    guard (5...60).contains(refreshIntervalSeconds), (1...10).contains(scanTimeoutSeconds),
      (1...30).contains(auditRetentionDays),
      (1_048_576...16_777_216).contains(auditMaximumBytes),
      Self.validPorts(favorites), Self.validPorts(protectedPorts)
    else { throw PortsPreferencesError.invalidSettings }
  }

  private static func validPorts(_ ports: [UInt16]) -> Bool {
    ports.count <= 128 && !ports.contains(0) && Set(ports).count == ports.count
  }
}

/// Storage limits only. Journal code must validate before applying these to its own files.
public struct PortAuditRetentionPolicy: Equatable, Sendable {
  public let days: Int
  public let maximumBytes: Int

  public var isValid: Bool {
    (1...30).contains(days) && (1_048_576...16_777_216).contains(maximumBytes)
  }

  public init(days: Int = 7, maximumBytes: Int = 3_145_728) {
    self.days = days
    self.maximumBytes = maximumBytes
  }
}

public enum PortsPreferencesError: Error, Equatable, Sendable {
  case invalidSettings, unsupportedVersion, invalidStoredValue, oversized
  case recoveryRequired, conflict, backupUnavailable, verificationFailed, invalidConfirmation, busy

  public var message: String {
    switch self {
    case .invalidSettings: "端口设置格式或范围无效，原值已保留。"
    case .unsupportedVersion: "端口设置版本不受支持，已切换为只读；请显式恢复默认设置。"
    case .invalidStoredValue: "端口设置无法读取，原值已保留；请显式恢复默认设置。"
    case .oversized: "端口设置或恢复备份超过大小上限，未覆盖原值。"
    case .recoveryRequired: "请先显式恢复端口默认设置，原值将随新设置保留。"
    case .conflict: "端口设置已被其他操作修改，请重新检查后再保存。"
    case .backupUnavailable: "无法完整备份原端口设置，未执行恢复。"
    case .verificationFailed: "端口设置写入后校验失败，已切换为只读，请重新加载。"
    case .invalidConfirmation: "恢复确认已失效，请重新确认。"
    case .busy: "正在保存端口设置，请稍后重试。"
    }
  }
}

public struct PortsPolicySnapshot: Equatable, Sendable {
  public let settings: PortsPreferences
  public let revision: String
  public let isValid: Bool
  public var permitsTermination: Bool { isValid && settings.enabled && settings.enableTermination }
  /// A preference cannot create a supported identity-bound force-signaling capability.
  public var permitsForceKill: Bool { false }
}

/// Display token only; the store holds and consumes the actual pending reset record.
public struct PortsPreferencesResetConfirmation: Equatable, Sendable, Identifiable {
  public let id: UUID
  public let expiresAt: Date
}

/// Synchronous main-actor operations serialize in-App writers. UserDefaults does not provide
/// disk durability or cross-process compare-and-swap; an external write after recheck can race.
@MainActor
public final class PortsPreferencesStore: ObservableObject {
  public nonisolated static let storageKey = "devpilot.ports.preferences"
  public nonisolated static let maximumBytes = 65_536

  @Published public private(set) var values = PortsPreferences()
  @Published public private(set) var error: PortsPreferencesError?
  @Published public private(set) var revision = "missing"
  public var errorMessage: String? { error?.message }
  public var requiresRecovery: Bool { !validStorage }
  public var hasRecoveryBackup: Bool { backup != nil }

  private let preferences: UserDefaults
  private let now: () -> Date
  private var backup: PortsRecoveryBackup?
  private var validStorage = true
  private var writing = false
  private var loading = false
  private var pendingReset: (confirmation: PortsPreferencesResetConfirmation, revision: String)?

  public init(preferences: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
    self.preferences = preferences
    self.now = now
    load()
  }

  public func reload() {
    guard !writing, !loading else { return }
    pendingReset = nil
    load()
  }

  /// Read fresh before a safety-sensitive operation; stale published values cannot authorize it.
  public func currentPolicy() -> PortsPolicySnapshot {
    guard !writing, !loading else {
      return PortsPolicySnapshot(settings: PortsPreferences(), revision: revision, isValid: false)
    }
    load()
    return PortsPolicySnapshot(settings: values, revision: revision, isValid: validStorage)
  }

  public func save(_ updated: PortsPreferences) throws {
    guard !writing, !loading else { throw PortsPreferencesError.busy }
    guard validStorage else { throw PortsPreferencesError.recoveryRequired }
    writing = true
    defer { writing = false }
    try updated.validate()
    try requireUnchanged()
    let data = try PortsPreferencesCodec.encode(settings: updated, backup: backup)
    pendingReset = nil
    try writeAndVerify(data)
  }

  public func setFavorite(_ port: UInt16, enabled: Bool) throws {
    var updated = values
    if enabled {
      if !updated.favorites.contains(port) { updated.favorites.append(port) }
    } else {
      updated.favorites.removeAll { $0 == port }
    }
    updated.favorites.sort()
    try save(updated)
  }

  public func prepareReset() -> PortsPreferencesResetConfirmation {
    let confirmation = PortsPreferencesResetConfirmation(
      id: UUID(), expiresAt: now().addingTimeInterval(30))
    pendingReset = (confirmation, revision)
    return confirmation
  }

  /// Called only after the UI explicitly confirms closing termination and retaining the old value.
  public func resetToDefaults(confirming confirmation: PortsPreferencesResetConfirmation) throws {
    guard !writing, !loading else { throw PortsPreferencesError.busy }
    let pending = pendingReset
    pendingReset = nil
    guard let pending, pending.confirmation == confirmation,
      now() < confirmation.expiresAt, pending.revision == revision
    else { throw PortsPreferencesError.invalidConfirmation }
    writing = true
    defer { writing = false }
    try requireUnchanged()
    let original = preferences.object(forKey: Self.storageKey)
    let recovery: PortsRecoveryBackup?
    if let original {
      let originalData: Data
      do {
        originalData = try PropertyListSerialization.data(
          fromPropertyList: original, format: .binary, options: 0)
      } catch { throw PortsPreferencesError.backupUnavailable }
      guard originalData.count <= Self.maximumBytes else { throw PortsPreferencesError.oversized }
      recovery = PortsRecoveryBackup(
        capturedAtUTC: ISO8601DateFormatter().string(from: now()),
        originalValueBase64: originalData.base64EncodedString())
    } else {
      recovery = nil
    }
    let data = try PortsPreferencesCodec.encode(settings: PortsPreferences(), backup: recovery)
    // One set replaces the value with defaults AND the complete original-value backup.
    try writeAndVerify(data)
  }

  private func requireUnchanged() throws {
    let actual = try Self.fingerprint(preferences.object(forKey: Self.storageKey))
    guard actual == revision else {
      pendingReset = nil
      load()
      throw PortsPreferencesError.conflict
    }
  }

  private func writeAndVerify(_ data: Data) throws {
    preferences.set(data, forKey: Self.storageKey)
    guard let readback = preferences.object(forKey: Self.storageKey) as? Data, readback == data,
      let decoded = try? PortsPreferencesCodec.decode(readback),
      let nextRevision = try? Self.fingerprint(readback)
    else {
      failClosed(.verificationFailed)
      throw PortsPreferencesError.verificationFailed
    }
    backup = decoded.backup
    validStorage = true
    revision = nextRevision
    values = decoded.settings
    error = nil
  }

  private func load() {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    let original = preferences.object(forKey: Self.storageKey)
    do {
      let nextRevision = try Self.fingerprint(original)
      let decoded: PortsPreferencesEnvelope
      if let original {
        guard let data = original as? Data else { throw PortsPreferencesError.invalidStoredValue }
        decoded = try PortsPreferencesCodec.decode(data)
      } else {
        decoded = PortsPreferencesEnvelope(settings: PortsPreferences(), backup: nil)
      }
      revision = nextRevision
      backup = decoded.backup
      validStorage = true
      if values != decoded.settings { values = decoded.settings }
      if error != nil { error = nil }
    } catch {
      revision = (try? Self.fingerprint(original)) ?? "unreadable"
      failClosed(error as? PortsPreferencesError ?? .invalidStoredValue)
    }
  }

  private func failClosed(_ failure: PortsPreferencesError) {
    validStorage = false
    backup = nil
    values = PortsPreferences()
    error = failure
  }

  private static func fingerprint(_ original: Any?) throws -> String {
    guard let original else { return "missing" }
    // Binary plist retains the complete property-list value. XML dates discard
    // fractional seconds, which would miss an external change before recovery.
    let bytes: Data
    do {
      bytes = try PropertyListSerialization.data(
        fromPropertyList: original, format: .binary, options: 0)
    } catch { throw PortsPreferencesError.invalidStoredValue }
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }
}
