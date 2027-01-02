import AppKit
import Combine
import DevPilotCore
import DevPilotPetCore
import DevPilotPetUI
import SwiftUI
import UserNotifications

/// Late-binding holder so the Settings pane builder can reach the pet stage that is
/// created after the settings window controller.
final class PetStageBox {
  var stage: PetStageCoordinator?
  var market: PetMarketController?
}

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
        onConfigureService: delegate.coordinator.settings.showService,
        onOpenClipboard: delegate.coordinator.showClipboard,
        onOpenQuickCommand: delegate.coordinator.showQuickCommand,
        confirmationStore: delegate.coordinator.confirmationArbiter,
        petQuickBar: {
          AnyView(
            PetMenuQuickBarView(
              stage: delegate.coordinator.pet.stage,
              onOpenPetSettings: { delegate.coordinator.settings.showPet() }))
        },
        companionQuickBar: {
          AnyView(
            CompanionMenuBar(model: delegate.coordinator.companion.model) {
              delegate.coordinator.settings.showCompanion()
            })
        },
        windowLayoutQuickBar: {
          AnyView(
            WindowLayoutMenuQuickBarView(
              coordinator: delegate.coordinator.windowLayout,
              onOpenSettings: { delegate.coordinator.settings.showWindowLayout() }))
        },
        keepAwakeQuickCard: {
          AnyView(
            KeepAwakeMenuCardView(
              controller: delegate.coordinator.keepAwake,
              onOpenSettings: { delegate.coordinator.settings.showKeepAwake() }))
        },
        onOpenPortsPreferences: delegate.coordinator.settings.showPortsPreferences,
        onOpenToolbox: { delegate.coordinator.settings.showPane(.toolbox) },
        hostsQuickSummary: { delegate.coordinator.hostsManager.quickSummary() },
        onOpenHosts: { delegate.coordinator.settings.showHosts() }
      )
      .devPilotAppearance()
    } label: {
      DevPilotStatusItemLabel(
        smartBreak: delegate.coordinator.smartBreak,
        keepAwake: delegate.coordinator.keepAwake
      )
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
  let keepAwake: KeepAwakeController
  @State private var paused = false
  @State private var awakeBadge = false

  init(smartBreak: SmartBreakController, keepAwake: KeepAwakeController) {
    self.smartBreak = smartBreak
    self.keepAwake = keepAwake
    _paused = State(
      initialValue: smartBreak.snapshot.phase == .paused || smartBreak.snapshot.phase == .suppressed
    )
    _awakeBadge = State(initialValue: keepAwake.showActiveMenuBarBadge)
  }

  var body: some View {
    Image("MenuBarIcon")
      .renderingMode(.template)
      .overlay(alignment: .topTrailing) {
        if awakeBadge {
          Image(systemName: "cup.and.saucer.fill")
            .font(.system(size: 7))
            .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if paused {
          Image(systemName: "pause.circle.fill")
            .font(.system(size: 8))
            .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
        }
      }
      .accessibilityLabel(accessibilityTitle)
      .accessibilityIdentifier("devpilot.statusItem")
      .onReceive(
        smartBreak.$snapshot.map { $0.phase == .paused || $0.phase == .suppressed }
          .removeDuplicates()
      ) { paused = $0 }
      .onReceive(
        Publishers.CombineLatest(
          keepAwake.$isActive,
          keepAwake.store.$preferences.map(\.showMenuBarBadge)
        )
        .map { $0 && $1 }
        .removeDuplicates()
      ) { awakeBadge = $0 }
  }

  private var accessibilityTitle: String {
    var parts = ["DevPilot"]
    if awakeBadge { parts.append("防休眠已开启") }
    if paused { parts.append("智能休息已暂停") }
    return parts.joined(separator: "，")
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
  let clipboard: ClipboardController
  let clipboardPanel: ClipboardPanelController
  let quickCommandPanel: QuickCommandPanelController
  let commandCoordinator: AlfredCommandCoordinator
  let confirmationArbiter: ConfirmationArbiterStore
  let companion: CompanionCoordinator
  let hotKeyRegistry: GlobalHotKeyRegistry
  let windowLayout: WindowLayoutCoordinator
  let keepAwake: KeepAwakeController
  let hostsManager: HostsManagerController
  private let toolbox = BundledToolbox()
  private var recordingLeaseTokens: [String: UUID] = [:]
  /// Standalone desktop pet. Disabled by default: no panel, no task and no watcher.
  ///
  /// The bridge needs the settings controller, while the settings controller needs a way
  /// to reach the pet stage. The lazy binding resolves that cycle without capturing an
  /// uninitialized `self`.
  lazy var pet: PetCompanionBridge = {
    let bridge = PetCompanionBridge(
      settings: settings, catalog: catalog, ports: ports, clipboard: clipboard,
      smartBreak: smartBreak,
      openClipboardPanel: { [weak self] in self?.showClipboard() })
    petStageBox.stage = bridge.stage
    petStageBox.market = bridge.market
    return bridge
  }()
  private let petStageBox: PetStageBox
  private var startupTask: Task<Void, Never>?
  private var watcherTask: Task<Void, Never>?
  private var clipboardPresentationObservers = Set<AnyCancellable>()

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
    let confirmationArbiter = ConfirmationArbiterStore()
    let catalog = ServiceCatalogModel(
      repository: repository, preferences: ServiceCatalogPreferencesStore(),
      runtime: (runtime as (any ServiceCatalogControlling)?) ?? UnavailableServiceCatalogRuntime(),
      confirmationStore: confirmationArbiter, legacy: preferences.values)
    let hotKeyRegistry = GlobalHotKeyRegistry()
    self.preferences = preferences
    self.portsPreferences = portsPreferences
    self.dashboard = dashboard
    self.catalog = catalog
    self.login = login
    let smartBreak = SmartBreakController(
      presenter: BreakOverlayCoordinator(), hotKey: hotKeyRegistry.makeSmartBreakAdapter())
    self.smartBreak = smartBreak
    let clipboard = ClipboardController(
      directory: supportDirectory.appendingPathComponent("Clipboard", isDirectory: true),
      hotKey: hotKeyRegistry.makeClipboardAdapter())
    self.clipboard = clipboard
    clipboardPanel = ClipboardPanelController(model: clipboard)
    self.confirmationArbiter = confirmationArbiter
    self.hotKeyRegistry = hotKeyRegistry
    let commandCoordinator = AlfredCommandCoordinator(
      hotKeyController: hotKeyRegistry.makeQuickCommandAdapter(),
      fileSearchHotKeyController: hotKeyRegistry.makeFileSearchAdapter(),
      workflowHotKeyFactory: { hotKeyRegistry.makeWorkflowAdapter($0) })
    self.commandCoordinator = commandCoordinator
    let companion = CompanionCoordinator(
      root: supportDirectory.appendingPathComponent("companion", isDirectory: true),
      commands: commandCoordinator, registry: hotKeyRegistry, smartBreak: smartBreak)
    self.companion = companion
    let quickCommandPanel = QuickCommandPanelController(clipboard: clipboard)
    self.quickCommandPanel = quickCommandPanel
    let recordingLease = hotKeyRegistry.makeRecordingLeaseCoordinator()
    let windowLayout = WindowLayoutCoordinator(
      hotKey: hotKeyRegistry.makeWindowLayoutAdapter(),
      recordingLease: recordingLease
    )
    self.windowLayout = windowLayout
    let keepAwake = KeepAwakeController()
    self.keepAwake = keepAwake
    let hostsManager = HostsManagerController(confirmationStore: confirmationArbiter)
    self.hostsManager = hostsManager
    let petStageBox = PetStageBox()
    self.petStageBox = petStageBox
    self.settings = SettingsWindowController(
      preferences: preferences, login: login, portsPreferences: portsPreferences, catalog: catalog,
      smartBreak: smartBreak, clipboard: clipboard, confirmationStore: confirmationArbiter,
      companionSettingsBuilder: { AnyView(CompanionSettingsView(model: companion.model)) },
      petSettingsBuilder: {
        guard let stage = petStageBox.stage, let market = petStageBox.market else {
          return AnyView(EmptyView())
        }
        return AnyView(PetSettingsView(stage: stage, market: market))
      },
      fileSearchSettingsBuilder: {
        AnyView(FileSearchSettingsView(coordinator: commandCoordinator))
      },
      workflowSettingsBuilder: {
        AnyView(WorkflowSettingsView(coordinator: commandCoordinator))
      },
      gatewaySettingsBuilder: {
        AnyView(GatewaySettingsView(coordinator: commandCoordinator))
      },
      localLLMSettingsBuilder: {
        AnyView(LocalLLMSettingsView(controller: commandCoordinator.localLLM))
      },
      windowLayoutSettingsBuilder: {
        AnyView(WindowLayoutSettingsView(coordinator: windowLayout))
      },
      keepAwakeSettingsBuilder: {
        AnyView(KeepAwakeSettingsView(controller: keepAwake))
      },
      hostsSettingsBuilder: {
        AnyView(HostsManagerView(controller: hostsManager))
      },
      hotKeyRecordingLease: recordingLease,
      toolbox: toolbox)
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
        }, confirmationStore: confirmationArbiter)
    } else {
      self.ports = nil
    }
    settings.portsModel = self.ports
    settings.navigation.onOpenClipboardHistory = { [weak self] in self?.showClipboard() }
    clipboardPanel.localLLM = commandCoordinator.localLLM
    clipboardPanel.onOpenLocalLLMSettings = { [weak self] in
      self?.settings.showPane(.localLLM)
    }
    settings.shortcutSettingsBuilder = { [weak self] visible in
      AnyView(
        DevPilotShortcutSettings(
          clipboard: clipboard, commands: commandCoordinator, smartBreak: smartBreak,
          isVisible: visible,
          openClipboard: { [weak self] in self?.showClipboard() },
          openWorkbench: { [weak self] in self?.showQuickCommand() },
          windowLayout: windowLayout,
          onOpenWindowLayoutSettings: { [weak self] in self?.settings.showWindowLayout() },
          onOpenWorkflowSettings: { [weak self] in self?.settings.showPane(.workflow) }))
    }
    commandCoordinator.$commandFlags.sink { [weak quickCommandPanel] in
      quickCommandPanel?.updateFeatureFlags($0)
    }.store(in: &clipboardPresentationObservers)
    quickCommandPanel.onClose = { [weak commandCoordinator] in commandCoordinator?.closePanel() }
    quickCommandPanel.isChoosingDirectory = { [weak commandCoordinator] in
      commandCoordinator?.isChoosingFileSearchRoot == true
    }
    quickCommandPanel.onSearch = { [weak self] query in self?.showClipboard(query: query) }
    quickCommandPanel.onOpenHistoryEntry = { [weak self] query, entryID in
      self?.showClipboard(query: query, selecting: entryID)
    }
    quickCommandPanel.onLiveQueryChange = { [weak commandCoordinator] mode, text, locked in
      commandCoordinator?.updateLiveInput(mode: mode, text: text, clipboardLocked: locked)
    }
    quickCommandPanel.onExecutePrimary = { [weak commandCoordinator] idx, mode, rawText in
      commandCoordinator?.executePrimary(at: idx, mode: mode, rawText: rawText)
    }
    quickCommandPanel.onExecuteSecondary = { [weak commandCoordinator] idx in
      commandCoordinator?.executeSecondary(at: idx)
    }
    quickCommandPanel.onCopySelected = { [weak commandCoordinator] idx in
      commandCoordinator?.copySelected(at: idx)
    }
    quickCommandPanel.onCancelStream = { [weak commandCoordinator, weak companion] in
      if commandCoordinator?.streamTitle == "伴侣" {
        companion?.emergencyStop()
        return
      }
      commandCoordinator?.cancelActiveStream()
    }
    quickCommandPanel.canCaptureBeforePresent = { [weak windowLayout] in
      windowLayout?.isActiveForCapture ?? false
    }
    quickCommandPanel.onBeforePresentAsync = { [weak windowLayout] in
      await windowLayout?.captureTargetForQuickCommandAsync()
    }
    quickCommandPanel.onReleaseCapturedTarget = { [weak windowLayout] opaque in
      windowLayout?.releaseCapturedTarget(opaque)
    }
    windowLayout.onOpenSettings = { [weak self] in
      self?.settings.showWindowLayout()
    }
    hotKeyRegistry.shouldRestoreWindowLayoutAfterRecording = { [weak windowLayout] in
      windowLayout?.canRestoreAfterRecording ?? false
    }
    hotKeyRegistry.onRecordingStateDidChange = { [weak self, weak windowLayout] suspended in
      self?.companion.recordingChanged(suspended)
      windowLayout?.handleRecordingStateDidChange(suspended: suspended)
      if !suspended, let self {
        // R2-M4: Refresh cached UI registration status/errors after recording lease restoration.
        self.commandCoordinator.refreshHotKeyRegistrationState()
        if self.hotKeyRegistry.hasSmartBreakRestorationError {
          self.smartBreak.setShortcutRecording(true)
          self.smartBreak.setShortcutRecording(false)
        }
      }
    }
    commandCoordinator.onHotKeyRecordingChange = { [weak self] owner, recording in
      guard let self else { return }
      if recording {
        if self.recordingLeaseTokens[owner] == nil {
          self.recordingLeaseTokens[owner] = self.hotKeyRegistry.beginRecordingLease(owner: owner)
        }
      } else if let token = self.recordingLeaseTokens.removeValue(forKey: owner) {
        self.hotKeyRegistry.endRecordingLease(token)
      }
    }
    commandCoordinator.windowLayoutStatusProvider = { [weak windowLayout] in
      windowLayout?.quickCommandStatus() ?? (
        enabled: false, requiresRecovery: false, trusted: false
      )
    }
    commandCoordinator.windowLayoutTargetProvider = { [weak quickCommandPanel] in
      quickCommandPanel?.capturedWindowTarget
    }
    commandCoordinator.onExecuteWindowLayout = { [weak windowLayout] spec, captured in
      guard let windowLayout else { return "窗口布局不可用。" }
      return windowLayout.executeQuickCommand(spec: spec, capturedOpaque: captured)
    }
    commandCoordinator.onOpenWindowLayoutSettings = { [weak self] in
      self?.settings.showWindowLayout()
    }
    commandCoordinator.keepAwakeStatusProvider = { [weak keepAwake] in
      guard let keepAwake else { return (false, "防休眠不可用。") }
      return (keepAwake.isActive, keepAwake.handleCommand(.status))
    }
    commandCoordinator.onKeepAwakeCommand = { [weak keepAwake] command in
      keepAwake?.handleCommand(command) ?? "防休眠不可用。"
    }
    commandCoordinator.onOpenKeepAwakeSettings = { [weak self] in
      self?.settings.showKeepAwake()
    }
    commandCoordinator.hostsSummaryProvider = { [weak hostsManager] in
      hostsManager?.quickSummary() ?? (activeCount: 0, hasPendingDraft: false, activeTitles: [])
    }
    commandCoordinator.hostsEnabledEntriesProvider = { [weak hostsManager] query in
      hostsManager?.searchEnabledEntries(query: query) ?? []
    }
    commandCoordinator.onOpenHostsManager = { [weak self] in
      self?.settings.showHosts()
    }
    commandCoordinator.onOpenToolboxTool = { [toolbox] slug in
      toolbox.open(toolSlug: slug)
    }
    commandCoordinator.snippetCatalogProvider = {
      TextSnippetPreferences().load()
    }
    commandCoordinator.onOpenSnippetSettings = { [weak self] in
      self?.settings.showClipboard()
    }
    commandCoordinator.latestClipboardTextProvider = { [weak self] in
      guard let self else { return nil }
      return self.clipboard.entries.first { entry in
        entry.kind == .text
          && !entry.text.isEmpty
          && ClipboardSecretScanner.shared.firstMatch(in: entry.text) == nil
      }?.text
    }
    quickCommandPanel.hudState.onCopyStream = { [weak commandCoordinator] output in
      commandCoordinator?.copyStreamResult(output)
    }
    quickCommandPanel.hudState.onClearStream = { [weak commandCoordinator] in
      commandCoordinator?.clearStreamDrawer()
    }
    quickCommandPanel.onTargetSubmit = { [weak self] route in
      guard let self else { return }
      _ = self.commandCoordinator.executePrimary(mode: route.mode, rawText: route.remainder)
    }
    commandCoordinator.onOpenSettingsPane = { [weak self] pane in
      self?.settings.showPane(pane)
    }
    commandCoordinator.onOpenServices = { [weak self] in
      self?.settings.showPane(.services)
    }
    commandCoordinator.onOpenPorts = { [weak self] in
      self?.settings.showPane(.ports)
    }
    commandCoordinator.onDismissPanel = { [weak self] in
      self?.quickCommandPanel.close()
    }
    commandCoordinator.onShowWorkflow = { [weak self] keyword in
      guard let self, self.canShowPanel else { return false }
      return self.quickCommandPanel.showWorkflow(keyword, returningTo: self.prepareWorkbench())
    }
    commandCoordinator.postWorkflowNotification = {
      let center = UNUserNotificationCenter.current()
      guard try await center.requestAuthorization(options: [.alert]) else { return false }
      let content = UNMutableNotificationContent()
      content.title = "MacDevPilot"
      content.body = "工作流已完成，可在工作台查看结果。"
      try await center.add(
        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
      return true
    }
    commandCoordinator.onToggleQuickCommand = { [weak self] in
      self?.toggleQuickCommand()
    }
    commandCoordinator.onToggleFileSearch = { [weak self] in
      guard let self, self.canShowPanel else { return }
      self.quickCommandPanel.toggleFileSearch(returningTo: self.prepareWorkbench())
    }
    commandCoordinator.currentFileSelection = { [weak quickCommandPanel] in
      guard let hud = quickCommandPanel?.hudState,
        hud.candidates.indices.contains(hud.selectedIndex)
      else { return nil }
      return hud.candidates[hud.selectedIndex].fileResult
    }
    commandCoordinator.onCommandActivity = { [weak self] active, _ in
      self?.pet.reportCommandActivity(active: active)
    }
    commandCoordinator.petCatalogProvider = { [weak self] in
      guard let stage = self?.pet.stage else { return [] }
      let selectedID = stage.preferences.selectedPackID
      return stage.availablePacks.map { pack in
        (
          id: pack.id, name: pack.displayName, author: pack.manifest.author,
          isActive: pack.id == selectedID
        )
      }
    }
    commandCoordinator.onSelectPetPack = { [weak self] packID in
      guard let stage = self?.pet.stage else { return }
      var next = stage.preferences
      next.selectedPackID = packID
      next.enabled = true
      stage.setPreferences(next)
      self?.quickCommandPanel.dismissReturningFocus()
    }
    companion.ownsWindow = { [weak self] window in
      guard let self else { return false }
      return (settings.navigation.pane == .companion && window === settings.window)
        || (commandCoordinator.streamTitle == "伴侣" && window === quickCommandPanel.window)
    }
    companion.model.onOpenPetSettings = { [weak self] in self?.settings.showPet() }
    companion.onPetActivity = { [weak self] in self?.pet.reportCompanionActivity(active: $0) }
    companion.onPresentationOwnershipChanged = { [weak self] enabled, form in
      guard let self else { return }
      self.pet.stage.setCompanionPresentation(
        enabled: enabled, form: form,
        suppressed: self.companion.avatar?.isPresentationSuppressed ?? false)
    }
    companion.petMenuProvider = { [weak self] in self?.pet.stage.makeContextMenu() ?? NSMenu() }
    pet.stage.onOpenCompanion = { [weak self] in
      guard let self else { return }
      if self.companion.model.isEnabled {
        self.companion.showConversation()
      } else {
        self.settings.showCompanion()
      }
    }
    companion.model.onPetSelected = { [weak self] id in
      guard let self, self.companion.model.canEdit else { return }
      let stage = self.pet.stage
      guard stage.availablePacks.contains(where: { $0.id == id }) else { return }
      var next = stage.preferences
      next.selectedPackID = id
      stage.setPreferences(next)
      self.companion.model.selectedPetID = id
    }
    commandCoordinator.onOpenPetMarket = { [weak self] in
      guard let self else { return }
      self.pet.market.openMarketTab()
      self.settings.showPet()
    }
    bindCommandHUDState()
    clipboard.onOpenPanel = { [weak self] in
      guard let self, self.canShowPanel else { return }
      if !self.clipboardPanel.handleGlobalShortcut(self.clipboard.activeShortcut) {
        self.showClipboard()
      }
    }
    clipboardPanel.onOpenSettings = { [weak self] in self?.settings.showClipboard() }
    clipboardPanel.onOpenQuickCommand = { [weak self] in self?.showQuickCommand() }
    clipboardPanel.onOpenClipboardAction = { [weak self] text, isBot in
      guard let self, self.canShowPanel else { return }
      self.quickCommandPanel.showClipboardAction(
        text, isBot: isBot, coordinator: self.commandCoordinator,
        returningTo: self.prepareWorkbench())
    }
    quickCommandPanel.onOpenShortcutSettings = { [weak self] in self?.settings.showPane(.shortcuts)
    }
    observeClipboardPresentationPriority()
  }

  func showSettings() { settings.showSettings() }

  func showClipboard() { showClipboard(query: nil) }

  private func showClipboard(query: String?, selecting entryID: UUID? = nil) {
    guard canShowPanel else { return }
    clipboardPanel.show(
      query: query, selecting: entryID, returningTo: quickCommandPanel.closeForPanelSwitch())
  }

  private var canShowPanel: Bool {
    smartBreak.snapshot.phase != .breakActive && smartBreak.snapshot.phase != .warning
      && confirmationArbiter.activeProposal == nil && !settings.hasRecoveryConfirmation
      && !commandCoordinator.isChoosingFileSearchRoot
  }

  private func prepareWorkbench() -> PanelFocusTarget? {
    quickCommandPanel.hudState.clipboardShortcutIndex = clipboard.activeShortcut?.quickCopyIndex
    return clipboardPanel.closeForPanelSwitch()
  }

  func showQuickCommand() {
    guard canShowPanel else { return }
    quickCommandPanel.show(returningTo: prepareWorkbench())
  }

  func toggleQuickCommand() {
    guard !commandCoordinator.isChoosingFileSearchRoot else { return }
    if quickCommandPanel.isPanelVisible {
      quickCommandPanel.dismissReturningFocus()
    } else {
      showQuickCommand()
    }
  }

  private func observeClipboardPresentationPriority() {
    DistributedNotificationCenter.default().publisher(
      for: Notification.Name("com.apple.screenIsLocked")
    )
    .receive(on: DispatchQueue.main)
    .sink { [weak self] _ in
      self?.quickCommandPanel.close()
      self?.commandCoordinator.clearSession()
    }.store(in: &clipboardPresentationObservers)
    let workspaceCenter = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
      NSWorkspace.sessionDidResignActiveNotification,
    ] {
      workspaceCenter.publisher(for: name)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
          self?.quickCommandPanel.close()
          self?.commandCoordinator.clearSession()
        }.store(in: &clipboardPresentationObservers)
    }
    let breakIsShowing = smartBreak.$snapshot
      .map { $0.phase == .warning || $0.phase == .breakActive }
    let confirmationIsShowing = confirmationArbiter.$state.map {
      if case .awaiting = $0 { return true }
      return false
    }
    Publishers.CombineLatest(breakIsShowing, confirmationIsShowing)
      .map { $0 || $1 }
      .removeDuplicates()
      .filter { $0 }
      .sink { [weak self] _ in
        self?.clipboardPanel.close()
        self?.quickCommandPanel.close()
      }
      .store(in: &clipboardPresentationObservers)
  }

  private func bindCommandHUDState() {
    let hud = quickCommandPanel.hudState
    commandCoordinator.$candidates
      .sink { [weak hud] in hud?.candidates = $0 }
      .store(in: &clipboardPresentationObservers)
    commandCoordinator.$selectedIndex
      .sink { [weak hud] in hud?.selectedIndex = $0 }
      .store(in: &clipboardPresentationObservers)
    commandCoordinator.$statusBanner
      .sink { [weak hud] in hud?.statusBanner = $0 }
      .store(in: &clipboardPresentationObservers)
    commandCoordinator.$streamTitle
      .sink { [weak hud] in hud?.streamTitle = $0 }
      .store(in: &clipboardPresentationObservers)
    commandCoordinator.$streamOutput
      .sink { [weak hud] in hud?.streamOutput = $0 }
      .store(in: &clipboardPresentationObservers)
    commandCoordinator.$isStreaming
      .sink { [weak hud] in hud?.isStreaming = $0 }
      .store(in: &clipboardPresentationObservers)
    commandCoordinator.$streamError
      .sink { [weak hud] in hud?.streamError = $0 }
      .store(in: &clipboardPresentationObservers)
  }

  func runStartupActions() {
    guard startupTask == nil else { return }
    smartBreak.start()
    startPanelControllers(clipboard: clipboard, commands: commandCoordinator)
    pet.start()
    companion.start()
    windowLayout.start()
    startupTask = Task {
      await hostsManager.refresh()
      await catalog.startup()
    }
    watcherTask = Task { await catalog.watchConfiguration() }
  }

  func shutdown() {
    // Termination must close windows synchronously, without another run-loop turn.
    companion.shutdown()
    pet.shutdown()
    toolbox.stop()
    commandCoordinator.shutdown()
    commandCoordinator.localLLM.shutdown()
    clipboardPanel.close()
    quickCommandPanel.close()
    for token in recordingLeaseTokens.values {
      hotKeyRegistry.endRecordingLease(token)
    }
    recordingLeaseTokens.removeAll()
    windowLayout.shutdown()
    keepAwake.shutdown()
    confirmationArbiter.reset()
    clipboard.shutdown()
    clipboardPresentationObservers.removeAll()
    smartBreak.shutdown()
    hotKeyRegistry.shutdown()
    startupTask?.cancel()
    startupTask = nil
    watcherTask?.cancel()
    watcherTask = nil
  }
}
