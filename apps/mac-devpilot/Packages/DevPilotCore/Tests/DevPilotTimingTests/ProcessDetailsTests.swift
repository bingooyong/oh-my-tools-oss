import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private func detailStamp(
  pid: Int32 = 4242, seconds: UInt64 = 1_700_000_000, micros: UInt64 = 123_457
)
  -> NativeIdentityStamp
{
  NativeIdentityStamp(
    pid: pid, realUID: 501, effectiveUID: 501, startSeconds: seconds, startMicroseconds: micros,
    executableURL: URL(fileURLWithPath: "/synthetic/bin/tool"))
}

private func detailMetadata(
  _ stamp: NativeIdentityStamp, directory: URL? = nil,
  issue: ProcessDetailsIssue? = nil
) -> NativeProcessMetadata {
  NativeProcessMetadata(
    stamp: stamp, parentPID: 42, workingDirectoryURL: directory, workingDirectoryIssue: issue)
}

private final class DetailInspectorFixture: NativeProcessMetadataInspecting, @unchecked Sendable {
  private let lock = NSLock()
  private var current: NativeProcessMetadata
  private var sequence: [Result<NativeIdentityStamp, ProcessDetailsIssue>] = []
  private var stampReads = 0
  private var metadataReads = 0

  init(_ metadata: NativeProcessMetadata) { current = metadata }

  func configure(
    _ metadata: NativeProcessMetadata,
    sequence: [Result<NativeIdentityStamp, ProcessDetailsIssue>] = []
  ) {
    lock.lock()
    defer { lock.unlock() }
    current = metadata
    self.sequence = sequence
  }

  func stamp(for pid: Int32) throws -> NativeIdentityStamp {
    lock.lock()
    defer { lock.unlock() }
    stampReads += 1
    return try sequence.isEmpty ? current.stamp : sequence.removeFirst().get()
  }

  func metadata(for pid: Int32) throws -> NativeProcessMetadata {
    lock.lock()
    defer { lock.unlock() }
    metadataReads += 1
    return current
  }

  var counts: (stamp: Int, metadata: Int) {
    lock.lock()
    defer { lock.unlock() }
    return (stampReads, metadataReads)
  }
}

private final class DetailArgumentsFixture: ProcessArgumentReading, @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0
  let summary: ProcessArgumentsSummary
  init(
    summary: ProcessArgumentsSummary = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["program", "--watch", "SYNTHETIC_SECRET"]))
  ) { self.summary = summary }
  func arguments(for pid: Int32) -> ProcessArgumentsSummary {
    lock.lock()
    defer { lock.unlock() }
    calls += 1
    return summary
  }
  var readCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return calls
  }
}

private final class DetailClockFixture: DomainClock, @unchecked Sendable {
  private let lock = NSLock()
  private var value = Date(timeIntervalSince1970: 1_700_000_000)
  func now() -> Date {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
  func advance(_ seconds: TimeInterval) {
    lock.lock()
    defer { lock.unlock() }
    value.addTimeInterval(seconds)
  }
}

@Suite("Process details on-demand identity and privacy", .serialized)
struct ProcessDetailsTests {
  @Test func identificationDoesNotCollectDirectoryOrArguments() async throws {
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(detailMetadata(stamp))
    let arguments = DetailArgumentsFixture()
    let provider = ProcessDetailsProvider(inspector: inspector, argumentReader: arguments)
    #expect(try await provider.identity(for: stamp.pid) == stamp.identity())
    #expect(inspector.counts.metadata == 0)
    #expect(arguments.readCount == 0)
  }

  @Test func collapsedDetailsNeverReadArgumentsAndPreserveIndependentCwdFailure() async {
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(detailMetadata(stamp, issue: .permissionDenied))
    let arguments = DetailArgumentsFixture()
    let provider = ProcessDetailsProvider(inspector: inspector, argumentReader: arguments)
    let result = await provider.details(identity: stamp.identity())
    #expect(result.identity == stamp.identity())
    #expect(result.parentPID == 42 && result.realUID == 501 && result.effectiveUID == 501)
    #expect(result.workingDirectoryURL == nil)
    #expect(result.issues == [.permissionDenied])
    #expect(result.arguments == .notRequested && arguments.readCount == 0)
  }

  @Test func expandedArgumentsAreHiddenBeforeResultAndCache() async {
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(detailMetadata(stamp))
    let arguments = DetailArgumentsFixture()
    let provider = ProcessDetailsProvider(inspector: inspector, argumentReader: arguments)
    let first = await provider.details(identity: stamp.identity(), includeArguments: true)
    let second = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(first.arguments.displayText == "[已隐藏] [已隐藏] [已隐藏]")
    #expect(second.arguments == first.arguments)
    #expect(arguments.readCount == 1)
  }

  @Test func unavailableArgumentsDoNotHideAvailableIdentity() async {
    let stamp = detailStamp()
    let provider = ProcessDetailsProvider(
      inspector: DetailInspectorFixture(detailMetadata(stamp)),
      argumentReader: DetailArgumentsFixture(summary: .unavailable))
    let result = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(result.identity == stamp.identity())
    #expect(result.arguments == .unavailable)
    #expect(result.issues == [.argumentsUnavailable])
  }

