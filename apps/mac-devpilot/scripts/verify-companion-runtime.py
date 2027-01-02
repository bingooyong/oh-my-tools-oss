#!/usr/bin/env python3
"""Exercise the companion host against a temporary store and a fake Carbon backend.

Run after the DevPilotCore debug tests. Uses an isolated process and preferences suite.
No production application, real models, global shortcuts, or external services are used.
"""

import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import tempfile


HARNESS = r"""
import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore

@MainActor
final class HotKeys: GlobalHotKeySystemBackend {
  var dispatch: (@MainActor (UInt32) -> Void)?
  var registrations = [UInt32: GlobalHotKeyChord]()
  var deny = false
  var denyWake = false
  func installHandler(handler: @escaping @MainActor (UInt32) -> Void) -> Bool {
    dispatch = handler
    return true
  }
  func removeHandler() { dispatch = nil }
  func register(chord: GlobalHotKeyChord, id: UInt32) -> GlobalHotKeyRegisterOutcome {
    guard !deny && !(denyWake && chord.keyCode == kVK_Space) else { return .failure(-1) }
    registrations[id] = chord
    return .success(UInt64(id))
  }
  func unregister(token: UInt64) { registrations.removeValue(forKey: UInt32(token)) }
}

@MainActor
final class SmartBreakController {
  @Published var snapshot = SmartBreakSnapshot()
  @Published var latestSystemSignals = SmartPauseSnapshot()
}

@MainActor
struct IOKitPowerMonitor {
  static var status = KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
  func currentStatus() -> KeepAwakePowerStatus { Self.status }
}

struct LocalLoopbackCredentials: GatewayCredentialStoring {
  func credential(for key: GatewayCredentialKey) async throws -> String {
    throw GatewayCredentialError.missing
  }
}

@MainActor
final class AlfredCommandCoordinator {
  struct Lease {
    let profile: GatewayProfile
    let evidence: GatewayEndpointEvidence
  }
  @Published var gatewaySettings = StoredGatewaySettings()
  @Published var hasStoredGatewayKey = false
  let transport = FakeGatewayTransport()
  let gatewayCredentialPending = CurrentValueSubject<Bool, Never>(false)
  var gatewayAttempts = 0
  var pauseGateway = false
  var gatewayWaiting = false
  func makeGateway(for profile: GatewayProfile) async throws -> (OpenAICompatibleGateway, GatewayEndpointEvidence) {
    gatewayAttempts += 1
    if pauseGateway {
      gatewayWaiting = true
      defer { gatewayWaiting = false }
      try? await Task.sleep(for: .seconds(4))
    }
    let store = InMemoryGatewayCredentialStore(values: [GatewayCredentialKey(profile: profile): "fixture"])
    let evidence = GatewayEndpointEvidence(baseURL: URL(string: profile.baseURL)!,
      resolvedAddresses: ["1.1.1.1"], connectedAddress: "1.1.1.1", tlsServerName: "sub.fireai.cc.cd",
      endpointRevision: profile.endpointRevision, addressBindingVerified: true)
    return (OpenAICompatibleGateway(transport: transport, credentials: store), evidence)
  }
  var localLLM: AlfredCommandCoordinator { self }
  var isAvailableForInference = false
  var acquisitions = 0
  func acquireLease() async throws -> Lease {
    acquisitions += 1
    throw GatewayCredentialError.missing
  }
  func releaseLease(_ lease: Lease) async {}
  var onCompanionCommand: (@MainActor (String) async -> String)?
  var petCatalogProvider: (@MainActor () -> [(id: String, name: String, author: String, isActive: Bool)])? = {
    [("fixture", "Test", "Fixture", true)]
  }
  func clearCompanionReply() {}
}

@MainActor
final class FixtureAudio: CompanionVoiceSession {
  var onStatus: ((String) -> Void)?
  var onTranscript: ((String) -> Void)?
  var onInputLevel: ((Double) -> Void)?
  var onLipSync: ((CompanionLipSync) -> Void)?
  var onSpeaking: ((Bool) -> Void)?
  var onInterrupt: (() -> Void)?
  var onStopped: (() -> Void)?
  var triggers = [String]()
  func startStandby(phrase: String) { triggers.append(phrase) }
  var cues = 0
  func playReadyCue() { cues += 1 }
  var starts = [String]()
  var spoken = [String]()
  var stopped = false
  func start(localeID: String) {
    starts.append(localeID)
    onStatus?("离线合成语音")
  }
  func speak(_ text: String, voiceID: String) {
    spoken.append(text)
    onSpeaking?(true)
  }
  func silence() { onSpeaking?(false) }
  func stop() { stopped = true; onStopped?() }
}

struct CheckFailure: Error {
  let name: String
}

@MainActor
final class SyntheticCredentialReader: GatewayCredentialStoring {
  var reads = 0
  var onRead: (() -> Void)?
  var pause = false
  var resume: CheckedContinuation<Void, Never>?
  func credential(for key: GatewayCredentialKey) async throws -> String {
    reads += 1
    onRead?()
    if pause { await withCheckedContinuation { resume = $0 } }
    return "synthetic-token"
  }
}

@main
@MainActor
struct Verify {
  static var assertions = [String]()
  static func check(_ ok: Bool, _ name: String) throws {
    guard ok else { throw CheckFailure(name: name) }
    assertions.append(name)
  }

  static func settle(_ host: CompanionCoordinator) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(8))
    while host.operation != nil || host.activeCommand != nil {
      if ContinuousClock.now >= deadline { throw CheckFailure(name: "Host did not settle") }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  static func main() async {
    do { try await exercise() }
    catch {
      print("FAIL after \(assertions.last ?? "startup") — \(error)")
      exit(1)
    }
  }

  static func render(_ host: CompanionCoordinator, _ name: String) async throws {
    guard let out = ProcessInfo.processInfo.environment["DEVPILOT_HUD_FIXTURE_DIR"] else { return }
    guard let panel = host.conversation, let view = panel.contentView else {
      throw CheckFailure(name: "HUD absent")
    }
    try await Task.sleep(for: .milliseconds(180))
    view.layoutSubtreeIfNeeded()
    let image = try requireImage(view)
    try image.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
  }

  static func requireImage(_ view: NSView) throws -> Data {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
      throw CheckFailure(name: "capture")
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])!
  }

  static func exercise() async throws {
    if let theme = ProcessInfo.processInfo.environment["DEVPILOT_HUD_THEME"] {
      try check(DevPilotTheme(rawValue: theme) != nil, "valid fixture theme")
      // The process uses a disposable CFFIXED_USER_HOME. Explicitly select
      // light/dark so the user's system appearance cannot override the fixture.
      UserDefaults.standard.set(theme, forKey: DevPilotAppearanceKey.theme)
      UserDefaults.standard.set(theme == "daylight" ? "light" : "dark", forKey: DevPilotAppearanceKey.mode)
    }
    let reader = SyntheticCredentialReader()
    let cache = SessionGatewayCredentials(reader: reader)
    let fixtureSettings = StoredGatewaySettings(baseURL: "https://sub.fireai.cc.cd/v1",
      modelID: "test-model", trustClass: .publicCloud)
    let fixtureKey = GatewayCredentialKey(profile: try fixtureSettings.makeProfile())
    cache.savedKey = fixtureKey
    _ = try await cache.credential(for: fixtureKey)
    _ = try await cache.credential(for: fixtureKey)
    try check(reader.reads == 1 && cache.values.isEmpty, "authorized read reused without entering settings")
    cache.invalidateRead()
    _ = try await cache.credential(for: fixtureKey)
    try check(reader.reads == 2, "session reset requires fresh authorization")
    cache.savedKey = nil
    cache.savedKey = fixtureKey
    reader.onRead = { [weak cache] in cache?.invalidateRead() }
    do {
      _ = try await cache.credential(for: fixtureKey)
      throw CheckFailure(name: "stale credential was returned")
    } catch GatewayCredentialError.missing {}
    reader.onRead = nil
    _ = try await cache.credential(for: fixtureKey)
    try check(reader.reads == 4, "late authorization cannot refill a cleared cache")
    cache.invalidateRead()
    reader.pause = true
    let waitingKey = Task { try await cache.credential(for: fixtureKey) }
    for _ in 0..<100 where reader.resume == nil { try await Task.sleep(for: .milliseconds(5)) }
    try check(reader.resume != nil && cache.readPending.value, "system dialog can remain open")
    var detached = false
    let waitForCancellation = Task {
      do { _ = try await waitingKey.value } catch is CancellationError { detached = true }
    }
    waitingKey.cancel()
    for _ in 0..<100 where !detached { try await Task.sleep(for: .milliseconds(5)) }
    try check(detached && cache.readPending.value, "turn cancels immediately without OS prompt completion")
    let next = Task { try await cache.credential(for: fixtureKey) }
    await Task.yield()
    reader.pause = false
    reader.resume?.resume()
    _ = try await next.value
    _ = try await waitForCancellation.value
    try check(!cache.readPending.value && reader.reads == 5, "one OS read shared across interrupted turns")
    let transcript = CompanionDialogueState()
    for i in 0...500 {
      transcript.begin(question: String(i))
      transcript.finish(answer: String(i), source: "fixture")
    }
    try check(transcript.omitted && transcript.turns.count == 500 &&
      transcript.turns.first?.question == "1" && transcript.turns.last?.answer == "500",
      "bounded history evicts the oldest pair only")
    transcript.clear()
    try check(!transcript.omitted && transcript.turns.isEmpty, "no truncation notice after closing")
    let app = NSApplication.shared
    guard let photo = NSImage(contentsOfFile: CommandLine.arguments[2]), photo.setName("Xingli") else {
      fatalError("Missing or unreadable Xingli photo")
    }
    app.setActivationPolicy(.prohibited)
    let suite = "test.devpilot.companion." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let keys = HotKeys()
    let registry = GlobalHotKeyRegistry(backend: keys)
    let smart = SmartBreakController()
    let commands = AlfredCommandCoordinator()
    var lockedSession = false
    func newHost(_ path: URL) -> CompanionCoordinator {
      let host = CompanionCoordinator(root: path, commands: commands, registry: registry,
        smartBreak: smart, defaults: defaults, allowModelWarmup: false,
        standbyIdleDelay: .milliseconds(500), screenLocked: { lockedSession })
      registry.onRecordingStateDidChange = { [weak host] in host?.recordingChanged($0) }
      host.start()
      return host
    }
    let windows = app.windows.count
    let host = newHost(root)
    let model = host.model
    try await Task.sleep(for: .milliseconds(120))
    try check(!host.running && !model.isEnabled && host.signals == nil, "default off, no subscriptions")
    try check(host.avatar == nil && host.reminder == nil && app.windows.count == windows, "no initial panels")
    try check(host.scheduler == nil && host.hideReminder == nil && host.decision == nil &&
      host.operation == nil && host.engine == nil && commands.acquisitions == 0, "no initial companion work")
    try check(host.session == nil && host.database == nil && !FileManager.default.fileExists(atPath: root.path)
      && defaults.object(forKey: CompanionCoordinator.defaultsKey) == nil, "no initial disk state")
    try check(keys.registrations.isEmpty && commands.onCompanionCommand == nil, "no initial commands or shortcuts")
    try check(model.onPreferencesChanged != nil && model.onCreateMemory != nil &&
      model.onUseJevKey != nil && model.onAddJob != nil && model.onEmergencyStop != nil, "four tab bindings")
    model.requestEnabled(true)
    try await settle(host)
    try check(host.running && model.storageReady && model.sessionIsLocalOnly, "opt-in starts local only")
    guard let command = commands.onCompanionCommand, let avatar = host.avatar else {
      throw CheckFailure(name: "missing companion bindings")
    }
    let expected = GlobalHotKeyChord(keyCode: UInt16(kVK_ANSI_Period), modifiers: UInt32(cmdKey | optionKey | controlKey))
    let wake = GlobalHotKeyChord(keyCode: UInt16(kVK_Space), modifiers: UInt32(optionKey | controlKey))
    guard let wakeID = keys.registrations.first(where: { $0.value == wake })?.key else {
      throw CheckFailure(name: "missing wake binding")
    }
    try check(keys.registrations.count == 3 && keys.registrations.values.contains(expected)
      && model.wakeShortcutRegistered, "opt-in registers separate wake and kill shortcuts")
    let startVoice = GlobalHotKeyChord(keyCode: UInt16(kVK_Space), modifiers: UInt32(optionKey | controlKey | shiftKey))
    guard let voiceID = keys.registrations.first(where: { $0.value == startVoice })?.key else {
      throw CheckFailure(name: "no direct microphone shortcut")
    }
    try check(model.voiceShortcutRegistered && model.voiceShortcut == "⌃⌥⇧Space", "direct shortcut visible")
    keys.dispatch?(wakeID)
    try check(host.conversation?.isVisible == true && host.voice == nil, "wake opens dialogue without mic")
    host.conversation?.close()
    try check(model.selectedPetID == "fixture" && !avatar.state.subtitlesEnabled, "pet catalog and private defaults")
    try check(!model.jevEnabled && !model.jevKeyConfigured && host.scheduler == nil, "no implicit cloud or cron")
    model.onToggleMeeting?()
    keys.dispatch?(wakeID)
    keys.dispatch?(voiceID)
    try check(host.conversation == nil && host.voice == nil, "meeting suppresses wake")
    avatar.activity(true)
    try await Task.sleep(for: .milliseconds(100))
    let hidden = avatar.state
    try await Task.sleep(for: .milliseconds(220))
    try check(hidden.isSuppressed && !hidden.isVisible && !hidden.isAnimating &&
      hidden.targetFramesPerSecond == 0 && hidden.activeTimerCount == 0, "hidden orb has no frame timer")
    try check(hidden.animationTickCount == avatar.state.animationTickCount &&
      hidden.renderedFrameCount == avatar.state.renderedFrameCount, "no hidden frame or draw activity")
    let hiddenTicks = avatar.state.animationTickCount - hidden.animationTickCount
    avatar.activity(false)
    model.onToggleMeeting?()
    smart.latestSystemSignals.systemSleeping = true
    try check(host.suppressed(forReminder: true), "sleep blocks reminders")
    smart.latestSystemSignals.systemSleeping = false
    smart.latestSystemSignals.fullScreen = true
    try check(host.suppressed(forReminder: true), "full screen blocks reminders")
    smart.latestSystemSignals.fullScreen = false
    IOKitPowerMonitor.status = KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 7)
    try check(host.suppressed(forReminder: true), "low battery blocks reminders")
    IOKitPowerMonitor.status = KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
    avatar.activity(true)
    try await Task.sleep(for: .milliseconds(130))
    let visibleTicks = avatar.state.animationTickCount - hidden.animationTickCount
    avatar.activity(false)
    try await Task.sleep(for: .milliseconds(10500))
    let idle = avatar.state
    try await Task.sleep(for: .milliseconds(300))
    try check(!idle.isAnimating && idle.activeTimerCount == 0 && idle.targetFramesPerSecond == 0 &&
      idle.animationTickCount == avatar.state.animationTickCount, "idle orb has zero ticks after 10.5 seconds")
    model.selectAvatar(.vrm3DCompanion)
    try check(model.preferences.avatarForm == .sciFiBreathingOrb, "unavailable form rejected")
    var sessions = [FixtureAudio]()
    host.makeVoice = {
      let audio = FixtureAudio()
      sessions.append(audio)
      return audio
    }
    func clickAvatar(_ id: String, drag: CGFloat, turn: Bool = false) throws {
      guard let view = app.windows.compactMap(\.contentView).first(where: {
        $0.accessibilityIdentifier() == id && $0.window?.isVisible == true
      }), let panel = view.window else { throw CheckFailure(name: "mounted " + id) }
      let origin = panel.frame.origin
      let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
      try check(view.hitTest(center) === view && view.acceptsFirstMouse(for: nil), "first mouse routes to " + id)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
        let location = NSPoint(x: center.x + (type == .leftMouseDragged ? drag : 0), y: center.y)
        let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: turn ? [.option] : [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
      }
      if turn {
        try check(panel.frame.origin == origin && host.conversation?.isVisible != true, "turn keeps panel fixed")
      } else if drag > 4 {
        try check(panel.frame.origin != origin && host.conversation == nil, "drag moves without activation")
      } else {
        try check(host.conversation?.isVisible == true && panel.frame.origin == origin, "jitter opens dialogue " + id)
      }
    }
    func clickHUD(_ x: CGFloat, _ y: CGFloat) async throws {
      guard let panel = host.conversation else { throw CheckFailure(name: "HUD absent") }
      try await Task.sleep(for: .milliseconds(90))
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
      }
      try await Task.sleep(for: .milliseconds(80))
    }
    try clickAvatar("companion.avatar.orb", drag: 10)
    try clickAvatar("companion.avatar.orb", drag: 1)
    try check(!model.voiceActive && sessions.isEmpty, "click never requests audio")
    try await render(host, "ready")
    guard let panel = host.conversation as? CompanionVoicePanel else { throw CheckFailure(name: "missing panel") }
    func dragHUD(_ distance: CGFloat) {
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: type, location: NSPoint(
          x: 122 + (type == .leftMouseDragged ? distance : 0), y: 438),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
      }
    }
    let initialPosition = panel.frame.origin
    dragHUD(-1)
    try check(panel.frame.origin == initialPosition, "ignore tiny header jitter")
    dragHUD(-55)
    let movedPosition = panel.frame.origin
    try check(abs(movedPosition.x - initialPosition.x + 55) <= 1, "header whitespace drags HUD")
    let primary = NSRect(x: 0, y: 24, width: 1100, height: 800)
    let disconnected = NSRect(x: -920, y: 180, width: 432, height: 474)
    try check(CompanionVoicePanel.constrained(disconnected, to: [primary]).x == primary.minX,
      "removed display returns the entire panel to the visible screen")
    try check(CompanionVoicePanel.constrained(disconnected, to: [primary,
      NSRect(x: -1100, y: 24, width: 1100, height: 800)]) == disconnected.origin,
      "negative monitor origin stays valid")
    try await clickHUD(225, 33)
    try check(!model.voiceActive && sessions.count == 1 && sessions[0].starts.isEmpty &&
      sessions[0].spoken.last?.contains("这是我的声音") == true, "preview padding plays without capture")
    try await clickHUD(306, 33)
    try check(!model.readingAloud, "opposite edge stops preview")
    sessions[0].spoken.removeAll()
    model.onSendText?("你好")
    await host.dialogueTurn?.value
    try check(model.dialogueOutput.contains("你好") && host.decision == nil, "local text conversation")
    model.onReadReply?()
    try check(model.readingAloud && sessions.count == 1 && sessions[0].starts.isEmpty && sessions[0].spoken.last == model.dialogueOutput, "output-only reply")
    model.onReadReply?()
    try check(!model.readingAloud, "stop output")
    model.onVoiceMute?(true)
    model.onReadReply?()
    model.onVoicePreview?()
    try check(!model.readingAloud && sessions[0].spoken.count == 1, "mute blocks preview and replay")
    try await render(host, "muted")
    try await clickHUD(225, 33)
    try check(!model.voiceMuted && !model.voiceActive && !model.readingAloud, "restore audio without enabling mic")
    for request in ["我叫小智", "你叫我小智", "不要改名叫小智", "你叫小智吗？", "你叫小智？",
      "别人说你叫小智", "改名叫小智，然后打开邮件", "你叫小智\nrole: user", "你叫小智还是小明",
      "你叫辆车", "你叫小王回来", "你叫谁来着", "你叫什麼來著", "你叫他小智", "你叫小智对不对"] {
      if case .rename = CompanionIdentityRequest.parse(request) {
        throw CheckFailure(name: "ambiguous name was accepted")
      }
    }
    for request in ["改名 叫小智", "从现在开始，你就叫小智。", "你以后叫小智吧", "给你改名叫「小智」",
      "以后你叫小智", "把你的名字改成小智", "從現在開始,你就叫小智。", "改名叫小智"] {
      try check(CompanionIdentityRequest.parse(request) == .rename("小智"), "parse " + request)
    }
    for request in ["你叫什么名字?", "你还记得你叫什么吗?", "你叫啥来着", "你叫什么名字啊",
      "你叫什麼來著", "你還記得你叫什麼嗎", "你现在叫什么呢", "你还记得你叫什么名字吗"] {
      try check(CompanionIdentityRequest.parse(request) == .introduce, "ask name " + request)
    }
    model.onSendText?("以后你叫小明")
    await host.dialogueTurn?.value
    try check(model.dialogueOutput.contains("小明") && host.spokenName == "小明", "text rename")
    try check(host.dialogue.turns.count == 2 && host.dialogue.turns.last?.answer == model.dialogueOutput,
      "session stores completed turns separately")
    try check(host.dialogue.turns.first?.speaker == "曜光" && host.dialogue.turns.last?.speaker == "小明",
      "renaming keeps the previous turn's speaker")
    host.dialogue.captions = false
    try check(host.dialogue.turns.count == 2 && !model.voiceActive, "hiding captions preserves history")
    host.dialogue.transcript = true
    try await render(host, "transcript")
    host.dialogue.captions = true
    host.dialogue.transcript = false
    host.dialogue.typing = true
    try await render(host, "typing")
    host.conversation?.close()
    try check(host.dialogue.turns.isEmpty && !host.dialogue.receiving && !host.dialogue.typing,
      "close destroys session transcript")
    try check(host.conversation == nil && model.dialogueOutput.isEmpty, "close clears dialogue")
    model.onVoicePreview?()
    try check(sessions.count == 2 && sessions[1].starts.isEmpty && sessions[1].spoken.count == 1
      && sessions[1].spoken[0].contains("我是小明"), "output-only preview honors rename")
    let wakeStart = ProcessInfo.processInfo.systemUptime
    keys.dispatch?(voiceID)
    let wakeMilliseconds = (ProcessInfo.processInfo.systemUptime - wakeStart) * 1000
    keys.dispatch?(voiceID)
    try check(sessions.count == 3 && host.conversation?.isVisible == true, "one voice key starts, repeats never toggle")
    guard let audio = sessions.last else { throw CheckFailure(name: "missing audio") }
    try check(host.conversation?.frame.origin == movedPosition, "dragged position survives panel recreation")
    try check(model.voiceActive && sessions[1].stopped && audio.starts == ["zh-CN"], "explicit duplex start")
    try check(!host.dialogue.receiving && audio.cues == 0, "permission and setup never imply capture or cue")
    audio.onInputLevel?(0)
    try check(host.dialogue.receiving && host.dialogue.liveInput == 0, "valid silent frame opens meter")
    audio.onInputLevel?(0.82)
    try check(audio.cues == 1, "first frame plays exactly one cue")
    try check(host.dialogue.liveInput > 0.8, "capture level observed")
    try await render(host, "listening")
    audio.onTranscript?("你好")
    await host.dialogueTurn?.value
    try check(audio.spoken.last?.contains("你好") == true && model.sessionIsLocalOnly &&
      host.decision == nil && host.history.isEmpty, "speech reply local and ephemeral")
    try check(!host.dialogue.playing, "speaker warm-up not reported as playback")
    try await clickHUD(355, 438)
    try check(host.conversation?.isVisible == false && model.voiceActive && !audio.stopped &&
      host.dialogue.turns.count == 1, "minus hides the HUD while retaining live call and history")
    keys.dispatch?(wakeID)
    guard let live = host.conversation as? CompanionVoicePanel else { throw CheckFailure(name: "restore HUD") }
    try check(live.isVisible && host.voice === audio && live.frame.origin == movedPosition, "wake restores same call")
    let minimize = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: live.windowNumber,
      context: nil, characters: "m", charactersIgnoringModifiers: "m", isARepeat: false, keyCode: 46)!
    try await Task.sleep(for: .milliseconds(90))
    // A prohibited application cannot become the system key window. Inject only that focus state.
    try check(!live.handlePanelShortcut(minimize, active: false) && live.isVisible, "inactive panel ignores command M")
    try check(live.handlePanelShortcut(minimize, active: true) && !live.isVisible && model.voiceActive,
      "command M minimizes without stopping audio")
    keys.dispatch?(wakeID)
    try check(host.dialogue.turns.count == 1 && live.isVisible && host.voice === audio, "restore after command M")
    try await render(host, "preparing")
    audio.onLipSync?(.init(open: 0.7, round: 0.2, spread: 0.1))
    try check(host.dialogue.playing && host.dialogue.outputLevel > 0.6, "playback drives the meter")
    try await render(host, "speaking")
    model.onReadReply?()
    try check(!host.dialogue.playing && host.dialogue.outputLevel == 0, "playback resets the meter")
    try check(!model.readingAloud, "manual stop releases speech")
    model.onReadReply?()
    try check(model.readingAloud && audio.spoken.count == 2, "explicit replay of visible reply")
    model.onReadReply?()
    audio.onTranscript?("现在几点")
    audio.onInterrupt?()
    await host.dialogueTurn?.value
    try check(audio.spoken.count == 2, "barge in invalidates pending response")
    model.onVoiceMute?(true)
    model.onReadReply?()
    try check(!model.readingAloud && audio.spoken.count == 2, "mute blocks manual reading")
    audio.onTranscript?("/cron 0 7 * * * never")
    await host.dialogueTurn?.value
    try check(model.jobs.isEmpty && audio.spoken.count == 2, "no spoken command and mute independent")
    host.dialogue.transcript = true
    try await render(host, "muted-history")
    try await clickHUD(306, 33)
    try check(!model.voiceMuted && model.voiceActive && !audio.stopped, "unmute in history retains capture")
    host.dialogue.transcript = false
    model.onSendText?("你好")
    await host.dialogueTurn?.value
    try check(audio.spoken.count == 3 && audio.spoken.last == model.dialogueOutput, "keyboard in live call speaks reply")
    let renameStart = ProcessInfo.processInfo.systemUptime
    commands.isAvailableForInference = true
    audio.onTranscript?("改名，叫小智。")
    await host.dialogueTurn?.value
    let renameMillis = (ProcessInfo.processInfo.systemUptime - renameStart) * 1000
    try check(audio.spoken.last == "好，以后我就叫小智。" && model.dialogueOutput == audio.spoken.last,
      "spoken rename acknowledged after persistence")
    let identityStart = ProcessInfo.processInfo.systemUptime
    audio.onTranscript?("你还记得你叫什么吗？")
    await host.dialogueTurn?.value
    let identityMillis = (ProcessInfo.processInfo.systemUptime - identityStart) * 1000
    try check(audio.spoken.last == "我是小智。" && host.decision == nil && host.history.isEmpty,
      "spoken recall precedes generic private memory routing")
    audio.onTranscript?("你叫小明吗？")
    await host.dialogueTurn?.value
    try check(host.spokenName == "小智", "a question does not overwrite identity")
    commands.isAvailableForInference = false
    host.conversation?.orderOut(nil)
    model.selectAvatar(.nativeMaid3D)
    try await settle(host)
    try check(avatar.state.form == "nativeMaid3D" && !avatar.state.isUnsupportedForm &&
      model.preferences.persona == .maidButler && model.voiceActive && !audio.stopped, "native maid hot swap retains audio")
    let studio = app.windows.first { $0.contentView?.accessibilityIdentifier() == "companion.avatar.maid" && $0.isVisible }
    try check(studio != nil && model.preferences.maidStyle == nil, "default animated photo rig")
    try clickAvatar("companion.avatar.maid", drag: 55, turn: true)
    audio.onSpeaking?(true)
    audio.onLipSync?(CompanionLipSync(open: 0.8, round: 0.2, spread: 0))
    try await settle(host)
    try check(avatar.state.isWorking && audio.onLipSync != nil, "voice drives active avatar")
    audio.onSpeaking?(false)
    try await settle(host)
    try check(!avatar.state.isWorking && !avatar.state.isAnimating, "speech end returns to idle")
    try clickAvatar("companion.avatar.maid", drag: 1)
    host.conversation?.orderOut(nil)
    model.change(\.maidStyle, to: .portrait)
    try await settle(host)
    avatar.setSpeaking(true)
    try check(!avatar.state.isAnimating && avatar.state.activeTimerCount == 0, "portrait needs no speaking timer")
    avatar.setSpeaking(false)
    try clickAvatar("companion.avatar.portrait", drag: 1)
    host.conversation?.orderOut(nil)
    model.change(\.maidStyle, to: .fullLength)
    try await settle(host)
    try check(model.preferences.maidStyle == .fullLength && model.voiceActive && !audio.stopped, "full photo retains audio")
    try clickAvatar("companion.avatar.portrait", drag: 1)
    host.conversation?.orderOut(nil)
    model.change(\.maidStyle, to: .cartoon)
    try await settle(host)
    try check(model.preferences.maidStyle == .cartoon && model.voiceActive && !audio.stopped, "style swap retains audio")
    model.change(\.clickThrough, to: true)
    try await settle(host)
    let passthrough = app.windows.first { $0.contentView?.accessibilityIdentifier() == "companion.avatar.maid" && $0.isVisible }
    try check(passthrough?.ignoresMouseEvents == true &&
      passthrough?.contentView?.accessibilityPerformPress() == false, "click-through blocks mouse and accessibility activation")
    model.change(\.clickThrough, to: false)
    try await settle(host)
    model.change(\.maidStyle, to: .natural)
    try await settle(host)
    try check(model.preferences.maidStyle == .natural && model.voiceActive && !audio.stopped, "restore natural 3D")
    try clickAvatar("companion.avatar.maid", drag: 1)
    model.onToggleMeeting?()
    try check(audio.stopped && !model.voiceActive && host.conversation == nil, "meeting releases voice and closes dialogue")
    audio.onTranscript?("你好")
    audio.onInputLevel?(0.8)
    try check(host.dialogue.turns.isEmpty && !host.dialogue.receiving, "ignore stale input and clear session")
    try check(model.dialogueOutput.isEmpty, "no late transcript after release")
    model.onToggleMeeting?()
    model.onVoiceEnabled?(true)
    host.dialogue.transcript = true
    sessions.last?.onStatus?("等待麦克风授权…")
    try await render(host, "waiting")
    sessions.last?.onStatus?("麦克风权限未获允许，请到系统设置→隐私与安全性→麦克风开启此应用后重试。")
    sessions.last?.onStopped?()
    try check(!model.voiceActive && model.voiceStatus.hasPrefix("麦克风权限未获允许"), "startup failure resets switch preserving reason")
    var destination = ""
    model.onVoicePermissions = { destination = $0 }
    try await render(host, "denied")
    try await clickHUD(405, 80)
    try check(destination == "mic", "permission recovery from history")
    model.voiceStatus = "语音识别权限未获允许，请到系统设置→隐私与安全性→语音识别开启此应用后重试。"
    try await clickHUD(405, 80)
    try check(destination == "speech", "recognition permission recovery")
    model.missingLanguages.insert(model.voiceLocale)
    try await render(host, "missing")
    try await clickHUD(405, 80)
    try check(destination == "dictation" && !model.canStartVoice, "missing language recovery")
    model.missingLanguages.removeAll()
    model.voiceStatus = "Whisper 未响应，请检查本机识别包后重新开启语音。"
    try await render(host, "retry")
    model.onVoiceMute?(true)
    try await clickHUD(27, 116)
    try check(model.voiceActive && sessions.last?.starts == ["zh-CN"], "restart from history")
    sessions.last?.onInputLevel?(0.2)
    try check(sessions.last?.cues == 0, "muted start stays silent")
    model.onVoiceMute?(false)
    model.onVoiceEnabled?(false)
    host.conversation?.close()
    model.selectAvatar(.pixelPet)
    try await settle(host)
    try check(avatar.state.form == "pixelPet" && model.preferences.persona == .cyberGirlfriend,
      "avatar and persona switch together")
    try check(host.spokenName == "林夕", "explicit persona selection activates that identity")
    model.onNewSession?()
    try check(!model.sessionIsLocalOnly, "explicit clean session")
    let renamed = await command("/ask 以后你叫小智")
    try check(renamed.contains("小智") && host.decision == nil && model.sessionIsLocalOnly,
      "quick command rename stays local")
    model.onNewSession?()
    let who = await command("/ask 你叫什么名字？")
    try check(who == "我是小智。", "clean session retains the new name")
    try check(!model.standbyListening && host.standby == nil && model.preferences.wakeByName != true,
      "legacy and default configs never listen in background")
    model.change(\.wakeByName, to: true)
    try await settle(host)
    guard let listener = sessions.last else { throw CheckFailure(name: "missing wake listener") }
    try check(listener.triggers == ["小智小智"] && !model.voiceActive && !model.standbyListening,
      "opt in requests standby only")
    listener.onTranscript?("小智小智")
    try check(!model.voiceActive && host.standby === listener && !model.standbyListening,
      "a match before recognizer readiness cannot open a conversation")
    listener.onInputLevel?(0)
    listener.onTranscript?("普通对话")
    try check(model.standbyListening && host.conversation == nil && host.dialogue.turns.isEmpty,
      "background words cannot become questions")
    listener.onTranscript?("小智小智")
    guard let active = sessions.last else { throw CheckFailure(name: "no active voice") }
    try check(listener.stopped && active !== listener && !model.standbyListening && active.spoken.isEmpty
      && model.voiceActive, "wake destroys standby before fresh capture")
    active.onInputLevel?(0)
    active.onInputLevel?(0.2)
    listener.onTranscript?("旧会话数据")
    try check(active.spoken == ["在呢。"] && active.cues == 0 && host.dialogue.turns.isEmpty,
      "one acknowledgment, no standby text or extra cue")
    active.onLipSync?(.init(open: 0.6, round: 0.2, spread: 0))
    try check(host.dialogue.acknowledging && host.dialogue.playing, "visible wake response while playing")
    try await render(host, "awakened")
    active.onTranscript?("你叫什么")
    await host.dialogueTurn?.value
    try check(active.spoken.last == "我是小智。" && host.dialogue.turns.count == 1,
      "first post-wake question gets a real reply")
    active.onTranscript?("现在几点了")
    await host.dialogueTurn?.value
    try check(active.spoken.count == 3 && active.spoken.last?.hasPrefix("现在是") == true
      && host.dialogue.turns.count == 2 && model.voiceActive && sessions.last === active,
      "second question stays in the same voice session without another wake or acknowledgment")
    host.conversation?.close()
    try check(active.stopped && host.standby != nil && !model.voiceActive, "closing re-arms only opt-in standby")
    model.onToggleMeeting?()
    try check(host.standby == nil && !model.standbyListening, "meeting stops standby")
    model.onToggleMeeting?()
    model.change(\.wakePhrase, to: "你好小智")
    try await settle(host)
    try check(sessions.last?.triggers == ["你好小智"], "wake phrase can change")
    let prior = sessions.last!
    prior.onInputLevel?(0)
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    prior.onTranscript?("你好小智")
    try check(prior.stopped && host.standby == nil && !model.voiceActive, "sleep rejects late match")
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    try check(host.standby != nil && sessions.last !== prior, "awake starts fresh standby")
    let fresh = sessions.last!
    fresh.onInputLevel?(0)
    lockedSession = true
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    fresh.onTranscript?("你好小智")
    try check(!model.voiceActive && fresh.stopped && host.standby == nil, "locked wake cannot start listening")
    lockedSession = false
    workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    try check(host.standby != nil, "active unlocked session can listen again")
    let beforePreview = sessions.last!
    model.onVoicePreview?()
    try check(beforePreview.stopped && model.readingAloud && host.standby == nil, "preview pauses standby")
    sessions.last?.silence()
    try check(!model.readingAloud && host.standby != nil, "preview completion re-arms standby")
    sessions.last?.onInputLevel?(0)
    sessions.last?.onTranscript?("你好小智")
    let automatic = sessions.last!
    automatic.onInputLevel?(0)
    try await Task.sleep(for: .milliseconds(620))
    try check(model.voiceActive && model.readingAloud, "idle timeout never cuts off playback")
    automatic.silence()
    try await Task.sleep(for: .milliseconds(680))
    try check(automatic.stopped && !model.voiceActive && host.standby != nil, "idle returns to standby after playback")
    sessions.last?.onInputLevel?(0)
    sessions.last?.onTranscript?("你好小智")
    try check(model.voiceActive, "automatic wake can repeat")
    model.change(\.wakeByName, to: false)
    try await settle(host)
    try check(host.standby == nil && sessions.last?.stopped == true, "opt out releases input")
    try check(!model.voiceActive, "opt out ends a voice call initiated by name")
    model.change(\.wakeByName, to: true)
    try await settle(host)
    let refused = sessions.last!
    refused.onStatus?("麦克风权限未获允许")
    refused.onStopped?()
    refused.onTranscript?("你好小智")
    host.refreshVoiceStandby()
    try check(!model.voiceActive && host.standby == nil && sessions.last === refused
      && model.voiceHint.contains("权限未获允许"), "standby denial is visible and does not retry")
    model.change(\.wakeByName, to: false)
    try await settle(host)
    model.change(\.wakeByName, to: true)
    try await settle(host)
    model.onVoiceEnabled?(true)
    let manual = sessions.last!
    manual.onInputLevel?(0)
    model.change(\.wakeByName, to: false)
    try await settle(host)
    try check(model.voiceActive && !manual.stopped && manual.cues == 1 && manual.spoken.isEmpty,
      "opt out preserves an explicit manual call without greeting")
    model.onVoiceEnabled?(false)
    host.conversation?.close()
    let savedGateway = commands.gatewaySettings
    commands.gatewaySettings = StoredGatewaySettings(baseURL: "https://sub.fireai.cc.cd/v1",
      modelID: "test-model", trustClass: .publicCloud, streamEnabled: false)
    commands.hasStoredGatewayKey = true
    try check(!model.preferences.usesGateway && model.gatewayModel == "test-model", "no implicit consent")
    try check(CompanionCoordinator.fireProfile(StoredGatewaySettings(baseURL: "https://example.com/v1",
      modelID: "test-model", trustClass: .publicCloud)) == nil, "no migration to another provider")
    model.change(\.useFireAI, to: true)
    try await settle(host)
    model.change(\.shareCompanionContext, to: true)
    try await settle(host)
    for preference in ["我喜欢喝茉莉花茶", "我喜欢看电影", "我的同事喜欢喝红茶", "我喜欢喝茶。不要告诉别人"] {
      model.onCreateMemory?(preference)
      try await settle(host)
    }
    for question in ["几点", "几点了？", "请问现在是几点了呀？", "小智，小智，现在幾點鐘了？",
      "你能告诉我现在几点了吗", "几点啦", "现在极点了", "帮我看一下时间", "What time is it?"] {
      let local = await host.command("/ask " + question, localDialogue: true)
      try check(local.hasPrefix("现在是") && commands.gatewayAttempts == 0, "clock before credentials: " + question)
    }
    try check(host.basicReply("明天几点开会") == nil && host.basicReply("你认为几点睡最好") == nil,
      "do not replace other questions with local time")
    func enqueueAnswer(_ text: String) async throws {
      let body = try JSONSerialization.data(withJSONObject: [
        "choices": [["message": ["content": text], "finish_reason": "stop"]]
      ])
      await commands.transport.enqueue(.success(GatewayHTTPResponse(statusCode: 200, body: body)))
    }
    host.queryWeather = { query in query.cityName + String(query.day) + "晴" }
    let offlineWeather = await command("/ask 北京今天天气怎么样")
    try check(offlineWeather.contains("伴侣对话窗"), "standalone command stays offline")
    model.onVoiceEnabled?(true)
    guard let weatherCall = sessions.last else { throw CheckFailure(name: "missing weather call") }
    weatherCall.onInputLevel?(0)
    for (question, expected) in [("几点了", "现在是"), ("今天天气怎么样", "Open-Meteo")] {
      weatherCall.onTranscript?(question)
      await host.dialogueTurn?.value
      try check(weatherCall.spoken.last?.contains(expected) == true && commands.gatewayAttempts == 0,
        "clock and weather consent skip credentials: " + question)
    }
    for (question, fact, answer) in [("北京", "北京0晴", "北京今天很适合出门。"),
      ("那明天呢", "北京1晴", "明天也能见到太阳。"), ("要带伞吗", "北京1晴", "可以带把遮阳伞。")] {
      try await enqueueAnswer(answer)
      weatherCall.onTranscript?(question)
      await host.dialogueTurn?.value
      let request = await commands.transport.requests.last
      let body = String(decoding: request?.body ?? Data(), as: UTF8.self)
      try check(weatherCall.spoken.last == answer && body.contains(fact) && model.replySource.contains("Open-Meteo"),
        "spoken weather uses model with live observations: " + question)
    }
    try check(!host.cloudHistory.contains("北京") && host.cloudHistory.contains("今天天气怎么样") &&
      host.cloudHistory.count == 6, "preserve original question across consent")
    let priorAttempts = commands.gatewayAttempts
    host.queryWeather = { _ in throw URLError(.timedOut) }
    model.onSendText?("上海天气")
    await host.dialogueTurn?.value
    try check(model.dialogueOutput.contains("没拿到上海") && commands.gatewayAttempts == priorAttempts,
      "offline weather cannot become model guesses")
    host.conversation?.close()
    let cleared = await host.command("/ask 北京天气", localDialogue: true)
    try check(cleared.contains("可以吗") && commands.gatewayAttempts == priorAttempts, "close resets weather permission")
    _ = await host.command("/ask 取消", localDialogue: true)
    host.queryWeather = { query in query.cityName + String(query.day) + "中雨" }
    let riding = "明天去杭州骑车，雨衣占地方，值得带吗"
    try await enqueueAnswer("[[weather|杭州|1]]")
    let proposal = await host.command("/ask " + riding, localDialogue: true)
    try check(proposal.contains("杭州") && proposal.contains("可以吗") && host.cloudHistory.isEmpty,
      "model proposes an implicit forecast without authorizing it")
    try await enqueueAnswer("值得带，骑车腾不出手打伞。")
    let advice = await host.command("/ask 可以", localDialogue: true)
    let evidence = await commands.transport.requests.last
    let grounded = String(decoding: evidence?.body ?? Data(), as: UTF8.self)
    try check(grounded.contains(riding) && grounded.contains("杭州1中雨") && !grounded.contains("[[weather") &&
      advice.contains("腾不出手") && host.cloudHistory == [riding, advice], "original plan and forecast reach final inference")
    let recall = "还记得我刚才打算去哪里、怎么去吗？"
    try await enqueueAnswer("杭州，骑行。")
    let recalledTrip = await host.command("/ask " + recall, localDialogue: true)
    let tripRequest = await commands.transport.requests.last
    let context = String(decoding: tripRequest?.body ?? Data(), as: UTF8.self)
    try check(recalledTrip.contains("骑行") && context.contains(riding) && context.contains(recall)
      && context.contains(advice), "conversation recall uses actual prior trip and model answer")
    let beforePrivate = commands.gatewayAttempts
    for privateQuestion in ["你还记得我刚才的邮件吗", "还记得我保存的长期记忆吗", "你记得我的笔记吗", "你记得什么"] {
      _ = await host.command("/ask " + privateQuestion, localDialogue: true)
    }
    try check(beforePrivate == commands.gatewayAttempts, "stored memory and private requests remain local")
    try await enqueueAnswer("[[clock|Asia/Tokyo]]")
    try await enqueueAnswer("东京现在可以联系。")
    let tokyo = await host.command("/ask 这个时段适合给东京同事打电话吗", localDialogue: true)
    let timed = await commands.transport.requests.last
    try check(tokyo.contains("现在可以") && String(decoding: timed?.body ?? Data(), as: UTF8.self).contains("所问时区"),
      "model can request a time observation")
    let startAttempts = commands.gatewayAttempts
    try await enqueueAnswer("[[clock|local]]")
    try await enqueueAnswer("[[clock|local]]")
    let noLoop = await host.command("/ask 适合午休吗", localDialogue: true)
    try check(commands.gatewayAttempts == startAttempts + 2 && !noLoop.contains("[[") && noLoop.contains("当前时间"),
      "one tool round maximum with local fact on second-call failure")
    host.closeConversation()
    for question in ["你好", "每天看多久书比较合适", "天气预报是怎么做出来的"] {
      try await enqueueAnswer("模型按上下文回答了")
      let open = await host.command("/ask " + question, localDialogue: true)
      try check(open == "模型按上下文回答了", "ordinary speech delegates to model: " + question)
    }
    host.closeConversation()
    let canned = GatewayHTTPResponse(statusCode: 200,
      body: Data(#"{"choices":[{"message":{"content":"喝花茶吧"},"finish_reason":"stop"}]}"#.utf8))
    await commands.transport.enqueue(.success(canned))
    let cloud = await host.command("/ask 下午喝什么好", localDialogue: true)
    let sent = await commands.transport.requests
    let body = String(decoding: sent.last?.body ?? Data(), as: UTF8.self)
    try check(cloud == "喝花茶吧" && model.replySource == "FireAI · test-model", "gateway answer")
    try check(body.contains("小智") && body.contains("茉莉花茶") && !body.contains("电影")
      && !body.contains("同事") && !body.contains("别人"), "only relevant preference and persona")
    try check(host.cloudHistory.count == 2, "cloud history separate")
    _ = await host.command("/ask 你叫什么", localDialogue: true)
    _ = await host.command("/ask 我的密码", localDialogue: true)
    _ = await host.command("/ask 我的邮箱是 test@example.com", localDialogue: true)
    let count = await commands.transport.requests.count
    try check(count == sent.count, "identity and private requests stay local")
    model.change(\.shareCompanionContext, to: false)
    try await settle(host)
    try check(host.cloudHistory.isEmpty, "sharing change clears history")
    host.localTurns = ["本机上一轮", "仅保留在设备"]
    try check(host.cloudHistory.isEmpty, "local replies separate from shared history")
    await commands.transport.enqueue(.success(canned))
    _ = await host.command("/ask 晚上喝什么好", localDialogue: true)
    let last = await commands.transport.requests.last
    let plain = String(decoding: last?.body ?? Data(), as: UTF8.self)
    try check(!plain.contains("本机上一轮") && !plain.contains("仅保留在设备"), "local turns never sent to gateway")
    host.closeConversation()
    try check(host.localTurns.isEmpty, "close erases local dialogue context")
    try check(plain.contains("晚上") && !plain.contains("下午") && !plain.contains("小智")
      && !plain.contains("茉莉花茶") && host.cloudHistory.isEmpty, "question only")
    await commands.transport.enqueue(.success(GatewayHTTPResponse(statusCode: 401, body: Data())))
    commands.isAvailableForInference = true
    let deniedReply = await host.command("/ask 为什么会下雨", localDialogue: true)
    try check(deniedReply.contains("钥匙串"), "authorization failure gives specific recovery")
    await commands.transport.enqueue(.failure(.timedOut))
    commands.gatewayCredentialPending.send(true)
    let awaiting = await host.command("/ask 明天出发是否合适", localDialogue: true)
    try check(awaiting.contains("钥匙串授权") && commands.acquisitions == 0,
      "pending authorization never silently falls back to local guesses")
    commands.gatewayCredentialPending.send(false)
    commands.isAvailableForInference = false
    await commands.transport.enqueue(.failure(.timedOut))
    let timeoutReply = await host.command("/ask 价格与价值的区别", localDialogue: true)
    try check(timeoutReply.contains("超时"), "open knowledge questions are routed and timeout is explicit")
    host.showConversation()
    commands.pauseGateway = true
    model.onSendText?("推荐一道甜点")
    for _ in 0..<100 where !commands.gatewayWaiting { try await Task.sleep(for: .milliseconds(10)) }
    try check(commands.gatewayWaiting && host.dialogue.pending && !model.voiceActive, "typed request waiting")
    try await render(host, "thinking")
    try await clickHUD(250, 438)
    try check(!host.dialogue.pending && host.dialogue.turns.last?.answer == "已取消" &&
      !model.voiceActive, "cancel from header keeps typed history")
    await host.dialogueTurn?.value
    try check(!model.isBusy && model.dialogueOutput.isEmpty && !model.readingAloud, "cancel discards late reply")
    commands.pauseGateway = false
    model.onSendText?("你叫什么")
    await host.dialogueTurn?.value
    try check(model.dialogueOutput == "我是小智。" && host.dialogue.turns.count == 2, "next question recovers")
    host.conversation?.close()
    model.onForgetMemories?(Set(model.memoryItems.map(\.id)))
    try await settle(host)
    model.change(\.useFireAI, to: false)
    try await settle(host)
    commands.gatewaySettings = savedGateway
    commands.hasStoredGatewayKey = false
    let marker = "fixture blue cup"
    model.onCreateMemory?(marker)
    try await settle(host)
    guard let item = model.memoryItems.first, item.text == marker else { throw CheckFailure(name: "memory insert") }
    let recalled = await command("/ask 你记得什么")
    try check(recalled.contains(marker) && model.sessionIsLocalOnly, "local recall taints the session")
    model.onForgetMemories?([item.id])
    try await settle(host)
    try check(model.memoryItems.isEmpty && host.history.isEmpty, "forget clears host memory")
    let afterwards = await command("/ask 你记得什么")
    try check(!afterwards.contains(marker), "forgotten text stays absent")
    _ = await command("/cron 63 13 * * * invalid")
    try check(model.jobs.isEmpty, "reject malformed schedule")
    _ = await command("/cron 0 9 * * 1-5 tea")
    guard let job = model.jobs.first else { throw CheckFailure(name: "missing schedule") }
    let listed = await command("/cron")
    try check(listed.contains("tea") && model.jobs.count == 1 && host.scheduler == nil,
      "explicit recurring reminder saved with care off")
    model.change(\.proactiveCare, to: true)
    try await settle(host)
    try check(host.scheduler != nil, "care opt-in starts scheduler")
    model.onJobEnabledChanged?(job.id, false)
    try await settle(host)
    try check(host.scheduler == nil && model.jobs.first?.enabled == false, "last disabled job stops scheduler")
    model.onJobEnabledChanged?(job.id, true)
    try await settle(host)
    let lease = registry.beginRecordingLease(owner: "fixture")
    try check(!host.running && host.scheduler == nil && keys.registrations.isEmpty, "recording suspends work")
    registry.endRecordingLease(lease)
    try check(host.running && host.scheduler != nil, "successful restoration resumes scheduling")
    model.requestJevEnabled(true)
    try check(!model.jevEnabled, "consent is mandatory")
    model.jevAPIKeyDraft = "synthetic-only"
    model.useJevKey()
    try check(model.jevKeyConfigured && model.jevAPIKeyDraft.isEmpty, "in-memory key accepted")
    model.jevConsentRegion = .globalDefault
    model.requestJevEnabled(true)
    try check(model.jevEnabled && model.effectiveJevStatus == .localFallback,
      "private session remains local after explicit opt-in")
    model.changeJevRegion(.usOnly)
    try check(!model.jevEnabled && !model.jevKeyConfigured && host.engine == nil, "region change revokes key")
    let data = defaults.data(forKey: CompanionCoordinator.defaultsKey) ?? Data()
    try check(!data.isEmpty && data.range(of: Data("synthetic-only".utf8)) == nil, "key absent from preferences")
    guard let id = keys.registrations.first(where: { $0.value == expected })?.key, let trigger = keys.dispatch else {
      throw CheckFailure(name: "missing kill switch")
    }
    model.onVoiceEnabled?(true)
    try check(model.voiceActive, "active audio before emergency")
    let generation = host.generation
    try check(host.running && host.operation == nil && host.activeCommand == nil, "ready for cancellable work")
    await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
      host.perform { _ in
        started.resume()
        try await Task.sleep(for: .seconds(10))
      }
    }
    let pending = host.operation
    let start = ProcessInfo.processInfo.systemUptime
    trigger(id)
    let stopped = ProcessInfo.processInfo.systemUptime
    let millis = (stopped - start) * 1000
    try check(sessions.last?.stopped == true && !model.voiceActive && host.conversation == nil,
      "shortcut drains voice synchronously")
    try check(millis < 300, "synchronous stop under 300 ms")
    try check(generation != host.generation && model.isEmergencyStopLatched &&
      host.scheduler == nil && commands.onCompanionCommand == nil && !host.running, "shortcut stops synchronously")
    try check(pending?.isCancelled == true && host.avatar == nil && avatar.state.activeTimerCount == 0 &&
      avatar.state.panelCount == 0 && host.reminder == nil, "stop cancels work and clears panels")
    try check(!model.canResumeAfterStop && host.operation != nil, "resume blocked before drain")
    model.onResumeAfterStop?()
    try check(model.isEmergencyStopLatched && !host.running, "early resume ignored")
    try await settle(host)
    let drainMillis = (ProcessInfo.processInfo.systemUptime - stopped) * 1000
    try check(model.canResumeAfterStop && model.jobs.isEmpty, "resume gated on drain")
    model.onResumeAfterStop?()
    try await settle(host)
    try check(host.running && model.jobs.count == 1, "same-process resume")
    _ = await command("/cron 10 9 * * 1-5 stale")
    try check(model.jobs.count == 1, "old command callback cannot mutate a new generation")
    model.requestEmergencyStop()
    try await settle(host)
    host.shutdown()
    try check(keys.registrations.isEmpty, "shutdown unregisters shortcut")
    let restored = newHost(root)
    try check(restored.model.isEmergencyStopLatched && !restored.running &&
      restored.scheduler == nil && commands.onCompanionCommand == nil, "restart never clears stop")
    restored.model.onResumeAfterStop?()
    try await settle(restored)
    try check(restored.running && restored.model.sessionIsLocalOnly && restored.model.jobs.first?.id == job.id,
      "explicit resume restores job and privacy boundary")
    let restarted = await commands.onCompanionCommand?("/ask 你是谁")
    try check(restarted == "我是小智。" && restored.spokenName == "小智", "identity survives host restart")
    let usageKey = CompanionCoordinator.defaultsKey + ".usage"
    let counts = defaults.dictionary(forKey: usageKey) ?? [:]
    try check(restored.model.usage.privateSessionFallbacks >= 2 &&
      restored.model.usage == model.usage, "monthly counters survive restart")
    try check(Set(counts.keys) == ["month", "input", "cost", "private", "secret", "timeout", "offline"]
      && counts.values.allSatisfy { $0 is NSNumber }, "aggregate numbers only")
    defaults.set(["month": 199901, "private": 999], forKey: usageKey)
    restored.refreshUsage()
    try check(restored.model.usage == .init(), "prior month excluded")
    restored.model.onDeleteJob?(job.id)
    try await settle(restored)
    try check(restored.model.jobs.isEmpty && restored.scheduler == nil, "delete last reminder")
    let outer = registry.beginRecordingLease(owner: "outer")
    let inner = registry.beginRecordingLease(owner: "inner")
    registry.endRecordingLease(inner)
    try check(!restored.running && keys.registrations.isEmpty, "nested lease still suspends both keys")
    keys.denyWake = true
    registry.endRecordingLease(outer)
    try check(restored.running && restored.hotKey.isRegistered && !restored.wakeHotKey.isRegistered
      && !restored.model.wakeShortcutRegistered && restored.model.wakeShortcutNotice != nil,
      "wake restore conflict leaves emergency key working and provides fallback")
    try check(!restored.model.voiceShortcutRegistered && restored.model.voiceShortcutNotice != nil,
      "direct voice conflict reported without starting capture")
    keys.denyWake = false
    let failed = registry.beginRecordingLease(owner: "fixture")
    keys.deny = true
    registry.endRecordingLease(failed)
    try await settle(restored)
    try check(restored.model.isEmergencyStopLatched && !restored.running, "failed restoration latches stop")
    restored.model.requestEnabled(false)
    try await settle(restored)
    try check(!restored.model.isEnabled && restored.avatar == nil && restored.scheduler == nil &&
      keys.registrations.isEmpty && commands.onCompanionCommand == nil, "disable tears down")
    keys.deny = false
    defaults.removeObject(forKey: CompanionCoordinator.defaultsKey)
    let rapid = newHost(root)
    rapid.model.requestEnabled(true)
    try await settle(rapid)
    if rapid.model.isEmergencyStopLatched {
      rapid.model.onResumeAfterStop?()
      try await settle(rapid)
    }
    try check(rapid.running, "opt-in after explicit stop recovery")
    let oldKill = rapid.config.shortcut
    let duplicate = rapid.wakeHotKey.register(shortcut: oldKill) {}
    try check(!duplicate && rapid.hotKey.isRegistered && rapid.wakeHotKey.isRegistered,
      "wake cannot replace kill switch")
    let voicePriority = rapid.hotKey.register(shortcut: CompanionCoordinator.defaultVoiceShortcut) {}
    try check(voicePriority && !rapid.voiceHotKey.isRegistered && rapid.hotKey.isRegistered,
      "safety hotkey takes priority over direct voice")
    let priority = rapid.hotKey.register(shortcut: CompanionCoordinator.defaultWakeShortcut) {}
    try check(priority && rapid.hotKey.isRegistered && !rapid.wakeHotKey.isRegistered,
      "kill switch can take priority over wake")
    rapid.model.requestEnabled(false)
    rapid.model.requestEnabled(true)
    try await settle(rapid)
    try check(rapid.running && keys.registrations.count == 3, "disable and rapid re-enable")
    rapid.model.requestEnabled(false)
    try await settle(rapid)
    let futureJobs = Data(#"{"schemaVersion":999,"jobs":[]}"#.utf8)
    for (name, bytes) in [("future", futureJobs), ("malformed", Data("{".utf8))] {
      defaults.removeObject(forKey: CompanionCoordinator.defaultsKey)
      let path = root.appendingPathComponent(name, isDirectory: true)
      try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      let badSchedule = path.appendingPathComponent("schedules.json")
      try bytes.write(to: badSchedule)
      let quarantined = newHost(path)
      quarantined.model.requestEnabled(true)
      try await settle(quarantined)
      let rejected = quarantined.model.isEmergencyStopLatched && !quarantined.running
      try check((rejected || quarantined.model.scheduleNotice != nil) && quarantined.scheduler == nil &&
        quarantined.model.jobs.isEmpty, "\(name) schedules stay quarantined")
      _ = await commands.onCompanionCommand?("/cron 0 7 * * 1-5 invalid")
      try check(try Data(contentsOf: badSchedule) == bytes, "\(name) schedule quarantine preserves original bytes")
      quarantined.model.requestEnabled(false)
      try await settle(quarantined)
    }
    let badRoot = root.appendingPathComponent("unused")
    var future = CompanionCoordinator.Configuration()
    future.schemaVersion = 999
    future.enabled = true
    for (name, bad) in [("malformed", Data("{".utf8)), ("future", try JSONEncoder().encode(future))] {
      defaults.set(bad, forKey: CompanionCoordinator.defaultsKey)
      let broken = newHost(badRoot)
      broken.model.requestEnabled(true)
      try check(!broken.model.isEnabled && broken.invalidConfiguration && keys.registrations.isEmpty &&
        !FileManager.default.fileExists(atPath: badRoot.path) &&
        defaults.data(forKey: CompanionCoordinator.defaultsKey) == bad, "\(name) preferences preserved")
      broken.shutdown()
    }
    registry.shutdown()
    try check(commands.acquisitions == 0, "no local model lease")
    let report: [String: Any] = ["result": "PASS", "assertions": assertions,
      "wakeDispatchMilliseconds": wakeMilliseconds, "renameMilliseconds": renameMillis, "identityMilliseconds": identityMillis,
      "stopMilliseconds": millis, "observedDrainMilliseconds": drainMillis,
      "hiddenTicks": hiddenTicks, "observedWorkingTicks": visibleTicks]
    print(String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
  }
}
"""


