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
        let verticalFraction: Double =
          isManualScreensaver
          ? 0.34 + 0.14 * Double(i)
          : 0.58 - 0.20 * progress + 0.09 * Double(i)
        let yBase = CGFloat(verticalFraction) * h
        let amp = CGFloat(amps[i]) * h
        let freq = freqs[i]
        let period = periods[i]
        let phase = phases[i]
        var pts: [CGPoint] = []
        pts.reserveCapacity(samples)
        for n in 0..<samples {
          let u = Double(n) / Double(samples - 1)
          let x = w * CGFloat(u)
          let firstAngle = 2.0 * Double.pi * freq * u + 2.0 * Double.pi * st / period + phase
          let secondAngle = 4.0 * Double.pi * freq * u - 1.2 * Double.pi * st / period
          let wave = CGFloat(sin(firstAngle) + 0.45 * sin(secondAngle))
          let y = yBase + amp * wave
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
        let gradient = Gradient(stops: [
          .init(color: c.opacity(peakAlpha), location: 0.0),
          .init(color: c.opacity(peakAlpha * 0.24), location: 0.45),
          .init(color: .clear, location: 1.0),
        ])
        let gradientTop = CGPoint(x: w * 0.5, y: max(0, yBase - amp * 1.6))
        let gradientBottom = CGPoint(x: w * 0.5, y: h)
        let shading = GraphicsContext.Shading.linearGradient(
          gradient, startPoint: gradientTop, endPoint: gradientBottom
        )
        layerCtx.fill(path, with: shading)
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

enum SmartBreakRestScene: String, CaseIterable, Identifiable {
  case screenRest, timedBreak, dim

  var id: Self { self }

  var title: String {
    switch self {
    case .screenRest: "前台屏保"
    case .timedBreak: "定时休息"
    case .dim: "低亮时钟"
    }
  }

  var subtitle: String {
    switch self {
    case .screenRest: "时钟与已静默时长"
    case .timedBreak: "剩余时长与进度"
    case .dim: "暗色背景与本地时间"
    }
  }

  var symbol: String {
    switch self {
    case .screenRest: "display"
    case .timedBreak: "leaf"
    case .dim: "moon"
    }
  }
}

enum SmartBreakRestAppearanceKey {
  static let date = "devpilot.smartBreak.appearance.v1.date"
  static let elapsed = "devpilot.smartBreak.appearance.v1.elapsed"
  static let footer = "devpilot.smartBreak.appearance.v1.footer"
  static let dim = "devpilot.smartBreak.appearance.v1.dim"
  static let background = "devpilot.smartBreak.appearance.v1.background"
}

enum SmartBreakRestBackground: String {
  case automatic, lake, ambient

  static let legacyDefault: Self = .ambient

  func usesAmbientTheme(_ theme: SmartBreakOverlayTheme) -> Bool {
    switch self {
    case .automatic: theme != .breathingHalo
    case .lake: false
    case .ambient: true
    }
  }
}

struct SmartBreakRestScreen: View {
  let scene: SmartBreakRestScene
  let snapshot: SmartBreakSnapshot
  let settings: SmartBreakSettings
  let date: Date
  var showDate = true
  var showElapsed = true
  var showFooter = true
  var ambient = false
  var animationElapsed: TimeInterval = 0
  var animate = false
  var exitHint: String?
  var escapePrompt: String?
  var decorates = true

  private var timed: Bool { scene == .timedBreak }
  private var dim: Bool { scene == .dim }
  private var ink: Color { Self.rgb(dim ? 0x8EAFA7 : 0xEFF9F3) }
  private var secondaryInk: Color { Self.rgb(dim ? 0x6C8B84 : 0xBDD6CF) }
  private var mint: Color { Self.rgb(0x91DDC6) }
  private var duration: TimeInterval {
    snapshot.elapsedBreakSeconds + snapshot.remainingBreakSeconds
  }

  private static func rgb(_ hex: UInt32) -> Color {
    Color(
      red: Double((hex >> 16) & 255) / 255,
      green: Double((hex >> 8) & 255) / 255,
      blue: Double(hex & 255) / 255)
  }

  static func remainingFraction(remaining: TimeInterval, elapsed: TimeInterval) -> CGFloat {
    let total = remaining + elapsed
    guard remaining.isFinite, elapsed.isFinite, total.isFinite, total > 0 else { return 0 }
    return CGFloat(min(1, max(0, remaining / total)))
  }

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      let scale = min(size.width / 550, size.height / 810)
      let centerY = size.height * (timed ? 367 : dim ? 390 : 341) / 810
      let offset = burnInOffset(scale: scale)
      let x = size.width / 2 + offset.width
      ZStack {
        background(in: size)
          .accessibilityHidden(true)
        if !dim {
          Label(scene.title, systemImage: scene.symbol)
            .font(.system(size: 14 * scale))
            .tracking(3 * scale)
            .foregroundStyle(secondaryInk)
            .position(x: x, y: size.height * 61 / 810)
        }

        if timed {
          timedContent(at: CGPoint(x: x, y: centerY + offset.height), in: size, scale: scale)
        } else {
          clockContent(at: CGPoint(x: x, y: centerY + offset.height), scale: scale)
        }

        footer(scale: scale)
          .frame(maxWidth: size.width - 16)
          .position(x: size.width / 2, y: size.height * (timed ? 738 : 745) / 810)
      }
      .clipped()
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.smartBreak.overlay")
  }

  @ViewBuilder
  private func background(in size: CGSize) -> some View {
    if dim {
      ZStack {
        Self.rgb(0x050A0C)
        let scale = min(size.width / 550, size.height / 810)
        RadialGradient(
          colors: [Self.rgb(0x24514A).opacity(0.23), .clear],
          center: .center, startRadius: 0, endRadius: 430 * scale
        )
        .frame(width: 860 * scale, height: 860 * scale)
        .scaleEffect(x: 522.0 / 430, y: 1)
        .position(x: size.width / 2, y: size.height * 395 / 810)
        Circle()
          .stroke(Self.rgb(0x75938D).opacity(0.07), lineWidth: 0.9 * scale)
          .frame(width: 464 * scale, height: 464 * scale)
          .position(x: size.width / 2, y: size.height * 394 / 810)
      }
    } else if ambient {
      SmartBreakAmbientCanvas(
        theme: settings.overlayTheme, isManualScreensaver: !timed, elapsed: animationElapsed,
        progress: 1 - Double(remainingFraction), reducedMotion: !animate)
    } else {
      ZStack {
        Self.rgb(0x050A0C)
        Image("StillLake")
          .resizable()
          .scaledToFill()
          .frame(width: size.width, height: size.height)
          .clipped()
        if timed { Self.rgb(0x000B11).opacity(0.32) }
      }
    }
  }

  private func clockContent(at center: CGPoint, scale: CGFloat) -> some View {
    let calendar = Calendar(identifier: .gregorian)
    let day = calendar.component(.day, from: date)
    let month = calendar.component(.month, from: date)
    let weekday = date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "zh_CN")))
    let localDate = "\(month) 月 \(day) 日     \(weekday)"
    let clock = date.formatted(
      .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(
        Locale(identifier: "en_GB")))
    return ZStack {
      if showDate {
        Text(localDate)
          .font(.system(size: (dim ? 15 : 18) * scale))
          .tracking(2 * scale)
          .foregroundStyle(secondaryInk)
          .position(x: center.x, y: center.y - (dim ? 79 : 110) * scale)
      }
      RestScreenDigits(value: clock, scale: (dim ? 0.78 : 1.03) * scale, ink: ink)
        .accessibilityLabel("当前时间 \(clock)")
        .accessibilityIdentifier("devpilot.smartBreak.overlay.wallClock")
        .position(center)
      if dim {
        Text("前台屏保")
          .font(.system(size: 13 * scale)).tracking(3 * scale)
          .foregroundStyle(secondaryInk)
          .position(x: center.x, y: center.y + 91 * scale)
      } else if showElapsed {
        Label("已静默  \(SmartBreakTime.clock(snapshot.elapsedBreakSeconds))", systemImage: "moon")
          .font(.system(size: 16 * scale)).monospacedDigit()
          .tracking(scale)
          .foregroundStyle(secondaryInk)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.elapsed")
          .position(x: center.x, y: center.y + 110 * scale)
      }
    }
  }

  private func timedContent(at center: CGPoint, in size: CGSize, scale: CGFloat) -> some View {
    let radius = min(size.width, size.height) * 181 / 810
    let time = SmartBreakTime.clock(snapshot.remainingBreakSeconds)
    let angle = Double(remainingFraction) * .pi * 2 - .pi / 2
    let displayedMinutes =
      duration.isFinite && duration > 0
      ? Int(min(1440, (duration / 60).rounded())) : settings.breakDurationMinutes
    return ZStack {
      if !ambient {
        RadialGradient(
          colors: [Self.rgb(0x427E78).opacity(0.15), .clear],
          center: .center, startRadius: 0, endRadius: 300 * scale
        )
        .frame(width: 600 * scale, height: 600 * scale)
        .position(center)
        .accessibilityHidden(true)
      }
      Circle()
        .stroke(secondaryInk.opacity(0.25), lineWidth: 2 * scale)
        .frame(width: radius * 2, height: radius * 2)
        .position(center)
        .accessibilityHidden(true)
      if remainingFraction > 0 {
        Circle()
          .trim(from: 0, to: remainingFraction)
          .stroke(mint.opacity(0.86), style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .frame(width: radius * 2, height: radius * 2)
          .position(center)
          .accessibilityHidden(true)
        ZStack {
          RadialGradient(
            colors: [mint.opacity(0.65), .clear], center: .center, startRadius: 0,
            endRadius: 19 * scale)
          Circle().fill(ink).frame(width: 11 * scale, height: 11 * scale)
        }
        .frame(width: 38 * scale, height: 38 * scale)
        .position(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        .accessibilityHidden(true)
      }
      if settings.showCountdown {
        Text("剩余休息时间")
          .font(.system(size: 16 * scale)).tracking(2 * scale)
          .foregroundStyle(secondaryInk)
          .position(x: center.x, y: center.y - 79 * scale)
        RestScreenDigits(
          value: time, scale: 0.683 * scale, ink: ink, maxWidth: radius * 2 - 12 * scale
        )
        .accessibilityLabel("休息剩余 \(time)")
        .accessibilityIdentifier("devpilot.smartBreak.overlay.countdown")
        .position(center)
        Text("共 \(displayedMinutes) 分钟")
          .font(.system(size: 15 * scale)).tracking(scale)
          .foregroundStyle(secondaryInk)
          .position(x: center.x, y: center.y + 80 * scale)
      } else {
        Text("给自己一段安静的时间")
          .font(.system(size: 24 * scale, weight: .light))
          .foregroundStyle(ink)
          .position(center)
      }
      if ambient && settings.overlayTheme == .breathingHalo && animate {
        let cue = SmartBreakOverlayTheme.breathingCue(at: animationElapsed)
        Text("\(cue.label) · \(cue.remaining)s")
          .font(.system(size: 13 * scale, weight: .medium)).monospacedDigit()
          .foregroundStyle(mint)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.breathCue")
          .position(x: center.x, y: center.y + radius * 0.73)
      }
    }
  }

  private var remainingFraction: CGFloat {
    Self.remainingFraction(
      remaining: snapshot.remainingBreakSeconds, elapsed: snapshot.elapsedBreakSeconds)
  }

  private func footer(scale: CGFloat) -> some View {
    VStack(spacing: 8 * scale) {
      if let escapePrompt {
        Text(escapePrompt)
          .font(.system(size: 12 * scale, weight: .medium))
          .foregroundStyle(ink)
          .padding(.horizontal, 14 * scale)
          .padding(.vertical, 6 * scale)
          .background(.black.opacity(0.45), in: Capsule())
          .accessibilityIdentifier("devpilot.smartBreak.overlay.escapePrompt")
      } else if showFooter && !dim {
        Text(timed ? "放松肩膀，看看远处" : "后台任务继续运行")
          .font(.system(size: (timed ? 16 : 14) * scale))
          .tracking(3 * scale)
          .foregroundStyle(secondaryInk)
          .accessibilityIdentifier(
            timed
              ? "devpilot.smartBreak.overlay.footer" : "devpilot.smartBreak.overlay.backgroundTasks"
          )
      }
      if let exitHint {
        Text(exitHint)
          .font(.system(size: 12 * scale))
          .foregroundStyle(secondaryInk.opacity(0.82))
          .multilineTextAlignment(.center)
          .accessibilityIdentifier("devpilot.smartBreak.overlay.footer")
      }
    }
  }

  private func burnInOffset(scale: CGFloat) -> CGSize {
    guard decorates else { return .zero }
    if animate {
      return CGSize(
        width: sin(animationElapsed / 180) * 8 * scale,
        height: cos(animationElapsed / 240) * 5 * scale)
    }
    let elapsed = snapshot.elapsedBreakSeconds
    guard elapsed.isFinite, elapsed >= 0 else { return .zero }
    let step =
      (CGFloat((elapsed / 60).truncatingRemainder(dividingBy: 3).rounded(.down)) - 1) * 6 * scale
    return CGSize(width: step, height: step / 2)
  }
}

private struct RestScreenDigits: View {
  let value: String
  let scale: CGFloat
  let ink: Color
  var maxWidth: CGFloat? = nil

  private static let digitAdvance: CGFloat = 88
  private static let separatorAdvance: CGFloat = 38
  private static let glyphHeight: CGFloat = 102

  var body: some View {
    let width = value.reduce(CGFloat.zero) { width, character in
      width + (character == ":" ? Self.separatorAdvance : Self.digitAdvance)
    }
    let drawingScale = min(scale, (maxWidth ?? width * scale) / max(1, width))
    Canvas { context, _ in
      var context = context
      context.scaleBy(x: drawingScale, y: drawingScale)
      for character in value {
        if character == ":" {
          for centerY: CGFloat in [33, 70] {
            context.fill(
              Path(ellipseIn: CGRect(x: 14.1, y: centerY - 4.9, width: 9.8, height: 9.8)),
              with: .color(ink))
          }
          context.translateBy(x: Self.separatorAdvance, y: 0)
        } else if let digit = character.wholeNumberValue, Self.outlines.indices.contains(digit) {
          let outline = Self.outlines[digit].offsetBy(dx: 8, dy: 0)
          context.stroke(
            outline, with: .color(ink),
            style: StrokeStyle(lineWidth: 6.3, lineCap: .round, lineJoin: .round))
          context.translateBy(x: Self.digitAdvance, y: 0)
        }
      }
    }
    .frame(width: width * drawingScale, height: Self.glyphHeight * drawingScale)
    .accessibilityElement(children: .ignore)
  }

  // The ten digit outlines share the coordinate system of the supplied R01–R03 vectors.
  private static let outlines: [Path] = [
    outline {
      $0.move(36, 3)
      $0.curve(4, 51, 14, 3, 4, 20)
      $0.curve(36, 99, 4, 82, 14, 99)
      $0.curve(68, 51, 58, 99, 68, 82)
      $0.curve(36, 3, 68, 20, 58, 3)
      $0.path.closeSubpath()
    },
    outline {
      $0.move(13, 20)
      $0.line(38, 4)
      $0.line(38, 98)
    },
    outline {
      $0.move(6, 29)
      $0.curve(36, 3, 8, 11, 20, 3)
      $0.curve(65, 29, 53, 3, 65, 13)
      $0.curve(47, 59, 65, 41, 58, 49)
      $0.line(6, 97)
      $0.line(68, 97)
    },
    outline {
      $0.move(7, 26)
      $0.curve(36, 3, 10, 11, 21, 3)
      $0.curve(64, 26, 53, 3, 64, 12)
      $0.curve(39, 49, 64, 40, 55, 48)
      $0.line(29, 49)
      $0.move(39, 49)
      $0.curve(67, 74, 57, 49, 67, 59)
      $0.curve(36, 99, 67, 89, 54, 99)
      $0.curve(5, 76, 20, 99, 8, 91)
    },
    outline {
      $0.move(54, 98)
      $0.line(54, 4)
      $0.line(50, 4)
      $0.line(3, 68)
      $0.line(3, 70)
      $0.line(71, 70)
    },
    outline {
      $0.move(64, 5)
      $0.line(13, 5)
      $0.line(9, 49)
      $0.curve(36, 38, 14, 42, 24, 38)
      $0.curve(67, 68, 54, 38, 67, 50)
      $0.curve(35, 99, 67, 86, 53, 99)
      $0.curve(5, 77, 19, 99, 8, 90)
    },
    outline {
      $0.move(64, 24)
      $0.curve(36, 3, 59, 8, 48, 3)
      $0.curve(5, 54, 13, 3, 5, 24)
      $0.path.addQuadCurve(to: CGPoint(x: 37, y: 99), control: CGPoint(x: 5, y: 99))
      $0.curve(67, 68, 54, 99, 67, 87)
      $0.curve(38, 38, 67, 50, 55, 38)
      $0.curve(6, 68, 20, 38, 7, 50)
    },
    outline {
      $0.move(4, 5)
      $0.line(68, 5)
      $0.line(24, 98)
    },
    outline {
      $0.move(36, 49)
      $0.curve(5, 74, 18, 49, 5, 58)
      $0.curve(36, 99, 5, 90, 18, 99)
      $0.curve(67, 74, 54, 99, 67, 90)
      $0.curve(36, 49, 67, 58, 54, 49)
      $0.curve(9, 26, 18, 49, 9, 40)
      $0.curve(36, 3, 9, 12, 20, 3)
      $0.curve(63, 26, 52, 3, 63, 12)
      $0.curve(36, 49, 63, 40, 54, 49)
      $0.path.closeSubpath()
    },
    outline {
      $0.move(8, 78)
      $0.curve(36, 99, 12, 92, 23, 99)
      $0.curve(67, 48, 58, 99, 67, 80)
      $0.path.addQuadCurve(to: CGPoint(x: 35, y: 3), control: CGPoint(x: 67, y: 3))
      $0.curve(5, 34, 17, 3, 5, 16)
      $0.curve(34, 64, 5, 52, 17, 64)
      $0.curve(66, 36, 52, 64, 65, 53)
    },
  ]

  private static func outline(_ draw: (inout Outline) -> Void) -> Path {
    var outline = Outline()
    draw(&outline)
    return outline.path
  }

  private struct Outline {
    var path = Path()

    mutating func move(_ x: CGFloat, _ y: CGFloat) {
      path.move(to: CGPoint(x: x, y: y))
    }

    mutating func line(_ x: CGFloat, _ y: CGFloat) {
      path.addLine(to: CGPoint(x: x, y: y))
    }

    mutating func curve(
      _ x: CGFloat, _ y: CGFloat,
      _ firstX: CGFloat, _ firstY: CGFloat, _ secondX: CGFloat, _ secondY: CGFloat
    ) {
      path.addCurve(
        to: CGPoint(x: x, y: y), control1: CGPoint(x: firstX, y: firstY),
        control2: CGPoint(x: secondX, y: secondY))
    }
  }
}

private struct BreakOverlayView: View {
  @ObservedObject var state: BreakOverlayState
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
  @AppStorage(SmartBreakRestAppearanceKey.date) private var showDate = true
  @AppStorage(SmartBreakRestAppearanceKey.elapsed) private var showElapsed = true
  @AppStorage(SmartBreakRestAppearanceKey.footer) private var showFooter = true
  @AppStorage(SmartBreakRestAppearanceKey.dim) private var dim = false
  @AppStorage(SmartBreakRestAppearanceKey.background) private var background =
    SmartBreakRestBackground.legacyDefault

  private var isManual: Bool { state.snapshot.sessionKind == .manualScreensaver }

  private var scene: SmartBreakRestScene {
    isManual ? (dim ? .dim : .screenRest) : .timedBreak
  }

  private var exitHint: String? {
    guard isManual else { return nil }
    if state.settings.shortcutEnabled {
      return "按 \(state.settings.shortcut.displayTitle) 恢复桌面"
    }
    return "在菜单栏退出前台屏保，或连按两次 Esc"
  }

  var body: some View {
    let ambient = scene != .dim && background.usesAmbientTheme(state.settings.overlayTheme)
    let animate =
      ambient && state.isVisible && state.settings.ambientAnimationEnabled
      && !accessibilityReduceMotion
    TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !animate)) { timeline in
      SmartBreakRestScreen(
        scene: scene, snapshot: state.snapshot, settings: state.settings, date: Date(),
        showDate: showDate, showElapsed: showElapsed, showFooter: showFooter,
        ambient: ambient,
        animationElapsed: max(0, timeline.date.timeIntervalSince(state.sessionAnchorDate)),
        animate: animate, exitHint: exitHint, escapePrompt: state.escapePrompt
      )
      .ignoresSafeArea()
    }
    .preferredColorScheme(.dark)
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
