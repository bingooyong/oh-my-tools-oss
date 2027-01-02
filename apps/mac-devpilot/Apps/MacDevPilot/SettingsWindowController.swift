import AppKit
import Combine
import DevPilotCore
import ServiceManagement
import SwiftUI

#if DEV_PILOT_UI_FIXTURES
  struct SettingsRouteTestAnchor: NSViewRepresentable {
    let id: String

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.identifier = NSUserInterfaceItemIdentifier(id)
      return view
    }

    func updateNSView(_: NSView, context: Context) {}
  }
#endif

@MainActor
final class SystemLoginItemController: LoginItemControlling {
  private let service = SMAppService.mainApp

  var status: LoginItemStatus {
    switch service.status {
    case .notRegistered: .notRegistered
    case .enabled: .enabled
    case .requiresApproval: .requiresApproval
    case .notFound: .notFound
    @unknown default: .notFound
    }
  }

  func setEnabled(_ enabled: Bool) async throws {
    if enabled {
      guard status != .enabled else { return }
      do {
        try service.register()
      } catch {
        guard status != .enabled else { return }
        throw error
      }
    } else {
      guard status != .notRegistered else { return }
      do {
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<Void, Error>) in
          service.unregister { @Sendable error in
            if let error {
              continuation.resume(throwing: error)
            } else {
              continuation.resume()
            }
          }
        }
      } catch {
        guard status != .notRegistered else { return }
        throw error
      }
    }
  }

  func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// One retained native window, shared by the gear and Command-comma.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
  private static let defaultContentSize = NSSize(width: 1280, height: 800)
  private static let workflowContentSize = NSSize(width: 1472, height: 860)

  let navigation = SettingsNavigation()
  let servicesEditor: ServicesSettingsEditor?
  var portsModel: PortsViewModel?
  var shortcutSettingsBuilder: ((Bool) -> AnyView)?
  private let preferences: MaintenancePreferencesStore
  private let login: LoginItemModel
  private let portsPreferences: PortsPreferencesStore
  private let catalog: ServiceCatalogModel?
  private let smartBreak: SmartBreakController?
  private let clipboard: ClipboardController?
  private let confirmationStore: ConfirmationArbiterStore?
  private let portsDraft: PortsSettingsDraft
  private let companionSettingsBuilder: (() -> AnyView)?
  private let petSettingsBuilder: (() -> AnyView)?
  private let fileSearchSettingsBuilder: (() -> AnyView)?
  private let workflowSettingsBuilder: (() -> AnyView)?
  private let gatewaySettingsBuilder: (() -> AnyView)?
  private let localLLMSettingsBuilder: (() -> AnyView)?
  private let windowLayoutSettingsBuilder: (() -> AnyView)?
  private let keepAwakeSettingsBuilder: (() -> AnyView)?
  private let hostsSettingsBuilder: (() -> AnyView)?
  private let hotKeyRecordingLease: HotKeyRecordingLeaseCoordinator?
  private let toolbox: BundledToolbox?
  private var needsWorkflowExpansion = false
  private var isTransitioningFullScreen = false

  private var isShowingWorkflow: Bool {
    navigation.pane == .workflow && workflowSettingsBuilder != nil
  }

  var hasRecoveryConfirmation: Bool { portsDraft.recoveryConfirmation != nil }
  var recoveryConfirmationPresented: AnyPublisher<Bool, Never> {
    portsDraft.$recoveryConfirmation.map { $0 != nil }.eraseToAnyPublisher()
  }

  init(
    preferences: MaintenancePreferencesStore, login: LoginItemModel,
    portsPreferences: PortsPreferencesStore = PortsPreferencesStore(),
    catalog: ServiceCatalogModel? = nil, smartBreak: SmartBreakController? = nil,
    clipboard: ClipboardController? = nil, confirmationStore: ConfirmationArbiterStore? = nil,
    companionSettingsBuilder: (() -> AnyView)? = nil,
    petSettingsBuilder: (() -> AnyView)? = nil,
    fileSearchSettingsBuilder: (() -> AnyView)? = nil,
    workflowSettingsBuilder: (() -> AnyView)? = nil,
    gatewaySettingsBuilder: (() -> AnyView)? = nil,
    localLLMSettingsBuilder: (() -> AnyView)? = nil,
    windowLayoutSettingsBuilder: (() -> AnyView)? = nil,
    keepAwakeSettingsBuilder: (() -> AnyView)? = nil,
    hostsSettingsBuilder: (() -> AnyView)? = nil,
    hotKeyRecordingLease: HotKeyRecordingLeaseCoordinator? = nil,
    toolbox: BundledToolbox? = nil
  ) {
    self.preferences = preferences
    self.login = login
    self.portsPreferences = portsPreferences
    self.catalog = catalog
    self.servicesEditor = catalog.map(ServicesSettingsEditor.init)
    self.smartBreak = smartBreak
    self.clipboard = clipboard
    self.confirmationStore = confirmationStore
    self.companionSettingsBuilder = companionSettingsBuilder
    self.petSettingsBuilder = petSettingsBuilder
    self.fileSearchSettingsBuilder = fileSearchSettingsBuilder
    self.workflowSettingsBuilder = workflowSettingsBuilder
    self.gatewaySettingsBuilder = gatewaySettingsBuilder
    self.localLLMSettingsBuilder = localLLMSettingsBuilder
    self.windowLayoutSettingsBuilder = windowLayoutSettingsBuilder
    self.keepAwakeSettingsBuilder = keepAwakeSettingsBuilder
    self.hostsSettingsBuilder = hostsSettingsBuilder
    self.hotKeyRecordingLease = hotKeyRecordingLease
    self.toolbox = toolbox
    portsDraft = PortsSettingsDraft(store: portsPreferences, confirmationStore: confirmationStore)
    super.init(window: nil)
    navigation.onPaneChange = { [weak self] in self?.settingsPaneDidChange() }
  }

  required init?(coder: NSCoder) { return nil }

  func showService(_ serviceID: String) {
    servicesEditor?.reveal(serviceID)
    navigation.pane = .services
    showSettings()
  }

  func showClipboard() {
    navigation.pane = .clipboard
    showSettings()
  }

  func showCompanion() {
    navigation.pane = .companion
    showSettings()
  }

  /// Opens the desktop-pet pane. The pane is only reachable when the host injected a
  /// real pet settings builder.
  func showPet() {
    navigation.pane = .pet
    showSettings()
  }

  /// Opens the window-layout pane when the host injected a window layout settings builder.
  func showWindowLayout() {
    navigation.pane = .windowLayout
    showSettings()
  }

  /// Opens the Keep Awake pane when the host injected a keep-awake settings builder.
  func showKeepAwake() {
    navigation.pane = .keepAwake
    showSettings()
  }

  /// Opens the Hosts manager pane when the host injected a hosts settings builder.
  func showHosts() {
    navigation.pane = .hosts
    showSettings()
  }

  func showPane(_ pane: SettingsPane) {
    navigation.showsPortsPreferences = false
    navigation.pane = pane
    showSettings()
  }

  func showPortsPreferences() {
    navigation.pane = .ports
    navigation.showsPortsPreferences = true
    showSettings()
  }

  func windowWillClose(_ notification: Notification) {
    needsWorkflowExpansion = false
    navigation.dismissServiceOccupants()
    portsDraft.cancelRecovery()
    catalog?.cancelStop(owner: navigation.stopOwner)
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    isTransitioningFullScreen = true
  }

  func windowDidEnterFullScreen(_ notification: Notification) {
    isTransitioningFullScreen = false
  }

  func windowWillExitFullScreen(_ notification: Notification) {
    isTransitioningFullScreen = true
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    isTransitioningFullScreen = false
    expandWorkflowWindowIfNeeded()
  }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    isTransitioningFullScreen = false
    expandWorkflowWindowIfNeeded()
  }

  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    isTransitioningFullScreen = false
  }

  func windowDidDeminiaturize(_ notification: Notification) {
    expandWorkflowWindowIfNeeded()
  }

  private func settingsPaneDidChange() {
    needsWorkflowExpansion = isShowingWorkflow
    expandWorkflowWindowIfNeeded()
  }

  private func expandWorkflowWindowIfNeeded() {
    guard needsWorkflowExpansion, let window, window.isVisible, !window.isMiniaturized,
      !isTransitioningFullScreen, !window.styleMask.contains(.fullScreen)
    else { return }
    needsWorkflowExpansion = false
    guard !window.inLiveResize, let screen = window.screen ?? NSScreen.main else { return }

    let visibleFrame = screen.visibleFrame
    let frame = window.frame
    let preferredFrame = window.frameRect(
      forContentRect: NSRect(origin: .zero, size: Self.workflowContentSize))
    let width = max(frame.width, min(preferredFrame.width, visibleFrame.width))
    let height = max(frame.height, min(preferredFrame.height, visibleFrame.height))
    // An existing oversize frame can only be fitted by shrinking it.
    guard width <= visibleFrame.width, height <= visibleFrame.height,
      width > frame.width || height > frame.height
    else { return }

    let x = min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width)
    let y = min(max(frame.maxY - height, visibleFrame.minY), visibleFrame.maxY - height)
    window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
  }

  func showSettings() {
    login.refresh()
    portsPreferences.reload()
    if let window {
      if isShowingWorkflow && (!window.isVisible || window.isMiniaturized) {
        needsWorkflowExpansion = true
      }
    } else {
      let contentSize = isShowingWorkflow ? Self.workflowContentSize : Self.defaultContentSize
      let settingsWindow = NSWindow(
        contentRect: NSRect(origin: .zero, size: contentSize),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false)
      settingsWindow.title = DevPilotLanguage.text("DevPilot 设置", "DevPilot Settings")
      settingsWindow.titleVisibility = .hidden
      settingsWindow.titlebarAppearsTransparent = true
      settingsWindow.identifier = NSUserInterfaceItemIdentifier("devpilot.settingsWindow")
      settingsWindow.isReleasedWhenClosed = false
      settingsWindow.delegate = self
      settingsWindow.hidesOnDeactivate = false
      settingsWindow.collectionBehavior.insert(.fullScreenPrimary)
      let hostingView = NSHostingView(
        rootView: SettingsView(
          preferences: preferences, login: login, portsPreferences: portsPreferences,
          catalog: catalog, servicesEditor: servicesEditor, smartBreak: smartBreak,
          navigation: navigation, clipboard: clipboard, confirmationStore: confirmationStore,
          portsDraft: portsDraft, companionSettingsBuilder: companionSettingsBuilder, petSettingsBuilder: petSettingsBuilder,
          fileSearchSettingsBuilder: fileSearchSettingsBuilder,
          workflowSettingsBuilder: workflowSettingsBuilder,
          gatewaySettingsBuilder: gatewaySettingsBuilder,
          localLLMSettingsBuilder: localLLMSettingsBuilder,
          windowLayoutSettingsBuilder: windowLayoutSettingsBuilder,
          keepAwakeSettingsBuilder: keepAwakeSettingsBuilder,
          hostsSettingsBuilder: hostsSettingsBuilder,
          hotKeyRecordingLease: hotKeyRecordingLease, portsModel: portsModel,
          shortcutSettingsBuilder: shortcutSettingsBuilder, toolbox: toolbox))
      // AppKit owns the window frame through pane changes and fullscreen transitions.
      hostingView.sizingOptions = []
      settingsWindow.contentView = hostingView
      settingsWindow.contentMinSize = NSSize(width: 720, height: 520)
      settingsWindow.standardWindowButton(.zoomButton)?.isEnabled = true
      if let screen = NSScreen.main ?? NSScreen.screens.first {
        let visibleFrame = screen.visibleFrame
        let preferredFrame = settingsWindow.frameRect(
          forContentRect: NSRect(origin: .zero, size: contentSize))
        let width = min(preferredFrame.width, visibleFrame.width)
        let height = min(preferredFrame.height, visibleFrame.height)
        settingsWindow.setFrame(
          NSRect(
            x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
            width: width, height: height), display: false)
      } else {
        settingsWindow.center()
      }
      window = settingsWindow
      needsWorkflowExpansion = false
    }
    // Activate the agent app before ordering its window. In an LSUIElement app,
    // makeKeyAndOrderFront while another app is active can leave the window
    // visible without a key window. Ordering after activation gives WindowServer
    // one ownership transition instead of racing the old frontmost app.
    activateForSettings()
    showWindow(nil)
    expandWorkflowWindowIfNeeded()
    window?.makeKeyAndOrderFront(nil)
    // A frontmost application can win the activation race during the first
    // run-loop turn. Repeat the same request after the window exists so the
    // visible settings window becomes key as part of the settled transition.
    DispatchQueue.main.async { [weak self] in
      guard let self, let window = self.window, window.isVisible else { return }
      self.activateForSettings()
      window.makeKeyAndOrderFront(nil)
    }
  }

  private func activateForSettings() {
    NSApplication.shared.activate(ignoringOtherApps: true)
    NSRunningApplication.current.activate(
      options: [.activateAllWindows])
  }
}

