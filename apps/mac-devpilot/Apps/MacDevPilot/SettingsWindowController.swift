import AppKit
import Combine
import DevPilotCore
import ServiceManagement
import SwiftUI

@MainActor
final class SystemLoginItemController: LoginItemControlling {
  private let service = SMAppService.mainApp

  var status: LoginItemStatus {
    switch service.status {
    case .notRegistered: .notRegistered
    case .enabled: .enabled
    case .requiresApproval: .requiresApproval
    case .notFound: .notFound
    @unknown default: .notFound
    }
  }

  func setEnabled(_ enabled: Bool) async throws {
    if enabled {
      guard status != .enabled else { return }
      do {
        try service.register()
      } catch {
        guard status != .enabled else { return }
        throw error
      }
    } else {
      guard status != .notRegistered else { return }
      do {
        try await service.unregister()
      } catch {
        guard status != .notRegistered else { return }
        throw error
      }
    }
  }

  func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// One retained native window, shared by the gear and Command-comma.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
  let navigation = SettingsNavigation()
  let servicesEditor: ServicesSettingsEditor?
  private let preferences: MaintenancePreferencesStore
  private let login: LoginItemModel
  private let portsPreferences: PortsPreferencesStore
  private let catalog: ServiceCatalogModel?
  private let smartBreak: SmartBreakController?
  private let clipboard: ClipboardController?
  private let confirmationStore: ConfirmationArbiterStore?
  private let portsDraft: PortsSettingsDraft
  private let petSettingsBuilder: (() -> AnyView)?
  private let fileSearchSettingsBuilder: (() -> AnyView)?
  private let workflowSettingsBuilder: (() -> AnyView)?
  private let gatewaySettingsBuilder: (() -> AnyView)?
  var hasRecoveryConfirmation: Bool { portsDraft.recoveryConfirmation != nil }
  var recoveryConfirmationPresented: AnyPublisher<Bool, Never> {
    portsDraft.$recoveryConfirmation.map { $0 != nil }.eraseToAnyPublisher()
  }

  init(
    preferences: MaintenancePreferencesStore, login: LoginItemModel,
    portsPreferences: PortsPreferencesStore = PortsPreferencesStore(),
    catalog: ServiceCatalogModel? = nil, smartBreak: SmartBreakController? = nil,
    clipboard: ClipboardController? = nil, confirmationStore: ConfirmationArbiterStore? = nil,
    petSettingsBuilder: (() -> AnyView)? = nil,
    fileSearchSettingsBuilder: (() -> AnyView)? = nil,
    workflowSettingsBuilder: (() -> AnyView)? = nil,
    gatewaySettingsBuilder: (() -> AnyView)? = nil
  ) {
    self.preferences = preferences
    self.login = login
    self.portsPreferences = portsPreferences
    self.catalog = catalog
    self.servicesEditor = catalog.map(ServicesSettingsEditor.init)
    self.smartBreak = smartBreak
    self.clipboard = clipboard
    self.confirmationStore = confirmationStore
    self.petSettingsBuilder = petSettingsBuilder
    self.fileSearchSettingsBuilder = fileSearchSettingsBuilder
    self.workflowSettingsBuilder = workflowSettingsBuilder
    self.gatewaySettingsBuilder = gatewaySettingsBuilder
    portsDraft = PortsSettingsDraft(store: portsPreferences, confirmationStore: confirmationStore)
    super.init(window: nil)
  }

  required init?(coder: NSCoder) { return nil }

  func showService(_ serviceID: String) {
    servicesEditor?.reveal(serviceID)
    navigation.pane = .services
    showSettings()
  }

  func showClipboard() {
    navigation.pane = .clipboard
    showSettings()
  }

  /// Opens the desktop-pet pane. The pane is only reachable when the host injected a
  /// real pet settings builder.
  func showPet() {
    navigation.pane = .pet
    showSettings()
  }

  func showPane(_ pane: SettingsPane) {
    navigation.pane = pane
    showSettings()
  }

  func windowWillClose(_ notification: Notification) {
    portsDraft.cancelRecovery()
    catalog?.cancelStop(owner: navigation.stopOwner)
  }

