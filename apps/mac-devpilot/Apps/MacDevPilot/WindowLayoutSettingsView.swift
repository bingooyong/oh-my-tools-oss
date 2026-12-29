import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import SwiftUI

struct WindowLayoutSettingsView: View {
  @ObservedObject var coordinator: WindowLayoutCoordinator
  @ObservedObject var store: WindowLayoutPreferencesStore
  @Environment(\.devPilotPalette) private var palette
  @State private var newIgnoredBundleID = ""
  @State private var showingResetConfirmation = false
  @State private var runningApps: [WindowLayoutAppInfo] = []

  init(coordinator: WindowLayoutCoordinator) {
    self.coordinator = coordinator
    self.store = coordinator.store
  }

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsTitle(
        title: "窗口布局",
        subtitle: "通过快捷面板、/win 命令与全局快捷键快速排版外部窗口。默认关闭，关闭时零热键、零辅助功能调用、零后台轮询。",
        symbol: "macwindow.on.rectangle"
      )

      if store.requiresRecovery {
        recoveryCard
      }

      overviewCard
      trustCard
      pickerAndGapsCard
      shortcutsCard
      ignoredAppsCard

      if let error = coordinator.settingsError {
        Label(error, systemImage: "exclamationmark.triangle.fill")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
          .accessibilityIdentifier("devpilot.windowLayout.settingsError")
      } else if let status = coordinator.lastStatusMessage {
        Label(status, systemImage: "info.circle")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .accessibilityIdentifier("devpilot.windowLayout.statusMessage")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onAppear {
      runningApps = coordinator.runningRegularAppsForIgnorePicker()
    }
    .alert("重置窗口布局配置？", isPresented: $showingResetConfirmation) {
      Button("取消", role: .cancel) {}
      Button("备份并恢复默认", role: .destructive) {
        coordinator.resetCorruptStorage()
      }
    } message: {
      Text("重置前会将原始配置完整备份至本机。若备份校验失败或超过 1 MiB 上限，将阻止重置并保留原数据。")
    }
    .accessibilityIdentifier("devpilot.settings.windowLayout")
  }

