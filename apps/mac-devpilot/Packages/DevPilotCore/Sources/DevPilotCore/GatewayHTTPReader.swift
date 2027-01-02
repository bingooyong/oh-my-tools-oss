import Foundation

/// The HTTP/1.1 subset used by the gateway. A single exchange owns the source. Never
/// pipeline, follow redirects, decompress, cache cookies or buffer an entire response.
actor GatewayHTTPReader: GatewayResponseBody {
  private enum State {
    case head
    case fixed(Int)
    case chunkSize
    case chunk(Int)
    case chunkEnd, finished, cancelled
  }

  private let source: any GatewayResponseBody
  private var state = State.head
  private var buffer = Data()
  private var reading = false
  private var remainingBudget = GatewayLimits.maxResponseBytes
  private var framingBudget = GatewayLimits.maxResponseBytes

  init(source: any GatewayResponseBody) { self.source = source }

  func response() async throws -> GatewayHTTPResponse {
    guard case .head = state, !reading else { throw GatewayChatError.protocolFailure }
    reading = true
    defer { reading = false }
    do {
      var budget = 32_768
      let statusLine = try await line(limit: budget)
      budget -= statusLine.utf8.count + 2
      let statusParts = statusLine.split(
        separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
      guard statusParts.count >= 2, statusParts[0] == "HTTP/1.1", statusParts[1].count == 3,
        let status = Int(statusParts[1]), (200...599).contains(status)
      else { throw GatewayChatError.protocolFailure }

      var fields: [String: String] = [:]
      while true {
        let header = try await line(limit: budget)
        budget -= header.utf8.count + 2
        if header.isEmpty { break }
        guard let colon = header.firstIndex(of: ":"), colon != header.startIndex,
          header[..<colon].allSatisfy({
            $0.isLetter || $0.isNumber || "!#$%&'*+-.^_`|~".contains($0)
          })
        else { throw GatewayChatError.protocolFailure }
        let name = header[..<colon].lowercased()
        if name == "retry-after", status == 429 {
          let raw = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
          guard fields[name] == nil else { throw GatewayChatError.protocolFailure }
          // Accept only bounded delta-seconds. Never expose an arbitrary server field.
          if raw.utf8.allSatisfy({ (48...57).contains($0) }), let seconds = Int(raw),
            (0...86_400).contains(seconds)
          { fields[name] = String(seconds) }
          continue
        }
        guard
          ["content-length", "transfer-encoding", "content-encoding", "content-type", "trailer"]
            .contains(name)
        else { continue }
        guard fields[name] == nil else { throw GatewayChatError.protocolFailure }
        fields[name] = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      }
      // Only 429 may retain a validated delay. Never forward a body or Location.
      if !(200...299).contains(status) {
        await cancel()
        return GatewayHTTPResponse(statusCode: status, headers: fields.filter { $0.key == "retry-after" })
      }
      guard fields["trailer"] == nil,
        (fields["content-encoding"] ?? "identity").lowercased() == "identity"
      else {
        throw GatewayChatError.protocolFailure
      }
      if let encoding = fields["transfer-encoding"] {
        guard encoding.lowercased() == "chunked", fields["content-length"] == nil else {
          throw GatewayChatError.protocolFailure
        }
        state = .chunkSize
      } else {
        guard let length = fields["content-length"], length.allSatisfy(\.isNumber),
          let count = Int(length)
        else { throw GatewayChatError.protocolFailure }
        guard count <= remainingBudget else { throw GatewayChatError.responseTooLarge }
        state = .fixed(count)
      }
      return GatewayHTTPResponse(statusCode: status, headers: fields, reader: self)
    } catch {
      await cancel()
      throw error
    }
  }

  func cancel() async {
    state = .cancelled
    buffer.removeAll()
    await source.cancel()
  }

  func nextChunk() async throws -> Data? {
    guard !reading else { throw GatewayChatError.protocolFailure }
    reading = true
    defer { reading = false }
    do {
      try Task.checkCancellation()
      while true {
        switch state {
        case .head: throw GatewayChatError.protocolFailure
        case .cancelled: throw CancellationError()
        case .finished:
          guard buffer.isEmpty else { throw GatewayChatError.protocolFailure }
          return nil
        case .fixed(let remaining):
          if remaining == 0 {
            state = .finished
            continue
          }
          let data = try await payload(maximum: remaining)
          guard data.count < remaining || buffer.isEmpty else {
            throw GatewayChatError.protocolFailure
          }
          state = .fixed(remaining - data.count)
          return data
        case .chunkSize:
          let hex = try await line(limit: 18)
          guard hex.allSatisfy(\.isHexDigit), let count = Int(hex, radix: 16) else {
            throw GatewayChatError.protocolFailure
          }
          framingBudget -= hex.utf8.count + 4
          guard count <= remainingBudget, framingBudget >= 0 else {
            throw GatewayChatError.responseTooLarge
          }
          if count == 0 {
            guard try await line(limit: 2).isEmpty else { throw GatewayChatError.protocolFailure }
            state = .finished
          } else {
            remainingBudget -= count
            state = .chunk(count)
          }
        case .chunk(let remaining):
          let data = try await payload(maximum: remaining)
          state = data.count == remaining ? .chunkEnd : .chunk(remaining - data.count)
          return data
        case .chunkEnd:
          guard try await line(limit: 2).isEmpty else { throw GatewayChatError.protocolFailure }
          state = .chunkSize
        }
      }
    } catch {
      await cancel()
      throw error
    }
  }

  private func payload(maximum: Int) async throws -> Data {
    if buffer.isEmpty { try await fill() }
    let data = buffer.prefix(maximum)
    buffer.removeFirst(data.count)
    return Data(data)
  }

  /// Scan each byte at most once even when a peer fragments a header across many packets.
  private func line(limit: Int) async throws -> String {
    var scanned = 0
    while true {
      if let end = buffer.dropFirst(scanned).firstIndex(of: 10) {
        let bytes = buffer[..<end]
        guard bytes.count + 1 <= limit, bytes.last == 13,
          bytes.dropLast().allSatisfy({ $0 == 9 || (32...126).contains($0) })
        else { throw GatewayChatError.protocolFailure }
        buffer.removeFirst(bytes.count + 1)
        return String(decoding: bytes.dropLast(), as: UTF8.self)
      }
      scanned = buffer.count
      guard scanned < limit else { throw GatewayChatError.protocolFailure }
      try await fill()
    }
  }

  private func fill() async throws {
    try Task.checkCancellation()
    guard let bytes = try await source.nextChunk(), !bytes.isEmpty else {
      throw GatewayChatError.protocolFailure
    }
    try Task.checkCancellation()
    if case .cancelled = state { throw CancellationError() }
    buffer.append(bytes)
  }
}
