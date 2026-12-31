import AppKit
import Carbon.HIToolbox
import DevPilotCore
import SwiftUI

/// Loop-style press-to-toggle quick-layout picker panel + live translucent preview overlay.
///
/// Both panels are `.nonactivatingPanel` borderless floating panels. The preview overlay sets
/// `ignoresMouseEvents = true` and respects `accessibilityDisplayShouldReduceMotion`.
@MainActor
final class WindowLayoutPickerController: NSObject, NSWindowDelegate {
  @MainActor
  final class PickerState: ObservableObject {
    @Published var actions: [WindowLayoutAction] = WindowLayoutAction.pickerDefaultActions
    @Published var selectedIndex: Int = 0
    @Published var targetAppName: String?
    @Published var unavailableMessage: String?
    @Published var needsAccessibilityPrompt: Bool = false
    @Published var previewEnabled: Bool = true
    @Published var reduceMotion: Bool = false

    var selectedAction: WindowLayoutAction? {
      guard unavailableMessage == nil, actions.indices.contains(selectedIndex) else { return nil }
      return actions[selectedIndex]
    }
  }

  let state = PickerState()
  var onSelectPreview: (@MainActor (WindowLayoutAction?) -> WindowLayoutRect?)?
  var onCommitAction: (@MainActor (WindowLayoutAction) -> Void)?
  var onCancel: (@MainActor () -> Void)?
  var onOpenSettings: (@MainActor () -> Void)?
  var onOpenAccessibilitySettings: (@MainActor () -> Void)?

  private var pickerPanel: WindowLayoutPickerPanelWindow?
  private var previewPanel: WindowLayoutPreviewOverlayPanel?
  private(set) var lastPreviewRect: WindowLayoutRect?

  var isVisible: Bool { pickerPanel?.isVisible == true }
  var previewIgnoresMouseEvents: Bool { previewPanel?.ignoresMouseEvents ?? true }
  var previewIsVisible: Bool { previewPanel?.isVisible == true }

  func show(
    targetAppName: String?,
    unavailableMessage: String?,
    needsAccessibilityPrompt: Bool,
    previewEnabled: Bool,
    reduceMotion: Bool,
    anchorScreenFrame: WindowLayoutRect?
  ) {
    state.targetAppName = targetAppName
    state.unavailableMessage = unavailableMessage
    state.needsAccessibilityPrompt = needsAccessibilityPrompt
    state.previewEnabled = previewEnabled
    state.reduceMotion = reduceMotion
    state.actions = WindowLayoutAction.pickerDefaultActions
    state.selectedIndex = 0

    let panel = ensurePickerPanel()
    positionPicker(panel, in: anchorScreenFrame)
    panel.orderFrontRegardless()
    panel.makeKey()
    updatePreview(for: state.selectedAction)
  }

  func hide(notifyCancel: Bool) {
    hidePreview()
    guard let panel = pickerPanel, panel.isVisible else { return }
    panel.delegate = nil
    panel.orderOut(nil)
    panel.delegate = self
    if notifyCancel { onCancel?() }
  }

  func shutdown() {
    hidePreview()
    previewPanel?.close()
    previewPanel = nil
    pickerPanel?.delegate = nil
    pickerPanel?.orderOut(nil)
    pickerPanel?.close()
    pickerPanel = nil
    lastPreviewRect = nil
  }

  func moveSelection(delta: Int) {
    guard !state.actions.isEmpty, state.unavailableMessage == nil else { return }
    let count = state.actions.count
    state.selectedIndex = (state.selectedIndex + delta + count) % count
    updatePreview(for: state.selectedAction)
  }

  func selectIndex(_ index: Int) {
    guard state.unavailableMessage == nil, state.actions.indices.contains(index) else { return }
    state.selectedIndex = index
    updatePreview(for: state.selectedAction)
  }

  func commitSelection() {
    guard let action = state.selectedAction else {
      hide(notifyCancel: true)
      return
    }
    hide(notifyCancel: false)
    onCommitAction?(action)
  }

