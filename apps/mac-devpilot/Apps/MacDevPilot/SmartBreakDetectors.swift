import AVFoundation
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import DevPilotCore

/// Only public metadata is read. No capture session, event tap, AX prompt or process scan.
@MainActor
enum SmartBreakMonitorEvent: Sendable {
  /// Application lifecycle notifications can arrive in a burst. The controller may coalesce them.
  case refresh
  /// A display/session safety boundary must be observed before the next timer tick.
  case safety
}

@MainActor
protocol SmartBreakMonitoring: AnyObject {
  var capabilityNotes: [String] { get }
  func start(
    settings: SmartBreakSettings,
    onChange: @escaping @MainActor (SmartBreakMonitorEvent) -> Void
  )
  func sample(settings: SmartBreakSettings, now: TimeInterval) -> SmartPauseSnapshot
  func stop()
}

@MainActor
struct MeetingDetector {
  func read(includeRunningApplications: Bool) -> (frontmost: String?, running: Set<String>) {
    let workspace = NSWorkspace.shared
    let running: Set<String> =
      includeRunningApplications
      ? Set(workspace.runningApplications.compactMap(\.bundleIdentifier)) : []
    return (workspace.frontmostApplication?.bundleIdentifier, running)
  }
}

@MainActor
final class CameraActivityDetector {
  private var cachedDiscovery: AVCaptureDevice.DiscoverySession?

  /// Discovery and this status property do not open the device or request capture access.
  /// An empty discovery result is unknown, not evidence that no camera is being used.
  func read() -> Bool? {
    let discovery: AVCaptureDevice.DiscoverySession
    if let existing = cachedDiscovery {
      discovery = existing
    } else {
      let created = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
      cachedDiscovery = created
      discovery = created
    }
    let devices = discovery.devices
    guard !devices.isEmpty else { return nil }
    return devices.contains { $0.isInUseByAnotherApplication }
  }

  func invalidate() {
    cachedDiscovery = nil
  }
}

struct SmartBreakDisplayObservation: Sendable {
  let mirroring: Bool?
  let externalDisplay: Bool?
  let asleep: Bool
}

@MainActor
struct DisplayActivityDetector {
  /// Online displays include hardware mirror followers omitted by the drawable screen list.
  /// A fixed, bounded second buffer also detects a topology race without returning an all-clear.
  func read() -> SmartBreakDisplayObservation {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0, count <= 64 else {
      return .init(mirroring: nil, externalDisplay: nil, asleep: false)
    }
    let capacity = min(count + 8, 64)
    var displays = [CGDirectDisplayID](repeating: 0, count: Int(capacity))
    var actual: UInt32 = 0
    let result = displays.withUnsafeMutableBufferPointer {
      CGGetOnlineDisplayList(capacity, $0.baseAddress, &actual)
    }
    guard result == .success, actual > 0, actual < capacity else {
      return .init(mirroring: nil, externalDisplay: nil, asleep: false)
    }
    let online = displays.prefix(Int(actual))
    guard online.allSatisfy({ $0 != 0 && CGDisplayIsOnline($0) != 0 }) else {
      return .init(mirroring: nil, externalDisplay: nil, asleep: false)
    }
    return .init(
      mirroring: online.contains {
        CGDisplayIsInMirrorSet($0) != 0 || CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay
      },
      externalDisplay: online.contains { CGDisplayIsBuiltin($0) == 0 },
      asleep: online.allSatisfy { CGDisplayIsAsleep($0) != 0 })
  }
}

@MainActor
struct IdleActivityDetector {
  func read() -> TimeInterval? {
    guard let anyInput = CGEventType(rawValue: UInt32.max) else { return nil }
    let seconds = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    return seconds.isFinite && seconds >= 0 ? seconds : nil
  }
}

