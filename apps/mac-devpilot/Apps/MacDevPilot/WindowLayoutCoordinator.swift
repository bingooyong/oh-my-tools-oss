import AppKit
import Combine
import DevPilotCore
import Foundation
import os

private final class WindowLayoutCancellationToken: Sendable {
  private let cancelled = OSAllocatedUnfairLock(initialState: false)

  var isCancelled: Bool {
    cancelled.withLock { $0 }
  }

  func cancel() {
    cancelled.withLock { $0 = true }
  }
}

@MainActor
final class WindowLayoutCoordinator: ObservableObject {
  enum TrustState: Equatable, Sendable {
    case disabledNotChecked
    case trusted
    case untrusted

    var label: String {
      switch self {
      case .disabledNotChecked: "已关闭（未检测）"
      case .trusted: "已授权"
      case .untrusted: "未授权"
      }
    }
  }

  let store: WindowLayoutPreferencesStore
  let picker: WindowLayoutPickerController
  private let hotKey: any WindowLayoutHotKeyControlling
  private let axBackend: any WindowLayoutAXBackend
  private let systemApps: any WindowLayoutSystemAppProviding
  private let recordingLease: HotKeyRecordingLeaseCoordinator?

  @Published private(set) var trustState: TrustState = .disabledNotChecked
  @Published private(set) var isPickerRegistered = false
  @Published private(set) var pickerError: String?
  @Published private(set) var registeredActions: Set<WindowLayoutAction> = []
  @Published private(set) var bindingErrors: [WindowLayoutAction: String] = [:]
  @Published private(set) var isPausedForIgnoredApp = false
  @Published private(set) var isRecordingSuspended = false
  @Published private(set) var lastStatusMessage: String?
  @Published private(set) var settingsError: String?
  @Published private(set) var isPickerRecording = false
  @Published private(set) var recordingAction: WindowLayoutAction?

  var onOpenSettings: (@MainActor () -> Void)?

  private var history = WindowLayoutHistory()
  private var knownHistoryKeys = Set<WindowLayoutWindowKey>()
  private var cycleByWindow: [WindowLayoutWindowKey: WindowLayoutCycleState] = [:]
  private var lastExternalApp: WindowLayoutAppInfo?
  private var lastExternalSnapshot: WindowLayoutCapturedTarget?
  private var deactivationSnapshotGeneration: UInt64 = 0
  private var isObservingWorkspace = false
  private var workspaceObservers: [any NSObjectProtocol] = []
  private var appObservers: [any NSObjectProtocol] = []
  private var displayTopologyGeneration: UInt64 = 0
  private let topologyGenerationLock = OSAllocatedUnfairLock<UInt64>(initialState: 0)
  private var presentationGeneration: UInt64 = 0
  private var activeOperationID: UUID?
  private var activeCancellationToken: WindowLayoutCancellationToken?
  private var activeOperationTask: Task<Void, Never>?
  private var pickerTarget: WindowLayoutCapturedTarget?
  private var pickerDisplays: [WindowLayoutDisplay] = []
  private var activeRecordingLeaseToken: UUID?
  private var started = false
  private var isTerminated = false

  // Exposed read-only for diagnostics & harnesses.
  private(set) var currentDisplayTopologyGeneration: UInt64 = 0
  var trackedHistoryWindowCount: Int { history.trackedWindowCount }

  init(
    store: WindowLayoutPreferencesStore = WindowLayoutPreferencesStore(),
    hotKey: any WindowLayoutHotKeyControlling,
    axBackend: any WindowLayoutAXBackend = WindowLayoutAXExecutor(),
    systemApps: any WindowLayoutSystemAppProviding = SystemWindowLayoutAppProvider(),
    recordingLease: HotKeyRecordingLeaseCoordinator? = nil,
    picker: WindowLayoutPickerController? = nil
  ) {
    self.store = store
    self.hotKey = hotKey
    self.axBackend = axBackend
    self.systemApps = systemApps
    self.recordingLease = recordingLease
    self.picker = picker ?? WindowLayoutPickerController()

    store.onStateDidChange = { [weak self] in
      self?.reconcileState()
    }
    bindPickerCallbacks()
  }

  private var isEffectivelyActive: Bool {
    !isTerminated && store.settings.enabled && !store.requiresRecovery
  }

  var isActiveForCapture: Bool { isEffectivelyActive }

  var canRestoreAfterRecording: Bool {
    isEffectivelyActive && !isPausedForIgnoredApp
  }

  // MARK: - Lifecycle

  func start() {
    guard !isTerminated, !started else { return }
    started = true
    reconcileState()
  }

  func shutdown() {
    guard !isTerminated else { return }
    isTerminated = true
    endShortcutRecording()
    cancelActiveOperation()
    closePickerAndReleaseTarget(notifyCancel: false)
    picker.shutdown()
    hotKey.unregisterAllWindowLayout()
    clearRegistrationState()
    stopObservingWorkspace()
    clearExternalSnapshot()
    history.removeAll()
    knownHistoryKeys.removeAll()
    cycleByWindow.removeAll()
    lastExternalApp = nil
    trustState = .disabledNotChecked
    axBackend.releaseAllEUILeases()
    axBackend.shutdown()
  }

  func handleRecordingStateDidChange(suspended: Bool) {
    guard isRecordingSuspended != suspended else { return }
    isRecordingSuspended = suspended
    if !suspended {
      reconcileHotKeys()
    } else {
      isPickerRegistered = false
      registeredActions.removeAll()
    }
  }

