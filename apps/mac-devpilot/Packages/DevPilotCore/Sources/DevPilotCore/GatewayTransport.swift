import Foundation

public struct GatewayHTTPRequest: Equatable, Sendable {
  public let method: String
  public let url: URL
  public let headers: [String: String]
  public let body: Data

  public init(method: String, url: URL, headers: [String: String] = [:], body: Data = Data()) {
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
  }
}

public struct GatewayHTTPResponse: Equatable, Sendable {
  public let statusCode: Int
  public let headers: [String: String]
  public let body: Data

  public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
    self.statusCode = statusCode
    self.headers = headers
    self.body = body
  }
}

public enum GatewayTransportError: Error, Equatable, Sendable {
  case transport
  case endpointNotBound
  case cancelled
  case timedOut
}

public protocol GatewayTransport: Sendable {
  func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse
}

public actor FakeGatewayTransport: GatewayTransport {
  public private(set) var requests: [GatewayHTTPRequest] = []
  private var responses: [Result<GatewayHTTPResponse, GatewayTransportError>]

  public init(responses: [Result<GatewayHTTPResponse, GatewayTransportError>] = []) {
    self.responses = responses
  }

  public func enqueue(_ response: Result<GatewayHTTPResponse, GatewayTransportError>) {
    responses.append(response)
  }

  public func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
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

  public func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
    guard request.url.scheme?.lowercased() == "https",
      request.url.host?.lowercased() == evidence.baseURL.host?.lowercased()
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
