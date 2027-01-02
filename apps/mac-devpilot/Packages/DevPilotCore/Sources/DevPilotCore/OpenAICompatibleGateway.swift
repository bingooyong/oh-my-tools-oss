import Foundation

public struct OpenAIChatMessage: Encodable, Equatable, Hashable, Sendable {
  public let role: String
  public let content: String
  public let origins: Set<ActionOrigin>

  // Provenance is controller-owned metadata. It must not be sent to a provider.
  private enum CodingKeys: String, CodingKey { case role, content }

  public init(role: String, content: String, origins: Set<ActionOrigin> = [.userLiteral]) throws {
    guard ["system", "user", "assistant"].contains(role), !content.contains("\0"), !origins.isEmpty
    else { throw GatewayChatError.invalidMessage }
    guard content.utf8.count <= GatewayLimits.maxRequestBytes else {
      throw GatewayChatError.requestTooLarge
    }
    self.role = role
    self.origins = origins
    if ClipboardSecretScanner.shared.firstMatch(in: content) != nil {
      // The scanner deliberately returns no matched bytes or ranges. Replace the entire field.
      self.content = "<REDACTED_\(UUID().uuidString)>"
    } else {
      self.content = content
    }
  }
}

public struct OpenAIChatRequest: Encodable, Equatable, Sendable {
  public let model: String
  public let messages: [OpenAIChatMessage]
  public let stream: Bool

  public init(model: String, messages: [OpenAIChatMessage], stream: Bool = false) throws {
    guard !model.isEmpty, !messages.isEmpty,
      messages.count <= 2 * GatewayLimits.maxSessionTurns + 1,
      messages.filter({ $0.role == "user" }).count <= GatewayLimits.maxSessionTurns
    else { throw GatewayChatError.invalidRequest }
    self.model = model
    self.messages = messages
    self.stream = stream
  }
}

private struct OpenAIText: Decodable {
  let content: String?

  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: StrictCodingKey.self)
    guard !fields.contains(.init("tool_calls")), !fields.contains(.init("function_call")) else {
      throw GatewayChatError.protocolFailure
    }
    content = try fields.decodeIfPresent(String.self, forKey: .init("content"))
  }
}

private struct OpenAIChoice: Decodable {
  let message: OpenAIText?
  let delta: OpenAIText?
  let finishReason: String?

  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: StrictCodingKey.self)
    finishReason = try fields.decodeIfPresent(String.self, forKey: .init("finish_reason"))
    guard !fields.contains(.init("tool_calls")), !fields.contains(.init("function_call")),
      finishReason != "tool_calls", finishReason != "function_call"
    else { throw GatewayChatError.protocolFailure }
    message = try fields.decodeIfPresent(OpenAIText.self, forKey: .init("message"))
    delta = try fields.decodeIfPresent(OpenAIText.self, forKey: .init("delta"))
  }
}

public struct OpenAIChatResponse: Decodable, Equatable, Sendable {
  public let id: String?
  public let model: String?
  public let content: String
  public let finishReason: String?

  private enum CodingKeys: String, CodingKey { case id, model, choices }

  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    let choices = try fields.decode([OpenAIChoice].self, forKey: .choices)
    guard let choice = choices.first, let text = choice.message?.content else {
      throw GatewayChatError.invalidResponse
    }
    id = try fields.decodeIfPresent(String.self, forKey: .id).map(GatewayTextSanitizer.sanitize)
    model = try fields.decodeIfPresent(String.self, forKey: .model).map(
      GatewayTextSanitizer.sanitize)
    content = GatewayTextSanitizer.sanitize(text)
    finishReason = choice.finishReason.map(GatewayTextSanitizer.sanitize)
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
  case invalidMessage, invalidRequest, requestTooLarge, unauthorized, rateLimited, serverFailure
  case redirectRejected, invalidResponse, protocolFailure, streamMissingDone, responseTooLarge
  case timedOut, cancelled, busy, blockedSensitiveOrigin, endpointNotVerified
  case unsupportedStatus(Int)
}

