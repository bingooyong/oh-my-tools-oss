import AppKit
import DevPilotCore
import SwiftUI

@MainActor
enum V21SettingsFixtures {
  static func capture(_ snapshot: VisualV21Snapshot, scratch: URL) async throws {
    let defaults = snapshot.defaults
    let preferences = MaintenancePreferencesStore(preferences: defaults)
    let ports = PortsPreferencesStore(preferences: defaults)
    let login = LoginItemModel(controller: VisualLogin())
    let clipboard = ClipboardController(
      directory: scratch.appendingPathComponent("clipboard"), defaults: defaults,
      hotKey: VisualClipboardShortcut(), frontmost: { nil }, automaticMonitoring: false)
    let service = VisualShortcut()
    let commands = AlfredCommandCoordinator(
      fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
      gatewayStore: GatewayPreferencesStore(preferences: defaults),
      hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
      hotKeyController: service, fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      fileSearchHotKeyController: VisualShortcut(),
      workflowDocumentStore: WorkflowDocumentStore(defaults: defaults))
    let rest = SmartBreakController(
      store: SmartBreakPreferencesStore(preferences: defaults), presenter: VisualBreakPresenter(),
      hotKey: VisualShortcut(), automaticallyTicks: false)
    let shortcuts: (Bool) -> AnyView = { visible in
      AnyView(
        DevPilotShortcutSettings(
          clipboard: clipboard, commands: commands, smartBreak: rest, isVisible: visible,
          openClipboard: {}, openWorkbench: {}))
    }

    func settings(_ pane: SettingsPane) -> some View {
      SettingsView(
        preferences: preferences, login: login, portsPreferences: ports, initialPane: pane,
        smartBreak: rest, clipboard: clipboard,
        petSettingsBuilder: { AnyView(EmptyView()) },
        fileSearchSettingsBuilder: { AnyView(EmptyView()) },
        workflowSettingsBuilder: { AnyView(EmptyView()) },
        gatewaySettingsBuilder: { AnyView(EmptyView()) }, shortcutSettingsBuilder: shortcuts)
    }

    try await snapshot.capture("S09") { settings(.appearance) }
    try await snapshot.capture("S10") { settings(.general) }
    try await verifyAppearanceWindow(defaults: defaults) { settings(.appearance) }

    clipboard.setHotKey(ClipboardHotKey.defaultClipboard)
    rest.start()
    commands.setFileSearchEnabled(true)
    commands.syncQuickCommandHotKey()
    defer {
      commands.shutdown()
      rest.shutdown()
    }
    guard clipboard.hotKeyStatus == .registered, rest.isHotKeyRegistered,
      commands.isHotKeyRegistered, commands.isFileSearchHotKeyRegistered
    else { throw RecordingFixtureError.initialRegistrationMissing }
    try await snapshot.capture("K03") { settings(.shortcuts) }
    commands.setHotKeyRecording(true)
    try await snapshot.capture("K04") { settings(.shortcuts) }
    commands.setHotKeyRecording(false)
    let candidate = SmartBreakShortcut(
      keyCode: 0, command: true, shift: true, option: false, control: false)
    service.occupied = candidate
    let before = commands.hotKeySettings
    commands.saveHotKeySettings(QuickCommandHotKeySettings(shortcut: candidate))
    precondition(commands.hotKeySettings == before)
    precondition(commands.isHotKeyRegistered && commands.hotKeyErrorMessage != nil)
    try await snapshot.capture("K05") { settings(.shortcuts) }
    commands.syncQuickCommandHotKey()
    try await verifyRecordingWindow(
      clipboard: clipboard, commands: commands, rest: rest, candidate: candidate, defaults: defaults
    ) {
      settings(.shortcuts)
    }
  }

  private static func verifyAppearanceWindow<Content: View>(
    defaults: UserDefaults, @ViewBuilder content: () -> Content
  ) async throws {
    let frame = NSRect(x: -10_000, y: -10_000, width: 1280, height: 800)
    let window = NSWindow(
      contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: content().defaultAppStorage(defaults))
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: frame.size)
    window.orderFrontRegardless()
    defer { window.close() }

    func settle() async throws {
      try await Task.sleep(for: .milliseconds(90))
      host.layoutSubtreeIfNeeded()
    }

