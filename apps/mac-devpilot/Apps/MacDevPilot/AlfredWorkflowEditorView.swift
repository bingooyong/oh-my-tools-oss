import AppKit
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
  private let isEntryApproved: (WorkflowDocument, String) -> Bool
  private let onImport: (URL) throws -> WorkflowDocument
  private let onSave: (WorkflowDocument) throws -> Void
  private let onDelete: (UUID) throws -> Void
  private let onApprove: ((WorkflowDocument, String) async throws -> Void)?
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

  @StateObject private var store = WorkflowEditorStore()
  @StateObject private var popout = WorkflowEditorPopoutController()

  init(
    documents: [WorkflowDocument],
    loadError: String? = nil,
    isEntryApproved: @escaping (WorkflowDocument, String) -> Bool = { _, _ in false },
    onImport: @escaping (URL) throws -> WorkflowDocument,
    onSave: @escaping (WorkflowDocument) throws -> Void,
    onDelete: @escaping (UUID) throws -> Void,
    onApprove: ((WorkflowDocument, String) async throws -> Void)? = nil,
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
    exportURLProvider: ((String) -> URL?)? = nil
  ) {
    self.documents = documents
    self.loadError = loadError
    self.isEntryApproved = isEntryApproved
    self.onImport = onImport
    self.onSave = onSave
    self.onDelete = onDelete
    self.onApprove = onApprove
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
  }

  private var hostContext: WorkflowEditorHostContext {
    WorkflowEditorHostContext(
      documents: documents,
      loadError: loadError,
      isEntryApproved: isEntryApproved,
      onImport: onImport,
      onSave: onSave,
      onDelete: onDelete,
      onApprove: onApprove,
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
      exportURLProvider: exportURLProvider)
  }

  var body: some View {
    Group {
      if popout.isPresented {
        VStack(spacing: 10) {
          Label("正在独立窗口中编辑工作流", systemImage: "macwindow")
            .font(.subheadline.weight(.semibold))
          Text("所有更改与保存状态同步显示在独立编辑器窗口中。")
            .font(.caption)
            .foregroundStyle(.secondary)
          HStack(spacing: 8) {
            Button("聚焦编辑窗口") {
              popout.present(store: store, context: hostContext)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button("切回内嵌编辑") {
              popout.close()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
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
  let isEntryApproved: (WorkflowDocument, String) -> Bool
  let onImport: (URL) throws -> WorkflowDocument
  let onSave: (WorkflowDocument) throws -> Void
  let onDelete: (UUID) throws -> Void
  let onApprove: ((WorkflowDocument, String) async throws -> Void)?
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
}

@MainActor
private final class WorkflowEditorPopoutController: NSObject, ObservableObject, NSWindowDelegate {
  @Published private(set) var isPresented: Bool = false
  private var window: NSWindow?
  private var hostingView: NSHostingView<WorkflowEditorWorkspaceView>?
  private weak var store: WorkflowEditorStore?

  func present(store: WorkflowEditorStore, context: WorkflowEditorHostContext) {
    self.store = store
    let root = WorkflowEditorWorkspaceView(
      store: store,
      context: context,
      isPopoutWindow: true,
      onTogglePopout: { [weak self] in self?.close() })
    if let window, let hostingView {
      hostingView.rootView = root
      isPresented = true
      window.makeKeyAndOrderFront(nil)
      NSApplication.shared.activate(ignoringOtherApps: true)
      return
    }
    let panel = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false)
    panel.title = "工作流编辑器"
    panel.minSize = NSSize(width: 820, height: 560)
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.workflow.editor.window")
    panel.isReleasedWhenClosed = false
    panel.delegate = self
    let hosting = NSHostingView(rootView: root)
    panel.contentView = hosting
    panel.center()
    window = panel
    hostingView = hosting
    isPresented = true
    panel.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
  }

  func update(context: WorkflowEditorHostContext) {
    guard isPresented, let store, let hostingView, window?.isVisible == true else { return }
    hostingView.rootView = WorkflowEditorWorkspaceView(
      store: store,
      context: context,
      isPopoutWindow: true,
      onTogglePopout: { [weak self] in self?.close() })
  }

  func close() {
    window?.delegate = nil
    window?.close()
    window = nil
    hostingView = nil
    isPresented = false
  }

  func windowWillClose(_ notification: Notification) {
    window?.delegate = nil
    window = nil
    hostingView = nil
    isPresented = false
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
  let testInput: String
  var id: UUID { entry.id }
}

@MainActor
final class WorkflowEditorStore: ObservableObject {
  @Published var searchText: String = ""
  @Published var filter: WorkflowListFilter = .all
  @Published var selectedDocumentID: UUID?
  @Published var selectedNodeID: String?
  @Published var selectedTestTriggerID: String?
  @Published var connectingSourceNodeID: String?
  @Published var testInput: String = ""
  @Published var statusMessage: String?
  @Published var statusIsError: Bool = false
  @Published var isApproving: Bool = false
  @Published var pendingApproval: PendingApprovalTarget?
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
    let newNode = WorkflowDocument.Node(
      id: "node-" + UUID().uuidString.prefix(8).lowercased(),
      kind: kind,
      x: newX,
      y: newY,
      keyword: kind == .keyword ? uniqueKeyword(base: "wf") : "",
      title: kind == .keyword ? "新建入口" : "",
      subtitle: "",
      argument: .optional,
      withSpace: true,
      password: .defaults)
    mutateSelectedDraft { doc in
      doc.nodes.append(newNode)
      if let anchor, kind != .keyword,
        anchor.kind != .clipboard, anchor.kind != .notification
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
      setStatus("已保存「\(entry.draft.name)」。运行前请确认已启用并完成本次会话授权。", isError: false)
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
  @ObservedObject var store: WorkflowEditorStore
  let context: WorkflowEditorHostContext
  let isPopoutWindow: Bool
  let onTogglePopout: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let loadError = context.loadError {
        Label(loadError, systemImage: "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(.orange)
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
          .accessibilityIdentifier("devpilot.workflow.editor.loadError")
      }

      HStack(alignment: .top, spacing: 12) {
        librarySidebar
          .frame(width: isPopoutWindow ? 248 : 204)

        Divider()

        editorDetailArea
          .frame(maxWidth: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
    }
    .padding(isPopoutWindow ? 16 : 0)
    .frame(
      minWidth: isPopoutWindow ? 820 : nil,
      minHeight: isPopoutWindow ? 560 : nil,
      alignment: .topLeading
    )
    .alert("删除此工作流？", isPresented: $store.showingDeleteConfirm) {
      Button("取消", role: .cancel) {}
      Button("删除", role: .destructive) {
        store.deleteSelected(
          using: context.onDelete, clearTransient: context.onClearTransientCandidate)
      }
    } message: {
      Text("删除后将从本地工作流库移除，并撤销本次会话的运行授权。")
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
        target: target,
        isApproving: store.isApproving,
        onCancel: { store.pendingApproval = nil },
        onConfirm: { confirmApproveAndRun(target) })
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
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Label("自定义工作流", systemImage: "square.stack.3d.up")
          .font(.system(size: 12.5, weight: .semibold))
          .lineLimit(1)
        Text("\(store.allDrafts.count)")
          .font(.caption2)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .background(.quaternary.opacity(0.6), in: Capsule())
        Spacer(minLength: 2)
      }

      HStack(spacing: 6) {
        Button {
          store.createBlank(clearTransient: context.onClearTransientCandidate)
        } label: {
          Label("新建", systemImage: "plus")
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.new")

        Menu {
          ForEach(BuiltInWorkflowCatalog.deterministicPresets()) { preset in
            Button {
              store.cloneBuiltIn(preset, clearTransient: context.onClearTransientCandidate)
            } label: {
              Text("\(preset.name) (/wf \(preset.commandAlias))")
            }
          }
        } label: {
          Label("模板", systemImage: "doc.on.doc")
            .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("从内置工作流模板复制")
        .accessibilityIdentifier("devpilot.workflow.editor.cloneTemplate")

        Spacer(minLength: 2)

        Button {
          importWorkflowFile()
        } label: {
          Label("导入", systemImage: "square.and.arrow.down")
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.import")
      }

      TextField("过滤名称、关键词或来源", text: $store.searchText)
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.search")

      Picker("筛选工作流", selection: $store.filter) {
        ForEach(WorkflowListFilter.allCases) { item in
          Text(item.rawValue).tag(item)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .controlSize(.small)
      .accessibilityIdentifier("devpilot.workflow.editor.filter")

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          if store.filteredDrafts.isEmpty {
            VStack(spacing: 6) {
              Image(systemName: "flowchart")
                .font(.title3)
                .foregroundStyle(.secondary)
              Text(store.allDrafts.isEmpty ? "暂无自定义工作流" : "没有匹配的工作流")
                .font(.caption)
                .foregroundStyle(.secondary)
              Text("点击「新建」、「模板」或「导入」添加工作流。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
          } else {
            ForEach(store.filteredDrafts) { doc in
              workflowRow(doc)
            }
          }
        }
      }
      .frame(
        minHeight: isPopoutWindow ? 360 : 220,
        maxHeight: isPopoutWindow ? .infinity : 360)

      Divider()

      HStack(spacing: 6) {
        Button {
          exportSelectedWorkflow()
        } label: {
          Label("导出", systemImage: "square.and.arrow.up")
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(store.selectedDraft == nil)
        .accessibilityIdentifier("devpilot.workflow.editor.export")

        Spacer(minLength: 2)

        Button {
          onTogglePopout()
        } label: {
          Label(
            isPopoutWindow ? "关闭窗口" : "独立窗口",
            systemImage: isPopoutWindow ? "xmark.circle" : "arrow.up.left.and.arrow.down.right"
          )
          .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.popout")
      }
    }
    .padding(10)
    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
  }

  private func workflowRow(_ doc: WorkflowDocument) -> some View {
    let isSelected = store.selectedDocumentID == doc.id
    let entryState = store.entry(for: doc.id)
    let isDirty = entryState?.hasChanges ?? false
    let needsFix = WorkflowEditorStore.hasBlockingIssue(doc)
    let keywords = doc.nodes
      .filter { $0.kind == .keyword && !$0.keyword.isEmpty }
      .map(\.keyword)

    return Button {
      store.selectDocument(doc.id, clearTransient: context.onClearTransientCandidate)
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
          Circle()
            .fill(doc.isEnabled ? Color.green : Color.secondary.opacity(0.45))
            .frame(width: 7, height: 7)
          Text(doc.name.isEmpty ? "未命名工作流" : doc.name)
            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            .lineLimit(1)
          Spacer(minLength: 2)
          if isDirty {
            Text("未保存")
              .font(.system(size: 9.5, weight: .medium))
              .foregroundStyle(.orange)
          }
        }

        HStack(spacing: 6) {
          Text(keywords.isEmpty ? "未设关键词" : keywords.prefix(2).joined(separator: ", "))
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 2)
          Text(needsFix ? "需修复" : (doc.isEnabled ? "已启用" : "停用"))
            .font(.system(size: 9.5))
            .foregroundStyle(
              needsFix ? Color.orange : (doc.isEnabled ? Color.green : Color.secondary))
        }
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.workflow.editor.row.\(doc.id.uuidString)")
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
  }

  // MARK: - Right Detail Area

  @ViewBuilder
  private var editorDetailArea: some View {
    if let draft = store.selectedDraft, let entryState = store.selectedEntry {
      let compiledEntries = draft.compiledEntries()
      VStack(alignment: .leading, spacing: 12) {
        documentHeader(draft: draft, entryState: entryState)

        if let importNotice = importDraftNotice(for: draft, entryState: entryState) {
          importNoticeBanner(importNotice)
        }

        if isPopoutWindow {
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
              WorkflowGraphCanvasView(store: store, draft: draft, minHeight: 320)
              diagnosticsAndTestSection(
                draft: draft, entryState: entryState, compiledEntries: compiledEntries)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            ScrollView {
              WorkflowNodeInspectorView(store: store, draft: draft)
            }
            .frame(width: 300)
          }
        } else {
          WorkflowGraphCanvasView(store: store, draft: draft, minHeight: 224)
          WorkflowNodeInspectorView(store: store, draft: draft)
          diagnosticsAndTestSection(
            draft: draft, entryState: entryState, compiledEntries: compiledEntries)
        }
      }
    } else {
      VStack(spacing: 10) {
        Image(systemName: "flowchart")
          .font(.system(size: 28))
          .foregroundStyle(.secondary)
        Text("选择或导入一个工作流")
          .font(.headline)
        Text("支持导入本地 .alfredworkflow 或 MacDevPilot JSON，预览并替换不兼容节点后在 /wf 中运行。")
          .font(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 340)
        HStack(spacing: 8) {
          Button("新建空白工作流") {
            store.createBlank(clearTransient: context.onClearTransientCandidate)
          }
          .buttonStyle(.bordered)
          Button("导入 .alfredworkflow / JSON…") {
            importWorkflowFile()
          }
          .buttonStyle(.borderedProminent)
        }
        if let msg = store.statusMessage ?? context.testStatus {
          Text(msg)
            .font(.caption)
            .foregroundStyle(store.statusIsError ? Color.orange : Color.secondary)
            .accessibilityIdentifier("devpilot.workflow.editor.status")
        }
      }
      .frame(maxWidth: .infinity, minHeight: 280)
      .padding(20)
      .background(.quaternary.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
    }
  }

  private func diagnosticsAndTestSection(
    draft: WorkflowDocument,
    entryState: WorkflowDraftEntry,
    compiledEntries: [WorkflowDocument.Entry]
  ) -> some View {
    WorkflowDiagnosticsAndTestView(
      store: store,
      context: context,
      draft: draft,
      entryState: entryState,
      compiledEntries: compiledEntries,
      onApproveEntry: { doc, entry in approveEntry(doc: doc, entry: entry) },
      onRevokeEntry: { doc, entry in revokeEntry(doc: doc, entry: entry) },
      onRequestTest: { doc, entry in requestTest(doc: doc, entry: entry) })
  }

  private func documentHeader(draft: WorkflowDocument, entryState: WorkflowDraftEntry) -> some View
  {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        TextField(
          "工作流名称",
          text: Binding(
            get: { draft.name },
            set: { newValue in store.mutateSelectedDraft { $0.name = newValue } })
        )
        .textFieldStyle(.roundedBorder)
        .font(.system(size: 13, weight: .semibold))
        .accessibilityIdentifier("devpilot.workflow.editor.documentName")

        Toggle(
          "启用",
          isOn: Binding(
            get: { draft.isEnabled },
            set: { enabled in store.mutateSelectedDraft { $0.isEnabled = enabled } })
        )
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.documentEnabled")

        Button {
          store.duplicateSelected(clearTransient: context.onClearTransientCandidate)
        } label: {
          Image(systemName: "plus.square.on.square")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("复制当前工作流")
        .accessibilityLabel("复制工作流")
        .accessibilityIdentifier("devpilot.workflow.editor.duplicate")

        Button(role: .destructive) {
          store.showingDeleteConfirm = true
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("删除当前工作流")
        .accessibilityLabel("删除工作流")
        .accessibilityIdentifier("devpilot.workflow.editor.delete")
      }

      HStack(spacing: 8) {
        Text(entryState.isNew ? "草稿（尚未保存）" : (entryState.hasChanges ? "有未保存修改" : "已保存"))
          .font(.caption2)
          .foregroundStyle(entryState.hasChanges ? Color.orange : Color.secondary)
        if let bundleID = draft.sourceBundleID, !bundleID.isEmpty {
          Text("· 来源：\(bundleID)")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        if let digest = draft.sourceDigest, !digest.isEmpty {
          Text("· SHA-256 \(digest.prefix(8))")
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Text("\(draft.nodes.count) 节点 · \(draft.edges.count) 连线")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }

      if hasSourceMetadata(draft) {
        HStack(spacing: 8) {
          if let version = draft.sourceVersion, !version.isEmpty {
            Text("版本：\(version)")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
          if let creator = draft.sourceCreator, !creator.isEmpty {
            Text("作者：\(creator)")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          if let website = draft.sourceWebsite, !website.isEmpty {
            Text(verbatim: "主页：\(website)")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          Spacer(minLength: 0)
        }
        .accessibilityIdentifier("devpilot.workflow.editor.sourceMetadata")
      }
    }
    .padding(10)
    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
  }

  private func hasSourceMetadata(_ draft: WorkflowDocument) -> Bool {
    (draft.sourceVersion?.isEmpty == false)
      || (draft.sourceCreator?.isEmpty == false)
      || (draft.sourceWebsite?.isEmpty == false)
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
      .foregroundStyle(notice.replacesPreviousSavedGraph ? .orange : .blue)
      .padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(notice.replacesPreviousSavedGraph ? Color.orange : Color.primary)
        Text(notice.detail)
          .font(.caption2)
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
            ? Color.orange.opacity(0.11) : Color.blue.opacity(0.08))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(
          notice.replacesPreviousSavedGraph
            ? Color.orange.opacity(0.35) : Color.blue.opacity(0.25),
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

  private func approveEntry(doc: WorkflowDocument, entry: WorkflowDocument.Entry) {
    guard let onApprove = context.onApprove else {
      store.setStatus("当前宿主未接入会话授权回调。", isError: true)
      return
    }
    store.isApproving = true
    Task {
      defer { store.isApproving = false }
      do {
        try await onApprove(doc, entry.trigger.id)
        store.setStatus("已授权入口「/wf \(entry.trigger.keyword)」（仅本次会话有效）。", isError: false)
      } catch {
        store.setStatus(WorkflowEditorStore.readableError(error), isError: true)
      }
    }
  }

  private func revokeEntry(doc: WorkflowDocument, entry: WorkflowDocument.Entry) {
    context.onRevoke?(doc, entry.trigger.id)
    context.onClearTransientCandidate?()
    store.setStatus("已撤销入口「/wf \(entry.trigger.keyword)」的本次会话授权。", isError: false)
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
    if context.isEntryApproved(doc, entry.trigger.id) || context.onApprove == nil {
      store.setStatus(nil, isError: false)
      context.onTest(doc, entry.trigger.id, input)
    } else {
      store.pendingApproval = PendingApprovalTarget(
        document: doc, entry: entry, testInput: input)
    }
  }

  private func confirmApproveAndRun(_ target: PendingApprovalTarget) {
    guard let onApprove = context.onApprove else {
      store.pendingApproval = nil
      context.onTest(target.document, target.entry.trigger.id, target.testInput)
      return
    }
    store.isApproving = true
    Task {
      defer { store.isApproving = false }
      do {
        try await onApprove(target.document, target.entry.trigger.id)
        store.pendingApproval = nil
        store.setStatus("已授权并开始试运行「/wf \(target.entry.trigger.keyword)」。", isError: false)
        context.onTest(target.document, target.entry.trigger.id, target.testInput)
      } catch {
        store.pendingApproval = nil
        store.setStatus(WorkflowEditorStore.readableError(error), isError: true)
      }
    }
  }
}

// MARK: - Visual Node Graph Canvas

private struct WorkflowGraphCanvasView: View {
  @ObservedObject var store: WorkflowEditorStore
  let draft: WorkflowDocument
  let minHeight: CGFloat

  @State private var activeDragNodeID: String?
  @State private var activeDragOffset: CGSize = .zero

  private static let nodeWidth: CGFloat = 150
  private static let nodeHeight: CGFloat = 62
  private static let canvasPadding: CGFloat = 32

  private var coordinateOffset: CGPoint {
    let minX = draft.nodes.map(\.x).min() ?? 0
    let minY = draft.nodes.map(\.y).min() ?? 0
    return CGPoint(
      x: minX < Self.canvasPadding ? (Self.canvasPadding - minX) : 0,
      y: minY < Self.canvasPadding ? (Self.canvasPadding - minY) : 0)
  }

  private var canvasSize: CGSize {
    let offset = coordinateOffset
    let maxRight =
      draft.nodes.map { CGFloat($0.x) + offset.x + Self.nodeWidth }.max() ?? 420
    let maxBottom =
      draft.nodes.map { CGFloat($0.y) + offset.y + Self.nodeHeight }.max() ?? minHeight
    return CGSize(
      width: max(460, maxRight + Self.canvasPadding * 2),
      height: max(minHeight, maxBottom + Self.canvasPadding * 2))
  }

  private func topLeft(for node: WorkflowDocument.Node) -> CGPoint {
    let offset = coordinateOffset
    var x = CGFloat(node.x) + offset.x
    var y = CGFloat(node.y) + offset.y
    if activeDragNodeID == node.id {
      x += activeDragOffset.width
      y += activeDragOffset.height
    }
    return CGPoint(x: x, y: y)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Label("节点流程图", systemImage: "point.3.connected.trianglepath.dotted")
          .font(.system(size: 12, weight: .semibold))

        if store.connectingSourceNodeID != nil {
          Text("连线模式：点击目标节点完成连接")
            .font(.caption2)
            .foregroundStyle(.blue)
        }

        Spacer(minLength: 4)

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
          Section("输出") {
            addNodeButton(.clipboard)
            addNodeButton(.notification)
          }
        } label: {
          Label("添加节点", systemImage: "plus.circle")
            .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier("devpilot.workflow.editor.addNode")

        Button {
          store.toggleConnectMode()
        } label: {
          Label(
            store.connectingSourceNodeID == nil ? "连线" : "取消连线",
            systemImage: "arrow.triangle.branch"
          )
          .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(store.selectedNodeID == nil && store.connectingSourceNodeID == nil)
        .accessibilityIdentifier("devpilot.workflow.editor.connect")

        Button {
          store.autoLayoutSelected()
        } label: {
          Image(systemName: "rectangle.3.group")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("自动整理节点位置")
        .accessibilityLabel("自动整理布局")
        .accessibilityIdentifier("devpilot.workflow.editor.autoLayout")
      }

      ScrollView([.horizontal, .vertical]) {
        ZStack(alignment: .topLeading) {
          canvasGridBackground
          edgesLayer
          nodesLayer
        }
        .coordinateSpace(name: "workflowGraphCanvas")
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity)
      .frame(height: minHeight)
      .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      )
      .accessibilityIdentifier("devpilot.workflow.editor.canvas")
    }
    .padding(10)
    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
  }

  private func addNodeButton(_ kind: WorkflowDocument.NodeKind) -> some View {
    Button {
      store.addNode(kind: kind)
    } label: {
      Label(kind.displayName, systemImage: kind.symbolName)
    }
  }

  private var canvasGridBackground: some View {
    Canvas { context, size in
      let step: CGFloat = 24
      var dotPath = Path()
      var x: CGFloat = step
      while x < size.width {
        var y: CGFloat = step
        while y < size.height {
          dotPath.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
          y += step
        }
        x += step
      }
      context.fill(dotPath, with: .color(.secondary.opacity(0.18)))
    }
    .allowsHitTesting(false)
  }

  private var edgesLayer: some View {
    let nodesByID = Dictionary(uniqueKeysWithValues: draft.nodes.map { ($0.id, $0) })
    return ZStack(alignment: .topLeading) {
      Canvas { context, _ in
        for edge in draft.edges {
          guard let source = nodesByID[edge.source], let dest = nodesByID[edge.destination] else {
            continue
          }
          let sPos = topLeft(for: source)
          let dPos = topLeft(for: dest)
          let start = CGPoint(x: sPos.x + Self.nodeWidth, y: sPos.y + Self.nodeHeight / 2)
          let end = CGPoint(x: dPos.x, y: dPos.y + Self.nodeHeight / 2)
          let dx = max(36, abs(end.x - start.x) * 0.45)

          var curve = Path()
          curve.move(to: start)
          curve.addCurve(
            to: end,
            control1: CGPoint(x: start.x + dx, y: start.y),
            control2: CGPoint(x: end.x - dx, y: end.y))

          let isRestricted = edge.modifiers != 0 || edge.conditional
          let isHighlighted =
            store.selectedNodeID == edge.source || store.selectedNodeID == edge.destination
          let color: Color =
            isRestricted
            ? .orange
            : (isHighlighted ? .accentColor : .secondary.opacity(0.72))
          let style = StrokeStyle(
            lineWidth: isHighlighted ? 2.2 : 1.6,
            lineCap: .round,
            dash: isRestricted ? [5, 4] : [])
          context.stroke(curve, with: .color(color), style: style)

          // Arrowhead pointing into destination left port.
          let angle = atan2(end.y - start.y, end.x - start.x)
          let arrowLength: CGFloat = 7
          let p1 = CGPoint(
            x: end.x - arrowLength * cos(angle - .pi / 6),
            y: end.y - arrowLength * sin(angle - .pi / 6))
          let p2 = CGPoint(
            x: end.x - arrowLength * cos(angle + .pi / 6),
            y: end.y - arrowLength * sin(angle + .pi / 6))
          var arrow = Path()
          arrow.move(to: end)
          arrow.addLine(to: p1)
          arrow.addLine(to: p2)
          arrow.closeSubpath()
          context.fill(arrow, with: .color(color))
        }
      }
      .allowsHitTesting(false)

      // Midpoint disconnect controls for edges connected to the selected node (or restricted edges).
      ForEach(draft.edges) { edge in
        if let source = nodesByID[edge.source], let dest = nodesByID[edge.destination],
          store.selectedNodeID == edge.source || store.selectedNodeID == edge.destination
            || edge.modifiers != 0 || edge.conditional
        {
          let sPos = topLeft(for: source)
          let dPos = topLeft(for: dest)
          let midX = (sPos.x + Self.nodeWidth + dPos.x) / 2
          let midY = (sPos.y + dPos.y + Self.nodeHeight) / 2
          Button {
            store.removeEdge(edge)
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundStyle(
                edge.modifiers != 0 || edge.conditional ? Color.orange : Color.secondary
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

  private var nodesLayer: some View {
    ForEach(draft.nodes) { node in
      let pos = topLeft(for: node)
      let isSelected = store.selectedNodeID == node.id
      let isConnectSource = store.connectingSourceNodeID == node.id

      Button {
        store.selectNode(node.id)
      } label: {
        HStack(spacing: 7) {
          Image(systemName: node.kind.symbolName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(node.kind.tint)
            .frame(width: 20)

          VStack(alignment: .leading, spacing: 2) {
            Text(node.kind.shortLabel)
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            Text(nodeSubtitle(node))
              .font(.system(size: 9.5, design: node.kind == .keyword ? .monospaced : .default))
              .foregroundStyle(node.kind == .unsupported ? Color.orange : Color.secondary)
              .lineLimit(1)
              .truncationMode(.tail)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(width: Self.nodeWidth, height: Self.nodeHeight, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(
              isConnectSource
                ? Color.blue
                : (isSelected
                  ? Color.accentColor
                  : (node.kind == .unsupported ? Color.orange : Color.primary.opacity(0.18))),
              lineWidth: isSelected || isConnectSource ? 2 : 1.2)
        )
        .shadow(color: .black.opacity(isSelected ? 0.14 : 0.06), radius: isSelected ? 4 : 2, y: 1)
        .contentShape(Rectangle())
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
              x: CGFloat(node.x) + value.translation.width,
              y: CGFloat(node.y) + value.translation.height)
            activeDragNodeID = nil
            activeDragOffset = .zero
            store.moveNode(id: node.id, to: nextPoint)
          }
      )
      .position(x: pos.x + Self.nodeWidth / 2, y: pos.y + Self.nodeHeight / 2)
    }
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
    default:
      return node.title.isEmpty ? node.id.prefix(12).description : node.title
    }
  }
}

// MARK: - Selection Inspector

private struct WorkflowNodeInspectorView: View {
  @ObservedObject var store: WorkflowEditorStore
  let draft: WorkflowDocument

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("节点检查器", systemImage: "slider.horizontal.3")
          .font(.system(size: 12, weight: .semibold))
        Spacer()
        if let node = store.selectedNode {
          Text(node.id)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 160, alignment: .trailing)
        }
      }

      if let node = store.selectedNode {
        if node.kind == .unsupported {
          unsupportedReplacementBanner(node)
        }

        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
          GridRow {
            Text("节点类型")
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(width: 72, alignment: .trailing)
            Picker(
              "节点类型",
              selection: Binding(
                get: { node.kind },
                set: { newKind in
                  store.mutateSelectedNode { $0.kind = newKind }
                  if newKind == .keyword {
                    store.selectedTestTriggerID = node.id
                  }
                })
            ) {
              ForEach(WorkflowDocument.NodeKind.allCases, id: \.self) { kind in
                Text(kind.displayName).tag(kind)
              }
            }
            .labelsHidden()
            .accessibilityIdentifier("devpilot.workflow.editor.nodeKind")
          }

          if let sourceType = node.sourceType, !sourceType.isEmpty {
            GridRow {
              Text("导入来源")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
              Text(
                node.sourceVersion.map { "\(sourceType) (v\($0))" } ?? sourceType
              )
              .font(.system(size: 10.5, design: .monospaced))
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
            }
          }

          if node.kind == .keyword {
            keywordFields(node)
          }

          if node.kind == .password {
            passwordFields(node)
          }

          if node.kind == .uuid {
            GridRow {
              Text("说明")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
              Text("运行时生成本机 UUID v4 候选；确认后复制当次显示的同一个 UUID。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }

          if node.kind == .notification {
            GridRow {
              Text("说明")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
              Text("通知节点保留在流程图中供参考，运行时不会发送系统通知。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }
        }

        Divider()
        connectionsSection(for: node)
      } else {
        Text("在上方流程图中点击任意节点以查看和编辑参数、替换不兼容节点或管理连线。")
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding(.vertical, 6)
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
  }

  private func unsupportedReplacementBanner(_ node: WorkflowDocument.Node) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Label("此节点来自外部脚本或不支持的动作，需替换为原生节点后方可运行对应入口。", systemImage: "exclamationmark.triangle.fill")
        .font(.caption)
        .foregroundStyle(.orange)
      HStack(spacing: 6) {
        Text("快速替换：")
          .font(.caption2)
          .foregroundStyle(.secondary)
        quickReplaceChip("Base64 编码", .base64Encode)
        quickReplaceChip("Base64 解码", .base64Decode)
        quickReplaceChip("UUID 候选", .uuid)
        quickReplaceChip("安全密码", .password)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
  }

  private func quickReplaceChip(_ title: String, _ kind: WorkflowDocument.NodeKind) -> some View {
    Button(title) {
      store.mutateSelectedNode { $0.kind = kind }
    }
    .buttonStyle(.bordered)
    .controlSize(.mini)
  }

  @ViewBuilder
  private func keywordFields(_ node: WorkflowDocument.Node) -> some View {
    GridRow {
      Text("关键词")
        .font(.caption)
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
        .font(.caption)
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
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      Toggle(
        "关键词后使用空格分隔参数",
        isOn: Binding(
          get: { node.withSpace },
          set: { value in store.mutateSelectedNode { $0.withSpace = value } })
      )
      .toggleStyle(.checkbox)
      .font(.caption)
      .accessibilityIdentifier("devpilot.workflow.editor.withSpace")
    }

    GridRow {
      Text("候选标题")
        .font(.caption)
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

    GridRow {
      Text("候选说明")
        .font(.caption)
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
        .font(.caption)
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
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }

    GridRow {
      Text("字符集")
        .font(.caption)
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
        .font(.caption)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordLetters")

        Toggle(
          "数字",
          isOn: Binding(
            get: { node.password.digits },
            set: { value in store.mutateSelectedNode { $0.password.digits = value } })
        )
        .toggleStyle(.checkbox)
        .font(.caption)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordDigits")

        Toggle(
          "标点",
          isOn: Binding(
            get: { node.password.punctuation },
            set: { value in store.mutateSelectedNode { $0.password.punctuation = value } })
        )
        .toggleStyle(.checkbox)
        .font(.caption)
        .accessibilityIdentifier("devpilot.workflow.editor.passwordPunctuation")
      }
    }

    if !node.password.isValid {
      GridRow {
        Color.clear.frame(width: 72, height: 1)
        Label("请设置 1–128 位长度，并至少启用一种字符集。", systemImage: "exclamationmark.triangle")
          .font(.caption2)
          .foregroundStyle(.orange)
      }
    }

    GridRow {
      Text("安全路径")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 72, alignment: .trailing)
      Text("密码仅显示为瞬时候选并支持显式瞬时复制，不会写入日志、运行历史或共享输出。")
        .font(.caption2)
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
        Text("连线管理")
          .font(.caption.weight(.semibold))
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
            .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier("devpilot.workflow.editor.node.connectMenu")

        Spacer()

        Button(role: .destructive) {
          store.deleteSelectedNode()
        } label: {
          Label("删除节点", systemImage: "trash")
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.workflow.editor.deleteNode")
      }

      if incident.isEmpty {
        Text("当前节点暂无连线。")
          .font(.caption2)
          .foregroundStyle(.secondary)
      } else {
        ForEach(incident) { edge in
          let sourceName = nodesByID[edge.source]?.kind.shortLabel ?? edge.source
          let destName = nodesByID[edge.destination]?.kind.shortLabel ?? edge.destination
          let isRestricted = edge.modifiers != 0 || edge.conditional
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text("\(sourceName) → \(destName)")
                .font(.caption)
                .lineLimit(1)
              if isRestricted {
                Text("含修饰键/条件")
                  .font(.caption2)
                  .foregroundStyle(.orange)
                Button("转为普通连线") {
                  store.normalizeEdge(edge)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
              }
              Spacer(minLength: 4)
              Button("断开") {
                store.removeEdge(edge)
              }
              .buttonStyle(.bordered)
              .controlSize(.mini)
              .accessibilityIdentifier(Self.edgeRemoveIdentifier(edge))
            }
            if edge.modifierSubtext?.isEmpty == false || edge.closesAlfred != nil {
              HStack(spacing: 8) {
                if let subtext = edge.modifierSubtext, !subtext.isEmpty {
                  Text("修饰说明：\(subtext)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                if let closesAlfred = edge.closesAlfred {
                  Text(closesAlfred ? "触发后关闭面板" : "触发后保持面板")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
              }
            }
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        }
      }
    }
  }

  private static func edgeRemoveIdentifier(_ edge: WorkflowDocument.Edge) -> String {
    "devpilot.workflow.editor.edge.remove.\(edge.source).\(edge.destination).\(edge.modifiers).\(edge.conditional ? 1 : 0)"
  }
}

// MARK: - Diagnostics, Save, Session Approval, and Test Runner

private struct WorkflowDiagnosticsAndTestView: View {
  @ObservedObject var store: WorkflowEditorStore
  let context: WorkflowEditorHostContext
  let draft: WorkflowDocument
  let entryState: WorkflowDraftEntry
  let compiledEntries: [WorkflowDocument.Entry]
  let onApproveEntry: (WorkflowDocument, WorkflowDocument.Entry) -> Void
  let onRevokeEntry: (WorkflowDocument, WorkflowDocument.Entry) -> Void
  let onRequestTest: (WorkflowDocument, WorkflowDocument.Entry) -> Void

  private var activeEntry: WorkflowDocument.Entry? {
    if let triggerID = store.selectedTestTriggerID,
      let match = compiledEntries.first(where: { $0.trigger.id == triggerID })
    {
      return match
    }
    return compiledEntries.first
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
    VStack(alignment: .leading, spacing: 10) {
      diagnosticsSection

      Divider()

      saveAndApprovalSection

      Divider()

      testRunnerSection

      if let message = store.statusMessage ?? context.testStatus {
        HStack(spacing: 6) {
          Image(systemName: store.statusIsError ? "exclamationmark.triangle.fill" : "info.circle")
            .foregroundStyle(store.statusIsError ? Color.orange : Color.secondary)
          Text(message)
            .font(.caption)
            .foregroundStyle(store.statusIsError ? Color.orange : Color.secondary)
            .textSelection(.enabled)
        }
        .accessibilityIdentifier("devpilot.workflow.editor.status")
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
  }

  private var diagnosticsSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label("入口兼容诊断", systemImage: "checkmark.shield")
        .font(.system(size: 12, weight: .semibold))

      if let publishError = publishValidationError {
        Label(publishError, systemImage: "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(.orange)
      }

      if compiledEntries.isEmpty {
        Label("尚未添加关键词入口节点（Keyword）。", systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(.orange)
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
    let savedDoc = entryState.hasChanges ? nil : entryState.baseline
    let isApproved = savedDoc.map { context.isEntryApproved($0, entry.trigger.id) } ?? false
    let canAuthorize =
      savedDoc != nil && savedDoc?.isEnabled == true && entry.isRunnable && !store.isApproving

    return HStack(spacing: 8) {
      Button {
        store.selectedTestTriggerID = entry.trigger.id
        store.selectedNodeID = entry.trigger.id
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(entry.trigger.keyword.isEmpty ? "（未设关键词）" : "/wf \(entry.trigger.keyword)")
              .font(.system(size: 11, weight: .semibold, design: .monospaced))
            Text(entryStatusLabel(entry: entry, isApproved: isApproved))
              .font(.caption2)
              .foregroundStyle(entryStatusColor(entry: entry, isApproved: isApproved))
            Text("· \(entryOutputLabel(entry))")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
          if let diagnostic = entry.diagnostic {
            Text(diagnostic)
              .font(.caption2)
              .foregroundStyle(entry.isRunnable ? Color.secondary : Color.orange)
          }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if compiledEntries.count > 1, let savedDoc, context.onApprove != nil {
        if isApproved {
          Button("撤销授权") {
            onRevokeEntry(savedDoc, entry)
          }
          .buttonStyle(.bordered)
          .controlSize(.mini)
          .accessibilityIdentifier("devpilot.workflow.editor.revoke.\(entry.trigger.id)")
        } else {
          Button("授权运行") {
            onApproveEntry(savedDoc, entry)
          }
          .buttonStyle(.bordered)
          .controlSize(.mini)
          .disabled(!canAuthorize)
          .accessibilityIdentifier("devpilot.workflow.editor.approve.\(entry.trigger.id)")
        }
      }
    }
    .padding(.horizontal, 4)
    .padding(.vertical, 2)
    .background(.quaternary.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))
  }

  private var saveAndApprovalSection: some View {
    let savedDoc = entryState.hasChanges ? nil : entryState.baseline
    let current = activeEntry
    let isApproved =
      savedDoc.flatMap { doc in current.map { context.isEntryApproved(doc, $0.trigger.id) } }
      ?? false
    let canAuthorize =
      savedDoc != nil && savedDoc?.isEnabled == true && current?.isRunnable == true
      && !store.isApproving

    return HStack(spacing: 8) {
      Button("放弃修改") {
        store.showingDiscardConfirm = true
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .disabled(!entryState.hasChanges)
      .accessibilityIdentifier("devpilot.workflow.editor.discard")

      Button("保存工作流") {
        store.saveSelected(using: context.onSave)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.small)
      .disabled(!entryState.hasChanges)
      .accessibilityIdentifier("devpilot.workflow.editor.save")

      Spacer(minLength: 4)

      if let current, context.onApprove != nil {
        if let savedDoc, isApproved {
          Label("本次会话已授权", systemImage: "checkmark.seal.fill")
            .font(.caption2)
            .foregroundStyle(.green)
          Button("撤销授权") {
            onRevokeEntry(savedDoc, current)
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.workflow.editor.revoke")
        } else {
          Button(store.isApproving ? "正在授权…" : "授权运行（仅本次会话）") {
            if let savedDoc {
              onApproveEntry(savedDoc, current)
            }
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .disabled(!canAuthorize)
          .help(
            entryState.hasChanges
              ? "请先保存修改后再授权"
              : (savedDoc?.isEnabled != true
                ? "请先启用并保存工作流"
                : (current.isRunnable ? "授权后仅在本次会话内允许运行该入口" : "请先修复不兼容节点"))
          )
          .accessibilityIdentifier("devpilot.workflow.editor.approve")
        }
      }
    }
  }

  private var testRunnerSection: some View {
    let savedDoc = entryState.hasChanges ? nil : entryState.baseline
    let current = activeEntry
    let canTest =
      savedDoc != nil && savedDoc?.isEnabled == true && current?.isRunnable == true
      && !context.isRunningTest && !store.isApproving

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Label("试运行", systemImage: "play.circle")
          .font(.system(size: 12, weight: .semibold))

        if compiledEntries.count > 1 {
          Picker(
            "入口",
            selection: Binding(
              get: { activeEntry?.trigger.id ?? "" },
              set: { store.selectedTestTriggerID = $0 })
          ) {
            ForEach(compiledEntries) { entry in
              Text(
                entry.trigger.keyword.isEmpty ? entry.trigger.id : "/wf \(entry.trigger.keyword)"
              )
              .tag(entry.trigger.id)
            }
          }
          .labelsHidden()
          .frame(maxWidth: 170)
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.workflow.editor.testEntry")
        }

        Spacer()

        if let reason = testBlockedReason(savedDoc: savedDoc, entry: current) {
          Text(reason)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
      }

      HStack(spacing: 8) {
        TextField(
          testInputPlaceholder(for: current),
          text: $store.testInput
        )
        .textFieldStyle(.roundedBorder)
        .disabled(current?.trigger.argument == WorkflowDocument.Argument.none)
        .accessibilityIdentifier("devpilot.workflow.editor.testInput")

        if context.isRunningTest {
          Button("取消运行") {
            context.onCancelTest?()
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.workflow.editor.testCancel")
        } else {
          Button("试运行") {
            if let savedDoc, let current {
              onRequestTest(savedDoc, current)
            }
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
          .disabled(!canTest)
          .accessibilityIdentifier("devpilot.workflow.editor.test")
        }
      }

      if let candidate = context.transientCandidate {
        transientCandidateCard(candidate)
      }
    }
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
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
      }

      Spacer(minLength: 4)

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
      .buttonStyle(.borderedProminent)
      .controlSize(.small)
      .accessibilityIdentifier("devpilot.workflow.editor.copyCandidate")

      Button("清除") {
        context.onClearTransientCandidate?()
      }
      .buttonStyle(.bordered)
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

  private func entryStatusLabel(entry: WorkflowDocument.Entry, isApproved: Bool) -> String {
    if !entry.isRunnable { return "待修复" }
    if isApproved { return "已授权" }
    return entry.diagnostic == nil ? "可运行" : "可运行（含提示）"
  }

  private func entryStatusColor(entry: WorkflowDocument.Entry, isApproved: Bool) -> Color {
    if !entry.isRunnable { return .orange }
    if isApproved { return .green }
    return .blue
  }

  private func entryOutputLabel(_ entry: WorkflowDocument.Entry) -> String {
    if let candidate = entry.nativeCandidate {
      switch candidate {
      case .uuid: return "UUID 候选"
      case .password(let opts): return "安全密码（\(opts.length) 位）"
      }
    }
    switch entry.outputKind {
    case .text: return "文本输出"
    case .clipboard: return "剪贴板输出"
    case .candidate: return "本机候选"
    }
  }
}

// MARK: - Explicit Approval Sheet for Test Execution

private struct WorkflowApprovalSheetView: View {
  let target: PendingApprovalTarget
  let isApproving: Bool
  let onCancel: () -> Void
  let onConfirm: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("授权并试运行工作流入口", systemImage: "checkmark.shield")
        .font(.headline)

      VStack(alignment: .leading, spacing: 6) {
        Text("工作流：\(target.document.name)")
          .font(.subheadline.weight(.medium))
        Text("关键词：/wf \(target.entry.trigger.keyword)")
          .font(.system(size: 12, design: .monospaced))
        if let manifest = target.entry.manifest {
          Text("已编译步骤：\(manifest.nodes.map(\.name).joined(separator: " → "))")
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if let candidate = target.entry.nativeCandidate {
          switch candidate {
          case .uuid:
            Text("执行路径：本机原生 UUID v4 候选生成")
              .font(.caption)
              .foregroundStyle(.secondary)
          case .password(let opts):
            Text("执行路径：本机安全随机密码（\(opts.length) 位，瞬时候选路径）")
              .font(.caption)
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

      Text("本次授权仅在当前会话有效。退出应用、清除会话或修改流程执行图/参数后，需要重新授权。")
        .font(.caption)
        .foregroundStyle(.secondary)

      HStack {
        Spacer()
        Button("取消", action: onCancel)
          .keyboardShortcut(.cancelAction)
          .disabled(isApproving)
          .accessibilityIdentifier("devpilot.workflow.editor.approveSheet.cancel")
        Button(isApproving ? "正在授权…" : "授权并试运行", action: onConfirm)
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .disabled(isApproving)
          .accessibilityIdentifier("devpilot.workflow.editor.approveSheet.confirm")
      }
    }
    .padding(18)
    .frame(width: 420)
    .accessibilityIdentifier("devpilot.workflow.editor.approveSheet")
  }
}

// MARK: - Explicit Import Conflict Resolution Sheet

private struct WorkflowImportConflictSheetView: View {
  let conflict: PendingImportConflict
  let onKeepDirty: () -> Void
  let onDiscardAndLoad: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("当前工作流有未保存修改", systemImage: "exclamationmark.triangle.fill")
        .font(.headline)
        .foregroundStyle(.orange)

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
        .font(.caption)
        .foregroundStyle(.secondary)
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))

      Text("为防止丢失你的本地图编辑，不会自动覆盖当前草稿。请选择保留当前未保存修改，或明确放弃修改并载入新导入的预览。")
        .font(.caption)
        .foregroundStyle(.secondary)

      HStack {
        Spacer()
        Button("保留当前未保存修改", action: onKeepDirty)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.workflow.editor.importConflict.keep")
        Button("放弃修改并载入新版本", role: .destructive, action: onDiscardAndLoad)
          .buttonStyle(.borderedProminent)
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
    case .notification: "通知（仅保留）"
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
    case .notification: "bell.slash"
    }
  }

  fileprivate var tint: Color {
    switch self {
    case .keyword: .blue
    case .unsupported: .orange
    case .base64Encode, .base64Decode: .indigo
    case .trim, .parseJSON, .formatJSON, .minifyJSON, .urlEncode, .timestamp, .hashSHA256: .teal
    case .uuid: .purple
    case .password: .pink
    case .clipboard: .green
    case .notification: .secondary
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
