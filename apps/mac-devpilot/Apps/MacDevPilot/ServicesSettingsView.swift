import AppKit
import Combine
import DevPilotCore
import SwiftUI
import UniformTypeIdentifiers

private struct ServiceConflictListeners: View {
  @ObservedObject var model: PortsViewModel
  let observation: CatalogServiceObservation

  var body: some View {
    ServiceConflictListenerCard(evidence: model.conflictListeners(for: observation))
  }
}

private struct ServiceConflictListenerCard: View {
  @Environment(\.devPilotPalette) private var palette
  let evidence: ServiceConflictListenerEvidence?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      details
      HStack(spacing: 8) {
        Label("此处仅显示观察到的监听信息。", systemImage: "lock")
        Spacer(minLength: 0)
        if let observedAt = evidence?.observedAt {
          Text("扫描于 \(observedAt.formatted(date: .numeric, time: .standard))")
            .monospacedDigit()
        }
      }
      .font(.system(size: 12)).foregroundStyle(palette.sub)
      .padding(.horizontal, 12).padding(.top, 5)
    }
  }

  private var details: some View {
    VStack(spacing: 0) {
      if let rows = evidence?.rows, !rows.isEmpty {
        let visibleRows = rows.prefix(3)
        let addresses = visibleRows.flatMap { $0.sockets.prefix(3).map(\.endpoint) }
        let processes = visibleRows.map { "\($0.processName) · PID \(String($0.pid))" }
        row(
          "监听地址", symbol: "network",
          value: summary(
            addresses, hasMore: rows.count > 3 || visibleRows.contains { $0.sockets.count > 3 }))
        Divider().padding(.horizontal, 14)
        row("进程", symbol: "terminal", value: summary(processes, hasMore: rows.count > 3))
        Divider().padding(.horizontal, 14)
        row("服务归属", symbol: "shield", value: "未核验", isOwnership: true)
      } else {
        Label(
          evidence == nil ? "暂无可用于此次冲突的监听快照。" : "当前显示范围内没有匹配的监听记录。",
          systemImage: "network"
        )
        .font(.system(size: 13)).foregroundStyle(palette.sub)
        .frame(maxWidth: .infinity, minHeight: 47, alignment: .leading)
        .padding(.horizontal, 18)
      }
    }
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay {
      RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator).allowsHitTesting(false)
    }
    .accessibilityIdentifier("devpilot.services.conflictListeners")
  }

  private func summary(_ values: [String], hasMore: Bool) -> String {
    let distinct = Array(Set(values)).sorted()
    return distinct.prefix(3).joined(separator: "\n") + (hasMore || distinct.count > 3 ? " …" : "")
  }

  private func row(_ title: String, symbol: String, value: String, isOwnership: Bool = false)
    -> some View
  {
    HStack(spacing: 9) {
      Label {
        Text(title)
      } icon: {
        Image(systemName: symbol).foregroundStyle(palette.muted).frame(width: 22)
      }
      Spacer(minLength: 0)
      if isOwnership {
        Text(value).font(.system(size: 12)).foregroundStyle(palette.warning)
          .padding(.horizontal, 10).frame(height: 24)
          .background(palette.warning.opacity(0.115), in: RoundedRectangle(cornerRadius: 7))
      } else {
        Text(value).font(.system(size: 13, design: .monospaced))
          .textSelection(.enabled).multilineTextAlignment(.trailing)
          .lineLimit(3).padding(.vertical, 6)
      }
    }
    .font(.system(size: 13))
    .padding(.horizontal, 18).frame(minHeight: 47)
  }
}

private struct ServiceSettingsEntry {
  var draft: ServiceEditorDraft
  var baseline: ServiceEditorDraft
  var revision: String
  var isNew: Bool
  var portsText: String
  var portsError: Bool = false
  var hasChanges: Bool { isNew || draft != baseline || portsError }

  init(draft: ServiceEditorDraft, revision: String, isNew: Bool = false) {
    self.draft = draft
    baseline = draft
    self.revision = revision
    self.isNew = isNew
    if case .ports(let ports) = draft.value(for: .expectedPorts) {
      portsText = ports.map(String.init).joined(separator: ", ")
    } else {
      portsText = ""
    }
  }
}

/// Keeps one draft per stable ID. Saving one service never replaces another service's draft.
@MainActor
final class ServicesSettingsEditor: ObservableObject {
  let catalog: ServiceCatalogModel
  @Published var selectedID: String?
  @Published var search = ""
  @Published var filter: ServiceSettingsFilter = .all
  @Published var showsList = true
  @Published private(set) var portConflictSourceRemoved = false
  @Published private var entries: [String: ServiceSettingsEntry] = [:]
  @Published private(set) var message: String?
  @Published private(set) var isSaving = false

  init(catalog: ServiceCatalogModel) {
    self.catalog = catalog
    synchronize()
  }

  var drafts: [ServiceEditorDraft] {
    entries.values.map(\.draft).sorted { lhs, rhs in
      let left = catalog.preference(for: lhs.id)
      let right = catalog.preference(for: rhs.id)
      if left.favorite != right.favorite { return left.favorite }
      if left.sortIndex != right.sortIndex { return left.sortIndex < right.sortIndex }
      let comparison = lhs.name.localizedStandardCompare(rhs.name)
      return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
    }.filter { draft in
      let matchesSearch =
        search.isEmpty || draft.name.localizedCaseInsensitiveContains(search)
        || draft.id.localizedCaseInsensitiveContains(search)
      let matchesFilter: Bool
      switch filter {
      case .all: matchesFilter = true
      case .enabled: matchesFilter = draft.enabled
      case .favorites: matchesFilter = catalog.preference(for: draft.id).favorite
      case .colima: matchesFilter = draft.kind == .colima
      case .tmux: matchesFilter = draft.kind == .tmuxProcess
      }
      return matchesSearch && matchesFilter
    }
  }

  var selectedDraft: ServiceEditorDraft? { selectedID.flatMap { entries[$0]?.draft } }
  var hasChanges: Bool { selectedID.flatMap { entries[$0]?.hasChanges } ?? false }
  var isNew: Bool { selectedID.flatMap { entries[$0]?.isNew } ?? false }
  var hasConflict: Bool {
    guard let selectedID, let entry = entries[selectedID] else { return false }
    return entry.hasChanges && entry.revision != catalog.revision
  }
  var portsText: String { selectedID.flatMap { entries[$0]?.portsText } ?? "" }
  var hasPortsError: Bool { selectedID.flatMap { entries[$0]?.portsError } ?? false }

  func synchronize() {
    let savedIDs = Set(catalog.services.map(\.id))
    for service in catalog.services {
      guard entries[service.id]?.hasChanges != true else { continue }
      entries[service.id] = ServiceSettingsEntry(
        draft: ServiceEditorDraft(service: service), revision: catalog.revision)
    }
    for id in Array(entries.keys) where !savedIDs.contains(id) {
      if entries[id]?.hasChanges == false { entries.removeValue(forKey: id) }
    }
    if !portConflictSourceRemoved,
      selectedID == nil || selectedID.flatMap({ entries[$0] }) == nil
    {
      selectedID = drafts.first?.id
    }
  }

  /// Explicit navigation reveals the requested ID without replacing any draft.
  func reveal(_ id: String) {
    synchronize()
    guard entries[id] != nil else { return }
    search = ""
    filter = .all
    select(id)
    showsList = false
  }

