import AppKit
import Carbon.HIToolbox
import DevPilotCore

struct WindowLayoutGroupReplaceResult: Equatable, Sendable {
  let succeeded: Bool
  let error: String?
  let registeredPicker: Bool
  let registeredActions: Set<WindowLayoutAction>
}

protocol WindowLayoutHotKeyControlling: AnyObject {
  @MainActor func registerPicker(
    shortcut: WindowLayoutShortcut,
    onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?)
  @MainActor func registerAction(
    _ action: WindowLayoutAction,
    shortcut: WindowLayoutShortcut,
    onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?)
  @MainActor func replaceWindowLayoutGroup(
    picker: (shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void)?,
    bindings: [WindowLayoutAction: (
      shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void
    )],
    suspended: Bool,
    persist: @escaping @MainActor () -> Bool
  ) -> WindowLayoutGroupReplaceResult
  @MainActor func unregisterPicker()
  @MainActor func unregisterAction(_ action: WindowLayoutAction)
  @MainActor func unregisterAllWindowLayout()
}

extension WindowLayoutHotKeyControlling {
  @MainActor func replaceWindowLayoutGroup(
    picker: (shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void)?,
    bindings: [WindowLayoutAction: (
      shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void
    )],
    suspended: Bool,
    persist: @escaping @MainActor () -> Bool
  ) -> WindowLayoutGroupReplaceResult {
    guard persist() else {
      return WindowLayoutGroupReplaceResult(
        succeeded: false, error: "配置保存失败。", registeredPicker: false, registeredActions: [])
    }
    if suspended {
      unregisterAllWindowLayout()
      return WindowLayoutGroupReplaceResult(
        succeeded: true, error: nil, registeredPicker: false, registeredActions: [])
    }
    unregisterAllWindowLayout()
    var pickerOK = false
    if let picker {
      let r = registerPicker(shortcut: picker.shortcut, onTrigger: picker.onTrigger)
      if !r.registered {
        return WindowLayoutGroupReplaceResult(
          succeeded: false, error: r.error, registeredPicker: false, registeredActions: [])
      }
      pickerOK = true
    }
    var actionsOK = Set<WindowLayoutAction>()
    for (action, entry) in bindings.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
      let r = registerAction(action, shortcut: entry.shortcut, onTrigger: entry.onTrigger)
      if !r.registered {
        return WindowLayoutGroupReplaceResult(
          succeeded: false, error: r.error, registeredPicker: pickerOK,
          registeredActions: actionsOK)
      }
      actionsOK.insert(action)
    }
    return WindowLayoutGroupReplaceResult(
      succeeded: true, error: nil, registeredPicker: pickerOK, registeredActions: actionsOK)
  }
}

struct GlobalHotKeyChord: Hashable, Sendable {
  let keyCode: UInt16
  let modifiers: UInt32
}

struct GlobalHotKeySystemRegistration: Sendable {
  let id: UInt32
  let token: UInt64
}

enum GlobalHotKeyRegisterOutcome: Equatable, Sendable {
  case success(UInt64)
  case failure(OSStatus)
}

@MainActor
protocol GlobalHotKeySystemBackend: AnyObject {
  func installHandler(handler: @escaping @MainActor (UInt32) -> Void) -> Bool
  func removeHandler()
  func register(chord: GlobalHotKeyChord, id: UInt32) -> GlobalHotKeyRegisterOutcome
  func unregister(token: UInt64)
}

@MainActor
private final class CarbonHotKeySystemBackend: GlobalHotKeySystemBackend {
  private static let signature: OSType = 0x4450_484B  // "DPHK"
  private var handlerRef: EventHandlerRef?
  private var references: [UInt64: EventHotKeyRef] = [:]
  private var nextToken: UInt64 = 0
  private var onDispatch: (@MainActor (UInt32) -> Void)?

