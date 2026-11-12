import AppKit
import CoreGraphics
import DevPilotCore
import SwiftUI

/// An injectable geometry snapshot lets the native harness exercise topology decisions.
/// Production reads online CoreGraphics displays as well as drawable AppKit screens.
struct BreakOverlayScreen: Equatable {
  let id: CGDirectDisplayID
  let frame: NSRect
}

struct BreakOverlayDisplayState: Equatable {
  let screens: [BreakOverlayScreen]
  let primaryDisplayID: CGDirectDisplayID
  let mirrored: Bool

  @MainActor static func current() -> BreakOverlayDisplayState? {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0, count <= 64 else {
      return nil
    }
    // A second query may race a mirror follower appearing. An exactly full buffer
    // cannot prove the list is complete, and NSScreen may omit that mirror follower.
    let capacity = min(count + 8, 64)
    var identifiers = [CGDirectDisplayID](repeating: 0, count: Int(capacity))
    guard CGGetOnlineDisplayList(capacity, &identifiers, &count) == .success,
      count > 0, count < capacity
    else { return nil }
    let online = Array(identifiers.prefix(Int(count)))
    guard online.allSatisfy({ $0 != 0 && CGDisplayIsOnline($0) != 0 }) else { return nil }
    let mirrored = online.contains {
      CGDisplayIsInMirrorSet($0) != 0 || CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay
    }
    let screens = NSScreen.screens.compactMap { screen -> BreakOverlayScreen? in
      guard
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      else { return nil }
      let identifier = number.uint32Value
      guard online.contains(identifier), screen.frame.width > 0, screen.frame.height > 0 else {
        return nil
      }
      return BreakOverlayScreen(id: identifier, frame: screen.frame)
    }
    guard !screens.isEmpty, screens.count == NSScreen.screens.count,
      screens.contains(where: { $0.id == CGMainDisplayID() })
    else { return nil }
    // A sleeping external screen is neither a mirror signal nor a reason to block
    // an awake primary. Do not create windows on sleeping displays or wake them.
    let awakeScreens = screens.filter { CGDisplayIsAsleep($0.id) == 0 }
    guard !awakeScreens.isEmpty else { return nil }
    return .init(screens: awakeScreens, primaryDisplayID: CGMainDisplayID(), mirrored: mirrored)
  }
}

/// Only this coordinator owns the module's windows. It never captures displays or inputs.
@MainActor
final class BreakOverlayCoordinator: SmartBreakPresenting {
  private let displays: @MainActor () -> BreakOverlayDisplayState?
  private var windows: [SmartBreakWindow] = []
  private var state: BreakOverlayState?
  private var identity: PresentationIdentity?

  var windowCount: Int { windows.count }
  var windowFrames: [NSRect] { windows.map(\.frame) }
  var visibleWindowCount: Int { windows.filter(\.isVisible).count }

  init(
    displays: @escaping @MainActor () -> BreakOverlayDisplayState? = BreakOverlayDisplayState
      .current
  ) {
    self.displays = displays
  }

  func render(
    snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions
  ) -> Bool {
    guard settings.enabled, snapshot.phase == .warning || snapshot.phase == .breakActive else {
      dismiss()
      return true
    }
    // A fresh guard is independent of the scheduler's cached signal sample.
    guard let layout = displays(), !layout.mirrored else {
      dismiss()
      return false
    }
    let isWarning = snapshot.phase == .warning
    let selected: [BreakOverlayScreen]
    if isWarning || settings.displayStrategy == .primary {
      guard let primary = layout.screens.first(where: { $0.id == layout.primaryDisplayID }) else {
        dismiss()
        return false
      }
      selected = [primary]
    } else {
      selected = layout.screens
    }
    let nextIdentity = PresentationIdentity(
      session: snapshot.sessionID, warning: isWarning, screens: selected)
    if identity != nextIdentity {
      dismiss()
      let viewState = BreakOverlayState(snapshot: snapshot, settings: settings, actions: actions)
      state = viewState
      identity = nextIdentity
      for screen in selected {
        let frame = isWarning ? warningFrame(in: screen.frame) : screen.frame
        let window = SmartBreakWindow(
          contentRect: frame,
          styleMask: isWarning ? [.borderless, .nonactivatingPanel] : [.borderless],
          backing: .buffered, defer: false)
        window.isWarning = isWarning
        window.actions = actions
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovable = false
        window.isOpaque = !isWarning
        window.backgroundColor = .clear
        window.hasShadow = isWarning
        window.identifier = NSUserInterfaceItemIdentifier(
          "devpilot.smartBreak.\(isWarning ? "warningWindow" : "breakWindow").\(screen.id)")
        window.title = isWarning ? "智能休息即将开始" : "Smart Break 智能休息"
        if isWarning {
          window.contentView = NSHostingView(rootView: BreakWarningView(state: viewState))
        } else {
          window.contentView = NSHostingView(rootView: BreakOverlayView(state: viewState))
        }
        windows.append(window)
        window.orderFrontRegardless()
      }
      if !isWarning, let first = windows.first {
        first.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
      }
    } else {
      state?.snapshot = snapshot
      state?.settings = settings
      state?.actions = actions
      for window in windows { window.actions = actions }
    }
    return !windows.isEmpty && windows.allSatisfy(\.isVisible)
  }

