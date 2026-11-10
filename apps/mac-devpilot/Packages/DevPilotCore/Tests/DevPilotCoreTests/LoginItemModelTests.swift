import Foundation
import Testing

@testable import DevPilotCore

@MainActor
private final class FixtureLoginController: LoginItemControlling {
  var status: LoginItemStatus = .notRegistered
  var resultStatus: LoginItemStatus = .enabled
  var fails = false
  var gate: CheckedContinuation<Void, Never>?
  var shouldWait = false
  var calls: [Bool] = []
  var settingsCalls = 0

  func setEnabled(_ enabled: Bool) async throws {
    calls.append(enabled)
    if shouldWait { await withCheckedContinuation { gate = $0 } }
    if fails { throw DomainError.queryFailed }
    status = enabled ? resultStatus : .notRegistered
  }

  func release() {
    gate?.resume()
    gate = nil
  }

  func openSystemSettings() { settingsCalls += 1 }
}

@Suite("Login item model", .timeLimit(.minutes(1)))
@MainActor
struct LoginItemModelTests {
  @Test func initializationAndRefreshReadActualStateWithoutRegistration() {
    let controller = FixtureLoginController()
    let model = LoginItemModel(controller: controller)
    #expect(model.status == .notRegistered)
    controller.status = .requiresApproval
    model.refresh()
    #expect(model.status == .requiresApproval)
    #expect(controller.calls.isEmpty)
    #expect(controller.settingsCalls == 0)
  }

  @Test func enablingReportsApprovalInsteadOfPretendingEnabled() async {
    let controller = FixtureLoginController()
    controller.resultStatus = .requiresApproval
    let model = LoginItemModel(controller: controller)
    await model.setEnabled(true)
    #expect(model.status == .requiresApproval)
    #expect(model.errorMessage == nil)
    await model.setEnabled(true)
    #expect(controller.calls == [true])
    model.openSystemSettings()
    #expect(controller.settingsCalls == 1)
    controller.status = .enabled
    model.refresh()
    #expect(model.status == .enabled)
    await model.setEnabled(false)
    #expect(model.status == .notRegistered)
    #expect(controller.calls == [true, false])
  }

  @Test func failedRegistrationKeepsSystemTruthAndActionableError() async {
    let controller = FixtureLoginController()
    controller.fails = true
    let model = LoginItemModel(controller: controller)
    await model.setEnabled(true)
    #expect(model.status == .notRegistered)
    #expect(model.errorMessage != nil)
    #expect(!model.isUpdating)
  }

  @Test func overlappingRequestsDoNotRaceSystemRegistration() async {
    let controller = FixtureLoginController()
    controller.shouldWait = true
    let model = LoginItemModel(controller: controller)
    let enable = Task { await model.setEnabled(true) }
    while controller.gate == nil { await Task.yield() }
    #expect(model.isUpdating)
    await model.setEnabled(false)
    #expect(controller.calls == [true])
    controller.release()
    await enable.value
    #expect(model.status == .enabled)
    #expect(!model.isUpdating)
  }
}
