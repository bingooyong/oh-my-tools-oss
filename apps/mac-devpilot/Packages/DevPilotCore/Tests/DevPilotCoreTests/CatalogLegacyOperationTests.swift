import Foundation
import Testing

@testable import DevPilotCore

private struct CatalogOperationColima: ColimaMaintaining {
  func refresh() async -> ColimaMaintenanceStatus { .init(status: .unknown, checkedAt: Date()) }
  func start() async -> OperationOutcome { .failed(.unsupportedAction) }
  func stop() async -> OperationOutcome { .failed(.unsupportedAction) }
}

private struct CatalogOperationDshStatus: DshStatusChecking {
  let running: Bool
  func refresh() async -> DshStatusSnapshot {
    .init(
      session: running ? .present : .absent, port: running ? .present : .absent,
      listenerPIDs: running ? [123] : [], httpStatus: running ? 401 : nil,
      httpError: nil, checkedAt: Date())
  }
}

private struct CatalogOperationInventory: PortInventoryProviding {
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    .init(
      result: .init(scope: scope, observedAt: Date(), elapsed: .zero, sockets: [], status: .ready),
      generation: 1)
  }
}

private actor CatalogOperationLifecycle: DshLifecycleManaging {
  let result: DshOperationResult
  let preparationError: DshLifecycleError?
  private(set) var starts = 0
  private(set) var stops = 0

  init(result: DshOperationResult, preparationError: DshLifecycleError? = nil) {
    self.result = result
    self.preparationError = preparationError
  }

  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult {
    starts += 1
    return result
  }

  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation {
    if let preparationError { throw preparationError }
    return .init(
      sessionName: "dshweb", workingDirectory: configuration.workingDirectory.path,
      listenerPIDs: [123], expiresAt: Date().addingTimeInterval(30))
  }

  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async
    -> DshOperationResult
  {
    Issue.record("The catalog must use the guarded stop path")
    return .failed(.unsafeSession)
  }

  func stopForPorts(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration,
    beforeSubmit: @escaping @Sendable () async throws -> Void
  ) async -> DshStopSubmissionResult {
    do { try await beforeSubmit() } catch {
      return .init(result: .failed(.identityChanged), didSubmit: false)
    }
    stops += 1
    return .init(result: result, didSubmit: false)
  }
}

@MainActor
private struct CatalogOperationFixture {
  let directory: URL
  let dashboard: ServiceDashboardModel
  let runtime: LocalServiceCatalogRuntime
  let service: ServiceDefinition
  let snapshot: ConfigSnapshot
  let lifecycle: CatalogOperationLifecycle

  init(result: DshOperationResult, running: Bool, preparationError: DshLifecycleError? = nil)
    async throws
  {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    lifecycle = CatalogOperationLifecycle(result: result, preparationError: preparationError)
    dashboard = ServiceDashboardModel(
      colima: CatalogOperationColima(), dsh: CatalogOperationDshStatus(running: running),
      dshLifecycle: lifecycle)
    // The actual legacy bridge runs, but no real tools, listeners or business files are available.
    runtime = try LocalServiceCatalogRuntime(
      dashboard: dashboard, inventory: CatalogOperationInventory(),
      runnerURL: directory.appendingPathComponent("missing-runner"), stateDirectory: directory,
      searchDirectories: [directory])
    service = ServiceCatalogRecipes.dsh(workingDirectory: directory.path)
    snapshot = try ConfigSnapshot(
      configuration: .init(
        schemaVersion: 1, settings: .init(), toolPaths: .init(), services: [service]))
    await runtime.updateConfiguration(snapshot)
  }

  func cleanup() { try? FileManager.default.removeItem(at: directory) }
}

