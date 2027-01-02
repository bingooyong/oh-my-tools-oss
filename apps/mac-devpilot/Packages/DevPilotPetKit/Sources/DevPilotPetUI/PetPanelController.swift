import AppKit
import Combine
import DevPilotPetCore
import QuartzCore
import SwiftUI

/// Callbacks from the floating pet window to `PetStageCoordinator`.
@MainActor
public struct PetPanelActions {
  public var onTap: () -> Void
  public var onHoverChanged: (Bool) -> Void
  public var onDragFinished: (PetAnchorCorner, PetPoint, Bool?) -> Void
  public var onToggleMute: () -> Void
  public var onToggleMiniEdgePeek: () -> Void
  public var onToggleAutoHideAtEdge: () -> Void
  public var onPresentationHide: () -> Void
  public var onOpenSettings: () -> Void
  public var onDisablePet: () -> Void

  public init(
    onTap: @escaping () -> Void = {},
    onHoverChanged: @escaping (Bool) -> Void = { _ in },
    onDragFinished: @escaping (PetAnchorCorner, PetPoint, Bool?) -> Void = { _, _, _ in },
    onToggleMute: @escaping () -> Void = {},
    onToggleMiniEdgePeek: @escaping () -> Void = {},
    onToggleAutoHideAtEdge: @escaping () -> Void = {},
    onPresentationHide: @escaping () -> Void = {},
    onOpenSettings: @escaping () -> Void = {},
    onDisablePet: @escaping () -> Void = {}
  ) {
    self.onTap = onTap
    self.onHoverChanged = onHoverChanged
    self.onDragFinished = onDragFinished
    self.onToggleMute = onToggleMute
    self.onToggleMiniEdgePeek = onToggleMiniEdgePeek
    self.onToggleAutoHideAtEdge = onToggleAutoHideAtEdge
    self.onPresentationHide = onPresentationHide
    self.onOpenSettings = onOpenSettings
    self.onDisablePet = onDisablePet
  }
}

/// Transparent pixel-sprite view hosting `PetSpriteLayer`, badge pill, drag & hover tracking,
/// and a navigation/preferences-only context menu.
@MainActor
public final class PetStageView: NSView {
  public let spriteLayer = PetSpriteLayer()
  private let badgeContainer = CALayer()
  private let badgeTextLayer = CATextLayer()
  private var trackingArea: NSTrackingArea?
  private var dragStartScreenPoint: NSPoint?
  private var dragStartWindowOrigin: NSPoint?
  private var didMoveDuringDrag = false
  private var hoverExitTask: Task<Void, Never>?
  private var isContextMenuOpen = false

  public var actions = PetPanelActions()
  public var isMutedForMenu = false
  public var isMiniEdgePeekForMenu = false
  public var autoHideAtEdgeForDrag = true
  public var isCollapsedMiniOnLeftEdge = false
  public var miniHoverExitDelayNanoseconds: UInt64 = 180_000_000
  public var onDragStateChanged: ((Bool) -> Void)?
  /// Optional host navigation, leaving standalone PetKit independent of companion features.
  public var onOpenCompanion: (() -> Void)?

