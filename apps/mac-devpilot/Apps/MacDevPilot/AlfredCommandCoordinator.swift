import AppKit
import Combine
import CoreServices
import CryptoKit
import DevPilotCore
import Foundation
import SwiftUI

/// Give existing custom bindings priority over the new clipboard default on upgrade.
@MainActor
func startPanelControllers(clipboard: ClipboardController, commands: AlfredCommandCoordinator) {
  if clipboard.settings.shortcut == .defaultClipboard {
    commands.start()
    clipboard.start()
  } else {
    clipboard.start()
    commands.start()
  }
}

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
  @Published var fileSearchStatusMessage: String = "尚未添加搜索目录，请在「设置 → 文件」添加目录。"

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
  let gatewayCredentialsCleared = PassthroughSubject<Void, Never>()

  // MARK: - Quick Command Workbench Hotkey State
  @Published private(set) var hotKeySettings: QuickCommandHotKeySettings
  @Published private(set) var isHotKeyRegistered: Bool = false
  @Published private(set) var hotKeyErrorMessage: String?
  @Published private(set) var isRecordingHotKey: Bool = false
  @Published private(set) var isFileSearchHotKeyRecording: Bool = false
  @Published private(set) var fileSearchHotKeySettings: QuickCommandHotKeySettings
  @Published private(set) var fileSearchHotKeyErrorMessage: String?
  @Published private(set) var isFileSearchHotKeyRegistered = false

  // MARK: - Dependencies & Callbacks
  let fileSearchStore: FileSearchPreferencesStore
  let gatewayStore: GatewayPreferencesStore
  private let credentials = SessionGatewayCredentials()
  let hotKeyStore: QuickCommandHotKeyPreferencesStore
  private let hotKeyController: (any SmartBreakHotKeyControlling)?
  let fileSearchHotKeyStore: QuickCommandHotKeyPreferencesStore
  private let fileSearchHotKeyController: (any SmartBreakHotKeyControlling)?
  private var registerFileSearchFirst = false
  private let workflowRuntime = WorkflowRuntime()
  @Published private(set) var runningWorkflowID: UUID?
  private var workflowTask: Task<Void, Never>?
  private var workflowInPanel = false
  private var sessionID = UUID()
  private var modelListTask: Task<Void, Never>?
  private var authorizedRoots: [UUID: FileSearchRoot] = [:]
  private var fileIndexes: [UUID: FileSearchIndex] = [:]
  private var indexTasks: [UUID: Task<Void, Never>] = [:]
  @Published private(set) var commandFlags: PanelFeatureFlags
  private var fileActionTask: Task<Void, Never>?
  private(set) var isChoosingFileSearchRoot = false
  private var fileQuery: String?
  private var navigationRootID: UUID?
  private var searchTask: Task<Void, Never>?
  private var streamTask: Task<Void, Never>?
  private var activeStreamID: UUID?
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
  var onToggleFileSearch: (@MainActor () -> Void)?
  var currentFileSelection: (@MainActor () -> FileSearchResultDTO?)?
  var petCatalogProvider:
    (@MainActor () -> [(id: String, name: String, author: String, isActive: Bool)])?
  var onSelectPetPack: (@MainActor (String) -> Void)?
  var onOpenPetMarket: (@MainActor () -> Void)?

  init(
    fileSearchStore: FileSearchPreferencesStore = FileSearchPreferencesStore(),
    gatewayStore: GatewayPreferencesStore = GatewayPreferencesStore(),
    hotKeyStore: QuickCommandHotKeyPreferencesStore = QuickCommandHotKeyPreferencesStore(),
    hotKeyController: (any SmartBreakHotKeyControlling)? = nil,
    fileSearchHotKeyStore: QuickCommandHotKeyPreferencesStore = .fileSearch(),
    fileSearchHotKeyController: (any SmartBreakHotKeyControlling)? = nil
  ) {
    self.commandFlags = fileSearchStore.commandFlags
    self.fileSearchStore = fileSearchStore
    self.gatewayStore = gatewayStore
    self.hotKeyStore = hotKeyStore
    self.hotKeyController = hotKeyController
    self.fileSearchHotKeyStore = fileSearchHotKeyStore
    self.fileSearchHotKeyController = fileSearchHotKeyController
    self.fileSearchHotKeySettings = fileSearchHotKeyStore.values
    self.gatewaySettings = gatewayStore.values
    self.hotKeySettings = hotKeyStore.values
  }

  func start() {
    guard !isTerminated else { return }
    // A custom file shortcut can predate the new workbench default.
    registerFileSearchFirst = hotKeySettings.shortcut == .defaultQuickCommand
    syncPanelHotKeys()
    if commandFlags.fileSearchEnabled { restoreSavedRoots() }
  }

  func setFileSearchEnabled(_ enabled: Bool) {
    guard enabled != commandFlags.fileSearchEnabled else { return }
    commandFlags.fileSearchEnabled = enabled
    fileSearchStore.commandFlags = commandFlags
    syncFileSearchHotKey()
    if enabled {
      restoreSavedRoots()
    } else {
      stopIndexing()
      fileSearchStatusMessage = "文件搜索已关闭。"
    }
  }

  func setWorkflowEnabled(_ enabled: Bool) {
    commandFlags.workflowEnabled = enabled
    fileSearchStore.commandFlags = commandFlags
    if !enabled { cancelWorkflow() }
  }

  private func invalidateSearch(clearResults: Bool = true) {
    searchGeneration &+= 1
    searchTask?.cancel()
    searchTask = nil
    fileActionTask?.cancel()
    fileActionTask = nil
    if clearResults, fileQuery != nil {
      candidates = []
      selectedIndex = 0
    }
  }

  func closePanel() {
    if workflowInPanel { cancelWorkflow() }
    clearStreamDrawer()
    invalidateSearch()
    fileQuery = nil
    navigationRootID = nil
    candidates = []
    selectedIndex = 0
    statusBanner = nil
  }

  private func stopIndexing() {
    invalidateSearch()
    fileQuery = nil
    navigationRootID = nil
    for task in indexTasks.values { task.cancel() }
    indexTasks.removeAll()
    let indexes = Array(fileIndexes.values)
    fileIndexes.removeAll()
    authorizedRoots.removeAll()
    rootStates = []
    Task { for index in indexes { await index.close() } }
  }

  func shutdown() {
    guard !isTerminated else { return }
    isTerminated = true
    isRecordingHotKey = false
    hotKeyController?.unregister()
    isHotKeyRegistered = false
    hotKeyErrorMessage = nil
    fileSearchHotKeyController?.unregister()
    isFileSearchHotKeyRegistered = false
    fileSearchHotKeyErrorMessage = nil
    stopIndexing()
    clearSession()
    Task { await workflowRuntime.shutdown() }
  }

  func setHotKeyRecording(_ recording: Bool) {
    guard !isTerminated, isRecordingHotKey != recording else { return }
    isRecordingHotKey = recording
    syncPanelHotKeys()
  }

  func setFileSearchHotKeyRecording(_ recording: Bool) {
    guard !isTerminated, isFileSearchHotKeyRecording != recording else { return }
    isFileSearchHotKeyRecording = recording
    syncPanelHotKeys()
  }

  func saveHotKeySettings(_ updated: QuickCommandHotKeySettings) {
    guard !isTerminated else { return }
    let previous = hotKeySettings
    do {
      try hotKeyStore.save(updated)
      hotKeySettings = hotKeyStore.values
      syncQuickCommandHotKey()
      guard shouldRegisterQuickCommandHotKey, !isHotKeyRegistered else { return }

      let registrationError = hotKeyErrorMessage ?? "工作台快捷键注册失败。"
      try hotKeyStore.save(previous)
      hotKeySettings = hotKeyStore.values
      syncQuickCommandHotKey()
      hotKeyErrorMessage = registrationError
    } catch {
      hotKeyErrorMessage = "快捷键无效，需包含 ⌘ / ⌃ / ⌥ 修饰键且不得占用系统保留快捷键。"
    }
  }

  func resetCorruptHotKeyStorage() {
    hotKeyStore.resetCorruptStorage()
    hotKeySettings = hotKeyStore.values
    syncQuickCommandHotKey()
  }

  func saveFileSearchHotKeySettings(_ updated: QuickCommandHotKeySettings) {
    guard !isTerminated else { return }
    let previous = fileSearchHotKeySettings
    do {
      try fileSearchHotKeyStore.save(updated)
      fileSearchHotKeySettings = fileSearchHotKeyStore.values
      syncFileSearchHotKey()
      guard shouldRegisterFileSearchHotKey, !isFileSearchHotKeyRegistered else { return }

      let registrationError = fileSearchHotKeyErrorMessage ?? "文件搜索快捷键注册失败。"
      try fileSearchHotKeyStore.save(previous)
      fileSearchHotKeySettings = fileSearchHotKeyStore.values
      syncFileSearchHotKey()
      fileSearchHotKeyErrorMessage = registrationError
    } catch {
      fileSearchHotKeyErrorMessage = "文件搜索快捷键无效，需包含 ⌘ / ⌃ / ⌥ 修饰键。"
    }
  }

  func resetCorruptFileSearchHotKeyStorage() {
    fileSearchHotKeyStore.resetCorruptStorage()
    fileSearchHotKeySettings = fileSearchHotKeyStore.values
    syncFileSearchHotKey()
  }

  private func syncPanelHotKeys() {
    // Recording suspends both keys. Give the current owner first chance to reclaim a collision.
    if isHotKeyRegistered != isFileSearchHotKeyRegistered {
      registerFileSearchFirst = isFileSearchHotKeyRegistered
    }
    if registerFileSearchFirst {
      syncFileSearchHotKey()
      syncQuickCommandHotKey()
    } else {
      syncQuickCommandHotKey()
      syncFileSearchHotKey()
    }
  }

  func syncQuickCommandHotKey() {
    guard let hotKeyController else { return }
    guard shouldRegisterQuickCommandHotKey else {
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

  func syncFileSearchHotKey() {
    guard let hotKeyController = fileSearchHotKeyController else { return }
    guard shouldRegisterFileSearchHotKey else {
      hotKeyController.unregister()
      isFileSearchHotKeyRegistered = false
      fileSearchHotKeyErrorMessage =
        fileSearchHotKeyStore.requiresRecovery ? "文件搜索快捷键配置损坏，已暂停注册（可点击恢复默认）。" : nil
      return
    }
    let ok = hotKeyController.register(shortcut: fileSearchHotKeySettings.shortcut) { [weak self] in
      self?.onToggleFileSearch?()
    }
    isFileSearchHotKeyRegistered = ok
    fileSearchHotKeyErrorMessage = ok ? nil : hotKeyController.registrationError
  }

  private var shouldRegisterQuickCommandHotKey: Bool {
    !isTerminated && !hotKeyStore.requiresRecovery && !isRecordingHotKey
      && !isFileSearchHotKeyRecording && hotKeySettings.enabled && hotKeyController != nil
  }

  private var shouldRegisterFileSearchHotKey: Bool {
    !isTerminated && commandFlags.fileSearchEnabled && !fileSearchHotKeyStore.requiresRecovery
      && !isRecordingHotKey && !isFileSearchHotKeyRecording && fileSearchHotKeySettings.enabled
      && fileSearchHotKeyController != nil
  }

  // MARK: - HUD Query & Candidate Evaluation

  func updateLiveInput(mode: QuickCommandMode, text: String, clipboardLocked: Bool) {
    invalidateSearch()
    fileQuery = nil
    if mode != .fileSearch { navigationRootID = nil }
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
        let query =
          trimmed.count > 4 ? String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces) : ""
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
      guard commandFlags.workflowEnabled else {
        candidates = []
        return
      }
      updateWorkflowCandidates(queryText: text)

    case .bot:
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !gatewaySettings.isConfigured || !hasStoredGatewayKey {
        candidates = [
          CommandCandidateItem(
            id: "bot.unconfigured",
            title: "尚未配置 OpenAI 兼容网关",
            subtitle: "按 ↩ 前往「设置 → 网关」配置接口地址、模型与 会话密钥",
            badge: "需配置", icon: "network.badge.shield.half.filled",
            secondaryAction: .openSettings("gateway"))
        ]
      } else {
        candidates = [
          CommandCandidateItem(
            id: "bot.send",
            title: trimmed.isEmpty
              ? "输入问题后按 ↩ 询问 @bot" : "发送给 \(gatewaySettings.modelID)：\(trimmed)",
            subtitle:
              "网关：\(gatewaySettings.baseURL) · \(trustClassLabel(gatewaySettings.trustClass)) · Esc 取消",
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
    guard let activeStreamID else { return }
    streamTask?.cancel()
    finishStream(activeStreamID)
  }

  private func beginStream() -> UUID {
    let id = UUID()
    activeStreamID = id
    isStreaming = true
    onCommandActivity?(true, nil)
    return id
  }

  private func finishStream(_ id: UUID, activity: String? = nil) {
    guard id == activeStreamID else { return }
    activeStreamID = nil
    streamTask = nil
    isStreaming = false
    onCommandActivity?(false, activity)
  }

  // MARK: - Candidate Execution (Primary / Secondary / Copy)

  /// Returns an optional command string to insert into the editor when selecting a catalog shortcut.
  @discardableResult
  func executePrimary(at index: Int? = nil, mode: QuickCommandMode, rawText: String) -> String? {
    let idx = index ?? selectedIndex

    // Direct submission for @bot or translation when triggered by Return
    if case .bot = mode {
      if !gatewaySettings.isConfigured || !hasStoredGatewayKey {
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
      if insert.hasPrefix("/find ") && !commandFlags.fileSearchEnabled {
        onOpenSettingsPane?(.fileSearch)
        onDismissPanel?()
        return nil
      }
      if insert.hasPrefix("/wf ") && !commandFlags.workflowEnabled {
        onOpenSettingsPane?(.workflow)
        onDismissPanel?()
        return nil
      }
      return insert
    }
    if item.id == "pet.market.open" {
      onOpenPetMarket?()
      onDismissPanel?()
      return nil
    }
    if item.id.hasPrefix("pet.select.") {
      let packID = String(item.id.dropFirst("pet.select.".count))
      statusBanner = "已切换桌宠：\(item.title)"
      onSelectPetPack?(packID)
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
      guard commandFlags.workflowEnabled else { return nil }
      let presetID = String(item.id.dropFirst("wf.run.".count))
      if let preset = workflowPresets.first(where: { $0.id == presetID }) {
        let payload = workflowInputPayload(from: rawText, alias: preset.commandAlias)
        runWorkflowPreset(preset, input: payload, inHUD: true)
      }
      return nil
    }

    if let fileDTO = item.fileResult {
      let parsedMode = (try? FileSearchQuery.parse(rawText).mode) ?? .name
      if fileDTO.kind == .directory && parsedMode != .reveal {
        guard mode == .fileSearch, fileDTO.generation == searchGeneration,
          authorizedRoots[fileDTO.rootID] != nil
        else { return nil }
        navigationRootID = fileDTO.rootID
        return "/find /" + fileDTO.relativePath
      }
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
      fileSearchStatusMessage = "搜索范围配置已损坏，已暂停文件搜索（请在设置中重置）。"
      return
    }
    stopIndexing()
    for saved in fileSearchStore.roots {
      let url = URL(fileURLWithPath: saved.normalizedPath, isDirectory: true)
      do {
        let verified = try FileSearchRoot(
          id: saved.id, url: url, expectedSnapshot: saved.identitySnapshot)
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

  func openFullDiskAccessSettings() {
    guard
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    else { return }
    guard NSWorkspace.shared.open(url) else {
      let message = "无法自动打开完全磁盘访问设置，请在系统设置 → 隐私与安全性 → 完全磁盘访问中手动添加 MacDevPilot。"
      fileSearchStatusMessage = message
      statusBanner = message
      return
    }
    statusBanner = "请在系统设置的“隐私与安全”中选择“完全磁盘访问权限”。"
  }

  func chooseFileSearchRoot() {
    guard commandFlags.fileSearchEnabled, !fileSearchStore.requiresRecovery else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    panel.prompt = "添加搜索目录"
    panel.message = "仅将所选目录加入应用内搜索范围，索引文件名与元数据，不读取文件内容；系统自动排除 ~/.ssh、.env 等敏感文件。"
    isChoosingFileSearchRoot = true
    defer { isChoosingFileSearchRoot = false }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    authorizeFileSearchRoot(url: url)
  }

  func authorizeFileSearchRoot(url: URL) {
    guard commandFlags.fileSearchEnabled, !fileSearchStore.requiresRecovery else { return }
    do {
      let authorized = try FileSearchRoot.authorize(directory: url)
      var next = fileSearchStore.roots
      let previous = next.first { $0.normalizedPath == authorized.url.path }
      if let previous { next.removeAll { $0.id == previous.id } }
      next.append(
        SavedFileSearchRoot(
          id: authorized.id, normalizedPath: authorized.url.path,
          identitySnapshot: authorized.snapshot))
      try fileSearchStore.save(next)
      if let previous { detachRoot(id: previous.id) }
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
      fileSearchStatusMessage = "无法添加该目录（拒绝系统根目录、整个主目录、符号链接或敏感目录）。"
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
    do {
      try fileSearchStore.save(fileSearchStore.roots.filter { $0.id != id })
      detachRoot(id: id)
      updateFileSearchSummaryMessage()
      if let fileQuery { scheduleFileSearch(queryText: fileQuery) }
    } catch {
      setFileSearchEnabled(false)
      fileSearchStatusMessage = "撤销未能保存，文件搜索已暂停。请检查目录配置。"
    }
  }

  private func detachRoot(id: UUID) {
    invalidateSearch()
    clearNavigationIfNeeded(removing: id)
    indexTasks[id]?.cancel()
    indexTasks.removeValue(forKey: id)
    if let index = fileIndexes.removeValue(forKey: id) {
      Task { await index.close() }
    }
    authorizedRoots.removeValue(forKey: id)
    rootStates.removeAll { $0.id == id }
  }

  private func clearNavigationIfNeeded(removing id: UUID) {
    guard navigationRootID == id else { return }
    // Never replay the old relative path against a different authorized root.
    navigationRootID = nil
    fileQuery = nil
  }

  private func startIndexing(rootID: UUID, index: FileSearchIndex) {
    invalidateSearch()
    indexTasks[rootID]?.cancel()
    guard let rootPath = authorizedRoots[rootID]?.url.path else { return }
    indexTasks[rootID] = Task { [weak self] in
      guard !Task.isCancelled else { return }
      let monitor = FileSearchMonitor(rootPath: rootPath)
      do {
        let snapshot = try await index.rebuild()
        try Task.checkCancellation()
        self?.publishIndex(snapshot, rootID: rootID, monitoring: monitor != nil)
        guard let monitor else { return }
        var publishedGeneration = snapshot.generation
        for await _ in monitor.changes {
          try Task.checkCancellation()
          guard let paths = monitor.takeChanges() else { continue }
          let refreshed = try await index.refresh(changedPaths: paths)
          try Task.checkCancellation()
          guard refreshed.generation != publishedGeneration else { continue }
          publishedGeneration = refreshed.generation
          self?.publishIndex(refreshed, rootID: rootID, monitoring: true)
        }
      } catch {
        guard let self, !Task.isCancelled else { return }
        if error is FileIdentityError || error as? FileSearchError == .rootIdentityChanged {
          self.expireRoot(id: rootID)
          return
        }
        if let i = self.rootStates.firstIndex(where: { $0.id == rootID }) {
          self.rootStates[i].status = .failed
          self.rootStates[i].entryCount = 0
          self.rootStates[i].message = "索引失败，请点击重建或重新选择目录。"
        }
        self.candidates.removeAll { $0.fileResult?.rootID == rootID }
        self.updateFileSearchSummaryMessage()
      }
    }
  }

  private func publishIndex(
    _ snapshot: FileSearchIndexSnapshot, rootID: UUID, monitoring: Bool
  ) {
    guard let i = rootStates.firstIndex(where: { $0.id == rootID }) else { return }
    var state = rootStates[i]
    state.status = snapshot.status
    state.entryCount = snapshot.entryCount
    state.skippedCount = snapshot.skippedCount
    var message = "已索引 \(snapshot.entryCount) 项"
    if snapshot.skippedCount > 0 { message += "，跳过 \(snapshot.skippedCount) 项" }
    if snapshot.truncated { message += "，已达索引上限" }
    message += monitoring ? " · 自动更新" : " · 自动更新不可用，请手动重建"
    state.message = message
    if state != rootStates[i] {
      rootStates[i] = state
      updateFileSearchSummaryMessage()
    }
    if let fileQuery, navigationRootID == nil || navigationRootID == rootID {
      scheduleFileSearch(queryText: fileQuery, refreshing: true)
    }
  }

  private func updateFileSearchSummaryMessage() {
    if rootStates.isEmpty {
      fileSearchStatusMessage = "尚未添加搜索目录，点击「添加搜索目录」后即可在面板使用 /find 搜索。"
    } else {
      let total = rootStates.reduce(0) { $0 + $1.entryCount }
      fileSearchStatusMessage = "已添加 \(rootStates.count) 个搜索目录，内存元数据共 \(total) 项（退出自动清除）。"
    }
  }

  private func scheduleFileSearch(queryText: String, refreshing: Bool = false) {
    guard commandFlags.fileSearchEnabled else {
      candidates = []
      return
    }
    fileQuery = queryText
    invalidateSearch(clearResults: !refreshing)
    if authorizedRoots.isEmpty {
      candidates = [
        CommandCandidateItem(
          id: "fs.chooseRoot",
          title: "尚未添加搜索目录 — 按 ↩ 选择目录",
          subtitle: "仅搜索应用内允许列表中的目录（强制排除 ~/.ssh / .env / *.key）",
          badge: "范围", icon: "folder.badge.plus",
          secondaryAction: .openSettings("fileSearch"))
      ]
      selectedIndex = 0
      return
    }
    guard let parsed = try? FileSearchQuery.parse(queryText, limit: 30) else {
      candidates = [
        CommandCandidateItem(
          id: "fs.invalid", title: "查询路径非法（禁止 .. 越界或 NUL）",
          subtitle: "请在已添加的搜索目录范围内搜索", badge: "受限", icon: "exclamationmark.triangle")
      ]
      selectedIndex = 0
      return
    }
    if parsed.mode != .navigate { navigationRootID = nil }
    let gen = searchGeneration
    let rootsSnapshot = authorizedRoots.filter {
      navigationRootID == nil || $0.key == navigationRootID
    }
    let indexesSnapshot = fileIndexes
    searchTask = Task { [weak self] in
      do {
        var collected: [(FileSearchResult, String)] = []
        for (rootID, root) in rootsSnapshot {
          guard !Task.isCancelled else { return }
          guard let index = indexesSnapshot[rootID] else { continue }
          do {
            let hits = try await index.search(parsed, generation: gen)
            let rootName = root.url.lastPathComponent
            collected.append(contentsOf: hits.map { ($0, rootName) })
          } catch FileSearchError.rootIdentityChanged {
            guard let self, !Task.isCancelled, self.searchGeneration == gen else { return }
            self.expireRoot(id: rootID)
          } catch FileSearchError.rootUnavailable {
            continue
          }
        }
        guard let self, !Task.isCancelled, self.searchGeneration == gen else { return }
        collected.sort { lhs, rhs in
          if parsed.foldersFirst, lhs.0.dto.kind != rhs.0.dto.kind {
            return lhs.0.dto.kind == .directory
          }
          if lhs.0.score != rhs.0.score { return lhs.0.score > rhs.0.score }
          if lhs.0.dto.relativePath == rhs.0.dto.relativePath {
            return lhs.0.dto.rootID.uuidString < rhs.0.dto.rootID.uuidString
          }
          return lhs.0.dto.relativePath < rhs.0.dto.relativePath
        }
        let top = collected.prefix(30)
        let selection = refreshing ? self.currentFileSelection?() : nil
        if top.isEmpty {
          self.candidates = [
            CommandCandidateItem(
              id: "fs.empty",
              title: queryText.isEmpty ? "输入文件名、/ 或 ~ 开始查找" : "未找到匹配「\(queryText)」的文件",
              subtitle: "已搜索 \(rootsSnapshot.count) 个应用内目录 · 支持 open / find / *通配",
              badge: "文件", icon: "magnifyingglass",
              secondaryAction: .openSettings("fileSearch"))
          ]
        } else {
          self.candidates = top.map { result, rootName in
            let dto = result.dto
            let badgeText: String =
              parsed.mode == .reveal ? "Finder 定位" : (dto.kind == .directory ? "目录" : "文件")
            return CommandCandidateItem(
              id: "fs.\(dto.id.uuidString)",
              title: dto.displayName,
              subtitle:
                "\(rootName)/\(dto.relativePath) · ↩ \(parsed.mode == .reveal ? "在 Finder 中显示" : "打开") · ⌘↩ 定位 · ⌘C 复制路径",
              badge: badgeText,
              icon: dto.kind == .directory ? "folder.fill" : "doc.text",
              secondaryAction: .revealInFinder,
              fileResult: dto)
          }
        }
        self.selectedIndex =
          selection.flatMap { selected in
            self.candidates.firstIndex {
              $0.fileResult?.rootID == selected.rootID
                && $0.fileResult?.relativePath == selected.relativePath
            }
          } ?? 0
      } catch {
        guard let self, !Task.isCancelled, self.searchGeneration == gen else { return }
        self.candidates = [
          CommandCandidateItem(
            id: "fs.failed", title: "文件搜索失败",
            subtitle: "请检查搜索目录或重建索引", badge: "文件", icon: "exclamationmark.triangle")
        ]
        self.selectedIndex = 0
      }
    }
  }

  private func expireRoot(id: UUID) {
    indexTasks.removeValue(forKey: id)?.cancel()
    clearNavigationIfNeeded(removing: id)
    authorizedRoots.removeValue(forKey: id)
    if let index = fileIndexes.removeValue(forKey: id) { Task { await index.close() } }
    if let i = rootStates.firstIndex(where: { $0.id == id }) {
      rootStates[i].status = .permissionDenied
      rootStates[i].entryCount = 0
      rootStates[i].message = "目录身份已变化，请重新选择目录。"
    }
    candidates.removeAll { $0.fileResult?.rootID == id }
    selectedIndex = 0
    updateFileSearchSummaryMessage()
  }

  func performFileAction(_ action: FileAction, result: FileSearchResultDTO) {
    guard commandFlags.fileSearchEnabled, result.generation == searchGeneration,
      candidates.contains(where: { $0.fileResult == result }),
      let index = fileIndexes[result.rootID]
    else {
      statusBanner = "搜索目录已失效，请重新选择目录"
      return
    }
    fileActionTask?.cancel()
    fileActionTask = Task { [weak self] in
      guard !Task.isCancelled else { return }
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
        guard let self, !Task.isCancelled, self.searchGeneration == result.generation else {
          return
        }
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
        guard let self, !Task.isCancelled, self.searchGeneration == result.generation else {
          return
        }
        if error as? FileSearchError == .rootIdentityChanged
          || error as? FileActionError == .rootUnavailable
        {
          self.expireRoot(id: result.rootID)
        } else if let failure = error as? FileActionError,
          [.targetChanged, .unsafeLink, .invalidResult].contains(failure)
        {
          self.candidates.removeAll { $0.fileResult == result }
          self.selectedIndex = min(self.selectedIndex, max(0, self.candidates.count - 1))
        }
        self.statusBanner = "文件或目录已变化，或该类型不支持直接打开。"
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
          subtitle: "macOS 本机词典（离线）· ↩ 复制释义",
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
      title:
        "使用 \(gatewaySettings.modelID.isEmpty ? "AI 网关" : gatewaySettings.modelID) 翻译「\(String(query.prefix(48)))」",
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
          subtitle: "按 ↩ 打开「设置 → 网关」填入接口地址或有道 AppKey/AppSecret（仅本次会话）",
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
    let requestID = beginStream()

    let appKeyKey = gatewaySettings.youdaoAppKeyCredentialKey
    let appSecretKey = gatewaySettings.youdaoAppSecretCredentialKey
    streamTask = Task { [weak self] in
      guard let self, self.activeStreamID == requestID else { return }
      var activity: String?
      defer { self.finishStream(requestID, activity: activity) }
      do {
        let appKey = try await self.credentials.credential(for: appKeyKey)
        let appSecret = try await self.credentials.credential(for: appSecretKey)
        let client = YoudaoTranslateClient()
        let result = try await client.translate(query, appKey: appKey, appSecret: appSecret)
        guard !Task.isCancelled, self.activeStreamID == requestID else { return }
        var lines = [result.translation]
        if let phonetic = result.phonetic, !phonetic.isEmpty {
          lines.append("音标：/\(phonetic)/")
        }
        if !result.explains.isEmpty {
          lines.append(contentsOf: result.explains.map { "• \($0)" })
        }
        self.streamOutput = lines.joined(separator: "\n")
        activity = "youdao.\(requestID.uuidString)"
      } catch {
        guard !Task.isCancelled, self.activeStreamID == requestID else { return }
        switch error {
        case is CancellationError: return
        case YoudaoTranslateError.blockedSensitiveContent:
          self.streamError = "检测到疑似密钥或凭据，已阻断外发翻译。"
        default: self.streamError = "有道翻译失败，请检查密钥与网络。"
        }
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
    let firstWord =
      trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)?.lowercased() ?? ""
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
        badge: isApproved ? "已启用" : "待启用",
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

  func approveWorkflowPreset(_ preset: BuiltInWorkflowPreset) async {
    let manifest = preset.manifest
    guard workflowPresets.contains(where: { $0.manifest == manifest }) else { return }
    let session = sessionID
    do {
      try await workflowRuntime.approve(
        manifest, reviewedDigest: manifest.stableDigest,
        approvedNodeIDs: Set(manifest.nodes.map(\.id)), permissions: manifest.permissions)
      guard session == sessionID else { return }
      approvedWorkflowIDs.insert(manifest.id)
      workflowTestStatus = "已启用「\(preset.name)」。"
    } catch {
      workflowTestStatus = "工作流授权失败。"
    }
  }

  func revokeWorkflowPreset(_ preset: BuiltInWorkflowPreset) {
    approvedWorkflowIDs.remove(preset.manifest.id)
    if runningWorkflowID == preset.manifest.id { cancelWorkflow() }
    workflowTestStatus = "已停用「\(preset.name)」。"
    Task { await workflowRuntime.revoke(workflowID: preset.manifest.id) }
  }

  func cancelWorkflow() {
    guard let workflowTask else { return }
    workflowTask.cancel()
    self.workflowTask = nil
    workflowInPanel = false
    runningWorkflowID = nil
    workflowTestStatus = "工作流已取消。"
    onCommandActivity?(false, nil)
  }

  func runWorkflowPreset(_ preset: BuiltInWorkflowPreset, input: String, inHUD: Bool) {
    func feedback(_ message: String) {
      if inHUD { statusBanner = message } else { workflowTestStatus = message }
    }
    guard !inHUD || commandFlags.workflowEnabled else { return }
    guard !input.isEmpty else {
      feedback("请在命令后输入要处理的文本。")
      return
    }
    guard approvedWorkflowIDs.contains(preset.manifest.id),
      workflowPresets.contains(where: { $0.manifest == preset.manifest })
    else {
      feedback("请先在「设置 → 工作流」启用「\(preset.name)」。")
      return
    }
    guard workflowTask == nil, !isStreaming else {
      feedback("请等待当前任务完成，或先取消。")
      return
    }
    runningWorkflowID = preset.manifest.id
    workflowInPanel = inHUD
    workflowTestOutput = ""
    if inHUD { clearStreamDrawer() }
    feedback("正在运行「\(preset.name)」…")
    onCommandActivity?(true, nil)
    workflowTask = Task { [weak self, workflowRuntime] in
      let outcome: Result<WorkflowRunResult, Error>
      do {
        outcome = .success(
          try await workflowRuntime.run(preset.manifest, input: input, origin: .userLiteral))
      } catch {
        outcome = .failure(error)
      }
      let history = await workflowRuntime.recentRuns()
      guard let self, !Task.isCancelled else { return }
      self.workflowTask = nil
      self.workflowInPanel = false
      self.runningWorkflowID = nil
      self.workflowRunHistory = history
      self.onCommandActivity?(false, nil)
      if inHUD { self.streamTitle = "工作流 · \(preset.name)" }
      switch outcome {
      case .success(let result):
        let output = GatewayTextSanitizer.sanitize(result.output)
        if inHUD {
          self.streamOutput = output
          self.statusBanner = "工作流完成，按 ⌘C 复制结果"
        } else {
          self.workflowTestOutput = output
          self.workflowTestStatus = "已完成 \(result.record.nodeCount) 个步骤。"
        }
      case .failure(let error):
        let message =
          (error as? WorkflowRuntimeError) == .invalidJSON ? "请输入有效的 JSON。" : "工作流失败，请检查输入内容和大小。"
        if inHUD { self.streamError = message } else { self.workflowTestStatus = message }
      }
    }
  }

  func clearSession() {
    closePanel()
    cancelWorkflow()
    clearGatewayCredentials()
    sessionID = UUID()
    for id in approvedWorkflowIDs { Task { await workflowRuntime.revoke(workflowID: id) } }
    approvedWorkflowIDs.removeAll()
    workflowTestInput = ""
    workflowTestOutput = ""
    workflowTestStatus = nil
    workflowRunHistory.removeAll()
    Task { await workflowRuntime.clearHistory() }
  }

  // MARK: - OpenAI-Compatible Gateway & @bot

  /// The local ad-hoc build keeps keys only for this unlocked session. Profile metadata
  /// is saved first, so an invalid draft never replaces the working credential.
  @discardableResult
  func saveGatewayConfiguration(
    updated: StoredGatewaySettings, newAPIKey: String?,
    youdaoAppKey: String?, youdaoAppSecret: String?
  ) -> Bool {
    var next = updated
    let old = gatewaySettings
    do {
      var pending = credentials.values
      let newProfile = next.baseURL.isEmpty ? nil : try next.makeProfile()
      if next.trustClass == .privateGateway, next.authorizedAddresses.isEmpty {
        throw GatewayURLPolicyError.privateGatewayRequiresAuthorization
      }
      let oldProfile = try? old.makeProfile()
      let changedEndpoint =
        oldProfile?.baseURL != newProfile?.baseURL || old.trustClass != next.trustClass
        || old.authorizedAddresses != next.authorizedAddresses
        || old.authorizedHosts != next.authorizedHosts
      if changedEndpoint, let oldProfile {
        pending[GatewayCredentialKey(profile: oldProfile)] = nil
      }
      if let newAPIKey {
        guard let newProfile else { throw GatewayURLPolicyError.invalidURL }
        pending[GatewayCredentialKey(profile: newProfile)] = newAPIKey
      }
      if let youdaoAppKey { pending[next.youdaoAppKeyCredentialKey] = youdaoAppKey }
      if let youdaoAppSecret { pending[next.youdaoAppSecretCredentialKey] = youdaoAppSecret }
      guard
        pending.values.allSatisfy({
          !$0.isEmpty && $0.utf8.count <= GatewayLimits.maxRequestBytes
            && $0.utf8.allSatisfy { (33...126).contains($0) }
        })
      else {
        throw GatewayCredentialError.invalidReference
      }
      let changed = next != old || pending != credentials.values
      if changed { next.endpointRevision = old.endpointRevision &+ 1 }
      try gatewayStore.save(next)
      if changed {
        cancelModelList()
        clearBotConversation()
        if changedEndpoint || newAPIKey != nil { discoveredModels = [] }
      }
      credentials.values = pending
      gatewaySettings = next
      refreshCredentialIndicators()
      gatewayStatusMessage = "已保存配置。密钥仅在本次解锁会话中有效。"
      return true
    } catch GatewayURLPolicyError.privateGatewayRequiresAuthorization {
      gatewayStatusMessage = "请填写私有网关的主机地址和允许连接的 IP。"
    } catch {
      gatewayStatusMessage = "未保存。请检查 HTTPS 地址、信任分类、模型和密钥格式。"
    }
    return false
  }

  func refreshCredentialIndicators() {
    hasStoredGatewayKey =
      (try? gatewaySettings.makeProfile()).map {
        credentials.values[GatewayCredentialKey(profile: $0)] != nil
      } ?? false
    hasStoredYoudaoKeys =
      credentials.values[gatewaySettings.youdaoAppKeyCredentialKey] != nil
      && credentials.values[gatewaySettings.youdaoAppSecretCredentialKey] != nil
  }

  func clearGatewayCredentials() {
    cancelModelList()
    clearBotConversation()
    credentials.values.removeAll()
    gatewayCredentialsCleared.send()
    discoveredModels = []
    refreshCredentialIndicators()
    gatewayStatusMessage = "已清除会话密钥。"
  }

  private func cancelModelList() {
    modelListTask?.cancel()
    modelListTask = nil
    isTestingGateway = false
  }

  func testGatewayAndRefreshModels() {
    guard gatewaySettings.isConfigured, hasStoredGatewayKey else {
      gatewayStatusMessage = "请先填写网关地址、信任分类、模型 ID 和会话密钥。"
      return
    }
    cancelModelList()
    isTestingGateway = true
    gatewayStatusMessage = "正在获取模型列表…"
    let settings = gatewaySettings
    modelListTask = Task { [weak self] in
      guard let self else { return }
      defer {
        if !Task.isCancelled {
          self.isTestingGateway = false
          self.modelListTask = nil
        }
      }
      do {
        let profile = try settings.makeProfile()
        let (client, evidence) = try await self.makeGateway(for: profile)
        let models = try await client.models(profile: profile, endpointEvidence: evidence)
        guard !Task.isCancelled, self.gatewaySettings == settings else { return }
        self.discoveredModels = models.map(\.id)
        self.gatewayStatusMessage =
          models.isEmpty ? "未获取到模型列表，可手填模型 ID。" : "发现 \(models.count) 个模型。"
      } catch {
        guard !Task.isCancelled, self.gatewaySettings == settings else { return }
        self.discoveredModels = []
        self.gatewayStatusMessage = Self.gatewayMessage(error)
      }
    }
  }

  private static func gatewayMessage(_ error: Error) -> String {
    switch error {
    case GatewayChatError.unauthorized: "请检查本次会话的 API Key。"
    case GatewayChatError.timedOut: "网关请求超时。"
    case GatewayChatError.rateLimited: "请求过于频繁，请稍后重试。"
    case GatewayChatError.requestTooLarge: "请求超过 16 KiB，请缩短输入或清空对话。"
    case GatewayChatError.busy: "请等待当前请求完成。"
    case GatewayChatError.blockedSensitiveOrigin: "此内容仅允许在本机处理。"
    case GatewayChatError.endpointNotVerified, is GatewayURLPolicyError: "无法验证网关地址，请检查信任分类和授权 IP。"
    case GatewayChatError.streamMissingDone: "流式响应中断，请重新发送。"
    default: "网关请求失败，请检查连接和模型设置。"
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
      let turn = try Self.pendingBotTurn(history: conversation, prompt: trimmed)
      runGatewayChat(
        title: "@bot · \(gatewaySettings.modelID)", messages: turn.messages, pendingHistory: turn)
    } catch {
      streamError = "请求构造失败（长度超限或非法字符）。"
    }
  }

  static func pendingBotTurn(history: GatewayConversation, prompt: String) throws
    -> GatewayConversation
  {
    var pending = history
    if pending.messages.isEmpty {
      pending.append(
        try OpenAIChatMessage(
          role: "system",
          content: "你是 MacDevPilot 简洁高效的本地技术助手。请用中文简明直接回答，避免冗长客套。"))
    }
    // Apply the turn limit before encoding. A failed request leaves the last good history intact.
    pending.append(try OpenAIChatMessage(role: "user", content: prompt))
    return pending
  }

  func clearBotConversation() {
    conversation.clear()
    clearStreamDrawer()
    statusBanner = "已清空 @bot 内存对话历史"
  }

  private func runGatewayChat(
    title: String, messages: [OpenAIChatMessage],
    pendingHistory: GatewayConversation? = nil
  ) {
    guard workflowTask == nil, !isStreaming else {
      statusBanner = "请等待当前任务完成。"
      return
    }
    clearStreamDrawer()
    streamTitle = title
    guard gatewaySettings.isConfigured, hasStoredGatewayKey else {
      streamError = "请在「设置 → 网关」填写地址、模型和本次会话的 API Key。"
      return
    }
    let requestID = beginStream()
    let settings = gatewaySettings
    streamTask = Task { [weak self] in
      guard let self, self.activeStreamID == requestID else { return }
      defer { self.finishStream(requestID) }
      do {
        let profile = try settings.makeProfile()
        let (client, evidence) = try await self.makeGateway(for: profile)
        let finalText: String
        if profile.streamMode == .enabled {
          let chunks = try await client.stream(
            profile: profile, messages: messages, endpointEvidence: evidence
          ) {
            [weak self] delta in
            await self?.appendDelta(delta, requestID: requestID)
          }
          finalText = chunks.joined()
        } else {
          finalText = try await client.complete(
            profile: profile, messages: messages, endpointEvidence: evidence
          ).content
        }
        guard !Task.isCancelled, self.activeStreamID == requestID, self.gatewaySettings == settings
        else { return }
        self.streamOutput = finalText
        if var pendingHistory,
          let reply = try? OpenAIChatMessage(role: "assistant", content: finalText)
        {
          pendingHistory.append(reply)
          self.conversation = pendingHistory
        }
      } catch {
        guard !Task.isCancelled, self.activeStreamID == requestID, self.gatewaySettings == settings
        else { return }
        self.streamError = Self.gatewayMessage(error)
      }
    }
  }

  private func appendDelta(_ delta: String, requestID: UUID) {
    guard !Task.isCancelled, activeStreamID == requestID else { return }
    streamOutput += delta
  }

  private func makeGateway(for profile: GatewayProfile) async throws -> (
    OpenAICompatibleGateway, GatewayEndpointEvidence
  ) {
    guard let url = URL(string: profile.baseURL), let host = url.host?.lowercased() else {
      throw GatewayURLPolicyError.invalidURL
    }
    let addresses = await Task.detached { Self.resolveHostAddresses(host) }.value
    try Task.checkCancellation()
    guard let selected = addresses.first else { throw GatewayURLPolicyError.endpointNotBound }
    // The transport binds the selected numeric endpoint, then checks the TLS peer before writing.
    let evidence = GatewayEndpointEvidence(
      baseURL: url, resolvedAddresses: addresses,
      connectedAddress: selected, tlsServerName: host, endpointRevision: profile.endpointRevision,
      addressBindingVerified: true)
    let transport = PeerBoundGatewayTransport(sender: GatewayTLSSender(), evidence: evidence)
    return (OpenAICompatibleGateway(transport: transport, credentials: credentials), evidence)
  }

  private nonisolated static func resolveHostAddresses(_ host: String) -> [String] {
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
        getnameinfo(
          addr, node.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
          == 0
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

@MainActor
private final class SessionGatewayCredentials: GatewayCredentialStoring {
  var values: [GatewayCredentialKey: String] = [:]

  func credential(for key: GatewayCredentialKey) async throws -> String {
    try Task.checkCancellation()
    guard let value = values[key] else { throw GatewayCredentialError.missing }
    return value
  }
}
