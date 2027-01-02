import Darwin
import DevPilotCore
import Foundation
import Testing

@MainActor
@Suite("Bundled ToolDock HTTP server")
struct BundledToolboxServerTests {
  @Test func servesRootHeadAndBrowserReloads() async throws {
    let bundle = try ToolboxFixture()
    let server = BundledToolboxServer()
    let port = try await server.start(root: bundle.root, port: 0)
    defer { server.stop() }
    #expect(port != 0)

    let root = try await ToolboxClient.request(port: port, target: "/")
    #expect(root.status == 200)
    #expect(root.fields["content-type"] == "text/html; charset=utf-8")
    #expect(root.fields["cache-control"] == "no-store")
    #expect(root.fields["content-length"] == String(bundle.index.count))
    #expect(root.body == bundle.index)

    let head = try await ToolboxClient.request(port: port, target: "/", method: "HEAD")
    #expect(head.status == 200)
    #expect(head.fields == root.fields)
    #expect(head.body.isEmpty)

    for path in ["/2fa", "/settings/workflows/?source=reload"] {
      let reload = try await ToolboxClient.request(
        port: port, target: path,
        headers: ["Accept: text/html,application/xhtml+xml", "Sec-Fetch-Mode: navigate"])
      #expect(reload.status == 200)
      #expect(reload.body == bundle.index)
      #expect(reload.fields["cache-control"] == "no-store")
    }
    let safariReload = try await ToolboxClient.request(
      port: port, target: "/workflows", headers: ["Accept: text/html;q=0.9"])
    #expect(safariReload.body == bundle.index)
  }

  @Test func streamsAssetsWithMIMEAndDoesNotMaskMissingAssets() async throws {
    let bundle = try ToolboxFixture()
    let server = BundledToolboxServer()
    let port = try await server.start(root: bundle.root, port: 0)
    defer { server.stop() }

    let asset = try await ToolboxClient.request(
      port: port, target: "/assets/chunk%20one.js?v=1", headers: ["Origin: https://example.invalid"]
    )
    #expect(asset.status == 200)
    #expect(asset.fields["content-type"] == "text/javascript; charset=utf-8")
    #expect(asset.fields["content-length"] == String(bundle.script.count))
    #expect(asset.fields["access-control-allow-origin"] == nil)
    #expect(asset.fields["cross-origin-resource-policy"] == "same-origin")
    #expect(asset.fields["content-security-policy"] == "frame-ancestors 'none'")
    #expect(asset.body == bundle.script)

    for name in [
      "/assets/missing.js", "/assets/missing", "/missing.svg", "/assets/chunk%20one.js/",
    ] {
      let missing = try await ToolboxClient.request(
        port: port, target: name, headers: ["Accept: text/html"])
      #expect(missing.status == 404)
      #expect(missing.body.isEmpty)
    }
    let fetch = try await ToolboxClient.request(
      port: port, target: "/missing", headers: ["Sec-Fetch-Mode: cors", "Accept: text/html"])
    #expect(fetch.status == 404)

    let workerScript = try await ToolboxClient.request(
      port: port, target: "/assets/chunk%20one.js", headers: ["Service-Worker: script"])
    #expect(workerScript.status == 403)
  }

  @Test func rejectsInvalidAuthorityMethodsAndPaths() async throws {
    let bundle = try ToolboxFixture()
    let server = BundledToolboxServer()
    let port = try await server.start(root: bundle.root, port: 0)
    defer { server.stop() }

    let authority = "127.0.0.1:\(port)"
    let invalid = [
      "GET / HTTP/1.1",
      "GET / HTTP/1.1\r\nHost: localhost:\(port)",
      "GET / HTTP/1.1\r\nHost: 127.0.0.1",
      "GET / HTTP/1.1\r\nHost: [::1]:\(port)",
      "GET / HTTP/1.1\r\nHost: 127.0.0.1:0\(port)",
      "GET / HTTP/1.1\r\nHost: \(authority)\r\nhOsT: \(authority)",
      "GET / HTTP/1.1\r\nHost: \(authority)\r\nTransfer-Encoding: chunked",
      "GET / HTTP/1.1\r\nHost: \(authority)\r\nContent-Length: 1",
    ]
    for header in invalid {
      let response = try await ToolboxClient.exchange(port: port, header: header)
      #expect(response.status == 400)
      #expect(response.body.isEmpty)
    }

    let unsupported = try await ToolboxClient.request(port: port, target: "/", method: "POST")
    #expect(unsupported.status == 405)
    #expect(unsupported.fields["allow"] == "GET, HEAD")
    for path in [
      "/../outside.html", "/%2e%2e/outside.html", "/%252e%252e/outside.html", "/%2foutside.html",
      "/%5coutside.html", "/%00", "/%zz", "/.private.html", "//assets", "/assets//chunk.js",
      "http://\(authority)/",
    ] {
      let response = try await ToolboxClient.request(
        port: port, target: path, headers: ["Accept: text/html"])
      #expect(response.status == 400)
    }
    for path in ["/outside-link", "/outside-directory/outside.html", "/outside-hardlink.html"] {
      let response = try await ToolboxClient.request(
        port: port, target: path, headers: ["Accept: text/html"])
      #expect(response.status == 404)
    }
  }

