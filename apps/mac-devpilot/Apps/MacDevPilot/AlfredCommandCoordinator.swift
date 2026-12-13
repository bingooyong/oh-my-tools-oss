import AppKit
import CoreServices
import CryptoKit
import DevPilotCore
import Foundation
import SwiftUI

/// Production owner for Alfred-style File Search, Built-in Micro-Tools, 3-Tier Translation,
/// Deterministic Workflows, and OpenAI-Compatible `@bot` Gateway.
@MainActor
final class AlfredCommandCoordinator: ObservableObject {
  struct RootRuntimeState: Identifiable, Equatable {
    let id: UUID
    let path: String
    var status: FileSearchIndexStatus
    var entryCount: Int
    var skippedCount: Int
    var message: String
  }

  // MARK: - Published HUD State
  @Published var candidates: [CommandCandidateItem] = BuiltInToolsEngine.emptyStateCatalog()
  @Published var selectedIndex: Int = 0
  @Published var statusBanner: String?
  @Published var streamTitle: String?
  @Published var streamOutput: String = ""
  @Published var isStreaming: Bool = false
  @Published var streamError: String?

  // MARK: - Published File Search State
  @Published private(set) var rootStates: [RootRuntimeState] = []
  @Published var fileSearchStatusMessage: String = "尚未授权目录，请在「设置 → 文件」添加目录。"

  // MARK: - Published Workflow State
  let workflowPresets: [BuiltInWorkflowPreset] = BuiltInWorkflowCatalog.deterministicPresets()
  @Published private(set) var approvedWorkflowIDs: Set<UUID> = []
  @Published private(set) var workflowRunHistory: [WorkflowRunRecord] = []
  @Published var workflowTestInput: String = #"{"hello":"world","items":[2,1]}"#
  @Published var workflowTestOutput: String = ""
  @Published var workflowTestStatus: String?

  // MARK: - Published Gateway & Translation State
  @Published var gatewaySettings: StoredGatewaySettings
  @Published var discoveredModels: [String] = []
  @Published var gatewayStatusMessage: String?
  @Published var isTestingGateway: Bool = false
  @Published var hasStoredGatewayKey: Bool = false
  @Published var hasStoredYoudaoKeys: Bool = false

  // MARK: - Published Quick Command Workbench Hotkey State (Default: ⌥Space)
  @Published private(set) var hotKeySettings: QuickCommandHotKeySettings
  @Published private(set) var isHotKeyRegistered: Bool = false
  @Published private(set) var hotKeyErrorMessage: String?
  @Published private(set) var isRecordingHotKey: Bool = false

  // MARK: - Dependencies & Callbacks
  let fileSearchStore: FileSearchPreferencesStore
  let gatewayStore: GatewayPreferencesStore
  let hotKeyStore: QuickCommandHotKeyPreferencesStore
  private let hotKeyController: (any SmartBreakHotKeyControlling)?
  private let credentialStore: KeychainGatewayCredentialStore
  private let workflowRuntime = WorkflowRuntime()
  private var authorizedRoots: [UUID: FileSearchRoot] = [:]
  private var fileIndexes: [UUID: FileSearchIndex] = [:]
  private var indexTasks: [UUID: Task<Void, Never>] = [:]
  private var searchTask: Task<Void, Never>?
  private var streamTask: Task<Void, Never>?
  private var searchGeneration: UInt64 = 0
  private var conversation = GatewayConversation()
  private var isTerminated = false

  var onOpenSettingsPane: (@MainActor (SettingsPane) -> Void)?
  var onOpenServices: (@MainActor () -> Void)?
  var onOpenPorts: (@MainActor () -> Void)?
  var onCopyToast: (@MainActor (String) -> Void)?
  var onCommandActivity: (@MainActor (Bool, String?) -> Void)?
  var onDismissPanel: (@MainActor () -> Void)?
  var onToggleQuickCommand: (@MainActor () -> Void)?
  var petCatalogProvider: (@MainActor () -> [(id: String, name: String, author: String, isActive: Bool)])?
  var onSelectPetPack: (@MainActor (String) -> Void)?
  var onOpenPetMarket: (@MainActor () -> Void)?

  init(
    fileSearchStore: FileSearchPreferencesStore = FileSearchPreferencesStore(),
    gatewayStore: GatewayPreferencesStore = GatewayPreferencesStore(),
    hotKeyStore: QuickCommandHotKeyPreferencesStore = QuickCommandHotKeyPreferencesStore(),
    hotKeyController: (any SmartBreakHotKeyControlling)? = nil,
    credentialStore: KeychainGatewayCredentialStore = KeychainGatewayCredentialStore()
  ) {
    self.fileSearchStore = fileSearchStore
    self.gatewayStore = gatewayStore
    self.hotKeyStore = hotKeyStore
    self.hotKeyController = hotKeyController
    self.credentialStore = credentialStore
    self.gatewaySettings = gatewayStore.values
    self.hotKeySettings = hotKeyStore.values
  }

  func start() {
    guard !isTerminated else { return }
    restoreSavedRoots()
    refreshCredentialIndicators()
    syncQuickCommandHotKey()
  }

  func shutdown() {
    isTerminated = true
    isRecordingHotKey = false
    hotKeyController?.unregister()
    isHotKeyRegistered = false
    hotKeyErrorMessage = nil
    searchTask?.cancel()
    searchTask = nil
    streamTask?.cancel()
    streamTask = nil
    for task in indexTasks.values { task.cancel() }
    indexTasks.removeAll()
    let indexes = Array(fileIndexes.values)
    fileIndexes.removeAll()
    authorizedRoots.removeAll()
    conversation.clear()
    isStreaming = false
    Task {
      for index in indexes { await index.close() }
      await workflowRuntime.shutdown()
    }
  }

  func setHotKeyRecording(_ recording: Bool) {
    guard !isTerminated, isRecordingHotKey != recording else { return }
    isRecordingHotKey = recording
    syncQuickCommandHotKey()
  }

  func saveHotKeySettings(_ updated: QuickCommandHotKeySettings) {
    guard !isTerminated else { return }
    do {
      try hotKeyStore.save(updated)
      hotKeySettings = hotKeyStore.values
      syncQuickCommandHotKey()
    } catch {
      hotKeyErrorMessage = "快捷键无效，需包含 ⌘ / ⌃ / ⌥ 修饰键且不得占用系统保留快捷键。"
    }
  }

  func resetCorruptHotKeyStorage() {
    hotKeyStore.resetCorruptStorage()
    hotKeySettings = hotKeyStore.values
    syncQuickCommandHotKey()
  }