  func reconcileState() {
    guard !isTerminated else { return }
    guard store.settings.enabled, !store.requiresRecovery else {
      // Default-off / recovery invariant: ZERO AX calls, ZERO hotkeys, ZERO observers, ZERO timers.
      cancelActiveOperation()
      closePickerAndReleaseTarget(notifyCancel: false)
      hotKey.unregisterAllWindowLayout()
      clearRegistrationState()
      stopObservingWorkspace()
      clearExternalSnapshot()
      history.removeAll()
      knownHistoryKeys.removeAll()
      cycleByWindow.removeAll()
      lastExternalApp = nil
      isPausedForIgnoredApp = false
      trustState = .disabledNotChecked
      axBackend.releaseAllEUILeases()
      axBackend.releaseAllHandles()
      return
    }

    trustState = axBackend.isAccessibilityTrusted(prompt: false) ? .trusted : .untrusted
    startObservingWorkspaceIfNeeded()
    updateIgnoredAppPauseState(frontmost: systemApps.frontmostApp())
    reconcileHotKeys()
  }

  // MARK: - Accessibility Trust

  func refreshAccessibilityTrust(prompt: Bool = false) {
    guard !isTerminated else { return }
    guard prompt || isEffectivelyActive else {
      trustState = .disabledNotChecked
      return
    }
    trustState = axBackend.isAccessibilityTrusted(prompt: prompt) ? .trusted : .untrusted
    if trustState == .trusted {
      lastStatusMessage = "辅助功能已授权。"
    } else if prompt {
      lastStatusMessage = "请在系统设置 → 隐私与安全性 → 辅助功能中勾选 MacDevPilot。"
    }
  }

  func openAccessibilitySettings() {
    if !systemApps.openAccessibilitySettings() {
      lastStatusMessage = "无法自动打开系统设置，请手动前往“隐私与安全性 → 辅助功能”。"
    }
  }

  // MARK: - Settings Mutations

  func updateSettings(_ mutate: (inout WindowLayoutSettings) -> Void) -> Bool {
    guard !isTerminated else { return false }
    var next = store.settings
    mutate(&next)
    do {
      try store.save(next)
      settingsError = nil
      return true
    } catch {
      settingsError = error.localizedDescription
      return false
    }
  }

  func setEnabled(_ enabled: Bool) {
    _ = updateSettings { $0.enabled = enabled }
  }

  func resetCorruptStorage() {
    guard !isTerminated else { return }
    do {
      try store.resetPreservingBackup()
      settingsError = nil
      lastStatusMessage = "已保留原配置备份并恢复默认设置（默认关闭）。"
    } catch {
      settingsError = error.localizedDescription
      lastStatusMessage = error.localizedDescription
    }
  }

  func addIgnoredBundleIdentifier(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard WindowLayoutSettings.isValidBundleIdentifier(trimmed) else {
      settingsError = "无效的 Bundle ID：\(trimmed)"
      return false
    }
    guard !store.settings.ignoredBundleIdentifiers.contains(trimmed) else {
      settingsError = nil
      return true
    }
    guard store.settings.ignoredBundleIdentifiers.count < WindowLayoutSettings.maxIgnoredBundleIdentifiers
    else {
      settingsError = "忽略应用数量已达上限（128）。"
      return false
    }
    return updateSettings { $0.ignoredBundleIdentifiers.append(trimmed) }
  }

  func removeIgnoredBundleIdentifier(_ bundleID: String) {
    _ = updateSettings { $0.ignoredBundleIdentifiers.removeAll { $0 == bundleID } }
  }

  func runningRegularAppsForIgnorePicker() -> [WindowLayoutAppInfo] {
    systemApps.runningRegularApps()
  }

  // MARK: - Shortcut Recording (Shared Lease)

  func beginPickerRecording() {
    endShortcutRecording()
    isPickerRecording = true
    activeRecordingLeaseToken = recordingLease?.begin(owner: "windowLayout.picker")
  }

  func beginActionRecording(_ action: WindowLayoutAction) {
    endShortcutRecording()
    recordingAction = action
    activeRecordingLeaseToken = recordingLease?.begin(owner: "windowLayout.\(action.rawValue)")
  }

  func endShortcutRecording() {
    isPickerRecording = false
    recordingAction = nil
    if let token = activeRecordingLeaseToken {
      activeRecordingLeaseToken = nil
      recordingLease?.end(token)
    }
  }

  func commitPickerShortcut(_ shortcut: WindowLayoutShortcut) {
    endShortcutRecording()
    guard !isTerminated else { return }
    let previous = store.settings.pickerShortcut
    let previousRegistered = isPickerRegistered
    guard updateSettings({ $0.pickerShortcut = shortcut }) else { return }
    guard isEffectivelyActive, store.settings.pickerEnabled, !isPausedForIgnoredApp else { return }
    if !isPickerRegistered {
      let error = pickerError ?? "呼出面板快捷键注册失败。"
      _ = updateSettings { $0.pickerShortcut = previous }
      pickerError = error
      isPickerRegistered = previousRegistered
    }
  }

  func commitActionShortcut(_ action: WindowLayoutAction, shortcut: WindowLayoutShortcut?) {
    endShortcutRecording()
    guard !isTerminated else { return }
    let previous = store.settings.bindings[action]
    guard updateSettings({ $0.bindings[action] = shortcut }) else { return }
    guard let shortcut, isEffectivelyActive, !isPausedForIgnoredApp else { return }
    if !registeredActions.contains(action) {
      let error = bindingErrors[action] ?? "快捷键 \(shortcut.displayTitle) 注册失败。"
      _ = updateSettings { $0.bindings[action] = previous }
      bindingErrors[action] = error
    }
  }

