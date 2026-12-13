import AppKit
import Combine
import DevPilotCore
import SwiftUI

/// Display state is never action authority. Controllers own fresh, one-use proofs.
@MainActor
final class PortsViewModel: ObservableObject {
  let services: LocalPortsServices
  let preferences: PortsPreferencesStore
  private let generalTerminator: (any PortTerminating)?
  private let serviceTerminator: (any PortTerminating)?
  private let configuration: @MainActor () -> DshLaunchConfiguration?
  private let pause: @Sendable (Duration) async throws -> Void
  private let confirmationStore: ConfirmationArbiterStore?

  @Published private(set) var settings: PortsPreferences
  @Published private(set) var policyIsValid: Bool
  @Published var snapshot: PortScanSnapshot?
  @Published var query = "" {
    didSet {
      if query != oldValue {
        cancelOccupantNavigation()
        if occupantPort.map(String.init) != query { occupantPort = nil }
      }
    }
  }
  @Published var filter: PortListFilter {
    didSet {
      if filter != oldValue {
        cancelOccupantNavigation()
        if filter != .all { occupantPort = nil }
      }
    }
  }
  @Published private(set) var occupantPort: UInt16?
  @Published private(set) var isVisible = false
  @Published private(set) var isRefreshing = false
  @Published private(set) var isPreparing = false
  @Published private(set) var isActing = false
  @Published private(set) var message: String?
  @Published private(set) var pendingConfirmation: PortActionConfirmation?
  @Published private(set) var actionMessage: String?
  @Published private(set) var selectedRow: PortRow?
  @Published private(set) var detailsResult: ProcessDetailsResult?
  @Published private(set) var isLoadingDetails = false
  @Published private(set) var detailsMessage: String?
  @Published private(set) var argumentsExpanded = false
  @Published private(set) var favoriteChanges: [PortFavoriteChange] = []

  private var associations: [Int32: PortServiceAssociation] = [:]
  private var favoritesTracker = PortFavoritesTracker()
  private var pendingHandler: (any PortTerminating)?
  private var subscriptions = Set<AnyCancellable>()
  private var pollingTask: Task<Void, Never>?
  private var refreshTask: Task<Void, Never>?
  private var detailsTask: Task<Void, Never>?
  private var preparationTask: Task<Void, Never>?
  private var releaseTask: Task<Void, Never>?
  private var confirmationExpiryTask: Task<Void, Never>?
  private var occupantNavigationTask: Task<Void, Never>?
  private var refreshID = UUID()
  private var preparationID = UUID()
  private var detailsID = UUID()
  private var occupantNavigationID = UUID()

  init(
    services: LocalPortsServices, preferences: PortsPreferencesStore,
    generalTerminator: (any PortTerminating)?, serviceTerminator: (any PortTerminating)?,
    configuration: @escaping @MainActor () -> DshLaunchConfiguration?,
    pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    confirmationStore: ConfirmationArbiterStore? = nil
  ) {
    self.services = services
    self.preferences = preferences
    self.generalTerminator = generalTerminator
    self.serviceTerminator = serviceTerminator
    self.configuration = configuration
    self.pause = pause
    self.confirmationStore = confirmationStore
    settings = preferences.values
    policyIsValid = !preferences.requiresRecovery
    filter = preferences.values.defaultFilter
    preferences.$values.sink { [weak self] values in self?.settingsChanged(values) }
      .store(in: &subscriptions)
    preferences.$error.sink { [weak self] error in
      self?.policyIsValid = error == nil
      if error != nil { self?.cancel() }
    }.store(in: &subscriptions)
  }

  deinit {
    pollingTask?.cancel()
    refreshTask?.cancel()
    detailsTask?.cancel()
    preparationTask?.cancel()
    confirmationExpiryTask?.cancel()
    occupantNavigationTask?.cancel()
  }

  var rows: [PortRow] {
    guard let snapshot, settings.enabled else { return [] }
    // An explicit conflict drill-down shows every visible occupant of this exact
    // port, including sockets hidden by the user's normal display preferences.
    if let occupantPort { return snapshot.rows.filter { $0.port == occupantPort } }
    return PortsFiltering.apply(
      to: snapshot.rows,
      options: PortsFilterOptions(
        query: query, filter: filter, currentUserID: getuid(),
        showSystemProcesses: settings.showSystemProcesses, showIPv6: settings.showIPv6,
        showLoopback: settings.showLoopback, favorites: Set(settings.favorites),
        associatedPIDs: Set(
          associations.compactMap { $0.value.kind == .externalDshVerified ? $0.key : nil }),
        showAssociatedFirst: settings.showAssociatedFirst))
  }

