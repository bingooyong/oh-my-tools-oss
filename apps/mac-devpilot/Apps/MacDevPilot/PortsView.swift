import AppKit
import Combine
import DevPilotCore
import SwiftUI

struct ServiceConflictListenerEvidence: Equatable {
  let rows: [PortRow]
  let observedAt: Date
}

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
  @Published private var activePresentation: PortsPresentation?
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
  private var previousOccupantFilters: (query: String, filter: PortListFilter)?
  private var visiblePresentations: Set<PortsPresentation> = []
  private var pendingManagementPort: UInt16?
  private var selectedListRowID: PortRowKey?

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

  /// Join display records from a scan at or after the service's conflict observation.
  /// Matching ports and PIDs can describe listeners, but cannot prove service ownership.
  func conflictListeners(for observation: CatalogServiceObservation)
    -> ServiceConflictListenerEvidence?
  {
    guard settings.enabled, observation.status == .portConflict, let snapshot,
      snapshot.result.scope == .allVisible, snapshot.result.isReady, !snapshot.isStale,
      snapshot.result.observedAt >= observation.checkedAt,
      !observation.conflictingPorts.isEmpty, !observation.listenerPIDs.isEmpty
    else { return nil }
    let ports = Set(observation.conflictingPorts)
    let pids = Set(observation.listenerPIDs)
    let matches = snapshot.rows.filter { ports.contains($0.port) && pids.contains($0.pid) }
    let rows = PortsFiltering.apply(
      to: matches,
      options: PortsFilterOptions(
        currentUserID: getuid(), showSystemProcesses: settings.showSystemProcesses,
        showIPv6: settings.showIPv6, showLoopback: settings.showLoopback))
    return ServiceConflictListenerEvidence(rows: rows, observedAt: snapshot.result.observedAt)
  }

  func isPresenting(_ presentation: PortsPresentation) -> Bool {
    activePresentation == presentation
  }

  /// Keep one polling session and one confirmation owner across the two hosts.
  func setPresentationVisible(_ visible: Bool, for presentation: PortsPresentation) {
    if visible {
      visiblePresentations.insert(presentation)
    } else {
      visiblePresentations.remove(presentation)
    }
    let next: PortsPresentation? =
      visiblePresentations.contains(.menu)
      ? .menu
      : visiblePresentations.contains(.management) ? .management : nil
    guard next != activePresentation else { return }
    if activePresentation != nil, occupantPort != nil { clearOccupants() }
    setVisible(false)
    activePresentation = next
    setVisible(next != nil)
    if next == .management, let port = pendingManagementPort {
      pendingManagementPort = nil
      showOccupants(of: port)
    }
  }

  func showManagementOccupants(of port: UInt16) {
    if isPresenting(.management) {
      showOccupants(of: port)
    } else {
      pendingManagementPort = port
    }
  }

  func cancelManagementOccupants() {
    pendingManagementPort = nil
    if isPresenting(.management), occupantPort != nil { clearOccupants() }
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
      cancel()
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
    if occupantPort == nil { previousOccupantFilters = (query, filter) }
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
    if let previous = previousOccupantFilters {
      previousOccupantFilters = nil
      query = previous.query
      filter = previous.filter
    }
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
    selectedListRowID = row.id
    selectedRow = row
    loadDetails(row: row, includeArguments: false)
  }

  func isSelected(_ row: PortRow) -> Bool {
    // The verified detail row may come from a different, process-scoped snapshot.
    selectedListRowID == row.id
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
    selectedListRowID = nil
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

enum PortsPresentation: Hashable {
  case standalone, menu, management
}

#if DEV_PILOT_UI_FIXTURES
  private enum PortFixtureVisibilityKey: EnvironmentKey {
    static let defaultValue = false
  }

  extension EnvironmentValues {
    var devPilotFixtureOwnsPortVisibility: Bool {
      get { self[PortFixtureVisibilityKey.self] }
      set { self[PortFixtureVisibilityKey.self] = newValue }
    }
  }
#endif

struct PortsView: View {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design
  #if DEV_PILOT_UI_FIXTURES
    @Environment(\.devPilotFixtureOwnsPortVisibility) private var fixtureOwnsVisibility
  #endif
  @ObservedObject var model: PortsViewModel
  var presentsConfirmation = true
  var confirmationStore: ConfirmationArbiterStore?
  var presentation: PortsPresentation = .standalone
  var onOpenPreferences: (@MainActor () -> Void)?
  var returnTitle: String?
  var onReturn: (@MainActor () -> Void)?
  var conflictingPorts: Set<UInt16> = []
  var conflictingServices: [UInt16: [String]] = [:]
  @State private var scrollTarget: ScrollTarget?
  @State private var savedScrollTarget: ScrollTarget?
  @State private var width: CGFloat = 840
  @State private var showsInspector = true

  init(
    model: PortsViewModel,
    presentsConfirmation: Bool = true,
    confirmationStore: ConfirmationArbiterStore? = nil,
    presentation: PortsPresentation = .standalone,
    onOpenPreferences: (@MainActor () -> Void)? = nil,
    returnTitle: String? = nil,
    onReturn: (@MainActor () -> Void)? = nil,
    conflictingPorts: Set<UInt16> = [],
    conflictingServices: [UInt16: [String]] = [:]
  ) {
    self.model = model
    self.presentsConfirmation = presentsConfirmation
    self.confirmationStore = confirmationStore
    self.presentation = presentation
    self.onOpenPreferences = onOpenPreferences
    self.returnTitle = returnTitle
    self.onReturn = onReturn
    self.conflictingPorts = conflictingPorts
    self.conflictingServices = conflictingServices
    _scrollTarget = State(
      initialValue: Self.initialScrollTarget(model: model, presentation: presentation))
  }

  private static func initialScrollTarget(
    model: PortsViewModel, presentation: PortsPresentation
  ) -> ScrollTarget? {
    guard presentation != .management, model.occupantPort == nil,
      let selected = model.selectedRow,
      let index = model.rows.firstIndex(where: { $0.id == selected.id || model.isSelected($0) }),
      index >= 2
    else { return nil }
    return .row(model.rows[index - 1].id)
  }

  private enum ScrollTarget: Hashable {
    case row(PortRowKey)
    case favorite(UInt16)
  }

  private var isManagement: Bool { presentation == .management }
  private var tracksManagementVisibility: Bool {
    #if DEV_PILOT_UI_FIXTURES
      return isManagement && !fixtureOwnsVisibility
    #else
      return isManagement
    #endif
  }
  private var hasInspector: Bool { isManagement && width >= 820 && showsInspector }
  private var rowHeight: CGFloat { isManagement ? design.rowHeight + 17 : design.menu.portRow - 1 }
  private var managementInset: CGFloat { width < 820 ? 24 : 42 }
  private var inspectorWidth: CGFloat { min(326, max(260, width * 0.31)) }
  private var compact: Bool { !isManagement && design.menu.width == 400 }
  private var canInteract: Bool {
    model.pendingConfirmation == nil
      && (!isManagement || model.isPresenting(.management))
  }

  var body: some View {
    content
      .foregroundStyle(palette.text)
      .disabled(!canInteract)
      .allowsHitTesting(canInteract)
      .accessibilityHidden(model.pendingConfirmation != nil)
      .padding(.horizontal, isManagement ? managementInset : 0)
      .padding(.top, isManagement ? 34 : (compact ? 15 : 17))
      .padding(.bottom, isManagement ? 0 : 7)
      .frame(width: presentation == .standalone ? 400 : nil)
      .frame(height: presentation == .standalone ? 525 : nil)
      .background {
        if isManagement {
          GeometryReader { proxy in
            Color.clear.onChange(of: proxy.size.width, initial: true) { _, value in width = value }
          }
        }
        if tracksManagementVisibility {
          MenuWindowVisibility(onKeyChange: { key in
            if !key, model.isPresenting(.management) { model.cancel() }
          }) { visible in
            model.setPresentationVisible(visible, for: .management)
          }
          .frame(width: 0, height: 0)
        }
      }
      .onDisappear {
        if tracksManagementVisibility { model.setPresentationVisible(false, for: .management) }
      }
      .onChange(of: model.occupantPort) { previous, current in
        if previous == nil, current != nil {
          savedScrollTarget = scrollTarget
          scrollTarget = nil
        } else if previous != nil, current == nil {
          scrollTarget = savedScrollTarget
          savedScrollTarget = nil
        }
      }
      .overlay {
        if presentsConfirmation, let confirmation = model.pendingConfirmation,
          presentation == .standalone || model.isPresenting(presentation),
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
    VStack(alignment: .leading, spacing: isManagement ? 14 : 8) {
      if isManagement {
        HStack {
          HStack(spacing: 18) {
            PortNetworkGlyph().frame(width: 26, height: 26).foregroundStyle(.white)
              .frame(width: 52, height: 52)
              .background(.teal.gradient, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
              Text("端口").font(.system(size: 26, weight: .semibold)).accessibilityAddTraits(
                .isHeader)
              Text("查看本机正在监听的 TCP 端口。")
                .font(.system(size: 13)).foregroundStyle(palette.sub)
            }
          }
          Spacer()
          refreshButton
          preferencesButton
        }
        .padding(.bottom, 23)
      }
      if returnTitle != nil, model.occupantPort == nil || !model.settings.enabled {
        returnButton.padding(.horizontal, isManagement ? 0 : 18)
      }
      if model.settings.enabled {
        if hasInspector {
          HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 14) {
              listControls
                .padding(.bottom, 8)
              scanFeedback
              listPanel
            }
            inspector.frame(width: inspectorWidth)
          }
        } else {
          listControls
            .padding(.horizontal, isManagement ? 0 : 18)
          scanFeedback
            .padding(.horizontal, isManagement ? 0 : 18)
          if isManagement && !showsInspector, model.selectedRow != nil {
            Button("显示进程详情") { showsInspector = true }
              .buttonStyle(DevPilotButtonStyle())
          }
          listPanel
        }
      } else {
        Text("端口页已关闭。在设置中开启后即可查看；现有服务继续运行。")
          .font(.system(size: 12)).foregroundStyle(palette.sub)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.horizontal, isManagement ? 0 : 18)
        if !isManagement { preferencesButton.padding(.horizontal, 18) }
      }
      footer
        .padding(.horizontal, isManagement ? 0 : 18)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  @ViewBuilder private var listControls: some View {
    if isManagement && width >= 820 && model.occupantPort == nil {
      HStack(spacing: 24) {
        searchField
        filterControl.frame(width: min(279, (width - 2 * managementInset - inspectorWidth) * 0.44))
      }
    } else {
      HStack(spacing: 11) {
        searchField
        if !isManagement {
          refreshButton
          preferencesButton
        }
      }
      if let port = model.occupantPort {
        routeBar(port).padding(.top, presentation == .menu ? (compact ? 2 : 5) : 0)
      } else {
        filterControl.padding(.top, presentation == .menu ? (compact ? 2 : 5) : 0)
      }
    }
  }

  private var searchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      TextField("搜索端口、进程或 PID", text: $model.query)
        .textFieldStyle(.plain)
        .disabled(model.occupantPort != nil)
        .accessibilityIdentifier("devpilot.ports.search")
      if !model.query.isEmpty {
        Button {
          if model.occupantPort != nil {
            if let onReturn { onReturn() } else { model.clearOccupants() }
          } else {
            model.query = ""
          }
        } label: {
          Image(systemName: "xmark.circle").frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(palette.muted)
        .help("清除搜索").accessibilityLabel("清除搜索")
      }
    }
    .font(.system(size: 13))
    .padding(.horizontal, 10)
    .frame(height: isManagement ? 35 : compact ? 32 : 36)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      if !isManagement && model.occupantPort != nil {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.accent, lineWidth: 1)
          .allowsHitTesting(false)
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(palette.primary.opacity(0.45), lineWidth: 2)
          .padding(-2)
          .allowsHitTesting(false)
      } else {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator).allowsHitTesting(false)
      }
    }
  }

  @ViewBuilder private var refreshButton: some View {
    if isManagement {
      Button {
        model.refresh()
      } label: {
        Label("刷新", systemImage: model.isRefreshing ? "hourglass" : "arrow.clockwise")
          .frame(minWidth: 72)
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.isRefreshing || !model.settings.enabled)
      .help("刷新端口").accessibilityLabel("刷新端口")
      .accessibilityIdentifier("devpilot.ports.refresh")
    } else {
      Button {
        model.refresh()
      } label: {
        Image(systemName: model.isRefreshing ? "hourglass" : "arrow.clockwise")
      }
      .buttonStyle(PortMenuIconButtonStyle(width: 36, height: compact ? 32 : 36))
      .disabled(model.isRefreshing || !model.settings.enabled)
      .help("刷新端口").accessibilityLabel("刷新端口")
      .accessibilityIdentifier("devpilot.ports.refresh")
    }
  }

  @ViewBuilder private var preferencesButton: some View {
    if let onOpenPreferences {
      if isManagement {
        Button(action: onOpenPreferences) {
          Image(systemName: "slider.horizontal.3")
            .frame(minWidth: 12)
        }
        .buttonStyle(DevPilotButtonStyle())
        .help("端口设置").accessibilityLabel("端口设置")
        .accessibilityIdentifier("devpilot.ports.openPreferences")
      } else {
        Button(action: onOpenPreferences) {
          Image(systemName: "slider.horizontal.3")
        }
        .buttonStyle(PortMenuIconButtonStyle(width: 36, height: compact ? 32 : 36))
        .help("端口设置").accessibilityLabel("端口设置")
        .accessibilityIdentifier("devpilot.ports.openPreferences")
      }
    }
  }

  private var filterControl: some View {
    HStack(spacing: 5) {
      filterButton(.all, title: "全部")
      filterButton(.currentUser, title: "我的")
      filterButton(.associated, title: "关联")
      filterButton(.favorites, title: isManagement ? "已收藏" : "收藏")
      if !isManagement {
        Spacer(minLength: 0)
        Text("\(model.rows.count) 项")
          .font(.system(size: 12)).foregroundStyle(palette.muted)
      }
    }
    .padding(isManagement ? 3 : 0)
    .background(isManagement ? palette.well : .clear, in: RoundedRectangle(cornerRadius: 9))
    .overlay {
      if isManagement {
        RoundedRectangle(cornerRadius: 9).strokeBorder(palette.separator).allowsHitTesting(false)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("筛选")
    .accessibilityIdentifier("devpilot.ports.filter")
  }

  private func filterButton(_ filter: PortListFilter, title: String) -> some View {
    let selected = model.filter == filter
    return Button {
      model.closeDetails()
      model.filter = filter
    } label: {
      Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
        .foregroundStyle(selected && !isManagement ? palette.accent : palette.sub)
        .frame(maxWidth: isManagement ? .infinity : (compact ? 65 : 76), minHeight: 28)
        .background(
          selected ? (isManagement ? palette.raised : palette.primary.opacity(0.20)) : .clear,
          in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay {
          if selected && !isManagement {
            RoundedRectangle(cornerRadius: 7).strokeBorder(palette.primary.opacity(0.17))
              .allowsHitTesting(false)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? [.isSelected] : [])
  }

  private func routeBar(_ port: UInt16) -> some View {
    HStack {
      returnButton
      Spacer(minLength: 0)
      Text("\(model.rows.count) 条匹配")
        .font(.system(size: 12)).foregroundStyle(palette.muted)
    }
    .frame(minHeight: 28)
    .accessibilityLabel("端口 \(String(port)) 的全部可见占用")
    .accessibilityIdentifier("devpilot.ports.occupants")
  }

  private var returnButton: some View {
    Button {
      if let onReturn { onReturn() } else { model.clearOccupants() }
    } label: {
      Label(returnTitle ?? "返回端口列表", systemImage: "arrow.left")
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1)
    }
    .buttonStyle(.borderless).foregroundStyle(palette.accent)
    .accessibilityIdentifier("devpilot.ports.clearOccupants")
    #if DEV_PILOT_UI_FIXTURES
      .background(SettingsRouteTestAnchor(id: "devpilot.ports.clearOccupants"))
    #endif
  }

  @ViewBuilder private var scanFeedback: some View {
    if let message = model.message {
      Label(message, systemImage: "exclamationmark.triangle")
        .font(.system(size: 11)).foregroundStyle(palette.warning)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("devpilot.ports.scanMessage")
    }
    if !model.favoriteChanges.isEmpty {
      Text(
        model.favoriteChanges.map { "\($0.port)：\($0.kind == .appeared ? "开始监听" : "已停止监听")" }
          .joined(separator: " · ")
      )
      .font(.system(size: 11)).foregroundStyle(palette.sub)
      .lineLimit(2)
      .accessibilityIdentifier("devpilot.ports.favoriteChanges")
    }
  }

  private var listPanel: some View {
    VStack(spacing: 0) {
      portColumns(
        port: Text("端口"), process: Text("进程"), address: Text("监听地址"),
        pid: Text("PID"), mode: Text(isManagement ? "协议族" : (compact ? "" : "权限")),
        favorite: Image(systemName: "star"),
        trailing: Text(isManagement ? "" : "收藏").font(.system(size: 11)),
        horizontalPadding: isManagement ? 12 : 5
      )
      .font(.system(size: 12)).foregroundStyle(palette.muted)
      .frame(height: isManagement ? 54 : (compact ? 25 : 32))
      .padding(.horizontal, isManagement ? 8 : 18)
      .accessibilityHidden(true)
      DevPilotSettingsDivider().padding(.horizontal, isManagement ? 0 : 18)
      if model.rows.isEmpty && model.inactiveFavorites.isEmpty {
        Text(emptyText)
          .font(.system(size: 13)).foregroundStyle(palette.sub)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityIdentifier("devpilot.ports.empty")
      } else {
        portList
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(isManagement ? palette.panel : .clear, in: RoundedRectangle(cornerRadius: 13))
    .overlay {
      if isManagement {
        RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator).allowsHitTesting(false)
      }
    }
  }

  private var portList: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(model.inactiveFavorites) { favorite in
            HStack(spacing: 10) {
              Image(systemName: "star.fill").foregroundStyle(palette.warning)
              Text(String(favorite.port)).font(
                .system(size: 13, weight: .semibold, design: .monospaced))
              Spacer()
              Text(favorite.presence == .notListening ? "未监听" : "状态未知")
                .font(.system(size: 12)).foregroundStyle(palette.sub)
              Button("移除收藏") { model.toggleFavorite(favorite.port) }.buttonStyle(.borderless)
            }
            .padding(.horizontal, isManagement ? 8 : 10).frame(minHeight: rowHeight)
            .accessibilityIdentifier("devpilot.ports.favorite.\(favorite.port)")
            .id(ScrollTarget.favorite(favorite.port))
          }
          ForEach(model.rows) { row in
            portRow(row).id(ScrollTarget.row(row.id))
          }
        }
        .scrollTargetLayout().padding(.horizontal, isManagement ? 8 : 13)
      }
      .scrollPosition(id: $scrollTarget)
      .scrollBounceBehavior(.basedOnSize)
      .task(id: model.selectedRow?.id) {
        await Task.yield()
        ensureExpandedMenuRowVisible(with: proxy)
      }
    }
  }

  private func ensureExpandedMenuRowVisible(with proxy: ScrollViewProxy) {
    guard !isManagement, !hasInspector, model.occupantPort == nil,
      let selected = model.selectedRow,
      let index = model.rows.firstIndex(where: { $0.id == selected.id || model.isSelected($0) }),
      index >= 2
    else { return }
    let anchorTarget = ScrollTarget.row(model.rows[index - 1].id)
    scrollTarget = anchorTarget
    proxy.scrollTo(anchorTarget, anchor: .top)
  }

  private func portRow(_ row: PortRow) -> some View {
    let selected = model.isSelected(row)
    let favorite = model.settings.favorites.contains(row.port)
    let detailID = "devpilot.ports.details.\(row.pid).\(row.port)"
    let status = model.rowStatus(for: row)
    let conflictTitle = conflictTitle(for: row)
    let conflict =
      model.occupantPort == row.port || conflictingPorts.contains(row.port) || conflictTitle != nil
    let favoriteButton = Button {
      model.toggleFavorite(row.port)
    } label: {
      Image(systemName: favorite ? "star.fill" : "star")
        .foregroundStyle(favorite ? palette.warning : palette.muted)
        .frame(width: 32, height: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(favorite ? "移除收藏端口 \(String(row.port))" : "收藏端口 \(String(row.port))")
    return VStack(spacing: 0) {
      portColumns(
        port: HStack(spacing: 4) {
          Text(String(row.port)).font(
            .system(size: isManagement ? 15 : 13.6, weight: .semibold, design: .monospaced))
          if conflict {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
              .accessibilityHidden(true)
          }
        }
        .foregroundStyle(conflict ? palette.warning : selected ? palette.accent : palette.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(conflict ? "端口 \(String(row.port))，有冲突" : String(row.port)),
        process: Button {
          select(row, selected: selected)
        } label: {
          Text(row.processName).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(
              Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("进程 \(row.processName)，PID \(row.pid)"),
        address: Text(row.sockets.first?.address ?? "—").monospacedDigit().foregroundStyle(
          palette.sub),
        pid: Text(String(row.pid)).monospacedDigit().foregroundStyle(palette.sub),
        mode: portMode(row, status: status),
        favorite: favoriteButton,
        trailing: HStack(spacing: compact ? 0 : 3) {
          if !isManagement { favoriteButton }
          detailButton(row, selected: selected, identifier: detailID)
        },
        horizontalPadding: isManagement ? 12 : 10
      )
      .font(.system(size: 12)).lineLimit(1)
      .frame(height: rowHeight)
      .background {
        if selected {
          RoundedRectangle(cornerRadius: isManagement ? 9 : 8)
            .fill(palette.selection)
            .overlay {
              RoundedRectangle(cornerRadius: isManagement ? 9 : 8)
                .strokeBorder(palette.primary.opacity(isManagement ? 0.30 : 0.18))
            }
            .padding(.vertical, isManagement ? 3.5 : 0.5)
            .allowsHitTesting(false)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("devpilot.ports.row.\(row.pid).\(row.port)")

      if selected, !hasInspector, !isManagement || showsInspector,
        let detail = model.selectedRow
      {
        PortDetailsSheet(
          row: detail, model: model, management: false,
          condensesProcessMetadata: presentation == .menu,
          conflictTitle: isManagement ? conflictTitle : nil
        )
        .padding(.horizontal, isManagement ? 0 : 3)
        .padding(.top, 7).padding(.bottom, 10)
      }
      if !(selected && !hasInspector && !isManagement) {
        DevPilotSettingsDivider().opacity(0.55).padding(.horizontal, isManagement ? 0 : 8)
      }
    }
  }

  private func conflictTitle(for row: PortRow) -> String? {
    if let services = conflictingServices[row.port], !services.isEmpty {
      return "\(services.joined(separator: "、")) 端口冲突"
    }
    return model.occupantPort == row.port ? "端口 \(String(row.port)) 冲突" : nil
  }

  private func detailButton(_ row: PortRow, selected: Bool, identifier: String) -> some View {
    Button {
      select(row, selected: selected)
    } label: {
      Image(systemName: selected && !hasInspector ? "chevron.down" : "chevron.right")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(selected ? palette.accent : palette.muted)
        .frame(width: 28, height: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(selected ? "收起详情" : "查看详情")
    .accessibilityIdentifier(identifier)
    .accessibilityAddTraits(selected ? [.isSelected] : [])
  }

  private func select(_ row: PortRow, selected: Bool) {
    if selected && showsInspector {
      model.closeDetails()
    } else {
      showsInspector = true
      model.showDetails(for: row)
    }
  }

  @ViewBuilder private func portMode(_ row: PortRow, status: String) -> some View {
    if isManagement {
      Text(
        Set(row.sockets.map { $0.family == .ipv4 ? "IPv4" : "IPv6" }).sorted().joined(
          separator: " · ")
      )
      .foregroundStyle(palette.muted)
      .help(status)
    } else {
      let canAct = model.canAct(on: row)
      let label = canAct ? "可核验" : "只读"
      if compact {
        Image(systemName: canAct ? "shield.lefthalf.filled" : "lock")
          .foregroundStyle(palette.muted).help(status).accessibilityLabel(status)
      } else {
        Text(label).foregroundStyle(palette.sub).help(status).accessibilityLabel(status)
      }
    }
  }

  private func portColumns<
    Port: View, Name: View, Address: View, PID: View, Mode: View, Favorite: View, Tail: View
  >(
    port: Port, process: Name, address: Address, pid: PID, mode: Mode, favorite: Favorite,
    trailing: Tail, horizontalPadding: CGFloat? = nil
  ) -> some View {
    HStack(spacing: 8) {
      if isManagement { favorite.frame(width: 32) }
      port.frame(width: isManagement ? 70 : (compact ? 59 : 72), alignment: .leading)
      process.frame(maxWidth: .infinity, alignment: .leading)
      if isManagement && width >= 530 { address.frame(maxWidth: .infinity, alignment: .leading) }
      pid.frame(width: isManagement ? 84 : (compact ? 62 : 79), alignment: .leading)
      mode.frame(width: isManagement ? 55 : (compact ? 22 : 42), alignment: .leading)
      trailing.frame(
        width: isManagement ? 28 : (compact ? 62 : 64), alignment: isManagement ? .center : .leading
      )
    }
    .padding(.horizontal, horizontalPadding ?? (isManagement ? 12 : 5))
  }

  private var inspector: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("进程详情").font(.system(size: 15, weight: .semibold))
        Spacer()
        Button {
          showsInspector = false
        } label: {
          Image(systemName: "sidebar.right")
        }
        .buttonStyle(DevPilotButtonStyle())
        .help("隐藏进程详情").accessibilityLabel("隐藏进程详情")
      }
      .frame(height: 35)
      .padding(.bottom, 22)
      if let row = model.selectedRow {
        ScrollView {
          PortDetailsSheet(
            row: row, model: model, management: true, conflictTitle: conflictTitle(for: row))
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
      } else {
        Text("请选择一条监听记录").font(.system(size: 13)).foregroundStyle(palette.muted)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
      }
    }
    .frame(maxHeight: .infinity)
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let actionMessage = model.actionMessage {
        Text(actionMessage).font(.system(size: 11)).foregroundStyle(palette.sub)
          .lineLimit(3).accessibilityIdentifier("devpilot.ports.actionMessage")
      }
      HStack {
        Label("仅显示可见的 TCP 监听", systemImage: "info.circle")
          .font(.system(size: 11)).foregroundStyle(palette.muted)
          .help("仅显示当前权限可见的 TCP LISTEN；我的进程不表示由 DevPilot 创建。")
          .accessibilityLabel("仅显示当前权限可见的 TCP LISTEN；我的进程不表示由 DevPilot 创建。")
        if model.isPreparing { ProgressView().controlSize(.mini).accessibilityLabel("正在核对目标") }
        if model.isActing { ProgressView().controlSize(.mini).accessibilityLabel("正在执行已确认操作") }
        Spacer(minLength: 0)
        CheckedTime(date: model.snapshot?.result.observedAt)
      }
      .frame(minHeight: isManagement ? 49 : 23)
    }
  }

  private var emptyText: String {
    guard let snapshot = model.snapshot else {
      return model.isRefreshing ? "正在读取监听端口…" : "点击刷新读取监听端口"
    }
    guard snapshot.result.isReady, !snapshot.isStale else {
      return "当前没有可展示的结果；端口是否空闲尚未确认。"
    }
    return model.query.isEmpty && model.filter == .all ? "当前可见范围未发现监听端口" : "没有匹配的监听端口"
  }
}

struct PortNetworkGlyph: View {
  var body: some View {
    GeometryReader { proxy in
      let scale = min(proxy.size.width, proxy.size.height) / 24
      Path { path in
        path.addRoundedRect(
          in: CGRect(x: 2, y: 16, width: 6, height: 6), cornerSize: CGSize(width: 1, height: 1))
        path.addRoundedRect(
          in: CGRect(x: 9, y: 2, width: 6, height: 6), cornerSize: CGSize(width: 1, height: 1))
        path.addRoundedRect(
          in: CGRect(x: 16, y: 16, width: 6, height: 6), cornerSize: CGSize(width: 1, height: 1))
        path.move(to: CGPoint(x: 5, y: 16))
        path.addLine(to: CGPoint(x: 5, y: 13))
        path.addQuadCurve(to: CGPoint(x: 6, y: 12), control: CGPoint(x: 5, y: 12))
        path.addLine(to: CGPoint(x: 18, y: 12))
        path.addQuadCurve(to: CGPoint(x: 19, y: 13), control: CGPoint(x: 19, y: 12))
        path.addLine(to: CGPoint(x: 19, y: 16))
        path.move(to: CGPoint(x: 12, y: 12))
        path.addLine(to: CGPoint(x: 12, y: 8))
      }
      .applying(CGAffineTransform(scaleX: scale, y: scale))
      .stroke(style: StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round))
    }
    .accessibilityHidden(true)
  }
}

private struct PortMenuIconButtonStyle: ButtonStyle {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  let width: CGFloat
  let height: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13.5, weight: .medium))
      .frame(width: width, height: height)
      .foregroundStyle(palette.text)
      .background {
        ZStack {
          RoundedRectangle(cornerRadius: 8).fill(
            palette.panel.opacity(configuration.isPressed ? 0.78 : 1))
          if !palette.isLight {
            RoundedRectangle(cornerRadius: 8).fill(
              LinearGradient(
                colors: [.white.opacity(0.06), .white.opacity(0.02)], startPoint: .top,
                endPoint: .bottom))
          }
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .opacity(isEnabled ? 1 : 0.46)
      .contentShape(RoundedRectangle(cornerRadius: 8))
  }
}

private struct PortMenuActionButtonStyle: ButtonStyle {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .medium))
      .padding(.horizontal, 12)
      .frame(height: 29)
      .foregroundStyle(palette.text)
      .background {
        ZStack {
          RoundedRectangle(cornerRadius: 8).fill(
            palette.panel.opacity(configuration.isPressed ? 0.78 : 1))
          if !palette.isLight {
            RoundedRectangle(cornerRadius: 8).fill(
              LinearGradient(
                colors: [.white.opacity(0.06), .white.opacity(0.02)], startPoint: .top,
                endPoint: .bottom))
          }
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .opacity(isEnabled ? 1 : 0.46)
      .contentShape(RoundedRectangle(cornerRadius: 8))
  }
}

private struct PortDetailsSheet: View {
  @Environment(\.devPilotPalette) private var palette
  let row: PortRow
  @ObservedObject var model: PortsViewModel
  let management: Bool
  var condensesProcessMetadata = false
  var conflictTitle: String?
  @State private var showsMoreProcessInfo = false

  var body: some View {
    if condensesProcessMetadata {
      menuBody
    } else {
      fullBody
    }
  }

  private var menuBody: some View {
    let isConflict = model.occupantPort == row.port
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text("监听详情")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(isConflict ? palette.warning : palette.text)
        Spacer(minLength: 0)
        if !model.canAct(on: row) {
          Label("只读", systemImage: "lock")
            .font(.system(size: 11.5)).foregroundStyle(palette.sub)
            .padding(.horizontal, 8).frame(height: 23)
            .background(palette.sub.opacity(0.115), in: RoundedRectangle(cornerRadius: 7))
            .help(model.rowStatus(for: row))
        }
        Button(action: model.closeDetails) {
          Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
            .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).foregroundStyle(palette.muted)
        .help("返回列表").accessibilityLabel("返回列表")
        .accessibilityIdentifier("devpilot.ports.details.back")
      }
      .frame(height: 24)
      VStack(alignment: .leading, spacing: 7) {
        ForEach(row.sockets, id: \.self) { socket in
          detailValue("监听地址", socket.endpoint)
          detailValue("地址族", socket.family == .ipv4 ? "IPv4" : "IPv6")
        }
        detailValue("所属用户", row.uid == getuid() ? "当前用户 · UID \(row.uid)" : "UID \(row.uid)")
      }
      .padding(.top, 9)
      if isConflict {
        DevPilotSettingsDivider().padding(.top, 16)
        Label(model.rowStatus(for: row), systemImage: "shield")
          .font(.system(size: 12))
          .foregroundStyle(palette.warning)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 18)
        Text("仅凭端口号无法确认进程归属，当前按权限规则查看。")
          .font(.system(size: 12))
          .foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)
      } else {
        Label(model.rowStatus(for: row), systemImage: "shield")
          .font(.system(size: 11.5))
          .foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 6)
      }
      menuActions
        .padding(.top, isConflict ? 28 : 10)
      if model.canAct(on: row) {
        lifecycleAction
          .padding(.top, 8)
      }
      if model.isLoadingDetails {
        ProgressView("读取进程详情…").controlSize(.small).padding(.top, 8)
      }
      if showsMoreProcessInfo {
        VStack(alignment: .leading, spacing: 8) {
          DevPilotSettingsDivider()
          detailValue("端口 / PID", "\(String(row.port)) · \(String(row.pid))")
          detailValue("进程", row.processName)
          ForEach(row.sockets, id: \.self) { socket in
            detailValue("文件描述符", socket.fileDescriptor)
          }
          processDetails
        }
        .font(.system(size: 12)).foregroundStyle(palette.sub)
        .padding(.top, 10)
      }
      if let message = model.detailsMessage {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.system(size: 12)).foregroundStyle(palette.warning)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 11)
    .padding(.bottom, isConflict ? 15 : 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12).strokeBorder(palette.separator).allowsHitTesting(false)
    }
    .accessibilityIdentifier("devpilot.ports.details")
  }

  private var menuActions: some View {
    HStack(spacing: 10) {
      Menu {
        Button("复制端口") { model.copyPort(row.port) }
        Button("复制 PID") { model.copyPID(row.pid) }
      } label: {
        Label("复制信息", systemImage: "document.on.document")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(palette.text)
      }
      .menuStyle(.borderlessButton)
      .tint(palette.text)
      .fixedSize()
      .padding(.horizontal, 10)
      .frame(minWidth: 114, minHeight: 29)
      .background {
        ZStack {
          RoundedRectangle(cornerRadius: 8).fill(palette.panel)
          if !palette.isLight {
            RoundedRectangle(cornerRadius: 8).fill(
              LinearGradient(
                colors: [.white.opacity(0.06), .white.opacity(0.02)], startPoint: .top,
                endPoint: .bottom))
          }
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      Button {
        model.openDirectory()
      } label: {
        Label("打开工作目录", systemImage: "folder")
      }
      .buttonStyle(PortMenuActionButtonStyle())
      .disabled(model.detailsResult?.workingDirectoryURL == nil)
      .accessibilityIdentifier("devpilot.ports.details.openDirectory")
      Spacer(minLength: 0)
      Button {
        showsMoreProcessInfo.toggle()
      } label: {
        HStack(spacing: 3) {
          Text(showsMoreProcessInfo ? "收起" : "更多信息")
          Image(systemName: showsMoreProcessInfo ? "chevron.up" : "chevron.down")
            .font(.system(size: 9, weight: .semibold))
        }
        .font(.system(size: 11.5)).foregroundStyle(palette.muted)
        .frame(minHeight: 28).contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(showsMoreProcessInfo ? "收起更多进程信息" : "展开更多进程信息")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var fullBody: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        if management { ServiceIcon(symbol: "terminal", tint: .teal, size: 40, filled: true) }
        VStack(alignment: .leading, spacing: 4) {
          Text(management ? row.processName : "监听详情")
            .font(.system(size: management ? 17 : 14, weight: .semibold))
          Text("端口 \(String(row.port)) · PID \(String(row.pid))")
            .font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.sub)
        }
        Spacer(minLength: 0)
        if !model.canAct(on: row) {
          let tint = conflictTitle == nil ? palette.sub : palette.warning
          Label("只读", systemImage: "lock")
            .font(.system(size: 11)).foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(
              conflictTitle == nil ? palette.raised : tint.opacity(0.115),
              in: RoundedRectangle(cornerRadius: 6))
        }
        Button(action: model.closeDetails) {
          Image(systemName: "xmark").frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless).foregroundStyle(palette.muted)
        .help("返回列表").accessibilityLabel("返回列表")
        .accessibilityIdentifier("devpilot.ports.details.back")
      }
      if let conflictTitle {
        conflictMetadata
        conflictNotice(conflictTitle)
      } else {
        DevPilotSettingsDivider()
        ForEach(row.sockets, id: \.self) { socket in
          detailValue("监听地址", socket.endpoint)
          detailValue("地址族", socket.family == .ipv4 ? "IPv4" : "IPv6")
          if management { detailValue("文件描述符", socket.fileDescriptor) }
        }
        detailValue("所属用户", row.uid == getuid() ? "当前用户 · UID \(row.uid)" : "UID \(row.uid)")
        protectionStatus
      }
      actions
      lifecycleAction
      if conflictTitle != nil { protectionStatus }
      if model.isLoadingDetails { ProgressView("读取进程详情…").controlSize(.small) }
      if !management {
        detailValue("进程", row.processName)
        if conflictTitle == nil {
          ForEach(row.sockets, id: \.self) { socket in
            detailValue("文件描述符", socket.fileDescriptor)
          }
        }
      }
      processDetails
      if let message = model.detailsMessage {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.system(size: 12)).foregroundStyle(palette.warning)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(management ? 16 : 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay {
      RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator).allowsHitTesting(false)
    }
    .accessibilityIdentifier("devpilot.ports.details")
  }

  private var protectionStatus: some View {
    VStack(alignment: .leading, spacing: 10) {
      DevPilotSettingsDivider()
      Label(model.rowStatus(for: row), systemImage: "shield")
        .font(.system(size: 12)).foregroundStyle(palette.sub)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var conflictMetadata: some View {
    VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsDivider()
      ForEach(row.sockets, id: \.self) { socket in
        detailValue("监听地址", socket.endpoint).frame(minHeight: 38)
        DevPilotSettingsDivider()
        detailValue("协议族", socket.family == .ipv4 ? "IPv4" : "IPv6").frame(minHeight: 38)
        DevPilotSettingsDivider()
      }
      detailValue("UID", String(row.uid)).frame(minHeight: 38)
      DevPilotSettingsDivider()
      ForEach(row.sockets, id: \.self) { socket in
        detailValue("文件描述符", socket.fileDescriptor).frame(minHeight: 38)
        DevPilotSettingsDivider()
      }
      detailValue("冲突服务归属", "未核验", valueColor: palette.warning).frame(minHeight: 38)
    }
    .padding(.top, 12)
  }

  private func conflictNotice(_ title: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 16)).foregroundStyle(palette.warning).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.warning)
        Text("仅凭端口号无法确认服务归属。")
          .font(.system(size: 12)).foregroundStyle(palette.sub)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(12)
    .frame(maxWidth: .infinity, minHeight: 65, alignment: .leading)
    .background(palette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
    .overlay {
      RoundedRectangle(cornerRadius: 11).strokeBorder(palette.warning.opacity(0.2))
        .allowsHitTesting(false)
    }
    .accessibilityIdentifier("devpilot.ports.details.serviceConflict")
  }

  @ViewBuilder private var processDetails: some View {
    if let details = model.detailsResult, let identity = details.identity {
      detailValue("启动于", identity.startedAt.formatted(date: .numeric, time: .standard))
      detailValue("父 PID", details.parentPID.map(String.init) ?? "未知")
      detailValue(
        "实际 UID / 有效 UID",
        "\(details.realUID.map(String.init) ?? "未知") / \(details.effectiveUID.map(String.init) ?? "未知")"
      )
      detailPath("可执行文件", identity.executableURL.path)
      if let directory = details.workingDirectoryURL {
        detailPath("工作目录", directory.path)
      } else {
        Text("工作目录不可用").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
      if !model.argumentsExpanded {
        Button("查看隐藏参数摘要", action: model.showArguments)
          .buttonStyle(.borderless).foregroundStyle(palette.accent)
          .accessibilityIdentifier("devpilot.ports.details.arguments")
      } else if details.arguments.state == .redacted {
        Text("\(String(details.arguments.argumentCount ?? 0)) 个参数；全部值已隐藏。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        Text(details.arguments.displayText ?? "参数已隐藏")
          .font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.sub)
      } else {
        Text("参数摘要不可用").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
    }
  }

  private var actions: some View {
    HStack(spacing: 7) {
      Menu {
        Button("复制端口") { model.copyPort(row.port) }
        Button("复制 PID") { model.copyPID(row.pid) }
      } label: {
        Label("复制信息", systemImage: "document.on.document")
      }.fixedSize()
      Button {
        model.openDirectory()
      } label: {
        Label("打开工作目录", systemImage: "folder")
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(model.detailsResult?.workingDirectoryURL == nil)
      .accessibilityIdentifier("devpilot.ports.details.openDirectory")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var lifecycleAction: some View {
    if model.canAct(on: row) {
      Button(model.actionTitle(for: row)) { model.prepare(row: row) }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.ports.terminate.\(row.pid).\(row.port)")
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func detailValue(_ label: String, _ value: String, valueColor: Color? = nil) -> some View
  {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(label).foregroundStyle(palette.muted)
      Spacer(minLength: 0)
      Text(value).foregroundStyle(valueColor ?? palette.text)
        .monospacedDigit().textSelection(.enabled).multilineTextAlignment(.trailing)
    }
    .font(.system(size: 12))
  }

  private func detailPath(_ label: String, _ path: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
      Text(path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct PortConfirmationOverlay: View {
  @Environment(\.devPilotPalette) private var palette
  let confirmation: PortActionConfirmation
  let onCancel: () -> Void
  let onConfirm: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(confirmation.action == .serviceStop ? "停止已核验服务？" : "结束此进程？")
        .font(.system(size: 18, weight: .semibold))
      ScrollView {
        VStack(alignment: .leading, spacing: 7) {
          Text("\(confirmation.processName) · PID \(String(confirmation.pid))")
          Text(confirmation.executableURL.path).font(.system(size: 10, design: .monospaced))
          if let directory = confirmation.workingDirectory {
            Text("目录：\(directory.path)").font(DevPilotTypography.rowSubtitle)
          }
          Text("影响端口：\(confirmation.ports.map(String.init).joined(separator: ", "))")
          ForEach(confirmation.sockets, id: \.self) { socket in
            Text(
              "PID \(String(socket.pid)) · FD \(socket.fileDescriptor) · \(socket.endpoint) · \(socket.family.rawValue)"
            )
            .font(.system(size: 10, design: .monospaced))
          }
          Text("包含当前筛选隐藏的端点。确认后再次核对身份；30 秒后失效。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(maxHeight: 220)
      DevPilotSettingsDivider()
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
    .padding(19).frame(maxWidth: 420)
    .foregroundStyle(palette.text)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 18))
    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(palette.separator) }
    .padding(12)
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
