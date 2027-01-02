import AppKit
import Combine
import DevPilotCore
import SwiftUI

/// Service cards are projections of the configured catalog, keyed by stable service IDs.
struct ServiceMenuView: View {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design
  @ObservedObject var model: ServiceCatalogModel
  let onOpenSettings: @MainActor () -> Void
  let onOpenPortsPreferences: (@MainActor () -> Void)?
  let onOpenToolbox: (@MainActor () -> Void)?
  let hostsQuickSummary: (@MainActor () -> (activeCount: Int, hasPendingDraft: Bool, activeTitles: [String]))?
  let onOpenHosts: (@MainActor () -> Void)?
  let onConfigureService: @MainActor (String) -> Void
  let onOpenClipboard: (@MainActor () -> Void)?
  let onOpenQuickCommand: (@MainActor () -> Void)?
  let ports: PortsViewModel?
  let smartBreak: SmartBreakController?
  @ObservedObject private var confirmationStore: ConfirmationArbiterStore
  private let usesLegacyConfirmation: Bool
  /// Optional compact desktop-pet bar rendered right above the footer.
  /// `nil` keeps the menu exactly as it was before the pet integration.
  let companionQuickBar: (() -> AnyView)?
  let petQuickBar: (() -> AnyView)?
  /// Optional compact window-layout action bar rendered above the pet bar / footer.
  let windowLayoutQuickBar: (() -> AnyView)?
  /// Optional compact Keep Awake pill card rendered above the window-layout bar / footer.
  let keepAwakeQuickCard: (() -> AnyView)?
  @StateObject private var browser: ServiceBrowserController
  @State private var isMenuVisible = false
  @State private var stopOwner = UUID()
  @State private var selectedTab: MenuTab
  @State private var portsConfirmation: PortActionConfirmation?
  @State private var availableSize: CGSize?
  @State private var expandedServiceID: String?
  @State private var portRoute: MenuPortRoute?
  @State private var serviceReturnNotice: String?
  @State private var serviceScrollID: String?
  @State private var showNetworkSnapshot = false
  @State private var networkSnapshot: NetworkProxySnapshot?
  @State private var isLoadingNetwork = false
  @State private var networkCopied = false
  @State private var networkLoadTask: Task<Void, Never>?

