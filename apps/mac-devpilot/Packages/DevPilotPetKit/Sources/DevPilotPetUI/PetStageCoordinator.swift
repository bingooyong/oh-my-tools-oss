import AppKit
import Combine
import DevPilotPetCore
import SwiftUI

/// Main-actor coordinator owning the standalone desktop pet lifecycle:
/// - Zero windows/tasks/watchers when disabled with no explicit transient host presentation.
/// - Single bounded low-frequency frame-stepping `Task` ONLY while visible and `targetFPS > 0`.
/// - Purely navigation-driven interaction through `navigationDelegate`.
@MainActor
public final class PetStageCoordinator: ObservableObject {
  @Published public private(set) var state: PetState
  @Published public private(set) var preferences: PetPreferences
  @Published public private(set) var availablePacks: [PetPack]
  @Published public private(set) var activePack: PetPack?
  @Published public private(set) var preferencesStorageStatus: PetPreferencesStorageStatus
  @Published public private(set) var lastImportError: String?

  public weak var navigationDelegate: PetNavigationDelegate?
  public private(set) var isPanelCreated: Bool = false
  public private(set) var isAnimationTaskRunning: Bool = false
  public private(set) var isRadarWatcherRunning: Bool = false
  public private(set) var panelFrame: NSRect?
  public var panelController: PetPanelController? { panel }
  public var onOpenCompanion: (() -> Void)? {
    didSet { panel?.stageView.onOpenCompanion = onOpenCompanion }
  }

  /// Host display ownership is transient. It must never rewrite the independent pet switch.
  public private(set) var companionOwnsPresentation = false
  public private(set) var companionUsesPet = false
  private var companionSuppressed = false
  private var sharedMenuView: PetStageView?

  private var runtimePreferences: PetPreferences {
    var next = preferences
    next.enabled = preferences.enabled || companionUsesPet
    return next
  }

  private var presentationIsHidden: Bool {
    state.shouldHidePanel
      || (companionOwnsPresentation && (!companionUsesPet || companionSuppressed))
  }

  private let store: PetPreferencesStore
  private var repository: PetPackRepository
  private let importer: PetPackImporter
  private let radarDirectory: URL
  private let clock: () -> Date
  private var panel: PetPanelController?
  private var watcher: PetRadarFileWatcher?
  private var animationTask: Task<Void, Never>?
  private var animationGeneration: UInt64 = 0
  /// Quiet idle settles to a static 0 fps frame after a short breathing window so the pet does not
  /// continuously wake `WindowServer` when untouched; edge-peek waves warmly for 4s then settles.
  public static let idleAnimationBurstSeconds: TimeInterval = 15.0
  public static let edgePeekWaveBurstSeconds: TimeInterval = 4.0

  private var loadedPackID: String?
  private var animationStepIndex: Int = 0
  private var wasCollapsedMiniEdgePeek: Bool = false
  private var edgePeekWaveUntil: Date?
  private var idleAnimateUntil: Date?
  private var lastTrackedPhase: PetPhase = .disabled
  private var terminated: Bool = false

  /// True while the pet is tucked on the screen edge in Mini peek mode (showing the waving `edgePeek` sprite).
  public var isCollapsedMiniEdgePeek: Bool {
    runtimePreferences.enabled
      && preferences.miniEdgePeek
      && !state.isHovered
      && state.phase != .needsApproval
      && !state.shouldHidePanel
  }

  public init(
    store: PetPreferencesStore = PetPreferencesStore(),
    repository: PetPackRepository = PetPackRepository(),
    importer: PetPackImporter = PetPackImporter(),
    radarDirectory: URL = PetRadarFileWatcher.defaultDirectory(),
    clock: @escaping () -> Date = Date.init
  ) {
    self.store = store
    self.repository = repository
    self.importer = importer
    self.radarDirectory = radarDirectory
    self.clock = clock
    let initialPrefs = store.preferences
    self.preferences = initialPrefs
    self.preferencesStorageStatus = store.storageStatus
    self.availablePacks = repository.all
    self.activePack = repository.resolve(selectedPackID: initialPrefs.selectedPackID)
    self.state = PetState(
      phase: initialPrefs.enabled ? .idle : .disabled,
      now: clock(),
      isMuted: initialPrefs.muted
    )
    if initialPrefs.enabled {
      startIfNeeded()
    }
  }

