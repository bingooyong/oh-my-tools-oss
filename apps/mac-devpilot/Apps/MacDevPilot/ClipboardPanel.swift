import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import ImageIO
import SwiftUI

@MainActor
private final class ClipboardSearchField: NSSearchField {
  override class var cellClass: AnyClass? {
    get { ClipboardSearchCell.self }
    set { super.cellClass = newValue }
  }
}

@MainActor
private final class ClipboardSearchCell: NSSearchFieldCell {
  // Borderless AppKit fields can give the editor the full width, including both buttons.
  // Use the native text region for keyboard selection and mouse editing alike.
  private func editorFrame(_ frame: NSRect, for editor: NSText) -> NSRect {
    let padding = (editor as? NSTextView)?.textContainer?.lineFragmentPadding ?? 0
    return searchTextRect(forBounds: frame).insetBy(dx: -padding, dy: 0)
  }

  override func select(
    withFrame frame: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int,
    length: Int
  ) {
    super.select(
      withFrame: editorFrame(frame, for: editor), in: view, editor: editor, delegate: delegate,
      start: start, length: length)
  }

  override func edit(
    withFrame frame: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?
  ) {
    super.edit(
      withFrame: editorFrame(frame, for: editor), in: view, editor: editor, delegate: delegate,
      event: event)
  }

  override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
    let editor = super.setUpFieldEditorAttributes(textObj)
    if let view = editor as? NSTextView {
      view.drawsBackground = false
      view.insertionPointColor = textColor ?? .textColor
    }
    return editor
  }
}

/// Keep the original paste destination through a switch between the two panels.
@MainActor
struct PanelFocusTarget {
  private weak var window: NSWindow?
  let application: NSRunningApplication?

  init() {
    let front = NSWorkspace.shared.frontmostApplication
    if front?.processIdentifier == NSRunningApplication.current.processIdentifier {
      window = NSApp.keyWindow
      application = nil
    } else {
      application = front
    }
  }

  var ownsForeground: Bool {
    guard let front = NSWorkspace.shared.frontmostApplication else { return false }
    return front == .current || front == application
  }

  func dismiss(_ panel: NSWindow) {
    // Hand the key role directly to the owned document before releasing the panel.
    if let window, window.isVisible, NSApp.isActive, ownsForeground {
      window.makeKey()
    }
    panel.orderOut(nil)
    // A modal picker may have activated DevPilot. Respect a subsequent app switch.
    if NSApp.isActive, let application, !application.isTerminated,
      NSWorkspace.shared.frontmostApplication == .current
    {
      NSApp.yieldActivation(to: application)
      _ = application.activate(from: .current, options: [])
    }
  }

  static func canRestore(from panel: NSWindow) -> Bool {
    panel.isKeyWindow
  }
}

@MainActor
final class ClipboardPanelController: NSWindowController, NSWindowDelegate, NSSearchFieldDelegate {
  var onOpenSettings: @MainActor () -> Void = {}
  var onOpenLocalLLMSettings: (@MainActor () -> Void)?
  var onOpenQuickCommand: (@MainActor () -> Void)?
  var onOpenClipboardAction: (@MainActor (String, Bool) -> Void)?
  var localLLM: LocalLLMController?

  private let model: ClipboardController
  private let selection = ClipboardPanelSelection()
  private let imageCache = ClipboardImageCache(previewLimit: 16, thumbnailLimit: 120)
  private let appCache = ClipboardAppMetadataCache()
  private weak var searchField: NSTextField?
  private var previousFocus: PanelFocusTarget?
  private var rememberedFrameOrigin: NSPoint?
  private var isApplyingProgrammaticFrame = false
  private var copyTask: Task<Void, Never>?
  private var queuedImageTask: Task<Void, Never>?
  private var presentationObservers: Set<AnyCancellable> = []

