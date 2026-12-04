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
    let isManualScreensaver =
      snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver
    let isScheduledPresentation =
      settings.enabled && (snapshot.phase == .warning || snapshot.phase == .breakActive)
    guard isManualScreensaver || isScheduledPresentation else {
      dismiss()
      return true
    }
    // A fresh guard is independent of the scheduler's cached signal sample.
    guard let layout = displays(), !layout.mirrored else {
      dismiss()
      return false
    }
    let isWarning = snapshot.phase == .warning
    let coversAllDisplays =
      isManualScreensaver
      ? settings.screensaverCoversAllDisplays
      : (settings.displayStrategy == .all)
    let selected: [BreakOverlayScreen]
    if isWarning || !coversAllDisplays {
      guard let primary = layout.screens.first(where: { $0.id == layout.primaryDisplayID }) else {
        dismiss()
        return false
      }
      selected = [primary]
    } else {
      selected = layout.screens
    }
    let nextIdentity = PresentationIdentity(
      session: snapshot.sessionID, sessionKind: snapshot.sessionKind, warning: isWarning,
      screens: selected)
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
        window.ignoresMouseEvents = isWarning
        window.state = viewState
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
      state?.expireEscapePromptIfNeeded(now: ProcessInfo.processInfo.systemUptime)
      for window in windows { window.actions = actions }
    }
    return !windows.isEmpty && windows.allSatisfy(\.isVisible)
  }

  func dismiss() {
    for window in windows {
      window.actions = nil
      window.state = nil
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
    let height = min(118, screen.height - 32)
    return NSRect(
      x: screen.maxX - width - 16, y: screen.maxY - height - 48,
      width: width, height: height)
  }

  private struct PresentationIdentity: Equatable {
    let session: UUID?
    let sessionKind: SmartBreakSessionKind?
    let warning: Bool
    let screens: [BreakOverlayScreen]
  }
}

/// Keys are handled only when this module's own window has focus.
@MainActor
private final class SmartBreakWindow: NSPanel {
  weak var state: BreakOverlayState?
  var actions: SmartBreakActions?
  var isWarning = false
  override var canBecomeKey: Bool { !isWarning }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) {
    guard !isWarning else { return }
    handleEscape(isRepeat: false)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if modifiers == [.command],
      event.keyCode == 12 || event.charactersIgnoringModifiers?.lowercased() == "q"
    {
      actions?.quit()
      return true
    }
    if !isWarning, actions?.windowHandlesToggleShortcut == true, let state,
      state.settings.shortcutEnabled, matchesShortcut(event, shortcut: state.settings.shortcut)
    {
      if !event.isARepeat { actions?.toggleShortcut() }
      return true
    }
    if event.keyCode == 53 {
      guard !isWarning else { return false }
      handleEscape(isRepeat: event.isARepeat)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      guard !isWarning else { return }
      handleEscape(isRepeat: event.isARepeat)
      return
    }
    if !isWarning, actions?.windowHandlesToggleShortcut == true, let state,
      state.settings.shortcutEnabled, matchesShortcut(event, shortcut: state.settings.shortcut)
    {
      if !event.isARepeat { actions?.toggleShortcut() }
      return
    }
    super.keyDown(with: event)
  }

  private func matchesShortcut(_ event: NSEvent, shortcut: SmartBreakShortcut) -> Bool {
    var expected: NSEvent.ModifierFlags = []
    if shortcut.command { expected.insert(.command) }
    if shortcut.shift { expected.insert(.shift) }
    if shortcut.option { expected.insert(.option) }
    if shortcut.control { expected.insert(.control) }
    let actual = event.modifierFlags.intersection([.command, .shift, .option, .control])
    return event.keyCode == shortcut.keyCode && actual == expected
  }

  private func handleEscape(isRepeat: Bool) {
    guard !isWarning, !isRepeat, let state else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if state.snapshot.sessionKind == .manualScreensaver && state.settings.shortcutEnabled {
      state.lastEscapeUptime = nil
      state.escapePrompt = "手动唤起的屏保仅支持按 \(state.settings.shortcut.displayTitle) 手动退出"
      state.escapePromptExpiresUptime = now + 4.0
      return
    }
    if let last = state.lastEscapeUptime, now >= last, now - last <= 1.5 {
      state.lastEscapeUptime = nil
      state.escapePrompt = nil
      state.escapePromptExpiresUptime = nil
      if state.snapshot.sessionKind == .manualScreensaver {
        actions?.toggleShortcut()
      } else {
        actions?.emergencyExit()
      }
    } else {
      state.lastEscapeUptime = now
      state.escapePrompt = "再按一次 Esc 紧急退出"
      state.escapePromptExpiresUptime = now + 3.0
    }
  }
}