  func resetAllShortcutsToDefault() {
    _ = applyFullMagnetPreset()
  }

  @discardableResult
  func applyMinimalCyclePreset() -> Bool {
    applyPresetGroup(
      pickerShortcut: .minimalCyclePicker,
      bindings: WindowLayoutShortcut.minimalCycleBindings,
      cycleMode: .quarters,
      successMessage: "已切换至极简循环预设（7 键，四分循环 1/2 → 1/4 → 3/4）。"
    )
  }

  @discardableResult
  func applyFullMagnetPreset() -> Bool {
    applyPresetGroup(
      pickerShortcut: .defaultPicker,
      bindings: WindowLayoutShortcut.defaultBindings,
      cycleMode: store.settings.cycleMode,
      successMessage: "已恢复完整 Magnet 预设（17 键）。"
    )
  }

  private func applyPresetGroup(
    pickerShortcut: WindowLayoutShortcut,
    bindings: [WindowLayoutAction: WindowLayoutShortcut],
    cycleMode: WindowLayoutCycleMode,
    successMessage: String
  ) -> Bool {
    endShortcutRecording()
    guard !isTerminated else { return false }
    guard !store.requiresRecovery else {
      settingsError = "请先恢复异常配置后再切换预设。"
      return false
    }

    var next = store.settings
    next.pickerShortcut = pickerShortcut
    next.bindings = bindings
    next.cycleMode = cycleMode
    next.sideRepeatCyclesThirds = (cycleMode != .off)

    // When disabled, persist immediately with zero hotkey registration.
    guard isEffectivelyActive else {
      do {
        try store.save(next)
        settingsError = nil
        lastStatusMessage = successMessage
        return true
      } catch {
        settingsError = error.localizedDescription
        return false
      }
    }

    var pickerEntry: (shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void)? = nil
    if next.pickerEnabled {
      pickerEntry = (shortcut: pickerShortcut, onTrigger: { [weak self] in self?.togglePicker() })
    }
    var bindingEntries:
      [WindowLayoutAction: (shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void)] =
      [:]
    for (action, shortcut) in bindings {
      bindingEntries[action] = (
        shortcut: shortcut, onTrigger: { [weak self] in self?.handleActionHotKey(action) })
    }

    var saveError: String?
    // Suppress re-entrant reconcileHotKeys() inside persist — transaction owns commit.
    // PA05: Pass ONLY `isPausedForIgnoredApp` as `suspended` so recording suspension preserves
    // `reservedShortcuts` and `suspendedRegistrations` inside `GlobalHotKeyRegistry`.
    let result = hotKey.replaceWindowLayoutGroup(
      picker: pickerEntry,
      bindings: bindingEntries,
      suspended: isPausedForIgnoredApp,
      persist: { [weak self] in
        guard let self else { return false }
        let prevHandler = self.store.onStateDidChange
        self.store.onStateDidChange = nil
        defer { self.store.onStateDidChange = prevHandler }
        do {
          try self.store.save(next)
          return true
        } catch {
          saveError = error.localizedDescription
          return false
        }
      }
    )

    isPickerRegistered = result.registeredPicker
    registeredActions = result.registeredActions
    if result.succeeded {
      pickerError = nil
      bindingErrors.removeAll()
      settingsError = nil
      lastStatusMessage = successMessage
      return true
    }
    settingsError = saveError ?? result.error ?? "切换预设失败，已保留原设置与快捷键。"
    lastStatusMessage = settingsError
    return false
  }

  // MARK: - Trigger Entry 1: Global Action HotKey

  func handleActionHotKey(_ action: WindowLayoutAction) {
    guard isEffectivelyActive else { return }
    guard ensureTrustedForAction() else { return }
    guard let front = systemApps.frontmostApp() else {
      lastStatusMessage = "未找到可用的前台窗口。"
      return
    }
    if isIgnored(front) {
      lastStatusMessage = "该应用已在忽略列表中。"
      return
    }
    let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
    let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
    let topologyGen = displayTopologyGeneration
    let presGen = nextPresentationGeneration()
    let ignored = Set(store.settings.ignoredBundleIdentifiers)
    let backend = axBackend
    Task { @MainActor [weak self] in
      let capture = await backend.captureTargetAsync(
        app: front,
        displayTopologyGeneration: topologyGen,
        presentationGeneration: presGen,
        ignoredBundleIDs: ignored,
        menuBarTopY: menuBarTopY
      )
      guard let self, self.isEffectivelyActive else {
        if case .captured(let stale) = capture { backend.releaseHandle(stale.handle) }
        return
      }
      switch capture {
      case .rejected(let reason):
        self.lastStatusMessage = reason
      case .captured(let target):
        self.executeCapturedTarget(
          target, spec: .action(action), displays: displays, restoreFocus: false, ownsHandle: true)
      }
    }
  }

  // MARK: - Trigger Entry 2: Loop Quick-Layout Picker

  func togglePicker() {
    guard isEffectivelyActive else { return }
    if picker.isVisible {
      closePickerAndReleaseTarget(notifyCancel: true)
      return
    }
    showPicker()
  }

