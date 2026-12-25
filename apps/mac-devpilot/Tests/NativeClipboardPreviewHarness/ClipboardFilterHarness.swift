import AppKit
import DevPilotCore
import SwiftUI

@MainActor private final class FilterFixtureBoard: ClipboardPasteboard {
  let changeCount = 0
  let permission = ClipboardPermission.allowed
  func snapshot() -> ClipboardBoardSnapshot? { nil }
  func restore(text: String, marker: Data) -> Int? { nil }
  func restore(image: ClipboardImage, marker: Data) -> Int? { nil }
}

@MainActor private final class FilterFixtureHotKey: ClipboardHotKeyRegistering {
  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  { .disabled }
  func stop() {}
}

private struct FilterFailure: Error, CustomStringConvertible {
  let description: String
}

@main private struct FilterHarness {
  @MainActor static func main() async {
    setlinebuf(stdout)
    alarm(55)
    do {
      try await ClipboardPanelController.verifyFilters(
        output: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
      alarm(0)
    } catch {
      print("FAIL \(error)")
      exit(EXIT_FAILURE)
    }
  }
}

extension ClipboardPanelController {
  private static func luminance(_ color: NSColor) throws -> CGFloat {
    guard let rgb = color.usingColorSpace(.sRGB) else {
      throw FilterFailure(description: "Could not convert to sRGB")
    }
    func linear(_ value: CGFloat) -> CGFloat {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
      + 0.0722 * linear(rgb.blueComponent)
  }

  private static func contrast(_ first: CGFloat, _ second: CGFloat) -> CGFloat {
    (max(first, second) + 0.05) / (min(first, second) + 0.05)
  }

  fileprivate static func verifyFilters(output: URL) async throws {
    let app = NSApplication.shared
    var assertions: [String] = []
    func check(_ condition: @autoclosure () -> Bool, _ label: String) throws {
      guard condition() else { throw FilterFailure(description: label) }
      assertions.append(label)
    }

    try check(app.activationPolicy() == .prohibited, "fixture starts with prohibited activation")
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    // Prime the in-process accessibility tree before SwiftUI creates the panel.
    var role: CFTypeRef?
    _ = AXUIElementCopyAttributeValue(
      AXUIElementCreateApplication(getpid()), kAXRoleAttribute as CFString, &role)
    try check(
      !app.isActive && app.keyWindow == nil, "fixture starts inactive and without a key window")
    let suite = "org.example.devpilot.clipboard-polish.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { try? FileManager.default.removeItem(at: directory) }

    let both = "合成样本：收藏且固定"
    let favored = "合成样本：仅收藏"
    let pinned = "合成样本：仅固定"
    let regular = "合成样本：普通"
    let all: Set<String> = [both, favored, pinned, regular]
    let group = "合成分组"
    let tag = "合成标签"
    do {
      let writer = ClipboardHistoryRepository(directory: directory)
      try await writer.setMode(.disk)
      for text in [both, favored, pinned, regular] { try await writer.record(text: text) }
      for entry in try await writer.list() {
        let annotation = ClipboardAnnotation(
          isFavorite: entry.text == both || entry.text == favored,
          group: entry.text == regular ? "" : group,
          tags: entry.text == both ? [tag] : [])
        try await writer.updateAnnotation(annotation, for: entry)
        if entry.text == both || entry.text == pinned {
          try await writer.setPinned(true, id: entry.id)
        }
      }
    }
    try check(
      ClipboardPreferences(defaults: defaults).save(
        ClipboardSettings(captureEnabled: false, storageMode: .disk, shortcut: nil)),
      "isolated SQLite preferences with capture explicitly off")
    let board = FilterFixtureBoard()
    let model = ClipboardController(
      directory: directory, defaults: defaults, pasteboard: board,
      hotKey: FilterFixtureHotKey(), frontmost: { nil }, automaticMonitoring: false,
      workspaceCenter: NotificationCenter())
    model.start()
    defer { model.shutdown() }
    let startupDeadline = ContinuousClock.now.advanced(by: .seconds(3))
    while model.isHistoryBusy || model.entries.count != 4 {
      guard ContinuousClock.now < startupDeadline else {
        throw FilterFailure(description: "fixture startup timed out")
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    let controller = ClipboardPanelController(
      model: model, workspaceCenter: NotificationCenter(), appCenter: NotificationCenter())
    defer { controller.close() }

    func results(_ expected: Set<String>, _ label: String) async throws {
      let deadline = ContinuousClock.now.advanced(by: .seconds(3))
      while controller.fixtureFilterSelection.isLoading
        || controller.fixtureFilterSelection.total != expected.count
        || Set(controller.fixtureFilterSelection.entries.compactMap(\.text)) != expected
      {
        guard ContinuousClock.now < deadline else {
          throw FilterFailure(
            description:
              "\(label), actual \(controller.fixtureFilterSelection.entries.compactMap(\.text))")
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      try check(true, label)
    }

    for theme in DevPilotTheme.allCases {
      let mode: DevPilotAppearanceMode = theme == .daylight ? .light : .dark
      defaults.set(mode.rawValue, forKey: DevPilotAppearanceKey.mode)
      defaults.set(theme.rawValue, forKey: DevPilotAppearanceKey.theme)
      for width in [560, 959, 960, 1100] {
        let height = width == 560 ? 360 : 560
        let label = "\(theme.rawValue)-\(width)"
        let panel = controller.fixtureFilterPanel(defaults: defaults)
        defer { panel.close() }
        panel.setContentSize(NSSize(width: width, height: height))
        guard let content = panel.contentView else {
          throw FilterFailure(description: "missing panel content")
        }
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderBack(nil)
        try await Task.sleep(for: .milliseconds(250))

        func checkFilter(_ id: String, selected: Bool, bitmap: NSBitmapImageRep) throws -> CGRect {
          let control = try node(id)
          guard control.responds(to: NSSelectorFromString("accessibilityFrame")),
            let screen = control.value(forKey: "accessibilityFrame") as? NSValue
          else { throw FilterFailure(description: "Missing frame for \(id)") }
          let frame = content.convert(panel.convertFromScreen(screen.rectValue), from: nil)
          let name = "\(label) \(id) selected=\(selected)"
          try check(
            frame.minX >= 4 && content.bounds.contains(frame) && frame.width >= 80
              && frame.height >= 28,
            "\(name) is visible at full size")
          // AX frames are in points. Bitmap rows count from the top, including at Retina scale.
          let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
          let top = content.isFlipped ? frame.minY : content.bounds.maxY - frame.maxY
          let rect = CGRect(x: frame.minX, y: top, width: frame.width, height: frame.height)
          func sample(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
            guard let color = bitmap.colorAt(x: Int(x * scale), y: Int(y * scale)),
              color.alphaComponent > 0.95
            else { throw FilterFailure(description: "\(name) missing fill") }
            return try luminance(color)
          }
          // Sample the rendered fill inside the left padding. The display profile can
          // change the final pixel values relative to the source palette.
          let background = try sample(rect.minX + 5, rect.midY)
          let surface = try sample(rect.minX - 3, rect.midY)
          let fillContrast = contrast(background, surface)
          try check(
            selected ? fillContrast >= 3 : fillContrast < 3,
            "\(name) fill vs panel \(fillContrast)")
          var icon = 0
          var text = 0
          var edge = 0
          var interior = 0
          for y in Int(ceil(rect.minY * scale))..<Int(rect.maxY * scale) {
            for x in Int(ceil(rect.minX * scale))..<Int(rect.maxX * scale) {
              guard let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.95 else {
                continue
              }
              let pixel = try luminance(color)
              let dx = CGFloat(x) / scale - rect.minX
              let dy = CGFloat(y) / scale - rect.minY
              if dy < 2 && dx > 16 && dx < rect.width - 16 {
                if contrast(pixel, surface) >= 3 { edge += 1 }
              } else if dy >= 4 && dy < rect.height - 4 {
                if abs(pixel - background) < 0.03 { interior += 1 }
                let ratio = contrast(pixel, background)
                if dx >= 8 && dx < 25 && ratio >= 3 { icon += 1 }
                if dx >= 27 && dx < rect.width - 7 && ratio >= 4.5 { text += 1 }
              }
            }
          }
          try check(
            interior > 400 && edge > 25 && icon > 8 && text > 50,
            "\(name) rendered fill=\(interior) edge=\(edge) icon=\(icon) text=\(text)")
          return frame
        }

        func render(_ suffix: String? = nil) throws {
          content.layoutSubtreeIfNeeded()
          guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            throw FilterFailure(description: "bitmap unavailable")
          }
          content.cacheDisplay(in: content.bounds, to: bitmap)
          if let suffix {
            let filters = controller.fixtureFilterSelection.filters
            let favorites = try checkFilter(
              "favoritesOnly", selected: filters.favoritesOnly, bitmap: bitmap)
            let pinned = try checkFilter("pinnedOnly", selected: filters.pinnedOnly, bitmap: bitmap)
            try check(
              favorites.maxX <= pinned.minX && abs(favorites.midY - pinned.midY) <= 1,
              "\(label) \(suffix) filters are side by side")
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
              throw FilterFailure(description: "PNG conversion failed")
            }
            try png.write(
              to: output.appendingPathComponent("\(label)-\(suffix).png"), options: .atomic)
          }
        }

        func node(_ id: String) throws -> NSObject {
          let full = "devpilot.clipboard.\(id)"
          guard let element = Self.findFilterAX(content, id: full) else {
            throw FilterFailure(description: "\(label) missing AX node \(full)")
          }
          return element
        }

        func snapshot(_ suffix: String? = nil) async throws {
          try await Task.sleep(for: .milliseconds(100))
          try render(suffix)
        }

        func checkSearch() async throws {
          _ = try node("search")
          guard let field = content.subviews.compactMap({ $0 as? NSSearchField }).first,
            let cell = field.cell as? NSSearchFieldCell
          else { throw FilterFailure(description: "\(label) missing native search field") }
          try check(
            !field.drawsBackground && !field.isBezeled && !field.isBordered
              && field.backgroundColor?.alphaComponent == 0 && field.focusRingType == .none,
            "\(label) search has transparent borderless styling without a heavy focus ring")
          try check(
            field.isEditable && field.isSelectable && cell.searchButtonCell != nil
              && cell.cancelButtonCell != nil && field.delegate === controller
              && field.accessibilityLabel() == "搜索剪贴板历史"
              && field.placeholderAttributedString?.string.isEmpty == false,
            "\(label) retains native editing, search/cancel, placeholder and AX label")
          let textRect = cell.searchTextRect(forBounds: field.bounds)
          try check(
            abs(textRect.midY - field.bounds.midY) <= 3
              && field.bounds.height <= 24,
            "\(label) native search text and editing rect are vertically centered")

          func capture() throws -> NSBitmapImageRep {
            content.layoutSubtreeIfNeeded()
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
              throw FilterFailure(description: "\(label) search bitmap unavailable")
            }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            return bitmap
          }
          field.isHidden = true
          let surface = try capture()
          field.isHidden = false
          let placeholder = try capture()
          try placeholder.representation(using: .png, properties: [:])?.write(
            to: output.appendingPathComponent("\(label)-search-placeholder.png"), options: .atomic)
          field.stringValue = regular
          controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
          try await results([regular], "\(label) native search updates filtered results")
          let entered = try capture()
          let frame = field.convert(field.bounds, to: content)
          let scale = CGFloat(surface.pixelsWide) / content.bounds.width
          let top = content.isFlipped ? frame.minY : content.bounds.maxY - frame.maxY
          let rect = CGRect(x: frame.minX, y: top, width: frame.width, height: frame.height)
          func difference(_ bitmap: NSBitmapImageRep, x: Int, y: Int) throws -> CGFloat {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
              let background = surface.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            else { throw FilterFailure(description: "\(label) missing search pixels") }
            return max(
              abs(color.redComponent - background.redComponent),
              abs(color.greenComponent - background.greenComponent),
              abs(color.blueComponent - background.blueComponent))
          }
          // Compare the actual panel with its search field hidden. The empty right-hand
          // lane must reveal exactly the same surface with placeholder and entered text.
          // A filled well or default bezel changes thousands of these rendered pixels.
          var filled = 0
          var samples = 0
          var inkRows: [Int] = []
          var placeholderRows: [Int] = []
          var gapInk = 0
          for y in Int((rect.minY + 1) * scale)..<Int((rect.maxY - 1) * scale) {
            for x in Int((rect.maxX - 100) * scale)..<Int((rect.maxX - 30) * scale) {
              samples += 1
              if try difference(placeholder, x: x, y: y) > 0.02
                || difference(entered, x: x, y: y) > 0.02
              {
                filled += 1
              }
            }
            for x in Int((rect.minX + 35) * scale)..<Int((rect.minX + 175) * scale) {
              if try difference(entered, x: x, y: y) > 0.2 { inkRows.append(y) }
              if try difference(placeholder, x: x, y: y) > 0.2 { placeholderRows.append(y) }
            }
            for x in Int((rect.minX + 22) * scale)..<Int((rect.minX + 24) * scale) {
              if try difference(placeholder, x: x, y: y) > 0.02
                || difference(entered, x: x, y: y) > 0.02
              {
                gapInk += 1
              }
            }
          }
          try check(
            samples > 1000 && filled == 0,
            "\(label) rendered placeholder and entered search reveal panel surface (\(samples) pixels)"
          )
          guard let first = inkRows.min(), let last = inkRows.max() else {
            throw FilterFailure(description: "\(label) entered search text is not visible")
          }
          let inkCenter = CGFloat(first + last) / (2 * scale)
          try entered.representation(using: .png, properties: [:])?.write(
            to: output.appendingPathComponent("\(label)-search-entered.png"), options: .atomic)
          try check(
            inkRows.count > 50 && abs(inkCenter - rect.midY) <= 3,
            "\(label) rendered search glyphs center=\(inkCenter) expected=\(rect.midY), ink=\(inkRows.count)"
          )
          guard let placeholderFirst = placeholderRows.min(),
            let placeholderLast = placeholderRows.max()
          else { throw FilterFailure(description: "\(label) placeholder is not visible") }
          try check(
            abs(CGFloat(placeholderFirst + placeholderLast) / (2 * scale) - rect.midY) <= 3
              && placeholderRows.count > 50 && gapInk == 0,
            "\(label) placeholder center=\(CGFloat(placeholderFirst + placeholderLast) / (2 * scale)) expected=\(rect.midY) ink=\(placeholderRows.count) gapInk=\(gapInk)"
          )
          guard let cancel = cell.cancelButtonCell, let action = cancel.action else {
            throw FilterFailure(description: "\(label) missing native cancel action")
          }
          try check(
            app.sendAction(action, to: cancel.target, from: field),
            "\(label) dispatches native cancel action without a pointer click")
          try await results(all, "\(label) native cancel clears search and restores rows")
          try check(field.stringValue.isEmpty, "\(label) native cancel clears the field")
          try check(
            panel.makeFirstResponder(field), "\(label) search accepts an in-process responder")
          guard let editor = field.currentEditor() as? NSTextView else {
            throw FilterFailure(description: "\(label) native field editor unavailable")
          }
          try check(
            !editor.drawsBackground && editor.insertionPointColor == field.textColor,
            "\(label) native editor is transparent with a text-colored caret")
          let editingRect = editor.convert(editor.bounds, to: field)
          let padding = editor.textContainer?.lineFragmentPadding ?? 0
          try check(
            abs(editingRect.minX + padding - textRect.minX) <= 2
              && abs(editingRect.maxX - padding - textRect.maxX) <= 2,
            "\(label) editing region \(editingRect) stays between search and cancel buttons")
          let focused = try capture()
          try focused.representation(using: .png, properties: [:])?.write(
            to: output.appendingPathComponent("\(label)-search-focused.png"), options: .atomic)
          editor.setMarkedText(
            "合成输入", selectedRange: NSRange(location: 4, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
          controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
          try check(
            editor.hasMarkedText() && controller.fixtureFilterSelection.filters.query.isEmpty,
            "\(label) marked text stays in native editor without filtering before commit")
          editor.unmarkText()
          field.abortEditing()
          panel.makeFirstResponder(nil)
          field.stringValue = ""
          controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
          try await results(all, "\(label) composition fixture restores empty search")
        }

        func verifyToggle(_ id: String, name: String, isOn: Bool) throws {
          let control = try node(id)
          let titleElement = Self.filterAXRead(control, "accessibilityTitleUIElement") as? NSObject
          let title =
            Self.filterAXRead(control, "accessibilityLabel") as? String
            ?? titleElement.flatMap { Self.filterAXRead($0, "accessibilityValue") as? String }
          let role = Self.filterAXRead(control, "accessibilityRole") as? String
          let value = Self.filterAXRead(control, "accessibilityValue")
          let state = (value as? NSNumber)?.boolValue
          try check(
            role == "AXCheckBox" && title == name && state == isOn,
            "\(label) AX \(name) exposes checkbox state \(isOn)")
        }

        func activate(_ id: String) throws {
          let element = try node(id)
          let selector = NSSelectorFromString("accessibilityPerformPress")
          guard element.responds(to: selector), let implementation = element.method(for: selector)
          else {
            throw FilterFailure(description: "\(label) \(id) missing AXPress")
          }
          typealias Press = @convention(c) (NSObject, Selector) -> ObjCBool
          let press = unsafeBitCast(implementation, to: Press.self)
          try check(press(element, selector).boolValue, "\(label) AXPress \(id)")
        }

        try await results(all, "\(label) shows all four entries")
        try await snapshot("unselected")
        try await checkSearch()
        try verifyToggle("favoritesOnly", name: "只看收藏", isOn: false)
        try verifyToggle("pinnedOnly", name: "只看固定", isOn: false)
        for id in [
          "search", "sourceFilter", "kindFilter", "timeFilter", "groupFilter", "tagFilter",
          "clearFilters",
        ] {
          _ = try node(id)
        }
        try check(true, "\(label) retains all other filter and search identifiers")
        try activate("favoritesOnly")
        try await results([both, favored], "\(label) favorite filter includes both favorite rows")
        try await snapshot("favorites-selected")
        try verifyToggle("favoritesOnly", name: "只看收藏", isOn: true)
        try verifyToggle("pinnedOnly", name: "只看固定", isOn: false)
        try activate("pinnedOnly")
        try await results(
          [both], "\(label) intersection excludes favorite-only and pinned-only rows")
        try await snapshot("both-selected")
        try verifyToggle("pinnedOnly", name: "只看固定", isOn: true)
        try activate("favoritesOnly")
        try await results([both, pinned], "\(label) pinned filter includes both pinned rows")
        try await snapshot("pinned-selected")
        try verifyToggle("favoritesOnly", name: "只看收藏", isOn: false)
        controller.fixtureFilterSelection.filters.group = group
        controller.fixtureFilterSelection.filters.tag = tag
        try await results([both], "\(label) group and tag compose with pinning")
        try await snapshot()
        try activate("clearFilters")
        try await results(all, "\(label) clear restores all rows")
        try await snapshot()
        try verifyToggle("pinnedOnly", name: "只看固定", isOn: false)
        try check(
          controller.fixtureFilterSelection.filters == .init(),
          "\(label) clear resets filter bindings")
        try check(
          panel.alphaValue == 0 && panel.ignoresMouseEvents && !panel.isKeyWindow
            && panel.styleMask.contains(.nonactivatingPanel) && !app.isActive
            && app.keyWindow == nil,
          "\(label) production panel stays invisible and non-key in the inactive fixture process")
      }
    }
    let daylight = DevPilotPalette(.daylight)
    let switchHost = NSHostingView(
      rootView: HStack(spacing: 20) {
        Toggle("关闭", isOn: .constant(false)).toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
        Toggle("开启", isOn: .constant(true)).toggleStyle(ClipboardSettingsSwitch(showsLabel: false))
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .foregroundStyle(daylight.text)
      .background(daylight.window)
      .environment(\.devPilotPalette, daylight))
    switchHost.frame = NSRect(x: 0, y: 0, width: 120, height: 48)
    switchHost.layoutSubtreeIfNeeded()
    guard let switchBitmap = switchHost.bitmapImageRepForCachingDisplay(in: switchHost.bounds)
    else {
      throw FilterFailure(description: "setting switch bitmap unavailable")
    }
    switchHost.cacheDisplay(in: switchHost.bounds, to: switchBitmap)
    guard let switchPNG = switchBitmap.representation(using: .png, properties: [:]) else {
      throw FilterFailure(description: "setting switch PNG unavailable")
    }
    try switchPNG.write(
      to: output.appendingPathComponent("light-settings-switch.png"), options: .atomic)

    // Each switch is 34 pt wide with a 15 pt thumb inset by 3 pt. Sample both
    // ends away from antialiased edges and compare them with the adjacent surface.
    let scale = CGFloat(switchBitmap.pixelsWide) / switchHost.bounds.width
    func middlePixel(_ x: CGFloat) throws -> CGFloat {
      guard let color = switchBitmap.colorAt(x: Int(x * scale), y: switchBitmap.pixelsHigh / 2)
      else { throw FilterFailure(description: "Missing switch pixels") }
      return try luminance(color)
    }
    let surface = try middlePixel(60)
    for (state, thumbX, trackX) in [("off", 26, 40), ("on", 94, 80)] {
      let thumb = try middlePixel(CGFloat(thumbX))
      let track = try middlePixel(CGFloat(trackX))
      let ratio = contrast(thumb, track)
      try check(
        thumb > track && ratio >= 3 && contrast(surface, track) >= 3,
        "daylight \(state) switch thumb vs track \(ratio)")
    }
    try check(board.changeCount == 0, "filter UI leaves the fake pasteboard untouched")
    let report: [String: Any] = ["result": "PASS", "assertions": assertions]
    print(String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
  }

  private static func filterAXRead(_ object: NSObject, _ selectorName: String) -> Any? {
    let selector = NSSelectorFromString(selectorName)
    guard object.responds(to: selector) else { return nil }
    return object.perform(selector)?.takeUnretainedValue()
  }

  private static func findFilterAX(_ root: NSView, id: String) -> NSObject? {
    var visited: [ObjectIdentifier: NSObject] = [:]
    func walk(_ item: Any, depth: Int) -> NSObject? {
      guard depth < 30, let object = item as? NSObject,
        visited.updateValue(object, forKey: ObjectIdentifier(object)) == nil
      else { return nil }
      let identifier =
        filterAXRead(object, "accessibilityIdentifier") as? String
        ?? filterAXLegacy(object, "AXIdentifier") as? String
      if identifier == id { return object }
      let legacy = filterAXLegacy(object, "AXChildren") as? [Any]
      let children =
        (filterAXRead(object, "accessibilityChildren") as? [Any] ?? [])
        + (filterAXRead(object, "accessibilityChildrenInNavigationOrder") as? [Any] ?? [])
        + (legacy ?? []) + ((object as? NSView)?.subviews ?? [])
      for child in children {
        if let match = walk(child, depth: depth + 1) { return match }
      }
      return nil
    }
    return walk(root, depth: 0)
  }

  private static func filterAXLegacy(_ object: NSObject, _ attribute: String) -> Any? {
    let selector = NSSelectorFromString("accessibilityAttributeValue:")
    guard object.responds(to: selector) else { return nil }
    return object.perform(selector, with: attribute as NSString)?.takeUnretainedValue()
  }
}
