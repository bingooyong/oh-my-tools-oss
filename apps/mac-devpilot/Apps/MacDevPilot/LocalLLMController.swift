import AppKit
import Combine
import DevPilotCore
import Foundation
import UniformTypeIdentifiers

final class RuntimeLogCollector: @unchecked Sendable {
  static let maxLines = 200
  static let maxBytes = 32_768

  private let lock = NSLock()
  private var partialLine = Data()
  private var lines: [String] = []
  private var storedBytes = 0
  private var truncated = false

  @discardableResult
  func append(_ data: Data) -> String? {
    lock.withLock {
      for byte in data {
        if byte == 0x0A || byte == 0x0D {
          flushPartialLocked()
        } else {
          partialLine.append(byte)
          if partialLine.count >= Self.maxBytes {
            flushPartialLocked()
            truncated = true
          }
        }
      }
      return latestLineLocked()
    }
  }

  @discardableResult
  func finalize() -> String? { lock.withLock { flushPartialLocked(); return latestLineLocked() } }
  var latestLine: String? { lock.withLock { latestLineLocked() } }
  var lineCount: Int { lock.withLock { lines.count + (decodedPartialLocked() == nil ? 0 : 1) } }
  var isTruncated: Bool { lock.withLock { truncated } }

  var fullLog: String {
    lock.withLock {
      var combined = lines
      if let pending = decodedPartialLocked() { combined.append(pending) }
      return Self.clampUTF8Tail(combined.joined(separator: "\n"), maxBytes: Self.maxBytes)
    }
  }

