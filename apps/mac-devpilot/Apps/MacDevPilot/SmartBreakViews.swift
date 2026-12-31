import AppKit
import Combine
import DevPilotCore
import SwiftUI

/// Forwards controller changes only while a retained view's owning window is visible.
@MainActor
final class SmartBreakVisibilityRelay: ObservableObject {
  private let controller: SmartBreakController
  private var subscription: AnyCancellable?
  private(set) var isForwarding = false

  init(controller: SmartBreakController) {
    self.controller = controller
  }

  func setVisible(_ visible: Bool) {
    subscription?.cancel()
    subscription = nil
    isForwarding = visible
    guard visible else { return }
    objectWillChange.send()
    subscription = controller.objectWillChange.sink { [weak self] _ in
      self?.objectWillChange.send()
    }
  }
}

/// All mutations pass through the process-owned controller; this view owns no timers.
struct SmartBreakSettingsView: View {
  let controller: SmartBreakController
  let isVisible: Bool
  @StateObject private var relay: SmartBreakVisibilityRelay
  @State private var applicationName = ""
  @State private var bundleIdentifier = ""
  @State private var applicationScope = SmartBreakApplicationScope.frontmost
  @State private var confirmReset = false
  @State private var showsRestAppearance: Bool
  @State private var previewScene: SmartBreakRestScene?
  @State private var showsHistory = false
  @Environment(\.smartBreakRestAppearanceInitiallyOpen) private var initiallyShowsRestAppearance
  @Environment(\.smartBreakPreviewDate) private var previewDate
  @State private var selectedScene = SmartBreakRestScene.screenRest
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
  @AppStorage(SmartBreakRestAppearanceKey.date) private var showDate = true
  @AppStorage(SmartBreakRestAppearanceKey.elapsed) private var showElapsed = true
  @AppStorage(SmartBreakRestAppearanceKey.footer) private var showFooter = true
  @AppStorage(SmartBreakRestAppearanceKey.dim) private var dimClock = false
  @AppStorage(SmartBreakRestAppearanceKey.background) private var background =
    SmartBreakRestBackground.legacyDefault

