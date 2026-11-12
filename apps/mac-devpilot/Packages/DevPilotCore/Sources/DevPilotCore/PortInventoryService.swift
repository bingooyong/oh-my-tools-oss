import Foundation

public protocol PortInventoryProviding: Sendable {
  /// A refresh joins or starts a live query; it may have begun before this call.
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot

  /// Returns evidence from a query started after this call entered the provider.
  /// Safety actions use this after each mutation/audit boundary, then still require
  /// the expected scope, !isStale and result.isReady before authorizing an action.
  func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot
}

extension PortInventoryProviding {
  /// Compatibility for providers with sequential refresh generations. Draining one
  /// refresh before requesting another excludes any flight predating this call.
  /// Providers must not manufacture advancing generations for cached results.
  public func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot {
    guard scope.isValid else { return freshQueryRejected(scope: scope, issue: .invalidScope) }
    guard !Task.isCancelled else { return freshQueryRejected(scope: scope, issue: .cancelled) }
    let drained = await snapshot(refresh: true, scope: scope)
    guard !Task.isCancelled else { return freshQueryRejected(scope: scope, issue: .cancelled) }
    let fresh = await snapshot(refresh: true, scope: scope)
    guard !Task.isCancelled else { return freshQueryRejected(scope: scope, issue: .cancelled) }
    guard drained.result.scope == scope, !drained.isStale,
      fresh.result.scope == scope, !fresh.isStale,
      fresh.generation > drained.generation, fresh.snapshotID != drained.snapshotID
    else { return freshQueryRejected(scope: scope, issue: .queryFailed) }
    return fresh
  }
}

private func freshQueryRejected(scope: PortScanScope, issue: ScanIssue) -> PortScanSnapshot {
  PortScanSnapshot(
    result: ListenerScanResult(
      scope: scope, observedAt: Date(), elapsed: .zero, sockets: [],
      status: issue == .cancelled ? .cancelled : .failed, issues: [issue]),
    generation: 0)
}