enum SettingsPane: String, CaseIterable, Identifiable {
  case general = "通用设置"
  case services = "服务"
  case toolbox = "内置工具箱"
  case ports = "端口"
  case hosts = "主机映射"
  case smartBreak = "智能休息"
  case clipboard = "剪贴板"
  case companion = "伴侣"
  case pet = "桌宠"
  case keepAwake = "防休眠"
  case windowLayout = "窗口布局"
  case fileSearch = "文件"
  case workflow = "工作流"
  case gateway = "AI 网关"
  case localLLM = "本机大模型"
  case appearance = "外观"
  case shortcuts = "快捷键"
  var id: Self { self }

  var title: String {
    guard DevPilotLanguage.current == .english else { return rawValue }
    switch self {
    case .general: return "General"
    case .services: return "Services"
    case .toolbox: return "Toolbox"
    case .ports: return "Ports"
    case .hosts: return "Hosts Manager"
    case .smartBreak: return "Smart Breaks"
    case .clipboard: return "Clipboard"
    case .companion: return "Companion"
    case .pet: return "Desktop Pet"
    case .keepAwake: return "Keep Awake"
    case .windowLayout: return "Window Layout"
    case .fileSearch: return "Files"
    case .workflow: return "Workflows"
    case .gateway: return "AI Gateway"
    case .localLLM: return "Local Models"
    case .appearance: return "Appearance"
    case .shortcuts: return "Shortcuts"
    }
  }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .services: "server.rack"
    case .toolbox: "wrench.and.screwdriver"
    case .ports: "network"
    case .hosts: "signpost.right.and.left"
    case .smartBreak: "leaf"
    case .clipboard: "list.clipboard"
    case .companion: "waveform.and.mic"
    case .pet: "pawprint"
    case .keepAwake: "cup.and.saucer"
    case .windowLayout: "macwindow.on.rectangle"
    case .fileSearch: "doc.text.magnifyingglass"
    case .workflow: "flowchart"
    case .gateway: "sparkles"
    case .localLLM: "cpu"
    case .appearance: "paintpalette"
    case .shortcuts: "keyboard"
    }
  }
}

