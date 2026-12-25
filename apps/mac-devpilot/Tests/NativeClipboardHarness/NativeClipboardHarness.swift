import AppKit
import Carbon.HIToolbox
import Combine
import DevPilotCore
import Foundation
import os

@MainActor private final class FakePasteboard: ClipboardPasteboard {
  private var count = 0
  private var text: Data?
  private var imagePayload: ClipboardImagePayload?
  private var marker: Data?
  var permission = ClipboardPermission.allowed
  var metadataResult: ClipboardBoardMetadata?
  var metadataUnavailable = false
  var onRead: (() -> Void)?
  var onMetadata: (() -> Void)?
  var writeSucceeds = true
  private(set) var versionReads = 0
  private(set) var metadataReads = 0
  private(set) var textReads = 0
  private(set) var imageReads = 0

  var changeCount: Int {
    versionReads += 1
    return count
  }

  func replace(with value: Data, metadata: ClipboardBoardMetadata? = nil, marker: Data? = nil) {
    count += 1
    text = value
    imagePayload = nil
    self.marker = marker
    metadataResult =
      metadata ?? ClipboardBoardMetadata(itemTypes: [["public.utf8-plain-text"]], boardTypes: [])
  }

  func replace(
    with value: ClipboardImage, metadata: ClipboardBoardMetadata? = nil, marker: Data? = nil
  ) {
    count += 1
    text = nil
    imagePayload = .canonical(value)
    self.marker = marker
    metadataResult =
      metadata ?? ClipboardBoardMetadata(itemTypes: [["public.png"]], boardTypes: [])
  }

  /// Publishes raw, undecoded image bytes so the capture path has to normalize them itself.
  func replace(
    withRawImageData value: Data, metadata: ClipboardBoardMetadata? = nil, marker: Data? = nil
  ) {
    count += 1
    text = nil
    imagePayload = .raw(value)
    self.marker = marker
    metadataResult =
      metadata ?? ClipboardBoardMetadata(itemTypes: [["public.tiff"]], boardTypes: [])
  }

  func snapshot() -> ClipboardBoardSnapshot? {
    metadataReads += 1
    onMetadata?()
    guard !metadataUnavailable, let metadata = metadataResult else { return nil }
    let capturedText = text
    let capturedImagePayload = imagePayload
    let capturedMarker = marker
    return ClipboardBoardSnapshot(
      metadata: metadata,
      readText: {
        self.textReads += 1
        self.onRead?()
        return capturedText
      },
      readImagePayload: {
        self.imageReads += 1
        self.onRead?()
        return capturedImagePayload
      },
      readRestoreMarker: { capturedMarker })
  }

  func restore(text: String, marker: Data) -> Int? {
    guard writeSucceeds else { return nil }
    replace(
      with: Data(text.utf8),
      metadata: ClipboardBoardMetadata(
        itemTypes: [
          ["public.utf8-plain-text", SystemClipboardPasteboard.restoreMarkerType.rawValue]
        ],
        boardTypes: []),
      marker: marker)
    return count
  }

  func restore(image: ClipboardImage, marker: Data) -> Int? {
    guard writeSucceeds else { return nil }
    replace(
      with: image,
      metadata: ClipboardBoardMetadata(
        itemTypes: [
          ["public.png", SystemClipboardPasteboard.restoreMarkerType.rawValue]
        ],
        boardTypes: []),
      marker: marker)
    return count
  }
}

private final class FixtureClipboardDefaults: UserDefaults {
  var rejectWrites = false

  override func set(_ value: Any?, forKey key: String) {
    guard !rejectWrites else { return }
    super.set(value, forKey: key)
  }
}

private final class FixtureBodyProvider: NSObject, NSPasteboardItemDataProvider {
  private let lock = NSLock()
  private var reads = 0
  var readCount: Int { lock.withLock { reads } }

  func pasteboard(
    _ pasteboard: NSPasteboard?, item: NSPasteboardItem,
    provideDataForType type: NSPasteboard.PasteboardType
  ) {
    lock.withLock { reads += 1 }
    _ = item.setData(Data("replacement fixture text".utf8), forType: type)
  }
}

@MainActor private final class FakeHotKey: ClipboardHotKeyRegistering {
  var nextFailure: ClipboardHotKeyStatus?
  private(set) var shortcut: ClipboardHotKey?
  private var handler: (@MainActor () -> Void)?

  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    guard let shortcut else {
      stop()
      return .disabled
    }
    if let nextFailure { return nextFailure }
    self.shortcut = shortcut
    handler = onPress
    return .registered
  }

  func stop() {
    shortcut = nil
    handler = nil
  }

  func press() { handler?() }
}

@MainActor private final class FakeSource {
  var bundleID: String? = "org.example.editor"
}

/// Counts how often the main actor gets scheduled, so a blocking capture is observable.
@MainActor private final class MainActorHeartbeat {
  private(set) var ticks = 0
  private var task: Task<Void, Never>?

  func start() {
    task = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(1))
        self?.ticks += 1
      }
    }
  }

  func stop() {
    task?.cancel()
    task = nil
  }
}

private struct AssertionFailure: Error {
  let label: String
}

@main struct NativeClipboardHarness {
  @MainActor static func main() async {
    do {
      try await run()
    } catch let failure as AssertionFailure {
      print("FAIL: \(failure.label)")
      exit(EXIT_FAILURE)
    } catch {
      print("FAIL: clipboard fixture I/O")
      exit(EXIT_FAILURE)
    }
  }