  func showPicker() {
    guard isEffectivelyActive else { return }
    closePickerAndReleaseTarget(notifyCancel: false)

    guard ensureTrustedForAction() else {
      picker.show(
        targetAppName: nil,
        unavailableMessage: "需要授予辅助功能权限后才能调整窗口。",
        needsAccessibilityPrompt: true,
        previewEnabled: false,
        reduceMotion: systemApps.isReduceMotionEnabled(),
        anchorScreenFrame: nil
      )
      return
    }

    let resolution = resolveTargetForMenuOrPicker()
    switch resolution {
    case .rejected(let message, let appName):
      lastStatusMessage = message
      picker.show(
        targetAppName: appName,
        unavailableMessage: message,
        needsAccessibilityPrompt: false,
        previewEnabled: false,
        reduceMotion: systemApps.isReduceMotionEnabled(),
        anchorScreenFrame: nil
      )
    case .snapshot(let snapshot):
      let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
      axBackend.retainHandle(snapshot.handle)
      pickerTarget = snapshot
      pickerDisplays = displays
      let anchor = WindowLayoutGeometry.bestDisplay(for: snapshot.preCaptureFrame, in: displays)?.visibleFrame
      picker.show(
        targetAppName: snapshot.applicationName,
        unavailableMessage: nil,
        needsAccessibilityPrompt: false,
        previewEnabled: store.settings.previewEnabled,
        reduceMotion: systemApps.isReduceMotionEnabled(),
        anchorScreenFrame: anchor
      )
    case .liveApp(let targetApp):
      let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
      let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
      let topologyGen = displayTopologyGeneration
      let presGen = nextPresentationGeneration()
      let ignored = Set(store.settings.ignoredBundleIdentifiers)
      let backend = axBackend
      Task { @MainActor [weak self] in
        let capture = await backend.captureTargetAsync(
          app: targetApp,
          displayTopologyGeneration: topologyGen,
          presentationGeneration: presGen,
          ignoredBundleIDs: ignored,
          menuBarTopY: menuBarTopY
        )
        guard let self, self.isEffectivelyActive, self.presentationGeneration == presGen else {
          if case .captured(let stale) = capture { backend.releaseHandle(stale.handle) }
          return
        }
        switch capture {
        case .rejected(let reason):
          self.lastStatusMessage = reason
          self.picker.show(
            targetAppName: targetApp.localizedName,
            unavailableMessage: reason,
            needsAccessibilityPrompt: false,
            previewEnabled: false,
            reduceMotion: self.systemApps.isReduceMotionEnabled(),
            anchorScreenFrame: nil
          )
        case .captured(let target):
          self.pickerTarget = target
          self.pickerDisplays = displays
          let anchor = WindowLayoutGeometry.bestDisplay(for: target.preCaptureFrame, in: displays)?.visibleFrame
          self.picker.show(
            targetAppName: target.applicationName,
            unavailableMessage: nil,
            needsAccessibilityPrompt: false,
            previewEnabled: self.store.settings.previewEnabled,
            reduceMotion: self.systemApps.isReduceMotionEnabled(),
            anchorScreenFrame: anchor
          )
        }
      }
    }
  }

  // MARK: - Trigger Entry 3: QuickCommand `/win` (Immutable Pre-Present Target)

  func quickCommandStatus() -> (enabled: Bool, requiresRecovery: Bool, trusted: Bool) {
    guard isEffectivelyActive else {
      return (store.settings.enabled, store.requiresRecovery, false)
    }
    let trusted = axBackend.isAccessibilityTrusted(prompt: false)
    trustState = trusted ? .trusted : .untrusted
    return (true, false, trusted)
  }

  /// Non-blocking async capture used by `QuickCommandPanelController.onBeforePresentAsync` so
  /// MainActor never blocks on remote AX calls while preserving capture-before-`orderFront`.
  func captureTargetForQuickCommandAsync() async -> (any Sendable)? {
    guard isEffectivelyActive else { return nil }
    guard ensureTrustedForAction() else { return nil }
    guard let front = systemApps.frontmostApp() else { return nil }
    if front.isSelf { return nil }
    if isIgnored(front) { return nil }
    let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
    let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
    let result = await axBackend.captureTargetAsync(
      app: front,
      displayTopologyGeneration: displayTopologyGeneration,
      presentationGeneration: nextPresentationGeneration(),
      ignoredBundleIDs: Set(store.settings.ignoredBundleIdentifiers),
      menuBarTopY: menuBarTopY
    )
    guard case .captured(let target) = result else { return nil }
    guard isEffectivelyActive else {
      axBackend.releaseHandle(target.handle)
      return nil
    }
    return target
  }

  /// Synchronous capture helper retained for isolated Fake AX harnesses only; production uses
  /// `captureTargetForQuickCommandAsync()`.
  func captureTargetForQuickCommand() -> (any Sendable)? {
    guard isEffectivelyActive else { return nil }
    guard ensureTrustedForAction() else { return nil }
    guard let front = systemApps.frontmostApp() else { return nil }
    if front.isSelf { return nil }
    if isIgnored(front) { return nil }
    let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
    let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
    let result = axBackend.captureTargetSync(
      app: front,
      displayTopologyGeneration: displayTopologyGeneration,
      presentationGeneration: nextPresentationGeneration(),
      ignoredBundleIDs: Set(store.settings.ignoredBundleIdentifiers),
      menuBarTopY: menuBarTopY
    )
    guard case .captured(let target) = result else { return nil }
    return target
  }

  func releaseCapturedTarget(_ opaque: any Sendable) {
    guard let target = opaque as? WindowLayoutCapturedTarget else { return }
    axBackend.releaseHandle(target.handle)
  }

