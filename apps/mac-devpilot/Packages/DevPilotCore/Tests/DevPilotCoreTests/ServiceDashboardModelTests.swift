import Foundation
import Testing

@testable import DevPilotCore

private actor DashboardGate {
  private var entered = false
  private var released = false
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private var observers: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    entered = true
    for observer in observers { observer.resume() }
    observers.removeAll()
    if !released { await withCheckedContinuation { waiting.append($0) } }
  }

  func waitUntilEntered() async {
    if !entered { await withCheckedContinuation { observers.append($0) } }
  }

  func release() {
    released = true
    for continuation in waiting { continuation.resume() }
    waiting.removeAll()
  }
}

private actor DashboardColima: ColimaMaintaining {
  private var snapshot: ColimaMaintenanceStatus
  private var refreshGate: DashboardGate?
  private var startGate: DashboardGate?
  private var outcome: OperationOutcome = .succeeded(exitCode: 0)
  private(set) var refreshCalls = 0
  private(set) var startCalls = 0
  private(set) var stopCalls = 0
  private(set) var startWasCancelled = false

  init(status: ServiceStatus = .stopped, error: DomainError? = nil) {
    snapshot = .init(status: status, checkedAt: Date(timeIntervalSince1970: 100), error: error)
  }

  func setRefreshGate(_ gate: DashboardGate?) { refreshGate = gate }
  func setStartGate(_ gate: DashboardGate?) { startGate = gate }
  func setOutcome(_ value: OperationOutcome) { outcome = value }
  func setStatus(_ status: ServiceStatus) {
    snapshot = .init(status: status, checkedAt: Date(timeIntervalSince1970: 200))
  }

  func refresh() async -> ColimaMaintenanceStatus {
    refreshCalls += 1
    let result = snapshot
    await refreshGate?.wait()
    // Deliberately ignore cancellation to exercise the model's stale-result guard.
    return result
  }

  func start() async -> OperationOutcome {
    startCalls += 1
    await startGate?.wait()
    startWasCancelled = Task.isCancelled
    return outcome
  }

  func stop() async -> OperationOutcome {
    stopCalls += 1
    await startGate?.wait()
    return outcome
  }
}

private actor DashboardDsh: DshStatusChecking {
  private var snapshot: DshStatusSnapshot
  private var gate: DashboardGate?
  private(set) var calls = 0

  init(session: DshCheckState = .present, port: DshCheckState = .present, httpStatus: Int? = 200) {
    snapshot = .init(
      session: session, port: port, listenerPIDs: port == .present ? [123] : [],
      httpStatus: httpStatus, httpError: httpStatus == nil ? .queryFailed : nil,
      checkedAt: Date(timeIntervalSince1970: 100))
  }

  func setGate(_ value: DashboardGate?) { gate = value }
  func setStates(session: DshCheckState, port: DshCheckState) {
    snapshot = .init(
      session: session, port: port, listenerPIDs: port == .present ? [123] : [],
      httpStatus: port == .present ? 401 : nil, httpError: nil, checkedAt: Date())
  }
  func refresh() async -> DshStatusSnapshot {
    calls += 1
    await gate?.wait()
    return snapshot
  }
}

private actor DashboardLifecycle: DshLifecycleManaging {
  let monitor: DashboardDsh
  private var gate: DashboardGate?
  private var outcome: DshOperationResult = .succeeded
  private(set) var starts: [DshLaunchConfiguration] = []
  private(set) var preparations: [DshLaunchConfiguration] = []
  private(set) var stops: [DshStopConfirmation] = []
  private(set) var stopConfigurations: [DshLaunchConfiguration] = []

  init(monitor: DashboardDsh) { self.monitor = monitor }
  func setGate(_ value: DashboardGate?) { gate = value }
  func setOutcome(_ value: DshOperationResult) { outcome = value }
  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult {
    starts.append(configuration)
    await gate?.wait()
    if outcome == .succeeded { await monitor.setStates(session: .present, port: .present) }
    return outcome
  }
  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation {
    preparations.append(configuration)
    await gate?.wait()
    return .init(
      sessionName: "fixture", workingDirectory: configuration.workingDirectory.path,
      listenerPIDs: [123], expiresAt: Date().addingTimeInterval(30))
  }
  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async
    -> DshOperationResult
  {
    stops.append(confirmation)
    stopConfigurations.append(configuration)
    await gate?.wait()
    if outcome == .succeeded { await monitor.setStates(session: .absent, port: .absent) }
    return outcome
  }
}