/// Event subscriptions live only while Smart Break is enabled. Polling is owned by the controller.
@MainActor
final class SystemSmartBreakMonitor: SmartBreakMonitoring {
  private let meeting = MeetingDetector()
  private let camera = CameraActivityDetector()
  private let display = DisplayActivityDetector()
  private let idle = IdleActivityDetector()
  private var subscriptions: [(NotificationCenter, NSObjectProtocol)] = []
  private var presentationObservation: NSKeyValueObservation?
  private var callback: (@MainActor (SmartBreakMonitorEvent) -> Void)?
  private var generation = 0
  private var active = false
  private var systemSleeping = false
  private var screensSleeping = false
  private var sessionActive = true
  private var cachedFrontmostBundleID: String?
  private var frontmostCacheValid = false
  private var cachedRunningBundleIDs: Set<String>?
  private var runningAppsCacheValid = false

  private(set) var capabilityNotes = [
    "仅查询摄像头使用状态，不采集画面，也不申请摄像头权限。",
    "标准 macOS 全屏可自动暂停；自绘全屏和部分游戏请添加应用排除规则。",
    "无法通用识别所有屏幕共享、勿扰模式或锁屏/屏保，请使用会议模式兜底。",
  ]

  var activeObserverCount: Int { subscriptions.count + (presentationObservation == nil ? 0 : 1) }
  var isRunning: Bool { active }

