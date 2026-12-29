import Foundation

public struct WindowLayoutCycleState: Equatable, Sendable {
  public let triggerAction: WindowLayoutAction
  public let attemptedStepIndex: Int
  public let targetSpec: WindowLayoutTargetSpec
  public let settledRect: WindowLayoutRect?
  public let requestedRect: WindowLayoutRect

  public init(
    triggerAction: WindowLayoutAction,
    attemptedStepIndex: Int,
    targetSpec: WindowLayoutTargetSpec,
    settledRect: WindowLayoutRect?,
    requestedRect: WindowLayoutRect
  ) {
    self.triggerAction = triggerAction
    self.attemptedStepIndex = attemptedStepIndex
    self.targetSpec = targetSpec
    self.settledRect = settledRect
    self.requestedRect = requestedRect
  }
}

public enum WindowLayoutGeometry {
  public static let minimumDimension: Double = 80
  public static let frameTolerance: Double = 8
  public static let anchorTolerance: Double = 36

  public static func menuBarScreenTopY(in displays: [WindowLayoutDisplay]) -> Double {
    if let primary = displays.first(where: { $0.isPrimaryOrigin && $0.frame.isValidPositiveSize }) {
      return primary.frame.maxY
    }
    if let originZero = displays.first(where: {
      $0.frame.isValidPositiveSize && abs($0.frame.x) < 0.5 && abs($0.frame.y) < 0.5
    }) {
      return originZero.frame.maxY
    }
    return displays.first(where: { $0.frame.isValidPositiveSize })?.frame.maxY ?? 0
  }

  public static func appKitToAX(_ rect: WindowLayoutRect, menuBarTopY: Double) -> WindowLayoutRect {
    WindowLayoutRect(
      x: rect.x,
      y: menuBarTopY - (rect.y + rect.height),
      width: rect.width,
      height: rect.height
    )
  }

  public static func axToAppKit(_ rect: WindowLayoutRect, menuBarTopY: Double) -> WindowLayoutRect {
    WindowLayoutRect(
      x: rect.x,
      y: menuBarTopY - (rect.y + rect.height),
      width: rect.width,
      height: rect.height
    )
  }

  public static func normalizeDisplays(_ raw: [WindowLayoutDisplay]) -> [WindowLayoutDisplay] {
    let valid = raw.filter { $0.frame.isValidPositiveSize && $0.visibleFrame.isValidPositiveSize }
    var unique: [WindowLayoutDisplay] = []
    var seenIDs = Set<UInt32>()

    for display in valid {
      if seenIDs.contains(display.id) {
        if let idx = unique.firstIndex(where: { $0.id == display.id }),
          shouldPrefer(display, over: unique[idx])
        {
          unique[idx] = display
        }
        continue
      }

      if let mirrorIndex = unique.firstIndex(where: { isMirroredFrame($0.frame, display.frame) }) {
        if shouldPrefer(display, over: unique[mirrorIndex]) {
          seenIDs.remove(unique[mirrorIndex].id)
          seenIDs.insert(display.id)
          unique[mirrorIndex] = display
        }
        continue
      }

      seenIDs.insert(display.id)
      unique.append(display)
    }

    return unique.sorted { lhs, rhs in
      if abs(lhs.frame.x - rhs.frame.x) > 0.5 {
        return lhs.frame.x < rhs.frame.x
      }
      if abs(lhs.frame.y - rhs.frame.y) > 0.5 {
        return lhs.frame.y < rhs.frame.y
      }
      return lhs.id < rhs.id
    }
  }