  @Test func requiresIndexPreservesPortOwnershipAndRestarts() async throws {
    let bundle = try ToolboxFixture()
    let replacement = try ToolboxFixture(marker: "replacement")
    var failures: [String] = []
    let server = BundledToolboxServer(onFailure: { failures.append($0.localizedDescription) })
    let collision = BundledToolboxServer(onFailure: { failures.append($0.localizedDescription) })
    defer {
      server.stop()
      collision.stop()
    }

    do {
      _ = try await server.start(root: bundle.outer, port: 0)
      Issue.record("Started a server without a bundled index.html")
    } catch {
      #expect(error.localizedDescription.contains("index.html"))
    }

    let port = try await server.start(root: bundle.root, port: 0)
    do {
      _ = try await collision.start(root: replacement.root, port: port)
      Issue.record("A second listener acquired the occupied port")
    } catch {
      #expect(error.localizedDescription.contains(String(port)))
    }
    let active = try ToolboxClient(port: port)
    try active.write(Data("GET / HTTP/1.1\r\n".utf8))
    let original = try await ToolboxClient.request(port: port, target: "/")
    #expect(original.body == bundle.index)

    let disconnected = Task.detached {
      try active.readAll(allowEmptyReset: true).isEmpty
    }
    let stoppingAt = ContinuousClock.now
    server.stop()
    #expect(try await disconnected.value)
    #expect(stoppingAt.duration(to: .now) < .seconds(2))

    let recoveredPort = try await collision.start(root: replacement.root, port: port)
    #expect(recoveredPort == port)
    let recovered = try await ToolboxClient.request(port: port, target: "/")
    #expect(recovered.body == replacement.index)

    collision.stop()
    let restartedPort = try await collision.start(root: bundle.root, port: port)
    #expect(restartedPort == port)
    let restarted = try await ToolboxClient.request(port: port, target: "/")
    #expect(restarted.body == bundle.index)

    #expect(failures.isEmpty)
  }

  @Test func cancelledStartupAndStopDoNotLeakAcrossGenerations() async throws {
    let original = try ToolboxFixture()
    let replacement = try ToolboxFixture(marker: "latest")
    let server = BundledToolboxServer()
    let port = try await server.start(root: original.root, port: 0)
    defer { server.stop() }

    var pending: Task<UInt16, any Error>?
    await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
      pending = Task { @MainActor in
        entered.resume()
        return try await server.start(root: original.root, port: port)
      }
    }
    // The parent resumes only after the new start suspends on the main actor.
    let startup = try #require(pending)
    startup.cancel()
    server.stop()
    let currentPort = try await server.start(root: replacement.root, port: port)
    await #expect(throws: CancellationError.self) { try await startup.value }
    let current = try await ToolboxClient.request(port: currentPort, target: "/")
    #expect(current.body == replacement.index)
  }

  @Test func boundsHeadersAndClosesStalledConnections() async throws {
    let bundle = try ToolboxFixture()
    let server = BundledToolboxServer()
    let port = try await server.start(root: bundle.root, port: 0)
    defer { server.stop() }

    let oversized = try await ToolboxClient.request(
      port: port, target: "/", headers: ["X-Fixture: " + String(repeating: "a", count: 16_384)])
    #expect(oversized.status == 431)

    let start = ContinuousClock.now
    let received = try await Task.detached {
      let client = try ToolboxClient(port: port)
      try client.write(Data("GET / HTTP/1.1\r\n".utf8))
      return try client.readAll(allowEmptyReset: true)
    }.value
    #expect(received.isEmpty)
    #expect(start.duration(to: .now) < .seconds(7))
    let healthy = try await ToolboxClient.request(port: port, target: "/")
    #expect(healthy.status == 200)
    // An alternate numeric IPv4 address must never reach this listener.
    await #expect(throws: ToolboxClient.SocketError.self) {
      try await Task.detached {
        _ = try ToolboxClient(port: port, address: "127.0.0.2")
      }.value
    }
  }
}

private final class ToolboxFixture {
  let outer: URL
  let root: URL
  let index: Data
  let script = Data(String(repeating: "/* fixture */\n", count: 11_000).utf8)

