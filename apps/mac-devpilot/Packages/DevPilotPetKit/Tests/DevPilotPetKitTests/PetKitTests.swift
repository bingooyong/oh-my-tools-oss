import AppKit
import Darwin
import Foundation
import Testing

@testable import DevPilotPetCore
@testable import DevPilotPetUI

private func makeTempDirectory(_ prefix: String = "devpilot-petkit-test") throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

/// Inserts a valid-CRC `tEXt` chunk right before `IEND` into a valid PNG for sanitization tests.
private func injectPNGTextChunk(into png: Data, keyword: String, text: String) -> Data {
  let iendLength = 12
  precondition(png.count > iendLength)
  let prefix = png.prefix(png.count - iendLength)
  let iend = png.suffix(iendLength)

  var payload = Data(keyword.utf8)
  payload.append(0)
  payload.append(contentsOf: text.utf8)
  let typeBytes = Data("tEXt".utf8)

  var lengthBE = UInt32(payload.count).bigEndian
  var chunk = Data(bytes: &lengthBE, count: 4)
  chunk.append(typeBytes)
  chunk.append(payload)

  var crcInput = Data()
  crcInput.append(typeBytes)
  crcInput.append(payload)
  var crcBE = crc32(crcInput).bigEndian
  chunk.append(Data(bytes: &crcBE, count: 4))

  var result = Data(prefix)
  result.append(chunk)
  result.append(iend)
  return result
}

private func crc32(_ data: Data) -> UInt32 {
  var crc: UInt32 = 0xFFFF_FFFF
  for byte in data {
    crc ^= UInt32(byte)
    for _ in 0..<8 {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
    }
  }
  return crc ^ 0xFFFF_FFFF
}

