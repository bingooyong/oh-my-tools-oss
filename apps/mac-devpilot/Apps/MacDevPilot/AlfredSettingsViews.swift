import Combine
import DevPilotCore
import SwiftUI

// MARK: - Settings Pane: File Search (.fileSearch)

struct FileSearchSettingsView: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        Toggle(
          "启用 /find 文件搜索",
          isOn: Binding(
            get: { coordinator.commandFlags.fileSearchEnabled },
            set: coordinator.setFileSearchEnabled)
        )
        .accessibilityIdentifier("devpilot.fileSearch.enabled")
        HStack {
          Label("搜索范围（应用内允许列表）", systemImage: "doc.text.magnifyingglass")
            .font(.system(size: 13, weight: .semibold))
          Spacer()
          Button("添加搜索目录") { coordinator.chooseFileSearchRoot() }
            .disabled(
              !coordinator.commandFlags.fileSearchEnabled
                || coordinator.fileSearchStore.requiresRecovery
            )
            .accessibilityIdentifier("devpilot.fileSearch.addRoot")
        }
        Text("只索引已添加目录中的文件名和元数据，目录变化会自动刷新。索引只保存在内存中，重启后会重新建立。")
          .font(.caption).foregroundStyle(.secondary)
        FileSearchShortcutRecorderRow(coordinator: coordinator)
          .disabled(
            !coordinator.commandFlags.fileSearchEnabled
              || coordinator.fileSearchHotKeyStore.requiresRecovery)
        if let error = coordinator.fileSearchHotKeyErrorMessage {
          Label(error, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.orange)
        }
        if coordinator.fileSearchHotKeyStore.requiresRecovery {
          Button("恢复默认文件搜索快捷键（⌥`）") {
            coordinator.resetCorruptFileSearchHotKeyStorage()
          }
          .font(.caption)
        }
        Text(
          verbatim:
            "强制排除：~/.ssh、~/.aws、~/Library/Keychains、.env*、*.pem、*.key、*.p12、id_rsa*、.npmrc、.netrc。"
        )
        .font(.caption2).foregroundStyle(.secondary)
        Text(coordinator.fileSearchStatusMessage)
          .font(.caption).foregroundStyle(.blue)

        VStack(alignment: .leading, spacing: 6) {
          Label("系统权限", systemImage: "lock.shield")
            .font(.caption.weight(.semibold))
          Text("完全磁盘访问由 macOS 控制。搜索范围以你添加的目录为准，敏感文件始终排除。")
            .font(.caption2).foregroundStyle(.secondary)
          Button("打开“完全磁盘访问”设置") { coordinator.openFullDiskAccessSettings() }
            .font(.caption)
            .accessibilityIdentifier("devpilot.fileSearch.openFullDiskAccessSettings")
          Text("如果打开的是“隐私与安全”，请再点“完全磁盘访问权限”。")
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.top, 2)

        if coordinator.fileSearchStore.requiresRecovery {
          HStack {
            Text("搜索范围配置损坏，已进入安全只读状态。")
              .font(.caption).foregroundStyle(.orange)
            Spacer()
            Button("重置目录配置") { coordinator.fileSearchStore.resetCorruptStorage() }
          }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))

      if coordinator.rootStates.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "folder.badge.plus").font(.title2).foregroundStyle(.secondary)
          Text("暂未添加搜索目录").font(.subheadline)
          Text("点击右上角「添加搜索目录」后，即可在命令面板输入 `/find ` 快速查找文件。")
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
      } else {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(coordinator.rootStates) { root in
            HStack(spacing: 10) {
              Image(
                systemName: root.status == .permissionDenied
                  ? "exclamationmark.triangle.fill" : "folder.fill"
              )
              .foregroundStyle(root.status == .permissionDenied ? .orange : .accentColor)
              VStack(alignment: .leading, spacing: 2) {
                Text(root.path).font(.system(size: 12, weight: .medium))
                  .lineLimit(1).truncationMode(.middle)
                Text(root.message).font(.caption2).foregroundStyle(.secondary)
              }
              Spacer()
              Button("重建") { coordinator.rebuildFileSearchRoot(id: root.id) }
                .font(.caption)
                .disabled(root.status == .permissionDenied || root.status == .indexing)
              Button("撤销") { coordinator.revokeFileSearchRoot(id: root.id) }
                .font(.caption)
            }
            .padding(10)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
          }
        }
      }
    }
    .accessibilityIdentifier("devpilot.settings.fileSearch")
  }
}

