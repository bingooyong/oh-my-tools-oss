import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import SwiftUI
import UniformTypeIdentifiers

/// Transient test result rendered inside the workflow editor inspector.
/// Secret values (such as generated passwords) remain isolated here and never enter shared settings output.
struct WorkflowTestCandidate: Equatable, Sendable {
  let title: String
  let subtitle: String
  let value: String
  let isSecret: Bool

  init(title: String, subtitle: String = "", value: String, isSecret: Bool) {
    self.title = title
    self.subtitle = subtitle
    self.value = value
    self.isSecret = isSecret
  }
}

/// Native SwiftUI workflow library, visual node-graph editor, and selection inspector.
struct AlfredWorkflowEditorView: View {
  private let documents: [WorkflowDocument]
  private let loadError: String?
  private let hotKeyErrors: [String]
  private let onHotKeyRecording: (Bool) -> Void
  private let isEntryApproved: (WorkflowDocument, String) -> Bool
  private let isEntryRemembered: (WorkflowDocument, String) -> Bool
  private let authorizationChanges: AnyPublisher<Void, Never>
  private let onImport: (URL) throws -> WorkflowDocument
  private let onSave: (WorkflowDocument) throws -> Void
  private let onDelete: (UUID) throws -> Void
  private let onApprove: ((WorkflowDocument, String) async throws -> Void)?
  private let onRemember: ((WorkflowDocument, String) async throws -> Void)?
  private let onRememberEntries: (([WorkflowDocument], Set<UUID>) async throws -> Void)?
  private let onRevoke: ((WorkflowDocument, String) -> Void)?
  private let onExport: ((WorkflowDocument) throws -> Data)?
  private let onTest: (WorkflowDocument, String, String) -> Void
  private let testStatus: String?
  private let transientCandidate: WorkflowTestCandidate?
  private let onCopyCandidate: ((String, Bool) -> Void)?
  private let onClearTransientCandidate: (() -> Void)?
  private let isRunningTest: Bool
  private let onCancelTest: (() -> Void)?
  private let importURLProvider: (() -> URL?)?
  private let exportURLProvider: ((String) -> URL?)?
  private let auxiliarySettings: AnyView?

  @StateObject private var store: WorkflowEditorStore
  @StateObject private var popout = WorkflowEditorPopoutController()

  init(
    documents: [WorkflowDocument],
    loadError: String? = nil,
    hotKeyErrors: [String] = [],
    onHotKeyRecording: @escaping (Bool) -> Void = { _ in },
    isEntryApproved: @escaping (WorkflowDocument, String) -> Bool = { _, _ in false },
    isEntryRemembered: @escaping (WorkflowDocument, String) -> Bool = { _, _ in false },
    authorizationChanges: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher(),
    onImport: @escaping (URL) throws -> WorkflowDocument,
    onSave: @escaping (WorkflowDocument) throws -> Void,
    onDelete: @escaping (UUID) throws -> Void,
    onApprove: ((WorkflowDocument, String) async throws -> Void)? = nil,
    onRemember: ((WorkflowDocument, String) async throws -> Void)? = nil,
    onRememberEntries: (([WorkflowDocument], Set<UUID>) async throws -> Void)? = nil,
    onRevoke: ((WorkflowDocument, String) -> Void)? = nil,
    onExport: ((WorkflowDocument) throws -> Data)? = nil,
    onTest: @escaping (WorkflowDocument, String, String) -> Void,
    testStatus: String? = nil,
    transientCandidate: WorkflowTestCandidate? = nil,
    onCopyCandidate: ((String, Bool) -> Void)? = nil,
    onClearTransientCandidate: (() -> Void)? = nil,
    isRunningTest: Bool = false,
    onCancelTest: (() -> Void)? = nil,
    importURLProvider: (() -> URL?)? = nil,
    exportURLProvider: ((String) -> URL?)? = nil,
    auxiliarySettings: AnyView? = nil,
    initialStore: WorkflowEditorStore? = nil
  ) {
    self.documents = documents
    self.loadError = loadError
    self.hotKeyErrors = hotKeyErrors
    self.onHotKeyRecording = onHotKeyRecording
    self.isEntryApproved = isEntryApproved
    self.isEntryRemembered = isEntryRemembered
    self.authorizationChanges = authorizationChanges
    self.onImport = onImport
    self.onSave = onSave
    self.onDelete = onDelete
    self.onApprove = onApprove
    self.onRemember = onRemember
    self.onRememberEntries = onRememberEntries
    self.onRevoke = onRevoke
    self.onExport = onExport
    self.onTest = onTest
    self.testStatus = testStatus
    self.transientCandidate = transientCandidate
    self.onCopyCandidate = onCopyCandidate
    self.onClearTransientCandidate = onClearTransientCandidate
    self.isRunningTest = isRunningTest
    self.onCancelTest = onCancelTest
    self.importURLProvider = importURLProvider
    self.exportURLProvider = exportURLProvider
    self.auxiliarySettings = auxiliarySettings
    _store = StateObject(wrappedValue: initialStore ?? WorkflowEditorStore())
  }

  private var hostContext: WorkflowEditorHostContext {
    WorkflowEditorHostContext(
      documents: documents,
      loadError: loadError,
      hotKeyErrors: hotKeyErrors,
      onHotKeyRecording: onHotKeyRecording,
      isEntryApproved: isEntryApproved,
      isEntryRemembered: isEntryRemembered,
      onImport: onImport,
      onSave: onSave,
      onDelete: onDelete,
      onApprove: onApprove,
      onRemember: onRemember,
      onRememberEntries: onRememberEntries,
      onRevoke: onRevoke,
      onExport: onExport,
      onTest: onTest,
      testStatus: testStatus,
      transientCandidate: transientCandidate,
      onCopyCandidate: onCopyCandidate,
      onClearTransientCandidate: onClearTransientCandidate,
      isRunningTest: isRunningTest,
      onCancelTest: onCancelTest,
      importURLProvider: importURLProvider,
      exportURLProvider: exportURLProvider,
      auxiliarySettings: auxiliarySettings)
  }

  var body: some View {
    Group {
      if popout.isPresented {
        VStack(spacing: 10) {
          Label("正在独立窗口中编辑工作流", systemImage: "macwindow")
            .font(.subheadline.weight(.semibold))
          Text("所有更改与保存状态同步显示在独立编辑器窗口中。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(.secondary)
          HStack(spacing: 8) {
            Button("聚焦编辑窗口") {
              popout.present(store: store, context: hostContext)
            }
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .controlSize(.small)
            Button("切回内嵌编辑") {
              popout.close()
            }
            .buttonStyle(DevPilotButtonStyle())
            .controlSize(.small)
            if let auxiliarySettings { auxiliarySettings }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .padding(16)
        .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
      } else {
        WorkflowEditorWorkspaceView(
          store: store,
          context: hostContext,
          isPopoutWindow: false,
          onTogglePopout: { popout.present(store: store, context: hostContext) }
        )
      }
    }
    .onAppear {
      store.sync(documents: documents)
    }
    .onChange(of: documents) { _, updated in
      store.sync(documents: updated)
      popout.update(context: hostContext)
    }
    .onChange(of: store.selectedDocumentID) { _, _ in
      onClearTransientCandidate?()
    }
    .onChange(of: store.selectedTestTriggerID) { _, _ in
      onClearTransientCandidate?()
    }
    .onChange(of: store.selectedDraft) { _, _ in
      onClearTransientCandidate?()
    }
    .onChange(of: testStatus) { _, _ in popout.update(context: hostContext) }
    .onChange(of: transientCandidate) { _, _ in popout.update(context: hostContext) }
    .onChange(of: isRunningTest) { _, _ in popout.update(context: hostContext) }
    .onChange(of: loadError) { _, _ in popout.update(context: hostContext) }
    .onChange(of: hotKeyErrors) { _, _ in popout.update(context: hostContext) }
    .onReceive(authorizationChanges) { _ in
      // The independent window observes the same editor store but has its own view hierarchy.
      if popout.isPresented { store.objectWillChange.send() }
    }
    .onDisappear {
      popout.close()
      onClearTransientCandidate?()
    }
    .accessibilityIdentifier("devpilot.workflow.editor")
  }
}

// MARK: - Host Context & Pop-Out Window Controller

@MainActor
private struct WorkflowEditorHostContext {
  let documents: [WorkflowDocument]
  let loadError: String?
  let hotKeyErrors: [String]
  let onHotKeyRecording: (Bool) -> Void
  let isEntryApproved: (WorkflowDocument, String) -> Bool
  let isEntryRemembered: (WorkflowDocument, String) -> Bool
  let onImport: (URL) throws -> WorkflowDocument
  let onSave: (WorkflowDocument) throws -> Void
  let onDelete: (UUID) throws -> Void
  let onApprove: ((WorkflowDocument, String) async throws -> Void)?
  let onRemember: ((WorkflowDocument, String) async throws -> Void)?
  let onRememberEntries: (([WorkflowDocument], Set<UUID>) async throws -> Void)?
  let onRevoke: ((WorkflowDocument, String) -> Void)?
  let onExport: ((WorkflowDocument) throws -> Data)?
  let onTest: (WorkflowDocument, String, String) -> Void
  let testStatus: String?
  let transientCandidate: WorkflowTestCandidate?
  let onCopyCandidate: ((String, Bool) -> Void)?
  let onClearTransientCandidate: (() -> Void)?
  let isRunningTest: Bool
  let onCancelTest: (() -> Void)?
  let importURLProvider: (() -> URL?)?
  let exportURLProvider: ((String) -> URL?)?
  let auxiliarySettings: AnyView?
}

@MainActor
private final class WorkflowEditorPopoutController: NSObject, ObservableObject, NSWindowDelegate {
  @Published private(set) var isPresented: Bool = false
  private var window: NSWindow?
  private var hostingView: NSHostingView<AnyView>?
  private weak var store: WorkflowEditorStore?
  private var restoresKeyAfterFullScreen = false

  func present(store: WorkflowEditorStore, context: WorkflowEditorHostContext) {
    self.store = store
    let root = AnyView(
      WorkflowEditorWorkspaceView(
        store: store,
        context: context,
        isPopoutWindow: true,
        onTogglePopout: { [weak self] in self?.close() }
      ).devPilotAppearance())
    if let window, let hostingView {
      hostingView.rootView = root
      isPresented = true
      if window.isMiniaturized { window.deminiaturize(nil) }
      window.makeKeyAndOrderFront(nil)
      NSApplication.shared.activate(ignoringOtherApps: true)
      return
    }
    let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    let visibleFrame = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame
    let maxContent = visibleFrame.map { NSWindow.contentRect(forFrameRect: $0, styleMask: style) }
    let width = max(1, min(1600, (maxContent?.width ?? 1624) - 24))
    let height = max(1, min(940, (maxContent?.height ?? 964) - 24))
    let panel = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: style,
      backing: .buffered,
      defer: false)
    panel.title = "工作流编辑器"
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.workflow.editor.window")
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior.insert(.fullScreenPrimary)
    panel.delegate = self
    let hosting = NSHostingView(rootView: root)
    // Let AppKit own the window's resize and zoom limits.
    hosting.sizingOptions = []
    panel.contentView = hosting
    panel.contentMinSize = NSSize(width: min(820, width), height: min(560, height))
    if let visibleFrame {
      panel.setFrameOrigin(
        NSPoint(
          x: visibleFrame.midX - panel.frame.width / 2,
          y: visibleFrame.midY - panel.frame.height / 2))
    } else {
      panel.center()
    }
    window = panel
    hostingView = hosting
    isPresented = true
    panel.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
  }

  func update(context: WorkflowEditorHostContext) {
    guard isPresented, let store, let hostingView else { return }
    hostingView.rootView = AnyView(
      WorkflowEditorWorkspaceView(
        store: store,
        context: context,
        isPopoutWindow: true,
        onTogglePopout: { [weak self] in self?.close() }
      ).devPilotAppearance())
  }

  func close() {
    window?.delegate = nil
    window?.close()
    window = nil
    hostingView = nil
    isPresented = false
    restoresKeyAfterFullScreen = false
  }

  func windowWillClose(_ notification: Notification) {
    window?.delegate = nil
    window = nil
    hostingView = nil
    isPresented = false
    restoresKeyAfterFullScreen = false
  }

  func windowWillExitFullScreen(_ notification: Notification) {
    restoresKeyAfterFullScreen = window?.isKeyWindow == true
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    defer { restoresKeyAfterFullScreen = false }
    guard restoresKeyAfterFullScreen, NSApp.isActive, let window, window.isVisible else { return }
    window.makeKeyAndOrderFront(nil)
  }

  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    restoresKeyAfterFullScreen = false
  }
}

// MARK: - Editor State Store (Per-ID Draft Retention)

enum WorkflowListFilter: String, CaseIterable, Identifiable {
  case all = "全部"
  case enabled = "已启用"
  case needsFix = "需修复"
  var id: Self { self }
}

struct WorkflowDraftEntry: Equatable {
  var draft: WorkflowDocument
  var baseline: WorkflowDocument?
  var importedSnapshot: WorkflowDocument? = nil

  var isNew: Bool { baseline == nil }
  var hasChanges: Bool {
    guard let baseline else { return true }
    return draft != baseline
  }

  /// True when the user has unsaved manual edits that must not be silently overwritten on re-import.
  var hasUnsavedUserEdits: Bool {
    if let importedSnapshot {
      return draft != importedSnapshot
    }
    guard let baseline else {
      return true
    }
    return draft != baseline
  }
}

enum WorkflowImportOutcome: Equatable {
  case insertedNew(UUID)
  case selectedExistingPreview(UUID)
  case replacedCleanPreview(UUID)
  case requiresConflictResolution(UUID)
}

struct PendingImportConflict: Identifiable, Equatable {
  let targetID: UUID
  let existingDraft: WorkflowDocument
  let existingBaseline: WorkflowDocument?
  let incoming: WorkflowDocument
  var id: UUID { targetID }
}

struct PendingApprovalTarget: Identifiable, Equatable {
  let document: WorkflowDocument
  let entry: WorkflowDocument.Entry
  let testInput: String?
  var requestedDuration: WorkflowApprovalDuration? = nil
  var id: UUID { entry.id }
}

enum WorkflowApprovalDuration {
  case session
  case remembered
}

private struct WorkflowBatchApprovalPreview: Identifiable {
  struct Group: Identifiable, Equatable {
    let document: WorkflowDocument
    let entries: [WorkflowDocument.Entry]

    var id: UUID { document.id }
  }

  let id = UUID()
  let groups: [Group]
  let skippedRemembered: Int

  var entryCount: Int { groups.reduce(0) { $0 + $1.entries.count } }
}

@MainActor
final class WorkflowEditorStore: ObservableObject {
  @Published var searchText: String = ""
  @Published var filter: WorkflowListFilter = .all
  @Published var selectedDocumentID: UUID?
  @Published var selectedNodeID: String?
  @Published var selectedTestTriggerID: String?
  @Published var connectingSourceNodeID: String?
  @Published var canvasLocationRevision = 0
  @Published var testInput: String = ""
  @Published var statusMessage: String?
  @Published var statusIsError: Bool = false
  @Published var isApproving: Bool = false
  @Published var pendingApproval: PendingApprovalTarget?
  @Published fileprivate var pendingBatchApproval: WorkflowBatchApprovalPreview?
  @Published var pendingImportConflict: PendingImportConflict?
  @Published var showingDeleteConfirm: Bool = false
  @Published var showingDiscardConfirm: Bool = false

  @Published private var entries: [UUID: WorkflowDraftEntry] = [:]
  @Published private var orderedIDs: [UUID] = []
  @Published private var importedDraftIDs: Set<UUID> = []