  func returnFromPortConflict(serviceID: String) {
    synchronize()
    if catalog.services.contains(where: { $0.id == serviceID }) {
      if selectedID != serviceID { select(serviceID) }
      showsList = false
    } else {
      portConflictSourceRemoved = true
      selectedID = nil
      showsList = true
    }
  }

  var canUseSavedService: Bool {
    guard let draft = selectedDraft else { return false }
    return !isNew && !hasChanges && !hasConflict && !isSaving && !catalog.isReadOnly
      && draft.enabled && catalog.services.contains { $0.id == draft.id && $0.enabled }
      && !catalog.busyServiceIDs.contains(draft.id)
  }

  var canStart: Bool {
    guard let id = selectedID else { return false }
    return canUseSavedService && catalog.trustedServiceIDs.contains(id)
      && catalog.observations[id]?.canStart == true
  }

  var canStop: Bool {
    guard let id = selectedID else { return false }
    return canUseSavedService && catalog.observations[id]?.canStop == true
  }

  @discardableResult func start() -> Task<Void, Never>? {
    guard canStart, let id = selectedID else { return nil }
    return catalog.start(serviceID: id)
  }

  @discardableResult func prepareStop(owner: UUID) -> Task<Void, Never>? {
    guard canStop, let id = selectedID else { return nil }
    return catalog.prepareStop(serviceID: id, owner: owner)
  }

  func select(_ id: String) {
    portConflictSourceRemoved = false
    selectedID = id
    message = nil
  }

  func update(_ value: ServiceFieldValue, for field: ServiceFieldID) {
    guard let selectedID, var entry = entries[selectedID], !isSaving else { return }
    do {
      try entry.draft.setValue(value, for: field)
      entries[selectedID] = entry
      message = nil
    } catch { message = Self.message(for: error) }
  }

  func updatePorts(_ text: String) {
    guard let selectedID, var entry = entries[selectedID], !isSaving else { return }
    entry.portsText = text
    let components = text.split(whereSeparator: { $0 == "," || $0 == "，" || $0.isWhitespace })
    let ports = components.compactMap { Int($0) }
    entry.portsError =
      ports.count != components.count || ports.contains { !(1...65_535).contains($0) }
      || Set(ports).count != ports.count
    if !entry.portsError { try? entry.draft.setValue(.ports(ports), for: .expectedPorts) }
    entries[selectedID] = entry
    message = nil
  }

  func add(_ recipe: ServiceSettingsRecipe) {
    guard !catalog.isReadOnly else { return }
    let suffix = UUID().uuidString.lowercased().prefix(8)
    let definition: ServiceDefinition
    switch recipe {
    case .colima:
      let source = ServiceCatalogRecipes.colima(
        id: "colima.\(suffix)", profile: "profile-\(suffix)")
      definition = ServiceDefinition(
        id: source.id, name: source.name, enabled: false, config: source.config)
    case .tmux:
      definition = ServiceCatalogRecipes.tmux(
        id: "service.\(suffix)", workingDirectory: "${HOME}/Projects")
    case .dsh:
      let source = ServiceCatalogRecipes.dsh(workingDirectory: "${HOME}/Projects/deepseek-harness")
      do {
        let copy = try ServiceEditorDraft(service: source).duplicated(
          existingServices: allDefinitions)
        insert(copy)
      } catch { message = Self.message(for: error) }
      return
    }
    insert(ServiceEditorDraft(service: definition))
  }

  func duplicate() {
    guard let draft = selectedDraft else { return }
    do { insert(try draft.duplicated(existingServices: allDefinitions)) } catch {
      message = Self.message(for: error)
    }
  }

  func discard() {
    guard let selectedID else { return }
    if let definition = catalog.services.first(where: { $0.id == selectedID }) {
      entries[selectedID] = ServiceSettingsEntry(
        draft: ServiceEditorDraft(service: definition), revision: catalog.revision)
    } else {
      entries.removeValue(forKey: selectedID)
      self.selectedID = drafts.first?.id
    }
    message = nil
  }

  func save() async {
    guard let selectedID, let entry = entries[selectedID],
      let configuration = catalog.configuration,
      !entry.portsError, !isSaving
    else { return }
    isSaving = true
    defer { isSaving = false }
    do {
      let definition = try entry.draft.definition(in: configuration)
      try await catalog.save(definition, expectedRevision: entry.revision)
      entries[selectedID] = ServiceSettingsEntry(
        draft: ServiceEditorDraft(service: definition), revision: catalog.revision)
      message = "已保存。启动前请检查并信任配置。"
      synchronize()
    } catch { message = Self.message(for: error) }
  }

  func remove() async {
    guard let selectedID, let entry = entries[selectedID], !isSaving else { return }
    if entry.isNew {
      discard()
      return
    }
    isSaving = true
    defer { isSaving = false }
    do {
      try await catalog.remove(serviceID: selectedID, expectedRevision: entry.revision)
      entries.removeValue(forKey: selectedID)
      self.selectedID = drafts.first?.id
      message = "已从配置移除；正在运行的进程保持原状。"
    } catch { message = Self.message(for: error) }
  }

  func setPreference(_ update: (inout ServiceCatalogPreferences) -> Void) {
    guard let selectedID else { return }
    var preference = catalog.preference(for: selectedID)
    update(&preference)
    do {
      try catalog.setPreference(preference, for: selectedID)
      objectWillChange.send()
      message = nil
    } catch { message = Self.message(for: error) }
  }

  func importFile() async {
    let panel = NSOpenPanel()
    panel.title = "导入服务配置"
    panel.allowedContentTypes = [UTType(filenameExtension: "yaml") ?? .plainText, .plainText]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let expectedRevision = catalog.revision
    let alert = NSAlert()
    alert.messageText = "替换已保存的服务配置？"
    alert.informativeText = "导入会替换整个服务目录。当前草稿会保留；导入的配置需要重新信任，且不会启动服务。"
    alert.addButton(withTitle: "导入")
    alert.addButton(withTitle: "取消")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    isSaving = true
    defer { isSaving = false }
    do {
      let data = try await Task.detached {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 1_048_577) ?? Data()
        guard data.count <= 1_048_576 else { throw ConfigurationError.inputTooLarge }
        return data
      }.value
      try await catalog.importConfiguration(data, expectedRevision: expectedRevision)
      synchronize()
      message = "已导入；请逐项检查并信任配置。"
    } catch { message = Self.message(for: error) }
  }

  func exportFile() async {
    let panel = NSSavePanel()
    panel.title = "导出脱敏服务模板"
    panel.message = "所有参数与环境变量值会被替换，服务默认禁用。导入前需要补全参数。"
    panel.nameFieldStringValue = "devpilot-services.yaml"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let data = try await catalog.exportConfiguration()
      try await Task.detached {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      }.value
      message = "已导出脱敏模板，需要补全参数和环境变量后再启用服务。"
    } catch { message = Self.message(for: error) }
  }

  private var allDefinitions: [ServiceDefinition] {
    guard let configuration = catalog.configuration else { return catalog.services }
    let pending = entries.values.filter(\.isNew).compactMap {
      try? $0.draft.definition(in: configuration)
    }
    return catalog.services + pending
  }

  private func insert(_ draft: ServiceEditorDraft) {
    entries[draft.id] = ServiceSettingsEntry(draft: draft, revision: catalog.revision, isNew: true)
    portConflictSourceRemoved = false
    selectedID = draft.id
    search = ""
    filter = .all
    message = "新服务默认禁用。完成配置后保存。"
  }

  private static func message(for error: Error) -> String {
    if let error = error as? ConfigRepositoryError { return error.message }
    if let error = error as? ServiceCatalogPreferencesError { return error.message }
    switch error {
    case ServiceEditorError.invalidDisplayName: return "显示名称不能为空或包含控制字符。"
    case ServiceEditorError.duplicateEnvironmentKey: return "环境变量名重复，请为每个变量保留一项。"
    case ConfigurationError.duplicateServiceID: return "服务 ID 重复。请复制或新建另一项服务。"
    case ConfigurationError.duplicateServiceIdentity: return "Profile 或 tmux 会话已被其他服务使用。"
    case ConfigurationError.invalidLoopbackURL: return "健康检查地址必须使用本机 HTTP 地址。"
    case ConfigurationError.inputTooLarge: return "配置文件超过 1 MB，未导入。"
    default: return "配置未保存。请检查字段格式、绝对路径、端口和 HTTP 状态范围。"
    }
  }
}

