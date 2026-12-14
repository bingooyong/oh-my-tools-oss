import AppKit
import Carbon.HIToolbox
import DevPilotCore
import SwiftUI

struct ClipboardSettingsView: View {
  @ObservedObject var model: ClipboardController
  @State private var confirmation: Confirmation?
  @State private var exclusionDraft = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if model.preferencesNeedReset {
        statusSection
        Button("重置剪贴板设置…") { confirmation = .resetPreferences }
          .accessibilityIdentifier("devpilot.clipboard.resetPreferences")
      } else {
        captureSection
        storageSection
        shortcutSection
        exclusionSection
        cleanupSection
      }
      if let status = model.operationStatus {
        Label(
          status.message,
          systemImage: status.isError ? "exclamationmark.circle" : "checkmark.circle"
        )
        .font(.caption)
        .foregroundStyle(status.isError ? Color.orange : Color.secondary)
        .accessibilityIdentifier("devpilot.clipboard.settings.status")
      }
    }
    .accessibilityIdentifier("devpilot.clipboard.settings")
    .alert(item: $confirmation) { request in
      Alert(
        title: Text(request.title),
        message: Text(request.message),
        primaryButton: request.isDestructive
          ? .destructive(Text(request.buttonTitle)) { perform(request) }
          : .default(Text(request.buttonTitle)) { perform(request) },
        secondaryButton: .cancel(Text("取消")))
    }
  }

  private var captureSection: some View {
    GroupBox("历史采集") {
      VStack(alignment: .leading, spacing: 8) {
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
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.clipboard.captureEnabled")
        Toggle(
          "记录复制的图片（PNG，单张上限 10 MB）",
          isOn: Binding(
            get: { model.settings.captureImages },
            set: { model.setCaptureImagesEnabled($0) })
        )
        .toggleStyle(.switch)
        .padding(.leading, 16)
        .accessibilityIdentifier("devpilot.clipboard.captureImages")
        statusSection
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var statusSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(model.captureStatusMessage).font(.caption).foregroundStyle(.secondary)
        .accessibilityIdentifier("devpilot.clipboard.settings.captureStatus")
      switch model.captureStatus {
      case .monitoring:
        Button("暂停采集 15 分钟", action: model.pauseFor15Minutes)
          .accessibilityIdentifier("devpilot.clipboard.pause")
      case .paused:
        Button("恢复采集", action: model.retryCapture)
          .accessibilityIdentifier("devpilot.clipboard.resume")
      case .permissionDenied, .readUnavailable:
        HStack {
          Button("打开系统设置", action: model.openPermissionSettings)
            .accessibilityIdentifier("devpilot.clipboard.permissions")
          Button("重试", action: model.retryCapture)
            .accessibilityIdentifier("devpilot.clipboard.retryCapture")
        }
      case .disabled, .sessionUnavailable, .storageUnavailable, .settingsUnavailable:
        EmptyView()
      }
    }
  }

  private var storageSection: some View {
    GroupBox("保存方式") {
      VStack(alignment: .leading, spacing: 8) {
        Toggle(
          "退出后保留",
          isOn: Binding(
            get: { model.settings.storageMode == .disk },
            set: { confirmation = $0 ? .enableDisk : .returnToSession })
        )
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.clipboard.diskEnabled")
        Text(
          model.storageFault
            ? "本机存储不可用。修复后才能继续保存。"
            : model.settings.storageMode == .disk
              ? "新历史保存在当前账户的本机磁盘。"
              : "历史只在本次运行中保留，退出时固定项也会消失。"
        )
        .font(.caption).foregroundStyle(.secondary)
        Picker(
          "普通历史保留时间",
          selection: Binding(
            get: { model.settings.retention },
            set: { retention in Task { await model.setRetention(retention) } })
        ) {
          Text("24 小时").tag(ClipboardRetention.day)
          Text("7 天").tag(ClipboardRetention.week)
          Text("30 天").tag(ClipboardRetention.month)
        }
        .fixedSize()
        .accessibilityIdentifier("devpilot.clipboard.retention")
        Text("固定项不按时间清理。")
          .font(.caption).foregroundStyle(.secondary)
        if model.storageFault, model.settings.storageMode == .disk {
          HStack {
            Button("重试本机存储") { Task { await model.setStorageMode(.disk) } }
              .accessibilityIdentifier("devpilot.clipboard.retryStorage")
            Button("重置本机历史…") { confirmation = .resetDisk }
              .accessibilityIdentifier("devpilot.clipboard.resetStorage")
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .disabled(model.isHistoryBusy)
    }
  }

  private var shortcutSection: some View {
    GroupBox("剪贴板历史快捷键") {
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
        Text("直接打开剪贴板历史。按 ↑ ↓ 选择，按回车复制并返回原应用，再按 ⌘V 粘贴。")
          .font(.caption).foregroundStyle(.secondary)
        Text(model.hotKeyStatus.message).font(.caption).foregroundStyle(.secondary)
          .accessibilityIdentifier("devpilot.clipboard.shortcutStatus")
        if model.hotKeyStatus == .conflict || model.hotKeyStatus == .unavailable,
          let active = model.activeShortcut
        {
          Text("原快捷键 \(active.displayName) 仍可使用。").font(.caption)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var exclusionSection: some View {
    GroupBox("排除应用") {
      VStack(alignment: .leading, spacing: 8) {
        Text("根据复制时可见的前台应用排除记录。后台写入的来源可能无法识别。")
          .font(.caption).foregroundStyle(.secondary)
        DisclosureGroup("默认排除的密码管理器") {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(ClipboardCapturePolicy.defaultExcludedBundleIDs.sorted(), id: \.self) { id in
              Text(verbatim: id).font(.system(.caption, design: .monospaced))
            }
          }
        }
        ForEach(model.settings.userExcludedBundleIDs.sorted(), id: \.self) { id in
          HStack {
            Text(verbatim: id).font(.system(.body, design: .monospaced))
            Spacer()
            Button("移除") {
              model.updateExclusions(model.settings.userExcludedBundleIDs.subtracting([id]))
            }
            .accessibilityLabel("移除 \(id)")
          }
        }
        HStack {
          TextField("应用标识符，例如 com.example.app", text: $exclusionDraft)
            .accessibilityIdentifier("devpilot.clipboard.exclusionInput")
            .onSubmit(addExclusion)
          Button("添加", action: addExclusion)
            .disabled(newExclusion == nil)
            .accessibilityIdentifier("devpilot.clipboard.addExclusion")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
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

  private var cleanupSection: some View {
    GroupBox("清理历史") {
      HStack {
        Button("清空普通历史…") { confirmation = .clearRegular }
          .accessibilityIdentifier("devpilot.clipboard.clearRegular")
        Button("清空全部历史…") { confirmation = .clearAll }
          .accessibilityIdentifier("devpilot.clipboard.clearAll")
        Spacer()
      }
      .disabled(model.isHistoryBusy)
    }
  }

  private func perform(_ request: Confirmation) {
    switch request {
    case .enableCapture: model.setCaptureEnabled(true)
    case .enableDisk: Task { await model.setStorageMode(.disk) }
    case .returnToSession: Task { await model.setStorageMode(.session) }
    case .clearRegular: Task { await model.clear(keepingPinned: true) }
    case .clearAll: Task { await model.clear(keepingPinned: false) }
    case .resetPreferences: model.resetPreferences()
    case .resetDisk: Task { await model.resetDisk() }
    }
  }

  private enum Confirmation: String, Identifiable {
    case enableCapture, enableDisk, returnToSession, clearRegular, clearAll, resetPreferences,
      resetDisk

    var id: Self { self }

    var title: String {
      switch self {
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
      case .enableCapture:
        "DevPilot 会在后台读取开启后复制的文本与图片。系统可能询问是否允许。来源识别和敏感内容排除有局限。历史按当前保存方式和保留期限处理，可随时暂停或关闭。"
      case .enableDisk:
        "之后复制的文本与图片会保存在当前账户可读的本机磁盘。现有会话条目需要在历史面板中手动保存。"
      case .returnToSession:
        "会清除磁盘上的历史和固定项。只存于本次会话的条目仍可使用，直到退出 DevPilot。"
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
      case .enableCapture, .enableDisk: "开启"
      case .returnToSession: "清除并切换"
      case .clearRegular, .clearAll: "清空"
      case .resetPreferences, .resetDisk: "重置"
      }
    }

    var isDestructive: Bool {
      switch self {
      case .enableCapture, .enableDisk: false
      default: true
      }
    }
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