  var favorites: [PortFavoriteSummary] {
    PortFavorites.summaries(favorites: settings.favorites, snapshot: snapshot)
  }

  var inactiveFavorites: [PortFavoriteSummary] {
    guard settings.enabled, occupantPort == nil, filter == .all || filter == .favorites else {
      return []
    }
    return favorites.filter {
      $0.presence != .listening && (query.isEmpty || String($0.port).contains(query))
    }
  }

  var canTerminate: Bool { policyIsValid && settings.enabled && settings.enableTermination }

  func canAct(on row: PortRow) -> Bool {
    guard isVisible, settings.enabled, policyIsValid, !isPreparing, !isActing,
      pendingConfirmation == nil, snapshot?.result.isReady == true, snapshot?.isStale == false,
      row.pid > 1, row.pid != ProcessInfo.processInfo.processIdentifier, row.uid == getuid(),
      !settings.protectedPorts.contains(row.port), let association = associations[row.pid]
    else { return false }
    switch association.kind {
    case .externalDshVerified: return serviceTerminator != nil
    case .protectedCandidate: return false
    case .unassociated: return canTerminate && generalTerminator != nil
    }
  }

  func actionTitle(for row: PortRow) -> String {
    associations[row.pid]?.kind == .externalDshVerified ? "停止服务…" : "核对并结束…"
  }

  func rowStatus(for row: PortRow) -> String {
    if row.pid <= 1 || row.pid == ProcessInfo.processInfo.processIdentifier { return "受保护进程" }
    if row.uid != getuid() { return "其他用户 · 只读" }
    if settings.protectedPorts.contains(row.port) { return "保护端口 · 只读" }
    if snapshot?.isStale == true || snapshot?.result.isReady != true { return "观察不完整 · 只读" }
    guard let association = associations[row.pid] else { return "归属未核验 · 只读" }
    switch association.kind {
    case .externalDshVerified: return "DeepSeek Harness · 外部核验"
    case .unassociated: return canTerminate ? "当前用户 · 操作前核验身份" : "当前用户 · 只读"
    case .protectedCandidate:
      switch association.protectionReason {
      case .containerProxy: return "容器代理 · 受保护"
      case .serviceBusy: return "服务操作中 · 受保护"
      case .invalidConfiguration: return "服务配置无效 · 受保护"
      case .incompleteScan: return "观察不完整 · 受保护"
      case .knownServiceUnverified, nil: return "服务归属未核验 · 受保护"
      }
    }
  }

  func setVisible(_ visible: Bool) {
    guard visible != isVisible else { return }
    isVisible = visible
    if visible {
      preferences.reload()
      if settings.enabled && settings.refreshOnOpen { refresh() }
      startPolling()
    } else {
      pollingTask?.cancel()
      pollingTask = nil
      cancelRefresh()
      cancelOccupantNavigation()
      closeDetails()
    }
  }

  private func settingsChanged(_ values: PortsPreferences) {
    let old = settings
    settings = values
    if old.defaultFilter != values.defaultFilter { filter = values.defaultFilter }
    if old != values { cancel() }
    if !values.enabled {
      cancelRefresh()
      cancelOccupantNavigation()
      closeDetails()
      favoriteChanges = []
      favoritesTracker.reset()
    }
    if isVisible
      && (old.enabled != values.enabled
        || old.refreshIntervalSeconds != values.refreshIntervalSeconds)
    {
      startPolling()
      if values.enabled && !old.enabled && values.refreshOnOpen { refresh() }
    }
  }

  private func startPolling() {
    pollingTask?.cancel()
    pollingTask = nil
    guard isVisible, settings.enabled else { return }
    let interval = Duration.seconds(min(max(settings.refreshIntervalSeconds, 5), 60))
    let pause = self.pause
    pollingTask = Task { [weak self] in
      while !Task.isCancelled {
        do { try await pause(interval) } catch { return }
        guard !Task.isCancelled, let self, self.isVisible, self.settings.enabled else { return }
        if !self.isPreparing && self.pendingConfirmation == nil && self.selectedRow == nil {
          await self.refresh()?.value
        }
      }
    }
  }

