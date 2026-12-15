import AppKit
import Carbon.HIToolbox
import DevPilotCore
import SwiftUI

struct ClipboardSettingsView: View {
  @ObservedObject var model: ClipboardController
  var onOpenHistory: (() -> Void)? = nil
  var onOpenShortcuts: (() -> Void)? = nil

  @Environment(\.devPilotPalette) private var palette
  @State private var confirmation: Confirmation?
  @State private var removalIDs: Set<UUID> = []
  @State private var removalBytes = 0
  @State private var retentionPreview: ClipboardRetentionPreview?
  @State private var exclusionDraft = ""
  @State private var addingExclusion = false
  @FocusState private var exclusionFocused: Bool

  var body: some View {
    ViewThatFits(in: .horizontal) {
      dashboard(wide: true)
      dashboard(wide: false)
    }
    .frame(maxWidth: 996, alignment: .leading)
    .accessibilityIdentifier("devpilot.clipboard.settings")
    .alert(item: $confirmation) { request in
      Alert(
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
        DevPilotPageTitle(
          title: "剪贴板", subtitle: "管理复制记录、保留时间和排除应用。", symbol: "list.clipboard")
        Spacer(minLength: 8)
        Label(
          model.captureStatus == .monitoring ? "正在采集" : model.captureStatus.message,
          systemImage: model.captureStatus == .monitoring ? "circle.inset.filled" : "info.circle"
        )
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(model.captureStatus == .monitoring ? palette.success : palette.sub)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(
          (model.captureStatus == .monitoring ? palette.success : palette.muted).opacity(0.10),
          in: RoundedRectangle(cornerRadius: 6)
        )
        .accessibilityIdentifier("devpilot.clipboard.settings.captureStatus")
      }
      if model.preferencesNeedReset {
        Button("重置剪贴板设置…") { confirmation = .resetPreferences }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.clipboard.resetPreferences")
      } else if wide {
        HStack(alignment: .top, spacing: 24) {
          primarySettings.frame(minWidth: 490, maxWidth: .infinity)
          privacySection.frame(width: 292)
        }
      } else {
        primarySettings
        privacySection
      }
      if let status = model.operationStatus {
        Label(
          status.message,
          systemImage: status.isError ? "exclamationmark.circle" : "checkmark.circle"
        )
        .font(.system(size: 12))
        .foregroundStyle(status.isError ? palette.warning : palette.success)
        .accessibilityIdentifier("devpilot.clipboard.settings.status")
      }
    }
  }

  private var primarySettings: some View {
    VStack(alignment: .leading, spacing: 26) {
      captureSection
      storageSection
      usageSection
      shortcutSection
    }
  }

