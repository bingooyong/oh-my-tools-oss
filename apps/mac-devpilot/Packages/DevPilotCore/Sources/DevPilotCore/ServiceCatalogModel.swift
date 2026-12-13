import Combine
import Foundation

/// A configuration change publishes definitions only. Operations use immutable snapshots and
/// independent per-service tasks; closing a menu never cancels an explicit user operation.
@MainActor
public final class ServiceCatalogModel: ObservableObject {
  @Published public private(set) var configuration: DevPilotConfiguration?
  @Published public private(set) var unsupportedServices: [UnsupportedServiceSummary] = []
  @Published public private(set) var revision = "unloaded"
  @Published public private(set) var isReadOnly = true
  @Published public private(set) var isLoading = false
  @Published public private(set) var errorMessage: String?
  @Published public private(set) var observations: [String: CatalogServiceObservation] = [:]
  @Published public private(set) var busyServiceIDs: Set<String> = []
  @Published public private(set) var trustedServiceIDs: Set<String> = []
  @Published public private(set) var pendingStop: CatalogStopProposal?
  @Published public private(set) var stopConfirmationOwner: UUID?
  @Published public private(set) var operationMessages: [String: String] = [:]
  public let uiPreferences: ServiceCatalogPreferencesStore
  public var services: [ServiceDefinition] { configuration?.services ?? [] }
  /// The shared confirmation store used by App surfaces when one is supplied.
  public var confirmationStoreForUI: ConfirmationArbiterStore? { confirmationStore }
  public private(set) var activeSnapshot: ConfigSnapshot?

  private let repository: ConfigRepository?
  private let runtime: any ServiceCatalogControlling
  private let confirmationStore: ConfirmationArbiterStore?
  private let legacy: MaintenancePreferences?
  private var operations: [String: Task<Void, Never>] = [:]
  private var refreshes: [String: UUID] = [:]
  private var generation: UInt64 = 0
  private var appliedObservationSequence: UInt64 = 0
  private var didLoad = false
  private var loadWaiters: [CheckedContinuation<Void, Never>] = []
  private var didStart = false
  private var pendingSnapshot: ConfigSnapshot?
  private var stopPreparation: (id: UUID, serviceID: String)?
  private var preferenceSubscription: AnyCancellable?

  public init(
    repository: ConfigRepository?, preferences: ServiceCatalogPreferencesStore,
    runtime: any ServiceCatalogControlling = UnavailableServiceCatalogRuntime(),
    confirmationStore: ConfirmationArbiterStore? = nil,
    legacy: MaintenancePreferences? = nil
  ) {
    self.repository = repository
    self.uiPreferences = preferences
    self.runtime = runtime
    self.confirmationStore = confirmationStore
    self.legacy = legacy
    preferenceSubscription = preferences.objectWillChange.sink { [weak self] _ in
      self?.objectWillChange.send()
    }
  }

  public var visibleServices: [ServiceDefinition] {
    let preferences = uiPreferences.isReadOnly ? [:] : uiPreferences.values
    return services.filter { (preferences[$0.id] ?? ServiceCatalogPreferences()).visible }.sorted {
      left, right in
      let lhs = preferences[left.id] ?? ServiceCatalogPreferences()
      let rhs = preferences[right.id] ?? ServiceCatalogPreferences()
      if lhs.favorite != rhs.favorite { return lhs.favorite }
      if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
      let comparison = left.name.localizedStandardCompare(right.name)
      return comparison == .orderedSame ? left.id < right.id : comparison == .orderedAscending
    }
  }

  public func load() async {
    if isLoading {
      await withCheckedContinuation { loadWaiters.append($0) }
      return
    }
    guard !didLoad else { return }
    isLoading = true
    defer {
      isLoading = false
      didLoad = true
      let waiters = loadWaiters
      loadWaiters = []
      for waiter in waiters { waiter.resume() }
    }
    guard let repository else {
      errorMessage = "配置目录不可用，请检查应用支持目录的权限。"
      return
    }
    var state = await repository.load()
    if state.isMissing, let legacy {
      do {
        let plan = try ServiceCatalogMigration.makePlan(legacy: legacy)
        state = try await repository.initializeIfMissing(plan.configuration)
        // Another writer may have installed a different catalog while migration was prepared.
        if state.activeSnapshot?.configuration == plan.configuration {
          try uiPreferences.migrateIfMissing(plan.preferences)
        }
      } catch {
        await apply(state)
        errorMessage = Self.message(error)
        return
      }
    }
    await apply(state)
  }

