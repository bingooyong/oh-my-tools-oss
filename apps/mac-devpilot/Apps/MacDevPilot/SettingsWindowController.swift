import AppKit
import DevPilotCore
import ServiceManagement
import SwiftUI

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
        try await service.unregister()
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
final class SettingsWindowController: NSWindowController {
  private let preferences: MaintenancePreferencesStore
  private let login: LoginItemModel

  init(preferences: MaintenancePreferencesStore, login: LoginItemModel) {
    self.preferences = preferences
    self.login = login
    super.init(window: nil)
  }

  required init?(coder: NSCoder) { return nil }

  func showSettings() {
    login.refresh()
    if window == nil {
      let settingsWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 580, height: 620),
        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
      settingsWindow.title = "DevPilot 设置"
      settingsWindow.identifier = NSUserInterfaceItemIdentifier("devpilot.settingsWindow")
      settingsWindow.isReleasedWhenClosed = false
      settingsWindow.hidesOnDeactivate = false
      settingsWindow.contentView = NSHostingView(
        rootView: SettingsView(preferences: preferences, login: login))
      settingsWindow.center()
      window = settingsWindow
    }
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
    // Settings is an explicit user action. Cooperative activate() can leave an
    // accessory App's visible window behind the currently active application.
    NSApplication.shared.activate(ignoringOtherApps: true)
  }
}

enum SettingsPane: String, CaseIterable, Identifiable {
  case general = "通用"
  case dsh = "dsh 启动"
  var id: Self { self }
}

/// The same view is used by the retained native window and isolated preview harness.
struct SettingsView: View {
  @ObservedObject var preferences: MaintenancePreferencesStore
  @ObservedObject var login: LoginItemModel
  @State private var pane: SettingsPane
  @State private var draftDirectory: String
  @State private var draftSkipBuild: Bool
  @State private var copied = false
  @State private var saveMessage: String?
  @State private var saveFailed = false