  func sync(documents: [WorkflowDocument]) {
    let savedByID = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0) })
    let unsavedNewIDs = orderedIDs.filter { entries[$0]?.isNew == true && savedByID[$0] == nil }

    for doc in documents {
      if var existing = entries[doc.id] {
        if existing.draft == doc {
          existing.baseline = doc
          existing.importedSnapshot = nil
          entries[doc.id] = existing
          importedDraftIDs.remove(doc.id)
        } else if !existing.hasChanges {
          entries[doc.id] = WorkflowDraftEntry(draft: doc, baseline: doc, importedSnapshot: nil)
          importedDraftIDs.remove(doc.id)
        } else {
          // Preserve user's unsaved draft while updating baseline reference.
          existing.baseline = doc
          entries[doc.id] = existing
        }
      } else {
        entries[doc.id] = WorkflowDraftEntry(draft: doc, baseline: doc, importedSnapshot: nil)
      }
    }

    for id in Array(entries.keys) where savedByID[id] == nil {
      if entries[id]?.hasChanges == false {
        entries.removeValue(forKey: id)
        importedDraftIDs.remove(id)
      }
    }

    var nextOrder: [UUID] = []
    var seen = Set<UUID>()
    for id in unsavedNewIDs where entries[id] != nil && seen.insert(id).inserted {
      nextOrder.append(id)
    }
    for doc in documents where seen.insert(doc.id).inserted {
      nextOrder.append(doc.id)
    }
    for id in orderedIDs where entries[id] != nil && seen.insert(id).inserted {
      nextOrder.append(id)
    }
    orderedIDs = nextOrder

    if selectedDocumentID == nil || selectedDocumentID.flatMap({ entries[$0] }) == nil {
      selectedDocumentID = orderedIDs.first
      syncSelectionsForCurrentDocument()
    } else {
      ensureValidNodeAndEntrySelection()
    }
  }

  var allDrafts: [WorkflowDocument] {
    orderedIDs.compactMap { entries[$0]?.draft }
  }

  var filteredDrafts: [WorkflowDocument] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return allDrafts.filter { doc in
      let matchesQuery: Bool
      if query.isEmpty {
        matchesQuery = true
      } else {
        let keywordMatch = doc.nodes.contains {
          $0.kind == .keyword && $0.keyword.localizedCaseInsensitiveContains(query)
        }
        let bundleMatch = doc.sourceBundleID?.localizedCaseInsensitiveContains(query) ?? false
        matchesQuery =
          doc.name.localizedCaseInsensitiveContains(query) || keywordMatch || bundleMatch
      }
      guard matchesQuery else { return false }
      switch filter {
      case .all: return true
      case .enabled: return doc.isEnabled
      case .needsFix: return Self.hasBlockingIssue(doc)
      }
    }
  }

  var selectedEntry: WorkflowDraftEntry? {
    selectedDocumentID.flatMap { entries[$0] }
  }

  var selectedDraft: WorkflowDocument? {
    selectedEntry?.draft
  }

  var selectedSavedDocument: WorkflowDocument? {
    selectedEntry?.baseline
  }

  var selectedNode: WorkflowDocument.Node? {
    guard let draft = selectedDraft, let selectedNodeID else { return nil }
    return draft.nodes.first { $0.id == selectedNodeID }
  }

  func entry(for id: UUID) -> WorkflowDraftEntry? {
    entries[id]
  }

  func isImportedDraft(_ id: UUID) -> Bool {
    importedDraftIDs.contains(id) || entries[id]?.importedSnapshot != nil
  }

  func selectDocument(_ id: UUID, clearTransient: (() -> Void)? = nil) {
    guard entries[id] != nil else { return }
    if selectedDocumentID != id {
      clearTransient?()
      selectedDocumentID = id
      connectingSourceNodeID = nil
      statusMessage = nil
      statusIsError = false
      syncSelectionsForCurrentDocument()
    }
  }

  func syncSelectionsForCurrentDocument() {
    guard let draft = selectedDraft else {
      selectedNodeID = nil
      selectedTestTriggerID = nil
      connectingSourceNodeID = nil
      return
    }
    let firstKeyword = draft.nodes.first { $0.kind == .keyword }
    selectedNodeID = firstKeyword?.id ?? draft.nodes.first?.id
    selectedTestTriggerID = firstKeyword?.id
    connectingSourceNodeID = nil
  }

  private func ensureValidNodeAndEntrySelection() {
    guard let draft = selectedDraft else {
      selectedNodeID = nil
      selectedTestTriggerID = nil
      return
    }
    if let selectedNodeID, !draft.nodes.contains(where: { $0.id == selectedNodeID }) {
      self.selectedNodeID = draft.nodes.first?.id
    }
    let triggers = draft.nodes.filter { $0.kind == .keyword }
    if let triggerID = selectedTestTriggerID,
      !triggers.contains(where: { $0.id == triggerID })
    {
      selectedTestTriggerID = triggers.first?.id
    } else if selectedTestTriggerID == nil {
      selectedTestTriggerID = triggers.first?.id
    }
  }

  func createBlank(clearTransient: (() -> Void)? = nil) {
    var blank = WorkflowDocument.makeBlank()
    blank.name = uniqueName(base: "新工作流")
    insertDraft(blank, baseline: nil, clearTransient: clearTransient)
    setStatus("已新建工作流草稿。请填写关键词、连接处理节点并保存。", isError: false)
  }

  func cloneBuiltIn(_ preset: BuiltInWorkflowPreset, clearTransient: (() -> Void)? = nil) {
    let keyword = uniqueKeyword(base: preset.commandAlias + " copy")
    var cloned = WorkflowDocument.cloneBuiltIn(preset, keyword: keyword)
    cloned.name = uniqueName(base: preset.name + "（副本）")
    insertDraft(cloned, baseline: nil, clearTransient: clearTransient)
    setStatus("已从内置模板「\(preset.name)」创建草稿（默认停用），可自由修改后保存。", isError: false)
  }

  func duplicateSelected(clearTransient: (() -> Void)? = nil) {
    guard let draft = selectedDraft else { return }
    var copy = draft.duplicated()
    // Ensure duplicated workflows remain independent local copies and never collide with upstream Alfred bundle updates.
    copy.sourceBundleID = nil
    copy.name = uniqueName(base: draft.name + " 副本")
    insertDraft(copy, baseline: nil, importedSnapshot: nil, clearTransient: clearTransient)
    setStatus("已复制「\(draft.name)」为独立草稿（默认停用，不受上游包更新影响）。", isError: false)
  }

  @discardableResult
  func handleImported(
    _ imported: WorkflowDocument, existingSaved: [WorkflowDocument],
    clearTransient: (() -> Void)? = nil
  ) -> WorkflowImportOutcome {
    let matchedID = findMatchingImportTargetID(for: imported)

    if let targetID = matchedID, let existingEntry = entries[targetID] {
      var incoming = imported
      incoming.id = targetID
      let savedBaseline =
        existingEntry.baseline ?? existingSaved.first(where: { $0.id == targetID })
      let isSameDigest =
        existingEntry.draft.sourceDigest != nil
        && existingEntry.draft.sourceDigest == incoming.sourceDigest

      if isSameDigest && !existingEntry.hasUnsavedUserEdits {
        revealDocument(targetID, clearTransient: clearTransient)
        setStatus("该工作流已在预览列表中，已为你定位到现有条目。", isError: false)
        return .selectedExistingPreview(targetID)
      }

      if existingEntry.hasUnsavedUserEdits {
        revealDocument(targetID, clearTransient: clearTransient)
        pendingImportConflict = PendingImportConflict(
          targetID: targetID,
          existingDraft: existingEntry.draft,
          existingBaseline: savedBaseline,
          incoming: incoming)
        setStatus(
          "「\(existingEntry.draft.name)」有未保存修改，已暂停替换；请选择保留当前修改或放弃后载入新导入版本。",
          isError: true)
        return .requiresConflictResolution(targetID)
      }

      replaceEntryWithImport(
        id: targetID, incoming: incoming, baseline: savedBaseline, clearTransient: clearTransient)
      let blockingCount = incoming.compiledEntries().filter { !$0.isRunnable }.count
      if savedBaseline != nil {
        setStatus(
          "已导入更新草稿（同来源新版本）。保存此版本将替换之前已保存的工作流图并需要重新授权。",
          isError: false)
      } else if blockingCount > 0 {
        setStatus(
          "已将同来源未保存预览更新为新版本。有 \(blockingCount) 个入口包含需替换的节点。",
          isError: false)
      } else {
        setStatus("已将同来源未保存预览更新为新版本（默认停用）。检查无误后可保存并启用。", isError: false)
      }
      return .replacedCleanPreview(targetID)
    }

    let savedBaseline = existingSaved.first { $0.id == imported.id }
    insertDraft(
      imported, baseline: savedBaseline, importedSnapshot: imported, clearTransient: clearTransient)
    importedDraftIDs.insert(imported.id)

    let blockingCount = imported.compiledEntries().filter { !$0.isRunnable }.count
    if savedBaseline != nil && savedBaseline != imported {
      setStatus(
        "已导入更新草稿（同来源新版本）。保存此版本将替换之前已保存的工作流图并需要重新授权。",
        isError: false)
    } else if blockingCount > 0 {
      setStatus(
        "已导入「\(imported.name)」草稿（默认停用）。有 \(blockingCount) 个入口包含需替换的节点。",
        isError: false)
    } else {
      setStatus("已导入「\(imported.name)」草稿（默认停用）。检查无误后可保存并启用。", isError: false)
    }
    return .insertedNew(imported.id)
  }

  func resolveImportConflictKeepDirty() {
    guard let conflict = pendingImportConflict else { return }
    pendingImportConflict = nil
    setStatus("已保留「\(conflict.existingDraft.name)」的未保存修改，未导入新版本。", isError: false)
  }

  func resolveImportConflictDiscardAndLoadIncoming(clearTransient: (() -> Void)? = nil) {
    guard let conflict = pendingImportConflict else { return }
    pendingImportConflict = nil
    replaceEntryWithImport(
      id: conflict.targetID,
      incoming: conflict.incoming,
      baseline: conflict.existingBaseline,
      clearTransient: clearTransient)
    setStatus(
      "已放弃先前的未保存修改，并载入「\(conflict.incoming.name)」的新导入预览。",
      isError: false)
  }

  private func findMatchingImportTargetID(for imported: WorkflowDocument) -> UUID? {
    if entries[imported.id] != nil {
      return imported.id
    }
    guard let bundleID = imported.sourceBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
      !bundleID.isEmpty
    else {
      return nil
    }
    for id in orderedIDs {
      guard let entry = entries[id] else { continue }
      let draftBundle = entry.draft.sourceBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
      let baselineBundle = entry.baseline?.sourceBundleID?.trimmingCharacters(
        in: .whitespacesAndNewlines)
      if draftBundle == bundleID || baselineBundle == bundleID {
        return id
      }
    }
    return nil
  }

  private func revealDocument(_ id: UUID, clearTransient: (() -> Void)?) {
    searchText = ""
    filter = .all
    if selectedDocumentID != id {
      clearTransient?()
      selectedDocumentID = id
      connectingSourceNodeID = nil
      syncSelectionsForCurrentDocument()
    }
  }

  private func replaceEntryWithImport(
    id: UUID, incoming: WorkflowDocument, baseline: WorkflowDocument?,
    clearTransient: (() -> Void)?
  ) {
    clearTransient?()
    entries[id] = WorkflowDraftEntry(
      draft: incoming, baseline: baseline, importedSnapshot: incoming)
    importedDraftIDs.insert(id)
    if !orderedIDs.contains(id) {
      orderedIDs.insert(id, at: 0)
    }
    searchText = ""
    filter = .all
    selectedDocumentID = id
    syncSelectionsForCurrentDocument()
  }

  private func insertDraft(
    _ doc: WorkflowDocument, baseline: WorkflowDocument?,
    importedSnapshot: WorkflowDocument? = nil, clearTransient: (() -> Void)?
  ) {
    clearTransient?()
    entries[doc.id] = WorkflowDraftEntry(
      draft: doc, baseline: baseline, importedSnapshot: importedSnapshot)
    orderedIDs.removeAll { $0 == doc.id }
    orderedIDs.insert(doc.id, at: 0)
    searchText = ""
    filter = .all
    selectedDocumentID = doc.id
    syncSelectionsForCurrentDocument()
  }

  func mutateSelectedDraft(_ transform: (inout WorkflowDocument) -> Void) {
    guard let id = selectedDocumentID, var entry = entries[id] else { return }
    transform(&entry.draft)
    entries[id] = entry
    ensureValidNodeAndEntrySelection()
  }

  func mutateSelectedNode(_ transform: (inout WorkflowDocument.Node) -> Void) {
    guard let nodeID = selectedNodeID else { return }
    mutateSelectedDraft { doc in
      guard let index = doc.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
      transform(&doc.nodes[index])
    }
  }

  func selectNode(_ nodeID: String) {
    if let sourceID = connectingSourceNodeID {
      if sourceID == nodeID {
        connectingSourceNodeID = nil
        setStatus("已取消连线。", isError: false)
        return
      }
      connect(sourceID: sourceID, destinationID: nodeID)
      connectingSourceNodeID = nil
      selectedNodeID = nodeID
      return
    }
    selectedNodeID = nodeID
    if let draft = selectedDraft,
      let node = draft.nodes.first(where: { $0.id == nodeID }),
      node.kind == .keyword
    {
      selectedTestTriggerID = node.id
    }
  }

  func toggleConnectMode(from nodeID: String? = nil) {
    let target = nodeID ?? selectedNodeID
    if let current = connectingSourceNodeID {
      if target == nil || current == target {
        connectingSourceNodeID = nil
        setStatus(nil, isError: false)
      } else {
        connectingSourceNodeID = target
        setStatus("点击画布中的目标节点以建立连线，再次点击当前节点可取消。", isError: false)
      }
    } else if let target {
      connectingSourceNodeID = target
      selectedNodeID = target
      setStatus("连线模式：点击目标节点以建立连接。", isError: false)
    } else {
      setStatus("请先选择一个起始节点。", isError: true)
    }
  }

  func addNode(kind: WorkflowDocument.NodeKind) {
    guard let draft = selectedDraft else { return }
    let anchor = selectedNode ?? draft.nodes.last
    let newX = min(max((anchor?.x ?? 40) + 188, -900_000), 900_000)
    let newY = min(max(anchor?.y ?? 60, -900_000), 900_000)
    var newNode = WorkflowDocument.Node(
      id: "node-" + UUID().uuidString.prefix(8).lowercased(),
      kind: kind,
      x: newX,
      y: newY,
      keyword: kind == .keyword ? uniqueKeyword(base: "wf") : "",
      title: kind == .keyword ? "新建入口" : (kind == .runScript ? kind.shortLabel : ""),
      subtitle: "",
      argument: .optional,
      withSpace: true,
      password: .defaults)
    if kind == .runScript { newNode.script = WorkflowScript() }
    mutateSelectedDraft { doc in
      doc.nodes.append(newNode)
      if let anchor, kind != .keyword, anchor.kind != .notification,
        kind == .notification || (anchor.kind != .clipboard && anchor.kind != .result)
      {
        let edge = WorkflowDocument.Edge(source: anchor.id, destination: newNode.id)
        if !doc.edges.contains(edge) {
          doc.edges.append(edge)
        }
      }
    }
    selectedNodeID = newNode.id
    if kind == .keyword {
      selectedTestTriggerID = newNode.id
    }
    setStatus("已添加节点「\(kind.displayName)」。", isError: false)
  }

  func deleteSelectedNode() {
    guard let nodeID = selectedNodeID else { return }
    mutateSelectedDraft { doc in
      doc.nodes.removeAll { $0.id == nodeID }
      doc.edges.removeAll { $0.source == nodeID || $0.destination == nodeID }
    }
    if connectingSourceNodeID == nodeID {
      connectingSourceNodeID = nil
    }
    selectedNodeID = selectedDraft?.nodes.first?.id
    ensureValidNodeAndEntrySelection()
    setStatus("已删除所选节点及其关联连线。", isError: false)
  }

  func moveNode(id: String, to point: CGPoint) {
    let clampedX = min(max(Double(point.x.rounded()), -900_000), 900_000)
    let clampedY = min(max(Double(point.y.rounded()), -900_000), 900_000)
    mutateSelectedDraft { doc in
      guard let index = doc.nodes.firstIndex(where: { $0.id == id }) else { return }
      doc.nodes[index].x = clampedX
      doc.nodes[index].y = clampedY
    }
  }

  func connect(sourceID: String, destinationID: String) {
    guard sourceID != destinationID else {
      setStatus("不能将节点连接到自身。", isError: true)
      return
    }
    guard let draft = selectedDraft else { return }
    guard draft.nodes.contains(where: { $0.id == sourceID }),
      draft.nodes.contains(where: { $0.id == destinationID })
    else { return }
    let edge = WorkflowDocument.Edge(source: sourceID, destination: destinationID)
    if draft.edges.contains(edge) {
      setStatus("这两个节点之间已存在连线。", isError: false)
      return
    }
    mutateSelectedDraft { doc in
      doc.edges.append(edge)
    }
    setStatus("已建立节点连线。", isError: false)
  }

  func removeEdge(_ edge: WorkflowDocument.Edge) {
    mutateSelectedDraft { doc in
      doc.edges.removeAll { $0.id == edge.id }
    }
    setStatus("已断开连线。", isError: false)
  }

  func normalizeEdge(_ edge: WorkflowDocument.Edge) {
    mutateSelectedDraft { doc in
      guard let index = doc.edges.firstIndex(where: { $0.id == edge.id }) else { return }
      let plain = WorkflowDocument.Edge(source: edge.source, destination: edge.destination)
      doc.edges.remove(at: index)
      if !doc.edges.contains(plain) {
        doc.edges.insert(plain, at: index)
      }
    }
    setStatus("已移除连线上的修饰键与条件限制。", isError: false)
  }

  func autoLayoutSelected() {
    guard let draft = selectedDraft, !draft.nodes.isEmpty else { return }
    let outgoing = Dictionary(grouping: draft.edges, by: \.source)
    let incomingCount = Dictionary(grouping: draft.edges, by: \.destination).mapValues(\.count)
    var roots = draft.nodes.filter { $0.kind == .keyword || (incomingCount[$0.id] ?? 0) == 0 }
    if roots.isEmpty { roots = [draft.nodes[0]] }

    var levelByID: [String: Int] = [:]
    var queue: [(String, Int)] = roots.map { ($0.id, 0) }
    var visited = Set<String>()
    while !queue.isEmpty {
      let (id, level) = queue.removeFirst()
      if visited.contains(id) { continue }
      visited.insert(id)
      levelByID[id] = max(levelByID[id] ?? 0, level)
      for edge in outgoing[id] ?? [] where !visited.contains(edge.destination) {
        queue.append((edge.destination, level + 1))
      }
    }
    for node in draft.nodes where levelByID[node.id] == nil {
      levelByID[node.id] = 0
    }

    var rowByLevel: [Int: Int] = [:]
    mutateSelectedDraft { doc in
      for idx in doc.nodes.indices {
        let level = levelByID[doc.nodes[idx].id] ?? 0
        let row = rowByLevel[level, default: 0]
        rowByLevel[level] = row + 1
        doc.nodes[idx].x = 32 + Double(level) * 188
        doc.nodes[idx].y = 28 + Double(row) * 96
      }
    }
    setStatus("已自动整理节点布局（不影响执行摘要与授权）。", isError: false)
  }

  func saveSelected(using onSave: (WorkflowDocument) throws -> Void) {
    guard let id = selectedDocumentID, let entry = entries[id] else { return }
    do {
      try onSave(entry.draft)
      entries[id] = WorkflowDraftEntry(
        draft: entry.draft, baseline: entry.draft, importedSnapshot: nil)
      importedDraftIDs.remove(id)
      setStatus("已保存「\(entry.draft.name)」。", isError: false)
    } catch {
      setStatus(Self.readableError(error), isError: true)
    }
  }

  func discardSelected(clearTransient: (() -> Void)? = nil) {
    guard let id = selectedDocumentID, let entry = entries[id] else { return }
    clearTransient?()
    if let baseline = entry.baseline {
      entries[id] = WorkflowDraftEntry(draft: baseline, baseline: baseline, importedSnapshot: nil)
      importedDraftIDs.remove(id)
      ensureValidNodeAndEntrySelection()
      setStatus("已恢复上次保存的内容。", isError: false)
    } else {
      entries.removeValue(forKey: id)
      importedDraftIDs.remove(id)
      orderedIDs.removeAll { $0 == id }
      selectedDocumentID = orderedIDs.first
      syncSelectionsForCurrentDocument()
      setStatus("已放弃未保存的工作流草稿。", isError: false)
    }
  }

  func deleteSelected(
    using onDelete: (UUID) throws -> Void, clearTransient: (() -> Void)? = nil
  ) {
    guard let id = selectedDocumentID, let entry = entries[id] else { return }
    clearTransient?()
    if entry.isNew {
      entries.removeValue(forKey: id)
      importedDraftIDs.remove(id)
      orderedIDs.removeAll { $0 == id }
      selectedDocumentID = orderedIDs.first
      syncSelectionsForCurrentDocument()
      setStatus("已移除未保存的草稿。", isError: false)
      return
    }
    do {
      try onDelete(id)
      entries.removeValue(forKey: id)
      importedDraftIDs.remove(id)
      orderedIDs.removeAll { $0 == id }
      selectedDocumentID = orderedIDs.first
      syncSelectionsForCurrentDocument()
      setStatus("已删除工作流「\(entry.draft.name)」。", isError: false)
    } catch {
      setStatus(Self.readableError(error), isError: true)
    }
  }

  func setStatus(_ message: String?, isError: Bool) {
    statusMessage = message
    statusIsError = isError
  }

  static func hasBlockingIssue(_ doc: WorkflowDocument) -> Bool {
    let entries = doc.compiledEntries()
    if entries.isEmpty { return true }
    return entries.contains { !$0.isRunnable }
  }

  static func readableError(_ error: Error) -> String {
    if let localized = error as? LocalizedError, let text = localized.errorDescription,
      !text.isEmpty
    {
      return text
    }
    return "操作失败：\(error.localizedDescription)"
  }

  private func uniqueName(base: String) -> String {
    let existing = Set(allDrafts.map(\.name))
    if !existing.contains(base) { return base }
    var counter = 2
    while existing.contains("\(base) \(counter)") { counter += 1 }
    return "\(base) \(counter)"
  }

  private func uniqueKeyword(base: String) -> String {
    let existing = Set(
      allDrafts.flatMap { doc in
        doc.nodes.filter { $0.kind == .keyword }.map { $0.keyword.lowercased() }
      })
    if !existing.contains(base.lowercased()) { return base }
    var counter = 2
    while existing.contains("\(base) \(counter)".lowercased()) { counter += 1 }
    return "\(base) \(counter)"
  }
}

