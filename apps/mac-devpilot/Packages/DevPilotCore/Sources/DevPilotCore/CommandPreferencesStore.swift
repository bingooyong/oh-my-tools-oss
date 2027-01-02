import CryptoKit
import Foundation

// MARK: - Built-in Deterministic Workflow Catalog

public struct BuiltInWorkflowPreset: Identifiable, Equatable, Sendable {
  public let id: String
  public let commandAlias: String
  public let name: String
  public let subtitle: String
  public let manifest: WorkflowManifest
  public let requiresGateway: Bool

  public init(
    id: String, commandAlias: String, name: String, subtitle: String,
    manifest: WorkflowManifest, requiresGateway: Bool = false
  ) {
    self.id = id
    self.commandAlias = commandAlias
    self.name = name
    self.subtitle = subtitle
    self.manifest = manifest
    self.requiresGateway = requiresGateway
  }
}

public enum BuiltInWorkflowCatalog {
  public static func deterministicPresets() -> [BuiltInWorkflowPreset] {
    var list: [BuiltInWorkflowPreset] = []
    if let m = makeLinearManifest(
      id: UUID(uuidString: "A1000001-0000-4000-8000-000000000001")!,
      name: "JSON 清洗并美化",
      actions: [.input, .trimLines, .parseJSON, .formatJSON, .output])
    {
      list.append(
        BuiltInWorkflowPreset(
          id: "wf.json.pretty", commandAlias: "json", name: "JSON 清洗并美化",
          subtitle: "去行尾空白 → 校验 JSON → 排序键美化输出", manifest: m))
    }
    if let m = makeLinearManifest(
      id: UUID(uuidString: "A1000001-0000-4000-8000-000000000002")!,
      name: "JSON 压缩",
      actions: [.input, .trimLines, .parseJSON, .minifyJSON, .output])
    {
      list.append(
        BuiltInWorkflowPreset(
          id: "wf.json.minify", commandAlias: "minify", name: "JSON 压缩",
          subtitle: "去行尾空白 → 校验 JSON → 单行紧凑输出", manifest: m))
    }
    if let m = makeLinearManifest(
      id: UUID(uuidString: "A1000001-0000-4000-8000-000000000003")!,
      name: "文本去空并 Base64 编码",
      actions: [.input, .trimLines, .base64Encode, .output])
    {
      list.append(
        BuiltInWorkflowPreset(
          id: "wf.b64.encode", commandAlias: "b64", name: "文本去空并 Base64 编码",
          subtitle: "规范换行去尾空 → UTF-8 Base64 编码", manifest: m))
    }
    if let m = makeLinearManifest(
      id: UUID(uuidString: "A1000001-0000-4000-8000-000000000004")!,
      name: "Base64 解码并格式化 JSON",
      actions: [.input, .trimLines, .base64Decode, .formatJSON, .output])
    {
      list.append(
        BuiltInWorkflowPreset(
          id: "wf.b64.json", commandAlias: "b64json", name: "Base64 解码并美化 JSON",
          subtitle: "Base64 解码 → 自动校验并美化 JSON（排查编码载荷）", manifest: m))
    }
    if let m = makeLinearManifest(
      id: UUID(uuidString: "A1000001-0000-4000-8000-000000000005")!,
      name: "URL 编码管道",
      actions: [.input, .trimLines, .urlEncode, .output])
    {
      list.append(
        BuiltInWorkflowPreset(
          id: "wf.url.encode", commandAlias: "url", name: "URL 编码管道",
          subtitle: "规范文本 → RFC 3986 百分号编码", manifest: m))
    }
    if let m = makeLinearManifest(
      id: UUID(uuidString: "A1000001-0000-4000-8000-000000000006")!,
      name: "文本 SHA-256 摘要",
      actions: [.input, .trimLines, .hashSHA256, .output])
    {
      list.append(
        BuiltInWorkflowPreset(
          id: "wf.hash.sha256", commandAlias: "sha256", name: "文本 SHA-256 摘要",
          subtitle: "规范文本 → 计算 SHA-256 十六进制指纹", manifest: m))
    }
    return list
  }