  public func start() {
    guard !terminated else { return }
    if runtimePreferences.enabled {
      startIfNeeded()
    }
  }

  /// Reuses this exact stage for pixelPet and yields the desktop to every other host form.
  /// Signals and the opted-in radar remain active while an enabled independent pet is hidden.
  public func setCompanionPresentation(enabled: Bool, form: String, suppressed: Bool = false) {
    guard !terminated else { return }
    let usesPet = enabled && form == "pixelPet"
    guard
      companionOwnsPresentation != enabled || companionUsesPet != usesPet
        || companionSuppressed != suppressed
    else { return }
    companionOwnsPresentation = enabled
    companionUsesPet = usesPet
    companionSuppressed = suppressed
    let now = clock()
    state = PetReducer.reduce(
      state: state, signal: .tick(now: now), at: now, preferences: runtimePreferences)
    syncRuntime()
  }

  public func makeContextMenu() -> NSMenu {
    let view: PetStageView
    if let sharedMenuView {
      view = sharedMenuView
    } else {
      view = PetStageView(frame: .zero)
      view.actions = makePanelActions()
      sharedMenuView = view
    }
    view.isMutedForMenu = preferences.muted
    view.isMiniEdgePeekForMenu = preferences.miniEdgePeek
    view.autoHideAtEdgeForDrag = preferences.autoHideAtEdge
    // The host already exposes its companion entry outside this submenu.
    view.onOpenCompanion = nil
    return view.makeContextMenu()
  }

  public func send(_ signal: PetSignal, at timestamp: Date? = nil) {
    guard !terminated else { return }
    let now = timestamp ?? clock()
    if case .userInteraction = signal {
      idleAnimateUntil = now.addingTimeInterval(Self.idleAnimationBurstSeconds)
    }
    state = PetReducer.reduce(
      state: state, signal: signal, at: now, preferences: runtimePreferences)
    syncRuntime()
  }

  public func setPreferences(_ next: PetPreferences) {
    guard !terminated else { return }
    let normalized = next.normalized()
    do {
      try store.save(normalized)
      preferences = store.preferences
      preferencesStorageStatus = store.storageStatus
    } catch {
      preferencesStorageStatus = store.storageStatus
      return
    }
    activePack = repository.resolve(selectedPackID: preferences.selectedPackID)
    let now = clock()
    state = PetReducer.reduce(
      state: state, signal: .tick(now: now), at: now, preferences: runtimePreferences)
    syncRuntime()
  }

  public func resetPreferences() {
    store.reset()
    preferences = store.preferences
    preferencesStorageStatus = store.storageStatus
    activePack = repository.resolve(selectedPackID: preferences.selectedPackID)
    state = PetState(phase: .disabled, now: clock(), isMuted: false)
    teardownRuntime()
    send(.tick(now: clock()))
  }

  public func reloadPacks() {
    repository = PetPackRepository(
      builtIn: repository.builtIn,
      imported: importer.listImportedPacks()
    )
    availablePacks = repository.all
    activePack = repository.resolve(selectedPackID: preferences.selectedPackID)
    loadedPackID = nil
    syncRuntime()
  }

  public func installedPackDigest(id: String) -> String? {
    importer.installedPackDigest(id: id)
  }

  @discardableResult
  public func importPack(
    from sourceDirectory: URL,
    allowReplace: Bool = false,
    expectedExistingDigest: String? = nil
  ) -> Bool {
    do {
      let imported = try importer.importPack(
        from: sourceDirectory,
        allowReplace: allowReplace,
        expectedExistingDigest: expectedExistingDigest
      )
      lastImportError = nil
      reloadPacks()
      var updated = preferences
      updated.selectedPackID = imported.id
      setPreferences(updated)
      return true
    } catch {
      lastImportError = describeImportError(error)
      return false
    }
  }

  @discardableResult
  public func importTranscodedPack(
    _ transcoded: TranscodedPetPack,
    allowReplace: Bool = false,
    expectedExistingDigest: String? = nil,
    activate: Bool = true
  ) -> Bool {
    do {
      let imported = try importer.importTranscodedPack(
        transcoded,
        allowReplace: allowReplace,
        expectedExistingDigest: expectedExistingDigest
      )
      lastImportError = nil
      reloadPacks()
      if activate {
        var updated = preferences
        updated.selectedPackID = imported.id
        setPreferences(updated)
      }
      return true
    } catch {
      lastImportError = describeImportError(error)
      return false
    }
  }

