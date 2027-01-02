import AppKit
import SwiftUI

/// MVP-06's native presentation only. The host enables this controller with `configure`,
/// supplies already-sanitized subtitles and suppression signals, and calls `shutdown` on exit.
/// No audio, persistence, screen capture, network, or PetKit dependency lives here.
@MainActor
final class CompanionAvatarController: NSObject, ObservableObject, NSWindowDelegate, NSMenuDelegate
{
  struct State: Equatable, Sendable {
    var isEnabled = false
    var requestedForm = "sciFiBreathingOrb"
    var form = "sciFiBreathingOrb"
    var isUnsupportedForm = false
    var size = 136.0
    var isWorking = false
    var isSuppressed = false
    var isVisible = false
    var isOccluded = false
    var isEdgeHidden = false
    var isAnimating = false
    var targetFramesPerSecond = 0
    var animationTickCount: UInt64 = 0
    var renderedFrameCount: UInt64 = 0
    var panelCount = 0
    var hasStatusItem = false
    var subtitlesEnabled = false
    var isSubtitleVisible = false
    var activeTimerCount = 0
    var reduceMotion = false
    var theme = "midnight"
  }

  /// Metadata only: no subtitle text is exposed in observable diagnostics.
  @Published private(set) var state = State()

  /// Wire to `PetCompanionBridge.reportCommandActivity(active:)` in the composition root.
  /// Boolean transitions only; switching away, suppression and shutdown release activity.
  var onPetActivity: ((Bool) -> Void)? {
    didSet {
      lastPetActivity = nil
      publishPetActivity()
    }
  }

  var onActivate: (() -> Void)?
  var onSuspend: (() -> Void)?
  /// Notify before mounting an avatar, and after unmounting on shutdown, so the host can
  /// synchronously transfer the desktop between this controller and its existing pet stage.
  var onPresentationOwnershipChanged: ((Bool, String) -> Void)?
  var petMenuProvider: (() -> NSMenu)?
  var onOpenPetSettings: (() -> Void)?
  var isPresentationSuppressed: Bool { state.isSuppressed || sleeping }
  private var lastOwnership: String?
  private var speaking = false
  // Audio callbacks update weights only. The existing display clock submits one pose per frame.
  func setLipSync(_ pose: CompanionLipSync) {
    guard speaking, state.isEnabled, !state.isSuppressed, !sleeping, !state.reduceMotion,
      !state.isEdgeHidden, orbIsVisible
    else { return }
    orbView?.lips = pose
  }

  private var thinking = false

  @objc private func activateAvatar() {
    guard state.isEnabled, !state.isSuppressed, !sleeping else { return }
    onActivate?()
  }

  func setSpeaking(_ value: Bool) {
    speaking = value
    orbView?.setSpeaking(value)
    updateActivity()
  }