  @discardableResult func refresh() -> Task<Void, Never>? {
    guard settings.enabled else { return nil }
    if let refreshTask { return refreshTask }
    let id = UUID()
    refreshID = id
    isRefreshing = true
    let services = self.services
    let config = configuration()
    let task = Task { [weak self] in
      let result = await services.inventory.snapshot(refresh: true, scope: .allVisible)
      let resolved = await services.associations.resolve(snapshot: result, configuration: config)
      let display =
        result.result.isReady
        ? result
        : await services.inventory.cachedDisplay(scope: .allVisible) ?? result
      guard !Task.isCancelled, let self, self.refreshID == id else { return }
      defer {
        self.isRefreshing = false
        self.refreshTask = nil
      }
      guard result.result.scope == .allVisible,
        self.snapshot.map({ result.generation >= $0.generation }) ?? true
      else { return }
      // Unknown-birth rows are snapshot-local. A refresh invalidates old details/selection.
      if self.selectedRow != nil { self.closeDetails() }
      self.snapshot = display.generation == result.generation ? display : result
      self.associations =
        resolved.snapshotID == result.snapshotID && resolved.generation == result.generation
          && resolved.isComplete ? resolved.associations : [:]
      self.message = Self.message(for: self.snapshot ?? result)
      self.favoriteChanges = self.favoritesTracker.update(
        snapshot: result, favorites: self.settings.favorites)
    }
    refreshTask = task
    return task
  }

  private func cancelRefresh() {
    refreshID = UUID()
    refreshTask?.cancel()
    refreshTask = nil
    isRefreshing = false
  }

  func prepare(row: PortRow) {
    guard canAct(on: row), snapshot?.rows.contains(where: { $0.id == row.id }) == true else {
      return
    }
    let id = UUID()
    preparationID = id
    isPreparing = true
    actionMessage = nil
    let priorRelease = releaseTask
    let services = self.services
    let config = configuration()
    let general = generalTerminator
    let service = serviceTerminator
    preparationTask = Task { [weak self] in
      await priorRelease?.value
      guard !Task.isCancelled else { return }
      let fresh = await services.inventory.freshSnapshot(scope: .process(row.pid))
      let resolved = await services.associations.resolve(snapshot: fresh, configuration: config)
      guard let self, !Task.isCancelled, self.preparationID == id, self.isVisible else { return }
      defer {
        if self.preparationID == id {
          self.isPreparing = false
          self.preparationTask = nil
        }
      }
      guard fresh.result.isReady, !fresh.isStale, fresh.result.scope == .process(row.pid),
        resolved.isComplete, resolved.snapshotID == fresh.snapshotID,
        resolved.generation == fresh.generation,
        Set(row.sockets).isSubset(of: Set(fresh.result.sockets)),
        let association = resolved.association(for: row.pid)
      else {
        self.actionMessage = "监听或归属已变化，请刷新后重新选择。"
        return
      }
      let handler: (any PortTerminating)?
      switch association.kind {
      case .externalDshVerified: handler = service
      case .unassociated: handler = general
      case .protectedCandidate: handler = nil
      }
      guard let handler else {
        self.actionMessage = "此目标受保护，无法提供安全操作。"
        return
      }
      do {
        let confirmation = try await handler.prepare(pid: row.pid)
        guard !Task.isCancelled, self.preparationID == id, self.isVisible,
          self.settings.enabled, self.pendingConfirmation == nil,
          self.confirmationStore.map({ $0.activeProposal == nil }) ?? true
        else {
          await handler.cancel(confirmation)
          return
        }
        if let confirmationStore {
          do {
            _ = try confirmationStore.present(
              owner: "port", proposal: "\(confirmation.processName) · PID \(confirmation.pid)",
              at: Date(), id: confirmation.id)
          } catch {
            await handler.cancel(confirmation)
            self.actionMessage = "已有确认正在处理，请完成或取消后重试。"
            return
          }
        }
        self.pendingHandler = handler
        self.pendingConfirmation = confirmation
        self.confirmationExpiryTask?.cancel()
        self.confirmationExpiryTask = Task { [weak self] in
          let remaining = max(0, confirmation.expiresAt.timeIntervalSinceNow)
          try? await Task.sleep(for: .seconds(remaining))
          guard !Task.isCancelled, let self, self.pendingConfirmation?.id == confirmation.id else {
            return
          }
          self.cancel()
          self.actionMessage = "确认已过期，请重新选择目标。"
        }
      } catch let error as PortActionError {
        guard !Task.isCancelled, self.preparationID == id, self.isVisible else { return }
        self.actionMessage = error.message
      } catch {
        guard !Task.isCancelled, self.preparationID == id, self.isVisible else { return }
        self.actionMessage = "无法核验此目标，未执行操作。"
      }
    }
  }