@MainActor
final class SettingsNavigation: ObservableObject {
  private struct ServiceOccupantsRoute {
    let serviceID: String
    let model: PortsViewModel
  }

  @Published var pane: SettingsPane {
    didSet {
      dismissServiceOccupants()
      if oldValue != pane { onPaneChange?() }
    }
  }
  @Published var showsPortsPreferences = false
  @Published private var serviceOccupantsRoute: ServiceOccupantsRoute?
  var isShowingServiceOccupants: Bool { serviceOccupantsRoute != nil }
  fileprivate var onPaneChange: (@MainActor () -> Void)?
  var onOpenClipboardHistory: (@MainActor () -> Void)?
  let stopOwner = UUID()

  init(pane: SettingsPane = .services) { self.pane = pane }

  func showServiceOccupants(of port: UInt16, serviceID: String, in model: PortsViewModel) {
    showsPortsPreferences = false
    pane = .ports
    serviceOccupantsRoute = ServiceOccupantsRoute(serviceID: serviceID, model: model)
    model.showManagementOccupants(of: port)
  }

  func returnToService(in editor: ServicesSettingsEditor?) {
    guard let route = serviceOccupantsRoute else { return }
    editor?.returnFromPortConflict(serviceID: route.serviceID)
    pane = .services
  }

  func dismissServiceOccupants() {
    guard let route = serviceOccupantsRoute else { return }
    serviceOccupantsRoute = nil
    route.model.cancelManagementOccupants()
  }
}

/// The same view is used by the retained native window and isolated preview harness.
struct SettingsView: View {
  let login: LoginItemModel
  let portsPreferences: PortsPreferencesStore
  let catalog: ServiceCatalogModel?
  let servicesEditor: ServicesSettingsEditor?
  let smartBreak: SmartBreakController?
  let clipboard: ClipboardController?
  let confirmationStore: ConfirmationArbiterStore?
  let companionSettingsBuilder: (() -> AnyView)?
  let petSettingsBuilder: (() -> AnyView)?
  let fileSearchSettingsBuilder: (() -> AnyView)?
  let workflowSettingsBuilder: (() -> AnyView)?
  let gatewaySettingsBuilder: (() -> AnyView)?
  let localLLMSettingsBuilder: (() -> AnyView)?
  let windowLayoutSettingsBuilder: (() -> AnyView)?
  let keepAwakeSettingsBuilder: (() -> AnyView)?
  let hostsSettingsBuilder: (() -> AnyView)?
  let hotKeyRecordingLease: HotKeyRecordingLeaseCoordinator?
  let portsModel: PortsViewModel?
  let shortcutSettingsBuilder: ((Bool) -> AnyView)?
  let toolbox: BundledToolbox?
  @StateObject private var portsDraft: PortsSettingsDraft
  @StateObject private var navigation: SettingsNavigation

  init(
    preferences: MaintenancePreferencesStore, login: LoginItemModel,
    portsPreferences: PortsPreferencesStore = PortsPreferencesStore(),
    catalog: ServiceCatalogModel? = nil, initialPane: SettingsPane = .services,
    servicesEditor: ServicesSettingsEditor? = nil, smartBreak: SmartBreakController? = nil,
    navigation: SettingsNavigation? = nil, clipboard: ClipboardController? = nil,
    confirmationStore: ConfirmationArbiterStore? = nil, portsDraft: PortsSettingsDraft? = nil,
    companionSettingsBuilder: (() -> AnyView)? = nil,
    petSettingsBuilder: (() -> AnyView)? = nil,
    fileSearchSettingsBuilder: (() -> AnyView)? = nil,
    workflowSettingsBuilder: (() -> AnyView)? = nil,
    gatewaySettingsBuilder: (() -> AnyView)? = nil,
    localLLMSettingsBuilder: (() -> AnyView)? = nil,
    windowLayoutSettingsBuilder: (() -> AnyView)? = nil,
    keepAwakeSettingsBuilder: (() -> AnyView)? = nil,
    hostsSettingsBuilder: (() -> AnyView)? = nil,
    hotKeyRecordingLease: HotKeyRecordingLeaseCoordinator? = nil,
    portsModel: PortsViewModel? = nil,
    shortcutSettingsBuilder: ((Bool) -> AnyView)? = nil, toolbox: BundledToolbox? = nil
  ) {
    self.login = login
    self.portsPreferences = portsPreferences
    self.catalog = catalog
    self.servicesEditor = servicesEditor ?? catalog.map(ServicesSettingsEditor.init)
    self.smartBreak = smartBreak
    self.clipboard = clipboard
    self.confirmationStore = confirmationStore
    self.companionSettingsBuilder = companionSettingsBuilder
    self.petSettingsBuilder = petSettingsBuilder
    self.fileSearchSettingsBuilder = fileSearchSettingsBuilder
    self.workflowSettingsBuilder = workflowSettingsBuilder
    self.gatewaySettingsBuilder = gatewaySettingsBuilder
    self.localLLMSettingsBuilder = localLLMSettingsBuilder
    self.windowLayoutSettingsBuilder = windowLayoutSettingsBuilder
    self.keepAwakeSettingsBuilder = keepAwakeSettingsBuilder
    self.hostsSettingsBuilder = hostsSettingsBuilder
    self.hotKeyRecordingLease = hotKeyRecordingLease
    self.portsModel = portsModel
    self.shortcutSettingsBuilder = shortcutSettingsBuilder
    self.toolbox = toolbox
    _portsDraft = StateObject(
      wrappedValue: portsDraft
        ?? PortsSettingsDraft(store: portsPreferences, confirmationStore: confirmationStore))
    _navigation = StateObject(wrappedValue: navigation ?? SettingsNavigation(pane: initialPane))
  }

  var body: some View {
    SettingsContent(
      login: login, portsPreferences: portsPreferences, catalog: catalog,
      servicesEditor: servicesEditor, smartBreak: smartBreak, clipboard: clipboard,
      confirmationStore: confirmationStore, companionSettingsBuilder: companionSettingsBuilder, petSettingsBuilder: petSettingsBuilder,
      fileSearchSettingsBuilder: fileSearchSettingsBuilder,
      workflowSettingsBuilder: workflowSettingsBuilder,
      gatewaySettingsBuilder: gatewaySettingsBuilder,
      localLLMSettingsBuilder: localLLMSettingsBuilder,
      windowLayoutSettingsBuilder: windowLayoutSettingsBuilder,
      keepAwakeSettingsBuilder: keepAwakeSettingsBuilder,
      hostsSettingsBuilder: hostsSettingsBuilder,
      portsDraft: portsDraft,
      navigation: navigation, portsModel: portsModel,
      shortcutSettingsBuilder: shortcutSettingsBuilder, toolbox: toolbox
    )
    .environment(\.hotKeyRecordingLease, hotKeyRecordingLease)
    .devPilotAppearance()
  }
}

