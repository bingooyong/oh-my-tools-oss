import Foundation

@testable import DevPilotCore

/// Behavioral checks for GUI-owned state, using only synthetic providers and isolated defaults.
@MainActor
enum PortsViewModelChecks {
  static func run() async throws -> [String] {
    try await visibilityPolling()
    try await latePreparationIsReleased()
    try await confirmedActionSurvivesHide()
    try await changedSocketRefusesPreparation()
    try await detailsAreDemandDriven()
    try await favoritesAndSettingsStayCurrent()
    try await draftConflictAndRecovery()
    try await conflictNavigationSelectsOnlyAnUnambiguousOccupant()
    try await conflictNavigationDoesNotOutliveUserSelection()
    try await sharedPresentationKeepsOneOwner()
    try abandonedManagementRoutePreservesOtherHost()
    try conflictSummaryUsesMatchingCurrentEvidence()
    return [
      "visibility-refresh-and-hidden-stop", "late-preparation-released-once",
      "confirmed-action-survives-hide-once", "changed-socket-refuses-preparation",
      "details-demand-and-late-selection", "favorites-settings-and-stale-state",
      "settings-conflict-and-explicit-recovery",
      "conflict-details-and-multiple-occupants", "conflict-navigation-cancellation",
      "shared-host-confirmation-and-conflict-context",
      "abandoned-management-route-preserves-other-host",
      "conflict-summary-matches-ready-observation-and-display-policy",
    ]
  }

  private static func conflictSummaryUsesMatchingCurrentEvidence() throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    let model = fixture.model()
    let now = Date()
    let observation = CatalogServiceObservation(
      status: .portConflict, checkedAt: now, listenerPIDs: [81_321], conflictingPorts: [30_081])
    let sockets = [
      PortSocketObservation(
        pid: 81_321, uid: getuid(), processName: "Matching", fileDescriptor: "20",
        address: "127.0.0.1", port: 30_081, family: .ipv4),
      PortSocketObservation(
        pid: 81_321, uid: getuid(), processName: "Matching", fileDescriptor: "21",
        address: "127.0.0.1", port: 30_082, family: .ipv4),
      PortSocketObservation(
        pid: 81_322, uid: getuid(), processName: "SamePort", fileDescriptor: "22",
        address: "127.0.0.1", port: 30_081, family: .ipv4),
    ]
    func snapshot(
      scope: PortScanScope = .allVisible, status: ListenerScanStatus = .ready,
      observedAt: Date? = nil, isStale: Bool = false
    ) -> PortScanSnapshot {
      PortScanSnapshot(
        result: ListenerScanResult(
          scope: scope, observedAt: observedAt ?? now, elapsed: .zero, sockets: sockets,
          status: status), generation: 1, isStale: isStale)
    }