  init(
    model: ClipboardController,
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    appCenter: NotificationCenter = .default
  ) {
    self.model = model
    super.init(window: nil)
    // AppKit posts on the main thread. A queued close could dismiss a later presentation.
    appCenter.publisher(for: NSApplication.didResignActiveNotification)
      .sink { [weak self] _ in
        guard let self, self.window != nil else { return }
        self.close()
      }
      .store(in: &presentationObservers)
    for name in [
      NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
      NSWorkspace.sessionDidResignActiveNotification,
    ] {
      workspaceCenter.publisher(for: name)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
          guard let self, self.window != nil else { return }
          self.close()
        }
        .store(in: &presentationObservers)
    }
  }

  required init?(coder: NSCoder) { nil }

  // An exclusive Carbon registration consumes the matching local ⌘1…9 event.
  // An exclusive Carbon binding bypasses the key equivalent of the focused panel.
  func handleGlobalShortcut(_ shortcut: ClipboardHotKey?) -> Bool {
    guard window?.isKeyWindow == true, let shortcut else { return false }
    if selection.commandPaletteOpen { return true }
    if let index = shortcut.quickCopyIndex {
      if canUseActionControls, selection.actionPage == nil { quickCopy(at: index) }
      return true
    }
    guard
      let action = ClipboardHistoryAction.keyboardAction(
        key: shortcut.keyName, modifiers: shortcut.modifiers)
    else { return false }
    if canUseActionControls, acceptsShortcut(action) {
      if let editor = searchField?.currentEditor() { updateQuery(editor.string) }
      handleAction(action)
    }
    return true
  }

  private func acceptsShortcut(_ action: ClipboardHistoryAction) -> Bool {
    selection.actionPage == nil || (selection.actionPage?.isQueue == true && action.isQueueAction)
  }

  func show(
    query: String? = nil, selecting entryID: UUID? = nil,
    returningTo target: PanelFocusTarget? = nil
  ) {
    if let window, window.isVisible {
      if let target {
        previousFocus = target
      } else if !window.isKeyWindow {
        previousFocus = PanelFocusTarget()
      }
      guard query != nil || entryID != nil || target != nil else {
        orderFront(window)
        return
      }
      startBrowsing(query: query ?? "", selecting: entryID)
      orderFront(window)
      return
    }

    close()
    previousFocus = target ?? PanelFocusTarget()
    startBrowsing(query: query ?? "", selecting: entryID)
    let panel = makePanel()
    searchField?.stringValue = selection.filters.query
    window = panel
    positionPanel(panel)
    orderFront(panel)
    Task { [weak model] in await model?.reloadHistory() }
  }

  private func targetScreen(for mouseLocation: NSPoint = NSEvent.mouseLocation) -> NSScreen? {
    NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
      ?? NSScreen.main
      ?? NSScreen.screens.first
  }

  private func targetContentSize(for visibleFrame: NSRect) -> NSSize {
    let rawWidth = model.settings.panelWidth ?? ClipboardSettings.defaultPanelWidth
    let rawHeight = model.settings.panelHeight ?? ClipboardSettings.defaultPanelHeight
    let clampedWidth = min(
      max(rawWidth, ClipboardSettings.panelWidthRange.lowerBound),
      ClipboardSettings.panelWidthRange.upperBound)
    let clampedHeight = min(
      max(rawHeight, ClipboardSettings.panelHeightRange.lowerBound),
      ClipboardSettings.panelHeightRange.upperBound)
    return NSSize(
      width: min(CGFloat(clampedWidth), visibleFrame.width),
      height: min(CGFloat(clampedHeight), visibleFrame.height))
  }

  private func positionPanel(_ panel: NSWindow) {
    let mouse = NSEvent.mouseLocation
    isApplyingProgrammaticFrame = true
    defer { isApplyingProgrammaticFrame = false }
    guard let screen = targetScreen(for: mouse) else {
      panel.center()
      return
    }
    let visible = screen.visibleFrame
    panel.setContentSize(targetContentSize(for: visible))
    let origin = Self.panelOrigin(
      mode: model.settings.panelPositionMode,
      frameSize: panel.frame.size,
      visibleFrame: visible,
      mouseLocation: mouse,
      rememberedOrigin: rememberedFrameOrigin)
    panel.setFrameOrigin(origin)
  }

  private static func panelOrigin(
    mode: ClipboardPanelPositionMode,
    frameSize: NSSize,
    visibleFrame: NSRect,
    mouseLocation: NSPoint,
    rememberedOrigin: NSPoint?
  ) -> NSPoint {
    let maxX = max(visibleFrame.minX, visibleFrame.maxX - frameSize.width)
    let maxY = max(visibleFrame.minY, visibleFrame.maxY - frameSize.height)
    func clamp(_ point: NSPoint) -> NSPoint {
      NSPoint(
        x: min(max(point.x, visibleFrame.minX), maxX),
        y: min(max(point.y, visibleFrame.minY), maxY))
    }
    let centered = NSPoint(
      x: visibleFrame.midX - frameSize.width / 2,
      y: visibleFrame.midY - frameSize.height / 2)
    switch mode {
    case .screenCenter:
      return clamp(centered)
    case .remembered:
      return clamp(rememberedOrigin ?? centered)
    case .cursor:
      return clamp(
        NSPoint(
          x: mouseLocation.x + 12,
          y: mouseLocation.y - frameSize.height - 12))
    case .menuBarIcon:
      return clamp(
        NSPoint(
          x: mouseLocation.x - frameSize.width / 2,
          y: visibleFrame.maxY - frameSize.height - 8))
    }
  }

  private func startBrowsing(query: String, selecting entryID: UUID?) {
    copyTask?.cancel()
    cancelQueuedImage()
    selection.stop()
    selection.reset(
      filters: .init(query: query), selecting: entryID, compactPreview: entryID != nil)
    searchField?.isHidden = false
    updateSearchField(query)
    selection.start(model: model)
  }

  func closeForPanelSwitch() -> PanelFocusTarget? {
    guard let panel = window else { return nil }
    let target = PanelFocusTarget.canRestore(from: panel) ? previousFocus : nil
    close()
    return target
  }

  override func close() { dismiss(restoringFocus: false) }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard window === sender else { return true }
    if selection.editor != nil {
      closeEditor()
    } else if selection.commandPaletteOpen {
      closeCommandPalette()
    } else if selection.actionPage != nil {
      closeActionPage()
    } else {
      dismiss(restoringFocus: true)
    }
    return false
  }

  func windowDidMove(_ notification: Notification) {
    guard !isApplyingProgrammaticFrame,
      let panel = notification.object as? NSWindow,
      window === panel,
      panel.isVisible
    else { return }
    rememberedFrameOrigin = panel.frame.origin
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard !isApplyingProgrammaticFrame,
      let panel = notification.object as? NSWindow,
      window === panel
    else { return }
    let contentSize = panel.contentRect(forFrameRect: panel.frame).size
    let width = min(
      max(Double(contentSize.width.rounded()), ClipboardSettings.panelWidthRange.lowerBound),
      ClipboardSettings.panelWidthRange.upperBound)
    let height = min(
      max(Double(contentSize.height.rounded()), ClipboardSettings.panelHeightRange.lowerBound),
      ClipboardSettings.panelHeightRange.upperBound)
    model.updatePanelSize(width: width, height: height)
    rememberedFrameOrigin = panel.frame.origin
  }

  func windowDidResignKey(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, window === panel else { return }
    copyTask?.cancel()
    copyTask = nil
    cancelQueuedImage()
    // AppKit can briefly resign the existing key window while ordering it forward.
    Task { [weak self, weak panel] in
      guard let self, let panel, self.window === panel, !panel.isKeyWindow else { return }
      self.close()
    }
  }

  func controlTextDidChange(_ notification: Notification) {
    guard let field = notification.object as? NSTextField, field === searchField, !hasMarkedText
    else { return }
    updateQuery(field.stringValue)
  }

  private func makePanel(appearanceDefaults: UserDefaults = .standard) -> ClipboardHistoryPanel {
    let panel = ClipboardHistoryPanel(
      contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    panel.title = "剪贴板历史"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.titlebarSeparatorStyle = .none
    panel.isMovableByWindowBackground = true
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.clipboard.window")
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.contentMinSize = NSSize(width: 560, height: 360)
    if let frame = NSScreen.main?.visibleFrame {
      panel.setContentSize(NSSize(width: min(1100, frame.width), height: min(740, frame.height)))
    }
    panel.delegate = self
    panel.handleKey = { [weak self] in self?.handleKey($0) ?? false }
    panel.hasMarkedText = { [weak self] in self?.hasMarkedText == true }

    let field = ClipboardSearchField(string: "")
    field.isBezeled = false
    field.isBordered = false
    field.drawsBackground = false
    field.backgroundColor = .clear
    field.focusRingType = .none
    field.placeholderString = "搜索内容、来源、分组、标签、备注或图片文字"
    field.font = .systemFont(ofSize: 13)
    // The attributed placeholder follows the native text inset in a borderless
    // field; the plain placeholder can overlap the search button on macOS.
    field.placeholderAttributedString = NSAttributedString(
      string: field.placeholderString ?? "",
      attributes: [
        .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.placeholderTextColor,
      ])
    field.delegate = self
    field.target = self
    field.action = #selector(submitSearchField(_:))
    field.translatesAutoresizingMaskIntoConstraints = false
    field.isHidden =
      selection.editor != nil || selection.actionPage != nil || selection.commandPaletteOpen
    field.setAccessibilityLabel("搜索剪贴板历史")
    field.setAccessibilityIdentifier("devpilot.clipboard.search")
    searchField = field

    let history = NSHostingView(
      rootView: ClipboardHistoryView(
        model: model, selection: selection, imageCache: imageCache, appCache: appCache,
        onCopy: { [weak self] id in self?.copy(id: id) },
        onClear: { [weak self] in self?.clearFilters() },
        onClose: { [weak self] in self?.dismiss(restoringFocus: true) },
        onOpenEditor: { [weak self] in self?.openEditor($0) },
        onCloseEditor: { [weak self] in self?.closeEditor() },
        canUseEditorControls: { [weak self] in self?.canUseEditorControls == true },
        onAction: { [weak self] in self?.handleAction($0, expectedEntry: $1) },
        onCloseActionPage: { [weak self] in self?.closeActionPage() },
        onCloseCommandPalette: { [weak self] in self?.closeCommandPalette() },
        onExecutePaletteCommand: { [weak self] in self?.executePaletteCommand($0) },
        onPasteTransformedFromQueue: { [weak self] entry, text in
          self?.pasteTransformedFromQueue(entry: entry, text: text)
        },
        onAnnounce: { [weak self] in self?.announce($0) },
        onOpenSettings: { [weak self] in self?.openSettings() },
        onOpenLocalLLMSettings: onOpenLocalLLMSettings.map { open in
          { [weak self] in
            self?.dismiss(restoringFocus: false)
            open()
          }
        },
        onOpenQuickCommand: onOpenQuickCommand,
        localLLM: localLLM,
        canHandoff: onOpenClipboardAction != nil
      )
      .background {
        DevPilotPanelColorBridge { [weak field] palette in
          field?.textColor = NSColor(palette.text)
          (field?.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(palette.text)
          field?.appearance = NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 18))
      .devPilotAppearance()
      .defaultAppStorage(appearanceDefaults))
    history.safeAreaRegions = []
    history.translatesAutoresizingMaskIntoConstraints = false
    let content = NSView()
    content.addSubview(history)
    content.addSubview(field)
    NSLayoutConstraint.activate([
      field.centerYAnchor.constraint(equalTo: content.topAnchor, constant: 94),
      field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
      field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
      field.heightAnchor.constraint(equalToConstant: 22),
      history.topAnchor.constraint(equalTo: content.topAnchor),
      history.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      history.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      history.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    panel.contentView = content
    panel.initialFirstResponder = field
    return panel
  }

  @objc private func submitSearchField(_ field: NSTextField) {
    guard !hasMarkedText else { return }
    updateQuery(field.stringValue)
  }

  private func updateQuery(_ query: String) {
    if selection.filters.query != query { selection.filters.query = query }
  }

  private func updateSearchField(_ query: String) {
    if let field = searchField, field.stringValue != query || hasMarkedText {
      let wasEditing = field.currentEditor() != nil
      if wasEditing { field.abortEditing() }
      field.stringValue = query
      if wasEditing { window?.makeFirstResponder(field) }
    }
  }

  private func clearFilters() {
    selection.compactPreview = false
    selection.filters = .init()
    updateSearchField("")
  }

  private func openEditor(_ mode: ClipboardPanelEditor.Mode) {
    guard selection.editor == nil, selection.actionPage == nil, !selection.commandPaletteOpen,
      !hasMarkedText
    else { return }
    copyTask?.cancel()
    copyTask = nil
    cancelQueuedImage()
    window?.makeFirstResponder(nil)
    searchField?.isHidden = true
    selection.editor = ClipboardPanelEditor(mode: mode)
  }

  private func openCommandPalette() {
    guard selection.editor == nil, selection.actionPage == nil, !hasMarkedText else { return }
    copyTask?.cancel()
    copyTask = nil
    cancelQueuedImage()
    if let editor = searchField?.currentEditor() { updateQuery(editor.string) }
    window?.makeFirstResponder(nil)
    searchField?.isHidden = true
    selection.commandPaletteQuery = ""
    selection.commandPaletteSelectedIndex = 0
    selection.commandPaletteOpen = true
  }

  private func closeCommandPalette() {
    guard selection.commandPaletteOpen else { return }
    selection.commandPaletteOpen = false
    selection.commandPaletteQuery = ""
    selection.commandPaletteSelectedIndex = 0
    if selection.editor == nil && selection.actionPage == nil {
      searchField?.isHidden = false
      if let searchField, window?.isKeyWindow == true { window?.makeFirstResponder(searchField) }
    }
  }

  private func selectedEntryForPalette() -> ClipboardEntry? {
    guard let id = selection.selectedIDForCopy else { return nil }
    return selection.entries.first { $0.id == id }
  }

  private func executePaletteCommand(_ item: ClipboardCommandPaletteItem) {
    guard !hasMarkedText else { return }
    let entry = selectedEntryForPalette()
    closeCommandPalette()
    switch item.action {
    case .copyOriginal:
      if let entry { copy(id: entry.id) }
    case .pastePlain:
      handleAction(.pastePlain, expectedEntry: entry)
    case .copyColor(let format, let value):
      if model.copyTransformedText(value, statusMessage: "已复制 \(format.title)。") {
        announce("已复制 \(format.title)")
      }
    case .sampleScreenColor:
      ClipboardScreenColorSampler.sampleAndCopy(model: model) { [weak self] hex in
        self?.announce("已取色并复制 \(hex)")
      }
    case .copyCleanedURL(let cleaned):
      if model.copyTransformedText(cleaned, statusMessage: "已复制净化链接。") {
        announce("已复制净化链接")
      }
    case .applyRecipe(let recipe):
      guard let entry, let text = model.actionText(for: entry) else {
        selection.actionMessage = "此条目没有可用的文本。"
        return
      }
      do {
        let output = try recipe.apply(to: text)
        if model.copyTransformedText(output, statusMessage: "已复制（\(recipe.name)）。") {
          announce("已复制")
        }
      } catch {
        selection.initialRecipe = recipe
        openActionPage(.transform(entry, text))
        selection.actionMessage = (error as? LocalizedError)?.errorDescription ?? "无法应用该配方。"
      }
    case .openTransform:
      selection.initialRecipe = nil
      handleAction(.transform, expectedEntry: entry)
    case .toggleQueue:
      handleAction(.toggleQueue, expectedEntry: entry)
    case .openQueue:
      selection.openQueueWithSplitter = false
      showQueue()
    case .splitTextIntoQueue:
      selection.openQueueWithSplitter = true
      showQueue()
    case .togglePin:
      guard let entry, !model.isHistoryBusy else { return }
      Task { await model.setPinned(!entry.isPinned, id: entry.id) }
    case .toggleFavorite:
      guard let entry, !model.isHistoryBusy, !model.storageFault else { return }
      var annotation = entry.annotation
      annotation.isFavorite.toggle()
      Task { await model.updateAnnotation(annotation, for: entry) }
    case .deleteEntry:
      guard let entry, !model.isHistoryBusy else { return }
      Task { await model.delete(id: entry.id) }
    }
  }

  private func closeEditor() {
    guard canUseEditorControls else { return }
    selection.editor = nil
    searchField?.isHidden = false
    if let searchField, window?.isKeyWindow == true { window?.makeFirstResponder(searchField) }
  }

  #if DEV_PILOT_UI_FIXTURES
    var fixtureFilterSelection: ClipboardPanelSelection { selection }

    func fixtureFilterPanel(defaults: UserDefaults) -> NSPanel {
      startBrowsing(query: "", selecting: nil)
      return makePanel(appearanceDefaults: defaults)
    }

    func fixtureWindow(
      defaults: UserDefaults, entryID: UUID?, query: String = "", pinnedOnly: Bool = false,
      kind: ClipboardEntryKind? = nil, raw: Bool = false, focusSearch: Bool = false
    ) -> NSWindow {
      close()
      selection.reset(
        filters: .init(
          query: query, pinnedOnly: pinnedOnly, kind: kind == .image ? nil : kind,
          category: kind == .image ? .image : nil),
        selecting: entryID, showRaw: raw)
      selection.start(model: model)
      let panel = makePanel(appearanceDefaults: defaults)
      searchField?.stringValue = query
      let size = NSSize(width: 1100, height: 740)
      guard focusSearch else {
        return DevPilotPanelFixture.detachedContent(from: panel, size: size)
      }
      window = panel
      panel.setContentSize(size)
      panel.center()
      orderFront(panel)
      return panel
    }

    static func fixtureMarkdownPreviewChecks() -> Bool {
      let blocks = ClipboardMarkdownPreview.parse(
        "# Heading\n\n> [Local label](https://sample.invalid)\n```\ncode  \n```")
      guard blocks.count == 4,
        case .heading(1, "Heading") = blocks[0],
        case .quote(let quote) = blocks[2],
        String(quote.characters) == "Local label",
        quote.runs.allSatisfy({ $0.link == nil }),
        case .code("code  ") = blocks[3]
      else { return false }
      return true
    }
  #endif

  private func orderFront(_ panel: NSWindow) {
    panel.orderFrontRegardless()
    panel.makeKey()
    if selection.editor == nil, selection.actionPage == nil, !selection.commandPaletteOpen,
      let searchField
    {
      panel.makeFirstResponder(searchField)
    }
  }

  private func dismiss(restoringFocus: Bool) {
    guard let panel = window else {
      selection.stop()
      imageCache.clearPreviews()
      return
    }
    let target = restoringFocus && PanelFocusTarget.canRestore(from: panel) ? previousFocus : nil
    previousFocus = nil

    // Hide the panel and hand activation back immediately before tearing down views or caches.
    panel.delegate = nil
    if let target {
      target.dismiss(panel)
    } else {
      panel.orderOut(nil)
    }

    window = nil
    searchField = nil
    panel.contentView = nil
    panel.close()
    copyTask?.cancel()
    copyTask = nil
    cancelQueuedImage()
    selection.stop()
    selection.reset()
    imageCache.clearPreviews()
  }

  private func openSettings() {
    dismiss(restoringFocus: false)
    onOpenSettings()
  }

  private var hasMarkedText: Bool {
    (window?.firstResponder as? NSTextView)?.hasMarkedText() == true
      || (searchField?.currentEditor() as? NSTextView)?.hasMarkedText() == true
  }

  private var canUseEditorControls: Bool {
    selection.editor != nil && !selection.editorIsSaving && !hasMarkedText
      && (window as? ClipboardHistoryPanel)?.clickBeganWithMarkedText != true
  }

  private func quickCopy(at index: Int) {
    guard let id = selection.shortcutEntryID(at: index) else { return }
    copy(id: id)
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let editor = searchField?.currentEditor() as? NSTextView
    let focusedText = window?.firstResponder as? NSTextView
    // Let the active input method consume its candidate navigation and commit keys.
    guard !hasMarkedText else { return false }
    if selection.editor != nil {
      if modifiers.isEmpty, event.keyCode == kVK_Escape {
        closeEditor()
        return true
      }
      return modifiers == .command && Self.quickCopyIndex(for: event) != nil
    }
    if selection.commandPaletteOpen {
      if modifiers.isEmpty, event.keyCode == kVK_Escape {
        closeCommandPalette()
        return true
      }
      if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
        if !event.isARepeat { closeCommandPalette() }
        return true
      }
      if modifiers == .command, Self.quickCopyIndex(for: event) != nil {
        return true
      }
      if modifiers.isEmpty {
        let items = ClipboardCommandPaletteItem.filteredItems(
          query: selection.commandPaletteQuery,
          selectedEntry: selectedEntryForPalette(),
          model: model)
        switch event.keyCode {
        case UInt16(kVK_DownArrow):
          if !items.isEmpty {
            selection.commandPaletteSelectedIndex = min(
              selection.commandPaletteSelectedIndex + 1, items.count - 1)
          }
          return true
        case UInt16(kVK_UpArrow):
          if !items.isEmpty {
            selection.commandPaletteSelectedIndex = max(
              selection.commandPaletteSelectedIndex - 1, 0)
          }
          return true
        case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
          if !event.isARepeat, items.indices.contains(selection.commandPaletteSelectedIndex) {
            executePaletteCommand(items[selection.commandPaletteSelectedIndex])
          }
          return true
        default:
          break
        }
      }
      return false
    }
    if let editor { updateQuery(editor.string) }

    if modifiers.isEmpty, event.keyCode == kVK_Escape {
      if selection.actionPage != nil {
        closeActionPage()
      } else {
        dismiss(restoringFocus: true)
      }
      return true
    }

    if selection.actionPage == nil, modifiers == .command,
      event.charactersIgnoringModifiers?.lowercased() == "k"
    {
      if !event.isARepeat { openCommandPalette() }
      return true
    }

    if let action = ClipboardHistoryAction.keyboardAction(
      key: event.charactersIgnoringModifiers, modifiers: modifiers
    ),
      acceptsShortcut(action)
    {
      if !event.isARepeat { handleAction(action) }
      return true
    }
    if selection.actionPage != nil {
      return modifiers == .command && Self.quickCopyIndex(for: event) != nil
    }

    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
      if let focusedText, focusedText.selectedRange().length > 0 { return false }
      if !event.isARepeat { copySelected() }
      return true
    }
    if modifiers == .command, let index = Self.quickCopyIndex(for: event) {
      if !event.isARepeat { quickCopy(at: index) }
      return true
    }
    guard modifiers.isEmpty else { return false }

    switch event.keyCode {
    case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
      if let responder = window?.firstResponder, responder !== editor, responder !== window {
        return false
      }
      if !event.isARepeat { copySelected() }
      return true
    case UInt16(kVK_DownArrow), UInt16(kVK_UpArrow):
      if let focusedText, focusedText !== editor { return false }
      selection.move(by: event.keyCode == kVK_DownArrow ? 1 : -1)
      return true
    case UInt16(kVK_PageDown), UInt16(kVK_PageUp):
      if let focusedText, focusedText !== editor { return false }
      selection.move(
        by: event.keyCode == kVK_PageDown
          ? ClipboardPanelSelection.pageSize : -ClipboardPanelSelection.pageSize)
      return true
    default:
      return false
    }
  }

  private static func quickCopyIndex(for event: NSEvent) -> Int? {
    if let chars = event.charactersIgnoringModifiers, chars.count == 1,
      let scalar = chars.unicodeScalars.first, (49...57).contains(scalar.value)
    {
      return Int(scalar.value - 49)
    }
    switch Int(event.keyCode) {
    case kVK_ANSI_1, kVK_ANSI_Keypad1: return 0
    case kVK_ANSI_2, kVK_ANSI_Keypad2: return 1
    case kVK_ANSI_3, kVK_ANSI_Keypad3: return 2
    case kVK_ANSI_4, kVK_ANSI_Keypad4: return 3
    case kVK_ANSI_5, kVK_ANSI_Keypad5: return 4
    case kVK_ANSI_6, kVK_ANSI_Keypad6: return 5
    case kVK_ANSI_7, kVK_ANSI_Keypad7: return 6
    case kVK_ANSI_8, kVK_ANSI_Keypad8: return 7
    case kVK_ANSI_9, kVK_ANSI_Keypad9: return 8
    default: return nil
    }
  }

  private func copySelected() {
    guard let id = selection.selectedIDForCopy else { return }
    copy(id: id)
  }

  private func copy(id: UUID) {
    guard selection.editor == nil, selection.actionPage == nil, !selection.commandPaletteOpen,
      !hasMarkedText, !model.isHistoryBusy,
      let panel = window, let entry = selection.entries.first(where: { $0.id == id })
    else { return }
    cancelQueuedImage()
    copyTask?.cancel()
    if entry.kind != .image || entry.image != nil {
      finishCopy(entry, image: entry.image)
      return
    }

    let revision = selection.interactionRevision
    copyTask = Task { [weak self, weak panel, weak model] in
      let image = await model?.image(for: entry)
      guard !Task.isCancelled, let self, let panel, self.window === panel, panel.isKeyWindow,
        self.selection.editor == nil, !self.hasMarkedText,
        self.selection.interactionRevision == revision,
        self.selection.entries.contains(where: {
          $0.id == id && $0.contentHashHex == entry.contentHashHex
        })
      else { return }
      self.copyTask = nil
      self.finishCopy(entry, image: image)
    }
  }

  private func finishCopy(_ entry: ClipboardEntry, image: ClipboardImage?) {
    guard model.copyResolved(entry, image: image) else { return }
    dismiss(restoringFocus: true)
    announce("已复制")
  }

  private func announce(_ message: String) {
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
  }

  private var canUseActionControls: Bool {
    window?.isKeyWindow == true && selection.editor == nil && !selection.commandPaletteOpen
      && !hasMarkedText
      && (window as? ClipboardHistoryPanel)?.clickBeganWithMarkedText != true
  }

  private func pasteTransformedFromQueue(entry: ClipboardEntry, text: String) {
    guard canUseActionControls, !model.isHistoryBusy, Self.isActionText(text) else { return }
    if ClipboardSecretScanner.shared.firstMatch(in: text) != nil {
      selection.actionMessage = "检测到可能的敏感信息，已拒绝写入系统剪贴板。"
      return
    }
    deliver(
      entry, text: text, image: nil, queued: false, copyOnly: false,
      target: previousFocus?.application)
  }

  private func closeActionPage() {
    guard canUseActionControls, selection.actionPage != nil else { return }
    cancelQueuedImage()
    selection.actionPage = nil
    selection.actionMessage = nil
    selection.openQueueWithSplitter = false
    selection.initialRecipe = nil
    searchField?.isHidden = false
    if let searchField { window?.makeFirstResponder(searchField) }
  }

  private func openActionPage(_ page: ClipboardPanelActionPage) {
    window?.makeFirstResponder(nil)
    searchField?.isHidden = true
    selection.actionPage = page
  }

  private func cancelQueuedImage() {
    queuedImageTask?.cancel()
    queuedImageTask = nil
    if selection.isResolvingQueuedImage { selection.isResolvingQueuedImage = false }
  }

  private func handleAction(_ action: ClipboardHistoryAction, expectedEntry: ClipboardEntry? = nil)
  {
    guard canUseActionControls, !model.isHistoryBusy else { return }
    copyTask?.cancel()
    copyTask = nil
    cancelQueuedImage()
    selection.actionMessage = nil

    switch action {
    case .showQueue:
      showQueue()
    case .smartOrganize:
      openActionPage(.smartOrganize)
    case .pasteNext, .copyNext:
      if model.pendingPasteID != nil {
        showQueue()
      } else {
        deliverQueuedHead(copyOnly: action == .copyNext)
      }
    case .confirmQueuedPaste(let id):
      guard selection.actionPage?.isQueue == true, model.pendingPasteID == id else { return }
      model.confirmQueuedPaste(id)
    case .retryQueuedPaste(let id), .copyPendingPaste(let id):
      guard selection.actionPage?.isQueue == true, model.pendingPasteID == id else { return }
      deliverQueuedHead(expectedID: id, copyOnly: action == .copyPendingPaste(id))
    case .removeQueued(let id):
      model.removePaste(id)
    case .clearQueue:
      model.clearPasteQueue()
    case .applyTransform(let result, let copyOnly):
      guard case .transform(let entry, let source) = selection.actionPage,
        let current = model.actionText(for: entry), source.utf8.elementsEqual(current.utf8)
      else {
        selection.actionMessage = "源内容已变化，请返回历史后重新预览。"
        return
      }
      guard Self.isActionText(result) else { return }
      if ClipboardSecretScanner.shared.firstMatch(in: result) != nil {
        selection.actionMessage = "检测到可能的敏感信息，已拒绝写入系统剪贴板。"
        return
      }
      deliver(
        entry, text: result, image: nil, queued: false, copyOnly: copyOnly,
        target: previousFocus?.application)
    default:
      guard selection.actionPage == nil, let id = selection.selectedIDForCopy,
        let entry = selection.entries.first(where: { $0.id == id }),
        expectedEntry == nil || expectedEntry == entry
      else { return }
      handleSelectedAction(action, entry: entry)
    }
  }

  private func handleSelectedAction(_ action: ClipboardHistoryAction, entry: ClipboardEntry) {
    if action == .toggleQueue {
      if model.pasteQueue.contains(entry.id) {
        model.removePaste(entry.id)
      } else {
        model.enqueuePaste(entry)
      }
      return
    }
    guard let text = model.actionText(for: entry), Self.isActionText(text) else {
      selection.actionMessage = "此条目没有可用的文本。"
      return
    }
    switch action {
    case .pastePlain, .copyPlain:
      deliver(
        entry, text: text, image: nil, queued: false, copyOnly: action == .copyPlain,
        target: previousFocus?.application)
    case .transform:
      openActionPage(.transform(entry, text))
    case .workflow, .bot:
      guard ClipboardCapturePolicy.permitsText(text) else {
        selection.actionMessage = "此文本未通过工作台的内容检查。"
        return
      }
      onOpenClipboardAction?(text, action == .bot)
    default:
      break
    }
  }

  private static func isActionText(_ text: String) -> Bool {
    !text.isEmpty && text.utf8.count <= ClipboardCapturePolicy.maximumTextBytes
      && !text.utf8.contains(0)
  }

  private func showQueue() {
    if selection.actionPage?.isQueue != true { openActionPage(.queue) }
  }

  private func deliverQueuedHead(expectedID: UUID? = nil, copyOnly: Bool) {
    guard let head = model.pasteQueueItems.first, expectedID == nil || expectedID == head.id
    else { return }
    switch head {
    case .entry(let id, _):
      guard let entry = model.entries.first(where: { $0.id == id }) else { return }
      deliverQueuedEntry(entry, copyOnly: copyOnly)
    case .textSlice(let id, _, _):
      let target = previousFocus?.application
      let success = model.performQueuedTextSlicePaste(
        id, copyOnly: copyOnly, target: target,
        dismiss: { dismiss(restoringFocus: true) })
      if success {
        announce(copyOnly ? "已复制" : "已发送粘贴请求，队首待确认")
      }
    }
  }

  private func deliverQueuedEntry(_ entry: ClipboardEntry, copyOnly: Bool) {
    let target = previousFocus?.application
    guard entry.kind == .image, entry.image == nil else {
      deliver(
        entry, text: nil, image: entry.image, queued: true, copyOnly: copyOnly, target: target)
      return
    }
    guard let panel = window else { return }
    let revision = selection.interactionRevision
    let pendingID = model.pendingPasteID
    selection.isResolvingQueuedImage = true
    queuedImageTask = Task { [weak self, weak panel, weak model] in
      let image = await model?.image(for: entry)
      guard !Task.isCancelled, let self else { return }
      self.queuedImageTask = nil
      self.selection.isResolvingQueuedImage = false
      guard let panel, self.window === panel, self.canUseActionControls,
        self.selection.actionPage?.isQueue == true
          || self.selection.interactionRevision == revision,
        self.model.pasteQueue.first == entry.id,
        self.model.pendingPasteID == pendingID,
        let current = self.model.entries.first(where: {
          $0.id == entry.id && $0.contentHashHex == entry.contentHashHex
        })
      else { return }
      self.deliver(
        current, text: nil, image: image, queued: true, copyOnly: copyOnly, target: target)
    }
  }

  private func deliver(
    _ entry: ClipboardEntry, text: String?, image: ClipboardImage?, queued: Bool,
    copyOnly: Bool, target: NSRunningApplication?
  ) {
    guard canUseActionControls else { return }
    let success = model.performPasteAction(
      entry, text: text, image: image, queued: queued, copyOnly: copyOnly,
      target: target,
      dismiss: { dismiss(restoringFocus: true) })
    if success {
      if copyOnly {
        announce("已复制")
      } else {
        announce(queued ? "已发送粘贴请求，队首待确认" : "已发送粘贴请求")
      }
    }
  }
}

private final class ClipboardHistoryPanel: NSPanel {
  var handleKey: ((NSEvent) -> Bool)?
  var hasMarkedText: (() -> Bool)?
  private(set) var clickBeganWithMarkedText = false
  private var clickSequence: UInt64 = 0

  override var canBecomeMain: Bool { false }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      clickSequence &+= 1
      // AppKit can end composition and change the responder before a button's action runs.
      clickBeganWithMarkedText = hasMarkedText?() == true
    }
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return }
    super.sendEvent(event)
    if clickBeganWithMarkedText,
      event.type == .leftMouseUp
        || (event.type == .leftMouseDown && NSEvent.pressedMouseButtons & 1 == 0)
    {
      let sequence = clickSequence
      DispatchQueue.main.async { [weak self] in
        guard let self, self.clickSequence == sequence else { return }
        self.clickBeganWithMarkedText = false
      }
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isKeyWindow, event.type == .keyDown,
      event.modifierFlags.contains(.command), handleKey?(event) == true
    {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

private struct ClipboardPanelEditor: Identifiable {
  enum Mode {
    case organize(ClipboardEntry)
    case group(String, members: [ClipboardEntry])
    case recognizedText(UUID)
  }

  let id = UUID()
  let mode: Mode
}

private enum ClipboardPanelActionPage {
  case queue
  case transform(ClipboardEntry, String)
  case smartOrganize

  var isQueue: Bool {
    if case .queue = self { return true }
    return false
  }
}

private enum ClipboardHistoryAction: Equatable {
  case pastePlain
  case copyPlain
  case toggleQueue
  case showQueue
  case removeQueued(UUID)
  case clearQueue
  case pasteNext
  case copyNext
  case confirmQueuedPaste(UUID)
  case retryQueuedPaste(UUID)
  case copyPendingPaste(UUID)
  case transform
  case applyTransform(String, copyOnly: Bool)
  case workflow
  case bot
  case smartOrganize

  private static let optionKeys: [(String, Self)] = [
    ("a", .toggleQueue), ("q", .showQueue), ("v", .pasteNext), ("c", .copyNext),
    ("t", .transform), ("f", .workflow), ("b", .bot),
  ]

  static func keyboardAction(key: String?, modifiers: NSEvent.ModifierFlags) -> Self? {
    guard let key = key?.lowercased() else { return nil }
    if modifiers == [.command, .shift], key == "v" { return .pastePlain }
    guard modifiers == [.command, .option] else { return nil }
    return optionKeys.first { $0.0 == key }?.1
  }

  var keyboardHint: String? {
    if self == .pastePlain { return "⇧⌘V" }
    return Self.optionKeys.first { $0.1 == self }.map { "⌥⌘" + $0.0.uppercased() }
  }

  var isQueueAction: Bool {
    self == .showQueue || self == .pasteNext || self == .copyNext
  }
}

@MainActor
final class ClipboardPanelSelection: ObservableObject {
  struct Filters: Equatable {
    var query = ""
    var pinnedOnly = false
    var kind: ClipboardEntryKind?
    var category: ClipboardContentCategory?
    var sourceKey: String?
    var recency = ClipboardRecency.all
    var favoritesOnly = false
    var group: String?
    var tag: String?

    func matchesAnnotation(_ annotation: ClipboardAnnotation) -> Bool {
      (!favoritesOnly || annotation.isFavorite)
        && (group == nil || group == annotation.group)
        && (tag.map { annotation.tags.contains($0) } ?? true)
    }
  }

  static let pageSize = 50

  @Published var filters = Filters() {
    didSet {
      guard filters != oldValue, let model else { return }
      destinationID = manuallySelected ? destinationID ?? id : nil
      pendingKeyboardIndex = nil
      interactionRevision &+= 1
      recencyReference = Date()
      displayedShortcutIDs = []
      publishResults([], total: 0, provisional: true)
      seedSmallLibrary(from: model)
      load(replacing: true)
    }
  }
  @Published private(set) var entries: [ClipboardEntry] = []
  @Published private(set) var total = 0
  @Published private(set) var isLoading = false
  @Published private(set) var pageFailed = false
  @Published private(set) var id: UUID?
  @Published var compactPreview = false
  @Published var showRaw = false
  @Published fileprivate var editor: ClipboardPanelEditor?
  @Published fileprivate var editorIsSaving = false
  @Published fileprivate var actionPage: ClipboardPanelActionPage?
  @Published fileprivate var actionMessage: String?
  @Published fileprivate var isResolvingQueuedImage = false
  @Published fileprivate var commandPaletteOpen = false
  @Published fileprivate var commandPaletteQuery = ""
  @Published fileprivate var commandPaletteSelectedIndex = 0
  @Published fileprivate var openQueueWithSplitter = false
  @Published fileprivate var initialRecipe: ClipboardTransformRecipe?
  private(set) var interactionRevision: UInt64 = 0

  private weak var model: ClipboardController?
  private var changes: AnyCancellable?
  private var pageTask: Task<Void, Never>?
  private var recencyReference = Date()
  private var destinationID: UUID?
  private var manuallySelected = false
  private var loadedRevision: UInt64?
  private var pendingKeyboardIndex: Int?
  private var displayedShortcutIDs: [UUID] = []

  var isFiltered: Bool { filters != Filters() }
  var selectedIDForCopy: UUID? { pendingKeyboardIndex == nil ? id : nil }

  fileprivate func actionError(_ status: ClipboardOperationStatus?) -> String? {
    actionMessage ?? status.flatMap { $0.isError ? $0.message : nil }
  }

  private var since: Date? {
    filters.recency.interval.map { recencyReference.addingTimeInterval(-$0) }
  }

  func reset(
    filters: Filters = .init(), selecting entryID: UUID? = nil,
    compactPreview: Bool = false, showRaw: Bool = false
  ) {
    editor = nil
    editorIsSaving = false
    actionPage = nil
    actionMessage = nil
    commandPaletteOpen = false
    commandPaletteQuery = ""
    commandPaletteSelectedIndex = 0
    openQueueWithSplitter = false
    initialRecipe = nil
    self.filters = filters
    recencyReference = Date()
    destinationID = entryID
    manuallySelected = entryID != nil
    pendingKeyboardIndex = nil
    displayedShortcutIDs = []
    interactionRevision &+= 1
    if !entries.isEmpty { entries = [] }
    if total != 0 { total = 0 }
    setSelection(nil)
    if self.compactPreview != compactPreview { self.compactPreview = compactPreview }
    if self.showRaw != showRaw { self.showRaw = showRaw }
  }

  func start(model: ClipboardController) {
    self.model = model
    changes = model.$entries.dropFirst().sink { [weak self] _ in
      self?.load(replacing: true, minimumCount: self?.entries.count ?? 0)
    }
    seedSmallLibrary(from: model)
    load(replacing: true)
  }

  func stop() {
    model = nil
    changes = nil
    pageTask?.cancel()
    pageTask = nil
    if isLoading { isLoading = false }
    if pageFailed { pageFailed = false }
  }

  private func seedSmallLibrary(from model: ClipboardController) {
    // A complete, already published one-page snapshot lets the first key event operate
    // on the same UUIDs the panel displays while the authoritative page is loading.
    guard model.entries.count <= Self.pageSize else { return }
    let seed = model.filteredEntries(
      query: filters.query, pinnedOnly: filters.pinnedOnly, kind: filters.kind,
      category: filters.category, sourceKey: filters.sourceKey, since: since
    ).filter { filters.matchesAnnotation($0.annotation) }
    publishResults(seed, total: seed.count, provisional: true)
    displayShortcuts(seed.prefix(9).map(\.id))
  }

  func updateRecencyReference() {
    recencyReference = Date()
    load(replacing: true, minimumCount: entries.count)
  }

  func requestMore(after count: Int) {
    guard !isLoading, !pageFailed, count == entries.count, count < total else { return }
    load(replacing: false)
  }

  func retry() { load(replacing: true, minimumCount: entries.count) }

  func shortcutEntryID(at index: Int) -> UUID? {
    displayedShortcutIDs.indices.contains(index) ? displayedShortcutIDs[index] : nil
  }

  func displayShortcuts(_ ids: [UUID]) { displayedShortcutIDs = ids }

  func shortcutIndex(for id: UUID) -> Int? {
    entries.prefix(9).firstIndex { $0.id == id }
  }

  func select(_ entryID: UUID, showCompactPreview: Bool) {
    pendingKeyboardIndex = nil
    destinationID = nil
    manuallySelected = true
    setSelection(entryID)
    if showCompactPreview { compactPreview = true }
  }

  func move(by distance: Int) {
    guard total > 0 else { return }
    let current = pendingKeyboardIndex ?? entries.firstIndex { $0.id == id } ?? 0
    let next = min(max(0, current + distance), total - 1)
    if let id = rowID(at: next) {
      select(id, showCompactPreview: false)
    } else {
      pendingKeyboardIndex = next
      interactionRevision &+= 1
      if !isLoading { load(replacing: pageFailed, minimumCount: entries.count) }
    }
  }

  private func rowID(at index: Int) -> UUID? {
    entries.indices.contains(index) ? entries[index].id : nil
  }

  private func load(replacing: Bool, minimumCount: Int = 0) {
    guard let model else { return }
    pageTask?.cancel()
    if !isLoading { isLoading = true }
    if pageFailed { pageFailed = false }
    let filters = filters
    let cutoff = since
    let prefix = replacing ? [] : entries
    let expectedTotal = replacing ? nil : total
    let expectedRevision = replacing ? nil : loadedRevision
    // Bound each actor request even when restoring a deep selection after capture.
    let refreshLimit = 500
    let firstLimit = replacing ? min(refreshLimit, max(Self.pageSize, minimumCount)) : Self.pageSize

    pageTask = Task { [weak self, weak model] in
      guard let self, let model, !Task.isCancelled else { return }
      var loaded = prefix
      var loadedIDs = Set(prefix.map(\.id))
      var knownTotal = expectedTotal
      var revision = expectedRevision
      var checkedDestination: UUID?
      var matchesDestination = false
      var requestLimit = firstLimit
      while !Task.isCancelled {
        let page = await model.page(
          offset: loaded.count, limit: requestLimit, query: filters.query,
          pinnedOnly: filters.pinnedOnly, kind: filters.kind,
          category: filters.category, sourceKey: filters.sourceKey, since: cutoff,
          favoritesOnly: filters.favoritesOnly, group: filters.group, tag: filters.tag)
        guard !Task.isCancelled else { return }
        guard let page else {
          self.finishLoading(failed: true)
          return
        }
        // An insertion or expiry can move offset boundaries while a page is in flight.
        if let knownTotal, knownTotal != page.total || revision != page.revision {
          self.load(replacing: true, minimumCount: self.entries.count)
          return
        }
        let freshIDs = Set(page.entries.map(\.id))
        if !loadedIDs.isDisjoint(with: freshIDs) {
          self.load(replacing: true, minimumCount: self.entries.count)
          return
        }
        knownTotal = page.total
        revision = page.revision
        loaded.append(contentsOf: page.entries)
        loadedIDs.formUnion(freshIDs)
        let retainID = self.destinationID ?? self.id
        if let retainID, !loadedIDs.contains(retainID), checkedDestination != retainID {
          checkedDestination = retainID
          matchesDestination = model.entries.contains { row in
            row.id == retainID && (!filters.pinnedOnly || row.isPinned)
              && (filters.kind == nil || filters.kind == row.kind)
              && (filters.category == nil || filters.category == row.category)
              && (filters.sourceKey == nil || filters.sourceKey == row.sourceKey)
              && (cutoff.map { row.copiedAt >= $0 } ?? true)
              && filters.matchesAnnotation(row.annotation)
              && ClipboardCapturePolicy.matchesSearch(row.searchableText, query: filters.query)
          }
        }
        let needsDestination =
          matchesDestination && retainID.map { !loadedIDs.contains($0) } == true
        let needsKeyboardRow = self.pendingKeyboardIndex.map { $0 >= loaded.count } ?? false
        let needsDepth = loaded.count < minimumCount
        if !page.entries.isEmpty, loaded.count < page.total,
          needsDestination || needsKeyboardRow || needsDepth
        {
          requestLimit = needsDestination || needsDepth ? refreshLimit : Self.pageSize
          continue
        }
        self.loadedRevision = page.revision
        self.publishResults(loaded, total: page.total)
        self.finishLoading(failed: false)
        return
      }
    }
  }

  private func finishLoading(failed: Bool) {
    pageTask = nil
    isLoading = false
    pageFailed = failed
  }

  private func publishResults(_ rows: [ClipboardEntry], total: Int, provisional: Bool = false) {
    if entries != rows { entries = rows }
    if self.total != total { self.total = total }

    if let index = pendingKeyboardIndex, !provisional {
      let target = min(index, rows.count - 1)
      if let rowID = rowID(at: target) {
        select(rowID, showCompactPreview: false)
        return
      }
      pendingKeyboardIndex = nil
    }
    if let wantedID = destinationID ?? id,
      rows.contains(where: { $0.id == wantedID })
    {
      setSelection(wantedID)
      if !provisional { destinationID = nil }
    } else {
      setSelection(rows.first?.id)
      if !provisional {
        destinationID = nil
        manuallySelected = false
        compactPreview = false
      }
    }
  }

  private func setSelection(_ newID: UUID?) {
    guard newID != id else { return }
    id = newID
    interactionRevision &+= 1
  }
}

/// Decodes clipboard image bytes away from the main thread.
///
/// Decoding a 5K screenshot blocks the caller for 65-140 ms, so both decodes run on a background
/// executor. `CGImage` is immutable and `Sendable`, so the decoded image can cross the thread
/// boundary and only the `NSImage` wrapper is built on the main actor.
enum ClipboardImageDecoder {
  private static func sourceInfo(_ data: Data) -> (source: CGImageSource, bytes: Int)? {
    guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      ClipboardCapturePolicy.permitsImage(pngData: data, pixelWidth: width, pixelHeight: height)
    else { return nil }
    let depth = properties[kCGImagePropertyDepth] as? Int ?? 16
    return (source, width * height * (depth > 8 ? 8 : 4))
  }

  /// Keep native precision when the decoded bitmap fits the preview budget.
  static func decode(pngData: Data) -> CGImage? {
    guard let info = sourceInfo(pngData) else { return nil }
    if info.bytes > 64 * 1024 * 1024 {
      return thumbnail(source: info.source, maxPixelSize: 2048)
    }
    let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let image = CGImageSourceCreateImageAtIndex(info.source, 0, options as CFDictionary)
    else { return nil }
    // ImageIO may return a lazy provider even after creating a CGImage. Materialize its pixels
    // here so the first AppKit/SwiftUI draw cannot move PNG decoding back to the main actor.
    let colorSpace =
      image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
    guard !Task.isCancelled, let colorSpace,
      let context = CGContext(
        data: nil, width: image.width, height: image.height,
        bitsPerComponent: max(8, image.bitsPerComponent),
        bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard !Task.isCancelled else { return nil }
    return context.makeImage()
  }

  /// Decodes a scaled-down row thumbnail without decoding the full-size image.
  static func decodeThumbnail(pngData: Data, maxPixelSize: Int) -> CGImage? {
    guard let info = sourceInfo(pngData) else { return nil }
    return thumbnail(source: info.source, maxPixelSize: maxPixelSize)
  }

  private static func thumbnail(source: CGImageSource, maxPixelSize: Int) -> CGImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    guard !Task.isCancelled,
      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return thumbnail
  }
}

@MainActor
final class ClipboardImageCache {
  enum Rendition: Hashable, Sendable {
    case preview
    case thumbnail
  }

  struct Request: Hashable {
    let entryID: UUID
    let digest: String
    let rendition: Rendition

    init(entry: ClipboardEntry, rendition: Rendition) {
      entryID = entry.id
      digest = entry.contentHashHex
      self.rendition = rendition
    }

    var cacheKey: NSString { "\(entryID.uuidString)/\(digest)" as NSString }
  }

  private struct Pending {
    let id = UUID()
    let loadImage: @MainActor @Sendable () async -> ClipboardImage?
    var waiters: [UUID: CheckedContinuation<RenderedImage?, Never>] = [:]
  }

  @MainActor
  private final class RenderedImage {
    let value: NSImage

    init(_ image: CGImage) {
      value = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
  }

  private struct Decode {
    let id: UUID
    let task: Task<Void, Never>
  }

  private let previews = NSCache<NSString, RenderedImage>()
  private let thumbnails = NSCache<NSString, RenderedImage>()
  private let previewCostLimit = 64 * 1024 * 1024
  private let decode: @Sendable (Data, Rendition) async -> CGImage?
  private var pending: [Request: Pending] = [:]
  private var queue: [Request] = []
  private var running: [Rendition: Decode] = [:]

  init(
    previewLimit: Int = 16,
    thumbnailLimit: Int = 120,
    decode: @escaping @Sendable (Data, Rendition) async -> CGImage? = { bytes, rendition in
      switch rendition {
      case .preview:
        ClipboardImageDecoder.decode(pngData: bytes)
      case .thumbnail:
        ClipboardImageDecoder.decodeThumbnail(pngData: bytes, maxPixelSize: 64)
      }
    }
  ) {
    previews.countLimit = previewLimit
    previews.totalCostLimit = previewCostLimit
    thumbnails.countLimit = thumbnailLimit
    thumbnails.totalCostLimit = 4 * 1024 * 1024
    self.decode = decode
  }

  func cachedImage(for request: Request) -> NSImage? {
    cache(for: request.rendition).object(forKey: request.cacheKey)?.value
  }

  /// Concurrent callers share the decode, and each can stop waiting independently.
  func image(
    for entry: ClipboardEntry, rendition: Rendition = .preview,
    loadImage: @escaping @MainActor @Sendable () async -> ClipboardImage? = { nil }
  ) async -> NSImage? {
    guard !Task.isCancelled, entry.kind == .image else { return nil }
    let request = Request(entry: entry, rendition: rendition)
    if let cached = cachedImage(for: request) { return cached }

    let waiterID = UUID()
    let image: RenderedImage? = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled else {
          continuation.resume(returning: nil)
          return
        }
        if pending[request] == nil {
          pending[request] = Pending {
            if let image = entry.image { return image }
            return await loadImage()
          }
          queue.append(request)
        }
        pending[request]?.waiters[waiterID] = continuation
        startNext(for: rendition)
      }
    } onCancel: {
      Task { @MainActor in
        self.cancelWaiter(waiterID, for: request)
      }
    }
    return Task.isCancelled ? nil : image?.value
  }

  func clearPreviews() {
    for request in Array(pending.keys) {
      guard let cancelled = removeRequest(request) else { continue }
      for waiter in cancelled.waiters.values { waiter.resume(returning: nil) }
    }
    previews.removeAllObjects()
  }

  private func cache(for rendition: Rendition) -> NSCache<NSString, RenderedImage> {
    rendition == .preview ? previews : thumbnails
  }

  private func startNext(for rendition: Rendition) {
    // ImageIO may finish a blocking call after cancellation. Keep its slot occupied until
    // it returns, so rapid selection cannot accumulate concurrent full-size bitmaps.
    guard running[rendition] == nil,
      let index = queue.firstIndex(where: { $0.rendition == rendition })
    else { return }
    let request = queue.remove(at: index)
    guard let job = pending[request] else { return }
    let id = job.id
    let task = Task.detached(priority: .userInitiated) {
      [weak self, decode, loadImage = job.loadImage] in
      var image: CGImage?
      if !Task.isCancelled, let source = await loadImage(), !Task.isCancelled {
        image = await decode(source.pngData, rendition)
      }
      await self?.finish(request, id: id, decoded: image)
    }
    running[rendition] = Decode(id: id, task: task)
  }

  private func finish(_ request: Request, id: UUID, decoded: CGImage?) {
    running[request.rendition] = nil
    defer { startNext(for: request.rendition) }
    guard pending[request]?.id == id, let job = pending.removeValue(forKey: request) else {
      return
    }

    let image = decoded.map { RenderedImage($0) }
    if let decoded, let image {
      let cost = decoded.bytesPerRow * decoded.height
      if request.rendition == .thumbnail || cost <= previewCostLimit {
        cache(for: request.rendition).setObject(image, forKey: request.cacheKey, cost: cost)
      }
    }
    for waiter in job.waiters.values { waiter.resume(returning: image) }
  }

  private func cancelWaiter(_ id: UUID, for request: Request) {
    guard let waiter = pending[request]?.waiters.removeValue(forKey: id) else { return }
    if pending[request]?.waiters.isEmpty == true { _ = removeRequest(request) }
    waiter.resume(returning: nil)
  }

  private func removeRequest(_ request: Request) -> Pending? {
    guard let job = pending.removeValue(forKey: request) else { return nil }
    if let active = running[request.rendition], active.id == job.id {
      active.task.cancel()
    } else {
      queue.removeAll { $0 == request }
    }
    return job
  }
}

private enum ClipboardRenderedImageState {
  case loading
  case ready(NSImage)
  case failed
}

private struct ClipboardRenderedImage<Content: View>: View {
  let entry: ClipboardEntry
  let model: ClipboardController
  let cache: ClipboardImageCache
  let rendition: ClipboardImageCache.Rendition
  var retry = 0
  @ViewBuilder let content: (ClipboardRenderedImageState) -> Content
  @State private var rendered: (Attempt, ClipboardRenderedImageState)?

  private struct Attempt: Hashable {
    let request: ClipboardImageCache.Request
    let retry: Int
  }

  var body: some View {
    let request = ClipboardImageCache.Request(entry: entry, rendition: rendition)
    let attempt = Attempt(request: request, retry: retry)
    let cached = cache.cachedImage(for: request).map(ClipboardRenderedImageState.ready)
    let current = rendered.flatMap { $0.0 == attempt ? $0.1 : nil }
    content(cached ?? current ?? .loading)
      .task(id: attempt) {
        let image = await cache.image(for: entry, rendition: rendition) {
          await model.image(for: entry)
        }
        guard !Task.isCancelled else { return }
        rendered = (attempt, image.map(ClipboardRenderedImageState.ready) ?? .failed)
      }
      .onDisappear { rendered = nil }
  }
}

@MainActor
final class ClipboardAppMetadataCache {
  private let icons = NSCache<NSString, NSImage>()
  private var names: [String: String] = [:]
  private var missingBundleIDs: Set<String> = []

  init() {
    icons.countLimit = 64
  }

  func icon(for bundleID: String?) -> NSImage? {
    guard let bundleID = bundleID?.lowercased(), !bundleID.isEmpty else { return nil }
    let key = bundleID as NSString
    if let cached = icons.object(forKey: key) { return cached }
    if missingBundleIDs.contains(bundleID) { return nil }
    guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
      missingBundleIDs.insert(bundleID)
      return nil
    }
    let icon = NSWorkspace.shared.icon(forFile: appURL.path)
    icon.size = NSSize(width: 24, height: 24)
    icons.setObject(icon, forKey: key)
    if names[bundleID] == nil {
      let displayName = FileManager.default.displayName(atPath: appURL.path)
      names[bundleID] =
        displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
    }
    return icon
  }

  func displayName(for bundleID: String?) -> String? {
    guard let bundleID = bundleID?.lowercased(), !bundleID.isEmpty else { return nil }
    if let cached = names[bundleID] { return cached }
    if missingBundleIDs.contains(bundleID) { return nil }
    _ = icon(for: bundleID)
    return names[bundleID]
  }
}

