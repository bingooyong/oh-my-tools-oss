import AppKit
import Combine
import DevPilotCore
import DevPilotPetCore
import DevPilotPetUI
import SwiftUI

/// Thin `@MainActor` adapter between MacDevPilot's trusted local signals and the standalone
/// `DevPilotPetKit` stage.
///
/// Hard rules enforced by this file:
/// - The pet only *navigates*. It never stops, kills, approves, or performs network work.
/// - No clipboard text, no log text and no file content ever crosses into a pet signal. Only
///   bounded metadata and a rule identifier are forwarded.
/// - Zero new polling timer, zero new `AVCaptureDevice` discovery session and zero new TCC
///   permission. The system-activity signal is mirrored from the existing
///   `SmartBreakController` sample instead of re-sampling the machine.
@MainActor
final class PetCompanionBridge {
  /// The standalone pet stage. Disabled by default: no panel, no task, no watcher.
  let stage: PetStageCoordinator
  /// Lazy, zero-startup-network marketplace controller (network only on explicit user action).
  let market: PetMarketController

  /// Bundle identifiers of the external agent host. Presence is detected through the public
  /// `NSRunningApplication` API, so no AppleScript, accessibility or automation permission
  /// is involved.
  static let knownExternalAgentBundleIDs = ["com.stablyai.orca"]
  /// Display name used when the bundle identifier of the agent host is unknown.
  static let knownExternalAgentDisplayNames = ["Orca"]

  private let settings: SettingsWindowController
  private let catalog: ServiceCatalogModel
  private let ports: PortsViewModel?
  private let clipboard: ClipboardController
  private let smartBreak: SmartBreakController
  private let openClipboardPanel: @MainActor () -> Void
  private let workspaceCenter: NotificationCenter
  private var subscriptions: Set<AnyCancellable> = []
  private var workspaceObservers: [NSObjectProtocol] = []
  private let commandBusySubject = CurrentValueSubject<Bool, Never>(false)
  private let companionBusySubject = CurrentValueSubject<Bool, Never>(false)
  private var isRunning = false

  init(
    settings: SettingsWindowController,
    catalog: ServiceCatalogModel,
    ports: PortsViewModel?,
    clipboard: ClipboardController,
    smartBreak: SmartBreakController,
    openClipboardPanel: @escaping @MainActor () -> Void,
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
  ) {
    self.settings = settings
    self.catalog = catalog
    self.ports = ports
    self.clipboard = clipboard
    self.smartBreak = smartBreak
    self.openClipboardPanel = openClipboardPanel
    self.workspaceCenter = workspaceCenter
    stage = PetStageCoordinator(
      store: PetPreferencesStore(),
      repository: PetPackRepository(),
      importer: PetPackImporter(),
      radarDirectory: PetRadarFileWatcher.defaultDirectory()
    )
    market = PetMarketController(stage: stage)
    stage.navigationDelegate = self
  }

  // MARK: - Lifecycle

  func start() {
    guard !isRunning else { return }
    isRunning = true
    installSignalSubscriptions()
    installWorkspaceObservers()
    publishExternalAgentPresence()
    stage.start()
  }

  func reportCommandActivity(active: Bool) {
    commandBusySubject.send(active)
  }

  func reportCompanionActivity(active: Bool) {
    companionBusySubject.send(active)
  }

  /// Synchronous teardown. Termination must not wait for another run-loop turn, so every
  /// subscription, every workspace observer and the pet panel are released immediately.
  func shutdown() {
    guard isRunning else { return }
    isRunning = false
    subscriptions.removeAll()
    for observer in workspaceObservers { workspaceCenter.removeObserver(observer) }
    workspaceObservers.removeAll()
    clipboard.onSecretBlockedRuleID = nil
    market.shutdown()
    stage.shutdown()
  }

  // MARK: - Signal wiring

  private func installSignalSubscriptions() {
    subscriptions.insert(
      Publishers.CombineLatest4(
        catalog.$observations,
        catalog.$pendingStop,
        catalog.$busyServiceIDs,
        Publishers.CombineLatest(commandBusySubject, companionBusySubject)
          .map { $0.0 || $0.1 }
          .removeDuplicates()
      )
      .map { observations, pendingStop, busyIDs, commandBusy in
        Self.serviceHealthSignal(
          observations: observations, pendingStop: pendingStop,
          busyServiceIDs: busyIDs, commandBusy: commandBusy)
      }
      .removeDuplicates()
      .sink { [weak self] signal in self?.stage.send(signal) }
    )

    let conflictCount = catalog.$observations
      .map(Self.portConflictCount)
      .removeDuplicates()
    let pendingConfirmation =
      ports?.$pendingConfirmation
      .map { $0 != nil }
      .removeDuplicates()
      .eraseToAnyPublisher() ?? Just(false).eraseToAnyPublisher()
    subscriptions.insert(
      Publishers.CombineLatest(conflictCount, pendingConfirmation)
        .map { conflicts, pending in
          PetSignal.portStatus(
            conflictCount: conflicts,
            pendingConfirmationCount: pending ? 1 : 0
          )
        }
        .removeDuplicates()
        .sink { [weak self] signal in self?.stage.send(signal) }
    )

    // A blocked secret is reported by rule identifier only. The captured text and the
    // matched bytes stay inside the clipboard controller.
    clipboard.onSecretBlockedRuleID = { [weak self] ruleID in
      self?.stage.send(.secretBlocked(ruleID: ruleID))
    }

    subscriptions.insert(
      smartBreak.$snapshot
        .map(Self.breakPhase)
        .removeDuplicates()
        .sink { [weak self] phase in self?.stage.send(.breakState(phase: phase)) }
    )

    // The system-activity mirror reuses the existing Smart Break sample. No second
    // `AVCaptureDevice` discovery session and no second `NSWorkspace` observer is created.
    subscriptions.insert(
      smartBreak.$latestSystemSignals
        .map { signals in
          PetSignal.systemActivity(
            locked: !signals.sessionActive,
            sleeping: signals.systemSleeping,
            fullscreen: signals.fullScreen == true
          )
        }
        .removeDuplicates()
        .sink { [weak self] signal in self?.stage.send(signal) }
    )
  }