  private static func makeLinearManifest(
    id: UUID, name: String, actions: [WorkflowAction]
  ) -> WorkflowManifest? {
    do {
      var nodes: [WorkflowNode] = []
      for (idx, action) in actions.enumerated() {
        let nodeID = UUID(
          uuidString: String(format: "B2000001-0000-4000-8000-%012d", idx + 1))!
        nodes.append(try WorkflowNode(id: nodeID, name: "step_\(idx)", action: action))
      }
      var edges: [WorkflowEdge] = []
      for idx in 0..<(nodes.count - 1) {
        edges.append(try WorkflowEdge(from: nodes[idx].id, to: nodes[idx + 1].id))
      }
      return try WorkflowManifest(
        id: id, name: name, trigger: .manual,
        nodes: nodes, edges: edges,
        permissions: [.localReadOnly], timeoutSeconds: 15)
    } catch {
      return nil
    }
  }
}

// MARK: - Fail-Closed Authorized File Search Roots Store (Metadata Only, Never Persists Index)

public struct SavedFileSearchRoot: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public let normalizedPath: String
  public let identitySnapshot: FileIdentitySnapshot

  public init(id: UUID, normalizedPath: String, identitySnapshot: FileIdentitySnapshot) {
    self.id = id
    self.normalizedPath = normalizedPath
    self.identitySnapshot = identitySnapshot
  }
}

@MainActor
public final class FileSearchPreferencesStore: ObservableObject {
  public static let storageKey = "devpilot.fileSearch.roots.v1"
  public static let maxStoredBytes = 65_536
  public static let maxRoots = 16
  public static let typesKey = "devpilot.fileSearch.types.v1"

  private struct TypeEnvelope: Codable {
    let schemaVersion: Int
    let types: FileSearchTypePreferences
  }

  @Published public private(set) var types = FileSearchTypePreferences()
  @Published public private(set) var typesRequireRecovery = false

  private func reloadTypes() {
    types = FileSearchTypePreferences()
    typesRequireRecovery = false
    guard let object = defaults.object(forKey: Self.typesKey) else { return }
    guard let data = object as? Data, data.count <= Self.maxStoredBytes,
      let envelope = try? JSONDecoder().decode(TypeEnvelope.self, from: data),
      envelope.schemaVersion == 1
    else {
      typesRequireRecovery = true
      return
    }
    types = envelope.types
  }

  public func saveTypes(_ updated: FileSearchTypePreferences) throws {
    guard !typesRequireRecovery else { throw SmartBreakSettingsError.recoveryRequired }
    let data = try JSONEncoder().encode(TypeEnvelope(schemaVersion: 1, types: updated))
    defaults.set(data, forKey: Self.typesKey)
    types = updated
  }

  public func resetTypes() {
    defaults.removeObject(forKey: Self.typesKey)
    reloadTypes()
  }
  private static let searchEnabledKey = "devpilot.commands.fileSearch.enabled"
  private static let workflowEnabledKey = "devpilot.commands.workflow.enabled"

  public var commandFlags: PanelFeatureFlags {
    get {
      PanelFeatureFlags(
        fileSearchEnabled: defaults.bool(forKey: Self.searchEnabledKey),
        workflowEnabled: defaults.bool(forKey: Self.workflowEnabledKey))
    }
    set {
      defaults.set(newValue.fileSearchEnabled, forKey: Self.searchEnabledKey)
      defaults.set(newValue.workflowEnabled, forKey: Self.workflowEnabledKey)
    }
  }

  private static func valid(_ roots: [SavedFileSearchRoot]) -> Bool {
    roots.count <= maxRoots && Set(roots.map(\.id)).count == roots.count
      && Set(roots.map(\.normalizedPath)).count == roots.count
      && roots.allSatisfy { $0.normalizedPath.hasPrefix("/") && !$0.normalizedPath.contains("\0") }
  }

  private struct Envelope: Codable, Equatable {
    let schemaVersion: Int
    let roots: [SavedFileSearchRoot]
  }

  @Published public private(set) var roots: [SavedFileSearchRoot] = []
  @Published public private(set) var requiresRecovery = false

  private let defaults: UserDefaults

  public init(preferences: UserDefaults = .standard) {
    self.defaults = preferences
    reload()
  }

  public func reload() {
    reloadTypes()
    guard let rawObject = defaults.object(forKey: Self.storageKey) else {
      roots = []
      requiresRecovery = false
      return
    }
    guard let data = rawObject as? Data, data.count <= Self.maxStoredBytes else {
      roots = []
      requiresRecovery = true
      return
    }
    do {
      let decoded = try JSONDecoder().decode(Envelope.self, from: data)
      guard decoded.schemaVersion == 1, Self.valid(decoded.roots) else {
        roots = []
        requiresRecovery = true
        return
      }
      roots = decoded.roots
      requiresRecovery = false
    } catch {
      roots = []
      requiresRecovery = true
    }
  }

