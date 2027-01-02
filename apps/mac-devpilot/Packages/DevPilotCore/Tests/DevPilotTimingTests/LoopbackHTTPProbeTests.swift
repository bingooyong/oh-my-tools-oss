import Foundation
import Network
import Testing

@testable import DevPilotCore

/// An isolated numeric-loopback listener, allocated on a dynamic port and never on dsh's port.
private final class HTTPProbeFixture: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "devpilot.http-fixture")
  private let lock = NSLock()
  private let response: String?
  private var ready: CheckedContinuation<UInt16, any Error>?
  private var connections: [NWConnection] = []
  private var requests: [String] = []
  private var closedConnections = 0

  init(response: String?) throws {
    self.response = response
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    listener = try NWListener(using: parameters, on: .any)
  }

  func start() async throws -> UInt16 {
    try await withCheckedThrowingContinuation { continuation in
      lock.withLock { ready = continuation }
      listener.stateUpdateHandler = { [weak self] state in
        guard let self else { return }
        switch state {
        case .ready:
          guard let port = self.listener.port?.rawValue, port != 3080 else {
            self.completeStart(.failure(DomainError.invalidRequest))
            return
          }
          self.completeStart(.success(port))
        case .failed(let error): self.completeStart(.failure(error))
        default: break
        }
      }
      listener.newConnectionHandler = { [weak self] connection in
        guard let self else {
          connection.cancel()
          return
        }
        self.lock.withLock { self.connections.append(connection) }
        connection.start(queue: self.queue)
        self.readRequest(connection, data: Data())
      }
      listener.start(queue: queue)
    }
  }

  func stop() {
    listener.cancel()
    let connections = lock.withLock { self.connections }
    for connection in connections { connection.cancel() }
  }

  var receivedRequests: [String] { lock.withLock { requests } }
  var disconnects: Int { lock.withLock { closedConnections } }

  private func completeStart(_ result: Result<UInt16, any Error>) {
    let continuation = lock.withLock {
      let value = ready
      ready = nil
      return value
    }
    continuation?.resume(with: result)
  }

  private func readRequest(_ connection: NWConnection, data: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) {
      [weak self] received, _, complete, error in
      guard let self else { return }
      let combined = data + (received ?? Data())
      guard combined.count <= 8_192 else {
        connection.cancel()
        return
      }
      if let request = String(data: combined, encoding: .utf8), request.contains("\r\n\r\n") {
        self.lock.withLock { self.requests.append(request) }
        if let response = self.response {
          connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in })
        }
        self.observeClose(connection)
      } else if !complete, error == nil {
        self.readRequest(connection, data: combined)
      }
    }
  }

  private func observeClose(_ connection: NWConnection) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1) {
      [weak self] _, _, complete, error in
      guard let self else { return }
      if complete || error != nil {
        self.lock.withLock { self.closedConnections += 1 }
      } else {
        self.observeClose(connection)
      }
    }
  }
}

