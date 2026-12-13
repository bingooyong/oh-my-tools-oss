import Combine
import DevPilotCore
import Foundation
import Testing

private enum CatalogModelCall: Equatable, Sendable {
  case configured(String?)
  case observed(String)
  case started(String)
  case prepared(String)
  case stopped(String)
  case cancelled(String)

  var isConfigurationUpdate: Bool {
    if case .configured = self { true } else { false }
  }
}

/// Deterministic gates exercise reentrancy without sleeps, real tools or listener processes.
private actor CatalogModelRuntimeSpy: ServiceCatalogControlling {
  private var recorded: [CatalogModelCall] = []
  private var waiters: [(CatalogModelCall, CheckedContinuation<Void, Never>)] = []
  private var heldStarts: Set<String> = []
  private var heldStops: Set<String> = []
  private var heldPreparations: Set<String> = []
  private var heldObservations: Set<String> = []
  private var preparationGates: [String: CheckedContinuation<Void, Never>] = [:]
  private var observationGates: [String: CheckedContinuation<Void, Never>] = [:]
  private var observationCounts: [String: Int] = [:]
  private var startGates: [String: CheckedContinuation<Void, Never>] = [:]
  private var stopGates: [String: CheckedContinuation<Void, Never>] = [:]
  private var updateGate: CheckedContinuation<Void, Never>?
  private var holdUpdate = false
  private var proposalExpiry = Date.distantFuture

  func calls() -> [CatalogModelCall] { recorded }
  func holdStart(_ id: String) { heldStarts.insert(id) }
  func holdStop(_ id: String) { heldStops.insert(id) }
  func holdPreparation(_ id: String) { heldPreparations.insert(id) }
  func holdNextObservation(_ id: String) { heldObservations.insert(id) }
  func releaseObservation(_ id: String) {
    heldObservations.remove(id)
    observationGates.removeValue(forKey: id)?.resume()
  }
  func observationCount(_ id: String) -> Int { observationCounts[id, default: 0] }
  func releasePreparation(_ id: String) {
    heldPreparations.remove(id)
    preparationGates.removeValue(forKey: id)?.resume()
  }
  func holdConfigurationUpdate() { holdUpdate = true }
  func expireProposals() { proposalExpiry = Date.distantPast }

  func wait(for call: CatalogModelCall) async {
    if recorded.contains(call) { return }
    await withCheckedContinuation { waiters.append((call, $0)) }
  }

  func releaseStart(_ id: String) {
    heldStarts.remove(id)
    startGates.removeValue(forKey: id)?.resume()
  }

  func releaseStop(_ id: String) {
    heldStops.remove(id)
    stopGates.removeValue(forKey: id)?.resume()
  }

  func releaseConfigurationUpdate() {
    holdUpdate = false
    updateGate?.resume()
    updateGate = nil
  }

  func updateConfiguration(_ snapshot: ConfigSnapshot?) async {
    record(.configured(snapshot?.digest.rawValue))
    if holdUpdate {
      holdUpdate = false
      await withCheckedContinuation { updateGate = $0 }
    }
  }

  func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    record(.observed(service.id))
    observationCounts[service.id, default: 0] += 1
    let count = observationCounts[service.id, default: 0]
    if heldObservations.remove(service.id) != nil {
      await withCheckedContinuation { observationGates[service.id] = $0 }
    }
    return CatalogServiceObservation(
      status: .running, message: "Synthetic observation \(count)")
  }

  func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async -> CatalogOperationOutcome
  {
    record(.started(service.id))
    if heldStarts.contains(service.id) {
      await withCheckedContinuation { startGates[service.id] = $0 }
    }
    return CatalogOperationOutcome(succeeded: true, message: "Synthetic start completed")
  }

  func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    record(.prepared(service.id))
    if heldPreparations.contains(service.id) {
      await withCheckedContinuation { preparationGates[service.id] = $0 }
    }
    return CatalogStopProposal(
      serviceID: service.id, message: "Synthetic stop", expiresAt: proposalExpiry)
  }

  func stop(_ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot)
    async -> CatalogOperationOutcome
  {
    record(.stopped(service.id))
    if heldStops.contains(service.id) {
      await withCheckedContinuation { stopGates[service.id] = $0 }
    }
    return CatalogOperationOutcome(succeeded: true, message: "Synthetic stop completed")
  }

  func cancelStop(_ proposal: CatalogStopProposal) async { record(.cancelled(proposal.serviceID)) }

  private func record(_ call: CatalogModelCall) {
    recorded.append(call)
    let ready = waiters.filter { $0.0 == call }
    waiters.removeAll { $0.0 == call }
    for (_, continuation) in ready { continuation.resume() }
  }
}

