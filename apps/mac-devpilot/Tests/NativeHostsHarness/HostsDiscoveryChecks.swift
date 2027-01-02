import AppKit
import DevPilotCore
import SwiftUI

@MainActor private final class HostsHarnessLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws {}
  func openSystemSettings() {}
}

@MainActor func verifyHostsDiscovery(output: URL) async throws -> [String: Any] {
  enum Failure: Error { case assertion(String) }
  var checks: [String] = []
  func check(_ condition: Bool, _ label: String) throws {
    guard condition else { throw Failure.assertion(label) }
    checks.append(label)
  }
  let suite = "org.example.devpilot.hosts-ui.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let preferences = MaintenancePreferencesStore(preferences: defaults)
  let portsPreferences = PortsPreferencesStore(preferences: defaults)
  let login = LoginItemModel(controller: HostsHarnessLogin())
  let catalog = ServiceCatalogModel(
    repository: nil, preferences: ServiceCatalogPreferencesStore(preferences: defaults))
  let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
  var opened = 0
  for theme in DevPilotTheme.allCases {
    let palette = DevPilotPalette(theme)
    defaults.set(theme.rawValue, forKey: DevPilotAppearanceKey.theme)
    defaults.set(palette.isLight ? "light" : "dark", forKey: DevPilotAppearanceKey.mode)
    for width: CGFloat in [720, 1280] {
      let navigation = SettingsNavigation(pane: .general)
      var destinationAppeared = false
      let view = SettingsView(
        preferences: preferences, login: login, portsPreferences: portsPreferences,
        navigation: navigation,
        hostsSettingsBuilder: {
          AnyView(
            Text("Synthetic hosts destination")
              .accessibilityIdentifier("hosts.destination")
              .onAppear { destinationAppeared = true })
        })
      let (window, host) = hostView(
        view.defaultAppStorage(defaults), palette: palette, size: NSSize(width: width, height: 680))
      defer { window.close() }
      try await Task.sleep(for: .milliseconds(140))
      guard let hosts = findAX(host, id: "devpilot.settings.pane.hosts") else {
        throw Failure.assertion("Missing Hosts sidebar action")
      }
      try check(
        readAX(hosts, "accessibilityLabel") as? String
          == DevPilotLanguage.text("主机映射", "Hosts Manager"),
        "\(theme.rawValue) \(Int(width)): sidebar accessible name is localized")
      try pressAX(hosts)
      try await Task.sleep(for: .milliseconds(80))
      host.layoutSubtreeIfNeeded()
      try check(navigation.pane == .hosts, "Sidebar action opens the Hosts destination")
      try check(destinationAppeared, "Injected Hosts view is rendered")
      if let frame = hosts.value(forKey: "accessibilityFrame") as? NSValue {
        let rect = window.convertFromScreen(frame.rectValue)
        for point in [
          NSPoint(x: rect.minX + 2, y: rect.midY), NSPoint(x: rect.maxX - 2, y: rect.midY),
          NSPoint(x: rect.midX, y: rect.minY + 2), NSPoint(x: rect.midX, y: rect.maxY - 2),
        ] {
          navigation.pane = .general
          try await Task.sleep(for: .milliseconds(50))
          for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
              with: type, location: point, modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
              context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
          }
          try await Task.sleep(for: .milliseconds(50))
          try check(
            navigation.pane == .hosts,
            "\(theme.rawValue) \(Int(width)): sidebar padding accepts the first local pointer click"
          )
        }
      } else {
        throw Failure.assertion("Missing sidebar hit frame")
      }
      try capture(host, output: output, name: "\(theme.rawValue)-settings-\(Int(width))")
    }
    let (window, host) = hostView(
      ServiceMenuView(
        model: catalog, onOpenSettings: {},
        hostsQuickSummary: { (activeCount: 1, hasPendingDraft: true, activeTitles: ["Synthetic"]) },
        onOpenHosts: { opened += 1 }),
      palette: palette, size: NSSize(width: 480, height: 640))
    try await Task.sleep(for: .milliseconds(140))
    guard let action = findAX(host, id: "devpilot.menu.openHosts") else {
      throw Failure.assertion("SwitchHosts is hidden in the collapsed network card")
    }
    try check(
      readAX(action, "accessibilityLabel") as? String
        == DevPilotLanguage.text("主机映射…", "Hosts Manager…"),
      "\(theme.rawValue): menu action is localized")
    let before = opened
    try pressAX(action)
    try check(opened == before + 1, "\(theme.rawValue): collapsed network menu opens SwitchHosts")
    try capture(host, output: output, name: "\(theme.rawValue)-menu")
    window.close()
  }

  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let commands = AlfredCommandCoordinator(
    fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
    gatewayStore: GatewayPreferencesStore(preferences: defaults),
    hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
    fileSearchHotKeyStore: .fileSearch(preferences: defaults),
    workflowDocumentStore: WorkflowDocumentStore(defaults: defaults),
    commandPasteboard: { board },
    localLLM: LocalLLMController(preferencesStore: LocalLLMPreferencesStore(userDefaults: defaults))
  )
  defer { commands.shutdown() }
  commands.onOpenHostsManager = { opened += 1 }
  commands.hostsSummaryProvider = { (1, true, ["Synthetic"]) }
  var observedQuery = ""
  commands.hostsEnabledEntriesProvider = { query in
    observedQuery = query
    return [("Synthetic", "127.0.0.2 demo.example.test")]
  }
  for query in [
    "/hosts", "/switchhosts", "SwitchHosts", "hosts", "主机映射", "映射", "域名映射",
    "Hosts Manager", "host mapping", "host mappings", "主机映射 example.test",
    "Hosts Manager example.test",
    "SWITCHHOSTS example.test",
  ] {
    commands.updateLiveInput(mode: .clipboardSearch, text: query, clipboardLocked: false)
    try check(
      commands.candidates.first?.id == "hosts.openManager",
      "\(query): immediate first candidate opens SwitchHosts")
    try check(
      commands.candidates.first?.title == DevPilotLanguage.text("打开主机映射…", "Open Hosts Manager…"),
      "\(query): manager title is localized without branding")
    for _ in 0..<100 {
      if !commands.candidates.contains(where: { $0.id == "net.loading" }) { break }
      try await Task.sleep(for: .milliseconds(15))
    }
    try check(
      commands.candidates.first?.id == "hosts.openManager",
      "\(query): first result remains the manager after the snapshot")
    try check(
      commands.candidates.contains(where: { $0.id == "net.hosts.switchSummary" }),
      "\(query): the injected summary is connected")
    try check(
      !commands.candidates.contains {
        ($0.title + $0.subtitle).localizedCaseInsensitiveContains("switchhosts")
      },
      "\(query): legacy brand remains hidden")
    if DevPilotLanguage.current == .english {
      try check(
        !commands.candidates.contains { item in
          (item.title + item.subtitle + (item.badge ?? "")).unicodeScalars.contains {
            (0x4E00...0x9FFF).contains($0.value)
          }
        }, "\(query): English results contain no Chinese interface copy")
    }
  }
  try check(observedQuery == "example.test", "Search aliases pass only the query to profile search")
  let before = opened
  _ = commands.executePrimary(at: 0, mode: .clipboardSearch, rawText: "SwitchHosts")
  try check(opened == before + 1, "Enter on the manager result opens Settings")
  let frontmostAfter = NSWorkspace.shared.frontmostApplication?.processIdentifier
  try check(frontmostAfter != getpid(), "Discovery harness does not become frontmost")
  return [
    "checks": checks, "checkCount": checks.count,
    "frontmostPreserved": frontmost == frontmostAfter,
    "frontmostPIDBefore": frontmost.map { Int($0) } as Any,
    "frontmostPIDAfter": frontmostAfter.map { Int($0) } as Any,
    "scope":
      "Actual injected Settings/menu actions and Alfred routing, synthetic settings and named pasteboard",
  ]
}

