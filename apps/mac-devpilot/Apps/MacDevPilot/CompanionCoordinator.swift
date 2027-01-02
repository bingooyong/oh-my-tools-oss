import AppKit
import Combine
import DevPilotCore
import SwiftUI

@MainActor
final class CompanionCoordinator: NSObject {
  typealias Model = CompanionSettingsModel

  struct Configuration: Codable {
    var schemaVersion = 1
    var enabled = false
    var latched = false
    var preferences = Model.Preferences()
    var shortcut = SmartBreakShortcut(
      keyCode: 47, command: true, shift: false, option: true, control: true)
    /// Missing in v1 payloads written before the independent conversation shortcut existed.
    var wakeShortcut: SmartBreakShortcut?
    var voiceShortcut: SmartBreakShortcut?

    func validate() throws {
      let p = preferences
      guard schemaVersion == 1, p.avatarForm.isSupported,
        p.wakePhrase.map({ Model.wakePhrases.contains($0) }) ?? true,
        p.recognitionLocale.map({ id in Model.recognitionLanguages.contains { $0.id == id } })
          ?? true,
        (p.speechVoiceID?.utf8.count ?? 0) <= 512,
        [96, 136, 180, 220].contains(p.avatarSize),
        [300, 450, 600].contains(p.jevTimeoutMilliseconds),
        [1, 3, 5, 15].contains(p.monthlyBudgetDollars), (1...3).contains(p.dailyCareLimit),
        (0..<1440).contains(p.quietStartMinutes), (0..<1440).contains(p.quietEndMinutes)
      else { throw CompanionStorageError.invalidInput }
      try shortcut.validate()
      try wakeShortcut?.validate()
      try voiceShortcut?.validate()
    }
  }

  static let defaultsKey = "devpilot.companion.v1"
  static let defaultWakeShortcut = SmartBreakShortcut(
    keyCode: 49, command: false, shift: false, option: true, control: true)
  static let defaultVoiceShortcut = SmartBreakShortcut(
    keyCode: 49, command: false, shift: true, option: true, control: true)
  let model = Model()
  let root: URL
  let commands: AlfredCommandCoordinator
  let registry: GlobalHotKeyRegistry
  let hotKey: any SmartBreakHotKeyControlling
  let wakeHotKey: any SmartBreakHotKeyControlling
  let voiceHotKey: any SmartBreakHotKeyControlling
  let smartBreak: SmartBreakController
  let defaults: UserDefaults
  var config = Configuration()
  var terminating = false
  var invalidConfiguration = false
  var generation = UUID()
  var session: CompanionSession?
  var database: CompanionMemoryStore?
  var persona: CompanionPersonaStore?
  var personaName: String? { didSet { dialogue.name = spokenName } }
  var schedules: CompanionScheduleStore?
  var avatar: CompanionAvatarController?
  let dialogue = CompanionDialogueState()
  var conversation: NSPanel?
  var dialogueTurn: Task<Void, Never>?
  var turnID = UUID()
  let voiceWarmup = CompanionVoiceWarmup()
  let allowModelWarmup: Bool
  let standbyIdleDelay: Duration
  var standby: (any CompanionVoiceSession)?
  var standbyFailed = false
  var standbyPaused = false
  var autoVoiceTimeout: Task<Void, Never>?
  var voice: (any CompanionVoiceSession)?
  var makeVoice: () -> any CompanionVoiceSession = { CompanionDuplexVoice() }
  var engine: DefaultCompanionDecisionEngine?
  var history: [String] = [] {
    didSet {
      if history.isEmpty {
        cloudHistory.removeAll()
        localTurns.removeAll()
      }
    }
  }
  var cloudHistory: [String] = []
  var weather = WeatherDialogue()
  // Never attach local model turns to a later gateway request, including after a retry.
  var localTurns: [String] = []
  var pendingWeatherQuestion: (text: String, localOnly: Bool)?
  var queryWeather: @Sendable (WeatherQuery) async throws -> String = {
    try await WeatherService.answer($0)
  }
  var gatewayUpdates: AnyCancellable?
  var onPresentationOwnershipChanged: ((Bool, String) -> Void)?
  var petMenuProvider: (() -> NSMenu)?
  var operation: Task<Void, Never>?
  var scheduler: Task<Void, Never>?
  var decision: Task<Void, Never>?
  var signals: AnyCancellable?
  var meeting = false
  var reminder: NSPanel?
  var hideReminder: Task<Void, Never>?
  var onPetActivity: ((Bool) -> Void)?
  var ownsWindow: ((NSWindow) -> Bool)?
  private var monitor: Any?
  private var lockObservers = [NSObjectProtocol]()
  private var workspaceObservers = [NSObjectProtocol]()
  private var locked = false
  private var sleeping = false
  private var displaySleeping = false
  private var inactiveSession = false
  private let screenLocked: () -> Bool
  private var recording: UUID?
  private enum RecordingTarget { case killSwitch, wake, voice }
  private var recordingTarget: RecordingTarget?
  private weak var lastWindow: NSWindow?
  private var escapeTime: TimeInterval?
  var activeCommand: UUID?
  var running: Bool {
    model.isEnabled && !model.isEmergencyStopLatched && !registry.isRecordingSuspended
      && session?.snapshot.stopped == false && hotKey.isRegistered
  }

