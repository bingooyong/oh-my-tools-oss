import Foundation

public struct OpenAIChatMessage: Codable, Equatable, Hashable, Sendable {
  public let role: String
  public let content: String

  public init(role: String, content: String) throws {
    guard ["system", "user", "assistant"].contains(role), !content.contains("\0"),
      content.utf8.count <= GatewayLimits.maxRequestBytes,
      ClipboardSecretScanner.shared.firstMatch(in: content) == nil
    else { throw GatewayChatError.invalidMessage }
    self.role = role
    self.content = content
  }
}

public struct OpenAIChatRequest: Codable, Equatable, Sendable {
  public let model: String
  public let messages: [OpenAIChatMessage]
  public let stream: Bool

  public init(model: String, messages: [OpenAIChatMessage], stream: Bool = false) throws {
    guard !model.isEmpty, !messages.isEmpty, messages.count <= GatewayLimits.maxSessionTurns else {
      throw GatewayChatError.invalidRequest
    }
    self.model = model
    self.messages = messages
    self.stream = stream
  }
}

public struct OpenAIChatResponse: Codable, Equatable, Sendable {
  public let id: String?
  public let model: String?
  public let content: String
  public let finishReason: String?

  public init(id: String? = nil, model: String? = nil, content: String, finishReason: String? = nil)
  {
    self.id = id
    self.model = model
    self.content = content
    self.finishReason = finishReason
  }

  private enum CodingKeys: String, CodingKey { case id, model, choices }
  private struct Choice: Codable {
    let message: Message
    let finishReason: String?
    private enum CodingKeys: String, CodingKey {
      case message
      case finishReason = "finish_reason"
    }
  }
  private struct Message: Codable { let content: String? }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let choices = try container.decode([Choice].self, forKey: .choices)
    guard let choice = choices.first, let content = choice.message.content else {
      throw GatewayChatError.invalidResponse
    }
    id = try container.decodeIfPresent(String.self, forKey: .id)
    model = try container.decodeIfPresent(String.self, forKey: .model)
    self.content = GatewayTextSanitizer.sanitize(content)
    finishReason = choice.finishReason
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(id, forKey: .id)
    try container.encodeIfPresent(model, forKey: .model)
    try container.encode(
      [Choice(message: Message(content: content), finishReason: finishReason)], forKey: .choices)
  }
}

public struct OpenAIModel: Codable, Equatable, Hashable, Sendable {
  public let id: String
  public let object: String?

  public init(id: String, object: String? = nil) {
    self.id = id
    self.object = object
  }
}

public enum GatewayChatError: Error, Equatable, Sendable {
  case invalidMessage
  case invalidRequest
  case requestTooLarge
  case unauthorized
  case rateLimited
  case serverFailure
  case redirectRejected
  case invalidResponse
  case protocolFailure
  case streamMissingDone
  case responseTooLarge
  case timedOut
  case cancelled
  case busy
  case blockedSensitiveOrigin
  case endpointNotVerified
  case unsupportedStatus(Int)
}

public struct GatewayConversation: Equatable, Sendable {
  public private(set) var messages: [OpenAIChatMessage]

  public init(messages: [OpenAIChatMessage] = []) {
    self.messages = Array(messages.suffix(GatewayLimits.maxSessionTurns))
  }

  public mutating func append(_ message: OpenAIChatMessage) {
    messages.append(message)
    if messages.count > GatewayLimits.maxSessionTurns {
      messages.removeFirst(messages.count - GatewayLimits.maxSessionTurns)
    }
  }

  public mutating func clear() { messages.removeAll(keepingCapacity: false) }
}

public enum GatewayTextSanitizer {
  public static func sanitize(_ value: String) -> String {
    var result = String.UnicodeScalarView()
    var index = value.unicodeScalars.startIndex
    while index < value.unicodeScalars.endIndex {
      let scalar = value.unicodeScalars[index]
      if scalar.value == 0x1B {
        index = value.unicodeScalars.index(after: index)
        if index < value.unicodeScalars.endIndex, value.unicodeScalars[index].value == 0x5B {
          index = value.unicodeScalars.index(after: index)
          while index < value.unicodeScalars.endIndex {
            let next = value.unicodeScalars[index]
            index = value.unicodeScalars.index(after: index)
            if (0x40...0x7E).contains(next.value) { break }
          }
        } else {
          while index < value.unicodeScalars.endIndex {
            let next = value.unicodeScalars[index]
            index = value.unicodeScalars.index(after: index)
            if (0x40...0x7E).contains(next.value) { break }
          }
        }
        continue
      }
      let isBidi =
        (0x202A...0x202E).contains(scalar.value)
        || (0x2066...0x2069).contains(scalar.value)
        || scalar.value == 0x200E || scalar.value == 0x200F
      let isControl = scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A
      if !isBidi && !isControl { result.append(scalar) }
      index = value.unicodeScalars.index(after: index)
    }
    return String(result)
  }
}

