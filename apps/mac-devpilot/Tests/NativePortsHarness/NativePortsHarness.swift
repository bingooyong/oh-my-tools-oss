import AppKit
import SwiftUI

@testable import DevPilotCore

/// An entirely synthetic capability graph. No runtime factory, native process
/// reader, signal sender, login registration or real service is instantiated.
actor PortsHarnessScanner: ListenerScanning {
  var sockets = PortsHarnessScanner.samples()
  var status: ListenerScanStatus = .ready
  private(set) var scans = 0

  static func samples(count: Int = 3) -> [PortSocketObservation] {
    (0..<count).map { index in
      let pid = Int32(42_000 + index)
      return PortSocketObservation(
        pid: pid, uid: getuid(),
        processName: index == 0 ? "示例工程 · synthetic-node" : "synthetic-\(index)",
        fileDescriptor: "7", address: "127.0.0.1", port: UInt16(43_000 + index), family: .ipv4,
        identity: PortsHarnessDetails.identity(pid))
    }
  }

  func set(count: Int, status: ListenerScanStatus = .ready) {
    sockets = Self.samples(count: count)
    self.status = status
  }

  func set(sockets: [PortSocketObservation]) {
    self.sockets = sockets
    status = .ready
  }

  func scan(scope: PortScanScope) async -> ListenerScanResult {
    scans += 1
    let visible = sockets.filter {
      switch scope {
      case .allVisible: true
      case .port(let port): $0.port == port
      case .process(let pid): $0.pid == pid
      }
    }
    return ListenerScanResult(
      scope: scope, observedAt: Date(), elapsed: .milliseconds(1), sockets: visible,
      status: status, issues: status == .ready ? [] : [.permissionDenied])
  }
}

struct PortsHarnessResolver: KnownServiceResolving {
  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    let associations = Dictionary(
      uniqueKeysWithValues: Set(snapshot.result.sockets.map(\.pid)).map {
        ($0, PortServiceAssociation(pid: $0, kind: .unassociated, signature: "synthetic"))
      })
    return ServiceAssociationResult(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: "synthetic", associations: associations,
      isComplete: snapshot.result.isReady)
  }
}

actor PortsHarnessDetails: ProcessDetailsProviding {
  private(set) var detailCalls = 0
  private(set) var argumentCalls = 0
  static func identity(_ pid: Int32) -> ProcessIdentity {
    ProcessIdentity(
      pid: pid, uid: getuid(), startedAt: Date(timeIntervalSince1970: 1_700_000_000),
      executableURL: URL(fileURLWithPath: "/synthetic/bin/node"))
  }
  func identity(for pid: Int32) async throws -> ProcessIdentity { Self.identity(pid) }
  func details(identity: ProcessIdentity, includeArguments: Bool) async -> ProcessDetailsResult {
    detailCalls += 1
    if includeArguments { argumentCalls += 1 }
    return ProcessDetailsResult(
      identity: identity, parentPID: 41_999, realUID: getuid(), effectiveUID: getuid(),
      workingDirectoryURL: URL(fileURLWithPath: "/synthetic/工程目录"),
      arguments: includeArguments
        ? ProcessArgumentsSummary(state: .redacted, displayText: "[已隐藏] [已隐藏]", argumentCount: 2)
        : .notRequested, observedAt: Date())
  }
  func validatedDirectory(identity: ProcessIdentity) async throws -> URL {
    throw ProcessDetailsIssue.invalidDirectory
  }
}

