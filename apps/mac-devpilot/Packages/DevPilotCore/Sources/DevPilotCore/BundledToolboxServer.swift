import Darwin
import Foundation
import Network

/// Serves the ToolDock build from an application-owned directory on IPv4 loopback.
@MainActor
public final class BundledToolboxServer {
  private struct ListenerAttempt {
    let id = UUID()
    let listener: NWListener
  }

  private struct Run {
    let id: UUID
    let files: ToolboxFiles
    let requestedPort: UInt16
    var ready: CheckedContinuation<UInt16, any Error>?
    var attempt: ListenerAttempt?
    var retrying = false
    var retriesRemaining = 4
    var boundPort: UInt16?
  }

  private struct ActiveConnection {
    let connection: NWConnection
    let expiry: Task<Void, Never>

    func cancel() {
      expiry.cancel()
      connection.cancel()
    }
  }

  private enum StartError: LocalizedError {
    case missingIndex
    case bind(port: UInt16, reason: String)
    case listenerStopped(port: UInt16, reason: String)

    var errorDescription: String? {
      switch self {
      case .missingIndex:
        String(localized: "The bundled ToolDock index.html is missing or unreadable.")
      case .bind(let port, let reason):
        String(localized: "Could not start ToolDock on 127.0.0.1:\(String(port)). \(reason)")
      case .listenerStopped(let port, let reason):
        String(localized: "ToolDock stopped listening on 127.0.0.1:\(String(port)). \(reason)")
      }
    }
  }

  private static let maximumConnections = 32
  private let requestQueue = DispatchQueue(label: "devpilot.bundled-toolbox")
  private let onFailure: (@MainActor (any Error) -> Void)?
  private var run: Run?
  private var retiring: ListenerAttempt?
  private var connections: [UUID: ActiveConnection] = [:]

  public init(onFailure: (@MainActor (any Error) -> Void)? = nil) {
    self.onFailure = onFailure
  }

  deinit {
    run?.attempt?.listener.cancel()
    retiring?.listener.cancel()
    for active in connections.values { active.cancel() }
  }