enum ClipboardRecency: CaseIterable {
  case all, day, week, month

  var title: String {
    switch self {
    case .all: "不限时间"
    case .day: "最近 24 小时"
    case .week: "最近 7 天"
    case .month: "最近 30 天"
    }
  }

  var interval: TimeInterval? {
    switch self {
    case .all: nil
    case .day: 86_400
    case .week: 7 * 86_400
    case .month: 30 * 86_400
    }
  }
}

private struct ClipboardHistoryView: View {
  @ObservedObject var model: ClipboardController
  @ObservedObject var selection: ClipboardPanelSelection
  let imageCache: ClipboardImageCache
  let appCache: ClipboardAppMetadataCache
  let onCopy: (UUID) -> Void
  let onClear: () -> Void
  let onClose: () -> Void
  let onOpenEditor: (ClipboardPanelEditor.Mode) -> Void
  let onCloseEditor: () -> Void
  let canUseEditorControls: () -> Bool
  let onAction: (ClipboardHistoryAction, ClipboardEntry?) -> Void
  let onCloseActionPage: () -> Void
  let onCloseCommandPalette: () -> Void
  let onExecutePaletteCommand: (ClipboardCommandPaletteItem) -> Void
  let onPasteTransformedFromQueue: (ClipboardEntry, String) -> Void
  let onAnnounce: (String) -> Void
  let onOpenSettings: () -> Void
  let onOpenLocalLLMSettings: (() -> Void)?
  let onOpenQuickCommand: (() -> Void)?
  let localLLM: LocalLLMController?
  let canHandoff: Bool

  @Environment(\.devPilotPalette) private var palette
  @State private var captureRetryCooldown = false

  var body: some View {
    let selectedEntry = selection.entries.first { $0.id == selection.id }
    let showsUndoToast: Bool = {
      guard model.undoBanner != nil, selection.editor == nil, !selection.commandPaletteOpen
      else { return false }
      if case .smartOrganize = selection.actionPage { return false }
      return true
    }()
    let showsBottomStatus =
      selection.isResolvingQueuedImage || selection.actionError(model.operationStatus) != nil
    let undoToastBottomPadding: CGFloat = showsBottomStatus ? 120 : 68
    Group {
      if let editor = selection.editor {
        ClipboardPanelEditorView(
          editor: editor, model: model, selection: selection, onClose: onCloseEditor,
          canUseControls: canUseEditorControls
        )
        .id(editor.id)
      } else if let page = selection.actionPage {
        ClipboardPanelActionView(
          page: page, model: model, selection: selection, appCache: appCache,
          localLLM: localLLM,
          onOpenLocalLLMSettings: onOpenLocalLLMSettings,
          onAction: { onAction($0, nil) },
          onPasteTransformedFromQueue: onPasteTransformedFromQueue,
          onAnnounce: onAnnounce,
          onBack: onCloseActionPage)
      } else {
        history
      }
    }
    .overlay(alignment: .bottom) {
      if showsUndoToast, let banner = model.undoBanner {
        DevPilotUndoToastBanner(
          message: banner.message,
          onUndo: {
            Task {
              if await model.undoLastAction() {
                onAnnounce("已撤销")
              }
            }
          },
          onDismiss: { model.dismissUndoBanner() }
        )
        .padding(.horizontal, 20)
        .padding(.bottom, undoToastBottomPadding)
        .transition(.opacity)
      }
    }
    .overlay {
      if selection.commandPaletteOpen {
        ClipboardCommandPaletteOverlay(
          model: model,
          selection: selection,
          selectedEntry: selectedEntry,
          onExecute: onExecutePaletteCommand,
          onClose: onCloseCommandPalette
        )
      }
    }
    .background(palette.window)
    .font(.system(size: 13))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.clipboard.history")
  }