  public func save(_ updated: [SavedFileSearchRoot]) throws {
    guard !requiresRecovery else { throw SmartBreakSettingsError.recoveryRequired }
    guard Self.valid(updated) else { throw FileIdentityError.invalidRoot }
    let data = try JSONEncoder().encode(Envelope(schemaVersion: 1, roots: updated))
    guard data.count <= Self.maxStoredBytes else { throw FileIdentityError.invalidRoot }
    defaults.set(data, forKey: Self.storageKey)
    roots = updated
  }

  public func resetCorruptStorage() {
    defaults.removeObject(forKey: Self.storageKey)
    roots = []
    requiresRecovery = false
  }
}

// MARK: - Fail-Closed Non-Secret Gateway & Translation Preferences Store

/// Non-secret metadata persisted in UserDefaults. API keys and Youdao secrets are NEVER stored
/// here. The app supplies credentials separately for the active session.
public struct StoredGatewaySettings: Codable, Equatable, Sendable {
  public var profileID: UUID
  public var name: String
  public var baseURL: String
  public var modelID: String
  public var trustClass: GatewayTrustClass
  public var streamEnabled: Bool
  public var endpointRevision: UInt64
  public var authorizedHosts: [String]
  public var authorizedAddresses: [String]
  public var rememberAPIKey: Bool?
  public var youdaoEnabled: Bool
  public var youdaoCredentialID: UUID

  public init(
    profileID: UUID = UUID(uuidString: "C3000001-0000-4000-8000-000000000001")!,
    name: String = "默认 OpenAI 兼容网关",
    baseURL: String = "",
    modelID: String = "",
    trustClass: GatewayTrustClass = .unclassified,
    streamEnabled: Bool = true,
    endpointRevision: UInt64 = 1,
    authorizedHosts: [String] = [],
    authorizedAddresses: [String] = [],
    youdaoEnabled: Bool = false,
    youdaoCredentialID: UUID = UUID(uuidString: "C3000001-0000-4000-8000-000000000002")!
  ) {
    self.profileID = profileID
    self.name = name
    self.baseURL = baseURL
    self.modelID = modelID
    self.trustClass = trustClass
    self.streamEnabled = streamEnabled
    self.endpointRevision = endpointRevision
    self.authorizedHosts = authorizedHosts
    self.authorizedAddresses = authorizedAddresses
    self.youdaoEnabled = youdaoEnabled
    self.youdaoCredentialID = youdaoCredentialID
  }

  private enum CodingKeys: String, CodingKey {
    case profileID, name, baseURL, modelID, trustClass, streamEnabled,
      endpointRevision, authorizedHosts, authorizedAddresses, rememberAPIKey, youdaoEnabled,
      youdaoCredentialID
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    profileID = try c.decode(UUID.self, forKey: .profileID)
    name = try c.decode(String.self, forKey: .name)
    baseURL = try c.decode(String.self, forKey: .baseURL)
    modelID = try c.decode(String.self, forKey: .modelID)
    trustClass = try c.decode(GatewayTrustClass.self, forKey: .trustClass)
    streamEnabled = try c.decode(Bool.self, forKey: .streamEnabled)
    endpointRevision = try c.decode(UInt64.self, forKey: .endpointRevision)
    authorizedHosts = try c.decode([String].self, forKey: .authorizedHosts)
    if c.contains(.authorizedAddresses) {
      authorizedAddresses = try c.decode([String].self, forKey: .authorizedAddresses)
    } else {
      authorizedAddresses = []
    }
    rememberAPIKey = try c.decodeIfPresent(Bool.self, forKey: .rememberAPIKey)
    youdaoEnabled = try c.decode(Bool.self, forKey: .youdaoEnabled)
    youdaoCredentialID = try c.decode(UUID.self, forKey: .youdaoCredentialID)
  }

  public var isConfigured: Bool {
    !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && trustClass != .unclassified
  }

  public func makeProfile() throws -> GatewayProfile {
    let hosts = Set(authorizedHosts.map { $0.lowercased() })
    let addresses = Set(
      authorizedAddresses
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty })
    return try GatewayProfile(
      id: profileID,
      name: name.isEmpty ? "默认网关" : name,
      baseURL: baseURL,
      modelID: modelID,
      credentialReference: "api-key",
      trustClass: trustClass,
      streamMode: streamEnabled ? .enabled : .disabled,
      endpointRevision: endpointRevision,
      authorizedHosts: hosts,
      authorizedAddresses: addresses
    )
  }

  public var youdaoAppKeyCredentialKey: GatewayCredentialKey {
    let digest = SHA256.hash(data: Data(YoudaoTranslateClient.endpointURL.absoluteString.utf8))
      .map { String(format: "%02x", $0) }.joined()
    return GatewayCredentialKey(
      profileID: youdaoCredentialID, endpointDigest: digest, reference: "youdao-app-key")
  }

  public var youdaoAppSecretCredentialKey: GatewayCredentialKey {
    let digest = SHA256.hash(data: Data(YoudaoTranslateClient.endpointURL.absoluteString.utf8))
      .map { String(format: "%02x", $0) }.joined()
    return GatewayCredentialKey(
      profileID: youdaoCredentialID, endpointDigest: digest, reference: "youdao-app-secret")
  }
}

