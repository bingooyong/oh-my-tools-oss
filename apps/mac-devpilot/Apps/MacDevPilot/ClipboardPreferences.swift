import DevPilotCore
import Foundation

enum ClipboardAutoClearDelay: String, Codable, CaseIterable, Sendable {
  case off
  case oneMinute
  case fiveMinutes
  case fifteenMinutes
  case thirtyMinutes

  var seconds: TimeInterval? {
    switch self {
    case .off: nil
    case .oneMinute: 60
    case .fiveMinutes: 300
    case .fifteenMinutes: 900
    case .thirtyMinutes: 1_800
    }
  }

  var title: String {
    switch self {
    case .off: "关闭"
    case .oneMinute: "1 分钟"
    case .fiveMinutes: "5 分钟"
    case .fifteenMinutes: "15 分钟"
    case .thirtyMinutes: "30 分钟"
    }
  }
}

enum ClipboardPanelPositionMode: String, Codable, CaseIterable, Sendable {
  case screenCenter
  case remembered
  case cursor
  case menuBarIcon

  var title: String {
    switch self {
    case .screenCenter: "屏幕居中"
    case .remembered: "记忆上次位置"
    case .cursor: "跟随鼠标所在位置"
    case .menuBarIcon: "菜单栏下方"
    }
  }
}

struct ClipboardSettings: Codable, Equatable {
  static let defaultPanelWidth: Double = 1100
  static let defaultPanelHeight: Double = 740
  static let panelWidthRange: ClosedRange<Double> = 560...1400
  static let panelHeightRange: ClosedRange<Double> = 420...1000

  var diskLimitMiB = ClipboardHistoryRepository.defaultDiskLimitMiB
  var captureEnabled: Bool
  var captureImages: Bool
  var automaticOCR = false
  var storageMode: ClipboardStorageMode
  var retention: ClipboardRetention
  var shortcut: ClipboardHotKey?
  var userExcludedBundleIDs: Set<String>
  var autoClearDelay: ClipboardAutoClearDelay = .off
  var autoClearOnSleepOrLock = false
  var panelPositionMode: ClipboardPanelPositionMode = .screenCenter
  var panelWidth: Double? = nil
  var panelHeight: Double? = nil
  var mcpEnabled: Bool = false
  var mcpSourceAppBlocklist: Set<String> = []

  var hasValidPanelDimensions: Bool {
    let validWidth = panelWidth.map { $0.isFinite && Self.panelWidthRange.contains($0) } ?? true
    let validHeight = panelHeight.map { $0.isFinite && Self.panelHeightRange.contains($0) } ?? true
    return validWidth && validHeight
  }

  init(
    captureEnabled: Bool = true,
    captureImages: Bool = true,
    storageMode: ClipboardStorageMode = .disk,
    retention: ClipboardRetention = .month,
    shortcut: ClipboardHotKey? = ClipboardHotKey.defaultClipboard,
    userExcludedBundleIDs: Set<String> = [],
    autoClearDelay: ClipboardAutoClearDelay = .off,
    autoClearOnSleepOrLock: Bool = false,
    panelPositionMode: ClipboardPanelPositionMode = .screenCenter,
    panelWidth: Double? = nil,
    panelHeight: Double? = nil,
    mcpEnabled: Bool = false,
    mcpSourceAppBlocklist: Set<String> = []
  ) {
    self.captureEnabled = captureEnabled
    self.captureImages = captureImages
    self.storageMode = storageMode
    self.retention = retention
    self.shortcut = shortcut
    self.userExcludedBundleIDs = userExcludedBundleIDs
    self.autoClearDelay = autoClearDelay
    self.autoClearOnSleepOrLock = autoClearOnSleepOrLock
    self.panelPositionMode = panelPositionMode
    self.panelWidth = panelWidth
    self.panelHeight = panelHeight
    self.mcpEnabled = mcpEnabled
    self.mcpSourceAppBlocklist = mcpSourceAppBlocklist
  }

  init(from decoder: any Decoder) throws {
    self.init()
    let container = try decoder.container(keyedBy: CodingKeys.self)
    // Missing v1 fields inherit the initializer defaults. Explicit null is invalid.
    func value<T: Decodable>(_ key: CodingKeys, default fallback: T) throws -> T {
      guard container.contains(key) else { return fallback }
      return try container.decode(T.self, forKey: key)
    }
    diskLimitMiB = try value(.diskLimitMiB, default: diskLimitMiB)
    captureEnabled = try value(.captureEnabled, default: captureEnabled)
    captureImages = try value(.captureImages, default: captureImages)
    automaticOCR = try value(.automaticOCR, default: automaticOCR)
    storageMode = try value(.storageMode, default: storageMode)
    retention = try value(.retention, default: retention)
    userExcludedBundleIDs = try value(.userExcludedBundleIDs, default: userExcludedBundleIDs)
    autoClearDelay = try value(.autoClearDelay, default: autoClearDelay)
    autoClearOnSleepOrLock = try value(.autoClearOnSleepOrLock, default: autoClearOnSleepOrLock)
    panelPositionMode = try value(.panelPositionMode, default: panelPositionMode)
    panelWidth = try container.decodeIfPresent(Double.self, forKey: .panelWidth)
    panelHeight = try container.decodeIfPresent(Double.self, forKey: .panelHeight)
    mcpEnabled = try value(.mcpEnabled, default: mcpEnabled)
    mcpSourceAppBlocklist = try value(.mcpSourceAppBlocklist, default: mcpSourceAppBlocklist)
    // Older v1 encoders omit a removed shortcut, so absence must keep it disabled.
    shortcut = try container.decodeIfPresent(ClipboardHotKey.self, forKey: .shortcut)
  }