  public func reload() async {
    guard let repository else { return }
    if !didLoad {
      await load()
      return
    }
    uiPreferences.reload()
    await apply(await repository.load())
  }

  /// Owned by the App, independent from Settings/menu visibility. No probes or actions here.
  public func watchConfiguration() async {
    await load()
    while !Task.isCancelled {
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      await reload()
    }
  }

  public func save(_ definition: ServiceDefinition, expectedRevision: String) async throws {
    guard let repository, let configuration, !isReadOnly else {
      throw ConfigRepositoryError.readOnly
    }
    var updated = configuration.services
    if let index = updated.firstIndex(where: { $0.id == definition.id }) {
      updated[index] = definition
    } else {
      updated.append(definition)
    }
    await apply(
      try await repository.save(
        replacingServices(updated, in: configuration), expectedRevision: expectedRevision))
  }

  public func remove(serviceID: String, expectedRevision: String) async throws {
    guard let repository, let configuration, !isReadOnly else {
      throw ConfigRepositoryError.readOnly
    }
    await apply(
      try await repository.save(
        replacingServices(configuration.services.filter { $0.id != serviceID }, in: configuration),
        expectedRevision: expectedRevision))
  }

  public func importConfiguration(_ data: Data, expectedRevision: String) async throws {
    guard let repository else { throw ConfigRepositoryError.readOnly }
    guard revision == expectedRevision else { throw ConfigRepositoryError.conflict }
    await apply(try await repository.importConfiguration(data, expectedRevision: expectedRevision))
  }

  public func exportConfiguration() async throws -> Data {
    guard let repository else { throw ConfigRepositoryError.readOnly }
    return try await repository.exportConfiguration()
  }

  public func approve(serviceID: String, expectedRevision: String) async {
    guard let repository, !isReadOnly else { return }
    do {
      guard revision == expectedRevision else { throw ConfigRepositoryError.conflict }
      try await repository.approve(serviceID: serviceID, expectedRevision: expectedRevision)
      await reload()
    } catch { errorMessage = Self.message(error) }
  }

  public func preference(for serviceID: String) -> ServiceCatalogPreferences {
    uiPreferences.preference(for: serviceID)
  }

  public func setPreference(_ value: ServiceCatalogPreferences, for serviceID: String) throws {
    var values = uiPreferences.values
    values[serviceID] = value
    try uiPreferences.save(values, expectedRevision: uiPreferences.revision)
  }

  public func refresh(serviceID: String) {
    Task { await refreshService(serviceID) }
  }

  public func pollWhileVisible() async {
    await load()
    while !Task.isCancelled {
      // Bound simultaneous process queries even for a large catalog.
      let ids = visibleServices.filter(\.enabled).map(\.id)
      for offset in stride(from: 0, to: ids.count, by: 4) {
        if Task.isCancelled { return }
        let batch = Array(ids[offset..<min(offset + 4, ids.count)])
        await withTaskGroup(of: Void.self) { group in
          for id in batch { group.addTask { await self.refreshService(id) } }
        }
      }
      do { try await Task.sleep(for: .seconds(configuration?.settings.refreshSeconds ?? 10)) } catch
      { return }
    }
  }

  @discardableResult public func start(serviceID: String) -> Task<Void, Never>? {
    guard let repository, let snapshot = activeSnapshot,
      let service = snapshot.configuration.services.first(where: { $0.id == serviceID }),
      service.enabled, !busyServiceIDs.contains(serviceID)
    else { return nil }
    busyServiceIDs.insert(serviceID)
    generation &+= 1
    let expected = revision
    let task = Task {
      defer { release(serviceID) }
      guard await repository.isTrusted(serviceID: serviceID, expectedRevision: expected),
        revision == expected, activeSnapshot?.digest == snapshot.digest
      else {
        operationMessages[serviceID] = "请先在服务设置中检查并信任当前配置。"
        return
      }
      let result = await runtime.start(service: service, snapshot: snapshot)
      if activeSnapshot?.digest == snapshot.digest { operationMessages[serviceID] = result.message }
      await refreshAfterOperation(service, snapshot: snapshot)
    }
    operations[serviceID] = task
    return task
  }