// MARK: - Settings Pane: Workflows & Micro-Tools (.workflow)

struct WorkflowSettingsView: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  var importURLProvider: (() -> URL?)? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        Label("命令工作台", systemImage: "command")
          .font(.system(size: 13, weight: .semibold))
        Toggle(
          "启用工作台全局快捷键",
          isOn: Binding(
            get: { coordinator.hotKeySettings.enabled },
            set: { enabled in
              var next = coordinator.hotKeySettings
              next.enabled = enabled
              coordinator.saveHotKeySettings(next)
            })
        )
        .accessibilityIdentifier("devpilot.quickCommand.hotKeyEnabled")
        QuickCommandShortcutRecorderRow(coordinator: coordinator)
        if let err = coordinator.hotKeyErrorMessage {
          Label(err, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.orange)
        }
        if coordinator.hotKeyStore.requiresRecovery {
          Button("恢复工作台快捷键（\(SmartBreakShortcut.defaultQuickCommand.displayTitle)）") {
            coordinator.resetCorruptHotKeyStorage()
          }
          .font(.caption)
        }
        Text(
          "输入 /find 加空格搜索文件，输入 /wf 加空格运行工作流。首次使用请先开启对应功能。再按一次快捷键或按 Esc 收起工作台。"
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))

      VStack(alignment: .leading, spacing: 10) {
        Toggle(
          "启用 /wf 工作流命令",
          isOn: Binding(
            get: { coordinator.commandFlags.workflowEnabled }, set: coordinator.setWorkflowEnabled)
        )
        .accessibilityIdentifier("devpilot.workflow.enabled")
        AlfredWorkflowEditorView(
          documents: coordinator.workflowDocuments,
          loadError: coordinator.workflowDocumentLoadError,
          isEntryApproved: coordinator.isWorkflowDocumentEntryApproved,
          onImport: coordinator.importWorkflowDocument,
          onSave: coordinator.saveWorkflowDocument,
          onDelete: coordinator.deleteWorkflowDocument,
          onApprove: coordinator.approveWorkflowDocumentEntry,
          onRevoke: coordinator.revokeWorkflowDocumentEntry,
          onTest: coordinator.testWorkflowDocument,
          testStatus: coordinator.workflowDocumentTestStatus,
          transientCandidate: coordinator.workflowTestCandidate,
          onCopyCandidate: coordinator.copyWorkflowTestCandidate,
          onClearTransientCandidate: coordinator.clearWorkflowTestResult,
          isRunningTest: coordinator.isWorkflowDocumentTestRunning,
          onCancelTest: coordinator.cancelWorkflow,
          importURLProvider: importURLProvider
        )
        Label("工作流模板", systemImage: "flowchart")
          .font(.system(size: 13, weight: .semibold))
        TextField("测试输入文本（例如 JSON 或 Base64）", text: $coordinator.workflowTestInput)
          .textFieldStyle(.roundedBorder)
        ForEach(coordinator.workflowPresets) { preset in
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text("/wf \(preset.commandAlias)")
                  .font(.system(size: 11, design: .monospaced))
                  .padding(.horizontal, 6).padding(.vertical, 2)
                  .background(.blue.opacity(0.14), in: Capsule())
                Text(preset.name).font(.system(size: 12, weight: .medium))
              }
              Text(preset.subtitle).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if coordinator.approvedWorkflowIDs.contains(preset.manifest.id) {
              Button("停用") { coordinator.revokeWorkflowPreset(preset) }.font(.caption)
            } else {
              Button("启用") { Task { await coordinator.approveWorkflowPreset(preset) } }.font(
                .caption)
            }
            if coordinator.runningWorkflowID == preset.manifest.id {
              Button("取消") { coordinator.cancelWorkflow() }
            } else {
              Button("试运行") {
                coordinator.runWorkflowPreset(
                  preset, input: coordinator.workflowTestInput, inHUD: false)
              }.disabled(
                coordinator.runningWorkflowID != nil
                  || !coordinator.approvedWorkflowIDs.contains(preset.manifest.id))
            }
          }
          .padding(8)
          .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
        }
        if let status = coordinator.workflowTestStatus {
          Text(status).font(.caption).foregroundStyle(.secondary)
        }
        if !coordinator.workflowTestOutput.isEmpty {
          Text(verbatim: coordinator.workflowTestOutput)
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))

      VStack(alignment: .leading, spacing: 8) {
        Label("开箱内置微工具（零出网，命令面板即时生效）", systemImage: "wrench.and.screwdriver")
          .font(.system(size: 13, weight: .semibold))
        Text("直接在命令面板输入即可边打字边出结果，回车一键复制（密码与 JWT 自动标记 transient/concealed，绝不进入剪贴板历史）：")
          .font(.caption).foregroundStyle(.secondary)
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          toolChip("b64 / b64d", "Base64 编解码")
          toolChip("url / urld", "URL 编解码")
          toolChip("pwd [长度]", "CSPRNG 安全密码生成")
          toolChip("= 表达式", "计算器 & 十六/二进制")
          toolChip("json <文本>", "JSON 美化 / 压缩")
          toolChip("ts [时间戳]", "时间戳与日期互转")
          toolChip("uuid / hash", "UUID v4 & SHA-256/MD5")
          toolChip("tr / yd <词>", "本机词典 + AI/有道翻译")
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))

      if !coordinator.workflowRunHistory.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Label("本次会话运行记录（仅元数据，上限 20 条）", systemImage: "clock.arrow.circlepath")
            .font(.system(size: 12, weight: .semibold))
          ForEach(coordinator.workflowRunHistory.suffix(6).reversed(), id: \.runID) { record in
            HStack {
              Text(record.status.rawValue).font(.caption.monospaced())
              Text("· \(record.nodeCount) 节点").font(.caption).foregroundStyle(.secondary)
              Spacer()
              Text(record.runID.uuidString.prefix(8)).font(.caption2.monospaced()).foregroundStyle(
                .secondary)
            }
          }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
      }
    }
    .accessibilityIdentifier("devpilot.settings.workflow")
  }

  private func toolChip(_ cmd: String, _ desc: String) -> some View {
    HStack(spacing: 6) {
      Text(cmd).font(.system(size: 11, weight: .medium, design: .monospaced))
      Text(desc).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      Spacer()
    }
    .padding(.horizontal, 8).padding(.vertical, 5)
    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
  }
}