  func syncQuickCommandHotKey() {
    guard let hotKeyController else { return }
    guard !isTerminated, !hotKeyStore.requiresRecovery, !isRecordingHotKey, hotKeySettings.enabled
    else {
      hotKeyController.unregister()
      isHotKeyRegistered = false
      hotKeyErrorMessage =
        hotKeyStore.requiresRecovery ? "工作台快捷键配置损坏，已暂停注册（可点击恢复默认）。" : nil
      return
    }
    let ok = hotKeyController.register(shortcut: hotKeySettings.shortcut) { [weak self] in
      self?.onToggleQuickCommand?()
    }
    isHotKeyRegistered = ok
    hotKeyErrorMessage = ok ? nil : hotKeyController.registrationError
  }

  // MARK: - HUD Query & Candidate Evaluation

  func updateLiveInput(mode: QuickCommandMode, text: String, clipboardLocked: Bool) {
    searchTask?.cancel()
    statusBanner = nil

    switch mode {
    case .clipboardSearch:
      if clipboardLocked {
        candidates = []
        selectedIndex = 0
        return
      }
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        candidates = BuiltInToolsEngine.emptyStateCatalog()
        selectedIndex = 0
        return
      }
      if trimmed == "/pet" || trimmed.lowercased().hasPrefix("/pet ") {
        let query = trimmed.count > 4 ? String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces) : ""
        updatePetCandidates(query: query)
        return
      }
      if let match = BuiltInToolsEngine.evaluate(text) {
        switch match {
        case .candidates(let items):
          candidates = items
          selectedIndex = 0
        case .translate(let query, let preferYoudao):
          updateLiveTranslationCandidates(query: query, preferYoudao: preferYoudao)
        }
      } else {
        // Ordinary text falls back to Clipboard History on Return; show a clear 1-row hint.
        candidates = [
          CommandCandidateItem(
            id: "clip.search",
            title: "在剪贴板历史中搜索「\(trimmed)」",
            subtitle: "按 ↩ 打开剪贴板历史面板，或输入 /find / b64 / pwd / tr / = / @bot",
            badge: "剪贴板", icon: "list.clipboard")
        ]
        selectedIndex = 0
      }

