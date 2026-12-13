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
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

  init(controller: SmartBreakController, isVisible: Bool) {
    self.controller = controller
    self.isVisible = isVisible
    _relay = StateObject(wrappedValue: SmartBreakVisibilityRelay(controller: controller))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      summary
      if let error = controller.errorMessage ?? controller.store.errorMessage {
        Label(error, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.smartBreak.settings.error")
      }
      VStack(alignment: .leading, spacing: 16) {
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
    .accessibilityIdentifier("devpilot.smartBreak.settings")
    .onAppear { relay.setVisible(isVisible) }
    .onChange(of: isVisible) { _, visible in relay.setVisible(visible) }
    .onDisappear { relay.setVisible(false) }
  }

  private var summary: some View {
    HStack(spacing: 14) {
      Image(systemName: "leaf.fill")
        .font(.system(size: 25, weight: .medium)).foregroundStyle(.teal)
        .frame(width: 54, height: 54)
        .background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
      VStack(alignment: .leading, spacing: 4) {
        Text("Smart Break").font(.system(size: 18, weight: .semibold))
        Text("专注工作，也为自己留一点空白。")
          .font(.caption).foregroundStyle(.secondary)
        SmartBreakStatus(snapshot: controller.snapshot)
      }
      Spacer()
      Toggle("开启休息提醒", isOn: enabled)
        .toggleStyle(.switch).fixedSize()
        .disabled(controller.store.requiresRecovery)
        .accessibilityIdentifier("devpilot.smartBreak.enabled")
    }
    .padding(18)
    .background(.teal.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
  }

  private var screensaverSection: some View {
    section("前台屏保与快捷键", symbol: "sparkles.tv") {
      Toggle("启用全局快捷键", isOn: setting(\.shortcutEnabled))
        .accessibilityIdentifier("devpilot.smartBreak.shortcutEnabled")
      ShortcutRecorderRow(controller: controller, isVisible: isVisible)
      Toggle("手动屏保覆盖所有显示器", isOn: setting(\.screensaverCoversAllDisplays))
        .accessibilityIdentifier("devpilot.smartBreak.screensaverAllDisplays")
      if let hotKeyError = controller.hotKeyErrorMessage {
        Label(hotKeyError, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.smartBreak.hotKeyError")
      }
      Text("即使关闭定时休息提醒，全局快捷键与前台屏保仍可随时开启。手动唤起的屏保不会自动结束，仅支持手动退出。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private var rhythm: some View {
    section("工作与休息", symbol: "timer") {
      HStack(alignment: .top, spacing: 24) {
        durationControl(
          title: "连续工作", value: setting(\.workIntervalMinutes), presets: [30, 45, 60, 90],
          range: 15...240, identifier: "workMinutes")
        Divider()
        durationControl(
          title: "每次休息", value: setting(\.breakDurationMinutes), presets: [3, 5, 10],
          range: 1...10, identifier: "breakMinutes")
      }
      Text("修改工作或休息时长后，从一个新的工作周期开始。")
        .font(.caption).foregroundStyle(.secondary)
      Divider()
      Stepper(
        "提前提醒：\(controller.settings.warningSeconds) 秒",
        value: setting(\.warningSeconds), in: 0...60
      ).accessibilityIdentifier("devpilot.smartBreak.warningSeconds")
      Text("设为 0 可关闭提前提醒。提醒为轻量提示，不打断当前输入。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private var presentation: some View {
    section("休息界面", symbol: "rectangle.inset.filled") {
      VStack(alignment: .leading, spacing: 8) {
        Text("界面主题")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
          spacing: 10
        ) {
          ForEach(SmartBreakOverlayTheme.allCases, id: \.self) { theme in
            themeCard(for: theme)
          }
        }
        Toggle("启用界面柔和动效", isOn: setting(\.ambientAnimationEnabled))
          .accessibilityIdentifier("devpilot.smartBreak.ambientAnimation")
        Text("主题同时应用于定时休息与前台屏保。关闭动效或开启系统「减弱动态效果」时将呈现静态护眼画面。")
          .font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if accessibilityReduceMotion {
          Label("当前系统已开启「减弱动态效果」，休息界面将以静态护眼画面呈现。", systemImage: "figure.walk.motion")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      Divider()
      Toggle("显示休息倒计时", isOn: setting(\.showCountdown))
        .accessibilityIdentifier("devpilot.smartBreak.countdown")
      Toggle("休息结束时播放提示音", isOn: setting(\.playCompletionSound))
        .accessibilityIdentifier("devpilot.smartBreak.sound")
      Text("休息界面为纯静默界面，无快捷跳过按钮；定时休息如需紧急退出，请在休息界面连按两次 Esc。")
        .font(.caption).foregroundStyle(.secondary)
      Divider()
      Picker("显示范围", selection: setting(\.displayStrategy)) {
        Text("仅主显示器（推荐）").tag(SmartBreakDisplayStrategy.primary)
        Text("所有显示器").tag(SmartBreakDisplayStrategy.all)
      }.accessibilityIdentifier("devpilot.smartBreak.displayStrategy")
      Text("镜像投屏时始终暂停；扩展显示器与投屏分别判断。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private func themeCard(for theme: SmartBreakOverlayTheme) -> some View {
    let selected = controller.settings.overlayTheme == theme
    return Button {
      var next = controller.settings
      next.overlayTheme = theme
      controller.save(next)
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
          .strokeBorder(selected ? Color.teal : Color.secondary.opacity(0.28), lineWidth: selected ? 1.5 : 1)
      )
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.smartBreak.theme.\(theme.rawValue)")
    .accessibilityLabel("\(theme.displayName)，\(theme.subtitle)\(selected ? "，已选中" : "")")
  }

  private var smartPause: some View {
    section("智能暂停", symbol: "pause.circle") {
      Toggle("摄像头被其他应用使用时暂停", isOn: setting(\.suppressDuringCameraUse))
        .accessibilityIdentifier("devpilot.smartBreak.camera")
      Toggle("标准 macOS 全屏应用在前台时暂停", isOn: setting(\.suppressDuringFullScreen))
        .accessibilityIdentifier("devpilot.smartBreak.fullScreen")
      Toggle("连接外接显示器时暂停", isOn: setting(\.suppressWhenExternalDisplayConnected))
        .accessibilityIdentifier("devpilot.smartBreak.externalDisplay")
      Toggle("长时间无操作视为自然休息", isOn: setting(\.pauseWhenIdle))
        .accessibilityIdentifier("devpilot.smartBreak.idle")
      if controller.settings.pauseWhenIdle {
        Stepper(
          "自然休息阈值：\(controller.settings.idleThresholdSeconds) 秒",
          value: setting(\.idleThresholdSeconds), in: 60...900, step: 30
        ).accessibilityIdentifier("devpilot.smartBreak.idleThreshold")
      }
      Label("镜像投屏时自动暂停", systemImage: "checkmark.shield")
        .font(.caption).foregroundStyle(.secondary)
      Text("会议或暂停结束后保留剩余工作时间，并预留 2 分钟缓冲。长时间离开后重新开始工作周期。")
        .font(.caption).foregroundStyle(.secondary)
      Divider()
      SmartBreakPauseControls(controller: controller)
      Text("无法可靠识别所有第三方屏幕共享、自绘全屏或系统勿扰状态。演示前可手动开启会议模式，或添加应用规则。")
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      ForEach(controller.capabilityNotes, id: \.self) { note in
        Label(note, systemImage: "info.circle")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var applications: some View {
    section("应用排除规则", symbol: "app.badge.checkmark") {
      Text("默认只在会议应用位于前台时暂停。选择「运行期间」后，该应用在后台也会暂停提醒。")
        .font(.caption).foregroundStyle(.secondary)
      ForEach(controller.settings.applicationRules) { rule in
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(rule.name.isEmpty ? rule.bundleIdentifier : rule.name).font(.callout)
            Text(rule.bundleIdentifier).font(.caption2).foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
          Spacer()
          Picker("暂停范围", selection: ruleScope(rule.bundleIdentifier)) {
            Text("仅前台").tag(SmartBreakApplicationScope.frontmost)
            Text("运行期间").tag(SmartBreakApplicationScope.running)
          }
          .labelsHidden().frame(width: 112)
          .accessibilityLabel("\(rule.name) 暂停范围")
          Button {
            var next = controller.settings
            next.applicationRules.removeAll { $0.bundleIdentifier == rule.bundleIdentifier }
            controller.save(next)
          } label: {
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
          }
          .buttonStyle(.borderless).accessibilityLabel("移除 \(rule.name)")
          .accessibilityIdentifier("devpilot.smartBreak.removeRule.\(rule.bundleIdentifier)")
        }
      }
      Divider()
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
        }.labelsHidden().frame(width: 100)
        Button("添加", action: addRule)
          .disabled(bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .accessibilityIdentifier("devpilot.smartBreak.addRule")
      }
      Text("使用应用的 Bundle Identifier 精确匹配；不读取窗口标题或保存应用活动记录。")
        .font(.caption).foregroundStyle(.secondary)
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
          .font(.caption).foregroundStyle(.secondary)
      }
      if controller.store.history.isEmpty {
        Text("完成第一次休息后，会在这里留下记录。")
          .font(.caption).foregroundStyle(.secondary)
      } else {
        Divider()
        ForEach(controller.store.history.sorted { $0.endedAt > $1.endedAt }.prefix(5)) { entry in
          HStack {
            Text(entry.endedAt, format: .dateTime.month().day().hour().minute())
              .foregroundStyle(.secondary)
            Spacer()
            Text(outcomeTitle(entry.outcome))
            Text(SmartBreakTime.clock(entry.durationSeconds)).monospacedDigit()
              .foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
          }.font(.caption)
        }
      }
      Text("仅保存休息时间和结果。关闭提醒不会清空记录，不上传行为数据。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private var recovery: some View {
    VStack(alignment: .leading, spacing: 10) {
      if confirmReset {
        Text("恢复默认设置并关闭提醒？现有配置会先保留备份，休息记录不清空。")
          .font(.caption)
        HStack {
          Button("取消") { confirmReset = false }
          Button("保留备份并恢复") {
            controller.resetSettings()
            confirmReset = false
          }.accessibilityIdentifier("devpilot.smartBreak.resetConfirm")
        }
      } else {
        Button("恢复智能休息默认设置") { confirmReset = true }
          .font(.caption).accessibilityIdentifier("devpilot.smartBreak.reset")
      }
    }
  }

  private var enabled: Binding<Bool> {
    Binding(get: { controller.settings.enabled }, set: controller.setEnabled)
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

  private func durationControl(
    title: String, value: Binding<Int>, presets: [Int], range: ClosedRange<Int>, identifier: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text("\(value.wrappedValue)").font(.system(size: 32, weight: .light, design: .rounded))
          .monospacedDigit()
        Text("分钟").font(.caption).foregroundStyle(.secondary)
      }
      HStack(spacing: 6) {
        ForEach(presets, id: \.self) { preset in
          Button("\(preset)") { value.wrappedValue = preset }
            .buttonStyle(.bordered)
            .tint(value.wrappedValue == preset ? .teal : .secondary)
            .accessibilityLabel("\(title) \(preset) 分钟")
        }
      }
      Stepper("自定义分钟", value: value, in: range)
        .font(.caption).accessibilityIdentifier("devpilot.smartBreak.\(identifier)")
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func historyMetric(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(value).font(.system(size: 18, weight: .medium, design: .rounded))
      Text(title).font(.caption).foregroundStyle(.secondary)
    }
  }

  private func section<Content: View>(
    _ title: String, symbol: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold))
      content()
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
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

  init(controller: SmartBreakController, isVisible: Bool) {
    self.controller = controller
    self.isVisible = isVisible
    _relay = StateObject(wrappedValue: SmartBreakVisibilityRelay(controller: controller))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 10) {
        Image(systemName: "leaf.fill").font(.system(size: 20)).foregroundStyle(.teal)
        VStack(alignment: .leading, spacing: 3) {
          Text("Smart Break").font(.system(size: 14, weight: .semibold))
          SmartBreakStatus(snapshot: controller.snapshot)
        }
        Spacer()
        Toggle(
          "开启智能休息",
          isOn: Binding(get: { controller.settings.enabled }, set: controller.setEnabled)
        )
        .labelsHidden().toggleStyle(.switch).controlSize(.small)
        .disabled(controller.store.requiresRecovery)
        .accessibilityIdentifier("devpilot.smartBreak.menu.enabled")
      }
      screensaverCard
      if controller.settings.enabled {
        timerCard
        if !controller.snapshot.reasons.isEmpty {
          Text(controller.snapshot.reasons.map(\.title).joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("devpilot.smartBreak.menu.reasons")
        }
        if let until = controller.snapshot.pause?.until {
          Text("暂停至 \(until.formatted(date: .abbreviated, time: .shortened))")
            .font(.caption).foregroundStyle(.secondary)
        }
        SmartBreakPauseControls(controller: controller)
        Button(
          "立即休息 \(controller.settings.breakDurationMinutes) 分钟", action: controller.startBreakNow
        )
        .controlSize(.small)
        .disabled(!canStartBreak)
        .accessibilityIdentifier("devpilot.smartBreak.menu.start")
      } else {
        Text("开启后，每 \(controller.settings.workIntervalMinutes) 分钟提醒休息。开会、镜像投屏时保持安静。")
          .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if let message = controller.errorMessage ?? controller.store.errorMessage {
        Text(message).font(.caption).foregroundStyle(.orange)
      }
    }
    .padding(16)
    .accessibilityIdentifier("devpilot.smartBreak.menu")
    .onAppear { relay.setVisible(isVisible) }
    .onChange(of: isVisible) { _, visible in relay.setVisible(visible) }
    .onDisappear { relay.setVisible(false) }
  }

  private var isManualScreensaver: Bool {
    controller.snapshot.phase == .breakActive
      && controller.snapshot.sessionKind == .manualScreensaver
  }

  private var isScheduledBreak: Bool {
    controller.snapshot.phase == .breakActive
      && controller.snapshot.sessionKind == .scheduled
  }

  private var screensaverCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text("前台屏保")
              .font(.system(size: 12, weight: .semibold))
            if controller.settings.shortcutEnabled {
              Text(controller.settings.shortcut.displayTitle)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
            }
          }
          Text(
            isManualScreensaver
              ? "已开启 \(SmartBreakTime.clock(controller.snapshot.elapsedBreakSeconds)) · 仅手动退出"
              : "随时静默屏幕，不受定时开关影响"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .monospacedDigit()
        }
        Spacer(minLength: 8)
        Button(isManualScreensaver ? "退出前台屏保" : "开启前台屏保") {
          controller.toggleScreensaver()
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(controller.store.requiresRecovery || isScheduledBreak)
        .accessibilityIdentifier("devpilot.smartBreak.menu.screensaver")
      }
      if let hotKeyError = controller.hotKeyErrorMessage {
        Text(hotKeyError)
          .font(.caption2)
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(12)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

  private var timerCard: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 5) {
        Text(timerCardTitle)
          .font(.caption).foregroundStyle(.secondary)
        Text(SmartBreakTime.clock(displayRemaining))
          .font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
      }
      Spacer()
      VStack(alignment: .trailing, spacing: 5) {
        Text("已工作").font(.caption).foregroundStyle(.secondary)
        Text(SmartBreakTime.clock(controller.snapshot.elapsedWorkSeconds))
          .font(.callout).monospacedDigit()
      }
    }
    .padding(14).background(.teal.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
  }

  private var timerCardTitle: String {
    if isManualScreensaver { return "前台屏保已开启" }
    if controller.snapshot.phase == .breakActive { return "本次休息剩余" }
    return "距离下次休息"
  }

  private var displayRemaining: TimeInterval {
    if isManualScreensaver { return controller.snapshot.elapsedBreakSeconds }
    return controller.snapshot.phase == .breakActive
      ? controller.snapshot.remainingBreakSeconds
      : controller.snapshot.remainingWorkSeconds + controller.snapshot.graceRemainingSeconds
  }

  private var canStartBreak: Bool {
    [.monitoring, .warning, .completed].contains(controller.snapshot.phase)
      && controller.snapshot.graceRemainingSeconds <= 0
  }
}

private struct SmartBreakPauseControls: View {
  let controller: SmartBreakController

  var body: some View {
    HStack(spacing: 10) {
      Menu {
        Button("暂停 15 分钟") { controller.pause(minutes: 15) }
        Button("暂停 30 分钟") { controller.pause(minutes: 30) }
        Button("暂停 1 小时") { controller.pause(minutes: 60) }
        Button("暂停至明天", action: controller.pauseUntilTomorrow)
        Button("直到手动恢复") { controller.pause(minutes: nil) }
      } label: {
        Label("暂停休息", systemImage: "pause")
      }
      .accessibilityIdentifier("devpilot.smartBreak.pause")
      Menu {
        Button("会议 15 分钟") { controller.pause(minutes: 15, meeting: true) }
        Button("会议 30 分钟") { controller.pause(minutes: 30, meeting: true) }
        Button("会议 60 分钟") { controller.pause(minutes: 60, meeting: true) }
        Button("直到手动恢复") { controller.pause(minutes: nil, meeting: true) }
      } label: {
        Label("会议模式", systemImage: "video")
      }
      .accessibilityIdentifier("devpilot.smartBreak.meeting")
      if controller.snapshot.pause != nil {
        Button("恢复", action: controller.resume)
          .accessibilityIdentifier("devpilot.smartBreak.resume")
      }
    }
    .controlSize(.small).disabled(!controller.settings.enabled)
  }
}

private struct SmartBreakStatus: View {
  let snapshot: SmartBreakSnapshot

  var body: some View {
    Label(snapshot.statusText, systemImage: symbol)
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(color)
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
    case .disabled, .terminated: .secondary
    case .paused, .suppressed, .warning: .orange
    case .breakActive, .completed, .monitoring: .teal
    }
  }
}

enum SmartBreakTime {
  static func clock(_ seconds: TimeInterval) -> String {
    let value = seconds.isFinite ? Int(max(0, min(86_400, seconds)).rounded(.up)) : 0
    return String(format: "%02d:%02d", value / 60, value % 60)
  }
}

private struct ShortcutRecorderRow: View {
  let controller: SmartBreakController
  let isVisible: Bool
  @StateObject private var recorder = ShortcutRecorderMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Text("切换快捷键")
        Text(controller.settings.shortcut.displayTitle)
          .font(.system(.callout, design: .monospaced))
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
          .accessibilityIdentifier("devpilot.smartBreak.shortcutBadge")
        Button(controller.isRecordingShortcut ? "按 Esc 取消" : "录制快捷键") {
          if controller.isRecordingShortcut {
            recorder.stop()
          } else {
            recorder.start(controller: controller)
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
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
        .font(.caption)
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
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.smartBreak.startScreensaver")
      }
      if let validationError = recorder.validationError {
        Text(validationError)
          .font(.caption)
          .foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.smartBreak.shortcutValidationError")
      }
    }
    .onChange(of: isVisible) { _, visible in
      if !visible { recorder.stop() }
    }
    .onChange(of: controller.settings.shortcutEnabled) { _, enabled in
      if !enabled { recorder.stop() }
    }
    .onDisappear { recorder.stop() }
  }
}

@MainActor
private final class ShortcutRecorderMonitor: ObservableObject {
  @Published var validationError: String?
  private weak var controller: SmartBreakController?
  private nonisolated(unsafe) var monitor: Any?

  deinit {
    if Thread.isMainThread, let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  func start(controller: SmartBreakController) {
    stop()
    self.controller = controller
    validationError = nil
    controller.setShortcutRecording(true)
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
    controller?.setShortcutRecording(false)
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
    controller.save(next)
    validationError = nil
    stop()
    return true
  }
}
