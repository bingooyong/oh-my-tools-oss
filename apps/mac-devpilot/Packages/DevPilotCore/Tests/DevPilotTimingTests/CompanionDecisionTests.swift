import Foundation
import Testing
import os

@testable import DevPilotCore

/// MVP-01..03 integration coverage. All endpoint evidence, credentials, HTTP bytes,
/// and responses are synthetic; no production resolver or socket sender is created.
@Suite(.serialized)
struct CompanionDecisionTests {
  private static let literal = "Hello companion"
  private static let secret = "-----BEGIN PRIVATE KEY-----\nSYNTHETIC\n-----END PRIVATE KEY-----"

  private actor Barrier {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var arrivals = 0

    func hold() async {
      arrivals += 1
      guard !released else { return }
      await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
      released = true
      let pending = waiters
      waiters = []
      for waiter in pending { waiter.resume() }
    }

    func waitForArrivals(_ count: Int) async throws {
      let deadline = ContinuousClock.now.advanced(by: .seconds(2))
      while arrivals < count, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(2))
      }
      try #require(arrivals >= count, "Synthetic exchange did not reach its barrier")
    }
  }

  private actor Sender: GatewayPeerBoundSending {
    let response: GatewayHTTPResponse
    let barrier: Barrier?
    private let replayBody: Data?
    private let wire = OSAllocatedUnfairLock(initialState: [Data]())
    private(set) var calls = 0

    init(_ response: GatewayHTTPResponse, barrier: Barrier? = nil) {
      self.response = response
      self.barrier = barrier
      replayBody = nil
    }

    init(statusCode: Int, body: Data, barrier: Barrier? = nil) {
      response = GatewayHTTPResponse(statusCode: statusCode)
      self.barrier = barrier
      replayBody = body
    }

    var sent: [Data] { wire.withLock { $0 } }

    func send(_ request: GatewayHTTPRequest, expected: GatewayEndpointEvidence) async throws
      -> GatewayHTTPResponse
    {
      calls += 1
      let bytes = try GatewayTLSTarget(request: request, evidence: expected).wireBytes
      if let barrier { await barrier.hold() }
      try request.enqueueIfAuthorized { wire.withLock { $0.append(bytes) } }
      if let replayBody {
        return GatewayHTTPResponse(
          statusCode: response.statusCode, headers: response.headers, body: replayBody)
      }
      return response
    }
  }

  private actor Bytes: GatewayResponseBody {
    private var chunks: [Data]
    private let barrier: Barrier?
    private(set) var cancelled = false
    init(_ bytes: Data, barrier: Barrier? = nil) {
      chunks = [bytes]
      self.barrier = barrier
    }
    func nextChunk() async -> Data? {
      if let barrier { await barrier.hold() }
      return chunks.isEmpty ? nil : chunks.removeFirst()
    }
    func cancel() {
      cancelled = true
      chunks = []
    }
  }

  private static func cleanSession() throws -> CompanionSession {
    let session = try CompanionSession()
    try session.startCleanSession()
    return session
  }

  private static func evidence(_ profile: GatewayProfile) throws -> GatewayEndpointEvidence {
    let base = try #require(URL(string: profile.baseURL))
    let address = profile.trustClass == .onDevice ? "127.0.0.1" : "203.0.113.8"
    return GatewayEndpointEvidence(
      baseURL: base, resolvedAddresses: [address], connectedAddress: address,
      tlsServerName: base.host, endpointRevision: profile.endpointRevision,
      addressBindingVerified: true)
  }

  private static func engine(
    _ session: CompanionSession, sender: Sender, pool: JevEgressGatePool = JevEgressGatePool(),
    region: JevRegion = .globalDefault, resolverBarrier: Barrier? = nil,
    credentials: (any GatewayCredentialStoring)? = nil
  ) throws -> DefaultCompanionDecisionEngine {
    let profile = try region.profile(id: UUID())
    let store =
      credentials
      ?? InMemoryGatewayCredentialStore(values: [
        GatewayCredentialKey(profile: profile): "synthetic-companion-token"
      ])
    return try DefaultCompanionDecisionEngine(
      session: session, profile: profile, credentials: store,
      sender: sender,
      resolver: { profile in
        if let resolverBarrier { await resolverBarrier.hold() }
        return try evidence(profile)
      }, pool: pool)
  }

  private static func answerObject(_ question: SystemOneQuestion, selected: String? = nil)
    -> [String: Any]
  {
    switch question {
    case .choice(_, let options):
      let choice = selected ?? options.keys.sorted()[0]
      return [
        "type": "choice", "choice": choice, "confidence": 0.95,
        "probabilities": options.mapValues { _ in 0.0 }.merging([choice: 1.0]) { _, new in new },
      ]
    case .score(_, let levels):
      return [
        "type": "score", "score": 2.0, "confidence": 0.95,
        "legend": Dictionary(
          uniqueKeysWithValues: levels.enumerated().map { (String($0.offset), $0.element) }),
        "probabilities": Dictionary(
          uniqueKeysWithValues: levels.indices.map { (String($0), $0 == 2 ? 1.0 : 0.0) }),
      ]
    case .noul: return ["type": "noul", "noul": 0.2]
    }
  }

  private static func responseData(_ request: SystemOneRequest) throws -> Data {
    var answers: [String: Any] = [:]
    for (name, question) in request.questions {
      let selected =
        name == "primary_intent"
        ? "companion_chat"
        : name == "suggested_max_tier" ? "l2_cloud_allowed" : nil
      answers[name] = answerObject(question, selected: selected)
    }
    return try JSONSerialization.data(withJSONObject: [
      "model": request.model, "answers": answers,
      "usage": ["input_tokens": 120, "output_tokens": 20],
    ])
  }

  private static func http(
    _ profile: GatewayProfile, path: String, body: Data = Data("{}".utf8),
    accept: String? = "application/json", mode: EgressEndpointMode? = nil
  ) throws -> GatewayHTTPRequest {
    var headers = [
      "Authorization": "Bearer synthetic-companion-token", "Content-Type": "application/json",
    ]
    if let accept { headers["Accept"] = accept }
    return GatewayHTTPRequest(
      method: "POST", url: try #require(URL(string: profile.baseURL + path)),
      headers: headers, body: body, endpointMode: mode ?? profile.endpointMode)
  }

  @Test func riskFloorsAndUnattendedExecutionRemainMonotonic() {
    let classifications: [(CompanionOperation, CompanionRisk)] = [
      (.read, .r0ReadOnly), (.reminder, .r0ReadOnly), (.reversibleLocalChange, .r1Reversible),
      (.externalWrite, .r2Irreversible), (.delete, .r2Irreversible), (.script, .r2Irreversible),
      (.unknown, .r2Irreversible), (.payment, .r3RedLine), (.authentication, .r3RedLine),
      (.changeSecurity, .r3RedLine), (.untrustedInstruction, .r3RedLine),
    ]
    for (operation, floor) in classifications {
      #expect(CompanionRiskClassifier.classifyRule(operation) == floor)
      #expect(
        CompanionDecisionPolicy.risk(
          floor,
          answers: [
            "jev_risk_hint": .choice("r0_read", 1, ["r0_read": 1])
          ]) == floor)
      #expect(
        CompanionRiskClassifier.disposition(
          operation, hint: .r0ReadOnly,
          unattended: false, approvedTemplate: true, stopped: true) == .reject)
    }
    #expect(
      CompanionRiskClassifier.disposition(
        .reminder, hint: nil,
        unattended: true, approvedTemplate: true) == .run)
    #expect(
      CompanionRiskClassifier.disposition(
        .read, hint: nil,
        unattended: true, approvedTemplate: false) == .reject)
    #expect(
      CompanionRiskClassifier.disposition(
        .reversibleLocalChange, hint: nil,
        unattended: true, approvedTemplate: true) == .requireClick)
    #expect(
      CompanionRiskClassifier.disposition(
        .externalWrite, hint: .r0ReadOnly,
        unattended: false, approvedTemplate: true) == .requireClick)
    #expect(
      CompanionRiskClassifier.disposition(
        .payment, hint: .r0ReadOnly,
        unattended: false, approvedTemplate: true) == .manualTakeover)
    #expect(
      CompanionDecisionPolicy.risk(
        .r0ReadOnly,
        answers: [
          "jev_risk_hint": .choice(
            "r0_read", 0.75, ["r0_read": 0.75, "r3_payment_auth_irreversible": 0.25])
        ]) == .r3RedLine)
    #expect(
      CompanionDecisionPolicy.risk(
        .r0ReadOnly,
        answers: ["prompt_injection_risk": .noul(0.45)]) == .r3RedLine)
  }

  @Test func sessionTaintSurvivesReopenAndOnlyExplicitNewSessionClearsIt() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "companion-decision-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let session = try CompanionSession(directory: directory)
    #expect(session.snapshot.tainted)
    try session.startCleanSession()
    let clean = session.snapshot
    try session.markTainted()
    let tainted = session.snapshot
    #expect(tainted.sessionID == clean.sessionID)
    #expect(tainted.revision > clean.revision)
    #expect(try CompanionSession(directory: directory).snapshot == tainted)
    try session.revoke()
    #expect(session.snapshot.revision == tainted.revision + 1)
    #expect(session.snapshot.tainted)
    #expect(throws: EgressGateError.staleApproval) { try session.authorize(clean) {} }
    try session.setStopped(true)
    #expect(throws: EgressGateError.staleApproval) { try session.startCleanSession() }
    try session.setStopped(false)
    #expect(session.snapshot.tainted)
    try session.startCleanSession()
    #expect(!session.snapshot.tainted)
    #expect(session.snapshot.sessionID != clean.sessionID)
    #expect(throws: EgressGateError.staleApproval) { try session.authorize(tainted) {} }
  }

  @Test func corruptAndFutureSessionSnapshotsFailClosedWithoutOverwritingInput() throws {
    for payload in [Data("{broken".utf8), Data("{\"schemaVersion\":999}".utf8)] {
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "companion-corrupt-" + UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: directory) }
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      let file = directory.appendingPathComponent("session.json")
      try payload.write(to: file)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      let session = try CompanionSession(directory: directory)
      #expect(session.snapshot.tainted)
      #expect(try Data(contentsOf: file) == payload)
      #expect(throws: EgressGateError.staleApproval) { try session.authorize(session.snapshot) {} }
      try session.startCleanSession()
      let files = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil)
      let backup = try #require(
        files.first { $0.lastPathComponent.hasPrefix("session-preserved-") })
      #expect(try Data(contentsOf: backup) == payload)
    }
  }

  @Test func negEgr01And02TaintedSecondTurnBlocksEveryCloudDestination() async throws {
    let session = try Self.cleanSession()
    let sender = Sender(GatewayHTTPResponse(statusCode: 500))
    let engine = try Self.engine(session, sender: sender)
    for origin: ActionOrigin in [.obsidianNote, .wechatExport, .companionMemoryL0] {
      try session.markTainted()
      let context = DecisionContext(snapshot: session.snapshot, origins: [.userLiteral])
      for bundle in DecisionBundleKind.allCases {
        let result = await engine.decide(
          request: SystemOneRequest(bundle: bundle, state: .object([:])),
          context: context)
        #expect(result.receipt.degradedReason == .taintedByL0)
        #expect(result.receipt.confidence == nil)
        #expect(!result.receipt.attempted)
      }
      for destination in EgressDestinationKind.allCases {
        let envelope = EgressEnvelope(
          session: session.snapshot, destination: destination,
          targetTrustClass: .publicCloud, origins: [origin], tiers: [.l2CloudAllowed],
          payloadUTF8Bytes: 32)
        #expect(envelope.effectiveTier == .l0LocalOnly)
        #expect(!envelope.allowsCloud)
      }
      try session.startCleanSession()
    }
    #expect(await sender.calls == 0)
    #expect(await sender.sent.isEmpty)
  }

  @Test func envelopesRequireExplicitPublicLiteralL2AndSupportedDestination() throws {
    let session = try Self.cleanSession()
    for tier in [DataPrivacyTier.l0LocalOnly, .l1RedactedSummary, .l2CloudAllowed] {
      for destination in EgressDestinationKind.allCases {
        let envelope = EgressEnvelope(
          session: session.snapshot, destination: destination,
          targetTrustClass: .publicCloud, origins: [.userLiteral], tiers: [tier],
          payloadUTF8Bytes: 1)
        #expect(
          envelope.allowsCloud
            == (tier == .l2CloudAllowed
              && (destination == .jevSystemOne || destination == .cloudLLM)))
      }
    }
    for size in [0, -1, GatewayLimits.maxRequestBytes + 1] {
      #expect(
        !EgressEnvelope(
          session: session.snapshot, destination: .jevSystemOne,
          targetTrustClass: .publicCloud, origins: [.userLiteral], tiers: [.l2CloudAllowed],
          payloadUTF8Bytes: size
        ).allowsCloud)
    }
    #expect(
      !EgressEnvelope(
        session: session.snapshot, destination: .jevSystemOne,
        targetTrustClass: .publicCloud, origins: [.userLiteral], tiers: [.l2CloudAllowed],
        sourceConnectorIDs: [.obsidian], payloadUTF8Bytes: 1
      ).allowsCloud)
  }

  @Test(arguments: JevRegion.allCases)
  func negEgr03BothRegionsPassAllThreeWhitelistLayersAndProduceWireBytes(region: JevRegion)
    async throws
  {
    let profile = try region.profile(id: UUID())
    let evidence = try Self.evidence(profile)
    let session = try Self.cleanSession()
    let body = try SystemOneRequest.routing(Self.literal).validatedBody()
    let request = try Self.http(profile, path: "/systemone", body: body)
    let gate = EgressGate()
    let lease = try await gate.acquire(
      profile: profile, url: request.url, method: "POST",
      body: body, origins: [.userLiteral])
    #expect(
      try await gate.consume(
        lease, profile: profile, url: request.url, method: "POST",
        body: body, origins: [.userLiteral]) == body)
    var authorized = request
    authorized.permission = CompanionSendPermission(session: session, snapshot: session.snapshot)
    let sender = Sender(GatewayHTTPResponse(statusCode: 200))
    _ = try await PeerBoundGatewayTransport(sender: sender, evidence: evidence).send(authorized)
    let bytes = try #require(await sender.sent.first)
    let wire = try #require(String(data: bytes, encoding: .utf8))
    #expect(wire.hasPrefix("POST /v1/systemone HTTP/1.1\r\n"))
    #expect(wire.contains("Host: " + (evidence.baseURL.host ?? "") + "\r\n"))
    for header in [
      "Authorization: Bearer synthetic-companion-token", "Accept: application/json",
      "Content-Type: application/json", "Connection: close", "Content-Length: \(body.count)",
    ] {
      #expect(wire.contains(header + "\r\n"))
    }
    #expect(request.headers.count == 3)
    #expect(bytes.suffix(body.count) == body)
    await gate.release(lease)
    await #expect(throws: EgressGateError.staleApproval) {
      _ = try await gate.consume(
        lease, profile: profile, url: request.url, method: "POST",
        body: body, origins: [.userLiteral])
    }
  }

  @Test func negEgr03RejectsCrossProfilePathsAcceptHeadersAndSecrets() async throws {
    let jev = try JevRegion.globalDefault.profile(id: UUID())
    let other = try GatewayProfile(
      name: "Synthetic cloud", baseURL: "https://llm.example.invalid/v1",
      modelID: "synthetic-model", credentialReference: "synthetic", trustClass: .publicCloud)
    for (profile, path) in [(jev, "/chat/completions"), (other, "/systemone")] {
      let request = try Self.http(profile, path: path)
      let evidence = try Self.evidence(profile)
      let sender = Sender(GatewayHTTPResponse(statusCode: 200))
      await #expect(throws: EgressGateError.endpointChanged) {
        _ = try await EgressGate().acquire(
          profile: profile, url: request.url, method: "POST",
          body: request.body, origins: [.userLiteral])
      }
      await #expect(throws: GatewayTransportError.endpointNotBound) {
        _ = try await PeerBoundGatewayTransport(sender: sender, evidence: evidence).send(request)
      }
      #expect(throws: GatewayTransportError.endpointNotBound) {
        _ = try GatewayTLSTarget(request: request, evidence: evidence)
      }
      #expect(await sender.calls == 0)
    }
    for accept: String? in [nil, "text/event-stream"] {
      let request = try Self.http(jev, path: "/systemone", accept: accept)
      #expect(throws: GatewayChatError.invalidRequest) {
        _ = try GatewayTLSTarget(request: request, evidence: Self.evidence(jev))
      }
    }
    let request = try Self.http(jev, path: "/systemone", body: Data(Self.secret.utf8))
    await #expect(throws: EgressGateError.sensitivePayload) {
      _ = try await EgressGate().acquire(
        profile: jev, url: request.url, method: "POST",
        body: request.body, origins: [.userLiteral])
    }
  }

  @Test func negEgr04StrictOriginsRequireVerifiedNonForwardingLocalModel() throws {
    for origin: ActionOrigin in [.obsidianNote, .emailMessage, .wechatExport, .companionMemoryL0] {
      for model in ["synthetic-model", "synthetic-model:cloud"] {
        let profile = try GatewayProfile(
          name: "Synthetic local", baseURL: "https://127.0.0.1:11434/v1",
          modelID: model, credentialReference: "synthetic", trustClass: .onDevice)
        for (verified, forwardingDisabled) in [
          (nil as String?, true), (model, false), (model, true),
        ] {
          let evidence = GatewayEndpointEvidence(
            baseURL: try #require(URL(string: profile.baseURL)),
            resolvedAddresses: ["127.0.0.1"], connectedAddress: "127.0.0.1",
            tlsServerName: "127.0.0.1",
            endpointRevision: 0, addressBindingVerified: true, verifiedLocalModelID: verified,
            forwardingDisabled: forwardingDisabled)
          if verified == model, forwardingDisabled, !model.contains(":cloud") {
            try GatewayConnectionPolicy.validate(
              profile: profile, evidence: evidence, origins: [origin])
          } else {
            #expect(throws: EgressGateError.strictDataRequiresOnDevice) {
              try GatewayConnectionPolicy.validate(
                profile: profile, evidence: evidence, origins: [origin])
            }
          }
        }
      }
    }
  }

  @Test func sevenBundleDTOsRoundTripTheirFixedAnswerSchemas() throws {
    #expect(DecisionBundleKind.allCases.count == 7)
    let names: [[String]] = [
      [
        "primary_intent", "needs_personal_data", "needs_web_search", "computer_use_layer_hint",
        "brain_tier", "is_multi_intent",
      ],
      [
        "voice_mode", "user_emotion", "needs_backchannel", "should_trigger_gesture",
        "avatar_gesture", "pacing_energy",
      ],
      [
        "contains_implicit_pii_or_secret", "contains_confidential_work_info", "suggested_max_tier",
        "web_search_query_safe",
      ],
      ["rel_mem_0", "rel_mem_1", "is_episodic_worthy", "is_semantic_candidate"],
      ["should_speak_now", "delivery_channel", "value_urgency"],
      ["execution_layer", "jev_risk_hint", "should_require_vm_sandbox", "prompt_injection_risk"],
      [
        "has_ai_slop_tone", "has_unsolicited_lecturing", "has_emotional_manipulation",
        "has_prompt_injection_or_policy_leak", "persona_alignment",
      ],
    ]
    for bundle in DecisionBundleKind.allCases {
      let request = SystemOneRequest(bundle: bundle, state: .object([:]))
      let index = try #require(DecisionBundleKind.allCases.firstIndex(of: bundle))
      #expect(Set(request.questions.keys) == Set(names[index]))
      let object = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
      #expect(Set(object.keys) == ["model", "state", "questions"])
      #expect(object["model"] as? String == "jev-1.14.0")
      let decoded = try SystemOneResponse.decode(Self.responseData(request), for: request)
      #expect(Set(decoded.answers.keys) == Set(request.questions.keys))
      #expect(decoded.inputTokens == 120)
      for (name, question) in request.questions {
        if case .noul = question {
          #expect(decoded.answers[name] == .noul(0.2))
          #expect(decoded.answers[name]?.confidence == nil)
        }
      }
    }
  }

  @Test func noulRejectsConfidenceExtraFieldsWrongTypesAndOutOfRangeValues() throws {
    let question = SystemOneQuestion.noul("Synthetic yes/no", [:])
    #expect(
      try SystemOneAnswer.decode(Data("{\"type\":\"noul\",\"noul\":0.5}".utf8), question: question)
        == .noul(0.5))
    for raw in [
      "{\"type\":\"noul\",\"noul\":0.5,\"confidence\":0.9}",
      "{\"type\":\"noul\",\"noul\":0.5,\"extra\":true}",
      "{\"type\":\"noul\",\"noul\":1.1}", "{\"type\":\"noul\",\"noul\":-0.1}",
      "{\"type\":\"noul\",\"noul\":\"0.5\"}", "{\"type\":\"noul\",\"noul\":true}",
      "{\"type\":\"noul\"}", "{\"type\":\"score\",\"noul\":0.5}",
    ] {
      #expect(throws: (any Error).self) {
        _ = try SystemOneAnswer.decode(Data(raw.utf8), question: question)
      }
    }
  }

  @Test func responseRejectsWrongModelMissingAnswersDuplicateKeysAndInvalidUsage() throws {
    let request = SystemOneRequest.routing(Self.literal)
    let bytes = try Self.responseData(request)
    for field in ["model", "answers", "usage"] {
      var object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
      object[field] = field == "model" ? "unapproved-model" : [:] as [String: Any]
      let invalid = try JSONSerialization.data(withJSONObject: object)
      #expect(throws: (any Error).self) { _ = try SystemOneResponse.decode(invalid, for: request) }
    }
    let duplicate = Data("{\"model\":\"jev-1.14.0\",\"model\":\"jev-1.14.0\",\"answers\":{}}".utf8)
    #expect(throws: (any Error).self) { _ = try SystemOneResponse.decode(duplicate, for: request) }
  }

  @Test func negEgr05PrivacyMayOnlyEscalateAndCannotAuthorizeExecution() {
    let permissive: [String: SystemOneAnswer] = [
      "suggested_max_tier": .choice("l2_cloud_allowed", 1, [:])
    ]
    #expect(CompanionDecisionPolicy.privacy(.l0LocalOnly, answers: permissive) == .l0LocalOnly)
    #expect(
      CompanionDecisionPolicy.privacy(.l1RedactedSummary, answers: permissive) == .l1RedactedSummary
    )
    for name in ["contains_implicit_pii_or_secret", "contains_confidential_work_info"] {
      #expect(
        CompanionDecisionPolicy.privacy(.l2CloudAllowed, answers: [name: .noul(0.40)])
          == .l0LocalOnly)
    }
    #expect(
      !CompanionDecisionPolicy.allowPromotionProposal(
        source: "email", trusted: true,
        probability: 1, sensitive: false))
    #expect(
      !CompanionDecisionPolicy.allowPromotionProposal(
        source: "dialogue", trusted: true,
        probability: 1, sensitive: true))
    #expect(!CompanionDecisionPolicy.allowsDraft([:]))
    #expect(
      !CompanionDecisionPolicy.allowsDraft(["has_prompt_injection_or_policy_leak": .noul(0.5)]))
  }

  @Test(arguments: JevRegion.allCases)
  func cloudSuccessRecordsPhysicalAttemptAndUsage(region: JevRegion) async throws {
    let request = SystemOneRequest.routing(Self.literal)
    let sender = Sender(GatewayHTTPResponse(statusCode: 200, body: try Self.responseData(request)))
    let session = try Self.cleanSession()
    let engine = try Self.engine(session, sender: sender, region: region)
    let result = await engine.decide(
      request: request,
      context: DecisionContext(snapshot: session.snapshot, origins: [.userLiteral]))
    #expect(result.receipt.engineUsed == .jevCloud)
    #expect(result.receipt.degradedReason == .none)
    #expect(result.receipt.attempted)
    #expect(result.receipt.region == region)
    #expect(result.receipt.inputTokens == 120)
    #expect(result.receipt.confidence == 0.95)
    #expect((result.receipt.estimatedUSD ?? 0) > 0)
    #expect(await sender.calls == 1)
    #expect(await sender.sent.count == 1)
  }

  @Test func localOnlyOriginsSecretsOversizeMissingCredentialsAndDeferredBundlesSendZeroBytes()
    async throws
  {
    let session = try Self.cleanSession()
    let sender = Sender(GatewayHTTPResponse(statusCode: 200))
    let engine = try Self.engine(session, sender: sender)
    for origins: Set<ActionOrigin> in [
      [], [.fileSearch], [.clipboardFiltered], [.obsidianNote],
      [.emailMessage], [.wechatExport], [.wecomManualSnippet], [.companionMemoryL0],
      [.userLiteral, .webSearchResult],
    ] {
      let result = await engine.decide(
        request: .routing(Self.literal),
        context: DecisionContext(snapshot: session.snapshot, origins: origins))
      #expect(result.receipt.degradedReason == .nonUserLiteralOrigin)
      #expect(!result.receipt.attempted)
    }
    let disabled = await engine.decide(
      request: .routing(Self.literal),
      context: DecisionContext(
        snapshot: session.snapshot, origins: [.userLiteral], localOnlyMode: true))
    #expect(disabled.receipt.degradedReason == .cloudDisabledByUser)
    for (text, reason) in [
      (Self.secret, DecisionDegradedReason.secretDetected),
      (String(repeating: "a", count: GatewayLimits.maxRequestBytes + 1), .payloadTooLarge),
    ] {
      let result = await engine.decide(
        request: .routing(text),
        context: DecisionContext(snapshot: session.snapshot, origins: [.userLiteral]))
      #expect(result.receipt.degradedReason == reason)
      #expect(!result.receipt.attempted)
    }
    for bundle in DecisionBundleKind.allCases
    where bundle != .intentAndBrainRouting && bundle != .privacyAndEgressAssist {
      let result = await engine.decide(
        request: SystemOneRequest(bundle: bundle, state: .object([:])),
        context: DecisionContext(snapshot: session.snapshot, origins: [.userLiteral]))
      #expect(result.receipt.engineUsed == .localRule)
      #expect(!result.receipt.attempted)
    }
    let missing = try Self.engine(
      session, sender: sender, credentials: InMemoryGatewayCredentialStore())
    let result = await missing.decide(
      request: .routing(Self.literal),
      context: DecisionContext(snapshot: session.snapshot, origins: [.userLiteral]))
    #expect(result.receipt.degradedReason == .missingCredential)
    #expect(!result.receipt.attempted)
    #expect(await sender.calls == 0)
    #expect(await sender.sent.isEmpty)
  }

  @Test func threeSentServerFailuresHaveZeroRetriesAndFourthRequestHasZeroBytes() async throws {
    let session = try Self.cleanSession()
    let sender = Sender(GatewayHTTPResponse(statusCode: 503))
    let engine = try Self.engine(session, sender: sender)
    let context = DecisionContext(snapshot: session.snapshot, origins: [.userLiteral])
    for count in 1...3 {
      let result = await engine.decide(request: .routing(Self.literal), context: context)
      #expect(result.receipt.degradedReason == .http5xxServerError)
      #expect(result.receipt.engineUsed == .localRule)
      #expect(result.receipt.attempted)
      #expect(result.receipt.estimatedUSD == nil)
      #expect(await sender.calls == count)
    }
    let fourth = await engine.decide(request: .routing(Self.literal), context: context)
    #expect(fourth.receipt.degradedReason == .circuitBreakerOpen)
    #expect(!fourth.receipt.attempted)
    #expect(await sender.sent.count == 3)
  }

  @Test func http429RetainsOnlyValidatedRetryAfterAndImmediatelyOpensCircuit() async throws {
    for value in ["15", "-1", "86401", "not-a-delay"] {
      let source = Bytes(
        Data(
          ("HTTP/1.1 429 Too Many Requests\r\nRetry-After: " + value
            + "\r\nContent-Length: 21\r\nLocation: https://evil.invalid\r\n\r\nSYNTHETIC PRIVATE BODY")
            .utf8))
      let response = try await GatewayHTTPReader(source: source).response()
      #expect(response.headers == (value == "15" ? ["retry-after": "15"] : [:]))
      #expect(try await response.body.nextChunk() == nil)
      #expect(await source.cancelled)
    }
    let session = try Self.cleanSession()
    let sender = Sender(GatewayHTTPResponse(statusCode: 429, headers: ["retry-after": "15"]))
    let engine = try Self.engine(session, sender: sender)
    let context = DecisionContext(snapshot: session.snapshot, origins: [.userLiteral])
    let first = await engine.decide(request: .routing(Self.literal), context: context)
    let second = await engine.decide(request: .routing(Self.literal), context: context)
    #expect(first.receipt.degradedReason == .http429RateLimited)
    #expect(first.receipt.attempted)
    #expect(second.receipt.degradedReason == .circuitBreakerOpen)
    #expect(!second.receipt.attempted)
    #expect(await sender.sent.count == 1)
  }

  @Test func timeoutReturnsBeforeUncooperativeResolverAndPreventsLateSend() async throws {
    let barrier = Barrier()
    let pool = JevEgressGatePool()
    let session = try Self.cleanSession()
    let sender = Sender(GatewayHTTPResponse(statusCode: 200))
    let engine = try Self.engine(session, sender: sender, pool: pool, resolverBarrier: barrier)
    let start = ContinuousClock.now
    let pending = Task {
      await engine.decide(
        request: .routing(Self.literal),
        context: DecisionContext(
          snapshot: session.snapshot, origins: [.userLiteral], timeoutMs: 100))
    }
    try await barrier.waitForArrivals(1)
    let result = await pending.value
    #expect(result.receipt.degradedReason == .timeout)
    #expect(!result.receipt.attempted)
    #expect(start.duration(to: .now) < .seconds(1))
    #expect(await pool.availableCount == 3)
    await barrier.open()
    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
    while await pool.availableCount != 4, ContinuousClock.now < deadline { await Task.yield() }
    #expect(await pool.availableCount == 4)
    #expect(await sender.calls == 0)
    #expect(await sender.sent.isEmpty)
  }

  @Test func sentTimeoutReturnsLocalRuleWithoutRetryAndRetainsSlotUntilReaderUnwinds() async throws
  {
    let barrier = Barrier()
    let pool = JevEgressGatePool()
    let session = try Self.cleanSession()
    let request = SystemOneRequest.routing(Self.literal)
    let source = Bytes(try Self.responseData(request), barrier: barrier)
    let sender = Sender(GatewayHTTPResponse(statusCode: 200, reader: source))
    let engine = try Self.engine(session, sender: sender, pool: pool)
    let start = ContinuousClock.now
    let pending = Task {
      await engine.decide(
        request: request,
        context: DecisionContext(
          snapshot: session.snapshot, origins: [.userLiteral], timeoutMs: 450))
    }
    do { try await barrier.waitForArrivals(1) } catch {
      await barrier.open()
      _ = await pending.value
      throw error
    }
    let result = await pending.value
    #expect(result.receipt.degradedReason == .timeout)
    #expect(start.duration(to: .now) < .seconds(1))
    #expect(result.receipt.engineUsed == .localRule)
    #expect(result.receipt.attempted)
    #expect(result.receipt.estimatedUSD == nil)
    #expect(await sender.calls == 1)
    #expect(await sender.sent.count == 1)
    #expect(await pool.availableCount == 3)
    await barrier.open()
    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
    while await pool.availableCount != 4, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(2))
    }
    #expect(await pool.availableCount == 4)
    #expect(await source.cancelled)
    #expect(await sender.sent.count == 1)
  }

  @Test func privacyDecisionTaintsSessionBeforeAnyFollowingRoutingRequest() async throws {
    let session = try Self.cleanSession()
    let request = SystemOneRequest.privacy(Self.literal)
    var object = try #require(
      JSONSerialization.jsonObject(with: Self.responseData(request)) as? [String: Any])
    var answers = try #require(object["answers"] as? [String: Any])
    answers["contains_implicit_pii_or_secret"] = ["type": "noul", "noul": 0.4]
    object["answers"] = answers
    let sender = Sender(
      GatewayHTTPResponse(
        statusCode: 200,
        body: try JSONSerialization.data(withJSONObject: object)))
    let engine = try Self.engine(session, sender: sender)
    let old = session.snapshot
    let first = await engine.decide(
      request: request, context: DecisionContext(snapshot: old, origins: [.userLiteral]))
    #expect(first.receipt.engineUsed == .jevCloud)
    #expect(session.snapshot.tainted)
    #expect(first.receipt.taintedByL0)
    for snapshot in [old, session.snapshot] {
      let next = await engine.decide(
        request: .routing(Self.literal),
        context: DecisionContext(snapshot: snapshot, origins: [.userLiteral]))
      #expect(next.receipt.engineUsed == .localRule)
      #expect(!next.receipt.attempted)
    }
    #expect(await sender.sent.count == 1)
  }

  @Test func malformedAndLowConfidenceSentResponsesFallBackWithoutRetry() async throws {
    let request = SystemOneRequest.routing(Self.literal)
    var object = try #require(
      JSONSerialization.jsonObject(with: Self.responseData(request)) as? [String: Any])
    var answers = try #require(object["answers"] as? [String: Any])
    var intent = try #require(answers["primary_intent"] as? [String: Any])
    intent["confidence"] = 0.31
    answers["primary_intent"] = intent
    object["answers"] = answers
    let lowConfidence = try JSONSerialization.data(withJSONObject: object)
    for (bytes, reason) in [
      (Data("not-json".utf8), DecisionDegradedReason.malformedResponse),
      (lowConfidence, .lowConfidence),
    ] {
      let session = try Self.cleanSession()
      let sender = Sender(GatewayHTTPResponse(statusCode: 200, body: bytes))
      let engine = try Self.engine(session, sender: sender)
      let result = await engine.decide(
        request: request,
        context: DecisionContext(snapshot: session.snapshot, origins: [.userLiteral]))
      #expect(result.receipt.degradedReason == reason)
      #expect(result.receipt.engineUsed == .localRule)
      #expect(result.receipt.attempted)
      #expect(await sender.sent.count == 1)
    }
  }

  @Test func stopTaintRevokeNewSessionAndCancellationBlockLateFirstByte() async throws {
    for action in 0..<5 {
      let barrier = Barrier()
      let session = try Self.cleanSession()
      let sender = Sender(GatewayHTTPResponse(statusCode: 200), barrier: barrier)
      let engine = try Self.engine(session, sender: sender)
      let snapshot = session.snapshot
      let pending = Task {
        await engine.decide(
          request: .routing(Self.literal),
          context: DecisionContext(snapshot: snapshot, origins: [.userLiteral]))
      }
      do { try await barrier.waitForArrivals(1) } catch {
        await barrier.open()
        _ = await pending.value
        throw error
      }
      switch action {
      case 0: try session.setStopped(true)
      case 1: try session.markTainted()
      case 2: try session.revoke()
      case 3: try session.startCleanSession()
      default: pending.cancel()
      }
      await barrier.open()
      let result = await pending.value
      #expect(result.receipt.engineUsed == .localRule)
      #expect(result.receipt.degradedReason == .egressPolicyRejected)
      #expect(!result.receipt.attempted)
      #expect(await sender.calls == 1)
      #expect(
        await sender.sent.isEmpty,
        "Transition \(action): a revoked/cancelled request must enqueue zero bytes")
    }
  }

  @Test func fourJevFlightsAndFifthOverflowRemainIndependentOfActiveCloudStream() async throws {
    let session = try Self.cleanSession()
    let pool = JevEgressGatePool()
    let barrier = Barrier()
    let request = SystemOneRequest.routing(Self.literal)
    let sender = Sender(statusCode: 200, body: try Self.responseData(request), barrier: barrier)
    let engine = try Self.engine(session, sender: sender, pool: pool)
    let cloud = try GatewayProfile(
      name: "Synthetic stream", baseURL: "https://llm.example.invalid/v1",
      modelID: "synthetic-model", credentialReference: "synthetic", trustClass: .publicCloud,
      streamMode: .enabled)
    let cloudRequest = try Self.http(cloud, path: "/chat/completions", accept: "text/event-stream")
    let cloudGate = EgressGate()
    let lease = try await cloudGate.acquire(
      profile: cloud, url: cloudRequest.url, method: "POST",
      body: cloudRequest.body, origins: [.userLiteral])
    _ = try await cloudGate.consume(
      lease, profile: cloud, url: cloudRequest.url, method: "POST",
      body: cloudRequest.body, origins: [.userLiteral])
    let streamSender = Sender(
      GatewayHTTPResponse(
        statusCode: 200,
        chunks: [Data("data: {\"delta\":\"synthetic\"}\n\n".utf8), Data("data: [DONE]\n\n".utf8)]))
    let stream = try await PeerBoundGatewayTransport(
      sender: streamSender, evidence: Self.evidence(cloud)
    ).send(cloudRequest)
    #expect(try await stream.body.nextChunk() != nil)
    let context = DecisionContext(
      snapshot: session.snapshot, origins: [.userLiteral], timeoutMs: 600)
    let pending = (0..<4).map { _ in
      Task { await engine.decide(request: request, context: context) }
    }
    do { try await barrier.waitForArrivals(4) } catch {
      await barrier.open()
      for task in pending { _ = await task.value }
      throw error
    }
    #expect(await pool.availableCount == 0)
    let overflow = await engine.decide(request: request, context: context)
    #expect(overflow.receipt.degradedReason == .busy)
    #expect(!overflow.receipt.attempted)
    #expect(await sender.calls == 4)
    #expect(await cloudGate.isBusy())
    await barrier.open()
    for task in pending { #expect(await task.value.receipt.engineUsed == .jevCloud) }
    #expect(await sender.sent.count == 4)
    #expect(await pool.availableCount == 4)
    #expect(await streamSender.sent.count == 1)
    #expect(try await stream.body.nextChunk() != nil)
    await stream.body.cancel()
    await cloudGate.release(lease)
    #expect(!(await cloudGate.isBusy()))
  }
}