@Suite("Catalog legacy operation diagnostics")
@MainActor
struct CatalogLegacyOperationTests {
  @Test(arguments: [
    DshLifecycleError.invalidConfiguration, .missingWorkingDirectory, .missingPatch, .missingTool,
    .portInUse, .sessionAlreadyExists, .unsafeSession, .identityChanged, .confirmationExpired,
    .busy, .queryFailed, .timedOut, .cancelled, .startFailed, .stopIncomplete, .notRunning,
  ])
  func startPreservesTypedFailure(error: DshLifecycleError) async throws {
    let fixture = try await CatalogOperationFixture(result: .failed(error), running: false)
    defer { fixture.cleanup() }
    let outcome = await fixture.runtime.start(service: fixture.service, snapshot: fixture.snapshot)
    #expect(!outcome.succeeded)
    #expect(outcome.message == error.message)
    #expect(outcome.message.hasPrefix("[\(error.rawValue)] "))
    #expect(await fixture.lifecycle.starts == 1)
    #expect(fixture.dashboard.dshOperationError == error)
  }

  @Test(arguments: [
    DshLifecycleError.unsafeSession, .identityChanged, .confirmationExpired, .queryFailed,
    .timedOut, .stopIncomplete, .cancelled,
  ])
  func stopPreservesTypedFailureAndReleasesReservation(error: DshLifecycleError) async throws {
    let fixture = try await CatalogOperationFixture(result: .failed(error), running: true)
    defer { fixture.cleanup() }
    let proposal = try await fixture.runtime.prepareStop(
      service: fixture.service, snapshot: fixture.snapshot)
    let outcome = await fixture.runtime.stop(
      proposal, service: fixture.service, snapshot: fixture.snapshot)
    #expect(!outcome.succeeded)
    #expect(outcome.message == error.message)
    #expect(outcome.message.hasPrefix("[\(error.rawValue)] "))
    #expect(await fixture.lifecycle.stops == 1)
    #expect(fixture.dashboard.canStopDsh)
    let observation = await fixture.runtime.observe(
      service: fixture.service, snapshot: fixture.snapshot)
    #expect(observation.status == .unhealthy && observation.statusTitle == "需要认证")
    #expect(observation.detailMessage.contains("HTTP 401"))
    #expect(observation.canStop && !observation.canStart)
  }

  @Test func successfulOperationsRemainSuccessful() async throws {
    let fixture = try await CatalogOperationFixture(result: .succeeded, running: false)
    defer { fixture.cleanup() }
    let started = await fixture.runtime.start(service: fixture.service, snapshot: fixture.snapshot)
    #expect(started.succeeded && started.message == "服务已启动")
    let proposal = try await fixture.runtime.prepareStop(
      service: fixture.service, snapshot: fixture.snapshot)
    let stopped = await fixture.runtime.stop(
      proposal, service: fixture.service, snapshot: fixture.snapshot)
    #expect(stopped.succeeded && stopped.message == "服务已停止")
    #expect(await fixture.lifecycle.starts == 1)
    #expect(await fixture.lifecycle.stops == 1)
  }

  @Test func stopPreparationFailureReachesCatalogWithoutLosingType() async throws {
    let fixture = try await CatalogOperationFixture(
      result: .succeeded, running: true, preparationError: .unsafeSession)
    defer { fixture.cleanup() }
    let suite = "devpilot.catalog.operation.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let repository = try ConfigRepository(directory: fixture.directory)
    try await repository.initializeIfMissing(fixture.snapshot.configuration)
    let model = ServiceCatalogModel(
      repository: repository, preferences: ServiceCatalogPreferencesStore(preferences: defaults),
      runtime: fixture.runtime)
    await model.load()
    let operation = try #require(model.prepareStop(serviceID: fixture.service.id, owner: UUID()))
    await operation.value
    #expect(model.operationMessages[fixture.service.id] == DshLifecycleError.unsafeSession.message)
    #expect(model.pendingStop == nil && model.stopConfirmationOwner == nil)
    #expect(model.busyServiceIDs.isEmpty)
    #expect(await fixture.lifecycle.stops == 0)
  }
}
