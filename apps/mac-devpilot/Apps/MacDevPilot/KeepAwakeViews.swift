import DevPilotCore
import SwiftUI

struct KeepAwakeMenuCardView: View {
  @ObservedObject var controller: KeepAwakeController
  @ObservedObject var store: KeepAwakePreferencesStore
  let onOpenSettings: @MainActor () -> Void
  @Environment(\.devPilotPalette) private var palette
  @State private var showOptions = false
  @State private var showUntilPicker = false
  @State private var customTime = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)

  init(controller: KeepAwakeController, onOpenSettings: @escaping @MainActor () -> Void) {
    self.controller = controller
    self.store = controller.store
    self.onOpenSettings = onOpenSettings
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Label(
          controller.isActive
            ? "防休眠 · \(controller.activePreset?.shortLabel ?? "开启")"
            : "防休眠",
          systemImage: controller.isActive ? "cup.and.saucer.fill" : "cup.and.saucer"
        )
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(controller.isActive ? palette.accent : palette.sub)
        if let summary = controller.remainingSummary() {
          Text(summary)
            .font(.system(size: 10.5))
            .foregroundStyle(palette.muted)
            .lineLimit(1)
        }
        Spacer()
        Button(showOptions ? "收起" : "选项") {
          showOptions.toggle()
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11))
        .foregroundStyle(palette.muted)
        if controller.isActive {
          Button("停止") { controller.stop(reason: .userStopped) }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(palette.warning)
        }
        Button("设置", action: onOpenSettings)
          .buttonStyle(.borderless)
          .font(.system(size: 11))
          .foregroundStyle(palette.muted)
      }

      LazyVGrid(columns: columns, spacing: 4) {
        ForEach(KeepAwakePreset.builtInPills) { preset in
          let selected = controller.isActive && controller.activePreset == preset
          pillButton(label: preset.shortLabel, selected: selected) {
            controller.togglePreset(preset)
          }
          .accessibilityIdentifier("devpilot.menu.keepAwake.\(preset.id)")
        }
        let isUntilActive: Bool = {
          if case .until = controller.activePreset { return controller.isActive }
          return false
        }()
        pillButton(label: "直到…", selected: isUntilActive) {
          showUntilPicker.toggle()
        }
        .accessibilityIdentifier("devpilot.menu.keepAwake.until")
      }

      if showUntilPicker {
        HStack(spacing: 8) {
          DatePicker("结束时间", selection: $customTime, displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.compact)
          Spacer()
          Button("启用") {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: customTime)
            if let hour = comps.hour, let minute = comps.minute,
              let next = KeepAwakeSchedule.nextOccurrence(hour: hour, minute: minute, after: Date())
            {
              controller.activate(.until(next))
              showUntilPicker = false
            }
          }
          .buttonStyle(DevPilotButtonStyle(prominent: true))
          .controlSize(.small)
        }
        .padding(.top, 2)
      }

      if showOptions {
        VStack(alignment: .leading, spacing: 5) {
          Toggle(
            "允许显示器休眠（仅保持系统运行）",
            isOn: Binding(
              get: { store.preferences.allowDisplaySleep },
              set: { val in _ = controller.updatePreferences { $0.allowDisplaySleep = val } })
          )
          .font(.system(size: 11))
          Toggle(
            "低电量自动停止（≤\(store.preferences.batteryPolicy.thresholdPercent)%）",
            isOn: Binding(
              get: { store.preferences.batteryPolicy.stopOnLowBattery },
              set: { val in
                _ = controller.updatePreferences { $0.batteryPolicy.stopOnLowBattery = val }
              })
          )
          .font(.system(size: 11))
          Text("公开 IOKit 电源断言（+0 TCC、零轮询、不含合盖防休眠）。")
            .font(.system(size: 10))
            .foregroundStyle(palette.muted)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
      }

      if controller.powerMonitoringDegraded {
        Label("低电量自动停止暂不可用（电源通知注册失败）。", systemImage: "exclamationmark.triangle")
          .font(.system(size: 10))
          .foregroundStyle(palette.warning)
      }
    }
    .accessibilityIdentifier("devpilot.menu.keepAwake")
  }

  private func pillButton(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(label)
        .font(.system(size: 11, weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? .white : palette.text)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 24)
        .background(
          selected ? palette.primary : palette.raised.opacity(0.85),
          in: RoundedRectangle(cornerRadius: 6)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(
              selected ? palette.accent : palette.separator,
              lineWidth: 1
            )
        }
        .contentShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
  }
}

struct KeepAwakeSettingsView: View {
  @ObservedObject var controller: KeepAwakeController
  @ObservedObject var store: KeepAwakePreferencesStore
  @Environment(\.devPilotPalette) private var palette
  @State private var showingResetConfirmation = false

  init(controller: KeepAwakeController) {
    self.controller = controller
    self.store = controller.store
  }

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsTitle(
        title: "防休眠",
        subtitle: "使用公开 IOKit 电源断言在长任务期间防止 Mac 休眠。+0 TCC、零轮询、不含合盖防休眠与鼠标微动。",
        symbol: "cup.and.saucer"
      )

      if store.requiresRecovery {
        recoveryCard
      }

      statusCard
      optionsCard