  func waitForPreparation() async { await preparationTask?.value }

  func confirm() {
    guard !isActing, let confirmation = pendingConfirmation, let handler = pendingHandler else {
      return
    }
    if let confirmationStore {
      guard confirmationStore.activeProposal?.id == confirmation.id,
        confirmationStore.activeProposal?.owner == "port",
        (try? confirmationStore.approve(proposalID: confirmation.id, input: .button)) != nil
      else { return }
    }
    pendingConfirmation = nil
    pendingHandler = nil
    confirmationExpiryTask?.cancel()
    confirmationExpiryTask = nil
    isActing = true
    // An explicitly confirmed action has its own lifetime; hiding the menu cannot replay/cancel it.
    Task { [weak self] in
      let result = await handler.confirm(confirmation)
      guard let self else { return }
      self.isActing = false
      self.actionMessage = result.message
      if self.isVisible { await self.refresh()?.value }
    }
  }

  func cancel() {
    preparationID = UUID()
    preparationTask?.cancel()
    preparationTask = nil
    isPreparing = false
    confirmationExpiryTask?.cancel()
    confirmationExpiryTask = nil
    guard let confirmation = pendingConfirmation, let handler = pendingHandler else { return }
    if let confirmationStore, confirmationStore.activeProposal?.id == confirmation.id,
      confirmationStore.activeProposal?.owner == "port"
    {
      try? confirmationStore.cancel(proposalID: confirmation.id)
    }
    pendingConfirmation = nil
    pendingHandler = nil
    let previous = releaseTask
    releaseTask = Task {
      await previous?.value
      await handler.cancel(confirmation)
    }
  }

  func toggleFavorite(_ port: UInt16) {
    do { try preferences.setFavorite(port, enabled: !settings.favorites.contains(port)) } catch let
      error as PortsPreferencesError
    { actionMessage = error.message } catch { actionMessage = "收藏设置未保存。" }
  }

  func showOccupants(of port: UInt16) {
    guard port > 0 else { return }
    cancelOccupantNavigation()
    cancel()
    closeDetails()
    query = String(port)
    filter = .all
    occupantPort = port
    actionMessage = nil
    guard isVisible, settings.enabled else { return }
    let id = UUID()
    occupantNavigationID = id
    let refresh = self.refresh()
    occupantNavigationTask = Task { [weak self] in
      await refresh?.value
      guard !Task.isCancelled, let self, self.occupantNavigationID == id,
        self.isVisible, self.settings.enabled, self.occupantPort == port
      else { return }
      self.occupantNavigationTask = nil
      guard let snapshot = self.snapshot, snapshot.result.isReady, !snapshot.isStale else {
        self.actionMessage = "占用信息尚未核实，请刷新后再查看详情。"
        return
      }
      let occupants = snapshot.rows.filter { $0.port == port }
      if occupants.count == 1, let row = occupants.first {
        self.showDetails(for: row)
      } else if occupants.isEmpty {
        self.actionMessage = "当前可见范围未发现此端口的占用；启动服务前仍会重新检查。"
      } else {
        self.actionMessage = "此端口有 \(occupants.count) 个可见占用进程，请选择详情。"
      }
    }
  }

  func clearOccupants() {
    cancelOccupantNavigation()
    closeDetails()
    occupantPort = nil
    query = ""
    filter = .all
    actionMessage = nil
  }

  private func cancelOccupantNavigation() {
    occupantNavigationID = UUID()
    occupantNavigationTask?.cancel()
    occupantNavigationTask = nil
  }