  func start(
    settings: SmartBreakSettings,
    onChange: @escaping @MainActor (SmartBreakMonitorEvent) -> Void
  ) {
    stop()
    active = true
    callback = onChange
    systemSleeping = false
    screensSleeping = false
    sessionActive = true
    cachedFrontmostBundleID = nil
    frontmostCacheValid = false
    cachedRunningBundleIDs = nil
    runningAppsCacheValid = false
    let workspace = NSWorkspace.shared.notificationCenter
    observe(workspace, NSWorkspace.didActivateApplicationNotification, event: .refresh)
    observe(workspace, NSWorkspace.didLaunchApplicationNotification, event: .refresh)
    observe(workspace, NSWorkspace.didTerminateApplicationNotification, event: .refresh)
    observe(workspace, NSWorkspace.willSleepNotification, event: .sleep)
    observe(workspace, NSWorkspace.didWakeNotification, event: .wake)
    observe(workspace, NSWorkspace.screensDidSleepNotification, event: .screensSleep)
    observe(workspace, NSWorkspace.screensDidWakeNotification, event: .screensWake)
    observe(workspace, NSWorkspace.sessionDidResignActiveNotification, event: .sessionInactive)
    observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification, event: .sessionActive)
    observe(.default, NSApplication.didChangeScreenParametersNotification, event: .safety)
    observe(.default, AVCaptureDevice.wasConnectedNotification, event: .cameraTopology)
    observe(.default, AVCaptureDevice.wasDisconnectedNotification, event: .cameraTopology)
    let currentGeneration = generation
    presentationObservation = NSApplication.shared.observe(
      \.currentSystemPresentationOptions, options: [.new]
    ) { [weak self] _, _ in
      Task { @MainActor [weak self] in
        guard let self, self.active, self.generation == currentGeneration else { return }
        self.callback?(.safety)
      }
    }
  }

  func sample(settings: SmartBreakSettings, now: TimeInterval) -> SmartPauseSnapshot {
    guard active else { return SmartPauseSnapshot() }
    let includeRunning = settings.applicationRules.contains { $0.scope == .running }
    let frontmost: String?
    let running: Set<String>
    if frontmostCacheValid && (!includeRunning || runningAppsCacheValid) {
      frontmost = cachedFrontmostBundleID
      running = includeRunning ? (cachedRunningBundleIDs ?? []) : []
    } else {
      let apps = meeting.read(includeRunningApplications: includeRunning)
      cachedFrontmostBundleID = apps.frontmost
      frontmostCacheValid = true
      if includeRunning {
        cachedRunningBundleIDs = apps.running
        runningAppsCacheValid = true
      }
      frontmost = apps.frontmost
      running = apps.running
    }
    let displays = display.read()
    let cameraState = settings.suppressDuringCameraUse ? camera.read() : nil
    let idleSeconds = settings.pauseWhenIdle ? idle.read() : nil
    var sample = SmartPauseSnapshot()
    sample.observedAt = now
    sample.cameraInUse = cameraState
    sample.displayMirroring = displays.mirroring
    sample.externalDisplayConnected = displays.externalDisplay
    sample.fullScreen = NSApplication.shared.currentSystemPresentationOptions.contains(.fullScreen)
    sample.frontmostBundleIdentifier = frontmost
    sample.runningBundleIdentifiers = running
    sample.idleSeconds = idleSeconds
    sample.systemSleeping = systemSleeping || screensSleeping || displays.asleep
    sample.sessionActive = sessionActive
    capabilityNotes = [
      "仅查询摄像头使用状态，不采集画面，也不申请摄像头权限。",
      "标准 macOS 全屏可自动暂停；自绘全屏和部分游戏请添加应用排除规则。",
      "无法通用识别所有屏幕共享、勿扰模式或锁屏/屏保，请使用会议模式兜底。",
    ]
    if settings.suppressDuringCameraUse && cameraState == nil {
      capabilityNotes.append("摄像头状态不可用，已抑制自动休息；可关闭该检测并使用会议模式。")
    }
    if displays.mirroring == nil {
      capabilityNotes.append("显示器状态暂不可用，已停止全屏展示，等待下一次有效检测。")
    }
    if frontmost == nil {
      capabilityNotes.append("当前前台应用不可识别，暂不自动弹窗。")
    }
    if settings.pauseWhenIdle && idleSeconds == nil {
      capabilityNotes.append("空闲时长不可读取，已抑制自动休息。")
    }
    return sample
  }

  func stop() {
    generation += 1
    active = false
    callback = nil
    cachedFrontmostBundleID = nil
    frontmostCacheValid = false
    cachedRunningBundleIDs = nil
    runningAppsCacheValid = false
    camera.invalidate()
    presentationObservation?.invalidate()
    presentationObservation = nil
    for (center, subscription) in subscriptions { center.removeObserver(subscription) }
    subscriptions.removeAll()
  }

  private enum Event: Sendable {
    case refresh, cameraTopology, safety, sleep, wake, screensSleep, screensWake, sessionInactive, sessionActive
  }

  private func observe(_ center: NotificationCenter, _ name: Notification.Name, event: Event) {
    let currentGeneration = generation
    let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
      // OperationQueue.main guarantees this synchronous callback runs on the main thread.
      MainActor.assumeIsolated {
        guard let self, self.active, self.generation == currentGeneration else { return }
        switch event {
        case .refresh:
          self.frontmostCacheValid = false
          self.runningAppsCacheValid = false
          self.callback?(.refresh)
          return
        case .cameraTopology:
          self.camera.invalidate()
          self.callback?(.refresh)
          return
        case .sleep: self.systemSleeping = true
        case .wake: self.systemSleeping = false
        case .screensSleep: self.screensSleeping = true
        case .screensWake: self.screensSleeping = false
        case .sessionInactive: self.sessionActive = false
        case .sessionActive: self.sessionActive = true
        case .safety:
          self.callback?(.safety)
          return
        }
        self.callback?(.safety)
      }
    }
    subscriptions.append((center, token))
  }
}

@MainActor
protocol SmartBreakHotKeyControlling: AnyObject {
  var isRegistered: Bool { get }
  var registrationError: String? { get }
  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool
  func unregister()
}

@MainActor
final class CarbonSmartBreakHotKeyController: SmartBreakHotKeyControlling {
  private static let hotKeySignature: OSType = 0x4456_5042  // "DVPB"

  private final class HotKeyContext: @unchecked Sendable {
    weak var controller: CarbonSmartBreakHotKeyController?
    let generation: UInt32
    let hotKeyID: EventHotKeyID
    let onTrigger: @MainActor () -> Void

    init(
      controller: CarbonSmartBreakHotKeyController,
      generation: UInt32,
      hotKeyID: EventHotKeyID,
      onTrigger: @escaping @MainActor () -> Void
    ) {
      self.controller = controller
      self.generation = generation
      self.hotKeyID = hotKeyID
      self.onTrigger = onTrigger
    }
  }