// MARK: - Workspace Layout (Embedded Settings + Optional Pop-Out Window)

private struct WorkflowEditorWorkspaceView: View {
  private static let libraryWidth: CGFloat = 244
  private static let inspectorWidth: CGFloat = 310
  private static let minimumCanvasWidth: CGFloat = 340
  private static let documentHeaderHeight: CGFloat = 55

  @ObservedObject var store: WorkflowEditorStore
  let context: WorkflowEditorHostContext
  let isPopoutWindow: Bool
  let onTogglePopout: () -> Void

  @Environment(\.devPilotPalette) private var palette
  @State private var showsInspector = true
  @State private var showsLibrary = false
  @State private var showsDocumentInfo = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let loadError = context.loadError {
        Label(loadError, systemImage: "exclamationmark.triangle.fill")
          .font(.system(size: 12))
          .foregroundStyle(palette.warning)
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(palette.warning.opacity(0.10))
          .accessibilityIdentifier("devpilot.workflow.editor.loadError")
      }

      GeometryReader { geometry in
        let compactLibrary =
          geometry.size.width < Self.libraryWidth + Self.inspectorWidth + Self.minimumCanvasWidth
        HStack(alignment: .top, spacing: 0) {
          if !compactLibrary {
            librarySidebar.frame(width: Self.libraryWidth)
          }
          editorDetailArea(
            size: CGSize(
              width: geometry.size.width - (compactLibrary ? 0 : Self.libraryWidth),
              height: geometry.size.height),
            compactLibrary: compactLibrary
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .overlay(alignment: .leading) {
            if compactLibrary && showsLibrary {
              librarySidebar
                .frame(width: Self.libraryWidth)
                .shadow(color: .black.opacity(0.2), radius: 10, x: 4)
                .padding(.top, store.selectedDraft == nil ? 0 : Self.documentHeaderHeight)
            }
          }
        }
      }
    }
    .safeAreaInset(edge: .bottom) {
      if !context.hotKeyErrors.isEmpty {
        ScrollView {
          Text(context.hotKeyErrors.joined(separator: "\n"))
            .font(.callout).foregroundStyle(.red).padding(8)
            .accessibilityIdentifier("devpilot.workflow.shortcut-errors")
        }
        .frame(maxHeight: 76)
      }
    }
    .background(palette.window)
    .foregroundStyle(palette.text)
    .alert("删除此工作流？", isPresented: $store.showingDeleteConfirm) {
      Button("取消", role: .cancel) {}
      Button("删除", role: .destructive) {
        store.deleteSelected(
          using: context.onDelete, clearTransient: context.onClearTransientCandidate)
      }
    } message: {
      Text("删除后将从本地工作流库移除，并撤销该工作流的所有运行授权。")
    }
    .alert("放弃未保存的修改？", isPresented: $store.showingDiscardConfirm) {
      Button("保留修改", role: .cancel) {}
      Button("放弃修改", role: .destructive) {
        store.discardSelected(clearTransient: context.onClearTransientCandidate)
      }
    } message: {
      Text("将恢复到上次保存的版本；其他工作流的未保存草稿不受影响。")
    }
    .sheet(item: $store.pendingApproval) { target in
      WorkflowApprovalSheetView(
        store: store,
        target: target,
        allowsRemembered: context.onRemember != nil && target.requestedDuration != .session,
        allowsSession: context.onApprove != nil && target.requestedDuration != .remembered,
        onCancel: { store.pendingApproval = nil },
        onConfirm: { duration in
          authorizeEntry(
            doc: target.document, entry: target.entry, duration: duration,
            testInput: target.testInput)
        })
    }
    .sheet(item: $store.pendingBatchApproval) { preview in
      WorkflowBatchApprovalSheetView(
        store: store,
        preview: preview,
        onCancel: { store.pendingBatchApproval = nil },
        onConfirm: { confirmBatchApproval(preview) })
    }
    .sheet(item: $store.pendingImportConflict) { conflict in
      WorkflowImportConflictSheetView(
        conflict: conflict,
        onKeepDirty: { store.resolveImportConflictKeepDirty() },
        onDiscardAndLoad: {
          store.resolveImportConflictDiscardAndLoadIncoming(
            clearTransient: context.onClearTransientCandidate)
        })
    }
  }

  // MARK: - Left Library Sidebar

  private var librarySidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text("工作流").font(.system(size: 22, weight: .semibold))
        Spacer()
        Button {
          store.createBlank(clearTransient: context.onClearTransientCandidate)
        } label: {
          Image(systemName: "plus").frame(width: 30, height: 30)
            .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("新建工作流")
        .accessibilityLabel("新建工作流")
        .accessibilityIdentifier("devpilot.workflow.editor.new")
      }
      .padding(.horizontal, 4)
      .padding(.bottom, 21.5)

      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
        TextField("搜索名称、关键词或来源", text: $store.searchText)
          .textFieldStyle(.plain)
          .accessibilityIdentifier("devpilot.workflow.editor.search")
      }
      .font(.system(size: 13))
      .padding(.horizontal, 10)
      .frame(height: 35)
      .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .padding(.bottom, 15.5)

      Picker("筛选工作流", selection: $store.filter) {
        ForEach(WorkflowListFilter.allCases) { item in
          Text(item.rawValue).tag(item)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .controlSize(.large)
      .padding(.horizontal, 4)
      .frame(height: 34)
      .background(palette.panel, in: RoundedRectangle(cornerRadius: 9))
      .accessibilityIdentifier("devpilot.workflow.editor.filter")

      HStack {
        Text("自定义")
        Spacer()
        Text("\(store.allDrafts.count)")
      }
      .font(.system(size: 12)).foregroundStyle(palette.muted)
      .padding(.horizontal, 3)
      .padding(.top, 24)
      .padding(.bottom, 14)

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 8) {
          if store.filteredDrafts.isEmpty {
            VStack(spacing: 8) {
              Image(systemName: "flowchart").font(.title3)
              Text(store.allDrafts.isEmpty ? "暂无自定义工作流" : "没有匹配的工作流")
              Text("点击新建、模板或导入添加工作流。")
                .multilineTextAlignment(.center)
            }
            .font(.system(size: 12))
            .foregroundStyle(palette.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
          } else {
            ForEach(store.filteredDrafts) { doc in
              workflowRow(doc)
            }
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: store.filteredDrafts.count <= 1 ? 69 : .infinity)
      .padding(.horizontal, -4)
      .padding(.bottom, 22)

      HStack(spacing: 8) {
        Menu {
          ForEach(BuiltInWorkflowCatalog.deterministicPresets()) { preset in
            Button {
              store.cloneBuiltIn(preset, clearTransient: context.onClearTransientCandidate)
            } label: {
              Text("\(preset.name) (/wf \(preset.commandAlias))")
            }
          }
        } label: {
          Label("模板", systemImage: "square.grid.2x2")
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: .infinity, minHeight: 33)
        .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
        .help("从内置工作流模板复制")
        .accessibilityIdentifier("devpilot.workflow.editor.cloneTemplate")

        Button {
          importWorkflowFile()
        } label: {
          Label("导入", systemImage: "square.and.arrow.down")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(DevPilotButtonStyle())
        .background {
          if context.importURLProvider != nil {
            WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.importAnchor")
          }
        }
        .accessibilityIdentifier("devpilot.workflow.editor.import")
      }
      .font(.system(size: 13))

      Spacer(minLength: 0)

      DevPilotSettingsDivider()
      HStack(spacing: 10) {
        Button {
          exportSelectedWorkflow()
        } label: {
          Label("导出", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.borderless)
        .disabled(store.selectedDraft == nil)
        .accessibilityIdentifier("devpilot.workflow.editor.export")

        Spacer(minLength: 0)

        Button {
          onTogglePopout()
        } label: {
          Label(
            isPopoutWindow ? "关闭窗口" : "独立窗口",
            systemImage: isPopoutWindow ? "xmark.circle" : "macwindow")
        }
        .buttonStyle(.borderless)
        .background {
          if context.importURLProvider != nil {
            WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.popoutAnchor")
          }
        }
        .accessibilityIdentifier("devpilot.workflow.editor.popout")

        if let auxiliarySettings = context.auxiliarySettings { auxiliarySettings }
      }
      .font(.system(size: 12))
      .frame(height: 53)
    }
    .padding(.horizontal, 16)
    .padding(.top, 22)
    .frame(maxHeight: .infinity, alignment: .topLeading)
    .background(palette.list)
    .overlay(alignment: .trailing) {
      Rectangle().fill(palette.separator).frame(width: 1).allowsHitTesting(false)
    }
  }

  private func workflowRow(_ doc: WorkflowDocument) -> some View {
    let isSelected = store.selectedDocumentID == doc.id
    let isDirty = store.entry(for: doc.id)?.hasChanges ?? false
    let needsFix = WorkflowEditorStore.hasBlockingIssue(doc)
    let statusColor = needsFix ? palette.warning : (doc.isEnabled ? palette.success : palette.muted)
    let keywords = doc.nodes
      .filter { $0.kind == .keyword && !$0.keyword.isEmpty }
      .map(\.keyword)

    return Button {
      store.selectDocument(doc.id, clearTransient: context.onClearTransientCandidate)
      showsLibrary = false
    } label: {
      HStack(spacing: 10) {
        Image(systemName: "point.3.connected.trianglepath.dotted")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(.white)
          .frame(width: 34, height: 34)
          .background(palette.primary.gradient, in: RoundedRectangle(cornerRadius: 8))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 7) {
          Text(doc.name.isEmpty ? "未命名工作流" : doc.name)
            .font(.system(size: 14, weight: .semibold)).lineLimit(1)
          HStack(spacing: 6) {
            Text(keywords.isEmpty ? "未设关键词" : keywords.prefix(2).joined(separator: ", "))
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(palette.sub)
              .lineLimit(1)
            Circle().fill(statusColor).frame(width: 5, height: 5).accessibilityHidden(true)
            Text(needsFix ? "需修复" : (doc.isEnabled ? "已启用" : "停用"))
              .font(.system(size: 12)).foregroundStyle(statusColor)
            if isDirty {
              Image(systemName: "pencil")
                .foregroundStyle(palette.warning)
                .accessibilityLabel("未保存")
                .help("未保存")
            }
          }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, minHeight: 69, alignment: .leading)
      .background(
        isSelected ? palette.primary.opacity(0.18) : Color.clear,
        in: RoundedRectangle(cornerRadius: 11)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 11)
          .strokeBorder(isSelected ? palette.primary.opacity(0.65) : Color.clear, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.workflow.editor.row.\(doc.id.uuidString)")
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
  }

  // MARK: - Right Detail Area

  @ViewBuilder
  private func editorDetailArea(size: CGSize, compactLibrary: Bool) -> some View {
    if let draft = store.selectedDraft, let entryState = store.selectedEntry {
      let compiledEntries = draft.compiledEntries()
      let inlineInspector = size.width >= Self.inspectorWidth + Self.minimumCanvasWidth
      VStack(alignment: .leading, spacing: 0) {
        documentHeader(draft: draft, entryState: entryState, compactLibrary: compactLibrary)

        if let importNotice = importDraftNotice(for: draft, entryState: entryState),
          importNotice.replacesPreviousSavedGraph
        {
          importNoticeBanner(importNotice)
            .padding(.horizontal, 20).padding(.bottom, 7)
        }

        HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 0) {
            WorkflowGraphCanvasView(
              store: store, draft: draft,
              showsInspector: showsInspector,
              onToggleInspector: { showsInspector.toggle() }
            )
            .background {
              if context.importURLProvider != nil {
                WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.canvasAnchor")
              }
            }
            .overlay(alignment: .trailing) {
              if !inlineInspector && showsInspector {
                inspector(draft)
                  .shadow(color: .black.opacity(0.20), radius: 12, x: -3)
              }
            }
            diagnosticsAndTestSection(
              draft: draft, entryState: entryState, compiledEntries: compiledEntries,
              availableHeight: size.height)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)

          if inlineInspector && showsInspector {
            inspector(draft)
          }
        }
      }
      .onChange(of: store.selectedNodeID) { _, selection in
        if selection != nil { showsInspector = true }
      }
    } else {
      VStack(spacing: 12) {
        if compactLibrary {
          libraryButton
        }
        Image(systemName: "flowchart")
          .font(.system(size: 28))
          .foregroundStyle(palette.muted)
        Text("选择或导入一个工作流")
          .font(DevPilotTypography.sectionTitle)
        Text("支持导入本地 .alfredworkflow 或 MacDevPilot JSON，预览并替换不兼容节点后在 /wf 中运行。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 340)
        HStack(spacing: 8) {
          Button("新建空白工作流") {
            store.createBlank(clearTransient: context.onClearTransientCandidate)
          }
          .buttonStyle(DevPilotButtonStyle())
          Button("导入 .alfredworkflow / JSON…") {
            importWorkflowFile()
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
        }
        if let msg = store.statusMessage ?? context.testStatus {
          Text(msg)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(store.statusIsError ? palette.warning : palette.sub)
            .accessibilityIdentifier("devpilot.workflow.editor.status")
        }
      }
      .padding(22)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var libraryButton: some View {
    Button {
      showsLibrary.toggle()
    } label: {
      Image(systemName: "sidebar.left")
    }
    .buttonStyle(DevPilotButtonStyle())
    .accessibilityLabel("工作流列表")
    .accessibilityAddTraits(showsLibrary ? [.isSelected] : [])
  }

  private func inspector(_ draft: WorkflowDocument) -> some View {
    WorkflowNodeInspectorView(
      store: store, draft: draft, onHotKeyRecording: context.onHotKeyRecording,
      onClose: { showsInspector = false }
    )
    .frame(width: Self.inspectorWidth)
    .background(palette.list)
    .overlay(alignment: .leading) {
      Rectangle().fill(palette.separator).frame(width: 1).allowsHitTesting(false)
    }
  }

  private func diagnosticsAndTestSection(
    draft: WorkflowDocument,
    entryState: WorkflowDraftEntry,
    compiledEntries: [WorkflowDocument.Entry],
    availableHeight: CGFloat
  ) -> some View {
    WorkflowDiagnosticsAndTestView(
      store: store,
      context: context,
      draft: draft,
      entryState: entryState,
      compiledEntries: compiledEntries,
      availableHeight: availableHeight,
      onApproveEntry: { doc, entry, duration in
        if entry.hasScript {
          store.pendingApproval = PendingApprovalTarget(
            document: doc, entry: entry, testInput: nil, requestedDuration: duration)
        } else {
          authorizeEntry(doc: doc, entry: entry, duration: duration)
        }
      },
      onPreviewBatch: previewBatchApproval,
      onRevokeEntry: { doc, entry in revokeEntry(doc: doc, entry: entry) },
      onRequestTest: { doc, entry in requestTest(doc: doc, entry: entry) })
  }

  private func documentHeader(
    draft: WorkflowDocument, entryState: WorkflowDraftEntry, compactLibrary: Bool
  ) -> some View {
    HStack(spacing: 9) {
      if compactLibrary { libraryButton }
      ViewThatFits(in: .horizontal) {
        Label("工作流", systemImage: "flowchart").fixedSize()
        Image(systemName: "flowchart").accessibilityLabel("工作流")
      }
      .foregroundStyle(palette.muted)

      Text("/").foregroundStyle(palette.muted).accessibilityHidden(true)
        .padding(.horizontal, 4)

      TextField(
        "工作流名称",
        text: Binding(
          get: { draft.name },
          set: { newValue in store.mutateSelectedDraft { $0.name = newValue } })
      )
      .textFieldStyle(.plain)
      .font(.system(size: 14, weight: .semibold))
      .padding(.horizontal, 5)
      .frame(minWidth: 72)
      .background {
        if context.importURLProvider != nil {
          WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.documentNameAnchor")
        }
      }
      .accessibilityIdentifier("devpilot.workflow.editor.documentName")

      if entryState.hasChanges {
        ViewThatFits(in: .horizontal) {
          Label("未保存", systemImage: "pencil").fixedSize()
          Image(systemName: "pencil").accessibilityLabel("未保存")
        }
        .font(.system(size: 12))
        .foregroundStyle(palette.warning)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(palette.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
      }

      Toggle(
        "启用",
        isOn: Binding(
          get: { draft.isEnabled },
          set: { enabled in store.mutateSelectedDraft { $0.isEnabled = enabled } })
      )
      .toggleStyle(ClipboardSettingsSwitch())
      .fixedSize()
      .accessibilityIdentifier("devpilot.workflow.editor.documentEnabled")

      Button("放弃修改") {
        store.showingDiscardConfirm = true
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(!entryState.hasChanges)
      .accessibilityIdentifier("devpilot.workflow.editor.discard")

      Button {
        store.saveSelected(using: context.onSave)
      } label: {
        Text("保存工作流").frame(minWidth: 92)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: true))
      .disabled(!entryState.hasChanges)
      .accessibilityIdentifier("devpilot.workflow.editor.save")

      Menu {
        Button("工作流信息…") { showsDocumentInfo = true }
        Button("复制工作流") {
          store.duplicateSelected(clearTransient: context.onClearTransientCandidate)
        }
        .accessibilityIdentifier("devpilot.workflow.editor.duplicate")
        Button("删除工作流", role: .destructive) {
          store.showingDeleteConfirm = true
        }
        .accessibilityIdentifier("devpilot.workflow.editor.delete")
      } label: {
        Image(systemName: "ellipsis").accessibilityLabel("工作流操作")
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .popover(isPresented: $showsDocumentInfo, arrowEdge: .bottom) {
        documentInfo(draft, entryState: entryState)
      }
    }
    .font(.system(size: 13))
    .padding(.horizontal, 20)
    .frame(height: Self.documentHeaderHeight)
    .overlay(alignment: .bottom) {
      Rectangle().fill(palette.separator).frame(height: 1).allowsHitTesting(false)
    }
  }

  private func documentInfo(_ draft: WorkflowDocument, entryState: WorkflowDraftEntry)
    -> some View
  {
    VStack(alignment: .leading, spacing: 10) {
      Text("工作流信息").font(DevPilotTypography.sectionTitle)
      if let notice = importDraftNotice(for: draft, entryState: entryState) {
        importNoticeBanner(notice)
      }
      LabeledContent("名称", value: draft.name)
      LabeledContent("节点与连线", value: "\(draft.nodes.count) 节点 · \(draft.edges.count) 连线")
      Text("确定性微工具零出网；工作流运行记录仅保留元数据。")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
      if let bundleID = draft.sourceBundleID, !bundleID.isEmpty {
        LabeledContent("来源", value: bundleID)
      }
      if let digest = draft.sourceDigest, !digest.isEmpty {
        LabeledContent("SHA-256", value: digest)
      }
      if let version = draft.sourceVersion, !version.isEmpty {
        LabeledContent("版本", value: version)
      }
      if let creator = draft.sourceCreator, !creator.isEmpty {
        LabeledContent("作者", value: creator)
      }
      if let website = draft.sourceWebsite, !website.isEmpty {
        LabeledContent("主页", value: website)
      }
    }
    .font(.system(size: 13))
    .textSelection(.enabled)
    .padding(18)
    .frame(width: 360)
    .accessibilityIdentifier("devpilot.workflow.editor.sourceMetadata")
  }

  private struct ImportDraftNotice {
    let title: String
    let detail: String
    let replacesPreviousSavedGraph: Bool
  }

  private func importDraftNotice(
    for draft: WorkflowDocument, entryState: WorkflowDraftEntry
  ) -> ImportDraftNotice? {
    let isImportedDraft = store.isImportedDraft(draft.id)
    let matchedPreviousByBundle: WorkflowDocument? = draft.sourceBundleID.flatMap { bundle in
      guard !bundle.isEmpty else { return nil }
      return context.documents.first { saved in
        saved.sourceBundleID == bundle
          && saved.sourceDigest != draft.sourceDigest
      }
    }
    let replacesPrevious =
      isImportedDraft
      && (matchedPreviousByBundle != nil
        || (entryState.baseline != nil && entryState.baseline?.sourceDigest != draft.sourceDigest))

    if replacesPrevious {
      let targetName = matchedPreviousByBundle?.name ?? entryState.baseline?.name ?? draft.name
      return ImportDraftNotice(
        title: "导入草稿 · 同来源上游包的新版本",
        detail: "当前内容尚未保存。保存这个新版本将替换之前已保存的「\(targetName)」工作流图，并需要重新授权后运行。",
        replacesPreviousSavedGraph: true)
    }
    if isImportedDraft {
      return ImportDraftNotice(
        title: "导入预览草稿（尚未保存）",
        detail: "该工作流来自外部导入，当前为本地未保存草稿且默认停用；导入阶段不会执行任何脚本，检查并保存后才会生效。",
        replacesPreviousSavedGraph: false)
    }
    return nil
  }

  private func importNoticeBanner(_ notice: ImportDraftNotice) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(
        systemName: notice.replacesPreviousSavedGraph
          ? "arrow.triangle.2.circlepath.circle.fill" : "doc.badge.gearshape.fill"
      )
      .foregroundStyle(notice.replacesPreviousSavedGraph ? palette.warning : palette.accent)
      .padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title)
          .font(DevPilotTypography.rowSubtitle.weight(.semibold))
          .foregroundStyle(notice.replacesPreviousSavedGraph ? palette.warning : palette.text)
        Text(notice.detail)
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
    }
    .padding(9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 8)
        .fill(
          notice.replacesPreviousSavedGraph
            ? palette.warning.opacity(0.11) : palette.accent.opacity(0.08))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(
          notice.replacesPreviousSavedGraph
            ? palette.warning.opacity(0.35) : palette.accent.opacity(0.25),
          lineWidth: 1)
    )
    .accessibilityIdentifier("devpilot.workflow.editor.importPreviewBanner")
  }

  // MARK: - Actions

  private func importWorkflowFile() {
    let selectedURL: URL?
    if let provider = context.importURLProvider {
      selectedURL = provider()
    } else {
      let panel = NSOpenPanel()
      panel.title = "导入工作流（.alfredworkflow 或 MacDevPilot JSON）"
      panel.message = "仅静态解析流程结构并载入预览；导入阶段不执行任何脚本。"
      var types: [UTType] = [.json]
      if let alfredType = UTType(filenameExtension: "alfredworkflow") {
        types.insert(alfredType, at: 0)
      }
      panel.allowedContentTypes = types
      panel.allowsMultipleSelection = false
      panel.canChooseDirectories = false
      selectedURL = panel.runModal() == .OK ? panel.url : nil
    }
    guard let url = selectedURL else { return }
    do {
      let imported = try context.onImport(url)
      store.handleImported(
        imported, existingSaved: context.documents,
        clearTransient: context.onClearTransientCandidate)
    } catch {
      store.setStatus(WorkflowEditorStore.readableError(error), isError: true)
    }
  }

  private func exportSelectedWorkflow() {
    guard let draft = store.selectedDraft else { return }
    let data: Data
    do {
      if let customExport = context.onExport {
        data = try customExport(draft)
      } else {
        data = try WorkflowDocumentStore.exportNative(draft)
      }
    } catch {
      store.setStatus(WorkflowEditorStore.readableError(error), isError: true)
      return
    }

    let safeBase = draft.name
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: "-")
    let fileName = (safeBase.isEmpty ? "workflow" : safeBase) + ".devpilot-workflow.json"

    let targetURL: URL?
    if let provider = context.exportURLProvider {
      targetURL = provider(fileName)
    } else {
      let panel = NSSavePanel()
      panel.title = "导出 MacDevPilot 工作流"
      panel.allowedContentTypes = [.json]
      panel.nameFieldStringValue = fileName
      targetURL = panel.runModal() == .OK ? panel.url : nil
    }
    guard let url = targetURL else { return }
    do {
      try data.write(to: url, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      store.setStatus("已导出「\(draft.name)」到 \(url.lastPathComponent)。", isError: false)
    } catch {
      store.setStatus("导出失败：\(error.localizedDescription)", isError: true)
    }
  }

  private func authorizeEntry(
    doc: WorkflowDocument, entry: WorkflowDocument.Entry, duration: WorkflowApprovalDuration,
    testInput: String? = nil
  ) {
    let authorize = duration == .remembered ? context.onRemember : context.onApprove
    guard let authorize, !store.isApproving else { return }
    store.isApproving = true
    Task {
      defer { store.isApproving = false }
      do {
        try await authorize(doc, entry.trigger.id)
        store.pendingApproval = nil
        if let testInput {
          store.setStatus(nil, isError: false)
          context.onTest(doc, entry.trigger.id, testInput)
        } else {
          let scope = duration == .remembered ? "已设为始终允许" : "已允许本次会话"
          store.setStatus("入口「/wf \(entry.trigger.keyword)」\(scope)。", isError: false)
        }
      } catch {
        store.pendingApproval = nil
        store.setStatus(WorkflowEditorStore.readableError(error), isError: true)
      }
    }
  }

  private func revokeEntry(doc: WorkflowDocument, entry: WorkflowDocument.Entry) {
    guard let revoke = context.onRevoke, !store.isApproving else { return }
    revoke(doc, entry.trigger.id)
    if context.isEntryRemembered(doc, entry.trigger.id)
      || context.isEntryApproved(doc, entry.trigger.id)
    {
      store.setStatus("未能撤销入口「/wf \(entry.trigger.keyword)」的授权。", isError: true)
      return
    }
    context.onClearTransientCandidate?()
    store.setStatus("已撤销入口「/wf \(entry.trigger.keyword)」的授权。", isError: false)
  }

  private func requestTest(doc: WorkflowDocument, entry: WorkflowDocument.Entry) {
    let input = entry.trigger.argument == .none ? "" : store.testInput
    do {
      try entry.validateInput(input)
    } catch {
      store.setStatus(
        entry.trigger.argument == .required
          ? "该入口要求必填参数，请先在测试输入框中填写内容。"
          : "测试输入不符合该入口的参数要求。",
        isError: true)
      return
    }
    if context.isEntryRemembered(doc, entry.trigger.id)
      || context.isEntryApproved(doc, entry.trigger.id)
      || (!entry.hasScript && context.onApprove == nil && context.onRemember == nil)
    {
      store.setStatus(nil, isError: false)
      context.onTest(doc, entry.trigger.id, input)
    } else if context.onApprove != nil || context.onRemember != nil {
      store.pendingApproval = PendingApprovalTarget(
        document: doc, entry: entry, testInput: input)
    } else {
      store.setStatus("此脚本入口需要逐个审查并授权。", isError: true)
    }
  }

  private func makeBatchApprovalPreview(
    for documents: [WorkflowDocument]
  ) -> WorkflowBatchApprovalPreview {
    var skippedRemembered = 0
    let groups = documents.filter(\.isEnabled).compactMap {
      document -> WorkflowBatchApprovalPreview.Group? in
      let entries = document.compiledEntries().filter { entry in
        // Document compilation only produces local manifests and native candidates.
        guard entry.isRunnable, !entry.hasScript else { return false }
        if context.isEntryRemembered(document, entry.trigger.id) {
          skippedRemembered += 1
          return false
        }
        return true
      }
      return entries.isEmpty
        ? nil
        : WorkflowBatchApprovalPreview.Group(document: document, entries: entries)
    }
    return WorkflowBatchApprovalPreview(groups: groups, skippedRemembered: skippedRemembered)
  }

  private func previewBatchApproval() {
    guard context.onRememberEntries != nil, context.loadError == nil, !store.isApproving else {
      return
    }
    store.pendingBatchApproval = makeBatchApprovalPreview(for: context.documents)
  }

  private func confirmBatchApproval(_ preview: WorkflowBatchApprovalPreview) {
    guard let remember = context.onRememberEntries, !store.isApproving, preview.entryCount > 0
    else {
      return
    }
    let documents = preview.groups.map(\.document)
    guard context.loadError == nil, documents.allSatisfy(context.documents.contains),
      preview.groups == makeBatchApprovalPreview(for: documents).groups
    else {
      store.pendingBatchApproval = nil
      store.setStatus("已保存的入口或授权状态有变化，请重新预览批量授权清单。", isError: true)
      return
    }
    store.isApproving = true
    Task {
      defer {
        store.isApproving = false
        store.pendingBatchApproval = nil
      }
      do {
        let reviewedIDs = Set(preview.groups.flatMap { $0.entries.map(\.id) })
        try await remember(documents, reviewedIDs)
        store.setStatus("已将 \(preview.entryCount) 个入口设为始终允许。", isError: false)
      } catch {
        store.setStatus(WorkflowEditorStore.readableError(error), isError: true)
      }
    }
  }
}

// MARK: - Visual Node Graph Canvas

private struct WorkflowGraphCanvasView: View {
  @ObservedObject var store: WorkflowEditorStore
  let draft: WorkflowDocument
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design
  @State private var activeDragNodeID: String?
  @State private var activeDragOffset: CGSize = .zero
  @State private var zoom: CGFloat = 1
  @State private var graphOrigin: CGPoint = .zero

  let showsInspector: Bool
  let onToggleInspector: () -> Void

  private static let nodeHeight: CGFloat = 100
  private static let coordinateScale: CGFloat = 1.42
  private static let canvasPadding: CGFloat = 32

  private func nodeWidth(_ node: WorkflowDocument.Node) -> CGFloat {
    node.kind == .unsupported ? 207 : 192
  }

  private func coordinateOffset(viewportHeight: CGFloat) -> CGPoint {
    let minX = draft.nodes.map(\.x).min() ?? 0
    let minY = draft.nodes.map(\.y).min() ?? 0
    // Keep the first row between the canvas toolbars when space is tight.
    let topInset = min(208, max(72, viewportHeight - Self.nodeHeight - 72))
    return CGPoint(
      x: max(Self.canvasPadding - minX * Self.coordinateScale, 0),
      y: max(topInset - minY * Self.coordinateScale, 0))
  }

  private func graphSize(offset: CGPoint) -> CGSize {
    let maxRight =
      draft.nodes.map { CGFloat($0.x) * Self.coordinateScale + offset.x + nodeWidth($0) }.max()
      ?? 420
    let maxBottom =
      draft.nodes.map { CGFloat($0.y) * Self.coordinateScale + offset.y + Self.nodeHeight }.max()
      ?? 320
    return CGSize(width: maxRight + 32, height: maxBottom + 52)
  }

  private func topLeft(for node: WorkflowDocument.Node, offset: CGPoint) -> CGPoint {
    let drag = activeDragNodeID == node.id ? activeDragOffset : .zero
    return CGPoint(
      x: (CGFloat(node.x) * Self.coordinateScale + offset.x) * zoom + drag.width,
      y: (CGFloat(node.y) * Self.coordinateScale + offset.y) * zoom + drag.height)
  }

  var body: some View {
    GeometryReader { geometry in
      let offset = coordinateOffset(viewportHeight: geometry.size.height)
      let graphSize = graphSize(offset: offset)
      ScrollViewReader { reader in
        ScrollView([.horizontal, .vertical]) {
          ZStack(alignment: .topLeading) {
            edgesLayer(offset: offset)
            nodesLayer(offset: offset)
          }
          .coordinateSpace(name: "workflowGraphCanvas")
          .frame(
            width: max(geometry.size.width, graphSize.width * zoom),
            height: max(geometry.size.height, graphSize.height * zoom),
            alignment: .topLeading
          )
          .background(alignment: .topLeading) {
            GeometryReader { graph in
              Color.clear.preference(
                key: WorkflowGraphOriginPreference.self,
                value: graph.frame(in: .named("workflowGraphViewport")).origin)
            }
            .overlay(alignment: .topLeading) {
              Color.clear.frame(width: 1, height: 1).id("workflow-canvas-origin")
            }
          }
        }
        .coordinateSpace(name: "workflowGraphViewport")
        .onPreferenceChange(WorkflowGraphOriginPreference.self) { point in
          graphOrigin = point
        }
        .background(canvasGridBackground)
        .onChange(of: store.canvasLocationRevision) { _, _ in
          if let nodeID = store.selectedNodeID {
            reader.scrollTo(nodeID, anchor: .center)
          }
        }
        .overlay(alignment: .top) {
          HStack(spacing: 8) {
            tools
            Spacer(minLength: 4)
            Button(action: onToggleInspector) {
              Image(systemName: "sidebar.right")
                .foregroundStyle(showsInspector ? palette.accent : palette.muted)
            }
            .buttonStyle(DevPilotButtonStyle())
            .accessibilityLabel(showsInspector ? "隐藏节点检查器" : "显示节点检查器")
          }
          .padding(20)
        }
        .overlay(alignment: .bottom) {
          HStack(alignment: .bottom) {
            zoomControls(viewport: geometry.size, graphSize: graphSize) {
              reader.scrollTo("workflow-canvas-origin", anchor: .topLeading)
            }
            Spacer(minLength: 8)
            if geometry.size.width >= 480 && geometry.size.height >= 320 {
              overview(viewport: geometry.size, graphSize: graphSize, offset: offset)
            }
          }
          .padding(20)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(palette.well)
    .clipped()
    .accessibilityIdentifier("devpilot.workflow.editor.canvas")
  }

  private var tools: some View {
    HStack(spacing: 8) {
      Menu {
        Section("触发器") {
          addNodeButton(.keyword)
        }
        Section("原生文本与数据转换") {
          addNodeButton(.base64Encode)
          addNodeButton(.base64Decode)
          addNodeButton(.trim)
          addNodeButton(.parseJSON)
          addNodeButton(.formatJSON)
          addNodeButton(.minifyJSON)
          addNodeButton(.urlEncode)
          addNodeButton(.timestamp)
          addNodeButton(.hashSHA256)
        }
        Section("原生候选生成") {
          addNodeButton(.uuid)
          addNodeButton(.password)
        }
        Section("脚本") {
          addNodeButton(.runScript)
        }
        Section("输出") {
          addNodeButton(.result)
          addNodeButton(.clipboard)
          addNodeButton(.notification)
        }
      } label: {
        Label("添加节点", systemImage: "plus.circle")
      }
      .menuStyle(.borderlessButton)
      .fixedSize()
      .accessibilityIdentifier("devpilot.workflow.editor.addNode")

      Button {
        store.toggleConnectMode()
      } label: {
        Label(
          store.connectingSourceNodeID == nil ? "连线" : "取消连线",
          systemImage: "arrow.triangle.branch")
      }
      .buttonStyle(.borderless)
      .disabled(store.selectedNodeID == nil && store.connectingSourceNodeID == nil)
      .help("连线模式下点击目标节点即可完成连接。")
      .accessibilityIdentifier("devpilot.workflow.editor.connect")

      Rectangle().fill(palette.separator).frame(width: 1, height: 21)
      Button {
        store.autoLayoutSelected()
      } label: {
        Image(systemName: "rectangle.3.group")
      }
      .buttonStyle(.borderless)
      .help("自动整理节点位置")
      .accessibilityLabel("自动整理布局")
      .accessibilityIdentifier("devpilot.workflow.editor.autoLayout")
    }
    .font(.system(size: 13))
    .tint(palette.sub)
    .padding(.horizontal, 12)
    .frame(minWidth: 267, minHeight: 42, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 11))
    .overlay {
      RoundedRectangle(cornerRadius: 11).strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private func zoomControls(viewport: CGSize, graphSize: CGSize, onFit: @escaping () -> Void)
    -> some View
  {
    HStack(spacing: 10) {
      Button {
        zoom = max(0.25, zoom - 0.1)
      } label: {
        Image(systemName: "minus")
      }
      .accessibilityLabel("缩小画布")
      .disabled(zoom <= 0.25)
      Text(Double(zoom).formatted(.percent.precision(.fractionLength(0))))
        .monospacedDigit()
        .frame(minWidth: 42)
      Button {
        zoom = min(1.6, zoom + 0.1)
      } label: {
        Image(systemName: "plus")
      }
      .accessibilityLabel("放大画布")
      .disabled(zoom >= 1.6)
      Rectangle().fill(palette.separator).frame(width: 1, height: 21)
      Button {
        zoom = min(
          1, max(0.25, min(viewport.width / graphSize.width, viewport.height / graphSize.height)))
        onFit()
      } label: {
        Label("适配", systemImage: "arrow.up.left.and.arrow.down.right")
      }
    }
    .buttonStyle(.borderless)
    .font(.system(size: 13))
    .tint(palette.sub)
    .padding(.horizontal, 12)
    .frame(minWidth: 218, minHeight: 42)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 11))
    .overlay {
      RoundedRectangle(cornerRadius: 11).strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private func overview(viewport: CGSize, graphSize: CGSize, offset: CGPoint) -> some View {
    Canvas { context, size in
      let scale = min((size.width - 12) / graphSize.width, (size.height - 12) / graphSize.height)
      let nodeHeight = Self.nodeHeight * scale
      let boundsByID = Dictionary(
        uniqueKeysWithValues: draft.nodes.map { node in
          let p = topLeft(for: node, offset: offset)
          return (
            node.id,
            CGRect(
              x: 6 + p.x / zoom * scale, y: 6 + p.y / zoom * scale,
              width: nodeWidth(node) * scale, height: nodeHeight)
          )
        })
      for edge in draft.edges {
        guard let source = boundsByID[edge.source], let destination = boundsByID[edge.destination]
        else {
          continue
        }
        let line = Path { path in
          path.move(to: CGPoint(x: source.maxX, y: source.midY))
          path.addLine(to: CGPoint(x: destination.minX, y: destination.midY))
        }
        context.stroke(line, with: .color(palette.muted), lineWidth: 1)
      }
      for node in draft.nodes {
        guard let bounds = boundsByID[node.id] else { continue }
        let path = Path(roundedRect: bounds, cornerRadius: 2)
        context.fill(
          path, with: .color(node.kind == .unsupported ? palette.warning : palette.accent))
      }
      let visibleBounds = CGRect(
        x: 5 + max(0, -graphOrigin.x) / zoom * scale,
        y: 5 + max(0, -graphOrigin.y) / zoom * scale,
        width: viewport.width / zoom * scale,
        height: viewport.height / zoom * scale
      ).intersection(CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2))
      context.stroke(
        Path(roundedRect: visibleBounds, cornerRadius: 3),
        with: .color(palette.accent.opacity(0.45)), lineWidth: 1)
    }
    .frame(width: 133, height: 69)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 5))
    .padding(12)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
    .accessibilityHidden(true)
    .allowsHitTesting(false)
  }

  private func addNodeButton(_ kind: WorkflowDocument.NodeKind) -> some View {
    Button {
      store.addNode(kind: kind)
    } label: {
      Label(kind.displayName, systemImage: kind.symbolName)
    }
  }

  private var canvasGridBackground: some View {
    ZStack {
      if design.usesDecoration {
        RadialGradient(
          colors: [palette.primary.opacity(0.075), .clear], center: .init(x: 0.5, y: 0.44),
          startRadius: 0, endRadius: 410)
      }
      Canvas { context, size in
        let step: CGFloat = 20
        let dotRadius: CGFloat = 0.92
        var dotPath = Path()
        var x: CGFloat = step / 2
        while x < size.width {
          var y: CGFloat = step / 2
          while y < size.height {
            dotPath.addEllipse(
              in: CGRect(
                x: x - dotRadius, y: y - dotRadius, width: 2 * dotRadius, height: 2 * dotRadius))
            y += step
          }
          x += step
        }
        context.fill(dotPath, with: .color(palette.muted.opacity(0.24)))
      }
    }
    .allowsHitTesting(false)
  }

  private func edgesLayer(offset: CGPoint) -> some View {
    let nodesByID = Dictionary(uniqueKeysWithValues: draft.nodes.map { ($0.id, $0) })
    return ZStack(alignment: .topLeading) {
      Canvas { context, _ in
        for edge in draft.edges {
          guard let source = nodesByID[edge.source], let dest = nodesByID[edge.destination] else {
            continue
          }
          let sPos = topLeft(for: source, offset: offset)
          let dPos = topLeft(for: dest, offset: offset)
          let start = CGPoint(
            x: sPos.x + nodeWidth(source) * zoom, y: sPos.y + Self.nodeHeight * zoom / 2)
          let end = CGPoint(x: dPos.x, y: dPos.y + Self.nodeHeight * zoom / 2)
          let dx = max(36, abs(end.x - start.x) * 0.45)

          var curve = Path()
          curve.move(to: start)
          curve.addCurve(
            to: end,
            control1: CGPoint(x: start.x + dx, y: start.y),
            control2: CGPoint(x: end.x - dx, y: end.y))

          let isRestricted = edge.modifiers != 0 || edge.conditional
          let isUnsupported = source.kind == .unsupported
          let isHighlighted =
            store.selectedNodeID == edge.source || store.selectedNodeID == edge.destination
          let color: Color =
            isRestricted
            ? palette.warning
            : (isHighlighted && !isUnsupported ? palette.accent : palette.muted.opacity(0.8))
          let style = StrokeStyle(
            lineWidth: isHighlighted ? 2.2 : 1.6,
            lineCap: .round,
            dash: isRestricted || isUnsupported ? [5, 4] : [])
          context.stroke(curve, with: .color(color), style: style)

        }
      }
      .allowsHitTesting(false)

      // Midpoint disconnect controls for edges connected to the selected node (or restricted edges).
      ForEach(draft.edges) { edge in
        if let source = nodesByID[edge.source], let dest = nodesByID[edge.destination],
          store.selectedNodeID == edge.source || store.selectedNodeID == edge.destination
            || edge.modifiers != 0 || edge.conditional
        {
          let sPos = topLeft(for: source, offset: offset)
          let dPos = topLeft(for: dest, offset: offset)
          let midX = (sPos.x + nodeWidth(source) * zoom + dPos.x) / 2
          let midY = (sPos.y + dPos.y + Self.nodeHeight * zoom) / 2
          Button {
            store.removeEdge(edge)
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundStyle(
                edge.modifiers != 0 || edge.conditional ? palette.warning : palette.sub
              )
              .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
          }
          .buttonStyle(.plain)
          .help("断开此连线")
          .position(x: midX, y: midY)
        }
      }
    }
  }

  private func nodesLayer(offset: CGPoint) -> some View {
    ForEach(draft.nodes) { node in
      let pos = topLeft(for: node, offset: offset)
      let width = nodeWidth(node)
      let isSelected = store.selectedNodeID == node.id
      let isConnectSource = store.connectingSourceNodeID == node.id

      Button {
        store.selectNode(node.id)
      } label: {
        VStack(alignment: .leading, spacing: 13) {
          HStack(spacing: 11) {
            Image(systemName: node.kind.symbolName)
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(.white)
              .frame(width: 32, height: 32)
              .background(node.kind.tint.gradient, in: RoundedRectangle(cornerRadius: 8))
              .accessibilityHidden(true)
            Text(node.kind.shortLabel)
              .font(.system(size: 15, weight: .semibold))
              .lineLimit(1)
            Spacer(minLength: 0)
          }
          Text(nodeSubtitle(node))
            .font(.system(size: 13, design: node.kind == .clipboard ? .default : .monospaced))
            .foregroundStyle(node.kind == .unsupported ? palette.warning : palette.sub)
            .lineLimit(1)
        }
        .foregroundStyle(node.kind == .unsupported ? palette.warning : palette.text)
        .padding(.horizontal, 15)
        .frame(width: width, height: Self.nodeHeight, alignment: .leading)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
          RoundedRectangle(cornerRadius: 13)
            .strokeBorder(
              isConnectSource || isSelected
                ? (node.kind == .unsupported ? palette.warning : palette.accent)
                : palette.separator,
              lineWidth: isSelected || isConnectSource ? 1.7 : 1
            )
            .allowsHitTesting(false)
        }
        .background {
          if isSelected {
            RoundedRectangle(cornerRadius: 17)
              .stroke(node.kind == .unsupported ? palette.warning : palette.accent, lineWidth: 3)
              .padding(-4)
              .opacity(0.22)
          }
        }
        .contentShape(RoundedRectangle(cornerRadius: 13))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("devpilot.workflow.editor.node.\(node.id)")
      .accessibilityAddTraits(isSelected ? [.isSelected] : [])
      .simultaneousGesture(
        DragGesture(minimumDistance: 6, coordinateSpace: .named("workflowGraphCanvas"))
          .onChanged { value in
            activeDragNodeID = node.id
            activeDragOffset = value.translation
          }
          .onEnded { value in
            let nextPoint = CGPoint(
              x: CGFloat(node.x) + value.translation.width / (zoom * Self.coordinateScale),
              y: CGFloat(node.y) + value.translation.height / (zoom * Self.coordinateScale))
            activeDragNodeID = nil
            activeDragOffset = .zero
            store.moveNode(id: node.id, to: nextPoint)
          }
      )
      .scaleEffect(zoom)
      .frame(width: width * zoom, height: Self.nodeHeight * zoom)
      .position(x: pos.x + width * zoom / 2, y: pos.y + Self.nodeHeight * zoom / 2)
      .id(node.id)

      if draft.edges.contains(where: { $0.destination == node.id }) {
        port(at: CGPoint(x: pos.x, y: pos.y + Self.nodeHeight * zoom / 2), for: node, output: false)
      }
      if draft.edges.contains(where: { $0.source == node.id }) || isConnectSource {
        port(
          at: CGPoint(x: pos.x + width * zoom, y: pos.y + Self.nodeHeight * zoom / 2),
          for: node, output: true)
      }

      if isSelected && node.kind == .unsupported {
        Rectangle()
          .fill(palette.warning.opacity(0.63))
          .frame(width: zoom, height: 25 * zoom)
          .position(x: pos.x + width * zoom / 2, y: pos.y + (Self.nodeHeight + 20) * zoom)
          .allowsHitTesting(false)
        Label("需要替换节点", systemImage: "exclamationmark.circle")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(palette.warning)
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(palette.warning.opacity(0.12), in: Capsule())
          .scaleEffect(zoom)
          .position(
            x: pos.x + width * zoom / 2,
            y: pos.y + (Self.nodeHeight + 47) * zoom
          )
          .allowsHitTesting(false)
      }
    }
  }

  private func port(
    at point: CGPoint, for node: WorkflowDocument.Node, output: Bool
  ) -> some View {
    Button {
      if output {
        store.toggleConnectMode(from: node.id)
      } else {
        store.selectNode(node.id)
      }
    } label: {
      Circle()
        .fill(palette.well)
        .overlay { Circle().strokeBorder(palette.accent, lineWidth: 1.5) }
        .frame(width: 10 * zoom, height: 10 * zoom)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(output ? "\(node.kind.shortLabel) 输出端口" : "\(node.kind.shortLabel) 输入端口")
    .position(point)
  }

  private func nodeSubtitle(_ node: WorkflowDocument.Node) -> String {
    switch node.kind {
    case .keyword:
      return node.keyword.isEmpty ? "（未设关键词）" : "/wf \(node.keyword)"
    case .unsupported:
      if let sourceType = node.sourceType, !sourceType.isEmpty {
        return sourceType.split(separator: ".").last.map(String.init) ?? sourceType
      }
      return "需替换为原生节点"
    case .password:
      return "\(node.password.length) 位随机密码"
    case .runScript:
      return node.script?.language.displayName ?? "待配置脚本"
    default:
      return node.title.isEmpty ? node.id.prefix(12).description : node.title
    }
  }
}

private struct WorkflowGraphOriginPreference: PreferenceKey {
  static let defaultValue: CGPoint = .zero

  static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) {
    value = nextValue()
  }
}

// MARK: - Selection Inspector

private struct WorkflowNodeInspectorView: View {
  @ObservedObject var store: WorkflowEditorStore
  let draft: WorkflowDocument

  @Environment(\.devPilotPalette) private var palette
  let onHotKeyRecording: (Bool) -> Void
  let onClose: () -> Void
  @State private var scriptTarget: WorkflowScriptEditTarget?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label("节点检查器", systemImage: "slider.horizontal.3")
          .font(.system(size: 16, weight: .semibold))
        Spacer()
        Button(action: onClose) {
          Image(systemName: "xmark").frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("隐藏节点检查器")
      }
      .padding(.horizontal, 20)
      .frame(height: 62)
      DevPilotSettingsDivider().padding(.horizontal, 20)

      if let node = store.selectedNode {
        ScrollView {
          VStack(alignment: .leading, spacing: 23) {
            nodeSummary(node)

            if node.kind == .unsupported {
              unsupportedReplacementBanner(node)
            } else {
              Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow {
                  Text("节点类型")
                    .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
                    .frame(width: 72, alignment: .trailing)
                  nodeTypePicker(node)
                }
                if node.kind == .keyword { keywordFields(node) }
                if node.kind == .password { passwordFields(node) }
                if node.kind == .runScript { scriptFields(node) }
                if node.kind == .uuid {
                  GridRow {
                    Text("说明").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
                      .frame(width: 72, alignment: .trailing)
                    Text("运行时生成本机 UUID v4 候选；确认后复制当次显示的同一个 UUID。")
                      .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
                  }
                }
                if let description = node.kind.outputDescription {
                  GridRow {
                    Text("说明").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
                      .frame(width: 72, alignment: .trailing)
                    Text(description)
                      .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
                  }
                }
              }
            }
            VStack(alignment: .leading, spacing: 13) {
              DevPilotSettingsDivider()
              connectionsSection(for: node)
            }
          }
          .padding(.horizontal, 20)
          .padding(.vertical, 25)
        }
        .scrollBounceBehavior(.basedOnSize)

        DevPilotSettingsDivider().padding(.horizontal, 20)
        Button(role: .destructive) {
          store.deleteSelectedNode()
        } label: {
          Label("删除节点", systemImage: "trash")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(palette.danger)
        .padding(.horizontal, 20)
        .frame(height: 53)
        .accessibilityIdentifier("devpilot.workflow.editor.deleteNode")
      } else {
        Text("点击画布中的节点以编辑参数或管理连线。")
          .font(.system(size: 13)).foregroundStyle(palette.sub)
          .padding(20)
        Spacer()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .sheet(item: $scriptTarget) { target in
      WorkflowScriptEditorSheet(
        initialScript: target.node.editableScript ?? WorkflowScript(),
        onCancel: { scriptTarget = nil },
        onSave: { script in
          scriptTarget = nil
          guard store.selectedDocumentID == target.documentID, store.selectedNode == target.node
          else {
            store.setStatus("节点已变化，请重新打开脚本编辑器。", isError: true)
            return
          }
          store.mutateSelectedNode { node in
            node.kind = .runScript
            node.title = WorkflowDocument.NodeKind.runScript.shortLabel
            node.hotKey = nil
            node.script = script
          }
          store.setStatus("脚本已更新到草稿。保存并启用工作流后可试运行。", isError: false)
        })
    }
  }

  private func nodeSummary(_ node: WorkflowDocument.Node) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 12) {
        Image(systemName: node.kind.symbolName)
          .font(.system(size: 19, weight: .medium))
          .foregroundStyle(.white)
          .frame(width: 39, height: 39)
          .background(node.kind.tint.gradient, in: RoundedRectangle(cornerRadius: 10))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(node.kind.shortLabel)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(node.kind == .unsupported ? palette.warning : palette.text)
          if node.kind == .unsupported, let source = node.sourceType {
            Text(source.split(separator: ".").last.map(String.init) ?? source)
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(palette.sub)
          }
        }
      }
      .padding(.bottom, node.kind == .unsupported ? 10 : 0)
      if let type = node.sourceType, !type.isEmpty {
        inspectorMetadata("导入来源", value: type)
      }
      if let sourceID = draft.sourceBundleID, !sourceID.isEmpty {
        inspectorMetadata("工作流标识", value: sourceID)
      }
      HStack(alignment: .top, spacing: 16) {
        if let version = node.sourceVersion {
          inspectorMetadata("导入版本", value: "\(version)")
        }
        inspectorMetadata("节点 ID", value: node.id)
      }
    }
  }

  private func inspectorMetadata(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(title).font(.system(size: 12)).foregroundStyle(palette.muted)
      Text(verbatim: value)
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(palette.text)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func nodeTypePicker(_ node: WorkflowDocument.Node) -> some View {
    Picker(
      "节点类型",
      selection: Binding(
        get: { node.kind },
        set: { updateKind($0, for: node) })
    ) {
      ForEach(WorkflowDocument.NodeKind.allCases, id: \.self) { kind in
        Text(
          kind == .runScript && hasNativeBase64Mapping(node)
            ? "切换为运行脚本…" : kind.displayName
        )
        .tag(kind)
      }
    }
    .labelsHidden()
    .accessibilityIdentifier("devpilot.workflow.editor.nodeKind")
  }

  private func hasNativeBase64Mapping(_ node: WorkflowDocument.Node) -> Bool {
    (node.kind == .base64Encode || node.kind == .base64Decode) && node.editableScript != nil
  }

  private func updateKind(_ kind: WorkflowDocument.NodeKind, for node: WorkflowDocument.Node) {
    guard kind != node.kind else { return }
    if kind == .runScript {
      scriptTarget = WorkflowScriptEditTarget(documentID: draft.id, node: node)
      return
    }
    store.mutateSelectedNode { current in
      if current.kind == .runScript { current.title = kind.shortLabel }
      current.kind = kind
      current.script = nil
      if kind != .keyword { current.hotKey = nil }
    }
    if kind == .keyword { store.selectedTestTriggerID = node.id }
  }

  @ViewBuilder
  private func scriptFields(_ node: WorkflowDocument.Node) -> some View {
    GridRow {
      Text("脚本").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        .frame(width: 72, alignment: .trailing)
      VStack(alignment: .leading, spacing: 6) {
        if let script = node.script, !script.source.isEmpty {
          Text("\(script.language.displayName) · \(script.input.displayName)")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
        Button("编辑脚本…") {
          scriptTarget = WorkflowScriptEditTarget(documentID: draft.id, node: node)
        }
        .background(WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.editScriptAnchor"))
        .accessibilityIdentifier("devpilot.workflow.editor.editScript")
      }
    }
  }

  private func unsupportedReplacementBanner(_ node: WorkflowDocument.Node) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      DevPilotSettingsDivider()
      Text("兼容性诊断").font(.system(size: 14, weight: .semibold))
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: "exclamationmark.circle")
          .font(.system(size: 16))
          .foregroundStyle(palette.warning)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 6) {
          Text("无法执行导入节点")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.warning)
          Text(
            node.importedScriptSource == nil
              ? "已保留原节点和连线。请选择支持的节点类型，再检查输入和输出。"
              : "切换到运行脚本可编辑原文。请核对解释器，并将 {query} 改为参数或标准输入。"
          )
          .font(.system(size: 12.5)).foregroundStyle(palette.sub)
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
      .background(palette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
      .overlay {
        RoundedRectangle(cornerRadius: 11)
          .strokeBorder(palette.warning.opacity(0.24), lineWidth: 1)
          .allowsHitTesting(false)
      }
      Menu {
        Section("常用替换") {
          quickReplaceButton("Base64 编码", .base64Encode, node: node)
          quickReplaceButton("Base64 解码", .base64Decode, node: node)
          quickReplaceButton("UUID 候选", .uuid, node: node)
          quickReplaceButton("安全密码", .password, node: node)
        }
        Section("节点类型") {
          ForEach(WorkflowDocument.NodeKind.allCases, id: \.self) { kind in
            Button(kind.displayName) {
              updateKind(kind, for: node)
            }
          }
        }
      } label: {
        Label("选择替换节点", systemImage: "arrow.triangle.branch")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity)
      }
      .menuStyle(.borderlessButton)
      .tint(.white)
      .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
      .padding(.horizontal, 8)
      .background(palette.primary, in: RoundedRectangle(cornerRadius: 8))
      .accessibilityIdentifier("devpilot.workflow.editor.nodeKind")
    }
  }

  private func quickReplaceButton(
    _ title: String, _ kind: WorkflowDocument.NodeKind, node: WorkflowDocument.Node
  ) -> some View {
    Button(title) {
      updateKind(kind, for: node)
    }
  }

  @ViewBuilder
  private func keywordFields(_ node: WorkflowDocument.Node) -> some View {
    GridRow {
      Text("关键词")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      TextField(
        "例如 encode 或 encode term",
        text: Binding(
          get: { node.keyword },
          set: { value in store.mutateSelectedNode { $0.keyword = value } })
      )
      .textFieldStyle(.roundedBorder)
      .accessibilityIdentifier("devpilot.workflow.editor.keyword")
    }

    GridRow {
      Text("参数要求")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      Picker(
        "参数要求",
        selection: Binding(
          get: { node.argument },
          set: { value in store.mutateSelectedNode { $0.argument = value } })
      ) {
        ForEach(WorkflowDocument.Argument.allCases, id: \.self) { arg in
          Text(arg.displayName).tag(arg)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .controlSize(.small)
      .accessibilityIdentifier("devpilot.workflow.editor.argument")
    }

    GridRow {
      Text("空格分隔")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      Toggle(
        "关键词后使用空格分隔参数",
        isOn: Binding(
          get: { node.withSpace },
          set: { value in store.mutateSelectedNode { $0.withSpace = value } })
      )
      .toggleStyle(.switch)
      .tint(palette.primary)
      .font(DevPilotTypography.rowSubtitle)
      .accessibilityIdentifier("devpilot.workflow.editor.withSpace")
    }

    GridRow {
      Text("候选标题")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      TextField(
        "在 /wf 候选列表中显示的标题",
        text: Binding(
          get: { node.title },
          set: { value in store.mutateSelectedNode { $0.title = value } })
      )
      .textFieldStyle(.roundedBorder)
      .accessibilityIdentifier("devpilot.workflow.editor.nodeTitle")
    }

    GridRow(alignment: .top) {
      Text("快捷键")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      WorkflowHotKeyRecorder(hotKey: node.hotKey, onRecording: onHotKeyRecording) { value in
        guard store.selectedDocumentID == draft.id, store.selectedNodeID == node.id else { return }
        store.mutateSelectedNode { $0.hotKey = value }
      }
      .id(node.id)
    }

    GridRow {
      Text("候选说明")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      TextField(
        "说明文本",
        text: Binding(
          get: { node.subtitle },
          set: { value in store.mutateSelectedNode { $0.subtitle = value } })
      )
      .textFieldStyle(.roundedBorder)
      .accessibilityIdentifier("devpilot.workflow.editor.nodeSubtitle")
    }
  }

  @ViewBuilder
  private func passwordFields(_ node: WorkflowDocument.Node) -> some View {
    GridRow {
      Text("密码长度")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      HStack(spacing: 8) {
        TextField(
          "20",
          value: Binding(
            get: { node.password.length },
            set: { value in store.mutateSelectedNode { $0.password.length = value } }),
          format: .number
        )
        .textFieldStyle(.roundedBorder)
        .frame(width: 68)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordLength")

        Stepper(
          "",
          value: Binding(
            get: {
              min(
                max(
                  node.password.length, WorkflowDocument.PasswordOptions.allowedLengths.lowerBound),
                WorkflowDocument.PasswordOptions.allowedLengths.upperBound)
            },
            set: { value in store.mutateSelectedNode { $0.password.length = value } }),
          in: WorkflowDocument.PasswordOptions.allowedLengths
        )
        .labelsHidden()

        Text("范围 1–128")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(.secondary)
      }
    }

    GridRow {
      Text("字符集")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      HStack(spacing: 12) {
        Toggle(
          "字母",
          isOn: Binding(
            get: { node.password.letters },
            set: { value in store.mutateSelectedNode { $0.password.letters = value } })
        )
        .toggleStyle(.checkbox)
        .font(DevPilotTypography.rowSubtitle)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordLetters")

        Toggle(
          "数字",
          isOn: Binding(
            get: { node.password.digits },
            set: { value in store.mutateSelectedNode { $0.password.digits = value } })
        )
        .toggleStyle(.checkbox)
        .font(DevPilotTypography.rowSubtitle)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordDigits")

        Toggle(
          "标点",
          isOn: Binding(
            get: { node.password.punctuation },
            set: { value in store.mutateSelectedNode { $0.password.punctuation = value } })
        )
        .toggleStyle(.checkbox)
        .font(DevPilotTypography.rowSubtitle)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordPunctuation")
      }
    }

    if !node.password.isValid {
      GridRow {
        Color.clear.frame(width: 72, height: 1)
        Label("请设置 1–128 位长度，并至少启用一种字符集。", systemImage: "exclamationmark.triangle")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
      }
    }

    GridRow {
      Text("安全路径")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      Text("密码仅显示为瞬时候选并支持显式瞬时复制，不会写入日志、运行历史或共享输出。")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
    }
  }

  private func connectionsSection(for node: WorkflowDocument.Node) -> some View {
    let nodesByID = Dictionary(uniqueKeysWithValues: draft.nodes.map { ($0.id, $0) })
    let incident = draft.edges.filter { $0.source == node.id || $0.destination == node.id }
    let connectTargets = draft.nodes.filter { candidate in
      candidate.id != node.id
        && !draft.edges.contains { $0.source == node.id && $0.destination == candidate.id }
    }

    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text("连线")
          .font(.system(size: 14, weight: .semibold))
        Spacer()
        Menu {
          if connectTargets.isEmpty {
            Text("没有可连接的目标节点")
          } else {
            ForEach(connectTargets) { target in
              let name = target.keyword.isEmpty ? String(target.id.prefix(8)) : target.keyword
              Button {
                store.connect(sourceID: node.id, destinationID: target.id)
              } label: {
                Text("\(target.kind.shortLabel) (\(name))")
              }
            }
          }
        } label: {
          Label("连接到…", systemImage: "arrow.right.circle")
            .font(DevPilotTypography.rowSubtitle)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier("devpilot.workflow.editor.node.connectMenu")
        Text("\(incident.count)").font(.system(size: 12)).foregroundStyle(palette.muted)
      }

      if incident.isEmpty {
        Text("当前节点暂无连线。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(.secondary)
      } else {
        ForEach(incident) { edge in
          let sourceName = nodesByID[edge.source]?.kind.shortLabel ?? edge.source
          let destName = nodesByID[edge.destination]?.kind.shortLabel ?? edge.destination
          let isRestricted = edge.modifiers != 0 || edge.conditional
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
              let incoming = edge.destination == node.id
              Image(systemName: incoming ? "arrow.down.right" : "arrow.up.right")
                .foregroundStyle(palette.muted)
                .accessibilityHidden(true)
              Text(incoming ? "来自" : "输出到").foregroundStyle(palette.muted)
              Text(incoming ? sourceName : destName).lineLimit(1)
              Spacer(minLength: 4)
              if isRestricted {
                Image(systemName: "exclamationmark.triangle")
                  .foregroundStyle(palette.warning)
                  .help("含修饰键或条件")
                  .accessibilityLabel("含修饰键或条件")
              }
              Menu {
                if isRestricted {
                  Button("转为普通连线") { store.normalizeEdge(edge) }
                }
                Button("断开", role: .destructive) { store.removeEdge(edge) }
                  .accessibilityIdentifier(Self.edgeRemoveIdentifier(edge))
              } label: {
                Image(systemName: "ellipsis").accessibilityLabel("连线操作")
              }
              .menuStyle(.borderlessButton)
              .menuIndicator(.hidden)
              .fixedSize()
            }
            .font(.system(size: 12))
            if edge.modifierSubtext?.isEmpty == false || edge.closesAlfred != nil {
              HStack(spacing: 8) {
                if let subtext = edge.modifierSubtext, !subtext.isEmpty {
                  Text("修饰说明：\(subtext)")
                    .font(DevPilotTypography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                if let closesAlfred = edge.closesAlfred {
                  Text(closesAlfred ? "触发后关闭面板" : "触发后保持面板")
                    .font(DevPilotTypography.rowSubtitle)
                    .foregroundStyle(.secondary)
                }
              }
            }
          }
          .padding(.vertical, 8)
          .frame(minHeight: 41)
        }
      }
    }
  }

  private static func edgeRemoveIdentifier(_ edge: WorkflowDocument.Edge) -> String {
    "devpilot.workflow.editor.edge.remove.\(edge.source).\(edge.destination).\(edge.modifiers).\(edge.conditional ? 1 : 0)"
  }
}

// MARK: - Diagnostics, Authorization, and Test Runner

private struct WorkflowScriptEditTarget: Identifiable {
  let documentID: UUID
  let node: WorkflowDocument.Node
  var id: String { node.id }
}

/// Use a plain text editor so system typography never changes quotes or flags in code.
private struct WorkflowSourceEditor: NSViewRepresentable {
  @Binding var source: String

  final class Coordinator: NSObject, NSTextViewDelegate {
    var source: Binding<String>
    init(source: Binding<String>) { self.source = source }

    func textDidChange(_ notification: Notification) {
      guard let text = notification.object as? NSTextView else { return }
      source.wrappedValue = text.string
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(source: $source) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    guard let editor = scroll.documentView as? NSTextView else { return scroll }
    editor.isRichText = false
    editor.allowsUndo = true
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    editor.textContainerInset = NSSize(width: 8, height: 8)
    editor.setAccessibilityLabel("脚本源代码")
    editor.setAccessibilityIdentifier("devpilot.workflow.editor.script.source")
    editor.delegate = context.coordinator
    editor.string = source
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.source = $source
    guard let editor = scroll.documentView as? NSTextView, !editor.hasMarkedText(),
      !editor.string.utf8.elementsEqual(source.utf8)
    else { return }
    editor.string = source
  }
}

private struct WorkflowScriptEditorSheet: View {
  @State var initialScript: WorkflowScript
  let onCancel: () -> Void
  let onSave: (WorkflowScript) -> Void

  private var validationError: String? {
    if initialScript.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return "请输入脚本源代码。"
    }
    if initialScript.source.contains("\0") {
      return "脚本中不能包含空字符。"
    }
    if initialScript.source.utf8.count > WorkflowLimits.maxScriptBytes {
      return "脚本超过 \(WorkflowLimits.maxScriptBytes / 1024) KiB。"
    }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("运行脚本", systemImage: "terminal")
        .font(DevPilotTypography.sectionTitle)

      HStack(spacing: 16) {
        Picker("语言", selection: $initialScript.language) {
          ForEach(WorkflowScript.Language.allCases, id: \.self) { language in
            Text(language.displayName).tag(language)
          }
        }
        .accessibilityIdentifier("devpilot.workflow.editor.script.language")

        Picker("输入", selection: $initialScript.input) {
          ForEach(WorkflowScript.Input.allCases, id: \.self) { input in
            Text(input.displayName).tag(input)
          }
        }
        .accessibilityIdentifier("devpilot.workflow.editor.script.input")

        Spacer()
        Menu("示例") {
          Button("填入透传示例") {
            initialScript.source = example
          }
        }
        .fixedSize()
        .accessibilityIdentifier("devpilot.workflow.editor.script.example")
      }

      WorkflowSourceEditor(source: $initialScript.source)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary)
            .allowsHitTesting(false)
        }
        .frame(minHeight: 220, maxHeight: .infinity)

      VStack(alignment: .leading, spacing: 5) {
        Text(
          initialScript.input == .argv
            ? "上游文本作为一个参数传入。Python 使用 sys.argv[1]，Shell 使用 \"$1\"。"
            : "上游文本原样写入标准输入（stdin）。")
        Text("节点按连线串行运行，标准输出（stdout）传给下一个节点。")
        Label("脚本以本机用户权限运行。请在授权前审查源代码。", systemImage: "checkmark.shield")
      }
      .font(.system(size: 12))
      .foregroundStyle(Color.primary.opacity(0.82))

      HStack {
        if let validationError {
          Text(validationError).font(.callout).foregroundStyle(.primary)
        }
        Spacer()
        Button("取消", action: onCancel)
          .keyboardShortcut(.cancelAction)
          .background(
            WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.cancelScriptAnchor")
          )
          .accessibilityIdentifier("devpilot.workflow.editor.script.cancel")
        Button("保存脚本") { onSave(initialScript) }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(validationError != nil)
          .background(
            WorkflowFixtureAnchor(identifier: "devpilot.workflow.editor.saveScriptAnchor")
          )
          .accessibilityIdentifier("devpilot.workflow.editor.script.save")
      }
    }
    .padding(20)
    .frame(minWidth: 740, idealWidth: 820, minHeight: 480, idealHeight: 540)
    .background(Color(nsColor: .windowBackgroundColor))
    .accessibilityIdentifier("devpilot.workflow.editor.scriptSheet")
  }

  private var example: String {
    switch (initialScript.language, initialScript.input) {
    case (.python3, .argv), (.homebrewPython3, .argv):
      "import sys\nsys.stdout.write(sys.argv[1])\n"
    case (.python3, .stdin), (.homebrewPython3, .stdin):
      "import sys\nsys.stdout.buffer.write(sys.stdin.buffer.read())\n"
    case (.bash, .argv), (.zsh, .argv):
      "printf '%s' \"$1\"\n"
    case (.bash, .stdin), (.zsh, .stdin):
      "/bin/cat\n"
    }
  }
}