  func showSettings() {
    login.refresh()
    portsPreferences.reload()
    if window == nil {
      let hasCommandPanes =
        fileSearchSettingsBuilder != nil || workflowSettingsBuilder != nil
        || gatewaySettingsBuilder != nil
      let settingsWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: hasCommandPanes ? 920 : 800, height: 680),
        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
      settingsWindow.title = "DevPilot 设置"
      settingsWindow.identifier = NSUserInterfaceItemIdentifier("devpilot.settingsWindow")
      settingsWindow.isReleasedWhenClosed = false
      settingsWindow.delegate = self
      settingsWindow.hidesOnDeactivate = false
      settingsWindow.contentView = NSHostingView(
        rootView: SettingsView(
          preferences: preferences, login: login, portsPreferences: portsPreferences,
          catalog: catalog, servicesEditor: servicesEditor, smartBreak: smartBreak,
          navigation: navigation, clipboard: clipboard, confirmationStore: confirmationStore,
          portsDraft: portsDraft, petSettingsBuilder: petSettingsBuilder,
          fileSearchSettingsBuilder: fileSearchSettingsBuilder,
          workflowSettingsBuilder: workflowSettingsBuilder,
          gatewaySettingsBuilder: gatewaySettingsBuilder))
      settingsWindow.center()
      window = settingsWindow
    }
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
    // Settings is an explicit user action. Cooperative activate() can leave an
    // accessory App's visible window behind the currently active application.
    NSApplication.shared.activate(ignoringOtherApps: true)
  }
}

enum SettingsPane: String, CaseIterable, Identifiable {
  case general = "通用"
  case services = "服务"
  case ports = "端口"
  case smartBreak = "智能休息"
  case clipboard = "剪贴板"
  case pet = "桌宠"
  case fileSearch = "文件"
  case workflow = "工作流"
  case gateway = "网关"
  var id: Self { self }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .services: "server.rack"
    case .ports: "network"
    case .smartBreak: "leaf"
    case .clipboard: "list.clipboard"
    case .pet: "pawprint"
    case .fileSearch: "doc.text.magnifyingglass"
    case .workflow: "flowchart"
    case .gateway: "sparkles"
    }
  }
}

@MainActor
final class SettingsNavigation: ObservableObject {
  @Published var pane: SettingsPane
  let stopOwner = UUID()

  init(pane: SettingsPane = .services) { self.pane = pane }
}

/// The same view is used by the retained native window and isolated preview harness.
struct SettingsView: View {
  @ObservedObject var login: LoginItemModel
  @ObservedObject var portsPreferences: PortsPreferencesStore
  let catalog: ServiceCatalogModel?
  let servicesEditor: ServicesSettingsEditor?
  let smartBreak: SmartBreakController?
  let clipboard: ClipboardController?
  let confirmationStore: ConfirmationArbiterStore?
  let petSettingsBuilder: (() -> AnyView)?
  let fileSearchSettingsBuilder: (() -> AnyView)?
  let workflowSettingsBuilder: (() -> AnyView)?
  let gatewaySettingsBuilder: (() -> AnyView)?
  @StateObject private var portsDraft: PortsSettingsDraft
  @StateObject private var navigation: SettingsNavigation
  @State private var isWindowVisible = false