  @discardableResult public func prepareStop(serviceID: String, owner: UUID? = nil) -> Task<
    Void, Never
  >? {
    guard let snapshot = activeSnapshot, pendingStop == nil, stopPreparation == nil,
      confirmationStore.map({ $0.activeProposal == nil }) ?? true,
      let service = snapshot.configuration.services.first(where: { $0.id == serviceID }),
      service.enabled, !busyServiceIDs.contains(serviceID)
    else { return nil }
    let requestID = UUID()
    stopPreparation = (requestID, serviceID)
    stopConfirmationOwner = owner
    busyServiceIDs.insert(serviceID)
    generation &+= 1
    let task = Task {
      do {
        let proposal = try await runtime.prepareStop(service: service, snapshot: snapshot)
        guard stopPreparation?.id == requestID, activeSnapshot?.digest == snapshot.digest,
          pendingStop == nil
        else {
          await runtime.cancelStop(proposal)
          release(serviceID)
          return
        }
        if let confirmationStore {
          do {
            _ = try confirmationStore.present(
              owner: "service", proposal: proposal.message, at: Date(), id: proposal.id)
          } catch {
            await runtime.cancelStop(proposal)
            release(serviceID)
            operationMessages[serviceID] = "已有确认正在处理，请完成或取消后重试。"
            stopPreparation = nil
            stopConfirmationOwner = nil
            return
          }
        }
        stopPreparation = nil
        pendingSnapshot = snapshot
        pendingStop = proposal
        operations[serviceID] = nil
      } catch {
        if stopPreparation?.id == requestID {
          stopPreparation = nil
          stopConfirmationOwner = nil
          operationMessages[serviceID] = Self.message(error)
        }
        release(serviceID)
      }
    }
    operations[serviceID] = task
    return task
  }

  @discardableResult public func confirmStop() -> Task<Void, Never>? {
    guard let proposal = pendingStop, let snapshot = pendingSnapshot,
      let service = snapshot.configuration.services.first(where: { $0.id == proposal.serviceID })
    else { return nil }
    if let confirmationStore {
      guard confirmationStore.activeProposal?.id == proposal.id,
        confirmationStore.activeProposal?.owner == "service",
        (try? confirmationStore.approve(proposalID: proposal.id, input: .button)) != nil
      else { return nil }
    }
    pendingStop = nil
    pendingSnapshot = nil
    stopConfirmationOwner = nil
    generation &+= 1
    let expected = revision
    let task = Task {
      defer { release(service.id) }
      if let repository { await apply(await repository.load()) }
      guard revision == expected, activeSnapshot?.digest == snapshot.digest,
        proposal.expiresAt > Date()
      else {
        await runtime.cancelStop(proposal)
        operationMessages[service.id] = "配置或确认已变化，请重新核验停止目标。"
        return
      }
      let result = await runtime.stop(proposal, service: service, snapshot: snapshot)
      if activeSnapshot?.digest == snapshot.digest {
        operationMessages[service.id] = result.message
      }
      await refreshAfterOperation(service, snapshot: snapshot)
    }
    operations[service.id] = task
    return task
  }

  /// UI surfaces can only submit or dismiss the confirmation they initiated.
  @discardableResult public func confirmStop(owner: UUID, proposalID: UUID) -> Task<Void, Never>? {
    guard stopConfirmationOwner == owner, pendingStop?.id == proposalID else { return nil }
    return confirmStop()
  }

  public func cancelStop(owner: UUID) {
    guard stopConfirmationOwner == owner else { return }
    cancelStop()
  }

