import AppKit
import Carbon.HIToolbox
import DevPilotCore
import Foundation

private struct HarnessFailure: Error {
  let message: String
}

@MainActor private final class OwnedHotKey {
  private var reference: EventHotKeyRef?

  func register(_ shortcut: ClipboardHotKey, id: UInt32) -> OSStatus {
    precondition(reference == nil)
    return RegisterEventHotKey(
      UInt32(shortcut.keyCode), shortcut.carbonModifiers,
      EventHotKeyID(signature: 0x4450_4846, id: id), GetApplicationEventTarget(),
      UInt32(kEventHotKeyExclusive), &reference)
  }

  func release() -> OSStatus {
    guard let reference else { return noErr }
    self.reference = nil
    return UnregisterEventHotKey(reference)
  }
}

@main struct NativeClipboardHotKeyHarness {
  @MainActor static func main() async {
    do {
      try await run()
    } catch let failure as HarnessFailure {
      writeReport(["result": "FAIL", "failure": failure.message])
      exit(EXIT_FAILURE)
    } catch {
      writeReport(["result": "FAIL", "failure": String(describing: error)])
      exit(EXIT_FAILURE)
    }
  }

  @MainActor private static func run() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    var assertions: [String] = []
    var statuses: [[String: Any]] = []
    func check(_ condition: Bool, _ label: String) throws {
      guard condition else { throw HarnessFailure(message: label) }
      assertions.append(label)
    }

    // Probe only uncommon fixture shortcuts. No production shortcut is registered here.
    let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    let probe = OwnedHotKey()
    defer { _ = probe.release() }
    func findAvailable(_ keyCodes: [Int], count: Int) throws -> [ClipboardHotKey] {
      var available: [ClipboardHotKey] = []
      for (index, keyCode) in keyCodes.enumerated() {
        guard let shortcut = ClipboardHotKey(keyCode: UInt16(keyCode), modifiers: modifiers)
        else { throw HarnessFailure(message: "fixture shortcut is valid") }
        let status = probe.register(shortcut, id: UInt32(index + 1))
        statuses.append([
          "step": "findAvailable", "shortcut": shortcut.displayName, "osStatus": status,
        ])
        if status == noErr {
          try check(probe.release() == noErr, "availability probe releases its registration")
          available.append(shortcut)
        }
        if available.count == count { break }
      }
      guard available.count == count else {
        throw HarnessFailure(
          message: "insufficient unused fixture shortcuts in this GUI session")
      }
      return available
    }

    let available = try findAvailable([kVK_F17, kVK_F18, kVK_F19, kVK_F20], count: 2)
    let original = available[0]
    let replacement = available[1]
    let system = SystemClipboardHotKey()
    defer { system.stop() }
    let holder = OwnedHotKey()
    defer { _ = holder.release() }
    var originalCallbacks = 0
    var replacementCallbacks = 0
    var rejectedCallbacks = 0

    try check(
      system.replace(with: original) { originalCallbacks += 1 } == .registered,
      "product adapter registers an exclusive Carbon shortcut")
    let duplicate = probe.register(original, id: 20)
    statuses.append(["step": "duplicateOriginal", "osStatus": duplicate])
    try check(
      duplicate == eventHotKeyExistsErr, "duplicate Carbon registration reports actual conflict")
    try check(
      holder.register(replacement, id: 21) == noErr,
      "independent holder owns the prospective replacement shortcut")
    try check(
      system.replace(with: replacement) { rejectedCallbacks += 1 } == .conflict,
      "product adapter maps real exclusive registration failure to conflict")
    let retained = probe.register(original, id: 22)
    statuses.append(["step": "originalAfterConflict", "osStatus": retained])
    try check(
      retained == eventHotKeyExistsErr, "failed replacement preserves the original registration")

    // These are direct Carbon event deliveries, not physical global shortcut presses.
    try check(sendSyntheticEvent(id: 1) == noErr, "current Carbon event ID is accepted")
    await drainMainActor()
    try check(
      originalCallbacks == 1 && rejectedCallbacks == 0,
      "failed replacement preserves the original callback")
    try check(
      holder.release() == noErr,
      "independent holder releases the prospective replacement shortcut")
    try check(
      system.replace(with: replacement) { replacementCallbacks += 1 } == .registered,
      "product adapter replaces the shortcut after the conflict is released")
    let releasedOriginal = probe.register(original, id: 23)
    statuses.append(["step": "originalAfterReplacement", "osStatus": releasedOriginal])
    try check(
      releasedOriginal == noErr, "successful replacement frees the original Carbon shortcut")
    try check(probe.release() == noErr, "post-replacement probe releases its registration")
    let heldReplacement = probe.register(replacement, id: 24)
    statuses.append(["step": "replacementIsExclusive", "osStatus": heldReplacement])
    try check(heldReplacement == eventHotKeyExistsErr, "replacement remains exclusively registered")

    try check(
      sendSyntheticEvent(id: 1) == eventNotHandledErr,
      "stale Carbon event ID is rejected after replacement")
    await drainMainActor()
    try check(originalCallbacks == 1, "stale event cannot invoke the original callback")
    try check(sendSyntheticEvent(id: 3) == noErr, "replacement Carbon event ID is accepted")
    await drainMainActor()
    try check(replacementCallbacks == 1, "replacement callback receives a direct Carbon event")