private struct SettingsPortConflicts<Content: View>: View {
  @ObservedObject var catalog: ServiceCatalogModel
  let content: ([UInt16: [String]]) -> Content

  var body: some View {
    var conflicts: [UInt16: Set<String>] = [:]
    for service in catalog.services where service.enabled {
      guard let observation = catalog.observations[service.id],
        observation.status == .portConflict
      else { continue }
      for port in observation.conflictingPorts { conflicts[port, default: []].insert(service.name) }
    }
    return content(conflicts.mapValues { $0.sorted() })
  }
}

private struct SettingsContent: View {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design
  @ObservedObject var login: LoginItemModel
  @ObservedObject var portsPreferences: PortsPreferencesStore
  let catalog: ServiceCatalogModel?
  let servicesEditor: ServicesSettingsEditor?
  let smartBreak: SmartBreakController?
  let clipboard: ClipboardController?
  let confirmationStore: ConfirmationArbiterStore?
  let companionSettingsBuilder: (() -> AnyView)?
  let petSettingsBuilder: (() -> AnyView)?
  let fileSearchSettingsBuilder: (() -> AnyView)?
  let workflowSettingsBuilder: (() -> AnyView)?
  let gatewaySettingsBuilder: (() -> AnyView)?
  let localLLMSettingsBuilder: (() -> AnyView)?
  let windowLayoutSettingsBuilder: (() -> AnyView)?
  let keepAwakeSettingsBuilder: (() -> AnyView)?
  let hostsSettingsBuilder: (() -> AnyView)?
  @ObservedObject var portsDraft: PortsSettingsDraft
  @ObservedObject var navigation: SettingsNavigation
  let portsModel: PortsViewModel?
  let shortcutSettingsBuilder: ((Bool) -> AnyView)?
  let toolbox: BundledToolbox?
  @State private var isWindowVisible = false
  @State private var showsShortcutRecording = false

  private var navGroups: [[SettingsPane]] {
    [
      [.services, .toolbox, .ports, .hosts, .workflow, .gateway, .localLLM],
      [.clipboard, .fileSearch, .smartBreak, .keepAwake, .windowLayout, .pet, .companion],
      [.appearance, .shortcuts, .general],
    ]
  }

  private func hasPane(_ pane: SettingsPane) -> Bool {
    switch pane {
    case .toolbox: toolbox != nil
    case .hosts: hostsSettingsBuilder != nil
    case .companion: companionSettingsBuilder != nil
    case .pet: petSettingsBuilder != nil
    case .keepAwake: keepAwakeSettingsBuilder != nil
    case .windowLayout: windowLayoutSettingsBuilder != nil
    case .fileSearch: fileSearchSettingsBuilder != nil
    case .workflow: workflowSettingsBuilder != nil
    case .gateway: gatewaySettingsBuilder != nil
    case .localLLM: localLLMSettingsBuilder != nil
    case .shortcuts: shortcutSettingsBuilder != nil
    default: true
    }
  }

  @ViewBuilder
  var body: some View {
    if let catalog {
      settingsSurface.modifier(
        ManagedServiceStopPresentation(
          catalog: catalog, owner: navigation.stopOwner, isEnabled: navigation.pane == .services))
    } else {
      settingsSurface
    }
  }

  private var paneOwnsChrome: Bool {
    (navigation.pane == .services && catalog != nil)
      || (navigation.pane == .workflow && workflowSettingsBuilder != nil)
      || (navigation.pane == .hosts && hostsSettingsBuilder != nil)
  }