  init(
    model: ServiceCatalogModel, onOpenSettings: @escaping @MainActor () -> Void,
    ports: PortsViewModel? = nil, smartBreak: SmartBreakController? = nil,
    onConfigureService: (@MainActor (String) -> Void)? = nil,
    browser: ServiceBrowserController? = nil, onOpenClipboard: (@MainActor () -> Void)? = nil,
    onOpenQuickCommand: (@MainActor () -> Void)? = nil,
    confirmationStore: ConfirmationArbiterStore? = nil, petQuickBar: (() -> AnyView)? = nil,
    companionQuickBar: (() -> AnyView)? = nil,
    windowLayoutQuickBar: (() -> AnyView)? = nil,
    keepAwakeQuickCard: (() -> AnyView)? = nil,
    onOpenPortsPreferences: (@MainActor () -> Void)? = nil, initialTab: MenuTab = .services,
    initialServiceID: String? = nil, initialPortRoute: MenuPortRoute? = nil,
    onOpenToolbox: (@MainActor () -> Void)? = nil,
    hostsQuickSummary: (@MainActor () -> (activeCount: Int, hasPendingDraft: Bool, activeTitles: [String]))? = nil,
    onOpenHosts: (@MainActor () -> Void)? = nil
  ) {
    let resolvedStore = confirmationStore ?? model.confirmationStoreForUI
    self.model = model
    _selectedTab = State(initialValue: initialTab)
    _expandedServiceID = State(initialValue: initialServiceID)
    _portRoute = State(initialValue: initialPortRoute)
    self.onOpenSettings = onOpenSettings
    self.onOpenPortsPreferences = onOpenPortsPreferences
    self.onOpenToolbox = onOpenToolbox
    self.hostsQuickSummary = hostsQuickSummary
    self.onOpenHosts = onOpenHosts
    self.onConfigureService = onConfigureService ?? { _ in onOpenSettings() }
    self.ports = ports
    self.smartBreak = smartBreak
    _confirmationStore = ObservedObject(wrappedValue: resolvedStore ?? ConfirmationArbiterStore())
    usesLegacyConfirmation = resolvedStore == nil
    self.onOpenClipboard = onOpenClipboard
    self.onOpenQuickCommand = onOpenQuickCommand
    self.companionQuickBar = companionQuickBar
    self.petQuickBar = petQuickBar
    self.windowLayoutQuickBar = windowLayoutQuickBar
    self.keepAwakeQuickCard = keepAwakeQuickCard
    _browser = StateObject(wrappedValue: browser ?? ServiceBrowserController())
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        header
        tabs
      }
      .padding(.horizontal, 18)
      .frame(height: design.menu.headerAndTabs, alignment: .top)
      menuContent
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      networkSnapshotStrip
      keepAwakeQuickCardRow
      windowLayoutQuickBarRow
      petQuickBarRow
      companionQuickBar?()
      footer
    }
    .foregroundStyle(palette.text)
    .disabled(hasConfirmation).allowsHitTesting(!hasConfirmation)
    .accessibilityHidden(hasConfirmation)
    .frame(
      width: min(
        design.menu.width, max(240, (availableSize?.width ?? design.menu.width + 20) - 20)),
      height: min(
        design.menu.height, max(280, (availableSize?.height ?? design.menu.height + 24) - 24))
    )
    .overlay {
      if ownsStopConfirmation, let proposal = model.pendingStop {
        ServiceStopConfirmationOverlay(
          name: model.services.first(where: { $0.id == proposal.serviceID })?.name ?? "服务",
          message: proposal.message,
          onCancel: cancelOwnStop,
          onConfirm: { confirmOwnStop(proposalID: proposal.id) })
      } else if let ports, let portsConfirmation, ports.isPresenting(.menu),
        usesLegacyConfirmation
          || (confirmationStore.activeProposal?.id == portsConfirmation.id
            && confirmationStore.activeProposal?.owner == "port")
      {
        PortConfirmationOverlay(
          confirmation: portsConfirmation,
          onCancel: ports.cancel, onConfirm: ports.confirm)
      }
    }
    .background {
      if design.usesTransparency {
        Rectangle().fill(.regularMaterial)
        palette.window.opacity(0.96)
      } else {
        palette.window
      }
      if design.usesDecoration {
        LinearGradient(
          colors: [palette.primary.opacity(palette.isLight ? 0.12 : 0.13), .clear],
          startPoint: .topLeading, endPoint: .center)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 20))
    .overlay {
      RoundedRectangle(cornerRadius: 20).strokeBorder(palette.separator)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("devpilot.menu")
    .background {
      MenuWindowVisibility(onScreenChange: { availableSize = $0 }) { isMenuVisible = $0 }
        .frame(width: 0, height: 0)
    }
    .task(id: "\(isMenuVisible)-\(selectedTab)-\(model.revision)") {
      guard isMenuVisible, selectedTab == .services else { return }
      await model.pollWhileVisible()
    }
    .onReceive(
      ports?.$pendingConfirmation.eraseToAnyPublisher()
        ?? Just<PortActionConfirmation?>(nil).eraseToAnyPublisher()
    ) {
      portsConfirmation = $0
    }
    .onChange(of: isMenuVisible) { _, visible in
      if !visible {
        if portRoute != nil { returnToService() }
        model.cancelStop(owner: stopOwner)
        serviceReturnNotice = nil
        cancelNetworkSnapshotLoad()
      }
      updatePortVisibility()
    }
    .onChange(of: selectedTab) { _, tab in
      if tab == .smartBreak { portRoute = nil }
      updatePortVisibility()
      if tab != .services { model.cancelStop(owner: stopOwner) }
    }
    .onDisappear {
      ports?.setPresentationVisible(false, for: .menu)
      model.cancelStop(owner: stopOwner)
      cancelNetworkSnapshotLoad()
    }
  }

  @ViewBuilder private var menuContent: some View {
    switch selectedTab {
    case .services:
      servicesContent
    case .ports:
      if let ports {
        let conflictingPorts = Set(
          model.visibleServices.compactMap { service -> [UInt16]? in
            guard service.enabled,
              let observation = model.observations[service.id],
              observation.status == .portConflict
            else { return nil }
            return observation.conflictingPorts
          }.flatMap { $0 })
        PortsView(
          model: ports, presentsConfirmation: false, confirmationStore: confirmationStore,
          presentation: .menu, onOpenPreferences: onOpenPortsPreferences,
          returnTitle: portRoute.map { "返回 \($0.serviceName)" },
          onReturn: portRoute == nil ? nil : returnToService,
          conflictingPorts: conflictingPorts)
      } else {
        Text("端口扫描不可用").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub).padding(18)
      }
    case .smartBreak:
      if let smartBreak {
        ScrollView {
          SmartBreakMenuView(controller: smartBreak, isVisible: isMenuVisible)
        }
        .scrollBounceBehavior(.basedOnSize)
      }
    }
  }

  private func updatePortVisibility() {
    ports?.setPresentationVisible(isMenuVisible && selectedTab == .ports, for: .menu)
  }

  private func showOccupants(_ port: UInt16, service: ServiceDefinition) {
    guard let ports else { return }
    serviceReturnNotice = nil
    expandedServiceID = service.id
    portRoute = MenuPortRoute(serviceID: service.id, serviceName: service.name)
    selectedTab = .ports
    updatePortVisibility()
    ports.showOccupants(of: port)
  }

  private func returnToService() {
    guard let route = portRoute else { return }
    if ports?.isPresenting(.menu) == true { ports?.clearOccupants() }
    portRoute = nil
    selectedTab = .services
    if model.visibleServices.contains(where: { $0.id == route.serviceID }) {
      expandedServiceID = route.serviceID
    } else {
      expandedServiceID = nil
      serviceReturnNotice =
        model.services.contains(where: { $0.id == route.serviceID })
        ? "原服务已隐藏，已返回服务列表。" : "原服务已删除，已返回服务列表。"
    }
  }

  private var ownsStopConfirmation: Bool {
    guard let proposal = model.pendingStop,
      model.stopConfirmationOwner == stopOwner || model.stopConfirmationOwner == nil
    else { return false }
    if usesLegacyConfirmation { return true }
    return confirmationStore.activeProposal?.id == proposal.id
      && confirmationStore.activeProposal?.owner == "service"
  }

  private func cancelOwnStop() {
    if model.stopConfirmationOwner == stopOwner {
      model.cancelStop(owner: stopOwner)
    } else if model.stopConfirmationOwner == nil {
      model.cancelStop()
    }
  }

  private func confirmOwnStop(proposalID: UUID) {
    if model.stopConfirmationOwner == stopOwner {
      model.confirmStop(owner: stopOwner, proposalID: proposalID)
    } else if model.stopConfirmationOwner == nil, model.pendingStop?.id == proposalID {
      model.confirmStop()
    }
  }

  private var hasConfirmation: Bool {
    confirmationStore.activeProposal != nil
      || (usesLegacyConfirmation && (model.pendingStop != nil || ports?.pendingConfirmation != nil))
  }

  private var header: some View {
    HStack(spacing: 8) {
      DevPilotGlider().frame(width: 33, height: 24)
      Text("DevPilot").font(.system(size: 20, weight: .semibold))
      Spacer(minLength: 0)
      if let onOpenQuickCommand {
        iconButton("magnifyingglass", title: "命令面板", action: onOpenQuickCommand)
          .help("命令面板（文件搜索 / 编码 / 密码 / 翻译 / @bot）")
          .accessibilityIdentifier("devpilot.openQuickCommand")
      }
      if let onOpenClipboard {
        iconButton("list.clipboard", title: "剪贴板历史", action: onOpenClipboard)
          .accessibilityIdentifier("devpilot.openClipboard")
      }
      iconButton("gearshape", title: "设置", action: onOpenSettings)
        .accessibilityIdentifier("devpilot.openSettings")
        .keyboardShortcut(",", modifiers: .command)
    }
    .frame(height: design.menu.headerAndTabs - design.menu.tabHeight)
  }

  private var tabs: some View {
    HStack(spacing: 2) {
      tab(.services, title: "服务", icon: "square.3.layers.3d")
      tab(.ports, title: "端口", icon: "network")
      if smartBreak != nil { tab(.smartBreak, title: "智能休息", icon: "leaf") }
    }
    .padding(3)
    .frame(height: design.menu.tabHeight)
    .background(
      palette.text.opacity(palette.isLight ? 0.068 : 0.055),
      in: RoundedRectangle(cornerRadius: 10)
    )
    .overlay {
      RoundedRectangle(cornerRadius: 10).strokeBorder(palette.separator).allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("页面")
    .accessibilityIdentifier("devpilot.menu.tabs")
  }

  private func tab(_ tab: MenuTab, title: String, icon: String) -> some View {
    Button {
      if tab == .services, portRoute != nil { returnToService() } else { selectedTab = tab }
    } label: {
      Label {
        Text(title)
      } icon: {
        if tab == .ports {
          PortNetworkGlyph().frame(width: 15, height: 15)
        } else {
          Image(systemName: icon)
        }
      }
      .font(.system(size: 13.5, weight: selectedTab == tab ? .semibold : .regular))
      .foregroundStyle(selectedTab == tab ? .white : palette.sub)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        if selectedTab == tab {
          ZStack {
            RoundedRectangle(cornerRadius: 8).fill(palette.primary)
            RoundedRectangle(cornerRadius: 8).fill(
              LinearGradient(
                colors: [.white.opacity(0.06), .clear], startPoint: .top, endPoint: .bottom))
          }
          .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.18), lineWidth: 1)
          }
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selectedTab == tab ? [.isSelected] : [])
  }

  private func iconButton(_ icon: String, title: String, action: @escaping @MainActor () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: 16, weight: .medium))
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .foregroundStyle(palette.sub)
    .help(title)
    .accessibilityLabel(title)
  }

  private var servicesContent: some View {
    let services = model.visibleServices
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text("本机服务").font(.system(size: 15, weight: .semibold))
        Text(services.count, format: .number)
          .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.sub)
          .padding(.horizontal, 7).padding(.vertical, 3)
          .background(palette.raised.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
        Spacer(minLength: 2)
        Text("展开时每 \(model.configuration?.settings.refreshSeconds ?? 10) 秒刷新")
          .font(.system(size: 12)).foregroundStyle(palette.muted).lineLimit(1)
        iconButton("arrow.clockwise", title: "刷新服务状态") {
          for service in services where service.enabled { model.refresh(serviceID: service.id) }
        }
        .disabled(model.isReadOnly || !services.contains(where: \.enabled))
      }
      .padding(.horizontal, 20)
      .frame(height: design.menu.width == 400 ? 48 : 52)
      if let serviceReturnNotice {
        Label(serviceReturnNotice, systemImage: "info.circle")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          .padding(.horizontal, 20).padding(.bottom, 8)
          .accessibilityIdentifier("devpilot.menu.serviceReturnNotice")
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if let message = model.errorMessage {
            Label(message, systemImage: "exclamationmark.triangle")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning).padding(12)
          }
          if services.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
              Text(model.isLoading ? "正在读取服务配置…" : "暂未显示服务").font(DevPilotTypography.sectionTitle)
              Text("在服务设置中添加应用或选择要显示的服务。")
                .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
              Button("配置服务", action: onOpenSettings)
                .accessibilityIdentifier("devpilot.empty.openSettings")
            }.padding(12)
          } else {
            ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
              let isBordered = isServiceCardBordered(service)
              let nextBordered =
                index + 1 < services.count ? isServiceCardBordered(services[index + 1]) : false
              serviceCard(service)
              if index + 1 < services.count {
                if isBordered || nextBordered {
                  Color.clear.frame(height: 1)
                } else {
                  DevPilotSettingsDivider().padding(.leading, design.menu.serviceIcon + 18).padding(.trailing, 10)
                }
              }
            }
          }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 13)
      }
      .scrollPosition(id: $serviceScrollID)
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  private func isServiceCardBordered(_ service: ServiceDefinition) -> Bool {
    expandedServiceID == service.id || model.observations[service.id]?.status == .portConflict
  }

  private func serviceCard(_ service: ServiceDefinition) -> some View {
    let observation = model.observations[service.id]
    let busy = model.busyServiceIDs.contains(service.id)
    let trusted = model.trustedServiceIDs.contains(service.id)
    let descriptor = ServiceEditorDescriptor.forService(service)
    let access = ServiceAccessInfo(service: service)
    let expanded = expandedServiceID == service.id
    let conflict = observation?.status == .portConflict
    let bordered = expanded || conflict
    let statusColor = service.enabled ? palette.serviceStatus(observation?.status) : palette.muted
    let selectionColor = conflict ? palette.warning : palette.accent
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Button {
          toggleDetails(service)
        } label: {
          HStack(spacing: design.menu.width == 400 ? 10 : 12) {
            ServiceIcon(
              symbol: descriptor.symbolName,
              tint: palette.serviceIconTint(service.config.kind, id: service.id),
              size: design.menu.serviceIcon, filled: true, bordered: true)
            VStack(alignment: .leading, spacing: design.menu.width == 400 ? 4 : 5) {
              Text(service.name)
                .font(.system(size: design.menu.width == 400 ? 13 : 14.5, weight: .semibold))
                .foregroundStyle(palette.text).lineLimit(1)
              HStack(spacing: 5) {
                if conflict {
                  Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                } else {
                  StatusDot(color: statusColor)
                }
                Text(service.enabled ? (busy ? "操作中" : observation?.statusTitle ?? "等待检查") : "已禁用")
                  .accessibilityIdentifier("devpilot.service.\(service.id).status")
                if let first = access.configuredPorts.first {
                  Text(
                    "· \(String(first))\(access.configuredPorts.count > 1 ? " +\(access.configuredPorts.count - 1)" : "")"
                  )
                  .foregroundStyle(palette.muted).monospacedDigit()
                } else if observation?.status == .unknown,
                  let detail = observation?.detailMessage, !detail.isEmpty
                {
                  Text("· \(detail)").foregroundStyle(palette.muted)
                } else {
                  Text("· \(descriptor.title)").foregroundStyle(palette.muted)
                }
              }
              .font(.system(size: 12)).foregroundStyle(statusColor).lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          .frame(
            maxWidth: .infinity,
            minHeight: bordered ? design.menu.serviceRow - 2 : design.menu.serviceRow - 1,
            alignment: .leading
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(expanded ? [.isSelected] : [])
        serviceActions(
          service, access: access, observation: observation, busy: busy, trusted: trusted)
        Button {
          toggleDetails(service)
        } label: {
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.sub)
            .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起详情" : "展开详情")
        .help(expanded ? "收起详情" : "展开详情")
        .accessibilityIdentifier("devpilot.service.\(service.id).details")
      }
      .padding(.leading, 10).padding(.trailing, 4)
      if expanded {
        serviceDetails(
          service, descriptor: descriptor, access: access, observation: observation,
          busy: busy, trusted: trusted)
      } else if let message = browser.messages[service.id] {
        browserFeedback(message, for: service)
          .padding(.horizontal, 12).padding(.bottom, 8)
      }
    }
    .background(
      selectionColor.opacity(bordered ? 0.075 : 0),
      in: RoundedRectangle(cornerRadius: 12)
    )
    .overlay {
      if bordered {
        RoundedRectangle(cornerRadius: 12).strokeBorder(selectionColor.opacity(0.24))
          .allowsHitTesting(false)
      }
    }
    .padding(.vertical, bordered ? 0.5 : 0)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.service.\(service.id)")
  }

  private func toggleDetails(_ service: ServiceDefinition) {
    expandedServiceID = expandedServiceID == service.id ? nil : service.id
  }

  @ViewBuilder
  private func serviceActions(
    _ service: ServiceDefinition, access: ServiceAccessInfo,
    observation: CatalogServiceObservation?,
    busy: Bool, trusted: Bool
  ) -> some View {
    if let url = access.browserURL {
      ServiceChromeButton(
        serviceName: service.name, url: url,
        identifier: "devpilot.service.\(service.id).openChrome",
        isEnabled: browser.canOpen(
          serviceID: service.id, url: url, revision: model.revision, catalog: model),
        iconOnly: service.enabled
      ) { [revision = model.revision] in
        browser.open(serviceID: service.id, url: url, revision: revision, catalog: model)
      }
      .fixedSize()
    }
    if busy {
      ProgressView().controlSize(.small)
    } else if let port = observation?.conflictingPorts.first, observation?.status == .portConflict,
      ports != nil
    {
      Button {
        showOccupants(port, service: service)
      } label: {
        Text("查看端口").font(.system(size: 12, weight: .medium))
          .foregroundStyle(palette.warning)
          .frame(minWidth: 85, minHeight: 30)
          .background(palette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
          .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(palette.warning.opacity(0.28))
          }
          .contentShape(RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
    } else if observation?.canStop == true {
      Button("停止") { model.prepareStop(serviceID: service.id, owner: stopOwner) }
        .buttonStyle(MenuRowButtonStyle(minWidth: 60)).disabled(
          model.isReadOnly || !service.enabled
        )
        .accessibilityIdentifier("devpilot.service.\(service.id).stop")
    } else if !trusted && service.enabled {
      if observation == nil || observation?.status == .unknown {
        Button {
          model.refresh(serviceID: service.id)
        } label: {
          Label("刷新", systemImage: "arrow.clockwise")
        }
        .buttonStyle(MenuRowButtonStyle(minWidth: 76)).disabled(model.isReadOnly)
        .accessibilityLabel("刷新 \(service.name)")
      } else {
        configureStartButton(service)
      }
    } else if service.enabled || access.browserURL == nil {
      Button("启动") { model.start(serviceID: service.id) }
        .buttonStyle(MenuRowButtonStyle(prominent: true, minWidth: 60))
        .disabled(model.isReadOnly || !service.enabled || observation?.canStart != true)
        .accessibilityIdentifier("devpilot.service.\(service.id).start")
    }
  }

  private func configureStartButton(_ service: ServiceDefinition, compact: Bool = false)
    -> some View
  {
    Button("启动…") { onConfigureService(service.id) }
      .buttonStyle(MenuRowButtonStyle(height: compact ? 26 : 30, minWidth: compact ? 56 : 60))
      .disabled(model.isReadOnly)
      .help("先检查并信任此服务的配置，再启动。")
      .accessibilityLabel("配置并启动 \(service.name)")
      .accessibilityIdentifier("devpilot.service.\(service.id).configureStart")
  }

  private func serviceDetails(
    _ service: ServiceDefinition, descriptor: ServiceEditorDescriptor, access: ServiceAccessInfo,
    observation: CatalogServiceObservation?, busy: Bool, trusted: Bool
  ) -> some View {
    let statusMessage: String? = {
      guard let message = observation?.detailMessage, !message.isEmpty,
        message != model.operationMessages[service.id]
      else { return nil }
      return message
    }()
    return VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsDivider()
      HStack(spacing: 6) {
        Text(descriptor.title)
        if !access.configuredPorts.isEmpty {
          Text("·").foregroundStyle(palette.muted)
          Text("端口 \(access.configuredPorts.map(String.init).joined(separator: " · "))")
            .monospacedDigit()
            .accessibilityIdentifier("devpilot.service.\(service.id).ports")
        }
        if model.preference(for: service.id).autoStart {
          Image(systemName: "power.circle").help("应用下次启动时自动启动此服务")
            .accessibilityLabel("随 DevPilot 自动启动")
        }
        Spacer(minLength: 4)
        CheckedTime(date: observation?.checkedAt, fontSize: 12)
      }
      .padding(.top, 14)
      HStack(spacing: 8) {
        if let url = access.browserURL {
          Text(url.absoluteString)
            .font(.system(size: 13, design: .monospaced)).foregroundStyle(palette.sub)
            .textSelection(.enabled)
            .lineLimit(1).truncationMode(.middle).help(url.absoluteString)
            .accessibilityIdentifier("devpilot.service.\(service.id).webAddress")
        }
        Spacer(minLength: 4)
        if !trusted && service.enabled {
          configureStartButton(service, compact: true)
        } else {
          Button("查看配置") { onConfigureService(service.id) }
            .buttonStyle(.borderless)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.muted)
            .help("在服务设置中查看 \(service.name) 的配置")
        }
      }
      .padding(.top, 13)
      if let message = browser.messages[service.id] {
        browserFeedback(message, for: service).padding(.top, 8)
      }
      if let message = model.operationMessages[service.id], !message.isEmpty {
        Text("上次操作：\(message)").fixedSize(horizontal: false, vertical: true).padding(.top, 8)
      }
      if observation?.status == .portConflict, let ports = observation?.conflictingPorts,
        ports.count > 1, self.ports != nil
      {
        HStack(spacing: 8) {
          ForEach(ports, id: \.self) { port in
            Button("查看端口 \(String(port))") { showOccupants(port, service: service) }
              .buttonStyle(.borderless).foregroundStyle(palette.warning)
          }
        }
        .padding(.top, 6)
      }
      HStack(alignment: .center, spacing: 8) {
        if let statusMessage {
          Text(statusMessage).foregroundStyle(palette.serviceStatus(observation?.status))
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button("重新检查") { model.refresh(serviceID: service.id) }
          .buttonStyle(MenuRowButtonStyle(height: 28, minWidth: 86))
          .disabled(busy || model.isReadOnly || !service.enabled)
          .accessibilityLabel("刷新 \(service.name)")
      }
      .padding(.top, 29)
    }
    .font(.system(size: 12)).foregroundStyle(palette.sub)
    .padding(.horizontal, 14).padding(.bottom, 11)
  }

  private func browserFeedback(_ message: String, for service: ServiceDefinition) -> some View {
    Text(message).font(.system(size: 12)).foregroundStyle(palette.sub)
      .accessibilityIdentifier("devpilot.service.\(service.id).browserMessage")
      .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private var networkSnapshotStrip: some View {
    VStack(spacing: 0) {
      DevPilotSettingsDivider()
      Button {
        toggleNetworkSnapshot()
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "network")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(palette.sub)
            .frame(width: 16)
            .accessibilityHidden(true)
          Text("网络与代理")
            .font(DevPilotTypography.rowSubtitle.weight(.medium))
            .foregroundStyle(palette.text)
          Spacer(minLength: 8)
          if isLoadingNetwork && !showNetworkSnapshot {
            ProgressView().controlSize(.mini)
          }
          Image(systemName: showNetworkSnapshot ? "chevron.down" : "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.sub)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("网络与代理快照")
      .accessibilityValue(showNetworkSnapshot ? "已展开" : "已折叠")
      .accessibilityIdentifier("devpilot.menu.networkSnapshotToggle")

      if showNetworkSnapshot {
        networkSnapshotCard
          .padding(.horizontal, 18)
          .padding(.bottom, 10)
      }

      if hostsQuickSummary != nil || onOpenHosts != nil {
        hostsQuickSummaryRow
          .padding(.horizontal, 18)
          .padding(.bottom, 8)
      }
    }
  }

  private var networkSnapshotCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      if isLoadingNetwork && networkSnapshot == nil {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("正在读取网络与代理快照…")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else if let snapshot = networkSnapshot {
        HStack(spacing: 8) {
          Text("IPv4")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
          Text(verbatim: snapshot.primaryIPv4 ?? "无 IPv4")
            .font(DevPilotTypography.mono)
            .foregroundStyle(palette.text)
            .textSelection(.enabled)
            .lineLimit(1)
            .accessibilityIdentifier("devpilot.menu.networkPrimaryIP")
          if snapshot.hasVPNTunnel {
            networkSnapshotBadge(
              text: "VPN",
              systemImage: "lock.shield",
              color: palette.accent
            )
          }
          Spacer(minLength: 4)
          if isLoadingNetwork {
            ProgressView().controlSize(.mini)
          }
        }

        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Text(verbatim: sanitizedProxySummary(snapshot.proxy))
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.sub)
              .lineLimit(2)
              .truncationMode(.middle)
              .help(snapshot.redactedSummary)
            Spacer(minLength: 0)
          }
          if snapshot.proxy.hasEnvSystemMismatch || snapshot.proxy.redactedCredentialsCount > 0 {
            HStack(spacing: 6) {
              if snapshot.proxy.hasEnvSystemMismatch {
                networkSnapshotBadge(
                  text: "代理配置不一致",
                  systemImage: "exclamationmark.triangle.fill",
                  color: palette.warning
                )
              }
              if snapshot.proxy.redactedCredentialsCount > 0 {
                networkSnapshotBadge(
                  text: "已脱敏 \(snapshot.proxy.redactedCredentialsCount)",
                  systemImage: "eye.slash",
                  color: palette.sub
                )
              }
            }
          }
        }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            hostsSummaryLabel(snapshot.hosts)
            Spacer(minLength: 8)
            networkActionButtons(primaryIPv4: snapshot.primaryIPv4)
          }
          VStack(alignment: .leading, spacing: 6) {
            hostsSummaryLabel(snapshot.hosts)
            HStack(spacing: 8) {
              Spacer(minLength: 0)
              networkActionButtons(primaryIPv4: snapshot.primaryIPv4)
            }
          }
        }
      }

    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.menu.networkSnapshotCard")
  }

  private func hostsSummaryLabel(_ hosts: HostsFileSnapshot) -> some View {
    let text: String
    if hosts.errorDescription != nil {
      text = DevPilotLanguage.text("/etc/hosts 读取受限", "/etc/hosts could not be read")
    } else {
      let truncated = hosts.wasTruncated ? DevPilotLanguage.text("（已截断）", " (truncated)") : ""
      let dup =
        hosts.duplicateHostnames.isEmpty
        ? ""
        : DevPilotLanguage.text(
          " · 重复 \(hosts.duplicateHostnames.count)",
          " · \(hosts.duplicateHostnames.count) duplicates")
      text = DevPilotLanguage.text(
        "/etc/hosts 自定义 \(hosts.customEntryCount) 条\(truncated)\(dup)",
        "/etc/hosts: \(hosts.customEntryCount) custom records\(truncated)\(dup)")
    }
    return Text(verbatim: text)
      .font(DevPilotTypography.monoSmall)
      .foregroundStyle(palette.sub)
      .lineLimit(1)
  }

  @ViewBuilder private var hostsQuickSummaryRow: some View {
    let summary = hostsQuickSummary?()
    let activeCount = summary?.activeCount ?? 0
    let hasPendingDraft = summary?.hasPendingDraft ?? false
    let activeTitles = summary?.activeTitles ?? []
    let titlesPreview = activeTitles.prefix(2).joined(separator: DevPilotLanguage.text("、", ", "))
    let countText =
      activeCount > 0
      ? DevPilotLanguage.text("方案 \(activeCount) 个启用", "\(activeCount) profiles enabled")
      : DevPilotLanguage.text("无启用方案", "No enabled profiles")
    let detailText: String = {
      guard activeCount > 0, !titlesPreview.isEmpty else { return countText }
      let suffix = activeTitles.count > 2 ? DevPilotLanguage.text(" 等", " and more") : ""
      return "\(countText) · \(titlesPreview)\(suffix)"
    }()

    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        hostsQuickSummaryLabel(detailText: detailText, hasPendingDraft: hasPendingDraft)
        Spacer(minLength: 8)
        if let onOpenHosts {
          Button(DevPilotLanguage.text("主机映射…", "Hosts Manager…"), action: onOpenHosts)
            .buttonStyle(DevPilotButtonStyle(prominent: false))
            .accessibilityIdentifier("devpilot.menu.openHosts")
        }
      }
      VStack(alignment: .leading, spacing: 6) {
        hostsQuickSummaryLabel(detailText: detailText, hasPendingDraft: hasPendingDraft)
        if let onOpenHosts {
          HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button(DevPilotLanguage.text("主机映射…", "Hosts Manager…"), action: onOpenHosts)
              .buttonStyle(DevPilotButtonStyle(prominent: false))
              .accessibilityIdentifier("devpilot.menu.openHosts")
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.menu.hostsSummaryRow")
  }

  private func hostsQuickSummaryLabel(detailText: String, hasPendingDraft: Bool) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "signpost.right.and.left")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.sub)
        .accessibilityHidden(true)
      Text(verbatim: detailText)
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(palette.sub)
        .lineLimit(1)
        .truncationMode(.tail)
      if hasPendingDraft {
        networkSnapshotBadge(
          text: DevPilotLanguage.text("待应用", "Pending"),
          systemImage: "pencil.circle",
          color: palette.warning
        )
      }
    }
  }

  private func networkActionButtons(primaryIPv4: String?) -> some View {
    HStack(spacing: 6) {
      Button {
        refreshNetworkSnapshot()
      } label: {
        Label("刷新", systemImage: "arrow.clockwise")
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
      .disabled(isLoadingNetwork)
      .accessibilityIdentifier("devpilot.menu.networkSnapshotRefresh")

      Button {
        copyLocalIP()
      } label: {
        Label(
          networkCopied ? "已复制" : "复制 IP",
          systemImage: networkCopied ? "checkmark" : "doc.on.doc"
        )
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
      .disabled(primaryIPv4 == nil)
      .accessibilityIdentifier("devpilot.menu.copyLocalIP")
    }
  }

  private func networkSnapshotBadge(text: String, systemImage: String, color: Color) -> some View {
    HStack(spacing: 4) {
      Image(systemName: systemImage)
        .foregroundStyle(color)
        .accessibilityHidden(true)
      Text(verbatim: text)
        .foregroundStyle(palette.text)
    }
    .font(DevPilotTypography.badge)
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 6))
    .overlay {
      RoundedRectangle(cornerRadius: 6)
        .strokeBorder(color.opacity(0.85), lineWidth: 1)
        .allowsHitTesting(false)
    }
    .lineLimit(1)
  }

  private func sanitizedProxySummary(_ proxy: ProxyConfigurationSnapshot) -> String {
    var parts: [String] = []
    if let http = proxy.httpProxy { parts.append("HTTP \(http)") }
    if let https = proxy.httpsProxy, https != proxy.httpProxy { parts.append("HTTPS \(https)") }
    if let socks = proxy.socksProxy { parts.append("SOCKS \(socks)") }
    if let pac = proxy.pacURL { parts.append("PAC \(pac)") }
    if let envHTTP = proxy.envHTTPProxy { parts.append("env HTTP \(envHTTP)") }
    if let envHTTPS = proxy.envHTTPSProxy, envHTTPS != proxy.envHTTPProxy {
      parts.append("env HTTPS \(envHTTPS)")
    }
    if let envAll = proxy.envAllProxy { parts.append("env ALL \(envAll)") }
    if parts.isEmpty { return "未检测到系统或环境代理" }
    return parts.joined(separator: " · ")
  }

  private func toggleNetworkSnapshot() {
    showNetworkSnapshot.toggle()
    if showNetworkSnapshot {
      refreshNetworkSnapshot()
    } else {
      cancelNetworkSnapshotLoad()
    }
  }

  private func refreshNetworkSnapshot() {
    networkLoadTask?.cancel()
    isLoadingNetwork = true
    networkCopied = false
    networkLoadTask = Task { @MainActor in
      let snapshot = await Task.detached(priority: .userInitiated) {
        NetworkProxyInspector.capture()
      }.value
      guard !Task.isCancelled else { return }
      networkSnapshot = snapshot
      isLoadingNetwork = false
      networkLoadTask = nil
    }
  }

  private func cancelNetworkSnapshotLoad() {
    networkLoadTask?.cancel()
    networkLoadTask = nil
    isLoadingNetwork = false
    networkCopied = false
  }

  private func copyLocalIP() {
    guard let ip = networkSnapshot?.primaryIPv4 else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(ip, forType: .string)
    networkCopied = true
  }

  @ViewBuilder private var keepAwakeQuickCardRow: some View {
    if let keepAwakeQuickCard {
      DevPilotSettingsDivider()
      keepAwakeQuickCard().padding(.horizontal, 18).padding(.vertical, 6)
    }
  }

  @ViewBuilder private var windowLayoutQuickBarRow: some View {
    if let windowLayoutQuickBar {
      DevPilotSettingsDivider()
      windowLayoutQuickBar().padding(.horizontal, 18).padding(.vertical, 6)
    }
  }

  @ViewBuilder private var petQuickBarRow: some View {
    if let petQuickBar {
      DevPilotSettingsDivider()
      petQuickBar().padding(.horizontal, 18).padding(.vertical, 4)
    }
  }

  private var footer: some View {
    VStack(spacing: 0) {
      DevPilotSettingsDivider()
      HStack(spacing: 8) {
        if selectedTab == .smartBreak {
          Text("暂停不会累积待执行的提醒").font(.system(size: 11)).foregroundStyle(palette.muted)
        } else if let issue = model.visibleServices.first(where: {
          let status = model.observations[$0.id]?.status
          return $0.enabled && palette.isServiceIssue(status)
        }) {
          Button {
            if portRoute != nil { returnToService() }
            selectedTab = .services
            expandedServiceID = issue.id
            serviceScrollID = issue.id
          } label: {
            HStack(spacing: 4) {
              Label("有服务异常", systemImage: "exclamationmark.triangle")
              Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .opacity(0.75)
            }
            .font(.system(size: 12.5, weight: .semibold))
          }
          .buttonStyle(.borderless).foregroundStyle(palette.warning)
        }
        Spacer(minLength: 0)
        if let onOpenToolbox {
          iconButton("wrench.and.screwdriver", title: "内置工具箱", action: onOpenToolbox)
            .accessibilityIdentifier("devpilot.footer.openToolbox")
        }
        iconButton("gearshape", title: "设置", action: onOpenSettings)
          .accessibilityIdentifier("devpilot.footer.openSettings")
        Rectangle().fill(palette.separator).frame(width: 1, height: 20)
        iconButton("power", title: "退出 DevPilot") { NSApplication.shared.terminate(nil) }
          .accessibilityIdentifier("devpilot.quit").keyboardShortcut("q")
      }
      .padding(.horizontal, 18)
      .frame(maxHeight: .infinity)
    }
    .frame(height: design.menu.footer)
    .background(palette.panel.opacity(0.65))
  }
}

