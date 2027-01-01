import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import Foundation

enum ClipboardCaptureStatus: Equatable {
  case disabled, monitoring, paused, sessionUnavailable, permissionDenied, readUnavailable
  case storageUnavailable, settingsUnavailable

  var message: String {
    switch self {
    case .disabled: return "采集已关闭。"
    case .monitoring: return "正在记录之后复制的文本与图片。"
    case .paused: return "采集已暂停。"
    case .sessionUnavailable: return "当前会话不可用，采集已暂停。"
    case .permissionDenied: return "系统未允许读取剪贴板。"
    case .readUnavailable: return "暂时无法确认剪贴板读取状态。可在系统设置中检查权限，然后重试。"
    case .storageUnavailable: return "本地历史无法写入，采集已暂停。"
    case .settingsUnavailable: return "无法读取剪贴板设置。"
    }
  }
}

struct ClipboardOperationStatus: Equatable {
  let message: String
  let isError: Bool

  init(_ message: String, isError: Bool = false) {
    self.message = message
    self.isError = isError
  }
}

enum ClipboardUndoBannerState: Equatable {
  case deletedEntry(title: String)
  case queueChanged(title: String)

  var message: String {
    switch self {
    case .deletedEntry(let title), .queueChanged(let title):
      return title
    }
  }
}

enum ClipboardPasteQueueItem: Identifiable, Equatable, Sendable {
  case entry(id: UUID, contentHashHex: String)
  case textSlice(id: UUID, text: String, sourceLabel: String)

  var id: UUID {
    switch self {
    case .entry(let id, _), .textSlice(let id, _, _):
      return id
    }
  }

  var isTextSlice: Bool {
    if case .textSlice = self { return true }
    return false
  }
}

@MainActor final class ClipboardController: ObservableObject {
  private final class ClipboardMCPPolicyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var policy: ClipboardMCPAccessPolicy

    init(_ policy: ClipboardMCPAccessPolicy) {
      self.policy = policy
    }

    func update(_ policy: ClipboardMCPAccessPolicy) {
      lock.lock()
      self.policy = policy
      lock.unlock()
    }

