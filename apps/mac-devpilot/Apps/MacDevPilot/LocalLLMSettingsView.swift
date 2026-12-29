import AppKit
import Combine
import DevPilotCore
import SwiftUI
import UniformTypeIdentifiers

struct LocalLLMPreferences: Codable, Equatable, Sendable {
  enum BackendMode: String, Codable, CaseIterable, Sendable {
    case managedLlamaServer
    case externalOllama

    var title: String {
      switch self {
      case .managedLlamaServer: "托管 llama-server（推荐）"
      case .externalOllama: "外部 Ollama (127.0.0.1:11434)"
      }
    }
  }

  var backendMode: BackendMode = .managedLlamaServer
  var enableOllamaFallback: Bool = true
  var activeModelID: String?
  var ollamaModelName: String = "qwen2.5:3b"
  var idleTimeoutSeconds: Int = 300
  var preferLocalBot: Bool = false
  var useChinaMirror: Bool = false

  enum CodingKeys: String, CodingKey {
    case backendMode
    case enableOllamaFallback
    case activeModelID
    case ollamaModelName
    case idleTimeoutSeconds
    case preferLocalBot
    case useChinaMirror
  }

  init() {}

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    backendMode =
      try container.decodeIfPresent(BackendMode.self, forKey: .backendMode) ?? .managedLlamaServer
    enableOllamaFallback =
      try container.decodeIfPresent(Bool.self, forKey: .enableOllamaFallback) ?? true
    activeModelID = try container.decodeIfPresent(String.self, forKey: .activeModelID)
    ollamaModelName =
      try container.decodeIfPresent(String.self, forKey: .ollamaModelName) ?? "qwen2.5:3b"
    idleTimeoutSeconds =
      try container.decodeIfPresent(Int.self, forKey: .idleTimeoutSeconds) ?? 300
    preferLocalBot = try container.decodeIfPresent(Bool.self, forKey: .preferLocalBot) ?? false
    useChinaMirror = try container.decodeIfPresent(Bool.self, forKey: .useChinaMirror) ?? false
  }

  static let idleTimeoutOptions: [(seconds: Int, label: String)] = [
    (60, "60 秒（1 分钟）"),
    (180, "180 秒（3 分钟）"),
    (300, "300 秒（5 分钟 · 默认）"),
    (600, "600 秒（10 分钟）"),
    (1800, "1800 秒（30 分钟）"),
  ]
}

@MainActor
final class LocalLLMPreferencesStore: ObservableObject {
  private static let storageKey = "MacDevPilot.localLLM.preferences.v1"
  private let userDefaults: UserDefaults

  @Published var values: LocalLLMPreferences {
    didSet { save() }
  }

  init(userDefaults: UserDefaults = .standard) {
    self.userDefaults = userDefaults
    if let data = userDefaults.data(forKey: Self.storageKey),
      let decoded = try? JSONDecoder().decode(LocalLLMPreferences.self, from: data)
    {
      self.values = decoded
    } else {
      self.values = LocalLLMPreferences()
    }
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(values) else { return }
    userDefaults.set(data, forKey: Self.storageKey)
  }
}

struct LocalLoopbackCredentials: GatewayCredentialStoring {
  func credential(for key: GatewayCredentialKey) async throws -> String {
    try Task.checkCancellation()
    return "local"
  }
}

private final class LocalLLMDownloadDelegate: NSObject, URLSessionDownloadDelegate,
  @unchecked Sendable
{
  private let destinationURL: URL
  private let onProgress: @Sendable (Int64, Int64) -> Void
  private let onFinish: @Sendable (Result<URL, Error>) -> Void

  init(
    destinationURL: URL,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void,
    onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
  ) {
    self.destinationURL = destinationURL
    self.onProgress = onProgress
    self.onFinish = onFinish
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    onProgress(totalBytesWritten, totalBytesExpectedToWrite)
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    if let http = downloadTask.response as? HTTPURLResponse,
      !(200...299).contains(http.statusCode)
    {
      onFinish(
        .failure(
          NSError(
            domain: "MacDevPilot.LocalLLMDownload",
            code: http.statusCode,
            userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(http.statusCode)）"]
          )))
      return
    }
    do {
      let fm = FileManager.default
      if fm.fileExists(atPath: destinationURL.path) {
        try fm.removeItem(at: destinationURL)
      }
      try fm.moveItem(at: location, to: destinationURL)
      onFinish(.success(destinationURL))
    } catch {
      onFinish(.failure(error))
    }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    if let error {
      onFinish(.failure(error))
    }
  }
}

private final class RuntimeLogCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var buffer = Data()
  private var lastLine: String?

  func append(_ data: Data) -> String? {
    lock.lock()
    defer { lock.unlock() }
    buffer.append(data)
    if let text = String(data: buffer, encoding: .utf8) {
      let lines = text.split(whereSeparator: { $0.isNewline })
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      if let latest = lines.last {
        lastLine = latest
      }
      if buffer.count > 16_384, let lastNL = buffer.lastIndex(of: 0x0A) {
        buffer = Data(buffer[buffer.index(after: lastNL)...])
      }
    }
    return lastLine
  }

  var latestLine: String? {
    lock.lock()
    defer { lock.unlock() }
    return lastLine
  }
}

@MainActor
final class LocalLLMController: ObservableObject {
  @Published private(set) var runtimeState: LocalLLMRuntimeState = .unloaded
  @Published private(set) var binaryInfo: LocalLLMRuntimeBinaryInfo?
  @Published private(set) var brewExecutableURL: URL?
  @Published private(set) var ollamaHealthy: Bool = false
  @Published private(set) var ollamaInstalledModels: [String] = []
  @Published private(set) var installedModels: [LocalLLMInstalledModel] = []
  @Published private(set) var isWorking: Bool = false
  @Published private(set) var isInstallingRuntime: Bool = false
  @Published private(set) var runtimeInstallLog: String?
  @Published private(set) var downloadingModelID: String?
  @Published private(set) var downloadProgress: Double = 0
  @Published private(set) var downloadWrittenBytes: Int64 = 0
  @Published private(set) var downloadExpectedBytes: Int64 = 0
  @Published private(set) var copiedCommandKey: String?
  @Published var statusMessage: String?
  @Published var errorMessage: String?