    try require(
      model.conflictListeners(for: observation) == nil, "no scan means no listener summary")
    for rejected in [
      snapshot(scope: .port(30_081)), snapshot(status: .partial),
      snapshot(observedAt: now.addingTimeInterval(-1)), snapshot(isStale: true),
    ] {
      model.snapshot = rejected
      try require(
        model.conflictListeners(for: observation) == nil, "unusable scan must not supply a summary"
      )
    }
    model.snapshot = snapshot()
    model.query = "SamePort"
    model.filter = .favorites
    let evidence = model.conflictListeners(for: observation)
    try require(
      evidence?.rows.flatMap(\.sockets) == [sockets[0]] && evidence?.observedAt == now,
      "summary must match both port and PID and retain the evidence time")
    let replacedListener = CatalogServiceObservation(
      status: .portConflict, checkedAt: now, listenerPIDs: [81_323], conflictingPorts: [30_081])
    try require(
      model.conflictListeners(for: replacedListener)?.rows == [],
      "a usable scan with no matching PID must report an empty result")
    var settings = fixture.store.values
    settings.showLoopback = false
    try fixture.store.save(settings)
    try require(
      model.conflictListeners(for: observation)?.rows == [], "summary must respect hidden loopback")
    settings.enabled = false
    try fixture.store.save(settings)
    try require(
      model.conflictListeners(for: observation) == nil,
      "disabling Ports must stop publication of retained evidence")
    try require(
      model.query == "SamePort" && model.filter == .favorites && model.occupantPort == nil,
      "displaying a summary must not change the active Ports route")
  }

  private static func visibilityPolling() async throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    let pulse = Pulse()
    var settings = fixture.store.values
    settings.refreshOnOpen = false
    try fixture.store.save(settings)
    let model = fixture.model(pause: { _ in await pulse.wait() })
    model.setVisible(true)
    try await eventually { await pulse.waits == 1 }
    try require(await fixture.scanner.scans == 0, "refreshOnOpen=false must not scan on show")
    await pulse.release()
    try await eventually { await fixture.scanner.scans == 1 }
    try await eventually { await pulse.waits == 2 }
    model.setVisible(false)
    await pulse.release()
    try await Task.sleep(for: .milliseconds(10))
    try require(await fixture.scanner.scans == 1, "hidden polling must not scan")
    try require(!model.isRefreshing, "hiding must clear refresh state")
  }

  private static func latePreparationIsReleased() async throws {
    let fixture = try Fixture(termination: true)
    defer { fixture.close() }
    let actions = DelayedActions()
    let model = fixture.model(actions: actions)
    model.setVisible(true)
    defer { model.setVisible(false) }
    await model.refresh()?.value
    let row = try firstRow(model)
    model.prepare(row: row)
    try await eventually { await actions.prepareCalls == 1 }
    model.setVisible(false)
    await actions.releasePreparation()
    try await eventually { await actions.cancelCalls == 1 }
    try require(
      model.pendingConfirmation == nil && !model.isPreparing, "late proof must stay hidden")
    try require(await actions.confirmCalls == 0, "cancellation must never execute")
  }

  private static func confirmedActionSurvivesHide() async throws {
    let fixture = try Fixture(termination: true)
    defer { fixture.close() }
    let actions = DelayedActions(delayPreparation: false)
    let model = fixture.model(actions: actions)
    model.setVisible(true)
    await model.refresh()?.value
    model.prepare(row: try firstRow(model))
    await model.waitForPreparation()
    try require(model.pendingConfirmation != nil, "preparation must publish a proof")
    model.confirm()
    model.confirm()
    model.setVisible(false)
    try await eventually { await actions.confirmCalls == 1 }
    try require(model.isActing, "confirmed action owns its lifetime")
    await actions.releaseConfirmation()
    try await eventually { !model.isActing }
    try require(await actions.confirmCalls == 1, "duplicate confirmation must not execute twice")
    try require(await actions.cancelCalls == 0, "hide must not cancel a confirmed action")
  }

  private static func changedSocketRefusesPreparation() async throws {
    let fixture = try Fixture(termination: true)
    defer { fixture.close() }
    let actions = DelayedActions(delayPreparation: false)
    let model = fixture.model(actions: actions)
    model.setVisible(true)
    defer { model.setVisible(false) }
    await model.refresh()?.value
    let row = try firstRow(model)
    await fixture.scanner.set(count: 0)
    model.prepare(row: row)
    await model.waitForPreparation()
    try require(
      await actions.prepareCalls == 0, "changed sockets must never reach an action controller")
    try require(
      model.pendingConfirmation == nil && model.actionMessage != nil, "show a typed refusal")
  }

  private static func detailsAreDemandDriven() async throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    let details = DelayedDetails()
    let model = fixture.model(details: details)
    model.setVisible(true)
    defer { model.setVisible(false) }
    await model.refresh()?.value
    try require(await details.calls == 0, "list refresh must not read per-process details")
    let rows = model.rows
    try require(rows.count >= 2, "detail fixtures must contain multiple rows")
    model.showDetails(for: rows[0])
    try await eventually { await details.calls == 1 }
    model.closeDetails()
    model.showDetails(for: rows[1])
    try await eventually { await details.calls == 2 }
    await details.release(pid: rows[1].pid)
    try await eventually { model.detailsResult?.identity?.pid == rows[1].pid }
    await details.release(pid: rows[0].pid)
    try await Task.sleep(for: .milliseconds(10))
    try require(
      model.selectedRow?.pid == rows[1].pid, "late old details must not replace selection")
    try require(
      model.isSelected(rows[1]) && !model.isSelected(rows[0]),
      "process-scoped verification must keep the original list row expanded")
    try require(await details.argumentCalls == 0, "arguments remain opt-in")
    model.showArguments()
    try await eventually { await details.argumentCalls == 1 }
    await details.release(pid: rows[1].pid)
    try await eventually { !model.isLoadingDetails }
    try require(
      model.detailsResult?.arguments.state == .redacted, "only hidden argument summary is shown")
    model.closeDetails()
    try require(!model.isSelected(rows[1]), "closing details also clears the original list key")
  }

  private static func favoritesAndSettingsStayCurrent() async throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    let model = fixture.model()
    model.setVisible(true)
    defer { model.setVisible(false) }
    await model.refresh()?.value
    try fixture.store.setFavorite(43_100, enabled: true)
    try require(
      model.inactiveFavorites.first?.presence == .notListening, "idle favorites remain visible")
    var settings = fixture.store.values
    settings.defaultFilter = .favorites
    try fixture.store.save(settings)
    try require(
      model.filter == .favorites && model.rows.isEmpty, "saved default filter updates the view")
    try fixture.store.setFavorite(43_000, enabled: true)
    await model.refresh()?.value
    await fixture.scanner.set(count: 0)
    await model.refresh()?.value
    try require(
      model.favoriteChanges.contains { $0.port == 43_000 && $0.kind == .disappeared },
      "complete disappearance is announced")
    await fixture.scanner.set(count: 0, status: .failed)
    await model.refresh()?.value
    try require(model.snapshot?.isStale == true, "failed scans preserve stale display evidence")
    try require(
      model.inactiveFavorites.allSatisfy { $0.presence == .unknown }, "failure is not port absence")
    settings = fixture.store.values
    settings.enabled = false
    try fixture.store.save(settings)
    try require(model.rows.isEmpty && model.refresh() == nil, "disabled Ports cannot scan")
  }

  private static func draftConflictAndRecovery() async throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    let draft = PortsSettingsDraft(store: fixture.store)
    draft.values.refreshIntervalSeconds = 25
    try fixture.store.setFavorite(43_100, enabled: true)
    draft.save()
    try require(draft.hasConflict, "stale settings must refuse overwrite")
    try require(
      fixture.store.values.favorites == [43_100], "newer favorites must survive stale save")
    draft.reload()
    draft.protectedPorts = " 5432, 6379 "
    draft.values.enableTermination = true
    draft.save()
    try require(
      fixture.store.values.protectedPorts == [5432, 6379], "full draft persists valid protections")
    for text in ["0", "65536", "80,80", "80,", "-1", "80\n81"] {
      do {
        _ = try PortsSettingsDraft.parsePorts(text)
        throw PortsHarnessFailure.assertion("Invalid port list was accepted")
      } catch is PortsPreferencesError {}
    }
    let original = Data("invalid-synthetic-ports-json".utf8)
    fixture.defaults.set(original, forKey: PortsPreferencesStore.storageKey)
    draft.reload()
    try require(fixture.store.requiresRecovery, "corrupt preferences require recovery")
    draft.save()
    try require(
      fixture.defaults.data(forKey: PortsPreferencesStore.storageKey) == original,
      "invalid preference bytes survive save")
    draft.prepareRecovery()
    draft.cancelRecovery()
    try require(
      fixture.defaults.data(forKey: PortsPreferencesStore.storageKey) == original,
      "cancel recovery preserves bytes")
    draft.prepareRecovery()
    draft.confirmRecovery()
    try require(
      !fixture.store.requiresRecovery && fixture.store.hasRecoveryBackup,
      "explicit recovery stores a backup")
    try require(!fixture.store.values.enableTermination, "recovery defaults to read-only")
  }

  private static func conflictNavigationSelectsOnlyAnUnambiguousOccupant() async throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    var settings = fixture.store.values
    settings.refreshOnOpen = false
    settings.showLoopback = false
    settings.showIPv6 = false
    settings.defaultFilter = .favorites
    try fixture.store.save(settings)
    let details = PortsHarnessDetails()
    let scanner = OccupantScanner(multipleProcesses: false)
    let model = fixture.model(details: details, scanner: scanner)
    model.setVisible(true)
    defer { model.setVisible(false) }
    model.showOccupants(of: 43_000)
    try await eventually { model.detailsResult?.identity?.pid == 42_000 }
    try require(
      model.selectedRow?.sockets.count == 2, "conflict details include hidden IPv6 socket")
    try require(model.occupantPort == 43_000, "conflict route preserves exact port context")
    try require(fixture.store.values == settings, "drill-down cannot change display preferences")
    try require(await details.argumentCalls == 0, "conflict navigation does not read arguments")
    model.clearOccupants()
    try require(model.rows.isEmpty, "clearing drill-down restores normal hidden-loopback filtering")

    let multipleDetails = PortsHarnessDetails()
    let multiple = fixture.model(
      details: multipleDetails, scanner: OccupantScanner(multipleProcesses: true))
    multiple.setVisible(true)
    defer { multiple.setVisible(false) }
    multiple.showOccupants(of: 43_000)
    try await eventually { multiple.actionMessage != nil && !multiple.isRefreshing }
    try require(multiple.selectedRow == nil, "multiple occupants require an explicit selection")
    try require(multiple.rows.count == 2, "same-port different-PID rows stay separate")
    try require(
      Set(multiple.rows.map(\.pid)) == [42_000, 42_001], "list only exact-port occupants")
    try require(
      multiple.rows.allSatisfy { $0.port == 43_000 },
      "PID and name matches cannot expand conflict scope")
    try require(await multipleDetails.detailCalls == 0, "multiple occupants are not read eagerly")
    guard let row = multiple.rows.first(where: { $0.pid == 42_001 }) else {
      throw PortsHarnessFailure.assertion("Missing second occupant")
    }
    multiple.showDetails(for: row)
    try await eventually { multiple.detailsResult?.identity?.pid == 42_001 }
    try require(!multiple.canTerminate, "conflict drill-down keeps default read-only policy")
  }

  private static func sharedPresentationKeepsOneOwner() async throws {
    let fixture = try Fixture(termination: true)
    defer { fixture.close() }
    let actions = DelayedActions(delayPreparation: false)
    let model = fixture.model(actions: actions)
    model.query = "43001"
    model.filter = .currentUser
    model.showManagementOccupants(of: 43_000)
    try require(model.occupantPort == nil, "management route waits for its host")
    model.setPresentationVisible(true, for: .management)
    defer { model.setPresentationVisible(false, for: .management) }
    try await eventually { model.selectedRow?.port == 43_000 && !model.isLoadingDetails }
    try require(model.isPresenting(.management), "management owns the initial presentation")
    model.prepare(row: try firstRow(model))
    await model.waitForPreparation()
    try require(model.pendingConfirmation != nil, "management can propose against its own row")

    model.setPresentationVisible(true, for: .menu)
    defer { model.setPresentationVisible(false, for: .menu) }
    try await eventually { await actions.cancelCalls == 1 }
    try require(model.isPresenting(.menu) && model.isVisible, "menu takes the active presentation")
    try require(model.pendingConfirmation == nil, "proposal must not move to the menu")
    try require(model.query == "43001" && model.filter == .currentUser, "filters survive takeover")
    try require(model.occupantPort == nil && model.selectedRow == nil, "exact lookup stays local")
    model.setPresentationVisible(false, for: .menu)
    try require(model.isPresenting(.management) && model.isVisible, "management resumes")
    try require(await actions.confirmCalls == 0, "host changes cannot perform an action")
  }

  private static func conflictNavigationDoesNotOutliveUserSelection() async throws {
    for hide in [false, true] {
      let fixture = try Fixture()
      defer { fixture.close() }
      var settings = fixture.store.values
      settings.refreshOnOpen = false
      try fixture.store.save(settings)
      let scanner = OccupantScanner(multipleProcesses: false, delayAllVisible: true)
      let details = PortsHarnessDetails()
      let model = fixture.model(details: details, scanner: scanner)
      model.setVisible(true)
      defer { model.setVisible(false) }
      model.showOccupants(of: 43_000)
      try await eventually { await scanner.isWaiting }
      if hide { model.setVisible(false) } else { model.query = "43001" }
      await scanner.release()
      try await eventually { !model.isRefreshing }
      try await Task.sleep(for: .milliseconds(10))
      try require(model.selectedRow == nil, "late navigation cannot reopen obsolete details")
      try require(
        await details.detailCalls == 0, "cancelled navigation cannot request process details")
    }
  }

  private static func abandonedManagementRoutePreservesOtherHost() throws {
    let fixture = try Fixture()
    defer { fixture.close() }
    var settings = fixture.store.values
    settings.enabled = false
    try fixture.store.save(settings)
    let model = fixture.model()
    model.query = "43001"
    model.filter = .currentUser
    model.setPresentationVisible(true, for: .menu)
    model.showOccupants(of: 43_000)
    model.showManagementOccupants(of: 43_002)
    model.cancelManagementOccupants()
    try require(model.occupantPort == 43_000, "abandoning Settings preserves the menu lookup")
    model.clearOccupants()
    model.clearOccupants()
    try require(model.query == "43001" && model.filter == .currentUser, "clearing is idempotent")

    model.setPresentationVisible(true, for: .management)
    model.setPresentationVisible(false, for: .menu)
    defer { model.setPresentationVisible(false, for: .management) }
    try require(model.occupantPort == nil, "abandoned lookup cannot replay on host activation")
    try require(
      model.query == "43001" && model.filter == .currentUser, "filters survive activation")

    model.showManagementOccupants(of: 43_002)
    try require(
      model.occupantPort == 43_002 && model.rows.isEmpty, "disabled Ports keeps route context")
    model.cancelManagementOccupants()
    try require(model.occupantPort == nil, "return closes an active disabled Ports route")
    try require(model.query == "43001" && model.filter == .currentUser, "return restores filters")
  }

  private static func firstRow(_ model: PortsViewModel) throws -> PortRow {
    guard let row = model.rows.first else {
      throw PortsHarnessFailure.assertion("Missing synthetic row")
    }
    return row
  }

  private static func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw PortsHarnessFailure.assertion(message) }
  }

  private static func eventually(line: UInt = #line, _ predicate: @MainActor () async -> Bool)
    async throws
  {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(2))
    while !(await predicate()) {
      guard clock.now < deadline else {
        throw PortsHarnessFailure.assertion("Model check timed out at line \(line)")
      }
      try await Task.sleep(for: .milliseconds(1))
    }
  }

  @MainActor private final class Fixture {
    let suite = "com.devpilot.ports-model-checks." + UUID().uuidString
    let defaults: UserDefaults
    let store: PortsPreferencesStore
    let scanner = PortsHarnessScanner()

    init(termination: Bool = false) throws {
      defaults = UserDefaults(suiteName: suite)!
      store = PortsPreferencesStore(preferences: defaults)
      var settings = store.values
      settings.enableTermination = termination
      try store.save(settings)
    }

    func model(
      actions: (any PortTerminating)? = nil,
      details: any ProcessDetailsProviding = PortsHarnessDetails(),
      scanner: (any ListenerScanning)? = nil,
      pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) -> PortsViewModel {
      PortsViewModel(
        services: LocalPortsServices(
          inventory: PortInventoryService(scanner: scanner ?? self.scanner),
          associations: PortsHarnessResolver(),
          details: details, audit: PortsHarnessAudit()),
        preferences: store, generalTerminator: actions, serviceTerminator: nil,
        configuration: { nil }, pause: pause)
    }

    func close() { defaults.removePersistentDomain(forName: suite) }
  }
}