    func current() -> ClipboardMCPAccessPolicy {
      lock.lock()
      defer { lock.unlock() }
      return policy
    }
  }

  private static let maximumPasteQueueItems = 50
  private enum UndoSnapshot {
    case deletedEntry(
      entry: ClipboardEntry,
      image: ClipboardImage?,
      wasPinned: Bool,
      wasQueued: Bool,
      queueIndex: Int?,
      queueHash: String?
    )
    case queueChanged(items: [ClipboardPasteQueueItem])
  }

  @Published private(set) var pasteQueueItems: [ClipboardPasteQueueItem] = []
  @Published private(set) var pasteQueue: [UUID] = []
  @Published private(set) var pendingPasteID: UUID?
  @Published private(set) var undoBanner: ClipboardUndoBannerState?
  private var queuedHashes: [UUID: String] = [:]
  private var undoSnapshot: UndoSnapshot?
  private var undoTask: Task<Void, Never>?
  private var undoGeneration: UInt64 = 0
  private let pasteDelivery: ClipboardPasteDelivery
  @Published private(set) var settings: ClipboardSettings
  private(set) var usage = ClipboardUsage([])
  @Published private(set) var diskUsage: ClipboardDiskUsage?
  @Published private(set) var entries: [ClipboardEntry] = []
  @Published private(set) var captureStatus: ClipboardCaptureStatus = .disabled
  @Published private(set) var hotKeyStatus: ClipboardHotKeyStatus = .disabled
  @Published private(set) var operationStatus: ClipboardOperationStatus?
  @Published private(set) var isHistoryBusy = false
  @Published private(set) var preferencesNeedReset: Bool
  @Published private(set) var storageFault = false
  @Published private(set) var storagePreferencesPending = false
  @Published private(set) var recognizingIDs: Set<UUID> = []
  @Published private(set) var ocrMessage: String?
  @Published private(set) var isIndexing = false
  @Published private(set) var mcpServerRunning = false
  @Published private(set) var mcpSocketPath: String?
  @Published private(set) var mcpServerError: String?
  @Published private(set) var backupProgress: ClipboardBackupProgress?
  @Published private(set) var automationCatalog = ClipboardAutomationCatalog()
  @Published private(set) var automationNeedsReset = false
  private let recognizer = ClipboardTextRecognizer()
  private var indexingTask: Task<Void, Never>?
  private var automaticTask: Task<Void, Never>?
  private var automaticQueue: [UUID] = []
  private var indexingGeneration: UInt64 = 0
  private var activeRecognition: Task<Bool, Never>?
  private var recognitionGeneration: UInt64 = 0
  var onOpenPanel: @MainActor () -> Void = {}
  /// Reports a blocked clipboard secret by *rule identifier only* (for example `github-token`).
  /// The captured text and the matched bytes never leave the controller.
  var onSecretBlockedRuleID: (@MainActor (String) -> Void)?

  private let repository: ClipboardHistoryRepository
  private let preferences: ClipboardPreferences
  private let automationPreferences: ClipboardAutomationPreferences
  private let mcpDirectoryURL: URL
  private let mcpPolicyBox: ClipboardMCPPolicyBox
  private var mcpServer: ClipboardMCPServer?
  private var backupProgressGeneration: UInt64 = 0
  private let pasteboard: any ClipboardPasteboard
  private let hotKey: any ClipboardHotKeyRegistering
  private let frontmost: @MainActor () -> String?
  private let automaticMonitoring: Bool
  private let workspaceCenter: NotificationCenter
  private let distributedCenter: NotificationCenter
  private let autoClearSleep: @Sendable (TimeInterval) async throws -> Void
  private let retentionClock: @Sendable () -> Date
  private let maintenanceInterval: Duration
  private let clock = ContinuousClock()
  private var pollTask: Task<Void, Never>?
  private var maintenanceTask: Task<Void, Never>?
  private var pauseTask: Task<Void, Never>?
  private var pauseDeadline: ContinuousClock.Instant?
  private var startupTask: Task<Void, Never>?
  private var autoClearTask: Task<Void, Never>?
  private var autoClearTargetChangeCount: Int?
  private var autoClearLastSelfClearCount: Int?
  private var autoClearGeneration: UInt64 = 0
  private var workspaceSubscriptions: [any NSObjectProtocol] = []
  private var distributedSubscriptions: [any NSObjectProtocol] = []
  private var running = false
  private var generation: UInt64 = 0
  private var historyRevision: UInt64 = 0
  private var workspaceGeneration: UInt64 = 0
  private var isSampling = false
  private var isSleeping = false
  private var areScreensSleeping = false
  private var isSessionActive = true
  private var baseline: Int?
  private var previousApp: String?
  private var observedApps: Set<String> = []
  private var changedApp = false
  private var sourceOverflow = false
  private var captureFault: ClipboardCaptureStatus?
  private var mayAttemptPrompt = false
  private var recentRestore: (count: Int, marker: Data)?
  private(set) var activeShortcut: ClipboardHotKey?

  init(
    directory: URL, defaults: UserDefaults = .standard,
    pasteboard: any ClipboardPasteboard = SystemClipboardPasteboard(),
    hotKey: any ClipboardHotKeyRegistering = SystemClipboardHotKey(),
    frontmost: @escaping @MainActor () -> String? = {
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    },
    automaticMonitoring: Bool = true,
    pasteDelivery: ClipboardPasteDelivery = .system,
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
    autoClearSleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
      try await Task.sleep(for: .seconds(seconds))
    },
    retentionClock: @escaping @Sendable () -> Date = Date.init,
    maintenanceInterval: Duration = .seconds(5 * 60),
    mcpDirectoryURL: URL = ClipboardMCPServer.defaultDirectoryURL(),
    automationPreferences: ClipboardAutomationPreferences? = nil
  ) {
    repository = ClipboardHistoryRepository(directory: directory, now: retentionClock)
    preferences = ClipboardPreferences(defaults: defaults)
    self.automationPreferences =
      automationPreferences ?? ClipboardAutomationPreferences(defaults: defaults)
    self.mcpDirectoryURL = mcpDirectoryURL
    self.pasteboard = pasteboard
    self.pasteDelivery = pasteDelivery
    self.hotKey = hotKey
    self.frontmost = frontmost
    self.automaticMonitoring = automaticMonitoring
    self.workspaceCenter = workspaceCenter
    self.distributedCenter = distributedCenter
    self.autoClearSleep = autoClearSleep
    self.retentionClock = retentionClock
    self.maintenanceInterval = maintenanceInterval
    let restored = preferences.load()
    settings = restored.settings
    preferencesNeedReset = restored.needsReset
    mcpPolicyBox = ClipboardMCPPolicyBox(Self.makeMCPAccessPolicy(for: restored.settings))
    let restoredAutomation = self.automationPreferences.load()
    automationCatalog = restoredAutomation.catalog
    automationNeedsReset = restoredAutomation.needsReset
    if restored.needsReset { captureStatus = .settingsUnavailable }
  }

  func start() {
    guard !running else { return }
    running = true
    if automaticMonitoring { installWorkspaceObservers() }
    reconcileLockScreenAutoClearObserver()
    updateHotKey(settings.shortcut)
    guard settings.storageMode != .session || settings.retention != .week else {
      reconcileCapture()
      reconcileMCPServer()
      return
    }

    isHistoryBusy = true
    let lifetime = workspaceGeneration
    startupTask = Task { [weak self] in
      guard let self, self.running, self.workspaceGeneration == lifetime else { return }
      defer {
        if self.workspaceGeneration == lifetime {
          self.startupTask = nil
          self.isHistoryBusy = false
          self.reconcileCapture()
          self.reconcileMCPServer()
        }
      }
      do {
        try await self.repository.setDiskLimitMiB(self.settings.diskLimitMiB)
        try await self.repository.setRetention(self.settings.retention)
        try Task.checkCancellation()
        try await self.repository.setMode(self.settings.storageMode)
        try Task.checkCancellation()
        try await self.refreshEntries()
      } catch  where !Task.isCancelled {
        self.handleHistoryError(error)
      } catch {}
    }
  }

  func shutdown() {
    guard running else { return }
    running = false
    reconcileMCPServer()
    if mcpServerError != nil { mcpServerError = nil }
    backupProgressGeneration &+= 1
    if backupProgress != nil { backupProgress = nil }
    clearPasteQueue(recordUndo: false)
    dismissUndoBanner()
    stopRecognition()
    invalidateSampler()
    workspaceGeneration &+= 1
    cancelAutoClearTimer()
    autoClearLastSelfClearCount = nil
    for subscription in workspaceSubscriptions { workspaceCenter.removeObserver(subscription) }
    workspaceSubscriptions.removeAll()
    for subscription in distributedSubscriptions { distributedCenter.removeObserver(subscription) }
    distributedSubscriptions.removeAll()
    hotKey.stop()
    activeShortcut = nil
    pauseTask?.cancel()
    pauseTask = nil
    pauseDeadline = nil
    maintenanceTask?.cancel()
    maintenanceTask = nil
    startupTask?.cancel()
    startupTask = nil
    historyRevision &+= 1
    if isHistoryBusy { isHistoryBusy = false }
    recentRestore = nil
    mayAttemptPrompt = false
    captureFault = nil
    if captureStatus != .disabled { captureStatus = .disabled }
    if hotKeyStatus != .disabled { hotKeyStatus = .disabled }
    onOpenPanel = {}
    onSecretBlockedRuleID = nil
  }

  var captureStatusMessage: String {
    if captureStatus == .monitoring {
      return settings.captureImages ? "正在记录之后复制的文本与图片。" : "正在记录之后复制的文本。"
    }
    return captureStatus.message
  }

  func setCaptureEnabled(_ enabled: Bool) {
    guard enabled != settings.captureEnabled else { return }
    var next = settings
    next.captureEnabled = enabled
    guard updateSettings(next) else { return }
    if !enabled { stopAutomaticRecognition() }
    invalidateSampler()
    clearPause()
    captureFault = nil
    mayAttemptPrompt = enabled
    reconcileCapture()
  }

  func setCaptureImagesEnabled(_ enabled: Bool) {
    guard enabled != settings.captureImages else { return }
    var next = settings
    next.captureImages = enabled
    guard updateSettings(next) else { return }
    if !enabled { stopAutomaticRecognition() }
    invalidateSampler()
    reconcileCapture()
  }

  func pauseFor15Minutes() {
    guard running, settings.captureEnabled else { return }
    invalidateSampler()
    pauseTask?.cancel()
    let deadline = clock.now.advanced(by: .seconds(15 * 60))
    pauseDeadline = deadline
    pauseTask = Task { [weak self] in
      do { try await ContinuousClock().sleep(until: deadline) } catch { return }
      guard let self, self.running, self.pauseDeadline == deadline else { return }
      self.clearPause()
      self.reconcileCapture()
    }
    reconcileCapture()
  }

  func retryCapture() {
    guard running, settings.captureEnabled else { return }
    clearPause()
    captureFault = nil
    mayAttemptPrompt = true
    invalidateSampler()
    reconcileCapture()
  }

  func openPermissionSettings() {
    if #available(macOS 15.4, *),
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard"),
      NSWorkspace.shared.open(url)
    {
      return
    }
    if let settingsApp = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: "com.apple.systempreferences")
    {
      _ = NSWorkspace.shared.open(settingsApp)
    }
  }

  func resetPreferences() {
    guard preferencesNeedReset else { return }
    guard let restored = preferences.reset() else {
      setOperation(ClipboardOperationStatus("无法保存剪贴板设置。", isError: true))
      return
    }
    settings = restored
    preferencesNeedReset = false
    mcpPolicyBox.update(Self.makeMCPAccessPolicy(for: restored))
    cancelAutoClearTimer()
    autoClearLastSelfClearCount = nil
    reconcileLockScreenAutoClearObserver()
    setOperation(ClipboardOperationStatus("已重置剪贴板设置，采集保持关闭。"))
    if running { updateHotKey(settings.shortcut) }
    reconcileCapture()
    reconcileMCPServer()
  }

  func updateExclusions(_ bundleIDs: Set<String>) {
    var next = settings
    next.userExcludedBundleIDs = ClipboardSettings.normalizedExclusions(bundleIDs)
    guard next != settings, updateSettings(next) else { return }
    invalidateSampler()
    reconcileCapture()
    reconcileMCPServer()
  }

  var currentMCPSocketPath: String {
    mcpSocketPath
      ?? mcpDirectoryURL.appendingPathComponent(ClipboardMCPServer.defaultSocketName).path
  }

  func updateMCPEnabled(_ enabled: Bool) {
    guard !preferencesNeedReset, enabled != settings.mcpEnabled else { return }
    var next = settings
    next.mcpEnabled = enabled
    guard updateSettings(next) else { return }
    if !enabled && mcpServerError != nil { mcpServerError = nil }
    reconcileMCPServer()
  }

  func updateMCPSourceAppBlocklist(_ ids: Set<String>) {
    guard !preferencesNeedReset else { return }
    var next = settings
    next.mcpSourceAppBlocklist = ClipboardSettings.normalizedExclusions(ids)
    guard next != settings, updateSettings(next) else { return }
    mcpPolicyBox.update(Self.makeMCPAccessPolicy(for: settings))
    reconcileMCPServer()
  }

  func updateAutomationEnabled(_ enabled: Bool) {
    guard !automationNeedsReset else {
      setOperation(ClipboardOperationStatus("自动整理规则配置损坏，请先重置。", isError: true))
      return
    }
    guard enabled != automationCatalog.autoRulesEnabled else { return }
    var next = automationCatalog
    next.autoRulesEnabled = enabled
    guard saveAutomationCatalog(next) else { return }
    setOperation(ClipboardOperationStatus(enabled ? "已开启自动整理规则。" : "已关闭自动整理规则。"))
  }

  @discardableResult
  func upsertAutomationRule(_ rule: ClipboardCaptureRule) -> Bool {
    guard !automationNeedsReset else {
      setOperation(ClipboardOperationStatus("自动整理规则配置损坏，请先重置。", isError: true))
      return false
    }
    var next = automationCatalog
    if let index = next.rules.firstIndex(where: { $0.id == rule.id }) {
      next.rules[index] = rule
    } else {
      guard next.rules.count < ClipboardAutomationCatalog.maxRules else {
        setOperation(
          ClipboardOperationStatus(
            "自动整理规则最多支持 \(ClipboardAutomationCatalog.maxRules) 条。", isError: true))
        return false
      }
      next.rules.append(rule)
    }
    next.rules.sort { lhs, rhs in
      if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
      return lhs.id.uuidString < rhs.id.uuidString
    }
    guard saveAutomationCatalog(next) else { return false }
    setOperation(ClipboardOperationStatus("已保存自动整理规则。"))
    return true
  }

  func deleteAutomationRule(id: UUID) {
    guard !automationNeedsReset else {
      setOperation(ClipboardOperationStatus("自动整理规则配置损坏，请先重置。", isError: true))
      return
    }
    guard let index = automationCatalog.rules.firstIndex(where: { $0.id == id }) else { return }
    var next = automationCatalog
    next.rules.remove(at: index)
    guard saveAutomationCatalog(next) else { return }
    setOperation(ClipboardOperationStatus("已删除自动整理规则。"))
  }

  func resetAutomationPreferences() {
    guard let restored = automationPreferences.reset() else {
      setOperation(ClipboardOperationStatus("无法重置自动整理规则。", isError: true))
      return
    }
    automationCatalog = restored
    automationNeedsReset = false
    setOperation(ClipboardOperationStatus("已重置自动整理规则，自动规则保持关闭。"))
  }

  private func saveAutomationCatalog(_ next: ClipboardAutomationCatalog) -> Bool {
    guard ClipboardCaptureRuleEngine.validate(next) else {
      setOperation(ClipboardOperationStatus("自动整理规则无效或超出限制，未保存。", isError: true))
      return false
    }
    guard automationPreferences.save(next) else {
      setOperation(ClipboardOperationStatus("无法保存自动整理规则。", isError: true))
      return false
    }
    automationCatalog = next
    return true
  }

  private func reconcileMCPServer() {
    mcpPolicyBox.update(Self.makeMCPAccessPolicy(for: settings))
    guard running, settings.mcpEnabled, !storageFault, !preferencesNeedReset else {
      if let server = mcpServer {
        server.stop()
        mcpServer = nil
      }
      if mcpServerRunning { mcpServerRunning = false }
      if mcpSocketPath != nil { mcpSocketPath = nil }
      if !settings.mcpEnabled && mcpServerError != nil {
        mcpServerError = nil
      }
      return
    }

    guard mcpServer == nil else { return }
    do {
      let policyBox = mcpPolicyBox
      let engine = ClipboardMCPEngine(
        repository: repository,
        accessPolicyProvider: { policyBox.current() }
      )
      let server = try ClipboardMCPServer(directoryURL: mcpDirectoryURL, engine: engine)
      try server.start()
      mcpServer = server
      if !mcpServerRunning { mcpServerRunning = true }
      if mcpSocketPath != server.socketPath { mcpSocketPath = server.socketPath }
      if mcpServerError != nil { mcpServerError = nil }
    } catch {
      mcpServer = nil
      if mcpServerRunning { mcpServerRunning = false }
      if mcpSocketPath != nil { mcpSocketPath = nil }
      mcpServerError = Self.mcpErrorMessage(for: error)
    }
  }

  private static func makeMCPAccessPolicy(
    for settings: ClipboardSettings
  ) -> ClipboardMCPAccessPolicy {
    ClipboardMCPAccessPolicy(
      userExcludedBundleIDs: settings.userExcludedBundleIDs,
      mcpSourceAppBlocklist: settings.mcpSourceAppBlocklist
    )
  }

  private static func mcpErrorMessage(for error: any Error) -> String {
    switch error as? ClipboardMCPServerError {
    case .invalidSocketPath:
      return "MCP 接口路径无效，未能启动。"
    case .unsafeStorage:
      return "MCP 接口目录权限不安全，未能启动。"
    case .unauthorizedPeer:
      return "MCP 接口拒绝了未授权连接。"
    case .alreadyRunning:
      return "MCP 接口已在运行。"
    case .transportFailed, nil:
      return "无法启动本地 MCP 接口，请稍后重试。"
    }
  }

  func setHotKey(_ shortcut: ClipboardHotKey?) {
    guard !preferencesNeedReset else { return }
    updateHotKey(shortcut)
    guard hotKeyStatus == .registered || hotKeyStatus == .disabled else { return }
    var next = settings
    next.shortcut = shortcut
    _ = updateSettings(next)
  }

  func setAutoClearDelay(_ delay: ClipboardAutoClearDelay) {
    guard !preferencesNeedReset else { return }
    var next = settings
    next.autoClearDelay = delay
    guard updateSettings(next) else { return }
    if delay == .off {
      cancelAutoClearTimer()
    } else if running {
      armAutoClearTimer(targetChangeCount: pasteboard.changeCount)
    }
  }

  func setAutoClearOnSleepOrLock(_ enabled: Bool) {
    guard !preferencesNeedReset else { return }
    var next = settings
    next.autoClearOnSleepOrLock = enabled
    guard updateSettings(next) else { return }
    reconcileLockScreenAutoClearObserver()
  }

  func updatePanelPositionMode(_ mode: ClipboardPanelPositionMode) {
    guard !preferencesNeedReset, mode != settings.panelPositionMode else { return }
    var next = settings
    next.panelPositionMode = mode
    _ = updateSettings(next)
  }

  func updatePanelSize(width: Double?, height: Double?) {
    guard !preferencesNeedReset else { return }
    var next = settings
    next.panelWidth = width
    next.panelHeight = height
    guard next.hasValidPanelDimensions else {
      setOperation(ClipboardOperationStatus("面板尺寸超出有效范围。", isError: true))
      return
    }
    guard next.panelWidth != settings.panelWidth || next.panelHeight != settings.panelHeight else {
      return
    }
    _ = updateSettings(next)
  }

  func resetPanelSize() {
    updatePanelSize(width: nil, height: nil)
    if !preferencesNeedReset, settings.panelWidth == nil, settings.panelHeight == nil {
      setOperation(ClipboardOperationStatus("已重置面板尺寸。"))
    }
  }

  private func armAutoClearTimer(targetChangeCount: Int) {
    guard running, let delaySeconds = settings.autoClearDelay.seconds else {
      cancelAutoClearTimer()
      return
    }
    guard targetChangeCount != autoClearLastSelfClearCount else { return }
    autoClearTask?.cancel()
    autoClearGeneration &+= 1
    let gen = autoClearGeneration
    autoClearTargetChangeCount = targetChangeCount
    let sleep = autoClearSleep
    autoClearTask = Task { [weak self] in
      do {
        try await sleep(delaySeconds)
      } catch {
        return
      }
      guard let self, self.running, self.autoClearGeneration == gen,
        self.settings.autoClearDelay != .off,
        let expected = self.autoClearTargetChangeCount
      else { return }
      self.autoClearTask = nil
      self.autoClearTargetChangeCount = nil
      // Best-effort compare-and-clear: macOS NSPasteboard lacks atomic cross-process
      // compare-and-clear, so a narrow TOCTOU window remains. Never deletes saved history.
      guard self.pasteboard.changeCount == expected else { return }
      self.performSystemPasteboardAutoClear()
    }
  }

  private func cancelAutoClearTimer() {
    autoClearGeneration &+= 1
    autoClearTask?.cancel()
    autoClearTask = nil
    autoClearTargetChangeCount = nil
  }

  private func performSystemPasteboardAutoClear() {
    let clearedCount = pasteboard.clearContents()
    autoClearLastSelfClearCount = clearedCount
    if baseline != nil { baseline = clearedCount }
    cancelAutoClearTimer()
  }

  private func reconcileLockScreenAutoClearObserver() {
    for subscription in distributedSubscriptions { distributedCenter.removeObserver(subscription) }
    distributedSubscriptions.removeAll()
    guard running else { return }
    let observationGeneration = workspaceGeneration
    let token = distributedCenter.addObserver(
      forName: Notification.Name("com.apple.screenIsLocked"),
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.running, self.workspaceGeneration == observationGeneration else {
          return
        }
        self.clearPasteQueue(recordUndo: false)
        self.dismissUndoBanner()
        if self.settings.autoClearOnSleepOrLock {
          self.performSystemPasteboardAutoClear()
        }
      }
    }
    distributedSubscriptions.append(token)
  }

  private func updateHotKey(_ shortcut: ClipboardHotKey?) {
    let result = hotKey.replace(with: shortcut) { [weak self] in
      guard let self, self.running, self.sessionAvailable else { return }
      self.onOpenPanel()
    }
    if result == .disabled || result == .registered { activeShortcut = shortcut }
    if hotKeyStatus != result { hotKeyStatus = result }
  }

  func filteredEntries(
    query: String, pinnedOnly: Bool, kind: ClipboardEntryKind? = nil,
    category: ClipboardContentCategory? = nil, sourceKey: String? = nil, since: Date? = nil
  ) -> [ClipboardEntry] {
    if query.isEmpty && !pinnedOnly && kind == nil && category == nil && sourceKey == nil
      && since == nil
    {
      return entries
    }
    return entries.filter { entry in
      (!pinnedOnly || entry.isPinned)
        && (kind == nil || entry.kind == kind)
        && (category == nil || entry.category == category)
        && (sourceKey == nil || entry.sourceKey == sourceKey)
        && (since.map { entry.copiedAt >= $0 } ?? true)
        && (query.isEmpty
          || ClipboardCapturePolicy.matchesSearch(entry.searchableText, query: query))
    }
  }

  func page(
    offset: Int, limit: Int, query: String, pinnedOnly: Bool, kind: ClipboardEntryKind?,
    category: ClipboardContentCategory?, sourceKey: String?, since: Date?,
    favoritesOnly: Bool = false, group: String? = nil, tag: String? = nil
  ) async -> (entries: [ClipboardEntry], total: Int, revision: UInt64)? {
    guard running, !Task.isCancelled else { return nil }
    let generation = workspaceGeneration
    do {
      let page = try await repository.page(
        offset: offset, limit: limit, query: query, pinnedOnly: pinnedOnly, kind: kind,
        category: category, sourceKey: sourceKey, since: since,
        favoritesOnly: favoritesOnly, group: group, tag: tag)
      guard running, generation == workspaceGeneration, !Task.isCancelled else { return nil }
      return page
    } catch {
      if running, generation == workspaceGeneration, !(error is CancellationError) {
        handleHistoryError(error)
      }
      return nil
    }
  }

  func image(for entry: ClipboardEntry) async -> ClipboardImage? {
    guard running, entry.kind == .image, !Task.isCancelled else { return nil }
    if let image = entry.image { return image }
    let generation = workspaceGeneration
    do {
      let image = try await repository.image(id: entry.id)
      guard running, generation == workspaceGeneration, !Task.isCancelled,
        entries.contains(where: { $0.id == entry.id && $0.contentHashHex == entry.contentHashHex })
      else { return nil }
      return image
    } catch {
      if running, generation == workspaceGeneration, !(error is CancellationError) {
        handleHistoryError(error)
      }
      return nil
    }
  }

  @discardableResult func copy(id: UUID) -> Bool {
    guard let entry = entries.first(where: { $0.id == id }) else {
      setOperation(ClipboardOperationStatus("这条历史已不可用。", isError: true))
      return false
    }
    return copyResolved(entry, image: entry.image)
  }

  @discardableResult func copyResolved(_ entry: ClipboardEntry, image: ClipboardImage?) -> Bool {
    guard isAvailable(entry) else { return false }
    return writePayload(text: entry.kind == .text ? entry.text : nil, image: image)
  }

  private func isAvailable(_ entry: ClipboardEntry) -> Bool {
    guard running, sessionAvailable, !isHistoryBusy, entries.contains(entry),
      entry.isPinned || settings.retention == .forever
        || entry.copiedAt > retentionClock().addingTimeInterval(-settings.retention.interval)
    else {
      setOperation(ClipboardOperationStatus("这条历史已不可用。", isError: true))
      return false
    }
    return true
  }

  private func writePayload(text: String?, image: ClipboardImage?) -> Bool {
    let marker = Data(UUID().uuidString.utf8)
    let restoredCount: Int?
    if let text {
      restoredCount = pasteboard.restore(text: text, marker: marker)
    } else {
      guard let image else {
        setOperation(ClipboardOperationStatus("这条历史已不可用。", isError: true))
        return false
      }
      restoredCount = pasteboard.restore(image: image, marker: marker)
    }
    guard let count = restoredCount else {
      setOperation(ClipboardOperationStatus("无法写入系统剪贴板，请重试。", isError: true))
      return false
    }
    recentRestore = (count, marker)
    setOperation(ClipboardOperationStatus("已复制。"))
    return true
  }

  func setStorageMode(_ mode: ClipboardStorageMode, confirming savedIDs: Set<UUID>? = nil) async {
    guard !preferencesNeedReset, mode != settings.storageMode || storageFault else { return }
    guard !storageFault || mode == .disk else { return }
    // Revoke disk capture in preferences before clearing the database.
    var sessionSettings = settings
    sessionSettings.storageMode = .session
    if sessionSettings.retention == .forever { sessionSettings.retention = .week }
    await mutateHistory(saveFirst: mode == .session ? sessionSettings : nil) {
      if mode == .disk { try await self.repository.setDiskLimitMiB(self.settings.diskLimitMiB) }
      try await self.repository.setMode(mode, confirming: savedIDs)
      self.dismissUndoBanner()
      let retention = await self.repository.retention
      self.applyStorageSettings(mode, retention: retention)
      if !self.storagePreferencesPending {
        self.setOperation(ClipboardOperationStatus(mode == .disk ? "已开启本机保留。" : "已清除磁盘历史。"))
      }
      if self.storageFault {
        self.storageFault = false
        self.reconcileMCPServer()
      }
    }
    // A failed open still selects disk so the user can retry or explicitly reset it.
    if mode == .disk, storageFault, settings.storageMode != .disk {
      applyStorageSettings(.disk, retention: settings.retention)
    }
  }

  var capacityWarning: String? {
    guard settings.storageMode == .disk, !storageFault, let diskUsage else { return nil }
    let limit = settings.diskLimitMiB * 1_048_576
    let used = max(0, diskUsage.fileBytes - diskUsage.reusableBytes)
    if used >= limit { return "已达到磁盘上限，请清理历史或提高上限。" }
    if used * 10 >= limit * 9 { return "磁盘用量已达上限的 90%，请留意剩余空间。" }
    if diskUsage.fileBytes > limit {
      return "文件已超过新上限，清理后的空闲页可在库内复用。"
    }
    return nil
  }

  func setDiskLimitMiB(_ value: Int) async {
    guard !preferencesNeedReset, !storageFault, value != settings.diskLimitMiB else { return }
    guard ClipboardHistoryRepository.diskLimitMiBRange.contains(value) else {
      setOperation(ClipboardOperationStatus("请输入 16 到 1024 之间的整数。", isError: true))
      return
    }
    var next = settings
    next.diskLimitMiB = value
    await mutateHistory(success: "已更新磁盘上限。", saveFirst: next) {
      try await self.repository.setDiskLimitMiB(value)
    }
  }

  func cleanupRows(
    sourceKey: String?, category: ClipboardContentCategory?, includingPinned: Bool
  ) -> [ClipboardEntry] {
    entries.filter { entry in
      entry.isPersisted && (includingPinned || !entry.isPinned)
        && (sourceKey == nil || entry.sourceKey == sourceKey)
        && (category == nil || entry.category == category)
    }
  }

  func cleanDisk(
    sourceKey: String?, category: ClipboardContentCategory?, includingPinned: Bool,
    confirming rows: [ClipboardEntry]
  ) async {
    guard !storageFault, settings.storageMode == .disk, !rows.isEmpty else { return }
    await mutateHistory(success: "已清理所选磁盘历史。") {
      try await self.repository.cleanDisk(
        sourceKey: sourceKey, category: category, includingPinned: includingPinned, confirming: rows
      )
    }
  }

  func sessionRemovals() async -> [ClipboardEntry]? {
    guard running, !isHistoryBusy, !storageFault else { return nil }
    do { return try await repository.sessionRemovals() } catch {
      handleHistoryError(error)
      return nil
    }
  }

  func previewRetention(_ retention: ClipboardRetention) async -> ClipboardRetentionPreview? {
    guard running, !isHistoryBusy, !storageFault else { return nil }
    do { return try await repository.previewRetention(retention) } catch {
      handleHistoryError(error)
      return nil
    }
  }

  func setRetention(
    _ retention: ClipboardRetention, confirming preview: ClipboardRetentionPreview? = nil
  ) async {
    guard !preferencesNeedReset, !storageFault, retention != settings.retention,
      retention != .forever || settings.storageMode == .disk
    else { return }
    // A shorter stale preference could expire rows on restart. A v3 store protects
    // against early trimming while leaving permanent retention. Timed reductions
    // must wait for the repository to validate the confirmed deletion set first.
    var next = settings
    next.retention = retention
    let saveFirst =
      settings.storageMode == .disk && retention != .forever
      && (settings.retention == .forever || retention.interval > settings.retention.interval)
    await mutateHistory(success: "已更新保留时间。", saveFirst: saveFirst ? next : nil) {
      try await self.repository.setRetention(retention, confirming: preview)
    }
  }

  func revealHistory() {
    guard !storageFault, let url = diskUsage?.fileURL else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  func reloadHistory() async {
    guard running, !isHistoryBusy else { return }
    do { try await refreshEntries() } catch { handleHistoryError(error) }
  }

  func setPinned(_ pinned: Bool, id: UUID) async {
    await mutateHistory(success: pinned ? "已固定。" : "已取消固定。") {
      try await self.repository.setPinned(pinned, id: id)
    }
  }

  func delete(id: UUID) async {
    guard running, !isHistoryBusy else { return }
    let initialEntry = entries.first { $0.id == id }
    var capturedImage = initialEntry?.image
    if let initialEntry, initialEntry.kind == .image, capturedImage == nil, !storageFault {
      capturedImage = try? await repository.image(id: id)
    }
    guard running, !isHistoryBusy else { return }
    let entryToDelete = entries.first { $0.id == id }
    if let initialEntry, let entryToDelete,
      initialEntry.contentHashHex != entryToDelete.contentHashHex
    {
      capturedImage = entryToDelete.image
    }
    let queueIndex = pasteQueueItems.firstIndex { $0.id == id }
    let queueHash = queuedHashes[id]
    let deleted = await mutateHistory(success: "已删除。") {
      try await self.repository.delete(id: id)
    }
    if deleted, let entryToDelete {
      let validImage =
        entryToDelete.kind == .image
        && (initialEntry?.contentHashHex == entryToDelete.contentHashHex
          || entryToDelete.image != nil)
        ? capturedImage
        : nil
      armUndoBanner(
        .deletedEntry(title: "已删除条目"),
        snapshot: .deletedEntry(
          entry: entryToDelete,
          image: validImage,
          wasPinned: entryToDelete.isPinned,
          wasQueued: queueIndex != nil,
          queueIndex: queueIndex,
          queueHash: queueHash
        )
      )
    }
  }

  func dismissUndoBanner() {
    undoGeneration &+= 1
    undoTask?.cancel()
    undoTask = nil
    undoSnapshot = nil
    if undoBanner != nil { undoBanner = nil }
  }

  private func armUndoBanner(_ banner: ClipboardUndoBannerState, snapshot: UndoSnapshot) {
    undoTask?.cancel()
    undoGeneration &+= 1
    let gen = undoGeneration
    undoSnapshot = snapshot
    undoBanner = banner
    undoTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(5)) } catch { return }
      guard let self, self.undoGeneration == gen else { return }
      self.dismissUndoBanner()
    }
  }

  @discardableResult
  func undoLastAction() async -> Bool {
    guard running, sessionAvailable, let snapshot = undoSnapshot else {
      dismissUndoBanner()
      return false
    }
    switch snapshot {
    case .deletedEntry(
      let entry, let image, let wasPinned, let wasQueued, let queueIndex, let queueHash
    ):
      guard !storageFault, !isHistoryBusy else {
        setOperation(ClipboardOperationStatus("当前无法撤销删除，请稍后重试。", isError: true))
        if storageFault { dismissUndoBanner() }
        return false
      }
      dismissUndoBanner()
      let previousIDs = Set(entries.map(\.id))
      var restoredID: UUID?
      var partialWarning: String?
      let restored = await mutateHistory(success: "已撤销删除。") {
        let targetID: UUID
        switch entry.kind {
        case .text:
          try await self.repository.record(text: entry.text, sourceBundleID: entry.sourceBundleID)
          let snap = try await self.repository.snapshot()
          guard
            let matched = snap.entries.first(where: {
              $0.kind == .text && $0.contentHashHex == entry.contentHashHex
            })
          else {
            throw ClipboardHistoryError.entryNotFound
          }
          targetID = matched.id
        case .image:
          guard let image else { throw ClipboardHistoryError.invalidImage }
          targetID = try await self.repository.record(
            image: image, sourceBundleID: entry.sourceBundleID)
        }
        restoredID = targetID
        let currentSnap = try await self.repository.snapshot()
        if let current = currentSnap.entries.first(where: { $0.id == targetID }) {
          if wasPinned && !current.isPinned {
            do {
              try await self.repository.setPinned(true, id: targetID)
            } catch {
              partialWarning = "已撤销删除，但未能恢复固定状态。"
            }
          }
          if entry.annotation != ClipboardAnnotation(), current.annotation != entry.annotation {
            do {
              let refreshed = try await self.repository.snapshot()
              if let latest = refreshed.entries.first(where: { $0.id == targetID }) {
                try await self.repository.updateAnnotation(entry.annotation, for: latest)
              }
            } catch {
              partialWarning = partialWarning ?? "已撤销删除，但未能恢复标记信息。"
            }
          }
        }
      }
      guard restored else { return false }
      let finalID =
        restoredID
        ?? entries.first(where: { $0.contentHashHex == entry.contentHashHex })?.id
        ?? entries.first(where: { !previousIDs.contains($0.id) })?.id
      if wasQueued, let finalID,
        let restoredEntry = entries.first(where: { $0.id == finalID }),
        !pasteQueueItems.contains(where: { $0.id == finalID }),
        pasteQueueItems.count < Self.maximumPasteQueueItems
      {
        let expectedHash = queueHash ?? restoredEntry.contentHashHex
        if restoredEntry.contentHashHex == expectedHash {
          let insertIndex = min(max(0, queueIndex ?? pasteQueueItems.count), pasteQueueItems.count)
          let previousHead = pasteQueueItems.first?.id
          pasteQueueItems.insert(
            .entry(id: finalID, contentHashHex: restoredEntry.contentHashHex), at: insertIndex)
          queuedHashes[finalID] = restoredEntry.contentHashHex
          syncPasteQueueIDs()
          handleQueueHeadChange(previousHead: previousHead)
        }
      }
      if let partialWarning {
        setOperation(ClipboardOperationStatus(partialWarning, isError: true))
      }
      return true

    case .queueChanged(let previousItems):
      dismissUndoBanner()
      let previousHead = pasteQueueItems.first?.id
      var restoredItems: [ClipboardPasteQueueItem] = []
      var restoredHashes: [UUID: String] = [:]
      var seenIDs: Set<UUID> = []
      let entryMap = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
      for item in previousItems {
        guard restoredItems.count < Self.maximumPasteQueueItems,
          seenIDs.insert(item.id).inserted
        else { continue }
        switch item {
        case .entry(let id, let hash):
          if let live = entryMap[id], live.contentHashHex == hash {
            restoredItems.append(item)
            restoredHashes[id] = hash
          }
        case .textSlice:
          restoredItems.append(item)
        }
      }
      pasteQueueItems = restoredItems
      queuedHashes = restoredHashes
      syncPasteQueueIDs()
      if previousHead != pasteQueueItems.first?.id {
        if pendingPasteID != nil { pendingPasteID = nil }
      } else if let pendingPasteID, !restoredItems.contains(where: { $0.id == pendingPasteID }) {
        self.pendingPasteID = nil
      }
      setOperation(ClipboardOperationStatus("已撤销队列更改。"))
      return true
    }
  }

  func clear(keepingPinned: Bool, confirming ids: Set<UUID>? = nil) async {
    await mutateHistory(success: keepingPinned ? "已清空普通历史。" : "已清空全部历史。") {
      try await self.repository.clear(keepingPinned: keepingPinned, confirming: ids)
      if !keepingPinned { self.dismissUndoBanner() }
    }
  }

  func saveToDisk(id: UUID) async {
    await mutateHistory(success: "已保存到本机。") {
      try await self.repository.saveToDisk(id: id)
    }
  }

  func resetDisk() async {
    guard !preferencesNeedReset, storageFault, settings.storageMode == .disk else { return }
    await mutateHistory(success: "已重置本机历史。") {
      try await self.repository.resetDisk()
      self.dismissUndoBanner()
      if self.storageFault {
        self.storageFault = false
        self.reconcileMCPServer()
      }
    }
  }

  @discardableResult private func mutateHistory(
    success: String? = nil, saveFirst: ClipboardSettings? = nil,
    work: () async throws -> Void
  ) async -> Bool {
    guard running, !isHistoryBusy else { return false }
    let original = settings
    if let saveFirst, !updateSettings(saveFirst) {
      if saveFirst.diskLimitMiB != original.diskLimitMiB { return false }
      let message =
        saveFirst.storageMode == .session
        ? "无法保存设置，仍在使用本机保留。请重试。" : "无法保存设置，仍在使用原保留时间。请重试。"
      setOperation(ClipboardOperationStatus(message, isError: true))
      return false
    }
    isHistoryBusy = true
    historyRevision &+= 1
    invalidateSampler()
    defer {
      isHistoryBusy = false
      reconcileCapture()
    }
    do {
      try await work()
    } catch {
      if saveFirst != nil {
        var restored = settings
        restored.storageMode = original.storageMode
        restored.retention = original.retention
        restored.diskLimitMiB = original.diskLimitMiB
        if !updateSettings(restored) {
          settings = restored
          storagePreferencesPending = true
        }
      }
      guard running, !(error is CancellationError) else { return false }
      handleHistoryError(error)
      return false
    }
    guard running else { return false }
    do {
      try await Task { try await self.refreshEntries() }.value
      if let success, !storagePreferencesPending { setOperation(ClipboardOperationStatus(success)) }
      return true
    } catch  where running && !(error is CancellationError) {
      handleHistoryError(error)
    } catch {}
    return false
  }

  private func refreshEntries(forSample sampleGeneration: UInt64? = nil) async throws {
    historyRevision &+= 1
    let revision = historyRevision
    let snapshot = try await repository.snapshot()
    let latest = snapshot.entries
    guard running, revision == historyRevision, !Task.isCancelled,
      sampleGeneration == nil || generation == sampleGeneration
    else { return }
    if snapshot.retention != settings.retention {
      applyStorageSettings(settings.storageMode, retention: snapshot.retention)
    }
    usage = snapshot.usage
    if diskUsage != snapshot.disk { diskUsage = snapshot.disk }
    if entries != latest {
      entries = latest
      reconcilePasteQueue()
    }
    reconcileRetentionMaintenance()
  }

  private func handleHistoryError(_ error: any Error) {
    let message: String
    switch error as? ClipboardHistoryError {
    case .stalePreview: message = "历史已发生变化，请重新检查清理范围。"
    case .capacityExceeded: message = "请检查历史容量上限和磁盘剩余空间。批量清理也需要临时日志空间。"
    case .entryNotFound: message = "这条历史已不可用。"
    case .diskModeRequired: message = "请先开启本机保留。"
    case .invalidText: message = "这条文本无法收录。"
    case .invalidImage: message = "这张图片超过大小限制或格式不支持，未收录。"
    case .unsafeStorage, .unsupportedSchema, .storageUnavailable, nil:
      message = "无法访问本机历史。请先重试本机存储。重置会删除已保存的历史。"
      if !storageFault {
        storageFault = true
        reconcileMCPServer()
      }
      reconcileRetentionMaintenance()
      invalidateSampler()
      reconcileCapture()
    }
    setOperation(ClipboardOperationStatus(message, isError: true))
  }

  // SQLite has already committed. Keep its effective policy visible even if defaults reject it.
  private func applyStorageSettings(_ mode: ClipboardStorageMode, retention: ClipboardRetention) {
    var effective = settings
    effective.storageMode = mode
    effective.retention = retention
    if !updateSettings(effective) {
      settings = effective
      storagePreferencesPending = true
    }
  }

  func retryStoragePreferences() {
    guard storagePreferencesPending, !isHistoryBusy else { return }
    if updateSettings(settings), !storageFault {
      setOperation(ClipboardOperationStatus("已保存剪贴板设置。"))
    }
  }

  private func updateSettings(_ next: ClipboardSettings) -> Bool {
    guard !preferencesNeedReset else { return false }
    if next == settings && !storagePreferencesPending { return true }
    guard preferences.save(next) else {
      setOperation(ClipboardOperationStatus("无法保存剪贴板设置。", isError: true))
      return false
    }
    if storagePreferencesPending { storagePreferencesPending = false }
    settings = next
    mcpPolicyBox.update(Self.makeMCPAccessPolicy(for: next))
    return true
  }

  private func setOperation(_ next: ClipboardOperationStatus) {
    if operationStatus != next { operationStatus = next }
  }

  private func clearPause() {
    pauseTask?.cancel()
    pauseTask = nil
    pauseDeadline = nil
  }

  private var sessionAvailable: Bool {
    isSessionActive && !isSleeping && !areScreensSleeping
  }

  private func reconcileCapture() {
    guard running else { return }
    let status: ClipboardCaptureStatus
    if preferencesNeedReset {
      status = .settingsUnavailable
    } else if !settings.captureEnabled {
      status = .disabled
    } else if storageFault {
      status = .storageUnavailable
    } else if pauseDeadline != nil {
      status = .paused
    } else if !sessionAvailable {
      status = .sessionUnavailable
    } else if let captureFault {
      status = captureFault
    } else if isHistoryBusy {
      return
    } else {
      let permission = pasteboard.permission
      if permission != .ask { mayAttemptPrompt = false }
      switch permission {
      case .denied: status = .permissionDenied
      case .ask where !mayAttemptPrompt: status = .readUnavailable
      case .legacy, .allowed, .ask: status = .monitoring
      }
    }

    if captureStatus != status { captureStatus = status }
    if status == .monitoring {
      beginSamplerIfNeeded()
    } else {
      invalidateSampler()
    }
  }

  private func beginSamplerIfNeeded() {
    guard baseline == nil else { return }
    baseline = pasteboard.changeCount
    resetSourceWindow(to: currentSource())
    guard automaticMonitoring else { return }
    let sampleGeneration = generation
    pollTask = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        guard let self, self.generation == sampleGeneration else { return }
        await self.pollNow()
      }
    }
  }

  private func reconcileRetentionMaintenance() {
    guard running, !storageFault, settings.retention != .forever,
      entries.contains(where: { !$0.isPinned })
    else {
      maintenanceTask?.cancel()
      maintenanceTask = nil
      return
    }
    if maintenanceTask == nil {
      maintenanceTask = Task { [weak self] in
        guard let interval = self?.maintenanceInterval else { return }
        while !Task.isCancelled {
          do { try await Task.sleep(for: interval) } catch { return }
          guard let self, !Task.isCancelled else { return }
          if self.sessionAvailable { await self.reloadHistory() }
        }
      }
    }
  }

  private func invalidateSampler() {
    generation &+= 1
    pollTask?.cancel()
    pollTask = nil
    baseline = nil
    resetSourceWindow(to: nil)
  }

  // This method is also driven directly by the isolated fixture.
  func pollNow() async {
    guard running, !isSampling, captureStatus == .monitoring, let baseline else { return }
    let sampleGeneration = generation
    let permission = pasteboard.permission
    if permission != .ask { mayAttemptPrompt = false }
    if permission == .denied || (permission == .ask && !mayAttemptPrompt) {
      stopAfterReadFailure()
      return
    }
    let count = pasteboard.changeCount
    // Fast idle path: when automatic workspace activation observers are active and the pasteboard
    // changeCount has not moved, avoid polling LaunchServices (`NSWorkspace.frontmostApplication`)
    // twice a second. `didActivateApplicationNotification` already maintains `previousApp`.
    if automaticMonitoring && count == baseline {
      guard generation == sampleGeneration, running else { return }
      resetSourceWindow(to: previousApp)
      return
    }
    let source = currentSource()
    recordSourceChange(to: source)
    guard generation == sampleGeneration, running else { return }
    guard count != baseline else {
      // Keep activations since the last observation, not applications from an earlier copy.
      resetSourceWindow(to: source)
      return
    }

    self.baseline = count
    if settings.autoClearDelay != .off, count != autoClearLastSelfClearCount {
      armAutoClearTimer(targetChangeCount: count)
    }
    let previousCandidates = observedApps
    let wasUnstable = changedApp || sourceOverflow
    let overflowed = sourceOverflow
    resetSourceWindow(to: source)
    if overflowed { return }

    let exclusions = settings.userExcludedBundleIDs.union(
      ClipboardCapturePolicy.defaultExcludedBundleIDs.map { $0.lowercased() })
    guard previousCandidates.isDisjoint(with: exclusions) else { return }

    guard let snapshot = pasteboard.snapshot() else {
      if isCurrentSample(sampleGeneration, count: count) { stopAfterReadFailure() }
      return
    }
    let metadata = snapshot.metadata
    let afterMetadata = currentSource()
    let metadataCandidates = previousCandidates.union(observedApps)
      .union([afterMetadata].compactMap { $0 })
    guard isCurrentSample(sampleGeneration, count: count), !sourceOverflow,
      let captureKind = ClipboardCapturePolicy.captureKind(
        itemTypes: metadata.itemTypes, pasteboardTypes: metadata.boardTypes,
        sourceCandidates: metadataCandidates, excludedBundleIDs: exclusions,
        captureImages: settings.captureImages)
    else { return }

    guard permissionStillPermitsRead(startingFrom: permission, allowingPendingRequest: true) else {
      stopAfterReadFailure()
      return
    }
    if isRecentRestore(count, snapshot: snapshot) { return }
    guard isCurrentSample(sampleGeneration, count: count),
      !sourceOverflow, observedApps.isDisjoint(with: exclusions),
      currentSource().map({ !exclusions.contains($0) }) ?? true
    else { return }
    guard permissionStillPermitsRead(startingFrom: permission, allowingPendingRequest: true) else {
      stopAfterReadFailure()
      return
    }

    if permission == .ask { mayAttemptPrompt = false }
    switch captureKind {
    case .text:
      guard let data = snapshot.readText() else {
        if isCurrentSample(sampleGeneration, count: count) { stopAfterReadFailure() }
        return
      }
      guard isCurrentSample(sampleGeneration, count: count) else { return }
      guard permissionStillPermitsRead(startingFrom: permission) else {
        stopAfterReadFailure()
        return
      }
      let afterBody = currentSource()
      guard !sourceOverflow, observedApps.isDisjoint(with: exclusions),
        afterBody.map({ !exclusions.contains($0) }) ?? true,
        data.count <= ClipboardCapturePolicy.maximumTextBytes
      else { return }
      let text = String(decoding: data, as: UTF8.self)
      guard text.utf8.elementsEqual(data) else { return }
      guard ClipboardCapturePolicy.permitsText(text) else {
        reportSecretBlock(text)
        return
      }
      guard permissionStillPermitsRead(startingFrom: permission) else {
        stopAfterReadFailure()
        return
      }
      guard isCurrentSample(sampleGeneration, count: count) else { return }
      let attributedSource =
        !wasUnstable && !changedApp && source == afterMetadata && source == afterBody
        ? source : nil
      let ruleOutcome: ClipboardCaptureRuleOutcome
      if automationCatalog.autoRulesEnabled && !automationNeedsReset {
        let category = ClipboardEntry(id: UUID(), kind: .text, text: text, copiedAt: Date()).category
        ruleOutcome = ClipboardCaptureRuleEngine.evaluate(
          catalog: automationCatalog,
          kind: .text,
          text: text,
          category: category,
          sourceBundleID: attributedSource
        )
        if ruleOutcome.skipCapture {
          return
        }
      } else {
        ruleOutcome = ClipboardCaptureRuleOutcome()
      }

      isSampling = true
      defer { isSampling = false }
      do {
        try await repository.record(text: text, sourceBundleID: attributedSource)
        guard running, generation == sampleGeneration, !Task.isCancelled else { return }
        try await refreshEntries(forSample: sampleGeneration)
        if ruleOutcome.group != nil || !ruleOutcome.tags.isEmpty || ruleOutcome.setFavorite,
          let recorded = entries.first(where: { $0.kind == .text && $0.text == text })
        {
          await applyCaptureRuleMetadata(
            ruleOutcome, to: recorded, sampleGeneration: sampleGeneration)
        }
      } catch {
        guard running, generation == sampleGeneration, !(error is CancellationError) else { return }
        handleHistoryError(error)
      }

    case .image:
      let payload = snapshot.readImagePayload()
      guard isCurrentSample(sampleGeneration, count: count) else { return }
      guard permissionStillPermitsRead(startingFrom: permission) else {
        stopAfterReadFailure()
        return
      }
      guard let payload else { return }
      // Decoding a large screenshot on the main thread would stall the UI for 30-130 ms.
      let normalization = await Self.normalizeImage(payload)
      guard isCurrentSample(sampleGeneration, count: count) else { return }
      guard permissionStillPermitsRead(startingFrom: permission) else {
        stopAfterReadFailure()
        return
      }
      let image: ClipboardImage
      switch normalization {
      case .normalized(let normalized): image = normalized
      case .rejectedOneTimePasswordQR:
        // Only the rule label leaves this branch; the image bytes stay inside the normalizer.
        onSecretBlockedRuleID?("otpauth-qr")
        return
      case .rejected: return
      }
      let afterBody = currentSource()
      guard !sourceOverflow, observedApps.isDisjoint(with: exclusions),
        afterBody.map({ !exclusions.contains($0) }) ?? true,
        ClipboardCapturePolicy.permitsImage(
          pngData: image.pngData, pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight)
      else { return }
      guard permissionStillPermitsRead(startingFrom: permission) else {
        stopAfterReadFailure()
        return
      }
      guard isCurrentSample(sampleGeneration, count: count) else { return }
      let attributedSource =
        !wasUnstable && !changedApp && source == afterMetadata && source == afterBody
        ? source : nil
      let ruleOutcome: ClipboardCaptureRuleOutcome
      if automationCatalog.autoRulesEnabled && !automationNeedsReset {
        ruleOutcome = ClipboardCaptureRuleEngine.evaluate(
          catalog: automationCatalog,
          kind: .image,
          text: "",
          category: .image,
          sourceBundleID: attributedSource
        )
        if ruleOutcome.skipCapture {
          return
        }
      } else {
        ruleOutcome = ClipboardCaptureRuleOutcome()
      }

      isSampling = true
      defer { isSampling = false }
      do {
        let capturedID = try await repository.record(image: image, sourceBundleID: attributedSource)
        guard running, generation == sampleGeneration, !Task.isCancelled else { return }
        try await refreshEntries(forSample: sampleGeneration)
        if ruleOutcome.group != nil || !ruleOutcome.tags.isEmpty || ruleOutcome.setFavorite,
          let recorded = entries.first(where: { $0.id == capturedID })
        {
          await applyCaptureRuleMetadata(
            ruleOutcome, to: recorded, sampleGeneration: sampleGeneration)
        }
        if automaticOCR, generation == sampleGeneration { enqueueRecognition(capturedID) }
      } catch {
        guard running, generation == sampleGeneration, !(error is CancellationError) else { return }
        handleHistoryError(error)
      }
    }
  }

  /// Applies rule-derived metadata onto an already recorded entry's annotation without
  /// mutating original text/image content, auto-pinning, or writing back to the pasteboard.
  private func applyCaptureRuleMetadata(
    _ outcome: ClipboardCaptureRuleOutcome,
    to entry: ClipboardEntry,
    sampleGeneration: UInt64
  ) async {
    var merged = entry.annotation
    if let rawGroup = outcome.group {
      let group = rawGroup.trimmingCharacters(in: .whitespacesAndNewlines)
      if merged.group.isEmpty, !group.isEmpty,
        group.count <= ClipboardCaptureRuleEngine.maxGroupLength
      {
        merged.group = group
      }
    }
    if !outcome.tags.isEmpty {
      var seen = Set(merged.tags)
      for rawTag in outcome.tags {
        guard merged.tags.count < 16 else { break }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, tag.count <= ClipboardCaptureRuleEngine.maxTagLength,
          seen.insert(tag).inserted
        else { continue }
        merged.tags.append(tag)
      }
    }
    if outcome.setFavorite {
      merged.isFavorite = true
    }
    guard merged != entry.annotation else { return }
    do {
      try await repository.updateAnnotation(merged, for: entry)
      guard running, generation == sampleGeneration, !Task.isCancelled else { return }
      try await refreshEntries(forSample: sampleGeneration)
    } catch ClipboardHistoryError.stalePreview {
      return
    } catch is CancellationError {
      return
    } catch ClipboardHistoryError.invalidText {
      setOperation(ClipboardOperationStatus("自动整理标注未应用，条目已正常记录。", isError: true))
    } catch {
      guard running, generation == sampleGeneration, !(error is CancellationError) else { return }
      handleHistoryError(error)
    }
  }

  /// Normalizes clipboard image bytes on a background executor so the main actor stays responsive.
  nonisolated private static func normalizeImage(
    _ payload: ClipboardImagePayload
  ) async -> ClipboardImageNormalizationResult {
    let task = Task.detached(priority: .userInitiated) {
      ClipboardImageNormalizer.normalizeResult(payload)
    }
    return await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  /// Reports a blocked secret by rule identifier only.
  /// The captured text stays inside this method: it is never logged, stored or forwarded.
  private func reportSecretBlock(_ text: String) {
    guard let match = ClipboardSecretScanner.shared.firstMatch(in: text) else { return }
    onSecretBlockedRuleID?(match.rule.rawValue)
  }

  private func permissionStillPermitsRead(
    startingFrom initial: ClipboardPermission, allowingPendingRequest: Bool = false
  ) -> Bool {
    let current = pasteboard.permission
    guard current != .denied else { return false }
    guard current != .ask else { return initial == .ask && allowingPendingRequest }
    return true
  }

  private func isCurrentSample(_ sampleGeneration: UInt64, count: Int) -> Bool {
    guard running, generation == sampleGeneration, !Task.isCancelled,
      pasteboard.changeCount == count
    else { return false }
    return running && generation == sampleGeneration
  }

  private func stopAfterReadFailure() {
    captureFault = pasteboard.permission == .denied ? .permissionDenied : .readUnavailable
    reconcileCapture()
  }

  private func isRecentRestore(_ count: Int, snapshot: ClipboardBoardSnapshot) -> Bool {
    guard let recentRestore else { return false }
    self.recentRestore = nil
    guard recentRestore.count == count,
      snapshot.metadata.itemTypes.first?.contains(
        SystemClipboardPasteboard.restoreMarkerType.rawValue)
        == true
    else { return false }
    return snapshot.readRestoreMarker() == recentRestore.marker && pasteboard.changeCount == count
  }

  private func currentSource() -> String? { frontmost()?.lowercased() }

  private func resetSourceWindow(to bundleID: String?) {
    previousApp = bundleID
    observedApps = bundleID.map { [$0] } ?? []
    changedApp = false
    sourceOverflow = false
  }

  private func recordSourceChange(to bundleID: String?) {
    guard bundleID != previousApp else { return }
    changedApp = true
    previousApp = bundleID
    guard let bundleID else { return }
    if observedApps.count >= 20, !observedApps.contains(bundleID) {
      sourceOverflow = true
    } else {
      observedApps.insert(bundleID)
    }
  }

  private enum WorkspaceEvent: Sendable {
    case activation
    case systemSleep(Bool)
    case screenSleep(Bool)
    case activeSession(Bool)
  }

  private func installWorkspaceObservers() {
    let subscriptions: [(Notification.Name, WorkspaceEvent)] = [
      (NSWorkspace.didActivateApplicationNotification, .activation),
      (NSWorkspace.willSleepNotification, .systemSleep(true)),
      (NSWorkspace.didWakeNotification, .systemSleep(false)),
      (NSWorkspace.screensDidSleepNotification, .screenSleep(true)),
      (NSWorkspace.screensDidWakeNotification, .screenSleep(false)),
      (NSWorkspace.sessionDidResignActiveNotification, .activeSession(false)),
      (NSWorkspace.sessionDidBecomeActiveNotification, .activeSession(true)),
    ]
    let observationGeneration = workspaceGeneration
    for (name, event) in subscriptions {
      let token = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] notification in
        let activatedApp =
          (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
          as? NSRunningApplication)?.bundleIdentifier?.lowercased()
        MainActor.assumeIsolated {
          guard let self, self.running, self.workspaceGeneration == observationGeneration else {
            return
          }
          self.handleWorkspaceEvent(event, activatedApp: activatedApp)
        }
      }
      workspaceSubscriptions.append(token)
    }
  }

  private func handleWorkspaceEvent(_ event: WorkspaceEvent, activatedApp: String?) {
    switch event {
    case .activation:
      if baseline != nil { recordSourceChange(to: activatedApp ?? currentSource()) }
      return
    case .systemSleep(let sleeping):
      isSleeping = sleeping
      if sleeping && settings.autoClearOnSleepOrLock { performSystemPasteboardAutoClear() }
    case .screenSleep(let sleeping):
      areScreensSleeping = sleeping
      if sleeping && settings.autoClearOnSleepOrLock { performSystemPasteboardAutoClear() }
    case .activeSession(let active):
      isSessionActive = active
      if !active && settings.autoClearOnSleepOrLock { performSystemPasteboardAutoClear() }
    }
    if !sessionAvailable {
      clearPasteQueue(recordUndo: false)
      dismissUndoBanner()
      stopRecognition()
    }
    invalidateSampler()
    reconcileCapture()
  }
}