enum ServiceSettingsFilter: String, CaseIterable, Identifiable {
  case all = "全部"
  case enabled = "已启用"
  case favorites = "已收藏"
  case colima = "Colima"
  case tmux = "后台进程"
  var id: Self { self }
}

enum ServiceSettingsRecipe: String, CaseIterable, Identifiable {
  case colima = "Colima"
  case tmux = "后台进程"
  case dsh = "DeepSeek Harness 预设"
  var id: Self { self }
}

struct ServicesSettingsView: View {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design
  @StateObject private var browser = ServiceBrowserController()
  @ObservedObject var catalog: ServiceCatalogModel
  @StateObject private var editor: ServicesSettingsEditor
  let stopOwner: UUID
  let confirmationStore: ConfirmationArbiterStore?
  let portsModel: PortsViewModel?
  let onShowPort: (@MainActor (String, UInt16) -> Void)?
  let presentsStopConfirmation: Bool
  @State private var inspectorTab: InspectorTab = .overview
  @State private var width: CGFloat = 1_080

  private enum InspectorTab: String, CaseIterable {
    case overview = "概览"
    case configuration = "启动配置"
    case preferences = "偏好设置"
  }

  private var isCompact: Bool { width < 960 }
  private var usesSingleColumn: Bool { width < 800 }
  @State private var showingDelete = false
  @State private var showingDiscard = false
  @State private var showingTrust = false
  @State private var trustTarget: (serviceID: String, revision: String)?