  /// Executes `/win` strictly against the immutable target captured before the panel ordered front.
  /// Never re-queries `kAXFocusedWindowAttribute`.
  func executeQuickCommand(spec: WindowLayoutTargetSpec, capturedOpaque: (any Sendable)?) -> String? {
    guard isEffectivelyActive else {
      return store.requiresRecovery ? "窗口布局配置异常，请前往设置恢复。" : "窗口布局未开启，请先在「设置 → 窗口布局」中启用。"
    }
    guard ensureTrustedForAction() else {
      return "尚未授予辅助功能权限，请前往「设置 → 窗口布局」授权。"
    }
    guard let target = capturedOpaque as? WindowLayoutCapturedTarget else {
      return "未捕获到可用的外部窗口（可能为自身面板、系统窗口或忽略应用）。"
    }
    if let bundleID = target.bundleIdentifier, store.settings.ignoredBundleIdentifiers.contains(bundleID) {
      return "该应用已在忽略列表中。"
    }
    let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
    let restoreFocus = systemApps.frontmostApp()?.isSelf == true
    executeCapturedTarget(target, spec: spec, displays: displays, restoreFocus: restoreFocus, ownsHandle: false)
    return nil
  }

  // MARK: - Trigger Entry 4: Menu Bar Quick Actions

  /// If an external regular app is frontmost, resolves its LIVE focused window (covering same-app
  /// W1→W2 switches while MenuBarExtra is open). Only falls back to the pre-activation window
  /// snapshot when DevPilot itself is frontmost.
  func executeFromMenuBar(_ action: WindowLayoutAction) {
    guard isEffectivelyActive else {
      lastStatusMessage = store.requiresRecovery ? "配置异常，请在设置中恢复。" : "请先开启窗口布局。"
      return
    }
    guard ensureTrustedForAction() else {
      lastStatusMessage = "未授予辅助功能权限。"
      return
    }
    let resolution = resolveTargetForMenuOrPicker()
    switch resolution {
    case .rejected(let reason, _):
      lastStatusMessage = reason
    case .snapshot(let snapshot):
      let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
      executeCapturedTarget(snapshot, spec: .action(action), displays: displays, restoreFocus: true, ownsHandle: false)
    case .liveApp(let targetApp):
      let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
      let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
      let topologyGen = displayTopologyGeneration
      let presGen = nextPresentationGeneration()
      let ignored = Set(store.settings.ignoredBundleIdentifiers)
      let backend = axBackend
      Task { @MainActor [weak self] in
        let capture = await backend.captureTargetAsync(
          app: targetApp,
          displayTopologyGeneration: topologyGen,
          presentationGeneration: presGen,
          ignoredBundleIDs: ignored,
          menuBarTopY: menuBarTopY
        )
        guard let self, self.isEffectivelyActive else {
          if case .captured(let stale) = capture { backend.releaseHandle(stale.handle) }
          return
        }
        switch capture {
        case .rejected(let reason):
          self.lastStatusMessage = reason
        case .captured(let target):
          let restoreFocus = self.systemApps.frontmostApp()?.isSelf == true
          self.executeCapturedTarget(
            target, spec: .action(action), displays: displays, restoreFocus: restoreFocus, ownsHandle: true)
        }
      }
    }
  }

  // MARK: - Shared Execution Core

  private func executeCapturedTarget(
    _ target: WindowLayoutCapturedTarget,
    spec: WindowLayoutTargetSpec,
    displays: [WindowLayoutDisplay],
    restoreFocus: Bool,
    ownsHandle: Bool
  ) {
    let backend = axBackend
    guard !isTerminated else {
      if ownsHandle { backend.releaseHandle(target.handle) }
      return
    }
    let effectiveSpec: WindowLayoutTargetSpec
    var restoreReference: WindowLayoutRect?
    var cycleTriggerAction: WindowLayoutAction?
    var cycleStepIndex: Int?
    let historyKey = target.historyKey

    switch spec {
    case .action(.restore):
      guard let historyKey, let saved = history.peek(for: historyKey) else {
        lastStatusMessage = "当前窗口没有可撤销的布局记录。"
        if ownsHandle { backend.releaseHandle(target.handle) }
        return
      }
      effectiveSpec = .action(.restore)
      restoreReference = saved
    case .action(let requested):
      let previousState = historyKey.flatMap { cycleByWindow[$0] }
      let resolved = WindowLayoutGeometry.effectiveTargetSpec(
        requested: requested,
        previous: previousState,
        currentRect: target.preCaptureFrame,
        cycleMode: store.settings.cycleMode
      )
      effectiveSpec = resolved.spec
      cycleTriggerAction = requested
      cycleStepIndex = resolved.stepIndex
    case .custom:
      effectiveSpec = spec
    }

    let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
    let targetRect: WindowLayoutRect
    if let restoreReference {
      targetRect = restoreReference
    } else if let computed = WindowLayoutGeometry.targetRect(
      for: effectiveSpec,
      currentRect: target.preCaptureFrame,
      displays: displays,
      screenGap: store.settings.screenGap,
      windowGap: store.settings.windowGap
    ) {
      targetRect = computed
    } else {
      lastStatusMessage = "当前屏幕可用空间不足（需至少 80×80pt）。"
      if ownsHandle { backend.releaseHandle(target.handle) }
      return
    }

    cancelActiveOperation()
    let operationID = UUID()
    let cancellationToken = WindowLayoutCancellationToken()
    activeOperationID = operationID
    activeCancellationToken = cancellationToken
    let capturedTopology = displayTopologyGeneration
    let topologyLock = topologyGenerationLock
    let ignoredSnapshot = Set(store.settings.ignoredBundleIdentifiers)

    // Transfer ownership if `ownsHandle == true`; otherwise retain a borrowed execution ref.
    if !ownsHandle {
      backend.retainHandle(target.handle)
    }

    activeOperationTask = Task { @MainActor [weak self] in
      defer { backend.releaseHandle(target.handle) }
      let outcome = await backend.applyLayout(
        target: target,
        spec: effectiveSpec,
        targetRect: targetRect,
        restoreReference: restoreReference,
        menuBarTopY: menuBarTopY,
        ignoredBundleIDs: ignoredSnapshot,
        isTopologyValid: {
          topologyLock.withLock { $0 } == capturedTopology
        },
        shouldCancel: {
          cancellationToken.isCancelled
        }
      )

      guard let self, !self.isTerminated else { return }
      // Always reconcile physical outcome into undo history even if superseded by a newer op.
      let statusMessage = self.reconcileOutcome(
        outcome,
        target: target,
        effectiveSpec: effectiveSpec,
        requestedRect: targetRect,
        expectedRestoreTop: restoreReference,
        cycleTriggerAction: cycleTriggerAction,
        cycleStepIndex: cycleStepIndex
      )
      guard self.activeOperationID == operationID else { return }
      self.activeOperationID = nil
      self.activeCancellationToken = nil
      self.activeOperationTask = nil
      if let statusMessage {
        self.lastStatusMessage = statusMessage
      }
      if case .applied = outcome, restoreFocus, self.systemApps.frontmostApp()?.isSelf == true {
        _ = self.systemApps.activate(pid: target.pid)
      }
    }
  }

