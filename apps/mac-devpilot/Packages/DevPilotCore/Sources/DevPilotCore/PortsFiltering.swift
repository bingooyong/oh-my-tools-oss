import Darwin
import Foundation

public enum PortListFilter: String, Codable, CaseIterable, Sendable {
  case all, currentUser, associated, favorites
}

public struct PortsFilterOptions: Equatable, Sendable {
  public var query: String
  public var filter: PortListFilter
  public var currentUserID: UInt32
  public var showSystemProcesses: Bool
  public var showIPv6: Bool
  public var showLoopback: Bool
  public var favorites: Set<UInt16>
  public var associatedPIDs: Set<Int32>
  public var showAssociatedFirst: Bool

  public init(
    query: String = "", filter: PortListFilter = .all, currentUserID: UInt32,
    showSystemProcesses: Bool = true, showIPv6: Bool = true, showLoopback: Bool = true,
    favorites: Set<UInt16> = [], associatedPIDs: Set<Int32> = [], showAssociatedFirst: Bool = true
  ) {
    self.query = query
    self.filter = filter
    self.currentUserID = currentUserID
    self.showSystemProcesses = showSystemProcesses
    self.showIPv6 = showIPv6
    self.showLoopback = showLoopback
    self.favorites = favorites
    self.associatedPIDs = associatedPIDs
    self.showAssociatedFirst = showAssociatedFirst
  }
}

/// Pure display projection. The returned socket subset must never determine an action's scope.
public enum PortsFiltering {
  public static func apply(to rows: [PortRow], options: PortsFilterOptions) -> [PortRow] {
    let query = String(options.query.prefix(256)).trimmingCharacters(in: .whitespacesAndNewlines)
    return rows.compactMap { row -> PortRow? in
      if !options.showSystemProcesses && row.uid < 500 && row.uid != options.currentUserID {
        return nil
      }
      switch options.filter {
      case .all: break
      case .currentUser: guard row.uid == options.currentUserID else { return nil }
      case .associated: guard options.associatedPIDs.contains(row.pid) else { return nil }
      case .favorites: guard options.favorites.contains(row.port) else { return nil }
      }
      guard
        query.isEmpty || String(row.port).contains(query) || String(row.pid).contains(query)
          || row.processName.localizedCaseInsensitiveContains(query)
      else { return nil }
      let sockets = row.sockets.filter {
        (options.showIPv6 || $0.family != .ipv6)
          && (options.showLoopback || !isLoopback($0))
      }
      guard !sockets.isEmpty else { return nil }
      return PortRow(id: row.id, sockets: sockets)
    }.sorted { lhs, rhs in
      if options.showAssociatedFirst {
        let left = options.associatedPIDs.contains(lhs.pid)
        let right = options.associatedPIDs.contains(rhs.pid)
        if left != right { return left }
      }
      let leftFavorite = options.favorites.contains(lhs.port)
      let rightFavorite = options.favorites.contains(rhs.port)
      if leftFavorite != rightFavorite { return leftFavorite }
      if lhs.port != rhs.port { return lhs.port < rhs.port }
      return lhs.pid < rhs.pid
    }
  }

  public static func isLoopback(_ socket: PortSocketObservation) -> Bool {
    switch socket.family {
    case .ipv4:
      var address = in_addr()
      guard socket.address.withCString({ inet_pton(AF_INET, $0, &address) }) == 1 else {
        return false
      }
      return withUnsafeBytes(of: address) { $0[0] == 127 }
    case .ipv6:
      guard socket.address.first == "[", socket.address.last == "]" else { return false }
      let host = socket.address.dropFirst().dropLast().split(separator: "%").first ?? ""
      var address = in6_addr()
      guard String(host).withCString({ inet_pton(AF_INET6, $0, &address) }) == 1 else {
        return false
      }
      return withUnsafeBytes(of: address) { bytes in
        (bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1)
          || (bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 255
            && bytes[11] == 255 && bytes[12] == 127)
      }
    }
  }
}
