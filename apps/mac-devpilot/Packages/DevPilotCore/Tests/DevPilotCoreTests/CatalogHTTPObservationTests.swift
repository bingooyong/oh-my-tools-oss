import Foundation
import Testing

@testable import DevPilotCore

private struct CatalogHTTPColima: ColimaMaintaining {
  func refresh() async -> ColimaMaintenanceStatus { .init(status: .unknown, checkedAt: Date()) }
  func start() async -> OperationOutcome { .failed(.unsupportedAction) }
  func stop() async -> OperationOutcome { .failed(.unsupportedAction) }
}

private actor CatalogHTTPDsh: DshStatusChecking {
  let value: DshStatusSnapshot
  private(set) var refreshes = 0
  init(_ value: DshStatusSnapshot) { self.value = value }
  func refresh() async -> DshStatusSnapshot {
    refreshes += 1
    return value
  }
}

private struct CatalogHTTPInventory: PortInventoryProviding {
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    .init(
      result: .init(scope: scope, observedAt: Date(), elapsed: .zero, sockets: [], status: .ready),
      generation: 1)
  }
}

@Suite("Catalog HTTP diagnostics")
@MainActor
struct CatalogHTTPObservationTests {
  @Test(arguments: [401, 403, 405, 500])
  func legacyRuntimePreservesHTTPWithoutGrantingCapabilities(statusCode: Int) async throws {
    let observation = LoopbackHTTPObservation(statusCode: statusCode)
    let result = try await legacyObservation(http: observation)
    #expect(result.status == .unhealthy)
    #expect(result.http == observation)
    #expect(!result.canStart && !result.canStop)
    #expect(result.listenerPIDs == [123])
    #expect(result.checkedAt == Date(timeIntervalSince1970: 100))
    #expect(result.detailMessage.contains("HTTP \(statusCode)"))
    if statusCode == 401 {
      #expect(result.statusTitle == "需要认证")
      #expect(result.detailMessage.contains("不携带浏览器登录凭据"))
    } else if statusCode == 403 {
      #expect(result.statusTitle == "访问受限")
    } else {
      #expect(result.statusTitle == "健康检查异常")
    }
  }

  @Test func legacyRuntimePreservesTransportErrorAndConflictPrecedence() async throws {
    let timedOut = try await legacyObservation(http: .init(error: .timedOut))
    #expect(timedOut.status == .unhealthy)
    #expect(timedOut.http?.error == .timedOut)
    #expect(timedOut.statusTitle == "健康检查异常")
    #expect(timedOut.detailMessage == "HTTP 健康检查超时。")

    let conflict = try await legacyObservation(http: .init(statusCode: 401), session: .absent)
    #expect(conflict.status == .portConflict)
    #expect(conflict.statusTitle == "端口冲突")
    #expect(conflict.detailMessage.isEmpty)
    #expect(conflict.conflictingPorts == [3080])
    #expect(!conflict.canStart && !conflict.canStop)
  }

  @Test func httpDetailsDoNotOverrideRuntimeMessagesOrAcceptedHealth() {
    let failure = CatalogServiceObservation(
      status: .unhealthy, message: "保留运行错误", http: .init(statusCode: 401))
    #expect(failure.detailMessage == "保留运行错误")
    let accepted = CatalogServiceObservation(
      status: .running, canStop: true, http: .init(statusCode: 401))
    #expect(accepted.statusTitle == "运行中")
    #expect(accepted.detailMessage.isEmpty)
    #expect(accepted.canStop && !accepted.canStart)
    let missing = CatalogServiceObservation(status: .unhealthy)
    #expect(missing.statusTitle == "健康检查异常" && missing.detailMessage.isEmpty)
    for status in [ServiceStatus.unknown, .external, .notInstalled, .starting, .stopping] {
      let value = CatalogServiceObservation(status: status, http: .init(statusCode: 403))
      #expect(value.statusTitle != "访问受限")
      #expect(value.detailMessage.isEmpty)
    }
  }

  private func legacyObservation(
    http: LoopbackHTTPObservation, session: DshCheckState = .present
  ) async throws -> CatalogServiceObservation {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = CatalogHTTPDsh(
      .init(
        session: session, port: .present, listenerPIDs: [123], httpStatus: http.statusCode,
        httpError: http.error, checkedAt: Date(timeIntervalSince1970: 100)))
    // No lifecycle provider, real tools or production HTTP requests are available to this bridge.
    let dashboard = ServiceDashboardModel(colima: CatalogHTTPColima(), dsh: source)
    let runtime = try LocalServiceCatalogRuntime(
      dashboard: dashboard, inventory: CatalogHTTPInventory(),
      runnerURL: dir.appendingPathComponent("missing-runner"), stateDirectory: dir,
      searchDirectories: [dir])
    let service = ServiceCatalogRecipes.dsh(workingDirectory: dir.path)
    let snapshot = try ConfigSnapshot(
      configuration: .init(
        schemaVersion: 1, settings: .init(), toolPaths: .init(), services: [service]))
    await runtime.updateConfiguration(snapshot)
    let result = await runtime.observe(service: service, snapshot: snapshot)
    #expect(await source.refreshes == 1)
    return result
  }
}