  private func reconcileOutcome(
    _ outcome: WindowLayoutApplyOutcome,
    target: WindowLayoutCapturedTarget,
    effectiveSpec: WindowLayoutTargetSpec,
    requestedRect: WindowLayoutRect,
    expectedRestoreTop: WindowLayoutRect?,
    cycleTriggerAction: WindowLayoutAction?,
    cycleStepIndex: Int?
  ) -> String? {
    let historyKey = target.historyKey

    switch outcome {
    case .applied(let actualRect, let preOpRect, _):
      if case .action(.restore) = effectiveSpec {
        if let historyKey {
          // R2-H1: Only pop when the exact peeked frame is still on top of the stack so two
          // overlapping same-window restores can never double-pop R1 + R0.
          if let expectedRestoreTop, history.peek(for: historyKey) == expectedRestoreTop {
            _ = history.commitPop(for: historyKey)
          }
          if history.count(for: historyKey) == 0 {
            knownHistoryKeys.remove(historyKey)
          }
          cycleByWindow.removeValue(forKey: historyKey)
        }
        return "已撤销至上一个窗口位置。"
      } else {
        if let historyKey {
          history.push(preOpRect, for: historyKey)
          knownHistoryKeys.insert(historyKey)
          if let trigger = cycleTriggerAction, let stepIndex = cycleStepIndex {
            cycleByWindow[historyKey] = WindowLayoutCycleState(
              triggerAction: trigger,
              attemptedStepIndex: stepIndex,
              targetSpec: effectiveSpec,
              settledRect: actualRect,
              requestedRect: requestedRect
            )
          } else {
            cycleByWindow.removeValue(forKey: historyKey)
          }
          pruneExitedHistoryIfNeeded()
        }
        return actionSummary(effectiveSpec)
      }

    case .partiallyApplied(let lastObservedRect, let preOpRect, let reason, let reverted, _):
      // On partial failure without verified revert, preserve `preOpRect` for undo recovery.
      if case .action(.restore) = effectiveSpec {
        // Restore failed: NEVER drop the saved history entry.
      } else if let historyKey {
        if !reverted {
          history.push(preOpRect, for: historyKey)
          knownHistoryKeys.insert(historyKey)
        }
        // F11: Advance attempted cycle step even when a narrow step (e.g. 1/4) is refused or
        // reverted, comparing next press against `lastObservedRect` so cycling never gets stuck.
        if let trigger = cycleTriggerAction, let stepIndex = cycleStepIndex {
          cycleByWindow[historyKey] = WindowLayoutCycleState(
            triggerAction: trigger,
            attemptedStepIndex: stepIndex,
            targetSpec: effectiveSpec,
            settledRect: reverted ? preOpRect : lastObservedRect,
            requestedRect: requestedRect
          )
        }
      }
      return reason

    case .failedUnchanged(let reason, _):
      // F11: Advance attempted step against current unchanged frame so the next press progresses.
      if case .action(.restore) = effectiveSpec {
        // Restore failure preserves history item automatically.
      } else if let historyKey, let trigger = cycleTriggerAction, let stepIndex = cycleStepIndex {
        cycleByWindow[historyKey] = WindowLayoutCycleState(
          triggerAction: trigger,
          attemptedStepIndex: stepIndex,
          targetSpec: effectiveSpec,
          settledRect: target.preCaptureFrame,
          requestedRect: requestedRect
        )
      }
      return reason

    case .cancelled:
      return nil
    }
  }

  private func pruneExitedHistoryIfNeeded() {
    guard knownHistoryKeys.count > 16 else { return }
    let live = axBackend.liveWindowKeys(from: knownHistoryKeys)
    knownHistoryKeys = live
    history.prune(keeping: live)
    cycleByWindow = cycleByWindow.filter { live.contains($0.key) }
  }

  // MARK: - Picker Binding

