import AppKit
import Combine
import CoreServices
import CryptoKit
import DevPilotCore
import Foundation
import SwiftUI

#if canImport(FoundationModels)
  import FoundationModels
#endif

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
  enum ClipboardBotTarget: Hashable {
    case appleModel, managedLocalLLM, gateway
  }

  struct ClipboardLocalModel {
    let unavailableMessage: @MainActor () -> String?
    let respond: @MainActor (String) async throws -> String
  }

  struct ClipboardDraft: Identifiable {
    enum Destination {
      case workflow
      case bot(GatewayProfile?)
    }

    let id = UUID()
    let destination: Destination
    var text: String
    var botTarget: ClipboardBotTarget = .appleModel
    var isReviewing = false
  }

  struct ClipboardWorkflowChoice: Identifiable {
    let id: String
    let title: String
    let isApproved: Bool
  }

  struct GatewayConnection {
    let hasClipboardAttestation: @MainActor (GatewayProfile) -> Bool
    let connect:
      @MainActor (GatewayProfile) async throws -> (
        any GatewayTransport, GatewayEndpointEvidence
      )
  }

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
  @Published private(set) var clipboardDraft: ClipboardDraft?

  // MARK: - Published File Search State
  @Published private(set) var rootStates: [RootRuntimeState] = []
  @Published var fileSearchStatusMessage: String = "尚未添加搜索目录，请在「设置 → 文件」添加目录。"

  // MARK: - Published Workflow State
  let workflowPresets: [BuiltInWorkflowPreset] = BuiltInWorkflowCatalog.deterministicPresets()
  @Published private(set) var workflowDocuments: [WorkflowDocument] = []
  @Published private(set) var workflowDocumentLoadError: String?
  @Published private(set) var approvedDocumentEntries: Set<String> = []
  @Published private(set) var workflowTestCandidate: WorkflowTestCandidate?
  @Published private(set) var workflowDocumentTestStatus: String?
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
  var gatewayCredentialPending: CurrentValueSubject<Bool, Never> { credentials.readPending }
  let hotKeyStore: QuickCommandHotKeyPreferencesStore
  private let hotKeyController: (any SmartBreakHotKeyControlling)?
  let fileSearchHotKeyStore: QuickCommandHotKeyPreferencesStore
  private let fileSearchHotKeyController: (any SmartBreakHotKeyControlling)?
  private var registerFileSearchFirst = false
  private let workflowRuntime = WorkflowRuntime()
  private let workflowHotKeyFactory: (@MainActor (UUID) -> any SmartBreakHotKeyControlling)?
  private var workflowHotKeys: [UUID: any SmartBreakHotKeyControlling] = [:]
  @Published private(set) var workflowHotKeyErrors: [String] = []
  struct WorkflowShortcutSummary: Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let keyword: String
    let shortcutTitle: String
    let isRegistered: Bool
    let errorMessage: String?
  }

  var onShowWorkflow: (@MainActor (String) -> Bool)?
  var postWorkflowNotification: (@MainActor () async throws -> Bool)?
  var onHotKeyRecordingChange: (@MainActor (String, Bool) -> Void)?
  var windowLayoutStatusProvider:
    (@MainActor () -> (enabled: Bool, requiresRecovery: Bool, trusted: Bool))?
  var windowLayoutTargetProvider: (@MainActor () -> (any Sendable)?)?
  var onExecuteWindowLayout: (@MainActor (WindowLayoutTargetSpec, (any Sendable)?) -> String?)?
  var onOpenWindowLayoutSettings: (@MainActor () -> Void)?
  var keepAwakeStatusProvider: (@MainActor () -> (isActive: Bool, summary: String))?
  var onKeepAwakeCommand: (@MainActor (KeepAwakeCommandParser.Command) -> String)?
  var onOpenKeepAwakeSettings: (@MainActor () -> Void)?
  var onOpenToolboxTool: (@MainActor (String) -> Void)?
  var snippetCatalogProvider: (@MainActor () -> (catalog: TextSnippetCatalog, needsReset: Bool))?
  var onOpenSnippetSettings: (@MainActor () -> Void)?
  var latestClipboardTextProvider: (@MainActor () -> String?)?
  var hostsSummaryProvider:
    (@MainActor () -> (activeCount: Int, hasPendingDraft: Bool, activeTitles: [String]))?
  var hostsEnabledEntriesProvider: (@MainActor (String) -> [(profileTitle: String, line: String)])?
  var onOpenHostsManager: (@MainActor () -> Void)?
  private var pendingWindowLayoutSpecs: [String: WindowLayoutTargetSpec] = [:]
  private var pendingKeepAwakeCommands: [String: KeepAwakeCommandParser.Command] = [:]
  private var pendingCleanedURLs: [String: String] = [:]
  private var pendingSSHURLs: [String: URL] = [:]
  private var packBTask: Task<Void, Never>?
  private var packBGeneration: UInt64 = 0
  private let workflowDocumentStore: WorkflowDocumentStore
  private let commandPasteboard: () -> NSPasteboard
  private let gatewayConnection: GatewayConnection?
  private let clipboardLocalModel: ClipboardLocalModel
  let localLLM: LocalLLMController
  @Published private(set) var runningWorkflowID: UUID?
  private var workflowTask: Task<Void, Never>?
  private var workflowInPanel = false
  private var workflowCopyOutput: String?
  private var publishedWorkflowEntryID: UUID?
  private var testedWorkflowEntryID: UUID?
  private var workflowEntries: [UUID: WorkflowDocument.Entry] = [:]
  private var documentApprovalKeys: [UUID: String] = [:]
  @Published private var rememberedApprovals: Set<String> = []
  private var workflowRevocationTask: Task<Void, Never>?
  var isWorkflowDocumentTestRunning: Bool {
    testedWorkflowEntryID != nil && testedWorkflowEntryID == runningWorkflowID && !workflowInPanel
  }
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
  var onCompanionCommand: (@MainActor (String) async -> String)?
  var onSelectPetPack: (@MainActor (String) -> Void)?
  var onOpenPetMarket: (@MainActor () -> Void)?

  init(
    fileSearchStore: FileSearchPreferencesStore = FileSearchPreferencesStore(),
    gatewayStore: GatewayPreferencesStore = GatewayPreferencesStore(),
    hotKeyStore: QuickCommandHotKeyPreferencesStore = QuickCommandHotKeyPreferencesStore(),
    hotKeyController: (any SmartBreakHotKeyControlling)? = nil,
    fileSearchHotKeyStore: QuickCommandHotKeyPreferencesStore = .fileSearch(),
    fileSearchHotKeyController: (any SmartBreakHotKeyControlling)? = nil,
    workflowDocumentStore: WorkflowDocumentStore = WorkflowDocumentStore(),
    workflowHotKeyFactory: (@MainActor (UUID) -> any SmartBreakHotKeyControlling)? = nil,
    commandPasteboard: @escaping () -> NSPasteboard = { .general },
    gatewayConnection: GatewayConnection? = nil,
    clipboardLocalModel: ClipboardLocalModel? = nil,
    localLLM: LocalLLMController? = nil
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
    self.workflowDocumentStore = workflowDocumentStore
    self.workflowHotKeyFactory = workflowHotKeyFactory
    self.commandPasteboard = commandPasteboard
    self.gatewayConnection = gatewayConnection
    self.clipboardLocalModel =
      clipboardLocalModel
      ?? ClipboardLocalModel(
        unavailableMessage: Self.appleModelUnavailableMessage, respond: Self.respondWithAppleModel)
    self.localLLM = localLLM ?? LocalLLMController()
    do {
      workflowDocuments = try workflowDocumentStore.load()
      rebuildWorkflowEntries()
      let stored = workflowDocumentStore.rememberedApprovalDigests
      rememberedApprovals = stored.intersection(documentApprovalKeys.values)
      for preset in workflowPresets {
        if let key = presetApprovalKey(preset), stored.contains(key) {
          rememberedApprovals.insert(key)
          approvedWorkflowIDs.insert(preset.manifest.id)
        }
      }
      for entry in workflowEntries.values where isRemembered(entry) {
        approvedDocumentEntries.insert(entry.behaviorSignature)
      }
      if stored != rememberedApprovals {
        workflowDocumentStore.rememberedApprovalDigests = rememberedApprovals
      }
    } catch {
      workflowDocumentLoadError = "无法加载已保存的工作流。"
    }
  }

  func start() {
    guard !isTerminated else { return }
    refreshCredentialIndicators()
    // A custom file shortcut can predate the new workbench default.
    registerFileSearchFirst = hotKeySettings.shortcut == .defaultQuickCommand
    syncPanelHotKeys()
    syncWorkflowHotKeys()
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
    syncWorkflowHotKeys()
    fileSearchStore.commandFlags = commandFlags
    if !enabled {
      cancelWorkflow()
      clearWorkflowPanelResult()
    }
  }

  private func invalidateSearch(clearResults: Bool = true) {
    searchGeneration &+= 1
    packBGeneration &+= 1
    searchTask?.cancel()
    searchTask = nil
    packBTask?.cancel()
    packBTask = nil
    fileActionTask?.cancel()
    fileActionTask = nil
    if clearResults, fileQuery != nil {
      candidates = []
      selectedIndex = 0
    }
  }

  func closePanel() {
    clipboardDraft = nil
    if workflowInPanel { cancelWorkflow() }
    clearWorkflowPanelResult()
    clearStreamDrawer()
    invalidateSearch()
    pendingSSHURLs.removeAll()
    fileQuery = nil
    navigationRootID = nil
    candidates = []
    selectedIndex = 0
    statusBanner = nil
  }

  func openClipboardDraft(_ text: String, isBot: Bool) {
    guard !isTerminated else { return }
    closePanel()
    clipboardDraft = ClipboardDraft(
      destination: isBot ? .bot(try? gatewaySettings.makeProfile()) : .workflow,
      text: text)
  }

  func editClipboardBotDraft(id: UUID, text: String) {
    guard var draft = clipboardDraft, draft.id == id, case .bot = draft.destination else {
      return
    }
    guard !draft.text.utf8.elementsEqual(text.utf8) else { return }
    draft.text = text
    draft.isReviewing = false
    clipboardDraft = draft
    statusBanner = nil
  }

  func selectClipboardBotTarget(id: UUID, target: ClipboardBotTarget) {
    guard var draft = clipboardDraft, draft.id == id, case .bot = draft.destination,
      draft.botTarget != target
    else { return }
    draft.botTarget = target
    draft.isReviewing = false
    clipboardDraft = draft
    statusBanner = nil
  }

  var clipboardLocalModelUnavailableMessage: String? { clipboardLocalModel.unavailableMessage() }

  func clipboardGatewayUnavailableMessage(profile: GatewayProfile?) -> String? {
    guard let profile, gatewaySettings.isConfigured, hasStoredGatewayKey else {
      return "请先在「设置 → 网关」配置本机端侧网关、模型和会话密钥。"
    }
    guard profile == (try? gatewaySettings.makeProfile()) else {
      return "网关或模型配置已更改，请重新从剪贴板打开草稿。"
    }
    guard profile.trustClass == .onDevice,
      gatewayConnection?.hasClipboardAttestation(profile) == true
    else {
      return "无法验证此网关在本机运行且不会转发。请选择 Apple 本机模型处理剪贴板文本。"
    }
    return nil
  }

  func returnToClipboardBotEditing(id: UUID) {
    guard clipboardDraft?.id == id else { return }
    clipboardDraft?.isReviewing = false
    statusBanner = nil
  }

  func reviewClipboardBot(id: UUID) {
    guard let draft = clipboardDraft, draft.id == id,
      prepareClipboardBot(draft) != nil
    else { return }
    clipboardDraft?.isReviewing = true
    statusBanner = nil
  }

  func sendClipboardBot(id: UUID) {
    guard let draft = clipboardDraft, draft.id == id, draft.isReviewing,
      let request = prepareClipboardBot(draft)
    else { return }
    clipboardDraft = nil
    statusBanner = nil
    switch request {
    case .appleModel:
      runClipboardLocalModel(draft.text)
    case .managedLocalLLM(let text):
      if let message = try? OpenAIChatMessage(
        role: "user", content: text, origins: [.clipboardFiltered])
      {
        runManagedLocalLLMChat(
          title: "@bot · \(localLLM.activeModelDisplayName)",
          messages: [message],
          origin: .clipboardFiltered
        )
      }
    case .gateway(let profile, let message):
      runGatewayChat(
        title: "@bot · \(profile.modelID)", messages: [message], origin: .clipboardFiltered)
    }
  }

  private enum ClipboardBotRequest {
    case appleModel
    case managedLocalLLM(String)
    case gateway(GatewayProfile, OpenAIChatMessage)
  }

  private func prepareClipboardBot(_ draft: ClipboardDraft) -> ClipboardBotRequest? {
    guard case .bot(let profile) = draft.destination else { return nil }
    guard workflowTask == nil, !isStreaming else {
      statusBanner = "请等待当前任务完成，或先取消。"
      return nil
    }
    guard draft.text.utf8.count <= GatewayLimits.maxRequestBytes else {
      statusBanner = "文本超出请求大小上限，请缩短后再发送。"
      return nil
    }
    guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      statusBanner = "请输入要发送的文本。"
      return nil
    }
    guard !draft.text.utf8.contains(0) else {
      statusBanner = "文本含有无效字符。"
      return nil
    }
    guard ClipboardSecretScanner.shared.firstMatch(in: draft.text) == nil else {
      statusBanner = "检测到疑似密钥或口令，发送已拦截。"
      return nil
    }
    if draft.botTarget == .appleModel {
      if let unavailable = clipboardLocalModelUnavailableMessage {
        statusBanner = unavailable
        return nil
      }
      return .appleModel
    }
    if draft.botTarget == .managedLocalLLM {
      if let unavailable = localLLM.unavailableReason {
        statusBanner = unavailable
        return nil
      }
      do {
        _ = try LocalInferenceGuard.validateInput(
          LocalInferenceInput(userPrompt: draft.text, origins: [.clipboardFiltered]),
          targetTrustClass: .onDevice)
        return .managedLocalLLM(draft.text)
      } catch {
        statusBanner = LocalLLMController.runtimeErrorMessage(error)
        return nil
      }
    }
    if let unavailable = clipboardGatewayUnavailableMessage(profile: profile) {
      statusBanner = unavailable
      return nil
    }
    guard let profile else { return nil }
    do {
      let message = try OpenAIChatMessage(
        role: "user", content: draft.text, origins: [.clipboardFiltered])
      let request = try OpenAIChatRequest(
        model: profile.modelID, messages: [message], stream: profile.streamMode == .enabled)
      guard try JSONEncoder().encode(request).count <= GatewayLimits.maxRequestBytes else {
        statusBanner = "编码后的请求超出大小上限，请缩短文本后再发送。"
        return nil
      }
      return .gateway(profile, message)
    } catch {
      statusBanner = "请求含有无效字符或超过大小上限。"
      return nil
    }
  }

  private func runClipboardLocalModel(_ text: String) {
    clearStreamDrawer()
    streamTitle = "@bot · Apple 本机模型"
    let requestID = beginStream()
    streamTask = Task { [weak self] in
      guard let self, self.activeStreamID == requestID, !Task.isCancelled else { return }
      defer { self.finishStream(requestID) }
      if let unavailable = self.clipboardLocalModelUnavailableMessage {
        self.streamError = unavailable
        return
      }
      do {
        let output = try await self.clipboardLocalModel.respond(text)
        guard self.activeStreamID == requestID, !Task.isCancelled else { return }
        self.streamOutput = GatewayTextSanitizer.sanitize(output)
      } catch {
        guard self.activeStreamID == requestID, !Task.isCancelled else { return }
        self.streamError =
          self.clipboardLocalModelUnavailableMessage
          ?? "本机模型无法完成请求，请检查文本语言或缩短文本后重试。"
      }
    }
  }

  private static func appleModelUnavailableMessage() -> String? {
    #if canImport(FoundationModels)
      if #available(macOS 26, *) {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "此 Mac 不支持 Apple 本机模型。"
        case .unavailable(.appleIntelligenceNotEnabled): return "请在系统设置中启用 Apple 智能。"
        case .unavailable(.modelNotReady): return "Apple 本机模型尚未准备好，准备后可重试。"
        case .unavailable: return "Apple 本机模型当前不可用。"
        }
      }
    #endif
    return "Apple 本机模型需要 macOS 26 或更高版本及支持该功能的 Mac。"
  }

  private static func respondWithAppleModel(_ text: String) async throws -> String {
    #if canImport(FoundationModels)
      if #available(macOS 26, *) {
        try Task.checkCancellation()
        let session = LanguageModelSession(model: SystemLanguageModel.default)
        return try await session.respond(to: Prompt(text)).content
      }
    #endif
    throw CocoaError(.featureUnsupported)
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
    syncWorkflowHotKeys()
    isRecordingHotKey = false
    onHotKeyRecordingChange?("quickCommand", false)
    onHotKeyRecordingChange?("fileSearch", false)
    pendingWindowLayoutSpecs.removeAll()
    pendingKeepAwakeCommands.removeAll()
    pendingCleanedURLs.removeAll()
    pendingSSHURLs.removeAll()
    packBTask?.cancel()
    packBTask = nil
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
    onHotKeyRecordingChange?("quickCommand", recording)
    syncPanelHotKeys()
    syncWorkflowHotKeys()
  }

  func setFileSearchHotKeyRecording(_ recording: Bool) {
    guard !isTerminated, isFileSearchHotKeyRecording != recording else { return }
    isFileSearchHotKeyRecording = recording
    onHotKeyRecordingChange?("fileSearch", recording)
    syncPanelHotKeys()
    syncWorkflowHotKeys()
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

  private func syncWorkflowHotKeys() {
    for controller in workflowHotKeys.values { controller.unregister() }
    workflowHotKeys.removeAll()
    workflowHotKeyErrors = []
    guard let workflowHotKeyFactory, !isTerminated, commandFlags.workflowEnabled,
      !isRecordingHotKey, !isFileSearchHotKeyRecording
    else { return }
    for entry in workflowEntries.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
      guard approvedDocumentEntries.contains(entry.behaviorSignature),
        let shortcut = entry.trigger.hotKey?.shortcut
      else { continue }
      let controller = workflowHotKeyFactory(entry.id)
      let id = entry.id
      let signature = entry.behaviorSignature
      let registered = controller.register(shortcut: shortcut) { [weak self] in
        guard let self, !self.isTerminated, self.commandFlags.workflowEnabled,
          self.workflowHotKeys[id]?.isRegistered == true,
          let current = self.workflowEntries[id], current.behaviorSignature == signature,
          self.approvedDocumentEntries.contains(signature), self.workflowTask == nil,
          !self.isStreaming, self.onShowWorkflow?(current.trigger.keyword) == true
        else { return }
        if current.trigger.argument != .required {
          self.runWorkflowDocumentEntry(current, input: "", inHUD: true)
        }
      }
      if registered {
        workflowHotKeys[id] = controller
      } else {
        let issue = controller.registrationError ?? "快捷键已占用，请重新绑定。"
        workflowHotKeyErrors.append(
          "\(entry.trigger.keyword) · \(shortcut.displayTitle) · \(issue)")
      }
    }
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

  /// Refreshes cached UI registration flags/errors after shared recording-lease restoration.
  func refreshHotKeyRegistrationState() {
    if let hotKeyController {
      isHotKeyRegistered = hotKeyController.isRegistered
      if !hotKeyStore.requiresRecovery {
        hotKeyErrorMessage = hotKeyController.registrationError
      }
    }
    if let fileSearchHotKeyController {
      isFileSearchHotKeyRegistered = fileSearchHotKeyController.isRegistered
      if !fileSearchHotKeyStore.requiresRecovery {
        fileSearchHotKeyErrorMessage = fileSearchHotKeyController.registrationError
      }
    }
    var errors: [String] = []
    for (id, controller) in workflowHotKeys where !controller.isRegistered {
      if let entry = workflowEntries[id] {
        let chord = entry.trigger.hotKey?.shortcut?.displayTitle ?? ""
        let issue = controller.registrationError ?? "录制结束后未能恢复快捷键。"
        errors.append("\(entry.trigger.keyword) · \(chord) · \(issue)")
      }
    }
    workflowHotKeyErrors = errors
  }

  /// Read-only summary of approved workflow global hotkeys for the unified Shortcuts overview.
  func workflowShortcutSummaries() -> [WorkflowShortcutSummary] {
    var summaries: [WorkflowShortcutSummary] = []
    for entry in workflowEntries.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
      guard approvedDocumentEntries.contains(entry.behaviorSignature),
        let shortcut = entry.trigger.hotKey?.shortcut
      else { continue }
      let controller = workflowHotKeys[entry.id]
      let registered = controller?.isRegistered == true
      let error =
        registered
        ? nil
        : (controller?.registrationError
          ?? (commandFlags.workflowEnabled ? "快捷键未注册或已冲突。" : "工作流功能未启用。"))
      summaries.append(
        WorkflowShortcutSummary(
          id: entry.id,
          title: entry.trigger.title.isEmpty ? entry.trigger.keyword : entry.trigger.title,
          keyword: entry.trigger.keyword,
          shortcutTitle: shortcut.displayTitle,
          isRegistered: registered,
          errorMessage: error
        ))
    }
    return summaries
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
    if workflowInPanel { cancelWorkflow() }
    clearWorkflowPanelResult()
    invalidateSearch()
    fileQuery = nil
    pendingWindowLayoutSpecs.removeAll()
    pendingKeepAwakeCommands.removeAll()
    pendingCleanedURLs.removeAll()
    pendingSSHURLs.removeAll()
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
      if commandFlags.fileSearchEnabled, FileSearchCommandParser.isCommand(text) {
        candidates = BuiltInToolsEngine.emptyStateCatalog().filter { $0.id == "cat.find" }
        selectedIndex = 0
        return
      }
      if onCompanionCommand != nil, let verb = Self.companionVerb(trimmed) {
        candidates = [
          CommandCandidateItem(
            id: "companion." + verb, title: verb == "/ask" ? "询问伴侣" : "管理本机提醒",
            subtitle: verb == "/ask" ? "按回车提交问题" : "/cron 分 时 日 月 周 提醒内容 · 留空查看提醒",
            badge: "伴侣", icon: "waveform.and.mic")
        ]
        selectedIndex = 0
        return
      }
      if trimmed == "/pet" || trimmed.lowercased().hasPrefix("/pet ") {
        let query =
          trimmed.count > 4 ? String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces) : ""
        updatePetCandidates(query: query)
        return
      }
      if WindowLayoutCommandParser.isCommand(trimmed) {
        updateWindowLayoutCandidates(rawInput: trimmed)
        return
      }
      if KeepAwakeCommandParser.isCommand(trimmed) {
        updateKeepAwakeCandidates(rawInput: trimmed)
        return
      }
      if URLCleanerEngine.isCommand(trimmed) {
        updateURLCleanerCandidates(rawInput: trimmed)
        return
      }
      if Self.isColorCommand(trimmed) {
        updateColorCandidates(rawInput: trimmed)
        return
      }
      if Self.isNetworkCommand(trimmed) {
        updateNetworkCandidates(rawInput: trimmed)
        return
      }
      if Self.isSnippetCommand(trimmed) {
        updateSnippetCandidates(rawInput: trimmed)
        return
      }
      if Self.isSSHCommand(trimmed) {
        updateSSHCandidates(rawInput: trimmed)
        return
      }
      if Self.isToolboxCommand(trimmed) {
        updateToolboxCandidates(query: Self.extractCommandArgument(trimmed, prefixes: ["/tool"]))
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
        if trimmed.hasPrefix("@") || trimmed.hasPrefix("/") {
          let needle = trimmed.lowercased()
          let catalogMatches = BuiltInToolsEngine.emptyStateCatalog().filter { item in
            if item.id == "cat.find", !commandFlags.fileSearchEnabled { return false }
            if item.id == "cat.wf", !commandFlags.workflowEnabled { return false }
            let insertMatch =
              item.insertCommandText?
              .trimmingCharacters(in: .whitespacesAndNewlines)
              .lowercased()
              .hasPrefix(needle) == true
            let titleMatch = item.title.lowercased().hasPrefix(needle)
            return insertMatch || titleMatch
          }
          if !catalogMatches.isEmpty {
            candidates = catalogMatches
            selectedIndex = 0
            return
          }
        }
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
      updateToolboxCandidates(query: text)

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
      if shouldRouteBotToManagedLocalLLM {
        candidates = [
          CommandCandidateItem(
            id: "bot.local.send",
            title: trimmed.isEmpty
              ? "输入问题后按 ↩ 询问 @bot（本机大模型）"
              : "发送给本机模型 (\(localLLM.activeModelDisplayName))：\(trimmed)",
            subtitle: "本机离线推理 · L0 安全检查 · Esc 取消",
            badge: "本机推理", icon: "cpu")
        ]
      } else if !gatewaySettings.isConfigured || !hasStoredGatewayKey {
        candidates = [
          CommandCandidateItem(
            id: "bot.unconfigured",
            title: "尚未配置 AI 网关或本机大模型",
            subtitle: "按 ↩ 前往「设置」配置远端网关或本机 llama-server / Ollama",
            badge: "需配置", icon: "network.badge.shield.half.filled",
            secondaryAction: .openSettings(
              localLLM.preferences.preferLocalBot ? "localLLM" : "gateway"))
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
    workflowCopyOutput = nil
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
  private static func companionVerb(_ input: String) -> String? {
    ["/ask", "/cron"].first { input == $0 || input.hasPrefix($0 + " ") }
  }

  func clearCompanionReply() {
    if streamTitle == "伴侣" { clearStreamDrawer() }
    candidates.removeAll { $0.id.hasPrefix("companion.") }
  }

  func executePrimary(at index: Int? = nil, mode: QuickCommandMode, rawText: String) -> String? {
    let idx = index ?? selectedIndex

    // Direct submission for @bot or translation when triggered by Return
    if case .bot = mode {
      if shouldRouteBotToManagedLocalLLM {
        let prompt = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty {
          askBot(prompt)
        }
        return nil
      }
      if !gatewaySettings.isConfigured || !hasStoredGatewayKey {
        onOpenSettingsPane?(localLLM.preferences.preferLocalBot ? .localLLM : .gateway)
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
    if item.id.hasPrefix("companion.") {
      let input = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
      guard mode == .clipboardSearch, let verb = Self.companionVerb(input),
        item.id == "companion." + verb, let onCompanionCommand, !isStreaming, workflowTask == nil
      else { return nil }
      clearStreamDrawer()
      streamTitle = "伴侣"
      let requestID = beginStream()
      streamTask = Task { [weak self] in
        guard let self, activeStreamID == requestID, !Task.isCancelled else { return }
        defer { finishStream(requestID) }
        let answer = await onCompanionCommand(input)
        guard !Task.isCancelled, activeStreamID == requestID else { return }
        streamOutput = GatewayTextSanitizer.sanitize(answer)
      }
      return nil
    }
    if item.id == "pet.market.open" {
      onOpenPetMarket?()
      onDismissPanel?()
      return nil
    }
    if item.id == "win.openSettings" {
      onOpenWindowLayoutSettings?()
      onDismissPanel?()
      return nil
    }
    if item.id.hasPrefix("win."), let spec = pendingWindowLayoutSpecs[item.id] {
      let target = windowLayoutTargetProvider?()
      if let error = onExecuteWindowLayout?(spec, target) {
        statusBanner = error
        return nil
      }
      onDismissPanel?()
      return nil
    }
    if item.id == "awake.openSettings" {
      onOpenKeepAwakeSettings?()
      onDismissPanel?()
      return nil
    }
    if item.id.hasPrefix("awake."), let command = pendingKeepAwakeCommands[item.id] {
      let message = onKeepAwakeCommand?(command) ?? "防休眠不可用。"
      statusBanner = message
      if case .status = command {
        return nil
      }
      onDismissPanel?()
      return nil
    }
    if item.id == "urlclean.copy", let cleaned = pendingCleanedURLs[item.id] {
      copyCleanedURLIfSafe(cleaned)
      return nil
    }
    if item.id == "color.pick" {
      launchColorSampler()
      return nil
    }
    if item.id == "snip.openSettings" || item.id == "snip.openSettings.reset" {
      onOpenSnippetSettings?()
      onDismissPanel?()
      return nil
    }
    if item.id == "hosts.openManager" {
      onOpenHostsManager?()
      onDismissPanel?()
      return nil
    }
    if item.id.hasPrefix("ssh.copy.") {
      let alias = String(item.id.dropFirst("ssh.copy.".count))
      guard let command = SSHConfigParser.safeSSHCommand(for: alias) else {
        statusBanner = "无效的 SSH 主机别名，已拒绝复制。"
        return nil
      }
      copyToPasteboard(command, secretTransient: false)
      return nil
    }
    if item.id.hasPrefix("ssh.open.") {
      let alias = String(item.id.dropFirst("ssh.open.".count))
      guard SSHConfigParser.isValidAlias(alias), let url = pendingSSHURLs[item.id] else {
        statusBanner = "无效的 SSH 主机别名，已拒绝打开。"
        return nil
      }
      if NSWorkspace.shared.open(url) {
        onDismissPanel?()
      } else {
        statusBanner = "无法打开终端 SSH 会话。"
      }
      return nil
    }
    if item.id.hasPrefix("toolbox.") {
      let slug = String(item.id.dropFirst("toolbox.".count))
      guard BundledToolboxCatalog.isValidSlug(slug),
        BundledToolboxCatalog.entry(for: slug) != nil
      else {
        statusBanner = "无效的工具路径，无法打开。"
        return nil
      }
      onOpenToolboxTool?(slug)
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
    if item.id.hasPrefix("wf.run.") || item.id.hasPrefix("wf.document.") {
      guard mode == .workflow, commandFlags.workflowEnabled else { return nil }
      return executeWorkflowCandidate(itemID: item.id, input: rawText)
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
      if item.id == "urlclean.copy", let cleaned = pendingCleanedURLs[item.id] {
        copyCleanedURLIfSafe(cleaned)
        return
      }
      if item.id.hasPrefix("ssh.copy.") {
        let alias = String(item.id.dropFirst("ssh.copy.".count))
        guard let command = SSHConfigParser.safeSSHCommand(for: alias) else {
          statusBanner = "无效的 SSH 主机别名，已拒绝复制。"
          return
        }
        copyToPasteboard(command, secretTransient: false)
        return
      }
      if let value = item.copyValue {
        copyToPasteboard(value, secretTransient: item.isSecretTransient)
        return
      }
    }
    copyStreamResult(streamOutput)
  }

  private func copyCleanedURLIfSafe(_ cleaned: String) {
    if let match = ClipboardSecretScanner.shared.firstMatch(in: cleaned) {
      statusBanner = "检测到可能的敏感信息（\(match.rule.rawValue)），已拒绝复制。"
      return
    }
    copyToPasteboard(cleaned, secretTransient: true)
  }

  func copyStreamResult(_ displayedOutput: String) {
    let output = workflowCopyOutput ?? displayedOutput
    guard !output.isEmpty else { return }
    copyToPasteboard(output, secretTransient: false)
  }

  func copyToPasteboard(_ text: String, secretTransient: Bool) {
    let ok = SystemClipboardPasteboard.writeTransient(
      text, concealed: secretTransient, board: commandPasteboard())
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

  private func updateWindowLayoutCandidates(rawInput: String) {
    let status =
      windowLayoutStatusProvider?() ?? (enabled: false, requiresRecovery: false, trusted: false)
    if !status.enabled || status.requiresRecovery || !status.trusted {
      let title: String
      let subtitle: String
      if status.requiresRecovery {
        title = "窗口布局配置异常，请先恢复"
        subtitle = "按 ↩ 前往「设置 → 窗口布局」备份并恢复默认配置"
      } else if !status.enabled {
        title = "窗口布局未开启"
        subtitle = "按 ↩ 前往「设置 → 窗口布局」启用并授权辅助功能（默认关闭、零后台开销）"
      } else {
        title = "尚未授予辅助功能权限"
        subtitle = "按 ↩ 前往「设置 → 窗口布局」查看状态并打开系统设置授权"
      }
      candidates = [
        CommandCandidateItem(
          id: "win.openSettings",
          title: title,
          subtitle: subtitle,
          badge: "需设置",
          icon: "macwindow.on.rectangle"
        )
      ]
      selectedIndex = 0
      return
    }

    let parsed = WindowLayoutCommandParser.candidates(for: rawInput)
    if parsed.isEmpty {
      candidates = [
        CommandCandidateItem(
          id: "win.invalid",
          title: "未匹配到窗口布局命令",
          subtitle:
            "示例：/win left 1/2、/win right 2/3、/win top-left、/win max、/win center 80%、/win next、/win undo",
          badge: "提示",
          icon: "macwindow.on.rectangle"
        )
      ]
      selectedIndex = 0
      return
    }

    var map: [String: WindowLayoutTargetSpec] = [:]
    candidates = parsed.map { candidate in
      let id = "win.\(candidate.id)"
      map[id] = candidate.spec
      return CommandCandidateItem(
        id: id,
        title: candidate.title,
        subtitle: candidate.subtitle,
        badge: candidate.badge,
        icon: candidate.symbolName
      )
    }
    pendingWindowLayoutSpecs = map
    selectedIndex = 0
  }

  private func updateKeepAwakeCandidates(rawInput: String) {
    let status = keepAwakeStatusProvider?() ?? (isActive: false, summary: "防休眠未接入")
    var commandMap: [String: KeepAwakeCommandParser.Command] = [:]
    var items: [CommandCandidateItem] = []

    if let parsed = KeepAwakeCommandParser.parse(rawInput) {
      let id = "awake.direct"
      commandMap[id] = parsed
      let title: String
      let badge: String
      switch parsed {
      case .status:
        title = status.summary
        badge = status.isActive ? "运行中" : "未开启"
      case .activate(let preset):
        title = "开启防休眠：\(preset.shortLabel)"
        badge = "开启"
      case .stop:
        title = "停止防休眠"
        badge = "停止"
      }
      items.append(
        CommandCandidateItem(
          id: id,
          title: title,
          subtitle: "公开 IOKit 电源断言（+0 TCC、不含合盖防休眠）",
          badge: badge,
          icon: "cup.and.saucer.fill"
        ))
    }

    for candidate in KeepAwakeCommandParser.candidates(for: rawInput) {
      guard !items.contains(where: { $0.id == candidate.id }) else { continue }
      if let parsed = KeepAwakeCommandParser.parse(
        candidate.insertCommandText
          ?? candidate.id.replacingOccurrences(of: "awake.", with: "/awake ")
      ) {
        commandMap[candidate.id] = parsed
      } else {
        commandMap[candidate.id] = .status
      }
      items.append(candidate)
    }

    items.append(
      CommandCandidateItem(
        id: "awake.openSettings",
        title: "打开防休眠设置",
        subtitle: "配置允许显示器休眠、低电量阈值与状态栏徽章",
        badge: "设置",
        icon: "cup.and.saucer"
      ))
    pendingKeepAwakeCommands = commandMap
    candidates = items
    selectedIndex = 0
  }

  private func updateURLCleanerCandidates(rawInput: String) {
    guard let arg = URLCleanerEngine.extractArgument(rawInput), !arg.isEmpty else {
      candidates = [
        CommandCandidateItem(
          id: "urlclean.hint",
          title: "输入链接以移除跟踪参数",
          subtitle: "示例：cleanurl https://example.com/?utm_source=x&fbclid=1",
          badge: "提示",
          icon: "link"
        )
      ]
      selectedIndex = 0
      return
    }
    guard let result = URLCleanerEngine.clean(arg) else {
      candidates = [
        CommandCandidateItem(
          id: "urlclean.invalid",
          title: "链接格式不支持或超出安全限制",
          subtitle: "仅支持合法 http/https 链接（不含 userinfo 与控制字符，上限 8 KiB）",
          badge: "无效",
          icon: "exclamationmark.triangle"
        )
      ]
      selectedIndex = 0
      return
    }
    guard result.didChange else {
      candidates = [
        CommandCandidateItem(
          id: "urlclean.unchanged",
          title: "未发现可移除的跟踪参数",
          subtitle: result.cleaned,
          badge: "干净",
          icon: "checkmark.circle"
        )
      ]
      selectedIndex = 0
      return
    }
    pendingCleanedURLs = ["urlclean.copy": result.cleaned]
    candidates = [
      CommandCandidateItem(
        id: "urlclean.copy",
        title: result.cleaned,
        subtitle:
          "已移除 \(result.removedParameters.count) 个参数：\(result.removedParameters.joined(separator: ", ")) · 按 ↩ 安全复制",
        badge: "净化",
        icon: "link.badge.plus",
        copyValue: result.cleaned,
        isSecretTransient: true
      )
    ]
    selectedIndex = 0
  }

  // MARK: - Pack B Inline Quick Commands (/color, /net, /snip, /ssh, /tool)

  private static func isColorCommand(_ trimmed: String) -> Bool {
    let lower = trimmed.lowercased()
    return lower == "/color" || lower.hasPrefix("/color ")
      || lower == "pickcolor" || lower.hasPrefix("pickcolor ")
  }

  private static func isNetworkCommand(_ trimmed: String) -> Bool {
    let lower = trimmed.lowercased()
    return lower == "/net" || lower.hasPrefix("/net ")
      || lower == "/proxy" || lower.hasPrefix("/proxy ")
      || isHostsCommand(lower)
  }

  private static let hostsCommandPrefixes = [
    "主机映射", "域名映射", "映射", "hosts manager", "host mappings", "host mapping",
    "/hosts", "hosts", "/switchhosts", "switchhosts",
  ]

  private static func isHostsCommand(_ input: String) -> Bool {
    let lower = input.lowercased()
    return hostsCommandPrefixes.contains {
      lower == $0 || lower.hasPrefix($0 + " ")
    }
  }

  private var hostsManagerCandidate: CommandCandidateItem? {
    guard onOpenHostsManager != nil else { return nil }
    return CommandCandidateItem(
      id: "hosts.openManager",
      title: DevPilotLanguage.text("打开主机映射…", "Open Hosts Manager…"),
      subtitle: DevPilotLanguage.text(
        "按 ↩ 前往「设置 → 主机映射」新建或编辑配置，预览差异后应用",
        "Press ↩ to create or edit profiles in Settings → Hosts Manager, then review and apply"),
      badge: DevPilotLanguage.text("管理", "Manage"),
      icon: "signpost.right.and.left"
    )
  }

  private static func isSnippetCommand(_ trimmed: String) -> Bool {
    let lower = trimmed.lowercased()
    return lower == "/snip" || lower.hasPrefix("/snip ")
      || lower == "/snippet" || lower.hasPrefix("/snippet ")
  }

  private static func isSSHCommand(_ trimmed: String) -> Bool {
    let lower = trimmed.lowercased()
    return lower == "/ssh" || lower.hasPrefix("/ssh ")
  }

  private static func isToolboxCommand(_ trimmed: String) -> Bool {
    let lower = trimmed.lowercased()
    return lower == "/tool" || lower.hasPrefix("/tool ")
  }

  private static func extractCommandArgument(_ trimmed: String, prefixes: [String]) -> String {
    let lower = trimmed.lowercased()
    for prefix in prefixes.sorted(by: { $0.count > $1.count }) {
      if lower == prefix { return "" }
      if lower.hasPrefix(prefix + " ") {
        return String(trimmed.dropFirst(prefix.count + 1)).trimmingCharacters(
          in: .whitespacesAndNewlines)
      }
    }
    return ""
  }

  private static func formatContrastRating(_ rating: ClipboardColorContrastRating) -> String {
    String(
      format: "%.2f:1 (%@)",
      locale: Locale(identifier: "en_US_POSIX"),
      rating.ratio,
      rating.badgeText
    )
  }

  private static func colorCandidates(
    for parsed: ClipboardParsedColor,
    includePicker: Bool = false
  ) -> [CommandCandidateItem] {
    let onWhite = formatContrastRating(parsed.contrastOnWhite)
    let onBlack = formatContrastRating(parsed.contrastOnBlack)
    let contrastSummary = "白底 \(onWhite) · 黑底 \(onBlack) · 推荐文字 \(parsed.recommendedTextHex)"
    let hex = parsed.formatted(.hex)
    let rgb = parsed.formatted(.rgb)
    let hsl = parsed.formatted(.hsl)

    var items: [CommandCandidateItem] = [
      CommandCandidateItem(
        id: "color.copy.hex",
        title: hex,
        subtitle: "HEX · \(contrastSummary) · ↩ 复制",
        badge: "HEX",
        icon: "paintpalette.fill",
        copyValue: hex
      ),
      CommandCandidateItem(
        id: "color.copy.rgb",
        title: rgb,
        subtitle: "RGB · \(contrastSummary) · ↩ 复制",
        badge: "RGB",
        icon: "paintpalette",
        copyValue: rgb
      ),
    ]
    if parsed.hasExplicitAlpha {
      let rgba = parsed.formatted(.rgba)
      items.append(
        CommandCandidateItem(
          id: "color.copy.rgba",
          title: rgba,
          subtitle: "RGBA · \(contrastSummary) · ↩ 复制",
          badge: "RGBA",
          icon: "paintpalette",
          copyValue: rgba
        )
      )
    }
    items.append(
      CommandCandidateItem(
        id: "color.copy.hsl",
        title: hsl,
        subtitle: "HSL · \(contrastSummary) · ↩ 复制",
        badge: "HSL",
        icon: "paintpalette",
        copyValue: hsl
      )
    )
    if includePicker {
      items.append(
        CommandCandidateItem(
          id: "color.pick",
          title: "屏幕取色（NSColorSampler）",
          subtitle: "重新采样屏幕颜色并转换为 sRGB HEX · +0 权限",
          badge: "取色",
          icon: "eyedropper.halffull"
        )
      )
    }
    return items
  }

  private func updateColorCandidates(rawInput: String) {
    let arg = Self.extractCommandArgument(rawInput, prefixes: ["/color", "pickcolor"])
    if arg.isEmpty || arg.lowercased() == "pick" {
      candidates = [
        CommandCandidateItem(
          id: "color.pick",
          title: "屏幕取色（NSColorSampler）",
          subtitle: "系统原生取色器 · 自动转换 Display P3 → sRGB、计算对比度并复制 HEX",
          badge: "取色",
          icon: "eyedropper.halffull"
        )
      ]
      selectedIndex = 0
      return
    }
    guard let parsed = ClipboardColorParser.parse(arg) else {
      candidates = [
        CommandCandidateItem(
          id: "color.invalid",
          title: "无法识别颜色值「\(arg)」",
          subtitle: "支持 #RGB / #RRGGBB / #RRGGBBAA、rgb()、rgba()、hsl()、hsla()",
          badge: "无效",
          icon: "exclamationmark.triangle"
        ),
        CommandCandidateItem(
          id: "color.pick",
          title: "屏幕取色（NSColorSampler）",
          subtitle: "改用系统原生取色器采样屏幕颜色",
          badge: "取色",
          icon: "eyedropper.halffull"
        ),
      ]
      selectedIndex = 0
      return
    }
    candidates = Self.colorCandidates(for: parsed, includePicker: true)
    selectedIndex = 0
  }

  private func launchColorSampler() {
    let sampler = NSColorSampler()
    sampler.show { [weak self] sampled in
      guard let sampled else {
        Task { @MainActor [weak self] in
          self?.statusBanner = "已取消取色"
        }
        return
      }
      guard let srgb = sampled.usingColorSpace(.sRGB) else {
        Task { @MainActor [weak self] in
          self?.statusBanner = "无法将采样颜色转换为 sRGB 色彩空间。"
        }
        return
      }
      let parsed = ClipboardParsedColor(
        red: Double(srgb.redComponent),
        green: Double(srgb.greenComponent),
        blue: Double(srgb.blueComponent),
        alpha: Double(srgb.alphaComponent),
        hasExplicitAlpha: srgb.alphaComponent < 0.9999
      )
      Task { @MainActor [weak self] in
        guard let self, !self.isTerminated else { return }
        let hex = parsed.formatted(.hex)
        let onWhite = Self.formatContrastRating(parsed.contrastOnWhite)
        let onBlack = Self.formatContrastRating(parsed.contrastOnBlack)
        self.candidates = Self.colorCandidates(for: parsed, includePicker: true)
        self.selectedIndex = 0
        self.copyToPasteboard(hex, secretTransient: false)
        self.statusBanner = "已取色 \(hex)（已复制）· 白底 \(onWhite) · 黑底 \(onBlack)"
      }
    }
  }

  private func updateNetworkCandidates(rawInput: String) {
    let lower = rawInput.lowercased()
    let hostsQuery =
      Self.isHostsCommand(lower)
      ? Self.extractCommandArgument(rawInput, prefixes: Self.hostsCommandPrefixes)
      : ""
    candidates = [
      CommandCandidateItem(
        id: "net.loading",
        title: Self.isHostsCommand(lower)
          ? DevPilotLanguage.text("正在读取主机映射与网络状态…", "Reading hosts and network status…")
          : "正在采集本机网络、代理与 hosts 状态…",
        subtitle: Self.isHostsCommand(lower)
          ? DevPilotLanguage.text(
            "仅调用只读系统 API，自动脱敏代理凭据", "Read-only system APIs; proxy credentials are redacted")
          : "仅调用只读系统 API，自动脱敏代理凭据",
        badge: Self.isHostsCommand(lower) ? DevPilotLanguage.text("读取中", "Reading") : "采集中",
        icon: "network"
      )
    ]
    if Self.isHostsCommand(lower), let openManager = hostsManagerCandidate {
      candidates.insert(openManager, at: 0)
    }
    selectedIndex = 0
    let gen = packBGeneration
    packBTask = Task { [weak self] in
      let snapshot = await Task.detached(priority: .userInitiated) {
        NetworkProxyInspector.capture()
      }.value
      guard let self, !Task.isCancelled, self.packBGeneration == gen else { return }
      self.applyNetworkSnapshot(snapshot, command: lower, hostsQuery: hostsQuery)
    }
  }

  private func applyNetworkSnapshot(
    _ snapshot: NetworkProxySnapshot, command: String, hostsQuery: String = ""
  ) {
    let isHosts = Self.isHostsCommand(command)
    func hostsText(_ chinese: String, _ english: String) -> String {
      isHosts ? DevPilotLanguage.text(chinese, english) : chinese
    }
    let ipText = snapshot.primaryIPv4 ?? hostsText("无可用 IPv4", "No IPv4 available")
    let tunnelNames = Array(Set(snapshot.interfaces.filter(\.isVPNTunnel).map(\.name))).sorted()
    let vpnSubtitle =
      snapshot.hasVPNTunnel
      ? hostsText(
        "VPN 隧道：\(tunnelNames.prefix(4).joined(separator: ", "))",
        "VPN tunnels: \(tunnelNames.prefix(4).joined(separator: ", "))")
      : hostsText("未检测到 VPN 隧道", "No VPN tunnel detected")
    let ipItem = CommandCandidateItem(
      id: "net.ip",
      title: hostsText("本机 IPv4：\(ipText)", "Local IPv4: \(ipText)"),
      subtitle:
        "\(vpnSubtitle)\(snapshot.primaryIPv4 != nil ? hostsText(" · ↩ 复制 IP", " · ↩ Copy IP") : "")",
      badge: snapshot.hasVPNTunnel ? "VPN" : hostsText("网络", "Network"),
      icon: "network",
      copyValue: snapshot.primaryIPv4
    )

    var sysParts: [String] = []
    if let http = snapshot.proxy.httpProxy { sysParts.append("HTTP \(http)") }
    if let https = snapshot.proxy.httpsProxy { sysParts.append("HTTPS \(https)") }
    if let socks = snapshot.proxy.socksProxy { sysParts.append("SOCKS \(socks)") }
    if let pac = snapshot.proxy.pacURL { sysParts.append("PAC \(pac)") }
    let sysText =
      sysParts.isEmpty
      ? hostsText("系统代理：关闭", "System proxy: Off")
      : hostsText("系统代理：", "System proxy: ") + sysParts.joined(separator: " / ")

    var envParts: [String] = []
    if let http = snapshot.proxy.envHTTPProxy { envParts.append("HTTP \(http)") }
    if let https = snapshot.proxy.envHTTPSProxy { envParts.append("HTTPS \(https)") }
    if let all = snapshot.proxy.envAllProxy { envParts.append("ALL \(all)") }
    let envText =
      envParts.isEmpty
      ? hostsText("环境代理：未设置", "Environment proxy: Not set")
      : hostsText("环境代理：", "Environment proxy: ") + envParts.joined(separator: " / ")

    var proxyNotes: [String] = [envText]
    if snapshot.proxy.hasEnvSystemMismatch {
      proxyNotes.append(hostsText("⚠ 与系统代理不一致", "⚠ Differs from the system proxy"))
    }
    if snapshot.proxy.redactedCredentialsCount > 0 {
      proxyNotes.append(
        hostsText(
          "已脱敏 \(snapshot.proxy.redactedCredentialsCount) 处凭据",
          "\(snapshot.proxy.redactedCredentialsCount) credentials redacted"))
    }
    let proxyItem = CommandCandidateItem(
      id: "net.proxy",
      title: sysText,
      subtitle: hostsText(
        "\(proxyNotes.joined(separator: " · ")) · ↩ 复制脱敏摘要",
        "\(proxyNotes.joined(separator: " · ")) · ↩ Copy redacted summary"),
      badge: snapshot.proxy.hasEnvSystemMismatch
        ? hostsText("不一致", "Mismatch") : hostsText("代理", "Proxy"),
      icon: snapshot.proxy.hasEnvSystemMismatch
        ? "exclamationmark.triangle.fill" : "arrow.triangle.branch",
      copyValue: snapshot.redactedSummary
    )

    var hostsNotes: [String] = []
    if !snapshot.hosts.duplicateHostnames.isEmpty {
      hostsNotes.append(
        hostsText(
          "重复域名：\(snapshot.hosts.duplicateHostnames.prefix(5).joined(separator: ", "))",
          "Duplicate hosts: \(snapshot.hosts.duplicateHostnames.prefix(5).joined(separator: ", "))")
      )
    }
    if let error = snapshot.hosts.errorDescription {
      hostsNotes.append(
        isHosts && DevPilotLanguage.current == .english
          ? "Cannot read /etc/hosts. Check file permissions." : error)
    } else if hostsNotes.isEmpty {
      let preview = snapshot.hosts.entries.prefix(3).map {
        "\($0.ip) \($0.hostnames.joined(separator: " "))"
      }
      hostsNotes.append(
        preview.isEmpty
          ? hostsText("无自定义解析记录", "No custom records") : preview.joined(separator: " · "))
    }
    let hostsItem = CommandCandidateItem(
      id: "net.hosts",
      title: hostsText(
        "/etc/hosts 自定义记录：\(snapshot.hosts.customEntryCount) 条\(snapshot.hosts.wasTruncated ? "（已截断）" : "")",
        "/etc/hosts: \(snapshot.hosts.customEntryCount) custom records\(snapshot.hosts.wasTruncated ? " (truncated)" : "")"
      ),
      subtitle: hostsNotes.joined(separator: " · "),
      badge: snapshot.hosts.duplicateHostnames.isEmpty ? "hosts" : hostsText("重复", "Duplicates"),
      icon: snapshot.hosts.duplicateHostnames.isEmpty
        ? "doc.plaintext" : "exclamationmark.triangle"
    )

    let summaryItem = CommandCandidateItem(
      id: "net.summary",
      title: hostsText("复制脱敏网络诊断摘要", "Copy Redacted Network Summary"),
      subtitle: hostsText(
        "包含 IPv4、VPN 隧道、脱敏代理与 hosts 统计（不含任何凭据） · ↩ 复制",
        "IPv4, VPN tunnels, redacted proxies, and hosts counts · ↩ Copy"),
      badge: hostsText("摘要", "Summary"),
      icon: "doc.on.doc",
      copyValue: snapshot.redactedSummary
    )

    var items: [CommandCandidateItem]
    if command.hasPrefix("/proxy") {
      items = [proxyItem, ipItem, hostsItem]
    } else if Self.isHostsCommand(command) {
      items = [hostsManagerCandidate].compactMap { $0 } + [hostsItem]
      if let summary = hostsSummaryProvider?() {
        let previewTitles = summary.activeTitles.prefix(3).joined(separator: hostsText("、", ", "))
        let moreSuffix = summary.activeTitles.count > 3 ? hostsText(" 等", " and more") : ""
        let summaryTitle =
          summary.activeCount > 0
          ? hostsText(
            "主机映射：\(summary.activeCount) 个已启用",
            "Hosts Manager: \(summary.activeCount) profiles enabled")
          : hostsText("主机映射：当前无启用方案", "Hosts Manager: No enabled profiles")
        var subtitleParts: [String] = []
        if !previewTitles.isEmpty {
          subtitleParts.append("\(previewTitles)\(moreSuffix)")
        }
        if summary.hasPendingDraft {
          subtitleParts.append(hostsText("有未应用草稿", "Unapplied draft"))
        }
        subtitleParts.append(hostsText("仅只读展示", "Read only"))
        items.append(
          CommandCandidateItem(
            id: "net.hosts.switchSummary",
            title: summaryTitle,
            subtitle: subtitleParts.joined(separator: " · "),
            badge: summary.hasPendingDraft
              ? hostsText("待应用", "Pending") : hostsText("方案", "Profiles"),
            icon: "signpost.right.and.left"
          )
        )
      }
      if let enabledEntries = hostsEnabledEntriesProvider?(hostsQuery) {
        for (index, entry) in enabledEntries.prefix(15).enumerated() {
          items.append(
            CommandCandidateItem(
              id: "net.hosts.profileEntry.\(index)",
              title: entry.line,
              subtitle: hostsText(
                "方案：\(entry.profileTitle) · ↩ 复制记录",
                "Profile: \(entry.profileTitle) · ↩ Copy record"),
              badge: hostsText("方案记录", "Profile Record"),
              icon: "doc.text",
              copyValue: entry.line
            )
          )
        }
      }
      let matchingEntries = snapshot.hosts.entries.filter { entry in
        hostsQuery.isEmpty
          || "\(entry.ip) \(entry.hostnames.joined(separator: " "))"
            .localizedCaseInsensitiveContains(hostsQuery)
      }
      for (index, entry) in matchingEntries.prefix(10).enumerated() {
        let line = "\(entry.ip) \(entry.hostnames.joined(separator: " "))"
        items.append(
          CommandCandidateItem(
            id: "net.hosts.entry.\(index)",
            title: entry.hostnames.joined(separator: " "),
            subtitle: hostsText("\(entry.ip) · ↩ 复制记录", "\(entry.ip) · ↩ Copy record"),
            badge: hostsText("记录", "Record"),
            icon: "network.badge.shield.half.filled",
            copyValue: line
          )
        )
      }
      items.append(contentsOf: [ipItem, proxyItem])
    } else {
      items = [ipItem, proxyItem, hostsItem]
    }

    for (index, finding) in snapshot.findings.enumerated() {
      items.append(
        CommandCandidateItem(
          id: "net.finding.\(index)",
          title: isHosts ? localizedHostsFinding(finding, snapshot: snapshot).title : finding.title,
          subtitle: isHosts
            ? localizedHostsFinding(finding, snapshot: snapshot).detail : finding.detail,
          badge: finding.severity == .warning
            ? hostsText("警告", "Warning") : hostsText("信息", "Info"),
          icon: finding.severity == .warning ? "exclamationmark.triangle" : "info.circle"
        )
      )
    }
    items.append(summaryItem)
    candidates = items
    selectedIndex = 0
  }

  private func localizedHostsFinding(
    _ finding: NetworkDiagnosticFinding, snapshot: NetworkProxySnapshot
  ) -> (title: String, detail: String) {
    guard DevPilotLanguage.current == .english else { return (finding.title, finding.detail) }
    switch finding.title {
    case "代理配置不一致":
      return ("Proxy Settings Differ", "System and terminal environment proxy settings differ.")
    case "代理凭据已脱敏":
      return (
        "Proxy Credentials Redacted",
        "Credentials were redacted in \(snapshot.proxy.redactedCredentialsCount) proxy fields."
      )
    case "检测到 VPN 隧道":
      let names = Array(Set(snapshot.interfaces.filter(\.isVPNTunnel).map(\.name))).sorted()
      return (
        "VPN Tunnel Detected", "Active interfaces: \(names.prefix(4).joined(separator: ", "))."
      )
    case "hosts 存在重复域名":
      return (
        "Duplicate Hosts",
        "\(snapshot.hosts.duplicateHostnames.count) repeated hosts: \(snapshot.hosts.duplicateHostnames.prefix(5).joined(separator: ", "))."
      )
    case "hosts 内容已截断":
      return (
        "Hosts Preview Truncated", "Only the first 256 KiB and up to 200 custom records are shown."
      )
    case "hosts 读取受限":
      return ("Cannot Read Hosts", "Check file permissions and reload /etc/hosts.")
    default:
      return (finding.title, finding.detail)
    }
  }

  private func updateSnippetCandidates(rawInput: String) {
    let query = Self.extractCommandArgument(rawInput, prefixes: ["/snippet", "/snip"])
    let loaded: (catalog: TextSnippetCatalog, needsReset: Bool) =
      snippetCatalogProvider?() ?? (catalog: TextSnippetCatalog(), needsReset: false)
    var items: [CommandCandidateItem] = []

    if loaded.needsReset {
      items.append(
        CommandCandidateItem(
          id: "snip.openSettings.reset",
          title: "快捷文本片段配置损坏或版本不兼容",
          subtitle: "按 ↩ 前往「设置 → 剪贴板」恢复默认配置（原数据将保留直至确认重置）",
          badge: "需恢复",
          icon: "exclamationmark.triangle.fill"
        )
      )
    }

    let filtered = TextSnippetEngine.filter(loaded.catalog.snippets, query: query)
    let clipText = latestClipboardTextProvider?()
    for snippet in filtered.prefix(30) {
      let displayTitle =
        snippet.keyword.isEmpty ? snippet.name : "\(snippet.keyword) — \(snippet.name)"
      do {
        let expanded = try TextSnippetEngine.expand(snippet, clipboardText: clipText)
        let preview = String(expanded.replacingOccurrences(of: "\n", with: " ↵ ").prefix(120))
        items.append(
          CommandCandidateItem(
            id: "snip.item.\(snippet.id.uuidString)",
            title: displayTitle,
            subtitle: "\(preview) · ↩ 复制展开结果",
            badge: snippet.keyword.isEmpty ? "片段" : snippet.keyword,
            icon: "text.insert",
            copyValue: expanded,
            isSecretTransient: false
          )
        )
      } catch {
        let isCredentialBlocked =
          (error as? TextSnippetEngine.ExpandFailure) == .credentialDetected
        items.append(
          CommandCandidateItem(
            id: "snip.blocked.\(snippet.id.uuidString)",
            title: displayTitle,
            subtitle: error.localizedDescription,
            badge: isCredentialBlocked ? "已拦截" : "不可用",
            icon: isCredentialBlocked ? "lock.shield.fill" : "exclamationmark.triangle"
          )
        )
      }
    }

    if filtered.isEmpty && !loaded.needsReset {
      items.append(
        CommandCandidateItem(
          id: "snip.empty",
          title: loaded.catalog.snippets.isEmpty
            ? "暂无快捷文本片段" : "未找到匹配「\(query)」的片段",
          subtitle: "支持 {date} / {time} / {datetime} / {iso8601} / {ts} / {uuid} / {clipboard}",
          badge: "提示",
          icon: "text.badge.plus"
        )
      )
    }

    items.append(
      CommandCandidateItem(
        id: "snip.openSettings",
        title: "管理快捷文本片段…",
        subtitle: "按 ↩ 打开「设置 → 剪贴板」新增、编辑或管理文本片段",
        badge: "设置",
        icon: "gearshape"
      )
    )
    candidates = items
    selectedIndex = 0
  }

  private static func isValidSSHUser(_ user: String) -> Bool {
    let utf8 = user.utf8
    guard utf8.count >= 1, utf8.count <= 64, let first = utf8.first, first != 0x2D else {
      return false
    }
    return utf8.allSatisfy { byte in
      (byte >= 0x41 && byte <= 0x5A)
        || (byte >= 0x61 && byte <= 0x7A)
        || (byte >= 0x30 && byte <= 0x39)
        || byte == 0x2E || byte == 0x5F || byte == 0x2D
    }
  }

  private static func safeSSHURL(for host: SSHHostEntry) -> URL? {
    guard SSHConfigParser.isValidAlias(host.alias) else { return nil }
    var components = URLComponents()
    components.scheme = "ssh"
    components.host = host.alias
    if let user = host.user, isValidSSHUser(user) {
      components.user = user
    }
    if let port = host.port, (1...65535).contains(port) {
      components.port = port
    }
    return components.url
  }

  private func updateSSHCandidates(rawInput: String) {
    let query = Self.extractCommandArgument(rawInput, prefixes: ["/ssh"])
    candidates = [
      CommandCandidateItem(
        id: "ssh.loading",
        title: "正在读取 ~/.ssh/config…",
        subtitle: "仅解析只读别名与连接信息，不读取 IdentityFile 或私钥内容",
        badge: "读取中",
        icon: "terminal"
      )
    ]
    selectedIndex = 0
    let gen = packBGeneration
    packBTask = Task { [weak self] in
      let loaded = await Task.detached(priority: .userInitiated) {
        SSHConfigParser.load()
      }.value
      guard let self, !Task.isCancelled, self.packBGeneration == gen else { return }
      self.applySSHLoadResult(loaded, query: query)
    }
  }

  private func applySSHLoadResult(_ result: SSHConfigLoadResult, query: String) {
    let filtered = SSHConfigParser.filter(result.hosts, query: query)
    var urlMap: [String: URL] = [:]
    var items: [CommandCandidateItem] = []

    for host in filtered.prefix(20) {
      guard let command = SSHConfigParser.safeSSHCommand(for: host.alias) else { continue }
      let userPrefix = host.user.map { "\($0)@" } ?? ""
      let hostLabel = host.hostName ?? host.alias
      let portSuffix = host.port.map { ":\($0)" } ?? ""
      var details: [String] = ["\(userPrefix)\(hostLabel)\(portSuffix)"]
      if let jump = host.proxyJump {
        details.append("跳板 \(jump)")
      }
      details.append("来源 \(host.sourceFileName)")
      details.append("↩ 复制命令")

      items.append(
        CommandCandidateItem(
          id: "ssh.copy.\(host.alias)",
          title: host.alias,
          subtitle: details.joined(separator: " · "),
          badge: "SSH",
          icon: "terminal",
          copyValue: command
        )
      )
      if let url = Self.safeSSHURL(for: host) {
        let openID = "ssh.open.\(host.alias)"
        urlMap[openID] = url
        items.append(
          CommandCandidateItem(
            id: openID,
            title: "在终端中打开 SSH：\(host.alias)",
            subtitle: "通过 ssh:// 安全 URL 启动终端（无 shell 拼接、无额外权限）",
            badge: "打开",
            icon: "arrow.up.forward.app"
          )
        )
      }
    }

    if items.isEmpty {
      items.append(
        CommandCandidateItem(
          id: "ssh.empty",
          title: result.hosts.isEmpty
            ? "未在 ~/.ssh/config 中发现可用主机" : "未找到匹配「\(query)」的 SSH 主机",
          subtitle: "仅解析本机只读配置，不读取私钥内容或 IdentityFile",
          badge: "SSH",
          icon: "terminal"
        )
      )
    }

    var notes: [String] = []
    if result.skippedUnsafeIncludes > 0 {
      notes.append("已跳过 \(result.skippedUnsafeIncludes) 个不安全 Include")
    }
    if result.skippedInvalidAliases > 0 {
      notes.append("已跳过 \(result.skippedInvalidAliases) 个非法别名")
    }
    if result.wasTruncated {
      notes.append("配置超过 256 KiB 已截断")
    }
    statusBanner = notes.isEmpty ? nil : notes.joined(separator: " · ")
    pendingSSHURLs = urlMap
    candidates = items
    selectedIndex = 0
  }

  private func updateToolboxCandidates(query: String) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let toolboxItems = BundledToolboxCatalog.search(trimmed).prefix(trimmed.isEmpty ? 12 : 20).map {
      entry in
      CommandCandidateItem(
        id: "toolbox.\(entry.slug)",
        title: entry.title,
        subtitle: "\(entry.subtitle) · /tool \(entry.slug) · ↩ 打开",
        badge: "工具箱",
        icon: "wrench.and.screwdriver"
      )
    }

    if trimmed.isEmpty {
      let inlineCatalog = BuiltInToolsEngine.emptyStateCatalog().filter {
        !["cat.find", "cat.wf", "cat.bot"].contains($0.id)
      }
      candidates = inlineCatalog + toolboxItems
      selectedIndex = 0
      return
    }

    if let match = BuiltInToolsEngine.evaluate(query) {
      switch match {
      case .candidates(let items):
        candidates = items + toolboxItems
        selectedIndex = 0
      case .translate(let trQuery, let preferYoudao):
        updateLiveTranslationCandidates(query: trQuery, preferYoudao: preferYoudao)
      }
      return
    }

    let catalogMatches = BuiltInToolsEngine.emptyStateCatalog().filter {
      !["cat.find", "cat.wf", "cat.bot"].contains($0.id)
        && ($0.title.localizedCaseInsensitiveContains(trimmed)
          || $0.subtitle.localizedCaseInsensitiveContains(trimmed))
    }
    candidates = toolboxItems + catalogMatches
    selectedIndex = 0
  }

  private func openSettingsByName(_ name: String) {
    switch name {
    case "gateway": onOpenSettingsPane?(.gateway)
    case "localLLM": onOpenSettingsPane?(.localLLM)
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

  enum SuggestedRoot: String, CaseIterable {
    case documents, downloads, desktop, pictures

    var title: String {
      switch self {
      case .documents: "文稿"
      case .downloads: "下载"
      case .desktop: "桌面"
      case .pictures: "图片"
      }
    }

    var url: URL? {
      let directory: FileManager.SearchPathDirectory =
        switch self {
        case .documents: .documentDirectory
        case .downloads: .downloadsDirectory
        case .desktop: .desktopDirectory
        case .pictures: .picturesDirectory
        }
      return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
  }

  func saveFileTypes(_ types: FileSearchTypePreferences) throws {
    try fileSearchStore.saveTypes(types)
    if let fileQuery { scheduleFileSearch(queryText: fileQuery) }
  }

  func resetFileTypes() {
    fileSearchStore.resetTypes()
    if let fileQuery { scheduleFileSearch(queryText: fileQuery) }
  }

  func resetFileSearchRoots() {
    fileSearchStore.resetCorruptStorage()
    updateFileSearchSummaryMessage()
    if let fileQuery { scheduleFileSearch(queryText: fileQuery) }
  }

  func chooseFileSearchRoot(startingAt directory: URL? = nil, replacing id: UUID? = nil) {
    guard commandFlags.fileSearchEnabled, !fileSearchStore.requiresRecovery else { return }
    guard !isChoosingFileSearchRoot else { return }
    let panel = NSOpenPanel()
    panel.directoryURL = directory
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    panel.prompt = "添加搜索目录"
    panel.message = "仅将所选目录加入应用内搜索范围，索引文件名与元数据，不读取文件内容；系统自动排除 ~/.ssh、.env 等敏感文件。"
    isChoosingFileSearchRoot = true
    defer { isChoosingFileSearchRoot = false }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    authorizeFileSearchRoot(url: url, replacing: id)
  }

  func authorizeFileSearchRoot(url: URL, replacing id: UUID? = nil) {
    guard commandFlags.fileSearchEnabled, !fileSearchStore.requiresRecovery else { return }
    do {
      var next = fileSearchStore.roots
      if let id, !next.contains(where: { $0.id == id }) { return }
      let authorized = try FileSearchRoot(id: id ?? UUID(), url: url)
      let previous = next.first { $0.normalizedPath == authorized.url.path }
      if let id, let previous, id != previous.id {
        fileSearchStatusMessage = "该目录已在搜索范围内，请选择其他目录。"
        return
      }
      if let id { next.removeAll { $0.id == id } }
      if previous == nil && next.count >= FileSearchPreferencesStore.maxRoots {
        fileSearchStatusMessage = "最多可添加 \(FileSearchPreferencesStore.maxRoots) 个目录，请先移除一个。"
        statusBanner = fileSearchStatusMessage
        return
      }
      if let previous { next.removeAll { $0.id == previous.id } }
      next.append(
        SavedFileSearchRoot(
          id: authorized.id, normalizedPath: authorized.url.path,
          identitySnapshot: authorized.snapshot))
      try fileSearchStore.save(next)
      if let replaced = id ?? previous?.id { detachRoot(id: replaced) }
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
    if !queryText.hasPrefix("/") && !queryText.hasPrefix("~/") && queryText != "~" {
      navigationRootID = nil
    }
    let typeSummary = fileSearchStore.types.summary
    let scope =
      navigationRootID.flatMap { authorizedRoots[$0]?.url.lastPathComponent }
      ?? "\(authorizedRoots.count) 个目录"
    statusBanner = "\(scope) · \(typeSummary)"
    if fileSearchStore.requiresRecovery || fileSearchStore.typesRequireRecovery
      || (authorizedRoots.isEmpty && !rootStates.isEmpty)
    {
      statusBanner = nil
      candidates = [
        CommandCandidateItem(
          id: "fs.recover", title: "请在文件设置中恢复搜索范围或文档类型",
          subtitle: "按 ↩ 打开设置", badge: "文件", icon: "exclamationmark.triangle",
          secondaryAction: .openSettings("fileSearch"))
      ]
      selectedIndex = 0
      return
    }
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
    guard
      let parsed = try? FileSearchQuery.parse(
        queryText, limit: 30, fileExtensions: fileSearchStore.types.fileExtensions)
    else {
      candidates = [
        CommandCandidateItem(
          id: "fs.invalid", title: "查询路径非法（禁止 .. 越界或 NUL）",
          subtitle: "请在已添加的搜索目录范围内搜索", badge: "受限", icon: "exclamationmark.triangle")
      ]
      selectedIndex = 0
      return
    }
    if parsed.mode != .navigate {
      if parsed.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        candidates = [
          CommandCandidateItem(
            id: "fs.browse", title: "输入文件名，或按 ↩ 浏览已添加的目录",
            subtitle: "⌘↩ 管理搜索范围与文档类型", badge: "文件", icon: "folder",
            secondaryAction: .openSettings("fileSearch"), insertCommandText: "/find /")
        ]
        selectedIndex = 0
        return
      }
    }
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
        collected.sort { $0.0.precedesByRelevance($1.0, foldersFirst: parsed.foldersFirst) }
        let top = collected.prefix(parsed.limit)
        let selection = refreshing ? self.currentFileSelection?() : nil
        if top.isEmpty {
          self.candidates = [
            CommandCandidateItem(
              id: "fs.empty",
              title: queryText.isEmpty ? "输入文件名、/ 或 ~ 开始查找" : "未找到匹配「\(queryText)」的文件",
              subtitle: "按 ↩ 检查搜索范围和文档类型",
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

  // MARK: - Workflows

  private enum WorkflowLibraryError: LocalizedError {
    case invalidFile
    case duplicateImport
    case storageUnavailable
    case needsSavedEntry
    case requiresApproval
    case invalidInput
    case generationFailed

    var errorDescription: String? {
      switch self {
      case .invalidFile: "请选择大小符合限制的工作流文件。"
      case .duplicateImport: "这个工作流已导入，请从工作流列表打开。"
      case .storageUnavailable: "无法读取原有工作流，已保留已保存的数据。"
      case .needsSavedEntry: "请保存已启用且可运行的工作流入口。"
      case .requiresApproval: "请先审阅并授权当前入口。"
      case .invalidInput: "输入不符合该关键词的参数要求。"
      case .generationFailed: "无法生成本次候选。"
      }
    }
  }

  private func readWorkflowFile(_ url: URL, maxBytes: Int) throws -> Data {
    guard url.isFileURL else { throw WorkflowLibraryError.invalidFile }
    let descriptor = url.withUnsafeFileSystemRepresentation { path in
      path.map { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) } ?? -1
    }
    guard descriptor >= 0 else { throw WorkflowLibraryError.invalidFile }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_size > 0, info.st_size <= maxBytes,
      let data = try handle.read(upToCount: maxBytes + 1), data.count == info.st_size
    else { throw WorkflowLibraryError.invalidFile }
    return data
  }

  func importWorkflowDocument(from url: URL) throws -> WorkflowDocument {
    guard workflowDocumentLoadError == nil else { throw WorkflowLibraryError.storageUnavailable }
    if url.pathExtension.lowercased() == "alfredworkflow" {
      let archive = try AlfredWorkflowArchive.read(
        readWorkflowFile(url, maxBytes: AlfredWorkflowArchive.maximumArchiveBytes))
      var draft = try WorkflowDocument.importAlfred(archive)
      if let bundleID = draft.sourceBundleID, !bundleID.isEmpty,
        let existing = workflowDocuments.first(where: { $0.sourceBundleID == bundleID })
      {
        guard existing.sourceDigest != archive.digest else {
          throw WorkflowLibraryError.duplicateImport
        }
        draft.id = existing.id
      }
      return draft
    }
    return try WorkflowDocumentStore.importNative(
      readWorkflowFile(url, maxBytes: WorkflowDocumentStore.maxNativeBytes))
  }

  func saveWorkflowDocument(_ document: WorkflowDocument) throws {
    var next = workflowDocuments
    if let index = next.firstIndex(where: { $0.id == document.id }) {
      next[index] = document
    } else {
      next.append(document)
    }
    try setWorkflowDocuments(next)
  }

  func deleteWorkflowDocument(_ id: UUID) throws {
    try setWorkflowDocuments(workflowDocuments.filter { $0.id != id })
  }

  private func setWorkflowDocuments(_ documents: [WorkflowDocument]) throws {
    guard workflowDocumentLoadError == nil else { throw WorkflowLibraryError.storageUnavailable }
    try workflowDocumentStore.save(documents)
    let previous = workflowEntries
    let oldKeys = documentApprovalKeys
    workflowDocuments = documents
    rebuildWorkflowEntries()
    let obsolete = Set(oldKeys.values).subtracting(documentApprovalKeys.values)
    if !rememberedApprovals.isDisjoint(with: obsolete) {
      saveApprovals(rememberedApprovals.subtracting(obsolete))
    }
    for entry in previous.values
    where oldKeys[entry.id] != documentApprovalKeys[entry.id]
      || workflowEntries[entry.id]?.behaviorSignature != entry.behaviorSignature
    {
      revokeDocumentEntry(entry)
    }
    syncWorkflowHotKeys()
  }

  // Bind local consent to the compiled behavior and source, never to the name or canvas layout.
  private func approvalKey(_ fields: [String?]) -> String? {
    guard let data = try? JSONEncoder().encode(fields) else { return nil }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private func presetApprovalKey(_ preset: BuiltInWorkflowPreset) -> String? {
    guard !preset.requiresGateway, preset.manifest.permissions == [.localReadOnly],
      preset.manifest.importID == nil
    else { return nil }
    let digest = preset.manifest.stableDigest
    guard !digest.isEmpty else { return nil }
    return approvalKey(["preset", preset.id, preset.commandAlias, digest])
  }

  private func rebuildWorkflowEntries() {
    workflowEntries.removeAll(keepingCapacity: true)
    documentApprovalKeys.removeAll(keepingCapacity: true)
    for document in workflowDocuments where document.isEnabled {
      for entry in document.compiledEntries() {
        workflowEntries[entry.id] = entry
        guard entry.isRunnable else { continue }
        let digest = entry.manifest?.stableDigest
        if let manifest = entry.manifest {
          guard manifest.permissions == (entry.hasScript ? [.executeScript] : [.localReadOnly]),
            manifest.importID == nil,
            digest?.isEmpty == false
          else { continue }
        }
        documentApprovalKeys[entry.id] = approvalKey([
          "entry", document.id.uuidString, document.sourceBundleID, document.sourceDigest,
          document.sourceVersion, entry.behaviorSignature, digest,
        ])
      }
    }
  }

  private func saveApprovals(_ keys: Set<String>) {
    workflowDocumentStore.rememberedApprovalDigests = keys
    rememberedApprovals = keys
  }

  private func isRemembered(_ entry: WorkflowDocument.Entry) -> Bool {
    guard let key = documentApprovalKeys[entry.id] else { return false }
    return rememberedApprovals.contains(key)
  }

  private func savedWorkflowEntry(
    _ draft: WorkflowDocument, triggerID: String
  ) -> WorkflowDocument.Entry? {
    guard draft.isEnabled,
      let saved = workflowDocuments.first(where: { $0.id == draft.id }),
      saved.sourceDigest == draft.sourceDigest, saved.sourceBundleID == draft.sourceBundleID,
      saved.sourceVersion == draft.sourceVersion,
      let editedEntry = draft.compiledEntries().first(where: { $0.trigger.id == triggerID }),
      let savedEntry = workflowEntries[editedEntry.id], savedEntry.isRunnable,
      editedEntry.behaviorSignature == savedEntry.behaviorSignature
    else { return nil }
    return savedEntry
  }

  func isWorkflowDocumentEntryApproved(_ document: WorkflowDocument, triggerID: String) -> Bool {
    guard let entry = savedWorkflowEntry(document, triggerID: triggerID) else { return false }
    return approvedDocumentEntries.contains(entry.behaviorSignature)
  }

  func isWorkflowDocumentEntryRemembered(_ document: WorkflowDocument, triggerID: String) -> Bool {
    guard let entry = savedWorkflowEntry(document, triggerID: triggerID) else { return false }
    return isRemembered(entry)
  }

  func approveWorkflowDocumentEntry(_ document: WorkflowDocument, triggerID: String) async throws {
    guard !isTerminated, !Task.isCancelled,
      let entry = savedWorkflowEntry(document, triggerID: triggerID)
    else {
      throw WorkflowLibraryError.needsSavedEntry
    }
    approvedDocumentEntries.insert(entry.behaviorSignature)
    syncWorkflowHotKeys()
  }

  func rememberWorkflowDocumentEntry(_ document: WorkflowDocument, triggerID: String) async throws {
    guard let entry = savedWorkflowEntry(document, triggerID: triggerID) else {
      throw WorkflowLibraryError.needsSavedEntry
    }
    try rememberEntries([entry])
  }

  func rememberWorkflowEntries(_ documents: [WorkflowDocument], reviewedIDs: Set<UUID>) async throws
  {
    // Validate the entire reviewed snapshot before granting anything, without suspension.
    var entries: [WorkflowDocument.Entry] = []
    for document in documents {
      guard document.isEnabled, workflowDocuments.contains(document) else {
        throw WorkflowLibraryError.needsSavedEntry
      }
      entries.append(
        contentsOf: document.compiledEntries().filter { $0.isRunnable && !$0.hasScript })
    }
    entries.removeAll(where: isRemembered)
    guard Set(entries.map(\.id)) == reviewedIDs else { throw WorkflowLibraryError.needsSavedEntry }
    try rememberEntries(entries)
  }

  private func rememberEntries(_ entries: [WorkflowDocument.Entry]) throws {
    guard !isTerminated, !Task.isCancelled, !entries.isEmpty else {
      throw WorkflowLibraryError.needsSavedEntry
    }
    let keys = try entries.map { entry in
      guard let key = documentApprovalKeys[entry.id] else {
        throw WorkflowLibraryError.needsSavedEntry
      }
      return key
    }
    saveApprovals(rememberedApprovals.union(keys))
    approvedDocumentEntries.formUnion(entries.map(\.behaviorSignature))
    syncWorkflowHotKeys()
  }

  func revokeWorkflowDocumentEntry(_ document: WorkflowDocument, triggerID: String) {
    guard let entry = savedWorkflowEntry(document, triggerID: triggerID) else { return }
    if let key = documentApprovalKeys[entry.id], rememberedApprovals.contains(key) {
      saveApprovals(rememberedApprovals.subtracting([key]))
    }
    revokeDocumentEntry(entry)
    syncWorkflowHotKeys()
  }

  private func revokeDocumentEntry(_ entry: WorkflowDocument.Entry) {
    approvedDocumentEntries.remove(entry.behaviorSignature)
    workflowHotKeys.removeValue(forKey: entry.id)?.unregister()
    if runningWorkflowID == entry.id { cancelWorkflow() }
    if publishedWorkflowEntryID == entry.id { clearWorkflowPanelResult() }
    if testedWorkflowEntryID == entry.id { clearWorkflowTestResult() }
    guard let manifest = entry.manifest else { return }
    revokeRuntimeGrant(manifest.id)
  }

  private func revokeRuntimeGrant(_ id: UUID) {
    let previous = workflowRevocationTask
    workflowRevocationTask = Task { [workflowRuntime] in
      await previous?.value
      await workflowRuntime.revoke(workflowID: id)
    }
  }

  private struct WorkflowRoute {
    let candidateID: String
    let keyword: String
    let name: String
    let subtitle: String
    let isApproved: Bool
    var preset: BuiltInWorkflowPreset? = nil
    var entry: WorkflowDocument.Entry? = nil

    var isRunnable: Bool { entry?.isRunnable ?? true }

    var clipboardChoice: ClipboardWorkflowChoice? {
      let revision: String
      if let preset, !preset.requiresGateway {
        revision = preset.manifest.stableDigest
      } else if let entry, entry.manifest != nil, entry.trigger.argument != .none {
        revision = entry.behaviorSignature
      } else {
        return nil
      }
      return ClipboardWorkflowChoice(
        id: candidateID + ":" + revision, title: "\(keyword) — \(name)", isApproved: isApproved)
    }
  }

  var clipboardWorkflowChoices: [ClipboardWorkflowChoice] {
    guard commandFlags.workflowEnabled else { return [] }
    return workflowRoutes().compactMap(\.clipboardChoice)
  }

  func runClipboardWorkflow(id: UUID, choiceID: String) {
    guard let draft = clipboardDraft, draft.id == id, case .workflow = draft.destination else {
      return
    }
    guard commandFlags.workflowEnabled else {
      statusBanner = "请先在「设置 → 工作流」启用工作流。"
      return
    }
    guard let route = workflowRoutes().first(where: { $0.clipboardChoice?.id == choiceID }) else {
      statusBanner = "工作流已更改，请重新选择。"
      return
    }
    guard route.isApproved else {
      statusBanner = WorkflowLibraryError.requiresApproval.localizedDescription
      return
    }
    guard !draft.text.isEmpty, draft.text.utf8.count <= WorkflowLimits.maxNodeOutputBytes,
      !draft.text.contains("\0")
    else {
      statusBanner = "剪贴板文本为空、超出工作流大小上限或含有无效字符。"
      return
    }
    guard ClipboardSecretScanner.shared.firstMatch(in: draft.text) == nil else {
      statusBanner = "检测到疑似密钥或口令，工作流已拦截。"
      return
    }
    if let preset = route.preset {
      runWorkflowPreset(preset, input: draft.text, inHUD: true, origin: .clipboardFiltered)
    } else if let entry = route.entry {
      runWorkflowDocumentEntry(entry, input: draft.text, inHUD: true, origin: .clipboardFiltered)
    }
  }

  private func workflowRoutes() -> [WorkflowRoute] {
    let presets = workflowPresets.map { preset in
      WorkflowRoute(
        candidateID: "wf.run." + preset.id, keyword: preset.commandAlias, name: preset.name,
        subtitle: preset.subtitle, isApproved: approvedWorkflowIDs.contains(preset.manifest.id),
        preset: preset)
    }
    let entries = workflowEntries.values.sorted {
      $0.trigger.keyword.localizedStandardCompare($1.trigger.keyword) == .orderedAscending
    }
    return presets
      + entries.map { entry in
        WorkflowRoute(
          candidateID: "wf.document." + entry.id.uuidString, keyword: entry.trigger.keyword,
          name: entry.trigger.title.isEmpty ? entry.trigger.keyword : entry.trigger.title,
          subtitle: entry.diagnostic ?? entry.trigger.subtitle,
          isApproved: approvedDocumentEntries.contains(entry.behaviorSignature), entry: entry)
      }
  }

  private func updateWorkflowCandidates(queryText: String) {
    let routes = workflowRoutes()
    let match = WorkflowDocument.longestKeywordMatch(queryText, keywords: routes.map(\.keyword))
    let visible: [WorkflowRoute]
    if let match, match.kind == .exact {
      visible = routes.filter { $0.keyword == match.keyword }
    } else if queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      visible = routes
    } else {
      visible = routes.filter {
        WorkflowDocument.longestKeywordMatch(queryText, keywords: [$0.keyword])?.kind == .prefix
      }
    }
    candidates = visible.prefix(50).map { route in
      CommandCandidateItem(
        id: route.candidateID, title: "\(route.keyword) — \(route.name)",
        subtitle: route.subtitle,
        badge: route.isRunnable ? (route.isApproved ? "已授权" : "待授权") : "待替换",
        icon: "flowchart", secondaryAction: .openSettings("workflow"))
    }
    if candidates.isEmpty {
      statusBanner = "没有匹配的工作流关键词。"
    }
    selectedIndex = 0
  }

  private func executeWorkflowCandidate(itemID: String, input: String) -> String? {
    let routes = workflowRoutes()
    guard let route = routes.first(where: { $0.candidateID == itemID }) else { return nil }
    guard let match = WorkflowDocument.longestKeywordMatch(input, keywords: routes.map(\.keyword)),
      match.keyword == route.keyword, match.kind == .exact
    else {
      if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "/wf " + route.keyword + " "
      }
      statusBanner = "请输入完整的工作流关键词。"
      return nil
    }
    if let preset = route.preset {
      runWorkflowPreset(preset, input: match.input, inHUD: true)
    } else if let entry = route.entry {
      if entry.trigger.withSpace, let separator = match.separator, separator != " " {
        statusBanner = "请用空格分隔关键词和参数。"
        return nil
      }
      runWorkflowDocumentEntry(entry, input: match.input, inHUD: true)
    }
    return nil
  }

  func testWorkflowDocument(_ document: WorkflowDocument, triggerID: String, input: String) {
    clearWorkflowTestResult()
    guard let entry = savedWorkflowEntry(document, triggerID: triggerID) else {
      workflowDocumentTestStatus = WorkflowLibraryError.needsSavedEntry.localizedDescription
      return
    }
    runWorkflowDocumentEntry(entry, input: input, inHUD: false)
  }

  func clearWorkflowTestResult() {
    if isWorkflowDocumentTestRunning { cancelWorkflow() }
    workflowTestCandidate = nil
    testedWorkflowEntryID = nil
    workflowDocumentTestStatus = nil
  }

  func copyWorkflowTestCandidate(_ value: String, secretTransient: Bool) {
    guard let candidate = workflowTestCandidate,
      candidate.value == value, candidate.isSecret == secretTransient
    else { return }
    let copied = SystemClipboardPasteboard.writeTransient(
      value, concealed: secretTransient, board: commandPasteboard())
    if copied { workflowTestCandidate = nil }
    workflowDocumentTestStatus = copied ? "已复制到剪贴板。" : "复制失败。"
  }

  private func clearWorkflowPanelResult() {
    if workflowCopyOutput != nil { clearStreamDrawer() }
    if publishedWorkflowEntryID != nil { candidates.removeAll { $0.id.hasPrefix("wf.result.") } }
    publishedWorkflowEntryID = nil
  }

  private func runWorkflowDocumentEntry(
    _ entry: WorkflowDocument.Entry, input: String, inHUD: Bool, origin: ActionOrigin = .userLiteral
  ) {
    func feedback(_ message: String?) {
      if inHUD { statusBanner = message } else { workflowDocumentTestStatus = message }
    }
    guard entry.isRunnable else {
      feedback(entry.diagnostic ?? "该入口需要替换不兼容节点。")
      return
    }
    guard approvedDocumentEntries.contains(entry.behaviorSignature) else {
      feedback(WorkflowLibraryError.requiresApproval.localizedDescription)
      return
    }
    do {
      try entry.validateInput(input)
    } catch {
      feedback(WorkflowLibraryError.invalidInput.localizedDescription)
      return
    }
    guard workflowTask == nil, !isStreaming else {
      feedback("请等待当前任务完成，或先取消。")
      return
    }
    if let manifest = entry.manifest {
      if !inHUD { testedWorkflowEntryID = entry.id }
      runWorkflowManifest(
        manifest, name: entry.trigger.keyword, input: input, inHUD: inHUD, documentEntry: true,
        origin: origin)
    } else if let generator = entry.nativeCandidate {
      guard let result = makeWorkflowTestCandidate(generator, input: input) else {
        feedback(WorkflowLibraryError.generationFailed.localizedDescription)
        return
      }
      clearStreamDrawer()
      if inHUD {
        publishedWorkflowEntryID = entry.id
        candidates = [
          CommandCandidateItem(
            id: "wf.result." + entry.id.uuidString, title: result.title,
            subtitle: result.subtitle, icon: result.isSecret ? "key.fill" : "number",
            copyValue: result.value, isSecretTransient: result.isSecret)
        ]
        selectedIndex = 0
      } else {
        testedWorkflowEntryID = entry.id
        workflowTestCandidate = result
      }
      feedback(nil)
      if inHUD && !result.isSecret { notifyWorkflowCompletion(entry.id) }
    }
  }

  private func notifyWorkflowCompletion(_ id: UUID) {
    guard let entry = workflowEntries[id], entry.sendsNotification,
      let postWorkflowNotification
    else { return }
    Task { [weak self] in
      guard let self, self.publishedWorkflowEntryID == id,
        self.approvedDocumentEntries.contains(entry.behaviorSignature)
      else { return }
      let sent = try? await postWorkflowNotification()
      guard self.publishedWorkflowEntryID == id, sent != true else { return }
      self.statusBanner = "工作流已完成。系统通知未送达，请检查通知权限。"
    }
  }

  private func makeWorkflowTestCandidate(
    _ generator: WorkflowDocument.NativeCandidate, input: String
  ) -> WorkflowTestCandidate? {
    switch generator {
    case .uuid:
      guard let uuid = BuiltInToolsEngine.uuidCandidates().first?.copyValue else { return nil }
      return WorkflowTestCandidate(
        title: uuid, subtitle: "UUID · 按回车复制", value: uuid, isSecret: false)
    case .password(let options):
      let override = input.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let length = override.isEmpty ? options.length : Int(override),
        WorkflowDocument.PasswordOptions.allowedLengths.contains(length)
      else { return nil }
      var alphabet = ""
      if options.letters { alphabet += "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ" }
      if options.digits { alphabet += "0123456789" }
      if options.punctuation { alphabet += "!\"#$%&'()*+,-./:;<=>?@[]^_{}\u{005C}|~" }
      guard
        let password = BuiltInToolsEngine.generateRandomString(
          length: length, alphabet: Array(alphabet))
      else { return nil }
      return WorkflowTestCandidate(
        title: password, subtitle: "\(length) 位密码 · 按回车安全复制", value: password, isSecret: true)
    }
  }

  func approveWorkflowPreset(_ preset: BuiltInWorkflowPreset) async {
    guard !isTerminated, !Task.isCancelled, workflowPresets.contains(preset),
      let key = presetApprovalKey(preset)
    else { return }
    saveApprovals(rememberedApprovals.union([key]))
    approvedWorkflowIDs.insert(preset.manifest.id)
    workflowTestStatus = "已启用「\(preset.name)」，重启后仍可使用。"
  }

  func revokeWorkflowPreset(_ preset: BuiltInWorkflowPreset) {
    guard workflowPresets.contains(preset), let key = presetApprovalKey(preset) else { return }
    saveApprovals(rememberedApprovals.subtracting([key]))
    approvedWorkflowIDs.remove(preset.manifest.id)
    if runningWorkflowID == preset.manifest.id { cancelWorkflow() }
    workflowTestStatus = "已停用「\(preset.name)」。"
    revokeRuntimeGrant(preset.manifest.id)
  }

  func cancelWorkflow() {
    guard let workflowTask else { return }
    let wasDocumentTest = isWorkflowDocumentTestRunning
    workflowTask.cancel()
    self.workflowTask = nil
    workflowInPanel = false
    runningWorkflowID = nil
    if wasDocumentTest {
      workflowDocumentTestStatus = "工作流已取消。"
    } else {
      workflowTestStatus = "工作流已取消。"
    }
    onCommandActivity?(false, nil)
  }

  func runWorkflowPreset(
    _ preset: BuiltInWorkflowPreset, input: String, inHUD: Bool, origin: ActionOrigin = .userLiteral
  ) {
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
    runWorkflowManifest(
      preset.manifest, name: preset.name, input: input, inHUD: inHUD, origin: origin)
  }

  private func runWorkflowManifest(
    _ manifest: WorkflowManifest, name: String, input: String, inHUD: Bool,
    documentEntry: Bool = false, origin: ActionOrigin = .userLiteral
  ) {
    func feedback(_ message: String) {
      if inHUD {
        statusBanner = message
      } else if documentEntry {
        workflowDocumentTestStatus = message
      } else {
        workflowTestStatus = message
      }
    }
    guard workflowTask == nil, !isStreaming else {
      feedback("请等待当前任务完成，或先取消。")
      return
    }
    if origin == .clipboardFiltered { clipboardDraft = nil }
    runningWorkflowID = manifest.id
    workflowInPanel = inHUD
    if !documentEntry { workflowTestOutput = "" }
    if inHUD { clearStreamDrawer() }
    feedback("正在运行「\(name)」…")
    onCommandActivity?(true, nil)
    // Both callers checked consent for this exact saved entry or catalog preset. Restore
    // the actor grant lazily so cold launches and immediate runs use the same path.
    workflowTask = Task { [weak self, workflowRuntime, workflowRevocationTask] in
      let outcome: Result<WorkflowRunResult, Error>
      do {
        await workflowRevocationTask?.value
        try Task.checkCancellation()
        try await workflowRuntime.approve(
          manifest, reviewedDigest: manifest.stableDigest,
          approvedNodeIDs: Set(manifest.nodes.map(\.id)), permissions: manifest.permissions)
        try Task.checkCancellation()
        outcome = .success(
          try await workflowRuntime.run(manifest, input: input, origin: origin))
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
      if inHUD { self.streamTitle = "工作流 · \(name)" }
      switch outcome {
      case .success(let result):
        let output = GatewayTextSanitizer.sanitize(result.output)
        if inHUD {
          self.publishedWorkflowEntryID = manifest.id
          self.workflowCopyOutput = result.output
          if documentEntry { self.notifyWorkflowCompletion(manifest.id) }
          self.streamOutput = output
          self.statusBanner =
            origin == .clipboardFiltered ? "工作流完成，可点按「复制」保存结果。" : "工作流完成，按 ⌘C 复制结果"
        } else if documentEntry {
          self.workflowTestCandidate = WorkflowTestCandidate(
            title: output, subtitle: "试运行结果", value: result.output, isSecret: false)
          self.workflowDocumentTestStatus = "已完成 \(result.record.nodeCount) 个步骤。"
        } else {
          self.workflowTestOutput = output
          self.workflowTestStatus = "已完成 \(result.record.nodeCount) 个步骤。"
        }
      case .failure(let error):
        let message: String
        switch error as? WorkflowRuntimeError {
        case .invalidJSON: message = "请输入有效的 JSON。"
        case .scriptFailed(let detail): message = GatewayTextSanitizer.sanitize(detail)
        case .timedOut: message = "工作流运行超时。"
        case .outputTooLarge: message = "工作流输出超过大小限制。"
        default: message = "工作流失败，请检查输入内容和大小。"
        }
        if inHUD {
          self.streamError = message
        } else if documentEntry {
          self.workflowDocumentTestStatus = message
        } else {
          self.workflowTestStatus = message
        }
      }
    }
  }

  func clearSession() {
    closePanel()
    cancelWorkflow()
    clearGatewayCredentials(deleteSaved: false)
    for entry in workflowEntries.values
    where !isRemembered(entry) && approvedDocumentEntries.contains(entry.behaviorSignature) {
      revokeDocumentEntry(entry)
    }
    workflowTestInput = ""
    workflowTestOutput = ""
    workflowTestStatus = nil
    clearWorkflowTestResult()
    workflowRunHistory.removeAll()
    Task { await workflowRuntime.clearHistory() }
  }

  // MARK: - OpenAI-Compatible Gateway & @bot

  /// Persist only the explicitly selected gateway API key. Youdao remains session-only.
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
      if changedEndpoint && newAPIKey == nil { next.rememberAPIKey = nil }
      if next.rememberAPIKey == true, let newProfile {
        let key = GatewayCredentialKey(profile: newProfile)
        // Validate the entire draft before replacing an existing Keychain entry.
        guard !gatewayStore.requiresRecovery else { throw GatewayCredentialError.invalidReference }
        try GatewayPreferencesStore.validate(next)
        if let value = pending[key] {
          credentials.invalidateRead()
          try credentials.keychain.set(value, for: key)
          pending[key] = nil
        } else if !credentials.keychain.contains(key) {
          throw GatewayCredentialError.missing
        }
      }
      try gatewayStore.save(next)
      if changed {
        credentials.invalidateRead()
        cancelModelList()
        clearBotConversation()
        if changedEndpoint || newAPIKey != nil { discoveredModels = [] }
      }
      credentials.values = pending
      gatewaySettings = next
      refreshCredentialIndicators()
      gatewayStatusMessage =
        next.rememberAPIKey == true
        ? "连接已保存。API Key 保存在本机钥匙串，重新安装后仍可使用。"
        : "已保存配置。新输入的密钥仅在本次解锁会话中有效。"
      return true
    } catch is GatewayCredentialError {
      gatewayStatusMessage = "未保存。请检查 API Key 和本机钥匙串访问权限。"
    } catch GatewayURLPolicyError.privateGatewayRequiresAuthorization {
      gatewayStatusMessage = "请填写私有网关的主机地址和允许连接的 IP。"
    } catch {
      gatewayStatusMessage = "未保存。请检查 HTTPS 地址、信任分类、模型和密钥格式。"
    }
    return false
  }

  func refreshCredentialIndicators() {
    let key = (try? gatewaySettings.makeProfile()).map { GatewayCredentialKey(profile: $0) }
    credentials.savedKey = gatewaySettings.rememberAPIKey == true ? key : nil
    let ready =
      key.map {
        credentials.values[$0] != nil
          || (credentials.savedKey == $0 && credentials.keychain.contains($0))
      } ?? false
    if ready != hasStoredGatewayKey { hasStoredGatewayKey = ready }
    hasStoredYoudaoKeys =
      credentials.values[gatewaySettings.youdaoAppKeyCredentialKey] != nil
      && credentials.values[gatewaySettings.youdaoAppSecretCredentialKey] != nil
  }

  func clearGatewayCredentials(deleteSaved: Bool = true) {
    credentials.invalidateRead()
    if deleteSaved, let key = credentials.savedKey {
      do {
        try credentials.keychain.removeValue(for: key)
        var next = gatewaySettings
        next.rememberAPIKey = nil
        try gatewayStore.save(next)
        gatewaySettings = next
      } catch {
        gatewayStatusMessage = "未能完成删除，请检查钥匙串及配置权限。"
        refreshCredentialIndicators()
        return
      }
    }
    cancelModelList()
    clearBotConversation()
    credentials.values.removeAll()
    gatewayCredentialsCleared.send()
    discoveredModels = []
    refreshCredentialIndicators()
    gatewayStatusMessage = deleteSaved ? "已清除当前网关密钥及有道会话凭据。" : nil
  }

  private func cancelModelList() {
    modelListTask?.cancel()
    modelListTask = nil
    isTestingGateway = false
  }

  func testGatewayAndRefreshModels() {
    guard gatewaySettings.isConfigured, hasStoredGatewayKey else {
      gatewayStatusMessage = "请先填写网关地址、信任分类、模型 ID 和密钥。"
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

  private var shouldRouteBotToManagedLocalLLM: Bool {
    let gatewayReady = gatewaySettings.isConfigured && hasStoredGatewayKey
    if localLLM.preferences.preferLocalBot && localLLM.isAvailableForInference {
      return true
    }
    if !gatewayReady && localLLM.isAvailableForInference {
      return true
    }
    return false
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
    if shouldRouteBotToManagedLocalLLM {
      do {
        _ = try LocalInferenceGuard.validateInput(
          LocalInferenceInput(userPrompt: trimmed, origins: [.userLiteral]),
          targetTrustClass: .onDevice)
        let turn = try Self.pendingBotTurn(history: conversation, prompt: trimmed)
        runManagedLocalLLMChat(
          title: "@bot · \(localLLM.activeModelDisplayName)",
          messages: turn.messages,
          pendingHistory: turn,
          origin: .userLiteral
        )
      } catch {
        streamTitle = "@bot 安全拦截"
        streamOutput = ""
        streamError = LocalLLMController.runtimeErrorMessage(error)
      }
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

  private func runManagedLocalLLMChat(
    title: String,
    messages: [OpenAIChatMessage],
    pendingHistory: GatewayConversation? = nil,
    origin: ActionOrigin = .userLiteral
  ) {
    guard workflowTask == nil, !isStreaming else {
      statusBanner = "请等待当前任务完成。"
      return
    }
    clearStreamDrawer()
    streamTitle = title
    let requestID = beginStream()
    streamTask = Task { [weak self] in
      guard let self, self.activeStreamID == requestID else { return }
      defer { self.finishStream(requestID) }
      do {
        let lease = try await self.localLLM.acquireLease()
        defer {
          Task { @MainActor [weak self] in
            await self?.localLLM.releaseLease(lease)
          }
        }
        guard !Task.isCancelled, self.activeStreamID == requestID else { return }
        let transport = LoopbackLocalGatewayTransport(evidence: lease.evidence)
        let client = OpenAICompatibleGateway(
          transport: transport,
          credentials: LocalLoopbackCredentials()
        )
        let chunks = try await client.stream(
          profile: lease.profile,
          messages: messages,
          origin: origin,
          endpointEvidence: lease.evidence
        ) { [weak self] delta in
          await self?.appendSanitizedDelta(delta, requestID: requestID)
        }
        guard !Task.isCancelled, self.activeStreamID == requestID else { return }
        let finalText = LocalInferenceGuard.sanitizeOutput(chunks.joined())
        self.streamOutput = finalText
        if var pendingHistory,
          let reply = try? OpenAIChatMessage(role: "assistant", content: finalText)
        {
          pendingHistory.append(reply)
          self.conversation = pendingHistory
        }
      } catch {
        guard !Task.isCancelled, self.activeStreamID == requestID else { return }
        self.streamError = LocalLLMController.runtimeErrorMessage(error)
      }
    }
  }

  private func appendSanitizedDelta(_ delta: String, requestID: UUID) {
    guard !Task.isCancelled, activeStreamID == requestID else { return }
    streamOutput += LocalInferenceGuard.sanitizeOutput(delta)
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
    pendingHistory: GatewayConversation? = nil, origin: ActionOrigin = .userLiteral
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
        guard !Task.isCancelled, self.activeStreamID == requestID, self.gatewaySettings == settings
        else { return }
        let finalText: String
        if profile.streamMode == .enabled {
          let chunks = try await client.stream(
            profile: profile, messages: messages, origin: origin, endpointEvidence: evidence
          ) {
            [weak self] delta in
            await self?.appendDelta(delta, requestID: requestID)
          }
          finalText = chunks.joined()
        } else {
          finalText = try await client.complete(
            profile: profile, messages: messages, origin: origin, endpointEvidence: evidence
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
        if origin == .clipboardFiltered, (error as? GatewayChatError) == .blockedSensitiveOrigin {
          self.streamError = "出站检查未通过。请使用 Apple 本机模型处理剪贴板文本。"
        } else {
          self.streamError = Self.gatewayMessage(error)
        }
      }
    }
  }

  private func appendDelta(_ delta: String, requestID: UUID) {
    guard !Task.isCancelled, activeStreamID == requestID else { return }
    streamOutput += delta
  }

  func makeGateway(for profile: GatewayProfile) async throws -> (
    OpenAICompatibleGateway, GatewayEndpointEvidence
  ) {
    if let gatewayConnection {
      let (transport, evidence) = try await gatewayConnection.connect(profile)
      return (OpenAICompatibleGateway(transport: transport, credentials: credentials), evidence)
    }
    guard let url = URL(string: profile.baseURL), let host = url.host?.lowercased() else {
      throw GatewayURLPolicyError.invalidURL
    }
    var addresses = await Task.detached { Self.resolveHostAddresses(host) }.value
    if profile.trustClass == .publicCloud, profile.baseURL == "https://sub.fireai.cc.cd/v1",
      !addresses.isEmpty,
      addresses.allSatisfy({ $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") })
    {
      // A local virtual DNS response cannot serve as public peer evidence.
      // Resolve only the configured public service. The original host remains the TLS identity.
      addresses = try await FireAIPublicDNS.resolve()
    }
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
  let keychain = KeychainGatewayCredentialStore()
  var savedKey: GatewayCredentialKey? {
    didSet { if savedKey != oldValue { invalidateRead() } }
  }
  // An authorized read is valid only for this unlocked session and this endpoint.
  // Never merge it into the editable configuration or serialize a second copy.
  private var authorized: String?
  private var generation = UUID()
  private let reader: any GatewayCredentialStoring

  init(reader: (any GatewayCredentialStoring)? = nil) {
    self.reader = reader ?? keychain
  }

  let readPending = CurrentValueSubject<Bool, Never>(false)
  private var read: Task<Void, Never>?
  private var waiters: [UUID: CheckedContinuation<String, Error>] = [:]

  func invalidateRead() {
    generation = UUID()
    authorized = nil
    read?.cancel()
    complete(.failure(GatewayCredentialError.missing))
  }

  private func complete(_ result: Result<String, Error>) {
    read = nil
    let current = waiters
    waiters.removeAll()
    if readPending.value { readPending.send(false) }
    for waiter in current.values { waiter.resume(with: result) }
  }

  // SecItemCopyMatching may wait in a system dialog long after a chat deadline.
  // Share one OS read per unlocked session. Detach a cancelled turn immediately,
  // even when the OS has not dismissed its prompt. No turn is replayed.
  private func startRead(_ key: GatewayCredentialKey, epoch: UUID) {
    guard read == nil else { return }
    read = Task { [weak self, reader] in
      let result: Result<String, Error>
      do {
        try Task.checkCancellation()
        result = .success(try await reader.credential(for: key))
      } catch {
        result = .failure(error)
      }
      guard let self, generation == epoch, savedKey == key, !Task.isCancelled else { return }
      if case .success(let value) = result { authorized = value }
      complete(result)
    }
    readPending.send(true)
  }

  func credential(for key: GatewayCredentialKey) async throws -> String {
    try Task.checkCancellation()
    if let value = values[key] { return value }
    guard savedKey == key else { throw GatewayCredentialError.missing }
    if let authorized { return authorized }
    let epoch = generation
    let id = UUID()
    let value = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<String, Error>) in
        waiters[id] = waiter
        startRead(key, epoch: epoch)
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        self?.waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
      }
    }
    try Task.checkCancellation()
    guard generation == epoch, savedKey == key else { throw GatewayCredentialError.missing }
    return value
  }
}

/// No cookies, proxy credentials, gateway keys, question text or dynamic hostnames.
private final class FireAIPublicDNS: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  static func resolve() async throws -> [String] {
    struct Response: Decodable {
      struct Record: Decodable {
        let name: String
        let type: Int
        let data: String
      }
      let status: Int
      let answer: [Record]
      enum CodingKeys: String, CodingKey {
        case status = "Status"
        case answer = "Answer"
      }
    }
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 4
    let session = URLSession(configuration: config, delegate: FireAIPublicDNS(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let url = URL(string: "https://cloudflare-dns.com/dns-query?name=sub.fireai.cc.cd&type=A")!
    var request = URLRequest(url: url)
    request.setValue("application/dns-json", forHTTPHeaderField: "Accept")
    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 16_384 else {
      throw GatewayURLPolicyError.endpointNotBound
    }
    let result = try JSONDecoder().decode(Response.self, from: data)
    guard result.status == 0 else { throw GatewayURLPolicyError.endpointNotBound }
    return result.answer.filter {
      $0.type == 1 && ["sub.fireai.cc.cd", "sub.fireai.cc.cd."].contains($0.name.lowercased())
    }.map(\.data)
  }
}