  private func flushPartialLocked() {
    guard !partialLine.isEmpty else { return }
    let text = String(decoding: partialLine, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    partialLine.removeAll(keepingCapacity: true)
    guard !text.isEmpty else { return }
    let line = text.utf8.count > Self.maxBytes ? { truncated = true; return Self.clampUTF8Tail(text, maxBytes: Self.maxBytes) }() : text
    storedBytes += line.utf8.count + (lines.isEmpty ? 0 : 1)
    lines.append(line)
    while lines.count > Self.maxLines || storedBytes > Self.maxBytes {
      let removed = lines.removeFirst()
      storedBytes = max(0, storedBytes - (removed.utf8.count + (lines.isEmpty ? 0 : 1)))
      truncated = true
    }
  }

  private func decodedPartialLocked() -> String? {
    guard !partialLine.isEmpty else { return nil }
    let text = String(decoding: partialLine, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  private func latestLineLocked() -> String? { decodedPartialLocked() ?? lines.last }

  private static func clampUTF8Tail(_ text: String, maxBytes: Int) -> String {
    let utf8 = Array(text.utf8)
    guard utf8.count > maxBytes else { return text }
    var start = utf8.count - maxBytes
    // Advance past UTF-8 continuation bytes (0b10xxxxxx) to keep valid code points.
    while start < utf8.count && (utf8[start] & 0xC0) == 0x80 { start += 1 }
    return String(decoding: utf8[start...], as: UTF8.self)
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
  @Published private(set) var runtimeInstallFullLog: String = ""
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
  private let downloadService = LocalLLMDownloadService()
  private var preferencesObserver: AnyCancellable?
  private var runtimeInstallProcess: Process?
  private var copyResetTask: Task<Void, Never>?

  init(preferencesStore: LocalLLMPreferencesStore = LocalLLMPreferencesStore()) {
    self.preferencesStore = preferencesStore
    self.modelStore = try? LocalLLMModelStore()
    rebuildRuntime()
    preferencesObserver = preferencesStore.$values.sink { [weak self] _ in self?.objectWillChange.send() }
    Task { [weak self] in await self?.refreshAll() }
  }

  var preferences: LocalLLMPreferences {
    get { preferencesStore.values }
    set { preferencesStore.values = newValue }
  }

  var activeInstalledModel: LocalLLMInstalledModel? {
    preferences.activeModelID.flatMap { id in installedModels.first { $0.id == id } } ?? installedModels.first
  }

  private var ollamaModelOrDefault: String {
    let trimmed = preferences.ollamaModelName.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "qwen2.5:3b" : trimmed
  }

  private var isOllamaFallbackReady: Bool {
    preferences.enableOllamaFallback && ollamaHealthy && !ollamaInstalledModels.isEmpty
  }

  var effectiveModelID: String? {
    switch preferences.backendMode {
    case .externalOllama: ollamaModelOrDefault
    case .managedLlamaServer: activeInstalledModel?.id ?? (isOllamaFallbackReady ? ollamaModelOrDefault : nil)
    }
  }

  var activeModelDisplayName: String {
    switch preferences.backendMode {
    case .externalOllama: effectiveModelID ?? "Ollama"
    case .managedLlamaServer:
      activeInstalledModel?.manifest.displayName
        ?? (isOllamaFallbackReady ? "Ollama · \(effectiveModelID ?? "qwen2.5:3b")" : "未选择模型")
    }
  }

  var isAvailableForInference: Bool {
    switch preferences.backendMode {
    case .externalOllama: ollamaHealthy && !ollamaInstalledModels.isEmpty && !(effectiveModelID ?? "").isEmpty
    case .managedLlamaServer:
      (binaryInfo != nil && activeInstalledModel != nil)
        || (isOllamaFallbackReady && !(effectiveModelID ?? "").isEmpty)
    }
  }

  var unavailableReason: String? {
    if isAvailableForInference { return nil }
    let emptyOllama = "Ollama 已运行但尚未拉取任何模型。请前往「设置 → 本机大模型」一键安装 llama-server 并下载模型，或执行 ollama pull qwen2.5:3b。"
    switch preferences.backendMode {
    case .externalOllama:
      return (ollamaHealthy && ollamaInstalledModels.isEmpty)
        ? emptyOllama
        : "未检测到本机 Ollama 服务 (127.0.0.1:11434)，请先启动 Ollama 或切换到托管 llama-server。"
    case .managedLlamaServer:
      if preferences.enableOllamaFallback && ollamaHealthy && ollamaInstalledModels.isEmpty { return emptyOllama }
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
    guard let modelStore else { runtime = nil; return }
    let prefs = preferences
    let config = LocalLLMRuntimeConfiguration(
      idleTimeout: .seconds(max(1, prefs.idleTimeoutSeconds)),
      ollamaPort: 11_434,
      enableOllamaFallback: prefs.backendMode == .externalOllama || prefs.enableOllamaFallback
    )
    let binaryOverride = prefs.backendMode == .externalOllama
      ? URL(fileURLWithPath: "/nonexistent/devpilot-disabled-llama-server")
      : nil
    let nextRuntime = LocalLLMRuntime(modelStore: modelStore, configuration: config, binaryOverride: binaryOverride)
    runtime = nextRuntime
    Task {
      await nextRuntime.startSystemHooks()
      await refreshRuntimeState()
    }
  }

  func refreshAll() async {
    brewExecutableURL = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
      .first { FileManager.default.isExecutableFile(atPath: $0) }
      .map(URL.init(fileURLWithPath:))
    if let modelStore {
      installedModels = (try? await modelStore.listInstalledModels()) ?? []
      binaryInfo = try? await modelStore.resolveLlamaServerBinary()
      if preferences.activeModelID == nil, let first = installedModels.first { preferences.activeModelID = first.id }
    } else {
      installedModels = []
      binaryInfo = nil
    }
    let prober = LoopbackLocalLLMHealthProber()
    ollamaHealthy = await prober.isOllamaHealthy(port: 11_434)
    if ollamaHealthy {
      let models = await prober.listOllamaModels(port: 11_434)
      if !models.isEmpty && !models.contains(preferences.ollamaModelName) { preferences.ollamaModelName = models[0] }
      ollamaInstalledModels = models
    } else {
      ollamaInstalledModels = []
    }
    await refreshRuntimeState()
  }

  func refreshRuntimeState() async {
    guard let runtime else { runtimeState = .unloaded; return }
    runtimeState = await runtime.currentState()
  }

  private func reconfigureRuntime(refresh: Bool = true, _ mutate: (inout LocalLLMPreferences) -> Void) async {
    await unloadModel()
    mutate(&preferences)
    rebuildRuntime()
    if refresh { await refreshAll() }
  }

  func setBackendMode(_ mode: LocalLLMPreferences.BackendMode) async {
    guard preferences.backendMode != mode else { return }
    await reconfigureRuntime { $0.backendMode = mode }
  }

  func setEnableOllamaFallback(_ enabled: Bool) async {
    guard preferences.enableOllamaFallback != enabled else { return }
    await reconfigureRuntime { $0.enableOllamaFallback = enabled }
  }

  func setIdleTimeoutSeconds(_ seconds: Int) async {
    guard preferences.idleTimeoutSeconds != seconds else { return }
    await reconfigureRuntime(refresh: false) { $0.idleTimeoutSeconds = seconds }
    statusMessage = "已更新空闲自动卸载时间：\(seconds) 秒"
    errorMessage = nil
  }

  func selectActiveModel(id: String) async {
    if case .ready(_, let currentID, _, _) = runtimeState, currentID != id { await unloadModel() }
    preferences.activeModelID = id
    statusMessage = "已切换活动模型。"
    errorMessage = nil
  }

  func unloadModel() async {
    guard let runtime else { runtimeState = .unloaded; return }
    runtimeState = .stopping
    await runtime.unload()
    await refreshRuntimeState()
    statusMessage = "模型已卸载。"
    errorMessage = nil
  }

  func shutdown() {
    copyResetTask?.cancel()
    copyResetTask = nil
    cancelRuntimeInstall()
    cancelModelDownload()
    let activeRuntime = runtime
    Task { await activeRuntime?.handleWillTerminate() }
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

  // MARK: - Runtime Install (Homebrew)

  func installLlamaServerViaHomebrew() async {
    guard !isInstallingRuntime else { return }
    guard let brewURL = brewExecutableURL else {
      errorMessage = "未检测到 Homebrew，请先复制下方安装命令在终端执行，或手动导入 llama-server 二进制文件。"
      return
    }
    isInstallingRuntime = true
    runtimeInstallLog = "正在启动 brew install llama.cpp…"
    runtimeInstallFullLog = ""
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
      guard !data.isEmpty, let line = collector.append(data) else { return }
      Task { @MainActor [weak self] in self?.runtimeInstallLog = line }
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
          let message = error.localizedDescription
          collector.append(Data(message.utf8))
          Task { @MainActor [weak self] in self?.runtimeInstallLog = message }
          continuation.resume(returning: -1)
        }
      }
    }

    let wasCancelled = runtimeInstallProcess == nil
    runtimeInstallProcess = nil
    isInstallingRuntime = false

    if wasCancelled {
      runtimeInstallLog = nil
      runtimeInstallFullLog = ""
      statusMessage = "已取消 llama-server 安装。"
      return
    }

    let lastLine = collector.finalize()
    await refreshAll()
    if exitCode == 0 {
      runtimeInstallLog = nil
      runtimeInstallFullLog = ""
      statusMessage = binaryInfo != nil
        ? "已通过 Homebrew 安装 llama-server 并检测就绪。"
        : "brew install llama.cpp 已完成，若未自动识别请点击「重新检测」或手动导入二进制文件。"
      if binaryInfo != nil { errorMessage = nil }
    } else {
      runtimeInstallLog = lastLine
      runtimeInstallFullLog = collector.fullLog
      errorMessage = "安装 llama-server 失败（退出码 \(exitCode)）\(lastLine.map { "（\($0)）" } ?? "")"
    }
  }

  func cancelRuntimeInstall() {
    guard let process = runtimeInstallProcess else { return }
    runtimeInstallProcess = nil
    if process.isRunning { process.terminate() }
    isInstallingRuntime = false
    runtimeInstallLog = nil
    runtimeInstallFullLog = ""
  }

  // MARK: - Catalog Download

  func downloadAndInstallCatalogModel(_ entry: LocalLLMCatalogEntry) {
    guard downloadingModelID == nil, !isWorking else { return }
    guard let url = entry.resolvedDownloadURL(useMirror: preferences.useChinaMirror) else {
      errorMessage = "该模型缺少下载链接。"
      return
    }
    guard modelStore != nil else { errorMessage = "无法访问模型存储目录。"; return }

    statusMessage = nil
    errorMessage = nil
    let expected = Int64(entry.expectedSizeBytes)
    do {
      try downloadService.startDownload(
        entryID: entry.id,
        url: url,
        expectedSizeBytes: expected,
        onProgress: { [weak self] written, total in
          guard let self, self.downloadingModelID == entry.id else { return }
          self.downloadWrittenBytes = written
          self.downloadExpectedBytes = total
          if total > 0 { self.downloadProgress = min(1.0, max(0.0, Double(written) / Double(total))) }
        },
        onFinish: { [weak self] result, canResume in
          Task { @MainActor [weak self] in
            await self?.finishModelDownload(entry: entry, result: result, canResume: canResume)
          }
        }
      )
      downloadingModelID = entry.id
      downloadProgress = 0
      downloadWrittenBytes = 0
      downloadExpectedBytes = expected
    } catch {
      errorMessage = "下载 \(entry.displayName) 失败：\(error.localizedDescription)"
    }
  }

  private func finishModelDownload(entry: LocalLLMCatalogEntry, result: Result<URL, Error>, canResume: Bool) async {
    resetDownloadUI()
    switch result {
    case .failure(let error):
      let nsError = error as NSError
      if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
        statusMessage = canResume ? "已取消模型下载，再次点击可断点续传。" : "已取消模型下载。"
      } else {
        errorMessage = "下载 \(entry.displayName) 失败：\(error.localizedDescription)。可切换「国内镜像」或复制 curl 命令手动下载。"
      }
    case .success(let tempURL):
      defer { try? FileManager.default.removeItem(at: tempURL) }
      await importCatalogModel(entry, from: tempURL)
    }
  }

  func cancelModelDownload() {
    guard downloadingModelID != nil || downloadService.isDownloading else { return }
    downloadService.cancelDownload()
    resetDownloadUI()
    statusMessage = "已取消模型下载，再次点击可断点续传。"
  }

  private func resetDownloadUI() {
    downloadingModelID = nil
    downloadProgress = 0
    downloadWrittenBytes = 0
    downloadExpectedBytes = 0
  }

  // MARK: - Leases

  func acquireLease() async throws -> LocalLLMRuntimeLease {
    guard let runtime else { throw LocalLLMRuntimeError.runtimeBinaryNotFound }
    guard let modelID = effectiveModelID, !modelID.isEmpty else {
      throw LocalLLMRuntimeError.modelNotInstalled("none")
    }
    if case .unloaded = runtimeState { runtimeState = .starting(port: 0, modelID: modelID) }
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

  private func presentOpenPanel(
    title: String,
    message: String,
    ggufOnly: Bool = false,
    onSelect: @escaping @MainActor (URL) async -> Void
  ) {
    let panel = NSOpenPanel()
    panel.title = title
    panel.message = message
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if ggufOnly, let ggufType = UTType(filenameExtension: "gguf") { panel.allowedContentTypes = [ggufType] }
    panel.begin { response in
      guard response == .OK, let url = panel.url else { return }
      Task { @MainActor in await onSelect(url) }
    }
  }

  private func runStoreAction(
    errorMapper: @MainActor (Error) -> String = LocalLLMController.storeErrorMessage,
    _ work: (LocalLLMModelStore) async throws -> String
  ) async {
    guard let modelStore else { errorMessage = "无法访问模型存储目录。"; return }
    isWorking = true
    statusMessage = nil
    errorMessage = nil
    defer { isWorking = false }
    do {
      statusMessage = try await work(modelStore)
    } catch {
      errorMessage = errorMapper(error)
    }
  }

  func chooseAndImportLlamaServerBinary() {
    presentOpenPanel(
      title: "选择 llama-server 可执行文件",
      message: "请选择本机编译或下载的 llama-server 二进制文件，将复制到应用数据目录。"
    ) { [weak self] url in await self?.importLlamaServerBinary(from: url) }
  }

  func importLlamaServerBinary(from sourceURL: URL) async {
    await runStoreAction(errorMapper: { "导入 llama-server 失败：\($0.localizedDescription)" }) { store in
      let resolved = sourceURL.resolvingSymlinksInPath().standardizedFileURL
      try await store.ensureDirectories()
      let destination = store.managedLlamaServerURL
      let fm = FileManager.default
      if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
      try fm.copyItem(at: resolved, to: destination)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
      let info = try await store.resolveLlamaServerBinary()
      binaryInfo = info
      return "已导入 llama-server：\(info.executableURL.lastPathComponent)"
    }
  }

  func chooseAndImportCatalogModel(_ entry: LocalLLMCatalogEntry) {
    presentOpenPanel(
      title: "导入 \(entry.displayName)",
      message: "请选择对应的 .gguf 模型文件，导入时将强制校验 SHA-256。",
      ggufOnly: true
    ) { [weak self] url in await self?.importCatalogModel(entry, from: url) }
  }

  func importCatalogModel(_ entry: LocalLLMCatalogEntry, from url: URL) async {
    await runStoreAction { store in
      let installed = try await store.importLocalGGUF(
        from: url, id: entry.id, displayName: entry.displayName,
        quantization: entry.quantization, contextLength: entry.contextLength,
        minimumRAMGiB: entry.minimumRAMGiB, expectedSHA256: entry.expectedSHA256,
        source: .catalog(id: entry.id), overwrite: true
      )
      await refreshAll()
      if preferences.activeModelID == nil { preferences.activeModelID = installed.id }
      return "已完成 SHA-256 校验并导入：\(installed.manifest.displayName)"
    }
  }

  func chooseAndImportCustomGGUF(expectedSHA256: String?) {
    presentOpenPanel(
      title: "导入本地 .gguf 模型",
      message: "选择本机 .gguf 模型文件。若填写 SHA-256 将同步执行完整性校验。",
      ggufOnly: true
    ) { [weak self] url in await self?.importCustomGGUF(from: url, expectedSHA256: expectedSHA256) }
  }

  func importCustomGGUF(from url: URL, expectedSHA256: String?) async {
    let baseName = url.deletingPathExtension().lastPathComponent
    let trimmedSHA = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines)
    let shaToCheck = (trimmedSHA?.isEmpty == false) ? trimmedSHA : nil
    await runStoreAction { store in
      let installed = try await store.importLocalGGUF(
        from: url, id: Self.sanitizeModelID(baseName), displayName: baseName,
        quantization: "GGUF", contextLength: 8_192, minimumRAMGiB: 4,
        expectedSHA256: shaToCheck, source: .localImport, overwrite: true
      )
      await refreshAll()
      if preferences.activeModelID == nil { preferences.activeModelID = installed.id }
      return "已导入模型 \(installed.manifest.displayName)（SHA-256: \(String(installed.manifest.sha256.prefix(12)))…）"
    }
  }

  func verifyModel(id: String) async {
    await runStoreAction { store in
      let verified = try await store.verifyModel(id: id)
      return "SHA-256 校验通过：\(verified.manifest.displayName) (\(String(verified.manifest.sha256.prefix(12)))…)"
    }
  }

  func deleteModel(id: String) async {
    guard let modelStore else { return }
    if case .ready(_, let currentID, _, _) = runtimeState, currentID == id { await unloadModel() }
    do {
      try await modelStore.deleteModel(id: id)
      if preferences.activeModelID == id { preferences.activeModelID = nil }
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
    case LocalInferenceGuardError.secretDetected: "L0 安全检查拦截：检测到疑似密钥或敏感凭证，已阻止发送给模型。"
    case LocalInferenceGuardError.promptTooLarge: "输入超过 16 KiB 上限，请缩短内容。"
    case LocalInferenceGuardError.scanPayloadTooLarge: "扫描内容超过 64 KiB 上限。"
    case LocalInferenceGuardError.nulByteRejected: "输入包含非法 NUL 字符。"
    case LocalInferenceGuardError.emptyInput: "请输入有效的提示词。"
    case LocalLLMRuntimeError.busy: "本机推理引擎正忙，请稍后重试。"
    case LocalLLMRuntimeError.runtimeBinaryNotFound: "未找到 llama-server 二进制文件，请在「设置 → 本机大模型」导入或通过 Homebrew 安装。"
    case LocalLLMRuntimeError.modelNotInstalled: "尚未安装活动模型，请在「设置 → 本机大模型」导入 .gguf 模型。"
    case LocalLLMRuntimeError.startupTimedOut: "llama-server 启动超时，请检查模型文件或本机内存。"
    case LocalLLMRuntimeError.processExitedEarly(let code): "llama-server 提前退出（退出码 \(code)）。"
    case LocalLLMRuntimeError.healthCheckFailed: "本机模型健康检查失败。"
    case let chatError as GatewayChatError: gatewayErrorMessage(chatError)
    default: "本机推理失败：\(error.localizedDescription)"
    }
  }

  private static func gatewayErrorMessage(_ error: GatewayChatError) -> String {
    switch error {
    case .unsupportedStatus(404): "所选本机模型不存在或尚未拉取。请在终端执行 ollama pull 拉取模型，或在「设置 → 本机大模型」切换到已安装的模型。"
    case .unsupportedStatus(let code): "本机模型服务返回了不支持的 HTTP 状态码（\(code)）。"
    case .invalidMessage: "发送给本机模型的消息格式无效。"
    case .invalidRequest: "本机模型请求参数无效，请检查模型名称与服务配置。"
    case .requestTooLarge: "请求内容过大，请缩短输入后重试。"
    case .unauthorized: "本机模型服务拒绝了请求（未授权）。"
    case .rateLimited: "本机模型服务触发了限流，请稍后重试。"
    case .serverFailure: "本机模型服务内部错误，请检查 Ollama 或 llama-server 状态。"
    case .redirectRejected: "已拒绝本机模型服务的异常重定向响应。"
    case .invalidResponse: "本机模型服务返回了无法解析的响应。"
    case .protocolFailure: "本机模型通信协议异常，请确认服务兼容 OpenAI 接口。"
    case .streamMissingDone: "本机模型流式响应意外中断。"
    case .responseTooLarge: "本机模型返回内容超过大小上限。"
    case .timedOut: "本机模型推理超时，请稍后重试或换用更小的模型。"
    case .cancelled: "已取消本机模型请求。"
    case .busy: "本机推理引擎正忙，请稍后重试。"
    case .blockedSensitiveOrigin: "安全策略已阻止向当前端点发送敏感来源数据。"
    case .endpointNotVerified: "本机模型端点未通过回环地址校验，已拒绝发送请求。"
    }
  }

  private static func storeErrorMessage(_ error: Error) -> String {
    switch error {
    case LocalLLMModelStoreError.invalidModelFile: "无效的 .gguf 模型文件（文件头不是 GGUF 或路径不可用）。"
    case LocalLLMModelStoreError.invalidChecksumFormat: "SHA-256 格式无效，请输入 64 位十六进制摘要。"
    case LocalLLMModelStoreError.checksumMismatch(let expected, let actual): "SHA-256 校验失败：期望 \(expected.prefix(12))…，实际 \(actual.prefix(12))…。"
    case LocalLLMModelStoreError.modelNotFound(let id): "未找到模型 \(id)。"
    case LocalLLMModelStoreError.unsafeStorage: "模型存储目录权限不安全。"
    default: "模型操作失败：\(error.localizedDescription)"
    }
  }

  private static func sanitizeModelID(_ raw: String) -> String {
    let allowed = raw.unicodeScalars.map { scalar -> Character in
      let v = scalar.value
      let valid = v == 45 || v == 46 || v == 95 || (48...57).contains(v) || (65...90).contains(v) || (97...122).contains(v)
      return valid ? Character(scalar) : "-"
    }
    let limited = String(String(allowed).replacingOccurrences(of: "..", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(96))
    return limited.isEmpty ? "local-model" : limited
  }
}

private struct LocalLLMClipboardOrganizingInference: ClipboardOrganizingInference {
  let controller: LocalLLMController

  func completeJSON(systemPrompt: String, userPrompt: String) async throws -> String {
    let guarded = try LocalInferenceGuard.validateInput(
      LocalInferenceInput(systemPrompt: systemPrompt, userPrompt: userPrompt, origins: [.clipboardFiltered]),
      targetTrustClass: .onDevice
    )
    let lease = try await controller.acquireLease()
    defer { Task { @MainActor in await controller.releaseLease(lease) } }
    let client = OpenAICompatibleGateway(
      transport: LoopbackLocalGatewayTransport(evidence: lease.evidence),
      credentials: LocalLoopbackCredentials()
    )
    let response = try await client.complete(
      profile: lease.profile, messages: guarded.messages,
      origin: .clipboardFiltered, endpointEvidence: lease.evidence
    )
    return LocalInferenceGuard.sanitizeOutput(response.content)
  }
}