actor PortsHarnessActions: PortTerminating {
  private let scanner: PortsHarnessScanner?
  private var pending: [UUID: PortActionConfirmation] = [:]
  private(set) var confirmed = 0
  private(set) var cancelled = 0
  private(set) var confirmedPIDs: [Int32] = []

  init(scanner: PortsHarnessScanner? = nil) { self.scanner = scanner }

  func prepare(pid: Int32) async throws -> PortActionConfirmation {
    let sockets: [PortSocketObservation]
    if let scanner {
      sockets = await scanner.sockets
    } else {
      sockets = PortsHarnessScanner.samples()
    }
    let confirmation = PortActionConfirmation(
      id: UUID(), action: .terminate, pid: pid, processName: "synthetic-node",
      executableURL: URL(fileURLWithPath: "/synthetic/bin/node"),
      sockets: sockets.filter { $0.pid == pid },
      expiresAt: Date().addingTimeInterval(30))
    pending[confirmation.id] = confirmation
    return confirmation
  }
  func confirm(_ confirmation: PortActionConfirmation) async -> PortActionResult {
    guard pending.removeValue(forKey: confirmation.id) == confirmation else {
      return PortActionResult(outcome: .refused, reason: .invalidProof, didAct: false)
    }
    confirmed += 1
    confirmedPIDs.append(confirmation.pid)
    return PortActionResult(outcome: .succeeded, reason: .listenersReleased, didAct: true)
  }
  func cancel(_ confirmation: PortActionConfirmation) async {
    if pending.removeValue(forKey: confirmation.id) != nil { cancelled += 1 }
  }
}

struct PortsHarnessAudit: PortAuditRecording {
  func append(_ event: PortAuditEvent) async throws {}
}
actor PortsHarnessCatalogRuntime: ServiceCatalogControlling {
  private var conflict = false
  private(set) var startCalls = 0
  private(set) var prepareStopCalls = 0
  private(set) var stopCalls = 0
  func setConflict(_ value: Bool) { conflict = value }
  func updateConfiguration(_ snapshot: ConfigSnapshot?) async {}
  func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    if service.kind == .colima { return .init(status: .running) }
    return .init(
      status: conflict ? .portConflict : .stopped, canStart: !conflict,
      listenerPIDs: conflict ? [42_000] : [], conflictingPorts: conflict ? [3080] : [])
  }
  func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async -> CatalogOperationOutcome
  {
    startCalls += 1
    return .init(succeeded: false, message: "Synthetic launch is deliberately unavailable")
  }
  func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    prepareStopCalls += 1
    throw DomainError.unsupportedAction
  }
  func stop(_ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot)
    async -> CatalogOperationOutcome
  {
    stopCalls += 1
    return .init(succeeded: false, message: "Synthetic stop is deliberately unavailable")
  }
  func cancelStop(_ proposal: CatalogStopProposal) async {}
}
@MainActor final class PortsHarnessLogin: LoginItemControlling {
  var status: LoginItemStatus = .notRegistered
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}

enum PortsHarnessFailure: Error { case assertion(String) }

