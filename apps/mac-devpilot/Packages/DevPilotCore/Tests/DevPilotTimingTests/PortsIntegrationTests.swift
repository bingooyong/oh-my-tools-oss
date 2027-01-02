import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("Ports owned native listeners", .serialized, .timeLimit(.minutes(1)))
struct PortsIntegrationTests {
  @Test func controlledScannerReadsOnlyOwnedListenersAndRemainsBounded() async throws {
    let fixture = try await OwnedPortFixture.launch(lifetimeMilliseconds: 30_000)
    let sibling = try await OwnedPortFixture.launch(lifetimeMilliseconds: 30_000)
    do {
      let record = fixture.record
      let executable = URL(fileURLWithPath: "/usr/sbin/lsof")
      let executor = ProcessExecutor(
        policy: try CommandPolicy(allowedExecutableURLs: [executable]),
        baseEnvironment: ["PATH": "/usr/bin:/bin:/usr/sbin", "LANG": "C"])
      let scanner = try LsofListenerScanner(executor: executor)
      try #require(await fixture.isRunning)
      let first = await scanner.scan(scope: .process(record.pid))
      #expect(first.isReady)
      #expect(Set(first.sockets.map(\.pid)) == [record.pid])
      #expect(Set(first.sockets.map(\.port)) == [record.port, record.secondPort])
      #expect(
        first.sockets.allSatisfy { $0.uid == record.effectiveUID && $0.address == "127.0.0.1" })
      #expect(first.sockets.count == 2)
      #expect(Set(first.sockets.map(\.fileDescriptor)).count == 2)

      let before = try descriptorCount()
      var cold: [Double] = []
      var warm: [Double] = []
      var timeouts = 0
      for index in 0..<40 {
        try #require(await fixture.isRunning)
        // Cold means a new scanner instance; this does not claim to flush OS caches.
        let candidate = index < 20 ? try LsofListenerScanner(executor: executor) : scanner
        let started = ContinuousClock.now
        let result = await candidate.scan(scope: .process(record.pid))
        let elapsed = started.duration(to: .now).components
        let milliseconds =
          Double(elapsed.seconds) * 1_000
          + Double(elapsed.attoseconds) / 1_000_000_000_000_000
        if index < 20 { cold.append(milliseconds) } else { warm.append(milliseconds) }
        if result.issues.contains(.timedOut) { timeouts += 1 }
        #expect(result.isReady)
        #expect(Set(result.sockets.map(\.port)) == [record.port, record.secondPort])
      }
      #expect(try descriptorCount() <= before + 2)
      #expect(await sibling.isRunning)
      #expect(timeouts == 0)
      func summary(_ values: [Double]) -> [String: Double] {
        let sorted = values.sorted()
        return ["p50Ms": sorted[9], "p95Ms": sorted[18], "maxMs": sorted[19]]
      }
      let evidence: [String: Any] = [
        "scope": "owned-helper-only", "samplesPerMode": 20,
        "coldMeaning": "new scanner instance; OS caches unchanged",
        "cold": summary(cold), "warm": summary(warm), "timeouts": timeouts,
        "ownedPID": record.pid, "startSeconds": record.startSeconds,
        "startMicroseconds": record.startMicroseconds, "siblingUnaffected": true,
        "cleanup": "private release file; finite lifetime; no cleanup signals",
      ]
      print(
        "Ports scan evidence: "
          + String(
            decoding: try JSONSerialization.data(
              withJSONObject: evidence, options: [.sortedKeys]), as: UTF8.self))
      await fixture.finish()
      await sibling.finish()
    } catch {
      await fixture.finish()
      await sibling.finish()
      throw error
    }
  }

  private func descriptorCount() throws -> Int {
    try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
  }
}
