import AppKit
import Carbon.HIToolbox
import DevPilotCore
import SwiftUI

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
    case .clipboardSearch: return "剪贴板 / 快捷"
    case .service: return "服务"
    case .port: return "端口"
    case .tool: return "工具"
    case .bot: return "Bot"
    case .fileSearch: return "文件"
    case .workflow: return "工作流"
    }
  }

  var icon: String {
    switch self {
    case .clipboardSearch: return "magnifyingglass"
    case .service: return "server.rack"
    case .port: return "network"
    case .tool: return "wrench.and.screwdriver"
    case .bot: return "sparkles"
    case .fileSearch: return "doc.text.magnifyingglass"
    case .workflow: return "flowchart"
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
    featureFlags: PanelFeatureFlags = PanelFeatureFlags(), hasMarkedText: Bool = false,
    clipboardSearchLocked: Bool = false
  ) -> QuickCommandRoute {
    let routed = PanelRouter.route(
      input: submittedText, currentMode: panelMode(for: currentMode), featureFlags: featureFlags,
      hasMarkedText: hasMarkedText, clipboardSearchLocked: clipboardSearchLocked)
    return appRoute(for: routed)
  }

  /// Compatibility entry point for isolated harnesses and callers that used the original
  /// single approval bit. Production code passes independent feature flags.
  static func route(
    submittedText: String, currentMode: QuickCommandMode = .clipboardSearch,
    extensionsApproved: Bool, hasMarkedText: Bool = false, clipboardSearchLocked: Bool = false
  ) -> QuickCommandRoute {
    route(
      submittedText: submittedText, currentMode: currentMode,
      featureFlags: PanelFeatureFlags(
        fileSearchEnabled: extensionsApproved, workflowEnabled: extensionsApproved),
      hasMarkedText: hasMarkedText, clipboardSearchLocked: clipboardSearchLocked)
  }

  static func routeDefault(_ submittedText: String) -> QuickCommandRoute {
    route(submittedText: submittedText)
  }

  private static func panelMode(for mode: QuickCommandMode) -> PanelMode {
    switch mode {
    case .clipboardSearch: .clipboard
    case .service: .service
    case .port: .port
    case .tool: .tool
    case .bot: .bot
    case .fileSearch: .fileSearch
    case .workflow: .workflow
    }
  }

  private static func appRoute(for result: PanelRoutingResult) -> QuickCommandRoute {
    switch result.mode {
    case .clipboard: QuickCommandRoute(mode: .clipboardSearch, remainder: result.text)
    case .service: QuickCommandRoute(mode: .service(result.text), remainder: result.text)
    case .port: QuickCommandRoute(mode: .port(result.text), remainder: result.text)
    case .tool: QuickCommandRoute(mode: .tool(result.text), remainder: result.text)
    case .bot: QuickCommandRoute(mode: .bot(result.text), remainder: result.text)
    case .fileSearch: QuickCommandRoute(mode: .fileSearch, remainder: result.text)
    case .workflow: QuickCommandRoute(mode: .workflow, remainder: result.text)
    }
  }
}

/// Decoupled SwiftUI view-model for the upgraded Spotlight/Alfred-style Quick Command HUD.
/// Lives inside `QuickCommandPanel.swift` so isolated harnesses compile with zero extra files.
@MainActor
final class QuickCommandHUDState: ObservableObject {
  @Published var candidates: [CommandCandidateItem] = []
  @Published var selectedIndex: Int = 0
  @Published var statusBanner: String?
  @Published var streamTitle: String?
  @Published var streamOutput: String = ""
  @Published var isStreaming: Bool = false
  @Published var streamError: String?
  @Published var clipboardLocked: Bool = false
  @Published var clipboardShortcutIndex: Int?

  var onSelectRow: (@MainActor (Int) -> Void)?
  var onActivateRow: (@MainActor (Int) -> Void)?
  var onStopStream: (@MainActor () -> Void)?
  var onCopyStream: (@MainActor (String) -> Void)?
  var onClearStream: (@MainActor () -> Void)?

  func copyStreamOutput() {
    guard !streamOutput.isEmpty else { return }
    onCopyStream?(streamOutput)
  }
}