  public static func bestDisplay(
    for rect: WindowLayoutRect,
    in displays: [WindowLayoutDisplay]
  ) -> WindowLayoutDisplay? {
    let ordered = normalizeDisplays(displays)
    guard !ordered.isEmpty else { return nil }
    guard rect.isFinite else { return ordered.first }

    var bestIntersectionDisplay: WindowLayoutDisplay?
    var bestIntersectionArea: Double = 0
    for display in ordered {
      if let overlap = rect.intersection(with: display.frame) {
        let area = overlap.width * overlap.height
        if area > bestIntersectionArea {
          bestIntersectionArea = area
          bestIntersectionDisplay = display
        }
      }
    }
    if let bestIntersectionDisplay {
      return bestIntersectionDisplay
    }

    let cx = rect.midX
    let cy = rect.midY
    var closest = ordered[0]
    var closestDistance = squaredDistance(cx, cy, closest.frame.midX, closest.frame.midY)
    for display in ordered.dropFirst() {
      let distance = squaredDistance(cx, cy, display.frame.midX, display.frame.midY)
      if distance < closestDistance {
        closestDistance = distance
        closest = display
      }
    }
    return closest
  }

  public static func usableFrame(
    for display: WindowLayoutDisplay,
    screenGap: Double
  ) -> WindowLayoutRect? {
    guard display.visibleFrame.isValidPositiveSize,
      screenGap.isFinite,
      screenGap >= 0
    else {
      return nil
    }
    let gap = max(0, screenGap)
    let rect = WindowLayoutRect(
      x: display.visibleFrame.x + gap,
      y: display.visibleFrame.y + gap,
      width: display.visibleFrame.width - gap * 2.0,
      height: display.visibleFrame.height - gap * 2.0
    )
    guard rect.isFinite,
      rect.width >= minimumDimension,
      rect.height >= minimumDimension
    else {
      return nil
    }
    return rect
  }

