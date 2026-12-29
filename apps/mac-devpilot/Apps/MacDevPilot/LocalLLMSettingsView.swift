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

@MainActor
final class LocalLLMController: ObservableObject {
  @Published private(set) var runtimeState: LocalLLMRuntimeState = .unloaded
  @Published private(set) var binaryInfo: LocalLLMRuntimeBinaryInfo?
  @Published private(set) var ollamaHealthy: Bool = false
  @Published private(set) var installedModels: [LocalLLMInstalledModel] = []
  @Published private(set) var isWorking: Bool = false
  @Published var statusMessage: String?
  @Published var errorMessage: String?

  let preferencesStore: LocalLLMPreferencesStore
  let modelStore: LocalLLMModelStore?
  private(set) var runtime: LocalLLMRuntime?
  private var preferencesObserver: AnyCancellable?
  private var statePollTask: Task<Void, Never>?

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
      if preferences.enableOllamaFallback && ollamaHealthy {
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
      if preferences.enableOllamaFallback && ollamaHealthy {
        return "Ollama · \(effectiveModelID ?? "qwen2.5:3b")"
      }
      return "未选择模型"
    }
  }

  var isAvailableForInference: Bool {
    switch preferences.backendMode {
    case .externalOllama:
      return ollamaHealthy && !(effectiveModelID ?? "").isEmpty
    case .managedLlamaServer:
      if binaryInfo != nil && activeInstalledModel != nil {
        return true
      }
      return preferences.enableOllamaFallback && ollamaHealthy && !(effectiveModelID ?? "").isEmpty
    }
  }

  var unavailableReason: String? {
    if isAvailableForInference { return nil }
    switch preferences.backendMode {
    case .externalOllama:
      return "未检测到本机 Ollama 服务 (127.0.0.1:11434)，请先启动 Ollama 或切换到托管 llama-server。"
    case .managedLlamaServer:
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
    ollamaHealthy = await LoopbackLocalLLMHealthProber().isOllamaHealthy(port: 11_434)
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
    let activeRuntime = runtime
    Task {
      await activeRuntime?.handleWillTerminate()
    }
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

  private var managedBinaryRow: some View {
    VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsRow(
        title: "llama-server 运行时",
        subtitle: controller.binaryInfo.map {
          $0.source == .managedUserData ? "应用托管目录" : "系统 / Homebrew 检测"
        } ?? "未检测到 llama-server。可导入二进制文件，或执行 brew install llama.cpp。",
        symbol: "terminal",
        badge: controller.binaryInfo == nil
          ? DevPilotStatusBadge(
            text: "未检测到", systemImage: "exclamationmark.triangle", color: palette.warning)
          : nil
      ) {
        HStack(spacing: 8) {
          Button("重新检测") {
            Task { await controller.refreshAll() }
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(controller.isWorking)

          Button("导入 llama-server…") {
            controller.chooseAndImportLlamaServerBinary()
          }
          .buttonStyle(DevPilotButtonStyle())
          .disabled(controller.isWorking)
          .accessibilityIdentifier("devpilot.localLLM.importBinary")
        }
      }

      if let info = controller.binaryInfo {
        Text(info.executableURL.path)
          .font(DevPilotTypography.mono)
          .foregroundStyle(palette.sub)
          .lineLimit(2)
          .textSelection(.enabled)
          .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
          .padding(.top, -4)
          .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      }
    }
  }

  private var ollamaRow: some View {
    DevPilotSettingsRow(
      title: "Ollama 回环 (127.0.0.1:11434)",
      subtitle: "仅允许本机 127.0.0.1:11434，不发起外部网络请求。",
      symbol: "network",
      badge: DevPilotStatusBadge(
        text: controller.ollamaHealthy ? "已连接" : "未检测到",
        systemImage: controller.ollamaHealthy ? "checkmark.circle.fill" : "exclamationmark.circle",
        color: controller.ollamaHealthy ? palette.success : palette.muted
      )
    ) {
      HStack(spacing: 10) {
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
        Button("检测连接") {
          Task { await controller.refreshAll() }
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(controller.isWorking)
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
          ForEach(Array(LocalLLMCatalogEntry.recommendedCatalog.enumerated()), id: \.element.id) {
            index, entry in
            if index > 0 { DevPilotSettingsDivider() }
            catalogEntryRow(entry)
          }
        }
      }
    }
  }

  private func catalogEntryRow(_ entry: LocalLLMCatalogEntry) -> some View {
    let installed = controller.installedModels.contains(where: { $0.id == entry.id })
    let sizeText = ByteCountFormatter.string(
      fromByteCount: Int64(entry.expectedSizeBytes), countStyle: .file)
    return HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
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
      }

      Spacer(minLength: DevPilotMetrics.controlTrailingGap)

      VStack(alignment: .trailing, spacing: 8) {
        Button(installed ? "重新导入并校验" : "选择 .gguf 导入") {
          controller.chooseAndImportCatalogModel(entry)
        }
        .buttonStyle(DevPilotButtonStyle())
        .disabled(controller.isWorking)

        if let url = entry.downloadURL {
          Button("复制下载链接") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            controller.statusMessage = "已复制 \(entry.filename) 下载链接。"
          }
          .buttonStyle(DevPilotButtonStyle())
        }
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }
}
