import AppKit
import DevPilotCore
import SwiftUI

@MainActor
enum V21ServicesFixtures {
  static func capture(_ snapshot: VisualV21Snapshot, scratch: URL) async throws {
    let directory = scratch.appendingPathComponent("services-catalog", isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let repository = try ConfigRepository(directory: directory)
    let services = [
      ServiceCatalogRecipes.colima(),
      service("hermes.fixture", "Hermes Gateway", 8644),
      service("miner.fixture", "MinerU WebUI", 7860, enabled: false),
      service("paseo.daemon", "Paseo Dev Daemon", 5401),
      service("paseo.web", "Paseo Web App", 8091),
      service("dsh.fixture", "DeepSeek Harness", 3080),
    ]
    try await repository.initializeIfMissing(
      DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: services))
    let confirmation = ConfirmationArbiterStore()
    let catalog = ServiceCatalogModel(
      repository: repository,
      preferences: ServiceCatalogPreferencesStore(preferences: snapshot.defaults),
      runtime: VisualServiceRuntime(), confirmationStore: confirmation)
    await catalog.load()
    for (index, service) in services.enumerated() {
      var preference = catalog.preference(for: service.id)
      preference.sortIndex = index
      preference.visible = true
      try catalog.setPreference(preference, for: service.id)
      if service.enabled, service.kind == .tmuxProcess {
        await catalog.approve(serviceID: service.id, expectedRevision: catalog.revision)
      }
      if service.enabled { catalog.refresh(serviceID: service.id) }
    }
    try await waitFor { catalog.observations.count >= services.filter(\.enabled).count }

    let preferences = PortsPreferencesStore(preferences: snapshot.defaults)
    var values = preferences.values
    values.favorites = [3306]
    values.refreshOnOpen = false
    values.enableTermination = false
    try preferences.save(values)
    let ports = PortsViewModel(
      services: LocalPortsServices(
        inventory: PortInventoryService(scanner: VisualPortScanner()),
        associations: VisualPortAssociations(), details: VisualPortDetails(),
        audit: VisualPortAudit()),
      preferences: preferences, generalTerminator: nil, serviceTerminator: nil,
      configuration: { nil }, confirmationStore: confirmation)
    ports.setVisible(true)
    defer { ports.setVisible(false) }
    await ports.refresh()?.value
    guard ports.rows.count == 8 else { throw FixtureError.missingFixtureState }

    let rest = SmartBreakController(
      store: SmartBreakPreferencesStore(preferences: snapshot.defaults),
      presenter: VisualMenuRestPresenter(), hotKey: VisualMenuShortcut(), automaticallyTicks: false)

    func menuView(
      _ tab: MenuTab, expanded: String? = nil, route: MenuPortRoute? = nil
    ) -> some View {
      ServiceMenuView(
        model: catalog, onOpenSettings: {}, ports: ports, smartBreak: rest,
        onOpenClipboard: {}, onOpenQuickCommand: {}, confirmationStore: confirmation,
        onOpenPortsPreferences: {},
        initialTab: tab, initialServiceID: expanded, initialPortRoute: route
      )
      .devPilotAppearance()
    }

    try await snapshot.capture("M01") { menuView(.services) }
    try await snapshot.capture("M02") { menuView(.ports) }
    try await snapshot.capture("M04") { menuView(.services, expanded: "hermes.fixture") }

    ports.query = "FinderSync"
    ports.filter = .currentUser
    ports.showOccupants(of: 8644)
    try await waitFor { ports.selectedRow?.port == 8644 && !ports.isLoadingDetails }
    try await snapshot.capture("M05") {
      menuView(
        .ports,
        route: MenuPortRoute(serviceID: "hermes.fixture", serviceName: "Hermes Gateway"))
    }
    ports.clearOccupants()
    guard ports.query == "FinderSync", ports.filter == .currentUser else {
      throw FixtureError.missingFixtureState
    }
    ports.query = ""
    ports.filter = .all

    guard let listener = ports.rows.first(where: { $0.port == 1025 }) else {
      throw FixtureError.missingFixtureState
    }
    ports.showDetails(for: listener)
    try await waitFor { ports.detailsResult?.identity != nil && ports.isSelected(listener) }
    try await snapshot.capture("M08") { menuView(.ports) }
    ports.closeDetails()

    for item in [("T1", DevPilotTheme.daylight), ("T2", .pine), ("T3", .dusk)] {
      try await snapshot.capture(item.0 + "1", theme: item.1) { menuView(.services) }
      try await snapshot.capture(item.0 + "2", theme: item.1) { menuView(.ports) }
    }
    for item in [("W400-", DevPilotMenuSize.compact), ("W540-", .wide)] {
      try await snapshot.capture(item.0 + "Services", menu: item.1) { menuView(.services) }
      try await snapshot.capture(item.0 + "Ports", menu: item.1) { menuView(.ports) }
    }

    let settings = MaintenancePreferencesStore(preferences: snapshot.defaults)
    let login = LoginItemModel(controller: VisualServiceLogin())
    let editor = ServicesSettingsEditor(catalog: catalog)
    let navigation = SettingsNavigation()
    func settingsView(
      editor: ServicesSettingsEditor, navigation: SettingsNavigation, portsModel: PortsViewModel
    ) -> some View {
      SettingsView(
        preferences: settings, login: login, portsPreferences: preferences, catalog: catalog,
        servicesEditor: editor, smartBreak: rest, navigation: navigation,
        confirmationStore: confirmation,
        petSettingsBuilder: { AnyView(EmptyView()) },
        fileSearchSettingsBuilder: { AnyView(EmptyView()) },
        workflowSettingsBuilder: { AnyView(EmptyView()) },
        gatewaySettingsBuilder: { AnyView(EmptyView()) },
        portsModel: portsModel, shortcutSettingsBuilder: { _ in AnyView(EmptyView()) })
    }
    editor.select("paseo.web")
    try await snapshot.capture("S01") {
      settingsView(editor: editor, navigation: navigation, portsModel: ports)
    }

    values.favorites = [3000]
    try preferences.save(values)
    let managementPorts = PortsViewModel(
      services: LocalPortsServices(
        inventory: PortInventoryService(scanner: VisualPortScanner(management: true)),
        associations: VisualPortAssociations(), details: VisualPortDetails(),
        audit: VisualPortAudit()),
      preferences: preferences, generalTerminator: nil, serviceTerminator: nil,
      configuration: { nil }, confirmationStore: confirmation)
    managementPorts.setPresentationVisible(true, for: .management)
    defer { managementPorts.setPresentationVisible(false, for: .management) }
    await managementPorts.refresh()?.value
    guard managementPorts.rows.count == 6,
      let conflictListener = managementPorts.rows.first(where: { $0.port == 8644 })
    else {
      throw FixtureError.missingFixtureState
    }
    managementPorts.showDetails(for: conflictListener)
    try await waitFor {
      managementPorts.detailsResult?.identity != nil && managementPorts.isSelected(conflictListener)
    }
    navigation.pane = .ports
    try await snapshot.capture("S02") {
      #if DEV_PILOT_UI_FIXTURES
        settingsView(editor: editor, navigation: navigation, portsModel: managementPorts)
          .environment(\.devPilotFixtureOwnsPortVisibility, true)
      #else
        settingsView(editor: editor, navigation: navigation, portsModel: managementPorts)
      #endif
    }
    managementPorts.setPresentationVisible(false, for: .management)

    navigation.pane = .services
    editor.updatePorts("8092")
    guard editor.hasChanges else { throw FixtureError.missingFixtureState }
    try await snapshot.capture("S11") {
      settingsView(editor: editor, navigation: navigation, portsModel: ports)
    }
    editor.discard()

    editor.select("hermes.fixture")
    try await snapshot.capture("S12") {
      settingsView(editor: editor, navigation: navigation, portsModel: ports)
    }

    let stopEditor = ServicesSettingsEditor(catalog: catalog)
    stopEditor.select("paseo.web")
    let stopNavigation = SettingsNavigation()
    guard let preparation = stopEditor.prepareStop(owner: stopNavigation.stopOwner) else {
      throw FixtureError.stopUnavailable
    }
    await preparation.value
    guard catalog.pendingStop?.serviceID == "paseo.web" else {
      throw FixtureError.stopProposalUnavailable
    }
    defer { catalog.cancelStop(owner: stopNavigation.stopOwner) }
    try await snapshot.capture("S13") {
      settingsView(editor: stopEditor, navigation: stopNavigation, portsModel: ports)
    }
  }

