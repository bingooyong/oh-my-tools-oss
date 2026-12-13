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
    // Mark invisible before clearing contentView so any active TimelineView pauses immediately.
    state?.isVisible = false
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
  @Published var isVisible: Bool = true
  let sessionAnchorDate: Date
  var actions: SmartBreakActions
  var lastEscapeUptime: TimeInterval?
  var escapePromptExpiresUptime: TimeInterval?

  init(
    snapshot: SmartBreakSnapshot,
    settings: SmartBreakSettings,
    actions: SmartBreakActions,
    sessionAnchorDate: Date = Date()
  ) {
    self.snapshot = snapshot
    self.settings = settings
    self.actions = actions
    self.sessionAnchorDate = sessionAnchorDate
  }

  func expireEscapePromptIfNeeded(now: TimeInterval) {
    if let expires = escapePromptExpiresUptime, now >= expires {
      escapePrompt = nil
      escapePromptExpiresUptime = nil
    }
  }
}

// MARK: - Eye-Care Ambient Visual Themes (Pure SwiftUI Canvas, Zero External Assets)

extension SmartBreakOverlayTheme {
  var accentColor: Color {
    switch self {
    case .breathingHalo: Color(red: 0.63, green: 0.88, blue: 0.77)
    case .auroraDrift: Color(red: 0.56, green: 0.86, blue: 0.76)
    case .quietStarfield: Color(red: 0.88, green: 0.82, blue: 0.66)
    case .zenRipples: Color(red: 0.68, green: 0.84, blue: 0.78)
    }
  }

  var baseTopColor: Color {
    switch self {
    case .breathingHalo: Color(red: 0.028, green: 0.048, blue: 0.058)
    case .auroraDrift: Color(red: 0.025, green: 0.038, blue: 0.055)
    case .quietStarfield: Color(red: 0.024, green: 0.028, blue: 0.048)
    case .zenRipples: Color(red: 0.036, green: 0.040, blue: 0.044)
    }
  }

  var baseBottomColor: Color {
    switch self {
    case .breathingHalo: Color(red: 0.042, green: 0.088, blue: 0.095)
    case .auroraDrift: Color(red: 0.038, green: 0.068, blue: 0.082)
    case .quietStarfield: Color(red: 0.042, green: 0.046, blue: 0.068)
    case .zenRipples: Color(red: 0.052, green: 0.060, blue: 0.062)
    }
  }

  /// Computes the guided 4-7-8 breathing cue label and remaining seconds in the current phase.
  static func breathingCue(at elapsed: TimeInterval) -> (label: String, remaining: Int) {
    let t = elapsed.isFinite ? max(0, elapsed) : 0
    let u = t.truncatingRemainder(dividingBy: 19.0)
    if u < 4.0 {
      return ("吸气", max(1, Int((4.0 - u).rounded(.up))))
    } else if u < 11.0 {
      return ("屏息", max(1, Int((11.0 - u).rounded(.up))))
    } else {
      return ("呼气", max(1, Int((19.0 - u).rounded(.up))))
    }
  }
}

/// Pure, deterministic SwiftUI `Canvas` renderer shared by the fullscreen break/screensaver
/// overlay and the static 2x2 Settings theme thumbnails. Owns zero timers and performs zero
/// per-frame heap allocations for particle tables.
struct SmartBreakAmbientCanvas: View {
  let theme: SmartBreakOverlayTheme
  let isManualScreensaver: Bool
  let elapsed: TimeInterval
  let progress: Double
  let reducedMotion: Bool

  private struct StarSeed: Sendable {
    let x: Double
    let y: Double
    let radius: Double
    let baseAlpha: Double
    let period: Double
    let phase: Double
    let near: Bool
  }

  private struct FireflySeed: Sendable {
    let cx: Double
    let cy: Double
    let radius: Double
    let tx: Double
    let ty: Double
    let phase: Double
  }