  init(
    root: URL, commands: AlfredCommandCoordinator, registry: GlobalHotKeyRegistry,
    smartBreak: SmartBreakController, defaults: UserDefaults = .standard,
    allowModelWarmup: Bool = true, standbyIdleDelay: Duration = .seconds(20),
    screenLocked: @escaping () -> Bool = {
      (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool
        == true
    }
  ) {
    self.root = root
    self.commands = commands
    self.registry = registry
    hotKey = registry.makeCompanionAdapter()
    wakeHotKey = registry.makeCompanionWakeAdapter()
    voiceHotKey = registry.makeCompanionVoiceAdapter()
    self.smartBreak = smartBreak
    self.defaults = defaults
    self.screenLocked = screenLocked
    self.allowModelWarmup = allowModelWarmup
    self.standbyIdleDelay = standbyIdleDelay
    super.init()
    bindActions()
    bindConversation()
    gatewayUpdates = commands.$gatewaySettings.combineLatest(commands.$hasStoredGatewayKey)
      .sink { [weak self] settings, hasKey in
        guard let self else { return }
        let wasReady = model.gatewayModel != nil
        model.gatewayModel = hasKey ? Self.fireProfile(settings)?.modelID : nil
        cloudHistory.removeAll()
        if wasReady, model.preferences.usesGateway { closeConversation() }
      }
    model.onEnabledChanged = { [weak self] value in
      guard let self, !invalidConfiguration else { return }
      config.enabled = value
      persist()
      if value { enable() } else { shutdown() }
    }
    model.onEmergencyStop = { [weak self] in self?.emergencyStop() }
    model.onResumeAfterStop = { [weak self] in self?.resume() }
    model.onRecordKillSwitch = { [weak self] in self?.beginRecording(.killSwitch) }
    model.onRecordWakeShortcut = { [weak self] in self?.beginRecording(.wake) }
    model.onRecordVoiceShortcut = { [weak self] in self?.beginRecording(.voice) }
    model.onToggleMeeting = { [weak self] in
      guard let self, running else { return }
      meeting.toggle()
      refreshVisibility()
    }
  }

  func start() {
    guard let stored = defaults.object(forKey: Self.defaultsKey) else { return }
    do {
      guard let bytes = stored as? Data, bytes.count <= 8192 else {
        throw CompanionStorageError.invalidInput
      }
      let saved = try JSONDecoder().decode(Configuration.self, from: bytes)
      try saved.validate()
      config = saved
      model.preferences = saved.preferences
      model.killSwitchShortcut = saved.shortcut.displayTitle
      refreshWakeHotKeyStatus()
      if saved.enabled { enable() }
    } catch {
      invalidConfiguration = true
      model.feedback = "伴侣配置损坏或版本过高。已保留原始数据并保持关闭。"
    }
  }

  // Only aggregated counters survive restart. No request or credential is stored.
  private var usageMonth: Int {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
    return (parts.year ?? 0) * 100 + (parts.month ?? 0)
  }

  func refreshUsage() {
    let saved = defaults.dictionary(forKey: Self.defaultsKey + ".usage") ?? [:]
    guard saved["month"] as? Int == usageMonth else {
      model.usage = .init()
      return
    }
    func count(_ key: String) -> Int {
      min(1_000_000_000_000, max(0, saved[key] as? Int ?? 0))
    }
    let cost = saved["cost"] as? Double ?? 0
    model.usage = Model.Usage(
      estimatedInputTokens: count("input"),
      estimatedCostUSD: cost.isFinite && cost >= 0 ? cost : 0,
      privateSessionFallbacks: count("private"), secretFallbacks: count("secret"),
      timeoutFallbacks: count("timeout"), offlineFallbacks: count("offline"))
  }

  func saveUsage() {
    let u = model.usage
    let counts: [String: Any] = [
      "month": usageMonth, "input": u.estimatedInputTokens,
      "cost": u.estimatedCostUSD, "private": u.privateSessionFallbacks, "secret": u.secretFallbacks,
      "timeout": u.timeoutFallbacks, "offline": u.offlineFallbacks,
    ]
    defaults.set(counts, forKey: Self.defaultsKey + ".usage")
  }

  func persist() {
    guard !invalidConfiguration, let bytes = try? JSONEncoder().encode(config) else { return }
    defaults.set(bytes, forKey: Self.defaultsKey)
  }

  private func register(_ shortcut: SmartBreakShortcut) -> Bool {
    hotKey.register(shortcut: shortcut) { [weak self] in self?.emergencyStop() }
  }

  private func registerVoiceShortcut(_ shortcut: SmartBreakShortcut) -> Bool {
    voiceHotKey.register(shortcut: shortcut) { [weak self] in
      guard let self, running, model.storageReady, !suppressed(forReminder: false) else { return }
      // A repeated key event must never toggle capture or restart an active turn.
      if !model.voiceActive && model.canStartVoice {
        model.onVoiceEnabled?(true)
      } else {
        showConversation()
      }
    }
  }

  private func registerWakeShortcut() {
    guard model.isEnabled, !config.latched, !registry.isRecordingSuspended,
      hotKey.isRegistered
    else {
      refreshWakeHotKeyStatus()
      return
    }
    _ = wakeHotKey.register(shortcut: config.wakeShortcut ?? Self.defaultWakeShortcut) {
      [weak self] in self?.showConversation()
    }
    _ = registerVoiceShortcut(config.voiceShortcut ?? Self.defaultVoiceShortcut)
    refreshWakeHotKeyStatus()
  }

  /// Publishes live registry state without registering, persisting, or opening any resource.
  func refreshWakeHotKeyStatus() {
    model.wakeShortcut = (config.wakeShortcut ?? Self.defaultWakeShortcut).displayTitle
    model.voiceShortcut = (config.voiceShortcut ?? Self.defaultVoiceShortcut).displayTitle
    model.voiceShortcutRegistered = running && voiceHotKey.isRegistered
    model.voiceShortcutNotice =
      running && !voiceHotKey.isRegistered
      ? (voiceHotKey.registrationError ?? "语音键未注册，请更换组合键。") : nil
    model.isRecordingShortcut = registry.isRecordingSuspended
    model.wakeShortcutRegistered =
      model.isEnabled && !config.latched && wakeHotKey.isRegistered
    if !model.isEnabled {
      model.wakeShortcutNotice = "伴侣关闭时不注册唤起键。"
    } else if config.latched {
      model.wakeShortcutNotice = "已急停。确认恢复后才启用唤起键。"
    } else if registry.isRecordingSuspended {
      model.wakeShortcutNotice = "正在录制快捷键，唤起暂时停用。"
    } else if let error = wakeHotKey.registrationError {
      model.wakeShortcutNotice = error + " 仍可从菜单栏打开对话。"
    } else {
      model.wakeShortcutNotice =
        wakeHotKey.isRegistered ? nil : "唤起快捷键未注册。仍可从菜单栏打开对话。"
    }
  }

  private func enable() {
    guard !model.isEnabled, operation == nil, activeCommand == nil else { return }
    model.isEnabled = true
    refreshUsage()
    model.physicalMemoryGB = Int(ProcessInfo.processInfo.physicalMemory >> 30)
    do {
      let session = try CompanionSession(directory: root)
      self.session = session
      if config.latched || session.snapshot.stopped {
        emergencyStop()
      } else {
        try activate()
      }
    } catch { storageFailure() }
  }

  private func resume() {
    guard config.enabled, model.isEmergencyStopLatched, model.canResumeAfterStop,
      !registry.isRecordingSuspended
    else { return }
    do {
      if session == nil { session = try CompanionSession(directory: root) }
      try activate()
    } catch { storageFailure() }
  }

  private func activate() throws {
    guard !registry.isRecordingSuspended, register(config.shortcut) else {
      emergencyStop()
      model.feedback = "急停快捷键不可用。请先解决快捷键冲突，再确认恢复。"
      return
    }
    try session?.setStopped(false)
    config.latched = false
    persist()
    model.isEmergencyStopLatched = false
    model.canResumeAfterStop = false
    model.feedback = nil
    model.status = .running
    registerWakeShortcut()
    installMonitor()
    let persona = CompanionPersonaStore(root: root)
    let schedules = CompanionScheduleStore(url: root.appendingPathComponent("schedules.json"))
    self.persona = persona
    self.schedules = schedules
    let dbURL = root.appendingPathComponent("state/companion-memory.db")
    perform { owner in
      do {
        let docs = try await persona.documents()
        if docs.isEmpty {
          try await persona.activate(owner.currentPersona)
        } else {
          guard docs.count == CompanionPersonaDocument.allCases.count else {
            throw CompanionPersonaError.corruptStorage
          }
          _ = try await persona.projection()
        }
        try Task.checkCancellation()
        let store = try await Task.detached(priority: .utility) {
          try CompanionMemoryStore(url: dbURL)
        }.value
        if Task.isCancelled {
          await store.close()
          return
        }
        owner.database = store
        try await owner.refreshMemory()
        try Task.checkCancellation()
        owner.personaName = try await persona.displayName()
        try Task.checkCancellation()
        owner.model.storageReady = true
        owner.model.storageNotice = "本机存储已就绪，仅保存手动添加的记忆。"
        await owner.refreshJobs(discardPast: true)
        try Task.checkCancellation()
        owner.startPresentation()
      } catch {
        if !Task.isCancelled { owner.storageFailure() }
      }
    }
  }

  func perform(_ action: @escaping @MainActor (CompanionCoordinator) async throws -> Void) {
    guard running, operation == nil, activeCommand == nil else { return }
    model.isBusy = true
    model.allTasksStopped = false
    model.feedback = nil
    let epoch = generation
    operation = Task { [weak self] in
      guard let self, generation == epoch else { return }
      defer {
        if generation == epoch {
          operation = nil
          model.isBusy = false
          model.allTasksStopped = true
          updateSession()
        }
      }
      do { try await action(self) } catch {
        guard generation == epoch else { return }
        model.feedback = "操作未完成，请检查输入与本机存储。"
      }
    }
  }

  private func storageFailure() {
    emergencyStop()
    model.feedback = "本机存储无法安全打开。已停止伴侣，请检查目录权限与数据版本。"
  }

  func updateSession() {
    model.sessionIsLocalOnly = session?.snapshot.tainted != false
    model.sessionSummary =
      model.sessionIsLocalOnly
      ? "Jev 分类已暂停。新建干净会话可恢复已授权的分类。"
      : "Jev 分类只接收当前明确提交的问题。"
    if session?.snapshot.stopped == true, running == false, model.isEnabled, !config.latched {
      storageFailure()
    }
  }

  private func startPresentation() {
    let avatar = CompanionAvatarController()
    avatar.onActivate = { [weak self] in self?.showConversation() }
    avatar.onSuspend = { [weak self] in
      self?.stopStandby()
      self?.closeConversation(resumeStandby: false)
    }
    avatar.onPetActivity = { [weak self] active in self?.onPetActivity?(active) }
    avatar.onPresentationOwnershipChanged = { [weak self] active, form in
      self?.onPresentationOwnershipChanged?(active, form)
    }
    avatar.petMenuProvider = { [weak self] in self?.petMenuProvider?() ?? NSMenu() }
    avatar.onOpenPetSettings = { [weak self] in self?.model.onOpenPetSettings?() }
    self.avatar = avatar
    configureAvatar()
    signals = smartBreak.$latestSystemSignals.combineLatest(smartBreak.$snapshot)
      .sink { [weak self] _, _ in
        Task { @MainActor [weak self] in self?.refreshVisibility() }
      }
    let epoch = generation
    commands.onCompanionCommand = { [weak self] input in
      guard let self, generation == epoch else { return "伴侣已停止。" }
      return await command(input)
    }
    resetScheduler()
  }

  func configureAvatar() {
    let p = config.preferences
    let packs = commands.petCatalogProvider?() ?? []
    model.pets = packs.map { Model.PetOption(id: $0.id, name: $0.name) }
    model.selectedPetID = packs.first(where: { $0.isActive })?.id ?? ""
    avatar?.configure(
      form: p.avatarForm.rawValue, size: Double(p.avatarSize),
      alwaysOnTop: p.alwaysOnTop, clickThrough: p.clickThrough,
      autoHideAtEdge: p.autoHideAtEdge, subtitles: p.subtitleOverlay,
      maidStyle: p.maidStyle ?? .studio)
    refreshVisibility()
  }

  func suppressed(forReminder: Bool) -> Bool {
    let s = smartBreak.latestSystemSignals
    guard running, !meeting, !locked, !sleeping, !displaySleeping, !inactiveSession,
      !s.systemSleeping, s.sessionActive, !s.presentationBlocked,
      smartBreak.snapshot.pause?.meetingMode != true, s.cameraInUse != true,
      s.displayMirroring != true,
      !NSScreen.screens.contains(where: {
        guard let n = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return false }
        return CGDisplayIsInMirrorSet(n.uint32Value) != 0
      })
    else { return true }
    if (forReminder || config.preferences.hideInFullscreen)
      && (s.fullScreen == true || NSApp.currentSystemPresentationOptions.contains(.fullScreen))
    {
      return true
    }
    if forReminder {
      let power = IOKitPowerMonitor().currentStatus()
      return ProcessInfo.processInfo.isLowPowerModeEnabled
        || (power.isOnBattery && (power.batteryPercent ?? 0) <= 20)
    }
    return false
  }