@Suite("DevPilotPetKit Core & Security")
struct PetKitCoreTests {
  @Test func builtInPacksLoadAllFourOriginalCharacters() {
    let packs = BuiltInPetPacks.load()
    #expect(packs.count == 4)
    #expect(
      packs.map(\.id) == [
        "devpilot.pip.aloha",
        "devpilot.pip.hoodie",
        "devpilot.pip.astro",
        "devpilot.nyan.bit",
      ])
    for pack in packs {
      #expect(pack.isBuiltIn)
      #expect(pack.manifest.sourceSize == PetSize(width: 32, height: 32))
      #expect(pack.manifest.spritesheet.columns == 4)
      #expect(pack.manifest.spritesheet.rows == 9)
      #expect(FileManager.default.fileExists(atPath: pack.spritesheetURL.path))
      #expect(FileManager.default.fileExists(atPath: pack.previewURL.path))
      for phase in [
        PetPhase.idle, .working, .needsApproval, .errorUnhealthy,
        .secretBlocked, .breakWarning, .celebrating, .sleeping,
      ] {
        #expect(!pack.animation(for: phase).frames.isEmpty)
      }
    }
  }

  @Test func openFormat8x9CompatFixtureValidatesAndMapsAliases() throws {
    let fixtureURL = try #require(
      Bundle.module.resourceURL?.appendingPathComponent("Fixtures/compat-8x9.petpack"))
    let pack = try PetPackValidator.validate(directory: fixtureURL, stripAncillaryChunks: false)
    #expect(pack.id == "devpilot.compat.8x9")
    #expect(pack.manifest.sourceSize == PetSize(width: 8, height: 9))
    #expect(pack.animation(for: .working).frames == [4, 5, 6, 7])
    #expect(pack.animation(for: .needsApproval).frames == [8, 9, 10, 11])
    #expect(pack.animation(for: .errorUnhealthy).frames == [12, 13])
    #expect(pack.animation(for: .celebrating).frames == [16, 17])
    // secretBlocked falls back to errorUnhealthy when absent in third-party 8x9 packs.
    #expect(pack.animation(for: .secretBlocked).frames == [12, 13])
  }

  @Test func atlasFrameMapsTopRowToCoreAnimationTop() {
    let topLeft = PetSpriteAtlasFrame(column: 0, row: 0, columns: 4, rows: 8)
    #expect(topLeft.contentsRect == CGRect(x: 0.0, y: 0.875, width: 0.25, height: 0.125))
    let bottomRight = PetSpriteAtlasFrame(column: 3, row: 7, columns: 4, rows: 8)
    #expect(bottomRight.contentsRect == CGRect(x: 0.75, y: 0.0, width: 0.25, height: 0.125))
  }

  @Test func bubbleCatalogEnforcesSafeTemplatesAndSanitization() {
    let approval = PetBubbleCatalog.needsApproval(count: 2)
    #expect(!approval.text.contains("点击批准"))
    #expect(!approval.text.contains("点击执行"))
    #expect(approval.text.contains("请在面板核验"))

    let secret = PetBubbleCatalog.secretBlocked(ruleID: "github-token", count: 3)
    #expect(secret.text.contains("GitHub Token"))
    #expect(secret.text.contains("3"))

    let unknownSecret = PetBubbleCatalog.secretBlocked(ruleID: "ghp_RAW_SECRET_LEAK", count: 1)
    #expect(!unknownSecret.text.contains("ghp_"))
    #expect(unknownSecret.text.contains("敏感凭据"))

    let sanitized = PetBubbleCatalog.sanitizeDisplayLabel("\u{1B}[31mPip\u{202E}Bot\u{0007}\u{2066}OK")
    #expect(sanitized == "PipBotOK")
    let clamped = PetBubbleCatalog.sanitizeDisplayLabel(String(repeating: "a", count: 90))
    #expect(clamped.count == 60)
  }

  @Test func preferencesPreserveCorruptAndUnsupportedBytesFailClosed() throws {
    let suite = "DevPilotPetKitTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    // Default absent -> disabled.
    let store = PetPreferencesStore(defaults: defaults)
    #expect(store.preferences.enabled == false)
    #expect(store.storageStatus == .absent)

    // Round-trip save.
    var updated = store.preferences
    updated.enabled = true
    updated.scale = 4
    updated.miniEdgePeek = true
    try store.save(updated)
    let reloaded = PetPreferencesStore(defaults: defaults)
    #expect(reloaded.storageStatus == .loaded)
    #expect(reloaded.preferences.enabled == true)
    #expect(reloaded.preferences.scale == 4)
    #expect(reloaded.preferences.miniEdgePeek == true)

    // Corrupt bytes preserved untouched & fail-closed.
    let corruptBytes = Data("{not-valid-json".utf8)
    defaults.set(corruptBytes, forKey: PetPreferencesStore.defaultKey)
    let corruptStore = PetPreferencesStore(defaults: defaults)
    #expect(corruptStore.storageStatus == .corrupt)
    #expect(corruptStore.preferences.enabled == false)
    #expect(throws: PetPreferencesError.corruptStorageRequiresExplicitReset) {
      try corruptStore.save(PetPreferences(enabled: true))
    }
    #expect(defaults.data(forKey: PetPreferencesStore.defaultKey) == corruptBytes)

    // Unsupported future schema version preserved untouched.
    let futureBytes = Data(#"{"schemaVersion":99,"enabled":true}"#.utf8)
    defaults.set(futureBytes, forKey: PetPreferencesStore.defaultKey)
    let futureStore = PetPreferencesStore(defaults: defaults)
    #expect(futureStore.storageStatus == .unsupportedVersion)
    #expect(futureStore.preferences.enabled == false)
    #expect(defaults.data(forKey: PetPreferencesStore.defaultKey) == futureBytes)

    // Explicit reset clears storage.
    futureStore.reset()
    #expect(futureStore.storageStatus == .absent)
    #expect(defaults.object(forKey: PetPreferencesStore.defaultKey) == nil)
  }

  @Test func reducerEnforcesPriorityHysteresisDedupSleepAndClockSafety() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let prefs = PetPreferences(enabled: true)
    var state = PetState(phase: .idle, now: t0)

    // Working signal below 0.5s debounce stays idle.
    state = PetReducer.reduce(
      state: state,
      signal: .serviceHealth(unhealthyCount: 0, startingCount: 1, pendingConfirmationCount: 0),
      at: t0.addingTimeInterval(0.2),
      preferences: prefs
    )
    #expect(state.phase == .idle)

    // After 0.5s continuous working signal -> promotes to working (6 fps).
    state = PetReducer.reduce(
      state: state,
      signal: .tick(now: t0.addingTimeInterval(0.8)),
      at: t0.addingTimeInterval(0.8),
      preferences: prefs
    )
    #expect(state.phase == .working)
    #expect(state.targetFPS == 6)

    // Duplicate identical tick does not bump revision.
    let revBefore = state.revision
    state = PetReducer.reduce(
      state: state,
      signal: .tick(now: t0.addingTimeInterval(1.0)),
      at: t0.addingTimeInterval(1.0),
      preferences: prefs
    )
    #expect(state.revision == revBefore)

    // Stopping working before 1.5s min dwell keeps working until dwell elapses.
    state = PetReducer.reduce(
      state: state,
      signal: .serviceHealth(unhealthyCount: 0, startingCount: 0, pendingConfirmationCount: 0),
      at: t0.addingTimeInterval(1.2),
      preferences: prefs
    )
    #expect(state.phase == .working)
    state = PetReducer.reduce(
      state: state,
      signal: .tick(now: t0.addingTimeInterval(2.5)),
      at: t0.addingTimeInterval(2.5),
      preferences: prefs
    )
    #expect(state.phase == .idle)
    #expect(state.targetFPS == 2)

    // Reduced motion forces 0 fps even in idle.
    let reducedPrefs = PetPreferences(enabled: true, reducedMotion: true)
    let reducedIdle = PetReducer.reduce(
      state: state,
      signal: .tick(now: t0.addingTimeInterval(2.6)),
      at: t0.addingTimeInterval(2.6),
      preferences: reducedPrefs
    )
    #expect(reducedIdle.phase == .idle)
    #expect(reducedIdle.targetFPS == 0)

    // Secret blocked dedupes within 60s window & never leaks raw strings.
    state = PetReducer.reduce(
      state: state,
      signal: .secretBlocked(ruleID: "github-token"),
      at: t0.addingTimeInterval(10),
      preferences: prefs
    )
    #expect(state.phase == .secretBlocked)
    #expect(state.blockedCountInWindow == 1)
    state = PetReducer.reduce(
      state: state,
      signal: .secretBlocked(ruleID: "openai-key"),
      at: t0.addingTimeInterval(20),
      preferences: prefs
    )
    #expect(state.blockedCountInWindow == 2)
    #expect(state.bubble?.content.text.contains("2 次") == true)

    // Higher-priority needsApproval immediately overrides secretBlocked (0ms) without approval verbs.
    state = PetReducer.reduce(
      state: state,
      signal: .serviceHealth(unhealthyCount: 1, startingCount: 0, pendingConfirmationCount: 1),
      at: t0.addingTimeInterval(21),
      preferences: prefs
    )
    #expect(state.phase == .needsApproval)
    #expect(state.badgeCount == 2) // 1 approval + 1 error preserved in badge

    // SmartBreak active immediately sleeps & hides panel at 0 fps.
    state = PetReducer.reduce(
      state: state,
      signal: .breakState(phase: .active),
      at: t0.addingTimeInterval(22),
      preferences: prefs
    )
    #expect(state.phase == .sleeping)
    #expect(state.sleepReason == .smartBreak)
    #expect(state.shouldHidePanel == true)
    #expect(state.targetFPS == 0)

    // Clear break & approvals -> returns to idle -> sleeps after 300s inactivity.
    state = PetReducer.reduce(
      state: state,
      signal: .breakState(phase: .idle),
      at: t0.addingTimeInterval(30),
      preferences: prefs
    )
    state = PetReducer.reduce(
      state: state,
      signal: .serviceHealth(unhealthyCount: 0, startingCount: 0, pendingConfirmationCount: 0),
      at: t0.addingTimeInterval(40),
      preferences: prefs
    )
    #expect(state.phase == .idle)
    state = PetReducer.reduce(
      state: state,
      signal: .tick(now: t0.addingTimeInterval(400)),
      at: t0.addingTimeInterval(400),
      preferences: prefs
    )
    #expect(state.phase == .sleeping)
    #expect(state.sleepReason == .inactivity)
    #expect(state.targetFPS == 0)

    // Backwards clock jump does not wedge deadlines.
    state = PetReducer.reduce(
      state: state,
      signal: .userInteraction(kind: .wake),
      at: t0.addingTimeInterval(10),
      preferences: prefs
    )
    #expect(state.phase == .idle)
  }

  @Test func reducerDrivesPhasesFromRadarSnapshot() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let prefs = PetPreferences(enabled: true)
    var state = PetState(phase: .idle, now: t0)

    let waitingRadar = PetRadarSnapshot(
      updatedAtUnix: t0.timeIntervalSince1970,
      ttlSeconds: 120,
      agents: [PetRadarAgent(id: "t1", kind: "codex", state: .waitingOnHuman)]
    )
    state = PetReducer.reduce(state: state, signal: .radarUpdated(waitingRadar), at: t0, preferences: prefs)
    #expect(state.phase == .needsApproval)
    #expect(state.navigationTarget == .externalAgent)

    let doneRadar = PetRadarSnapshot(
      updatedAtUnix: t0.timeIntervalSince1970 + 10,
      ttlSeconds: 120,
      agents: [PetRadarAgent(id: "t1", kind: "codex", state: .succeeded)]
    )
    state = PetReducer.reduce(
      state: state, signal: .radarUpdated(doneRadar), at: t0.addingTimeInterval(10), preferences: prefs)
    #expect(state.phase == .celebrating)

    // After 2.5s celebration finishes -> idle.
    state = PetReducer.reduce(
      state: state, signal: .tick(now: t0.addingTimeInterval(13)), at: t0.addingTimeInterval(13), preferences: prefs)
    #expect(state.phase == .idle)
  }

  @Test func packImporterStripsTextChunksAndRejectsMaliciousInputs() throws {
    let temp = try makeTempDirectory("pet-import")
    defer { try? FileManager.default.removeItem(at: temp) }

    let builtIn = try #require(BuiltInPetPacks.load().first)
    let sourceDir = temp.appendingPathComponent("custom.petpack", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

    var manifest = builtIn.manifest
    manifest.id = "custom.pip.clean"
    manifest.displayName = "Custom\u{202E}Pip"
    try JSONEncoder().encode(manifest).write(to: sourceDir.appendingPathComponent("pet.json"))

    // Inject a tEXt chunk carrying secret-looking text into sprites.png.
    let rawPNG = try Data(contentsOf: builtIn.spritesheetURL)
    let taintedPNG = injectPNGTextChunk(into: rawPNG, keyword: "Comment", text: "secret=SHOULD_BE_STRIPPED")
    try taintedPNG.write(to: sourceDir.appendingPathComponent("sprites.png"))

    // Strict mode without stripping must reject tainted PNG.
    #expect(throws: PetPackValidationError.malformedPNG) {
      try PetPackValidator.validate(directory: sourceDir, stripAncillaryChunks: false)
    }

    // Importer strips tEXt chunks and installs atomically under petsDir.
    let petsDir = temp.appendingPathComponent("Pets", isDirectory: true)
    let importer = PetPackImporter(petsDirectory: petsDir)
    let imported = try importer.importPack(from: sourceDir)
    #expect(imported.id == "custom.pip.clean")
    #expect(imported.displayName == "CustomPip")
    let installedBytes = try Data(contentsOf: imported.spritesheetURL)
    #expect(!String(decoding: installedBytes, as: UTF8.self).contains("SHOULD_BE_STRIPPED"))
    #expect(importer.listImportedPacks().map(\.id) == ["custom.pip.clean"])

    // Reject script file inside pack.
    let badScriptDir = temp.appendingPathComponent("bad-script.petpack", isDirectory: true)
    try FileManager.default.copyItem(at: sourceDir, to: badScriptDir)
    try Data("#!/bin/sh\necho hi".utf8).write(to: badScriptDir.appendingPathComponent("run.sh"))
    #expect(throws: PetPackValidationError.invalidFile("run.sh")) {
      try importer.importPack(from: badScriptDir)
    }

    // Reject symlink inside pack.
    let badLinkDir = temp.appendingPathComponent("bad-link.petpack", isDirectory: true)
    try FileManager.default.createDirectory(at: badLinkDir, withIntermediateDirectories: true)
    try JSONEncoder().encode(manifest).write(to: badLinkDir.appendingPathComponent("pet.json"))
    try FileManager.default.createSymbolicLink(
      at: badLinkDir.appendingPathComponent("sprites.png"),
      withDestinationURL: builtIn.spritesheetURL
    )
    #expect(throws: PetPackValidationError.symlink) {
      try importer.importPack(from: badLinkDir)
    }

    // Removal works cleanly.
    try importer.removeImportedPack(id: "custom.pip.clean")
    #expect(importer.listImportedPacks().isEmpty)
  }

  @Test func radarSnapshotFailsClosedOnExpiryOversizeAndSymlinks() throws {
    let temp = try makeTempDirectory("pet-radar")
    defer { try? FileManager.default.removeItem(at: temp) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    let valid = PetRadarSnapshot(
      updatedAtUnix: now.timeIntervalSince1970 - 5,
      ttlSeconds: 60,
      agents: [PetRadarAgent(id: "task_1", kind: "claude", state: .working)]
    )
    let fileURL = temp.appendingPathComponent("radar.v1.json")
    try JSONEncoder().encode(valid).write(to: fileURL)
    #expect(PetRadarSnapshot.loadValidated(from: fileURL, now: now)?.totals.working == 1)

    // Expired snapshot returns nil.
    #expect(
      PetRadarSnapshot.loadValidated(from: fileURL, now: now.addingTimeInterval(120)) == nil)

    // Symlink returns nil.
    let linkURL = temp.appendingPathComponent("link.json")
    try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: fileURL)
    #expect(PetRadarSnapshot.loadValidated(from: linkURL, now: now) == nil)

    // Bad agent ID returns nil.
    let bad = Data(
      #"{"schemaVersion":1,"updatedAtUnix":1800000000,"ttlSeconds":60,"agents":[{"id":"../etc","kind":"codex","state":"working"}],"totals":{"working":1,"waitingOnHuman":0,"succeeded":0,"failed":0}}"#
        .utf8)
    #expect(PetRadarSnapshot.decodeValidated(data: bad, now: now) == nil)
  }

  @MainActor
  @Test func stageCoordinatorHonorsZeroCostDisabledAndActiveLifecycle() throws {
    let suite = "DevPilotPetKitUI.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let temp = try makeTempDirectory("pet-stage")
    defer { try? FileManager.default.removeItem(at: temp) }

    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var clockNow = t0
    let store = PetPreferencesStore(defaults: defaults)
    let repo = PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: [])
    let importer = PetPackImporter(petsDirectory: temp.appendingPathComponent("Pets"))
    let coordinator = PetStageCoordinator(
      store: store,
      repository: repo,
      importer: importer,
      radarDirectory: temp.appendingPathComponent("AgentStatus"),
      clock: { clockNow }
    )

    // Disabled default: 0 panels, 0 animation tasks, 0 radar watchers.
    #expect(!coordinator.isPanelCreated)
    #expect(!coordinator.isAnimationTaskRunning)
    #expect(!coordinator.isRadarWatcherRunning)

    // Enable -> panel created with exact non-activating flags, spritesheet loaded, 2 fps idle breathing.
    var prefs = coordinator.preferences
    prefs.enabled = true
    coordinator.setPreferences(prefs)
    #expect(coordinator.isPanelCreated)
    #expect(coordinator.isRadarWatcherRunning)
    #expect(coordinator.isAnimationTaskRunning)
    #expect(coordinator.state.targetFPS == 2)
    // Reduced motion stops the idle animation task cleanly.
    prefs.reducedMotion = true
    coordinator.setPreferences(prefs)
    #expect(!coordinator.isAnimationTaskRunning)
    prefs.reducedMotion = false
    coordinator.setPreferences(prefs)
    #expect(coordinator.isAnimationTaskRunning)
    if let panel = coordinator.panelController {
      #expect(panel.styleMask.contains(.borderless))
      #expect(panel.styleMask.contains(.nonactivatingPanel))
      #expect(panel.level == .floating)
      #expect(panel.animationBehavior == .none)
      #expect(panel.isOpaque == false)
      #expect(panel.stageView.spriteLayer.magnificationFilter == .nearest)
      #expect(panel.stageView.spriteLayer.hasLoadedImage)
    }

    // Active working signal past 0.5s debounce starts exactly one animation task.
    coordinator.send(.serviceHealth(unhealthyCount: 0, startingCount: 1, pendingConfirmationCount: 0), at: t0)
    clockNow = t0.addingTimeInterval(0.6)
    coordinator.send(.tick(now: clockNow), at: clockNow)
    #expect(coordinator.state.phase == .working)
    #expect(coordinator.isAnimationTaskRunning)

    // Break active hides panel and stops animation task.
    clockNow = t0.addingTimeInterval(1.0)
    coordinator.send(.breakState(phase: .active), at: clockNow)
    #expect(coordinator.state.shouldHidePanel)
    #expect(!coordinator.isAnimationTaskRunning)

    // Shutdown synchronously removes panel, watcher, and task.
    coordinator.shutdown()
    #expect(!coordinator.isPanelCreated)
    #expect(!coordinator.isAnimationTaskRunning)
    #expect(!coordinator.isRadarWatcherRunning)
  }

  @Test func criticRegressionsPNGCRCMuteLatchOSCAndTotals() throws {
    // PET-001: reject corrupted CRC, missing IDAT, and unknown critical chunks.
    let builtIn = try #require(BuiltInPetPacks.load().first)
    var badCRC = try Data(contentsOf: builtIn.spritesheetURL)
    badCRC[badCRC.count - 1] ^= 0xFF
    #expect(throws: PetPackValidationError.malformedPNG) {
      _ = try PetPackValidator.inspectPNG(badCRC)
    }

    // Synthetic signature + IHDR + unknown critical ABCD + IEND (no IDAT).
    var noIDAT = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    func appendChunk(_ type: String, _ payload: [UInt8]) {
      var len = UInt32(payload.count).bigEndian
      noIDAT.append(Data(bytes: &len, count: 4))
      let tBytes = Array(type.utf8)
      var crcBuf = Data(tBytes)
      crcBuf.append(contentsOf: payload)
      noIDAT.append(contentsOf: tBytes)
      noIDAT.append(contentsOf: payload)
      var c = crc32(crcBuf).bigEndian
      noIDAT.append(Data(bytes: &c, count: 4))
    }
    appendChunk("IHDR", [0, 0, 0, 8, 0, 0, 0, 8, 8, 6, 0, 0, 0])
    appendChunk("ABCD", [1, 2, 3])
    appendChunk("IEND", [])
    #expect(throws: PetPackValidationError.malformedPNG) {
      _ = try PetPackValidator.inspectPNG(noIDAT)
    }

    // PET-005: preferences.muted is single source of truth (no sticky OR-latch).
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var s = PetState(phase: .idle, now: t0, isMuted: true)
    s = PetReducer.reduce(
      state: s, signal: .tick(now: t0.addingTimeInterval(1)), at: t0.addingTimeInterval(1),
      preferences: PetPreferences(enabled: true, muted: false))
    #expect(s.isMuted == false)

    // PET-008: OSC escape sequences and zero-width format characters are stripped.
    let oscInput = "\u{1B}]0;EvilTitle\u{07}Pip\u{200B}\u{2060}\u{FEFF}Clean"
    #expect(PetBubbleCatalog.sanitizeDisplayLabel(oscInput) == "PipClean")

    // PET-009: negative or oversized totals are rejected fail-closed.
    let negTotals = Data(
      #"{"schemaVersion":1,"updatedAtUnix":1800000000,"ttlSeconds":60,"agents":[],"totals":{"working":-1,"waitingOnHuman":0,"succeeded":0,"failed":0}}"#
        .utf8)
    #expect(PetRadarSnapshot.decodeValidated(data: negTotals, now: t0) == nil)
    let hugeTotals = Data(
      #"{"schemaVersion":1,"updatedAtUnix":1800000000,"ttlSeconds":60,"agents":[],"totals":{"working":5000,"waitingOnHuman":0,"succeeded":0,"failed":0}}"#
        .utf8)
    #expect(PetRadarSnapshot.decodeValidated(data: hugeTotals, now: t0) == nil)
  }

  @Test @MainActor func badgeBubbleConsistencyAndMiniEdgePeekSupersetInvariant() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let prefs = PetPreferences(enabled: true)

    // Single port conflict (no unhealthy service) -> badge 1, port conflict bubble, .ports target.
    var s = PetState(phase: .idle, now: t0)
    s = PetReducer.reduce(
      state: s,
      signal: .portStatus(conflictCount: 1, pendingConfirmationCount: 0),
      at: t0.addingTimeInterval(1),
      preferences: prefs)
    s = PetReducer.reduce(
      state: s,
      signal: .userInteraction(kind: .hovered(true)),
      at: t0.addingTimeInterval(2),
      preferences: prefs)
    #expect(s.phase == .errorUnhealthy)
    #expect(s.badgeCount == 1)
    #expect(s.navigationTarget == .ports)
    #expect(s.bubble?.content.text == "发现 1 个端口占用冲突")

    // Combined 1 unhealthy service + 1 port conflict -> badge 2 AND bubble reports total 2.
    s = PetReducer.reduce(
      state: s,
      signal: .serviceHealth(unhealthyCount: 1, startingCount: 0, pendingConfirmationCount: 0),
      at: t0.addingTimeInterval(3),
      preferences: prefs)
    #expect(s.phase == .errorUnhealthy)
    #expect(s.badgeCount == 2)
    #expect(s.bubble?.content.tag == "多项异常")
    #expect(s.bubble?.content.text == "共 2 项异常（1 个服务异常 · 1 个端口冲突）")

    // Approval + error together -> badge 3 AND bubble accounts for both counts.
    s = PetReducer.reduce(
      state: s,
      signal: .serviceHealth(unhealthyCount: 1, startingCount: 0, pendingConfirmationCount: 1),
      at: t0.addingTimeInterval(4),
      preferences: prefs)
    #expect(s.phase == .needsApproval)
    #expect(s.badgeCount == 3)
    #expect(s.bubble?.content.text == "有 1 项待确认 · 2 项异常（请在面板核验）")

    // Leaving hover on a non-idle phase (e.g. .errorUnhealthy) MUST clear hover-created bubble.
    var hoverState = PetState(phase: .idle, now: t0)
    hoverState = PetReducer.reduce(
      state: hoverState,
      signal: .serviceHealth(unhealthyCount: 1, startingCount: 0, pendingConfirmationCount: 0),
      at: t0.addingTimeInterval(1),
      preferences: prefs)
    #expect(hoverState.bubble == nil)
    hoverState = PetReducer.reduce(
      state: hoverState,
      signal: .userInteraction(kind: .hovered(true)),
      at: t0.addingTimeInterval(2),
      preferences: prefs)
    #expect(hoverState.bubble != nil)
    hoverState = PetReducer.reduce(
      state: hoverState,
      signal: .userInteraction(kind: .hovered(false)),
      at: t0.addingTimeInterval(3),
      preferences: prefs)
    #expect(hoverState.phase == .errorUnhealthy)
    #expect(hoverState.bubble == nil)

    // Mini edge-peek collapsed state MUST suppress even timed auto-show bubbles until hovered.
    let panel = PetPanelController()
    let miniPrefs = PetPreferences(enabled: true, anchorCorner: .bottomRight, miniEdgePeek: true)
    var warnState = PetState(phase: .idle, now: t0)
    warnState = PetReducer.reduce(
      state: warnState,
      signal: .breakState(phase: .warning),
      at: t0.addingTimeInterval(1),
      preferences: miniPrefs)
    #expect(warnState.bubble != nil)
    panel.apply(preferences: miniPrefs, pack: nil, state: warnState)
    #expect(!panel.isBubbleVisible)
    warnState = PetReducer.reduce(
      state: warnState,
      signal: .userInteraction(kind: .hovered(true)),
      at: t0.addingTimeInterval(2),
      preferences: miniPrefs)
    panel.apply(preferences: miniPrefs, pack: nil, state: warnState)
    #expect(panel.isBubbleVisible)
    warnState = PetReducer.reduce(
      state: warnState,
      signal: .userInteraction(kind: .hovered(false)),
      at: t0.addingTimeInterval(3),
      preferences: miniPrefs)
    panel.apply(preferences: miniPrefs, pack: nil, state: warnState)
    #expect(!panel.isBubbleVisible)
    panel.closeAll()

    // Mini edge-peek anti-flicker invariant: expanded frame MUST strictly contain the entire
    // collapsed on-screen sliver for every corner so expanding on hover never pushes the panel
    // away from the cursor.
    let visible = NSRect(x: 0, y: 40, width: 1440, height: 860)
    let panelSize = NSSize(width: 104, height: 104)
    for corner in PetAnchorCorner.allCases {
      let peekPrefs = PetPreferences(
        enabled: true, anchorCorner: corner, customOrigin: nil, miniEdgePeek: true)
      let collapsedOrigin = PetPanelController.originForState(
        preferences: peekPrefs, isHovered: false, forceExpanded: false, panelSize: panelSize,
        in: visible)
      let expandedOrigin = PetPanelController.originForState(
        preferences: peekPrefs, isHovered: true, forceExpanded: false, panelSize: panelSize,
        in: visible)
      let collapsedFrame = NSRect(origin: collapsedOrigin, size: panelSize)
      let expandedFrame = NSRect(origin: expandedOrigin, size: panelSize)
      let collapsedVisibleSliver = collapsedFrame.intersection(visible)
      #expect(!collapsedVisibleSliver.isEmpty)
      #expect(expandedFrame.contains(collapsedVisibleSliver))
      #expect(collapsedOrigin.y == expandedOrigin.y)
    }

    // Drag ergonomics: first-mouse enabled for inactive LSUIElement panel, idle click-through
    // defaults off, normal-mode drop preserves free desktop placement, mini-mode drop docks to edge.
    #expect(PetPreferences().clickThroughWhenIdle == false)
    let dragPanel = PetPanelController()
    #expect(dragPanel.stageView.acceptsFirstMouse(for: nil) == true)
    #expect(dragPanel.stageView.mouseDownCanMoveWindow == false)
    dragPanel.closeAll()

    let midDrop = PetPanelController.dropOrigin(
      NSPoint(x: 520, y: 310), panelSize: panelSize, in: visible, miniEdgePeek: false)
    #expect(midDrop.origin.x == 520)
    #expect(midDrop.origin.y == 310)
    #expect(midDrop.corner == .bottomLeft)

    let miniDropRight = PetPanelController.dropOrigin(
      NSPoint(x: 920, y: 500), panelSize: panelSize, in: visible, miniEdgePeek: true)
    #expect(miniDropRight.corner == .topRight)
    #expect(miniDropRight.origin.x == visible.maxX - panelSize.width)
    #expect(miniDropRight.origin.y == 500)

    // Configurable drag-to-edge auto-hide: touching edge enables mini edge-peek; dragging inward disables it;
    // disabling autoHideAtEdge keeps miniEdgePeek unchanged even when dropped at the edge.
    let autoHideOnRight = PetPanelController.dropResult(
      NSPoint(x: visible.maxX - panelSize.width - 4, y: 400),
      panelSize: panelSize, in: visible, miniEdgePeek: false, autoHideAtEdge: true)
    #expect(autoHideOnRight.nextMiniEdgePeek == true)
    #expect(autoHideOnRight.origin.x == visible.maxX - panelSize.width)
    #expect(autoHideOnRight.corner == .bottomRight)

    let autoUnhideInward = PetPanelController.dropResult(
      NSPoint(x: 640, y: 400),
      panelSize: panelSize, in: visible, miniEdgePeek: true, autoHideAtEdge: true)
    #expect(autoUnhideInward.nextMiniEdgePeek == false)
    #expect(autoUnhideInward.origin.x == 640)

    let autoHideDisabled = PetPanelController.dropResult(
      NSPoint(x: visible.maxX - panelSize.width - 4, y: 400),
      panelSize: panelSize, in: visible, miniEdgePeek: false, autoHideAtEdge: false)
    #expect(autoHideDisabled.nextMiniEdgePeek == false)

    // Legacy v1 JSON without `autoHideAtEdge` decodes cleanly with default `true`.
    let legacyJSON = Data(
      #"{"schemaVersion":1,"enabled":true,"selectedPackID":"devpilot.nyan.bit","scale":3,"anchorCorner":"bottomRight","miniEdgePeek":false,"clickThroughWhenIdle":false,"hideInFullscreen":true,"muted":false,"radarBridgeEnabled":true,"reducedMotion":false}"#
        .utf8)
    let decodedLegacy = try? JSONDecoder().decode(PetPreferences.self, from: legacyJSON)
    #expect(decodedLegacy?.autoHideAtEdge == true)
    #expect(decodedLegacy?.selectedPackID == "devpilot.nyan.bit")

    // Built-in packs expose dedicated 4-frame waving `edgePeek` animations (frames 32..35).
    for pack in BuiltInPetPacks.load() {
      let peekAnim = pack.edgePeekAnimation()
      #expect(peekAnim.frames == [32, 33, 34, 35])
      #expect(peekAnim.fps == 3)
    }

    // Collapsed Mini edge-peek uses waving `edgePeek` frame (unflipped on right, horizontally flipped on left).
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pet-peek-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let suite = "devpilot.pet.peek.\(UUID().uuidString)"
    let defs = UserDefaults(suiteName: suite)!
    defer { defs.removePersistentDomain(forName: suite) }
    let peekStage = PetStageCoordinator(
      store: PetPreferencesStore(defaults: defs),
      repository: PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: []),
      importer: PetPackImporter(petsDirectory: tempDir.appendingPathComponent("Pets")),
      radarDirectory: tempDir.appendingPathComponent("AgentStatus"),
      clock: { t0 }
    )
    peekStage.setPreferences(PetPreferences(enabled: true, anchorCorner: .bottomRight, miniEdgePeek: true))
    #expect(peekStage.isCollapsedMiniEdgePeek == true)
    #expect(peekStage.panelController?.stageView.spriteLayer.currentFrameIndex == 32)
    #expect(peekStage.panelController?.stageView.spriteLayer.isHorizontallyFlipped == false)

    // Left edge collapsed flips horizontally so the character peeks & waves rightward.
    peekStage.setPreferences(PetPreferences(enabled: true, anchorCorner: .bottomLeft, miniEdgePeek: true))
    #expect(peekStage.isCollapsedMiniEdgePeek == true)
    #expect(peekStage.panelController?.stageView.spriteLayer.isHorizontallyFlipped == true)
    #expect(peekStage.panelController?.stageView.isCollapsedMiniOnLeftEdge == true)

    // Hovering expands back to full front-facing character (unflipped, frame 0).
    peekStage.send(.userInteraction(kind: .hovered(true)), at: t0.addingTimeInterval(1))
    #expect(peekStage.isCollapsedMiniEdgePeek == false)
    #expect(peekStage.panelController?.stageView.spriteLayer.isHorizontallyFlipped == false)
    #expect(peekStage.panelController?.stageView.spriteLayer.currentFrameIndex == 0)
    peekStage.shutdown()
  }
}