  let preferencesStore: LocalLLMPreferencesStore
  let modelStore: LocalLLMModelStore?
  private(set) var runtime: LocalLLMRuntime?
  private var preferencesObserver: AnyCancellable?
  private var statePollTask: Task<Void, Never>?
  private var runtimeInstallProcess: Process?
  private var activeDownloadTask: URLSessionDownloadTask?
  private var activeDownloadSession: URLSession?
  private var activeDownloadFinished: Bool = false
  private var copyResetTask: Task<Void, Never>?
  private var lastProgressUpdateUptime: TimeInterval = 0

  init(preferencesStore: LocalLLMPreferencesStore = LocalLLMPreferencesStore()) {
    self.preferencesStore = preferencesStore
    self.modelStore = try? LocalLLMModelStore()
    rebuildRuntime()
    preferencesObserver = preferencesStore.$values.sink { [weak self] _ in
      self?.objectWillChange.send()
    }
    Task { [weak self] in
      await self?.refreshAll()
    }
  }

  var preferences: LocalLLMPreferences {
    get { preferencesStore.values }
    set { preferencesStore.values = newValue }
  }

  var activeInstalledModel: LocalLLMInstalledModel? {
    if let id = preferences.activeModelID,
      let match = installedModels.first(where: { $0.id == id })
    {
      return match
    }
    return installedModels.first
  }

  var effectiveModelID: String? {
    switch preferences.backendMode {
    case .externalOllama:
      let trimmed = preferences.ollamaModelName.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? "qwen2.5:3b" : trimmed
    case .managedLlamaServer:
      if let active = activeInstalledModel {
        return active.id
      }
      if preferences.enableOllamaFallback && ollamaHealthy && !ollamaInstalledModels.isEmpty {
        let trimmed = preferences.ollamaModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "qwen2.5:3b" : trimmed
      }
      return nil
    }
  }

  var activeModelDisplayName: String {
    switch preferences.backendMode {
    case .externalOllama:
      return effectiveModelID ?? "Ollama"
    case .managedLlamaServer:
      if let active = activeInstalledModel {
        return active.manifest.displayName
      }
      if preferences.enableOllamaFallback && ollamaHealthy && !ollamaInstalledModels.isEmpty {
        return "Ollama · \(effectiveModelID ?? "qwen2.5:3b")"
      }
      return "未选择模型"
    }
  }

  var isAvailableForInference: Bool {
    switch preferences.backendMode {
    case .externalOllama:
      return ollamaHealthy && !ollamaInstalledModels.isEmpty && !(effectiveModelID ?? "").isEmpty
    case .managedLlamaServer:
      if binaryInfo != nil && activeInstalledModel != nil {
        return true
      }
      return preferences.enableOllamaFallback && ollamaHealthy && !ollamaInstalledModels.isEmpty
        && !(effectiveModelID ?? "").isEmpty
    }
  }

  var unavailableReason: String? {
    if isAvailableForInference { return nil }
    let emptyOllamaMessage =
      "Ollama 已运行但尚未拉取任何模型。请前往「设置 → 本机大模型」一键安装 llama-server 并下载模型，或执行 ollama pull qwen2.5:3b。"
    switch preferences.backendMode {
    case .externalOllama:
      if ollamaHealthy && ollamaInstalledModels.isEmpty {
        return emptyOllamaMessage
      }
      return "未检测到本机 Ollama 服务 (127.0.0.1:11434)，请先启动 Ollama 或切换到托管 llama-server。"
    case .managedLlamaServer:
      if preferences.enableOllamaFallback && ollamaHealthy && ollamaInstalledModels.isEmpty {
        return emptyOllamaMessage
      }
      if binaryInfo == nil && installedModels.isEmpty {
        return "请在「设置 → 本机大模型」导入 llama-server 并添加 .gguf 模型（或启动本机 Ollama）。"
      }
      if binaryInfo == nil {
        return "未检测到 llama-server 可执行文件，请在「设置 → 本机大模型」导入或通过 Homebrew 安装 llama.cpp。"
      }
      return "尚未安装任何 .gguf 模型，请在「设置 → 本机大模型」导入模型。"
    }
  }

  private func rebuildRuntime() {
    guard let modelStore else {
      runtime = nil
      return
    }
    let prefs = preferences
    let config = LocalLLMRuntimeConfiguration(
      idleTimeout: .seconds(max(1, prefs.idleTimeoutSeconds)),
      ollamaPort: 11_434,
      enableOllamaFallback: prefs.backendMode == .externalOllama || prefs.enableOllamaFallback
    )
    let binaryOverride: URL? =
      prefs.backendMode == .externalOllama
      ? URL(fileURLWithPath: "/nonexistent/devpilot-disabled-llama-server")
      : nil
    let nextRuntime = LocalLLMRuntime(
      modelStore: modelStore,
      configuration: config,
      binaryOverride: binaryOverride
    )
    runtime = nextRuntime
    Task {
      await nextRuntime.startSystemHooks()
      await refreshRuntimeState()
    }
  }

  func refreshAll() async {
    brewExecutableURL = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
      .first { FileManager.default.isExecutableFile(atPath: $0) }
      .map { URL(fileURLWithPath: $0) }
    if let modelStore {
      installedModels = (try? await modelStore.listInstalledModels()) ?? []
      binaryInfo = try? await modelStore.resolveLlamaServerBinary()
      if preferences.activeModelID == nil, let first = installedModels.first {
        preferences.activeModelID = first.id
      }
    } else {
      installedModels = []
      binaryInfo = nil
    }
    let prober = LoopbackLocalLLMHealthProber()
    ollamaHealthy = await prober.isOllamaHealthy(port: 11_434)
    if ollamaHealthy {
      let models = await prober.listOllamaModels(port: 11_434)
      if !models.isEmpty && !models.contains(preferences.ollamaModelName) {
        preferences.ollamaModelName = models[0]
      }
      ollamaInstalledModels = models
    } else {
      ollamaInstalledModels = []
    }
    await refreshRuntimeState()
  }

  func refreshRuntimeState() async {
    guard let runtime else {
      runtimeState = .unloaded
      return
    }
    runtimeState = await runtime.currentState()
  }

  func setBackendMode(_ mode: LocalLLMPreferences.BackendMode) async {
    guard preferences.backendMode != mode else { return }
    await unloadModel()
    preferences.backendMode = mode
    rebuildRuntime()
    await refreshAll()
  }