  init(
    preferences: MaintenancePreferencesStore, login: LoginItemModel,
    portsPreferences: PortsPreferencesStore = PortsPreferencesStore(),
    catalog: ServiceCatalogModel? = nil, initialPane: SettingsPane = .services,
    servicesEditor: ServicesSettingsEditor? = nil, smartBreak: SmartBreakController? = nil,
    navigation: SettingsNavigation? = nil, clipboard: ClipboardController? = nil,
    confirmationStore: ConfirmationArbiterStore? = nil, portsDraft: PortsSettingsDraft? = nil,
    petSettingsBuilder: (() -> AnyView)? = nil,
    fileSearchSettingsBuilder: (() -> AnyView)? = nil,
    workflowSettingsBuilder: (() -> AnyView)? = nil,
    gatewaySettingsBuilder: (() -> AnyView)? = nil
  ) {
    self.login = login
    self.portsPreferences = portsPreferences
    self.catalog = catalog
    self.servicesEditor = servicesEditor ?? catalog.map(ServicesSettingsEditor.init)
    self.smartBreak = smartBreak
    self.clipboard = clipboard
    self.confirmationStore = confirmationStore
    self.petSettingsBuilder = petSettingsBuilder
    self.fileSearchSettingsBuilder = fileSearchSettingsBuilder
    self.workflowSettingsBuilder = workflowSettingsBuilder
    self.gatewaySettingsBuilder = gatewaySettingsBuilder
    _portsDraft = StateObject(
      wrappedValue: portsDraft
        ?? PortsSettingsDraft(
          store: portsPreferences, confirmationStore: confirmationStore))
    _navigation = StateObject(wrappedValue: navigation ?? SettingsNavigation(pane: initialPane))
  }

  private var visiblePanes: [SettingsPane] {
    SettingsPane.allCases.filter { pane in
      switch pane {
      case .pet: petSettingsBuilder != nil
      case .fileSearch: fileSearchSettingsBuilder != nil
      case .workflow: workflowSettingsBuilder != nil
      case .gateway: gatewaySettingsBuilder != nil
      default: true
      }
    }
  }

  private var usesSidebarNavigation: Bool { visiblePanes.count > 6 }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        ServiceIcon(symbol: "slider.horizontal.3", tint: .blue)
        VStack(alignment: .leading, spacing: 4) {
          Text("DevPilot 设置").font(.system(size: 18, weight: .semibold))
          Text("管理本机服务、菜单与个人工具。")
            .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        Spacer()
        if !usesSidebarNavigation {
          Picker("设置分类", selection: $navigation.pane) {
            ForEach(visiblePanes) { Text($0.rawValue).tag($0) }
          }
          .pickerStyle(.segmented)
          .frame(
            minWidth: 310,
            idealWidth: petSettingsBuilder == nil ? 365 : 420,
            maxWidth: petSettingsBuilder == nil ? 400 : 460
          )
          .accessibilityIdentifier("devpilot.settings.pane")
        }
      }
      HStack(alignment: .top, spacing: 16) {
        if usesSidebarNavigation {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(visiblePanes) { pane in
              let isSelected = navigation.pane == pane
              Button {
                navigation.pane = pane
              } label: {
                HStack(spacing: 8) {
                  Image(systemName: pane.symbol)
                    .frame(width: 16)
                  Text(pane.rawValue)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
              }
              .buttonStyle(.plain)
            }
            Spacer()
          }
          .frame(width: 126)
          .accessibilityIdentifier("devpilot.settings.pane")
          Divider()
        }
        Group {
          if navigation.pane == .services {
            if let catalog {
              ServicesSettingsView(
                catalog: catalog, editor: servicesEditor, stopOwner: navigation.stopOwner,
                confirmationStore: confirmationStore)
            } else {
              VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up").font(.largeTitle)
                Text("服务配置暂不可用").font(.headline)
                Text("请重新打开设置以加载配置。")
                  .font(.caption).foregroundStyle(.secondary)
              }
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          } else {
            ScrollView {
              VStack(alignment: .leading, spacing: 20) {
                switch navigation.pane {
                case .general: generalSettings
                case .ports: PortsSettingsPane(store: portsPreferences, draft: portsDraft)
                case .smartBreak:
                  if let smartBreak {
                    SmartBreakSettingsView(
                      controller: smartBreak,
                      isVisible: isWindowVisible && navigation.pane == .smartBreak)
                  } else {
                    Text("智能休息暂不可用，请重新打开 DevPilot。")
                      .font(.caption).foregroundStyle(.secondary)
                  }
                case .clipboard:
                  if let clipboard {
                    ClipboardSettingsView(model: clipboard)
                  } else {
                    Text("剪贴板设置暂不可用。").font(.caption).foregroundStyle(.secondary)
                  }
                case .pet:
                  if let petSettingsBuilder {
                    petSettingsBuilder()
                  } else {
                    Text("桌宠设置暂不可用。").font(.caption).foregroundStyle(.secondary)
                  }
                case .fileSearch:
                  if let fileSearchSettingsBuilder {
                    fileSearchSettingsBuilder()
                  } else {
                    Text("文件搜索设置暂不可用。").font(.caption).foregroundStyle(.secondary)
                  }
                case .workflow:
                  if let workflowSettingsBuilder {
                    workflowSettingsBuilder()
                  } else {
                    Text("工作流设置暂不可用。").font(.caption).foregroundStyle(.secondary)
                  }
                case .gateway:
                  if let gatewaySettingsBuilder {
                    gatewaySettingsBuilder()
                  } else {
                    Text("网关设置暂不可用。").font(.caption).foregroundStyle(.secondary)
                  }
                case .services: EmptyView()
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.vertical, 2)
            }
          }
        }
      }
      Divider()
      HStack {
        Text(footerText)
        Spacer()
        Text("DevPilot")
      }
      .font(.system(size: 10)).foregroundStyle(.secondary)
    }
    .padding(24)
    .frame(width: usesSidebarNavigation ? 920 : 800, height: 680)
    .disabled(portsDraft.recoveryConfirmation != nil)
    .allowsHitTesting(portsDraft.recoveryConfirmation == nil)
    .accessibilityHidden(portsDraft.recoveryConfirmation != nil)
    .overlay {
      if portsDraft.recoveryConfirmation != nil {
        PortsRecoveryOverlay(draft: portsDraft)
      }
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .background {
      MenuWindowVisibility { isWindowVisible = $0 }.frame(width: 0, height: 0)
    }
    .onChange(of: navigation.pane) { _, _ in
      portsDraft.cancelRecovery()
      catalog?.cancelStop(owner: navigation.stopOwner)
    }
    .onDisappear {
      portsDraft.cancelRecovery()
      catalog?.cancelStop(owner: navigation.stopOwner)
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in login.refresh()
    }
    .accessibilityIdentifier("devpilot.settings")
  }