  private var settingsSurface: some View {
    GeometryReader { geometry in
      let compact = geometry.size.width < 1160 || navigation.pane == .workflow
      HStack(spacing: 0) {
        sidebar(compact: compact)
        Rectangle().fill(palette.separator).frame(width: 1)
        VStack(spacing: 0) {
          if !paneOwnsChrome { toolbar }
          paneContent(compact: compact)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.devPilotSettingsGutter, compact ? 24 : 42)
          if !paneOwnsChrome && !(navigation.pane == .gateway && gatewaySettingsBuilder != nil) {
            footer
          }
        }
      }
      .disabled(showsShortcutRecording)
      .accessibilityHidden(showsShortcutRecording)
    }
    .onPreferenceChange(ShortcutRecordingActivePreference.self) { active in
      showsShortcutRecording = active
    }
    .overlayPreferenceValue(ShortcutRecordingOverlayPreference.self) { $0 }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .disabled(portsDraft.recoveryConfirmation != nil)
    .allowsHitTesting(portsDraft.recoveryConfirmation == nil)
    .accessibilityHidden(portsDraft.recoveryConfirmation != nil)
    .overlay {
      if portsDraft.recoveryConfirmation != nil {
        PortsRecoveryOverlay(draft: portsDraft)
      }
    }
    .background(palette.window)
    .background {
      MenuWindowVisibility { isWindowVisible = $0 }.frame(width: 0, height: 0)
    }
    .onChange(of: navigation.pane) { _, _ in
      portsDraft.cancelRecovery()
      catalog?.cancelStop(owner: navigation.stopOwner)
    }
    .onDisappear {
      portsDraft.cancelRecovery()
      catalog?.cancelStop(owner: navigation.stopOwner)
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in login.refresh()
    }
    .accessibilityIdentifier("devpilot.settings")
  }

  private func sidebar(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        DevPilotGlider().frame(width: compact ? 29 : 38, height: 25)
        if !compact { Text("DevPilot").font(.system(size: 23, weight: .semibold)) }
      }
      .frame(maxWidth: .infinity, minHeight: 66, alignment: compact ? .center : .leading)
      .padding(.horizontal, compact ? 0 : 17)
      .padding(.top, 46)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(navGroups.indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 3) {
              if !compact && index < 2 {
                Text(index == 0 ? DevPilotLanguage.text("开发环境", "Development")
                  : DevPilotLanguage.text("个人工具", "Personal Tools"))
                  .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.muted)
                  .padding(.horizontal, 11)
                  .frame(height: 17)
                  .accessibilityAddTraits(.isHeader)
              }
              ForEach(navGroups[index].filter(hasPane)) { pane in
                sidebarButton(pane, compact: compact)
              }
            }
            .padding(.top, index == 1 ? 38 : index == 2 ? 27 : 0)
          }
        }
        .padding(.horizontal, compact ? 14 : 13)
      }
      .padding(.top, compact ? 13 : 9)
      Spacer(minLength: 0)
    }
    .frame(width: compact ? 69 : 199)
    .background(alignment: .bottom) {
      ZStack(alignment: .bottom) {
        if design.usesTransparency {
          Rectangle().fill(.thinMaterial).overlay(palette.sidebar.opacity(0.94))
        } else {
          palette.sidebar
        }
        if design.usesDecoration {
          sidebarDecoration.frame(height: 102)
        }
      }
      .clipped()
    }
    .accessibilityIdentifier("devpilot.settings.pane")
  }

  private var sidebarDecoration: some View {
    Canvas { context, size in
      for index in 0..<18 {
        let offset = CGFloat(index) * 2.7
        let path = Path { line in
          line.move(to: CGPoint(x: -6, y: 62 + offset))
          line.addCurve(
            to: CGPoint(x: size.width + 12, y: 26 + offset),
            control1: CGPoint(x: size.width * 0.30, y: 4 + offset * 2),
            control2: CGPoint(x: size.width * 0.50, y: 106 - offset))
        }
        context.stroke(path, with: .color(palette.accent.opacity(0.20)), lineWidth: 0.6)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func sidebarButton(_ pane: SettingsPane, compact: Bool) -> some View {
    let selected = navigation.pane == pane
    return Button {
      if pane == .ports { navigation.showsPortsPreferences = false }
      navigation.pane = pane
    } label: {
      if compact && pane == .hosts {
        VStack(spacing: 4) {
          Image(systemName: pane.symbol)
            .font(.system(size: 15, weight: .medium))
            .accessibilityHidden(true)
          Text(DevPilotLanguage.text("映射", "Hosts")).font(DevPilotTypography.badge)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .foregroundStyle(selected ? palette.accent : palette.sub)
        .background(selected ? palette.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
      } else {
        HStack(spacing: 12) {
          Image(systemName: pane.symbol).font(.system(size: 15, weight: .medium)).frame(width: 18)
          if !compact {
            Text(pane.title).font(DevPilotTypography.rowTitle)
              .fontWeight(selected ? .semibold : .regular)
          }
        }
        .padding(.horizontal, compact ? 0 : 12)
        .frame(maxWidth: .infinity, minHeight: 38, alignment: compact ? .center : .leading)
        .foregroundStyle(selected ? palette.accent : palette.sub)
        .background {
          if selected {
            RoundedRectangle(cornerRadius: 9)
              .fill(palette.selection)
              .strokeBorder(palette.primary.opacity(0.55), lineWidth: 1)
          }
        }
        .contentShape(Rectangle())
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(pane.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("devpilot.settings.pane.\(pane)")
    .help(pane.title)
  }

  private var toolbar: some View {
    HStack(spacing: 8) {
      Label(navigation.pane.title, systemImage: navigation.pane.symbol)
        .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.sub)
      Spacer()
      if navigation.pane == .ports, portsModel != nil {
        Button(navigation.showsPortsPreferences ? DevPilotLanguage.text("返回监听列表", "Back to List")
          : DevPilotLanguage.text("端口设置", "Port Settings")) {
          navigation.dismissServiceOccupants()
          navigation.showsPortsPreferences.toggle()
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.settings.togglePortPreferences")
      }
    }
    .padding(.horizontal, 27)
    .frame(height: 55)
    .overlay(alignment: .bottom) { Rectangle().fill(palette.separator).frame(height: 1) }
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Image(systemName: "checkmark.shield").foregroundStyle(palette.muted)
      Text(footerText).lineLimit(1)
      Spacer()
    }
    .font(.system(size: 12)).foregroundStyle(palette.muted)
    .padding(.horizontal, 25)
    .frame(height: 49)
    .overlay(alignment: .top) { Rectangle().fill(palette.separator).frame(height: 1) }
  }

  @ViewBuilder
  private func paneContent(compact: Bool) -> some View {
    switch navigation.pane {
    case .services:
      if let catalog {
        ServicesSettingsView(
          catalog: catalog, editor: servicesEditor, stopOwner: navigation.stopOwner,
          confirmationStore: confirmationStore, portsModel: portsModel,
          onShowPort: portsModel.map { model in
            { @MainActor @Sendable serviceID, port in
              navigation.showServiceOccupants(of: port, serviceID: serviceID, in: model)
            }
          }, presentsStopConfirmation: false)
      } else {
        ContentUnavailableView(
          "服务配置暂不可用", systemImage: "square.stack.3d.up",
          description: Text("请重新打开设置以加载配置。"))
      }
    case .ports where portsModel != nil && !navigation.showsPortsPreferences:
      if let portsModel { managedPorts(portsModel) }
    case .hosts:
      if let hostsSettingsBuilder {
        hostsSettingsBuilder()
      } else {
        ContentUnavailableView(DevPilotLanguage.text("主机映射暂不可用", "Hosts Manager Unavailable"), systemImage: "signpost.right.and.left")
      }
    case .workflow:
      if let workflowSettingsBuilder {
        workflowSettingsBuilder()
      } else {
        ContentUnavailableView("工作流设置暂不可用", systemImage: "flowchart")
      }
    case .shortcuts:
      if let shortcutSettingsBuilder {
        shortcutSettingsBuilder(isWindowVisible)
      } else {
        ContentUnavailableView("快捷键设置暂不可用", systemImage: "keyboard")
      }
    case .pet:
      detailContent
    default:
      ScrollView {
        detailContent
          .frame(maxWidth: 996, alignment: .leading)
          .padding(.horizontal, compact ? 24 : 42)
          .padding(.top, 33)
          .padding(.bottom, 32)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  @ViewBuilder
  private var detailContent: some View {
    switch navigation.pane {
    case .general: generalSettings
    case .ports: PortsSettingsPane(store: portsPreferences, draft: portsDraft)
    case .smartBreak:
      if let smartBreak {
        SmartBreakSettingsView(controller: smartBreak, isVisible: isWindowVisible)
      } else {
        ContentUnavailableView("智能休息暂不可用", systemImage: "leaf")
      }
    case .clipboard:
      if let clipboard {
        ClipboardSettingsView(
          model: clipboard,
          onOpenHistory: navigation.onOpenClipboardHistory,
          onOpenShortcuts: shortcutSettingsBuilder == nil
            ? nil
            : {
              navigation.pane = .shortcuts
            })
      } else {
        ContentUnavailableView("剪贴板设置暂不可用", systemImage: "list.clipboard")
      }
    case .companion:
      companionSettingsBuilder?()
    case .pet:
      if let petSettingsBuilder {
        petSettingsBuilder()
      } else {
        ContentUnavailableView("桌宠设置暂不可用", systemImage: "pawprint")
      }
    case .keepAwake:
      if let keepAwakeSettingsBuilder {
        keepAwakeSettingsBuilder()
      } else {
        ContentUnavailableView("防休眠设置暂不可用", systemImage: "cup.and.saucer")
      }
    case .windowLayout:
      if let windowLayoutSettingsBuilder {
        windowLayoutSettingsBuilder()
      } else {
        ContentUnavailableView("窗口布局设置暂不可用", systemImage: "macwindow.on.rectangle")
      }
    case .fileSearch:
      if let fileSearchSettingsBuilder {
        fileSearchSettingsBuilder()
      } else {
        ContentUnavailableView("文件搜索设置暂不可用", systemImage: "doc.text.magnifyingglass")
      }
    case .gateway:
      if let gatewaySettingsBuilder {
        gatewaySettingsBuilder()
      } else {
        ContentUnavailableView("网关设置暂不可用", systemImage: "sparkles")
      }
    case .localLLM:
      if let localLLMSettingsBuilder {
        localLLMSettingsBuilder()
      } else {
        ContentUnavailableView("本机大模型设置暂不可用", systemImage: "cpu")
      }
    case .appearance:
      DevPilotAppearanceSettings(
        onOpenToolbox: toolbox.map { _ in
          { @MainActor in navigation.pane = .toolbox }
        })
    case .toolbox:
      if let toolbox { BundledToolboxSettings(toolbox: toolbox) }
    case .services, .hosts, .workflow, .shortcuts: EmptyView()
    }
  }

  @ViewBuilder private func managedPorts(_ model: PortsViewModel) -> some View {
    if let catalog {
      SettingsPortConflicts(catalog: catalog) { conflicts in
        managedPorts(model, conflictingServices: conflicts)
      }
    } else {
      managedPorts(model, conflictingServices: [:])
    }
  }

  private func managedPorts(
    _ model: PortsViewModel, conflictingServices: [UInt16: [String]]
  ) -> some View {
    PortsView(
      model: model, confirmationStore: confirmationStore, presentation: .management,
      returnTitle: navigation.isShowingServiceOccupants ? "返回服务" : nil,
      onReturn: navigation.isShowingServiceOccupants
        ? { @MainActor @Sendable in
          navigation.returnToService(in: servicesEditor)
        } : nil,
      conflictingServices: conflictingServices)
  }

  private var generalSettings: some View {
    VStack(alignment: .leading, spacing: 44) {
      DevPilotSettingsTitle(
        title: "通用设置", subtitle: "调整 DevPilot 的启动方式和菜单栏行为。", symbol: "gearshape")
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 26) {
          generalActions.frame(minWidth: 350)
          menuBarPreview.frame(width: 356)
        }
        VStack(alignment: .leading, spacing: 24) {
          generalActions
          menuBarPreview
        }
      }
    }
  }

  private var menuBarPreview: some View {
    DevPilotSettingsSection(title: "菜单栏预览") {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(spacing: 22) {
          ZStack {
            LinearGradient(
              colors: [palette.window, palette.raised], startPoint: .top, endPoint: .bottom)
            if design.usesDecoration {
              sidebarDecoration.frame(height: 110)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            DevPilotGlider().frame(width: 190, height: 125)
          }
          .frame(height: 232)
          .clipShape(RoundedRectangle(cornerRadius: 10))
          VStack(spacing: 12) {
            Text("DevPilot").font(.system(size: 19, weight: .semibold))
            Text("常驻菜单栏，不占用 Dock")
              .font(DevPilotTypography.body).foregroundStyle(palette.sub)
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
              as? String
            {
              Text("版本 \(version)").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 455, alignment: .top)
      }
      .accessibilityElement(children: .combine)
    }
  }

  private var generalActions: some View {
    DevPilotSettingsSection(title: "启动与窗口") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            generalRow("登录时启动", subtitle: loginStatusText, symbol: "power")
            Spacer()
            Toggle("登录时启动 DevPilot", isOn: loginEnabled)
              .toggleStyle(.switch)
              .labelsHidden()
              .tint(palette.primary)
              .disabled(login.isUpdating || login.status == .requiresApproval)
              .accessibilityIdentifier("devpilot.settings.launchAtLogin")
          }
          .frame(minHeight: 90)
          loginFeedback
          generalDivider
          generalLink("管理服务", subtitle: "管理菜单显示、收藏与各服务的自动启动。", symbol: "square.stack.3d.up") {
            navigation.pane = .services
          }
          .accessibilityIdentifier("devpilot.settings.manageServices")
          #if DEV_PILOT_UI_FIXTURES
            .background(SettingsRouteTestAnchor(id: "devpilot.settings.manageServices"))
          #endif
          generalDivider
          generalLink("端口刷新设置", subtitle: "设置监听端口的刷新与显示范围。", symbol: "network") {
            navigation.showsPortsPreferences = true
            navigation.pane = .ports
          }
          if shortcutSettingsBuilder != nil {
            generalDivider
            generalLink("快捷键", subtitle: "设置唤起键并查看操作说明。", symbol: "keyboard") {
              navigation.pane = .shortcuts
            }
          }
          generalDivider
          generalLink("外观", subtitle: "更改皮肤、密度与菜单窗口宽度。", symbol: "paintpalette") {
            navigation.pane = .appearance
          }
        }
      }
    }
  }

  @ViewBuilder
  private var loginFeedback: some View {
    if login.status == .requiresApproval || login.status == .notFound || login.errorMessage != nil
      || login.isUpdating
    {
      VStack(alignment: .leading, spacing: 8) {
        if login.status == .requiresApproval {
          Button("取消登录启动") { Task { await login.setEnabled(false) } }
            .font(DevPilotTypography.rowSubtitle).disabled(login.isUpdating)
            .accessibilityIdentifier("devpilot.settings.cancelPendingLogin")
        }
        if login.isUpdating {
          ProgressView().controlSize(.small).accessibilityLabel("正在更新登录项")
        }
        if let message = login.errorMessage {
          Text(message).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
            .accessibilityIdentifier("devpilot.settings.loginError")
        }
        if login.status == .requiresApproval || login.status == .notFound
          || login.errorMessage != nil
        {
          Button("打开系统登录项设置") { login.openSystemSettings() }
            .font(DevPilotTypography.rowSubtitle)
            .accessibilityIdentifier("devpilot.settings.systemLoginItems")
        }
      }
      .padding(.bottom, 12)
    }
  }

  private var generalDivider: some View {
    DevPilotSettingsDivider()
  }

  private func generalRow(_ title: String, subtitle: String, symbol: String) -> some View {
    HStack(spacing: 14) {
      Image(systemName: symbol)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(palette.accent)
        .frame(width: 26)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(subtitle).font(.system(size: 13)).foregroundStyle(palette.sub)
      }
    }
  }

  private func generalLink(
    _ title: String, subtitle: String, symbol: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack {
        generalRow(title, subtitle: subtitle, symbol: symbol)
        Spacer()
        Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(palette.muted)
      }
      .frame(minHeight: 90)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var footerText: String {
    switch navigation.pane {
    case .general: "登录启动由 macOS 管理。"
    case .services: "服务配置需保存；显示偏好即时保存。自启在下次打开 App 时生效。"
    case .toolbox: "ToolDock 网页资源随应用安装。"
    case .ports: "端口设置保存后立即影响下一次扫描和操作入口。"
    case .hosts: DevPilotLanguage.text("变更先写入草稿，经差异确认与系统管理员授权后原子写入 /etc/hosts。", "Changes stay in drafts until you review the diff and authorize updating /etc/hosts.")
    case .smartBreak: "设置即时保存，仅保存在本机。退出 DevPilot 后停止提醒。"
    case .clipboard: "剪贴板历史保存在当前 Mac。"
    case .companion: "默认关闭，启用后可在本机对话和设置提醒。"
    case .pet: "桌宠偏好保存在本机；关闭后不留窗口、不留定时器。"
    case .keepAwake: "使用公开 IOKit 电源断言（+0 TCC、零轮询、不含合盖防休眠）；退出后同步释放。"
    case .windowLayout: "默认关闭；关闭时零快捷键注册、零辅助功能调用、零后台轮询。"
    case .fileSearch: "仅索引已授权目录的文件名与元数据，退出 DevPilot 后自动清除。"
    case .workflow: "确定性微工具零出网；工作流运行记录仅保留元数据。"
    case .gateway: "网关与有道各自管理凭据。"
    case .localLLM: "模型文件与运行时保存在 ~/Library/Application Support/MacDevPilot/userData/，仅本机回环通信。"
    case .appearance: "外观设置仅影响显示。"
    case .shortcuts: "全局快捷键和面板内按键的作用范围各自独立。"
    }
  }

  private var loginEnabled: Binding<Bool> {
    Binding(
      get: { login.status == .enabled },
      set: { value in Task { await login.setEnabled(value) } })
  }

  private var loginStatusText: String {
    switch login.status {
    case .notRegistered: "当前未开启"
    case .enabled: "已开启，下次登录时启动"
    case .requiresApproval: "等待系统批准，请打开登录项设置"
    case .notFound: "系统未找到可注册的应用，请检查安装位置"
    }
  }
}

/// A draft never silently overwrites a favorite or preference changed elsewhere.
@MainActor
final class PortsSettingsDraft: ObservableObject {
  let store: PortsPreferencesStore
  @Published var values: PortsPreferences
  @Published var favoritePorts: String
  @Published var protectedPorts: String
  @Published private(set) var message: String?
  @Published private(set) var hasConflict = false
  @Published private(set) var recoveryConfirmation: PortsPreferencesResetConfirmation?
  private let confirmationStore: ConfirmationArbiterStore?
  private var baseline: PortsPreferences
  private var baselineRevision: String
  private var subscription: AnyCancellable?

  init(store: PortsPreferencesStore, confirmationStore: ConfirmationArbiterStore? = nil) {
    self.store = store
    self.confirmationStore = confirmationStore
    values = store.values
    baseline = store.values
    baselineRevision = store.revision
    favoritePorts = Self.format(store.values.favorites)
    protectedPorts = Self.format(store.values.protectedPorts)
    subscription = store.objectWillChange.sink { [weak self] in
      Task { @MainActor [weak self] in self?.synchronize() }
    }
  }

  var hasChanges: Bool {
    values != baseline || favoritePorts != Self.format(baseline.favorites)
      || protectedPorts != Self.format(baseline.protectedPorts)
  }

  func reload() {
    store.reload()
    adoptSavedValues()
    message = nil
  }

  private func synchronize() {
    guard store.revision != baselineRevision else { return }
    recoveryConfirmation = nil
    if hasChanges {
      hasConflict = true
      message = "端口设置已在其他位置修改。请重新载入后编辑，避免覆盖收藏或配置。"
    } else {
      adoptSavedValues()
    }
  }

  private func adoptSavedValues() {
    values = store.values
    baseline = store.values
    baselineRevision = store.revision
    favoritePorts = Self.format(values.favorites)
    protectedPorts = Self.format(values.protectedPorts)
    hasConflict = false
  }

  func save() {
    store.reload()
    guard baselineRevision == store.revision else {
      hasConflict = true
      message = "设置已变化，未覆盖原值。请重新载入后再保存。"
      return
    }
    do {
      var updated = values
      updated.favorites = try Self.parsePorts(favoritePorts)
      updated.protectedPorts = try Self.parsePorts(protectedPorts)
      // Force termination remains unavailable regardless of an imported preference.
      updated.allowForceKill = false
      try store.save(updated)
      adoptSavedValues()
      message = "已保存。下次扫描和操作将使用新设置。"
    } catch let error as PortsPreferencesError { message = error.message } catch {
      message = "端口列表无效。请使用 1–65535，以逗号分隔，最多 128 项。"
    }
  }

  func prepareRecovery() {
    guard recoveryConfirmation == nil, confirmationStore.map({ $0.activeProposal == nil }) ?? true
    else { return }
    let confirmation = store.prepareReset()
    if let confirmationStore {
      do {
        _ = try confirmationStore.present(
          owner: "settings", proposal: "恢复端口默认设置", at: Date(), id: confirmation.id)
      } catch {
        store.reload()
        return
      }
    }
    recoveryConfirmation = confirmation
  }
  func cancelRecovery() {
    guard let confirmation = recoveryConfirmation else { return }
    if let confirmationStore, confirmationStore.activeProposal?.id == confirmation.id,
      confirmationStore.activeProposal?.owner == "settings"
    {
      try? confirmationStore.cancel(proposalID: confirmation.id)
    }
    recoveryConfirmation = nil
  }
  func confirmRecovery() {
    guard let confirmation = recoveryConfirmation else { return }
    if let confirmationStore {
      guard confirmationStore.activeProposal?.id == confirmation.id,
        confirmationStore.activeProposal?.owner == "settings",
        (try? confirmationStore.approve(proposalID: confirmation.id, input: .button)) != nil
      else { return }
    }
    recoveryConfirmation = nil
    do {
      try store.resetToDefaults(confirming: confirmation)
      adoptSavedValues()
      message = "已恢复只读默认设置，原值已保留在恢复备份中。"
    } catch let error as PortsPreferencesError { message = error.message } catch {
      message = "恢复失败，原数据已保留。"
    }
  }

  private static func format(_ ports: [UInt16]) -> String {
    ports.map(String.init).joined(separator: ", ")
  }
  static func parsePorts(_ value: String) throws -> [UInt16] {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [] }
    guard trimmed.utf8.count <= 2048 else { throw PortsPreferencesError.invalidSettings }
    let components = trimmed.split(separator: ",", omittingEmptySubsequences: false)
    guard components.count <= 128 else { throw PortsPreferencesError.invalidSettings }
    var ports = Set<UInt16>()
    for component in components {
      let token = component.trimmingCharacters(in: .whitespaces)
      guard !token.isEmpty, token.utf8.allSatisfy({ (48...57).contains($0) }),
        let port = UInt16(token), port > 0, ports.insert(port).inserted
      else { throw PortsPreferencesError.invalidSettings }
    }
    return ports.sorted()
  }
}

private struct PortsSettingsPane: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var store: PortsPreferencesStore
  @ObservedObject var draft: PortsSettingsDraft

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let message = store.errorMessage {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
          .accessibilityIdentifier("devpilot.settings.ports.error")
      }
      controls.disabled(store.requiresRecovery)
      if let message = draft.message {
        Text(message).font(DevPilotTypography.rowSubtitle).foregroundStyle(
          draft.hasConflict ? palette.warning : palette.sub
        )
        .accessibilityIdentifier("devpilot.settings.ports.result")
      }
      HStack {
        Button("重新载入", action: draft.reload)
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.settings.ports.reload")
        Spacer()
        Button("保存端口设置", action: draft.save)
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(store.requiresRecovery || draft.hasConflict || !draft.hasChanges)
          .accessibilityIdentifier("devpilot.settings.savePorts")
      }
      section("恢复设置", symbol: "arrow.counterclockwise") {
        if store.hasRecoveryBackup {
          Text("已保留原始配置备份。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
        Text("恢复将关闭普通进程结束，并保留当前端口配置原值。不会清理进程、服务或日志。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        Button("恢复端口默认设置", action: draft.prepareRecovery)
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.settings.ports.recover")
      }
    }
  }

  private var controls: some View {
    Group {
      section("端口扫描", symbol: "dot.radiowaves.left.and.right") {
        portsToggleRow("开启端口页", isOn: $draft.values.enabled, identifier: "devpilot.settings.ports.enabled")
        portsToggleRow("打开时刷新", isOn: $draft.values.refreshOnOpen, identifier: "devpilot.settings.ports.refreshOnOpen")
        Stepper(
          "可见时每 \(String(draft.values.refreshIntervalSeconds)) 秒刷新",
          value: $draft.values.refreshIntervalSeconds, in: 5...60
        )
        .accessibilityIdentifier("devpilot.settings.ports.refreshInterval")
        Stepper(
          "扫描超时：\(String(draft.values.scanTimeoutSeconds)) 秒",
          value: $draft.values.scanTimeoutSeconds,
          in: 1...10
        )
        .accessibilityIdentifier("devpilot.settings.ports.timeout")
        Text("只扫描当前权限可见的 TCP LISTEN。关闭菜单或切换到服务页后停止定时刷新。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
      section("展示与排序", symbol: "line.3.horizontal.decrease.circle") {
        portsToggleRow("显示系统进程", isOn: $draft.values.showSystemProcesses)
        portsToggleRow("显示 IPv6", isOn: $draft.values.showIPv6)
        portsToggleRow("显示回环地址", isOn: $draft.values.showLoopback)
        portsToggleRow("关联服务优先", isOn: $draft.values.showAssociatedFirst)
        Picker("默认筛选", selection: $draft.values.defaultFilter) {
          Text("全部").tag(PortListFilter.all)
          Text("我的进程").tag(PortListFilter.currentUser)
          Text("关联服务").tag(PortListFilter.associated)
          Text("收藏").tag(PortListFilter.favorites)
        }
        .pickerStyle(.menu)
        .frame(maxWidth: DevPilotMetrics.pickerWidth, alignment: .leading)
        .accessibilityIdentifier("devpilot.settings.ports.defaultFilter")
        TextField("收藏端口，如 3000, 8080", text: $draft.favoritePorts)
          .textFieldStyle(.roundedBorder).accessibilityLabel("收藏端口")
          .accessibilityIdentifier("devpilot.settings.ports.favorites")
        Text("以逗号分隔，最多 128 项。未监听收藏仍显示；收藏不代表服务归属。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
      section("操作权限", symbol: "hand.raised") {
        portsToggleRow(
          "允许逐次确认结束普通进程", isOn: $draft.values.enableTermination,
          identifier: "devpilot.settings.ports.termination")
        TextField("保护端口，如 5432, 6379", text: $draft.protectedPorts)
          .textFieldStyle(.roundedBorder).accessibilityLabel("保护端口")
          .accessibilityIdentifier("devpilot.settings.ports.protectedPorts")
        Text("默认只读。开启后仍需逐个确认；受保护进程、其他用户及身份不明对象不能结束。现有服务卡片启停独立。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        Text("强制结束暂不可用：尚未具备已验证的身份绑定能力。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      }
      section("本地操作记录", symbol: "list.bullet.rectangle") {
        Stepper(
          "保留 \(String(draft.values.auditRetentionDays)) 天",
          value: $draft.values.auditRetentionDays,
          in: 1...30
        )
        .accessibilityIdentifier("devpilot.settings.ports.auditDays")
        Stepper(
          "容量上限：\(String(draft.values.auditMaximumBytes / 1_048_576)) MiB", value: auditMiB,
          in: 1...16
        )
        .accessibilityIdentifier("devpilot.settings.ports.auditCapacity")
        Text("只保留操作、身份摘要和结果；不记录原始命令参数或环境。只清理 DevPilot 自有记录文件。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
    }
  }

  private func portsToggleRow(
    _ title: String, isOn: Binding<Bool>, identifier: String? = nil
  ) -> some View {
    HStack {
      Text(title).font(DevPilotTypography.body)
      Spacer(minLength: DevPilotMetrics.controlTrailingGap)
      let toggle = Toggle(title, isOn: isOn)
        .toggleStyle(.switch)
        .labelsHidden()
        .tint(palette.primary)
      if let identifier {
        toggle.accessibilityIdentifier(identifier)
      } else {
        toggle
      }
    }
  }

  private var auditMiB: Binding<Int> {
    Binding(
      get: { draft.values.auditMaximumBytes / 1_048_576 },
      set: { draft.values.auditMaximumBytes = $0 * 1_048_576 })
  }

  private func section<Content: View>(
    _ title: String, symbol: String, @ViewBuilder content: () -> Content
  ) -> some View {
    DevPilotSettingsCardBox(
      horizontalPadding: DevPilotMetrics.cardFreeformPadding,
      verticalPadding: DevPilotMetrics.cardFreeformPadding
    ) {
      VStack(alignment: .leading, spacing: 10) {
        Label(title, systemImage: symbol).font(DevPilotTypography.sectionTitle)
        content()
      }
    }
  }
}

@MainActor
final class HotKeyRecordingLeaseCoordinator {
  private let onBegin: @MainActor (String) -> UUID
  private let onEnd: @MainActor (UUID) -> Void

  init(
    onBegin: @escaping @MainActor (String) -> UUID,
    onEnd: @escaping @MainActor (UUID) -> Void
  ) {
    self.onBegin = onBegin
    self.onEnd = onEnd
  }

  func begin(owner: String) -> UUID { onBegin(owner) }
  func end(_ token: UUID) { onEnd(token) }
}

private struct HotKeyRecordingLeaseKey: EnvironmentKey {
  static let defaultValue: HotKeyRecordingLeaseCoordinator? = nil
}

extension EnvironmentValues {
  var hotKeyRecordingLease: HotKeyRecordingLeaseCoordinator? {
    get { self[HotKeyRecordingLeaseKey.self] }
    set { self[HotKeyRecordingLeaseKey.self] = newValue }
  }
}

struct ShortcutRecordingOverlayPreference: PreferenceKey {
  static var defaultValue: AnyView? { nil }

  static func reduce(value: inout AnyView?, nextValue: () -> AnyView?) {
    if let next = nextValue() { value = next }
  }
}

struct ShortcutRecordingActivePreference: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

private struct PortsRecoveryOverlay: View {
  @ObservedObject var draft: PortsSettingsDraft

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("恢复端口默认设置？").font(DevPilotTypography.sectionTitle)
      Text("普通进程结束将关闭；当前原值会完整保留在备份中。若无法保存备份，本次恢复不会覆盖数据。")
        .font(DevPilotTypography.rowSubtitle).fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        ConfirmationButton(
          title: "取消", identifier: "devpilot.settings.ports.recover.cancel",
          keyEquivalent: "\u{1b}", focusesOnAppear: true, action: draft.cancelRecovery)
        ConfirmationButton(
          title: "恢复默认设置", identifier: "devpilot.settings.ports.recover.confirm",
          keyEquivalent: "", action: draft.confirmRecovery)
      }
    }
    .padding(20).frame(maxWidth: 440)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      Rectangle().fill(.black.opacity(0.2)).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)).accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    .accessibilityIdentifier("devpilot.settings.ports.recoveryConfirmation")
  }
}
