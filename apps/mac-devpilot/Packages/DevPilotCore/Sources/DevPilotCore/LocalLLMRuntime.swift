import Darwin
import Foundation

public enum LocalLLMBackendKind: String, Codable, Equatable, Sendable {
  case managedLlamaServer
  case externalOllama
}

public enum LocalLLMRuntimeState: Equatable, Sendable {
  case unloaded
  case starting(port: UInt16, modelID: String)
  case ready(port: UInt16, modelID: String, backend: LocalLLMBackendKind, lastUsedAt: Date)
  case stopping
}

public struct LocalLLMRuntimeConfiguration: Equatable, Sendable {
  public let idleTimeout: Duration
  public let watchdogInterval: Duration
  public let terminationGracePeriod: Duration
  public let startupTimeout: Duration
  public let healthPollInterval: Duration
  public let ollamaPort: UInt16
  public let enableOllamaFallback: Bool
  public let contextSize: Int

  public init(
    idleTimeout: Duration = .seconds(300),
    watchdogInterval: Duration = .seconds(30),
    terminationGracePeriod: Duration = .seconds(3),
    startupTimeout: Duration = .seconds(15),
    healthPollInterval: Duration = .milliseconds(100),
    ollamaPort: UInt16 = 11_434,
    enableOllamaFallback: Bool = true,
    contextSize: Int = 8_192
  ) {
    self.idleTimeout = max(.seconds(1), idleTimeout)
    self.watchdogInterval = max(.milliseconds(50), watchdogInterval)
    self.terminationGracePeriod = max(.milliseconds(50), terminationGracePeriod)
    self.startupTimeout = max(.milliseconds(100), startupTimeout)
    self.healthPollInterval = max(.milliseconds(10), healthPollInterval)
    self.ollamaPort = ollamaPort
    self.enableOllamaFallback = enableOllamaFallback
    self.contextSize = max(512, contextSize)
  }
}

public struct LocalLLMRuntimeLease: Equatable, Sendable {
  public let id: UUID
  public let modelID: String
  public let backend: LocalLLMBackendKind
  public let profile: GatewayProfile
  public let evidence: GatewayEndpointEvidence
}

public enum LocalLLMRuntimeError: Error, Equatable, Sendable {
  case busy
  case runtimeBinaryNotFound
  case modelNotInstalled(String)
  case startupTimedOut
  case processExitedEarly(Int32)
  case healthCheckFailed
  case invalidLease
  case stopped
}

public protocol LocalLLMProcessHandle: Sendable {
  var processIdentifier: Int32 { get }
  var isRunning: Bool { get async }
  var terminationStatus: Int32 { get async }
  func sendSignal(_ signal: Int32) async
}

public protocol LocalLLMProcessSpawning: Sendable {
  func spawn(executableURL: URL, arguments: [String]) throws -> any LocalLLMProcessHandle
}

public protocol LocalLLMHealthProbing: Sendable {
  func isLlamaServerHealthy(port: UInt16) async -> Bool
  func isOllamaHealthy(port: UInt16) async -> Bool
  func listOllamaModels(port: UInt16) async -> [String]
}

public final class SystemLocalLLMProcessHandle: LocalLLMProcessHandle, @unchecked Sendable {
  private let process: Process

  init(process: Process) {
    self.process = process
  }

  public var processIdentifier: Int32 {
    process.processIdentifier
  }

  public var isRunning: Bool {
    process.isRunning
  }

  public var terminationStatus: Int32 {
    process.terminationStatus
  }

  public func sendSignal(_ signal: Int32) async {
    let pid = process.processIdentifier
    guard pid > 1 else { return }
    _ = Darwin.kill(pid, signal)
  }
}

public struct SystemLocalLLMProcessSpawner: LocalLLMProcessSpawning {
  public init() {}

  public func spawn(executableURL: URL, arguments: [String]) throws -> any LocalLLMProcessHandle {
    let process = Process()
    process.executableURL = executableURL
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return SystemLocalLLMProcessHandle(process: process)
  }
}

public struct LoopbackLocalLLMHealthProber: LocalLLMHealthProbing {
  private struct OllamaTagsResponse: Decodable {
    struct Model: Decodable {
      let name: String?
    }
    let models: [Model]?
  }

  public init() {}

  public func isLlamaServerHealthy(port: UInt16) async -> Bool {
    await probeHTTP(port: port, path: "/health")
  }

  public func isOllamaHealthy(port: UInt16) async -> Bool {
    await probeHTTP(port: port, path: "/api/tags")
  }