private actor OccupantScanner: ListenerScanning {
  private let sockets: [PortSocketObservation]
  private let delayAllVisible: Bool
  private var waiter: CheckedContinuation<Void, Never>?
  var isWaiting: Bool { waiter != nil }

  init(multipleProcesses: Bool, delayAllVisible: Bool = false) {
    self.delayAllVisible = delayAllVisible
    var values = [
      Self.socket(pid: 42_000, port: 43_000, fd: "7"),
      Self.socket(pid: 42_000, port: 43_000, fd: "8", ipv6: true),
      Self.socket(pid: 42_000, port: 43_001, fd: "9"),
    ]
    if multipleProcesses { values.append(Self.socket(pid: 42_001, port: 43_000, fd: "7")) }
    sockets = values
  }

  private static func socket(pid: Int32, port: UInt16, fd: String, ipv6: Bool = false)
    -> PortSocketObservation
  {
    PortSocketObservation(
      pid: pid, uid: getuid(), processName: "synthetic-43000", fileDescriptor: fd,
      address: ipv6 ? "[::1]" : "127.0.0.1", port: port, family: ipv6 ? .ipv6 : .ipv4,
      identity: PortsHarnessDetails.identity(pid))
  }

  func scan(scope: PortScanScope) async -> ListenerScanResult {
    if scope == .allVisible && delayAllVisible {
      await withCheckedContinuation { waiter = $0 }
    }
    let visible = sockets.filter {
      switch scope {
      case .allVisible: true
      case .port(let port): $0.port == port
      case .process(let pid): $0.pid == pid
      }
    }
    return ListenerScanResult(
      scope: scope, observedAt: Date(), elapsed: .zero, sockets: visible, status: .ready)
  }

  func release() {
    waiter?.resume()
    waiter = nil
  }
}