  func setEnableOllamaFallback(_ enabled: Bool) async {
    guard preferences.enableOllamaFallback != enabled else { return }
    await unloadModel()
    preferences.enableOllamaFallback = enabled
    rebuildRuntime()
    await refreshAll()
  }

  func setIdleTimeoutSeconds(_ seconds: Int) async {
    guard preferences.idleTimeoutSeconds != seconds else { return }
    await unloadModel()
    preferences.idleTimeoutSeconds = seconds
    rebuildRuntime()
    statusMessage = "已更新空闲自动卸载时间：\(seconds) 秒"
    errorMessage = nil
  }

  func selectActiveModel(id: String) async {
    if case .ready(_, let currentID, _, _) = runtimeState, currentID != id {
      await unloadModel()
    }
    preferences.activeModelID = id
    statusMessage = "已切换活动模型。"
    errorMessage = nil
  }

  func unloadModel() async {
    guard let runtime else {
      runtimeState = .unloaded
      return
    }
    runtimeState = .stopping
    await runtime.unload()
    await refreshRuntimeState()
    statusMessage = "模型已卸载。"
    errorMessage = nil
  }

  func shutdown() {
    statePollTask?.cancel()
    statePollTask = nil
    copyResetTask?.cancel()
    copyResetTask = nil
    cancelRuntimeInstall()
    cancelModelDownload()
    let activeRuntime = runtime
    Task {
      await activeRuntime?.handleWillTerminate()
    }
  }

