import AppKit
import Combine
import DevPilotCore
import Foundation

enum ChromeOpenError: Error { case notInstalled }

@MainActor protocol ChromeOpening {
  func open(_ url: URL) async throws
}

@MainActor struct WorkspaceChromeOpener: ChromeOpening {
  func open(_ url: URL) async throws {
    _ = try LoopbackURLPolicy.validate(url.absoluteString)
    let workspace = NSWorkspace.shared
    guard let chrome = workspace.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
      throw ChromeOpenError.notInstalled
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    configuration.promptsUserIfNeeded = false
    _ = try await workspace.open([url], withApplicationAt: chrome, configuration: configuration)
  }
}

/// Explicit navigation has no service lifecycle, trust, persistence or polling side effects.
@MainActor final class ServiceBrowserController: ObservableObject {
  @Published private(set) var messages: [String: String] = [:]
  @Published private(set) var openingServiceIDs: Set<String> = []
  private let opener: any ChromeOpening

  init(opener: any ChromeOpening = WorkspaceChromeOpener()) { self.opener = opener }

  func canOpen(serviceID: String, url: URL, revision: String, catalog: ServiceCatalogModel) -> Bool
  {
    guard !catalog.isReadOnly, catalog.revision == revision,
      let snapshot = catalog.activeSnapshot,
      let service = snapshot.configuration.services.first(where: { $0.id == serviceID }),
      ServiceAccessInfo(service: service).browserURL == url,
      catalog.observations[serviceID]?.status != .portConflict,
      !openingServiceIDs.contains(serviceID)
    else { return false }
    return true
  }

  @discardableResult func open(
    serviceID: String, url: URL, revision: String, catalog: ServiceCatalogModel
  ) -> Task<Void, Never>? {
    guard canOpen(serviceID: serviceID, url: url, revision: revision, catalog: catalog) else {
      return nil
    }
    openingServiceIDs.insert(serviceID)
    if messages[serviceID] != nil { messages[serviceID] = nil }
    return Task {
      defer { openingServiceIDs.remove(serviceID) }
      // Recheck after the task is scheduled; a configuration refresh may have intervened.
      guard !catalog.isReadOnly, catalog.revision == revision,
        let service = catalog.activeSnapshot?.configuration.services.first(where: {
          $0.id == serviceID
        }), ServiceAccessInfo(service: service).browserURL == url,
        catalog.observations[serviceID]?.status != .portConflict
      else { return }
      do {
        try await opener.open(url)
      } catch {
        guard catalog.revision == revision else { return }
        messages[serviceID] =
          error is ChromeOpenError
          ? "未找到 Google Chrome，请先安装后重试。"
          : "无法在 Chrome 中打开此地址，请重试。"
      }
    }
  }
}
