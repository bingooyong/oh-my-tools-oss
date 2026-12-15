import AppKit
import DevPilotCore
import SwiftUI

@MainActor
enum V21WorkflowFixtures {
  static func capture(_ snapshot: VisualV21Snapshot, scratch: URL) async throws {
    let fixtures = try WorkflowSettingsFixtures(
      fixtureDirectory: scratch.appendingPathComponent("file-search", isDirectory: true))
    defer { fixtures.close() }

    let preferences = MaintenancePreferencesStore(preferences: snapshot.defaults)
    let login = LoginItemModel(controller: WorkflowFixtureLogin())
    let ports = PortsPreferencesStore(preferences: snapshot.defaults)
    func settings(_ pane: SettingsPane, state: String) -> some View {
      SettingsView(
        preferences: preferences, login: login, portsPreferences: ports, initialPane: pane,
        petSettingsBuilder: { AnyView(EmptyView()) },
        fileSearchSettingsBuilder: { fixtures.view(for: "S06-files") },
        workflowSettingsBuilder: { fixtures.view(for: pane == .workflow ? state : "S03-workflow") },
        gatewaySettingsBuilder: { fixtures.view(for: pane == .gateway ? state : "S04-gateway") }
      )
    }

    try await snapshot.capture("S03") { settings(.workflow, state: "S03-workflow") }
    try await snapshot.capture("S03-keyword") { settings(.workflow, state: "S03-keyword") }
    try await snapshot.capture("S04") { settings(.gateway, state: "S04-gateway") }
    try await snapshot.capture("S04-youdao") { settings(.gateway, state: "S04-youdao") }
    try await snapshot.capture("S06") { settings(.fileSearch, state: "S06-files") }
    try await snapshot.capture("S14") { fixtures.view(for: "S14-ai").devPilotAppearance() }
    try await snapshot.capture("S15") { fixtures.view(for: "S15-suggest").devPilotAppearance() }
  }
}

@MainActor
private final class WorkflowFixtureLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}

@MainActor
private final class WorkflowSettingsFixtures {
  private let defaults: UserDefaults
  private let suite: String
  private let board: NSPasteboard
  private let coordinator: AlfredCommandCoordinator

  init(fixtureDirectory: URL) throws {
    let suite = "devpilot.v21.workflow.fixture.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw CocoaError(.fileWriteUnknown)
    }
    let board = NSPasteboard(name: .init(suite))
    let gatewayStore = GatewayPreferencesStore(preferences: defaults)
    self.defaults = defaults
    self.suite = suite
    self.board = board
    self.coordinator = AlfredCommandCoordinator(
      fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
      gatewayStore: gatewayStore,
      hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
      fileSearchHotKeyStore: .fileSearch(preferences: defaults),
      workflowDocumentStore: WorkflowDocumentStore(defaults: defaults),
      commandPasteboard: { board }
    )
    do {
      coordinator.onToggleQuickCommand = {}
      coordinator.setFileSearchEnabled(true)
      for name in ["Projects", "Documents"] {
        let directory = fixtureDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let textFile = directory.appendingPathComponent("Synthetic.txt")
        try "DevPilot file search fixture".write(to: textFile, atomically: true, encoding: .utf8)
        coordinator.authorizeFileSearchRoot(url: directory)
      }
    } catch {
      close()
      throw error
    }
  }

  /// Real settings panes for the first five cases. The diagnostic views are capture-only.
  func view(for state: String) -> AnyView {
    switch state {
    case "S03-workflow", "S03-keyword":
      let store = WorkflowEditorStore()
      _ = store.handleImported(Self.workflow, existingSaved: [])
      store.selectNode(state == "S03-keyword" ? "fixture-keyword" : "fixture-scriptfilter")
      store.setStatus(nil, isError: false)
      return AnyView(WorkflowSettingsView(coordinator: coordinator, initialEditorStore: store))
    case "S04-gateway", "S04-youdao":
      return AnyView(
        GatewaySettingsView(
          coordinator: coordinator, showsTranslationInitially: state == "S04-youdao"))
    case "S06-files":
      return AnyView(FileSearchSettingsView(coordinator: coordinator))
    case "S14-ai", "S15-suggest":
      return AnyView(V21DiagnosticFixtureView(showsSuggestion: state == "S15-suggest"))
    default:
      preconditionFailure("Unknown workflow fixture: \(state)")
    }
  }

  func close() {
    coordinator.shutdown()
    board.releaseGlobally()
    defaults.removePersistentDomain(forName: suite)
  }

  private static var workflow: WorkflowDocument {
    WorkflowDocument(
      name: "UUID Generator",
      nodes: [
        .init(
          id: "fixture-keyword", kind: .keyword, x: 34, y: 180, keyword: "uuid",
          title: "生成 UUID", subtitle: "返回 UUID v4 候选", argument: .optional,
          sourceType: "alfred.workflow.input.keyword", sourceVersion: 1),
        .init(
          id: "fixture-scriptfilter", kind: .unsupported, x: 226, y: 143,
          sourceType: "alfred.workflow.input.scriptfilter", sourceVersion: 3),
        .init(id: "fixture-output", kind: .clipboard, x: 428, y: 180, title: "复制到剪贴板"),
      ],
      edges: [
        .init(source: "fixture-keyword", destination: "fixture-scriptfilter"),
        .init(source: "fixture-scriptfilter", destination: "fixture-output"),
      ],
      sourceDigest: String(repeating: "5", count: 64),
      sourceBundleID: "example.fixture.uuid", sourceVersion: "1.0", sourceCreator: "Fixture"
    )
  }
}