  private var generalSettings: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("登录启动", systemImage: "power")
        .font(.system(size: 12, weight: .semibold))
      Toggle(isOn: loginEnabled) {
        VStack(alignment: .leading, spacing: 3) {
          Text("登录后启动 DevPilot")
          Text(loginStatusText).font(.caption).foregroundStyle(.secondary)
        }
      }
      .toggleStyle(.switch)
      .disabled(login.isUpdating || login.status == .requiresApproval)
      .accessibilityIdentifier("devpilot.settings.launchAtLogin")
      if login.status == .requiresApproval {
        Button("取消登录启动") { Task { await login.setEnabled(false) } }
          .font(.caption).disabled(login.isUpdating)
          .accessibilityIdentifier("devpilot.settings.cancelPendingLogin")
      }
      if login.isUpdating {
        ProgressView().controlSize(.small).accessibilityLabel("正在更新登录项")
      }
      if let message = login.errorMessage {
        Text(message).font(.caption).foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.settings.loginError")
      }
      if login.status == .requiresApproval || login.status == .notFound || login.errorMessage != nil
      {
        Button("打开系统登录项设置") { login.openSystemSettings() }
          .font(.caption)
          .accessibilityIdentifier("devpilot.settings.systemLoginItems")
      }
      Divider()
      Text("每个服务的菜单显示、收藏与自动启动，请在「服务」中设置。")
        .font(.caption).foregroundStyle(.secondary)
      Button("管理服务") { navigation.pane = .services }
        .accessibilityIdentifier("devpilot.settings.manageServices")
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

  private var footerText: String {
    switch navigation.pane {
    case .general: "登录启动由 macOS 管理。"
    case .services: "服务配置需保存；显示偏好即时保存。自启在下次打开 App 时生效。"
    case .ports: "端口设置保存后立即影响下一次扫描和操作入口。"
    case .smartBreak: "设置即时保存，仅保存在本机。退出 DevPilot 后停止提醒。"
    case .clipboard: "剪贴板历史保存在当前 Mac。"
    case .pet: "桌宠偏好保存在本机；关闭后不留窗口、不留定时器。"
    case .fileSearch: "仅索引已授权目录的文件名与元数据，退出 DevPilot 后自动清除。"
    case .workflow: "确定性微工具零出网；工作流运行记录仅保留元数据。"
    case .gateway: "API Key 与有道密钥仅保存在系统 Keychain，禁止写入偏好文件。"
    }
  }