  public func scanLocalCodexPets(
    in directory: URL = PetPackImporter.defaultCodexPetsDirectory()
  ) -> [DiscoveredLocalCodexPet] {
    importer.scanLocalCodexPets(in: directory)
  }

  @discardableResult
  public func importLocalCodexPet(
    folderName: String,
    from directory: URL = PetPackImporter.defaultCodexPetsDirectory(),
    allowReplace: Bool = false,
    expectedExistingDigest: String? = nil,
    activate: Bool = true
  ) -> Bool {
    do {
      let imported = try importer.importLocalCodexPet(
        folderName: folderName,
        from: directory,
        allowReplace: allowReplace,
        expectedExistingDigest: expectedExistingDigest
      )
      lastImportError = nil
      reloadPacks()
      if activate {
        var updated = preferences
        updated.selectedPackID = imported.id
        setPreferences(updated)
      }
      return true
    } catch {
      lastImportError = describeImportError(error)
      return false
    }
  }

  @discardableResult
  public func removeImportedPack(id: String) -> Bool {
    guard let pack = availablePacks.first(where: { $0.id == id }), !pack.isBuiltIn else {
      return false
    }
    do {
      try importer.removeImportedPack(id: id)
      reloadPacks()
      if preferences.selectedPackID == id {
        var updated = preferences
        updated.selectedPackID = PetPreferences.defaultPackID
        setPreferences(updated)
      }
      return true
    } catch {
      lastImportError = "移除皮肤包失败"
      return false
    }
  }

  public func shutdown() {
    terminated = true
    companionOwnsPresentation = false
    companionUsesPet = false
    sharedMenuView = nil
    teardownRuntime()
  }

  private func startIfNeeded() {
    guard !terminated, runtimePreferences.enabled else { return }
    if panel == nil {
      let created = PetPanelController()
      created.stageView.actions = makePanelActions()
      panel = created
      isPanelCreated = true
      loadedPackID = nil
    }
    syncRadarWatcher()
    syncRuntime()
  }

  private func makePanelActions() -> PetPanelActions {
    PetPanelActions(
      onTap: { [weak self] in self?.handleTap() },
      onHoverChanged: { [weak self] hovering in
        self?.send(.userInteraction(kind: .hovered(hovering)))
      },
      onDragFinished: { [weak self] corner, origin, autoMiniEdgePeek in
        guard let self else { return }
        var updated = self.preferences
        updated.anchorCorner = corner
        updated.customOrigin = origin
        if let autoMiniEdgePeek {
          updated.miniEdgePeek = autoMiniEdgePeek
        }
        self.setPreferences(updated)
      },
      onToggleMute: { [weak self] in
        guard let self else { return }
        var updated = self.preferences
        updated.muted.toggle()
        self.setPreferences(updated)
      },
      onToggleMiniEdgePeek: { [weak self] in
        guard let self else { return }
        var updated = self.preferences
        updated.miniEdgePeek.toggle()
        self.setPreferences(updated)
      },
      onToggleAutoHideAtEdge: { [weak self] in
        guard let self else { return }
        var updated = self.preferences
        updated.autoHideAtEdge.toggle()
        self.setPreferences(updated)
      },
      onPresentationHide: { [weak self] in
        guard let self else { return }
        let until = self.clock().addingTimeInterval(30 * 60)
        self.send(.userInteraction(kind: .presentationHide(until: until)))
      },
      onOpenSettings: { [weak self] in
        self?.navigationDelegate?.petDidRequestOpenSettings()
      },
      onDisablePet: { [weak self] in
        guard let self else { return }
        var updated = self.preferences
        updated.enabled = false
        self.setPreferences(updated)
      }
    )
  }

  private func teardownRuntime() {
    stopAnimation()
    watcher?.stop()
    watcher = nil
    isRadarWatcherRunning = false
    panel?.closeAll()
    panel = nil
    isPanelCreated = false
    loadedPackID = nil
    panelFrame = nil
  }

