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
  public var onDragFinished: (PetAnchorCorner, PetPoint) -> Void
  public var onToggleMute: () -> Void
  public var onToggleMiniEdgePeek: () -> Void
  public var onPresentationHide: () -> Void
  public var onOpenSettings: () -> Void
  public var onDisablePet: () -> Void

  public init(
    onTap: @escaping () -> Void = {},
    onHoverChanged: @escaping (Bool) -> Void = { _ in },
    onDragFinished: @escaping (PetAnchorCorner, PetPoint) -> Void = { _, _ in },
    onToggleMute: @escaping () -> Void = {},
    onToggleMiniEdgePeek: @escaping () -> Void = {},
    onPresentationHide: @escaping () -> Void = {},
    onOpenSettings: @escaping () -> Void = {},
    onDisablePet: @escaping () -> Void = {}
  ) {
    self.onTap = onTap
    self.onHoverChanged = onHoverChanged
    self.onDragFinished = onDragFinished
    self.onToggleMute = onToggleMute
    self.onToggleMiniEdgePeek = onToggleMiniEdgePeek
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
  public var miniHoverExitDelayNanoseconds: UInt64 = 180_000_000
  public var onDragStateChanged: ((Bool) -> Void)?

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
    root.backgroundColor = NSColor.clear.cgColor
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
    let badgeWidth: CGFloat = max(18, CGFloat((badgeTextLayer.string as? String)?.count ?? 1) * 7 + 10)
    // Place the numeric count badge at top-left so it never overlaps the sprite's top-right
    // pixel status prop (!, ?, Zzz, sun) and remains visible on the peeking sliver on the right edge.
    badgeContainer.frame = CGRect(
      x: 2,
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

  public override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    cancelPendingHoverExit()
    dragStartScreenPoint = NSEvent.mouseLocation
    dragStartWindowOrigin = window.frame.origin
    didMoveDuringDrag = false
    onDragStateChanged?(true)
  }

  public override func mouseDragged(with event: NSEvent) {
    guard let window, let startPoint = dragStartScreenPoint, let startOrigin = dragStartWindowOrigin
    else { return }
    let current = NSEvent.mouseLocation
    let dx = current.x - startPoint.x
    let dy = current.y - startPoint.y
    if hypot(dx, dy) >= 4 {
      didMoveDuringDrag = true
    }
    guard didMoveDuringDrag else { return }
    let proposed = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
    window.setFrameOrigin(proposed)
  }

  public override func mouseUp(with event: NSEvent) {
    defer {
      dragStartScreenPoint = nil
      dragStartWindowOrigin = nil
      didMoveDuringDrag = false
      onDragStateChanged?(false)
    }
    guard let window else { return }
    if didMoveDuringDrag {
      let screen = window.screen ?? NSScreen.main
      let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
      let snapped = PetPanelController.snapOrigin(
        window.frame.origin,
        panelSize: window.frame.size,
        in: visible
      )
      window.setFrameOrigin(snapped.origin)
      actions.onDragFinished(snapped.corner, PetPoint(x: snapped.origin.x, y: snapped.origin.y))
    } else {
      actions.onTap()
    }
  }

  public override func rightMouseDown(with event: NSEvent) {
    let menu = NSMenu(title: "DevPilot 桌宠")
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

    let disableItem = NSMenuItem(
      title: "关闭桌宠",
      action: #selector(handleDisablePet),
      keyEquivalent: ""
    )
    disableItem.target = self
    menu.addItem(disableItem)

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

  @objc private func handleToggleMute() { actions.onToggleMute() }
  @objc private func handleToggleMini() { actions.onToggleMiniEdgePeek() }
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

/// Borderless, transparent, non-activating floating `NSPanel` for the desktop pet + attached
/// click-through bubble overlay panel.
@MainActor
public final class PetPanelController: NSPanel {
  public static let screenMargin: CGFloat = 18
  public static let miniPeekVisibleSliver: CGFloat = 20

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

    stageView.isMutedForMenu = state.isMuted
    stageView.isMiniEdgePeekForMenu = preferences.miniEdgePeek
    stageView.setBadgeCount(state.badgeCount)

    let cellWidth = CGFloat(pack?.manifest.sourceSize.width ?? 32)
    let cellHeight = CGFloat(pack?.manifest.sourceSize.height ?? 32)
    let scale = CGFloat(preferences.scale)
    let targetSize = NSSize(width: cellWidth * scale + 8, height: cellHeight * scale + 8)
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
      && !preferences.miniEdgePeek
    setClickThrough(shouldClickThrough)

    let isCollapsedMini = preferences.miniEdgePeek && !isHovered && !forceExpanded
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
    let panelSize = NSSize(width: max(160, min(240, fitting.width)), height: max(48, fitting.height))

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

    let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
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
    let targetScreen = screen ?? NSScreen.main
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
      finalOrigin.x =
        preferences.anchorCorner.isRightEdge
        ? visible.maxX - miniPeekVisibleSliver
        : visible.minX - panelSize.width + miniPeekVisibleSliver
    }
    return finalOrigin
  }

  public static func resolvedOrigin(
    preferences: PetPreferences,
    panelSize: NSSize,
    in visible: NSRect
  ) -> NSPoint {
    if let custom = preferences.customOrigin {
      let clampedX = min(
        max(visible.minX + screenMargin, CGFloat(custom.x)),
        max(visible.minX + screenMargin, visible.maxX - panelSize.width - screenMargin)
      )
      let clampedY = min(
        max(visible.minY + screenMargin, CGFloat(custom.y)),
        max(visible.minY + screenMargin, visible.maxY - panelSize.height - screenMargin)
      )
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