  private(set) var isRegistered = false
  private(set) var registrationError: String?
  private var generation: UInt32 = 0
  private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
  private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
  private nonisolated(unsafe) var contextPointer: UnsafeMutableRawPointer?

  private nonisolated static let eventHandler: EventHandlerUPP = { _, event, userData in
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var incomingID = EventHotKeyID()
    let status = GetEventParameter(
      event,
      EventParamName(kEventParamDirectObject),
      EventParamType(typeEventHotKeyID),
      nil,
      MemoryLayout<EventHotKeyID>.size,
      nil,
      &incomingID)
    let context = Unmanaged<HotKeyContext>.fromOpaque(userData).takeUnretainedValue()
    guard status == noErr,
      incomingID.signature == context.hotKeyID.signature,
      incomingID.id == context.hotKeyID.id
    else { return OSStatus(eventNotHandledErr) }
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        guard let controller = context.controller, controller.isRegistered,
          controller.generation == context.generation
        else { return }
        context.onTrigger()
      }
    } else {
      Task { @MainActor in
        guard let controller = context.controller, controller.isRegistered,
          controller.generation == context.generation
        else { return }
        context.onTrigger()
      }
    }
    return noErr
  }

  deinit {
    if Thread.isMainThread {
      releaseCarbonResources()
    }
  }

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    unregister()
    guard (try? shortcut.validate()) != nil else {
      registrationError = SmartBreakSettingsError.invalidSettings.message
      return false
    }
    generation &+= 1
    if generation == 0 { generation = 1 }
    let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: generation)
    var carbonModifiers: UInt32 = 0
    if shortcut.command { carbonModifiers |= UInt32(cmdKey) }
    if shortcut.shift { carbonModifiers |= UInt32(shiftKey) }
    if shortcut.option { carbonModifiers |= UInt32(optionKey) }
    if shortcut.control { carbonModifiers |= UInt32(controlKey) }

    let context = HotKeyContext(
      controller: self, generation: generation, hotKeyID: hotKeyID, onTrigger: onTrigger)
    let retained = Unmanaged.passRetained(context).toOpaque()
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    var installedHandler: EventHandlerRef?
    let installStatus = InstallEventHandler(
      GetApplicationEventTarget(), Self.eventHandler, 1, &spec, retained, &installedHandler)
    guard installStatus == noErr, let installedHandler else {
      if let installedHandler { _ = RemoveEventHandler(installedHandler) }
      Unmanaged<HotKeyContext>.fromOpaque(retained).release()
      isRegistered = false
      registrationError = "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键。"
      return false
    }

    var registeredHotKey: EventHotKeyRef?
    let registerStatus = RegisterEventHotKey(
      UInt32(shortcut.keyCode), carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0,
      &registeredHotKey)
    guard registerStatus == noErr, let registeredHotKey else {
      if let registeredHotKey { _ = UnregisterEventHotKey(registeredHotKey) }
      _ = RemoveEventHandler(installedHandler)
      Unmanaged<HotKeyContext>.fromOpaque(retained).release()
      isRegistered = false
      registrationError = "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键。"
      return false
    }

    eventHandlerRef = installedHandler
    hotKeyRef = registeredHotKey
    contextPointer = retained
    isRegistered = true
    registrationError = nil
    return true
  }

  func unregister() {
    generation &+= 1
    releaseCarbonResources()
    isRegistered = false
    registrationError = nil
  }

  private nonisolated func releaseCarbonResources() {
    if let hotKeyRef {
      _ = UnregisterEventHotKey(hotKeyRef)
      self.hotKeyRef = nil
    }
    if let eventHandlerRef {
      _ = RemoveEventHandler(eventHandlerRef)
      self.eventHandlerRef = nil
    }
    if let contextPointer {
      Unmanaged<HotKeyContext>.fromOpaque(contextPointer).release()
      self.contextPointer = nil
    }
  }
}
