import AppKit
import Carbon.HIToolbox
import DevPilotCore
import SwiftUI

private actor HarnessCatalogRuntime: ServiceCatalogControlling {
  let running: Bool
  let httpStatus: Int?
  private(set) var probeCalls = 0
  private(set) var startCalls = 0
  private(set) var stopCalls = 0
  private(set) var cancelCalls = 0
  private var serviceStates: [String: Bool] = [:]
  private var statusOverride: ServiceStatus?
  private var httpStatusOverride: Int?
  private var conflictingPorts: [UInt16] = []

  init(running: Bool = true, httpStatus: Int? = nil) {
    self.running = running
    self.httpStatus = httpStatus
  }
  func updateConfiguration(_ snapshot: ConfigSnapshot?) async {}
  func setStatus(
    _ status: ServiceStatus?, httpStatus: Int? = nil, conflictingPorts: [UInt16] = []
  ) {
    statusOverride = status
    httpStatusOverride = httpStatus
    self.conflictingPorts = conflictingPorts
  }
  func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    probeCalls += 1
    if let statusOverride {
      return .init(
        status: statusOverride, conflictingPorts: conflictingPorts,
        http: httpStatusOverride.map { .init(statusCode: $0) })
    }
    if service.id == "dsh.web", let httpStatus {
      return .init(
        status: .unhealthy, canStart: false, canStop: true,
        http: .init(statusCode: httpStatus))
    }
    let running = serviceStates[service.id] ?? running
    return .init(
      status: running ? .running : .stopped, message: "Synthetic service status",
      canStart: !running, canStop: running)
  }
  func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async -> CatalogOperationOutcome
  {
    startCalls += 1
    serviceStates[service.id] = true
    return .init(succeeded: true, message: "Synthetic start")
  }
  func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    .init(
      serviceID: service.id, message: "Synthetic target; no real process is controlled.",
      expiresAt: Date().addingTimeInterval(30))
  }
  func stop(_ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot)
    async -> CatalogOperationOutcome
  {
    stopCalls += 1
    serviceStates[service.id] = false
    return .init(succeeded: true, message: "Synthetic stop")
  }
  func cancelStop(_ proposal: CatalogStopProposal) async { cancelCalls += 1 }
}

private struct HarnessPortListeners: ListenerScanning, KnownServiceResolving,
  ProcessDetailsProviding, PortAuditRecording
{
  static let conflictPort: UInt16 = 30_080
  private let start = Date(timeIntervalSince1970: 1_700_000_000)

  func scan(scope: PortScanScope) async -> ListenerScanResult {
    let rows: [(UInt16, Int32, String)] = [
      (Self.conflictPort, 42_080, "ConflictListener"),
      (30_081, 42_081, "PriorListener"),
      (30_080 + 1_000, 42_082, "Process-30080"),
    ]
    let sockets = rows.compactMap { port, pid, name -> PortSocketObservation? in
      switch scope {
      case .allVisible: break
      case .port(let expected) where expected == port: break
      case .process(let expected) where expected == pid: break
      default: return nil
      }
      return PortSocketObservation(
        pid: pid, uid: getuid(), processName: name, fileDescriptor: "21",
        address: "127.0.0.1", port: port, family: .ipv4, identity: processIdentity(pid))
    }
    return ListenerScanResult(
      scope: scope, observedAt: Date(), elapsed: .zero, sockets: sockets, status: .ready)
  }

  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    .init(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: "synthetic-settings-route", associations: [:], isComplete: true)
  }

  func identity(for pid: Int32) async throws -> ProcessIdentity { processIdentity(pid) }

  func details(identity: ProcessIdentity, includeArguments: Bool) async -> ProcessDetailsResult {
    .init(identity: identity, observedAt: Date())
  }

  func validatedDirectory(identity: ProcessIdentity) async throws -> URL {
    throw ProcessDetailsIssue.invalidDirectory
  }

  func append(_ event: PortAuditEvent) async throws {
    throw HarnessFailure.assertion("Navigation must not produce a port audit event")
  }

  private func processIdentity(_ pid: Int32) -> ProcessIdentity {
    .init(
      pid: pid, uid: getuid(), startedAt: start,
      executableURL: URL(fileURLWithPath: "/synthetic/settings-route/listener"))
  }
}

@MainActor private final class HarnessLogin: LoginItemControlling {
  var status: LoginItemStatus = .notRegistered
  private(set) var mutations = 0
  func setEnabled(_ enabled: Bool) async throws {
    mutations += 1
    status = enabled ? .enabled : .notRegistered
  }
  func openSystemSettings() { mutations += 1 }
}

private enum HarnessFailure: Error { case assertion(String) }

@MainActor private final class HarnessChromeOpener: ChromeOpening {
  enum Mode { case success, missing, failure }
  var mode = Mode.success
  private(set) var urls: [URL] = []

  func open(_ url: URL) async throws {
    urls.append(url)
    switch mode {
    case .success: return
    case .missing: throw ChromeOpenError.notInstalled
    case .failure: throw NSError(domain: "synthetic-private-error", code: 1)
    }
  }
}

@main struct NativeSettingsHarness {
  @MainActor static func main() {
    // Only injected fake services and isolated preferences are reachable from this App.
    // Interactive review gets a finite ten-minute window and then exits automatically.
    let lifetime: TimeInterval = CommandLine.arguments.contains("--interactive") ? 620 : 60
    DispatchQueue.global().asyncAfter(deadline: .now() + lifetime) { exit(70) }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let delegate = HarnessDelegate()
    application.delegate = delegate
    application.run()
    withExtendedLifetime(delegate) {}
  }
}

@MainActor private final class HarnessDelegate: NSObject, NSApplicationDelegate {
  private var interactiveMenuWindow: NSWindow?
  func applicationDidFinishLaunching(_ notification: Notification) {
    Task {
      do {
        try await verify()
        exit(0)
      } catch {
        FileHandle.standardError.write(Data("Settings harness failed: \(error)\n".utf8))
        exit(1)
      }
    }
  }

  private func verify() async throws {
    guard
      CommandLine.arguments.count == 2
        || (CommandLine.arguments.count == 3 && CommandLine.arguments[2] == "--interactive")
    else {
      throw HarnessFailure.assertion("Expected one output directory and optional --interactive")
    }
    let interactive = CommandLine.arguments.contains("--interactive")
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-ui-" + UUID().uuidString)
    try FileManager.default.createDirectory(
      at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: temporary) }
    let suite = "com.devpilot.settings-harness." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw HarnessFailure.assertion("Isolated defaults unavailable")
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("/tmp/synthetic-deepseek-harness", forKey: "devpilot.dsh.workingDirectory")
    let preferences = MaintenancePreferencesStore(preferences: defaults)
    let portsPreferences = PortsPreferencesStore(preferences: defaults)
    let uiPreferences = ServiceCatalogPreferencesStore(preferences: defaults)
    let repository = try ConfigRepository(directory: temporary.appendingPathComponent("settings"))
    try await repository.initializeIfMissing(syntheticConfiguration())
    let runtime = HarnessCatalogRuntime()
    let catalog = ServiceCatalogModel(
      repository: repository, preferences: uiPreferences, runtime: runtime)
    await catalog.load()
    try uiPreferences.save(
      Dictionary(
        uniqueKeysWithValues: catalog.services.map { service in
          (
            service.id,
            ServiceCatalogPreferences(
              visible: service.id == "colima.default" || service.id == "dsh.web")
          )
        }), expectedRevision: uiPreferences.revision)
    let loginController = HarnessLogin()
    let login = LoginItemModel(controller: loginController)
    let toolbox = try await verifyBundledToolbox(defaults: defaults, directory: temporary)
    let presenter = SettingsWindowController(
      preferences: preferences, login: login, portsPreferences: portsPreferences, catalog: catalog,
      toolbox: toolbox)
    let openSettings = presenter.showSettings
    openSettings()
    try await waitUntil("settings opens visible and key") {
      presenter.window?.isVisible == true && presenter.window?.isKeyWindow == true
    }
    guard let original = presenter.window, original.contentLayoutRect.width <= 1280,
      original.contentLayoutRect.width >= original.contentMinSize.width,
      original.styleMask.contains(.resizable),
      NSApplication.shared.isActive, original.identifier?.rawValue == "devpilot.settingsWindow",
      original.contentView is NSHostingView<SettingsView>
    else {
      throw HarnessFailure.assertion("Settings window is not visible, key, active and resizable")
    }
    try catalog.setPreference(ServiceCatalogPreferences(visible: false), for: "colima.default")
    original.close()
    try await waitUntil("settings closes") { !original.isVisible }
    openSettings()
    try await waitUntil("settings reopens visible and key") {
      original.isVisible && original.isKeyWindow
    }
    guard presenter.window === original, !catalog.preference(for: "colima.default").visible else {
      throw HarnessFailure.assertion("Reopening did not reuse the window and preferences")
    }
    try catalog.setPreference(ServiceCatalogPreferences(), for: "colima.default")
    presenter.showPane(.toolbox)
    guard presenter.navigation.pane == .toolbox, presenter.window === original else {
      throw HarnessFailure.assertion("ToolDock did not open in the retained Settings window")
    }
    presenter.showPane(.services)
    try await verifyEditor(
      catalog: catalog, repository: repository, runtime: runtime, window: original,
      preferences: preferences, ports: portsPreferences, login: login)
    guard loginController.mutations == 0 else {
      throw HarnessFailure.assertion("Settings changed login registration")
    }
    // Keep an owned foreground window open while the panel awaits a new capture.
    try await verifyClipboard(
      temporary: temporary, defaults: defaults, output: output, returnFocusWindow: original)
    original.close()
    try await verifyLifecycleNavigation(
      repository: repository, preferences: preferences, ports: portsPreferences,
      uiPreferences: uiPreferences, login: login)
    try await verifyConflictPortRoundTrip(
      temporary: temporary, preferences: preferences, ports: portsPreferences,
      uiPreferences: uiPreferences, login: login)
    try await verifyStopConfirmation(catalog: catalog, runtime: runtime, openSettings: openSettings)
    try await verifyBrowserShortcuts(temporary: temporary, output: output)