  @Test func staleIdentityNeverFetchesArgumentsOrPublishesNewProcessDetails() async {
    let stamp = detailStamp()
    let replacement = detailStamp(seconds: stamp.startSeconds + 1)
    let inspector = DetailInspectorFixture(detailMetadata(replacement))
    let arguments = DetailArgumentsFixture()
    let provider = ProcessDetailsProvider(inspector: inspector, argumentReader: arguments)
    let result = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(result.identity == nil && result.issues == [.identityChanged])
    #expect(result.arguments.displayText == nil && arguments.readCount == 0)
  }

  @Test func identityChangeDuringMetadataOrArgumentsDropsEntireResponse() async {
    let stamp = detailStamp()
    let replacement = detailStamp(micros: stamp.startMicroseconds + 1)
    for changedDuringMetadata in [true, false] {
      let inspector = DetailInspectorFixture(detailMetadata(stamp))
      inspector.configure(
        detailMetadata(changedDuringMetadata ? replacement : stamp),
        sequence: [.success(stamp), .success(replacement)])
      let provider = ProcessDetailsProvider(
        inspector: inspector, argumentReader: DetailArgumentsFixture())
      let result = await provider.details(identity: stamp.identity(), includeArguments: true)
      #expect(result.identity == nil && result.issues == [.identityChanged])
      #expect(result.arguments == .notRequested)
    }
  }

  @Test func realUIDChangeInvalidatesEvenWhenPublicDisplayIdentityWouldMatch() async {
    let stamp = detailStamp()
    let changed = NativeIdentityStamp(
      pid: stamp.pid, realUID: 0, effectiveUID: stamp.effectiveUID,
      startSeconds: stamp.startSeconds,
      startMicroseconds: stamp.startMicroseconds, executableURL: stamp.executableURL)
    let inspector = DetailInspectorFixture(detailMetadata(stamp))
    inspector.configure(detailMetadata(stamp), sequence: [.success(stamp), .success(changed)])
    let provider = ProcessDetailsProvider(
      inspector: inspector, argumentReader: DetailArgumentsFixture())
    let result = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(result.identity == nil && result.issues == [.identityChanged])
  }

  @Test func argumentCacheExpiresWithoutExtendingOnHits() async {
    let stamp = detailStamp()
    let arguments = DetailArgumentsFixture()
    let clock = DetailClockFixture()
    let provider = ProcessDetailsProvider(
      inspector: DetailInspectorFixture(detailMetadata(stamp)), argumentReader: arguments,
      clock: clock)
    _ = await provider.details(identity: stamp.identity(), includeArguments: true)
    clock.advance(1)
    _ = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(arguments.readCount == 1)
    clock.advance(1.1)
    _ = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(arguments.readCount == 2)
  }

  @Test func replacementAndCapacityEvictCachedArguments() async {
    let first = detailStamp()
    let second = detailStamp(pid: 5000)
    let inspector = DetailInspectorFixture(detailMetadata(first))
    let arguments = DetailArgumentsFixture()
    let provider = ProcessDetailsProvider(
      inspector: inspector, argumentReader: arguments, maximumCachedIdentities: 1)
    _ = await provider.details(identity: first.identity(), includeArguments: true)
    inspector.configure(detailMetadata(second))
    _ = await provider.details(identity: second.identity(), includeArguments: true)
    inspector.configure(detailMetadata(first))
    _ = await provider.details(identity: first.identity(), includeArguments: true)
    #expect(arguments.readCount == 3)
    let replacement = detailStamp(seconds: first.startSeconds + 1)
    inspector.configure(detailMetadata(replacement))
    _ = await provider.details(identity: replacement.identity(), includeArguments: true)
    #expect(arguments.readCount == 4)
  }

  @Test func cwdRefreshDoesNotReuseAStaleCachedPath() async {
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(
      detailMetadata(stamp, directory: URL(fileURLWithPath: "/first")))
    let provider = ProcessDetailsProvider(
      inspector: inspector, argumentReader: DetailArgumentsFixture())
    _ = await provider.details(identity: stamp.identity(), includeArguments: true)
    inspector.configure(detailMetadata(stamp, directory: URL(fileURLWithPath: "/second")))
    let result = await provider.details(identity: stamp.identity(), includeArguments: true)
    #expect(result.workingDirectoryURL?.path == "/second")
  }

  @Test func invalidAndExitedIdentitiesAreTypedFailures() async throws {
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(detailMetadata(stamp))
    let provider = ProcessDetailsProvider(
      inspector: inspector, argumentReader: DetailArgumentsFixture())
    await #expect(throws: ProcessDetailsIssue.invalidPID) { try await provider.identity(for: -1) }
    #expect(inspector.counts.stamp == 0)
    inspector.configure(detailMetadata(stamp), sequence: [.failure(.exited)])
    let result = await provider.details(identity: stamp.identity())
    #expect(result.identity == nil && result.issues == [.exited])
  }