  private static func serviceHealthSignal(
    observations: [String: CatalogServiceObservation],
    pendingStop: CatalogStopProposal?,
    busyServiceIDs: Set<String>,
    commandBusy: Bool = false
  ) -> PetSignal {
    // `.portConflict` is counted exclusively by `portConflictCount` so a single conflicting
    // service never inflates `totalErrors` to 2 or masks port conflicts behind service errors.
    let unhealthy = observations.values.filter { observation in
      switch observation.status {
      case .unhealthy, .failed, .broken: return true
      default: return false
      }
    }.count
    let starting =
      observations.values.filter { $0.status == .starting }.count + (commandBusy ? 1 : 0)
    return .serviceHealth(
      unhealthyCount: unhealthy,
      startingCount: starting,
      pendingConfirmationCount: pendingStop == nil ? 0 : 1
    )
  }

  private static func portConflictCount(
    observations: [String: CatalogServiceObservation]
  ) -> Int {
    let conflicting = observations.values.filter { $0.status == .portConflict }
    guard !conflicting.isEmpty else { return 0 }
    let distinctPorts = Set(conflicting.flatMap(\.conflictingPorts))
    return distinctPorts.isEmpty ? conflicting.count : distinctPorts.count
  }

  private static func breakPhase(_ snapshot: SmartBreakSnapshot) -> PetBreakPhase {
    switch snapshot.phase {
    case .warning: return .warning
    case .breakActive:
      return snapshot.sessionKind == .manualScreensaver ? .manualScreensaver : .active
    default: return .idle
    }
  }

  // MARK: - External agent presence

  private func installWorkspaceObservers() {
    let names: [Notification.Name] = [
      NSWorkspace.didLaunchApplicationNotification,
      NSWorkspace.didTerminateApplicationNotification,
    ]
    for name in names {
      let token = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { self?.publishExternalAgentPresence() }
      }
      workspaceObservers.append(token)
    }
  }

  /// Event-driven presence check. There is no polling timer: the signal is republished only
  /// when an application launches or terminates.
  private func publishExternalAgentPresence() {
    let application = Self.currentExternalAgent()
    stage.send(
      .externalAgentPresence(
        isRunning: application != nil,
        bundleID: application?.bundleIdentifier
      )
    )
  }

  static func currentExternalAgent() -> NSRunningApplication? {
    for bundleID in knownExternalAgentBundleIDs {
      if let application = NSRunningApplication.runningApplications(
        withBundleIdentifier: bundleID
      ).first {
        return application
      }
    }
    let names = Set(knownExternalAgentDisplayNames.map { $0.lowercased() })
    return NSWorkspace.shared.runningApplications.first { application in
      guard
        let name = application.localizedName?
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased()
      else { return false }
      return names.contains(name)
    }
  }

  /// Activates the external agent host. Public AppKit API only: no AppleScript, no
  /// accessibility permission, no new process. When the host is not running the pet falls
  /// back to its own settings pane instead of doing nothing.
  private func activateExternalAgent(bundleID: String?) {
    let application: NSRunningApplication?
    if let bundleID, !bundleID.isEmpty {
      application =
        NSRunningApplication.runningApplications(
          withBundleIdentifier: bundleID
        ).first
    } else {
      application = Self.currentExternalAgent()
    }
    guard let application else {
      settings.showPet()
      return
    }
    application.activate(options: [])
  }
}

// MARK: - Navigation

extension PetCompanionBridge: PetNavigationDelegate {
  /// Navigation only. The pet never executes a destructive operation; it opens an existing
  /// MacDevPilot surface or activates the external agent host.
  func petDidRequestNavigation(to target: PetNavigationTarget, externalBundleID: String?) {
    switch target {
    case .services:
      settings.navigation.pane = .services
      settings.showSettings()
    case .ports:
      settings.navigation.pane = .ports
      settings.showSettings()
    case .clipboard:
      openClipboardPanel()
    case .smartBreak:
      settings.navigation.pane = .smartBreak
      settings.showSettings()
    case .settings:
      settings.showPet()
    case .externalAgent:
      activateExternalAgent(bundleID: externalBundleID)
    }
  }

  func petDidRequestOpenSettings() {
    settings.showPet()
  }
}
