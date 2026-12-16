import AppKit
import Carbon.HIToolbox
import DevPilotCore

/// Owns the application's Carbon hot-key handler and dispatches registrations by ID.
///
/// Clipboard and Smart Break keep their existing controller contracts. Their adapters below
/// route registration through this one registry so replacing one shortcut cannot leave two
/// independent Carbon handlers behind.
@MainActor
final class GlobalHotKeyRegistry {
  fileprivate enum Owner: Hashable {
    case clipboard
    case smartBreak
    case quickCommand
    case fileSearch
    case workflow(UUID)
  }

  private struct Shortcut: Hashable {
    let keyCode: UInt16
    let modifiers: UInt32

    init(_ shortcut: ClipboardHotKey) {
      keyCode = shortcut.keyCode
      modifiers = shortcut.carbonModifiers
    }

    init(_ shortcut: SmartBreakShortcut) {
      keyCode = shortcut.keyCode
      var value: UInt32 = 0
      if shortcut.command { value |= UInt32(cmdKey) }
      if shortcut.shift { value |= UInt32(shiftKey) }
      if shortcut.option { value |= UInt32(optionKey) }
      if shortcut.control { value |= UInt32(controlKey) }
      modifiers = value
    }

    var title: String {
      var result = ""
      if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
      if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
      if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
      if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
      result += String(keyCode)
      return result
    }
  }

  private struct Registration {
    let owner: Owner
    let shortcut: Shortcut
    let id: UInt32
    let reference: EventHotKeyRef
    let callback: @MainActor () -> Void
  }

  private static let signature: OSType = 0x4450_484B  // "DPHK"
  private var handler: EventHandlerRef?
  private var nextID: UInt32 = 0
  private var registrations: [Owner: Registration] = [:]

  private lazy var clipboardAdapter = GlobalClipboardHotKeyAdapter(registry: self)
  private lazy var smartBreakAdapter = GlobalSmartBreakHotKeyAdapter(registry: self)
  private lazy var quickCommandAdapter = GlobalCommandHotKeyAdapter(
    registry: self, owner: .quickCommand)
  private lazy var fileSearchAdapter = GlobalCommandHotKeyAdapter(
    registry: self, owner: .fileSearch)

  func makeClipboardAdapter() -> any ClipboardHotKeyRegistering { clipboardAdapter }

  func makeSmartBreakAdapter() -> any SmartBreakHotKeyControlling { smartBreakAdapter }

  func makeQuickCommandAdapter() -> any SmartBreakHotKeyControlling { quickCommandAdapter }

  func makeFileSearchAdapter() -> any SmartBreakHotKeyControlling { fileSearchAdapter }

  func makeWorkflowAdapter(_ id: UUID) -> any SmartBreakHotKeyControlling {
    GlobalCommandHotKeyAdapter(registry: self, owner: .workflow(id))
  }

  func shutdown() {
    for owner in Array(registrations.keys) {
      unregister(owner: owner)
    }
    removeHandler()
  }

  fileprivate func replaceClipboard(
    with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void
  ) -> ClipboardHotKeyStatus {
    guard let shortcut else {
      unregister(owner: .clipboard)
      return .disabled
    }
    guard shortcut.isValid else { return .unavailable }
    let candidate = Shortcut(shortcut)
    guard canUse(candidate, for: .clipboard) else { return .conflict }
    let result = replace(candidate, owner: .clipboard, callback: onPress)
    switch result.status {
    case .registered: return .registered
    case .conflict: return .conflict
    case .unavailable: return .unavailable
    }
  }

  fileprivate func registerSmartBreak(
    shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?) {
    guard (try? shortcut.validate()) != nil else {
      return (false, "智能休息快捷键无效。")
    }
    let candidate = Shortcut(shortcut)
    guard canUse(candidate, for: .smartBreak) else {
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被 DevPilot 的其他功能使用。")
    }
    let result = replace(candidate, owner: .smartBreak, callback: onTrigger)
    return (
      result.status == ReplacementStatus.registered,
      result.status == ReplacementStatus.registered
        ? nil
        : "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键."
    )
  }

  fileprivate func unregisterSmartBreak() { unregister(owner: .smartBreak) }

  fileprivate func registerCommand(
    owner: Owner, shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?) {
    guard (try? shortcut.validate()) != nil else {
      let feature =
        switch owner {
        case .workflow: "工作流"
        case .fileSearch: "文件搜索"
        default: "工作台"
        }
      return (false, "\(feature)快捷键无效。")
    }
    let candidate = Shortcut(shortcut)
    guard canUse(candidate, for: owner) else {
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被 DevPilot 的其他功能使用。")
    }
    let result = replace(candidate, owner: owner, callback: onTrigger)
    switch result.status {
    case .registered: return (true, nil)
    case .conflict:
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键。")
    case .unavailable: return (false, result.error)
    }
  }

  fileprivate func isRegistered(owner: Owner) -> Bool { registrations[owner] != nil }

  private func canUse(_ candidate: Shortcut, for owner: Owner) -> Bool {
    registrations.values.allSatisfy { registration in
      registration.owner == owner || registration.shortcut != candidate
    }
  }

  private enum ReplacementStatus: Equatable {
    case registered
    case conflict
    case unavailable
  }