  func installHandler(handler: @escaping @MainActor (UInt32) -> Void) -> Bool {
    onDispatch = handler
    guard handlerRef == nil else { return true }
    var event = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    return InstallEventHandler(
      GetApplicationEventTarget(), Self.eventHandler, 1, &event,
      Unmanaged.passUnretained(self).toOpaque(), &handlerRef) == noErr
  }

  func removeHandler() {
    if let handlerRef { _ = RemoveEventHandler(handlerRef) }
    handlerRef = nil
    onDispatch = nil
  }

  func register(chord: GlobalHotKeyChord, id: UInt32) -> GlobalHotKeyRegisterOutcome {
    let eventID = EventHotKeyID(signature: Self.signature, id: id)
    var reference: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(chord.keyCode), chord.modifiers, eventID, GetApplicationEventTarget(),
      UInt32(kEventHotKeyExclusive), &reference)
    guard status == noErr, let reference else { return .failure(status) }
    nextToken &+= 1
    if nextToken == 0 { nextToken = 1 }
    references[nextToken] = reference
    return .success(nextToken)
  }

  func unregister(token: UInt64) {
    guard let reference = references.removeValue(forKey: token) else { return }
    _ = UnregisterEventHotKey(reference)
  }

  private static let eventHandler: EventHandlerUPP = { _, event, userData in
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var incoming = EventHotKeyID()
    let status = GetEventParameter(
      event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
      MemoryLayout<EventHotKeyID>.size, nil, &incoming)
    guard status == noErr, incoming.signature == CarbonHotKeySystemBackend.signature else {
      return status
    }
    let backend = Unmanaged<CarbonHotKeySystemBackend>.fromOpaque(userData).takeUnretainedValue()
    let registrationID = incoming.id
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        backend.onDispatch?(registrationID)
      }
    } else {
      Task { @MainActor [weak backend] in
        backend?.onDispatch?(registrationID)
      }
    }
    return noErr
  }
}

/// Owns the application's Carbon hot-key handler and dispatches registrations by ID.
///
/// Clipboard, Smart Break, Alfred workbench, and Window Layout share this single registry so
/// conflict arbitration, atomic replace-new-before-old, and recording-suspension leases stay
/// consistent across the whole app.
@MainActor
final class GlobalHotKeyRegistry {
  fileprivate enum Owner: Hashable {
    case clipboard
    case smartBreak
    case quickCommand
    case companionKillSwitch
    case companionWake
    case companionVoice
    case fileSearch
    case workflow(UUID)
    case windowPicker
    case windowLayout(WindowLayoutAction)

    var isWindowLayout: Bool {
      switch self {
      case .windowPicker, .windowLayout: true
      default: false
      }
    }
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

    init(_ shortcut: WindowLayoutShortcut) {
      keyCode = shortcut.keyCode
      var value: UInt32 = 0
      if shortcut.command { value |= UInt32(cmdKey) }
      if shortcut.shift { value |= UInt32(shiftKey) }
      if shortcut.option { value |= UInt32(optionKey) }
      if shortcut.control { value |= UInt32(controlKey) }
      modifiers = value
    }

    var chord: GlobalHotKeyChord { GlobalHotKeyChord(keyCode: keyCode, modifiers: modifiers) }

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
    let token: UInt64
    var callback: @MainActor () -> Void
  }

  private struct SuspendedRegistration {
    let shortcut: Shortcut
    var callback: @MainActor () -> Void
  }

  private let backend: any GlobalHotKeySystemBackend
  private var nextID: UInt32 = 0
  /// Logical reservations kept intact during recording leases so conflict detection never weakens.
  private var reservedShortcuts: [Owner: Shortcut] = [:]
  /// Active Carbon/system registrations.
  private var registrations: [Owner: Registration] = [:]
  /// Registrations temporarily removed from Carbon while a recording lease is active.
  private var suspendedRegistrations: [Owner: SuspendedRegistration] = [:]
  /// Active recording lease tokens mapped to their owner labels.
  private var recordingLeases: [UUID: String] = [:]
  /// Errors recorded when restoring a suspended registration fails after a recording lease ends.
  private var restorationErrors: [Owner: String] = [:]