extension DevPilotPalette {
  func serviceStatus(_ status: ServiceStatus?) -> Color {
    if status == .running { return success }
    if isServiceIssue(status) { return warning }
    if status == .starting || status == .stopping || status == .reconciling { return accent }
    return muted
  }

  func isServiceIssue(_ status: ServiceStatus?) -> Bool {
    switch status {
    case .portConflict, .unhealthy, .notInstalled, .broken, .failed: true
    default: false
    }
  }

  func serviceIconTint(_ kind: ServiceKind, id: String) -> Color {
    if kind == .colima { return Color(red: 0.22, green: 0.49, blue: 0.95) }
    let colors: [Color] = [
      Color(red: 0.32, green: 0.44, blue: 0.95),
      Color(red: 0.57, green: 0.35, blue: 0.87),
      Color(red: 0.83, green: 0.33, blue: 0.24),
      Color(red: 0.10, green: 0.50, blue: 0.77),
      Color(red: 0.79, green: 0.45, blue: 0.18),
    ]
    let hash = id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
    let index = Int(hash % UInt32(colors.count))
    return colors[index]
  }
}

/// A native button keeps keyboard navigation and click dispatch inside the menu window.
struct ServiceChromeButton: NSViewRepresentable {
  let serviceName: String
  let url: URL
  let identifier: String
  let isEnabled: Bool
  var iconOnly = false
  let action: @MainActor () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(action) }

  func makeNSView(context: Context) -> NSButton {
    let button = NSButton(
      title: "Chrome ↗", target: context.coordinator, action: #selector(Coordinator.press(_:)))
    button.bezelStyle = .rounded
    button.controlSize = .small
    button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    updateNSView(button, context: context)
    return button
  }

  func updateNSView(_ button: NSButton, context: Context) {
    context.coordinator.action = action
    button.title = iconOnly ? "" : "Chrome ↗"
    button.image =
      iconOnly ? NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil) : nil
    button.imagePosition = iconOnly ? .imageOnly : .noImage
    button.isEnabled = isEnabled && context.environment.isEnabled
    button.toolTip = "在 Google Chrome 中打开 \(url.absoluteString)"
    button.setAccessibilityIdentifier(identifier)
    button.setAccessibilityLabel("在 Chrome 中打开 \(serviceName)，\(url.absoluteString)")
  }

  @MainActor final class Coordinator: NSObject {
    var action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc func press(_ sender: NSButton) { action() }
  }
}

