import Foundation

struct CompanionSendPermission: Sendable, Equatable {
  let session: CompanionSession
  let snapshot: CompanionSession.Snapshot
  var deadline: ContinuousClock.Instant?
  var onEnqueue: (@Sendable () -> Void)?

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.session === rhs.session && lhs.snapshot == rhs.snapshot
  }
}

public struct GatewayHTTPRequest: Equatable, Sendable {
  public let method: String
  public let url: URL
  public let headers: [String: String]
  public let body: Data
  public let endpointMode: EgressEndpointMode
  var permission: CompanionSendPermission?

  func enqueueIfAuthorized(_ enqueue: @Sendable () -> Void) throws {
    if let permission {
      try permission.session.authorize(permission.snapshot, deadline: permission.deadline) {
        permission.onEnqueue?()
        enqueue()
      }
    } else if endpointMode == .jevSystemOne {
      throw EgressGateError.staleApproval
    } else {
      enqueue()
    }
  }

  public init(method: String, url: URL, headers: [String: String] = [:], body: Data = Data(),
    endpointMode: EgressEndpointMode = .openAICompatible
  ) {
    self.endpointMode = endpointMode
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
  }
}

/// Response bodies are pulled as needed. Readers must cancel the underlying request on
/// cancellation and may not buffer an unbounded stream while the consumer is suspended.
public protocol GatewayResponseBody: Sendable {
  func nextChunk() async throws -> Data?
  func cancel() async
}

private actor BufferedGatewayBody: GatewayResponseBody {
  private var chunks: ArraySlice<Data>
  init(_ chunks: [Data]) { self.chunks = chunks[...] }
  func nextChunk() throws -> Data? {
    try Task.checkCancellation()
    return chunks.popFirst()
  }
  func cancel() { chunks = [] }
}

public struct GatewayHTTPResponse: Sendable {
  public let statusCode: Int
  public let headers: [String: String]
  public let body: any GatewayResponseBody

  public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
    self.init(statusCode: statusCode, headers: headers, chunks: body.isEmpty ? [] : [body])
  }

  public init(statusCode: Int, headers: [String: String] = [:], chunks: [Data]) {
    self.init(statusCode: statusCode, headers: headers, reader: BufferedGatewayBody(chunks))
  }

  public init(statusCode: Int, headers: [String: String] = [:], reader: any GatewayResponseBody) {
    self.statusCode = statusCode
    self.headers = headers
    body = reader
  }
}

public enum GatewayTransportError: Error, Equatable, Sendable {
  case transport
  case endpointNotBound
  case cancelled
  case timedOut
}

public protocol GatewayTransport: Sendable {
  func accepts(_ evidence: GatewayEndpointEvidence) -> Bool
  func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse
}

extension GatewayTransport {
  public func accepts(_ evidence: GatewayEndpointEvidence) -> Bool { false }
}

public actor FakeGatewayTransport: GatewayTransport {
  public nonisolated func accepts(_ evidence: GatewayEndpointEvidence) -> Bool {
    evidence.addressBindingVerified
  }

  public private(set) var requests: [GatewayHTTPRequest] = []
  private var responses: [Result<GatewayHTTPResponse, GatewayTransportError>]

  public init(responses: [Result<GatewayHTTPResponse, GatewayTransportError>] = []) {
    self.responses = responses
  }

  public func enqueue(_ response: Result<GatewayHTTPResponse, GatewayTransportError>) {
    responses.append(response)
  }

  public func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
    try Task.checkCancellation()
    requests.append(request)
    guard !responses.isEmpty else { throw GatewayTransportError.transport }
    return try responses.removeFirst().get()
  }
}

final class GatewayRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// URLSession does not bind a validated address to the TLS connection before sending.
/// Keep the production path disabled until a transport can supply that guarantee.
public struct URLSessionGatewayTransport: GatewayTransport {
  public init() {}

  static func configuration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    configuration.waitsForConnectivity = false
    configuration.httpMaximumConnectionsPerHost = 1
    configuration.timeoutIntervalForRequest = GatewayLimits.idleTimeout
    configuration.timeoutIntervalForResource = GatewayLimits.sessionTimeout
    return configuration
  }

  public func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
    throw GatewayTransportError.endpointNotBound
  }
}

/// A transport implementation must bind the request to the already verified peer address.
/// Core intentionally does not provide a DNS-only adapter because DNS preflight cannot prove
/// which address URLSession eventually used.
public protocol GatewayPeerBoundSending: Sendable {
  func send(
    _ request: GatewayHTTPRequest, expected: GatewayEndpointEvidence
  ) async throws -> GatewayHTTPResponse
}

public struct PeerBoundGatewayTransport: GatewayTransport {
  private let sender: any GatewayPeerBoundSending
  private let evidence: GatewayEndpointEvidence

  public init(sender: any GatewayPeerBoundSending, evidence: GatewayEndpointEvidence) {
    self.sender = sender
    self.evidence = evidence
  }

  public func accepts(_ expected: GatewayEndpointEvidence) -> Bool {
    expected == evidence && expected.addressBindingVerified && !expected.usedProxy
      && !(sender is UnavailableGatewayPeerBoundSender)
  }

  public func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
    guard let path = request.endpointMode.path(method: request.method, empty: request.body.isEmpty,
      baseURL: evidence.baseURL.absoluteString), accepts(evidence), evidence.baseURL.scheme == "https",
      request.url.absoluteString == evidence.baseURL.absoluteString + path
    else { throw GatewayTransportError.endpointNotBound }
    return try await sender.send(request, expected: evidence)
  }
}

public struct UnavailableGatewayPeerBoundSender: GatewayPeerBoundSending {
  public init() {}

  public func send(
    _ request: GatewayHTTPRequest, expected: GatewayEndpointEvidence
  ) async throws -> GatewayHTTPResponse {
    throw GatewayTransportError.endpointNotBound
  }
}