  private static func service(
    _ id: String, _ name: String, _ port: UInt16, enabled: Bool = true
  ) -> ServiceDefinition {
    ServiceDefinition(
      id: id, name: name, enabled: enabled,
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: id.replacingOccurrences(of: ".", with: "-"),
          workingDirectory: "/synthetic/" + id, executable: "/synthetic/bin/node",
          arguments: [], unsetEnvironment: [], environment: [:],
          logFile: "/synthetic/logs/" + id + ".log", expectedPorts: [Int(port)],
          health: HTTPHealthConfiguration(url: "http://127.0.0.1:\(port)/"))))
  }

  private static func waitFor(_ condition: () -> Bool) async throws {
    for _ in 0..<100 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw FixtureError.missingFixtureState
  }

  private enum FixtureError: Error {
    case missingFixtureState, stopUnavailable, stopProposalUnavailable
  }
}

private struct VisualServiceRuntime: ServiceCatalogControlling {
  func updateConfiguration(_ snapshot: ConfigSnapshot?) async {}

  func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    let checked = Date(timeIntervalSince1970: 1_700_000_000)
    return switch service.id {
    case "colima.default":
      .init(status: .unknown, message: "无法读取完整状态", checkedAt: checked)
    case "hermes.fixture":
      .init(
        status: .portConflict, message: "冲突解除前无法启动或打开网页。",
        checkedAt: checked, listenerPIDs: [9128], conflictingPorts: [8644])
    case "paseo.web":
      .init(status: .running, canStop: true, checkedAt: checked)
    default:
      .init(status: .stopped, canStart: true, checkedAt: checked)
    }
  }

  func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async -> CatalogOperationOutcome
  {
    .init(succeeded: false, message: "显示夹具不执行服务操作")
  }

  func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    .init(
      serviceID: service.id, message: "服务会暂时不可用。执行前将再次核验进程归属。",
      expiresAt: Date().addingTimeInterval(30))
  }

  func stop(
    _ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot
  ) async -> CatalogOperationOutcome {
    .init(succeeded: false, message: "显示夹具不执行服务操作")
  }

  func cancelStop(_ proposal: CatalogStopProposal) async {}
}

