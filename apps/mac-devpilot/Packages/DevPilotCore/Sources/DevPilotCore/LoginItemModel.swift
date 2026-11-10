import Combine
import Foundation

public enum LoginItemStatus: String, Equatable, Sendable {
  case notRegistered, enabled, requiresApproval, notFound
}

@MainActor
public protocol LoginItemControlling {
  var status: LoginItemStatus { get }
  func setEnabled(_ enabled: Bool) async throws
  func openSystemSettings()
}

@MainActor
public final class LoginItemModel: ObservableObject {
  @Published public private(set) var status: LoginItemStatus
  @Published public private(set) var isUpdating = false
  @Published public private(set) var errorMessage: String?
  private let controller: any LoginItemControlling

  public init(controller: any LoginItemControlling) {
    self.controller = controller
    self.status = controller.status
  }

  public func refresh() { status = controller.status }

  public func setEnabled(_ enabled: Bool) async {
    guard !isUpdating else { return }
    refresh()
    errorMessage = nil
    if enabled && (status == .enabled || status == .requiresApproval) { return }
    if !enabled && status == .notRegistered { return }
    isUpdating = true
    defer {
      status = controller.status
      isUpdating = false
    }
    do {
      try await controller.setEnabled(enabled)
    } catch {
      // System errors can carry paths/implementation details; present a bounded diagnostic.
      errorMessage = "无法更新登录启动，请检查系统设置中的登录项。"
    }
  }

  public func openSystemSettings() { controller.openSystemSettings() }
}