private struct WorkflowHotKeyRecorder: View {
  @Environment(\.devPilotPalette) private var palette
  let hotKey: WorkflowHotKey?
  let onRecording: (Bool) -> Void
  let onChange: (WorkflowHotKey?) -> Void
  @StateObject private var recorder = WorkflowHotKeyMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let hotKey {
        Text(verbatim: hotKeyLabel(hotKey))
          .font(DevPilotTypography.mono)
          .accessibilityIdentifier("devpilot.workflow.editor.hotKey.value")
      }
      HStack(spacing: 5) {
        Button(recorder.isRecording ? "取消录制" : "录制…") {
          if recorder.isRecording {
            recorder.stop()
          } else {
            recorder.start(onRecording: onRecording, onRecord: onChange)
          }
        }
        .accessibilityIdentifier("devpilot.workflow.editor.hotKey.record")
        if hotKey != nil {
          Button("清除") {
            recorder.stop()
            onChange(nil)
          }
          .accessibilityIdentifier("devpilot.workflow.editor.hotKey.clear")
        }
      }
      .controlSize(.small)
      if recorder.isRecording {
        Text(recorder.validationError ?? "按下组合键，Esc 取消。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(recorder.validationError == nil ? palette.sub : palette.warning)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .background(WorkflowHotKeyWindowAnchor(recorder: recorder))
    .onDisappear { recorder.stop() }
  }

  private func hotKeyLabel(_ key: WorkflowHotKey) -> String {
    key.shortcut?.displayTitle ?? "Key \(key.keyCode)"
  }
}

private struct WorkflowHotKeyWindowAnchor: NSViewRepresentable {
  let recorder: WorkflowHotKeyMonitor

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    recorder.hostView = view
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
private final class WorkflowHotKeyMonitor: ObservableObject {
  @Published private(set) var isRecording = false
  @Published private(set) var validationError: String?
  weak var hostView: NSView?
  private var recordingChanged: ((Bool) -> Void)?
  private var resignObserver: AnyCancellable?
  private nonisolated(unsafe) var monitor: Any?