  public override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setupLayers()
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupLayers()
  }

  private func setupLayers() {
    wantsLayer = true
    guard let root = layer else { return }
    // Subtle 1% alpha hit backing ensures macOS WindowServer reliably delivers click/drag
    // events anywhere inside the pet frame (not just on opaque pixels between ears/limbs)
    // while remaining visually imperceptible.
    root.backgroundColor = NSColor(white: 0.5, alpha: 0.01).cgColor
    root.cornerRadius = 16
    root.isOpaque = false
    root.masksToBounds = false

    spriteLayer.shadowColor = NSColor.black.cgColor
    spriteLayer.shadowOpacity = 0.32
    spriteLayer.shadowRadius = 4
    spriteLayer.shadowOffset = CGSize(width: 0, height: -2)
    root.addSublayer(spriteLayer)

    badgeContainer.backgroundColor = NSColor.systemRed.cgColor
    badgeContainer.borderColor = NSColor(white: 0.08, alpha: 0.92).cgColor
    badgeContainer.borderWidth = 1.5
    badgeContainer.cornerRadius = 9
    badgeContainer.isHidden = true
    badgeContainer.actions = [
      "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "frame": NSNull(),
    ]

    badgeTextLayer.alignmentMode = .center
    badgeTextLayer.fontSize = 10
    badgeTextLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
    badgeTextLayer.foregroundColor = NSColor.white.cgColor
    badgeTextLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
    badgeTextLayer.actions = ["string": NSNull(), "bounds": NSNull(), "position": NSNull()]
    badgeContainer.addSublayer(badgeTextLayer)
    root.addSublayer(badgeContainer)
  }

  public override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let inset: CGFloat = 4
    spriteLayer.frame = bounds.insetBy(dx: inset, dy: inset)
    let badgeWidth: CGFloat = max(
      18, CGFloat((badgeTextLayer.string as? String)?.count ?? 1) * 7 + 10)
    // Place the numeric count badge at top-left (never overlapping top-right pixel props and
    // visible on the peeking sliver on the right edge), switching to top-right only while
    // collapsed on the left screen edge so the badge stays on-screen there too.
    let badgeX: CGFloat = isCollapsedMiniOnLeftEdge ? (bounds.maxX - badgeWidth - 2) : 2
    badgeContainer.frame = CGRect(
      x: badgeX,
      y: bounds.maxY - 20,
      width: badgeWidth,
      height: 18
    )
    badgeTextLayer.frame = CGRect(x: 0, y: 1, width: badgeWidth, height: 15)
    CATransaction.commit()
  }

  public func setBadgeCount(_ count: Int) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if count <= 0 {
      badgeContainer.isHidden = true
      badgeTextLayer.string = ""
    } else {
      badgeContainer.isHidden = false
      badgeTextLayer.string = count > 99 ? "99+" : "\(count)"
    }
    CATransaction.commit()
    needsLayout = true
  }

  public override func updateTrackingAreas() {
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
    super.updateTrackingAreas()
  }

  public func cancelPendingHoverExit() {
    hoverExitTask?.cancel()
    hoverExitTask = nil
  }

  public override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      cancelPendingHoverExit()
    }
  }

  public override func mouseEntered(with event: NSEvent) {
    cancelPendingHoverExit()
    actions.onHoverChanged(true)
  }

  public override func mouseExited(with event: NSEvent) {
    guard !isContextMenuOpen, dragStartScreenPoint == nil else { return }
    if isMiniEdgePeekForMenu {
      scheduleMiniHoverExitCheck()
    } else {
      cancelPendingHoverExit()
      actions.onHoverChanged(false)
    }
  }

  private func scheduleMiniHoverExitCheck() {
    cancelPendingHoverExit()
    let delay = miniHoverExitDelayNanoseconds
    hoverExitTask = Task { @MainActor [weak self] in
      if delay > 0 {
        try? await Task.sleep(nanoseconds: delay)
      }
      guard !Task.isCancelled, let self else { return }
      self.hoverExitTask = nil
      guard !self.isContextMenuOpen, self.dragStartScreenPoint == nil else { return }
      if let window = self.window,
        window.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
      {
        return
      }
      self.actions.onHoverChanged(false)
    }
  }

  public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  public override var mouseDownCanMoveWindow: Bool {
    false
  }

  public override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    cancelPendingHoverExit()
    let startScreenPoint = NSEvent.mouseLocation
    let startWindowOrigin = window.frame.origin
    dragStartScreenPoint = startScreenPoint
    dragStartWindowOrigin = startWindowOrigin
    didMoveDuringDrag = false
    onDragStateChanged?(true)

    var pushedClosedHand = false
    var trackingEnded = false

    // Synchronous AppKit event-tracking loop guarantees smooth dragging across monitors and
    // on the first press even while MacDevPilot is an inactive LSUIElement menu-bar app.
    window.trackEvents(
      matching: [.leftMouseDragged, .leftMouseUp],
      timeout: NSEvent.foreverDuration,
      mode: .eventTracking
    ) { [weak self] nextEvent, stop in
      guard let self, let nextEvent else {
        stop.pointee = true
        return
      }
      switch nextEvent.type {
      case .leftMouseDragged:
        let current = NSEvent.mouseLocation
        let dx = current.x - startScreenPoint.x
        let dy = current.y - startScreenPoint.y
        if !self.didMoveDuringDrag && hypot(dx, dy) >= 4 {
          self.didMoveDuringDrag = true
          NSCursor.closedHand.push()
          pushedClosedHand = true
        }
        if self.didMoveDuringDrag {
          let proposed = NSPoint(x: startWindowOrigin.x + dx, y: startWindowOrigin.y + dy)
          window.setFrameOrigin(proposed)
        }
      case .leftMouseUp:
        trackingEnded = true
        stop.pointee = true
      default:
        break
      }
    }

    let moved = didMoveDuringDrag
    didMoveDuringDrag = false
    dragStartScreenPoint = nil
    dragStartWindowOrigin = nil
    if pushedClosedHand {
      NSCursor.pop()
    }
    // Clear drag state BEFORE invoking onDragFinished so panel.apply() reconciles final origin.
    onDragStateChanged?(false)

    guard trackingEnded || moved else { return }
    if moved {
      let cursor = NSEvent.mouseLocation
      let targetScreen =
        NSScreen.screens.first(where: { $0.frame.contains(cursor) })
        ?? window.screen
        ?? NSScreen.main
      let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
      let dropped = PetPanelController.dropResult(
        window.frame.origin,
        panelSize: window.frame.size,
        in: visible,
        miniEdgePeek: isMiniEdgePeekForMenu,
        autoHideAtEdge: autoHideAtEdgeForDrag
      )
      window.setFrameOrigin(dropped.origin)
      let nextMiniOverride: Bool? = autoHideAtEdgeForDrag ? dropped.nextMiniEdgePeek : nil
      actions.onDragFinished(
        dropped.corner,
        PetPoint(x: dropped.origin.x, y: dropped.origin.y),
        nextMiniOverride
      )
    } else {
      actions.onTap()
    }
  }

  public override func rightMouseDown(with event: NSEvent) {
    let menu = makeContextMenu()
    isContextMenuOpen = true
    cancelPendingHoverExit()
    NSMenu.popUpContextMenu(menu, with: event, for: self)
    isContextMenuOpen = false
    if isMiniEdgePeekForMenu, let window,
      !window.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
    {
      scheduleMiniHoverExitCheck()
    }
  }

  /// Build the same menu for the desktop sprite or a host's shared avatar submenu.
  public func makeContextMenu() -> NSMenu {
    let menu = NSMenu(title: "DevPilot 桌宠")
    let statusItem = NSMenuItem(
      title: "查看桌宠状态…", action: #selector(handleOpenStatus), keyEquivalent: "")
    statusItem.target = self
    menu.addItem(statusItem)
    menu.addItem(.separator())
    let muteItem = NSMenuItem(
      title: isMutedForMenu ? "取消静音" : "静音（仅保留角标）",
      action: #selector(handleToggleMute),
      keyEquivalent: ""
    )
    muteItem.target = self
    menu.addItem(muteItem)

    let miniItem = NSMenuItem(
      title: isMiniEdgePeekForMenu ? "退出边缘微露模式" : "边缘微露 Mini 模式",
      action: #selector(handleToggleMini),
      keyEquivalent: ""
    )
    miniItem.target = self
    menu.addItem(miniItem)

    let autoHideItem = NSMenuItem(
      title: "拖到屏幕边缘自动隐藏",
      action: #selector(handleToggleAutoHideAtEdge),
      keyEquivalent: ""
    )
    autoHideItem.state = autoHideAtEdgeForDrag ? .on : .off
    autoHideItem.target = self
    menu.addItem(autoHideItem)

    let hideItem = NSMenuItem(
      title: "演示模式隐藏 30 分钟",
      action: #selector(handlePresentationHide),
      keyEquivalent: ""
    )
    hideItem.target = self
    menu.addItem(hideItem)

    menu.addItem(.separator())

    let settingsItem = NSMenuItem(
      title: "打开桌宠设置…",
      action: #selector(handleOpenSettings),
      keyEquivalent: ""
    )
    settingsItem.target = self
    menu.addItem(settingsItem)

    if onOpenCompanion != nil {
      let companionItem = NSMenuItem(
        title: "打开伴侣…", action: #selector(handleOpenCompanion), keyEquivalent: "")
      companionItem.target = self
      menu.addItem(companionItem)
    }

    let disableItem = NSMenuItem(
      title: "关闭桌宠",
      action: #selector(handleDisablePet),
      keyEquivalent: ""
    )
    disableItem.target = self
    menu.addItem(disableItem)

    return menu
  }

  @objc private func handleOpenStatus() { actions.onTap() }
  @objc private func handleOpenCompanion() { onOpenCompanion?() }
  @objc private func handleToggleMute() { actions.onToggleMute() }
  @objc private func handleToggleMini() { actions.onToggleMiniEdgePeek() }
  @objc private func handleToggleAutoHideAtEdge() { actions.onToggleAutoHideAtEdge() }
  @objc private func handlePresentationHide() { actions.onPresentationHide() }
  @objc private func handleOpenSettings() { actions.onOpenSettings() }
  @objc private func handleDisablePet() { actions.onDisablePet() }
}

/// Compile-time template speech bubble rendered strictly with `Text(verbatim:)`.
public struct PetBubbleView: View {
  public let content: PetBubbleContent

  public init(content: PetBubbleContent) {
    self.content = content
  }

  private var tagColor: Color {
    switch content.severity {
    case .info: .blue
    case .warning: .orange
    case .error: .red
    case .shield: .green
    }
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(verbatim: content.tag)
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(tagColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
        .foregroundStyle(tagColor)
      Text(verbatim: content.text)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
      Text(verbatim: content.navigationHint)
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .frame(maxWidth: 230, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    .overlay(
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
    )
    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
  }
}

public struct PetStageGeometry: Equatable, Sendable {
  public let panelSize: NSSize
  public let expandedFrame: NSRect
  public let collapsedFrame: NSRect
  public let visibleSliverWidth: CGFloat
  public let badgeFrame: NSRect
}

/// Borderless, transparent, non-activating floating `NSPanel` for the desktop pet + attached
/// click-through bubble overlay panel.
@MainActor
public final class PetPanelController: NSPanel {
  public static let screenMargin: CGFloat = 18
  /// Default visible sliver width at 3x scale exposing the full peeking head + waving hand (`x=0..16`).
  public static let miniPeekVisibleSliver: CGFloat = 55

  /// Computes the desktop panel size for a pack's cell dimensions and scale factor.
  /// Classic pixel packs (`<= 32px`) keep exact integer scaling; higher-resolution transcoded packs
  /// (e.g. `48x52` Codex pets) normalize against a 32pt base height preserving aspect ratio.
  public static func panelSize(for sourceSize: PetSize, scale: Int) -> NSSize {
    let clampedScale = CGFloat(max(2, min(4, scale)))
    let w = CGFloat(max(1, sourceSize.width))
    let h = CGFloat(max(1, sourceSize.height))
    let maxDim = max(w, h)
    if maxDim > 32 {
      let unit = 32.0 / maxDim
      return NSSize(
        width: (w * unit * clampedScale).rounded() + 8,
        height: (h * unit * clampedScale).rounded() + 8
      )
    }
    return NSSize(width: w * clampedScale + 8, height: h * clampedScale + 8)
  }

  /// Scale-proportional sliver width exposing the peeking head and waving hand (`x=0..16` + 4pt inset).
  public static func miniPeekSliverWidth(scale: Int, panelWidth: CGFloat? = nil) -> CGFloat {
    let clampedScale = max(2, min(4, scale))
    if let panelWidth {
      let contentWidth = max(16, panelWidth - 8)
      return min(panelWidth, max(20, (contentWidth * (17.0 / 32.0)).rounded() + 4))
    }
    return CGFloat(17 * clampedScale) + 4
  }

  /// Single source of truth for expanded/collapsed frames, visible sliver, and badge rect (`PET-MKT-V2`).
  public static func stageGeometry(
    preferences: PetPreferences,
    sourceSize: PetSize,
    in visible: NSRect
  ) -> PetStageGeometry {
    let size = panelSize(for: sourceSize, scale: preferences.scale)
    let sliver = miniPeekSliverWidth(scale: preferences.scale, panelWidth: size.width)
    let expandedOrigin = originForState(
      preferences: preferences, isHovered: true, forceExpanded: false, panelSize: size, in: visible)
    let collapsedOrigin = originForState(
      preferences: preferences, isHovered: false, forceExpanded: false, panelSize: size, in: visible
    )
    let badgeWidth: CGFloat = 18
    let badgeX: CGFloat =
      (preferences.miniEdgePeek && !preferences.anchorCorner.isRightEdge)
      ? (size.width - badgeWidth - 2)
      : 2
    let badgeRect = NSRect(x: badgeX, y: size.height - 20, width: badgeWidth, height: 18)
    return PetStageGeometry(
      panelSize: size,
      expandedFrame: NSRect(origin: expandedOrigin, size: size),
      collapsedFrame: NSRect(origin: collapsedOrigin, size: size),
      visibleSliverWidth: sliver,
      badgeFrame: badgeRect
    )
  }

  public let stageView: PetStageView
  private var bubblePanel: NSPanel?
  private var bubbleHostingView: NSHostingView<PetBubbleView>?
  private var screenCancellable: AnyCancellable?
  private var currentPreferences = PetPreferences()
  private var isDragging = false
  private var isHovered = false
  private var forceExpanded = false

  public init(contentRect: NSRect = NSRect(x: 0, y: 0, width: 104, height: 104)) {
    self.stageView = PetStageView(frame: NSRect(origin: .zero, size: contentRect.size))
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    hidesOnDeactivate = false
    animationBehavior = .none
    isMovableByWindowBackground = false
    becomesKeyOnlyIfNeeded = true
    contentView = stageView

    stageView.onDragStateChanged = { [weak self] dragging in
      self?.isDragging = dragging
      if dragging {
        self?.hideBubble()
      }
    }

    screenCancellable = NotificationCenter.default
      .publisher(for: NSApplication.didChangeScreenParametersNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        MainActor.assumeIsolated {
          self?.reposition(animated: false)
        }
      }
  }

  public func apply(
    preferences: PetPreferences,
    pack: PetPack?,
    state: PetState
  ) {
    currentPreferences = preferences
    isHovered = state.isHovered
    forceExpanded = state.phase == .needsApproval

    let isCollapsedMini = preferences.miniEdgePeek && !isHovered && !forceExpanded
    stageView.isMutedForMenu = state.isMuted
    stageView.isMiniEdgePeekForMenu = preferences.miniEdgePeek
    stageView.autoHideAtEdgeForDrag = preferences.autoHideAtEdge
    let collapsedOnLeft = isCollapsedMini && !preferences.anchorCorner.isRightEdge
    if stageView.isCollapsedMiniOnLeftEdge != collapsedOnLeft {
      stageView.isCollapsedMiniOnLeftEdge = collapsedOnLeft
      stageView.needsLayout = true
    }
    stageView.setBadgeCount(state.badgeCount)

    let sourceSize = pack?.manifest.sourceSize ?? PetSize(width: 32, height: 32)
    let targetSize = Self.panelSize(for: sourceSize, scale: preferences.scale)
    if frame.size != targetSize {
      setContentSize(targetSize)
    }

    if !isDragging {
      reposition(animated: false)
    }

    let shouldClickThrough =
      preferences.clickThroughWhenIdle
      && (state.phase == .idle || state.phase == .sleeping)
      && !isDragging
      && !isHovered
      && !preferences.miniEdgePeek
    setClickThrough(shouldClickThrough)

    if let bubble = state.bubble, !state.shouldHidePanel, !state.isMuted, !isCollapsedMini {
      showBubble(bubble.content)
    } else {
      hideBubble()
    }
  }

  public var isBubbleVisible: Bool {
    bubblePanel?.isVisible == true
  }

  public func setClickThrough(_ enabled: Bool) {
    ignoresMouseEvents = enabled
  }

  public func showBubble(_ content: PetBubbleContent) {
    let view = PetBubbleView(content: content)
    let host: NSHostingView<PetBubbleView>
    if let existing = bubbleHostingView {
      existing.rootView = view
      host = existing
    } else {
      host = NSHostingView(rootView: view)
      bubbleHostingView = host
    }
    let fitting = host.fittingSize
    let panelSize = NSSize(
      width: max(160, min(240, fitting.width)), height: max(48, fitting.height))

    let bp: NSPanel
    if let existing = bubblePanel {
      bp = existing
      bp.setContentSize(panelSize)
    } else {
      bp = NSPanel(
        contentRect: NSRect(origin: .zero, size: panelSize),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      bp.level = .floating
      bp.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      bp.isOpaque = false
      bp.backgroundColor = .clear
      bp.hasShadow = false
      bp.hidesOnDeactivate = false
      bp.animationBehavior = .none
      bp.ignoresMouseEvents = true
      bp.contentView = host
      bubblePanel = bp
    }

    let screenFrame =
      (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    var originX = frame.midX - panelSize.width / 2
    originX = min(max(screenFrame.minX + 8, originX), screenFrame.maxX - panelSize.width - 8)
    var originY = frame.maxY + 6
    if originY + panelSize.height > screenFrame.maxY - 8 {
      originY = max(screenFrame.minY + 8, frame.minY - panelSize.height - 6)
    }
    bp.setFrameOrigin(NSPoint(x: originX, y: originY))
    bp.orderFrontRegardless()
  }

  public func hideBubble() {
    bubblePanel?.orderOut(nil)
  }

  public func closeAll() {
    stageView.cancelPendingHoverExit()
    screenCancellable?.cancel()
    screenCancellable = nil
    bubblePanel?.orderOut(nil)
    bubblePanel?.close()
    bubblePanel = nil
    bubbleHostingView = nil
    stageView.spriteLayer.releaseImage()
    orderOut(nil)
    close()
  }

  public func reposition(animated: Bool) {
    let targetScreen: NSScreen?
    if let custom = currentPreferences.customOrigin {
      let center = NSPoint(
        x: CGFloat(custom.x) + frame.width / 2,
        y: CGFloat(custom.y) + frame.height / 2
      )
      targetScreen =
        NSScreen.screens.first(where: { $0.visibleFrame.contains(center) })
        ?? screen
        ?? NSScreen.main
    } else {
      targetScreen = screen ?? NSScreen.main
    }
    let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let finalOrigin = Self.originForState(
      preferences: currentPreferences,
      isHovered: isHovered,
      forceExpanded: forceExpanded,
      panelSize: frame.size,
      in: visible
    )

    if animated {
      animator().setFrameOrigin(finalOrigin)
    } else {
      setFrameOrigin(finalOrigin)
    }
  }

  /// Computes the window origin for normal and mini edge-peek states.
  ///
  /// In mini edge-peek mode, the expanded frame docks flush against the screen edge (0pt gap)
  /// so it is a strict geometric superset of the collapsed visible sliver. Expanding on hover
  /// therefore never pulls the window away from a cursor resting near the screen edge.
  public static func originForState(
    preferences: PetPreferences,
    isHovered: Bool,
    forceExpanded: Bool,
    panelSize: NSSize,
    in visible: NSRect
  ) -> NSPoint {
    let baseOrigin = resolvedOrigin(
      preferences: preferences,
      panelSize: panelSize,
      in: visible
    )
    guard preferences.miniEdgePeek else { return baseOrigin }

    var finalOrigin = baseOrigin
    let expanded = isHovered || forceExpanded
    if expanded {
      finalOrigin.x =
        preferences.anchorCorner.isRightEdge
        ? visible.maxX - panelSize.width
        : visible.minX
    } else {
      let sliver = miniPeekSliverWidth(scale: preferences.scale, panelWidth: panelSize.width)
      finalOrigin.x =
        preferences.anchorCorner.isRightEdge
        ? visible.maxX - sliver
        : visible.minX - panelSize.width + sliver
    }
    return finalOrigin
  }

  public static let minimumEdgeInset: CGFloat = 8
  public static let magneticSnapThreshold: CGFloat = 20
  public static let edgeAutoHideThreshold: CGFloat = 12
  public static let edgeAutoUnhideThreshold: CGFloat = 28

  public static func resolvedOrigin(
    preferences: PetPreferences,
    panelSize: NSSize,
    in visible: NSRect
  ) -> NSPoint {
    if let custom = preferences.customOrigin {
      let minX = visible.minX + minimumEdgeInset
      let maxX = max(minX, visible.maxX - panelSize.width - minimumEdgeInset)
      let minY = visible.minY + minimumEdgeInset
      let maxY = max(minY, visible.maxY - panelSize.height - minimumEdgeInset)
      let clampedX = min(max(minX, CGFloat(custom.x)), maxX)
      let clampedY = min(max(minY, CGFloat(custom.y)), maxY)
      return NSPoint(x: clampedX, y: clampedY)
    }
    let x =
      preferences.anchorCorner.isRightEdge
      ? visible.maxX - panelSize.width - screenMargin
      : visible.minX + screenMargin
    let y =
      preferences.anchorCorner.isTopEdge
      ? visible.maxY - panelSize.height - screenMargin
      : visible.minY + screenMargin
    return NSPoint(x: x, y: y)
  }

  /// Resolves the resting origin and edge auto-hide state after a user drag.
  /// - When `autoHideAtEdge == true`:
  ///   - Dropping with the panel touching the left/right screen edge (`<= 12pt`) automatically
  ///     enables edge-docked auto-hide (`nextMiniEdgePeek = true`) flush to that edge.
  ///   - Dragging inward past `28pt` from both edges automatically exits edge-hide
  ///     (`nextMiniEdgePeek = false`) and keeps the pet freely placed where dropped.
  /// - When `autoHideAtEdge == false`: `nextMiniEdgePeek` preserves `miniEdgePeek`.
  public static func dropResult(
    _ origin: NSPoint,
    panelSize: NSSize,
    in visible: NSRect,
    miniEdgePeek: Bool,
    autoHideAtEdge: Bool
  ) -> (corner: PetAnchorCorner, origin: NSPoint, nextMiniEdgePeek: Bool) {
    let centerX = origin.x + panelSize.width / 2
    let centerY = origin.y + panelSize.height / 2
    let isRight = centerX >= visible.midX
    let isTop = centerY >= visible.midY
    let corner: PetAnchorCorner
    switch (isRight, isTop) {
    case (true, false): corner = .bottomRight
    case (false, false): corner = .bottomLeft
    case (true, true): corner = .topRight
    case (false, true): corner = .topLeft
    }

    let minY = visible.minY + minimumEdgeInset
    let maxY = max(minY, visible.maxY - panelSize.height - minimumEdgeInset)
    let clampedY = min(max(minY, origin.y), maxY)

    var nextMini = miniEdgePeek
    if autoHideAtEdge {
      let touchesLeft = origin.x <= visible.minX + edgeAutoHideThreshold
      let touchesRight = origin.x + panelSize.width >= visible.maxX - edgeAutoHideThreshold
      let clearlyInward =
        origin.x > visible.minX + edgeAutoUnhideThreshold
        && origin.x + panelSize.width < visible.maxX - edgeAutoUnhideThreshold
      if touchesLeft || touchesRight {
        nextMini = true
      } else if clearlyInward {
        nextMini = false
      }
    }

    if nextMini {
      let edgeX = isRight ? visible.maxX - panelSize.width : visible.minX
      return (corner, NSPoint(x: edgeX, y: clampedY), true)
    }

    let minX = visible.minX + minimumEdgeInset
    let maxX = max(minX, visible.maxX - panelSize.width - minimumEdgeInset)
    var droppedX = min(max(minX, origin.x), maxX)
    let leftSnap = visible.minX + screenMargin
    let rightSnap = max(minX, visible.maxX - panelSize.width - screenMargin)
    if !autoHideAtEdge {
      if abs(droppedX - leftSnap) <= magneticSnapThreshold {
        droppedX = leftSnap
      } else if abs(droppedX - rightSnap) <= magneticSnapThreshold {
        droppedX = rightSnap
      }
    }
    return (corner, NSPoint(x: droppedX, y: clampedY), false)
  }

  public static func dropOrigin(
    _ origin: NSPoint,
    panelSize: NSSize,
    in visible: NSRect,
    miniEdgePeek: Bool
  ) -> (corner: PetAnchorCorner, origin: NSPoint) {
    let result = dropResult(
      origin,
      panelSize: panelSize,
      in: visible,
      miniEdgePeek: miniEdgePeek,
      autoHideAtEdge: false
    )
    return (result.corner, result.origin)
  }

  public static func snapOrigin(
    _ origin: NSPoint,
    panelSize: NSSize,
    in visible: NSRect
  ) -> (corner: PetAnchorCorner, origin: NSPoint) {
    let centerX = origin.x + panelSize.width / 2
    let centerY = origin.y + panelSize.height / 2
    let isRight = centerX >= visible.midX
    let isTop = centerY >= visible.midY
    let corner: PetAnchorCorner
    switch (isRight, isTop) {
    case (true, false): corner = .bottomRight
    case (false, false): corner = .bottomLeft
    case (true, true): corner = .topRight
    case (false, true): corner = .topLeft
    }
    let snappedX =
      isRight
      ? visible.maxX - panelSize.width - screenMargin
      : visible.minX + screenMargin
    let clampedY = min(
      max(visible.minY + screenMargin, origin.y),
      max(visible.minY + screenMargin, visible.maxY - panelSize.height - screenMargin)
    )
    return (corner, NSPoint(x: snappedX, y: clampedY))
  }
}