      if let message = controller.statusMessage, !message.isEmpty {
        Label(message, systemImage: "info.circle")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .alert("重置防休眠配置？", isPresented: $showingResetConfirmation) {
      Button("取消", role: .cancel) {}
      Button("备份并恢复默认", role: .destructive) {
        controller.resetCorruptStorage()
      }
    } message: {
      Text("重置前会将原始配置完整备份至本机。若备份校验失败，将阻止重置并保留原数据。")
    }
    .accessibilityIdentifier("devpilot.settings.keepAwake")
  }

  private var recoveryCard: some View {
    DevPilotSettingsSection(title: "配置需要恢复") {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 10) {
          Label(
            store.recoveryReason ?? "检测到异常防休眠配置，已保留原始字节。",
            systemImage: "exclamationmark.triangle.fill"
          )
          .font(DevPilotTypography.body)
          .foregroundStyle(palette.warning)
          Button("备份并恢复默认…") { showingResetConfirmation = true }
            .buttonStyle(DevPilotButtonStyle())
        }
      }
    }
  }

  private var statusCard: some View {
    DevPilotSettingsSection(title: "当前状态与快速启动") {
      DevPilotSettingsCardBox(
        horizontalPadding: DevPilotMetrics.cardFreeformPadding,
        verticalPadding: DevPilotMetrics.cardFreeformPadding
      ) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            DevPilotStatusBadge(
              text: controller.isActive
                ? "运行中 · \(controller.activePreset?.shortLabel ?? "开启")"
                : "未激活",
              systemImage: controller.isActive ? "cup.and.saucer.fill" : "moon.zzz",
              color: controller.isActive ? palette.accent : palette.muted
            )
            Text(
              controller.isActive
                ? "防休眠运行中"
                : "零断言、零定时器、零电源监听"
            )
            .font(DevPilotTypography.rowTitle)
            .foregroundStyle(controller.isActive ? palette.text : palette.sub)
            Spacer(minLength: DevPilotMetrics.controlTrailingGap)
            if controller.isActive {
              Button("立即停止") { controller.stop(reason: .userStopped) }
                .buttonStyle(DevPilotButtonStyle())
            }
          }
          if let summary = controller.remainingSummary() {
            Text(summary)
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
          }
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(KeepAwakePreset.builtInPills) { preset in
              let selected = controller.isActive && controller.activePreset == preset
              Button {
                controller.togglePreset(preset)
              } label: {
                Text(preset.shortLabel)
                  .font(DevPilotTypography.body.weight(selected ? .semibold : .medium))
                  .foregroundStyle(selected ? .white : palette.text)
                  .frame(maxWidth: .infinity, minHeight: 33)
                  .background(
                    selected
                      ? palette.primary
                      : palette.primary.opacity(palette.isLight ? 0.10 : 0.18),
                    in: RoundedRectangle(cornerRadius: 8)
                  )
                  .overlay {
                    RoundedRectangle(cornerRadius: 8)
                      .strokeBorder(
                        selected
                          ? palette.accent
                          : palette.primary.opacity(palette.isLight ? 0.28 : 0.40),
                        lineWidth: 1
                      )
                  }
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
  }

  private var optionsCard: some View {
    DevPilotSettingsSection(title: "选项与安全边界") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          DevPilotSettingsRow(
            title: "允许显示器休眠",
            subtitle: "关闭时同时阻止系统与显示器休眠；开启后仅保持系统运行。",
            symbol: "display"
          ) {
            Toggle(
              "允许显示器休眠",
              isOn: Binding(
                get: { store.preferences.allowDisplaySleep },
                set: { val in _ = controller.updatePreferences { $0.allowDisplaySleep = val } })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "低电量自动停止",
            subtitle: "仅在激活且电池供电时监听电量变化，无电池桌面 Mac 自动跳过。",
            symbol: "battery.25"
          ) {
            Toggle(
              "低电量自动停止",
              isOn: Binding(
                get: { store.preferences.batteryPolicy.stopOnLowBattery },
                set: { val in
                  _ = controller.updatePreferences { $0.batteryPolicy.stopOnLowBattery = val }
                })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "低电量阈值",
            subtitle: "当电池供电且电量低于或等于此百分比时自动释放断言。",
            symbol: "slider.horizontal.3"
          ) {
            Picker(
              "低电量阈值",
              selection: Binding(
                get: { store.preferences.batteryPolicy.thresholdPercent },
                set: { val in
                  _ = controller.updatePreferences { $0.batteryPolicy.thresholdPercent = val }
                })
            ) {
              ForEach(KeepAwakeBatteryPolicy.supportedThresholds, id: \.self) { pct in
                Text("\(pct)%").tag(pct)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 180)
            .disabled(store.requiresRecovery || !store.preferences.batteryPolicy.stopOnLowBattery)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "状态栏激活徽章",
            subtitle: "激活时在菜单栏图标显示静态徽章（不跑每秒计时器）。",
            symbol: "menubar.rectangle"
          ) {
            Toggle(
              "状态栏激活徽章",
              isOn: Binding(
                get: { store.preferences.showMenuBarBadge },
                set: { val in _ = controller.updatePreferences { $0.showMenuBarBadge = val } })
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
            .disabled(store.requiresRecovery)
          }
          DevPilotSettingsDivider()
          HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
            Image(systemName: "checkmark.shield")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.success)
              .frame(width: 20)
              .accessibilityHidden(true)
            Text("不包含 sudoers / pmset disablesleep 合盖防休眠与鼠标微动，不持久化激活状态，退出 DevPilot 后同步释放。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
            Spacer(minLength: 0)
          }
          .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          .frame(minHeight: DevPilotMetrics.rowMinHeight)
        }
      }
    }
  }
}