  private var recoveryCard: some View {
    DevPilotSettingsSection(title: "配置需要恢复") {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 10) {
          Label(
            store.recoveryReason ?? "检测到异常配置，已安全停用并保留原始字节。",
            systemImage: "exclamationmark.triangle.fill"
          )
          .font(DevPilotTypography.body)
          .foregroundStyle(palette.warning)
          .fixedSize(horizontal: false, vertical: true)
          HStack {
            Button("备份并恢复默认…") { showingResetConfirmation = true }
              .buttonStyle(DevPilotButtonStyle())
              .accessibilityIdentifier("devpilot.windowLayout.resetCorrupt")
            Spacer()
          }
        }
      }
    }
  }

  private var overviewCard: some View {
    DevPilotSettingsSection(title: "总开关与行为") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          DevPilotSettingsRow(
            title: "启用窗口布局",
            subtitle: "开启后才注册快捷键与按需检测辅助功能权限。",
            symbol: "macwindow.on.rectangle"
          ) {
            Toggle(
              "启用窗口布局",
              isOn: Binding(
                get: { store.settings.enabled },
                set: { coordinator.setEnabled($0) })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
            .accessibilityIdentifier("devpilot.windowLayout.enabled")
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "同向连按循环模式",
            subtitle: "三分模式按 1/2→2/3→1/3 切换；四分模式按 1/2→1/4→3/4 切换（已有配置请选「四分循环」或点一次「极简循环预设」）。",
            symbol: "arrow.triangle.2.circlepath"
          ) {
            Picker(
              "同向连按循环模式",
              selection: Binding(
                get: { store.settings.cycleMode },
                set: { value in _ = coordinator.updateSettings { $0.cycleMode = value } })
            ) {
              ForEach(WindowLayoutCycleMode.allCases, id: \.self) { mode in
                Text(mode.displayNameZH).tag(mode)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: DevPilotMetrics.pickerWidth)
            .disabled(store.requiresRecovery)
            .accessibilityIdentifier("devpilot.windowLayout.cycleMode")
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "预留台前调度条带",
            subtitle: "启用台前调度且未自动隐藏时，为左侧/右侧保留条带空间。",
            symbol: "sidebar.left"
          ) {
            Toggle(
              "预留台前调度条带",
              isOn: Binding(
                get: { store.settings.reserveStageManagerStrip },
                set: { value in _ = coordinator.updateSettings { $0.reserveStageManagerStrip = value } })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
          }
        }
      }
    }
  }

  private var trustCard: some View {
    DevPilotSettingsSection(title: "辅助功能权限") {
      DevPilotSettingsCardBox {
        let color: Color =
          switch coordinator.trustState {
          case .trusted: palette.success
          case .untrusted: palette.warning
          case .disabledNotChecked: palette.muted
          }
        DevPilotSettingsRow(
          title: "授权状态",
          subtitle: "仅在窗口布局开启时读取并调整目标窗口；本期不启用常驻鼠标拖拽边缘监听（零空闲 CPU）。",
          symbol: coordinator.trustState == .trusted ? "checkmark.shield" : "lock.shield",
          badge: DevPilotStatusBadge(
            text: coordinator.trustState.label,
            systemImage: coordinator.trustState == .trusted ? "checkmark.shield" : "lock.shield",
            color: color
          )
        ) {
          HStack(spacing: 8) {
            Button("刷新状态") { coordinator.refreshAccessibilityTrust(prompt: false) }
              .buttonStyle(DevPilotButtonStyle())
            Button("打开系统设置") { coordinator.openAccessibilitySettings() }
              .buttonStyle(DevPilotButtonStyle())
          }
        }
      }
    }
  }

  private var pickerAndGapsCard: some View {
    DevPilotSettingsSection(title: "快速呼出面板与间距") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          DevPilotSettingsRow(
            title: "启用快速布局面板",
            subtitle: "使用快捷键呼出非激活式视觉选择器（方向键 / 鼠标选择，Esc 取消）。",
            symbol: "square.grid.2x2"
          ) {
            Toggle(
              "启用快速布局面板",
              isOn: Binding(
                get: { store.settings.pickerEnabled },
                set: { value in _ = coordinator.updateSettings { $0.pickerEnabled = value } })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "呼出快捷键",
            subtitle: coordinator.pickerError ?? (coordinator.isPickerRegistered ? "已注册" : "未注册"),
            symbol: "keyboard"
          ) {
            WindowLayoutShortcutButton(
              shortcut: store.settings.pickerShortcut,
              isRecording: coordinator.isPickerRecording,
              onStartRecording: { coordinator.beginPickerRecording() },
              onCancelRecording: { coordinator.endShortcutRecording() },
              onChoose: { coordinator.commitPickerShortcut($0) }
            )
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "显示实时预览框",
            subtitle: "悬停或切换预设时高亮目标屏幕矩形，遵循系统“减少动态效果”。",
            symbol: "eye"
          ) {
            Toggle(
              "显示实时预览框",
              isOn: Binding(
                get: { store.settings.previewEnabled },
                set: { value in _ = coordinator.updateSettings { $0.previewEnabled = value } })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "屏幕外边距：\(Int(store.settings.screenGap)) pt",
            subtitle: "范围 0–32 pt",
            symbol: "arrow.up.left.and.arrow.down.right"
          ) {
            Slider(
              value: Binding(
                get: { store.settings.screenGap },
                set: { value in _ = coordinator.updateSettings { $0.screenGap = value.rounded() } }),
              in: 0...32,
              step: 1
            )
            .tint(palette.primary)
            .shadow(color: palette.isLight ? .black.opacity(0.18) : .clear, radius: 1.5, y: 0.5)
            .frame(width: 180)
            .disabled(store.requiresRecovery)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "窗口内间距：\(Int(store.settings.windowGap)) pt",
            subtitle: "仅作用于相邻内部边缘；最大化/居中豁免。",
            symbol: "rectangle.split.2x1"
          ) {
            Slider(
              value: Binding(
                get: { store.settings.windowGap },
                set: { value in _ = coordinator.updateSettings { $0.windowGap = value.rounded() } }),
              in: 0...32,
              step: 1
            )
            .tint(palette.primary)
            .shadow(color: palette.isLight ? .black.opacity(0.18) : .clear, radius: 1.5, y: 0.5)
            .frame(width: 180)
            .disabled(store.requiresRecovery)
          }
        }
      }
    }
  }

  private var shortcutsCard: some View {
    DevPilotSettingsSection(title: "全局布局快捷键") {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 12) {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
              shortcutSummaryText
              Spacer(minLength: DevPilotMetrics.controlTrailingGap)
              shortcutPresetButtons
            }
            VStack(alignment: .leading, spacing: 10) {
              shortcutSummaryText
              shortcutPresetButtons
            }
          }
          Text("极简预设使用 ⌃⌥Space、⌃⌥←/→/↑/↓、⌃⌥Return 与 ⌃⌥⌫ 并自动开启“四分循环（1/2 → 1/4 → 3/4）”；已有配置请重新选择或点击一次预设，可按需追加 ⌃⌥⌘→ 移到下一屏。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.muted)
          DevPilotSettingsDivider()
          VStack(spacing: 0) {
            ForEach(Array(WindowLayoutAction.allCases.enumerated()), id: \.element) {
              index, action in
              let bound = store.settings.bindings[action]
              let error = coordinator.bindingErrors[action]
              let registered = coordinator.registeredActions.contains(action)
              HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
                Image(systemName: action.symbolName)
                  .font(.system(size: 15, weight: .medium))
                  .foregroundStyle(palette.muted)
                  .frame(width: 20)
                  .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                  Text(action.displayNameZH).font(DevPilotTypography.rowTitle)
                  if let error {
                    Text(error).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
                  } else if bound != nil && store.settings.enabled {
                    Text(registered ? "已注册" : (coordinator.isPausedForIgnoredApp ? "忽略应用已暂停" : "未注册"))
                      .font(DevPilotTypography.rowSubtitle)
                      .foregroundStyle(palette.muted)
                  }
                }
                Spacer(minLength: DevPilotMetrics.controlTrailingGap)
                WindowLayoutShortcutButton(
                  shortcut: bound,
                  isRecording: coordinator.recordingAction == action,
                  onStartRecording: { coordinator.beginActionRecording(action) },
                  onCancelRecording: { coordinator.endShortcutRecording() },
                  onChoose: { coordinator.commitActionShortcut(action, shortcut: $0) }
                )
                if bound != nil {
                  Button("清除") { coordinator.commitActionShortcut(action, shortcut: nil) }
                    .buttonStyle(.borderless)
                    .font(DevPilotTypography.rowSubtitle)
                    .foregroundStyle(palette.sub)
                }
                if let def = WindowLayoutShortcut.defaultBindings[action], bound != def {
                  Button("默认") { coordinator.commitActionShortcut(action, shortcut: def) }
                    .buttonStyle(.borderless)
                    .font(DevPilotTypography.rowSubtitle)
                    .foregroundStyle(palette.sub)
                }
              }
              .padding(.vertical, 8)
              if index < WindowLayoutAction.allCases.count - 1 {
                DevPilotSettingsDivider()
              }
            }
          }
        }
      }
    }
  }

  private var shortcutSummaryText: some View {
    Text("已绑定 \(store.settings.bindings.count) 项 · 与剪贴板 / 快捷命令 / 文件搜索 / 智能休息统一冲突仲裁")
      .font(DevPilotTypography.rowSubtitle)
      .foregroundStyle(palette.sub)
  }

  private var shortcutPresetButtons: some View {
    HStack(spacing: 8) {
      Button("极简循环预设（仅 7 键）") {
        _ = coordinator.applyMinimalCyclePreset()
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(store.requiresRecovery)
      .accessibilityIdentifier("devpilot.windowLayout.preset.minimal")
      Button("完整 Magnet 预设（17 键）") {
        _ = coordinator.applyFullMagnetPreset()
      }
      .buttonStyle(DevPilotButtonStyle())
      .disabled(store.requiresRecovery)
      .accessibilityIdentifier("devpilot.windowLayout.preset.full")
    }
  }

  private var ignoredAppsCard: some View {
    DevPilotSettingsSection(title: "忽略应用") {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 12) {
          Text("前台应用位于忽略列表时，同时挂起窗口布局快捷键与呼出面板，/win 与菜单栏亦拒绝操作。")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
          HStack(spacing: 8) {
            TextField("输入 Bundle ID（如 com.example.app）", text: $newIgnoredBundleID)
              .textFieldStyle(.roundedBorder)
            Button("添加") {
              if coordinator.addIgnoredBundleIdentifier(newIgnoredBundleID) {
                newIgnoredBundleID = ""
              }
            }
            .buttonStyle(DevPilotButtonStyle())
            .disabled(store.requiresRecovery || newIgnoredBundleID.trimmingCharacters(in: .whitespaces).isEmpty)

            if !runningApps.isEmpty {
              Menu("选择运行中应用") {
                ForEach(runningApps, id: \.pid) { app in
                  if let bundleID = app.bundleIdentifier {
                    Button("\(app.localizedName ?? bundleID) (\(bundleID))") {
                      _ = coordinator.addIgnoredBundleIdentifier(bundleID)
                    }
                  }
                }
              }
              .fixedSize()
            }
          }
          if store.settings.ignoredBundleIdentifiers.isEmpty {
            Text("暂无忽略应用。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.muted)
          } else {
            VStack(spacing: 0) {
              ForEach(Array(store.settings.ignoredBundleIdentifiers.enumerated()), id: \.element) {
                index, bundleID in
                HStack {
                  Text(bundleID)
                    .font(DevPilotTypography.mono)
                    .foregroundStyle(palette.text)
                  Spacer(minLength: DevPilotMetrics.controlTrailingGap)
                  Button("移除") { coordinator.removeIgnoredBundleIdentifier(bundleID) }
                    .buttonStyle(.borderless)
                    .font(DevPilotTypography.rowSubtitle)
                    .foregroundStyle(palette.danger)
                }
                .padding(.vertical, 8)
                if index < store.settings.ignoredBundleIdentifiers.count - 1 {
                  DevPilotSettingsDivider()
                }
              }
            }
          }
        }
      }
    }
  }
}

