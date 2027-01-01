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
    .onDisappear(perform: dismissBackup)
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
        ProgressView(
          isWriting
            ? (request.action == .export ? "正在加密导出…" : "正在写入本机历史…")
            : "正在验证备份…"
        )
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.clipboard.backup.progress")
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