enum MenuTab: Hashable { case services, ports, smartBreak }

struct MenuPortRoute {
  let serviceID: String
  let serviceName: String
}

/// MenuBarExtra can retain its SwiftUI content after ordering its window out.
/// Observe the actual window instead of treating view construction as visibility.
struct MenuWindowVisibility: NSViewRepresentable {
  var onScreenChange: (@MainActor (CGSize) -> Void)? = nil
  var onKeyChange: (@MainActor (Bool) -> Void)? = nil
  let onChange: @MainActor (Bool) -> Void

  func makeNSView(context: Context) -> VisibilityView {
    let view = VisibilityView()
    view.onChange = onChange
    view.onScreenChange = onScreenChange
    view.onKeyChange = onKeyChange
    return view
  }

  func updateNSView(_ nsView: VisibilityView, context: Context) {
    nsView.onChange = onChange
    nsView.onScreenChange = onScreenChange
    nsView.onKeyChange = onKeyChange
    nsView.publishVisibility()
  }

  static func dismantleNSView(_ nsView: VisibilityView, coordinator: ()) {
    NotificationCenter.default.removeObserver(nsView)
    nsView.onChange = nil
    nsView.onScreenChange = nil
    nsView.onKeyChange = nil
  }

  @MainActor final class VisibilityView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    var onScreenChange: (@MainActor (CGSize) -> Void)?
    private var lastVisibility: Bool?
    private var lastScreenSize: CGSize?
    var onKeyChange: (@MainActor (Bool) -> Void)?
    private var lastKey: Bool?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(self)
      if let window {
        for notification in [
          NSWindow.didChangeOcclusionStateNotification,
          NSWindow.didBecomeKeyNotification,
          NSWindow.didResignKeyNotification,
          NSWindow.didChangeScreenNotification,
        ] {
          NotificationCenter.default.addObserver(
            self, selector: #selector(windowVisibilityChanged), name: notification, object: window)
        }
      }
      publishVisibility()
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
      publishVisibility()
    }