  private var loginEnabled: Binding<Bool> {
    Binding(
      get: { login.status == .enabled },
      set: { value in Task { await login.setEnabled(value) } })
  }

  private var loginStatusText: String {
    switch login.status {
    case .notRegistered: "当前未开启"
    case .enabled: "已开启，下次登录时启动"
    case .requiresApproval: "等待系统批准，请打开登录项设置"
    case .notFound: "系统未找到可注册的应用，请检查安装位置"
    }
  }
}

/// A draft never silently overwrites a favorite or preference changed elsewhere.
@MainActor
final class PortsSettingsDraft: ObservableObject {
  let store: PortsPreferencesStore
  @Published var values: PortsPreferences
  @Published var favoritePorts: String
  @Published var protectedPorts: String
  @Published private(set) var message: String?
  @Published private(set) var hasConflict = false
  @Published private(set) var recoveryConfirmation: PortsPreferencesResetConfirmation?
  private let confirmationStore: ConfirmationArbiterStore?
  private var baseline: PortsPreferences
  private var baselineRevision: String
  private var subscription: AnyCancellable?

  init(store: PortsPreferencesStore, confirmationStore: ConfirmationArbiterStore? = nil) {
    self.store = store
    self.confirmationStore = confirmationStore
    values = store.values
    baseline = store.values
    baselineRevision = store.revision
    favoritePorts = Self.format(store.values.favorites)
    protectedPorts = Self.format(store.values.protectedPorts)
    subscription = store.objectWillChange.sink { [weak self] in
      Task { @MainActor [weak self] in self?.synchronize() }
    }
  }

  var hasChanges: Bool {
    values != baseline || favoritePorts != Self.format(baseline.favorites)
      || protectedPorts != Self.format(baseline.protectedPorts)
  }

  func reload() {
    store.reload()
    adoptSavedValues()
    message = nil
  }

  private func synchronize() {
    guard store.revision != baselineRevision else { return }
    recoveryConfirmation = nil
    if hasChanges {
      hasConflict = true
      message = "端口设置已在其他位置修改。请重新载入后编辑，避免覆盖收藏或配置。"
    } else {
      adoptSavedValues()
    }
  }

  private func adoptSavedValues() {
    values = store.values
    baseline = store.values
    baselineRevision = store.revision
    favoritePorts = Self.format(values.favorites)
    protectedPorts = Self.format(values.protectedPorts)
    hasConflict = false
  }

  func save() {
    store.reload()
    guard baselineRevision == store.revision else {
      hasConflict = true
      message = "设置已变化，未覆盖原值。请重新载入后再保存。"
      return
    }
    do {
      var updated = values
      updated.favorites = try Self.parsePorts(favoritePorts)
      updated.protectedPorts = try Self.parsePorts(protectedPorts)
      // Force termination remains unavailable regardless of an imported preference.
      updated.allowForceKill = false
      try store.save(updated)
      adoptSavedValues()
      message = "已保存。下次扫描和操作将使用新设置。"
    } catch let error as PortsPreferencesError { message = error.message } catch {
      message = "端口列表无效。请使用 1–65535，以逗号分隔，最多 128 项。"
    }
  }

