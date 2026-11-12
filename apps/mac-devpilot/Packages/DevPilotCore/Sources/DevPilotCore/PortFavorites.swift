import Foundation

public enum PortFavoritePresence: Equatable, Sendable {
  case listening, notListening, unknown
}

public struct PortFavoriteSummary: Equatable, Sendable, Identifiable {
  public let port: UInt16
  public let presence: PortFavoritePresence
  public let listenerPIDs: [Int32]
  public var id: UInt16 { port }
}

public enum PortFavoriteChangeKind: Equatable, Sendable { case appeared, disappeared }

public struct PortFavoriteChange: Equatable, Sendable, Identifiable {
  public let port: UInt16
  public let kind: PortFavoriteChangeKind
  public var id: UInt16 { port }
}

/// Favorites describe port presence only; no PID, service association or ownership is persisted.
public enum PortFavorites {
  public static func summaries(favorites: [UInt16], snapshot: PortScanSnapshot?)
    -> [PortFavoriteSummary]
  {
    let complete =
      snapshot.map {
        $0.result.scope == .allVisible && $0.result.isReady && !$0.isStale
      } ?? false
    let sockets = snapshot?.result.scope == .allVisible ? snapshot?.result.sockets ?? [] : []
    let byPort = Dictionary(grouping: sockets, by: \.port)
    return Array(Set(favorites.prefix(128).filter { $0 > 0 })).sorted().map { port in
      let pids = Array(Set((byPort[port] ?? []).map(\.pid))).sorted()
      let presence: PortFavoritePresence =
        !pids.isEmpty && snapshot?.isStale == false
        ? .listening : complete ? .notListening : .unknown
      return PortFavoriteSummary(port: port, presence: presence, listenerPIDs: pids)
    }
  }
}

/// UI-owned value state. A missing/partial/stale scan breaks the comparison chain; the next
/// complete inventory establishes a new baseline without announcing false disappearance.
public struct PortFavoritesTracker: Sendable {
  private var previousPorts: Set<UInt16>?
  private var previousFavorites = Set<UInt16>()
  private var lastGeneration: UInt64?
  public init() {}

  public mutating func update(snapshot: PortScanSnapshot, favorites: [UInt16])
    -> [PortFavoriteChange]
  {
    guard snapshot.result.scope == .allVisible else { return [] }
    if let lastGeneration, snapshot.generation <= lastGeneration { return [] }
    lastGeneration = snapshot.generation
    guard snapshot.result.isReady, !snapshot.isStale else {
      previousPorts = nil
      previousFavorites = []
      return []
    }
    let ports = Set(snapshot.result.sockets.map(\.port))
    let currentFavorites = Set(favorites.prefix(128).filter { $0 > 0 })
    defer {
      previousPorts = ports
      previousFavorites = currentFavorites
    }
    guard let previousPorts else { return [] }
    return currentFavorites.intersection(previousFavorites).sorted().compactMap { port in
      guard previousPorts.contains(port) != ports.contains(port) else { return nil }
      return PortFavoriteChange(port: port, kind: ports.contains(port) ? .appeared : .disappeared)
    }
  }

  public mutating func reset() {
    previousPorts = nil
    previousFavorites = []
    lastGeneration = nil
  }
}