    let scenarios: [(String, ColorScheme, Bool, Int?)] = [
      ("menu-running-light", .light, true, nil),
      ("menu-running-dark", .dark, true, nil),
      ("menu-stopped-light", .light, false, nil),
      ("menu-auth-required-dark", .dark, true, 401),
      ("menu-access-denied-light", .light, true, 403),
    ]
    for (name, color, running, httpStatus) in scenarios {
      let menuRuntime = HarnessCatalogRuntime(running: running, httpStatus: httpStatus)
      let model = ServiceCatalogModel(
        repository: repository, preferences: uiPreferences, runtime: menuRuntime)
      await model.load()
      await model.approve(serviceID: "colima.default", expectedRevision: model.revision)
      await model.approve(serviceID: "dsh.web", expectedRevision: model.revision)
      model.refresh(serviceID: "colima.default")
      model.refresh(serviceID: "dsh.web")
      try await waitUntil("synthetic menu observations") { model.observations.count == 2 }
      if let httpStatus {
        guard let observation = model.observations["dsh.web"],
          observation.statusTitle == (httpStatus == 401 ? "需要认证" : "访问受限"),
          observation.detailMessage.contains(String(httpStatus)),
          observation.status == .unhealthy, !observation.canStart, observation.canStop
        else {
          throw HarnessFailure.assertion(
            "Authentication diagnostics lost evidence or changed controls")
        }
      }
      try render(
        ServiceMenuView(model: model, onOpenSettings: openSettings),
        size: NSSize(width: 480, height: 640),
        scheme: color, destination: output.appendingPathComponent(name + ".png"))
    }
    try catalog.setPreference(ServiceCatalogPreferences(visible: false), for: "colima.default")
    try catalog.setPreference(ServiceCatalogPreferences(visible: false), for: "dsh.web")
    try render(
      ServiceMenuView(model: catalog, onOpenSettings: openSettings),
      size: NSSize(width: 480, height: 640),
      scheme: .light, destination: output.appendingPathComponent("menu-all-hidden.png"))
    try catalog.setPreference(ServiceCatalogPreferences(), for: "colima.default")
    try catalog.setPreference(ServiceCatalogPreferences(), for: "dsh.web")
    for pane in SettingsPane.allCases {
      for (suffix, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
        try render(
          SettingsView(
            preferences: preferences, login: login, portsPreferences: portsPreferences,
            catalog: catalog, initialPane: pane, toolbox: toolbox),
          size: NSSize(width: 800, height: 680),
          scheme: scheme,
          destination: output.appendingPathComponent("settings-\(pane.rawValue)-\(suffix).png"))
      }
    }
    let dshEditor = ServicesSettingsEditor(catalog: catalog)
    dshEditor.select("dsh.web")
    try render(
      SettingsView(
        preferences: preferences, login: login, portsPreferences: portsPreferences,
        catalog: catalog, servicesEditor: dshEditor), size: NSSize(width: 800, height: 680),
      scheme: .light,
      destination: output.appendingPathComponent("settings-service-dsh-light.png"))
    let report: [String: Any] = [
      "bundleID": Bundle.main.bundleIdentifier ?? "none",
      "windowVisible": true, "windowKey": true, "applicationActive": true,
      "windowReusedAfterClose": true, "preferencesRetained": true,
      "stopConfirmationActionVerified": true, "stopCancellationVerified": true,
      "stopKeyboardVerified": true, "serviceCount": catalog.services.count,
      "independentDraftsVerified": true, "saveDoesNotExecuteVerified": true,
      "configurationConflictVerified": true, "kindFilterVerified": true,
      "realServiceActions": false, "realLoginActions": false,
      "menuClickAutomated": false, "previewsUseSyntheticData": true,
      "httpAuthenticationDiagnosticsVerified": true,
      "serviceTargetNavigationVerified": true,
      "serviceConflictPortRoundTripVerified": true,
      "narrowServiceInspectorNavigationVerified": true,
      "disabledPortsServiceReturnVerified": true,
      "removedServicePortReturnVerified": true,
      "settingsLifecycleActionsVerified": true,
      "settingsTrustAndDraftGatesVerified": true,
      "confirmationSurfaceIsolationVerified": true,
      "settingsActionsInvokedProgrammatically": true,
      "swiftUIActionClicksAutomated": false,
      "browserButtonDispatchVerified": true,
      "browserParentDisableVerified": true,
      "browserFailureMessagesVerified": true,
      "browserConflictReadOnlyAndStaleGatesVerified": true,
      "bundledToolboxLifecycleAndBrowserDispatchVerified": true,
      "realBrowserActions": false,
      "namedClipboardPanelCopyAndCloseVerified": true,
      "namedClipboardSelectionSurvivesNewCapture": true,
      "namedClipboardImagePanelCopyAndCloseVerified": true,
      "namedClipboardSessionAndPersistedImagePixelsVerified": true,
      "namedClipboardRapidImageSelectionVerified": true,
      "namedClipboardMarkedTextKeysVerified": true,
      "namedClipboardActionsVerified": true,
      "namedClipboardSameAppFocusReturnVerified": true,
      "previewCount": try FileManager.default.contentsOfDirectory(atPath: output.path)
        .filter { $0.hasSuffix(".png") }.count,
    ]
    var finalReport = report
    finalReport["interactiveReview"] = interactive
    let data = try JSONSerialization.data(
      withJSONObject: finalReport, options: [.sortedKeys, .prettyPrinted])
    try data.write(to: output.appendingPathComponent("settings-window-result.json"))
    print(String(decoding: data, as: UTF8.self))
    if interactive {
      // Leave the real retained settings controller visible for CUA inspection.
      // All data remains synthetic and the bounded sleep exits after ten minutes.
      // Keep a second, ordinary AppKit window containing the real menu projection so
      // CUA can inspect the same synthetic catalog without opening the user's menu bar.
      let interactivePreferences = Dictionary(
        uniqueKeysWithValues: catalog.services.map { service in
          (
            service.id,
            ServiceCatalogPreferences(
              visible: service.id == "colima.default" || service.id == "dsh.web")
          )
        })
      try uiPreferences.save(interactivePreferences, expectedRevision: uiPreferences.revision)
      catalog.refresh(serviceID: "colima.default")
      catalog.refresh(serviceID: "dsh.web")
      try await waitUntil("interactive synthetic menu observations") {
        catalog.observations.count == 2
      }

      let clipboardBoard = NSPasteboard.withUniqueName()
      defer { clipboardBoard.releaseGlobally() }
      let clipboardSuite = "com.devpilot.settings-harness.clipboard." + UUID().uuidString
      guard let clipboardDefaults = UserDefaults(suiteName: clipboardSuite) else {
        throw HarnessFailure.assertion("Interactive clipboard defaults unavailable")
      }
      defer { clipboardDefaults.removePersistentDomain(forName: clipboardSuite) }
      guard
        ClipboardPreferences(defaults: clipboardDefaults).save(
          ClipboardSettings(
            captureEnabled: false, storageMode: .session, retention: .week, shortcut: nil))
      else { throw HarnessFailure.assertion("Could not isolate interactive clipboard shortcuts") }
      let interactiveClipboard = ClipboardController(
        directory: temporary.appendingPathComponent("interactive-clipboard"),
        defaults: clipboardDefaults,
        pasteboard: SystemClipboardPasteboard(pasteboard: { clipboardBoard }),
        hotKey: SystemClipboardHotKey(), frontmost: { "com.devpilot.synthetic-editor" },
        automaticMonitoring: false)
      let clipboardPanel = ClipboardPanelController(model: interactiveClipboard)
      defer {
        clipboardPanel.close()
        interactiveClipboard.shutdown()
      }
      let interactiveSettings = SettingsWindowController(
        preferences: preferences, login: login, portsPreferences: portsPreferences,
        catalog: catalog, clipboard: interactiveClipboard)
      clipboardPanel.onOpenSettings = { interactiveSettings.showClipboard() }
      interactiveClipboard.onOpenPanel = { [weak clipboardPanel] in clipboardPanel?.show() }
      interactiveClipboard.start()
      interactiveClipboard.setCaptureEnabled(true)
      for text in ["DP-GUI-01 焦点 中文合成样本", "DP-GUI-02 synthetic English", "DP-GUI-03 测试检索"] {
        clipboardBoard.clearContents()
        guard clipboardBoard.setString(text, forType: .string) else {
          throw HarnessFailure.assertion("Could not seed interactive named clipboard")
        }
        await interactiveClipboard.pollNow()
      }
      guard interactiveClipboard.entries.count == 3 else {
        throw HarnessFailure.assertion(
          "Interactive clipboard history did not contain three samples")
      }

      var selectedShortcut: ClipboardHotKey?
      for code in [kVK_F17, kVK_F18, kVK_F19, kVK_F20] {
        guard
          let candidate = ClipboardHotKey(
            keyCode: UInt16(code), modifiers: [.control, .option, .shift, .command])
        else { continue }
        interactiveClipboard.setHotKey(candidate)
        if interactiveClipboard.hotKeyStatus == .registered,
          interactiveClipboard.activeShortcut == candidate
        {
          selectedShortcut = candidate
          break
        }
      }
      guard let selectedShortcut else {
        throw HarnessFailure.assertion("No interactive clipboard F17-F20 shortcut was available")
      }

      let menuWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 370, height: 560),
        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
      menuWindow.title = "DevPilot 合成菜单"
      menuWindow.identifier = NSUserInterfaceItemIdentifier("devpilot.syntheticMenuWindow")
      menuWindow.isReleasedWhenClosed = false
      menuWindow.contentView = NSHostingView(
        rootView: ServiceMenuView(
          model: catalog, onOpenSettings: { interactiveSettings.showSettings() },
          onOpenClipboard: { clipboardPanel.show() }))
      menuWindow.center()
      menuWindow.makeKeyAndOrderFront(nil)
      interactiveMenuWindow = menuWindow
      interactiveSettings.showSettings()
      try await waitUntil("interactive settings window") {
        interactiveSettings.window?.isVisible == true
          && interactiveSettings.window?.isKeyWindow == true
      }
      let clipboardSession: [String: Any] = [
        "pasteboardName": clipboardBoard.name.rawValue,
        "entryCount": interactiveClipboard.entries.count,
        "hotKey": [
          "displayName": selectedShortcut.displayName,
          "keyCode": selectedShortcut.keyCode,
          "modifierMask": selectedShortcut.modifiers.rawValue,
          "status": "registered",
        ],
      ]
      finalReport["interactiveClipboard"] = clipboardSession
      let interactiveData = try JSONSerialization.data(
        withJSONObject: finalReport, options: [.sortedKeys, .prettyPrinted])
      try interactiveData.write(to: output.appendingPathComponent("settings-window-result.json"))
      let readyData = try JSONSerialization.data(
        withJSONObject: clipboardSession, options: [.sortedKeys, .prettyPrinted])
      try readyData.write(to: output.appendingPathComponent("interactive-ready"))
      try await Task.sleep(for: .seconds(600))
      withExtendedLifetime((interactiveClipboard, clipboardPanel, interactiveSettings)) {}
    }
  }

  private func verifyBundledToolbox(defaults: UserDefaults, directory: URL) async throws
    -> BundledToolbox
  {
    let root = directory.appendingPathComponent("ToolDock", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let payload = Data("<!doctype html><title>Synthetic ToolDock</title>".utf8)
    try payload.write(to: root.appendingPathComponent("index.html"))
    var opened: [URL] = []
    let toolbox = BundledToolbox(defaults: defaults, root: root) { url in
      opened.append(url)
      return true
    }
    let occupant = BundledToolboxServer()
    defer { occupant.stop() }
    let port = try await occupant.start(root: root, port: 0)
    let address = BundledToolbox.address(for: port)
    toolbox.savePort(port)
    toolbox.savePort(6000)
    toolbox.start(openWhenReady: true)
    try await waitUntil("occupied ToolDock port fails without opening browser") {
      toolbox.state == .stopped && toolbox.message != nil
    }
    guard opened.isEmpty, BundledToolbox(defaults: defaults, root: root).port == port,
      BundledToolbox.parsePort("65536") == nil, BundledToolbox.parsePort("80") == nil,
      BundledToolbox.parsePort("6000") == nil, BundledToolbox.parsePort("6679") == nil,
      BundledToolbox.parsePort("17653") == 17653
    else {
      throw HarnessFailure.assertion("ToolDock port validation, persistence or open gate failed")
    }
    occupant.stop()
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    try await waitUntil("test-owned ToolDock port releases") {
      (try? await session.data(from: address)) == nil
    }
    toolbox.start(openWhenReady: true)
    try await waitUntil("ToolDock settles after start", attempts: 260) {
      toolbox.state != .starting
    }
    guard toolbox.state == .running(address), opened == [address] else {
      throw HarnessFailure.assertion(
        "ToolDock did not open after startup. State: \(toolbox.state). Error: \(toolbox.message ?? "none")"
      )
    }
    let (data, response) = try await session.data(from: address)
    guard data == payload, (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw HarnessFailure.assertion("ToolDock did not serve its synthetic bundle index")
    }
    toolbox.stop()
    try await waitUntil("stopped ToolDock refuses connections") {
      (try? await session.data(from: address)) == nil
    }
    toolbox.start()
    try await waitUntil("ToolDock restarts on saved port") { toolbox.state == .running(address) }
    guard opened == [address] else {
      throw HarnessFailure.assertion("Starting without explicit open launched a browser")
    }
    toolbox.stop()
    return toolbox
  }

  private func verifyClipboard(
    temporary: URL, defaults: UserDefaults, output: URL, returnFocusWindow: NSWindow
  ) async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    // Test session-only copies before switching to a separate persisted image fixture.
    guard
      ClipboardPreferences(defaults: defaults).save(
        ClipboardSettings(
          captureEnabled: false, storageMode: .session, retention: .week, shortcut: nil))
    else {
      throw HarnessFailure.assertion("Could not isolate clipboard shortcuts")
    }
    let clipboard = ClipboardController(
      directory: temporary.appendingPathComponent("clipboard"),
      defaults: defaults, pasteboard: SystemClipboardPasteboard(pasteboard: { board }),
      frontmost: { "com.devpilot.synthetic-editor" }, automaticMonitoring: false)
    let presenter = ClipboardPanelController(model: clipboard)
    var handoffs: [(String, Bool)] = []
    presenter.onOpenClipboardAction = { handoffs.append(($0, $1)) }
    let focusTrace = ClipboardFocusTrace(presenter: presenter)
    defer {
      focusTrace.finish(in: output)
      presenter.close()
      clipboard.shutdown()
    }

    clipboard.start()
    clipboard.setCaptureEnabled(true)
    let syntheticText = "合成检查\r\n  swift --version "
    for text in [syntheticText, "新条目"] {
      board.clearContents()
      guard board.setString(text, forType: .string) else {
        throw HarnessFailure.assertion("Named clipboard could not seed text")
      }
      await clipboard.pollNow()
    }
    guard clipboard.entries.count == 2, clipboard.entries.first?.text == "新条目" else {
      throw HarnessFailure.assertion("Named clipboard did not populate panel history")
    }
    var isFrontmost: Bool {
      NSWorkspace.shared.frontmostApplication?.processIdentifier
        == NSRunningApplication.current.processIdentifier
    }

    func hasForegroundFocus(_ target: NSWindow) -> Bool {
      target.isVisible && target.isKeyWindow && NSApp.keyWindow === target && NSApp.isActive
        && isFrontmost
    }

    NSApplication.shared.activate(ignoringOtherApps: true)
    returnFocusWindow.makeKeyAndOrderFront(nil)
    try await waitUntil("owned settings window is key before opening clipboard") {
      hasForegroundFocus(returnFocusWindow)
    }
    presenter.show()
    focusTrace.record("initial show")
    try await waitUntil("clip panel opens visible and key") {
      presenter.window?.isVisible == true && presenter.window?.isKeyWindow == true
    }
    guard let window = presenter.window, window.identifier?.rawValue == "devpilot.clipboard.window",
      window.firstResponder is NSTextView
    else { throw HarnessFailure.assertion("Clipboard panel identity changed") }

    func sendLocalKey(
      _ code: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = [],
      to target: NSWindow, line: Int = #line
    ) async throws {
      focusTrace.record("before key \(code) at line \(line)")
      // AppKit and the workspace publish activation changes on different run-loop turns.
      for _ in 0..<10 {
        if presenter.window !== target || hasForegroundFocus(target) { break }
        try await Task.sleep(for: .milliseconds(25))
      }
      guard presenter.window === target, hasForegroundFocus(target) else {
        throw HarnessFailure.assertion(
          "Clipboard fixture lost focus before key \(code) at line \(line), "
            + "sameWindow=\(presenter.window === target), visible=\(target.isVisible), "
            + "key=\(target.isKeyWindow), active=\(NSApp.isActive), "
            + "appKey=\(NSApp.keyWindow === target), "
            + "frontmost=\(isFrontmost)")
      }
      guard
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
          windowNumber: target.windowNumber, context: nil, characters: characters,
          charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
      else { throw HarnessFailure.assertion("Could not construct local panel event") }
      if modifiers.contains(.command) {
        if !target.performKeyEquivalent(with: event) { target.sendEvent(event) }
      } else {
        target.sendEvent(event)
      }
      focusTrace.record("after key \(code) at line \(line)")
    }

    guard let field = window.initialFirstResponder as? NSSearchField,
      let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor,
      !editor.drawsBackground || editor.backgroundColor.alphaComponent == 0
    else {
      throw HarnessFailure.assertion("Expected a focused, transparent clipboard search editor")
    }
    let selection = presenter.fixtureFilterSelection
    editor.insertText("合成", replacementRange: NSRange(location: 0, length: 0))
    guard let cell = field.cell as? NSSearchFieldCell,
      abs(
        editor.convert(editor.textContainerOrigin, to: field).x
          + (editor.textContainer?.lineFragmentPadding ?? 0)
          - cell.searchTextRect(forBounds: field.bounds).minX) <= 2
    else { throw HarnessFailure.assertion("Focused search text overlaps the search icon") }
    try await waitUntil("committed search text filters clipboard history") {
      !selection.isLoading && selection.entries.map(\.text) == [syntheticText]
    }
    editor.insertText("", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    try await waitUntil("clearing the query restores clipboard history and keeps focus") {
      !selection.isLoading && selection.entries.count == 2 && window.firstResponder === editor
    }
    let markedKeys: [(UInt16, String, NSEvent.ModifierFlags, String)] = [
      (125, "\u{F701}", [], "Down"),
      (126, "\u{F700}", [], "Up"),
      (18, "1", [.command], "Command-1"),
      (0, "a", [.option, .command], "enqueue"),
      (11, "b", [.option, .command], "bot"),
      (36, "\r", [], "Return"),
    ]
    let beforeMarkedKeys = board.changeCount
    for (code, characters, modifiers, label) in markedKeys {
      // The marked query matches a real history row, so an accidental copy would be observable.
      editor.setMarkedText(
        "新", selectedRange: NSRange(location: 1, length: 0),
        replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
      guard editor.hasMarkedText() else {
        throw HarnessFailure.assertion("Clipboard field editor did not hold marked text")
      }
      if modifiers.contains(.command) {
        let shortcut = ClipboardHotKey(keyCode: code, modifiers: modifiers)
        guard presenter.handleGlobalShortcut(shortcut) else {
          throw HarnessFailure.assertion(
            "Expected to consume the global shortcut during composition")
        }
      }
      try await sendLocalKey(code, characters, modifiers: modifiers, to: window)
      guard presenter.window === window, window.isVisible,
        board.changeCount == beforeMarkedKeys, clipboard.pasteQueue.isEmpty, handoffs.isEmpty
      else {
        throw HarnessFailure.assertion("Marked-text \(label) copied history or closed the panel")
      }
      editor.unmarkText()
    }
    editor.insertText(
      "", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    guard !editor.hasMarkedText(), editor.string.isEmpty else {
      throw HarnessFailure.assertion("Clipboard composition did not finish with an empty query")
    }
    try await sendLocalKey(125, "\u{F701}", to: window)
    let newerText = "面板打开后复制的合成条目"
    board.clearContents()
    guard board.setString(newerText, forType: .string) else {
      throw HarnessFailure.assertion("Named clipboard could not add a newer item")
    }
    await clipboard.pollNow()
    focusTrace.record("new text poll completed")
    guard clipboard.entries.count == 3, clipboard.entries.first?.text == newerText else {
      throw HarnessFailure.assertion("Expected a newer clipboard entry while the panel was open")
    }
    let beforeCopy = board.changeCount
    try await sendLocalKey(36, "\r", to: window)
    guard presenter.window == nil || presenter.window?.isVisible != true else {
      throw HarnessFailure.assertion("Return copy did not dismiss clipboard panel immediately")
    }
    guard clipboard.operationStatus == ClipboardOperationStatus("已复制。") else {
      throw HarnessFailure.assertion("Return did not complete the clipboard restore")
    }
    guard board.changeCount != beforeCopy else {
      throw HarnessFailure.assertion("Clipboard restore did not change the named board version")
    }
    guard board.data(forType: .string) == Data(syntheticText.utf8) else {
      throw HarnessFailure.assertion("Clipboard restore changed the selected text")
    }
    try await waitUntil("Return restores the owned settings window focus") {
      returnFocusWindow.isKeyWindow && NSApp.keyWindow === returnFocusWindow
    }
    try await waitUntil("copy closes panel") { presenter.window?.isVisible != true }
    await clipboard.pollNow()
    guard clipboard.entries.count == 3, clipboard.entries.first?.text == newerText else {
      throw HarnessFailure.assertion("Copying history recaptured itself")
    }
    presenter.show()
    try await waitUntil("clip panel reopens") { presenter.window?.isKeyWindow == true }
    guard let actionWindow = presenter.window, let latest = clipboard.entries.first else {
      throw HarnessFailure.assertion("Missing clipboard action target")
    }
    let actionModifiers: NSEvent.ModifierFlags = [.option, .command]
    let beforeActions = board.changeCount
    try await sendLocalKey(0, "a", modifiers: actionModifiers, to: actionWindow)
    guard clipboard.pasteQueue == [latest.id] else {
      throw HarnessFailure.assertion("Clipboard enqueue shortcut missed displayed entry")
    }
    let enqueueShortcut = ClipboardHotKey(keyCode: UInt16(kVK_ANSI_A), modifiers: actionModifiers)
    guard presenter.handleGlobalShortcut(enqueueShortcut), clipboard.pasteQueue.isEmpty,
      presenter.handleGlobalShortcut(enqueueShortcut), clipboard.pasteQueue == [latest.id]
    else { throw HarnessFailure.assertion("Global enqueue must toggle the selected entry once") }
    for (code, key) in [(UInt16(12), "q"), (UInt16(17), "t")] {
      try await sendLocalKey(code, key, modifiers: actionModifiers, to: actionWindow)
      try await sendLocalKey(53, "\u{1B}", to: actionWindow)
      guard presenter.window === actionWindow, actionWindow.isKeyWindow else {
        throw HarnessFailure.assertion("Escape in queue or preview must return to browsing")
      }
    }
    try await sendLocalKey(3, "f", modifiers: actionModifiers, to: actionWindow)
    try await sendLocalKey(11, "b", modifiers: actionModifiers, to: actionWindow)
    guard handoffs.count == 2, !handoffs[0].1, handoffs[1].1,
      handoffs.allSatisfy({ $0.0 == latest.text }), board.changeCount == beforeActions
    else {
      throw HarnessFailure.assertion("Clipboard handoff changed the board or the selected text")
    }
    try await sendLocalKey(8, "c", modifiers: actionModifiers, to: actionWindow)
    guard clipboard.pasteQueue.isEmpty, presenter.window == nil,
      board.changeCount != beforeActions, board.data(forType: .string) == Data(latest.text.utf8)
    else { throw HarnessFailure.assertion("Clipboard copy-next did not consume the visible head") }
    try await waitUntil("copy-next returns focus to settings") {
      hasForegroundFocus(returnFocusWindow)
    }
    presenter.show()
    try await waitUntil("clipboard reopens after queue copy") {
      presenter.window?.isKeyWindow == true
    }
    let copyNext = ClipboardHotKey(keyCode: UInt16(kVK_ANSI_C), modifiers: actionModifiers)
    let beforeGlobalCopy = board.changeCount
    guard presenter.handleGlobalShortcut(enqueueShortcut), clipboard.pasteQueue == [latest.id],
      presenter.handleGlobalShortcut(copyNext), clipboard.pasteQueue.isEmpty,
      board.changeCount != beforeGlobalCopy, board.data(forType: .string) == Data(latest.text.utf8),
      presenter.window == nil, !presenter.handleGlobalShortcut(copyNext)
    else { throw HarnessFailure.assertion("Global copy-next must consume exactly one entry") }
    try await waitUntil("global copy-next returns focus to settings") {
      hasForegroundFocus(returnFocusWindow)
    }
    presenter.show()
    try await waitUntil("clipboard reopens after global copy-next") {
      presenter.window?.isKeyWindow == true
    }
    let beforeEscape = board.changeCount
    guard let escapeWindow = presenter.window else {
      throw HarnessFailure.assertion("Clipboard panel disappeared before Escape")
    }
    try await sendLocalKey(53, "\u{1B}", to: escapeWindow)
    try await waitUntil("Escape closes panel") { presenter.window?.isVisible != true }
    guard board.changeCount == beforeEscape else {
      throw HarnessFailure.assertion("Escape changed the named clipboard")
    }
    try await waitUntil("Escape restores the owned settings window focus") {
      returnFocusWindow.isKeyWindow && NSApp.keyWindow === returnFocusWindow
    }

    guard let syntheticPNG = makeSyntheticPNG(width: 160, height: 100),
      let sanitizedPNG = ClipboardImageSanitizer.strippingTextChunks(syntheticPNG)
    else {
      throw HarnessFailure.assertion("Could not encode synthetic PNG for clipboard fixture")
    }
    let imageItem = NSPasteboardItem()
    board.clearContents()
    guard imageItem.setData(syntheticPNG, forType: .png), board.writeObjects([imageItem]) else {
      throw HarnessFailure.assertion("Named clipboard could not seed PNG image")
    }
    await clipboard.pollNow()
    guard clipboard.entries.count == 4,
      let imageEntry = clipboard.entries.first,
      imageEntry.kind == .image,
      imageEntry.image?.pixelWidth == 160,
      imageEntry.image?.pixelHeight == 100,
      imageEntry.image?.pngData == sanitizedPNG,
      clipboard.entries.contains(where: { $0.kind == .text })
    else {
      throw HarnessFailure.assertion("Named clipboard did not capture PNG alongside text history")
    }
    let imageCopiedAt = imageEntry.copiedAt

    presenter.show()
    try await waitUntil("split-pane clip panel opens with image") {
      presenter.window?.isVisible == true && presenter.window?.isKeyWindow == true
    }
    guard let imageWindow = presenter.window,
      imageWindow.identifier?.rawValue == "devpilot.clipboard.window",
      imageWindow.frame.size.width >= 560,
      let panelContent = imageWindow.contentView
    else {
      throw HarnessFailure.assertion("Split-pane clipboard panel did not open with expected layout")
    }
    try await waitUntil("image pixels appear in both clipboard preview and thumbnail") {
      self.hasRenderedClipboardImage(in: panelContent)
    }
    panelContent.layoutSubtreeIfNeeded()
    guard let panelBitmap = panelContent.bitmapImageRepForCachingDisplay(in: panelContent.bounds)
    else {
      throw HarnessFailure.assertion("Could not create clipboard panel image bitmap")
    }
    panelContent.cacheDisplay(in: panelContent.bounds, to: panelBitmap)
    guard let panelPreviewPNG = panelBitmap.representation(using: .png, properties: [:]),
      ClipboardCapturePolicy.permitsImage(
        pngData: panelPreviewPNG, pixelWidth: panelBitmap.pixelsWide,
        pixelHeight: panelBitmap.pixelsHigh)
    else {
      throw HarnessFailure.assertion("Could not encode clipboard panel image preview PNG")
    }
    try panelPreviewPNG.write(to: output.appendingPathComponent("clipboard-panel-image.png"))

    let beforeImageReturn = board.changeCount
    guard imageWindow.animationBehavior == .none else {
      throw HarnessFailure.assertion(
        "Clipboard panel should disable fade animation for instant dismiss")
    }
    try await sendLocalKey(36, "\r", to: imageWindow)
    guard presenter.window == nil || presenter.window?.isVisible != true else {
      throw HarnessFailure.assertion(
        "Image Return copy did not dismiss clipboard panel immediately")
    }
    guard clipboard.operationStatus == ClipboardOperationStatus("已复制。") else {
      throw HarnessFailure.assertion("Return did not complete the image clipboard restore")
    }
    guard board.changeCount != beforeImageReturn,
      board.data(forType: .png) == sanitizedPNG,
      let firstRestoreMarker = board.data(forType: SystemClipboardPasteboard.restoreMarkerType)
    else {
      throw HarnessFailure.assertion("Return did not restore PNG bytes and marker to named board")
    }
    try await waitUntil("image Return closes panel") { presenter.window?.isVisible != true }
    await clipboard.pollNow()
    guard clipboard.entries.count == 4,
      clipboard.entries.first?.id == imageEntry.id,
      clipboard.entries.first?.copiedAt == imageCopiedAt
    else {
      throw HarnessFailure.assertion("Restoring image via Return recaptured itself")
    }

    presenter.show()
    try await waitUntil("clip panel reopens for Cmd-1 image copy") {
      presenter.window?.isVisible == true && presenter.window?.isKeyWindow == true
    }
    guard let quickCopyWindow = presenter.window else {
      throw HarnessFailure.assertion("Clipboard panel disappeared before Cmd-1")
    }
    try await sendLocalKey(125, "\u{F701}", to: quickCopyWindow)
    let beforeQuickCopy = board.changeCount
    try await sendLocalKey(18, "1", modifiers: [.command], to: quickCopyWindow)
    guard presenter.window == nil || presenter.window?.isVisible != true else {
      throw HarnessFailure.assertion("Cmd-1 quick copy did not dismiss clipboard panel immediately")
    }
    guard board.changeCount != beforeQuickCopy,
      board.data(forType: .png) == sanitizedPNG,
      let secondRestoreMarker = board.data(forType: SystemClipboardPasteboard.restoreMarkerType),
      secondRestoreMarker != firstRestoreMarker
    else {
      throw HarnessFailure.assertion("Cmd-1 did not restore PNG bytes and fresh marker")
    }
    try await waitUntil("Cmd-1 closes panel") { presenter.window?.isVisible != true }
    await clipboard.pollNow()
    guard clipboard.entries.count == 4,
      clipboard.entries.first?.id == imageEntry.id,
      clipboard.entries.first?.copiedAt == imageCopiedAt
    else {
      throw HarnessFailure.assertion("Restoring image via Cmd-1 recaptured itself")
    }

    presenter.show(query: syntheticText)
    try await waitUntil("clip panel ready for global Cmd-1 quick copy") {
      presenter.window?.isKeyWindow == true
    }
    guard presenter.handleGlobalShortcut(ClipboardHotKey.defaultClipboard),
      presenter.window == nil, board.data(forType: .string) == Data(syntheticText.utf8)
    else { throw HarnessFailure.assertion("Global Cmd-1 failed to copy the first filtered item") }
    try await waitUntil("global Cmd-1 hands focus back to the original window") {
      hasForegroundFocus(returnFocusWindow)
    }

    let persistedDirectory = temporary.appendingPathComponent("persisted-clipboard")
    guard let alternatePNG = makeSyntheticPNG(width: 192, height: 120, alternate: true),
      let sanitizedAlternate = ClipboardImageSanitizer.strippingTextChunks(alternatePNG)
    else { throw HarnessFailure.assertion("Could not encode the alternate preview") }
    do {
      let writer = ClipboardHistoryRepository(directory: persistedDirectory)
      try await writer.setMode(.disk)
      try await writer.record(
        image: ClipboardImage(pngData: sanitizedPNG, pixelWidth: 160, pixelHeight: 100))
      try await writer.record(
        image: ClipboardImage(pngData: sanitizedAlternate, pixelWidth: 192, pixelHeight: 120))
    }
    guard
      ClipboardPreferences(defaults: defaults).save(
        ClipboardSettings(storageMode: .disk, shortcut: nil))
    else { throw HarnessFailure.assertion("Could not configure persisted image fixture") }
    let restored = ClipboardController(
      directory: persistedDirectory,
      defaults: defaults, pasteboard: SystemClipboardPasteboard(pasteboard: { board }),
      frontmost: { "com.devpilot.synthetic-editor" }, automaticMonitoring: false)
    let restoredPresenter = ClipboardPanelController(model: restored)
    defer {
      restoredPresenter.close()
      restored.shutdown()
    }
    restored.start()
    try await waitUntil("fresh history controller loads persisted PNG") {
      Set(restored.entries.map { $0.imageWidth }) == [160, 192]
        && restored.entries.allSatisfy { $0.image == nil }
        && restored.entries.count == 2 && restored.entries.allSatisfy(\.isPersisted)
    }
    let firstIsAlternate = restored.entries.first?.imageWidth == 192
    for _ in 0..<2 {
      restoredPresenter.show()
      try await waitUntil("persisted clipboard panel opens with keyboard focus") {
        restoredPresenter.window?.isKeyWindow == true
      }
      guard let persistedWindow = restoredPresenter.window,
        let content = persistedWindow.contentView
      else {
        throw HarnessFailure.assertion("Persisted image panel did not open")
      }
      do {
        try await waitUntil("persisted previews render when opening the clipboard panel") {
          self.hasRenderedClipboardImage(
            in: content, alternate: firstIsAlternate, expectBothThumbnails: true)
        }
        try key("\u{F701}", code: UInt16(kVK_DownArrow), to: persistedWindow)
        try await waitUntil("down arrow changes the rendered preview") {
          self.hasRenderedClipboardImage(
            in: content, alternate: !firstIsAlternate, expectBothThumbnails: true)
        }
        try key("\u{F700}", code: UInt16(kVK_UpArrow), to: persistedWindow)
        try key("\u{F701}", code: UInt16(kVK_DownArrow), to: persistedWindow)
        try key("\u{F700}", code: UInt16(kVK_UpArrow), to: persistedWindow)
        try await waitUntil("preview shows the final selection after rapid arrow keys") {
          self.hasRenderedClipboardImage(
            in: content, alternate: firstIsAlternate, expectBothThumbnails: true)
        }
      } catch {
        if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
          content.cacheDisplay(in: content.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: output.appendingPathComponent("clipboard-rapid-selection-failure.png"))
        }
        throw error
      }
      let priorChange = board.changeCount
      try key("\r", code: UInt16(kVK_Return), to: persistedWindow)
      try await waitUntil("lazy image copy closes and restores the selected PNG") {
        restoredPresenter.window == nil && board.changeCount != priorChange
          && board.data(forType: .png) == (firstIsAlternate ? sanitizedAlternate : sanitizedPNG)
      }
    }
  }

  private func hasRenderedClipboardImage(
    in content: NSView, alternate: Bool = false, expectBothThumbnails: Bool = false
  ) -> Bool {
    content.layoutSubtreeIfNeeded()
    guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
      return false
    }
    content.cacheDisplay(in: content.bounds, to: bitmap)
    // Sample both halves of the thumbnail column and the right preview. Channel ratios
    // tolerate display profile conversion while identifying the fixture's distinct quadrant.
    func containsFixturePixels(
      alternate: Bool, within columns: Range<Int>, minimum: Int
    ) -> Bool {
      var count = 0
      let rows = Int(Double(bitmap.pixelsHigh) * 0.16)..<Int(Double(bitmap.pixelsHigh) * 0.84)
      for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 3) {
        for x in stride(from: columns.lowerBound, to: columns.upperBound, by: 3) {
          guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
            color.alphaComponent > 0.95
          else { continue }
          let red = color.redComponent
          let green = color.greenComponent
          let blue = color.blueComponent
          let matches =
            alternate
            ? blue > 0.7 && blue > green * 2.35 && blue > red * 2.35
            : red > 0.72 && red > green * 1.5 && red > blue * 1.6
          guard matches else { continue }
          count += 1
          if count >= minimum { return true }
        }
      }
      return false
    }

    let scale = Double(bitmap.pixelsWide) / content.bounds.width
    let thumbnailColumns = Int(46 * scale)..<Int(74 * scale)
    let previewColumns =
      Int(Double(bitmap.pixelsWide) * 0.65)..<Int(Double(bitmap.pixelsWide) * 0.95)
    return containsFixturePixels(alternate: alternate, within: thumbnailColumns, minimum: 4)
      && (!expectBothThumbnails
        || containsFixturePixels(alternate: !alternate, within: thumbnailColumns, minimum: 4))
      && containsFixturePixels(alternate: alternate, within: previewColumns, minimum: 120)
  }

  private func makeSyntheticPNG(width: Int, height: Int, alternate: Bool = false) -> Data? {
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: width * 4, bitsPerPixel: 32),
      let bytes = rep.bitmapData
    else { return nil }
    for y in 0..<height {
      for x in 0..<width {
        let offset = (y * width + x) * 4
        let isTopHalf = y < height / 2
        let isLeftHalf = x < width / 2
        let red: UInt8 = isTopHalf ? (isLeftHalf ? 38 : 232) : (isLeftHalf ? 42 : 244)
        let green: UInt8 = isTopHalf ? (isLeftHalf ? 114 : 92) : (isLeftHalf ? 168 : 196)
        let blue: UInt8 = isTopHalf ? (isLeftHalf ? 228 : 74) : (isLeftHalf ? 118 : 66)
        let alternateQuadrant = alternate && isTopHalf && !isLeftHalf
        bytes[offset] = alternateQuadrant ? 30 : red
        bytes[offset + 1] = alternateQuadrant ? 43 : green
        bytes[offset + 2] = alternateQuadrant ? 235 : blue
        bytes[offset + 3] = 255
      }
    }
    return rep.representation(using: .png, properties: [:])
  }

  private func syntheticConfiguration() -> DevPilotConfiguration {
    let custom = ServiceCatalogRecipes.tmux(
      id: "custom.node", workingDirectory: "/tmp/synthetic-node")
    let services =
      [
        ServiceCatalogRecipes.colima(),
        ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/synthetic-dsh"), custom,
      ]
      + (1...47).map { index in
        ServiceCatalogRecipes.colima(id: "fixture.\(index)", profile: "fixture-\(index)")
      }
    return DevPilotConfiguration(
      schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: services)
  }

  private func verifyBrowserShortcuts(temporary: URL, output: URL) async throws {
    let directory = temporary.appendingPathComponent("browser")
    let repository = try ConfigRepository(directory: directory)
    let suite = "com.devpilot.browser-harness." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw HarnessFailure.assertion("Browser isolated defaults unavailable")
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    func service(port: Int) -> ServiceDefinition {
      ServiceDefinition(
        id: "browser.web", name: "Paseo Web App",
        config: .tmuxProcess(
          .init(
            tmuxSession: "synthetic-browser", workingDirectory: "/tmp/synthetic-browser",
            executable: "node", arguments: [], unsetEnvironment: [], environment: [:],
            logFile: "/tmp/synthetic-browser.log", expectedPorts: [8091, 8081],
            health: .init(url: "http://127.0.0.1:\(port)/api/health"))))
    }
    try await repository.initializeIfMissing(
      .init(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(),
        services: [service(port: 8091)]))
    let runtime = HarnessCatalogRuntime()
    let catalog = ServiceCatalogModel(
      repository: repository, preferences: ServiceCatalogPreferencesStore(preferences: defaults),
      runtime: runtime)
    await catalog.load()
    let opener = HarnessChromeOpener()
    let browser = ServiceBrowserController(opener: opener)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 370, height: 360),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    var disabledClicks = 0
    window.contentView = NSHostingView(
      rootView: ServiceChromeButton(
        serviceName: "Disabled browser fixture", url: URL(string: "http://127.0.0.1:8091/")!,
        identifier: "devpilot.browser.disabledFixture", isEnabled: true
      ) { disabledClicks += 1 }
      .disabled(true))
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    let disabledChromeButton = "devpilot.browser.disabledFixture"
    let chromeButton = "devpilot.service.browser.web.openChrome"
    try await waitUntil("ancestor-disabled browser button stays disabled") {
      self.nativeButton(disabledChromeButton, window: window)?.isEnabled == false
    }
    nativeButton(disabledChromeButton, window: window)?.performClick(nil)
    guard disabledClicks == 0 else {
      throw HarnessFailure.assertion("Disabled browser button dispatched its action")
    }
    window.contentView = NSHostingView(
      rootView: ServiceMenuView(model: catalog, onOpenSettings: {}, browser: browser))
    try await press(chromeButton, in: window)
    try await waitUntil("Chrome button passes the exact configured origin") {
      opener.urls == [URL(string: "http://127.0.0.1:8091/")!]
        && browser.openingServiceIDs.isEmpty
    }
    guard browser.messages.isEmpty, catalog.trustedServiceIDs.isEmpty else {
      throw HarnessFailure.assertion("Browser action mutated service trust or failed")
    }
    opener.mode = .missing
    try await press(chromeButton, in: window)
    try await waitUntil("missing Chrome has a fixed message") {
      browser.messages["browser.web"] == "未找到 Google Chrome，请先安装后重试。"
        && browser.openingServiceIDs.isEmpty
    }
    opener.mode = .failure
    try await press(chromeButton, in: window)
    try await waitUntil("Chrome open failure has a fixed message") {
      browser.messages["browser.web"] == "无法在 Chrome 中打开此地址，请重试。"
        && browser.openingServiceIDs.isEmpty
    }
    opener.mode = .success
    for (status, httpStatus) in [
      (ServiceStatus.unknown, Optional<Int>.none), (.unhealthy, 401), (.unhealthy, 403),
    ] {
      await runtime.setStatus(status, httpStatus: httpStatus)
      catalog.refresh(serviceID: "browser.web")
      try await waitUntil("browser fixture observation") {
        catalog.observations["browser.web"]?.status == status
          && catalog.observations["browser.web"]?.http?.statusCode == httpStatus
      }
      let countBeforeOpen = opener.urls.count
      try await press(chromeButton, in: window)
      try await waitUntil("manual browser navigation works without successful health") {
        opener.urls.count == countBeforeOpen + 1
          && opener.urls.last?.absoluteString == "http://127.0.0.1:8091/"
          && browser.messages.isEmpty && browser.openingServiceIDs.isEmpty
      }
    }
    for (suffix, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
      try render(
        ServiceMenuView(model: catalog, onOpenSettings: {}, browser: browser),
        size: NSSize(width: 370, height: 360), scheme: scheme,
        destination: output.appendingPathComponent("menu-browser-\(suffix).png"))
    }
    let url = URL(string: "http://127.0.0.1:8091/")!
    let oldRevision = catalog.revision
    let countBeforeRefusal = opener.urls.count
    await runtime.setStatus(.portConflict)
    catalog.refresh(serviceID: "browser.web")
    try await waitUntil("conflict disables browser button") {
      catalog.observations["browser.web"]?.status == .portConflict
        && self.nativeButton(chromeButton, window: window)?.isEnabled == false
    }
    guard
      browser.open(serviceID: "browser.web", url: url, revision: oldRevision, catalog: catalog)
        == nil
    else { throw HarnessFailure.assertion("Conflict allowed browser navigation") }
    try await catalog.save(service(port: 8081), expectedRevision: oldRevision)
    guard
      browser.open(serviceID: "browser.web", url: url, revision: oldRevision, catalog: catalog)
        == nil
    else { throw HarnessFailure.assertion("Stale card opened old browser target") }
    try Data("schemaVersion: 999\n".utf8).write(to: directory.appendingPathComponent("config.yaml"))
    await catalog.reload()
    try await waitUntil("read-only last-good card disables browser button") {
      catalog.isReadOnly && catalog.activeSnapshot == nil
        && self.nativeButton(chromeButton, window: window)?.isEnabled == false
    }
    guard
      browser.open(
        serviceID: "browser.web", url: URL(string: "http://127.0.0.1:8081/")!,
        revision: catalog.revision, catalog: catalog) == nil,
      opener.urls.count == countBeforeRefusal,
      await runtime.startCalls == 0, await runtime.stopCalls == 0
    else { throw HarnessFailure.assertion("Blocked browser action or service side effect") }
  }

  private func verifyEditor(
    catalog: ServiceCatalogModel, repository: ConfigRepository, runtime: HarnessCatalogRuntime,
    window: NSWindow, preferences: MaintenancePreferencesStore, ports: PortsPreferencesStore,
    login: LoginItemModel
  ) async throws {
    let editor = ServicesSettingsEditor(catalog: catalog)
    window.contentView = NSHostingView(
      rootView: SettingsView(
        preferences: preferences, login: login, portsPreferences: ports,
        catalog: catalog, servicesEditor: editor))
    guard editor.drafts.count == 50 else {
      throw HarnessFailure.assertion("Expected 50 configured service rows")
    }
    editor.select("dsh.web")
    editor.update(.text("Edited dsh fixture"), for: .name)
    editor.update(.boolean(false), for: .skipBuild)
    editor.select("colima.default")
    editor.update(.text("Unsaved Colima fixture"), for: .name)
    editor.select("dsh.web")
    guard editor.selectedDraft?.name == "Edited dsh fixture",
      editor.selectedDraft?.value(for: .skipBuild) == .boolean(false)
    else {
      throw HarnessFailure.assertion("Switching service lost the dsh draft")
    }
    await editor.save()
    guard catalog.services.first(where: { $0.id == "dsh.web" })?.name == "Edited dsh fixture",
      !editor.hasChanges
    else {
      throw HarnessFailure.assertion("Generic service editor did not save")
    }
    editor.select("colima.default")
    guard editor.selectedDraft?.name == "Unsaved Colima fixture", editor.hasConflict else {
      throw HarnessFailure.assertion("Other draft was overwritten or revision conflict was hidden")
    }
    editor.discard()
    editor.select("dsh.web")
    editor.update(.text("Draft preserved after external edit"), for: .name)
    guard let current = catalog.configuration else {
      throw HarnessFailure.assertion("Configuration missing")
    }
    let externallyChanged = current.services.map { service in
      service.id == "colima.default"
        ? ServiceDefinition(id: service.id, name: "External Colima fixture", config: service.config)
        : service
    }
    try await repository.save(
      DevPilotConfiguration(
        schemaVersion: current.schemaVersion, settings: current.settings,
        toolPaths: current.toolPaths, services: externallyChanged),
      expectedRevision: catalog.revision)
    await catalog.reload()
    editor.synchronize()
    guard editor.hasConflict, editor.selectedDraft?.name == "Draft preserved after external edit"
    else {
      throw HarnessFailure.assertion("External edit replaced an unsaved draft")
    }
    editor.discard()
    editor.search = "fixture.47"
    guard editor.drafts.map(\.id) == ["fixture.47"] else {
      throw HarnessFailure.assertion("50-row service search failed")
    }
    editor.search = ""
    editor.filter = .tmux
    guard editor.drafts.count == 2 else {
      throw HarnessFailure.assertion("Driver kind filter failed")
    }
    editor.filter = .all
    editor.select("dsh.web")
    editor.duplicate()
    guard let copy = editor.selectedDraft, copy.id != "dsh.web", !copy.enabled, editor.isNew else {
      throw HarnessFailure.assertion("Copy did not generate a disabled independent service")
    }
    await editor.save()
    guard catalog.services.count == 51 else { throw HarnessFailure.assertion("Copy was not saved") }
    await editor.remove()
    guard catalog.services.count == 50 else {
      throw HarnessFailure.assertion("Copy was not removed")
    }
    guard await runtime.probeCalls == 0, await runtime.startCalls == 0, await runtime.stopCalls == 0
    else {
      throw HarnessFailure.assertion("Configuration editing performed a service operation or probe")
    }
  }

  private func verifyLifecycleNavigation(
    repository: ConfigRepository, preferences: MaintenancePreferencesStore,
    ports: PortsPreferencesStore, uiPreferences: ServiceCatalogPreferencesStore,
    login: LoginItemModel
  ) async throws {
    let runtime = HarnessCatalogRuntime(running: false)
    let model = ServiceCatalogModel(
      repository: repository, preferences: uiPreferences, runtime: runtime)
    await model.load()
    let presenter = SettingsWindowController(
      preferences: preferences, login: login, portsPreferences: ports, catalog: model)
    presenter.showSettings()
    guard let editor = presenter.servicesEditor, let settingsWindow = presenter.window else {
      throw HarnessFailure.assertion("Persistent service editor missing")
    }
    defer { settingsWindow.close() }
    editor.select("colima.default")
    editor.update(.text("Retained navigation draft"), for: .name)
    editor.search = "Colima"
    editor.filter = .colima
    presenter.navigation.pane = .ports
    let menuWindow = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 370, height: 420),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    menuWindow.isReleasedWhenClosed = false
    let menu = ServiceMenuView(
      model: model, onOpenSettings: presenter.showSettings,
      onConfigureService: presenter.showService)
    menuWindow.contentView = NSHostingView(rootView: menu)
    menuWindow.makeKeyAndOrderFront(nil)
    defer { menuWindow.close() }
    // SwiftUI's self-AX tree is empty on this host. Exercise the production
    // callback and guarded editor methods; real user clicks are a separate gate.
    menu.onConfigureService("dsh.web")
    try await waitUntil("service-target route changes pane and selection") {
      presenter.navigation.pane == .services && editor.selectedID == "dsh.web"
        && editor.search.isEmpty && editor.filter == .all
    }
    guard await runtime.startCalls == 0, model.trustedServiceIDs.isEmpty else {
      throw HarnessFailure.assertion("Navigation implicitly trusted or started a service")
    }
    editor.select("colima.default")
    guard editor.selectedDraft?.name == "Retained navigation draft", editor.hasChanges else {
      throw HarnessFailure.assertion("Targeted navigation discarded another service draft")
    }
    presenter.showService("dsh.web")
    menuWindow.orderOut(nil)
    model.refresh(serviceID: "dsh.web")
    try await waitUntil("selected stopped observation") {
      model.observations["dsh.web"]?.canStart == true
    }
    guard !editor.canStart, editor.start() == nil else {
      throw HarnessFailure.assertion("Untrusted settings Start must remain disabled")
    }
    await model.approve(serviceID: "dsh.web", expectedRevision: model.revision)
    try await waitUntil("explicit trust applied") { model.trustedServiceIDs.contains("dsh.web") }
    guard await runtime.startCalls == 0, editor.canStart else {
      throw HarnessFailure.assertion("Trust must only enable a later explicit Start")
    }
    editor.update(.text("Unsaved launch draft"), for: .name)
    guard !editor.canStart, editor.start() == nil else {
      throw HarnessFailure.assertion("Unsaved draft allowed Start")
    }
    editor.discard()
    guard let start = editor.start() else {
      throw HarnessFailure.assertion("Settings Start unavailable")
    }
    await start.value
    try await waitUntil("settings starts selected service") {
      await runtime.startCalls == 1 && model.observations["dsh.web"]?.canStop == true
        && model.busyServiceIDs.isEmpty
    }
    await editor.prepareStop(owner: presenter.navigation.stopOwner)?.value
    try await waitUntil("settings owns visible stop confirmation") {
      model.pendingStop != nil && self.nativeButton("停止服务", window: settingsWindow) != nil
    }
    guard model.stopConfirmationOwner == presenter.navigation.stopOwner,
      self.nativeButton("停止服务", window: menuWindow) == nil
    else { throw HarnessFailure.assertion("Settings Stop leaked into hidden menu") }
    try await press("取消", in: settingsWindow)
    try await waitUntil("settings cancel retains running service") {
      model.pendingStop == nil && model.busyServiceIDs.isEmpty
    }
    guard await runtime.stopCalls == 0 else {
      throw HarnessFailure.assertion("Cancel stopped service")
    }
    await editor.prepareStop(owner: presenter.navigation.stopOwner)?.value
    try await waitUntil("second settings confirmation") { model.pendingStop != nil }
    presenter.navigation.pane = .general
    try await waitUntil("pane navigation revokes settings confirmation") {
      model.pendingStop == nil
    }
    guard await runtime.stopCalls == 0 else {
      throw HarnessFailure.assertion("Navigation stopped service")
    }
    presenter.showService("dsh.web")
    try await Task.sleep(for: .milliseconds(75))
    await editor.prepareStop(owner: presenter.navigation.stopOwner)?.value
    try await waitUntil("confirmation before closing window") { model.pendingStop != nil }
    settingsWindow.close()
    try await waitUntil("closing settings revokes confirmation") { model.pendingStop == nil }
    presenter.showService("dsh.web")
    try await Task.sleep(for: .milliseconds(75))
    guard presenter.window === settingsWindow, editor.selectedID == "dsh.web" else {
      throw HarnessFailure.assertion("Reopening lost the service or retained window")
    }
    await editor.prepareStop(owner: presenter.navigation.stopOwner)?.value
    try await press("停止服务", in: settingsWindow)
    try await waitUntil("settings Stop completes exactly once") {
      await runtime.stopCalls == 1 && model.observations["dsh.web"]?.canStart == true
        && model.pendingStop == nil && model.busyServiceIDs.isEmpty
    }
    guard let restart = editor.start() else {
      throw HarnessFailure.assertion("Settings restart unavailable")
    }
    await restart.value
    try await waitUntil("settings can start again after Stop") {
      await runtime.startCalls == 2 && model.observations["dsh.web"]?.canStop == true
        && model.busyServiceIDs.isEmpty
    }
  }

  private func press(_ label: String, in window: NSWindow) async throws {
    try await waitUntil("native button \(label) is enabled") {
      self.nativeButton(label, window: window)?.isEnabled == true
    }
    guard let button = nativeButton(label, window: window) else {
      throw HarnessFailure.assertion("Native button disappeared: \(label)")
    }
    button.performClick(nil)
  }

  private func verifyConflictPortRoundTrip(
    temporary: URL, preferences: MaintenancePreferencesStore,
    ports: PortsPreferencesStore, uiPreferences: ServiceCatalogPreferencesStore,
    login: LoginItemModel
  ) async throws {
    let repository = try ConfigRepository(directory: temporary.appendingPathComponent("conflict"))
    try await repository.initializeIfMissing(syntheticConfiguration())
    let runtime = HarnessCatalogRuntime()
    let conflictPort = HarnessPortListeners.conflictPort
    await runtime.setStatus(.portConflict, conflictingPorts: [conflictPort])
    let catalog = ServiceCatalogModel(
      repository: repository, preferences: uiPreferences, runtime: runtime)
    await catalog.load()
    let fixtures = HarnessPortListeners()
    let portsModel = PortsViewModel(
      services: LocalPortsServices(
        inventory: PortInventoryService(scanner: fixtures), associations: fixtures,
        details: fixtures, audit: fixtures),
      preferences: ports, generalTerminator: nil, serviceTerminator: nil, configuration: { nil })
    let presenter = SettingsWindowController(
      preferences: preferences, login: login, portsPreferences: ports, catalog: catalog)
    presenter.portsModel = portsModel
    presenter.showPane(.ports)
    guard let window = presenter.window, let editor = presenter.servicesEditor else {
      throw HarnessFailure.assertion("Settings route fixture has no window or service editor")
    }
    defer { window.close() }
    window.setContentSize(NSSize(width: 850, height: 720))
    try await waitUntil("normal settings Ports pane owns inventory") {
      portsModel.isPresenting(.management)
    }
    portsModel.query = "PriorListener"
    portsModel.filter = .currentUser
    await portsModel.refresh()?.value
    guard portsModel.rows.map(\.port) == [30_081] else {
      throw HarnessFailure.assertion("Normal Ports query did not isolate the synthetic prior row")
    }

    editor.select("colima.default")
    editor.update(.text("Independent unsaved draft"), for: .name)
    editor.select("dsh.web")
    editor.update(.text("Selected unsaved draft"), for: .name)
    presenter.showPane(.general)
    try await waitUntil("General is mounted before the service deep link") {
      self.settingsRouteTarget("devpilot.settings.manageServices", in: window) != nil
        && !portsModel.isPresenting(.management)
    }
    let narrowBack = "devpilot.services.backToList"
    let conflictAction = "devpilot.services.viewConflictPort"
    let returnAction = "devpilot.ports.clearOccupants"
    presenter.showService("dsh.web")
    let originalRevision = catalog.revision
    catalog.refresh(serviceID: "dsh.web")
    try await waitUntil("service conflict is visible in the selected settings pane") {
      window.isKeyWindow && self.settingsRouteTarget(narrowBack, in: window) != nil
        && catalog.observations["dsh.web"]?.conflictingPorts == [conflictPort]
    }
    try await clickSettings(narrowBack, in: window)
    try await waitUntil("narrow inspector returns to the list without losing selection") {
      self.settingsRouteTarget(narrowBack, in: window) == nil
        && editor.selectedID == "dsh.web"
    }
    presenter.showService("dsh.web")
    try await waitUntil("same-service deep link reopens the narrow inspector") {
      self.settingsRouteTarget(narrowBack, in: window) != nil
    }
    try await clickSettings(conflictAction, in: window)
    try await waitUntil("service action opens exact Ports route with listener details") {
      presenter.navigation.pane == .ports && presenter.navigation.isShowingServiceOccupants
        && portsModel.isPresenting(.management) && portsModel.occupantPort == conflictPort
        && portsModel.rows.map(\.port) == [conflictPort]
        && portsModel.detailsResult?.identity?.pid == 42_080
    }
    guard portsModel.query == String(conflictPort), portsModel.filter == .all,
      !presenter.navigation.showsPortsPreferences
    else {
      throw HarnessFailure.assertion("Exact route kept the prior query, filter or preferences")
    }

    try await clickSettings(returnAction, in: window)
    try await waitUntil("Ports return restores the original Settings context") {
      presenter.navigation.pane == .services && !presenter.navigation.isShowingServiceOccupants
        && !portsModel.isPresenting(.management) && portsModel.occupantPort == nil
        && portsModel.query == "PriorListener" && portsModel.filter == .currentUser
        && portsModel.rows.map(\.port) == [30_081] && portsModel.selectedRow == nil
        && self.settingsRouteTarget(narrowBack, in: window) != nil
    }

    let savedPorts = ports.values
    var disabledPorts = savedPorts
    disabledPorts.enabled = false
    try ports.save(disabledPorts)
    try await clickSettings(conflictAction, in: window)
    try await waitUntil("disabled Ports retains the service return action") {
      presenter.navigation.pane == .ports && presenter.navigation.isShowingServiceOccupants
        && window.isKeyWindow && portsModel.isPresenting(.management)
        && !portsModel.settings.enabled && portsModel.rows.isEmpty
        && self.settingsRouteTarget(returnAction, in: window) != nil
    }
    try await clickSettings(returnAction, in: window)
    try await waitUntil("disabled Ports returns to the narrow service inspector") {
      presenter.navigation.pane == .services && !presenter.navigation.isShowingServiceOccupants
        && portsModel.occupantPort == nil
        && self.settingsRouteTarget(narrowBack, in: window) != nil
    }
    try ports.save(savedPorts)

    guard presenter.window === window, editor.selectedID == "dsh.web", editor.hasChanges,
      editor.selectedDraft?.name == "Selected unsaved draft", catalog.revision == originalRevision,
      await runtime.startCalls == 0, await runtime.stopCalls == 0
    else { throw HarnessFailure.assertion("Port round trip lost the draft or changed the catalog") }
    editor.select("colima.default")
    guard editor.hasChanges, editor.selectedDraft?.name == "Independent unsaved draft" else {
      throw HarnessFailure.assertion("Port round trip discarded the other service draft")
    }

    presenter.showService("dsh.web")
    try await clickSettings(conflictAction, in: window)
    try await waitUntil("the conflict route has captured the source service before removal") {
      presenter.navigation.isShowingServiceOccupants && portsModel.occupantPort == conflictPort
        && portsModel.isPresenting(.management)
    }
    try await catalog.remove(serviceID: "dsh.web", expectedRevision: originalRevision)
    editor.select("colima.default")
    try await clickSettings(returnAction, in: window)
    try await waitUntil("return explains the removed service and shows the service list") {
      presenter.navigation.pane == .services && !presenter.navigation.isShowingServiceOccupants
        && editor.showsList && editor.selectedID == nil
        && self.settingsRouteTarget("devpilot.services.portConflictSourceRemoved", in: window)
          != nil
        && self.settingsRouteTarget(narrowBack, in: window) == nil
    }
    guard
      editor.drafts.contains(where: { $0.id == "dsh.web" && $0.name == "Selected unsaved draft" }),
      editor.drafts.contains(where: {
        $0.id == "colima.default" && $0.name == "Independent unsaved draft"
      }),
      portsModel.query == "PriorListener", portsModel.filter == .currentUser,
      await runtime.startCalls == 0, await runtime.stopCalls == 0
    else {
      throw HarnessFailure.assertion(
        "Removed-service return lost a draft, filters or runtime isolation")
    }
  }

  private func settingsRouteTarget(_ identifier: String, in window: NSWindow) -> NSView? {
    func find(_ view: NSView) -> NSView? {
      if view.identifier?.rawValue == identifier, !view.bounds.isEmpty { return view }
      return view.subviews.lazy.compactMap(find).first
    }
    window.contentView?.layoutSubtreeIfNeeded()
    return window.contentView.flatMap(find)
  }

  private func clickSettings(_ identifier: String, in window: NSWindow) async throws {
    var target: NSView?
    try await waitUntil("Settings route action \(identifier) is visible") {
      target = self.settingsRouteTarget(identifier, in: window)
      return target != nil
    }
    guard let target else { throw HarnessFailure.assertion("Settings route click has no target") }
    let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      guard
        let event = NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
      else { throw HarnessFailure.assertion("Could not construct local Settings route click") }
      window.sendEvent(event)
    }
  }

  private func verifyStopConfirmation(
    catalog: ServiceCatalogModel, runtime: HarnessCatalogRuntime,
    openSettings: @escaping @MainActor () -> Void
  ) async throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 370, height: 420),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: ServiceMenuView(model: catalog, onOpenSettings: openSettings))
    window.center()
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    let initialStopCalls = await runtime.stopCalls
    guard let prepare = catalog.prepareStop(serviceID: "dsh.web") else {
      throw HarnessFailure.assertion("Could not prepare generic Stop")
    }
    await prepare.value
    try await waitUntil("Stop panel presents native button") {
      self.nativeButton("停止服务", window: window) != nil
    }
    guard let stop = nativeButton("停止服务", window: window) else {
      throw HarnessFailure.assertion("Stop button disappeared")
    }
    stop.performClick(nil)
    try await waitUntil("Stop completes exactly once") {
      await runtime.stopCalls == initialStopCalls + 1
        && catalog.pendingStop == nil && catalog.busyServiceIDs.isEmpty
    }
    try await waitUntil("Stop panel dismisses") { self.nativeButton("停止服务", window: window) == nil }
    guard let secondPreparation = catalog.prepareStop(serviceID: "dsh.web") else {
      throw HarnessFailure.assertion("Second Stop preparation failed")
    }
    await secondPreparation.value
    try await waitUntil("Cancel button receives initial keyboard focus") {
      guard let cancel = self.nativeButton("取消", window: window) else { return false }
      return window.firstResponder === cancel
    }
    try key("\r", code: 36, to: window)
    try await Task.sleep(for: .milliseconds(50))
    guard await runtime.stopCalls == initialStopCalls + 1 else {
      throw HarnessFailure.assertion("Return implicitly confirmed destructive Stop")
    }
    if catalog.pendingStop == nil {
      guard let thirdPreparation = catalog.prepareStop(serviceID: "dsh.web") else {
        throw HarnessFailure.assertion("Third Stop preparation failed")
      }
      await thirdPreparation.value
    }
    try await waitUntil("Escape cancel button appears") {
      self.nativeButton("取消", window: window) != nil
    }
    try key("\u{1b}", code: 53, to: window)
    try await waitUntil("Escape cancels pending confirmation") { catalog.pendingStop == nil }
    guard await runtime.stopCalls == initialStopCalls + 1 else {
      throw HarnessFailure.assertion("Cancelling stopped a service")
    }
  }

  private func key(_ characters: String, code: UInt16, to window: NSWindow) throws {
    guard
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
    else {
      throw HarnessFailure.assertion("Could not construct synthetic keyboard event")
    }
    if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
  }

  private func nativeButton(_ label: String, window: NSWindow) -> NSButton? {
    func search(_ view: NSView) -> NSButton? {
      if let button = view as? NSButton,
        button.accessibilityIdentifier() == label || button.title == label
          || button.accessibilityLabel() == label
      {
        return button
      }
      for child in view.subviews { if let button = search(child) { return button } }
      return nil
    }
    for sheet in window.sheets {
      if let content = sheet.contentView, let button = search(content) { return button }
    }
    return window.contentView.flatMap(search)
  }
  private func waitUntil(
    _ label: String, attempts: Int = 100, _ condition: @MainActor () async -> Bool
  ) async throws {
    for _ in 0..<attempts {
      if await condition() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    func describe(_ view: NSView) -> String {
      let title = (view as? NSButton).map { " title=\($0.title)" } ?? ""
      let label = view.accessibilityLabel() ?? ""
      let identifier = view.accessibilityIdentifier()
      let interesting = view is NSButton || !identifier.isEmpty || !label.isEmpty
      guard interesting else {
        return view.subviews.map(describe).filter { !$0.isEmpty }.joined(separator: ", ")
      }
      let children = view.subviews.map(describe).filter { !$0.isEmpty }.joined(separator: ", ")
      return "\(type(of: view))\(title) id=\(identifier) label=\(label) [\(children)]"
    }
    let windows = NSApplication.shared.windows.map { window in
      "\(type(of: window)): visible=\(window.isVisible), key=\(window.isKeyWindow), "
        + "sheets=\(window.sheets.count), content="
        + (window.contentView.map(describe) ?? "nil")
    }.joined(separator: "\n")
    throw HarnessFailure.assertion(
      "\(label) did not settle within \(Double(attempts) * 0.025) seconds; active=\(NSApplication.shared.isActive), "
        + "policy=\(NSRunningApplication.current.activationPolicy.rawValue)\n\(windows)"
    )
  }

  private func render<Content: View>(
    _ content: Content, size: NSSize, scheme: ColorScheme, destination: URL
  ) throws {
    let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
    NSApplication.shared.appearance = appearance
    let host = NSHostingView(rootView: content.environment(\.colorScheme, scheme))
    host.appearance = appearance
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = appearance
    window.backgroundColor = .windowBackgroundColor
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let fitted = host.fittingSize
    window.setContentSize(fitted)
    host.setFrameSize(fitted)
    host.layoutSubtreeIfNeeded()
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
      throw HarnessFailure.assertion("Could not create view bitmap")
    }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
      throw HarnessFailure.assertion("Could not encode view bitmap")
    }
    try png.write(to: destination)
    window.close()
  }
}