  deinit {
    if Thread.isMainThread, let monitor { NSEvent.removeMonitor(monitor) }
  }

  func start(
    onRecording: @escaping (Bool) -> Void, onRecord: @escaping (WorkflowHotKey) -> Void
  ) {
    stop()
    guard let window = hostView?.window, window.isKeyWindow else { return }
    let windowNumber = window.windowNumber
    // Suspend exclusive Carbon shortcuts so the local recorder receives the keystroke.
    recordingChanged = onRecording
    onRecording(true)
    isRecording = true
    resignObserver = NotificationCenter.default.publisher(
      for: NSWindow.didResignKeyNotification, object: window
    ).sink { [weak self] _ in self?.stop() }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard Thread.isMainThread, event.windowNumber == windowNumber else { return event }
      let keyCode = event.keyCode
      let rawFlags = event.modifierFlags.rawValue
      let consumed = MainActor.assumeIsolated {
        guard let self else { return false }
        if let shortcut = self.record(keyCode: keyCode, rawFlags: rawFlags) {
          self.stop()
          onRecord(shortcut)
        }
        return true
      }
      return consumed ? nil : event
    }
    if monitor == nil { stop() }
  }

  func stop() {
    resignObserver = nil
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    isRecording = false
    validationError = nil
    let changed = recordingChanged
    recordingChanged = nil
    changed?(false)
  }

