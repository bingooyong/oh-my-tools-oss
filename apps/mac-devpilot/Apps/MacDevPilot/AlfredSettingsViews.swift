import DevPilotCore
import SwiftUI

// MARK: - Settings Pane: File Search (.fileSearch)

struct FileSearchSettingsView: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label("授权搜索目录", systemImage: "doc.text.magnifyingglass")
            .font(.system(size: 13, weight: .semibold))
          Spacer()
          Button("添加授权目录") { coordinator.chooseFileSearchRoot() }
            .accessibilityIdentifier("devpilot.fileSearch.addRoot")
        }
        Text("仅索引你明确选择目录的文件名与元数据，不读取文件内容、不落盘索引、退出 App 自动清空。")
          .font(.caption).foregroundStyle(.secondary)
        Text(verbatim: "强制排除：~/.ssh、~/.aws、~/Library/Keychains、.env*、*.pem、*.key、*.p12、id_rsa*、.npmrc、.netrc。")
          .font(.caption2).foregroundStyle(.secondary)
        Text(coordinator.fileSearchStatusMessage)
          .font(.caption).foregroundStyle(.blue)

        if coordinator.fileSearchStore.requiresRecovery {
          HStack {
            Text("目录授权配置损坏，已进入安全只读状态。")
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
          Text("暂未授权任何目录").font(.subheadline)
          Text("点击右上角「添加授权目录」后，即可在命令面板输入 `/find ` 快速查找文件。")
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
      } else {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(coordinator.rootStates) { root in
            HStack(spacing: 10) {
              Image(systemName: root.status == .permissionDenied ? "exclamationmark.triangle.fill" : "folder.fill")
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

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        Label("全局快捷工作台唤起（类似 Spotlight / Alfred）", systemImage: "command")
          .font(.system(size: 13, weight: .semibold))
        Toggle(
          "启用全局工作台快捷键",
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
          Button("恢复默认快捷键（⌥Space）") { coordinator.resetCorruptHotKeyStorage() }
            .font(.caption)
        }
        Text("在任意应用中按下快捷键即可弹出单输入框工作台，输入 /find、b64、pwd、tr、=、/wf、@bot 或剪贴板关键词快速执行；再次按下或按 Esc 立即收起并归还焦点。")
          .font(.caption).foregroundStyle(.secondary)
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

      VStack(alignment: .leading, spacing: 10) {
        Label("确定性多步工作流模板（/wf <别名> <输入>）", systemImage: "flowchart")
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
              Button("撤销授权") { coordinator.revokeWorkflowPreset(preset) }.font(.caption)
            } else {
              Button("授权") { coordinator.approveWorkflowPreset(preset) }.font(.caption)
            }
            Button("试运行") {
              coordinator.runWorkflowPreset(preset, input: coordinator.workflowTestInput, inHUD: false)
            }
            .font(.caption)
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

      if !coordinator.workflowRunHistory.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Label("本次会话运行记录（仅元数据，上限 20 条）", systemImage: "clock.arrow.circlepath")
            .font(.system(size: 12, weight: .semibold))
          ForEach(coordinator.workflowRunHistory.suffix(6).reversed(), id: \.runID) { record in
            HStack {
              Text(record.status.rawValue).font(.caption.monospaced())
              Text("· \(record.nodeCount) 节点").font(.caption).foregroundStyle(.secondary)
              Spacer()
              Text(record.runID.uuidString.prefix(8)).font(.caption2.monospaced()).foregroundStyle(.secondary)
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
  @State private var authorizedAddressesInput: String = ""
  @State private var streamEnabled: Bool = true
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
        Text("仅允许 HTTPS 地址；文件搜索来源全程留在本地，禁止出站。API Key 仅保存在 macOS Keychain，绝不写入偏好文件。")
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
              Text("授权私网 IP").font(.caption).frame(width: 78, alignment: .trailing)
              TextField("如 10.0.0.5, 192.168.1.20（私网模式必填）", text: $authorizedAddressesInput)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("devpilot.gateway.authorizedAddresses")
            }
          }
          GridRow {
            Text("API Key").font(.caption).frame(width: 78, alignment: .trailing)
            SecureField(
              coordinator.hasStoredGatewayKey ? "已保存在 Keychain（留空保持不变）" : "sk-...（存入系统 Keychain）",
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
            saveAll()
            coordinator.testGatewayAndRefreshModels()
          }
          .disabled(coordinator.isTestingGateway)
          Button("清空对话") { coordinator.clearBotConversation() }
          Spacer()
          Button("清除 Keychain 密钥", role: .destructive) {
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
        Text("默认已支持零配置的 macOS 本机词典（离线 0ms）与上方 OpenAI 兼容网关翻译。如需使用有道智云 `yd ` 命令，可在此显式填入官方 AppKey 与 AppSecret（存 Keychain）。")
          .font(.caption).foregroundStyle(.secondary)
        Toggle("启用有道智云翻译（yd 命令）", isOn: $youdaoEnabled).font(.caption)
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
          GridRow {
            Text("AppKey").font(.caption).frame(width: 78, alignment: .trailing)
            SecureField(
              coordinator.hasStoredYoudaoKeys ? "已保存在 Keychain（留空保持不变）" : "有道应用 ID",
              text: $youdaoAppKeyInput
            )
            .textFieldStyle(.roundedBorder)
          }
          GridRow {
            Text("AppSecret").font(.caption).frame(width: 78, alignment: .trailing)
            SecureField(
              coordinator.hasStoredYoudaoKeys ? "已保存在 Keychain（留空保持不变）" : "有道应用密钥",
              text: $youdaoAppSecretInput
            )
            .textFieldStyle(.roundedBorder)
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
      modelID = s.modelID
      trustClass = s.trustClass
      authorizedAddressesInput = s.authorizedAddresses.joined(separator: ", ")
      streamEnabled = s.streamEnabled
      youdaoEnabled = s.youdaoEnabled
      coordinator.refreshCredentialIndicators()
    }
    .accessibilityIdentifier("devpilot.settings.gateway")
  }

  private func saveAll() {
    var next = coordinator.gatewaySettings
    next.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    next.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    next.trustClass = trustClass
    next.streamEnabled = streamEnabled
    next.youdaoEnabled = youdaoEnabled
    if let host = URL(string: next.baseURL)?.host?.lowercased(), !host.isEmpty {
      next.authorizedHosts = [host]
    }
    if trustClass == .privateGateway {
      var parsed = authorizedAddressesInput
        .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }
      // If the Base URL host itself is already a literal IP and the user left the field empty,
      // explicitly authorize that literal IP host.
      if parsed.isEmpty, let host = URL(string: next.baseURL)?.host?.lowercased(),
        host.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == ":" })
      {
        parsed = [host]
      }
      next.authorizedAddresses = parsed
    } else {
      next.authorizedAddresses = []
    }
    coordinator.saveGatewayConfiguration(
      updated: next,
      newAPIKey: apiKeyInput.isEmpty ? nil : apiKeyInput,
      youdaoAppKey: youdaoAppKeyInput.isEmpty ? nil : youdaoAppKeyInput,
      youdaoAppSecret: youdaoAppSecretInput.isEmpty ? nil : youdaoAppSecretInput)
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
        Text("唤起快捷键").font(.caption)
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
        .disabled(!coordinator.hotKeySettings.enabled)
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
          !coordinator.hotKeySettings.enabled
            || coordinator.hotKeySettings.shortcut == .defaultQuickCommand)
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
    .onChange(of: coordinator.hotKeySettings.enabled) { _, enabled in
      if !enabled { recorder.stop() }
    }
    .onDisappear { recorder.stop() }
  }
}

@MainActor
private final class QuickCommandShortcutRecorderMonitor: ObservableObject {
  @Published var validationError: String?
  private weak var coordinator: AlfredCommandCoordinator?
  private nonisolated(unsafe) var monitor: Any?

  deinit {
    if Thread.isMainThread, let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  func start(coordinator: AlfredCommandCoordinator) {
    stop()
    self.coordinator = coordinator
    validationError = nil
    coordinator.setHotKeyRecording(true)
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
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    coordinator?.setHotKeyRecording(false)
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
    var next = coordinator.hotKeySettings
    next.shortcut = shortcut
    validationError = nil
    stop()
    coordinator.saveHotKeySettings(next)
    return true
  }
}
