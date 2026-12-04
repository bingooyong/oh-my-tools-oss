import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import SwiftUI

@MainActor
final class ClipboardPanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
  var onOpenSettings: @MainActor () -> Void = {}

  private let model: ClipboardController
  private let selection = ClipboardPanelSelection()
  private weak var searchField: NSTextField?
  private weak var previousWindow: NSWindow?
  private var previousApplication: NSRunningApplication?
  private var copyFeedbackTask: Task<Void, Never>?

  init(model: ClipboardController) {
    self.model = model
    super.init(window: nil)
  }

  required init?(coder: NSCoder) { nil }

  func show() {
    if let window, window.isVisible {
      if copyFeedbackTask == nil { orderFront(window) }
      return
    }

    close()
    let foreground = NSWorkspace.shared.frontmostApplication
    if foreground?.processIdentifier == NSRunningApplication.current.processIdentifier {
      previousWindow = NSApp.keyWindow
    } else {
      previousApplication = foreground
    }
    selection.query = ""
    selection.pinnedOnly = false
    selection.id = model.entries.first?.id
    selection.didCopy = false

    let panel = makePanel()
    window = panel
    panel.center()
    orderFront(panel)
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
      contentRect: NSRect(x: 0, y: 0, width: 530, height: 465),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "剪贴板历史"
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.clipboard.window")
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = true
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.contentMinSize = NSSize(width: 350, height: 270)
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
        model: model, selection: selection, onCopy: { [weak self] in self?.copySelected() },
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
    copyFeedbackTask?.cancel()
    copyFeedbackTask = nil
    guard let panel = window else { return }
    let shouldRestore =
      restoringFocus && panel.isKeyWindow && NSApp.isActive
      && NSWorkspace.shared.frontmostApplication?.processIdentifier
        == NSRunningApplication.current.processIdentifier
    panel.delegate = nil
    panel.orderOut(nil)
    panel.close()
    window = nil
    searchField = nil
    if shouldRestore {
      if let previousWindow, previousWindow.isVisible {
        previousWindow.makeKey()
      } else if let previousApplication, !previousApplication.isTerminated {
        NSApp.yieldActivation(to: previousApplication)
        _ = previousApplication.activate(from: .current, options: [])
      }
    }
    previousWindow = nil
    previousApplication = nil
    selection.query = ""
    selection.id = nil
    selection.didCopy = false
  }

  private func openSettings() {
    dismiss(restoringFocus: false)
    onOpenSettings()
  }

  private var results: [ClipboardEntry] {
    model.filteredEntries(query: selection.query, pinnedOnly: selection.pinnedOnly)
  }

  private func selectFirstResult() { selection.id = results.first?.id }

  private func handleKey(_ event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let editor = searchField?.currentEditor() as? NSTextView
    // Let the active input method consume its candidate navigation and commit keys.
    guard editor?.hasMarkedText() != true else { return false }

    if modifiers.isEmpty, event.keyCode == kVK_Escape {
      dismiss(restoringFocus: true)
      return true
    }
    if copyFeedbackTask != nil { return true }

    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
      copySelected()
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
    guard copyFeedbackTask == nil, let id = selection.id,
      results.contains(where: { $0.id == id }), model.copy(id: id)
    else { return }
    selection.didCopy = true
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: "已复制", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    copyFeedbackTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
      self?.dismiss(restoringFocus: true)
    }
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
  @Published var id: UUID?
  @Published var didCopy = false
}

private struct ClipboardHistoryView: View {
  @ObservedObject var model: ClipboardController
  @ObservedObject var selection: ClipboardPanelSelection
  let onCopy: () -> Void
  let onFilterChanged: () -> Void
  let onOpenSettings: () -> Void

  private var entries: [ClipboardEntry] {
    model.filteredEntries(query: selection.query, pinnedOnly: selection.pinnedOnly)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Toggle("只看固定", isOn: $selection.pinnedOnly)
          .toggleStyle(.checkbox)
          .accessibilityIdentifier("devpilot.clipboard.pinnedOnly")
          .onChange(of: selection.pinnedOnly) { _, _ in onFilterChanged() }
        Spacer()
        Button("剪贴板设置", action: onOpenSettings)
          .accessibilityIdentifier("devpilot.clipboard.openSettings")
      }
      .padding(.horizontal, 16)

      if model.captureStatus != .monitoring {
        statusRow.padding(.horizontal, 16)
      }

      if entries.isEmpty {
        emptyState
      } else {
        resultsList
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

  private var statusRow: some View {
    HStack {
      Text(model.captureStatus.message).foregroundStyle(.secondary)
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
    VStack(spacing: 5) {
      Text(selection.query.isEmpty && !selection.pinnedOnly ? "还没有剪贴板历史" : "没有匹配的历史")
        .font(.headline)
      if selection.query.isEmpty && !selection.pinnedOnly {
        if model.captureStatus == .disabled {
          Text("可在设置中启用历史采集。").foregroundStyle(.secondary)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("devpilot.clipboard.empty")
  }

  private var resultsList: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          ForEach(entries) { entry in
            row(entry).id(entry.id)
          }
        }
        .padding(.horizontal, 12)
      }
      .onChange(of: selection.id) { _, id in
        if let id { reader.scrollTo(id) }
      }
      .accessibilityIdentifier("devpilot.clipboard.results")
    }
  }

  private func row(_ entry: ClipboardEntry) -> some View {
    let isSelected = selection.id == entry.id
    return Button {
      selection.id = entry.id
    } label: {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: String(entry.text.prefix(220)))
            .lineLimit(2)
            .foregroundStyle(.primary)
          HStack(spacing: 6) {
            Text(entry.copiedAt, style: .relative)
            if entry.isPersisted {
              Text("已保存在本机")
            }
          }
          .font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        if entry.isPinned {
          Image(systemName: "pin.fill").foregroundStyle(.secondary).accessibilityLabel("已固定")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .contentShape(Rectangle())
      .background(
        isSelected ? Color.accentColor.opacity(0.16) : .clear,
        in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .disabled(selection.didCopy)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityHint("选中以管理或复制")
    .accessibilityIdentifier("devpilot.clipboard.entry.\(entry.id.uuidString)")
  }

  private var actionRow: some View {
    HStack(spacing: 8) {
      if selection.didCopy {
        Label("已复制", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green).accessibilityIdentifier("devpilot.clipboard.copied")
      } else if let status = model.operationStatus, status.isError {
        Label(status.message, systemImage: "exclamationmark.circle")
          .foregroundStyle(.orange).lineLimit(2)
          .accessibilityIdentifier("devpilot.clipboard.operationStatus")
      } else {
        Text("↑↓ 选择  ·  ↩ / ⌘C 复制  ·  Esc 关闭")
          .foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      if let entry = entries.first(where: { $0.id == selection.id }) {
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
        .disabled(selection.didCopy || model.isHistoryBusy)
        .accessibilityLabel("管理所选历史")
        .accessibilityIdentifier("devpilot.clipboard.manage")
        Button("复制", action: onCopy)
          .disabled(selection.didCopy || model.isHistoryBusy)
          .accessibilityIdentifier("devpilot.clipboard.copy")
      }
    }
    .frame(minHeight: 28)
  }
}