  func prepareRecovery() {
    guard recoveryConfirmation == nil, confirmationStore.map({ $0.activeProposal == nil }) ?? true
    else { return }
    let confirmation = store.prepareReset()
    if let confirmationStore {
      do {
        _ = try confirmationStore.present(
          owner: "settings", proposal: "恢复端口默认设置", at: Date(), id: confirmation.id)
      } catch {
        store.reload()
        return
      }
    }
    recoveryConfirmation = confirmation
  }
  func cancelRecovery() {
    guard let confirmation = recoveryConfirmation else { return }
    if let confirmationStore, confirmationStore.activeProposal?.id == confirmation.id,
      confirmationStore.activeProposal?.owner == "settings"
    {
      try? confirmationStore.cancel(proposalID: confirmation.id)
    }
    recoveryConfirmation = nil
  }
  func confirmRecovery() {
    guard let confirmation = recoveryConfirmation else { return }
    if let confirmationStore {
      guard confirmationStore.activeProposal?.id == confirmation.id,
        confirmationStore.activeProposal?.owner == "settings",
        (try? confirmationStore.approve(proposalID: confirmation.id, input: .button)) != nil
      else { return }
    }
    recoveryConfirmation = nil
    do {
      try store.resetToDefaults(confirming: confirmation)
      adoptSavedValues()
      message = "已恢复只读默认设置，原值已保留在恢复备份中。"
    } catch let error as PortsPreferencesError { message = error.message } catch {
      message = "恢复失败，原数据已保留。"
    }
  }

  private static func format(_ ports: [UInt16]) -> String {
    ports.map(String.init).joined(separator: ", ")
  }
  static func parsePorts(_ value: String) throws -> [UInt16] {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [] }
    guard trimmed.utf8.count <= 2048 else { throw PortsPreferencesError.invalidSettings }
    let components = trimmed.split(separator: ",", omittingEmptySubsequences: false)
    guard components.count <= 128 else { throw PortsPreferencesError.invalidSettings }
    var ports = Set<UInt16>()
    for component in components {
      let token = component.trimmingCharacters(in: .whitespaces)
      guard !token.isEmpty, token.utf8.allSatisfy({ (48...57).contains($0) }),
        let port = UInt16(token), port > 0, ports.insert(port).inserted
      else { throw PortsPreferencesError.invalidSettings }
    }
    return ports.sorted()
  }
}