public struct GatewayConversation: Equatable, Sendable {
  public private(set) var messages: [OpenAIChatMessage] = []

  public init(messages: [OpenAIChatMessage] = []) {
    for message in messages { append(message) }
  }

  public var origins: Set<ActionOrigin> {
    messages.reduce(into: Set<ActionOrigin>()) { $0.formUnion($1.origins) }
  }

  public mutating func append(_ message: OpenAIChatMessage) {
    messages.append(message)
    let turns = messages.indices.filter { messages[$0].role == "user" }
    if turns.count > GatewayLimits.maxSessionTurns {
      messages.removeSubrange(turns[0]..<turns[1])
    }
    let maxMessages = 2 * GatewayLimits.maxSessionTurns + 1
    if messages.count > maxMessages { messages.removeFirst(messages.count - maxMessages) }
  }

  public mutating func clear() { messages.removeAll() }
}

public enum GatewayTextSanitizer {
  public static func sanitize(_ value: String) -> String {
    var sanitizer = GatewayOutputFilter()
    return sanitizer.append(value)
  }
}

/// The filter spans provider deltas so split ANSI sequences cannot reappear in the UI.
private struct GatewayOutputFilter {
  private enum State { case text, escape, csi, osc, oscEscape }
  private var state = State.text

  mutating func append(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      let code = scalar.value
      switch state {
      case .escape:
        switch code {
        case 0x5b: state = .csi
        case 0x5d: state = .osc
        default: state = .text
        }
      case .csi:
        if (0x40...0x7e).contains(code) { state = .text }
      case .osc:
        if code == 0x07 || code == 0x9c { state = .text }
        if code == 0x1b { state = .oscEscape }
      case .oscEscape:
        state = code == 0x5c ? .text : .osc
      case .text:
        switch code {
        case 0x1b: state = .escape
        case 0x9b: state = .csi
        case 0x9d: state = .osc
        case 9, 10: result.append(scalar)
        case 0...31, 127...159, 0x061c, 0x200e, 0x200f, 0x202a...0x202e, 0x2066...0x2069: break
        default: result.append(scalar)
        }
      }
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
    gate: EgressGate = .shared
  ) {
    self.transport = transport
    self.credentials = credentials
    self.gate = gate
  }

  public func complete(
    profile: GatewayProfile, messages: [OpenAIChatMessage], origin: ActionOrigin = .userLiteral,
    endpointEvidence: GatewayEndpointEvidence? = nil
  ) async throws -> OpenAIChatResponse {
    let reply = try await request(
      profile: profile, messages: messages, origin: origin,
      evidence: endpointEvidence, stream: false)
    return try Self.decode(OpenAIChatResponse.self, from: reply.data)
  }

  public func stream(
    profile: GatewayProfile, messages: [OpenAIChatMessage], origin: ActionOrigin = .userLiteral,
    endpointEvidence: GatewayEndpointEvidence? = nil,
    onDelta: (@Sendable (String) async -> Void)? = nil
  ) async throws -> [String] {
    let reply = try await request(
      profile: profile, messages: messages, origin: origin,
      evidence: endpointEvidence, stream: true, onDelta: onDelta)
    return reply.deltas
  }

  /// Only the checked loopback path may consume a prompt with private local context.
  /// Preserve the byte budget and exact JSON measured by the packer through gate consumption.
  public func companionReply(
    profile: GatewayProfile, evidence: GatewayEndpointEvidence, persona: String, user: String,
    memories: [String], history: [String], agents: String = "", userProfile: String = "",
    memoryIndex: String = "", moodSnapshot: String = "",
    onDelta: (@Sendable (String) async -> Void)? = nil
  ) async throws -> String {
    guard profile.trustClass == .onDevice, transport is LoopbackLocalGatewayTransport,
      LoopbackLocalGatewayTransport.isValidLoopbackEvidence(evidence)
    else { throw GatewayChatError.endpointNotVerified }
    let body = try CompanionPromptPacker.pack(
      persona: persona, user: user, memories: memories, history: history, model: profile.modelID,
      agents: agents, userProfile: userProfile, memoryIndex: memoryIndex, moodSnapshot: moodSnapshot
    )
    let reply = try await request(
      profile: profile, messages: [], origin: .companionMemoryL0, evidence: evidence,
      stream: true, packedCompanionBody: body, onDelta: onDelta)
    return LocalInferenceGuard.sanitizeOutput(reply.deltas.joined())
  }

