import DevPilotCore
import SwiftUI

struct DevPilotShortcutSettings: View {
  @ObservedObject var clipboard: ClipboardController
  @ObservedObject var commands: AlfredCommandCoordinator
  @ObservedObject var smartBreak: SmartBreakController
  @Environment(\.devPilotPalette) private var palette
  @State private var cancelRecording = 0
  @State private var dismissedError: String?
  @State private var validationMessage: String?
  @State private var searchQuery = ""
  @Environment(\.devPilotSettingsGutter) private var gutter
  let isVisible: Bool
  let openClipboard: () -> Void
  let openWorkbench: () -> Void
  var windowLayout: WindowLayoutCoordinator? = nil
  var onOpenWindowLayoutSettings: (@MainActor () -> Void)? = nil
  var onOpenWorkflowSettings: (@MainActor () -> Void)? = nil

  var body: some View {
    let presentation = recordingPresentation
    ScrollView {
      contents
        .padding(.horizontal, gutter)
        .padding(.top, 33)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .preference(
      key: ShortcutRecordingOverlayPreference.self, value: presentation.map { AnyView($0) }
    )
    .preference(key: ShortcutRecordingActivePreference.self, value: presentation != nil)
    .onChange(of: commands.isRecordingHotKey || commands.isFileSearchHotKeyRecording) {
      _, active in
      validationMessage = nil
      if active { dismissedError = nil }
    }
    .accessibilityIdentifier("devpilot.shortcuts")
  }

  private var recordingPresentation: ShortcutRecordingOverlay? {
    if commands.isRecordingHotKey || commands.isFileSearchHotKeyRecording {
      return ShortcutRecordingOverlay(
        actionName: commands.isFileSearchHotKeyRecording ? "文件搜索" : "快捷命令", error: nil,
        validationMessage: validationMessage,
        registration: "", chord: "等待输入…",
        dismiss: { cancelRecording += 1 })
    }
    guard let registrationError, registrationError != dismissedError else { return nil }
    let fileSearch = commands.hotKeyErrorMessage == nil
    let registered =
      fileSearch ? commands.isFileSearchHotKeyRegistered : commands.isHotKeyRegistered
    let chord =
      fileSearch ? commands.fileSearchHotKeySettings.shortcut : commands.hotKeySettings.shortcut
    return ShortcutRecordingOverlay(
      actionName: fileSearch ? "文件搜索" : "快捷命令", error: registrationError,
      validationMessage: nil,
      registration: registered ? "当前已注册" : "当前无有效登记",
      chord: registered ? chord.displayTitle : "未注册",
      dismiss: { dismissedError = registrationError })
  }

  private var registrationError: String? {
    commands.hotKeyErrorMessage ?? commands.fileSearchHotKeyErrorMessage
  }

  private var contents: some View {
    VStack(alignment: .leading, spacing: 28) {
      DevPilotSettingsTitle(
        title: "快捷键", subtitle: "管理唤起方式，汇总窗口布局、工作流与面板内组合键。", symbol: "keyboard")

      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(palette.muted)
        TextField("搜索快捷键、功能或动作（如 窗口、左半、⌃⌥）…", text: $searchQuery)
          .textFieldStyle(.plain)
          .accessibilityIdentifier("devpilot.shortcuts.search")
        if !searchQuery.isEmpty {
          Button("清空") { searchQuery = "" }
            .buttonStyle(.borderless)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.separator, lineWidth: 1)
      }

      if let windowLayout {
        ShortcutsConflictSummaryBanner(
          clipboard: clipboard,
          commands: commands,
          smartBreak: smartBreak,
          windowLayout: windowLayout,
          store: windowLayout.store,
          onOpenWindowLayout: onOpenWindowLayoutSettings,
          onOpenWorkflow: onOpenWorkflowSettings
        )
      }

      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 26) {
          launchers.frame(minWidth: 500)
          panelKeys.frame(width: 358)
        }
        VStack(alignment: .leading, spacing: 24) {
          launchers
          panelKeys
        }
      }

      if let windowLayout {
        WindowLayoutShortcutsOverviewSection(
          coordinator: windowLayout,
          store: windowLayout.store,
          searchQuery: searchQuery,
          onOpenSettings: onOpenWindowLayoutSettings
        )
      }