    func publishVisibility() {
      // Binding updates must occur after SwiftUI's NSView update transaction.
      Task { @MainActor [weak self] in
        guard let self, let onChange else { return }
        if let onScreenChange, let size = window?.screen?.visibleFrame.size, size != lastScreenSize
        {
          lastScreenSize = size
          onScreenChange(size)
        }
        let visible = window?.isVisible == true && window?.occlusionState.contains(.visible) == true
        let key = window?.isKeyWindow == true
        if let onKeyChange, lastKey != key {
          lastKey = key
          onKeyChange(key)
        }
        guard lastVisibility != visible else { return }
        lastVisibility = visible
        onChange(visible)
      }
    }
  }
}

/// In-window stop confirmation. A system alert is a separate window, and MenuBarExtra
/// orders its panel out on that click before the button action runs.
struct ServiceStopConfirmationOverlay: View {
  @Environment(\.devPilotPalette) private var palette
  let name: String
  let message: String
  let onCancel: () -> Void
  let onConfirm: () -> Void
  var service: ServiceDefinition? = nil
  var management = false
  private let stopFill = Color(.sRGB, red: 190.0 / 255, green: 57.0 / 255, blue: 74.0 / 255)

  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack(alignment: .top, spacing: management ? 16 : 12) {
        if let service {
          ServiceIcon(
            symbol: ServiceEditorDescriptor.forService(service).symbolName,
            tint: palette.serviceIconTint(service.config.kind, id: service.id), size: 44,
            filled: true)
        }
        VStack(alignment: .leading, spacing: 7) {
          Text("停止 \(name)？").font(.system(size: 19, weight: .semibold))
          Text(message).font(.system(size: 13)).foregroundStyle(palette.sub)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
      }
      .padding(.bottom, management ? 12 : 0)
      if let service {
        VStack(spacing: 0) {
          confirmationRow("服务 ID", value: service.id)
          DevPilotSettingsDivider()
          switch service.config {
          case .tmuxProcess(let config):
            confirmationRow("tmux 会话", value: config.tmuxSession)
            if !config.expectedPorts.isEmpty {
              DevPilotSettingsDivider()
              confirmationRow(
                "配置端口", value: config.expectedPorts.map(String.init).joined(separator: "、"))
            }
          case .colima(let config):
            confirmationRow("Profile", value: config.profile)
          }
        }
        .padding(.horizontal, management ? 17 : 13)
        .background(palette.well, in: RoundedRectangle(cornerRadius: management ? 11 : 10))
        .overlay {
          RoundedRectangle(cornerRadius: management ? 11 : 10).strokeBorder(palette.separator)
            .allowsHitTesting(false)
        }
      }
      if management {
        Label {
          Text("执行前将再次核验进程归属。")
        } icon: {
          Image(systemName: "checkmark.shield").foregroundStyle(palette.success)
        }
        .font(.system(size: 13))
        .foregroundStyle(palette.sub)
        .padding(.vertical, 7)
      }
      DevPilotSettingsDivider()
      HStack(spacing: management ? 14 : 9) {
        Spacer(minLength: 0)
        ConfirmationButton(
          title: "取消", identifier: "devpilot.service.stopConfirm.cancel", keyEquivalent: "\u{1b}",
          focusesOnAppear: true, action: onCancel
        )
        .frame(width: management ? 88 : nil, height: management ? 36 : nil)
        ConfirmationButton(
          title: "停止服务", identifier: "devpilot.service.stopConfirm.confirm", prominent: true,
          keyEquivalent: "", usesSolidDangerFill: management, action: onConfirm
        )
        .frame(width: management ? 116 : nil, height: management ? 36 : nil)
        .background(management ? stopFill : .clear, in: RoundedRectangle(cornerRadius: 8))
      }
    }
    .padding(management ? 27 : 17)
    .frame(maxWidth: management ? 496 : 370)
    .frame(minHeight: management ? 365 : nil, alignment: .topLeading)
    .foregroundStyle(palette.text)
    .background {
      RoundedRectangle(cornerRadius: 19).fill(palette.panel)
      RoundedRectangle(cornerRadius: 19).fill(
        LinearGradient(
          colors: [palette.raised.opacity(0.25), .clear], startPoint: .top,
          endPoint: .bottom))
    }
    .overlay { RoundedRectangle(cornerRadius: 19).strokeBorder(palette.separator) }
    .shadow(color: .black.opacity(0.25), radius: 16, y: 7)
    .padding(12)
    .padding(.bottom, management ? 19 : 0)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      Rectangle()
        .fill(.black.opacity(0.40))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0))
        .accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityIdentifier("devpilot.service.stopConfirm")
  }

  private func confirmationRow(_ label: String, value: String) -> some View {
    HStack(spacing: 6) {
      Text(label).foregroundStyle(palette.sub)
      Spacer(minLength: 0)
      Text(value).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
        .multilineTextAlignment(.trailing)
    }
    .font(.system(size: 13))
    .frame(minHeight: management ? 39.5 : 38)
  }
}

