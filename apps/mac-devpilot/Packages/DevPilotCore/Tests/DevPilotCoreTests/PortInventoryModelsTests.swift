import Foundation
import Testing

@testable import DevPilotCore

private func modelSocket(
  pid: Int32 = 42, descriptor: String = "3", family: PortAddressFamily = .ipv4,
  port: UInt16 = 43123, identity: ProcessIdentity? = nil
) -> PortSocketObservation {
  PortSocketObservation(
    pid: pid, uid: 501, processName: "fixture", fileDescriptor: descriptor,
    address: family == .ipv4 ? "127.0.0.1" : "[::1]", port: port, family: family,
    identity: identity)
}

private func modelScan(
  sockets: [PortSocketObservation] = [modelSocket()], status: ListenerScanStatus = .ready,
  issues: [ScanIssue] = [], scope: PortScanScope = .allVisible
) -> ListenerScanResult {
  ListenerScanResult(
    scope: scope, observedAt: Date(timeIntervalSince1970: 1_800_000_000), elapsed: .milliseconds(1),
    sockets: sockets, status: status, issues: issues)
}

private struct ModelScanner: ListenerScanning {
  let result: ListenerScanResult
  func scan(scope: PortScanScope) async -> ListenerScanResult { result }
}

@Suite("rich port observations and legacy compatibility")
struct PortInventoryModelsTests {
  @Test func oldCodableFixturePreservesExactShapeAndRequiredIdentity() throws {
    let fixture = Data(
      """
      {"pid":42,"fileDescriptor":"3","address":"127.0.0.1","port":43123,
       "identity":{"pid":42,"uid":501,"startedAt":0,"executableURL":"file:///tmp/fixture"}}
      """.utf8)
    let listener = try JSONDecoder().decode(PortListener.self, from: fixture)
    #expect(listener.pid == 42)
    #expect(listener.identity?.uid == 501)
    #expect(listener.identity?.workingDirectoryURL == nil)
    let encoded = try JSONEncoder().encode(listener)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(Set(object.keys) == ["pid", "fileDescriptor", "address", "port", "identity"])
    let identity = try #require(object["identity"] as? [String: Any])
    #expect(Set(identity.keys) == ["pid", "uid", "startedAt", "executableURL"])
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(
        ProcessIdentity.self,
        from: Data("{\"pid\":42,\"startedAt\":0,\"executableURL\":\"file:///tmp/fixture\"}".utf8))
    }
  }

  @Test func legacyAdapterPreservesAllOriginalFields() async {
    let identity = ProcessIdentity(
      pid: 42, uid: 501, startedAt: Date(timeIntervalSince1970: 100),
      executableURL: URL(fileURLWithPath: "/tmp/fixture"))
    let socket = modelSocket(identity: identity)
    let result = await LegacyPortInspector(
      scanner: ModelScanner(result: modelScan(sockets: [socket]))
    )
    .inspect()
    #expect(result.isComplete)
    #expect(
      result.listeners == [
        PortListener(
          pid: socket.pid, fileDescriptor: socket.fileDescriptor, address: socket.address,
          port: socket.port, identity: identity)
      ])
  }

  @Test func legacyAdapterNeverTurnsIncompleteEvidenceIntoSuccess() async {
    let cases: [(ListenerScanStatus, [ScanIssue], DomainError)] = [
      (.partial, [.permissionDenied], .queryFailed),
      (.failed, [.timedOut], .timedOut),
      (.cancelled, [], .cancelled),
      (.failed, [.toolUnavailable], .missingTool),
      (.partial, [.malformedRecord], .malformedOutput),
      (.ready, [.incomplete], .queryFailed),
      (.failed, [], .queryFailed),
    ]
    for (status, issues, expected) in cases {
      let result = await LegacyPortInspector(
        scanner: ModelScanner(result: modelScan(status: status, issues: issues))
      ).inspect()
      #expect(!result.isComplete)
      #expect(result.error == expected)
      #expect(result.listeners.count == 1)
    }
    let wrongScope = await LegacyPortInspector(
      scanner: ModelScanner(result: modelScan(scope: .port(43123)))
    ).inspect()
    #expect(wrongScope.error == .contradictoryEvidence)
    #expect(wrongScope.listeners.isEmpty)
  }

  @Test func scopedQueriesValidatePortsAndPositiveActionPIDs() async {
    #expect(PortScanScope.allVisible.isValid)
    #expect(PortScanScope.port(65535).isValid)
    #expect(!PortScanScope.port(0).isValid)
    for pid: Int32 in [-1, 0, 1] { #expect(!PortScanScope.process(pid).isValid) }
    #expect(PortScanScope.process(2).isValid)
    let invalid = await LegacyPortInspector(
      scanner: ModelScanner(result: modelScan()), scope: .port(0)
    ).inspect()
    #expect(invalid.error == .invalidRequest)
  }

  @Test func rowGroupingPreservesFDsAndSeparatesPIDsAndPorts() throws {
    let snapshot = PortScanSnapshot(
      result: modelScan(sockets: [
        modelSocket(), modelSocket(descriptor: "4", family: .ipv6),
        modelSocket(pid: 43), modelSocket(descriptor: "5", port: 43124),
      ]), generation: 1)
    #expect(snapshot.rows.count == 3)
    let grouped = try #require(snapshot.rows.first { $0.pid == 42 && $0.port == 43123 })
    #expect(grouped.sockets.count == 2)
    #expect(grouped.sockets.map(\.fileDescriptor) == ["3", "4"])
    #expect(grouped.sockets.map(\.family) == [.ipv4, .ipv6])
  }

  @Test func unknownBirthNeverKeepsSelectionAcrossSnapshots() throws {
    let first = PortScanSnapshot(result: modelScan(), generation: 1)
    let second = PortScanSnapshot(result: modelScan(), generation: 2)
    #expect(first.rows.first?.id != second.rows.first?.id)
    #expect(first.rows.first?.id == first.rows.first?.id)
    let stamp = NativeIdentityStamp(
      pid: 42, realUID: 501, effectiveUID: 501, startSeconds: 1_800_000_000,
      startMicroseconds: 123456, executableURL: URL(fileURLWithPath: "/tmp/fixture"))
    let knownFirst = PortRow.group(snapshot: first, identities: [42: stamp])
    let knownSecond = PortRow.group(snapshot: second, identities: [42: stamp])
    #expect(knownFirst.first?.id == knownSecond.first?.id)
    #expect(knownFirst.first?.id != first.rows.first?.id)
    let reused = NativeIdentityStamp(
      pid: 42, realUID: 501, effectiveUID: 501, startSeconds: 1_800_000_000,
      startMicroseconds: 123457, executableURL: stamp.executableURL)
    #expect(
      PortRow.group(snapshot: second, identities: [42: reused]).first?.id != knownFirst.first?.id)
  }

  @Test func contradictoryKnownBirthsNeverMergeUnderAnObservedPIDKey() {
    let original = ProcessIdentity(
      pid: 42, uid: 501, startedAt: Date(timeIntervalSince1970: 100),
      executableURL: URL(fileURLWithPath: "/tmp/fixture"))
    let replacement = ProcessIdentity(
      pid: 42, uid: 501, startedAt: Date(timeIntervalSince1970: 101),
      executableURL: original.executableURL)
    let scan = modelScan(sockets: [
      modelSocket(identity: original), modelSocket(descriptor: "4", identity: replacement),
      modelSocket(pid: 43),
    ])
    #expect(scan.status == .partial)
    #expect(scan.issues.contains(.contradictoryIdentity))
    #expect(scan.sockets.count == 3)
    #expect(PortScanSnapshot(result: scan, generation: 1).rows.map(\.pid) == [43])
  }
}
