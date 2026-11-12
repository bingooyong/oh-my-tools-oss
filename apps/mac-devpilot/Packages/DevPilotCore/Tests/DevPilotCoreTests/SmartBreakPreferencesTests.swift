import Foundation
import Testing

@testable import DevPilotCore

@Suite("SmartBreak configuration and persistence")
@MainActor
struct SmartBreakPreferencesTests {
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "devpilot.smartBreak.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  @Test func defaultsDoNotWriteOrTouchExistingServicePreferences() throws {
    try withDefaults { defaults in
      defaults.set(true, forKey: "devpilot.autostart.dsh")
      let before = defaults.dictionaryRepresentation()
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(!store.values.enabled)
      #expect(store.values.workIntervalMinutes == 60)
      #expect(store.values.breakDurationMinutes == 1)
      #expect(store.values.displayStrategy == .primary)
      #expect(store.values.forceBreakMode)
      #expect(!store.values.playCompletionSound)
      #expect(store.history.isEmpty && store.manualPause == nil)
      #expect(!store.requiresRecovery)
      #expect(NSDictionary(dictionary: defaults.dictionaryRepresentation()).isEqual(to: before))
    }
  }

  @Test func saveRoundTripPauseAndHistoryWithoutServiceMutation() throws {
    try withDefaults { defaults in
      defaults.set(true, forKey: "devpilot.autostart.dsh")
      let store = SmartBreakPreferencesStore(preferences: defaults)
      var settings = store.values
      settings.enabled = true
      settings.workIntervalMinutes = 45
      settings.breakDurationMinutes = 3
      settings.displayStrategy = .all
      try store.save(settings)
      let pause = SmartBreakPause(until: nil, meetingMode: true)
      store.savePause(pause)
      let now = Date()
      let entry = SmartBreakHistoryEntry(endedAt: now, durationSeconds: 180, outcome: .completed)
      store.appendHistory([entry], now: now)
      let second = SmartBreakPreferencesStore(preferences: defaults)
      #expect(second.values == settings)
      #expect(second.manualPause == pause)
      #expect(second.history == [entry])
      #expect(defaults.bool(forKey: "devpilot.autostart.dsh"))
    }
  }

  @Test func missingSettingsFieldsMigrateWithSafeDefaults() throws {
    try withDefaults { defaults in
      defaults.set(
        Data(#"{"schemaVersion":1,"settings":{"workIntervalMinutes":30}}"#.utf8),
        forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(!store.requiresRecovery)
      #expect(!store.values.enabled)
      #expect(store.values.workIntervalMinutes == 30)
      #expect(store.values.breakDurationMinutes == 1)
      #expect(store.values.suppressDuringCameraUse)
      #expect(store.values.resumeGraceSeconds == 120)
    }
  }

  @Test func corruptUnknownAndOversizedOriginalsRemainExact() throws {
    for original in [
      Data("not JSON".utf8),
      Data(#"{"schemaVersion":99,"settings":{"enabled":true}}"#.utf8),
      Data(repeating: 42, count: 65_537),
      Data(#"{"schemaVersion":1,"settings":{"enabled":true,"workIntervalMinutes":1}}"#.utf8),
      Data(#"{"schemaVersion":1,"settings":{"enabled":"true"}}"#.utf8),
    ] {
      try withDefaults { defaults in
        defaults.set(original, forKey: SmartBreakPreferencesStore.storageKey)
        let store = SmartBreakPreferencesStore(preferences: defaults)
        #expect(store.requiresRecovery)
        #expect(!store.values.enabled)
        #expect(throws: SmartBreakSettingsError.recoveryRequired) { try store.save(.init()) }
        store.savePause(.init(until: nil))
        store.appendHistory(
          [.init(endedAt: Date(), durationSeconds: 1, outcome: .completed)], now: Date())
        #expect(defaults.data(forKey: SmartBreakPreferencesStore.storageKey) == original)
      }
    }
  }

  @Test func wrongPropertyListTypesArePreservedUntilExplicitReset() throws {
    try withDefaults { defaults in
      let original = ["unsupported": ["nested": "value"]]
      defaults.set(original, forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(store.requiresRecovery)
      #expect(
        defaults.dictionary(forKey: SmartBreakPreferencesStore.storageKey)
          as? [String: [String: String]] == original)
      try store.resetPreservingBackup()
      #expect(!store.requiresRecovery)
      #expect(!store.values.enabled)
      let backupData = try #require(defaults.data(forKey: SmartBreakPreferencesStore.backupKey))
      let archive = try #require(
        PropertyListSerialization.propertyList(from: backupData, format: nil) as? [String: Data])
      let saved = try #require(archive[SmartBreakPreferencesStore.storageKey])
      let restored = try PropertyListSerialization.propertyList(from: saved, format: nil)
      #expect(restored as? [String: [String: String]] == original)
    }
  }

  @Test func resetRetainsHistoryAndPriorRecoveryBackup() throws {
    try withDefaults { defaults in
      let store = SmartBreakPreferencesStore(preferences: defaults)
      let now = Date()
      let entry = SmartBreakHistoryEntry(endedAt: now, durationSeconds: 60, outcome: .completed)
      store.appendHistory([entry], now: now)
      try store.save(store.values)
      try store.resetPreservingBackup()
      let firstBackup = try #require(defaults.data(forKey: SmartBreakPreferencesStore.backupKey))
      try store.resetPreservingBackup()
      let nextBackup = try #require(defaults.data(forKey: SmartBreakPreferencesStore.backupKey))
      let archive = try #require(
        PropertyListSerialization.propertyList(from: nextBackup, format: nil) as? [String: Data])
      let previous = try #require(archive["previousBackup"])
      #expect(
        try PropertyListSerialization.propertyList(from: previous, format: nil) as? Data
          == firstBackup)
      #expect(store.history == [entry])
      #expect(SmartBreakPreferencesStore(preferences: defaults).history == [entry])
    }
  }

  @Test func historyIsDeduplicatedBoundedAndOldOrFutureDataIsExcluded() throws {
    try withDefaults { defaults in
      let store = SmartBreakPreferencesStore(preferences: defaults)
      let now = Date()
      let entries = (0..<200).map { index in
        SmartBreakHistoryEntry(
          endedAt: now.addingTimeInterval(Double(index - 200)), durationSeconds: 60,
          outcome: .completed)
      }
      store.appendHistory(entries, now: now)
      store.appendHistory(entries, now: now)
      #expect(store.history.count == 200)
      let latest = SmartBreakHistoryEntry(endedAt: now, durationSeconds: 60, outcome: .completed)
      store.appendHistory(
        [
          latest,
          .init(
            endedAt: now.addingTimeInterval(-31 * 86_400), durationSeconds: 1, outcome: .completed),
          .init(endedAt: now.addingTimeInterval(10), durationSeconds: 1, outcome: .completed),
        ], now: now)
      #expect(store.history.count == 200)
      #expect(store.history.last == latest)
      #expect(!store.history.contains(entries[0]))
    }
  }

  @Test func corruptHistoryAndPauseDisableWithoutOverwriting() throws {
    for key in [SmartBreakPreferencesStore.historyKey, SmartBreakPreferencesStore.pauseKey] {
      try withDefaults { defaults in
        var settings = SmartBreakSettings()
        settings.enabled = true
        try SmartBreakPreferencesStore(preferences: defaults).save(settings)
        let original = Data("unsupported".utf8)
        defaults.set(original, forKey: key)
        let store = SmartBreakPreferencesStore(preferences: defaults)
        #expect(store.requiresRecovery)
        #expect(!store.values.enabled)
        #expect(defaults.data(forKey: key) == original)
      }
    }
  }

  @Test func conflictNeverSilentlyOverwritesExternalConfiguration() throws {
    try withDefaults { defaults in
      let first = SmartBreakPreferencesStore(preferences: defaults)
      let second = SmartBreakPreferencesStore(preferences: defaults)
      var settings = second.values
      settings.enabled = true
      try second.save(settings)
      let exact = defaults.data(forKey: SmartBreakPreferencesStore.storageKey)
      #expect(throws: SmartBreakSettingsError.conflict) { try first.save(.init()) }
      #expect(first.requiresRecovery)
      #expect(!first.values.enabled)
      #expect(defaults.data(forKey: SmartBreakPreferencesStore.storageKey) == exact)
    }
  }

  @Test func boundsInvalidRulesAndDuplicateRulesAreRejected() throws {
    let mutations: [(inout SmartBreakSettings) -> Void] = [
      { $0.workIntervalMinutes = 14 }, { $0.workIntervalMinutes = 241 },
      { $0.breakDurationMinutes = 0 }, { $0.breakDurationMinutes = 11 },
      { $0.warningSeconds = -1 }, { $0.warningSeconds = 61 },
      { $0.resumeGraceSeconds = 0 }, { $0.resumeGraceSeconds = 601 },
      { $0.idleThresholdSeconds = 0 }, { $0.idleThresholdSeconds = 3601 },
      { $0.applicationRules.append($0.applicationRules[0]) },
      { $0.applicationRules = [.init(bundleIdentifier: "*", name: "Wildcard")] },
      { $0.applicationRules = [.init(bundleIdentifier: "com.example app", name: "Space")] },
      { $0.applicationRules = [.init(bundleIdentifier: "com.example", name: "\n")] },
    ]
    for mutate in mutations {
      var value = SmartBreakSettings()
      mutate(&value)
      #expect(throws: SmartBreakSettingsError.invalidSettings) { try value.validate() }
    }
  }
}