@MainActor
public final class GatewayPreferencesStore: ObservableObject {
  public static let storageKey = "devpilot.gateway.preferences.v1"
  public static let maxStoredBytes = 32_768

  private struct Envelope: Codable, Equatable {
    let schemaVersion: Int
    let settings: StoredGatewaySettings
  }

  @Published public private(set) var values = StoredGatewaySettings()
  @Published public private(set) var requiresRecovery = false

  private let defaults: UserDefaults

  public init(preferences: UserDefaults = .standard) {
    self.defaults = preferences
    reload()
  }

  public func reload() {
    guard let rawObject = defaults.object(forKey: Self.storageKey) else {
      values = StoredGatewaySettings()
      requiresRecovery = false
      return
    }
    guard let data = rawObject as? Data, data.count <= Self.maxStoredBytes else {
      values = StoredGatewaySettings()
      requiresRecovery = true
      return
    }
    do {
      let decoded = try JSONDecoder().decode(Envelope.self, from: data)
      guard decoded.schemaVersion == 1 else {
        values = StoredGatewaySettings()
        requiresRecovery = true
        return
      }
      try Self.validate(decoded.settings)
      values = decoded.settings
      requiresRecovery = false
    } catch {
      values = StoredGatewaySettings()
      requiresRecovery = true
    }
  }

  public static func validate(_ settings: StoredGatewaySettings) throws {
    if !settings.baseURL.isEmpty || !settings.modelID.isEmpty
      || settings.trustClass != .unclassified
    {
      _ = try settings.makeProfile()
    }
    let fields =
      [settings.name, settings.baseURL, settings.modelID] + settings.authorizedHosts
      + settings.authorizedAddresses
    guard fields.allSatisfy({ ClipboardSecretScanner.shared.firstMatch(in: $0) == nil }) else {
      throw GatewayURLPolicyError.credentialsInURL
    }
    guard settings.authorizedAddresses.allSatisfy(GatewayURLPolicy.isAllowedPrivatePeer) else {
      throw GatewayURLPolicyError.privateGatewayRequiresAuthorization
    }
  }

  public func save(_ updated: StoredGatewaySettings) throws {
    guard !requiresRecovery else { throw SmartBreakSettingsError.recoveryRequired }
    try Self.validate(updated)
    let data = try JSONEncoder().encode(Envelope(schemaVersion: 1, settings: updated))
    guard data.count <= Self.maxStoredBytes else { throw GatewayURLPolicyError.invalidURL }
    defaults.set(data, forKey: Self.storageKey)
    values = updated
  }

  public func resetCorruptStorage() {
    defaults.removeObject(forKey: Self.storageKey)
    values = StoredGatewaySettings()
    requiresRecovery = false
  }
}

// MARK: - Fail-Closed Quick Command Workbench Global Hotkey Store (Default: ⌘⇧Space)

extension SmartBreakShortcut {
  /// Default global hotkey for the DevPilot Quick Command Workbench: Command + Shift + Space.
  public static let defaultQuickCommand = SmartBreakShortcut(
    keyCode: 49, command: true, shift: true, option: false, control: false)
  public static let defaultFileSearch = SmartBreakShortcut(
    keyCode: 50, command: false, shift: false, option: true, control: false)
}

public struct QuickCommandHotKeySettings: Codable, Equatable, Sendable {
  public var enabled: Bool
  public var shortcut: SmartBreakShortcut

  public init(enabled: Bool = true, shortcut: SmartBreakShortcut = .defaultQuickCommand) {
    self.enabled = enabled
    self.shortcut = shortcut
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, shortcut
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decode(Bool.self, forKey: .enabled)
    shortcut = try c.decode(SmartBreakShortcut.self, forKey: .shortcut)
    try shortcut.validate()
  }
}