private struct WindowLayoutShortcutButton: View {
  let shortcut: WindowLayoutShortcut?
  let isRecording: Bool
  let onStartRecording: @MainActor () -> Void
  let onCancelRecording: @MainActor () -> Void
  let onChoose: @MainActor (WindowLayoutShortcut) -> Void
  @Environment(\.devPilotPalette) private var palette
  @StateObject private var monitor = WindowLayoutShortcutMonitor()

  var body: some View {
    Button {
      if isRecording {
        monitor.stop()
        onCancelRecording()
      } else {
        onStartRecording()
        monitor.start(
          onChoose: { chosen in
            onChoose(chosen)
          },
          onCancel: onCancelRecording
        )
      }
    } label: {
      Text(isRecording ? "请按组合键 (Esc 取消)" : (shortcut?.displayTitle ?? "未绑定"))
        .font(DevPilotTypography.mono.weight(.medium))
        .foregroundStyle(isRecording ? .white : palette.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
          isRecording
            ? palette.primary
            : palette.primary.opacity(palette.isLight ? 0.10 : 0.18),
          in: RoundedRectangle(cornerRadius: 6)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(
              isRecording
                ? palette.accent
                : palette.primary.opacity(palette.isLight ? 0.28 : 0.40),
              lineWidth: 1
            )
        }
        .contentShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .onChange(of: isRecording) { _, active in
      if !active { monitor.stop() }
    }
    .onDisappear {
      monitor.stop()
      if isRecording { onCancelRecording() }
    }
  }
}

@MainActor
private final class WindowLayoutShortcutMonitor: ObservableObject {
  private nonisolated(unsafe) var eventMonitor: Any?
  private var resignObserver: AnyCancellable?