  private var history: some View {
    let entries = selection.entries
    let selectedEntry = entries.first { $0.id == selection.id }
    return GeometryReader { geometry in
      let width = geometry.size.width
      let compact = width < 800
      let listWidth = width < 960 ? 312.0 : 375.0
      VStack(alignment: .leading, spacing: 0) {
        header(compact: compact, listWidth: listWidth, count: selection.total)
        // The native NSSearchField is overlaid on this space by the panel controller.
        Color.clear.frame(height: 65).accessibilityHidden(true)
        filterBar(wide: width >= 960)
        divider
        if model.captureStatus != .monitoring {
          statusRow
          divider
        }
        if entries.isEmpty && selection.isLoading {
          ProgressView()
            .controlSize(.small)
            .accessibilityLabel("正在加载剪贴板历史")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty && selection.pageFailed {
          pageRetry.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
          emptyState
        } else if compact {
          if selection.compactPreview {
            previewPane(selectedEntry, compact: true)
          } else {
            resultsList(entries, compact: true, showsHeader: geometry.size.height >= 410)
          }
        } else {
          HStack(spacing: 0) {
            resultsList(entries, compact: false).frame(width: listWidth)
            Rectangle().fill(palette.separator).frame(width: 1)
            previewPane(selectedEntry, compact: false)
          }
        }
        divider
        actionRow(selectedEntry, compact: compact)
      }
    }
    .onChange(of: entries.prefix(9).map(\.id), initial: true) { _, ids in
      selection.displayShortcuts(ids)
    }
    .task(id: selection.filters.recency) {
      guard selection.filters.recency != .all else { return }
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(30))
        if !Task.isCancelled { selection.updateRecencyReference() }
      }
    }
    .task(id: captureRetryCooldown) {
      guard captureRetryCooldown else { return }
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { captureRetryCooldown = false }
    }
  }

  private var divider: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }

  private func header(compact: Bool, listWidth: CGFloat, count: Int) -> some View {
    HStack(spacing: 12) {
      Label {
        Text("剪贴板历史")
      } icon: {
        Image(systemName: "list.clipboard").foregroundStyle(palette.accent)
      }
      .font(.system(size: 16, weight: .semibold))
      .accessibilityAddTraits(.isHeader)
      Text("\(count) 项")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.accent)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(palette.selection, in: RoundedRectangle(cornerRadius: 6))
      Spacer(minLength: 4)
      Button {
        onAction(.smartOrganize, nil)
      } label: {
        Label("AI 智能整理", systemImage: "sparkles")
          .frame(minWidth: compact ? 0 : 114)
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isHistoryBusy || model.storageFault || model.entries.isEmpty)
      .help("使用本机大模型对最近或未整理的剪贴板条目进行安全分类、标注与清理建议")
      .accessibilityIdentifier("devpilot.clipboard.smartOrganize")
      if let onOpenQuickCommand {
        Button(action: onOpenQuickCommand) {
          Label("快捷命令", systemImage: "command")
            .frame(minWidth: compact ? 0 : 110)
        }
        .buttonStyle(DevPilotButtonStyle())
      }
      Button(action: onOpenSettings) {
        Label("剪贴板设置", systemImage: "gearshape")
          .frame(minWidth: compact ? 0 : 112)
      }
      .buttonStyle(DevPilotButtonStyle())
      .accessibilityIdentifier("devpilot.clipboard.openSettings")
    }
    .padding(.leading, 94)
    .padding(.trailing, 20)
    .frame(height: 56)
    .background(alignment: .leading) {
      if !compact { palette.sidebar.frame(width: listWidth) }
    }
    .overlay(alignment: .bottom) { divider }
  }

  private func filterBar(wide: Bool) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        scopeFilters
        if wide { organizationFilters }
        Spacer(minLength: 4)
        if wide { flagFilters }
        Button("清除筛选", action: onClear)
          .buttonStyle(DevPilotButtonStyle())
          .fixedSize()
          .disabled(!selection.isFiltered)
          .accessibilityIdentifier("devpilot.clipboard.clearFilters")
      }
      if !wide {
        HStack(spacing: 8) {
          organizationFilters
          Spacer(minLength: 4)
          flagFilters
        }
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 5)
  }

  @ViewBuilder private var scopeFilters: some View {
    let selectedSource = selection.filters.sourceKey.map(sourceName)
    filterMenu(
      "来源", value: selectedSource ?? "全部来源",
      active: selectedSource != nil, id: "sourceFilter"
    ) {
      Picker("来源", selection: $selection.filters.sourceKey) {
        Text("全部来源（\(model.entries.count)）").tag(nil as String?)
        ForEach(sourceChoices, id: \.key) { choice in
          Text("\(choice.name)（\(choice.count)）").tag(Optional(choice.key))
        }
      }
      .pickerStyle(.inline)
    }
    .frame(maxWidth: 156, alignment: .leading)
    .fixedSize()

    filterMenu(
      "类型", value: selection.filters.category?.title ?? "全部类型",
      active: selection.filters.category != nil, id: "kindFilter"
    ) {
      Picker("类型", selection: $selection.filters.category) {
        Text("全部类型（\(model.entries.count)）").tag(nil as ClipboardContentCategory?)
        ForEach(ClipboardContentCategory.allCases, id: \.self) { category in
          Text("\(category.title)（\(model.usage.categories[category]?.count ?? 0)）").tag(
            Optional(category))
        }
      }
      .pickerStyle(.inline)
    }
    .fixedSize()

    filterMenu(
      "时间", value: selection.filters.recency.title,
      active: selection.filters.recency != .all, id: "timeFilter"
    ) {
      Picker("时间", selection: $selection.filters.recency) {
        ForEach(ClipboardRecency.allCases, id: \.self) { recency in
          Text(recency.title).tag(recency)
        }
      }
      .pickerStyle(.inline)
    }
    .fixedSize()
  }

  private var flagFilters: some View {
    HStack(spacing: 8) {
      Toggle("只看收藏", isOn: $selection.filters.favoritesOnly)
        .toggleStyle(ClipboardFilterToggleStyle(symbol: "star"))
        .accessibilityIdentifier("devpilot.clipboard.favoritesOnly")
      Toggle("只看固定", isOn: $selection.filters.pinnedOnly)
        .toggleStyle(ClipboardFilterToggleStyle(symbol: "pin"))
        .accessibilityIdentifier("devpilot.clipboard.pinnedOnly")
    }
    .fixedSize()
  }

  @ViewBuilder private var organizationFilters: some View {
    let groups = model.clipboardGroups
    let tags = Set(model.entries.lazy.flatMap(\.annotation.tags))
    filterMenu(
      "分组", value: selection.filters.group ?? "全部分组",
      active: selection.filters.group != nil, id: "groupFilter"
    ) {
      Picker("分组", selection: $selection.filters.group) {
        Text("全部分组").tag(nil as String?)
        ForEach(filterValues(groups, selected: selection.filters.group), id: \.self) { name in
          Text(verbatim: name).tag(Optional(name))
        }
      }
      .pickerStyle(.inline)
      if !groups.isEmpty {
        Divider()
        Menu("管理分组") {
          ForEach(groups, id: \.self) { name in
            Button {
              let members = model.entries.filter { $0.annotation.group == name }
              guard !members.isEmpty else { return }
              onOpenEditor(.group(name, members: members))
            } label: {
              Text(verbatim: name)
            }
            .accessibilityIdentifier("devpilot.clipboard.editGroup.\(name)")
          }
        }
        .disabled(model.isHistoryBusy || model.storageFault)
        .accessibilityIdentifier("devpilot.clipboard.manageGroups")
      }
    }
    .frame(maxWidth: 125, alignment: .leading)
    .fixedSize()

    filterMenu(
      "标签", value: selection.filters.tag ?? "全部标签",
      active: selection.filters.tag != nil, id: "tagFilter"
    ) {
      Picker("标签", selection: $selection.filters.tag) {
        Text("全部标签").tag(nil as String?)
        ForEach(filterValues(tags, selected: selection.filters.tag), id: \.self) { tag in
          Text(verbatim: tag).tag(Optional(tag))
        }
      }
      .pickerStyle(.inline)
    }
    .frame(maxWidth: 125, alignment: .leading)
    .fixedSize()
  }

  private func filterValues(_ values: some Sequence<String>, selected: String?) -> [String] {
    var choices = Set(values)
    if let selected { choices.insert(selected) }
    return choices.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  private func filterMenu<Options: View>(
    _ title: String, value: String, active: Bool, id: String,
    @ViewBuilder options: () -> Options
  ) -> some View {
    Menu(content: options) {
      Text(verbatim: value)
        .lineLimit(1)
        .foregroundStyle(active ? palette.accent : palette.sub)
    }
    .menuStyle(.borderlessButton)
    .help("\(title)筛选：\(value)")
    .accessibilityLabel("\(title)筛选")
    .accessibilityValue(value)
    .accessibilityIdentifier("devpilot.clipboard.\(id)")
  }

  private var sourceChoices: [(key: String, name: String, count: Int)] {
    var counts = model.usage.sources.mapValues(\.count)
    let unknownCount = counts.removeValue(forKey: "") ?? 0
    if let key = selection.filters.sourceKey, !key.isEmpty, counts[key] == nil { counts[key] = 0 }

    let names = counts.keys.map { (key: $0, name: sourceName($0)) }
    let repeatedNames = Dictionary(grouping: names, by: { $0.name.lowercased() })
    let sorted = names.map { key, name in
      (
        key: key,
        name: repeatedNames[name.lowercased()]?.count == 1 ? name : "\(name) · \(key)",
        count: counts[key, default: 0]
      )
    }.sorted { a, b in
      let order = a.name.localizedStandardCompare(b.name)
      return order == .orderedSame ? a.key < b.key : order == .orderedAscending
    }
    return sorted + [("", sourceName(""), unknownCount)]
  }

  private func sourceName(_ key: String) -> String {
    key.isEmpty ? "未知来源" : appCache.displayName(for: key) ?? key
  }

  private var statusRow: some View {
    HStack {
      Label(model.captureStatusMessage, systemImage: "info.circle")
        .foregroundStyle(palette.sub)
      Spacer(minLength: 4)
      switch model.captureStatus {
      case .paused:
        Button("恢复采集", action: model.retryCapture)
      case .permissionDenied, .readUnavailable:
        Button("系统设置", action: model.openPermissionSettings)
        Button("重试") {
          captureRetryCooldown = true
          model.retryCapture()
        }
        .disabled(captureRetryCooldown)
      case .disabled, .sessionUnavailable, .storageUnavailable, .settingsUnavailable, .monitoring:
        EmptyView()
      }
    }
    .font(.system(size: 12))
    .padding(.horizontal, 20)
    .padding(.vertical, 5)
    .accessibilityIdentifier("devpilot.clipboard.captureStatus")
  }

  private var emptyState: some View {
    let isUnfiltered = !selection.isFiltered
    return VStack(spacing: 9) {
      Image(systemName: isUnfiltered ? "list.clipboard" : "magnifyingglass")
        .font(.system(size: 27)).foregroundStyle(palette.muted)
      Text(isUnfiltered ? "还没有剪贴板历史" : "没有匹配的历史")
        .font(DevPilotTypography.sectionTitle)
      if isUnfiltered, model.captureStatus == .disabled {
        Text("可在设置中启用历史采集。").foregroundStyle(palette.sub)
      } else if !isUnfiltered {
        Button("查看全部记录", action: onClear)
          .buttonStyle(DevPilotButtonStyle())
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("devpilot.clipboard.empty")
  }

  private func resultsList(_ entries: [ClipboardEntry], compact: Bool, showsHeader: Bool = true)
    -> some View
  {
    VStack(spacing: 0) {
      if showsHeader {
        HStack {
          Text(selection.filters.pinnedOnly ? "固定记录" : "最近复制")
            .fontWeight(.semibold)
          Spacer()
          Text("按时间排序")
        }
        .font(.system(size: 12)).foregroundStyle(palette.muted)
        .padding(.horizontal, 22)
        .frame(height: 46)
      }

      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { entry in
              row(entry, compact: compact).id(entry.id)
            }
            if selection.pageFailed {
              pageRetry.frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if entries.count < selection.total {
              if selection.isLoading {
                ProgressView()
                  .controlSize(.small)
                  .accessibilityLabel("正在加载更多历史")
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 12)
              } else {
                Color.clear
                  .frame(height: 1)
                  .accessibilityHidden(true)
                  .task(id: entries.count) { selection.requestMore(after: entries.count) }
              }
            }
          }
          .padding(.horizontal, 12)
        }
        .defaultScrollAnchor(.top)
        .onChange(of: selection.id, initial: true) { _, id in
          if let id, id != entries.first?.id {
            reader.scrollTo(id)
          } else if let id {
            reader.scrollTo(id, anchor: .top)
          }
        }
        .accessibilityIdentifier("devpilot.clipboard.results")
      }
    }
    .background(palette.list)
  }

  private var pageRetry: some View {
    Button("重试加载历史", action: selection.retry)
      .buttonStyle(DevPilotButtonStyle())
  }

  private func row(_ entry: ClipboardEntry, compact: Bool) -> some View {
    let isSelected = selection.id == entry.id
    return Button {
      selection.select(entry.id, showCompactPreview: compact)
    } label: {
      HStack(spacing: 14) {
        rowSourceIcon(for: entry)
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: ClipboardPanelDisplayTitle.title(for: entry))
            .font(.system(size: 14.5, weight: .semibold))
            .lineLimit(1)
          rowMetadataSubtitle(for: entry)
        }
        Spacer(minLength: 4)
        if entry.annotation.isFavorite {
          Image(systemName: "star.fill")
            .font(.system(size: 13))
            .foregroundStyle(palette.warning)
            .accessibilityLabel("已收藏")
        }
        if entry.isPinned {
          Image(systemName: "pin")
            .font(.system(size: 13))
            .foregroundStyle(palette.accent)
            .accessibilityLabel("已固定")
        }
        if let index = selection.shortcutIndex(for: entry.id) {
          DevPilotKeycap(title: "⌘\(index + 1)")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12)
      .frame(height: 58)
      .background(
        isSelected ? palette.selection : .clear, in: RoundedRectangle(cornerRadius: 10)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(isSelected ? palette.primary.opacity(0.55) : .clear)
          .allowsHitTesting(false)
      }
      .contentShape(Rectangle())
    }
    .frame(height: 62)
    .buttonStyle(.plain)
    .simultaneousGesture(
      TapGesture(count: 2).onEnded {
        onCopy(entry.id)
      }
    )
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityHint("选中以预览，双击或按回车复制")
    .accessibilityIdentifier("devpilot.clipboard.entry.\(entry.id.uuidString)")
  }

  @ViewBuilder
  private func rowSourceIcon(for entry: ClipboardEntry) -> some View {
    if entry.kind == .image {
      ClipboardRenderedImage(entry: entry, model: model, cache: imageCache, rendition: .thumbnail) {
        state in
        switch state {
        case .ready(let thumbnail):
          Image(nsImage: thumbnail)
            .resizable()
            .interpolation(.medium)
            .aspectRatio(contentMode: .fill)
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .loading:
          rowGlyph("photo", color: palette.raised)
        case .failed:
          rowGlyph("photo.badge.exclamationmark", color: palette.raised)
            .accessibilityLabel("无法预览缩略图")
        }
      }
    } else {
      rowGlyph("doc.text", color: palette.primary)
    }
  }

  private func rowGlyph(_ symbol: String, color: Color) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(color == palette.raised ? palette.sub : .white)
      .frame(width: 36, height: 36)
      .background(color.gradient, in: RoundedRectangle(cornerRadius: 8))
  }

  private func rowMetadataSubtitle(for entry: ClipboardEntry) -> some View {
    HStack(spacing: 5) {
      if let source = appCache.displayName(for: entry.sourceBundleID) ?? entry.sourceBundleID {
        Text(verbatim: source).lineLimit(1)
        Text("·")
      }
      Text(entry.copiedAt, style: .relative)
    }
    .font(.system(size: 12)).foregroundStyle(palette.muted)
  }

  @ViewBuilder
  private func previewPane(_ entry: ClipboardEntry?, compact: Bool) -> some View {
    if let entry {
      GeometryReader { geometry in
        let preview = ClipboardHistoryPreview(
          entry: entry, imageCache: imageCache, appCache: appCache, model: model,
          showRaw: $selection.showRaw, onBack: compact ? { selection.compactPreview = false } : nil,
          onViewRecognizedText: { onOpenEditor(.recognizedText(entry.id)) }
        )
        if geometry.size.height < 250 {
          ScrollView { preview.frame(height: 285) }
        } else {
          preview
        }
      }
      .id(entry.id)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func actionRow(_ entry: ClipboardEntry?, compact: Bool) -> some View {
    VStack(spacing: 0) {
      if selection.isResolvingQueuedImage {
        ProgressView("读取队首原图…")
          .controlSize(.small)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding([.horizontal, .top], 20)
      } else if let message = selection.actionError(model.operationStatus) {
        Label(message, systemImage: "exclamationmark.circle")
          .foregroundStyle(palette.warning).lineLimit(2)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.top, 8)
          .accessibilityIdentifier("devpilot.clipboard.operationStatus")
      }
      HStack(spacing: compact ? 8 : 12) {
        HStack(spacing: 9) {
          if !compact {
            Label("选择", systemImage: "arrow.up.arrow.down")
          }
          if !compact || model.pendingPasteID == nil {
            Label("复制", systemImage: "return")
          }
          if !compact {
            DevPilotKeycap(title: "⌘1–9")
            Text("快速复制")
          }
          Button(action: onClose) {
            HStack(spacing: 5) {
              DevPilotKeycap(title: "Esc")
              Text("关闭")
            }
          }
          .buttonStyle(.plain)
        }
        .foregroundStyle(palette.muted)
        .font(.system(size: 12))
        .fixedSize()
        Spacer(minLength: 0)
        actionMenu(entry, compact: compact)
        if let entry {
          historyEntryActions(entry, compact: compact)
        }
      }
      .padding(.horizontal, 20)
      .frame(height: 58)
    }
  }

  @ViewBuilder private func historyEntryActions(_ entry: ClipboardEntry, compact: Bool) -> some View
  {
    let isFavorite = entry.annotation.isFavorite
    let favoriteLabel = isFavorite ? "取消收藏" : "收藏"
    Button {
      var annotation = entry.annotation
      annotation.isFavorite.toggle()
      Task { await model.updateAnnotation(annotation, for: entry) }
    } label: {
      Image(systemName: isFavorite ? "star.fill" : "star")
        .foregroundStyle(isFavorite ? palette.warning : palette.text)
    }
    .buttonStyle(DevPilotButtonStyle())
    .disabled(model.isHistoryBusy || model.storageFault)
    .help(favoriteLabel)
    .accessibilityLabel(favoriteLabel)
    .accessibilityValue(isFavorite ? "已收藏" : "未收藏")
    .accessibilityIdentifier("devpilot.clipboard.favorite")

    Button {
      onOpenEditor(.organize(entry))
    } label: {
      Label("整理", systemImage: "tag")
    }
    .buttonStyle(DevPilotButtonStyle())
    .disabled(model.isHistoryBusy || model.storageFault)
    .accessibilityIdentifier("devpilot.clipboard.organize")

    Menu {
      Button(entry.isPinned ? "取消固定" : "固定") {
        Task { await model.setPinned(!entry.isPinned, id: entry.id) }
      }
      if model.settings.storageMode == .disk, !entry.isPersisted {
        Button("保存到本机") { Task { await model.saveToDisk(id: entry.id) } }
      }
      Button("删除此条", role: .destructive) { Task { await model.delete(id: entry.id) } }
    } label: {
      Image(systemName: "ellipsis.circle")
    }
    .fixedSize()
    .disabled(model.isHistoryBusy)
    .accessibilityLabel("管理所选历史")
    .accessibilityIdentifier("devpilot.clipboard.manage")

    if entry.isPinned, !compact {
      Button {
        Task { await model.setPinned(false, id: entry.id) }
      } label: {
        Label("取消固定", systemImage: "pin.slash").frame(minWidth: 100)
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isHistoryBusy)
    }

    Button {
      onCopy(entry.id)
    } label: {
      Label("复制", systemImage: "document.on.document").frame(minWidth: compact ? 0 : 71)
    }
    .buttonStyle(DevPilotButtonStyle(prominent: true))
    .disabled(model.isHistoryBusy)
    .help("复制原始内容")
    .accessibilityIdentifier("devpilot.clipboard.copy")
  }

  private func actionMenu(_ entry: ClipboardEntry?, compact: Bool) -> some View {
    let hasText = entry.map { $0.kind == .text || !$0.annotation.ocrText.isEmpty } ?? false
    let isQueued = entry.map { model.pasteQueue.contains($0.id) } ?? false
    let count = model.pasteQueue.count
    let hasPendingPaste = model.pendingPasteID != nil
    return Menu {
      actionItem("粘贴纯文本", symbol: "text.alignleft", action: .pastePlain, entry: entry)
        .disabled(!hasText)
      actionItem("复制纯文本", symbol: "doc.on.doc", action: .copyPlain, entry: entry)
        .disabled(!hasText)
      actionItem("转换文本…", symbol: "textformat", action: .transform, entry: entry)
        .disabled(!hasText)
      Divider()
      actionItem(
        isQueued ? "移出粘贴队列" : "加入粘贴队列",
        symbol: isQueued ? "minus.circle" : "plus.circle", action: .toggleQueue, entry: entry
      )
      .disabled(entry == nil)
      if hasPendingPaste {
        actionItem("查看待确认的粘贴…", symbol: "clock", action: .showQueue)
      } else {
        actionItem("查看粘贴队列（\(count)）", symbol: "list.number", action: .showQueue)
        actionItem("粘贴下一条", symbol: "arrow.right.doc.on.clipboard", action: .pasteNext)
          .disabled(count == 0)
        actionItem("复制下一条", symbol: "doc.on.doc", action: .copyNext)
          .disabled(count == 0)
      }
      if canHandoff {
        Divider()
        actionItem(
          "交给工作流…", symbol: "point.3.connected.trianglepath.dotted", action: .workflow,
          entry: entry
        )
        .disabled(!hasText)
        actionItem("交给 AI Bot…", symbol: "sparkles", action: .bot, entry: entry)
          .disabled(!hasText)
      }
    } label: {
      if hasPendingPaste {
        Label("待确认", systemImage: "clock")
      } else {
        Label(count == 0 || compact ? "操作" : "操作（\(count)）", systemImage: "bolt")
      }
    }
    .fixedSize()
    .disabled(model.isHistoryBusy)
    .help("纯文本、连续粘贴和内容转换")
    .accessibilityLabel("剪贴板操作")
    .accessibilityValue(
      hasPendingPaste
        ? "剪贴板操作，粘贴待确认，队列有 \(count) 条"
        : count == 0 ? "剪贴板操作，队列为空" : "剪贴板操作，队列有 \(count) 条"
    )
    .accessibilityIdentifier("devpilot.clipboard.actions")
  }

  private func actionItem(
    _ title: String, symbol: String, action: ClipboardHistoryAction, entry: ClipboardEntry? = nil
  ) -> some View {
    Button {
      onAction(action, entry)
    } label: {
      Label(
        action.keyboardHint.map { "\(title)    \($0)" } ?? title,
        systemImage: symbol)
    }
  }
}

private enum ClipboardSplitDelimiterChoice: String, CaseIterable, Identifiable {
  case newline
  case comma
  case semicolon
  case tab
  case custom

  var id: Self { self }

  var title: String {
    switch self {
    case .newline: "换行"
    case .comma: "逗号"
    case .semicolon: "分号"
    case .tab: "Tab"
    case .custom: "自定义"
    }
  }

  func delimiter(customText: String) -> ClipboardSplitDelimiter {
    switch self {
    case .newline: .newline
    case .comma: .comma
    case .semicolon: .semicolon
    case .tab: .tab
    case .custom: .custom(customText)
    }
  }
}

private enum ClipboardTransformMode: String, CaseIterable, Identifiable {
  case single
  case recipe

  var id: Self { self }

  var title: String {
    switch self {
    case .single: "单步转换"
    case .recipe: "组合配方"
    }
  }
}

private struct ClipboardPanelActionView: View {
  let page: ClipboardPanelActionPage
  @ObservedObject var model: ClipboardController
  @ObservedObject var selection: ClipboardPanelSelection
  let appCache: ClipboardAppMetadataCache
  let localLLM: LocalLLMController?
  let onOpenLocalLLMSettings: (() -> Void)?
  let onAction: (ClipboardHistoryAction) -> Void
  let onPasteTransformedFromQueue: (ClipboardEntry, String) -> Void
  let onAnnounce: (String) -> Void
  let onBack: () -> Void

  @Environment(\.devPilotPalette) private var palette
  @State private var transformation = ClipboardTextTransform.trim
  @State private var transformMode: ClipboardTransformMode = .single
  @State private var selectedPresetID: String?
  @State private var recipeSteps: [ClipboardTransformStep] = [
    .text(.trim),
    .text(.collapseBlankLines),
  ]
  @State private var stepToAdd = ClipboardTextTransform.trim

  @State private var showSplitter = false
  @State private var splitInput = ""
  @State private var splitDelimiterChoice: ClipboardSplitDelimiterChoice = .newline
  @State private var splitCustomDelimiter = "|"
  @State private var splitTrimWhitespace = true
  @State private var headRecipeID = ""

  private var pageIcon: String {
    switch page {
    case .queue: "list.number"
    case .transform: "textformat"
    case .smartOrganize: "sparkles"
    }
  }

