import Darwin
import Foundation
import Network

/// Strict loopback-only plain HTTP transport for on-device L1 inference (`llama-server` or
/// external Ollama). Refuses any non-loopback address, proxy, or TLS server name.
public struct LoopbackLocalGatewayTransport: GatewayTransport {
  private let evidence: GatewayEndpointEvidence

  public init(evidence: GatewayEndpointEvidence) {
    self.evidence = evidence
  }

  public static func isValidLoopbackEvidence(_ evidence: GatewayEndpointEvidence) -> Bool {
    guard evidence.addressBindingVerified, !evidence.usedProxy,
      evidence.tlsServerName == nil,
      evidence.baseURL.scheme?.lowercased() == "http",
      let host = evidence.baseURL.host?.lowercased(),
      GatewayURLPolicy.isLoopbackAddress(host),
      let connected = evidence.connectedAddress?.lowercased(),
      GatewayURLPolicy.isLoopbackAddress(connected),
      !evidence.resolvedAddresses.isEmpty,
      evidence.resolvedAddresses.contains(where: { $0.lowercased() == connected }),
      evidence.resolvedAddresses.allSatisfy({ GatewayURLPolicy.isLoopbackAddress($0) }),
      (try? GatewayURLPolicy.normalizedBaseURL(evidence.baseURL.absoluteString, trustClass: .onDevice))?
        .absoluteString == evidence.baseURL.absoluteString
    else {
      return false
    }
    return true
  }

  public func accepts(_ expected: GatewayEndpointEvidence) -> Bool {
    expected == evidence && Self.isValidLoopbackEvidence(expected)
  }

  public func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
    try Task.checkCancellation()
    guard request.endpointMode == .openAICompatible, accepts(evidence) else {
      throw GatewayTransportError.endpointNotBound
    }
    let target = try LoopbackLocalTarget(request: request, evidence: evidence)
    let parameters = NWParameters.tcp
    parameters.preferNoProxies = true
    let connection = NWConnection(to: target.endpoint, using: parameters)
    let queue = DispatchQueue(label: "MacDevPilot.gateway.loopback")
    return try await withTaskCancellationHandler {
      do {
        try await Self.connect(connection, queue: queue)
        let report = await withCheckedContinuation { continuation in
          connection.requestEstablishmentReport(queue: queue) { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard connection.state == .ready,
          let report, report.proxyEndpoint == nil,
          target.matches(peer: connection.currentPath?.remoteEndpoint, usedProxy: report.usedProxy)
        else { throw GatewayTransportError.endpointNotBound }
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<Void, Error>) in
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
        return try await GatewayHTTPReader(source: LoopbackTCPBytes(connection)).response()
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

struct LoopbackLocalTarget {
  let host: String
  let endpoint: NWEndpoint
  let wireBytes: Data

  init(request: GatewayHTTPRequest, evidence: GatewayEndpointEvidence) throws {
    guard LoopbackLocalGatewayTransport.isValidLoopbackEvidence(evidence),
      let address = evidence.connectedAddress?.lowercased(),
      let host = evidence.baseURL.host?.lowercased(),
      let port = UInt16(exactly: evidence.baseURL.port ?? 80).flatMap(NWEndpoint.Port.init(rawValue:))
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
    let resource: String
    switch request.method {
    case "GET" where request.body.isEmpty: resource = "models"
    case "POST" where !request.body.isEmpty: resource = "chat/completions"
    default: throw GatewayChatError.invalidRequest
    }
    guard request.url.absoluteString == evidence.baseURL.appendingPathComponent(resource).absoluteString,
      let path = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
        .percentEncodedPath,
      path.hasPrefix("/"), path.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw GatewayTransportError.endpointNotBound }
    guard request.body.count <= GatewayLimits.maxRequestBytes else {
      throw GatewayChatError.requestTooLarge
    }
    guard let accept = request.headers["Accept"],
      ["application/json", "text/event-stream"].contains(accept),
      request.method == "GET" || request.headers["Content-Type"] == "application/json"
    else { throw GatewayChatError.invalidRequest }
    let allowedKeys: Set<String> =
      request.method == "POST"
      ? ["Authorization", "Accept", "Content-Type"]
      : ["Authorization", "Accept"]
    guard Set(request.headers.keys).isSubset(of: allowedKeys) else {
      throw GatewayChatError.invalidRequest
    }
    var authHeader: String?
    if let auth = request.headers["Authorization"] {
      guard auth.hasPrefix("Bearer "),
        auth.utf8.count > 7, auth.utf8.count <= GatewayLimits.maxRequestBytes + 7,
        auth.utf8.dropFirst(7).allSatisfy({ (33...126).contains($0) })
      else { throw GatewayChatError.invalidRequest }
      authHeader = auth
    }
    let authority = evidence.baseURL.port.map { "\(host):\($0)" } ?? host
    var lines = [
      "\(request.method) \(path) HTTP/1.1",
      "Host: \(authority)",
    ]
    if let authHeader {
      lines.append("Authorization: \(authHeader)")
    }
    lines.append("Accept: \(accept)")
    lines.append("Accept-Encoding: identity")
    lines.append("Connection: close")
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

private final class LoopbackTCPBytes: GatewayResponseBody {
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