  public func models(
    profile: GatewayProfile, origin: ActionOrigin = .userLiteral,
    endpointEvidence: GatewayEndpointEvidence? = nil
  ) async throws -> [OpenAIModel] {
    struct Envelope: Decodable { let data: [OpenAIModel] }
    let reply: Reply
    do {
      reply = try await request(
        profile: profile, messages: nil, origin: origin,
        evidence: endpointEvidence, stream: false)
    } catch GatewayChatError.unsupportedStatus(404), GatewayChatError.unsupportedStatus(405) {
      // Some compatible gateways only implement chat. Allow manual model selection.
      return []
    }
    let models = try Self.decode(Envelope.self, from: reply.data).data
    guard
      models.allSatisfy({
        !$0.id.isEmpty && $0.id.utf8.count <= 256 && $0.id == GatewayTextSanitizer.sanitize($0.id)
      })
    else { throw GatewayChatError.invalidResponse }
    return models
  }

  /// Public-context consent is represented by the dedicated profile mode. Local L0 data
  /// must continue through companionReply; this API accepts only filtered summaries.
  public func companionCloudReply(
    profile: GatewayProfile, evidence: GatewayEndpointEvidence, question: String,
    persona: String, memories: [String], history: [String],
    step: CompanionDialogueStep = .plain,
    onDelta: (@Sendable (String) async -> Void)? = nil
  ) async throws -> String {
    guard profile.endpointMode == .companionCloud, profile.trustClass == .publicCloud,
      profile.baseURL == CompanionCloudContext.baseURL
    else { throw GatewayChatError.endpointNotVerified }
    let deadline = ContinuousClock.now.advanced(by: .seconds(profile.timeoutSeconds))
    let stream = profile.streamMode == .enabled
    let body = try CompanionCloudContext.pack(
      question: question, persona: persona,
      memories: memories, history: history, model: profile.modelID, stream: stream, step: step)
    let reply = try await request(
      profile: profile, messages: [], origin: .companionCloudContext,
      evidence: evidence, stream: stream, packedCloudBody: body, onDelta: onDelta)
    let content =
      stream
      ? reply.deltas.joined()
      : try Self.decode(OpenAIChatResponse.self, from: reply.data).content
    let safeContent =
      ClipboardSecretScanner.shared.firstMatch(in: content) == nil
      ? CompanionCloudContext.bounded(content, bytes: 8_192) : "<REDACTED>"
    if !stream, let onDelta {
      try await Self.withDeadline(deadline) { await onDelta(safeContent) }
    }
    try Task.checkCancellation()
    return safeContent
  }

  /// Conservative, bounded privacy screening for questions and cloud context summaries.
  public nonisolated static func companionCloudSafe(_ text: String) -> Bool {
    CompanionCloudContext.safe(text)
  }

  private struct Reply: Sendable {
    var data = Data()
    var deltas: [String] = []
  }