  private var pageTitle: String {
    switch page {
    case .queue: "连续粘贴队列"
    case .transform: "文本转换预览"
    case .smartOrganize: "AI 智能整理"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: pageIcon)
          .foregroundStyle(palette.accent)
        Text(pageTitle)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Button(action: onBack) {
          HStack(spacing: 6) {
            DevPilotKeycap(title: "Esc")
            Text("返回历史")
          }
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.clipboard.actionBack")
      }
      .font(.system(size: 16, weight: .semibold))
      .padding(.leading, 94)
      .padding(.trailing, 20)
      .frame(height: 56)
      Rectangle().fill(palette.separator).frame(height: 1)

      switch page {
      case .queue:
        queue
      case .transform(let entry, let text):
        transform(entry, text: text)
      case .smartOrganize:
        ClipboardSmartOrganizeView(
          model: model,
          localLLM: localLLM,
          onOpenLocalLLMSettings: onOpenLocalLLMSettings,
          onClose: onBack
        )
      }
    }
    .onAppear {
      if case .queue = page, selection.openQueueWithSplitter {
        showSplitter = true
        selection.openQueueWithSplitter = false
        if splitInput.isEmpty, let prefill = selectedEntryTextForSplit() {
          splitInput = prefill
        }
      }
      if case .transform = page, let initialRecipe = selection.initialRecipe {
        transformMode = .recipe
        selectedPresetID = initialRecipe.id
        recipeSteps = initialRecipe.steps
        selection.initialRecipe = nil
      }
    }
  }

  private func selectedEntryTextForSplit() -> String? {
    guard let id = selection.id,
      let entry = model.entries.first(where: { $0.id == id })
    else { return nil }
    let text = entry.kind == .text ? entry.text : entry.annotation.ocrText
    return text.isEmpty ? nil : text
  }

  private func queueHeadText(entries: [UUID: ClipboardEntry]) -> String? {
    guard let head = model.pasteQueueItems.first else { return nil }
    switch head {
    case .entry(let id, _):
      guard let entry = entries[id] else { return nil }
      let text = entry.kind == .text ? entry.text : entry.annotation.ocrText
      return text.isEmpty ? nil : text
    case .textSlice(_, let text, _):
      return text.isEmpty ? nil : text
    }
  }

  private var queue: some View {
    let items = model.pasteQueueItems
    let pendingID = model.pendingPasteID
    let entries = Dictionary(uniqueKeysWithValues: model.entries.map { ($0.id, $0) })
    let headText = queueHeadText(entries: entries)
    return VStack(spacing: 0) {
      HStack(spacing: 8) {
        Text("\(items.count) 项待粘贴")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        Spacer(minLength: 8)
        if items.count > 1 {
          Button {
            model.skipPasteHead()
          } label: {
            Label("跳过", systemImage: "forward.end")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(model.isHistoryBusy)
          .accessibilityIdentifier("devpilot.clipboard.queueSkip")

          Button {
            model.reversePasteQueue()
          } label: {
            Label("反转队列", systemImage: "arrow.up.arrow.down")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(model.isHistoryBusy)
          .accessibilityIdentifier("devpilot.clipboard.queueReverse")
        }
        Button {
          showSplitter.toggle()
          if showSplitter, splitInput.isEmpty, let prefill = selectedEntryTextForSplit() {
            splitInput = prefill
          }
        } label: {
          Label("拆分文本入队", systemImage: showSplitter ? "chevron.up" : "scissors")
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .accessibilityIdentifier("devpilot.clipboard.queueSplitToggle")
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
      Rectangle().fill(palette.separator).frame(height: 1)

      if showSplitter {
        queueSplitterSection
        Rectangle().fill(palette.separator).frame(height: 1)
      }

      if pendingID != nil {
        Label(
          "已发送粘贴请求。请在目标应用看到内容后确认，或重试本条。",
          systemImage: "clock"
        )
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.warning)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .accessibilityIdentifier("devpilot.clipboard.pendingPaste")
      }
      if items.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "list.bullet.clipboard").font(.system(size: 26))
            .foregroundStyle(palette.muted)
            .accessibilityHidden(true)
          Text("队列为空").font(DevPilotTypography.sectionTitle)
          Text("在历史的操作菜单中加入条目，或点击右上角“拆分文本入队”。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          VStack(spacing: 12) {
            LazyVStack(spacing: 6) {
              ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                queueRow(
                  index: index,
                  total: items.count,
                  item: item,
                  entry: {
                    if case .entry(let id, _) = item { return entries[id] }
                    return nil
                  }(),
                  isPending: item.id == pendingID
                )
              }
            }
            if let headText {
              queueHeadRecipePreview(headText: headText, headItem: items[0], entries: entries)
            }
          }
          .padding(20)
        }
      }
      actionStatus
      footer {
        Button("清空队列", role: .destructive) { onAction(.clearQueue) }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(items.isEmpty || model.isHistoryBusy)
        Spacer()
        if let pendingID {
          pendingQueueActions(pendingID)
        } else {
          Button {
            onAction(.copyNext)
          } label: {
            Label("复制下一条", systemImage: "doc.on.doc")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(items.isEmpty || model.isHistoryBusy)
          .help("复制队首，返回原应用后可手动粘贴（⌥⌘C）")
          .accessibilityIdentifier("devpilot.clipboard.copyNext")
          Button {
            onAction(.pasteNext)
          } label: {
            Label("粘贴下一条", systemImage: "arrow.right.doc.on.clipboard")
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(items.isEmpty || model.isHistoryBusy)
          .help("向原应用发送一次粘贴请求（⌥⌘V）")
          .accessibilityIdentifier("devpilot.clipboard.pasteNext")
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.clipboard.pasteQueue")
  }

  private var queueSplitterSection: some View {
    let delimiter = splitDelimiterChoice.delimiter(customText: splitCustomDelimiter)
    let remaining = max(0, 50 - model.pasteQueueItems.count)
    let preview = ClipboardQueueSplitter.split(
      splitInput,
      delimiter: delimiter,
      maxItems: remaining,
      trimWhitespace: splitTrimWhitespace)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Text("拆分文本入队")
          .font(DevPilotTypography.rowTitle)
        Spacer()
        if let prefill = selectedEntryTextForSplit() {
          Button("填入所选条目") {
            splitInput = prefill
          }
          .buttonStyle(DevPilotButtonStyle())
        }
      }
      TextEditor(text: $splitInput)
        .font(DevPilotTypography.mono)
        .scrollContentBackground(.hidden)
        .padding(6)
        .frame(height: 76)
        .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8)
            .strokeBorder(palette.separator, lineWidth: 1)
            .allowsHitTesting(false)
        }
        .accessibilityLabel("待拆分文本")
        .accessibilityIdentifier("devpilot.clipboard.queueSplitInput")

      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          splitControls(delimiter: delimiter, preview: preview)
        }
        VStack(alignment: .leading, spacing: 8) {
          splitControls(delimiter: delimiter, preview: preview)
        }
      }

      if let preview {
        HStack(spacing: 10) {
          Text("预览：将加入 \(preview.segments.count) 项")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(preview.segments.isEmpty ? palette.warning : palette.accent)
          if preview.skippedEmptyCount > 0 {
            Text("跳过空项 \(preview.skippedEmptyCount)")
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.muted)
          }
          if preview.skippedSecretCount > 0 {
            ClipboardContrastBadge(
              text: "跳过敏感 \(preview.skippedSecretCount)",
              systemImage: "shield.lefthalf.filled",
              color: palette.warning)
          }
          if preview.truncatedCount > 0 {
            Text("超出截断 \(preview.truncatedCount)")
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.warning)
          }
          Spacer()
        }
      } else if !splitInput.isEmpty {
        Text("无法拆分当前文本（检查长度限制 64 KiB 或自定义分隔符）。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
    .background(palette.panel)
    .accessibilityIdentifier("devpilot.clipboard.queueSplitter")
  }

  @ViewBuilder
  private func splitControls(
    delimiter: ClipboardSplitDelimiter,
    preview: ClipboardSplitResult?
  ) -> some View {
    HStack(spacing: 8) {
      Text("分隔符")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
      Picker("分隔符", selection: $splitDelimiterChoice) {
        ForEach(ClipboardSplitDelimiterChoice.allCases) { choice in
          Text(choice.title).tag(choice)
        }
      }
      .pickerStyle(.menu)
      .labelsHidden()
      .frame(width: 112)
      if splitDelimiterChoice == .custom {
        TextField("分隔符", text: $splitCustomDelimiter)
          .textFieldStyle(.roundedBorder)
          .font(DevPilotTypography.monoSmall)
          .frame(width: 80)
      }
    }
    HStack(spacing: 8) {
      Text("去除空白")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
      Toggle("去除空白", isOn: $splitTrimWhitespace)
        .toggleStyle(.switch)
        .labelsHidden()
        .tint(palette.primary)
    }
    Spacer(minLength: 4)
    Button("加入队列") {
      if let result = model.splitTextIntoPasteQueue(
        splitInput, delimiter: delimiter, sourceLabel: "文本拆分",
        trimWhitespace: splitTrimWhitespace),
        !result.segments.isEmpty
      {
        splitInput = ""
        showSplitter = false
        onAnnounce("已加入 \(result.segments.count) 项")
      }
    }
    .buttonStyle(DevPilotButtonStyle(prominent: true))
    .disabled((preview?.segments.isEmpty ?? true) || model.isHistoryBusy)
    .accessibilityIdentifier("devpilot.clipboard.queueSplitCommit")
  }

  private func queueHeadRecipePreview(
    headText: String,
    headItem: ClipboardPasteQueueItem,
    entries: [UUID: ClipboardEntry]
  ) -> some View {
    let selectedRecipe = ClipboardTransformRecipe.builtIn.first { $0.id == headRecipeID }
    let applied = selectedRecipe.map { recipe in Result { try recipe.apply(to: headText) } }
    let transformedText = applied.flatMap { try? $0.get() }
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Image(systemName: "wand.and.stars")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(palette.accent)
          .accessibilityHidden(true)
        Text("队首配方预览（只读）")
          .font(DevPilotTypography.rowTitle)
        Spacer()
        Picker("队首配方", selection: $headRecipeID) {
          Text("不使用配方").tag("")
          ForEach(ClipboardTransformRecipe.builtIn) { recipe in
            Text(recipe.name).tag(recipe.id)
          }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 196)
        .accessibilityIdentifier("devpilot.clipboard.queueHeadRecipePicker")
      }
      if let applied {
        switch applied {
        case .success(let output):
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
              diffBox(title: "原文（\(headText.utf8.count) 字节）", text: headText, accent: palette.muted)
              Image(systemName: "arrow.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.muted)
                .padding(.top, 26)
                .accessibilityHidden(true)
              diffBox(title: "转换后（\(output.utf8.count) 字节）", text: output, accent: palette.accent)
            }
            VStack(alignment: .leading, spacing: 8) {
              diffBox(title: "原文（\(headText.utf8.count) 字节）", text: headText, accent: palette.muted)
              diffBox(title: "转换后（\(output.utf8.count) 字节）", text: output, accent: palette.accent)
            }
          }
          HStack(spacing: 8) {
            Text("不修改原始历史条目。")
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.muted)
            Spacer()
            Button("复制转换结果") {
              if model.copyTransformedText(output, statusMessage: "已复制转换结果。") {
                onAnnounce("已复制转换结果")
              }
            }
            .buttonStyle(DevPilotButtonStyle())
            .accessibilityIdentifier("devpilot.clipboard.queueHeadCopyTransformed")
            if case .entry(let id, _) = headItem, let entry = entries[id],
              let transformed = transformedText
            {
              Button("粘贴转换结果") {
                onPasteTransformedFromQueue(entry, transformed)
              }
              .buttonStyle(DevPilotButtonStyle(prominent: true))
              .disabled(model.isHistoryBusy)
              .help("向原应用发送一次转换后文本的粘贴请求，不修改历史条目")
              .accessibilityIdentifier("devpilot.clipboard.queueHeadPasteTransformed")
            }
          }
        case .failure(let error):
          Label(
            (error as? LocalizedError)?.errorDescription ?? "无法对该队首应用所选配方。",
            systemImage: "exclamationmark.circle"
          )
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private func diffBox(title: String, text: String, accent: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(accent)
      Text(verbatim: text)
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(palette.text)
        .lineLimit(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(palette.well, in: RoundedRectangle(cornerRadius: 6))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func pendingQueueActions(_ id: UUID) -> some View {
    Button("复制本条") { onAction(.copyPendingPaste(id)) }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isHistoryBusy || selection.isResolvingQueuedImage)
      .help("复制本条并将它移出队列，返回原应用后手动粘贴")
      .accessibilityIdentifier("devpilot.clipboard.copyPendingPaste")
    Button("重试本条") { onAction(.retryQueuedPaste(id)) }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isHistoryBusy || selection.isResolvingQueuedImage)
      .help("重新发送本条的粘贴请求")
      .accessibilityIdentifier("devpilot.clipboard.retryQueuedPaste")
    Button("确认已粘贴") { onAction(.confirmQueuedPaste(id)) }
      .buttonStyle(DevPilotButtonStyle(prominent: true))
      .disabled(model.isHistoryBusy)
      .help("完成本条，并在队列中显示下一条")
      .accessibilityIdentifier("devpilot.clipboard.confirmQueuedPaste")
  }

  private func queueRow(
    index: Int,
    total: Int,
    item: ClipboardPasteQueueItem,
    entry: ClipboardEntry?,
    isPending: Bool
  ) -> some View {
    HStack(spacing: 10) {
      Text("\(index + 1)")
        .font(DevPilotTypography.monoSmall)
        .monospacedDigit()
        .foregroundStyle(palette.muted)
        .frame(width: 22)

      switch item {
      case .entry:
        if let icon = appCache.icon(for: entry?.sourceBundleID) {
          Image(nsImage: icon)
            .resizable()
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
        } else {
          Image(systemName: entry?.kind == .image ? "photo" : "doc.text")
            .foregroundStyle(palette.accent)
            .frame(width: 20)
            .accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: entry.map(ClipboardPanelDisplayTitle.title(for:)) ?? "条目已不可用")
              .font(DevPilotTypography.rowTitle)
              .lineLimit(1)
            if entry?.isPinned == true {
              Image(systemName: "pin.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.accent)
                .accessibilityLabel("已固定")
            }
          }
          if let bundleID = entry?.sourceBundleID {
            let sourceName = appCache.displayName(for: bundleID) ?? bundleID
            Text(verbatim: sourceName)
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.muted)
              .lineLimit(1)
          }
        }
      case .textSlice(_, let text, let sourceLabel):
        Image(systemName: "scissors")
          .foregroundStyle(palette.accent)
          .frame(width: 20)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: text.replacingOccurrences(of: "\n", with: " "))
            .font(DevPilotTypography.rowTitle)
            .lineLimit(1)
          ClipboardContrastBadge(
            text: sourceLabel,
            systemImage: "text.badge.plus",
            color: palette.accent)
        }
      }

      Spacer(minLength: 8)
      if isPending {
        ClipboardContrastBadge(text: "待确认", systemImage: "clock", color: palette.warning)
      } else if index == 0 {
        ClipboardContrastBadge(text: "下一条", systemImage: "arrow.right", color: palette.accent)
      }

      HStack(spacing: 4) {
        if index > 0 {
          Button {
            model.movePasteItemToFront(item.id)
          } label: {
            Text("置顶")
              .font(DevPilotTypography.badge)
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(model.isHistoryBusy)
          .help("移至队首")
          .accessibilityLabel("置顶第 \(index + 1) 条")

          Button {
            model.movePasteItem(fromIndex: index, toIndex: index - 1)
          } label: {
            Image(systemName: "chevron.up")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(model.isHistoryBusy)
          .help("上移")
          .accessibilityLabel("上移第 \(index + 1) 条")
        }
        if index < total - 1 {
          Button {
            model.movePasteItem(fromIndex: index, toIndex: index + 1)
          } label: {
            Image(systemName: "chevron.down")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(model.isHistoryBusy)
          .help("下移")
          .accessibilityLabel("下移第 \(index + 1) 条")
        }
        Button {
          onAction(.removeQueued(item.id))
        } label: {
          Image(systemName: "xmark")
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(model.isHistoryBusy)
        .help("移出队列")
        .accessibilityLabel("移出第 \(index + 1) 条")
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(
      index == 0 ? palette.selection : palette.well, in: RoundedRectangle(cornerRadius: 8))
  }

  private func transform(_ entry: ClipboardEntry, text: String) -> some View {
    let activeRecipe = ClipboardTransformRecipe(
      id: selectedPresetID ?? "custom-session",
      name: ClipboardTransformRecipe.builtIn.first { $0.id == selectedPresetID }?.name ?? "自定义配方",
      steps: recipeSteps)
    let singleResult = Result { try transformation.apply(text) }
    let recipeResult: Result<String, Error> = Result { try activeRecipe.apply(to: text) }
    let result = transformMode == .single ? singleResult : recipeResult
    let usableResult = try? result.get()
    let cleanedURL = URLCleanerEngine.clean(text).flatMap { $0.didChange ? $0 : nil }
    return VStack(spacing: 0) {
      HStack(spacing: 12) {
        Picker("模式", selection: $transformMode) {
          ForEach(ClipboardTransformMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 196)
        .accessibilityIdentifier("devpilot.clipboard.transformMode")

        if transformMode == .single {
          Picker("转换", selection: $transformation) {
            ForEach(ClipboardTextTransform.allCases, id: \.self) { transform in
              Text(transform.title).tag(transform)
            }
          }
          .pickerStyle(.menu)
          .fixedSize()
          .accessibilityIdentifier("devpilot.clipboard.transformChoice")
        }

        Spacer()
        if let usableResult {
          Text("\(usableResult.utf8.count) 字节")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.muted)
        }
        Text(entry.kind == .image ? "来源为图片识别文字" : "来源为所选文本")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.muted)
      }
      .padding(20)

      if transformMode == .recipe {
        recipeBuilderSection
          .padding([.horizontal, .bottom], 12)
      }

      if let cleanedURL {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Label(
              "检测到 \(cleanedURL.removedParameters.count) 个跟踪参数",
              systemImage: "link.badge.plus"
            )
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.accent)
            Spacer()
            Button("复制净化链接（移除 \(cleanedURL.removedParameters.count) 个参数）") {
              onAction(.applyTransform(cleanedURL.cleaned, copyOnly: true))
            }
            .buttonStyle(DevPilotButtonStyle())
            .controlSize(.small)
            .disabled(model.isHistoryBusy)
            .accessibilityIdentifier("devpilot.clipboard.cleanURLTransform")
          }
          Text(cleanedURL.cleaned)
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.sub)
            .lineLimit(2)
            .truncationMode(.middle)
          Text("移除：\(cleanedURL.removedParameters.joined(separator: ", ")) · 常规复制（非 transient），复制前已复检敏感信息。")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.muted)
            .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.raised.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
        .padding([.horizontal, .bottom], 12)
      }
      Group {
        if let usableResult {
          ClipboardRawText(text: usableResult, monospaced: true)
            .padding(.horizontal, 14)
            .accessibilityIdentifier("devpilot.clipboard.transformResult")
        } else if case .failure(let error) = result {
          Label(
            (error as? LocalizedError)?.errorDescription ?? "无法转换，请检查源文本或选择其他转换。",
            systemImage: "exclamationmark.circle"
          )
          .font(DevPilotTypography.body)
          .foregroundStyle(palette.warning)
          .padding(16)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
      .padding([.horizontal, .bottom], 20)
      actionStatus
      footer {
        Spacer()
        Button("复制结果") {
          if let usableResult { onAction(.applyTransform(usableResult, copyOnly: true)) }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(usableResult == nil || model.isHistoryBusy)
        .accessibilityIdentifier("devpilot.clipboard.copyTransform")
        Button("粘贴结果") {
          if let usableResult { onAction(.applyTransform(usableResult, copyOnly: false)) }
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(usableResult == nil || model.isHistoryBusy)
        .accessibilityIdentifier("devpilot.clipboard.pasteTransform")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.clipboard.transform")
  }

  private var recipeBuilderSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Text("内置配方")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(ClipboardTransformRecipe.builtIn) { preset in
              Button(preset.name) {
                selectedPresetID = preset.id
                recipeSteps = preset.steps
              }
              .buttonStyle(DevPilotButtonStyle(prominent: selectedPresetID == preset.id))
            }
          }
        }
      }

      HStack(spacing: 8) {
        Text("步骤（\(recipeSteps.count)/\(ClipboardTransformRecipe.maximumSteps)）")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        Spacer()
        Picker("添加步骤", selection: $stepToAdd) {
          ForEach(ClipboardTextTransform.allCases, id: \.self) { step in
            Text(step.title).tag(step)
          }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 140)
        Button("添加文本步骤") {
          guard recipeSteps.count < ClipboardTransformRecipe.maximumSteps else { return }
          selectedPresetID = nil
          recipeSteps.append(.text(stepToAdd))
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(recipeSteps.count >= ClipboardTransformRecipe.maximumSteps)

        Button("添加净化链接") {
          guard recipeSteps.count < ClipboardTransformRecipe.maximumSteps else { return }
          selectedPresetID = nil
          recipeSteps.append(.cleanURL())
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(recipeSteps.count >= ClipboardTransformRecipe.maximumSteps)

        Button("清空") {
          selectedPresetID = nil
          recipeSteps.removeAll()
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(recipeSteps.isEmpty)
      }

      if !recipeSteps.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(Array(recipeSteps.enumerated()), id: \.offset) { index, step in
              HStack(spacing: 4) {
                Text("\(index + 1). \(step.title)")
                  .font(DevPilotTypography.badge)
                  .foregroundStyle(palette.text)
                if index > 0 {
                  Button {
                    selectedPresetID = nil
                    recipeSteps.swapAt(index, index - 1)
                  } label: {
                    Image(systemName: "arrow.left")
                      .font(.system(size: 10, weight: .semibold))
                  }
                  .buttonStyle(.plain)
                  .accessibilityLabel("前移步骤 \(index + 1)")
                }
                if index < recipeSteps.count - 1 {
                  Button {
                    selectedPresetID = nil
                    recipeSteps.swapAt(index, index + 1)
                  } label: {
                    Image(systemName: "arrow.right")
                      .font(.system(size: 10, weight: .semibold))
                  }
                  .buttonStyle(.plain)
                  .accessibilityLabel("后移步骤 \(index + 1)")
                }
                Button {
                  selectedPresetID = nil
                  recipeSteps.remove(at: index)
                } label: {
                  Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移除步骤 \(index + 1)")
              }
              .padding(.horizontal, 9)
              .padding(.vertical, 5)
              .background(palette.raised, in: RoundedRectangle(cornerRadius: 7))
              .overlay {
                RoundedRectangle(cornerRadius: 7)
                  .strokeBorder(palette.separator, lineWidth: 1)
                  .allowsHitTesting(false)
              }
            }
          }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .padding(.horizontal, 8)
    .accessibilityIdentifier("devpilot.clipboard.recipeBuilder")
  }

  @ViewBuilder private var actionStatus: some View {
    if selection.isResolvingQueuedImage {
      ProgressView("正在读取队首原图…")
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.horizontal, .bottom], 12)
    } else if let message = selection.actionError(model.operationStatus) {
      Label(message, systemImage: "exclamationmark.circle")
        .foregroundStyle(palette.warning)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.horizontal, .bottom], 20)
        .accessibilityIdentifier("devpilot.clipboard.operationStatus")
    }
  }

  private func footer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    HStack(spacing: 10, content: content)
      .padding(.horizontal, 20)
      .frame(height: 58)
      .overlay(alignment: .top) { Rectangle().fill(palette.separator).frame(height: 1) }
  }
}

extension ClipboardController {
  fileprivate var clipboardGroups: [String] {
    Set(entries.lazy.map(\.annotation.group).filter { !$0.isEmpty })
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }
}

private struct ClipboardContrastBadge: View {
  @Environment(\.devPilotPalette) private var palette
  let text: String
  let systemImage: String
  let color: Color

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: systemImage)
        .foregroundStyle(color)
        .accessibilityHidden(true)
      Text(verbatim: text)
        .foregroundStyle(palette.text)
    }
    .font(DevPilotTypography.badge)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 7))
    .overlay {
      RoundedRectangle(cornerRadius: 7)
        .strokeBorder(color.opacity(0.85), lineWidth: 1)
        .allowsHitTesting(false)
    }
    .lineLimit(1)
  }
}