private actor Pulse {
  private(set) var waits = 0
  private var waiter: CheckedContinuation<Void, Never>?
  func wait() async {
    waits += 1
    await withCheckedContinuation { waiter = $0 }
  }
  func release() {
    waiter?.resume()
    waiter = nil
  }
}

private actor DelayedActions: PortTerminating {
  private let delayPreparation: Bool
  private var prepareWaiter: CheckedContinuation<Void, Never>?
  private var confirmWaiter: CheckedContinuation<Void, Never>?
  private(set) var prepareCalls = 0
  private(set) var confirmCalls = 0
  private(set) var cancelCalls = 0
  init(delayPreparation: Bool = true) { self.delayPreparation = delayPreparation }

  func prepare(pid: Int32) async throws -> PortActionConfirmation {
    prepareCalls += 1
    if delayPreparation { await withCheckedContinuation { prepareWaiter = $0 } }
    return PortActionConfirmation(
      id: UUID(), action: .terminate, pid: pid, processName: "synthetic",
      executableURL: URL(fileURLWithPath: "/synthetic/bin/node"),
      sockets: PortsHarnessScanner.samples().filter { $0.pid == pid },
      expiresAt: Date().addingTimeInterval(30))
  }
  func confirm(_ confirmation: PortActionConfirmation) async -> PortActionResult {
    confirmCalls += 1
    await withCheckedContinuation { confirmWaiter = $0 }
    return PortActionResult(outcome: .succeeded, reason: .listenersReleased, didAct: true)
  }
  func cancel(_ confirmation: PortActionConfirmation) async { cancelCalls += 1 }
  func releasePreparation() {
    prepareWaiter?.resume()
    prepareWaiter = nil
  }
  func releaseConfirmation() {
    confirmWaiter?.resume()
    confirmWaiter = nil
  }
}

private actor DelayedDetails: ProcessDetailsProviding {
  private var waiters: [Int32: CheckedContinuation<Void, Never>] = [:]
  private(set) var calls = 0
  private(set) var argumentCalls = 0
  func identity(for pid: Int32) async throws -> ProcessIdentity {
    PortsHarnessDetails.identity(pid)
  }
  func details(identity: ProcessIdentity, includeArguments: Bool) async -> ProcessDetailsResult {
    calls += 1
    if includeArguments { argumentCalls += 1 }
    await withCheckedContinuation { waiters[identity.pid] = $0 }
    return ProcessDetailsResult(
      identity: identity,
      arguments: includeArguments
        ? ProcessArgumentsSummary(state: .redacted, displayText: "[已隐藏]", argumentCount: 1)
        : .notRequested, observedAt: Date())
  }
  func validatedDirectory(identity: ProcessIdentity) async throws -> URL {
    throw ProcessDetailsIssue.invalidDirectory
  }
  func release(pid: Int32) { waiters.removeValue(forKey: pid)?.resume() }
}