@MainActor
final class QuickCommandPanelController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
  var onSearch: @MainActor (String) -> Void = { _ in }
  var onTargetSubmit: @MainActor (QuickCommandRoute) -> Void = { _ in }
  var onLiveQueryChange: @MainActor (QuickCommandMode, String, Bool) -> Void = { _, _, _ in }
  /// Returns an optional command text to insert into the editor (for catalog rows) or `nil`.
  var onExecutePrimary: (@MainActor (Int, QuickCommandMode, String) -> String?)?
  var onExecuteSecondary: (@MainActor (Int) -> Void)?
  var onCopySelected: (@MainActor (Int) -> Void)?
  var onCancelStream: (@MainActor () -> Void)?

  let hudState = QuickCommandHUDState()

  private(set) var mode: QuickCommandMode = .clipboardSearch
  private(set) var featureFlags: PanelFeatureFlags
  var onClose: (@MainActor () -> Void)?
  var isChoosingDirectory: @MainActor () -> Bool = { false }
  private var clipboardSearchLocked = false
  private weak var editor: NSTextView?
  private weak var placeholderLabel: NSTextField?
  private weak var modeButton: NSButton?
  private var previousFocus: PanelFocusTarget?

  private var route: QuickCommandRoute {
    QuickCommandRouter.route(
      submittedText: editor?.string ?? "", currentMode: mode,
      featureFlags: featureFlags, hasMarkedText: editor?.hasMarkedText() ?? false,
      clipboardSearchLocked: clipboardSearchLocked
    )
  }

  func updateFeatureFlags(_ flags: PanelFeatureFlags) {
    featureFlags = flags
    if (mode == .fileSearch && !flags.fileSearchEnabled)
      || (mode == .workflow && !flags.workflowEnabled)
    {
      close()
    }
  }

  init(extensionsApproved: Bool = false) {
    featureFlags = PanelFeatureFlags(
      fileSearchEnabled: extensionsApproved, workflowEnabled: extensionsApproved)
    super.init(window: nil)
    hudState.onSelectRow = { [weak self] idx in
      self?.hudState.selectedIndex = idx
    }
    hudState.onActivateRow = { [weak self] idx in
      self?.activateCandidate(at: idx)
    }
    hudState.onStopStream = { [weak self] in
      self?.onCancelStream?()
    }
  }

  required init?(coder: NSCoder) { nil }

  var isPanelVisible: Bool { window?.isVisible == true }

  func show(returningTo target: PanelFocusTarget? = nil) {
    presentPanel(returningTo: target)
    notifyLiveQuery()
  }

  func toggleFileSearch(returningTo target: PanelFocusTarget? = nil) {
    guard featureFlags.fileSearchEnabled, !isChoosingDirectory(), editor?.hasMarkedText() != true
    else { return }
    if isPanelVisible, mode == .fileSearch {
      dismissReturningFocus()
      return
    }
    if isPanelVisible { onClose?() }
    presentPanel(returningTo: target)
    applyInputText("/find ")
  }

  private func presentPanel(returningTo target: PanelFocusTarget?) {
    if window == nil { previousFocus = target ?? PanelFocusTarget() }
    if let window {
      orderFront(window)
      return
    }
    let panel = makePanel()
    window = panel
    positionPanel(panel)
    orderFront(panel)
  }

  func closeForPanelSwitch() -> PanelFocusTarget? {
    guard let panel = window else { return nil }
    let target = PanelFocusTarget.canRestore(from: panel) ? previousFocus : nil
    close()
    return target
  }

  func dismissReturningFocus() {
    closeForPanelSwitch()?.restore()
  }

  override func close() {
    guard let panel = window else { return }
    panel.delegate = nil
    onClose?()
    previousFocus = nil
    panel.orderOut(nil)
    window = nil
    editor = nil
    placeholderLabel = nil
    modeButton = nil
    mode = .clipboardSearch
    clipboardSearchLocked = false
    hudState.clipboardLocked = false
    hudState.statusBanner = nil
  }

  func forceClipboardSearch() {
    mode = .clipboardSearch
    clipboardSearchLocked = true
    hudState.clipboardLocked = true
    updateModeButton()
    notifyLiveQuery()
  }

  func showRouteMessage(_ message: String) {
    hudState.statusBanner = message
  }

  func applyInputText(_ text: String) {
    guard let editor else { return }
    mode = .clipboardSearch
    clipboardSearchLocked = false
    hudState.clipboardLocked = false
    editor.string = text
    let routed = QuickCommandRouter.route(
      submittedText: text, currentMode: mode, featureFlags: featureFlags,
      clipboardSearchLocked: clipboardSearchLocked)
    if routed.mode != .clipboardSearch {
      mode = routed.mode
      editor.string = routed.remainder
    }
    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    updateModeButton()
    notifyLiveQuery()
    window?.makeFirstResponder(editor)
  }

  func windowDidResignKey(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, panel === window,
      !isChoosingDirectory()
    else { return }
    // The user already chose the next window. Do not steal focus on dismissal.
    close()
  }

  func textDidChange(_ notification: Notification) {
    guard let editor, notification.object as? NSTextView === editor else { return }
    guard !editor.hasMarkedText() else { return }
    if mode == .clipboardSearch {
      let routed = QuickCommandRouter.route(
        submittedText: editor.string, currentMode: mode, featureFlags: featureFlags,
        clipboardSearchLocked: clipboardSearchLocked)
      if routed.mode != .clipboardSearch {
        mode = routed.mode
        clipboardSearchLocked = false
        hudState.clipboardLocked = false
        editor.string = routed.remainder
        updateModeButton()
      }
    }
    notifyLiveQuery()
  }

  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard !textView.hasMarkedText() else { return false }
    if selector == #selector(NSResponder.insertNewline(_:)) {
      submit()
      return true
    }
    if selector == #selector(NSResponder.moveUp(_:)) {
      moveSelection(delta: -1)
      return true
    }
    if selector == #selector(NSResponder.moveDown(_:)) {
      moveSelection(delta: 1)
      return true
    }
    if selector == #selector(NSResponder.deleteBackward(_:)), textView.string.isEmpty,
      mode.isTargetMode
    {
      mode = .clipboardSearch
      clipboardSearchLocked = false
      hudState.clipboardLocked = false
      updateModeButton()
      notifyLiveQuery()
      return true
    }
    return false
  }

  private func moveSelection(delta: Int) {
    guard !hudState.candidates.isEmpty else {
      hudState.selectedIndex = 0
      return
    }
    let count = hudState.candidates.count
    hudState.selectedIndex = (hudState.selectedIndex + delta + count) % count
  }

  private func notifyLiveQuery() {
    let current = editor?.string ?? ""
    placeholderLabel?.stringValue =
      mode == .fileSearch
      ? "输入文件名，或用 / 浏览已添加的目录" : "搜索剪贴板、/find 文件、b64、pwd、tr 翻译、= 计算、@bot…"
    placeholderLabel?.isHidden = !current.isEmpty
    onLiveQueryChange(mode, current, clipboardSearchLocked)
  }

  private func positionPanel(_ panel: NSPanel) {
    let screen = NSScreen.main ?? NSScreen.screens.first
    guard let frame = screen?.visibleFrame else {
      panel.center()
      return
    }
    let x = frame.midX - panel.frame.width * 0.5
    let y = frame.maxY - panel.frame.height - max(80, frame.height * 0.14)
    panel.setFrameOrigin(NSPoint(x: x.rounded(), y: max(frame.minY + 40, y.rounded())))
  }

  private func makePanel() -> NSPanel {
    let panel = QuickCommandPanelWindow(
      contentRect: NSRect(x: 0, y: 0, width: 680, height: 472),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    panel.title = "DevPilot"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isMovableByWindowBackground = true
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.quickCommand")
    panel.level = .floating
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.delegate = self

    let visual = NSVisualEffectView()
    visual.material = .hudWindow
    visual.blendingMode = .behindWindow
    visual.state = .active
    visual.wantsLayer = true
    visual.layer?.cornerRadius = 14
    visual.layer?.masksToBounds = true
    visual.layer?.borderWidth = 1
    visual.layer?.borderColor = NSColor.separatorColor.cgColor

    let modeButton = NSButton(
      title: mode.title, target: self, action: #selector(toggleClipboardMode))
    modeButton.bezelStyle = .recessed
    modeButton.controlSize = .small
    modeButton.font = .systemFont(ofSize: 12, weight: .medium)
    modeButton.translatesAutoresizingMaskIntoConstraints = false
    modeButton.setAccessibilityIdentifier("devpilot.quickCommand.mode")
    self.modeButton = modeButton

    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 30))
    editor.isRichText = false
    editor.drawsBackground = false
    editor.font = .systemFont(ofSize: 16, weight: .regular)
    editor.textColor = .labelColor
    editor.insertionPointColor = .controlAccentColor
    editor.delegate = self
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isVerticallyResizable = false
    editor.isHorizontallyResizable = true
    editor.minSize = NSSize(width: 200, height: 30)
    editor.maxSize = NSSize(width: 10_000, height: 30)
    editor.textContainer?.widthTracksTextView = false
    editor.textContainer?.containerSize = NSSize(width: 10_000, height: 30)
    editor.textContainerInset = NSSize(width: 2, height: 5)
    editor.setAccessibilityLabel("命令或剪贴板搜索")
    editor.setAccessibilityIdentifier("devpilot.quickCommand.input")
    self.editor = editor

    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = false
    scroll.hasHorizontalScroller = false
    scroll.automaticallyAdjustsContentInsets = false
    scroll.contentInsets = NSEdgeInsetsZero
    scroll.documentView = editor
    scroll.translatesAutoresizingMaskIntoConstraints = false

    let placeholder = NSTextField(labelWithString: "")
    placeholder.font = .systemFont(ofSize: 15, weight: .regular)
    placeholder.textColor = .placeholderTextColor
    placeholder.lineBreakMode = .byTruncatingTail
    placeholder.translatesAutoresizingMaskIntoConstraints = false
    self.placeholderLabel = placeholder

    let escHint = NSTextField(labelWithString: "⌃Tab 剪贴板 · Esc")
    escHint.font = .systemFont(ofSize: 11)
    escHint.textColor = .tertiaryLabelColor
    escHint.translatesAutoresizingMaskIntoConstraints = false

    let divider = NSBox()
    divider.boxType = .separator
    divider.translatesAutoresizingMaskIntoConstraints = false

    let bodyHost = NSHostingView(rootView: QuickCommandHUDContentView(state: hudState))
    bodyHost.translatesAutoresizingMaskIntoConstraints = false

    visual.addSubview(modeButton)
    visual.addSubview(placeholder)
    visual.addSubview(scroll)
    visual.addSubview(escHint)
    visual.addSubview(divider)
    visual.addSubview(bodyHost)

    NSLayoutConstraint.activate([
      modeButton.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
      modeButton.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
      scroll.topAnchor.constraint(equalTo: visual.topAnchor, constant: 12),
      scroll.leadingAnchor.constraint(equalTo: modeButton.trailingAnchor, constant: 10),
      scroll.trailingAnchor.constraint(equalTo: escHint.leadingAnchor, constant: -8),
      scroll.heightAnchor.constraint(equalToConstant: 30),
      placeholder.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 6),
      placeholder.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor),
      placeholder.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
      escHint.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),
      escHint.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
      divider.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
      divider.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
      divider.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
      bodyHost.topAnchor.constraint(equalTo: divider.bottomAnchor),
      bodyHost.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
      bodyHost.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
      bodyHost.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
    ])

    panel.contentView = visual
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
    editor?.string = ""
    forceClipboardSearch()
    window?.makeFirstResponder(editor)
  }

  private func activateCandidate(at index: Int) {
    guard let editor else { return }
    if mode == .clipboardSearch, hudState.candidates.indices.contains(index),
      hudState.candidates[index].id == "clip.search"
    {
      submit()
      return
    }
    if let onExecutePrimary {
      if let insert = onExecutePrimary(index, mode, editor.string) {
        applyInputText(insert)
        return
      }
      return
    }
    submit()
  }

  private func submit() {
    guard let editor else { return }
    let currentText = editor.string
    let routed = QuickCommandRouter.route(
      submittedText: currentText, currentMode: mode, featureFlags: featureFlags,
      hasMarkedText: editor.hasMarkedText(), clipboardSearchLocked: clipboardSearchLocked)

    if routed.mode == .clipboardSearch, !clipboardSearchLocked,
      let onExecutePrimary,
      hudState.candidates.indices.contains(hudState.selectedIndex),
      hudState.candidates[hudState.selectedIndex].id != "clip.search"
    {
      if let insert = onExecutePrimary(hudState.selectedIndex, .clipboardSearch, currentText) {
        applyInputText(insert)
      }
      return
    }

    switch routed.mode {
    case .clipboardSearch:
      onSearch(routed.remainder)
      close()
    default:
      if let onExecutePrimary {
        if let insert = onExecutePrimary(hudState.selectedIndex, routed.mode, routed.remainder) {
          applyInputText(insert)
        }
      } else {
        onTargetSubmit(routed)
      }
    }
  }

  func cancelByEscape() {
    if hudState.isStreaming {
      onCancelStream?()
      return
    }
    dismissReturningFocus()
  }

  private func updateModeButton() {
    modeButton?.title = clipboardSearchLocked ? "纯剪贴板" : mode.title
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
    if modifiers == .command, event.keyCode == UInt16(kVK_Return) {
      onExecuteSecondary?(hudState.selectedIndex)
      return true
    }
    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
      editor?.selectedRange().length == 0
    {
      onCopySelected?(hudState.selectedIndex)
      return true
    }
    if modifiers == .command, let chars = event.charactersIgnoringModifiers,
      let digit = Int(chars), (1...9).contains(digit)
    {
      let idx = digit - 1
      if hudState.candidates.indices.contains(idx) {
        hudState.selectedIndex = idx
        activateCandidate(at: idx)
        return true
      }
    }
    if modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) {
      cancelByEscape()
      return true
    }
    return false
  }
}