/// AppKit button so the title and click stay in the menu window. SwiftUI's menu-bar
/// alert buttons are not given an AppKit title, and the system alert window is dismissed first.
struct ConfirmationButton: NSViewRepresentable {
  let title: String
  let identifier: String
  var prominent = false
  let keyEquivalent: String
  var focusesOnAppear = false
  var usesSolidDangerFill = false
  let action: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(action) }

  func makeNSView(context: Context) -> NSButton {
    let button = FocusableConfirmationButton(
      title: title, target: context.coordinator, action: #selector(Coordinator.press(_:)))
    button.focusesOnAppear = focusesOnAppear
    button.bezelStyle = .push
    button.controlSize = .large
    button.font = .systemFont(ofSize: 13)
    button.keyEquivalent = keyEquivalent
    if prominent {
      button.bezelColor = .systemRed
      button.contentTintColor = .white
    }
    button.isBordered = !usesSolidDangerFill
    button.setAccessibilityIdentifier(identifier)
    button.setAccessibilityLabel(title)
    return button
  }

  func updateNSView(_ button: NSButton, context: Context) {
    button.title = title
    if usesSolidDangerFill {
      button.attributedTitle = NSAttributedString(
        string: title,
        attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 13)])
    }
    button.keyEquivalent = keyEquivalent
    context.coordinator.action = action
    button.setAccessibilityIdentifier(identifier)
    button.setAccessibilityLabel(title)
  }

  @MainActor private final class FocusableConfirmationButton: NSButton {
    var focusesOnAppear = false
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard focusesOnAppear, window != nil else { return }
      Task { @MainActor [weak self] in
        guard let self, let window = self.window else { return }
        window.makeFirstResponder(self)
      }
    }
  }

  final class Coordinator: NSObject {
    var action: () -> Void

    init(_ action: @escaping () -> Void) { self.action = action }

    @objc func press(_ sender: NSButton) { action() }
  }
}