  func showDetails(for row: PortRow) {
    cancelOccupantNavigation()
    closeDetails()
    selectedRow = row
    loadDetails(row: row, includeArguments: false)
  }

  func showArguments() {
    guard let row = selectedRow, detailsResult?.identity != nil, !isLoadingDetails else { return }
    argumentsExpanded = true
    loadDetails(row: row, includeArguments: true)
  }

  private func loadDetails(row: PortRow, includeArguments: Bool) {
    detailsTask?.cancel()
    let id = UUID()
    detailsID = id
    detailsMessage = nil
    isLoadingDetails = true
    let services = self.services
    let expected = detailsResult?.identity
    detailsTask = Task { [weak self] in
      do {
        let identity = try await services.details.identity(for: row.pid)
        guard expected.map({ Self.sameIdentity($0, identity) }) ?? true,
          row.sockets.allSatisfy({ $0.identity.map { Self.sameIdentity($0, identity) } ?? true })
        else { throw ProcessDetailsIssue.identityChanged }
        let fresh = await services.inventory.freshSnapshot(scope: .process(row.pid))
        guard fresh.result.isReady, !fresh.isStale, fresh.result.scope == .process(row.pid),
          Set(row.sockets).isSubset(of: Set(fresh.result.sockets)),
          let currentRow = fresh.rows.first(where: { $0.port == row.port && $0.pid == row.pid })
        else { throw ProcessDetailsIssue.identityChanged }
        let result = await services.details.details(
          identity: identity, includeArguments: includeArguments)
        guard !Task.isCancelled, let self, self.detailsID == id else { return }
        self.selectedRow = currentRow
        self.detailsResult = result
        self.detailsMessage = result.issues.isEmpty ? nil : Self.detailsMessage(for: result.issues)
      } catch let issue as ProcessDetailsIssue {
        guard !Task.isCancelled, let self, self.detailsID == id else { return }
        self.detailsResult = nil
        self.detailsMessage = Self.detailsMessage(for: [issue])
      } catch {
        guard !Task.isCancelled, let self, self.detailsID == id else { return }
        self.detailsResult = nil
        self.detailsMessage = "进程详情不可用。"
      }
      guard let self, self.detailsID == id else { return }
      self.isLoadingDetails = false
      self.detailsTask = nil
    }
  }

  func openDirectory() {
    guard let identity = detailsResult?.identity, detailsResult?.workingDirectoryURL != nil else {
      return
    }
    let id = detailsID
    let provider = services.details
    Task { [weak self] in
      do {
        let url = try await provider.validatedDirectory(identity: identity)
        guard let self, self.detailsID == id, self.isVisible else { return }
        if !NSWorkspace.shared.open(url) { self.detailsMessage = "目录无法打开。" }
      } catch {
        guard let self, self.detailsID == id, self.isVisible else { return }
        self.detailsMessage = "目录或进程身份已变化，未打开目录。"
      }
    }
  }

  func closeDetails() {
    detailsID = UUID()
    detailsTask?.cancel()
    detailsTask = nil
    selectedRow = nil
    detailsResult = nil
    detailsMessage = nil
    isLoadingDetails = false
    argumentsExpanded = false
  }

  func copyPort(_ port: UInt16) { copy(String(port)) }
  func copyPID(_ pid: Int32) { copy(String(pid)) }
  private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  private static func sameIdentity(_ lhs: ProcessIdentity, _ rhs: ProcessIdentity) -> Bool {
    lhs.pid == rhs.pid && lhs.uid == rhs.uid && lhs.startedAt == rhs.startedAt
      && lhs.executableURL == rhs.executableURL
  }

  private static func message(for snapshot: PortScanSnapshot) -> String? {
    if snapshot.isStale { return "显示上次结果；本次读取失败，操作已禁用。" }
    switch snapshot.result.status {
    case .ready: return nil
    case .partial: return "部分可见；无法核验的对象只读。"
    case .failed: return "读取失败；不能据此判断端口空闲。"
    case .cancelled: return "读取已取消，可重新刷新。"
    }
  }