  public func start(root: URL, port: UInt16) async throws -> UInt16 {
    try Task.checkCancellation()
    guard let files = ToolboxFiles(root: root), (try? files.open(["index.html"])) != nil else {
      throw StartError.missingIndex
    }
    stop()

    let id = UUID()
    return try await withTaskCancellationHandler {
      let boundPort = try await withCheckedThrowingContinuation { ready in
        run = Run(id: id, files: files, requestedPort: port, ready: ready)
        startListenerIfPossible()
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(5)) { [weak self] in
          guard let self, self.run?.id == id, self.run?.ready != nil else { return }
          self.endRun(
            with: StartError.bind(port: port, reason: String(localized: "The listener timed out.")))
        }
      }
      if Task.isCancelled {
        cancelRun(id: id)
        throw CancellationError()
      }
      guard run?.id == id else { throw CancellationError() }
      return boundPort
    } onCancel: { [weak self] in
      Task { @MainActor in self?.cancelRun(id: id) }
    }
  }

  public func stop() {
    endRun(with: CancellationError())
  }

  private func cancelRun(id: UUID) {
    guard run?.id == id else { return }
    stop()
  }

  private func endRun(with error: any Error, alreadyCancelled: Bool = false) {
    guard let current = run else { return }
    run = nil
    if !alreadyCancelled, let attempt = current.attempt {
      retire(attempt)
    }
    for active in connections.values { active.cancel() }
    connections.removeAll()
    current.ready?.resume(throwing: error)
  }

  private func retire(_ attempt: ListenerAttempt) {
    retiring = attempt
    attempt.listener.cancel()
  }

  private func startListenerIfPossible() {
    guard retiring == nil, let current = run, current.attempt == nil, !current.retrying else {
      return
    }

    let parameters = NWParameters.tcp
    let port = NWEndpoint.Port(rawValue: current.requestedPort) ?? .any
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
    let listener: NWListener
    do {
      listener = try NWListener(using: parameters)
    } catch {
      handleListenerError(error, current: current)
      return
    }

    let attempt = ListenerAttempt(listener: listener)
    let id = attempt.id
    run?.attempt = attempt
    // Listener callbacks are delivered on the main queue, in listener order.
    listener.stateUpdateHandler = { [weak self] state in
      MainActor.assumeIsolated { self?.listenerChanged(state, id: id) }
    }
    listener.newConnectionHandler = { [weak self] connection in
      MainActor.assumeIsolated {
        guard let self else {
          connection.cancel()
          return
        }
        self.accept(connection, attemptID: id)
      }
    }
    listener.start(queue: .main)
  }

  private func listenerChanged(_ state: NWListener.State, id: UUID) {
    // Network.framework releases the listening socket asynchronously on cancel.
    if state == .cancelled, retiring?.id == id {
      retiring = nil
      startListenerIfPossible()
      return
    }
    guard let current = run, let attempt = current.attempt, attempt.id == id else { return }
    switch state {
    case .ready:
      guard let port = attempt.listener.port?.rawValue, port != 0,
        current.requestedPort == 0 || current.requestedPort == port
      else {
        endRun(
          with: StartError.bind(
            port: current.requestedPort, reason: String(localized: "No port was assigned.")))
        return
      }
      run?.boundPort = port
      run?.ready = nil
      current.ready?.resume(returning: port)
    case .failed(let error), .waiting(let error):
      handleListenerError(error, current: current)
    case .cancelled:
      failRun(
        current, reason: String(localized: "The listener was cancelled."), alreadyCancelled: true)
    case .setup:
      break
    @unknown default:
      break
    }
  }

  private func handleListenerError(_ error: any Error, current: Run) {
    guard current.boundPort == nil, current.requestedPort != 0, current.retriesRemaining > 0,
      error as? NWError == .posix(.EADDRINUSE)
    else {
      failRun(current, reason: error.localizedDescription)
      return
    }
    // Other listener instances may still be releasing the port. Retry without enabling socket reuse.
    run?.retriesRemaining -= 1
    run?.retrying = true
    run?.attempt = nil
    if let attempt = current.attempt { retire(attempt) }
    let id = current.id
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
      guard let self, self.run?.id == id else { return }
      self.run?.retrying = false
      self.startListenerIfPossible()
    }
  }

  private func failRun(_ current: Run, reason: String, alreadyCancelled: Bool = false) {
    if let port = current.boundPort {
      let error = StartError.listenerStopped(port: port, reason: reason)
      endRun(with: error, alreadyCancelled: alreadyCancelled)
      onFailure?(error)
    } else {
      endRun(
        with: StartError.bind(port: current.requestedPort, reason: reason),
        alreadyCancelled: alreadyCancelled)
    }
  }

  private func accept(_ connection: NWConnection, attemptID: UUID) {
    guard let run, run.attempt?.id == attemptID, let port = run.boundPort,
      connections.count < Self.maximumConnections
    else {
      connection.cancel()
      return
    }

    let id = UUID()
    let expiry = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(5)) } catch { return }
      self?.closeConnection(id: id)
    }
    connections[id] = ActiveConnection(connection: connection, expiry: expiry)

    let handler = ToolboxHTTPConnection(
      connection: connection, files: run.files, authority: "127.0.0.1:\(port)",
      finish: { [weak self] in
        Task { @MainActor in self?.closeConnection(id: id) }
      })
    handler.start(queue: requestQueue)
  }

  private func closeConnection(id: UUID) {
    connections.removeValue(forKey: id)?.cancel()
  }
}

private struct ToolboxHTTPConnection: Sendable {
  private static let headerLimit = 16_384
  private static let chunkSize = 65_536
  private static let headerEnd = Data([13, 10, 13, 10])

  let connection: NWConnection
  let files: ToolboxFiles
  let authority: String
  let finish: @Sendable () -> Void

  func start(queue: DispatchQueue) {
    connection.stateUpdateHandler = { [finish] state in
      switch state {
      case .failed, .cancelled: finish()
      default: break
      }
    }
    connection.start(queue: queue)
    receiveHeader()
  }

  private func receiveHeader(_ previous: Data = Data()) {
    connection.receive(
      minimumIncompleteLength: 1, maximumLength: Self.headerLimit - previous.count
    ) { input, _, complete, error in
      guard error == nil else {
        finish()
        return
      }
      var buffer = previous
      if let input { buffer.append(input) }
      // A delimiter can overlap at most the last three bytes of the previous receive.
      let searchStart = max(0, previous.count - (Self.headerEnd.count - 1))
      if let end = buffer.range(of: Self.headerEnd, in: searchStart..<buffer.count) {
        handleRequest(buffer.prefix(upTo: end.lowerBound))
      } else if buffer.count == Self.headerLimit {
        sendStatus("431 Request Header Fields Too Large")
      } else if complete {
        finish()
      } else {
        receiveHeader(buffer)
      }
    }
  }