  init(
    preferences: MaintenancePreferencesStore, login: LoginItemModel,
    initialPane: SettingsPane = .general
  ) {
    self.preferences = preferences
    self.login = login
    _pane = State(initialValue: initialPane)
    _draftDirectory = State(initialValue: preferences.values.dshWorkingDirectory)
    _draftSkipBuild = State(initialValue: preferences.values.dshSkipBuild)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 12) {
        ServiceIcon(symbol: "slider.horizontal.3", tint: .blue)
        VStack(alignment: .leading, spacing: 4) {
          Text("DevPilot 设置").font(.system(size: 18, weight: .semibold))
          Text("选择显示内容，按需启动本机服务。")
            .font(.system(size: 12)).foregroundStyle(.secondary)
        }
      }
      Picker("设置分类", selection: $pane) {
        ForEach(SettingsPane.allCases) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("devpilot.settings.pane")
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if pane == .general {
            generalSettings
          } else {
            dshSettings
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
      }
      Divider()
      HStack {
        Text(pane == .general ? "偏好即时保存；自启开关下次启动 App 时生效。" : "目录与构建选项需点击保存。")
        Spacer()
        Text("DevPilot")
      }
      .font(.system(size: 10)).foregroundStyle(.secondary)
    }
    .padding(24)
    .frame(width: 580, height: 620)
    .background(Color(nsColor: .windowBackgroundColor))
    .onChange(of: draftDirectory) { clearSaveFeedback() }
    .onChange(of: draftSkipBuild) { clearSaveFeedback() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in login.refresh()
    }
    .accessibilityIdentifier("devpilot.settings")
  }

  private var generalSettings: some View {
    Group {
      settingsSection("登录启动", symbol: "power") {
        Toggle(isOn: loginEnabled) {
          VStack(alignment: .leading, spacing: 3) {
            Text("登录后启动 DevPilot")
            Text(loginStatusText).font(.caption).foregroundStyle(.secondary)
          }
        }
        .toggleStyle(.switch)
        .disabled(login.isUpdating || login.status == .requiresApproval)
        .accessibilityIdentifier("devpilot.settings.launchAtLogin")
        if login.status == .requiresApproval {
          Button("取消登录启动") { Task { await login.setEnabled(false) } }
            .font(.caption)
            .disabled(login.isUpdating)
            .accessibilityIdentifier("devpilot.settings.cancelPendingLogin")
        }
        if login.isUpdating {
          ProgressView().controlSize(.small).accessibilityLabel("正在更新登录项")
        }
        if let message = login.errorMessage {
          Text(message).font(.caption).foregroundStyle(.orange)
            .accessibilityIdentifier("devpilot.settings.loginError")
        }
        if login.status == .requiresApproval || login.status == .notFound
          || login.errorMessage != nil
        {
          Button("打开系统登录项设置") { login.openSystemSettings() }
            .font(.caption)
            .accessibilityIdentifier("devpilot.settings.systemLoginItems")
        }
      }
      settingsSection("菜单显示", symbol: "menubar.rectangle") {
        Toggle("Colima", isOn: $preferences.values.showColima)
          .accessibilityIdentifier("devpilot.settings.showColima")
        Toggle("dsh", isOn: $preferences.values.showDsh)
          .accessibilityIdentifier("devpilot.settings.showDsh")
        Text("隐藏组件不会停止服务，也不会改变自启选项。")
          .font(.caption).foregroundStyle(.secondary)
      }
      settingsSection("随 DevPilot 启动", symbol: "play.circle") {
        Toggle("自动启动 Colima", isOn: $preferences.values.autoStartColima)
          .accessibilityIdentifier("devpilot.settings.autoStartColima")
        Toggle("自动启动 dsh", isOn: $preferences.values.autoStartDsh)
          .disabled(preferences.configurationErrorMessage != nil)
          .accessibilityIdentifier("devpilot.settings.autoStartDsh")
        Text("下次打开 App 时执行一次；已经运行的服务会跳过。退出 App 不停止服务。")
          .font(.caption).foregroundStyle(.secondary)
        if let message = preferences.configurationErrorMessage {
          Text(message).font(.caption).foregroundStyle(.orange)
          Button("检查 dsh 配置") { pane = .dsh }.font(.caption)
        }
      }
    }
    .toggleStyle(.switch)
  }

  private var dshSettings: some View {
    Group {
      settingsSection("启动配置", symbol: "terminal") {
        Text("工作目录").font(.system(size: 12, weight: .medium))
        TextField("项目的绝对路径", text: $draftDirectory)
          .textFieldStyle(.roundedBorder)
          .accessibilityLabel("dsh 工作目录")
          .accessibilityIdentifier("devpilot.settings.dshDirectory")
        Toggle("跳过构建（--skip-build）", isOn: $draftSkipBuild)
          .accessibilityIdentifier("devpilot.settings.skipBuild")
        Text("修改 dsh 源码后请关闭此选项；补丁固定为目录下的 tmp/fix-connection.patch.yml。")
          .font(.caption).foregroundStyle(.secondary)
        HStack {
          if let saveMessage {
            Text(saveMessage).font(.caption)
              .foregroundStyle(saveFailed ? Color.orange : Color.secondary)
              .accessibilityIdentifier("devpilot.settings.saveResult")
          }
          Spacer()
          Button("保存配置", action: saveConfiguration)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!hasUnsavedChanges)
            .accessibilityIdentifier("devpilot.settings.saveDsh")
        }
      }
      settingsSection("前台启动命令", symbol: "chevron.left.forwardslash.chevron.right") {
        HStack {
          Text("使用已保存的配置").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button(action: copyCommand) {
            Label(copied ? "已复制" : "复制命令", systemImage: copied ? "checkmark" : "doc.on.doc")
          }
          .controlSize(.small)
          .disabled(command == nil)
          .accessibilityIdentifier("devpilot.settings.copyRecipe")
        }
        if let command {
          Text(command)
            .font(.system(size: 11, design: .monospaced))
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("devpilot.settings.dshRecipe")
        } else {
          Text("请先保存有效的工作目录。")
            .font(.caption).foregroundStyle(.orange)
        }
        Text("启动时清除旧 PNPM_HOME，关闭依赖预检查，并应用连接补丁。")
          .font(.caption).foregroundStyle(.secondary)
      }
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

  private var hasUnsavedChanges: Bool {
    draftDirectory != preferences.values.dshWorkingDirectory
      || draftSkipBuild != preferences.values.dshSkipBuild
      || preferences.configurationErrorMessage != nil
  }

  private var command: String? {
    guard preferences.configurationErrorMessage == nil else { return nil }
    return try? DshLaunchRecipe.foregroundCommand(
      workingDirectory: preferences.values.dshWorkingDirectory,
      skipBuild: preferences.values.dshSkipBuild)
  }

  private func saveConfiguration() {
    do {
      try preferences.saveDshConfiguration(
        workingDirectory: draftDirectory, skipBuild: draftSkipBuild)
      draftDirectory = preferences.values.dshWorkingDirectory
      saveFailed = false
      saveMessage = "已保存"
      copied = false
    } catch {
      saveFailed = true
      saveMessage = "目录无效。请使用不含控制字符、分号或 tmux 表达式的绝对路径。"
    }
  }

  private func copyCommand() {
    guard let command else { return }
    NSPasteboard.general.clearContents()
    copied = NSPasteboard.general.setString(command, forType: .string)
  }

  private func clearSaveFeedback() {
    copied = false
    if hasUnsavedChanges { saveMessage = nil }
  }

  private func settingsSection<Content: View>(
    _ title: String, symbol: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(title, systemImage: symbol)
        .font(.system(size: 12, weight: .semibold))
      content()
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }
}