    func choose(_ x: CGFloat, _ top: CGFloat) async throws {
      try click(NSPoint(x: x, y: frame.height - top), in: window)
      try await settle()
    }

    try await settle()
    try await choose(681, 499)
    guard
      defaults.string(forKey: DevPilotAppearanceKey.density) == DevPilotDensity.compact.rawValue,
      defaults.integer(forKey: DevPilotAppearanceKey.menu) == DevPilotMenuSize.standard.rawValue
    else { throw AppearanceFixtureError.densityWritesMenuWidth }
    try await choose(787, 564)
    guard defaults.integer(forKey: DevPilotAppearanceKey.menu) == DevPilotMenuSize.wide.rawValue,
      defaults.string(forKey: DevPilotAppearanceKey.density) == DevPilotDensity.compact.rawValue
    else { throw AppearanceFixtureError.menuWidthWritesDensity }
    try await choose(835, 300)
    try await choose(1039, 195)
    guard defaults.string(forKey: DevPilotAppearanceKey.theme) == DevPilotTheme.pine.rawValue,
      defaults.string(forKey: DevPilotAppearanceKey.mode) == DevPilotAppearanceMode.system.rawValue
    else { throw AppearanceFixtureError.systemModeDropsTheme }
    try await choose(1183, 113)
    guard defaults.string(forKey: DevPilotAppearanceKey.theme) == DevPilotTheme.midnight.rawValue,
      defaults.string(forKey: DevPilotAppearanceKey.mode) == DevPilotAppearanceMode.system.rawValue,
      defaults.string(forKey: DevPilotAppearanceKey.density) == DevPilotDensity.standard.rawValue,
      defaults.integer(forKey: DevPilotAppearanceKey.menu) == DevPilotMenuSize.standard.rawValue
    else { throw AppearanceFixtureError.restoreDefaults }
  }

  private enum AppearanceFixtureError: Error {
    case densityWritesMenuWidth
    case menuWidthWritesDensity
    case systemModeDropsTheme
    case restoreDefaults
  }

  private static func click(_ point: NSPoint, in window: NSWindow) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      guard
        let event = NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1,
          pressure: type == .leftMouseDown ? 1 : 0)
      else { throw RecordingFixtureError.eventCreation }
      window.sendEvent(event)
    }
  }

  private static func verifyRecordingWindow<Content: View>(
    clipboard: ClipboardController, commands: AlfredCommandCoordinator,
    rest: SmartBreakController, candidate: SmartBreakShortcut, defaults: UserDefaults,
    @ViewBuilder content: () -> Content
  ) async throws {
    let frame = NSRect(x: -10_000, y: -10_000, width: 1280, height: 800)
    let window = NSWindow(
      contentRect: frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    let host = NSHostingView(rootView: content().defaultAppStorage(defaults))
    host.safeAreaRegions = []
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.close() }

    func settle() async throws {
      try await Task.sleep(for: .milliseconds(90))
      host.layoutSubtreeIfNeeded()
    }

    func press(_ character: String, keyCode: UInt16, in target: NSWindow) throws -> NSEvent {
      guard
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
          context: nil, characters: character, charactersIgnoringModifiers: character,
          isARepeat: false, keyCode: keyCode)
      else { throw RecordingFixtureError.eventCreation }
      return event
    }

    func warningPixels() throws -> Int {
      let guidance = NSRect(x: 409, y: host.isFlipped ? 428 : 337, width: 420, height: 35)
      guard let bitmap = host.bitmapImageRepForCachingDisplay(in: guidance) else {
        throw RecordingFixtureError.missingBitmap
      }
      host.cacheDisplay(in: guidance, to: bitmap)
      var count = 0
      for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
          guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
            continue
          }
          if color.redComponent > 0.6 && color.redComponent - color.blueComponent > 0.25 {
            count += 1
          }
        }
      }
      return count
    }

    try await settle()
    // Click the shortcut controls in the fixed-size K03 fixture, using window coordinates.
    try click(NSPoint(x: 586, y: 538), in: window)
    try await settle()
    guard clipboard.settings.shortcut == nil, clipboard.hotKeyStatus == .disabled else {
      throw RecordingFixtureError.clipboardShortcutDidNotRemove
    }
    try click(NSPoint(x: 508, y: 538), in: window)
    try await settle()
    guard clipboard.settings.shortcut == ClipboardHotKey.defaultClipboard,
      clipboard.hotKeyStatus == .registered
    else { throw RecordingFixtureError.clipboardShortcutDidNotRestore }

    let escape = try press("\u{1B}", keyCode: 53, in: window)
    try click(NSPoint(x: 475, y: 380), in: window)
    try await settle()
    guard commands.isFileSearchHotKeyRecording, !commands.isFileSearchHotKeyRegistered else {
      throw RecordingFixtureError.fileSearchRecordingDidNotStart
    }
    NSApplication.shared.sendEvent(escape)
    try await settle()
    guard !commands.isFileSearchHotKeyRecording, commands.isFileSearchHotKeyRegistered else {
      throw RecordingFixtureError.fileSearchRecordingDidNotCancel
    }

    try click(NSPoint(x: 504, y: 438), in: window)
    try await settle()
    guard commands.isRecordingHotKey, !commands.isHotKeyRegistered else {
      throw RecordingFixtureError.recordingDidNotStart
    }

    let before = try warningPixels()
    NSApplication.shared.sendEvent(try press("a", keyCode: 0, in: window))
    try await settle()
    guard commands.isRecordingHotKey, try warningPixels() > before else {
      throw RecordingFixtureError.invalidChordFeedbackMissing
    }

    NSApplication.shared.sendEvent(escape)
    try await settle()
    guard !commands.isRecordingHotKey, commands.isHotKeyRegistered else {
      throw RecordingFixtureError.recordingDidNotCancel
    }

    commands.saveHotKeySettings(QuickCommandHotKeySettings(shortcut: candidate))
    try await settle()
    guard commands.hotKeyErrorMessage != nil, window.performKeyEquivalent(with: escape) else {
      throw RecordingFixtureError.conflictDidNotHandleEscape
    }
    try await settle()
    guard !window.performKeyEquivalent(with: escape), commands.isHotKeyRegistered else {
      throw RecordingFixtureError.conflictDidNotDismiss
    }

    let oldShortcut = rest.settings.shortcut
    try click(NSPoint(x: 479, y: 273), in: window)
    try await settle()
    guard rest.isRecordingShortcut, !rest.isHotKeyRegistered else {
      throw RecordingFixtureError.screensaverRecordingDidNotStart
    }
    let unrelated = NSWindow(
      contentRect: NSRect(x: -12_000, y: -12_000, width: 120, height: 100),
      styleMask: [.titled], backing: .buffered, defer: false)
    unrelated.isReleasedWhenClosed = false
    unrelated.orderFrontRegardless()
    defer { unrelated.close() }
    NSApplication.shared.sendEvent(try press("\u{1B}", keyCode: 53, in: unrelated))
    guard rest.isRecordingShortcut else { throw RecordingFixtureError.unrelatedWindowCaptured }
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    guard !rest.isRecordingShortcut, rest.isHotKeyRegistered, rest.settings.shortcut == oldShortcut
    else { throw RecordingFixtureError.screensaverRecordingDidNotCancel }
  }

  private enum RecordingFixtureError: Error {
    case initialRegistrationMissing, clipboardShortcutDidNotRemove, clipboardShortcutDidNotRestore
    case fileSearchRecordingDidNotStart, fileSearchRecordingDidNotCancel
    case eventCreation, missingBitmap, recordingDidNotStart, invalidChordFeedbackMissing
    case recordingDidNotCancel, conflictDidNotHandleEscape, conflictDidNotDismiss
    case screensaverRecordingDidNotStart, unrelatedWindowCaptured, screensaverRecordingDidNotCancel
  }
}

@MainActor
private final class VisualLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}

@MainActor
private final class VisualShortcut: SmartBreakHotKeyControlling {
  var occupied: SmartBreakShortcut?
  private(set) var isRegistered = false
  private(set) var registrationError: String?

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    isRegistered = shortcut != occupied
    registrationError = isRegistered ? nil : "这个快捷键已被占用，原快捷键仍可使用。"
    return isRegistered
  }

  func unregister() { isRegistered = false }
}

@MainActor
private final class VisualClipboardShortcut: ClipboardHotKeyRegistering {
  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    shortcut == nil ? .disabled : .registered
  }
  func stop() {}
}

@MainActor
private final class VisualBreakPresenter: SmartBreakPresenting {
  func render(
    snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions
  ) -> Bool { true }
  func dismiss() {}
}