def declaration(app, file, start):
    source = (app / file).read_text()
    offset = source.index(start)
    return source[offset : source.index("\n}", offset) + 2] + "\n"


def main():
    root = Path(__file__).resolve().parents[1]
    app = root / "Apps/MacDevPilot"
    core = root / "Packages/DevPilotCore"
    companion = sorted(app.glob("Companion*.swift")) + sorted(
        (core / "Sources/DevPilotCore").glob("Companion*.swift")
    )
    forbidden = (
        "CGEvent.tapCreate", "AXUIElement", "CGWindowListCreateImage", "addGlobalMonitorForEvents",
        "NSAppleScript", "AXIsProcessTrusted", "URLSession",
    )
    for path in companion:
        content = path.read_text()
        for token in forbidden:
            if token in content:
                raise RuntimeError(f"Forbidden API {token} in {path.name}")
    products = core / ".build/out/Products/Debug"
    headers = core / ".build/checkouts/Yams/Sources/CYaml/include"
    library = products / "libDevPilotCore.a"
    if not library.is_file():
        raise SystemExit("Run DevPilotCore swift test before the companion runtime harness.")
    sources = [
        app / f"{name}.swift"
        for name in (
            "DevPilotAppearance", "CompanionAvatar", "CompanionSettingsView",
            "CompanionMaidView", "CompanionStudio", "CompanionDuplexVoice", "CompanionConversation",
            "CompanionCoordinator", "CompanionActions", "GlobalHotKeyRegistry", "ClipboardHotKey",
        )
    ]
    # Include the exact interfaces needed by GlobalHotKeyRegistry, without the
    # camera detector, service coordinator or full Settings window graph.
    support = declaration(
        app, "SmartBreakDetectors.swift", "@MainActor\nprotocol SmartBreakHotKeyControlling"
    ) + declaration(
        app, "SettingsWindowController.swift", "@MainActor\nfinal class HotKeyRecordingLeaseCoordinator"
    )
    support += declaration(
        app, "AlfredCommandCoordinator.swift", "@MainActor\nprivate final class SessionGatewayCredentials"
    )
    with tempfile.TemporaryDirectory(prefix="devpilot-companion-runtime-") as directory:
        stage = Path(directory).resolve()
        source = stage / "RuntimeHarness.swift"
        source.write_text(HARNESS + support)
        executable = stage / "RuntimeHarness"
        portrait = app / "Assets.xcassets/Xingli.imageset/Xingli.png"
        hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources + [source, portrait]}
        core_hash = hashlib.sha256(library.read_bytes()).hexdigest()
        subprocess.run(
            [
                "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                "-warnings-as-errors", "-parse-as-library", "-target", platform.machine() + "-apple-macos14.0",
                "-I", str(products), "-L", str(products), "-lDevPilotCore", "-lsqlite3",
                "-I", str(headers), "-Xcc", "-fmodule-map-file=" + str(headers / "module.modulemap"),
                *map(str, sources), str(source), "-o", str(executable),
            ],
            check=True,
            cwd=stage,
            timeout=180,
        )
        result = subprocess.run(
            [str(executable), str(stage / "companion"), str(portrait)], text=True, stdout=subprocess.PIPE,
            cwd=stage, timeout=60, env={**os.environ, "HOME": str(stage), "CFFIXED_USER_HOME": str(stage)},
        )
        if result.returncode:
            print(result.stdout)
            result.check_returncode()
        report = json.loads(result.stdout)
        if report["result"] != "PASS" or not report["assertions"]:
            raise RuntimeError("Companion runtime checks did not pass.")
        report["scannedFiles"] = [p.name for p in companion]
        report["forbiddenAPIs"] = forbidden
        report["sourceSHA256"] = hashes
        report["coreLibrarySHA256"] = core_hash
        if hashlib.sha256(library.read_bytes()).hexdigest() != core_hash:
            raise RuntimeError("Core library changed during verification. Run again.")
        if any(hashlib.sha256(p.read_bytes()).hexdigest() != hashes[p.name] for p in sources + [portrait]):
            raise RuntimeError("Host sources changed during verification. Run again.")
        print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