      workflowShortcutsSection
    }
  }

  private func matchesQuery(_ tokens: String...) -> Bool {
    let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return true }
    return tokens.contains { $0.lowercased().contains(trimmed) }
  }

  @ViewBuilder
  private var workflowShortcutsSection: some View {
    let all = commands.workflowShortcutSummaries()
    let filtered = all.filter {
      matchesQuery("工作流", "workflow", $0.title, $0.keyword, $0.shortcutTitle)
    }
    if !all.isEmpty && !filtered.isEmpty {
      DevPilotSettingsSection(title: "工作流快捷键") {
        DevPilotSettingsCardBox(
          horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
          verticalPadding: 8
        ) {
          VStack(spacing: 0) {
            HStack {
              Text("已批准的自定义工作流全局触发键")
                .font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.sub)
              Spacer()
              if let onOpenWorkflowSettings {
                Button("管理工作流", action: onOpenWorkflowSettings)
                  .buttonStyle(.borderless)
                  .font(DevPilotTypography.rowSubtitle)
                  .foregroundStyle(palette.accent)
              }
            }
            .padding(.vertical, 10)
            ForEach(filtered) { item in
              divider
              HStack(spacing: 12) {
                Image(systemName: "flowchart")
                  .foregroundStyle(palette.accent)
                  .frame(width: 20)
                  .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                  Text("\(item.title)（/wf \(item.keyword)）")
                    .font(DevPilotTypography.rowTitle)
                  if let error = item.errorMessage {
                    Text(error).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
                  } else {
                    DevPilotStatusBadge(
                      text: item.isRegistered ? "已注册" : "未注册",
                      systemImage: item.isRegistered ? "checkmark.circle" : "circle",
                      color: item.isRegistered ? palette.success : palette.muted
                    )
                  }
                }
                Spacer()
                Text(item.shortcutTitle)
                  .font(DevPilotTypography.mono.weight(.medium))
                  .foregroundStyle(palette.text)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 4)
                  .background(
                    palette.primary.opacity(palette.isLight ? 0.10 : 0.18),
                    in: RoundedRectangle(cornerRadius: 6)
                  )
                  .overlay {
                    RoundedRectangle(cornerRadius: 6)
                      .strokeBorder(
                        palette.primary.opacity(palette.isLight ? 0.28 : 0.40), lineWidth: 1)
                  }
              }
              .padding(.vertical, 8)
            }
          }
        }
      }
      .accessibilityIdentifier("devpilot.shortcuts.workflows")
    }
  }

  private var launchers: some View {
    let showClipboard = matchesQuery(
      "剪贴板", "clipboard", clipboard.settings.shortcut?.displayName ?? "")
    let showWorkbench = matchesQuery(
      "快捷命令", "工作台", "quick", "command", commands.hotKeySettings.shortcut.displayTitle)
    let showFileSearch = matchesQuery(
      "文件搜索", "file", commands.fileSearchHotKeySettings.shortcut.displayTitle)
    let showSmartBreak = matchesQuery(
      "前台屏保", "智能休息", "smartbreak", smartBreak.settings.shortcut.displayTitle)

    return VStack(alignment: .leading, spacing: 18) {
      if showClipboard || showWorkbench || showFileSearch || showSmartBreak {
        DevPilotSettingsSection(title: "唤起方式") {
          DevPilotSettingsCardBox {
            VStack(spacing: 0) {
              if showClipboard {
                shortcutGroup("剪贴板历史", symbol: "list.clipboard", color: palette.primary) {
                  ClipboardShortcutSettingsRow(model: clipboard)
                }
              }
              if showWorkbench {
                if showClipboard { divider }
                shortcutGroup(
                  "快捷命令", symbol: "terminal", color: palette.primary,
                  error: commands.hotKeyErrorMessage, registered: commands.isHotKeyRegistered,
                  enabled: commands.hotKeySettings.enabled
                ) {
                  QuickCommandShortcutRecorderRow(
                    coordinator: commands, cancelRecording: cancelRecording,
                    onValidationChanged: { validationMessage = $0 })
                }
              }
              if showFileSearch {
                if showClipboard || showWorkbench { divider }
                shortcutGroup(
                  "文件搜索", symbol: "doc.text.magnifyingglass", color: palette.accent,
                  error: commands.fileSearchHotKeyErrorMessage,
                  registered: commands.isFileSearchHotKeyRegistered,
                  enabled: commands.commandFlags.fileSearchEnabled
                    && commands.fileSearchHotKeySettings.enabled
                ) {
                  FileSearchShortcutRecorderRow(
                    coordinator: commands, cancelRecording: cancelRecording,
                    onValidationChanged: { validationMessage = $0 })
                }
              }
              if showSmartBreak {
                if showClipboard || showWorkbench || showFileSearch { divider }
                shortcutGroup(
                  "前台屏保", symbol: "display", color: palette.success,
                  error: smartBreak.hotKeyErrorMessage, registered: smartBreak.isHotKeyRegistered,
                  enabled: smartBreak.settings.shortcutEnabled
                ) {
                  ShortcutRecorderRow(controller: smartBreak, isVisible: isVisible)
                }
              }
            }
          }
        }
      }
      DevPilotSettingsSection(title: "打开面板") {
        HStack(spacing: 16) {
          panelLink(
            "剪贴板历史", detail: "预览、固定与复制", symbol: "list.clipboard",
            color: palette.primary, action: openClipboard)
          panelLink(
            "快捷命令", detail: "搜索工具和命令", symbol: "terminal",
            color: palette.accent, action: openWorkbench)
        }
      }
    }
  }

  private func shortcutGroup<Content: View>(
    _ title: String, symbol: String, color: Color, error: String? = nil,
    registered: Bool? = nil, enabled: Bool = false, @ViewBuilder content: () -> Content
  ) -> some View {
    HStack(alignment: .center, spacing: 16) {
      shortcutIcon(symbol, color: color)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 9) {
          Text(title).font(DevPilotTypography.sectionTitle)
          Text("全局").font(DevPilotTypography.badge).foregroundStyle(palette.sub)
          if let registered, error == nil {
            registration(registered: registered, enabled: enabled)
          }
        }
        content()
          .font(DevPilotTypography.body)
          .controlSize(.small)
        if let error {
          Label(error, systemImage: "exclamationmark.triangle")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.warning)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 4)
    .frame(minHeight: 60)
  }

  private func shortcutIcon(_ symbol: String, color: Color) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 16, weight: .medium))
      .foregroundStyle(.white)
      .frame(width: 35, height: 35)
      .background(color.gradient, in: RoundedRectangle(cornerRadius: 9))
      .accessibilityHidden(true)
  }

  private func panelLink(
    _ title: String, detail: String, symbol: String, color: Color, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 27) {
          HStack(spacing: 15) {
            shortcutIcon(symbol, color: color)
            Text(title).font(DevPilotTypography.sectionTitle)
            Spacer(minLength: 2)
            Image(systemName: "arrow.up.right")
              .font(.system(size: 13)).foregroundStyle(palette.accent)
              .accessibilityHidden(true)
          }
          Text(detail).font(DevPilotTypography.body).foregroundStyle(palette.sub)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
      }
      .contentShape(RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius))
    }
    .buttonStyle(.plain)
  }

  private func registration(registered: Bool, enabled: Bool) -> some View {
    DevPilotStatusBadge(
      text: registered ? "已注册" : enabled ? "未注册" : "未启用",
      systemImage: registered ? "checkmark.circle" : "circle",
      color: registered ? palette.success : palette.muted
    )
  }

  @ViewBuilder
  private var panelKeys: some View {
    let entries: [(String, String)] = [
      ("工作台 · 进入剪贴板搜索", "⌃ Tab"),
      ("移动选中项", "↑ ↓"),
      ("打开或复制", "↩"),
      ("次级动作", "⌘ ↩"),
      ("历史面板 · 复制选中内容", "⌘ C"),
      ("历史面板 · 复制第 1 至 9 项", "⌘1–⌘9"),
      ("逐级返回", "Esc"),
    ]
    let filtered = entries.filter { matchesQuery("面板内快捷键", $0.0, $0.1) }
    if !filtered.isEmpty {
      DevPilotSettingsSection(title: "面板内快捷键") {
        DevPilotSettingsCardBox(
          horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
          verticalPadding: 8
        ) {
          VStack(spacing: 0) {
            ForEach(Array(filtered.enumerated()), id: \.offset) { idx, entry in
              if idx > 0 { divider }
              key(entry.0, entry.1)
            }
          }
        }
      }
    }
  }

  private var divider: some View {
    DevPilotSettingsDivider()
  }

  private func key(_ title: String, _ shortcut: String) -> some View {
    HStack {
      Text(title).font(.system(size: 14)).foregroundStyle(palette.sub)
      Spacer()
      Text(shortcut)
        .font(.system(size: 13, weight: .medium, design: .monospaced))
        .foregroundStyle(palette.sub)
        .frame(minWidth: shortcut == "⌘1–⌘9" ? 96 : 74, minHeight: 28)
        .background(palette.well, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
          RoundedRectangle(cornerRadius: 6).strokeBorder(palette.separator, lineWidth: 1)
            .allowsHitTesting(false)
        }
    }
    .frame(minHeight: 61)
  }
}

