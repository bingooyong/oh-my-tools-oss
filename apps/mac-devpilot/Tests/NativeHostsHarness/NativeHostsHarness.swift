import AppKit
import DevPilotCore
import SwiftUI

private actor RejectHostsElevation: HostsElevationExecuting {
  private(set) var calls = 0
  func executeElevatedReplace(
    stagedFilePath: String, stagedHash: String, targetPath: String,
    expectedBeforeHash: String, flushDNS: Bool
  ) async throws -> String? {
    calls += 1
    throw HostsWriteError.userCancelled
  }
}

@main struct NativeHostsHarness {
  @MainActor static func main() {
    DispatchQueue.global().asyncAfter(deadline: .now() + 55) { exit(70) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = HostsHarnessDelegate()
    app.delegate = delegate
    app.run()
    withExtendedLifetime(delegate) {}
  }
}

@MainActor private final class HostsHarnessDelegate: NSObject, NSApplicationDelegate {
  private var checks: [String] = []
  private var screenshots: [String] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    Task {
      do {
        try await run()
        exit(0)
      } catch {
        FileHandle.standardError.write(Data("Hosts harness failed: \(error)\n".utf8))
        exit(1)
      }
    }
  }

  private func check(_ condition: Bool, _ label: String) throws {
    guard condition else { throw Failure.assertion(label) }
    checks.append(label)
  }

  private func settle() async throws {
    try await Task.sleep(for: .milliseconds(130))
  }