@MainActor final class PortsHarnessDelegate: NSObject, NSApplicationDelegate {
  let scanner = PortsHarnessScanner()
  let details = PortsHarnessDetails()
  let actions: PortsHarnessActions
  let catalogRuntime = PortsHarnessCatalogRuntime()
  let catalogDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
    "devpilot-ports-catalog-" + UUID().uuidString, isDirectory: true)
  let repository: ConfigRepository?
  let suite = "com.devpilot.ports-harness." + UUID().uuidString
  let defaults: UserDefaults
  let preferences: MaintenancePreferencesStore
  let portsPreferences: PortsPreferencesStore
  let catalog: ServiceCatalogModel
  let model: PortsViewModel
  let settings: SettingsWindowController
  private var control: NSWindow?
  private var outputDirectory: URL?
  private var currentScenario = "default"
  private var isScenarioUpdating = false
  private var baselineConfirmed = 0
  private var baselineCancelled = 0

  override init() {
    let defaults = UserDefaults(suiteName: suite)!
    self.defaults = defaults
    defaults.set("/synthetic/dsh", forKey: "devpilot.dsh.workingDirectory")
    preferences = MaintenancePreferencesStore(preferences: defaults)
    portsPreferences = PortsPreferencesStore(preferences: defaults)
    let repository = try? ConfigRepository(directory: catalogDirectory)
    self.repository = repository
    catalog = ServiceCatalogModel(
      repository: repository, preferences: ServiceCatalogPreferencesStore(preferences: defaults),
      runtime: catalogRuntime)
    actions = PortsHarnessActions(scanner: scanner)
    model = PortsViewModel(
      services: LocalPortsServices(
        inventory: PortInventoryService(scanner: scanner), associations: PortsHarnessResolver(),
        details: details, audit: PortsHarnessAudit()),
      preferences: portsPreferences, generalTerminator: actions, serviceTerminator: nil,
      configuration: { nil })
    settings = SettingsWindowController(
      preferences: preferences, login: LoginItemModel(controller: PortsHarnessLogin()),
      portsPreferences: portsPreferences, catalog: catalog)
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let interactive = CommandLine.arguments.contains("--interactive")
    DispatchQueue.main.asyncAfter(deadline: .now() + (interactive ? 1800 : 60)) {
      NSApplication.shared.terminate(nil)
    }
    Task {
      do {
        try await verify()
        if interactive {
          if CommandLine.arguments.contains("--enable-synthetic-termination") {
            var values = portsPreferences.values
            values.enableTermination = true
            try portsPreferences.save(values)
          }
          baselineConfirmed = await actions.confirmed
          baselineCancelled = await actions.cancelled
          showControlWindow()
          Task { await recordInteractiveState() }
        } else {
          NSApplication.shared.terminate(nil)
        }
      } catch {
        FileHandle.standardError.write(Data("Ports harness: \(error)\n".utf8))
        NSApplication.shared.terminate(nil)
      }
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: catalogDirectory)
  }

  private func showControlWindow() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 440, height: 280),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Ports — synthetic verification"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: VStack(alignment: .leading, spacing: 14) {
        Text("端口交互验证").font(.headline)
        Text("仅模拟数据，无系统进程操作。选择场景后，使用菜单栏网络图标或“打开菜单”验证服务、端口和确认操作。")
          .font(.caption).fixedSize(horizontal: false, vertical: true)
        Text("“打开菜单”会隐藏此窗；按 ⌘⌥0 返回场景控制。")
          .font(.caption).fixedSize(horizontal: false, vertical: true)
        Divider()
        HStack {
          Button("设置", action: settings.showSettings)
          Button("打开菜单") { self.openOwnStatusItem() }
          Spacer()
          Button("退出验证") { NSApplication.shared.terminate(nil) }
        }
        HStack {
          Button("默认列表") { self.requestScenario("default") }
          Button("同端口多个进程") { self.requestScenario("multiple") }
          Button("模拟端口冲突") { self.requestScenario("conflict") }
        }
        Text("启动检查已执行一次模拟确认和一次取消；交互记录分别保留总计、启动基线与后续增量。")
          .font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }.padding(20).frame(width: 440, height: 280))
    control = window
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
  }

  func reopenControlWindow() {
    guard let control else { return }
    control.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
  }

  private func requestScenario(_ scenario: String) {
    Task {
      do { try await setScenario(scenario) } catch {
        FileHandle.standardError.write(
          Data("Synthetic scenario did not settle: \(scenario)\n".utf8))
      }
    }
  }

  private func setScenario(_ scenario: String) async throws {
    guard !isScenarioUpdating else { return }
    isScenarioUpdating = true
    defer { isScenarioUpdating = false }
    model.cancel()
    model.clearOccupants()
    if scenario == "default" {
      await scanner.set(count: 3)
    } else {
      func socket(_ pid: Int32, _ port: UInt16, _ fd: String, ipv6: Bool = false)
        -> PortSocketObservation
      {
        PortSocketObservation(
          pid: pid, uid: getuid(), processName: "synthetic-\(pid)",
          fileDescriptor: fd, address: ipv6 ? "[::1]" : "127.0.0.1", port: port,
          family: ipv6 ? .ipv6 : .ipv4, identity: PortsHarnessDetails.identity(pid))
      }
      await scanner.set(
        sockets: scenario == "conflict"
          ? [socket(42_000, 3080, "7")]
          : [
            socket(42_000, 43_000, "7"), socket(42_000, 43_000, "8", ipv6: true),
            socket(42_001, 43_000, "7"), socket(42_000, 43_001, "9"),
          ])
    }
    currentScenario = scenario
    await catalogRuntime.setConflict(scenario == "conflict")
    catalog.refresh(serviceID: "colima.default")
    catalog.refresh(serviceID: "dsh.web")
    try await waitUntil {
      self.catalog.observations["dsh.web"]?.status
        == (scenario == "conflict" ? .portConflict : .stopped)
        && self.catalog.observations["colima.default"]?.status == .running
    }
    await model.refresh()?.value
  }

  /// Only our own status button; never traverses another application's windows.
  private func openOwnStatusItem() {
    for window in NSApplication.shared.windows {
      if let button = window.contentView.flatMap({ self.statusButton(in: $0) }) {
        // Keep the interactive surface like the accessory production App: one
        // visible menu panel, without the fixture control window behind it.
        control?.orderOut(nil)
        button.performClick(nil)
        return
      }
    }
  }

  private func statusButton(in view: NSView) -> NSStatusBarButton? {
    if let button = view as? NSStatusBarButton { return button }
    return view.subviews.compactMap { statusButton(in: $0) }.first
  }

  private func verify() async throws {
    guard let marker = CommandLine.arguments.firstIndex(of: "--output"),
      CommandLine.arguments.indices.contains(marker + 1)
    else { throw PortsHarnessFailure.assertion("Missing output directory") }
    let output = URL(fileURLWithPath: CommandLine.arguments[marker + 1], isDirectory: true)
    outputDirectory = output
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    guard let repository else {
      throw PortsHarnessFailure.assertion("Synthetic catalog unavailable")
    }
    try await repository.initializeIfMissing(
      DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(),
        services: [
          ServiceCatalogRecipes.colima(),
          ServiceCatalogRecipes.dsh(workingDirectory: "/synthetic/dsh"),
        ]))
    await catalog.reload()
    await catalog.approve(serviceID: "dsh.web", expectedRevision: catalog.revision)
    try await verifyCatalogConflictNavigation()
    let modelChecks = try await PortsViewModelChecks.run()
    try await verifyNativeConfirmation()
    var values = portsPreferences.values
    values.enableTermination = false
    try portsPreferences.save(values)
    model.setVisible(true)
    await model.refresh()?.value
    for scheme in [ColorScheme.light, .dark] {
      try render(
        PortsView(model: model), scheme: scheme,
        destination: output.appendingPathComponent(
          "ports-\(scheme == .light ? "light" : "dark").png"))
    }
    if let row = model.rows.first {
      model.showDetails(for: row)
      try await waitUntil { !self.model.isLoadingDetails }
      try render(
        PortsView(model: model), scheme: .light,
        destination: output.appendingPathComponent("ports-details.png"))
      model.closeDetails()
    }
    for (name, count, status) in [
      ("empty", 0, ListenerScanStatus.ready), ("long-list", 200, .ready),
      ("partial", 3, .partial),
    ] {
      await scanner.set(count: count, status: status)
      await model.refresh()?.value
      try render(
        PortsView(model: model), scheme: .light,
        destination: output.appendingPathComponent("ports-\(name).png"))
    }
    await scanner.set(sockets: [
      PortSocketObservation(
        pid: 42_000, uid: getuid(),
        processName: String(repeating: "synthetic-project-with-a-long-name-", count: 4),
        fileDescriptor: "7", address: "127.0.0.1", port: 43_000, family: .ipv4,
        identity: PortsHarnessDetails.identity(42_000))
    ])
    await model.refresh()?.value
    try render(
      PortsView(model: model), scheme: .light,
      destination: output.appendingPathComponent("ports-long-name.png"))
    await scanner.set(count: 3)
    await model.refresh()?.value
    for scheme in [ColorScheme.light, .dark] {
      try render(
        SettingsView(
          preferences: preferences, login: LoginItemModel(controller: PortsHarnessLogin()),
          portsPreferences: portsPreferences, catalog: catalog, initialPane: .ports),
        scheme: scheme,
        destination: output.appendingPathComponent(
          "ports-settings-\(scheme == .light ? "light" : "dark").png"),
        size: NSSize(width: 800, height: 680))
    }
    model.setVisible(false)
    NSApplication.shared.appearance = nil
    let report: [String: Any] = [
      "schemaVersion": 1, "syntheticOnly": true, "realServiceActions": false,
      "menuHitTest": false, "keyboardVerified": false, "voiceOverVerified": false,
      "nativeChecksPassed": true, "modelChecks": modelChecks,
      "nativeButtonHitTest": true, "nativeCancelFocus": true,
      "nativeConfirmAndCancel": true, "previewCount": 9,
      "catalogConflictProjectionVerified": true, "catalogConflictNavigationVerified": true,
      "status": "AUTOMATED_CHECKS_PASS_INTERACTION_PENDING",
      "bundleID": Bundle.main.bundleIdentifier ?? "unknown",
    ]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      .write(to: output.appendingPathComponent("ports-native-result.json"))
  }

  private func verifyCatalogConflictNavigation() async throws {
    model.setVisible(true)
    defer { model.setVisible(false) }
    try await setScenario("conflict")
    guard catalog.services.map(\.id).contains("dsh.web"),
      catalog.observations["dsh.web"]?.status == .portConflict,
      catalog.observations["dsh.web"]?.canStart == false,
      catalog.observations["dsh.web"]?.listenerPIDs == [42_000],
      catalog.observations["dsh.web"]?.conflictingPorts == [3080],
      catalog.trustedServiceIDs.contains("dsh.web")
    else { throw PortsHarnessFailure.assertion("Configured conflict card has incomplete evidence") }
    model.showOccupants(of: 3080)
    try await waitUntil {
      self.model.occupantPort == 3080 && self.model.selectedRow?.pid == 42_000
        && !self.model.isLoadingDetails
    }
    guard await catalogRuntime.startCalls == 0, await catalogRuntime.prepareStopCalls == 0,
      await catalogRuntime.stopCalls == 0
    else { throw PortsHarnessFailure.assertion("Conflict navigation performed a service action") }
    try await setScenario("default")
    guard catalog.observations["dsh.web"]?.canStart == true else {
      throw PortsHarnessFailure.assertion("Clearing conflict did not restore start capability")
    }
  }

  private func verifyNativeConfirmation() async throws {
    var values = portsPreferences.values
    values.enableTermination = true
    try portsPreferences.save(values)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 550),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: PortsView(model: model))
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
    defer {
      model.setVisible(false)
      window.close()
    }
    model.setVisible(true)
    await model.refresh()?.value
    guard let row = model.rows.first else {
      throw PortsHarnessFailure.assertion("Missing native fixture row")
    }
    for confirm in [false, true] {
      model.prepare(row: row)
      await model.waitForPreparation()
      try await waitUntil {
        self.button("devpilot.ports.confirm.cancel", in: window.contentView) != nil
      }
      guard let cancel = button("devpilot.ports.confirm.cancel", in: window.contentView),
        let submit = button("devpilot.ports.confirm.confirm", in: window.contentView),
        submit.keyEquivalent.isEmpty, cancel.keyEquivalent == "\u{1b}"
      else {
        throw PortsHarnessFailure.assertion(
          "Native confirmation buttons missing or unsafe Return key")
      }
      try await waitUntil { window.firstResponder === cancel }
      let target = confirm ? submit : cancel
      window.contentView?.layoutSubtreeIfNeeded()
      guard let root = window.contentView,
        let parent = root.superview,
        let hit = root.hitTest(
          parent.convert(
            NSPoint(x: target.bounds.midX, y: target.bounds.midY), from: target)),
        hit === target || hit.isDescendant(of: target)
      else { throw PortsHarnessFailure.assertion("Native confirmation button does not hit-test") }
      target.performClick(nil)
      try await waitUntil {
        let cancelled = await self.actions.cancelled
        let confirmed = await self.actions.confirmed
        return self.model.pendingConfirmation == nil && !self.model.isActing
          && cancelled == 1 && confirmed == (confirm ? 1 : 0)
      }
      guard await actions.confirmed == (confirm ? 1 : 0), await actions.cancelled == 1 else {
        throw PortsHarnessFailure.assertion("Native confirmation action count mismatch")
      }
    }
  }

  private func button(_ identifier: String, in view: NSView?) -> NSButton? {
    guard let view else { return nil }
    if let button = view as? NSButton, button.accessibilityIdentifier() == identifier {
      return button
    }
    return view.subviews.compactMap { button(identifier, in: $0) }.first
  }

  private func waitUntil(_ predicate: @MainActor () async -> Bool) async throws {
    for _ in 0..<120 {
      if await predicate() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    throw PortsHarnessFailure.assertion("Native state did not settle within three seconds")
  }

  private func render<Content: View>(
    _ content: Content, scheme: ColorScheme, destination: URL,
    size: NSSize = NSSize(width: 400, height: 550)
  ) throws {
    let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
    NSApplication.shared.appearance = appearance
    let host = NSHostingView(
      rootView: content.environment(\.colorScheme, scheme)
        .background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = appearance
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = appearance
    window.backgroundColor = .windowBackgroundColor
    window.contentView = host
    defer { window.close() }
    host.layoutSubtreeIfNeeded()
    let fitted = host.fittingSize
    window.setContentSize(fitted)
    host.setFrameSize(fitted)
    host.layoutSubtreeIfNeeded()
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
      throw PortsHarnessFailure.assertion("Cannot create native preview")
    }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
      throw PortsHarnessFailure.assertion("Cannot encode native preview")
    }
    try png.write(to: destination)
  }

  private func recordInteractiveState() async {
    guard let outputDirectory else { return }
    while !Task.isCancelled {
      let confirmed = await actions.confirmed
      let cancelled = await actions.cancelled
      let observation: [String: Any] = [
        "observedAtUTC": ISO8601DateFormatter().string(from: Date()),
        "syntheticOnly": true, "confirmed": confirmed, "cancelled": cancelled,
        "scenario": currentScenario, "isScenarioUpdating": isScenarioUpdating,
        "baselineConfirmed": baselineConfirmed, "baselineCancelled": baselineCancelled,
        "interactiveConfirmed": confirmed - baselineConfirmed,
        "interactiveCancelled": cancelled - baselineCancelled,
        "confirmedPIDs": await actions.confirmedPIDs,
        "scans": await scanner.scans, "isVisible": model.isVisible,
        "isPreparing": model.isPreparing, "isActing": model.isActing,
        "actionMessage": model.actionMessage ?? "",
        "pendingConfirmation": model.pendingConfirmation != nil,
        "pendingConfirmationPID": model.pendingConfirmation.map { Int($0.pid) as Any } ?? NSNull(),
        "selectedPID": model.selectedRow.map { Int($0.pid) as Any } ?? NSNull(),
        "terminationEnabled": portsPreferences.values.enableTermination,
        "canStartDsh": catalog.observations["dsh.web"]?.canStart ?? false,
        "dshStartCalls": await catalogRuntime.startCalls,
        "dshPrepareStopCalls": await catalogRuntime.prepareStopCalls,
        "dshStopCalls": await catalogRuntime.stopCalls,
        "catalogServiceIDs": catalog.services.map(\.id),
        "catalogConflictPorts": catalog.observations["dsh.web"]?.conflictingPorts.map(Int.init)
          ?? [],
        "windows": NSApplication.shared.windows.filter(\.isVisible).map {
          [
            "class": String(describing: type(of: $0)), "title": $0.title,
            "number": $0.windowNumber, "isKey": $0.isKeyWindow,
            "occlusionVisible": $0.occlusionState.contains(.visible),
          ]
            as [String: Any]
        },
      ]
      if let data = try? JSONSerialization.data(
        withJSONObject: observation, options: [.prettyPrinted, .sortedKeys])
      {
        try? data.write(
          to: outputDirectory.appendingPathComponent("interaction-observations.json"),
          options: .atomic)
      }
      try? await Task.sleep(for: .seconds(1))
    }
  }
}

@main struct NativePortsHarness: App {
  @NSApplicationDelegateAdaptor(PortsHarnessDelegate.self) private var delegate
  var body: some Scene {
    MenuBarExtra {
      ServiceMenuView(
        model: delegate.catalog,
        onOpenSettings: delegate.settings.showSettings, ports: delegate.model)
    } label: {
      Image(systemName: "network")
        .accessibilityLabel("Ports Verification")
        .accessibilityIdentifier("devpilot.portsHarness.statusItem")
    }
    .menuBarExtraStyle(.window)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("设置…", action: delegate.settings.showSettings)
          .keyboardShortcut(",", modifiers: .command)
      }
      CommandGroup(after: .appSettings) {
        Button("显示验证控制窗", action: delegate.reopenControlWindow)
          .keyboardShortcut("0", modifiers: [.command, .option])
      }
    }
  }
}
