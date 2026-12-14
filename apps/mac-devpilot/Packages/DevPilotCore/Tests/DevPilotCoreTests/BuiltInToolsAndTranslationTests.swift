import CryptoKit
import Foundation
import Testing

@testable import DevPilotCore

@Suite("Built-in tools, translation, and command preferences")
struct BuiltInToolsAndTranslationTests {
  private struct LegacyQuickCommandEnvelope: Codable {
    let schemaVersion: Int
    let settings: QuickCommandHotKeySettings
  }

  private struct MockYoudaoTransport: YoudaoHTTPTransport {
    let handler: @Sendable (URL, Data, TimeInterval) async throws -> (Data, Int)
    func postForm(url: URL, formBody: Data, timeout: TimeInterval) async throws -> (Data, Int) {
      try await handler(url, formBody, timeout)
    }
  }

  @Test func base64AndUrlEncodeDecodeRoundTrip() {
    guard case .candidates(let enc) = BuiltInToolsEngine.evaluate("b64 hello 世界") else {
      Issue.record("expected b64 candidates")
      return
    }
    #expect(enc.first?.copyValue == "aGVsbG8g5LiW55WM")
    #expect(enc.first?.isSecretTransient == false)

    guard case .candidates(let dec) = BuiltInToolsEngine.evaluate("b64d aGVsbG8g5LiW55WM") else {
      Issue.record("expected b64d candidates")
      return
    }
    #expect(dec.first?.copyValue == "hello 世界")

    // URL-safe unpadded base64
    let urlSafe = "aGVsbG8g5LiW55WM".replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    guard case .candidates(let decSafe) = BuiltInToolsEngine.evaluate("b64d \(urlSafe)") else {
      Issue.record("expected url-safe b64d")
      return
    }
    #expect(decSafe.first?.copyValue == "hello 世界")

    guard case .candidates(let urlEnc) = BuiltInToolsEngine.evaluate("url a b/c?x=1") else {
      Issue.record("expected url candidates")
      return
    }
    #expect(urlEnc.first?.copyValue == "a%20b%2Fc%3Fx%3D1")

    guard case .candidates(let urlDec) = BuiltInToolsEngine.evaluate("urld a%20b%2Fc%3Fx%3D1")
    else {
      Issue.record("expected urld candidates")
      return
    }
    #expect(urlDec.first?.copyValue == "a b/c?x=1")
  }

  @Test func passwordGeneratorUsesCSPRNGAndMarksTransientSecret() {
    guard case .candidates(let items) = BuiltInToolsEngine.evaluate("pwd 24") else {
      Issue.record("expected pwd candidates")
      return
    }
    #expect(items.count == 4)
    #expect(items.allSatisfy { $0.isSecretTransient })
    #expect(items[0].copyValue?.count == 24)
    #expect(items[1].copyValue?.count == 24)

    // Pin mode puts PIN first
    guard case .candidates(let pins) = BuiltInToolsEngine.evaluate("pwd 8 pin") else {
      Issue.record("expected pin candidates")
      return
    }
    #expect(pins.first?.id == "pwd.pin")
    #expect(pins.first?.copyValue?.count == 8)
    #expect(pins.first?.copyValue?.allSatisfy(\.isNumber) == true)
    #expect(pins.first?.isSecretTransient == true)
  }