  deinit {
    if Thread.isMainThread, let eventMonitor {
      NSEvent.removeMonitor(eventMonitor)
    }
  }

  func start(
    onChoose: @escaping @MainActor (WindowLayoutShortcut) -> Void,
    onCancel: @escaping @MainActor () -> Void
  ) {
    stop()
    if let keyWindow = NSApp.keyWindow {
      resignObserver = NotificationCenter.default.publisher(
        for: NSWindow.didResignKeyNotification, object: keyWindow
      ).sink { [weak self] _ in
        MainActor.assumeIsolated {
          self?.stop()
          onCancel()
        }
      }
    }
    eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard Thread.isMainThread else { return event }
      let keyCode = event.keyCode
      let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
      let consumed: Bool = MainActor.assumeIsolated {
        if keyCode == UInt16(kVK_Escape) {
          self?.stop()
          onCancel()
          return true
        }
        let candidate = WindowLayoutShortcut(
          keyCode: keyCode,
          command: flags.contains(.command),
          shift: flags.contains(.shift),
          option: flags.contains(.option),
          control: flags.contains(.control)
        )
        guard (try? candidate.validate()) != nil else { return true }
        self?.stop()
        onChoose(candidate)
        return true
      }
      return consumed ? nil : event
    }
  }

  func stop() {
    resignObserver = nil
    if let eventMonitor {
      NSEvent.removeMonitor(eventMonitor)
      self.eventMonitor = nil
    }
  }
}