// MARK: - Organization and on-device text recognition

extension ClipboardController {
  var automaticOCR: Bool { settings.automaticOCR }

  func setAutomaticOCR(_ enabled: Bool) {
    var next = settings
    next.automaticOCR = enabled
    if updateSettings(next), !enabled { stopAutomaticRecognition() }
  }

  @discardableResult
  func updateAnnotation(_ annotation: ClipboardAnnotation, for entry: ClipboardEntry) async -> Bool
  {
    guard running, sessionAvailable, !isHistoryBusy, !storageFault else { return false }
    do {
      try await repository.updateAnnotation(annotation, for: entry)
      // A late cancellation must still publish an already committed annotation.
      try await Task { try await self.refreshEntries() }.value
      return true
    } catch {
      if running, !(error is CancellationError) { handleHistoryError(error) }
      return false
    }
  }

  @discardableResult
  func renameGroup(_ group: String, to name: String, confirming: [ClipboardEntry]? = nil) async
    -> Bool
  {
    await mutateHistory {
      try await self.repository.renameGroup(group, to: name, confirming: confirming)
    }
  }

  @discardableResult
  func clearRecognizedText(for entry: ClipboardEntry) async -> Bool {
    guard entry.kind == .image, !recognizingIDs.contains(entry.id) else { return false }
    var annotation = entry.annotation
    annotation.ocrText = ""
    let cleared = await updateAnnotation(annotation, for: entry)
    if cleared { ocrMessage = "已清除识别文字。" }
    return cleared
  }

