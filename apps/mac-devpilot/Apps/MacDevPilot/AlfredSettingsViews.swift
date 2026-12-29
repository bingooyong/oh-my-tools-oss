import Combine
import DevPilotCore
import SwiftUI

private struct AlfredSettingsTitle: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String
  let subtitle: String
  let symbol: String
  let colors: [Color]

  var body: some View {
    HStack(spacing: 18) {
      Image(systemName: symbol)
        .font(.system(size: 23, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 52, height: 52)
        .background {
          RoundedRectangle(cornerRadius: 13)
            .fill(
              LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 26, weight: .semibold)).accessibilityAddTraits(.isHeader)
        Text(subtitle).font(.system(size: 13)).foregroundStyle(palette.sub)
      }
    }
  }
}

private struct AlfredSettingsCard<Content: View>: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String
  var titleSpacing: CGFloat = 16
  var rowSpacing: CGFloat = 0
  var verticalInset: CGFloat = 12
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: titleSpacing) {
      Text(title).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading, spacing: rowSpacing, content: content)
        .padding(.horizontal, 20)
        .padding(.vertical, verticalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
          RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator, lineWidth: 1)
            .allowsHitTesting(false)
        }
    }
  }
}

// MARK: - Settings Pane: File Search (.fileSearch)

