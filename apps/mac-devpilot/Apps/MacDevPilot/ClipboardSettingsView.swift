import AppKit
import Carbon.HIToolbox
import Darwin
import DevPilotCore
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsView: View {
  @ObservedObject var model: ClipboardController
  var onOpenHistory: (() -> Void)? = nil
  var onOpenShortcuts: (() -> Void)? = nil

  @Environment(\.devPilotPalette) private var palette
  @State private var confirmation: Confirmation?
  @State private var removalIDs: Set<UUID> = []
  @State private var removalBytes = 0
  @State private var retentionPreview: ClipboardRetentionPreview?
  @State private var diskLimitDraft: String?
  @State private var cleanupExpanded = false
  @State private var cleanupSourceKey: String?
  @State private var cleanupCategory: ClipboardContentCategory?
  @State private var cleanupIncludesPinned = false
  @State private var backupRequest: ClipboardBackupRequest?
  @State private var backupWrite: ClipboardBackupWrite?
  @State private var backupMessage: String?
  @State private var exclusionDraft = ""
  @State private var addingExclusion = false
  @State private var showingAppPicker = false
  @State private var showingMCPAppPicker = false
  @State private var selectedMCPClient: ClipboardMCPClient = .claudeCode
  @State private var mcpConfigCopied = false
  @State private var mcpCopyFeedbackTask: Task<Void, Never>?
  @State private var ruleEditorRequest: ClipboardRuleEditorRequest?
  @State private var snippetCatalog = TextSnippetCatalog()
  @State private var snippetsNeedReset = false
  @State private var snippetEditorRequest: ClipboardSnippetEditorRequest?
  @State private var snippetFeedback: String?
  @State private var snippetFeedbackIsError = false
  @State private var excludedAppCache: [String: ExcludedAppMetadata] = [:]
  @FocusState private var exclusionFocused: Bool

  var body: some View {
    ViewThatFits(in: .horizontal) {
      dashboard(wide: true)
      dashboard(wide: false)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityIdentifier("devpilot.clipboard.settings")
    .background {
      MenuWindowVisibility { visible in
        if !visible { dismissBackup() }
      }
      .frame(width: 0, height: 0)
    }
    .onAppear(perform: loadSnippets)
    .onDisappear {
      dismissBackup()
      mcpCopyFeedbackTask?.cancel()
      mcpCopyFeedbackTask = nil
      mcpConfigCopied = false
    }
    .sheet(isPresented: $showingAppPicker) {
      DevPilotApplicationPickerSheet(
        title: "选择排除应用",
        existingBundleIDs: model.settings.userExcludedBundleIDs,
        normalizeBundleIDs: ClipboardSettings.normalizedExclusions,
        onConfirm: { ids in
          model.updateExclusions(model.settings.userExcludedBundleIDs.union(ids))
          showingAppPicker = false
        },
        onCancel: { showingAppPicker = false }
      )
    }
    .sheet(isPresented: $showingMCPAppPicker) {
      DevPilotApplicationPickerSheet(
        title: "选择 MCP 屏蔽应用",
        existingBundleIDs: model.settings.mcpSourceAppBlocklist,
        normalizeBundleIDs: ClipboardSettings.normalizedExclusions,
        onConfirm: { ids in
          model.updateMCPSourceAppBlocklist(model.settings.mcpSourceAppBlocklist.union(ids))
          showingMCPAppPicker = false
        },
        onCancel: { showingMCPAppPicker = false }
      )
    }
    .sheet(item: $ruleEditorRequest) { request in
      ClipboardAutomationRuleEditorSheet(
        existingRule: request.rule,
        nextSortOrder: request.nextSortOrder,
        onSave: { rule in
          let saved = model.upsertAutomationRule(rule)
          if saved { ruleEditorRequest = nil }
          return saved
        },
        onCancel: { ruleEditorRequest = nil }
      )
    }
    .sheet(item: $snippetEditorRequest) { request in
      ClipboardSnippetEditorSheet(
        existingSnippet: request.snippet,
        existingSnippets: snippetCatalog.snippets,
        onSave: { snippet in
          let saved = upsertSnippet(snippet)
          if saved { snippetEditorRequest = nil }
          return saved
        },
        onCancel: { snippetEditorRequest = nil }
      )
    }
    .sheet(item: $backupRequest) { request in
      ClipboardBackupSheet(model: model, request: request, activeWrite: $backupWrite) { message in
        backupMessage = message
        if backupRequest?.id == request.id { backupRequest = nil }
      }
    }
    .alert(item: $confirmation) { request in
      if case .diskCleanup(let preview) = request, preview.rows.isEmpty {
        return Alert(
          title: Text("没有符合条件的本机历史"), message: Text(preview.scope),
          dismissButton: .default(Text("好")))
      }
      return Alert(
        title: Text(request.title),
        message: Text(confirmationMessage(request)),
        primaryButton: request.isDestructive
          ? .destructive(Text(request.buttonTitle)) { perform(request) }
          : .default(Text(request.buttonTitle)) { perform(request) },
        secondaryButton: .cancel(Text("取消")))
    }
  }

  private func dashboard(wide: Bool) -> some View {
    VStack(alignment: .leading, spacing: 26) {
      HStack(alignment: .center) {
        DevPilotSettingsTitle(
          title: "剪贴板", subtitle: "管理复制记录、保留时间和排除应用。", symbol: "list.clipboard")
        Spacer(minLength: 8)
        DevPilotStatusBadge(
          text: model.captureStatus == .monitoring ? "正在采集" : model.captureStatus.message,
          systemImage: model.captureStatus == .monitoring ? "circle.inset.filled" : "info.circle",
          color: model.captureStatus == .monitoring ? palette.success : palette.sub
        )
        .accessibilityIdentifier("devpilot.clipboard.settings.captureStatus")
      }
      if model.preferencesNeedReset {
        Button("重置剪贴板设置…") { confirmation = .resetPreferences }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.clipboard.resetPreferences")
      } else {
        usageSection
        if wide {
          HStack(alignment: .top, spacing: 24) {
            primarySettings.frame(minWidth: 490, maxWidth: .infinity)
            privacySection.frame(width: 292)
          }
        } else {
          primarySettings
          privacySection
        }
      }
      if let status = model.operationStatus {
        Label(
          status.message,
          systemImage: status.isError ? "exclamationmark.circle" : "checkmark.circle"
        )
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(status.isError ? palette.warning : palette.success)
        .accessibilityIdentifier("devpilot.clipboard.settings.status")
      }
    }
  }

  private var primarySettings: some View {
    VStack(alignment: .leading, spacing: 26) {
      storageSection
      captureSection
      panelSection
      backupSection
      ocrSection
      automationSection
      snippetsSection
      mcpSection
      shortcutSection
    }
  }

  private var panelSection: some View {
    DevPilotSettingsSection(title: "历史面板") {
      settingsGroup {
        settingsRow(
          "面板弹出位置",
          detail: "仅使用系统屏幕与光标信息，无需辅助功能权限。",
          icon: "rectangle.center.inset.filled"
        ) {
          Picker(
            "面板弹出位置",
            selection: Binding(
              get: { model.settings.panelPositionMode },
              set: { model.updatePanelPositionMode($0) })
          ) {
            ForEach(ClipboardPanelPositionMode.allCases, id: \.self) { mode in
              Text(mode.title).tag(mode)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .frame(width: DevPilotMetrics.pickerWidth)
          .accessibilityIdentifier("devpilot.clipboard.positionMode")
        }
        if model.settings.panelWidth != nil || model.settings.panelHeight != nil {
          let savedWidth = Int(
            (model.settings.panelWidth ?? ClipboardSettings.defaultPanelWidth).rounded())
          let savedHeight = Int(
            (model.settings.panelHeight ?? ClipboardSettings.defaultPanelHeight).rounded())
          separator
          settingsRow(
            "已保存面板尺寸",
            detail: "当前记忆为 \(savedWidth) × \(savedHeight)，重置后恢复默认尺寸。",
            icon: "arrow.up.left.and.arrow.down.right"
          ) {
            Button("重置面板尺寸", action: model.resetPanelSize)
              .buttonStyle(DevPilotButtonStyle(prominent: false))
              .accessibilityIdentifier("devpilot.clipboard.resetPanelSize")
          }
        }
      }
    }
  }

  private var captureSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("历史采集").font(DevPilotTypography.sectionTitle).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 4)
        if let onOpenHistory {
          Button(action: onOpenHistory) { Label("打开历史", systemImage: "clock.arrow.circlepath") }
            .buttonStyle(DevPilotButtonStyle())
        }
        captureActions
      }
      settingsGroup {
        settingsRow(
          "记录新复制的内容", detail: "只采集开启后复制的内容。", icon: "clipboard"
        ) {
          Toggle(
            "记录之后复制的文本与图片",
            isOn: Binding(
              get: { model.settings.captureEnabled },
              set: { enabled in
                if enabled {
                  confirmation = .enableCapture
                } else {
                  model.setCaptureEnabled(false)
                }
              })
          )
          .labelsHidden()
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
          .accessibilityIdentifier("devpilot.clipboard.captureEnabled")
        }
        separator
        let imageLimit = ClipboardEntry.formattedByteSize(ClipboardCapturePolicy.maximumImageBytes)
        settingsRow("记录图片", detail: "以 PNG 保存，单张上限 \(imageLimit)。", icon: "photo") {
          Toggle(
            "记录复制的图片（PNG，单张上限 \(imageLimit)）",
            isOn: Binding(
              get: { model.settings.captureImages },
              set: { model.setCaptureImagesEnabled($0) })
          )
          .labelsHidden()
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
          .accessibilityIdentifier("devpilot.clipboard.captureImages")
        }
      }
    }
  }

  @ViewBuilder
  private var captureActions: some View {
    switch model.captureStatus {
    case .monitoring:
      Button(action: model.pauseFor15Minutes) { Label("暂停 15 分钟", systemImage: "pause") }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.clipboard.pause")
    case .paused:
      Button("恢复采集", action: model.retryCapture)
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.clipboard.resume")
    case .permissionDenied, .readUnavailable:
      Button("打开系统设置", action: model.openPermissionSettings)
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.clipboard.permissions")
      Button("重试", action: model.retryCapture)
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.clipboard.retryCapture")
    case .disabled, .sessionUnavailable, .storageUnavailable, .settingsUnavailable:
      EmptyView()
    }
  }

  private var storageDetail: String {
    if model.storageFault { return "本机存储不可用。修复后才能继续保存。" }
    return model.settings.storageMode == .disk
      ? "新历史保存在当前账户的本机磁盘。"
      : "历史只在本次运行中保留，退出时固定项也会消失。"
  }

  private var storageSection: some View {
    DevPilotSettingsSection(title: "保存与清理") {
      settingsGroup {
        settingsRow("保存方式", detail: storageDetail, icon: "externaldrive") {
          Picker(
            "保存方式",
            selection: Binding(
              get: { model.settings.storageMode },
              set: { mode in
                guard mode != model.settings.storageMode else { return }
                if mode == .disk {
                  confirmation = .enableDisk
                } else {
                  Task {
                    if let rows = await model.sessionRemovals() {
                      prepareRemoval(.returnToSession, rows: rows)
                    }
                  }
                }
              })
          ) {
            Text("仅本次运行").tag(ClipboardStorageMode.session)
            Text("退出后保留").tag(ClipboardStorageMode.disk)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .frame(width: 216)
          .disabled(model.storageFault)
          .accessibilityIdentifier("devpilot.clipboard.diskEnabled")
        }
        separator
        settingsRow("保留时长", detail: retentionDetail, icon: "calendar") {
          Picker(
            "普通历史保留时间",
            selection: Binding(
              get: { model.settings.retention },
              set: { retention in
                guard retention != model.settings.retention else { return }
                Task {
                  guard let preview = await model.previewRetention(retention) else { return }
                  if preview.count > 0 || retention == .forever
                    || model.settings.retention == .forever
                  {
                    retentionPreview = preview
                    confirmation = retention == .forever ? .permanent : .changeRetention
                  } else {
                    await model.setRetention(retention, confirming: preview)
                  }
                }
              })
          ) {
            if model.settings.storageMode == .disk {
              Text(retentionTitle(.forever)).tag(ClipboardRetention.forever)
              Divider()
            }
            ForEach(ClipboardRetention.allCases.filter { $0 != .forever }, id: \.self) { value in
              Text(retentionTitle(value)).tag(value)
            }
          }
          .disabled(model.storageFault)
          .labelsHidden()
          .pickerStyle(.menu)
          .frame(width: 110)
          .accessibilityIdentifier("devpilot.clipboard.retention")
        }
        separator
        diskLimitRow
        separator
        settingsRow("自动清空系统剪贴板", detail: "仅清空系统剪贴板，绝不删除已保存历史；延时自动重设仅在采集活跃时生效（受 macOS 限制，校验与清空之间存在极窄竞态窗口）。", icon: "timer") {
          Picker(
            "自动清空延时",
            selection: Binding(
              get: { model.settings.autoClearDelay },
              set: { model.setAutoClearDelay($0) })
          ) {
            ForEach(ClipboardAutoClearDelay.allCases, id: \.self) { delay in
              Text(delay.title).tag(delay)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .frame(width: 110)
          .accessibilityIdentifier("devpilot.clipboard.autoClearDelay")
        }
        separator
        settingsRow("休眠或锁屏时清空", detail: "在睡眠、息屏、锁屏或会话失活时清空系统剪贴板。", icon: "lock.fill") {
          Toggle(
            "休眠或锁屏时清空系统剪贴板",
            isOn: Binding(
              get: { model.settings.autoClearOnSleepOrLock },
              set: { model.setAutoClearOnSleepOrLock($0) })
          )
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
          .accessibilityIdentifier("devpilot.clipboard.autoClearOnSleepOrLock")
        }
        separator
        settingsRow("清理历史", detail: "清理前可以检查影响范围。", icon: "trash") {
          Menu("清理选项…") {
            Button("清空普通历史…") {
              prepareRemoval(.clearRegular, rows: model.entries.filter { !$0.isPinned })
            }
            .accessibilityIdentifier("devpilot.clipboard.clearRegular")
            Button("清空全部历史…") { prepareRemoval(.clearAll, rows: model.entries) }
              .accessibilityIdentifier("devpilot.clipboard.clearAll")
          }
          .frame(width: 110)
          .disabled(model.storageFault)
          .foregroundStyle(palette.danger)
        }
        if model.settings.storageMode == .disk, !model.storageFault {
          separator
          diskCleanupSection
        }
        if model.storagePreferencesPending {
          separator
          HStack {
            Text("存储设置已生效，但偏好保存失败。重启后可能使用旧设置。")
              .foregroundStyle(palette.warning)
              .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("重试保存", action: model.retryStoragePreferences)
              .buttonStyle(DevPilotButtonStyle())
              .accessibilityIdentifier("devpilot.clipboard.retryStoragePreferences")
          }
          .padding(.vertical, 12)
        }
        if model.storageFault, model.settings.storageMode == .disk {
          separator
          HStack {
            Button("重试本机存储") { Task { await model.setStorageMode(.disk) } }
              .accessibilityIdentifier("devpilot.clipboard.retryStorage")
            Button("重置本机历史…") { confirmation = .resetDisk }
              .accessibilityIdentifier("devpilot.clipboard.resetStorage")
          }
          .buttonStyle(DevPilotButtonStyle())
          .padding(.vertical, 12)
        }
      }
      .disabled(model.isHistoryBusy)
    }
  }

  private var backupSection: some View {
    DevPilotSettingsSection(title: "加密备份") {
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 10) {
          Text("用密码加密本机保存的历史，导出到新建的 .dpclip 文件。导入也需要该密码，仅写入本机库。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
            .fixedSize(horizontal: false, vertical: true)
          HStack(spacing: 8) {
            Button("导出备份…") { chooseBackupFile(.export) }
              .accessibilityIdentifier("devpilot.clipboard.backup.export")
            Button("合并导入…") { chooseBackupFile(.merge) }
              .accessibilityIdentifier("devpilot.clipboard.backup.merge")
            Button("替换恢复…") { chooseBackupFile(.replace) }
              .accessibilityIdentifier("devpilot.clipboard.backup.replace")
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(!canUseBackup)
          if model.storageFault {
            Text("请先在「保存与清理」中修复本机存储。")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
          } else if model.settings.storageMode == .session {
            Text("备份和恢复需要本机存储。仅在本次运行中保留的历史不包含在备份中。")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
            Button("启用本机存储…") { confirmation = .enableDisk }
              .buttonStyle(DevPilotButtonStyle())
              .disabled(model.isHistoryBusy)
              .accessibilityIdentifier("devpilot.clipboard.backup.enableDisk")
          }
          if let progress = model.backupProgress {
            ClipboardBackupProgressView(progress: progress)
          }
          if let backupMessage {
            Text(verbatim: backupMessage).font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
              .accessibilityIdentifier("devpilot.clipboard.backup.status")
          }
        }
      }
    }
  }

  private var canUseBackup: Bool {
    model.settings.storageMode == .disk && !model.storageFault && !model.isHistoryBusy
      && backupWrite == nil
  }

  private func chooseBackupFile(_ action: ClipboardBackupRequest.Action) {
    guard canUseBackup else { return }
    backupMessage = nil
    let panel: NSSavePanel
    if action == .export {
      let save = NSSavePanel()
      save.nameFieldStringValue = "Clipboard.dpclip"
      save.message = "请选择尚不存在的文件名。导出会创建新文件。"
      panel = save
    } else {
      let open = NSOpenPanel()
      open.canChooseDirectories = false
      open.allowsMultipleSelection = false
      panel = open
    }
    panel.title = action.title
    panel.allowedContentTypes = [UTType(filenameExtension: "dpclip") ?? .data]
    guard panel.runModal() == .OK, let url = panel.url, canUseBackup else { return }
    guard url.pathExtension.lowercased() == "dpclip" else {
      backupMessage = "请选择扩展名为 .dpclip 的文件。"
      return
    }
    if action == .export, !Self.canCreateBackup(at: url) {
      backupMessage = "无法使用该文件名。请选择尚不存在的 .dpclip 文件。"
      return
    }
    backupRequest = ClipboardBackupRequest(action: action, url: url)
  }

  private static func canCreateBackup(at url: URL) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var info = stat()
      return lstat(path, &info) == -1 && errno == ENOENT
    }
  }

  private func dismissBackup() {
    backupWrite?.task.cancel()
    backupRequest = nil
  }

  private var ocrSection: some View {
    DevPilotSettingsSection(title: "图片文字识别") {
      settingsGroup {
        settingsRow(
          "自动识别新图片", detail: "开启后在本机识别新采集图片中的中文和英文，供搜索使用。",
          icon: "text.viewfinder"
        ) {
          Toggle(
            "自动识别新图片",
            isOn: Binding(get: { model.automaticOCR }, set: { model.setAutomaticOCR($0) })
          )
          .labelsHidden()
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
          .disabled(model.storageFault || model.isHistoryBusy)
          .accessibilityIdentifier("devpilot.clipboard.ocr.automatic")
        }
        separator
        settingsRow(
          "识别已有图片", detail: "仅处理缺少文字索引的图片。仅会话图片的索引随会话保留。",
          icon: "photo.on.rectangle"
        ) {
          if model.isIndexing {
            Button("取消批量识别", action: model.cancelIndexing)
              .accessibilityIdentifier("devpilot.clipboard.ocr.cancelIndexing")
          } else {
            Button("开始批量识别", action: model.indexMissingImages)
              .disabled(model.storageFault || model.isHistoryBusy)
              .accessibilityIdentifier("devpilot.clipboard.ocr.indexMissing")
          }
        }
        .buttonStyle(DevPilotButtonStyle())
        if model.isIndexing || model.ocrMessage != nil {
          HStack(spacing: 8) {
            if model.isIndexing {
              ProgressView().controlSize(.small)
                .accessibilityLabel("正在识别图片")
                .accessibilityIdentifier("devpilot.clipboard.ocr.progress")
            }
            Text(verbatim: model.ocrMessage ?? "正在识别图片…")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
              .accessibilityIdentifier("devpilot.clipboard.ocr.status")
          }
          .padding(.bottom, 12)
        }
      }
    }
  }

  private var proposedDiskLimit: Int? {
    guard let draft = diskLimitDraft,
      let value = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)),
      ClipboardHistoryRepository.diskLimitMiBRange.contains(value)
    else { return nil }
    return value
  }

  private var diskLimitRow: some View {
    let range = ClipboardHistoryRepository.diskLimitMiBRange
    let hasInvalidDraft = diskLimitDraft != nil && proposedDiskLimit == nil
    return settingsRow(
      "磁盘容量上限", detail: "输入 \(range.lowerBound)–\(range.upperBound) MiB 之间的整数。",
      icon: "gauge.with.dots.needle.67percent"
    ) {
      VStack(alignment: .trailing, spacing: 4) {
        HStack(spacing: 8) {
          TextField(
            "磁盘容量上限（MiB）",
            text: Binding(
              get: { diskLimitDraft ?? String(model.settings.diskLimitMiB) },
              set: { diskLimitDraft = $0 })
          )
          .multilineTextAlignment(.trailing)
          .monospacedDigit()
          .frame(width: 64)
          .accessibilityIdentifier("devpilot.clipboard.diskLimitMiB")
          .onSubmit(saveDiskLimit)
          Text("MiB").foregroundStyle(palette.sub)
          Button("应用", action: saveDiskLimit)
            .buttonStyle(DevPilotButtonStyle())
            .disabled(proposedDiskLimit == nil || proposedDiskLimit == model.settings.diskLimitMiB)
            .accessibilityIdentifier("devpilot.clipboard.applyDiskLimit")
        }
        if hasInvalidDraft {
          Text("请输入范围内的整数").font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.warning)
        }
      }
      .disabled(model.storageFault)
    }
  }

  private func saveDiskLimit() {
    guard !model.storageFault, !model.isHistoryBusy,
      let value = proposedDiskLimit, value != model.settings.diskLimitMiB
    else { return }
    let submittedDraft = diskLimitDraft
    Task {
      await model.setDiskLimitMiB(value)
      if diskLimitDraft == submittedDraft, model.settings.diskLimitMiB == value {
        diskLimitDraft = nil
      }
    }
  }

  private var diskCleanupSection: some View {
    DisclosureGroup("按来源和类型清理本机历史", isExpanded: $cleanupExpanded) {
      if cleanupExpanded {
        VStack(alignment: .leading, spacing: 10) {
          Picker("来源应用", selection: $cleanupSourceKey) {
            Text("全部来源").tag(nil as String?)
            ForEach(cleanupSourceKeys, id: \.self) { key in
              Text(Self.sourceTitle(key)).tag(Optional(key))
            }
          }
          .accessibilityIdentifier("devpilot.clipboard.cleanupSource")
          Picker("内容类型", selection: $cleanupCategory) {
            Text("全部类型").tag(nil as ClipboardContentCategory?)
            ForEach(ClipboardContentCategory.allCases, id: \.self) { category in
              Text(category.title).tag(Optional(category))
            }
          }
          .accessibilityIdentifier("devpilot.clipboard.cleanupCategory")
          HStack {
            Text("包括固定项").font(DevPilotTypography.body)
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            Toggle("包括固定项", isOn: $cleanupIncludesPinned)
              .toggleStyle(.switch).labelsHidden().tint(palette.primary)
              .accessibilityIdentifier("devpilot.clipboard.cleanupIncludesPinned")
          }
          Button("预览清理…", action: previewDiskCleanup)
            .buttonStyle(DevPilotButtonStyle())
            .accessibilityIdentifier("devpilot.clipboard.previewDiskCleanup")
        }
        .padding(.top, 10)
      }
    }
    .padding(.vertical, 12)
    .accessibilityIdentifier("devpilot.clipboard.diskCleanup")
  }

  private var cleanupSourceKeys: [String] {
    var keys = Set(model.entries.lazy.filter(\.isPersisted).map(\.sourceKey))
    if let cleanupSourceKey { keys.insert(cleanupSourceKey) }
    return keys.sorted()
  }

  nonisolated private static func sourceTitle(_ key: String) -> String {
    key.isEmpty ? "未知来源" : key
  }

  private func previewDiskCleanup() {
    let rows = model.cleanupRows(
      sourceKey: cleanupSourceKey, category: cleanupCategory, includingPinned: cleanupIncludesPinned
    )
    let contentBytes = rows.reduce(0) { $0 + $1.contentBytes }
    confirmation = .diskCleanup(
      DiskCleanupPreview(
        sourceKey: cleanupSourceKey, category: cleanupCategory,
        includingPinned: cleanupIncludesPinned, contentBytes: contentBytes,
        rows: rows))
  }

  private func retentionTitle(_ retention: ClipboardRetention) -> String {
    return retention.days.map { "\($0) 天" } ?? "永久保留"
  }

  private var retentionDetail: String {
    if model.settings.storageMode == .session { return "选择退出后保留，可开启永久保留。" }
    if model.settings.retention == .forever { return "已保存记录只由你清理，容量满时拒收新内容。" }
    return "固定项不按时间清理。达到容量上限时优先清理较早的普通记录。"
  }

  private var usageSection: some View {
    let usage = model.usage
    let bytes = ClipboardEntry.formattedByteSize
    return VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("存储空间").font(DevPilotTypography.sectionTitle).accessibilityAddTraits(.isHeader)
        Spacer()
        if model.diskUsage != nil && !model.storageFault {
          Button("在访达中显示", systemImage: "folder") { model.revealHistory() }
            .accessibilityIdentifier("devpilot.clipboard.reveal")
        }
        Button("刷新", systemImage: "arrow.clockwise") { Task { await model.reloadHistory() } }
          .disabled(model.isHistoryBusy || model.storageFault)
      }
      .buttonStyle(DevPilotButtonStyle())
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 10) {
          if model.storageFault {
            Label("磁盘统计不可用，以下为上次读取的历史。", systemImage: "exclamationmark.triangle")
              .foregroundStyle(palette.warning)
          }
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(bytes(usage.all.bytes)).font(.system(size: 25, weight: .semibold))
            Text("历史内容 · \(usage.all.count) 条").foregroundStyle(palette.sub)
            Spacer(minLength: 0)
            if usage.pinned.count > 0 {
              Text("固定 \(usage.pinned.count) 条").foregroundStyle(palette.sub)
            }
          }
          .monospacedDigit()
          .accessibilityElement(children: .combine)
          contentDistribution(usage)
          if !model.storageFault, let disk = model.diskUsage {
            DevPilotSettingsDivider()
            let used = bytes(disk.fileBytes - disk.reusableBytes)
            Text(
              "磁盘占用 \(bytes(disk.allocatedBytes)) · 库内已用 \(used) / \(model.settings.diskLimitMiB) MiB"
            )
            .fontWeight(.medium)
            Text(
              "数据库 \(bytes(disk.fileBytes)) · 可复用 \(bytes(disk.reusableBytes)) · 已保存 \(usage.saved.count) 条（\(bytes(usage.saved.bytes))） · 仅会话 \(usage.all.count - usage.saved.count) 条"
            )
            .foregroundStyle(palette.sub)
            .fixedSize(horizontal: false, vertical: true)
            if model.settings.retention == .forever {
              Text(libraryLimits).foregroundStyle(palette.sub)
            }
          } else if !model.storageFault {
            Text(model.settings.storageMode == .disk ? "正在读取磁盘统计…" : "仅本次运行 · 当前未使用磁盘库")
              .foregroundStyle(palette.sub)
          }
          if let warning = model.capacityWarning {
            Label(warning, systemImage: "exclamationmark.triangle")
              .foregroundStyle(palette.warning)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("devpilot.clipboard.capacityWarning")
          }
          if usage.all.count > 0 {
            DisclosureGroup("按来源应用查看（\(usage.sources.count)）") {
              LazyVStack(spacing: 10) {
                ForEach(usage.sources.keys.sorted(), id: \.self) { key in
                  if let total = usage.sources[key] {
                    sourceUsageRow(Self.sourceTitle(key), total)
                  }
                }
              }.padding(.top, 8)
            }
          }
        }.font(DevPilotTypography.rowSubtitle)
      }
    }.accessibilityIdentifier("devpilot.clipboard.usage")
  }

  private var libraryLimits: String {
    let bytes = ClipboardEntry.formattedByteSize
    return
      "保存上限 \(ClipboardHistoryRepository.libraryEntries) 条 · 文本 \(bytes(ClipboardHistoryRepository.libraryTextBytes)) · 图片 \(bytes(ClipboardHistoryRepository.libraryImageBytes))"
  }

  private func categoryColor(_ category: ClipboardContentCategory) -> Color {
    switch category {
    case .text: .blue
    case .link: .teal
    case .code: .purple
    case .color: .orange
    case .image: .pink
    }
  }

  private func contentDistribution(_ usage: ClipboardUsage) -> some View {
    let categories = ClipboardContentCategory.allCases.filter { usage.categories[$0] != nil }
    return VStack(alignment: .leading, spacing: 10) {
      GeometryReader { proxy in
        HStack(spacing: 0) {
          ForEach(categories, id: \.self) { category in
            if let total = usage.categories[category], usage.all.bytes > 0 {
              Rectangle().fill(categoryColor(category))
                .frame(width: proxy.size.width * CGFloat(total.bytes) / CGFloat(usage.all.bytes))
            }
          }
        }
      }
      .frame(height: 12)
      .background(palette.separator)
      .clipShape(Capsule())
      .accessibilityHidden(true)
      if !categories.isEmpty {
        let legend = ForEach(categories, id: \.self) { category in
          if let total = usage.categories[category] {
            HStack(spacing: 5) {
              RoundedRectangle(cornerRadius: 2).fill(categoryColor(category))
                .frame(width: 10, height: 10).accessibilityHidden(true)
              Text("\(category.title) \(total.count) 条").foregroundStyle(palette.sub)
              Text(ClipboardEntry.formattedByteSize(total.bytes)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
          }
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 20) { legend }
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 174), alignment: .leading)], spacing: 8) {
            legend
          }
        }
      }
    }
  }

  private func sourceUsageRow(_ name: String, _ total: ClipboardUsage.Total) -> some View {
    HStack(spacing: 10) {
      Text(name).lineLimit(1).truncationMode(.middle).help(name)
      Spacer(minLength: 4)
      Text("\(total.count) 条 · \(ClipboardEntry.formattedByteSize(total.bytes))")
        .monospacedDigit().frame(minWidth: 120, alignment: .trailing)
    }.accessibilityElement(children: .combine)
  }

  private var automationSection: some View {
    DevPilotSettingsSection(title: "自动整理规则") {
      settingsGroup {
        if model.automationNeedsReset {
          HStack(alignment: .center, spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Image(systemName: "exclamationmark.shield")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.warning)
              .frame(width: 20)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text("自动整理规则配置无法读取")
                .font(DevPilotTypography.rowTitle)
              Text("已安全暂停。重置后将清空损坏配置并保持关闭，不会删除已有历史。")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.sub)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            Button("重置规则配置", action: model.resetAutomationPreferences)
              .buttonStyle(DevPilotButtonStyle(prominent: false))
              .accessibilityIdentifier("devpilot.clipboard.resetAutomationRules")
          }
          .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          .frame(minHeight: DevPilotMetrics.rowMinHeight)
        } else {
          settingsRow(
            "启用采集后自动整理",
            detail: "仅支持跳过采集或添加分组、标签与收藏；不修改原文，不自动固定。",
            icon: "slider.horizontal.3"
          ) {
            Toggle(
              "启用采集后自动整理",
              isOn: Binding(
                get: { model.automationCatalog.autoRulesEnabled },
                set: { model.updateAutomationEnabled($0) })
            )
            .labelsHidden()
            .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
            .accessibilityIdentifier("devpilot.clipboard.autoRulesEnabled")
          }
          separator
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
              Text("规则列表（\(model.automationCatalog.rules.count) / \(ClipboardAutomationCatalog.maxRules)）")
                .font(DevPilotTypography.rowTitle)
              Spacer(minLength: 8)
              Button {
                let nextOrder = (model.automationCatalog.rules.map(\.sortOrder).max() ?? -1) + 1
                ruleEditorRequest = ClipboardRuleEditorRequest(rule: nil, nextSortOrder: nextOrder)
              } label: {
                Label("新建规则", systemImage: "plus.circle")
              }
              .buttonStyle(DevPilotButtonStyle(prominent: false))
              .disabled(model.automationCatalog.rules.count >= ClipboardAutomationCatalog.maxRules)
              .accessibilityIdentifier("devpilot.clipboard.addAutomationRule")
            }

            if model.automationCatalog.rules.isEmpty {
              Text("暂无自动整理规则。点击「新建规则」按条件自动跳过采集或添加分组、标签与收藏。")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            } else {
              VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(model.automationCatalog.rules.enumerated()), id: \.element.id) {
                  index, rule in
                  automationRuleRow(rule)
                  if index < model.automationCatalog.rules.count - 1 {
                    DevPilotSettingsDivider()
                  }
                }
              }
            }
          }
          .padding(.vertical, 14)
        }
      }
    }
  }

  private func automationRuleRow(_ rule: ClipboardCaptureRule) -> some View {
    HStack(alignment: .center, spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Toggle(
        "启用规则 \(rule.name)",
        isOn: Binding(
          get: { rule.enabled },
          set: { enabled in
            var updated = rule
            updated.enabled = enabled
            _ = model.upsertAutomationRule(updated)
          })
      )
      .labelsHidden()
      .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))

      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: rule.name)
          .font(DevPilotTypography.rowTitle)
          .lineLimit(1)
        Text(verbatim: Self.ruleSummary(rule))
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
      }

      Spacer(minLength: DevPilotMetrics.controlTrailingGap)

      Button("编辑") {
        ruleEditorRequest = ClipboardRuleEditorRequest(rule: rule, nextSortOrder: rule.sortOrder)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))

      Button("删除") {
        model.deleteAutomationRule(id: rule.id)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
    }
    .padding(.vertical, 10)
    .accessibilityElement(children: .contain)
  }

  private static func ruleSummary(_ rule: ClipboardCaptureRule) -> String {
    let logic = rule.matchLogic == .all ? "满足全部" : "满足任一"
    let conditions = rule.conditions.map(conditionSummary).joined(separator: "、")
    let actions = rule.actions.map(actionSummary).joined(separator: "、")
    return "\(logic)：\(conditions) → \(actions)"
  }

  private static func conditionSummary(_ condition: ClipboardCaptureRule.Condition) -> String {
    switch condition {
    case .entryKind(let kind):
      return "类型「\(kind.title)」"
    case .formatTag(let tag):
      return "格式「\(tag.title)」"
    case .sourceBundleIDs(let ids):
      return "来源应用 \(ids.count) 个"
    case .containsText(let text):
      return "包含「\(text)」"
    case .textPrefix(let text):
      return "前缀「\(text)」"
    case .textSuffix(let text):
      return "后缀「\(text)」"
    }
  }

  private static func actionSummary(_ action: ClipboardCaptureRule.Action) -> String {
    switch action {
    case .skipCapture:
      return "跳过采集"
    case .assignGroup(let group):
      return "分组「\(group)」"
    case .addTags(let tags):
      return "标签「\(tags.joined(separator: ", "))」"
    case .setFavorite:
      return "收藏"
    }
  }

  private var snippetsSection: some View {
    DevPilotSettingsSection(title: "快捷文本片段") {
      settingsGroup {
        if snippetsNeedReset {
          HStack(alignment: .center, spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Image(systemName: "text.badge.xmark")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.warning)
              .frame(width: 20)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text("快捷文本片段配置无法读取")
                .font(DevPilotTypography.rowTitle)
              Text("已安全暂停。重置后将清空损坏配置，不会影响剪贴板历史。")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.sub)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            Button("重置片段配置", action: resetSnippets)
              .buttonStyle(DevPilotButtonStyle(prominent: false))
              .accessibilityIdentifier("devpilot.clipboard.resetSnippets")
          }
          .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          .frame(minHeight: DevPilotMetrics.rowMinHeight)
        } else {
          VStack(alignment: .leading, spacing: 12) {
            snippetPlaceholderHintBar

            DevPilotSettingsDivider()

            HStack(spacing: 8) {
              Text("片段列表（\(snippetCatalog.snippets.count) / \(TextSnippetCatalog.maxSnippets)）")
                .font(DevPilotTypography.rowTitle)
              Spacer(minLength: 8)
              if !snippetCatalog.snippets.isEmpty {
                addSnippetButton
              }
            }

            if snippetCatalog.snippets.isEmpty {
              VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
                  Image(systemName: "text.quote")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.muted)
                    .frame(width: 20)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                  VStack(alignment: .leading, spacing: 4) {
                    Text("暂无快捷文本片段")
                      .font(DevPilotTypography.rowTitle)
                    Text("添加常用提交头、时间戳或排查模板，随后可通过 /snip 选择器复制展开。")
                      .font(DevPilotTypography.rowSubtitle)
                      .foregroundStyle(palette.sub)
                      .fixedSize(horizontal: false, vertical: true)
                  }
                }
                HStack(spacing: 8) {
                  Button(action: addStarterSnippets) {
                    Label("添加示例片段", systemImage: "text.badge.plus")
                  }
                  .buttonStyle(DevPilotButtonStyle(prominent: false))
                  .accessibilityIdentifier("devpilot.clipboard.addStarterSnippets")
                  addSnippetButton
                }
                .padding(.leading, 32)
              }
              .padding(.vertical, 6)
            } else {
              VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(snippetCatalog.snippets.enumerated()), id: \.element.id) {
                  index, snippet in
                  snippetRow(snippet)
                  if index < snippetCatalog.snippets.count - 1 {
                    DevPilotSettingsDivider()
                  }
                }
              }
            }

            if let snippetFeedback {
              Text(verbatim: snippetFeedback)
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(snippetFeedbackIsError ? palette.danger : palette.sub)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("devpilot.clipboard.snippets.feedback")
            }
          }
          .padding(.vertical, 14)
        }
      }
    }
  }

  private var addSnippetButton: some View {
    Button {
      snippetEditorRequest = ClipboardSnippetEditorRequest(snippet: nil)
    } label: {
      Label("新建片段", systemImage: "plus.square")
    }
    .buttonStyle(DevPilotButtonStyle(prominent: false))
    .disabled(snippetCatalog.snippets.count >= TextSnippetCatalog.maxSnippets)
    .accessibilityIdentifier("devpilot.clipboard.addSnippet")
  }

  private var snippetPlaceholderHintBar: some View {
    let tokens = ClipboardSnippetEditorSheet.supportedPlaceholders
    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 8) {
        Image(systemName: "curlybraces")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(palette.muted)
          .frame(width: 18)
          .accessibilityHidden(true)
        Text("仅通过 /snip 选择器复制展开，不监听全局按键。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 6) {
          ForEach(tokens, id: \.self) { token in
            snippetPlaceholderChip(token)
          }
        }
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            ForEach(Array(tokens.prefix(4)), id: \.self) { token in
              snippetPlaceholderChip(token)
            }
          }
          HStack(spacing: 6) {
            ForEach(Array(tokens.dropFirst(4)), id: \.self) { token in
              snippetPlaceholderChip(token)
            }
          }
        }
      }
      .padding(.leading, 26)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("devpilot.clipboard.snippets.hint")
  }

  private func snippetPlaceholderChip(_ token: String) -> some View {
    Text(verbatim: token)
      .font(DevPilotTypography.monoSmall)
      .foregroundStyle(palette.text)
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background(palette.panel, in: RoundedRectangle(cornerRadius: 5))
      .overlay {
        RoundedRectangle(cornerRadius: 5)
          .strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .lineLimit(1)
  }

  private func snippetRow(_ snippet: TextSnippet) -> some View {
    HStack(alignment: .center, spacing: DevPilotMetrics.rowHorizontalSpacing) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(verbatim: snippet.name)
            .font(DevPilotTypography.rowTitle)
            .lineLimit(1)
          if !snippet.keyword.isEmpty {
            Text(verbatim: snippet.keyword)
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.accent)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(palette.well, in: RoundedRectangle(cornerRadius: 5))
              .overlay {
                RoundedRectangle(cornerRadius: 5)
                  .strokeBorder(palette.separator, lineWidth: 1)
                  .allowsHitTesting(false)
              }
              .lineLimit(1)
          }
        }
        Text(verbatim: Self.snippetPreview(snippet.body))
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .lineLimit(1)
          .truncationMode(.tail)
      }

      Spacer(minLength: DevPilotMetrics.controlTrailingGap)

      Button("编辑") {
        snippetEditorRequest = ClipboardSnippetEditorRequest(snippet: snippet)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
      .fixedSize(horizontal: true, vertical: false)

      Button("删除") {
        deleteSnippet(id: snippet.id)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.vertical, 10)
    .accessibilityElement(children: .contain)
  }

  private static func snippetPreview(_ body: String) -> String {
    let collapsed = body
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return collapsed.isEmpty ? "（空白内容）" : collapsed
  }

  private func loadSnippets() {
    let loaded = TextSnippetPreferences().load()
    snippetCatalog = loaded.catalog
    snippetsNeedReset = loaded.needsReset
  }

  private func resetSnippets() {
    guard let resetCatalog = TextSnippetPreferences().reset() else {
      snippetFeedback = "无法重置片段配置，请稍后重试。"
      snippetFeedbackIsError = true
      return
    }
    snippetCatalog = resetCatalog
    snippetsNeedReset = false
    snippetFeedback = "已重置快捷文本片段配置。"
    snippetFeedbackIsError = false
  }

  private func addStarterSnippets() {
    guard !snippetsNeedReset else { return }
    var next = snippetCatalog.snippets
    var existingIDs = Set(next.map(\.id))
    var added = 0
    for starter in TextSnippetEngine.starterSnippets() {
      guard next.count < TextSnippetCatalog.maxSnippets else { break }
      if existingIDs.insert(starter.id).inserted {
        next.append(starter)
        added += 1
      }
    }
    guard added > 0 else { return }
    let candidate = TextSnippetCatalog(version: TextSnippetCatalog.currentVersion, snippets: next)
    guard TextSnippetEngine.validate(candidate), TextSnippetPreferences().save(candidate) else {
      snippetFeedback = "无法保存示例片段，请检查配置状态后重试。"
      snippetFeedbackIsError = true
      return
    }
    snippetCatalog = candidate
    snippetFeedback = "已添加 \(added) 个示例片段。"
    snippetFeedbackIsError = false
  }

  private func upsertSnippet(_ snippet: TextSnippet) -> Bool {
    guard !snippetsNeedReset else { return false }
    var next = snippetCatalog.snippets
    if let index = next.firstIndex(where: { $0.id == snippet.id }) {
      next[index] = snippet
    } else {
      guard next.count < TextSnippetCatalog.maxSnippets else { return false }
      next.append(snippet)
    }
    let candidate = TextSnippetCatalog(version: TextSnippetCatalog.currentVersion, snippets: next)
    guard TextSnippetEngine.validate(candidate), TextSnippetPreferences().save(candidate) else {
      snippetFeedback = "无法保存此片段，请检查内容或存储上限后重试。"
      snippetFeedbackIsError = true
      return false
    }
    snippetCatalog = candidate
    snippetFeedback = nil
    snippetFeedbackIsError = false
    return true
  }

  private func deleteSnippet(id: UUID) {
    guard !snippetsNeedReset else { return }
    let next = snippetCatalog.snippets.filter { $0.id != id }
    guard next.count != snippetCatalog.snippets.count else { return }
    let candidate = TextSnippetCatalog(version: TextSnippetCatalog.currentVersion, snippets: next)
    guard TextSnippetEngine.validate(candidate), TextSnippetPreferences().save(candidate) else {
      snippetFeedback = "无法删除此片段，请稍后重试。"
      snippetFeedbackIsError = true
      return
    }
    snippetCatalog = candidate
    snippetFeedback = nil
    snippetFeedbackIsError = false
  }

  private var mcpSection: some View {
    let snippet = ClipboardMCPConfigSnippets.snippet(
      for: selectedMCPClient, socketPath: model.currentMCPSocketPath)
    return DevPilotSettingsSection(title: "AI Agent 接口 (MCP)") {
      settingsGroup {
        settingsRow(
          "启用本地只读 MCP 服务",
          detail: "仅在本机私有 Unix Socket 上提供只读文本与 OCR 访问，默认关闭，出站自动拦截敏感内容。",
          icon: "point.3.connected.trianglepath.dotted"
        ) {
          Toggle(
            "启用本地只读 MCP 服务",
            isOn: Binding(
              get: { model.settings.mcpEnabled },
              set: { model.updateMCPEnabled($0) })
          )
          .labelsHidden()
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
          .disabled(model.storageFault || model.preferencesNeedReset)
          .accessibilityIdentifier("devpilot.clipboard.mcpEnabled")
        }
        separator
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Image(systemName: "bolt.horizontal.circle")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.muted)
              .frame(width: 20)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text("服务状态").font(DevPilotTypography.rowTitle)
              Text("本地只读通信通道运行状态。")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.muted)
            }
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            DevPilotStatusBadge(
              text: model.mcpServerRunning ? "运行中" : "已关闭",
              systemImage: model.mcpServerRunning ? "checkmark.circle.fill" : "minus.circle",
              color: model.mcpServerRunning ? palette.success : palette.sub
            )
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 7))
          }
          if model.mcpServerRunning, let socketPath = model.mcpSocketPath {
            VStack(alignment: .leading, spacing: 3) {
              Text("本地 Socket 路径")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.sub)
              Text(verbatim: socketPath)
                .font(DevPilotTypography.monoSmall)
                .foregroundStyle(palette.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 32)
          }
          if let error = model.mcpServerError {
            Label(error, systemImage: "exclamationmark.octagon")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.danger)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.leading, 32)
          }
        }
        .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
        separator
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Image(systemName: "hand.raised")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.muted)
              .frame(width: 20)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text("MCP 应用黑名单").font(DevPilotTypography.rowTitle)
              Text("列表中的应用仍会在本机正常采集，但对 AI 客户端隐藏。")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            Button("选择应用...") {
              showingMCPAppPicker = true
            }
            .buttonStyle(DevPilotButtonStyle(prominent: false))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("devpilot.clipboard.pickMCPBlockedApp")
          }
          if model.settings.mcpSourceAppBlocklist.isEmpty {
            Text("暂未单独屏蔽任何应用。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.muted)
              .padding(.leading, 32)
          } else {
            VStack(alignment: .leading, spacing: 8) {
              ForEach(model.settings.mcpSourceAppBlocklist.sorted(), id: \.self) { id in
                ExcludedAppRow(
                  bundleID: id,
                  cachedMetadata: excludedAppCache[id],
                  resolve: { resolveExcludedApp(id) },
                  onRemove: {
                    model.updateMCPSourceAppBlocklist(
                      model.settings.mcpSourceAppBlocklist.subtracting([id]))
                  }
                )
              }
            }
            .padding(.leading, 32)
          }
        }
        .padding(.vertical, 14)
        separator
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Image(systemName: "terminal")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.muted)
              .frame(width: 20)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text("客户端配置片段").font(DevPilotTypography.rowTitle)
              Text("仅提供可复制片段，不会自动修改任何外部配置文件。")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            Picker("MCP 客户端", selection: $selectedMCPClient) {
              ForEach(ClipboardMCPClient.allCases) { client in
                Text(client.title).tag(client)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: DevPilotMetrics.pickerWidth)
            .accessibilityIdentifier("devpilot.clipboard.mcpClient")
          }
          ScrollView([.horizontal, .vertical]) {
            Text(verbatim: snippet)
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(palette.text)
              .textSelection(.enabled)
              .padding(12)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .frame(minHeight: 110, maxHeight: 160)
          .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
          .overlay {
            RoundedRectangle(cornerRadius: 8)
              .strokeBorder(palette.separator, lineWidth: 1)
              .allowsHitTesting(false)
          }
          .accessibilityIdentifier("devpilot.clipboard.mcpConfigSnippet")

          HStack(spacing: 12) {
            Button {
              copyMCPConfigSnippet(snippet)
            } label: {
              Label("复制配置", systemImage: "doc.on.doc")
            }
            .buttonStyle(DevPilotButtonStyle(prominent: false))
            .accessibilityIdentifier("devpilot.clipboard.copyMCPConfig")

            if mcpConfigCopied {
              Label("已复制配置片段", systemImage: "checkmark.seal")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.success)
                .accessibilityIdentifier("devpilot.clipboard.copyMCPConfig.feedback")
            }
            Spacer(minLength: 0)
          }
        }
        .padding(.vertical, 14)
      }
    }
  }

  private func copyMCPConfigSnippet(_ snippet: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(snippet, forType: .string)
    mcpConfigCopied = true
    mcpCopyFeedbackTask?.cancel()
    mcpCopyFeedbackTask = Task { @MainActor in
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      mcpConfigCopied = false
      mcpCopyFeedbackTask = nil
    }
  }

  private var shortcutSection: some View {
    DevPilotSettingsSection(title: "全局快捷键") {
      settingsGroup {
        if let onOpenShortcuts {
          settingsRow("打开剪贴板历史", detail: model.hotKeyStatus.message, icon: "keyboard") {
            if let shortcut = model.activeShortcut ?? model.settings.shortcut {
              DevPilotKeycap(title: shortcut.displayName)
            }
            Button(action: onOpenShortcuts) { Label("管理快捷键", systemImage: "keyboard") }
              .buttonStyle(DevPilotButtonStyle())
          }
          .accessibilityIdentifier("devpilot.clipboard.shortcutStatus")
          if let warning = ClipboardShortcutSettingsRow.activeShortcutWarning(model: model) {
            Text(warning).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
              .padding(.bottom, 12)
          }
        } else {
          ClipboardShortcutSettingsRow(model: model).padding(.vertical, 14)
        }
      }
    }
  }

  private var privacySection: some View {
    DevPilotSettingsSection(title: "隐私保护") {
      settingsGroup {
        VStack(spacing: 10) {
          Image(systemName: "checkmark.shield")
            .font(.system(size: 24))
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .background(palette.primary.gradient, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
          Text("仅保存在本机").font(DevPilotTypography.sectionTitle)
          Text("命中敏感信息规则的内容不入库。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
        .padding(.bottom, 20)
        separator
        exclusions.padding(.vertical, 16)
      }
    }
  }

  private var exclusions: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Text("排除应用").font(DevPilotTypography.rowTitle)
        Spacer(minLength: 4)
        Button("选择应用...") {
          showingAppPicker = true
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("devpilot.clipboard.pickExcludedApp")
        Button {
          addingExclusion.toggle()
          exclusionFocused = addingExclusion
        } label: {
          Image(systemName: "plus").frame(width: 18, height: 18)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .accessibilityLabel("添加排除应用")
      }

      if addingExclusion {
        VStack(alignment: .leading, spacing: 8) {
          TextField("应用标识符，例如 com.example.app", text: $exclusionDraft)
            .focused($exclusionFocused)
            .accessibilityIdentifier("devpilot.clipboard.exclusionInput")
            .onSubmit(addExclusion)
          Button("添加", action: addExclusion)
            .buttonStyle(DevPilotButtonStyle())
            .disabled(newExclusion == nil)
            .accessibilityIdentifier("devpilot.clipboard.addExclusion")
        }
      }

      let defaults = ClipboardCapturePolicy.defaultExcludedBundleIDs
      ForEach(["1Password", "Bitwarden", "钥匙串访问"], id: \.self) { name in
        HStack(spacing: 8) {
          Image(systemName: "lock.shield")
            .foregroundStyle(palette.accent)
            .frame(width: 25, height: 25)
            .background(palette.selection, in: RoundedRectangle(cornerRadius: 6))
          Text(verbatim: name).font(.system(size: 13, weight: .medium))
          Spacer()
          Image(systemName: "lock").foregroundStyle(palette.muted)
            .accessibilityLabel("内置排除")
        }
      }
      DisclosureGroup("查看 \(defaults.count) 个默认排除项") {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(defaults.sorted(), id: \.self) { id in
            Text(verbatim: id).font(DevPilotTypography.monoSmall)
              .textSelection(.enabled)
          }
        }
        .padding(.vertical, 8)
      }
      .font(DevPilotTypography.rowSubtitle)
      .foregroundStyle(palette.accent)
      ForEach(model.settings.userExcludedBundleIDs.sorted(), id: \.self) { id in
        ExcludedAppRow(
          bundleID: id,
          cachedMetadata: excludedAppCache[id],
          resolve: { resolveExcludedApp(id) },
          onRemove: {
            model.updateExclusions(model.settings.userExcludedBundleIDs.subtracting([id]))
          }
        )
      }

      DevPilotSettingsDivider()
      Text("根据复制时可见的前台应用排除记录。后台写入的来源可能无法识别。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var separator: some View {
    DevPilotSettingsDivider()
  }

  private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    DevPilotSettingsCardBox {
      VStack(alignment: .leading, spacing: 0, content: content)
    }
  }

  private func settingsRow<Control: View>(
    _ title: String, detail: String, icon: String, @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Image(systemName: icon)
        .font(.system(size: 15, weight: .medium)).foregroundStyle(palette.muted)
        .frame(width: 20).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(DevPilotTypography.rowTitle)
        Text(detail).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: DevPilotMetrics.controlTrailingGap)
      control()
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }

  private var newExclusion: String? {
    guard model.settings.userExcludedBundleIDs.count < 100,
      let normalized = ClipboardSettings.normalizedExclusions([exclusionDraft]).first,
      !model.settings.userExcludedBundleIDs.contains(normalized),
      !ClipboardCapturePolicy.defaultExcludedBundleIDs.contains(normalized)
    else { return nil }
    return normalized
  }

  private func addExclusion() {
    guard let id = newExclusion else { return }
    model.updateExclusions(model.settings.userExcludedBundleIDs.union([id]))
    if model.settings.userExcludedBundleIDs.contains(id) { exclusionDraft = "" }
  }

  private func resolveExcludedApp(_ bundleID: String) -> ExcludedAppMetadata {
    if let cached = excludedAppCache[bundleID] {
      return cached
    }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
      let missing = ExcludedAppMetadata(name: nil, icon: nil)
      excludedAppCache[bundleID] = missing
      return missing
    }
    let bundle = Bundle(url: url)
    let displayName =
      (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let bundleName =
      (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let fileDisplayName =
      FileManager.default.displayName(atPath: url.path)
      .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedName = [displayName, bundleName, fileDisplayName]
      .compactMap { $0 }
      .first(where: { !$0.isEmpty })
    let icon = NSWorkspace.shared.icon(forFile: url.path)
    icon.size = NSSize(width: 20, height: 20)
    let result = ExcludedAppMetadata(name: resolvedName, icon: icon)
    excludedAppCache[bundleID] = result
    return result
  }

  private func prepareRemoval(_ request: Confirmation, rows: [ClipboardEntry]) {
    removalIDs = Set(rows.map(\.id))
    removalBytes = rows.reduce(0) { $0 + $1.contentBytes }
    confirmation = request
  }

  private func confirmationMessage(_ request: Confirmation) -> String {
    switch request {
    case .permanent: return request.message + "\n" + libraryLimits
    case .changeRetention:
      guard let preview = retentionPreview else { return request.message }
      return
        "改为\(retentionTitle(preview.retention))，按时间及容量限制将清理 \(preview.count) 条，共 \(ClipboardEntry.formattedByteSize(preview.bytes))。固定项保留。"
    case .returnToSession, .clearRegular, .clearAll:
      return request.message
        + "\n共 \(removalIDs.count) 条，内容大小 \(ClipboardEntry.formattedByteSize(removalBytes))。"
    default: return request.message
    }
  }

  private func perform(_ request: Confirmation) {
    switch request {
    case .enableCapture: model.setCaptureEnabled(true)
    case .enableDisk: Task { await model.setStorageMode(.disk) }
    case .permanent, .changeRetention:
      guard let preview = retentionPreview else { return }
      Task { await model.setRetention(preview.retention, confirming: preview) }
    case .returnToSession:
      Task { [removalIDs] in await model.setStorageMode(.session, confirming: removalIDs) }
    case .clearRegular:
      Task { [removalIDs] in await model.clear(keepingPinned: true, confirming: removalIDs) }
    case .clearAll:
      Task { [removalIDs] in await model.clear(keepingPinned: false, confirming: removalIDs) }
    case .diskCleanup(let preview):
      Task {
        await model.cleanDisk(
          sourceKey: preview.sourceKey, category: preview.category,
          includingPinned: preview.includingPinned, confirming: preview.rows)
      }
    case .resetPreferences: model.resetPreferences()
    case .resetDisk: Task { await model.resetDisk() }
    }
  }

  private struct DiskCleanupPreview {
    let id = UUID()
    let sourceKey: String?
    let category: ClipboardContentCategory?
    let includingPinned: Bool
    let contentBytes: Int
    let rows: [ClipboardEntry]

    var scope: String {
      let source = sourceKey.map(ClipboardSettingsView.sourceTitle) ?? "全部来源"
      let content = category?.title ?? "全部类型"
      return "\(source) · \(content) · \(includingPinned ? "包括固定项" : "保留固定项")"
    }

    var message: String {
      let bytes = ClipboardEntry.formattedByteSize(contentBytes)
      return "\(scope)\n将删除 \(rows.count) 条本机历史，内容大小 \(bytes)。"
    }
  }

  private enum Confirmation: Identifiable {
    case permanent, changeRetention
    case enableCapture, enableDisk, returnToSession, clearRegular, clearAll, resetPreferences,
      resetDisk
    case diskCleanup(DiskCleanupPreview)

    var id: String {
      if case .diskCleanup(let preview) = self { return preview.id.uuidString }
      return title
    }

    var title: String {
      switch self {
      case .permanent: "永久保留本机历史？"
      case .changeRetention: "更改保留时间？"
      case .enableCapture: "开启剪贴板采集？"
      case .enableDisk: "退出后保留剪贴板历史？"
      case .returnToSession: "切换为会话模式？"
      case .clearRegular: "清空普通历史？"
      case .clearAll: "清空全部历史？"
      case .diskCleanup: "删除这些本机历史？"
      case .resetPreferences: "重置剪贴板设置？"
      case .resetDisk: "重置本机历史？"
      }
    }

    var message: String {
      switch self {
      case .permanent: "已保存的历史将持续保留到手动删除。已有会话记录仍需单独保存。达到上限后，请先清理再继续保存。"
      case .changeRetention: "普通记录将按保留时间及容量上限清理。"
      case .enableCapture:
        "DevPilot 会在后台读取开启后复制的文本与图片。系统可能询问是否允许。来源识别和敏感内容排除有局限。历史按当前保存方式和保留期限处理，可随时暂停或关闭。"
      case .enableDisk:
        "之后复制的文本与图片会保存在当前账户可读的本机磁盘。现有会话条目需要在历史面板中手动保存。"
      case .returnToSession:
        "会清除全部磁盘记录（含固定项）。永久保留将恢复为 7 天，以下统计包含到期的会话记录。"
      case .clearRegular:
        "会删除会话中和磁盘上的普通历史，保留固定项。"
      case .clearAll:
        "会删除会话中和磁盘上的所有历史，包括固定项。"
      case .diskCleanup(let preview): preview.message
      case .resetPreferences:
        "重置后采集保持关闭，保存方式设为「仅本次运行」。磁盘上已有的历史不会被删除。"
      case .resetDisk:
        "会删除磁盘上的历史和固定项，并建立空白的本机历史。"
      }
    }

    var buttonTitle: String {
      switch self {
      case .changeRetention: "确认更改"
      case .enableCapture, .enableDisk, .permanent: "开启"
      case .returnToSession: "清除并切换"
      case .clearRegular, .clearAll: "清空"
      case .diskCleanup: "删除"
      case .resetPreferences, .resetDisk: "重置"
      }
    }

    var isDestructive: Bool {
      switch self {
      case .enableCapture, .enableDisk, .permanent: false
      default: true
      }
    }
  }
}

struct ClipboardShortcutSettingsRow: View {
  @ObservedObject var model: ClipboardController
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        ClipboardHotKeyRecorder(shortcut: model.settings.shortcut, onChoose: model.setHotKey)
          .frame(width: 135, height: 24)
        if let shortcut = ClipboardHotKey.defaultClipboard {
          Button("恢复默认（\(shortcut.displayName)）") { model.setHotKey(shortcut) }
            .disabled(model.activeShortcut == shortcut && model.hotKeyStatus == .registered)
            .accessibilityIdentifier("devpilot.clipboard.resetShortcut")
        }
        if model.settings.shortcut != nil {
          Button("移除") { model.setHotKey(nil) }
            .accessibilityIdentifier("devpilot.clipboard.removeShortcut")
        }
      }
      Text("打开剪贴板历史。按 ↑ ↓ 选择，按回车复制并返回原应用，再按 ⌘V 粘贴。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
      Text(model.hotKeyStatus.message).font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
        .accessibilityIdentifier("devpilot.clipboard.shortcutStatus")
      if let warning = Self.activeShortcutWarning(model: model) {
        Text(warning).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .disabled(model.preferencesNeedReset)
  }

  static func activeShortcutWarning(model: ClipboardController) -> String? {
    guard model.hotKeyStatus == .conflict || model.hotKeyStatus == .unavailable,
      let active = model.activeShortcut
    else { return nil }
    return "原快捷键 \(active.displayName) 仍可使用。"
  }
}

private struct ClipboardBackupRequest: Identifiable {
  enum Action {
    case export, merge, replace

    var title: String {
      switch self {
      case .export: "导出加密备份"
      case .merge: "合并导入"
      case .replace: "替换恢复"
      }
    }
  }

  let id = UUID()
  let action: Action
  let url: URL
}

private struct ClipboardBackupWrite {
  let requestID: UUID
  let task: Task<Void, Never>
}

private struct ClipboardBackupSheet: View {
  @ObservedObject var model: ClipboardController
  let request: ClipboardBackupRequest
  @Binding var activeWrite: ClipboardBackupWrite?
  let onSuccess: (String) -> Void

  private enum PasswordField { case password, repeatedPassword }

  @Environment(\.dismiss) private var dismiss
  @Environment(\.devPilotPalette) private var palette
  @FocusState private var passwordFocus: PasswordField?
  @State private var password = ""
  @State private var repeatedPassword = ""
  @State private var preview: ClipboardBackupPreview?
  @State private var previewTask: Task<Void, Never>?
  @State private var needsLegacyConsent = false
  @State private var allowLegacyText = false
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(request.action.title).font(DevPilotTypography.sectionTitle)
      Text(verbatim: request.url.lastPathComponent)
        .lineLimit(1).truncationMode(.middle).foregroundStyle(palette.sub)
      if isWriting || previewTask != nil {
        if let progress = model.backupProgress {
          ClipboardBackupProgressView(progress: progress)
        } else {
          ProgressView(
            isWriting
              ? (request.action == .export ? "正在加密导出…" : "正在写入本机历史…")
              : "正在验证备份…"
          )
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.clipboard.backup.progress")
        }
      } else if let preview {
        previewDetails(preview)
      } else {
        passwordFields
      }
      if let error {
        Text(verbatim: error).foregroundStyle(palette.danger)
          .accessibilityIdentifier("devpilot.clipboard.backup.error")
      } else if !isWriting, previewTask == nil, !canUseBackup {
        Text("本机历史暂不可用。请等待当前操作完成，或检查本机存储。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      }
      HStack {
        Spacer()
        Button("取消", action: cancel)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.clipboard.backup.cancel")
        if !isWriting, previewTask == nil {
          if let preview {
            Button(
              preview.replacing ? "确认替换" : "确认合并",
              role: preview.replacing ? .destructive : nil
            ) {
              restore(preview)
            }
            .disabled(!canUseBackup)
            .accessibilityIdentifier("devpilot.clipboard.backup.confirm")
          } else {
            Button(request.action == .export ? "加密导出" : "验证并预览", action: submitPassword)
              .disabled(!canUseBackup || !canSubmitPassword)
              .accessibilityIdentifier("devpilot.clipboard.backup.submitPassword")
          }
        }
      }
    }
    .padding(22)
    .frame(width: 440)
    .accessibilityIdentifier("devpilot.clipboard.backup.sheet")
    .onDisappear(perform: clearDraft)
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.sessionDidResignActiveNotification)
    ) { _ in
      cancel()
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
    ) { _ in
      cancel()
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
    ) { _ in
      cancel()
    }
  }

  private var isWriting: Bool { activeWrite?.requestID == request.id }

  private var canUseBackup: Bool {
    model.settings.storageMode == .disk && !model.storageFault && !model.isHistoryBusy
  }

  private var passwordsMatch: Bool { password.utf8.elementsEqual(repeatedPassword.utf8) }

  private var canSubmitPassword: Bool {
    password.count >= 8 && (request.action != .export || passwordsMatch)
      && (!needsLegacyConsent || allowLegacyText)
  }

  @ViewBuilder
  private var passwordFields: some View {
    SecureField(request.action == .export ? "设置备份密码" : "输入备份密码", text: $password)
      .focused($passwordFocus, equals: .password)
      .accessibilityIdentifier("devpilot.clipboard.backup.password")
      .onSubmit {
        if request.action == .export {
          passwordFocus = .repeatedPassword
        } else {
          submitPassword()
        }
      }
      .onAppear { passwordFocus = .password }
    if request.action == .export {
      SecureField("再次输入备份密码", text: $repeatedPassword)
        .focused($passwordFocus, equals: .repeatedPassword)
        .accessibilityIdentifier("devpilot.clipboard.backup.repeatPassword")
        .onSubmit(submitPassword)
      if !repeatedPassword.isEmpty, !passwordsMatch {
        Text("两次输入的密码不一致。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      }
    }
    Text(
      request.action == .export
        ? "密码至少 8 个字符。请保管密码，恢复时需要输入同一密码。"
        : "请输入至少 8 个字符的备份密码。验证通过后才会显示恢复预览。"
    )
    .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
    if needsLegacyConsent {
      Text("此备份含旧版已保存、现被识别为敏感的文字或整理信息。仅在信任此加密备份时勾选，并重新输入密码。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
      Toggle("允许从此加密备份恢复这些敏感信息", isOn: $allowLegacyText)
        .toggleStyle(.checkbox)
        .accessibilityIdentifier("devpilot.clipboard.backup.allowLegacyText")
    }
  }

  private func previewDetails(_ preview: ClipboardBackupPreview) -> some View {
    let size = ClipboardEntry.formattedByteSize(preview.bytes)
    return VStack(alignment: .leading, spacing: 6) {
      Text(preview.replacing ? "替换预览" : "合并预览").font(DevPilotTypography.rowTitle)
      Text("备份含 \(preview.count) 条 · 内容大小 \(size)")
      Text("当前已保存 \(preview.existingCount) 条 · 重复内容 \(preview.duplicateCount) 条")
      Text(
        preview.replacing
          ? "将用备份中的 \(preview.count) 条替换当前已保存的全部 \(preview.existingCount) 条（含固定项）。仅会话历史保留。"
          : "相同内容保留本机版本，将新增 \(preview.count - preview.duplicateCount) 条。仅会话历史保留。"
      )
      .foregroundStyle(preview.replacing ? palette.danger : palette.sub)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityIdentifier("devpilot.clipboard.backup.preview")
  }

  private func submitPassword() {
    guard canUseBackup, !isWriting, previewTask == nil, preview == nil, canSubmitPassword
    else { return }
    let enteredPassword = password
    password = ""
    repeatedPassword = ""
    error = nil
    if request.action == .export {
      performWrite(success: "已导出加密备份。") {
        try await model.exportBackup(to: request.url, password: enteredPassword)
      }
    } else {
      let legacyConsent = allowLegacyText
      allowLegacyText = false
      previewTask = Task {
        defer { previewTask = nil }
        do {
          try Task.checkCancellation()
          let result = try await model.previewBackup(
            from: request.url, password: enteredPassword, replacing: request.action == .replace,
            allowLegacyText: legacyConsent)
          try Task.checkCancellation()
          needsLegacyConsent = false
          preview = result
        } catch ClipboardBackup.Failure.legacyTextRequiresConsent {
          if !Task.isCancelled { needsLegacyConsent = true }
        } catch {
          if !Task.isCancelled { self.error = error.localizedDescription }
        }
      }
    }
  }

  private func restore(_ preview: ClipboardBackupPreview) {
    guard canUseBackup, !isWriting, self.preview != nil,
      request.action != .export, preview.replacing == (request.action == .replace)
    else { return }
    self.preview = nil
    performWrite(success: preview.replacing ? "已完成替换恢复。" : "已完成合并导入。") {
      try await model.restoreBackup(preview)
    }
  }

  private func performWrite(
    success: String, operation: @escaping @MainActor () async throws -> Void
  ) {
    let task = Task {
      defer { activeWrite = nil }
      do {
        try Task.checkCancellation()
        try await operation()
        // A successful return takes precedence over cancellation after publication.
        onSuccess(success)
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
    activeWrite = ClipboardBackupWrite(requestID: request.id, task: task)
  }

  private func cancel() {
    clearDraft()
    dismiss()
  }

  private func clearDraft() {
    password = ""
    repeatedPassword = ""
    preview = nil
    needsLegacyConsent = false
    allowLegacyText = false
    error = nil
    previewTask?.cancel()
    if isWriting { activeWrite?.task.cancel() }
  }
}

private struct ClipboardHotKeyRecorder: NSViewRepresentable {
  let shortcut: ClipboardHotKey?
  let onChoose: (ClipboardHotKey?) -> Void
  var onRecordingChange: (@MainActor (Bool) -> Void)? = nil
  @Environment(\.hotKeyRecordingLease) private var recordingLease

  @MainActor
  final class Coordinator {
    var lease: HotKeyRecordingLeaseCoordinator?
    var onRecordingChange: (@MainActor (Bool) -> Void)?
    private var leaseToken: UUID?
    private var isActive = false

    func setRecording(_ active: Bool) {
      guard isActive != active else { return }
      isActive = active
      if active {
        if leaseToken == nil { leaseToken = lease?.begin(owner: "clipboard") }
      } else if let token = leaseToken {
        leaseToken = nil
        lease?.end(token)
      }
      onRecordingChange?(active)
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> ClipboardHotKeyButton {
    let control = ClipboardHotKeyButton()
    control.bezelStyle = .rounded
    control.target = control
    control.action = #selector(ClipboardHotKeyButton.startRecording)
    control.setAccessibilityIdentifier("devpilot.clipboard.recordShortcut")
    let coordinator = context.coordinator
    coordinator.lease = recordingLease
    coordinator.onRecordingChange = onRecordingChange
    control.onRecordingChange = { [weak coordinator] active in
      coordinator?.setRecording(active)
    }
    return control
  }

  func updateNSView(_ control: ClipboardHotKeyButton, context: Context) {
    let coordinator = context.coordinator
    coordinator.lease = recordingLease
    coordinator.onRecordingChange = onRecordingChange
    control.onChoose = { onChoose($0) }
    control.onRecordingChange = { [weak coordinator] active in
      coordinator?.setRecording(active)
    }
    control.shortcutTitle = shortcut?.displayName ?? "录入快捷键"
  }

  static func dismantleNSView(_ control: ClipboardHotKeyButton, coordinator: Coordinator) {
    control.onRecordingChange = { _ in }
    coordinator.setRecording(false)
  }
}

private final class ClipboardHotKeyButton: NSButton {
  var onChoose: (ClipboardHotKey) -> Void = { _ in }
  var onRecordingChange: @MainActor (Bool) -> Void = { _ in }
  var shortcutTitle = "录入快捷键" {
    didSet { if !isRecording { updateTitle() } }
  }
  private var isRecording = false
  private var resignKeyObserver: (any NSObjectProtocol)?

  override var acceptsFirstResponder: Bool { true }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil && isRecording { stopRecording() }
    super.viewWillMove(toWindow: newWindow)
  }

  @objc func startRecording() {
    guard let window, window.makeFirstResponder(self) else { return }
    if !isRecording {
      isRecording = true
      resignKeyObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification,
        object: window,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.stopRecording()
        }
      }
      onRecordingChange(true)
    }
    title = "请按组合键…"
    setAccessibilityLabel(title)
  }

  override func resignFirstResponder() -> Bool {
    stopRecording()
    return super.resignFirstResponder()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isRecording { return record(event) }
    return super.performKeyEquivalent(with: event)
  }

  override func keyDown(with event: NSEvent) {
    if isRecording, record(event) { return }
    super.keyDown(with: event)
  }

  private func record(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    if event.keyCode == kVK_Escape {
      stopRecording()
      return true
    }
    guard let shortcut = ClipboardHotKey(keyCode: event.keyCode, modifiers: event.modifierFlags)
    else {
      title = "请换一个组合键"
      setAccessibilityLabel(title)
      return true
    }
    stopRecording()
    onChoose(shortcut)
    return true
  }

  private func stopRecording() {
    if let observer = resignKeyObserver {
      resignKeyObserver = nil
      NotificationCenter.default.removeObserver(observer)
    }
    let wasRecording = isRecording
    isRecording = false
    updateTitle()
    if wasRecording { onRecordingChange(false) }
  }

  private func updateTitle() {
    title = shortcutTitle
    setAccessibilityLabel("录入剪贴板历史快捷键，\(shortcutTitle)")
  }
}

private struct ExcludedAppMetadata {
  let name: String?
  let icon: NSImage?
}

private struct ExcludedAppRow: View {
  @Environment(\.devPilotPalette) private var palette
  let bundleID: String
  let cachedMetadata: ExcludedAppMetadata?
  let resolve: @MainActor () -> ExcludedAppMetadata
  let onRemove: () -> Void
  @State private var metadata: ExcludedAppMetadata?

  private var activeMetadata: ExcludedAppMetadata? {
    cachedMetadata ?? metadata
  }

  var body: some View {
    let appName = activeMetadata?.name
    let tooltip = appName.map { "\($0)（\(bundleID)）" } ?? bundleID
    HStack(spacing: 8) {
      Group {
        if let icon = activeMetadata?.icon {
          Image(nsImage: icon)
            .resizable()
            .scaledToFit()
        } else {
          Image(systemName: "app.dashed")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(palette.muted)
        }
      }
      .frame(width: 20, height: 20)
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 1) {
        if let appName {
          Text(verbatim: appName)
            .font(DevPilotTypography.body)
            .foregroundStyle(palette.text)
            .lineLimit(1)
        }
        Text(verbatim: bundleID)
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(appName == nil ? palette.text : palette.sub)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .help(tooltip)

      Spacer(minLength: 4)

      Button("移除", action: onRemove)
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("移除 \(tooltip)")
    }
    .task(id: bundleID) {
      if cachedMetadata == nil && metadata == nil {
        metadata = resolve()
      }
    }
  }
}

private struct ClipboardBackupProgressView: View {
  @Environment(\.devPilotPalette) private var palette
  let progress: ClipboardBackupProgress

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ProgressView(value: Double(progress.completed), total: Double(max(1, progress.total)))
        .tint(palette.primary)
        .accessibilityIdentifier("devpilot.clipboard.backup.progressBar")
      HStack(spacing: 8) {
        Text(Self.phaseTitle(progress.phase))
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        Spacer(minLength: 8)
        Text("\(progress.completed) / \(progress.total)")
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.muted)
          .monospacedDigit()
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("devpilot.clipboard.backup.progress")
  }

  private static func phaseTitle(_ phase: String) -> String {
    switch phase {
    case "derivingKey": "派生密钥…"
    case "writingRecords": "正在加密写入…"
    case "readingRecords": "正在解密读取…"
    case "completed": "已完成"
    default: "正在处理…"
    }
  }
}

private extension ClipboardEntryKind {
  var title: String {
    switch self {
    case .text: "文本"
    case .image: "图片"
    }
  }
}

private extension ClipboardFormatTag {
  var title: String {
    switch self {
    case .json: "JSON"
    case .url: "链接"
    case .shellCommand: "Shell 命令"
    case .stackTrace: "堆栈跟踪"
    case .code: "代码"
    case .plainText: "纯文本"
    case .image: "图片"
    }
  }
}

private struct ClipboardRuleEditorRequest: Identifiable {
  let id = UUID()
  let rule: ClipboardCaptureRule?
  let nextSortOrder: Int
}

private struct ClipboardAutomationRuleEditorSheet: View {
  private enum ConditionType: String, CaseIterable, Identifiable {
    case entryKind, formatTag, sourceBundleIDs, containsText, textPrefix, textSuffix
    var id: Self { self }
    var title: String {
      switch self {
      case .entryKind: "内容类型"
      case .formatTag: "内容格式"
      case .sourceBundleIDs: "来源应用"
      case .containsText: "包含文本"
      case .textPrefix: "文本前缀"
      case .textSuffix: "文本后缀"
      }
    }
  }

  private enum ActionType: String, CaseIterable, Identifiable {
    case skipCapture, assignGroup, addTags, setFavorite
    var id: Self { self }
    var title: String {
      switch self {
      case .skipCapture: "跳过采集"
      case .assignGroup: "添加分组"
      case .addTags: "添加标签"
      case .setFavorite: "标记收藏"
      }
    }
  }

  private struct ConditionDraft: Identifiable {
    let id = UUID()
    var type: ConditionType
    var entryKind: ClipboardEntryKind = .text
    var formatTag: ClipboardFormatTag = .plainText
    var sourceBundleIDs: [String] = []
    var textValue = ""

    static func from(_ condition: ClipboardCaptureRule.Condition) -> ConditionDraft {
      switch condition {
      case .entryKind(let kind):
        return ConditionDraft(type: .entryKind, entryKind: kind)
      case .formatTag(let tag):
        return ConditionDraft(type: .formatTag, formatTag: tag)
      case .sourceBundleIDs(let ids):
        return ConditionDraft(type: .sourceBundleIDs, sourceBundleIDs: ids)
      case .containsText(let value):
        return ConditionDraft(type: .containsText, textValue: value)
      case .textPrefix(let value):
        return ConditionDraft(type: .textPrefix, textValue: value)
      case .textSuffix(let value):
        return ConditionDraft(type: .textSuffix, textValue: value)
      }
    }
  }

  private struct ActionDraft: Identifiable {
    let id = UUID()
    var type: ActionType
    var textValue = ""

    static func from(_ action: ClipboardCaptureRule.Action) -> ActionDraft {
      switch action {
      case .skipCapture:
        return ActionDraft(type: .skipCapture)
      case .assignGroup(let group):
        return ActionDraft(type: .assignGroup, textValue: group)
      case .addTags(let tags):
        return ActionDraft(type: .addTags, textValue: tags.joined(separator: ", "))
      case .setFavorite:
        return ActionDraft(type: .setFavorite)
      }
    }
  }

  private struct PickerTarget: Identifiable {
    let id: UUID
  }

  @Environment(\.devPilotPalette) private var palette
  let existingRule: ClipboardCaptureRule?
  let nextSortOrder: Int
  let onSave: (ClipboardCaptureRule) -> Bool
  let onCancel: () -> Void

  @State private var name: String
  @State private var enabled: Bool
  @State private var matchLogic: ClipboardCaptureRule.MatchLogic
  @State private var conditions: [ConditionDraft]
  @State private var actions: [ActionDraft]
  @State private var pickerTarget: PickerTarget?
  @State private var validationError: String?

  init(
    existingRule: ClipboardCaptureRule?,
    nextSortOrder: Int,
    onSave: @escaping (ClipboardCaptureRule) -> Bool,
    onCancel: @escaping () -> Void
  ) {
    self.existingRule = existingRule
    self.nextSortOrder = nextSortOrder
    self.onSave = onSave
    self.onCancel = onCancel
    _name = State(initialValue: existingRule?.name ?? "")
    _enabled = State(initialValue: existingRule?.enabled ?? true)
    _matchLogic = State(initialValue: existingRule?.matchLogic ?? .all)
    _conditions = State(
      initialValue: existingRule?.conditions.map(ConditionDraft.from)
        ?? [ConditionDraft(type: .containsText)]
    )
    _actions = State(
      initialValue: existingRule?.actions.map(ActionDraft.from)
        ?? [ActionDraft(type: .setFavorite)]
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(existingRule == nil ? "新建自动整理规则" : "编辑自动整理规则")
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Toggle("启用此规则", isOn: $enabled)
          .toggleStyle(ClipboardSettingsSwitch(showsLabel: true))
          .font(DevPilotTypography.body)
      }

      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          DevPilotSettingsCardBox(verticalPadding: 14) {
            VStack(alignment: .leading, spacing: 12) {
              VStack(alignment: .leading, spacing: 6) {
                Text("规则名称").font(DevPilotTypography.rowTitle)
                TextField("请输入 1–64 个字符的规则名称", text: $name)
                  .font(DevPilotTypography.body)
                  .accessibilityIdentifier("devpilot.clipboard.ruleEditor.name")
              }
              DevPilotSettingsDivider()
              HStack {
                Text("匹配方式").font(DevPilotTypography.rowTitle)
                Spacer(minLength: DevPilotMetrics.controlTrailingGap)
                Picker("匹配方式", selection: $matchLogic) {
                  Text("满足全部").tag(ClipboardCaptureRule.MatchLogic.all)
                  Text("满足任一").tag(ClipboardCaptureRule.MatchLogic.any)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
                .accessibilityIdentifier("devpilot.clipboard.ruleEditor.matchLogic")
              }
            }
          }

          DevPilotSettingsCardBox(verticalPadding: 14) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text("匹配条件（\(conditions.count) / \(ClipboardAutomationCatalog.maxConditionsPerRule)）")
                  .font(DevPilotTypography.rowTitle)
                Spacer()
                Button("添加条件") {
                  conditions.append(ConditionDraft(type: .containsText))
                }
                .buttonStyle(DevPilotButtonStyle(prominent: false))
                .disabled(conditions.count >= ClipboardAutomationCatalog.maxConditionsPerRule)
              }
              ForEach(Array(conditions.enumerated()), id: \.element.id) { index, _ in
                conditionEditorRow(index: index)
                if index < conditions.count - 1 {
                  DevPilotSettingsDivider()
                }
              }
            }
          }

          DevPilotSettingsCardBox(verticalPadding: 14) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text("执行动作（\(actions.count) / \(ClipboardAutomationCatalog.maxActionsPerRule)）")
                  .font(DevPilotTypography.rowTitle)
                Spacer()
                Button("添加动作") {
                  actions.append(ActionDraft(type: .assignGroup))
                }
                .buttonStyle(DevPilotButtonStyle(prominent: false))
                .disabled(actions.count >= ClipboardAutomationCatalog.maxActionsPerRule)
              }
              ForEach(Array(actions.enumerated()), id: \.element.id) { index, _ in
                actionEditorRow(index: index)
                if index < actions.count - 1 {
                  DevPilotSettingsDivider()
                }
              }
            }
          }
        }
        .padding(.vertical, 2)
      }

      if let validationError {
        Text(verbatim: validationError)
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.danger)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("devpilot.clipboard.ruleEditor.error")
      }

      HStack {
        Text("仅支持纯文本匹配，不修改原文，不自动固定。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.muted)
        Spacer()
        Button("取消", action: onCancel)
          .buttonStyle(DevPilotButtonStyle(prominent: false))
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.clipboard.ruleEditor.cancel")
        Button("保存", action: save)
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .keyboardShortcut(.defaultAction)
          .accessibilityIdentifier("devpilot.clipboard.ruleEditor.save")
      }
    }
    .padding(20)
    .frame(width: 600, height: 560)
    .background(palette.window)
    .accessibilityIdentifier("devpilot.clipboard.ruleEditor.sheet")
    .sheet(item: $pickerTarget) { target in
      let currentIDs = Set(
        conditions.first(where: { $0.id == target.id })?.sourceBundleIDs ?? [])
      DevPilotApplicationPickerSheet(
        title: "选择来源应用",
        existingBundleIDs: currentIDs,
        normalizeBundleIDs: Self.normalizeRuleBundleIDs,
        onConfirm: { selected in
          if let index = conditions.firstIndex(where: { $0.id == target.id }) {
            let merged = Self.normalizeRuleBundleIDs(
              Set(conditions[index].sourceBundleIDs).union(selected))
            conditions[index].sourceBundleIDs = merged.sorted()
          }
          pickerTarget = nil
        },
        onCancel: { pickerTarget = nil }
      )
    }
  }

  private func conditionEditorRow(index: Int) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Picker("条件类型", selection: $conditions[index].type) {
          ForEach(ConditionType.allCases) { type in
            Text(type.title).tag(type)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 140)

        conditionValueControl(index: index)

        Spacer(minLength: 4)

        Button("移除") {
          guard conditions.count > 1 else { return }
          conditions.remove(at: index)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .disabled(conditions.count <= 1)
      }
    }
    .padding(.vertical, 4)
  }

  @ViewBuilder
  private func conditionValueControl(index: Int) -> some View {
    switch conditions[index].type {
    case .entryKind:
      Picker("内容类型", selection: $conditions[index].entryKind) {
        Text(ClipboardEntryKind.text.title).tag(ClipboardEntryKind.text)
        Text(ClipboardEntryKind.image.title).tag(ClipboardEntryKind.image)
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .frame(width: 140)

    case .formatTag:
      Picker("内容格式", selection: $conditions[index].formatTag) {
        ForEach(ClipboardFormatTag.allCases, id: \.self) { tag in
          Text(tag.title).tag(tag)
        }
      }
      .labelsHidden()
      .pickerStyle(.menu)
      .frame(width: DevPilotMetrics.pickerWidth)

    case .sourceBundleIDs:
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Button("选择应用...") {
            pickerTarget = PickerTarget(id: conditions[index].id)
          }
          .buttonStyle(DevPilotButtonStyle(prominent: false))
          .disabled(
            conditions[index].sourceBundleIDs.count
              >= ClipboardCaptureRuleEngine.maxBundleIDsPerCondition)
          Text("已选 \(conditions[index].sourceBundleIDs.count) / \(ClipboardCaptureRuleEngine.maxBundleIDsPerCondition)")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
        if !conditions[index].sourceBundleIDs.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(conditions[index].sourceBundleIDs, id: \.self) { id in
              HStack(spacing: 6) {
                Text(verbatim: id)
                  .font(DevPilotTypography.monoSmall)
                  .foregroundStyle(palette.text)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Button("清除") {
                  conditions[index].sourceBundleIDs.removeAll { $0 == id }
                }
                .buttonStyle(.plain)
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.accent)
              }
            }
          }
        }
      }

    case .containsText, .textPrefix, .textSuffix:
      TextField("输入匹配文本（不区分大小写）", text: $conditions[index].textValue)
        .font(DevPilotTypography.body)
    }
  }

  private func actionEditorRow(index: Int) -> some View {
    HStack(spacing: 10) {
      Picker("动作类型", selection: $actions[index].type) {
        ForEach(ActionType.allCases) { type in
          Text(type.title).tag(type)
        }
      }
      .labelsHidden()
      .pickerStyle(.menu)
      .frame(width: 140)

      switch actions[index].type {
      case .skipCapture:
        Text("命中后不保存内容，并忽略其他动作。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
      case .assignGroup:
        TextField("分组名称（1–64 字符）", text: $actions[index].textValue)
          .font(DevPilotTypography.body)
      case .addTags:
        TextField("多个标签用逗号分隔（最多 16 个）", text: $actions[index].textValue)
          .font(DevPilotTypography.body)
      case .setFavorite:
        Text("命中后标记为收藏（不自动固定）。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
      }

      Spacer(minLength: 4)

      Button("移除") {
        guard actions.count > 1 else { return }
        actions.remove(at: index)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
      .disabled(actions.count <= 1)
    }
    .padding(.vertical, 4)
  }

  private func save() {
    validationError = nil
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty,
      trimmedName.count <= ClipboardCaptureRuleEngine.maxNameLength,
      !Self.hasControlCharacters(trimmedName)
    else {
      validationError = "规则名称须为 1–64 个字符，且不能包含控制字符。"
      return
    }

    var builtConditions: [ClipboardCaptureRule.Condition] = []
    builtConditions.reserveCapacity(conditions.count)
    for (idx, draft) in conditions.enumerated() {
      switch draft.type {
      case .entryKind:
        builtConditions.append(.entryKind(draft.entryKind))
      case .formatTag:
        builtConditions.append(.formatTag(draft.formatTag))
      case .sourceBundleIDs:
        let normalized = Self.normalizeRuleBundleIDs(Set(draft.sourceBundleIDs)).sorted()
        guard !normalized.isEmpty else {
          validationError = "第 \(idx + 1) 条条件请至少选择一个来源应用。"
          return
        }
        builtConditions.append(.sourceBundleIDs(normalized))
      case .containsText, .textPrefix, .textSuffix:
        let value = draft.textValue
        guard !value.isEmpty,
          value.count <= ClipboardCaptureRuleEngine.maxMatchTextLength,
          value.utf8.count <= ClipboardCaptureRuleEngine.maxMatchTextBytes,
          !Self.hasControlCharacters(value)
        else {
          validationError = "第 \(idx + 1) 条条件的匹配文本不能为空，且不能超过 128 字符 / 256 字节或含控制字符。"
          return
        }
        switch draft.type {
        case .containsText: builtConditions.append(.containsText(value))
        case .textPrefix: builtConditions.append(.textPrefix(value))
        case .textSuffix: builtConditions.append(.textSuffix(value))
        default: break
        }
      }
    }

    var builtActions: [ClipboardCaptureRule.Action] = []
    builtActions.reserveCapacity(actions.count)
    for (idx, draft) in actions.enumerated() {
      switch draft.type {
      case .skipCapture:
        builtActions.append(.skipCapture)
      case .setFavorite:
        builtActions.append(.setFavorite)
      case .assignGroup:
        let group = draft.textValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !group.isEmpty,
          group.count <= ClipboardCaptureRuleEngine.maxGroupLength,
          !Self.hasControlCharacters(group)
        else {
          validationError = "第 \(idx + 1) 条动作的分组名称须为 1–64 个字符，且不能包含控制字符。"
          return
        }
        builtActions.append(.assignGroup(group))
      case .addTags:
        let separators = CharacterSet(charactersIn: ",，")
        var seen = Set<String>()
        var tags: [String] = []
        for raw in draft.textValue.components(separatedBy: separators) {
          let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !tag.isEmpty else { continue }
          guard tag.count <= ClipboardCaptureRuleEngine.maxTagLength,
            !Self.hasControlCharacters(tag)
          else {
            validationError = "第 \(idx + 1) 条动作中的标签长度须不超过 32 个字符，且不能包含控制字符。"
            return
          }
          if seen.insert(tag).inserted {
            tags.append(tag)
          }
        }
        guard (1...ClipboardCaptureRuleEngine.maxTagsPerAction).contains(tags.count) else {
          validationError = "第 \(idx + 1) 条动作请填写 1–16 个标签（用逗号分隔）。"
          return
        }
        builtActions.append(.addTags(tags))
      }
    }

    let candidate = ClipboardCaptureRule(
      id: existingRule?.id ?? UUID(),
      name: trimmedName,
      enabled: enabled,
      sortOrder: existingRule?.sortOrder ?? nextSortOrder,
      matchLogic: matchLogic,
      conditions: builtConditions,
      actions: builtActions
    )
    guard ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [candidate])) else {
      validationError = "规则配置超出限制或包含无效内容，请检查后重试。"
      return
    }
    if !onSave(candidate) {
      validationError = "无法保存此规则，请检查规则数量或配置状态后重试。"
    }
  }

  nonisolated private static func normalizeRuleBundleIDs(_ values: Set<String>) -> Set<String> {
    Set(
      values.compactMap { input -> String? in
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (3...255).contains(value.utf8.count), value.contains("."),
          !value.hasPrefix("."), !value.hasSuffix("."), !value.contains(".."),
          value.utf8.allSatisfy({
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46
          })
        else { return nil }
        return value
      }
      .sorted()
      .prefix(ClipboardCaptureRuleEngine.maxBundleIDsPerCondition)
    )
  }

  private static func hasControlCharacters(_ value: String) -> Bool {
    value.unicodeScalars.contains { scalar in
      scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value)
    }
  }
}

