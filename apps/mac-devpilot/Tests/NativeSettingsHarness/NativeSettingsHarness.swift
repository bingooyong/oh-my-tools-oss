import AppKit
import DevPilotCore
import SwiftUI

private struct HarnessColima: ColimaMaintaining {
  let state: ServiceStatus
  func refresh() async -> ColimaMaintenanceStatus {
    .init(status: state, checkedAt: Date())
  }
  func start() async -> OperationOutcome { .failed(.unsupportedAction) }
  func stop() async -> OperationOutcome { .failed(.unsupportedAction) }
}

private struct HarnessDsh: DshStatusChecking {
  let running: Bool
  func refresh() async -> DshStatusSnapshot {
    .init(
      session: running ? .present : .absent, port: running ? .present : .absent,
      listenerPIDs: running ? [4242] : [], httpStatus: running ? 401 : nil,
      httpError: running ? nil : .queryFailed, checkedAt: Date())
  }
}

private actor HarnessLifecycle: DshLifecycleManaging {
  private(set) var stopCalls = 0
  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult { .succeeded }
  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation {
    .init(
      sessionName: "fixture", workingDirectory: configuration.workingDirectory.path,
      listenerPIDs: [4242], expiresAt: Date().addingTimeInterval(30))
  }
  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async
    -> DshOperationResult
  {
    stopCalls += 1
    return .succeeded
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

@main struct NativeSettingsHarness {
  @MainActor static func main() {
    // This process owns only fake services and isolated preferences. A bounded
    // lifetime also prevents an AppKit stall from leaving a test App behind.
    DispatchQueue.global().asyncAfter(deadline: .now() + 25) { exit(70) }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let delegate = HarnessDelegate()
    application.delegate = delegate
    application.run()
    withExtendedLifetime(delegate) {}
  }
}

@MainActor private final class HarnessDelegate: NSObject, NSApplicationDelegate {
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
    guard CommandLine.arguments.count == 2 else {
      throw HarnessFailure.assertion("Expected one output directory")
    }
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let suite = "com.devpilot.settings-harness." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw HarnessFailure.assertion("Isolated defaults unavailable")
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("/Users/developer/Code/deepseek-harness", forKey: "devpilot.dsh.workingDirectory")
    let preferences = MaintenancePreferencesStore(preferences: defaults)
    let loginController = HarnessLogin()
    let login = LoginItemModel(controller: loginController)
    let presenter = SettingsWindowController(preferences: preferences, login: login)
    // This is the exact action injected into the production gear button.
    let openSettings = presenter.showSettings
    openSettings()
    try await waitUntil("settings opens visible and key") {
      presenter.window?.isVisible == true && presenter.window?.isKeyWindow == true
    }
    guard let original = presenter.window, original.frame.width > 0, original.frame.height > 0,
      NSApplication.shared.isActive,
      original.identifier?.rawValue == "devpilot.settingsWindow",
      original.contentView is NSHostingView<SettingsView>
    else { throw HarnessFailure.assertion("Settings window is not visible, key and active") }
    preferences.values.showColima = false
    original.close()
    try await waitUntil("settings closes") { !original.isVisible }
    openSettings()
    try await waitUntil("settings reopens visible and key") {
      original.isVisible && original.isKeyWindow
    }
    guard presenter.window === original, !preferences.values.showColima else {
      throw HarnessFailure.assertion("Reopening did not reuse the window and preferences")
    }
    preferences.values.showColima = true
    guard loginController.mutations == 0 else {
      throw HarnessFailure.assertion("Window presentation changed login registration")
    }
    original.close()
    try await verifyStopConfirmation(preferences: preferences, openSettings: openSettings)

    for (name, color, running) in [
      ("menu-running-light", ColorScheme.light, true),
      ("menu-running-dark", ColorScheme.dark, true),
      ("menu-stopped-light", ColorScheme.light, false),
    ] {
      let model = ServiceDashboardModel(
        colima: HarnessColima(state: running ? .running : .stopped),
        dsh: HarnessDsh(running: running), dshLifecycle: HarnessLifecycle())
      await model.refresh()
      try render(
        ServiceMenuView(model: model, preferences: preferences, onOpenSettings: openSettings),
        size: NSSize(width: 350, height: 700), scheme: color,
        destination: output.appendingPathComponent(name + ".png"))
    }
    preferences.values.showColima = false
    preferences.values.showDsh = false
    let hiddenModel = ServiceDashboardModel(
      colima: HarnessColima(state: .stopped), dsh: HarnessDsh(running: false),
      dshLifecycle: HarnessLifecycle())
    try render(
      ServiceMenuView(model: hiddenModel, preferences: preferences, onOpenSettings: openSettings),
      size: NSSize(width: 350, height: 700), scheme: .light,
      destination: output.appendingPathComponent("menu-all-hidden.png"))
    preferences.values.showColima = true
    preferences.values.showDsh = true
    for pane in SettingsPane.allCases {
      for (suffix, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
        try render(
          SettingsView(preferences: preferences, login: login, initialPane: pane),
          size: NSSize(width: 580, height: 620), scheme: scheme,
          destination: output.appendingPathComponent(
            "settings-\(pane == .general ? "general" : "dsh")-\(suffix).png"))
      }
    }
    let report: [String: Any] = [
      "bundleID": Bundle.main.bundleIdentifier ?? "none",
      "windowVisible": true, "windowKey": true, "applicationActive": true,
      "windowReusedAfterClose": true, "preferencesRetained": true,
      "stopConfirmationActionVerified": true, "stopCancellationVerified": true,
      "realServiceActions": false, "realLoginActions": false,
      "menuClickAutomated": false, "previewsUseSyntheticData": true,
      "previewCount": 8,
    ]
    let data = try JSONSerialization.data(
      withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
    try data.write(to: output.appendingPathComponent("settings-window-result.json"))
    print(String(decoding: data, as: UTF8.self))
  }

  private func verifyStopConfirmation(
    preferences: MaintenancePreferencesStore, openSettings: @escaping @MainActor () -> Void
  ) async throws {
    let lifecycle = HarnessLifecycle()
    let model = ServiceDashboardModel(
      colima: HarnessColima(state: .running), dsh: HarnessDsh(running: true),
      dshLifecycle: lifecycle)
    await model.refresh()
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 350, height: 420),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: ServiceMenuView(
        model: model, preferences: preferences, onOpenSettings: openSettings))
    window.center()
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    let configuration = try preferences.dshConfiguration()
    guard let prepare = model.prepareDshStop(configuration: configuration) else {
      throw HarnessFailure.assertion("Could not prepare synthetic Stop confirmation")
    }
    await prepare.value
    try await waitUntil("Stop alert presents native button") {
      self.alertButton("停止服务", window: window) != nil
    }
    guard let stop = alertButton("停止服务", window: window) else {
      throw HarnessFailure.assertion("Synthetic Stop alert button disappeared")
    }
    stop.performClick(nil)
    try await waitUntil("Stop alert action completes exactly once") {
      let calls = await lifecycle.stopCalls
      return calls == 1 && !model.isStoppingDsh && model.pendingDshStop == nil
    }
    try await waitUntil("Stop alert dismisses") {
      self.alertButton("停止服务", window: window) == nil
    }
    guard model.dshOperationError == nil,
      let secondPreparation = model.prepareDshStop(configuration: configuration)
    else { throw HarnessFailure.assertion("Synthetic Stop did not complete cleanly") }
    await secondPreparation.value
    try await waitUntil("Cancel alert presents native button") {
      self.alertButton("取消", window: window) != nil
    }
    guard let cancel = alertButton("取消", window: window) else {
      throw HarnessFailure.assertion("Synthetic Cancel alert button disappeared")
    }
    cancel.performClick(nil)
    try await waitUntil("Cancel clears pending confirmation") { model.pendingDshStop == nil }
    guard await lifecycle.stopCalls == 1 else {
      throw HarnessFailure.assertion("Cancelling confirmation stopped the service")
    }
  }

  private func alertButton(_ title: String, window: NSWindow) -> NSButton? {
    func search(_ view: NSView) -> NSButton? {
      if let button = view as? NSButton, button.title == title { return button }
      for child in view.subviews {
        if let button = search(child) { return button }
      }
      return nil
    }
    // Inspect only this harness's own sheet, never another application's UI.
    for sheet in window.sheets {
      if let content = sheet.contentView, let button = search(content) { return button }
    }
    return nil
  }

  private func waitUntil(_ label: String, _ condition: @MainActor () async -> Bool) async throws {
    for _ in 0..<100 {
      if await condition() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    func describe(_ view: NSView) -> String {
      let title = (view as? NSButton).map { " title=\($0.title)" } ?? ""
      return "\(type(of: view))\(title) [\(view.subviews.map(describe).joined(separator: ", "))]"
    }
    let windows = NSApplication.shared.windows.map { window in
      "\(type(of: window)): visible=\(window.isVisible), key=\(window.isKeyWindow), "
        + "sheets=\(window.sheets.count), content="
        + (window.contentView.map(describe) ?? "nil")
    }.joined(separator: "\n")
    throw HarnessFailure.assertion(
      "\(label) did not settle within 2.5 seconds; active=\(NSApplication.shared.isActive), "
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
