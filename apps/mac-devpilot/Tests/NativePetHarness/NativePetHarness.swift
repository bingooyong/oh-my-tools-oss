import AppKit
import DevPilotPetCore
import DevPilotPetUI
import Foundation
import QuartzCore

/// Isolated native harness for the standalone desktop pet.
///
/// The harness never touches the user's preferences, the installed application or the
/// real `~/Library/Application Support` directory: preferences live in a throw-away
/// `UserDefaults` suite and every file lives in a private temporary directory.
@main
struct NativePetHarness {
  @MainActor
  static func main() async {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    do {
      let report = try await runChecks()
      let data = try JSONSerialization.data(
        withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
      if CommandLine.arguments.count > 1 {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try? data.write(to: output.appendingPathComponent("pet-companion-result.json"))
      }
      print(String(decoding: data, as: UTF8.self))
      exit(0)
    } catch {
      let message = "Pet harness failed: \(error)"
      FileHandle.standardError.write(Data((message + "\n").utf8))
      print("{\"result\": \"FAIL\", \"error\": \"\(message)\"}")
      exit(1)
    }
  }

  // MARK: - Checks

  @MainActor
  static func runChecks() async throws -> [String: Any] {
    let arguments = CommandLine.arguments
    guard arguments.count >= 3 else {
      throw HarnessFailure.assertion(
        "Expected an output directory and a mac-devpilot root directory")
    }
    let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
    let appRoot = URL(fileURLWithPath: arguments[2], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-pet-harness-" + UUID().uuidString)
    try FileManager.default.createDirectory(
      at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: temporary) }

    let suite = "com.devpilot.pet-harness." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw HarnessFailure.assertion("Isolated defaults unavailable")
    }
    defer { defaults.removePersistentDomain(forName: suite) }

    let agentStatus = temporary.appendingPathComponent("AgentStatus", isDirectory: true)
    let petsDirectory = temporary.appendingPathComponent("Pets", isDirectory: true)
    let clock = HarnessClock()
    let store = PetPreferencesStore(defaults: defaults)
    let repository = PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: [])
    let importer = PetPackImporter(petsDirectory: petsDirectory)
    let stage = PetStageCoordinator(
      store: store,
      repository: repository,
      importer: importer,
      radarDirectory: agentStatus,
      clock: { clock.now }
    )

    var assertions: [String] = []
    var evidence: [String: Any] = [:]

    // 1. Default disabled state: 0 panels, 0 animation tasks, 0 radar watchers.
    try require(!stage.isPanelCreated, "Disabled default created a pet panel")
    try require(!stage.isAnimationTaskRunning, "Disabled default started an animation task")
    try require(!stage.isRadarWatcherRunning, "Disabled default started a radar watcher")
    try require(stage.state.phase == .disabled, "Disabled default did not report the disabled phase")
    assertions.append("disabledDefaultCreatesNoPanelTaskOrWatcher")

    // 2. Enabling loads the four built-in packs and creates exactly one floating panel.
    var preferences = stage.preferences
    preferences.enabled = true
    stage.setPreferences(preferences)
    try require(stage.availablePacks.count == 4, "Expected the four built-in pet packs")
    try require(
      Set(stage.availablePacks.map(\.id)) == Set(BuiltInPetPacks.preferredOrder),
      "Built-in pack set does not match the published order")
    try require(stage.isPanelCreated, "Enabling did not create the pet panel")
    try require(stage.state.phase == .idle, "Enabling did not settle into the idle phase")
    try require(stage.isAnimationTaskRunning, "Idle phase did not start the 2 fps breathing animation task")
    try require(stage.state.targetFPS == 2, "Idle phase targetFPS was not 2")
    let panel = try requirePanel(stage)
    try require(panel.styleMask.contains(.borderless), "Pet panel is not borderless")
    try require(panel.styleMask.contains(.nonactivatingPanel), "Pet panel is not non-activating")
    try require(panel.level == .floating, "Pet panel is not on the floating level")
    try require(panel.animationBehavior == .none, "Pet panel animates its show/hide")
    try require(!panel.isOpaque, "Pet panel is opaque")
    try require(
      panel.stageView.spriteLayer.magnificationFilter == .nearest,
      "Pet sprite layer does not use nearest-neighbour magnification")
    try require(
      panel.stageView.spriteLayer.minificationFilter == .nearest,
      "Pet sprite layer does not use nearest-neighbour minification")
    try require(
      panel.stageView.spriteLayer.hasLoadedImage,
      "Pet sprite layer did not load the built-in spritesheet")
    let panelCount = NSApplication.shared.windows.compactMap { $0 as? PetPanelController }.count
    try require(panelCount == 1, "Expected exactly one pet panel, found \(panelCount)")
    assertions.append("enablingLoadsFourPacksAndCreatesOneFloatingNearestPanel")