  public func cancelStop() {
    // Invalidate in-flight preparation too. Its task will cancel any late proposal
    // and release the service after the bounded runtime query returns.
    stopPreparation = nil
    stopConfirmationOwner = nil
    guard let proposal = pendingStop else { return }
    if let confirmationStore, confirmationStore.activeProposal?.id == proposal.id,
      confirmationStore.activeProposal?.owner == "service"
    {
      try? confirmationStore.cancel(proposalID: proposal.id)
    }
    pendingStop = nil
    pendingSnapshot = nil
    release(proposal.serviceID)
    Task { await runtime.cancelStop(proposal) }
  }

  public func startup() async {
    guard !didStart else { return }
    didStart = true
    await load()
    // Capture opt-ins once. A later setting/import/save cannot join this startup batch.
    let candidates = services.filter { $0.enabled && preference(for: $0.id).autoStart }.map(\.id)
    let startupRevision = revision
    for id in candidates {
      guard revision == startupRevision else { return }
      guard trustedServiceIDs.contains(id) else { continue }
      await start(serviceID: id)?.value
    }
  }

  private func refreshService(_ serviceID: String) async {
    guard !Task.isCancelled, let snapshot = activeSnapshot,
      let service = snapshot.configuration.services.first(where: { $0.id == serviceID }),
      service.enabled, !busyServiceIDs.contains(serviceID), refreshes[serviceID] == nil
    else { return }
    let token = UUID()
    let currentGeneration = generation
    refreshes[serviceID] = token
    let result = await runtime.observe(service: service, snapshot: snapshot)
    if refreshes[serviceID] == token { refreshes[serviceID] = nil }
    guard !Task.isCancelled, currentGeneration == generation,
      !busyServiceIDs.contains(serviceID)
    else { return }
    observations[serviceID] = result
  }

  private func refreshAfterOperation(_ service: ServiceDefinition, snapshot: ConfigSnapshot) async {
    guard activeSnapshot?.digest == snapshot.digest else { return }
    let result = await runtime.observe(service: service, snapshot: snapshot)
    guard activeSnapshot?.digest == snapshot.digest else { return }
    observations[service.id] = result
  }

  private func release(_ serviceID: String) {
    busyServiceIDs.remove(serviceID)
    operations[serviceID] = nil
  }

  private func apply(_ state: ConfigRepositoryState) async {
    guard state.observationSequence >= appliedObservationSequence else { return }
    appliedObservationSequence = state.observationSequence
    let changed = state.revision != revision || state.isReadOnly != isReadOnly
    if changed {
      generation &+= 1
      cancelStop()
      refreshes = [:]
      observations = [:]
      operationMessages = [:]
      revision = state.revision
      configuration = state.snapshot?.configuration
      activeSnapshot = state.activeSnapshot
      isReadOnly = state.isReadOnly
      unsupportedServices = state.unsupportedServices
      // Publish authority revocation before any await; drivers invalidate their tokens too.
      await runtime.updateConfiguration(activeSnapshot)
    }
    guard state.observationSequence == appliedObservationSequence else { return }
    let nextError = state.diagnostic?.message ?? uiPreferences.error?.message
    if errorMessage != nextError { errorMessage = nextError }
    guard let repository, !isReadOnly else {
      if !trustedServiceIDs.isEmpty { trustedServiceIDs = [] }
      return
    }
    let expected = revision
    let trusted = await repository.trustedServiceIDs(expectedRevision: expected)
    if expected == revision, state.observationSequence == appliedObservationSequence,
      trustedServiceIDs != trusted
    {
      trustedServiceIDs = trusted
    }
  }

  private func replacingServices(_ services: [ServiceDefinition], in config: DevPilotConfiguration)
    -> DevPilotConfiguration
  {
    DevPilotConfiguration(
      schemaVersion: config.schemaVersion, settings: config.settings,
      toolPaths: config.toolPaths, services: services)
  }

  private static func message(_ error: Error) -> String {
    if let error = error as? ConfigRepositoryError { return error.message }
    if let error = error as? ServiceCatalogPreferencesError { return error.message }
    if let error = error as? DshLifecycleError { return error.message }
    return "操作未完成，请检查配置、服务状态与运行权限后重试。"
  }
}