  private func syncRadarWatcher() {
    if runtimePreferences.enabled && preferences.radarBridgeEnabled {
      if watcher == nil {
        let newWatcher = PetRadarFileWatcher(directory: radarDirectory) { [weak self] snapshot in
          Task { @MainActor [weak self] in
            self?.send(.radarUpdated(snapshot))
          }
        }
        newWatcher.start()
        watcher = newWatcher
        isRadarWatcherRunning = newWatcher.isRunning
      }
    } else {
      watcher?.stop()
      watcher = nil
      isRadarWatcherRunning = false
    }
  }

  private func syncRuntime() {
    guard runtimePreferences.enabled else {
      teardownRuntime()
      return
    }
    if panel == nil {
      startIfNeeded()
      return
    }
    syncRadarWatcher()
    guard let panel else { return }
    panel.stageView.onOpenCompanion = onOpenCompanion

    // Do this before apply: apply can present a bubble as well as update the sprite.
    guard !presentationIsHidden else {
      stopAnimation()
      wasCollapsedMiniEdgePeek = false
      edgePeekWaveUntil = nil
      panel.hideBubble()
      panel.orderOut(nil)
      panel.stageView.spriteLayer.releaseImage()
      loadedPackID = nil
      panelFrame = panel.frame
      return
    }

    if let pack = activePack, loadedPackID != pack.id || !panel.stageView.spriteLayer.hasLoadedImage
    {
      panel.stageView.spriteLayer.configureRendering(forCellSize: pack.manifest.sourceSize)
      if panel.stageView.spriteLayer.loadSpritesheet(from: pack.spritesheetURL) {
        loadedPackID = pack.id
        let now = clock()
        idleAnimateUntil = now.addingTimeInterval(Self.idleAnimationBurstSeconds)
        if isCollapsedMiniEdgePeek {
          edgePeekWaveUntil = now.addingTimeInterval(Self.edgePeekWaveBurstSeconds)
        }
      }
    }

    let now = clock()
    if state.phase != lastTrackedPhase {
      lastTrackedPhase = state.phase
      if state.phase == .idle {
        idleAnimateUntil = now.addingTimeInterval(Self.idleAnimationBurstSeconds)
      }
      if isCollapsedMiniEdgePeek {
        edgePeekWaveUntil = now.addingTimeInterval(Self.edgePeekWaveBurstSeconds)
      }
    }

    panel.apply(preferences: runtimePreferences, pack: activePack, state: state)

    let collapsedPeek = isCollapsedMiniEdgePeek
    if collapsedPeek != wasCollapsedMiniEdgePeek {
      wasCollapsedMiniEdgePeek = collapsedPeek
      animationStepIndex = 0
      if collapsedPeek {
        edgePeekWaveUntil = now.addingTimeInterval(Self.edgePeekWaveBurstSeconds)
      } else {
        edgePeekWaveUntil = nil
        idleAnimateUntil = now.addingTimeInterval(Self.idleAnimationBurstSeconds)
      }
    }
    panel.stageView.spriteLayer.setHorizontalFlip(
      collapsedPeek && !preferences.anchorCorner.isRightEdge)
    applyFrame(step: animationStepIndex)
    panel.orderFrontRegardless()
    let fps = effectiveAnimationFPS()
    let frameCount = activeAnimationState()?.frames.count ?? 0
    if fps > 0, frameCount > 1 {
      startAnimation()
    } else {
      stopAnimation()
    }
    panelFrame = panel.frame
  }

  private func activeAnimationState() -> PetPackState? {
    guard let pack = activePack else { return nil }
    return isCollapsedMiniEdgePeek ? pack.edgePeekAnimation() : pack.animation(for: state.phase)
  }

  private func effectiveAnimationFPS() -> Int {
    guard runtimePreferences.enabled, !preferences.reducedMotion, !presentationIsHidden else {
      return 0
    }
    if state.phase == .disabled || state.phase == .sleeping || state.phase == .resting { return 0 }
    let now = clock()
    if isCollapsedMiniEdgePeek {
      // Wave warmly during the burst window, then settle on a static peeking frame (0 fps).
      if let until = edgePeekWaveUntil, now < until {
        let packFPS = activePack?.edgePeekAnimation().fps ?? 3
        return max(2, min(6, packFPS > 0 ? packFPS : 3))
      }
      return 0
    }
    if state.phase == .idle && !state.isHovered {
      if let until = idleAnimateUntil, now < until {
        return state.targetFPS
      }
      return 0
    }
    return state.targetFPS
  }

