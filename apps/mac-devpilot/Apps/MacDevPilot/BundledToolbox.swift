import AppKit
import Combine
import DevPilotCore
import SwiftUI

@MainActor
final class BundledToolbox: ObservableObject {
  enum State: Equatable {
    case stopped
    case starting
    case running(URL)
  }

  static let defaultPort: UInt16 = 17653
  private static let portKey = "devpilot.toolbox.port"
  // The unprivileged ports blocked by the Fetch standard for HTTP navigation.
  private static let browserBlockedPorts: Set<UInt16> = [
    1719, 1720, 1723, 2049, 3659, 4045, 4190, 5060, 5061, 6000, 6566, 6665, 6666, 6667,
    6668, 6669, 6679, 6697, 10080,
  ]
  @Published private(set) var port: UInt16
  @Published private(set) var state: State = .stopped
  @Published private(set) var message: String?

  let hasAssets: Bool
  private let defaults: UserDefaults
  private let root: URL?
  private lazy var server = BundledToolboxServer { [weak self] error in
    self?.pendingToolSlug = nil
    self?.state = .stopped
    self?.message = error.localizedDescription
  }
  private let openURL: @MainActor (URL) -> Bool
  private var startup: Task<Void, Never>?
  private var pendingToolSlug: String?

  init(
    defaults: UserDefaults = .standard,
    root: URL? = Bundle.main.resourceURL?.appendingPathComponent("ToolDock", isDirectory: true),
    openURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
  ) {
    self.defaults = defaults
    self.root = root
    self.openURL = openURL
    hasAssets =
      root.map {
        FileManager.default.isReadableFile(atPath: $0.appendingPathComponent("index.html").path)
      } ?? false
    let saved = UInt16(exactly: defaults.integer(forKey: Self.portKey))
    port = saved.flatMap { Self.isUsablePort($0) ? $0 : nil } ?? Self.defaultPort
  }

  static func parsePort(_ text: String) -> UInt16? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let port = UInt16(trimmed), isUsablePort(port) else { return nil }
    return port
  }

  private static func isUsablePort(_ port: UInt16) -> Bool {
    port >= 1024 && !browserBlockedPorts.contains(port)
  }

  func savePort(_ value: UInt16) {
    guard state == .stopped, Self.isUsablePort(value), port != value else { return }
    port = value
    defaults.set(Int(value), forKey: Self.portKey)
    message = nil
  }

  func start(openWhenReady: Bool = false) {
    if case .running = state, openWhenReady {
      open()
      return
    }
    guard state == .stopped, hasAssets, let root else { return }
    message = nil
    state = .starting
    let requestedPort = port
    startup = Task { [weak self] in
      guard let self, !Task.isCancelled else { return }
      do {
        let boundPort = try await server.start(root: root, port: requestedPort)
        guard !Task.isCancelled else { return }
        state = .running(Self.address(for: boundPort))
        startup = nil
        let requestedSlug = pendingToolSlug
        pendingToolSlug = nil
        if let requestedSlug {
          open(toolSlug: requestedSlug)
        } else if openWhenReady {
          open()
        }
      } catch {
        guard !Task.isCancelled else { return }
        pendingToolSlug = nil
        state = .stopped
        startup = nil
        message = error.localizedDescription
      }
    }
  }

  func stop() {
    startup?.cancel()
    startup = nil
    pendingToolSlug = nil
    server.stop()
    state = .stopped
    message = nil
  }

  func open() {
    guard case .running(let url) = state else { return }
    message = openURL(url) ? nil : "无法启动默认浏览器。请在浏览器中输入工具箱地址。"
  }

  func open(toolSlug: String?) {
    if let toolSlug, !BundledToolboxCatalog.isValidSlug(toolSlug) {
      message = "无效的工具路径，无法打开。"
      return
    }
    switch state {
    case .running(let baseURL):
      pendingToolSlug = nil
      let targetURL = toolSlug.map { baseURL.appendingPathComponent($0) } ?? baseURL
      message = openURL(targetURL) ? nil : "无法启动默认浏览器。请在浏览器中输入工具箱地址。"
    case .stopped:
      guard hasAssets else { return }
      pendingToolSlug = toolSlug
      start(openWhenReady: true)
    case .starting:
      pendingToolSlug = toolSlug
    }
  }

  static func address(for port: UInt16) -> URL {
    // The host and scheme are fixed, and the port is bounded by UInt16.
    URL(string: "http://127.0.0.1:\(port)/")!
  }
}

