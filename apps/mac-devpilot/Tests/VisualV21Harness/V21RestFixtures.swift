import AppKit
import DevPilotCore
import DevPilotPetCore
import DevPilotPetUI
import SwiftUI

@MainActor
enum V21RestFixtures {
  static func capture(_ snapshot: VisualV21Snapshot, scratch: URL) async throws {
    try assertLegacyAmbientUpgrade()

    let defaults = snapshot.defaults
    let clock = VisualRestClock()
    let store = SmartBreakPreferencesStore(preferences: defaults)
    var values = store.values
    values.enabled = true
    try store.save(values)
    let rest = controller(store: store, clock: clock)
    rest.start()
    defer { rest.shutdown() }

    let petStore = PetPreferencesStore(defaults: defaults)
    try petStore.save(PetPreferences(enabled: false, reducedMotion: true))
    let stage = PetStageCoordinator(
      store: petStore,
      repository: PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: []),
      importer: PetPackImporter(petsDirectory: scratch.appendingPathComponent("rest-pets")),
      radarDirectory: scratch.appendingPathComponent("rest-pet-radar"),
      clock: { clock.displayDate })
    let market = PetMarketController(
      stage: stage, fetcher: NoNetworkPetMarketFetcher(),
      registryStore: PetMarketRegistryStore(defaults: defaults),
      diskCache: PetMarketDiskCache(
        cacheDirectory: scratch.appendingPathComponent("rest-pet-cache")))
    defer {
      market.shutdown()
      stage.shutdown()
    }
    let maintenance = MaintenancePreferencesStore(preferences: defaults)
    let ports = PortsPreferencesStore(preferences: defaults)
    let login = LoginItemModel(controller: VisualRestLogin())

    func settings(pane: SettingsPane, restAppearance: Bool = false) -> some View {
      SettingsView(
        preferences: maintenance, login: login, portsPreferences: ports, initialPane: pane,
        smartBreak: rest,
        petSettingsBuilder: { AnyView(PetSettingsView(stage: stage, market: market)) },
        fileSearchSettingsBuilder: { AnyView(EmptyView()) },
        workflowSettingsBuilder: { AnyView(EmptyView()) },
        gatewaySettingsBuilder: { AnyView(EmptyView()) },
        shortcutSettingsBuilder: { _ in AnyView(EmptyView()) }
      )
      .environment(\.smartBreakRestAppearanceInitiallyOpen, restAppearance)
      .environment(\.smartBreakPreviewDate, clock.displayDate)
    }

    try await snapshot.capture("S07") { settings(pane: .smartBreak) }
    try await snapshot.capture("S08") { settings(pane: .pet) }
    try await snapshot.capture("S16") { settings(pane: .smartBreak, restAppearance: true) }

    let catalog = try await makeCatalog(defaults: defaults, scratch: scratch)
    func menuView(pauseOpen: Bool = false) -> some View {
      ServiceMenuView(
        model: catalog, onOpenSettings: {}, smartBreak: rest, onOpenClipboard: {},
        onOpenQuickCommand: {}, initialTab: .smartBreak
      )
      .environment(\.smartBreakShowsPauseMenu, pauseOpen)
      .devPilotAppearance()
    }

    clock.advance(425, controller: rest)
    precondition(SmartBreakTime.clock(rest.snapshot.elapsedWorkSeconds) == "07:05")
    precondition(SmartBreakTime.clock(rest.snapshot.remainingWorkSeconds) == "52:55")
    try await snapshot.capture("M03") { menuView() }
    try await snapshot.capture("M06") { menuView(pauseOpen: true) }
    for (id, theme) in [("T13", DevPilotTheme.daylight), ("T23", .pine), ("T33", .dusk)] {
      try await snapshot.capture(id, theme: theme) { menuView() }
    }
    try await snapshot.capture("W400-SmartBreak", menu: .compact) { menuView() }
    try await snapshot.capture("W540-SmartBreak", menu: .wide) { menuView() }
    rest.pause(minutes: nil, meeting: true)
    precondition(rest.snapshot.phase == .paused && rest.snapshot.pause?.meetingMode == true)
    try await snapshot.capture("M07") { menuView() }
    rest.resume()