  init(controller: SmartBreakController, isVisible: Bool, startsInRestAppearance: Bool = false) {
    self.controller = controller
    self.isVisible = isVisible
    _relay = StateObject(wrappedValue: SmartBreakVisibilityRelay(controller: controller))
    _showsRestAppearance = State(initialValue: startsInRestAppearance)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      if showsRestAppearance {
        restAppearance
      } else {
        settingsHeader()
        if let error = controller.errorMessage ?? controller.store.errorMessage {
          Label(error, systemImage: "exclamationmark.triangle")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
            .accessibilityIdentifier("devpilot.smartBreak.settings.error")
        }
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: DevPilotMetrics.sectionSpacing) {
            timingSection.frame(minWidth: 350, maxWidth: .infinity)
            cycleSection.frame(width: 356)
          }
          VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
            timingSection
            cycleSection
          }
        }
        .padding(.top, 22)
        VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
          screensaverSection
          rhythm
          presentation
          smartPause
          applications
        }
        .disabled(controller.store.requiresRecovery)
        history
        recovery
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(palette.text)
    .accessibilityIdentifier("devpilot.smartBreak.settings")
    .onAppear {
      relay.setVisible(isVisible)
      if initiallyShowsRestAppearance { showsRestAppearance = true }
    }
    .onChange(of: isVisible) { _, visible in
      relay.setVisible(visible)
      if !visible {
        previewScene = nil
        showsHistory = false
      }
    }
    .onDisappear { relay.setVisible(false) }
    .sheet(item: $previewScene) { scene in
      previewSheet(scene)
    }
    .sheet(isPresented: $showsHistory) {
      VStack(alignment: .trailing, spacing: 16) {
        history
        Button("完成") { showsHistory = false }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .keyboardShortcut(.cancelAction)
      }
      .padding(22)
      .frame(minWidth: 420)
    }
  }

  private func settingsHeader(appearance: Bool = false) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 16) {
        heading(appearance: appearance)
        Spacer(minLength: 4)
        headerActions(appearance: appearance)
      }
      VStack(alignment: .leading, spacing: 12) {
        heading(appearance: appearance)
        headerActions(appearance: appearance)
      }
    }
  }

  private func heading(appearance: Bool) -> some View {
    DevPilotSettingsTitle(
      title: "智能休息",
      subtitle: appearance ? "预览静默画面，调整前台屏保和定时休息的显示内容。" : "设置休息时长和自动暂停条件。",
      symbol: "leaf",
      color: palette.isLight ? Color(red: 0.03, green: 0.49, blue: 0.44) : .teal)
  }

  private func headerActions(appearance: Bool) -> some View {
    HStack(spacing: 10) {
      if appearance {
        Button {
          showsRestAppearance = false
        } label: {
          Label("计时设置", systemImage: "timer")
        }
        .buttonStyle(DevPilotButtonStyle())
      } else {
        Button {
          selectedScene = dimClock ? .dim : .screenRest
          showsRestAppearance = true
        } label: {
          Label("静默画面", systemImage: "paintpalette")
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.smartBreak.settings.restAppearance")
        Button {
          previewScene = dimClock ? .dim : .screenRest
        } label: {
          Label("前台屏保预览", systemImage: "display")
        }
        .buttonStyle(DevPilotButtonStyle())
        Button {
          previewScene = .timedBreak
        } label: {
          Label("定时休息预览", systemImage: "leaf")
        }
        .buttonStyle(DevPilotButtonStyle())
      }
    }
  }

  private var timingSection: some View {
    paneGroup("计时与提醒", verticalPadding: 0) {
      VStack(spacing: 0) {
        preferenceRow("启用定时休息", subtitle: "前台屏保可独立使用。", symbol: "stopwatch") {
          Toggle("启用定时休息", isOn: enabled)
            .labelsHidden().toggleStyle(.switch).tint(palette.primary)
            .accessibilityIdentifier("devpilot.smartBreak.enabled")
        }
        DevPilotSettingsDivider()
        preferenceRow("工作时长", subtitle: "每轮工作结束后进入休息。", symbol: "clock") {
          durationPicker("工作时长", value: setting(\.workIntervalMinutes), range: 15...240)
        }
        DevPilotSettingsDivider()
        preferenceRow("休息时长", subtitle: "可在菜单栏中提前休息。", symbol: "cup.and.saucer") {
          durationPicker("休息时长", value: setting(\.breakDurationMinutes), range: 1...10)
        }
        DevPilotSettingsDivider()
        preferenceRow("摄像头使用时自动暂停", subtitle: "摄像头被其他应用使用时暂停提醒。", symbol: "video") {
          Toggle("摄像头使用时自动暂停", isOn: setting(\.suppressDuringCameraUse))
            .labelsHidden().toggleStyle(.switch).tint(palette.primary)
            .accessibilityIdentifier("devpilot.smartBreak.camera")
        }
        DevPilotSettingsDivider()
        preferenceRow("所有显示器", subtitle: "在所有可用屏幕上显示定时休息。", symbol: "display") {
          Toggle(
            "所有显示器",
            isOn: Binding(
              get: { controller.settings.displayStrategy == .all },
              set: { setting(\.displayStrategy).wrappedValue = $0 ? .all : .primary }
            )
          )
          .labelsHidden().toggleStyle(.switch).tint(palette.primary)
          .accessibilityIdentifier("devpilot.smartBreak.displayStrategy")
        }
      }
      .disabled(controller.store.requiresRecovery)
    }
  }

  private var cycleSection: some View {
    let snapshot = controller.snapshot
    let fraction = SmartBreakRestScreen.remainingFraction(
      remaining: snapshot.remainingWorkSeconds, elapsed: snapshot.elapsedWorkSeconds)
    let color = palette.success
    return paneGroup("本轮计时", verticalPadding: DevPilotMetrics.cardFreeformPadding) {
      VStack(spacing: 18) {
        ZStack {
          Circle().fill(palette.primary.opacity(0.10))
          Circle().strokeBorder(color.opacity(0.2), lineWidth: 5)
          Circle().trim(from: 0, to: fraction)
            .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .rotationEffect(.degrees(-90)).padding(2.5)
            .accessibilityHidden(true)
          VStack(spacing: 10) {
            Text(
              SmartBreakTime.clock(snapshot.remainingWorkSeconds + snapshot.graceRemainingSeconds)
            )
            .font(.system(size: 34, weight: .semibold)).monospacedDigit()
            .minimumScaleFactor(0.65).lineLimit(1)
            Text("休息 \(controller.settings.breakDurationMinutes) 分钟")
              .font(DevPilotTypography.body).foregroundStyle(palette.sub)
          }
          .padding(18)
          .accessibilityElement(children: .combine)
        }
        .frame(width: 190, height: 190)
        Spacer(minLength: 0)
        Text("工作与休息").font(.system(size: 19, weight: .semibold))
        SmartBreakStatus(snapshot: snapshot)
        Button {
          showsHistory = true
        } label: {
          Label("查看休息记录", systemImage: "arrow.up.right")
            .frame(width: 176)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .padding(.top, 12)
      }
      .frame(maxWidth: .infinity)
      .frame(minHeight: 340)
      .padding(.vertical, 18)
    }
  }

  private func durationPicker(_ title: String, value: Binding<Int>, range: ClosedRange<Int>)
    -> some View
  {
    Stepper("\(value.wrappedValue) 分钟", value: value, in: range)
      .monospacedDigit()
      .frame(width: 130)
      .accessibilityLabel(title)
      .accessibilityValue("\(value.wrappedValue) 分钟")
  }

  private func paneGroup<Content: View>(
    _ title: String,
    verticalPadding: CGFloat = 0,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    DevPilotSettingsSection(title: title) {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
        verticalPadding: verticalPadding,
        content: content)
    }
  }

  private func preferenceRow<Control: View>(
    _ title: String, subtitle: String, symbol: String,
    height: CGFloat = DevPilotMetrics.rowMinHeight,
    @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Image(systemName: symbol)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(palette.muted)
        .frame(width: 20)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(DevPilotTypography.rowTitle)
        Text(subtitle).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: DevPilotMetrics.controlTrailingGap)
      control()
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: height)
  }

  private var restAppearance: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      settingsHeader(appearance: true)
      HStack {
        Text("静默画面").font(DevPilotTypography.sectionTitle).accessibilityAddTraits(.isHeader)
        Spacer()
        Text("选择一种画面后可进入预览").font(DevPilotTypography.body).foregroundStyle(palette.sub)
      }
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 16) {
          ForEach(SmartBreakRestScene.allCases) { scene in
            sceneCard(scene).frame(minWidth: 200, maxWidth: .infinity)
          }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
          ForEach(SmartBreakRestScene.allCases) { scene in
            sceneCard(scene)
          }
        }
      }
      Text("显示内容").font(DevPilotTypography.sectionTitle).accessibilityAddTraits(.isHeader)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 24) {
          appearanceOptions.frame(minWidth: 345)
          previewPanel.frame(width: 358)
        }
        VStack(alignment: .leading, spacing: 16) {
          appearanceOptions
          previewPanel
        }
      }
      Picker("画面背景", selection: $background) {
        Text("自动").tag(SmartBreakRestBackground.automatic)
        Text("静湖").tag(SmartBreakRestBackground.lake)
        Text("休息主题").tag(SmartBreakRestBackground.ambient)
      }
      .pickerStyle(.segmented)
      .frame(maxWidth: 420)
      .accessibilityIdentifier("devpilot.smartBreak.appearance.background")
      .help("自动使用静湖或已选的自定义休息主题。")
    }
    .accessibilityIdentifier("devpilot.smartBreak.appearance")
  }

  private var appearanceOptions: some View {
    DevPilotSettingsCardBox {
      VStack(spacing: 0) {
        preferenceRow("日期", subtitle: "前台屏保和低亮时钟", symbol: "calendar") {
          Toggle("日期", isOn: $showDate).labelsHidden().toggleStyle(.switch).tint(palette.primary)
            .accessibilityIdentifier("devpilot.smartBreak.appearance.date")
        }
        DevPilotSettingsDivider()
        preferenceRow("已静默时长", subtitle: "仅前台屏保", symbol: "clock") {
          Toggle("已静默时长", isOn: $showElapsed).labelsHidden().toggleStyle(.switch)
            .tint(palette.primary)
            .accessibilityIdentifier("devpilot.smartBreak.appearance.elapsed")
        }
        DevPilotSettingsDivider()
        preferenceRow("底部提示", subtitle: "前台屏保和定时休息", symbol: "bubble.left") {
          Toggle("底部提示", isOn: $showFooter).labelsHidden().toggleStyle(.switch)
            .tint(palette.primary)
            .accessibilityIdentifier("devpilot.smartBreak.appearance.footer")
        }
      }
    }
  }

  private var previewPanel: some View {
    DevPilotSettingsCardBox(
      horizontalPadding: DevPilotMetrics.cardFreeformPadding,
      verticalPadding: DevPilotMetrics.cardFreeformPadding
    ) {
      VStack(alignment: .leading, spacing: 14) {
        Label(selectedScene.title, systemImage: selectedScene.symbol)
          .font(DevPilotTypography.sectionTitle)
        Text("预览不会锁定屏幕或暂停后台任务。")
          .font(DevPilotTypography.body).foregroundStyle(palette.sub)
        Button {
          previewScene = selectedScene
        } label: {
          Label("预览画面", systemImage: "arrow.up.left.and.arrow.down.right")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .accessibilityIdentifier("devpilot.smartBreak.appearance.preview")
        HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
          Text("低亮时钟用作前台屏保").font(DevPilotTypography.rowTitle)
          Spacer(minLength: DevPilotMetrics.controlTrailingGap)
          Toggle("低亮时钟用作前台屏保", isOn: $dimClock)
            .toggleStyle(.switch).labelsHidden().tint(palette.primary)
            .accessibilityIdentifier("devpilot.smartBreak.appearance.dim")
        }
      }
    }
  }

  private func sceneCard(_ scene: SmartBreakRestScene) -> some View {
    let selected = scene == selectedScene
    return Button {
      selectedScene = scene
    } label: {
      VStack(alignment: .leading, spacing: 12) {
        preview(scene, useSelectedBackground: false)
          .aspectRatio(16.0 / 9, contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 10))
          .padding(4)
          .background(
            palette.panel, in: RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
          )
          .overlay {
            RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
              .strokeBorder(
                selected ? palette.accent : palette.text.opacity(0.14), lineWidth: selected ? 2 : 1)
          }
          .accessibilityHidden(true)
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(scene.title).font(DevPilotTypography.rowTitle)
            Text(scene.subtitle).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          }
          Spacer()
          Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 18)).foregroundStyle(selected ? palette.primary : palette.muted)
            .accessibilityHidden(true)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("devpilot.smartBreak.appearance.scene.\(scene.rawValue)")
  }

  private func preview(_ scene: SmartBreakRestScene, useSelectedBackground: Bool) -> some View {
    let seconds = TimeInterval(controller.settings.breakDurationMinutes * 60)
    let snapshot = SmartBreakSnapshot(
      remainingBreakSeconds: scene == .timedBreak ? seconds - 18 : 0,
      elapsedBreakSeconds: scene == .timedBreak ? 18 : 1)
    return SmartBreakRestScreen(
      scene: scene, snapshot: snapshot, settings: controller.settings, date: previewDate ?? Date(),
      showDate: showDate, showElapsed: showElapsed, showFooter: showFooter,
      ambient: useSelectedBackground
        && background.usesAmbientTheme(controller.settings.overlayTheme),
      decorates: false)
  }

  private func previewSheet(_ scene: SmartBreakRestScene) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text(scene.title).font(DevPilotTypography.sectionTitle)
        Spacer()
        Button("关闭预览") { previewScene = nil }
          .buttonStyle(DevPilotButtonStyle())
          .keyboardShortcut(.cancelAction)
      }
      .padding(14)
      preview(scene, useSelectedBackground: true)
        .aspectRatio(16.0 / 9, contentMode: .fit)
    }
    .frame(idealWidth: 880)
  }

  private var screensaverSection: some View {
    section("前台屏保与快捷键", symbol: "display") {
      compactSwitchRow(
        "启用全局快捷键", isOn: setting(\.shortcutEnabled),
        identifier: "devpilot.smartBreak.shortcutEnabled")
      ShortcutRecorderRow(controller: controller, isVisible: isVisible)
      compactSwitchRow(
        "手动屏保覆盖所有显示器", isOn: setting(\.screensaverCoversAllDisplays),
        identifier: "devpilot.smartBreak.screensaverAllDisplays")
      if let hotKeyError = controller.hotKeyErrorMessage {
        Label(hotKeyError, systemImage: "exclamationmark.triangle")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
          .accessibilityIdentifier("devpilot.smartBreak.hotKeyError")
      }
      Text("即使关闭定时休息提醒，全局快捷键与前台屏保仍可随时开启。手动唤起的屏保不会自动结束，仅支持手动退出。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private var rhythm: some View {
    section("时长和提前提醒", symbol: "timer") {
      HStack(alignment: .top, spacing: 24) {
        durationControl(
          title: "连续工作", value: setting(\.workIntervalMinutes), presets: [30, 45, 60, 90],
          range: 15...240, identifier: "workMinutes")
        Rectangle().fill(palette.separator).frame(width: 1)
        durationControl(
          title: "每次休息", value: setting(\.breakDurationMinutes), presets: [3, 5, 10],
          range: 1...10, identifier: "breakMinutes")
      }
      Text("修改工作或休息时长后，从一个新的工作周期开始。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      DevPilotSettingsDivider()
      Stepper(
        "提前提醒：\(controller.settings.warningSeconds) 秒",
        value: setting(\.warningSeconds), in: 0...60
      ).accessibilityIdentifier("devpilot.smartBreak.warningSeconds")
      Text("设为 0 可关闭提前提醒。提醒为轻量提示，不打断当前输入。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private var presentation: some View {
    section("休息界面", symbol: "rectangle.inset.filled") {
      VStack(alignment: .leading, spacing: 8) {
        Text("界面主题")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
          spacing: 10
        ) {
          ForEach(SmartBreakOverlayTheme.allCases, id: \.self) { theme in
            themeCard(for: theme)
          }
        }
        Button("使用静湖背景") { background = .lake }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.smartBreak.appearance.stillLake")
        compactSwitchRow(
          "启用界面柔和动效", isOn: setting(\.ambientAnimationEnabled),
          identifier: "devpilot.smartBreak.ambientAnimation")
        Text("主题应用于定时休息与前台屏保。关闭动效或开启系统「减弱动态效果」时使用静态主题。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
        if accessibilityReduceMotion {
          Label("当前系统已开启「减弱动态效果」，休息界面将以静态护眼画面呈现。", systemImage: "figure.walk.motion")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        }
      }
      DevPilotSettingsDivider()
      compactSwitchRow(
        "显示休息倒计时", isOn: setting(\.showCountdown),
        identifier: "devpilot.smartBreak.countdown")
      compactSwitchRow(
        "休息结束时播放提示音", isOn: setting(\.playCompletionSound),
        identifier: "devpilot.smartBreak.sound")
      Text("休息界面为纯静默界面，无快捷跳过按钮；定时休息如需紧急退出，请在休息界面连按两次 Esc。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      DevPilotSettingsDivider()
      Text("镜像投屏时始终暂停；扩展显示器与投屏分别判断。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private func themeCard(for theme: SmartBreakOverlayTheme) -> some View {
    let selected = background.usesAmbientTheme(theme) && controller.settings.overlayTheme == theme
    return Button {
      var next = controller.settings
      next.overlayTheme = theme
      controller.save(next)
      if !controller.store.requiresRecovery && controller.settings.overlayTheme == theme {
        background = .ambient
      }
    } label: {
      ZStack(alignment: .bottomLeading) {
        // Strictly static thumbnail (zero TimelineView, zero timers while Settings is retained).
        SmartBreakAmbientCanvas(
          theme: theme,
          isManualScreensaver: false,
          elapsed: theme.previewTime,
          progress: 0.45,
          reducedMotion: true
        )
        VStack(spacing: 4) {
          Text("02:35")
            .font(.system(size: 13, weight: .ultraLight, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.88))
          Capsule()
            .fill(theme.accentColor.opacity(0.75))
            .frame(width: 36, height: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .offset(y: -12)

        LinearGradient(
          colors: [.clear, .black.opacity(0.72)],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 44)

        VStack(alignment: .leading, spacing: 1) {
          Text(theme.displayName)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
          Text(theme.subtitle)
            .font(.system(size: 10))
            .foregroundStyle(.white.opacity(0.76))
            .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.bottom, 7)

        if selected {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.teal)
            .background(Circle().fill(.black.opacity(0.55)))
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
      }
      .frame(height: 92)
      .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(
            selected ? Color.teal : Color.secondary.opacity(0.28), lineWidth: selected ? 1.5 : 1)
      )
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.smartBreak.theme.\(theme.rawValue)")
    .accessibilityLabel("\(theme.displayName)，\(theme.subtitle)\(selected ? "，已选中" : "")")
  }

  private var smartPause: some View {
    section("智能暂停", symbol: "pause.circle") {
      compactSwitchRow(
        "标准 macOS 全屏应用在前台时暂停", isOn: setting(\.suppressDuringFullScreen),
        identifier: "devpilot.smartBreak.fullScreen")
      compactSwitchRow(
        "连接外接显示器时暂停", isOn: setting(\.suppressWhenExternalDisplayConnected),
        identifier: "devpilot.smartBreak.externalDisplay")
      compactSwitchRow(
        "长时间无操作视为自然休息", isOn: setting(\.pauseWhenIdle),
        identifier: "devpilot.smartBreak.idle")
      if controller.settings.pauseWhenIdle {
        Stepper(
          "自然休息阈值：\(controller.settings.idleThresholdSeconds) 秒",
          value: setting(\.idleThresholdSeconds), in: 60...900, step: 30
        ).accessibilityIdentifier("devpilot.smartBreak.idleThreshold")
      }
      Label("镜像投屏时自动暂停", systemImage: "checkmark.shield")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      Text("会议或暂停结束后保留剩余工作时间，并预留 2 分钟缓冲。长时间离开后重新开始工作周期。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      DevPilotSettingsDivider()
      SmartBreakPauseControls(controller: controller)
      Text("无法可靠识别所有第三方屏幕共享、自绘全屏或系统勿扰状态。演示前可手动开启会议模式，或添加应用规则。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        .fixedSize(horizontal: false, vertical: true)
      ForEach(controller.capabilityNotes, id: \.self) { note in
        Label(note, systemImage: "info.circle")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
    }
  }

  private var applications: some View {
    section("应用排除规则", symbol: "app.badge.checkmark") {
      Text("默认只在会议应用位于前台时暂停。选择「运行期间」后，该应用在后台也会暂停提醒。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      ForEach(controller.settings.applicationRules) { rule in
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(rule.name.isEmpty ? rule.bundleIdentifier : rule.name)
              .font(DevPilotTypography.rowTitle)
            Text(rule.bundleIdentifier)
              .font(DevPilotTypography.monoSmall).foregroundStyle(palette.muted)
              .textSelection(.enabled)
          }
          Spacer()
          Picker("暂停范围", selection: ruleScope(rule.bundleIdentifier)) {
            Text("仅前台").tag(SmartBreakApplicationScope.frontmost)
            Text("运行期间").tag(SmartBreakApplicationScope.running)
          }
          .pickerStyle(.segmented)
          .labelsHidden().frame(width: 140)
          .accessibilityLabel("\(rule.name) 暂停范围")
          Button {
            var next = controller.settings
            next.applicationRules.removeAll { $0.bundleIdentifier == rule.bundleIdentifier }
            controller.save(next)
          } label: {
            Image(systemName: "minus.circle").foregroundStyle(palette.muted)
          }
          .buttonStyle(.borderless).accessibilityLabel("移除 \(rule.name)")
          .accessibilityIdentifier("devpilot.smartBreak.removeRule.\(rule.bundleIdentifier)")
        }
      }
      DevPilotSettingsDivider()
      HStack(spacing: 8) {
        TextField("显示名称", text: $applicationName)
          .textFieldStyle(.roundedBorder).frame(width: 130)
          .accessibilityIdentifier("devpilot.smartBreak.ruleName")
        TextField("Bundle Identifier，如 us.zoom.xos", text: $bundleIdentifier)
          .textFieldStyle(.roundedBorder)
          .accessibilityIdentifier("devpilot.smartBreak.ruleBundle")
        Picker("新规则范围", selection: $applicationScope) {
          Text("仅前台").tag(SmartBreakApplicationScope.frontmost)
          Text("运行期间").tag(SmartBreakApplicationScope.running)
        }
        .pickerStyle(.segmented)
        .labelsHidden().frame(width: 140)
        Button("添加", action: addRule)
          .buttonStyle(DevPilotButtonStyle())
          .disabled(bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .accessibilityIdentifier("devpilot.smartBreak.addRule")
      }
      Text("使用应用的 Bundle Identifier 精确匹配；不读取窗口标题或保存应用活动记录。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private var history: some View {
    section("本地休息记录", symbol: "chart.bar.xaxis") {
      let completed = controller.store.history.filter { $0.outcome == .completed }
      HStack(spacing: 24) {
        historyMetric("完成休息", value: "\(completed.count) 次")
        historyMetric(
          "累计休息", value: "\(Int(completed.reduce(0) { $0 + $1.durationSeconds } / 60)) 分钟")
        Spacer()
        Text("最近 30 天 · 最多 200 条")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
      if controller.store.history.isEmpty {
        Text("完成第一次休息后，会在这里留下记录。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      } else {
        DevPilotSettingsDivider()
        ForEach(controller.store.history.sorted { $0.endedAt > $1.endedAt }.prefix(5)) { entry in
          HStack {
            Text(entry.endedAt, format: .dateTime.month().day().hour().minute())
              .foregroundStyle(palette.sub)
            Spacer()
            Text(outcomeTitle(entry.outcome))
            Text(SmartBreakTime.clock(entry.durationSeconds)).monospacedDigit()
              .foregroundStyle(palette.sub).frame(width: 52, alignment: .trailing)
          }.font(DevPilotTypography.rowSubtitle)
        }
      }
      Text("仅保存休息时间和结果。关闭提醒不会清空记录，不上传行为数据。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private var recovery: some View {
    VStack(alignment: .leading, spacing: 10) {
      if confirmReset {
        Text("恢复默认设置并关闭提醒？现有配置会先保留备份，休息记录不清空。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        HStack {
          Button("取消") { confirmReset = false }
            .buttonStyle(DevPilotButtonStyle())
          Button("保留备份并恢复") {
            controller.resetSettings()
            confirmReset = false
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .accessibilityIdentifier("devpilot.smartBreak.resetConfirm")
        }
      } else {
        Button("恢复智能休息默认设置") { confirmReset = true }
          .buttonStyle(DevPilotButtonStyle())
          .accessibilityIdentifier("devpilot.smartBreak.reset")
      }
    }
  }

  private var enabled: Binding<Bool> {
    Binding(get: { controller.settings.enabled }, set: { controller.setEnabled($0) })
  }

  private func setting<Value>(_ keyPath: WritableKeyPath<SmartBreakSettings, Value>) -> Binding<
    Value
  > {
    Binding(
      get: { controller.settings[keyPath: keyPath] },
      set: { value in
        var next = controller.settings
        next[keyPath: keyPath] = value
        controller.save(next)
      })
  }

  private func ruleScope(_ identifier: String) -> Binding<SmartBreakApplicationScope> {
    Binding(
      get: {
        controller.settings.applicationRules.first { $0.bundleIdentifier == identifier }?.scope
          ?? .frontmost
      },
      set: { scope in
        var next = controller.settings
        guard
          let index = next.applicationRules.firstIndex(where: { $0.bundleIdentifier == identifier })
        else { return }
        next.applicationRules[index].scope = scope
        controller.save(next)
      })
  }

  private func addRule() {
    let identifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = applicationName.trimmingCharacters(in: .whitespacesAndNewlines)
    var next = controller.settings
    next.applicationRules.append(
      .init(
        bundleIdentifier: identifier, name: name.isEmpty ? identifier : name,
        scope: applicationScope))
    controller.save(next)
    if controller.settings.applicationRules.contains(where: { $0.bundleIdentifier == identifier }) {
      applicationName = ""
      bundleIdentifier = ""
      applicationScope = .frontmost
    }
  }

  private func compactSwitchRow(_ title: String, isOn: Binding<Bool>, identifier: String) -> some View
  {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Text(title).font(DevPilotTypography.rowTitle)
      Spacer(minLength: DevPilotMetrics.controlTrailingGap)
      Toggle(title, isOn: isOn)
        .toggleStyle(.switch).labelsHidden().tint(palette.primary)
        .accessibilityIdentifier(identifier)
    }
  }

  private func durationControl(
    title: String, value: Binding<Int>, presets: [Int], range: ClosedRange<Int>, identifier: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text("\(value.wrappedValue)").font(.system(size: 32, weight: .light, design: .rounded))
          .monospacedDigit()
        Text("分钟").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
      HStack(spacing: 6) {
        ForEach(presets, id: \.self) { preset in
          Button("\(preset)") { value.wrappedValue = preset }
            .buttonStyle(DevPilotButtonStyle(prominent: value.wrappedValue == preset))
            .accessibilityLabel("\(title) \(preset) 分钟")
        }
      }
      Stepper("自定义分钟", value: value, in: range)
        .font(DevPilotTypography.rowSubtitle)
        .accessibilityIdentifier("devpilot.smartBreak.\(identifier)")
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func historyMetric(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(value).font(.system(size: 18, weight: .medium, design: .rounded))
      Text(title).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }
  }

  private func section<Content: View>(
    _ title: String, symbol: String, @ViewBuilder content: () -> Content
  ) -> some View {
    DevPilotSettingsCardBox(
      horizontalPadding: DevPilotMetrics.cardFreeformPadding,
      verticalPadding: DevPilotMetrics.cardFreeformPadding
    ) {
      VStack(alignment: .leading, spacing: 12) {
        Label(title, systemImage: symbol).font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        content()
      }
    }
  }

  private func outcomeTitle(_ outcome: SmartBreakOutcome) -> String {
    switch outcome {
    case .completed: "已完成"
    case .earlyFinish: "提前结束"
    case .emergencyExit: "紧急退出"
    case .snoozed: "已延后"
    case .interrupted: "已中断"
    }
  }
}

struct SmartBreakMenuView: View {
  let controller: SmartBreakController
  let isVisible: Bool
  @StateObject private var relay: SmartBreakVisibilityRelay
  @State private var showsPauseMenu = false
  @Environment(\.smartBreakShowsPauseMenu) private var initiallyShowsPauseMenu
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design

  init(controller: SmartBreakController, isVisible: Bool) {
    self.controller = controller
    self.isVisible = isVisible
    _relay = StateObject(wrappedValue: SmartBreakVisibilityRelay(controller: controller))
  }

  private var snapshot: SmartBreakSnapshot { controller.snapshot }
  private var enabled: Bool { controller.settings.enabled }
  private var isManual: Bool {
    snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver
  }
  private var isScheduled: Bool {
    snapshot.phase == .breakActive && snapshot.sessionKind == .scheduled
  }
  private var compact: Bool { design.menu.width <= 400 }
  private var wide: Bool { design.menu.width >= 540 }
  private var mint: Color {
    palette.isLight
      ? Color(red: 0.03, green: 0.49, blue: 0.44) : Color(red: 0.31, green: 0.88, blue: 0.76)
  }
  private var dialColor: Color {
    if !enabled && !isManual { return palette.muted }
    if snapshot.pause?.meetingMode == true { return palette.accent }
    if [.paused, .suppressed, .warning].contains(snapshot.phase) { return palette.warning }
    return mint
  }

  var body: some View {
    VStack(spacing: 0) {
      header
        .frame(height: 40)
        .padding(.horizontal, 20)
        .padding(.top, compact ? 15 : 16)
      dial
        .frame(height: 2 * design.menu.countdownRadius + 24)
        .padding(.top, compact ? 6 : wide ? 15 : 7)
        .padding(.bottom, wide ? 22 : 14)
      VStack(spacing: compact ? 9 : 11) {
        primaryAction
        SmartBreakPauseControls(controller: controller, menuPresentation: true) {
          showsPauseMenu.toggle()
        }
        if snapshot.phase == .warning {
          Button("延后 5 分钟", action: controller.snooze)
            .accessibilityIdentifier("devpilot.smartBreak.menu.snooze")
        }
        DevPilotSettingsDivider()
        screensaverCard
        statusDetails
      }
      .padding(.horizontal, 20)
      .padding(.bottom, compact ? 8 : 10)
    }
    .foregroundStyle(palette.text)
    .overlayPreferenceValue(SmartBreakPauseAnchor.self) { anchor in
      if showsPauseMenu, enabled, let anchor {
        GeometryReader { geometry in
          let frame = geometry[anchor]
          let height: CGFloat =
            (compact ? 31 : 34) * CGFloat(SmartBreakPauseOption.allCases.count) + 12
          ZStack {
            Rectangle().fill(.clear).contentShape(Rectangle())
              .onTapGesture { showsPauseMenu = false }
              .accessibilityHidden(true)
            SmartBreakPauseList(controller: controller) { showsPauseMenu = false }
              .frame(width: frame.width)
              .position(x: frame.midX, y: frame.minY - height / 2 - 8)
          }
        }
      }
    }
    .accessibilityIdentifier("devpilot.smartBreak.menu")
    .onAppear {
      relay.setVisible(isVisible)
      showsPauseMenu = initiallyShowsPauseMenu
    }
    .onChange(of: isVisible) { _, visible in
      relay.setVisible(visible)
      if !visible { showsPauseMenu = false }
    }
    .onDisappear { relay.setVisible(false) }
  }

  private var header: some View {
    HStack(spacing: 9) {
      Image(systemName: "leaf").font(.system(size: 21, weight: .medium)).foregroundStyle(dialColor)
        .accessibilityHidden(true)
      Text("Smart Break").font(.system(size: 16, weight: .semibold))
      HStack(spacing: 7) {
        Circle().fill(dialColor).frame(width: 7, height: 7)
          .accessibilityHidden(true)
        Text(!enabled && !isManual ? "已关闭" : snapshot.statusText)
          .font(.system(size: 12.5))
          .foregroundStyle(dialColor)
          .lineLimit(1)
      }
      .padding(.leading, compact ? 7 : 12)
      .accessibilityIdentifier("devpilot.smartBreak.status")
      Spacer(minLength: 4)
      Toggle(
        "开启智能休息",
        isOn: Binding(get: { controller.settings.enabled }, set: { controller.setEnabled($0) })
      )
      .labelsHidden().toggleStyle(SmartBreakMenuToggleStyle(color: mint))
      .disabled(controller.store.requiresRecovery)
      .accessibilityIdentifier("devpilot.smartBreak.menu.enabled")
    }
  }

  private var dial: some View {
    let fraction: CGFloat =
      isScheduled
      ? SmartBreakRestScreen.remainingFraction(
        remaining: snapshot.remainingBreakSeconds, elapsed: snapshot.elapsedBreakSeconds)
      : SmartBreakRestScreen.remainingFraction(
        remaining: snapshot.remainingWorkSeconds, elapsed: snapshot.elapsedWorkSeconds)
    let graduated = enabled || isManual
    let moving = dialColor == mint
    return ZStack {
      if design.usesDecoration {
        SmartBreakDialWaves(
          radius: design.menu.countdownRadius, color: dialColor, isLight: palette.isLight
        )
        .accessibilityHidden(true)
      }
      SmartBreakDial(
        radius: design.menu.countdownRadius, color: dialColor, surface: palette.window,
        fraction: graduated && !isManual ? fraction : 0,
        endColor: moving ? (palette.isLight ? .blue : .cyan) : dialColor)
      VStack(spacing: compact ? 2 : 4) {
        Text(dialTitle).font(.system(size: 12.5)).foregroundStyle(palette.sub)
        Text(graduated ? SmartBreakTime.clock(displayRemaining) : "已关闭")
          .font(.system(size: graduated ? design.menu.timerDigits : 27, weight: .semibold))
          .tracking(-1.5).monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
          .foregroundStyle(graduated ? palette.text : palette.muted)
          .frame(maxWidth: design.menu.countdownRadius * 1.65)
        Text(dialDetail)
          .font(.system(size: 12.5)).monospacedDigit()
          .foregroundStyle(moving && !isScheduled && !isManual ? mint : palette.sub)
          .lineLimit(1)
      }
      .accessibilityElement(children: .combine)
    }
  }

  private var dialTitle: String {
    if isManual { return "前台屏保已开启" }
    if !enabled { return "休息提醒" }
    if isScheduled { return "本次休息剩余" }
    if snapshot.phase == .paused {
      return snapshot.pause?.meetingMode == true ? "会议期间暂停提醒" : "暂停提醒"
    }
    return "距离下次休息"
  }

  private var dialDetail: String {
    if isManual { return "仅手动退出" }
    if !enabled { return "随时开启" }
    if isScheduled { return "共 \(controller.settings.breakDurationMinutes) 分钟" }
    if snapshot.pause?.meetingMode == true { return "结束后恢复计时" }
    if let until = snapshot.pause?.until {
      return "恢复于 \(until.formatted(date: .omitted, time: .shortened))"
    }
    return "已工作  \(SmartBreakTime.clock(snapshot.elapsedWorkSeconds))"
  }

  private var displayRemaining: TimeInterval {
    if isManual { return snapshot.elapsedBreakSeconds }
    return isScheduled
      ? snapshot.remainingBreakSeconds
      : snapshot.remainingWorkSeconds + snapshot.graceRemainingSeconds
  }

  private var primaryAction: some View {
    let title: String
    let symbol: String
    let identifier: String
    let action: () -> Void
    let disabled: Bool
    if !enabled {
      title = "启用智能休息"
      symbol = "play"
      identifier = "devpilot.smartBreak.menu.enableAction"
      action = { controller.setEnabled(true) }
      disabled = controller.store.requiresRecovery
    } else if let pause = snapshot.pause {
      title = pause.meetingMode ? "结束会议模式" : "恢复计时"
      symbol = pause.meetingMode ? "video.slash" : "play"
      identifier = "devpilot.smartBreak.resume"
      action = controller.resume
      disabled = false
    } else {
      title = "立即休息 \(controller.settings.breakDurationMinutes) 分钟"
      symbol = "cup.and.saucer"
      identifier = "devpilot.smartBreak.menu.start"
      action = controller.startBreakNow
      disabled =
        ![.monitoring, .warning, .completed].contains(snapshot.phase)
        || snapshot.graceRemainingSeconds > 0
    }

    return Button(action: action) {
      Label(title, systemImage: symbol)
        .font(.system(size: 13.5, weight: .semibold))
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(SmartBreakControlStyle(prominent: true, height: compact ? 36 : 39))
    .disabled(disabled)
    .accessibilityIdentifier(identifier)
  }

  private var screensaverCard: some View {
    HStack(spacing: 10) {
      Image(systemName: "display").font(.system(size: 18)).foregroundStyle(palette.sub)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text("前台屏保").font(.system(size: 13.5, weight: .semibold))
          if controller.settings.shortcutEnabled {
            Text(controller.settings.shortcut.displayTitle)
              .font(.system(size: 11, weight: .medium, design: .monospaced))
              .foregroundStyle(palette.sub)
              .padding(.horizontal, 7).padding(.vertical, 3)
              .background(palette.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
          }
        }
        Text(
          isManual
            ? "已开启 \(SmartBreakTime.clock(snapshot.elapsedBreakSeconds)) · 仅手动退出" : "独立于定时休息，随时可用"
        )
        .font(.system(size: 12)).foregroundStyle(palette.muted).monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      Button(isManual ? "退出前台屏保" : "开启屏保", action: controller.toggleScreensaver)
        .buttonStyle(SmartBreakControlStyle(height: 30))
        .disabled(controller.store.requiresRecovery || isScheduled)
        .accessibilityLabel(isManual ? "退出前台屏保" : "开启前台屏保")
        .accessibilityIdentifier("devpilot.smartBreak.menu.screensaver")
    }
    .frame(minHeight: compact ? 51 : 63)
  }

  @ViewBuilder private var statusDetails: some View {
    if !snapshot.reasons.isEmpty {
      Text(snapshot.reasons.map(\.title).joined(separator: " · "))
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
        .accessibilityIdentifier("devpilot.smartBreak.menu.reasons")
    }
    if let until = snapshot.pause?.until {
      Text("暂停至 \(until.formatted(date: .abbreviated, time: .shortened))")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.muted)
    }
    if let hotKeyError = controller.hotKeyErrorMessage {
      Text(hotKeyError).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
        .fixedSize(horizontal: false, vertical: true)
    }
    if let message = controller.errorMessage ?? controller.store.errorMessage {
      Text(message).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.warning)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct SmartBreakDial: View {
  let radius: CGFloat
  let color: Color
  let surface: Color
  let fraction: CGFloat
  let endColor: Color
  var scale: CGFloat = 1

  var body: some View {
    let diameter = 2 * (radius + 12)
    ZStack {
      Circle().fill(surface).frame(width: diameter, height: diameter)
      Circle()
        .fill(
          RadialGradient(
            colors: [color.opacity(0.09), color.opacity(0.025)], center: .top, startRadius: 0,
            endRadius: 2 * radius)
        )
        .overlay { Circle().strokeBorder(color.opacity(0.18), lineWidth: 0.6) }
        .frame(width: diameter, height: diameter)
      Circle().stroke(color.opacity(0.16), lineWidth: 6 * scale)
        .frame(width: 2 * radius, height: 2 * radius)
      ticks
      if fraction > 0 {
        Circle().trim(from: 0, to: fraction)
          .stroke(
            LinearGradient(colors: [endColor, color], startPoint: .leading, endPoint: .trailing),
            style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round)
          )
          .rotationEffect(.degrees(-90))
          .scaleEffect(x: -1, y: 1)
          .frame(width: 2 * radius, height: 2 * radius)
        progressDot
      }
    }
    .frame(width: diameter, height: diameter)
    .accessibilityHidden(true)
  }

  private var ticks: some View {
    Canvas { context, size in
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      let tickRadius = radius - 12 * scale
      for index in 0..<60 {
        let major = index.isMultiple(of: 5)
        let angle = Double(index) * Double.pi / 30 - Double.pi / 2
        let xDirection = CGFloat(cos(angle))
        let yDirection = CGFloat(sin(angle))
        let tickLength: CGFloat = major ? 7 : 3.2
        let tickEnd = tickRadius - tickLength * scale
        let outer = CGPoint(
          x: center.x + tickRadius * xDirection, y: center.y + tickRadius * yDirection)
        let inner = CGPoint(
          x: center.x + tickEnd * xDirection, y: center.y + tickEnd * yDirection)
        var path = Path()
        path.move(to: outer)
        path.addLine(to: inner)
        let lineWidth: CGFloat = major ? 1.5 : 1
        context.stroke(
          path, with: .color(color.opacity(major ? 0.72 : 0.38)),
          style: StrokeStyle(lineWidth: lineWidth * scale, lineCap: .round))
      }
    }
  }

  private var progressDot: some View {
    let angle = -Double(fraction) * Double.pi * 2 - Double.pi / 2
    return Circle().fill(.white)
      .frame(width: 6.4 * scale, height: 6.4 * scale)
      .padding(2 * scale)
      .background(color, in: Circle())
      .shadow(color: color.opacity(0.85), radius: 5 * scale)
      .offset(x: radius * CGFloat(cos(angle)), y: radius * CGFloat(sin(angle)))
  }
}

private struct SmartBreakDialWaves: View {
  let radius: CGFloat
  let color: Color
  let isLight: Bool

  var body: some View {
    Canvas { context, size in
      let length = size.width / 2 - radius + 25
      for side in 0..<2 {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
          if side == 0 { return CGPoint(x: x, y: size.height / 2 + y) }
          return CGPoint(x: size.width - x, y: size.height / 2 - y)
        }
        for index in 0..<19 {
          let p = CGFloat(index) / 18
          let wave = Path { path in
            path.move(to: point(-4, -7 + 60 * p))
            path.addCurve(
              to: point(length * 0.7, 8 - 51 * p),
              control1: point(length * 0.4, -68 + 62 * p),
              control2: point(length * 0.42, 66 - 76 * p))
            path.addCurve(
              to: point(length * 1.1, -6 + 20 * p),
              control1: point(length * 0.98, -50 - 26 * p),
              control2: point(length * 0.94, -70 + 30 * p))
          }
          context.stroke(
            wave, with: .color(color.opacity((0.10 + 0.24 * p) * (isLight ? 0.7 : 1))),
            lineWidth: 0.78)
        }
      }
    }
  }
}

private struct SmartBreakControlStyle: ButtonStyle {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  var prominent = false
  var height: CGFloat = 33

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: prominent ? .semibold : .regular))
      .foregroundStyle(prominent ? .white : palette.text)
      .padding(.horizontal, 12)
      .frame(height: height)
      .background(
        prominent ? palette.primary : palette.raised.opacity(palette.isLight ? 1 : 0.77),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.text.opacity(0.11)) }
      .contentShape(RoundedRectangle(cornerRadius: 8))
      .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.48)
  }
}

private struct SmartBreakMenuToggleStyle: ToggleStyle {
  let color: Color
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      ZStack(alignment: configuration.isOn ? .trailing : .leading) {
        Capsule().fill(configuration.isOn ? color : palette.raised)
          .frame(width: 37, height: 21)
        Circle().fill(.white)
          .frame(width: 17, height: 17)
          .padding(2)
      }
      .frame(height: 32)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .opacity(isEnabled ? 1 : 0.48)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }
        .toggleStyle(.switch)
    }
  }
}

private struct SmartBreakPauseControls: View {
  let controller: SmartBreakController
  var menuPresentation = false
  var openPauseMenu: (() -> Void)?
  @Environment(\.devPilotDesign) private var design
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    HStack(spacing: 10) {
      if let openPauseMenu {
        Button(action: openPauseMenu) { label(pauseTitle, symbol: "pause") }
          .buttonStyle(.plain)
          .accessibilityIdentifier("devpilot.smartBreak.pause")
          .anchorPreference(key: SmartBreakPauseAnchor.self, value: .bounds) { $0 }
      } else {
        Menu {
          ForEach(SmartBreakPauseOption.allCases) { option in
            Button(option.title) { option.apply(to: controller) }
          }
        } label: {
          label(pauseTitle, symbol: "pause")
        }
        .menuStyle(.borderlessButton)
        .accessibilityIdentifier("devpilot.smartBreak.pause")
      }
      meetingMenu
      if !menuPresentation && controller.snapshot.pause != nil {
        Button("恢复", action: controller.resume)
          .accessibilityIdentifier("devpilot.smartBreak.resume")
      }
    }
    .controlSize(menuPresentation ? .regular : .small)
    .disabled(!controller.settings.enabled)
    .help("暂停期间不积压提醒。恢复后仍按其他暂停条件判断。")
  }

  private var meetingMenu: some View {
    Menu {
      Button("会议 15 分钟") { controller.pause(minutes: 15, meeting: true) }
      Button("会议 30 分钟") { controller.pause(minutes: 30, meeting: true) }
      Button("会议 60 分钟") { controller.pause(minutes: 60, meeting: true) }
      Button("直到手动恢复") { controller.pause(minutes: nil, meeting: true) }
    } label: {
      Label(meetingTitle, systemImage: "video")
        .font(menuPresentation ? .system(size: 13) : nil)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.visible)
    .tint(menuPresentation ? palette.text : nil)
    .frame(maxWidth: menuPresentation ? .infinity : nil)
    .frame(height: menuPresentation ? menuHeight : nil)
    .background {
      if menuPresentation { menuSurface }
    }
    .accessibilityIdentifier("devpilot.smartBreak.meeting")
  }

  private var meetingTitle: String {
    controller.snapshot.pause?.meetingMode == true ? "会议中" : "会议模式"
  }

  private var pauseTitle: String {
    controller.snapshot.pause?.meetingMode == false ? "调整暂停时间" : "暂停休息"
  }

  private var menuHeight: CGFloat { design.menu.width == 400 ? 32 : 35 }

  private var menuSurface: some View {
    RoundedRectangle(cornerRadius: 8)
      .fill(palette.raised.opacity(palette.isLight ? 1 : 0.77))
      .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.text.opacity(0.11)) }
  }

  private func menuLabel(_ title: String, symbol: String) -> some View {
    HStack(spacing: 8) {
      Label(title, systemImage: symbol)
      Image(systemName: "chevron.down").font(.system(size: 9))
        .accessibilityHidden(true)
    }
    .font(.system(size: 13))
    .foregroundStyle(palette.text)
  }

  @ViewBuilder
  private func label(_ title: String, symbol: String) -> some View {
    if menuPresentation {
      menuLabel(title, symbol: symbol)
        .frame(maxWidth: .infinity)
        .frame(height: menuHeight)
        .background { menuSurface }
        .contentShape(RoundedRectangle(cornerRadius: 8))
    } else {
      Label(title, systemImage: symbol)
    }
  }
}

private enum SmartBreakPauseOption: Int, CaseIterable, Identifiable {
  case quarterHour, halfHour, hour, tomorrow, manual

  var id: Self { self }

  var title: String {
    switch self {
    case .quarterHour: "暂停 15 分钟"
    case .halfHour: "暂停 30 分钟"
    case .hour: "暂停 1 小时"
    case .tomorrow: "暂停至明天"
    case .manual: "直到手动恢复"
    }
  }

  @MainActor
  func apply(to controller: SmartBreakController) {
    switch self {
    case .quarterHour: controller.pause(minutes: 15)
    case .halfHour: controller.pause(minutes: 30)
    case .hour: controller.pause(minutes: 60)
    case .tomorrow: controller.pauseUntilTomorrow()
    case .manual: controller.pause(minutes: nil)
    }
  }
}

private struct SmartBreakPauseAnchor: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
  }
}

private struct SmartBreakShowsPauseMenuKey: EnvironmentKey {
  static let defaultValue = false
}

private struct SmartBreakRestAppearanceInitiallyOpenKey: EnvironmentKey {
  static let defaultValue = false
}

private struct SmartBreakPreviewDateKey: EnvironmentKey {
  static let defaultValue: Date? = nil
}

extension EnvironmentValues {
  var smartBreakRestAppearanceInitiallyOpen: Bool {
    get { self[SmartBreakRestAppearanceInitiallyOpenKey.self] }
    set { self[SmartBreakRestAppearanceInitiallyOpenKey.self] = newValue }
  }

  var smartBreakPreviewDate: Date? {
    get { self[SmartBreakPreviewDateKey.self] }
    set { self[SmartBreakPreviewDateKey.self] = newValue }
  }

  var smartBreakShowsPauseMenu: Bool {
    get { self[SmartBreakShowsPauseMenuKey.self] }
    set { self[SmartBreakShowsPauseMenuKey.self] = newValue }
  }
}

private struct SmartBreakPauseList: View {
  let controller: SmartBreakController
  let dismiss: () -> Void
  @FocusState private var focused: SmartBreakPauseOption?
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design

  var body: some View {
    VStack(spacing: 0) {
      ForEach(SmartBreakPauseOption.allCases) { option in
        let highlighted = (focused ?? .quarterHour) == option
        Button {
          option.apply(to: controller)
          dismiss()
        } label: {
          HStack {
            Text(option.title)
              .font(.system(size: 13, weight: highlighted ? .semibold : .regular))
            Spacer()
            if highlighted {
              Image(systemName: "return")
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            }
          }
          .foregroundStyle(highlighted ? palette.text : palette.sub)
          .padding(.horizontal, 12)
          .frame(height: design.menu.width == 400 ? 31 : 34)
          .background(
            highlighted ? palette.selection : .clear, in: RoundedRectangle(cornerRadius: 7)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: option)
      }
    }
    .padding(6)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.text.opacity(0.23)) }
    .shadow(color: .black.opacity(0.27), radius: 12, y: 4)
    .onAppear { focused = .quarterHour }
    .onKeyPress(.upArrow) { moveFocus(by: -1) }
    .onKeyPress(.downArrow) { moveFocus(by: 1) }
    .onKeyPress(.return) {
      (focused ?? .quarterHour).apply(to: controller)
      dismiss()
      return .handled
    }
    .onExitCommand(perform: dismiss)
    .accessibilityIdentifier("devpilot.smartBreak.menu.pauseOptions")
  }

  private func moveFocus(by offset: Int) -> KeyPress.Result {
    let count = SmartBreakPauseOption.allCases.count
    let index = (focused ?? .quarterHour).rawValue
    focused = SmartBreakPauseOption(rawValue: (index + offset + count) % count)
    return .handled
  }
}

private struct SmartBreakStatus: View {
  @Environment(\.devPilotPalette) private var palette
  let snapshot: SmartBreakSnapshot

  var body: some View {
    DevPilotStatusBadge(text: snapshot.statusText, systemImage: symbol, color: color)
      .accessibilityIdentifier("devpilot.smartBreak.status")
  }

  private var symbol: String {
    switch snapshot.phase {
    case .disabled, .terminated: "circle"
    case .paused, .suppressed: "pause.circle.fill"
    case .breakActive, .completed: "leaf.fill"
    case .warning: "clock.badge.exclamationmark"
    case .monitoring: "clock"
    }
  }

  private var color: Color {
    switch snapshot.phase {
    case .disabled, .terminated: palette.muted
    case .paused, .suppressed, .warning: palette.warning
    case .breakActive, .completed, .monitoring: palette.success
    }
  }
}

enum SmartBreakTime {
  static func clock(_ seconds: TimeInterval) -> String {
    let value = seconds.isFinite ? Int(max(0, min(86_400, seconds)).rounded(.up)) : 0
    if value > 3_600 {
      return String(format: "%d:%02d:%02d", value / 3_600, (value / 60) % 60, value % 60)
    }
    return String(format: "%02d:%02d", value / 60, value % 60)
  }
}

struct ShortcutRecorderRow: View {
  @Environment(\.devPilotPalette) private var palette
  let controller: SmartBreakController
  let isVisible: Bool
  var onRecordingChange: (@MainActor (Bool) -> Void)? = nil
  @Environment(\.hotKeyRecordingLease) private var recordingLease
  @StateObject private var recorder = ShortcutRecorderMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Text("切换快捷键").font(DevPilotTypography.rowTitle)
        Text(controller.settings.shortcut.displayTitle)
          .font(DevPilotTypography.mono)
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
          .accessibilityIdentifier("devpilot.smartBreak.shortcutBadge")
        Button(controller.isRecordingShortcut ? "按 Esc 取消" : "录制快捷键") {
          if controller.isRecordingShortcut {
            recorder.stop()
          } else {
            recorder.start(
              controller: controller, recordingLease: recordingLease,
              onRecordingChange: onRecordingChange)
          }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(!controller.settings.shortcutEnabled)
        .accessibilityIdentifier("devpilot.smartBreak.recordShortcut")
        Button("恢复默认") {
          recorder.stop()
          var next = controller.settings
          next.shortcut = .defaultToggle
          recorder.validationError = nil
          controller.save(next)
        }
        .buttonStyle(.borderless)
        .font(DevPilotTypography.rowSubtitle)
        .disabled(
          !controller.settings.shortcutEnabled
            || controller.settings.shortcut == .defaultToggle
        )
        .accessibilityIdentifier("devpilot.smartBreak.resetShortcut")
        Spacer(minLength: 8)
        Button("立即开启屏保") {
          recorder.stop()
          controller.startManualScreensaver()
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.smartBreak.startScreensaver")
      }
      if let validationError = recorder.validationError {
        Text(validationError)
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
          .accessibilityIdentifier("devpilot.smartBreak.shortcutValidationError")
      }
    }
    .background(ShortcutRecorderWindowAnchor(recorder: recorder))
    .onChange(of: isVisible) { _, visible in
      if !visible { recorder.stop() }
    }
    .onChange(of: controller.settings.shortcutEnabled) { _, enabled in
      if !enabled { recorder.stop() }
    }
    .onDisappear { recorder.stop() }
  }
}

private struct ShortcutRecorderWindowAnchor: NSViewRepresentable {
  let recorder: ShortcutRecorderMonitor

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    recorder.hostView = view
    return view
  }

  func updateNSView(_: NSView, context: Context) {}
}

@MainActor
private final class ShortcutRecorderMonitor: ObservableObject {
  @Published var validationError: String?
  weak var hostView: NSView?
  private weak var controller: SmartBreakController?
  private var recordingLease: HotKeyRecordingLeaseCoordinator?
  private var leaseToken: UUID?
  private var onRecordingChange: (@MainActor (Bool) -> Void)?
  private var isLeaseActive = false
  private var resignObserver: AnyCancellable?
  private nonisolated(unsafe) var monitor: Any?

  deinit {
    if Thread.isMainThread, let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  func start(
    controller: SmartBreakController,
    recordingLease: HotKeyRecordingLeaseCoordinator? = nil,
    onRecordingChange: (@MainActor (Bool) -> Void)? = nil
  ) {
    stop()
    guard let window = hostView?.window else { return }
    let windowNumber = window.windowNumber
    self.controller = controller
    self.recordingLease = recordingLease
    self.onRecordingChange = onRecordingChange
    validationError = nil
    isLeaseActive = true
    leaseToken = recordingLease?.begin(owner: "smartBreak")
    onRecordingChange?(true)
    controller.setShortcutRecording(true)
    resignObserver = NotificationCenter.default.publisher(
      for: NSWindow.didResignKeyNotification, object: window
    ).sink { [weak self] _ in self?.stop() }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard Thread.isMainThread, event.windowNumber == windowNumber else { return event }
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
    controller?.setShortcutRecording(false)
    controller = nil
    let wasActive = isLeaseActive
    isLeaseActive = false
    if let token = leaseToken {
      leaseToken = nil
      recordingLease?.end(token)
    }
    recordingLease = nil
    let callback = onRecordingChange
    onRecordingChange = nil
    if wasActive { callback?(false) }
  }

  private func handle(keyCode: UInt16, modifierFlagsRaw: UInt) -> Bool {
    if keyCode == 53 {
      stop()
      return true
    }
    let flags = NSEvent.ModifierFlags(rawValue: modifierFlagsRaw).intersection([
      .command, .shift, .option, .control,
    ])
    let candidate = SmartBreakShortcut(
      keyCode: keyCode,
      command: flags.contains(.command),
      shift: flags.contains(.shift),
      option: flags.contains(.option),
      control: flags.contains(.control))
    guard SmartBreakShortcut.supportedKeyNames[keyCode] != nil else {
      validationError = "不支持该按键（\(candidate.keyLabel)），请使用字母、数字、常用符号、空格或 F1–F12。"
      return true
    }
    guard candidate.command || candidate.control || candidate.option else {
      validationError = "快捷键必须包含 ⌘、⌃ 或 ⌥ 修饰键。"
      return true
    }
    guard (try? candidate.validate()) != nil else {
      validationError = "组合键 \(candidate.displayTitle) 与系统或应用快捷键冲突，请更换组合键。"
      return true
    }
    guard let controller else {
      stop()
      return true
    }
    var next = controller.settings
    next.shortcut = candidate
    validationError = nil
    stop()
    controller.save(next)
    return true
  }
}
