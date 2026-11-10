import AppKit
import DevPilotCore
import SwiftUI

@main
struct MacDevPilotApp: App {
  @NSApplicationDelegateAdaptor(DevPilotAppDelegate.self) private var delegate

  var body: some Scene {
    MenuBarExtra {
      ServiceMenuView(
        model: delegate.coordinator.dashboard,
        preferences: delegate.coordinator.preferences,
        onOpenSettings: delegate.coordinator.showSettings)
    } label: {
      Image(systemName: "hammer")
        .accessibilityLabel("DevPilot")
        .accessibilityIdentifier("devpilot.statusItem")
    }
    .menuBarExtraStyle(.window)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("设置…", action: delegate.coordinator.showSettings)
          .keyboardShortcut(",", modifiers: .command)
      }
    }
  }
}

@MainActor
final class DevPilotAppDelegate: NSObject, NSApplicationDelegate {
  let coordinator = MaintenanceApplicationCoordinator()

  func applicationDidFinishLaunching(_ notification: Notification) {
    coordinator.runStartupActions()
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    coordinator.login.refresh()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    coordinator.showSettings()
    return true
  }
}

/// App startup and window presentation have a lifetime separate from the popover.
@MainActor
final class MaintenanceApplicationCoordinator {
  let preferences: MaintenancePreferencesStore
  let dashboard: ServiceDashboardModel
  let login: LoginItemModel
  let settings: SettingsWindowController
  private var startupTask: Task<Void, Never>?

  init() {
    let preferences = MaintenancePreferencesStore()
    let dashboard = LocalMaintenanceRuntime.makeModel()
    let login = LoginItemModel(controller: SystemLoginItemController())
    self.preferences = preferences
    self.dashboard = dashboard
    self.login = login
    self.settings = SettingsWindowController(preferences: preferences, login: login)
  }

  func showSettings() { settings.showSettings() }

  func runStartupActions() {
    guard startupTask == nil else { return }
    let savedPreferences = preferences.values
    startupTask = Task { await dashboard.runStartupActions(preferences: savedPreferences) }
  }
}