  private func bindPickerCallbacks() {
    picker.onSelectPreview = { [weak self] action in
      guard let self, let action, let target = self.pickerTarget else { return nil }
      let spec: WindowLayoutTargetSpec = .action(action)
      if action == .restore {
        return target.historyKey.flatMap { self.history.peek(for: $0) }
      }
      return WindowLayoutGeometry.targetRect(
        for: spec,
        currentRect: target.preCaptureFrame,
        displays: self.pickerDisplays,
        screenGap: self.store.settings.screenGap,
        windowGap: self.store.settings.windowGap
      )
    }
    picker.onCommitAction = { [weak self] action in
      guard let self, let target = self.pickerTarget else { return }
      let displays = self.pickerDisplays
      self.pickerTarget = nil
      self.pickerDisplays = []
      let restoreFocus = self.systemApps.frontmostApp()?.isSelf == true
      self.executeCapturedTarget(
        target, spec: .action(action), displays: displays, restoreFocus: restoreFocus, ownsHandle: true)
    }
    picker.onCancel = { [weak self] in
      self?.releasePickerTarget()
    }
    picker.onOpenSettings = { [weak self] in
      self?.onOpenSettings?()
    }
    picker.onOpenAccessibilitySettings = { [weak self] in
      self?.openAccessibilitySettings()
    }
  }

  private func closePickerAndReleaseTarget(notifyCancel: Bool) {
    picker.hide(notifyCancel: notifyCancel)
    releasePickerTarget()
  }

  private func releasePickerTarget() {
    if let target = pickerTarget {
      pickerTarget = nil
      pickerDisplays = []
      axBackend.releaseHandle(target.handle)
    }
  }

  // MARK: - HotKey Reconciliation