struct FileSearchSettingsView: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var coordinator: AlfredCommandCoordinator
  @ObservedObject private var store: FileSearchPreferencesStore
  @State private var customText = ""
  @State private var typeError: String?
  @State private var showSuggestions = true
  @State private var showTypes = true

  init(coordinator: AlfredCommandCoordinator) {
    self.coordinator = coordinator
    self.store = coordinator.fileSearchStore
    _customText = State(initialValue: coordinator.fileSearchStore.types.customText)
  }

  private let folderColors = [
    Color(red: 0.294, green: 0.655, blue: 1), Color(red: 0.125, green: 0.306, blue: 0.871),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      AlfredSettingsTitle(
        title: "文件", subtitle: "管理本地文件搜索范围与目录授权。",
        symbol: "folder", colors: folderColors)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 26) {
          searchScope.frame(minWidth: 450, idealWidth: 590, maxWidth: .infinity)
          searchHelp.frame(width: 356)
        }
        VStack(alignment: .leading, spacing: 24) {
          searchScope
          searchHelp
        }
      }
    }
    .frame(maxWidth: 996, alignment: .leading)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityIdentifier("devpilot.settings.fileSearch")
  }

  private var searchScope: some View {
    VStack(alignment: .leading, spacing: 34) {
      AlfredSettingsCard(title: "搜索范围", titleSpacing: 19, verticalInset: 0) {
        HStack {
          settingsLabel("启用文件搜索", detail: "输入 find 或 /find 后按空格或回车。", symbol: "magnifyingglass")
          Spacer()
          Toggle(
            "启用 /find 文件搜索",
            isOn: Binding(
              get: { coordinator.commandFlags.fileSearchEnabled },
              set: { coordinator.setFileSearchEnabled($0) })
          )
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
          .accessibilityIdentifier("devpilot.fileSearch.enabled")
        }
        .frame(minHeight: 90)

        Divider()
        HStack(spacing: 8) {
          settingsLabel("授权目录", detail: "仅索引已添加目录的文件名与元数据。", symbol: "folder")
          Spacer(minLength: 4)
          Button {
            coordinator.chooseFileSearchRoot()
          } label: {
            Label("添加搜索目录", systemImage: "plus")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(
            !coordinator.commandFlags.fileSearchEnabled
              || coordinator.fileSearchStore.requiresRecovery
          )
          .accessibilityIdentifier("devpilot.fileSearch.addRoot")
        }
        .frame(minHeight: 90)

        Divider()
        DisclosureGroup("常用目录", isExpanded: $showSuggestions) {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
            ForEach(AlfredCommandCoordinator.SuggestedRoot.allCases, id: \.rawValue) { suggestion in
              let url = suggestion.url
              let added = store.roots.contains { $0.normalizedPath == url?.path }
              Button {
                coordinator.chooseFileSearchRoot(startingAt: url)
              } label: {
                Label(
                  added ? "\(suggestion.title) · 已添加" : suggestion.title,
                  systemImage: added ? "checkmark.circle" : "folder.badge.plus"
                )
                .frame(maxWidth: .infinity, minHeight: 24)
              }
              .buttonStyle(DevPilotButtonStyle())
              .disabled(
                added || url == nil || !coordinator.commandFlags.fileSearchEnabled
                  || store.requiresRecovery
              )
              .accessibilityIdentifier("devpilot.fileSearch.suggest.\(suggestion.rawValue)")
            }
          }.padding(.vertical, 8)
        }.padding(.vertical, 14)
          .accessibilityIdentifier("devpilot.fileSearch.suggestions")

        if coordinator.fileSearchStore.requiresRecovery {
          Label("搜索范围配置损坏，已进入安全只读状态。", systemImage: "exclamationmark.triangle")
            .font(.system(size: 12)).foregroundStyle(palette.warning)
          Button("重置目录配置") { coordinator.resetFileSearchRoots() }
            .buttonStyle(DevPilotButtonStyle())
        }

        if coordinator.rootStates.isEmpty {
          Text("暂未添加搜索目录")
            .font(.system(size: 13)).foregroundStyle(palette.muted)
            .frame(maxWidth: .infinity, minHeight: 34)
        } else {
          ForEach(coordinator.rootStates) { root in
            Divider()
            HStack(spacing: 10) {
              let displayName = URL(fileURLWithPath: root.path).lastPathComponent
              VStack(alignment: .leading, spacing: 0) {
                settingsLabel(
                  displayName, detail: root.message,
                  symbol: root.status == .permissionDenied ? "exclamationmark.triangle" : "folder"
                )
                Text(verbatim: root.path)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(palette.muted)
                  .lineLimit(1)
                  .truncationMode(.middle)
                  .padding(.leading, 42)
              }
              .help(root.path)
              Spacer(minLength: 4)
              if root.status == .permissionDenied {
                Button("重新选择") { coordinator.chooseFileSearchRoot(replacing: root.id) }
                  .buttonStyle(DevPilotButtonStyle())
                  .accessibilityIdentifier("devpilot.fileSearch.reauthorize.\(root.id)")
              } else {
                Button("重建") { coordinator.rebuildFileSearchRoot(id: root.id) }
                  .buttonStyle(DevPilotButtonStyle())
                  .disabled(root.status == .indexing)
              }
              Button("撤销") { coordinator.revokeFileSearchRoot(id: root.id) }
                .buttonStyle(DevPilotButtonStyle())
            }
            .frame(minHeight: 90)
          }
        }

        Divider()
        VStack(alignment: .leading, spacing: 0) {
          settingsLabel(
            "访问范围", detail: "目录变化会自动刷新。索引只保存在内存中，重启后重新建立。",
            symbol: "lock.shield")
          Text(coordinator.fileSearchStatusMessage)
            .font(.system(size: 12)).foregroundStyle(palette.accent)
            .padding(.leading, 42)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 91)
      }

      DevPilotSection(title: "文件搜索快捷键") {
        FileSearchShortcutRecorderRow(coordinator: coordinator)
          .disabled(
            !coordinator.commandFlags.fileSearchEnabled
              || coordinator.fileSearchHotKeyStore.requiresRecovery)
        if let error = coordinator.fileSearchHotKeyErrorMessage {
          Label(error, systemImage: "exclamationmark.triangle")
            .font(.system(size: 12)).foregroundStyle(palette.warning)
        }
        if coordinator.fileSearchHotKeyStore.requiresRecovery {
          Button("恢复默认文件搜索快捷键（⌥\u{0060}）") {
            coordinator.resetCorruptFileSearchHotKeyStorage()
          }
          .buttonStyle(DevPilotButtonStyle())
        }
      }
    }
  }

  private var searchHelp: some View {
    VStack(alignment: .leading, spacing: 34) {
      AlfredSettingsCard(title: "文档类型", rowSpacing: 12) {
        if store.typesRequireRecovery {
          Text("类型配置无法读取，文件查询已暂停。").foregroundStyle(palette.warning)
          Button("重置类型配置") { resetTypes() }
            .accessibilityIdentifier("devpilot.fileSearch.resetCorruptTypes")
        } else {
          DisclosureGroup(isExpanded: $showTypes) {
            ForEach(FileSearchTypeGroup.allCases, id: \.rawValue) { group in
              let suffixes =
                group == .extensionless
                ? "如 README、Makefile" : group.extensions.joined(separator: "、")
              Toggle(isOn: groupBinding(group)) {
                VStack(alignment: .leading, spacing: 3) {
                  Text(group.title).fontWeight(.medium)
                  Text(suffixes).font(.system(size: 12)).foregroundStyle(palette.sub)
                    .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
              }
              .toggleStyle(.checkbox)
              .padding(.vertical, 5)
              .accessibilityIdentifier("devpilot.fileSearch.types.\(group.rawValue)")
            }
            Divider()
            Text("自定义扩展名").frame(maxWidth: .infinity, alignment: .leading)
            HStack {
              TextField("例如 md, fig, log", text: $customText)
                .accessibilityLabel("自定义扩展名")
                .accessibilityIdentifier("devpilot.fileSearch.customTypes")
                .onSubmit { applyCustomTypes() }
              Button("应用") { applyCustomTypes() }
                .disabled(customText == store.types.customText)
                .accessibilityIdentifier("devpilot.fileSearch.applyTypes")
            }
            if let typeError { Text(typeError).foregroundStyle(palette.warning) }
            Button("恢复全部类型") { resetTypes() }
              .accessibilityIdentifier("devpilot.fileSearch.resetTypes")
          } label: {
            Text(store.types.summary).fontWeight(.semibold)
              .fixedSize(horizontal: false, vertical: true)
          }.accessibilityIdentifier("devpilot.fileSearch.types")
          Text("可多选。未选择分组且自定义为空时，搜索全部类型。")
            .font(.system(size: 12)).foregroundStyle(palette.sub)
        }
      }
      DevPilotSection(title: "快速查找") {
        Text("输入 /find 报告 搜索文件名，输入 / 浏览目录。选中结果后按 ↩ 打开，⌘↩ 在 Finder 中显示。")
          .font(.system(size: 13)).foregroundStyle(palette.sub)
        if let open = coordinator.onToggleFileSearch {
          Button("打开文件搜索", action: open)
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .disabled(!coordinator.commandFlags.fileSearchEnabled)
            .accessibilityIdentifier("devpilot.fileSearch.open")
        }
      }
      DevPilotSection(title: "系统权限") {
        Text("完全磁盘访问由 macOS 控制。搜索范围以你添加的目录为准，敏感文件始终排除。")
          .font(.system(size: 12)).foregroundStyle(palette.sub)
        Button("打开“完全磁盘访问”设置") { coordinator.openFullDiskAccessSettings() }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.fileSearch.openFullDiskAccessSettings")
        Text("如果打开的是“隐私与安全”，请再点“完全磁盘访问权限”。")
          .font(.system(size: 12)).foregroundStyle(palette.muted)
        Text(
          verbatim:
            "强制排除：~/.ssh、~/.aws、~/Library/Keychains、.env*、*.pem、*.key、*.p12、id_rsa*、.npmrc、.netrc。"
        )
        .font(.system(size: 12)).foregroundStyle(palette.muted)
      }
    }
  }

  private func groupBinding(_ group: FileSearchTypeGroup) -> Binding<Bool> {
    Binding(
      get: { store.types.groups.contains(group) },
      set: { enabled in
        var types = store.types
        if enabled { types.groups.insert(group) } else { types.groups.remove(group) }
        do { try coordinator.saveFileTypes(types) } catch { typeError = "无法保存文档类型。" }
      })
  }

  private func applyCustomTypes() {
    do {
      let types = try FileSearchTypePreferences(groups: store.types.groups, customText: customText)
      try coordinator.saveFileTypes(types)
      customText = types.customText
      typeError = nil
    } catch {
      typeError = "用逗号或空格分隔，最多 32 项，每项最多 32 字节。请输入单个扩展名，如 pdf。"
    }
  }

  private func resetTypes() {
    coordinator.resetFileTypes()
    customText = ""
    typeError = nil
  }

  private func settingsLabel(_ title: String, detail: String, symbol: String) -> some View {
    HStack(spacing: 22) {
      Image(systemName: symbol)
        .font(.system(size: 16))
        .frame(width: 20)
        .foregroundStyle(palette.accent)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
        Text(detail).font(.system(size: 13)).foregroundStyle(palette.sub)
      }
    }
    .padding(.vertical, 7)
  }
}