// MARK: - Settings Pane: OpenAI-Compatible Gateway & Youdao Translation (.gateway)

struct GatewaySettingsView: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  @State private var baseURL: String = ""
  @State private var modelID: String = ""
  @State private var trustClass: GatewayTrustClass = .unclassified
  @State private var streamEnabled: Bool = true
  @State private var approvedIPs = ""
  @State private var apiKeyInput: String = ""
  @State private var youdaoEnabled: Bool = false
  @State private var youdaoAppKeyInput: String = ""
  @State private var youdaoAppSecretInput: String = ""
  @State private var loaded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 12) {
        Label("OpenAI 兼容网关（用于 @bot 与 AI 翻译）", systemImage: "network.badge.shield.half.filled")
          .font(.system(size: 13, weight: .semibold))
        Text("使用 HTTPS 地址。密钥只保留在本次会话，屏幕休眠、切换用户或退出时清除。")
          .font(.caption).foregroundStyle(.secondary)

        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
          GridRow {
            Text("Base URL").font(.caption).frame(width: 78, alignment: .trailing)
            TextField("https://api.openai.com/v1", text: $baseURL)
              .textFieldStyle(.roundedBorder)
              .accessibilityIdentifier("devpilot.gateway.baseURL")
          }
          GridRow {
            Text("模型 ID").font(.caption).frame(width: 78, alignment: .trailing)
            HStack(spacing: 6) {
              TextField("gpt-4.1-mini / deepseek-chat", text: $modelID)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("devpilot.gateway.modelID")
              if !coordinator.discoveredModels.isEmpty {
                Menu("选用") {
                  ForEach(coordinator.discoveredModels.prefix(25), id: \.self) { m in
                    Button(m) { modelID = m }
                  }
                }
                .frame(width: 64)
              }
            }
          }
          GridRow {
            Text("信任分类").font(.caption).frame(width: 78, alignment: .trailing)
            Picker("", selection: $trustClass) {
              Text("未分类（禁用出站）").tag(GatewayTrustClass.unclassified)
              Text("公网云端 (publicCloud)").tag(GatewayTrustClass.publicCloud)
              Text("私有网关 (privateGateway)").tag(GatewayTrustClass.privateGateway)
              Text("本机端侧 (onDevice)").tag(GatewayTrustClass.onDevice)
            }
            .labelsHidden()
            .frame(maxWidth: 260)
          }
          if trustClass == .privateGateway {
            GridRow {
              Text("允许的 IP").font(.caption).frame(width: 78, alignment: .trailing)
              TextField("多个 IP 用逗号分隔", text: $approvedIPs)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("devpilot.gateway.allowedIPs")
            }
          }
          GridRow {
            Text("API Key").font(.caption).frame(width: 78, alignment: .trailing)
            SecureField(
              coordinator.hasStoredGatewayKey ? "本次会话已设置，留空保留" : "输入本次会话使用的密钥",
              text: $apiKeyInput
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("devpilot.gateway.apiKey")
          }
        }

        Toggle("启用 SSE 流式响应", isOn: $streamEnabled).font(.caption)

        HStack(spacing: 10) {
          Button("保存配置") { saveAll() }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("devpilot.gateway.save")
          Button("测试连接并刷新模型") {
            saveAll(refresh: true)
          }
          .disabled(coordinator.isTestingGateway)
          Button("清空对话") { coordinator.clearBotConversation() }
          Spacer()
          Button("清除会话密钥", role: .destructive) {
            coordinator.clearGatewayCredentials()
          }
          .font(.caption)
        }

        if let msg = coordinator.gatewayStatusMessage {
          Text(msg).font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))

      VStack(alignment: .leading, spacing: 10) {
        Label("可选：有道智云翻译 API（v3 SHA-256 HTTPS）", systemImage: "character.book.closed")
          .font(.system(size: 13, weight: .semibold))
        Text("使用 yd 命令前，请填写本次会话的 AppKey 与 AppSecret。")
          .font(.caption).foregroundStyle(.secondary)
        Toggle("启用有道智云翻译（yd 命令）", isOn: $youdaoEnabled).font(.caption)
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
          GridRow {
            Text("AppKey").font(.caption).frame(width: 78, alignment: .trailing)
            SecureField(
              coordinator.hasStoredYoudaoKeys ? "本次会话已设置，留空保留" : "有道应用 ID",
              text: $youdaoAppKeyInput
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("devpilot.gateway.youdaoAppKey")
          }
          GridRow {
            Text("AppSecret").font(.caption).frame(width: 78, alignment: .trailing)
            SecureField(
              coordinator.hasStoredYoudaoKeys ? "本次会话已设置，留空保留" : "有道应用密钥",
              text: $youdaoAppSecretInput
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("devpilot.gateway.youdaoAppSecret")
          }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      let s = coordinator.gatewaySettings
      baseURL = s.baseURL
      approvedIPs = s.authorizedAddresses.joined(separator: ", ")
      modelID = s.modelID
      trustClass = s.trustClass
      streamEnabled = s.streamEnabled
      youdaoEnabled = s.youdaoEnabled
      coordinator.refreshCredentialIndicators()
    }
    .onChange(of: baseURL) { _, value in
      guard value != coordinator.gatewaySettings.baseURL else { return }
      apiKeyInput = ""
      approvedIPs = ""
    }
    .onReceive(coordinator.gatewayCredentialsCleared) { clearCredentialDrafts() }
    .onDisappear { clearCredentialDrafts() }
    .accessibilityIdentifier("devpilot.settings.gateway")
  }

  private func saveAll(refresh: Bool = false) {
    var next = coordinator.gatewaySettings
    next.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    next.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    next.trustClass = trustClass
    next.streamEnabled = streamEnabled
    next.youdaoEnabled = youdaoEnabled
    next.authorizedHosts = URL(string: next.baseURL)?.host.map { [$0.lowercased()] } ?? []
    next.authorizedAddresses =
      trustClass == .privateGateway
      ? approvedIPs.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { $0.lowercased() }
      : []
    guard
      coordinator.saveGatewayConfiguration(
        updated: next,
        newAPIKey: apiKeyInput.isEmpty ? nil : apiKeyInput,
        youdaoAppKey: youdaoAppKeyInput.isEmpty ? nil : youdaoAppKeyInput,
        youdaoAppSecret: youdaoAppSecretInput.isEmpty ? nil : youdaoAppSecretInput)
    else { return }
    if refresh { coordinator.testGatewayAndRefreshModels() }
    clearCredentialDrafts()
  }

  private func clearCredentialDrafts() {
    apiKeyInput = ""
    youdaoAppKeyInput = ""
    youdaoAppSecretInput = ""
  }
}

