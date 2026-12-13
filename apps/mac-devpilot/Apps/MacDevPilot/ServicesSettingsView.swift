import AppKit
import Combine
import DevPilotCore
import SwiftUI
import UniformTypeIdentifiers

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
    if selectedID == nil || selectedID.flatMap({ entries[$0] }) == nil {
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
  @ObservedObject var catalog: ServiceCatalogModel
  @StateObject private var editor: ServicesSettingsEditor
  let stopOwner: UUID
  let confirmationStore: ConfirmationArbiterStore?
  @State private var showingDelete = false
  @State private var showingDiscard = false
  @State private var showingTrust = false
  @State private var trustTarget: (serviceID: String, revision: String)?

  init(
    catalog: ServiceCatalogModel, editor: ServicesSettingsEditor? = nil, stopOwner: UUID = UUID(),
    confirmationStore: ConfirmationArbiterStore? = nil
  ) {
    self.catalog = catalog
    self.stopOwner = stopOwner
    self.confirmationStore = confirmationStore
    _editor = StateObject(wrappedValue: editor ?? ServicesSettingsEditor(catalog: catalog))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let message = catalog.errorMessage {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.services.configurationError")
      }
      HStack(alignment: .top, spacing: 0) {
        sidebar.frame(width: 212)
        Divider().padding(.horizontal, 16)
        detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      if let message = editor.message {
        Text(message).font(.caption).foregroundStyle(.secondary)
          .accessibilityIdentifier("devpilot.services.feedback")
      }
    }
    .disabled(ownsStopConfirmation || hasOtherConfirmation)
    .allowsHitTesting(!ownsStopConfirmation && !hasOtherConfirmation)
    .accessibilityHidden(ownsStopConfirmation || hasOtherConfirmation)
    .overlay {
      if ownsStopConfirmation, let proposal = catalog.pendingStop {
        ServiceStopConfirmationOverlay(
          name: catalog.services.first(where: { $0.id == proposal.serviceID })?.name ?? "服务",
          message: proposal.message,
          onCancel: { catalog.cancelStop(owner: stopOwner) },
          onConfirm: { catalog.confirmStop(owner: stopOwner, proposalID: proposal.id) })
      }
    }
    .onChange(of: editor.selectedID) { _, _ in catalog.cancelStop(owner: stopOwner) }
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
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("服务").font(.headline)
        Text("\(catalog.services.count)").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Menu {
          ForEach(ServiceSettingsRecipe.allCases) { recipe in
            Button(recipe.rawValue) { editor.add(recipe) }
          }
        } label: {
          Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .disabled(catalog.isReadOnly || editor.isSaving)
        .accessibilityLabel("添加服务")
        .accessibilityIdentifier("devpilot.services.add")
      }
      TextField("搜索名称或 ID", text: $editor.search)
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("devpilot.services.search")
      Picker("筛选服务", selection: $editor.filter) {
        ForEach(ServiceSettingsFilter.allCases) { Text($0.rawValue).tag($0) }
      }
      .labelsHidden().accessibilityIdentifier("devpilot.services.filter")
      ScrollView {
        LazyVStack(spacing: 4) {
          ForEach(editor.drafts, id: \.id) { draft in serviceRow(draft) }
          ForEach(catalog.unsupportedServices) { service in
            VStack(alignment: .leading, spacing: 4) {
              Label(service.name, systemImage: "questionmark.square.dashed")
              Text("\(service.kind) · 不支持，仅供查看")
                .font(.caption).foregroundStyle(.secondary)
              Text(service.id).font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
          }
          if editor.drafts.isEmpty && catalog.unsupportedServices.isEmpty {
            Text(editor.search.isEmpty ? "添加服务以开始配置" : "没有匹配的服务")
              .font(.caption).foregroundStyle(.secondary).padding(.vertical, 24)
          }
        }
      }
      Divider()
      HStack {
        Menu("配置文件") {
          Button("导入 YAML…") { Task { await editor.importFile() } }
            .disabled(catalog.isReadOnly)
          Button("导出脱敏模板 YAML…") { Task { await editor.exportFile() } }
            .disabled(catalog.configuration == nil)
        }
        .accessibilityIdentifier("devpilot.services.fileMenu")
        Button {
          Task { await catalog.reload() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .help("重新读取配置，保留未保存草稿")
        .accessibilityLabel("重新读取配置")
        .accessibilityIdentifier("devpilot.services.reload")
      }
      .controlSize(.small).disabled(editor.isSaving)
    }
  }

  private func serviceRow(_ draft: ServiceEditorDraft) -> some View {
    Button {
      editor.select(draft.id)
    } label: {
      HStack(alignment: .top, spacing: 9) {
        Image(systemName: draft.descriptor.symbolName)
          .foregroundStyle(draft.enabled ? Color.accentColor : Color.secondary)
          .frame(width: 20).padding(.top, 2)
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(draft.name.isEmpty ? "未命名服务" : draft.name)
              .font(.system(size: 12, weight: .medium)).lineLimit(1)
            if catalog.preference(for: draft.id).favorite {
              Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.orange)
            }
          }
          Text("\(draft.descriptor.title) · \(draft.enabled ? statusText(draft.id) : "已禁用")")
            .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(10).frame(maxWidth: .infinity, alignment: .leading)
      .background(
        editor.selectedID == draft.id ? Color.accentColor.opacity(0.12) : Color.clear,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.services.row.\(draft.id)")
    .accessibilityAddTraits(editor.selectedID == draft.id ? [.isSelected] : [])
  }

  @ViewBuilder private var detail: some View {
    if let draft = editor.selectedDraft {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top) {
          VStack(alignment: .leading, spacing: 4) {
            Text(draft.name.isEmpty ? "新服务" : draft.name).font(.system(size: 18, weight: .semibold))
            Text(
              "\(draft.descriptor.title) · \(editor.isNew ? "未保存" : catalog.trustedServiceIDs.contains(draft.id) ? "已信任" : "待信任")"
            )
            .font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          Menu {
            Button("复制服务") { editor.duplicate() }
            Button("从配置移除…", role: .destructive) { showingDelete = true }
          } label: {
            Image(systemName: "ellipsis.circle")
          }
          .menuStyle(.borderlessButton).fixedSize()
          .disabled(catalog.isReadOnly || editor.isSaving)
          .accessibilityLabel("服务操作")
        }
        lifecycleControls(draft)
        if editor.hasConflict {
          Label("配置已更新。草稿已保留；重新读取已保存值后再修改。", systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.orange)
            .accessibilityIdentifier("devpilot.services.conflict")
        }
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            ForEach(ServiceFieldGroup.allCases, id: \.self) { group in
              let fields = draft.descriptor.fields.filter { $0.group == group }
              if !fields.isEmpty {
                fieldSection(group.rawValue) {
                  ForEach(fields) { field in
                    ServiceDescriptorField(
                      field: field, value: draft.value(for: field.id),
                      portsText: editor.portsText, hasPortsError: editor.hasPortsError,
                      update: { editor.update($0, for: field.id) }, updatePorts: editor.updatePorts
                    )
                    .id("\(draft.id).\(field.id.rawValue)")
                  }
                }
              }
              if group == .identity && !editor.isNew { presentationSettings(draft.id) }
            }
            if draft.kind == .tmuxProcess {
              fieldSection("启动预览") {
                Text(commandSummary(draft))
                  .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                Text("参数与环境变量值默认遮罩；展开对应字段可逐项检查。")
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
          }
          .padding(.trailing, 4).padding(.bottom, 6)
          .disabled(catalog.isReadOnly || editor.isSaving)
        }
        Divider()
        HStack {
          Button(editor.hasConflict ? "读取已保存值…" : "放弃修改…") { showingDiscard = true }
            .disabled(!editor.hasChanges || editor.isSaving)
            .accessibilityIdentifier("devpilot.services.discard")
          Spacer()
          if !editor.isNew && !catalog.trustedServiceIDs.contains(draft.id) {
            Button("信任配置…") {
              trustTarget = (draft.id, catalog.revision)
              showingTrust = true
            }
            .disabled(
              !draft.enabled || editor.hasChanges || catalog.isReadOnly || editor.isSaving
            )
            .help("启用并保存服务后，可信任当前配置。")
            .accessibilityIdentifier("devpilot.services.trust")
          }
          Button(editor.isSaving ? "正在保存…" : "保存配置") { Task { await editor.save() } }
            .buttonStyle(.borderedProminent)
            .disabled(
              !editor.hasChanges || editor.hasPortsError || editor.hasConflict || catalog.isReadOnly
                || editor.isSaving
            )
            .accessibilityIdentifier("devpilot.services.save")
        }
        .controlSize(.small)
      }
    } else {
      VStack(spacing: 10) {
        Image(systemName: "square.stack.3d.up").font(.system(size: 28)).foregroundStyle(.secondary)
        Text(catalog.isLoading ? "正在读取服务配置…" : "选择或添加一个服务")
          .font(.headline)
        Text("每个服务独立配置启动方式、健康检查和菜单显示。")
          .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func presentationSettings(_ serviceID: String) -> some View {
    fieldSection("显示与自动启动") {
      Toggle("在菜单中显示", isOn: preferenceBinding(\.visible, serviceID: serviceID))
      Toggle("收藏服务", isOn: preferenceBinding(\.favorite, serviceID: serviceID))
      Toggle("随 DevPilot 自动启动", isOn: preferenceBinding(\.autoStart, serviceID: serviceID))
        .accessibilityIdentifier("devpilot.services.autoStart")
      Stepper(
        value: preferenceBinding(\.sortIndex, serviceID: serviceID), in: -1_000_000...1_000_000
      ) {
        Text("排序：\(catalog.preference(for: serviceID).sortIndex)").font(.caption)
      }
      Text("自动启动在下次打开 App 时执行一次，且仅用于已启用、已信任的服务。")
        .font(.caption).foregroundStyle(.secondary)
      if let error = catalog.uiPreferences.error {
        Text(error.message).font(.caption).foregroundStyle(.orange)
      }
    }
    .toggleStyle(.switch)
    .disabled(catalog.uiPreferences.isReadOnly)
  }

  private func preferenceBinding<Value>(
    _ keyPath: WritableKeyPath<ServiceCatalogPreferences, Value>, serviceID: String
  ) -> Binding<Value> {
    Binding(
      get: { catalog.preference(for: serviceID)[keyPath: keyPath] },
      set: { value in editor.setPreference { $0[keyPath: keyPath] = value } })
  }

  private func fieldSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.system(size: 12, weight: .semibold))
      content()
    }
    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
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

  private func lifecycleControls(_ draft: ServiceEditorDraft) -> some View {
    let observation = catalog.observations[draft.id]
    let busy = catalog.busyServiceIDs.contains(draft.id)
    let trusted = catalog.trustedServiceIDs.contains(draft.id)
    return VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 10) {
        StatusDot(color: observation?.status == .running ? .green : .secondary)
        Text(busy ? "操作中…" : draft.enabled ? statusText(draft.id) : "已禁用")
          .font(.system(size: 12, weight: .medium))
          .accessibilityIdentifier("devpilot.services.lifecycle.status")
        Spacer()
        if busy { ProgressView().controlSize(.small) }
        Button("刷新状态") { catalog.refresh(serviceID: draft.id) }
          .disabled(editor.isNew || catalog.isReadOnly || !draft.enabled || busy || editor.isSaving)
          .accessibilityIdentifier("devpilot.services.lifecycle.refresh")
        if observation?.canStop == true {
          Button("停止…") { editor.prepareStop(owner: stopOwner) }
            .disabled(!editor.canStop)
            .accessibilityIdentifier("devpilot.services.lifecycle.stop")
        } else {
          Button("启动") { editor.start() }
            .buttonStyle(.borderedProminent)
            .disabled(!editor.canStart)
            .accessibilityIdentifier("devpilot.services.lifecycle.start")
        }
      }
      .controlSize(.small)
      if editor.hasChanges {
        Text("先保存当前修改，再使用已保存配置启停服务。")
          .font(.caption).foregroundStyle(.secondary)
      } else if !trusted && !editor.isNew {
        Text("首次启动：检查下方配置，点击“信任配置…”，再点击“启动”。")
          .font(.caption).foregroundStyle(.secondary)
      } else if observation == nil && !editor.isNew {
        Text("点击“刷新状态”检查服务后即可启停。")
          .font(.caption).foregroundStyle(.secondary)
      }
      if let message = catalog.operationMessages[draft.id], !message.isEmpty {
        Text("上次操作：\(message)").font(.caption).foregroundStyle(.secondary)
          .accessibilityIdentifier("devpilot.services.lifecycle.message")
      }
      if let message = observation?.detailMessage, !message.isEmpty,
        message != catalog.operationMessages[draft.id]
      {
        Text(message).font(.caption).foregroundStyle(.secondary)
          .accessibilityIdentifier("devpilot.services.lifecycle.observation")
      }
    }
    .padding(12)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

}

private struct ServiceDescriptorField: View {
  let field: ServiceFieldDescriptor
  let value: ServiceFieldValue?
  let portsText: String
  let hasPortsError: Bool
  let update: (ServiceFieldValue) -> Void
  let updatePorts: (String) -> Void
  @State private var revealed = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(field.label).font(.system(size: 11, weight: .medium))
        if field.readOnly {
          Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.secondary)
        }
        Spacer()
        if field.sensitivity == .sensitive {
          Button {
            revealed.toggle()
          } label: {
            Label(revealed ? "隐藏" : "显示", systemImage: revealed ? "eye.slash" : "eye")
          }
          .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
          .accessibilityLabel("\(revealed ? "隐藏" : "显示")\(field.label)")
        }
      }
      control.disabled(field.readOnly)
        .accessibilityIdentifier("devpilot.services.field.\(field.id.rawValue)")
        .accessibilityLabel(field.label)
      if let help = field.help { Text(help).font(.system(size: 10)).foregroundStyle(.secondary) }
    }
  }

  @ViewBuilder private var control: some View {
    switch field.control {
    case .text, .path, .loopbackURL:
      if field.readOnly {
        Text(textValue).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
      } else {
        TextField(field.label, text: Binding(get: { textValue }, set: { update(.text($0)) }))
          .textFieldStyle(.roundedBorder)
      }
    case .toggle:
      Toggle(field.label, isOn: Binding(get: { boolValue }, set: { update(.boolean($0)) }))
        .labelsHidden().toggleStyle(.switch).accessibilityLabel(field.label)
    case .integer(let range):
      Stepper(value: Binding(get: { integerValue }, set: { update(.integer($0)) }), in: range) {
        Text("\(integerValue)").monospacedDigit()
      }
    case .ports:
      TextField(
        "例如 3000, 8080", text: Binding(get: { portsText }, set: { value in updatePorts(value) })
      )
      .textFieldStyle(.roundedBorder)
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