  /// Optional gate consulted when recording leases drop to zero. When `nil`, window-layout
  /// registrations are restored automatically.
  var shouldRestoreWindowLayoutAfterRecording: (@MainActor () -> Bool)?
  /// Fired when aggregate recording suspension toggles (`true` when first lease starts, `false`
  /// when last lease ends).
  var onRecordingStateDidChange: (@MainActor (Bool) -> Void)?

  private lazy var clipboardAdapter = GlobalClipboardHotKeyAdapter(registry: self)
  private lazy var smartBreakAdapter = GlobalSmartBreakHotKeyAdapter(registry: self)
  private lazy var quickCommandAdapter = GlobalCommandHotKeyAdapter(
    registry: self, owner: .quickCommand)
  private lazy var fileSearchAdapter = GlobalCommandHotKeyAdapter(
    registry: self, owner: .fileSearch)
  private lazy var windowLayoutAdapter = GlobalWindowLayoutHotKeyAdapter(registry: self)

  init(backend: (any GlobalHotKeySystemBackend)? = nil) {
    self.backend = backend ?? CarbonHotKeySystemBackend()
  }

  var isRecordingSuspended: Bool { !recordingLeases.isEmpty }
  var activeRecordingLeaseCount: Int { recordingLeases.count }

  func makeClipboardAdapter() -> any ClipboardHotKeyRegistering { clipboardAdapter }

  func makeSmartBreakAdapter() -> any SmartBreakHotKeyControlling { smartBreakAdapter }

  func makeCompanionAdapter() -> any SmartBreakHotKeyControlling {
    GlobalCommandHotKeyAdapter(registry: self, owner: .companionKillSwitch)
  }

  func makeCompanionWakeAdapter() -> any SmartBreakHotKeyControlling {
    GlobalCommandHotKeyAdapter(registry: self, owner: .companionWake)
  }

  func makeCompanionVoiceAdapter() -> any SmartBreakHotKeyControlling {
    GlobalCommandHotKeyAdapter(registry: self, owner: .companionVoice)
  }

  func makeQuickCommandAdapter() -> any SmartBreakHotKeyControlling { quickCommandAdapter }

  func makeFileSearchAdapter() -> any SmartBreakHotKeyControlling { fileSearchAdapter }

  func makeWorkflowAdapter(_ id: UUID) -> any SmartBreakHotKeyControlling {
    GlobalCommandHotKeyAdapter(registry: self, owner: .workflow(id))
  }

  func makeWindowLayoutAdapter() -> any WindowLayoutHotKeyControlling { windowLayoutAdapter }

  func makeRecordingLeaseCoordinator() -> HotKeyRecordingLeaseCoordinator {
    HotKeyRecordingLeaseCoordinator(
      onBegin: { [weak self] owner in self?.beginRecordingLease(owner: owner) ?? UUID() },
      onEnd: { [weak self] token in self?.endRecordingLease(token) })
  }

  func beginRecordingLease(owner: String) -> UUID {
    let token = UUID()
    let wasSuspended = isRecordingSuspended
    recordingLeases[token] = owner
    if !wasSuspended {
      suspendActiveRegistrations()
      onRecordingStateDidChange?(true)
    }
    return token
  }

  func endRecordingLease(_ token: UUID) {
    guard recordingLeases.removeValue(forKey: token) != nil else { return }
    guard recordingLeases.isEmpty else { return }
    restoreSuspendedRegistrations()
    onRecordingStateDidChange?(false)
  }