    // A fresh start keeps the renderer fixtures independent of M07's resume grace.
    let renderer = controller(store: store, clock: clock)
    renderer.start()
    defer { renderer.shutdown() }
    renderer.toggleScreensaver()
    clock.advance(1, controller: renderer)
    precondition(renderer.snapshot.sessionKind == .manualScreensaver)
    precondition(SmartBreakTime.clock(renderer.snapshot.elapsedBreakSeconds) == "00:01")
    try await snapshot.capture("R01") {
      restScreen(.screenRest, controller: renderer, date: clock.displayDate)
    }
    try await snapshot.capture("R03") {
      restScreen(.dim, controller: renderer, date: clock.displayDate)
    }
    renderer.toggleScreensaver()
    renderer.startBreakNow()
    clock.advance(18, controller: renderer)
    precondition(renderer.snapshot.sessionKind == .scheduled)
    precondition(SmartBreakTime.clock(renderer.snapshot.remainingBreakSeconds) == "02:42")
    try await snapshot.capture("R02") {
      restScreen(.timedBreak, controller: renderer, date: clock.displayDate)
    }

    precondition(SmartBreakTime.clock(3600) == "60:00")
    precondition(SmartBreakTime.clock(3601) == "1:00:01")
    var portraitBreak = renderer.snapshot
    portraitBreak.remainingBreakSeconds = 3601
    try await snapshot.capture("R02-portrait") {
      SmartBreakRestScreen(
        scene: .timedBreak, snapshot: portraitBreak, settings: renderer.settings,
        date: clock.displayDate, decorates: false)
    }
    precondition(SmartBreakRestScreen.remainingFraction(remaining: 162, elapsed: 18) == 0.9)
    precondition(SmartBreakRestScreen.remainingFraction(remaining: .infinity, elapsed: 18) == 0)
    precondition(SmartBreakRestScreen.remainingFraction(remaining: 0, elapsed: 0) == 0)
    let storedSchedule = store.values
    defaults.set(false, forKey: SmartBreakRestAppearanceKey.date)
    precondition(store.values == storedSchedule && renderer.snapshot.sessionKind == .scheduled)
    defaults.removeObject(forKey: SmartBreakRestAppearanceKey.date)
  }

  private static func assertLegacyAmbientUpgrade() throws {
    let suite = "devpilot.visual.rest-upgrade.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw FixtureError.missingUpgradeDefaults
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    let backgroundKey = SmartBreakRestAppearanceKey.background
    let settingsKey = SmartBreakPreferencesStore.storageKey

    var legacySettings = SmartBreakSettings()
    legacySettings.enabled = true
    legacySettings.overlayTheme = .breathingHalo
    legacySettings.ambientAnimationEnabled = true
    try SmartBreakPreferencesStore(preferences: defaults).save(legacySettings)
    let savedSettings = defaults.data(forKey: settingsKey)
    let clock = VisualRestClock()
    let rest = controller(store: SmartBreakPreferencesStore(preferences: defaults), clock: clock)
    rest.start()
    defer { rest.shutdown() }
    rest.startBreakNow()
    clock.advance(18, controller: rest)
    let timedBreak = rest.snapshot

    func backgroundPreference() -> AppStorage<SmartBreakRestBackground> {
      AppStorage(
        wrappedValue: SmartBreakRestBackground.legacyDefault, backgroundKey, store: defaults)
    }

    let theme = rest.settings.overlayTheme
    guard timedBreak.phase == .breakActive, timedBreak.sessionKind == .scheduled,
      theme == .breathingHalo, rest.settings.ambientAnimationEnabled,
      defaults.object(forKey: backgroundKey) == nil,
      backgroundPreference().wrappedValue.usesAmbientTheme(theme)
    else { throw FixtureError.legacyAmbientBackgroundLost }

    backgroundPreference().wrappedValue = .lake
    let selectedBackground = backgroundPreference().wrappedValue
    guard selectedBackground == .lake, !selectedBackground.usesAmbientTheme(theme),
      defaults.data(forKey: settingsKey) == savedSettings,
      rest.settings == legacySettings, rest.snapshot == timedBreak
    else { throw FixtureError.lakePreferenceChangedLegacySettings }

    defaults.removeObject(forKey: backgroundKey)
    guard backgroundPreference().wrappedValue.usesAmbientTheme(theme) else {
      throw FixtureError.legacyAmbientBackgroundLost
    }
  }

  private static func restScreen(
    _ scene: SmartBreakRestScene, controller: SmartBreakController, date: Date
  ) -> some View {
    SmartBreakRestScreen(
      scene: scene, snapshot: controller.snapshot, settings: controller.settings, date: date,
      decorates: false)
  }

  private static func controller(
    store: SmartBreakPreferencesStore, clock: VisualRestClock
  ) -> SmartBreakController {
    SmartBreakController(
      store: store, presenter: VisualRestPresenter(), monitor: VisualRestMonitor(),
      hotKey: VisualRestShortcut(), monotonicNow: { clock.uptime }, wallNow: { clock.wallTime },
      automaticallyTicks: false)
  }

  private static func makeCatalog(
    defaults: UserDefaults, scratch: URL
  ) async throws -> ServiceCatalogModel {
    let folder = scratch.appendingPathComponent("rest-catalog", isDirectory: true)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let repository = try ConfigRepository(directory: folder)
    let service = ServiceCatalogRecipes.colima()
    try await repository.initializeIfMissing(
      DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: [service]))
    let catalog = ServiceCatalogModel(
      repository: repository,
      preferences: ServiceCatalogPreferencesStore(preferences: defaults),
      runtime: VisualRestServiceRuntime())
    await catalog.load()
    catalog.refresh(serviceID: service.id)
    for _ in 0..<100 {
      if catalog.observations[service.id]?.status == .portConflict { return catalog }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw FixtureError.missingCatalogObservation
  }

  private enum FixtureError: Error {
    case missingCatalogObservation
    case missingUpgradeDefaults
    case legacyAmbientBackgroundLost
    case lakePreferenceChangedLegacySettings
  }
}