  init(
    catalog: ServiceCatalogModel, editor: ServicesSettingsEditor? = nil, stopOwner: UUID = UUID(),
    confirmationStore: ConfirmationArbiterStore? = nil,
    portsModel: PortsViewModel? = nil,
    onShowPort: (@MainActor (String, UInt16) -> Void)? = nil, presentsStopConfirmation: Bool = true
  ) {
    self.catalog = catalog
    self.stopOwner = stopOwner
    self.confirmationStore = confirmationStore
    self.portsModel = portsModel
    self.onShowPort = onShowPort
    self.presentsStopConfirmation = presentsStopConfirmation
    let resolvedEditor = editor ?? ServicesSettingsEditor(catalog: catalog)
    _editor = StateObject(wrappedValue: resolvedEditor)
    _inspectorTab = State(initialValue: resolvedEditor.hasChanges ? .configuration : .overview)
  }

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      if !usesSingleColumn || editor.showsList || editor.selectedDraft == nil {
        sidebar.frame(width: usesSingleColumn ? nil : (isCompact ? 237 : 296))
          .overlay(alignment: .trailing) {
            if !usesSingleColumn {
              Rectangle().fill(palette.separator).frame(width: 1).allowsHitTesting(false)
            }
          }
      }
      if !usesSingleColumn || (!editor.showsList && editor.selectedDraft != nil) {
        detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
    .foregroundStyle(palette.text)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      GeometryReader { proxy in
        Color.clear.onChange(of: proxy.size.width, initial: true) { _, value in width = value }
      }
    }
    .disabled(hasOtherConfirmation)
    .allowsHitTesting(!hasOtherConfirmation)
    .accessibilityHidden(hasOtherConfirmation)
    .modifier(
      ManagedServiceStopPresentation(
        catalog: catalog, owner: stopOwner, isEnabled: presentsStopConfirmation)
    )
    .onChange(of: editor.selectedID) { _, _ in
      catalog.cancelStop(owner: stopOwner)
      if editor.selectedDraft != nil {
        inspectorTab = editor.hasChanges ? .configuration : .overview
        editor.showsList = false
      }
    }
    .onChange(of: catalog.revision) { editor.synchronize() }
    .onChange(of: catalog.services) { editor.synchronize() }
    .onAppear { editor.synchronize() }
    .alert("从配置移除此服务？", isPresented: $showingDelete) {
      Button("取消", role: .cancel) {}
      Button("移除", role: .destructive) { Task { await editor.remove() } }
    } message: {
      Text("仅删除配置条目，不会停止进程或删除项目、日志文件。")
    }
    .alert("放弃当前服务的未保存修改？", isPresented: $showingDiscard) {
      Button("保留修改", role: .cancel) {}
      Button("放弃修改", role: .destructive) { editor.discard() }
    } message: {
      Text("将使用当前已保存的配置。其他服务的草稿不受影响。")
    }
    .alert("信任此服务的已保存配置？", isPresented: $showingTrust) {
      Button("取消", role: .cancel) { trustTarget = nil }
      Button("信任配置") {
        if let target = trustTarget {
          trustTarget = nil
          Task {
            await catalog.approve(serviceID: target.serviceID, expectedRevision: target.revision)
          }
        }
      }
    } message: {
      Text("请确认可执行程序、参数、目录和环境变量来自可信来源。信任后可手动启动；此操作本身不会启动服务。")
    }
    .accessibilityIdentifier("devpilot.services.settings")
  }

  private var ownsStopConfirmation: Bool {
    catalog.stopConfirmationOwner == stopOwner && catalog.pendingStop != nil
  }

  private var hasOtherConfirmation: Bool {
    guard let active = confirmationStore?.activeProposal else { return false }
    return !ownsStopConfirmation || active.owner != "service"
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text("服务").font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
        Text(catalog.services.count, format: .number)
          .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.sub)
          .padding(.horizontal, 7).padding(.vertical, 3)
          .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
        Spacer(minLength: 0)
        Menu {
          ForEach(ServiceSettingsRecipe.allCases) { recipe in
            Button(recipe.rawValue) { editor.add(recipe) }
          }
        } label: {
          Image(systemName: "plus").font(.system(size: 13, weight: .medium))
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .frame(width: 30, height: 30)
        .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator)
            .allowsHitTesting(false)
        }
        .disabled(catalog.isReadOnly || editor.isSaving)
        .accessibilityLabel("添加服务")
        .accessibilityIdentifier("devpilot.services.add")
      }
      .padding(.top, 5).padding(.horizontal, 20).frame(height: 71)
      HStack(spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
            .accessibilityHidden(true)
          TextField(isCompact ? "搜索服务" : "搜索名称或 ID", text: $editor.search)
            .textFieldStyle(.plain)
            .accessibilityIdentifier("devpilot.services.search")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 9).frame(height: 35)
        .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator).allowsHitTesting(false)
        }
        serviceFilter
      }
      .padding(.horizontal, 17).padding(.bottom, 20)
      if editor.portConflictSourceRemoved {
        Label("来源服务已从配置移除，已返回服务列表。", systemImage: "info.circle")
          .font(.caption).foregroundStyle(palette.sub)
          .padding(.horizontal, 17).padding(.bottom, 12)
          .accessibilityIdentifier("devpilot.services.portConflictSourceRemoved")
          #if DEV_PILOT_UI_FIXTURES
            .background(SettingsRouteTestAnchor(id: "devpilot.services.portConflictSourceRemoved"))
          #endif
      }
      if let message = catalog.errorMessage, editor.selectedDraft == nil {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(palette.warning).padding(.horizontal, 16)
          .accessibilityIdentifier("devpilot.services.configurationError")
      }
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(editor.drafts, id: \.id) { draft in serviceRow(draft) }
          ForEach(catalog.unsupportedServices) { service in
            VStack(alignment: .leading, spacing: 4) {
              Label(service.name, systemImage: "questionmark.square.dashed")
              Text("\(service.kind) · 不支持，仅供查看")
                .font(.caption).foregroundStyle(palette.sub)
              Text(service.id).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
          }
          if editor.drafts.isEmpty && catalog.unsupportedServices.isEmpty {
            Text(editor.search.isEmpty ? "添加服务以开始配置" : "没有匹配的服务")
              .font(.caption).foregroundStyle(palette.sub).padding(.vertical, 24)
          }
        }
        .padding(.horizontal, 11)
      }
      .scrollBounceBehavior(.basedOnSize)
      Divider()
      HStack {
        Menu {
          Button("导入 YAML…") { Task { await editor.importFile() } }
            .disabled(catalog.isReadOnly)
          Button("导出脱敏模板 YAML…") { Task { await editor.exportFile() } }
            .disabled(catalog.configuration == nil)
        } label: {
          Label("配置文件", systemImage: "folder")
        }
        .menuStyle(.borderlessButton)
        .accessibilityIdentifier("devpilot.services.fileMenu")
        Spacer()
        Button {
          Task { await catalog.reload() }
        } label: {
          Image(systemName: "arrow.clockwise").frame(width: 30, height: 30)
        }
        .buttonStyle(.borderless).foregroundStyle(palette.sub)
        .help("重新读取配置，保留未保存草稿")
        .accessibilityLabel("重新读取配置")
        .accessibilityIdentifier("devpilot.services.reload")
      }
      .padding(.horizontal, 16).frame(height: 54)
      .disabled(editor.isSaving)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(palette.list)
  }

  private var serviceFilter: some View {
    Menu {
      Picker("筛选服务", selection: $editor.filter) {
        ForEach(ServiceSettingsFilter.allCases) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.inline)
    } label: {
      Group {
        if isCompact {
          Image(systemName: "line.3.horizontal.decrease")
        } else {
          HStack(spacing: 7) {
            Text(editor.filter.rawValue).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10))
          }
        }
      }
      .font(.system(size: 13)).foregroundStyle(palette.sub)
      .frame(width: isCompact ? 32 : 74, height: 35).contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .frame(width: isCompact ? 32 : 74, height: 35)
    .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator)
        .allowsHitTesting(false)
    }
    .accessibilityLabel("筛选服务")
    .accessibilityValue(editor.filter.rawValue)
    .accessibilityIdentifier("devpilot.services.filter")
  }

  private func serviceRow(_ draft: ServiceEditorDraft) -> some View {
    let saved = savedService(for: draft.id)
    let selected = editor.selectedID == draft.id
    let observation = catalog.observations[draft.id]
    let status = saved.map { $0.enabled ? statusText(draft.id) : "已禁用" } ?? "未保存"
    let tint = saved?.enabled == true ? palette.serviceStatus(observation?.status) : palette.muted
    return Button {
      editor.select(draft.id)
      editor.showsList = false
    } label: {
      HStack(spacing: isCompact ? 10 : 13) {
        ServiceIcon(
          symbol: draft.descriptor.symbolName,
          tint: palette.serviceIconTint(draft.kind, id: draft.id),
          size: isCompact ? 32 : 36, filled: true)
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 5) {
            let name = saved?.name ?? draft.name
            Text(name.isEmpty ? "未命名服务" : name)
              .font(.system(size: 14, weight: .semibold)).lineLimit(1)
            if catalog.preference(for: draft.id).favorite {
              Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(
                palette.warning)
            }
          }
          HStack(spacing: 5) {
            StatusDot(color: tint)
            Text(status).foregroundStyle(tint)
            Text("· \(draft.descriptor.title)").foregroundStyle(palette.muted)
          }
          .font(.system(size: 12)).lineLimit(1)
        }
        Spacer(minLength: 0)
        if selected {
          Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(palette.accent)
            .accessibilityHidden(true)
        }
      }
      .padding(.horizontal, 11)
      .frame(
        maxWidth: .infinity, minHeight: design.rowHeight + (isCompact ? 15 : 23),
        alignment: .leading
      )
      .background(
        palette.primary.opacity(selected ? 0.19 : 0), in: RoundedRectangle(cornerRadius: 10)
      )
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: 10).strokeBorder(palette.primary.opacity(0.55))
            .allowsHitTesting(false)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.services.row.\(draft.id)")
    .accessibilityAddTraits(selected ? [.isSelected] : [])
  }

  @ViewBuilder private var detail: some View {
    if let draft = editor.selectedDraft {
      VStack(alignment: .leading, spacing: 0) {
        inspectorToolbar(draft)
        ScrollView {
          VStack(alignment: .leading, spacing: 21) {
            serviceHeader(draft)
            inspectorTabs
            if let message = catalog.errorMessage {
              warning(message, description: nil)
                .accessibilityIdentifier("devpilot.services.configurationError")
            }
            if editor.hasConflict {
              warning("配置已更新", description: "草稿已保留。重新读取已保存值后再修改。")
                .accessibilityIdentifier("devpilot.services.conflict")
            }
            switch inspectorTab {
            case .overview:
              overview(draft)
            case .configuration:
              editorFields(draft)
            case .preferences:
              if !editor.isNew {
                presentationSettings(draft.id)
                  .disabled(catalog.isReadOnly || editor.isSaving)
              } else {
                Text("保存配置后即可调整此服务的显示与启动偏好。")
                  .font(.callout).foregroundStyle(palette.muted)
              }
            }
          }
          .padding(.horizontal, isCompact ? 24 : 32)
          .padding(.top, isCompact ? 17 : 34).padding(.bottom, 22)
          .frame(maxWidth: 996, alignment: .leading)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.top)
        if let message = editor.message {
          Text(message).font(.caption).foregroundStyle(palette.sub)
            .accessibilityIdentifier("devpilot.services.feedback")
            .padding(.horizontal, isCompact ? 24 : 32).padding(.vertical, 5)
        }
        inspectorFooter(draft)
      }
    } else {
      VStack(spacing: 10) {
        Image(systemName: "square.stack.3d.up").font(.system(size: 28)).foregroundStyle(
          palette.muted)
        Text(catalog.isLoading ? "正在读取服务配置…" : "选择或添加一个服务").font(.headline)
        Text("每个服务独立配置启动方式、健康检查和菜单显示。")
          .font(.caption).foregroundStyle(palette.sub).multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func inspectorToolbar(_ draft: ServiceEditorDraft) -> some View {
    HStack(spacing: 9) {
      if usesSingleColumn {
        Button {
          editor.showsList = true
        } label: {
          Label("服务", systemImage: "chevron.left")
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("devpilot.services.backToList")
        #if DEV_PILOT_UI_FIXTURES
          .background(SettingsRouteTestAnchor(id: "devpilot.services.backToList"))
        #endif
      } else {
        Label("服务", systemImage: "square.3.layers.3d")
      }
      Text("/").foregroundStyle(palette.muted).accessibilityHidden(true)
      Text(savedService(for: draft.id)?.name ?? (draft.name.isEmpty ? "新服务" : draft.name))
        .foregroundStyle(palette.text).lineLimit(1)
      Spacer(minLength: 0)
      Menu {
        Button("复制服务") { editor.duplicate() }
        Button("从配置移除…", role: .destructive) { showingDelete = true }
      } label: {
        Image(systemName: "ellipsis").frame(width: 33, height: 30)
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .disabled(catalog.isReadOnly || editor.isSaving)
      .accessibilityLabel("服务操作")
    }
    .font(.system(size: 13))
    .foregroundStyle(palette.sub)
    .padding(.horizontal, isCompact ? 24 : 25)
    .frame(height: 54)
    .overlay(alignment: .bottom) { Divider() }
  }

  private func serviceHeader(_ draft: ServiceEditorDraft) -> some View {
    let saved = savedService(for: draft.id)
    let observation = catalog.observations[draft.id]
    let trusted = catalog.trustedServiceIDs.contains(draft.id)
    let busy = catalog.busyServiceIDs.contains(draft.id)
    let name = saved?.name ?? (draft.name.isEmpty ? "新服务" : draft.name)
    let status = saved.map { $0.enabled ? statusText(draft.id) : "已禁用" } ?? "未保存"
    let tint = saved?.enabled == true ? palette.serviceStatus(observation?.status) : palette.muted
    let access = saved.map(ServiceAccessInfo.init)
    return VStack(alignment: .leading, spacing: 17) {
      VStack(alignment: .leading, spacing: 11) {
        Text(name).font(.system(size: isCompact ? 25 : 29, weight: .semibold))
          .lineLimit(2).accessibilityAddTraits(.isHeader)
        HStack(spacing: 9) {
          StatusDot(color: busy ? palette.accent : tint)
          Text(busy ? "操作中…" : status)
            .foregroundStyle(busy ? palette.accent : tint)
            .accessibilityIdentifier("devpilot.services.lifecycle.status")
          Divider().frame(height: 13)
          Text(draft.descriptor.title).foregroundStyle(palette.sub)
          if saved != nil {
            Divider().frame(height: 13)
            Label(trusted ? "本机已信任" : "待信任", systemImage: trusted ? "checkmark.shield" : "shield")
              .foregroundStyle(trusted ? palette.success : palette.warning)
          }
          if busy { ProgressView().controlSize(.small) }
        }.font(.system(size: 13))
      }
      .padding(.trailing, design.usesDecoration && !isCompact ? 160 : 0)
      HStack(spacing: 11) {
        if observation?.status == .portConflict, let port = observation?.conflictingPorts.first,
          let onShowPort
        {
          Button {
            onShowPort(draft.id, port)
          } label: {
            Label("查看端口", systemImage: "network").frame(minWidth: 88, minHeight: 36)
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .accessibilityIdentifier("devpilot.services.viewConflictPort")
          #if DEV_PILOT_UI_FIXTURES
            .background(SettingsRouteTestAnchor(id: "devpilot.services.viewConflictPort"))
          #endif
        } else if let url = access?.browserURL {
          Button {
            browser.open(
              serviceID: draft.id, url: url, revision: catalog.revision, catalog: catalog)
          } label: {
            Label("打开网页", systemImage: "arrow.up.right").frame(minWidth: 88, minHeight: 36)
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(
            !browser.canOpen(
              serviceID: draft.id, url: url, revision: catalog.revision, catalog: catalog)
          )
          .help("在 Google Chrome 中打开 \(url.absoluteString)")
        }
        if observation?.canStop == true {
          Button {
            editor.prepareStop(owner: stopOwner)
          } label: {
            Label("停止…", systemImage: "stop").frame(minWidth: 63, minHeight: 36)
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(!editor.canStop)
          .accessibilityIdentifier("devpilot.services.lifecycle.stop")
        } else {
          Button {
            editor.start()
          } label: {
            Label("启动", systemImage: "play").frame(minWidth: 63, minHeight: 36)
          }
          .buttonStyle(DevPilotButtonStyle(prominent: access?.browserURL == nil))
          .disabled(!editor.canStart)
          .accessibilityIdentifier("devpilot.services.lifecycle.start")
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(alignment: .topTrailing) {
      if design.usesDecoration && !usesSingleColumn {
        ZStack {
          RadialGradient(
            colors: [palette.primary.opacity(0.20), .clear], center: .center,
            startRadius: 4, endRadius: isCompact ? 80 : 155)
          DevPilotGlider().frame(width: isCompact ? 128 : 190, height: 105)
        }
        .frame(width: isCompact ? 162 : 326, height: isCompact ? 119 : 124)
        .allowsHitTesting(false)
      }
    }
  }

  private var inspectorTabs: some View {
    HStack(spacing: 28) {
      ForEach(InspectorTab.allCases, id: \.self) { tab in
        Button {
          inspectorTab = tab
        } label: {
          Text(tab.rawValue)
            .font(.system(size: 14, weight: inspectorTab == tab ? .semibold : .regular))
            .foregroundStyle(inspectorTab == tab ? palette.accent : palette.sub)
            .padding(.horizontal, 3).frame(minHeight: 42)
            .overlay(alignment: .bottom) {
              if inspectorTab == tab {
                RoundedRectangle(cornerRadius: 2).fill(palette.accent).frame(height: 2)
              }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(inspectorTab == tab ? [.isSelected] : [])
      }
      Spacer(minLength: 0)
    }
    .overlay(alignment: .bottom) { Rectangle().fill(palette.separator).frame(height: 1) }
  }

  private func savedService(for id: String) -> ServiceDefinition? {
    catalog.services.first(where: { $0.id == id })
  }

  @ViewBuilder private func overview(_ draft: ServiceEditorDraft) -> some View {
    let observation = catalog.observations[draft.id]
    let saved = savedService(for: draft.id)
    if let message = browser.messages[draft.id] {
      warning(message, description: nil)
    }
    if editor.hasChanges {
      warning("有未保存的修改", description: "先保存当前修改，再使用已保存配置启停服务。")
    } else if !editor.isNew && !catalog.trustedServiceIDs.contains(draft.id) {
      warning("待信任", description: "首次启动前请检查启动配置，点击“信任配置…”，再点击“启动”。")
    }
    if observation?.status == .portConflict, let ports = observation?.conflictingPorts,
      !ports.isEmpty
    {
      warning(
        "端口 \(ports.map(String.init).joined(separator: "、")) 已被占用",
        description: "仅凭端口无法确认进程归属。请查看监听详情或修改配置端口。")
    }
    runInformation(draft, saved: saved)
      .padding(.top, isCompact ? (observation?.status == .portConflict ? 7 : 0) : 10)
    if let message = catalog.operationMessages[draft.id], !message.isEmpty {
      Text("上次操作：\(message)").font(.caption).foregroundStyle(palette.sub)
        .accessibilityIdentifier("devpilot.services.lifecycle.message")
    }
    if let message = observation?.detailMessage, !message.isEmpty,
      message != catalog.operationMessages[draft.id]
    {
      Text(message).font(.caption).foregroundStyle(palette.sub)
        .accessibilityIdentifier("devpilot.services.lifecycle.observation")
    } else if observation == nil && !editor.isNew {
      Text("点击“刷新状态”检查服务。").font(.caption).foregroundStyle(palette.muted)
    }
    if !editor.isNew {
      presentationSettings(draft.id)
        .padding(.top, isCompact ? 0 : 10)
        .disabled(catalog.isReadOnly || editor.isSaving)
    }
  }

  private func runInformation(_ draft: ServiceEditorDraft, saved: ServiceDefinition?) -> some View {
    let observation = catalog.observations[draft.id]
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(observation?.status == .portConflict ? "端口详情" : "运行信息")
          .font(.system(size: 15, weight: .semibold))
        Spacer()
        Button {
          catalog.refresh(serviceID: draft.id)
        } label: {
          Label("刷新状态", systemImage: "arrow.clockwise")
        }
        .buttonStyle(.borderless).foregroundStyle(palette.sub)
        .disabled(
          editor.isNew || catalog.isReadOnly || !draft.enabled
            || catalog.busyServiceIDs.contains(draft.id) || editor.isSaving
        )
        .accessibilityIdentifier("devpilot.services.lifecycle.refresh")
      }
      if let observation, observation.status == .portConflict {
        if let portsModel {
          ServiceConflictListeners(model: portsModel, observation: observation)
        } else {
          ServiceConflictListenerCard(evidence: nil)
        }
        if let onShowPort {
          ForEach(observation.conflictingPorts, id: \.self) { port in
            Button {
              onShowPort(draft.id, port)
            } label: {
              Label("查看端口 \(String(port)) 的占用进程", systemImage: "arrow.up.right.square")
                .frame(minHeight: 28)
            }
            .buttonStyle(.borderless).foregroundStyle(palette.accent).padding(.horizontal, 12)
          }
        }
        DisclosureGroup("已保存的运行信息") {
          savedRunInformation(draft, saved: saved).padding(.top, 8)
        }
        .font(.system(size: 13)).foregroundStyle(palette.sub)
      } else {
        savedRunInformation(draft, saved: saved)
      }
    }
  }

  private func savedRunInformation(_ draft: ServiceEditorDraft, saved: ServiceDefinition?)
    -> some View
  {
    let access = saved.map(ServiceAccessInfo.init)
    let rowHeight = design.rowHeight
    return VStack(spacing: 0) {
      informationRow("服务 ID", icon: "touchid", value: draft.id, minHeight: rowHeight)
      if let access, !access.configuredPorts.isEmpty {
        Divider().padding(.horizontal, 14)
        informationRow(
          "配置端口", icon: "network",
          value: access.configuredPorts.map(String.init).joined(separator: "、"),
          minHeight: rowHeight)
      }
      if let url = access?.browserURL {
        Divider().padding(.horizontal, 14)
        informationRow("网页地址", icon: "link", value: url.absoluteString, minHeight: rowHeight)
      }
      if let saved {
        Divider().padding(.horizontal, 14)
        switch saved.config {
        case .tmuxProcess(let configuration):
          informationRow(
            "工作目录", icon: "folder", value: configuration.workingDirectory, minHeight: rowHeight)
        case .colima(let configuration):
          informationRow(
            "Profile", icon: "shippingbox", value: configuration.profile, minHeight: rowHeight)
        }
      }
    }
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay {
      RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator).allowsHitTesting(false)
    }
  }

  private func informationRow(_ label: String, icon: String, value: String, minHeight: CGFloat)
    -> some View
  {
    HStack(spacing: 9) {
      Label {
        Text(label)
      } icon: {
        Image(systemName: icon).foregroundStyle(palette.muted).frame(width: 22)
      }
      .foregroundStyle(palette.sub)
      Spacer(minLength: 0)
      Text(value).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
    }
    .font(.system(size: 13))
    .padding(.horizontal, 18).frame(minHeight: minHeight)
  }

  private func warning(_ title: String, description: String?) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 16)).foregroundStyle(palette.warning).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 7) {
        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.warning)
        if let description {
          Text(description).font(.system(size: 12.5)).foregroundStyle(palette.sub)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .padding(16).frame(
      maxWidth: .infinity, minHeight: description == nil ? nil : 71, alignment: .leading
    )
    .background(palette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
    .overlay {
      RoundedRectangle(cornerRadius: 11).strokeBorder(palette.warning.opacity(0.22))
        .allowsHitTesting(false)
    }
  }

  private func editorFields(_ draft: ServiceEditorDraft) -> some View {
    VStack(alignment: .leading, spacing: 22) {
      let fields = draft.descriptor.fields
      editorSection("基本信息", showsUnsavedChanges: editor.hasChanges && !editor.hasConflict) {
        editorRows(fields.filter { $0.group == .identity }, in: draft)
        informationRow(
          "服务类型", icon: "square.3.layers.3d", value: draft.descriptor.title, minHeight: 34
        )
        .overlay(alignment: .top) { editorRowDivider }
      }
      let launchOrder: [ServiceFieldID] = [
        .profile, .tmuxSession, .workingDirectory, .expectedPorts,
      ]
      let launchFields = launchOrder.compactMap { id in fields.first { $0.id == id } }
      if !launchFields.isEmpty {
        editorSection("运行环境") {
          editorRows(launchFields, in: draft)
        }
      }
      ForEach(ServiceFieldGroup.allCases.filter { $0 != .identity }, id: \.self) { group in
        let advanced = fields.filter { $0.group == group && !launchOrder.contains($0.id) }
        if !advanced.isEmpty {
          fieldSection(group.rawValue) {
            ForEach(advanced) { field in descriptorField(field, in: draft) }
          }
        }
      }
      if draft.kind == .tmuxProcess {
        fieldSection("启动预览") {
          Text(commandSummary(draft))
            .font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.sub)
          Text("参数与环境变量值默认遮罩；展开对应字段可逐项检查。")
            .font(.caption).foregroundStyle(palette.muted)
        }
      }
    }
    .disabled(catalog.isReadOnly || editor.isSaving)
  }

  private func editorSection<Content: View>(
    _ title: String, showsUnsavedChanges: Bool = false, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Text(title).font(.system(size: 15, weight: .semibold))
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 4)
        if showsUnsavedChanges {
          Label("有未保存的修改", systemImage: "pencil")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.warning)
            .padding(.horizontal, 9).frame(minHeight: 24)
            .background(palette.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }
      }
      .frame(minHeight: 24)
      VStack(alignment: .leading, spacing: 0, content: content)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
          RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator)
            .allowsHitTesting(false)
        }
    }
  }

  private func editorRows(_ fields: [ServiceFieldDescriptor], in draft: ServiceEditorDraft)
    -> some View
  {
    ForEach(fields) { field in
      let rowHeight: CGFloat = field.readOnly ? 60 : (field.control == .toggle ? 46 : 54)
      descriptorField(field, in: draft, symbol: editorSymbol(field.id))
        .padding(.horizontal, 18).padding(.vertical, 5)
        .frame(minHeight: rowHeight)
        .overlay(alignment: .top) {
          if field.id != fields.first?.id { editorRowDivider }
        }
    }
  }

  private var editorRowDivider: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
      .padding(.horizontal, 18).allowsHitTesting(false)
  }

  private func editorSymbol(_ id: ServiceFieldID) -> String? {
    switch id {
    case .id: "touchid"
    case .name: "pencil"
    case .enabled: "power.circle"
    case .profile: "shippingbox"
    case .tmuxSession: "terminal"
    case .workingDirectory: "folder"
    case .expectedPorts: "network"
    default: nil
    }
  }

  private func descriptorField(
    _ field: ServiceFieldDescriptor, in draft: ServiceEditorDraft, symbol: String? = nil
  )
    -> some View
  {
    ServiceDescriptorField(
      field: field, symbol: symbol, value: draft.value(for: field.id),
      portsText: editor.portsText, hasPortsError: editor.hasPortsError,
      update: { editor.update($0, for: field.id) }, updatePorts: editor.updatePorts
    )
    .id("\(draft.id).\(field.id.rawValue)")
  }

  private func inspectorFooter(_ draft: ServiceEditorDraft) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 9) {
        if inspectorTab == .configuration || editor.hasChanges {
          discardButton
          Spacer(minLength: 4)
          if editor.hasChanges {
            Text("保存后重新核验信任").font(.system(size: 12)).foregroundStyle(palette.muted)
          }
          trustButton(draft)
          saveButton
        } else {
          configurationStatus(draft)
          Spacer(minLength: 8)
          trustButton(draft)
          CheckedTime(date: catalog.observations[draft.id]?.checkedAt)
        }
      }
      HStack(spacing: 7) {
        if inspectorTab == .configuration || editor.hasChanges { discardButton }
        Spacer(minLength: 0)
        trustButton(draft)
        if inspectorTab == .configuration || editor.hasChanges { saveButton }
      }
    }
    .padding(.horizontal, isCompact ? 24 : 32)
    .frame(height: inspectorTab == .configuration || editor.hasChanges ? 57 : 54)
    .overlay(alignment: .top) { Divider() }
  }

  @ViewBuilder private func configurationStatus(_ draft: ServiceEditorDraft) -> some View {
    if catalog.observations[draft.id]?.status == .portConflict {
      Label("等待处理端口冲突", systemImage: "exclamationmark.shield")
        .foregroundStyle(palette.warning).font(.system(size: 12))
    } else if !editor.isNew && catalog.errorMessage == nil {
      Label("配置已保存", systemImage: "checkmark.circle")
        .foregroundStyle(palette.success).font(.system(size: 12))
    }
  }

  private var discardButton: some View {
    Button {
      showingDiscard = true
    } label: {
      Text(editor.hasConflict ? "读取已保存值…" : "放弃修改…").frame(minWidth: 67)
    }
    .buttonStyle(DevPilotButtonStyle())
    .disabled(!editor.hasChanges || editor.isSaving)
    .accessibilityIdentifier("devpilot.services.discard")
  }

  @ViewBuilder private func trustButton(_ draft: ServiceEditorDraft) -> some View {
    if !editor.isNew && !catalog.trustedServiceIDs.contains(draft.id) {
      Button("信任配置…") {
        trustTarget = (draft.id, catalog.revision)
        showingTrust = true
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(!draft.enabled || editor.hasChanges || catalog.isReadOnly || editor.isSaving)
      .help("启用并保存服务后，可信任当前配置。")
      .accessibilityIdentifier("devpilot.services.trust")
    }
  }

  private var saveButton: some View {
    Button {
      Task { await editor.save() }
    } label: {
      Text(editor.isSaving ? "正在保存…" : "保存配置").frame(minWidth: 74)
    }
    .buttonStyle(DevPilotButtonStyle(prominent: true))
    .disabled(
      !editor.hasChanges || editor.hasPortsError || editor.hasConflict || catalog.isReadOnly
        || editor.isSaving
    )
    .accessibilityIdentifier("devpilot.services.save")
  }

  private func presentationSettings(_ serviceID: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("显示与启动").font(.system(size: 15, weight: .semibold))
        Spacer()
        if !catalog.uiPreferences.isReadOnly {
          Text("更改即时保存").font(.system(size: 12)).foregroundStyle(palette.muted)
        }
      }
      VStack(alignment: .leading, spacing: 0) {
        presentationToggle(
          "在菜单栏中显示", icon: "menubar.rectangle",
          isOn: preferenceBinding(\.visible, serviceID: serviceID))
        Divider().padding(.horizontal, 14)
        presentationToggle(
          "收藏服务", icon: "star", isOn: preferenceBinding(\.favorite, serviceID: serviceID))
        Divider().padding(.horizontal, 14)
        presentationToggle(
          "随 DevPilot 自动启动", icon: "power",
          isOn: preferenceBinding(\.autoStart, serviceID: serviceID),
          description: "下次打开 DevPilot 时执行一次，仅用于已启用、已信任的服务。",
          identifier: "devpilot.services.autoStart")
        Divider().padding(.horizontal, 14)
        Stepper(
          value: preferenceBinding(\.sortIndex, serviceID: serviceID), in: -1_000_000...1_000_000
        ) {
          Label(
            "排序：\(catalog.preference(for: serviceID).sortIndex)", systemImage: "arrow.up.arrow.down"
          )
          .font(.system(size: 13)).foregroundStyle(palette.sub)
        }
        .padding(.horizontal, 18).frame(minHeight: 45)
        if let error = catalog.uiPreferences.error {
          Text(error.message).font(.caption).foregroundStyle(palette.warning)
            .padding(.horizontal, 18).padding(.bottom, 12)
        }
      }
      .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
      .overlay {
        RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator).allowsHitTesting(false)
      }
    }
    .disabled(catalog.uiPreferences.isReadOnly)
  }

  private func presentationToggle(
    _ title: String, icon: String, isOn: Binding<Bool>, description: String? = nil,
    identifier: String = ""
  ) -> some View {
    Toggle(isOn: isOn) {
      HStack(spacing: 10) {
        Image(systemName: icon).font(.system(size: 14)).foregroundStyle(palette.muted)
          .frame(width: 21).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 13.5)).foregroundStyle(palette.sub)
          if let description {
            Text(description).font(.system(size: 12)).foregroundStyle(palette.muted)
              .accessibilityHidden(true)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .toggleStyle(.switch).tint(palette.primary)
    .accessibilityHint(description ?? "")
    .accessibilityIdentifier(identifier)
    .padding(.horizontal, 18).frame(minHeight: description == nil ? 45 : 59)
  }

  private func preferenceBinding<Value>(
    _ keyPath: WritableKeyPath<ServiceCatalogPreferences, Value>, serviceID: String
  ) -> Binding<Value> {
    Binding(
      get: { catalog.preference(for: serviceID)[keyPath: keyPath] },
      set: { value in editor.setPreference { $0[keyPath: keyPath] = value } })
  }

  private func fieldSection<Content: View>(
    _ title: String, @ViewBuilder content: @escaping () -> Content
  )
    -> some View
  {
    DevPilotSection(title: title, content: content)
  }

  private func commandSummary(_ draft: ServiceEditorDraft) -> String {
    guard case .text(let executable) = draft.value(for: .executable),
      case .stringList(let arguments) = draft.value(for: .arguments),
      case .keyValueList(let environment) = draft.value(for: .environment)
    else { return "尚未配置" }
    return
      "\(URL(fileURLWithPath: executable).lastPathComponent)  [\(arguments.count) 个参数]  [\(environment.count) 个环境变量]"
  }

  private func statusText(_ id: String) -> String {
    catalog.observations[id]?.statusTitle ?? "未检查"
  }

}

