#!/usr/bin/env python3
"""MVP-07 isolated native UI audit (macOS 14+, Swift 6, no Core build required).

Run from any directory. Evidence is retained in a fresh temporary directory, or
an explicitly supplied NEW --output-dir outside the repository or under the app's
build/evidence directory. Production Appearance, CompanionAvatar and Settings sources compile unmodified.
A second Settings view copy adds non-interactive probes for local event tests.
No production composition root, services, permissions, credentials or user data
are used. In-process scripted click tests never require Accessibility permissions.
Exit 1 means a failed gate; exit 2 means the harness could not complete.
Visual approval, installed-app behavior and desktop-avatar energy remain separate.
"""

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile


SWIFT = r'''
import AppKit
import SwiftUI

// SwiftUI can leave the public self-AX tree empty in an accessory process.
// Attach noninteractive geometry probes *only in the second staged copy*,
// after the same identifier and inside the same disabled environment.
private struct EnabledProbe: PreferenceKey {
  static let defaultValue = true
  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value && nextValue()
  }
}
private struct EnabledReporter: View {
  @Environment(\.isEnabled) var enabled
  var body: some View { Color.clear.preference(key: EnabledProbe.self, value: enabled) }
}
@MainActor final class Marker: NSView {
  var key = ""
  var enabled = true
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
private struct GeometryProbe: NSViewRepresentable {
  let key: String
  let enabled: Bool
  func makeNSView(context: Context) -> Marker { Marker() }
  func updateNSView(_ view: Marker, context: Context) {
    view.key = key
    view.enabled = enabled && context.environment.isEnabled
  }
}
extension View {
  func auditDisabled(_ disabled: Bool) -> some View {
    // A disabled menu option must not make its enclosing picker look disabled.
    transformPreference(EnabledProbe.self) { $0 = true }
      .background(EnabledReporter().allowsHitTesting(false)).disabled(disabled)
  }
  func auditIdentifier(_ key: String) -> some View {
    accessibilityIdentifier(key).backgroundPreferenceValue(EnabledProbe.self) { enabled in
      GeometryProbe(key: key, enabled: enabled).allowsHitTesting(false).accessibilityHidden(true)
    }.transformPreference(EnabledProbe.self) { $0 = true }
  }
}

// SwiftUI virtual AX nodes implement the public ObjC selectors without always
// declaring NSAccessibilityProtocol conformance. Dispatch the same public APIs
// in-process so those nodes are not silently discarded by a protocol cast.
@MainActor struct AXNode {
  let object: NSObject
  func value(_ name: String) -> Any? {
    let selector = NSSelectorFromString(name)
    guard object.responds(to: selector) else { return nil }
    return object.perform(selector)?.takeUnretainedValue()
  }
  func flag(_ name: String) -> Bool {
    let selector = NSSelectorFromString(name)
    guard object.responds(to: selector) else { return false }
    typealias Function = @convention(c) (AnyObject, Selector) -> Bool
    return unsafeBitCast(object.method(for: selector), to: Function.self)(object, selector)
  }
  func accessibilityFrame() -> NSRect {
    let selector = NSSelectorFromString("accessibilityFrame")
    guard object.responds(to: selector) else { return .zero }
    typealias Function = @convention(c) (AnyObject, Selector) -> CGRect
    return unsafeBitCast(object.method(for: selector), to: Function.self)(object, selector)
  }
  func accessibilityIdentifier() -> String? { value("accessibilityIdentifier") as? String }
  func accessibilityLabel() -> String? { value("accessibilityLabel") as? String }
  func accessibilityRole() -> NSAccessibility.Role? {
    (value("accessibilityRole") as? String).map { NSAccessibility.Role(rawValue: $0) }
  }
  func accessibilityChildren() -> [Any] { value("accessibilityChildren") as? [Any] ?? [] }
  func isAccessibilityEnabled() -> Bool { flag("isAccessibilityEnabled") }
  func accessibilityPerformPress() -> Bool { flag("accessibilityPerformPress") }
}

@MainActor
final class Audit {
  var checks: [[String: Any]] = []
  var captures: [[String: Any]] = []
  var contrasts: [[String: Any]] = []
  var tree: [[String: Any]] = []
  let directory: URL
  init(_ directory: URL) { self.directory = directory }
  func check(_ name: String, _ pass: Bool, _ detail: String = "") {
    checks.append(["name": name, "passed": pass, "detail": detail])
  }
  func pump(_ duration: Double = 0.035) {
    let end = Date().addingTimeInterval(duration)
    while Date() < end { _ = RunLoop.main.run(mode: .default, before: end) }
  }
  func activeTimerModes() -> [String] {
    let loop = CFRunLoopGetMain()
    let modes = CFRunLoopCopyAllModes(loop) as? [String] ?? []
    return modes.filter { CFRunLoopGetNextTimerFireDate(loop, CFRunLoopMode(rawValue: $0 as CFString)) > 0 }
  }
  func elements(_ root: Any) -> [AXNode] {
    var result: [AXNode] = []
    var seen = Set<ObjectIdentifier>()
    func visit(_ object: Any, _ depth: Int) {
      guard depth < 100, let object = object as? NSObject,
        seen.insert(ObjectIdentifier(object)).inserted else { return }
      if object.responds(to: NSSelectorFromString("accessibilityRole")) {
        let node = AXNode(object: object)
        result.append(node)
        for child in node.accessibilityChildren() { visit(child, depth + 1) }
      }
      if let view = object as? NSView {
        for child in view.subviews { visit(child, depth + 1) }
      }
    }
    visit(root, 0)
    return result
  }
  func identifier(_ node: AXNode) -> String {
    node.accessibilityIdentifier() ?? ""
  }
  func markers(_ root: NSView) -> [Marker] {
    var result: [Marker] = []
    func visit(_ view: NSView) {
      guard !view.isHiddenOrHasHiddenAncestor else { return }
      if let node = view as? Marker, node.bounds.width > 0, node.bounds.height > 0 { result.append(node) }
      for child in view.subviews { visit(child) }
    }
    visit(root)
    return result
  }
  func find(_ suffix: String, in root: NSView) -> Marker? {
    markers(root).first { $0.key == "devpilot.companion." + suffix }
  }
  func press(_ suffix: String, in root: NSView, offset: CGPoint = .zero) -> Bool {
    guard let node = find(suffix, in: root), node.enabled, let window = node.window else { return false }
    let point = node.convert(NSPoint(
      x: node.bounds.midX + offset.x * (node.bounds.midX - 4),
      y: node.bounds.midY + offset.y * (node.bounds.midY - 3)), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
      else { return false }
      window.sendEvent(event)
    }
    pump(0.10)
    root.layoutSubtreeIfNeeded()
    let height = max(520, ceil(root.fittingSize.height))
    window.setContentSize(CGSize(width: root.bounds.width, height: height))
    root.frame.size = CGSize(width: root.bounds.width, height: height)
    root.layoutSubtreeIfNeeded()
    pump()
    return true
  }
  func auditAvatar() {
    let avatar = CompanionAvatarController()
    let headshot = CompanionSettingsModel.MaidStyle.portrait.still
    let full = CompanionSettingsModel.MaidStyle.fullLength.still
    check("avatar/portrait-crop", headshot != nil && headshot?.size.width == headshot?.size.height)
    check("avatar/portrait-full", full != nil && (full?.size.height ?? 0) > (full?.size.width ?? 0))
    check("avatar/default-off", avatar.state.activeTimerCount == 0 && avatar.state.panelCount == 0)
    avatar.setSuppressed(true)
    avatar.configure(form: "sciFiBreathingOrb", size: 96, alwaysOnTop: false,
                     clickThrough: true, autoHideAtEdge: false, subtitles: true)
    avatar.activity(true)
    avatar.showSubtitle("离线合成字幕")
    pump(0.1)
    let before = avatar.state
    pump(0.4)
    let after = avatar.state
    check("avatar/suppressed", after.isEnabled && after.isSuppressed && !after.isVisible && !after.isSubtitleVisible)
    check("avatar/hidden-zero-timers", after.activeTimerCount == 0)
    check("avatar/hidden-zero-fps", after.targetFramesPerSecond == 0 && !after.isAnimating
      && after.animationTickCount == before.animationTickCount && after.renderedFrameCount == before.renderedFrameCount)
    avatar.shutdown()
    check("avatar/shutdown", !avatar.state.isEnabled && avatar.state.activeTimerCount == 0 && avatar.state.panelCount == 0)
  }
  func fixture(enabled: Bool) -> CompanionSettingsModel {
    let model = CompanionSettingsModel()
    model.isEnabled = enabled
    model.status = enabled ? .running : .stopped
    model.storageReady = enabled
    model.onVoiceEnabled = { [weak model] value in model?.voiceActive = value }
    model.onVoicePreview = { [weak model] in model?.voiceStatus = "已试听" }
    model.hasWhisper = enabled
    model.voices = CompanionKokoro.catalog(extended: enabled).map {
      .init(id: $0.id, name: "Kokoro · " + $0.name)
    }
    if enabled {
      model.voices.insert(contentsOf: CompanionQwen.options.map {
        .init(id: $0.id, name: "Qwen3 · " + $0.name)
      }, at: 0)
    }
    model.recommendedVoice = model.voices.first?.name
    model.physicalMemoryGB = 24
    model.pets = [.init(id: "synthetic-pet", name: "测试桌宠")]
    model.jobs = [.init(id: "synthetic-job", title: "合成提醒", schedule: "0 9 * * 1-5",
                       timeZone: "Asia/Shanghai")]
    model.memoryItems = [.init(id: "synthetic-memory", text: "合成偏好：简洁回答。")]
    model.memoryProposals = [.init(id: "synthetic-proposal", text: "合成提案", source: .email)]
    model.onEnabledChanged = { [weak model] value in model?.isEnabled = value }
    model.onPreferencesChanged = { [weak model] value in model?.preferences = value }
    model.onPetSelected = { [weak model] value in model?.selectedPetID = value }
    model.onOpenPetSettings = {}
    model.onEditDocument = { _ in }
    model.onOpenDocumentsFolder = {}
    model.onResetDocuments = {}
    model.onCreateMemory = { _ in }
    model.onForgetMemories = { _ in }
    model.onExportBackup = {}
    model.onReviewProposal = { _, _ in }
    model.onNewSession = {}
    model.onAddJob = { _ in }
    model.onDeleteJob = { _ in }
    model.onJobEnabledChanged = { _, _ in }
    model.onJevEnabledChanged = { [weak model] value in model?.jevEnabled = value }
    model.onJevRegionChanged = { [weak model] value in model?.preferences.jevRegion = value }
    model.onUseJevKey = { _, _ in true }
    model.onClearJevKey = {}
    model.onEmergencyStop = {}
    model.onResumeAfterStop = {}
    model.onRecordKillSwitch = {}
    model.voiceShortcutRegistered = enabled
    model.onRecordVoiceShortcut = { [weak model] in model?.feedback = "录制语音快捷键" }
    model.wakeShortcutRegistered = enabled
    model.wakeShortcutNotice = enabled ? nil : "伴侣关闭时不注册唤起键。"
    model.onRecordWakeShortcut = { [weak model] in model?.feedback = "请求录制唤起快捷键" }
    return model
  }
  func host(_ model: CompanionSettingsModel, tab: CompanionSettingsModel.Tab,
            theme: DevPilotTheme, width: CGFloat, gutter: CGFloat, instrumented: Bool = false) -> NSHostingView<AnyView> {
    // Same generic-pane max width, insets and environment as SettingsWindowController.
    let base = instrumented
      ? AnyView(ProbedSettingsView(model: model, selectedTab: tab))
      : AnyView(CompanionSettingsView(model: model, selectedTab: tab))
    let root = base
      .frame(maxWidth: 996, alignment: .leading)
      .padding(.horizontal, gutter).padding(.top, 33).padding(.bottom, 32)
      .frame(width: width)
      .environment(\.devPilotSettingsGutter, gutter)
      .environment(\.devPilotPalette, DevPilotPalette(theme))
      .environment(\.devPilotDesign, DevPilotDesign(reduceMotion: true))
      .environment(\.colorScheme, theme == .daylight ? .light : .dark)
      .background(DevPilotPalette(theme).window)
    let view = NSHostingView(rootView: AnyView(root))
    view.sizingOptions = [.intrinsicContentSize]
    return view
  }
  func bitmap(_ view: NSView) -> NSBitmapImageRep? {
    // Fixed 1 px/pt, independent of the connected display's Retina scale.
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(view.bounds.width)),
      pixelsHigh: Int(ceil(view.bounds.height)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
  }
  func rgba(_ color: Color) -> [Double] {
    let c = NSColor(color).usingColorSpace(.sRGB)!
    return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
  }
  func composite(_ fg: [Double], _ bg: [Double], alpha: Double) -> [Double] {
    (0..<3).map { fg[$0] * alpha + bg[$0] * (1 - alpha) } + [1]
  }
  func ratio(_ a: [Double], _ b: [Double]) -> Double {
    func luminance(_ value: [Double]) -> Double {
      let linear = value.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
      return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
    }
    let x = luminance(a), y = luminance(b)
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
  }
  func contrast(_ name: String, _ fg: [Double], _ bg: [Double], minimum: Double) {
    let value = ratio(fg, bg)
    contrasts.append(["name": name, "foregroundSRGB": fg, "backgroundSRGB": bg,
                      "ratio": value, "minimum": minimum, "passed": value >= minimum])
    check("contrast/" + name, value >= minimum, String(format: "%.4f >= %.1f", value, minimum))
  }
  func auditColors() throws {
    for theme in DevPilotTheme.allCases {
      for increased in [false, true] {
        let p = DevPilotPalette(theme, increasedContrast: increased)
        let prefix = theme.rawValue + (increased ? "/increased" : "/normal")
        for (surface, background) in [("window", p.window), ("panel", p.panel),
                                      ("raised", p.raised), ("well", p.well)] {
          for (name, foreground) in [("text", p.text), ("sub", p.sub)] {
            contrast(prefix + "/" + name + "/" + surface, rgba(foreground), rgba(background), minimum: 4.5)
          }
          contrast(prefix + "/accent/" + surface, rgba(p.accent), rgba(background), minimum: 3)
        }
        contrast(prefix + "/primaryButton", [1, 1, 1, 1], rgba(p.primary), minimum: 4.5)
        // Badge tokens are rendered by the real shared primitive, on both actual parent surfaces.
        // Resolve sRGB and alpha-composite the 12% badge fill; do not compare against raw panel only.
        for (name, color) in [("sub", p.sub), ("muted", p.muted), ("accent", p.accent),
                               ("warning", p.warning), ("danger", p.danger)] {
          for (surface, parent) in [("panel", p.panel), ("window", p.window)] {
            let foreground = rgba(color), background = composite(rgba(color), rgba(parent), alpha: 0.12)
            contrast(prefix + "/badge." + name + "/" + surface, foreground, background, minimum: 4.5)
            let badge = NSHostingView(rootView: DevPilotStatusBadge(text: "状态文字", systemImage: "lock.shield", color: color)
              .padding(20).background(parent).environment(\.devPilotPalette, p))
            badge.frame.size = CGSize(width: 180, height: 72)
            badge.layoutSubtreeIfNeeded()
            if let pixels = bitmap(badge), let png = pixels.representation(using: .png, properties: [:]) {
              try png.write(to: directory.appendingPathComponent("badge-\(theme.rawValue)-\(increased)-\(name)-\(surface).png"))
              // Read the dominant rendered fill independently of the token calculation.
              // Exclude the opaque parent and resolve samples into sRGB before luminance.
              var histogram: [Int: Int] = [:]
              let parentSRGB = rgba(parent)
              for y in 0..<pixels.pixelsHigh {
                for x in 0..<pixels.pixelsWide {
                  guard let c = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.99 else { continue }
                  let values = [c.redComponent, c.greenComponent, c.blueComponent]
                  guard zip(values, parentSRGB).contains(where: { abs($0 - $1) > 2.0 / 255 }) else { continue }
                  let bytes = values.map { Int(($0 * 255).rounded()) }
                  let key = bytes[0] << 16 | bytes[1] << 8 | bytes[2]
                  histogram[key, default: 0] += 1
                }
              }
              if let fill = histogram.max(by: { $0.value < $1.value })?.key {
                let sampled = [Double((fill >> 16) & 255) / 255, Double((fill >> 8) & 255) / 255,
                               Double(fill & 255) / 255, 1]
                contrast(prefix + "/renderedBadge." + name + "/" + surface, foreground, sampled, minimum: 4.5)
              } else { check(prefix + "/badgeFillMeasured/" + name + "/" + surface, false) }
            } else { check(prefix + "/badgeCapture", false, name) }
          }
        }
      }
    }
    // A low contrast regression must be rejected by the same calculation.
    check("contrast/negative-control", ratio([0.5, 0.5, 0.5, 1], [0.55, 0.55, 0.55, 1]) < 4.5)
  }
  func auditLayout() throws {
    let scenarios: [(String, CGFloat, CGFloat)] = [
      ("content600", 648, 24), ("window720", 650, 24), ("window760", 690, 24),
      ("window1159", 1089, 24), ("window1160", 960, 42), ("window1161", 961, 42)
    ]
    for theme in DevPilotTheme.allCases {
      for tab in CompanionSettingsModel.Tab.allCases {
        for (scenario, width, gutter) in scenarios {
          try autoreleasepool {
          let started = Date()
          let model = fixture(enabled: true)
          let view = host(model, tab: tab, theme: theme, width: width, gutter: gutter)
          let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 520),
                                styleMask: [.borderless], backing: .buffered, defer: false)
          window.isReleasedWhenClosed = false
          window.contentView = view
          window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
          window.orderFront(nil)
          view.frame.size = CGSize(width: width, height: 520)
          view.layoutSubtreeIfNeeded()
          let height = max(520, ceil(view.fittingSize.height))
          window.setContentSize(CGSize(width: width, height: height))
          view.frame.size = CGSize(width: width, height: height)
          view.layoutSubtreeIfNeeded()
          pump()
          let name = "\(theme.rawValue)-\(tab.rawValue)-\(scenario)"
          guard let rep = bitmap(view), let png = rep.representation(using: .png, properties: [:]) else {
            check(name + "/capture", false); window.close(); return
          }
          try png.write(to: directory.appendingPathComponent(name + ".png"))
          captures.append(["name": name, "file": name + ".png", "surfaceWidthPt": width,
                           "contentWidthPt": width - 2 * gutter, "heightPt": height,
                           "pixelWidth": rep.pixelsWide, "pixelHeight": rep.pixelsHigh])
          check(name + "/width", abs(view.bounds.width - width) < 0.5)
          check(name + "/pixel-size", rep.pixelsWide == Int(ceil(width)) && rep.pixelsHigh == Int(ceil(height)))
          let nodes = elements(view)
          let rows = nodes.map { node -> [String: Any] in
            let rect = node.accessibilityFrame()
            return ["id": identifier(node), "role": node.accessibilityRole()?.rawValue ?? "",
                    "label": node.accessibilityLabel() ?? "", "enabled": node.isAccessibilityEnabled(),
                    "frame": [rect.minX, rect.minY, rect.width, rect.height]]
          }
          tree.append(["capture": name, "elements": rows])
          // Check every nonempty AX frame horizontally, including text descendants of buttons.
          let bounds = window.convertToScreen(view.convert(view.bounds, to: nil))
          let clipped = nodes.filter {
            let r = $0.accessibilityFrame()
            return r.width > 0 && r.height > 0 && (r.minX < bounds.minX - 1 || r.maxX > bounds.maxX + 1)
          }
          check(name + "/AX-horizontal-bounds", clipped.isEmpty,
                clipped.map { identifier($0) + ":" + ($0.accessibilityLabel() ?? "") }.joined(separator: ";"))
          let natural = view.fittingSize.height
          let probed = host(model, tab: tab, theme: theme, width: width, gutter: gutter, instrumented: true)
          window.contentView = probed
          probed.frame.size = CGSize(width: width, height: height)
          probed.layoutSubtreeIfNeeded()
          pump()
          let controls = markers(probed)
          let ids = Set(controls.map(\.key))
          let frames = controls.map { node -> [String: Any] in
            let r = node.convert(node.bounds, to: probed)
            return ["id": node.key, "enabled": node.enabled, "frame": [r.minX, r.minY, r.width, r.height]]
          }
          tree[tree.count-1]["swiftUIProbes"] = frames
          check(name + "/probe-height", abs(probed.fittingSize.height - natural) <= 1, "\(natural) vs \(probed.fittingSize.height)")
          let overflow = controls.filter {
            let frame = $0.convert($0.bounds, to: probed)
            return frame.minX < -1 || frame.maxX > width + 1
          }
          check(name + "/probe-horizontal-bounds", overflow.isEmpty, overflow.map(\.key).joined(separator: ","))

          for suffix in ["settings", "enabledToggle", "statusBadge", "tab.avatar", "tab.soul", "tab.voice", "tab.safety",
                         "wake.shortcuts", "wake.voiceRecorder", "wake.recorder", "wake.statusBadge", "wake.notice"] {
            check(name + "/SwiftUI-identifier/" + suffix, ids.contains("devpilot.companion." + suffix))
          }
          let expected: [String]
          switch tab {
          case .avatar:
            expected = ["avatar.card.sciFiBreathingOrb", "avatar.card.pixelPet", "avatar.card.vrm3DCompanion",
              "avatar.card.minimalMenuBar", "avatar.importVRM", "avatar.scalePicker", "avatar.alwaysOnTop",
              "avatar.clickThrough", "avatar.autoHideEdge", "avatar.hideInFullscreen", "avatar.idleZeroFPS", "avatar.subtitleOverlay"]
          case .soul:
            expected = ["persona.presetPicker", "persona.syncWithAvatar", "persona.modePicker", "docs.openFolder",
              "docs.resetDefaults", "memory.reflectNow", "memory.reviewProposals", "memory.create", "memory.newSession"]
              + ["SOUL.md", "IDENTITY.md", "USER.md", "AGENTS.md", "MEMORY.md", "HEARTBEAT.md"].map { "docs.row." + $0 }
          case .voice:
            expected = ["voice.wakeByName", "voice.preload", "voice.phrase", "voice.enabledToggle", "voice.asrPicker", "voice.ttsPicker",
              "voice.preview", "voice.mute", "voice.open",
              "jev.enabledToggle", "jev.statusBadge", "jev.regionPicker", "jev.apiKeyField", "jev.saveKeyButton",
              "jev.clearKeyButton", "jev.timeoutPicker", "jev.budgetPicker", "jev.usageStatsRow"]
              + [16, 24, 32, 64].map { "hardware.tierCard.\($0)" }
          case .safety:
            expected = ["search.providerPicker", "cron.proactiveToggle", "cron.quietStart", "cron.quietEnd",
              "cron.dailyLimitPicker", "cron.addJobButton", "cron.jobRow.synthetic-job", "safety.killSwitchRecorder",
              "safety.killSwitchNow", "safety.vmSandboxToggle"]
              + ["localDirectory", "obsidian", "email", "wechat", "wecom", "webSearch"].flatMap {
                ["connector.\($0).toggle", "connector.\($0).configure"]
              }
          }
          for suffix in expected { check(name + "/SwiftUI-identifier/" + suffix, ids.contains("devpilot.companion." + suffix)) }
          if tab == .safety && (scenario == "content600" || scenario == "window1160") {
            let targets = ["avatar.importVRM", "persona.presetPicker", "voice.enabledToggle", "safety.killSwitchNow"]
            for offset in [CGPoint(x: -1, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: -1), CGPoint(x: 0, y: 1)] {
              for (index, destination) in CompanionSettingsModel.Tab.allCases.enumerated() {
                let key = "tab." + destination.rawValue
                check(name + "/padding/\(offset)/" + key,
                  find(targets[index], in: probed) == nil &&
                  press(key, in: probed, offset: offset) && find(targets[index], in: probed) != nil)
              }
            }
          }
          if scenario == "content600" && theme == .daylight {
            auditActions(model, view: probed, initial: tab)
          }
          if scenario == "content600" && tab == .avatar {
            auditWakeShortcut(model, view: probed, prefix: theme.rawValue)
            // Earlier action checks deliberately latch emergency stop. This capture represents
            // an independent wake conflict while the companion and its safety binding still run.
            let wasLatched = model.isEmergencyStopLatched
            model.isEmergencyStopLatched = false
            model.wakeShortcutRegistered = false
            model.wakeShortcutNotice = "全局快捷键 ⌃⌥Space 已被其他应用占用。请更换唤起组合键，仍可从菜单栏打开对话。"
            window.contentView = view
            pump()
            let conflictHeight = max(height, ceil(view.fittingSize.height))
            window.setContentSize(CGSize(width: width, height: conflictHeight))
            view.frame.size = CGSize(width: width, height: conflictHeight)
            view.layoutSubtreeIfNeeded()
            pump()
            if let pixels = bitmap(view), let data = pixels.representation(using: .png, properties: [:]) {
              let conflict = "\(theme.rawValue)-wake-conflict-\(scenario)"
              try data.write(to: directory.appendingPathComponent(conflict + ".png"))
              captures.append(["name": conflict, "file": conflict + ".png", "surfaceWidthPt": width,
                "contentWidthPt": width - 2 * gutter, "heightPt": conflictHeight,
                "pixelWidth": pixels.pixelsWide, "pixelHeight": pixels.pixelsHigh])
            } else { check(theme.rawValue + "/wake/conflict-capture", false) }
            model.wakeShortcutRegistered = true
            model.wakeShortcutNotice = nil
            model.isEmergencyStopLatched = wasLatched
          }
          if scenario == "content600" {
            window.contentView = view
            view.frame.size = CGSize(width: width, height: height)
            view.layoutSubtreeIfNeeded()
            pump()
            window.orderOut(nil)
            let before = bitmap(view)?.representation(using: .png, properties: [:])
            pump(0.10)
            let after = bitmap(view)?.representation(using: .png, properties: [:])
            check(name + "/hidden-static-pixels", before != nil && before == after)
            // AppKit itself owns runloop timers. Preserve diagnostics but attribute
            // zero-FPS gates to the actual avatar clocks and the static Settings source.
            captures[captures.count-1]["frameworkTimerModes"] = activeTimerModes()
          }
          window.close()
          captures[captures.count - 1]["durationSeconds"] = Date().timeIntervalSince(started)
          try JSONSerialization.data(withJSONObject: ["checks": checks, "captures": captures], options: [.sortedKeys])
            .write(to: directory.appendingPathComponent("ui-partial.json"))
          }
        }
      }
    }
  }
  func auditWakeShortcut(_ model: CompanionSettingsModel, view: NSView, prefix: String) {
    let prefix = prefix + "/wake/"
    let wasEnabled = model.isEnabled
    let wasLatched = model.isEmergencyStopLatched
    let oldFeedback = model.feedback
    model.isEnabled = true
    model.isEmergencyStopLatched = false
    pump()
    check(prefix + "record-dispatch", press("wake.recorder", in: view)
      && model.feedback == "请求录制唤起快捷键" && !model.voiceActive)
    check(prefix + "voice-record", press("wake.voiceRecorder", in: view)
      && model.feedback == "录制语音快捷键" && !model.voiceActive)
    model.feedback = nil
    for state in ["off", "busy", "stopped", "recording", "tasks-active", "unwired"] {
      let callback = model.onRecordWakeShortcut
      let voiceCallback = model.onRecordVoiceShortcut
      model.isEnabled = state != "off"
      model.isBusy = state == "busy"
      model.isEmergencyStopLatched = state == "stopped"
      model.isRecordingShortcut = state == "recording"
      model.allTasksStopped = state != "tasks-active"
      if state == "unwired" { model.onRecordWakeShortcut = nil; model.onRecordVoiceShortcut = nil }
      pump()
      check(prefix + "disabled/" + state, find("wake.recorder", in: view)?.enabled == false)
      check(prefix + "voice-disabled/" + state, find("wake.voiceRecorder", in: view)?.enabled == false)
      model.onRecordVoiceShortcut = voiceCallback
      model.onRecordWakeShortcut = callback
    }
    model.isEnabled = wasEnabled
    model.isBusy = false
    model.isEmergencyStopLatched = wasLatched
    model.isRecordingShortcut = false
    model.allTasksStopped = true
    model.feedback = oldFeedback
    pump()
  }
  func auditActions(_ model: CompanionSettingsModel, view: NSView, initial: CompanionSettingsModel.Tab) {
    for tab in CompanionSettingsModel.Tab.allCases {
      check("actions/tab/" + tab.rawValue, press("tab." + tab.rawValue, in: view))
      let marker: String
      switch tab {
      case .avatar: marker = "avatar.importVRM"
      case .soul: marker = "persona.presetPicker"
      case .voice: marker = "voice.enabledToggle"
      case .safety: marker = "safety.killSwitchNow"
      }
      check("actions/tab-content/" + tab.rawValue, find(marker, in: view) != nil)
      let unavailable: [String]
      switch tab {
      case .avatar: unavailable = ["avatar.importVRM", "avatar.idleZeroFPS"]
      case .soul: unavailable = ["memory.reflectNow"]
      case .voice:
        check("actions/enabled/jev.budgetPicker", find("jev.budgetPicker", in: view)?.enabled == true)
        unavailable = []
        check("voice/preview", press("voice.preview", in: view) && model.voiceStatus == "已试听")
        check("voice/start", press("voice.enabledToggle", in: view) && model.voiceActive)
        check("voice/stop", press("voice.enabledToggle", in: view) && !model.voiceActive)
        for id in ["voice.asrPicker", "voice.ttsPicker"] {
          check("voice/enabled/" + id, find(id, in: view)?.enabled == true)
        }
      case .safety:
        unavailable = ["search.providerPicker", "safety.vmSandboxToggle"]
          + ["localDirectory", "obsidian", "email", "wechat", "wecom", "webSearch"].flatMap {
            ["connector.\($0).toggle", "connector.\($0).configure"]
          }
      }
      for suffix in unavailable {
        let node = find(suffix, in: view)
        check("actions/disabled/" + suffix, node != nil && node?.enabled == false)
      }
    }
    _ = press("tab.avatar", in: view)
    check("actions/select-maid", press("avatar.card.vrm3DCompanion", in: view) &&
      model.preferences.avatarForm == .nativeMaid3D && model.preferences.persona == .maidButler)
    check("actions/maid-style-picker", find("avatar.maidStyle", in: view)?.enabled == true)
    model.change(\.maidStyle, to: .cartoon)
    pump()
    check("actions/maid-style", model.preferences.maidStyle == .cartoon &&
      model.preferences.avatarForm == .nativeMaid3D)
    check("actions/select-pixel", press("avatar.card.pixelPet", in: view) && model.preferences.avatarForm == .pixelPet)
    let saved = model.preferences
    model.selectAvatar(.vrm3DCompanion)
    check("actions/reject-vrm", model.preferences == saved)
    check("actions/master-off", press("enabledToggle", in: view) && !model.isEnabled)
    let disabled = find("avatar.card.pixelPet", in: view)
    check("actions/master-disables-editing", disabled != nil && disabled?.enabled == false)
    model.change(\.avatarSize, to: 220)
    check("actions/off-model-guard", model.preferences == saved)
    check("actions/master-on", press("enabledToggle", in: view) && model.isEnabled)
    _ = press("tab.safety", in: view)
    check("actions/emergency-stop", press("safety.killSwitchNow", in: view) && model.isEmergencyStopLatched)
    check("actions/emergency-latches", !model.canEdit && !model.canResumeAfterStop)
    _ = press("tab." + initial.rawValue, in: view)
  }
  func run() throws {
    let defaults = CompanionSettingsModel()
    check("default/disabled", !defaults.isEnabled && !defaults.jevEnabled && !defaults.canEdit)
    check("default/no-storage", !defaults.storageReady && defaults.memoryItems.isEmpty && defaults.jobs.isEmpty)
    check("default/no-cloud-key", !defaults.jevKeyConfigured && defaults.jevAPIKeyDraft.isEmpty)
    check("default/wake-disabled", defaults.wakeShortcut == "⌃⌥Space" && !defaults.wakeShortcutRegistered
      && defaults.onRecordWakeShortcut == nil && !defaults.voiceActive)
    auditAvatar()
    try auditColors()
    try auditLayout()
    let failed = checks.filter { $0["passed"] as? Bool != true }
    let report: [String: Any] = ["checks": checks, "failed": failed, "captures": captures,
      "contrasts": contrasts, "accessibility": tree, "passed": failed.isEmpty,
      "boundaries": ["Physical pointer and keyboard delivery not tested",
        "Generic Settings content bounds reproduced without production SettingsWindowController",
        "Framework timers diagnostic only. Avatar counters and static preview source checked separately",
        "AX horizontal frames do not prove every glyph untruncated; screenshots require visual review",
        "Hidden avatar exercised. Visible desktop animation and installed app not exercised",
        "In-process native AX records retained separately. SwiftUI probe frames observe IDs and disabled environment",
        "Scripted local NSEvents exercise controls in an instrumented staged copy; no external AX client"]]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      .write(to: directory.appendingPathComponent("ui-result.json"))
  }
}

@main struct CompanionUIHarness {
  @MainActor static func main() {
    _ = NSApplication.shared
    guard let photo = NSImage(contentsOfFile: CommandLine.arguments[2]), photo.setName("Xingli") else {
      fatalError("Missing or unreadable Xingli photo")
    }
    NSApp.setActivationPolicy(.accessory)
    NSApp.finishLaunching()
    do { try Audit(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)).run() }
    catch { FileHandle.standardError.write(Data("Harness error: \(error)\n".utf8)); exit(2) }
  }
}
'''


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def audit_source(text):
    """Closed source audit, complementary to real hosting/AX; never a runtime claim."""
    # Preserve quoted URLs: stripping // first would corrupt subsequent literals.
    tokens = re.compile(r'("(?:[^"\\]|\\.)*")|//[^\n]*|/\*.*?\*/', re.S)
    code = tokens.sub(lambda match: match.group(1) or "", text)
    checks = []

    def gate(name, passed, detail=""):
        checks.append(dict(name=name, passed=bool(passed), detail=detail))

    gate("source/host-owns-gutters", not re.search(r"maxWidth:\s*996|\.padding\(\.horizontal,\s*(24|42)\b", code))
    gate("source/typography", not re.search(r"\.font\(\.(caption|headline)\b", code))
    gate("source/shared-cards", "DevPilotSettingsCardBox" in code and ".modifier(DevPilotSettingsCard())" not in code)
    gate("source/nonzero-horizontal-card-inset", not re.search(r"horizontalPadding:\s*0\b", code))
    gate("source/unique-header-symbol", 'symbol: "waveform.and.mic"' in code)
    gate("source/custom-four-tabs", 'case avatar, soul, voice, safety' in code and 'private var tabBar' in code)
    schedulers = re.findall(r"\b(?:Timer|TimelineView|CADisplayLink|CVDisplayLink|DispatchSource|Task)\b|asyncAfter|scheduledTimer|addTimer|\.task\s*[({]", code)
    gate("source/static-preview-no-schedulers", not schedulers, repr(schedulers))
    gate("source/no-data-or-permission-APIs", not re.search(r"\b(?:UserDefaults|FileManager|URLSession|Process|AXIsProcessTrusted|AVCaptureDevice|CGRequestScreenCaptureAccess)\b", code))
    forbidden = ["CompanionDecisionEngine", "LocalRuleAndLLMDecisionFallback", "EgressEnvelope", "EgressGate",
                 "GatewayConnectionPolicy", "LocalInferenceGuard", "ClipboardSecretScanner", "ConfirmationArbiterStore",
                 "LocalComputeArbiter", "ManagedSocketListener", "WindowLayoutAXExecutor", "CompanionSidecarSupervisor",
                 "HotKeyRecordingLeaseCoordinator", "AvatarRendererProtocol", "SettingsWindowController", "DevPilotPetKit",
                 "taintedByL0", "CompanionSettingsModel", "CompanionSettingsView"]
    literals = re.findall(r'"(?:[^"\\]|\\.)*"', code)
    leaks = [name for name in forbidden if any(name in value for value in literals)]
    gate("source/copy-hygiene", not leaks, repr(leaks))
    return checks


