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

  private func runAll() async throws {
    let defaults = try require(UserDefaults(suiteName: suite), "isolated defaults")
    defaults.removePersistentDomain(forName: suite)

    let fsStore = FileSearchPreferencesStore(preferences: defaults)
    let gwStore = GatewayPreferencesStore(preferences: defaults)
    let hkStore = QuickCommandHotKeyPreferencesStore(preferences: defaults)
    let credStore = KeychainGatewayCredentialStore(service: "com.bingooyong.MacDevPilot.test.\(UUID().uuidString)")
    let coordinator = AlfredCommandCoordinator(
      fileSearchStore: fsStore, gatewayStore: gwStore, hotKeyStore: hkStore, credentialStore: credStore)
    try check(
      coordinator.hotKeySettings.enabled
        && coordinator.hotKeySettings.shortcut == .defaultQuickCommand
        && coordinator.hotKeySettings.shortcut.displayTitle == "⌥Space",
      "Quick Command Workbench defaults to enabled Option+Space (⌥Space) global hotkey")
    let panel = QuickCommandPanelController(extensionsApproved: true)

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
    try check(panel.hudState.candidates.count >= 12, "empty HUD shows full built-in command catalog")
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
    let namedBoard = NSPasteboard(name: NSPasteboard.Name("test.devpilot.transient.\(UUID().uuidString)"))
    defer { namedBoard.releaseGlobally() }
    let copied = SystemClipboardPasteboard.writeTransient("TestSecret#12345", concealed: true, board: namedBoard)
    let types = Set((namedBoard.pasteboardItems?.first?.types ?? []).map(\.rawValue))
    try check(
      copied
        && types.contains(SystemClipboardPasteboard.transientType.rawValue)
        && types.contains(SystemClipboardPasteboard.concealedType.rawValue)
        && types.contains(SystemClipboardPasteboard.restoreMarkerType.rawValue),
      "transient secret copy sets transient, concealed, and self-write marker types")

    // 3. Real isolated File Search fixture (/var alias + .env hard exclusion)
    let rootDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-alfred-harness-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: false)
    tempRoot = rootDir
    try Data("hello".utf8).write(to: rootDir.appendingPathComponent("README.md"))
    try Data("notes".utf8).write(to: rootDir.appendingPathComponent("architecture-plan.md"))
    try Data("SECRET=1".utf8).write(to: rootDir.appendingPathComponent(".env"))
    try Data("KEY".utf8).write(to: rootDir.appendingPathComponent("server.pem"))

    coordinator.authorizeFileSearchRoot(url: rootDir)
    try await Task.sleep(for: .milliseconds(350))
    panel.applyInputText("/find md")
    try await Task.sleep(for: .milliseconds(250))
    let names = panel.hudState.candidates.compactMap { $0.fileResult?.displayName }
    try check(
      names.contains("README.md") && names.contains("architecture-plan.md")
        && !names.contains(".env") && !names.contains("server.pem"),
      "file search finds authorized files and hard-excludes .env and .pem")
    if let win = panel.window { try capture(win, name: "hud-filesearch.png") }

    // 4. Deterministic Workflow execution inside HUD
    panel.applyInputText(#"/wf json {"b":2,"a":1}"#)
    try await Task.sleep(for: .milliseconds(100))
    _ = coordinator.executePrimary(at: 0, mode: .workflow, rawText: #"json {"b":2,"a":1}"#)
    try await Task.sleep(for: .milliseconds(250))
    try check(
      coordinator.streamOutput.contains("\"a\" : 1") && !coordinator.workflowRunHistory.isEmpty,
      "workflow preset runs deterministic DAG and updates HUD stream drawer + run history")
    if let win = panel.window { try capture(win, name: "hud-workflow.png") }

    // 5. Native Dictionary L0 translation check
    panel.applyInputText("tr apple")
    try await Task.sleep(for: .milliseconds(120))
    try check(
      !panel.hudState.candidates.isEmpty,
      "translation query renders L0/gateway candidates cleanly")

    panel.close()
    try check(panel.window == nil, "QuickCommandPanel closes synchronously cleanly")

    // 6. ALF-001 fail-closed peer-metrics verification
    let pubProfile = try GatewayProfile(
      name: "test-cloud", baseURL: "https://api.example.invalid/v1", modelID: "gpt-4.1-mini",
      credentialReference: "api-key", trustClass: .publicCloud, endpointRevision: 1)
    let pubEvidence = GatewayEndpointEvidence(
      baseURL: try require(URL(string: pubProfile.baseURL), "baseURL"),
      resolvedAddresses: ["93.184.216.34"], connectedAddress: "93.184.216.34",
      tlsServerName: "api.example.invalid", usedProxy: false,
      endpointRevision: 1, addressBindingVerified: true)
    var rejectedMissingMetrics = false
    do {
      try EphemeralHTTPSGatewayTransport.verifyPeerMetrics(
        hasMetrics: false, remoteAddress: nil, usedProxy: false,
        profile: pubProfile, expectedEvidence: pubEvidence)
    } catch GatewayTransportError.endpointNotBound { rejectedMissingMetrics = true }
    var rejectedNilIP = false
    do {
      try EphemeralHTTPSGatewayTransport.verifyPeerMetrics(
        hasMetrics: true, remoteAddress: nil, usedProxy: false,
        profile: pubProfile, expectedEvidence: pubEvidence)
    } catch GatewayTransportError.endpointNotBound { rejectedNilIP = true }
    var rejectedMismatchedIP = false
    do {
      try EphemeralHTTPSGatewayTransport.verifyPeerMetrics(
        hasMetrics: true, remoteAddress: "127.0.0.1", usedProxy: false,
        profile: pubProfile, expectedEvidence: pubEvidence)
    } catch GatewayTransportError.endpointNotBound { rejectedMismatchedIP = true }
    var rejectedProxy = false
    do {
      try EphemeralHTTPSGatewayTransport.verifyPeerMetrics(
        hasMetrics: true, remoteAddress: "93.184.216.34", usedProxy: true,
        profile: pubProfile, expectedEvidence: pubEvidence)
    } catch GatewayTransportError.endpointNotBound { rejectedProxy = true }
    try EphemeralHTTPSGatewayTransport.verifyPeerMetrics(
      hasMetrics: true, remoteAddress: "93.184.216.34", usedProxy: false,
      profile: pubProfile, expectedEvidence: pubEvidence)
    try check(
      rejectedMissingMetrics && rejectedNilIP && rejectedMismatchedIP && rejectedProxy,
      "ALF-001 HTTPS transport fails closed on missing/nil/proxied/mismatched peer metrics")

    // 7. Render Settings with all 3 new panes (left sidebar navigation rail, 920x680)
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
      try check(Int(w.contentRect(forFrameRect: w.frame).width.rounded()) == 920, "expanded settings uses 920pt width with sidebar")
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
