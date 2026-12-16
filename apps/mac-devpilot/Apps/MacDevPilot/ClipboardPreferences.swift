import DevPilotCore
import Foundation

struct ClipboardSettings: Codable, Equatable {
  var diskLimitMiB = ClipboardHistoryRepository.defaultDiskLimitMiB
  var captureEnabled = false
  var captureImages = true
  var automaticOCR = false
  var storageMode = ClipboardStorageMode.session
  var retention = ClipboardRetention.week
  var shortcut: ClipboardHotKey?
  var userExcludedBundleIDs: Set<String> = []

  init(
    captureEnabled: Bool = false,
    captureImages: Bool = true,
    storageMode: ClipboardStorageMode = .session,
    retention: ClipboardRetention = .week,
    shortcut: ClipboardHotKey? = ClipboardHotKey.defaultClipboard,
    userExcludedBundleIDs: Set<String> = []
  ) {
    self.captureEnabled = captureEnabled
    self.captureImages = captureImages
    self.storageMode = storageMode
    self.retention = retention
    self.shortcut = shortcut
    self.userExcludedBundleIDs = userExcludedBundleIDs
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    diskLimitMiB =
      try container.decodeIfPresent(Int.self, forKey: .diskLimitMiB)
      ?? ClipboardHistoryRepository.defaultDiskLimitMiB
    captureEnabled = try container.decodeIfPresent(Bool.self, forKey: .captureEnabled) ?? false
    captureImages = try container.decodeIfPresent(Bool.self, forKey: .captureImages) ?? true
    automaticOCR = try container.decodeIfPresent(Bool.self, forKey: .automaticOCR) ?? false
    storageMode =
      try container.decodeIfPresent(ClipboardStorageMode.self, forKey: .storageMode) ?? .session
    retention =
      try container.decodeIfPresent(ClipboardRetention.self, forKey: .retention) ?? .week
    shortcut = try container.decodeIfPresent(ClipboardHotKey.self, forKey: .shortcut)
    userExcludedBundleIDs =
      try container.decodeIfPresent(Set<String>.self, forKey: .userExcludedBundleIDs) ?? []
  }

  static func normalizedExclusions(_ values: Set<String>) -> Set<String> {
    Set(
      values.compactMap { input -> String? in
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (3...255).contains(value.utf8.count), value.contains("."),
          value.utf8.allSatisfy({
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46
          })
        else { return nil }
        return value
      }.sorted().prefix(100))
  }
}

@MainActor struct ClipboardPreferences {
  private struct Payload: Codable {
    let version: Int
    let settings: ClipboardSettings
  }

  static let key = "devpilot.clipboard.preferences.v1"
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  func load() -> (settings: ClipboardSettings, needsReset: Bool) {
    guard defaults.object(forKey: Self.key) != nil else { return (ClipboardSettings(), false) }
    let recovery = (ClipboardSettings(shortcut: nil), true)
    guard let bytes = defaults.data(forKey: Self.key), bytes.count <= 64 * 1024,
      let payload = try? JSONDecoder().decode(Payload.self, from: bytes), payload.version == 1
    else { return recovery }

    let settings = payload.settings
    guard
      ClipboardHistoryRepository.diskLimitMiBRange.contains(settings.diskLimitMiB),
      settings.userExcludedBundleIDs
        == ClipboardSettings.normalizedExclusions(
          settings.userExcludedBundleIDs),
      settings.storageMode == .disk || settings.retention != .forever,
      settings.shortcut?.isValid != false
    else { return recovery }
    return (settings, false)
  }

  func save(_ settings: ClipboardSettings) -> Bool {
    guard ClipboardHistoryRepository.diskLimitMiBRange.contains(settings.diskLimitMiB),
      let bytes = try? JSONEncoder().encode(Payload(version: 1, settings: settings)),
      bytes.count <= 64 * 1024
    else {
      return false
    }
    defaults.set(bytes, forKey: Self.key)
    return defaults.data(forKey: Self.key) == bytes
  }

  func reset() { defaults.removeObject(forKey: Self.key) }
}