// MARK: - Quick Command Workbench Global Hotkey Recorder

private struct QuickCommandShortcutRecorderRow: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  @StateObject private var recorder = QuickCommandShortcutRecorderMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Text("工作台快捷键").font(.caption)
        Text(coordinator.hotKeySettings.shortcut.displayTitle)
          .font(.system(.callout, design: .monospaced))
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
          .accessibilityIdentifier("devpilot.quickCommand.shortcutBadge")
        Button(coordinator.isRecordingHotKey ? "按 Esc 取消" : "录制快捷键") {
          if coordinator.isRecordingHotKey {
            recorder.stop()
          } else {
            recorder.start(coordinator: coordinator)
          }
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(coordinator.hotKeyStore.requiresRecovery)
        .accessibilityIdentifier("devpilot.quickCommand.recordShortcut")
        Button("恢复默认") {
          recorder.stop()
          var next = coordinator.hotKeySettings
          next.shortcut = .defaultQuickCommand
          recorder.validationError = nil
          coordinator.saveHotKeySettings(next)
        }
        .buttonStyle(.borderless).font(.caption)
        .disabled(
          coordinator.hotKeyStore.requiresRecovery
            || (coordinator.hotKeySettings.shortcut == .defaultQuickCommand
              && (coordinator.isHotKeyRegistered || !coordinator.hotKeySettings.enabled))
        )
        .accessibilityIdentifier("devpilot.quickCommand.resetShortcut")
        Spacer(minLength: 8)
        Button("立即唤起工作台") {
          recorder.stop()
          coordinator.onToggleQuickCommand?()
        }
        .buttonStyle(.bordered).controlSize(.small)
      }
      if let validationError = recorder.validationError {
        Text(validationError).font(.caption).foregroundStyle(.orange)
      }
    }
    .onChange(of: coordinator.hotKeySettings.enabled) { _, _ in recorder.stop() }
    .onDisappear { recorder.stop() }
  }
}