  private func request(
    profile: GatewayProfile, messages: [OpenAIChatMessage]?, origin: ActionOrigin,
    evidence: GatewayEndpointEvidence?, stream: Bool, packedCompanionBody: Data? = nil,
    packedCloudBody: Data? = nil,
    onDelta: (@Sendable (String) async -> Void)? = nil
  ) async throws -> Reply {
    guard
      profile.endpointMode == .openAICompatible && packedCloudBody == nil
        || profile.endpointMode == .companionCloud && packedCloudBody != nil
          && packedCompanionBody == nil && origin == .companionCloudContext
    else { throw GatewayChatError.invalidRequest }
    let deadline = ContinuousClock.now.advanced(by: .seconds(profile.timeoutSeconds))
    var origins: Set<ActionOrigin> = [origin]
    for message in messages ?? [] { origins.formUnion(message.origins) }
    guard !origins.contains(where: \.localOnly) else {
      throw GatewayChatError.blockedSensitiveOrigin
    }
    guard let evidence, transport.accepts(evidence) else {
      throw GatewayChatError.endpointNotVerified
    }
    do {
      try GatewayConnectionPolicy.validate(profile: profile, evidence: evidence, origins: origins)
    } catch is EgressGateError { throw GatewayChatError.blockedSensitiveOrigin } catch {
      throw GatewayChatError.endpointNotVerified
    }

    let method = messages == nil ? "GET" : "POST"
    let path = messages == nil ? "models" : "chat/completions"
    let url = evidence.baseURL.appendingPathComponent(path)
    var body = Data()
    if let packedCloudBody {
      body = packedCloudBody
    } else if let packedCompanionBody {
      body = packedCompanionBody
      origins.insert(.userLiteral)
    } else if let messages {
      let request = try OpenAIChatRequest(
        model: profile.modelID, messages: messages, stream: stream)
      body = try JSONEncoder().encode(request)
    }
    let lease: EgressLease
    do {
      lease = try await gate.acquire(
        profile: profile, url: url, method: method, body: body, origins: origins)
    } catch EgressGateError.busy { throw GatewayChatError.busy } catch EgressGateError
      .requestTooLarge
    { throw GatewayChatError.requestTooLarge } catch {
      throw GatewayChatError.blockedSensitiveOrigin
    }

    do {
      let token = try await Self.withDeadline(deadline) { [credentials] in
        try await credentials.credential(for: GatewayCredentialKey(profile: profile))
      }
      guard !token.isEmpty, token.utf8.count <= GatewayLimits.maxRequestBytes,
        token.utf8.allSatisfy({ (33...126).contains($0) })
      else { throw GatewayChatError.unauthorized }
      var headers = [
        "Authorization": "Bearer \(token)",
        "Accept": stream ? "text/event-stream" : "application/json",
      ]
      if messages != nil { headers["Content-Type"] = "application/json" }
      let approved = try await gate.consume(
        lease, profile: profile, url: url, method: method, body: body, origins: origins)
      let request = GatewayHTTPRequest(
        method: method, url: url, headers: headers, body: approved,
        endpointMode: profile.endpointMode)
      let result = try await exchange(
        request, evidence: evidence, deadline: deadline, stream: stream, onDelta: onDelta)
      await gate.release(lease)
      return result
    } catch {
      await gate.release(lease)
      switch error {
      case let known as GatewayChatError: throw known
      case is CancellationError, GatewayTransportError.cancelled: throw GatewayChatError.cancelled
      case GatewayTransportError.timedOut: throw GatewayChatError.timedOut
      case GatewayTransportError.endpointNotBound: throw GatewayChatError.endpointNotVerified
      case is GatewayCredentialError: throw GatewayChatError.unauthorized
      case SSEDecoderError.missingDone: throw GatewayChatError.streamMissingDone
      case SSEDecoderError.responseTooLarge, SSEDecoderError.frameTooLarge,
        SSEDecoderError.tooManyEvents:
        throw GatewayChatError.responseTooLarge
      case is SSEDecoderError: throw GatewayChatError.protocolFailure
      default: throw GatewayChatError.serverFailure
      }
    }
  }

