import Foundation
import Testing

@testable import DevPilotCore

@Suite("WindowLayout core logic and strict persistence")
struct WindowLayoutTests {
  // MARK: - Test Fixtures

  private let primaryDisplay = WindowLayoutDisplay(
    id: 1,
    frame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 900),
    visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 875),
    isPrimaryOrigin: true
  )

  private let leftNegativeDisplay = WindowLayoutDisplay(
    id: 2,
    frame: WindowLayoutRect(x: -1920, y: 0, width: 1920, height: 1080),
    visibleFrame: WindowLayoutRect(x: -1920, y: 60, width: 1920, height: 995)
  )

  private let bottomNegativeDisplay = WindowLayoutDisplay(
    id: 3,
    frame: WindowLayoutRect(x: 0, y: -1080, width: 1920, height: 1080),
    visibleFrame: WindowLayoutRect(x: 70, y: -1080, width: 1850, height: 1055)
  )

  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "devpilot.windowLayout.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  private func goldenJSONString(
    enabled: Bool = false,
    screenGap: Double = 0,
    windowGap: Double = 0,
    bindings: String = """
      {"leftHalf":{"command":false,"control":true,"keyCode":123,"option":true,"shift":false}}
      """,
    ignored: String = "[]"
  ) -> String {
    """
    {
      "schemaVersion": 1,
      "settings": {
        "bindings": \(bindings),
        "enabled": \(enabled),
        "ignoredBundleIdentifiers": \(ignored),
        "pickerEnabled": true,
        "pickerShortcut": {"command":false,"control":true,"keyCode":49,"option":true,"shift":false},
        "previewEnabled": true,
        "reserveStageManagerStrip": false,
        "screenGap": \(screenGap),
        "sideRepeatCyclesThirds": false,
        "windowGap": \(windowGap)
      }
    }
    """
  }

  // MARK: - Models & Stage Manager

  @Test func stageManagerStripReservationAppliesOnce() {
    let visible = WindowLayoutRect(x: 0, y: 0, width: 1440, height: 875)
    let leading = WindowLayoutDisplay.reservingStageManagerStrip(in: visible, stripWidth: 148)
    #expect(leading == WindowLayoutRect(x: 148, y: 0, width: 1292, height: 875))

    let trailing = WindowLayoutDisplay.reservingStageManagerStrip(
      in: visible, stripWidth: 148, onTrailingEdge: true
    )
    #expect(trailing == WindowLayoutRect(x: 0, y: 0, width: 1292, height: 875))

    let display = WindowLayoutDisplay(
      id: 1,
      frame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 900),
      visibleFrame: leading
    )
    let maxed = WindowLayoutGeometry.targetRect(
      for: .action(.maximize),
      currentRect: WindowLayoutRect(x: 200, y: 100, width: 600, height: 400),
      displays: [display],
      screenGap: 0,
      windowGap: 0
    )
    #expect(maxed == leading)
  }

  @Test func actionMetadataAndGapExemptions() {
    #expect(WindowLayoutAction.nextDisplay.isFrameless)
    #expect(WindowLayoutAction.previousDisplay.isFrameless)
    #expect(WindowLayoutAction.restore.isFrameless)
    #expect(!WindowLayoutAction.leftHalf.isFrameless)

    #expect(WindowLayoutAction.maximize.exemptsWindowGap)
    #expect(WindowLayoutAction.center.exemptsWindowGap)
    #expect(WindowLayoutAction.centerHalf.exemptsWindowGap)
    #expect(WindowLayoutAction.centerTwoThirds.exemptsWindowGap)
    #expect(WindowLayoutAction.nextDisplay.exemptsWindowGap)
    #expect(WindowLayoutAction.previousDisplay.exemptsWindowGap)
    #expect(WindowLayoutAction.restore.exemptsWindowGap)
    #expect(!WindowLayoutAction.leftHalf.exemptsWindowGap)
    #expect(!WindowLayoutAction.topRight.exemptsWindowGap)
    #expect(!WindowLayoutAction.leftThird.exemptsWindowGap)
  }

  // MARK: - Geometry

  @Test func appKitAndAXRoundTripAcrossNegativeAndDockDisplays() {
    let displays = [leftNegativeDisplay, primaryDisplay, bottomNegativeDisplay]
    let topY = WindowLayoutGeometry.menuBarScreenTopY(in: displays)
    #expect(topY == 900)

    let samples = [
      WindowLayoutRect(x: 100, y: 120, width: 800, height: 600),
      WindowLayoutRect(x: -1800, y: 120, width: 900, height: 700),
      WindowLayoutRect(x: 140, y: -900, width: 1000, height: 650),
      WindowLayoutRect(x: 0, y: 0, width: 1440, height: 875),
    ]

    for rect in samples {
      let ax = WindowLayoutGeometry.appKitToAX(rect, menuBarTopY: topY)
      let back = WindowLayoutGeometry.axToAppKit(ax, menuBarTopY: topY)
      #expect(abs(back.x - rect.x) <= 0.001)
      #expect(abs(back.y - rect.y) <= 0.001)
      #expect(abs(back.width - rect.width) <= 0.001)
      #expect(abs(back.height - rect.height) <= 0.001)
    }

    // Bottom secondary sits strictly below primary top edge -> AX y >= 900
    let bottomAX = WindowLayoutGeometry.appKitToAX(
      WindowLayoutRect(x: 100, y: -500, width: 400, height: 500),
      menuBarTopY: topY
    )
    #expect(abs(bottomAX.y - 900) <= 0.001)
  }

  @Test func normalizeDisplaysDeduplicatesMirrorsAndSortsDeterministically() {
    let mirror = WindowLayoutDisplay(
      id: 99,
      frame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 900),
      visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 850),
      isPrimaryOrigin: false
    )
    let invalid = WindowLayoutDisplay(
      id: 77,
      frame: WindowLayoutRect(x: 0, y: 0, width: 0, height: 900),
      visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 0, height: 900)
    )
    let raw = [primaryDisplay, mirror, bottomNegativeDisplay, leftNegativeDisplay, invalid]
    let normalized = WindowLayoutGeometry.normalizeDisplays(raw)

    #expect(normalized.map(\.id) == [2, 3, 1])
    #expect(normalized.last?.isPrimaryOrigin == true)
    #expect(normalized.last?.visibleFrame.height == 875)
  }

  @Test func presetRectsAndUniformWindowGapRounding() {
    let display = WindowLayoutDisplay(
      id: 1,
      frame: WindowLayoutRect(x: 0, y: 0, width: 1000, height: 800),
      visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 1000, height: 800)
    )
    let current = WindowLayoutRect(x: 100, y: 100, width: 500, height: 400)

    func rect(_ spec: WindowLayoutTargetSpec, screenGap: Double = 0, windowGap: Double = 0)
      -> WindowLayoutRect?
    {
      WindowLayoutGeometry.targetRect(
        for: spec,
        currentRect: current,
        displays: [display],
        screenGap: screenGap,
        windowGap: windowGap
      )
    }

    // Odd windowGap (9pt): left loses floor(4.5)=4, right loses ceil(4.5)=5 -> exact 9pt gap, zero overlap
    let leftHalf = rect(.action(.leftHalf), screenGap: 10, windowGap: 9)
    let rightHalf = rect(.action(.rightHalf), screenGap: 10, windowGap: 9)
    #expect(leftHalf != nil && rightHalf != nil)
    if let l = leftHalf, let r = rightHalf {
      #expect(l.x == 10)
      #expect(r.maxX == 990)
      #expect(r.minX - l.maxX == 9)
      #expect(l.y == 10 && l.height == 780)
      #expect(r.y == 10 && r.height == 780)
    }

    // Thirds seamless tiling with even gap (8pt)
    let t1 = rect(.action(.leftThird), windowGap: 8)
    let t2 = rect(.action(.centerThird), windowGap: 8)
    let t3 = rect(.action(.rightThird), windowGap: 8)
    let l23 = rect(.action(.leftTwoThirds), windowGap: 8)
    let r23 = rect(.action(.rightTwoThirds), windowGap: 8)
    #expect(t1 != nil && t2 != nil && t3 != nil && l23 != nil && r23 != nil)
    if let t1, let t2, let t3, let l23, let r23 {
      #expect(t2.minX - t1.maxX == 8)
      #expect(t3.minX - t2.maxX == 8)
      #expect(l23.maxX == t2.maxX)
      #expect(r23.minX == t2.minX)
      #expect(t1.minX == 0 && t3.maxX == 1000)
    }

    // Corners
    let tl = rect(.action(.topLeft), windowGap: 10)
    let tr = rect(.action(.topRight), windowGap: 10)
    let bl = rect(.action(.bottomLeft), windowGap: 10)
    let br = rect(.action(.bottomRight), windowGap: 10)
    if let tl, let tr, let bl, let br {
      #expect(tr.minX - tl.maxX == 10)
      #expect(br.minX - bl.maxX == 10)
      #expect(tl.minY - bl.maxY == 10)
      #expect(tr.minY - br.maxY == 10)
    }

    // Gap-exempt presets ignore windowGap while still applying screenGap
    #expect(rect(.action(.maximize), screenGap: 12, windowGap: 20) == WindowLayoutRect(x: 12, y: 12, width: 976, height: 776))
    #expect(rect(.action(.center), screenGap: 0, windowGap: 24) == WindowLayoutRect(x: 100, y: 80, width: 800, height: 640))
    #expect(rect(.action(.centerHalf), screenGap: 0, windowGap: 24) == WindowLayoutRect(x: 250, y: 0, width: 500, height: 800))
    #expect(rect(.action(.centerTwoThirds), screenGap: 0, windowGap: 24) == WindowLayoutRect(x: 167, y: 0, width: 667, height: 800))
    #expect(rect(.action(.restore)) == nil)
  }

  @Test func tinyUsableSpaceRejectedAndCenterTenPercentClampsToMinimum() {
    let tiny = WindowLayoutDisplay(
      id: 1,
      frame: WindowLayoutRect(x: 0, y: 0, width: 140, height: 140),
      visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 140, height: 140)
    )
    // 140 - 2*32 = 76 < 80 -> rejected
    let rejected = WindowLayoutGeometry.targetRect(
      for: .action(.maximize),
      currentRect: WindowLayoutRect(x: 0, y: 0, width: 100, height: 100),
      displays: [tiny],
      screenGap: 32,
      windowGap: 0
    )
    #expect(rejected == nil)

    // 800x600 with screenGap 32 -> usable 736x536; center 10% (73.6x53.6) clamps to 80x80 centered
    let small = WindowLayoutDisplay(
      id: 2,
      frame: WindowLayoutRect(x: 0, y: 0, width: 800, height: 600),
      visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 800, height: 600)
    )
    let clamped = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.10)),
      currentRect: WindowLayoutRect(x: 0, y: 0, width: 400, height: 300),
      displays: [small],
      screenGap: 32,
      windowGap: 0
    )
    #expect(clamped == WindowLayoutRect(x: 360, y: 260, width: 80, height: 80))
  }

  @Test func crossDisplayTransferPreservesSizeAndClampsMaximize() {
    let single = WindowLayoutGeometry.targetRect(
      for: .action(.nextDisplay),
      currentRect: WindowLayoutRect(x: 100, y: 100, width: 600, height: 400),
      displays: [primaryDisplay],
      screenGap: 0,
      windowGap: 0
    )
    #expect(single == nil)

    let displays = [primaryDisplay, leftNegativeDisplay]
    // Sorted order: [leftNegativeDisplay (id 2), primaryDisplay (id 1)]
    let preserved = WindowLayoutGeometry.targetRect(
      for: .action(.previousDisplay),
      currentRect: WindowLayoutRect(x: 100, y: 175, width: 800, height: 600),
      displays: displays,
      screenGap: 0,
      windowGap: 0
    )
    #expect(preserved?.width == 800)
    #expect(preserved?.height == 600)
    #expect(preserved?.x == -1820)
    #expect(preserved?.y == 355)

    // Large window moving to smaller primary clamps to primary usable frame
    let clamped = WindowLayoutGeometry.targetRect(
      for: .action(.nextDisplay),
      currentRect: WindowLayoutRect(x: -1920, y: 60, width: 1900, height: 980),
      displays: displays,
      screenGap: 0,
      windowGap: 0
    )
    #expect(clamped == primaryDisplay.visibleFrame)

    // Maximized stays maximized
    let maximizedTransfer = WindowLayoutGeometry.targetRect(
      for: .action(.nextDisplay),
      currentRect: primaryDisplay.visibleFrame,
      displays: displays,
      screenGap: 0,
      windowGap: 0
    )
    #expect(maximizedTransfer == leftNegativeDisplay.visibleFrame)
  }

  @Test func sideRepeatCyclingAndAcceptsContract() {
    let settled = WindowLayoutRect(x: 0, y: 0, width: 720, height: 875)
    let moved = WindowLayoutRect(x: 120, y: 0, width: 720, height: 875)

    // Disabled by default
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .leftHalf,
        previousAction: .leftHalf,
        currentRect: settled,
        lastSettledRect: settled,
        lastRequestedRect: settled,
        sideRepeatCyclesThirds: false
      ) == .leftHalf
    )

    // Left cycle: leftHalf -> leftTwoThirds -> leftThird -> leftHalf
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .leftHalf,
        previousAction: .leftHalf,
        currentRect: settled,
        lastSettledRect: settled,
        lastRequestedRect: nil,
        sideRepeatCyclesThirds: true
      ) == .leftTwoThirds
    )
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .leftHalf,
        previousAction: .leftTwoThirds,
        currentRect: settled,
        lastSettledRect: settled,
        lastRequestedRect: nil,
        sideRepeatCyclesThirds: true
      ) == .leftThird
    )
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .leftHalf,
        previousAction: .leftThird,
        currentRect: settled,
        lastSettledRect: settled,
        lastRequestedRect: nil,
        sideRepeatCyclesThirds: true
      ) == .leftHalf
    )

    // Right symmetric cycle + topHalf -> maximize
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .rightHalf,
        previousAction: .rightHalf,
        currentRect: settled,
        lastSettledRect: settled,
        lastRequestedRect: nil,
        sideRepeatCyclesThirds: true
      ) == .rightTwoThirds
    )
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .topHalf,
        previousAction: .topHalf,
        currentRect: settled,
        lastSettledRect: settled,
        lastRequestedRect: nil,
        sideRepeatCyclesThirds: true
      ) == .maximize
    )

    // Moved away -> does not cycle
    #expect(
      WindowLayoutGeometry.effectiveAction(
        requested: .leftHalf,
        previousAction: .leftHalf,
        currentRect: moved,
        lastSettledRect: settled,
        lastRequestedRect: settled,
        sideRepeatCyclesThirds: true
      ) == .leftHalf
    )

    // accepts: leftHalf strictly rejects full-width rect
    let fullWidth = WindowLayoutRect(x: 0, y: 0, width: 1440, height: 875)
    #expect(
      !WindowLayoutGeometry.accepts(
        actual: fullWidth,
        target: settled,
        spec: .action(.leftHalf)
      )
    )
    #expect(
      WindowLayoutGeometry.accepts(
        actual: WindowLayoutRect(x: 2, y: 1, width: 722, height: 873),
        target: settled,
        spec: .action(.leftHalf)
      )
    )

    // accepts: restore validates against restoreReference
    let saved = WindowLayoutRect(x: 150, y: 120, width: 820, height: 610)
    #expect(
      !WindowLayoutGeometry.accepts(
        actual: saved,
        target: saved,
        spec: .action(.restore),
        restoreReference: nil
      )
    )
    #expect(
      WindowLayoutGeometry.accepts(
        actual: WindowLayoutRect(x: 154, y: 118, width: 822, height: 608),
        target: fullWidth,
        spec: .action(.restore),
        restoreReference: saved
      )
    )
    #expect(
      !WindowLayoutGeometry.accepts(
        actual: fullWidth,
        target: fullWidth,
        spec: .action(.restore),
        restoreReference: saved
      )
    )
  }

  // MARK: - History

  @Test func historyEnforcesValidIncarnationLimitDeltaAndPeekCommit() throws {
    #expect(WindowLayoutProcessIncarnation(pid: 0, launchTimeMicros: 123) == nil)
    #expect(WindowLayoutProcessIncarnation(pid: 42, launchTimeMicros: 0) == nil)
    let proc = try #require(WindowLayoutProcessIncarnation(pid: 42, launchTimeMicros: 1_700_000_000))
    #expect(WindowLayoutWindowKey.make(process: nil, windowID: 10) == nil)
    #expect(WindowLayoutWindowKey.make(process: proc, windowID: nil) == nil)
    #expect(WindowLayoutWindowKey.make(process: proc, windowID: 0) == nil)

    let keyA = try #require(WindowLayoutWindowKey.make(process: proc, windowID: 100))
    let keyB = try #require(WindowLayoutWindowKey.make(process: proc, windowID: 200))

    var history = WindowLayoutHistory()
    for i in 0..<25 {
      history.push(
        WindowLayoutRect(x: Double(i * 10), y: 20, width: 600, height: 400),
        for: keyA
      )
    }
    #expect(history.count(for: keyA) == WindowLayoutHistory.perWindowLimit)

    // < 1pt delta is skipped
    let topBefore = history.peek(for: keyA)
    history.push(
      WindowLayoutRect(x: 240.5, y: 20.4, width: 600.2, height: 400.1),
      for: keyA
    )
    #expect(history.peek(for: keyA) == topBefore)

    // >= 1pt delta pushes
    let bumped = WindowLayoutRect(x: 241, y: 20, width: 600, height: 400)
    history.push(bumped, for: keyA)
    #expect(history.peek(for: keyA) == bumped)
    #expect(history.count(for: keyA) == WindowLayoutHistory.perWindowLimit)

    // peek does not pop; commitPop pops
    #expect(history.peek(for: keyA) == bumped)
    #expect(history.commitPop(for: keyA) == bumped)
    #expect(history.peek(for: keyA) == topBefore)

    // prune removes exited keys
    history.push(WindowLayoutRect(x: 0, y: 0, width: 500, height: 500), for: keyB)
    #expect(history.trackedWindowCount == 2)
    history.prune(keeping: [keyB])
    #expect(history.trackedWindowCount == 1)
    #expect(history.peek(for: keyA) == nil)
    #expect(history.peek(for: keyB) != nil)

    history.removeAll()
    #expect(history.trackedWindowCount == 0)
  }

  // MARK: - Command Parser

  @Test func commandParserHandlesRequiredCommandsAliasesCustomAndInvalid() {
    #expect(WindowLayoutCommandParser.isCommand("/win"))
    #expect(WindowLayoutCommandParser.isCommand("/win left 1/2"))
    #expect(WindowLayoutCommandParser.isCommand("/WIN max"))
    #expect(!WindowLayoutCommandParser.isCommand("/window"))
    #expect(!WindowLayoutCommandParser.isCommand("/win2"))
    #expect(!WindowLayoutCommandParser.isCommand("left 1/2"))

    #expect(WindowLayoutCommandParser.parseSpec("/win left 1/2") == .action(.leftHalf))
    #expect(WindowLayoutCommandParser.parseSpec("/win right 2/3") == .action(.rightTwoThirds))
    #expect(WindowLayoutCommandParser.parseSpec("/win top-left") == .action(.topLeft))
    #expect(WindowLayoutCommandParser.parseSpec("/win max") == .action(.maximize))
    #expect(
      WindowLayoutCommandParser.parseSpec("/win center 80%")
        == .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.80))
    )
    #expect(
      WindowLayoutCommandParser.parseSpec("/win left 35%")
        == .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.35))
    )
    #expect(
      WindowLayoutCommandParser.parseSpec("/win top 1/3")
        == .custom(WindowLayoutCustomSpec(axis: .top, fraction: 1.0 / 3.0))
    )
    #expect(
      WindowLayoutCommandParser.parseSpec("/win bottom 1/4")
        == .custom(WindowLayoutCustomSpec(axis: .bottom, fraction: 0.25))
    )
    #expect(WindowLayoutCommandParser.parseSpec("/win next") == .action(.nextDisplay))
    #expect(WindowLayoutCommandParser.parseSpec("/win undo") == .action(.restore))
    #expect(WindowLayoutCommandParser.parseSpec("/win 左半屏") == .action(.leftHalf))
    #expect(WindowLayoutCommandParser.parseSpec("/win 右上") == .action(.topRight))
    #expect(WindowLayoutCommandParser.parseSpec("/win 居中") == .action(.center))
    #expect(WindowLayoutCommandParser.parseSpec("/win 撤销") == .action(.restore))
    #expect(
      WindowLayoutCommandParser.parseSpec("/win 左 40%")
        == .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.40))
    )

    // Invalid inputs must be rejected
    for invalid in [
      "", "/win", "gibberish", "left 5%", "left 9%", "left 101%", "left 120%",
      "left 0/2", "left 1/0", "left 3/2", "left -1/2", "left -50%", "50%", "left 50% extra", "foo 50%",
    ] {
      #expect(WindowLayoutCommandParser.parseSpec(invalid) == nil)
    }

    // Candidate filtering
    #expect(!WindowLayoutCommandParser.candidates(for: "/win").isEmpty)
    let leftCandidates = WindowLayoutCommandParser.candidates(for: "/win 左")
    #expect(leftCandidates.first?.spec == .action(.leftHalf))
    let thirdCandidates = WindowLayoutCommandParser.candidates(for: "/win 三分")
    #expect(thirdCandidates.contains(where: { $0.spec == .action(.leftThird) }))
    let customCandidates = WindowLayoutCommandParser.candidates(for: "/win left 35%")
    #expect(customCandidates.first?.spec == .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.35)))
    let screenCandidates = WindowLayoutCommandParser.candidates(for: "/win 屏")
    #expect(screenCandidates.contains(where: { $0.spec == .action(.nextDisplay) }))
  }

  // MARK: - Shortcuts

  @Test func shortcutDefaultsAreDistinctAndValidationWorks() throws {
    let picker = WindowLayoutShortcut.defaultPicker
    let bindings = WindowLayoutShortcut.defaultBindings
    #expect(picker.displayTitle == "⌃⌥Space")
    #expect(bindings.count == 17)
    try picker.validate()

    var allChords = Set<WindowLayoutShortcut>([picker])
    for (_, shortcut) in bindings {
      try shortcut.validate()
      #expect(allChords.insert(shortcut).inserted)
    }
    #expect(allChords.count == 18)

    // Arrow keys, Return, Space, and F1-F12 are supported
    #expect(WindowLayoutShortcut.supportedKeyNames[123] == "←")
    #expect(WindowLayoutShortcut.supportedKeyNames[124] == "→")
    #expect(WindowLayoutShortcut.supportedKeyNames[125] == "↓")
    #expect(WindowLayoutShortcut.supportedKeyNames[126] == "↑")
    #expect(WindowLayoutShortcut.supportedKeyNames[36] == "Return")
    #expect(WindowLayoutShortcut.supportedKeyNames[49] == "Space")
    #expect(WindowLayoutShortcut.supportedKeyNames[122] == "F1")
    #expect(WindowLayoutShortcut.supportedKeyNames[111] == "F12")

    // Invalid chords
    #expect(throws: (any Error).self) {
      try WindowLayoutShortcut(keyCode: 8, command: false, shift: false, option: false, control: false)
        .validate()
    }
    #expect(throws: (any Error).self) {
      try WindowLayoutShortcut(keyCode: 8, command: false, shift: true, option: false, control: false)
        .validate()
    }
    #expect(throws: (any Error).self) {
      try WindowLayoutShortcut(keyCode: 12, command: true).validate() // ⌘Q
    }
    #expect(throws: (any Error).self) {
      try WindowLayoutShortcut(keyCode: 49, command: true).validate() // ⌘Space
    }
    #expect(throws: (any Error).self) {
      try WindowLayoutShortcut(keyCode: 999, option: true, control: true).validate()
    }
  }

  // MARK: - Strict Preferences Store

  @MainActor
  @Test func missingDefaultsStayDisabledWithoutWriting() throws {
    try withDefaults { defaults in
      defaults.set("keep", forKey: "unrelated.key")
      let before = defaults.dictionaryRepresentation()
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(!store.settings.enabled)
      #expect(!store.requiresRecovery)
      #expect(store.settings.bindings == WindowLayoutShortcut.defaultBindings)
      #expect(NSDictionary(dictionary: defaults.dictionaryRepresentation()).isEqual(to: before))
    }
  }

  @MainActor
  @Test func saveRoundTripUsesJSONObjectForBindingsAndFiresCallback() throws {
    try withDefaults { defaults in
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      var changeCount = 0
      store.onStateDidChange = { changeCount += 1 }

      var updated = store.settings
      updated.enabled = true
      updated.screenGap = 8
      updated.windowGap = 12
      updated.sideRepeatCyclesThirds = true
      updated.ignoredBundleIdentifiers = ["com.example.IgnoredApp"]
      try store.save(updated)

      #expect(changeCount == 1)
      #expect(store.revision >= 1)

      let raw = try #require(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey))
      let text = try #require(String(data: raw, encoding: .utf8))
      // Confirm bindings is a JSON object, not Swift's default alternating array
      #expect(text.contains(#""bindings":{"bottomHalf":"#))
      #expect(!text.contains(#""bindings":["#))

      let reloaded = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(!reloaded.requiresRecovery)
      #expect(reloaded.settings == updated)
    }
  }

  @MainActor
  @Test func strictValidatorRejectsDuplicateKeysIncludingUnicodeEscapes() throws {
    let cases: [String] = [
      // Duplicate at root
      """
      {"schemaVersion":1,"schemaVersion":1,"settings":{}}
      """,
      // Duplicate at root with \uXXXX escape
      """
      {"schemaVersion":1,"\\u0073chemaVersion":1,"settings":{}}
      """,
      // Duplicate in settings
      goldenJSONString().replacingOccurrences(
        of: #""enabled": false,"#,
        with: #""enabled": false, "\u0065nabled": true,"#
      ),
      // Duplicate in bindings with \uXXXX escape
      goldenJSONString(
        bindings: """
          {"leftHalf":{"command":false,"control":true,"keyCode":123,"option":true,"shift":false},"\\u006ceftHalf":{"command":false,"control":true,"keyCode":124,"option":true,"shift":false}}
          """
      ),
      // Duplicate in shortcut object with \uXXXX escape
      goldenJSONString(
        bindings: """
          {"leftHalf":{"command":false,"control":true,"keyCode":123,"\\u006beyCode":124,"option":true,"shift":false}}
          """
      ),
    ]

    for json in cases {
      let data = Data(json.utf8)
      try withDefaults { defaults in
        defaults.set(data, forKey: WindowLayoutPreferencesStore.storageKey)
        let store = WindowLayoutPreferencesStore(defaults: defaults)
        #expect(store.requiresRecovery)
        #expect(!store.settings.enabled)
        #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == data)
      }
    }
  }

  @MainActor
  @Test func strictValidatorRejectsUnknownMissingNullInvalidTypesAndBounds() throws {
    let tooManyIgnored = (0...128).map { "\"com.example.app\($0)\"" }.joined(separator: ",")
    let badJSONs: [String] = [
      // Wrong schema version
      goldenJSONString().replacingOccurrences(of: #""schemaVersion": 1"#, with: #""schemaVersion": 2"#),
      // Non-integer schemaVersion
      goldenJSONString().replacingOccurrences(of: #""schemaVersion": 1"#, with: #""schemaVersion": 1.0"#),
      // Unknown root key
      goldenJSONString().replacingOccurrences(of: #""schemaVersion": 1,"#, with: #""schemaVersion": 1, "extra": true,"#),
      // Unknown settings key
      goldenJSONString().replacingOccurrences(of: #""enabled": false,"#, with: #""enabled": false, "mystery": 1,"#),
      // Missing settings key (syntactically valid JSON missing windowGap)
      goldenJSONString().replacingOccurrences(of: ",\n    \"windowGap\": 0.0", with: ""),
      // Explicit null
      goldenJSONString().replacingOccurrences(of: #""enabled": false"#, with: #""enabled": null"#),
      // Unknown enum key in bindings
      goldenJSONString(
        bindings: """
          {"bogusAction":{"command":false,"control":true,"keyCode":123,"option":true,"shift":false}}
          """
      ),
      // Alternating array instead of JSON object for bindings
      goldenJSONString(bindings: #"["leftHalf",{"command":false,"control":true,"keyCode":123,"option":true,"shift":false}]"#),
      // Out of range screenGap
      goldenJSONString(screenGap: 33),
      // Non-finite number overflow
      goldenJSONString().replacingOccurrences(of: #""screenGap": 0.0"#, with: #""screenGap": 1e999"#),
      // Too many ignored bundle IDs (> 128)
      goldenJSONString(ignored: "[\(tooManyIgnored)]"),
      // Invalid bundle ID
      goldenJSONString(ignored: #"["not a bundle"]"#),
      // Duplicate bundle ID
      goldenJSONString(ignored: #"["com.example.app","com.example.app"]"#),
      // Float keyCode
      goldenJSONString(
        bindings: """
          {"leftHalf":{"command":false,"control":true,"keyCode":123.0,"option":true,"shift":false}}
          """
      ),
      // Trailing comma
      goldenJSONString(ignored: #"["com.example.app",]"#),
    ]

    for json in badJSONs {
      let data = Data(json.utf8)
      try withDefaults { defaults in
        defaults.set(data, forKey: WindowLayoutPreferencesStore.storageKey)
        let store = WindowLayoutPreferencesStore(defaults: defaults)
        #expect(store.requiresRecovery)
        #expect(!store.settings.enabled)
        #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == data)
        #expect(throws: WindowLayoutPreferencesError.recoveryRequired) {
          try store.save(WindowLayoutSettings())
        }
      }
    }

    // Oversized (> 64 KiB)
    try withDefaults { defaults in
      let oversized = Data(repeating: 0x20, count: WindowLayoutPreferencesStore.maxStoredBytes + 1)
      defaults.set(oversized, forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(store.requiresRecovery)
      #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == oversized)
    }

    // Non-Data property list value
    try withDefaults { defaults in
      defaults.set("corrupt-string", forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(store.requiresRecovery)
      #expect(defaults.string(forKey: WindowLayoutPreferencesStore.storageKey) == "corrupt-string")
    }

    // UTF-8 BOM rejected
    try withDefaults { defaults in
      let bomData = Data([0xEF, 0xBB, 0xBF]) + Data(goldenJSONString().utf8)
      defaults.set(bomData, forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(store.requiresRecovery)
      #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == bomData)
    }
  }

  @MainActor
  @Test func externalModificationConflictAndReloadAtomicity() throws {
    try withDefaults { defaults in
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      var changeCount = 0
      store.onStateDidChange = { changeCount += 1 }

      // Simulate external process writing corrupt bytes after init
      let externalBytes = Data("{broken".utf8)
      defaults.set(externalBytes, forKey: WindowLayoutPreferencesStore.storageKey)

      var updated = store.settings
      updated.enabled = true
      #expect(throws: WindowLayoutPreferencesError.recoveryRequired) {
        try store.save(updated)
      }
      #expect(store.requiresRecovery)
      #expect(!store.settings.enabled)
      #expect(changeCount == 1)
      #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == externalBytes)

      // reload() keeps recovery and triggers reconciliation callback
      store.reload()
      #expect(store.requiresRecovery)
      #expect(changeCount == 2)
    }
  }

  @MainActor
  @Test func resetPreservingBackupStoresBinaryPlistAndRespectsOneMiBCap() throws {
    // Normal reset preserves exact original value (including non-Data type)
    try withDefaults { defaults in
      let original = "legacy-corrupt-string"
      defaults.set(original, forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      var changeCount = 0
      store.onStateDidChange = { changeCount += 1 }
      #expect(store.requiresRecovery)

      try store.resetPreservingBackup()
      #expect(!store.requiresRecovery)
      #expect(!store.settings.enabled)
      #expect(changeCount == 1)

      let backupData = try #require(defaults.data(forKey: WindowLayoutPreferencesStore.backupKey))
      let archive = try #require(
        PropertyListSerialization.propertyList(from: backupData, options: [], format: nil)
          as? [String: Data]
      )
      let originalPlistBytes = try #require(archive["originalValue"])
      let decodedOriginal = try PropertyListSerialization.propertyList(
        from: originalPlistBytes, options: [], format: nil
      ) as? String
      #expect(decodedOriginal == original)
    }

    // 1 MiB backup cap refuses reset without dropping previousBackup or mutating storageKey
    try withDefaults { defaults in
      let corrupt = Data("corrupt-payload".utf8)
      let hugePreviousBackup = Data(repeating: 0xAA, count: WindowLayoutPreferencesStore.maxBackupBytes)
      defaults.set(corrupt, forKey: WindowLayoutPreferencesStore.storageKey)
      defaults.set(hugePreviousBackup, forKey: WindowLayoutPreferencesStore.backupKey)

      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(store.requiresRecovery)
      #expect(throws: WindowLayoutPreferencesError.backupFailed) {
        try store.resetPreservingBackup()
      }
      #expect(store.requiresRecovery)
      #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == corrupt)
      #expect(defaults.data(forKey: WindowLayoutPreferencesStore.backupKey) == hugePreviousBackup)
    }
  }

  // MARK: - Pack A CycleMode, Minimal Preset & Custom Edge Gaps

  @Test func minimalCyclePresetIncludesDeleteAndHasSevenDistinctChords() throws {
    #expect(WindowLayoutShortcut.supportedKeyNames[51] == "⌫")
    let picker = WindowLayoutShortcut.minimalCyclePicker
    let bindings = WindowLayoutShortcut.minimalCycleBindings
    #expect(bindings.count == 6)
    #expect(bindings[.restore]?.keyCode == 51)
    #expect(bindings[.restore]?.displayTitle == "⌃⌥⌫")

    var chords = Set<WindowLayoutShortcut>([picker])
    try picker.validate()
    for (_, shortcut) in bindings {
      try shortcut.validate()
      #expect(chords.insert(shortcut).inserted)
    }
    #expect(chords.count == 7)
  }

  @Test func customEdgeAxesApplyWindowGapConsistentlyWhileCenterRemainsExempt() {
    let display = WindowLayoutDisplay(
      id: 1,
      frame: WindowLayoutRect(x: 0, y: 0, width: 1000, height: 800),
      visibleFrame: WindowLayoutRect(x: 0, y: 0, width: 1000, height: 800)
    )
    let current = WindowLayoutRect(x: 100, y: 100, width: 500, height: 400)

    let leftQuarter = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.25)),
      currentRect: current,
      displays: [display],
      screenGap: 0,
      windowGap: 10
    )
    let rightThreeQuarters = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .right, fraction: 0.75)),
      currentRect: current,
      displays: [display],
      screenGap: 0,
      windowGap: 10
    )
    #expect(leftQuarter != nil && rightThreeQuarters != nil)
    if let l = leftQuarter, let r = rightThreeQuarters {
      #expect(r.minX - l.maxX == 10)
    }

    let bottomThird = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .bottom, fraction: 1.0 / 3.0)),
      currentRect: current,
      displays: [display],
      screenGap: 0,
      windowGap: 9
    )
    let topTwoThirds = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .top, fraction: 2.0 / 3.0)),
      currentRect: current,
      displays: [display],
      screenGap: 0,
      windowGap: 9
    )
    #expect(bottomThird != nil && topTwoThirds != nil)
    if let b = bottomThird, let t = topTwoThirds {
      #expect(t.minY - b.maxY == 9)
    }

    // Center stays exempt from windowGap
    let centerWithGap = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.60)),
      currentRect: current,
      displays: [display],
      screenGap: 0,
      windowGap: 24
    )
    let centerNoGap = WindowLayoutGeometry.targetRect(
      for: .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.60)),
      currentRect: current,
      displays: [display],
      screenGap: 0,
      windowGap: 0
    )
    #expect(centerWithGap == centerNoGap)
  }

  @Test func effectiveTargetSpecCyclesQuartersAndAdvancesPastRefusedQuarter() {
    let rect0 = WindowLayoutRect(x: 0, y: 0, width: 720, height: 875)
    let expectedLeftSteps: [WindowLayoutTargetSpec] = [
      .action(.leftHalf),
      .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.25)),
      .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.75)),
    ]

    var previous: WindowLayoutCycleState?
    for expectedIndex in 0..<4 {
      let step = WindowLayoutGeometry.effectiveTargetSpec(
        requested: .leftHalf,
        previous: previous,
        currentRect: previous?.settledRect ?? rect0,
        cycleMode: .quarters
      )
      let wrapped = expectedIndex % expectedLeftSteps.count
      #expect(step.stepIndex == wrapped)
      #expect(step.spec == expectedLeftSteps[wrapped])
      // Simulate refused 1/4 write (step 1, settledRect stays at previous rect) -> next press MUST advance to 3/4 (step 2)!
      let nextSettled = (wrapped == 1) ? (previous?.settledRect ?? rect0) : WindowLayoutRect(
        x: Double(wrapped * 100), y: 0, width: 600, height: 875
      )
      previous = WindowLayoutCycleState(
        triggerAction: .leftHalf,
        attemptedStepIndex: step.stepIndex,
        targetSpec: step.spec,
        settledRect: nextSettled,
        requestedRect: rect0
      )
    }

    // Verify right/top/bottom quarters sequences are symmetric (1/2 -> 1/4 -> 3/4)
    #expect(
      WindowLayoutGeometry.cycleSteps(for: .rightHalf, cycleMode: .quarters) == [
        .action(.rightHalf),
        .custom(WindowLayoutCustomSpec(axis: .right, fraction: 0.25)),
        .custom(WindowLayoutCustomSpec(axis: .right, fraction: 0.75)),
      ]
    )
    #expect(
      WindowLayoutGeometry.cycleSteps(for: .topHalf, cycleMode: .quarters) == [
        .action(.topHalf),
        .custom(WindowLayoutCustomSpec(axis: .top, fraction: 0.25)),
        .custom(WindowLayoutCustomSpec(axis: .top, fraction: 0.75)),
      ]
    )
    #expect(
      WindowLayoutGeometry.cycleSteps(for: .bottomHalf, cycleMode: .quarters) == [
        .action(.bottomHalf),
        .custom(WindowLayoutCustomSpec(axis: .bottom, fraction: 0.25)),
        .custom(WindowLayoutCustomSpec(axis: .bottom, fraction: 0.75)),
      ]
    )

    // Dragging > 8pt resets to step 0
    let dragged = WindowLayoutRect(x: 200, y: 200, width: 600, height: 875)
    let reset = WindowLayoutGeometry.effectiveTargetSpec(
      requested: .leftHalf,
      previous: previous,
      currentRect: dragged,
      cycleMode: .quarters
    )
    #expect(reset.stepIndex == 0)
    #expect(reset.spec == .action(.leftHalf))

    // Maximize cycle: maximize -> center 80% -> center 60% -> maximize
    let maxStep0 = WindowLayoutGeometry.effectiveTargetSpec(
      requested: .maximize, previous: nil, currentRect: rect0, cycleMode: .quarters
    )
    #expect(maxStep0.spec == .action(.maximize))
    let maxState0 = WindowLayoutCycleState(
      triggerAction: .maximize, attemptedStepIndex: 0, targetSpec: maxStep0.spec,
      settledRect: rect0, requestedRect: rect0
    )
    let maxStep1 = WindowLayoutGeometry.effectiveTargetSpec(
      requested: .maximize, previous: maxState0, currentRect: rect0, cycleMode: .quarters
    )
    #expect(maxStep1.spec == .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.80)))
    let maxState1 = WindowLayoutCycleState(
      triggerAction: .maximize, attemptedStepIndex: 1, targetSpec: maxStep1.spec,
      settledRect: rect0, requestedRect: rect0
    )
    let maxStep2 = WindowLayoutGeometry.effectiveTargetSpec(
      requested: .maximize, previous: maxState1, currentRect: rect0, cycleMode: .quarters
    )
    #expect(maxStep2.spec == .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.60)))
  }

  @MainActor
  @Test func cycleModeForwardUpgradeCompatAndStrictRejection() throws {
    // Legacy JSON without cycleMode, sideRepeatCyclesThirds = true -> .thirds
    try withDefaults { defaults in
      let legacyTrue = goldenJSONString().replacingOccurrences(
        of: #""sideRepeatCyclesThirds": false"#,
        with: #""sideRepeatCyclesThirds": true"#
      )
      defaults.set(Data(legacyTrue.utf8), forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.settings.cycleMode == .thirds)
      #expect(store.settings.sideRepeatCyclesThirds)
    }

    // Default WindowLayoutSettings() enables quarter cycling while staying disabled (0-TCC)
    let defaultsSettings = WindowLayoutSettings()
    #expect(!defaultsSettings.enabled)
    #expect(defaultsSettings.cycleMode == .quarters)
    #expect(defaultsSettings.sideRepeatCyclesThirds)
    // Explicit legacy-style init(sideRepeatCyclesThirds: false) stays .off
    let explicitOff = WindowLayoutSettings(sideRepeatCyclesThirds: false)
    #expect(explicitOff.cycleMode == .off)
    #expect(!explicitOff.sideRepeatCyclesThirds)

    // Legacy JSON without cycleMode, sideRepeatCyclesThirds = false -> upgraded to .quarters
    try withDefaults { defaults in
      defaults.set(Data(goldenJSONString().utf8), forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.settings.cycleMode == .quarters)
      #expect(store.settings.sideRepeatCyclesThirds)
    }

    // Explicit "cycleMode": "off" stays .off
    try withDefaults { defaults in
      let explicitOffJSON = goldenJSONString().replacingOccurrences(
        of: #""sideRepeatCyclesThirds": false,"#,
        with: #""cycleMode": "off", "sideRepeatCyclesThirds": false,"#
      )
      defaults.set(Data(explicitOffJSON.utf8), forKey: WindowLayoutPreferencesStore.storageKey)
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      #expect(!store.requiresRecovery)
      #expect(store.settings.cycleMode == .off)
      #expect(!store.settings.sideRepeatCyclesThirds)
    }

    // Saving cycleMode = .quarters writes both cycleMode and synced sideRepeatCyclesThirds = true
    try withDefaults { defaults in
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      var next = store.settings
      next.cycleMode = .quarters
      try store.save(next)
      let raw = try #require(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey))
      let text = try #require(String(data: raw, encoding: .utf8))
      #expect(text.contains(#""cycleMode":"quarters""#))
      #expect(text.contains(#""sideRepeatCyclesThirds":true"#))

      // Changing back to .off encodes sideRepeatCyclesThirds = false
      next.cycleMode = .off
      try store.save(next)
      let rawOff = try #require(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey))
      let textOff = try #require(String(data: rawOff, encoding: .utf8))
      #expect(textOff.contains(#""cycleMode":"off""#))
      #expect(textOff.contains(#""sideRepeatCyclesThirds":false"#))
    }

    // Explicit null, unknown enum, and \uXXXX duplicate key for cycleMode rejected
    let badCases = [
      goldenJSONString().replacingOccurrences(
        of: #""sideRepeatCyclesThirds": false,"#,
        with: #""cycleMode": null, "sideRepeatCyclesThirds": false,"#
      ),
      goldenJSONString().replacingOccurrences(
        of: #""sideRepeatCyclesThirds": false,"#,
        with: #""cycleMode": "fifths", "sideRepeatCyclesThirds": false,"#
      ),
      goldenJSONString().replacingOccurrences(
        of: #""sideRepeatCyclesThirds": false,"#,
        with: #""cycleMode": "thirds", "\u0063ycleMode": "quarters", "sideRepeatCyclesThirds": false,"#
      ),
    ]
    for bad in badCases {
      let data = Data(bad.utf8)
      try withDefaults { defaults in
        defaults.set(data, forKey: WindowLayoutPreferencesStore.storageKey)
        let store = WindowLayoutPreferencesStore(defaults: defaults)
        #expect(store.requiresRecovery)
        #expect(defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == data)
      }
    }
  }

  @Test func clampedMinimumSizeAndAnchoredOrigin() {
    let leftQuarterTarget = WindowLayoutRect(x: 0, y: 0, width: 378, height: 900)
    let leftClamped = WindowLayoutRect(x: 0, y: 0, width: 500, height: 900)
    let leftQuarterSpec = WindowLayoutTargetSpec.custom(
      WindowLayoutCustomSpec(axis: .left, fraction: 0.25))
    #expect(
      WindowLayoutGeometry.acceptsClampedMinimumSize(
        actual: leftClamped, target: leftQuarterTarget, spec: leftQuarterSpec)
    )
    #expect(
      !WindowLayoutGeometry.acceptsClampedMinimumSize(
        actual: WindowLayoutRect(x: 0, y: 0, width: 300, height: 900),
        target: leftQuarterTarget,
        spec: leftQuarterSpec
      )
    )
    #expect(
      !WindowLayoutGeometry.acceptsClampedMinimumSize(
        actual: leftClamped, target: leftQuarterTarget, spec: .action(.restore))
    )

    let rightQuarterTarget = WindowLayoutRect(x: 1134, y: 0, width: 378, height: 900)
    let rightClamped = WindowLayoutRect(x: 1012, y: 0, width: 500, height: 900)
    let rightQuarterSpec = WindowLayoutTargetSpec.custom(
      WindowLayoutCustomSpec(axis: .right, fraction: 0.25))
    #expect(
      WindowLayoutGeometry.acceptsClampedMinimumSize(
        actual: rightClamped, target: rightQuarterTarget, spec: rightQuarterSpec)
    )

    let rightOrigin = WindowLayoutGeometry.anchoredAXOrigin(
      targetAX: WindowLayoutRect(x: 1134, y: 25, width: 378, height: 900),
      actualWidth: 500,
      actualHeight: 900,
      spec: rightQuarterSpec
    )
    #expect(rightOrigin.x == 1012 && rightOrigin.y == 25)

    let bottomQuarterSpec = WindowLayoutTargetSpec.custom(
      WindowLayoutCustomSpec(axis: .bottom, fraction: 0.25))
    let bottomOrigin = WindowLayoutGeometry.anchoredAXOrigin(
      targetAX: WindowLayoutRect(x: 0, y: 700, width: 1512, height: 225),
      actualWidth: 1512,
      actualHeight: 360,
      spec: bottomQuarterSpec
    )
    #expect(bottomOrigin.x == 0 && bottomOrigin.y == 565)
  }
}