  func refreshVisibility() {
    guard model.isEnabled, !config.latched else { return }
    let hidden = suppressed(forReminder: false)
    if hidden {
      stopStandby()
      voiceWarmup.reset()
      closeConversation(resumeStandby: false)
    }
    avatar?.setSuppressed(hidden)
    model.status = hidden ? .muted : .running
    model.meetingMode = meeting
    if !hidden { refreshVoiceStandby() }
    if hidden || (reminder != nil && suppressed(forReminder: true)) { dismissReminder() }
  }

  func emergencyStop() {
    guard model.isEnabled else { return }
    config.latched = true
    model.isEmergencyStopLatched = true
    model.canResumeAfterStop = false
    persist()
    stopWork()
    model.status = .emergencyStopped
    model.canResumeAfterStop =
      !registry.isRecordingSuspended && operation == nil && activeCommand == nil
  }

  private func stopWork() {
    generation = UUID()
    stopStandby()
    voiceWarmup.reset()
    standbyFailed = false
    wakeHotKey.unregister()
    voiceHotKey.unregister()
    refreshWakeHotKeyStatus()
    closeConversation(resumeStandby: false)
    decision?.cancel()
    decision = nil
    scheduler?.cancel()
    scheduler = nil
    operation?.cancel()
    commands.onCompanionCommand = nil
    commands.clearCompanionReply()
    engine = nil
    if config.latched { try? session?.setStopped(true) } else { try? session?.revoke() }
    signals = nil
    avatar?.shutdown()
    avatar = nil
    dismissReminder()
    clearCloudState()
    history.removeAll()
    model.isBusy = false
    model.allTasksStopped = true
    model.memoryItems = []
    model.jobs = []
    model.storageReady = false
    model.storageNotice = "启用后由本机加载。"
    persona = nil
    personaName = nil
    schedules = nil
    let pending = operation
    let store = database
    database = nil
    if store != nil || pending != nil {
      let epoch = generation
      operation = Task { [weak self] in
        await pending?.value
        await store?.close()
        guard let self, epoch == generation else { return }
        operation = nil
        didDrain()
      }
    }
  }