  @MainActor private static func run() async throws {
    let identity = UUID().uuidString
    let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
      "DevPilot-Clipboard-\(identity)", isDirectory: true)
    let suiteName = "com.bingooyong.devpilot.clipboard-fixture.\(identity)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
      throw AssertionFailure(label: "unique defaults suite")
    }
    try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: false)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: fixtureRoot)
    }

    var assertions = [String]()
    func check(_ condition: @autoclosure () -> Bool, _ label: String) throws {
      guard condition() else { throw AssertionFailure(label: label) }
      assertions.append(label)
    }

    assertions.append(contentsOf: try await verifyPreferences(at: fixtureRoot))
    try saveSessionFixture(defaults)
    let clipboardDirectory = fixtureRoot.appendingPathComponent("Clipboard", isDirectory: true)
    let board = FakePasteboard()
    let hotKey = FakeHotKey()
    let source = FakeSource()
    let controller = ClipboardController(
      directory: clipboardDirectory, defaults: defaults, pasteboard: board, hotKey: hotKey,
      frontmost: { source.bundleID }, automaticMonitoring: false)
    defer { controller.shutdown() }

    board.replace(with: Data("preexisting".utf8))
    controller.start()
    try check(
      controller.hotKeyStatus == .registered && controller.activeShortcut?.displayName == "⌘1"
        && hotKey.shortcut == controller.settings.shortcut && hotKey.shortcut?.quickCopyIndex == 0,
      "explicit session fixture registers Command-1 independently of capture")
    await controller.pollNow()
    try check(
      board.versionReads == 0 && board.metadataReads == 0 && board.textReads == 0,
      "explicit disabled path makes no board calls")
    try check(
      !FileManager.default.fileExists(atPath: clipboardDirectory.path),
      "explicit session mode creates no history directory")

    controller.setCaptureEnabled(true)
    var publications = 0
    let observation = controller.objectWillChange.sink { publications += 1 }
    defer { observation.cancel() }
    for _ in 0..<4 { await controller.pollNow() }
    try check(
      board.metadataReads == 0 && board.textReads == 0 && controller.entries.isEmpty,
      "enable uses only a version baseline")
    try check(publications == 0, "unchanged baseline makes no UI publications")

    let original = "\u{feff}   剪贴板 👨🏽‍💻 e\u{301}\r\n  "
    board.replace(with: Data(original.utf8))
    await controller.pollNow()
    guard let originalID = controller.entries.first?.id else {
      throw AssertionFailure(label: "capture stores eligible text")
    }
    try check(
      controller.entries.first?.text.utf8.elementsEqual(original.utf8) == true,
      "capture preserves original UTF-8 bytes")
    try check(
      controller.entries.first?.sourceBundleID == "org.example.editor",
      "stable source candidate is shown")
    try check(
      controller.filteredEntries(query: "剪贴", pinnedOnly: false).count == 1,
      "search finds Chinese substring")

    let beforeProtected = board.textReads
    board.replace(
      with: Data("concealed synthetic".utf8),
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.utf8-plain-text"]], boardTypes: ["org.nspasteboard.ConcealedType"]))
    await controller.pollNow()
    board.replace(
      with: Data("multiple items".utf8),
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.utf8-plain-text"], ["org.nspasteboard.ConcealedType"]], boardTypes: [])
    )
    await controller.pollNow()
    board.replace(
      with: Data("file with text representation".utf8),
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.utf8-plain-text", "public.file-url"]], boardTypes: []))
    await controller.pollNow()
    try check(
      board.textReads == beforeProtected,
      "protected and nontext representations are skipped before body")

    source.bundleID = "com.apple.Passwords"
    board.replace(with: Data("protected source synthetic".utf8))
    await controller.pollNow()
    try check(board.textReads == beforeProtected, "default excluded app is rejected before body")
    source.bundleID = "org.example.editor"
    await controller.pollNow()
    controller.updateExclusions(["org.example.other"])
    board.onMetadata = { source.bundleID = "org.example.other" }
    board.replace(with: Data("source changed during metadata".utf8))
    await controller.pollNow()
    board.onMetadata = nil
    try check(
      board.textReads == beforeProtected, "late excluded source candidate is rejected before body")
    source.bundleID = "org.example.editor"
    await controller.pollNow()

    board.replace(with: Data("-----BEGIN PRIVATE KEY-----\nSYNTHETIC\n".utf8))
    await controller.pollNow()
    board.replace(with: Data(repeating: 65, count: ClipboardCapturePolicy.maximumTextBytes + 1))
    await controller.pollNow()
    board.replace(with: Data([255, 254]))
    await controller.pollNow()
    try check(
      controller.entries.count == 1, "credential, oversized and invalid UTF-8 values are discarded")

    board.replace(with: Data("discard raced version".utf8))
    board.onRead = {
      board.onRead = nil
      board.replace(with: Data("stable successor".utf8))
    }
    await controller.pollNow()
    try check(
      controller.entries.count == 1, "reading during a version change discards the old text")
    await controller.pollNow()
    try check(
      controller.entries.contains(where: { $0.text == "stable successor" }),
      "the stable successor remains eligible")

    let beforeRestore = board.textReads
    try check(controller.copy(id: originalID), "explicit history write reports success")
    try await Task.sleep(for: .milliseconds(3100))
    await controller.pollNow()
    try check(
      board.textReads == beforeRestore, "delayed sample still skips the exact self write")
    try check(controller.copy(id: originalID), "second explicit history write succeeds")
    board.replace(with: Data("external after restore".utf8))
    await controller.pollNow()
    try check(
      controller.entries.contains(where: { $0.text == "external after restore" }),
      "a later external copy is not swallowed")
    board.writeSucceeds = false
    try check(
      !controller.copy(id: originalID) && controller.operationStatus?.isError == true,
      "pasteboard failure is visible")
    board.writeSucceeds = true

    controller.pauseFor15Minutes()
    let pausedReads = board.versionReads
    board.replace(with: Data("during pause".utf8))
    await controller.pollNow()
    try check(
      controller.captureStatus == .paused && board.versionReads == pausedReads,
      "paused capture makes no board calls")
    controller.retryCapture()
    await controller.pollNow()
    try check(
      !controller.entries.contains(where: { $0.text == "during pause" }),
      "manual resume refreshes the baseline")

    board.permission = .denied
    let priorMetadata = board.metadataReads
    board.replace(with: Data("denied synthetic".utf8))
    await controller.pollNow()
    try check(
      controller.captureStatus == .permissionDenied && board.metadataReads == priorMetadata,
      "denial stops before metadata and body")

    board.permission = .ask
    controller.retryCapture()
    let beforePermissionAttempt = board.textReads
    board.replace(
      with: Data("concealed synthetic before permission".utf8),
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.utf8-plain-text"]], boardTypes: ["org.nspasteboard.ConcealedType"]))
    await controller.pollNow()
    try check(
      controller.captureStatus == .monitoring && board.textReads == beforePermissionAttempt,
      "filtered metadata does not consume the explicit permission attempt")
    board.onRead = { board.permission = .allowed }
    board.replace(with: Data("eligible after filtered metadata".utf8))
    await controller.pollNow()
    board.onRead = nil
    try check(
      controller.captureStatus == .monitoring && board.textReads == beforePermissionAttempt + 1
        && controller.entries.first?.text == "eligible after filtered metadata",
      "the first eligible body can use the pending permission attempt")

    board.permission = .ask
    controller.retryCapture()
    board.metadataUnavailable = true
    board.replace(with: Data("ambiguous permission".utf8))
    await controller.pollNow()
    let failedMetadata = board.metadataReads
    await controller.pollNow()
    try check(
      controller.captureStatus == .readUnavailable && board.metadataReads == failedMetadata,
      "ambiguous access pauses repeated attempts")
    board.metadataUnavailable = false
    board.permission = .allowed
    controller.retryCapture()
    let priorReads = board.textReads
    board.onMetadata = { board.permission = .ask }
    board.replace(with: Data("permission changes after metadata".utf8))
    await controller.pollNow()
    board.onMetadata = nil
    try check(
      controller.captureStatus == .readUnavailable && board.textReads == priorReads,
      "revocation to ask after metadata stops before body")

    controller.retryCapture()
    let beforeAmbiguousBody = board.textReads
    board.replace(with: Data("ambiguous body synthetic".utf8))
    await controller.pollNow()
    board.replace(with: Data("later ambiguous change".utf8))
    await controller.pollNow()
    try check(
      controller.captureStatus == .readUnavailable && board.textReads == beforeAmbiguousBody + 1
        && !controller.entries.contains { $0.text == "ambiguous body synthetic" },
      "a pending permission attempt cannot publish unresolved data or repeat automatically")

    board.permission = .allowed
    controller.retryCapture()
    let beforeRevocation = board.metadataReads
    board.permission = .ask
    board.replace(with: Data("revoked between ticks".utf8))
    await controller.pollNow()
    try check(
      controller.captureStatus == .readUnavailable && board.metadataReads == beforeRevocation,
      "revocation after an allowed baseline requires a new user request")

    board.permission = .allowed
    controller.retryCapture()
    board.onRead = {
      board.onRead = nil
      controller.pauseFor15Minutes()
    }
    board.replace(with: Data("pause during an in-flight read".utf8))
    await controller.pollNow()
    try check(
      controller.captureStatus == .paused
        && !controller.entries.contains { $0.text == "pause during an in-flight read" },
      "pause invalidates a read before repository submission")

    guard let priorKey = ClipboardHotKey(keyCode: 8, modifiers: [.control, .option]),
      let graveKey = ClipboardHotKey(keyCode: UInt16(kVK_ANSI_Grave), modifiers: .command)
    else { throw AssertionFailure(label: "fixture hotkeys are valid") }
    try check(
      graveKey.keyCode == 50 && graveKey.displayName == "⌘`"
        && graveKey.carbonModifiers == UInt32(cmdKey) && graveKey.quickCopyIndex == nil,
      "Command-Grave uses ANSI key 50 with Command and opens history without a digit action")
    try check(
      ClipboardHotKey(keyCode: graveKey.keyCode, modifiers: [.command, .shift]) == nil
        && ClipboardHotKey(keyCode: graveKey.keyCode, modifiers: []) == nil,
      "Command-Shift-Grave remains reserved and unmodified Grave is rejected")
    var opened = 0
    controller.onOpenPanel = { opened += 1 }
    controller.setHotKey(priorKey)
    hotKey.press()
    hotKey.nextFailure = .conflict
    controller.setHotKey(graveKey)
    hotKey.press()
    try check(
      opened == 2 && controller.hotKeyStatus == .conflict
        && controller.activeShortcut == priorKey
        && controller.settings.shortcut == priorKey
        && hotKey.shortcut == priorKey,
      "a Command-Grave conflict preserves the previous shortcut and callback")
    try check(
      ClipboardHotKey(keyCode: 8, modifiers: .command) == nil,
      "the common Command-C combination is reserved")
    let preferences = ClipboardPreferences(defaults: defaults)
    try check(
      preferences.load().settings.shortcut == priorKey,
      "custom clipboard shortcut survives reload and a conflicting edit")
    hotKey.nextFailure = nil
    controller.setHotKey(graveKey)
    hotKey.press()
    try check(
      opened == 3 && controller.hotKeyStatus == .registered
        && controller.activeShortcut == graveKey && hotKey.shortcut == graveKey
        && !preferences.load().needsReset && preferences.load().settings.shortcut == graveKey,
      "Command-Grave opens history and round-trips through v1 clipboard preferences")
    controller.shutdown()
    let stoppedReads = board.versionReads
    hotKey.press()
    await controller.pollNow()
    try check(
      opened == 3 && hotKey.shortcut == nil && board.versionReads == stoppedReads
        && controller.captureStatus == .disabled && controller.hotKeyStatus == .disabled,
      "shutdown removes callback and disables sampling")

    let reloaded = ClipboardController(
      directory: clipboardDirectory, defaults: defaults, pasteboard: board, hotKey: hotKey,
      automaticMonitoring: false)
    defer { reloaded.shutdown() }
    reloaded.onOpenPanel = { opened += 1 }
    reloaded.start()
    hotKey.press()
    try check(
      opened == 4 && reloaded.hotKeyStatus == .registered && reloaded.activeShortcut == graveKey,
      "startup registers the saved Command-Grave shortcut and routes its callback")
    reloaded.setHotKey(nil)
    hotKey.press()
    try check(
      !preferences.load().needsReset && preferences.load().settings.shortcut == nil
        && hotKey.shortcut == nil && reloaded.hotKeyStatus == .disabled && opened == 4,
      "removing the shortcut survives reload without reapplying the fresh default")
    reloaded.shutdown()

    let damaged = Data("unsupported preference payload".utf8)
    defaults.set(damaged, forKey: ClipboardPreferences.key)
    let rejected = ClipboardController(
      directory: clipboardDirectory, defaults: defaults, pasteboard: board, hotKey: hotKey,
      automaticMonitoring: false)
    rejected.start()
    defer { rejected.shutdown() }
    try check(
      rejected.preferencesNeedReset && rejected.captureStatus == .settingsUnavailable
        && defaults.data(forKey: ClipboardPreferences.key) == damaged
        && !rejected.settings.captureEnabled && rejected.hotKeyStatus == .disabled
        && hotKey.shortcut == nil,
      "a damaged payload remains intact and capture stays unavailable")
    rejected.resetPreferences()
    try check(
      !preferences.load().needsReset && preferences.load().settings == rejected.settings
        && rejected.activeShortcut?.displayName == "⌘1"
        && hotKey.shortcut == rejected.activeShortcut
        && !rejected.settings.captureEnabled && rejected.settings.storageMode == .session
        && rejected.settings.retention == .week,
      "explicit reset restores the default shortcut immediately and leaves capture off")
    try check(
      !FileManager.default.fileExists(atPath: clipboardDirectory.path),
      "operation fixture never persisted history")

    let center = NotificationCenter()
    let session = ClipboardController(
      directory: clipboardDirectory, defaults: defaults, pasteboard: board, hotKey: FakeHotKey(),
      frontmost: { source.bundleID }, workspaceCenter: center)
    session.start()
    session.setCaptureEnabled(true)
    center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    let beforeSuspension = board.versionReads
    board.replace(with: Data("inactive session fixture".utf8))
    center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    await session.pollNow()
    try check(
      session.captureStatus == .sessionUnavailable && board.versionReads == beforeSuspension,
      "session activation while screens sleep does not resume sampling")
    center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    await session.pollNow()
    try check(
      session.captureStatus == .monitoring && session.entries.isEmpty,
      "session and screen recovery establish a fresh baseline")
    let beforeSourceRace = board.textReads
    board.onMetadata = {
      for app in ["com.apple.Passwords", "org.example.editor"] {
        source.bundleID = app
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
      }
    }
    board.replace(with: Data("transient excluded source".utf8))
    await session.pollNow()
    board.onMetadata = nil
    try check(
      board.textReads == beforeSourceRace && session.entries.isEmpty,
      "an excluded application activated during metadata rejects the body after switching back")
    session.setCaptureEnabled(false)
    session.shutdown()

    let failedDiskDirectory = fixtureRoot.appendingPathComponent("failed-store")
    let damagedStore = Data("inaccessible fixture".utf8)
    try damagedStore.write(to: failedDiskDirectory)
    let failedDisk = ClipboardController(
      directory: failedDiskDirectory, defaults: defaults, pasteboard: board, hotKey: hotKey,
      automaticMonitoring: false)
    failedDisk.start()
    defer { failedDisk.shutdown() }
    await failedDisk.setStorageMode(.disk)
    try check(
      failedDisk.storageFault && failedDisk.captureStatus == .disabled
        && failedDisk.operationStatus?.isError == true,
      "storage recovery remains visible while capture is disabled")
    await failedDisk.setStorageMode(.session)
    await failedDisk.setStorageMode(.session, confirming: [])
    await failedDisk.setStorageMode(.disk)
    let preservedStore = try Data(contentsOf: failedDiskDirectory)
    try check(
      failedDisk.storageFault && failedDisk.settings.storageMode == .disk
        && failedDisk.operationStatus?.message.contains("重试本机存储") == true
        && preservedStore == damagedStore,
      "failed exit and retry preserve the unavailable store and disk recovery actions")
    try FileManager.default.removeItem(at: failedDiskDirectory)
    do {
      let recovered = ClipboardHistoryRepository(directory: failedDiskDirectory)
      try await recovered.setMode(.disk)
      try await recovered.setRetention(.forever)
      try await recovered.record(text: "restored fixture")
    }
    await failedDisk.setStorageMode(.disk)
    await failedDisk.resetDisk()
    try check(
      !failedDisk.storageFault && failedDisk.settings.retention == .forever
        && failedDisk.entries.map(\.text) == ["restored fixture"] && failedDisk.diskUsage != nil
        && ClipboardPreferences(defaults: defaults).load().settings.retention == .forever,
      "retry restores permanent data and a stale reset cannot clear the recovered library")

    let maintenanceSuiteName = suiteName + ".retention"
    guard let maintenanceDefaults = FixtureClipboardDefaults(suiteName: maintenanceSuiteName) else {
      throw AssertionFailure(label: "retention fixture defaults")
    }
    defer { maintenanceDefaults.removePersistentDomain(forName: maintenanceSuiteName) }
    try saveSessionFixture(maintenanceDefaults)
    let maintenanceBoard = FakePasteboard()
    let maintenanceDirectory = fixtureRoot.appendingPathComponent("expiry")
    let retentionDate = OSAllocatedUnfairLock(initialState: Date())
    let maintained = ClipboardController(
      directory: maintenanceDirectory, defaults: maintenanceDefaults, pasteboard: maintenanceBoard,
      hotKey: FakeHotKey(), automaticMonitoring: false,
      retentionClock: { retentionDate.withLock { $0 } }, maintenanceInterval: .milliseconds(50))
    maintained.start()
    defer { maintained.shutdown() }
    await maintained.setStorageMode(.disk)
    maintained.setCaptureEnabled(true)
    maintenanceBoard.replace(with: Data("expiring fixture history".utf8))
    await maintained.pollNow()
    guard let expiring = maintained.entries.first, expiring.isPersisted else {
      throw AssertionFailure(label: "retention fixture entry captured")
    }
    maintained.enqueuePaste(expiring)
    maintained.setCaptureEnabled(false)
    let readsBeforeMaintenance = maintenanceBoard.versionReads
    retentionDate.withLock { $0.addTimeInterval(ClipboardRetention.week.interval) }
    try check(!maintained.copy(id: expiring.id), "copy rejects an expired item before maintenance")
    try check(
      maintained.actionText(for: expiring) == nil, "expired action rejected before maintenance")
    let maintenanceDeadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !maintained.entries.isEmpty, ContinuousClock.now < maintenanceDeadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    try check(
      maintained.entries.isEmpty && maintenanceBoard.versionReads == readsBeforeMaintenance,
      "retention prunes history while capture is disabled without accessing the pasteboard")

    maintenanceDefaults.rejectWrites = true
    await maintained.setRetention(.forever)
    await maintained.reloadHistory()
    maintained.retryStoragePreferences()
    try check(
      maintained.storagePreferencesPending && maintained.settings.retention == .forever
        && maintained.operationStatus?.isError == true
        && ClipboardPreferences(defaults: maintenanceDefaults).load().settings.retention == .week,
      "failed preferences keep effective permanent retention and a retryable warning")
    maintenanceDefaults.rejectWrites = false
    maintained.retryStoragePreferences()
    try check(
      !maintained.storagePreferencesPending && maintained.operationStatus?.isError == false
        && ClipboardPreferences(defaults: maintenanceDefaults).load().settings.retention
          == .forever,
      "retry persists the effective policy without changing the library")
    maintained.setCaptureEnabled(true)
    maintenanceBoard.replace(with: Data("https://example.com/library".utf8))
    await maintained.pollNow()
    maintained.setCaptureEnabled(false)
    guard let saved = maintained.entries.first else {
      throw AssertionFailure(label: "saved library row")
    }
    try check(
      saved.isPersisted && saved.category == .link && maintained.diskUsage != nil
        && ClipboardPreferences(defaults: maintenanceDefaults).load().settings.retention
          == .forever,
      "permanent library reports disk use, source type and persisted preference")
    retentionDate.withLock { $0.addTimeInterval(400 * 86_400) }
    await maintained.reloadHistory()
    try check(maintained.copy(id: saved.id), "permanent history stays copyable beyond a year")
    let proposed = await maintained.previewRetention(.month)
    try check(proposed?.count == 1 && maintained.entries.count == 1, "preview does not delete")
    await maintained.setPinned(true, id: saved.id)
    let savedSource = saved.sourceKey
    let matches = maintained.filteredEntries(
      query: "LIBRARY", pinnedOnly: true, category: .link,
      sourceKey: savedSource, since: saved.copiedAt)
    try check(
      matches.map(\.id) == [saved.id]
        && maintained.filteredEntries(query: "", pinnedOnly: true, category: .color).isEmpty
        && maintained.filteredEntries(
          query: "", pinnedOnly: false, sourceKey: savedSource + ".other"
        )
        .isEmpty
        && maintained.filteredEntries(
          query: "", pinnedOnly: false, since: saved.copiedAt.addingTimeInterval(1)
        ).isEmpty
        && maintained.usage.categories[.link]?.count == 1
        && maintained.usage.sources[savedSource]?.count == 1,
      "source, category, pin, time and query filters intersect and counts agree")
    await maintained.setRetention(.month, confirming: proposed)
    try check(
      maintained.settings.retention == .forever && maintained.entries.count == 1
        && maintained.operationStatus?.isError == true,
      "changed cleanup requires a fresh confirmation")
    await maintained.setPinned(false, id: saved.id)
    let accepted = await maintained.previewRetention(.week)
    await maintained.setRetention(.week, confirming: accepted)
    try check(
      maintained.entries.isEmpty && maintained.settings.retention == .week,
      "confirmed downgrade applies the new retention and updates the list")

    let restartSuite = suiteName + ".restart"
    guard let restartDefaults = FixtureClipboardDefaults(suiteName: restartSuite) else {
      throw AssertionFailure(label: "restart fixture defaults")
    }
    defer { restartDefaults.removePersistentDomain(forName: restartSuite) }
    try saveSessionFixture(restartDefaults)
    let restartBoard = FakePasteboard()
    func restartController() -> ClipboardController {
      ClipboardController(
        directory: fixtureRoot.appendingPathComponent("restart"), defaults: restartDefaults,
        pasteboard: restartBoard, hotKey: FakeHotKey(), automaticMonitoring: false)
    }
    let restartID: UUID
    do {
      let first = restartController()
      first.start()
      defer { first.shutdown() }
      await first.setStorageMode(.disk)
      await first.setRetention(.day)
      first.setCaptureEnabled(true)
      restartBoard.replace(with: Data("restart fixture".utf8))
      await first.pollNow()
      guard let id = first.entries.first?.id else { throw AssertionFailure(label: "restart row") }
      restartID = id
      restartDefaults.rejectWrites = true
      await first.setRetention(.month)
      try check(
        first.settings.retention == .day && first.operationStatus?.isError == true,
        "reject an extension if the next launch would keep the shorter policy")
      await first.setStorageMode(.session, confirming: [id])
      try check(
        first.settings.storageMode == .disk && first.operationStatus?.isError == true
          && first.entries.map(\.id) == [id],
        "a rejected session preference prevents deletion and reports continued disk storage")
    }
    do {
      let second = restartController()
      second.start()
      defer { second.shutdown() }
      let deadline = ContinuousClock.now.advanced(by: .seconds(3))
      while second.isHistoryBusy, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
      }
      try check(
        second.entries.map(\.id) == [restartID] && second.settings.storageMode == .disk
          && second.settings.retention == .day && second.captureStatus == .monitoring,
        "immediate restart after failed preference writes reopens the original row and policy")
      restartDefaults.rejectWrites = false
      await second.setRetention(.month)
      await second.setStorageMode(.session, confirming: [])
      try check(
        second.entries.map(\.id) == [restartID] && second.settings.storageMode == .disk
          && second.settings.retention == .month
          && ClipboardPreferences(defaults: restartDefaults).load().settings == second.settings,
        "stale exit confirmation restores the previous disk preference and keeps the row")
      await second.setStorageMode(.session, confirming: [restartID])
      try check(
        second.entries.isEmpty && second.settings.storageMode == .session,
        "fresh exit confirmation clears the selected rows after saving session mode")
    }
    let third = restartController()
    third.start()
    defer { third.shutdown() }
    let sessionDeadline = ContinuousClock.now.advanced(by: .seconds(3))
    while third.isHistoryBusy, ContinuousClock.now < sessionDeadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    restartBoard.replace(with: Data("session only after restart".utf8))
    await third.pollNow()
    try check(
      third.settings.storageMode == .session && third.entries.first?.isPersisted == false
        && third.diskUsage == nil,
      "confirmed disk exit remains session-only on the next capture after restart")

    let librarySuite = suiteName + ".scale"
    guard let libraryDefaults = FixtureClipboardDefaults(suiteName: librarySuite) else {
      throw AssertionFailure(label: "scale fixture defaults")
    }
    defer { libraryDefaults.removePersistentDomain(forName: librarySuite) }
    let legacy = Data(
      #"{"version":1,"settings":{"captureEnabled":false,"storageMode":"session","retention":"week"}}"#
        .utf8)
    libraryDefaults.set(legacy, forKey: ClipboardPreferences.key)
    let libraryBoard = FakePasteboard()
    let library = ClipboardController(
      directory: fixtureRoot.appendingPathComponent("scale"), defaults: libraryDefaults,
      pasteboard: libraryBoard, hotKey: FakeHotKey(), frontmost: { "org.fixture.editor" },
      automaticMonitoring: false)
    library.start()
    defer { library.shutdown() }
    try check(
      !library.preferencesNeedReset && library.settings.diskLimitMiB == 128,
      "legacy preferences acquire the existing default disk limit")
    await library.setDiskLimitMiB(15)
    await library.setDiskLimitMiB(1025)
    try check(
      library.settings.diskLimitMiB == 128 && library.operationStatus?.isError == true,
      "invalid disk limits preserve the active limit")
    library.setCaptureEnabled(true)
    libraryBoard.replace(with: Data("https://example.com/session".utf8))
    await library.pollNow()
    await library.setStorageMode(.disk)
    await library.setRetention(.forever)
    libraryDefaults.rejectWrites = true
    await library.setDiskLimitMiB(64)
    try check(
      library.settings.diskLimitMiB == 128 && library.operationStatus?.isError == true,
      "disk limit preference rejection leaves the previous quota active")
    libraryDefaults.rejectWrites = false
    await library.setDiskLimitMiB(256)
    try check(
      library.settings.diskLimitMiB == 256 && library.capacityWarning == nil
        && ClipboardPreferences(defaults: libraryDefaults).load().settings.diskLimitMiB == 256,
      "custom disk limit is saved and readable")
    for index in 0..<85 {
      libraryBoard.replace(with: Data("https://example.com/row-\(index)".utf8))
      await library.pollNow()
    }
    let sourceKey = "org.fixture.editor"
    let page = await library.page(
      offset: 70, limit: 10, query: "row-", pinnedOnly: false,
      kind: nil, category: .link, sourceKey: sourceKey, since: nil)
    guard library.entries.count == 86 else {
      throw AssertionFailure(label: "scale fixture row count")
    }
    try check(
      page?.total == 85 && page?.entries.map(\.id) == Array(library.entries[70..<80]).map(\.id),
      "offset pagination follows the filtered library order beyond the first page")
    let pinnedID = library.entries[10].id
    await library.setPinned(true, id: pinnedID)
    let preview = library.cleanupRows(sourceKey: sourceKey, category: .link, includingPinned: false)
    try check(
      preview.count == 84 && preview.allSatisfy { $0.isPersisted && !$0.isPinned },
      "cleanup preview spans all pages and excludes session rows and pins")
    libraryBoard.replace(with: Data("https://example.com/extra".utf8))
    await library.pollNow()
    await library.cleanDisk(
      sourceKey: sourceKey, category: .link, includingPinned: false,
      confirming: preview)
    try check(
      library.entries.count == 87 && library.operationStatus?.isError == true,
      "new matching capture invalidates an outstanding cleanup confirmation")
    let current = library.cleanupRows(sourceKey: sourceKey, category: .link, includingPinned: false)
    await library.cleanDisk(
      sourceKey: sourceKey, category: .link, includingPinned: false,
      confirming: current)
    try check(
      library.usage.saved.count == 1 && library.usage.all.count == 2
        && library.cleanupRows(sourceKey: nil, category: nil, includingPinned: true).map(\.id) == [
          pinnedID
        ],
      "confirmed cleanup refreshes global counts and retains the pinned and session entries")

    let beforeFault = library.entries
    if let file = library.diskUsage?.fileURL {
      try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
      await library.reloadHistory()
      try check(library.storageFault, "unsafe file permissions suspend disk capture")
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      await library.setStorageMode(.disk)
      try check(
        !library.storageFault && library.entries == beforeFault
          && library.settings.diskLimitMiB == 256,
        "reopening a repaired library retains the session, saved pin and custom limit")
    } else {
      try check(false, "missing synthetic disk library")
    }

    let quotaRoot = fixtureRoot.appendingPathComponent("quota")
    // Seed size-controlled BLOBs directly. Real PNG decoding runs in the preview harness.
    do {
      let writer = ClipboardHistoryRepository(directory: quotaRoot)
      try await writer.setMode(.disk)
      try await writer.setRetention(.forever)
      for tag in [UInt8(1), UInt8(2)] {
        var body = Data(repeating: tag, count: 7_864_320)
        body.replaceSubrange(0..<8, with: [137, 80, 78, 71, 13, 10, 26, 10])
        try await writer.record(
          image: ClipboardImage(pngData: body, pixelWidth: 32, pixelHeight: 24))
      }
    }
    let quota = ClipboardController(
      directory: quotaRoot, defaults: libraryDefaults, pasteboard: FakePasteboard(),
      hotKey: FakeHotKey(), automaticMonitoring: false)
    quota.start()
    defer { quota.shutdown() }
    let quotaDeadline = ContinuousClock.now.advanced(by: .seconds(3))
    while quota.isHistoryBusy, ContinuousClock.now < quotaDeadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    await quota.setDiskLimitMiB(16)
    try check(
      quota.capacityWarning?.contains("90%") == true && quota.usage.saved.count == 2,
      "lowering the quota warns at ninety percent without removing saved rows")
    let largeRows = quota.cleanupRows(sourceKey: nil, category: .image, includingPinned: false)
    await quota.cleanDisk(
      sourceKey: nil, category: .image, includingPinned: false, confirming: largeRows)
    try check(
      quota.capacityWarning == nil && quota.entries.isEmpty,
      "reusable pages clear the warning after deleting just the matching saved images")

    var itemRequests = 0
    let unreadableSnapshot = SystemClipboardPasteboard.snapshot(boardTypes: nil) {
      itemRequests += 1
      return [NSPasteboardItem()]
    }
    try check(
      unreadableSnapshot == nil && itemRequests == 0,
      "unavailable board-level types stop before inspecting an otherwise readable item")

    let namedBoard = NSPasteboard.withUniqueName()
    defer { namedBoard.releaseGlobally() }
    let initial = NSPasteboardItem()
    let adapter = SystemClipboardPasteboard(pasteboard: { namedBoard })
    let initialText = Data("original fixture text".utf8)
    let initialMarker = Data("original fixture marker".utf8)
    guard namedBoard.name != .general,
      initial.setData(initialText, forType: .string),
      initial.setData(initialMarker, forType: SystemClipboardPasteboard.restoreMarkerType),
      namedBoard.writeObjects([initial]),
      let snapshot = adapter.snapshot()
    else { throw AssertionFailure(label: "named clipboard original snapshot") }

    let replacement = NSPasteboardItem()
    let replacementProvider = FixtureBodyProvider()
    namedBoard.clearContents()
    guard
      replacement.setDataProvider(
        replacementProvider, forTypes: [.string, SystemClipboardPasteboard.restoreMarkerType]),
      replacement.setString(
        "fixture-only", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
      namedBoard.writeObjects([replacement])
    else { throw AssertionFailure(label: "named clipboard replacement fixture") }
    let delayedText = snapshot.readText()
    let delayedMarker = snapshot.readRestoreMarker()
    try check(
      (delayedText == nil || delayedText == initialText)
        && (delayedMarker == nil || delayedMarker == initialMarker)
        && replacementProvider.readCount == 0,
      "stale snapshot never reads a replacement item's concealed body or marker")

    guard
      let fixtureA = makeSyntheticImageData(width: 24, height: 16, red: 36, green: 120, blue: 224),
      let fixtureB = makeSyntheticImageData(width: 18, height: 12, red: 220, green: 84, blue: 62)
    else { throw AssertionFailure(label: "synthetic image fixtures encoded") }
    let imageA = ClipboardImage(pngData: fixtureA.png, pixelWidth: 24, pixelHeight: 16)
    // Stored PNGs are stripped of text-bearing ancillary chunks (eXIf, tEXt, ...), so compare
    // against the sanitized bytes, never the raw fixture.
    guard let storedPNGA = ClipboardImageSanitizer.strippingTextChunks(fixtureA.png) else {
      throw AssertionFailure(label: "synthetic PNG fixture sanitizes")
    }
    let imageB = ClipboardImage(pngData: fixtureB.png, pixelWidth: 18, pixelHeight: 12)

    let imageSuiteName = suiteName + ".image"
    guard let imageDefaults = UserDefaults(suiteName: imageSuiteName) else {
      throw AssertionFailure(label: "image fixture defaults")
    }
    defer { imageDefaults.removePersistentDomain(forName: imageSuiteName) }
    try saveSessionFixture(imageDefaults)
    let imageBoard = FakePasteboard()
    let imageClock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
    let imageController = ClipboardController(
      directory: fixtureRoot.appendingPathComponent("image-fake", isDirectory: true),
      defaults: imageDefaults, pasteboard: imageBoard, hotKey: FakeHotKey(),
      frontmost: { "org.example.preview" }, automaticMonitoring: false,
      retentionClock: { imageClock.withLock { $0 } })
    imageController.start()
    defer { imageController.shutdown() }
    imageController.setCaptureEnabled(true)

    imageBoard.replace(with: imageA)
    await imageController.pollNow()
    guard let capturedImageEntry = imageController.entries.first,
      let capturedImage = capturedImageEntry.image
    else { throw AssertionFailure(label: "image capture stores public.png entry") }
    let expectedTitle =
      "Image: 24×16 (\(ClipboardEntry.formattedByteSize(storedPNGA.count)))"
    try check(
      capturedImageEntry.kind == .image && capturedImage.pixelWidth == 24
        && capturedImage.pixelHeight == 16 && capturedImage.pngData == storedPNGA
        && capturedImageEntry.displayTitle == expectedTitle
        && capturedImageEntry.searchableText.localizedCaseInsensitiveContains("image")
        && capturedImageEntry.searchableText.contains("图片")
        && imageController.filteredEntries(query: "image", pinnedOnly: false).map(\.id)
          == [capturedImageEntry.id]
        && imageController.filteredEntries(query: "图片", pinnedOnly: false).map(\.id)
          == [capturedImageEntry.id]
        && imageController.filteredEntries(query: "", pinnedOnly: false, kind: .image).map(\.id)
          == [capturedImageEntry.id],
      "image capture records dimensions, byte size, displayTitle and bilingual searchable text")

    let imageReadsBeforeBlocked = imageBoard.imageReads
    imageBoard.replace(
      with: imageB,
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.file-url", "public.tiff"]], boardTypes: []))
    await imageController.pollNow()
    imageBoard.replace(
      with: imageB,
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.png"]], boardTypes: ["org.nspasteboard.ConcealedType"]))
    await imageController.pollNow()
    imageBoard.replace(
      with: imageB,
      metadata: ClipboardBoardMetadata(
        itemTypes: [["public.png", "org.nspasteboard.ConcealedType"]], boardTypes: []))
    await imageController.pollNow()
    try check(
      imageBoard.imageReads == imageReadsBeforeBlocked && imageController.entries.count == 1,
      "Finder file-url images and concealed images are rejected before reading image bytes")

    imageController.setCaptureImagesEnabled(false)
    let imageReadsBeforeDisabled = imageBoard.imageReads
    imageBoard.replace(with: imageB)
    await imageController.pollNow()
    try check(
      imageBoard.imageReads == imageReadsBeforeDisabled && imageController.entries.count == 1,
      "captureImages false rejects public.png before reading image bytes")

    imageController.setCaptureImagesEnabled(true)
    let originalImageCopiedAt = capturedImageEntry.copiedAt
    imageClock.withLock { $0.addTimeInterval(15) }
    imageBoard.replace(with: imageA)
    await imageController.pollNow()
    try check(
      imageController.entries.count == 1
        && imageController.entries.first?.id == capturedImageEntry.id
        && imageController.entries.first?.copiedAt == originalImageCopiedAt.addingTimeInterval(15),
      "duplicate image copy updates copiedAt without duplicating the entry")

    guard
      let rawFixture = makeSyntheticImageData(
        width: 1600, height: 1200, red: 12, green: 200, blue: 96)
    else { throw AssertionFailure(label: "large raw image fixture encoded") }
    let heartbeat = MainActorHeartbeat()
    heartbeat.start()
    defer { heartbeat.stop() }
    let ticksBeforeRawCapture = heartbeat.ticks
    imageBoard.replace(
      withRawImageData: rawFixture.tiff,
      metadata: ClipboardBoardMetadata(itemTypes: [["public.tiff"]], boardTypes: []))
    await imageController.pollNow()
    let ticksDuringRawCapture = heartbeat.ticks - ticksBeforeRawCapture
    guard
      let rawCapturedEntry = imageController.entries.first(where: {
        $0.image?.pixelWidth == 1600
      }),
      let rawCapturedImage = rawCapturedEntry.image
    else { throw AssertionFailure(label: "raw TIFF capture stores a normalized image entry") }
    try check(
      rawCapturedEntry.kind == .image && rawCapturedImage.pixelHeight == 1200
        && rawCapturedImage.pngData.prefix(8).elementsEqual(
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      "raw TIFF capture normalizes to canonical PNG with the source dimensions")
    try check(
      ticksDuringRawCapture >= 3,
      "image capture normalizes off the main actor so the UI keeps scheduling")

    let realImageBoard = NSPasteboard.withUniqueName()
    defer { realImageBoard.releaseGlobally() }
    guard realImageBoard.name != .general else {
      throw AssertionFailure(label: "unique named image board")
    }
    let realImageSuiteName = suiteName + ".real-image"
    guard let realImageDefaults = UserDefaults(suiteName: realImageSuiteName) else {
      throw AssertionFailure(label: "real image fixture defaults")
    }
    defer { realImageDefaults.removePersistentDomain(forName: realImageSuiteName) }
    try saveSessionFixture(realImageDefaults)
    let realImageClock = OSAllocatedUnfairLock(
      initialState: Date(timeIntervalSince1970: 1_700_001_000))
    let realImageController = ClipboardController(
      directory: fixtureRoot.appendingPathComponent("image-real", isDirectory: true),
      defaults: realImageDefaults,
      pasteboard: SystemClipboardPasteboard(pasteboard: { realImageBoard }),
      hotKey: FakeHotKey(), frontmost: { "org.example.preview" }, automaticMonitoring: false,
      retentionClock: { realImageClock.withLock { $0 } })
    realImageController.start()
    defer { realImageController.shutdown() }
    realImageController.setCaptureEnabled(true)

    let pngItem = NSPasteboardItem()
    realImageBoard.clearContents()
    guard pngItem.setData(fixtureA.png, forType: .png), realImageBoard.writeObjects([pngItem])
    else { throw AssertionFailure(label: "named board PNG write") }
    await realImageController.pollNow()
    guard let realPNGEntry = realImageController.entries.first,
      realPNGEntry.kind == .image,
      realPNGEntry.image?.pixelWidth == 24, realPNGEntry.image?.pixelHeight == 16,
      realPNGEntry.image?.pngData == storedPNGA
    else { throw AssertionFailure(label: "named board PNG capture") }

    realImageClock.withLock { $0.addTimeInterval(5) }
    let tiffItem = NSPasteboardItem()
    realImageBoard.clearContents()
    guard tiffItem.setData(fixtureB.tiff, forType: .tiff), realImageBoard.writeObjects([tiffItem])
    else { throw AssertionFailure(label: "named board TIFF write") }
    await realImageController.pollNow()
    guard realImageController.entries.count == 2,
      let realTIFFEntry = realImageController.entries.first,
      realTIFFEntry.kind == .image,
      let normalizedTIFF = realTIFFEntry.image,
      normalizedTIFF.pixelWidth == 18, normalizedTIFF.pixelHeight == 12,
      ClipboardCapturePolicy.permitsImage(
        pngData: normalizedTIFF.pngData, pixelWidth: 18, pixelHeight: 12),
      normalizedTIFF.pngData != fixtureB.tiff
    else { throw AssertionFailure(label: "named board TIFF normalization to canonical PNG") }
    try check(
      true, "real NSPasteboard captures PNG and normalizes TIFF to canonical PNG")

    let pngRestoreCountBefore = realImageBoard.changeCount
    try check(
      realImageController.copy(id: realPNGEntry.id)
        && realImageBoard.changeCount != pngRestoreCountBefore
        && realImageBoard.data(forType: .png) == storedPNGA
        && realImageBoard.data(forType: SystemClipboardPasteboard.restoreMarkerType) != nil,
      "restoring PNG entry writes PNG and self-marker to real NSPasteboard")
    realImageClock.withLock { $0.addTimeInterval(5) }
    await realImageController.pollNow()
    try check(
      realImageController.entries.count == 2
        && realImageController.entries.first?.id == realTIFFEntry.id
        && realImageController.entries.last?.copiedAt == realPNGEntry.copiedAt,
      "pollNow after PNG restore does not recapture the restored image")

    let tiffRestoreCountBefore = realImageBoard.changeCount
    try check(
      realImageController.copy(id: realTIFFEntry.id)
        && realImageBoard.changeCount != tiffRestoreCountBefore
        && realImageBoard.data(forType: .png) == normalizedTIFF.pngData
        && realImageBoard.data(forType: SystemClipboardPasteboard.restoreMarkerType) != nil,
      "restoring TIFF-normalized entry writes canonical PNG and self-marker")
    realImageClock.withLock { $0.addTimeInterval(5) }
    await realImageController.pollNow()
    try check(
      realImageController.entries.count == 2
        && realImageController.entries.first?.id == realTIFFEntry.id
        && realImageController.entries.first?.copiedAt == realTIFFEntry.copiedAt,
      "pollNow after TIFF-normalized restore does not recapture the restored image")

    assertions.append(contentsOf: try await verifyPasteActions(at: fixtureRoot))
    let libraryChecks = try await verifyLibrary(at: fixtureRoot)
    assertions.append(contentsOf: libraryChecks)

    let report: [String: Any] = ["result": "PASS", "assertions": assertions]
    let output = try JSONSerialization.data(
      withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: output, as: UTF8.self))
  }

  @MainActor private static func saveSessionFixture(_ defaults: UserDefaults) throws {
    guard
      ClipboardPreferences(defaults: defaults).save(
        ClipboardSettings(captureEnabled: false, storageMode: .session, retention: .week))
    else { throw AssertionFailure(label: "explicit session fixture preferences") }
  }

  @MainActor private static func waitForStartup(_ model: ClipboardController) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while model.isHistoryBusy, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    guard !model.isHistoryBusy else { throw AssertionFailure(label: "clipboard startup timed out") }
  }

  @MainActor private static func verifyPreferences(at root: URL) async throws -> [String] {
    var checks: [String] = []
    func check(_ condition: Bool, _ label: String) throws {
      guard condition else { throw AssertionFailure(label: label) }
      checks.append(label)
    }
    let fresh = ClipboardSettings()
    try check(
      fresh.captureEnabled && fresh.captureImages && !fresh.automaticOCR
        && fresh.storageMode == .disk && fresh.retention == .month
        && fresh.shortcut == .defaultClipboard,
      "fresh defaults capture images and text to disk for thirty days with OCR off")

    let freshSuite = "devpilot.clipboard.fresh.\(UUID().uuidString)"
    guard let freshDefaults = UserDefaults(suiteName: freshSuite) else {
      throw AssertionFailure(label: "fresh preference suite")
    }
    defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
    let freshDirectory = root.appendingPathComponent("fresh-defaults")
    let board = FakePasteboard()
    let date = OSAllocatedUnfairLock(initialState: Date())
    func freshController() -> ClipboardController {
      ClipboardController(
        directory: freshDirectory, defaults: freshDefaults, pasteboard: board, hotKey: FakeHotKey(),
        frontmost: { "org.example.fresh" }, automaticMonitoring: false,
        retentionClock: { date.withLock { $0 } })
    }
    let savedID: UUID
    do {
      let model = freshController()
      defer { model.shutdown() }
      board.replace(with: Data("preexisting fresh fixture".utf8))
      model.start()
      try await waitForStartup(model)
      try check(
        model.settings == fresh && model.captureStatus == .monitoring
          && model.diskUsage != nil && board.textReads == 0 && board.metadataReads == 0,
        "absent preferences start capture and real disk storage with a fresh board baseline")
      board.replace(with: Data("fresh disk fixture".utf8))
      await model.pollNow()
      guard let entry = model.entries.first else {
        throw AssertionFailure(label: "fresh default capture")
      }
      savedID = entry.id
      try check(
        entry.isPersisted
          && FileManager.default.fileExists(
            atPath: freshDirectory.appendingPathComponent("history.sqlite3").path),
        "fresh capture writes SQLite without any preference setters")
    }
    date.withLock { $0.addTimeInterval(8 * 86_400) }
    do {
      let model = freshController()
      defer { model.shutdown() }
      model.start()
      try await waitForStartup(model)
      try check(
        model.captureStatus == .monitoring && model.settings == fresh
          && model.entries.map(\.id) == [savedID] && model.entries.first?.isPersisted == true,
        "restart with absent preferences restores the saved UUID beyond seven days")
    }
    date.withLock { $0.addTimeInterval(22 * 86_400) }
    do {
      let model = freshController()
      defer { model.shutdown() }
      model.start()
      try await waitForStartup(model)
      try check(
        model.captureStatus == .monitoring && model.settings.retention == .month
          && model.entries.isEmpty && freshDefaults.object(forKey: ClipboardPreferences.key) == nil,
        "fresh disk policy expires ordinary rows at thirty days without writing preferences")
    }

    let legacyCases: [(String, String, Bool, ClipboardStorageMode, ClipboardRetention)] = [
      ("all absent", #"{}"#, true, .disk, .month),
      (
        "capture absent", #"{"storageMode":"session","retention":"week"}"#,
        true, .session, .week
      ),
      (
        "storage absent", #"{"captureEnabled":false,"retention":"week"}"#,
        false, .disk, .week
      ),
      (
        "retention absent", #"{"captureEnabled":false,"storageMode":"session"}"#,
        false, .session, .month
      ),
      (
        "explicit opt outs",
        #"{"captureEnabled":false,"captureImages":false,"automaticOCR":true,"storageMode":"session","retention":"week"}"#,
        false, .session, .week
      ),
      (
        "explicit null shortcut",
        #"{"captureEnabled":false,"storageMode":"session","retention":"week","shortcut":null}"#,
        false, .session, .week
      ),
    ]
    for (label, json, capture, mode, retention) in legacyCases {
      let suite = "devpilot.clipboard.legacy.\(UUID().uuidString)"
      guard let defaults = UserDefaults(suiteName: suite) else {
        throw AssertionFailure(label: "legacy preference suite")
      }
      defer { defaults.removePersistentDomain(forName: suite) }
      let bytes = Data("{\"version\":1,\"settings\":\(json)}".utf8)
      defaults.set(bytes, forKey: ClipboardPreferences.key)
      let loaded = ClipboardPreferences(defaults: defaults).load()
      try check(
        !loaded.needsReset && loaded.settings.captureEnabled == capture
          && loaded.settings.storageMode == mode && loaded.settings.retention == retention
          && loaded.settings.shortcut == nil,
        "v1 \(label) uses only missing field defaults and preserves a removed shortcut")
      if label == "explicit opt outs" {
        try check(
          !loaded.settings.captureImages && loaded.settings.automaticOCR,
          "legacy explicit image and OCR settings remain unchanged")
        let legacyBoard = FakePasteboard()
        let directory = root.appendingPathComponent("legacy-opt-outs")
        for _ in 0..<2 {
          let model = ClipboardController(
            directory: directory, defaults: defaults, pasteboard: legacyBoard,
            hotKey: FakeHotKey(), automaticMonitoring: false)
          model.start()
          try await waitForStartup(model)
          defer { model.shutdown() }
          await model.pollNow()
          try check(
            model.settings == loaded.settings && model.captureStatus == .disabled
              && model.hotKeyStatus == .disabled && legacyBoard.versionReads == 0
              && !FileManager.default.fileExists(atPath: directory.path)
              && defaults.data(forKey: ClipboardPreferences.key) == bytes,
            "legacy opt outs survive controller restart without board, disk or preference writes")
        }
      }
    }

    let invalidSettings: [(String, String)] = [
      ("null capture", #"{"captureEnabled":null}"#),
      ("null images", #"{"captureImages":null}"#),
      ("null OCR", #"{"automaticOCR":null}"#),
      ("null exclusions", #"{"userExcludedBundleIDs":null}"#),
      ("null limit", #"{"diskLimitMiB":null}"#),
      ("wrong capture type", #"{"captureEnabled":"false"}"#),
      ("null storage", #"{"storageMode":null}"#),
      ("wrong storage type", #"{"storageMode":false}"#),
      ("unknown storage", #"{"storageMode":"unknown"}"#),
      ("null retention", #"{"retention":null}"#),
      ("wrong retention type", #"{"retention":30}"#),
      ("unknown retention", #"{"retention":"unknown"}"#),
      ("permanent session", #"{"storageMode":"session","retention":"forever"}"#),
      ("invalid disk limit", #"{"diskLimitMiB":15}"#),
    ]
    var invalidPayloads = invalidSettings.map { label, json in
      (label, Data("{\"version\":1,\"settings\":\(json)}".utf8))
    }
    invalidPayloads.append(contentsOf: [
      ("corrupt", Data("unsupported preference payload".utf8)),
      ("unsupported version", Data(#"{"version":2,"settings":{}}"#.utf8)),
      ("oversized", Data(repeating: 32, count: 64 * 1024 + 1)),
    ])
    for (label, bytes) in invalidPayloads {
      let suite = "devpilot.clipboard.invalid.\(UUID().uuidString)"
      guard let defaults = UserDefaults(suiteName: suite) else {
        throw AssertionFailure(label: "invalid preference suite")
      }
      defer { defaults.removePersistentDomain(forName: suite) }
      defaults.set(bytes, forKey: ClipboardPreferences.key)
      let invalidBoard = FakePasteboard()
      let hotKey = FakeHotKey()
      let directory = root.appendingPathComponent("invalid-\(UUID().uuidString)")
      let model = ClipboardController(
        directory: directory, defaults: defaults, pasteboard: invalidBoard, hotKey: hotKey,
        automaticMonitoring: false)
      defer { model.shutdown() }
      model.start()
      model.setCaptureEnabled(true)
      await model.setStorageMode(.disk)
      invalidBoard.replace(with: Data("rejected fixture".utf8))
      await model.pollNow()
      try check(
        model.preferencesNeedReset && !model.settings.captureEnabled
          && model.settings.storageMode == .session && model.settings.retention == .week
          && model.captureStatus == .settingsUnavailable && model.hotKeyStatus == .disabled
          && hotKey.shortcut == nil && invalidBoard.versionReads == 0
          && invalidBoard.metadataReads == 0 && invalidBoard.textReads == 0
          && model.entries.isEmpty && !FileManager.default.fileExists(atPath: directory.path)
          && defaults.data(forKey: ClipboardPreferences.key) == bytes,
        "\(label) fails closed and preserves original bytes without hotkey, board or disk access")
    }

    let resetSuite = "devpilot.clipboard.reset.\(UUID().uuidString)"
    guard let resetDefaults = FixtureClipboardDefaults(suiteName: resetSuite) else {
      throw AssertionFailure(label: "reset preference suite")
    }
    defer { resetDefaults.removePersistentDomain(forName: resetSuite) }
    let damaged = Data("corrupt reset fixture".utf8)
    resetDefaults.set(damaged, forKey: ClipboardPreferences.key)
    let resetDirectory = root.appendingPathComponent("reset-defaults")
    let resetBoard = FakePasteboard()
    var expectedReset = ClipboardSettings.recovery
    expectedReset.shortcut = .defaultClipboard
    do {
      let model = ClipboardController(
        directory: resetDirectory, defaults: resetDefaults, pasteboard: resetBoard,
        hotKey: FakeHotKey(), automaticMonitoring: false)
      model.start()
      defer { model.shutdown() }
      resetDefaults.rejectWrites = true
      model.resetPreferences()
      try check(
        model.preferencesNeedReset && model.settings == .recovery
          && model.captureStatus == .settingsUnavailable && model.hotKeyStatus == .disabled
          && model.operationStatus?.isError == true
          && resetDefaults.data(forKey: ClipboardPreferences.key) == damaged,
        "failed reset persistence keeps corrupt preferences and recovery controls locked")
      var persistedBeforeUnlock = false
      let observation = model.$preferencesNeedReset.sink { needsReset in
        guard !needsReset else { return }
        let saved = ClipboardPreferences(defaults: resetDefaults).load()
        persistedBeforeUnlock = !saved.needsReset && saved.settings == expectedReset
      }
      defer { observation.cancel() }
      resetDefaults.rejectWrites = false
      model.resetPreferences()
      try check(
        persistedBeforeUnlock && !model.preferencesNeedReset && model.settings == expectedReset
          && model.operationStatus?.isError == false
          && model.captureStatus == .disabled && model.hotKeyStatus == .registered
          && model.activeShortcut == .defaultClipboard && resetBoard.versionReads == 0,
        "explicit reset saves and reads back off session week settings before unlocking UI")
    }
    do {
      guard let reloadedDefaults = UserDefaults(suiteName: resetSuite) else {
        throw AssertionFailure(label: "reset restart suite")
      }
      let hotKey = FakeHotKey()
      let model = ClipboardController(
        directory: resetDirectory, defaults: reloadedDefaults, pasteboard: resetBoard,
        hotKey: hotKey, automaticMonitoring: false)
      defer { model.shutdown() }
      model.start()
      try await waitForStartup(model)
      resetBoard.replace(with: Data("capture remains off after reset restart".utf8))
      await model.pollNow()
      try check(
        !model.preferencesNeedReset && model.settings == expectedReset
          && model.captureStatus == .disabled && model.activeShortcut == .defaultClipboard
          && hotKey.shortcut == .defaultClipboard && resetBoard.versionReads == 0
          && resetBoard.textReads == 0 && model.entries.isEmpty
          && !FileManager.default.fileExists(atPath: resetDirectory.path),
        "reset survives restart with capture off session week and the default shortcut")
    }
    return checks
  }

  @MainActor private static func verifyPasteActions(at root: URL) async throws -> [String] {
    let suite = "devpilot.paste.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw AssertionFailure(label: "paste defaults")
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    try saveSessionFixture(defaults)
    let board = FakePasteboard()
    let center = NotificationCenter()
    var denied = false
    var posts = 0
    var dismissals = 0
    var acceptsPost = true
    let delivery = ClipboardPasteDelivery(
      validate: { target in denied || target == nil ? "unavailable" : nil },
      post: { _ in
        guard acceptsPost else { return false }
        posts += 1
        return true
      })
    let model = ClipboardController(
      directory: root.appendingPathComponent("Paste"), defaults: defaults, pasteboard: board,
      hotKey: FakeHotKey(), frontmost: { "org.example.paste" }, pasteDelivery: delivery,
      workspaceCenter: center)
    model.start()
    defer { model.shutdown() }
    var checks: [String] = []
    func check(_ condition: Bool, _ label: String) throws {
      guard condition else { throw AssertionFailure(label: label) }
      checks.append(label)
    }
    func deliver(_ entry: ClipboardEntry, copyOnly: Bool = false, onDismiss: () -> Void = {})
      -> Bool
    {
      model.performPasteAction(
        entry, text: nil, image: entry.image, queued: true, copyOnly: copyOnly, target: .current
      ) {
        dismissals += 1
        onDismiss()
      }
    }
    for (layout, expected) in [("US", kVK_ANSI_V), ("Dvorak", kVK_ANSI_Period)] {
      let properties = [kTISPropertyInputSourceID as String: "com.apple.keylayout." + layout]
      guard
        let sources = TISCreateInputSourceList(properties as CFDictionary, true)?
          .takeRetainedValue() as? [TISInputSource], let source = sources.first
      else {
        throw AssertionFailure(label: "missing keyboard layout fixture " + layout)
      }
      try check(
        ClipboardPasteDelivery.pasteKey(in: source) == CGKeyCode(expected),
        "Command-V follows layout " + layout)
    }
    model.setCaptureEnabled(true)
    let original = Data("  /wf demo\n@bot 多行  ".utf8)
    board.replace(with: original)
    await model.pollNow()
    let png = try makeOCRImage()
    board.replace(with: png)
    await model.pollNow()
    guard let first = model.entries.first(where: { $0.kind == .text }),
      let second = model.entries.first(where: { $0.kind == .image })
    else { throw AssertionFailure(label: "paste fixtures") }
    model.enqueuePaste(first)
    model.enqueuePaste(first)
    model.enqueuePaste(second)
    try check(
      model.pasteQueue == [first.id, second.id], "FIFO de-duplicates and follows selection order")
    let initialCount = board.changeCount
    try check(!deliver(second) && board.changeCount == initialCount, "out of order paste rejected")
    denied = true
    try check(
      !deliver(first) && board.changeCount == initialCount && dismissals == 0,
      "permission failure preserves board and panel")
    denied = false
    board.writeSucceeds = false
    try check(
      !deliver(first) && model.pasteQueue.first == first.id && dismissals == 0,
      "write failure keeps head")
    board.writeSucceeds = true
    try check(!deliver(first) { denied = true } && posts == 0, "focus race suppresses delivery")
    denied = false
    try check(
      !deliver(first) { board.replace(with: Data("external".utf8)) } && posts == 0,
      "board race suppresses delivery")
    acceptsPost = false
    try check(!deliver(first) && model.pasteQueue.first == first.id, "post failure keeps head")
    acceptsPost = true
    try check(
      !deliver(first) { model.clearPasteQueue() } && posts == 0
        && model.pendingPasteID == nil && model.pasteQueue.isEmpty,
      "clearing the queue during dismissal suppresses the pending post")
    model.enqueuePaste(first)
    model.enqueuePaste(second)
    try check(
      deliver(first) && posts == 1 && model.pendingPasteID == first.id
        && board.snapshot()?.readText() == original, "retry delivers exact text once")
    await model.pollNow()
    try check(
      model.entries.count == 2 && model.entries.last == first,
      "paste does not reorder or recapture history")
    model.confirmQueuedPaste(second.id)
    try check(
      !deliver(second) && model.pasteQueue == [first.id, second.id]
        && board.snapshot()?.readText() == original,
      "delayed reader still gets the first payload until explicit acknowledgment")
    try check(
      deliver(first) && posts == 2 && model.pendingPasteID == first.id,
      "ignored paste request can retry the same item")
    model.confirmQueuedPaste(first.id)
    try check(
      model.pasteQueue == [second.id] && model.pendingPasteID == nil,
      "confirm advances exactly one item")
    denied = true
    try check(
      deliver(second, copyOnly: true) && model.pasteQueue.isEmpty && posts == 2
        && board.metadataResult?.itemTypes.first?.contains("public.png") == true,
      "manual fallback copies original image without posting")
    denied = false
    try check(
      model.actionText(for: second) == nil && model.actionText(for: first) == first.text,
      "action input is restricted to text or OCR")
    try check(
      model.performPasteAction(
        first, text: "转换", image: nil, queued: false, copyOnly: false, target: .current
      ) {} && posts == 3 && board.snapshot()?.readText() == Data("转换".utf8),
      "explicit transformed paste uses preview")
    await model.pollNow()
    try check(
      model.entries.last == first && model.entries.count == 2,
      "transformation preserves original history")
    model.enqueuePaste(second)
    model.enqueuePaste(first)
    model.removePaste(first.id)
    try check(model.pasteQueue == [second.id], "remove only selected queued item")
    await model.delete(id: second.id)
    try check(
      model.pasteQueue.isEmpty && model.actionText(for: second) == nil, "deletion prunes queue")
    model.enqueuePaste(first)
    center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    try check(
      model.pasteQueue.isEmpty && !deliver(first) && posts == 3,
      "sleep clears queue and blocks pending paste")
    return checks
  }

  @MainActor private static func verifyLibrary(at root: URL) async throws -> [String] {
    let suite = "devpilot.library.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw AssertionFailure(label: "library defaults")
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    try saveSessionFixture(defaults)
    let board = FakePasteboard()
    let model = ClipboardController(
      directory: root.appendingPathComponent("Library"), defaults: defaults, pasteboard: board,
      hotKey: FakeHotKey(), frontmost: { "org.example.library" }, automaticMonitoring: false)
    model.start()
    defer { model.shutdown() }
    var checks: [String] = []
    func check(_ condition: Bool, _ label: String) throws {
      guard condition else { throw AssertionFailure(label: label) }
      checks.append(label)
    }
    try check(!model.automaticOCR, "OCR starts disabled")
    model.setCaptureEnabled(true)
    board.replace(with: Data("session only".utf8))
    await model.pollNow()
    await model.setStorageMode(.disk)
    board.replace(with: Data("saved text".utf8))
    await model.pollNow()
    let image = try makeOCRImage()
    board.replace(with: image)
    await model.pollNow()
    guard let row = model.entries.first(where: { $0.kind == .image }) else {
      throw AssertionFailure(label: "captured OCR fixture")
    }
    try check(
      row.isPersisted && row.annotation.ocrText.isEmpty, "image capture without OCR consent")
    let meta = ClipboardAnnotation(isFavorite: true, group: "工作", tags: ["资料"], note: "测试图")
    try check(await model.updateAnnotation(meta, for: row), "save favorite, group, tag and note")
    try check(await model.renameGroup("工作", to: "归档"), "rename without deleting image")
    guard let updated = model.entries.first(where: { $0.id == row.id }) else {
      throw AssertionFailure(label: "annotated image")
    }
    try check(await model.recognizeText(for: updated), "real Vision reads synthetic text")
    let page = await model.page(
      offset: 0, limit: 50, query: "Library", pinnedOnly: false, kind: .image,
      category: .image, sourceKey: nil, since: nil, favoritesOnly: true, group: "归档", tag: "资料")
    guard let match = page?.entries.first, match.id == row.id, page?.total == 1 else {
      throw AssertionFailure(label: "OCR search with organization filters")
    }
    try check(
      match.annotation.ocrText.contains("剪贴板") && !match.isPinned,
      "bilingual OCR and favorite independent of pin")
    let backup = root.appendingPathComponent("synthetic.dpclip")
    let password = UUID().uuidString
    try await model.exportBackup(to: backup, password: password)
    let stale = try await model.previewBackup(from: backup, password: password, replacing: true)
    try check(
      stale.count == 2 && stale.duplicateCount == 2 && stale.existingCount == 2,
      "backup excludes session records")
    try check(await model.clearRecognizedText(for: match), "clear OCR without deleting original")
    do {
      try await model.restoreBackup(stale)
      throw AssertionFailure(label: "accepted stale restore")
    } catch is AssertionFailure {
      throw AssertionFailure(label: "accepted stale restore")
    } catch {
      try check(
        model.entries.count == 3 && model.entries.allSatisfy { $0.annotation.ocrText.isEmpty },
        "changed annotation invalidates destructive confirmation")
    }
    await model.delete(id: match.id)
    let merge = try await model.previewBackup(from: backup, password: password, replacing: false)
    try check(merge.duplicateCount == 1, "merge previews saved duplicates")
    try await model.restoreBackup(merge)
    try check(model.entries.contains(match), "merge restores image and all annotations")
    board.replace(with: Data("extra".utf8))
    await model.pollNow()
    let replacement = try await model.previewBackup(
      from: backup, password: password, replacing: true)
    try check(replacement.existingCount == 3, "replacement previews exact current count")
    try await model.restoreBackup(replacement)
    let recovered = await model.image(for: match)
    try check(
      model.entries.count == 3 && model.entries.contains(match)
        && model.entries.contains { !$0.isPersisted && $0.text == "session only" }
        && recovered?.pngData == image.pngData,
      "replacement preserves session and exact image bytes")
    try check(await model.clearRecognizedText(for: match), "recovered OCR can be cleared")
    model.indexMissingImages()
    model.cancelIndexing()
    try check(
      !model.isIndexing && model.entries.allSatisfy { $0.annotation.ocrText.isEmpty },
      "cancelled batch leaves cleared result untouched")
    model.indexMissingImages()
    let limit = ContinuousClock.now.advanced(by: .seconds(60))
    while model.isIndexing && ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(50))
    }
    try check(
      !model.isIndexing && model.entries.contains(match), "batch rebuild indexes existing image")
    await model.delete(id: row.id)
    model.setAutomaticOCR(true)
    board.replace(with: image)
    await model.pollNow()
    let deadline = ContinuousClock.now.advanced(by: .seconds(60))
    while !model.entries.contains(where: { !$0.annotation.ocrText.isEmpty }),
      ContinuousClock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(50))
    }
    try check(
      model.entries.contains { $0.annotation.ocrText.contains("Library") && $0.id != row.id },
      "automatic OCR indexes newly sampled identity")
    model.setAutomaticOCR(false)
    try check(
      !ClipboardPreferences(defaults: defaults).load().settings.automaticOCR,
      "automatic OCR opt out persists")
    return checks
  }

  @MainActor private static func makeOCRImage() throws -> ClipboardImage {
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 200, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: rep)
    else { throw AssertionFailure(label: "OCR canvas") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 1200, height: 200).fill()
    ("剪贴板历史  DevPilot Library" as NSString).draw(
      at: NSPoint(x: 50, y: 60),
      withAttributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    guard let raw = rep.representation(using: .png, properties: [:]),
      let png = ClipboardImageSanitizer.strippingTextChunks(raw)
    else { throw AssertionFailure(label: "OCR synthetic PNG") }
    return ClipboardImage(pngData: png, pixelWidth: 1200, pixelHeight: 200)
  }

  private static func makeSyntheticImageData(
    width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255
  ) -> (png: Data, tiff: Data)? {
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: width * 4, bitsPerPixel: 32),
      let bytes = rep.bitmapData
    else { return nil }
    for pixel in 0..<(width * height) {
      let offset = pixel * 4
      bytes[offset] = red
      bytes[offset + 1] = green
      bytes[offset + 2] = blue
      bytes[offset + 3] = alpha
    }
    guard let png = rep.representation(using: .png, properties: [:]),
      let tiff = rep.representation(using: .tiff, properties: [:])
    else { return nil }
    return (png, tiff)
  }
}