private struct MenuRowButtonStyle: ButtonStyle {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  var prominent = false
  var height: CGFloat = 30
  var minWidth: CGFloat = 60

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: prominent ? .semibold : .medium))
      .padding(.horizontal, 10)
      .frame(minWidth: minWidth, minHeight: height)
      .foregroundStyle(prominent ? .white : palette.text)
      .background {
        ZStack {
          RoundedRectangle(cornerRadius: 8).fill(
            (prominent ? palette.primary : palette.panel)
              .opacity(configuration.isPressed ? 0.78 : 1))
          if !prominent && !palette.isLight {
            RoundedRectangle(cornerRadius: 8).fill(
              LinearGradient(
                colors: [.white.opacity(0.06), .white.opacity(0.02)], startPoint: .top,
                endPoint: .bottom))
          } else if prominent {
            RoundedRectangle(cornerRadius: 8).fill(
              LinearGradient(
                colors: [.white.opacity(0.05), .clear], startPoint: .top, endPoint: .bottom))
          }
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          prominent ? .white.opacity(0.18) : palette.separator, lineWidth: 1
        )
        .allowsHitTesting(false)
      }
      .opacity(isEnabled ? 1 : 0.46)
      .contentShape(RoundedRectangle(cornerRadius: 8))
  }
}

struct ServiceIcon: View {
  let symbol: String
  let tint: Color
  var size: CGFloat = 32
  var filled = false
  var bordered = false

  private var cornerRadius: CGFloat { size == 31 ? 7.75 : 9 }

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.49, weight: .medium))
      .foregroundStyle(filled ? .white : tint)
      .frame(width: size, height: size)
      .background {
        RoundedRectangle(cornerRadius: cornerRadius)
          .fill(tint.opacity(filled ? 1 : 0.11).gradient)
      }
      .overlay {
        if bordered && filled {
          RoundedRectangle(cornerRadius: cornerRadius)
            .strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
            .allowsHitTesting(false)
        }
      }
      .accessibilityHidden(true)
  }
}

struct StatusDot: View {
  let color: Color

  var body: some View {
    Circle().fill(color).frame(width: 5, height: 5)
      .accessibilityHidden(true)
  }
}

struct CheckedTime: View {
  let date: Date?
  var fontSize: CGFloat = 10

  var body: some View {
    Group {
      if let date {
        Text("更新于 \(date.formatted(date: .omitted, time: .standard))")
      } else {
        Text("尚未检查")
      }
    }
    .font(.system(size: fontSize)).foregroundStyle(.secondary)
  }
}
