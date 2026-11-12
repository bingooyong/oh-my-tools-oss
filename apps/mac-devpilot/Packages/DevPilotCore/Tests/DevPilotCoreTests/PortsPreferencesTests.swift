import Foundation
import Testing

@testable import DevPilotCore

@Suite("Ports strict preferences and recovery")
@MainActor
struct PortsPreferencesTests {
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "devpilot.ports.preferences.tests." + UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    try body(preferences)
  }

  private func envelope(_ mutate: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
    let data = try PortsPreferencesCodec.encode(settings: PortsPreferences(), backup: nil)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    mutate(&object)
    return try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
  }

  private func settings(_ mutate: (inout [String: Any]) -> Void) throws -> Data {
    try envelope { root in
      var fields = root["settings"] as! [String: Any]
      mutate(&fields)
      root["settings"] = fields
    }
  }

  @Test func missingKeyUsesReadOnlyDefaultsWithoutWriting() throws {
    try withDefaults { defaults in
      let store = PortsPreferencesStore(preferences: defaults)
      #expect(store.values == PortsPreferences())
      #expect(store.revision == "missing")
      #expect(!store.requiresRecovery && store.error == nil)
      #expect(!store.currentPolicy().permitsTermination)
      #expect(defaults.object(forKey: PortsPreferencesStore.storageKey) == nil)
      #expect(store.values.auditRetentionPolicy.isValid)
    }
  }

  @Test func validSaveRoundTripsAllFieldsAndLeavesMaintenanceUntouched() throws {
    try withDefaults { defaults in
      defaults.set(true, forKey: "devpilot.autostart.dsh")
      defaults.set("/tmp/synthetic-project", forKey: "devpilot.dsh.workingDirectory")
      defaults.set(1, forKey: "devpilot.maintenance.version")
      let store = PortsPreferencesStore(preferences: defaults)
      var draft = store.values
      draft.enabled = false
      draft.refreshOnOpen = false
      draft.refreshIntervalSeconds = 60
      draft.scanTimeoutSeconds = 10
      draft.showSystemProcesses = false
      draft.showIPv6 = false
      draft.showLoopback = false
      draft.enableTermination = true
      draft.allowForceKill = true
      draft.favorites = [5000, 65535]
      draft.protectedPorts = [3000]
      draft.defaultFilter = .favorites
      draft.showAssociatedFirst = false
      draft.auditRetentionDays = 30
      draft.auditMaximumBytes = 16_777_216
      try store.save(draft)
      let reloaded = PortsPreferencesStore(preferences: defaults)
      #expect(reloaded.values == draft)
      #expect(!reloaded.currentPolicy().permitsForceKill)
      #expect(!reloaded.currentPolicy().permitsTermination)
      #expect(defaults.object(forKey: PortsPreferencesStore.storageKey) is Data)
      #expect(defaults.bool(forKey: "devpilot.autostart.dsh"))
      #expect(defaults.string(forKey: "devpilot.dsh.workingDirectory") == "/tmp/synthetic-project")
      #expect(defaults.integer(forKey: "devpilot.maintenance.version") == 1)
    }
  }

  @Test func corruptAndFutureDataRemainByteExactAndCannotBeSavedOver() throws {
    for original in [
      Data("not JSON".utf8), try envelope { $0["schemaVersion"] = 2 },
      Data(repeating: 42, count: 65_537), Data([0xFF, 0x00, 0xAA]),
    ] {
      try withDefaults { defaults in
        defaults.set(original, forKey: PortsPreferencesStore.storageKey)
        let store = PortsPreferencesStore(preferences: defaults)
        #expect(store.requiresRecovery)
        #expect(store.values == PortsPreferences())
        #expect(!store.currentPolicy().permitsTermination)
        #expect(throws: PortsPreferencesError.recoveryRequired) {
          var draft = store.values
          draft.enableTermination = true
          try store.save(draft)
        }
        store.reload()
        #expect(defaults.data(forKey: PortsPreferencesStore.storageKey) == original)
      }
    }
  }

  @Test func wrongPropertyListTypesArePreservedWithoutImplicitMigration() throws {
    let originals: [Any] = [
      "future settings", 42, true, ["nested": ["value"]], Date(timeIntervalSince1970: 100),
    ]
    for original in originals {
      try withDefaults { defaults in
        defaults.set(original, forKey: PortsPreferencesStore.storageKey)
        let before = try PropertyListSerialization.data(
          fromPropertyList: original, format: .xml, options: 0)
        let store = PortsPreferencesStore(preferences: defaults)
        #expect(store.requiresRecovery)
        let after = try PropertyListSerialization.data(
          fromPropertyList: try #require(defaults.object(forKey: PortsPreferencesStore.storageKey)),
          format: .xml, options: 0)
        #expect(before == after)
      }
    }
  }

  @Test func strictTypesAndBoundsRejectInvalidExecutionSettings() throws {
    let edits: [(inout [String: Any]) -> Void] = [
      { $0["enableTermination"] = 1 }, { $0["allowForceKill"] = "true" },
      { $0["enabled"] = NSNull() }, { $0["refreshIntervalSeconds"] = true },
      { $0["refreshIntervalSeconds"] = 4 }, { $0["refreshIntervalSeconds"] = 61 },
      { $0["refreshIntervalSeconds"] = 10.5 }, { $0["scanTimeoutSeconds"] = 0 },
      { $0["scanTimeoutSeconds"] = 11 }, { $0["auditRetentionDays"] = 31 },
      { $0["auditMaximumBytes"] = 1_048_575 }, { $0["auditMaximumBytes"] = 16_777_217 },
      { $0["favorites"] = [0] }, { $0["favorites"] = [3000, 3000] },
      { $0["favorites"] = [true] }, { $0["favorites"] = [65536] },
      { $0["protectedPorts"] = Array(1...129) }, { $0["defaultFilter"] = "owned" },
      { $0["unknown"] = true }, { $0.removeValue(forKey: "showIPv6") },
    ]
    for edit in edits {
      #expect(throws: PortsPreferencesError.self) {
        try PortsPreferencesCodec.decode(settings(edit))
      }
    }
    #expect(throws: PortsPreferencesError.self) {
      try PortsPreferencesCodec.decode(envelope { $0["schemaVersion"] = true })
    }
    #expect(throws: PortsPreferencesError.self) {
      try PortsPreferencesCodec.decode(envelope { $0["unknown"] = true })
    }
    #expect(throws: PortsPreferencesError.self) {
      try PortsPreferencesCodec.decode(envelope { $0.removeValue(forKey: "recoveryBackup") })
    }
  }

  @Test func duplicateKeysEscapedDuplicatesAndNonIntegerLexemesAreRejected() throws {
    let source = String(decoding: try envelope(), as: UTF8.self)
    for altered in [
      source.replacingOccurrences(
        of: "\"schemaVersion\":1", with: "\"schemaVersion\":1,\"schemaVersion\":1"),
      source.replacingOccurrences(
        of: "\"enabled\":true", with: "\"enabled\":true,\"en\\u0061bled\":false"),
      source.replacingOccurrences(
        of: "\"scanTimeoutSeconds\":3", with: "\"scanTimeoutSeconds\":3.0"),
      source.replacingOccurrences(
        of: "\"scanTimeoutSeconds\":3", with: "\"scanTimeoutSeconds\":3e0"),
    ] {
      #expect(throws: PortsPreferencesError.self) {
        try PortsPreferencesCodec.decode(Data(altered.utf8))
      }
    }
    #expect(throws: PortsPreferencesError.self) {
      try PortsPreferencesCodec.decode(
        Data((String(repeating: "[", count: 20) + "0" + String(repeating: "]", count: 20)).utf8))
    }
  }

  @Test func invalidDraftCannotChangeStorageOrPublishedValues() throws {
    try withDefaults { defaults in
      let store = PortsPreferencesStore(preferences: defaults)
      try store.save(PortsPreferences())
      let original = defaults.data(forKey: PortsPreferencesStore.storageKey)
      var draft = store.values
      draft.enableTermination = true
      draft.favorites = [3000, 3000]
      #expect(throws: PortsPreferencesError.invalidSettings) { try store.save(draft) }
      #expect(!store.values.enableTermination)
      #expect(defaults.data(forKey: PortsPreferencesStore.storageKey) == original)
    }
  }

  @Test func staleWriterRejectsAndReloadsExternalChange() throws {
    try withDefaults { defaults in
      let first = PortsPreferencesStore(preferences: defaults)
      let second = PortsPreferencesStore(preferences: defaults)
      var newer = second.values
      newer.favorites = [5000]
      try second.save(newer)
      var stale = first.values
      stale.enableTermination = true
      #expect(throws: PortsPreferencesError.conflict) { try first.save(stale) }
      #expect(first.values == newer)
      #expect(first.revision == second.revision)
      #expect(PortsPreferencesStore(preferences: defaults).values == newer)
    }
  }

  @Test func freshPolicyRevokesConsentWhenStorageChangesOrCorrupts() throws {
    try withDefaults { defaults in
      let store = PortsPreferencesStore(preferences: defaults)
      var draft = store.values
      draft.enableTermination = true
      try store.save(draft)
      let enabled = store.currentPolicy()
      #expect(enabled.permitsTermination)
      defaults.set(Data("bad".utf8), forKey: PortsPreferencesStore.storageKey)
      let invalid = store.currentPolicy()
      #expect(!invalid.isValid && !invalid.permitsTermination && !invalid.permitsForceKill)
      #expect(enabled.revision != invalid.revision)
    }
  }

  @Test func recoveryRevisionDetectsFractionalDateChanges() throws {
    let original = Date(timeIntervalSince1970: 1_000.125)
    let changed = Date(timeIntervalSince1970: 1_000.875)
    for nested in [false, true] {
      try withDefaults { defaults in
        let initial: Any =
          nested ? ["date": original, "unchanged": ["value"]] as [String: Any] : original
        let newer: Any =
          nested ? ["date": changed, "unchanged": ["value"]] as [String: Any] : changed
        defaults.set(initial, forKey: PortsPreferencesStore.storageKey)
        let store = PortsPreferencesStore(preferences: defaults)
        let initialRevision = store.revision
        for _ in 0..<4 {
          #expect(store.currentPolicy().revision == initialRevision)
        }
        let confirmation = store.prepareReset()
        defaults.set(newer, forKey: PortsPreferencesStore.storageKey)
        #expect(throws: PortsPreferencesError.conflict) {
          try store.resetToDefaults(confirming: confirmation)
        }
        #expect(store.revision != initialRevision)
        if nested {
          let retained = defaults.dictionary(forKey: PortsPreferencesStore.storageKey)
          #expect(retained?["date"] as? Date == changed)
        } else {
          #expect(defaults.object(forKey: PortsPreferencesStore.storageKey) as? Date == changed)
        }
      }
    }
  }

  @Test func resetEmbedsCompleteOriginalPropertyListAndPreservesBackupOnSave() throws {
    let originals: [Any] = [
      Data([0, 255, 42]), "future value", true, 42,
      ["version": 9, "data": Data([0xAB]), "nested": ["one", "two"]] as [String: Any],
      Date(timeIntervalSince1970: 1234),
    ]
    for original in originals {
      try withDefaults { defaults in
        defaults.set(original, forKey: PortsPreferencesStore.storageKey)
        let store = PortsPreferencesStore(preferences: defaults)
        try store.resetToDefaults(confirming: store.prepareReset())
        #expect(store.values == PortsPreferences() && !store.requiresRecovery)
        #expect(store.hasRecoveryBackup)
        let firstData = try #require(defaults.data(forKey: PortsPreferencesStore.storageKey))
        let decoded = try PortsPreferencesCodec.decode(firstData)
        let backup = try #require(decoded.backup)
        let restored = try PropertyListSerialization.propertyList(
          from: try #require(Data(base64Encoded: backup.originalValueBase64)), options: [],
          format: nil)
        #expect(
          try PropertyListSerialization.data(fromPropertyList: restored, format: .xml, options: 0)
            == PropertyListSerialization.data(fromPropertyList: original, format: .xml, options: 0))
        var updated = store.values
        updated.favorites = [4000]
        try store.save(updated)
        #expect(
          try PortsPreferencesCodec.decode(
            #require(defaults.data(forKey: PortsPreferencesStore.storageKey))
          ).backup == backup)
      }
    }
  }

  @Test func repeatedResetBacksUpTheWholePriorEnvelopeIncludingOldBackup() throws {
    try withDefaults { defaults in
      defaults.set("original", forKey: PortsPreferencesStore.storageKey)
      let store = PortsPreferencesStore(preferences: defaults)
      try store.resetToDefaults(confirming: store.prepareReset())
      let first = try #require(defaults.data(forKey: PortsPreferencesStore.storageKey))
      try store.resetToDefaults(confirming: store.prepareReset())
      let second = try PortsPreferencesCodec.decode(
        #require(defaults.data(forKey: PortsPreferencesStore.storageKey)))
      let backup = try #require(second.backup)
      let original = try PropertyListSerialization.propertyList(
        from: try #require(Data(base64Encoded: backup.originalValueBase64)), options: [],
        format: nil)
      #expect(original as? Data == first)
    }
  }

  @Test func oversizedRecoveryFailsWithoutRemovingOriginal() throws {
    try withDefaults { defaults in
      let original = Data(repeating: 65, count: 50_000)
      defaults.set(original, forKey: PortsPreferencesStore.storageKey)
      let store = PortsPreferencesStore(preferences: defaults)
      #expect(throws: PortsPreferencesError.oversized) {
        try store.resetToDefaults(confirming: store.prepareReset())
      }
      #expect(store.requiresRecovery)
      #expect(defaults.data(forKey: PortsPreferencesStore.storageKey) == original)
    }
  }

  @Test func resetProofIsOneUseExpiresAndRejectsExternalChanges() throws {
    try withDefaults { defaults in
      var now = Date(timeIntervalSince1970: 1000)
      let store = PortsPreferencesStore(preferences: defaults, now: { now })
      let expired = store.prepareReset()
      now = now.addingTimeInterval(31)
      #expect(throws: PortsPreferencesError.invalidConfirmation) {
        try store.resetToDefaults(confirming: expired)
      }
      let used = store.prepareReset()
      try store.resetToDefaults(confirming: used)
      #expect(!store.hasRecoveryBackup)
      #expect(throws: PortsPreferencesError.invalidConfirmation) {
        try store.resetToDefaults(confirming: used)
      }
      let stale = store.prepareReset()
      defaults.set("changed", forKey: PortsPreferencesStore.storageKey)
      #expect(throws: PortsPreferencesError.conflict) {
        try store.resetToDefaults(confirming: stale)
      }
      #expect(defaults.string(forKey: PortsPreferencesStore.storageKey) == "changed")
    }
  }

  @Test func malformedRecoveryMetadataIsNotAcceptedAsValidSettings() throws {
    for backup in [
      [
        "sourceKey": "other", "capturedAtUTC": "2026-11-10T00:00:00Z",
        "encoding": "binary-plist-base64", "originalValueBase64": "",
      ],
      [
        "sourceKey": PortsPreferencesStore.storageKey, "capturedAtUTC": "invalid",
        "encoding": "binary-plist-base64", "originalValueBase64": "AAAA",
      ],
    ] {
      #expect(throws: PortsPreferencesError.self) {
        try PortsPreferencesCodec.decode(envelope { $0["recoveryBackup"] = backup })
      }
    }
  }

  @Test func favoriteEditsAreBoundedDeduplicatedAndDoNotEnableActions() throws {
    try withDefaults { defaults in
      let store = PortsPreferencesStore(preferences: defaults)
      try store.setFavorite(5000, enabled: true)
      try store.setFavorite(5000, enabled: true)
      try store.setFavorite(3000, enabled: true)
      #expect(store.values.favorites == [3000, 5000])
      #expect(!store.currentPolicy().permitsTermination)
      try store.setFavorite(5000, enabled: false)
      #expect(store.values.favorites == [3000])
      #expect(throws: PortsPreferencesError.invalidSettings) {
        try store.setFavorite(0, enabled: true)
      }
      #expect(store.values.favorites == [3000])
      var full = store.values
      full.favorites = Array(1...128)
      try store.save(full)
      #expect(throws: PortsPreferencesError.invalidSettings) {
        try store.setFavorite(129, enabled: true)
      }
    }
  }
}