private struct ShortcutRecordingOverlay: View {
  @Environment(\.devPilotPalette) private var palette
  let actionName: String
  let error: String?
  let validationMessage: String?
  let registration: String
  let chord: String
  let dismiss: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.52)
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        header
        Text(chord)
          .font(.system(size: 24, weight: .semibold, design: .monospaced))
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, minHeight: 64)
          .background(palette.well, in: RoundedRectangle(cornerRadius: 11))
          .overlay {
            RoundedRectangle(cornerRadius: 11)
              .strokeBorder(error == nil ? palette.sub.opacity(0.26) : palette.warning)
          }
          .padding(.top, 26)
        guidance.frame(minHeight: 30)
          .padding(.top, 17)
        Rectangle().fill(palette.separator).frame(height: 1)
          .padding(.horizontal, -25)
          .padding(.top, 17)
        HStack {
          Spacer()
          Button(action: dismiss) {
            Text(error == nil ? "取消录制" : "关闭").frame(minWidth: 67, minHeight: 34)
          }
          .buttonStyle(DevPilotButtonStyle())
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.shortcuts.recording.dismiss")
        }
        .padding(.top, 18)
      }
      .padding(.horizontal, 25)
      .padding(.top, 24)
      .padding(.bottom, 22)
      .frame(maxWidth: 510)
      .background(
        LinearGradient(
          colors: [palette.panel, palette.sidebar], startPoint: .top, endPoint: .bottom),
        in: RoundedRectangle(cornerRadius: 18)
      )
      .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(palette.separator) }
      .shadow(color: .black.opacity(0.28), radius: 16, y: 9)
      .padding(12)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
      .accessibilityAction(.escape, dismiss)
      .accessibilityIdentifier("devpilot.shortcuts.recording")
    }
  }

  private var header: some View {
    HStack(spacing: 18) {
      Image(systemName: error == nil ? "keyboard" : "exclamationmark.triangle")
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 42, height: 42)
        .background(
          (error == nil ? palette.primary : palette.warning).gradient,
          in: RoundedRectangle(cornerRadius: 11)
        )
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(error == nil ? "录制快捷键" : "无法注册快捷键")
          .font(.system(size: 19, weight: .semibold))
          .accessibilityAddTraits(.isHeader)
        Text(registration.isEmpty ? actionName : "\(actionName) · \(registration)")
          .font(.system(size: 13)).foregroundStyle(palette.sub)
      }
    }
  }

  private var guidance: some View {
    HStack {
      Text(error ?? validationMessage ?? "按下新的组合键，系统会立即尝试注册。")
        .font(.system(size: 13))
        .foregroundStyle(error == nil && validationMessage == nil ? palette.sub : palette.warning)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 12)
      if error == nil { DevPilotKeycap(title: "Esc").accessibilityLabel("按 Esc 取消") }
    }
  }
}