  private func reconcileHotKeys() {
    guard isEffectivelyActive, !isPausedForIgnoredApp else {
      hotKey.unregisterAllWindowLayout()
      clearRegistrationState()
      return
    }
    guard !isRecordingSuspended else {
      isPickerRegistered = false
      registeredActions.removeAll()
      return
    }

    // Picker registration.
    if store.settings.pickerEnabled {
      let result = hotKey.registerPicker(shortcut: store.settings.pickerShortcut) { [weak self] in
        self?.togglePicker()
      }
      isPickerRegistered = result.registered
      pickerError = result.error
    } else {
      hotKey.unregisterPicker()
      isPickerRegistered = false
      pickerError = nil
    }

    // Action bindings: unregister removed actions first, then register/update configured actions.
    let desired = store.settings.bindings
    for removed in registeredActions where desired[removed] == nil {
      hotKey.unregisterAction(removed)
      registeredActions.remove(removed)
      bindingErrors.removeValue(forKey: removed)
    }
    for action in WindowLayoutAction.allCases where desired[action] == nil {
      hotKey.unregisterAction(action)
      bindingErrors.removeValue(forKey: action)
    }

    var nextRegistered = Set<WindowLayoutAction>()
    var nextErrors: [WindowLayoutAction: String] = [:]
    for action in desired.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
      guard let shortcut = desired[action] else { continue }
      let result = hotKey.registerAction(action, shortcut: shortcut) { [weak self] in
        self?.handleActionHotKey(action)
      }
      if result.registered {
        nextRegistered.insert(action)
      } else if let error = result.error {
        nextErrors[action] = error
      }
    }
    registeredActions = nextRegistered
    bindingErrors = nextErrors
  }

  private func clearRegistrationState() {
    isPickerRegistered = false
    pickerError = nil
    registeredActions.removeAll()
    bindingErrors.removeAll()
  }

  // MARK: - Workspace & Display Topology Observers

  private func startObservingWorkspaceIfNeeded() {
    guard !isObservingWorkspace else { return }
    isObservingWorkspace = true
    let workspaceCenter = NSWorkspace.shared.notificationCenter
    workspaceObservers.append(
      workspaceCenter.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        let rawApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated {
          self?.handleFrontmostAppChanged(rawApp.map(SystemWindowLayoutAppProvider.mapApp))
        }
      }
    )
    workspaceObservers.append(
      workspaceCenter.addObserver(
        forName: NSWorkspace.didDeactivateApplicationNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        let rawApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated {
          self?.handleAppDeactivated(rawApp.map(SystemWindowLayoutAppProvider.mapApp))
        }
      }
    )
    workspaceObservers.append(
      workspaceCenter.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
          .processIdentifier
        MainActor.assumeIsolated {
          guard let pid else { return }
          self?.handleAppTerminated(pid: pid)
        }
      }
    )
    appObservers.append(
      NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.handleDisplayTopologyChanged()
        }
      }
    )
  }

  private func stopObservingWorkspace() {
    guard isObservingWorkspace else { return }
    isObservingWorkspace = false
    let workspaceCenter = NSWorkspace.shared.notificationCenter
    for token in workspaceObservers { workspaceCenter.removeObserver(token) }
    workspaceObservers.removeAll()
    for token in appObservers { NotificationCenter.default.removeObserver(token) }
    appObservers.removeAll()
  }

  func handleFrontmostAppChanged(_ app: WindowLayoutAppInfo?) {
    guard isEffectivelyActive else { return }
    updateIgnoredAppPauseState(frontmost: app)
    reconcileHotKeys()
  }

  func handleAppDeactivated(_ app: WindowLayoutAppInfo?) {
    guard isEffectivelyActive, let app, !app.isSelf, app.isRegularPolicy, !app.isTerminated else {
      return
    }
    lastExternalApp = app
    clearExternalSnapshot()
    guard !isIgnored(app), ensureTrustedForAction() else { return }
    deactivationSnapshotGeneration &+= 1
    let gen = deactivationSnapshotGeneration
    let displays = axBackend.readDisplays(reserveStageManagerStrip: store.settings.reserveStageManagerStrip)
    let menuBarTopY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
    let topologyGen = displayTopologyGeneration
    let ignored = Set(store.settings.ignoredBundleIdentifiers)
    let backend = axBackend
    Task { @MainActor [weak self] in
      let capture = await backend.captureTargetAsync(
        app: app,
        displayTopologyGeneration: topologyGen,
        presentationGeneration: gen,
        ignoredBundleIDs: ignored,
        menuBarTopY: menuBarTopY
      )
      // R2-M3: `didDeactivateApplicationNotification` arrives after deactivation, so macOS
      // does not guarantee W1 was frozen before enqueue. Only keep the snapshot if no newer
      // activation/deactivation/topology change superseded `gen` AND DevPilot is still frontmost.
      guard let self,
        self.isEffectivelyActive,
        self.deactivationSnapshotGeneration == gen,
        self.systemApps.frontmostApp()?.isSelf == true
      else {
        if case .captured(let stale) = capture { backend.releaseHandle(stale.handle) }
        return
      }
      if case .captured(let target) = capture {
        self.clearExternalSnapshot()
        self.lastExternalSnapshot = target
      }
    }
  }

  func handleAppTerminated(pid: Int32) {
    if lastExternalApp?.pid == pid { lastExternalApp = nil }
    if lastExternalSnapshot?.pid == pid { clearExternalSnapshot() }
    axBackend.handleProcessTerminated(pid: pid)
    cycleByWindow = cycleByWindow.filter { $0.key.process.pid != pid }
    knownHistoryKeys = knownHistoryKeys.filter { $0.process.pid != pid }
    history.prune(keeping: knownHistoryKeys)
  }

  func handleDisplayTopologyChanged() {
    displayTopologyGeneration &+= 1
    let nextTopology = displayTopologyGeneration
    currentDisplayTopologyGeneration = nextTopology
    topologyGenerationLock.withLock { $0 = nextTopology }
    cancelActiveOperation()
    clearExternalSnapshot()
    if picker.isVisible { closePickerAndReleaseTarget(notifyCancel: true) }
  }

  private func updateIgnoredAppPauseState(frontmost: WindowLayoutAppInfo?) {
    if let frontmost, !frontmost.isSelf {
      if lastExternalSnapshot?.pid != frontmost.pid {
        clearExternalSnapshot()
      }
      lastExternalApp = frontmost
      isPausedForIgnoredApp = isIgnored(frontmost)
    } else if let frontmost, frontmost.isSelf {
      // Keep previous pause state unchanged when DevPilot itself activates transiently.
      isPausedForIgnoredApp = lastExternalApp.map(isIgnored) ?? false
    } else {
      isPausedForIgnoredApp = false
    }
  }

  private func clearExternalSnapshot() {
    deactivationSnapshotGeneration &+= 1
    if let snapshot = lastExternalSnapshot {
      lastExternalSnapshot = nil
      axBackend.releaseHandle(snapshot.handle)
    }
  }

  // MARK: - Helpers

  private enum TargetResolution {
    case liveApp(WindowLayoutAppInfo)
    case snapshot(WindowLayoutCapturedTarget)
    case rejected(String, appName: String?)
  }

  private func resolveTargetForMenuOrPicker() -> TargetResolution {
    let front = systemApps.frontmostApp()
    if let front, !front.isSelf {
      guard front.isRegularPolicy, !front.isTerminated else {
        return .rejected("当前前台不是可调整的普通应用窗口。", appName: front.localizedName)
      }
      if isIgnored(front) {
        return .rejected("该应用已在忽略列表中。", appName: front.localizedName)
      }
      lastExternalApp = front
      return .liveApp(front)
    }
    // Only fall back to pre-activation snapshot when DevPilot itself is frontmost.
    guard front?.isSelf == true else {
      return .rejected("未找到可用的外部应用窗口。", appName: nil)
    }
    if let snapshot = lastExternalSnapshot,
      let refreshed = systemApps.app(for: snapshot.pid),
      !refreshed.isTerminated, !refreshed.isSelf, refreshed.isRegularPolicy
    {
      if isIgnored(refreshed) {
        return .rejected("该应用已在忽略列表中。", appName: refreshed.localizedName)
      }
      return .snapshot(snapshot)
    }
    if let lastExternalApp, isIgnored(lastExternalApp) {
      return .rejected("该应用已在忽略列表中。", appName: lastExternalApp.localizedName)
    }
    return .rejected("未找到可调整的外部应用窗口。", appName: lastExternalApp?.localizedName)
  }

  private func ensureTrustedForAction() -> Bool {
    guard isEffectivelyActive else {
      trustState = .disabledNotChecked
      return false
    }
    let trusted = axBackend.isAccessibilityTrusted(prompt: false)
    trustState = trusted ? .trusted : .untrusted
    return trusted
  }

  private func isIgnored(_ app: WindowLayoutAppInfo) -> Bool {
    guard let bundleID = app.bundleIdentifier else { return false }
    return store.settings.ignoredBundleIdentifiers.contains(bundleID)
  }

  private func cancelActiveOperation() {
    activeOperationID = nil
    activeCancellationToken?.cancel()
    activeCancellationToken = nil
    activeOperationTask?.cancel()
    activeOperationTask = nil
  }

  private func nextPresentationGeneration() -> UInt64 {
    presentationGeneration &+= 1
    return presentationGeneration
  }

  private func actionSummary(_ spec: WindowLayoutTargetSpec) -> String {
    switch spec {
    case .action(let action):
      "已应用：\(action.displayNameZH)"
    case .custom(let custom):
      "已应用自定义矩形（\(Int((custom.fraction * 100).rounded()))%）"
    }
  }
}