    case .tool:
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        candidates = BuiltInToolsEngine.emptyStateCatalog().filter {
          !["cat.find", "cat.wf", "cat.bot"].contains($0.id)
        }
        selectedIndex = 0
      } else if let match = BuiltInToolsEngine.evaluate(text) {
        switch match {
        case .candidates(let items):
          candidates = items
          selectedIndex = 0
        case .translate(let query, let preferYoudao):
          updateLiveTranslationCandidates(query: query, preferYoudao: preferYoudao)
        }
      } else {
        candidates = BuiltInToolsEngine.emptyStateCatalog().filter {
          $0.title.localizedCaseInsensitiveContains(trimmed)
            || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
        selectedIndex = 0
      }

    case .fileSearch:
      scheduleFileSearch(queryText: text)

    case .workflow:
      updateWorkflowCandidates(queryText: text)

    case .bot:
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !gatewaySettings.isConfigured {
        candidates = [
          CommandCandidateItem(
            id: "bot.unconfigured",
            title: "尚未配置 OpenAI 兼容网关",
            subtitle: "按 ↩ 前往「设置 → 网关」配置接口地址、模型与 Keychain 密钥",
            badge: "需配置", icon: "network.badge.shield.half.filled",
            secondaryAction: .openSettings("gateway"))
        ]
      } else {
        candidates = [
          CommandCandidateItem(
            id: "bot.send",
            title: trimmed.isEmpty ? "输入问题后按 ↩ 询问 @bot" : "发送给 \(gatewaySettings.modelID)：\(trimmed)",
            subtitle: "网关：\(gatewaySettings.baseURL) · \(trustClassLabel(gatewaySettings.trustClass)) · Esc 取消",
            badge: "回车发送", icon: "sparkles")
        ]
      }
      selectedIndex = 0

    case .service:
      candidates = [
        CommandCandidateItem(
          id: "svc.open", title: "打开受管服务管理",
          subtitle: "按 ↩ 打开设置中的「服务」视图", badge: "服务", icon: "server.rack",
          secondaryAction: .openSettings("services"))
      ]
      selectedIndex = 0

    case .port:
      candidates = [
        CommandCandidateItem(
          id: "port.open", title: "打开本机端口审计与管理",
          subtitle: "按 ↩ 打开设置中的「端口」视图", badge: "端口", icon: "network",
          secondaryAction: .openSettings("ports"))
      ]
      selectedIndex = 0
    }
  }

  func moveSelection(delta: Int) {
    guard !candidates.isEmpty else {
      selectedIndex = 0
      return
    }
    let next = (selectedIndex + delta + candidates.count) % candidates.count
    selectedIndex = next
  }

  func clearStreamDrawer() {
    cancelActiveStream()
    streamTitle = nil
    streamOutput = ""
    streamError = nil
  }

  func cancelActiveStream() {
    if streamTask != nil {
      streamTask?.cancel()
      streamTask = nil
      isStreaming = false
      onCommandActivity?(false, nil)
    }
  }

  // MARK: - Candidate Execution (Primary / Secondary / Copy)

  /// Returns an optional command string to insert into the editor when selecting a catalog shortcut.
  @discardableResult
  func executePrimary(at index: Int? = nil, mode: QuickCommandMode, rawText: String) -> String? {
    let idx = index ?? selectedIndex

    // Direct submission for @bot or translation when triggered by Return
    if case .bot = mode {
      if !gatewaySettings.isConfigured {
        onOpenSettingsPane?(.gateway)
        onDismissPanel?()
        return nil
      }
      let prompt = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
      if !prompt.isEmpty {
        askBot(prompt)
      }
      return nil
    }

    if case .service = mode {
      onOpenServices?()
      onDismissPanel?()
      return nil
    }
    if case .port = mode {
      onOpenPorts?()
      onDismissPanel?()
      return nil
    }

    guard candidates.indices.contains(idx) else { return nil }
    let item = candidates[idx]

    if let insert = item.insertCommandText {
      return insert
    }
    if item.id == "pet.market.open" {
      onOpenPetMarket?()
      onDismissPanel?()
      return nil
    }
    if item.id.hasPrefix("pet.select.") {
      let packID = String(item.id.dropFirst("pet.select.".count))
      onSelectPetPack?(packID)
      statusBanner = "已切换桌宠：\(item.title)"
      onDismissPanel?()
      return nil
    }
    if item.id == "fs.chooseRoot" {
      chooseFileSearchRoot()
      return nil
    }
    if item.id == "bot.unconfigured" || item.id == "tr.configure" {
      onOpenSettingsPane?(.gateway)
      onDismissPanel?()
      return nil
    }
    if item.id == "tr.run.llm", let query = item.copyValue {
      runGatewayTranslation(query)
      return nil
    }
    if item.id == "tr.run.youdao", let query = item.copyValue {
      runYoudaoTranslation(query)
      return nil
    }
    if item.id.hasPrefix("wf.run.") {
      let presetID = String(item.id.dropFirst("wf.run.".count))
      if let preset = workflowPresets.first(where: { $0.id == presetID }) {
        let payload = workflowInputPayload(from: rawText, alias: preset.commandAlias)
        runWorkflowPreset(preset, input: payload, inHUD: true)
      }
      return nil
    }

    if let fileDTO = item.fileResult {
      let parsedMode = (try? FileSearchQuery.parse(rawText).mode) ?? .name
      let action: FileAction = parsedMode == .reveal ? .reveal : .open
      performFileAction(action, result: fileDTO)
      return nil
    }

    if let copyVal = item.copyValue {
      copyToPasteboard(copyVal, secretTransient: item.isSecretTransient)
      return nil
    }

    if case .openSettings(let paneName) = item.secondaryAction {
      openSettingsByName(paneName)
      onDismissPanel?()
    }
    return nil
  }

  func executeSecondary(at index: Int? = nil) {
    let idx = index ?? selectedIndex
    guard candidates.indices.contains(idx) else { return }
    let item = candidates[idx]
    switch item.secondaryAction {
    case .none:
      if let fileDTO = item.fileResult {
        performFileAction(.reveal, result: fileDTO)
      }
    case .revealInFinder:
      if let fileDTO = item.fileResult {
        performFileAction(.reveal, result: fileDTO)
      }
    case .copyPath:
      if let fileDTO = item.fileResult {
        performFileAction(.copyPath, result: fileDTO)
      }
    case .copyAlternate(let value, _, let isSecret):
      copyToPasteboard(value, secretTransient: isSecret)
    case .openSettings(let paneName):
      openSettingsByName(paneName)
      onDismissPanel?()
    case .insertCommand:
      break
    }
  }

  func copySelected(at index: Int? = nil) {
    let idx = index ?? selectedIndex
    if candidates.indices.contains(idx) {
      let item = candidates[idx]
      if let fileDTO = item.fileResult {
        performFileAction(.copyPath, result: fileDTO)
        return
      }
      if let value = item.copyValue {
        copyToPasteboard(value, secretTransient: item.isSecretTransient)
        return
      }
    }
    if !streamOutput.isEmpty {
      copyToPasteboard(streamOutput, secretTransient: false)
    }
  }

  func copyToPasteboard(_ text: String, secretTransient: Bool) {
    let ok = SystemClipboardPasteboard.writeTransient(text, concealed: secretTransient)
    if ok {
      statusBanner = secretTransient ? "已安全复制（不进入剪贴板历史）" : "已复制到剪贴板"
      onCopyToast?(statusBanner ?? "")
    } else {
      statusBanner = "复制失败"
    }
  }

  private func updatePetCandidates(query: String) {
    let packs = petCatalogProvider?() ?? []
    let lowered = query.lowercased()
    var items: [CommandCandidateItem] = []
    for pack in packs {
      if lowered.isEmpty
        || pack.name.lowercased().contains(lowered)
        || pack.id.lowercased().contains(lowered)
        || pack.author.lowercased().contains(lowered)
      {
        items.append(
          CommandCandidateItem(
            id: "pet.select.\(pack.id)",
            title: pack.name,
            subtitle: pack.isActive ? "当前使用中 · 作者：\(pack.author)" : "按 ↩ 切换并启用 · 作者：\(pack.author)",
            badge: pack.isActive ? "使用中" : "切换",
            icon: "pawprint.fill"
          )
        )
      }
    }
    items.append(
      CommandCandidateItem(
        id: "pet.market.open",
        title: "打开开源桌宠市场（浏览并一键安装）",
        subtitle: "内置 Awesome Codex Pet (388) 与 Petdex (5,400+)，支持自定义源与 ~/.codex/pets 只读导入",
        badge: "市场",
        icon: "globe"
      )
    )
    candidates = items
    selectedIndex = 0
  }

  private func openSettingsByName(_ name: String) {
    switch name {
    case "gateway": onOpenSettingsPane?(.gateway)
    case "fileSearch": onOpenSettingsPane?(.fileSearch)
    case "workflow": onOpenSettingsPane?(.workflow)
    case "services": onOpenServices?()
    case "ports": onOpenPorts?()
    default: onOpenSettingsPane?(.general)
    }
  }

  // MARK: - File Search Management

  private func restoreSavedRoots() {
    guard !fileSearchStore.requiresRecovery else {
      fileSearchStatusMessage = "目录授权配置已损坏，已暂停文件搜索（请在设置中重置）。"
      return
    }
    rootStates = []
    authorizedRoots = [:]
    fileIndexes = [:]
    for saved in fileSearchStore.roots {
      let url = URL(fileURLWithPath: saved.normalizedPath, isDirectory: true)
      do {
        let verified = try FileSearchRoot.authorize(directory: url)
        guard verified.snapshot.device == saved.identitySnapshot.device,
          verified.snapshot.inode == saved.identitySnapshot.inode,
          verified.snapshot.owner == saved.identitySnapshot.owner
        else {
          rootStates.append(
            RootRuntimeState(
              id: saved.id, path: saved.normalizedPath, status: .permissionDenied,
              entryCount: 0, skippedCount: 0, message: "目录身份已变化，请重新授权"))
          continue
        }
        authorizedRoots[verified.id] = verified
        let index = FileSearchIndex(root: verified)
        fileIndexes[verified.id] = index
        rootStates.append(
          RootRuntimeState(
            id: verified.id, path: verified.url.path, status: .indexing,
            entryCount: 0, skippedCount: 0, message: "正在建立元数据索引…"))
        startIndexing(rootID: verified.id, index: index)
      } catch {
        rootStates.append(
          RootRuntimeState(
            id: saved.id, path: saved.normalizedPath, status: .permissionDenied,
            entryCount: 0, skippedCount: 0, message: "目录不可访问或已移动，请重新选择"))
      }
    }
    updateFileSearchSummaryMessage()
  }

  func chooseFileSearchRoot() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    panel.prompt = "授权目录"
    panel.message = "仅索引所选目录的文件名与元数据，不读取文件内容；系统自动排除 ~/.ssh、.env 等敏感文件。"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    authorizeFileSearchRoot(url: url)
  }

  func authorizeFileSearchRoot(url: URL) {
    do {
      let authorized = try FileSearchRoot.authorize(directory: url)
      if let existing = fileSearchStore.roots.first(where: { $0.normalizedPath == authorized.url.path }) {
        rebuildFileSearchRoot(id: existing.id)
        return
      }
      var next = fileSearchStore.roots
      next.append(
        SavedFileSearchRoot(
          id: authorized.id, normalizedPath: authorized.url.path,
          identitySnapshot: authorized.snapshot))
      try fileSearchStore.save(next)
      authorizedRoots[authorized.id] = authorized
      let index = FileSearchIndex(root: authorized)
      fileIndexes[authorized.id] = index
      rootStates.append(
        RootRuntimeState(
          id: authorized.id, path: authorized.url.path, status: .indexing,
          entryCount: 0, skippedCount: 0, message: "正在建立元数据索引…"))
      startIndexing(rootID: authorized.id, index: index)
      updateFileSearchSummaryMessage()
    } catch {
      fileSearchStatusMessage = "无法授权该目录（拒绝系统根目录、整个主目录、符号链接或敏感目录）。"
      statusBanner = fileSearchStatusMessage
    }
  }

  func rebuildFileSearchRoot(id: UUID) {
    guard let index = fileIndexes[id] else { return }
    if let i = rootStates.firstIndex(where: { $0.id == id }) {
      rootStates[i].status = .indexing
      rootStates[i].message = "正在重建元数据索引…"
    }
    startIndexing(rootID: id, index: index)
  }

  func revokeFileSearchRoot(id: UUID) {
    indexTasks[id]?.cancel()
    indexTasks.removeValue(forKey: id)
    if let index = fileIndexes.removeValue(forKey: id) {
      Task { await index.close() }
    }
    authorizedRoots.removeValue(forKey: id)
    rootStates.removeAll { $0.id == id }
    let remaining = fileSearchStore.roots.filter { $0.id != id }
    try? fileSearchStore.save(remaining)
    updateFileSearchSummaryMessage()
  }

  private func startIndexing(rootID: UUID, index: FileSearchIndex) {
    indexTasks[rootID]?.cancel()
    indexTasks[rootID] = Task { [weak self] in
      do {
        let snapshot = try await index.rebuild(generation: nil)
        guard let self, !Task.isCancelled else { return }
        if let i = self.rootStates.firstIndex(where: { $0.id == rootID }) {
          self.rootStates[i].status = snapshot.status
          self.rootStates[i].entryCount = snapshot.entryCount
          self.rootStates[i].skippedCount = snapshot.skippedCount
          self.rootStates[i].message =
            snapshot.status == .ready
            ? "就绪（\(snapshot.entryCount) 项元数据，仅驻内存）"
            : "已索引 \(snapshot.entryCount) 项（跳过 \(snapshot.skippedCount) 个软链/硬链或排除项）"
        }
        self.updateFileSearchSummaryMessage()
      } catch is CancellationError {
        return
      } catch {
        guard let self, !Task.isCancelled else { return }
        if let i = self.rootStates.firstIndex(where: { $0.id == rootID }) {
          self.rootStates[i].status = .failed
          self.rootStates[i].message = "索引失败，请重新授权目录"
        }
        self.updateFileSearchSummaryMessage()
      }
    }
  }

  private func updateFileSearchSummaryMessage() {
    if rootStates.isEmpty {
      fileSearchStatusMessage = "尚未授权目录，点击「添加授权目录」后即可在面板使用 /find 搜索。"
    } else {
      let total = rootStates.reduce(0) { $0 + $1.entryCount }
      fileSearchStatusMessage = "已授权 \(rootStates.count) 个目录，内存元数据共 \(total) 项（退出自动清除）。"
    }
  }

  private func scheduleFileSearch(queryText: String) {
    if authorizedRoots.isEmpty {
      candidates = [
        CommandCandidateItem(
          id: "fs.chooseRoot",
          title: "尚未授权文件搜索目录 — 按 ↩ 选择目录",
          subtitle: "仅索引所选目录的文件名与元数据（强制排除 ~/.ssh / .env / *.key）",
          badge: "授权", icon: "folder.badge.plus",
          secondaryAction: .openSettings("fileSearch"))
      ]
      selectedIndex = 0
      return
    }
    searchGeneration &+= 1
    let gen = searchGeneration
    let rootsSnapshot = authorizedRoots
    let indexesSnapshot = fileIndexes
    searchTask = Task { [weak self] in
      do {
        let parsed = try FileSearchQuery.parse(queryText, limit: 30)
        var collected: [(FileSearchResult, String)] = []
        for (rootID, root) in rootsSnapshot {
          guard !Task.isCancelled else { return }
          guard let index = indexesSnapshot[rootID] else { continue }
          if let hits = try? await index.search(parsed, generation: gen) {
            let rootName = root.url.lastPathComponent
            collected.append(contentsOf: hits.map { ($0, rootName) })
          }
        }
        guard let self, !Task.isCancelled, self.searchGeneration == gen else { return }
        collected.sort { lhs, rhs in
          if lhs.0.score != rhs.0.score { return lhs.0.score > rhs.0.score }
          return lhs.0.dto.relativePath < rhs.0.dto.relativePath
        }
        let top = collected.prefix(30)
        if top.isEmpty {
          self.candidates = [
            CommandCandidateItem(
              id: "fs.empty",
              title: queryText.isEmpty ? "输入文件名、/ 或 ~ 开始查找" : "未找到匹配「\(queryText)」的文件",
              subtitle: "已搜索 \(rootsSnapshot.count) 个授权目录 · 支持 open / find / *通配",
              badge: "文件", icon: "magnifyingglass",
              secondaryAction: .openSettings("fileSearch"))
          ]
        } else {
          self.candidates = top.map { result, rootName in
            let dto = result.dto
            let badgeText: String = parsed.mode == .reveal ? "Finder 定位" : (dto.kind == .directory ? "目录" : "文件")
            return CommandCandidateItem(
              id: "fs.\(dto.id.uuidString)",
              title: dto.displayName,
              subtitle: "\(rootName)/\(dto.relativePath) · ↩ \(parsed.mode == .reveal ? "在 Finder 中显示" : "打开") · ⌘↩ 定位 · ⌘C 复制路径",
              badge: badgeText,
              icon: dto.kind == .directory ? "folder.fill" : "doc.text",
              secondaryAction: .revealInFinder,
              fileResult: dto)
          }
        }
        self.selectedIndex = 0
      } catch {
        guard let self, !Task.isCancelled, self.searchGeneration == gen else { return }
        self.candidates = [
          CommandCandidateItem(
            id: "fs.invalid", title: "查询路径非法（禁止 .. 越界或 NUL）",
            subtitle: "请在已授权目录范围内搜索", badge: "受限", icon: "exclamationmark.triangle")
        ]
        self.selectedIndex = 0
      }
    }
  }

  func performFileAction(_ action: FileAction, result: FileSearchResultDTO) {
    guard let index = fileIndexes[result.rootID] else {
      statusBanner = "目录授权已失效，请重新选择目录"
      return
    }
    Task { [weak self] in
      let executor = FileActionExecutor(
        openURL: { url in NSWorkspace.shared.open(url) },
        revealURL: { url in
          NSWorkspace.shared.activateFileViewerSelecting([url])
          return true
        },
        copyPath: { path in
          SystemClipboardPasteboard.writeTransient(path, concealed: false)
        })
      do {
        let outcome = try await index.execute(action, result: result, using: executor)
        guard let self else { return }
        switch outcome {
        case .opened:
          self.statusBanner = "已打开 \(result.displayName)"
          self.onDismissPanel?()
        case .revealed:
          self.statusBanner = "已在 Finder 中定位 \(result.displayName)"
          self.onDismissPanel?()
        case .copiedPath:
          self.statusBanner = "已复制路径（不进剪贴板历史）"
        }
      } catch {
        self?.statusBanner = "操作被拒绝：文件已变化、为可执行文件或不在安全类型白名单"
      }
    }
  }

  // MARK: - 3-Tier Translation (L0 Native Dictionary -> L1 OpenAI Gateway -> L2 Optional Youdao)

  private func updateLiveTranslationCandidates(query: String, preferYoudao: Bool) {
    guard !query.isEmpty else {
      candidates = [
        CommandCandidateItem(
          id: "tr.prompt",
          title: preferYoudao ? "输入中英文以查词或有道翻译" : "输入中英文以查词或翻译",
          subtitle: "L0 本机词典即时离线查词 · L1 OpenAI 网关 · L2 可选有道智云",
          badge: "翻译", icon: "character.book.closed")
      ]
      selectedIndex = 0
      return
    }

    var items: [CommandCandidateItem] = []

    // L0: Native macOS Dictionary (zero network, zero TCC, instant offline lookup)
    if let dictText = lookupNativeDictionary(query) {
      let firstLine = dictText.split(separator: "\n").first.map(String.init) ?? dictText
      items.append(
        CommandCandidateItem(
          id: "tr.l0.dict",
          title: String(firstLine.prefix(96)),
          subtitle: "macOS 本机词典（离线 0ms）· ↩ 复制释义",
          badge: "本机词典", icon: "book.closed.fill",
          copyValue: dictText))
    }

    let dir = TranslationLanguageDetector.detectDirection(for: query)

    // L2: Optional Youdao Zhiyun v3 (prioritized when user typed `yd `)
    let youdaoReady = gatewaySettings.youdaoEnabled && hasStoredYoudaoKeys
    let youdaoItem = CommandCandidateItem(
      id: "tr.run.youdao",
      title: "使用有道智云翻译「\(String(query.prefix(48)))」",
      subtitle: "\(dir.displayBadge) · 按 ↩ 发起 HTTPS v3 签名请求",
      badge: "有道", icon: "globe.asia.australia",
      copyValue: query)

    // L1: OpenAI-Compatible Gateway translation
    let llmReady = gatewaySettings.isConfigured && hasStoredGatewayKey
    let llmItem = CommandCandidateItem(
      id: "tr.run.llm",
      title: "使用 \(gatewaySettings.modelID.isEmpty ? "AI 网关" : gatewaySettings.modelID) 翻译「\(String(query.prefix(48)))」",
      subtitle: "\(dir.displayBadge) · 流式译文与例句 · 按 ↩ 执行",
      badge: "AI 翻译", icon: "sparkles",
      copyValue: query)

    if preferYoudao {
      if youdaoReady { items.append(youdaoItem) }
      if llmReady { items.append(llmItem) }
    } else {
      if llmReady { items.append(llmItem) }
      if youdaoReady { items.append(youdaoItem) }
    }

    if !llmReady && !youdaoReady {
      items.append(
        CommandCandidateItem(
          id: "tr.configure",
          title: "配置 OpenAI 兼容网关或有道智云密钥以翻译长句",
          subtitle: "按 ↩ 打开「设置 → 网关」填入接口地址或有道 AppKey/AppSecret（存 Keychain）",
          badge: "去配置", icon: "slider.horizontal.3",
          secondaryAction: .openSettings("gateway")))
    }

    candidates = items
    selectedIndex = 0
  }

  private func lookupNativeDictionary(_ term: String) -> String? {
    let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 48, !trimmed.contains("\n") else { return nil }
    let cfTerm = trimmed as CFString
    let range = CFRange(location: 0, length: CFStringGetLength(cfTerm))
    guard let unmanaged = DCSCopyTextDefinition(nil, cfTerm, range) else { return nil }
    let raw = unmanaged.takeRetainedValue() as String
    let cleaned = GatewayTextSanitizer.sanitize(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty else { return nil }
    return String(cleaned.prefix(600))
  }

  private func runYoudaoTranslation(_ query: String) {
    cancelActiveStream()
    streamTitle = "有道智云翻译 · \(TranslationLanguageDetector.detectDirection(for: query).displayBadge)"
    streamOutput = ""
    streamError = nil
    isStreaming = true
    onCommandActivity?(true, nil)

    let appKeyKey = gatewaySettings.youdaoAppKeyCredentialKey
    let appSecretKey = gatewaySettings.youdaoAppSecretCredentialKey
    streamTask = Task { [weak self] in
      guard let self else { return }
      do {
        let appKey = try await self.credentialStore.credential(for: appKeyKey)
        let appSecret = try await self.credentialStore.credential(for: appSecretKey)
        let client = YoudaoTranslateClient()
        let result = try await client.translate(query, appKey: appKey, appSecret: appSecret)
        guard !Task.isCancelled else { return }
        var lines = [result.translation]
        if let phonetic = result.phonetic, !phonetic.isEmpty {
          lines.append("音标：/\(phonetic)/")
        }
        if !result.explains.isEmpty {
          lines.append(contentsOf: result.explains.map { "• \($0)" })
        }
        self.streamOutput = lines.joined(separator: "\n")
        self.isStreaming = false
        self.onCommandActivity?(false, "youdao.\(UUID().uuidString)")
      } catch is CancellationError {
        self.isStreaming = false
        self.onCommandActivity?(false, nil)
      } catch YoudaoTranslateError.blockedSensitiveContent {
        self.isStreaming = false
        self.streamError = "检测到疑似密钥或凭据，已阻断外发翻译。"
        self.onCommandActivity?(false, nil)
      } catch {
        self.isStreaming = false
        self.streamError = "有道翻译失败（\(String(describing: error))），请检查密钥与网络。"
        self.onCommandActivity?(false, nil)
      }
    }
  }

  private func runGatewayTranslation(_ query: String) {
    guard let messages = try? TranslationLanguageDetector.llmMessages(for: query) else {
      streamError = "翻译文本超出长度上限。"
      return
    }
    runGatewayChat(
      title: "AI 翻译 · \(TranslationLanguageDetector.detectDirection(for: query).displayBadge)",
      messages: messages)
  }

  // MARK: - Built-in Workflows

  private func updateWorkflowCandidates(queryText: String) {
    let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    let firstWord = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)?.lowercased() ?? ""
    let matching = workflowPresets.filter { preset in
      if trimmed.isEmpty { return true }
      return preset.commandAlias.lowercased().hasPrefix(firstWord)
        || preset.name.localizedCaseInsensitiveContains(firstWord)
    }
    let list = matching.isEmpty ? workflowPresets : matching
    candidates = list.map { preset in
      let isApproved = approvedWorkflowIDs.contains(preset.manifest.id)
      let payload = workflowInputPayload(from: queryText, alias: preset.commandAlias)
      let sub =
        payload.isEmpty
        ? "\(preset.subtitle) · 用法：/wf \(preset.commandAlias) <输入文本>"
        : "\(preset.subtitle) · 按 ↩ 执行（\(payload.utf8.count) B）"
      return CommandCandidateItem(
        id: "wf.run.\(preset.id)",
        title: "\(preset.commandAlias) — \(preset.name)",
        subtitle: sub,
        badge: isApproved ? "已授权" : "首次运行授权",
        icon: "flowchart",
        secondaryAction: .openSettings("workflow"))
    }
    selectedIndex = 0
  }

  private func workflowInputPayload(from rawText: String, alias: String) -> String {
    let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let prefix = alias + " "
    if trimmed.lowercased().hasPrefix(prefix.lowercased()) {
      return String(trimmed.dropFirst(prefix.count))
    }
    if trimmed.lowercased() == alias.lowercased() { return "" }
    return trimmed
  }

  func approveWorkflowPreset(_ preset: BuiltInWorkflowPreset) {
    Task { [weak self] in
      guard let self else { return }
      try? await self.workflowRuntime.approve(
        preset.manifest,
        reviewedDigest: preset.manifest.stableDigest,
        approvedNodeIDs: Set(preset.manifest.nodes.map(\.id)),
        permissions: preset.manifest.permissions)
      self.approvedWorkflowIDs.insert(preset.manifest.id)
    }
  }

  func revokeWorkflowPreset(_ preset: BuiltInWorkflowPreset) {
    Task { [weak self] in
      guard let self else { return }
      await self.workflowRuntime.revoke(workflowID: preset.manifest.id)
      self.approvedWorkflowIDs.remove(preset.manifest.id)
    }
  }

  func runWorkflowPreset(_ preset: BuiltInWorkflowPreset, input: String, inHUD: Bool) {
    let actualInput = input.isEmpty ? (NSPasteboard.general.string(forType: .string) ?? "") : input
    guard !actualInput.isEmpty else {
      if inHUD {
        statusBanner = "请在 /wf \(preset.commandAlias) 后输入文本，或先复制文本再运行。"
      } else {
        workflowTestStatus = "请输入测试文本。"
      }
      return
    }
    onCommandActivity?(true, nil)
    Task { [weak self] in
      guard let self else { return }
      do {
        if !self.approvedWorkflowIDs.contains(preset.manifest.id) {
          try await self.workflowRuntime.approve(
            preset.manifest,
            reviewedDigest: preset.manifest.stableDigest,
            approvedNodeIDs: Set(preset.manifest.nodes.map(\.id)),
            permissions: preset.manifest.permissions)
          self.approvedWorkflowIDs.insert(preset.manifest.id)
        }
        let result = try await self.workflowRuntime.run(
          preset.manifest, input: actualInput, origin: .userLiteral)
        let history = await self.workflowRuntime.recentRuns()
        self.workflowRunHistory = history
        if inHUD {
          self.streamTitle = "工作流 · \(preset.name)"
          self.streamOutput = GatewayTextSanitizer.sanitize(result.output)
          self.streamError = nil
          self.isStreaming = false
          self.statusBanner = "工作流完成（\(result.record.nodeCount) 个节点），按 ⌘C 复制结果"
        } else {
          self.workflowTestOutput = GatewayTextSanitizer.sanitize(result.output)
          self.workflowTestStatus = "执行成功（\(result.record.nodeCount) 节点）"
        }
        self.onCommandActivity?(false, "wf.\(result.runID.uuidString)")
      } catch {
        let history = await self.workflowRuntime.recentRuns()
        self.workflowRunHistory = history
        let msg = "工作流执行失败（\(String(describing: error))）"
        if inHUD {
          self.streamTitle = "工作流 · \(preset.name)"
          self.streamError = msg
          self.isStreaming = false
        } else {
          self.workflowTestStatus = msg
        }
        self.onCommandActivity?(false, nil)
      }
    }
  }

  // MARK: - OpenAI-Compatible Gateway & @bot

  func refreshCredentialIndicators() {
    let settings = gatewaySettings
    Task { [weak self] in
      guard let self else { return }
      if let profile = try? settings.makeProfile() {
        let key = GatewayCredentialKey(profile: profile)
        let ok = (try? await self.credentialStore.credential(for: key)) != nil
        self.hasStoredGatewayKey = ok
      } else {
        self.hasStoredGatewayKey = false
      }
      let ydKey = (try? await self.credentialStore.credential(for: settings.youdaoAppKeyCredentialKey)) != nil
      let ydSec = (try? await self.credentialStore.credential(for: settings.youdaoAppSecretCredentialKey)) != nil
      self.hasStoredYoudaoKeys = ydKey && ydSec
    }
  }

  func saveGatewayConfiguration(
    updated: StoredGatewaySettings,
    newAPIKey: String?,
    youdaoAppKey: String?,
    youdaoAppSecret: String?
  ) {
    var next = updated
    if next.baseURL != gatewaySettings.baseURL || next.modelID != gatewaySettings.modelID
      || next.trustClass != gatewaySettings.trustClass
      || next.authorizedAddresses != gatewaySettings.authorizedAddresses
    {
      next.endpointRevision &+= 1
      conversation.clear()
      discoveredModels = []
    }
    if next.trustClass != .privateGateway {
      next.authorizedAddresses = []
    }
    do {
      // Remove stale Keychain entry if URL changed
      if let oldProfile = try? gatewaySettings.makeProfile(),
        gatewaySettings.baseURL != next.baseURL
      {
        try? credentialStore.removeValue(for: GatewayCredentialKey(profile: oldProfile))
      }
      if next.isConfigured {
        let validatedProfile = try next.makeProfile()
        if let apiKey = newAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
          try credentialStore.set(apiKey, for: GatewayCredentialKey(profile: validatedProfile))
        }
      }
      if let ydKey = youdaoAppKey?.trimmingCharacters(in: .whitespacesAndNewlines), !ydKey.isEmpty {
        try credentialStore.set(ydKey, for: next.youdaoAppKeyCredentialKey)
      }
      if let ydSec = youdaoAppSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !ydSec.isEmpty {
        try credentialStore.set(ydSec, for: next.youdaoAppSecretCredentialKey)
      }
      try gatewayStore.save(next)
      gatewaySettings = next
      gatewayStatusMessage = "配置已保存（密钥仅存储在系统 Keychain）。"
      refreshCredentialIndicators()
    } catch {
      gatewayStatusMessage = "保存失败：请检查 HTTPS 地址、信任分类（禁止未分类）及合法模型名（\(String(describing: error))）。"
    }
  }

  func clearGatewayCredentials() {
    if let profile = try? gatewaySettings.makeProfile() {
      try? credentialStore.removeValue(for: GatewayCredentialKey(profile: profile))
    }
    try? credentialStore.removeValue(for: gatewaySettings.youdaoAppKeyCredentialKey)
    try? credentialStore.removeValue(for: gatewaySettings.youdaoAppSecretCredentialKey)
    refreshCredentialIndicators()
    gatewayStatusMessage = "已从系统 Keychain 清除网关与有道密钥。"
  }

  func testGatewayAndRefreshModels() {
    guard gatewaySettings.isConfigured else {
      gatewayStatusMessage = "请先填写 HTTPS Base URL、信任分类与默认模型名。"
      return
    }
    isTestingGateway = true
    gatewayStatusMessage = "正在测试连接并获取模型列表…"
    let settings = gatewaySettings
    Task { [weak self] in
      guard let self else { return }
      do {
        let profile = try settings.makeProfile()
        let evidence = try Self.resolveEndpointEvidence(for: profile, trustClass: settings.trustClass)
        let client = OpenAICompatibleGateway(
          transport: EphemeralHTTPSGatewayTransport(profile: profile, expectedEvidence: evidence),
          credentials: self.credentialStore)
        let models = try await client.models(profile: profile, endpointEvidence: evidence)
        self.discoveredModels = models.map(\.id)
        self.isTestingGateway = false
        self.gatewayStatusMessage =
          models.isEmpty ? "连接成功，但服务端未返回模型列表（可手填模型 ID）。" : "连接成功，发现 \(models.count) 个模型。"
      } catch {
        self.isTestingGateway = false
        self.gatewayStatusMessage = "连接测试失败（\(String(describing: error))）。"
      }
    }
  }

  func askBot(_ prompt: String) {
    let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    guard ClipboardSecretScanner.shared.firstMatch(in: trimmed) == nil else {
      streamTitle = "@bot 安全拦截"
      streamOutput = ""
      streamError = "检测到疑似密钥/口令，EgressGate 已阻止出站发送。"
      return
    }
    do {
      let msg = try OpenAIChatMessage(role: "user", content: trimmed)
      var turnMessages = conversation.messages
      if turnMessages.isEmpty {
        turnMessages.append(
          try OpenAIChatMessage(
            role: "system",
            content: "你是 MacDevPilot 简洁高效的本地技术助手。请用中文简明直接回答，避免冗长客套。"))
      }
      turnMessages.append(msg)
      runGatewayChat(title: "@bot · \(gatewaySettings.modelID)", messages: turnMessages, saveToHistory: msg)
    } catch {
      streamError = "请求构造失败（长度超限或非法字符）。"
    }
  }

  func clearBotConversation() {
    conversation.clear()
    clearStreamDrawer()
    statusBanner = "已清空 @bot 内存对话历史"
  }

  private func runGatewayChat(
    title: String, messages: [OpenAIChatMessage], saveToHistory userMessage: OpenAIChatMessage? = nil
  ) {
    cancelActiveStream()
    guard gatewaySettings.isConfigured else {
      streamTitle = title
      streamError = "尚未配置 OpenAI 兼容网关，请前往「设置 → 网关」。"
      return
    }
    streamTitle = title
    streamOutput = ""
    streamError = nil
    isStreaming = true
    onCommandActivity?(true, nil)

    let settings = gatewaySettings
    streamTask = Task { [weak self] in
      guard let self else { return }
      do {
        let profile = try settings.makeProfile()
        let evidence = try Self.resolveEndpointEvidence(for: profile, trustClass: settings.trustClass)
        let client = OpenAICompatibleGateway(
          transport: EphemeralHTTPSGatewayTransport(profile: profile, expectedEvidence: evidence),
          credentials: self.credentialStore)
        let finalText: String
        if profile.streamMode == .enabled {
          let chunks = try await client.stream(
            profile: profile, messages: messages, origin: .userLiteral, endpointEvidence: evidence)
          finalText = chunks.joined()
          self.streamOutput = finalText
        } else {
          let response = try await client.complete(
            profile: profile, messages: messages, origin: .userLiteral, endpointEvidence: evidence)
          finalText = response.content
          self.streamOutput = finalText
        }
        guard !Task.isCancelled else { return }
        if let userMessage, let reply = try? OpenAIChatMessage(role: "assistant", content: finalText) {
          self.conversation.append(userMessage)
          self.conversation.append(reply)
        }
        self.isStreaming = false
        self.onCommandActivity?(false, "bot.\(UUID().uuidString)")
      } catch is CancellationError {
        self.isStreaming = false
        self.onCommandActivity?(false, nil)
      } catch {
        self.isStreaming = false
        self.streamError = "网关请求失败（\(String(describing: error))），请检查地址、密钥与信任分类。"
        self.onCommandActivity?(false, nil)
      }
    }
  }

  /// Resolves real DNS addresses for the endpoint host via POSIX `getaddrinfo` (no fabricated IPs)
  /// and never claims unverified on-device forwarding proofs.
  private static func resolveEndpointEvidence(
    for profile: GatewayProfile, trustClass: GatewayTrustClass
  ) throws -> GatewayEndpointEvidence {
    guard let url = URL(string: profile.baseURL), let host = url.host?.lowercased(), !host.isEmpty
    else { throw GatewayURLPolicyError.invalidURL }
    let addresses = resolveHostAddresses(host)
    guard let first = addresses.first else {
      throw GatewayURLPolicyError.endpointNotBound
    }
    return GatewayEndpointEvidence(
      baseURL: url,
      resolvedAddresses: addresses,
      connectedAddress: first,
      tlsServerName: host,
      usedProxy: false,
      endpointRevision: profile.endpointRevision,
      addressBindingVerified: true,
      verifiedLocalModelID: nil,
      forwardingDisabled: false)
  }

  private static func resolveHostAddresses(_ host: String) -> [String] {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    var res: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &res) == 0, let head = res else { return [] }
    defer { freeaddrinfo(head) }
    var out: [String] = []
    var cur: UnsafeMutablePointer<addrinfo>? = head
    while let node = cur {
      var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      if let addr = node.pointee.ai_addr,
        getnameinfo(addr, node.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
      {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let ip = String(decoding: bytes, as: UTF8.self)
        if !ip.isEmpty && !out.contains(ip) { out.append(ip) }
      }
      cur = node.pointee.ai_next
    }
    return out
  }

  private func trustClassLabel(_ cls: GatewayTrustClass) -> String {
    switch cls {
    case .unclassified: "未分类（禁用）"
    case .onDevice: "本机端侧"
    case .privateGateway: "私有网关"
    case .publicCloud: "公网云端"
    }
  }
}