@Suite("Service dashboard", .timeLimit(.minutes(1)))
@MainActor
struct ServiceDashboardModelTests {
  @Test func initializationDoesNotQueryOrStartServices() async {
    let colima = DashboardColima()
    let dsh = DashboardDsh()
    let model = ServiceDashboardModel(colima: colima, dsh: dsh)
    #expect(model.colimaStatus == nil)
    #expect(model.dshStatus == nil)
    #expect(!model.canStartColima)
    #expect(model.startColima() == nil)
    #expect(await colima.refreshCalls == 0)
    #expect(await colima.startCalls == 0)
    #expect(await dsh.calls == 0)
  }

  @Test func missingColimaDoesNotSuppressIndependentDshEvidence() async {
    let colima = DashboardColima(status: .notInstalled, error: .missingTool)
    let dsh = DashboardDsh(session: .absent, port: .present, httpStatus: 401)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh)
    await model.refresh()
    #expect(model.colimaStatus?.status == .notInstalled)
    #expect(model.colimaStatus?.error == .missingTool)
    #expect(!model.canStartColima)
    #expect(model.dshStatus?.session == .absent)
    #expect(model.dshStatus?.port == .present)
    #expect(model.dshStatus?.listenerPIDs == [123])
    #expect(model.dshStatus?.httpStatus == 401)
    #expect(model.dshStatus?.checkedAt == Date(timeIntervalSince1970: 100))
    #expect(await colima.startCalls == 0)
  }

  @Test func overlappingRefreshesShareEachQuery() async {
    let colimaGate = DashboardGate()
    let dshGate = DashboardGate()
    let colima = DashboardColima()
    let dsh = DashboardDsh()
    await colima.setRefreshGate(colimaGate)
    await dsh.setGate(dshGate)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh)
    let first = Task { await model.refresh() }
    await colimaGate.waitUntilEntered()
    await dshGate.waitUntilEntered()
    #expect(model.isRefreshingColima)
    #expect(model.isRefreshingDsh)
    let second = Task {
      await model.refresh()
      #expect(!model.isRefreshingColima)
      #expect(!model.isRefreshingDsh)
      #expect(model.colimaStatus?.status == .stopped)
      #expect(model.dshStatus?.session == .present)
    }
    // Yield until both MainActor callers have had an opportunity to join the held queries.
    for _ in 0..<20 { await Task.yield() }
    #expect(await colima.refreshCalls == 1)
    #expect(await dsh.calls == 1)
    await colimaGate.release()
    await dshGate.release()
    await first.value
    await second.value
    #expect(await colima.refreshCalls == 1)
    #expect(await dsh.calls == 1)
    #expect(!model.isRefreshingColima)
    #expect(!model.isRefreshingDsh)
    #expect(model.canStartColima)
  }

  @Test func closingMenuDiscardsLatePollingResultsAndStopsPolling() async {
    let colimaGate = DashboardGate()
    let dshGate = DashboardGate()
    let colima = DashboardColima()
    let dsh = DashboardDsh()
    await colima.setRefreshGate(colimaGate)
    await dsh.setGate(dshGate)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh)
    let polling = Task { await model.pollWhileVisible() }
    await colimaGate.waitUntilEntered()
    await dshGate.waitUntilEntered()
    polling.cancel()
    await colimaGate.release()
    await dshGate.release()
    await polling.value
    #expect(model.colimaStatus == nil)
    #expect(model.dshStatus == nil)
    #expect(!model.isRefreshingColima)
    #expect(!model.isRefreshingDsh)
    #expect(await colima.refreshCalls == 1)
    #expect(await dsh.calls == 1)

    await colima.setRefreshGate(nil)
    await colima.setStatus(.running)
    await dsh.setGate(nil)
    await model.refresh()
    #expect(model.colimaStatus?.status == .running)
    #expect(model.dshStatus?.httpStatus == 200)
  }

  @Test func closingMenuDoesNotCancelExplicitStartOrOverwriteItsProgress() async throws {
    let colima = DashboardColima()
    let dsh = DashboardDsh()
    let model = ServiceDashboardModel(colima: colima, dsh: dsh)
    await model.refresh()
    let startGate = DashboardGate()
    let dshGate = DashboardGate()
    await colima.setStartGate(startGate)
    await dsh.setGate(dshGate)
    let polling = Task { await model.pollWhileVisible() }
    await dshGate.waitUntilEntered()
    while model.isRefreshingColima { await Task.yield() }

    let operation = try #require(model.startColima())
    await startGate.waitUntilEntered()
    #expect(model.isStartingColima)
    #expect(!model.canStartColima)
    let callsBeforeRefresh = await colima.refreshCalls
    await model.refreshColima()
    #expect(await colima.refreshCalls == callsBeforeRefresh)
    let duplicate = try #require(model.startColima())
    polling.cancel()
    await dshGate.release()
    await polling.value
    #expect(model.isStartingColima)
    #expect(await colima.startCalls == 1)

    await colima.setStatus(.running)
    await startGate.release()
    await operation.value
    await duplicate.value
    #expect(!model.isStartingColima)
    #expect(model.colimaStatus?.status == .running)
    #expect(model.colimaStartError == nil)
    #expect(await colima.startWasCancelled == false)
    #expect(await colima.startCalls == 1)
  }

  @Test func reopeningMenuRetriesQueriesStillFinishingCancellation() async {
    let colimaGate = DashboardGate()
    let dshGate = DashboardGate()
    let colima = DashboardColima()
    let dsh = DashboardDsh()
    await colima.setRefreshGate(colimaGate)
    await dsh.setGate(dshGate)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh)
    let oldPolling = Task { await model.pollWhileVisible() }
    await colimaGate.waitUntilEntered()
    await dshGate.waitUntilEntered()
    oldPolling.cancel()
    await colima.setStatus(.running)

    // Join before the old providers return; they deliberately ignore cancellation.
    let reopenedColima = Task { await model.refreshColima() }
    let reopenedDsh = Task { await model.refreshDsh() }
    for _ in 0..<20 { await Task.yield() }
    #expect(await colima.refreshCalls == 1)
    #expect(await dsh.calls == 1)
    await colimaGate.release()
    await dshGate.release()
    await oldPolling.value
    await reopenedColima.value
    await reopenedDsh.value

    #expect(await colima.refreshCalls == 2)
    #expect(await dsh.calls == 2)
    #expect(model.colimaStatus?.status == .running)
    #expect(model.dshStatus?.httpStatus == 200)
    #expect(!model.isRefreshingColima)
    #expect(!model.isRefreshingDsh)
  }

  @Test func failedStartKeepsTypedErrorAndFreshStatus() async throws {
    let colima = DashboardColima()
    await colima.setOutcome(.failed(.timedOut))
    let model = ServiceDashboardModel(colima: colima, dsh: DashboardDsh())
    await model.refreshColima()
    let operation = try #require(model.startColima())
    await operation.value
    #expect(model.colimaStartError == .timedOut)
    #expect(model.colimaStatus?.status == .stopped)
    #expect(model.canStartColima)
    #expect(await colima.refreshCalls == 2)
    await model.refreshColima()
    #expect(model.colimaStartError == nil)
  }

  @Test func unknownChecksAreRetainedWithoutEnablingStart() async {
    let model = ServiceDashboardModel(
      colima: DashboardColima(status: .unknown, error: .malformedOutput),
      dsh: DashboardDsh(session: .notInstalled, port: .unknown, httpStatus: nil))
    await model.refresh()
    #expect(model.colimaStatus?.error == .malformedOutput)
    #expect(!model.canStartColima)
    #expect(model.dshStatus?.session == .notInstalled)
    #expect(model.dshStatus?.port == .unknown)
    #expect(model.dshStatus?.httpError == .queryFailed)
  }

  @Test func colimaStopSharesOneOperationAndRejectsOpposingStart() async throws {
    let colima = DashboardColima(status: .running)
    let gate = DashboardGate()
    await colima.setStartGate(gate)
    let model = ServiceDashboardModel(colima: colima, dsh: DashboardDsh())
    await model.refreshColima()
    let stop = try #require(model.stopColima())
    await gate.waitUntilEntered()
    #expect(model.isStoppingColima)
    #expect(!model.canStartColima && !model.canStopColima)
    #expect(model.startColima() == nil)
    let duplicate = try #require(model.stopColima())
    await colima.setStatus(.stopped)
    await gate.release()
    await stop.value
    await duplicate.value
    #expect(await colima.stopCalls == 1)
    #expect(model.colimaStatus?.status == .stopped)
    #expect(model.canStartColima)
  }

  @Test func dshStartRequiresDefinitiveAbsenceAndDoesNotOverlapOrDuplicate() async throws {
    let dsh = DashboardDsh(session: .absent, port: .absent, httpStatus: nil)
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: DashboardColima(), dsh: dsh, dshLifecycle: lifecycle)
    let configuration = try DshLaunchConfiguration(workingDirectory: "/tmp/fixture")
    #expect(model.startDsh(configuration: configuration) == nil)
    await model.refreshDsh()
    let gate = DashboardGate()
    await lifecycle.setGate(gate)
    let start = try #require(model.startDsh(configuration: configuration))
    await gate.waitUntilEntered()
    let duplicate = try #require(model.startDsh(configuration: configuration))
    #expect(model.prepareDshStop(configuration: configuration) == nil)
    #expect(model.startDsh(configuration: try .init(workingDirectory: "/tmp/other")) == nil)
    await gate.release()
    await start.value
    await duplicate.value
    #expect(await lifecycle.starts == [configuration])
    #expect(model.dshStatus?.port == .present)
    #expect(model.canStopDsh)
    #expect(!model.isStartingDsh)
  }

  @Test func dshStopNeedsExplicitConfirmationAndUsesCurrentConfiguration() async throws {
    let dsh = DashboardDsh()
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: DashboardColima(), dsh: dsh, dshLifecycle: lifecycle)
    let configuration = try DshLaunchConfiguration(workingDirectory: "/tmp/fixture")
    await model.refreshDsh()
    #expect(model.confirmDshStop(configuration: configuration) == nil)
    let prepare = try #require(model.prepareDshStop(configuration: configuration))
    await prepare.value
    #expect(await lifecycle.stops.isEmpty)
    model.cancelDshStop()
    #expect(model.pendingDshStop == nil)
    #expect(await lifecycle.stops.isEmpty)
    let again = try #require(model.prepareDshStop(configuration: configuration))
    await again.value
    let confirmation = try #require(model.pendingDshStop)
    let changed = try DshLaunchConfiguration(workingDirectory: "/tmp/changed")
    await lifecycle.setOutcome(.failed(.identityChanged))
    let stop = try #require(model.confirmDshStop(configuration: changed))
    await stop.value
    #expect(await lifecycle.stops == [confirmation])
    #expect(await lifecycle.stopConfigurations == [changed])
    #expect(model.dshOperationError == .identityChanged)
    #expect(model.pendingDshStop == nil)
    #expect(model.dshStatus?.port == .present)
  }

  @Test func portsReservationSharesDshLaneWithoutPublishingCardConfirmation() async throws {
    let dsh = DashboardDsh()
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: DashboardColima(), dsh: dsh, dshLifecycle: lifecycle)
    let configuration = try DshLaunchConfiguration(workingDirectory: "/tmp/fixture")
    await model.refreshDsh()
    #expect(model.canStopDsh)
    let reservation = try #require(model.reserveDshForPorts())
    #expect(!model.canStopDsh)
    #expect(model.pendingDshStop == nil)
    #expect(model.prepareDshStop(configuration: configuration) == nil)
    let portsPreparation = try await model.prepareDshStopForPorts(
      reservation: reservation, configuration: configuration)
    #expect(portsPreparation.listenerPIDs == [123])
    #expect(model.pendingDshStop == nil)
    model.releaseDshForPorts(reservation)
    #expect(model.canStopDsh)
  }

  @Test func cancellingHeldStopPreparationCannotPresentLateConfirmation() async throws {
    let dsh = DashboardDsh()
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let gate = DashboardGate()
    await lifecycle.setGate(gate)
    let model = ServiceDashboardModel(colima: DashboardColima(), dsh: dsh, dshLifecycle: lifecycle)
    await model.refreshDsh()
    let configuration = try DshLaunchConfiguration(workingDirectory: "/tmp/fixture")
    let prepare = try #require(model.prepareDshStop(configuration: configuration))
    await gate.waitUntilEntered()
    model.cancelDshStop()
    await gate.release()
    await prepare.value
    #expect(model.pendingDshStop == nil)
    #expect(!model.isPreparingDshStop)
    #expect(await lifecycle.stops.isEmpty)
  }

  @Test func hiddenComponentsAreNotPolledAndHidingDoesNotStopAnything() async {
    let colima = DashboardColima(status: .running)
    let dsh = DashboardDsh()
    let model = ServiceDashboardModel(colima: colima, dsh: dsh, pollInterval: .milliseconds(100))
    let poll = Task { await model.pollWhileVisible(showColima: false, showDsh: true) }
    while await dsh.calls == 0 { await Task.yield() }
    poll.cancel()
    await poll.value
    #expect(await colima.refreshCalls == 0)
    #expect(await colima.stopCalls == 0)
    #expect(await dsh.calls == 1)
    let hidden = Task { await model.pollWhileVisible(showColima: false, showDsh: false) }
    for _ in 0..<20 { await Task.yield() }
    hidden.cancel()
    await hidden.value
    #expect(await dsh.calls == 1)
  }

  @Test func startupRunsOnceAndHonorsOptInsIndependentlyOfDisplay() async {
    let colima = DashboardColima()
    let dsh = DashboardDsh(session: .absent, port: .absent, httpStatus: nil)
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh, dshLifecycle: lifecycle)
    let preferences = MaintenancePreferences(
      showColima: false, showDsh: false,
      autoStartColima: true, autoStartDsh: true, dshWorkingDirectory: "/tmp/fixture",
      dshSkipBuild: false)
    async let first: Void = model.runStartupActions(preferences: preferences)
    async let duplicate: Void = model.runStartupActions(preferences: preferences)
    _ = await (first, duplicate)
    await model.runStartupActions(preferences: preferences)
    #expect(await colima.startCalls == 1)
    #expect(await lifecycle.starts.count == 1)
    #expect(await lifecycle.starts.first?.skipBuild == false)
    #expect(await lifecycle.stops.isEmpty)
  }

  @Test func defaultStartupDoesNothingAndChangingPreferencesDoesNotStartImmediately() async {
    let colima = DashboardColima()
    let dsh = DashboardDsh(session: .absent, port: .absent, httpStatus: nil)
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh, dshLifecycle: lifecycle)
    await model.runStartupActions(preferences: MaintenancePreferences())
    await model.runStartupActions(
      preferences: MaintenancePreferences(
        autoStartColima: true,
        autoStartDsh: true, dshWorkingDirectory: "/tmp/fixture"))
    #expect(await colima.refreshCalls == 0)
    #expect(await colima.startCalls == 0)
    #expect(await dsh.calls == 0)
    #expect(await lifecycle.starts.isEmpty)
  }

  @Test func startupSkipsExistingServicesAndRejectsInvalidDshConfiguration() async {
    let colima = DashboardColima(status: .running)
    let dsh = DashboardDsh()
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh, dshLifecycle: lifecycle)
    await model.runStartupActions(
      preferences: MaintenancePreferences(
        autoStartColima: true,
        autoStartDsh: true, dshWorkingDirectory: "/tmp/fixture"))
    #expect(await colima.startCalls == 0)
    #expect(await lifecycle.starts.isEmpty)
    let invalid = ServiceDashboardModel(colima: colima, dsh: dsh, dshLifecycle: lifecycle)
    await invalid.runStartupActions(
      preferences: MaintenancePreferences(
        autoStartDsh: true,
        dshWorkingDirectory: "relative-path"))
    #expect(invalid.dshOperationError == .invalidConfiguration)
    #expect(await lifecycle.starts.isEmpty)
  }

  @Test func cancelledMenuJoinerCannotCancelStartupOwnersRefresh() async {
    let gate = DashboardGate()
    let colima = DashboardColima()
    await colima.setRefreshGate(gate)
    let dsh = DashboardDsh(session: .absent, port: .absent, httpStatus: nil)
    let dshGate = DashboardGate()
    await dsh.setGate(dshGate)
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh, dshLifecycle: lifecycle)
    let startup = Task {
      await model.runStartupActions(
        preferences: MaintenancePreferences(
          autoStartColima: true, autoStartDsh: true, dshWorkingDirectory: "/tmp/fixture"))
    }
    await gate.waitUntilEntered()
    await dshGate.waitUntilEntered()
    let menu = Task { await model.pollWhileVisible() }
    for _ in 0..<20 { await Task.yield() }
    menu.cancel()
    await gate.release()
    await dshGate.release()
    await menu.value
    await startup.value
    #expect(await colima.startCalls == 1)
    #expect(await lifecycle.starts.count == 1)
  }

  @Test(arguments: [false, true])
  func startupJoiningMenuOwnedQueriesStartsBothServicesOnce(cancelMenu: Bool) async {
    let colimaGate = DashboardGate()
    let dshGate = DashboardGate()
    let colima = DashboardColima()
    let dsh = DashboardDsh(session: .absent, port: .absent, httpStatus: nil)
    await colima.setRefreshGate(colimaGate)
    await dsh.setGate(dshGate)
    let lifecycle = DashboardLifecycle(monitor: dsh)
    let model = ServiceDashboardModel(colima: colima, dsh: dsh, dshLifecycle: lifecycle)
    let menu = Task(priority: .background) { await model.pollWhileVisible() }
    await colimaGate.waitUntilEntered()
    await dshGate.waitUntilEntered()
    let preferences = MaintenancePreferences(
      autoStartColima: true, autoStartDsh: true, dshWorkingDirectory: "/tmp/fixture")
    let startup = Task(priority: .userInitiated) {
      await model.runStartupActions(preferences: preferences)
      #expect(!model.isRefreshingColima)
      #expect(!model.isRefreshingDsh)
      #expect(model.colimaStatus != nil)
      #expect(model.dshStatus?.session == .present)
      #expect(await colima.startCalls == 1)
      #expect(await lifecycle.starts.count == 1)
    }
    // Both startup branches join queries already held by the menu.
    for _ in 0..<20 { await Task.yield() }
    #expect(await colima.refreshCalls == 1)
    #expect(await dsh.calls == 1)
    #expect(await colima.startCalls == 0)
    #expect(await lifecycle.starts.isEmpty)
    if cancelMenu { menu.cancel() }
    await colimaGate.release()
    await dshGate.release()
    await startup.value
    menu.cancel()
    await menu.value
    await model.runStartupActions(preferences: preferences)
    #expect(await colima.startCalls == 1)
    #expect(await lifecycle.starts.count == 1)
    #expect(await lifecycle.stops.isEmpty)
  }

}