private struct V21DiagnosticFixtureView: View {
  @Environment(\.devPilotPalette) private var palette
  let showsSuggestion: Bool

  private let serviceName = "Example Gateway"
  private let gatewayHost = "gateway.example.invalid"
  private let gatewayModel = "example-model"
  private let question = "如何处理本机服务的端口冲突？"

  var body: some View {
    HStack(spacing: 0) {
      previewRail
      previewServices
      previewConflict
      panel
    }
    .foregroundStyle(palette.text)
    .background(palette.window)
    .clipShape(RoundedRectangle(cornerRadius: 18))
    .overlay {
      RoundedRectangle(cornerRadius: 18).strokeBorder(palette.text.opacity(0.16))
    }
    .allowsHitTesting(false)
  }

  private var previewRail: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        ForEach([Color.red, .yellow, .green], id: \.self) { color in
          Circle().fill(color).frame(width: 12, height: 12)
        }
      }
      .padding(.leading, 7)
      .frame(height: 54, alignment: .top)
      .padding(.top, 18)
      .accessibilityHidden(true)

      HStack(spacing: 8) {
        DevPilotGlider().frame(width: 36, height: 29)
        Text("DevPilot").font(.system(size: 23, weight: .semibold))
      }
      .padding(.horizontal, 9)
      .padding(.bottom, 28)

      railGroup(
        "开发环境",
        [
          ("服务", "shippingbox"), ("端口", "network"),
          ("工作流", "point.3.connected.trianglepath.dotted"),
          ("AI 网关", "cpu"),
        ]
      )
      .padding(.bottom, 35)
      railGroup(
        "个人工具",
        [
          ("剪贴板", "clipboard"), ("文件", "folder"), ("智能休息", "moon"),
          ("桌宠", "pawprint"),
        ]
      )
      .padding(.bottom, 22)
      railGroup(
        nil,
        [("外观", "sparkles"), ("快捷键", "keyboard"), ("通用设置", "gearshape")]
      )
      Spacer()
    }
    .padding(.horizontal, 13)
    .frame(width: 200, alignment: .leading)
    .frame(maxHeight: .infinity, alignment: .top)
    .background {
      LinearGradient(
        colors: [palette.primary.opacity(0.09), palette.sidebar, palette.sidebar],
        startPoint: .top, endPoint: .bottom
      )
      .background(palette.sidebar)
    }
    .overlay(alignment: .trailing) { verticalRule }
  }

  private func railGroup(_ title: String?, _ items: [(name: String, icon: String)]) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      if let title {
        Text(title)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(palette.muted)
          .padding(.leading, 11)
          .padding(.bottom, 4)
      }
      ForEach(items, id: \.name) { item in
        let isSelected = item.name == "服务"
        HStack(spacing: 12) {
          Image(systemName: item.icon).frame(width: 18)
          Text(item.name)
        }
        .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
        .foregroundStyle(isSelected ? palette.accent : palette.sub)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .background(
          isSelected ? palette.selection : Color.clear,
          in: RoundedRectangle(cornerRadius: 9))
      }
    }
  }

  private var previewServices: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Text("服务").font(.system(size: 22, weight: .semibold))
        badge("6", color: palette.muted)
        Spacer()
        action(symbol: "plus", width: 30, height: 29)
      }
      .frame(height: 33)
      .padding(.bottom, 15)

      HStack(spacing: 8) {
        Label("搜索名称或 ID", systemImage: "magnifyingglass")
          .font(.system(size: 13))
          .foregroundStyle(palette.muted)
          .padding(.horizontal, 10)
          .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
          .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
        action("全部", symbol: "line.3.horizontal.decrease", width: 73, height: 34)
      }
      .padding(.bottom, 15)

      VStack(spacing: 5) {
        serviceRow("Container Runtime", "状态未知", "Colima", "shippingbox", .blue, palette.muted)
        serviceRow(
          serviceName, "端口冲突", "tmux", "terminal", .orange, palette.warning, selected: true)
        serviceRow("Document Service", "已禁用", "tmux", "doc.text", .pink, palette.muted)
        serviceRow("Background Daemon", "未运行", "tmux", "cpu", .purple, palette.muted)
        serviceRow("Web App", "运行中", "tmux", "globe", .indigo, palette.success)
        serviceRow("Automation Service", "未运行", "tmux", "sparkles", .cyan, palette.muted)
      }
      Spacer()
      HStack(spacing: 8) {
        Label("配置文件", systemImage: "folder")
        Image(systemName: "chevron.down").font(.system(size: 9))
        Spacer()
        Image(systemName: "arrow.clockwise")
      }
      .foregroundStyle(palette.sub)
      .frame(height: 54)
      .overlay(alignment: .top) { horizontalRule }
    }
    .font(.system(size: 13))
    .padding(.horizontal, 18)
    .padding(.top, 21)
    .frame(width: 296)
    .background(palette.list)
    .overlay(alignment: .trailing) { verticalRule }
  }

  private func serviceRow(
    _ name: String, _ status: String, _ provider: String, _ icon: String, _ iconColor: Color,
    _ statusColor: Color, selected: Bool = false
  ) -> some View {
    HStack(spacing: 11) {
      serviceIcon(icon, color: iconColor, size: 40)
      VStack(alignment: .leading, spacing: 5) {
        Text(name).font(.system(size: 14, weight: .semibold))
        HStack(spacing: 6) {
          Circle().fill(statusColor).frame(width: 6, height: 6)
          Text(status).foregroundStyle(statusColor)
          Text("·  \(provider)").foregroundStyle(palette.muted)
        }
        .font(.system(size: 12))
      }
      Spacer(minLength: 0)
      if selected {
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(palette.accent)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 68)
    .background(selected ? palette.selection : .clear, in: RoundedRectangle(cornerRadius: 11))
    .overlay {
      if selected {
        RoundedRectangle(cornerRadius: 11).strokeBorder(palette.accent.opacity(0.25))
      }
    }
  }

  private var previewConflict: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Label("服务", systemImage: "shippingbox").foregroundStyle(palette.sub)
        Text("/").foregroundStyle(palette.muted)
        Text(serviceName).font(.system(size: 13, design: .monospaced))
        Spacer()
        action("AI 诊断", symbol: "sparkles", width: 124, height: 28, highlighted: true)
      }
      .font(.system(size: 13))
      .padding(.horizontal, 24)
      .frame(height: 54)
      .overlay(alignment: .bottom) { horizontalRule }

      serviceHeader
      serviceTabs
      VStack(alignment: .leading, spacing: 0) {
        conflictBanner
        VStack(alignment: .leading, spacing: 8) {
          sectionHeading("端口详情") {
            Label("重新检查", systemImage: "arrow.clockwise")
              .font(.system(size: 12)).foregroundStyle(palette.muted)
          }
          VStack(spacing: 0) {
            metadata("监听地址", "127.0.0.1:8644", icon: "network", trailing: "document.on.document")
            horizontalRule
            metadata("进程", "node  ·  PID 9128", icon: "terminal", trailing: "document.on.document")
            horizontalRule
            metadata("服务归属", "未核验", icon: "shield", valueColor: palette.warning)
          }
          .padding(.horizontal, 18)
          .background { surface(palette.panel) }
        }
        .padding(.top, 30)

        VStack(alignment: .leading, spacing: 8) {
          sectionHeading("本机配置") {
            action("编辑配置", symbol: "pencil", width: 96, height: 29)
          }
          VStack(spacing: 0) {
            metadata(
              "服务 ID", "example.gateway", icon: "fingerprint", trailing: "document.on.document")
            horizontalRule
            metadata("配置端口", "8644", icon: "network", trailing: "document.on.document")
          }
          .padding(.horizontal, 18)
          .background { surface(palette.panel) }
        }
        .padding(.top, 33)
      }
      .padding(.horizontal, 32)
      .padding(.top, 23)
      Spacer(minLength: 0)

      HStack {
        Image(systemName: "exclamationmark.shield").foregroundStyle(palette.warning)
        Text("等待处理端口冲突").foregroundStyle(palette.sub)
        Spacer()
        Text("示例检查时间 14:32:08").foregroundStyle(palette.muted)
      }
      .font(.system(size: 12))
      .padding(.horizontal, 32)
      .frame(height: 55)
      .overlay(alignment: .top) { horizontalRule }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var serviceHeader: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(serviceName).font(.system(size: 28, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 10) {
        badge("端口冲突", color: palette.warning, symbol: "exclamationmark.triangle")
        Text("tmux 托管")
          .font(.system(size: 13))
          .foregroundStyle(palette.muted)
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(palette.raised.opacity(0.35), in: Capsule())
      }
      .padding(.top, 12)
      HStack(spacing: 12) {
        action("查看端口", symbol: "network", width: 112, height: 35, primary: true)
        action("启动", symbol: "play", width: 110, height: 35)
          .opacity(0.42)
      }
      .padding(.top, 17)
    }
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity, minHeight: 180, alignment: .bottomLeading)
    .background(alignment: .trailing) {
      serviceArtwork
    }
    .padding(.horizontal, 32)
  }

  private var serviceArtwork: some View {
    ZStack(alignment: .trailing) {
      RadialGradient(
        colors: [palette.sky2.opacity(0.33), palette.sky1.opacity(0.11), .clear],
        center: .init(x: 0.63, y: 0.49), startRadius: 5, endRadius: 150)
      Ellipse()
        .stroke(palette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 0.8, dash: [1, 3]))
        .frame(width: 280, height: 39)
        .rotationEffect(.degrees(-13))
        .offset(x: -6, y: 19)
      Image(systemName: "sparkles")
        .font(.system(size: 31, weight: .ultraLight))
        .foregroundStyle(palette.accent.opacity(0.45))
        .offset(x: -155, y: -27)
      DevPilotGlider().frame(width: 192, height: 121)
    }
    .frame(width: 315, height: 156)
    .accessibilityHidden(true)
  }

  private var serviceTabs: some View {
    HStack(spacing: 24) {
      ForEach(["概览", "启动配置", "偏好设置"], id: \.self) { title in
        let selected = title == "概览"
        Text(title)
          .font(.system(size: 14, weight: selected ? .semibold : .regular))
          .foregroundStyle(selected ? palette.accent : palette.sub)
          .frame(height: 51)
          .overlay(alignment: .bottom) {
            if selected {
              Capsule().fill(palette.accent).frame(height: 3)
            }
          }
      }
      Spacer()
    }
    .padding(.horizontal, 32)
    .overlay(alignment: .bottom) { horizontalRule }
  }

  private var conflictBanner: some View {
    HStack(alignment: .top, spacing: 13) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 16)).foregroundStyle(palette.warning)
      VStack(alignment: .leading, spacing: 7) {
        Text("端口 8644 已被占用")
          .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.warning)
        Text("无法核验占用进程的归属。请查看监听详情或修改配置端口。")
          .font(.system(size: 12)).foregroundStyle(palette.sub)
      }
    }
    .padding(.horizontal, 18)
    .frame(maxWidth: .infinity, minHeight: 71, alignment: .leading)
    .background { surface(palette.warning.opacity(0.07), border: palette.warning.opacity(0.23)) }
  }

  private var panel: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "sparkles").foregroundStyle(palette.accent)
        Text("AI 诊断").font(.system(size: 15, weight: .semibold))
        badge("静态预览", color: palette.accent)
        Spacer()
        Image(systemName: "xmark")
          .font(.system(size: 14)).foregroundStyle(palette.sub)
      }
      .padding(.horizontal, 24)
      .frame(height: 54)
      .overlay(alignment: .bottom) { horizontalRule }

      VStack(alignment: .leading, spacing: 12) {
        Text(showsSuggestion ? "端口冲突的处理建议" : "发送前检查")
          .font(.system(size: 20, weight: .semibold))
          .accessibilityAddTraits(.isHeader)
        Text(
          showsSuggestion ? "以下为示例建议，供参考。" : "下方显示示例请求及其包含的内容。"
        )
        .font(.system(size: 13)).foregroundStyle(palette.sub)
      }
      .padding(.horizontal, 24)
      .padding(.top, 30)
      .padding(.bottom, showsSuggestion ? 34 : 42)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        RadialGradient(
          colors: [palette.primary.opacity(0.11), .clear],
          center: .init(x: 0.62, y: 0.65), startRadius: 8, endRadius: 192)
      }

      Group {
        if showsSuggestion {
          suggestionSections
        } else {
          requestSections
        }
      }
      .padding(.horizontal, 24)

      Spacer(minLength: 0)
      panelFooter
    }
    .frame(width: 416, alignment: .leading)
    .frame(maxHeight: .infinity)
    .background {
      LinearGradient(
        colors: [palette.primary.opacity(0.10), .clear], startPoint: .top, endPoint: .bottom
      )
      .background(palette.list)
    }
    .overlay(alignment: .leading) { verticalRule }
  }

  private var requestSections: some View {
    VStack(alignment: .leading, spacing: 35) {
      VStack(alignment: .leading, spacing: 12) {
        panelLabel("发送到")
        HStack(spacing: 13) {
          serviceIcon("cpu", color: .purple, size: 36)
          VStack(alignment: .leading, spacing: 7) {
            Text(gatewayHost).font(.system(size: 14, weight: .semibold))
            Text(gatewayModel)
              .font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.sub)
          }
          Spacer()
          Image(systemName: "chevron.down").foregroundStyle(palette.sub)
        }
        .padding(.horizontal, 15)
        .frame(height: 79)
        .background { surface(palette.panel) }
      }

      VStack(alignment: .leading, spacing: 12) {
        panelLabel("问题")
        HStack {
          Text(question)
          Spacer()
          Image(systemName: "pencil").foregroundStyle(palette.sub)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(height: 50)
        .background { surface(palette.well, radius: 8) }
      }
      .padding(.top, 3)

      VStack(alignment: .leading, spacing: 12) {
        HStack {
          panelLabel("附带信息")
          Spacer()
          Text("示例选项").font(.system(size: 12)).foregroundStyle(palette.muted)
        }
        VStack(spacing: 0) {
          includedRow("协议", "TCP")
          horizontalRule
          includedRow("配置端口", "8644")
          horizontalRule
          includedRow("服务归属", "未核验")
        }
        .padding(.horizontal, 16)
        .background { surface(palette.panel) }
      }
      .padding(.top, 3)

      panelNote(
        "示例请求省略进程名、PID、工作目录和日志。", symbol: "checkmark.shield", color: palette.success,
        detail: "示例建议仅供参考，预览不会运行命令。")
    }
  }

  private var suggestionSections: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        Label("示例发送目标  \(gatewayHost)", systemImage: "paperplane")
          .font(.system(size: 13)).foregroundStyle(palette.sub)
        Text(question).font(.system(size: 14, weight: .semibold))
        Text("TCP   ·   8644   ·   服务归属未核验")
          .font(.system(size: 12)).foregroundStyle(palette.muted)
      }
      .padding(.horizontal, 18)
      .frame(maxWidth: .infinity, minHeight: 99, alignment: .leading)
      .background { surface(palette.panel) }

      HStack(spacing: 12) {
        serviceIcon("cpu", color: .purple, size: 32)
        Text(gatewayModel).font(.system(size: 13, weight: .semibold, design: .monospaced))
        Spacer()
        Image(systemName: "document.on.document")
          .font(.system(size: 14)).foregroundStyle(palette.muted)
      }
      .padding(.top, 35)
      .padding(.bottom, 25)

      suggestion(
        1, title: "核对占用情况",
        detail: "先刷新端口列表，查看 8644 是否仍在监听。\n如监听已消失，回到服务页重新检查。")
      suggestion(
        2, title: "保留现有进程",
        detail: "目前无法确认该进程归属。请先联系维护者，\n避免影响其他正在运行的服务。")
      suggestion(
        3, title: "检查可用端口",
        detail: "如果两个服务都需运行，请确认程序支持修改\n监听端口，再同步调整程序和服务配置。")

      horizontalRule
        .padding(.top, 17)
        .padding(.bottom, 19)
      panelNote("打开相关页面后，由你决定是否修改。", symbol: "info.circle", color: palette.accent)
    }
  }

  private var panelFooter: some View {
    HStack {
      if showsSuggestion {
        action("查看服务配置", symbol: "list.bullet.rectangle", width: 138, height: 35)
        Spacer()
        action("查看端口详情", symbol: "network", width: 154, height: 36, primary: true)
      } else {
        action("取消", width: 82, height: 33)
        Spacer()
        action("确认发送", symbol: "paperplane", width: 131, height: 36, primary: true)
      }
    }
    .padding(.horizontal, 24)
    .frame(height: 79)
    .overlay(alignment: .top) { horizontalRule }
  }

  private var horizontalRule: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }

  private var verticalRule: some View {
    Rectangle().fill(palette.separator).frame(width: 1)
  }

  private func serviceIcon(_ symbol: String, color: Color, size: CGFloat) -> some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.48, weight: .medium))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(
        LinearGradient(
          colors: [color.opacity(0.8), color], startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: 9)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.22))
      }
      .accessibilityHidden(true)
  }

  private func surface(_ color: Color, radius: CGFloat = 13, border: Color? = nil) -> some View {
    RoundedRectangle(cornerRadius: radius)
      .fill(color)
      .strokeBorder(border ?? palette.separator)
  }

  private func badge(_ title: String, color: Color, symbol: String? = nil) -> some View {
    HStack(spacing: 5) {
      if let symbol { Image(systemName: symbol) }
      Text(title)
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(color)
    .padding(.horizontal, 8)
    .frame(height: 24)
    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
  }

  // This draws the example action's appearance without creating a control.
  private func action(
    _ title: String? = nil, symbol: String? = nil, width: CGFloat, height: CGFloat,
    primary: Bool = false, highlighted: Bool = false
  ) -> some View {
    HStack(spacing: 7) {
      if let symbol { Image(systemName: symbol) }
      if let title { Text(title) }
    }
    .font(.system(size: 13, weight: primary ? .semibold : .medium))
    .foregroundStyle(primary ? .white : highlighted ? palette.accent : palette.text)
    .frame(width: width, height: height)
    .background {
      surface(
        primary ? palette.primary : highlighted ? palette.selection : palette.raised, radius: 8)
    }
  }

  private func sectionHeading<Trailing: View>(
    _ title: String, @ViewBuilder trailing: () -> Trailing
  ) -> some View {
    HStack {
      Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
      Spacer()
      trailing()
    }
    .frame(minHeight: 30)
  }

  private func metadata(
    _ name: String, _ value: String, icon: String, trailing: String? = nil, valueColor: Color? = nil
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 15)).foregroundStyle(palette.muted)
        .frame(width: 20)
      Text(name)
      Spacer(minLength: 8)
      if let valueColor {
        badge(value, color: valueColor)
      } else {
        Text(value).font(.system(size: 13, design: .monospaced))
      }
      if let trailing {
        Image(systemName: trailing).foregroundStyle(palette.muted)
      }
    }
    .font(.system(size: 13))
    .frame(height: 50)
  }

  private func panelLabel(_ text: String) -> some View {
    Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.sub)
      .accessibilityAddTraits(.isHeader)
  }

  private func includedRow(_ title: String, _ value: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "checkmark")
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: 16, height: 16)
        .background(palette.primary, in: RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
      Text(title).foregroundStyle(palette.sub)
      Spacer()
      Text(value).fontWeight(.semibold)
    }
    .font(.system(size: 13))
    .frame(height: 53)
  }

  private func suggestion(_ number: Int, title: String, detail: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Text(number, format: .number)
        .font(.system(size: 12, weight: .semibold, design: .monospaced))
        .foregroundStyle(palette.accent)
        .frame(width: 24, height: 24)
        .background(palette.selection, in: RoundedRectangle(cornerRadius: 6))
      VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(detail).font(.system(size: 13)).foregroundStyle(palette.sub)
          .lineSpacing(6)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.top, 2)
    }
    .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
  }

  private func panelNote(
    _ text: String, symbol: String, color: Color, detail: String? = nil
  ) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: symbol).foregroundStyle(color)
      VStack(alignment: .leading, spacing: 10) {
        Text(text)
        if let detail { Text(detail) }
      }
      .foregroundStyle(palette.sub)
    }
    .font(.system(size: 13))
  }
}