  private func replace(
    _ shortcut: Shortcut, owner: Owner, callback: @escaping @MainActor () -> Void
  ) -> (status: ReplacementStatus, error: String?) {
    let previous = registrations.removeValue(forKey: owner)
    if let previous { _ = UnregisterEventHotKey(previous.reference) }
    guard installHandler() else {
      _ = restore(previous)
      if registrations.isEmpty { removeHandler() }
      return (.unavailable, "快捷键注册失败。")
    }
    switch register(shortcut, for: owner, callback: callback) {
    case .registered(let replacement):
      registrations[owner] = replacement
      return (.registered, nil)
    case .failed(let status):
      _ = restore(previous)
      if registrations.isEmpty { removeHandler() }
      let failureStatus: ReplacementStatus =
        status == eventHotKeyExistsErr ? .conflict : .unavailable
      return (failureStatus, "快捷键注册失败。")
    }
  }

  private enum RegistrationResult {
    case registered(Registration)
    case failed(OSStatus)
  }

  private func register(
    _ shortcut: Shortcut, for owner: Owner, callback: @escaping @MainActor () -> Void
  ) -> RegistrationResult {
    nextID &+= 1
    if nextID == 0 { nextID = 1 }
    let id = EventHotKeyID(signature: Self.signature, id: nextID)
    var reference: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(shortcut.keyCode), shortcut.modifiers, id, GetApplicationEventTarget(),
      UInt32(kEventHotKeyExclusive), &reference)
    guard status == noErr, let reference else { return .failed(status) }
    return .registered(
      Registration(
        owner: owner, shortcut: shortcut, id: nextID, reference: reference, callback: callback))
  }

  private func restore(_ previous: Registration?) -> Bool {
    guard let previous else { return true }
    guard installHandler() else { return false }
    if case .registered(let restored) = register(
      previous.shortcut, for: previous.owner, callback: previous.callback)
    {
      registrations[previous.owner] = restored
      return true
    }
    return false
  }

  fileprivate func unregister(owner: Owner) {
    guard let registration = registrations.removeValue(forKey: owner) else { return }
    _ = UnregisterEventHotKey(registration.reference)
    if registrations.isEmpty { removeHandler() }
  }

  private func installHandler() -> Bool {
    guard handler == nil else { return true }
    var event = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    return InstallEventHandler(
      GetApplicationEventTarget(), Self.eventHandler, 1, &event,
      Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
  }

  private func removeHandler() {
    if let handler { _ = RemoveEventHandler(handler) }
    handler = nil
  }

  private static let eventHandler: EventHandlerUPP = { _, event, userData in
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var incoming = EventHotKeyID()
    let status = GetEventParameter(
      event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
      MemoryLayout<EventHotKeyID>.size, nil, &incoming)
    guard status == noErr, incoming.signature == GlobalHotKeyRegistry.signature else {
      return status
    }
    let registry = Unmanaged<GlobalHotKeyRegistry>.fromOpaque(userData).takeUnretainedValue()
    let registrationID = incoming.id
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        registry.dispatch(registrationID)
      }
    } else {
      Task { @MainActor [weak registry] in
        registry?.dispatch(registrationID)
      }
    }
    return noErr
  }

  private func dispatch(_ registrationID: UInt32) {
    guard let registration = registrations.values.first(where: { $0.id == registrationID }) else {
      return
    }
    registration.callback()
  }
}

@MainActor
private final class GlobalClipboardHotKeyAdapter: ClipboardHotKeyRegistering {
  weak var registry: GlobalHotKeyRegistry?

  init(registry: GlobalHotKeyRegistry) { self.registry = registry }

  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    registry?.replaceClipboard(with: shortcut, onPress: onPress) ?? .unavailable
  }

  func stop() { _ = registry?.replaceClipboard(with: nil, onPress: {}) }
}

@MainActor
private final class GlobalSmartBreakHotKeyAdapter: SmartBreakHotKeyControlling {
  weak var registry: GlobalHotKeyRegistry?
  private(set) var isRegistered = false
  private(set) var registrationError: String?

  init(registry: GlobalHotKeyRegistry) { self.registry = registry }

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    let result =
      registry?.registerSmartBreak(shortcut: shortcut, onTrigger: onTrigger)
      ?? (false, "全局快捷键注册器不可用。")
    isRegistered = result.registered
    registrationError = result.error
    return result.registered
  }

  func unregister() {
    registry?.unregisterSmartBreak()
    isRegistered = false
    registrationError = nil
  }
}

@MainActor
private final class GlobalCommandHotKeyAdapter: SmartBreakHotKeyControlling {
  weak var registry: GlobalHotKeyRegistry?
  private let owner: GlobalHotKeyRegistry.Owner
  var isRegistered: Bool { registry?.isRegistered(owner: owner) ?? false }
  private(set) var registrationError: String?

  init(registry: GlobalHotKeyRegistry, owner: GlobalHotKeyRegistry.Owner) {
    self.registry = registry
    self.owner = owner
  }

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    let result =
      registry?.registerCommand(owner: owner, shortcut: shortcut, onTrigger: onTrigger)
      ?? (false, "全局快捷键注册器不可用。")
    registrationError = result.error
    return result.registered
  }

  func unregister() {
    registry?.unregister(owner: owner)
    registrationError = nil
  }
}
