import AppKit
import DevPilotCore
import SwiftUI

@MainActor
enum V21ClipboardFixtures {
  static func capture(_ snapshot: VisualV21Snapshot, scratch: URL) async throws {
    let historyDirectory = scratch.appendingPathComponent("clipboard-visual-history")
    let defaults = snapshot.defaults
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }

    let storedPNG = try nightFlightPNG()
    let corruptPNG = storedPNG.prefix(24)
    try await seedHistory(in: historyDirectory, image: storedPNG, corrupt: corruptPNG)
    try require(
      ClipboardPreferences(defaults: defaults).save(
        ClipboardSettings(captureEnabled: true, captureImages: true, storageMode: .disk)),
      "Could not write isolated fixture preferences")

    let clipboard = ClipboardController(
      directory: historyDirectory, defaults: defaults,
      pasteboard: SystemClipboardPasteboard(pasteboard: { board }),
      hotKey: FixtureHotKey(), frontmost: { "com.apple.TextEdit" }, automaticMonitoring: false)
    clipboard.start()
    defer { clipboard.shutdown() }
    for _ in 0..<90 where clipboard.entries.count != 8 {
      try await Task.sleep(for: .milliseconds(20))
    }
    try require(clipboard.entries.count == 8, "Fixture history did not load from disk")
    try require(clipboard.captureStatus == .monitoring, "Synthetic board is not being sampled")
    try require(clipboard.entries.allSatisfy(\.isPersisted), "Fixture lost its disk state")

    let text = try requireEntry(clipboard.entries) { $0.text.hasPrefix("# 并发任务") }
    var payloads: [UUID: ClipboardImage] = [:]
    for row in clipboard.entries where row.kind == .image {
      payloads[row.id] = await clipboard.image(for: row)
    }
    let image = try requireEntry(clipboard.entries) { payloads[$0.id]?.pngData == storedPNG }
    let broken = try requireEntry(clipboard.entries) { payloads[$0.id]?.pngData == corruptPNG }
    try require(
      ClipboardPanelController.fixtureMarkdownPreviewChecks(), "Markdown safety check failed")
    try require(ClipboardImageDecoder.decode(pngData: corruptPNG) == nil, "Corrupt PNG decoded")
    try require(clipboard.copy(id: text.id), "Copying original Markdown failed")
    try require(
      board.string(forType: .string)?.utf8.elementsEqual(text.text.utf8) == true,
      "Copied buffer differs from original UTF-8")
    try require(
      clipboard.copyResolved(broken, image: payloads[broken.id]),
      "Retained PNG bytes cannot be copied")
    try require(board.data(forType: .png) == Data(corruptPNG), "Copy replaced original PNG bytes")

    let history = ClipboardPanelController(model: clipboard)
    history.onOpenQuickCommand = {}
    func captureHistory(
      _ id: String, entry: ClipboardEntry, query: String = "", pinned: Bool = false,
      kind: ClipboardEntryKind? = nil, raw: Bool = false, light: Bool = false,
      focusSearch: Bool = false
    ) async throws {
      setTheme(light: light, defaults: defaults)
      let window = history.fixtureWindow(
        defaults: defaults, entryID: entry.id, query: query, pinnedOnly: pinned, kind: kind,
        raw: raw, focusSearch: focusSearch)
      defer {
        if focusSearch {
          history.close()
        } else {
          window.close()
        }
      }
      try await captureWindow(
        snapshot, id: id, window: window, light: light, focusedQuery: focusSearch ? query : nil)
    }
    try await captureHistory("C01", entry: text)
    try await captureHistory("C02", entry: text, raw: true)
    try await captureHistory("C03", entry: image, kind: .image)
    try await captureHistory("C04", entry: broken, kind: .image)
    try await captureHistory("C05", entry: text, pinned: true)
    try await captureHistory("C07", entry: text, light: true)

    func captureCommands(_ id: String, historyMode: Bool = false, light: Bool = false) async throws
    {
      setTheme(light: light, defaults: defaults)
      let workbench = QuickCommandPanelController(clipboard: clipboard)
      workbench.onOpenShortcutSettings = {}
      workbench.hudState.clipboardShortcutIndex = clipboard.activeShortcut?.quickCopyIndex
      workbench.onLiveQueryChange = { [weak workbench] _, _, locked in
        workbench?.hudState.candidates = locked ? [] : BuiltInToolsEngine.emptyStateCatalog()
      }
      let window = workbench.fixtureWindow(defaults: defaults, history: historyMode)
      defer { window.close() }
      try require(workbench.hudState.selectionCount >= 8, "Workbench fixture has too few results")
      try await captureWindow(snapshot, id: id, window: window, light: light)
    }
    try await captureCommands("K01")
    try await captureCommands("K02", historyMode: true)
    try await captureCommands("K06", light: true)