  private static func detailsMessage(for issues: [ProcessDetailsIssue]) -> String {
    issues.map { issue in
      switch issue {
      case .identityChanged: "进程身份或监听已变化，请刷新后重新选择。"
      case .permissionDenied: "没有读取进程详情的权限。"
      case .exited: "进程已退出。"
      case .workingDirectoryUnavailable: "工作目录不可读。"
      case .argumentsUnavailable: "参数摘要不可用。"
      case .cancelled: "详情读取已取消。"
      case .timedOut: "详情读取超时。"
      case .invalidPID, .unavailable: "进程详情不可用。"
      case .invalidDirectory: "工作目录已失效。"
      case .invalidWebDestination: "没有已验证的网页地址。"
      }
    }.joined(separator: " ")
  }
}

struct PortsView: View {
  @ObservedObject var model: PortsViewModel
  var presentsConfirmation = true
  var confirmationStore: ConfirmationArbiterStore?
  @State private var scrollTarget: ScrollTarget?

  private enum ScrollTarget: Hashable {
    case row(PortRowKey)
    case favorite(UInt16)
  }

  var body: some View {
    content
      .disabled(model.pendingConfirmation != nil)
      .allowsHitTesting(model.pendingConfirmation == nil)
      .accessibilityHidden(model.pendingConfirmation != nil)
      .padding(14)
      .frame(width: 400)
      .overlay {
        if presentsConfirmation, let confirmation = model.pendingConfirmation,
          confirmationStore.map({
            $0.activeProposal?.id == confirmation.id && $0.activeProposal?.owner == "port"
          }) ?? true
        {
          PortConfirmationOverlay(
            confirmation: confirmation, onCancel: model.cancel, onConfirm: model.confirm)
        }
      }
      .accessibilityIdentifier("devpilot.ports")
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(.blue)
        Text("监听端口").font(.system(size: 15, weight: .semibold))
        Spacer()
        Text("\(String(model.rows.count)) 项").font(.caption).foregroundStyle(.secondary)
        Button {
          model.refresh()
        } label: {
          Image(systemName: model.isRefreshing ? "hourglass" : "arrow.clockwise")
        }
        .buttonStyle(.borderless)
        .disabled(model.isRefreshing || !model.settings.enabled)
        .accessibilityLabel("刷新端口")
        .accessibilityIdentifier("devpilot.ports.refresh")
      }
      if let port = model.occupantPort {
        HStack {
          Text("端口 \(String(port)) 的全部可见占用").font(.system(size: 11))
          Spacer()
          Button("清除", action: model.clearOccupants)
            .buttonStyle(.borderless).font(.system(size: 11))
            .accessibilityIdentifier("devpilot.ports.clearOccupants")
        }.accessibilityIdentifier("devpilot.ports.occupants")
      }
      if !model.settings.enabled {
        Text("端口页已关闭。在设置中开启后即可查看；现有服务继续运行。")
          .font(.system(size: 12)).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 100)
      } else if let selected = model.selectedRow {
        PortDetailsSheet(row: selected, model: model)
      } else {
        listContent
      }
      HStack {
        CheckedTime(date: model.snapshot?.result.observedAt)
        Spacer()
        if model.isPreparing { ProgressView().controlSize(.mini).accessibilityLabel("正在核对目标") }
        if model.isActing { ProgressView().controlSize(.mini).accessibilityLabel("正在执行已确认操作") }
      }
      Text("仅显示当前权限可见的 TCP LISTEN；我的进程不表示由 DevPilot 创建。")
        .font(.system(size: 10)).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if let actionMessage = model.actionMessage {
        Text(actionMessage).font(.system(size: 11)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("devpilot.ports.actionMessage")
      }
    }
  }

  private var listContent: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("搜索端口、进程或 PID", text: $model.query)
          .textFieldStyle(.plain).accessibilityIdentifier("devpilot.ports.search")
      }
      .padding(8)
      .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
      Picker("筛选", selection: $model.filter) {
        Text("全部").tag(PortListFilter.all)
        Text("我的").tag(PortListFilter.currentUser)
        Text("关联").tag(PortListFilter.associated)
        Text("收藏").tag(PortListFilter.favorites)
      }
      .pickerStyle(.segmented).accessibilityIdentifier("devpilot.ports.filter")
      if let message = model.message {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.system(size: 11)).foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(
            "devpilot.ports.scanMessage")
      }
      if !model.favoriteChanges.isEmpty {
        Text(
          model.favoriteChanges.map { "\($0.port)：\($0.kind == .appeared ? "开始监听" : "已停止监听")" }
            .joined(separator: " · ")
        )
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .accessibilityIdentifier("devpilot.ports.favoriteChanges")
      }
      if model.rows.isEmpty && model.inactiveFavorites.isEmpty {
        Text(emptyText)
          .font(.system(size: 12)).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 120)
          .accessibilityIdentifier("devpilot.ports.empty")
      } else {
        ScrollView {
          LazyVStack(spacing: 6) {
            ForEach(model.inactiveFavorites) { favorite in
              HStack {
                Image(systemName: "star.fill").foregroundStyle(.secondary)
                Text(String(favorite.port)).font(
                  .system(size: 13, weight: .semibold, design: .monospaced))
                Spacer()
                Text(favorite.presence == .notListening ? "未监听" : "状态未知")
                  .font(.system(size: 11)).foregroundStyle(.secondary)
                Button("移除收藏") { model.toggleFavorite(favorite.port) }.buttonStyle(.borderless)
              }.padding(9).accessibilityIdentifier("devpilot.ports.favorite.\(favorite.port)")
                .id(ScrollTarget.favorite(favorite.port))
            }
            ForEach(model.rows) { row in
              PortRowView(row: row, model: model).id(ScrollTarget.row(row.id))
            }
          }
          .scrollTargetLayout()
        }
        .scrollPosition(id: $scrollTarget)
        .frame(height: listHeight)
      }
    }
  }

  private var listHeight: CGFloat {
    // MenuBarExtra asks for an ideal size. A max-only ScrollView can collapse
    // to a single clipped row even when the panel has room for the full list.
    let rowCount = model.rows.count
    let favoriteCount = model.inactiveFavorites.count
    let spacing = max(0, rowCount + favoriteCount - 1) * 6
    return CGFloat(min(335, max(180, rowCount * 96 + favoriteCount * 48 + spacing)))
  }

  private var emptyText: String {
    guard let snapshot = model.snapshot else {
      return model.isRefreshing ? "正在读取监听端口…" : "点击刷新读取监听端口"
    }
    guard snapshot.result.isReady, !snapshot.isStale else { return "当前没有可展示的结果；端口是否空闲尚未确认。" }
    return model.query.isEmpty && model.filter == .all ? "当前可见范围未发现监听端口" : "没有匹配的监听端口"
  }
}