  private func handleTap() {
    let target = state.navigationTarget
    let externalBundleID = state.externalAgentBundleID
    send(.userInteraction(kind: .tapped))
    navigationDelegate?.petDidRequestNavigation(to: target, externalBundleID: externalBundleID)
  }

  private func applyFrame(step: Int) {
    guard let panel, let pack = activePack, let anim = activeAnimationState() else { return }
    guard !anim.frames.isEmpty else { return }
    let frameIndex = anim.frames[step % anim.frames.count]
    let atlas = pack.atlasFrame(forIndex: frameIndex)
    panel.stageView.spriteLayer.setFrame(atlas)
  }

  private func startAnimation() {
    guard animationTask == nil else { return }
    animationGeneration &+= 1
    let token = animationGeneration
    isAnimationTaskRunning = true
    animationTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.animationGeneration == token else { break }
        let fps = self.effectiveAnimationFPS()
        let hidden = self.presentationIsHidden || !self.runtimePreferences.enabled
        if hidden || fps <= 0 {
          if !hidden {
            self.animationStepIndex = 0
            self.applyFrame(step: 0)
          }
          break
        }
        let intervalMs = max(80, Int(1000 / max(1, min(12, fps))))
        try? await Task.sleep(for: .milliseconds(intervalMs))
        if Task.isCancelled { break }
        guard self.animationGeneration == token else { break }
        self.animationStepIndex &+= 1
        self.applyFrame(step: self.animationStepIndex)
      }
      if let self, self.animationGeneration == token {
        self.animationTask = nil
        self.isAnimationTaskRunning = false
      }
    }
  }

  private func stopAnimation() {
    animationGeneration &+= 1
    animationTask?.cancel()
    animationTask = nil
    isAnimationTaskRunning = false
    animationStepIndex = 0
  }

  private func describeImportError(_ error: Error) -> String {
    if let importErr = error as? PetPackImportError {
      switch importErr {
      case .builtInIDCollision: return "拒绝导入：包 ID 与内置角色冲突"
      case .packAlreadyExists: return "该宠物已安装，如需覆盖请使用“重新安装”"
      case .replaceDigestMismatch: return "覆盖校验失败：现有包摘要不匹配"
      case .codexSourceUnsafe: return "拒绝导入：Codex 宠物目录包含不安全路径或符号链接"
      case .codexManifestInvalid: return "拒绝导入：Codex pet.json 格式不合法"
      case .unsafeDestination: return "拒绝导入：目标安装目录权限或链接状态不安全"
      case .cannotRemoveBuiltIn: return "内置角色不可移除"
      }
    }
    if let adapterErr = error as? CodexPetAdapterError {
      switch adapterErr {
      case .payloadTooLarge: return "拒绝导入：精灵表体积超过 12 MiB 上限"
      case .invalidImageHeader: return "拒绝导入：无法识别精灵表图像头"
      case .decompressionBombBlocked: return "拒绝导入：图像尺寸或像素预算超过安全上限"
      case .unsupportedGridGeometry(let w, let h):
        return "拒绝导入：不支持的 Codex 网格尺寸（\(w)×\(h)）"
      case .transcodeFailed: return "转码精灵表失败"
      case .invalidCodexManifest: return "Codex 清单格式无效"
      }
    }
    if let validation = error as? PetPackValidationError {
      switch validation {
      case .symlink: return "拒绝导入：检测到符号链接"
      case .hardlink: return "拒绝导入：检测到硬链接"
      case .unsafePath: return "拒绝导入：路径越界"
      case .sizeLimit: return "拒绝导入：文件数量或体积超过安全上限"
      case .malformedPNG: return "拒绝导入：PNG 格式、尺寸或网格不合法"
      case .invalidFile(let name):
        return "拒绝导入：包含不允许的文件（\(PetBubbleCatalog.sanitizeDisplayLabel(name, maxLength: 24))）"
      case .invalidManifest: return "拒绝导入：pet.json 协议字段不合法"
      case .invalidFrameIndex: return "拒绝导入：帧索引超出精灵表网格范围"
      }
    }
    return "导入皮肤包失败，请检查 pet.json 与精灵表格式"
  }
}

