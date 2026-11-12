import Darwin
import Foundation

public enum ProcessDetailsIssue: String, Error, Equatable, Sendable {
  case invalidPID, unavailable, permissionDenied, exited, identityChanged
  case workingDirectoryUnavailable, argumentsUnavailable, invalidDirectory, invalidWebDestination
  case cancelled, timedOut
}

public struct ProcessDetailsResult: Equatable, Sendable {
  public let identity: ProcessIdentity?
  public let parentPID: Int32?
  public let realUID: UInt32?
  public let effectiveUID: UInt32?
  public let workingDirectoryURL: URL?
  public let arguments: ProcessArgumentsSummary
  public let issues: [ProcessDetailsIssue]
  public let observedAt: Date

  public init(
    identity: ProcessIdentity?, parentPID: Int32? = nil, realUID: UInt32? = nil,
    effectiveUID: UInt32? = nil, workingDirectoryURL: URL? = nil,
    arguments: ProcessArgumentsSummary = .notRequested, issues: [ProcessDetailsIssue] = [],
    observedAt: Date
  ) {
    self.identity = identity
    self.parentPID = parentPID
    self.realUID = realUID
    self.effectiveUID = effectiveUID
    self.workingDirectoryURL = workingDirectoryURL
    self.arguments = arguments
    self.issues = issues
    self.observedAt = observedAt
  }
}

public protocol ProcessDetailsProviding: IdentityProviding {
  func details(identity: ProcessIdentity, includeArguments: Bool) async -> ProcessDetailsResult
  func validatedDirectory(identity: ProcessIdentity) async throws -> URL
}

extension ProcessDetailsProviding {
  public func details(identity: ProcessIdentity) async -> ProcessDetailsResult {
    await details(identity: identity, includeArguments: false)
  }
}

struct NativeProcessMetadata: Equatable, Sendable {
  let stamp: NativeIdentityStamp
  let parentPID: Int32
  let workingDirectoryURL: URL?
  let workingDirectoryIssue: ProcessDetailsIssue?
}

protocol NativeProcessMetadataInspecting: Sendable {
  /// Synchronous for DP-06's last native check immediately before its single signal.
  func stamp(for pid: Int32) throws -> NativeIdentityStamp
  func metadata(for pid: Int32) throws -> NativeProcessMetadata
}

struct NativeProcessMetadataInspector: NativeProcessMetadataInspecting {
  func stamp(for pid: Int32) throws -> NativeIdentityStamp {
    let before = try NativeProcessReader.bsdInfo(pid)
    let executable = try NativeProcessReader.executableURL(pid)
    let after = try NativeProcessReader.bsdInfo(pid)
    guard before == after, try NativeProcessReader.executableURL(pid) == executable else {
      throw ProcessDetailsIssue.identityChanged
    }
    return stamp(pid: pid, bsd: before, executable: executable)
  }

  func metadata(for pid: Int32) throws -> NativeProcessMetadata {
    let before = try NativeProcessReader.bsdInfo(pid)
    let executable = try NativeProcessReader.executableURL(pid)
    var directory: URL?
    var directoryIssue: ProcessDetailsIssue?
    do {
      directory = try NativeProcessReader.workingDirectoryURL(pid)
    } catch {
      directoryIssue = (error as? ProcessDetailsIssue) ?? .workingDirectoryUnavailable
    }
    let after = try NativeProcessReader.bsdInfo(pid)
    guard before == after, try NativeProcessReader.executableURL(pid) == executable else {
      throw ProcessDetailsIssue.identityChanged
    }
    return NativeProcessMetadata(
      stamp: stamp(pid: pid, bsd: before, executable: executable), parentPID: before.parent,
      workingDirectoryURL: directory, workingDirectoryIssue: directoryIssue)
  }

  private func stamp(pid: Int32, bsd: NativeProcessReader.BSDStamp, executable: URL)
    -> NativeIdentityStamp
  {
    NativeIdentityStamp(
      pid: pid, realUID: bsd.realUID, effectiveUID: bsd.uid,
      startSeconds: bsd.seconds, startMicroseconds: bsd.microseconds, executableURL: executable)
  }
}