@Suite("Controlled maintenance tool discovery")
struct LocalMaintenanceRuntimeTests {
  @Test func knownUserDirectoriesAndStableNvmVersionsAreDiscoveredWithoutShellEnvironment() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-home-\(UUID())")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let nvm = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
    let versions = [
      "v18.2.0", "v20.1.0", "v20.10.0", "v24.14.0", "current", "node", "v024.1.0", "v20.1",
      "v20.1.0-rc.1", "v20.1.0+build", "v20..1", "v999999999999999999999999.0.0",
    ]
    for version in versions {
      try FileManager.default.createDirectory(
        at: nvm.appendingPathComponent(version).appendingPathComponent("bin"),
        withIntermediateDirectories: true)
    }
    try Data("not a directory".utf8).write(to: nvm.appendingPathComponent("v99.0.0"))
    try FileManager.default.createSymbolicLink(
      at: nvm.appendingPathComponent("v99.1.0"),
      withDestinationURL: nvm.appendingPathComponent("v24.14.0"))
    try FileManager.default.createDirectory(
      at: nvm.appendingPathComponent("v98.0.0"), withIntermediateDirectories: true)
    let localBin = home.appendingPathComponent(".local/bin", isDirectory: true)
    try FileManager.default.createDirectory(at: localBin, withIntermediateDirectories: true)
    let node = localBin.appendingPathComponent("node")
    let pnpm = nvm.appendingPathComponent("v24.14.0/bin/pnpm")
    try Data("fixture executable".utf8).write(to: node)
    try Data("#!/usr/bin/env node\nfixture".utf8).write(to: pnpm)
    for executable in [node, pnpm] {
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    let directories = LocalMaintenanceRuntime.controlledSearchDirectories(homeDirectory: home)
    #expect(
      directories.prefix(2).map(\.path) == [
        localBin.path, home.appendingPathComponent("Library/pnpm").path,
      ])
    let nvmDirectories = directories.filter { $0.path.hasPrefix(nvm.path + "/") }
    #expect(
      nvmDirectories.map { $0.deletingLastPathComponent().lastPathComponent }
        == ["v24.14.0", "v20.10.0", "v20.1.0", "v18.2.0"])
    #expect(!directories.contains { $0.path.contains(".local/share/pnpm") })
    #expect(
      directories.suffix(5).map(\.path) == [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin",
      ])
    let locator = try ToolLocator(searchDirectories: directories)
    #expect(try locator.locate("pnpm").executableURL == pnpm.resolvingSymlinksInPath())
    #expect(try locator.locate("node").executableURL == node.resolvingSymlinksInPath())
    #expect(
      try locator.locateNodeRuntime(for: locator.locate("pnpm"))?.executableURL
        == node.resolvingSymlinksInPath())
    let environment = try ControlledEnvironment.make(
      homeDirectory: home, temporaryDirectory: home, userName: "fixture",
      searchDirectories: directories)
    #expect(environment["PATH"] == directories.map(\.path).joined(separator: ":"))
    #expect(environment["PNPM_HOME"] == nil)
  }

  @Test func manyNvmVersionsKeepTheNewestWithinTheToolSearchLimit() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-home-\(UUID())")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    for major in 1...40 {
      try FileManager.default.createDirectory(
        at: home.appendingPathComponent(".nvm/versions/node/v\(major).0.0/bin"),
        withIntermediateDirectories: true)
    }
    let directories = LocalMaintenanceRuntime.controlledSearchDirectories(homeDirectory: home)
    let nvmDirectories = directories.filter { $0.path.contains("/.nvm/versions/node/") }
    #expect(
      nvmDirectories.map { $0.deletingLastPathComponent().lastPathComponent }
        == (25...40).reversed().map { "v\($0).0.0" })
    #expect(directories.count < 32)
    _ = try ToolLocator(searchDirectories: directories)
  }

  @Test func missingOrInvalidHomeKeepsSystemDiscoveryAvailable() {
    let missing = URL(fileURLWithPath: "/tmp/devpilot-nonexistent-\(UUID())")
    let directories = LocalMaintenanceRuntime.controlledSearchDirectories(homeDirectory: missing)
    #expect(directories.count == 7)
    #expect(directories.contains(URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true)))
    let invalid = LocalMaintenanceRuntime.controlledSearchDirectories(
      homeDirectory: URL(fileURLWithPath: "/tmp/invalid:home"))
    #expect(
      invalid.map(\.path) == [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin",
      ])
  }
}

