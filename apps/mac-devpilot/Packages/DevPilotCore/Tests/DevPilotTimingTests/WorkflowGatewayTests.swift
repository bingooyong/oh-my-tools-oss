import Foundation
import Testing

@testable import DevPilotCore

struct WorkflowGatewayTests {
  @Test func manifestRejectsUnknownFieldsCyclesAndMissingProfiles() throws {
    let first = try WorkflowNode(name: "input", action: .input)
    let second = try WorkflowNode(name: "output", action: .output)
    let edge = try WorkflowEdge(from: first.id, to: second.id)
    let manifest = try WorkflowManifest(name: "Example", nodes: [first, second], edges: [edge])
    let encoder = JSONEncoder()
    let data = try encoder.encode(manifest)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object["unexpected"] = true
    let unknown = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: WorkflowManifestError.unknownField("unexpected")) {
      _ = try WorkflowManifest.decode(unknown)
    }

    let cycleEdge = try WorkflowEdge(from: second.id, to: first.id)
    #expect(throws: WorkflowManifestError.cycle) {
      _ = try WorkflowManifest(name: "Example", nodes: [first, second], edges: [edge, cycleEdge])
    }

    let profileID = UUID()
    let gatewayNode = try WorkflowNode(
      name: "model", action: .gateway(profileID: profileID, modelID: "demo", stream: false))
    #expect(throws: WorkflowManifestError.gatewayPermissionRequired(profileID)) {
      _ = try WorkflowManifest(name: "Example", nodes: [gatewayNode])
    }
    let authorized = try WorkflowManifest(
      name: "Example", nodes: [gatewayNode], permissions: [.gateway(profileID)])
    #expect(throws: WorkflowManifestError.missingGatewayProfile(profileID)) {
      _ = try WorkflowManifest.decode(
        try encoder.encode(authorized), availableGatewayProfileIDs: [])
    }
  }

  @Test func importedManifestIsDisabledUntilAuthorized() async throws {
    let input = try WorkflowNode(name: "input", action: .input)
    let manifest = try WorkflowManifest(name: "Example", nodes: [input])
    let data = try JSONEncoder().encode(manifest)
    guard case .pendingReview(let imported) = try WorkflowManifestImporter().importManifest(data)
    else {
      Issue.record("Expected v1 workflow to require review")
      return
    }
    let runtime = WorkflowRuntime()
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(imported, input: "manual")
    }
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.approve(
        imported, reviewedDigest: imported.stableDigest, approvedNodeIDs: [], permissions: [])
    }
    try await runtime.approve(
      imported, reviewedDigest: imported.stableDigest, approvedNodeIDs: [input.id], permissions: [])
    #expect(try await runtime.run(imported, input: "manual").output == "manual")
    let reimported = try WorkflowManifest.decode(data)
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(reimported, input: "manual")
    }
    await runtime.revoke(workflowID: manifest.id)
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(imported, input: "manual")
    }
  }

  @Test func runtimeExecutesDagAndBoundsHistory() async throws {
    let input = try WorkflowNode(name: "input", action: .input)
    let encoded = try WorkflowNode(name: "encode", action: .base64Encode)
    let output = try WorkflowNode(name: "output", action: .output)
    let manifest = try WorkflowManifest(
      name: "Encode", nodes: [input, encoded, output],
      edges: [
        try WorkflowEdge(from: input.id, to: encoded.id),
        try WorkflowEdge(from: encoded.id, to: output.id),
      ],
      timeoutSeconds: 2)
    let runtime = WorkflowRuntime()
    let run = try await runtime.run(manifest, input: "hello")
    #expect(run.status == .succeeded)
    #expect(run.output == "aGVsbG8=")
    #expect((await runtime.recentRuns()).count == 1)
  }

  @Test func gatewayURLPolicyRejectsUnsafeURLsAndNormalizesVersion() throws {
    #expect(throws: GatewayURLPolicyError.unsupportedScheme) {
      _ = try GatewayURLPolicy.validate("http://127.0.0.1:11434")
    }
    #expect(throws: GatewayURLPolicyError.credentialsInURL) {
      _ = try GatewayURLPolicy.validate("https://user:pass@127.0.0.1:11434")
    }
    #expect(throws: GatewayURLPolicyError.queryNotAllowed) {
      _ = try GatewayURLPolicy.validate("https://127.0.0.1:11434?token=x")
    }
    #expect(throws: GatewayURLPolicyError.pathTraversal) {
      _ = try GatewayURLPolicy.validate("https://127.0.0.1:11434/a/../b")
    }
    let normalized = try GatewayURLPolicy.normalizedBaseURL(
      "https://127.0.0.1:11434/custom/v1", trustClass: .onDevice)
    #expect(normalized.absoluteString == "https://127.0.0.1:11434/custom/v1")
  }

  @Test func egressGateBlocksFileSearchAndSerializesInFlightRequests() async throws {
    let profile = try GatewayProfile(
      name: "Local", baseURL: "https://127.0.0.1:11434", modelID: "demo",
      credentialReference: "local", trustClass: .onDevice)
    let gate = EgressGate()
    let url = try GatewayURLPolicy.normalizedBaseURL(profile.baseURL, trustClass: .onDevice)
      .appendingPathComponent("models")
    let lease = try await gate.acquire(
      profile: profile, url: url, method: "GET", body: Data(), origins: [.userLiteral])
    #expect(await gate.isBusy())
    await #expect(throws: EgressGateError.busy) {
      _ = try await gate.acquire(
        profile: profile, url: url, method: "GET", body: Data(), origins: [.userLiteral])
    }
    await gate.release(lease)
    #expect(!(await gate.isBusy()))
    await #expect(throws: EgressGateError.fileSearchOriginBlocked) {
      _ = try await gate.acquire(
        profile: profile, url: url, method: "GET", body: Data(), origins: [.fileSearch])
    }
  }

  @Test func sseDecoderHandlesSplitUTF8FramesAndRequiresDone() throws {
    let stream = ": heartbeat\r\ndata: 你好\r\ndata: 🌊\r\n\r\ndata: [DONE]\r\n\r\n"
    let chunks = stream.utf8.map { Data([$0]) }
    let events = try SSEDecoder.decode(chunks: chunks)
    #expect(events.map(\.data) == ["你好\n🌊", "[DONE]"])
    #expect(throws: SSEDecoderError.missingDone) {
      _ = try SSEDecoder.decode(data: Data("data: {}\n\n".utf8))
    }
  }

  private actor CredentialProbe: GatewayCredentialStoring {
    private(set) var keys: [GatewayCredentialKey] = []

    func credential(for key: GatewayCredentialKey) -> String {
      keys.append(key)
      return "synthetic-token"
    }
  }

  private struct GatewayFixture {
    let profile: GatewayProfile
    let evidence: GatewayEndpointEvidence
    let transport: FakeGatewayTransport
    let credentials = CredentialProbe()
    let gateway: OpenAICompatibleGateway

    init(_ responses: [GatewayHTTPResponse] = [], bound: Bool = true) throws {
      profile = try GatewayProfile(
        name: "Local", baseURL: "https://127.0.0.1:11434/demo", modelID: "demo",
        credentialReference: "local", trustClass: .onDevice)
      let endpoint = try GatewayURLPolicy.normalizedBaseURL(profile.baseURL, trustClass: .onDevice)
      evidence = GatewayEndpointEvidence(
        baseURL: endpoint, resolvedAddresses: ["127.0.0.1"], connectedAddress: "127.0.0.1",
        tlsServerName: "127.0.0.1", endpointRevision: profile.endpointRevision,
        addressBindingVerified: bound)
      transport = FakeGatewayTransport(responses: responses.map { .success($0) })
      gateway = OpenAICompatibleGateway(
        transport: transport, credentials: credentials, gate: EgressGate())
    }

    func models() async throws -> [OpenAIModel] {
      try await gateway.models(profile: profile, endpointEvidence: evidence)
    }
  }

  @Test func openAIAdapterUsesFakeCredentialAndTransportWithoutFileEgress() async throws {
    let completionBody = Data(
      "{\"id\":\"1\",\"model\":\"demo\",\"choices\":[{\"message\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}"
        .utf8)
    let fixture = try GatewayFixture([GatewayHTTPResponse(statusCode: 200, body: completionBody)])
    let message = try OpenAIChatMessage(role: "user", content: "hello")
    let response = try await fixture.gateway.complete(
      profile: fixture.profile, messages: [message], endpointEvidence: fixture.evidence)
    #expect(response.content == "ok")
    #expect(response.finishReason == "stop")
    await #expect(throws: GatewayChatError.blockedSensitiveOrigin) {
      _ = try await fixture.gateway.complete(
        profile: fixture.profile, messages: [message], origin: .fileSearch,
        endpointEvidence: fixture.evidence)
    }
    let requests = await fixture.transport.requests
    #expect(requests.count == 1)
    let sent = try #require(requests.first)
    #expect(sent.url.path == "/demo/v1/chat/completions")
    #expect(!String(decoding: sent.body, as: UTF8.self).contains("origins"))
  }

  @Test func modelsFetchUsesNormalizedEndpointAndParsesChunkedJSON() async throws {
    let fixture = try GatewayFixture([
      GatewayHTTPResponse(
        statusCode: 200,
        chunks: [Data(#"{"data":[{"id":"one"},"#.utf8), Data(#"{"id":"two"}]}"#.utf8)])
    ])
    let models = try await fixture.models()
    #expect(models.map(\.id) == ["one", "two"])
    #expect(await fixture.credentials.keys == [GatewayCredentialKey(profile: fixture.profile)])
    let requests = await fixture.transport.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.method == "GET")
    #expect(request.url.path == "/demo/v1/models")
    #expect(request.body.isEmpty)
    #expect(request.headers["Authorization"] == "Bearer synthetic-token")
  }

  @Test(arguments: [404, 405])
  func onlyModelDiscoveryAllowsManualEntryWhenUnsupported(status: Int) async throws {
    let fixture = try GatewayFixture([
      GatewayHTTPResponse(statusCode: status), GatewayHTTPResponse(statusCode: status),
    ])
    let models = try await fixture.models()
    #expect(models.isEmpty)
    let message = try OpenAIChatMessage(role: "user", content: "hello")
    await #expect(throws: GatewayChatError.unsupportedStatus(status)) {
      _ = try await fixture.gateway.complete(
        profile: fixture.profile, messages: [message], endpointEvidence: fixture.evidence)
    }
    #expect(await fixture.transport.requests.map(\.method) == ["GET", "POST"])
  }

  @Test func onlyModelsRetriesTransientFailureOnce() async throws {
    let fixture = try GatewayFixture((0..<3).map { _ in GatewayHTTPResponse(statusCode: 503) })
    await #expect(throws: GatewayChatError.serverFailure) { _ = try await fixture.models() }
    #expect(await fixture.transport.requests.map(\.method) == ["GET", "GET"])
    let message = try OpenAIChatMessage(role: "user", content: "hello")
    await #expect(throws: GatewayChatError.serverFailure) {
      _ = try await fixture.gateway.complete(
        profile: fixture.profile, messages: [message], endpointEvidence: fixture.evidence)
    }
    #expect(await fixture.transport.requests.map(\.method) == ["GET", "GET", "POST"])
  }

  @Test func modelDiscoveryRejectsEveryRedirectWithoutFollowing() async throws {
    for status in 300...399 {
      let fixture = try GatewayFixture([
        GatewayHTTPResponse(statusCode: status, headers: ["Location": "/demo/v1/models"])
      ])
      await #expect(throws: GatewayChatError.redirectRejected) { _ = try await fixture.models() }
      #expect(await fixture.transport.requests.count == 1)
    }
  }

  @Test func missingPeerBindingNeverReadsCredentialsOrSends() async throws {
    let fixture = try GatewayFixture(bound: false)
    await #expect(throws: GatewayChatError.endpointNotVerified) { _ = try await fixture.models() }
    #expect(await fixture.credentials.keys.isEmpty)
    #expect(await fixture.transport.requests.isEmpty)
  }

  @Test func previousFileDerivedTurnBlocksCurrentUserRequestBeforeCredentialRead() async throws {
    let fixture = try GatewayFixture()
    let messages = [
      try OpenAIChatMessage(role: "user", content: "previous"),
      try OpenAIChatMessage(role: "assistant", content: "result", origins: [.fileSearch]),
      try OpenAIChatMessage(role: "user", content: "summarize"),
    ]
    await #expect(throws: GatewayChatError.blockedSensitiveOrigin) {
      _ = try await fixture.gateway.stream(
        profile: fixture.profile, messages: messages, endpointEvidence: fixture.evidence)
    }
    #expect(await fixture.credentials.keys.isEmpty)
    #expect(await fixture.transport.requests.isEmpty)
  }

  @Test func chatStreamDecodesSplitUnicodeAndRequiresDone() async throws {
    let event = "data: {\"choices\":[{\"delta\":{\"content\":\"你好🌊\"}}]}\r\n\r\n"
    let complete = event + "data: [DONE]\r\n\r\n"
    let fixture = try GatewayFixture([
      GatewayHTTPResponse(statusCode: 200, chunks: complete.utf8.map { Data([$0]) }),
      GatewayHTTPResponse(statusCode: 200, body: Data(event.utf8)),
      GatewayHTTPResponse(statusCode: 200, chunks: [Data(complete.utf8), Data(event.utf8)]),
    ])
    let message = try OpenAIChatMessage(role: "user", content: "hello")
    let deltas = try await fixture.gateway.stream(
      profile: fixture.profile, messages: [message], endpointEvidence: fixture.evidence)
    #expect(deltas == ["你好🌊"])
    await #expect(throws: GatewayChatError.streamMissingDone) {
      _ = try await fixture.gateway.stream(
        profile: fixture.profile, messages: [message], endpointEvidence: fixture.evidence)
    }
    await #expect(throws: GatewayChatError.protocolFailure) {
      _ = try await fixture.gateway.stream(
        profile: fixture.profile, messages: [message], endpointEvidence: fixture.evidence)
    }
  }
}