    // 3a. A working signal past the 0.5 s debounce starts exactly one animation task.
    stage.send(
      .serviceHealth(unhealthyCount: 0, startingCount: 1, pendingConfirmationCount: 0),
      at: clock.now)
    clock.advance(0.6)
    stage.send(.tick(now: clock.now), at: clock.now)
    try require(stage.state.phase == .working, "Working signal did not reach the working phase")
    try require(stage.isAnimationTaskRunning, "Working phase did not start an animation task")
    assertions.append("workingSignalPastDebounceStartsOneAnimationTask")

    // 3b. A pending confirmation shows a badge and a safe template without approval verbs.
    stage.send(
      .serviceHealth(unhealthyCount: 0, startingCount: 0, pendingConfirmationCount: 1),
      at: clock.now)
    try require(
      stage.state.phase == .needsApproval,
      "Pending confirmation did not reach the needs-approval phase")
    try require(stage.state.badgeCount == 1, "Pending confirmation did not raise a badge")
    let approvalBubble = try requireBubble(stage)
    try require(
      approvalBubble.text.contains("待确认"),
      "Approval bubble does not describe a pending confirmation")
    try require(
      !approvalBubble.text.contains("点击批准") && !approvalBubble.text.contains("点击执行"),
      "Approval bubble uses an approval-triggering verb")
    assertions.append("needsApprovalShowsBadgeAndSafeTemplate")

    // 4. A live radar.v1.json wakes the file watcher and drives the phase.
    stage.send(
      .serviceHealth(unhealthyCount: 0, startingCount: 0, pendingConfirmationCount: 0),
      at: clock.now)
    try await writeRadar(
      state: "waitingOnHuman", agentID: "task_approval", kind: "codex", to: agentStatus)
    try await waitUntil("radar needs-approval") { stage.state.phase == .needsApproval }
    try require(
      stage.state.badgeCount >= 1,
      "Radar waiting-on-human did not raise a badge")
    assertions.append("liveRadarFileWakesWatcherAndRequestsApproval")

    try await writeRadar(state: "working", agentID: "task_worker", kind: "codex", to: agentStatus)
    // The debounce window starts when the reducer first observes the working agent.
    try await waitUntil("radar working snapshot applied") {
      stage.state.radarSnapshot?.totals.working == 1
    }
    clock.advance(0.6)
    try await writeRadar(state: "working", agentID: "task_worker_2", kind: "codex", to: agentStatus)
    try await waitUntil("radar working") { stage.state.phase == .working }
    try require(stage.isAnimationTaskRunning, "Radar working phase did not start an animation task")
    assertions.append("liveRadarFileUpdatesPhaseToWorking")

    // 5. A blocked secret shows a rule-label-only bubble.
    stage.send(.secretBlocked(ruleID: "github-token"), at: clock.now)
    try require(
      stage.state.phase == .secretBlocked,
      "Blocked secret did not reach the secret-blocked phase")
    let secretBubble = try requireBubble(stage)
    try require(secretBubble.tag == "密钥守卫", "Secret bubble lost its rule tag")
    try require(
      secretBubble.text.contains("GitHub Token"),
      "Secret bubble does not name the blocked rule")
    try require(
      !secretBubble.text.contains("ghp_"),
      "Secret bubble leaked raw credential bytes")
    try require(
      secretBubble.text.contains("已拦截"),
      "Secret bubble does not report that the capture was blocked")
    assertions.append("secretBlockedShowsRuleLabelOnlyBubble")

    // 6. Mini edge-peek and corner snapping stay clamped inside the screen bounds.
    let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let panelSize = NSSize(width: 104, height: 104)
    for corner in PetAnchorCorner.allCases {
      var cornerPreferences = stage.preferences
      cornerPreferences.anchorCorner = corner
      cornerPreferences.customOrigin = nil
      let origin = PetPanelController.resolvedOrigin(
        preferences: cornerPreferences, panelSize: panelSize, in: visible)
      try require(
        origin.x >= visible.minX && origin.y >= visible.minY,
        "Corner \(corner.rawValue) resolved outside the visible frame")
      try require(
        origin.x + panelSize.width <= visible.maxX && origin.y + panelSize.height <= visible.maxY,
        "Corner \(corner.rawValue) resolved outside the visible frame")
    }
    let snapped = PetPanelController.snapOrigin(
      NSPoint(x: visible.minX - 400, y: visible.minY - 400),
      panelSize: panelSize,
      in: visible)
    try require(snapped.corner == .bottomLeft, "Snap origin did not resolve the bottom-left corner")
    try require(
      snapped.origin.x >= visible.minX && snapped.origin.y >= visible.minY,
      "Snap origin escaped the visible frame")
    let snappedTop = PetPanelController.snapOrigin(
      NSPoint(x: visible.maxX, y: visible.maxY),
      panelSize: panelSize,
      in: visible)
    try require(snappedTop.corner == .topRight, "Snap origin did not resolve the top-right corner")
    try require(
      snappedTop.origin.x + panelSize.width <= visible.maxX,
      "Snapped origin escaped the right screen edge")