  private func handleRequest(_ header: Data) {
    guard let request = ToolboxRequest(header) else {
      sendStatus("400 Bad Request")
      return
    }
    guard request.headers["host"] == authority else {
      sendStatus("400 Bad Request")
      return
    }
    guard request.method == "GET" || request.method == "HEAD" else {
      sendStatus("405 Method Not Allowed", fields: ["Allow: GET, HEAD"])
      return
    }
    guard request.headers["transfer-encoding"] == nil, request.headers["expect"] == nil,
      request.headers["content-length"] == nil || request.headers["content-length"] == "0",
      let path = request.path
    else {
      sendStatus("400 Bad Request")
      return
    }
    // An installed service worker can keep answering after the native listener stops.
    guard request.headers["service-worker"] == nil else {
      sendStatus("403 Forbidden")
      return
    }

    let requestedFile = path.isEmpty ? ["index.html"] : path
    let headOnly = request.method == "HEAD"
    do {
      if let file = try files.open(requestedFile) {
        if !request.hasTrailingSlash || path.isEmpty {
          sendFile(file, name: requestedFile.last ?? "", headOnly: headOnly)
          return
        }
      } else if request.isNavigation(to: path), let index = try files.open(["index.html"]) {
        sendFile(index, name: "index.html", headOnly: headOnly)
        return
      }
    } catch {
      // Files rejected by the descriptor checks must not reach history fallback.
    }
    sendStatus("404 Not Found")
  }

  private func sendStatus(_ status: String, fields: [String] = []) {
    send(Self.responseHeader(status, length: 0, fields: fields), final: true)
  }

  private func sendFile(_ file: ToolboxFile, name: String, headOnly: Bool) {
    let header = Self.responseHeader(
      "200 OK", length: file.size, fields: ["Content-Type: \(Self.mimeType(for: name))"])
    if headOnly || file.size == 0 {
      send(header, final: true)
    } else {
      send(header, final: false) { sendBody(file, offset: 0) }
    }
  }

  private func sendBody(_ file: ToolboxFile, offset: Int) {
    let nextSize = min(Self.chunkSize, file.size - offset)
    guard let chunk = file.read(offset: offset, count: nextSize) else {
      finish()
      return
    }
    let nextOffset = offset + chunk.count
    send(chunk, final: nextOffset == file.size) { sendBody(file, offset: nextOffset) }
  }

  private func send(_ bytes: Data, final: Bool, next: @escaping @Sendable () -> Void = {}) {
    connection.send(
      content: bytes, contentContext: final ? .finalMessage : .defaultMessage, isComplete: true,
      completion: .contentProcessed { error in
        if error != nil || final {
          finish()
        } else {
          next()
        }
      })
  }

  private static func responseHeader(_ status: String, length: Int, fields: [String]) -> Data {
    let lines =
      [
        "HTTP/1.1 \(status)", "Connection: close", "Content-Length: \(length)",
        "Cache-Control: no-store", "X-Content-Type-Options: nosniff",
        "Cross-Origin-Resource-Policy: same-origin",
        "Content-Security-Policy: frame-ancestors 'none'",
      ] + fields
    return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
  }

  private static func mimeType(for name: String) -> String {
    switch (name as NSString).pathExtension.lowercased() {
    case "html", "htm": "text/html; charset=utf-8"
    case "js", "mjs": "text/javascript; charset=utf-8"
    case "css": "text/css; charset=utf-8"
    case "json", "map": "application/json"
    case "webmanifest": "application/manifest+json"
    case "wasm": "application/wasm"
    case "svg": "image/svg+xml"
    case "png": "image/png"
    case "jpg", "jpeg": "image/jpeg"
    case "webp": "image/webp"
    case "avif": "image/avif"
    case "gif": "image/gif"
    case "ico": "image/x-icon"
    case "woff": "font/woff"
    case "woff2": "font/woff2"
    case "ttf": "font/ttf"
    case "otf": "font/otf"
    case "txt": "text/plain; charset=utf-8"
    case "xml": "application/xml"
    default: "application/octet-stream"
    }
  }
}

private struct ToolboxRequest {
  let method: Substring
  let target: Substring
  let headers: [String: String]