  private static let starTable: [StarSeed] = {
    var state: UInt64 = 202_604
    func nextUnit() -> Double {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Double((state >> 11) & 0x1F_FFFF) / Double(0x20_0000)
    }
    var rows: [StarSeed] = []
    rows.reserveCapacity(72)
    for i in 0..<72 {
      let near = i >= 52
      rows.append(
        StarSeed(
          x: nextUnit(),
          y: nextUnit(),
          radius: near ? (1.5 + nextUnit() * 0.7) : (0.8 + nextUnit() * 0.6),
          baseAlpha: near ? (0.45 + nextUnit() * 0.35) : (0.20 + nextUnit() * 0.30),
          period: near ? (4.0 + nextUnit() * 3.0) : (5.0 + nextUnit() * 5.0),
          phase: nextUnit() * .pi * 2.0,
          near: near
        )
      )
    }
    return rows
  }()

  private static let fireflyTable: [FireflySeed] = {
    var state: UInt64 = 9_122_026
    func nextUnit() -> Double {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Double((state >> 11) & 0x1F_FFFF) / Double(0x20_0000)
    }
    var rows: [FireflySeed] = []
    rows.reserveCapacity(12)
    for _ in 0..<12 {
      rows.append(
        FireflySeed(
          cx: 0.10 + nextUnit() * 0.80,
          cy: 0.12 + nextUnit() * 0.76,
          radius: 7.0 + nextUnit() * 8.0,
          tx: 18.0 + nextUnit() * 13.0,
          ty: 23.0 + nextUnit() * 14.0,
          phase: nextUnit() * .pi * 2.0
        )
      )
    }
    return rows
  }()

