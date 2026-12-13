import Darwin
import Foundation

public enum PetRadarAgentState: String, Codable, Equatable, Sendable {
  case idle
  case working
  case waitingOnHuman
  case succeeded
  case failed
}

public struct PetRadarAgent: Codable, Equatable, Sendable {
  public let id: String
  public let kind: String
  public let state: PetRadarAgentState

  public init(id: String, kind: String, state: PetRadarAgentState) {
    self.id = id
    self.kind = kind
    self.state = state
  }
}

public struct PetRadarTotals: Codable, Equatable, Sendable {
  public let working: Int
  public let waitingOnHuman: Int
  public let succeeded: Int
  public let failed: Int

  public init(working: Int = 0, waitingOnHuman: Int = 0, succeeded: Int = 0, failed: Int = 0) {
    self.working = max(0, working)
    self.waitingOnHuman = max(0, waitingOnHuman)
    self.succeeded = max(0, succeeded)
    self.failed = max(0, failed)
  }
}

/// Read-only display-only snapshot written by Orca Radar or `devpilot-pet-emit.py`.
/// Never carries prompts, commands, file paths, or secrets.
public struct PetRadarSnapshot: Codable, Equatable, Sendable {
  public static let supportedSchemaVersion = 1
  public static let maximumPayloadBytes = 65_536
  public static let minimumTTLSeconds: TimeInterval = 1
  public static let maximumTTLSeconds: TimeInterval = 600

  public let schemaVersion: Int
  public let updatedAtUnix: Double
  public let ttlSeconds: Double
  public let agents: [PetRadarAgent]
  public let totals: PetRadarTotals

  public init(
    schemaVersion: Int = PetRadarSnapshot.supportedSchemaVersion,
    updatedAtUnix: Double,
    ttlSeconds: Double = 120,
    agents: [PetRadarAgent] = [],
    totals: PetRadarTotals? = nil
  ) {
    self.schemaVersion = schemaVersion
    self.updatedAtUnix = updatedAtUnix
    self.ttlSeconds = min(Self.maximumTTLSeconds, max(Self.minimumTTLSeconds, ttlSeconds))
    self.agents = agents
    if let totals {
      self.totals = totals
    } else {
      self.totals = PetRadarTotals(
        working: agents.filter { $0.state == .working }.count,
        waitingOnHuman: agents.filter { $0.state == .waitingOnHuman }.count,
        succeeded: agents.filter { $0.state == .succeeded }.count,
        failed: agents.filter { $0.state == .failed }.count
      )
    }
  }

  public func isFresh(at now: Date) -> Bool {
    guard updatedAtUnix.isFinite, ttlSeconds.isFinite else { return false }
    let clampedTTL = min(Self.maximumTTLSeconds, max(Self.minimumTTLSeconds, ttlSeconds))
    let age = now.timeIntervalSince1970 - updatedAtUnix
    return age >= -30 && age <= clampedTTL
  }

  /// Fail-closed descriptor-based file loader (`O_NOFOLLOW` + `fstat` on the open FD):
  /// rejects symlinks, hardlinks, wrong UID, oversize files, and invalid schemas without path TOCTOU.
  public static func loadValidated(from fileURL: URL, now: Date = Date()) -> PetRadarSnapshot? {
    let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { return nil }
    defer { close(fd) }

    var st = stat()
    guard fstat(fd, &st) == 0 else { return nil }
    guard (st.st_mode & S_IFMT) == S_IFREG,
      st.st_nlink == 1,
      st.st_uid == getuid(),
      st.st_size > 0,
      st.st_size <= Int64(maximumPayloadBytes)
    else { return nil }

    var data = Data()
    data.reserveCapacity(Int(st.st_size))
    var buffer = [UInt8](repeating: 0, count: 8_192)
    while true {
      let n = read(fd, &buffer, buffer.count)
      if n < 0 {
        if errno == EINTR { continue }
        return nil
      }
      if n == 0 { break }
      data.append(contentsOf: buffer[0..<n])
      guard data.count <= maximumPayloadBytes else { return nil }
    }
    return decodeValidated(data: data, now: now)
  }

  public static func decodeValidated(data: Data, now: Date = Date()) -> PetRadarSnapshot? {
    guard data.count <= maximumPayloadBytes,
      let decoded = try? JSONDecoder().decode(PetRadarSnapshot.self, from: data),
      decoded.schemaVersion == supportedSchemaVersion,
      decoded.updatedAtUnix.isFinite,
      decoded.ttlSeconds.isFinite,
      decoded.agents.count <= 128,
      (0...999).contains(decoded.totals.working),
      (0...999).contains(decoded.totals.waitingOnHuman),
      (0...999).contains(decoded.totals.succeeded),
      (0...999).contains(decoded.totals.failed)
    else { return nil }

    for agent in decoded.agents {
      guard
        agent.id.range(of: "^[A-Za-z0-9._-]{1,48}$", options: .regularExpression) != nil,
        agent.kind.range(of: "^[a-z0-9_-]{1,24}$", options: .regularExpression) != nil
      else { return nil }
    }

    guard decoded.isFresh(at: now) else { return nil }
    return PetRadarSnapshot(
      schemaVersion: decoded.schemaVersion,
      updatedAtUnix: decoded.updatedAtUnix,
      ttlSeconds: decoded.ttlSeconds,
      agents: decoded.agents,
      totals: decoded.totals
    )
  }
}