private struct QuickCommandHUDContentView: View {
  @ObservedObject var state: QuickCommandHUDState

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let banner = state.statusBanner, !banner.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
          Text(verbatim: banner).font(.caption).lineLimit(1)
          Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.green.opacity(0.10))
      }

      if state.streamTitle != nil || !state.streamOutput.isEmpty || state.streamError != nil {
        streamDrawer
        Divider()
      }

      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(Array(state.candidates.enumerated()), id: \.element.id) { idx, item in
              candidateRow(item, index: idx, isSelected: idx == state.selectedIndex)
                .id(item.id)
                .onTapGesture {
                  state.onSelectRow?(idx)
                  state.onActivateRow?(idx)
                }
            }
          }
          .padding(.horizontal, 8).padding(.vertical, 8)
        }
        .onChange(of: state.selectedIndex) { _, next in
          if state.candidates.indices.contains(next) {
            proxy.scrollTo(state.candidates[next].id, anchor: .center)
          }
        }
      }

      Divider()
      HStack(spacing: 12) {
        Text("↑↓ 选择")
        Text("↩ 复制 / 执行")
        Text("⌘↩ 次级动作")
        Text("⌘C 复制")
        Spacer()
        Text("支持 /find · /wf · b64 · pwd · tr · = · @bot")
          .lineLimit(1)
      }
      .font(.system(size: 10.5))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 14).padding(.vertical, 7)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var streamDrawer: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        if state.isStreaming {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: state.streamError == nil ? "sparkles" : "exclamationmark.triangle.fill")
            .foregroundStyle(state.streamError == nil ? Color.accentColor : Color.orange)
        }
        Text(verbatim: state.streamTitle ?? "输出")
          .font(.system(size: 12, weight: .semibold))
        Spacer()
        if state.isStreaming {
          Button("停止") { state.onStopStream?() }.font(.caption)
        } else {
          if !state.streamOutput.isEmpty {
            Button("复制") { state.copyStreamOutput() }.font(.caption)
          }
          Button("收起") { state.onClearStream?() }.font(.caption)
        }
      }
      if let err = state.streamError {
        Text(verbatim: err)
          .font(.caption).foregroundStyle(.orange)
      }
      if !state.streamOutput.isEmpty {
        ScrollView {
          Text(verbatim: state.streamOutput)
            .font(.system(size: 12.5, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 140)
      }
    }
    .padding(.horizontal, 14).padding(.vertical, 10)
    .background(.quaternary.opacity(0.28))
  }

  private func candidateRow(_ item: CommandCandidateItem, index: Int, isSelected: Bool) -> some View
  {
    HStack(spacing: 10) {
      ZStack {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12))
          .frame(width: 28, height: 28)
        Image(systemName: item.icon)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: item.title)
          .font(.system(size: 13, weight: .medium))
          .lineLimit(1)
        Text(verbatim: item.subtitle)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      Spacer(minLength: 8)
      if let badge = item.badge {
        Text(verbatim: badge)
          .font(.system(size: 10, weight: .medium))
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(
            (item.isSecretTransient ? Color.orange : Color.accentColor).opacity(0.15),
            in: Capsule()
          )
          .foregroundStyle(item.isSecretTransient ? Color.orange : Color.accentColor)
      }
      if index < 9, index != state.clipboardShortcutIndex {
        Text("⌘\(index + 1)")
          .font(.system(size: 10, design: .monospaced))
          .foregroundStyle(.tertiary)
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
    )
    .contentShape(Rectangle())
  }
}

private final class QuickCommandPanelWindow: NSPanel {
  var handleKey: ((NSEvent) -> Bool)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func sendEvent(_ event: NSEvent) {
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }
}
