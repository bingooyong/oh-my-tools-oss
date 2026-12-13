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
    let url = try GatewayURLPolicy.normalizedBaseURL(profile.baseURL, trustClass: .onDevice).appendingPathComponent("models")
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
    let chunks = [
      Data("data: {\"choices\":[{\"delta\":{\"content\":\"hel".utf8),
      Data("lo\"}}]}\n\n".utf8),
      Data("data: [DONE]\n\n".utf8),
    ]
    let events = try SSEDecoder.decode(chunks: chunks)
    #expect(events.count == 2)
    #expect(events[0].data.contains("hello"))
    #expect(events[1].data == "[DONE]")
    #expect(throws: SSEDecoderError.missingDone) {
      _ = try SSEDecoder.decode(data: Data("data: {}\n\n".utf8))
    }
  }

  @Test func openAIAdapterUsesFakeCredentialAndTransportWithoutFileEgress() async throws {
    let profile = try GatewayProfile(
      name: "Local", baseURL: "https://127.0.0.1:11434", modelID: "demo",
      credentialReference: "local", trustClass: .onDevice)
    let endpoint = try GatewayURLPolicy.normalizedBaseURL(profile.baseURL, trustClass: .onDevice)
    let evidence = GatewayEndpointEvidence(
      baseURL: endpoint, resolvedAddresses: ["127.0.0.1"], connectedAddress: "127.0.0.1",
      tlsServerName: "127.0.0.1", endpointRevision: profile.endpointRevision,
      addressBindingVerified: true)
    let completionBody = Data(
      "{\"id\":\"1\",\"model\":\"demo\",\"choices\":[{\"message\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}"
        .utf8)
    let transport = FakeGatewayTransport(
      responses: [.success(GatewayHTTPResponse(statusCode: 200, body: completionBody))])
    let credentialKey = GatewayCredentialKey(profile: profile)
    let credentials = FakeGatewayCredentialStore(values: [credentialKey: "synthetic-token"])
    let gateway = OpenAICompatibleGateway(transport: transport, credentials: credentials)
    let message = try OpenAIChatMessage(role: "user", content: "hello")
    let response = try await gateway.complete(
      profile: profile, messages: [message], origin: .userLiteral, endpointEvidence: evidence)
    #expect(response.content == "ok")
    #expect(response.finishReason == "stop")
    #expect((await transport.requests).count == 1)
    await #expect(throws: GatewayChatError.blockedSensitiveOrigin) {
      _ = try await gateway.complete(
        profile: profile, messages: [message], origin: .fileSearch, endpointEvidence: evidence)
    }
  }
}