private func awaitFixtureEvent(_ predicate: @Sendable () -> Bool) async throws {
  for _ in 0..<100 {
    if predicate() { return }
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(predicate(), "Expected isolated HTTP fixture event within one second")
}

@Suite("HTTP loopback headers-only transport")
struct LoopbackHTTPProbeTests {
  @Test func ephemeralConfigurationDisablesStoredStateAndSystemProxy() {
    let configuration = LoopbackHTTPProbe.configuration(timeout: 2)
    #expect(configuration.connectionProxyDictionary?.isEmpty == true)
    #expect(configuration.httpCookieStorage == nil)
    #expect(configuration.httpShouldSetCookies == false)
    #expect(configuration.httpCookieAcceptPolicy == .never)
    #expect(configuration.urlCredentialStorage == nil)
    #expect(configuration.urlCache == nil)
    #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    #expect(configuration.timeoutIntervalForResource == 2)
    #expect(configuration.waitsForConnectivity == false)
  }

  @Test func returnsHeadersAndClosesWithoutWaitingForBody() async throws {
    let fixture = try HTTPProbeFixture(
      response: "HTTP/1.1 200 OK\r\nContent-Length: 1000000\r\nConnection: close\r\n\r\n")
    let port = try await fixture.start()
    defer { fixture.stop() }
    let start = ContinuousClock.now
    let result = await LoopbackHTTPProbe().probe(port: port)
    #expect(result == .init(statusCode: 200))
    #expect(start.duration(to: .now) < .seconds(1))
    try await awaitFixtureEvent { fixture.disconnects > 0 }
    let request = try #require(fixture.receivedRequests.first)
    #expect(request.hasPrefix("HEAD / HTTP/1.1\r\n"))
    #expect(!request.lowercased().contains("authorization:"))
    #expect(!request.lowercased().contains("cookie:"))
  }

  @Test func redirectIsReportedWithoutContactingDestination() async throws {
    let destination = try HTTPProbeFixture(response: nil)
    let destinationPort = try await destination.start()
    defer { destination.stop() }
    let source = try HTTPProbeFixture(
      response: "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\(destinationPort)/fixture\r\n"
        + "Content-Length: 1000000\r\nConnection: close\r\n\r\n")
    let sourcePort = try await source.start()
    defer { source.stop() }
    #expect(await LoopbackHTTPProbe().probe(port: sourcePort) == .init(statusCode: 302))
    try await awaitFixtureEvent { source.disconnects > 0 }
    #expect(destination.receivedRequests.isEmpty)
  }

  @Test func authenticationChallengeDoesNotSendCredentials() async throws {
    let fixture = try HTTPProbeFixture(
      response: "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"fixture\"\r\n"
        + "Content-Length: 0\r\nConnection: close\r\n\r\n")
    let port = try await fixture.start()
    defer { fixture.stop() }
    #expect(await LoopbackHTTPProbe().probe(port: port) == .init(statusCode: 401))
    #expect(fixture.receivedRequests.count == 1)
    #expect(fixture.receivedRequests.allSatisfy { !$0.lowercased().contains("authorization:") })
  }

  @Test func unsupportedHEADReportsStatusWithoutGETFallback() async throws {
    let fixture = try HTTPProbeFixture(
      response: "HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 1000000\r\n"
        + "Connection: close\r\n\r\n")
    let port = try await fixture.start()
    defer { fixture.stop() }
    #expect(await LoopbackHTTPProbe().probe(port: port) == .init(statusCode: 405))
    try await awaitFixtureEvent { fixture.disconnects > 0 }
    #expect(fixture.receivedRequests.count == 1)
    #expect(fixture.receivedRequests.first?.hasPrefix("HEAD / HTTP/1.1\r\n") == true)
  }

  @Test func stalledHeadersTimeOutAndCloseConnection() async throws {
    let fixture = try HTTPProbeFixture(response: nil)
    let port = try await fixture.start()
    defer { fixture.stop() }
    let start = ContinuousClock.now
    #expect(await LoopbackHTTPProbe(timeout: 0.15).probe(port: port) == .init(error: .timedOut))
    #expect(start.duration(to: .now) < .seconds(1))
    try await awaitFixtureEvent { fixture.disconnects > 0 }
  }

  @Test func cancellationClosesTransportAndResumesOnce() async throws {
    let fixture = try HTTPProbeFixture(response: nil)
    let port = try await fixture.start()
    defer { fixture.stop() }
    let task = Task { await LoopbackHTTPProbe().probe(port: port) }
    try await awaitFixtureEvent { !fixture.receivedRequests.isEmpty }
    task.cancel()
    #expect(await task.value == .init(error: .cancelled))
    try await awaitFixtureEvent { fixture.disconnects > 0 }
  }

  @Test func cancelledBeforeStartAndZeroPortDoNotCreateARequest() async {
    #expect(await LoopbackHTTPProbe().probe(port: 0) == .init(error: .invalidRequest))
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await LoopbackHTTPProbe().probe(port: 43123)
    }
    #expect(await task.value == .init(error: .cancelled))
  }
}