  private func record(keyCode: UInt16, rawFlags: UInt) -> WorkflowHotKey? {
    if keyCode == UInt16(kVK_Escape) {
      stop()
      return nil
    }
    let flags = NSEvent.ModifierFlags(rawValue: rawFlags)
    let shortcut = SmartBreakShortcut(
      keyCode: keyCode,
      command: flags.contains(.command),
      shift: flags.contains(.shift),
      option: flags.contains(.option),
      control: flags.contains(.control))
    guard (try? shortcut.validate()) != nil else {
      validationError = "请使用 ⌘、⌃ 或 ⌥ 加字母、数字、常用符号、空格或 F1–F12，并避开系统保留组合键。"
      return nil
    }
    var modifiers: UInt32 = 0
    if shortcut.command { modifiers |= UInt32(cmdKey) }
    if shortcut.shift { modifiers |= UInt32(shiftKey) }
    if shortcut.option { modifiers |= UInt32(optionKey) }
    if shortcut.control { modifiers |= UInt32(controlKey) }
    return WorkflowHotKey(keyCode: UInt32(shortcut.keyCode), modifiers: modifiers)
  }
}

private struct WorkflowDiagnosticsAndTestView: View {
  @ObservedObject var store: WorkflowEditorStore
  let context: WorkflowEditorHostContext
  let draft: WorkflowDocument
  let entryState: WorkflowDraftEntry
  let compiledEntries: [WorkflowDocument.Entry]
  let availableHeight: CGFloat
  let onApproveEntry: (WorkflowDocument, WorkflowDocument.Entry, WorkflowApprovalDuration) -> Void
  let onPreviewBatch: () -> Void
  let onRevokeEntry: (WorkflowDocument, WorkflowDocument.Entry) -> Void
  let onRequestTest: (WorkflowDocument, WorkflowDocument.Entry) -> Void