  func shutdown() {
    recordingLeases.removeAll()
    suspendedRegistrations.removeAll()
    for owner in Array(registrations.keys) {
      unregister(owner: owner)
    }
    reservedShortcuts.removeAll()
    restorationErrors.removeAll()
    backend.removeHandler()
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
    if result.status == .registered {
      return (true, nil)
    }
    let rollbackNote = result.rolledBack ? "（已保留原有快捷键）" : ""
    return (
      false,
      "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键\(rollbackNote)。"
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
        case .companionKillSwitch: "伴侣急停"
        case .companionWake: "伴侣唤起"
        case .companionVoice: "伴侣语音"
        default: "工作台"
        }
      return (false, "\(feature)快捷键无效。")
    }
    let candidate = Shortcut(shortcut)
    // The optional wake binding must never block the safety binding, including during recording.
    if owner == .companionKillSwitch {
      for binding in [Owner.companionWake, .companionVoice]
      where reservedShortcuts[binding] == candidate {
        unregister(owner: binding)
        restorationErrors[binding] = "组合键已让位给急停快捷键，请更换组合键。"
      }
    }
    guard canUse(candidate, for: owner) else {
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被 DevPilot 的其他功能使用。")
    }
    let result = replace(candidate, owner: owner, callback: onTrigger)
    let rollbackNote = result.rolledBack ? "（已保留原有快捷键）" : ""
    switch result.status {
    case .registered: return (true, nil)
    case .conflict:
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键\(rollbackNote)。")
    case .unavailable: return (false, (result.error ?? "快捷键注册失败。") + rollbackNote)
    }
  }

  fileprivate func registerWindowLayout(
    owner: Owner, shortcut: WindowLayoutShortcut, onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?) {
    guard (try? shortcut.validate()) != nil else {
      return (false, "窗口布局快捷键 \(shortcut.displayTitle) 无效。")
    }
    let candidate = Shortcut(shortcut)
    guard canUse(candidate, for: owner) else {
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被 DevPilot 的其他功能使用。")
    }
    let result = replace(candidate, owner: owner, callback: onTrigger)
    let rollbackNote = result.rolledBack ? "（已保留原有快捷键）" : ""
    switch result.status {
    case .registered: return (true, nil)
    case .conflict:
      return (false, "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用\(rollbackNote)。")
    case .unavailable:
      return (false, (result.error ?? "窗口布局快捷键注册失败。") + rollbackNote)
    }
  }

  fileprivate func replaceWindowLayoutGroup(
    picker: (shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void)?,
    bindings: [WindowLayoutAction: (
      shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void
    )],
    suspended: Bool,
    persist: @escaping @MainActor () -> Bool
  ) -> WindowLayoutGroupReplaceResult {
    // 1. Validate every candidate chord and check internal uniqueness + non-WL collisions.
    var desired: [Owner: (shortcut: Shortcut, callback: @MainActor () -> Void, label: String)] = [:]
    var seenChords: [Shortcut: String] = [:]

    if let picker {
      guard (try? picker.shortcut.validate()) != nil else {
        return currentGroupResult(
          succeeded: false, error: "呼出面板快捷键 \(picker.shortcut.displayTitle) 无效。")
      }
      let chord = Shortcut(picker.shortcut)
      if let conflict = nonWindowLayoutConflict(chord) {
        return currentGroupResult(
          succeeded: false, error: "快捷键 \(picker.shortcut.displayTitle) 已被 \(conflict) 使用。")
      }
      seenChords[chord] = "呼出面板"
      desired[.windowPicker] = (chord, picker.onTrigger, picker.shortcut.displayTitle)
    }

    for action in bindings.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
      guard let entry = bindings[action] else { continue }
      guard (try? entry.shortcut.validate()) != nil else {
        return currentGroupResult(
          succeeded: false,
          error: "\(action.displayNameZH) 快捷键 \(entry.shortcut.displayTitle) 无效。")
      }
      let chord = Shortcut(entry.shortcut)
      if let existingLabel = seenChords[chord] {
        return currentGroupResult(
          succeeded: false,
          error:
            "预设存在重复快捷键 \(entry.shortcut.displayTitle)（\(existingLabel) 与 \(action.displayNameZH)）。")
      }
      if let conflict = nonWindowLayoutConflict(chord) {
        return currentGroupResult(
          succeeded: false, error: "快捷键 \(entry.shortcut.displayTitle) 已被 \(conflict) 使用。")
      }
      seenChords[chord] = action.displayNameZH
      desired[.windowLayout(action)] = (chord, entry.onTrigger, entry.shortcut.displayTitle)
    }

    // 2. When paused for ignored app or recording suspension, persist first without registering.
    if suspended || isRecordingSuspended {
      guard persist() else {
        return currentGroupResult(succeeded: false, error: "保存预设失败，未修改快捷键。")
      }
      if suspended {
        unregisterAllWindowLayout()
        return WindowLayoutGroupReplaceResult(
          succeeded: true, error: nil, registeredPicker: false, registeredActions: [])
      }
      // Recording suspended: update suspended desired table so lease end restores new preset.
      for owner in Set(suspendedRegistrations.keys).union(reservedShortcuts.keys)
      where owner.isWindowLayout && desired[owner] == nil {
        suspendedRegistrations.removeValue(forKey: owner)
        reservedShortcuts.removeValue(forKey: owner)
      }
      for (owner, entry) in desired {
        reservedShortcuts[owner] = entry.shortcut
        suspendedRegistrations[owner] = SuspendedRegistration(
          shortcut: entry.shortcut, callback: entry.callback)
        restorationErrors.removeValue(forKey: owner)
      }
      return WindowLayoutGroupReplaceResult(
        succeeded: true, error: nil, registeredPicker: false, registeredActions: [])
    }

    // 3. PA04: Index existing window-group registrations BY CHORD so intra-group swaps
    // (e.g. `leftHalf ↔ rightHalf`) reuse existing Carbon tokens without colliding with themselves.
    let oldWLRegistrations = registrations.filter { $0.key.isWindowLayout }
    let oldWLReserved = reservedShortcuts.filter { $0.key.isWindowLayout }
    var oldByChord: [Shortcut: Registration] = [:]
    for reg in oldWLRegistrations.values {
      oldByChord[reg.shortcut] = reg
    }
    var newlyCreated: [Registration] = []
    var reusedTokens = Set<UInt64>()
    var finalRegistrations: [Owner: Registration] = [:]

    func rollbackNewRegistrations() {
      for reg in newlyCreated {
        backend.unregister(token: reg.token)
      }
      if registrations.isEmpty { backend.removeHandler() }
    }

    if !desired.isEmpty && !installHandler() {
      return currentGroupResult(succeeded: false, error: "快捷键处理器安装失败，已保留原预设。")
    }

    for owner in desired.keys.sorted(by: { ownerSortKey($0) < ownerSortKey($1) }) {
      guard let entry = desired[owner] else { continue }
      if let reusable = oldByChord[entry.shortcut], !reusedTokens.contains(reusable.token) {
        reusedTokens.insert(reusable.token)
        finalRegistrations[owner] = Registration(
          owner: owner,
          shortcut: reusable.shortcut,
          id: reusable.id,
          token: reusable.token,
          callback: entry.callback
        )
        continue
      }
      switch register(entry.shortcut, for: owner, callback: entry.callback) {
      case .registered(let replacement):
        newlyCreated.append(replacement)
        finalRegistrations[owner] = replacement
      case .failed(let status):
        rollbackNewRegistrations()
        let reason =
          status == eventHotKeyExistsErr
          ? "全局快捷键 \(entry.label) 已被其他应用占用，已保留原预设。"
          : "全局快捷键 \(entry.label) 注册失败（OSStatus \(status)），已保留原预设。"
        return currentGroupResult(succeeded: false, error: reason)
      }
    }

    // 4. Persist atomically BEFORE releasing removed/old Carbon registrations.
    guard persist() else {
      rollbackNewRegistrations()
      return currentGroupResult(succeeded: false, error: "保存预设失败，已回滚全部快捷键。")
    }

    // 5. Commit succeeded: release only old tokens that were not reused, then swap live maps.
    for oldReg in oldWLRegistrations.values where !reusedTokens.contains(oldReg.token) {
      backend.unregister(token: oldReg.token)
    }
    for owner in oldWLRegistrations.keys {
      registrations.removeValue(forKey: owner)
    }
    for owner in oldWLReserved.keys where desired[owner] == nil {
      reservedShortcuts.removeValue(forKey: owner)
      restorationErrors.removeValue(forKey: owner)
      suspendedRegistrations.removeValue(forKey: owner)
    }
    for (owner, finalReg) in finalRegistrations {
      registrations[owner] = finalReg
      reservedShortcuts[owner] = finalReg.shortcut
      restorationErrors.removeValue(forKey: owner)
    }
    if registrations.isEmpty { backend.removeHandler() }
    return currentGroupResult(succeeded: true, error: nil)
  }

  private func nonWindowLayoutConflict(_ candidate: Shortcut) -> String? {
    for (owner, shortcut) in reservedShortcuts where !owner.isWindowLayout && shortcut == candidate
    {
      switch owner {
      case .clipboard: return "剪贴板历史"
      case .smartBreak: return "智能休息"
      case .companionKillSwitch: return "伴侣急停"
      case .companionWake: return "伴侣唤起"
      case .companionVoice: return "伴侣语音"
      case .quickCommand: return "快捷命令"
      case .fileSearch: return "文件搜索"
      case .workflow: return "工作流"
      case .windowPicker, .windowLayout: break
      }
    }
    return nil
  }

  private func currentGroupResult(succeeded: Bool, error: String?) -> WindowLayoutGroupReplaceResult
  {
    let pickerOK = registrations[.windowPicker] != nil
    var actions = Set<WindowLayoutAction>()
    for owner in registrations.keys {
      if case .windowLayout(let action) = owner {
        actions.insert(action)
      }
    }
    return WindowLayoutGroupReplaceResult(
      succeeded: succeeded, error: error, registeredPicker: pickerOK, registeredActions: actions)
  }

  private func ownerSortKey(_ owner: Owner) -> String {
    switch owner {
    case .companionKillSwitch: "-1:companionStop"
    case .windowPicker: "0:picker"
    case .windowLayout(let action): "1:\(action.rawValue)"
    default: "2"
    }
  }

  fileprivate func unregisterAllWindowLayout() {
    let owners = Set(registrations.keys)
      .union(suspendedRegistrations.keys)
      .union(reservedShortcuts.keys)
      .filter(\.isWindowLayout)
    for owner in owners {
      unregister(owner: owner)
    }
  }

  fileprivate func isRegistered(owner: Owner) -> Bool { registrations[owner] != nil }

  fileprivate func restorationError(for owner: Owner) -> String? { restorationErrors[owner] }

  var hasSmartBreakRestorationError: Bool { restorationErrors[.smartBreak] != nil }

  private func canUse(_ candidate: Shortcut, for owner: Owner) -> Bool {
    reservedShortcuts.allSatisfy { reservedOwner, reservedShortcut in
      reservedOwner == owner || reservedShortcut != candidate
    }
  }

  private enum ReplacementStatus: Equatable {
    case registered
    case conflict
    case unavailable
  }

  /// Atomic register-new-then-unregister-old replacement.
  ///
  /// The previous Carbon registration stays active until the replacement succeeds, so a conflict
  /// or OS registration error never drops the working binding.
  private func replace(
    _ shortcut: Shortcut, owner: Owner, callback: @escaping @MainActor () -> Void
  ) -> (status: ReplacementStatus, error: String?, rolledBack: Bool) {
    if isRecordingSuspended {
      reservedShortcuts[owner] = shortcut
      suspendedRegistrations[owner] = SuspendedRegistration(shortcut: shortcut, callback: callback)
      restorationErrors.removeValue(forKey: owner)
      return (.registered, nil, false)
    }

    if var existing = registrations[owner], existing.shortcut == shortcut {
      existing.callback = callback
      registrations[owner] = existing
      reservedShortcuts[owner] = shortcut
      restorationErrors.removeValue(forKey: owner)
      return (.registered, nil, false)
    }

    let previous = registrations[owner]
    guard installHandler() else {
      if registrations.isEmpty { backend.removeHandler() }
      return (.unavailable, "快捷键处理器安装失败。", previous != nil)
    }

    switch register(shortcut, for: owner, callback: callback) {
    case .registered(let replacement):
      registrations[owner] = replacement
      reservedShortcuts[owner] = shortcut
      restorationErrors.removeValue(forKey: owner)
      if let previous {
        backend.unregister(token: previous.token)
      }
      return (.registered, nil, false)
    case .failed(let status):
      if registrations.isEmpty { backend.removeHandler() }
      let failureStatus: ReplacementStatus =
        status == eventHotKeyExistsErr ? .conflict : .unavailable
      let message =
        failureStatus == .conflict ? "快捷键已被其他应用占用。" : "快捷键注册失败（OSStatus \(status)）。"
      return (failureStatus, message, previous != nil)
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
    let id = nextID
    switch backend.register(chord: shortcut.chord, id: id) {
    case .success(let token):
      return .registered(
        Registration(
          owner: owner, shortcut: shortcut, id: id, token: token, callback: callback))
    case .failure(let status):
      return .failed(status)
    }
  }

  private func suspendActiveRegistrations() {
    let active = Array(registrations.values)
    for registration in active {
      suspendedRegistrations[registration.owner] = SuspendedRegistration(
        shortcut: registration.shortcut, callback: registration.callback)
      registrations.removeValue(forKey: registration.owner)
      backend.unregister(token: registration.token)
    }
    if registrations.isEmpty { backend.removeHandler() }
  }

  private func restoreSuspendedRegistrations() {
    let pending = suspendedRegistrations
    suspendedRegistrations.removeAll()
    guard !pending.isEmpty else { return }

    let restoreWindowLayout = shouldRestoreWindowLayoutAfterRecording?() ?? true
    for owner in pending.keys.sorted(by: { ownerSortKey($0) < ownerSortKey($1) }) {
      guard let suspended = pending[owner] else { continue }
      if owner.isWindowLayout && !restoreWindowLayout {
        reservedShortcuts.removeValue(forKey: owner)
        continue
      }
      guard installHandler() else {
        reservedShortcuts.removeValue(forKey: owner)
        restorationErrors[owner] = "录制结束后无法恢复快捷键 \(suspended.shortcut.title)（处理器安装失败）。"
        continue
      }
      switch register(suspended.shortcut, for: owner, callback: suspended.callback) {
      case .registered(let restored):
        registrations[owner] = restored
        reservedShortcuts[owner] = suspended.shortcut
        restorationErrors.removeValue(forKey: owner)
      case .failed(let status):
        reservedShortcuts.removeValue(forKey: owner)
        restorationErrors[owner] =
          status == eventHotKeyExistsErr
          ? "录制结束后无法恢复快捷键 \(suspended.shortcut.title)：已被其他应用占用。"
          : "录制结束后无法恢复快捷键 \(suspended.shortcut.title)（OSStatus \(status)）。"
      }
    }
    if registrations.isEmpty { backend.removeHandler() }
  }

  fileprivate func unregister(owner: Owner) {
    suspendedRegistrations.removeValue(forKey: owner)
    reservedShortcuts.removeValue(forKey: owner)
    restorationErrors.removeValue(forKey: owner)
    guard let registration = registrations.removeValue(forKey: owner) else { return }
    backend.unregister(token: registration.token)
    if registrations.isEmpty { backend.removeHandler() }
  }

  private func installHandler() -> Bool {
    backend.installHandler { [weak self] registrationID in
      self?.dispatch(registrationID)
    }
  }

  private func dispatch(_ registrationID: UInt32) {
    guard !isRecordingSuspended,
      let registration = registrations.values.first(where: { $0.id == registrationID })
    else {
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
  var isRegistered: Bool { registry?.isRegistered(owner: .smartBreak) ?? false }
  private var lastExplicitError: String?
  var registrationError: String? {
    registry?.restorationError(for: .smartBreak) ?? lastExplicitError
  }

  init(registry: GlobalHotKeyRegistry) { self.registry = registry }

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    let result =
      registry?.registerSmartBreak(shortcut: shortcut, onTrigger: onTrigger)
      ?? (false, "全局快捷键注册器不可用。")
    lastExplicitError = result.error
    return result.registered
  }

  func unregister() {
    registry?.unregisterSmartBreak()
    lastExplicitError = nil
  }
}

@MainActor
private final class GlobalCommandHotKeyAdapter: SmartBreakHotKeyControlling {
  weak var registry: GlobalHotKeyRegistry?
  private let owner: GlobalHotKeyRegistry.Owner
  var isRegistered: Bool { registry?.isRegistered(owner: owner) ?? false }
  private var lastExplicitError: String?
  var registrationError: String? {
    registry?.restorationError(for: owner) ?? lastExplicitError
  }

  init(registry: GlobalHotKeyRegistry, owner: GlobalHotKeyRegistry.Owner) {
    self.registry = registry
    self.owner = owner
  }

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    let result =
      registry?.registerCommand(owner: owner, shortcut: shortcut, onTrigger: onTrigger)
      ?? (false, "全局快捷键注册器不可用。")
    lastExplicitError = result.error
    return result.registered
  }

  func unregister() {
    registry?.unregister(owner: owner)
    lastExplicitError = nil
  }
}