// MARK: - Settings Pane: Workflows & Micro-Tools (.workflow)

struct WorkflowSettingsView: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  var importURLProvider: (() -> URL?)? = nil
  var initialEditorStore: WorkflowEditorStore? = nil

  var body: some View {
    AlfredWorkflowEditorView(
      documents: coordinator.workflowDocuments,
      loadError: coordinator.workflowDocumentLoadError,
      hotKeyErrors: coordinator.workflowHotKeyErrors,
      onHotKeyRecording: coordinator.setHotKeyRecording,
      isEntryApproved: coordinator.isWorkflowDocumentEntryApproved,
      isEntryRemembered: coordinator.isWorkflowDocumentEntryRemembered,
      authorizationChanges: coordinator.$approvedDocumentEntries.dropFirst().map { _ in () }
        .receive(on: RunLoop.main)
        .eraseToAnyPublisher(),
      onImport: coordinator.importWorkflowDocument,
      onSave: coordinator.saveWorkflowDocument,
      onDelete: coordinator.deleteWorkflowDocument,
      onApprove: coordinator.approveWorkflowDocumentEntry,
      onRemember: coordinator.rememberWorkflowDocumentEntry,
      onRememberEntries: { documents, ids in
        try await coordinator.rememberWorkflowEntries(documents, reviewedIDs: ids)
      },
      onRevoke: coordinator.revokeWorkflowDocumentEntry,
      onTest: coordinator.testWorkflowDocument,
      testStatus: coordinator.workflowDocumentTestStatus,
      transientCandidate: coordinator.workflowTestCandidate,
      onCopyCandidate: coordinator.copyWorkflowTestCandidate,
      onClearTransientCandidate: coordinator.clearWorkflowTestResult,
      isRunningTest: coordinator.isWorkflowDocumentTestRunning,
      onCancelTest: coordinator.cancelWorkflow,
      importURLProvider: importURLProvider,
      auxiliarySettings: AnyView(WorkflowUtilitiesButton(coordinator: coordinator)),
      initialStore: initialEditorStore
    )
    .accessibilityIdentifier("devpilot.settings.workflow")
  }
}