    try check(sendSyntheticEvent(id: 3) == noErr, "a callback can be queued before stop")
    system.stop()
    await drainMainActor()
    try check(replacementCallbacks == 1, "stop drops the queued callback")
    let releasedReplacement = probe.register(replacement, id: 25)
    statuses.append(["step": "replacementAfterStop", "osStatus": releasedReplacement])
    try check(releasedReplacement == noErr, "stop releases the Carbon shortcut")
    try check(probe.release() == noErr, "post-stop probe releases its registration")
    try check(
      sendSyntheticEvent(id: 3) == eventNotHandledErr,
      "stop removes the application event handler")
    try check(
      system.replace(with: original) { originalCallbacks += 1 } == .registered,
      "product adapter can register again after stop")
    try check(
      system.replace(with: nil) { rejectedCallbacks += 1 } == .disabled,
      "removing the shortcut reports disabled")
    let removed = probe.register(original, id: 26)
    statuses.append(["step": "originalAfterRemove", "osStatus": removed])
    try check(removed == noErr, "removing the shortcut frees its Carbon registration")
    try check(probe.release() == noErr, "final probe releases its registration")
    system.stop()
    system.stop()
    try check(rejectedCallbacks == 0, "conflicting and disabled callbacks are never invoked")
    // SmartBreakShortcut supports function keys through F12. Use only probed four-modifier chords.
    let keys = try findAvailable([kVK_F12, kVK_F11, kVK_F10, kVK_F9, kVK_F8], count: 3)
    let shortcuts = keys.map {
      SmartBreakShortcut(
        keyCode: $0.keyCode, command: true, shift: true, option: true, control: true)
    }
    let registry = GlobalHotKeyRegistry()
    defer { registry.shutdown() }
    let clipboard = registry.makeClipboardAdapter()
    let workbench = registry.makeQuickCommandAdapter()
    let fileSearch = registry.makeFileSearchAdapter()
    var calls: [String] = []
    try check(
      clipboard.replace(with: keys[0]) { calls.append("clipboard") } == .registered,
      "shared registry registers the clipboard shortcut")
    try check(
      workbench.register(shortcut: shortcuts[1]) { calls.append("workbench") },
      "shared registry registers the workbench shortcut")
    try check(
      fileSearch.register(shortcut: shortcuts[2]) { calls.append("fileSearch") },
      "shared registry registers the file search shortcut")
    try check(
      clipboard.replace(with: keys[1]) { calls.append("rejected") } == .conflict,
      "clipboard rejects the workbench shortcut")
    try check(
      !workbench.register(shortcut: shortcuts[0]) { calls.append("rejected") }
        && workbench.registrationError?.contains("DevPilot") == true,
      "workbench reports an internal conflict with the clipboard shortcut")
    try check(
      !fileSearch.register(shortcut: shortcuts[1]) { calls.append("rejected") }
        && fileSearch.registrationError?.contains("DevPilot") == true,
      "file search reports an internal conflict with the workbench shortcut")
    // A fresh GlobalHotKeyRegistry assigns DPHK IDs in registration order, starting at 1.
    for (index, key) in keys.enumerated() {
      let id = UInt32(index + 1)
      try check(
        probe.register(key, id: 30 + id) == eventHotKeyExistsErr,
        "registry keeps \(key.displayName) exclusively registered after conflicts")
      try check(
        sendSyntheticEvent(id: id, signature: 0x4450_484B) == noErr,
        "registry accepts the original Carbon event for \(key.displayName)")
    }
    await drainMainActor()
    try check(
      calls == ["clipboard", "workbench", "fileSearch"],
      "each original shortcut still invokes only its own callback after duplicate assignments")
    registry.shutdown()
    for key in keys {
      try check(
        probe.register(key, id: 40) == noErr && probe.release() == noErr,
        "registry shutdown frees \(key.displayName)")
    }
    try check(
      NSApp.windows.isEmpty && NSApp.activationPolicy() == .prohibited,
      "fixture completes without creating or activating a window")

    writeReport([
      "result": "PASS",
      "bundleID": Bundle.main.bundleIdentifier ?? "unbundled",
      "os": ProcessInfo.processInfo.operatingSystemVersionString,
      "assertions": assertions,
      "carbonRegistrationStatuses": statuses,
      "shortcuts": [original.displayName, replacement.displayName],
      "registryShortcuts": keys.map(\.displayName),
      "actualCarbonRegistration": true,
      "callbackEvidence": "synthetic Carbon events sent directly to the application event target",
      "physicalGlobalKeyPressVerified": false,
      "activatedWindows": false,
    ])
  }

  @MainActor private static func drainMainActor() async {
    for _ in 0..<4 { await Task.yield() }
  }

  @MainActor private static func sendSyntheticEvent(
    id: UInt32, signature: OSType = 0x4450_4342
  ) -> OSStatus {
    var event: EventRef?
    let creation = CreateEvent(
      nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0,
      EventAttributes(kEventAttributeUserEvent), &event)
    guard creation == noErr, let event else { return creation }
    defer { ReleaseEvent(event) }
    var identifier = EventHotKeyID(signature: signature, id: id)
    let parameter = SetEventParameter(
      event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
      MemoryLayout<EventHotKeyID>.size, &identifier)
    guard parameter == noErr else { return parameter }
    return SendEventToEventTarget(event, GetApplicationEventTarget())
  }

  private static func writeReport(_ report: [String: Any]) {
    guard
      let data = try? JSONSerialization.data(
        withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    else { return }
    print(String(decoding: data, as: UTF8.self))
  }
}