struct ManagedServiceStopPresentation: ViewModifier {
  @ObservedObject var catalog: ServiceCatalogModel
  let owner: UUID
  var isEnabled = true

  private var proposal: CatalogStopProposal? {
    guard isEnabled, catalog.stopConfirmationOwner == owner else { return nil }
    return catalog.pendingStop
  }

  func body(content: Content) -> some View {
    content
      .disabled(proposal != nil)
      .allowsHitTesting(proposal == nil)
      .accessibilityHidden(proposal != nil)
      .overlay {
        if let proposal {
          let service = catalog.services.first { $0.id == proposal.serviceID }
          ServiceStopConfirmationOverlay(
            name: service?.name ?? "服务", message: proposal.message,
            onCancel: { catalog.cancelStop(owner: owner) },
            onConfirm: { catalog.confirmStop(owner: owner, proposalID: proposal.id) },
            service: service, management: true)
        }
      }
  }
}

private struct ServiceDescriptorField: View {
  @Environment(\.devPilotPalette) private var palette
  let field: ServiceFieldDescriptor
  let symbol: String?
  let value: ServiceFieldValue?
  let portsText: String
  let hasPortsError: Bool
  let update: (ServiceFieldValue) -> Void
  let updatePorts: (String) -> Void
  @State private var revealed = false