private struct WorkflowUtilitiesButton: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  @State private var showsUtilities = false

  var body: some View {
    Button {
      showsUtilities.toggle()
    } label: {
      Image(systemName: "wrench.and.screwdriver")
        .frame(width: 24, height: 26)
    }
    .buttonStyle(.borderless)
    .accessibilityLabel("工作台与工具")
    .help("工作台与工具")
    .popover(isPresented: $showsUtilities, arrowEdge: .trailing) {
      ScrollView {
        utilitySettings
          .padding(16)
      }
      .frame(width: 530, height: 540)
    }
  }

  private var utilitySettings: some View {
    VStack(alignment: .leading, spacing: 14) {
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
            get: { coordinator.commandFlags.workflowEnabled },
            set: { coordinator.setWorkflowEnabled($0) })
        )
        .accessibilityIdentifier("devpilot.workflow.enabled")
        Label("内置工作流预设", systemImage: "flowchart")
          .font(.system(size: 13, weight: .semibold))
        Text("启用后会跨重启记住，可随时停用。")
          .font(.caption).foregroundStyle(.secondary)
        TextField("测试输入文本（例如 JSON 或 Base64）", text: $coordinator.workflowTestInput)
          .textFieldStyle(.roundedBorder)
        ForEach(coordinator.workflowPresets) { preset in
          let isEnabled = coordinator.approvedWorkflowIDs.contains(preset.manifest.id)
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
            if isEnabled {
              Text("已启用").font(.caption2).foregroundStyle(.green)
              Button("停用") { coordinator.revokeWorkflowPreset(preset) }
                .font(.caption)
                .help("停用后需重新启用才能运行此预设")
            } else {
              Button("启用并记住") { Task { await coordinator.approveWorkflowPreset(preset) } }
                .font(.caption)
            }
            if coordinator.runningWorkflowID == preset.manifest.id {
              Button("取消") { coordinator.cancelWorkflow() }
            } else {
              Button("试运行") {
                coordinator.runWorkflowPreset(
                  preset, input: coordinator.workflowTestInput, inHUD: false)
              }.disabled(
                coordinator.runningWorkflowID != nil || !isEnabled)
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
  @State private var conversationFeedback: String?

  private enum Tab: String, CaseIterable {
    case model = "模型连接"
    case youdao = "有道翻译"
  }

  @Environment(\.devPilotPalette) private var palette
  @State private var tab: Tab

  init(coordinator: AlfredCommandCoordinator, showsTranslationInitially: Bool = false) {
    self.coordinator = coordinator
    _tab = State(initialValue: showsTranslationInitially ? .youdao : .model)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        AlfredSettingsTitle(
          title: "AI 网关", subtitle: "管理 @bot 与 AI 翻译使用的连接。",
          symbol: "sparkles",
          colors: [
            Color(red: 0.678, green: 0.510, blue: 1), Color(red: 0.396, green: 0.263, blue: 0.871),
          ])
        Spacer()
        if tab == .model && coordinator.gatewaySettings.trustClass == .unclassified {
          Label("已禁止出站", systemImage: "shield.lefthalf.filled")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.warning)
            .padding(.horizontal, 10)
            .frame(width: 129, height: 24)
            .background(palette.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
        }
      }
      tabs
        .padding(.top, 22)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 24) {
          providerForm.frame(minWidth: 420, maxWidth: .infinity)
          providerDetails.frame(width: 318)
        }
        VStack(alignment: .leading, spacing: 20) {
          providerForm
          providerDetails
        }
      }
      .padding(.top, 27)
      Divider().padding(.top, 20)
      HStack(spacing: 8) {
        Label("保存连接配置不会发起请求。", systemImage: "lock")
          .font(.system(size: 12))
          .foregroundStyle(palette.sub)
        Spacer()
        Button {
          saveAll()
        } label: {
          Text("保存配置").frame(minWidth: 81, minHeight: 35)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .accessibilityIdentifier("devpilot.gateway.save")
      }
      .frame(minHeight: 65)
    }
    .frame(maxWidth: 996, alignment: .leading)
    .frame(maxWidth: .infinity, alignment: .leading)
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

  private var tabs: some View {
    HStack(spacing: 24) {
      ForEach(Tab.allCases, id: \.self) { item in
        Button {
          tab = item
        } label: {
          VStack(spacing: 0) {
            Text(item.rawValue)
              .font(.system(size: 14, weight: tab == item ? .semibold : .regular))
              .foregroundStyle(tab == item ? palette.accent : palette.sub)
              .frame(height: 40)
            Rectangle().fill(tab == item ? palette.accent : Color.clear).frame(height: 2)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityAddTraits(tab == item ? [.isSelected] : [])
        .accessibilityIdentifier(
          item == .model ? "devpilot.gateway.modelTab" : "devpilot.gateway.youdaoTab")
      }
      Spacer()
    }
    .overlay(alignment: .bottom) {
      Divider().allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private var providerForm: some View {
    if tab == .model {
      VStack(alignment: .leading, spacing: 24) {
        modelForm
        HStack(spacing: 18) {
          Button {
            saveAll(refresh: true)
          } label: {
            Label(
              coordinator.isTestingGateway ? "正在获取模型列表…" : "测试连接并刷新模型",
              systemImage: "arrow.clockwise"
            )
            .frame(minWidth: 157)
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(coordinator.isTestingGateway)
          .help("保存当前配置后，手动连接网关获取模型。")
          if trustClass == .unclassified {
            Text("选择信任分类并填写密钥后可测试。")
              .font(.system(size: 12)).foregroundStyle(palette.muted)
          }
        }
        if let message = coordinator.gatewayStatusMessage {
          Text(message).font(.system(size: 12)).foregroundStyle(palette.sub)
            .textSelection(.enabled)
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 16) {
        youdaoForm
        if let message = coordinator.gatewayStatusMessage {
          Text(message).font(.system(size: 12)).foregroundStyle(palette.sub)
            .textSelection(.enabled)
        }
      }
    }
  }

  private var modelForm: some View {
    AlfredSettingsCard(
      title: "OpenAI 兼容网关", titleSpacing: 18, rowSpacing: 12.5, verticalInset: 18
    ) {
      gatewayField("Base URL", symbol: "globe", detail: "只接受 HTTPS 地址。") {
        TextField(
          "Base URL", text: $baseURL,
          prompt: Text(verbatim: "https://api.openai.com/v1").foregroundStyle(palette.muted)
        )
        .font(.system(size: 13, design: .monospaced))
        .accessibilityIdentifier("devpilot.gateway.baseURL")
      }
      Divider()
      gatewayField("模型 ID", symbol: "cube", detail: "填写模型 ID，或从已获取的列表中选择。") {
        HStack(spacing: 4) {
          TextField("填写模型 ID", text: $modelID)
            .font(.system(size: 13, design: .monospaced))
            .accessibilityIdentifier("devpilot.gateway.modelID")
          if !coordinator.discoveredModels.isEmpty {
            Menu("选用") {
              ForEach(coordinator.discoveredModels.prefix(25), id: \.self) { model in
                Button(model) { modelID = model }
              }
            }
            .fixedSize()
          }
        }
      }
      Divider()
      gatewayField(
        "信任分类", symbol: "shield",
        detail: trustClass == .unclassified ? "未分类时，禁止向网关发送请求。" : nil,
        detailStyle: palette.warning
      ) {
        Picker("信任分类", selection: $trustClass) {
          Text("未分类（禁用出站）").tag(GatewayTrustClass.unclassified)
          Text("公网云端 (publicCloud)").tag(GatewayTrustClass.publicCloud)
          Text("私有网关 (privateGateway)").tag(GatewayTrustClass.privateGateway)
          Text("本机端侧 (onDevice)").tag(GatewayTrustClass.onDevice)
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .buttonStyle(.borderless)
        .tint(palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if trustClass == .privateGateway {
        Divider()
        gatewayField("允许的 IP", symbol: "network", detail: "多个 IP 用逗号分隔。") {
          TextField("输入授权 IP", text: $approvedIPs)
            .font(.system(size: 13, design: .monospaced))
            .accessibilityIdentifier("devpilot.gateway.allowedIPs")
        }
      }
      Divider()
      gatewayField("API Key", symbol: "key", detail: "密钥在本次解锁会话结束时清除。") {
        SecureField(
          hasMatchingGatewayKey ? "本次会话已设置，留空保留" : "输入本次会话使用的密钥",
          text: $apiKeyInput
        )
        .accessibilityIdentifier("devpilot.gateway.apiKey")
      }
      Divider()
      HStack {
        gatewayLabel("SSE 流式响应", symbol: "dot.radiowaves.left.and.right")
        Spacer()
        Toggle("启用 SSE 流式响应", isOn: $streamEnabled)
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
      }
      .frame(minHeight: 25)
    }
  }

  private var youdaoForm: some View {
    AlfredSettingsCard(title: "有道智云翻译", rowSpacing: 12) {
      HStack {
        gatewayLabel("启用有道智云翻译（yd 命令）", symbol: "character.book.closed")
        Spacer()
        Toggle("启用有道智云翻译（yd 命令）", isOn: $youdaoEnabled)
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
      }
      Divider()
      gatewayField("AppKey", symbol: "key") {
        SecureField(
          coordinator.hasStoredYoudaoKeys ? "本次会话已设置，留空保留" : "有道应用 ID",
          text: $youdaoAppKeyInput
        )
        .accessibilityIdentifier("devpilot.gateway.youdaoAppKey")
      }
      Divider()
      gatewayField("AppSecret", symbol: "lock") {
        SecureField(
          coordinator.hasStoredYoudaoKeys ? "本次会话已设置，留空保留" : "有道应用密钥",
          text: $youdaoAppSecretInput
        )
        .accessibilityIdentifier("devpilot.gateway.youdaoAppSecret")
      }
      Text("使用 yd 命令前，请填写本次会话的 AppKey 与 AppSecret。请求使用 v3 SHA-256 签名，通过 HTTPS 发送。")
        .font(.system(size: 12)).foregroundStyle(palette.sub)
    }
  }

  private var providerDetails: some View {
    VStack(alignment: .leading, spacing: 27) {
      if tab == .model {
        AlfredSettingsCard(title: "连接检查", titleSpacing: 18, verticalInset: 9) {
          checkRow(
            "地址格式", result: addressStatus,
            symbol: hasHTTPSAddress ? "checkmark.circle" : "exclamationmark.circle",
            color: hasHTTPSAddress ? palette.success : palette.warning)
          checkRow(
            "信任分类", result: trustStatus,
            symbol: trustClass == .unclassified ? "exclamationmark.circle" : "checkmark.circle",
            color: trustClass == .unclassified ? palette.warning : palette.success)
          checkRow(
            "会话密钥", result: gatewayKeyStatus,
            symbol: hasMatchingGatewayKey ? "checkmark.circle" : "circle.dashed",
            color: hasMatchingGatewayKey ? palette.success : palette.muted)
          checkRow(
            "模型列表", result: modelListStatus,
            symbol: coordinator.discoveredModels.isEmpty ? "circle.dashed" : "checkmark.circle",
            color: coordinator.discoveredModels.isEmpty ? palette.muted : palette.success)
          Divider().padding(.top, 5)
          Text("请先确认网关地址与信任分类，再手动测试连接。")
            .font(.system(size: 12.5))
            .foregroundStyle(palette.sub)
            .lineSpacing(6)
            .frame(maxWidth: 235, alignment: .leading)
            .padding(.top, 19)
            .frame(minHeight: 70, alignment: .topLeading)
            .padding(.top, 1)
        }
      } else {
        AlfredSettingsCard(title: "有道会话") {
          checkRow(
            "会话凭据", result: coordinator.hasStoredYoudaoKeys ? "已设置" : "未填写完整",
            symbol: coordinator.hasStoredYoudaoKeys ? "checkmark.circle" : "circle.dashed",
            color: coordinator.hasStoredYoudaoKeys ? palette.success : palette.muted)
          Text("系统或屏幕休眠、切换用户和退出时清除会话凭据。")
            .font(.system(size: 12)).foregroundStyle(palette.sub)
        }
      }
      AlfredSettingsCard(title: "会话数据", verticalInset: 0) {
        Button {
          coordinator.clearBotConversation()
          conversationFeedback = coordinator.statusBanner
        } label: {
          sessionAction("清空对话", symbol: "bubble.left.and.bubble.right")
        }
        .buttonStyle(.plain)
        Divider()
        Button(role: .destructive) {
          conversationFeedback = nil
          coordinator.clearGatewayCredentials()
        } label: {
          sessionAction(
            "清除会话密钥", symbol: "key",
            status: coordinator.hasStoredGatewayKey || coordinator.hasStoredYoudaoKeys
              ? nil : "无会话密钥")
        }
        .buttonStyle(.plain)
        .help("网关 API Key 和有道凭据各自管理。此操作同时清除两类会话凭据。")
        if let conversationFeedback {
          Text(conversationFeedback).font(.system(size: 12)).foregroundStyle(palette.sub)
        }
      }
    }
  }

  private var hasHTTPSAddress: Bool {
    guard
      let url = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.scheme?.lowercased() == "https",
      let host = url.host, !host.isEmpty
    else { return false }
    return true
  }

  private var addressStatus: String {
    if baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "未填写" }
    return hasHTTPSAddress ? "HTTPS" : "请检查地址"
  }

  private var trustStatus: String {
    switch trustClass {
    case .unclassified: "未分类"
    case .publicCloud: "公网云端"
    case .privateGateway: "私有网关"
    case .onDevice: "本机端侧"
    }
  }

  private var hasMatchingGatewayKey: Bool {
    let saved = coordinator.gatewaySettings
    let addresses =
      approvedIPs
      .split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { $0.lowercased() }
    return coordinator.hasStoredGatewayKey
      && baseURL.trimmingCharacters(in: .whitespacesAndNewlines) == saved.baseURL
      && trustClass == saved.trustClass
      && (trustClass != .privateGateway || addresses == saved.authorizedAddresses)
  }

  private var gatewayKeyStatus: String {
    if !apiKeyInput.isEmpty { return "待保存" }
    return hasMatchingGatewayKey ? "已设置" : "未填写"
  }

  private var modelListStatus: String {
    if coordinator.isTestingGateway { return "获取中" }
    let count = coordinator.discoveredModels.count
    return count == 0 ? "暂无可选模型" : "\(count) 个模型"
  }

  private func gatewayField<Content: View>(
    _ title: String, symbol: String, detail: String? = nil, detailStyle: Color? = nil,
    @ViewBuilder content: () -> Content
  ) -> some View {
    HStack(alignment: .top, spacing: 12) {
      gatewayLabel(title, symbol: symbol)
        .frame(width: 126, height: 36, alignment: .leading)
      VStack(alignment: .leading, spacing: 5) {
        content()
          .textFieldStyle(.plain)
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
          .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
          .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
              .allowsHitTesting(false)
          }
        if let detail {
          Text(detail)
            .font(.system(size: 12))
            .foregroundStyle(detailStyle ?? palette.muted)
        }
      }
    }
  }

  private func gatewayLabel(_ title: String, symbol: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol)
        .font(.system(size: 15))
        .frame(width: 19)
        .foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      Text(title).font(.system(size: 13, weight: .medium))
    }
  }

  private func checkRow(_ title: String, result: String, symbol: String, color: Color) -> some View
  {
    HStack(spacing: 12) {
      Image(systemName: symbol)
        .frame(width: 17).foregroundStyle(color).accessibilityHidden(true)
      Text(title).foregroundStyle(palette.sub)
      Spacer(minLength: 4)
      Text(result).foregroundStyle(color)
    }
    .font(.system(size: 13))
    .frame(minHeight: 45)
    .accessibilityElement(children: .combine)
  }

  private func sessionAction(_ title: String, symbol: String, status: String? = nil) -> some View {
    HStack {
      gatewayLabel(title, symbol: symbol)
      Spacer()
      if let status {
        Text(status).font(.system(size: 12)).foregroundStyle(palette.muted)
      } else {
        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(palette.muted)
      }
    }
    .frame(minHeight: 53.5)
    .contentShape(Rectangle())
  }

  private func saveAll(refresh: Bool = false) {
    conversationFeedback = nil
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

struct QuickCommandShortcutRecorderRow: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  var cancelRecording = 0
  var onValidationChanged: ((String?) -> Void)? = nil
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
    .onChange(of: cancelRecording) { _, _ in recorder.stop() }
    .onChange(of: recorder.validationError) { _, message in onValidationChanged?(message) }
    .onDisappear { recorder.stop() }
  }
}

struct FileSearchShortcutRecorderRow: View {
  @ObservedObject var coordinator: AlfredCommandCoordinator
  var cancelRecording = 0
  var onValidationChanged: ((String?) -> Void)? = nil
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
    .onChange(of: cancelRecording) { _, _ in recorder.stop() }
    .onChange(of: recorder.validationError) { _, message in onValidationChanged?(message) }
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