  private var orbPanel: CompanionAvatarPanel?
  private var orbView: CompanionOrbView?
  private var subtitle: CompanionSubtitleOverlay?
  private var statusItem: NSStatusItem?
  private var frameTimer: Timer?
  private var subtitleTimer: Timer?
  private var clock: CompanionAvatarClock?
  private var idleDeadline: TimeInterval?
  private var lastPetActivity: Bool?
  private var observing = false
  private var appearanceObservation: NSKeyValueObservation?
  private var systemAsleep = false
  private var screenAsleep = false
  private var sessionInactive = false
  private var sleeping: Bool { systemAsleep || screenAsleep || sessionInactive }
  private var updatingPresentation = false
  private var appliedTheme: String?
  private var appliedContrast = false
  private var alwaysOnTop = true
  private var clickThrough = false
  private var maidStyle: CompanionSettingsModel.MaidStyle = .studio
  private var autoHideAtEdge = true
  private var edge: CompanionAvatarEdge?
  private var expandedOrigin: NSPoint?
  private var savedOrigin: NSPoint?
  private var phase = 0.0
  private var lastTickTime = 0.0
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    super.init()
  }

  /// `size` is the complete orb's width in points, matching the Settings 96/136/180/220pt choices.
  /// Unknown forms fail closed to a static native orb; `state.isUnsupportedForm` reports this.
  func configure(
    form: String, size: Double, alwaysOnTop: Bool, clickThrough: Bool,
    autoHideAtEdge: Bool, subtitles: Bool,
    maidStyle: CompanionSettingsModel.MaidStyle = .studio
  ) {
    let supported = ["sciFiBreathingOrb", "nativeMaid3D", "pixelPet", "minimalMenuBar"].contains(
      form)
    let resolved = supported ? form : "sciFiBreathingOrb"
    let changingForm =
      state.form != resolved
      || (resolved == "nativeMaid3D" && self.maidStyle != maidStyle)
    self.maidStyle = maidStyle
    if changingForm { unmountPresentation() }
    self.alwaysOnTop = alwaysOnTop
    self.clickThrough = clickThrough
    self.autoHideAtEdge = autoHideAtEdge
    state.isEnabled = true
    state.requestedForm = String(form.prefix(64))
    state.form = resolved
    state.isUnsupportedForm = !supported
    state.size = size.isFinite ? min(220, max(96, size)) : 136
    state.subtitlesEnabled = subtitles
    publishPresentationOwnership()
    if !subtitles || changingForm || resolved == "minimalMenuBar" {
      dismissSubtitle()
      subtitle = nil
    }
    installObservers()
    refreshAppearance()
    if clickThrough || !autoHideAtEdge { expandFromEdge(forgetEdge: true) }
    if resolved == "sciFiBreathingOrb" || resolved == "nativeMaid3D" { mountOrb() }
    refreshAppearance()
    if resolved == "minimalMenuBar", statusItem == nil {
      statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      statusItem?.button?.target = self
      statusItem?.button?.action = #selector(activateAvatar)
      statusItem?.button?.setAccessibilityIdentifier("companion.avatar.menuBar")
    }
    statusItem?.menu = makeContextMenu()
    refreshPresentation()
  }

  func setSuppressed(_ value: Bool) {
    guard state.isSuppressed != value else { return }
    state.isSuppressed = value
    if value {
      idleDeadline = nil
      dismissSubtitle()
    }
    refreshPresentation()
  }

  func activity(_ working: Bool) {
    thinking = working
    updateActivity()
  }

  private func updateActivity() {
    let working = thinking || speaking
    guard state.isEnabled, state.isWorking != working else { return }
    state.isWorking = working
    idleDeadline = working ? nil : ProcessInfo.processInfo.systemUptime + 10
    refreshPresentation()
  }

  /// A separately opted-in, non-activating overlay. The host must first run its trusted
  /// GatewayTextSanitizer; this bounded plain-text pass is additional display hardening.
  func showSubtitle(_ safeText: String) {
    guard state.isEnabled, state.subtitlesEnabled, !state.isSuppressed, !sleeping,
      state.form != "minimalMenuBar", !state.isEdgeHidden,
      orbPanel == nil || orbIsVisible
    else { return }
    let text = Self.displayText(safeText)
    guard !text.isEmpty else {
      dismissSubtitle()
      return
    }
    if subtitle == nil { subtitle = CompanionSubtitleOverlay() }
    subtitle?.show(text, anchor: orbPanel?.frame, alwaysOnTop: alwaysOnTop, theme: state.theme)
    subtitleTimer?.invalidate()
    let proxy = makeClock()
    let timer = Timer(
      timeInterval: 6, target: proxy, selector: #selector(CompanionAvatarClock.expire(_:)),
      userInfo: nil, repeats: false)
    subtitleTimer = timer
    RunLoop.main.add(timer, forMode: .common)
    updateDiagnostics()
  }

  /// Synchronous, idempotent and restartable through a subsequent `configure`.
  func shutdown() {
    unmountPresentation()
    NotificationCenter.default.removeObserver(self)
    if observing { NSWorkspace.shared.notificationCenter.removeObserver(self) }
    appearanceObservation?.invalidate()
    appearanceObservation = nil
    observing = false
    systemAsleep = false
    screenAsleep = false
    sessionInactive = false
    idleDeadline = nil
    state.isEnabled = false
    thinking = false
    speaking = false
    state.isWorking = false
    state.isSuppressed = false
    publishPresentationOwnership()
    publishPetActivity()
    clock = nil
    updateDiagnostics()
  }

  private var orbIsVisible: Bool {
    guard let panel = orbPanel else { return false }
    return panel.isVisible && !panel.isMiniaturized && panel.occlusionState.contains(.visible)
      && panel.contentView?.isHiddenOrHasHiddenAncestor == false
  }

  private func mountOrb() {
    if orbPanel == nil {
      let panel = CompanionAvatarPanel(size: state.size)
      let view = CompanionOrbView(frame: NSRect(x: 0, y: 0, width: state.size, height: state.size))
      if state.form == "nativeMaid3D" {
        view.mountMaid(speaking: speaking, style: maidStyle)
        panel.setAccessibilityLabel("伴侣 · 星璃 · " + maidStyle.title)
      }
      view.onPress = { [weak self] in self?.activateAvatar() }
      view.contextMenuProvider = { [weak self] in self?.makeContextMenu() ?? NSMenu() }
      view.onVisibilityChanged = { [weak self] in self?.refreshPresentation(allowShow: false) }
      view.onHover = { [weak self] inside in self?.hoverChanged(inside) }
      view.onDragFinished = { [weak self] in self?.finishDragging() }
      view.onDraw = { [weak self] in self?.recordDraw() }
      panel.contentView = view
      panel.delegate = self
      orbPanel = panel
      orbView = view
      appliedTheme = nil
      if let screen = NSScreen.main ?? NSScreen.screens.first {
        let frame = screen.visibleFrame
        panel.setFrameOrigin(
          savedOrigin ?? NSPoint(x: frame.maxX - state.size - 32, y: frame.minY + 48))
      }
    }
    guard let panel = orbPanel else { return }
    // Resizing a collapsed orb must first restore its on-screen anchor.
    if panel.frame.width != state.size { expandFromEdge(forgetEdge: true) }
    panel.setContentSize(NSSize(width: state.size, height: state.size))
    panel.level = alwaysOnTop ? .floating : .normal
    panel.ignoresMouseEvents = clickThrough
    clampToScreen()
  }

  private func unmountPresentation() {
    stopFrames()
    dismissSubtitle()
    subtitle = nil
    if let panel = orbPanel {
      savedOrigin = expandedOrigin ?? panel.frame.origin
      orbPanel = nil
      orbView = nil
      panel.delegate = nil
      panel.orderOut(nil)
      panel.close()
    }
    orbPanel = nil
    orbView = nil
    if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
    statusItem = nil
    edge = nil
    expandedOrigin = nil
    state.isEdgeHidden = false
  }

  private func refreshPresentation(allowShow: Bool = true) {
    guard !updatingPresentation else { return }
    updatingPresentation = true
    defer { updatingPresentation = false }
    publishPresentationOwnership()
    guard state.isEnabled else {
      stopFrames()
      updateDiagnostics()
      return
    }
    let suppressed = state.isSuppressed || sleeping
    if let panel = orbPanel {
      if suppressed {
        panel.orderOut(nil)
      } else if allowShow && !panel.isVisible && !panel.isMiniaturized {
        panel.orderFrontRegardless()
      }
    }
    // AppKit writes status-item visibility to defaults and posts synchronously, even for
    // an identical value. Equality gating prevents a UserDefaults-notification feedback loop.
    if let statusItem, statusItem.isVisible != !suppressed { statusItem.isVisible = !suppressed }
    let label = state.isWorking ? "伴侣 · 正在思考" : "伴侣 · 待命"
    if let button = statusItem?.button, button.toolTip != label {
      button.image = NSImage(
        systemSymbolName: state.isWorking ? "waveform" : "circle.hexagongrid",
        accessibilityDescription: label)
      button.image?.isTemplate = true
      button.toolTip = label
      button.setAccessibilityLabel(label)
    }
    orbView?.setPhase(working: state.isWorking, phase: phase, unsupported: state.isUnsupportedForm)
    let now = ProcessInfo.processInfo.systemUptime
    if let deadline = idleDeadline, now >= deadline { idleDeadline = nil }
    let animate =
      !suppressed && orbIsVisible && !state.isEdgeHidden && !state.reduceMotion
      && !state.isUnsupportedForm && orbView?.hasStill != true
      && (state.isWorking || (state.form != "nativeMaid3D" && idleDeadline != nil))
    if animate { startFrames() } else { stopFrames() }
    if suppressed || state.isEdgeHidden || (orbPanel != nil && !orbIsVisible) { dismissSubtitle() }
    publishPetActivity()
    updateDiagnostics()
  }

  private func makeClock() -> CompanionAvatarClock {
    if let clock { return clock }
    let value = CompanionAvatarClock()
    value.owner = self
    clock = value
    return value
  }

  private func startFrames() {
    guard frameTimer == nil else { return }
    lastTickTime = ProcessInfo.processInfo.systemUptime
    let timer = Timer(
      timeInterval: 1.0 / 30, target: makeClock(),
      selector: #selector(CompanionAvatarClock.frame(_:)), userInfo: nil, repeats: true)
    timer.tolerance = 0.008
    frameTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private func stopFrames() {
    frameTimer?.invalidate()
    frameTimer = nil
  }

  fileprivate func animationTick(_ timer: Timer) {
    guard timer === frameTimer else {
      timer.invalidate()
      return
    }
    let now = ProcessInfo.processInfo.systemUptime
    if !orbIsVisible || state.isSuppressed || sleeping || state.isEdgeHidden || state.reduceMotion
      || (!state.isWorking && (idleDeadline == nil || now >= (idleDeadline ?? 0)))
    {
      refreshPresentation(allowShow: false)
      return
    }
    phase = (phase + min(0.1, max(0, now - lastTickTime)) * (state.isWorking ? 1.2 : 0.45))
      .truncatingRemainder(dividingBy: .pi * 2)
    lastTickTime = now
    state.animationTickCount &+= 1
    orbView?.setPhase(working: state.isWorking, phase: phase, unsupported: state.isUnsupportedForm)
  }

  fileprivate func expireSubtitle(_ timer: Timer) {
    guard timer === subtitleTimer else {
      timer.invalidate()
      return
    }
    dismissSubtitle()
  }

  private func recordDraw() { state.renderedFrameCount &+= 1 }

  private func dismissSubtitle() {
    subtitleTimer?.invalidate()
    subtitleTimer = nil
    subtitle?.hide()
    updateDiagnostics()
  }

  private func publishPetActivity() {
    let active =
      state.isEnabled && state.form == "pixelPet" && state.isWorking
      && !state.isSuppressed && !sleeping
    guard active || lastPetActivity != nil || (state.isEnabled && state.form == "pixelPet") else {
      return
    }
    guard active != lastPetActivity else { return }
    lastPetActivity = active
    onPetActivity?(active)
  }

  private func publishPresentationOwnership() {
    let key = "\(state.isEnabled):\(state.form):\(isPresentationSuppressed)"
    guard key != lastOwnership else { return }
    lastOwnership = key
    onPresentationOwnershipChanged?(state.isEnabled, state.form)
  }

  func makeContextMenu() -> NSMenu {
    let menu = NSMenu(title: "伴侣")
    menu.delegate = self
    let conversation = NSMenuItem(
      title: "打开伴侣对话…", action: #selector(activateAvatar), keyEquivalent: "")
    conversation.target = self
    menu.addItem(conversation)
    if let petMenu = petMenuProvider?() {
      let pet = NSMenuItem(title: "桌宠", action: nil, keyEquivalent: "")
      pet.submenu = petMenu
      menu.addItem(pet)
    } else if onOpenPetSettings != nil {
      let settings = NSMenuItem(
        title: "打开桌宠设置…", action: #selector(openPetSettings), keyEquivalent: "")
      settings.target = self
      menu.addItem(settings)
    }
    return menu
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let updated = makeContextMenu()
    menu.removeAllItems()
    for item in updated.items {
      updated.removeItem(item)
      menu.addItem(item)
    }
  }

  @objc private func openPetSettings() { onOpenPetSettings?() }

  private func updateDiagnostics() {
    var next = state
    next.isVisible = (orbPanel?.isVisible ?? false) || (statusItem?.isVisible ?? false)
    next.isOccluded = orbPanel?.isVisible == true && !orbIsVisible
    next.isAnimating = frameTimer != nil
    next.targetFramesPerSecond = frameTimer == nil ? 0 : 30
    next.panelCount = (orbPanel == nil ? 0 : 1) + (subtitle == nil ? 0 : 1)
    next.hasStatusItem = statusItem != nil
    next.isSubtitleVisible = subtitle?.isVisible == true
    next.activeTimerCount = (frameTimer == nil ? 0 : 1) + (subtitleTimer == nil ? 0 : 1)
    if next != state { state = next }
  }

  private func installObservers() {
    guard !observing else { return }
    observing = true
    let center = NotificationCenter.default
    for name in [
      NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ] {
      center.addObserver(
        self, selector: #selector(windowVisibilityChanged(_:)), name: name, object: nil)
    }
    center.addObserver(
      self, selector: #selector(screenChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    center.addObserver(
      self, selector: #selector(defaultsChanged),
      name: UserDefaults.didChangeNotification, object: nil)
    appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
      MainActor.assumeIsolated { self?.appearanceChanged() }
    }
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.addObserver(
      self, selector: #selector(appearanceChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    for name in [
      NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
      NSWorkspace.sessionDidResignActiveNotification,
    ] {
      workspace.addObserver(
        self, selector: #selector(suspendPresentation(_:)), name: name, object: nil)
    }
    for name in [
      NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      workspace.addObserver(
        self, selector: #selector(resumePresentation(_:)), name: name, object: nil)
    }
  }

  @objc private func windowVisibilityChanged(_ note: Notification) {
    guard let panel = note.object as? NSWindow, panel === orbPanel else { return }
    refreshPresentation(allowShow: false)
  }

  @objc private func suspendPresentation(_ note: Notification) {
    switch note.name {
    case NSWorkspace.willSleepNotification: systemAsleep = true
    case NSWorkspace.screensDidSleepNotification: screenAsleep = true
    default: sessionInactive = true
    }
    idleDeadline = nil
    onSuspend?()
    refreshPresentation()
  }

  @objc private func resumePresentation(_ note: Notification) {
    switch note.name {
    case NSWorkspace.didWakeNotification: systemAsleep = false
    case NSWorkspace.screensDidWakeNotification: screenAsleep = false
    default: sessionInactive = false
    }
    refreshPresentation()
  }
  @objc private func appearanceChanged() {
    refreshAppearance()
    refreshPresentation()
  }

  // Defaults may be changed by a background actor. Selector observers run on the posting
  // thread, so this boundary explicitly returns to AppKit's main queue without a live task.
  @objc nonisolated private func defaultsChanged() {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.state.isEnabled else { return }
      self.appearanceChanged()
    }
  }
  @objc private func screenChanged() {
    expandFromEdge(forgetEdge: true)
    clampToScreen()
    if subtitle?.isVisible == true { dismissSubtitle() }
    refreshPresentation()
  }

  private func refreshAppearance() {
    let selection = defaults.string(forKey: "devpilot.appearance.v1.theme") ?? "midnight"
    let mode = defaults.string(forKey: "devpilot.appearance.v1.mode") ?? "system"
    let light =
      mode == "light"
      || (mode == "system"
        && NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
    state.theme =
      light
      ? "daylight" : (["midnight", "pine", "dusk"].contains(selection) ? selection : "midnight")
    state.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    if appliedTheme != state.theme || appliedContrast != contrast {
      orbView?.setPalette(CompanionAvatarPalette(theme: state.theme), increasedContrast: contrast)
      appliedTheme = orbView == nil ? nil : state.theme
      appliedContrast = contrast
    }
    subtitle?.setTheme(state.theme)
  }

  func windowDidMove(_ notification: Notification) {
    if subtitle?.isVisible == true { dismissSubtitle() }
  }

  private func finishDragging() {
    guard let panel = orbPanel else { return }
    state.isEdgeHidden = false
    edge = nil
    expandedOrigin = nil
    clampToScreen()
    savedOrigin = panel.frame.origin
    if autoHideAtEdge, !clickThrough, let screen = panel.screen {
      let area = screen.visibleFrame
      if panel.frame.minX <= area.minX + 12 {
        edge = .left
      } else if panel.frame.maxX >= area.maxX - 12 {
        edge = .right
      }
    }
    // Collapse after the pointer leaves, so dragging cannot strand the pointer off screen.
    refreshPresentation()
  }

  private func hoverChanged(_ inside: Bool) {
    if inside {
      expandFromEdge(forgetEdge: false)
    } else if autoHideAtEdge && !clickThrough {
      collapseToEdge()
    }
  }

  private func collapseToEdge() {
    guard let panel = orbPanel, let edge, !state.isEdgeHidden, let screen = panel.screen else {
      return
    }
    expandedOrigin = panel.frame.origin
    state.isEdgeHidden = true
    orbView?.setEdge(edge)
    let x =
      edge == .left
      ? screen.visibleFrame.minX - panel.frame.width + 24 : screen.visibleFrame.maxX - 24
    panel.setFrameOrigin(NSPoint(x: x, y: panel.frame.minY))
    refreshPresentation()
  }

  private func expandFromEdge(forgetEdge: Bool) {
    if state.isEdgeHidden, let origin = expandedOrigin { orbPanel?.setFrameOrigin(origin) }
    expandedOrigin = nil
    state.isEdgeHidden = false
    orbView?.setEdge(nil)
    if forgetEdge { edge = nil }
    refreshPresentation()
  }

  private func clampToScreen() {
    guard !state.isEdgeHidden, let panel = orbPanel,
      let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
    else { return }
    let area = screen.visibleFrame
    panel.setFrameOrigin(
      NSPoint(
        x: min(max(panel.frame.minX, area.minX), max(area.minX, area.maxX - panel.frame.width)),
        y: min(max(panel.frame.minY, area.minY), max(area.minY, area.maxY - panel.frame.height))))
  }

  /// Bounded terminal-escape state machine: CSI, OSC, DCS/SOS/PM/APC, C1 and bidi/zero-width.
  static func displayText(_ input: String) -> String {
    enum Escape { case text, escape, csi, string, stringEscape }
    var mode = Escape.text
    var output = String.UnicodeScalarView()
    let bounded = String(decoding: input.utf8.prefix(4_096), as: UTF8.self)
    for scalar in bounded.unicodeScalars {
      let value = scalar.value
      switch mode {
      case .escape:
        switch value {
        case 0x5B: mode = .csi
        case 0x5D, 0x50, 0x58, 0x5E, 0x5F: mode = .string
        case 0x20...0x2F: break
        default: mode = .text
        }
      case .csi:
        if (0x40...0x7E).contains(value) { mode = .text }
      case .string:
        if value == 0x07 || value == 0x9C {
          mode = .text
        } else if value == 0x1B {
          mode = .stringEscape
        }
      case .stringEscape:
        mode = value == 0x5C ? .text : .string
      case .text:
        if value == 0x1B {
          mode = .escape
        } else if value == 0x9B {
          mode = .csi
        } else if [0x90, 0x98, 0x9D, 0x9E, 0x9F].contains(value) {
          mode = .string
        } else if value == 0x0A || value == 0x09 {
          output.append(" ")
        } else if value >= 0x20 && !(0x7F...0x9F).contains(value)
          && !(0x200B...0x200F).contains(value) && !(0x202A...0x202E).contains(value)
          && !(0x2060...0x206F).contains(value) && value != 0xFEFF && value != 0x061C
        {
          output.append(scalar)
        }
      }
      if output.count >= 320 { break }
    }
    return String(output).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

private enum CompanionAvatarEdge { case left, right }

/// Weak timer target prevents the run loop from retaining a controller after its host releases it.
@MainActor
private final class CompanionAvatarClock: NSObject {
  weak var owner: CompanionAvatarController?
  @objc func frame(_ timer: Timer) {
    guard let owner else {
      timer.invalidate()
      return
    }
    owner.animationTick(timer)
  }
  @objc func expire(_ timer: Timer) {
    guard let owner else {
      timer.invalidate()
      return
    }
    owner.expireSubtitle(timer)
  }
}

@MainActor
private final class CompanionAvatarPanel: NSPanel {
  init(size: Double) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: size, height: size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    hidesOnDeactivate = false
    isFloatingPanel = true
    animationBehavior = .none
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    setAccessibilityIdentifier("companion.avatar.panel")
    setAccessibilityLabel("伴侣光团")
  }
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// Private token adapter keeps this file independently compilable. Exact palette/typography
/// values mirror DevPilotAppearance.swift and native/ui-design-system.md; no Settings chrome.
private struct CompanionAvatarPalette {
  let core: NSColor
  let aura: NSColor
  let thinking: NSColor
  let panel: NSColor
  let text: NSColor
  let isLight: Bool

  init(theme: String) {
    let values: (UInt32, UInt32, UInt32, UInt32, UInt32)
    switch theme {
    case "daylight": values = (0x2455CF, 0xC4D4FF, 0x007759, 0xFFFFFF, 0x19213A)
    case "pine": values = (0x64D6BE, 0x0D796D, 0x67E6AE, 0x172B30, 0xF0FBF9)
    case "dusk": values = (0xDAAFFB, 0x894BC9, 0x6CDDAD, 0x2B2336, 0xFBF3FF)
    default: values = (0xA3AEFF, 0x4B59DF, 0x50DBAE, 0x1D2131, 0xF2F5FF)
    }
    core = Self.color(values.0)
    aura = Self.color(values.1)
    thinking = Self.color(values.2)
    panel = Self.color(values.3)
    text = Self.color(values.4)
    isLight = theme == "daylight"
  }

  private static func color(_ hex: UInt32) -> NSColor {
    NSColor(
      srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
      blue: Double(hex & 255) / 255, alpha: 1)
  }
}

/// Entirely event-driven when settled. All gradients and the eight-band envelope are cached;
/// drawing uses the supplied graphics context, no blur, layer animation or display link.
@MainActor
private final class CompanionOrbView: NSView {
  var contextMenuProvider: (() -> NSMenu)?

  override func menu(for event: NSEvent) -> NSMenu? { contextMenuProvider?() }

  var onVisibilityChanged: (() -> Void)?
  var onHover: ((Bool) -> Void)?
  var onPress: (() -> Void)?
  var lips = CompanionLipSync.neutral
  private var maid: CompanionMaidView?
  private var still: NSImage?
  var hasStill: Bool { still != nil }
  private var speaking = false

  func mountMaid(speaking: Bool, style: CompanionSettingsModel.MaidStyle) {
    if let image = style.still {
      still = image
      setAccessibilityIdentifier("companion.avatar.portrait")
      needsDisplay = true
      return
    }
    let view = CompanionMaidView(
      frame: bounds, realistic: style != .cartoon, studio: style == .studio)
    view.autoresizingMask = [.width, .height]
    canTurn = style == .studio
    if canTurn {
      toolTip = "单击对话 · 拖动移位 · 按住 Option 左右拖动转头"
      setAccessibilityHelp("单击打开对话，拖动调整位置，按住 Option 左右拖动查看转头效果")
    }
    addSubview(view)
    maid = view
    setAccessibilityIdentifier("companion.avatar.maid")
    setSpeaking(speaking)
  }

  func setSpeaking(_ value: Bool) {
    speaking = value
    if !value { lips = .neutral }
    maid?.pose(working: working, phase: phase, speaking: value, lips: lips)
  }

  var onDragFinished: (() -> Void)?
  var onDraw: (() -> Void)?
  private var palette = CompanionAvatarPalette(theme: "midnight")
  private var gradients: [CGGradient] = []
  private let bands: [Double] = [0.32, 0.56, 0.76, 0.93, 0.89, 0.71, 0.51, 0.28]
  private let particles: [Double] = [0.2, 1.04, 2.3, 3.42, 4.67, 5.51]
  private var phase = 0.0
  private var working = false
  private var unsupported = false
  private var increasedContrast = false
  private var tracking: NSTrackingArea?
  private var dragStart: NSPoint?
  private var dragOrigin: NSPoint?
  private var canTurn = false
  private var turning = false
  private var dragMoved = false
  private var dockedEdge: CompanionAvatarEdge?

  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityHelp("单击打开对话，拖动调整位置")
    toolTip = "单击对话 · 拖动移位"
    setAccessibilityIdentifier("companion.avatar.orb")
    setAccessibilityLabel("伴侣 · 待命")
    setPalette(palette, increasedContrast: false)
  }
  required init?(coder: NSCoder) { nil }

  func setEdge(_ edge: CompanionAvatarEdge?) {
    guard dockedEdge != edge else { return }
    dockedEdge = edge
    setAccessibilityRole(.button)
    setAccessibilityLabel(edge == nil ? (working ? "伴侣 · 正在思考" : "伴侣 · 待命") : "伴侣已收起，展开")
    needsDisplay = true
  }

  override func accessibilityPerformPress() -> Bool {
    guard window?.ignoresMouseEvents == false else { return false }
    if dockedEdge != nil { onHover?(true) } else { onPress?() }
    return true
  }

  func setPalette(_ value: CompanionAvatarPalette, increasedContrast: Bool) {
    palette = value
    self.increasedContrast = increasedContrast
    let space = CGColorSpaceCreateDeviceRGB()
    gradients = [value.aura, value.core, value.thinking].compactMap { color in
      CGGradient(
        colorsSpace: space,
        colors: [
          color.withAlphaComponent(0.85).cgColor, color.withAlphaComponent(0.26).cgColor,
          color.withAlphaComponent(0).cgColor,
        ] as CFArray, locations: [0, 0.48, 1])
    }
    needsDisplay = true
  }

  func setPhase(working: Bool, phase: Double, unsupported: Bool) {
    guard self.working != working || self.phase != phase || self.unsupported != unsupported else {
      return
    }
    self.working = working
    self.phase = phase
    self.unsupported = unsupported
    maid?.pose(working: working, phase: phase, speaking: speaking, lips: lips)
    setAccessibilityLabel(unsupported ? "伴侣 · 此形态尚未开放" : (working ? "伴侣 · 正在思考" : "伴侣 · 待命"))
    needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let value = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    tracking = value
    addTrackingArea(value)
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    onVisibilityChanged?()
  }
  override func viewDidHide() {
    super.viewDidHide()
    onVisibilityChanged?()
  }
  override func viewDidUnhide() {
    super.viewDidUnhide()
    onVisibilityChanged?()
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    onVisibilityChanged?()
  }
  override func mouseEntered(with event: NSEvent) { onHover?(true) }
  override func mouseExited(with event: NSEvent) { if !dragMoved { onHover?(false) } }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    turning = canTurn && dockedEdge == nil && event.modifierFlags.contains(.option)
    dragStart = window?.convertPoint(toScreen: event.locationInWindow)
    dragOrigin = window?.frame.origin
    dragMoved = false
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start = dragStart, let origin = dragOrigin else { return }
    guard let point = window?.convertPoint(toScreen: event.locationInWindow),
      dragMoved || hypot(point.x - start.x, point.y - start.y) >= 4
    else { return }
    dragMoved = true
    if turning {
      maid?.pose(
        working: working, phase: phase, speaking: speaking, lips: lips,
        turn: (point.x - start.x) / max(1, bounds.width * 0.4))
      return
    }
    window?.setFrameOrigin(
      NSPoint(x: origin.x + point.x - start.x, y: origin.y + point.y - start.y))
  }
  override func mouseUp(with event: NSEvent) {
    if turning && dragMoved {
      maid?.pose(working: working, phase: phase, speaking: speaking, lips: lips, turn: 0)
    } else if dragMoved {
      onDragFinished?()
    } else if dragStart != nil, bounds.contains(convert(event.locationInWindow, from: nil)) {
      _ = accessibilityPerformPress()
    }
    turning = false
    dragStart = nil
    dragOrigin = nil
    dragMoved = false
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, gradients.count == 3 else { return }
    context.saveGState()
    defer {
      context.restoreGState()
      onDraw?()
    }
    context.clear(bounds)
    if maid != nil { return }
    if let still {
      let scale = min(bounds.width / still.size.width, bounds.height / still.size.height)
      let size = NSSize(width: still.size.width * scale, height: still.size.height * scale)
      let rect = NSRect(
        x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
        width: size.width, height: size.height)
      context.interpolationQuality = .high
      still.draw(in: rect)
      return
    }
    let side = min(bounds.width, bounds.height)
    context.translateBy(x: bounds.midX, y: bounds.midY)
    context.scaleBy(x: side, y: side)
    let origin = CGPoint.zero
    let pulse = 1 + sin(phase * 2) * (working ? 0.035 : 0.012)
    let ink = working ? palette.thinking : palette.core
    context.drawRadialGradient(
      gradients[0], startCenter: origin, startRadius: 0.02,
      endCenter: origin, endRadius: 0.49, options: [])
    // Opaque central well guarantees readable contours on arbitrary desktop backgrounds.
    context.setFillColor(palette.panel.cgColor)
    context.fillEllipse(in: CGRect(x: -0.245, y: -0.245, width: 0.49, height: 0.49))
    context.drawRadialGradient(
      gradients[working ? 2 : 1], startCenter: CGPoint(x: -0.035, y: 0.04),
      startRadius: 0, endCenter: origin, endRadius: 0.28 * pulse, options: [])
    context.setStrokeColor(ink.cgColor)
    context.setLineWidth((increasedContrast ? 1.8 : 1.2) / side)
    context.strokeEllipse(in: CGRect(x: -0.25, y: -0.25, width: 0.5, height: 0.5))
    // Two counter-rotating orbital arcs: working has open arcs and travelling satellites;
    // idle has a closed halo. State is distinguished by geometry as well as color.
    for orbit in 0..<2 {
      context.saveGState()
      context.rotate(by: orbit == 0 ? phase : -phase + 1.1)
      context.scaleBy(x: 1, y: orbit == 0 ? 0.56 : 0.72)
      context.setStrokeColor(palette.core.cgColor)
      context.setLineWidth((increasedContrast ? 1.7 : 1) / side)
      context.addArc(
        center: origin, radius: orbit == 0 ? 0.37 : 0.40,
        startAngle: working ? 0.35 : 0, endAngle: working ? 5.65 : .pi * 2, clockwise: false)
      context.strokePath()
      context.restoreGState()
    }
    context.setFillColor(palette.text.cgColor)
    for angle in particles {
      let t = angle + phase * 0.5
      let x = cos(t) * 0.37
      let y = sin(t) * 0.24
      context.fillEllipse(in: CGRect(x: x - 0.009, y: y - 0.009, width: 0.018, height: 0.018))
    }
    // Eight fixed energy envelopes: deterministic visual activity, never microphone sampling.
    context.setStrokeColor(palette.text.cgColor)
    context.setLineCap(.round)
    context.setLineWidth(max(1.6 / side, 0.012))
    for index in bands.indices {
      let x = (Double(index) - 3.5) * 0.031
      let energy = working ? 0.55 + 0.45 * sin(phase * 3 + Double(index) * 0.7) : 0.12
      let h = 0.012 + bands[index] * energy * 0.075
      context.move(to: CGPoint(x: x, y: -h))
      context.addLine(to: CGPoint(x: x, y: h))
    }
    context.strokePath()
    if unsupported {
      context.setLineWidth(2 / side)
      context.stroke(CGRect(x: -0.05, y: -0.055, width: 0.1, height: 0.08))
      context.addArc(
        center: CGPoint(x: 0, y: 0.025), radius: 0.035,
        startAngle: 0, endAngle: .pi, clockwise: false)
      context.strokePath()
    }
    if let dockedEdge {
      // A solid, high-contrast handle remains inside the visible 24pt screen-edge sliver.
      let x = dockedEdge == .left ? 0.5 - 16 / side : -0.5 + 6 / side
      let handle = CGRect(x: x, y: -16 / side, width: 10 / side, height: 32 / side)
      context.setFillColor(palette.panel.cgColor)
      context.fill(handle)
      context.setStrokeColor(palette.core.cgColor)
      context.setLineWidth(1.5 / side)
      context.stroke(handle)
      context.setFillColor(palette.text.cgColor)
      for offset in -1...1 {
        context.fillEllipse(
          in: CGRect(
            x: handle.midX - 1 / side, y: Double(offset) * 5 / side - 1 / side,
            width: 2 / side, height: 2 / side))
      }
    }
  }
}

/// Independent plain-text bubble. It never writes into the pet's static speech catalog.
@MainActor
private final class CompanionSubtitleOverlay {
  let panel: CompanionAvatarPanel
  private let label = NSTextField(wrappingLabelWithString: "")
  private let background = NSView()
  var isVisible: Bool { panel.isVisible }

  init() {
    panel = CompanionAvatarPanel(size: 1)
    panel.setAccessibilityIdentifier("companion.avatar.subtitle")
    panel.setAccessibilityLabel("伴侣字幕")
    panel.ignoresMouseEvents = true
    background.wantsLayer = true
    // body = 13pt regular and 13pt card radius from ui-design-system.md / DevPilotAppearance.
    background.layer?.cornerRadius = 13
    background.layer?.borderWidth = 1
    label.font = .systemFont(ofSize: 13, weight: .regular)
    label.maximumNumberOfLines = 4
    label.lineBreakMode = .byWordWrapping
    label.isSelectable = false
    label.setAccessibilityIdentifier("companion.avatar.subtitle.text")
    background.addSubview(label)
    panel.contentView = background
  }

  func setTheme(_ theme: String) {
    let palette = CompanionAvatarPalette(theme: theme)
    background.layer?.backgroundColor = palette.panel.cgColor
    background.layer?.borderColor = palette.core.cgColor
    label.textColor = palette.text
  }

  func show(_ text: String, anchor: NSRect?, alwaysOnTop: Bool, theme: String) {
    label.stringValue = text
    setTheme(theme)
    let screen =
      NSScreen.screens.first(where: { $0.visibleFrame.intersects(anchor ?? .zero) })
      ?? NSScreen.main ?? NSScreen.screens.first
    guard let screen else { return }
    let area = screen.visibleFrame
    let width = min(320, area.width - 24)
    label.preferredMaxLayoutWidth = width - 36
    let textHeight = (text as NSString).boundingRect(
      with: NSSize(width: width - 36, height: 72),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: label.font ?? NSFont.systemFont(ofSize: 13)]
    ).height
    let height = min(104, max(52, ceil(textHeight) + 28))
    let reference =
      anchor ?? NSRect(x: area.maxX - width - 24, y: area.minY + 40, width: width, height: 0)
    let x = min(max(reference.midX - width / 2, area.minX + 8), area.maxX - width - 8)
    let above = reference.maxY + 8
    let y =
      above + height <= area.maxY - 8 ? above : max(area.minY + 8, reference.minY - height - 8)
    panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: false)
    label.frame = NSRect(x: 18, y: 14, width: width - 36, height: height - 28)
    panel.level = alwaysOnTop ? .floating : .normal
    panel.orderFrontRegardless()
  }

  func hide() {
    panel.orderOut(nil)
    label.stringValue = ""
  }
}
