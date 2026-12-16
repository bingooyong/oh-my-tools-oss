import AppKit
import Carbon.HIToolbox

struct ClipboardHotKey: Codable, Equatable {
  static let defaultClipboard = ClipboardHotKey(keyCode: UInt16(kVK_ANSI_1), modifiers: .command)

  let keyCode: UInt16
  private let modifierMask: UInt

  init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
    self.keyCode = keyCode
    modifierMask = modifiers.intersection(Self.supportedModifiers).rawValue
    guard isValid else { return nil }
  }

  var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierMask) }

  var isValid: Bool {
    guard Self.keyNames[keyCode] != nil,
      modifiers.isSubset(of: Self.supportedModifiers),
      !modifiers.intersection([.command, .option, .control]).isEmpty
    else { return false }

    // Let users explicitly assign plain Command-Grave to clipboard history.
    if keyCode == UInt16(kVK_ANSI_Grave), modifiers == .command { return true }

    let commonCommandKeys: Set<UInt16> = [
      UInt16(kVK_Tab), UInt16(kVK_Space), UInt16(kVK_ANSI_Grave),
      UInt16(kVK_ANSI_X), UInt16(kVK_ANSI_C), UInt16(kVK_ANSI_V), UInt16(kVK_ANSI_Q),
      UInt16(kVK_ANSI_W), UInt16(kVK_ANSI_A), UInt16(kVK_ANSI_Z), UInt16(kVK_ANSI_Comma),
    ]
    let reservedModifiers = modifiers == .command || modifiers == [.command, .shift]
    guard !(reservedModifiers && commonCommandKeys.contains(keyCode)) else { return false }
    // Spotlight's other common shortcut uses Control-Space.
    return !(keyCode == UInt16(kVK_Space) && modifiers == .control)
  }

  var keyName: String? { Self.keyNames[keyCode] }

  var quickCopyIndex: Int? {
    guard modifiers == .command, let name = keyName, let digit = Int(name),
      (1...9).contains(digit)
    else { return nil }
    return digit - 1
  }

  var displayName: String {
    let glyphs: [(NSEvent.ModifierFlags, String)] = [
      (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
    ]
    return glyphs.compactMap { modifiers.contains($0.0) ? $0.1 : nil }.joined()
      + (keyName ?? "")
  }

  var carbonModifiers: UInt32 {
    let mapping: [(NSEvent.ModifierFlags, Int)] = [
      (.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey),
    ]
    return mapping.reduce(0) { result, item in
      modifiers.contains(item.0) ? result | UInt32(item.1) : result
    }
  }

  private static let supportedModifiers: NSEvent.ModifierFlags = [
    .command, .option, .control, .shift,
  ]

  private static let keyNames: [UInt16: String] = {
    let keys = [
      kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
      kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
      kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
      kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
      kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
      kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
      kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
      kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
      kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
      kVK_ANSI_8: "8", kVK_ANSI_9: "9",
      kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
      kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
      kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
      kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
      kVK_Tab: "⇥", kVK_Space: "Space", kVK_ANSI_Grave: "`", kVK_ANSI_Comma: ",",
    ]
    return Dictionary(uniqueKeysWithValues: keys.map { (UInt16($0.key), $0.value) })
  }()
}

enum ClipboardHotKeyStatus: Equatable {
  case disabled, registered, conflict, unavailable

  var message: String {
    switch self {
    case .disabled: return "未设置全局快捷键。"
    case .registered: return "全局快捷键已启用。"
    case .conflict: return "这个快捷键已被占用。可更换组合键，或从菜单打开历史。"
    case .unavailable: return "无法注册全局快捷键。仍可从菜单打开历史。"
    }
  }
}

@MainActor protocol ClipboardHotKeyRegistering: AnyObject {
  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  func stop()
}

@MainActor final class SystemClipboardHotKey: ClipboardHotKeyRegistering {
  private static let signature: OSType = 0x4450_4342
  private var handler: EventHandlerRef?
  private var registration: EventHotKeyRef?
  private var activeID: UInt32 = 0
  private var nextID: UInt32 = 0
  private var currentShortcut: ClipboardHotKey?
  private var onPress: (@MainActor () -> Void)?

  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    guard let shortcut else {
      stop()
      return .disabled
    }
    guard shortcut.isValid else { return .unavailable }
    if currentShortcut == shortcut {
      self.onPress = onPress
      return .registered
    }
    guard installHandler() else { return .unavailable }

    nextID &+= 1
    var replacement: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(shortcut.keyCode), shortcut.carbonModifiers,
      EventHotKeyID(signature: Self.signature, id: nextID), GetApplicationEventTarget(),
      UInt32(kEventHotKeyExclusive), &replacement)
    guard status == noErr, let replacement else {
      if registration == nil { removeHandler() }
      return status == eventHotKeyExistsErr ? .conflict : .unavailable
    }
    if let registration, UnregisterEventHotKey(registration) != noErr {
      _ = UnregisterEventHotKey(replacement)
      return .unavailable
    }
    registration = replacement
    activeID = nextID
    currentShortcut = shortcut
    self.onPress = onPress
    return .registered
  }

  func stop() {
    onPress = nil
    currentShortcut = nil
    if let registration { _ = UnregisterEventHotKey(registration) }
    registration = nil
    removeHandler()
  }

  // The application event target delivers on the main run loop. A queued task carries only the ID.
  private func installHandler() -> Bool {
    guard handler == nil else { return true }
    var event = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    return InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, userData in
        guard let event, let userData, Thread.isMainThread else {
          return OSStatus(eventNotHandledErr)
        }
        var identifier = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
          nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
        guard status == noErr else { return status }
        return MainActor.assumeIsolated {
          let owner = Unmanaged<SystemClipboardHotKey>.fromOpaque(userData).takeUnretainedValue()
          guard identifier.signature == SystemClipboardHotKey.signature,
            identifier.id == owner.activeID,
            owner.onPress != nil
          else { return OSStatus(eventNotHandledErr) }
          let eventID = identifier.id
          Task { @MainActor [weak owner] in
            guard let owner, owner.activeID == eventID else { return }
            owner.onPress?()
          }
          return noErr
        }
      }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
  }

  private func removeHandler() {
    if let handler { _ = RemoveEventHandler(handler) }
    handler = nil
  }
}
