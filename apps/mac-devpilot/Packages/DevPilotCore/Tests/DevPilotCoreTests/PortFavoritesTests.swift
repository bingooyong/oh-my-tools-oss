import Foundation
import Testing

@testable import DevPilotCore

@Suite("Port favorites presence and changes")
struct PortFavoritesTests {
  private func snapshot(
    ports: [UInt16], generation: UInt64, status: ListenerScanStatus = .ready,
    stale: Bool = false, scope: PortScanScope = .allVisible
  ) -> PortScanSnapshot {
    PortScanSnapshot(
      result: ListenerScanResult(
        scope: scope, observedAt: Date(), elapsed: .zero,
        sockets: ports.enumerated().map { index, port in
          PortSocketObservation(
            pid: Int32(4000 + index), uid: 501, processName: "fixture", fileDescriptor: "3",
            address: "127.0.0.1", port: port, family: .ipv4)
        }, status: status), generation: generation, isStale: stale)
  }

  @Test func noListenerIsNeutralOnlyWithCompleteFreshGlobalInventory() {
    #expect(PortFavorites.summaries(favorites: [3000], snapshot: nil).first?.presence == .unknown)
    #expect(
      PortFavorites.summaries(favorites: [3000], snapshot: snapshot(ports: [], generation: 1))
        .first?.presence == .notListening)
    for value in [
      snapshot(ports: [], generation: 2, status: .partial),
      snapshot(ports: [], generation: 3, stale: true),
      snapshot(ports: [], generation: 4, scope: .port(3000)),
    ] {
      #expect(
        PortFavorites.summaries(favorites: [3000], snapshot: value).first?.presence == .unknown)
    }
  }

  @Test func favoritesRetainAllListenerPIDsAndNeverImplyOwnership() {
    let summaries = PortFavorites.summaries(
      favorites: [3000, 5000, 3000], snapshot: snapshot(ports: [3000, 3000], generation: 1))
    #expect(summaries.map(\.port) == [3000, 5000])
    #expect(summaries[0].listenerPIDs == [4000, 4001])
    #expect(summaries[0].presence == .listening)
    #expect(summaries[1].presence == .notListening)
  }

  @Test func firstSnapshotAndPartialGapsDoNotAnnounceDisappearance() {
    var tracker = PortFavoritesTracker()
    #expect(
      tracker.update(snapshot: snapshot(ports: [3000], generation: 1), favorites: [3000]).isEmpty)
    #expect(
      tracker.update(
        snapshot: snapshot(ports: [], generation: 2, status: .partial), favorites: [3000]
      ).isEmpty)
    #expect(tracker.update(snapshot: snapshot(ports: [], generation: 3), favorites: [3000]).isEmpty)
    let changes = tracker.update(
      snapshot: snapshot(ports: [3000], generation: 4), favorites: [3000])
    #expect(changes.count == 1 && changes[0].kind == .appeared && changes[0].port == 3000)
    #expect(
      tracker.update(snapshot: snapshot(ports: [], generation: 5), favorites: [3000]).first?.kind
        == .disappeared)
  }

  @Test func oldGenerationAndScopedQueriesCannotReplaceGlobalBaseline() {
    var tracker = PortFavoritesTracker()
    _ = tracker.update(snapshot: snapshot(ports: [3000], generation: 10), favorites: [3000])
    #expect(tracker.update(snapshot: snapshot(ports: [], generation: 9), favorites: [3000]).isEmpty)
    #expect(
      tracker.update(
        snapshot: snapshot(ports: [], generation: 11, scope: .process(4000)), favorites: [3000]
      ).isEmpty)
    #expect(
      tracker.update(snapshot: snapshot(ports: [], generation: 12), favorites: [3000]).first?.kind
        == .disappeared)
  }

  @Test func newlyFavoritedPortAndStaleRefreshStartANewBaseline() {
    var tracker = PortFavoritesTracker()
    _ = tracker.update(snapshot: snapshot(ports: [], generation: 1), favorites: [])
    #expect(
      tracker.update(snapshot: snapshot(ports: [3000], generation: 2), favorites: [3000]).isEmpty)
    #expect(
      tracker.update(
        snapshot: snapshot(ports: [3000], generation: 3, stale: true), favorites: [3000]
      ).isEmpty)
    #expect(tracker.update(snapshot: snapshot(ports: [], generation: 4), favorites: [3000]).isEmpty)
    tracker.reset()
    #expect(
      tracker.update(snapshot: snapshot(ports: [3000], generation: 1), favorites: [3000]).isEmpty)
  }
}