  init?(_ bytes: Data) {
    guard let text = String(data: bytes, encoding: .utf8) else { return nil }
    let lines = text.components(separatedBy: "\r\n")
    guard let first = lines.first else { return nil }
    let fields = first.split(separator: " ", omittingEmptySubsequences: false)
    guard fields.count == 3, Self.isToken(fields[0]),
      fields[2] == "HTTP/1.1" || fields[2] == "HTTP/1.0"
    else { return nil }

    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":"), Self.isToken(line[..<colon]) else {
        return nil
      }
      let name = line[..<colon].lowercased()
      let value = line[line.index(after: colon)...]
      guard headers[name] == nil,
        value.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) })
      else { return nil }
      headers[name] = value.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }
    self.method = fields[0]
    self.target = fields[1]
    self.headers = headers
  }

  private static func isToken(_ text: Substring) -> Bool {
    !text.isEmpty
      && text.utf8.allSatisfy {
        switch $0 {
        case 48...57, 65...90, 97...122, 33, 35...39, 42, 43, 45, 46, 94...96, 124, 126: true
        default: false
        }
      }
  }

  private var rawPath: Substring { target.prefix { $0 != "?" } }
  var hasTrailingSlash: Bool { rawPath.hasSuffix("/") }

  var path: [String]? {
    guard target.utf8.count <= 4_096, rawPath.hasPrefix("/"), !rawPath.hasPrefix("//"),
      !target.contains("#"), target.utf8.allSatisfy({ (33...126).contains($0) })
    else { return nil }

    let withoutTrailingSlash = hasTrailingSlash ? rawPath.dropLast() : rawPath
    if withoutTrailingSlash.isEmpty { return [] }
    let components = withoutTrailingSlash.dropFirst().split(
      separator: "/", omittingEmptySubsequences: false)
    var path: [String] = []
    for component in components {
      guard let decoded = component.removingPercentEncoding, !decoded.isEmpty,
        decoded.utf8.first != 46,
        decoded.utf8.allSatisfy({ $0 >= 32 && $0 != 37 && $0 != 47 && $0 != 92 && $0 != 127 })
      else { return nil }
      path.append(decoded)
    }
    return path
  }

  func isNavigation(to path: [String]) -> Bool {
    guard let name = path.last, !name.utf8.contains(46), path.first?.lowercased() != "assets" else {
      return false
    }
    if let mode = headers["sec-fetch-mode"] { return mode == "navigate" }
    return headers["accept"]?.split(separator: ",").contains { mediaRange in
      let mediaType = mediaRange.prefix { $0 != ";" }
      return mediaType.trimmingCharacters(in: .whitespaces).lowercased() == "text/html"
    } == true
  }
}

/// Keep the bundle root open and traverse each child relative to its directory descriptor.
private final class ToolboxFiles: Sendable {
  private enum LookupError: Error { case unavailable }

  private let descriptor: Int32

  init?(root: URL) {
    guard root.isFileURL else { return nil }
    let descriptor = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    self.descriptor = descriptor
  }

  deinit { Darwin.close(descriptor) }

  func open(_ path: [String]) throws -> ToolboxFile? {
    guard let name = path.last else { throw LookupError.unavailable }
    var directory = descriptor
    defer { if directory != descriptor { Darwin.close(directory) } }
    for component in path.dropLast() {
      let child = openat(directory, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      guard child >= 0 else { return try absentFile() }
      if directory != descriptor { Darwin.close(directory) }
      directory = child
    }
    let file = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard file >= 0 else { return try absentFile() }
    var status = stat()
    guard fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_nlink == 1,
      let size = Int(exactly: status.st_size), size >= 0
    else {
      Darwin.close(file)
      throw LookupError.unavailable
    }
    return ToolboxFile(descriptor: file, size: size)
  }

  private func absentFile() throws -> ToolboxFile? {
    guard errno == ENOENT else { throw LookupError.unavailable }
    return nil
  }
}

private final class ToolboxFile: Sendable {
  private let descriptor: Int32
  let size: Int

  init(descriptor: Int32, size: Int) {
    self.descriptor = descriptor
    self.size = size
  }

  deinit { Darwin.close(descriptor) }

  func read(offset: Int, count: Int) -> Data? {
    var bytes = Data(count: count)
    let length = bytes.withUnsafeMutableBytes { buffer in
      pread(descriptor, buffer.baseAddress, count, off_t(offset))
    }
    guard length > 0 else { return nil }
    bytes.count = length
    return bytes
  }
}