  var body: some View {
    let safeT = reducedMotion ? theme.previewTime : (elapsed.isFinite ? max(0, elapsed) : 0)
    let safeProgress = min(1.0, max(0.0, progress.isFinite ? progress : 0))
    Canvas(rendersAsynchronously: false) { context, size in
      guard size.width > 1, size.height > 1 else { return }
      let rect = CGRect(origin: .zero, size: size)
      context.fill(
        Path(rect),
        with: .linearGradient(
          Gradient(colors: [theme.baseTopColor, theme.baseBottomColor]),
          startPoint: .zero,
          endPoint: CGPoint(x: size.width, y: size.height)
        )
      )

      switch theme {
      case .breathingHalo:
        drawBreathingHalo(in: &context, size: size, t: safeT, progress: safeProgress)
      case .auroraDrift:
        drawAuroraDrift(in: &context, size: size, t: safeT, progress: safeProgress)
      case .quietStarfield:
        drawQuietStarfield(in: &context, size: size, t: safeT, progress: safeProgress)
      case .zenRipples:
        drawZenRipples(in: &context, size: size, t: safeT, progress: safeProgress)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func smoothstep(_ u: Double) -> Double {
    let x = min(1.0, max(0.0, u))
    return x * x * (3.0 - 2.0 * x)
  }

  private func drawBreathingHalo(
    in context: inout GraphicsContext, size: CGSize, t: Double, progress: Double
  ) {
    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.48)
    let m = min(size.width, size.height)
    let b: Double
    if isManualScreensaver {
      let u = t.truncatingRemainder(dividingBy: 12.0)
      if u < 4.0 {
        b = smoothstep(u / 4.0)
      } else if u < 8.0 {
        b = 1.0 - 0.03 * sin(.pi * (u - 4.0) / 4.0)
      } else {
        b = 1.0 - smoothstep((u - 8.0) / 4.0)
      }
    } else {
      let u = t.truncatingRemainder(dividingBy: 19.0)
      if u < 4.0 {
        b = smoothstep(u / 4.0)
      } else if u < 11.0 {
        b = 1.0 - 0.04 * sin(.pi * (u - 4.0) / 7.0)
      } else {
        b = 1.0 - smoothstep((u - 11.0) / 8.0)
      }
    }

    let r3 = m * (0.42 + 0.10 * b)
    let r2 = m * (0.28 + 0.16 * b)
    let r1 = m * (0.16 + 0.13 * b)
    let innerAlpha = 0.17 + 0.20 * b
    let outerAura = Color(red: 0.58, green: 0.84, blue: 0.62)
    let innerHalo = Color(red: 0.38, green: 0.78, blue: 0.66)

    for (radius, color, alpha) in [
      (r3, outerAura, 0.10 + 0.08 * b),
      (r2, innerHalo, 0.14 + 0.11 * b),
      (r1, innerHalo, innerAlpha),
    ] {
      let circle = Path(
        ellipseIn: CGRect(
          x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
      context.fill(
        circle,
        with: .radialGradient(
          Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.35), .clear]),
          center: center,
          startRadius: 0,
          endRadius: radius
        )
      )
    }

    // Hairline ambient halo rings.
    let ringR = r2 * 0.92
    let hairline = Path(
      ellipseIn: CGRect(
        x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2))
    context.stroke(hairline, with: .color(innerHalo.opacity(0.26)), lineWidth: 1.4)
    let outerRingR = r2 * 1.12
    let outerHairline = Path(
      ellipseIn: CGRect(
        x: center.x - outerRingR, y: center.y - outerRingR, width: outerRingR * 2,
        height: outerRingR * 2))
    context.stroke(outerHairline, with: .color(.white.opacity(0.08)), lineWidth: 1.0)

    // Progress arc during scheduled break shifts softly from sage to warm mint-gold.
    if !isManualScreensaver && progress > 0.002 {
      var arc = Path()
      arc.addArc(
        center: center,
        radius: ringR,
        startAngle: .degrees(-90),
        endAngle: .degrees(-90 + 360 * progress),
        clockwise: false
      )
      let arcColor = Color(
        red: 0.63 + 0.17 * progress,
        green: 0.88,
        blue: 0.77 - 0.09 * progress
      )
      context.stroke(
        arc,
        with: .color(arcColor.opacity(0.68)),
        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
      )
    }
  }

  private func drawAuroraDrift(
    in context: inout GraphicsContext, size: CGSize, t: Double, progress: Double
  ) {
    let w = size.width
    let h = size.height
    let speed: Double = isManualScreensaver ? 0.7 : 1.0
    let alphaScale: Double = isManualScreensaver ? 0.85 : 1.0
    let st = t * speed

    // Soft horizon glow band anchoring the curtains.
    let glowCenter = CGPoint(x: w * 0.5, y: h * 0.78)
    let glowR = max(w * 0.65, h * 0.35)
    context.fill(
      Path(CGRect(origin: .zero, size: size)),
      with: .radialGradient(
        Gradient(colors: [
          Color(red: 0.26, green: 0.72, blue: 0.58).opacity(0.10 * alphaScale), .clear,
        ]),
        center: glowCenter,
        startRadius: 0,
        endRadius: glowR
      )
    )

    let ribbonColors: [Color] = [
      Color(red: 0.26, green: 0.72, blue: 0.58),
      Color(red: 0.34, green: 0.68, blue: 0.74),
      Color(red: 0.66, green: 0.78, blue: 0.52),
    ]
    let freqs: [Double] = [0.85, 1.15, 0.70]
    let amps: [Double] = [0.06, 0.08, 0.05]
    let periods: [Double] = [22.0, 29.0, 37.0]
    let phases: [Double] = [0.0, 2.1, 4.3]
    let samples = 24

    context.drawLayer { layerCtx in
      layerCtx.blendMode = .plusLighter
      for i in 0..<3 {
        let yBase =
          isManualScreensaver
          ? (0.34 + 0.14 * Double(i)) * h
          : (0.58 - 0.20 * progress + 0.09 * Double(i)) * h
        let amp = amps[i] * h
        let freq = freqs[i]
        let period = periods[i]
        let phase = phases[i]
        var pts: [CGPoint] = []
        pts.reserveCapacity(samples)
        for n in 0..<samples {
          let u = Double(n) / Double(samples - 1)
          let x = w * u
          let w1 = sin(2.0 * .pi * freq * u + 2.0 * .pi * st / period + phase)
          let w2 = sin(4.0 * .pi * freq * u - 1.2 * .pi * st / period)
          let y = yBase + amp * (w1 + 0.45 * w2)
          pts.append(CGPoint(x: x, y: y))
        }

        var path = Path()
        path.move(to: pts[0])
        for n in 1..<samples {
          let prev = pts[n - 1]
          let curr = pts[n]
          let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
          path.addQuadCurve(to: mid, control: prev)
        }
        path.addLine(to: pts[samples - 1])
        path.addLine(to: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.closeSubpath()

        let peakAlpha: Double
        if i == 2 && !isManualScreensaver {
          peakAlpha = (0.08 + 0.14 * progress) * alphaScale
        } else {
          peakAlpha = 0.22 * alphaScale
        }
        let c = ribbonColors[i]
        layerCtx.fill(
          path,
          with: .linearGradient(
            Gradient(stops: [
              .init(color: c.opacity(peakAlpha), location: 0.0),
              .init(color: c.opacity(peakAlpha * 0.24), location: 0.45),
              .init(color: .clear, location: 1.0),
            ]),
            startPoint: CGPoint(x: w * 0.5, y: max(0, yBase - amp * 1.6)),
            endPoint: CGPoint(x: w * 0.5, y: h)
          )
        )
      }
    }
  }

  private func drawQuietStarfield(
    in context: inout GraphicsContext, size: CGSize, t: Double, progress: Double
  ) {
    let w = size.width
    let h = size.height
    let center = CGPoint(x: w * 0.5, y: h * 0.5)

    // Soft twilight indigo + warm horizon nebula clouds (low luminance, eye-friendly).
    let upperCenter = CGPoint(x: w * 0.32, y: h * 0.24)
    let lowerCenter = CGPoint(x: w * 0.72, y: h * 0.76)
    let nebulaBoost = isManualScreensaver ? 0.0 : 0.08 * progress
    context.fill(
      Path(CGRect(origin: .zero, size: size)),
      with: .radialGradient(
        Gradient(colors: [
          Color(red: 0.18, green: 0.26, blue: 0.46).opacity(0.24 + nebulaBoost),
          Color(red: 0.12, green: 0.18, blue: 0.34).opacity(0.10),
          .clear,
        ]),
        center: upperCenter,
        startRadius: 0,
        endRadius: max(w, h) * 0.62
      )
    )
    context.fill(
      Path(CGRect(origin: .zero, size: size)),
      with: .radialGradient(
        Gradient(colors: [
          Color(red: 0.34, green: 0.28, blue: 0.22).opacity(0.18 + nebulaBoost * 0.7),
          .clear,
        ]),
        center: lowerCenter,
        startRadius: 0,
        endRadius: max(w, h) * 0.55
      )
    )

    let starColor = Color(red: 0.95, green: 0.93, blue: 0.87)
    let starScale: Double = isManualScreensaver ? 0.86 : 1.0
    let sizeScale = min(1.0, max(0.65, min(w, h) / 600.0))

    for star in Self.starTable {
      let vx = star.near ? 3.8 : 1.6
      let rawX = star.x * w + vx * t
      let x = rawX.truncatingRemainder(dividingBy: w)
      let wrappedX = x < 0 ? x + w : x
      let y = star.y * h
      let twinkle = 0.68 + 0.32 * sin(2.0 * .pi * t / star.period + star.phase)
      let alpha = min(0.95, star.baseAlpha * 1.25 * twinkle * starScale)
      let r = star.radius * sizeScale * (star.near ? 1.2 : 1.05)
      if star.near {
        let haloR = r * 3.6
        let halo = Path(
          ellipseIn: CGRect(
            x: wrappedX - haloR, y: y - haloR, width: haloR * 2, height: haloR * 2))
        context.fill(
          halo,
          with: .radialGradient(
            Gradient(colors: [starColor.opacity(alpha * 0.36), .clear]),
            center: CGPoint(x: wrappedX, y: y),
            startRadius: 0,
            endRadius: haloR
          )
        )
      }
      let dot = Path(ellipseIn: CGRect(x: wrappedX - r, y: y - r, width: r * 2, height: r * 2))
      context.fill(dot, with: .color(starColor.opacity(alpha)))
    }

    let fireflyColor = Color(red: 0.94, green: 0.80, blue: 0.52)
    let centerQuietRadius = min(180.0, min(w, h) * 0.34)
    for mote in Self.fireflyTable {
      let x = mote.cx * w + 0.08 * w * sin(2.0 * .pi * t / mote.tx + mote.phase)
      let y = mote.cy * h + 0.06 * h * cos(2.0 * .pi * t / mote.ty + mote.phase)
      let dist = hypot(x - center.x, y - center.y)
      let attenuation = dist < centerQuietRadius ? 0.35 : 1.0
      let pulse = 0.68 + 0.32 * sin(2.0 * .pi * t / (mote.tx * 0.5) + mote.phase)
      let r = mote.radius * 2.1 * sizeScale
      let disc = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
      context.fill(
        disc,
        with: .radialGradient(
          Gradient(colors: [
            fireflyColor.opacity(0.42 * pulse * attenuation),
            fireflyColor.opacity(0.14 * pulse * attenuation),
            .clear,
          ]),
          center: CGPoint(x: x, y: y),
          startRadius: 0,
          endRadius: r
        )
      )
    }
  }

  private func drawZenRipples(
    in context: inout GraphicsContext, size: CGSize, t: Double, progress: Double
  ) {
    let w = size.width
    let h = size.height
    let m = min(w, h)
    let strokeColor = Color(red: 0.62, green: 0.76, blue: 0.70)
    let gleamColor = Color(red: 0.74, green: 0.84, blue: 0.78)
    let period = 20.0

    let origins: [(CGPoint, Double)]
    if isManualScreensaver {
      origins = [
        (CGPoint(x: w * 0.34, y: h * 0.44), 0.0),
        (CGPoint(x: w * 0.66, y: h * 0.56), 0.5),
      ]
    } else {
      let dx = (m > 260 ? 12.0 : 3.0) * sin(2.0 * .pi * t / 40.0)
      let dy = (m > 260 ? 8.0 : 2.0) * sin(4.0 * .pi * t / 40.0)
      origins = [(CGPoint(x: w * 0.5 + dx, y: h * 0.49 + dy), 0.0)]
    }

    for (origin, phaseOffset) in origins {
      // Soft center moonlit water gleam.
      let gleamR = m * 0.28
      let gleam = Path(
        ellipseIn: CGRect(
          x: origin.x - gleamR, y: origin.y - gleamR, width: gleamR * 2, height: gleamR * 2))
      context.fill(
        gleam,
        with: .radialGradient(
          Gradient(colors: [
            gleamColor.opacity(0.15),
            strokeColor.opacity(0.06),
            .clear,
          ]),
          center: origin,
          startRadius: 0,
          endRadius: gleamR
        )
      )

      for k in 0..<5 {
        let rawP = (t / period) + Double(k) / 5.0 + phaseOffset
        let p = rawP - floor(rawP)
        let eased = 1.0 - pow(1.0 - p, 3.0)
        // Keep ripples inside central 84% of vertical span so top/bottom captions stay clear.
        let r = m * (0.05 + 0.36 * eased)
        let envelope = pow(max(0, sin(.pi * p)), 1.25)
        let ring = Path(
          ellipseIn: CGRect(x: origin.x - r, y: origin.y - r, width: r * 2, height: r * 2))
        // Soft water glow band + crisp luminous crest.
        let glowWidth = max(4.0, m * 0.012) * (1.0 - 0.35 * p)
        context.stroke(
          ring, with: .color(strokeColor.opacity(0.14 * envelope)), lineWidth: glowWidth)
        let crestWidth = max(1.1, 2.0 * (1.0 - 0.45 * p))
        context.stroke(
          ring, with: .color(gleamColor.opacity(0.36 * envelope)), lineWidth: crestWidth)
      }
    }

    // Calm progress ring centered behind scheduled countdown.
    if !isManualScreensaver && progress > 0.002 {
      let center = CGPoint(x: w * 0.5, y: h * 0.49)
      let ringR = m * 0.21
      var arc = Path()
      arc.addArc(
        center: center,
        radius: ringR,
        startAngle: .degrees(-90),
        endAngle: .degrees(-90 + 360 * progress),
        clockwise: false
      )
      context.stroke(
        arc,
        with: .color(theme.accentColor.opacity(0.55)),
        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
      )
    }
  }
}

private struct BreakOverlayView: View {
  @ObservedObject var state: BreakOverlayState
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

  private static let clockFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm"
    return formatter
  }()

  private var shouldAnimate: Bool {
    state.isVisible && state.settings.ambientAnimationEnabled && !accessibilityReduceMotion
  }

  private var theme: SmartBreakOverlayTheme {
    state.settings.overlayTheme
  }

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !shouldAnimate)) { timeline in
      let animationElapsed =
        shouldAnimate
        ? max(0, timeline.date.timeIntervalSince(state.sessionAnchorDate))
        : theme.previewTime
      GeometryReader { geometry in
        ZStack {
          SmartBreakAmbientCanvas(
            theme: theme,
            isManualScreensaver: isManualScreensaver,
            elapsed: animationElapsed,
            progress: Double(scheduledProgress),
            reducedMotion: !shouldAnimate
          )
          .ignoresSafeArea()

          // Soft central contrast scrim ensures >= 7:1 text legibility over any ambient theme.
          RadialGradient(
            colors: [.black.opacity(0.28), .clear],
            center: .center,
            startRadius: 0,
            endRadius: min(360, max(geometry.size.width, geometry.size.height) * 0.42)
          )
          .ignoresSafeArea()
          .allowsHitTesting(false)

          VStack(spacing: 0) {
            header
              .padding(.top, max(32, geometry.size.height * 0.08))
            Spacer(minLength: 28)
            if isManualScreensaver {
              manualScreensaverBody(width: geometry.size.width)
            } else {
              scheduledBreakBody(width: geometry.size.width, animationElapsed: animationElapsed)
            }
            Spacer(minLength: 28)
            footer
              .padding(.horizontal, 24)
              .padding(.bottom, max(28, geometry.size.height * 0.06))
          }
          .offset(
            x: antiBurnInOffset(at: animationElapsed).width,
            y: antiBurnInOffset(at: animationElapsed).height
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .foregroundStyle(.white)
        }
      }
    }
    .preferredColorScheme(.dark)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.smartBreak.overlay")
  }

  private var isManualScreensaver: Bool {
    state.snapshot.sessionKind == .manualScreensaver
  }

  private func antiBurnInOffset(at elapsed: TimeInterval) -> CGSize {
    if shouldAnimate {
      return CGSize(
        width: CGFloat(sin(elapsed / 180.0) * 8.0),
        height: CGFloat(cos(elapsed / 240.0) * 5.0)
      )
    }
    let step = CGFloat((Int(state.snapshot.elapsedBreakSeconds) / 60) % 3 - 1) * 6
    return CGSize(width: step, height: step / 2)
  }

  private var header: some View {
    HStack(spacing: 8) {
      Image(systemName: isManualScreensaver ? "sparkles.tv" : "leaf")
        .font(.system(size: 14))
      Text(isManualScreensaver ? "SCREEN REST · 前台屏保" : "SMART BREAK · 定时休息")
        .font(.system(size: 12, weight: .medium))
        .tracking(3)
    }
    .foregroundStyle(.white.opacity(0.56))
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
        .foregroundStyle(theme.accentColor)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.white.opacity(0.08), in: Capsule())
        .accessibilityIdentifier("devpilot.smartBreak.overlay.elapsed")
      Text("屏幕已静默 · 后台任务继续运行")
        .font(.system(size: 15, weight: .regular))
        .foregroundStyle(.white.opacity(0.72))
    }
    .frame(maxWidth: 640)
  }

  private func scheduledBreakBody(width: CGFloat, animationElapsed: TimeInterval) -> some View {
    VStack(spacing: 24) {
      Image(systemName: "leaf.circle")
        .font(.system(size: 44, weight: .ultraLight))
        .foregroundStyle(theme.accentColor)
      VStack(spacing: 12) {
        Text("该休息一下了")
          .font(.system(size: 30, weight: .light))
          .tracking(2)
        Text(suggestion)
          .font(.system(size: 15, weight: .regular))
          .foregroundStyle(.white.opacity(0.70))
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
          .foregroundStyle(.white.opacity(0.82))
          .padding(.vertical, 24)
      }
      if theme == .breathingHalo && shouldAnimate {
        let cue = SmartBreakOverlayTheme.breathingCue(at: animationElapsed)
        Text("\(cue.label) · \(cue.remaining)s")
          .font(.system(size: 13, weight: .medium, design: .rounded))
          .monospacedDigit()
          .tracking(1.5)
          .foregroundStyle(theme.accentColor)
          .padding(.horizontal, 16)
          .padding(.vertical, 6)
          .background(.white.opacity(0.08), in: Capsule())
          .accessibilityIdentifier("devpilot.smartBreak.overlay.breathCue")
      }
      VStack(spacing: 12) {
        GeometryReader { bar in
          ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.14))
            Capsule()
              .fill(theme.accentColor.opacity(0.78))
              .frame(width: bar.size.width * scheduledProgress)
          }
        }
        .frame(width: 240, height: 3)
        Text("放松眼睛  ·  调整坐姿  ·  适当活动")
          .font(.system(size: 12))
          .tracking(1)
          .foregroundStyle(.white.opacity(0.50))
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
      Image(systemName: "leaf.fill").font(.system(size: 22))
        .foregroundStyle(state.settings.overlayTheme.accentColor)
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