  @discardableResult
  func recognizeText(for entry: ClipboardEntry) async -> Bool {
    guard entry.kind == .image, !recognizingIDs.contains(entry.id) else { return false }
    let id = entry.id
    let hash = entry.contentHashHex
    return await recognizeImage(id: id, hash: hash)
  }

  private func recognizeImage(id: UUID, hash: String? = nil) async -> Bool {
    // Wait before loading the PNG. Even rapid manual selections share a single decode slot.
    let epoch = recognitionGeneration
    while let activeRecognition {
      _ = await activeRecognition.value
      guard !Task.isCancelled, running, epoch == recognitionGeneration else { return false }
    }
    guard running, sessionAvailable, !isHistoryBusy, !storageFault, !Task.isCancelled,
      let entry = entries.first(where: { $0.id == id }), entry.kind == .image,
      entry.annotation.ocrText.isEmpty, hash == nil || hash == entry.contentHashHex
    else { return false }
    recognizingIDs.insert(id)
    let task = Task { [weak self] in
      guard let self else { return false }
      defer {
        self.activeRecognition = nil
        self.recognizingIDs.remove(id)
      }
      return await self.recognizeSelectedImage(entry)
    }
    activeRecognition = task
    return await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  private func recognizeSelectedImage(_ entry: ClipboardEntry) async -> Bool {
    guard !Task.isCancelled else { return false }
    ocrMessage = "正在本机识别图片文字…"
    do {
      let original = try await repository.image(id: entry.id)
      let text = try await recognizer.recognize(original)
      guard !Task.isCancelled, running, sessionAvailable else {
        return false
      }
      var annotation = entry.annotation
      annotation.ocrText = text
      let saved = await updateAnnotation(annotation, for: entry)
      guard !Task.isCancelled, running, sessionAvailable else { return saved }
      ocrMessage = saved ? "识别完成，可按文字搜索图片。" : "未保存识别文字，请检查历史后重试。"
      return saved
    } catch {
      guard !Task.isCancelled, running else { return false }
      switch error {
      case ClipboardTextRecognizer.Failure.empty: ocrMessage = "图片中未识别到文字。"
      case ClipboardTextRecognizer.Failure.sensitive: ocrMessage = "识别结果可能含敏感信息，已跳过。"
      case ClipboardTextRecognizer.Failure.tooLong: ocrMessage = "识别文字超过 16 KiB，已跳过。"
      default: ocrMessage = "图片读取或识别失败，请重试。"
      }
      return false
    }
  }

  // Keep only identities in the queue. Resolve each image just before its own Vision request.
  private func enqueueRecognition(_ id: UUID) {
    guard !automaticQueue.contains(id) else { return }
    automaticQueue.append(id)
    guard automaticTask == nil else { return }
    automaticTask = Task { [weak self] in
      guard let self else { return }
      while !Task.isCancelled, !self.automaticQueue.isEmpty {
        let next = self.automaticQueue.removeFirst()
        _ = await self.recognizeImage(id: next)
      }
      if !Task.isCancelled { self.automaticTask = nil }
    }
  }

  func indexMissingImages() {
    guard running, sessionAvailable, !isIndexing, !storageFault, !isHistoryBusy else { return }
    let ids = entries.compactMap { entry in
      entry.kind == .image && entry.annotation.ocrText.isEmpty ? entry.id : nil
    }
    guard !ids.isEmpty else {
      ocrMessage = "没有待识别的图片。"
      return
    }
    isIndexing = true
    let epoch = indexingGeneration
    indexingTask = Task { [weak self] in
      guard let self else { return }
      var saved = 0
      for (index, id) in ids.enumerated() {
        guard !Task.isCancelled, epoch == self.indexingGeneration else { return }
        if await self.recognizeImage(id: id) { saved += 1 }
        guard !Task.isCancelled, epoch == self.indexingGeneration else { return }
        self.ocrMessage = "已处理 \(index + 1)/\(ids.count) 张图片，已保存 \(saved) 张。"
      }
      self.ocrMessage = "已识别 \(saved) 张，跳过 \(ids.count - saved) 张。"
      self.isIndexing = false
      self.indexingTask = nil
    }
  }

  func cancelIndexing() {
    indexingGeneration &+= 1
    indexingTask?.cancel()
    indexingTask = nil
    isIndexing = false
    ocrMessage = "已停止，已识别的文字仍可搜索。"
  }

  private func stopAutomaticRecognition() {
    automaticTask?.cancel()
    automaticTask = nil
    automaticQueue.removeAll()
  }

  private func stopRecognition() {
    recognitionGeneration &+= 1
    activeRecognition?.cancel()
    stopAutomaticRecognition()
    if isIndexing { cancelIndexing() }
    ocrMessage = nil
  }
}

// MARK: - Encrypted local backups

struct ClipboardBackupPreview {
  fileprivate let incoming: [ClipboardEntry]
  fileprivate let saved: [ClipboardEntry]
  fileprivate let policy: ClipboardRetention
  fileprivate let allowLegacyText: Bool
  let replacing: Bool
  let duplicateCount: Int
  let bytes: Int
  var count: Int { incoming.count }
  var existingCount: Int { saved.count }
}

private enum ClipboardBackupActionError: LocalizedError {
  case unavailable, changed, empty, capacity, failed