// MARK: - Menu Bar Compact Quick Actions Bar

struct WindowLayoutMenuQuickBarView: View {
  @ObservedObject var coordinator: WindowLayoutCoordinator
  @ObservedObject var store: WindowLayoutPreferencesStore
  let onOpenSettings: @MainActor () -> Void
  @Environment(\.devPilotPalette) private var palette

  private static let quickActions: [(WindowLayoutAction, String)] = [
    (.leftHalf, "左半"),
    (.rightHalf, "右半"),
    (.topHalf, "上半"),
    (.bottomHalf, "下半"),
    (.maximize, "最大"),
    (.center, "居中"),
    (.nextDisplay, "下屏"),
    (.restore, "撤销"),
  ]

  init(coordinator: WindowLayoutCoordinator, onOpenSettings: @escaping @MainActor () -> Void) {
    self.coordinator = coordinator
    self.store = coordinator.store
    self.onOpenSettings = onOpenSettings
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Label("窗口布局", systemImage: "macwindow.on.rectangle")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(palette.sub)
        Spacer()
        if store.settings.enabled && !store.requiresRecovery {
          Button("面板") { coordinator.showPicker() }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            .foregroundStyle(palette.accent)
        }
        Button("设置", action: onOpenSettings)
          .buttonStyle(.borderless)
          .font(.system(size: 11))
          .foregroundStyle(palette.muted)
      }

      if store.settings.enabled && !store.requiresRecovery {
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4),
          spacing: 4
        ) {
          ForEach(Self.quickActions, id: \.0) { action, label in
            Button {
              coordinator.executeFromMenuBar(action)
            } label: {
              HStack(spacing: 3) {
                Image(systemName: action.symbolName).font(.system(size: 10))
                Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1)
              }
              .frame(maxWidth: .infinity, minHeight: 24)
              .background(palette.raised.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("devpilot.menu.windowLayout.\(action.rawValue)")
          }
        }
        if let message = coordinator.lastStatusMessage, !message.isEmpty {
          Text(message)
            .font(.system(size: 10.5))
            .foregroundStyle(palette.muted)
            .lineLimit(1)
        }
      } else {
        Text(store.requiresRecovery ? "配置异常，点击“设置”恢复。" : "已关闭（点击“设置”开启并授权辅助功能）")
          .font(.system(size: 11))
          .foregroundStyle(palette.muted)
      }
    }
    .accessibilityIdentifier("devpilot.menu.windowLayout")
  }
}
