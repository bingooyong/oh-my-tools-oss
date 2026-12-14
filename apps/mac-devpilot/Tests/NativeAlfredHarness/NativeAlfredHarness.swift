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

@MainActor
private final class HarnessHotKey: SmartBreakHotKeyControlling {
  private(set) var shortcut: SmartBreakShortcut?
  private(set) var trigger: (@MainActor () -> Void)?
  weak var conflictsWith: HarnessHotKey?
  var isRegistered: Bool { trigger != nil }
  var registrationError: String?

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    if conflictsWith?.shortcut == shortcut {
      registrationError = "全局快捷键 \(shortcut.displayTitle) 已被 DevPilot 的其他功能使用。"
      return false
    }
    registrationError = nil
    self.shortcut = shortcut
    trigger = onTrigger
    return true
  }

  func unregister() {
    shortcut = nil
    trigger = nil
  }
}

@MainActor
private final class HarnessClipboardKey: ClipboardHotKeyRegistering {
  let otherKeys: [HarnessHotKey]

  init(_ otherKeys: [HarnessHotKey]) { self.otherKeys = otherKeys }

  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    guard let shortcut else { return .disabled }
    let inUse = otherKeys.contains { $0.shortcut?.displayTitle == shortcut.displayName }
    return inUse ? .conflict : .registered
  }

  func stop() {}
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

  private func verifyShortcutUpgrade(
    _ defaults: UserDefaults, workbench: SmartBreakShortcut, file: SmartBreakShortcut
  ) throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    let fs = FileSearchPreferencesStore(preferences: defaults)
    fs.commandFlags = PanelFeatureFlags(fileSearchEnabled: true, workflowEnabled: false)
    let fileStore = QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults)
    try fileStore.save(QuickCommandHotKeySettings(shortcut: file))
    struct LegacyEnvelope: Encodable {
      let schemaVersion = 1
      let settings: QuickCommandHotKeySettings
    }
    let old = LegacyEnvelope(settings: QuickCommandHotKeySettings(shortcut: workbench))
    defaults.set(
      try JSONEncoder().encode(old), forKey: QuickCommandHotKeyPreferencesStore.storageKey)
    let fileKey = HarnessHotKey()
    let workbenchKey = HarnessHotKey()
    fileKey.conflictsWith = workbenchKey
    workbenchKey.conflictsWith = fileKey
    let commands = AlfredCommandCoordinator(
      fileSearchStore: fs, gatewayStore: GatewayPreferencesStore(preferences: defaults),
      hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
      hotKeyController: workbenchKey, fileSearchHotKeyStore: fileStore,
      fileSearchHotKeyController: fileKey,
      workflowDocumentStore: WorkflowDocumentStore(defaults: defaults))
    let clipboard = ClipboardController(
      directory: output.appendingPathComponent("unused-clipboard"), defaults: defaults,
      hotKey: HarnessClipboardKey([workbenchKey, fileKey]), automaticMonitoring: false)
    defer {
      clipboard.shutdown()
      commands.shutdown()
    }
    startPanelControllers(clipboard: clipboard, commands: commands)
    try check(fileKey.shortcut == file, "file keeps \(file.displayTitle) after upgrade")
    if file != .defaultQuickCommand {
      try check(
        clipboard.hotKeyStatus == .conflict && clipboard.activeShortcut == nil
          && workbenchKey.shortcut == commands.hotKeySettings.shortcut,
        "custom ⌘1 wins over the new clipboard default with file shortcut \(file.displayTitle)")
      return
    }
    try check(
      !workbenchKey.isRegistered && commands.hotKeyErrorMessage != nil
        && clipboard.activeShortcut == .defaultClipboard,
      "a migrated workbench shortcut cannot take the custom file shortcut")
    commands.setHotKeyRecording(true)
    commands.setHotKeyRecording(false)
    try check(
      fileKey.shortcut == .defaultQuickCommand && !workbenchKey.isRegistered,
      "ending recording preserves the custom file shortcut after a migration conflict")
    commands.setFileSearchEnabled(false)
    commands.saveHotKeySettings(QuickCommandHotKeySettings())
    try check(
      workbenchKey.shortcut == .defaultQuickCommand && commands.hotKeyErrorMessage == nil,
      "workbench default can be retried after resolving a migration conflict")
    commands.setFileSearchEnabled(true)
    try check(
      workbenchKey.isRegistered && !fileKey.isRegistered,
      "enabling search cannot displace an active workbench shortcut")
    commands.setFileSearchHotKeyRecording(true)
    commands.setFileSearchHotKeyRecording(false)
    try check(
      workbenchKey.isRegistered && !fileKey.isRegistered,
      "cancelling recording preserves the current owner even when startup priority differs")
  }

  private func runAll() async throws {
    let defaults = try require(UserDefaults(suiteName: suite), "isolated defaults")
    defaults.removePersistentDomain(forName: suite)
    let digit = SmartBreakShortcut(keyCode: 18, command: true, shift: false)
    let legacy = SmartBreakShortcut(keyCode: 49, command: false, shift: false, option: true)
    try verifyShortcutUpgrade(defaults, workbench: digit, file: .defaultFileSearch)
    try verifyShortcutUpgrade(defaults, workbench: legacy, file: digit)
    try verifyShortcutUpgrade(defaults, workbench: legacy, file: .defaultQuickCommand)

    let fsStore = FileSearchPreferencesStore(preferences: defaults)
    let gwStore = GatewayPreferencesStore(preferences: defaults)
    let hkStore = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    let workflowStore = WorkflowDocumentStore(defaults: defaults)
    let board = NSPasteboard(name: .init(suite))
    defer { board.releaseGlobally() }
    let fileKey = HarnessHotKey()
    let workbenchKey = HarnessHotKey()
    fileKey.conflictsWith = workbenchKey
    workbenchKey.conflictsWith = fileKey
    let coordinator = AlfredCommandCoordinator(
      fileSearchStore: fsStore, gatewayStore: gwStore, hotKeyStore: hkStore,
      hotKeyController: workbenchKey, fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      fileSearchHotKeyController: fileKey, workflowDocumentStore: workflowStore,
      commandPasteboard: { board })
    let panel = QuickCommandPanelController()
    coordinator.$commandFlags.sink { panel.updateFeatureFlags($0) }.store(in: &cancellables)
    panel.onClose = { coordinator.closePanel() }
    coordinator.onToggleQuickCommand = {
      if panel.isPanelVisible { panel.dismissReturningFocus() } else { panel.show() }
    }
    coordinator.onToggleFileSearch = { panel.toggleFileSearch() }
    panel.hudState.onClearStream = { coordinator.clearStreamDrawer() }
    panel.hudState.onCopyStream = { coordinator.copyStreamResult($0) }
    coordinator.start()
    try check(!fileKey.isRegistered && workbenchKey.isRegistered, "disabled search owns no hotkey")
    try check(
      !coordinator.commandFlags.fileSearchEnabled && !coordinator.commandFlags.workflowEnabled,
      "file and workflow commands default to off")
    try check(
      coordinator.hotKeySettings.enabled
        && coordinator.hotKeySettings.shortcut == .defaultQuickCommand
        && workbenchKey.shortcut?.displayTitle == "⇧⌘Space",
      "workbench registers Command-Shift-Space independently of the file shortcut")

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
    workbenchKey.trigger?()
    try check(
      panel.window?.identifier?.rawValue == "devpilot.quickCommand" && panel.isPanelVisible,
      "workbench shortcut opens the command panel")
    workbenchKey.trigger?()
    try check(!panel.isPanelVisible, "pressing the workbench shortcut again closes the panel")
    workbenchKey.trigger?()
    try isolateWindowFocus(panel)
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
    try check(fileKey.shortcut == .defaultFileSearch, "file search registers Option+grave")
    var conflictingShortcut = coordinator.fileSearchHotKeySettings
    conflictingShortcut.shortcut = .defaultQuickCommand
    coordinator.saveFileSearchHotKeySettings(conflictingShortcut)
    try check(
      coordinator.fileSearchHotKeySettings.shortcut == .defaultFileSearch
        && coordinator.fileSearchHotKeyStore.values.shortcut == .defaultFileSearch
        && fileKey.shortcut == .defaultFileSearch && coordinator.isFileSearchHotKeyRegistered
        && coordinator.fileSearchHotKeyErrorMessage?.contains("DevPilot") == true,
      "workbench chord conflict preserves the last good file shortcut and reports the conflict")
    coordinator.saveHotKeySettings(QuickCommandHotKeySettings(shortcut: .defaultFileSearch))
    try check(
      coordinator.hotKeySettings.shortcut == .defaultQuickCommand
        && QuickCommandHotKeyPreferencesStore(preferences: defaults).values.shortcut
          == .defaultQuickCommand
        && workbenchKey.shortcut == .defaultQuickCommand && coordinator.isHotKeyRegistered
        && coordinator.hotKeyErrorMessage?.contains("DevPilot") == true
        && fileKey.shortcut == .defaultFileSearch,
      "file chord conflict preserves the workbench shortcut and both registrations")
    let retryShortcut = SmartBreakShortcut(
      keyCode: 3, command: false, shift: false, option: true, control: true)
    var retrySettings = coordinator.fileSearchHotKeySettings
    retrySettings.enabled = false
    coordinator.saveFileSearchHotKeySettings(retrySettings)
    coordinator.saveHotKeySettings(QuickCommandHotKeySettings(shortcut: .defaultFileSearch))
    coordinator.saveFileSearchHotKeySettings(
      QuickCommandHotKeySettings(shortcut: .defaultFileSearch))
    try check(
      !coordinator.fileSearchHotKeySettings.enabled && !fileKey.isRegistered
        && coordinator.fileSearchHotKeyErrorMessage != nil
        && workbenchKey.shortcut == .defaultFileSearch,
      "enabling a conflicting shortcut leaves it disabled and keeps the workbench active")
    retrySettings.shortcut = retryShortcut
    coordinator.saveFileSearchHotKeySettings(retrySettings)
    try check(
      !fileKey.isRegistered
        && QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults).values
          == retrySettings,
      "a disabled file shortcut can be rebound without registering it")
    retrySettings.enabled = true
    coordinator.saveHotKeySettings(QuickCommandHotKeySettings())
    coordinator.saveFileSearchHotKeySettings(retrySettings)
    try check(
      coordinator.fileSearchHotKeySettings.shortcut == retryShortcut
        && coordinator.fileSearchHotKeyStore.values.shortcut == retryShortcut
        && fileKey.shortcut == retryShortcut && coordinator.isFileSearchHotKeyRegistered
        && coordinator.fileSearchHotKeyErrorMessage == nil,
      "choosing a free file shortcut retries and registers successfully")
    coordinator.setHotKeyRecording(true)
    try check(
      !fileKey.isRegistered && !workbenchKey.isRegistered, "recording releases both hotkeys")
    coordinator.setHotKeyRecording(false)
    try check(workbenchKey.isRegistered && fileKey.isRegistered, "recording restores both hotkeys")
    panel.forceClipboardSearch()
    let previousWindow = panel.window
    fileKey.trigger?()
    try check(
      panel.window === previousWindow && panel.mode == .fileSearch
        && !panel.hudState.clipboardLocked
        && coordinator.candidates.first?.id == "fs.chooseRoot",
      "file shortcut switches the existing panel and releases clipboard lock")
    fileKey.trigger?()
    try check(!panel.isPanelVisible, "second file shortcut closes the file panel")
    fileKey.trigger?()
    let fileEditor = try require(panel.window?.firstResponder as? NSTextView, "focused file editor")
    try check(
      panel.mode == .fileSearch && fileEditor.string.isEmpty, "shortcut opens empty file search")
    try isolateWindowFocus(panel)
    coordinator.authorizeFileSearchRoot(url: rootDir)
    fileEditor.insertText("md", replacementRange: NSRange(location: 0, length: 0))
    try check(panel.mode == .fileSearch, "file search mode entered")
    try await waitFor("file search finds authorized files") {
      let names = panel.hudState.candidates.compactMap { $0.fileResult?.displayName }
      return names.contains("README.md") && names.contains("architecture-plan.md")
    }
    try await verifyLiveIndex(rootDir, panel: panel)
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
      hotKeyStore: hkStore, fileSearchHotKeyStore: .fileSearch(preferences: defaults))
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
    ownedWindow.delegate = panel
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
    try isolateWindowFocus(panel)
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
    try await verifyImportedWorkflows(coordinator, panel: panel, store: workflowStore, board: board)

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
    let fixturePaths = Array(CommandLine.arguments.dropFirst(2))
    var filePickerCalls = 0
    let settings = SettingsWindowController(
      preferences: MaintenancePreferencesStore(preferences: defaults),
      login: LoginItemModel(controller: HarnessLogin()),
      portsPreferences: PortsPreferencesStore(preferences: defaults),
      fileSearchSettingsBuilder: { AnyView(FileSearchSettingsView(coordinator: coordinator)) },
      workflowSettingsBuilder: {
        AnyView(
          WorkflowSettingsView(
            coordinator: coordinator,
            importURLProvider: {
              guard fixturePaths.indices.contains(filePickerCalls) else { return nil }
              defer { filePickerCalls += 1 }
              return URL(fileURLWithPath: fixturePaths[filePickerCalls])
            }))
      },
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
    if let w = settings.window {
      try capture(w, name: "settings-workflow.png")
      for (index, label) in ["base64", "uuid", "password"].enumerated() where !fixturePaths.isEmpty
      {
        try clickWorkflowImport(in: w)
        try await waitFor("Settings Import button accepts the \(label) package") {
          filePickerCalls == index + 1
        }
        try await Task.sleep(for: .milliseconds(120))
        try capture(w, name: "workflow-editor-\(label).png")
      }
    }

    settings.showPane(.gateway)
    try await Task.sleep(for: .milliseconds(120))
    if let w = settings.window { try capture(w, name: "settings-gateway.png") }

    let original = try require(settings.window, "settings focus target")
    try await verifyPanelFocus(from: original, panel: panel, defaults: defaults)
    settings.window?.close()
    coordinator.shutdown()
    try check(!fileKey.isRegistered && !workbenchKey.isRegistered, "shutdown releases both hotkeys")
  }

  private func clickWorkflowImport(in window: NSWindow) throws {
    let view = try require(window.contentView, "workflow settings content view")
    let point = view.convert(
      NSPoint(x: 366, y: view.isFlipped ? 310 : view.bounds.height - 310), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try require(
        NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0),
        "workflow settings click event")
      window.sendEvent(event)
    }
  }

  private func verifyImportedWorkflows(
    _ coordinator: AlfredCommandCoordinator, panel: QuickCommandPanelController,
    store: WorkflowDocumentStore, board: NSPasteboard
  ) async throws {
    let packagePaths = Array(CommandLine.arguments.dropFirst(2))
    guard !packagePaths.isEmpty else { return }
    try check(packagePaths.count == 3, "three upstream Alfred archives supplied")
    var base64 = try coordinator.importWorkflowDocument(from: URL(fileURLWithPath: packagePaths[0]))
    var uuid = try coordinator.importWorkflowDocument(from: URL(fileURLWithPath: packagePaths[1]))
    var password = try coordinator.importWorkflowDocument(
      from: URL(fileURLWithPath: packagePaths[2]))
    try check(
      coordinator.workflowDocuments.isEmpty
        && [base64, uuid, password].allSatisfy { document in
          !document.isEnabled && document.compiledEntries().allSatisfy { !$0.isRunnable }
        },
      "all three packages import as inert review drafts before replacement")

    let editor = WorkflowEditorStore()
    let initialPreview = editor.handleImported(base64, existingSaved: [])
    let samePackage = try coordinator.importWorkflowDocument(
      from: URL(fileURLWithPath: packagePaths[0]))
    let repeatPreview = editor.handleImported(samePackage, existingSaved: [])
    try check(
      initialPreview == .insertedNew(base64.id)
        && repeatPreview == .selectedExistingPreview(base64.id)
        && editor.allDrafts.count == 1,
      "reimport selects the existing preview before save")
    editor.mutateSelectedDraft { $0.name = "Edited Base64 draft" }
    var changedPackage = samePackage
    changedPackage.sourceDigest = String(repeating: "2", count: 64)
    let conflict = editor.handleImported(changedPackage, existingSaved: [])
    try check(
      conflict == .requiresConflictResolution(base64.id)
        && editor.selectedDraft?.name == "Edited Base64 draft",
      "an upstream update preserves dirty changes until the user resolves the conflict")
    editor.resolveImportConflictKeepDirty()
    try check(
      editor.selectedDraft?.name == "Edited Base64 draft", "keep preserves the edited draft")
    _ = editor.handleImported(changedPackage, existingSaved: [])
    editor.resolveImportConflictDiscardAndLoadIncoming()
    try check(
      editor.selectedDraft?.sourceDigest == changedPackage.sourceDigest
        && editor.allDrafts.count == 1,
      "discard loads the preview for the new version into the existing row")
    editor.duplicateSelected()
    try check(
      editor.allDrafts.count == 2 && editor.selectedDraft?.sourceBundleID == nil,
      "a local copy has independent update identity")

    func replace(
      _ document: inout WorkflowDocument, entry keyword: String, kind: WorkflowDocument.NodeKind
    ) throws -> (trigger: Int, action: Int) {
      let trigger = try require(
        document.nodes.firstIndex { $0.keyword == keyword }, "source keyword")
      let triggerID = document.nodes[trigger].id
      let actionID = try require(
        document.edges.first(where: { $0.source == triggerID })?.destination, "source script edge")
      let action = try require(
        document.nodes.firstIndex { $0.id == actionID && $0.kind == .unsupported },
        "source script node")
      let editor = WorkflowEditorStore()
      editor.handleImported(document, existingSaved: [])
      editor.selectNode(actionID)
      editor.mutateSelectedNode { $0.kind = kind }
      document = try require(editor.selectedDraft, "edited source workflow")
      return (trigger, action)
    }

    _ = try replace(&base64, entry: "encode", kind: .base64Encode)
    let decode = try replace(&base64, entry: "decode", kind: .base64Decode)
    base64.nodes[decode.trigger].keyword = "decode text"
    _ = try replace(&uuid, entry: "uuid", kind: .uuid)
    let pw = try replace(&password, entry: "pw", kind: .password)
    try check(password.nodes[pw.action].password.length == 16, "Alfred password default imported")
    password.nodes[pw.action].password = .init(
      length: 23, letters: false, digits: true, punctuation: false)
    base64.isEnabled = true
    uuid.isEnabled = true
    password.isEnabled = true
    for document in [base64, uuid, password] { try coordinator.saveWorkflowDocument(document) }
    try check(
      try store.load() == [base64, uuid, password],
      "workflow documents reload with renamed keyword, graph and password options")

    let savedEditor = WorkflowEditorStore()
    savedEditor.sync(documents: [uuid])
    let node = try require(savedEditor.selectedNode, "saved workflow canvas selection")
    savedEditor.moveNode(id: node.id, to: CGPoint(x: node.x + 25, y: node.y + 32))
    try check(
      savedEditor.selectedEntry?.hasChanges == true && !savedEditor.isImportedDraft(uuid.id),
      "editing a saved imported graph does not display an upstream update notice")

    let reloaded = AlfredCommandCoordinator(workflowDocumentStore: store)
    try check(
      reloaded.workflowDocuments == [base64, uuid, password]
        && reloaded.approvedDocumentEntries.isEmpty,
      "new coordinator recovers documents with session approvals cleared")
    reloaded.shutdown()

    func approve(_ document: WorkflowDocument) async throws {
      for entry in document.compiledEntries() where entry.isRunnable {
        try await coordinator.approveWorkflowDocumentEntry(document, triggerID: entry.trigger.id)
      }
    }

    func submit(_ input: String) {
      panel.applyInputText("/wf " + input)
      _ = coordinator.executePrimary(at: 0, mode: .workflow, rawText: input)
    }

    let literal = "  MacDevPilot  \nthird line\n "
    submit("encode " + literal)
    try check(
      coordinator.runningWorkflowID == nil && coordinator.streamOutput.isEmpty,
      "enabled import still requires explicit approval")
    try await approve(base64)
    try await approve(uuid)
    try await approve(password)

    submit("enc")
    try check(coordinator.runningWorkflowID == nil, "partial workflow keyword cannot execute")
    submit("unknown workflow")
    try check(coordinator.candidates.isEmpty, "unknown keywords do not fall back to a runnable row")
    submit("encode term demo")
    try check(
      coordinator.runningWorkflowID == nil && coordinator.candidates.first?.badge == "待替换"
        && coordinator.candidates.first?.title.hasPrefix("encode term") == true,
      "longest exact match selects blocked terminal entry without running encode")

    submit("encode " + literal)
    let encoded = Data(literal.utf8).base64EncodedString()
    try await waitFor("imported Base64 encode preserves argument bytes") {
      coordinator.streamOutput == encoded
    }
    panel.hudState.copyStreamOutput()
    try check(
      board.string(forType: .string) == encoded, "explicit Base64 copy writes exact encoded bytes")
    submit("decode text " + encoded)
    try await waitFor("renamed Base64 decode preserves spaces and line endings") {
      coordinator.streamOutput == literal
    }
    coordinator.copySelected()
    try check(
      board.string(forType: .string) == literal, "Base64 round trip copies original UTF-8 bytes")

    submit("uuid")
    let shownUUID = try require(coordinator.candidates.first?.copyValue, "UUID candidate")
    try check(
      UUID(uuidString: shownUUID) != nil && coordinator.candidates.first?.title == shownUUID,
      "UUID candidate displays a valid UUID")
    _ = coordinator.executePrimary(at: 0, mode: .workflow, rawText: "uuid")
    try check(
      board.string(forType: .string) == shownUUID, "UUID selection copies the displayed value")

    let previousHistory = coordinator.workflowRunHistory
    submit("pw")
    let shownPassword = try require(coordinator.candidates.first?.copyValue, "password candidate")
    try check(
      shownPassword.utf8.count == 23 && shownPassword.utf8.allSatisfy { (48...57).contains($0) },
      "password candidate uses configured length and character set")
    _ = coordinator.executePrimary(at: 0, mode: .workflow, rawText: "pw")
    try check(
      board.string(forType: .string) == shownPassword
        && board.types?.contains(SystemClipboardPasteboard.transientType) == true
        && board.types?.contains(SystemClipboardPasteboard.concealedType) == true
        && board.types?.contains(SystemClipboardPasteboard.restoreMarkerType) == true
        && coordinator.workflowRunHistory == previousHistory
        && coordinator.streamOutput.isEmpty && coordinator.workflowTestOutput.isEmpty
        && coordinator.statusBanner?.contains(shownPassword) != true,
      "password copy is transient and concealed and adds no history or shared output")

    let passwordTrigger = password.nodes[pw.trigger].id
    password.nodes[pw.action].x += 25
    try coordinator.saveWorkflowDocument(password)
    try check(
      coordinator.isWorkflowDocumentEntryApproved(password, triggerID: passwordTrigger),
      "layout-only edit preserves current approval")
    password.nodes[pw.action].password.length = 31
    try coordinator.saveWorkflowDocument(password)
    try check(
      !coordinator.isWorkflowDocumentEntryApproved(password, triggerID: passwordTrigger)
        && coordinator.candidates.allSatisfy { $0.copyValue != shownPassword },
      "changing password options invalidates approval and clears the previous candidate")
    try await approve(password)
    submit("pw")
    try check(
      coordinator.candidates.first?.copyValue?.utf8.count == 31,
      "re-approved configuration executes")
    let replacedRevision = password
    let unchangedBehavior = replacedRevision.compiledEntries().first?.behaviorSignature
    password.sourceDigest = String(repeating: "1", count: 64)
    try coordinator.saveWorkflowDocument(password)
    try check(
      unchangedBehavior == password.compiledEntries().first?.behaviorSignature
        && !coordinator.isWorkflowDocumentEntryApproved(password, triggerID: passwordTrigger)
        && coordinator.candidates.allSatisfy { $0.copyValue == nil },
      "a new archive revision revokes approval even when its runnable graph is identical")
    let staleApproval: Void? = try? await coordinator.approveWorkflowDocumentEntry(
      replacedRevision, triggerID: passwordTrigger)
    try check(
      staleApproval == nil
        && !coordinator.isWorkflowDocumentEntryApproved(password, triggerID: passwordTrigger),
      "delayed approval for a replaced archive cannot authorize the new revision")

    let duplicate = try? coordinator.importWorkflowDocument(
      from: URL(fileURLWithPath: packagePaths[0]))
    try check(
      duplicate == nil && coordinator.workflowDocuments.count == 3,
      "duplicate package leaves the library intact")
    report["upstreamWorkflowPackages"] = ["Base64", "UUID", "Password Generator"]
    for document in coordinator.workflowDocuments {
      try coordinator.deleteWorkflowDocument(document.id)
    }
  }

  private func verifyPanelFocus(
    from original: NSWindow, panel: QuickCommandPanelController, defaults: UserDefaults
  ) async throws {
    let clipboard = ClipboardController(
      directory: output.appendingPathComponent("unused-clipboard"), defaults: defaults,
      hotKey: HarnessClipboardKey([]), automaticMonitoring: false)
    let history = ClipboardPanelController(model: clipboard)
    defer { clipboard.shutdown() }
    original.makeKeyAndOrderFront(nil)
    try await waitFor("settings window takes focus") { original.isKeyWindow }
    history.show()
    try await waitFor("clipboard takes focus") { history.window?.isKeyWindow == true }
    panel.show(returningTo: history.closeForPanelSwitch())
    try await waitFor("workbench takes focus from clipboard") { panel.window?.isKeyWindow == true }
    panel.dismissReturningFocus()
    try await waitFor("switching panels restores the original window") { original.isKeyWindow }
    history.show()
    original.makeKeyAndOrderFront(nil)
    try await waitFor("settings retakes focus from clipboard") { original.isKeyWindow }
    try check(history.closeForPanelSwitch() == nil, "inactive panel drops its stale focus target")
  }

  // Synthetic queries span several run-loop turns. Another app taking focus must not
  // cancel them. Restore the delegate before exercising the explicit focus-loss cases.
  private func isolateWindowFocus(_ panel: QuickCommandPanelController) throws {
    let window = try require(panel.window, "visible command window")
    try check(window.delegate === panel, "the command panel owns its window delegate")
    window.delegate = nil
  }

  private func verifyLiveIndex(_ directory: URL, panel: QuickCommandPanelController) async throws {
    let folder = directory.appendingPathComponent("Docs/子目录")
    let before = folder.appendingPathComponent("live-created.txt")
    let after = folder.appendingPathComponent("live-updated.txt")
    panel.applyInputText("/find live-")
    try await waitFor("live query starts without files") {
      panel.hudState.candidates.first?.id == "fs.empty"
    }
    try Data().write(to: folder.appendingPathComponent("live-hidden.pem"))
    let clock = ContinuousClock()
    let created = clock.now
    try Data().write(to: before)
    try await waitFor("nested creation updates the visible query and respects exclusions") {
      panel.hudState.candidates.compactMap { $0.fileResult?.displayName } == [
        before.lastPathComponent
      ]
    }
    let renamed = clock.now
    try FileManager.default.moveItem(at: before, to: after)
    try await waitFor("nested rename replaces the old result") {
      panel.hudState.candidates.compactMap { $0.fileResult?.displayName } == [
        after.lastPathComponent
      ]
    }
    let deleted = clock.now
    try FileManager.default.removeItem(at: after)
    try await waitFor("nested removal clears the result without further typing") {
      panel.hudState.candidates.first?.id == "fs.empty"
    }
    report["visibleQueryLatency"] = [
      "create": created.duration(to: renamed).description,
      "rename": renamed.duration(to: deleted).description,
      "delete": deleted.duration(to: clock.now).description,
    ]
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