    var peekPreferences = stage.preferences
    peekPreferences.miniEdgePeek = true
    peekPreferences.anchorCorner = .bottomRight
    peekPreferences.customOrigin = nil
    stage.setPreferences(peekPreferences)
    let peekPanel = try requirePanel(stage)
    peekPanel.reposition(animated: false)
    let collapsedSliver = peekPanel.frame.intersection(visible)
    let visibleSliver = visible.maxX - peekPanel.frame.minX
    let expectedSliver = PetPanelController.miniPeekSliverWidth(scale: peekPreferences.scale)
    try require(
      visibleSliver > 0 && visibleSliver <= expectedSliver + 1,
      "Mini edge-peek did not leave a bounded sliver on screen (\(visibleSliver)pt vs \(expectedSliver)pt)")
    try require(stage.isCollapsedMiniEdgePeek, "Collapsed mini edge-peek did not activate edgePeek mode")
    try require(
      peekPanel.stageView.spriteLayer.currentFrameIndex == 32,
      "Collapsed mini edge-peek did not switch to waving edgePeek frame 32")

    // Hovering in mini edge-peek must expand flush to the edge so the expanded frame strictly
    // contains the entire collapsed sliver (preventing hover-enter/exit flicker oscillation),
    // and the speech bubble must hide again once collapsed.
    try require(!peekPanel.isBubbleVisible, "Collapsed mini edge-peek should not show a floating bubble")
    stage.send(.userInteraction(kind: .hovered(true)), at: clock.now)
    peekPanel.reposition(animated: false)
    try require(
      peekPanel.frame.contains(collapsedSliver),
      "Expanded mini edge-peek frame \(peekPanel.frame) does not contain collapsed sliver \(collapsedSliver)")
    try require(peekPanel.isBubbleVisible, "Hovered expanded mini edge-peek did not show bubble")
    stage.send(.userInteraction(kind: .hovered(false)), at: clock.now)
    try require(!peekPanel.isBubbleVisible, "Un-hovered collapsed mini edge-peek left bubble visible")
    assertions.append("miniEdgePeekAndSnapOriginStayInsideScreenBounds")

    // 7. An active Smart Break hides the panel and stops every animation task.
    stage.send(.breakState(phase: .active), at: clock.now)
    try require(stage.state.shouldHidePanel, "Active break did not hide the pet panel")
    try require(!stage.isAnimationTaskRunning, "Active break left an animation task running")
    assertions.append("activeBreakHidesPanelAndStopsAnimation")

    // 8. Synchronous shutdown leaves nothing behind.
    stage.shutdown()
    try require(!stage.isPanelCreated, "Shutdown left the pet panel alive")
    try require(!stage.isAnimationTaskRunning, "Shutdown left an animation task alive")
    try require(!stage.isRadarWatcherRunning, "Shutdown left the radar watcher alive")
    assertions.append("synchronousShutdownLeavesNoPanelTaskOrWatcher")

    // 9. Normalized high-res Codex (48x52) geometry & filter selection (PET-MKT-V1 / V2).
    let codexSize = PetSize(width: 48, height: 52)
    let codexPanelSize = PetPanelController.panelSize(for: codexSize, scale: 3)
    try require(codexPanelSize == NSSize(width: 97, height: 104), "48x52 @ 3x must normalize to 97x104")
    let filterLayer = PetSpriteLayer()
    filterLayer.configureRendering(forCellSize: PetSize(width: 32, height: 32))
    try require(!filterLayer.usesLinearFiltering, "32x32 pack must use nearest-neighbor filtering")
    filterLayer.configureRendering(forCellSize: codexSize)
    try require(filterLayer.usesLinearFiltering, "48x52 transcoded pack must use linear filtering")
    let screenBounds = NSRect(x: 0, y: 0, width: 1440, height: 900)
    for corner in [PetAnchorCorner.bottomRight, .bottomLeft] {
      let geo = PetPanelController.stageGeometry(
        preferences: PetPreferences(enabled: true, scale: 3, anchorCorner: corner, miniEdgePeek: true),
        sourceSize: codexSize,
        in: screenBounds
      )
      let sliver = geo.collapsedFrame.intersection(screenBounds)
      try require(!sliver.isEmpty && geo.expandedFrame.contains(sliver), "Expanded frame must contain collapsed sliver")
    }
    assertions.append("codexNormalizedGeometryAndFilteringVerified")

