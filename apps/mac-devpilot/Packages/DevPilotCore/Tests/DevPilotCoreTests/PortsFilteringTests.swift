import Foundation
import Testing

@testable import DevPilotCore

private func filteringSocket(
  pid: Int32, port: UInt16, uid: UInt32 = 501, name: String = "Node 服务",
  descriptor: String = "3", address: String = "127.0.0.1", family: PortAddressFamily = .ipv4
) -> PortSocketObservation {
  PortSocketObservation(
    pid: pid, uid: uid, processName: name, fileDescriptor: descriptor, address: address,
    port: port, family: family)
}

private func filteringRows(_ sockets: [PortSocketObservation]) -> [PortRow] {
  PortScanSnapshot(
    result: ListenerScanResult(
      scope: .allVisible, observedAt: Date(timeIntervalSince1970: 100), elapsed: .zero,
      sockets: sockets, status: .ready), generation: 1
  ).rows
}

@Suite("local port list display projections")
struct PortsFilteringTests {
  @Test func searchesPortPIDAndUnicodeNameWithoutChangingSource() {
    let rows = filteringRows([
      filteringSocket(pid: 4242, port: 43123),
      filteringSocket(pid: 4243, port: 43124, name: "Python 代理"),
    ])
    for (query, expectedPID): (String, Int32) in [
      ("43123", 4242), ("4243", 4243), ("node", 4242), ("代理", 4243),
    ] {
      let result = PortsFiltering.apply(to: rows, options: .init(query: query, currentUserID: 501))
      #expect(result.map(\.pid) == [expectedPID])
    }
    #expect(
      PortsFiltering.apply(to: rows, options: .init(query: "unmatched", currentUserID: 501)).isEmpty
    )
    #expect(rows.count == 2)
  }

  @Test func filtersAreDisplayOnlyAndSameUserDoesNotImplyAssociation() {
    let rows = filteringRows([
      filteringSocket(pid: 4242, port: 43123),
      filteringSocket(pid: 4243, port: 43124, uid: 502),
      filteringSocket(pid: 4244, port: 43125, uid: 0),
    ])
    #expect(
      PortsFiltering.apply(to: rows, options: .init(filter: .currentUser, currentUserID: 501)).map(
        \.pid) == [4242])
    #expect(
      PortsFiltering.apply(to: rows, options: .init(filter: .associated, currentUserID: 501))
        .isEmpty)
    #expect(
      PortsFiltering.apply(
        to: rows, options: .init(filter: .associated, currentUserID: 501, associatedPIDs: [4243])
      ).map(\.pid) == [4243])
    #expect(
      PortsFiltering.apply(
        to: rows, options: .init(filter: .favorites, currentUserID: 501, favorites: [43124])
      ).map(\.pid) == [4243])
    #expect(
      PortsFiltering.apply(to: rows, options: .init(currentUserID: 501, showSystemProcesses: false))
        .map(\.pid) == [4242, 4243])
  }

  @Test func hiddenFamilyAndLoopbackDoNotMutateUnderlyingSocketSet() {
    let rows = filteringRows([
      filteringSocket(pid: 4242, port: 43123),
      filteringSocket(pid: 4242, port: 43123, descriptor: "4", address: "[::1]", family: .ipv6),
      filteringSocket(pid: 4243, port: 43124, address: "*"),
    ])
    let ipv4 = PortsFiltering.apply(to: rows, options: .init(currentUserID: 501, showIPv6: false))
    #expect(ipv4.first?.sockets.count == 1)
    #expect(rows.first?.sockets.count == 2)
    let publicOnly = PortsFiltering.apply(
      to: rows, options: .init(currentUserID: 501, showLoopback: false))
    #expect(publicOnly.map(\.pid) == [4243])
    #expect(PortsFiltering.isLoopback(filteringSocket(pid: 42, port: 42, address: "127.10.20.30")))
    #expect(
      PortsFiltering.isLoopback(
        filteringSocket(pid: 42, port: 42, address: "[::ffff:127.0.0.1]", family: .ipv6)))
    #expect(
      !PortsFiltering.isLoopback(
        filteringSocket(pid: 42, port: 42, address: "[fe80::1%lo0]", family: .ipv6)))
  }

  @Test func associatedAndFavoriteOrderingStillKeepsDistinctPIDs() {
    let rows = filteringRows([
      filteringSocket(pid: 4242, port: 43123),
      filteringSocket(pid: 4243, port: 43124),
      filteringSocket(pid: 4244, port: 43125),
      filteringSocket(pid: 4245, port: 43124),
    ])
    let ordered = PortsFiltering.apply(
      to: rows, options: .init(currentUserID: 501, favorites: [43124], associatedPIDs: [4244]))
    #expect(ordered.map(\.pid) == [4244, 4243, 4245, 4242])
    let unassociatedFirst = PortsFiltering.apply(
      to: rows,
      options: .init(
        currentUserID: 501, favorites: [43124], associatedPIDs: [4244], showAssociatedFirst: false))
    #expect(unassociatedFirst.map(\.pid) == [4243, 4245, 4242, 4244])
  }

  @Test func filtersFiveThousandRowsWithinLocalBudget() {
    // Deterministic seed 42; no subprocess scan or per-row process metadata is involved.
    var sockets: [PortSocketObservation] = []
    sockets.reserveCapacity(5_000)
    for index in 0..<5_000 {
      let uid: UInt32 = index % 7 == 0 ? 502 : 501
      let name = "Node 服务 \((index * 42) % 997)"
      sockets.append(
        filteringSocket(
          pid: Int32(10_000 + index), port: UInt16(10_000 + index), uid: uid, name: name))
    }
    let rows = filteringRows(sockets)
    #expect(rows.count == 5_000)
    let options = PortsFilterOptions(query: "Node", currentUserID: 501)
    var milliseconds: [Double] = []
    for _ in 0..<25 {
      let started = ContinuousClock.now
      let filtered = PortsFiltering.apply(to: rows, options: options)
      let components = started.duration(to: ContinuousClock.now).components
      milliseconds.append(
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15)
      #expect(filtered.count == 5_000)
    }
    milliseconds.sort()
    let p95 = milliseconds[Int(ceil(Double(milliseconds.count) * 0.95)) - 1]
    print(
      "Ports filtering: seed=42 rows=5000 samples=25 p50Ms=\(milliseconds[12]) p95Ms=\(p95) maxMs=\(milliseconds[24]); OS=\(ProcessInfo.processInfo.operatingSystemVersionString)"
    )
    #expect(p95 < 300)
  }
}
