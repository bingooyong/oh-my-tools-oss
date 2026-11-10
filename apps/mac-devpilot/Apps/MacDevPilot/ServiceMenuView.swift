import AppKit
import DevPilotCore
import SwiftUI

/// Internal so offline previews can inject a model backed only by synthetic providers.
struct ServiceMenuView: View {
  @ObservedObject var model: ServiceDashboardModel
  @ObservedObject var preferences: MaintenancePreferencesStore
  let onOpenSettings: @MainActor () -> Void
  @State private var isMenuVisible = false
  @State private var showsColimaDetails = false
  @State private var showsDshDetails = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if preferences.values.showColima { colimaSection }
      if preferences.values.showColima && preferences.values.showDsh {
        Divider().padding(.horizontal, 16)
      }
      if preferences.values.showDsh { dshSection }
      if !preferences.values.showColima && !preferences.values.showDsh {
        VStack(alignment: .leading, spacing: 10) {
          Text("暂未显示组件").font(.system(size: 13, weight: .medium))
          Text("在设置中选择 Colima 或 dsh，服务会继续按原状态运行。")
            .font(.system(size: 11)).foregroundStyle(.secondary)
          Button("选择显示组件", action: onOpenSettings)
            .accessibilityIdentifier("devpilot.empty.openSettings")
        }
        .padding(16)
        .accessibilityIdentifier("devpilot.empty")
      }
      footer
    }
    .frame(width: 350)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    .clipShape(RoundedRectangle(cornerRadius: 14))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.menu")
    .background {
      MenuWindowVisibility { isMenuVisible = $0 }
        .frame(width: 0, height: 0)
    }
    .task(id: pollingIdentity) {
      guard isMenuVisible else { return }
      await model.pollWhileVisible(
        showColima: preferences.values.showColima, showDsh: preferences.values.showDsh)
    }
    .alert("停止 dsh？", isPresented: stopConfirmationPresented) {
      Button("取消", role: .cancel) { model.cancelDshStop() }
      Button("停止服务", role: .destructive) {
        guard let configuration = try? preferences.dshConfiguration() else {
          model.cancelDshStop()
          onOpenSettings()
          return
        }
        model.confirmDshStop(configuration: configuration)
      }
    } message: {
      Text(stopConfirmationMessage)
    }
  }

  private var header: some View {
    HStack {
      Text("DevPilot")
        .font(.system(size: 14, weight: .semibold))
      Spacer()
      Button(action: onOpenSettings) {
        Image(systemName: "gearshape")
          .font(.system(size: 13))
          .frame(width: 26, height: 26)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.secondary)
      .accessibilityLabel("设置")
      .accessibilityIdentifier("devpilot.openSettings")
      .help("打开设置")
      .keyboardShortcut(",", modifiers: .command)
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
    .padding(.bottom, 4)
  }

  private var colimaSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 10) {
        ServiceIcon(symbol: "shippingbox", tint: .blue)
        VStack(alignment: .leading, spacing: 4) {
          Text("Colima").font(.system(size: 14, weight: .semibold))
          HStack(spacing: 5) {
            StatusDot(color: colimaColor)
            Text(colimaTitle)
              .accessibilityIdentifier("devpilot.colima.status")
            Text("· default").foregroundStyle(.tertiary)
          }
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        if model.isStartingColima || model.isStoppingColima {
          ProgressView().controlSize(.small)
            .accessibilityLabel(model.isStoppingColima ? "正在停止 Colima" : "正在启动 Colima")
            .accessibilityIdentifier("devpilot.colima.progress")
        } else if model.colimaStatus?.status == .running {
          Button("停止") { model.stopColima() }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.canStopColima)
            .accessibilityLabel("停止 Colima")
            .accessibilityIdentifier("devpilot.colima.stop")
        } else if model.colimaStatus?.status == .stopped {
          Button("启动") { model.startColima() }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.canStartColima)
            .accessibilityLabel("启动 Colima")
            .accessibilityIdentifier("devpilot.colima.start")
        }
        refreshButton(
          busy: model.isRefreshingColima,
          disabled: model.isStartingColima || model.isStoppingColima,
          label: "刷新 Colima 状态", identifier: "devpilot.colima.refresh"
        ) { Task { await model.refreshColima() } }
      }
      HStack {
        CheckedTime(date: model.colimaStatus?.checkedAt)
        Spacer()
        Button {
          showsColimaDetails.toggle()
        } label: {
          HStack(spacing: 3) {
            Text(colimaError == nil ? "详情" : "查看问题")
            Image(systemName: showsColimaDetails ? "chevron.up" : "chevron.down")
              .font(.system(size: 8, weight: .semibold))
          }
          .font(.system(size: 10))
          .foregroundStyle(colimaError == nil ? Color.secondary : Color.orange)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(showsColimaDetails ? "收起 Colima 详情" : "展开 Colima 详情")
        .accessibilityIdentifier("devpilot.colima.details")
      }
      .padding(.leading, 42)
      if let error = colimaError, !showsColimaDetails {
        Text(errorText(error)).font(.system(size: 11)).foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 42)
          .accessibilityIdentifier("devpilot.colima.error")
      }
      if showsColimaDetails {
        VStack(alignment: .leading, spacing: 6) {
          Text("默认 Colima 实例；未创建时可直接启动。")
          if let error = colimaError {
            Text(errorText(error))
              .foregroundStyle(.orange)
              .accessibilityIdentifier("devpilot.colima.error")
          }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 42)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.colima.card")
  }

  private var dshSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        ServiceIcon(symbol: "terminal", tint: .orange)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            Text("dsh").font(.system(size: 14, weight: .semibold))
            Text("外部服务")
              .font(.system(size: 9, weight: .medium))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 5)
              .padding(.vertical, 2)
              .background(.quaternary, in: Capsule())
              .accessibilityIdentifier("devpilot.dsh.external")
          }
          Text("dshweb · localhost:3080")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        dshAction
        refreshButton(
          busy: model.isRefreshingDsh, disabled: dshIsBusy,
          label: "刷新 dsh 状态", identifier: "devpilot.dsh.refresh"
        ) { Task { await model.refreshDsh() } }
      }
      if let error = model.dshOperationError {
        Text(dshErrorText(error)).font(.system(size: 11)).foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("devpilot.dsh.operationError")
      }
      if preferences.configurationErrorMessage != nil {
        Button("请先在设置中保存有效的 dsh 配置", action: onOpenSettings)
          .font(.system(size: 11)).foregroundStyle(.orange)
      }
      HStack(spacing: 0) {
        evidenceColumn(
          "会话", value: checkText(model.dshStatus?.session, present: "已发现"),
          color: checkColor(model.dshStatus?.session), identifier: "devpilot.dsh.session")
        Divider().frame(height: 25)
        evidenceColumn(
          "端口 3080", value: checkText(model.dshStatus?.port, present: "监听中"),
          color: checkColor(model.dshStatus?.port), identifier: "devpilot.dsh.port")
        Divider().frame(height: 25)
        evidenceColumn(
          model.dshStatus?.httpStatus.map { "HTTP \($0)" } ?? "HTTP",
          value: httpTitle, color: httpColor, identifier: "devpilot.dsh.http")
      }
      .padding(.vertical, 10)
      .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
      HStack {
        CheckedTime(date: model.dshStatus?.checkedAt)
        Spacer()
        Button {
          showsDshDetails.toggle()
        } label: {
          HStack(spacing: 3) {
            Text("详情")
            Image(systemName: showsDshDetails ? "chevron.up" : "chevron.down")
              .font(.system(size: 8, weight: .semibold))
          }
          .font(.system(size: 10))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel(showsDshDetails ? "收起 dsh 详情" : "展开 dsh 详情")
        .accessibilityIdentifier("devpilot.dsh.details")
      }
      if showsDshDetails {
        VStack(alignment: .leading, spacing: 6) {
          if let pids = model.dshStatus?.listenerPIDs, !pids.isEmpty {
            Text("监听 PID：" + pids.map(String.init).joined(separator: ", "))
              .textSelection(.enabled)
              .accessibilityIdentifier("devpilot.dsh.pids")
          }
          if let error = model.dshStatus?.httpError {
            Text("HTTP：" + errorText(error)).foregroundStyle(.orange)
          }
          Text("三项检查相互独立。停止前会核对会话与进程，并请你确认；HTTP 响应不代表服务归属。")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.dsh.card")
  }

  @ViewBuilder private var dshAction: some View {
    if dshIsBusy {
      ProgressView().controlSize(.small)
        .accessibilityLabel(
          model.isStartingDsh ? "正在启动 dsh" : (model.isStoppingDsh ? "正在停止 dsh" : "正在核对停止目标")
        )
        .accessibilityIdentifier("devpilot.dsh.progress")
    } else if model.dshStatus?.session == .present && model.dshStatus?.port == .present {
      Button("停止") {
        guard let configuration = try? preferences.dshConfiguration() else {
          onOpenSettings()
          return
        }
        model.prepareDshStop(configuration: configuration)
      }
      .buttonStyle(.bordered).controlSize(.small)
      .disabled(!model.canStopDsh || preferences.configurationErrorMessage != nil)
      .accessibilityLabel("停止 dsh")
      .accessibilityIdentifier("devpilot.dsh.stop")
    } else if model.dshStatus?.session == .absent && model.dshStatus?.port == .absent {
      Button("启动") {
        guard let configuration = try? preferences.dshConfiguration() else {
          onOpenSettings()
          return
        }
        model.startDsh(configuration: configuration)
      }
      .buttonStyle(.bordered).controlSize(.small)
      .disabled(!model.canStartDsh || preferences.configurationErrorMessage != nil)
      .accessibilityLabel("启动 dsh")
      .accessibilityIdentifier("devpilot.dsh.start")
    }
  }

  private var dshIsBusy: Bool {
    model.isStartingDsh || model.isStoppingDsh || model.isPreparingDshStop
  }

  private var stopConfirmationPresented: Binding<Bool> {
    Binding(
      get: { model.pendingDshStop != nil },
      // SwiftUI may dismiss the presentation before invoking the selected button.
      // Only the explicit Cancel/Stop actions consume the model's confirmation.
      set: { _ in })
  }

  private var stopConfirmationMessage: String {
    guard let confirmation = model.pendingDshStop else { return "" }
    let pids = confirmation.listenerPIDs.map(String.init).joined(separator: ", ")
    return
      "会话：\(confirmation.sessionName)\n目录：\(confirmation.workingDirectory)\n监听 PID：\(pids)\n\n将向核验后的会话发送 Ctrl-C，并等待服务退出。确认在 30 秒后失效。"
  }

  private var pollingIdentity: String {
    "\(isMenuVisible)-\(preferences.values.showColima)-\(preferences.values.showDsh)"
  }

  private func dshErrorText(_ error: DshLifecycleError) -> String {
    switch error {
    case .invalidConfiguration: "启动配置无效，请检查设置。"
    case .missingWorkingDirectory: "找不到工作目录，请检查设置。"
    case .missingPatch: "找不到 tmp/fix-connection.patch.yml。"
    case .missingTool: "缺少 tmux、pnpm 或 Node，请检查安装。"
    case .portInUse: "3080 端口已有监听，未启动新的服务。"
    case .sessionAlreadyExists: "dshweb 会话已存在，请刷新状态。"
    case .unsafeSession: "当前会话无法安全停止，请检查会话布局及启动目录。"
    case .identityChanged: "停止目标已变化，请刷新后重新确认。"
    case .confirmationExpired: "停止确认已过期，请重试。"
    case .busy: "已有操作进行中，请稍候。"
    case .queryFailed: "无法确认服务状态，请稍后刷新。"
    case .timedOut: "操作超时，请刷新查看当前状态。"
    case .cancelled: "操作已取消。"
    case .startFailed: "启动未完成，请检查工作目录、依赖和连接补丁。"
    case .stopIncomplete: "服务尚未完全退出，未执行强制终止。"
    case .notRunning: "未发现可停止的服务，请刷新。"
    }
  }

  private var footer: some View {
    VStack(spacing: 0) {
      Divider()
      HStack {
        Label("展开时每 10 秒刷新", systemImage: "arrow.triangle.2.circlepath")
          .font(.system(size: 10))
          .foregroundStyle(.secondary)
        Spacer()
        Button {
          NSApplication.shared.terminate(nil)
        } label: {
          Label("退出", systemImage: "power")
            .font(.system(size: 11))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel("退出 DevPilot")
        .accessibilityIdentifier("devpilot.quit")
        .keyboardShortcut("q")
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 11)
    }
  }

  private func refreshButton(
    busy: Bool, disabled: Bool = false, label: String, identifier: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Group {
        if busy {
          ProgressView().controlSize(.mini)
        } else {
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 12))
        }
      }
      .frame(width: 24, height: 26)
      .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .foregroundStyle(.secondary)
    .disabled(busy || disabled)
    .accessibilityLabel(label)
    .accessibilityIdentifier(identifier)
    .help(label)
  }

  private func evidenceColumn(
    _ title: String, value: String, color: Color, identifier: String
  ) -> some View {
    VStack(spacing: 5) {
      Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
      HStack(spacing: 4) {
        StatusDot(color: color)
        Text(value)
          .font(.system(size: 11, weight: .medium))
          .accessibilityIdentifier(identifier)
      }
    }
    .frame(maxWidth: .infinity)
  }

  private var colimaError: DomainError? {
    model.colimaStartError ?? model.colimaStatus?.error
  }

  private var colimaTitle: String {
    if model.isStartingColima { return "启动中" }
    if model.isStoppingColima { return "停止中" }
    guard let status = model.colimaStatus?.status else { return "等待检查" }
    switch status {
    case .reconciling: return "检查中"
    case .unknown: return "状态未知"
    case .notInstalled: return "未安装"
    case .stopped: return "未运行"
    case .starting: return "启动中"
    case .running: return "运行中"
    case .unhealthy: return "运行异常"
    case .stopping: return "停止中"
    case .failed: return "操作失败"
    case .broken: return "配置异常"
    case .external: return "外部服务"
    case .portConflict: return "端口冲突"
    }
  }

  private var colimaColor: Color {
    if model.isStartingColima || model.isStoppingColima { return .orange }
    switch model.colimaStatus?.status {
    case .running: return .green
    case .failed, .broken, .unhealthy, .portConflict, .unknown: return .orange
    default: return .secondary
    }
  }

  private var httpTitle: String {
    guard let snapshot = model.dshStatus else { return "待检查" }
    if let status = snapshot.httpStatus {
      switch status {
      case 200..<300: return "可访问"
      case 401: return "需认证"
      case 403: return "无权限"
      case 300..<400: return "重定向"
      case 405: return "不支持检查"
      case 400..<500: return "请求异常"
      case 500..<600: return "服务异常"
      default: return "已响应"
      }
    }
    switch snapshot.httpError {
    case .timedOut: return "超时"
    case .cancelled: return "已取消"
    case .queryFailed: return "未响应"
    default: return "未知"
    }
  }

  private var httpColor: Color {
    guard let status = model.dshStatus?.httpStatus else {
      return model.dshStatus == nil ? .secondary : .orange
    }
    return (200..<300).contains(status) ? .green : .orange
  }

  private func checkText(_ state: DshCheckState?, present: String) -> String {
    switch state {
    case .present: present
    case .absent: "未发现"
    case .unknown: "未知"
    case .notInstalled: "缺少工具"
    case nil: "待检查"
    }
  }

  private func checkColor(_ state: DshCheckState?) -> Color {
    switch state {
    case .present: .green
    case .unknown, .notInstalled: .orange
    case .absent, nil: .secondary
    }
  }

  private func errorText(_ error: DomainError) -> String {
    switch error {
    case .notObserved: "尚未取得检查结果"
    case .missingTool: "找不到所需工具，请检查安装路径"
    case .queryFailed: "检查失败，请稍后刷新"
    case .malformedOutput: "无法识别工具返回的状态"
    case .timedOut: "检查或操作超时"
    case .cancelled: "检查或操作已取消"
    case .unsupportedAction: "当前状态不支持此操作"
    case .invalidRequest: "本机运行配置不可用"
    case .ownershipMismatch: "服务归属未确认"
    case .contradictoryEvidence: "检查结果不一致，请刷新"
    }
  }
}

/// MenuBarExtra can retain its SwiftUI content after ordering its window out.
/// Observe the actual window instead of treating view construction as visibility.
private struct MenuWindowVisibility: NSViewRepresentable {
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
