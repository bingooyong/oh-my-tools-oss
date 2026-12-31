import CryptoKit
import Darwin
import Foundation
import Network
import Testing

@testable import DevPilotCore

struct LocalLLMTests {
  // MARK: - 1. Loopback-only HTTP & Transport Policy

  @Test func gatewayURLPolicyAllowsLoopbackHTTPOnlyForOnDevice() throws {
    #expect(throws: GatewayURLPolicyError.unsupportedScheme) {
      _ = try GatewayURLPolicy.validate("http://127.0.0.1:11434")
    }
    #expect(throws: GatewayURLPolicyError.unsupportedScheme) {
      _ = try GatewayURLPolicy.normalizedBaseURL(
        "http://192.168.1.20:8080", trustClass: .privateGateway)
    }
    #expect(throws: GatewayURLPolicyError.unsupportedScheme) {
      _ = try GatewayURLPolicy.normalizedBaseURL(
        "http://api.example.com", trustClass: .publicCloud)
    }
    #expect(throws: GatewayURLPolicyError.unsupportedScheme) {
      _ = try GatewayURLPolicy.normalizedBaseURL(
        "http://localhost:11434", trustClass: .onDevice)
    }

    let v4 = try GatewayURLPolicy.normalizedBaseURL(
      "http://127.0.0.1:11434", trustClass: .onDevice)
    #expect(v4.absoluteString == "http://127.0.0.1:11434/v1")

    let v6 = try GatewayURLPolicy.normalizedBaseURL(
      "http://[::1]:11434", trustClass: .onDevice)
    #expect(v6.absoluteString == "http://[::1]:11434/v1")
  }

  @Test func gatewayConnectionPolicyEnforcesLoopbackAndNoProxyForHTTP() throws {
    let profile = try GatewayProfile(
      name: "Local",
      baseURL: "http://127.0.0.1:11434",
      modelID: "qwen2.5-3b-instruct-q4_k_m",
      credentialReference: "local",
      trustClass: .onDevice,
      endpointRevision: 1
    )
    let baseURL = try #require(URL(string: profile.baseURL))
    let validEvidence = GatewayEndpointEvidence(
      baseURL: baseURL,
      resolvedAddresses: ["127.0.0.1"],
      connectedAddress: "127.0.0.1",
      tlsServerName: nil,
      usedProxy: false,
      endpointRevision: 1,
      addressBindingVerified: true,
      verifiedLocalModelID: "qwen2.5-3b-instruct-q4_k_m",
      forwardingDisabled: true
    )

    try GatewayConnectionPolicy.validate(
      profile: profile, evidence: validEvidence, origins: [.clipboardFiltered])

    let proxied = GatewayEndpointEvidence(
      baseURL: baseURL,
      resolvedAddresses: ["127.0.0.1"],
      connectedAddress: "127.0.0.1",
      tlsServerName: nil,
      usedProxy: true,
      endpointRevision: 1,
      addressBindingVerified: true,
      verifiedLocalModelID: "qwen2.5-3b-instruct-q4_k_m",
      forwardingDisabled: true
    )
    #expect(throws: GatewayURLPolicyError.proxyNotAllowed) {
      try GatewayConnectionPolicy.validate(
        profile: profile, evidence: proxied, origins: [.userLiteral])
    }

    let withSNI = GatewayEndpointEvidence(
      baseURL: baseURL,
      resolvedAddresses: ["127.0.0.1"],
      connectedAddress: "127.0.0.1",
      tlsServerName: "127.0.0.1",
      usedProxy: false,
      endpointRevision: 1,
      addressBindingVerified: true,
      verifiedLocalModelID: "qwen2.5-3b-instruct-q4_k_m",
      forwardingDisabled: true
    )
    #expect(throws: GatewayURLPolicyError.endpointNotBound) {
      try GatewayConnectionPolicy.validate(
        profile: profile, evidence: withSNI, origins: [.userLiteral])
    }
  }

  @Test func loopbackTransportValidatesTargetAndCompletesLoopbackHTTPExchange() async throws {
    let listener = try NWListener(using: .tcp, on: .any)
    let portQueue = DispatchQueue(label: "MacDevPilot.LocalLLMTests.listener")
    let portStream = AsyncStream<UInt16>.makeStream()

    listener.stateUpdateHandler = { state in
      if case .ready = state, let port = listener.port?.rawValue {
        portStream.continuation.yield(port)
        portStream.continuation.finish()
      }
    }
    listener.newConnectionHandler = { conn in
      conn.start(queue: portQueue)
      conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { _, _, _, _ in
        let body = Data(#"{"data":[{"id":"qwen2.5-1.5b-instruct-q4_k_m","object":"model"}]}"#.utf8)
        let response =
          "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        conn.send(
          content: Data(response.utf8) + body,
          completion: .contentProcessed { _ in conn.cancel() })
      }
    }
    listener.start(queue: portQueue)
    defer { listener.cancel() }

    var iterator = portStream.stream.makeAsyncIterator()
    let port = try #require(await iterator.next())
    let baseURL = try GatewayURLPolicy.normalizedBaseURL(
      "http://127.0.0.1:\(port)", trustClass: .onDevice)
    let evidence = GatewayEndpointEvidence(
      baseURL: baseURL,
      resolvedAddresses: ["127.0.0.1"],
      connectedAddress: "127.0.0.1",
      tlsServerName: nil,
      usedProxy: false,
      endpointRevision: 1,
      addressBindingVerified: true,
      verifiedLocalModelID: "qwen2.5-1.5b-instruct-q4_k_m",
      forwardingDisabled: true
    )

    let transport = LoopbackLocalGatewayTransport(evidence: evidence)
    #expect(transport.accepts(evidence))

    let request = GatewayHTTPRequest(
      method: "GET",
      url: baseURL.appendingPathComponent("models"),
      headers: ["Accept": "application/json"]
    )
    let response = try await transport.send(request)
    #expect(response.statusCode == 200)
    var received = Data()
    while let chunk = try await response.body.nextChunk() {
      received.append(chunk)
    }
    let text = String(decoding: received, as: UTF8.self)
    #expect(text.contains("qwen2.5-1.5b-instruct-q4_k_m"))
  }

  // MARK: - 2. Ollama Tags Parsing

  @Test func parseOllamaTagModelsHandlesEmptyPopulatedDedupAndMalformedJSON() {
    #expect(LoopbackLocalLLMHealthProber.parseOllamaTagModels(from: Data()).isEmpty)
    #expect(
      LoopbackLocalLLMHealthProber.parseOllamaTagModels(from: Data(#"{"models":[]}"#.utf8)).isEmpty
    )

    let populated = Data(
      #"""
      {
        "models": [
          {"name": " qwen2.5:3b "},
          {"name": ""},
          {"name": "   "},
          {"name": "llama3.2:1b"},
          {"name": "qwen2.5:3b"},
          {"digest": "missing-name"},
          {"name": "deepseek-r1:1.5b"}
        ]
      }
      """#.utf8)
    #expect(
      LoopbackLocalLLMHealthProber.parseOllamaTagModels(from: populated)
        == ["qwen2.5:3b", "llama3.2:1b", "deepseek-r1:1.5b"]
    )

    #expect(
      LoopbackLocalLLMHealthProber.parseOllamaTagModels(from: Data("{not json".utf8)).isEmpty
    )
    #expect(
      LoopbackLocalLLMHealthProber.parseOllamaTagModels(from: Data(#"{"models":"bad"}"#.utf8))
        .isEmpty
    )
  }

  // MARK: - 3. LocalLLMModels & LocalLLMModelStore

  @Test func catalogContainsRecommended1_5BTo3BQ4KMModels() {
    let catalog = LocalLLMCatalogEntry.recommendedCatalog
    #expect(catalog.count >= 2)
    let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
    for entry in catalog {
      #expect(entry.parameterBillions >= 1.5 && entry.parameterBillions <= 3.0)
      #expect(entry.quantization == "Q4_K_M")
      #expect(entry.expectedSHA256.count == 64)
      #expect(entry.expectedSHA256.unicodeScalars.allSatisfy { hexSet.contains($0) })
      #expect(entry.filename.hasSuffix(".gguf"))
      #expect(entry.resolvedDownloadURL(useMirror: false)?.scheme == "https")
      #expect(entry.resolvedDownloadURL(useMirror: false)?.host == "huggingface.co")
      #expect(entry.resolvedDownloadURL(useMirror: true)?.scheme == "https")
      #expect(entry.resolvedDownloadURL(useMirror: true)?.host == "hf-mirror.com")
    }
  }

  @Test func modelStoreImportsVerifiesListsAndDetectsTampering() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalLLMStoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let userDataDir = tempRoot.appendingPathComponent("userData", isDirectory: true)
    let store = try LocalLLMModelStore(userDataDirectory: userDataDir)
    try await store.ensureDirectories()

    let sourceFile = tempRoot.appendingPathComponent("demo-1.5b-q4_k_m.gguf")
    let payload = Data([0x47, 0x47, 0x55, 0x46]) + Data("synthetic-gguf-weights".utf8)
    try payload.write(to: sourceFile)
    let expectedHash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()

    // Mismatched checksum fails
    await #expect(throws: LocalLLMModelStoreError.self) {
      _ = try await store.importLocalGGUF(
        from: sourceFile,
        id: "demo-1.5b",
        expectedSHA256: String(repeating: "0", count: 64)
      )
    }

    // Valid import succeeds
    let installed = try await store.importLocalGGUF(
      from: sourceFile,
      id: "demo-1.5b",
      displayName: "Demo 1.5B",
      expectedSHA256: expectedHash
    )
    #expect(installed.manifest.sha256 == expectedHash)
    #expect(installed.modelFileURL.path.hasPrefix(store.modelsDirectory.path))

    let listed = try await store.listInstalledModels()
    #expect(listed.map(\.id) == ["demo-1.5b"])

    let verified = try await store.verifyModel(id: "demo-1.5b")
    #expect(verified.manifest.sha256 == expectedHash)

    // Tampering with stored file is caught
    try Data([0x47, 0x47, 0x55, 0x46, 0xff, 0x00]).write(to: installed.modelFileURL)
    await #expect(throws: LocalLLMModelStoreError.self) {
      _ = try await store.verifyModel(id: "demo-1.5b")
    }

    try await store.deleteModel(id: "demo-1.5b")
    #expect(try await store.listInstalledModels().isEmpty)
  }

  @Test func modelStoreRejectsSymlinkedModelFileManifestAndDirectory() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalLLMSymlinkTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let store = try LocalLLMModelStore(
      userDataDirectory: tempRoot.appendingPathComponent("userData", isDirectory: true))
    try await store.ensureDirectories()

    let sourceFile = tempRoot.appendingPathComponent("real-model.gguf")
    let payload = Data([0x47, 0x47, 0x55, 0x46]) + Data("synthetic-gguf-symlink".utf8)
    try payload.write(to: sourceFile)

    let installed = try await store.importLocalGGUF(
      from: sourceFile,
      id: "symlink-model",
      displayName: "Symlink Test"
    )

    // Symlinked .gguf model file must be rejected with .invalidModelFile
    let externalModelFile = tempRoot.appendingPathComponent("external.gguf")
    try payload.write(to: externalModelFile)
    try FileManager.default.removeItem(at: installed.modelFileURL)
    try FileManager.default.createSymbolicLink(
      at: installed.modelFileURL, withDestinationURL: externalModelFile)

    await #expect(throws: LocalLLMModelStoreError.invalidModelFile) {
      _ = try await store.installedModel(id: "symlink-model")
    }

    // Restore regular model file, then replace manifest.json with a symlink
    try FileManager.default.removeItem(at: installed.modelFileURL)
    try payload.write(to: installed.modelFileURL)

    let manifestURL = installed.directoryURL.appendingPathComponent(
      LocalLLMModelStore.manifestFilename)
    let externalManifestURL = tempRoot.appendingPathComponent("external-manifest.json")
    try FileManager.default.copyItem(at: manifestURL, to: externalManifestURL)
    try FileManager.default.removeItem(at: manifestURL)
    try FileManager.default.createSymbolicLink(
      at: manifestURL, withDestinationURL: externalManifestURL)

    await #expect(throws: LocalLLMModelStoreError.manifestCorrupted) {
      _ = try await store.installedModel(id: "symlink-model")
    }

    // Restore regular manifest, then symlink an entire model directory
    try FileManager.default.removeItem(at: manifestURL)
    try FileManager.default.copyItem(at: externalManifestURL, to: manifestURL)
    let linkedDir = store.modelsDirectory.appendingPathComponent("linked-dir-model")
    try FileManager.default.createSymbolicLink(
      at: linkedDir, withDestinationURL: installed.directoryURL)

    await #expect(throws: LocalLLMModelStoreError.unsafeStorage) {
      _ = try await store.installedModel(id: "linked-dir-model")
    }
    let listedIDs = try await store.listInstalledModels().map(\.id)
    #expect(listedIDs == ["symlink-model"])
  }

  @Test func modelStoreResolvesManagedLlamaServerBinary() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalLLMBinTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let store = try LocalLLMModelStore(
      userDataDirectory: tempRoot.appendingPathComponent("userData", isDirectory: true))
    try await store.ensureDirectories()

    let binURL = store.managedLlamaServerURL
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)

    let info = try await store.resolveLlamaServerBinary(architecture: .arm64)
    #expect(info.source == .managedUserData)
    #expect(info.supportsMetal)
    #expect(info.executableURL.lastPathComponent == "llama-server")
  }

  // MARK: - 3. LocalLLMRuntime Lifecycle, Single-Flight, Watchdog, Hooks

  @Test func runtimeBuildsArm64MetalArgsAndEnforcesSingleFlightAndIdleUnload() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalLLMRuntimeTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let store = try LocalLLMModelStore(
      userDataDirectory: tempRoot.appendingPathComponent("userData", isDirectory: true))
    try await store.ensureDirectories()

    let binURL = store.managedLlamaServerURL
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)

    let sourceFile = tempRoot.appendingPathComponent("demo.gguf")
    try (Data([0x47, 0x47, 0x55, 0x46]) + Data("weights".utf8)).write(to: sourceFile)
    _ = try await store.importLocalGGUF(from: sourceFile, id: "demo-3b")

    let armArgs = LocalLLMRuntime.llamaServerArguments(
      modelPath: "/tmp/demo.gguf", port: 18080, contextSize: 8192, architecture: .arm64)
    #expect(armArgs.contains("--ngl"))
    #expect(armArgs.contains("99"))
    #expect(armArgs.contains("--no-webui"))
    #expect(armArgs.contains("127.0.0.1"))

    let x86Args = LocalLLMRuntime.llamaServerArguments(
      modelPath: "/tmp/demo.gguf", port: 18080, contextSize: 8192, architecture: .x86_64)
    #expect(!x86Args.contains("--ngl"))

    let fakeProcess = FakeLocalLLMProcessHandle(ignoreSigterm: true)
    let spawner = FakeLocalLLMProcessSpawner(handle: fakeProcess)
    let prober = FakeLocalLLMHealthProber(llamaHealthy: true, ollamaHealthy: false)
    let clock = MutableTestClock(now: Date(timeIntervalSince1970: 1_000))

    let config = LocalLLMRuntimeConfiguration(
      idleTimeout: .seconds(300),
      watchdogInterval: .seconds(30),
      terminationGracePeriod: .milliseconds(50),
      startupTimeout: .seconds(5),
      healthPollInterval: .milliseconds(10),
      enableOllamaFallback: false
    )
    let runtime = LocalLLMRuntime(
      modelStore: store,
      configuration: config,
      architecture: .arm64,
      spawner: spawner,
      healthProber: prober,
      allocatePort: { 18_123 },
      now: { clock.now },
      sleep: { _ in try await Task.sleep(for: .milliseconds(10)) }
    )

    let lease = try await runtime.acquireLease(modelID: "demo-3b")
    #expect(lease.backend == .managedLlamaServer)
    #expect(lease.profile.trustClass == .onDevice)
    #expect(lease.profile.baseURL == "http://127.0.0.1:18123/v1")
    #expect(await runtime.isBusy())

    // Single-flight lease blocks concurrent acquire
    await #expect(throws: LocalLLMRuntimeError.busy) {
      _ = try await runtime.acquireLease(modelID: "demo-3b")
    }

    try await runtime.releaseLease(lease)
    #expect(!(await runtime.isBusy()))

    // Before 300s idle, watchdog keeps server ready
    clock.advance(by: 120)
    await runtime.evaluateWatchdogTick()
    if case .ready = await runtime.currentState() {
      // expected
    } else {
      Issue.record("Expected runtime to remain ready before 300s idle")
    }

    // After 300s idle, watchdog triggers SIGTERM -> grace -> SIGKILL
    clock.advance(by: 200)
    await runtime.evaluateWatchdogTick()
    #expect(await runtime.currentState() == .unloaded)
    let signals = await fakeProcess.recordedSignals()
    #expect(signals == [SIGTERM, SIGKILL])
  }

  @Test func runtimeDetectsOllamaLoopbackAndUnloadsOnMemoryPressure() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalLLMOllamaTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let store = try LocalLLMModelStore(
      userDataDirectory: tempRoot.appendingPathComponent("userData", isDirectory: true))
    let prober = FakeLocalLLMHealthProber(
      llamaHealthy: false, ollamaHealthy: true, ollamaModels: ["qwen2.5:3b"])
    let spawner = FakeLocalLLMProcessSpawner(handle: FakeLocalLLMProcessHandle(ignoreSigterm: false))

    let runtime = LocalLLMRuntime(
      modelStore: store,
      configuration: LocalLLMRuntimeConfiguration(ollamaPort: 11_434, enableOllamaFallback: true),
      architecture: .arm64,
      spawner: spawner,
      healthProber: prober,
      allocatePort: { 18_222 },
      now: Date.init,
      sleep: { _ in }
    )

    let lease = try await runtime.acquireLease(modelID: "qwen2.5:3b")
    #expect(lease.backend == .externalOllama)
    #expect(lease.profile.baseURL == "http://127.0.0.1:11434/v1")

    await runtime.handleMemoryPressure()
    #expect(await runtime.currentState() == .unloaded)
  }

  @Test func runtimeRejectsHealthyOllamaWhenModelMissingAndSupportsLatestTagEquivalence() async throws {
    #expect(LocalLLMRuntime.ollamaModelList(["qwen2.5:latest"], contains: "qwen2.5"))
    #expect(LocalLLMRuntime.ollamaModelList(["qwen2.5"], contains: "qwen2.5:latest"))
    #expect(LocalLLMRuntime.ollamaModelList([" qwen2.5:3b "], contains: "qwen2.5:3b"))
    #expect(
      LocalLLMRuntime.ollamaModelList(
        ["localhost:5000/qwen2.5:latest"], contains: "localhost:5000/qwen2.5"))
    #expect(!LocalLLMRuntime.ollamaModelList(["qwen2.5:latest"], contains: "qwen2.5:3b"))
    #expect(!LocalLLMRuntime.ollamaModelList(["qwen2.5:3b"], contains: "   "))
    #expect(!LocalLLMRuntime.ollamaModelList([], contains: "qwen2.5:3b"))

    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalLLMOllamaTagTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let store = try LocalLLMModelStore(
      userDataDirectory: tempRoot.appendingPathComponent("userData", isDirectory: true))
    let spawner = FakeLocalLLMProcessSpawner(handle: FakeLocalLLMProcessHandle(ignoreSigterm: false))

    // Healthy Ollama missing requested model must throw .modelNotInstalled, not .runtimeBinaryNotFound
    let missingProber = FakeLocalLLMHealthProber(
      llamaHealthy: false, ollamaHealthy: true, ollamaModels: ["llama3.2:1b"])
    let missingRuntime = LocalLLMRuntime(
      modelStore: store,
      configuration: LocalLLMRuntimeConfiguration(ollamaPort: 11_434, enableOllamaFallback: true),
      architecture: .arm64,
      spawner: spawner,
      healthProber: missingProber,
      allocatePort: { 18_223 },
      now: Date.init,
      sleep: { _ in }
    )

    await #expect(throws: LocalLLMRuntimeError.modelNotInstalled("qwen2.5:3b")) {
      _ = try await missingRuntime.acquireLease(modelID: "qwen2.5:3b")
    }
    #expect(await missingRuntime.currentState() == .unloaded)

    // Implicit :latest equivalence: request "qwen2.5" against "qwen2.5:latest"
    let latestServerProber = FakeLocalLLMHealthProber(
      llamaHealthy: false, ollamaHealthy: true, ollamaModels: ["qwen2.5:latest"])
    let latestServerRuntime = LocalLLMRuntime(
      modelStore: store,
      configuration: LocalLLMRuntimeConfiguration(ollamaPort: 11_434, enableOllamaFallback: true),
      architecture: .arm64,
      spawner: spawner,
      healthProber: latestServerProber,
      allocatePort: { 18_224 },
      now: Date.init,
      sleep: { _ in }
    )
    let implicitLease = try await latestServerRuntime.acquireLease(modelID: "qwen2.5")
    #expect(implicitLease.backend == .externalOllama)
    #expect(implicitLease.modelID == "qwen2.5")

    // Reverse implicit :latest equivalence: request "qwen2.5:latest" against "qwen2.5"
    let bareServerProber = FakeLocalLLMHealthProber(
      llamaHealthy: false, ollamaHealthy: true, ollamaModels: ["qwen2.5"])
    let bareServerRuntime = LocalLLMRuntime(
      modelStore: store,
      configuration: LocalLLMRuntimeConfiguration(ollamaPort: 11_434, enableOllamaFallback: true),
      architecture: .arm64,
      spawner: spawner,
      healthProber: bareServerProber,
      allocatePort: { 18_225 },
      now: Date.init,
      sleep: { _ in }
    )
    let explicitLatestLease = try await bareServerRuntime.acquireLease(modelID: "qwen2.5:latest")
    #expect(explicitLatestLease.backend == .externalOllama)
    #expect(explicitLatestLease.modelID == "qwen2.5:latest")
  }

  // MARK: - 4. LocalInferenceGuard

  @Test func inferenceGuardEnforcesLimitsSecretScanOriginIsolationAndOutputSanitization() throws {
    // NUL rejection
    #expect(throws: LocalInferenceGuardError.nulByteRejected) {
      _ = try LocalInferenceGuard.validateInput(
        LocalInferenceInput(userPrompt: "hello\0world"),
        targetTrustClass: .onDevice
      )
    }

    // 16 KiB prompt limit
    let overPrompt = String(repeating: "a", count: LocalInferenceGuard.maxPromptBytes + 1)
    #expect(throws: LocalInferenceGuardError.promptTooLarge(
      bytes: LocalInferenceGuard.maxPromptBytes + 1,
      limit: LocalInferenceGuard.maxPromptBytes
    )) {
      _ = try LocalInferenceGuard.validateInput(
        LocalInferenceInput(userPrompt: overPrompt),
        targetTrustClass: .onDevice
      )
    }

    // 64 KiB scan limit
    let overScan = String(repeating: "b", count: LocalInferenceGuard.maxScanBytes + 1)
    #expect(throws: LocalInferenceGuardError.scanPayloadTooLarge(
      bytes: LocalInferenceGuard.maxScanBytes + 1,
      limit: LocalInferenceGuard.maxScanBytes
    )) {
      _ = try LocalInferenceGuard.validateInput(
        LocalInferenceInput(userPrompt: overScan),
        targetTrustClass: .onDevice
      )
    }

    // Secret hard-block (synthetic token)
    let syntheticSecret = "ghp_" + String(repeating: "A1b2", count: 9)
    #expect(throws: LocalInferenceGuardError.secretDetected) {
      _ = try LocalInferenceGuard.validateInput(
        LocalInferenceInput(
          userPrompt: "Summarize this",
          contextSnippets: ["token=\(syntheticSecret)"],
          origins: [.clipboardFiltered]
        ),
        targetTrustClass: .onDevice
      )
    }

    // Origin isolation: .clipboardFiltered and .fileSearch allowed on .onDevice, blocked on L2
    let localPrompt = try LocalInferenceGuard.validateInput(
      LocalInferenceInput(
        systemPrompt: "Be concise.",
        userPrompt: "Tag this snippet",
        contextSnippets: ["git status"],
        origins: [.clipboardFiltered, .fileSearch]
      ),
      targetTrustClass: .onDevice
    )
    #expect(localPrompt.messages.count == 2)

    #expect(throws: LocalInferenceGuardError.originBlockedForRemote(.clipboardFiltered)) {
      _ = try LocalInferenceGuard.validateInput(
        LocalInferenceInput(userPrompt: "Tag this", origins: [.clipboardFiltered]),
        targetTrustClass: .publicCloud
      )
    }
    #expect(throws: LocalInferenceGuardError.originBlockedForRemote(.fileSearch)) {
      _ = try LocalInferenceGuard.validateInput(
        LocalInferenceInput(userPrompt: "Find file", origins: [.fileSearch]),
        targetTrustClass: .privateGateway
      )
    }

    // Output sanitization strips ANSI escapes and NUL
    let dirty = "Hello \u{1b}[31mWorld\u{1b}[0m\0!"
    #expect(LocalInferenceGuard.sanitizeOutput(dirty) == "Hello World!")
  }
}

// MARK: - Test Doubles

private final class MutableTestClock: @unchecked Sendable {
  var now: Date
  init(now: Date) { self.now = now }
  func advance(by seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

private actor FakeLocalLLMProcessHandle: LocalLLMProcessHandle {
  nonisolated let processIdentifier: Int32 = 42_424
  private let ignoreSigterm: Bool
  private var running = true
  private var signals: [Int32] = []

  init(ignoreSigterm: Bool) {
    self.ignoreSigterm = ignoreSigterm
  }

  var isRunning: Bool { running }
  var terminationStatus: Int32 { running ? 0 : 9 }

  func sendSignal(_ signal: Int32) {
    signals.append(signal)
    if signal == SIGKILL || (signal == SIGTERM && !ignoreSigterm) {
      running = false
    }
  }

  func recordedSignals() -> [Int32] {
    signals
  }
}

private struct FakeLocalLLMProcessSpawner: LocalLLMProcessSpawning {
  let handle: FakeLocalLLMProcessHandle

  func spawn(executableURL: URL, arguments: [String]) throws -> any LocalLLMProcessHandle {
    handle
  }
}

private struct FakeLocalLLMHealthProber: LocalLLMHealthProbing {
  let llamaHealthy: Bool
  let ollamaHealthy: Bool
  let ollamaModels: [String]

  init(llamaHealthy: Bool, ollamaHealthy: Bool, ollamaModels: [String] = []) {
    self.llamaHealthy = llamaHealthy
    self.ollamaHealthy = ollamaHealthy
    self.ollamaModels = ollamaModels
  }

  func isLlamaServerHealthy(port: UInt16) async -> Bool { llamaHealthy }
  func isOllamaHealthy(port: UInt16) async -> Bool { ollamaHealthy }
  func listOllamaModels(port: UInt16) async -> [String] { ollamaModels }
}
