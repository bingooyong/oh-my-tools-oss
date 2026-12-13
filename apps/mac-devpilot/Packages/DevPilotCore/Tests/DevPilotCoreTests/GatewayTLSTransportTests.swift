import Foundation
import Network
import Testing

@testable import DevPilotCore

struct GatewayTLSTransportTests {
  private func target(
    address: String = "192.0.2.1", serverName: String = "gateway.example", bound: Bool = true,
    proxy: Bool = false, extra: [String: String] = [:], resource: String = "chat/completions",
    payload: Data = Data("测试".utf8)
  ) throws -> GatewayTLSTarget {
    let url = try #require(URL(string: "https://gateway.example:9443/custom/v1"))
    let binding = GatewayEndpointEvidence(
      baseURL: url, resolvedAddresses: [address], connectedAddress: address,
      tlsServerName: serverName, usedProxy: proxy, endpointRevision: 1,
      addressBindingVerified: bound)
    let headers = [
      "Authorization": "Bearer synthetic", "Content-Type": "application/json",
      "Accept": "text/event-stream",
    ]
    let request = GatewayHTTPRequest(
      method: "POST", url: url.appendingPathComponent(resource),
      headers: headers.merging(extra) { _, value in value }, body: payload)
    return try GatewayTLSTarget(request: request, evidence: binding)
  }

  @Test func peerPortAddressAndOriginalAuthorityMustMatch() throws {
    let target = try target()
    let remote = NWEndpoint.hostPort(host: "192.0.2.1", port: 9443)
    #expect(target.matches(peer: remote, usedProxy: false))
    #expect(!target.matches(peer: nil, usedProxy: false))
    #expect(!target.matches(peer: remote, usedProxy: true))
    #expect(!target.matches(peer: .hostPort(host: "192.0.2.1", port: 443), usedProxy: false))
    #expect(!target.matches(peer: .hostPort(host: "192.0.2.2", port: 9443), usedProxy: false))
    let v6 = try self.target(address: "2001:db8::1")
    #expect(v6.matches(peer: .hostPort(host: "2001:db8::1", port: 9443), usedProxy: false))
    let wire = String(decoding: target.wireBytes, as: UTF8.self)
    #expect(
      wire.hasPrefix("POST /custom/v1/chat/completions HTTP/1.1\r\nHost: gateway.example:9443\r\n"))
    #expect(wire.hasSuffix("Content-Length: 6\r\n\r\n测试"))
  }

  @Test func invalidTargetsAndUnexpectedHeadersFailBeforeConnecting() {
    for value in ["name.example", "127.1", "127.0.0.1\0hidden", "fe80::1%lo0"] {
      #expect(throws: GatewayTransportError.endpointNotBound) { _ = try target(address: value) }
    }
    #expect(throws: GatewayTransportError.endpointNotBound) { _ = try target(proxy: true) }
    #expect(throws: GatewayTransportError.endpointNotBound) { _ = try target(bound: false) }
    #expect(throws: GatewayTransportError.endpointNotBound) {
      _ = try target(serverName: "other.example")
    }
    #expect(throws: GatewayTransportError.endpointNotBound) { _ = try target(resource: "other") }
    #expect(throws: GatewayChatError.invalidRequest) {
      _ = try target(extra: ["Host": "other.example"])
    }
    #expect(throws: GatewayChatError.invalidRequest) {
      _ = try target(extra: ["Authorization": "Bearer synthetic\r\nOther: text"])
    }
    #expect(throws: GatewayChatError.requestTooLarge) {
      _ = try target(payload: Data(count: GatewayLimits.maxRequestBytes + 1))
    }
  }

  private func reader(_ fragments: [Data]) -> GatewayHTTPReader {
    GatewayHTTPReader(source: GatewayHTTPResponse(statusCode: 0, chunks: fragments).body)
  }

  @Test func fixedLengthPullAndCancellation() async throws {
    let response = try await reader(
      ["HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nabc", "def"].map { Data($0.utf8) }
    ).response()
    #expect(try await response.body.nextChunk() == Data("abc".utf8))
    #expect(try await response.body.nextChunk() == Data("def".utf8))
    #expect(try await response.body.nextChunk() == nil)
    await response.body.cancel()
    await #expect(throws: CancellationError.self) { _ = try await response.body.nextChunk() }
  }

  @Test func chunkedSSEWithSplitLinesAndUTF8() async throws {
    let text = "data: 测试\r\n\r\n"
    let end = "data: [DONE]\n\n"
    let headers =
      "HTTP/1.1 200 OK\r\nTransfer-Encoding: Chunked\r\nContent-Type: text/event-stream\r\n\r\n"
    let wire =
      headers
      + [text, end].map { String($0.utf8.count, radix: 16) + "\r\n" + $0 + "\r\n" }.joined()
      + "0\r\n\r\n"
    let response = try await reader(wire.utf8.map { Data([$0]) }).response()
    var chunks: [Data] = []
    while let chunk = try await response.body.nextChunk() { chunks.append(chunk) }
    #expect(try SSEDecoder.decode(chunks: chunks).map(\.data) == ["测试", "[DONE]"])
  }

  @Test func invalidOrTruncatedResponsesAreRejected() async throws {
    for bad in [
      "Content-Length: 1\r\nContent-Length: 1\r\n\r\nx",
      "Content-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\nx",
      "Content-Length: +1\r\n\r\nx", "Content-Length: 3\r\n\r\nx", "Content-Length: 1\r\n\r\nxx",
      "Transfer-Encoding: chunked\r\n\r\n1\r\nx\r\n", "Transfer-Encoding: chunked\r\n\r\n2\r\nx",
      "Transfer-Encoding: chunked\r\n\r\n1\r\nxy\r\n0\r\n\r\n",
      "Transfer-Encoding: chunked\r\n\r\n0\r\nX: y\r\n\r\n",
      "Content-Length: 4\r\nContent-Encoding: gzip\r\n\r\ndata",
      "X: " + String(repeating: "a", count: 32_768),
    ] {
      let decoder = reader([Data(("HTTP/1.1 200 OK\r\n" + bad).utf8)])
      await #expect(throws: GatewayChatError.protocolFailure) {
        let response = try await decoder.response()
        while try await response.body.nextChunk() != nil {}
      }
    }
  }

  @Test func limitsAndRedirects() async throws {
    let tooLarge = GatewayLimits.maxResponseBytes + 1
    let header = "HTTP/1.1 200 OK\r\n"
    let fixed = reader([Data((header + "Content-Length: \(tooLarge)\r\n\r\n").utf8)])
    await #expect(throws: GatewayChatError.responseTooLarge) { _ = try await fixed.response() }
    let chunked = reader([
      Data((header + "Transfer-Encoding: chunked\r\n\r\n\(String(tooLarge, radix: 16))\r\n").utf8)
    ])
    let stream = try await chunked.response()
    await #expect(throws: GatewayChatError.responseTooLarge) {
      _ = try await stream.body.nextChunk()
    }
    let redirect = reader([
      Data("HTTP/1.1 307 Temporary Redirect\r\nLocation: https://other.example/\r\n\r\n".utf8)
    ])
    let response = try await redirect.response()
    #expect(response.statusCode == 307)
    #expect(response.headers.isEmpty)
    #expect(try await response.body.nextChunk() == nil)
  }
}
