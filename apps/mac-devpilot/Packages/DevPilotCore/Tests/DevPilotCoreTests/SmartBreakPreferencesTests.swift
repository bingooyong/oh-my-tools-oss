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
      #expect(store.values.breakDurationMinutes == 3)
      #expect(store.values.displayStrategy == .primary)
      #expect(store.values.forceBreakMode)
      #expect(!store.values.allowEarlyFinish)
      #expect(!store.values.playCompletionSound)
      #expect(store.values.shortcutEnabled)
      #expect(store.values.shortcut == .defaultToggle)
      #expect(store.values.shortcut.displayTitle == "⇧⌘P")
      #expect(store.values.screensaverCoversAllDisplays)
      #expect(store.values.v2DefaultsApplied)
      #expect(store.values.overlayTheme == .breathingHalo)
      #expect(store.values.ambientAnimationEnabled)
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
      #expect(store.values.breakDurationMinutes == 3)
      #expect(store.values.forceBreakMode)
      #expect(!store.values.allowEarlyFinish)
      #expect(store.values.shortcutEnabled)
      #expect(store.values.shortcut == .defaultToggle)
      #expect(store.values.screensaverCoversAllDisplays)
      #expect(store.values.v2DefaultsApplied)
      #expect(store.values.overlayTheme == .breathingHalo)
      #expect(store.values.ambientAnimationEnabled)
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
      {
        $0.shortcut = SmartBreakShortcut(
          keyCode: 35, command: false, shift: true, option: false, control: false)
      },
      {
        $0.shortcut = SmartBreakShortcut(
          keyCode: 53, command: true, shift: true, option: false, control: false)
      },
      {
        $0.shortcut = SmartBreakShortcut(
          keyCode: 12, command: true, shift: false, option: false, control: false)
      },
    ]
    for mutate in mutations {
      var value = SmartBreakSettings()
      mutate(&value)
      #expect(throws: SmartBreakSettingsError.invalidSettings) { try value.validate() }
    }
  }

  @Test func shortcutFormattingSupportedKeysAndValidation() throws {
    let defaultShortcut = SmartBreakShortcut.defaultToggle
    #expect(defaultShortcut == SmartBreakShortcut(keyCode: 35, command: true, shift: true))
    #expect(defaultShortcut.keyLabel == "P")
    #expect(defaultShortcut.displayTitle == "⇧⌘P")
    try defaultShortcut.validate()

    #expect(SmartBreakShortcut.supportedKeyNames.count == 60)
    #expect(SmartBreakShortcut.supportedKeyNames[49] == "Space")
    #expect(SmartBreakShortcut.supportedKeyNames[122] == "F1")
    #expect(SmartBreakShortcut.supportedKeyNames[111] == "F12")

    let allModifiers = SmartBreakShortcut(
      keyCode: 49, command: true, shift: true, option: true, control: true)
    #expect(allModifiers.displayTitle == "⌃⌥⇧⌘Space")
    try allModifiers.validate()

    let controlOnly = SmartBreakShortcut(
      keyCode: 122, command: false, shift: false, option: false, control: true)
    #expect(controlOnly.displayTitle == "⌃F1")
    try controlOnly.validate()

    let optionOnly = SmartBreakShortcut(
      keyCode: 40, command: false, shift: false, option: true, control: false)
    #expect(optionOnly.displayTitle == "⌥K")
    try optionOnly.validate()

    // Reserved keyCodes become valid when combined with extra modifiers.
    for code in [UInt16(12), 13, 4, 46, 43, 49] {
      try SmartBreakShortcut(
        keyCode: code, command: true, shift: true, option: false, control: false
      ).validate()
      try SmartBreakShortcut(
        keyCode: code, command: true, shift: false, option: true, control: false
      ).validate()
      try SmartBreakShortcut(
        keyCode: code, command: true, shift: false, option: false, control: true
      ).validate()
    }

    // Missing primary modifier (command/control/option) is rejected.
    for invalid in [
      SmartBreakShortcut(keyCode: 35, command: false, shift: false, option: false, control: false),
      SmartBreakShortcut(keyCode: 35, command: false, shift: true, option: false, control: false),
    ] {
      #expect(throws: SmartBreakSettingsError.invalidSettings) { try invalid.validate() }
    }

    // Unsupported keyCodes are rejected and show fallback keyLabel.
    for unsupportedCode in [UInt16(53), 36, 48, 999] {
      let shortcut = SmartBreakShortcut(
        keyCode: unsupportedCode, command: true, shift: true, option: false, control: false)
      #expect(shortcut.keyLabel == "Key \(unsupportedCode)")
      #expect(throws: SmartBreakSettingsError.invalidSettings) { try shortcut.validate() }
    }

    // Single-command reserved keyCodes are rejected.
    for reservedCode in [UInt16(12), 13, 4, 46, 43, 48, 49] {
      let shortcut = SmartBreakShortcut(
        keyCode: reservedCode, command: true, shift: false, option: false, control: false)
      #expect(throws: SmartBreakSettingsError.invalidSettings) { try shortcut.validate() }
    }
  }

  @Test func v1ToV2MigrationUpgradesLegacyDefaultsWithoutTouchAndPreservesExplicitV2() throws {
    // Legacy v1 1-minute default migrates to 3-minute, forceBreakMode=true, allowEarlyFinish=false
    // without mutating UserDefaults during store initialization.
    try withDefaults { defaults in
      let legacy = Data(
        #"{"schemaVersion":1,"settings":{"enabled":true,"workIntervalMinutes":45,"breakDurationMinutes":1,"forceBreakMode":false,"allowEarlyFinish":true}}"#
          .utf8)
      defaults.set(legacy, forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.values.enabled)
      #expect(store.values.workIntervalMinutes == 45)
      #expect(store.values.breakDurationMinutes == 3)
      #expect(store.values.forceBreakMode)
      #expect(!store.values.allowEarlyFinish)
      #expect(store.values.shortcutEnabled)
      #expect(store.values.shortcut == .defaultToggle)
      #expect(store.values.screensaverCoversAllDisplays)
      #expect(store.values.v2DefaultsApplied)
      #expect(defaults.data(forKey: SmartBreakPreferencesStore.storageKey) == legacy)
    }

    // Legacy v1 custom break duration (e.g. 5 minutes) is preserved while policy defaults upgrade.
    try withDefaults { defaults in
      let legacyCustom = Data(
        #"{"schemaVersion":1,"settings":{"breakDurationMinutes":5,"forceBreakMode":false,"allowEarlyFinish":true}}"#
          .utf8)
      defaults.set(legacyCustom, forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.values.breakDurationMinutes == 5)
      #expect(store.values.forceBreakMode)
      #expect(!store.values.allowEarlyFinish)
      #expect(store.values.v2DefaultsApplied)
    }

    // Explicit v2 settings keep 1-minute breakDuration and allowEarlyFinish=true across decode & save.
    try withDefaults { defaults in
      let explicitV2 = Data(
        #"{"schemaVersion":1,"settings":{"enabled":true,"breakDurationMinutes":1,"forceBreakMode":false,"allowEarlyFinish":true,"shortcutEnabled":false,"shortcut":{"keyCode":40,"command":false,"shift":false,"option":true,"control":true},"screensaverCoversAllDisplays":false,"v2DefaultsApplied":true}}"#
          .utf8)
      defaults.set(explicitV2, forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.values.breakDurationMinutes == 1)
      #expect(!store.values.forceBreakMode)
      #expect(store.values.allowEarlyFinish)
      #expect(!store.values.shortcutEnabled)
      #expect(
        store.values.shortcut
          == SmartBreakShortcut(
            keyCode: 40, command: false, shift: false, option: true, control: true))
      #expect(!store.values.screensaverCoversAllDisplays)
      #expect(store.values.v2DefaultsApplied)

      try store.save(store.values)
      let reloaded = SmartBreakPreferencesStore(preferences: defaults)
      #expect(reloaded.values == store.values)
    }

    // Stored invalid shortcut triggers recovery fail-closed without overwriting stored data.
    try withDefaults { defaults in
      let badShortcut = Data(
        #"{"schemaVersion":1,"settings":{"enabled":true,"shortcut":{"keyCode":12,"command":true,"shift":false,"option":false,"control":false},"v2DefaultsApplied":true}}"#
          .utf8)
      defaults.set(badShortcut, forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(store.requiresRecovery)
      #expect(!store.values.enabled)
      #expect(defaults.data(forKey: SmartBreakPreferencesStore.storageKey) == badShortcut)
    }
  }

  @Test func overlayThemeAndAmbientAnimationPersistMigrateAndFailClosed() throws {
    // Metadata invariants across all supported themes.
    #expect(SmartBreakOverlayTheme.allCases.count == 4)
    for theme in SmartBreakOverlayTheme.allCases {
      #expect(!theme.displayName.isEmpty)
      #expect(!theme.subtitle.isEmpty)
      #expect(theme.previewTime.isFinite && theme.previewTime > 0)
    }

    // Round-trip all themes and ambientAnimationEnabled toggle.
    try withDefaults { defaults in
      let store = SmartBreakPreferencesStore(preferences: defaults)
      for theme in SmartBreakOverlayTheme.allCases {
        var next = store.values
        next.overlayTheme = theme
        next.ambientAnimationEnabled = (theme != .zenRipples)
        try store.save(next)
        let reloaded = SmartBreakPreferencesStore(preferences: defaults)
        #expect(!reloaded.requiresRecovery)
        #expect(reloaded.values.overlayTheme == theme)
        #expect(reloaded.values.ambientAnimationEnabled == (theme != .zenRipples))
      }
    }

    // Legacy v2 payload omitting overlayTheme / ambientAnimationEnabled migrates cleanly without writing.
    try withDefaults { defaults in
      let legacyV2 = Data(
        #"{"schemaVersion":1,"settings":{"enabled":true,"workIntervalMinutes":50,"breakDurationMinutes":3,"forceBreakMode":true,"allowEarlyFinish":false,"v2DefaultsApplied":true}}"#
          .utf8)
      defaults.set(legacyV2, forKey: SmartBreakPreferencesStore.storageKey)
      let store = SmartBreakPreferencesStore(preferences: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.values.overlayTheme == .breathingHalo)
      #expect(store.values.ambientAnimationEnabled)
      #expect(defaults.data(forKey: SmartBreakPreferencesStore.storageKey) == legacyV2)
    }

    // Unknown overlayTheme raw value, explicit JSON null, or wrong JSON type must fail closed without touching bytes.
    for invalid in [
      Data(#"{"schemaVersion":1,"settings":{"enabled":true,"overlayTheme":"unknownFutureTheme","v2DefaultsApplied":true}}"#.utf8),
      Data(#"{"schemaVersion":1,"settings":{"enabled":true,"overlayTheme":null,"v2DefaultsApplied":true}}"#.utf8),
      Data(#"{"schemaVersion":1,"settings":{"enabled":true,"ambientAnimationEnabled":null,"v2DefaultsApplied":true}}"#.utf8),
      Data(#"{"schemaVersion":1,"settings":{"enabled":true,"ambientAnimationEnabled":"yes","v2DefaultsApplied":true}}"#.utf8),
      Data(#"{"schemaVersion":1,"settings":{"enabled":true,"overlayTheme":42,"v2DefaultsApplied":true}}"#.utf8),
    ] {
      try withDefaults { defaults in
        defaults.set(invalid, forKey: SmartBreakPreferencesStore.storageKey)
        let store = SmartBreakPreferencesStore(preferences: defaults)
        #expect(store.requiresRecovery)
        #expect(!store.values.enabled)
        #expect(store.values.overlayTheme == .breathingHalo)
        #expect(store.values.ambientAnimationEnabled)
        #expect(defaults.data(forKey: SmartBreakPreferencesStore.storageKey) == invalid)
      }
    }
  }
}