private struct FileSearchShortcutRecorderRow: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  @StateObject private var recorder = QuickCommandShortcutRecorderMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Text("文件搜索快捷键").font(.caption)
        Text(coordinator.fileSearchHotKeySettings.shortcut.displayTitle)
          .font(.system(.callout, design: .monospaced))
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
          .accessibilityIdentifier("devpilot.fileSearch.shortcutBadge")
        Button(coordinator.isFileSearchHotKeyRecording ? "按 Esc 取消" : "录制快捷键") {
          if coordinator.isFileSearchHotKeyRecording {
            recorder.stop()
          } else {
            recorder.start(coordinator: coordinator, fileSearch: true)
          }
        }
        .buttonStyle(.bordered).controlSize(.small)
        .accessibilityIdentifier("devpilot.fileSearch.recordShortcut")
        Button("恢复默认") {
          recorder.stop()
          var next = coordinator.fileSearchHotKeySettings
          next.shortcut = .defaultFileSearch
          recorder.validationError = nil
          coordinator.saveFileSearchHotKeySettings(next)
        }
        .buttonStyle(.borderless).font(.caption)
        .disabled(coordinator.fileSearchHotKeySettings.shortcut == .defaultFileSearch)
        .accessibilityIdentifier("devpilot.fileSearch.resetShortcut")
      }
      Toggle(
        "启用独立文件搜索快捷键",
        isOn: Binding(
          get: { coordinator.fileSearchHotKeySettings.enabled },
          set: { enabled in
            var next = coordinator.fileSearchHotKeySettings
            next.enabled = enabled
            coordinator.saveFileSearchHotKeySettings(next)
          })
      )
      .accessibilityIdentifier("devpilot.fileSearch.hotKeyEnabled")
      if let validationError = recorder.validationError {
        Text(validationError).font(.caption).foregroundStyle(.orange)
      }
      Text(
        coordinator.commandFlags.fileSearchEnabled
          ? "启用快捷键后，可直接输入文件名搜索。默认按 Option 和波浪线所在的键，无需按 Shift。"
          : "先启用 /find 文件搜索，再使用独立快捷键。"
      )
      .font(.caption2).foregroundStyle(.secondary)
    }
    .onChange(of: coordinator.commandFlags.fileSearchEnabled) { _, _ in recorder.stop() }
    .onChange(of: coordinator.fileSearchHotKeySettings.enabled) { _, _ in recorder.stop() }
    .onDisappear { recorder.stop() }
  }
}