  func didDrain() {
    guard operation == nil, activeCommand == nil else { return }
    model.allTasksStopped = true
    model.canResumeAfterStop = config.latched && !registry.isRecordingSuspended
    if config.enabled && !model.isEnabled && !terminating { enable() }
  }

  func shutdown() {
    terminating = config.enabled
    let wasEnabled = model.isEnabled
    model.isEnabled = false
    if wasEnabled { stopWork() }
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    NotificationCenter.default.removeObserver(self)
    for observer in lockObservers {
      DistributedNotificationCenter.default().removeObserver(observer)
    }
    for observer in workspaceObservers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    lockObservers.removeAll()
    workspaceObservers.removeAll()
    hotKey.unregister()
    wakeHotKey.unregister()
    voiceHotKey.unregister()
    recordingTarget = nil
    if let recording {
      self.recording = nil
      registry.endRecordingLease(recording)
    }
    session = nil
    model.isEmergencyStopLatched = false
    model.status = .stopped
    meeting = false
    refreshWakeHotKeyStatus()
  }

  private func installMonitor() {
    guard monitor == nil else { return }
    locked = screenLocked()
    sleeping = false
    displaySleeping = false
    inactiveSession = false
    for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
      lockObservers.append(
        DistributedNotificationCenter.default().addObserver(
          forName: Notification.Name(name), object: nil, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self else { return }
            self.locked = name == "com.apple.screenIsLocked" || self.screenLocked()
            self.refreshVisibility()
          }
        })
    }
    for name in [
      NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
      NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      workspaceObservers.append(
        NSWorkspace.shared.notificationCenter.addObserver(
          forName: name, object: nil, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self else { return }
            switch name {
            case NSWorkspace.willSleepNotification: self.sleeping = true
            case NSWorkspace.didWakeNotification: self.sleeping = false
            case NSWorkspace.screensDidSleepNotification: self.displaySleeping = true
            case NSWorkspace.screensDidWakeNotification: self.displaySleeping = false
            case NSWorkspace.sessionDidResignActiveNotification: self.inactiveSession = true
            default: self.inactiveSession = false
            }
            self.locked = self.screenLocked()
            self.refreshVisibility()
          }
        })
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(lostFocus),
      name: NSWindow.didResignKeyNotification, object: nil)
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard Thread.isMainThread else { return event }
      let consumed = MainActor.assumeIsolated { self?.handleKey(event) == true }
      return consumed ? nil : event
    }
  }

  @objc private func lostFocus() {
    escapeTime = nil
    if recording != nil { finishRecording(nil) }
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    guard let window = event.window, window.isKeyWindow,
      window === conversation || ownsWindow?(window) == true
    else {
      return false
    }
    if recording != nil {
      if !event.isARepeat { finishRecording(event.keyCode == 53 ? nil : event) }
      return true
    }
    guard running, !event.isARepeat, event.keyCode == 53,
      event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
    else {
      escapeTime = nil
      return false
    }
    defer { lastWindow = window }
    if let escapeTime, lastWindow === window, (0...1.5).contains(event.timestamp - escapeTime) {
      self.escapeTime = nil
      emergencyStop()
      return true
    }
    escapeTime = event.timestamp
    return false
  }

  func recordingChanged(_ suspended: Bool) {
    refreshWakeHotKeyStatus()
    guard model.isEnabled else { return }
    escapeTime = nil
    if suspended {
      scheduler?.cancel()
      scheduler = nil
      if activeCommand != nil || operation != nil { emergencyStop() }
      refreshVisibility()
    } else if !hotKey.isRegistered || hotKey.registrationError != nil {
      emergencyStop()
    } else if config.latched {
      didDrain()
    } else {
      refreshVisibility()
      resetScheduler()
    }
  }

  private func beginRecording(_ target: RecordingTarget) {
    guard running, model.allTasksStopped, recording == nil else { return }
    recordingTarget = target
    recording = registry.beginRecordingLease(owner: "companion")
    let name =
      switch target {
      case .killSwitch: "急停"
      case .wake: "唤起"
      case .voice: "语音"
      }
    model.feedback = "请按下新的\(name)组合键，按 Esc 取消。"
  }

  private func finishRecording(_ event: NSEvent?) {
    guard let token = recording, let target = recordingTarget else { return }
    recording = nil
    recordingTarget = nil
    registry.endRecordingLease(token)
    model.feedback = nil
    guard let event, running else { return }
    let flags = event.modifierFlags
    let shortcut = SmartBreakShortcut(
      keyCode: event.keyCode, command: flags.contains(.command),
      shift: flags.contains(.shift), option: flags.contains(.option),
      control: flags.contains(.control))
    let registered =
      switch target {
      case .killSwitch: register(shortcut)
      case .wake:
        wakeHotKey.register(shortcut: shortcut) { [weak self] in self?.showConversation() }
      case .voice: registerVoiceShortcut(shortcut)
      }
    guard registered else {
      model.feedback = "组合键无效或已占用，保留原快捷键。"
      if !hotKey.isRegistered { emergencyStop() }
      refreshWakeHotKeyStatus()
      return
    }
    if target == .killSwitch {
      config.shortcut = shortcut
      model.killSwitchShortcut = shortcut.displayTitle
      registerWakeShortcut()
    } else {
      if target == .voice {
        config.voiceShortcut = shortcut
      } else {
        config.wakeShortcut = shortcut
      }
      refreshWakeHotKeyStatus()
    }
    persist()
  }
}