  var errorDescription: String? {
    switch self {
    case .unavailable: "请先确认本机保留已开启且可以使用。"
    case .changed: "历史或保留策略已变化，或与会话记录冲突。请重新检查后再导入。"
    case .empty: "没有可导入或导出的已保存记录。"
    case .capacity: "导入会超过容量、固定数量或保留期限。请检查存储设置后重试。"
    case .failed: "无法恢复备份，请检查本机历史和剩余空间。"
    }
  }
}

extension ClipboardController {
  private func backupSnapshot() async throws -> [ClipboardEntry] {
    guard running, sessionAvailable, settings.storageMode == .disk, !isHistoryBusy, !storageFault
    else { throw ClipboardBackupActionError.unavailable }
    do {
      return try await repository.backupEntries()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      handleHistoryError(error)
      throw ClipboardBackupActionError.unavailable
    }
  }

  func exportBackup(to url: URL, password: String) async throws {
    let saved = try await backupSnapshot()
    guard !saved.isEmpty else { throw ClipboardBackupActionError.empty }
    backupProgressGeneration &+= 1
    let generation = backupProgressGeneration
    backupProgress = ClipboardBackupProgress(
      completed: 0, total: saved.count + 2, phase: "derivingKey")
    defer {
      if backupProgressGeneration == generation {
        backupProgressGeneration &+= 1
        backupProgress = nil
      }
    }
    try await ClipboardBackup.export(saved, to: url, password: password, repository: repository) {
      [weak self] progress in
      Task { @MainActor [weak self] in
        guard let self, self.backupProgressGeneration == generation else { return }
        self.backupProgress = progress
      }
    }
  }