  var body: some View {
    if field.sensitivity == .sensitive || field.control == .stringList
      || field.control == .keyValueList
    {
      VStack(alignment: .leading, spacing: 6) {
        fieldLabel
        identifiedControl
      }
    } else {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .center, spacing: 12) {
          rowLabel
          Spacer(minLength: 4)
          identifiedControl.frame(maxWidth: 425, alignment: .trailing)
        }
        VStack(alignment: .leading, spacing: 6) {
          rowLabel
          identifiedControl
        }
      }
      .frame(minHeight: 34)
    }
  }

  private var rowLabel: some View {
    HStack(spacing: 9) {
      if let symbol {
        Image(systemName: symbol).font(.system(size: 14))
          .foregroundStyle(palette.muted).frame(width: 22).accessibilityHidden(true)
      }
      fieldLabel
    }
  }

  private var fieldLabel: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text(field.label).font(.system(size: 13, weight: symbol == nil ? .medium : .regular))
        if field.readOnly {
          Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(palette.muted)
        }
        if field.sensitivity == .sensitive {
          Spacer()
          Button {
            revealed.toggle()
          } label: {
            Label(revealed ? "隐藏" : "显示", systemImage: revealed ? "eye.slash" : "eye")
          }
          .buttonStyle(.plain).font(.caption).foregroundStyle(palette.sub)
          .accessibilityLabel("\(revealed ? "隐藏" : "显示")\(field.label)")
        }
      }
      if let help = field.help {
        Text(help).font(.system(size: 11)).foregroundStyle(palette.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var identifiedControl: some View {
    VStack(alignment: .trailing, spacing: 4) {
      control
    }
    .disabled(field.readOnly)
    .accessibilityIdentifier("devpilot.services.field.\(field.id.rawValue)")
    .accessibilityLabel(field.label)
  }

  @ViewBuilder private var control: some View {
    switch field.control {
    case .text, .path, .loopbackURL:
      if field.readOnly {
        Text(textValue).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
      } else {
        TextField(field.label, text: Binding(get: { textValue }, set: { update(.text($0)) }))
          .textFieldStyle(.roundedBorder)
          .modifier(ServiceEditorTextFieldStyle(isPrimaryRow: symbol != nil))
      }
    case .toggle:
      Toggle(field.label, isOn: Binding(get: { boolValue }, set: { update(.boolean($0)) }))
        .labelsHidden().toggleStyle(.switch).tint(palette.primary).accessibilityLabel(field.label)
    case .integer(let range):
      Stepper(value: Binding(get: { integerValue }, set: { update(.integer($0)) }), in: range) {
        Text("\(integerValue)").monospacedDigit()
      }
    case .ports:
      TextField(
        "例如 3000, 8080", text: Binding(get: { portsText }, set: { value in updatePorts(value) })
      )
      .textFieldStyle(.roundedBorder)
      .modifier(ServiceEditorTextFieldStyle(isPrimaryRow: symbol != nil))
      if hasPortsError { Text("使用不重复的 1–65535 端口，以逗号分隔。").font(.caption).foregroundStyle(.orange) }
    case .stringList:
      VStack(spacing: 5) {
        ForEach(Array(strings.indices), id: \.self) { index in
          HStack(spacing: 5) {
            Text("\(index + 1)").font(.system(size: 10, design: .monospaced))
              .foregroundStyle(.secondary).frame(width: 18)
            stringInput(
              Binding(
                get: { strings.indices.contains(index) ? strings[index] : "" },
                set: {
                  var updated = strings
                  guard updated.indices.contains(index) else { return }
                  updated[index] = $0
                  update(.stringList(updated))
                }), label: "\(field.label) \(index + 1)")
            removeButton("移除\(field.label) \(index + 1)") {
              var updated = strings
              guard updated.indices.contains(index) else { return }
              updated.remove(at: index)
              update(.stringList(updated))
            }
          }
        }
        Button {
          update(.stringList(strings + [""]))
        } label: {
          Label("添加一项", systemImage: "plus")
        }
        .controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
      }
    case .keyValueList:
      VStack(spacing: 5) {
        ForEach(Array(pairs.indices), id: \.self) { index in
          HStack(spacing: 5) {
            TextField("变量名", text: pairBinding(index: index, key: true))
              .textFieldStyle(.roundedBorder).frame(maxWidth: .infinity)
              .accessibilityLabel("环境变量名 \(index + 1)")
            stringInput(pairBinding(index: index, key: false), label: "环境变量值 \(index + 1)")
            removeButton("移除环境变量 \(index + 1)") {
              var updated = pairs
              guard updated.indices.contains(index) else { return }
              updated.remove(at: index)
              update(.keyValueList(updated))
            }
          }
        }
        Button {
          update(.keyValueList(pairs + [.init(key: "", value: "")]))
        } label: {
          Label("添加变量", systemImage: "plus")
        }
        .controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  @ViewBuilder private func stringInput(_ binding: Binding<String>, label: String) -> some View {
    if field.sensitivity == .sensitive && !revealed {
      SecureField(label, text: binding).textFieldStyle(.roundedBorder).accessibilityLabel(label)
    } else {
      TextField(label, text: binding).textFieldStyle(.roundedBorder).accessibilityLabel(label)
    }
  }

  private func removeButton(_ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: "minus.circle").foregroundStyle(.secondary) }
      .buttonStyle(.plain).accessibilityLabel(label)
  }

  private func pairBinding(index: Int, key: Bool) -> Binding<String> {
    Binding(
      get: {
        guard pairs.indices.contains(index) else { return "" }
        return key ? pairs[index].key : pairs[index].value
      },
      set: {
        var updated = pairs
        guard updated.indices.contains(index) else { return }
        if key { updated[index].key = $0 } else { updated[index].value = $0 }
        update(.keyValueList(updated))
      })
  }

  private var textValue: String { if case .text(let text) = value { text } else { "" } }
  private var boolValue: Bool { if case .boolean(let flag) = value { flag } else { false } }
  private var integerValue: Int { if case .integer(let number) = value { number } else { 0 } }
  private var strings: [String] { if case .stringList(let values) = value { values } else { [] } }
  private var pairs: [ServiceKeyValueDraft] {
    if case .keyValueList(let values) = value { values } else { [] }
  }
}

private struct ServiceEditorTextFieldStyle: ViewModifier {
  let isPrimaryRow: Bool

  func body(content: Content) -> some View {
    if isPrimaryRow {
      content.font(.system(size: 13, design: .monospaced)).controlSize(.large)
    } else {
      content
    }
  }
}