  func updatePreview(for action: WindowLayoutAction?) {
    guard state.previewEnabled, let action, state.unavailableMessage == nil,
      let rect = onSelectPreview?(action), rect.isValidPositiveSize
    else {
      hidePreview()
      return
    }
    lastPreviewRect = rect
    let overlay = ensurePreviewPanel()
    let targetFrame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    if let pickerPanel {
      overlay.level = NSWindow.Level(rawValue: pickerPanel.level.rawValue - 1)
    }
    if state.reduceMotion || !overlay.isVisible {
      overlay.setFrame(targetFrame, display: true)
      overlay.alphaValue = 1.0
      overlay.orderFrontRegardless()
    } else {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.10
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        overlay.animator().setFrame(targetFrame, display: true)
      }
      if !overlay.isVisible { overlay.orderFrontRegardless() }
    }
  }

  func hidePreview() {
    lastPreviewRect = nil
    previewPanel?.orderOut(nil)
  }

  func windowDidResignKey(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, panel === pickerPanel else { return }
    hide(notifyCancel: true)
  }

  private func ensurePickerPanel() -> WindowLayoutPickerPanelWindow {
    if let pickerPanel { return pickerPanel }
    let panel = WindowLayoutPickerPanelWindow(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.identifier = NSUserInterfaceItemIdentifier("devpilot.windowLayout.picker")
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.delegate = self
    panel.onKeyDown = { [weak self] event in self?.handleKey(event) ?? false }

    let view = WindowLayoutPickerView(
      state: state,
      onHover: { [weak self] idx in
        if let idx { self?.selectIndex(idx) }
      },
      onCommit: { [weak self] idx in
        self?.selectIndex(idx)
        self?.commitSelection()
      },
      onCancel: { [weak self] in self?.hide(notifyCancel: true) },
      onOpenSettings: { [weak self] in
        self?.hide(notifyCancel: true)
        self?.onOpenSettings?()
      },
      onOpenAccessibility: { [weak self] in
        self?.hide(notifyCancel: true)
        self?.onOpenAccessibilitySettings?()
      }
    )
    .devPilotAppearance()

    let hosting = NSHostingView(rootView: view)
    hosting.safeAreaRegions = []
    panel.contentView = hosting
    pickerPanel = panel
    return panel
  }

  private func ensurePreviewPanel() -> WindowLayoutPreviewOverlayPanel {
    if let previewPanel { return previewPanel }
    let overlay = WindowLayoutPreviewOverlayPanel(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    overlay.identifier = NSUserInterfaceItemIdentifier("devpilot.windowLayout.preview")
    overlay.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
    overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    overlay.isReleasedWhenClosed = false
    overlay.hidesOnDeactivate = false
    overlay.backgroundColor = .clear
    overlay.isOpaque = false
    overlay.hasShadow = false
    overlay.ignoresMouseEvents = true

    let hosting = NSHostingView(rootView: WindowLayoutPreviewOverlayView().devPilotAppearance())
    hosting.safeAreaRegions = []
    overlay.contentView = hosting
    previewPanel = overlay
    return overlay
  }

  private func positionPicker(_ panel: NSPanel, in anchorFrame: WindowLayoutRect?) {
    let targetRect: NSRect
    if let anchorFrame, anchorFrame.isValidPositiveSize {
      targetRect = NSRect(
        x: anchorFrame.x, y: anchorFrame.y, width: anchorFrame.width, height: anchorFrame.height)
    } else if let screen = NSScreen.main ?? NSScreen.screens.first {
      targetRect = screen.visibleFrame
    } else {
      panel.center()
      return
    }
    let size = NSSize(width: min(520, targetRect.width - 24), height: min(356, targetRect.height - 24))
    panel.setContentSize(size)
    let origin = NSPoint(
      x: (targetRect.midX - size.width / 2).rounded(),
      y: (targetRect.midY - size.height / 2).rounded()
    )
    panel.setFrameOrigin(origin)
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    let columns = 6
    switch Int(event.keyCode) {
    case kVK_Escape:
      hide(notifyCancel: true)
      return true
    case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
      commitSelection()
      return true
    case kVK_LeftArrow:
      moveSelection(delta: -1)
      return true
    case kVK_RightArrow:
      moveSelection(delta: 1)
      return true
    case kVK_UpArrow:
      moveSelection(delta: -columns)
      return true
    case kVK_DownArrow:
      moveSelection(delta: columns)
      return true
    case kVK_Tab:
      let backward = event.modifierFlags.contains(.shift)
      moveSelection(delta: backward ? -1 : 1)
      return true
    default:
      return false
    }
  }
}

final class WindowLayoutPickerPanelWindow: NSPanel {
  var onKeyDown: ((NSEvent) -> Bool)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func keyDown(with event: NSEvent) {
    if onKeyDown?(event) == true { return }
    super.keyDown(with: event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.type == .keyDown, onKeyDown?(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }
}

final class WindowLayoutPreviewOverlayPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

private struct WindowLayoutPreviewOverlayView: View {
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    RoundedRectangle(cornerRadius: 14)
      .fill(palette.accent.opacity(0.18))
      .overlay {
        RoundedRectangle(cornerRadius: 14)
          .strokeBorder(palette.accent.opacity(0.85), lineWidth: 2.5)
      }
      .padding(2)
      .accessibilityHidden(true)
  }
}

private struct WindowLayoutPickerView: View {
  @ObservedObject var state: WindowLayoutPickerController.PickerState
  let onHover: (Int?) -> Void
  let onCommit: (Int) -> Void
  let onCancel: () -> Void
  let onOpenSettings: () -> Void
  let onOpenAccessibility: () -> Void
  @Environment(\.devPilotPalette) private var palette

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)

  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Label("窗口快速布局", systemImage: "macwindow.on.rectangle")
          .font(.system(size: 14, weight: .semibold))
        if let appName = state.targetAppName, !appName.isEmpty {
          Text("· \(appName)")
            .font(.system(size: 13))
            .foregroundStyle(palette.sub)
            .lineLimit(1)
        }
        Spacer()
        Button("Esc 取消", action: onCancel)
          .buttonStyle(.borderless)
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.muted)
      }

      if let message = state.unavailableMessage {
        VStack(spacing: 12) {
          Image(systemName: state.needsAccessibilityPrompt ? "lock.shield" : "macwindow.badge.plus")
            .font(.system(size: 28))
            .foregroundStyle(palette.warning)
          Text(message)
            .font(.system(size: 13, weight: .medium))
            .multilineTextAlignment(.center)
          HStack(spacing: 10) {
            if state.needsAccessibilityPrompt {
              Button("打开系统设置 → 辅助功能", action: onOpenAccessibility)
                .buttonStyle(DevPilotButtonStyle())
            }
            Button("窗口布局设置", action: onOpenSettings)
              .buttonStyle(DevPilotButtonStyle())
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        LazyVGrid(columns: columns, spacing: 8) {
          ForEach(Array(state.actions.enumerated()), id: \.element) { index, action in
            let selected = index == state.selectedIndex
            Button {
              onCommit(index)
            } label: {
              VStack(spacing: 6) {
                Image(systemName: action.symbolName)
                  .font(.system(size: 17, weight: .medium))
                Text(shortLabel(for: action))
                  .font(.system(size: 11, weight: selected ? .semibold : .regular))
                  .lineLimit(1)
              }
              .frame(maxWidth: .infinity, minHeight: 58)
              .foregroundStyle(selected ? .white : palette.text)
              .background(
                selected ? palette.primary : palette.raised.opacity(0.85),
                in: RoundedRectangle(cornerRadius: 10)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 10)
                  .strokeBorder(selected ? palette.accent : palette.separator, lineWidth: 1)
              }
            }
            .buttonStyle(.plain)
            .onHover { inside in
              if inside { onHover(index) }
            }
            .accessibilityIdentifier("devpilot.windowLayout.picker.\(action.rawValue)")
          }
        }

        HStack {
          Text("方向键 / Tab 选择 · ↩ 应用 · Esc 取消")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.muted)
          Spacer()
          if let action = state.selectedAction {
            Text(action.displayNameZH)
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(palette.accent)
          }
        }
      }
    }
    .padding(18)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    .overlay {
      RoundedRectangle(cornerRadius: 16)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.windowLayout.picker")
  }

  private func shortLabel(for action: WindowLayoutAction) -> String {
    switch action {
    case .leftHalf: "左半"
    case .rightHalf: "右半"
    case .topHalf: "上半"
    case .bottomHalf: "下半"
    case .topLeft: "左上"
    case .topRight: "右上"
    case .bottomLeft: "左下"
    case .bottomRight: "右下"
    case .leftThird: "左 1/3"
    case .centerThird: "中 1/3"
    case .rightThird: "右 1/3"
    case .leftTwoThirds: "左 2/3"
    case .rightTwoThirds: "右 2/3"
    case .maximize: "最大"
    case .center: "居中"
    case .centerHalf: "中半"
    case .centerTwoThirds: "中 2/3"
    case .nextDisplay: "下一屏"
    case .previousDisplay: "上一屏"
    case .restore: "撤销"
    }
  }
}