private struct ClipboardSnippetEditorRequest: Identifiable {
  let id = UUID()
  let snippet: TextSnippet?
}

private struct ClipboardSnippetEditorSheet: View {
  static let supportedPlaceholders = [
    "{date}", "{time}", "{datetime}", "{iso8601}", "{ts}", "{uuid}", "{clipboard}",
  ]

  @Environment(\.devPilotPalette) private var palette
  let existingSnippet: TextSnippet?
  let existingSnippets: [TextSnippet]
  let onSave: (TextSnippet) -> Bool
  let onCancel: () -> Void

  @State private var name: String
  @State private var keyword: String
  @State private var tagsDraft: String
  @State private var bodyText: String
  @State private var validationError: String?

  init(
    existingSnippet: TextSnippet?,
    existingSnippets: [TextSnippet],
    onSave: @escaping (TextSnippet) -> Bool,
    onCancel: @escaping () -> Void
  ) {
    self.existingSnippet = existingSnippet
    self.existingSnippets = existingSnippets
    self.onSave = onSave
    self.onCancel = onCancel
    _name = State(initialValue: existingSnippet?.name ?? "")
    _keyword = State(initialValue: existingSnippet?.keyword ?? "")
    _tagsDraft = State(initialValue: existingSnippet?.tags.joined(separator: ", ") ?? "")
    _bodyText = State(initialValue: existingSnippet?.body ?? "")
  }