@MainActor
private final class VisualRestClock {
  var uptime: TimeInterval = 100
  let displayDate = Calendar.current.date(
    from: DateComponents(year: 2026, month: 12, day: 14, hour: 23, minute: 33))!
  var wallTime: Date { displayDate.addingTimeInterval(uptime - 100) }

  func advance(_ seconds: TimeInterval, controller: SmartBreakController) {
    let deadline = uptime + seconds
    while uptime < deadline {
      uptime = min(deadline, uptime + 5)
      controller.refresh()
    }
  }
}

@MainActor
private final class VisualRestMonitor: SmartBreakMonitoring {
  let capabilityNotes: [String] = []
  func start(
    settings: SmartBreakSettings, onChange: @escaping @MainActor (SmartBreakMonitorEvent) -> Void
  ) {}
  func stop() {}
  func sample(settings: SmartBreakSettings, now: TimeInterval) -> SmartPauseSnapshot {
    var signals = SmartPauseSnapshot()
    signals.observedAt = now
    signals.displayMirroring = false
    signals.externalDisplayConnected = false
    signals.cameraInUse = false
    signals.fullScreen = false
    signals.frontmostBundleIdentifier = "devpilot.visual.rest"
    signals.idleSeconds = 0
    return signals
  }
}

@MainActor
private final class VisualRestPresenter: SmartBreakPresenting {
  func render(
    snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions
  ) -> Bool { true }
  func dismiss() {}
}

@MainActor
private final class VisualRestShortcut: SmartBreakHotKeyControlling {
  private(set) var isRegistered = false
  let registrationError: String? = nil
  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    isRegistered = true
    return true
  }
  func unregister() { isRegistered = false }
}

@MainActor
private final class VisualRestLogin: LoginItemControlling {
  let status: LoginItemStatus = .notRegistered
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}

private struct VisualRestServiceRuntime: ServiceCatalogControlling {
  func updateConfiguration(_ snapshot: ConfigSnapshot?) async {}

  func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    .init(status: .portConflict, message: "示例端口冲突")
  }

  func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async -> CatalogOperationOutcome
  {
    .init(succeeded: false, message: "显示夹具不执行服务操作")
  }

  func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    throw CancellationError()
  }

  func stop(
    _ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot
  ) async -> CatalogOperationOutcome {
    .init(succeeded: false, message: "显示夹具不执行服务操作")
  }

  func cancelStop(_ proposal: CatalogStopProposal) async {}
}