  func previewBackup(
    from url: URL, password: String, replacing: Bool, allowLegacyText: Bool = false
  ) async throws
    -> ClipboardBackupPreview
  {
    backupProgressGeneration &+= 1
    let generation = backupProgressGeneration
    backupProgress = ClipboardBackupProgress(completed: 0, total: 1, phase: "derivingKey")
    defer {
      if backupProgressGeneration == generation {
        backupProgressGeneration &+= 1
        backupProgress = nil
      }
    }
    let incoming = try await ClipboardBackup.read(
      from: url, password: password, allowLegacyText: allowLegacyText
    ) { [weak self] progress in
      Task { @MainActor [weak self] in
        guard let self, self.backupProgressGeneration == generation else { return }
        self.backupProgress = progress
      }
    }
    guard !incoming.isEmpty else { throw ClipboardBackupActionError.empty }
    let saved = try await backupSnapshot()
    let hashes = Set(saved.map(\.contentHashHex))
    let duplicates = incoming.lazy.filter { hashes.contains($0.contentHashHex) }.count
    return ClipboardBackupPreview(
      incoming: incoming, saved: saved, policy: settings.retention,
      allowLegacyText: allowLegacyText, replacing: replacing,
      duplicateCount: duplicates, bytes: incoming.reduce(0) { $0 + $1.contentBytes })
  }