/// Ephemeral, no-proxy, no-cookie, no-redirect HTTPS transport that fails closed unless
/// `URLSessionTaskTransactionMetrics` confirms a non-proxy connection to a verified peer IP
/// matching both the preflight-resolved set and `GatewayConnectionPolicy`.
struct EphemeralHTTPSGatewayTransport: GatewayTransport {
  let profile: GatewayProfile
  let expectedEvidence: GatewayEndpointEvidence

  static func verifyPeerMetrics(
    hasMetrics: Bool,
    remoteAddress: String?,
    usedProxy: Bool,
    profile: GatewayProfile,
    expectedEvidence: GatewayEndpointEvidence
  ) throws {
    guard hasMetrics, !usedProxy,
      let connectedIP = remoteAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
      !connectedIP.isEmpty
    else {
      throw GatewayTransportError.endpointNotBound
    }
    let normalizedResolved = Set(expectedEvidence.resolvedAddresses.map { $0.lowercased() })
    guard normalizedResolved.contains(connectedIP.lowercased()) else {
      throw GatewayTransportError.endpointNotBound
    }
    let actualEvidence = GatewayEndpointEvidence(
      baseURL: expectedEvidence.baseURL,
      resolvedAddresses: [connectedIP],
      connectedAddress: connectedIP,
      tlsServerName: expectedEvidence.tlsServerName,
      usedProxy: false,
      endpointRevision: expectedEvidence.endpointRevision,
      addressBindingVerified: true,
      verifiedLocalModelID: nil,
      forwardingDisabled: false)
    do {
      try GatewayConnectionPolicy.validate(
        profile: profile, evidence: actualEvidence, origins: [.userLiteral])
    } catch {
      throw GatewayTransportError.endpointNotBound
    }
  }