@MainActor
private final class QuickCommandShortcutRecorderMonitor: ObservableObject {
  @Published var validationError: String?
  private weak var coordinator: AlfredCommandCoordinator?
  private var recordingFileSearch = false
  private var resignObserver: AnyCancellable?
  private nonisolated(unsafe) var monitor: Any?

  deinit {
    if Thread.isMainThread, let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  func start(coordinator: AlfredCommandCoordinator, fileSearch: Bool = false) {
    stop()
    self.coordinator = coordinator
    recordingFileSearch = fileSearch
    validationError = nil
    coordinator.setHotKeyRecording(!fileSearch)
    coordinator.setFileSearchHotKeyRecording(fileSearch)
    if let window = NSApp.keyWindow {
      resignObserver = NotificationCenter.default.publisher(
        for: NSWindow.didResignKeyNotification, object: window
      ).sink { [weak self] _ in self?.stop() }
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard Thread.isMainThread else { return event }
      let keyCode = event.keyCode
      let rawFlags = event.modifierFlags.rawValue
      let consumed = MainActor.assumeIsolated {
        self?.handle(keyCode: keyCode, modifierFlagsRaw: rawFlags) ?? false
      }
      return consumed ? nil : event
    }
  }

  func stop() {
    resignObserver = nil
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    coordinator?.setHotKeyRecording(false)
    coordinator?.setFileSearchHotKeyRecording(false)
    recordingFileSearch = false
    coordinator = nil
  }

  private func handle(keyCode: UInt16, modifierFlagsRaw: UInt) -> Bool {
    if keyCode == 53 {
      validationError = nil
      stop()
      return true
    }
    let flags = NSEvent.ModifierFlags(rawValue: modifierFlagsRaw)
    let shortcut = SmartBreakShortcut(
      keyCode: keyCode,
      command: flags.contains(.command),
      shift: flags.contains(.shift),
      option: flags.contains(.option),
      control: flags.contains(.control))
    do {
      try shortcut.validate()
    } catch {
      validationError = "快捷键需包含 ⌘ / ⌃ / ⌥ 修饰键，且不能是系统保留组合（如单独 ⌘Space / ⌘Q）。"
      return true
    }
    guard let coordinator else {
      stop()
      return true
    }
    let isFileSearch = recordingFileSearch
    validationError = nil
    stop()
    if isFileSearch {
      var next = coordinator.fileSearchHotKeySettings
      next.shortcut = shortcut
      coordinator.saveFileSearchHotKeySettings(next)
    } else {
      var next = coordinator.hotKeySettings
      next.shortcut = shortcut
      coordinator.saveHotKeySettings(next)
    }
    return true
  }
}
