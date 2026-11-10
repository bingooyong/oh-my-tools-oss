import Foundation
import Testing

@testable import DevPilotCore

@Suite("Maintenance preferences")
@MainActor
struct MaintenancePreferencesTests {
  private func withPreferences(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "devpilot.preferences.tests.\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    try body(preferences)
  }

  @Test func defaultsDisplayBothAndNeverOptIntoStartup() throws {
    try withPreferences { preferences in
      let store = MaintenancePreferencesStore(preferences: preferences)
      #expect(store.values.showColima && store.values.showDsh)
      #expect(!store.values.autoStartColima && !store.values.autoStartDsh)
      #expect(store.values.dshSkipBuild)
      #expect(store.configurationErrorMessage == nil)
      #expect(preferences.object(forKey: "devpilot.autostart.dsh") == nil)
    }
  }

  @Test func displayAndStartupChoicesPersistIndependently() throws {
    try withPreferences { preferences in
      let store = MaintenancePreferencesStore(preferences: preferences)
      try store.saveDshConfiguration(workingDirectory: "/tmp/project with spaces", skipBuild: false)
      store.values.showColima = false
      store.values.showDsh = false
      store.values.autoStartColima = true
      store.values.autoStartDsh = true
      let reloaded = MaintenancePreferencesStore(preferences: preferences)
      #expect(reloaded.values == store.values)
      #expect(!reloaded.values.showColima && !reloaded.values.showDsh)
      #expect(reloaded.values.autoStartColima && reloaded.values.autoStartDsh)
      #expect(try reloaded.dshConfiguration().workingDirectory.path == "/tmp/project with spaces")
      #expect(try reloaded.dshConfiguration().skipBuild == false)
    }
  }

  @Test func legacyWorkingDirectoryIsRetainedWithoutEnablingStartup() throws {
    try withPreferences { preferences in
      preferences.set("/tmp/legacy project", forKey: "devpilot.dsh.workingDirectory")
      let store = MaintenancePreferencesStore(preferences: preferences)
      #expect(store.values.dshWorkingDirectory == "/tmp/legacy project")
      #expect(!store.values.autoStartDsh)
      #expect(store.configurationErrorMessage == nil)
    }
  }

  @Test func invalidSaveDoesNotOverwriteLastValidConfiguration() throws {
    try withPreferences { preferences in
      let store = MaintenancePreferencesStore(preferences: preferences)
      try store.saveDshConfiguration(workingDirectory: "/tmp/valid", skipBuild: false)
      #expect(throws: DshLifecycleError.self) {
        try store.saveDshConfiguration(workingDirectory: "relative/path", skipBuild: true)
      }
      #expect(store.values.dshWorkingDirectory == "/tmp/valid")
      #expect(!store.values.dshSkipBuild)
      #expect(preferences.string(forKey: "devpilot.dsh.workingDirectory") == "/tmp/valid")
    }
  }

  @Test func corruptedExecutionValuesStayPreservedAndCannotEnableAutostart() throws {
    try withPreferences { preferences in
      preferences.set(42, forKey: "devpilot.dsh.workingDirectory")
      preferences.set("yes", forKey: "devpilot.dsh.skipBuild")
      preferences.set(true, forKey: "devpilot.autostart.dsh")
      let store = MaintenancePreferencesStore(preferences: preferences)
      #expect(store.values.dshWorkingDirectory.isEmpty)
      #expect(!store.values.autoStartDsh)
      #expect(store.configurationErrorMessage != nil)
      store.values.autoStartDsh = true
      store.values.showDsh = false
      #expect(!store.values.autoStartDsh)
      #expect(preferences.integer(forKey: "devpilot.dsh.workingDirectory") == 42)
      #expect(preferences.string(forKey: "devpilot.dsh.skipBuild") == "yes")
      #expect(!preferences.bool(forKey: "devpilot.autostart.dsh"))
      try store.saveDshConfiguration(workingDirectory: "/tmp/repaired", skipBuild: false)
      #expect(store.configurationErrorMessage == nil)
      #expect(!store.values.autoStartDsh)
    }
  }

  @Test func malformedBooleanDoesNotCountAsStartupConsent() throws {
    try withPreferences { preferences in
      preferences.set("true", forKey: "devpilot.autostart.colima")
      preferences.set(1, forKey: "devpilot.autostart.dsh")
      let store = MaintenancePreferencesStore(preferences: preferences)
      #expect(!store.values.autoStartColima && !store.values.autoStartDsh)
    }
  }

  @Test func incompleteStartupConfigurationCannotSubstituteDefaultDirectory() throws {
    try withPreferences { preferences in
      preferences.set(true, forKey: "devpilot.autostart.dsh")
      let store = MaintenancePreferencesStore(preferences: preferences)
      #expect(!store.values.autoStartDsh)
      #expect(store.values.dshWorkingDirectory.isEmpty)
      #expect(store.configurationErrorMessage != nil)
    }
  }

  @Test func unsupportedVersionDisablesExecutionAndDoesNotRewriteStorage() throws {
    try withPreferences { preferences in
      preferences.set(2, forKey: "devpilot.maintenance.version")
      preferences.set(true, forKey: "devpilot.autostart.colima")
      preferences.set(true, forKey: "devpilot.autostart.dsh")
      preferences.set("/tmp/future", forKey: "devpilot.dsh.workingDirectory")
      let store = MaintenancePreferencesStore(preferences: preferences)
      store.values.showColima = false
      store.values.autoStartColima = true
      store.values.autoStartDsh = true
      #expect(!store.values.autoStartColima && !store.values.autoStartDsh)
      #expect(store.values.dshWorkingDirectory.isEmpty)
      #expect(preferences.integer(forKey: "devpilot.maintenance.version") == 2)
      #expect(preferences.string(forKey: "devpilot.dsh.workingDirectory") == "/tmp/future")
      #expect(preferences.bool(forKey: "devpilot.autostart.colima"))
      #expect(throws: DshLifecycleError.invalidConfiguration) {
        try store.saveDshConfiguration(workingDirectory: "/tmp/new", skipBuild: true)
      }
    }
  }
}