  public static func parseOllamaTagModels(from data: Data) -> [String] {
    guard !data.isEmpty,
      let decoded = try? JSONDecoder().decode(OllamaTagsResponse.self, from: data),
      let models = decoded.models
    else {
      return []
    }
    var seen = Set<String>()
    var result: [String] = []
    for entry in models {
      guard let rawName = entry.name else { continue }
      let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
      result.append(trimmed)
    }
    return result
  }

  public func listOllamaModels(port: UInt16) async -> [String] {
    guard let data = await fetchLoopbackData(port: port, path: "/api/tags") else {
      return []
    }
    return Self.parseOllamaTagModels(from: data)
  }

  private func probeHTTP(port: UInt16, path: String) async -> Bool {
    await fetchLoopbackData(port: port, path: path) != nil
  }

  private func fetchLoopbackData(port: UInt16, path: String) async -> Data? {
    guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = 1.0
    let config = URLSessionGatewayTransport.configuration()
    config.timeoutIntervalForRequest = 1.0
    config.timeoutIntervalForResource = 1.0
    let session = URLSession(configuration: config, delegate: GatewayRedirectDelegate(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    do {
      let (data, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
        return nil
      }
      return data
    } catch {
      return nil
    }
  }
}

/// Manages the lifecycle of on-device `llama-server` (or optional external Ollama loopback):
/// lazy-load on demand, single-flight lease, 30s watchdog with 300s idle auto-unload
/// (`SIGTERM` -> 3s -> `SIGKILL`), memory-pressure and `willTerminate` hooks.
public actor LocalLLMRuntime {
  public typealias PortAllocator = @Sendable () throws -> UInt16
  public typealias NowProvider = @Sendable () -> Date
  public typealias Sleeper = @Sendable (Duration) async throws -> Void

  private let modelStore: LocalLLMModelStore
  private let configuration: LocalLLMRuntimeConfiguration
  private let architecture: LocalLLMArchitecture
  private let spawner: any LocalLLMProcessSpawning
  private let healthProber: any LocalLLMHealthProbing
  private let allocatePort: PortAllocator
  private let now: NowProvider
  private let sleep: Sleeper
  private let binaryOverride: URL?

  private final class ObserverBox: @unchecked Sendable {
    let token: any NSObjectProtocol
    init(_ token: any NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
  }

  private var state: LocalLLMRuntimeState = .unloaded
  private var managedProcess: (any LocalLLMProcessHandle)?
  private var activeLease: LocalLLMRuntimeLease?
  private var watchdogTask: Task<Void, Never>?
  private var memoryPressureSource: DispatchSourceMemoryPressure?
  private var terminateObserver: ObserverBox?

  public init(
    modelStore: LocalLLMModelStore,
    configuration: LocalLLMRuntimeConfiguration = LocalLLMRuntimeConfiguration(),
    architecture: LocalLLMArchitecture = .current,
    binaryOverride: URL? = nil
  ) {
    self.init(
      modelStore: modelStore,
      configuration: configuration,
      architecture: architecture,
      binaryOverride: binaryOverride,
      spawner: SystemLocalLLMProcessSpawner(),
      healthProber: LoopbackLocalLLMHealthProber(),
      allocatePort: Self.allocateEphemeralLoopbackPort,
      now: Date.init,
      sleep: { try await Task.sleep(for: $0) }
    )
  }

  init(
    modelStore: LocalLLMModelStore,
    configuration: LocalLLMRuntimeConfiguration,
    architecture: LocalLLMArchitecture,
    binaryOverride: URL? = nil,
    spawner: any LocalLLMProcessSpawning,
    healthProber: any LocalLLMHealthProbing,
    allocatePort: @escaping PortAllocator,
    now: @escaping NowProvider,
    sleep: @escaping Sleeper
  ) {
    self.modelStore = modelStore
    self.configuration = configuration
    self.architecture = architecture
    self.binaryOverride = binaryOverride
    self.spawner = spawner
    self.healthProber = healthProber
    self.allocatePort = allocatePort
    self.now = now
    self.sleep = sleep
  }

  deinit {
    watchdogTask?.cancel()
    memoryPressureSource?.cancel()
  }

  public func currentState() -> LocalLLMRuntimeState {
    state
  }

  public func isBusy() -> Bool {
    activeLease != nil
  }

  public static func llamaServerArguments(
    modelPath: String,
    port: UInt16,
    contextSize: Int,
    architecture: LocalLLMArchitecture = .current
  ) -> [String] {
    var args = [
      "-m", modelPath,
      "--host", "127.0.0.1",
      "--port", "\(port)",
      "--no-webui",
      "-c", "\(contextSize)",
    ]
    if architecture.supportsMetalOffload {
      args.append(contentsOf: ["--ngl", "99"])
    }
    return args
  }

  public static func ollamaModelList(_ models: [String], contains requestedID: String) -> Bool {
    let requested = requestedID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !requested.isEmpty else { return false }
    let requestedBase = strippingImplicitLatestTag(requested)
    for raw in models {
      let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !candidate.isEmpty else { continue }
      if candidate == requested {
        return true
      }
      if !requestedBase.isEmpty && strippingImplicitLatestTag(candidate) == requestedBase {
        return true
      }
    }
    return false
  }

  private static func strippingImplicitLatestTag(_ name: String) -> String {
    let tagComponent: Substring
    if let slash = name.lastIndex(of: "/") {
      tagComponent = name[name.index(after: slash)...]
    } else {
      tagComponent = name[...]
    }
    if tagComponent.hasSuffix(":latest") {
      return String(name.dropLast(":latest".count))
    }
    return name
  }

  public func startSystemHooks() {
    if memoryPressureSource == nil {
      let queue = DispatchQueue(label: "MacDevPilot.local-llm.memory-pressure")
      let source = DispatchSource.makeMemoryPressureSource(
        eventMask: [.warning, .critical], queue: queue)
      source.setEventHandler { [weak self] in
        guard let self else { return }
        Task { await self.handleMemoryPressure() }
      }
      source.resume()
      memoryPressureSource = source
    }
    if terminateObserver == nil {
      let token = NotificationCenter.default.addObserver(
        forName: Notification.Name("NSApplicationWillTerminateNotification"),
        object: nil,
        queue: nil
      ) { [weak self] _ in
        guard let self else { return }
        Task { await self.handleWillTerminate() }
      }
      terminateObserver = ObserverBox(token)
    }
  }

  public func stopSystemHooks() {
    memoryPressureSource?.cancel()
    memoryPressureSource = nil
    terminateObserver = nil
  }

  public func handleMemoryPressure() async {
    await unload()
  }

  public func handleWillTerminate() async {
    await unload()
  }

  public func acquireLease(modelID: String) async throws -> LocalLLMRuntimeLease {
    guard activeLease == nil else {
      throw LocalLLMRuntimeError.busy
    }

    switch state {
    case .starting, .stopping:
      throw LocalLLMRuntimeError.busy
    case .ready(let port, let currentModelID, let backend, _):
      if currentModelID == modelID {
        let healthy =
          backend == .managedLlamaServer
          ? await healthProber.isLlamaServerHealthy(port: port)
          : await healthProber.isOllamaHealthy(port: port)
        if healthy {
          let timestamp = now()
          state = .ready(port: port, modelID: modelID, backend: backend, lastUsedAt: timestamp)
          let lease = try makeLease(port: port, modelID: modelID, backend: backend)
          activeLease = lease
          return lease
        }
      }
      await unload()
    case .unloaded:
      break
    }

    // Try managed llama-server first when binary + model are available.
    if let binary = try? await modelStore.resolveLlamaServerBinary(
      override: binaryOverride, architecture: architecture),
      let installed = try? await modelStore.installedModel(id: modelID)
    {
      let port = try allocatePort()
      state = .starting(port: port, modelID: modelID)
      let args = Self.llamaServerArguments(
        modelPath: installed.modelFileURL.path,
        port: port,
        contextSize: configuration.contextSize,
        architecture: architecture
      )
      let handle: any LocalLLMProcessHandle
      do {
        handle = try spawner.spawn(executableURL: binary.executableURL, arguments: args)
      } catch {
        state = .unloaded
        throw error
      }
      managedProcess = handle

      do {
        try await waitForLlamaServerReady(handle: handle, port: port)
      } catch {
        await terminateManagedProcess(handle)
        managedProcess = nil
        state = .unloaded
        throw error
      }

      let timestamp = now()
      state = .ready(
        port: port, modelID: modelID, backend: .managedLlamaServer, lastUsedAt: timestamp)
      startWatchdog()
      let lease = try makeLease(port: port, modelID: modelID, backend: .managedLlamaServer)
      activeLease = lease
      return lease
    }

    // Optional external Ollama loopback fallback.
    if configuration.enableOllamaFallback,
      await healthProber.isOllamaHealthy(port: configuration.ollamaPort)
    {
      let models = await healthProber.listOllamaModels(port: configuration.ollamaPort)
      guard Self.ollamaModelList(models, contains: modelID) else {
        throw LocalLLMRuntimeError.modelNotInstalled(modelID)
      }
      let port = configuration.ollamaPort
      let timestamp = now()
      state = .ready(port: port, modelID: modelID, backend: .externalOllama, lastUsedAt: timestamp)
      let lease = try makeLease(port: port, modelID: modelID, backend: .externalOllama)
      activeLease = lease
      return lease
    }

    if (try? await modelStore.resolveLlamaServerBinary(
      override: binaryOverride, architecture: architecture)) == nil
    {
      throw LocalLLMRuntimeError.runtimeBinaryNotFound
    }
    throw LocalLLMRuntimeError.modelNotInstalled(modelID)
  }

  public func releaseLease(_ lease: LocalLLMRuntimeLease) throws {
    guard let activeLease, activeLease.id == lease.id else {
      throw LocalLLMRuntimeError.invalidLease
    }
    self.activeLease = nil
    if case .ready(let port, let modelID, let backend, _) = state {
      state = .ready(port: port, modelID: modelID, backend: backend, lastUsedAt: now())
    }
  }

  public func unload() async {
    watchdogTask?.cancel()
    watchdogTask = nil
    activeLease = nil

    if case .unloaded = state {
      return
    }
    state = .stopping
    if let handle = managedProcess {
      await terminateManagedProcess(handle)
      managedProcess = nil
    }
    state = .unloaded
  }

  func evaluateWatchdogTick() async {
    guard activeLease == nil,
      case .ready(_, _, let backend, let lastUsedAt) = state,
      backend == .managedLlamaServer
    else { return }
    let elapsed = now().timeIntervalSince(lastUsedAt)
    let timeoutSeconds =
      Double(configuration.idleTimeout.components.seconds)
      + Double(configuration.idleTimeout.components.attoseconds) / 1e18
    if elapsed >= timeoutSeconds {
      await unload()
    }
  }

  private func startWatchdog() {
    watchdogTask?.cancel()
    let interval = configuration.watchdogInterval
    let sleepFn = sleep
    watchdogTask = Task { [weak self] in
      while !Task.isCancelled {
        do {
          try await sleepFn(interval)
        } catch {
          return
        }
        guard !Task.isCancelled, let self else { return }
        await self.evaluateWatchdogTick()
      }
    }
  }

  private func waitForLlamaServerReady(handle: any LocalLLMProcessHandle, port: UInt16) async throws {
    let deadline = ContinuousClock.now.advanced(by: configuration.startupTimeout)
    while ContinuousClock.now < deadline {
      try Task.checkCancellation()
      if !(await handle.isRunning) {
        let code = await handle.terminationStatus
        throw LocalLLMRuntimeError.processExitedEarly(code)
      }
      if await healthProber.isLlamaServerHealthy(port: port) {
        return
      }
      try await sleep(configuration.healthPollInterval)
    }
    throw LocalLLMRuntimeError.startupTimedOut
  }

  private func terminateManagedProcess(_ handle: any LocalLLMProcessHandle) async {
    guard await handle.isRunning else { return }
    await handle.sendSignal(SIGTERM)
    let deadline = ContinuousClock.now.advanced(by: configuration.terminationGracePeriod)
    while ContinuousClock.now < deadline {
      if !(await handle.isRunning) { return }
      try? await sleep(min(.milliseconds(50), configuration.terminationGracePeriod))
    }
    if await handle.isRunning {
      await handle.sendSignal(SIGKILL)
    }
  }

  private func makeLease(
    port: UInt16,
    modelID: String,
    backend: LocalLLMBackendKind
  ) throws -> LocalLLMRuntimeLease {
    let baseURLString = "http://127.0.0.1:\(port)"
    let profile = try GatewayProfile(
      name: backend == .managedLlamaServer ? "Local llama-server" : "Local Ollama",
      baseURL: baseURLString,
      modelID: modelID,
      credentialReference: "local",
      trustClass: .onDevice,
      streamMode: .enabled,
      endpointRevision: 1
    )
    let normalizedURL = try GatewayURLPolicy.normalizedBaseURL(baseURLString, trustClass: .onDevice)
    let evidence = GatewayEndpointEvidence(
      baseURL: normalizedURL,
      resolvedAddresses: ["127.0.0.1"],
      connectedAddress: "127.0.0.1",
      tlsServerName: nil,
      usedProxy: false,
      endpointRevision: 1,
      addressBindingVerified: true,
      verifiedLocalModelID: modelID,
      forwardingDisabled: true
    )
    return LocalLLMRuntimeLease(
      id: UUID(),
      modelID: modelID,
      backend: backend,
      profile: profile,
      evidence: evidence
    )
  }

  private static func allocateEphemeralLoopbackPort() throws -> UInt16 {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw LocalLLMRuntimeError.healthCheckFailed }
    defer { _ = Darwin.close(fd) }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")

    let bindResult = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else { throw LocalLLMRuntimeError.healthCheckFailed }

    var boundAddr = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &boundAddr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.getsockname(fd, $0, &len)
      }
    }
    guard nameResult == 0 else { throw LocalLLMRuntimeError.healthCheckFailed }
    let port = UInt16(bigEndian: boundAddr.sin_port)
    guard port > 0 else { throw LocalLLMRuntimeError.healthCheckFailed }
    return port
  }
}