private struct ClipboardPanelEditorView: View {
  let editor: ClipboardPanelEditor
  @ObservedObject var model: ClipboardController
  @ObservedObject var selection: ClipboardPanelSelection
  let onClose: () -> Void
  let canUseControls: () -> Bool

  @Environment(\.devPilotPalette) private var palette
  @FocusState private var focus: Field?
  @State private var group: String
  @State private var tags: [TagDraft]
  @State private var note: String
  @State private var confirmingDissolve = false
  @State private var error: String?

  private enum Field: Hashable {
    case group
    case tag(UUID)
    case note
  }

  private struct TagDraft: Identifiable {
    let id = UUID()
    var title: String
  }

  init(
    editor: ClipboardPanelEditor, model: ClipboardController, selection: ClipboardPanelSelection,
    onClose: @escaping () -> Void, canUseControls: @escaping () -> Bool
  ) {
    self.editor = editor
    self.model = model
    self.selection = selection
    self.onClose = onClose
    self.canUseControls = canUseControls
    switch editor.mode {
    case .organize(let entry):
      _group = State(initialValue: entry.annotation.group)
      _tags = State(initialValue: entry.annotation.tags.map { TagDraft(title: $0) })
      _note = State(initialValue: entry.annotation.note)
    case .group(let name, _):
      _group = State(initialValue: name)
      _tags = State(initialValue: [])
      _note = State(initialValue: "")
    case .recognizedText:
      _group = State(initialValue: "")
      _tags = State(initialValue: [])
      _note = State(initialValue: "")
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: symbol).foregroundStyle(palette.accent)
        Text(title).accessibilityAddTraits(.isHeader)
      }
      .font(.system(size: 17, weight: .semibold))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 94)
      .frame(height: 56)
      divider
      if case .recognizedText(let id) = editor.mode {
        recognizedText(model.entries.first { $0.id == id })
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            switch editor.mode {
            case .organize(let entry): organize(entry)
            case .group(let name, let members): editGroup(name, memberCount: members.count)
            case .recognizedText: EmptyView()
            }
          }
          .frame(maxWidth: 520, alignment: .leading)
          .padding(22)
          .frame(maxWidth: .infinity)
        }
        .disabled(selection.editorIsSaving)
      }
      if let error {
        Label(error, systemImage: "exclamationmark.circle")
          .foregroundStyle(palette.warning)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 22)
          .padding(.bottom, 8)
          .accessibilityIdentifier("devpilot.clipboard.editorError")
      }
      divider
      controls
    }
    .accessibilityIdentifier("devpilot.clipboard.editor")
    .task {
      if case .recognizedText = editor.mode { return }
      focus = .group
    }
  }

  private var title: String {
    switch editor.mode {
    case .organize: "整理剪贴板条目"
    case .group: "管理分组"
    case .recognizedText: "图片识别文字"
    }
  }

  private var symbol: String {
    switch editor.mode {
    case .organize: "tag"
    case .group: "folder"
    case .recognizedText: "text.viewfinder"
    }
  }

  private var divider: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }

  private func organize(_ entry: ClipboardEntry) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(verbatim: ClipboardPanelDisplayTitle.title(for: entry))
        .font(DevPilotTypography.sectionTitle).lineLimit(1)
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        groupField("输入现有或新分组名称")
        Menu("选择分组") {
          Button("无分组") { if canUseControls() { group = "" } }
          ForEach(model.clipboardGroups, id: \.self) { name in
            Button {
              if canUseControls() { group = name }
            } label: {
              Text(verbatim: name)
            }
          }
        }
        .fixedSize()
        .accessibilityIdentifier("devpilot.clipboard.chooseGroup")
      }
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Label("标签", systemImage: "tag")
            .font(.subheadline.weight(.semibold))
          Spacer()
          Button {
            guard canUseControls() else { return }
            let tag = TagDraft(title: "")
            tags.append(tag)
            focus = .tag(tag.id)
          } label: {
            Label("添加标签", systemImage: "plus")
          }
          .disabled(tags.count >= 16)
          .accessibilityIdentifier("devpilot.clipboard.addTag")
        }
        ForEach($tags) { $tag in
          HStack(spacing: 8) {
            TextField("标签", text: $tag.title)
              .textFieldStyle(.roundedBorder)
              .focused($focus, equals: .tag(tag.id))
              .accessibilityIdentifier("devpilot.clipboard.tagField")
            Button {
              guard canUseControls() else { return }
              let id = tag.id
              if focus == .tag(id) { focus = nil }
              tags.removeAll { $0.id == id }
            } label: {
              Image(systemName: "minus.circle").foregroundStyle(palette.sub)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(tag.title.isEmpty ? "移除标签" : "移除标签 \(tag.title)")
            .accessibilityIdentifier("devpilot.clipboard.removeTag")
          }
        }
      }
      VStack(alignment: .leading, spacing: 5) {
        Label("备注", systemImage: "note.text")
          .font(.subheadline.weight(.semibold))
        TextEditor(text: $note)
          .scrollContentBackground(.hidden)
          .padding(4)
          .frame(height: 80)
          .background(palette.well, in: RoundedRectangle(cornerRadius: 6))
          .focused($focus, equals: .note)
          .accessibilityLabel("备注")
          .accessibilityIdentifier("devpilot.clipboard.note")
      }
    }
  }

  private func editGroup(_ name: String, memberCount: Int) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(verbatim: name).font(DevPilotTypography.sectionTitle)
      if confirmingDissolve {
        Text("解散后，\(memberCount) 条记录会保留，并移出该分组。")
          .foregroundStyle(palette.sub)
      } else {
        Text("\(memberCount) 条记录").foregroundStyle(palette.sub)
        groupField("输入新的分组名称")
        Button("解散分组…", role: .destructive) {
          guard canUseControls() else { return }
          error = nil
          confirmingDissolve = true
        }
        .accessibilityIdentifier("devpilot.clipboard.dissolveGroup")
      }
    }
  }

  private func groupField(_ prompt: String) -> some View {
    TextField("分组名称", text: $group, prompt: Text(prompt))
      .textFieldStyle(.roundedBorder)
      .focused($focus, equals: .group)
      .accessibilityIdentifier("devpilot.clipboard.groupName")
  }

  @ViewBuilder
  private func recognizedText(_ entry: ClipboardEntry?) -> some View {
    if let entry, !entry.annotation.ocrText.isEmpty {
      ClipboardRawText(text: entry.annotation.ocrText, monospaced: false)
        .padding(.horizontal, 14)
        .accessibilityIdentifier("devpilot.clipboard.recognizedText")
    } else {
      Text("没有可查看的识别文字")
        .foregroundStyle(palette.sub)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var controls: some View {
    HStack(spacing: 10) {
      if selection.editorIsSaving {
        ProgressView().controlSize(.small).accessibilityLabel("正在保存")
      }
      Spacer(minLength: 0)
      switch editor.mode {
      case .organize(let entry):
        Button("取消", action: onClose)
          .accessibilityIdentifier("devpilot.clipboard.cancelEditor")
        Button("保存") { saveEntry(entry) }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(model.isHistoryBusy || model.storageFault)
          .accessibilityIdentifier("devpilot.clipboard.saveAnnotation")
      case .group(let name, let members):
        Button("取消", action: onClose)
          .accessibilityIdentifier("devpilot.clipboard.cancelEditor")
        Button(confirmingDissolve ? "确认解散" : "保存名称", role: confirmingDissolve ? .destructive : nil)
        {
          saveGroup(name, members: members)
        }
        .disabled(model.isHistoryBusy || model.storageFault)
        .accessibilityIdentifier(
          confirmingDissolve ? "devpilot.clipboard.confirmDissolve" : "devpilot.clipboard.saveGroup"
        )
      case .recognizedText(let id):
        if let entry = model.entries.first(where: { $0.id == id }),
          !entry.annotation.ocrText.isEmpty
        {
          Button("清除识别文字", role: .destructive) {
            perform(failure: "无法清除识别文字。请重试。", ocr: true) {
              await model.clearRecognizedText(for: entry)
            }
          }
          .disabled(model.isHistoryBusy || model.storageFault || model.recognizingIDs.contains(id))
          .accessibilityIdentifier("devpilot.clipboard.clearRecognizedText")
        }
        Button("完成", action: onClose)
          .accessibilityIdentifier("devpilot.clipboard.closeRecognizedText")
      }
    }
    .buttonStyle(DevPilotButtonStyle())
    .disabled(selection.editorIsSaving)
    .padding(.horizontal, 22)
    .frame(height: 56)
  }

  private func saveEntry(_ original: ClipboardEntry) {
    guard canUseControls() else { return }
    let group = group.trimmingCharacters(in: .whitespacesAndNewlines)
    let tags = tags.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard group.count <= 64, tags.allSatisfy({ $0.count <= 32 }), note.count <= 2048 else {
      error = "分组最多 64 字符，每个标签最多 32 字符，备注最多 2048 字符。"
      return
    }
    guard let current = model.entries.first(where: { $0.id == original.id }),
      current.contentHashHex == original.contentHashHex,
      current.annotation.group == original.annotation.group,
      current.annotation.tags == original.annotation.tags,
      current.annotation.note == original.annotation.note
    else {
      error = "此条目的整理信息已改变。请取消后重新打开。"
      return
    }
    var annotation = current.annotation
    annotation.group = group
    annotation.tags = tags
    annotation.note = note
    if annotation == current.annotation {
      onClose()
    } else {
      perform(failure: "无法保存整理信息。请检查内容后重试。") {
        await model.updateAnnotation(annotation, for: current)
      }
    }
  }

  private func saveGroup(_ oldName: String, members: [ClipboardEntry]) {
    guard canUseControls() else { return }
    let name = confirmingDissolve ? "" : group.trimmingCharacters(in: .whitespacesAndNewlines)
    guard confirmingDissolve || (!name.isEmpty && name.count <= 64) else {
      error = "请输入 1 至 64 字符的分组名称。"
      return
    }
    guard name != oldName else {
      onClose()
      return
    }
    perform(failure: "无法更新分组。请检查名称后重试。") {
      guard await model.renameGroup(oldName, to: name, confirming: members) else { return false }
      if selection.editor?.id == editor.id, selection.filters.group == oldName {
        selection.filters.group = name.isEmpty ? nil : name
      }
      return true
    }
  }

  private func perform(
    failure: String, ocr: Bool = false, action: @escaping @MainActor () async -> Bool
  ) {
    guard selection.editor?.id == editor.id, canUseControls() else { return }
    error = nil
    selection.editorIsSaving = true
    Task {
      guard selection.editor?.id == editor.id else { return }
      let success = await action()
      guard selection.editor?.id == editor.id else { return }
      selection.editorIsSaving = false
      if success {
        onClose()
      } else if ocr {
        error = model.ocrMessage ?? failure
      } else {
        error = model.operationStatus.flatMap { $0.isError ? $0.message : nil } ?? failure
      }
    }
  }
}

private struct ClipboardHistoryPreview: View {
  let entry: ClipboardEntry
  let imageCache: ClipboardImageCache
  let appCache: ClipboardAppMetadataCache
  @ObservedObject var model: ClipboardController
  @Binding var showRaw: Bool
  let onBack: (() -> Void)?
  let onViewRecognizedText: () -> Void

  @Environment(\.devPilotPalette) private var palette
  @State private var imageRetries = 0
  @State private var codeLanguageOverride: ClipboardCodeLanguage? = nil
  @State private var forceCodePreview = false

  private var formatName: String { ClipboardPanelDisplayTitle.format(for: entry) }

  var body: some View {
    let parsedColor = entry.kind == .text ? ClipboardColorParser.parse(entry.text) : nil
    let cleanedURL = entry.kind == .text ? URLCleanerEngine.clean(entry.text) : nil
    let detectedCodeLanguage: ClipboardCodeLanguage =
      entry.kind == .text && parsedColor == nil && cleanedURL == nil
      ? ClipboardCodeHighlighter.detectLanguage(forText: entry.text, fallbackCategory: entry.category)
      : .plainText
    let showsCodePreview =
      entry.kind == .text
      && !showRaw
      && parsedColor == nil
      && cleanedURL == nil
      && (forceCodePreview
        || codeLanguageOverride != nil
        || (detectedCodeLanguage != .plainText && detectedCodeLanguage != .markdown))
    VStack(alignment: .leading, spacing: 0) {
      toolbar
      divider
      if let parsedColor {
        ClipboardColorPreviewCard(color: parsedColor, model: model)
          .padding(.vertical, 10)
        divider
      } else if let cleanedURL {
        ClipboardLinkPreviewCard(result: cleanedURL, model: model)
          .padding(.vertical, 10)
        divider
      }
      if entry.kind == .image {
        imageContent
      } else if showsCodePreview {
        ClipboardCodePreview(
          entryID: entry.id,
          contentHashHex: entry.contentHashHex,
          text: entry.text,
          detectedLanguage: detectedCodeLanguage,
          languageOverride: $codeLanguageOverride,
          onExitCodeView:
            (detectedCodeLanguage == .plainText || detectedCodeLanguage == .markdown)
            ? {
              codeLanguageOverride = nil
              forceCodePreview = false
            }
            : nil
        )
        .accessibilityIdentifier("devpilot.clipboard.preview.text")
      } else if showRaw || formatName == "文本" {
        VStack(alignment: .leading, spacing: 0) {
          if !showRaw && parsedColor == nil && cleanedURL == nil {
            codeViewToggleBar
          }
          ClipboardRawText(text: entry.text, monospaced: showRaw)
            .accessibilityIdentifier("devpilot.clipboard.preview.text")
        }
      } else {
        VStack(alignment: .leading, spacing: 0) {
          if parsedColor == nil && cleanedURL == nil {
            codeViewToggleBar
          }
          ClipboardMarkdownPreview(text: entry.text)
            .accessibilityIdentifier("devpilot.clipboard.preview.text")
        }
      }
      divider
      if hasAnnotation || entry.kind == .image {
        annotationDetails
        divider
      }
      footer
    }
    .padding(.horizontal, 26)
    .onChange(of: entry.id) { _, _ in
      codeLanguageOverride = nil
      forceCodePreview = false
    }
  }

  private var codeViewToggleBar: some View {
    HStack {
      Spacer(minLength: 0)
      Button {
        forceCodePreview = true
      } label: {
        Label("代码视图", systemImage: "chevron.left.forwardslash.chevron.right")
          .font(DevPilotTypography.badge)
      }
      .buttonStyle(DevPilotButtonStyle())
      .accessibilityIdentifier("devpilot.clipboard.enterCodeView")
    }
    .padding(.top, 10)
  }

  private var divider: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }

  private var toolbar: some View {
    HStack(spacing: 10) {
      if let onBack {
        Button(action: onBack) { Label("列表", systemImage: "chevron.left") }
          .buttonStyle(DevPilotButtonStyle())
      }
      Label(formatName, systemImage: entry.kind == .image ? "photo" : "doc.text")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.accent)
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(palette.selection, in: RoundedRectangle(cornerRadius: 6))

      HStack(spacing: 5) {
        if let source = appCache.displayName(for: entry.sourceBundleID) ?? entry.sourceBundleID {
          Text(verbatim: source).lineLimit(1)
          Text("·")
        }
        Text(entry.copiedAt, style: .relative)
      }
      .lineLimit(1)
      .font(.system(size: 12)).foregroundStyle(palette.muted)
      Spacer(minLength: 0)

      if entry.kind == .text {
        Picker(
          "文本显示方式", selection: $showRaw,
          content: {
            Text("预览").tag(false)
            Text("原文").tag(true)
          }
        )
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 164)
      }
      Button {
        Task { await model.setPinned(!entry.isPinned, id: entry.id) }
      } label: {
        Image(systemName: entry.isPinned ? "pin.slash" : "pin")
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isHistoryBusy)
      .help(entry.isPinned ? "取消固定" : "固定")
      .accessibilityLabel(entry.isPinned ? "取消固定" : "固定")

      Button(role: .destructive) {
        Task { await model.delete(id: entry.id) }
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isHistoryBusy)
      .help("删除此条")
      .accessibilityLabel("删除此条")
    }
    .frame(height: 62)
  }

  private var imageContent: some View {
    ClipboardRenderedImage(
      entry: entry, model: model, cache: imageCache, rendition: .preview, retry: imageRetries
    ) { state in
      switch state {
      case .loading:
        ProgressView().controlSize(.small).accessibilityLabel("正在加载图片预览")
      case .ready(let image):
        Image(nsImage: image)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 13))
          .padding(.horizontal, 14)
          .padding(.vertical, 17)
      case .failed:
        VStack(spacing: 16) {
          Image(systemName: "photo.badge.exclamationmark")
            .font(.system(size: 42)).foregroundStyle(palette.muted)
          Text("暂时无法预览图片").font(.system(size: 19, weight: .semibold))
          if entry.contentBytes == 0 {
            Text("原始图片数据已不可用。").foregroundStyle(palette.sub)
          } else {
            Text("这条记录仍在列表中。可重新加载预览，或选取其他记录。")
              .foregroundStyle(palette.sub)
            Button {
              imageRetries += 1
            } label: {
              Label("重试预览", systemImage: "arrow.clockwise").frame(minWidth: 112)
            }
            .buttonStyle(DevPilotButtonStyle())
            .disabled(imageRetries >= 2)
            .help(imageRetries >= 2 ? "已达到重试上限。可重新选择此记录。" : "重新加载图片预览")
          }
        }
        .padding(12)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("devpilot.clipboard.preview.image")
  }

  private var hasAnnotation: Bool {
    let annotation = entry.annotation
    return !annotation.group.isEmpty || !annotation.tags.isEmpty || !annotation.note.isEmpty
  }

  private var annotationDetails: some View {
    VStack(alignment: .leading, spacing: 5) {
      if hasAnnotation {
        let annotation = entry.annotation
        HStack(spacing: 10) {
          if !annotation.group.isEmpty {
            Label(annotation.group, systemImage: "folder")
              .foregroundStyle(palette.accent)
              .accessibilityIdentifier("devpilot.clipboard.preview.group")
          }
          if !annotation.tags.isEmpty {
            Label(annotation.tags.joined(separator: " · "), systemImage: "tag")
              .accessibilityIdentifier("devpilot.clipboard.preview.tags")
          }
        }
        .lineLimit(1)
        if !annotation.note.isEmpty {
          Label(annotation.note, systemImage: "note.text")
            .lineLimit(2)
            .accessibilityIdentifier("devpilot.clipboard.preview.note")
        }
      }
      if entry.kind == .image {
        HStack(spacing: 8) {
          if model.recognizingIDs.contains(entry.id) {
            ProgressView().controlSize(.small)
              .accessibilityLabel("正在识别图片文字")
            Text("正在识别图片文字…")
          } else if entry.annotation.ocrText.isEmpty {
            Button {
              Task { await model.recognizeText(for: entry) }
            } label: {
              Label("识别文字", systemImage: "text.viewfinder")
            }
            .disabled(model.isHistoryBusy || model.storageFault || entry.contentBytes == 0)
            .accessibilityIdentifier("devpilot.clipboard.recognizeText")
          } else {
            Button(action: onViewRecognizedText) {
              Label("查看识别文字", systemImage: "text.viewfinder")
            }
            .accessibilityIdentifier("devpilot.clipboard.viewRecognizedText")
          }
          if let message = model.ocrMessage {
            Text(message).lineLimit(2)
              .accessibilityIdentifier("devpilot.clipboard.ocrMessage")
          }
        }
      }
    }
    .font(.system(size: 12))
    .foregroundStyle(palette.sub)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 7)
  }

  private var metadata: String {
    switch entry.kind {
    case .image:
      guard entry.contentBytes > 0 else { return "PNG" }
      return "\(entry.imageWidth) × \(entry.imageHeight)  ·  PNG  ·  "
        + ClipboardEntry.formattedByteSize(entry.contentBytes)
    case .text:
      return "\(entry.text.count) 字符  ·  \(Self.lineCount(of: entry.text)) 行"
    }
  }

  private var footer: some View {
    HStack(spacing: 10) {
      Text(verbatim: metadata).lineLimit(1)
      Menu {
        Text(entry.copiedAt.formatted(date: .abbreviated, time: .standard))
        if let source = entry.sourceBundleID {
          Text(verbatim: appCache.displayName(for: source) ?? source)
          Text(verbatim: source)
        }
        if entry.kind == .text {
          Text(ClipboardEntry.formattedByteSize(entry.text.utf8.count))
        }
      } label: {
        Image(systemName: "info.circle")
      }
      .menuStyle(.borderlessButton)
      .fixedSize()
      .accessibilityLabel("复制时间、来源与大小详情")
      Spacer(minLength: 4)
      Label(
        entry.isPersisted ? "已保存在本机" : "仅本次运行",
        systemImage: entry.isPersisted ? "externaldrive" : "clock"
      )
      .lineLimit(1)
    }
    .font(.system(size: 12)).foregroundStyle(palette.muted)
    .frame(height: 60)
  }

  private static func lineCount(of text: String) -> Int {
    guard !text.isEmpty else { return 0 }
    var lines = 1
    var previousWasCR = false
    for byte in text.utf8 {
      if byte == 0x0A {
        if !previousWasCR { lines += 1 }
        previousWasCR = false
      } else if byte == 0x0D {
        lines += 1
        previousWasCR = true
      } else {
        previousWasCR = false
      }
    }
    return lines
  }
}

private struct ClipboardRawText: NSViewRepresentable {
  let text: String
  let monospaced: Bool
  @Environment(\.devPilotPalette) private var palette

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    if let view = scroll.documentView as? NSTextView {
      view.isEditable = false
      view.isSelectable = true
      view.isRichText = false
      view.drawsBackground = false
      view.isAutomaticLinkDetectionEnabled = false
      view.isAutomaticDataDetectionEnabled = false
      view.textContainerInset = NSSize(width: 0, height: 15)
      view.textContainer?.lineFragmentPadding = 0
    }
    scroll.drawsBackground = false
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? NSTextView else { return }
    if view.string != text { view.string = text }
    view.font =
      monospaced
      ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 15)
    view.textColor = NSColor(palette.sub)
  }
}

private struct ClipboardMarkdownPreview: View {
  let text: String
  @Environment(\.devPilotPalette) private var palette
  @State private var blocks: [Block] = []
  @State private var useRawFallback = false

  enum Block: Sendable {
    case heading(Int, String)
    case quote(AttributedString)
    case paragraph(AttributedString)
    case code(String)
    case gap
  }