  @Test func cancellationBeforeRequestDoesNotReadNativeMetadataOrArguments() async {
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(detailMetadata(stamp))
    let arguments = DetailArgumentsFixture()
    let provider = ProcessDetailsProvider(inspector: inspector, argumentReader: arguments)
    let task = Task {
      try? await Task.sleep(for: .seconds(60))
      return await provider.details(identity: stamp.identity(), includeArguments: true)
    }
    task.cancel()
    let result = await task.value
    #expect(result.issues == [.cancelled] && result.identity == nil)
    #expect(inspector.counts.stamp == 0 && inspector.counts.metadata == 0)
    #expect(arguments.readCount == 0)
  }

  @Test func directoryOpenRechecksIdentityAndRequiresExistingLocalDirectory() async throws {
    let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: temporaryDirectory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
    let directory = temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
    let stamp = detailStamp()
    let inspector = DetailInspectorFixture(detailMetadata(stamp, directory: directory))
    let provider = ProcessDetailsProvider(
      inspector: inspector, argumentReader: DetailArgumentsFixture())
    #expect(try await provider.validatedDirectory(identity: stamp.identity()) == directory)
    inspector.configure(
      detailMetadata(stamp, directory: directory), sequence: [.success(detailStamp(seconds: 1))])
    await #expect(throws: ProcessDetailsIssue.identityChanged) {
      try await provider.validatedDirectory(identity: stamp.identity())
    }
    inspector.configure(
      detailMetadata(stamp, directory: directory.appendingPathComponent("missing")))
    await #expect(throws: ProcessDetailsIssue.invalidDirectory) {
      try await provider.validatedDirectory(identity: stamp.identity())
    }
  }

  @Test func pathsAllowLiteralSpacesQuotesAndUnicodeButRejectControlBytes() {
    let literal = "/synthetic/雪 'quotes';literal"
    #expect(NativeProcessReader.absolutePath(Array(literal.utf8) + [0])?.path == literal)
    for bytes in [Array("relative".utf8) + [0], Array("/bad\npath".utf8) + [0], [47, 255, 0]] {
      #expect(NativeProcessReader.absolutePath(bytes) == nil)
    }
  }

  @Test func nativeMetadataPreservesOwnedHelperBirthAndDshStrictness() async throws {
    let fixture = try await OwnedPortFixture.launch()
    do {
      let record = fixture.record
      let metadata = try NativeProcessMetadataInspector().metadata(for: record.pid)
      #expect(metadata.stamp.startSeconds == record.startSeconds)
      #expect(metadata.stamp.startMicroseconds == record.startMicroseconds)
      #expect(
        metadata.stamp.realUID == record.realUID
          && metadata.stamp.effectiveUID == record.effectiveUID)
      #expect(
        metadata.stamp.executableURL
          == fixture.executableURL.resolvingSymlinksInPath().standardizedFileURL)
      #expect(
        metadata.workingDirectoryURL
          == fixture.directory.resolvingSymlinksInPath().standardizedFileURL)
      let dsh = try NativeProcessInspector().record(for: record.pid)
      #expect(
        dsh.startSeconds == record.startSeconds && dsh.startMicroseconds == record.startMicroseconds
      )
      #expect(dsh.workingDirectory == metadata.workingDirectoryURL)
      await fixture.finish()
    } catch {
      await fixture.finish()
      throw error
    }
  }

  @Test func webDestinationRequiresExplicitFreshSuccessfulLoopbackEvidence() throws {
    let socket = PortSocketObservation(
      pid: 4242, uid: 501, processName: "synthetic", fileDescriptor: "3", address: "127.0.0.1",
      port: 54321, family: .ipv4)
    let now = Date()
    let valid = "http://127.0.0.1:54321/"
    #expect(
      try PortWebDestinationPolicy.destination(
        explicitURL: valid, socket: socket, httpStatus: 200, observedAt: now, now: now
      ).absoluteString == valid)
    for url in [
      nil, "https://example.test:54321/", valid + "?token=SECRET",
      "http://u:p@127.0.0.1:54321/", valid + "SECRET", "http://127.0.0.1:80/",
    ] {
      #expect(throws: ProcessDetailsIssue.invalidWebDestination) {
        try PortWebDestinationPolicy.destination(
          explicitURL: url, socket: socket, httpStatus: 200, observedAt: now, now: now)
      }
    }
    for status in [nil, 401, 302] {
      #expect(throws: ProcessDetailsIssue.invalidWebDestination) {
        try PortWebDestinationPolicy.destination(
          explicitURL: valid, socket: socket, httpStatus: status, observedAt: now, now: now)
      }
    }
    #expect(throws: ProcessDetailsIssue.invalidWebDestination) {
      try PortWebDestinationPolicy.destination(
        explicitURL: valid, socket: socket, httpStatus: 200,
        observedAt: now.addingTimeInterval(-31), now: now)
    }
  }
}