private struct ShortcutsConflictSummaryBanner: View {
  @ObservedObject var clipboard: ClipboardController
  @ObservedObject var commands: AlfredCommandCoordinator
  @ObservedObject var smartBreak: SmartBreakController
  @ObservedObject var windowLayout: WindowLayoutCoordinator
  @ObservedObject var store: WindowLayoutPreferencesStore
  let onOpenWindowLayout: (@MainActor () -> Void)?
  let onOpenWorkflow: (@MainActor () -> Void)?
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    let wlErrors =
      (windowLayout.pickerError == nil ? 0 : 1) + windowLayout.bindingErrors.count
    let wfErrors = commands.workflowHotKeyErrors.count
    let clipboardError =
      (clipboard.hotKeyStatus == .conflict || clipboard.hotKeyStatus == .unavailable) ? 1 : 0
    let launcherErrors =
      clipboardError
      + (commands.hotKeyErrorMessage == nil ? 0 : 1)
      + (commands.fileSearchHotKeyErrorMessage == nil ? 0 : 1)
      + (smartBreak.hotKeyErrorMessage == nil ? 0 : 1)
    let total = wlErrors + wfErrors + launcherErrors
    if total > 0 {
      HStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(palette.warning)
        Text("检测到 \(total) 项全局快捷键冲突或注册失败（启动器 \(launcherErrors) · 窗口布局 \(wlErrors) · 工作流 \(wfErrors)）。")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(palette.text)
        Spacer()
        if wlErrors > 0, let onOpenWindowLayout {
          Button("查看窗口布局", action: onOpenWindowLayout)
            .buttonStyle(.borderless)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.accent)
        }
        if wfErrors > 0, let onOpenWorkflow {
          Button("查看工作流", action: onOpenWorkflow)
            .buttonStyle(.borderless)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.accent)
        }
      }
      .padding(12)
      .background(palette.warning.opacity(palette.isLight ? 0.12 : 0.18), in: RoundedRectangle(cornerRadius: 10))
      .overlay {
        RoundedRectangle(cornerRadius: 10).strokeBorder(palette.warning.opacity(0.45), lineWidth: 1)
      }
      .accessibilityIdentifier("devpilot.shortcuts.conflictBanner")
    }
  }
}