  func copyText(_ text: String, key: String, feedback: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    copiedCommandKey = key
    statusMessage = feedback
    errorMessage = nil
    copyResetTask?.cancel()
    copyResetTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(2))
      guard let self, !Task.isCancelled, self.copiedCommandKey == key else { return }
      self.copiedCommandKey = nil
    }
  }

  func installLlamaServerViaHomebrew() async {
    guard !isInstallingRuntime else { return }
    guard let brewURL = brewExecutableURL else {
      errorMessage = "未检测到 Homebrew，请先复制下方安装命令在终端执行，或手动导入 llama-server 二进制文件。"
      return
    }
    isInstallingRuntime = true
    runtimeInstallLog = "正在启动 brew install llama.cpp…"
    statusMessage = nil
    errorMessage = nil

    let pipe = Pipe()
    let process = Process()
    process.executableURL = brewURL
    process.arguments = ["install", "llama.cpp"]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
    env["NONINTERACTIVE"] = "1"
    process.environment = env
    process.standardOutput = pipe
    process.standardError = pipe
    runtimeInstallProcess = process

    let collector = RuntimeLogCollector()
    pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      guard !data.isEmpty else { return }
      if let line = collector.append(data) {
        Task { @MainActor [weak self] in
          self?.runtimeInstallLog = line
        }
      }
    }

    let exitCode: Int32 = await withCheckedContinuation { continuation in
      process.terminationHandler = { finished in
        pipe.fileHandleForReading.readabilityHandler = nil
        continuation.resume(returning: finished.terminationStatus)
      }
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        do {
          try process.run()
        } catch {
          pipe.fileHandleForReading.readabilityHandler = nil
          Task { @MainActor [weak self] in
            self?.runtimeInstallLog = error.localizedDescription
          }
          continuation.resume(returning: -1)
        }
      }
    }

    let wasCancelled = runtimeInstallProcess == nil
    runtimeInstallProcess = nil
    isInstallingRuntime = false

    if wasCancelled {
      runtimeInstallLog = nil
      statusMessage = "已取消 llama-server 安装。"
      return
    }

    await refreshAll()
    if exitCode == 0 && binaryInfo != nil {
      runtimeInstallLog = nil
      statusMessage = "已通过 Homebrew 安装 llama-server 并检测就绪。"
      errorMessage = nil
    } else if exitCode == 0 {
      runtimeInstallLog = nil
      statusMessage = "brew install llama.cpp 已完成，若未自动识别请点击「重新检测」或手动导入二进制文件。"
    } else {
      let detail = collector.latestLine.map { "（\($0)）" } ?? ""
      errorMessage = "安装 llama-server 失败（退出码 \(exitCode)）\(detail)"
    }
  }

  func cancelRuntimeInstall() {
    guard let process = runtimeInstallProcess else { return }
    runtimeInstallProcess = nil
    if process.isRunning {
      process.terminate()
    }
    isInstallingRuntime = false
    runtimeInstallLog = nil
  }

  func downloadAndInstallCatalogModel(_ entry: LocalLLMCatalogEntry) {
    guard downloadingModelID == nil, !isWorking else { return }
    guard let url = entry.resolvedDownloadURL(useMirror: preferences.useChinaMirror) else {
      errorMessage = "该模型缺少下载链接。"
      return
    }
    guard modelStore != nil else {
      errorMessage = "无法访问模型存储目录。"
      return
    }

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-llm-\(entry.id)-\(UUID().uuidString).gguf")

    downloadingModelID = entry.id
    downloadProgress = 0
    downloadWrittenBytes = 0
    downloadExpectedBytes = Int64(entry.expectedSizeBytes)
    activeDownloadFinished = false
    lastProgressUpdateUptime = 0
    statusMessage = nil
    errorMessage = nil

    let delegate = LocalLLMDownloadDelegate(
      destinationURL: tempURL,
      onProgress: { [weak self] written, expected in
        Task { @MainActor [weak self] in
          guard let self, self.downloadingModelID == entry.id else { return }
          let now = ProcessInfo.processInfo.systemUptime
          let effectiveExpected = expected > 0 ? expected : Int64(entry.expectedSizeBytes)
          if written < effectiveExpected && now - self.lastProgressUpdateUptime < 0.12 {
            return
          }
          self.lastProgressUpdateUptime = now
          self.downloadWrittenBytes = written
          self.downloadExpectedBytes = effectiveExpected
          if effectiveExpected > 0 {
            self.downloadProgress = min(1.0, max(0.0, Double(written) / Double(effectiveExpected)))
          }
        }
      },
      onFinish: { [weak self] result in
        Task { @MainActor [weak self] in
          await self?.finishModelDownload(entry: entry, result: result, tempURL: tempURL)
        }
      }
    )

    let config = URLSessionConfiguration.default
    config.waitsForConnectivity = false
    config.timeoutIntervalForRequest = 60
    config.timeoutIntervalForResource = 3600
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    let task = session.downloadTask(with: url)
    activeDownloadSession = session
    activeDownloadTask = task
    task.resume()
  }

  private func finishModelDownload(
    entry: LocalLLMCatalogEntry,
    result: Result<URL, Error>,
    tempURL: URL
  ) async {
    guard !activeDownloadFinished else { return }
    activeDownloadFinished = true
    activeDownloadTask = nil
    activeDownloadSession?.finishTasksAndInvalidate()
    activeDownloadSession = nil

    defer {
      try? FileManager.default.removeItem(at: tempURL)
      downloadingModelID = nil
      downloadProgress = 0
      downloadWrittenBytes = 0
      downloadExpectedBytes = 0
    }

    switch result {
    case .failure(let error):
      let nsError = error as NSError
      if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
        statusMessage = "已取消模型下载。"
      } else {
        errorMessage = "下载 \(entry.displayName) 失败：\(error.localizedDescription)。可切换「国内镜像」或复制 curl 命令手动下载。"
      }
    case .success(let downloadedURL):
      await importCatalogModel(entry, from: downloadedURL)
    }
  }

  func cancelModelDownload() {
    guard downloadingModelID != nil || activeDownloadTask != nil else { return }
    activeDownloadFinished = true
    activeDownloadTask?.cancel()
    activeDownloadTask = nil
    activeDownloadSession?.invalidateAndCancel()
    activeDownloadSession = nil
    downloadingModelID = nil
    downloadProgress = 0
    downloadWrittenBytes = 0
    downloadExpectedBytes = 0
    statusMessage = "已取消模型下载。"
  }

  func acquireLease() async throws -> LocalLLMRuntimeLease {
    guard let runtime else {
      throw LocalLLMRuntimeError.runtimeBinaryNotFound
    }
    guard let modelID = effectiveModelID, !modelID.isEmpty else {
      throw LocalLLMRuntimeError.modelNotInstalled("none")
    }
    if case .unloaded = runtimeState {
      runtimeState = .starting(port: 0, modelID: modelID)
    }
    do {
      let lease = try await runtime.acquireLease(modelID: modelID)
      await refreshRuntimeState()
      return lease
    } catch {
      await refreshRuntimeState()
      throw error
    }
  }

  func releaseLease(_ lease: LocalLLMRuntimeLease) async {
    guard let runtime else { return }
    try? await runtime.releaseLease(lease)
    await refreshRuntimeState()
  }

  // MARK: - Binary & Model Management

  func chooseAndImportLlamaServerBinary() {
    let panel = NSOpenPanel()
    panel.title = "选择 llama-server 可执行文件"
    panel.message = "请选择本机编译或下载的 llama-server 二进制文件，将复制到应用数据目录。"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.begin { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      Task { @MainActor [weak self] in
        await self?.importLlamaServerBinary(from: url)
      }
    }
  }

  func importLlamaServerBinary(from sourceURL: URL) async {
    guard let modelStore else {
      errorMessage = "无法访问模型存储目录。"
      return
    }
    isWorking = true
    statusMessage = nil
    errorMessage = nil
    defer { isWorking = false }

    do {
      let resolved = sourceURL.resolvingSymlinksInPath().standardizedFileURL
      try await modelStore.ensureDirectories()
      let destination = modelStore.managedLlamaServerURL
      let fm = FileManager.default
      if fm.fileExists(atPath: destination.path) {
        try fm.removeItem(at: destination)
      }
      try fm.copyItem(at: resolved, to: destination)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
      let info = try await modelStore.resolveLlamaServerBinary()
      binaryInfo = info
      statusMessage = "已导入 llama-server：\(info.executableURL.lastPathComponent)"
    } catch {
      errorMessage = "导入 llama-server 失败：\(error.localizedDescription)"
    }
  }

  func chooseAndImportCatalogModel(_ entry: LocalLLMCatalogEntry) {
    let panel = NSOpenPanel()
    panel.title = "导入 \(entry.displayName)"
    panel.message = "请选择对应的 .gguf 模型文件，导入时将强制校验 SHA-256。"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if let ggufType = UTType(filenameExtension: "gguf") {
      panel.allowedContentTypes = [ggufType]
    }
    panel.begin { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      Task { @MainActor [weak self] in
        await self?.importCatalogModel(entry, from: url)
      }
    }
  }

  func importCatalogModel(_ entry: LocalLLMCatalogEntry, from url: URL) async {
    guard let modelStore else {
      errorMessage = "无法访问模型存储目录。"
      return
    }
    isWorking = true
    statusMessage = nil
    errorMessage = nil
    defer { isWorking = false }

    do {
      let installed = try await modelStore.importLocalGGUF(
        from: url,
        id: entry.id,
        displayName: entry.displayName,
        quantization: entry.quantization,
        contextLength: entry.contextLength,
        minimumRAMGiB: entry.minimumRAMGiB,
        expectedSHA256: entry.expectedSHA256,
        source: .catalog(id: entry.id),
        overwrite: true
      )
      await refreshAll()
      if preferences.activeModelID == nil {
        preferences.activeModelID = installed.id
      }
      statusMessage = "已完成 SHA-256 校验并导入：\(installed.manifest.displayName)"
    } catch {
      errorMessage = Self.storeErrorMessage(error)
    }
  }

  func chooseAndImportCustomGGUF(expectedSHA256: String?) {
    let panel = NSOpenPanel()
    panel.title = "导入本地 .gguf 模型"
    panel.message = "选择本机 .gguf 模型文件。若填写 SHA-256 将同步执行完整性校验。"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if let ggufType = UTType(filenameExtension: "gguf") {
      panel.allowedContentTypes = [ggufType]
    }
    panel.begin { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      Task { @MainActor [weak self] in
        await self?.importCustomGGUF(from: url, expectedSHA256: expectedSHA256)
      }
    }
  }

  func importCustomGGUF(from url: URL, expectedSHA256: String?) async {
    guard let modelStore else {
      errorMessage = "无法访问模型存储目录。"
      return
    }
    isWorking = true
    statusMessage = nil
    errorMessage = nil
    defer { isWorking = false }

    let baseName = url.deletingPathExtension().lastPathComponent
    let sanitizedID = Self.sanitizeModelID(baseName)
    let trimmedSHA = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines)
    let shaToCheck = (trimmedSHA?.isEmpty == false) ? trimmedSHA : nil

    do {
      let installed = try await modelStore.importLocalGGUF(
        from: url,
        id: sanitizedID,
        displayName: baseName,
        quantization: "GGUF",
        contextLength: 8_192,
        minimumRAMGiB: 4,
        expectedSHA256: shaToCheck,
        source: .localImport,
        overwrite: true
      )
      await refreshAll()
      if preferences.activeModelID == nil {
        preferences.activeModelID = installed.id
      }
      statusMessage =
        "已导入模型 \(installed.manifest.displayName)（SHA-256: \(String(installed.manifest.sha256.prefix(12)))…）"
    } catch {
      errorMessage = Self.storeErrorMessage(error)
    }
  }

  func verifyModel(id: String) async {
    guard let modelStore else { return }
    isWorking = true
    statusMessage = nil
    errorMessage = nil
    defer { isWorking = false }

    do {
      let verified = try await modelStore.verifyModel(id: id)
      statusMessage =
        "SHA-256 校验通过：\(verified.manifest.displayName) (\(String(verified.manifest.sha256.prefix(12)))…)"
    } catch {
      errorMessage = Self.storeErrorMessage(error)
    }
  }

  func deleteModel(id: String) async {
    guard let modelStore else { return }
    if case .ready(_, let currentID, _, _) = runtimeState, currentID == id {
      await unloadModel()
    }
    do {
      try await modelStore.deleteModel(id: id)
      if preferences.activeModelID == id {
        preferences.activeModelID = nil
      }
      await refreshAll()
      statusMessage = "已删除模型 \(id)。"
      errorMessage = nil
    } catch {
      errorMessage = Self.storeErrorMessage(error)
    }
  }

  func makeClipboardOrganizingInference() -> any ClipboardOrganizingInference {
    LocalLLMClipboardOrganizingInference(controller: self)
  }

  static func runtimeErrorMessage(_ error: Error) -> String {
    switch error {
    case LocalInferenceGuardError.secretDetected:
      return "L0 安全检查拦截：检测到疑似密钥或敏感凭证，已阻止发送给模型。"
    case LocalInferenceGuardError.promptTooLarge:
      return "输入超过 16 KiB 上限，请缩短内容。"
    case LocalInferenceGuardError.scanPayloadTooLarge:
      return "扫描内容超过 64 KiB 上限。"
    case LocalInferenceGuardError.nulByteRejected:
      return "输入包含非法 NUL 字符。"
    case LocalInferenceGuardError.emptyInput:
      return "请输入有效的提示词。"
    case LocalLLMRuntimeError.busy:
      return "本机推理引擎正忙，请稍后重试。"
    case LocalLLMRuntimeError.runtimeBinaryNotFound:
      return "未找到 llama-server 二进制文件，请在「设置 → 本机大模型」导入或通过 Homebrew 安装。"
    case LocalLLMRuntimeError.modelNotInstalled:
      return "尚未安装活动模型，请在「设置 → 本机大模型」导入 .gguf 模型。"
    case LocalLLMRuntimeError.startupTimedOut:
      return "llama-server 启动超时，请检查模型文件或本机内存。"
    case LocalLLMRuntimeError.processExitedEarly(let code):
      return "llama-server 提前退出（退出码 \(code)）。"
    case LocalLLMRuntimeError.healthCheckFailed:
      return "本机模型健康检查失败。"
    case let chatError as GatewayChatError:
      switch chatError {
      case .unsupportedStatus(404):
        return "所选本机模型不存在或尚未拉取。请在终端执行 ollama pull 拉取模型，或在「设置 → 本机大模型」切换到已安装的模型。"
      case .unsupportedStatus(let code):
        return "本机模型服务返回了不支持的 HTTP 状态码（\(code)）。"
      case .invalidMessage:
        return "发送给本机模型的消息格式无效。"
      case .invalidRequest:
        return "本机模型请求参数无效，请检查模型名称与服务配置。"
      case .requestTooLarge:
        return "请求内容过大，请缩短输入后重试。"
      case .unauthorized:
        return "本机模型服务拒绝了请求（未授权）。"
      case .rateLimited:
        return "本机模型服务触发了限流，请稍后重试。"
      case .serverFailure:
        return "本机模型服务内部错误，请检查 Ollama 或 llama-server 状态。"
      case .redirectRejected:
        return "已拒绝本机模型服务的异常重定向响应。"
      case .invalidResponse:
        return "本机模型服务返回了无法解析的响应。"
      case .protocolFailure:
        return "本机模型通信协议异常，请确认服务兼容 OpenAI 接口。"
      case .streamMissingDone:
        return "本机模型流式响应意外中断。"
      case .responseTooLarge:
        return "本机模型返回内容超过大小上限。"
      case .timedOut:
        return "本机模型推理超时，请稍后重试或换用更小的模型。"
      case .cancelled:
        return "已取消本机模型请求。"
      case .busy:
        return "本机推理引擎正忙，请稍后重试。"
      case .blockedSensitiveOrigin:
        return "安全策略已阻止向当前端点发送敏感来源数据。"
      case .endpointNotVerified:
        return "本机模型端点未通过回环地址校验，已拒绝发送请求。"
      }
    default:
      return "本机推理失败：\(error.localizedDescription)"
    }
  }

  private static func storeErrorMessage(_ error: Error) -> String {
    switch error {
    case LocalLLMModelStoreError.invalidModelFile:
      return "无效的 .gguf 模型文件（文件头不是 GGUF 或路径不可用）。"
    case LocalLLMModelStoreError.invalidChecksumFormat:
      return "SHA-256 格式无效，请输入 64 位十六进制摘要。"
    case LocalLLMModelStoreError.checksumMismatch(let expected, let actual):
      return "SHA-256 校验失败：期望 \(expected.prefix(12))…，实际 \(actual.prefix(12))…。"
    case LocalLLMModelStoreError.modelNotFound(let id):
      return "未找到模型 \(id)。"
    case LocalLLMModelStoreError.unsafeStorage:
      return "模型存储目录权限不安全。"
    default:
      return "模型操作失败：\(error.localizedDescription)"
    }
  }

  private static func sanitizeModelID(_ raw: String) -> String {
    let allowed = raw.unicodeScalars.map { scalar -> Character in
      let v = scalar.value
      if v == 45 || v == 46 || v == 95 || (48...57).contains(v) || (65...90).contains(v)
        || (97...122).contains(v)
      {
        return Character(scalar)
      }
      return "-"
    }
    let collapsed = String(allowed)
      .replacingOccurrences(of: "..", with: "-")
      .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    let limited = String(collapsed.prefix(96))
    return limited.isEmpty ? "local-model" : limited
  }
}