  private var bodyByteCount: Int {
    bodyText.utf8.count
  }

  private var usedPlaceholders: [String] {
    Self.supportedPlaceholders.filter { bodyText.contains($0) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(existingSnippet == nil ? "新建快捷文本片段" : "编辑快捷文本片段")
        .font(DevPilotTypography.sectionTitle)
        .accessibilityAddTraits(.isHeader)

      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          DevPilotSettingsCardBox(verticalPadding: 14) {
            VStack(alignment: .leading, spacing: 12) {
              VStack(alignment: .leading, spacing: 6) {
                Text("片段名称").font(DevPilotTypography.rowTitle)
                TextField("请输入 1–64 个字符的片段名称", text: $name)
                  .font(DevPilotTypography.body)
                  .accessibilityIdentifier("devpilot.clipboard.snippetEditor.name")
              }
              DevPilotSettingsDivider()
              VStack(alignment: .leading, spacing: 6) {
                Text("触发关键词（可选）").font(DevPilotTypography.rowTitle)
                TextField("仅限小写字母、数字、. _ -（最多 32 字符）", text: $keyword)
                  .font(DevPilotTypography.mono)
                  .accessibilityIdentifier("devpilot.clipboard.snippetEditor.keyword")
              }
              DevPilotSettingsDivider()
              VStack(alignment: .leading, spacing: 6) {
                Text("标签（可选）").font(DevPilotTypography.rowTitle)
                TextField("多个标签用逗号分隔，最多 8 个", text: $tagsDraft)
                  .font(DevPilotTypography.body)
                  .accessibilityIdentifier("devpilot.clipboard.snippetEditor.tags")
              }
            }
          }

          DevPilotSettingsCardBox(verticalPadding: 14) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text("片段正文").font(DevPilotTypography.rowTitle)
                Spacer(minLength: 8)
                Text("\(bodyByteCount) / \(TextSnippetEngine.maxBodyBytes) 字节")
                  .font(DevPilotTypography.monoSmall)
                  .foregroundStyle(
                    bodyByteCount > TextSnippetEngine.maxBodyBytes ? palette.danger : palette.sub
                  )
                  .monospacedDigit()
              }

              TextEditor(text: $bodyText)
                .font(DevPilotTypography.mono)
                .foregroundStyle(palette.text)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 160, maxHeight: 220)
                .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                  RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(palette.separator, lineWidth: 1)
                    .allowsHitTesting(false)
                }
                .accessibilityIdentifier("devpilot.clipboard.snippetEditor.body")

              VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                  HStack(spacing: 6) {
                    ForEach(Self.supportedPlaceholders, id: \.self) { token in
                      editorPlaceholderChip(token)
                    }
                  }
                  VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                      ForEach(Array(Self.supportedPlaceholders.prefix(4)), id: \.self) { token in
                        editorPlaceholderChip(token)
                      }
                    }
                    HStack(spacing: 6) {
                      ForEach(Array(Self.supportedPlaceholders.dropFirst(4)), id: \.self) { token in
                        editorPlaceholderChip(token)
                      }
                    }
                  }
                }
                Text(
                  usedPlaceholders.isEmpty
                    ? "可在正文中输入以上占位符，将在 /snip 选择复制时单次展开。"
                    : "已识别占位符：\(usedPlaceholders.joined(separator: "、"))（仅在 /snip 复制时单次展开）"
                )
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.sub)
                .fixedSize(horizontal: false, vertical: true)
              }
              .padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
              .overlay {
                RoundedRectangle(cornerRadius: 8)
                  .strokeBorder(palette.separator, lineWidth: 1)
                  .allowsHitTesting(false)
              }
            }
          }
        }
        .padding(.vertical, 2)
      }

      if let validationError {
        Text(verbatim: validationError)
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.danger)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("devpilot.clipboard.snippetEditor.error")
      }

      HStack {
        Text("仅通过 /snip 选择器复制展开，不监听全局按键。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        Spacer()
        Button("取消", action: onCancel)
          .buttonStyle(DevPilotButtonStyle(prominent: false))
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.clipboard.snippetEditor.cancel")
        Button("保存", action: save)
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .keyboardShortcut(.defaultAction)
          .accessibilityIdentifier("devpilot.clipboard.snippetEditor.save")
      }
    }
    .padding(20)
    .frame(width: 580, height: 560)
    .background(palette.window)
    .accessibilityIdentifier("devpilot.clipboard.snippetEditor.sheet")
  }

  private func editorPlaceholderChip(_ token: String) -> some View {
    let isUsed = bodyText.contains(token)
    return Text(verbatim: token)
      .font(DevPilotTypography.monoSmall)
      .foregroundStyle(isUsed ? palette.accent : palette.text)
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background(
        isUsed ? palette.selection : palette.panel,
        in: RoundedRectangle(cornerRadius: 5)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 5)
          .strokeBorder(isUsed ? palette.accent : palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .lineLimit(1)
  }

  private func save() {
    validationError = nil

    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty,
      trimmedName.count <= TextSnippetEngine.maxNameCharacters,
      !Self.hasControlCharacters(trimmedName)
    else {
      validationError = "片段名称须为 1–64 个字符，且不能包含控制字符。"
      return
    }
    guard ClipboardSecretScanner.shared.firstMatch(in: trimmedName) == nil else {
      validationError = "片段名称包含疑似敏感凭据，无法保存。"
      return
    }

    let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmedKeyword.utf8.count <= TextSnippetEngine.maxKeywordCharacters,
      trimmedKeyword.utf8.allSatisfy({ byte in
        (0x61...0x7A).contains(byte) || (0x30...0x39).contains(byte)
          || byte == 0x2E || byte == 0x5F || byte == 0x2D
      })
    else {
      validationError = "触发关键词仅支持小写字母、数字、点、下划线和连字符（最多 32 个字符）。"
      return
    }

    let separators = CharacterSet(charactersIn: ",，")
    var seenTags = Set<String>()
    var tags: [String] = []
    for raw in tagsDraft.components(separatedBy: separators) {
      let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !tag.isEmpty else { continue }
      guard tag.count <= TextSnippetEngine.maxTagCharacters,
        !Self.hasControlCharacters(tag)
      else {
        validationError = "每个标签长度须不超过 24 个字符，且不能包含控制字符。"
        return
      }
      guard ClipboardSecretScanner.shared.firstMatch(in: tag) == nil else {
        validationError = "标签包含疑似敏感凭据，无法保存。"
        return
      }
      if seenTags.insert(tag).inserted {
        tags.append(tag)
      }
    }
    guard tags.count <= TextSnippetEngine.maxTags else {
      validationError = "最多支持填写 8 个标签（用逗号分隔）。"
      return
    }

    guard !bodyText.isEmpty else {
      validationError = "请输入片段正文。"
      return
    }
    guard bodyText.utf8.count <= TextSnippetEngine.maxBodyBytes else {
      validationError = "片段正文超出 8192 字节上限。"
      return
    }
    guard !bodyText.utf8.contains(0) else {
      validationError = "片段正文包含非法空字符，无法保存。"
      return
    }
    guard ClipboardSecretScanner.shared.firstMatch(in: bodyText) == nil else {
      validationError = "片段正文包含疑似敏感凭据，无法保存。"
      return
    }

    let candidate = TextSnippet(
      id: existingSnippet?.id ?? UUID(),
      name: trimmedName,
      keyword: trimmedKeyword,
      body: bodyText,
      tags: tags
    )

    guard TextSnippetEngine.isValidSnippet(candidate) else {
      validationError = "片段未通过安全校验，请检查内容后重试。"
      return
    }

    var nextSnippets = existingSnippets
    if let index = nextSnippets.firstIndex(where: { $0.id == candidate.id }) {
      nextSnippets[index] = candidate
    } else {
      nextSnippets.append(candidate)
    }
    let candidateCatalog = TextSnippetCatalog(
      version: TextSnippetCatalog.currentVersion,
      snippets: nextSnippets
    )
    guard TextSnippetEngine.validate(candidateCatalog) else {
      validationError = "片段库超出数量或 64 KiB 存储上限，请精简内容或删除部分片段。"
      return
    }

    if !onSave(candidate) {
      validationError = "无法保存此片段，请检查配置状态后重试。"
    }
  }

  private static func hasControlCharacters(_ value: String) -> Bool {
    value.unicodeScalars.contains { scalar in
      scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value)
    }
  }
}