/// Read-only and on demand. Native reads run on this actor, never synchronously in a View.
/// Only already-hidden argument summaries can enter its bounded, short-lived cache.
public actor ProcessDetailsProvider: ProcessDetailsProviding {
  private struct CachedArguments {
    let summary: ProcessArgumentsSummary
    let expiresAt: Date
  }

  private let inspector: any NativeProcessMetadataInspecting
  private let argumentReader: any ProcessArgumentReading
  private let clock: any DomainClock
  private let maximumCachedIdentities: Int
  private let cacheLifetime: TimeInterval
  private var argumentsCache: [NativeIdentityStamp: CachedArguments] = [:]
  private var cacheOrder: [NativeIdentityStamp] = []

  public init() {
    inspector = NativeProcessMetadataInspector()
    argumentReader = NativeProcessArgumentReader()
    clock = SystemDomainClock()
    maximumCachedIdentities = 32
    cacheLifetime = 2
  }

  init(
    inspector: any NativeProcessMetadataInspecting, argumentReader: any ProcessArgumentReading,
    clock: any DomainClock = SystemDomainClock(), maximumCachedIdentities: Int = 32,
    cacheLifetime: TimeInterval = 2
  ) {
    self.inspector = inspector
    self.argumentReader = argumentReader
    self.clock = clock
    self.maximumCachedIdentities = min(max(maximumCachedIdentities, 1), 64)
    self.cacheLifetime = min(max(cacheLifetime, 0), 5)
  }

  public func identity(for pid: Int32) async throws -> ProcessIdentity {
    guard pid > 0 else { throw ProcessDetailsIssue.invalidPID }
    guard !Task.isCancelled else { throw ProcessDetailsIssue.cancelled }
    let stamp = try inspector.stamp(for: pid)
    invalidateOtherInstances(of: pid, keeping: stamp)
    return stamp.identity()
  }

  public func details(identity: ProcessIdentity, includeArguments: Bool = false) async
    -> ProcessDetailsResult
  {
    let started = ContinuousClock.now
    guard identity.pid > 0 else { return failure(.invalidPID, pid: identity.pid) }
    guard !Task.isCancelled else { return failure(.cancelled, pid: identity.pid) }
    do {
      let before = try inspector.stamp(for: identity.pid)
      guard matches(identity, before) else { return failure(.identityChanged, pid: identity.pid) }
      invalidateOtherInstances(of: identity.pid, keeping: before)
      let metadata = try inspector.metadata(for: identity.pid)
      guard metadata.stamp == before else { return failure(.identityChanged, pid: identity.pid) }
      var issues = metadata.workingDirectoryIssue.map { [$0] } ?? []
      var arguments = ProcessArgumentsSummary.notRequested
      var shouldCacheArguments = false
      if includeArguments {
        if let cached = argumentsCache[before], clock.now() < cached.expiresAt {
          arguments = cached.summary
        } else {
          arguments = argumentReader.arguments(for: identity.pid)
          shouldCacheArguments = true
        }
        if arguments.state == .unavailable { issues.append(.argumentsUnavailable) }
      }
      guard !Task.isCancelled else { return failure(.cancelled, pid: identity.pid) }
      guard try inspector.stamp(for: identity.pid) == before else {
        return failure(.identityChanged, pid: identity.pid)
      }
      // Native calls are synchronous; this is an elapsed-result limit, not a claim
      // that a stuck kernel call can be cancelled. No subprocess or unbounded reads.
      guard started.duration(to: .now) <= .seconds(1) else {
        return failure(.timedOut, pid: identity.pid)
      }
      if shouldCacheArguments, arguments.state == .redacted { cache(arguments, for: before) }
      return ProcessDetailsResult(
        identity: before.identity(workingDirectoryURL: metadata.workingDirectoryURL),
        parentPID: metadata.parentPID, realUID: before.realUID, effectiveUID: before.effectiveUID,
        workingDirectoryURL: metadata.workingDirectoryURL, arguments: arguments,
        issues: issues, observedAt: clock.now())
    } catch {
      return failure((error as? ProcessDetailsIssue) ?? .unavailable, pid: identity.pid)
    }
  }

  /// Re-read instead of opening a cached path. The caller may then hand this local
  /// directory to NSWorkspace; filesystem changes after return remain possible.
  public func validatedDirectory(identity: ProcessIdentity) async throws -> URL {
    guard identity.pid > 0 else { throw ProcessDetailsIssue.invalidPID }
    guard !Task.isCancelled else { throw ProcessDetailsIssue.cancelled }
    let metadata = try inspector.metadata(for: identity.pid)
    guard matches(identity, metadata.stamp) else { throw ProcessDetailsIssue.identityChanged }
    guard let directory = metadata.workingDirectoryURL,
      PathResolver.isAbsoluteFileURL(directory)
    else { throw ProcessDetailsIssue.invalidDirectory }
    guard identity.workingDirectoryURL == nil || identity.workingDirectoryURL == directory else {
      throw ProcessDetailsIssue.identityChanged
    }
    var isDirectory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
      isDirectory.boolValue, FileManager.default.isReadableFile(atPath: directory.path),
      directory.resolvingSymlinksInPath().standardizedFileURL == directory
    else { throw ProcessDetailsIssue.invalidDirectory }
    guard try inspector.stamp(for: identity.pid) == metadata.stamp else {
      throw ProcessDetailsIssue.identityChanged
    }
    guard !Task.isCancelled else { throw ProcessDetailsIssue.cancelled }
    return directory
  }

  private func matches(_ identity: ProcessIdentity, _ stamp: NativeIdentityStamp) -> Bool {
    identity.pid > 0 && PortSocketObservation.sameInstance(identity, stamp.identity())
  }

  private func failure(_ issue: ProcessDetailsIssue, pid: Int32) -> ProcessDetailsResult {
    invalidateOtherInstances(of: pid, keeping: nil)
    return ProcessDetailsResult(identity: nil, issues: [issue], observedAt: clock.now())
  }

  private func invalidateOtherInstances(of pid: Int32, keeping stamp: NativeIdentityStamp?) {
    let expired = Set(
      cacheOrder.filter {
        ($0.pid == pid && $0 != stamp)
          || argumentsCache[$0].map { clock.now() >= $0.expiresAt } == true
      })
    for key in expired { argumentsCache.removeValue(forKey: key) }
    cacheOrder.removeAll { expired.contains($0) }
  }

  private func cache(_ summary: ProcessArgumentsSummary, for stamp: NativeIdentityStamp) {
    cacheOrder.removeAll { $0 == stamp }
    if argumentsCache[stamp] == nil, argumentsCache.count >= maximumCachedIdentities,
      let oldest = cacheOrder.first
    {
      argumentsCache.removeValue(forKey: oldest)
      cacheOrder.removeFirst()
    }
    argumentsCache[stamp] = CachedArguments(
      summary: summary, expiresAt: clock.now().addingTimeInterval(cacheLifetime))
    cacheOrder.append(stamp)
  }
}

public enum PortWebDestinationPolicy {
  /// URL and successful HTTP evidence must be supplied explicitly. Port numbers,
  /// process names, wildcards and authentication responses never infer a destination.
  public static func destination(
    explicitURL: String?, socket: PortSocketObservation, httpStatus: Int?, observedAt: Date,
    now: Date = Date()
  ) throws -> URL {
    guard let explicitURL, let httpStatus, (200...299).contains(httpStatus),
      now.timeIntervalSince(observedAt) >= 0, now.timeIntervalSince(observedAt) <= 30,
      PortsFiltering.isLoopback(socket),
      let url = try? LoopbackURLPolicy.validate(explicitURL),
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.path.isEmpty || components.path == "/",
      components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/",
      let host = components.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
      host == socket.address.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
      (components.port ?? (components.scheme == "https" ? 443 : 80)) == Int(socket.port)
    else { throw ProcessDetailsIssue.invalidWebDestination }
    return url
  }
}