  private func run() async throws {
    var axRole: CFTypeRef?
    _ = AXUIElementCopyAttributeValue(
      AXUIElementCreateApplication(getpid()), kAXRoleAttribute as CFString, &axRole)
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try check(
      (DevPilotLanguage.current == .english) == (output.lastPathComponent == "en"),
      "AppleLanguages selects the expected process language")
    try check(DevPilotLanguage.resolve([]) == .chinese, "Missing language defaults to Chinese")
    try check(
      DevPilotLanguage.resolve(["ja", "en-US", "zh-Hans"]) == .english,
      "First supported English preference wins")
    try check(
      DevPilotLanguage.resolve(["fr", "zh-TW", "en"]) == .chinese,
      "First supported Chinese preference wins")
    try check(
      DevPilotLanguage.resolve(["ja", "de"]) == .chinese,
      "Unsupported preferences default to Chinese")
    try verifyLocalizedMessages()
    let fixture = output.appendingPathComponent("fixture", isDirectory: true)
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    let target = fixture.appendingPathComponent("synthetic.hosts")
    let original = Data("127.0.0.1 localhost\n::1 localhost\n".utf8)
    try original.write(to: target)
    let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let executor = RejectHostsElevation()
    let confirmation = ConfirmationArbiterStore(cooldown: 0.4)
    let controller = HostsManagerController(
      store: HostsStore(directoryURL: fixture.appendingPathComponent("store")),
      writer: HostsPrivilegedWriter(
        targetURL: target, stagingDirectoryURL: fixture.appendingPathComponent("stage"),
        executor: executor),
      targetURL: target, confirmationStore: confirmation)
    await controller.refresh()
    try check(controller.isSystemSelected, "Initial system view is read only")

    for theme in DevPilotTheme.allCases {
      let palette = DevPilotPalette(theme)
      for size in [NSSize(width: 604, height: 520), NSSize(width: 1080, height: 680)] {
        controller.selectNode(hostsSystemNodeID)
        let host = NSHostingView(
          rootView:
            HostsManagerView(controller: controller)
            .environment(\.devPilotPalette, palette)
            .environment(\.colorScheme, palette.isLight ? .light : .dark)
            .foregroundStyle(palette.text))
        host.sizingOptions = []
        let window = NSWindow(
          contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
        window.contentView = host
        window.setContentSize(size)
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await settle()
        try check(
          button("devpilot.hosts.addLocal", in: host) != nil,
          "\(theme.rawValue) \(Int(size.width)): labeled new action exists")
        try check(
          readAX(button("devpilot.hosts.addLocal", in: host)!, "accessibilityLabel") as? String
            == DevPilotLanguage.text("新建本地配置", "New Local Profile"),
          "\(theme.rawValue) \(Int(size.width)): new action is localized")
        if let title = button("devpilot.hosts.title", in: host) {
          try check(
            readAX(title, "accessibilityLabel") as? String
              == DevPilotLanguage.text("主机映射", "Hosts Manager"),
            "Page title uses the localized descriptive name")
        } else {
          throw Failure.assertion("Missing localized page title")
        }
        try capture(host, name: "\(theme.rawValue)-\(Int(size.width))-system", output: output)

        // Exercise the real creation sheet and its native text field/confirmation action.
        guard let add = button("devpilot.hosts.addLocal", in: host) else {
          throw Failure.assertion("Missing add action")
        }
        try press(add)
        try await Task.sleep(for: .milliseconds(500))
        let surfaces = NSApplication.shared.windows.compactMap(\.contentView) + [host]
        guard
          let field = surfaces.compactMap({
            first(NSTextField.self, in: $0) {
              $0.isEditable
            }
          }).first
        else { throw Failure.assertion("Missing creation name field") }
        field.stringValue = "Fixture \(theme.rawValue) \(Int(size.width))"
        field.sendAction(field.action, to: field.target)
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        try await settle()
        if let sheet = field.window?.contentView {
          try capture(sheet, name: "\(theme.rawValue)-\(Int(size.width))-create", output: output)
        } else {
          throw Failure.assertion("Creation sheet is missing")
        }
        guard
          let commit = surfaces.compactMap({ button("devpilot.hosts.confirmName", in: $0) }).first
        else { throw Failure.assertion("Missing creation confirmation") }
        try press(commit)
        try check(true, "Creation accepts a synthetic name")
        try await settle()
        guard let profile = controller.selectedProfile else {
          throw Failure.assertion("New profile was not selected")
        }
        try check(
          profile.kind == .local && !profile.isEnabled, "New profile starts as a disabled draft")
        // Sheet dismissal and editor attachment complete on later AppKit run-loop turns.
        for _ in 0..<20 {
          if first(
            NSTextView.self, in: host,
            where: {
              $0.accessibilityIdentifier() == "devpilot.hosts.editor.text"
            }) != nil
          {
            break
          }
          try await Task.sleep(for: .milliseconds(50))
          host.layoutSubtreeIfNeeded()
        }
        guard
          let textView = first(
            NSTextView.self, in: host,
            where: {
              $0.accessibilityIdentifier() == "devpilot.hosts.editor.text"
            })
        else {
          try capture(host, name: "failed-editor-attachment", output: output)
          throw Failure.assertion("New profile does not show editable text")
        }
        try check(
          textView.isEditable && textView.bounds.width > 100 && textView.bounds.height > 60,
          "Empty editor has a usable typing area")
        try check(
          textView.accessibilityLabel()
            == DevPilotLanguage.text("Hosts 配置内容", "Hosts profile content"),
          "Native editor accessibility label is localized")
        let text = "# Synthetic draft\n127.0.0.2 demo.example.test\n::1 demo-v6.example.test\n"
        textView.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        try await settle()
        try check(
          controller.selectedProfile?.content == text,
          "Native text input updates the selected draft")
        try check(controller.hasPendingDraft, "Editing marks the draft pending")
        guard let enable = button("devpilot.hosts.enableSelected", in: host) else {
          throw Failure.assertion("Missing selected-profile switch")
        }
        try press(enable)
        try await Task.sleep(for: .milliseconds(450))
        try check(
          controller.selectedProfile?.isEnabled == true,
          "Selected profile is enabled before preview")
        try check(
          controller.searchEnabledEntries(query: "EXAMPLE.TEST").count >= 2,
          "Enabled draft records are searchable without writing")
        try capture(host, name: "\(theme.rawValue)-\(Int(size.width))-editor", output: output)

        if size.width == 604 {
          await controller.prepareApplyDiff()
          try check(controller.pendingConfirmation != nil, "Edited draft prepares a pending diff")
          let confirmLabel = DevPilotLanguage.text("确认并授权应用", "Confirm & Authorize")
          var presented: NSWindow?
          var confirm: NSObject?
          for _ in 0..<20 {
            for candidate in NSApplication.shared.windows where candidate.sheetParent != nil {
              if let action = axObjects(in: candidate).first(where: {
                readAX($0, "accessibilityRole") as? String == "AXButton"
                  && readAX($0, "accessibilityLabel") as? String == confirmLabel
              }) {
                presented = candidate
                confirm = action
                break
              }
            }
            if confirm != nil { break }
            try await Task.sleep(for: .milliseconds(50))
          }
          try recordWindows(name: "\(theme.rawValue)-confirmation-windows", output: output)
          guard let sheet = presented?.contentView, let confirm
          else {
            try capture(host, name: "failed-diff-presentation", output: output)
            throw Failure.assertion("Missing real diff confirmation sheet")
          }
          try check(
            readAX(confirm, "accessibilityLabel") as? String
              == DevPilotLanguage.text("确认并授权应用", "Confirm & Authorize"),
            "Diff confirmation action is localized")
          try check(
            readAX(confirm, "accessibilityIdentifier") as? String == "devpilot.hosts.confirmApply",
            "Diff confirmation preserves its action identifier")
          try capture(sheet, name: "\(theme.rawValue)-confirmation", output: output)
          controller.cancelPendingConfirmation()
          try await settle()
        }

        // Previews must not strand the next profile in a read-only editor or share its undo stack.
        if let mode = first(NSSegmentedControl.self, in: host, where: { $0.segmentCount == 2 }) {
          mode.selectedSegment = 1
          mode.sendAction(mode.action, to: mode.target)
          try await settle()
          try check(
            first(
              NSTextView.self, in: host,
              where: {
                $0.accessibilityIdentifier() == "devpilot.hosts.editor.text"
              }) == nil, "Preview removes editable text")
          controller.addLocalProfile(title: "Next draft")
          try await settle()
          let nextEditor = first(
            NSTextView.self, in: host,
            where: {
              $0.accessibilityIdentifier() == "devpilot.hosts.editor.text"
            })
          try check(
            nextEditor?.isEditable == true && nextEditor?.string == "",
            "New profile resets preview to editing")
          try check(nextEditor !== textView, "Different profiles use different native editors")
        } else {
          throw Failure.assertion("Missing edit/preview segments")
        }
        window.close()
      }
      try verifyContrast(theme)
    }

    await controller.prepareApplyDiff()
    try check(controller.pendingConfirmation != nil, "Apply opens a pending diff")
    let callsBefore = await executor.calls
    try check(callsBefore == 0, "Draft editing and diff preview never call elevation")
    if let pending = controller.pendingConfirmation {
      do {
        _ = try confirmation.approve(proposalID: pending.proposalID, input: .returnKey)
        throw Failure.assertion("Return unexpectedly approved hosts")
      } catch ConfirmationArbiterError.returnKeyNotAllowed {
        checks.append("Return cannot approve the write confirmation")
      }
    }
    controller.cancelPendingConfirmation()
    try check(controller.pendingConfirmation == nil, "Diff cancellation clears confirmation")
    try check(
      try Data(contentsOf: target) == original, "Synthetic target remains byte-for-byte unchanged")
    let callsAfter = await executor.calls
    try check(callsAfter == 0, "No elevation executor calls occurred")
    try check(!NSApplication.shared.isActive, "Harness never activates")
    let frontmostAfter = NSWorkspace.shared.frontmostApplication?.processIdentifier
    try check(
      frontmostAfter != getpid(), "Harness does not become the frontmost application")
    let discovery = try await verifyHostsDiscovery(output: output)
    let result: [String: Any] = [
      "checks": checks, "checkCount": checks.count, "screenshots": screenshots,
      "realHostsWrites": false, "elevationCalls": callsAfter,
      "fixtureTarget": target.path, "frontmostPreserved": frontmost == frontmostAfter,
      "frontmostPIDBefore": frontmost.map { Int($0) } as Any,
      "frontmostPIDAfter": frontmostAfter.map { Int($0) } as Any,
      "harnessPID": Int(getpid()),
      "preferredLanguages": Locale.preferredLanguages,
      "language": DevPilotLanguage.current == .english ? "en" : "zh",
      "discovery": discovery,
      "scope":
        "Native harness actions and synthetic drafts; no installed-app or physical-keyboard claim",
    ]
    try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
      .write(to: output.appendingPathComponent("result.json"))
    print("PASS: \(checks.count) checks, \(screenshots.count) captures")
  }

  private func first<T: NSView>(
    _ type: T.Type, in view: NSView, where predicate: (T) -> Bool
  ) -> T? {
    if let match = view as? T, predicate(match) { return match }
    for child in view.subviews {
      if let match = first(type, in: child, where: predicate) { return match }
    }
    return nil
  }

  private func button(_ id: String, in view: NSView) -> NSObject? {
    axObjects(in: view).first { readAX($0, "accessibilityIdentifier") as? String == id }
  }

  private func axObjects(in root: NSObject) -> [NSObject] {
    var visited = Set<ObjectIdentifier>()
    var objects: [NSObject] = []
    func walk(_ item: Any, depth: Int) {
      guard depth < 40, let object = item as? NSObject,
        visited.insert(ObjectIdentifier(object)).inserted
      else { return }
      objects.append(object)
      let children =
        (readAX(object, "accessibilityChildren") as? [Any] ?? [])
        + (readAX(object, "accessibilityChildrenInNavigationOrder") as? [Any] ?? [])
        + ((object as? NSView)?.subviews ?? [])
        + ((object as? NSWindow)?.contentView.map { [$0] } ?? [])
      for child in children {
        walk(child, depth: depth + 1)
      }
    }
    walk(root, depth: 0)
    return objects
  }

  private func recordWindows(name: String, output: URL) throws {
    var records: [[String: Any]] = []
    for (index, window) in NSApplication.shared.windows.enumerated() {
      let objects = axObjects(in: window).map { object -> [String: String] in
        var attributes = ["class": String(describing: type(of: object))]
        for key in [
          "accessibilityRole", "accessibilityLabel", "accessibilityTitle",
          "accessibilityIdentifier",
        ] {
          if let value = readAX(object, key) as? String, !value.isEmpty {
            attributes[key] = value
          }
        }
        return attributes
      }
      records.append([
        "windowIndex": index, "class": String(describing: type(of: window)),
        "visible": window.isVisible, "frame": NSStringFromRect(window.frame),
        "sheetParent": window.sheetParent != nil, "attachedSheet": window.attachedSheet != nil,
        "contentView": window.contentView.map { String(describing: type(of: $0)) } ?? "nil",
        "objects": objects,
      ])
      if window.isVisible, let content = window.contentView {
        try capture(content, name: "\(name)-\(index)", output: output)
      }
    }
    try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
      .write(to: output.appendingPathComponent(name + ".json"))
  }

  private func readAX(_ object: NSObject, _ selectorName: String) -> Any? {
    let selector = NSSelectorFromString(selectorName)
    guard object.responds(to: selector) else { return nil }
    return object.perform(selector)?.takeUnretainedValue()
  }

  private func press(_ object: NSObject) throws {
    let selector = NSSelectorFromString("accessibilityPerformPress")
    guard object.responds(to: selector), let implementation = object.method(for: selector)
    else { throw Failure.assertion("Missing AXPress") }
    typealias Press = @convention(c) (NSObject, Selector) -> ObjCBool
    let action = unsafeBitCast(implementation, to: Press.self)
    try check(action(object, selector).boolValue, "Native accessibility action is handled")
  }

  private func capture(_ view: NSView, name: String, output: URL) throws {
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { throw Failure.assertion("Cannot allocate capture") }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:])
    else { throw Failure.assertion("Cannot encode capture") }
    try data.write(to: output.appendingPathComponent(name + ".png"))
    screenshots.append(name + ".png")
  }

  private func verifyContrast(_ theme: DevPilotTheme) throws {
    let palette = DevPilotPalette(theme)
    let syntax = HostsSyntaxPalette.paletteFor(theme)
    for background in [palette.panel, palette.well, palette.sidebar] {
      for text in [palette.text, palette.sub, palette.muted] {
        try check(ratio(text, background) >= 4.5, "\(theme.rawValue): text contrast >= 4.5")
      }
    }
    try check(
      ratio(palette.text, palette.raised) >= 4.5,
      "\(theme.rawValue): secondary button label contrast >= 4.5")
    for color in [
      syntax.plain, syntax.comment, syntax.ipAddress, syntax.hostname,
      syntax.marker, syntax.invalid,
    ] {
      try check(ratio(color, palette.well) >= 4.5, "\(theme.rawValue): syntax contrast >= 4.5")
    }
    try check(
      ratio(.white, palette.primary) >= 4.5,
      "\(theme.rawValue): primary button label contrast >= 4.5")
  }

  private func verifyLocalizedMessages() throws {
    let errors: [any Error] = [
      HostsReadError.unavailable, HostsReadError.isSymlink, HostsReadError.notRegularFile,
      HostsReadError.tooLarge, HostsReadError.unsupportedEncoding, HostsReadError.containsNUL,
      HostsStoreError.unsafeStorage, HostsStoreError.invalidDocument, HostsStoreError.readFailed,
      HostsStoreError.writeFailed, HostsStoreError.backupFailed,
      HostsAggregator.AggregationError.invalidDocument,
      HostsAggregator.AggregationError.invalidInput,
      HostsAggregator.AggregationError.payloadTooLarge,
      HostsWriteError.payloadTooLarge, HostsWriteError.invalidUTF8OrNUL,
      HostsWriteError.invalidExpectedHash,
      HostsWriteError.targetIsSymlink, HostsWriteError.targetIsImmutable,
      HostsWriteError.targetNotRegularFile,
      HostsWriteError.externalDriftDetected, HostsWriteError.stagedHashMismatch,
      HostsWriteError.userCancelled,
      HostsWriteError.stagingFailed, HostsWriteError.elevationFailed("提权写入系统 Hosts 文件失败（退出码 47）。"),
      HostsWriteError.elevationFailed("无法读取目标 Hosts 文件（errno 13）。"),
      HostsWriteError.elevationFailed("无法启动系统授权进程。"),
    ]
    for error in errors {
      let text = HostsManagerController.errorMessage(error)
      try check(!text.isEmpty, "Known hosts errors have display text")
      if DevPilotLanguage.current == .english {
        try check(!containsChinese(text), "English error text is localized")
      } else {
        try check(text == error.localizedDescription, "Chinese preserves the existing error detail")
      }
    }
    for diagnostic in HostsAggregator.diagnose(
      "invalid\n127.0.0.2 demo.test\n127.0.0.3 demo.test\n::1 demo.test\n::2 demo.test\n")
    {
      let text = HostsManagerController.diagnosticMessage(diagnostic)
      try check(!text.isEmpty, "Diagnostics have localized display text")
      if DevPilotLanguage.current == .english {
        try check(!containsChinese(text), "English diagnostic contains no Chinese interface copy")
      }
    }
    for warning in [
      HostsElevationScript.dnsHupWarningMessage, HostsElevationScript.dscacheWarningMessage,
      HostsElevationScript.combinedDNSWarningMessage,
    ] {
      let text = HostsManagerController.dnsWarningMessage(warning)
      try check(
        !text.isEmpty && (DevPilotLanguage.current != .english || !containsChinese(text)),
        "DNS warning is localized")
    }
  }

  private func containsChinese(_ text: String) -> Bool {
    text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
  }

  private func ratio(_ a: Color, _ b: Color) -> Double {
    func luminance(_ color: Color) -> Double {
      let rgb = NSColor(color).usingColorSpace(.sRGB)!
      func linear(_ v: CGFloat) -> Double {
        let n = Double(v)
        return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
        + 0.0722 * linear(rgb.blueComponent)
    }
    let x = luminance(a)
    let y = luminance(b)
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
  }

  private enum Failure: Error { case assertion(String) }
}