  private final class VerifiedSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _hasMetrics = false
    private var _remoteAddress: String?
    private var _usedProxy = false

    var hasMetrics: Bool {
      lock.lock()
      defer { lock.unlock() }
      return _hasMetrics
    }

    var remoteAddress: String? {
      lock.lock()
      defer { lock.unlock() }
      return _remoteAddress
    }

    var usedProxy: Bool {
      lock.lock()
      defer { lock.unlock() }
      return _usedProxy
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
      nil
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      didFinishCollecting metrics: URLSessionTaskMetrics
    ) {
      guard let tx = metrics.transactionMetrics.last else { return }
      lock.lock()
      _hasMetrics = true
      _remoteAddress = tx.remoteAddress
      _usedProxy = tx.isProxyConnection
      lock.unlock()
    }
  }

  func send(_ request: GatewayHTTPRequest) async throws -> GatewayHTTPResponse {
    guard request.url.scheme?.lowercased() == "https" else {
      throw GatewayTransportError.endpointNotBound
    }
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.timeoutIntervalForRequest = GatewayLimits.idleTimeout
    config.timeoutIntervalForResource = GatewayLimits.sessionTimeout

    let delegate = VerifiedSessionDelegate()
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }

    var urlRequest = URLRequest(url: request.url, timeoutInterval: GatewayLimits.sessionTimeout)
    urlRequest.httpMethod = request.method
    urlRequest.httpBody = request.body.isEmpty ? nil : request.body
    for (k, v) in request.headers {
      urlRequest.setValue(v, forHTTPHeaderField: k)
    }

    do {
      let (data, response) = try await session.data(for: urlRequest)
      guard let http = response as? HTTPURLResponse else {
        throw GatewayTransportError.transport
      }
      // Fail closed when transaction metrics are absent, proxied, mismatched, or policy-rejected.
      try Self.verifyPeerMetrics(
        hasMetrics: delegate.hasMetrics,
        remoteAddress: delegate.remoteAddress,
        usedProxy: delegate.usedProxy,
        profile: profile,
        expectedEvidence: expectedEvidence)
      var headers: [String: String] = [:]
      for (k, v) in http.allHeaderFields {
        if let ks = k as? String, let vs = v as? String { headers[ks] = vs }
      }
      return GatewayHTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
    } catch let error as GatewayTransportError {
      throw error
    } catch is CancellationError {
      throw GatewayTransportError.cancelled
    } catch let error as URLError where error.code == .cancelled {
      throw GatewayTransportError.cancelled
    } catch let error as URLError where error.code == .timedOut {
      throw GatewayTransportError.timedOut
    } catch {
      throw GatewayTransportError.transport
    }
  }
}