/// Reusable crisp nearest-neighbor pixel preview for Settings and pack pickers.
public struct PetPackPreviewView: NSViewRepresentable {
  public let pack: PetPack
  public let phase: PetPhase
  public let animated: Bool

  public init(pack: PetPack, phase: PetPhase = .idle, animated: Bool = false) {
    self.pack = pack
    self.phase = phase
    self.animated = animated
  }

  public func makeNSView(context: Context) -> PetPreviewNSView {
    let view = PetPreviewNSView()
    view.configure(pack: pack, phase: phase, animated: animated)
    return view
  }

  public func updateNSView(_ nsView: PetPreviewNSView, context: Context) {
    nsView.configure(pack: pack, phase: phase, animated: animated)
  }
}

@MainActor
public final class PetPreviewNSView: NSView {
  private let spriteLayer = PetSpriteLayer()
  private var loadedPackID: String?
  private var pack: PetPack?
  private var phase: PetPhase = .idle
  private var animated = false
  private var step = 0
  nonisolated(unsafe) private var task: Task<Void, Never>?
  nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []

  public override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.addSublayer(spriteLayer)
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    wantsLayer = true
    layer?.addSublayer(spriteLayer)
  }

  deinit {
    task?.cancel()
    for observer in windowObservers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  public override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    spriteLayer.frame = bounds
    CATransaction.commit()
  }

  public override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    removeWindowObservers()
    if let win = window {
      installWindowObservers(for: win)
      updateAnimation()
    } else {
      stopAnimationTask()
    }
  }

  public override func viewDidHide() {
    super.viewDidHide()
    stopAnimationTask()
  }

  public override func viewDidUnhide() {
    super.viewDidUnhide()
    updateAnimation()
  }

  public func configure(pack: PetPack, phase: PetPhase, animated: Bool) {
    let packChanged = loadedPackID != pack.id
    self.pack = pack
    self.phase = phase
    self.animated = animated
    if packChanged {
      spriteLayer.configureRendering(forCellSize: pack.manifest.sourceSize)
      _ = spriteLayer.loadSpritesheet(from: pack.spritesheetURL)
      loadedPackID = pack.id
      step = 0
    }
    renderCurrentStep()
    updateAnimation()
  }

  /// True only while the hosting window is actually visible and unoccluded on screen.
  /// Retained hidden windows (like `SettingsWindowController` after close) return `false` so zero
  /// background animation tasks or Core Animation transactions run while Settings is closed.
  private var isVisiblyPresented: Bool {
    guard let win = window, !isHiddenOrHasHiddenAncestor else { return false }
    return win.isVisible && !win.isMiniaturized && win.occlusionState.contains(.visible)
  }

  private func installWindowObservers(for win: NSWindow) {
    let names: [Notification.Name] = [
      NSWindow.willCloseNotification,
      NSWindow.didChangeOcclusionStateNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ]
    for name in names {
      let token = NotificationCenter.default.addObserver(
        forName: name, object: win, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.updateAnimation()
        }
      }
      windowObservers.append(token)
    }
  }

  private func removeWindowObservers() {
    for observer in windowObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    windowObservers.removeAll()
  }

  private func stopAnimationTask() {
    task?.cancel()
    task = nil
  }

  private func renderCurrentStep() {
    guard let pack else { return }
    let anim = pack.animation(for: phase)
    guard !anim.frames.isEmpty else { return }
    let index = anim.frames[step % anim.frames.count]
    spriteLayer.setFrame(pack.atlasFrame(forIndex: index))
  }

  private func updateAnimation() {
    stopAnimationTask()
    guard isVisiblyPresented, animated, let pack else { return }
    let anim = pack.animation(for: phase)
    guard anim.frames.count > 1, anim.fps > 0 else { return }
    let intervalMs = max(100, Int(1000 / max(1, min(12, anim.fps))))
    task = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(intervalMs))
        if Task.isCancelled { break }
        guard let self, self.isVisiblyPresented else { break }
        self.step &+= 1
        self.renderCurrentStep()
      }
    }
  }
}