/// One scope owns one scan. Cancelling a view releases only that view's consumer;
/// another consumer (including an explicit action) keeps the scan alive.
public actor PortInventoryService: PortInventoryProviding {
  private typealias Waiter = CheckedContinuation<PortScanSnapshot, Never>

  private struct Flight {
    let id: UUID
    let generation: UInt64
    let task: Task<Void, Never>
    var waiters: [UUID: Waiter]
    // Fresh-boundary callers and callers arriving during cancellation receive
    // only the next flight, which starts after this flight finishes teardown.
    var retryWaiters: [UUID: Waiter] = [:]
    var cancelling = false
  }

  private struct Cached {
    let latest: PortScanSnapshot
    let display: PortScanSnapshot
    let good: PortScanSnapshot?
  }

  private let scanner: any ListenerScanning
  private let clock: any DomainClock
  private let maximumCachedScopes: Int
  private let maximumConcurrentScopes: Int
  private let maximumWaitersPerScope = 128
  private var flights: [PortScanScope: Flight] = [:]
  private var cache: [PortScanScope: Cached] = [:]
  private var cacheOrder: [PortScanScope] = []
  private var generation: UInt64 = 0

  public init(
    scanner: any ListenerScanning, maximumCachedScopes: Int = 16,
    maximumConcurrentScopes: Int = 4, clock: any DomainClock = SystemDomainClock()
  ) {
    self.scanner = scanner
    self.clock = clock
    self.maximumCachedScopes = min(max(maximumCachedScopes, 2), 64)
    self.maximumConcurrentScopes = min(max(maximumConcurrentScopes, 1), 16)
  }

  /// refresh=true always joins/starts a live query and never substitutes cached good data.
  /// A caller must also require !isStale, result.isReady and the expected scope before actions.
  public func snapshot(refresh: Bool = true, scope: PortScanScope = .allVisible) async
    -> PortScanSnapshot
  {
    await request(refresh: refresh, scope: scope, requiresNewFlight: false)
  }

  public func freshSnapshot(scope: PortScanScope = .allVisible) async -> PortScanSnapshot {
    await request(refresh: true, scope: scope, requiresNewFlight: true)
  }

  private func request(refresh: Bool, scope: PortScanScope, requiresNewFlight: Bool) async
    -> PortScanSnapshot
  {
    guard scope.isValid else { return rejected(scope: scope, issue: .invalidScope) }
    guard !Task.isCancelled else { return rejected(scope: scope, issue: .cancelled) }
    if !refresh, let cached = cachedDisplay(scope: scope) { return cached }
    let waiterID = UUID()
    let received = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled else {
          continuation.resume(returning: rejected(scope: scope, issue: .cancelled))
          return
        }
        enqueue(continuation, id: waiterID, scope: scope, requiresNewFlight: requiresNewFlight)
      }
    } onCancel: {
      Task { await self.cancel(waiterID: waiterID, scope: scope) }
    }
    return Task.isCancelled
      ? rejected(scope: scope, issue: .cancelled, generation: received.generation) : received
  }

  /// Display-only fallback preserves the timestamp of old rows and marks them stale.
  /// Failure issues/status remain visible; old rows never become a ready fresh result.
  public func cachedDisplay(scope: PortScanScope = .allVisible) -> PortScanSnapshot? {
    guard let entry = cache[scope] else { return nil }
    touch(scope)
    return entry.display
  }

  public func latestSnapshot(scope: PortScanScope = .allVisible) -> PortScanSnapshot? {
    cache[scope]?.latest
  }

  var activeQueryCount: Int { flights.count }
  var activeConsumerCount: Int {
    flights.values.reduce(0) { $0 + $1.waiters.count + $1.retryWaiters.count }
  }
  var cachedScopeCount: Int { cache.count }

  private func enqueue(
    _ waiter: Waiter, id: UUID, scope: PortScanScope, requiresNewFlight: Bool
  ) {
    if var flight = flights[scope] {
      guard flight.waiters.count + flight.retryWaiters.count < maximumWaitersPerScope else {
        waiter.resume(returning: rejected(scope: scope, issue: .queryFailed))
        return
      }
      if flight.cancelling || requiresNewFlight {
        // A reopening menu or explicit freshness barrier waits for teardown, then
        // joins a new query. Neither receives this existing flight as its evidence.
        flight.retryWaiters[id] = waiter
      } else {
        flight.waiters[id] = waiter
      }
      flights[scope] = flight
      return
    }
    guard flights.count < maximumConcurrentScopes else {
      waiter.resume(returning: rejected(scope: scope, issue: .queryFailed))
      return
    }
    start(scope: scope, waiters: [id: waiter])
  }

  private func start(scope: PortScanScope, waiters: [UUID: Waiter]) {
    guard generation < .max else {
      for waiter in waiters.values {
        waiter.resume(returning: rejected(scope: scope, issue: .queryFailed))
      }
      return
    }
    generation += 1
    let currentGeneration = generation
    let flightID = UUID()
    let task = Task {
      let result = await scanner.scan(scope: scope)
      complete(result, scope: scope, flightID: flightID, generation: currentGeneration)
    }
    flights[scope] = Flight(
      id: flightID, generation: currentGeneration, task: task, waiters: waiters)
  }

  private func cancel(waiterID: UUID, scope: PortScanScope) {
    guard var flight = flights[scope] else { return }
    let waiter =
      flight.waiters.removeValue(forKey: waiterID)
      ?? flight.retryWaiters.removeValue(forKey: waiterID)
    guard let waiter else { return }
    waiter.resume(
      returning: rejected(scope: scope, issue: .cancelled, generation: flight.generation))
    if flight.waiters.isEmpty && !flight.cancelling {
      flight.cancelling = true
      flight.task.cancel()
    }
    flights[scope] = flight
  }

  private func complete(
    _ result: ListenerScanResult, scope: PortScanScope, flightID: UUID, generation: UInt64
  ) {
    guard let flight = flights[scope], flight.id == flightID else { return }
    flights.removeValue(forKey: scope)
    if !flight.cancelling {
      let snapshot: PortScanSnapshot
      if result.scope == scope {
        snapshot = PortScanSnapshot(result: result, generation: generation)
      } else {
        snapshot = rejected(scope: scope, issue: .invalidScope, generation: generation)
      }
      // Publish the matching generation before resuming any joined caller.
      publish(snapshot, scope: scope)
      for waiter in flight.waiters.values { waiter.resume(returning: snapshot) }
    }
    if !flight.retryWaiters.isEmpty {
      start(scope: scope, waiters: flight.retryWaiters)
    }
  }

  private func publish(_ snapshot: PortScanSnapshot, scope: PortScanScope) {
    guard cache[scope].map({ $0.latest.generation < snapshot.generation }) ?? true else { return }
    let previousGood = cache[scope]?.good
    let good = snapshot.result.isReady ? snapshot : previousGood
    let display: PortScanSnapshot
    if !snapshot.result.isReady, snapshot.result.sockets.isEmpty, let previousGood {
      let result = ListenerScanResult(
        scope: scope, observedAt: previousGood.result.observedAt, elapsed: snapshot.result.elapsed,
        sockets: previousGood.result.sockets, status: snapshot.result.status,
        coverage: snapshot.result.coverage, issues: snapshot.result.issues)
      display = PortScanSnapshot(
        result: result, generation: snapshot.generation, snapshotID: previousGood.snapshotID,
        isStale: true)
    } else {
      display = snapshot
    }
    if cache[scope] == nil && cache.count >= maximumCachedScopes {
      // Preserve the full inventory when bounded process/port queries churn the cache.
      guard let victim = cacheOrder.first(where: { $0 != .allVisible }) else { return }
      cache.removeValue(forKey: victim)
      cacheOrder.removeAll { $0 == victim }
    }
    cache[scope] = Cached(latest: snapshot, display: display, good: good)
    touch(scope)
  }

  private func touch(_ scope: PortScanScope) {
    cacheOrder.removeAll { $0 == scope }
    cacheOrder.append(scope)
  }

  private func rejected(scope: PortScanScope, issue: ScanIssue, generation: UInt64? = nil)
    -> PortScanSnapshot
  {
    PortScanSnapshot(
      result: ListenerScanResult(
        scope: scope, observedAt: clock.now(), elapsed: .zero, sockets: [],
        status: issue == .cancelled ? .cancelled : .failed, issues: [issue]),
      generation: generation ?? self.generation)
  }
}