  var body: some View {
    Group {
      if useRawFallback {
        ClipboardRawText(text: text, monospaced: false)
      } else if blocks.isEmpty {
        ProgressView().controlSize(.small)
          .accessibilityLabel("正在排版文本")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
              line(block)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 16)
          .textSelection(.enabled)
        }
      }
    }
    .task(id: text) {
      let job = Task.detached(priority: .userInitiated) { Self.parse(text) }
      let parsed = await withTaskCancellationHandler {
        await job.value
      } onCancel: {
        job.cancel()
      }
      guard !Task.isCancelled else { return }
      blocks = parsed
      useRawFallback = parsed.isEmpty
    }
  }

  @ViewBuilder
  private func line(_ block: Block) -> some View {
    switch block {
    case .heading(let level, let title):
      Text(verbatim: title)
        .font(.system(size: level == 1 ? 24 : 17, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
    case .quote(let quote):
      HStack(spacing: 12) {
        Rectangle().fill(palette.accent).frame(width: 3)
        Text(quote).font(.system(size: 14, weight: .medium))
          .foregroundStyle(palette.accent)
          .padding(.vertical, 10)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.selection, in: RoundedRectangle(cornerRadius: 7))
      .fixedSize(horizontal: false, vertical: true)
    case .paragraph(let paragraph):
      Text(paragraph)
        .font(.system(size: 15))
        .foregroundStyle(palette.sub)
        .lineSpacing(5)
    case .code(let code):
      ScrollView(.horizontal) {
        Text(verbatim: code)
          .font(.system(size: 13, design: .monospaced))
          .foregroundStyle(palette.success)
          .padding(12)
      }
      .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
    case .gap:
      Color.clear.frame(height: 3).accessibilityHidden(true)
    }
  }

  nonisolated static func looksFormatted(_ text: String) -> Bool {
    let sample = text.prefix(4096)
    return sample.contains("**") || sample.contains("](")
      || sample.split(whereSeparator: \.isNewline).contains {
        $0.hasPrefix("# ") || $0.hasPrefix("## ") || $0.hasPrefix("> ")
          || $0.hasPrefix("```") || $0.hasPrefix("- ")
      }
  }

  nonisolated static func parse(_ text: String) -> [Block] {
    guard text.utf8.count <= ClipboardCapturePolicy.maximumTextBytes else { return [] }
    var blocks: [Block] = []
    var code: [String]? = nil
    for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      guard !Task.isCancelled else { return [] }
      if line.hasPrefix("```") {
        if let contents = code {
          blocks.append(.code(contents.joined(separator: "\n")))
          code = nil
        } else {
          code = []
        }
      } else if code != nil {
        code?.append(String(line))
      } else if line.isEmpty {
        blocks.append(.gap)
      } else if line.hasPrefix("> ") {
        blocks.append(.quote(inline(String(line.dropFirst(2)))))
      } else {
        let hashes = line.prefix(while: { $0 == "#" }).count
        let suffix = line.dropFirst(hashes)
        if (1...6).contains(hashes), suffix.first == " " {
          blocks.append(.heading(hashes, String(suffix.dropFirst())))
        } else if line.hasPrefix("- ") {
          blocks.append(.paragraph(inline("• " + line.dropFirst(2))))
        } else {
          blocks.append(.paragraph(inline(String(line))))
        }
      }
    }
    if let code { blocks.append(.code(code.joined(separator: "\n"))) }
    return blocks
  }

  private nonisolated static func inline(_ text: String) -> AttributedString {
    var rendered =
      (try? AttributedString(
        markdown: text,
        options: .init(
          allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace)
      )) ?? AttributedString(text)
    // The preview has no WebKit, attachment loader or active link destinations.
    rendered.link = nil
    return rendered
  }
}

private struct ClipboardCodeSyntaxPalette: Sendable {
  let plain: Color
  let keyword: Color
  let string: Color
  let number: Color
  let comment: Color
  let typeName: Color
  let property: Color
  let operatorOrPunctuation: Color

  // Every token color is verified >= 4.5:1 against both palette.panel and palette.well
  // across midnight, daylight, pine, and dusk (minimum measured ratio: 5.73:1).
  init(_ theme: DevPilotTheme) {
    switch theme {
    case .midnight:
      plain = DevPilotPalette.rgb(0xE4E9F7)
      keyword = DevPilotPalette.rgb(0xB5AEFF)
      string = DevPilotPalette.rgb(0x6EE2B8)
      number = DevPilotPalette.rgb(0xFFBF73)
      comment = DevPilotPalette.rgb(0x96A1BC)
      typeName = DevPilotPalette.rgb(0x7DC8FF)
      property = DevPilotPalette.rgb(0xFF99A4)
      operatorOrPunctuation = DevPilotPalette.rgb(0xBDC6DC)
    case .daylight:
      plain = DevPilotPalette.rgb(0x19213A)
      keyword = DevPilotPalette.rgb(0x5B2FC9)
      string = DevPilotPalette.rgb(0x006B4F)
      number = DevPilotPalette.rgb(0x9A4A00)
      comment = DevPilotPalette.rgb(0x4E5D78)
      typeName = DevPilotPalette.rgb(0x0D56A6)
      property = DevPilotPalette.rgb(0xA3244A)
      operatorOrPunctuation = DevPilotPalette.rgb(0x3E4C66)
    case .pine:
      plain = DevPilotPalette.rgb(0xE8F6F4)
      keyword = DevPilotPalette.rgb(0xB6C7FF)
      string = DevPilotPalette.rgb(0x7CE8B4)
      number = DevPilotPalette.rgb(0xFFC57E)
      comment = DevPilotPalette.rgb(0x8FB1B1)
      typeName = DevPilotPalette.rgb(0x8CCEFF)
      property = DevPilotPalette.rgb(0xFFA09B)
      operatorOrPunctuation = DevPilotPalette.rgb(0xB6D0D1)
    case .dusk:
      plain = DevPilotPalette.rgb(0xF5ECFA)
      keyword = DevPilotPalette.rgb(0xDFB4FF)
      string = DevPilotPalette.rgb(0x78E0B4)
      number = DevPilotPalette.rgb(0xFFC47D)
      comment = DevPilotPalette.rgb(0xB2A0C4)
      typeName = DevPilotPalette.rgb(0x92CCFF)
      property = DevPilotPalette.rgb(0xFF9DAE)
      operatorOrPunctuation = DevPilotPalette.rgb(0xD4C2E0)
    }
  }

  static func resolve(
    for palette: DevPilotPalette, fallbackTheme: DevPilotTheme
  ) -> DevPilotTheme {
    if palette.isLight { return .daylight }
    if palette.panel == DevPilotPalette(.pine).panel { return .pine }
    if palette.panel == DevPilotPalette(.dusk).panel { return .dusk }
    if palette.panel == DevPilotPalette(.midnight).panel { return .midnight }
    return fallbackTheme == .daylight ? .midnight : fallbackTheme
  }

  func color(for kind: ClipboardCodeTokenKind) -> Color {
    switch kind {
    case .plain: plain
    case .keyword: keyword
    case .string: string
    case .number: number
    case .comment: comment
    case .typeName: typeName
    case .property: property
    case .operatorOrPunctuation: operatorOrPunctuation
    }
  }
}

private struct ClipboardCodePreview: View {
  let entryID: UUID
  let contentHashHex: String
  let text: String
  let detectedLanguage: ClipboardCodeLanguage
  @Binding var languageOverride: ClipboardCodeLanguage?
  let onExitCodeView: (() -> Void)?

  @Environment(\.devPilotPalette) private var palette
  @AppStorage(DevPilotAppearanceKey.theme) private var storedTheme = DevPilotTheme.midnight
  @State private var highlighted: AttributedString?
  @State private var lastHighlightedKey: HighlightKey?

  private struct HighlightKey: Equatable, Sendable {
    let entryID: UUID
    let contentHashHex: String
    let languageOverride: ClipboardCodeLanguage?
    let theme: DevPilotTheme
  }

  private var resolvedTheme: DevPilotTheme {
    ClipboardCodeSyntaxPalette.resolve(for: palette, fallbackTheme: storedTheme)
  }

  private var syntaxPalette: ClipboardCodeSyntaxPalette {
    ClipboardCodeSyntaxPalette(resolvedTheme)
  }

  private var effectiveLanguage: ClipboardCodeLanguage {
    languageOverride ?? detectedLanguage
  }

  private var isOversized: Bool {
    text.utf8.count > ClipboardCodeHighlighter.maxHighlightBytes
  }

  private var taskKey: HighlightKey {
    HighlightKey(
      entryID: entryID,
      contentHashHex: contentHashHex,
      languageOverride: languageOverride,
      theme: resolvedTheme)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      headerBar
      codeBody
    }
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .task(id: taskKey) {
      let key = taskKey
      if isOversized {
        highlighted = nil
        lastHighlightedKey = key
        return
      }
      let source = text
      let targetLanguage = key.languageOverride ?? detectedLanguage
      let activeSyntaxPalette = ClipboardCodeSyntaxPalette(key.theme)
      let job = Task.detached(priority: .userInitiated) { () -> AttributedString? in
        guard !Task.isCancelled else { return nil }
        let result = ClipboardCodeHighlighter.highlight(source, language: targetLanguage)
        guard !Task.isCancelled else { return nil }
        return Self.buildAttributedString(from: result, palette: activeSyntaxPalette)
      }
      let output = await withTaskCancellationHandler {
        await job.value
      } onCancel: {
        job.cancel()
      }
      guard !Task.isCancelled, let output else { return }
      highlighted = output
      lastHighlightedKey = key
    }
  }

  private var headerBar: some View {
    HStack(spacing: 8) {
      ClipboardContrastBadge(
        text: Self.displayLabel(for: effectiveLanguage),
        systemImage: effectiveLanguage == .plainText
          ? "doc.plaintext" : "chevron.left.forwardslash.chevron.right",
        color: palette.accent
      )
      if isOversized {
        Text("超过 64 KiB，显示纯文本")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .lineLimit(1)
      } else if lastHighlightedKey != taskKey {
        ProgressView()
          .controlSize(.mini)
          .accessibilityLabel("正在语法高亮")
      }
      Spacer(minLength: 8)
      if let onExitCodeView {
        Button("退出代码视图", action: onExitCodeView)
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.clipboard.exitCodeView")
      }
      Picker("代码语言", selection: $languageOverride) {
        Text("自动").tag(Optional<ClipboardCodeLanguage>.none)
        ForEach(ClipboardCodeLanguage.allCases, id: \.self) { language in
          Text(verbatim: Self.displayLabel(for: language))
            .tag(Optional<ClipboardCodeLanguage>.some(language))
        }
      }
      .pickerStyle(.menu)
      .labelsHidden()
      .frame(width: 140)
      .accessibilityLabel("代码语言")
      .accessibilityIdentifier("devpilot.clipboard.codeLanguage")
    }
  }

  private var codeBody: some View {
    ScrollView(.vertical) {
      Group {
        if !isOversized, lastHighlightedKey == taskKey, let highlighted {
          Text(highlighted)
        } else {
          Text(verbatim: text)
            .foregroundStyle(syntaxPalette.plain)
        }
      }
      .font(DevPilotTypography.monoSmall)
      .lineSpacing(3)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private static func displayLabel(for language: ClipboardCodeLanguage) -> String {
    language == .plainText ? "纯文本" : language.title
  }

  private nonisolated static func buildAttributedString(
    from result: ClipboardCodeHighlightResult,
    palette: ClipboardCodeSyntaxPalette
  ) -> AttributedString? {
    var output = AttributedString()
    for (index, token) in result.tokens.enumerated() {
      if index & 0xFF == 0, Task.isCancelled { return nil }
      var segment = AttributedString(token.text)
      segment.foregroundColor = palette.color(for: token.kind)
      output.append(segment)
    }
    return output
  }
}

#if DEV_PILOT_UI_FIXTURES
  @MainActor
  enum DevPilotPanelFixture {
    // Capture the same AppKit and SwiftUI content independently of titlebar occlusion.
    static func detachedContent(from panel: NSWindow, size: NSSize) -> NSWindow {
      let host = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
        backing: .buffered, defer: false)
      host.isReleasedWhenClosed = false
      let content = panel.contentView
      panel.contentView = nil
      panel.close()
      host.contentView = content
      host.setContentSize(size)
      return host
    }
  }
#endif

struct DevPilotPanelColorBridge: NSViewRepresentable {
  @Environment(\.devPilotPalette) private var palette
  let apply: (DevPilotPalette) -> Void

  func makeNSView(context: Context) -> NSView { NSView() }
  func updateNSView(_ view: NSView, context: Context) { apply(palette) }
}

enum ClipboardPanelDisplayTitle {
  static func format(for entry: ClipboardEntry) -> String {
    if entry.kind == .image { return "PNG" }
    return ClipboardMarkdownPreview.looksFormatted(entry.text) ? "Markdown" : "文本"
  }

  static func title(for entry: ClipboardEntry) -> String {
    guard entry.kind == .text else { return entry.displayTitle }
    let first = entry.text.prefix(220).split(whereSeparator: \.isNewline).first ?? ""
    let hashes = first.prefix(while: { $0 == "#" }).count
    let suffix = first.dropFirst(hashes)
    if (1...6).contains(hashes), suffix.first == " " {
      return String(suffix.dropFirst())
    }
    return first.isEmpty ? "文本" : String(first)
  }
}

private struct ClipboardFilterToggleStyle: ToggleStyle {
  let symbol: String
  @Environment(\.devPilotPalette) private var palette

  func makeBody(configuration: Configuration) -> some View {
    let isOn = configuration.isOn
    let shape = RoundedRectangle(cornerRadius: isOn ? 14 : 6)
    return Button {
      configuration.isOn.toggle()
    } label: {
      HStack(spacing: 5) {
        Image(systemName: isOn ? "\(symbol).fill" : symbol)
          .frame(width: 14)
          .accessibilityHidden(true)
        configuration.label
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(isOn ? palette.window : palette.text)
      .padding(.horizontal, 9)
      .frame(height: 28)
      .background(isOn ? palette.accent : palette.well, in: shape)
      .overlay { shape.strokeBorder(isOn ? palette.accent : palette.muted) }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityRemoveTraits(.isButton)
    .accessibilityAddTraits(.isToggle)
    .accessibilityValue(isOn ? "开启" : "关闭")
  }
}

struct ClipboardSettingsSwitch: ToggleStyle {
  var showsLabel = true
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design

  func makeBody(configuration: Configuration) -> some View {
    let inactiveTrack = palette.isLight ? palette.muted : palette.raised
    return Button {
      withAnimation(design.reduceMotion ? nil : .easeInOut(duration: 0.14)) {
        configuration.isOn.toggle()
      }
    } label: {
      HStack(spacing: 10) {
        if showsLabel { configuration.label }
        Capsule()
          .fill(configuration.isOn ? palette.primary : inactiveTrack)
          .frame(width: 34, height: 21)
          .overlay(alignment: configuration.isOn ? .trailing : .leading) {
            Circle().fill(.white).frame(width: 15, height: 15).padding(.horizontal, 3)
          }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
      .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }
        .toggleStyle(.switch)
    }
  }
}

private struct ClipboardSmartOrganizeView: View {
  @ObservedObject var model: ClipboardController
  let localLLM: LocalLLMController?
  let onOpenLocalLLMSettings: (() -> Void)?
  let onClose: () -> Void

  @Environment(\.devPilotPalette) private var palette
  @State private var isAnalyzing = true
  @State private var isApplying = false
  @State private var errorMessage: String?
  @State private var plan: ClipboardOrganizePlan?
  @State private var targetEntriesByID: [UUID: ClipboardEntry] = [:]
  @State private var selectedKeepIDs: Set<UUID> = []
  @State private var selectedDeleteIDs: Set<UUID> = []

  var body: some View {
    VStack(spacing: 0) {
      if isAnalyzing {
        analyzingStateView
      } else if let errorMessage {
        errorStateView(errorMessage)
      } else if let plan {
        planReviewContent(plan)
      }
    }
    .task {
      await runAnalysis()
    }
    .accessibilityIdentifier("devpilot.clipboard.smartOrganizeView")
  }

  private var analyzingStateView: some View {
    VStack {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(spacing: 12) {
          ProgressView()
            .controlSize(.regular)
          DevPilotStatusBadge(
            text: "L0 安全检查已启用",
            systemImage: "shield.lefthalf.filled",
            color: palette.accent
          )
          Text("正在通过 L0 安全检查与本机大模型整理最近条目…")
            .font(DevPilotTypography.rowTitle)
            .multilineTextAlignment(.center)
          Text("敏感凭证将被 L0 规则拦截，绝不会发送给任何模型。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
      }
      .frame(maxWidth: 460)
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func errorStateView(_ message: String) -> some View {
    VStack {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(spacing: 14) {
          Image(systemName: "cpu")
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(palette.warning)
            .accessibilityHidden(true)
          Text("无法执行 AI 智能整理")
            .font(DevPilotTypography.sectionTitle)
            .accessibilityAddTraits(.isHeader)
          Text(message)
            .font(DevPilotTypography.body)
            .foregroundStyle(palette.sub)
            .multilineTextAlignment(.center)
          HStack(spacing: 10) {
            if let onOpenLocalLLMSettings {
              Button("前往本机大模型设置") {
                onOpenLocalLLMSettings()
              }
              .buttonStyle(DevPilotButtonStyle(prominent: true))
            }
            Button("重新分析") {
              Task { await runAnalysis() }
            }
            .buttonStyle(DevPilotButtonStyle())
          }
        }
        .frame(maxWidth: .infinity)
      }
      .frame(maxWidth: 480)
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func runAnalysis() async {
    isAnalyzing = true
    errorMessage = nil
    plan = nil
    selectedKeepIDs = []
    selectedDeleteIDs = []

    let candidates = selectCandidateEntries()
    targetEntriesByID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })

    guard !candidates.isEmpty else {
      errorMessage = "当前没有可整理的剪贴板条目。"
      isAnalyzing = false
      return
    }
    guard let localLLM else {
      errorMessage = "本机大模型控制器不可用。"
      isAnalyzing = false
      return
    }
    if let unavailable = localLLM.unavailableReason {
      errorMessage = unavailable
      isAnalyzing = false
      return
    }

    do {
      let engine = ClipboardOrganizerEngine(inference: localLLM.makeClipboardOrganizingInference())
      let result = try await engine.organize(candidates)
      plan = result
      selectedKeepIDs = Set(result.keepForeverItems.map(\.id))
      selectedDeleteIDs = []
      isAnalyzing = false
    } catch {
      errorMessage = LocalLLMController.runtimeErrorMessage(error)
      isAnalyzing = false
    }
  }

  private func selectCandidateEntries() -> [ClipboardEntry] {
    let unannotated = model.entries.filter {
      $0.annotation.group.isEmpty && $0.annotation.tags.isEmpty && $0.annotation.note.isEmpty
    }
    let source = unannotated.isEmpty ? model.entries : unannotated
    return Array(source.prefix(15))
  }

  private func planReviewContent(_ plan: ClipboardOrganizePlan) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Text("整理建议预览")
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 12)
        if !plan.sensitiveItems.isEmpty {
          DevPilotStatusBadge(
            text: "敏感拦截 \(plan.sensitiveItems.count)",
            systemImage: "shield.lefthalf.filled",
            color: palette.warning
          )
        }
        DevPilotStatusBadge(
          text: "建议保留 \(plan.keepForeverItems.count)",
          systemImage: "star.fill",
          color: palette.accent
        )
        DevPilotStatusBadge(
          text: "临时清理 \(plan.temporaryCleanupItems.count)",
          systemImage: "trash",
          color: palette.sub
        )
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 12)

      DevPilotSettingsDivider()

      ScrollView {
        VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
          if !plan.sensitiveItems.isEmpty {
            sensitiveSection(plan.sensitiveItems)
          }
          keepSection(plan.keepForeverItems)
          cleanupSection(plan.temporaryCleanupItems)
        }
        .padding(20)
      }

      DevPilotSettingsDivider()

      HStack(spacing: 12) {
        Text("将应用 \(selectedKeepIDs.count) 项整理标注，删除 \(selectedDeleteIDs.count) 项记录")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        Spacer()
        Button("取消", action: onClose)
          .buttonStyle(DevPilotButtonStyle())
          .disabled(isApplying)
        Button(isApplying ? "正在应用…" : "确认应用所选更改") {
          Task { await applyConfirmedChanges(plan) }
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(isApplying || (selectedKeepIDs.isEmpty && selectedDeleteIDs.isEmpty))
        .accessibilityIdentifier("devpilot.clipboard.smartOrganizeConfirm")
      }
      .padding(.horizontal, 20)
      .frame(minHeight: DevPilotMetrics.rowMinHeight)
    }
  }