@MainActor private func hostView<Content: View>(
  _ content: Content, palette: DevPilotPalette, size: NSSize
) -> (NSWindow, NSHostingView<some View>) {
  let host = NSHostingView(
    rootView:
      content
      .environment(\.devPilotPalette, palette)
      .environment(\.colorScheme, palette.isLight ? .light : .dark)
      .foregroundStyle(palette.text))
  host.sizingOptions = []
  let window = NSWindow(
    contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
    styleMask: .borderless, backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.appearance = NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
  window.contentView = host
  window.setContentSize(size)
  window.orderFront(nil)
  host.layoutSubtreeIfNeeded()
  return (window, host)
}

@MainActor private func capture(_ view: NSView, output: URL, name: String) throws {
  view.layoutSubtreeIfNeeded()
  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
  view.cacheDisplay(in: view.bounds, to: bitmap)
  try bitmap.representation(using: .png, properties: [:])!.write(
    to: output.appendingPathComponent(name + ".png"))
}

@MainActor private func readAX(_ object: NSObject, _ selectorName: String) -> Any? {
  let selector = NSSelectorFromString(selectorName)
  guard object.responds(to: selector) else { return nil }
  return object.perform(selector)?.takeUnretainedValue()
}

@MainActor private func findAX(_ root: NSView, id: String) -> NSObject? {
  var visited = Set<ObjectIdentifier>()
  func walk(_ item: Any, depth: Int) -> NSObject? {
    guard depth < 40, let object = item as? NSObject,
      visited.insert(ObjectIdentifier(object)).inserted
    else { return nil }
    if readAX(object, "accessibilityIdentifier") as? String == id { return object }
    let children =
      (readAX(object, "accessibilityChildren") as? [Any] ?? [])
      + (readAX(object, "accessibilityChildrenInNavigationOrder") as? [Any] ?? [])
      + ((object as? NSView)?.subviews ?? [])
    for child in children {
      if let found = walk(child, depth: depth + 1) { return found }
    }
    return nil
  }
  return walk(root, depth: 0)
}

@MainActor private func pressAX(_ object: NSObject) throws {
  typealias Press = @convention(c) (NSObject, Selector) -> ObjCBool
  let selector = NSSelectorFromString("accessibilityPerformPress")
  let action = unsafeBitCast(object.method(for: selector), to: Press.self)
  _ = action(object, selector)
}