@MainActor
public final class QuickCommandHotKeyPreferencesStore: ObservableObject {
  public static let storageKey = "devpilot.quickCommand.hotkey.v1"
  public static let fileSearchStorageKey = "devpilot.fileSearch.hotkey.v1"
  public static let maxStoredBytes = 4_096
  private static let legacyShortcut = SmartBreakShortcut(
    keyCode: 49, command: false, shift: false, option: true, control: false)

  private struct Envelope: Codable, Equatable {
    let schemaVersion: Int
    let settings: QuickCommandHotKeySettings
    let legacyDefaultMigrationCompleted: Bool?

    init(
      schemaVersion: Int, settings: QuickCommandHotKeySettings,
      legacyDefaultMigrationCompleted: Bool? = nil
    ) {
      self.schemaVersion = schemaVersion
      self.settings = settings
      self.legacyDefaultMigrationCompleted = legacyDefaultMigrationCompleted
    }

    private enum CodingKeys: String, CodingKey {
      case schemaVersion, settings, legacyDefaultMigrationCompleted
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
      settings = try c.decode(QuickCommandHotKeySettings.self, forKey: .settings)
      // Older schema-1 envelopes predate the migration marker.
      legacyDefaultMigrationCompleted =
        c.contains(.legacyDefaultMigrationCompleted)
        ? try c.decode(Bool.self, forKey: .legacyDefaultMigrationCompleted) : nil
    }
  }

  @Published public private(set) var values = QuickCommandHotKeySettings()
  @Published public private(set) var requiresRecovery = false

  private let defaults: UserDefaults
  private let key: String
  private let defaultShortcut: SmartBreakShortcut

  public convenience init(preferences: UserDefaults = .standard) {
    self.init(preferences: preferences, key: Self.storageKey, defaultShortcut: .defaultQuickCommand)
  }

  public static func fileSearch(preferences: UserDefaults = .standard)
    -> QuickCommandHotKeyPreferencesStore
  {
    QuickCommandHotKeyPreferencesStore(
      preferences: preferences, key: fileSearchStorageKey, defaultShortcut: .defaultFileSearch)
  }

  private init(preferences: UserDefaults, key: String, defaultShortcut: SmartBreakShortcut) {
    self.defaults = preferences
    self.key = key
    self.defaultShortcut = defaultShortcut
    reload()
  }

  public func reload() {
    guard let rawObject = defaults.object(forKey: key) else {
      values = QuickCommandHotKeySettings(shortcut: defaultShortcut)
      requiresRecovery = false
      return
    }
    guard let data = rawObject as? Data, data.count <= Self.maxStoredBytes else {
      values = QuickCommandHotKeySettings(enabled: false, shortcut: defaultShortcut)
      requiresRecovery = true
      return
    }
    do {
      let decoded = try JSONDecoder().decode(Envelope.self, from: data)
      guard decoded.schemaVersion == 1 else {
        values = QuickCommandHotKeySettings(enabled: false, shortcut: defaultShortcut)
        requiresRecovery = true
        return
      }
      var settings = decoded.settings
      if key == Self.storageKey && decoded.legacyDefaultMigrationCompleted != true
        && settings.shortcut == Self.legacyShortcut
      {
        settings.shortcut = .defaultQuickCommand
        let migrated = try JSONEncoder().encode(
          Envelope(
            schemaVersion: decoded.schemaVersion, settings: settings,
            legacyDefaultMigrationCompleted: true))
        guard migrated.count <= Self.maxStoredBytes else {
          values = QuickCommandHotKeySettings(enabled: false, shortcut: defaultShortcut)
          requiresRecovery = true
          return
        }
        defaults.set(migrated, forKey: key)
      }
      values = settings
      requiresRecovery = false
    } catch {
      values = QuickCommandHotKeySettings(enabled: false, shortcut: defaultShortcut)
      requiresRecovery = true
    }
  }

  public func save(_ updated: QuickCommandHotKeySettings) throws {
    guard !requiresRecovery else { throw SmartBreakSettingsError.recoveryRequired }
    try updated.shortcut.validate()
    let data = try JSONEncoder().encode(
      Envelope(
        schemaVersion: 1, settings: updated,
        legacyDefaultMigrationCompleted: key == Self.storageKey ? true : nil))
    guard data.count <= Self.maxStoredBytes else { throw SmartBreakSettingsError.invalidSettings }
    defaults.set(data, forKey: key)
    values = updated
  }

  public func resetCorruptStorage() {
    defaults.removeObject(forKey: key)
    values = QuickCommandHotKeySettings(shortcut: defaultShortcut)
    requiresRecovery = false
  }
}
