import AppKit
import Carbon.HIToolbox
import Combine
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
  @Published var historyEntries: [ClipboardEntry] = []
  @Published var modeLabel = QuickCommandMode.clipboardSearch.title
  @Published var isTargetMode = false
  @Published var isInputEmpty = true
  @Published var inputHasSelection = false
  @Published var inputHasMarkedText = false
  @Published var clipboardAction: AlfredCommandCoordinator?
  var onCloseClipboardAction: (() -> Void)?
  var canConfirmClipboardAction: (() -> Bool)?
  var onShowCommands: (() -> Void)?
  var onShowClipboard: (() -> Void)?
  var onOpenShortcuts: (() -> Void)?
  var onSubmit: (() -> Void)?
  let appCache = ClipboardAppMetadataCache()

  var selectionCount: Int { clipboardLocked ? historyEntries.count : candidates.count }

  var selectedCandidate: CommandCandidateItem? {
    guard !clipboardLocked, candidates.indices.contains(selectedIndex) else { return nil }
    return candidates[selectedIndex]
  }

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
  var onOpenHistoryEntry: (@MainActor (String, UUID) -> Void)?
  var onOpenShortcutSettings: (@MainActor () -> Void)?
  var onTargetSubmit: @MainActor (QuickCommandRoute) -> Void = { _ in }
  var onLiveQueryChange: @MainActor (QuickCommandMode, String, Bool) -> Void = { _, _, _ in }
  /// Returns an optional command text to insert into the editor (for catalog rows) or `nil`.
  var onExecutePrimary: (@MainActor (Int, QuickCommandMode, String) -> String?)?
  var onExecuteSecondary: (@MainActor (Int) -> Void)?
  var onCopySelected: (@MainActor (Int) -> Void)?
  var onCancelStream: (@MainActor () -> Void)?
  /// Optional gate preventing capture callbacks from being invoked at all when disabled/recovering.
  var canCaptureBeforePresent: (@MainActor () -> Bool)?
  /// Non-blocking pre-present target capture invoked before `orderFront`.
  var onBeforePresentAsync: (@MainActor () async -> (any Sendable)?)?
  /// Synchronous window-target capture fallback for isolated tests/harnesses.
  var onBeforePresent: (@MainActor () -> (any Sendable)?)?
  var onReleaseCapturedTarget: (@MainActor (any Sendable) -> Void)?
  private(set) var capturedWindowTarget: (any Sendable)?
  private var pendingPresentGeneration: UInt64 = 0
  private var pendingInitialInput: String?
  private var pendingNotifyLiveQuery = false

  let hudState = QuickCommandHUDState()

  private(set) var mode: QuickCommandMode = .clipboardSearch
  private(set) var featureFlags: PanelFeatureFlags
  var onClose: (@MainActor () -> Void)?
  var isChoosingDirectory: @MainActor () -> Bool = { false }
  private var clipboardSearchLocked = false
  private weak var editor: NSTextView?
  private weak var clipboard: ClipboardController?
  private var historyObservation: AnyCancellable?
  private var previousFocus: PanelFocusTarget?
  private var isPresentingPanel = false
  private var shouldRestoreAfterDirectoryPicker = false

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

  init(extensionsApproved: Bool = false, clipboard: ClipboardController? = nil) {
    self.clipboard = clipboard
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
      if let action = self?.hudState.clipboardAction {
        action.clearStreamDrawer()
      } else {
        self?.onCancelStream?()
      }
    }
    hudState.onShowCommands = { [weak self] in self?.showCommandsMode() }
    hudState.onShowClipboard = { [weak self] in
      guard let self, self.editor?.hasMarkedText() != true else { return }
      self.forceClipboardSearch()
      self.window?.makeFirstResponder(self.editor)
    }
    hudState.onSubmit = { [weak self] in self?.submit() }
    hudState.onCloseClipboardAction = { [weak self] in self?.dismissReturningFocus() }
    hudState.canConfirmClipboardAction = { [weak self] in
      (self?.window as? QuickCommandPanelWindow)?.allowsClipboardDraftAction == true
    }
    historyObservation = clipboard?.$entries
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self, self.clipboardSearchLocked else { return }
        self.updateHistoryResults(resetSelection: false)
      }
  }

  required init?(coder: NSCoder) { nil }

  var isPanelVisible: Bool { window?.isVisible == true }

  func show(returningTo target: PanelFocusTarget? = nil) {
    guard hudState.clipboardAction == nil else { return }
    pendingNotifyLiveQuery = true
    presentPanel(returningTo: target)
    if window != nil {
      pendingNotifyLiveQuery = false
      notifyLiveQuery()
    }
  }

  func showClipboardAction(
    _ text: String, isBot: Bool, coordinator: AlfredCommandCoordinator,
    returningTo target: PanelFocusTarget?
  ) {
    let previous = closeForPanelSwitch()
    coordinator.openClipboardDraft(text, isBot: isBot)
    guard coordinator.clipboardDraft != nil else { return }
    hudState.clipboardAction = coordinator
    presentPanel(returningTo: target ?? previous)
  }

  func showWorkflow(_ keyword: String, returningTo target: PanelFocusTarget?) -> Bool {
    guard featureFlags.workflowEnabled, !isChoosingDirectory(),
      editor?.hasMarkedText() != true, hudState.clipboardAction == nil
    else { return false }
    let command = "/wf " + keyword + " "
    pendingInitialInput = command
    presentPanel(returningTo: target)
    if editor != nil {
      pendingInitialInput = nil
      applyInputText(command)
      return mode == .workflow
    }
    return true
  }

  func toggleFileSearch(returningTo target: PanelFocusTarget? = nil) {
    guard featureFlags.fileSearchEnabled, !isChoosingDirectory(),
      editor?.hasMarkedText() != true
        && hudState.clipboardAction == nil
    else { return }
    if isPanelVisible, mode == .fileSearch {
      dismissReturningFocus()
      return
    }
    if isPanelVisible { onClose?() }
    pendingInitialInput = "/find "
    presentPanel(returningTo: target)
    if editor != nil {
      pendingInitialInput = nil
      applyInputText("/find ")
    }
  }

  private func presentPanel(returningTo target: PanelFocusTarget?) {
    if window == nil {
      previousFocus = target ?? PanelFocusTarget()
      let shouldCapture =
        canCaptureBeforePresent?() ?? (onBeforePresentAsync != nil || onBeforePresent != nil)
      if shouldCapture {
        if let stale = capturedWindowTarget {
          capturedWindowTarget = nil
          onReleaseCapturedTarget?(stale)
        }
        if let onBeforePresentAsync {
          pendingPresentGeneration &+= 1
          let gen = pendingPresentGeneration
          let release = onReleaseCapturedTarget
          let expectedFrontPID = previousFocus?.application?.processIdentifier
          Task { @MainActor [weak self] in
            let captured = await onBeforePresentAsync()
            guard let self, self.pendingPresentGeneration == gen else {
              if let captured { release?(captured) }
              return
            }
            // R2-M2: Abort stale async present if the foreground app changed during capture.
            let currentFrontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if let expectedFrontPID, let currentFrontPID, currentFrontPID != expectedFrontPID,
              currentFrontPID != NSRunningApplication.current.processIdentifier
            {
              if let captured { release?(captured) }
              self.pendingInitialInput = nil
              self.pendingNotifyLiveQuery = false
              return
            }
            self.capturedWindowTarget = captured
            self.finishPresentPanel()
          }
          return
        }
        if let onBeforePresent {
          capturedWindowTarget = onBeforePresent()
        }
      }
    }
    finishPresentPanel()
  }

  private func finishPresentPanel() {
    if let window {
      orderFront(window)
      applyPendingPostPresentState()
      return
    }
    let panel = makePanel()
    window = panel
    positionPanel(panel)
    orderFront(panel)
    applyPendingPostPresentState()
  }

  private func applyPendingPostPresentState() {
    if let input = pendingInitialInput {
      pendingInitialInput = nil
      pendingNotifyLiveQuery = false
      applyInputText(input)
    } else if pendingNotifyLiveQuery {
      pendingNotifyLiveQuery = false
      notifyLiveQuery()
    }
  }

  func closeForPanelSwitch() -> PanelFocusTarget? {
    // R2-M2: Always cancel any in-flight async pre-capture even when `window == nil` so a
    // pending QuickCommand cannot open over Clipboard after a panel switch.
    pendingPresentGeneration &+= 1
    pendingInitialInput = nil
    pendingNotifyLiveQuery = false
    guard let panel = window else {
      if let captured = capturedWindowTarget {
        capturedWindowTarget = nil
        onReleaseCapturedTarget?(captured)
      }
      return nil
    }
    let target = PanelFocusTarget.canRestore(from: panel) ? previousFocus : nil
    close()
    return target
  }

  func dismissReturningFocus() {
    dismiss(restoringFocus: true)
  }

  override func close() { dismiss(restoringFocus: false) }

  private func dismiss(restoringFocus: Bool) {
    pendingPresentGeneration &+= 1
    pendingInitialInput = nil
    pendingNotifyLiveQuery = false
    guard let panel = window else {
      if let captured = capturedWindowTarget {
        capturedWindowTarget = nil
        onReleaseCapturedTarget?(captured)
      }
      return
    }
    panel.delegate = nil
    let clipboardAction = hudState.clipboardAction
    if let clipboardAction {
      clipboardAction.closePanel()
    } else {
      onClose?()
    }
    let target = restoringFocus && PanelFocusTarget.canRestore(from: panel) ? previousFocus : nil
    previousFocus = nil
    if let captured = capturedWindowTarget {
      capturedWindowTarget = nil
      onReleaseCapturedTarget?(captured)
    }
    if let target {
      target.dismiss(panel)
    } else {
      panel.orderOut(nil)
    }
    if clipboardAction != nil { panel.contentView = nil }
    window = nil
    editor = nil
    shouldRestoreAfterDirectoryPicker = false
    mode = .clipboardSearch
    clipboardSearchLocked = false
    hudState.clipboardLocked = false
    hudState.historyEntries = []
    hudState.inputHasSelection = false
    hudState.inputHasMarkedText = false
    hudState.statusBanner = nil
    hudState.clipboardAction = nil
  }

  func forceClipboardSearch() {
    guard hudState.clipboardAction == nil else { return }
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
    guard let editor, hudState.clipboardAction == nil else { return }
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
    guard let panel = notification.object as? NSWindow, panel === window else { return }
    if isChoosingDirectory() {
      shouldRestoreAfterDirectoryPicker = true
      return
    }
    guard !isPresentingPanel else { return }
    // The user already chose the next window. Do not steal focus on dismissal.
    close()
  }

  func textViewDidChangeSelection(_ notification: Notification) {
    guard let editor, notification.object as? NSTextView === editor else { return }
    hudState.inputHasSelection = editor.selectedRange().length > 0
    hudState.inputHasMarkedText = editor.hasMarkedText()
  }

  func textDidChange(_ notification: Notification) {
    guard let editor, notification.object as? NSTextView === editor else { return }
    hudState.inputHasMarkedText = editor.hasMarkedText()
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
        editor.setSelectedRange(NSRange(location: routed.remainder.utf16.count, length: 0))
        updateModeButton()
        window?.makeFirstResponder(editor)
      }
    }
    notifyLiveQuery()
  }

  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard !textView.hasMarkedText() else { return false }
    if selector == #selector(NSResponder.insertNewline(_:))
      || selector == #selector(NSResponder.insertLineBreak(_:))
      || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
    {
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
    let count = hudState.selectionCount
    guard count > 0 else {
      hudState.selectedIndex = 0
      return
    }
    hudState.selectedIndex = (hudState.selectedIndex + delta + count) % count
  }

  private func notifyLiveQuery() {
    let current = editor?.string ?? ""
    hudState.isInputEmpty = current.isEmpty
    updateModeButton()
    onLiveQueryChange(mode, current, clipboardSearchLocked)
    updateHistoryResults(resetSelection: true)
  }

  private func updateHistoryResults(resetSelection: Bool) {
    guard clipboardSearchLocked else {
      if !hudState.historyEntries.isEmpty { hudState.historyEntries = [] }
      return
    }
    let old = hudState.historyEntries
    let selectedID =
      old.indices.contains(hudState.selectedIndex)
      ? old[hudState.selectedIndex].id : nil
    let entries = clipboard?.filteredEntries(query: editor?.string ?? "", pinnedOnly: false) ?? []
    if old != entries { hudState.historyEntries = entries }
    hudState.selectedIndex =
      resetSelection
      ? 0 : (entries.firstIndex(where: { $0.id == selectedID }) ?? 0)
  }

  private func positionPanel(_ panel: NSPanel) {
    let screen = NSScreen.main ?? NSScreen.screens.first
    guard let frame = screen?.visibleFrame else {
      panel.center()
      return
    }
    panel.setContentSize(NSSize(width: min(854, frame.width), height: min(698, frame.height)))
    let x = frame.midX - panel.frame.width * 0.5
    let y = frame.maxY - panel.frame.height - max(30, (frame.height - panel.frame.height) * 0.3)
    panel.setFrameOrigin(NSPoint(x: x.rounded(), y: max(frame.minY, y.rounded())))
  }

  private func makePanel(appearanceDefaults: UserDefaults = .standard) -> NSPanel {
    let panel = QuickCommandPanelWindow(
      contentRect: NSRect(x: 0, y: 0, width: 854, height: 698),
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.title = "DevPilot"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.titlebarSeparatorStyle = .none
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

    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 30))
    editor.isRichText = false
    editor.drawsBackground = false
    editor.font = .systemFont(ofSize: 20, weight: .regular)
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
    editor.textContainerInset = NSSize(width: 0, height: 2)
    editor.textContainer?.lineFragmentPadding = 0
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

    hudState.onOpenShortcuts = onOpenShortcutSettings.map { action in
      { [weak self] in
        self?.close()
        action()
      }
    }
    let chrome = NSHostingView(
      rootView: QuickCommandHUDContentView(state: hudState)
        .background {
          DevPilotPanelColorBridge { [weak editor] palette in
            editor?.textColor = NSColor(palette.text)
            editor?.insertionPointColor = NSColor(palette.accent)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .devPilotAppearance()
        .defaultAppStorage(appearanceDefaults))
    chrome.safeAreaRegions = []
    chrome.translatesAutoresizingMaskIntoConstraints = false
    let content = NSView()
    content.addSubview(chrome)
    content.addSubview(scroll)

    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 85),
      scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -260),
      scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 26),
      scroll.heightAnchor.constraint(equalToConstant: 30),
      chrome.topAnchor.constraint(equalTo: content.topAnchor),
      chrome.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      chrome.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      chrome.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])

    panel.contentView = content
    if hudState.clipboardAction == nil {
      panel.initialFirstResponder = editor
      panel.makeFirstResponder(editor)
    } else {
      scroll.isHidden = true
      panel.tracksClipboardDraftClicks = true
    }
    panel.handleKey = { [weak self] event in self?.handleKey(event) ?? false }
    return panel
  }

  #if DEV_PILOT_UI_FIXTURES
    func fixtureWindow(defaults: UserDefaults, history: Bool) -> NSWindow {
      close()
      let panel = makePanel(appearanceDefaults: defaults)
      if history {
        forceClipboardSearch()
      } else {
        notifyLiveQuery()
      }
      return DevPilotPanelFixture.detachedContent(
        from: panel, size: NSSize(width: 854, height: 698))
    }
  #endif

  private func orderFront(_ panel: NSWindow) {
    isPresentingPanel = true
    defer { isPresentingPanel = false }
    panel.orderFrontRegardless()
    panel.makeKey()
    if hudState.clipboardAction == nil { panel.makeFirstResponder(editor) }
  }

  private func restoreAfterDirectoryPicker() {
    guard shouldRestoreAfterDirectoryPicker, !isChoosingDirectory(), let panel = window else {
      return
    }
    shouldRestoreAfterDirectoryPicker = false
    guard previousFocus?.ownsForeground == true else {
      close()
      return
    }
    orderFront(panel)
  }

  private func showCommandsMode() {
    guard let editor, !editor.hasMarkedText() else { return }
    if clipboardSearchLocked { applyInputText(editor.string) }
    window?.makeFirstResponder(editor)
  }

  private func activateCandidate(at index: Int) {
    guard let editor, !editor.hasMarkedText(), hudState.clipboardAction == nil else { return }
    defer { restoreAfterDirectoryPicker() }
    if clipboardSearchLocked {
      hudState.selectedIndex = index
      submit()
      return
    }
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
    guard let editor, !editor.hasMarkedText(), hudState.clipboardAction == nil else { return }
    defer { restoreAfterDirectoryPicker() }
    let currentText = editor.string
    if mode == .clipboardSearch, !clipboardSearchLocked,
      let prefix = PanelRouter.bareCommandPrefix(for: currentText, featureFlags: featureFlags)
    {
      applyInputText(prefix)
      return
    }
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
      let index = hudState.selectedIndex
      if clipboardSearchLocked, hudState.historyEntries.indices.contains(index),
        let onOpenHistoryEntry
      {
        onOpenHistoryEntry(routed.remainder, hudState.historyEntries[index].id)
      } else {
        onSearch(routed.remainder)
      }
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
    if hudState.clipboardAction == nil && hudState.isStreaming {
      onCancelStream?()
      return
    }
    dismissReturningFocus()
  }

  private func updateModeButton() {
    hudState.modeLabel = mode.title
    hudState.isTargetMode = mode.isTargetMode
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, editor?.hasMarkedText() != true else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    if hudState.clipboardAction != nil {
      guard modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape),
        (window?.firstResponder as? NSTextView)?.hasMarkedText() != true
      else { return false }
      cancelByEscape()
      return true
    }
    if modifiers == .control, event.keyCode == UInt16(kVK_Tab) {
      forceClipboardSearch()
      return true
    }
    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
      forceClipboardSearch()
      return true
    }
    if modifiers == .command, event.keyCode == UInt16(kVK_Return) {
      if !event.isARepeat { onExecuteSecondary?(hudState.selectedIndex) }
      return true
    }
    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
      (window?.firstResponder as? NSTextView)?.selectedRange().length ?? 0 == 0
    {
      if !event.isARepeat { onCopySelected?(hudState.selectedIndex) }
      return true
    }
    if modifiers == .command, let chars = event.charactersIgnoringModifiers,
      let digit = Int(chars), (1...9).contains(digit)
    {
      let idx = digit - 1
      if (0..<hudState.selectionCount).contains(idx) {
        if !event.isARepeat {
          hudState.selectedIndex = idx
          activateCandidate(at: idx)
        }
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

struct QuickCommandHUDContentView: View {
  @ObservedObject var state: QuickCommandHUDState
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let clipboardAction = state.clipboardAction {
        clipboardActionContent(clipboardAction)
      } else {
        header
        divider
        statusBanner
        if hasStreamDrawer {
          streamDrawer
          divider
        }
        resultsHeader
        results
        divider
        footer
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      if design.usesDecoration {
        LinearGradient(
          colors: [palette.sidebar, palette.window], startPoint: .top, endPoint: .bottom)
      } else {
        palette.window
      }
    }
    .overlay {
      RoundedRectangle(cornerRadius: 24).strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private var hasStreamDrawer: Bool {
    state.streamTitle != nil || !state.streamOutput.isEmpty || state.streamError != nil
  }

  @ViewBuilder private var statusBanner: some View {
    if let banner = state.statusBanner, !banner.isEmpty {
      Label(banner, systemImage: banner == "复制失败" ? "exclamationmark.circle" : "info.circle")
        .font(.system(size: 12)).lineLimit(2)
        .foregroundStyle(banner == "复制失败" ? palette.warning : palette.sub)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26).padding(.vertical, 7)
        .background(palette.raised)
    }
  }

  private func clipboardActionContent(_ coordinator: AlfredCommandCoordinator) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label("剪贴板文本", systemImage: "doc.on.clipboard")
          .font(DevPilotTypography.sectionTitle)
        Spacer()
        Button("关闭") { state.onCloseClipboardAction?() }
      }
      .padding(.horizontal, 26).padding(.vertical, 18)
      divider
      statusBanner
      ClipboardActionDraftView(
        coordinator: coordinator, canConfirm: { state.canConfirmClipboardAction?() == true })
      if hasStreamDrawer { streamDrawer }
      Spacer(minLength: 0)
    }
  }

  private var divider: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }

  private var placeholder: String {
    if state.clipboardLocked { return "搜索剪贴板历史" }
    if state.isTargetMode, state.modeLabel == "文件" {
      return "输入文件名，或用 / 浏览已添加的目录"
    }
    return "搜索命令、工具或关键词"
  }

  private var header: some View {
    HStack(spacing: 17) {
      DevPilotGlider().frame(width: 44, height: 29)
      Text(state.isInputEmpty ? placeholder : "")
        .font(.system(size: 20))
        .foregroundStyle(palette.muted)
        .lineLimit(1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      Spacer(minLength: 10)
      HStack(spacing: 0) {
        modeTab(state.isTargetMode ? state.modeLabel : "快捷命令", selected: !state.clipboardLocked) {
          state.onShowCommands?()
        }
        modeTab("剪贴板", selected: state.clipboardLocked) { state.onShowClipboard?() }
          .accessibilityIdentifier("devpilot.quickCommand.mode")
      }
      .padding(3)
      .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
      if let open = state.onOpenShortcuts {
        Button(action: open) {
          Image(systemName: "gearshape").font(.system(size: 19)).frame(width: 28, height: 33)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("快捷键设置")
      }
    }
    .padding(.leading, 25)
    .padding(.trailing, 22)
    .frame(height: 82)
  }

  private func modeTab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.system(size: 12.5, weight: selected ? .semibold : .regular))
        .foregroundStyle(selected ? palette.text : palette.muted)
        .frame(width: 90, height: 27)
        .background(selected ? palette.raised : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var resultsHeader: some View {
    HStack {
      Text(state.clipboardLocked ? "历史记录" : state.isInputEmpty ? "常用命令" : "结果")
        .fontWeight(.semibold)
      Spacer()
      Text("\(state.selectionCount) 项")
    }
    .font(.system(size: 12.5)).foregroundStyle(palette.sub)
    .padding(.horizontal, 27)
    .frame(height: 41)
  }

  private var selectedRowID: String? {
    guard state.selectedIndex >= 0 else { return nil }
    if state.clipboardLocked {
      guard state.historyEntries.indices.contains(state.selectedIndex) else { return nil }
      return state.historyEntries[state.selectedIndex].id.uuidString
    }
    return state.selectedCandidate?.id
  }

  private var results: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if state.clipboardLocked {
            ForEach(Array(state.historyEntries.enumerated()), id: \.element.id) { index, entry in
              historyRow(entry, index: index).id(entry.id.uuidString)
            }
          } else {
            ForEach(Array(state.candidates.enumerated()), id: \.element.id) { index, item in
              candidateRow(item, index: index).id(item.id)
            }
          }
        }
        .padding(.horizontal, 13)
      }
      .onChange(of: selectedRowID) { _, next in
        if let next { proxy.scrollTo(next) }
      }
    }
    .overlay {
      if state.clipboardLocked, state.historyEntries.isEmpty {
        Text(state.isInputEmpty ? "还没有剪贴板历史" : "没有匹配的历史")
          .font(.system(size: 15)).foregroundStyle(palette.muted)
      }
    }
  }

  private var opensHistory: Bool {
    state.clipboardLocked || state.selectedCandidate?.id == "clip.search"
  }

  private var primaryTitle: String {
    if opensHistory { return "打开历史" }
    switch state.selectedCandidate?.id {
    case "fs.browse": return "浏览目录"
    case "fs.chooseRoot": return "选择目录"
    case "fs.recover", "fs.empty": return "打开设置"
    case "cat.find": return "文件搜索"
    default: break
    }
    if state.selectedCandidate?.copyValue != nil, state.selectedCandidate?.fileResult == nil,
      state.selectedCandidate?.id.hasPrefix("tr.run.") != true
    {
      return "复制"
    }
    return state.selectedCandidate?.insertCommandText != nil ? "打开命令" : "执行"
  }

  private var footer: some View {
    HStack(spacing: 18) {
      HStack(spacing: 6) {
        Image(systemName: "arrow.up.arrow.down")
          .accessibilityHidden(true)
        Text("选择")
      }
      keyHint("↩", opensHistory ? "查看历史" : primaryTitle, width: 31)
      if let item = state.selectedCandidate, item.secondaryAction != .none || item.fileResult != nil
      {
        keyHint("⌘↩", "次级动作")
      }
      if !state.inputHasSelection,
        state.selectedCandidate?.copyValue != nil || state.selectedCandidate?.fileResult != nil
          || !state.streamOutput.isEmpty
      {
        keyHint("⌘C", "复制")
      }
      keyHint("⌃ Tab", "剪贴板搜索", width: 62)
        .accessibilityLabel("Control Tab，进入剪贴板搜索")
      keyHint("Esc", state.isStreaming ? "停止输出" : "关闭", width: 37)
      Spacer(minLength: 0)
      if let open = state.onOpenShortcuts {
        Button(action: open) { Label("快捷键", systemImage: "keyboard") }
          .buttonStyle(.plain)
      }
      Button {
        state.onSubmit?()
      } label: {
        Label(primaryTitle, systemImage: "return")
          .frame(minWidth: 106, minHeight: 34)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: true))
      .disabled(state.inputHasMarkedText || (!opensHistory && state.selectionCount == 0))
    }
    .lineLimit(1)
    .font(.system(size: 12)).foregroundStyle(palette.sub)
    .padding(.leading, 25)
    .padding(.trailing, 22)
    .frame(height: 60)
  }

  private func keyHint(_ key: String, _ description: String, width: CGFloat? = nil) -> some View {
    HStack(spacing: 9) {
      Text(key)
        .font(.system(size: 12, weight: .medium, design: .monospaced))
        .padding(.horizontal, width == nil ? 7 : 0)
        .frame(width: width, height: 21)
        .background(palette.raised, in: RoundedRectangle(cornerRadius: 5))
      Text(description)
    }
  }

  private var streamDrawer: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        if state.isStreaming {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: state.streamError == nil ? "sparkles" : "exclamationmark.triangle")
            .foregroundStyle(state.streamError == nil ? palette.accent : palette.warning)
        }
        Text(verbatim: state.streamTitle ?? "输出")
          .font(.system(size: 13, weight: .semibold))
        Spacer()
        if state.isStreaming {
          Button("停止") { state.onStopStream?() }
        } else {
          if !state.streamOutput.isEmpty {
            Button("复制") { state.copyStreamOutput() }
          }
          Button("收起") { state.onClearStream?() }
        }
      }
      if let err = state.streamError {
        Text(verbatim: err)
          .font(.system(size: 12)).foregroundStyle(palette.warning)
      }
      if !state.streamOutput.isEmpty {
        ScrollView {
          Text(verbatim: state.streamOutput)
            .font(.system(size: 13, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 140)
      }
    }
    .padding(.horizontal, 26).padding(.vertical, 10)
    .background(palette.panel)
  }

  private func historyRow(_ entry: ClipboardEntry, index: Int) -> some View {
    let source = state.appCache.displayName(for: entry.sourceBundleID) ?? entry.sourceBundleID
    let time = entry.copiedAt.formatted(.relative(presentation: .named))
    let label = ClipboardPanelDisplayTitle.title(for: entry)
    let badge = ClipboardPanelDisplayTitle.format(for: entry)
    return row(
      index: index, title: label,
      subtitle: [source, time].compactMap { $0 }.joined(separator: " · "),
      badge: badge, prefix: nil, icon: entry.kind == .image ? "photo" : "doc.text",
      colors: entry.kind == .image ? [0x4EDEC4, 0x0D8E83] : [0x609AFF, 0x344BE7])
  }

  private func candidateRow(_ item: CommandCandidateItem, index: Int) -> some View {
    let catalog = item.id.hasPrefix("cat.") ? item.title.components(separatedBy: " — ") : []
    let colors: [UInt32] =
      switch catalog.first ?? item.badge {
      case "/find": [0x4BA7FF, 0x204EDE]
      case "tr / yd", "json", "翻译", "工具": [0x4EDEC4, 0x0D8E83]
      case "pwd", "隐私": [0xFFAF4D, 0xB85524]
      case "b64 / b64d", "编码": [0xAD82FF, 0x6543DE]
      case "url / urld": [0x45B5FA, 0x2264C6]
      case "=", "计算": [0xFF8769, 0xD64633]
      default: [0x609AFF, 0x344BE7]
      }
    return row(
      index: index, title: catalog.count == 2 ? catalog[1] : item.title,
      subtitle: item.subtitle, badge: item.badge, prefix: catalog.count == 2 ? catalog[0] : nil,
      icon: item.icon, colors: colors)
  }

  private func row(
    index: Int, title: String, subtitle: String, badge: String?, prefix: String?, icon: String,
    colors: [UInt32]
  ) -> some View {
    let selected = index == state.selectedIndex
    return Button {
      state.onSelectRow?(index)
      state.onActivateRow?(index)
    } label: {
      HStack(spacing: 16) {
        Image(systemName: icon)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(.white)
          .frame(width: 36, height: 36)
          .background(
            LinearGradient(
              colors: colors.map(DevPilotPalette.rgb), startPoint: .topLeading,
              endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 9)
          )
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
          Text(verbatim: subtitle).font(.system(size: 12.5)).foregroundStyle(palette.sub)
            .lineLimit(1)
        }
        Spacer(minLength: 6)
        if let prefix {
          Text(verbatim: prefix)
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .foregroundStyle(palette.accent)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
        }
        if let badge {
          Text(verbatim: badge)
            .font(.system(size: 12.5)).foregroundStyle(palette.sub)
            .lineLimit(1).frame(minWidth: 78)
        }
        if selected {
          DevPilotKeycap(title: "↩").frame(width: 38)
        } else if index < 9, index != state.clipboardShortcutIndex {
          DevPilotKeycap(title: "⌘\(index + 1)").frame(width: 38)
        } else {
          Spacer(minLength: 0).frame(width: 38)
        }
      }
      .padding(.horizontal, 14)
      .frame(height: 60)
      .background(selected ? palette.selection : .clear, in: RoundedRectangle(cornerRadius: 11))
      .overlay {
        RoundedRectangle(cornerRadius: 11)
          .strokeBorder(selected ? palette.primary.opacity(0.65) : .clear)
          .allowsHitTesting(false)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .frame(height: 63)
    .overlay(alignment: .bottom) {
      if !selected { divider.padding(.horizontal, 14) }
    }
  }
}

