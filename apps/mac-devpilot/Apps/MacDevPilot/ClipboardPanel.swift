import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import ImageIO
import SwiftUI

/// Keep the original paste destination through a switch between the two panels.
@MainActor
struct PanelFocusTarget {
  private weak var window: NSWindow?
  private let application: NSRunningApplication?

  init() {
    let front = NSWorkspace.shared.frontmostApplication
    if front?.processIdentifier == NSRunningApplication.current.processIdentifier {
      window = NSApp.keyWindow
      application = nil
    } else {
      application = front
    }
  }

  func restore() {
    if let window, window.isVisible {
      window.makeKey()
    } else if let application, !application.isTerminated {
      NSApp.yieldActivation(to: application)
      _ = application.activate(from: .current, options: [])
    }
  }

  static func canRestore(from panel: NSWindow) -> Bool {
    panel.isKeyWindow && NSApp.isActive
      && NSWorkspace.shared.frontmostApplication?.processIdentifier
        == NSRunningApplication.current.processIdentifier
  }
}

@MainActor
final class ClipboardPanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
  var onOpenSettings: @MainActor () -> Void = {}

  private let model: ClipboardController
  private let selection = ClipboardPanelSelection()
  private let imageCache = ClipboardImageCache(previewLimit: 16, thumbnailLimit: 120)
  private let appCache = ClipboardAppMetadataCache()
  private weak var searchField: NSTextField?
  private var previousFocus: PanelFocusTarget?

  init(model: ClipboardController) {
    self.model = model
    super.init(window: nil)
  }

  required init?(coder: NSCoder) { nil }

  // An exclusive Carbon registration consumes the matching local ⌘1…9 event.
  func handleQuickCopyShortcut(_ shortcut: ClipboardHotKey?) -> Bool {
    guard window?.isKeyWindow == true, let index = shortcut?.quickCopyIndex else { return false }
    if !hasMarkedText { quickCopy(at: index) }
    return true
  }

  func show(query: String? = nil, returningTo target: PanelFocusTarget? = nil) {
    if let window, window.isVisible {
      if !window.isKeyWindow { previousFocus = target ?? PanelFocusTarget() }
      guard let query else {
        orderFront(window)
        return
      }
      selection.query = query
      searchField?.stringValue = query
      selectFirstResult()
      orderFront(window)
      reloadHistoryAndSelect(panel: window)
      return
    }

    close()
    previousFocus = target ?? PanelFocusTarget()
    selection.reset(selecting: model.entries.first?.id)
    if let query {
      selection.query = query
    }

    let panel = makePanel()
    if let query {
      searchField?.stringValue = query
    }
    window = panel
    panel.center()
    orderFront(panel)
    reloadHistoryAndSelect(panel: panel)
  }

  private func reloadHistoryAndSelect(panel: NSWindow) {
    Task { [weak self, weak panel] in
      await self?.model.reloadHistory()
      guard let self, let panel, self.window === panel else { return }
      if let selected = self.selection.id,
        self.results.contains(where: { $0.id == selected })
      {
        return
      }
      self.selectFirstResult()
    }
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
    dismiss(restoringFocus: true)
    return false
  }

  func windowDidResignKey(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, window === panel else { return }
    // The activation transition may not have finished when the key-window notification arrives.
    Task { [weak self, weak panel] in
      guard let self, let panel, self.window === panel, !panel.isKeyWindow, !NSApp.isActive
      else { return }
      self.close()
    }
  }

  func controlTextDidChange(_ notification: Notification) {
    guard let field = notification.object as? NSTextField, field === searchField else { return }
    selection.query = field.stringValue
    selectFirstResult()
  }

  private func makePanel() -> ClipboardHistoryPanel {
    let panel = ClipboardHistoryPanel(
      contentRect: NSRect(x: 0, y: 0, width: 780, height: 520),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "剪贴板历史"
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.clipboard.window")
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    panel.hidesOnDeactivate = true
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.contentMinSize = NSSize(width: 560, height: 360)
    panel.delegate = self
    panel.handleKey = { [weak self] in self?.handleKey($0) ?? false }

    let field = NSTextField(string: "")
    field.placeholderString = "搜索剪贴板历史"
    field.font = .systemFont(ofSize: 15)
    field.delegate = self
    field.translatesAutoresizingMaskIntoConstraints = false
    field.setAccessibilityLabel("搜索剪贴板历史")
    field.setAccessibilityIdentifier("devpilot.clipboard.search")
    searchField = field

    let history = NSHostingView(
      rootView: ClipboardHistoryView(
        model: model, selection: selection, imageCache: imageCache, appCache: appCache,
        onCopy: { [weak self] in self?.copySelected() },
        onFilterChanged: { [weak self] in self?.selectFirstResult() },
        onOpenSettings: { [weak self] in self?.openSettings() }))
    history.translatesAutoresizingMaskIntoConstraints = false
    let content = NSView()
    content.addSubview(field)
    content.addSubview(history)
    NSLayoutConstraint.activate([
      field.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
      field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      history.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
      history.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      history.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      history.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    panel.contentView = content
    panel.initialFirstResponder = field
    return panel
  }

  private func orderFront(_ panel: NSWindow) {
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    if let searchField { panel.makeFirstResponder(searchField) }
  }

  private func dismiss(restoringFocus: Bool) {
    guard let panel = window else {
      imageCache.clearPreviews()
      return
    }
    let target = restoringFocus && PanelFocusTarget.canRestore(from: panel) ? previousFocus : nil
    previousFocus = nil

    // Hide the panel and hand activation back immediately before tearing down views or caches.
    panel.delegate = nil
    panel.orderOut(nil)
    target?.restore()

    window = nil
    searchField = nil
    panel.contentView = nil
    panel.close()
    selection.reset(selecting: nil)
    imageCache.clearPreviews()
  }

  private func openSettings() {
    dismiss(restoringFocus: false)
    onOpenSettings()
  }

  private var results: [ClipboardEntry] {
    model.filteredEntries(
      query: selection.query, pinnedOnly: selection.pinnedOnly, kind: selection.kindFilter)
  }

  private func selectFirstResult() { selection.id = results.first?.id }

  private var hasMarkedText: Bool {
    (searchField?.currentEditor() as? NSTextView)?.hasMarkedText() == true
  }

  private func quickCopy(at index: Int) {
    let entries = results
    guard entries.indices.contains(index) else { return }
    selection.id = entries[index].id
    copySelected()
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let editor = searchField?.currentEditor() as? NSTextView
    // Let the active input method consume its candidate navigation and commit keys.
    guard !hasMarkedText else { return false }

    if modifiers.isEmpty, event.keyCode == kVK_Escape {
      dismiss(restoringFocus: true)
      return true
    }

    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
      copySelected()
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
      moveSelection(by: event.keyCode == kVK_DownArrow ? 1 : -1)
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

  private func moveSelection(by direction: Int) {
    let entries = results
    guard !entries.isEmpty else { return }
    guard let current = entries.firstIndex(where: { $0.id == selection.id }) else {
      selection.id = direction > 0 ? entries.first?.id : entries.last?.id
      return
    }
    let next = min(max(0, current + direction), entries.count - 1)
    selection.id = entries[next].id
  }

  private func copySelected() {
    guard let id = selection.id,
      results.contains(where: { $0.id == id }), model.copy(id: id)
    else { return }
    dismiss(restoringFocus: true)
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: "已复制", .priority: NSAccessibilityPriorityLevel.high.rawValue])
  }
}

private final class ClipboardHistoryPanel: NSPanel {
  var handleKey: ((NSEvent) -> Bool)?

  override func sendEvent(_ event: NSEvent) {
    if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return }
    super.sendEvent(event)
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

@MainActor
private final class ClipboardPanelSelection: ObservableObject {
  @Published var query = ""
  @Published var pinnedOnly = false
  @Published var kindFilter: ClipboardEntryKind?
  @Published var id: UUID?

  func reset(selecting entryID: UUID?) {
    if !query.isEmpty { query = "" }
    if pinnedOnly { pinnedOnly = false }
    if kindFilter != nil { kindFilter = nil }
    if id != entryID { id = entryID }
  }
}

/// Decodes clipboard image bytes away from the main thread.
///
/// Decoding a 5K screenshot blocks the caller for 65-140 ms, so both decodes run on a background
/// executor. `CGImage` is immutable and `Sendable`, so the decoded image can cross the thread
/// boundary and only the `NSImage` wrapper is built on the main actor.
enum ClipboardImageDecoder {
  /// Decodes the full-size image for the right-hand preview pane.
  static func decode(pngData: Data) -> CGImage? {
    let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard !Task.isCancelled,
      let source = CGImageSourceCreateWithData(pngData as CFData, nil),
      CGImageSourceGetCount(source) > 0,
      let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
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
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return thumbnail
  }
}

@MainActor
final class ClipboardImageCache: ObservableObject {
  private let previews = NSCache<NSUUID, NSImage>()
  private let thumbnails = NSCache<NSUUID, NSImage>()
  private var pendingThumbnails: [NSUUID: Task<CGImage?, Never>] = [:]
  private var pendingPreviews: [NSUUID: Task<CGImage?, Never>] = [:]
  private var undecodableThumbnails: Set<NSUUID> = []

  /// Bumped when a decoded image lands so the rows and the preview pane redraw.
  @Published private var revision = 0

  /// Invalidates in-flight preview decodes so a dismissed panel does not repopulate the cache.
  private var previewGeneration = 0

  init(previewLimit: Int = 16, thumbnailLimit: Int = 120) {
    previews.countLimit = previewLimit
    thumbnails.countLimit = thumbnailLimit
  }

  /// Returns the full-size preview, decoding it on a background executor on a cache miss.
  func image(for entry: ClipboardEntry) -> NSImage? {
    guard let clipboardImage = entry.image else { return nil }
    let key = entry.id as NSUUID
    if let cached = previews.object(forKey: key) {
      return cached
    }
    decodePreview(for: entry, key: key, pngData: clipboardImage.pngData)
    return nil
  }

  /// Returns the row thumbnail and starts an off-main decode when the bytes are not cached.
  func thumbnail(for entry: ClipboardEntry) -> NSImage? {
    guard let clipboardImage = entry.image else { return nil }
    let key = entry.id as NSUUID
    if let cached = thumbnails.object(forKey: key) {
      return cached
    }
    guard !undecodableThumbnails.contains(key) else { return nil }
    decodeThumbnail(for: entry, key: key, pngData: clipboardImage.pngData)
    return nil
  }

  /// Decodes the full-size image on a background executor and publishes it on the main thread.
  private func decodePreview(for entry: ClipboardEntry, key: NSUUID, pngData: Data) {
    guard pendingPreviews[key] == nil else { return }
    let generation = previewGeneration
    let task = Task.detached(priority: .userInitiated) {
      ClipboardImageDecoder.decode(pngData: pngData)
    }
    pendingPreviews[key] = task
    Task { @MainActor [weak self] in
      let decoded = await task.value
      guard let self else { return }
      guard generation == self.previewGeneration else { return }
      self.pendingPreviews[key] = nil
      guard let decoded else { return }
      let preview = NSImage(
        cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
      self.previews.setObject(preview, forKey: key)
      // A row whose thumbnail could not be decoded falls back to the full image.
      if self.undecodableThumbnails.contains(key), self.thumbnails.object(forKey: key) == nil {
        self.thumbnails.setObject(preview, forKey: key)
      }
      self.revision &+= 1
    }
  }

  /// Decodes on a background executor and publishes the finished thumbnail on the main thread.
  private func decodeThumbnail(for entry: ClipboardEntry, key: NSUUID, pngData: Data) {
    guard pendingThumbnails[key] == nil else { return }
    let task = Task.detached(priority: .userInitiated) {
      ClipboardImageDecoder.decodeThumbnail(pngData: pngData, maxPixelSize: 64)
    }
    pendingThumbnails[key] = task
    Task { @MainActor [weak self] in
      let decoded = await task.value
      guard let self else { return }
      self.pendingThumbnails[key] = nil
      guard let decoded else {
        // Fall back to the full image, matching the previous synchronous behaviour.
        self.undecodableThumbnails.insert(key)
        self.decodePreview(for: entry, key: key, pngData: pngData)
        self.revision &+= 1
        return
      }
      let thumbnail = NSImage(
        cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
      self.thumbnails.setObject(thumbnail, forKey: key)
      self.revision &+= 1
    }
  }

  func clearPreviews() {
    previewGeneration &+= 1
    for task in pendingPreviews.values { task.cancel() }
    pendingPreviews.removeAll()
    previews.removeAllObjects()
  }
}

@MainActor
private final class ClipboardAppMetadataCache {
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

private enum ClipboardKindFilter: Hashable, CaseIterable {
  case all, text, image

  var title: String {
    switch self {
    case .all: "全部"
    case .text: "文本"
    case .image: "图片"
    }
  }

  var entryKind: ClipboardEntryKind? {
    switch self {
    case .all: nil
    case .text: .text
    case .image: .image
    }
  }

  init(kind: ClipboardEntryKind?) {
    switch kind {
    case nil: self = .all
    case .text: self = .text
    case .image: self = .image
    }
  }
}

private struct ClipboardHistoryView: View {
  @ObservedObject var model: ClipboardController
  @ObservedObject var selection: ClipboardPanelSelection
  @ObservedObject var imageCache: ClipboardImageCache
  let appCache: ClipboardAppMetadataCache
  let onCopy: () -> Void
  let onFilterChanged: () -> Void
  let onOpenSettings: () -> Void

  private var entries: [ClipboardEntry] {
    model.filteredEntries(
      query: selection.query, pinnedOnly: selection.pinnedOnly, kind: selection.kindFilter)
  }

  private var selectedEntry: ClipboardEntry? {
    entries.first(where: { $0.id == selection.id }) ?? entries.first
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      filterBar.padding(.horizontal, 16)

      if model.captureStatus != .monitoring {
        statusRow.padding(.horizontal, 16)
      }

      Divider()

      if entries.isEmpty {
        emptyState
      } else {
        HStack(spacing: 0) {
          resultsList.frame(width: 310)
          Divider()
          previewPane.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }

      Divider()
      actionRow.padding(.horizontal, 16).padding(.bottom, 8)
    }
    .font(.system(size: 12))
    .accessibilityIdentifier("devpilot.clipboard.history")
    .onChange(of: entries.map(\.id)) { _, ids in
      if selection.id.map(ids.contains) != true {
        onFilterChanged()
      }
    }
  }

  private var filterBar: some View {
    HStack(spacing: 12) {
      Picker(
        "类型筛选",
        selection: Binding(
          get: { ClipboardKindFilter(kind: selection.kindFilter) },
          set: { filter in
            if selection.kindFilter != filter.entryKind {
              selection.kindFilter = filter.entryKind
              onFilterChanged()
            }
          })
      ) {
        ForEach(ClipboardKindFilter.allCases, id: \.self) { filter in
          Text(filter.title).tag(filter)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .frame(width: 156)
      .accessibilityLabel("类型筛选")
      .accessibilityIdentifier("devpilot.clipboard.kindFilter")

      Toggle("只看固定", isOn: $selection.pinnedOnly)
        .toggleStyle(.checkbox)
        .accessibilityIdentifier("devpilot.clipboard.pinnedOnly")
        .onChange(of: selection.pinnedOnly) { _, _ in onFilterChanged() }

      Spacer()

      Button("剪贴板设置", action: onOpenSettings)
        .accessibilityIdentifier("devpilot.clipboard.openSettings")
    }
  }

  private var statusRow: some View {
    HStack {
      Text(model.captureStatusMessage).foregroundStyle(.secondary)
      Spacer(minLength: 4)
      switch model.captureStatus {
      case .paused:
        Button("恢复采集", action: model.retryCapture)
      case .permissionDenied, .readUnavailable:
        Button("系统设置", action: model.openPermissionSettings)
        Button("重试", action: model.retryCapture)
      case .disabled, .sessionUnavailable, .storageUnavailable, .settingsUnavailable, .monitoring:
        EmptyView()
      }
    }
    .font(.caption)
    .accessibilityIdentifier("devpilot.clipboard.captureStatus")
  }

  private var emptyState: some View {
    let isUnfiltered =
      selection.query.isEmpty && !selection.pinnedOnly && selection.kindFilter == nil
    return VStack(spacing: 5) {
      Text(isUnfiltered ? "还没有剪贴板历史" : "没有匹配的历史")
        .font(.headline)
      if isUnfiltered, model.captureStatus == .disabled {
        Text("可在设置中启用历史采集。").foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("devpilot.clipboard.empty")
  }

  private var resultsList: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 3) {
          ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            row(entry, index: index).id(entry.id)
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
      }
      .onChange(of: selection.id) { _, id in
        if let id { reader.scrollTo(id) }
      }
      .accessibilityIdentifier("devpilot.clipboard.results")
    }
  }

  private func row(_ entry: ClipboardEntry, index: Int) -> some View {
    let isSelected = selection.id == entry.id
    return Button {
      selection.id = entry.id
    } label: {
      HStack(alignment: .center, spacing: 8) {
        rowSourceIcon(for: entry)
        if entry.kind == .image {
          imageRowSummary(for: entry)
        } else {
          textRowSummary(for: entry)
        }
        Spacer(minLength: 4)
        HStack(spacing: 5) {
          if entry.isPinned {
            Image(systemName: "pin.fill")
              .font(.system(size: 10))
              .foregroundStyle(.secondary)
              .accessibilityLabel("已固定")
          }
          if isSelected {
            Text("↩")
              .font(.system(size: 11, weight: .medium, design: .monospaced))
              .foregroundStyle(.secondary)
          } else if index < 9 {
            Text("⌘\(index + 1)")
              .font(.system(size: 10, weight: .regular, design: .monospaced))
              .foregroundStyle(.tertiary)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .contentShape(Rectangle())
      .background(
        isSelected ? Color.accentColor.opacity(0.18) : .clear,
        in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .simultaneousGesture(
      TapGesture(count: 2).onEnded {
        selection.id = entry.id
        onCopy()
      }
    )
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityHint("选中以预览，双击或按回车复制")
    .accessibilityIdentifier("devpilot.clipboard.entry.\(entry.id.uuidString)")
  }

  @ViewBuilder
  private func rowSourceIcon(for entry: ClipboardEntry) -> some View {
    if let appIcon = appCache.icon(for: entry.sourceBundleID) {
      Image(nsImage: appIcon)
        .resizable()
        .interpolation(.high)
        .frame(width: 20, height: 20)
    } else {
      Image(systemName: entry.kind == .image ? "photo" : "doc.text")
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .frame(width: 20, height: 20)
    }
  }

  private func imageRowSummary(for entry: ClipboardEntry) -> some View {
    HStack(alignment: .center, spacing: 7) {
      rowThumbnail(for: entry)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: entry.displayTitle)
          .font(.system(size: 12, weight: .medium))
          .lineLimit(1)
          .foregroundStyle(.primary)
        rowMetadataSubtitle(for: entry)
      }
    }
  }

  /// Keeps the thumbnail slot reserved so the row does not reflow when the decode lands.
  @ViewBuilder
  private func rowThumbnail(for entry: ClipboardEntry) -> some View {
    if let thumbnail = imageCache.thumbnail(for: entry) {
      Image(nsImage: thumbnail)
        .resizable()
        .interpolation(.medium)
        .aspectRatio(contentMode: .fill)
        .frame(width: 28, height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(
          RoundedRectangle(cornerRadius: 4)
            .stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
    } else {
      Color.clear.frame(width: 28, height: 22)
    }
  }

  private func textRowSummary(for entry: ClipboardEntry) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: String(entry.text.prefix(220)))
        .lineLimit(2)
        .foregroundStyle(.primary)
      rowMetadataSubtitle(for: entry)
    }
  }

  private func rowMetadataSubtitle(for entry: ClipboardEntry) -> some View {
    HStack(spacing: 6) {
      Text(entry.copiedAt, style: .relative)
      if entry.isPersisted {
        Text("已保存在本机")
      }
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }

  @ViewBuilder
  private var previewPane: some View {
    if let entry = selectedEntry {
      VStack(alignment: .leading, spacing: 0) {
        switch entry.kind {
        case .image:
          imagePreviewContent(for: entry)
        case .text:
          textPreviewContent(for: entry)
        }
        Divider()
        previewFooter(for: entry)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      emptyState
    }
  }

  private func imagePreviewContent(for entry: ClipboardEntry) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 8)
        .fill(Color(nsColor: .underPageBackgroundColor))
      if let nsImage = imageCache.image(for: entry) {
        Image(nsImage: nsImage)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fit)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(12)
      } else {
        VStack(spacing: 6) {
          Image(systemName: "photo")
            .font(.system(size: 28))
            .foregroundStyle(.secondary)
          Text("无法预览图片")
            .foregroundStyle(.secondary)
        }
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
    )
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("devpilot.clipboard.preview.image")
  }

  private func textPreviewContent(for entry: ClipboardEntry) -> some View {
    ScrollView {
      Text(verbatim: entry.text)
        .font(.system(size: 13))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("devpilot.clipboard.preview.text")
  }

  private func previewFooter(for entry: ClipboardEntry) -> some View {
    let sourceName = appCache.displayName(for: entry.sourceBundleID) ?? entry.sourceBundleID
    let timestamp = entry.copiedAt.formatted(date: .abbreviated, time: .standard)
    return VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Text("Copied \(timestamp)")
        if let sourceName {
          Text("·")
          Text(verbatim: sourceName)
            .lineLimit(1)
        }
      }
      HStack(spacing: 6) {
        switch entry.kind {
        case .image:
          if let image = entry.image {
            Text("\(image.pixelWidth) × \(image.pixelHeight)")
            Text("·")
            Text(ClipboardEntry.formattedByteSize(image.pngData.count))
            Text("·")
            Text("PNG")
          }
        case .text:
          Text("\(entry.text.count) 字符")
          Text("·")
          Text(ClipboardEntry.formattedByteSize(entry.text.utf8.count))
          Text("·")
          Text("\(Self.lineCount(of: entry.text)) 行")
        }
        if entry.isPersisted {
          Text("·")
          Text("已保存在本机")
        }
      }
    }
    .font(.caption)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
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

  private var actionRow: some View {
    HStack(spacing: 8) {
      if let status = model.operationStatus, status.isError {
        Label(status.message, systemImage: "exclamationmark.circle")
          .foregroundStyle(.orange).lineLimit(2)
          .accessibilityIdentifier("devpilot.clipboard.operationStatus")
      } else {
        Text("↑↓ 选择  ·  ↩ / ⌘C / ⌘1-9 复制  ·  Esc 关闭")
          .foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      if let entry = selectedEntry {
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
        Button("复制", action: onCopy)
          .disabled(model.isHistoryBusy)
          .accessibilityIdentifier("devpilot.clipboard.copy")
      }
    }
    .frame(minHeight: 28)
  }
}
