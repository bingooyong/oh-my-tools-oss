import AppKit

@MainActor final class ClipboardFocusTrace: NSObject {
  private let presenter: ClipboardPanelController
  private let startedAt = ProcessInfo.processInfo.systemUptime
  private var events: [String] = []

  init(presenter: ClipboardPanelController) {
    self.presenter = presenter
    super.init()
    for name in [
      NSApplication.didBecomeActiveNotification, NSApplication.willResignActiveNotification,
      NSApplication.didResignActiveNotification, NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification, NSWindow.willCloseNotification,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(observed(_:)), name: name, object: nil)
    }
    for name in [
      NSWorkspace.didActivateApplicationNotification,
      NSWorkspace.didDeactivateApplicationNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(observed(_:)), name: name, object: nil)
    }
    record("begin")
  }

  func finish(in output: URL) {
    record("end")
    NotificationCenter.default.removeObserver(self)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    try? Data(events.joined(separator: "\n").utf8).write(
      to: output.appendingPathComponent("clipboard-focus.txt"))
  }

  func record(_ stage: String) {
    let panel = presenter.window
    let frontmost = NSWorkspace.shared.frontmostApplication
    let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
    events.append(
      "\(elapsed) \(stage) panel=\(panel?.windowNumber ?? -1) "
        + "visible=\(panel?.isVisible == true) key=\(panel?.isKeyWindow == true) "
        + "appKey=\(NSApp.keyWindow?.windowNumber ?? -1) active=\(NSApp.isActive) "
        + "frontmost=\(frontmost?.bundleIdentifier ?? "none")/\(frontmost?.processIdentifier ?? -1)"
    )
  }

  @objc private func observed(_ notification: Notification) {
    let window = notification.object as? NSWindow
    let application =
      notification.userInfo?[NSWorkspace.applicationUserInfoKey]
      as? NSRunningApplication
    record(
      "\(notification.name.rawValue) window=\(window?.windowNumber ?? -1) "
        + "application=\(application?.bundleIdentifier ?? "none")")
  }
}
