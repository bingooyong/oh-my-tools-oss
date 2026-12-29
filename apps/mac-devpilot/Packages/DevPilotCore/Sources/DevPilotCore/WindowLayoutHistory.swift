import Foundation

public struct WindowLayoutProcessIncarnation: Hashable, Sendable {
  public let pid: Int32
  public let launchTimeMicros: UInt64

  public init?(pid: Int32, launchTimeMicros: UInt64) {
    guard pid > 0, launchTimeMicros > 0 else {
      return nil
    }
    self.pid = pid
    self.launchTimeMicros = launchTimeMicros
  }
}

public struct WindowLayoutWindowKey: Hashable, Sendable {
  public let process: WindowLayoutProcessIncarnation
  public let windowID: UInt32

  public init(process: WindowLayoutProcessIncarnation, windowID: UInt32) {
    self.process = process
    self.windowID = windowID
  }

  /// Returns `nil` when either the process incarnation or the unambiguous CG window ID is unavailable.
  public static func make(
    process: WindowLayoutProcessIncarnation?,
    windowID: UInt32?
  ) -> WindowLayoutWindowKey? {
    guard let process, let windowID, windowID > 0 else {
      return nil
    }
    return WindowLayoutWindowKey(process: process, windowID: windowID)
  }
}

public struct WindowLayoutHistory: Sendable {
  public static let perWindowLimit = 20
  public static let minimumDelta: Double = 1.0

  private var stacks: [WindowLayoutWindowKey: [WindowLayoutRect]] = [:]

  public init() {}

  public var trackedWindowCount: Int {
    stacks.count
  }

  public func count(for key: WindowLayoutWindowKey) -> Int {
    stacks[key]?.count ?? 0
  }

  public mutating func push(_ rect: WindowLayoutRect, for key: WindowLayoutWindowKey) {
    guard key.windowID > 0, rect.isValidPositiveSize else {
      return
    }
    var stack = stacks[key] ?? []
    if let top = stack.last, isNegligibleDelta(top, rect) {
      return
    }
    stack.append(rect)
    if stack.count > Self.perWindowLimit {
      stack.removeFirst(stack.count - Self.perWindowLimit)
    }
    stacks[key] = stack
  }

  public func peek(for key: WindowLayoutWindowKey) -> WindowLayoutRect? {
    stacks[key]?.last
  }

  @discardableResult
  public mutating func commitPop(for key: WindowLayoutWindowKey) -> WindowLayoutRect? {
    guard var stack = stacks[key], !stack.isEmpty else {
      return nil
    }
    let popped = stack.removeLast()
    if stack.isEmpty {
      stacks.removeValue(forKey: key)
    } else {
      stacks[key] = stack
    }
    return popped
  }

  public mutating func prune(keeping liveKeys: Set<WindowLayoutWindowKey>) {
    stacks = stacks.filter { liveKeys.contains($0.key) }
  }

  public mutating func removeAll() {
    stacks.removeAll()
  }

  private func isNegligibleDelta(_ lhs: WindowLayoutRect, _ rhs: WindowLayoutRect) -> Bool {
    abs(lhs.x - rhs.x) < Self.minimumDelta
      && abs(lhs.y - rhs.y) < Self.minimumDelta
      && abs(lhs.width - rhs.width) < Self.minimumDelta
      && abs(lhs.height - rhs.height) < Self.minimumDelta
  }
}