@MainActor
private final class BreakOverlayState: ObservableObject {
  @Published var snapshot: SmartBreakSnapshot
  @Published var settings: SmartBreakSettings
  @Published var escapePrompt: String?
  var actions: SmartBreakActions
  var lastEscapeUptime: TimeInterval?
  var escapePromptExpiresUptime: TimeInterval?

  init(snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions) {
    self.snapshot = snapshot
    self.settings = settings
    self.actions = actions
  }

  func expireEscapePromptIfNeeded(now: TimeInterval) {
    if let expires = escapePromptExpiresUptime, now >= expires {
      escapePrompt = nil
      escapePromptExpiresUptime = nil
    }
  }
}

private struct BreakOverlayView: View {
  @ObservedObject var state: BreakOverlayState

  private static let clockFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm"
    return formatter
  }()

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        LinearGradient(
          colors: [
            Color(red: 0.03, green: 0.05, blue: 0.075),
            Color(red: 0.045, green: 0.10, blue: 0.125),
          ],
          startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
        VStack(spacing: 0) {
          header
            .padding(.top, max(32, geometry.size.height * 0.08))
          Spacer(minLength: 28)
          if isManualScreensaver {
            manualScreensaverBody(width: geometry.size.width)
          } else {
            scheduledBreakBody(width: geometry.size.width)
          }
          Spacer(minLength: 28)
          footer
            .padding(.horizontal, 24)
            .padding(.bottom, max(28, geometry.size.height * 0.06))
        }
        .offset(x: antiBurnInDrift, y: antiBurnInDrift / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
      }
    }
    .preferredColorScheme(.dark)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.smartBreak.overlay")
  }

  private var isManualScreensaver: Bool {
    state.snapshot.sessionKind == .manualScreensaver
  }

  private var antiBurnInDrift: CGFloat {
    CGFloat((Int(state.snapshot.elapsedBreakSeconds) / 60) % 3 - 1) * 6
  }

  private var header: some View {
    HStack(spacing: 8) {
      Image(systemName: isManualScreensaver ? "sparkles.tv" : "leaf")
        .font(.system(size: 14))
      Text(isManualScreensaver ? "SCREEN REST · 前台屏保" : "SMART BREAK · 定时休息")
        .font(.system(size: 12, weight: .medium))
        .tracking(3)
    }
    .foregroundStyle(.white.opacity(0.52))
  }

  private func manualScreensaverBody(width: CGFloat) -> some View {
    let _ = Int(state.snapshot.elapsedBreakSeconds)
    let wallClock = Self.clockFormatter.string(from: Date())
    return VStack(spacing: 22) {
      Text(wallClock)
        .font(.system(size: min(124, width / 6.2), weight: .ultraLight, design: .rounded))
        .monospacedDigit()
        .tracking(2)
        .accessibilityLabel("当前时间 \(wallClock)")
        .accessibilityIdentifier("devpilot.smartBreak.overlay.wallClock")
      Text("已开启 \(SmartBreakTime.clock(state.snapshot.elapsedBreakSeconds))")
        .font(.system(size: 14, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(Color(red: 0.63, green: 0.88, blue: 0.77))
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.white.opacity(0.08), in: Capsule())
        .accessibilityIdentifier("devpilot.smartBreak.overlay.elapsed")
      Text("屏幕已静默 · 后台任务继续运行")
        .font(.system(size: 15, weight: .regular))
        .foregroundStyle(.white.opacity(0.68))
    }
    .frame(maxWidth: 640)
  }

  private func scheduledBreakBody(width: CGFloat) -> some View {
    VStack(spacing: 24) {
      Image(systemName: "leaf.circle")
        .font(.system(size: 44, weight: .ultraLight))
        .foregroundStyle(Color(red: 0.63, green: 0.88, blue: 0.77))
      VStack(spacing: 12) {
        Text("该休息一下了")
          .font(.system(size: 30, weight: .light))
          .tracking(2)
        Text(suggestion)
          .font(.system(size: 15, weight: .regular))
          .foregroundStyle(.white.opacity(0.66))
      }
      if state.settings.showCountdown {
        Text(SmartBreakTime.clock(state.snapshot.remainingBreakSeconds))
          .font(.system(size: min(110, width / 7), weight: .ultraLight, design: .rounded))
          .monospacedDigit()
          .tracking(2)
          .accessibilityLabel("休息剩余 \(SmartBreakTime.clock(state.snapshot.remainingBreakSeconds))")
          .accessibilityIdentifier("devpilot.smartBreak.overlay.countdown")
      } else {
        Text("给自己一段安静的时间")
          .font(.system(size: 24, weight: .light))
          .foregroundStyle(.white.opacity(0.8))
          .padding(.vertical, 24)
      }
      VStack(spacing: 12) {
        GeometryReader { bar in
          ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.12))
            Capsule()
              .fill(Color(red: 0.63, green: 0.88, blue: 0.77).opacity(0.75))
              .frame(width: bar.size.width * scheduledProgress)
          }
        }
        .frame(width: 240, height: 3)
        Text("放松眼睛  ·  调整坐姿  ·  适当活动")
          .font(.system(size: 12))
          .tracking(1)
          .foregroundStyle(.white.opacity(0.46))
      }
    }
    .frame(maxWidth: 620)
  }

  private var footer: some View {
    VStack(spacing: 10) {
      if let prompt = state.escapePrompt {
        Text(prompt)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.white.opacity(0.86))
          .padding(.horizontal, 14)
          .padding(.vertical, 6)
          .background(.white.opacity(0.10), in: Capsule())
          .accessibilityIdentifier("devpilot.smartBreak.overlay.escapePrompt")
      }
      if isManualScreensaver {
        Text(
          state.settings.shortcutEnabled
            ? "手动唤起仅限手动退出 · 按 \(state.settings.shortcut.displayTitle) 恢复桌面"
            : "请在菜单栏退出前台屏保，或连按两次 Esc 退出"
        )
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.46))
        .accessibilityIdentifier("devpilot.smartBreak.overlay.footer")
      } else if state.escapePrompt == nil {
        Text("让眼睛离开屏幕 · 静待休息完成")
          .font(.system(size: 12))
          .foregroundStyle(.white.opacity(0.46))
          .accessibilityIdentifier("devpilot.smartBreak.overlay.footer")
      }
    }
  }

  private var scheduledProgress: CGFloat {
    let total = max(1, state.snapshot.elapsedBreakSeconds + state.snapshot.remainingBreakSeconds)
    return CGFloat(min(1, max(0, state.snapshot.elapsedBreakSeconds / total)))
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
    HStack(spacing: 12) {
      Image(systemName: "leaf.fill").font(.system(size: 22)).foregroundStyle(.teal)
      VStack(alignment: .leading, spacing: 4) {
        Text("即将进入休息").font(.system(size: 14, weight: .semibold))
        Text(
          "\(Int(max(0, state.snapshot.remainingWorkSeconds).rounded(.up))) 秒后开始 · 休息 \(state.settings.breakDurationMinutes) 分钟"
        )
        .font(.caption).foregroundStyle(.secondary)
        Text("请收尾当前输入，准备放松眼睛。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
    }
    .padding(18)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.smartBreak.warning")
  }
}