  public static func targetRect(
    for spec: WindowLayoutTargetSpec,
    currentRect: WindowLayoutRect,
    displays: [WindowLayoutDisplay],
    screenGap: Double,
    windowGap: Double
  ) -> WindowLayoutRect? {
    guard currentRect.isFinite,
      screenGap.isFinite, screenGap >= 0,
      windowGap.isFinite, windowGap >= 0
    else {
      return nil
    }
    let ordered = normalizeDisplays(displays)
    guard !ordered.isEmpty else { return nil }

    switch spec {
    case .action(.restore):
      return nil

    case .action(.nextDisplay), .action(.previousDisplay):
      guard ordered.count >= 2 else { return nil }
      let isNext: Bool
      if case .action(.nextDisplay) = spec {
        isNext = true
      } else {
        isNext = false
      }
      let sourceDisplay = bestDisplay(for: currentRect, in: ordered) ?? ordered[0]
      let sourceIndex = ordered.firstIndex(where: { $0.id == sourceDisplay.id }) ?? 0
      let targetIndex = (sourceIndex + (isNext ? 1 : ordered.count - 1)) % ordered.count
      let targetDisplay = ordered[targetIndex]
      guard let targetUsable = usableFrame(for: targetDisplay, screenGap: screenGap) else {
        return nil
      }
      let sourceUsable = usableFrame(for: sourceDisplay, screenGap: screenGap) ?? sourceDisplay.visibleFrame
      if isApproxEqual(currentRect, sourceUsable, tolerance: frameTolerance) {
        return targetUsable
      }
      let preservedWidth = min(max(currentRect.width, 1), targetUsable.width)
      let preservedHeight = min(max(currentRect.height, 1), targetUsable.height)
      let leadingOffsetX = currentRect.x - sourceUsable.x
      let topOffsetY = sourceUsable.maxY - currentRect.maxY
      let nextX = clamp(
        targetUsable.x + leadingOffsetX,
        min: targetUsable.x,
        max: targetUsable.maxX - preservedWidth
      )
      let nextY = clamp(
        targetUsable.maxY - topOffsetY - preservedHeight,
        min: targetUsable.y,
        max: targetUsable.maxY - preservedHeight
      )
      return WindowLayoutRect(
        x: round(nextX),
        y: round(nextY),
        width: round(preservedWidth),
        height: round(preservedHeight)
      )

    case .action(let action):
      guard let display = bestDisplay(for: currentRect, in: ordered),
        let usable = usableFrame(for: display, screenGap: screenGap)
      else {
        return nil
      }
      let rawGap = action.exemptsWindowGap ? 0 : windowGap
      let gFloor = floor(rawGap / 2.0)
      let gCeil = ceil(rawGap / 2.0)
      let midX = floor(usable.x + usable.width / 2.0)
      let midY = floor(usable.y + usable.height / 2.0)
      let thirdX1 = floor(usable.x + usable.width / 3.0)
      let thirdX2 = floor(usable.x + (usable.width * 2.0) / 3.0)

      let result: WindowLayoutRect
      switch action {
      case .leftHalf:
        result = makeRect(left: usable.x, right: midX - gFloor, bottom: usable.y, top: usable.maxY)
      case .rightHalf:
        result = makeRect(left: midX + gCeil, right: usable.maxX, bottom: usable.y, top: usable.maxY)
      case .topHalf:
        result = makeRect(left: usable.x, right: usable.maxX, bottom: midY + gCeil, top: usable.maxY)
      case .bottomHalf:
        result = makeRect(left: usable.x, right: usable.maxX, bottom: usable.y, top: midY - gFloor)
      case .topLeft:
        result = makeRect(left: usable.x, right: midX - gFloor, bottom: midY + gCeil, top: usable.maxY)
      case .topRight:
        result = makeRect(left: midX + gCeil, right: usable.maxX, bottom: midY + gCeil, top: usable.maxY)
      case .bottomLeft:
        result = makeRect(left: usable.x, right: midX - gFloor, bottom: usable.y, top: midY - gFloor)
      case .bottomRight:
        result = makeRect(left: midX + gCeil, right: usable.maxX, bottom: usable.y, top: midY - gFloor)
      case .leftThird:
        result = makeRect(left: usable.x, right: thirdX1 - gFloor, bottom: usable.y, top: usable.maxY)
      case .centerThird:
        result = makeRect(left: thirdX1 + gCeil, right: thirdX2 - gFloor, bottom: usable.y, top: usable.maxY)
      case .rightThird:
        result = makeRect(left: thirdX2 + gCeil, right: usable.maxX, bottom: usable.y, top: usable.maxY)
      case .leftTwoThirds:
        result = makeRect(left: usable.x, right: thirdX2 - gFloor, bottom: usable.y, top: usable.maxY)
      case .rightTwoThirds:
        result = makeRect(left: thirdX1 + gCeil, right: usable.maxX, bottom: usable.y, top: usable.maxY)
      case .maximize:
        result = usable
      case .center:
        let width = clamp(round(usable.width * 0.80), min: min(minimumDimension, usable.width), max: usable.width)
        let height = clamp(round(usable.height * 0.80), min: min(minimumDimension, usable.height), max: usable.height)
        result = WindowLayoutRect(
          x: round(usable.x + (usable.width - width) / 2.0),
          y: round(usable.y + (usable.height - height) / 2.0),
          width: width,
          height: height
        )
      case .centerHalf:
        let width = clamp(round(usable.width * 0.50), min: min(minimumDimension, usable.width), max: usable.width)
        result = WindowLayoutRect(
          x: round(usable.x + (usable.width - width) / 2.0),
          y: usable.y,
          width: width,
          height: usable.height
        )
      case .centerTwoThirds:
        let width = clamp(
          round((usable.width * 2.0) / 3.0),
          min: min(minimumDimension, usable.width),
          max: usable.width
        )
        result = WindowLayoutRect(
          x: round(usable.x + (usable.width - width) / 2.0),
          y: usable.y,
          width: width,
          height: usable.height
        )
      case .nextDisplay, .previousDisplay, .restore:
        return nil
      }

      guard result.isFinite, result.width >= minimumDimension, result.height >= minimumDimension else {
        return nil
      }
      return result

    case .custom(let custom):
      guard custom.isValid,
        let display = bestDisplay(for: currentRect, in: ordered),
        let usable = usableFrame(for: display, screenGap: screenGap)
      else {
        return nil
      }
      let minW = min(minimumDimension, usable.width)
      let minH = min(minimumDimension, usable.height)
      let rawGap = (custom.axis == .center || custom.fraction >= 1.0) ? 0 : windowGap
      let gFloor = floor(rawGap / 2.0)
      let gCeil = ceil(rawGap / 2.0)
      switch custom.axis {
      case .left:
        let splitX = floor(usable.x + usable.width * custom.fraction)
        let width = clamp((splitX - gFloor) - usable.x, min: minW, max: usable.width)
        return WindowLayoutRect(x: usable.x, y: usable.y, width: width, height: usable.height)
      case .right:
        let splitX = floor(usable.x + usable.width * (1.0 - custom.fraction))
        let left = clamp(splitX + gCeil, min: usable.x, max: usable.maxX - minW)
        return WindowLayoutRect(x: left, y: usable.y, width: usable.maxX - left, height: usable.height)
      case .top:
        let splitY = floor(usable.y + usable.height * (1.0 - custom.fraction))
        let bottom = clamp(splitY + gCeil, min: usable.y, max: usable.maxY - minH)
        return WindowLayoutRect(x: usable.x, y: bottom, width: usable.width, height: usable.maxY - bottom)
      case .bottom:
        let splitY = floor(usable.y + usable.height * custom.fraction)
        let height = clamp((splitY - gFloor) - usable.y, min: minH, max: usable.height)
        return WindowLayoutRect(x: usable.x, y: usable.y, width: usable.width, height: height)
      case .center:
        let width = clamp(round(usable.width * custom.fraction), min: minW, max: usable.width)
        let height = clamp(round(usable.height * custom.fraction), min: minH, max: usable.height)
        return WindowLayoutRect(
          x: round(usable.x + (usable.width - width) / 2.0),
          y: round(usable.y + (usable.height - height) / 2.0),
          width: width,
          height: height
        )
      }
    }
  }