struct BundledToolboxSettings: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var toolbox: BundledToolbox
  @State private var draft = ""

  private var port: UInt16? { BundledToolbox.parsePort(draft) }

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsTitle(
        title: "内置工具箱", subtitle: "在默认浏览器中使用随 DevPilot 安装的 ToolDock 网页工具。",
        symbol: "wrench.and.screwdriver", color: palette.primary)

      DevPilotSettingsSection(title: "本地服务") {
        DevPilotSettingsCardBox(
          horizontalPadding: DevPilotMetrics.cardFreeformPadding,
          verticalPadding: DevPilotMetrics.cardFreeformPadding
        ) {
          VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
              DevPilotStatusBadge(
                text: status,
                systemImage: statusSymbol,
                color: toolbox.state == .stopped ? palette.muted : statusColor
              )
              .accessibilityIdentifier("devpilot.toolbox.status")
              Spacer()
            }
            if toolbox.hasAssets {
              portControls
              Text(address.absoluteString)
                .font(DevPilotTypography.mono)
                .foregroundStyle(palette.sub)
                .textSelection(.enabled)
                .accessibilityLabel("工具箱地址 \(address.absoluteString)")
              serviceActions
            } else {
              Text("当前 App 缺少网页资源。请使用包含 ToolDock 资源的构建。")
                .font(DevPilotTypography.body)
                .foregroundStyle(palette.warning)
            }
            if let message = toolbox.message {
              Label(message, systemImage: "exclamationmark.triangle")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.warning)
                .accessibilityIdentifier("devpilot.toolbox.error")
            }
          }
        }
      }
      Text("服务仅监听本机，退出 DevPilot 时停止。浏览器按端口分别保存工具箱数据，切换端口后可切回原端口访问原数据。")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
    }
    .onChange(of: toolbox.port, initial: true) { _, value in draft = String(value) }
  }

  private var address: URL {
    if case .running(let url) = toolbox.state { return url }
    return BundledToolbox.address(for: toolbox.port)
  }

  private var status: String {
    switch toolbox.state {
    case .stopped: "已停止"
    case .starting: "启动中…"
    case .running: "运行中"
    }
  }

  private var statusSymbol: String {
    switch toolbox.state {
    case .stopped: "stop.circle"
    case .starting: "clock"
    case .running: "checkmark.circle.fill"
    }
  }

  private var statusColor: Color {
    toolbox.state == .starting ? palette.accent : palette.success
  }

  private var portControls: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 12) {
        Text("监听端口").font(DevPilotTypography.rowTitle)
        TextField("1024–65535", text: $draft)
          .textFieldStyle(.roundedBorder)
          .frame(width: 100)
          .accessibilityLabel("监听端口")
          .accessibilityIdentifier("devpilot.toolbox.port")
        Button("保存端口") {
          if let port { toolbox.savePort(port) }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(port == nil || port == toolbox.port)
        .accessibilityIdentifier("devpilot.toolbox.savePort")
      }
      .disabled(toolbox.state != .stopped)
      if toolbox.state != .stopped {
        Text("停止服务后可修改端口。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
      } else if port == nil {
        if let entered = UInt16(draft.trimmingCharacters(in: .whitespacesAndNewlines)),
          entered >= 1024
        {
          Text("浏览器限制了端口 \(entered)，请选择其他端口。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.warning)
        } else {
          Text("请输入 1024–65535 之间的整数。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.warning)
        }
      }
    }
  }

  private var serviceActions: some View {
    HStack(spacing: 10) {
      Button {
        if let port { toolbox.savePort(port) }
        toolbox.start(openWhenReady: true)
      } label: {
        Label("打开网页", systemImage: "arrow.up.right")
      }
      .buttonStyle(DevPilotButtonStyle(prominent: true))
      .disabled(toolbox.state == .starting || port == nil)
      .accessibilityIdentifier("devpilot.toolbox.open")

      if toolbox.state == .stopped {
        Button {
          if let port { toolbox.savePort(port) }
          toolbox.start()
        } label: {
          Label("启动", systemImage: "play")
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(port == nil)
        .accessibilityIdentifier("devpilot.toolbox.start")
      } else {
        Button(action: toolbox.stop) {
          Label("停止", systemImage: "stop")
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.toolbox.stop")
      }
    }
  }
}