public actor OpenAICompatibleGateway {
  private let transport: any GatewayTransport
  private let credentials: any GatewayCredentialStoring
  private let gate: EgressGate

  public init(
    transport: any GatewayTransport, credentials: any GatewayCredentialStoring,
    gate: EgressGate = EgressGate()
  ) {
    self.transport = transport
    self.credentials = credentials
    self.gate = gate
  }

  public func complete(
    profile: GatewayProfile, messages: [OpenAIChatMessage], origin: ActionOrigin = .userLiteral,
    endpointEvidence: GatewayEndpointEvidence? = nil
  ) async throws -> OpenAIChatResponse {
    let body = try encode(OpenAIChatRequest(model: profile.modelID, messages: messages))
    let url = try endpoint(profile: profile, path: "chat/completions")
    try validateEvidence(profile: profile, evidence: endpointEvidence, origins: [origin])
    let lease = try await acquire(
      profile: profile, url: url, method: "POST", body: body, origins: [origin])
    do {
      let token = try await credential(for: profile)
      let approvedBody = try await gate.consume(
        lease, profile: profile, url: url, method: "POST", body: body, origins: [origin])
      let response = try await sendWithBudget(
        GatewayHTTPRequest(
          method: "POST", url: url,
          headers: authorizationHeaders(token: token, contentType: "application/json"),
          body: approvedBody), timeout: profile.timeoutSeconds)
      try validateStatus(response.statusCode)
      guard response.body.count <= GatewayLimits.maxResponseBytes else {
        throw GatewayChatError.responseTooLarge
      }
      do { return try JSONDecoder().decode(OpenAIChatResponse.self, from: response.body) } catch let
        error as GatewayChatError
      { throw error } catch { throw GatewayChatError.invalidResponse }
    } catch {
      await gate.release(lease)
      if let error = error as? GatewayTransportError { throw mapTransportError(error) }
      throw error
    }
  }

  public func stream(
    profile: GatewayProfile, messages: [OpenAIChatMessage], origin: ActionOrigin = .userLiteral,
    endpointEvidence: GatewayEndpointEvidence? = nil
  ) async throws -> [String] {
    let body = try encode(
      OpenAIChatRequest(model: profile.modelID, messages: messages, stream: true))
    let url = try endpoint(profile: profile, path: "chat/completions")
    try validateEvidence(profile: profile, evidence: endpointEvidence, origins: [origin])
    let lease = try await acquire(
      profile: profile, url: url, method: "POST", body: body, origins: [origin])
    do {
      let token = try await credential(for: profile)
      let approvedBody = try await gate.consume(
        lease, profile: profile, url: url, method: "POST", body: body, origins: [origin])
      let response = try await sendWithBudget(
        GatewayHTTPRequest(
          method: "POST", url: url,
          headers: authorizationHeaders(
            token: token, contentType: "application/json", stream: true),
          body: approvedBody), timeout: profile.timeoutSeconds)
      try validateStatus(response.statusCode)
      guard response.body.count <= GatewayLimits.maxResponseBytes else {
        throw GatewayChatError.responseTooLarge
      }
      let events = try SSEDecoder.decode(data: response.body)
      var values: [String] = []
      for event in events where event.data != "[DONE]" {
        guard let data = event.data.data(using: .utf8), !data.isEmpty else { continue }
        let chunk = try JSONDecoder().decode(OpenAIStreamChunk.self, from: data)
        if let content = chunk.choices.first?.delta.content {
          values.append(GatewayTextSanitizer.sanitize(content))
        }
      }
      await gate.release(lease)
      return values
    } catch {
      await gate.release(lease)
      if let error = error as? GatewayTransportError { throw mapTransportError(error) }
      if error is SSEDecoderError { throw GatewayChatError.protocolFailure }
      throw error
    }
  }

  public func models(
    profile: GatewayProfile, origin: ActionOrigin = .userLiteral,
    endpointEvidence: GatewayEndpointEvidence? = nil
  ) async throws -> [OpenAIModel] {
    let url = try endpoint(profile: profile, path: "models")
    let body = Data()
    try validateEvidence(profile: profile, evidence: endpointEvidence, origins: [origin])
    let lease = try await acquire(
      profile: profile, url: url, method: "GET", body: body, origins: [origin])
    do {
      let token = try await credential(for: profile)
      _ = try await gate.consume(
        lease, profile: profile, url: url, method: "GET", body: body, origins: [origin])
      var attempt = 0
      while true {
        do {
          let response = try await sendWithBudget(
            GatewayHTTPRequest(
              method: "GET", url: url, headers: authorizationHeaders(token: token)),
            timeout: profile.timeoutSeconds)
          if (500...599).contains(response.statusCode) && attempt < GatewayLimits.maxRetryCount {
            attempt += 1
            continue
          }
          try validateStatus(response.statusCode)
          guard response.body.count <= GatewayLimits.maxResponseBytes else {
            throw GatewayChatError.responseTooLarge
          }
          let result = try decodeModels(response.body)
          await gate.release(lease)
          return result
        } catch let error as GatewayTransportError {
          throw mapTransportError(error)
        }
      }
    } catch {
      await gate.release(lease)
      throw error
    }
  }

  private func validateEvidence(
    profile: GatewayProfile, evidence: GatewayEndpointEvidence?, origins: Set<ActionOrigin>
  ) throws {
    guard !origins.contains(where: \.localOnly) else {
      throw GatewayChatError.blockedSensitiveOrigin
    }
    guard let evidence else { throw GatewayChatError.endpointNotVerified }
    do {
      try GatewayConnectionPolicy.validate(profile: profile, evidence: evidence, origins: origins)
    } catch { throw GatewayChatError.endpointNotVerified }
  }

  private func credential(for profile: GatewayProfile) async throws -> String {
    try await credentials.credential(for: GatewayCredentialKey(profile: profile))
  }

  private func endpoint(profile: GatewayProfile, path: String) throws -> URL {
    let base = try GatewayURLPolicy.normalizedBaseURL(
      profile.baseURL, trustClass: profile.trustClass)
    return base.appendingPathComponent(path)
  }

  private func encode(_ request: OpenAIChatRequest) throws -> Data {
    let data = try JSONEncoder().encode(request)
    guard data.count <= GatewayLimits.maxRequestBytes else {
      throw GatewayChatError.requestTooLarge
    }
    return data
  }

  private func acquire(
    profile: GatewayProfile, url: URL, method: String, body: Data, origins: Set<ActionOrigin>
  ) async throws -> EgressLease {
    do {
      return try await gate.acquire(
        profile: profile, url: url, method: method, body: body, origins: origins)
    } catch EgressGateError.busy { throw GatewayChatError.busy } catch EgressGateError
      .requestTooLarge
    { throw GatewayChatError.requestTooLarge } catch EgressGateError.fileSearchOriginBlocked,
      EgressGateError.strictDataRequiresOnDevice
    {
      throw GatewayChatError.blockedSensitiveOrigin
    } catch { throw GatewayChatError.endpointNotVerified }
  }

  private func sendWithBudget(
    _ request: GatewayHTTPRequest, timeout: TimeInterval
  ) async throws -> GatewayHTTPResponse {
    do {
      return try await withThrowingTaskGroup(of: GatewayHTTPResponse.self) { group in
        group.addTask { try await self.transport.send(request) }
        group.addTask {
          let nanoseconds = UInt64(max(0, timeout) * 1_000_000_000)
          try await Task.sleep(nanoseconds: nanoseconds)
          throw GatewayTransportError.timedOut
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else {
          throw GatewayTransportError.transport
        }
        return result
      }
    } catch is CancellationError {
      throw GatewayTransportError.cancelled
    }
  }

  private func validateStatus(_ statusCode: Int) throws {
    guard !(300...399).contains(statusCode) else { throw GatewayChatError.redirectRejected }
    switch statusCode {
    case 200...299: return
    case 401, 403: throw GatewayChatError.unauthorized
    case 429: throw GatewayChatError.rateLimited
    case 500...599: throw GatewayChatError.serverFailure
    default: throw GatewayChatError.unsupportedStatus(statusCode)
    }
  }

  private func decodeModels(_ data: Data) throws -> [OpenAIModel] {
    struct Envelope: Codable { let data: [OpenAIModel] }
    do { return try JSONDecoder().decode(Envelope.self, from: data).data } catch {
      throw GatewayChatError.invalidResponse
    }
  }

  private func authorizationHeaders(token: String, contentType: String? = nil, stream: Bool = false)
    -> [String: String]
  {
    var headers = [
      "Authorization": "Bearer \(token)",
      "Accept": stream ? "text/event-stream" : "application/json",
    ]
    if let contentType { headers["Content-Type"] = contentType }
    return headers
  }

  private func mapTransportError(_ error: GatewayTransportError) -> GatewayChatError {
    switch error {
    case .cancelled: .cancelled
    case .timedOut: .timedOut
    case .transport, .endpointNotBound: .endpointNotVerified
    }
  }
}

private struct OpenAIStreamChunk: Decodable {
  struct Choice: Decodable {
    struct Delta: Decodable {
      let content: String?

      private enum CodingKeys: String, CodingKey {
        case content
        case toolCalls = "tool_calls"
        case functionCall = "function_call"
      }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard !container.contains(.toolCalls), !container.contains(.functionCall) else {
          throw GatewayChatError.invalidResponse
        }
        content = try container.decodeIfPresent(String.self, forKey: .content)
      }
    }

    let delta: Delta
  }

  let choices: [Choice]
}