private struct ClipboardActionDraftView: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  let canConfirm: () -> Bool
  @State private var workflowChoiceID: String?

  var body: some View {
    if let draft = coordinator.clipboardDraft {
      VStack(alignment: .leading, spacing: 14) {
        switch draft.destination {
        case .workflow:
          workflow(draft)
        case .bot(let profile):
          bot(draft, profile: profile)
        }
      }
      .padding(26)
      .onChange(of: draft.id) { workflowChoiceID = nil }
    }
  }

  private func workflow(_ draft: AlfredCommandCoordinator.ClipboardDraft) -> some View {
    let choices = coordinator.clipboardWorkflowChoices
    let selected = choices.first { $0.id == workflowChoiceID }
    return VStack(alignment: .leading, spacing: 14) {
      preview(draft.text)
      if choices.isEmpty {
        Text("请在「设置 → 工作流」启用接受文本的工作流。")
          .foregroundStyle(.secondary)
      } else {
        Picker("工作流", selection: $workflowChoiceID) {
          Text("请选择工作流").tag(nil as String?)
          ForEach(choices) { choice in
            Text(choice.isApproved ? choice.title : choice.title + "（待授权）")
              .tag(Optional(choice.id))
          }
        }
        .accessibilityIdentifier("devpilot.quickCommand.clipboardWorkflow")
        if selected?.isApproved == false {
          Text("请先在「设置 → 工作流」授权此工作流。")
            .foregroundStyle(.secondary)
        }
        Button("运行工作流") {
          if let selected, canConfirm() {
            coordinator.runClipboardWorkflow(id: draft.id, choiceID: selected.id)
          }
        }
        .disabled(selected?.isApproved != true)
      }
    }
  }

  private func bot(_ draft: AlfredCommandCoordinator.ClipboardDraft, profile: GatewayProfile?)
    -> some View
  {
    return VStack(alignment: .leading, spacing: 14) {
      if !draft.isReviewing {
        Picker(
          "处理方式",
          selection: Binding(
            get: { coordinator.clipboardDraft?.botTarget ?? .appleModel },
            set: { coordinator.selectClipboardBotTarget(id: draft.id, target: $0) })
        ) {
          Text("Apple 本机模型").tag(AlfredCommandCoordinator.ClipboardBotTarget.appleModel)
          Text("本机大模型").tag(AlfredCommandCoordinator.ClipboardBotTarget.managedLocalLLM)
          Text("已配置的网关").tag(AlfredCommandCoordinator.ClipboardBotTarget.gateway)
        }
      }
      if draft.botTarget == .appleModel {
        LabeledContent("处理位置", value: "此 Mac")
        LabeledContent("模型", value: "Apple 本机模型")
        if let unavailable = coordinator.clipboardLocalModelUnavailableMessage {
          Text(unavailable).foregroundStyle(.secondary)
        }
      } else if draft.botTarget == .managedLocalLLM {
        LabeledContent("处理位置", value: "此 Mac（127.0.0.1 回环）")
        LabeledContent("模型", value: coordinator.localLLM.activeModelDisplayName)
        if let unavailable = coordinator.localLLM.unavailableReason {
          Text(unavailable).foregroundStyle(.secondary)
        }
      } else {
        if let profile {
          LabeledContent("网关") {
            Text(verbatim: profile.baseURL + "/chat/completions").textSelection(.enabled)
          }
          LabeledContent("模型") {
            Text(verbatim: profile.modelID).textSelection(.enabled)
          }
        }
        if let unavailable = coordinator.clipboardGatewayUnavailableMessage(profile: profile) {
          Text(unavailable).foregroundStyle(.secondary)
        }
      }
      if draft.isReviewing {
        preview(draft.text)
        HStack {
          Button("返回编辑") { coordinator.returnToClipboardBotEditing(id: draft.id) }
            .buttonStyle(DevPilotButtonStyle())
          Button(draft.botTarget == .gateway ? "确认发送到网关" : "确认在本机处理") {
            if canConfirm() { coordinator.sendClipboardBot(id: draft.id) }
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .accessibilityIdentifier("devpilot.quickCommand.confirmClipboardBot")
        }
      } else {
        TextEditor(
          text: Binding(
            get: { coordinator.clipboardDraft?.text ?? "" },
            set: { coordinator.editClipboardBotDraft(id: draft.id, text: $0) })
        )
        .font(.system(.body, design: .monospaced))
        .autocorrectionDisabled()
        .frame(height: 220)
        .accessibilityLabel("Bot 单次发送文本")
        .accessibilityIdentifier("devpilot.quickCommand.clipboardBotDraft")
        Button("核对处理内容") {
          if canConfirm() { coordinator.reviewClipboardBot(id: draft.id) }
        }
      }
    }
  }

  private func preview(_ text: String) -> some View {
    ScrollView {
      Text(verbatim: text)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(height: 220)
  }
}

struct ClipboardDraftClickGuard {
  private(set) var sequence: UInt64 = 0
  private(set) var beganWithMarkedText = false

  mutating func begin(hasMarkedText: Bool) {
    sequence &+= 1
    beganWithMarkedText = hasMarkedText
  }

  mutating func end(sequence: UInt64) {
    if self.sequence == sequence { beganWithMarkedText = false }
  }

  func allowsAction(hasMarkedText: Bool) -> Bool {
    !beganWithMarkedText && !hasMarkedText
  }
}

private final class QuickCommandPanelWindow: NSPanel {
  var handleKey: ((NSEvent) -> Bool)?
  var tracksClipboardDraftClicks = false
  private var clickGuard = ClipboardDraftClickGuard()

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  private var hasMarkedText: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
  var allowsClipboardDraftAction: Bool {
    isKeyWindow && clickGuard.allowsAction(hasMarkedText: hasMarkedText)
  }

  override func sendEvent(_ event: NSEvent) {
    if tracksClipboardDraftClicks && event.type == .leftMouseDown {
      // Capture before AppKit changes the first responder or commits marked text.
      clickGuard.begin(hasMarkedText: hasMarkedText)
    }
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return }
    super.sendEvent(event)
    if clickGuard.beganWithMarkedText,
      event.type == .leftMouseUp
        || (event.type == .leftMouseDown && NSEvent.pressedMouseButtons & 1 == 0)
    {
      let sequence = clickGuard.sequence
      DispatchQueue.main.async { [weak self] in self?.clickGuard.end(sequence: sequence) }
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }
}
