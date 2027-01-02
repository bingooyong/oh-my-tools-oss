import Combine
import DevPilotCore
import SwiftUI

private struct AlfredSettingsCard<Content: View>: View {
  let title: String
  var rowSpacing: CGFloat = 0
  var verticalInset: CGFloat = DevPilotMetrics.cardFreeformPadding
  @ViewBuilder let content: () -> Content

  var body: some View {
    DevPilotSettingsSection(title: title) {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
        verticalPadding: verticalInset
      ) {
        VStack(alignment: .leading, spacing: rowSpacing, content: content)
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

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsTitle(
        title: "文件", subtitle: "管理本地文件搜索范围与目录授权。",
        symbol: "doc.text.magnifyingglass", color: Color(red: 0.18, green: 0.45, blue: 0.94))
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: DevPilotMetrics.sectionSpacing) {
          searchScope.frame(minWidth: 450, idealWidth: 590, maxWidth: .infinity)
          searchHelp.frame(width: 356)
        }
        VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
          searchScope
          searchHelp
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityIdentifier("devpilot.settings.fileSearch")
  }

  private var searchScope: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      AlfredSettingsCard(title: "搜索范围", verticalInset: 0) {
        HStack(spacing: DevPilotMetrics.controlTrailingGap) {
          settingsLabel("启用文件搜索", detail: "输入 find 或 /find 后按空格或回车。", symbol: "magnifyingglass")
          Spacer(minLength: 0)
          Toggle(
            "启用 /find 文件搜索",
            isOn: Binding(
              get: { coordinator.commandFlags.fileSearchEnabled },
              set: { coordinator.setFileSearchEnabled($0) })
          )
          .toggleStyle(.switch).labelsHidden().tint(palette.primary)
          .accessibilityIdentifier("devpilot.fileSearch.enabled")
        }
        .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
        .frame(minHeight: DevPilotMetrics.rowMinHeight)

        DevPilotSettingsDivider()
        HStack(spacing: DevPilotMetrics.controlTrailingGap) {
          settingsLabel("授权目录", detail: "仅索引已添加目录的文件名与元数据。", symbol: "folder")
          Spacer(minLength: 0)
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
        .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
        .frame(minHeight: DevPilotMetrics.rowMinHeight)

        DevPilotSettingsDivider()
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
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
          Button("重置目录配置") { coordinator.resetFileSearchRoots() }
            .buttonStyle(DevPilotButtonStyle())
        }

        if coordinator.rootStates.isEmpty {
          Text("暂未添加搜索目录")
            .font(DevPilotTypography.body).foregroundStyle(palette.muted)
            .frame(maxWidth: .infinity, minHeight: 34)
        } else {
          ForEach(coordinator.rootStates) { root in
            DevPilotSettingsDivider()
            HStack(spacing: 10) {
              let displayName = URL(fileURLWithPath: root.path).lastPathComponent
              VStack(alignment: .leading, spacing: 0) {
                settingsLabel(
                  displayName, detail: root.message,
                  symbol: root.status == .permissionDenied ? "exclamationmark.triangle" : "folder"
                )
                Text(verbatim: root.path)
                  .font(DevPilotTypography.monoSmall)
                  .foregroundStyle(palette.muted)
                  .lineLimit(1)
                  .truncationMode(.middle)
                  .padding(.leading, 32)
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
            .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
            .frame(minHeight: DevPilotMetrics.rowMinHeight)
          }
        }

        DevPilotSettingsDivider()
        VStack(alignment: .leading, spacing: 0) {
          settingsLabel(
            "访问范围", detail: "目录变化会自动刷新。索引只保存在内存中，重启后重新建立。",
            symbol: "lock.shield")
          Text(coordinator.fileSearchStatusMessage)
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.accent)
            .padding(.leading, 32)
        }
        .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
        .frame(minHeight: DevPilotMetrics.rowMinHeight)
      }

      AlfredSettingsCard(title: "文件搜索快捷键", rowSpacing: 12) {
        FileSearchShortcutRecorderRow(coordinator: coordinator)
          .disabled(
            !coordinator.commandFlags.fileSearchEnabled
              || coordinator.fileSearchHotKeyStore.requiresRecovery)
        if let error = coordinator.fileSearchHotKeyErrorMessage {
          Label(error, systemImage: "exclamationmark.triangle")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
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
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      AlfredSettingsCard(title: "文档类型", rowSpacing: 12) {
        if store.typesRequireRecovery {
          Text("类型配置无法读取，文件查询已暂停。").foregroundStyle(palette.warning)
          Button("重置类型配置") { resetTypes() }
            .buttonStyle(DevPilotButtonStyle())
            .accessibilityIdentifier("devpilot.fileSearch.resetCorruptTypes")
        } else {
          DisclosureGroup(isExpanded: $showTypes) {
            ForEach(FileSearchTypeGroup.allCases, id: \.rawValue) { group in
              let suffixes =
                group == .extensionless
                ? "如 README、Makefile" : group.extensions.joined(separator: "、")
              Toggle(isOn: groupBinding(group)) {
                VStack(alignment: .leading, spacing: 3) {
                  Text(group.title).font(DevPilotTypography.rowTitle)
                  Text(suffixes).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
                    .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
              }
              .toggleStyle(.checkbox)
              .padding(.vertical, 5)
              .accessibilityIdentifier("devpilot.fileSearch.types.\(group.rawValue)")
            }
            DevPilotSettingsDivider()
            Text("自定义扩展名").font(DevPilotTypography.rowTitle)
              .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
              TextField("例如 md, fig, log", text: $customText)
                .accessibilityLabel("自定义扩展名")
                .accessibilityIdentifier("devpilot.fileSearch.customTypes")
                .onSubmit { applyCustomTypes() }
              Button("应用") { applyCustomTypes() }
                .buttonStyle(DevPilotButtonStyle())
                .disabled(customText == store.types.customText)
                .accessibilityIdentifier("devpilot.fileSearch.applyTypes")
            }
            if let typeError {
              Text(typeError).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
            }
            Button("恢复全部类型") { resetTypes() }
              .buttonStyle(DevPilotButtonStyle())
              .accessibilityIdentifier("devpilot.fileSearch.resetTypes")
          } label: {
            Text(store.types.summary).font(DevPilotTypography.rowTitle)
              .fixedSize(horizontal: false, vertical: true)
          }.accessibilityIdentifier("devpilot.fileSearch.types")
          Text("可多选。未选择分组且自定义为空时，搜索全部类型。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        }
      }
      AlfredSettingsCard(title: "快速查找", rowSpacing: 12) {
        Text("输入 /find 报告 搜索文件名，输入 / 浏览目录。选中结果后按 ↩ 打开，⌘↩ 在 Finder 中显示。")
          .font(DevPilotTypography.body).foregroundStyle(palette.sub)
        if let open = coordinator.onToggleFileSearch {
          Button("打开文件搜索", action: open)
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .disabled(!coordinator.commandFlags.fileSearchEnabled)
            .accessibilityIdentifier("devpilot.fileSearch.open")
        }
      }
      AlfredSettingsCard(title: "系统权限", rowSpacing: 12) {
        Text("完全磁盘访问由 macOS 控制。搜索范围以你添加的目录为准，敏感文件始终排除。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        Button("打开“完全磁盘访问”设置") { coordinator.openFullDiskAccessSettings() }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.fileSearch.openFullDiskAccessSettings")
        Text("如果打开的是“隐私与安全”，请再点“完全磁盘访问权限”。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
        Text(
          verbatim:
            "强制排除：~/.ssh、~/.aws、~/Library/Keychains、.env*、*.pem、*.key、*.p12、id_rsa*、.npmrc、.netrc。"
        )
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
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
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Image(systemName: symbol)
        .font(.system(size: 15, weight: .medium))
        .frame(width: 20)
        .foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(DevPilotTypography.rowTitle).lineLimit(1).truncationMode(.middle)
        Text(detail).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
    }
    .padding(.vertical, 4)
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
  @Environment(\.devPilotPalette) private var palette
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
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 10) {
          Label("命令工作台", systemImage: "command")
            .font(DevPilotTypography.sectionTitle)
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Text("启用工作台全局快捷键").font(DevPilotTypography.rowTitle)
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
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
            .toggleStyle(.switch).labelsHidden().tint(palette.primary)
            .accessibilityIdentifier("devpilot.quickCommand.hotKeyEnabled")
          }
          QuickCommandShortcutRecorderRow(coordinator: coordinator)
          if let err = coordinator.hotKeyErrorMessage {
            Label(err, systemImage: "exclamationmark.triangle")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
          }
          if coordinator.hotKeyStore.requiresRecovery {
            Button("恢复工作台快捷键（\(SmartBreakShortcut.defaultQuickCommand.displayTitle)）") {
              coordinator.resetCorruptHotKeyStorage()
            }
            .buttonStyle(DevPilotButtonStyle())
          }
          Text(
            "输入 /find 加空格搜索文件，输入 /wf 加空格运行工作流。首次使用请先开启对应功能。再按一次快捷键或按 Esc 收起工作台。"
          )
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        }
      }

      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Text("启用 /wf 工作流命令").font(DevPilotTypography.rowTitle)
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            Toggle(
              "启用 /wf 工作流命令",
              isOn: Binding(
                get: { coordinator.commandFlags.workflowEnabled },
                set: { coordinator.setWorkflowEnabled($0) })
            )
            .toggleStyle(.switch).labelsHidden().tint(palette.primary)
            .accessibilityIdentifier("devpilot.workflow.enabled")
          }
          Label("内置工作流预设", systemImage: "flowchart")
            .font(DevPilotTypography.sectionTitle)
          Text("启用后会跨重启记住，可随时停用。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          TextField("测试输入文本（例如 JSON 或 Base64）", text: $coordinator.workflowTestInput)
            .textFieldStyle(.roundedBorder)
          ForEach(coordinator.workflowPresets) { preset in
            let isEnabled = coordinator.approvedWorkflowIDs.contains(preset.manifest.id)
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text("/wf \(preset.commandAlias)")
                    .font(DevPilotTypography.monoSmall)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(palette.primary.opacity(0.14), in: Capsule())
                  Text(preset.name).font(DevPilotTypography.rowTitle)
                }
                Text(preset.subtitle).font(DevPilotTypography.rowSubtitle)
                  .foregroundStyle(palette.sub)
              }
              Spacer()
              if isEnabled {
                DevPilotStatusBadge(
                  text: "已启用", systemImage: "checkmark.circle", color: palette.success)
                Button("停用") { coordinator.revokeWorkflowPreset(preset) }
                  .buttonStyle(DevPilotButtonStyle())
                  .help("停用后需重新启用才能运行此预设")
              } else {
                Button("启用并记住") { Task { await coordinator.approveWorkflowPreset(preset) } }
                  .buttonStyle(DevPilotButtonStyle())
              }
              if coordinator.runningWorkflowID == preset.manifest.id {
                Button("取消") { coordinator.cancelWorkflow() }
                  .buttonStyle(DevPilotButtonStyle())
              } else {
                Button("试运行") {
                  coordinator.runWorkflowPreset(
                    preset, input: coordinator.workflowTestInput, inHUD: false)
                }
                .buttonStyle(DevPilotButtonStyle())
                .disabled(
                  coordinator.runningWorkflowID != nil || !isEnabled)
              }
            }
            .padding(8)
            .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
          }
          if let status = coordinator.workflowTestStatus {
            Text(status).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          }
          if !coordinator.workflowTestOutput.isEmpty {
            Text(verbatim: coordinator.workflowTestOutput)
              .font(DevPilotTypography.monoSmall)
              .textSelection(.enabled)
              .padding(8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(palette.well, in: RoundedRectangle(cornerRadius: 6))
          }
        }
      }

      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 8) {
          Label("开箱内置微工具（零出网，命令面板即时生效）", systemImage: "wrench.and.screwdriver")
            .font(DevPilotTypography.sectionTitle)
          Text("直接在命令面板输入即可边打字边出结果，回车一键复制（密码与 JWT 自动标记 transient/concealed，绝不进入剪贴板历史）：")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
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
      }

      if !coordinator.workflowRunHistory.isEmpty {
        DevPilotSettingsCardBox(
          horizontalPadding: DevPilotMetrics.cardFreeformPadding,
          verticalPadding: DevPilotMetrics.cardFreeformPadding
        ) {
          VStack(alignment: .leading, spacing: 6) {
            Label("本次会话运行记录（仅元数据，上限 20 条）", systemImage: "clock.arrow.circlepath")
              .font(DevPilotTypography.rowTitle)
            ForEach(coordinator.workflowRunHistory.suffix(6).reversed(), id: \.runID) { record in
              HStack {
                Text(record.status.rawValue).font(DevPilotTypography.monoSmall)
                Text("· \(record.nodeCount) 节点").font(DevPilotTypography.rowSubtitle)
                  .foregroundStyle(palette.sub)
                Spacer()
                Text(record.runID.uuidString.prefix(8)).font(DevPilotTypography.monoSmall)
                  .foregroundStyle(palette.muted)
              }
            }
          }
        }
      }
    }
  }

  private func toolChip(_ cmd: String, _ desc: String) -> some View {
    HStack(spacing: 6) {
      Text(cmd).font(DevPilotTypography.monoSmall)
      Text(desc).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub).lineLimit(1)
      Spacer()
    }
    .padding(.horizontal, 8).padding(.vertical, 5)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 6))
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
  @State private var rememberKey = false
  @State private var confirmKeyRemoval = false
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
        DevPilotSettingsTitle(
          title: "AI 网关", subtitle: "管理伴侣、@bot 与 AI 翻译使用的连接。",
          symbol: "sparkles",
          color: Color(red: 0.52, green: 0.36, blue: 0.94))
        Spacer()
        if tab == .model && coordinator.gatewaySettings.trustClass == .unclassified {
          DevPilotStatusBadge(
            text: "已禁止出站", systemImage: "shield.lefthalf.filled", color: palette.warning)
        }
      }
      tabs
        .padding(.top, 22)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: DevPilotMetrics.sectionSpacing) {
          providerForm.frame(minWidth: 420, maxWidth: .infinity)
          providerDetails.frame(width: 318)
        }
        VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
          providerForm
          providerDetails
        }
      }
      .padding(.top, 27)
      DevPilotSettingsDivider().padding(.top, 20)
      HStack(spacing: 8) {
        Label("保存连接配置不会发起请求。", systemImage: "lock")
          .font(DevPilotTypography.rowSubtitle)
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
      rememberKey = s.rememberAPIKey ?? false
      youdaoEnabled = s.youdaoEnabled
      coordinator.refreshCredentialIndicators()
    }
    .onChange(of: baseURL) { _, value in
      if value == coordinator.gatewaySettings.baseURL {
        rememberKey = coordinator.gatewaySettings.rememberAPIKey == true
        apiKeyInput = ""
        return
      }
      apiKeyInput = ""
      rememberKey = false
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
      DevPilotSettingsDivider().allowsHitTesting(false)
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
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
          }
        }
        if let message = coordinator.gatewayStatusMessage {
          Text(message).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
            .textSelection(.enabled)
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 16) {
        youdaoForm
        if let message = coordinator.gatewayStatusMessage {
          Text(message).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
            .textSelection(.enabled)
        }
      }
    }
  }

  private var modelForm: some View {
    AlfredSettingsCard(title: "OpenAI 兼容网关", rowSpacing: 12.5) {
      gatewayField("Base URL", symbol: "globe", detail: "只接受 HTTPS 地址。") {
        TextField(
          "Base URL", text: $baseURL,
          prompt: Text(verbatim: "https://api.openai.com/v1").foregroundStyle(palette.muted)
        )
        .font(DevPilotTypography.mono)
        .accessibilityIdentifier("devpilot.gateway.baseURL")
      }
      DevPilotSettingsDivider()
      gatewayField("模型 ID", symbol: "cube", detail: "填写模型 ID，或从已获取的列表中选择。") {
        HStack(spacing: 4) {
          TextField("填写模型 ID", text: $modelID)
            .font(DevPilotTypography.mono)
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
      DevPilotSettingsDivider()
      gatewayField(
        "信任分类", symbol: "shield",
        detail: trustClass == .unclassified ? "未分类时，禁止向网关发送请求。" : nil,
        detailStyle: palette.warning
      ) {
        Picker("信任分类", selection: $trustClass) {
          Text("未分类（禁用出站）").tag(GatewayTrustClass.unclassified)
          Text("公网云端").tag(GatewayTrustClass.publicCloud)
          Text("私有网关").tag(GatewayTrustClass.privateGateway)
          Text("本机端侧").tag(GatewayTrustClass.onDevice)
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .buttonStyle(.borderless)
        .tint(palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if trustClass == .privateGateway {
        DevPilotSettingsDivider()
        gatewayField("允许的 IP", symbol: "network", detail: "多个 IP 用逗号分隔。") {
          TextField("输入授权 IP", text: $approvedIPs)
            .font(DevPilotTypography.mono)
            .accessibilityIdentifier("devpilot.gateway.allowedIPs")
        }
      }
      DevPilotSettingsDivider()
      gatewayField("API Key", symbol: "key", detail: "密钥与地址绑定。FireAI 遇到虚拟地址时仅向 Cloudflare 查询服务域名。")
      {
        SecureField(
          hasMatchingGatewayKey ? "已设置，留空保留" : "输入 API Key",
          text: $apiKeyInput
        )
        .accessibilityIdentifier("devpilot.gateway.apiKey")
      }
      DevPilotSettingsDivider()
      HStack {
        gatewayLabel("保存在本机钥匙串", symbol: "lock")
        Spacer()
        Toggle("保存在本机钥匙串", isOn: $rememberKey).labelsHidden().toggleStyle(.switch)
          .disabled(hasMatchingGatewayKey && coordinator.gatewaySettings.rememberAPIKey == true)
          .help("重新安装后仍保留。要移除，请点击删除网关密钥。")
      }
      DevPilotSettingsDivider()
      HStack {
        gatewayLabel("SSE 流式响应", symbol: "dot.radiowaves.left.and.right")
        Spacer(minLength: DevPilotMetrics.controlTrailingGap)
        Toggle("启用 SSE 流式响应", isOn: $streamEnabled)
          .toggleStyle(.switch).labelsHidden().tint(palette.primary)
      }
      .frame(minHeight: 25)
    }
  }

  private var youdaoForm: some View {
    AlfredSettingsCard(title: "有道智云翻译", rowSpacing: 12) {
      HStack {
        gatewayLabel("启用有道智云翻译（yd 命令）", symbol: "character.book.closed")
        Spacer(minLength: DevPilotMetrics.controlTrailingGap)
        Toggle("启用有道智云翻译（yd 命令）", isOn: $youdaoEnabled)
          .toggleStyle(.switch).labelsHidden().tint(palette.primary)
      }
      DevPilotSettingsDivider()
      gatewayField("AppKey", symbol: "key") {
        SecureField(
          coordinator.hasStoredYoudaoKeys ? "已设置，留空保留" : "有道应用 ID",
          text: $youdaoAppKeyInput
        )
        .accessibilityIdentifier("devpilot.gateway.youdaoAppKey")
      }
      DevPilotSettingsDivider()
      gatewayField("AppSecret", symbol: "lock") {
        SecureField(
          coordinator.hasStoredYoudaoKeys ? "已设置，留空保留" : "有道应用密钥",
          text: $youdaoAppSecretInput
        )
        .accessibilityIdentifier("devpilot.gateway.youdaoAppSecret")
      }
      Text("使用 yd 命令前，请填写本次会话的 AppKey 与 AppSecret。请求使用 v3 SHA-256 签名，通过 HTTPS 发送。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private var providerDetails: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      if tab == .model {
        AlfredSettingsCard(title: "连接检查", verticalInset: 12) {
          checkRow(
            "地址格式", result: addressStatus,
            symbol: hasHTTPSAddress ? "checkmark.circle" : "exclamationmark.circle",
            color: hasHTTPSAddress ? palette.success : palette.warning)
          checkRow(
            "信任分类", result: trustStatus,
            symbol: trustClass == .unclassified ? "exclamationmark.circle" : "checkmark.circle",
            color: trustClass == .unclassified ? palette.warning : palette.success)
          checkRow(
            "网关密钥", result: gatewayKeyStatus,
            symbol: hasMatchingGatewayKey ? "checkmark.circle" : "circle.dashed",
            color: hasMatchingGatewayKey ? palette.success : palette.muted)
          checkRow(
            "模型列表", result: modelListStatus,
            symbol: coordinator.discoveredModels.isEmpty ? "circle.dashed" : "checkmark.circle",
            color: coordinator.discoveredModels.isEmpty ? palette.muted : palette.success)
          DevPilotSettingsDivider().padding(.top, 5)
          Text("请先确认网关地址与信任分类，再手动测试连接。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
            .lineSpacing(6)
            .frame(maxWidth: 235, alignment: .leading)
            .padding(.top, 14)
            .frame(minHeight: 58, alignment: .topLeading)
        }
      } else {
        AlfredSettingsCard(title: "有道会话") {
          checkRow(
            "会话凭据", result: coordinator.hasStoredYoudaoKeys ? "已设置" : "未填写完整",
            symbol: coordinator.hasStoredYoudaoKeys ? "checkmark.circle" : "circle.dashed",
            color: coordinator.hasStoredYoudaoKeys ? palette.success : palette.muted)
          Text("系统或屏幕休眠、切换用户和退出时清除会话凭据。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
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
        DevPilotSettingsDivider()
        Button(role: .destructive) {
          conversationFeedback = nil
          confirmKeyRemoval = true
        } label: {
          sessionAction(
            "删除网关密钥", symbol: "key",
            status: coordinator.hasStoredGatewayKey || coordinator.hasStoredYoudaoKeys
              ? nil : "无密钥")
        }
        .buttonStyle(.plain)
        .help("删除当前网关的钥匙串密钥并清除有道会话凭据。")
        .alert("删除当前网关密钥？", isPresented: $confirmKeyRemoval) {
          Button("取消", role: .cancel) {}
          Button("删除", role: .destructive) { coordinator.clearGatewayCredentials() }
        } message: {
          Text("同时清除有道会话凭据。网关地址与模型配置保留。")
        }
        if let conversationFeedback {
          Text(conversationFeedback).font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
            .padding(.bottom, 10)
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
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(detailStyle ?? palette.muted)
        }
      }
    }
  }

  private func gatewayLabel(_ title: String, symbol: String) -> some View {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Image(systemName: symbol)
        .font(.system(size: 15, weight: .medium))
        .frame(width: 20)
        .foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      Text(title).font(DevPilotTypography.rowTitle)
    }
  }

  private func checkRow(_ title: String, result: String, symbol: String, color: Color) -> some View
  {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Image(systemName: symbol)
        .frame(width: 20).foregroundStyle(color).accessibilityHidden(true)
      Text(title).foregroundStyle(palette.sub)
      Spacer(minLength: 4)
      Text(result).foregroundStyle(color)
    }
    .font(DevPilotTypography.body)
    .frame(minHeight: 45)
    .accessibilityElement(children: .combine)
  }

  private func sessionAction(_ title: String, symbol: String, status: String? = nil) -> some View {
    HStack {
      gatewayLabel(title, symbol: symbol)
      Spacer()
      if let status {
        Text(status).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
      } else {
        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(palette.muted)
          .accessibilityHidden(true)
      }
    }
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
    .contentShape(Rectangle())
  }

  private func saveAll(refresh: Bool = false) {
    conversationFeedback = nil
    var next = coordinator.gatewaySettings
    next.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    next.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    next.trustClass = trustClass
    next.streamEnabled = streamEnabled
    next.rememberAPIKey =
      rememberKey && (!apiKeyInput.isEmpty || hasMatchingGatewayKey) ? true : nil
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
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var coordinator: AlfredCommandCoordinator
  var cancelRecording = 0
  var onValidationChanged: ((String?) -> Void)? = nil
  @StateObject private var recorder = QuickCommandShortcutRecorderMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Text("工作台快捷键").font(DevPilotTypography.rowTitle)
        Text(coordinator.hotKeySettings.shortcut.displayTitle)
          .font(DevPilotTypography.mono)
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
          .accessibilityIdentifier("devpilot.quickCommand.shortcutBadge")
        Button(coordinator.isRecordingHotKey ? "按 Esc 取消" : "录制快捷键") {
          if coordinator.isRecordingHotKey {
            recorder.stop()
          } else {
            recorder.start(coordinator: coordinator)
          }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(coordinator.hotKeyStore.requiresRecovery)
        .accessibilityIdentifier("devpilot.quickCommand.recordShortcut")
        Button("恢复默认") {
          recorder.stop()
          var next = coordinator.hotKeySettings
          next.shortcut = .defaultQuickCommand
          recorder.validationError = nil
          coordinator.saveHotKeySettings(next)
        }
        .buttonStyle(.borderless).font(DevPilotTypography.rowSubtitle)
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
        .buttonStyle(DevPilotButtonStyle())
      }
      if let validationError = recorder.validationError {
        Text(validationError).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      }
    }
    .onChange(of: coordinator.hotKeySettings.enabled) { _, _ in recorder.stop() }
    .onChange(of: cancelRecording) { _, _ in recorder.stop() }
    .onChange(of: recorder.validationError) { _, message in onValidationChanged?(message) }
    .onDisappear { recorder.stop() }
  }
}

struct FileSearchShortcutRecorderRow: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var coordinator: AlfredCommandCoordinator
  var cancelRecording = 0
  var onValidationChanged: ((String?) -> Void)? = nil
  @StateObject private var recorder = QuickCommandShortcutRecorderMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Text("文件搜索快捷键").font(DevPilotTypography.rowTitle)
        Text(coordinator.fileSearchHotKeySettings.shortcut.displayTitle)
          .font(DevPilotTypography.mono)
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
          .accessibilityIdentifier("devpilot.fileSearch.shortcutBadge")
        Button(coordinator.isFileSearchHotKeyRecording ? "按 Esc 取消" : "录制快捷键") {
          if coordinator.isFileSearchHotKeyRecording {
            recorder.stop()
          } else {
            recorder.start(coordinator: coordinator, fileSearch: true)
          }
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.fileSearch.recordShortcut")
        Button("恢复默认") {
          recorder.stop()
          var next = coordinator.fileSearchHotKeySettings
          next.shortcut = .defaultFileSearch
          recorder.validationError = nil
          coordinator.saveFileSearchHotKeySettings(next)
        }
        .buttonStyle(.borderless).font(DevPilotTypography.rowSubtitle)
        .disabled(coordinator.fileSearchHotKeySettings.shortcut == .defaultFileSearch)
        .accessibilityIdentifier("devpilot.fileSearch.resetShortcut")
      }
      HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
        Text("启用独立文件搜索快捷键").font(DevPilotTypography.rowTitle)
        Spacer(minLength: DevPilotMetrics.controlTrailingGap)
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
        .toggleStyle(.switch).labelsHidden().tint(palette.primary)
        .accessibilityIdentifier("devpilot.fileSearch.hotKeyEnabled")
      }
      if let validationError = recorder.validationError {
        Text(validationError).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      }
      Text(
        coordinator.commandFlags.fileSearchEnabled
          ? "启用快捷键后，可直接输入文件名搜索。默认按 Option 和波浪线所在的键，无需按 Shift。"
          : "先启用 /find 文件搜索，再使用独立快捷键。"
      )
      .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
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