def main():
    repo = Path(__file__).resolve().parents[3]
    app = repo / "apps/mac-devpilot/Apps/MacDevPilot"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path,
                        help="New directory outside the repository or under apps/mac-devpilot/build/evidence; retained on failure.")
    args = parser.parse_args()
    if platform.system() != "Darwin":
        parser.error("macOS with a logged-in WindowServer is required")
    destination = args.output_dir.resolve() if args.output_dir else Path(tempfile.mkdtemp(prefix="companion-ui-"))
    evidence_root = (repo / "apps/mac-devpilot/build/evidence").resolve()
    if (destination == repo or repo in destination.parents) and evidence_root not in destination.parents:
        parser.error("Repository evidence must be under apps/mac-devpilot/build/evidence")
    if args.output_dir:
        destination.mkdir(parents=True, exist_ok=False)
    stage = destination / "stage"
    stage.mkdir()
    captures = destination / "captures"
    captures.mkdir()
    inputs = [app / "DevPilotAppearance.swift", app / "CompanionSettingsView.swift", app / "CompanionAvatar.swift", app / "CompanionMaidView.swift",
              app / "CompanionStudio.swift", app / "CompanionDuplexVoice.swift"]
    portrait = app / "Assets.xcassets/Xingli.imageset/Xingli.png"
    original_hashes = {str(p.relative_to(repo)): sha256(p) for p in inputs + [portrait]}
    staged = []
    for path in inputs:
        copy = stage / path.name
        copy.write_bytes(path.read_bytes())
        staged.append(copy)
    marker = "struct CompanionSettingsView: View"
    _, separator, body = staged[1].read_text().partition(marker)
    if not separator:
        raise RuntimeError("Cannot locate Settings view for interaction probe")
    probe = stage / "ProbedSettingsView.swift"
    probe.write_text("import AppKit\nimport SwiftUI\n@MainActor\nstruct ProbedSettingsView: View"
                     + body.replace(".disabled(", ".auditDisabled(")
                           .replace(".accessibilityIdentifier(", ".auditIdentifier("))
    staged.append(probe)
    main_swift = stage / "CompanionUIHarness.swift"
    main_swift.write_text(SWIFT)
    static = audit_source(staged[1].read_text())
    (destination / "source-audit.json").write_text(json.dumps(static, indent=2))
    command = ["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
               "-parse-as-library", "-target", platform.machine() + "-apple-macos14.0",
               "-module-cache-path", str(stage / "module-cache"), *map(str, staged), str(main_swift),
               "-o", str(stage / "CompanionUIHarness")]
    receipt = dict(startedUTC=datetime.datetime.now(datetime.timezone.utc).isoformat(), platform=platform.platform(),
                   command=command, inputSHA256=original_hashes, harnessSHA256=sha256(main_swift), probeSHA256=sha256(probe),
                   scriptSHA256=sha256(Path(__file__)),
                   sourcesUnmodified=False, status="blocked", exitCode=2,
                   scope="Fake-backed NSHostingView; no production app or Core runtime")
    result_code = 2
    try:
        version = subprocess.run(["xcrun", "swiftc", "--version"], capture_output=True, text=True, timeout=30)
        receipt["swiftVersion"] = version.stdout.strip()
        compiled = subprocess.run(command, capture_output=True, text=True, timeout=120)
        (destination / "compile.log").write_text(compiled.stdout + compiled.stderr)
        receipt["compileExitCode"] = compiled.returncode
        if compiled.returncode:
            raise RuntimeError("Strict Swift compile failed; see compile.log")
        receipt["executableSHA256"] = sha256(stage / "CompanionUIHarness")
        # A fresh process with isolated preference/home/cache domains; no inherited service config.
        home = stage / "home"
        home.mkdir()
        environment = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": str(home), "CFFIXED_USER_HOME": str(home),
                       "TMPDIR": str(stage), "LANG": "en_US.UTF-8"}
        executed = subprocess.run([str(stage / "CompanionUIHarness"), str(captures), str(portrait)], env=environment,
                                  cwd=stage, capture_output=True, text=True, timeout=600)
        (destination / "runtime.log").write_text(executed.stdout + executed.stderr)
        receipt["runtimeExitCode"] = executed.returncode
        if executed.returncode or not (captures / "ui-result.json").is_file():
            raise RuntimeError("Native harness did not complete; see runtime.log")
        report = json.loads((captures / "ui-result.json").read_text())
        failed = [check for check in static + report["checks"] if not check["passed"]]
        receipt["failedChecks"] = failed
        receipt["captureCount"] = len(report["captures"])
        result_code = 1 if failed else 0
        receipt["status"] = "failed" if failed else "passed"
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        receipt["error"] = str(error)
        print(str(error), file=sys.stderr)
    finally:
        receipt["sourcesUnmodified"] = original_hashes == {str(p.relative_to(repo)): sha256(p) for p in inputs + [portrait]}
        if not receipt["sourcesUnmodified"]:
            receipt["status"] = "input-changed"
            result_code = 2
        receipt["exitCode"] = result_code
        receipt["finishedUTC"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        receipt["artifactSHA256"] = {str(p.relative_to(destination)): sha256(p)
                                     for p in captures.rglob("*") if p.is_file()}
        (destination / "provenance.json").write_text(json.dumps(receipt, indent=2))
    print(json.dumps({"status": receipt["status"], "exitCode": result_code, "evidence": str(destination),
                      "failedChecks": len(receipt.get("failedChecks", []))}, indent=2))
    return result_code


if __name__ == "__main__":
    sys.exit(main())
