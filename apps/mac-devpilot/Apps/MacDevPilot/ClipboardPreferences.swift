import DevPilotCore
import Foundation

struct ClipboardSettings: Codable, Equatable {
  var captureEnabled = false
  var storageMode = ClipboardStorageMode.session
  var retention = ClipboardRetention.week
  var shortcut: ClipboardHotKey?
  var userExcludedBundleIDs: Set<String> = []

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
    guard let bytes = defaults.data(forKey: Self.key), bytes.count <= 64 * 1024,
      let payload = try? JSONDecoder().decode(Payload.self, from: bytes), payload.version == 1
    else { return (ClipboardSettings(), true) }

    let settings = payload.settings
    guard
      settings.userExcludedBundleIDs
        == ClipboardSettings.normalizedExclusions(
          settings.userExcludedBundleIDs),
      settings.shortcut?.isValid != false
    else { return (ClipboardSettings(), true) }
    return (settings, false)
  }

  func save(_ settings: ClipboardSettings) -> Bool {
    guard let bytes = try? JSONEncoder().encode(Payload(version: 1, settings: settings)) else {
      return false
    }
    defaults.set(bytes, forKey: Self.key)
    return true
  }

  func reset() { defaults.removeObject(forKey: Self.key) }
}
