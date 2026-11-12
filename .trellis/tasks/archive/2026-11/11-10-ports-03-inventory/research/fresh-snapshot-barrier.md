# Fresh scan barrier after an audit boundary

2026-11-10. Approved PORT-03/DP-06 integration repair; product policy and signal behavior are unchanged.

## Behavior gap and boundary

`snapshot(refresh: true, scope:)` intentionally joins a live scan, which may have started before an audit intent finished writing. Therefore that API alone cannot supply the mandatory second post-intent observation. The gap lives in the shared inventory flight coordination, not in the view or signal sender.

Only `PortInventoryService.swift` and its tests change. The action caller must use the new method after the boundary. This slice neither adds signals nor changes normal menu/status refresh behavior, caches, service ownership, policy or scanner execution.

## API

```swift
public protocol PortInventoryProviding: Sendable {
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot
  func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot
}
```

The concrete actor begins a new scan immediately if no flight exists. Otherwise it queues the caller for the next flight, which starts only after the existing flight completes/tears down. All callers queued before that next flight starts share it. A caller entering after it starts waits for a later flight. Existing display waiters continue receiving their own result; they are never cancelled merely to satisfy a new barrier.

The existing maximum of128 combined waiters per scope covers both current and next-flight waiters. Cancelling a next-flight caller removes only that consumer. Cancelling the last current-flight consumer permits teardown while preserving any next-flight consumers. Late output from cancelled flights remains excluded. No cached good rows are returned by `freshSnapshot`.

The protocol default supports existing injected providers by draining one live refresh, then requesting a second. It requires matching scope, non-stale snapshots, increasing generation and a different snapshotID; failure returns `.queryFailed` with zero sockets. This relies on the provider contract that a refresh generation identifies a genuine scan, not a relabelled cache. The production actor implements the stronger queued-flight guarantee directly.

Actions must still require expected scope, `!isStale`, `result.isReady`, current policy/association and exact identity. Fresh collection is a boundary guarantee, not action authorization or an atomic check-to-signal promise.

## Validation

Added nine `PortInventoryServiceTests` covering pre-boundary held output exclusion, shared next flight, later freshness boundaries, cancelled next waiter, cancelled current teardown with fresh survivor, last fresh consumer cleanup, waiter/scope bounds and failure preservation, default fallback generation/UUID/scope/stale rejection, and invalid/pre-cancelled callers.

Strict `swift-format lint` for both files and `git diff --check` passed. No Swift build or tests were run by this agent: the root session owns serialized compilation and fresh test evidence. A root build overlapping the initial test-first edit saw the not-yet-added method and failed compilation; this was integration sequencing, not a completed test result. Source handoff is now stable for the rerun.
