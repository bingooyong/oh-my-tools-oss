import AppKit
import Combine
import DevPilotCore
import Foundation
import SwiftUI

private enum HarnessError: Error { case failed(String) }

@MainActor
private final class HarnessLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}

@main
private struct NativeAlfredHarness {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AlfredHarnessDelegate()
    app.delegate = delegate
    DispatchQueue.global().asyncAfter(deadline: .now() + 90) { exit(70) }
    app.run()
    withExtendedLifetime(delegate) {}
  }
}

@MainActor
private final class AlfredHarnessDelegate: NSObject, NSApplicationDelegate {
  private let suite = "test.devpilot.alfred." + UUID().uuidString
  private var output: URL!
  private var assertions: [String] = []
  private var report: [String: Any] = [:]
  private var cancellables = Set<AnyCancellable>()
  private var tempRoot: URL?

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard CommandLine.arguments.count >= 2 else { exit(64) }
    output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    Task {
      do {
        try await runAll()
        report["result"] = "PASS"
        report["assertions"] = assertions
        try writeReport()
      } catch {
        report["result"] = "FAIL"
        report["error"] = String(describing: error)
        report["assertions"] = assertions
        try? writeReport()
      }
      if let tempRoot { try? FileManager.default.removeItem(at: tempRoot) }
      UserDefaults.standard.removePersistentDomain(forName: suite)
      NSApplication.shared.terminate(nil)
    }
  }

  private func verifyLiveRouting(_ panel: QuickCommandPanelController) throws {
    let liveQuery = panel.onLiveQueryChange
    let primary = panel.onExecutePrimary
    let search = panel.onSearch
    let submit = panel.onTargetSubmit
    defer {
      panel.onLiveQueryChange = liveQuery
      panel.onExecutePrimary = primary
      panel.onSearch = search
      panel.onTargetSubmit = submit
    }

    var deliveries: [QuickCommandRoute] = []
    var executions = 0
    var locked = false
    panel.onLiveQueryChange = { mode, text, clipboardLocked in
      deliveries.append(QuickCommandRoute(mode: mode, remainder: text))
      locked = clipboardLocked
      liveQuery(mode, text, clipboardLocked)
    }
    panel.onExecutePrimary = { _, _, _ in
      executions += 1
      return nil
    }
    panel.onSearch = { _ in executions += 1 }
    panel.onTargetSubmit = { _ in executions += 1 }

    let cases: [(String, QuickCommandMode, String, Bool)] = [
      ("/find ", .fileSearch, "invoice.pdf", false),
      ("/find ", .fileSearch, "/svc demo", false),
      ("@bot ", .bot(""), "整理这段文本", false),
      ("", .clipboardSearch, "/etc/hosts", false),
      ("/wf ", .workflow, "普通任务文本", false),
      ("", .clipboardSearch, "/svc demo", true),
    ]
    for (prefix, mode, text, clipboardLocked) in cases {
      panel.applyInputText(prefix)
      if clipboardLocked { panel.forceClipboardSearch() }
      let editor = try require(panel.window?.firstResponder as? NSTextView, "command editor")
      deliveries.removeAll()
      editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
      try check(
        panel.mode == mode && editor.string == text && locked == clipboardLocked
          && deliveries == [QuickCommandRoute(mode: mode, remainder: text)] && executions == 0,
        "live \(mode.title) query \(text) delivered once without submitting")
    }
  }

  private func runAll() async throws {
    let defaults = try require(UserDefaults(suiteName: suite), "isolated defaults")
    defaults.removePersistentDomain(forName: suite)

    let fsStore = FileSearchPreferencesStore(preferences: defaults)
    let gwStore = GatewayPreferencesStore(preferences: defaults)
    let hkStore = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    let coordinator = AlfredCommandCoordinator(
      fileSearchStore: fsStore, gatewayStore: gwStore, hotKeyStore: hkStore)
    let panel = QuickCommandPanelController()
    coordinator.$commandFlags.sink { panel.updateFeatureFlags($0) }.store(in: &cancellables)
    panel.onClose = { coordinator.closePanel() }
    panel.hudState.onClearStream = { coordinator.clearStreamDrawer() }
    coordinator.start()
    try check(
      !coordinator.commandFlags.fileSearchEnabled && !coordinator.commandFlags.workflowEnabled,
      "file and workflow commands default to off")
    try check(
      coordinator.hotKeySettings.enabled
        && coordinator.hotKeySettings.shortcut == .defaultQuickCommand
        && coordinator.hotKeySettings.shortcut.displayTitle == "⌥Space",
      "Quick Command Workbench defaults to enabled Option+Space (⌥Space) global hotkey")

    // Bind HUD state exactly as MacDevPilotApp does
    coordinator.$candidates.sink { panel.hudState.candidates = $0 }.store(in: &cancellables)
    coordinator.$selectedIndex.sink { panel.hudState.selectedIndex = $0 }.store(in: &cancellables)
    coordinator.$statusBanner.sink { panel.hudState.statusBanner = $0 }.store(in: &cancellables)
    coordinator.$streamTitle.sink { panel.hudState.streamTitle = $0 }.store(in: &cancellables)
    coordinator.$streamOutput.sink { panel.hudState.streamOutput = $0 }.store(in: &cancellables)
    coordinator.$isStreaming.sink { panel.hudState.isStreaming = $0 }.store(in: &cancellables)
    coordinator.$streamError.sink { panel.hudState.streamError = $0 }.store(in: &cancellables)
    panel.onLiveQueryChange = { mode, text, locked in
      coordinator.updateLiveInput(mode: mode, text: text, clipboardLocked: locked)
    }
    panel.onExecutePrimary = { idx, mode, rawText in
      coordinator.executePrimary(at: idx, mode: mode, rawText: rawText)
    }

    // 1. Empty state HUD catalog
    panel.show()
    try await Task.sleep(for: .milliseconds(150))
    try check(
      panel.hudState.candidates.count >= 12, "empty HUD shows full built-in command catalog")
    if let win = panel.window { try capture(win, name: "hud-catalog.png") }

    // 2. Inline built-in tools: b64, pwd, calc, tr
    panel.applyInputText("b64 MacDevPilot")
    try await Task.sleep(for: .milliseconds(80))
    try check(
      panel.hudState.candidates.first?.copyValue == "TWFjRGV2UGlsb3Q=",
      "inline b64 produces exact Base64 candidate")

    panel.applyInputText("= 1024 * 768")
    try await Task.sleep(for: .milliseconds(80))
    try check(
      panel.hudState.candidates.first?.copyValue == "786432"
        && panel.hudState.candidates.contains { $0.id == "calc.hex" && $0.copyValue == "0xC0000" },
      "inline calculator computes decimal and hex candidates")

    panel.applyInputText("pwd 20")
    try await Task.sleep(for: .milliseconds(120))
    try check(
      panel.hudState.candidates.count == 4
        && panel.hudState.candidates.allSatisfy { $0.isSecretTransient },
      "pwd generates 4 CSPRNG transient secret candidates")
    if let win = panel.window { try capture(win, name: "hud-tools-pwd.png") }

    // Verify transient + concealed pasteboard markers on an isolated named pasteboard
    let namedBoard = NSPasteboard(
      name: NSPasteboard.Name("test.devpilot.transient.\(UUID().uuidString)"))
    defer { namedBoard.releaseGlobally() }
    let copied = SystemClipboardPasteboard.writeTransient(
      "TestSecret#12345", concealed: true, board: namedBoard)
    let types = Set((namedBoard.pasteboardItems?.first?.types ?? []).map(\.rawValue))
    try check(
      copied
        && types.contains(SystemClipboardPasteboard.transientType.rawValue)
        && types.contains(SystemClipboardPasteboard.concealedType.rawValue)
        && types.contains(SystemClipboardPasteboard.restoreMarkerType.rawValue),
      "transient secret copy sets transient, concealed, and self-write marker types")

    // 3. Real isolated File Search fixture (/var alias + .env hard exclusion)
    let fixture = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-alfred-harness-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
    tempRoot = fixture
    let rootDir = fixture.appendingPathComponent("A")
    let secondDir = fixture.appendingPathComponent("B")
    try FileManager.default.createDirectory(
      at: rootDir.appendingPathComponent("Docs/子目录"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: secondDir.appendingPathComponent("Docs"), withIntermediateDirectories: true)
    try Data().write(to: rootDir.appendingPathComponent("Docs/a.txt"))
    try Data().write(to: rootDir.appendingPathComponent("Docs/子目录/deep.txt"))
    try Data().write(to: secondDir.appendingPathComponent("Docs/b.txt"))
    try Data("hello".utf8).write(to: rootDir.appendingPathComponent("README.md"))
    try Data("notes".utf8).write(to: rootDir.appendingPathComponent("architecture-plan.md"))
    try Data("SECRET=1".utf8).write(to: rootDir.appendingPathComponent(".env"))
    try Data("KEY".utf8).write(to: rootDir.appendingPathComponent("server.pem"))

    coordinator.authorizeFileSearchRoot(url: rootDir)
    panel.applyInputText("/find md")
    try check(
      fsStore.roots.isEmpty && panel.mode == .clipboardSearch,
      "disabled mode rejects root access and keeps literal search")
    coordinator.setFileSearchEnabled(true)
    coordinator.authorizeFileSearchRoot(url: rootDir)
    panel.applyInputText("/find md")
    try check(panel.mode == .fileSearch, "file search mode entered")
    try await waitFor("file search finds authorized files") {
      let names = panel.hudState.candidates.compactMap { $0.fileResult?.displayName }
      return names.contains("README.md") && names.contains("architecture-plan.md")
    }
    panel.applyInputText("/find /")
    try await waitFor("root navigation excludes .env and .pem") {
      let names = panel.hudState.candidates.compactMap { $0.fileResult?.displayName }
      return names.contains("Docs") && !names.contains(".env") && !names.contains("server.pem")
    }
    if let win = panel.window { try capture(win, name: "hud-filesearch.png") }

    let rootID = try require(fsStore.roots.first?.id, "saved root")
    coordinator.authorizeFileSearchRoot(url: secondDir)
    let secondID = try require(fsStore.roots.first { $0.id != rootID }?.id, "second root")
    panel.applyInputText("/find Docs")
    try await waitFor("both authorized roots return Docs") {
      coordinator.candidates.filter { $0.fileResult?.relativePath == "Docs" }.count == 2
    }
    let docsIndex = try require(
      coordinator.candidates.firstIndex {
        $0.fileResult?.rootID == rootID && $0.fileResult?.relativePath == "Docs"
      }, "first Docs")
    let navigation = try require(
      coordinator.executePrimary(at: docsIndex, mode: .fileSearch, rawText: "Docs"), "navigation")
    panel.applyInputText(navigation)
    try await waitFor("directory navigation lists only immediate children of the selected root") {
      let files = coordinator.candidates.compactMap(\.fileResult)
      return Set(files.map(\.displayName)) == ["a.txt", "子目录"]
        && files.allSatisfy { $0.rootID == rootID }
    }
    coordinator.revokeFileSearchRoot(id: secondID)
    let restored = AlfredCommandCoordinator(
      fileSearchStore: FileSearchPreferencesStore(preferences: defaults), gatewayStore: gwStore,
      hotKeyStore: hkStore)
    restored.start()
    try check(restored.rootStates.first?.id == rootID, "saved root restores the original ID")
    restored.revokeFileSearchRoot(id: rootID)
    try check(
      FileSearchPreferencesStore(preferences: defaults).roots.isEmpty, "revocation survives restart"
    )
    restored.shutdown()
    coordinator.revokeFileSearchRoot(id: rootID)
    try check(
      coordinator.candidates.allSatisfy { $0.fileResult == nil },
      "revoke clears visible results immediately")

    // 4. Deterministic Workflow execution inside HUD
    coordinator.setWorkflowEnabled(true)
    try verifyLiveRouting(panel)
    let preset = try require(
      coordinator.workflowPresets.first { $0.commandAlias == "json" }, "json preset")
    coordinator.runWorkflowPreset(preset, input: "{}", inHUD: true)
    try check(
      coordinator.runningWorkflowID == nil && coordinator.approvedWorkflowIDs.isEmpty,
      "run cannot grant its own permission")
    await coordinator.approveWorkflowPreset(preset)
    coordinator.runWorkflowPreset(preset, input: "", inHUD: true)
    try check(coordinator.runningWorkflowID == nil, "empty input never reads clipboard")
    panel.applyInputText(#"/wf json {"b":2,"a":1}"#)
    try check(
      panel.mode == .workflow && coordinator.candidates.first?.id == "wf.run.\(preset.id)",
      "workflow panel routes the alias to the approved preset")
    _ = coordinator.executePrimary(at: 0, mode: .workflow, rawText: #"json {"b":2,"a":1}"#)
    try await waitFor("workflow preset updates HUD stream drawer and run history") {
      coordinator.streamOutput.contains("\"a\" : 1") && !coordinator.workflowRunHistory.isEmpty
    }
    if let win = panel.window { try capture(win, name: "hud-workflow.png") }

    let ownedWindow = try require(panel.window, "workflow panel")
    let resign = Notification(name: NSWindow.didResignKeyNotification, object: ownedWindow)
    panel.isChoosingDirectory = { true }
    panel.windowDidResignKey(resign)
    try check(panel.window === ownedWindow, "directory picker keeps the command panel alive")
    panel.isChoosingDirectory = { false }
    coordinator.runWorkflowPreset(preset, input: "{}", inHUD: true)
    panel.windowDidResignKey(resign)
    try check(
      panel.window == nil && coordinator.runningWorkflowID == nil && coordinator.candidates.isEmpty,
      "focus loss closes the panel and cancels its workflow synchronously")
    panel.show()
    try await Task.sleep(for: .milliseconds(100))
    try check(
      panel.mode == .clipboardSearch && panel.hudState.streamOutput.isEmpty
        && panel.hudState.streamTitle == nil && coordinator.candidates.count >= 12,
      "reopened panel discards previous input and late workflow output")

    coordinator.revokeWorkflowPreset(preset)
    coordinator.runWorkflowPreset(preset, input: "{}", inHUD: true)
    try check(
      coordinator.runningWorkflowID == nil && coordinator.approvedWorkflowIDs.isEmpty,
      "revoked workflows stay disabled")

    var draft = StoredGatewaySettings(
      baseURL: "https://first.example.invalid", modelID: "demo", trustClass: .publicCloud)
    func save(_ key: String?) -> Bool {
      coordinator.saveGatewayConfiguration(
        updated: draft, newAPIKey: key, youdaoAppKey: nil, youdaoAppSecret: nil)
    }
    try check(
      save("test-only-placeholder") && coordinator.hasStoredGatewayKey,
      "session credential configured")
    let persisted = try require(
      defaults.data(forKey: GatewayPreferencesStore.storageKey), "settings")
    try check(
      !String(decoding: persisted, as: UTF8.self).contains("test-only-placeholder"),
      "session key excluded from preferences")
    draft.baseURL = "http://invalid.example.invalid"
    try check(
      !save(nil) && coordinator.hasStoredGatewayKey, "invalid draft retains old configuration")
    draft.baseURL = "https://second.example.invalid"
    coordinator.discoveredModels = ["old"]
    try check(
      save(nil) && !coordinator.hasStoredGatewayKey && coordinator.discoveredModels.isEmpty,
      "endpoint change drops model list and credential")
    var resets = 0
    coordinator.gatewayCredentialsCleared.sink { resets += 1 }.store(in: &cancellables)
    coordinator.clearGatewayCredentials()
    coordinator.clearGatewayCredentials()
    try check(resets == 2, "session reset clears unsaved drafts even without stored keys")
    var history = GatewayConversation()
    for turn in 1...20 {
      history = try AlfredCommandCoordinator.pendingBotTurn(history: history, prompt: "q\(turn)")
      history.append(try OpenAIChatMessage(role: "assistant", content: "a\(turn)"))
    }
    let pending = try AlfredCommandCoordinator.pendingBotTurn(history: history, prompt: "q21")
    try check(
      pending.messages.first?.role == "system" && pending.messages[1].content == "q2"
        && pending.messages.last?.content == "q21" && pending.messages.count == 40
        && history.messages.last?.content == "a20" && history.messages.count == 41,
      "turn 21 preserves the system prompt and trims history before sending without committing")

    // 5. Native Dictionary L0 translation check
    panel.applyInputText("tr apple")
    try await Task.sleep(for: .milliseconds(120))
    try check(
      !panel.hudState.candidates.isEmpty,
      "translation query renders L0/gateway candidates cleanly")

    coordinator.streamTitle = "翻译"
    coordinator.streamOutput = "苹果"
    panel.hudState.onCopyStream = { output in
      _ = SystemClipboardPasteboard.writeTransient(output, concealed: false, board: namedBoard)
    }
    panel.hudState.copyStreamOutput()
    try check(namedBoard.string(forType: .string) == "苹果", "drawer copies translation output")
    panel.hudState.onClearStream?()
    try check(
      coordinator.streamTitle == nil && panel.hudState.streamOutput.isEmpty,
      "collapsing the drawer clears the shared output")

    panel.close()
    try check(panel.window == nil, "QuickCommandPanel closes synchronously cleanly")

    // 6. Render Settings with all 3 new panes (left sidebar navigation rail, 920x680)
    let settings = SettingsWindowController(
      preferences: MaintenancePreferencesStore(preferences: defaults),
      login: LoginItemModel(controller: HarnessLogin()),
      portsPreferences: PortsPreferencesStore(preferences: defaults),
      fileSearchSettingsBuilder: { AnyView(FileSearchSettingsView(coordinator: coordinator)) },
      workflowSettingsBuilder: { AnyView(WorkflowSettingsView(coordinator: coordinator)) },
      gatewaySettingsBuilder: { AnyView(GatewaySettingsView(coordinator: coordinator)) })

    settings.showPane(.fileSearch)
    try await Task.sleep(for: .milliseconds(150))
    if let w = settings.window {
      try check(
        Int(w.contentRect(forFrameRect: w.frame).width.rounded()) == 920,
        "expanded settings uses 920pt width with sidebar")
      try capture(w, name: "settings-file-search.png")
    }
    settings.showPane(.workflow)
    try await Task.sleep(for: .milliseconds(120))
    if let w = settings.window { try capture(w, name: "settings-workflow.png") }

    settings.showPane(.gateway)
    try await Task.sleep(for: .milliseconds(120))
    if let w = settings.window { try capture(w, name: "settings-gateway.png") }

    settings.window?.close()
    coordinator.shutdown()
  }

  private func waitFor(_ label: String, condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    try check(condition(), label)
  }

  private func capture(_ window: NSWindow, name: String) throws {
    let view = try require(window.contentView, "content view")
    view.layoutSubtreeIfNeeded()
    let bitmap = try require(view.bitmapImageRepForCachingDisplay(in: view.bounds), "bitmap")
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = try require(bitmap.representation(using: .png, properties: [:]), "PNG")
    try data.write(to: output.appendingPathComponent(name))
  }

  private func check(_ condition: Bool, _ label: String) throws {
    guard condition else { throw HarnessError.failed(label) }
    assertions.append(label)
  }

  private func require<T>(_ value: T?, _ label: String) throws -> T {
    guard let value else { throw HarnessError.failed(label) }
    return value
  }

  private func writeReport() throws {
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      .write(to: output.appendingPathComponent("result.json"))
  }
}
