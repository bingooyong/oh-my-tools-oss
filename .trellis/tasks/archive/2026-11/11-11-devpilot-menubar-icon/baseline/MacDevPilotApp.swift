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
        onOpenSettings: delegate.coordinator.showSettings,
        ports: delegate.coordinator.ports)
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
  let portsPreferences: PortsPreferencesStore
  let dashboard: ServiceDashboardModel
  let ports: PortsViewModel?
  let login: LoginItemModel
  let settings: SettingsWindowController
  private var startupTask: Task<Void, Never>?

  init() {
    let preferences = MaintenancePreferencesStore()
    let portsPreferences = PortsPreferencesStore()
    let portsPolicy: @Sendable () async -> PortsPolicySnapshot = { @MainActor in
      portsPreferences.currentPolicy()
    }
    let services = LocalMaintenanceRuntime.makeServices(portsPolicy: portsPolicy)
    let dashboard = ServiceDashboardModel(
      colima: services.colima, dsh: services.dsh, dshLifecycle: services.dshLifecycle)
    let login = LoginItemModel(controller: SystemLoginItemController())
    self.preferences = preferences
    self.portsPreferences = portsPreferences
    self.dashboard = dashboard
    self.login = login
    self.settings = SettingsWindowController(
      preferences: preferences, login: login, portsPreferences: portsPreferences)
    if let ports = services.ports {
      let configuration: @Sendable () async -> DshLaunchConfiguration? = { @MainActor in
        try? preferences.dshConfiguration()
      }
      let generic = SafeProcessTerminator(
        inventory: ports.inventory, associations: ports.associations, audit: ports.audit,
        policy: portsPolicy, configuration: configuration)
      let service =
        services.dshLifecycle == nil
        ? nil
        : PortServiceStopRouter(
          inventory: ports.inventory, associations: ports.associations, audit: ports.audit,
          dispatcher: dashboard, policy: portsPolicy,
          configuration: { @MainActor in try preferences.dshConfiguration() })
      self.ports = PortsViewModel(
        services: ports, preferences: portsPreferences, generalTerminator: generic,
        serviceTerminator: service,
        configuration: { @MainActor in try? preferences.dshConfiguration() })
    } else {
      self.ports = nil
    }
  }

  func showSettings() { settings.showSettings() }

  func runStartupActions() {
    guard startupTask == nil else { return }
    let savedPreferences = preferences.values
    startupTask = Task { await dashboard.runStartupActions(preferences: savedPreferences) }
  }
}