  func restoreBackup(_ preview: ClipboardBackupPreview) async throws {
    guard running, sessionAvailable, !isHistoryBusy, !storageFault, settings.storageMode == .disk,
      preview.policy == settings.retention
    else { throw ClipboardBackupActionError.changed }
    try Task.checkCancellation()
    stopRecognition()
    var failure = ClipboardBackupActionError.failed
    let restored = await mutateHistory(success: preview.replacing ? "备份已恢复。" : "备份已合并。") {
      do {
        try await self.repository.restoreEntries(
          preview.incoming, replacing: preview.replacing, confirming: preview.saved,
          allowLegacyText: preview.allowLegacyText)
      } catch {
        switch error {
        case ClipboardHistoryError.stalePreview: failure = .changed
        case ClipboardHistoryError.capacityExceeded: failure = .capacity
        default: break
        }
        throw error
      }
    }
    if !restored { throw failure }
  }
}

// MARK: - Explicit paste actions

@MainActor struct ClipboardPasteDelivery {
  var validate: (NSRunningApplication?) -> String?
  var post: (NSRunningApplication) -> Bool

  // Command can use a different mapping from unmodified keys (for example Dvorak-QWERTY).
  static func pasteKey(in source: TISInputSource) -> CGKeyCode? {
    guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
      return nil
    }
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
    guard let bytes = CFDataGetBytePtr(data),
      CFDataGetLength(data) >= MemoryLayout<UCKeyboardLayout>.size
    else { return nil }
    let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
    let keyboardType = UInt32(LMGetKbdType())
    return withExtendedLifetime(data) {
      for key in UInt16(0)...UInt16(127) {
        var state: UInt32 = 0
        var length = 0
        var character: UniChar = 0
        let status = UCKeyTranslate(
          layout, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), keyboardType,
          OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, 1, &length, &character)
        if status == noErr, length == 1, character == 118 || character == 86 { return key }
      }
      return nil
    }
  }

  static let system = ClipboardPasteDelivery(
    validate: { target in
      guard let target, !target.isTerminated, target.processIdentifier > 0,
        target.processIdentifier != NSRunningApplication.current.processIdentifier,
        NSWorkspace.shared.frontmostApplication == target
      else { return "请从目标应用重新唤起面板，或使用复制。" }
      guard !IsSecureEventInputEnabled() else { return "安全输入已开启，请手动复制。" }
      guard CGPreflightPostEventAccess() else {
        return "请在系统设置 → 隐私与安全性 → 辅助功能中允许 Mac DevPilot，或使用复制。"
      }
      guard pasteKey(in: TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()) != nil
      else {
        return "无法确定当前布局的 ⌘V，请手动复制。"
      }
      return nil
    },
    post: { target in
      guard let key = pasteKey(in: TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue())
      else { return false }
      let source = CGEventSource(stateID: .privateState)
      guard let source,
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
      else { return false }
      down.flags = .maskCommand
      up.flags = .maskCommand
      down.postToPid(target.processIdentifier)
      up.postToPid(target.processIdentifier)
      return true
    })
}

extension ClipboardController {
  func actionText(for entry: ClipboardEntry) -> String? {
    guard isAvailable(entry) else { return nil }
    let text = entry.kind == .text ? entry.text : entry.annotation.ocrText
    return text.isEmpty ? nil : text
  }

  func queueItem(for id: UUID) -> ClipboardPasteQueueItem? {
    pasteQueueItems.first { $0.id == id }
  }

  func enqueuePaste(_ entry: ClipboardEntry) {
    guard isAvailable(entry), queuedHashes[entry.id] == nil,
      !pasteQueueItems.contains(where: { $0.id == entry.id })
    else { return }
    guard pasteQueueItems.count < Self.maximumPasteQueueItems else {
      setOperation(ClipboardOperationStatus("连续粘贴最多可加入 50 条。", isError: true))
      return
    }
    queuedHashes[entry.id] = entry.contentHashHex
    pasteQueueItems.append(.entry(id: entry.id, contentHashHex: entry.contentHashHex))
    syncPasteQueueIDs()
    setOperation(ClipboardOperationStatus("已加入连续粘贴。"))
  }