  private var captureSection: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("历史采集").font(.system(size: 15, weight: .semibold))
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
        settingsRow("记录图片", detail: "以 PNG 保存，单张上限 10 MB。", icon: "photo") {
          Toggle(
            "记录复制的图片（PNG，单张上限 10 MB）",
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
    VStack(alignment: .leading, spacing: 14) {
      Text("保存与清理").font(.system(size: 15, weight: .semibold))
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
        settingsRow("普通历史保留时间", detail: retentionDetail, icon: "calendar") {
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
            ForEach(ClipboardRetention.allCases, id: \.self) { value in
              if value != .forever || model.settings.storageMode == .disk {
                Text(retentionTitle(value)).tag(value)
              }
            }
          }
          .disabled(model.storageFault)
          .labelsHidden()
          .frame(width: 106)
          .accessibilityIdentifier("devpilot.clipboard.retention")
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
          .padding(12)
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
          .padding(12)
        }
      }
      .disabled(model.isHistoryBusy)
    }
  }

  private func retentionTitle(_ retention: ClipboardRetention) -> String {
    if retention == .day { return "24 小时" }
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
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("容量与分布").font(.system(size: 15, weight: .semibold))
        Spacer()
        Button("刷新", systemImage: "arrow.clockwise") { Task { await model.reloadHistory() } }
          .disabled(model.isHistoryBusy || model.storageFault)
      }
      settingsGroup {
        VStack(alignment: .leading, spacing: 10) {
          if model.storageFault {
            Label("磁盘统计不可用，以下为上次读取的历史。", systemImage: "exclamationmark.triangle")
              .foregroundStyle(palette.warning)
          } else if let disk = model.diskUsage {
            HStack {
              Text("磁盘占用  \(bytes(disk.allocatedBytes))").font(.headline)
              Spacer()
              Button("在访达中显示") { model.revealHistory() }
                .accessibilityIdentifier("devpilot.clipboard.reveal")
            }
            Text("数据库 \(bytes(disk.fileBytes)) · 库内可复用 \(bytes(disk.reusableBytes))")
              .foregroundStyle(palette.sub)
            Text("已保存 \(usage.saved.count) 条 · 内容 \(bytes(usage.saved.bytes))")
            if model.settings.retention == .forever {
              Text(libraryLimits).foregroundStyle(palette.sub)
            }
          } else if model.settings.storageMode == .disk {
            Text("正在读取磁盘统计…")
          } else {
            Text("仅本次运行 · 当前未使用磁盘库")
          }
          Text(
            "全部 \(usage.all.count) 条 · \(bytes(usage.all.bytes)) · 固定 \(usage.pinned.count) 条 · 仅会话 \(usage.all.count - usage.saved.count) 条"
          )
          if usage.all.count > 0 {
            Divider()
            ForEach(ClipboardContentCategory.allCases, id: \.self) { category in
              if let total = usage.categories[category] {
                usageRow(category.title, total, of: usage.all.bytes)
              }
            }
            DisclosureGroup("按来源应用查看（\(usage.sources.count)）") {
              LazyVStack(spacing: 10) {
                ForEach(usage.sources.keys.sorted(), id: \.self) { key in
                  if let total = usage.sources[key] {
                    usageRow(key.isEmpty ? "未知来源" : key, total, of: usage.all.bytes)
                  }
                }
              }.padding(.top, 8)
            }
          }
        }.padding(14).font(.system(size: 12))
      }
    }.accessibilityIdentifier("devpilot.clipboard.usage")
  }

  private var libraryLimits: String {
    let bytes = ClipboardEntry.formattedByteSize
    return
      "保存上限 \(ClipboardHistoryRepository.libraryEntries) 条 · 文本 \(bytes(ClipboardHistoryRepository.libraryTextBytes)) · 图片 \(bytes(ClipboardHistoryRepository.libraryImageBytes))"
  }

  private func usageRow(_ name: String, _ total: ClipboardUsage.Total, of bytes: Int) -> some View {
    HStack(spacing: 10) {
      Text(name).lineLimit(1).truncationMode(.middle).help(name)
      Spacer(minLength: 4)
      ProgressView(value: Double(total.bytes), total: Double(max(1, bytes)))
        .frame(width: 84).accessibilityHidden(true)
      Text("\(total.count) 条 · \(ClipboardEntry.formattedByteSize(total.bytes))")
        .monospacedDigit().frame(minWidth: 120, alignment: .trailing)
    }.accessibilityElement(children: .combine)
  }

  private var shortcutSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("全局快捷键").font(.system(size: 15, weight: .semibold))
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
            Text(warning).font(.system(size: 12)).foregroundStyle(palette.warning)
              .padding([.horizontal, .bottom], 12)
          }
        } else {
          ClipboardShortcutSettingsRow(model: model).padding(14)
        }
      }
    }
  }

  private var privacySection: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("隐私保护").font(.system(size: 15, weight: .semibold))
      settingsGroup {
        VStack(spacing: 10) {
          Image(systemName: "checkmark.shield")
            .font(.system(size: 24))
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .background(palette.primary.gradient, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
          Text("仅保存在本机").font(.system(size: 15, weight: .semibold))
          Text("命中敏感信息规则的内容不入库。")
            .font(.system(size: 12)).foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
        .padding(.bottom, 20)
        separator
        exclusions.padding(16)
      }
    }
  }

  private var exclusions: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("排除应用").font(.system(size: 13, weight: .semibold))
        Spacer()
        Button {
          addingExclusion.toggle()
          exclusionFocused = addingExclusion
        } label: {
          Image(systemName: "plus").frame(width: 18, height: 18)
        }
        .buttonStyle(DevPilotButtonStyle())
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
            Text(verbatim: id).font(.system(.caption, design: .monospaced))
              .textSelection(.enabled)
          }
        }
        .padding(.vertical, 8)
      }
      .font(.system(size: 12))
      .foregroundStyle(palette.accent)
      ForEach(model.settings.userExcludedBundleIDs.sorted(), id: \.self) { id in
        HStack {
          Text(verbatim: id).font(.system(.caption, design: .monospaced))
            .lineLimit(1).help(id)
          Spacer(minLength: 4)
          Button("移除") {
            model.updateExclusions(model.settings.userExcludedBundleIDs.subtracting([id]))
          }
          .accessibilityLabel("移除 \(id)")
        }
      }

      Rectangle().fill(palette.separator).frame(height: 1)
      Text("根据复制时可见的前台应用排除记录。后台写入的来源可能无法识别。")
        .font(.system(size: 12)).foregroundStyle(palette.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var separator: some View {
    Rectangle().fill(palette.separator).frame(height: 1).padding(.horizontal, 16)
  }

  private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 0, content: content)
      .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
      .overlay {
        RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator)
          .allowsHitTesting(false)
      }
  }

  private func settingsRow<Control: View>(
    _ title: String, detail: String, icon: String, @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 14)).foregroundStyle(palette.muted)
        .frame(width: 24).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 14, weight: .medium))
        Text(detail).font(.system(size: 12)).foregroundStyle(palette.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      control()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(minHeight: 62)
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
    case .resetPreferences: model.resetPreferences()
    case .resetDisk: Task { await model.resetDisk() }
    }
  }

  private enum Confirmation: String, Identifiable {
    case permanent, changeRetention
    case enableCapture, enableDisk, returnToSession, clearRegular, clearAll, resetPreferences,
      resetDisk

    var id: Self { self }

    var title: String {
      switch self {
      case .permanent: "永久保留本机历史？"
      case .changeRetention: "更改保留时间？"
      case .enableCapture: "开启剪贴板采集？"
      case .enableDisk: "退出后保留剪贴板历史？"
      case .returnToSession: "切换为会话模式？"
      case .clearRegular: "清空普通历史？"
      case .clearAll: "清空全部历史？"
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
      case .resetPreferences:
        "会清除无法读取的剪贴板设置并恢复默认。采集将保持关闭。"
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
        .font(.caption).foregroundStyle(palette.muted)
      Text(model.hotKeyStatus.message).font(.caption).foregroundStyle(palette.sub)
        .accessibilityIdentifier("devpilot.clipboard.shortcutStatus")
      if let warning = Self.activeShortcutWarning(model: model) {
        Text(warning).font(.caption).foregroundStyle(palette.warning)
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

private struct ClipboardHotKeyRecorder: NSViewRepresentable {
  let shortcut: ClipboardHotKey?
  let onChoose: (ClipboardHotKey?) -> Void

  func makeNSView(context: Context) -> ClipboardHotKeyButton {
    let control = ClipboardHotKeyButton()
    control.bezelStyle = .rounded
    control.target = control
    control.action = #selector(ClipboardHotKeyButton.startRecording)
    control.setAccessibilityIdentifier("devpilot.clipboard.recordShortcut")
    return control
  }

  func updateNSView(_ control: ClipboardHotKeyButton, context: Context) {
    control.onChoose = { onChoose($0) }
    control.shortcutTitle = shortcut?.displayName ?? "录入快捷键"
  }
}

private final class ClipboardHotKeyButton: NSButton {
  var onChoose: (ClipboardHotKey) -> Void = { _ in }
  var shortcutTitle = "录入快捷键" {
    didSet { if !isRecording { updateTitle() } }
  }
  private var isRecording = false

  override var acceptsFirstResponder: Bool { true }

  @objc func startRecording() {
    guard let window, window.makeFirstResponder(self) else { return }
    isRecording = true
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
    isRecording = false
    updateTitle()
  }

  private func updateTitle() {
    title = shortcutTitle
    setAccessibilityLabel("录入剪贴板历史快捷键，\(shortcutTitle)")
  }
}