private struct LocalLLMClipboardOrganizingInference: ClipboardOrganizingInference {
  let controller: LocalLLMController

  func completeJSON(systemPrompt: String, userPrompt: String) async throws -> String {
    let guarded = try LocalInferenceGuard.validateInput(
      LocalInferenceInput(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        origins: [.clipboardFiltered]
      ),
      targetTrustClass: .onDevice
    )

    let lease = try await controller.acquireLease()
    defer {
      Task { @MainActor in
        await controller.releaseLease(lease)
      }
    }

    let transport = LoopbackLocalGatewayTransport(evidence: lease.evidence)
    let client = OpenAICompatibleGateway(
      transport: transport,
      credentials: LocalLoopbackCredentials()
    )
    let response = try await client.complete(
      profile: lease.profile,
      messages: guarded.messages,
      origin: .clipboardFiltered,
      endpointEvidence: lease.evidence
    )
    return LocalInferenceGuard.sanitizeOutput(response.content)
  }
}

// MARK: - Settings View

struct LocalLLMSettingsView: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var controller: LocalLLMController
  @State private var customSHA256Input: String = ""

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      headerRow
      backendAndLifecycleSection
      installedModelsSection
      recommendedCatalogSection
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .task { await controller.refreshAll() }
    .accessibilityIdentifier("devpilot.settings.localLLM")
  }

  private var headerRow: some View {
    HStack(alignment: .top, spacing: 16) {
      DevPilotSettingsTitle(
        title: "本机大模型",
        subtitle: "通过托管 llama-server 或本机 Ollama (127.0.0.1) 进行离线 @bot 与剪贴板智能整理。",
        symbol: "cpu"
      )
      Spacer(minLength: 12)
      runtimeStatusBadge
    }
  }

  private var runtimeStatusBadge: some View {
    let (label, color, icon): (String, Color, String) = {
      switch controller.runtimeState {
      case .unloaded:
        return ("未加载", palette.muted, "circle")
      case .starting(let port, _):
        return (port > 0 ? "启动中 (:\(port))" : "启动中…", palette.accent, "hourglass")
      case .ready(let port, _, let backend, _):
        let name = backend == .managedLlamaServer ? "llama-server" : "Ollama"
        return ("就绪 · \(name) (:\(port))", palette.success, "checkmark.circle.fill")
      case .stopping:
        return ("正在卸载", palette.warning, "stop.circle")
      }
    }()

    return DevPilotStatusBadge(text: label, systemImage: icon, color: color)
      .accessibilityIdentifier("devpilot.localLLM.runtimeBadge")
  }

  private var backendAndLifecycleSection: some View {
    DevPilotSettingsSection(title: "推理后端与生命周期") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          DevPilotSettingsRow(
            title: "后端模式",
            subtitle: "仅允许本机进程或 127.0.0.1 回环接口，不转发到公网。",
            symbol: "server.rack"
          ) {
            Picker(
              "后端模式",
              selection: Binding(
                get: { controller.preferences.backendMode },
                set: { mode in Task { await controller.setBackendMode(mode) } }
              )
            ) {
              ForEach(LocalLLMPreferences.BackendMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 220)
            .accessibilityIdentifier("devpilot.localLLM.backendMode")
          }

          DevPilotSettingsDivider()

          if controller.preferences.backendMode == .managedLlamaServer {
            managedBinaryRow
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: "Ollama 回环回退",
              subtitle: "当托管 llama-server 或模型不可用时，尝试连接 127.0.0.1:11434。",
              symbol: "arrow.triangle.branch"
            ) {
              Toggle(
                "Ollama 回环回退",
                isOn: Binding(
                  get: { controller.preferences.enableOllamaFallback },
                  set: { enabled in Task { await controller.setEnableOllamaFallback(enabled) } }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()
              .tint(palette.primary)
            }
            DevPilotSettingsDivider()
          }

          if controller.preferences.backendMode == .externalOllama
            || controller.preferences.enableOllamaFallback
          {
            ollamaRow
            DevPilotSettingsDivider()
          }

          DevPilotSettingsRow(
            title: "空闲自动卸载",
            subtitle: "无请求超过该时长后自动向 llama-server 发送 SIGTERM 释放内存。",
            symbol: "timer"
          ) {
            HStack(spacing: 10) {
              Picker(
                "空闲自动卸载",
                selection: Binding(
                  get: { controller.preferences.idleTimeoutSeconds },
                  set: { seconds in Task { await controller.setIdleTimeoutSeconds(seconds) } }
                )
              ) {
                ForEach(LocalLLMPreferences.idleTimeoutOptions, id: \.seconds) { option in
                  Text(option.label).tag(option.seconds)
                }
              }
              .pickerStyle(.menu)
              .labelsHidden()
              .frame(width: DevPilotMetrics.pickerWidth)
              .accessibilityIdentifier("devpilot.localLLM.idleTimeout")

              Button("卸载模型") {
                Task { await controller.unloadModel() }
              }
              .buttonStyle(DevPilotButtonStyle())
              .disabled(
                controller.runtimeState == .unloaded || controller.runtimeState == .stopping
                  || controller.isWorking
              )
              .accessibilityIdentifier("devpilot.localLLM.unload")
            }
          }

          DevPilotSettingsDivider()

          DevPilotSettingsRow(
            title: "@bot 优先使用本机大模型",
            subtitle: "未配置远程 AI 网关时默认使用本机模型；开启后即使已配置网关也优先走本机推理。",
            symbol: "sparkles"
          ) {
            Toggle(
              "@bot 优先使用本机大模型",
              isOn: Binding(
                get: { controller.preferences.preferLocalBot },
                set: { controller.preferences.preferLocalBot = $0 }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
          }

          if let status = controller.statusMessage {
            DevPilotSettingsDivider()
            Label(status, systemImage: "checkmark.circle")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.success)
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          }
          if let error = controller.errorMessage {
            DevPilotSettingsDivider()
            Label(error, systemImage: "exclamationmark.triangle")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.warning)
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          }
        }
      }
    }
  }

  private func commandStrip(command: String, copyKey: String, feedback: String) -> some View {
    let isCopied = controller.copiedCommandKey == copyKey
    return HStack(spacing: 10) {
      Image(systemName: "terminal")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      Text(command)
        .font(DevPilotTypography.mono)
        .foregroundStyle(palette.text)
        .textSelection(.enabled)
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        controller.copyText(command, key: copyKey, feedback: feedback)
      } label: {
        Label(isCopied ? "已复制" : "复制命令", systemImage: isCopied ? "checkmark" : "doc.on.doc")
      }
      .buttonStyle(DevPilotButtonStyle())
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private var managedBinaryRow: some View {
    VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsRow(
        title: "llama-server 运行时",
        subtitle: controller.binaryInfo.map {
          $0.source == .managedUserData ? "应用托管目录" : "系统 / Homebrew 检测"
        } ?? (controller.brewExecutableURL != nil
          ? "未安装。可直接点击「一键安装」，或复制下方命令到终端执行。"
          : "未检测到 llama-server 和 Homebrew，可复制命令或手动导入二进制文件。"),
        symbol: "terminal",
        badge: controller.binaryInfo == nil
          ? DevPilotStatusBadge(
            text: "未安装", systemImage: "exclamationmark.triangle", color: palette.warning)
          : DevPilotStatusBadge(
            text: "已就绪", systemImage: "checkmark.circle.fill", color: palette.success)
      ) {
        HStack(spacing: 8) {
          if controller.isInstallingRuntime {
            Button("取消安装") {
              controller.cancelRuntimeInstall()
            }
            .buttonStyle(DevPilotButtonStyle())
          } else {
            if controller.brewExecutableURL != nil && controller.binaryInfo == nil {
              Button("一键安装") {
                Task { await controller.installLlamaServerViaHomebrew() }
              }
              .buttonStyle(DevPilotButtonStyle(prominent: true))
              .disabled(controller.isWorking)
              .accessibilityIdentifier("devpilot.localLLM.installRuntime")
            }

            Button("重新检测") {
              Task { await controller.refreshAll() }
            }
            .buttonStyle(DevPilotButtonStyle())
            .disabled(controller.isWorking)

            Button("导入二进制…") {
              controller.chooseAndImportLlamaServerBinary()
            }
            .buttonStyle(DevPilotButtonStyle())
            .disabled(controller.isWorking)
            .accessibilityIdentifier("devpilot.localLLM.importBinary")
          }
        }
      }

      if controller.isInstallingRuntime {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
          Text(controller.runtimeInstallLog ?? "正在执行 brew install llama.cpp…")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.sub)
            .lineLimit(2)
            .textSelection(.enabled)
        }
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, 10)
      }

      if let info = controller.binaryInfo {
        commandStrip(
          command: info.executableURL.path,
          copyKey: "llama-path",
          feedback: "已复制 llama-server 路径。"
        )
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      } else {
        let installCmd =
          controller.brewExecutableURL != nil
          ? "brew install llama.cpp"
          : "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\" && brew install llama.cpp"
        commandStrip(
          command: installCmd,
          copyKey: "brew-llama",
          feedback: "已复制安装命令，可粘贴到终端执行。"
        )
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      }
    }
  }

  private var ollamaRow: some View {
    let badge: DevPilotStatusBadge = {
      if controller.ollamaHealthy && !controller.ollamaInstalledModels.isEmpty {
        return DevPilotStatusBadge(
          text: "已连接 · \(controller.ollamaInstalledModels.count) 个模型",
          systemImage: "checkmark.circle.fill",
          color: palette.success
        )
      }
      if controller.ollamaHealthy {
        return DevPilotStatusBadge(
          text: "已连接 · 无模型",
          systemImage: "exclamationmark.triangle",
          color: palette.warning
        )
      }
      return DevPilotStatusBadge(
        text: "未检测到",
        systemImage: "exclamationmark.circle",
        color: palette.muted
      )
    }()

    return VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsRow(
        title: "Ollama 回环 (127.0.0.1:11434)",
        subtitle: "仅允许本机 127.0.0.1:11434，不发起外部网络请求。",
        symbol: "network",
        badge: badge
      ) {
        HStack(spacing: 10) {
          if !controller.ollamaInstalledModels.isEmpty {
            Picker(
              "Ollama 模型",
              selection: Binding(
                get: { controller.preferences.ollamaModelName },
                set: { controller.preferences.ollamaModelName = $0 }
              )
            ) {
              ForEach(controller.ollamaInstalledModels, id: \.self) { model in
                Text(model).tag(model)
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 180)
          } else {
            TextField(
              "Ollama 模型名",
              text: Binding(
                get: { controller.preferences.ollamaModelName },
                set: { controller.preferences.ollamaModelName = $0 }
              )
            )
            .textFieldStyle(.roundedBorder)
            .font(DevPilotTypography.mono)
            .frame(width: 160)
          }
          Button("检测连接") {
            Task { await controller.refreshAll() }
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(controller.isWorking)
        }
      }

      if !controller.ollamaHealthy || controller.ollamaInstalledModels.isEmpty {
        let modelName = controller.preferences.ollamaModelName
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = modelName.isEmpty ? "qwen2.5:3b" : modelName
        commandStrip(
          command: "ollama pull \(effectiveName)",
          copyKey: "ollama-pull",
          feedback: "已复制 Ollama 模型拉取命令。"
        )
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      }
    }
  }

  private var installedModelsSection: some View {
    DevPilotSettingsSection(title: "已安装模型") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          if controller.installedModels.isEmpty {
            HStack {
              Text("尚未导入任何 .gguf 模型。")
                .font(DevPilotTypography.body)
                .foregroundStyle(palette.sub)
              Spacer()
            }
            .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
            .frame(minHeight: DevPilotMetrics.rowMinHeight)
          } else {
            ForEach(Array(controller.installedModels.enumerated()), id: \.element.id) {
              index, model in
              if index > 0 { DevPilotSettingsDivider() }
              installedModelRow(model)
            }
          }

          DevPilotSettingsDivider()

          HStack(spacing: 10) {
            TextField("可选：期望 SHA-256（64 位十六进制）", text: $customSHA256Input)
              .textFieldStyle(.roundedBorder)
              .font(DevPilotTypography.mono)
            Button("导入本地 .gguf…") {
              controller.chooseAndImportCustomGGUF(expectedSHA256: customSHA256Input)
            }
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .disabled(controller.isWorking)
            .accessibilityIdentifier("devpilot.localLLM.importGGUF")
          }
          .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          .frame(minHeight: DevPilotMetrics.rowMinHeight)
        }
      }
    }
  }

  private func installedModelRow(_ model: LocalLLMInstalledModel) -> some View {
    let isActive = controller.activeInstalledModel?.id == model.id
    return HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Button {
        Task { await controller.selectActiveModel(id: model.id) }
      } label: {
        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isActive ? palette.accent : palette.muted)
          .font(.system(size: 16, weight: .medium))
          .frame(width: 20)
      }
      .buttonStyle(.plain)
      .help(isActive ? "当前活动模型" : "设为活动模型")
      .accessibilityLabel(isActive ? "当前活动模型" : "设为活动模型")

      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(model.manifest.displayName).font(DevPilotTypography.rowTitle)
          if isActive {
            DevPilotStatusBadge(
              text: "活动", systemImage: "checkmark.circle.fill", color: palette.accent)
          }
        }
        let sizeText = ByteCountFormatter.string(
          fromByteCount: Int64(model.manifest.sizeBytes), countStyle: .file)
        Text(
          "\(model.manifest.quantization) · \(sizeText) · 上下文 \(model.manifest.contextLength) · SHA-256: \(String(model.manifest.sha256.prefix(12)))…"
        )
        .font(DevPilotTypography.mono)
        .foregroundStyle(palette.sub)
      }

      Spacer(minLength: DevPilotMetrics.controlTrailingGap)

      HStack(spacing: 8) {
        Button("校验 SHA-256") {
          Task { await controller.verifyModel(id: model.id) }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(controller.isWorking)

        Button("删除", role: .destructive) {
          Task { await controller.deleteModel(id: model.id) }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(controller.isWorking)
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }

  private var recommendedCatalogSection: some View {
    DevPilotSettingsSection(title: "推荐端侧模型目录") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          DevPilotSettingsRow(
            title: "模型下载源",
            subtitle: "默认使用 Hugging Face 官方源；国内网络受限时可切换镜像源。",
            symbol: "arrow.down.circle"
          ) {
            Picker(
              "模型下载源",
              selection: Binding(
                get: { controller.preferences.useChinaMirror },
                set: { controller.preferences.useChinaMirror = $0 }
              )
            ) {
              Text("官方源").tag(false)
              Text("国内镜像").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
          }

          ForEach(Array(LocalLLMCatalogEntry.recommendedCatalog.enumerated()), id: \.element.id) {
            _, entry in
            DevPilotSettingsDivider()
            catalogEntryRow(entry)
          }
        }
      }
    }
  }

  private func catalogEntryRow(_ entry: LocalLLMCatalogEntry) -> some View {
    let installed = controller.installedModels.contains(where: { $0.id == entry.id })
    let isDownloading = controller.downloadingModelID == entry.id
    let anyDownloading = controller.downloadingModelID != nil
    let sizeText = ByteCountFormatter.string(
      fromByteCount: Int64(entry.expectedSizeBytes), countStyle: .file)
    let downloadURL = entry.resolvedDownloadURL(useMirror: controller.preferences.useChinaMirror)

    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 8) {
            Text(entry.displayName).font(DevPilotTypography.rowTitle)
            DevPilotStatusBadge(
              text: "\(String(format: "%.1f", entry.parameterBillions))B · \(entry.quantization)",
              systemImage: "shippingbox",
              color: palette.sub
            )
            if installed {
              DevPilotStatusBadge(
                text: "已安装", systemImage: "checkmark.circle.fill", color: palette.success)
            }
          }
          Text(entry.summary)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
          Text(
            "大小约 \(sizeText) · 建议内存 ≥ \(entry.minimumRAMGiB) GiB · SHA-256: \(String(entry.expectedSHA256.prefix(16)))…"
          )
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.muted)
          .textSelection(.enabled)
        }

        Spacer(minLength: DevPilotMetrics.controlTrailingGap)

        HStack(spacing: 8) {
          if isDownloading {
            Button("取消下载") {
              controller.cancelModelDownload()
            }
            .buttonStyle(DevPilotButtonStyle())
          } else {
            Button(installed ? "重新下载" : "一键下载安装") {
              controller.downloadAndInstallCatalogModel(entry)
            }
            .buttonStyle(DevPilotButtonStyle(prominent: !installed))
            .disabled(controller.isWorking || anyDownloading || downloadURL == nil)

            Button("本地导入…") {
              controller.chooseAndImportCatalogModel(entry)
            }
            .buttonStyle(DevPilotButtonStyle())
            .disabled(controller.isWorking || anyDownloading)
          }
        }
      }

      if isDownloading {
        let writtenText = ByteCountFormatter.string(
          fromByteCount: controller.downloadWrittenBytes, countStyle: .file)
        let expectedText = ByteCountFormatter.string(
          fromByteCount: controller.downloadExpectedBytes, countStyle: .file)
        let percent = Int((controller.downloadProgress * 100).rounded())
        VStack(alignment: .leading, spacing: 5) {
          ProgressView(value: controller.downloadProgress)
            .progressViewStyle(.linear)
          Text("正在下载并校验 SHA-256… \(percent)% · \(writtenText) / \(expectedText)")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.sub)
        }
      } else if let url = downloadURL {
        let curlKey = "curl-\(entry.id)"
        let curlCommand = "curl -L -o \(entry.filename) \"\(url.absoluteString)\""
        HStack(spacing: 8) {
          Spacer()
          let isCopied = controller.copiedCommandKey == curlKey
          Button {
            controller.copyText(
              curlCommand,
              key: curlKey,
              feedback: "已复制 \(entry.filename) 的 curl 下载命令。"
            )
          } label: {
            Label(
              isCopied ? "已复制" : "复制 curl 命令",
              systemImage: isCopied ? "checkmark" : "doc.on.doc"
            )
          }
          .buttonStyle(DevPilotButtonStyle())
        }
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }
}
