import Darwin
import Foundation
import os

public actor JevEgressGatePool {
  public static let shared = JevEgressGatePool()
  private var available = (0..<4).map { _ in EgressGate() }

  /// The slot never escapes the operation. Reserve it before the first suspension and
  /// return it only after the response reader and the exact lease have both closed.
  func withSlot<T: Sendable>(
    profile: GatewayProfile, body: Data, origins: Set<ActionOrigin>,
    perform: @Sendable (URL, Data) async throws -> T
  ) async throws -> T {
    guard profile.endpointMode == .jevSystemOne,
      let url = URL(string: profile.baseURL + "/systemone")
    else { throw EgressGateError.endpointChanged }
    guard let gate = available.popLast() else { throw EgressGateError.busy }
    defer { available.append(gate) }
    let lease = try await gate.acquire(
      profile: profile, url: url, method: "POST", body: body, origins: origins)
    do {
      let approved = try await gate.consume(
        lease, profile: profile, url: url, method: "POST",
        body: body, origins: origins)
      try Task.checkCancellation()
      let result = try await perform(url, approved)
      await gate.release(lease)
      return result
    } catch {
      await gate.release(lease)
      throw error
    }
  }

  var availableCount: Int { available.count }
}

public struct DecisionContext: Sendable {
  public let snapshot: CompanionSession.Snapshot
  public let origins: Set<ActionOrigin>
  public let localOnlyMode: Bool
  public let timeoutMs: Int
  public let allowsProbe: Bool

  public init(
    snapshot: CompanionSession.Snapshot, origins: Set<ActionOrigin>, localOnlyMode: Bool = false,
    timeoutMs: Int = 450, allowsProbe: Bool = true
  ) {
    self.snapshot = snapshot
    self.origins = origins
    self.localOnlyMode = localOnlyMode
    self.timeoutMs = min(600, max(100, timeoutMs))
    self.allowsProbe = allowsProbe
  }
}

public protocol CompanionDecisionEngine: Sendable {
  func decide(request: SystemOneRequest, context: DecisionContext) async -> DecisionExecutionResult
}

private struct Exchange: Sendable {
  var response: SystemOneResponse?
  var reason: DecisionDegradedReason
  var retryAfter: Int?
}