  public static func effectiveAction(
    requested: WindowLayoutAction,
    previousAction: WindowLayoutAction?,
    currentRect: WindowLayoutRect,
    lastSettledRect: WindowLayoutRect?,
    lastRequestedRect: WindowLayoutRect?,
    sideRepeatCyclesThirds: Bool
  ) -> WindowLayoutAction {
    guard sideRepeatCyclesThirds, let previousAction, currentRect.isFinite else {
      return requested
    }
    guard let referenceRect = lastSettledRect ?? lastRequestedRect,
      isApproxEqual(currentRect, referenceRect, tolerance: frameTolerance)
    else {
      return requested
    }

    switch requested {
    case .leftHalf:
      switch previousAction {
      case .leftHalf: return .leftTwoThirds
      case .leftTwoThirds: return .leftThird
      case .leftThird: return .leftHalf
      default: return requested
      }
    case .rightHalf:
      switch previousAction {
      case .rightHalf: return .rightTwoThirds
      case .rightTwoThirds: return .rightThird
      case .rightThird: return .rightHalf
      default: return requested
      }
    case .topHalf:
      if previousAction == .topHalf {
        return .maximize
      }
      return requested
    default:
      return requested
    }
  }

  public static func cycleSteps(
    for requested: WindowLayoutAction,
    cycleMode: WindowLayoutCycleMode
  ) -> [WindowLayoutTargetSpec] {
    switch cycleMode {
    case .off:
      return [.action(requested)]
    case .thirds:
      switch requested {
      case .leftHalf:
        return [.action(.leftHalf), .action(.leftTwoThirds), .action(.leftThird)]
      case .rightHalf:
        return [.action(.rightHalf), .action(.rightTwoThirds), .action(.rightThird)]
      case .topHalf:
        return [.action(.topHalf), .action(.maximize)]
      default:
        return [.action(requested)]
      }
    case .quarters:
      switch requested {
      case .leftHalf:
        return [
          .action(.leftHalf),
          .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.25)),
          .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.75)),
        ]
      case .rightHalf:
        return [
          .action(.rightHalf),
          .custom(WindowLayoutCustomSpec(axis: .right, fraction: 0.25)),
          .custom(WindowLayoutCustomSpec(axis: .right, fraction: 0.75)),
        ]
      case .topHalf:
        return [
          .action(.topHalf),
          .custom(WindowLayoutCustomSpec(axis: .top, fraction: 0.25)),
          .custom(WindowLayoutCustomSpec(axis: .top, fraction: 0.75)),
        ]
      case .bottomHalf:
        return [
          .action(.bottomHalf),
          .custom(WindowLayoutCustomSpec(axis: .bottom, fraction: 0.25)),
          .custom(WindowLayoutCustomSpec(axis: .bottom, fraction: 0.75)),
        ]
      case .maximize:
        return [
          .action(.maximize),
          .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.80)),
          .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.60)),
        ]
      default:
        return [.action(requested)]
      }
    }
  }

  public static func effectiveTargetSpec(
    requested: WindowLayoutAction,
    previous: WindowLayoutCycleState?,
    currentRect: WindowLayoutRect,
    cycleMode: WindowLayoutCycleMode
  ) -> (spec: WindowLayoutTargetSpec, stepIndex: Int) {
    let steps = cycleSteps(for: requested, cycleMode: cycleMode)
    guard cycleMode != .off,
      steps.count > 1,
      let previous,
      previous.triggerAction == requested,
      currentRect.isFinite
    else {
      return (steps[0], 0)
    }
    let reference = previous.settledRect ?? previous.requestedRect
    guard isApproxEqual(currentRect, reference, tolerance: frameTolerance) else {
      return (steps[0], 0)
    }
    let nextIndex = (previous.attemptedStepIndex + 1) % steps.count
    return (steps[nextIndex], nextIndex)
  }

  public static func accepts(
    actual: WindowLayoutRect,
    target: WindowLayoutRect,
    spec: WindowLayoutTargetSpec,
    restoreReference: WindowLayoutRect? = nil
  ) -> Bool {
    guard actual.isValidPositiveSize, target.isValidPositiveSize else {
      return false
    }
    if case .action(.restore) = spec {
      guard let reference = restoreReference, reference.isValidPositiveSize else {
        return false
      }
      return isApproxEqual(actual, reference, tolerance: frameTolerance)
    }

    guard abs(actual.width - target.width) <= frameTolerance,
      abs(actual.height - target.height) <= frameTolerance
    else {
      return false
    }

    return matchesAnchoredEdges(actual: actual, target: target, spec: spec)
  }

  /// Accepts a window frame that moved to the target anchor edge(s) but was clamped larger
  /// than `target` by the target app's minimum window size (for example, 1/4 width clamped to 480pt).
  public static func acceptsClampedMinimumSize(
    actual: WindowLayoutRect,
    target: WindowLayoutRect,
    spec: WindowLayoutTargetSpec
  ) -> Bool {
    guard actual.isValidPositiveSize, target.isValidPositiveSize else {
      return false
    }
    if case .action(.restore) = spec {
      return false
    }
    guard actual.width >= target.width - frameTolerance,
      actual.height >= target.height - frameTolerance,
      actual.width > target.width + frameTolerance || actual.height > target.height + frameTolerance
    else {
      return false
    }
    return matchesAnchoredEdges(actual: actual, target: target, spec: spec)
  }

  /// Re-anchors an AX-coordinate (top-left origin) target origin when the app clamps
  /// the window to a larger minimum size so right/bottom/center edges remain flush.
  public static func anchoredAXOrigin(
    targetAX: WindowLayoutRect,
    actualWidth: Double,
    actualHeight: Double,
    spec: WindowLayoutTargetSpec
  ) -> (x: Double, y: Double) {
    let x: Double
    switch spec {
    case .action(.rightHalf), .action(.rightThird), .action(.rightTwoThirds),
      .action(.topRight), .action(.bottomRight):
      x = targetAX.x + (targetAX.width - actualWidth)
    case .custom(let custom) where custom.axis == .right:
      x = targetAX.x + (targetAX.width - actualWidth)
    case .action(.center), .action(.centerHalf):
      x = targetAX.x + (targetAX.width - actualWidth) / 2.0
    case .custom(let custom) where custom.axis == .center:
      x = targetAX.x + (targetAX.width - actualWidth) / 2.0
    default:
      x = targetAX.x
    }

    let y: Double
    switch spec {
    case .action(.bottomHalf), .action(.bottomLeft), .action(.bottomRight):
      y = targetAX.y + (targetAX.height - actualHeight)
    case .custom(let custom) where custom.axis == .bottom:
      y = targetAX.y + (targetAX.height - actualHeight)
    case .action(.center), .action(.centerHalf):
      y = targetAX.y + (targetAX.height - actualHeight) / 2.0
    case .custom(let custom) where custom.axis == .center:
      y = targetAX.y + (targetAX.height - actualHeight) / 2.0
    default:
      y = targetAX.y
    }

    return (x, y)
  }

  private static func matchesAnchoredEdges(
    actual: WindowLayoutRect,
    target: WindowLayoutRect,
    spec: WindowLayoutTargetSpec
  ) -> Bool {
    switch spec {
    case .action(.leftHalf), .action(.leftThird), .action(.leftTwoThirds):
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .custom(let custom) where custom.axis == .left:
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .action(.rightHalf), .action(.rightThird), .action(.rightTwoThirds):
      return abs(actual.maxX - target.maxX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .custom(let custom) where custom.axis == .right:
      return abs(actual.maxX - target.maxX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .action(.topHalf):
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.maxY - target.maxY) <= frameTolerance
    case .custom(let custom) where custom.axis == .top:
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.maxY - target.maxY) <= frameTolerance
    case .action(.bottomHalf):
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .custom(let custom) where custom.axis == .bottom:
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .action(.topLeft):
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.maxY - target.maxY) <= frameTolerance
    case .action(.topRight):
      return abs(actual.maxX - target.maxX) <= frameTolerance
        && abs(actual.maxY - target.maxY) <= frameTolerance
    case .action(.bottomLeft):
      return abs(actual.minX - target.minX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .action(.bottomRight):
      return abs(actual.maxX - target.maxX) <= frameTolerance
        && abs(actual.minY - target.minY) <= frameTolerance
    case .action(.center), .action(.centerHalf):
      return abs(actual.midX - target.midX) <= frameTolerance
        && abs(actual.midY - target.midY) <= frameTolerance
    case .custom(let custom) where custom.axis == .center:
      return abs(actual.midX - target.midX) <= frameTolerance
        && abs(actual.midY - target.midY) <= frameTolerance
    default:
      return isApproxEqual(actual, target, tolerance: frameTolerance)
    }
  }

  private static func isMirroredFrame(_ a: WindowLayoutRect, _ b: WindowLayoutRect) -> Bool {
    abs(a.x - b.x) < 0.5
      && abs(a.y - b.y) < 0.5
      && abs(a.width - b.width) < 0.5
      && abs(a.height - b.height) < 0.5
  }

  private static func shouldPrefer(
    _ candidate: WindowLayoutDisplay,
    over existing: WindowLayoutDisplay
  ) -> Bool {
    if candidate.isPrimaryOrigin != existing.isPrimaryOrigin {
      return candidate.isPrimaryOrigin
    }
    let candidateArea = candidate.visibleFrame.width * candidate.visibleFrame.height
    let existingArea = existing.visibleFrame.width * existing.visibleFrame.height
    if abs(candidateArea - existingArea) > 1.0 {
      return candidateArea > existingArea
    }
    return candidate.id < existing.id
  }

  private static func makeRect(left: Double, right: Double, bottom: Double, top: Double) -> WindowLayoutRect {
    WindowLayoutRect(x: left, y: bottom, width: right - left, height: top - bottom)
  }

  private static func isApproxEqual(
    _ lhs: WindowLayoutRect,
    _ rhs: WindowLayoutRect,
    tolerance: Double
  ) -> Bool {
    lhs.isFinite && rhs.isFinite
      && abs(lhs.x - rhs.x) <= tolerance
      && abs(lhs.y - rhs.y) <= tolerance
      && abs(lhs.width - rhs.width) <= tolerance
      && abs(lhs.height - rhs.height) <= tolerance
  }

  private static func squaredDistance(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
    let dx = x1 - x2
    let dy = y1 - y2
    return dx * dx + dy * dy
  }

  private static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
    if upper < lower { return lower }
    return Swift.min(Swift.max(value, lower), upper)
  }
}
