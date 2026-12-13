import AppKit
import DevPilotPetCore
import DevPilotPetUI
import SwiftUI

/// Native macOS Settings pane for the standalone desktop pet.
///
/// The pane is a pure projection of `PetStageCoordinator`: every control writes a
/// `PetPreferences` value back through the coordinator, so the on-screen pet, the panel
/// and the persisted preference never drift apart.
struct PetSettingsView: View {
  @ObservedObject var stage: PetStageCoordinator
  @State private var previewPhase: PetPhase = .idle
  @State private var importErrorMessage: String?
  @State private var didCopyRadarCommand = false

  /// Preview states offered inside Settings so every animation can be checked without
  /// waiting for a real signal.
  private static let previewPhases: [(String, PetPhase)] = [
    ("待机", .idle),
    ("工作中", .working),
    ("待确认", .needsApproval),
    ("拦截密钥", .secretBlocked),
    ("异常", .errorUnhealthy),
    ("休息预警", .breakWarning),
    ("睡眠", .sleeping),
  ]

  private var preferences: PetPreferences { stage.preferences }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        headerCard
        packCard
        preferencesCard
        radarCard
        recoveryCard
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 2)
    }
    .accessibilityIdentifier("devpilot.settings.pet")
  }

  // MARK: - Header

  private var headerCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Label("桌面宠物", systemImage: "pawprint.fill")
          .font(.system(size: 12, weight: .semibold))
        Spacer()
        phaseBadge
      }
      Toggle("启用桌面宠物", isOn: preferenceBinding(\.enabled))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.enabled")
      Text("关闭时不保留任何窗口、定时器或文件监控。")
        .font(.caption).foregroundStyle(.secondary)
      HStack(alignment: .top, spacing: 16) {
        livePreview
        VStack(alignment: .leading, spacing: 8) {
          Text("状态预览").font(.system(size: 11, weight: .semibold))
          Text("点击下方按钮即可预览每一种动画与气泡策略。")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
            ForEach(Self.previewPhases, id: \.1) { title, phase in
              Button(title) { previewPhase = phase }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .background(
                  previewPhase == phase ? Color.accentColor.opacity(0.18) : Color.clear,
                  in: RoundedRectangle(cornerRadius: 6)
                )
                .accessibilityIdentifier("devpilot.settings.pet.preview.\(phase.rawValue)")
            }
          }
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

  @ViewBuilder
  private var livePreview: some View {
    if let pack = stage.activePack {
      PetPackPreviewView(pack: pack, phase: previewPhase, animated: true)
        .frame(width: 104, height: 104)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("devpilot.settings.pet.preview")
    } else {
      Text("未找到可用皮肤包")
        .font(.caption).foregroundStyle(.secondary)
        .frame(width: 104, height: 104)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }
  }

  private var phaseBadge: some View {
    let phase = stage.state.phase
    return Text(phaseTitle(phase))
      .font(.system(size: 10, weight: .semibold, design: .monospaced))
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .background(phaseTint(phase).opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
      .foregroundStyle(phaseTint(phase))
      .accessibilityIdentifier("devpilot.settings.pet.phase")
  }

  private func phaseTitle(_ phase: PetPhase) -> String {
    switch phase {
    case .disabled: "已关闭"
    case .sleeping: "睡眠"
    case .idle: "待机"
    case .celebrating: "完成"
    case .working: "工作中"
    case .resting: "休息中"
    case .breakWarning: "休息预警"
    case .secretBlocked: "已拦截密钥"
    case .errorUnhealthy: "服务异常"
    case .needsApproval: "待确认"
    }
  }

  private func phaseTint(_ phase: PetPhase) -> Color {
    switch phase {
    case .needsApproval: .orange
    case .errorUnhealthy: .red
    case .secretBlocked: .green
    case .breakWarning: .orange
    case .working: .blue
    case .celebrating: .green
    default: .secondary
    }
  }

  // MARK: - Packs

  private var packCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("角色与装扮", systemImage: "square.grid.2x2")
          .font(.system(size: 12, weight: .semibold))
        Spacer()
        Button("导入 .petpack…") { importPack() }
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.settings.pet.import")
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
        ForEach(stage.availablePacks) { pack in
          packTile(pack)
        }
      }
      if let importErrorMessage {
        Label(importErrorMessage, systemImage: "exclamationmark.triangle")
          .font(.caption).foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.settings.pet.importError")
      }
      Text("导入的 .petpack 只允许像素 PNG；桌宠不会用外部素材改写气泡文案或行为。")
        .font(.caption).foregroundStyle(.secondary)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

  private func packTile(_ pack: PetPack) -> some View {
    let isActive = preferences.selectedPackID == pack.id
    return VStack(spacing: 6) {
      PetPackPreviewView(pack: pack, phase: .idle, animated: false)
        .frame(width: 72, height: 72)
      Text(pack.displayName)
        .font(.system(size: 11)).lineLimit(1)
      HStack(spacing: 6) {
        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isActive ? Color.green : Color.secondary)
          .accessibilityHidden(true)
        Button(isActive ? "使用中" : "使用") { select(pack) }
          .controlSize(.small)
          .disabled(isActive)
          .accessibilityIdentifier("devpilot.settings.pet.pack.\(pack.id)")
        if !pack.isBuiltIn {
          Button("移除") { stage.removeImportedPack(id: pack.id) }
            .controlSize(.small)
            .accessibilityIdentifier("devpilot.settings.pet.pack.remove.\(pack.id)")
        }
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      if isActive {
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
      }
    }
  }

  private func select(_ pack: PetPack) {
    var next = stage.preferences
    next.selectedPackID = pack.id
    stage.setPreferences(next)
  }

  private func importPack() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "导入"
    panel.message = "请选择一个 .petpack 目录"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    if stage.importPack(from: url) {
      importErrorMessage = nil
    } else {
      importErrorMessage = stage.lastImportError ?? "导入皮肤包失败。"
    }
  }

  // MARK: - Preferences

  private var preferencesCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("显示与交互偏好", systemImage: "slider.horizontal.3")
        .font(.system(size: 12, weight: .semibold))
      Picker("缩放比例", selection: preferenceBinding(\.scale)) {
        Text("2×").tag(2)
        Text("3×").tag(3)
        Text("4×").tag(4)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("devpilot.settings.pet.scale")
      Picker("默认边角", selection: preferenceBinding(\.anchorCorner)) {
        Text("右下").tag(PetAnchorCorner.bottomRight)
        Text("左下").tag(PetAnchorCorner.bottomLeft)
        Text("右上").tag(PetAnchorCorner.topRight)
        Text("左上").tag(PetAnchorCorner.topLeft)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("devpilot.settings.pet.corner")
      Toggle("边缘微露 Mini 模式", isOn: preferenceBinding(\.miniEdgePeek))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.miniEdgePeek")
      Toggle("拖到屏幕边缘自动隐藏", isOn: preferenceBinding(\.autoHideAtEdge))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.autoHideAtEdge")
      Toggle("待机点击穿透（开启后待机态不可拖拽）", isOn: preferenceBinding(\.clickThroughWhenIdle))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.clickThrough")
      Toggle("全屏自动隐藏", isOn: preferenceBinding(\.hideInFullscreen))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.hideInFullscreen")
      Toggle("静音（仅角标）", isOn: preferenceBinding(\.muted))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.muted")
      Toggle("减少动画（0 fps）", isOn: preferenceBinding(\.reducedMotion))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.reducedMotion")
      Text("桌宠只导航到既有面板，不会代替你停止服务、结束进程或确认操作。")
        .font(.caption).foregroundStyle(.secondary)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

  // MARK: - Radar bridge

  private var radarCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("外部 Agent 只读雷达桥", systemImage: "antenna.radiowaves.left.and.right")
        .font(.system(size: 12, weight: .semibold))
      Toggle("启用只读雷达桥", isOn: preferenceBinding(\.radarBridgeEnabled))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.radarBridge")
      Text("~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json")
        .font(.system(size: 10, design: .monospaced))
        .textSelection(.enabled)
        .accessibilityIdentifier("devpilot.settings.pet.radarPath")
      Text("外部 Agent 只能写入这一个只读状态文件。桌宠不会修改任何 Agent 的配置文件。")
        .font(.caption).foregroundStyle(.secondary)
      HStack {
        Button("复制测试命令") { copyRadarCommand() }
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.settings.pet.copyRadarCommand")
        if didCopyRadarCommand {
          Text("已复制到剪贴板。")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
  }

  /// Copies a synthetic emitter command. The payload carries no prompt, no path and no
  /// credential, and the pasteboard entry is marked transient so it disappears on its own.
  private func copyRadarCommand() {
    let command = #"python3 "<MacDevPilot>/apps/mac-devpilot/scripts/devpilot-pet-emit.py" --agent codex --task demo --state working"#
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(command, forType: .string)
    let transientType = NSPasteboard.PasteboardType("org.nspasteboard.transient.devpilot.pet.command")
    pasteboard.setString(
      transientType.rawValue,
      forType: NSPasteboard.PasteboardType("org.nspasteboard.transienttype"))
    didCopyRadarCommand = true
  }

  // MARK: - Recovery

  @ViewBuilder
  private var recoveryCard: some View {
    let status = stage.preferencesStorageStatus
    if status == .corrupt || status == .unsupportedVersion {
      VStack(alignment: .leading, spacing: 10) {
        Label("桌宠偏好无法读取", systemImage: "exclamationmark.triangle")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.orange)
        Text(
          status == .corrupt
            ? "桌宠偏好已损坏，原始字节已保留且未被覆盖。桌宠保持关闭，直到你明确重置。"
            : "桌宠偏好来自更高版本的格式，已按只读方式保留。桌宠保持关闭，直到你明确重置。"
        )
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        Button("重置桌宠偏好") {
          stage.resetPreferences()
          importErrorMessage = nil
        }
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.settings.pet.resetPreferences")
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
  }

  // MARK: - Binding helper

  private func preferenceBinding<Value>(_ keyPath: WritableKeyPath<PetPreferences, Value>)
    -> Binding<Value>
  {
    Binding(
      get: { stage.preferences[keyPath: keyPath] },
      set: { newValue in
        var next = stage.preferences
        next[keyPath: keyPath] = newValue
        stage.setPreferences(next)
      }
    )
  }
}

/// Compact single-row desktop-pet bar for the menu bar popover.
struct PetMenuQuickBarView: View {
  @ObservedObject var stage: PetStageCoordinator
  let onOpenPetSettings: @MainActor () -> Void

  private var preferences: PetPreferences { stage.preferences }

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "pawprint.fill")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(statusText)
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Spacer(minLength: 4)
      Button {
        toggleEnabled()
      } label: {
        Image(systemName: preferences.enabled ? "pause.circle" : "play.circle")
          .font(.system(size: 12))
      }
      .buttonStyle(.borderless)
      .help(preferences.enabled ? "关闭桌宠" : "启用桌宠")
      .accessibilityLabel(preferences.enabled ? "关闭桌宠" : "启用桌宠")
      .accessibilityIdentifier("devpilot.pet.toggleEnabled")
      Button {
        toggleMute()
      } label: {
        Image(systemName: preferences.muted ? "bell.slash" : "bell")
          .font(.system(size: 12))
      }
      .buttonStyle(.borderless)
      .help(preferences.muted ? "取消静音" : "静音（仅保留角标）")
      .accessibilityLabel(preferences.muted ? "取消静音" : "静音")
      .accessibilityIdentifier("devpilot.pet.toggleMute")
      Button {
        toggleMiniEdgePeek()
      } label: {
        Image(systemName: preferences.miniEdgePeek ? "arrow.left.to.line" : "arrow.left.and.right")
          .font(.system(size: 12))
      }
      .buttonStyle(.borderless)
      .help(preferences.miniEdgePeek ? "退出边缘微露模式" : "边缘微露 Mini 模式")
      .accessibilityLabel(preferences.miniEdgePeek ? "退出边缘微露模式" : "边缘微露 Mini 模式")
      .accessibilityIdentifier("devpilot.pet.toggleMiniEdgePeek")
      Button("设置") { onOpenPetSettings() }
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.pet.openSettings")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.pet.quickBar")
  }

  private var statusText: String {
    guard preferences.enabled else { return "桌宠已关闭" }
    switch stage.state.phase {
    case .disabled: return "桌宠已关闭"
    case .sleeping: return "桌宠休眠中"
    case .idle: return "桌宠待机"
    case .celebrating: return "后台任务完成"
    case .working: return "本机服务工作中"
    case .resting: return "休息中"
    case .breakWarning: return "即将休息"
    case .secretBlocked: return "已拦截疑似凭据"
    case .errorUnhealthy: return "有服务异常"
    case .needsApproval: return "有操作待确认"
    }
  }

  private func toggleEnabled() {
    var next = stage.preferences
    next.enabled.toggle()
    stage.setPreferences(next)
  }

  private func toggleMute() {
    var next = stage.preferences
    next.muted.toggle()
    stage.setPreferences(next)
  }

  private func toggleMiniEdgePeek() {
    var next = stage.preferences
    next.miniEdgePeek.toggle()
    stage.setPreferences(next)
  }
}