    // 10. Static zero-TCC gate over the pet sources (DevPilotPetKit + bridge/settings forbid URLSession too).
    let scan = try staticScan(appRoot: appRoot)
    try require(scan["violations"] as? [String] == [], "Static zero-TCC gate found violations")
    assertions.append("staticZeroTCCGateHasNoViolation")

    evidence["builtInPackIDs"] = BuiltInPetPacks.preferredOrder
    evidence["staticScannedFiles"] = scan["files"]
    evidence["radarDirectory"] = agentStatus.path
    return [
      "result": "PASS",
      "assertions": assertions,
      "assertionCount": assertions.count,
      "evidence": evidence,
      "forbiddenAPIs": scan["forbidden"] as Any,
    ]
  }

  // MARK: - Helpers

  @MainActor
  static func requirePanel(_ stage: PetStageCoordinator) throws -> PetPanelController {
    guard let panel = stage.panelController else {
      throw HarnessFailure.assertion("The pet panel was not created")
    }
    return panel
  }

  @MainActor
  static func requireBubble(_ stage: PetStageCoordinator) throws -> PetBubbleContent {
    guard let bubble = stage.state.bubble else {
      throw HarnessFailure.assertion("The pet did not publish a speech bubble")
    }
    return bubble.content
  }

  static func require(_ condition: Bool, _ message: String) throws {
    guard condition else { throw HarnessFailure.assertion(message) }
  }

  @MainActor
  static func waitUntil(
    _ label: String,
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    guard condition() else {
      throw HarnessFailure.assertion("\(label) did not settle within \(timeout) seconds")
    }
  }

  /// Writes a valid, bounded, read-only radar snapshot with an atomic replace.
  @MainActor
  static func writeRadar(
    state: String, agentID: String, kind: String, to directory: URL
  ) async throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let payload: [String: Any] = [
      "schemaVersion": 1,
      "updatedAtUnix": Date().timeIntervalSince1970,
      "ttlSeconds": 120,
      "agents": [["id": agentID, "kind": kind, "state": state]],
      "totals": [
        "working": state == "working" ? 1 : 0,
        "waitingOnHuman": state == "waitingOnHuman" ? 1 : 0,
        "succeeded": 0,
        "failed": 0,
      ],
    ]
    let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    try data.write(to: directory.appendingPathComponent(PetRadarFileWatcher.fileName), options: [.atomic])
    // Two distinct snapshots must be produced, so let the wall clock move on.
    try await Task.sleep(for: .milliseconds(20))
  }

  /// Static zero-TCC gate. All pet sources forbid privileged TCC APIs; only the explicitly isolated
  /// opt-in `PetMarketController.swift` (in the App layer, verified 0-network on startup/disabled)
  /// may reference `URLSession`. `DevPilotPetKit` itself stays 100% zero-network.
  static func staticScan(appRoot: URL) throws -> [String: Any] {
    let tccForbidden = [
      "CGEvent.tapCreate",
      "AXUIElement",
      "CGWindowListCreateImage",
      "addGlobalMonitorForEvents",
      "NSAppleScript",
    ]
    let forbidden = tccForbidden + ["URLSession"]
    let networkAllowlistedAppFiles: Set<String> = ["PetMarketController.swift"]
    let packageSources = appRoot.appendingPathComponent(
      "Packages/DevPilotPetKit/Sources", isDirectory: true)
    let appSources = appRoot.appendingPathComponent("Apps/MacDevPilot", isDirectory: true)

    var files: [URL] = []
    if let enumerator = FileManager.default.enumerator(
      at: packageSources,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) {
      for case let url as URL in enumerator where url.pathExtension == "swift" {
        files.append(url)
      }
    }
    let petAppFiles = (try? FileManager.default.contentsOfDirectory(at: appSources, includingPropertiesForKeys: nil)) ?? []
    for url in petAppFiles where url.lastPathComponent.hasPrefix("Pet") && url.pathExtension == "swift" {
      files.append(url)
    }

    var violations: [String] = []
    var scanned: [String] = []
    for file in files.sorted(by: { $0.path < $1.path }) {
      let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
      scanned.append(file.path)
      let isAllowlistedMarketFile =
        file.path.hasPrefix(appSources.path) && networkAllowlistedAppFiles.contains(file.lastPathComponent)
      let rules = isAllowlistedMarketFile ? tccForbidden : forbidden
      for needle in rules where text.contains(needle) {
        violations.append("\(file.lastPathComponent) uses \(needle)")
      }
    }
    return ["files": scanned, "violations": violations, "forbidden": forbidden]
  }
}

/// A controllable clock so the debounce and hysteresis windows are deterministic.
final class HarnessClock {
  var now: Date = Date()
  func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

enum HarnessFailure: Error {
  case assertion(String)
}