@MainActor
private final class GlobalWindowLayoutHotKeyAdapter: WindowLayoutHotKeyControlling {
  weak var registry: GlobalHotKeyRegistry?

  init(registry: GlobalHotKeyRegistry) { self.registry = registry }

  func registerPicker(
    shortcut: WindowLayoutShortcut,
    onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?) {
    registry?.registerWindowLayout(owner: .windowPicker, shortcut: shortcut, onTrigger: onTrigger)
      ?? (false, "全局快捷键注册器不可用。")
  }

  func registerAction(
    _ action: WindowLayoutAction,
    shortcut: WindowLayoutShortcut,
    onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?) {
    registry?.registerWindowLayout(
      owner: .windowLayout(action), shortcut: shortcut, onTrigger: onTrigger)
      ?? (false, "全局快捷键注册器不可用。")
  }

  func replaceWindowLayoutGroup(
    picker: (shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void)?,
    bindings: [WindowLayoutAction: (
      shortcut: WindowLayoutShortcut, onTrigger: @MainActor () -> Void
    )],
    suspended: Bool,
    persist: @escaping @MainActor () -> Bool
  ) -> WindowLayoutGroupReplaceResult {
    registry?.replaceWindowLayoutGroup(
      picker: picker, bindings: bindings, suspended: suspended, persist: persist)
      ?? WindowLayoutGroupReplaceResult(
        succeeded: false, error: "全局快捷键注册器不可用。", registeredPicker: false, registeredActions: [])
  }

  func unregisterPicker() {
    registry?.unregister(owner: .windowPicker)
  }

  func unregisterAction(_ action: WindowLayoutAction) {
    registry?.unregister(owner: .windowLayout(action))
  }

  func unregisterAllWindowLayout() {
    registry?.unregisterAllWindowLayout()
  }
}