  static var recovery: ClipboardSettings {
    ClipboardSettings(
      captureEnabled: false,
      storageMode: .session,
      retention: .week,
      shortcut: nil,
      mcpEnabled: false,
      mcpSourceAppBlocklist: []
    )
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
    let recovery = (ClipboardSettings.recovery, true)
    guard let bytes = defaults.data(forKey: Self.key), bytes.count <= 64 * 1024,
      let payload = try? JSONDecoder().decode(Payload.self, from: bytes), payload.version == 1
    else { return recovery }

    let settings = payload.settings
    guard
      ClipboardHistoryRepository.diskLimitMiBRange.contains(settings.diskLimitMiB),
      settings.hasValidPanelDimensions,
      settings.userExcludedBundleIDs
        == ClipboardSettings.normalizedExclusions(
          settings.userExcludedBundleIDs),
      settings.mcpSourceAppBlocklist
        == ClipboardSettings.normalizedExclusions(
          settings.mcpSourceAppBlocklist),
      settings.storageMode == .disk || settings.retention != .forever,
      settings.shortcut?.isValid != false
    else { return recovery }
    return (settings, false)
  }

  func save(_ settings: ClipboardSettings) -> Bool {
    guard ClipboardHistoryRepository.diskLimitMiBRange.contains(settings.diskLimitMiB),
      settings.hasValidPanelDimensions,
      let bytes = try? JSONEncoder().encode(Payload(version: 1, settings: settings)),
      bytes.count <= 64 * 1024
    else {
      return false
    }
    defaults.set(bytes, forKey: Self.key)
    return defaults.data(forKey: Self.key) == bytes
  }

  func reset() -> ClipboardSettings? {
    var settings = ClipboardSettings.recovery
    settings.shortcut = .defaultClipboard
    return save(settings) ? settings : nil
  }
}

@MainActor struct ClipboardAutomationPreferences {
  private struct Payload: Codable {
    let version: Int
    let catalog: ClipboardAutomationCatalog
  }

  static let key = "devpilot.clipboard.automation.v1"
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  func load() -> (catalog: ClipboardAutomationCatalog, needsReset: Bool) {
    guard defaults.object(forKey: Self.key) != nil else { return (ClipboardAutomationCatalog(), false) }
    guard let bytes = defaults.data(forKey: Self.key),
      bytes.count <= 64 * 1024,
      let payload = try? JSONDecoder().decode(Payload.self, from: bytes),
      payload.version == ClipboardAutomationCatalog.currentVersion,
      ClipboardCaptureRuleEngine.validate(payload.catalog)
    else { return (ClipboardAutomationCatalog(), true) }
    return (payload.catalog, false)
  }

  func save(_ catalog: ClipboardAutomationCatalog) -> Bool {
    guard ClipboardCaptureRuleEngine.validate(catalog),
      let bytes = try? JSONEncoder().encode(
        Payload(version: ClipboardAutomationCatalog.currentVersion, catalog: catalog)
      ),
      bytes.count <= 64 * 1024
    else {
      return false
    }
    defaults.set(bytes, forKey: Self.key)
    return defaults.data(forKey: Self.key) == bytes
  }

  func reset() -> ClipboardAutomationCatalog? {
    let catalog = ClipboardAutomationCatalog()
    return save(catalog) ? catalog : nil
  }
}

@MainActor struct TextSnippetPreferences {
  private struct Payload: Codable {
    let version: Int
    let catalog: TextSnippetCatalog
  }

  static let key = "devpilot.snippets.v1"
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  func load() -> (catalog: TextSnippetCatalog, needsReset: Bool) {
    guard defaults.object(forKey: Self.key) != nil else { return (TextSnippetCatalog(), false) }
    guard let bytes = defaults.data(forKey: Self.key),
      bytes.count <= 64 * 1024,
      let payload = try? JSONDecoder().decode(Payload.self, from: bytes),
      payload.version == TextSnippetCatalog.currentVersion,
      TextSnippetEngine.validate(payload.catalog)
    else { return (TextSnippetCatalog(), true) }
    return (payload.catalog, false)
  }

  func save(_ catalog: TextSnippetCatalog) -> Bool {
    guard TextSnippetEngine.validate(catalog),
      let bytes = try? JSONEncoder().encode(
        Payload(version: TextSnippetCatalog.currentVersion, catalog: catalog)
      ),
      bytes.count <= 64 * 1024
    else {
      return false
    }
    defaults.set(bytes, forKey: Self.key)
    return defaults.data(forKey: Self.key) == bytes
  }

  func reset() -> TextSnippetCatalog? {
    let catalog = TextSnippetCatalog()
    return save(catalog) ? catalog : nil
  }
}