  private func exchange(
    _ request: GatewayHTTPRequest, evidence: GatewayEndpointEvidence,
    deadline: ContinuousClock.Instant,
    stream: Bool, onDelta: (@Sendable (String) async -> Void)?
  ) async throws -> Reply {
    var attempt = 0
    while true {
      guard transport.accepts(evidence) else { throw GatewayChatError.endpointNotVerified }
      let response = try await Self.withDeadline(deadline) { [transport] in
        try await transport.send(request)
      }
      let status = response.statusCode
      guard (200...299).contains(status) else {
        await response.body.cancel()
        if request.method == "GET", [500, 502, 503, 504].contains(status),
          attempt < GatewayLimits.maxRetryCount
        {
          attempt += 1
          continue
        }
        switch status {
        case 300...399: throw GatewayChatError.redirectRejected
        case 401, 403: throw GatewayChatError.unauthorized
        case 429: throw GatewayChatError.rateLimited
        case 500...599: throw GatewayChatError.serverFailure
        default: throw GatewayChatError.unsupportedStatus(status)
        }
      }
      do {
        let reply = try await Self.read(
          response.body, deadline: deadline, stream: stream, onDelta: onDelta,
          companionCloud: request.endpointMode == .companionCloud)
        await response.body.cancel()
        return reply
      } catch {
        await response.body.cancel()
        throw error
      }
    }
  }

  private static func read(
    _ reader: any GatewayResponseBody, deadline: ContinuousClock.Instant,
    stream: Bool, onDelta: (@Sendable (String) async -> Void)?, companionCloud: Bool = false
  ) async throws -> Reply {
    struct Chunk: Decodable {
      struct Usage: Decodable {}
      let choices: [OpenAIChoice]
      let usage: Usage?
    }
    var result = Reply()
    var decoder = SSEDecoder()
    var sanitizer = GatewayOutputFilter()
    var textBytes = 0
    while true {
      let chunk = try await withDeadline(deadline) { try await reader.nextChunk() }
      if !stream {
        guard let chunk else { break }
        guard chunk.count <= GatewayLimits.maxResponseBytes - result.data.count else {
          throw GatewayChatError.responseTooLarge
        }
        result.data.append(chunk)
        continue
      }
      let events: [ServerSentEvent]
      if let chunk { events = try decoder.append(chunk) } else { events = try decoder.finish() }
      for event in events where event.data != "[DONE]" {
        try Task.checkCancellation()
        let payload = try decode(Chunk.self, from: Data(event.data.utf8))
        if payload.choices.isEmpty, payload.usage != nil { continue }
        if companionCloud, let choice = payload.choices.first, choice.delta == nil,
          choice.finishReason == "stop"
        {
          continue
        }
        guard let delta = payload.choices.first?.delta else {
          throw GatewayChatError.protocolFailure
        }
        if let text = delta.content {
          let value = sanitizer.append(text)
          if companionCloud {
            guard value.utf8.count <= 8_192 - textBytes else {
              throw GatewayChatError.responseTooLarge
            }
            textBytes += value.utf8.count
          }
          result.deltas.append(value)
          if let onDelta { try await withDeadline(deadline) { await onDelta(value) } }
        }
      }
      // [DONE] ends SSE events. The HTTP reader must still verify the final chunk and length.
      if chunk == nil {
        guard decoder.hasDone else { throw SSEDecoderError.missingDone }
        break
      }
    }
    try Task.checkCancellation()
    guard ContinuousClock.now < deadline else { throw GatewayChatError.timedOut }
    return result
  }

  private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    do { return try JSONDecoder().decode(type, from: data) } catch let error as GatewayChatError {
      throw error
    } catch { throw GatewayChatError.invalidResponse }
  }

  /// Each pull gets an idle deadline, capped by the same absolute deadline across retries.
  private static func withDeadline<T: Sendable>(
    _ deadline: ContinuousClock.Instant, operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    try Task.checkCancellation()
    let now = ContinuousClock.now
    guard now < deadline else { throw GatewayChatError.timedOut }
    let end = min(deadline, now.advanced(by: .seconds(GatewayLimits.idleTimeout)))
    return try await withThrowingTaskGroup(of: T.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await Task.sleep(until: end, clock: .continuous)
        throw GatewayChatError.timedOut
      }
      defer { group.cancelAll() }
      guard let result = try await group.next() else { throw GatewayChatError.cancelled }
      try Task.checkCancellation()
      guard ContinuousClock.now < end else { throw GatewayChatError.timedOut }
      return result
    }
  }
}
