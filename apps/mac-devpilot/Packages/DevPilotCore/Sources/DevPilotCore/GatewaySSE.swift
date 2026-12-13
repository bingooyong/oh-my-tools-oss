import Foundation

public struct ServerSentEvent: Equatable, Sendable {
  public let event: String?
  public let id: String?
  public let data: String

  public init(event: String? = nil, id: String? = nil, data: String) {
    self.event = event
    self.id = id
    self.data = data
  }
}

public enum SSEDecoderError: Error, Equatable, Sendable {
  case invalidUTF8
  case frameTooLarge
  case responseTooLarge
  case tooManyEvents
  case missingDone
  case incompleteFrame
  case dataAfterDone
}

/// Counts raw frame bytes as they arrive. A pending CR may be followed by LF in the next chunk.
public struct SSEDecoder: Sendable {
  private var pendingLine = Data()
  private var pendingCR = false
  private var eventName: String?
  private var eventID: String?
  private var dataLines: [String] = []
  private var eventsSeen = 0
  private var totalBytes = 0
  private var frameBytes = 0
  public private(set) var hasDone = false

  public init() {}

  public mutating func append(_ chunk: Data) throws -> [ServerSentEvent] {
    guard chunk.count <= GatewayLimits.maxResponseBytes - totalBytes else {
      throw SSEDecoderError.responseTooLarge
    }
    totalBytes += chunk.count
    var events: [ServerSentEvent] = []
    for byte in chunk {
      if pendingCR {
        pendingCR = false
        if byte == 10 { try countByte() }
        if let event = try consumeLine() { events.append(event) }
        if byte == 10 { continue }
      }
      guard !hasDone || byte == 10 || byte == 13 else { throw SSEDecoderError.dataAfterDone }
      try countByte()
      switch byte {
      case 13: pendingCR = true
      case 10:
        if let event = try consumeLine() { events.append(event) }
      default: pendingLine.append(byte)
      }
    }
    return events
  }

  public mutating func finish() throws -> [ServerSentEvent] {
    var events: [ServerSentEvent] = []
    if pendingCR {
      pendingCR = false
      if let event = try consumeLine() { events.append(event) }
    }
    guard frameBytes == 0 else { throw SSEDecoderError.incompleteFrame }
    return events
  }

  public static func decode(chunks: [Data], requireDone: Bool = true) throws -> [ServerSentEvent] {
    var decoder = Self()
    var result: [ServerSentEvent] = []
    for chunk in chunks { result.append(contentsOf: try decoder.append(chunk)) }
    result.append(contentsOf: try decoder.finish())
    if requireDone, !decoder.hasDone { throw SSEDecoderError.missingDone }
    return result
  }

  public static func decode(data: Data, requireDone: Bool = true) throws -> [ServerSentEvent] {
    try decode(chunks: [data], requireDone: requireDone)
  }

  private mutating func countByte() throws {
    frameBytes += 1
    guard frameBytes <= GatewayLimits.maxFrameBytes else { throw SSEDecoderError.frameTooLarge }
  }

  private mutating func consumeLine() throws -> ServerSentEvent? {
    guard !pendingLine.isEmpty else {
      frameBytes = 0
      defer {
        eventName = nil
        dataLines.removeAll(keepingCapacity: true)
      }
      guard !dataLines.isEmpty else { return nil }
      eventsSeen += 1
      guard eventsSeen <= GatewayLimits.maxEvents else { throw SSEDecoderError.tooManyEvents }
      let data = dataLines.joined(separator: "\n")
      hasDone = data == "[DONE]"
      return ServerSentEvent(event: eventName, id: eventID, data: data)
    }
    guard let line = String(data: pendingLine, encoding: .utf8) else {
      throw SSEDecoderError.invalidUTF8
    }
    pendingLine.removeAll(keepingCapacity: true)
    let separator = line.firstIndex(of: ":") ?? line.endIndex
    let field = line[..<separator]
    var value = line[separator...].dropFirst()
    if value.first == " " { value = value.dropFirst() }
    switch field {
    case "event": eventName = String(value)
    case "id" where !value.contains("\0"): eventID = String(value)
    case "data": dataLines.append(String(value))
    default: break  // Comments and unknown extension fields have no effect.
    }
    return nil
  }
}