  init(marker: String = "fixture") throws {
    let files = FileManager.default
    outer = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    root = outer.appendingPathComponent("dist", isDirectory: true)
    index = Data("<!doctype html><title>\(marker)</title>".utf8)
    let assets = root.appendingPathComponent("assets", isDirectory: true)
    let outside = outer.appendingPathComponent("outside.html")
    do {
      try files.createDirectory(at: assets, withIntermediateDirectories: true)
      try index.write(to: root.appendingPathComponent("index.html"))
      try script.write(to: assets.appendingPathComponent("chunk one.js"))
      try Data("outside the bundle".utf8).write(to: outside)
      try files.createSymbolicLink(
        at: root.appendingPathComponent("outside-link"), withDestinationURL: outside)
      try files.createSymbolicLink(
        at: root.appendingPathComponent("outside-directory"), withDestinationURL: outer)
      try files.linkItem(at: outside, to: root.appendingPathComponent("outside-hardlink.html"))
    } catch {
      try? files.removeItem(at: outer)
      throw error
    }
  }

  deinit { try? FileManager.default.removeItem(at: outer) }
}

/// Raw loopback requests preserve the original Host and path bytes for the parser tests.
private final class ToolboxClient: Sendable {
  enum SocketError: Error {
    case failure(Int32)
    case invalidResponse
  }
  private let descriptor: Int32

  init(port: UInt16, address: String = "127.0.0.1") throws {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw SocketError.failure(errno) }
    var timeout = timeval(tv_sec: 8, tv_usec: 0)
    var noSignal: Int32 = 1
    var connectTimeout: Int32 = 1
    guard
      setsockopt(
        descriptor, IPPROTO_TCP, TCP_CONNECTIONTIMEOUT, &connectTimeout,
        socklen_t(MemoryLayout<Int32>.size)) == 0
    else {
      let code = errno
      close(descriptor)
      throw SocketError.failure(code)
    }
    var endpoint = sockaddr_in()
    endpoint.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    endpoint.sin_family = sa_family_t(AF_INET)
    endpoint.sin_port = port.bigEndian
    endpoint.sin_addr.s_addr = inet_addr(address)
    let result = withUnsafePointer(to: &endpoint) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard result == 0,
      setsockopt(
        descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
      setsockopt(
        descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
      setsockopt(
        descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0
    else {
      let code = errno
      close(descriptor)
      throw SocketError.failure(code)
    }
    self.descriptor = descriptor
  }

  deinit { close(descriptor) }

  func write(_ bytes: Data) throws {
    try bytes.withUnsafeBytes { buffer in
      var remaining = buffer
      while !remaining.isEmpty {
        let written = send(descriptor, remaining.baseAddress, remaining.count, 0)
        guard written > 0 else { throw SocketError.failure(errno) }
        remaining = UnsafeRawBufferPointer(rebasing: remaining.dropFirst(written))
      }
    }
  }

  func readAll(allowEmptyReset: Bool = false) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 8_192)
    while true {
      let count = recv(descriptor, &buffer, buffer.count, 0)
      if count == 0 { return result }
      // A cancelled, incomplete request can close with a FIN or an RST.
      // Never discard partial data or tolerate resets on ordinary requests.
      if count < 0, errno == ECONNRESET, allowEmptyReset, result.isEmpty { return result }
      guard count > 0 else { throw SocketError.failure(errno) }
      result.append(contentsOf: buffer.prefix(count))
    }
  }

  struct Response: Sendable {
    let status: Int
    let fields: [String: String]
    let body: Data

    init(_ data: Data) throws {
      guard let delimiter = data.range(of: Data("\r\n\r\n".utf8)),
        let header = String(data: data[..<delimiter.lowerBound], encoding: .utf8)
      else { throw SocketError.invalidResponse }
      let lines = header.components(separatedBy: "\r\n")
      guard let status = lines.first?.split(separator: " ").dropFirst().first.flatMap({ Int($0) })
      else { throw SocketError.invalidResponse }
      self.status = status
      fields = Dictionary(
        uniqueKeysWithValues: lines.dropFirst().compactMap { line in
          let parts = line.split(separator: ":", maxSplits: 1)
          guard parts.count == 2 else { return nil }
          return (parts[0].lowercased(), parts[1].trimmingCharacters(in: .whitespaces))
        })
      body = Data(data[delimiter.upperBound...])
    }
  }

  static func request(port: UInt16, target: String, method: String = "GET", headers: [String] = [])
    async throws -> Response
  {
    let header = (["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1:\(port)"] + headers)
      .joined(separator: "\r\n")
    return try await exchange(port: port, header: header)
  }

  static func exchange(port: UInt16, header: String) async throws -> Response {
    try await Task.detached {
      let client = try ToolboxClient(port: port)
      try client.write(Data((header + "\r\n\r\n").utf8))
      return try Response(client.readAll())
    }.value
  }
}