private struct PortRowView: View {
  let row: PortRow
  @ObservedObject var model: PortsViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(String(row.port)).font(.system(size: 14, weight: .semibold, design: .monospaced))
        Text(row.processName).font(.system(size: 12, weight: .medium)).lineLimit(1)
        Spacer()
        Button {
          model.toggleFavorite(row.port)
        } label: {
          Image(systemName: model.settings.favorites.contains(row.port) ? "star.fill" : "star")
        }.buttonStyle(.borderless).accessibilityLabel("收藏端口 \(String(row.port))")
        Button("详情") { model.showDetails(for: row) }
          .buttonStyle(.borderless).font(.system(size: 11))
          .accessibilityIdentifier("devpilot.ports.details.\(row.pid).\(row.port)")
      }
      Text(
        "PID \(String(row.pid)) · "
          + row.sockets.map { "\($0.endpoint) \($0.family.rawValue)" }.joined(separator: " · ")
      )
      .font(.system(size: 10, design: .monospaced)).lineLimit(2).foregroundStyle(.secondary)
      HStack {
        Text(model.rowStatus(for: row)).font(.system(size: 10)).foregroundStyle(.secondary)
        Spacer(minLength: 4)
        if model.canAct(on: row) {
          Button(model.actionTitle(for: row)) { model.prepare(row: row) }
            .buttonStyle(.bordered).controlSize(.small)
            .accessibilityIdentifier("devpilot.ports.terminate.\(row.pid).\(row.port)")
        }
      }
    }
    .padding(9).background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 9))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.ports.row.\(row.pid).\(row.port)")
  }
}

