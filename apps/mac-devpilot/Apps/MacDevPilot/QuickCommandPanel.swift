import AppKit
import Carbon.HIToolbox

enum QuickCommandMode: Equatable, Sendable {
  case clipboardSearch
  case service(String)
  case port(String)
  case tool(String)
  case bot(String)
  case fileSearch
  case workflow

  var title: String {
    switch self {
    case .clipboardSearch: return "剪贴板"
    case .service: return "服务"
    case .port: return "端口"
    case .tool: return "工具"
    case .bot: return "Bot"
    case .fileSearch: return "文件"
    case .workflow: return "工作流"
    }
  }

  var isTargetMode: Bool {
    switch self {
    case .clipboardSearch: return false
    case .service, .port, .tool, .bot, .fileSearch, .workflow: return true
    }
  }
}

struct QuickCommandRoute: Equatable, Sendable {
  let mode: QuickCommandMode
  let remainder: String
}

enum QuickCommandRouter {
  static func route(
    submittedText: String, currentMode: QuickCommandMode = .clipboardSearch,
    extensionsApproved: Bool = false, hasMarkedText: Bool = false,
    clipboardSearchLocked: Bool = false
  ) -> QuickCommandRoute {
    guard !currentMode.isTargetMode else {
      return QuickCommandRoute(mode: currentMode, remainder: submittedText)
    }
    guard !hasMarkedText, !clipboardSearchLocked else {
      return QuickCommandRoute(mode: currentMode, remainder: submittedText)
    }
    guard extensionsApproved else {
      return routeDefault(submittedText)
    }
    if submittedText.hasPrefix("/find ") {
      return QuickCommandRoute(mode: .fileSearch, remainder: String(submittedText.dropFirst(6)))
    }
    if submittedText.hasPrefix("/wf ") {
      return QuickCommandRoute(mode: .workflow, remainder: String(submittedText.dropFirst(4)))
    }
    return routeDefault(submittedText)
  }

  static func routeDefault(_ submittedText: String) -> QuickCommandRoute {
    if submittedText.hasPrefix("/svc ") {
      let remainder = String(submittedText.dropFirst(5))
      return QuickCommandRoute(mode: .service(remainder), remainder: remainder)
    }
    if submittedText.hasPrefix("/port ") {
      let remainder = String(submittedText.dropFirst(6))
      return QuickCommandRoute(mode: .port(remainder), remainder: remainder)
    }
    if submittedText.hasPrefix("/tool ") {
      let remainder = String(submittedText.dropFirst(6))
      return QuickCommandRoute(mode: .tool(remainder), remainder: remainder)
    }
    if submittedText.hasPrefix("@bot ") {
      let remainder = String(submittedText.dropFirst(5))
      return QuickCommandRoute(mode: .bot(remainder), remainder: remainder)
    }
    return QuickCommandRoute(mode: .clipboardSearch, remainder: submittedText)
  }
}