  @Test func jsonTimestampUUIDHashAndLocalJWT() {
    // JSON pretty + minify + depth bound
    guard case .candidates(let jsonItems) = BuiltInToolsEngine.evaluate(#"json {"b":2,"a":1}"#)
    else {
      Issue.record("expected json candidates")
      return
    }
    #expect(jsonItems.count == 2)
    #expect(jsonItems[1].copyValue == #"{"a":1,"b":2}"#)
    let deep = String(repeating: "[", count: 70) + String(repeating: "]", count: 70)
    guard case .candidates(let deepItems) = BuiltInToolsEngine.evaluate("json \(deep)") else {
      Issue.record("expected deep json error")
      return
    }
    #expect(deepItems.first?.id == "json.depth")

    // Timestamp bidirectional
    let fixed = Date(timeIntervalSince1970: 1_700_000_000)
    guard case .candidates(let tsItems) = BuiltInToolsEngine.evaluate("ts 1700000000", now: fixed)
    else {
      Issue.record("expected ts candidates")
      return
    }
    #expect(tsItems.contains { $0.id == "ts.sec" && $0.copyValue == "1700000000" })
    #expect(tsItems.contains { $0.id == "ts.ms" && $0.copyValue == "1700000000000" })
    #expect(tsItems.contains { $0.id == "ts.iso" && $0.copyValue == "2023-11-14T22:13:20Z" })

    // UUID
    guard case .candidates(let uuids) = BuiltInToolsEngine.evaluate("uuid") else {
      Issue.record("expected uuid candidates")
      return
    }
    #expect(uuids.count == 3)
    #expect(uuids[2].copyValue?.count == 32)

    // Hash
    guard case .candidates(let hashes) = BuiltInToolsEngine.evaluate("hash abc") else {
      Issue.record("expected hash candidates")
      return
    }
    #expect(
      hashes.first?.copyValue
        == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    // JWT local ephemeral decode
    let headerB64 = Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8).base64EncodedString()
      .replacingOccurrences(of: "=", with: "")
    let payloadB64 = Data(#"{"sub":"dev","exp":1700000500}"#.utf8).base64EncodedString()
      .replacingOccurrences(of: "=", with: "")
    guard
      case .candidates(let jwtItems) = BuiltInToolsEngine.evaluate(
        "jwt \(headerB64).\(payloadB64).sig", now: fixed)
    else {
      Issue.record("expected jwt candidates")
      return
    }
    #expect(jwtItems.count == 2)
    #expect(jwtItems.allSatisfy { $0.isSecretTransient })
    #expect(jwtItems[0].badge == "未过期")
    #expect(jwtItems[0].copyValue?.contains("\"sub\"") == true)
  }

  @Test func calculatorEnforcesBoundsAndConvertsRadices() throws {
    #expect(try BuiltInToolsEngine.evaluateMathExpression("1024 * 768") == 786_432)
    #expect(try BuiltInToolsEngine.evaluateMathExpression("(3 + 5) ^ 2") == 64)
    #expect(try BuiltInToolsEngine.evaluateMathExpression("0xff + 0b1") == 256)
    #expect(throws: BuiltInToolsEngine.CalculatorError.divisionByZero) {
      _ = try BuiltInToolsEngine.evaluateMathExpression("10 / (5 - 5)")
    }
    #expect(throws: BuiltInToolsEngine.CalculatorError.overflow) {
      _ = try BuiltInToolsEngine.evaluateMathExpression("2 ^ 5000")
    }
    let nested = String(repeating: "(", count: 40) + "1" + String(repeating: ")", count: 40)
    #expect(throws: BuiltInToolsEngine.CalculatorError.nestingTooDeep) {
      _ = try BuiltInToolsEngine.evaluateMathExpression(nested)
    }

    guard case .candidates(let calcItems) = BuiltInToolsEngine.evaluate("= 255") else {
      Issue.record("expected calc candidates")
      return
    }
    #expect(calcItems.contains { $0.id == "calc.dec" && $0.copyValue == "255" })
    #expect(calcItems.contains { $0.id == "calc.hex" && $0.copyValue == "0xFF" })
    #expect(calcItems.contains { $0.id == "calc.bin" && $0.copyValue == "0b11111111" })
  }

  @Test func builtInWorkflowCatalogExecutesMultiStepDAG() async throws {
    let presets = BuiltInWorkflowCatalog.deterministicPresets()
    #expect(presets.count >= 6)
    let b64Json = try #require(presets.first { $0.id == "wf.b64.json" })
    let runtime = WorkflowRuntime()
    let encoded = Data(#"{"b":2,"a":1}"#.utf8).base64EncodedString()
    // Fail-closed before explicit approval
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      _ = try await runtime.run(b64Json.manifest, input: encoded)
    }
    try await runtime.approve(
      b64Json.manifest,
      reviewedDigest: b64Json.manifest.stableDigest,
      approvedNodeIDs: Set(b64Json.manifest.nodes.map(\.id)),
      permissions: b64Json.manifest.permissions)
    let result = try await runtime.run(b64Json.manifest, input: encoded)
    #expect(result.status == .succeeded)
    #expect(result.output.contains("\"a\" : 1"))
    #expect(result.output.contains("\"b\" : 2"))
  }

  @Test func youdaoClientSignsV3ProperlyAndBlocksSecrets() async throws {
    #expect(YoudaoTranslateClient.truncatedInput("hello") == "hello")
    let longText = "1234567890abcdefghij12345"
    #expect(YoudaoTranslateClient.truncatedInput(longText) == "123456789025fghij12345")
    #expect(TranslationLanguageDetector.detectDirection(for: "你好世界") == .zhToEn)
    #expect(TranslationLanguageDetector.detectDirection(for: "hello world") == .enToZh)

    let client = YoudaoTranslateClient(
      transport: MockYoudaoTransport { url, body, _ in
        #expect(url.absoluteString == "https://openapi.youdao.com/api")
        #expect(url.query == nil)
        let form = String(decoding: body, as: UTF8.self)
        #expect(form.contains("signType=v3"))
        #expect(!form.contains("test-secret-value"))
        let json =
          #"{"errorCode":"0","translation":["你好"],"basic":{"phonetic":"həˈləʊ","explains":["int. 你好"]}}"#
        return (Data(json.utf8), 200)
      })
    let result = try await client.translate(
      "hello", appKey: "demo-app-key", appSecret: "test-secret-value",
      salt: "fixed-salt", now: Date(timeIntervalSince1970: 1_700_000_000))
    #expect(result.translation == "你好")
    #expect(result.phonetic == "həˈləʊ")
    #expect(result.explains == ["int. 你好"])

    await #expect(throws: YoudaoTranslateError.blockedSensitiveContent) {
      _ = try await client.translate(
        "ghp_abcdefghijklmnopqrstuvwxyz123456",
        appKey: "demo-app-key", appSecret: "test-secret-value")
    }
  }

  @Test func fileSearchMacOSVarPrefixAliasCanonicalizesSafely() throws {
    let rawTemp = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-alias-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: rawTemp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: rawTemp) }
    let authorized = try FileSearchRoot.authorize(directory: rawTemp)
    #expect(
      authorized.url.path.hasPrefix("/private/var/")
        || authorized.url.path.hasPrefix("/private/tmp/"))
  }

  @Test @MainActor func preferencesStoresRoundTripAndFailClosedOnCorruption() throws {
    let suite = "devpilot.command.prefs.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let gwStore = GatewayPreferencesStore(preferences: defaults)
    #expect(!gwStore.requiresRecovery)
    #expect(!gwStore.values.isConfigured)
    var updated = gwStore.values
    updated.baseURL = "https://api.example.invalid/v1"
    updated.modelID = "gpt-4.1-mini"
    updated.trustClass = .publicCloud
    try gwStore.save(updated)
    let reloaded = GatewayPreferencesStore(preferences: defaults)
    #expect(reloaded.values == updated)

    // Corrupt bytes trigger fail-closed recovery without touching original bytes
    let corrupt = Data("corrupt-json".utf8)
    defaults.set(corrupt, forKey: GatewayPreferencesStore.storageKey)
    let broken = GatewayPreferencesStore(preferences: defaults)
    #expect(broken.requiresRecovery)
    #expect(defaults.data(forKey: GatewayPreferencesStore.storageKey) == corrupt)

    defaults.set(corrupt, forKey: FileSearchPreferencesStore.storageKey)
    let brokenFS = FileSearchPreferencesStore(preferences: defaults)
    #expect(brokenFS.requiresRecovery)
    #expect(defaults.data(forKey: FileSearchPreferencesStore.storageKey) == corrupt)
  }

  @Test func crL2006And007RegressionChecks() {
    // CR-L2-006: arbitrary passphrase under _mode metadata name must be rejected
    #expect(ClipboardSecretScanner.shared.firstMatch(in: "token_mode=hunter2secret") != nil)
    #expect(ClipboardSecretScanner.shared.firstMatch(in: "token_mode=supersecretpass") != nil)
    // CR-L2-007: letters-only OpenAI/Anthropic keys must be rejected
    #expect(
      ClipboardSecretScanner.shared.firstMatch(
        in: "sk-proj-abcdefghijklmnopqrstuvwxyzABCDEFGH") != nil)
    #expect(
      ClipboardSecretScanner.shared.firstMatch(
        in: "sk-ant-api03-abcdefghijklmnopqrstuvwxyzABCDEFGH") != nil)
  }

  @Test @MainActor func privateGatewayAuthorizedAddressesPersistAndSatisfyPolicy() throws {
    let suite = "devpilot.gateway.private.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = GatewayPreferencesStore(preferences: defaults)
    var settings = store.values
    settings.baseURL = "https://gw.internal.example/v1"
    settings.modelID = "qwen-32b"
    settings.trustClass = .privateGateway
    settings.authorizedHosts = ["gw.internal.example"]
    settings.authorizedAddresses = []
    try store.save(settings)

    // Missing authorizedAddresses fails closed
    let unauthProfile = try store.values.makeProfile()
    let evidence = GatewayEndpointEvidence(
      baseURL: try #require(URL(string: unauthProfile.baseURL)),
      resolvedAddresses: ["10.0.0.5"],
      connectedAddress: "10.0.0.5",
      tlsServerName: "gw.internal.example",
      usedProxy: false,
      endpointRevision: unauthProfile.endpointRevision,
      addressBindingVerified: true)
    #expect(throws: GatewayURLPolicyError.privateGatewayRequiresAuthorization) {
      try GatewayConnectionPolicy.validate(
        profile: unauthProfile, evidence: evidence, origins: [.userLiteral])
    }

    // Persisting authorizedAddresses satisfies GatewayConnectionPolicy after reload
    settings.authorizedAddresses = ["10.0.0.5"]
    settings.endpointRevision &+= 1
    try store.save(settings)
    let reloaded = GatewayPreferencesStore(preferences: defaults)
    #expect(reloaded.values.authorizedAddresses == ["10.0.0.5"])
    let authProfile = try reloaded.values.makeProfile()
    let authEvidence = GatewayEndpointEvidence(
      baseURL: try #require(URL(string: authProfile.baseURL)),
      resolvedAddresses: ["10.0.0.5"],
      connectedAddress: "10.0.0.5",
      tlsServerName: "gw.internal.example",
      usedProxy: false,
      endpointRevision: authProfile.endpointRevision,
      addressBindingVerified: true)
    try GatewayConnectionPolicy.validate(
      profile: authProfile, evidence: authEvidence, origins: [.userLiteral])
  }

  @Test @MainActor func quickCommandHotKeyDefaultsPersistAndFailClosed() throws {
    let suite = "devpilot.quickcommand.hotkey.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    #expect(!store.requiresRecovery)
    #expect(store.values.enabled)
    #expect(store.values.shortcut == .defaultQuickCommand)
    #expect(store.values.shortcut.displayTitle == "⇧⌘Space")
    try store.values.shortcut.validate()

    // Save custom Ctrl+Space shortcut and round-trip
    var custom = store.values
    custom.shortcut = SmartBreakShortcut(
      keyCode: 49, command: false, shift: false, option: false, control: true)
    try store.save(custom)
    let reloaded = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    #expect(reloaded.values.shortcut.displayTitle == "⌃Space")

    // Single Command+Space is reserved by macOS Spotlight and rejected
    var reserved = reloaded.values
    reserved.shortcut = SmartBreakShortcut(
      keyCode: 49, command: true, shift: false, option: false, control: false)
    #expect(throws: SmartBreakSettingsError.invalidSettings) {
      try reloaded.save(reserved)
    }

    // Corrupt stored bytes fail closed with disabled state while preserving original bytes
    let corrupt = Data("corrupt-hotkey".utf8)
    defaults.set(corrupt, forKey: QuickCommandHotKeyPreferencesStore.storageKey)
    let broken = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    #expect(broken.requiresRecovery)
    #expect(!broken.values.enabled)
    #expect(defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == corrupt)

    defaults.removeObject(forKey: QuickCommandHotKeyPreferencesStore.storageKey)
    let fileSearchStore = QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults)
    #expect(fileSearchStore.values.enabled)
    #expect(fileSearchStore.values.shortcut == .defaultFileSearch)
    #expect(fileSearchStore.values.shortcut.displayTitle == "⌥`")
    #expect(
      QuickCommandHotKeyPreferencesStore.fileSearchStorageKey
        == "devpilot.fileSearch.hotkey.v1")
    var fileSearchCustom = fileSearchStore.values
    fileSearchCustom.shortcut = SmartBreakShortcut(
      keyCode: 50, command: true, shift: false, option: false, control: false)
    try fileSearchStore.save(fileSearchCustom)
    #expect(
      QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults).values
        == fileSearchCustom)
    #expect(defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == nil)
  }

  @Test(arguments: [true, false])
  @MainActor func legacyWorkbenchDefaultMigratesOncePreservingEnabledState(enabled: Bool) throws {
    let suite = "devpilot.quickcommand.migration.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let legacyShortcut = SmartBreakShortcut(
      keyCode: 49, command: false, shift: false, option: true, control: false)
    let legacyData = try JSONEncoder().encode(
      LegacyQuickCommandEnvelope(
        schemaVersion: 1,
        settings: QuickCommandHotKeySettings(enabled: enabled, shortcut: legacyShortcut)))
    defaults.set(legacyData, forKey: QuickCommandHotKeyPreferencesStore.storageKey)

    let migrated = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    #expect(!migrated.requiresRecovery)
    #expect(migrated.values.enabled == enabled)
    #expect(migrated.values.shortcut == .defaultQuickCommand)
    let migratedData = try #require(
      defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey))
    let envelope = try JSONDecoder().decode(LegacyQuickCommandEnvelope.self, from: migratedData)
    #expect(envelope.schemaVersion == 1)
    #expect(envelope.settings == migrated.values)
    let fields = try #require(JSONSerialization.jsonObject(with: migratedData) as? [String: Any])
    #expect(fields["legacyDefaultMigrationCompleted"] as? Bool == true)
    migrated.reload()
    #expect(defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == migratedData)

    // A deliberate later choice of the legacy combination survives subsequent launches.
    var deliberateLegacy = migrated.values
    deliberateLegacy.shortcut = legacyShortcut
    try migrated.save(deliberateLegacy)
    let savedData = defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey)
    let reloaded = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    #expect(reloaded.values == deliberateLegacy)
    #expect(defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == savedData)
  }

  @Test @MainActor func legacyCustomWorkbenchAndFileShortcutBytesRemainUnchanged() throws {
    let suite = "devpilot.quickcommand.preserved.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let customShortcut = SmartBreakShortcut(
      keyCode: 49, command: false, shift: false, option: false, control: true)
    let customData = try JSONEncoder().encode(
      LegacyQuickCommandEnvelope(
        schemaVersion: 1,
        settings: QuickCommandHotKeySettings(enabled: false, shortcut: customShortcut)))
    let fileSettings = QuickCommandHotKeySettings(
      enabled: false,
      shortcut: SmartBreakShortcut(
        keyCode: 49, command: false, shift: false, option: true, control: false))
    let fileData = try JSONEncoder().encode(
      LegacyQuickCommandEnvelope(schemaVersion: 1, settings: fileSettings))
    defaults.set(customData, forKey: QuickCommandHotKeyPreferencesStore.storageKey)
    defaults.set(fileData, forKey: QuickCommandHotKeyPreferencesStore.fileSearchStorageKey)

    let workbench = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    #expect(!workbench.requiresRecovery)
    #expect(!workbench.values.enabled)
    #expect(workbench.values.shortcut == customShortcut)
    #expect(defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == customData)
    let fileSearch = QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults)
    #expect(!fileSearch.requiresRecovery)
    #expect(fileSearch.values == fileSettings)
    #expect(
      defaults.data(forKey: QuickCommandHotKeyPreferencesStore.fileSearchStorageKey) == fileData)

    // A new installation can deliberately select ⌥Space before any migration ran.
    defaults.removeObject(forKey: QuickCommandHotKeyPreferencesStore.storageKey)
    let fresh = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    var deliberateLegacy = fresh.values
    deliberateLegacy.shortcut = fileSettings.shortcut
    try fresh.save(deliberateLegacy)
    #expect(QuickCommandHotKeyPreferencesStore(preferences: defaults).values == deliberateLegacy)
  }

  @Test @MainActor func malformedWorkbenchEnvelopesRemainUntouchedAndDisabled() throws {
    let suite = "devpilot.quickcommand.recovery.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let shortcut: [String: Any] = [
      "keyCode": 49, "command": false, "shift": false, "option": true, "control": false,
    ]
    let settings: [String: Any] = ["enabled": true, "shortcut": shortcut]
    let invalidEnvelopes: [[String: Any]] = [
      ["schemaVersion": 2, "settings": settings],
      ["schemaVersion": 1, "settings": settings, "legacyDefaultMigrationCompleted": NSNull()],
      ["schemaVersion": 1, "settings": settings, "legacyDefaultMigrationCompleted": "true"],
      ["schemaVersion": 1, "settings": ["enabled": true, "shortcut": NSNull()]],
    ]
    var invalidObjects: [Any] = try invalidEnvelopes.map {
      try JSONSerialization.data(withJSONObject: $0)
    }
    invalidObjects.append(
      Data(repeating: 0x20, count: QuickCommandHotKeyPreferencesStore.maxStoredBytes + 1))
    invalidObjects.append("invalid-non-data")
    for original in invalidObjects {
      defaults.set(original, forKey: QuickCommandHotKeyPreferencesStore.storageKey)
      let broken = QuickCommandHotKeyPreferencesStore(preferences: defaults)
      #expect(broken.requiresRecovery)
      #expect(!broken.values.enabled)
      if let originalData = original as? Data {
        #expect(
          defaults.data(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == originalData)
      } else {
        #expect(
          defaults.string(forKey: QuickCommandHotKeyPreferencesStore.storageKey) == original
            as? String)
      }
      #expect(throws: SmartBreakSettingsError.recoveryRequired) {
        try broken.save(QuickCommandHotKeySettings())
      }
    }
  }

}