private struct WindowLayoutShortcutsOverviewSection: View {
  @ObservedObject var coordinator: WindowLayoutCoordinator
  @ObservedObject var store: WindowLayoutPreferencesStore
  let searchQuery: String
  let onOpenSettings: (@MainActor () -> Void)?
  @Environment(\.devPilotPalette) private var palette

  private func matches(_ tokens: String...) -> Bool {
    let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return true }
    return tokens.contains { $0.lowercased().contains(trimmed) }
  }

  var body: some View {
    let pickerMatches = matches(
      "窗口布局", "呼出面板", "picker", store.settings.pickerShortcut.displayTitle)
    let boundActions = WindowLayoutAction.allCases.compactMap { action -> (WindowLayoutAction, WindowLayoutShortcut)? in
      guard let shortcut = store.settings.bindings[action] else { return nil }
      guard matches(
        "窗口布局", action.displayNameZH, action.displayNameEN, action.rawValue, shortcut.displayTitle)
      else { return nil }
      return (action, shortcut)
    }

    if pickerMatches || !boundActions.isEmpty {
      DevPilotSettingsSection(title: "窗口布局快捷键") {
        DevPilotSettingsCardBox(
          horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
          verticalPadding: 8
        ) {
          VStack(spacing: 0) {
            HStack(spacing: 8) {
              Text(
                store.settings.enabled
                  ? "循环模式：\(store.settings.cycleMode.displayNameZH) · 已绑定 \(store.settings.bindings.count) 项"
                  : "窗口布局当前已关闭（未注册任何热键）"
              )
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
              Spacer()
              if let onOpenSettings {
                Button("管理窗口布局", action: onOpenSettings)
                  .buttonStyle(.borderless)
                  .font(DevPilotTypography.rowSubtitle)
                  .foregroundStyle(palette.accent)
                  .accessibilityIdentifier("devpilot.shortcuts.openWindowLayout")
              }
            }
            .padding(.vertical, 10)

            if pickerMatches {
              DevPilotSettingsDivider()
              row(
                title: "呼出快速布局面板",
                symbol: "macwindow.on.rectangle",
                chord: store.settings.pickerShortcut.displayTitle,
                registered: coordinator.isPickerRegistered,
                error: coordinator.pickerError,
                enabled: store.settings.enabled && store.settings.pickerEnabled
              )
            }

            ForEach(boundActions, id: \.0) { action, shortcut in
              DevPilotSettingsDivider()
              row(
                title: action.displayNameZH,
                symbol: action.symbolName,
                chord: shortcut.displayTitle,
                registered: coordinator.registeredActions.contains(action),
                error: coordinator.bindingErrors[action],
                enabled: store.settings.enabled
              )
            }
          }
        }
      }
      .accessibilityIdentifier("devpilot.shortcuts.windowLayout")
    }
  }

  private func row(
    title: String, symbol: String, chord: String, registered: Bool, error: String?, enabled: Bool
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol)
        .foregroundStyle(palette.accent)
        .frame(width: 20)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(DevPilotTypography.rowTitle)
        if let error {
          Text(error).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
        } else {
          DevPilotStatusBadge(
            text: !enabled
              ? "未启用"
              : (registered
                ? "已注册"
                : (coordinator.isPausedForIgnoredApp ? "忽略应用已暂停" : "未注册")),
            systemImage: enabled && registered ? "checkmark.circle" : "circle",
            color: enabled && registered ? palette.success : palette.muted
          )
        }
      }
      Spacer()
      Text(chord)
        .font(DevPilotTypography.mono.weight(.medium))
        .foregroundStyle(palette.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
          palette.primary.opacity(palette.isLight ? 0.10 : 0.18),
          in: RoundedRectangle(cornerRadius: 6)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(palette.primary.opacity(palette.isLight ? 0.28 : 0.40), lineWidth: 1)
        }
    }
    .padding(.vertical, 8)
  }
}