@MainActor
final class QuickCommandPanelController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
  var onSearch: @MainActor (String) -> Void = { _ in }
  var onTargetSubmit: @MainActor (QuickCommandRoute) -> Void = { _ in }

  private(set) var mode: QuickCommandMode = .clipboardSearch
  private let extensionsApproved: Bool
  private var clipboardSearchLocked = false
  private weak var editor: NSTextView?
  private weak var modeButton: NSButton?
  private var route: QuickCommandRoute {
    QuickCommandRouter.route(
      submittedText: editor?.string ?? "", currentMode: mode,
      extensionsApproved: extensionsApproved, hasMarkedText: editor?.hasMarkedText() ?? false,
      clipboardSearchLocked: clipboardSearchLocked
    )
  }

  init(extensionsApproved: Bool = false) {
    self.extensionsApproved = extensionsApproved
    super.init(window: nil)
  }

  required init?(coder: NSCoder) { nil }

  func show() {
    if let window {
      orderFront(window)
      return
    }
    let panel = makePanel()
    window = panel
    panel.center()
    orderFront(panel)
  }

  override func close() {
    window?.orderOut(nil)
    window = nil
    editor = nil
    modeButton = nil
    mode = .clipboardSearch
    clipboardSearchLocked = false
  }

  func forceClipboardSearch() {
    mode = .clipboardSearch
    clipboardSearchLocked = true
    updateModeButton()
  }

  func windowDidResignKey(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, panel === window else { return }
    // Losing focus only hides the shell. It never releases a confirmation or cancels work.
    panel.orderOut(nil)
  }

  func textDidChange(_ notification: Notification) {
    guard let editor, notification.object as? NSTextView === editor else { return }
    guard mode == .clipboardSearch, !editor.hasMarkedText() else { return }
    let routed = QuickCommandRouter.route(
      submittedText: editor.string, currentMode: mode, extensionsApproved: extensionsApproved,
      clipboardSearchLocked: clipboardSearchLocked)
    if routed.mode != .clipboardSearch {
      mode = routed.mode
      clipboardSearchLocked = false
      editor.string = routed.remainder
      updateModeButton()
    }
  }

  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
    guard !textView.hasMarkedText() else { return false }
    submit()
    return true
  }

  private func makePanel() -> NSPanel {
    let panel = QuickCommandPanelWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 190),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "DevPilot"
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.quickCommand")
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = true
    panel.delegate = self

    let modeButton = NSButton(title: "剪贴板", target: self, action: #selector(toggleClipboardMode))
    modeButton.bezelStyle = .rounded
    modeButton.translatesAutoresizingMaskIntoConstraints = false
    modeButton.setAccessibilityIdentifier("devpilot.quickCommand.mode")
    self.modeButton = modeButton

    let editor = NSTextView()
    editor.isRichText = false
    editor.font = .systemFont(ofSize: 15)
    editor.delegate = self
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.setAccessibilityLabel("命令或剪贴板搜索")
    editor.setAccessibilityIdentifier("devpilot.quickCommand.input")
    self.editor = editor

    let scroll = NSScrollView()
    scroll.borderType = .bezelBorder
    scroll.hasVerticalScroller = true
    scroll.documentView = editor
    scroll.translatesAutoresizingMaskIntoConstraints = false

    let hint = NSTextField(labelWithString: "⌃Tab / ⌘K 切回剪贴板搜索")
    hint.textColor = .secondaryLabelColor
    hint.translatesAutoresizingMaskIntoConstraints = false

    let content = NSView()
    content.addSubview(modeButton)
    content.addSubview(scroll)
    content.addSubview(hint)
    NSLayoutConstraint.activate([
      modeButton.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      modeButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      scroll.topAnchor.constraint(equalTo: modeButton.bottomAnchor, constant: 8),
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      scroll.heightAnchor.constraint(equalToConstant: 88),
      hint.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
      hint.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      hint.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
    ])
    panel.contentView = content
    panel.initialFirstResponder = editor
    panel.makeFirstResponder(editor)
    panel.handleKey = { [weak self] event in self?.handleKey(event) ?? false }
    return panel
  }

  private func orderFront(_ panel: NSWindow) {
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(editor)
  }

  @objc private func toggleClipboardMode() {
    forceClipboardSearch()
    editor?.string = ""
    window?.makeFirstResponder(editor)
  }

  private func submit() {
    guard let editor else { return }
    let currentText = editor.string
    let routed = QuickCommandRouter.route(
      submittedText: currentText, currentMode: mode, extensionsApproved: extensionsApproved,
      hasMarkedText: editor.hasMarkedText(), clipboardSearchLocked: clipboardSearchLocked)
    switch routed.mode {
    case .clipboardSearch:
      onSearch(routed.remainder)
      close()
    default:
      onTargetSubmit(routed)
    }
  }

  func cancelByEscape() { close() }

  private func updateModeButton() {
    modeButton?.title = mode.title
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, editor?.hasMarkedText() != true else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    if modifiers == .control, event.keyCode == UInt16(kVK_Tab) {
      forceClipboardSearch()
      return true
    }
    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
      forceClipboardSearch()
      return true
    }
    if modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) {
      cancelByEscape()
      return true
    }
    return false
  }
}

private final class QuickCommandPanelWindow: NSPanel {
  var handleKey: ((NSEvent) -> Bool)?

  override func sendEvent(_ event: NSEvent) {
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }
}
