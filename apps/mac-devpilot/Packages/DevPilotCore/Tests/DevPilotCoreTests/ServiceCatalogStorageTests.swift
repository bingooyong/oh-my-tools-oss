import Foundation
import Testing

@testable import DevPilotCore

@Suite("Service catalog preferences and migration")
@MainActor
struct ServiceCatalogStorageTests {
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "devpilot.catalog.preferences.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  @Test func absentPreferencesNeverEnableStartupOrWrite() throws {
    try withDefaults { defaults in
      let store = ServiceCatalogPreferencesStore(preferences: defaults)
      #expect(store.values.isEmpty && store.revision == "missing")
      #expect(!store.preference(for: "new.service").autoStart)
      #expect(defaults.object(forKey: ServiceCatalogPreferencesStore.storageKey) == nil)
    }
  }

  @Test func stableIDsPreserveChoicesAndMissingServicesUseSafeDefaults() throws {
    try withDefaults { defaults in
      let store = ServiceCatalogPreferencesStore(preferences: defaults)
      let choice = ServiceCatalogPreferences(
        visible: false, autoStart: true, favorite: true, sortIndex: 7)
      try store.save(["stable.service": choice], expectedRevision: store.revision)
      let reloaded = ServiceCatalogPreferencesStore(preferences: defaults)
      #expect(reloaded.preference(for: "stable.service") == choice)
      #expect(reloaded.preference(for: "other.service") == ServiceCatalogPreferences())
      #expect(!reloaded.migrationCompleted)
    }
  }

  @Test func malformedFutureAndWrongTypeValuesArePreservedWithStartupDisabled() throws {
    let inputs: [Any] = [
      Data("broken".utf8), "unexpected property list", true, Date(timeIntervalSince1970: 123.5),
      Data("{\"schemaVersion\":2,\"byServiceID\":{},\"migrationCompleted\":true}".utf8),
      Data(repeating: 42, count: ServiceCatalogPreferencesStore.maximumBytes + 1),
    ]
    for original in inputs {
      try withDefaults { defaults in
        defaults.set(original, forKey: ServiceCatalogPreferencesStore.storageKey)
        let before = try PropertyListSerialization.data(
          fromPropertyList: original, format: .binary, options: 0)
        let store = ServiceCatalogPreferencesStore(preferences: defaults)
        #expect(store.isReadOnly && store.values.isEmpty)
        #expect(!store.preference(for: "stable.service").autoStart)
        #expect(throws: ServiceCatalogPreferencesError.readOnly) {
          try store.save([:], expectedRevision: store.revision)
        }
        let after = try PropertyListSerialization.data(
          fromPropertyList: try #require(
            defaults.object(forKey: ServiceCatalogPreferencesStore.storageKey)),
          format: .binary, options: 0)
        #expect(before == after)
      }
    }
  }

  @Test func strictKeysTypesDuplicatesAndBoundsRejectAmbiguousStartupConsent() throws {
    let baseline = """
      {"schemaVersion":1,"migrationCompleted":false,"byServiceID":{"fixture":{"visible":true,"autoStart":true,"favorite":false,"sortIndex":0}}}
      """
    for altered in [
      baseline.replacingOccurrences(
        of: "\"autoStart\":true", with: "\"autoStart\":false,\"autoStart\":true"),
      baseline.replacingOccurrences(
        of: "\"autoStart\":true", with: "\"autoStart\":false,\"auto\\u0053tart\":true"),
      baseline.replacingOccurrences(of: "\"autoStart\":true", with: "\"autoStart\":1"),
      baseline.replacingOccurrences(of: "\"sortIndex\":0", with: "\"sortIndex\":0.0"),
      baseline.replacingOccurrences(of: "\"sortIndex\":0", with: "\"sortIndex\":1000001"),
      baseline.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":true"),
      baseline.replacingOccurrences(of: "\"favorite\":false", with: "\"unknown\":false"),
      baseline.replacingOccurrences(of: "\"fixture\"", with: "\"../fixture\""),
    ] {
      try withDefaults { defaults in
        let original = Data(altered.utf8)
        defaults.set(original, forKey: ServiceCatalogPreferencesStore.storageKey)
        let store = ServiceCatalogPreferencesStore(preferences: defaults)
        #expect(store.isReadOnly)
        #expect(!store.preference(for: "fixture").autoStart)
        #expect(defaults.data(forKey: ServiceCatalogPreferencesStore.storageKey) == original)
      }
    }
  }

  @Test func stalePreferenceSaveCannotOverwriteAnotherWriter() throws {
    try withDefaults { defaults in
      let first = ServiceCatalogPreferencesStore(preferences: defaults)
      let second = ServiceCatalogPreferencesStore(preferences: defaults)
      try first.save(["fixture": .init(favorite: true)], expectedRevision: first.revision)
      #expect(throws: ServiceCatalogPreferencesError.conflict) {
        try second.save(["fixture": .init(autoStart: true)], expectedRevision: second.revision)
      }
      second.reload()
      #expect(second.preference(for: "fixture").favorite)
      #expect(!second.preference(for: "fixture").autoStart)
    }
  }

  @Test func migrationWritesOnlyAbsentEnvelopeAndRetainsLegacyKeys() throws {
    try withDefaults { defaults in
      defaults.set(true, forKey: "devpilot.autostart.dsh")
      defaults.set("/tmp/synthetic-project", forKey: "devpilot.dsh.workingDirectory")
      defaults.set("unrelated", forKey: "do.not.back.up")
      let store = ServiceCatalogPreferencesStore(preferences: defaults)
      try store.migrateIfMissing(["dsh.web": .init(autoStart: true)])
      #expect(store.migrationCompleted)
      #expect(store.preference(for: "dsh.web").autoStart)
      let original = defaults.data(forKey: ServiceCatalogPreferencesStore.storageKey)
      try store.migrateIfMissing(["unrelated": .init(autoStart: true)])
      #expect(defaults.data(forKey: ServiceCatalogPreferencesStore.storageKey) == original)
      #expect(defaults.bool(forKey: "devpilot.autostart.dsh"))
      #expect(defaults.string(forKey: "devpilot.dsh.workingDirectory") == "/tmp/synthetic-project")
      let originalData = try #require(original)
      let envelope = try #require(
        JSONSerialization.jsonObject(with: originalData) as? [String: Any])
      let encodedBackup = try #require(envelope["legacyBackupBase64"] as? String)
      let backup = try #require(Data(base64Encoded: encodedBackup))
      let legacy = try #require(
        PropertyListSerialization.propertyList(from: backup, options: [], format: nil)
          as? [String: Any])
      #expect(legacy["devpilot.autostart.dsh"] as? Bool == true)
      #expect(legacy["devpilot.dsh.workingDirectory"] as? String == "/tmp/synthetic-project")
      #expect(legacy["do.not.back.up"] == nil)
      try store.save(["dsh.web": .init(favorite: true)], expectedRevision: store.revision)
      let saved = try #require(defaults.data(forKey: ServiceCatalogPreferencesStore.storageKey))
      let savedEnvelope = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
      #expect(savedEnvelope["legacyBackupBase64"] as? String == encodedBackup)
    }
  }

  @Test func legacyPlanPreservesChoicesAndExactDshRecipeWithoutIO() throws {
    let legacy = MaintenancePreferences(
      showColima: false, showDsh: true, autoStartColima: true, autoStartDsh: false,
      dshWorkingDirectory: "/tmp/synthetic-project", dshSkipBuild: false)
    let plan = try ServiceCatalogMigration.makePlan(legacy: legacy)
    #expect(plan.configuration.schemaVersion == 1)
    #expect(plan.preferences["colima.default"]?.visible == false)
    #expect(plan.preferences["colima.default"]?.autoStart == true)
    #expect(plan.preferences["dsh.web"]?.visible == true)
    #expect(plan.preferences["dsh.web"]?.autoStart == false)
    let service = try #require(plan.configuration.services.first { $0.id == "dsh.web" })
    guard case .tmuxProcess(let process) = service.config else {
      Issue.record("Expected dsh to be an ordinary tmux service")
      return
    }
    #expect(process.workingDirectory == "/tmp/synthetic-project")
    #expect(process.tmuxSession == "dshweb")
    #expect(
      process.arguments == [
        "run", "dev:web", "--", "--patch", "${workingDirectory}/tmp/fix-connection.patch.yml",
      ])
    #expect(process.unsetEnvironment == ["PNPM_HOME"])
    #expect(process.environment["npm_config_verify_deps_before_run"] == "false")
    #expect(process.environment["COREPACK_ENABLE_NETWORK"] == "0")
    #expect(throws: DshLifecycleError.invalidConfiguration) {
      try ServiceCatalogMigration.makePlan(legacy: .init(dshWorkingDirectory: "relative/path"))
    }
  }

  @Test func oversizedMigrationBackupPreservesOriginalWithoutMarkingCompletion() throws {
    try withDefaults { defaults in
      let original = String(repeating: "x", count: ServiceCatalogPreferencesStore.maximumBytes)
      defaults.set(original, forKey: "devpilot.dsh.workingDirectory")
      let store = ServiceCatalogPreferencesStore(preferences: defaults)
      #expect(throws: ServiceCatalogPreferencesError.invalidValue) {
        try store.migrateIfMissing([:])
      }
      #expect(!store.migrationCompleted)
      #expect(defaults.object(forKey: ServiceCatalogPreferencesStore.storageKey) == nil)
      #expect(defaults.string(forKey: "devpilot.dsh.workingDirectory") == original)
    }
  }

  @Test func executionDigestIgnoresDisplayNameButCoversArgumentsDirectoryAndEnvironment() throws {
    let first = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/synthetic-project")
    let renamed = ServiceDefinition(
      id: first.id, name: "Renamed", enabled: false, config: first.config)
    let original = try ServiceExecutionDigest.make(service: first, toolPaths: ToolPaths())
    #expect(try ServiceExecutionDigest.make(service: renamed, toolPaths: ToolPaths()) == original)
    let moved = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/another-synthetic-project")
    let rebuilt = ServiceCatalogRecipes.dsh(
      workingDirectory: "/tmp/synthetic-project", skipBuild: false)
    #expect(try ServiceExecutionDigest.make(service: moved, toolPaths: ToolPaths()) != original)
    #expect(try ServiceExecutionDigest.make(service: rebuilt, toolPaths: ToolPaths()) != original)
    #expect(
      try ServiceExecutionDigest.make(service: first, toolPaths: ToolPaths(tmux: "/tmp/tmux"))
        != original)
  }
}