private struct VisualPortScanner: ListenerScanning {
  var management = false

  func scan(scope: PortScanScope) async -> ListenerScanResult {
    let entries: [(UInt16, Int32, String)] =
      management
      ? [
        (3000, 4812, "node"), (5432, 3872, "postgres"), (6379, 4014, "redis-server"),
        (8644, 9128, "node"), (8091, 4862, "node"), (9000, 5211, "python3"),
      ]
      : [
        (3306, 21687, "ssh"), (53, 29697, "limactl"),
        (1025, 895, "FinderSync"), (1026, 39975, "FinderSync"),
        (3000, 4812, "node"), (7860, 5398, "python"),
        (8091, 4862, "node"), (8644, 9128, "node"),
      ]
    let sockets = entries.compactMap { port, pid, name -> PortSocketObservation? in
      switch scope {
      case .allVisible: break
      case .port(let expected) where expected == port: break
      case .process(let expected) where expected == pid: break
      default: return nil
      }
      let isIPv6 = management && (port == 5432 || port == 9000)
      return PortSocketObservation(
        pid: pid, uid: getuid(), processName: name, fileDescriptor: "21",
        address: isIPv6 ? "[::1]" : "127.0.0.1", port: port, family: isIPv6 ? .ipv6 : .ipv4,
        identity: VisualPortDetails.makeIdentity(pid))
    }
    return ListenerScanResult(
      scope: scope, observedAt: Date(timeIntervalSince1970: 1_700_000_000),
      elapsed: .milliseconds(1), sockets: sockets, status: .ready)
  }
}

private struct VisualPortAssociations: KnownServiceResolving {
  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    let associations = Dictionary(
      uniqueKeysWithValues: snapshot.rows.map {
        ($0.pid, PortServiceAssociation(pid: $0.pid, kind: .unassociated, signature: "fixture"))
      })
    return .init(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: "fixture", associations: associations, isComplete: true)
  }
}

private struct VisualPortDetails: ProcessDetailsProviding {
  static func makeIdentity(_ pid: Int32) -> ProcessIdentity {
    ProcessIdentity(
      pid: pid, uid: getuid(), startedAt: Date(timeIntervalSince1970: 1_699_999_400),
      executableURL: URL(fileURLWithPath: "/synthetic/bin/listener"))
  }

  func identity(for pid: Int32) async throws -> ProcessIdentity { Self.makeIdentity(pid) }

  func details(identity: ProcessIdentity, includeArguments: Bool) async -> ProcessDetailsResult {
    .init(
      identity: identity, parentPID: 24, realUID: getuid(), effectiveUID: getuid(),
      workingDirectoryURL: URL(fileURLWithPath: "/synthetic/project"),
      arguments: .notRequested, observedAt: Date(timeIntervalSince1970: 1_700_000_000))
  }

  func validatedDirectory(identity: ProcessIdentity) async throws -> URL {
    throw ProcessDetailsIssue.invalidDirectory
  }
}

private struct VisualPortAudit: PortAuditRecording {
  func append(_ event: PortAuditEvent) async throws {}
}

@MainActor
private final class VisualMenuRestPresenter: SmartBreakPresenting {
  func render(
    snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions
  ) -> Bool { false }
  func dismiss() {}
}

@MainActor
private final class VisualMenuShortcut: SmartBreakHotKeyControlling {
  var isRegistered: Bool { false }
  var registrationError: String? { nil }
  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    false
  }
  func unregister() {}
}

@MainActor
private final class VisualServiceLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}
