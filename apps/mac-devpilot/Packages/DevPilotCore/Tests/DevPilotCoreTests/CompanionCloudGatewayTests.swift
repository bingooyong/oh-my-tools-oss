import Foundation
import Testing

@testable import DevPilotCore

struct CompanionCloudGatewayTests {
  private actor Credentials: GatewayCredentialStoring {
    private(set) var reads = 0
    func credential(for key: GatewayCredentialKey) -> String {
      reads += 1
      return "synthetic-token"
    }
  }

  private actor Deltas {
    var values: [String] = []
    func append(_ value: String) { values.append(value) }
  }

  private actor Signal {
    private var signaled = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
      if signaled { return }
      await withCheckedContinuation { waiter = $0 }
    }
    func signal() {
      signaled = true
      waiter?.resume()
      waiter = nil
    }
  }

  private actor StreamingBody: GatewayResponseBody {
    let deltas: Deltas?
    var chunks: [Data]
    let suspendAfterChunks: Bool
    private(set) var cancelled = false
    private var pulls = 0

    init(_ chunks: [Data], deltas: Deltas? = nil, suspendAfterChunks: Bool = false) {
      self.chunks = chunks
      self.deltas = deltas
      self.suspendAfterChunks = suspendAfterChunks
    }

    func nextChunk() async throws -> Data? {
      try Task.checkCancellation()
      if pulls == 1, let deltas {
        guard await deltas.values == ["你"] else { throw GatewayTransportError.transport }
      }
      pulls += 1
      if !chunks.isEmpty { return chunks.removeFirst() }
      if suspendAfterChunks { try await Task.sleep(for: .seconds(10)) }
      return nil
    }

    func cancel() { cancelled = true }
  }

  private func profile(base: String = CompanionCloudContext.baseURL,
    mode: EgressEndpointMode = .companionCloud, trust: GatewayTrustClass = .publicCloud,
    stream: GatewayStreamMode = .enabled
  ) throws -> GatewayProfile {
    try GatewayProfile(name: "Synthetic companion", baseURL: base, modelID: "test-model",
      credentialReference: "synthetic-companion", trustClass: trust, streamMode: stream,
      endpointMode: mode)
  }

  private func evidence(_ profile: GatewayProfile, address: String = "203.0.113.8",
    proxy: Bool = false, bound: Bool = true, revision: UInt64 = 0,
    tls: String = "sub.fireai.cc.cd"
  ) -> GatewayEndpointEvidence {
    GatewayEndpointEvidence(baseURL: URL(string: profile.baseURL)!,
      resolvedAddresses: [address], connectedAddress: address, tlsServerName: tls,
      usedProxy: proxy, endpointRevision: revision, addressBindingVerified: bound)
  }

  private func response(_ text: String = "你好，一起聊聊吧。") throws -> GatewayHTTPResponse {
    let data = try JSONSerialization.data(withJSONObject: [
      "choices": [["message": ["content": text], "finish_reason": "stop"]]
    ])
    return GatewayHTTPResponse(statusCode: 200, body: data)
  }

  @Test(arguments: ["Explain the moon", "请简短介绍春天", "你是温柔的星璃", "喜欢安静的音乐",
    "I am a programmer", "Version three has two changes", "", "λ 和中文都可以"])
  func safeOrdinaryText(_ text: String) {
    #expect(OpenAICompatibleGateway.companionCloudSafe(text))
  }

  @Test(arguments: ["Call +1 (202) 555-0123", "电话 13800138000", "sample@example.invalid",
    "我叫张三", "我的名字是测试用户", "My name is Sample Person", "I am Sample Person",
    "身份证 110101199001011234", "My home address is Example Street", "/Users/synthetic/note.txt",
    "read ./private/note", "C:\\Users\\Synthetic\\note.txt", "https://example.invalid/private",
    "id=sample", "username: synthetic", "@privatehandle", "device_id: demo",
    "b5af92cd-9227-453d-9e03-b099aff10326", "abcdef0123456789abcdef0123456789",
    "Bearer synthetic-secret", "api_key=synthetic-secret", "密码是合成值", "192.168.1.2",
    "aa:bb:cc:dd:ee:ff", "２００２５５５０１２３", "a\u{200b}@example.invalid",
    "\u{1b}[31mhidden", "bad\0value"])
  func blocksPrivacyAndCredentials(_ text: String) {
    #expect(!OpenAICompatibleGateway.companionCloudSafe(text))
  }

  @Test func emptyContextSendsOnlyQuestionAndOneBufferedDelta() async throws {
    let profile = try profile(stream: .disabled)
    let transport = FakeGatewayTransport(responses: [.success(try response("\u{1b}[31m你好\u{202e}"))])
    let credentials = Credentials()
    let gate = EgressGate()
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: credentials, gate: gate)
    let deltas = Deltas()
    let reply = try await gateway.companionCloudReply(profile: profile, evidence: evidence(profile),
      question: "你好", persona: "", memories: [], history: [],
      onDelta: { await deltas.append($0) })
    #expect(reply == "你好")
    #expect(await deltas.values == ["你好"])
    let requests = await transport.requests
    let request = try #require(requests.first)
    #expect(requests.count == 1)
    #expect(request.method == "POST")
    #expect(request.endpointMode == .companionCloud)
    #expect(request.url.absoluteString == "https://sub.fireai.cc.cd/v1/chat/completions")
    #expect(request.headers["Accept"] == "application/json")
    let object = try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
    #expect(object["stream"] as? Bool == false)
    #expect(object["messages"] as? [[String: String]] == [["role": "user", "content": "你好"]])
    #expect(!String(decoding: request.body, as: UTF8.self).contains("origins"))
    #expect(await credentials.reads == 1)
    #expect(!(await gate.isBusy()))
  }

  @Test func contextIsBoundedAndHistoryRemainsAlternating() throws {
    let body = try CompanionCloudContext.pack(question: String(repeating: "问", count: 2_000),
      persona: "你是星璃", memories: ["偏好简短", "喜欢阅读", "喜欢散步", "不应发送"],
      history: ["旧问题", "旧回答", "第一问", "第一答", "第二问", "第二答", "第三问", "第三答"],
      model: "test-model")
    let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    let messages = try #require(object["messages"] as? [[String: String]])
    #expect(messages.count == 8)
    #expect(messages.map { $0["role"]! } == ["system", "user", "assistant", "user", "assistant", "user", "assistant", "user"])
    #expect(messages[1]["content"] == "第一问")
    let text = String(decoding: body, as: UTF8.self)
    #expect(text.contains("你是星璃"))
    #expect(text.contains("偏好简短"))
    #expect(!text.contains("不应发送"))
    #expect(!text.contains("旧问题"))
    #expect(messages.last!["content"]!.utf8.count <= 4_096)
    #expect(body.count <= GatewayLimits.maxRequestBytes)
    #expect(CompanionCloudContext.validBody(body, model: "test-model"))
  }

  @Test func enabledProfileStreamsBeforeCompletionAndAcceptsStandardOptionalFields() async throws {
    let profile = try profile()
    let deltas = Deltas()
    let firstFrames = [
      #"data: {"choices":[{"delta":{"role":null,"content":null}}]}"#,
      #"data: {"choices":[{"delta":{"content":"你\u001b["}}]}"#, "",
    ]
    let finalFrames = [
      #"data: {"choices":[{"delta":{"content":"31m好\u202e"}}]}"#,
      #"data: {"choices":[],"usage":{"completion_tokens":2}}"#,
      #"data: {"choices":[{"delta":null,"finish_reason":"stop"}]}"#,
      "data: [DONE]", "",
    ]
    let first = Data(firstFrames.joined(separator: "\n\n").utf8)
    let rest = Data(finalFrames.joined(separator: "\n\n").utf8)
    let body = StreamingBody([first, rest], deltas: deltas)
    let transport = FakeGatewayTransport(responses: [.success(
      GatewayHTTPResponse(statusCode: 200, reader: body))])
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: Credentials(), gate: EgressGate())
    let reply = try await gateway.companionCloudReply(profile: profile, evidence: evidence(profile),
      question: "你好", persona: "你是星璃", memories: [], history: [],
      onDelta: { await deltas.append($0) })
    #expect(reply == "你好")
    #expect(await deltas.values == ["你", "好"])
    #expect(await body.cancelled)
    let requests = await transport.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.headers["Accept"] == "text/event-stream")
    let object = try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
    #expect(object["stream"] as? Bool == true)
  }

  @Test func streamingCancellationCancelsBodyAndReleasesLease() async throws {
    let profile = try profile()
    let signal = Signal()
    let body = StreamingBody([Data((#"data: {"choices":[{"delta":{"content":"你好"}}]}"#
      + "\n\n").utf8)], suspendAfterChunks: true)
    let transport = FakeGatewayTransport(responses: [.success(
      GatewayHTTPResponse(statusCode: 200, reader: body))])
    let gate = EgressGate()
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: Credentials(), gate: gate)
    let evidence = evidence(profile)
    let task = Task {
      try await gateway.companionCloudReply(profile: profile, evidence: evidence,
        question: "你好", persona: "", memories: [], history: [],
        onDelta: { _ in await signal.signal() })
    }
    await signal.wait()
    task.cancel()
    await #expect(throws: GatewayChatError.cancelled) { _ = try await task.value }
    #expect(await body.cancelled)
    #expect(!(await gate.isBusy()))
    #expect(await transport.requests.count == 1)
  }

  @Test func streamingRequiresDoneRejectsToolsAndBoundsVisibleText() async throws {
    let profile = try profile()
    let oversized = try JSONSerialization.data(withJSONObject: [
      "choices": [["delta": ["content": String(repeating: "好", count: 3_000)]]]
    ])
    let cases: [(Data, GatewayChatError)] = [
      (Data((#"data: {"choices":[{"delta":{"content":"你好"}}]}"# + "\n\n").utf8), .streamMissingDone),
      (Data((#"data: {"choices":[{"delta":{"tool_calls":[]}}]}"# + "\n\ndata: [DONE]\n\n").utf8), .protocolFailure),
      (Data("data: ".utf8) + oversized + Data("\n\ndata: [DONE]\n\n".utf8), .responseTooLarge),
    ]
    for (data, error) in cases {
      let transport = FakeGatewayTransport(responses: [.success(
        GatewayHTTPResponse(statusCode: 200, body: data))])
      let gate = EgressGate()
      let gateway = OpenAICompatibleGateway(transport: transport, credentials: Credentials(), gate: gate)
      await #expect(throws: error) {
        _ = try await gateway.companionCloudReply(profile: profile, evidence: evidence(profile),
          question: "你好", persona: "", memories: [], history: [])
      }
      #expect(await transport.requests.count == 1)
      #expect(!(await gate.isBusy()))
    }
  }

  @Test func rejectsUnsafeFieldsBeforeCredentialsOrTransport() async throws {
    let profile = try profile()
    let transport = FakeGatewayTransport()
    let credentials = Credentials()
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: credentials, gate: EgressGate())
    for fields in [
      ("sample@example.invalid", "", [String](), [String]()),
      ("你好", "我叫测试用户", [], []),
      ("你好", "", ["/private/synthetic"], []),
      ("你好", "", [], ["你好", "phone: synthetic"]),
    ] {
      await #expect(throws: GatewayChatError.blockedSensitiveOrigin) {
        _ = try await gateway.companionCloudReply(profile: profile, evidence: evidence(profile),
          question: fields.0, persona: fields.1, memories: fields.2, history: fields.3)
      }
    }
    #expect(await credentials.reads == 0)
    #expect(await transport.requests.isEmpty)
    #expect(throws: GatewayChatError.invalidRequest) {
      _ = try CompanionCloudContext.pack(question: "你好", persona: "", memories: [],
        history: ["没有回答"], model: "test-model")
    }
    #expect(!OpenAICompatibleGateway.companionCloudSafe(String(repeating: "a", count: 16_385)))
  }

  @Test func modeCannotTargetOtherEndpointsOrTrustClasses() throws {
    for base in ["https://example.invalid/v1", "https://sub.fireai.cc.cd:444/v1",
      "https://sub.fireai.cc.cd/custom/v1", "https://sub.fireai.cc.cd/v1/",
      "https://sub.fireai.cc.cd:443/v1"] {
      #expect(throws: GatewayURLPolicyError.invalidURL) { _ = try profile(base: base) }
    }
    #expect(throws: GatewayURLPolicyError.invalidURL) {
      _ = try profile(trust: .privateGateway)
    }
    let original = try profile()
    let encoded = try JSONEncoder().encode(original)
    #expect(try JSONDecoder().decode(GatewayProfile.self, from: encoded) == original)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object["baseURL"] = "https://example.invalid/v1"
    let altered = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: GatewayURLPolicyError.invalidURL) {
      _ = try JSONDecoder().decode(GatewayProfile.self, from: altered)
    }
  }

  @Test func connectionEvidenceStillRequiresPublicBoundTLSAndRevision() async throws {
    let profile = try profile()
    let credentials = Credentials()
    let transport = FakeGatewayTransport()
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: credentials, gate: EgressGate())
    for invalid in [evidence(profile, address: "127.0.0.1"), evidence(profile, address: "10.0.0.1"),
      evidence(profile, address: "169.254.169.254"), evidence(profile, proxy: true),
      evidence(profile, bound: false), evidence(profile, revision: 1), evidence(profile, tls: "example.invalid")] {
      await #expect(throws: GatewayChatError.endpointNotVerified) {
        _ = try await gateway.companionCloudReply(profile: profile, evidence: invalid,
          question: "你好", persona: "", memories: [], history: [])
      }
    }
    #expect(await credentials.reads == 0)
    #expect(await transport.requests.isEmpty)
  }

  @Test func noRetryForFailuresAndLeaseIsReleased() async throws {
    let profile = try profile()
    let transport = FakeGatewayTransport(responses: [.success(GatewayHTTPResponse(statusCode: 503)),
      .success(try response())])
    let gate = EgressGate()
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: Credentials(), gate: gate)
    await #expect(throws: GatewayChatError.serverFailure) {
      _ = try await gateway.companionCloudReply(profile: profile, evidence: evidence(profile),
        question: "你好", persona: "", memories: [], history: [])
    }
    #expect(await transport.requests.count == 1)
    #expect(!(await gate.isBusy()))
  }

  @Test func dedicatedOriginCannotLaunderLocalOrGenericRequests() async throws {
    let profile = try profile()
    let generic = try self.profile(mode: .openAICompatible)
    let body = try CompanionCloudContext.pack(question: "你好", persona: "", memories: [],
      history: [], model: profile.modelID)
    let url = URL(string: profile.baseURL + "/chat/completions")!
    let gate = EgressGate()
    for origins: Set<ActionOrigin> in [[.companionMemoryL0], [.userLiteral],
      [.companionCloudContext, .companionMemoryL0], [.companionCloudContext, .clipboardFiltered],
      [.companionCloudContext, .modelProposal], [.companionCloudContext, .fileSearch]] {
      await #expect(throws: (any Error).self) {
        _ = try await gate.acquire(profile: profile, url: url, method: "POST", body: body, origins: origins)
      }
    }
    await #expect(throws: EgressGateError.strictDataRequiresOnDevice) {
      _ = try await gate.acquire(profile: generic, url: url, method: "POST", body: body,
        origins: [.companionCloudContext])
    }
    #expect(throws: LocalInferenceGuardError.invalidTrustClassForOrigin(
      trustClass: .publicCloud, origin: .companionMemoryL0)) {
      _ = try LocalInferenceGuard.validateInput(LocalInferenceInput(userPrompt: "hello",
        origins: [.companionMemoryL0]), targetTrustClass: .publicCloud)
    }
    let gateway = OpenAICompatibleGateway(transport: FakeGatewayTransport(), credentials: Credentials())
    await #expect(throws: GatewayChatError.invalidRequest) {
      _ = try await gateway.complete(profile: profile,
        messages: [OpenAIChatMessage(role: "user", content: "hello")], endpointEvidence: evidence(profile))
    }
    await #expect(throws: GatewayChatError.endpointNotVerified) {
      _ = try await gateway.companionCloudReply(profile: generic, evidence: evidence(generic),
        question: "你好", persona: "", memories: [], history: [])
    }
  }

  @Test func gateRechecksDecodedPrivacyAndSingleUseApproval() async throws {
    let profile = try profile()
    let gate = EgressGate()
    let url = URL(string: profile.baseURL + "/chat/completions")!
    let malicious = Data(#"{"model":"test-model","stream":false,"messages":[{"role":"user","content":"sample\u0040example.invalid"}]}"#.utf8)
    await #expect(throws: EgressGateError.sensitivePayload) {
      _ = try await gate.acquire(profile: profile, url: url, method: "POST", body: malicious,
        origins: [.companionCloudContext])
    }
    let body = try CompanionCloudContext.pack(question: "你好", persona: "", memories: [],
      history: [], model: profile.modelID)
    let lease = try await gate.acquire(profile: profile, url: url, method: "POST", body: body,
      origins: [.companionCloudContext])
    #expect(lease.approval.origins == [.companionCloudContext])
    #expect(try await gate.consume(lease, profile: profile, url: url, method: "POST", body: body,
      origins: [.companionCloudContext]) == body)
    await #expect(throws: EgressGateError.staleApproval) {
      _ = try await gate.consume(lease, profile: profile, url: url, method: "POST", body: body,
        origins: [.companionCloudContext])
    }
    await gate.release(lease)
    #expect(profile.endpointMode.path(method: "GET", empty: true, baseURL: profile.baseURL) == nil)
  }
}