  func dismiss() {
    for window in windows {
      window.actions = nil
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    windows.removeAll()
    state = nil
    identity = nil
  }

  private func warningFrame(in screen: NSRect) -> NSRect {
    let width = min(370, screen.width - 32)
    let height = min(164, screen.height - 32)
    return NSRect(
      x: screen.maxX - width - 16, y: screen.maxY - height - 48,
      width: width, height: height)
  }

  private struct PresentationIdentity: Equatable {
    let session: UUID?
    let warning: Bool
    let screens: [BreakOverlayScreen]
  }
}

/// Keys are handled only when this module's own window has focus.
@MainActor
private final class SmartBreakWindow: NSPanel {
  var actions: SmartBreakActions?
  var isWarning = false
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) {
    if isWarning { actions?.snooze() } else { actions?.emergencyExit() }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "q" {
      actions?.quit()
      return true
    }
    if event.keyCode == 53 {
      cancelOperation(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: event) }
  }
}

@MainActor
private final class BreakOverlayState: ObservableObject {
  @Published var snapshot: SmartBreakSnapshot
  @Published var settings: SmartBreakSettings
  var actions: SmartBreakActions

  init(snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions) {
    self.snapshot = snapshot
    self.settings = settings
    self.actions = actions
  }
}

private struct BreakOverlayView: View {
  @ObservedObject var state: BreakOverlayState

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        LinearGradient(
          colors: [
            Color(red: 0.045, green: 0.085, blue: 0.12), Color(red: 0.07, green: 0.18, blue: 0.2),
          ],
          startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .contentShape(Rectangle())
        .onTapGesture {
          if !state.settings.forceBreakMode { state.actions.emergencyExit() }
        }
        VStack(spacing: 0) {
          HStack(spacing: 8) {
            Image(systemName: "leaf").font(.system(size: 15))
            Text("SMART BREAK").font(.system(size: 12, weight: .medium)).tracking(3)
          }
          .foregroundStyle(.white.opacity(0.52))
          .padding(.top, max(32, geometry.size.height * 0.08))
          Spacer(minLength: 28)
          VStack(spacing: 24) {
            Image(systemName: "leaf.circle")
              .font(.system(size: 44, weight: .ultraLight)).foregroundStyle(
                Color(red: 0.63, green: 0.88, blue: 0.77))
            VStack(spacing: 12) {
              Text("该休息一下了")
                .font(.system(size: 30, weight: .light)).tracking(2)
              Text(suggestion).font(.system(size: 15, weight: .regular))
                .foregroundStyle(.white.opacity(0.66))
            }
            if state.settings.showCountdown {
              Text(SmartBreakTime.clock(state.snapshot.remainingBreakSeconds))
                .font(
                  .system(
                    size: min(110, geometry.size.width / 7), weight: .ultraLight, design: .rounded)
                )
                .monospacedDigit().tracking(2)
                .accessibilityLabel(
                  "休息剩余 \(SmartBreakTime.clock(state.snapshot.remainingBreakSeconds))"
                )
                .accessibilityIdentifier("devpilot.smartBreak.overlay.countdown")
            } else {
              Text("给自己一段安静的时间")
                .font(.system(size: 24, weight: .light)).foregroundStyle(.white.opacity(0.8))
                .padding(.vertical, 28)
            }
            Text("放松眼睛  ·  调整坐姿  ·  适当活动")
              .font(.system(size: 12)).tracking(1).foregroundStyle(.white.opacity(0.46))
          }
          .frame(maxWidth: 620)
          Spacer(minLength: 28)
          controls
            .padding(.horizontal, 24)
            .padding(.bottom, max(28, geometry.size.height * 0.06))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
      }
    }
    .preferredColorScheme(.dark)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.smartBreak.overlay")
  }

  private var controls: some View {
    VStack(spacing: 16) {
      HStack(spacing: 14) {
        if state.settings.allowEarlyFinish {
          Button("提前结束", action: state.actions.finish)
            .accessibilityIdentifier("devpilot.smartBreak.overlay.finish")
        }
        Button("延后 5 分钟", action: state.actions.snooze)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.snooze")
        Button("紧急退出 · Esc", action: state.actions.emergencyExit)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.emergency")
      }
      .buttonStyle(.bordered).controlSize(.large)
      HStack(spacing: 20) {
        Button("关闭智能休息", action: state.actions.disable)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.disable")
        Button("退出 DevPilot", action: state.actions.quit)
          .keyboardShortcut("q", modifiers: .command)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.quit")
      }
      .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.white.opacity(0.58))
    }
  }

  private var suggestion: String {
    if state.settings.breakDurationMinutes >= 5 { return "起身走一走，让身体也换个节奏。" }
    if state.settings.breakDurationMinutes >= 3 { return "看看远处，放松肩颈，调整一下坐姿。" }
    return "让眼睛离开屏幕，看看远处。"
  }
}

private struct BreakWarningView: View {
  @ObservedObject var state: BreakOverlayState

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: "leaf.fill").font(.system(size: 22)).foregroundStyle(.teal)
        VStack(alignment: .leading, spacing: 3) {
          Text("准备休息一下").font(.system(size: 14, weight: .semibold))
          Text(
            "\(Int(max(0, state.snapshot.remainingWorkSeconds).rounded(.up))) 秒后开始 · 休息 \(state.settings.breakDurationMinutes) 分钟"
          )
          .font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }
      HStack {
        Text("可以先完成手头的事。")
          .font(.caption).foregroundStyle(.secondary)
        Spacer(minLength: 0)
      }
      HStack {
        Button("暂停 15 分钟", action: state.actions.pause)
          .accessibilityIdentifier("devpilot.smartBreak.warning.pause")
        Spacer()
        Button("延后 5 分钟", action: state.actions.snooze)
          .accessibilityIdentifier("devpilot.smartBreak.warning.snooze")
      }.controlSize(.small)
    }
    .padding(18)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.smartBreak.warning")
  }
}