public actor DefaultCompanionDecisionEngine: CompanionDecisionEngine {
  typealias Resolve = @Sendable (GatewayProfile) async throws -> GatewayEndpointEvidence
  private let session: CompanionSession
  private let profile: GatewayProfile
  private let region: JevRegion
  private let credentials: any GatewayCredentialStoring
  private let sender: any GatewayPeerBoundSending
  private let resolver: Resolve
  private let pool: JevEgressGatePool
  private var failures = 0
  private var reopenAt: ContinuousClock.Instant?
  private var backoff = 30
  private var probing = false

  public init(
    session: CompanionSession, profile: GatewayProfile, credentials: any GatewayCredentialStoring
  ) throws {
    try self.init(
      session: session, profile: profile, credentials: credentials, sender: GatewayTLSSender(),
      resolver: Self.resolve, pool: .shared)
  }

  init(
    session: CompanionSession, profile: GatewayProfile, credentials: any GatewayCredentialStoring,
    sender: any GatewayPeerBoundSending, resolver: @escaping Resolve, pool: JevEgressGatePool
  ) throws {
    guard profile.endpointMode == .jevSystemOne, let region = JevRegion(rawValue: profile.baseURL)
    else { throw GatewayURLPolicyError.invalidURL }
    self.profile = profile
    self.session = session
    self.credentials = credentials
    self.region = region
    self.sender = sender
    self.resolver = resolver
    self.pool = pool
  }

  public func decide(request: SystemOneRequest, context: DecisionContext) async
    -> DecisionExecutionResult
  {
    let start = ContinuousClock.now
    let attempted = OSAllocatedUnfairLock(initialState: false)
    func finish(_ reason: DecisionDegradedReason, _ response: SystemOneResponse? = nil)
      -> DecisionExecutionResult
    {
      let elapsed = start.duration(to: .now).components
      let receipt = DecisionReceipt(
        confidence: reason == .none
          ? response?.answers[request.bundle.primaryQuestion]?.confidence : nil,
        requestID: UUID(), bundle: request.bundle,
        engineUsed: reason == .none ? .jevCloud : .localRule, modelID: profile.modelID,
        region: region,
        latencyMs: Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15,
        degradedReason: reason, attempted: attempted.withLock { $0 },
        inputTokens: response?.inputTokens,
        taintedByL0: session.snapshot.tainted, timestamp: Date(), priceVersion: "PRD-1.1")
      let fallback = LocalRuleAndLLMDecisionFallback.decide(request)
      return DecisionExecutionResult(
        response: reason == .none ? (response ?? fallback) : fallback, receipt: receipt)
    }
    guard !context.snapshot.tainted else { return finish(.taintedByL0) }
    guard context.origins == [.userLiteral] else { return finish(.nonUserLiteralOrigin) }
    guard !context.localOnlyMode else { return finish(.cloudDisabledByUser) }
    guard !context.snapshot.stopped, context.snapshot == session.snapshot, !Task.isCancelled
    else { return finish(.egressPolicyRejected) }
    let body: Data
    do { body = try request.validatedBody() } catch let reason as DecisionDegradedReason {
      return finish(reason)
    } catch { return finish(.egressPolicyRejected) }
    let envelope = EgressEnvelope(
      session: context.snapshot, destination: .jevSystemOne,
      targetTrustClass: profile.trustClass, origins: context.origins, tiers: [.l2CloudAllowed],
      payloadUTF8Bytes: body.count)
    guard envelope.allowsCloud else { return finish(.egressPolicyRejected) }
    let probe = reopenAt != nil
    if let reopenAt {
      guard start >= reopenAt, !probing, context.allowsProbe else {
        return finish(.circuitBreakerOpen)
      }
      probing = true
    }
    defer { if probe { probing = false } }

    let deadline = start.advanced(by: .milliseconds(context.timeoutMs))
    let result = await Self.race(deadline: deadline) {
      [profile, credentials, pool, sender, resolver, session] in
      do {
        let key = try await credentials.credential(for: GatewayCredentialKey(profile: profile))
        guard !key.isEmpty, key.utf8.count <= 16_384,
          key.utf8.allSatisfy({ (33...126).contains($0) })
        else { return Exchange(reason: .missingCredential) }
        return try await pool.withSlot(profile: profile, body: body, origins: context.origins) {
          url, approved in
          let evidence = try await resolver(profile)
          try GatewayConnectionPolicy.validate(
            profile: profile, evidence: evidence, origins: context.origins)
          let transport = PeerBoundGatewayTransport(sender: sender, evidence: evidence)
          var http = GatewayHTTPRequest(
            method: "POST", url: url,
            headers: [
              "Authorization": "Bearer " + key, "Content-Type": "application/json",
              "Accept": "application/json",
            ], body: approved, endpointMode: .jevSystemOne)
          http.permission = CompanionSendPermission(
            session: session, snapshot: context.snapshot, deadline: deadline,
            onEnqueue: { attempted.withLock { $0 = true } })
          guard transport.accepts(evidence), ContinuousClock.now < deadline else {
            return Exchange(reason: .timeout)
          }
          try session.authorize(context.snapshot) {}
          let response = try await transport.send(http)
          do {
            let result = try await Self.read(response, request: request)
            await response.body.cancel()
            return result
          } catch {
            await response.body.cancel()
            throw error
          }
        }
      } catch GatewayTransportError.timedOut {
        return Exchange(reason: .timeout)
      } catch EgressGateError.busy {
        return Exchange(reason: .busy)
      } catch is GatewayCredentialError {
        return Exchange(reason: .missingCredential)
      } catch is GatewayURLPolicyError {
        return Exchange(reason: .egressPolicyRejected)
      } catch is EgressGateError { return Exchange(reason: .egressPolicyRejected) } catch {
        return Exchange(reason: .offlineOrNetworkError)
      }
    }
    guard session.snapshot == context.snapshot, !Task.isCancelled else {
      return finish(.egressPolicyRejected)
    }
    // A late success from an earlier flight cannot close an already open circuit.
    if probe || reopenAt == nil {
      switch result.reason {
      case .none, .lowConfidence:
        failures = 0
        reopenAt = nil
        backoff = 30
      case .timeout, .offlineOrNetworkError, .http5xxServerError, .http429RateLimited,
        .malformedResponse:
        failures += 1
        if probe || failures >= 3 || result.reason == .http429RateLimited {
          reopenAt = .now.advanced(by: .seconds(max(1, result.retryAfter ?? backoff)))
          backoff = min(backoff * 2, 300)
        }
      default: break
      }
    }
    if let response = result.response, request.bundle == .privacyAndEgressAssist,
      CompanionDecisionPolicy.privacy(.l2CloudAllowed, answers: response.answers) == .l0LocalOnly
    {
      do { try session.markTainted() } catch { return finish(.egressPolicyRejected) }
    }
    return finish(result.reason, result.response)
  }

  private static func read(_ response: GatewayHTTPResponse, request: SystemOneRequest) async throws
    -> Exchange
  {
    switch response.statusCode {
    case 429:
      return Exchange(
        reason: .http429RateLimited, retryAfter: response.headers["retry-after"].flatMap(Int.init))
    case 500...599: return Exchange(reason: .http5xxServerError)
    case 200: break
    default: return Exchange(reason: .egressPolicyRejected)
    }
    var data = Data()
    while let chunk = try await response.body.nextChunk() {
      guard !chunk.isEmpty, chunk.count <= GatewayLimits.maxFrameBytes - data.count
      else { return Exchange(reason: .malformedResponse) }
      data.append(chunk)
    }
    guard let decoded = try? SystemOneResponse.decode(data, for: request) else {
      return Exchange(reason: .malformedResponse)
    }
    if case .choice(let value, let confidence, _) = decoded.answers["primary_intent"],
      confidence < 0.65 || value == "clarify_or_no_match"
    {
      return Exchange(response: decoded, reason: .lowConfidence)
    }
    return Exchange(response: decoded, reason: .none)
  }

  // getaddrinfo may outlive cancellation. The caller observes a hard deadline even
  // then. The leased worker keeps its slot until unwound and rechecks before sending.
  private static func race(
    deadline: ContinuousClock.Instant,
    operation: @escaping @Sendable () async -> Exchange
  ) async -> Exchange {
    let (stream, continuation) = AsyncStream<Exchange>.makeStream(
      bufferingPolicy: .bufferingOldest(1))
    let worker = Task { continuation.yield(await operation()) }
    let timer = Task {
      do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
      continuation.yield(Exchange(reason: .timeout))
    }
    return await withTaskCancellationHandler {
      defer {
        continuation.finish()
        worker.cancel()
        timer.cancel()
      }
      for await result in stream { return result }
      return Exchange(reason: .egressPolicyRejected)
    } onCancel: {
      worker.cancel()
      timer.cancel()
      continuation.finish()
    }
  }

  private static func resolve(_ profile: GatewayProfile) async throws -> GatewayEndpointEvidence {
    guard let url = URL(string: profile.baseURL), let host = url.host else {
      throw GatewayURLPolicyError.invalidURL
    }
    let addresses: [String] = await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var results: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &results) == 0, let head = results else {
          continuation.resume(returning: [])
          return
        }
        defer { freeaddrinfo(head) }
        var values: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let node = cursor {
          defer { cursor = node.pointee.ai_next }
          var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
          guard let addr = node.pointee.ai_addr,
            getnameinfo(
              addr, node.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0,
              NI_NUMERICHOST) == 0
          else { continue }
          values.append(
            String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
          )
        }
        continuation.resume(returning: values)
      }
    }
    guard let address = addresses.first else { throw GatewayTransportError.transport }
    return GatewayEndpointEvidence(
      baseURL: url, resolvedAddresses: addresses, connectedAddress: address,
      tlsServerName: host, endpointRevision: profile.endpointRevision, addressBindingVerified: true)
  }
}