  @Environment(\.devPilotPalette) private var palette
  @State private var showsDiagnostics = false
  @State private var contentHeight: CGFloat = 147

  private var activeEntry: WorkflowDocument.Entry? {
    if let triggerID = store.selectedTestTriggerID,
      let match = compiledEntries.first(where: { $0.trigger.id == triggerID })
    {
      return match
    }
    return compiledEntries.first
  }

  private var showsAuthorization: Bool {
    context.onApprove != nil || context.onRemember != nil || context.onRememberEntries != nil
  }

  private var publishValidationError: String? {
    guard draft.isEnabled else { return nil }
    do {
      try draft.validateForPublish(against: context.documents)
      return nil
    } catch {
      return WorkflowEditorStore.readableError(error)
    }
  }

  var body: some View {
    let compact = availableHeight < 640
    ScrollView {
      VStack(alignment: .leading, spacing: compact ? 8 : 16) {
        authorizationSection
        diagnosticsHeader
        testRunnerSection
          .padding(.top, compact ? 0 : 9)

        if let candidate = context.transientCandidate {
          transientCandidateCard(candidate)
        }

        if let message = store.statusMessage ?? context.testStatus {
          Label(
            message,
            systemImage: store.statusIsError ? "exclamationmark.triangle.fill" : "info.circle"
          )
          .font(.system(size: 12))
          .foregroundStyle(store.statusIsError ? palette.warning : palette.sub)
          .lineLimit(3)
          .textSelection(.enabled)
          .accessibilityIdentifier("devpilot.workflow.editor.status")
        }

        if showsDiagnostics {
          diagnosticsSection
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, compact ? 10 : 18)
      .padding(.bottom, compact ? 8 : 3)
      .frame(maxWidth: .infinity, minHeight: compact ? 116 : 147, alignment: .topLeading)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        contentHeight = $0
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(height: min(contentHeight, availableHeight * 0.34))
    .background(palette.list)
    .overlay(alignment: .top) {
      Rectangle().fill(palette.separator).frame(height: 1).allowsHitTesting(false)
    }
  }

  private var diagnosticsHeader: some View {
    let count = compiledEntries.filter { !$0.isRunnable }.count
    let hasIssue = count > 0 || publishValidationError != nil || compiledEntries.isEmpty
    let title =
      count > 0
      ? "\(count) 个兼容性问题"
      : (hasIssue ? "需要检查工作流" : "入口兼容诊断")
    return VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 8) {
        Button {
          showsDiagnostics.toggle()
        } label: {
          HStack(spacing: 7) {
            Label(title, systemImage: hasIssue ? "exclamationmark.triangle" : "checkmark.shield")
            Image(systemName: showsDiagnostics ? "chevron.down" : "chevron.right")
              .font(.system(size: 9))
          }
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(hasIssue ? palette.warning : palette.text)
        .accessibilityLabel(showsDiagnostics ? "收起入口兼容诊断" : "展开入口兼容诊断")
        Spacer()
        Text("\(draft.nodes.count) 个节点 · \(draft.edges.count) 条连线")
          .font(.system(size: 12)).foregroundStyle(palette.muted)
      }
      if let diagnostic = publishValidationError
        ?? compiledEntries.first(where: { !$0.isRunnable })?.diagnostic
      {
        HStack(spacing: 8) {
          Text(diagnostic)
            .font(.system(size: 13)).foregroundStyle(palette.sub)
            .lineLimit(2)
            .textSelection(.enabled)
            .padding(.leading, 28)
          Spacer(minLength: 4)
          if let target = draft.nodes.first(where: { $0.kind == .unsupported })?.id
            ?? compiledEntries.first(where: { !$0.isRunnable })?.trigger.id
          {
            Button("定位节点") {
              store.selectedNodeID = target
              store.canvasLocationRevision += 1
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(palette.accent)
            .fixedSize()
          }
        }
      }
    }
  }

  private var diagnosticsSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let publishError = publishValidationError {
        Label(publishError, systemImage: "exclamationmark.triangle.fill")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
      }

      if compiledEntries.isEmpty {
        Label("尚未添加关键词入口节点（Keyword）。", systemImage: "exclamationmark.triangle")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
      } else {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(compiledEntries) { entry in
            entryDiagnosticRow(entry)
          }
        }
      }
    }
    .accessibilityIdentifier("devpilot.workflow.editor.diagnostics")
  }

  private func entryDiagnosticRow(_ entry: WorkflowDocument.Entry) -> some View {
    let isSelected = activeEntry?.id == entry.id
    let duration = approvalDuration(for: entry)
    return Button {
      store.selectedTestTriggerID = entry.trigger.id
      store.selectedNodeID = entry.trigger.id
      store.canvasLocationRevision += 1
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(entry.trigger.keyword.isEmpty ? "（未设关键词）" : "/wf \(entry.trigger.keyword)")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
          Text(authorizationLabel(for: entry, duration: duration))
            .font(DevPilotTypography.badge)
            .foregroundStyle(duration != nil ? Color.green : Color.secondary)
          Text("· \(entryOutputLabel(entry))")
            .font(DevPilotTypography.badge)
            .foregroundStyle(.secondary)
        }
        if let diagnostic = entry.diagnostic {
          Text(diagnostic)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(entry.isRunnable ? palette.sub : palette.warning)
        }
      }
      .padding(.vertical, 4)
      .padding(.horizontal, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 7).fill(
          isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
  }