  @discardableResult
  func splitTextIntoPasteQueue(
    _ text: String,
    delimiter: ClipboardSplitDelimiter,
    sourceLabel: String = "文本拆分",
    trimWhitespace: Bool = true
  ) -> ClipboardSplitResult? {
    guard running, sessionAvailable else { return nil }
    let remaining = max(0, Self.maximumPasteQueueItems - pasteQueueItems.count)
    guard
      let result = ClipboardQueueSplitter.split(
        text, delimiter: delimiter, maxItems: remaining, trimWhitespace: trimWhitespace)
    else {
      setOperation(ClipboardOperationStatus("无法拆分该文本，请检查长度与分隔符。", isError: true))
      return nil
    }
    if result.segments.isEmpty {
      if remaining == 0 {
        setOperation(ClipboardOperationStatus("连续粘贴最多可加入 50 条。", isError: true))
      } else if result.skippedSecretCount > 0 {
        setOperation(
          ClipboardOperationStatus(
            "未加入任何拆分项（跳过 \(result.skippedSecretCount) 项疑似敏感内容）。", isError: true))
      } else {
        setOperation(ClipboardOperationStatus("未拆分出可加入队列的文本项。", isError: true))
      }
      return result
    }
    for segment in result.segments {
      pasteQueueItems.append(.textSlice(id: UUID(), text: segment, sourceLabel: sourceLabel))
    }
    syncPasteQueueIDs()
    var details: [String] = ["已拆分并加入 \(result.segments.count) 项"]
    if result.skippedSecretCount > 0 {
      details.append("跳过 \(result.skippedSecretCount) 项疑似敏感内容")
    }
    if result.truncatedCount > 0 {
      details.append("超出上限截断 \(result.truncatedCount) 项")
    }
    setOperation(ClipboardOperationStatus(details.joined(separator: "，") + "。"))
    return result
  }

  func skipPasteHead() {
    guard pasteQueueItems.count > 1 else { return }
    let previousHead = pasteQueueItems.first?.id
    let head = pasteQueueItems.removeFirst()
    pasteQueueItems.append(head)
    syncPasteQueueIDs()
    handleQueueHeadChange(previousHead: previousHead)
  }

  func movePasteItemToFront(_ id: UUID) {
    guard let index = pasteQueueItems.firstIndex(where: { $0.id == id }), index > 0 else { return }
    let previousHead = pasteQueueItems.first?.id
    let item = pasteQueueItems.remove(at: index)
    pasteQueueItems.insert(item, at: 0)
    syncPasteQueueIDs()
    handleQueueHeadChange(previousHead: previousHead)
  }

  func movePasteItem(fromIndex: Int, toIndex: Int) {
    guard pasteQueueItems.indices.contains(fromIndex),
      pasteQueueItems.indices.contains(toIndex),
      fromIndex != toIndex
    else { return }
    let previousHead = pasteQueueItems.first?.id
    let item = pasteQueueItems.remove(at: fromIndex)
    pasteQueueItems.insert(item, at: toIndex)
    syncPasteQueueIDs()
    handleQueueHeadChange(previousHead: previousHead)
  }

  func reversePasteQueue() {
    guard pasteQueueItems.count > 1 else { return }
    let previousHead = pasteQueueItems.first?.id
    pasteQueueItems.reverse()
    syncPasteQueueIDs()
    handleQueueHeadChange(previousHead: previousHead)
  }

  func confirmQueuedPaste(_ id: UUID) {
    guard pendingPasteID == id, pasteQueueItems.first?.id == id else { return }
    removePaste(id, recordUndo: false)
  }

  func removePaste(_ id: UUID, recordUndo: Bool = true) {
    guard pasteQueueItems.contains(where: { $0.id == id }) else {
      if pendingPasteID == id { pendingPasteID = nil }
      queuedHashes[id] = nil
      syncPasteQueueIDs()
      return
    }
    let previousItems = recordUndo ? pasteQueueItems : nil
    if pendingPasteID == id { pendingPasteID = nil }
    queuedHashes[id] = nil
    pasteQueueItems.removeAll { $0.id == id }
    syncPasteQueueIDs()
    if let previousItems {
      armUndoBanner(
        .queueChanged(title: "已移出粘贴队列"),
        snapshot: .queueChanged(items: previousItems))
    }
  }

  func clearPasteQueue(recordUndo: Bool = true) {
    let previousItems = recordUndo && !pasteQueueItems.isEmpty ? pasteQueueItems : nil
    pendingPasteID = nil
    queuedHashes.removeAll()
    pasteQueueItems.removeAll()
    syncPasteQueueIDs()
    if let previousItems {
      armUndoBanner(
        .queueChanged(title: "已清空粘贴队列"),
        snapshot: .queueChanged(items: previousItems))
    }
  }

  private func syncPasteQueueIDs() {
    let ids = pasteQueueItems.map(\.id)
    if pasteQueue != ids { pasteQueue = ids }
  }

  private func handleQueueHeadChange(previousHead: UUID?) {
    guard previousHead != pasteQueueItems.first?.id, pendingPasteID != nil else { return }
    pendingPasteID = nil
    setOperation(ClipboardOperationStatus("已切换队列项（上一条粘贴状态未确认）。"))
  }

  private func reconcilePasteQueue() {
    guard !pasteQueueItems.isEmpty || !pasteQueue.isEmpty || !queuedHashes.isEmpty else { return }
    let entryHashes = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.contentHashHex) })
    let filtered = pasteQueueItems.filter { item in
      switch item {
      case .entry(let id, let hash):
        return entryHashes[id] == hash
      case .textSlice:
        return true
      }
    }
    if filtered.count != pasteQueueItems.count {
      let validIDs = Set(filtered.map(\.id))
      if let pendingPasteID, !validIDs.contains(pendingPasteID) { self.pendingPasteID = nil }
      let validEntryIDs = Set(
        filtered.compactMap { item -> UUID? in
          if case .entry(let id, _) = item { return id }
          return nil
        })
      queuedHashes = queuedHashes.filter { validEntryIDs.contains($0.key) }
      pasteQueueItems = filtered
    }
    syncPasteQueueIDs()
  }

  @discardableResult
  func copyTransformedText(_ text: String, statusMessage: String = "已复制。") -> Bool {
    guard running, sessionAvailable else { return false }
    guard !text.isEmpty, text.utf8.count <= ClipboardCapturePolicy.maximumTextBytes,
      !text.utf8.contains(0)
    else {
      setOperation(ClipboardOperationStatus("无法复制该文本。", isError: true))
      return false
    }
    if let match = ClipboardSecretScanner.shared.firstMatch(in: text) {
      onSecretBlockedRuleID?(match.rule.rawValue)
      setOperation(ClipboardOperationStatus("检测到可能的敏感信息，已拒绝复制。", isError: true))
      return false
    }
    guard writePayload(text: text, image: nil) else { return false }
    setOperation(ClipboardOperationStatus(statusMessage))
    return true
  }

  @discardableResult func performQueuedTextSlicePaste(
    _ sliceID: UUID, copyOnly: Bool, target: NSRunningApplication?, dismiss: () -> Void
  ) -> Bool {
    func queueIsCurrent() -> String? {
      guard case .textSlice(let headID, let text, _)? = pasteQueueItems.first,
        headID == sliceID
      else {
        setOperation(ClipboardOperationStatus("粘贴队列已变化，请重新选择。", isError: true))
        return nil
      }
      return text
    }
    guard !Task.isCancelled, running, sessionAvailable, !isHistoryBusy,
      let text = queueIsCurrent()
    else { return false }
    guard !text.isEmpty, text.utf8.count <= ClipboardCapturePolicy.maximumTextBytes,
      !text.utf8.contains(0)
    else {
      setOperation(ClipboardOperationStatus("此拆分文本不可用。", isError: true))
      return false
    }
    if let match = ClipboardSecretScanner.shared.firstMatch(in: text) {
      onSecretBlockedRuleID?(match.rule.rawValue)
      setOperation(ClipboardOperationStatus("检测到可能的敏感信息，已拒绝粘贴。", isError: true))
      return false
    }
    if !copyOnly, let error = pasteDelivery.validate(target) {
      setOperation(ClipboardOperationStatus(error, isError: true))
      return false
    }
    guard writePayload(text: text, image: nil) else { return false }
    dismiss()
    guard queueIsCurrent() != nil else { return false }
    if !copyOnly {
      guard let target, running, sessionAvailable, pasteDelivery.validate(target) == nil,
        recentRestore?.count == pasteboard.changeCount, pasteDelivery.post(target)
      else {
        setOperation(ClipboardOperationStatus("粘贴目标或剪贴板已变化，请重新选择。", isError: true))
        return false
      }
      setOperation(ClipboardOperationStatus("已发送粘贴请求。"))
    }
    if copyOnly { removePaste(sliceID, recordUndo: false) } else { pendingPasteID = sliceID }
    return true
  }

  @discardableResult func performPasteAction(
    _ entry: ClipboardEntry, text: String?, image: ClipboardImage?, queued: Bool,
    copyOnly: Bool, target: NSRunningApplication?, dismiss: () -> Void
  ) -> Bool {
    func queueIsCurrent() -> Bool {
      guard queued else { return true }
      guard case .entry(let headID, let headHash)? = pasteQueueItems.first,
        headID == entry.id, headHash == entry.contentHashHex,
        queuedHashes[entry.id] == entry.contentHashHex
      else {
        setOperation(ClipboardOperationStatus("粘贴队列已变化，请重新选择。", isError: true))
        return false
      }
      return true
    }
    guard !Task.isCancelled, isAvailable(entry), queueIsCurrent() else { return false }
    if !copyOnly, let error = pasteDelivery.validate(target) {
      setOperation(ClipboardOperationStatus(error, isError: true))
      return false
    }
    if queued || text == nil {
      guard copyResolved(entry, image: image) else { return false }
    } else if let text {
      guard !text.isEmpty, text.utf8.count <= ClipboardCapturePolicy.maximumTextBytes,
        !text.utf8.contains(0), writePayload(text: text, image: nil)
      else { return false }
    }
    dismiss()
    guard queueIsCurrent() else { return false }
    if !copyOnly {
      // Closing the panel can synchronously switch apps or invalidate the pasteboard.
      guard let target, running, sessionAvailable, pasteDelivery.validate(target) == nil,
        recentRestore?.count == pasteboard.changeCount, pasteDelivery.post(target)
      else {
        setOperation(ClipboardOperationStatus("粘贴目标或剪贴板已变化，请重新选择。", isError: true))
        return false
      }
      setOperation(ClipboardOperationStatus("已发送粘贴请求。"))
    }
    if queued {
      // Posting an event has no consumption receipt. Keep the original head for retry.
      if copyOnly { removePaste(entry.id, recordUndo: false) } else { pendingPasteID = entry.id }
    }
    return true
  }
}
