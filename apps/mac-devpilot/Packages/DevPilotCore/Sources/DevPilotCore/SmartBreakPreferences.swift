import Combine
import Foundation

/// Settings, manual pause and bounded local break records never share service configuration keys.
@MainActor
public final class SmartBreakPreferencesStore: ObservableObject {
  public nonisolated static let storageKey = "devpilot.smartBreak.preferences"
  public nonisolated static let historyKey = "devpilot.smartBreak.history"
  public nonisolated static let pauseKey = "devpilot.smartBreak.pause"
  public nonisolated static let backupKey = "devpilot.smartBreak.recoveryBackup"
  private static let keys = [storageKey, historyKey, pauseKey]

  @Published public private(set) var values = SmartBreakSettings()
  @Published public private(set) var history: [SmartBreakHistoryEntry] = []
  @Published public private(set) var manualPause: SmartBreakPause?
  @Published public private(set) var errorMessage: String?
  public private(set) var requiresRecovery = false

  private let preferences: UserDefaults
  private var baseline: [String: Data] = [:]

  public init(preferences: UserDefaults = .standard) {
    self.preferences = preferences
    do {
      baseline = try capture()
      if let original = preferences.object(forKey: Self.storageKey) {
        guard let data = original as? Data, data.count <= 65_536 else {
          throw SmartBreakSettingsError.corruptStorage
        }
        let envelope = try JSONDecoder().decode(SettingsEnvelope.self, from: data)
        guard envelope.schemaVersion == 1 else { throw SmartBreakSettingsError.unsupportedVersion }
        try envelope.settings.validate()
        values = envelope.settings
      }
      if let original = preferences.object(forKey: Self.historyKey) {
        guard let data = original as? Data, data.count <= 131_072 else {
          throw SmartBreakSettingsError.corruptStorage
        }
        let envelope = try JSONDecoder().decode(HistoryEnvelope.self, from: data)
        guard envelope.schemaVersion == 1, envelope.entries.count <= 200,
          envelope.entries.allSatisfy(Self.validHistory),
          Set(envelope.entries.map(\.id)).count == envelope.entries.count
        else { throw SmartBreakSettingsError.corruptStorage }
        history = Self.retained(envelope.entries, now: Date())
      }
      if let original = preferences.object(forKey: Self.pauseKey) {
        guard let data = original as? Data, data.count <= 1024 else {
          throw SmartBreakSettingsError.corruptStorage
        }
        let envelope = try JSONDecoder().decode(PauseEnvelope.self, from: data)
        guard envelope.schemaVersion == 1,
          envelope.pause?.until?.timeIntervalSinceReferenceDate.isFinite != false
        else { throw SmartBreakSettingsError.corruptStorage }
        manualPause = envelope.pause
      }
    } catch {
      failClosed(error)
    }
  }

  public func save(_ updated: SmartBreakSettings) throws {
    guard !requiresRecovery else { throw SmartBreakSettingsError.recoveryRequired }
    try updated.validate()
    try requireUnchanged()
    let data = try JSONEncoder().encode(SettingsEnvelope(settings: updated))
    try write(data, key: Self.storageKey)
    values = updated
    errorMessage = nil
  }

  public func savePause(_ pause: SmartBreakPause?) {
    guard !requiresRecovery else { return }
    do {
      guard pause?.until?.timeIntervalSinceReferenceDate.isFinite != false else {
        throw SmartBreakSettingsError.invalidSettings
      }
      try requireUnchanged()
      let data = try JSONEncoder().encode(PauseEnvelope(pause: pause))
      try write(data, key: Self.pauseKey)
      manualPause = pause
    } catch { failClosed(error) }
  }

  public func appendHistory(_ entries: [SmartBreakHistoryEntry], now: Date) {
    guard !requiresRecovery, !entries.isEmpty else { return }
    do {
      guard now.timeIntervalSinceReferenceDate.isFinite, entries.count <= 200,
        entries.allSatisfy(Self.validHistory)
      else { throw SmartBreakSettingsError.invalidSettings }
      try requireUnchanged()
      var seen = Set<UUID>()
      let combined = (history + entries).filter { seen.insert($0.id).inserted }
      let next = Self.retained(combined, now: now)
      let data = try JSONEncoder().encode(HistoryEnvelope(entries: next))
      try write(data, key: Self.historyKey)
      history = next
    } catch { failClosed(error) }
  }