@MainActor
private struct CatalogModelFixture {
  let directory: URL
  let suite: String
  let defaults: UserDefaults
  let repository: ConfigRepository
  let runtime: CatalogModelRuntimeSpy
  let model: ServiceCatalogModel
  let first = ServiceCatalogRecipes.colima(id: "fixture.first", profile: "fixture-first")
  let second = ServiceCatalogRecipes.colima(id: "fixture.second", profile: "fixture-second")

  init() async throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-model-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    suite = "devpilot.catalog.model.tests." + UUID().uuidString
    defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    repository = try ConfigRepository(directory: directory)
    runtime = CatalogModelRuntimeSpy()
    model = ServiceCatalogModel(
      repository: repository, preferences: ServiceCatalogPreferencesStore(preferences: defaults),
      runtime: runtime)
    try await repository.initializeIfMissing(Self.configuration([first, second]))
  }

  func cleanup() {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: directory)
  }

  func renamed(_ definition: ServiceDefinition, name: String = "Renamed synthetic service")
    -> ServiceDefinition
  {
    ServiceDefinition(
      id: definition.id, name: name, enabled: definition.enabled, config: definition.config)
  }

  static func configuration(_ services: [ServiceDefinition]) -> DevPilotConfiguration {
    DevPilotConfiguration(
      schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: services)
  }
}