    let navigation = SettingsNavigation(pane: .clipboard)
    navigation.onOpenClipboardHistory = {}
    try await snapshot.capture("S05") {
      SettingsView(
        preferences: MaintenancePreferencesStore(preferences: defaults),
        login: LoginItemModel(controller: FixtureLogin()),
        portsPreferences: PortsPreferencesStore(preferences: defaults),
        initialPane: .clipboard, navigation: navigation, clipboard: clipboard,
        petSettingsBuilder: { AnyView(EmptyView()) },
        fileSearchSettingsBuilder: { AnyView(EmptyView()) },
        workflowSettingsBuilder: { AnyView(EmptyView()) },
        gatewaySettingsBuilder: { AnyView(EmptyView()) },
        shortcutSettingsBuilder: { _ in AnyView(ClipboardShortcutSettingsRow(model: clipboard)) })
    }
    // Run the key-window check after collecting the independent offscreen states.
    try await captureHistory("C06", entry: text, query: "并发任务", focusSearch: true)
  }

  private static func seedHistory(in directory: URL, image: Data, corrupt: Data.SubSequence)
    async throws
  {
    let writer = ClipboardHistoryRepository(directory: directory)
    try await writer.setMode(.disk)
    try await writer.record(text: "构建日志摘要\n编译及单元测试完成。", sourceBundleID: "com.apple.Terminal")
    try await writer.record(
      image: ClipboardImage(pngData: Data(corrupt), pixelWidth: 1586, pixelHeight: 992),
      sourceBundleID: "com.apple.ScreenCaptureUI")
    try await writer.record(text: "发布前检查清单\n检查验证结果，准备交付。", sourceBundleID: "com.apple.Notes")
    try await writer.record(
      text: "检查当前分支\ngit status --short", sourceBundleID: "com.apple.Terminal")
    try await writer.record(
      text: "本地服务管理手册\nhttps://sample.invalid/devpilot", sourceBundleID: "com.apple.Safari")
    try await writer.record(
      text: "pilot.config.json\n{ \"workers\": 2 }", sourceBundleID: "com.apple.TextEdit")
    try await writer.record(
      image: ClipboardImage(pngData: image, pixelWidth: 1586, pixelHeight: 992),
      sourceBundleID: "com.apple.Preview")
    try await writer.record(
      text: """
        # 并发任务排查记录
        > 结论　等待发生在本机任务队列，先检查可用并发名额。

        ## 一、现象
        两个不同来源的任务共用同一组并发限制。前两个任务
        运行后，第三个任务仍然显示「等待执行名额」。

        ## 二、检查顺序
        1. 按任务来源分组，查看各组当前的运行数量。
        2. 对照任务日志，确认请求是否已经发往上游。
        3. 分开设置并发上限，再回放同一批测试任务。

        ## 三、验证配置
        ```
        queue_scope = provider
        max_concurrent = 2
        ```
        ## 四、回归检查
        保留尾随空格和原始换行。 🧪
        """,
      sourceBundleID: "com.apple.TextEdit")
    for entry in try await writer.list()
    where entry.text.hasPrefix("# 并发任务") || entry.text.hasPrefix("pilot.config") {
      try await writer.setPinned(true, id: entry.id)
    }
  }

  private static func setTheme(light: Bool, defaults: UserDefaults) {
    defaults.set(
      (light ? DevPilotTheme.daylight : DevPilotTheme.midnight).rawValue,
      forKey: DevPilotAppearanceKey.theme)
    defaults.set(
      (light ? DevPilotAppearanceMode.light : DevPilotAppearanceMode.dark).rawValue,
      forKey: DevPilotAppearanceKey.mode)
  }

  private static func captureWindow(
    _ snapshot: VisualV21Snapshot, id: String, window: NSWindow, light: Bool,
    focusedQuery: String? = nil
  ) async throws {
    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    guard let view = window.contentView else { throw Failure.fixture("Missing window content") }
    view.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(275))
    view.layoutSubtreeIfNeeded()
    if let focusedQuery {
      guard window.isKeyWindow,
        let field = window.initialFirstResponder as? NSSearchField,
        let editor = field.currentEditor() as? NSTextView,
        window.firstResponder === editor, editor.string == focusedQuery
      else { throw Failure.fixture("\(id) search field editor does not own key focus") }
      editor.setSelectedRange(NSRange(location: focusedQuery.utf16.count, length: 0))
    }
    try snapshot.writePNG(id, from: view)
    let url = snapshot.destination.appendingPathComponent(id).appendingPathExtension("png")
    let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url))
    guard let bitmap,
      bitmap.colorAt(x: bitmap.pixelsWide / 2, y: 0)?.alphaComponent == 1
    else { throw Failure.fixture("\(id) capture is missing its header") }
  }

  private static func requireEntry(
    _ entries: [ClipboardEntry], predicate: (ClipboardEntry) -> Bool
  ) throws -> ClipboardEntry {
    guard let entry = entries.first(where: predicate) else {
      throw Failure.fixture("Fixture entry is missing")
    }
    return entry
  }

  private static func require(_ value: Bool, _ message: String) throws {
    guard value else { throw Failure.fixture(message) }
  }

  private static func nightFlightPNG() throws -> Data {
    guard let asset = NSImage(named: "DevPilotNightFlight"),
      let image = asset.cgImage(forProposedRect: nil, context: nil, hints: nil),
      image.width == 1586, image.height == 992,
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
      let normalized = ClipboardImageSanitizer.strippingTextChunks(png)
    else { throw Failure.fixture("Could not load the 1586 × 992 DevPilotNightFlight asset") }
    return normalized
  }

  enum Failure: Error {
    case fixture(String)
  }
}

@MainActor
private final class FixtureHotKey: ClipboardHotKeyRegistering {
  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    shortcut == nil ? .disabled : .registered
  }

  func stop() {}
}

@MainActor
private final class FixtureLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}
