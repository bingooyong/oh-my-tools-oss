import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import Foundation
import SwiftUI

private enum HarnessError: Error { case failed(String) }

@MainActor
private final class ClipboardHandoffProbe {
  var unavailable: String?
  var suspend = false
  var attestLocalGateway = true
  var gatewayConnections = 0
  private(set) var cancelled = false
  private(set) var inputs: [String] = []

  func respond(_ text: String) async throws -> String {
    inputs.append(text)
    if suspend {
      do {
        try await Task.sleep(for: .seconds(30))
      } catch {
        cancelled = true
        throw error
      }
    }
    return "local reply"
  }
}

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
  @MainActor static func main() async {
    if CommandLine.arguments.contains("--workflow-approval-only") {
      await AlfredHarnessDelegate().runWorkflowApprovalOnly()
      return
    }
    if CommandLine.arguments.contains("--clipboard-handoff-only") {
      await AlfredHarnessDelegate().runClipboardHandoffOnly()
      return
    }
    let app = NSApplication.shared
    if CommandLine.arguments.contains("--focus-fixture") {
      app.setActivationPolicy(.regular)
      let delegate = FocusFixtureDelegate()
      app.delegate = delegate
      DispatchQueue.global().asyncAfter(deadline: .now() + 30) { exit(70) }
      app.run()
      withExtendedLifetime(delegate) {}
      return
    }
    app.setActivationPolicy(.accessory)
    let delegate = AlfredHarnessDelegate()
    app.delegate = delegate
    DispatchQueue.global().asyncAfter(deadline: .now() + 90) { exit(70) }
    app.run()
    withExtendedLifetime(delegate) {}
  }
}