private struct PortsSettingsPane: View {
  @ObservedObject var store: PortsPreferencesStore
  @ObservedObject var draft: PortsSettingsDraft

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let message = store.errorMessage {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.settings.ports.error")
      }
      controls.disabled(store.requiresRecovery)
      if let message = draft.message {
        Text(message).font(.caption).foregroundStyle(
          draft.hasConflict ? Color.orange : Color.secondary
        )
        .accessibilityIdentifier("devpilot.settings.ports.result")
      }
      HStack {
        Button("重新载入", action: draft.reload).accessibilityIdentifier(
          "devpilot.settings.ports.reload")
        Spacer()
        Button("保存端口设置", action: draft.save)
          .buttonStyle(.borderedProminent)
          .disabled(store.requiresRecovery || draft.hasConflict || !draft.hasChanges)
          .accessibilityIdentifier("devpilot.settings.savePorts")
      }.controlSize(.small)
      section("恢复设置", symbol: "arrow.counterclockwise") {
        if store.hasRecoveryBackup { Text("已保留原始配置备份。").font(.caption).foregroundStyle(.secondary) }
        Text("恢复将关闭普通进程结束，并保留当前端口配置原值。不会清理进程、服务或日志。")
          .font(.caption).foregroundStyle(.secondary)
        Button("恢复端口默认设置", action: draft.prepareRecovery)
          .accessibilityIdentifier("devpilot.settings.ports.recover")
      }
    }
  }

  private var controls: some View {
    Group {
      section("端口扫描", symbol: "dot.radiowaves.left.and.right") {
        Toggle("开启端口页", isOn: $draft.values.enabled).accessibilityIdentifier(
          "devpilot.settings.ports.enabled")
        Toggle("打开时刷新", isOn: $draft.values.refreshOnOpen).accessibilityIdentifier(
          "devpilot.settings.ports.refreshOnOpen")
        Stepper(
          "可见时每 \(String(draft.values.refreshIntervalSeconds)) 秒刷新",
          value: $draft.values.refreshIntervalSeconds, in: 5...60
        )
        .accessibilityIdentifier("devpilot.settings.ports.refreshInterval")
        Stepper(
          "扫描超时：\(String(draft.values.scanTimeoutSeconds)) 秒",
          value: $draft.values.scanTimeoutSeconds,
          in: 1...10
        )
        .accessibilityIdentifier("devpilot.settings.ports.timeout")
        Text("只扫描当前权限可见的 TCP LISTEN。关闭菜单或切换到服务页后停止定时刷新。")
          .font(.caption).foregroundStyle(.secondary)
      }
      section("展示与排序", symbol: "line.3.horizontal.decrease.circle") {
        Toggle("显示系统进程", isOn: $draft.values.showSystemProcesses)
        Toggle("显示 IPv6", isOn: $draft.values.showIPv6)
        Toggle("显示回环地址", isOn: $draft.values.showLoopback)
        Toggle("关联服务优先", isOn: $draft.values.showAssociatedFirst)
        Picker("默认筛选", selection: $draft.values.defaultFilter) {
          Text("全部").tag(PortListFilter.all)
          Text("我的进程").tag(PortListFilter.currentUser)
          Text("关联服务").tag(PortListFilter.associated)
          Text("收藏").tag(PortListFilter.favorites)
        }.accessibilityIdentifier("devpilot.settings.ports.defaultFilter")
        TextField("收藏端口，如 3000, 8080", text: $draft.favoritePorts)
          .textFieldStyle(.roundedBorder).accessibilityLabel("收藏端口")
          .accessibilityIdentifier("devpilot.settings.ports.favorites")
        Text("以逗号分隔，最多 128 项。未监听收藏仍显示；收藏不代表服务归属。")
          .font(.caption).foregroundStyle(.secondary)
      }
      section("操作权限", symbol: "hand.raised") {
        Toggle("允许逐次确认结束普通进程", isOn: $draft.values.enableTermination)
          .accessibilityIdentifier("devpilot.settings.ports.termination")
        TextField("保护端口，如 5432, 6379", text: $draft.protectedPorts)
          .textFieldStyle(.roundedBorder).accessibilityLabel("保护端口")
          .accessibilityIdentifier("devpilot.settings.ports.protectedPorts")
        Text("默认只读。开启后仍需逐个确认；受保护进程、其他用户及身份不明对象不能结束。现有服务卡片启停独立。")
          .font(.caption).foregroundStyle(.secondary)
        Text("强制结束暂不可用：尚未具备已验证的身份绑定能力。")
          .font(.caption).foregroundStyle(.orange)
      }
      section("本地操作记录", symbol: "list.bullet.rectangle") {
        Stepper(
          "保留 \(String(draft.values.auditRetentionDays)) 天",
          value: $draft.values.auditRetentionDays,
          in: 1...30
        )
        .accessibilityIdentifier("devpilot.settings.ports.auditDays")
        Stepper(
          "容量上限：\(String(draft.values.auditMaximumBytes / 1_048_576)) MiB", value: auditMiB,
          in: 1...16
        )
        .accessibilityIdentifier("devpilot.settings.ports.auditCapacity")
        Text("只保留操作、身份摘要和结果；不记录原始命令参数或环境。只清理 DevPilot 自有记录文件。")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var auditMiB: Binding<Int> {
    Binding(
      get: { draft.values.auditMaximumBytes / 1_048_576 },
      set: { draft.values.auditMaximumBytes = $0 * 1_048_576 })
  }

  private func section<Content: View>(
    _ title: String, symbol: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold))
      content()
    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }
}

private struct PortsRecoveryOverlay: View {
  @ObservedObject var draft: PortsSettingsDraft

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("恢复端口默认设置？").font(.headline)
      Text("普通进程结束将关闭；当前原值会完整保留在备份中。若无法保存备份，本次恢复不会覆盖数据。")
        .font(.caption).fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        ConfirmationButton(
          title: "取消", identifier: "devpilot.settings.ports.recover.cancel",
          keyEquivalent: "\u{1b}", focusesOnAppear: true, action: draft.cancelRecovery)
        ConfirmationButton(
          title: "恢复默认设置", identifier: "devpilot.settings.ports.recover.confirm",
          keyEquivalent: "", action: draft.confirmRecovery)
      }
    }
    .padding(20).frame(maxWidth: 440)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      Rectangle().fill(.black.opacity(0.2)).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)).accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    .accessibilityIdentifier("devpilot.settings.ports.recoveryConfirmation")
  }
}