@Suite("Service catalog model", .timeLimit(.minutes(1)))
@MainActor
struct ServiceCatalogModelTests {
  @Test("unchanged reload is silent and never exposes a transient service order")
  func unchangedReloadIsSilentAndKeepsOrdering() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    try model.setPreference(.init(favorite: true, sortIndex: -4), for: fixture.second.id)
    let expected = [fixture.second.id, fixture.first.id]
    #expect(model.visibleServices.map(\.id) == expected)
    let initialCalls = await fixture.runtime.calls()
    var notifications = 0
    var observedOrders: [[String]] = []
    let subscription = model.objectWillChange.sink {
      notifications += 1
      observedOrders.append(model.visibleServices.map(\.id))
    }
    defer { subscription.cancel() }
    for _ in 0..<3 { await model.reload() }
    #expect(notifications == 0)
    #expect(observedOrders.allSatisfy { $0 == expected })
    #expect(model.visibleServices.map(\.id) == expected)
    #expect(await fixture.runtime.calls() == initialCalls)
  }

  @Test("an unchanged rejected configuration is silent and remains read-only")
  func unchangedReadOnlyReloadIsSilent() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let configURL = fixture.directory.appendingPathComponent(ConfigRepository.configurationFileName)
    let rejected = Data("schemaVersion: 999\nservices: []\n".utf8)
    try rejected.write(to: configURL)
    await model.reload()
    let diagnostic = model.errorMessage
    #expect(model.isReadOnly && model.activeSnapshot == nil && diagnostic != nil)
    var notifications = 0
    let subscription = model.objectWillChange.sink { notifications += 1 }
    defer { subscription.cancel() }
    for _ in 0..<3 { await model.reload() }
    #expect(notifications == 0)
    #expect(model.isReadOnly && model.errorMessage == diagnostic && model.trustedServiceIDs.isEmpty)
    #expect(try Data(contentsOf: configURL) == rejected)
  }

  @Test("trust changes without a config revision still publish exactly the changed set")
  func externalTrustChangePublishesWithoutConfigurationChange() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let revision = model.revision
    try await fixture.repository.approve(serviceID: fixture.first.id, expectedRevision: revision)
    var trustedSets: [Set<String>] = []
    let subscription = model.$trustedServiceIDs.dropFirst().sink { trustedSets.append($0) }
    defer { subscription.cancel() }
    await model.reload()
    await model.reload()
    #expect(model.revision == revision)
    #expect(trustedSets == [[fixture.first.id]])
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
  }

  @Test("the two-second watcher picks up an external fixture edit and revokes a stop proposal")
  func watcherPicksUpExternalEditAndInvalidatesConfirmation() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let prepared = try #require(model.prepareStop(serviceID: fixture.first.id))
    await prepared.value
    #expect(model.pendingStop != nil)
    let revision = model.revision
    let changed = CatalogModelFixture.configuration([
      fixture.renamed(fixture.first, name: "External synthetic edit"), fixture.second,
    ])
    let configURL = fixture.directory.appendingPathComponent(ConfigRepository.configurationFileName)
    let watcher = Task { await model.watchConfiguration() }
    defer { watcher.cancel() }
    try ConfigurationCodec.encode(changed).write(to: configURL)
    for _ in 0..<50 {
      if model.revision != revision { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    watcher.cancel()
    await watcher.value
    #expect(model.revision != revision && model.configuration == changed)
    #expect(model.activeSnapshot?.configuration == changed)
    #expect(
      model.pendingStop == nil && model.observations.isEmpty && model.operationMessages.isEmpty)
    await fixture.runtime.wait(for: .cancelled(fixture.first.id))
    #expect(!(await fixture.runtime.calls()).contains(.stopped(fixture.first.id)))
  }

  @Test("configuration reads, saves, imports and exports never probe or execute services")
  func configurationOperationsArePassive() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    #expect(!model.isReadOnly && model.services.count == 2)
    try await model.save(fixture.renamed(fixture.first), expectedRevision: model.revision)
    let imported = CatalogModelFixture.configuration([fixture.second])
    try await model.importConfiguration(
      ConfigurationCodec.encode(imported), expectedRevision: model.revision)
    await model.reload()
    _ = try await model.exportConfiguration()
    #expect(model.services == [fixture.second])
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
    #expect(model.observations.isEmpty && model.busyServiceIDs.isEmpty)
  }

  @Test("display preferences and favorites follow stable IDs through rename and reorder")
  func preferencesKeepStableIdentity() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let preference = ServiceCatalogPreferences(
      visible: true, autoStart: true, favorite: true, sortIndex: -4)
    try model.setPreference(preference, for: fixture.second.id)
    try model.setPreference(ServiceCatalogPreferences(visible: false), for: fixture.first.id)
    try await model.save(
      fixture.renamed(fixture.second, name: fixture.first.name), expectedRevision: model.revision)
    await model.reload()
    #expect(model.preference(for: fixture.second.id) == preference)
    #expect(!model.preference(for: fixture.first.id).visible)
    #expect(model.visibleServices.map(\.id) == [fixture.second.id])
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
  }

  @Test("a stale observation cannot overwrite a completed stop")
  func staleObservationCannotOverwriteCompletedStop() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let owner = UUID()
    await fixture.runtime.holdNextObservation(fixture.first.id)
    model.refresh(serviceID: fixture.first.id)
    await fixture.runtime.wait(for: .observed(fixture.first.id))
    let preparation = try #require(model.prepareStop(serviceID: fixture.first.id, owner: owner))
    await preparation.value
    let proposal = try #require(model.pendingStop)
    let operation = try #require(model.confirmStop(owner: owner, proposalID: proposal.id))
    await operation.value
    #expect(await fixture.runtime.observationCount(fixture.first.id) == 2)
    #expect(model.observations[fixture.first.id]?.message == "Synthetic observation 2")
    await fixture.runtime.releaseObservation(fixture.first.id)
    await Task.yield()
    #expect(model.observations[fixture.first.id]?.message == "Synthetic observation 2")
  }

  @Test("an untrusted start is refused before the runtime sees an action or probe")
  func untrustedStartIsRefused() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    await fixture.model.load()
    let task = try #require(fixture.model.start(serviceID: fixture.first.id))
    await task.value
    #expect(fixture.model.busyServiceIDs.isEmpty)
    #expect(fixture.model.operationMessages[fixture.first.id] != nil)
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
  }

  @Test("explicit approval does not start a service and enables a later manual start")
  func approvalIsSeparateFromExecution() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    await model.approve(serviceID: fixture.first.id, expectedRevision: model.revision)
    #expect(model.trustedServiceIDs == [fixture.first.id])
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
    let operation = try #require(model.start(serviceID: fixture.first.id))
    await operation.value
    #expect((await fixture.runtime.calls()).filter { $0 == .started(fixture.first.id) }.count == 1)
    #expect(model.observations[fixture.first.id]?.status == .running)
    #expect(model.busyServiceIDs.isEmpty)
  }

  @Test("startup captures opt-ins once and ignores preferences enabled later")
  func startupRunsOnce() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    try model.setPreference(ServiceCatalogPreferences(autoStart: true), for: fixture.first.id)
    await model.approve(serviceID: fixture.first.id, expectedRevision: model.revision)
    await model.startup()
    try model.setPreference(ServiceCatalogPreferences(autoStart: true), for: fixture.second.id)
    await model.approve(serviceID: fixture.second.id, expectedRevision: model.revision)
    await model.startup()
    await model.reload()
    await model.startup()
    let calls = await fixture.runtime.calls()
    #expect(calls.filter { $0 == .started(fixture.first.id) }.count == 1)
    #expect(!calls.contains(.started(fixture.second.id)))
  }

  @Test("trust confirmation cannot approve a configuration changed while the dialog is open")
  func approvalBindsReviewedRevision() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let reviewedRevision = model.revision
    let changed = ServiceCatalogRecipes.colima(
      id: fixture.first.id, profile: "new-unreviewed-profile")
    try await fixture.repository.save(
      CatalogModelFixture.configuration([changed, fixture.second]),
      expectedRevision: reviewedRevision)
    await model.reload()
    await model.approve(serviceID: fixture.first.id, expectedRevision: reviewedRevision)
    #expect(!model.trustedServiceIDs.contains(fixture.first.id))
    #expect(
      !(await fixture.repository.isTrusted(
        serviceID: fixture.first.id, expectedRevision: model.revision)))
    #expect(model.errorMessage == ConfigRepositoryError.conflict.message)
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
  }

  @Test("import cannot replace a catalog changed after replacement was confirmed")
  func importBindsReviewedRevision() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let confirmedRevision = model.revision
    let changed = fixture.renamed(fixture.first)
    try await model.save(changed, expectedRevision: model.revision)
    let imported = try ConfigurationCodec.encode(
      CatalogModelFixture.configuration([fixture.second]))
    do {
      try await model.importConfiguration(imported, expectedRevision: confirmedRevision)
      Issue.record("An import approved for an older catalog must be refused")
    } catch { #expect(error as? ConfigRepositoryError == .conflict) }
    #expect(model.services == [changed, fixture.second])
    #expect(
      (await fixture.repository.load()).snapshot?.configuration.services == [
        changed, fixture.second,
      ])
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
  }

  @Test("an older suspended configuration apply cannot erase a newer read-only diagnostic")
  func suspendedApplyCannotPublishStaleDiagnostics() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let changed = fixture.renamed(fixture.first)
    let changedDigest = try ConfigSnapshot(
      configuration: CatalogModelFixture.configuration([changed, fixture.second])
    ).digest.rawValue
    await fixture.runtime.holdConfigurationUpdate()
    let saving = Task { try await model.save(changed, expectedRevision: model.revision) }
    await fixture.runtime.wait(for: .configured(changedDigest))
    let configURL = fixture.directory.appendingPathComponent(ConfigRepository.configurationFileName)
    try Data("schemaVersion: 999\nservices: []\n".utf8).write(to: configURL)
    await model.reload()
    let readonlyMessage = model.errorMessage
    #expect(model.isReadOnly && model.activeSnapshot == nil && readonlyMessage != nil)
    await fixture.runtime.releaseConfigurationUpdate()
    try await saving.value
    #expect(model.isReadOnly && model.activeSnapshot == nil)
    #expect(model.errorMessage == readonlyMessage)
    #expect(model.trustedServiceIDs.isEmpty)
  }

  @Test("configuration edited during startup cannot replace a later service in the frozen batch")
  func startupDoesNotExecuteNewConfiguration() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    for id in [fixture.first.id, fixture.second.id] {
      try model.setPreference(ServiceCatalogPreferences(autoStart: true), for: id)
      await model.approve(serviceID: id, expectedRevision: model.revision)
    }
    await fixture.runtime.holdStart(fixture.first.id)
    let startup = Task { await model.startup() }
    await fixture.runtime.wait(for: .started(fixture.first.id))
    let changed = ServiceCatalogRecipes.colima(
      id: fixture.second.id, profile: "edited-during-startup")
    try await model.save(changed, expectedRevision: model.revision)
    await model.approve(serviceID: changed.id, expectedRevision: model.revision)
    await fixture.runtime.releaseStart(fixture.first.id)
    await startup.value
    let calls = await fixture.runtime.calls()
    #expect(calls.filter { $0 == .started(fixture.first.id) }.count == 1)
    #expect(!calls.contains(.started(fixture.second.id)))
    #expect(model.busyServiceIDs.isEmpty)
  }

  @Test("changing a configuration invalidates a pending stop confirmation")
  func changedConfigurationCancelsConfirmation() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let prepare = try #require(model.prepareStop(serviceID: fixture.first.id))
    await prepare.value
    #expect(model.pendingStop?.serviceID == fixture.first.id)
    try await model.save(fixture.renamed(fixture.first), expectedRevision: model.revision)
    await fixture.runtime.wait(for: .cancelled(fixture.first.id))
    #expect(model.pendingStop == nil && model.busyServiceIDs.isEmpty)
    #expect(model.confirmStop() == nil)
    #expect(!(await fixture.runtime.calls()).contains(.stopped(fixture.first.id)))
  }

  @Test("only the initiating UI owner can confirm or cancel its exact stop proposal")
  func stopConfirmationOwnerAndProposalAreBound() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let settings = UUID()
    let menu = UUID()
    let prepare = try #require(model.prepareStop(serviceID: fixture.first.id, owner: settings))
    await prepare.value
    let proposal = try #require(model.pendingStop)
    model.cancelStop(owner: menu)
    #expect(model.pendingStop == proposal)
    #expect(model.confirmStop(owner: menu, proposalID: proposal.id) == nil)
    #expect(model.confirmStop(owner: settings, proposalID: UUID()) == nil)
    let stop = try #require(model.confirmStop(owner: settings, proposalID: proposal.id))
    await stop.value
    #expect(model.stopConfirmationOwner == nil && model.pendingStop == nil)
    #expect(model.confirmStop(owner: settings, proposalID: proposal.id) == nil)
    #expect((await fixture.runtime.calls()).filter { $0 == .stopped(fixture.first.id) }.count == 1)
  }

  @Test("closing a surface while preparation is in flight cancels its late proposal")
  func cancelledPreparationCannotPublishAfterNavigation() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let owner = UUID()
    await fixture.runtime.holdPreparation(fixture.first.id)
    let prepare = try #require(model.prepareStop(serviceID: fixture.first.id, owner: owner))
    await fixture.runtime.wait(for: .prepared(fixture.first.id))
    #expect(model.prepareStop(serviceID: fixture.second.id, owner: UUID()) == nil)
    model.cancelStop(owner: UUID())
    #expect(model.stopConfirmationOwner == owner)
    model.cancelStop(owner: owner)
    #expect(model.stopConfirmationOwner == nil)
    #expect(model.busyServiceIDs.contains(fixture.first.id))
    await fixture.runtime.releasePreparation(fixture.first.id)
    await prepare.value
    #expect(model.pendingStop == nil && model.busyServiceIDs.isEmpty)
    #expect((await fixture.runtime.calls()).contains(.cancelled(fixture.first.id)))
    #expect(!(await fixture.runtime.calls()).contains(.stopped(fixture.first.id)))
  }

  @Test("expired confirmations cancel their proposal without calling stop")
  func expiredConfirmationDoesNotStop() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    await fixture.runtime.expireProposals()
    await fixture.model.load()
    let prepare = try #require(fixture.model.prepareStop(serviceID: fixture.first.id))
    await prepare.value
    let confirm = try #require(fixture.model.confirmStop())
    await confirm.value
    let calls = await fixture.runtime.calls()
    #expect(calls.contains(.cancelled(fixture.first.id)))
    #expect(!calls.contains(.stopped(fixture.first.id)))
    #expect(fixture.model.pendingStop == nil && fixture.model.busyServiceIDs.isEmpty)
  }

  @Test("confirming stop reloads and rejects an external edit not yet published to the UI")
  func unseenExternalEditInvalidatesConfirmation() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    let prepare = try #require(model.prepareStop(serviceID: fixture.first.id))
    await prepare.value
    try await fixture.repository.save(
      CatalogModelFixture.configuration([fixture.renamed(fixture.first), fixture.second]),
      expectedRevision: model.revision)
    let confirm = try #require(model.confirmStop())
    await confirm.value
    #expect(model.pendingStop == nil && model.busyServiceIDs.isEmpty)
    #expect(!(await fixture.runtime.calls()).contains(.stopped(fixture.first.id)))
    #expect((await fixture.runtime.calls()).contains(.cancelled(fixture.first.id)))
  }

  @Test("opposite actions share a per-service lock while other services can run")
  func oppositeActionsAreMutuallyExclusive() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    await model.approve(serviceID: fixture.first.id, expectedRevision: model.revision)
    await model.approve(serviceID: fixture.second.id, expectedRevision: model.revision)
    await fixture.runtime.holdStart(fixture.first.id)
    let start = try #require(model.start(serviceID: fixture.first.id))
    await fixture.runtime.wait(for: .started(fixture.first.id))
    #expect(model.start(serviceID: fixture.first.id) == nil)
    #expect(model.prepareStop(serviceID: fixture.first.id) == nil)
    let independent = try #require(model.start(serviceID: fixture.second.id))
    await independent.value
    #expect(model.busyServiceIDs == [fixture.first.id])
    await fixture.runtime.releaseStart(fixture.first.id)
    await start.value
    let prepare = try #require(model.prepareStop(serviceID: fixture.first.id))
    await prepare.value
    #expect(model.start(serviceID: fixture.first.id) == nil)
    await fixture.runtime.holdStop(fixture.first.id)
    let confirm = try #require(model.confirmStop())
    await fixture.runtime.wait(for: .stopped(fixture.first.id))
    #expect(model.start(serviceID: fixture.first.id) == nil)
    #expect(model.prepareStop(serviceID: fixture.first.id) == nil)
    await fixture.runtime.releaseStop(fixture.first.id)
    await confirm.value
    #expect(model.busyServiceIDs.isEmpty)
  }

  @Test("a stale operation cannot publish status from an obsolete configuration")
  func changedConfigurationRejectsStaleResult() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    await model.approve(serviceID: fixture.first.id, expectedRevision: model.revision)
    await fixture.runtime.holdStart(fixture.first.id)
    let operation = try #require(model.start(serviceID: fixture.first.id))
    await fixture.runtime.wait(for: .started(fixture.first.id))
    try await model.save(fixture.renamed(fixture.first), expectedRevision: model.revision)
    await fixture.runtime.releaseStart(fixture.first.id)
    await operation.value
    #expect(model.observations[fixture.first.id] == nil)
    #expect(model.operationMessages[fixture.first.id] != "Synthetic start completed")
    #expect(model.busyServiceIDs.isEmpty)
  }

  @Test("removing a service changes configuration without stopping its process")
  func removalDoesNotStop() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let model = fixture.model
    await model.load()
    try model.setPreference(ServiceCatalogPreferences(favorite: true), for: fixture.first.id)
    try await model.remove(serviceID: fixture.first.id, expectedRevision: model.revision)
    #expect(model.services == [fixture.second])
    #expect(model.preference(for: fixture.first.id).favorite)
    #expect((await fixture.runtime.calls()).allSatisfy(\.isConfigurationUpdate))
  }

  @Test("startup joins an in-flight initial load before evaluating trusted opt-ins")
  func startupWaitsForInitialLoad() async throws {
    let fixture = try await CatalogModelFixture()
    defer { fixture.cleanup() }
    let state = await fixture.repository.load()
    try await fixture.repository.approve(
      serviceID: fixture.first.id, expectedRevision: state.revision)
    try fixture.model.setPreference(
      ServiceCatalogPreferences(autoStart: true), for: fixture.first.id)
    await fixture.runtime.holdConfigurationUpdate()
    let loading = Task { await fixture.model.load() }
    let digest = try #require(state.activeSnapshot?.digest.rawValue)
    await fixture.runtime.wait(for: .configured(digest))
    var startup: Task<Void, Never>?
    await withCheckedContinuation { (began: CheckedContinuation<Void, Never>) in
      startup = Task { @MainActor in
        began.resume()
        await fixture.model.startup()
      }
    }
    await fixture.runtime.releaseConfigurationUpdate()
    await loading.value
    await startup?.value
    #expect((await fixture.runtime.calls()).contains(.started(fixture.first.id)))
  }
}