  @ViewBuilder
  private var authorizationSection: some View {
    if showsAuthorization {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 8) {
          Label("运行授权", systemImage: "checkmark.shield")
            .font(.system(size: 14, weight: .semibold))
          if store.isApproving { ProgressView().controlSize(.small) }
          Spacer()
          if context.onRememberEntries != nil {
            Button(action: onPreviewBatch) {
              Label("批量授权…", systemImage: "checkmark.shield")
            }
            .buttonStyle(DevPilotButtonStyle())
            .controlSize(.small)
            .disabled(context.loadError != nil || store.isApproving)
            .help("预览已保存、已启用且无需审查脚本的本地入口")
            .accessibilityIdentifier("devpilot.workflow.editor.approveBatch")
          }
        }
        if let current = activeEntry {
          let duration = approvalDuration(for: current)
          HStack(spacing: 8) {
            if compiledEntries.count > 1 {
              entryPicker
            } else if !current.trigger.keyword.isEmpty {
              Text("/wf \(current.trigger.keyword)")
                .font(DevPilotTypography.mono)
                .lineLimit(1)
            }
            Text(authorizationLabel(for: current, duration: duration))
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(duration == nil ? Color.secondary : Color.green)
              .accessibilityIdentifier("devpilot.workflow.editor.authorizationStatus")
            Spacer(minLength: 0)
            if let saved = entryState.baseline, !entryState.hasChanges, saved.isEnabled,
              current.isRunnable
            {
              authorizationActions(saved: saved, entry: current, duration: duration)
                .fixedSize()
                .disabled(store.isApproving)
            }
          }
          if current.hasScript {
            Text("授权前可审查已保存的脚本。脚本以本机用户权限运行。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
          }
          if context.onRemember != nil {
            Text("选择“始终允许”后，重启仍可运行。更改执行步骤、参数或来源版本后需重新授权。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
          }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("devpilot.workflow.editor.authorization")
    }
  }

  private func authorizationActions(
    saved: WorkflowDocument, entry: WorkflowDocument.Entry, duration: WorkflowApprovalDuration?
  ) -> some View {
    HStack(spacing: 7) {
      if duration != .remembered, context.onRemember != nil {
        Button("始终允许") { onApproveEntry(saved, entry, .remembered) }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .help(duration == .session ? "将本次会话授权升级为始终允许" : "重新打开应用后仍可运行此入口")
          .accessibilityIdentifier("devpilot.workflow.editor.remember")
      }
      if duration == nil, context.onApprove != nil {
        Button("仅本次会话") { onApproveEntry(saved, entry, .session) }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.workflow.editor.approve")
      }
      if duration != nil, context.onRevoke != nil {
        Button("撤销授权") { onRevokeEntry(saved, entry) }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.workflow.editor.revoke")
      }
    }
    .controlSize(.small)
  }

  private func approvalDuration(for entry: WorkflowDocument.Entry) -> WorkflowApprovalDuration? {
    guard let saved = entryState.baseline, !entryState.hasChanges, saved.isEnabled,
      entry.isRunnable
    else { return nil }
    if context.isEntryRemembered(saved, entry.trigger.id) { return .remembered }
    if context.isEntryApproved(saved, entry.trigger.id) { return .session }
    return nil
  }

  private func authorizationLabel(
    for entry: WorkflowDocument.Entry, duration: WorkflowApprovalDuration?
  ) -> String {
    if entryState.hasChanges { return "请先保存修改" }
    if entryState.baseline?.isEnabled != true { return "请先启用并保存" }
    if !entry.isRunnable { return "入口需先修复" }
    switch duration {
    case .remembered: return "始终允许"
    case .session: return "本次会话已允许"
    case nil: return "未授权"
    }
  }

  private var testRunnerSection: some View {
    let savedDoc = entryState.hasChanges ? nil : entryState.baseline
    let current = activeEntry
    let canTest =
      savedDoc != nil && savedDoc?.isEnabled == true && current?.isRunnable == true
      && !context.isRunningTest && !store.isApproving

    return VStack(alignment: .leading, spacing: 8) {
      if compiledEntries.count > 1 && !showsAuthorization {
        entryPicker
      }

      HStack(spacing: 15) {
        HStack(spacing: 9) {
          Image(systemName: "terminal").foregroundStyle(palette.muted).accessibilityHidden(true)
          TextField(testInputPlaceholder(for: current), text: $store.testInput)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .disabled(current?.trigger.argument == WorkflowDocument.Argument.none)
            .accessibilityIdentifier("devpilot.workflow.editor.testInput")
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
            .allowsHitTesting(false)
        }

        if context.isRunningTest {
          Button("取消运行") {
            context.onCancelTest?()
          }
          .buttonStyle(DevPilotButtonStyle())
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.workflow.editor.testCancel")
        } else {
          Button {
            if let savedDoc, let current {
              onRequestTest(savedDoc, current)
            }
          } label: {
            Label("试运行", systemImage: "play")
              .frame(minWidth: 88, minHeight: 36)
          }
          .buttonStyle(DevPilotButtonStyle(prominent: canTest))
          .disabled(!canTest)
          .help(testBlockedReason(savedDoc: savedDoc, entry: current) ?? "运行当前入口")
          .accessibilityIdentifier("devpilot.workflow.editor.test")
        }
      }

      if let reason = testBlockedReason(savedDoc: savedDoc, entry: current) {
        Text(reason).font(.system(size: 11)).foregroundStyle(palette.muted)
      } else if current?.sendsNotification == true {
        Text("正式运行完成后发送通知。试运行在此显示结果。")
          .font(.system(size: 11)).foregroundStyle(palette.muted)
      }

    }
  }

  private var entryPicker: some View {
    Picker(
      "入口",
      selection: Binding(
        get: { activeEntry?.trigger.id ?? "" },
        set: { store.selectedTestTriggerID = $0 })
    ) {
      ForEach(compiledEntries) { entry in
        Text(entry.trigger.keyword.isEmpty ? entry.trigger.id : "/wf \(entry.trigger.keyword)")
          .tag(entry.trigger.id)
      }
    }
    .labelsHidden()
    .frame(maxWidth: 170)
    .controlSize(.small)
    .accessibilityIdentifier("devpilot.workflow.editor.testEntry")
  }

  private func transientCandidateCard(_ candidate: WorkflowTestCandidate) -> some View {
    HStack(spacing: 10) {
      Image(systemName: candidate.isSecret ? "lock.shield.fill" : "sparkles")
        .foregroundStyle(candidate.isSecret ? .pink : .accentColor)

      VStack(alignment: .leading, spacing: 2) {
        Text(candidate.title)
          .font(.system(size: 11.5, weight: .semibold))
        if candidate.isSecret {
          Text("••••••••••••（\(candidate.value.count) 位安全密码，不写入共享输出或历史）")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
        } else {
          Text(verbatim: candidate.value)
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
        }
        if !candidate.subtitle.isEmpty {
          Text(candidate.subtitle)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(.secondary)
        }
      }

      Spacer(minLength: 4)

      if activeEntry?.outputKind != .text {
        Button(candidate.isSecret ? "复制密码（瞬时）" : "复制结果") {
          if let onCopy = context.onCopyCandidate {
            onCopy(candidate.value, candidate.isSecret)
          } else {
            _ = SystemClipboardPasteboard.writeTransient(
              candidate.value, concealed: candidate.isSecret)
          }
          store.setStatus(
            candidate.isSecret ? "已瞬时复制安全密码（不进入剪贴板历史）。" : "已复制候选结果到剪贴板。",
            isError: false)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.copyCandidate")
      }

      Button("清除") {
        context.onClearTransientCandidate?()
      }
      .buttonStyle(DevPilotButtonStyle())
      .controlSize(.small)
      .accessibilityIdentifier("devpilot.workflow.editor.clearCandidate")
    }
    .padding(9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 8)
        .fill(candidate.isSecret ? Color.pink.opacity(0.08) : Color.accentColor.opacity(0.08))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(
          candidate.isSecret ? Color.pink.opacity(0.3) : Color.accentColor.opacity(0.25),
          lineWidth: 1)
    )
    .accessibilityIdentifier("devpilot.workflow.editor.transientCandidate")
  }

  private func testBlockedReason(
    savedDoc: WorkflowDocument?, entry: WorkflowDocument.Entry?
  ) -> String? {
    if entryState.hasChanges { return "请先保存修改" }
    guard let savedDoc else { return "请先保存工作流" }
    guard savedDoc.isEnabled else { return "请先启用并保存" }
    guard let entry else { return "缺少关键词入口" }
    if !entry.isRunnable { return "入口需先修复" }
    return nil
  }

  private func testInputPlaceholder(for entry: WorkflowDocument.Entry?) -> String {
    switch entry?.trigger.argument {
    case .some(.required): return "输入测试参数（必填，原样保留空格）"
    case .some(.none): return "此入口不接收参数"
    case .some(.optional), nil: return "输入测试参数（可选）"
    }
  }

  private func entryOutputLabel(_ entry: WorkflowDocument.Entry) -> String {
    if let candidate = entry.nativeCandidate {
      switch candidate {
      case .uuid: return "UUID 候选"
      case .password(let opts): return "安全密码（\(opts.length) 位）"
      }
    }
    if entry.sendsNotification { return "完成通知" }
    switch entry.outputKind {
    case .text: return "显示结果"
    case .clipboard: return "手动复制到剪贴板"
    case .candidate: return "本机候选"
    }
  }
}

// MARK: - Explicit Approval Sheet for Test Execution

private struct WorkflowApprovalSheetView: View {
  @ObservedObject var store: WorkflowEditorStore
  let target: PendingApprovalTarget
  let allowsRemembered: Bool
  let allowsSession: Bool
  let onCancel: () -> Void
  let onConfirm: (WorkflowApprovalDuration) -> Void

  private var isTesting: Bool { target.testInput != nil }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(isTesting ? "授权并试运行工作流入口" : "审查并授权脚本入口", systemImage: "checkmark.shield")
        .font(DevPilotTypography.sectionTitle)

      VStack(alignment: .leading, spacing: 6) {
        Text("工作流：\(target.document.name)")
          .font(.subheadline.weight(.medium))
        Text("关键词：/wf \(target.entry.trigger.keyword)")
          .font(.system(size: 12, design: .monospaced))
        if let manifest = target.entry.manifest {
          Text("已编译步骤：\(manifest.nodes.map(\.name).joined(separator: " → "))")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(.secondary)
        } else if let candidate = target.entry.nativeCandidate {
          switch candidate {
          case .uuid:
            Text("执行路径：本机原生 UUID v4 候选生成")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(.secondary)
          case .password(let opts):
            Text("执行路径：本机安全随机密码（\(opts.length) 位，瞬时候选路径）")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(.secondary)
          }
        }
        Text("摘要：\(target.entry.behaviorSignature.prefix(16))…")
          .font(.system(size: 10.5, design: .monospaced))
          .foregroundStyle(.secondary)
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))

      if target.entry.hasScript, let manifest = target.entry.manifest {
        Label("脚本以本机用户权限运行。请审查以下已保存的源代码。", systemImage: "exclamationmark.shield")
          .font(.callout.weight(.medium))
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(manifest.nodes, id: \.id) { node in
              if case .runScript(let script) = node.action {
                VStack(alignment: .leading, spacing: 5) {
                  Text("运行脚本 · \(script.language.displayName) · \(script.input.displayName)")
                    .font(DevPilotTypography.rowSubtitle.weight(.semibold))
                  Text(verbatim: script.source)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
          }
          .padding(10)
        }
        .frame(height: 220)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("devpilot.workflow.editor.approveSheet.scripts")
      }

      VStack(alignment: .leading, spacing: 5) {
        if allowsRemembered {
          Text("选择“始终允许”后，重启仍可运行。修改执行步骤或参数后需重新授权。")
        }
        if allowsSession {
          Text("仅本次会话在退出应用或清除会话后失效。")
        }
      }
      .font(DevPilotTypography.rowSubtitle)
      .foregroundStyle(.secondary)

      HStack(spacing: 8) {
        if store.isApproving { ProgressView().controlSize(.small) }
        Spacer(minLength: 0)
        Button("取消", action: onCancel)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.workflow.editor.approveSheet.cancel")
        if allowsSession {
          Button(isTesting ? "仅本次会话并试运行" : "仅本次会话") { onConfirm(.session) }
            .accessibilityIdentifier("devpilot.workflow.editor.approveSheet.confirm")
        }
        if allowsRemembered {
          Button(isTesting ? "始终允许并试运行" : "始终允许") { onConfirm(.remembered) }
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .accessibilityIdentifier("devpilot.workflow.editor.approveSheet.remember")
        }
      }
      .disabled(store.isApproving)
    }
    .padding(18)
    .frame(width: target.entry.hasScript ? 620 : 465)
    .interactiveDismissDisabled(store.isApproving)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.workflow.editor.approveSheet")
  }
}

private struct WorkflowBatchApprovalSheetView: View {
  @ObservedObject var store: WorkflowEditorStore
  let preview: WorkflowBatchApprovalPreview
  let onCancel: () -> Void
  let onConfirm: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("批量授权本地工作流", systemImage: "checkmark.shield")
        .font(DevPilotTypography.sectionTitle)

      Text("清单使用已保存版本。包含脚本的入口需逐个审查和授权。")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)

      if preview.entryCount == 0 {
        Text("没有需要授权的入口。")
          .font(.subheadline)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(preview.groups) { group in
              VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: group.document.name)
                  .font(.subheadline.weight(.semibold))
                ForEach(group.entries) { entry in
                  Text("/wf \(entry.trigger.keyword)").font(DevPilotTypography.mono)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .padding(10)
        }
        .frame(minHeight: 72, maxHeight: 235)
        .scrollBounceBehavior(.basedOnSize)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("devpilot.workflow.editor.approveBatchSheet.entries")
      }

      if preview.skippedRemembered > 0 {
        Text("已跳过 \(preview.skippedRemembered) 个设置为始终允许的入口。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(.secondary)
      }
      if preview.entryCount > 0 {
        Text("重启后仍可运行，可逐个撤销。更改执行步骤或参数后需重新授权。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(.secondary)
      }

      HStack(spacing: 8) {
        if store.isApproving { ProgressView().controlSize(.small) }
        Spacer()
        Button(preview.entryCount == 0 ? "关闭" : "取消", action: onCancel)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.workflow.editor.approveBatchSheet.cancel")
        if preview.entryCount > 0 {
          Button("始终允许 \(preview.entryCount) 个入口", action: onConfirm)
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .accessibilityIdentifier("devpilot.workflow.editor.approveBatchSheet.confirm")
        }
      }
      .disabled(store.isApproving)
    }
    .padding(18)
    .frame(width: 470)
    .interactiveDismissDisabled(store.isApproving)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.workflow.editor.approveBatchSheet")
  }
}

// MARK: - Explicit Import Conflict Resolution Sheet

private struct WorkflowImportConflictSheetView: View {
  @Environment(\.devPilotPalette) private var palette
  let conflict: PendingImportConflict
  let onKeepDirty: () -> Void
  let onDiscardAndLoad: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("当前工作流有未保存修改", systemImage: "exclamationmark.triangle.fill")
        .font(DevPilotTypography.sectionTitle)
        .foregroundStyle(palette.warning)

      VStack(alignment: .leading, spacing: 6) {
        Text("现有草稿：\(conflict.existingDraft.name)")
          .font(.subheadline.weight(.medium))
        if let bundleID = conflict.incoming.sourceBundleID, !bundleID.isEmpty {
          Text("来源标识：\(bundleID)")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        Text(
          "新导入版本包含 \(conflict.incoming.nodes.count) 个节点、\(conflict.incoming.edges.count) 条连线。"
        )
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))

      Text("为防止丢失你的本地图编辑，不会自动覆盖当前草稿。请选择保留当前未保存修改，或明确放弃修改并载入新导入的预览。")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(.secondary)

      HStack {
        Spacer()
        Button("保留当前未保存修改", action: onKeepDirty)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.workflow.editor.importConflict.keep")
        Button("放弃修改并载入新版本", role: .destructive, action: onDiscardAndLoad)
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .accessibilityIdentifier("devpilot.workflow.editor.importConflict.discard")
      }
    }
    .padding(18)
    .frame(width: 440)
    .accessibilityIdentifier("devpilot.workflow.editor.importConflictSheet")
  }
}

// MARK: - Core Model Display Metadata

extension WorkflowDocument.NodeKind {
  fileprivate var outputDescription: String? {
    switch self {
    case .result: "在工作台或试运行区域显示上游结果。"
    case .clipboard: "显示上游结果，由你点击复制写入剪贴板。"
    case .notification: "正式运行成功后发送系统完成通知。"
    default: nil
    }
  }

  fileprivate var displayName: String {
    switch self {
    case .keyword: "关键词触发 (Keyword)"
    case .unsupported: "未兼容节点（需替换）"
    case .base64Encode: "Base64 编码"
    case .base64Decode: "Base64 解码"
    case .trim: "修剪空白行 (Trim)"
    case .parseJSON: "解析校验 JSON"
    case .formatJSON: "格式化 JSON"
    case .minifyJSON: "压缩 JSON"
    case .urlEncode: "URL 编码"
    case .timestamp: "时间戳转换"
    case .hashSHA256: "SHA-256 哈希"
    case .uuid: "UUID 候选生成"
    case .password: "安全随机密码"
    case .clipboard: "剪贴板输出"
    case .notification: "完成通知"
    case .result: "显示结果"
    case .runScript: "运行脚本"
    }
  }

  fileprivate var shortLabel: String {
    switch self {
    case .keyword: "关键词"
    case .unsupported: "未兼容"
    case .base64Encode: "Base64 编码"
    case .base64Decode: "Base64 解码"
    case .trim: "Trim"
    case .parseJSON: "解析 JSON"
    case .formatJSON: "格式化 JSON"
    case .minifyJSON: "压缩 JSON"
    case .urlEncode: "URL 编码"
    case .timestamp: "时间戳"
    case .hashSHA256: "SHA-256"
    case .uuid: "UUID"
    case .password: "安全密码"
    case .clipboard: "剪贴板"
    case .notification: "通知"
    case .result: "显示结果"
    case .runScript: "运行脚本"
    }
  }

  fileprivate var symbolName: String {
    switch self {
    case .keyword: "command.square"
    case .unsupported: "exclamationmark.triangle.fill"
    case .base64Encode: "lock.doc"
    case .base64Decode: "lock.open"
    case .trim: "scissors"
    case .parseJSON: "curlybraces"
    case .formatJSON: "text.alignleft"
    case .minifyJSON: "arrow.down.right.and.arrow.up.left"
    case .urlEncode: "link"
    case .timestamp: "clock"
    case .hashSHA256: "number.square"
    case .uuid: "dice"
    case .password: "key.fill"
    case .clipboard: "doc.on.clipboard"
    case .notification: "bell"
    case .result: "text.page"
    case .runScript: "terminal"
    }
  }

  fileprivate var tint: Color {
    switch self {
    case .keyword: Color(red: 0.32, green: 0.44, blue: 1)
    case .unsupported: .orange
    case .base64Encode, .base64Decode: .indigo
    case .trim, .parseJSON, .formatJSON, .minifyJSON, .urlEncode, .timestamp, .hashSHA256: .teal
    case .uuid: .purple
    case .password: .pink
    case .clipboard: .teal
    case .notification, .result: .secondary
    case .runScript: .indigo
    }
  }
}

extension WorkflowScript.Language {
  fileprivate var displayName: String {
    switch self {
    case .python3: "Python 3 · /usr/bin/python3"
    case .homebrewPython3: "Homebrew Python 3"
    case .bash: "Bash · /bin/bash"
    case .zsh: "Zsh · /bin/zsh"
    }
  }
}

extension WorkflowScript.Input {
  fileprivate var displayName: String {
    switch self {
    case .argv: "命令行参数 (argv)"
    case .stdin: "标准输入 (stdin)"
    }
  }
}

extension WorkflowDocument.Argument {
  fileprivate var displayName: String {
    switch self {
    case .required: "必填参数"
    case .optional: "可选参数"
    case .none: "无参数"
    }
  }
}

private struct WorkflowFixtureAnchor: NSViewRepresentable {
  let identifier: String

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.identifier = NSUserInterfaceItemIdentifier(identifier)
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {}
}
