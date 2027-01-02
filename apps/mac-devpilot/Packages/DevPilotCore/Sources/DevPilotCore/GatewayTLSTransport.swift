import Darwin
import Foundation
import Network
import Security

/// One fresh TLS connection per authorized exchange. The peer is a numeric endpoint, while
/// certificate validation, SNI and the HTTP Host field use the original gateway authority.
public struct GatewayTLSSender: GatewayPeerBoundSending {
  public init() {}

  public func send(
    _ request: GatewayHTTPRequest, expected: GatewayEndpointEvidence
  ) async throws -> GatewayHTTPResponse {
    try Task.checkCancellation()
    let target = try GatewayTLSTarget(request: request, evidence: expected)
    let tls = NWProtocolTLS.Options()
    // Keep the system trust evaluator. The explicit server name overrides the numeric
    // connection address for certificate verification, including IP subjectAltNames.
    sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, target.host)
    sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
    sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
    sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
    let parameters = NWParameters(tls: tls)
    parameters.preferNoProxies = true
    let connection = NWConnection(to: target.endpoint, using: parameters)
    let queue = DispatchQueue(label: "MacDevPilot.gateway.tls")
    return try await withTaskCancellationHandler {
      do {
        try await Self.connect(connection, queue: queue)
        // preferNoProxies may fall back to a proxy. Require affirmative direct-connection
        // evidence from this handshake before queuing even the first HTTP byte.
        let report = await withCheckedContinuation { continuation in
          connection.requestEstablishmentReport(queue: queue) { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard connection.state == .ready,
          connection.metadata(definition: NWProtocolTLS.definition) is NWProtocolTLS.Metadata,
          let report, report.proxyEndpoint == nil,
          target.matches(peer: connection.currentPath?.remoteEndpoint, usedProxy: report.usedProxy)
        else { throw GatewayTransportError.endpointNotBound }
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<Void, Error>) in
          do {
            try request.enqueueIfAuthorized {
              connection.send(
                content: target.wireBytes,
                completion: .contentProcessed { error in
                  if error != nil {
                    continuation.resume(throwing: GatewayTransportError.transport)
                  } else {
                    continuation.resume()
                  }
                })
            }
          } catch {
            continuation.resume(throwing: error)
          }
        }
        return try await GatewayHTTPReader(source: GatewayTLSBytes(connection)).response()
      } catch {
        connection.forceCancel()
        try Task.checkCancellation()
        throw error
      }
    } onCancel: {
      connection.forceCancel()
    }
  }

  private static func connect(_ connection: NWConnection, queue: DispatchQueue) async throws {
    let (states, result) = AsyncStream<NWConnection.State>.makeStream()
    connection.stateUpdateHandler = { state in
      switch state {
      case .setup, .preparing: return
      default:
        result.yield(state)
        result.finish()
      }
    }
    connection.start(queue: queue)
    for await state in states {
      try Task.checkCancellation()
      guard state == .ready else { throw GatewayTransportError.transport }
      return
    }
    throw CancellationError()
  }
}

struct GatewayTLSTarget {
  let host: String
  let endpoint: NWEndpoint
  let wireBytes: Data

  init(request: GatewayHTTPRequest, evidence: GatewayEndpointEvidence) throws {
    let url = evidence.baseURL
    guard evidence.addressBindingVerified, !evidence.usedProxy,
      let address = evidence.connectedAddress, evidence.resolvedAddresses.contains(address),
      !address.contains("\0"), !address.contains("%"),
      let host = url.host, host == evidence.tlsServerName,
      (try? GatewayURLPolicy.validate(url.absoluteString))?.absoluteString == url.absoluteString,
      let port = UInt16(exactly: url.port ?? 443).flatMap(NWEndpoint.Port.init(rawValue:))
    else { throw GatewayTransportError.endpointNotBound }
    self.host = host
    var v4 = in_addr()
    var v6 = in6_addr()
    if inet_pton(AF_INET, address, &v4) == 1, let ip = IPv4Address(address) {
      endpoint = .hostPort(host: .ipv4(ip), port: port)
    } else if inet_pton(AF_INET6, address, &v6) == 1, let ip = IPv6Address(address) {
      endpoint = .hostPort(host: .ipv6(ip), port: port)
    } else {
      throw GatewayTransportError.endpointNotBound
    }
    guard
      let resource = request.endpointMode.path(
        method: request.method, empty: request.body.isEmpty, baseURL: url.absoluteString)
    else { throw GatewayChatError.invalidRequest }
    guard request.url.absoluteString == url.absoluteString + resource,
      let path = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
        .percentEncodedPath,
      path.hasPrefix("/"), path.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw GatewayTransportError.endpointNotBound }
    guard request.body.count <= GatewayLimits.maxRequestBytes else {
      throw GatewayChatError.requestTooLarge
    }
    guard let auth = request.headers["Authorization"], auth.hasPrefix("Bearer "),
      auth.utf8.count > 7, auth.utf8.count <= GatewayLimits.maxRequestBytes + 7,
      auth.utf8.dropFirst(7).allSatisfy({ (33...126).contains($0) }),
      let accept = request.headers["Accept"],
      ["application/json", "text/event-stream"].contains(accept),
      request.endpointMode != .jevSystemOne || accept == "application/json",
      request.headers.count == (request.method == "POST" ? 3 : 2),
      request.method == "GET" || request.headers["Content-Type"] == "application/json"
    else { throw GatewayChatError.invalidRequest }
    let authority = url.port.map { "\(host):\($0)" } ?? host
    var lines = [
      "\(request.method) \(path) HTTP/1.1", "Host: \(authority)", "Authorization: \(auth)",
      "Accept: \(accept)", "Accept-Encoding: identity", "Connection: close",
    ]
    if request.method == "POST" {
      lines.append("Content-Type: application/json")
      lines.append("Content-Length: \(request.body.count)")
    }
    wireBytes = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + request.body
  }

  func matches(peer: NWEndpoint?, usedProxy: Bool) -> Bool {
    !usedProxy && peer == endpoint
  }
}

private final class GatewayTLSBytes: GatewayResponseBody {
  private let connection: NWConnection

  init(_ connection: NWConnection) { self.connection = connection }
  deinit { connection.forceCancel() }

  func cancel() async { connection.forceCancel() }

  func nextChunk() async throws -> Data? {
    try Task.checkCancellation()
    return try await withTaskCancellationHandler {
      let chunk: Data? = try await withCheckedThrowingContinuation { continuation in
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
          data, _, done, error in
          if error != nil {
            continuation.resume(throwing: GatewayTransportError.transport)
          } else if let data, !data.isEmpty {
            continuation.resume(returning: data)
          } else if done {
            continuation.resume(returning: nil)
          } else {
            continuation.resume(throwing: GatewayTransportError.transport)
          }
        }
      }
      try Task.checkCancellation()
      return chunk
    } onCancel: { [connection] in
      connection.forceCancel()
    }
  }
}