private struct PortDetailsSheet: View {
  let row: PortRow
  @ObservedObject var model: PortsViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Button("返回列表", action: model.closeDetails).accessibilityIdentifier(
          "devpilot.ports.details.back")
        Spacer()
        Text("端口 \(String(row.port))").font(.headline)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 9) {
          Text(row.processName).font(.system(size: 13, weight: .medium)).textSelection(.enabled)
          HStack {
            Text("PID \(String(row.pid))").font(.system(size: 11, design: .monospaced))
            Spacer()
            Button("复制端口") { model.copyPort(row.port) }
            Button("复制 PID") { model.copyPID(row.pid) }
          }.controlSize(.small)
          ForEach(row.sockets, id: \.self) { socket in
            Text("FD \(socket.fileDescriptor) · \(socket.endpoint) · \(socket.family.rawValue)")
              .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
          }
          if model.isLoadingDetails { ProgressView("读取进程详情…").controlSize(.small) }
          if let details = model.detailsResult, let identity = details.identity {
            Text("启动于 \(identity.startedAt.formatted(date: .numeric, time: .standard))")
              .font(.system(size: 11))
            Text(
              "父 PID \(details.parentPID.map(String.init) ?? "未知") · 实际 UID \(details.realUID.map(String.init) ?? "未知") · 有效 UID \(details.effectiveUID.map(String.init) ?? "未知")"
            )
            .font(.system(size: 11, design: .monospaced))
            detailPath("可执行文件", identity.executableURL.path)
            if let directory = details.workingDirectoryURL {
              detailPath("工作目录", directory.path)
              Button("打开目录", action: model.openDirectory)
                .accessibilityIdentifier("devpilot.ports.details.openDirectory")
            } else {
              Text("工作目录不可用").font(.caption).foregroundStyle(.secondary)
            }
            if !model.argumentsExpanded {
              Button("查看隐藏参数摘要", action: model.showArguments)
                .accessibilityIdentifier("devpilot.ports.details.arguments")
            } else if details.arguments.state == .redacted {
              Text("\(String(details.arguments.argumentCount ?? 0)) 个参数；全部值已隐藏。")
                .font(.caption).foregroundStyle(.secondary)
              Text(details.arguments.displayText ?? "参数已隐藏")
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            } else {
              Text("参数摘要不可用").font(.caption).foregroundStyle(.secondary)
            }
          }
          if let message = model.detailsMessage {
            Text(message).font(.system(size: 11)).foregroundStyle(.orange)
              .fixedSize(horizontal: false, vertical: true)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 365)
    }.accessibilityIdentifier("devpilot.ports.details")
  }

  private func detailPath(_ label: String, _ path: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct PortConfirmationOverlay: View {
  let confirmation: PortActionConfirmation
  let onCancel: () -> Void
  let onConfirm: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(confirmation.action == .serviceStop ? "停止已核验服务？" : "结束此进程？")
        .font(.system(size: 14, weight: .semibold))
      ScrollView {
        VStack(alignment: .leading, spacing: 7) {
          Text("\(confirmation.processName) · PID \(String(confirmation.pid))")
          Text(confirmation.executableURL.path).font(.system(size: 10, design: .monospaced))
          if let directory = confirmation.workingDirectory {
            Text("目录：\(directory.path)").font(.caption)
          }
          Text("影响端口：\(confirmation.ports.map(String.init).joined(separator: ", "))")
          ForEach(confirmation.sockets, id: \.self) { socket in
            Text(
              "PID \(String(socket.pid)) · FD \(socket.fileDescriptor) · \(socket.endpoint) · \(socket.family.rawValue)"
            )
            .font(.system(size: 10, design: .monospaced))
          }
          Text("包含当前筛选隐藏的端点。确认后再次核对身份；30 秒后失效。")
            .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 240)
      HStack {
        Spacer()
        ConfirmationButton(
          title: "取消", identifier: "devpilot.ports.confirm.cancel", keyEquivalent: "\u{1b}",
          focusesOnAppear: true, action: onCancel)
        ConfirmationButton(
          title: confirmation.action == .serviceStop ? "停止服务" : "结束进程",
          identifier: "devpilot.ports.confirm.confirm", prominent: true, keyEquivalent: "",
          action: onConfirm)
      }
    }
    .padding(16).frame(maxWidth: 350)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.45)) }
    .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      Rectangle().fill(.black.opacity(0.28)).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)).accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    .accessibilityIdentifier("devpilot.ports.confirmation")
  }
}