@Suite("Display-only dsh launch recipe")
struct DshLaunchRecipeTests {
  @Test func defaultDirectoryUsesTheProvidedHomeAndUser() {
    let path = DshLaunchRecipe.defaultWorkingDirectory(
      homeDirectory: URL(fileURLWithPath: "/Users/fixture"), userName: "synthetic")
    #expect(path.path == "/Users/fixture/Code/01Code/github.com/synthetic/deepseek-harness")
  }

  @Test func commandUsesAbsolutePatchPathAndQuotesApostrophesAndShellSyntax() throws {
    let command = try DshLaunchRecipe.foregroundCommand(
      workingDirectory: "/tmp/Dev's workspace/$(synthetic); project")
    #expect(
      command == """
        cd '/tmp/Dev'"'"'s workspace/$(synthetic); project' &&
        unset PNPM_HOME &&
        env npm_config_verify_deps_before_run=false pnpm run dev:web --skip-build -- --patch '/tmp/Dev'"'"'s workspace/$(synthetic); project/tmp/fix-connection.patch.yml'
        """)
    #expect(!command.contains("$PWD"))
  }

  @Test(arguments: ["", "relative/path", "~/project", "/tmp/a\nb", "/tmp/a\rb", "/tmp/a\0b"])
  func invalidDirectoryDoesNotProduceCopyableInstructions(_ directory: String) {
    #expect(throws: DomainError.invalidRequest) {
      try DshLaunchRecipe.foregroundCommand(workingDirectory: directory)
    }
  }

  @Test func rebuildingOmitsOnlySkipBuildFlag() throws {
    let command = try DshLaunchRecipe.foregroundCommand(
      workingDirectory: "/tmp/project", skipBuild: false)
    #expect(!command.contains("--skip-build"))
    #expect(command.contains("unset PNPM_HOME &&"))
    #expect(command.contains("npm_config_verify_deps_before_run=false pnpm run dev:web -- --patch"))
  }

  @Test func patchPathFollowsTheNormalizedDirectory() throws {
    let command = try DshLaunchRecipe.foregroundCommand(workingDirectory: "/tmp/old/../project/")
    #expect(command.hasPrefix("cd '/tmp/project' &&\n"))
    #expect(command.hasSuffix("--patch '/tmp/project/tmp/fix-connection.patch.yml'"))
  }
}