@MainActor
private final class FocusFixtureDelegate: NSObject, NSApplicationDelegate {
  private var window: NSWindow?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
      styleMask: [.titled], backing: .buffered, defer: false)
    let editor = NSTextView(frame: window.contentView?.bounds ?? .zero)
    editor.isRichText = false
    window.contentView = editor
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(editor)
    self.window = window
    guard let token = CommandLine.arguments.last.flatMap(UUID.init(uuidString:)) else { return }
    let board = NSPasteboard(name: .init("devpilot.paste.\(token)"))
    let receipt = NSPasteboard(name: .init("devpilot.receipt.\(token)"))
    Task {
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        guard NSApp.isActive, window.isKeyWindow, window.firstResponder === editor,
          board.data(forType: SystemClipboardPasteboard.restoreMarkerType) != nil
        else { continue }
        // Read through the real editor, from only the per-run named board.
        guard editor.readSelection(from: board) else { return }
        receipt.clearContents()
        receipt.setString(editor.string, forType: .string)
        return
      }
    }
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
  private var fileSearchOnly: Bool { CommandLine.arguments.contains("--file-search-only") }
  private var fixturePaths: [String] {
    if fileSearchOnly { return [] }
    return Array(CommandLine.arguments.dropFirst(2).filter { $0 != "--workflow-window-only" })
  }

  func runClipboardHandoffOnly() async {
    await runFocusedSuite(scope: "clipboard-handoff", verifyClipboardActionDrafts)
  }

  func runWorkflowApprovalOnly() async {
    await runFocusedSuite(scope: "workflow-approval", verifyWorkflowApprovals)
  }

  private func runFocusedSuite(scope: String, _ verify: () async throws -> Void) async {
    guard CommandLine.arguments.count == 3 else { exit(64) }
    output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    report["scope"] = scope
    do {
      try await verify()
      report["result"] = "PASS"
      report["assertions"] = assertions
      try writeReport()
    } catch {
      report["result"] = "FAIL"
      report["error"] = String(describing: error)
      report["assertions"] = assertions
      try? writeReport()
      print("\(scope) verification failed: \(error)")
      exit(1)
    }
  }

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
      UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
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

    for command in ["find", "/find"] {
      panel.applyInputText(command)
      let editor = try require(panel.window?.firstResponder as? NSTextView, "find editor")
      try check(panel.mode == .clipboardSearch, "\(command) waits for Return or a separator")
      let range = NSRange(location: 0, length: command.utf16.count)
      editor.setMarkedText(command, selectedRange: range, replacementRange: range)
      let enter = #selector(NSResponder.insertNewline(_:))
      try check(
        editor.hasMarkedText() && !panel.textView(editor, doCommandBy: enter)
          && panel.mode == .clipboardSearch && executions == 0,
        "Return belongs to the input method while composing \(command)")
      editor.unmarkText()
      deliveries.removeAll()
      editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
      try check(
        panel.mode == .fileSearch && editor.string.isEmpty && executions == 0
          && deliveries == [QuickCommandRoute(mode: .fileSearch, remainder: "")],
        "\(command) Return enters once without activating any candidate")
      panel.applyInputText("")
      editor.insertText(command + " 方案 甲", replacementRange: NSRange(location: 0, length: 0))
      try check(
        panel.mode == .fileSearch && editor.string == "方案 甲" && executions == 0,
        "pasted \(command) keeps Unicode query and does not execute")
    }
    let directFind = QuickCommandRouter.route(
      submittedText: "find invoice.pdf",
      featureFlags: PanelFeatureFlags(fileSearchEnabled: true, workflowEnabled: false))
    try check(
      directFind.mode == .fileSearch && directFind.remainder == "invoice.pdf",
      "find-space enters file search with the query preserved")
    let slashFind = QuickCommandRouter.route(
      submittedText: "/find invoice.pdf",
      featureFlags: PanelFeatureFlags(fileSearchEnabled: true, workflowEnabled: false))
    try check(
      slashFind.mode == .fileSearch && slashFind.remainder == "invoice.pdf",
      "/find-space enters file search with the query preserved")
    for literal in ["find", "/find", "please find invoice.pdf", "/finder invoice.pdf"] {
      try check(
        QuickCommandRouter.route(
          submittedText: literal,
          featureFlags: PanelFeatureFlags(fileSearchEnabled: true, workflowEnabled: false)
        ).mode
          == .clipboardSearch,
        "bare or embedded find remains literal: \(literal)")
    }

    let cases: [(String, QuickCommandMode, String, Bool)] = [
      ("/find ", .fileSearch, "invoice.pdf", false),
      ("find ", .fileSearch, "invoice.pdf", false),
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
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = ClipboardController(
      directory: output.appendingPathComponent("unused-clipboard"), defaults: defaults,
      pasteboard: SystemClipboardPasteboard(pasteboard: { board }),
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

  private func verifyInlineTools(_ panel: QuickCommandPanelController) async throws {
    // 2. Inline built-in tools: b64, pwd, calc, tr
    panel.applyInputText("b64 MacDevPilot")
    try await waitFor("inline b64 produces exact Base64 candidate") {
      panel.hudState.candidates.first?.copyValue == "TWFjRGV2UGlsb3Q="
    }

    panel.applyInputText("= 1024 * 768")
    try await waitFor("inline calculator computes decimal and hex candidates") {
      panel.hudState.candidates.first?.copyValue == "786432"
        && panel.hudState.candidates.contains { $0.id == "calc.hex" && $0.copyValue == "0xC0000" }
    }

    panel.applyInputText("pwd 20")
    try await waitFor("pwd generates 4 CSPRNG transient secret candidates") {
      panel.hudState.candidates.count == 4
        && panel.hudState.candidates.allSatisfy { $0.isSecretTransient }
    }
    if let win = panel.window { try capture(win, name: "hud-tools-pwd.png") }
  }

  private func runAll() async throws {
    let defaults = try require(UserDefaults(suiteName: suite), "isolated defaults")
    defaults.removePersistentDomain(forName: suite)
    if CommandLine.arguments.contains("--workflow-window-only") {
      report["scope"] = "workflow-window"
      let coordinator = AlfredCommandCoordinator(
        fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
        gatewayStore: GatewayPreferencesStore(preferences: defaults),
        hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
        hotKeyController: HarnessHotKey(),
        fileSearchHotKeyStore: .fileSearch(preferences: defaults),
        fileSearchHotKeyController: HarnessHotKey(),
        workflowDocumentStore: WorkflowDocumentStore(defaults: defaults))
      coordinator.start()
      defer { coordinator.shutdown() }
      let settings = try await verifySettingsPanes(defaults: defaults, coordinator: coordinator)
      settings.window?.close()
      return
    }
    if fileSearchOnly {
      report["scope"] = "file-search"
    } else {
      try await verifyWorkflowApprovals()
      try await verifyClipboardActionDrafts()
    }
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
    try await waitFor("empty HUD shows full built-in command catalog") {
      panel.hudState.candidates.count >= 12
    }
    if let win = panel.window { try capture(win, name: "hud-catalog.png") }

    if !fileSearchOnly { try await verifyInlineTools(panel) }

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
    panel.applyInputText("find ")
    try check(
      coordinator.candidates.first?.id == "fs.browse", "empty query offers explicit browsing")
    fileEditor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    try check(fileEditor.string == "/", "empty Return navigates without opening a file")
    try coordinator.saveFileTypes(FileSearchTypePreferences(groups: [.image], customText: ""))
    try await waitFor("filtered browsing preserves child directories") {
      coordinator.candidates.compactMap { $0.fileResult?.displayName } == ["Docs"]
    }
    panel.applyInputText("find md")
    try await waitFor("type selection applies to a typed query") {
      coordinator.candidates.first?.id == "fs.empty"
    }
    try coordinator.saveFileTypes(FileSearchTypePreferences(groups: [.image], customText: ".MD"))
    try await waitFor("custom extensions reissue the active query") {
      coordinator.candidates.compactMap(\.fileResult).count == 2
    }
    try check(
      FileSearchPreferencesStore(preferences: defaults).types == fsStore.types,
      "type selection survives store recreation")
    coordinator.resetFileTypes()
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
    let expectedOrder = [rootID, secondID].sorted { $0.uuidString < $1.uuidString }
    let matchingDirectories = coordinator.candidates.compactMap(\.fileResult).filter {
      $0.relativePath == "Docs"
    }
    try check(
      matchingDirectories.map(\.rootID) == expectedOrder,
      "identical cross-root hits use stable UUID order")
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
      hotKeyStore: hkStore, fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      workflowDocumentStore: WorkflowDocumentStore(defaults: defaults))
    restored.start()
    try check(restored.rootStates.first?.id == rootID, "saved root restores the original ID")
    restored.setFileSearchEnabled(false)
    let originalRoots = restored.fileSearchStore.roots
    let moved = fixture.appendingPathComponent("Moved")
    try FileManager.default.moveItem(at: rootDir, to: moved)
    try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: false)
    restored.setFileSearchEnabled(true)
    restored.updateLiveInput(mode: .fileSearch, text: "md", clipboardLocked: false)
    try check(
      restored.rootStates.first?.status == .permissionDenied
        && restored.candidates.first?.id == "fs.recover",
      "replaced directory requires a new selection before searching")
    restored.authorizeFileSearchRoot(
      url: moved.appendingPathComponent("missing"), replacing: rootID)
    try check(
      FileSearchPreferencesStore(preferences: defaults).roots == originalRoots,
      "failed replacement preserves the saved root")
    restored.authorizeFileSearchRoot(url: moved, replacing: rootID)
    try await waitFor("reselecting the moved root reissues the active query") {
      restored.candidates.compactMap(\.fileResult).count == 2
    }
    let recovered = FileSearchPreferencesStore(preferences: defaults).roots
    try check(
      recovered.count == 1 && recovered.first?.id == rootID
        && recovered.first?.normalizedPath.hasSuffix("/Moved") == true,
      "reauthorization preserves the root UUID and persists the new path")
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
    if fileSearchOnly {
      panel.close()
      let settings = try await verifySettingsPanes(defaults: defaults, coordinator: coordinator)
      defer { settings.window?.close() }
      let original = try require(settings.window, "file settings focus target")
      panel.isChoosingDirectory = { coordinator.isChoosingFileSearchRoot }
      try await verifyPanelFocus(
        from: original, panel: panel, defaults: defaults, coordinator: coordinator,
        openWorkbench: { workbenchKey.trigger?() }, openFileSearch: { fileKey.trigger?() })
      coordinator.shutdown()
      try check(
        !fileKey.isRegistered && !workbenchKey.isRegistered, "shutdown releases both hotkeys")
      return
    }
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
    try await verifyImportedWorkflows(
      coordinator, panel: panel, defaults: defaults, store: workflowStore, board: board)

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

    // 6. Verify all three Settings panes in the shared resizable window.
    let settings = try await verifySettingsPanes(defaults: defaults, coordinator: coordinator)
    let original = try require(settings.window, "settings focus target")
    panel.isChoosingDirectory = { coordinator.isChoosingFileSearchRoot }
    try await verifyPanelFocus(
      from: original, panel: panel, defaults: defaults, coordinator: coordinator,
      openWorkbench: { workbenchKey.trigger?() }, openFileSearch: { fileKey.trigger?() })
    original.close()
    coordinator.shutdown()
    try check(!fileKey.isRegistered && !workbenchKey.isRegistered, "shutdown releases both hotkeys")
  }

  private func syntheticWorkflow(
    _ name: String, entries: [(keyword: String, action: WorkflowDocument.NodeKind)]
  ) -> WorkflowDocument {
    var document = WorkflowDocument(name: name, isEnabled: true)
    for (keyword, action) in entries {
      let actionID = keyword + "-action"
      document.nodes.append(
        .init(
          id: keyword, kind: .keyword, keyword: keyword,
          argument: action == .uuid ? .none : .required))
      document.nodes.append(.init(id: actionID, kind: action))
      document.edges.append(.init(source: keyword, destination: actionID))
    }
    return document
  }

  private func verifyWorkflowApprovals() async throws {
    let domain = suite + ".workflow-approval"
    let defaults = try require(UserDefaults(suiteName: domain), "isolated workflow defaults")
    defer { defaults.removePersistentDomain(forName: domain) }

    let scriptKey = HarnessHotKey()
    func makeCoordinator() -> AlfredCommandCoordinator {
      let coordinator = AlfredCommandCoordinator(
        fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
        gatewayStore: GatewayPreferencesStore(preferences: defaults),
        hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
        fileSearchHotKeyStore: .fileSearch(preferences: defaults),
        workflowDocumentStore: WorkflowDocumentStore(defaults: defaults),
        workflowHotKeyFactory: { _ in scriptKey },
        commandPasteboard: { fatalError("Workflow approval tests do not copy to a pasteboard") })
      coordinator.start()
      return coordinator
    }

    var coordinator = makeCoordinator()
    defer { coordinator.shutdown() }
    coordinator.setWorkflowEnabled(true)

    func reopen() {
      coordinator.shutdown()
      coordinator = makeCoordinator()
    }

    func submit(_ input: String) throws {
      coordinator.updateLiveInput(mode: .workflow, text: input, clipboardLocked: false)
      _ = try require(coordinator.candidates.first, "workflow route for \(input)")
      _ = coordinator.executePrimary(at: 0, mode: .workflow, rawText: input)
    }

    let encode = "fixture-encode"
    let uuid = "fixture-uuid"
    let blocked = "fixture-blocked"
    let batch = "fixture-batch"
    let temporary = "fixture-session"
    var library = syntheticWorkflow(
      "Local candidates",
      entries: [(encode, .base64Encode), (uuid, .uuid), (blocked, .unsupported)])
    library.sourceBundleID = "test.devpilot.workflow.approval"
    library.sourceDigest = String(repeating: "a", count: 64)
    var batchDocument = syntheticWorkflow("Batch source", entries: [(batch, .base64Encode)])
    let temporaryDocument = syntheticWorkflow(
      "Session source", entries: [(temporary, .base64Encode)])
    let preset = try require(
      coordinator.workflowPresets.first { $0.commandAlias == "json" }, "built-in JSON preset")
    let json = #"json {"b":2,"a":1}"#
    try submit(json)
    try check(
      !coordinator.approvedWorkflowIDs.contains(preset.manifest.id)
        && coordinator.runningWorkflowID == nil,
      "the built-in preset starts disabled on fresh preferences")

    let unsaved: Void? = try? await coordinator.rememberWorkflowDocumentEntry(
      library, triggerID: encode)
    try check(unsaved == nil, "remember rejects an unsaved entry")
    for document in [library, batchDocument, temporaryDocument] {
      try coordinator.saveWorkflowDocument(document)
    }
    let unsupported: Void? = try? await coordinator.rememberWorkflowDocumentEntry(
      library, triggerID: blocked)
    try check(unsupported == nil, "remember rejects an unsupported entry")
    try await coordinator.approveWorkflowDocumentEntry(temporaryDocument, triggerID: temporary)
    try await coordinator.rememberWorkflowDocumentEntry(library, triggerID: encode)
    await coordinator.approveWorkflowPreset(preset)
    try check(
      coordinator.isWorkflowDocumentEntryApproved(temporaryDocument, triggerID: temporary)
        && !coordinator.isWorkflowDocumentEntryRemembered(temporaryDocument, triggerID: temporary)
        && coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: encode)
        && !coordinator.isWorkflowDocumentEntryApproved(library, triggerID: uuid),
      "remembering one entry leaves the other approvals scoped to their original entry and session")

    reopen()
    try check(
      coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: encode)
        && !coordinator.isWorkflowDocumentEntryApproved(temporaryDocument, triggerID: temporary),
      "a new coordinator restores remembered entries and drops session-only approvals")
    let literal = "  MacDevPilot  \nthird line\n "
    let encoded = Data(literal.utf8).base64EncodedString()
    try submit(encode + " " + literal)
    try await waitFor("a restored manifest runs with exact UTF-8 input") {
      coordinator.runningWorkflowID == nil && coordinator.streamOutput == encoded
    }
    try submit(json)
    try await waitFor("the built-in preset runs after its enable is restored") {
      coordinator.runningWorkflowID == nil && coordinator.streamOutput.contains("\"a\" : 1")
    }

    let staleBatchDocument = batchDocument
    batchDocument.nodes[1].kind = .urlEncode
    try coordinator.saveWorkflowDocument(batchDocument)
    let stale: Void? = try? await coordinator.rememberWorkflowEntries(
      [library, staleBatchDocument], reviewedIDs: [])
    try check(
      stale == nil && !coordinator.isWorkflowDocumentEntryApproved(library, triggerID: uuid)
        && !coordinator.isWorkflowDocumentEntryApproved(batchDocument, triggerID: batch),
      "a batch containing a stale document grants no new effective approval")
    reopen()
    try check(
      coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: encode)
        && !coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: uuid)
        && !coordinator.isWorkflowDocumentEntryRemembered(batchDocument, triggerID: batch),
      "a rejected batch leaves stored approvals unchanged")
    let reviewed = Set(
      [library, batchDocument].flatMap { document in
        document.compiledEntries().filter {
          $0.isRunnable
            && !coordinator.isWorkflowDocumentEntryRemembered(document, triggerID: $0.trigger.id)
        }.map(\.id)
      })
    let incomplete: Void? = try? await coordinator.rememberWorkflowEntries(
      [library, batchDocument], reviewedIDs: Set(reviewed.prefix(1)))
    try check(
      incomplete == nil && !coordinator.isWorkflowDocumentEntryApproved(library, triggerID: uuid),
      "a mismatched preview cannot authorize extra entries")
    try await coordinator.rememberWorkflowEntries([library, batchDocument], reviewedIDs: reviewed)
    reopen()
    try check(
      coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: encode)
        && coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: uuid)
        && coordinator.isWorkflowDocumentEntryRemembered(batchDocument, triggerID: batch)
        && !coordinator.isWorkflowDocumentEntryApproved(library, triggerID: blocked)
        && !coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: blocked)
        && !coordinator.isWorkflowDocumentEntryApproved(temporaryDocument, triggerID: temporary),
      "batch remember restores every runnable entry in the supplied documents only")
    try submit(uuid)
    let candidate = try require(coordinator.candidates.first?.copyValue, "restored UUID candidate")
    try check(
      UUID(uuidString: candidate) != nil && coordinator.candidates.first?.title == candidate,
      "remembered native generator displays a valid UUID")

    try await coordinator.approveWorkflowDocumentEntry(temporaryDocument, triggerID: temporary)
    try submit(temporary + " test")
    try await waitFor("session approval runs its manifest before clearSession") {
      coordinator.runningWorkflowID == nil && coordinator.streamOutput == "dGVzdA=="
    }
    coordinator.clearSession()
    try submit(temporary + " test")
    try check(
      !coordinator.isWorkflowDocumentEntryApproved(temporaryDocument, triggerID: temporary)
        && coordinator.runningWorkflowID == nil && coordinator.streamOutput.isEmpty,
      "clearSession removes the temporary approval and blocks its manifest")
    try submit(batch + " a b")
    try await waitFor("clearSession preserves remembered manifest execution") {
      coordinator.runningWorkflowID == nil && coordinator.streamOutput == "a%20b"
    }
    try submit(json)
    try await waitFor("clearSession preserves the enabled built-in preset") {
      coordinator.runningWorkflowID == nil && coordinator.streamOutput.contains("\"a\" : 1")
    }

    library.nodes[0].x += 40
    library.nodes[0].y += 15
    try coordinator.saveWorkflowDocument(library)
    reopen()
    try check(
      coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: encode),
      "layout-only saves preserve the remembered entry across coordinator recreation")
    try submit(encode + " " + literal)
    try await waitFor("the manifest still runs after a layout-only save") {
      coordinator.runningWorkflowID == nil && coordinator.streamOutput == encoded
    }

    coordinator.revokeWorkflowDocumentEntry(library, triggerID: encode)
    coordinator.revokeWorkflowPreset(preset)
    reopen()
    try submit(encode + " " + literal)
    try check(
      !coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: encode)
        && coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: uuid)
        && coordinator.runningWorkflowID == nil && coordinator.streamOutput.isEmpty,
      "entry revocation survives recreation, blocks execution, and leaves the other entry approved")
    try submit(json)
    try check(
      !coordinator.approvedWorkflowIDs.contains(preset.manifest.id)
        && coordinator.runningWorkflowID == nil && coordinator.streamOutput.isEmpty,
      "built-in preset revocation survives recreation and blocks execution")

    var disabled = library
    disabled.isEnabled = false
    try coordinator.saveWorkflowDocument(disabled)
    let disabledApproval: Void? = try? await coordinator.rememberWorkflowDocumentEntry(
      disabled, triggerID: uuid)
    try check(
      disabledApproval == nil
        && !coordinator.isWorkflowDocumentEntryApproved(disabled, triggerID: uuid),
      "a disabled document rejects new approval")
    try coordinator.saveWorkflowDocument(library)
    reopen()
    try check(
      !coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: uuid),
      "re-enabling a disabled document requires a new approval")

    try await coordinator.rememberWorkflowDocumentEntry(library, triggerID: uuid)
    var replacement = library
    replacement.sourceDigest = String(repeating: "b", count: 64)
    try coordinator.saveWorkflowDocument(replacement)
    let staleSourceApproval: Void? = try? await coordinator.rememberWorkflowDocumentEntry(
      library, triggerID: uuid)
    try check(
      staleSourceApproval == nil
        && !coordinator.isWorkflowDocumentEntryApproved(replacement, triggerID: uuid),
      "a replacement archive invalidates approval and rejects a request for the previous source")
    try coordinator.saveWorkflowDocument(library)
    reopen()
    try check(
      !coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: uuid),
      "restoring the previous source revision does not restore its former approval")

    var changed = batchDocument
    changed.nodes[1].kind = .base64Encode
    try coordinator.saveWorkflowDocument(changed)
    try check(
      !coordinator.isWorkflowDocumentEntryApproved(changed, triggerID: batch),
      "changing an action invalidates the remembered behavior")
    try coordinator.saveWorkflowDocument(batchDocument)
    reopen()
    try check(
      !coordinator.isWorkflowDocumentEntryRemembered(batchDocument, triggerID: batch),
      "restoring the previous behavior does not restore its former approval")

    try await coordinator.rememberWorkflowDocumentEntry(library, triggerID: uuid)
    try coordinator.deleteWorkflowDocument(library.id)
    try coordinator.saveWorkflowDocument(library)
    reopen()
    try check(
      !coordinator.isWorkflowDocumentEntryApproved(library, triggerID: uuid)
        && !coordinator.isWorkflowDocumentEntryRemembered(library, triggerID: uuid),
      "recreating a deleted document with the same identity requires new approval")

    var password = syntheticWorkflow("Password Generator", entries: [("pw", .password)])
    password.nodes[0].argument = .optional
    password.nodes[1].password.length = 23
    try coordinator.saveWorkflowDocument(password)
    try await coordinator.rememberWorkflowDocumentEntry(password, triggerID: "pw")
    reopen()
    coordinator.testWorkflowDocument(password, triggerID: "pw", input: "")
    try check(
      coordinator.workflowTestCandidate?.isSecret == true
        && coordinator.workflowTestCandidate?.value.count == 23
        && coordinator.workflowRunHistory.isEmpty,
      "a remembered password generator produces only a transient 23-character candidate")
    password.nodes[1].password.length = 24
    try coordinator.saveWorkflowDocument(password)
    try check(
      coordinator.workflowTestCandidate == nil
        && !coordinator.isWorkflowDocumentEntryApproved(password, triggerID: "pw"),
      "changing password options clears both the transient candidate and the grant")

    let keyword = "fixture-python"
    var scripted = syntheticWorkflow("Script", entries: [(keyword, .runScript)])
    scripted.nodes[0].hotKey = .init(keyCode: 122, modifiers: 0x900)
    scripted.nodes[1].script = .init(source: "import sys; sys.stdout.write(sys.argv[1])")
    scripted.nodes.append(.init(id: "notify", kind: .notification))
    scripted.edges.append(.init(source: scripted.nodes[1].id, destination: "notify"))
    try coordinator.saveWorkflowDocument(scripted)
    let entry = try require(scripted.compiledEntries().first, "script entry")
    let bulk: Void? = try? await coordinator.rememberWorkflowEntries(
      [scripted], reviewedIDs: [entry.id])
    try check(
      bulk == nil && !scriptKey.isRegistered,
      "scripts require individual review before shortcut registration")
    try await coordinator.rememberWorkflowDocumentEntry(scripted, triggerID: keyword)
    reopen()
    try check(
      scriptKey.isRegistered
        && coordinator.isWorkflowDocumentEntryRemembered(scripted, triggerID: keyword),
      "restart restores reviewed script and hotkey")
    var presented: String?
    var notices = 0
    coordinator.onShowWorkflow = {
      presented = $0
      return true
    }
    coordinator.postWorkflowNotification = {
      notices += 1
      return true
    }
    let suspendedTrigger = scriptKey.trigger
    coordinator.setHotKeyRecording(true)
    suspendedTrigger?()
    try check(
      !scriptKey.isRegistered && presented == nil,
      "shortcut recording suspends registered workflows and ignores late callbacks")
    coordinator.setHotKeyRecording(false)
    try check(scriptKey.isRegistered, "recording end restores approved workflow shortcuts")
    scriptKey.trigger?()
    try check(
      presented == keyword && coordinator.runningWorkflowID == nil,
      "required argument waits for input")
    coordinator.testWorkflowDocument(scripted, triggerID: keyword, input: literal)
    try await waitFor("Python trial preserves input bytes") {
      coordinator.workflowTestCandidate?.value == literal
    }
    try check(notices == 0, "trial does not post a notification")
    try submit(keyword + " " + literal)
    try await waitFor("published script posts a single notification") { notices == 1 }
    let previousTrigger = scriptKey.trigger
    scripted.nodes[1].script = .init(language: .bash, source: #"printf '%s' "$1""#)
    scripted.nodes[0].argument = .optional
    try coordinator.saveWorkflowDocument(scripted)
    presented = nil
    previousTrigger?()
    try check(
      presented == nil && !scriptKey.isRegistered
        && !coordinator.isWorkflowDocumentEntryApproved(scripted, triggerID: keyword),
      "edited scripts drop grants and stale hotkey callbacks")
    let other = HarnessHotKey()
    _ = other.register(shortcut: try require(scripted.nodes[0].hotKey?.shortcut, "shortcut")) {}
    scriptKey.conflictsWith = other
    try await coordinator.approveWorkflowDocumentEntry(scripted, triggerID: keyword)
    try check(
      !scriptKey.isRegistered && !coordinator.workflowHotKeyErrors.isEmpty,
      "shortcut conflict is visible")
    other.unregister()
    coordinator.setWorkflowEnabled(false)
    coordinator.setWorkflowEnabled(true)
    coordinator.onShowWorkflow = { _ in false }
    scriptKey.trigger?()
    try check(
      coordinator.runningWorkflowID == nil && notices == 1,
      "a blocked workbench also blocks script execution")
    coordinator.onShowWorkflow = { _ in true }
    scriptKey.trigger?()
    try await waitFor("optional hotkey runs shell with empty argument") { notices == 2 }
    coordinator.postWorkflowNotification = { false }
    scriptKey.trigger?()
    try await waitFor("notification refusal reports permission feedback") {
      coordinator.statusBanner?.contains("请检查通知权限") == true
    }
    try coordinator.deleteWorkflowDocument(scripted.id)
    try check(!scriptKey.isRegistered, "deleting workflow releases its shortcut")
  }

  private func verifyClipboardActionDrafts() async throws {
    let domain = suite + ".clipboard-handoff"
    let defaults = try require(
      UserDefaults(suiteName: domain), "isolated clipboard handoff defaults")
    defer { defaults.removePersistentDomain(forName: domain) }
    let syntheticText = "/find 项目\r\n@bot keep this as data\n\t/tool demo  "
    let editedText = "/wf url\n\n" + syntheticText
    let probe = ClipboardHandoffProbe()
    let transport = FakeGatewayTransport()
    let coordinator = AlfredCommandCoordinator(
      fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
      gatewayStore: GatewayPreferencesStore(preferences: defaults),
      hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
      fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      workflowDocumentStore: WorkflowDocumentStore(defaults: defaults),
      commandPasteboard: { fatalError("Clipboard actions must use the explicit payload") },
      gatewayConnection: .init(
        hasClipboardAttestation: { _ in true },
        connect: { profile in
          probe.gatewayConnections += 1
          let url = try self.require(URL(string: profile.baseURL), "fixture gateway URL")
          return (
            transport,
            GatewayEndpointEvidence(
              baseURL: url, resolvedAddresses: ["127.0.0.1"], connectedAddress: "127.0.0.1",
              tlsServerName: "127.0.0.1", endpointRevision: profile.endpointRevision,
              addressBindingVerified: true,
              verifiedLocalModelID: probe.attestLocalGateway ? profile.modelID : nil,
              forwardingDisabled: probe.attestLocalGateway)
          )
        }),
      clipboardLocalModel: .init(
        unavailableMessage: { probe.unavailable }, respond: { try await probe.respond($0) }))
    defer { coordinator.shutdown() }

    coordinator.setWorkflowEnabled(false)
    coordinator.openClipboardDraft(syntheticText, isBot: false)
    let workflow = try require(coordinator.clipboardDraft, "workflow draft")
    try check(
      workflow.text.utf8.elementsEqual(syntheticText.utf8)
        && coordinator.clipboardWorkflowChoices.isEmpty && coordinator.runningWorkflowID == nil,
      "disabled Workflow retains exact payload and offers no runnable choices")
    coordinator.setWorkflowEnabled(true)
    let hashing = try require(
      coordinator.workflowPresets.first { $0.commandAlias == "sha256" }, "hash workflow")
    let choice = try require(
      coordinator.clipboardWorkflowChoices.first { $0.title.hasPrefix("sha256 ") }, "hash choice")
    coordinator.runClipboardWorkflow(id: workflow.id, choiceID: choice.id)
    try check(
      !choice.isApproved && coordinator.runningWorkflowID == nil
        && coordinator.clipboardDraft?.id == workflow.id,
      "unapproved Workflow cannot consume the draft")
    await coordinator.approveWorkflowPreset(hashing)
    coordinator.runClipboardWorkflow(id: UUID(), choiceID: choice.id)
    try check(coordinator.runningWorkflowID == nil, "stale Workflow draft cannot run")
    coordinator.runClipboardWorkflow(id: workflow.id, choiceID: choice.id)
    try await waitFor("clipboard Workflow completes") { coordinator.streamTitle != nil }
    let expected = try await approvedWorkflowOutput(hashing.manifest, input: syntheticText)
    try check(
      coordinator.clipboardDraft == nil && coordinator.streamOutput == expected
        && coordinator.workflowRunHistory.last?.status == .succeeded,
      "selected Workflow runs the exact multiline input and consumes the draft")
    let hud = QuickCommandHUDState()
    hud.streamOutput = coordinator.streamOutput
    var copiedWorkflowResult: String?
    hud.onCopyStream = { copiedWorkflowResult = $0 }
    hud.copyStreamOutput()
    try check(
      coordinator.statusBanner?.contains("点按「复制」") == true && copiedWorkflowResult == expected,
      "Workflow completion points to the drawer Copy control and the control passes its output")
    coordinator.revokeWorkflowPreset(hashing)

    let modelFixture =
      #"{"id":"fixture","model":"demo","choices":[{"message":{"content":"fixture reply"},"finish_reason":"stop"}]}"#
    func enqueueReply() async {
      await transport.enqueue(
        .success(GatewayHTTPResponse(statusCode: 200, body: Data(modelFixture.utf8))))
    }
    var settings = StoredGatewaySettings(
      baseURL: "https://127.0.0.1:11434/testing", modelID: "demo", trustClass: .onDevice,
      streamEnabled: false)
    func save() -> Bool {
      coordinator.saveGatewayConfiguration(
        updated: settings, newAPIKey: "test-only-placeholder", youdaoAppKey: nil,
        youdaoAppSecret: nil)
    }
    try check(save(), "fake gateway configured")
    try verifyUnattestedProductionClipboardGateway(settings: settings, text: editedText)
    await enqueueReply()
    coordinator.askBot("unrelated conversation prompt")
    try await waitFor("ordinary Bot turn completes") { !coordinator.isStreaming }

    coordinator.openClipboardDraft(syntheticText, isBot: true)
    let localID = try require(coordinator.clipboardDraft?.id, "local Bot draft")
    coordinator.sendClipboardBot(id: localID)
    coordinator.reviewClipboardBot(id: localID)
    try check(
      coordinator.clipboardDraft?.botTarget == .appleModel
        && coordinator.clipboardDraft?.isReviewing == true && probe.inputs.isEmpty,
      "Apple model is the default and review performs no inference")
    coordinator.editClipboardBotDraft(id: localID, text: syntheticText + "\nediting")
    coordinator.sendClipboardBot(id: localID)
    try check(
      coordinator.clipboardDraft?.isReviewing == false && probe.inputs.isEmpty,
      "editing invalidates the previous review")
    let nativeEditor = NSTextView(frame: .zero)
    let start = NSRange(location: 0, length: 0)
    nativeEditor.setMarkedText("候選", selectedRange: start, replacementRange: start)
    try check(nativeEditor.hasMarkedText(), "detached AppKit draft editor is composing")
    var click = ClipboardDraftClickGuard()
    click.begin(hasMarkedText: nativeEditor.hasMarkedText())
    nativeEditor.insertText(editedText, replacementRange: nativeEditor.markedRange())
    coordinator.editClipboardBotDraft(id: localID, text: nativeEditor.string)
    try check(!nativeEditor.hasMarkedText(), "AppKit editor committed the final draft bytes")
    if click.allowsAction(hasMarkedText: nativeEditor.hasMarkedText()) {
      coordinator.reviewClipboardBot(id: localID)
    }
    try check(
      coordinator.clipboardDraft?.isReviewing == false,
      "review click that began during composition stays blocked after focus changes")
    click.end(sequence: click.sequence)
    click.begin(hasMarkedText: nativeEditor.hasMarkedText())
    if click.allowsAction(hasMarkedText: nativeEditor.hasMarkedText()) {
      coordinator.reviewClipboardBot(id: localID)
    }
    try check(
      coordinator.clipboardDraft?.isReviewing == true
        && coordinator.clipboardDraft?.text.utf8.elementsEqual(editedText.utf8) == true,
      "the next deliberate review shows the exact committed multiline bytes")
    coordinator.sendClipboardBot(id: localID)
    coordinator.sendClipboardBot(id: localID)
    try await waitFor("local model finishes") { !coordinator.isStreaming }
    try check(
      probe.inputs.count == 1 && probe.inputs[0].utf8.elementsEqual(editedText.utf8)
        && coordinator.clipboardDraft == nil && coordinator.streamOutput == "local reply"
        && probe.gatewayConnections == 1,
      "local model receives only the explicitly confirmed payload once")

    coordinator.openClipboardDraft(editedText, isBot: true)
    let switchedID = try require(coordinator.clipboardDraft?.id, "Bot target draft")
    coordinator.reviewClipboardBot(id: switchedID)
    coordinator.selectClipboardBotTarget(id: switchedID, target: .gateway)
    coordinator.sendClipboardBot(id: switchedID)
    try check(
      coordinator.clipboardDraft?.isReviewing == false && probe.gatewayConnections == 1,
      "destination changes invalidate confirmation")
    coordinator.reviewClipboardBot(id: switchedID)
    try check(probe.gatewayConnections == 1, "gateway preview performs no DNS or transport setup")
    await enqueueReply()
    coordinator.sendClipboardBot(id: switchedID)
    coordinator.sendClipboardBot(id: switchedID)
    try await waitFor("clipboard gateway request completes") { !coordinator.isStreaming }
    let requests = await transport.requests
    let request = try require(requests.last, "confirmed request")
    let json = try require(
      JSONSerialization.jsonObject(with: request.body) as? [String: Any], "request envelope")
    let messages = try require(json["messages"] as? [[String: String]], "one-shot messages")
    try check(
      requests.count == 2 && request.url.path == "/testing/v1/chat/completions"
        && json["model"] as? String == "demo" && messages.count == 1
        && messages[0]["role"] == "user"
        && messages[0]["content"]?.utf8.elementsEqual(editedText.utf8) == true,
      "gateway sees the reviewed destination and a single exact message with no prior history")

    probe.attestLocalGateway = false
    coordinator.openClipboardDraft(editedText, isBot: true)
    let unverifiedID = try require(coordinator.clipboardDraft?.id, "unverified gateway draft")
    coordinator.selectClipboardBotTarget(id: unverifiedID, target: .gateway)
    coordinator.reviewClipboardBot(id: unverifiedID)
    coordinator.sendClipboardBot(id: unverifiedID)
    try await waitFor("gateway egress gate refuses missing attestation") {
      !coordinator.isStreaming
    }
    let refusedCount = await transport.requests.count
    try check(
      refusedCount == 2 && coordinator.streamError != nil && probe.inputs.count == 1,
      "unverified gateway never reaches transport and never falls back to another model")

    coordinator.openClipboardDraft(editedText, isBot: true)
    let staleID = try require(coordinator.clipboardDraft?.id, "stale gateway draft")
    coordinator.selectClipboardBotTarget(id: staleID, target: .gateway)
    coordinator.reviewClipboardBot(id: staleID)
    settings.modelID = "changed-demo"
    try check(save(), "model configuration changed")
    coordinator.sendClipboardBot(id: staleID)
    try check(
      probe.gatewayConnections == 3 && coordinator.statusBanner != nil,
      "a confirmed draft cannot send to a changed model")

    let secret = "OPENAI_API_KEY=sk-EXAMPLE000000000000000000000000000000000000000"
    probe.unavailable = nil
    coordinator.openClipboardDraft(secret, isBot: true)
    let guardedID = try require(coordinator.clipboardDraft?.id, "guarded draft")
    coordinator.reviewClipboardBot(id: guardedID)
    coordinator.sendClipboardBot(id: guardedID)
    try check(
      coordinator.clipboardDraft?.isReviewing == false && probe.inputs.count == 1
        && coordinator.statusBanner?.contains("拦截") == true,
      "secret scanner blocks the local model before review or execution")
    coordinator.selectClipboardBotTarget(id: guardedID, target: .gateway)
    coordinator.reviewClipboardBot(id: guardedID)
    try check(
      coordinator.clipboardDraft?.isReviewing == false && probe.gatewayConnections == 3
        && coordinator.statusBanner?.contains("拦截") == true,
      "same secret scanner blocks gateway review before setup")
    coordinator.editClipboardBotDraft(id: guardedID, text: String(repeating: "文", count: 10_000))
    coordinator.reviewClipboardBot(id: guardedID)
    try check(
      coordinator.clipboardDraft?.isReviewing == false
        && coordinator.clipboardDraft?.text.count == 10_000,
      "oversized draft is rejected with all text preserved for editing")

    probe.unavailable = "fixture model unavailable"
    coordinator.openClipboardDraft(editedText, isBot: true)
    let unavailableID = try require(coordinator.clipboardDraft?.id, "unavailable model draft")
    coordinator.reviewClipboardBot(id: unavailableID)
    try check(
      coordinator.statusBanner == probe.unavailable && probe.gatewayConnections == 3,
      "unavailable Apple model is explained without an automatic gateway request")
    coordinator.closePanel()
    coordinator.sendClipboardBot(id: unavailableID)
    try check(coordinator.clipboardDraft == nil, "closing clears the one-shot draft")

    probe.unavailable = nil
    probe.suspend = true
    coordinator.openClipboardDraft(editedText, isBot: true)
    let cancelID = try require(coordinator.clipboardDraft?.id, "cancellable local draft")
    coordinator.reviewClipboardBot(id: cancelID)
    coordinator.sendClipboardBot(id: cancelID)
    try await waitFor("suspended local request starts") { probe.inputs.count == 2 }
    coordinator.clearSession()
    try await waitFor("session reset reaches local cancellation") { probe.cancelled }
    try check(
      coordinator.clipboardDraft == nil && !coordinator.isStreaming
        && coordinator.streamTitle == nil && coordinator.streamOutput.isEmpty
        && !coordinator.hasStoredGatewayKey,
      "session reset cancels local inference and clears panel state")
    let settingsBytes = try require(
      defaults.data(forKey: GatewayPreferencesStore.storageKey), "saved fixture settings")
    try check(
      !String(decoding: settingsBytes, as: UTF8.self).contains("keep this as data"),
      "clipboard input is absent from gateway preferences")
  }

  private func verifyUnattestedProductionClipboardGateway(
    settings: StoredGatewaySettings, text: String
  ) throws {
    let domain = suite + ".clipboard-production"
    let defaults = try require(UserDefaults(suiteName: domain), "isolated production defaults")
    defer { defaults.removePersistentDomain(forName: domain) }
    let production = AlfredCommandCoordinator(
      fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
      gatewayStore: GatewayPreferencesStore(preferences: defaults),
      hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
      fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      workflowDocumentStore: WorkflowDocumentStore(defaults: defaults))
    defer { production.shutdown() }
    try check(
      production.saveGatewayConfiguration(
        updated: settings, newAPIKey: "test-only-placeholder", youdaoAppKey: nil,
        youdaoAppSecret: nil),
      "unattested coordinator has a configured local gateway and session key")
    production.openClipboardDraft(text, isBot: true)
    let id = try require(production.clipboardDraft?.id, "unattested production draft")
    production.selectClipboardBotTarget(id: id, target: .gateway)
    production.reviewClipboardBot(id: id)
    try check(
      production.clipboardDraft?.isReviewing == false && production.clipboardDraft?.id == id
        && production.clipboardDraft?.text.utf8.elementsEqual(text.utf8) == true
        && production.statusBanner?.contains("请选择 Apple 本机模型") == true,
      "production gateway stops before review and preserves the exact editable draft")
  }

  private func approvedWorkflowOutput(_ manifest: WorkflowManifest, input: String) async throws
    -> String
  {
    let runtime = WorkflowRuntime()
    try await runtime.approve(
      manifest, reviewedDigest: manifest.stableDigest,
      approvedNodeIDs: Set(manifest.nodes.map(\.id)), permissions: manifest.permissions)
    return try await runtime.run(manifest, input: input).output
  }

  private func verifySettingsPanes(defaults: UserDefaults, coordinator: AlfredCommandCoordinator)
    async throws -> SettingsWindowController
  {
    let paths = fixturePaths
    let editorStore = WorkflowEditorStore()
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
              guard paths.indices.contains(filePickerCalls) else { return nil }
              defer { filePickerCalls += 1 }
              return URL(fileURLWithPath: paths[filePickerCalls])
            }, initialEditorStore: editorStore))
      },
      gatewaySettingsBuilder: { AnyView(GatewaySettingsView(coordinator: coordinator)) })

    settings.showPane(.fileSearch)
    try await Task.sleep(for: .milliseconds(150))
    let original = try require(settings.window, "settings window")
    try check(
      original.styleMask.contains(.resizable)
        && original.contentLayoutRect.width >= original.contentMinSize.width
        && original.contentLayoutRect.width <= 1280,
      "settings uses the screen-constrained V2.1 window with sidebar")
    try capture(original, name: "settings-file-search.png")
    try await verifyFileSettingsLayout(coordinator)
    if fileSearchOnly { return settings }
    try await verifyWorkflowWindowSizing(settings, window: original)
    try capture(original, name: "settings-workflow.png")
    for (index, label) in ["base64", "uuid", "password"].enumerated() where !paths.isEmpty {
      try clickWorkflowControl("importAnchor", in: original)
      try await waitFor("Settings Import button accepts the \(label) package") {
        filePickerCalls == index + 1
      }
      try await Task.sleep(for: .milliseconds(120))
      try capture(original, name: "workflow-editor-\(label).png")
      if label == "base64" {
        try await verifyScriptSheet(in: original, store: editorStore)
      }
    }
    if !paths.isEmpty {
      try await verifyWorkflowPopout(in: original)
    }

    settings.showPane(.gateway)
    try await Task.sleep(for: .milliseconds(120))
    if let w = settings.window { try capture(w, name: "settings-gateway.png") }

    return settings
  }

  private func verifyFileSettingsLayout(_ coordinator: AlfredCommandCoordinator) async throws {
    let saved = coordinator.fileSearchStore.roots
    let types = coordinator.fileSearchStore.types
    defer { try? coordinator.saveFileTypes(types) }
    try coordinator.saveFileTypes(
      FileSearchTypePreferences(groups: [.image, .office], customText: "fig"))
    for theme in [DevPilotTheme.daylight, .midnight] {
      let palette = DevPilotPalette(theme)
      for width: CGFloat in [560, 1100] {
        let content = FileSearchSettingsView(coordinator: coordinator)
          .frame(width: width).fixedSize(horizontal: false, vertical: true)
          .padding(12).background(palette.window).foregroundStyle(palette.text)
          .environment(\.devPilotPalette, palette)
          .environment(\.colorScheme, palette.isLight ? .light : .dark)
        let host = NSHostingView(rootView: content)
        let size = host.fittingSize
        let window = NSWindow(
          contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
          backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
        try await Task.sleep(for: .milliseconds(50))
        try check(
          abs(host.bounds.width - width - 24) < 1 && host.bounds.height > 500,
          "file settings \(theme.name) \(width) fits requested width")
        try capture(window, name: "files-\(theme.name)-\(Int(width)).png")
      }
    }
    try check(
      coordinator.fileSearchStore.roots == saved, "suggestions do not authorize any directory")
  }

  private func verifyScriptSheet(in window: NSWindow, store: WorkflowEditorStore) async throws {
    let node = try require(
      store.selectedDraft?.nodes.first { $0.kind == .runScript }, "editable imported Run Script")
    store.selectNode(node.id)
    try await waitFor("selected script exposes its editor") {
      self.workflowAnchor("editScriptAnchor", in: window) != nil
    }
    let source = try require(node.script?.source, "migrated script source")
    func sourceEditor(_ view: NSView) -> NSTextView? {
      if let text = view as? NSTextView, text.string == source { return text }
      return view.subviews.lazy.compactMap(sourceEditor).first
    }
    for save in [false, true] {
      try clickWorkflowControl("editScriptAnchor", in: window)
      try await waitFor("script editor opens with migrated code") {
        guard let content = window.attachedSheet?.contentView else { return false }
        return sourceEditor(content) != nil
      }
      let sheet = try require(window.attachedSheet, "script sheet")
      let content = try require(sheet.contentView, "script sheet content")
      let text = try require(sourceEditor(content), "script source field")
      try check(
        text.isEditable && text.bounds.width >= 450, "script source is editable at usable width")
      try check(
        !text.isAutomaticQuoteSubstitutionEnabled && !text.isAutomaticDashSubstitutionEnabled
          && !text.isRichText, "plain code preserves straight quotes and double dashes")
      let changed = source + "\n# fixture edit"
      text.insertText(
        changed, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
      try await Task.sleep(for: .milliseconds(150))
      if save { try capture(sheet, name: "workflow-run-script.png") }
      try clickWorkflowControl(save ? "saveScriptAnchor" : "cancelScriptAnchor", in: sheet)
      try await waitFor("script editor closes") { window.attachedSheet == nil }
      try check(
        store.selectedNode?.script?.source == (save ? changed : source),
        save ? "save updates only the draft script" : "cancel preserves original script")
    }
    store.mutateSelectedNode { $0 = node }
  }

  private func verifyWorkflowWindowSizing(
    _ settings: SettingsWindowController, window: NSWindow
  ) async throws {
    let visibleFrame = try require(window.screen?.visibleFrame, "settings display")
    let smallFrame = NSRect(
      x: window.frame.minX, y: window.frame.minY,
      width: min(840, window.frame.width), height: min(570, window.frame.height))
    window.setFrame(smallFrame, display: true)
    let before = window.frame
    settings.navigation.pane = .workflow
    try await waitFor("selecting Workflows expands the retained Settings window") {
      settings.window === window && window.frame.width > before.width
        && window.frame.height > before.height
    }
    let expanded = window.frame
    try check(visibleFrame.contains(expanded), "expanded Settings fits the current display")
    try await verifyFullscreen(window, label: "Settings")

    window.setFrame(smallFrame, display: true)
    settings.showPane(.workflow)
    try check(window.frame == before, "showing Workflows again respects a manual resize")
    window.performZoom(nil)
    try await waitFor("Settings supports native zoom") {
      window.frame.width > before.width && window.frame.height > before.height
        && !window.styleMask.contains(.fullScreen)
    }
    window.setFrame(visibleFrame, display: true)
    settings.showPane(.fileSearch)
    settings.showPane(.workflow)
    try check(
      window.frame.size == visibleFrame.size, "entering Workflows preserves a larger manual size")

    settings.showPane(.fileSearch)
    window.setFrame(smallFrame, display: true)
    window.close()
    settings.showPane(.workflow)
    try await waitFor("reopening directly to Workflows expands the same Settings window") {
      settings.window === window && window.isKeyWindow && window.frame.size == expanded.size
    }
    report["workflowSettingsWindow"] = [
      "before": [before.width, before.height],
      "expanded": [expanded.width, expanded.height],
      "displayVisible": [visibleFrame.width, visibleFrame.height],
    ]
  }

  private func verifyWorkflowPopout(in settings: NSWindow) async throws {
    let expandedFrame = settings.frame
    settings.setContentSize(NSSize(width: 920, height: 712))
    let compactCanvas = try require(
      workflowAnchor("canvasAnchor", in: settings), "compact workflow canvas"
    ).bounds.size
    settings.setFrame(expandedFrame, display: true)
    let expandedCanvas = try require(
      workflowAnchor("canvasAnchor", in: settings), "expanded workflow canvas"
    ).bounds.size
    try check(
      expandedCanvas.width > compactCanvas.width && expandedCanvas.height > compactCanvas.height,
      "enlarging Settings grows the actual graph viewport")
    report["embeddedWorkflowCanvas"] = [
      "compact": [compactCanvas.width, compactCanvas.height],
      "expanded": [expandedCanvas.width, expandedCanvas.height],
    ]
    let draftName = "Unsaved Workflow Window Harness Draft"
    try clickWorkflowControl("documentNameAnchor", in: settings)
    let editor = try require(settings.firstResponder as? NSTextView, "workflow name field editor")
    editor.selectAll(nil)
    editor.insertText(draftName, replacementRange: editor.selectedRange())
    try clickWorkflowControl("popoutAnchor", in: settings)
    let window = try require(
      NSApp.windows.first {
        $0.identifier?.rawValue == "devpilot.workflow.editor.window" && $0.isVisible
      }, "independent workflow editor")
    try await waitFor("independent editor becomes key") { window.isKeyWindow }
    let visibleFrame = try require(window.screen?.visibleFrame, "independent editor display")
    try check(
      window.styleMask.contains(.resizable) && visibleFrame.contains(window.frame),
      "independent editor is resizable and fits the current display")
    try clickWorkflowControl("documentNameAnchor", in: window)
    try check(
      (window.firstResponder as? NSTextView)?.string == draftName,
      "independent editor receives the same unsaved draft")
    let canvas = try require(
      workflowAnchor("canvasAnchor", in: window), "independent editor canvas")
    let windowedCanvas = canvas.bounds.size
    try await verifyFullscreen(window, label: "independent editor") {
      let fullscreenCanvas = try require(
        workflowAnchor("canvasAnchor", in: window), "fullscreen editor canvas"
      ).bounds.size
      try check(
        fullscreenCanvas.width >= windowedCanvas.width
          && fullscreenCanvas.height > windowedCanvas.height,
        "fullscreen expands the visible graph canvas")
      report["workflowCanvas"] = [
        "windowed": [windowedCanvas.width, windowedCanvas.height],
        "fullscreen": [fullscreenCanvas.width, fullscreenCanvas.height],
      ]
      try capture(window, name: "workflow-editor-fullscreen.png")
    }
    try clickWorkflowControl("popoutAnchor", in: window)
    try await waitFor("embedded editor returns when the independent window closes") {
      !window.isVisible && workflowAnchor("documentNameAnchor", in: settings) != nil
    }
    settings.makeKeyAndOrderFront(nil)
    try clickWorkflowControl("documentNameAnchor", in: settings)
    try check(
      (settings.firstResponder as? NSTextView)?.string == draftName,
      "returning from fullscreen preserves the unsaved draft in Settings")
  }

  private func verifyFullscreen(
    _ window: NSWindow, label: String, whileFullscreen: () throws -> Void = {}
  ) async throws {
    let green = try require(window.standardWindowButton(.zoomButton), "\(label) green button")
    try check(
      window.collectionBehavior.contains(.fullScreenPrimary) && green.isEnabled && !green.isHidden,
      "\(label) exposes native fullscreen")
    var didEnter = false
    var didExit = false
    let entry = NotificationCenter.default.publisher(
      for: NSWindow.didEnterFullScreenNotification, object: window
    ).sink { _ in didEnter = true }
    let exit = NotificationCenter.default.publisher(
      for: NSWindow.didExitFullScreenNotification, object: window
    ).sink { _ in didExit = true }
    defer {
      entry.cancel()
      exit.cancel()
    }
    green.performClick(nil)
    try await waitFor("\(label) enters fullscreen", timeout: .seconds(8)) {
      didEnter && window.styleMask.contains(.fullScreen)
    }
    try whileFullscreen()
    window.toggleFullScreen(nil)
    try await waitFor("\(label) exits fullscreen", timeout: .seconds(8)) {
      didExit && !window.styleMask.contains(.fullScreen)
    }
    if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
    window.makeKeyAndOrderFront(nil)
    try await waitFor("\(label) accepts input again after fullscreen") {
      if !window.isKeyWindow && NSApp.isActive && window.isOnActiveSpace {
        window.makeKey()
      }
      return window.isKeyWindow
    }
  }

  private func workflowAnchor(_ name: String, in window: NSWindow) -> NSView? {
    guard let view = window.contentView else { return nil }
    view.layoutSubtreeIfNeeded()
    func find(in root: NSView) -> NSView? {
      if root.identifier?.rawValue == "devpilot.workflow.editor.\(name)" { return root }
      return root.subviews.lazy.compactMap(find).first
    }
    return find(in: view)
  }

  private func clickWorkflowControl(_ name: String, in window: NSWindow) throws {
    let anchor = try require(workflowAnchor(name, in: window), "workflow \(name)")
    let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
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
    defaults: UserDefaults, store: WorkflowDocumentStore, board: NSPasteboard
  ) async throws {
    let packagePaths = fixturePaths
    guard !packagePaths.isEmpty else { return }
    try check(packagePaths.count == 3, "three upstream Alfred archives supplied")
    var base64 = try coordinator.importWorkflowDocument(from: URL(fileURLWithPath: packagePaths[0]))
    var uuid = try coordinator.importWorkflowDocument(from: URL(fileURLWithPath: packagePaths[1]))
    var password = try coordinator.importWorkflowDocument(
      from: URL(fileURLWithPath: packagePaths[2]))
    try check(
      coordinator.workflowDocuments.isEmpty && !base64.isEnabled
        && base64.compiledEntries().count == 4
        && base64.compiledEntries().allSatisfy(\.isRunnable)
        && [uuid, password].allSatisfy { document in
          !document.isEnabled && document.compiledEntries().allSatisfy { !$0.isRunnable }
        },
      "imports start disabled and only reviewed Base64 branches resolve")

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

    let decode = try require(base64.nodes.firstIndex { $0.keyword == "decode" }, "decode trigger")
    base64.nodes[decode].keyword = "decode text"
    _ = try replace(&uuid, entry: "uuid", kind: .uuid)
    let pw = try replace(&password, entry: "pw", kind: .password)
    try check(password.nodes[pw.action].password.length == 16, "Alfred password default imported")
    password.nodes[pw.action].password = .init(
      length: 23, letters: false, digits: true, punctuation: false)
    base64.isEnabled = true
    uuid.isEnabled = true
    password.isEnabled = true
    var legacy = base64
    for index in legacy.nodes.indices
    where legacy.nodes[index].sourceType == "alfred.workflow.action.terminalcommand" {
      legacy.nodes[index].kind = .unsupported
    }
    let legacyData = try JSONEncoder().encode(legacy)
    var oldDocument = try require(
      JSONSerialization.jsonObject(with: legacyData) as? [String: Any], "legacy graph")
    oldDocument.removeValue(forKey: "base64ActionsReviewed")
    defaults.set(
      try JSONSerialization.data(withJSONObject: ["version": 1, "documents": [oldDocument]]),
      forKey: WorkflowDocumentStore.storageKey)
    try check(try store.load() == [base64], "old Base64 graph recovers both terminal actions")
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

    let reloaded = AlfredCommandCoordinator(
      fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
      gatewayStore: GatewayPreferencesStore(preferences: defaults),
      hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
      fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      workflowDocumentStore: store)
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
    let termInput = "  中文 $HOME 'demo'  \n"
    let termEncoded = Data(termInput.utf8).base64EncodedString()
    let boardRevision = board.changeCount
    submit("encode term " + termInput)
    try await waitFor("encode term takes precedence over encode and returns literal UTF-8") {
      coordinator.streamOutput == termEncoded
    }
    submit("decode term " + termEncoded)
    try await waitFor("decode term returns the original text in the workbench") {
      coordinator.streamOutput == termInput
    }
    try check(board.changeCount == boardRevision, "term results do not write the pasteboard")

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

  private func verifyClipboardHistoryHandoff(
    from original: NSWindow, board: NSPasteboard, clipboard: ClipboardController,
    history: ClipboardPanelController
  ) async throws {
    let workbench = QuickCommandPanelController(clipboard: clipboard)
    workbench.onOpenHistoryEntry = { [weak workbench] query, entryID in
      history.show(query: query, selecting: entryID, returningTo: workbench?.closeForPanelSwitch())
    }
    defer { workbench.close() }
    clipboard.setCaptureEnabled(true)
    try await waitFor("history is ready before the first handoff copy") {
      clipboard.captureStatus == .monitoring && !clipboard.isHistoryBusy
    }
    let query = "handoff"
    let selectedText = "\(query)\nOlder entry 🧪"
    let firstMatch = "\(query)\nNewer entry"
    for text in [selectedText, firstMatch, "Unrelated entry"] {
      board.clearContents()
      try check(board.setString(text, forType: .string), "seed isolated clipboard entry")
      await clipboard.pollNow()
    }
    let selectedID = try require(
      clipboard.entries.first { $0.text == selectedText }?.id, "older clipboard fixture UUID")

    func openSelectedHistory(for action: String) async throws -> NSWindow {
      // Key-window and Workspace activation notifications can arrive on separate turns.
      try await waitFor("Settings owns foreground focus before handoff for \(action)") {
        original.isKeyWindow && NSApp.keyWindow === original && NSApp.isActive
          && NSWorkspace.shared.frontmostApplication?.processIdentifier
            == NSRunningApplication.current.processIdentifier
      }
      workbench.show()
      let window = try require(workbench.window, "clipboard handoff Workbench window")
      try await waitFor("Workbench takes key focus before \(action)") { window.isKeyWindow }
      workbench.applyInputText(query)
      workbench.forceClipboardSearch()
      try check(
        workbench.hudState.historyEntries.map(\.text) == [firstMatch, selectedText],
        "Workbench filters same-title clipboard fixtures before \(action)")
      try sendKey("\u{F701}", keyCode: kVK_DownArrow, to: window)
      try check(
        workbench.hudState.selectedIndex == 1
          && workbench.hudState.historyEntries[1].id == selectedID,
        "Down selects the older clipboard UUID before \(action)")
      try sendKey("\r", keyCode: kVK_Return, to: window)
      let destination = try require(history.window, "full history after Workbench Return")
      try await waitFor("full history receives the query and key focus before \(action)") {
        workbench.window == nil && destination.isKeyWindow
          && (destination.firstResponder as? NSTextView)?.string == query
      }
      return destination
    }

    let changeCount = board.changeCount
    let escapeWindow = try await openSelectedHistory(for: "Escape")
    try sendKey("\u{1B}", keyCode: kVK_Escape, to: escapeWindow)
    try await waitFor("Escape from handed-off history restores the original Settings window") {
      history.window == nil && original.isKeyWindow && NSApp.keyWindow === original
    }
    try check(board.changeCount == changeCount, "Escape leaves the isolated clipboard untouched")

    let copyWindow = try await openSelectedHistory(for: "copy")
    try sendKey("\r", keyCode: kVK_Return, to: copyWindow)
    try check(
      history.window == nil && board.data(forType: .string) == Data(selectedText.utf8),
      "full history copies the exact Workbench UUID even when the first row shares its title")
    try await waitFor("copying from handed-off history restores the original Settings window") {
      original.isKeyWindow && NSApp.keyWindow === original
    }
  }

  private func verifyPanelFocus(
    from original: NSWindow, panel: QuickCommandPanelController, defaults: UserDefaults,
    coordinator: AlfredCommandCoordinator, openWorkbench: () -> Void, openFileSearch: () -> Void
  ) async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = ClipboardController(
      directory: output.appendingPathComponent("unused-clipboard"), defaults: defaults,
      pasteboard: SystemClipboardPasteboard(pasteboard: { board }),
      hotKey: HarnessClipboardKey([]), frontmost: { "com.devpilot.synthetic-editor" },
      automaticMonitoring: false)
    let history = ClipboardPanelController(model: clipboard)
    let focusTrace = ClipboardFocusTrace(presenter: history)
    defer { focusTrace.finish(in: output) }
    let fileSearchAction = coordinator.onToggleFileSearch
    coordinator.onToggleFileSearch = {
      panel.hudState.clipboardShortcutIndex = clipboard.activeShortcut?.quickCopyIndex
      panel.toggleFileSearch(returningTo: history.closeForPanelSwitch())
    }
    defer {
      coordinator.onToggleFileSearch = fileSearchAction
      history.close()
      clipboard.shutdown()
    }
    original.makeKeyAndOrderFront(nil)
    try await waitFor("settings window takes focus") { original.isKeyWindow }
    if !fileSearchOnly {
      focusTrace.record("before Workbench handoff")
      clipboard.start()
      try await verifyClipboardHistoryHandoff(
        from: original, board: board, clipboard: clipboard, history: history)
      focusTrace.record("after Workbench handoff")
      history.show()
      try await waitFor("clipboard takes focus") { history.window?.isKeyWindow == true }
      panel.show(returningTo: history.closeForPanelSwitch())
      try await waitFor("workbench takes focus from clipboard") {
        panel.window?.isKeyWindow == true
      }
      panel.dismissReturningFocus()
      try await waitFor("switching panels restores the original window") { original.isKeyWindow }
      history.show()
      try await waitFor("clipboard becomes key again before the Settings handoff") {
        history.window?.isKeyWindow == true
      }
      // Let WindowServer settle the nonactivating panel's focus claim before requesting the next one.
      await Task.yield()
      original.makeKeyAndOrderFront(nil)
      try await waitFor("settings retakes focus from clipboard") { original.isKeyWindow }
      try check(history.closeForPanelSwitch() == nil, "inactive panel drops its stale focus target")
    }

    let fixture = Bundle.main.bundleURL.deletingLastPathComponent()
      .appendingPathComponent("FocusFixture.app")
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    configuration.createsNewApplicationInstance = true
    let token = UUID()
    let payload = NSPasteboard(name: .init("devpilot.paste.\(token)"))
    let receipt = NSPasteboard(name: .init("devpilot.receipt.\(token)"))
    defer {
      payload.releaseGlobally()
      receipt.releaseGlobally()
    }
    configuration.arguments = ["--focus-fixture", token.uuidString]
    let otherApp = try await NSWorkspace.shared.openApplication(
      at: fixture, configuration: configuration)
    defer { otherApp.terminate() }
    try await waitFor("another application is active with Settings still open") {
      !NSApp.isActive && original.isVisible
        && NSWorkspace.shared.frontmostApplication?.processIdentifier == otherApp.processIdentifier
    }
    let foreground = otherApp.processIdentifier
    func hasWindowOrder(panelWindow: NSWindow? = nil) -> Bool {
      guard
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
          as? [[String: Any]],
        let fixtureIndex = windows.firstIndex(where: {
          $0[kCGWindowOwnerPID as String] as? Int32 == foreground
            && $0[kCGWindowLayer as String] as? Int == 0
        }),
        let settingsIndex = windows.firstIndex(where: {
          $0[kCGWindowNumber as String] as? Int == original.windowNumber
        })
      else { return false }
      guard fixtureIndex < settingsIndex, !original.isKeyWindow else { return false }
      guard let panelWindow else { return true }
      guard
        let panelIndex = windows.firstIndex(where: {
          $0[kCGWindowNumber as String] as? Int == panelWindow.windowNumber
        })
      else { return false }
      return panelIndex < fixtureIndex && panelWindow.isKeyWindow
    }

    func checkSettledOrder(_ window: NSWindow, _ label: String) async throws {
      try await waitFor(label) { hasWindowOrder(panelWindow: window) }
      // Activation and window order notifications can arrive after makeKey returns.
      try await Task.sleep(for: .milliseconds(200))
      try check(hasWindowOrder(panelWindow: window), "\(label) after WindowServer settles")
    }
    try await waitFor("Settings is ordered behind the fixture document") {
      hasWindowOrder()
    }
    if !fileSearchOnly {
      history.show()
      let historyWindow = try require(history.window, "clipboard history window")
      try await checkSettledOrder(historyWindow, "clipboard sits above the fixture and Settings")
      try sendKey("x", keyCode: kVK_ANSI_X, to: historyWindow)
      try check(
        (historyWindow.firstResponder as? NSTextView)?.string == "x",
        "the background clipboard shortcut accepts text in its search field")
      panel.show(returningTo: history.closeForPanelSwitch())
      let switchedWindow = try require(panel.window, "workbench after clipboard switch")
      try await checkSettledOrder(
        switchedWindow, "switched workbench sits above the fixture and Settings")
      try check(history.window == nil, "switching to the workbench closes clipboard")
      try sendKey("\u{1B}", keyCode: kVK_Escape, to: switchedWindow)
      try await waitFor("Escape hands focus back with Settings still behind the fixture") {
        panel.window == nil && hasWindowOrder()
          && NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
      }
    }

    openWorkbench()
    let directWindow = try require(panel.window, "workbench from its own shortcut")
    try await checkSettledOrder(
      directWindow, "direct workbench sits above the fixture and Settings")
    try sendKey("uuid", keyCode: kVK_ANSI_U, to: directWindow)
    try await waitFor("the direct workbench accepts keyboard input and resolves it") {
      (directWindow.firstResponder as? NSTextView)?.string == "uuid"
        && coordinator.candidates.contains { $0.copyValue != nil }
    }
    panel.applyInputText("/find ")
    try check(coordinator.candidates.first?.id == "fs.chooseRoot", "directory picker is available")
    let cancelPicker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let picker = NSApp.modalWindow as? NSOpenPanel else { return }
        self?.report["directoryPickerKeptWorkbench"] =
          coordinator.isChoosingFileSearchRoot && panel.isPanelVisible
        picker.cancel(nil)
      }
    }
    RunLoop.main.add(cancelPicker, forMode: .modalPanel)
    defer { cancelPicker.invalidate() }
    try sendKey("\r", keyCode: kVK_Return, to: directWindow)
    cancelPicker.invalidate()
    try check(
      report["directoryPickerKeptWorkbench"] as? Bool == true,
      "the real modal directory picker keeps its workbench open")
    try await waitFor("canceling the directory picker returns key focus to the workbench") {
      panel.window === directWindow && directWindow.isKeyWindow
        && directWindow.firstResponder is NSTextView && !coordinator.isChoosingFileSearchRoot
    }
    try sendKey("\u{1B}", keyCode: kVK_Escape, to: directWindow)
    try await waitFor("Escape after the picker restores the fixture with Settings behind it") {
      panel.window == nil && hasWindowOrder()
        && NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
    }

    openFileSearch()
    let fileWindow = try require(panel.window, "file search from its own shortcut")
    try await checkSettledOrder(
      fileWindow, "direct file search sits above the fixture and Settings")
    try check(
      panel.mode == .fileSearch && (fileWindow.firstResponder as? NSTextView)?.string == ""
        && coordinator.candidates.first?.id == "fs.chooseRoot",
      "the direct file shortcut starts with an empty file search and a focused editor")
    try sendKey("r", keyCode: kVK_ANSI_R, to: fileWindow)
    try check(
      panel.mode == .fileSearch && (fileWindow.firstResponder as? NSTextView)?.string == "r",
      "the direct file search accepts keyboard input and stays in file mode")
    try sendKey("\u{1B}", keyCode: kVK_Escape, to: fileWindow)
    try await waitFor("file search Escape returns to the fixture with Settings behind it") {
      panel.window == nil && !fileWindow.isVisible && hasWindowOrder()
        && NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
    }

    if fileSearchOnly { return }

    // The receiver accepts only marked writes from the production copy path.
    let expected = "Queue handoff\n测试 🧪"
    let transfer = ClipboardController(
      directory: output.appendingPathComponent("queue-handoff"), defaults: defaults,
      pasteboard: SystemClipboardPasteboard(pasteboard: { payload }),
      hotKey: HarnessClipboardKey([]), frontmost: { "com.devpilot.synthetic-editor" },
      automaticMonitoring: false)
    transfer.start()
    defer { transfer.shutdown() }
    transfer.setCaptureEnabled(true)
    try await waitFor("queue is ready before the first handoff copy") {
      transfer.captureStatus == .monitoring && !transfer.isHistoryBusy
    }
    payload.clearContents()
    try check(payload.setString(expected, forType: .string), "seed queue on dedicated board")
    await transfer.pollNow()
    payload.clearContents()
    let entry = try require(transfer.entries.first, "queue fixture entry")
    transfer.enqueuePaste(entry)
    let queuePanel = ClipboardPanelController(model: transfer)
    defer { queuePanel.close() }
    queuePanel.show()
    let queueWindow = try require(queuePanel.window, "queue window above external editor")
    try await checkSettledOrder(queueWindow, "external queue copy starts from focused panel")
    try check(receipt.data(forType: .string) == nil, "editor has not consumed the seed")
    try sendKey("c", keyCode: kVK_ANSI_C, to: queueWindow, modifiers: [.option, .command])
    try await waitFor("external editor consumes the queued text with original focus") {
      queuePanel.window == nil && transfer.pasteQueue.isEmpty && hasWindowOrder()
        && NSWorkspace.shared.frontmostApplication == otherApp
        && receipt.data(forType: .string) == Data(expected.utf8)
    }

    for cycle in 1...10 {
      history.show()
      try await waitFor("cycle \(cycle): clipboard takes key focus") {
        history.window?.isKeyWindow == true
      }
      panel.show(returningTo: history.closeForPanelSwitch())
      let workbench = try require(panel.window, "cycle \(cycle): switched workbench")
      try await waitFor("cycle \(cycle): exactly one panel above the fixture") {
        history.window == nil && hasWindowOrder(panelWindow: workbench)
          && NSApp.windows.filter {
            $0.isVisible
              && ["devpilot.clipboard.window", "devpilot.quickCommand"]
                .contains($0.identifier?.rawValue ?? "")
          }.count == 1
      }
      try sendKey("\u{1B}", keyCode: kVK_Escape, to: workbench)
      try await waitFor("cycle \(cycle): no open panel and the fixture remains frontmost") {
        panel.window == nil && !workbench.isVisible && hasWindowOrder()
          && NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
      }
    }
  }

  private func sendKey(
    _ characters: String, keyCode: Int, to window: NSWindow,
    modifiers: NSEvent.ModifierFlags = []
  ) throws {
    let event = try require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: UInt16(keyCode)),
      "keyboard input event")
    window.sendEvent(event)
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

  private func waitFor(
    _ label: String, timeout: Duration = .seconds(3), condition: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + timeout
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