struct CompanionMenuBar: View {
  @ObservedObject var model: CompanionSettingsModel
  var show: () -> Void
  var body: some View {
    if model.isEnabled {
      HStack {
        Button(action: show) {
          Label(
            model.standbyListening ? "伴侣 · 待唤醒" : "伴侣 · " + model.effectiveStatus.title,
            systemImage: model.standbyListening ? "mic.fill" : model.effectiveStatus.symbol)
        }
        .accessibilityIdentifier("devpilot.companion.menu.open")
        Spacer()
        Button(model.voiceActive ? "结束语音" : "对话") {
          if model.voiceActive { model.onVoiceEnabled?(false) } else { model.onOpenConversation?() }
        }
        .disabled(!model.voiceActive && !model.canOpenDialogue)
        .accessibilityIdentifier("devpilot.companion.menu.chat")
        Button(model.meetingMode ? "结束会议" : "会议模式") { model.onToggleMeeting?() }
          .disabled(!model.canEdit)
          .accessibilityIdentifier("devpilot.companion.menu.meeting")
        Button("立即急停") { model.requestEmergencyStop() }
          .accessibilityIdentifier("devpilot.companion.menu.stop")
      }.buttonStyle(DevPilotButtonStyle()).padding(.horizontal, 18)
    }
  }
}