  /// Only invoke after explicit confirmation. The complete original property-list values are
  /// retained before any reset; an existing recovery backup is retained too (bounded to 1 MiB).
  public func resetPreservingBackup() throws {
    let original = try capture()
    if !original.isEmpty {
      var archive: [String: Data] = original
      if let previous = preferences.object(forKey: Self.backupKey) {
        archive["previousBackup"] = try PropertyListSerialization.data(
          fromPropertyList: previous, format: .binary, options: 0)
      }
      let data = try PropertyListSerialization.data(
        fromPropertyList: archive, format: .binary, options: 0)
      guard data.count <= 1_048_576 else { throw SmartBreakSettingsError.backupFailed }
      preferences.set(data, forKey: Self.backupKey)
      guard preferences.data(forKey: Self.backupKey) == data else {
        throw SmartBreakSettingsError.backupFailed
      }
    }
    // Preserve a known-valid history; the backup retains unparseable history exactly.
    let retainedHistory = history
    let data = try JSONEncoder().encode(SettingsEnvelope(settings: SmartBreakSettings()))
    preferences.set(data, forKey: Self.storageKey)
    preferences.set(
      try JSONEncoder().encode(HistoryEnvelope(entries: retainedHistory)), forKey: Self.historyKey)
    preferences.set(try JSONEncoder().encode(PauseEnvelope(pause: nil)), forKey: Self.pauseKey)
    guard preferences.data(forKey: Self.storageKey) == data else {
      failClosed(SmartBreakSettingsError.verificationFailed)
      throw SmartBreakSettingsError.verificationFailed
    }
    baseline = try capture()
    values = SmartBreakSettings()
    manualPause = nil
    requiresRecovery = false
    errorMessage = nil
  }

  private func write(_ data: Data, key: String) throws {
    preferences.set(data, forKey: key)
    guard preferences.data(forKey: key) == data else {
      failClosed(SmartBreakSettingsError.verificationFailed)
      throw SmartBreakSettingsError.verificationFailed
    }
    baseline = try capture()
  }

  private func requireUnchanged() throws {
    guard try capture() == baseline else {
      failClosed(SmartBreakSettingsError.conflict)
      throw SmartBreakSettingsError.conflict
    }
  }

  private func capture() throws -> [String: Data] {
    var result: [String: Data] = [:]
    for key in Self.keys {
      if let original = preferences.object(forKey: key) {
        result[key] = try PropertyListSerialization.data(
          fromPropertyList: original, format: .binary, options: 0)
      }
    }
    return result
  }

  private func failClosed(_ error: Error) {
    values = SmartBreakSettings()
    manualPause = nil
    requiresRecovery = true
    errorMessage =
      (error as? SmartBreakSettingsError)?.message
      ?? SmartBreakSettingsError.corruptStorage.message
  }

  private static func validHistory(_ entry: SmartBreakHistoryEntry) -> Bool {
    entry.endedAt.timeIntervalSinceReferenceDate.isFinite && entry.durationSeconds.isFinite
      && (0...600).contains(entry.durationSeconds)
  }

  private static func retained(_ entries: [SmartBreakHistoryEntry], now: Date)
    -> [SmartBreakHistoryEntry]
  {
    Array(
      entries.filter { entry in
        entry.endedAt <= now && entry.endedAt >= now.addingTimeInterval(-30 * 86_400)
      }.sorted { $0.endedAt < $1.endedAt }.suffix(200))
  }
}

private struct SettingsEnvelope: Codable {
  var schemaVersion = 1
  var settings: SmartBreakSettings
}

private struct HistoryEnvelope: Codable {
  var schemaVersion = 1
  var entries: [SmartBreakHistoryEntry]
}

private struct PauseEnvelope: Codable {
  var schemaVersion = 1
  var pause: SmartBreakPause?
}