  private func sensitiveSection(_ items: [ClipboardOrganizeItem]) -> some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionHeaderSpacing) {
      HStack(spacing: 8) {
        Image(systemName: "shield.lefthalf.filled")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(palette.warning)
          .accessibilityHidden(true)
        Text("L0 安全拦截 · 敏感临时项（\(items.count)）")
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        DevPilotStatusBadge(
          text: "从未发送给模型",
          systemImage: "lock.shield",
          color: palette.warning
        )
        Spacer()
      }

      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if index > 0 { DevPilotSettingsDivider() }
            let entry = targetEntriesByID[item.id]
            let isChecked = selectedDeleteIDs.contains(item.id)
            HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
              Toggle(
                "删除敏感条目",
                isOn: Binding(
                  get: { isChecked },
                  set: { checked in
                    if checked {
                      selectedDeleteIDs.insert(item.id)
                    } else {
                      selectedDeleteIDs.remove(item.id)
                    }
                  }
                )
              )
              .toggleStyle(.checkbox)
              .labelsHidden()
              .padding(.top, 2)

              VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                  DevPilotStatusBadge(
                    text: item.matchedSecretRule?.rawValue ?? "sensitive",
                    systemImage: "exclamationmark.shield",
                    color: palette.warning
                  )
                  Text(item.reason)
                    .font(DevPilotTypography.rowSubtitle)
                    .foregroundStyle(palette.sub)
                }
                if let entry {
                  Text(redactedPreview(entry))
                    .font(DevPilotTypography.mono)
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
                }
              }
              Spacer(minLength: DevPilotMetrics.controlTrailingGap)
              Text("勾选删除")
                .font(DevPilotTypography.monoSmall)
                .foregroundStyle(palette.muted)
            }
            .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
            .frame(minHeight: DevPilotMetrics.rowMinHeight)
          }
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
          .strokeBorder(palette.warning.opacity(0.35), lineWidth: 1)
          .allowsHitTesting(false)
      }
    }
  }

  private func keepSection(_ items: [ClipboardOrganizeItem]) -> some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionHeaderSpacing) {
      HStack(spacing: 8) {
        Image(systemName: "star.fill")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(palette.accent)
          .accessibilityHidden(true)
        Text("建议保留 / 收藏（\(items.count)）")
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        if !items.isEmpty {
          Button(selectedKeepIDs.count == items.count ? "取消全选" : "全选保留项") {
            if selectedKeepIDs.count == items.count {
              selectedKeepIDs.removeAll()
            } else {
              selectedKeepIDs = Set(items.map(\.id))
            }
          }
          .buttonStyle(DevPilotButtonStyle())
        }
      }

      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          if items.isEmpty {
            Text("本次没有建议标注为保留/收藏的条目。")
              .font(DevPilotTypography.body)
              .foregroundStyle(palette.sub)
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
              .frame(maxWidth: .infinity, minHeight: DevPilotMetrics.rowMinHeight, alignment: .leading)
          } else {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
              if index > 0 { DevPilotSettingsDivider() }
              let entry = targetEntriesByID[item.id]
              let isChecked = selectedKeepIDs.contains(item.id)
              HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
                Toggle(
                  "应用标注",
                  isOn: Binding(
                    get: { isChecked },
                    set: { checked in
                      if checked {
                        selectedKeepIDs.insert(item.id)
                      } else {
                        selectedKeepIDs.remove(item.id)
                      }
                    }
                  )
                )
                .toggleStyle(.checkbox)
                .labelsHidden()
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 6) {
                  HStack(spacing: 8) {
                    DevPilotStatusBadge(
                      text: item.formatTag.rawValue,
                      systemImage: "doc.text",
                      color: palette.accent
                    )
                    if item.proposedAnnotation.isFavorite {
                      DevPilotStatusBadge(
                        text: "收藏",
                        systemImage: "star.fill",
                        color: palette.warning
                      )
                    }
                    if !item.proposedAnnotation.group.isEmpty {
                      DevPilotStatusBadge(
                        text: "分组：\(item.proposedAnnotation.group)",
                        systemImage: "folder",
                        color: palette.accent
                      )
                    }
                    ForEach(item.proposedAnnotation.tags, id: \.self) { tag in
                      Text("#\(tag)")
                        .font(DevPilotTypography.monoSmall)
                        .foregroundStyle(palette.sub)
                    }
                  }
                  if !item.proposedAnnotation.note.isEmpty {
                    Text("备注：\(item.proposedAnnotation.note)")
                      .font(DevPilotTypography.body)
                      .foregroundStyle(palette.text)
                  }
                  if let entry {
                    Text(snippetPreview(entry))
                      .font(DevPilotTypography.mono)
                      .foregroundStyle(palette.sub)
                      .lineLimit(2)
                  }
                  if !item.reason.isEmpty {
                    Text(item.reason)
                      .font(DevPilotTypography.rowSubtitle)
                      .foregroundStyle(palette.muted)
                  }
                }
                Spacer(minLength: 0)
              }
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
              .frame(minHeight: DevPilotMetrics.rowMinHeight)
            }
          }
        }
      }
    }
  }

  private func cleanupSection(_ items: [ClipboardOrganizeItem]) -> some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionHeaderSpacing) {
      HStack(spacing: 8) {
        Image(systemName: "trash")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(palette.muted)
          .accessibilityHidden(true)
        Text("临时清理候选（\(items.count)）")
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        if !items.isEmpty {
          let cleanupIDs = Set(items.map(\.id))
          let allSelected = cleanupIDs.isSubset(of: selectedDeleteIDs)
          Button(allSelected ? "取消全选" : "全选临时项") {
            if allSelected {
              selectedDeleteIDs.subtract(cleanupIDs)
            } else {
              selectedDeleteIDs.formUnion(cleanupIDs)
            }
          }
          .buttonStyle(DevPilotButtonStyle())
        }
      }

      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          if items.isEmpty {
            Text("本次没有建议清理的临时条目。")
              .font(DevPilotTypography.body)
              .foregroundStyle(palette.sub)
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
              .frame(maxWidth: .infinity, minHeight: DevPilotMetrics.rowMinHeight, alignment: .leading)
          } else {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
              if index > 0 { DevPilotSettingsDivider() }
              let entry = targetEntriesByID[item.id]
              let isChecked = selectedDeleteIDs.contains(item.id)
              HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
                Toggle(
                  "勾选删除",
                  isOn: Binding(
                    get: { isChecked },
                    set: { checked in
                      if checked {
                        selectedDeleteIDs.insert(item.id)
                      } else {
                        selectedDeleteIDs.remove(item.id)
                      }
                    }
                  )
                )
                .toggleStyle(.checkbox)
                .labelsHidden()
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 5) {
                  HStack(spacing: 8) {
                    DevPilotStatusBadge(
                      text: item.formatTag.rawValue,
                      systemImage: "doc.text",
                      color: palette.sub
                    )
                    Text(item.reason)
                      .font(DevPilotTypography.rowSubtitle)
                      .foregroundStyle(palette.sub)
                  }
                  if let entry {
                    Text(snippetPreview(entry))
                      .font(DevPilotTypography.mono)
                      .foregroundStyle(palette.muted)
                      .lineLimit(2)
                  }
                }
                Spacer(minLength: 0)
              }
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
              .frame(minHeight: DevPilotMetrics.rowMinHeight)
            }
          }
        }
      }
    }
  }

  private func applyConfirmedChanges(_ plan: ClipboardOrganizePlan) async {
    isApplying = true
    defer { isApplying = false }

    for item in plan.keepForeverItems where selectedKeepIDs.contains(item.id) {
      if let entry = targetEntriesByID[item.id] {
        _ = await model.updateAnnotation(item.proposedAnnotation, for: entry)
      }
    }
    for id in selectedDeleteIDs {
      await model.delete(id: id)
    }
    onClose()
  }

  private func snippetPreview(_ entry: ClipboardEntry) -> String {
    if entry.kind == .image {
      return entry.annotation.ocrText.isEmpty ? "[图片条目]" : "[图片 OCR] \(entry.annotation.ocrText)"
    }
    return entry.text.replacingOccurrences(of: "\n", with: " ")
  }

  private func redactedPreview(_ entry: ClipboardEntry) -> String {
    entry.kind == .image ? "[图片敏感内容] ••••••（已脱敏，本地不送审）" : "[敏感内容] ••••••（已脱敏，本地不送审）"
  }
}

@MainActor
private enum ClipboardScreenColorSampler {
  static func sampleAndCopy(
    model: ClipboardController,
    onCopied: (@MainActor (String) -> Void)? = nil
  ) {
    let sampler = NSColorSampler()
    sampler.show { [weak model] sampled in
      Task { @MainActor in
        guard let sampled, let model else { return }
        guard let srgb = sampled.usingColorSpace(.sRGB) else { return }
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        srgb.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let parsed = ClipboardParsedColor(
          red: Double(red),
          green: Double(green),
          blue: Double(blue),
          alpha: Double(alpha),
          hasExplicitAlpha: alpha < 0.9999
        )
        let hex = parsed.formatted(.hex)
        if model.copyTransformedText(hex, statusMessage: "已取色并复制 \(hex)。") {
          onCopied?(hex)
        }
      }
    }
  }
}

private struct ClipboardColorPreviewCard: View {
  let color: ClipboardParsedColor
  @ObservedObject var model: ClipboardController
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    let swatchShape = RoundedRectangle(cornerRadius: 8)
    let displayColor = Color(
      .sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    HStack(alignment: .top, spacing: 12) {
      ZStack {
        if color.alpha < 1 {
          ClipboardCheckerboard()
        }
        displayColor
      }
      .frame(width: 44, height: 44)
      .clipShape(swatchShape)
      .overlay {
        swatchShape
          .strokeBorder(palette.muted, lineWidth: 1.5)
          .allowsHitTesting(false)
      }
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Text(verbatim: color.formatted(.hex))
            .font(DevPilotTypography.mono)
            .foregroundStyle(palette.text)
          if color.alpha < 1 {
            DevPilotStatusBadge(
              text: "透明 \(Int((color.alpha * 100).rounded()))%",
              systemImage: "checkerboard.rectangle",
              color: palette.sub)
          }
          Spacer(minLength: 8)
          Button {
            ClipboardScreenColorSampler.sampleAndCopy(model: model)
          } label: {
            Label("屏幕取色", systemImage: "eyedropper")
          }
          .buttonStyle(DevPilotButtonStyle(prominent: false))
          .help("使用系统取色器选取屏幕颜色并复制 HEX")
          .accessibilityIdentifier("devpilot.clipboard.colorSampler")
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) {
            contrastBadge(title: "白底", rating: color.contrastOnWhite)
            contrastBadge(title: "黑底", rating: color.contrastOnBlack)
          }
          VStack(alignment: .leading, spacing: 6) {
            contrastBadge(title: "白底", rating: color.contrastOnWhite)
            contrastBadge(title: "黑底", rating: color.contrastOnBlack)
          }
        }
        HStack(spacing: 6) {
          ForEach(ClipboardColorFormat.allCases, id: \.self) { format in
            let formatted = color.formatted(format)
            Button(format.title) {
              _ = model.copyTransformedText(formatted, statusMessage: "已复制 \(format.title)。")
            }
            .buttonStyle(DevPilotButtonStyle())
            .help("复制 \(formatted)")
            .accessibilityIdentifier("devpilot.clipboard.colorCopy.\(format.rawValue)")
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.clipboard.colorCard")
  }

  private func contrastBadge(title: String, rating: ClipboardColorContrastRating) -> some View {
    let ratioText = String(format: "%.1f:1", locale: Locale(identifier: "en_US_POSIX"), rating.ratio)
    let symbol: String
    let badgeColor: Color
    if rating.passesAAANormal {
      symbol = "checkmark.seal.fill"
      badgeColor = palette.success
    } else if rating.passesAANormal {
      symbol = "checkmark.circle.fill"
      badgeColor = palette.success
    } else if rating.passesAALarge {
      symbol = "exclamationmark.triangle"
      badgeColor = palette.warning
    } else {
      symbol = "xmark.circle"
      badgeColor = palette.danger
    }
    let hexTitle = title == "白底" ? "#FFFFFF" : "#000000"
    return ClipboardContrastBadge(
      text: "\(title) \(ratioText) · \(rating.badgeText)",
      systemImage: symbol,
      color: badgeColor
    )
    .help("相对于 \(title) \(hexTitle) 的 WCAG 2.1 对比度")
    .accessibilityIdentifier(
      title == "白底"
        ? "devpilot.clipboard.colorContrast.white"
        : "devpilot.clipboard.colorContrast.black"
    )
  }
}

private struct ClipboardCheckerboard: View {
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    Canvas { context, size in
      let tile: CGFloat = 6
      let light = palette.panel
      let dark = palette.muted.opacity(0.35)
      let rows = Int(ceil(size.height / tile))
      let cols = Int(ceil(size.width / tile))
      for row in 0..<rows {
        for col in 0..<cols {
          let rect = CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile, width: tile, height: tile)
          context.fill(Path(rect), with: .color((row + col).isMultiple(of: 2) ? light : dark))
        }
      }
    }
  }
}

private struct ClipboardLinkPreviewCard: View {
  let result: URLCleanerResult
  @ObservedObject var model: ClipboardController
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    let parsed = URL(string: result.original)
    let scheme = parsed?.scheme?.lowercased() ?? "http"
    let host = parsed?.host ?? result.original
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) {
        linkSummary(scheme: scheme, host: host)
        Spacer(minLength: 8)
        linkActions
      }
      VStack(alignment: .leading, spacing: 8) {
        linkSummary(scheme: scheme, host: host)
        linkActions
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.clipboard.linkCard")
  }

  private func linkSummary(scheme: String, host: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "link")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(palette.accent)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: host)
          .font(DevPilotTypography.rowTitle)
          .foregroundStyle(palette.text)
          .lineLimit(1)
          .truncationMode(.middle)
        Text("\(scheme.uppercased()) · 离线链接预览")
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.muted)
      }
    }
  }

  @ViewBuilder
  private var linkActions: some View {
    if result.didChange {
      HStack(spacing: 8) {
        DevPilotStatusBadge(
          text: "可清理 \(result.removedParameters.count) 个追踪参数",
          systemImage: "sparkles",
          color: palette.accent)
        Button("复制净化链接") {
          _ = model.copyTransformedText(result.cleaned, statusMessage: "已复制净化链接。")
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.clipboard.cleanURLCopy")
      }
    }
  }
}

private struct ClipboardCommandPaletteItem: Identifiable {
  enum Action {
    case copyOriginal
    case pastePlain
    case copyColor(ClipboardColorFormat, String)
    case sampleScreenColor
    case copyCleanedURL(String)
    case applyRecipe(ClipboardTransformRecipe)
    case openTransform
    case toggleQueue
    case openQueue
    case splitTextIntoQueue
    case togglePin
    case toggleFavorite
    case deleteEntry
  }

  let id: String
  let title: String
  let subtitle: String?
  let symbol: String
  let shortcut: String?
  let keywords: String
  let isDestructive: Bool
  let action: Action

  @MainActor
  static func filteredItems(
    query: String,
    selectedEntry: ClipboardEntry?,
    model: ClipboardController
  ) -> [ClipboardCommandPaletteItem] {
    var items: [ClipboardCommandPaletteItem] = []

    if let entry = selectedEntry {
      let rawText = entry.kind == .text ? entry.text : entry.annotation.ocrText
      let hasText = !rawText.isEmpty

      items.append(
        ClipboardCommandPaletteItem(
          id: "copy-original",
          title: "复制原始内容",
          subtitle: nil,
          symbol: "doc.on.doc",
          shortcut: "↩",
          keywords: "copy original 复制 原文",
          isDestructive: false,
          action: .copyOriginal))

      if hasText {
        items.append(
          ClipboardCommandPaletteItem(
            id: "paste-plain",
            title: "粘贴纯文本",
            subtitle: nil,
            symbol: "text.alignleft",
            shortcut: "⇧⌘V",
            keywords: "paste plain 粘贴 纯文本",
            isDestructive: false,
            action: .pastePlain))
      }

      if entry.kind == .text, let color = ClipboardColorParser.parse(entry.text) {
        for format in ClipboardColorFormat.allCases {
          let formatted = color.formatted(format)
          items.append(
            ClipboardCommandPaletteItem(
              id: "color-\(format.rawValue)",
              title: "复制颜色（\(format.title)）",
              subtitle: formatted,
              symbol: "paintpalette",
              shortcut: nil,
              keywords: "color 颜色 \(format.rawValue) \(formatted)",
              isDestructive: false,
              action: .copyColor(format, formatted)))
        }
      }

      if entry.kind == .text, let cleaned = URLCleanerEngine.clean(entry.text), cleaned.didChange {
        items.append(
          ClipboardCommandPaletteItem(
            id: "clean-url",
            title: "复制净化链接",
            subtitle: "可清理 \(cleaned.removedParameters.count) 个追踪参数",
            symbol: "link",
            shortcut: nil,
            keywords: "url link clean tracking 净化 链接 追踪参数",
            isDestructive: false,
            action: .copyCleanedURL(cleaned.cleaned)))
      }

      if hasText {
        for recipe in ClipboardTransformRecipe.builtIn {
          items.append(
            ClipboardCommandPaletteItem(
              id: "recipe-\(recipe.id)",
              title: "配方：\(recipe.name)",
              subtitle: recipe.steps.map(\.title).joined(separator: " → "),
              symbol: "wand.and.stars",
              shortcut: nil,
              keywords: "recipe 配方 transform 转换 \(recipe.name) \(recipe.id)",
              isDestructive: false,
              action: .applyRecipe(recipe)))
        }

        items.append(
          ClipboardCommandPaletteItem(
            id: "open-transform",
            title: "打开文本转换工作台",
            subtitle: nil,
            symbol: "textformat",
            shortcut: "⌥⌘T",
            keywords: "transform workbench 转换 工作台 配方",
            isDestructive: false,
            action: .openTransform))
      }

      let isQueued = model.pasteQueue.contains(entry.id)
      items.append(
        ClipboardCommandPaletteItem(
          id: "toggle-queue",
          title: isQueued ? "移出粘贴队列" : "加入粘贴队列",
          subtitle: nil,
          symbol: isQueued ? "minus.circle" : "plus.circle",
          shortcut: "⌥⌘A",
          keywords: "queue enqueue remove 队列 加入 移出",
          isDestructive: false,
          action: .toggleQueue))
    }

    items.append(
      ClipboardCommandPaletteItem(
        id: "sample-screen-color",
        title: "屏幕取色",
        subtitle: "选取屏幕颜色并复制 HEX",
        symbol: "eyedropper",
        shortcut: nil,
        keywords: "color picker sampler eyedropper hex 取色 屏幕取色 吸管 颜色",
        isDestructive: false,
        action: .sampleScreenColor))

    items.append(
      ClipboardCommandPaletteItem(
        id: "open-queue",
        title: "打开粘贴队列",
        subtitle: model.pasteQueueItems.isEmpty ? nil : "当前 \(model.pasteQueueItems.count) 项",
        symbol: "list.number",
        shortcut: "⌥⌘Q",
        keywords: "queue list 队列 查看",
        isDestructive: false,
        action: .openQueue))

    items.append(
      ClipboardCommandPaletteItem(
        id: "split-queue",
        title: "拆分文本入队",
        subtitle: "按分隔符批量加入连续粘贴队列",
        symbol: "scissors",
        shortcut: nil,
        keywords: "split queue batch 拆分 入队 批量",
        isDestructive: false,
        action: .splitTextIntoQueue))

    if let entry = selectedEntry {
      items.append(
        ClipboardCommandPaletteItem(
          id: "toggle-pin",
          title: entry.isPinned ? "取消固定" : "固定此条",
          subtitle: nil,
          symbol: entry.isPinned ? "pin.slash" : "pin",
          shortcut: nil,
          keywords: "pin unpin 固定 置顶",
          isDestructive: false,
          action: .togglePin))

      let isFavorite = entry.annotation.isFavorite
      items.append(
        ClipboardCommandPaletteItem(
          id: "toggle-favorite",
          title: isFavorite ? "取消收藏" : "收藏此条",
          subtitle: nil,
          symbol: isFavorite ? "star.slash" : "star",
          shortcut: nil,
          keywords: "favorite star 收藏 星标",
          isDestructive: false,
          action: .toggleFavorite))

      items.append(
        ClipboardCommandPaletteItem(
          id: "delete-entry",
          title: "删除所选条目",
          subtitle: "可在 5 秒内撤销",
          symbol: "trash",
          shortcut: nil,
          keywords: "delete remove 删除 移除",
          isDestructive: true,
          action: .deleteEntry))
    }

    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return items }
    let needle = trimmed.lowercased()
    return items.filter { item in
      item.title.lowercased().contains(needle)
        || (item.subtitle?.lowercased().contains(needle) ?? false)
        || item.keywords.lowercased().contains(needle)
    }
  }
}

private struct ClipboardCommandPaletteOverlay: View {
  @ObservedObject var model: ClipboardController
  @ObservedObject var selection: ClipboardPanelSelection
  let selectedEntry: ClipboardEntry?
  let onExecute: (ClipboardCommandPaletteItem) -> Void
  let onClose: () -> Void

  @Environment(\.devPilotPalette) private var palette
  @FocusState private var searchFocused: Bool

  var body: some View {
    let items = ClipboardCommandPaletteItem.filteredItems(
      query: selection.commandPaletteQuery,
      selectedEntry: selectedEntry,
      model: model)
    let activeIndex = items.isEmpty ? 0 : min(selection.commandPaletteSelectedIndex, items.count - 1)
    ZStack {
      Color.black.opacity(palette.isLight ? 0.22 : 0.45)
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)

      VStack(spacing: 0) {
        HStack(spacing: 10) {
          Image(systemName: "command")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(palette.accent)
            .accessibilityHidden(true)
          TextField("输入命令或关键词…", text: $selection.commandPaletteQuery)
            .textFieldStyle(.plain)
            .font(DevPilotTypography.body)
            .foregroundStyle(palette.text)
            .focused($searchFocused)
            .accessibilityIdentifier("devpilot.clipboard.commandPalette.search")
          Button(action: onClose) {
            DevPilotKeycap(title: "Esc")
          }
          .buttonStyle(.plain)
          .accessibilityLabel("关闭命令面板")
        }
        .padding(.horizontal, 14)
        .frame(height: 48)

        Rectangle().fill(palette.separator).frame(height: 1)

        if items.isEmpty {
          VStack(spacing: 6) {
            Text("没有匹配的命令")
              .font(DevPilotTypography.rowTitle)
              .foregroundStyle(palette.sub)
            Text("尝试输入“复制”、“净化”、“配方”或“队列”。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.muted)
          }
          .frame(maxWidth: .infinity, minHeight: 140)
        } else {
          ScrollViewReader { reader in
            ScrollView {
              LazyVStack(spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                  let isSelected = index == activeIndex
                  Button {
                    onExecute(item)
                  } label: {
                    HStack(spacing: 10) {
                      Image(systemName: item.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(item.isDestructive ? palette.danger : (isSelected ? palette.accent : palette.sub))
                        .frame(width: 20)
                        .accessibilityHidden(true)
                      VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title)
                          .font(DevPilotTypography.rowTitle)
                          .foregroundStyle(
                            item.isDestructive && !palette.isLight ? palette.danger : palette.text
                          )
                          .lineLimit(1)
                        if let subtitle = item.subtitle {
                          Text(verbatim: subtitle)
                            .font(DevPilotTypography.monoSmall)
                            .foregroundStyle(palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        }
                      }
                      Spacer(minLength: 8)
                      if let shortcut = item.shortcut {
                        DevPilotKeycap(title: shortcut)
                      }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                      isSelected ? palette.selection : Color.clear,
                      in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                      if isSelected {
                        RoundedRectangle(cornerRadius: 8)
                          .strokeBorder(
                            (item.isDestructive ? palette.danger : palette.accent).opacity(0.85),
                            lineWidth: 1)
                          .allowsHitTesting(false)
                      }
                    }
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .id(item.id)
                  .accessibilityAddTraits(isSelected ? .isSelected : [])
                  .accessibilityIdentifier("devpilot.clipboard.commandPalette.item.\(item.id)")
                }
              }
              .padding(8)
            }
            .frame(maxHeight: 330)
            .onChange(of: activeIndex) { _, newIndex in
              if items.indices.contains(newIndex) {
                reader.scrollTo(items[newIndex].id)
              }
            }
          }
        }

        Rectangle().fill(palette.separator).frame(height: 1)
        HStack(spacing: 12) {
          Label("选择", systemImage: "arrow.up.arrow.down")
          Label("执行", systemImage: "return")
          Spacer()
          Text("⌘K 切换")
        }
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(palette.muted)
        .padding(.horizontal, 14)
        .frame(height: 32)
      }
      .frame(maxWidth: 520)
      .background(palette.panel, in: RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius))
      .overlay {
        RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
          .strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .shadow(color: Color.black.opacity(palette.isLight ? 0.18 : 0.45), radius: 22, x: 0, y: 10)
      .padding(24)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("devpilot.clipboard.commandPalette")
    }
    .onChange(of: selection.commandPaletteQuery) { _, _ in
      selection.commandPaletteSelectedIndex = 0
    }
    .onAppear {
      searchFocused = true
    }
  }
}
