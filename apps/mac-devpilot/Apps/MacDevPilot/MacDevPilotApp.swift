import AppKit
import DevPilotCore
import SwiftUI

@main
struct MacDevPilotApp: App {
  @NSApplicationDelegateAdaptor(DevPilotAppDelegate.self) private var delegate

  var body: some Scene {
    MenuBarExtra {
      ServiceMenuView(
        model: delegate.coordinator.catalog,
        onOpenSettings: delegate.coordinator.showSettings,
        ports: delegate.coordinator.ports,
        smartBreak: delegate.coordinator.smartBreak,
        onConfigureService: delegate.coordinator.settings.showService)
    } label: {
      DevPilotStatusItemLabel(smartBreak: delegate.coordinator.smartBreak)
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

private struct DevPilotStatusItemLabel: View {
  let smartBreak: SmartBreakController
  @State private var paused = false

  init(smartBreak: SmartBreakController) {
    self.smartBreak = smartBreak
    _paused = State(
      initialValue: smartBreak.snapshot.phase == .paused || smartBreak.snapshot.phase == .suppressed
    )
  }

  var body: some View {
    Image("MenuBarIcon")
      .renderingMode(.template)
      .overlay(alignment: .bottomTrailing) {
        if paused {
          Image(systemName: "pause.circle.fill")
            .font(.system(size: 8))
            .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
        }
      }
      .accessibilityLabel(paused ? "DevPilot，智能休息已暂停" : "DevPilot")
      .accessibilityIdentifier("devpilot.statusItem")
      .onReceive(
        smartBreak.$snapshot.map { $0.phase == .paused || $0.phase == .suppressed }
          .removeDuplicates()
      ) { paused = $0 }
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

  func applicationWillTerminate(_ notification: Notification) {
    coordinator.shutdown()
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
  let catalog: ServiceCatalogModel
  let ports: PortsViewModel?
  let login: LoginItemModel
  let settings: SettingsWindowController
  let smartBreak: SmartBreakController
  private var startupTask: Task<Void, Never>?
  private var watcherTask: Task<Void, Never>?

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
    let supportDirectory = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/MacDevPilot", isDirectory: true)
    let repository = try? ConfigRepository(directory: supportDirectory)
    let runtime = services.ports.flatMap { ports in
      try? LocalServiceCatalogRuntime(
        dashboard: dashboard, inventory: ports.inventory,
        runnerURL: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/DevPilotRunner"),
        stateDirectory: supportDirectory.appendingPathComponent(
          "ManagedServices", isDirectory: true))
    }
    let catalog = ServiceCatalogModel(
      repository: repository, preferences: ServiceCatalogPreferencesStore(),
      runtime: (runtime as (any ServiceCatalogControlling)?) ?? UnavailableServiceCatalogRuntime(),
      legacy: preferences.values)
    self.preferences = preferences
    self.portsPreferences = portsPreferences
    self.dashboard = dashboard
    self.catalog = catalog
    self.login = login
    let smartBreak = SmartBreakController(presenter: BreakOverlayCoordinator())
    self.smartBreak = smartBreak
    self.settings = SettingsWindowController(
      preferences: preferences, login: login, portsPreferences: portsPreferences, catalog: catalog,
      smartBreak: smartBreak)
    if let ports = services.ports {
      let configuration: @Sendable () async -> DshLaunchConfiguration? = { @MainActor in
        LocalServiceCatalogRuntime.legacyConfiguration(in: catalog.activeSnapshot)
      }
      let associations = CatalogServiceAssociations(
        base: ports.associations,
        protectedFootprints: {
          guard let runtime else { throw DomainError.missingTool }
          return try await runtime.protectedFootprints()
        }, configuration: { @MainActor in catalog.activeSnapshot })
      let catalogPorts = LocalPortsServices(
        inventory: ports.inventory, scanner: ports.scanner, associations: associations,
        details: ports.details, audit: ports.audit)
      let generic = SafeProcessTerminator(
        inventory: ports.inventory, associations: associations, audit: ports.audit,
        policy: portsPolicy, configuration: configuration)
      let service =
        services.dshLifecycle == nil
        ? nil
        : PortServiceStopRouter(
          inventory: ports.inventory, associations: associations, audit: ports.audit,
          dispatcher: dashboard, policy: portsPolicy,
          configuration: { @MainActor in
            guard
              let value = LocalServiceCatalogRuntime.legacyConfiguration(in: catalog.activeSnapshot)
            else { throw DomainError.invalidRequest }
            return value
          })
      self.ports = PortsViewModel(
        services: catalogPorts, preferences: portsPreferences, generalTerminator: generic,
        serviceTerminator: service,
        configuration: { @MainActor in
          LocalServiceCatalogRuntime.legacyConfiguration(in: catalog.activeSnapshot)
        })
    } else {
      self.ports = nil
    }
  }

  func showSettings() { settings.showSettings() }

  func runStartupActions() {
    guard startupTask == nil else { return }
    smartBreak.start()
    startupTask = Task { await catalog.startup() }
    watcherTask = Task { await catalog.watchConfiguration() }
  }

  func shutdown() {
    // Termination must close windows synchronously, without another run-loop turn.
    smartBreak.shutdown()
    startupTask?.cancel()
    startupTask = nil
    watcherTask?.cancel()
    watcherTask = nil
  }
}
