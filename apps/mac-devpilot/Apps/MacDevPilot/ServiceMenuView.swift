import AppKit
import Combine
import DevPilotCore
import SwiftUI

/// Service cards are projections of the configured catalog, keyed by stable service IDs.
struct ServiceMenuView: View {
  @ObservedObject var model: ServiceCatalogModel
  let onOpenSettings: @MainActor () -> Void
  let onConfigureService: @MainActor (String) -> Void
  let onOpenClipboard: (@MainActor () -> Void)?
  let onOpenQuickCommand: (@MainActor () -> Void)?
  let ports: PortsViewModel?
  let smartBreak: SmartBreakController?
  @ObservedObject private var confirmationStore: ConfirmationArbiterStore
  private let usesLegacyConfirmation: Bool
  /// Optional compact desktop-pet bar rendered right above the footer.
  /// `nil` keeps the menu exactly as it was before the pet integration.
  let petQuickBar: (() -> AnyView)?
  @StateObject private var browser: ServiceBrowserController
  @State private var isMenuVisible = false
  @State private var stopOwner = UUID()
  @State private var selectedTab: MenuTab = .services
  @State private var portsConfirmation: PortActionConfirmation?

  init(
    model: ServiceCatalogModel, onOpenSettings: @escaping @MainActor () -> Void,
    ports: PortsViewModel? = nil, smartBreak: SmartBreakController? = nil,
    onConfigureService: (@MainActor (String) -> Void)? = nil,
    browser: ServiceBrowserController? = nil, onOpenClipboard: (@MainActor () -> Void)? = nil,
    onOpenQuickCommand: (@MainActor () -> Void)? = nil,
    confirmationStore: ConfirmationArbiterStore? = nil, petQuickBar: (() -> AnyView)? = nil
  ) {
    let resolvedStore = confirmationStore ?? model.confirmationStoreForUI
    self.model = model
    self.onOpenSettings = onOpenSettings
    self.onConfigureService = onConfigureService ?? { _ in onOpenSettings() }
    self.ports = ports
    self.smartBreak = smartBreak
    _confirmationStore = ObservedObject(wrappedValue: resolvedStore ?? ConfirmationArbiterStore())
    usesLegacyConfirmation = resolvedStore == nil
    self.onOpenClipboard = onOpenClipboard
    self.onOpenQuickCommand = onOpenQuickCommand
    self.petQuickBar = petQuickBar
    _browser = StateObject(wrappedValue: browser ?? ServiceBrowserController())
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Picker("页面", selection: $selectedTab) {
        Text("服务").tag(MenuTab.services)
        Text("端口").tag(MenuTab.ports)
        if smartBreak != nil { Text("休息").tag(MenuTab.smartBreak) }
      }
      .pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 6)
      .accessibilityIdentifier("devpilot.menu.tabs")
      if selectedTab == .ports {
        if let ports {
          PortsView(model: ports, presentsConfirmation: false, confirmationStore: confirmationStore)
        } else {
          Text("端口扫描不可用").font(.caption).foregroundStyle(.secondary).padding(16)
        }
      } else if selectedTab == .smartBreak, let smartBreak {
        SmartBreakMenuView(
          controller: smartBreak, isVisible: isMenuVisible && selectedTab == .smartBreak)
      } else {
        servicesContent
      }
      petQuickBarRow
      footer
    }
    .disabled(hasConfirmation).allowsHitTesting(!hasConfirmation)
    .accessibilityHidden(hasConfirmation)
    .frame(width: selectedTab == .ports ? 400 : 370)
    .overlay {
      if ownsStopConfirmation, let proposal = model.pendingStop {
        ServiceStopConfirmationOverlay(
          name: model.services.first(where: { $0.id == proposal.serviceID })?.name ?? "服务",
          message: proposal.message,
          onCancel: cancelOwnStop,
          onConfirm: { confirmOwnStop(proposalID: proposal.id) })
      } else if let ports, let portsConfirmation {
        PortConfirmationOverlay(
          confirmation: portsConfirmation,
          onCancel: ports.cancel, onConfirm: ports.confirm)
      }
    }
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    .clipShape(RoundedRectangle(cornerRadius: 14))
    .accessibilityElement(children: .contain).accessibilityIdentifier("devpilot.menu")
    .background { MenuWindowVisibility { isMenuVisible = $0 }.frame(width: 0, height: 0) }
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
      ports?.setVisible(visible && selectedTab == .ports)
    }
    .onChange(of: selectedTab) { _, tab in
      ports?.setVisible(isMenuVisible && tab == .ports)
    }
    .onDisappear { ports?.setVisible(false) }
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
    HStack {
      Text("DevPilot").font(.system(size: 14, weight: .semibold))
      Spacer()
      if let onOpenQuickCommand {
        Button(action: onOpenQuickCommand) {
          Image(systemName: "magnifyingglass").font(.system(size: 13))
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
        .help("命令面板（文件搜索 / 编码 / 密码 / 翻译 / @bot）")
        .accessibilityLabel("命令面板")
        .accessibilityIdentifier("devpilot.openQuickCommand")
      }
      if let onOpenClipboard {
        Button(action: onOpenClipboard) {
          Image(systemName: "list.clipboard").font(.system(size: 13))
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
        .help("剪贴板历史")
        .accessibilityLabel("剪贴板历史")
        .accessibilityIdentifier("devpilot.openClipboard")
      }
      Button(action: onOpenSettings) {
        Image(systemName: "gearshape").font(.system(size: 13)).frame(width: 26, height: 26)
      }
      .buttonStyle(.borderless).foregroundStyle(.secondary)
      .accessibilityLabel("设置").accessibilityIdentifier("devpilot.openSettings")
      .keyboardShortcut(",", modifiers: .command)
    }.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
  }

  private var servicesContent: some View {
    let services = model.visibleServices
    return VStack(alignment: .leading, spacing: 0) {
      if let message = model.errorMessage {
        Label(message, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(.orange).padding(16)
      }
      if services.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text(model.isLoading ? "正在读取服务配置…" : "暂未显示服务").font(.headline)
          Text("在服务设置中添加应用或选择要显示的服务。")
            .font(.caption).foregroundStyle(.secondary)
          Button("配置服务", action: onOpenSettings)
            .accessibilityIdentifier("devpilot.empty.openSettings")
        }.padding(16)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(services) { service in
              serviceCard(service)
              if service.id != services.last?.id { Divider().padding(.horizontal, 16) }
            }
          }
        }
        .frame(height: min(480, CGFloat(services.count) * 172))
      }
    }
  }

  private func serviceCard(_ service: ServiceDefinition) -> some View {
    let observation = model.observations[service.id]
    let busy = model.busyServiceIDs.contains(service.id)
    let trusted = model.trustedServiceIDs.contains(service.id)
    let descriptor = ServiceEditorDescriptor.forService(service)
    let access = ServiceAccessInfo(service: service)
    let revision = model.revision
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        ServiceIcon(symbol: descriptor.symbolName, tint: .accentColor)
        VStack(alignment: .leading, spacing: 4) {
          Text(service.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          HStack(spacing: 5) {
            StatusDot(color: observation?.status == .running ? .green : .secondary)
            Text(
              service.enabled
                ? (busy ? "操作中" : observation?.statusTitle ?? "等待检查") : "已禁用"
            )
            .accessibilityIdentifier("devpilot.service.\(service.id).status")
          }.font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if busy {
          ProgressView().controlSize(.small)
        } else if observation?.canStop == true {
          Button("停止") { model.prepareStop(serviceID: service.id, owner: stopOwner) }
            .controlSize(.small).disabled(model.isReadOnly || !service.enabled)
            .accessibilityIdentifier("devpilot.service.\(service.id).stop")
        } else if !trusted && service.enabled {
          Button("启动…") { onConfigureService(service.id) }.controlSize(.small)
            .disabled(model.isReadOnly)
            .help("先检查并信任此服务的配置，再启动。")
            .accessibilityLabel("配置并启动 \(service.name)")
            .accessibilityIdentifier("devpilot.service.\(service.id).configureStart")
        } else {
          Button("启动") { model.start(serviceID: service.id) }
            .controlSize(.small)
            .disabled(model.isReadOnly || !service.enabled || observation?.canStart != true)
            .accessibilityIdentifier("devpilot.service.\(service.id).start")
        }
        Button {
          model.refresh(serviceID: service.id)
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(.borderless).disabled(busy || model.isReadOnly || !service.enabled)
        .accessibilityLabel("刷新 \(service.name)")
      }
      if !access.configuredPorts.isEmpty {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text("配置端口").foregroundStyle(.secondary)
          Text(access.configuredPorts.map(String.init).joined(separator: " · "))
            .font(.system(size: 10, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 10))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("devpilot.service.\(service.id).ports")
      }
      if let url = access.browserURL {
        HStack(spacing: 6) {
          Text(url.absoluteString)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            .help(url.absoluteString)
            .accessibilityIdentifier("devpilot.service.\(service.id).webAddress")
          Spacer(minLength: 0)
          ServiceChromeButton(
            serviceName: service.name, url: url,
            identifier: "devpilot.service.\(service.id).openChrome",
            isEnabled: browser.canOpen(
              serviceID: service.id, url: url, revision: revision, catalog: model)
          ) {
            browser.open(serviceID: service.id, url: url, revision: revision, catalog: model)
          }
          .fixedSize()
        }
        if let message = browser.messages[service.id] {
          Text(message).font(.system(size: 10)).foregroundStyle(.secondary)
            .accessibilityIdentifier("devpilot.service.\(service.id).browserMessage")
        }
      }
      if let message = model.operationMessages[service.id], !message.isEmpty {
        Text("上次操作：\(message)").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(3)
      }
      if let message = observation?.detailMessage, !message.isEmpty,
        message != model.operationMessages[service.id]
      {
        Text(message).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
      } else if model.operationMessages[service.id]?.isEmpty != false && !trusted && service.enabled
      {
        Text("首次启动：点击“启动…”检查并信任配置").font(.system(size: 10)).foregroundStyle(.secondary)
      }
      HStack {
        Text(descriptor.title).font(.system(size: 10)).foregroundStyle(.tertiary)
        if model.preference(for: service.id).autoStart {
          Image(systemName: "power.circle").help("应用下次启动时自动启动此服务")
        }
        Spacer()
        CheckedTime(date: observation?.checkedAt)
      }
      if observation?.status == .portConflict, let conflicts = observation?.conflictingPorts {
        ForEach(conflicts, id: \.self) { port in
          Button("查看端口 \(String(port)) 的占用进程") {
            ports?.showOccupants(of: port)
            selectedTab = .ports
          }.font(.caption)
        }
      }
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.service.\(service.id)")
  }

  /// Compact desktop-pet bar. Only rendered when the host injects a builder, so an
  /// isolated menu harness keeps exactly the original layout.
  @ViewBuilder
  private var petQuickBarRow: some View {
    if let petQuickBar {
      Divider()
      petQuickBar()
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
  }

  private var footer: some View {
    VStack(spacing: 0) {
      Divider()
      HStack {
        Text(
          selectedTab == .smartBreak
            ? "暂停不会累积待执行的提醒"
            : "展开时每 \(model.configuration?.settings.refreshSeconds ?? 10) 秒刷新"
        )
        .font(.system(size: 10)).foregroundStyle(.secondary)
        Spacer()
        Button {
          NSApplication.shared.terminate(nil)
        } label: {
          Label("退出", systemImage: "power").font(.system(size: 11))
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
        .accessibilityIdentifier("devpilot.quit").keyboardShortcut("q")
      }.padding(.horizontal, 16).padding(.vertical, 11)
    }
  }
}

/// A native button keeps keyboard navigation and click dispatch inside the menu window.
struct ServiceChromeButton: NSViewRepresentable {
  let serviceName: String
  let url: URL
  let identifier: String
  let isEnabled: Bool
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

private enum MenuTab: Hashable { case services, ports, smartBreak }

/// MenuBarExtra can retain its SwiftUI content after ordering its window out.
/// Observe the actual window instead of treating view construction as visibility.
struct MenuWindowVisibility: NSViewRepresentable {
  let onChange: @MainActor (Bool) -> Void

  func makeNSView(context: Context) -> VisibilityView {
    let view = VisibilityView()
    view.onChange = onChange
    return view
  }

  func updateNSView(_ nsView: VisibilityView, context: Context) {
    nsView.onChange = onChange
    nsView.publishVisibility()
  }

  static func dismantleNSView(_ nsView: VisibilityView, coordinator: ()) {
    NotificationCenter.default.removeObserver(nsView)
    nsView.onChange = nil
  }

  @MainActor final class VisibilityView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    private var lastVisibility: Bool?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(self)
      if let window {
        for notification in [
          NSWindow.didChangeOcclusionStateNotification,
          NSWindow.didBecomeKeyNotification,
          NSWindow.didResignKeyNotification,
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
        let visible = window?.isVisible == true && window?.occlusionState.contains(.visible) == true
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
  let name: String
  let message: String
  let onCancel: () -> Void
  let onConfirm: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("停止 \(name)？")
        .font(.system(size: 13, weight: .semibold))
      Text(message)
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        ConfirmationButton(
          title: "取消", identifier: "devpilot.service.stopConfirm.cancel", keyEquivalent: "\u{1b}",
          focusesOnAppear: true, action: onCancel)
        ConfirmationButton(
          title: "停止服务", identifier: "devpilot.service.stopConfirm.confirm", prominent: true,
          keyEquivalent: "", action: onConfirm)
      }
    }
    .padding(16)
    .frame(maxWidth: 300)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(.separator.opacity(0.45))
    }
    .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      Rectangle()
        .fill(.black.opacity(0.28))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0))
        .accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityIdentifier("devpilot.service.stopConfirm")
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
    button.setAccessibilityIdentifier(identifier)
    button.setAccessibilityLabel(title)
    return button
  }

  func updateNSView(_ button: NSButton, context: Context) {
    button.title = title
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

struct ServiceIcon: View {
  let symbol: String
  let tint: Color

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(tint)
      .frame(width: 32, height: 32)
      .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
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

  var body: some View {
    Group {
      if let date {
        Text("更新于 \(date.formatted(date: .omitted, time: .standard))")
      } else {
        Text("尚未检查")
      }
    }
    .font(.system(size: 10)).foregroundStyle(.secondary)
  }
}
