#!/usr/bin/env python3
"""Compile PetKit and CompanionAvatar directly with swiftc and exercise shared ownership.

No Xcode, app launch, real preferences, credentials, conversation, or network is used.
Only the companion's maid renderer and settings enum are lightweight harness doubles;
the production pet package and CompanionAvatar compile unchanged. All outputs live under
the required --output-dir, including the private HOME and synthetic preferences domain.
"""

import argparse
import datetime
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess


HARNESS = r'''
import AppKit
import DevPilotPetCore
import DevPilotPetUI
import Foundation

enum CompanionSettingsModel {
  enum MaidStyle {
    case studio, cartoon
    var title: String { "Synthetic renderer" }
    var still: NSImage? { nil }
  }
}
struct CompanionLipSync {
  static let neutral = Self()
}
@MainActor
final class CompanionMaidView: NSView {
  init(frame: NSRect, realistic: Bool, studio: Bool) { super.init(frame: frame) }
  required init?(coder: NSCoder) { nil }
  func pose(working: Bool, phase: Double, speaking: Bool, lips: CompanionLipSync, turn: CGFloat = 0) {}
}
@MainActor
final class Navigation: PetNavigationDelegate {
  var targets: [PetNavigationTarget] = []
  var settingsCount = 0
  func petDidRequestNavigation(to target: PetNavigationTarget, externalBundleID: String?) {
    targets.append(target)
  }
  func petDidRequestOpenSettings() { settingsCount += 1 }
}
struct Failure: Error { let message: String }
@main @MainActor
struct OneAvatarHarness {
  static var checks: [String] = []
  static var transitions: [[String: Any]] = []
  static func check(_ value: Bool, _ name: String) throws {
    guard value else { throw Failure(message: name) }
    checks.append(name)
  }
  static func perform(_ menu: NSMenu, _ title: String) throws {
    guard let item = menu.items.first(where: { $0.title == title }), let action = item.action else {
      throw Failure(message: "Missing menu item: " + title)
    }
    try check(NSApp.sendAction(action, to: item.target, from: item), "Menu action: " + title)
  }
  static func record(_ name: String, _ stage: PetStageCoordinator, _ avatar: CompanionAvatarController,
    desktopCount: Int) throws {
    // Subtitles are opt-in speech overlays; these cases keep them disabled and count avatar windows.
    let pet = stage.panelController?.isVisible == true ? 1 : 0
    let companion = avatar.state.form != "minimalMenuBar" && avatar.state.isVisible ? 1 : 0
    let total = pet + companion
    try check(total == desktopCount, name + ": expected desktop window count")
    transitions.append([
      "name": name, "petPreferenceEnabled": stage.preferences.enabled,
      "petVisible": pet == 1, "companionForm": avatar.state.form,
      "companionEnabled": avatar.state.isEnabled, "avatarWindowCount": total,
      "petPhase": stage.state.phase.rawValue, "petRadarRunning": stage.isRadarWatcherRunning,
      "petAnimationRunning": stage.isAnimationTaskRunning,
    ])
  }
  static func configure(_ avatar: CompanionAvatarController, _ form: String) {
    avatar.configure(form: form, size: 136, alwaysOnTop: true, clickThrough: false,
      autoHideAtEdge: true, subtitles: false)
  }
  static func main() async {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    do {
      try await run()
      let report: [String: Any] = ["result": "PASS", "assertionCount": checks.count,
        "assertions": checks, "transitions": transitions,
        "limitations": ["Maid renderer and settings enum are synthetic doubles",
          "No installed app, physical pointer, final composition root, audio or conversation exercised"]]
      let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
      try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("transitions.json"))
      print(String(decoding: data, as: UTF8.self))
    } catch {
      FileHandle.standardError.write(Data("FAIL: \(error)\n".utf8))
      exit(1)
    }
  }
  static func run() async throws {
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let suite = "oneavatar.synthetic." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("dark", forKey: "devpilot.appearance.v1.mode")
    let store = PetPreferencesStore(defaults: defaults)
    let stage = PetStageCoordinator(store: store,
      repository: PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: []),
      importer: PetPackImporter(petsDirectory: output.appendingPathComponent("Pets")),
      radarDirectory: output.appendingPathComponent("AgentStatus"))
    defer { stage.shutdown() }
    let avatar = CompanionAvatarController(defaults: defaults)
    defer { avatar.shutdown() }
    let navigation = Navigation()
    stage.navigationDelegate = navigation
    var companionOpens = 0
    stage.onOpenCompanion = { companionOpens += 1 }
    var conversationOpens = 0
    avatar.onActivate = { conversationOpens += 1 }
    avatar.petMenuProvider = { stage.makeContextMenu() }
    avatar.onPresentationOwnershipChanged = { [weak avatar] enabled, form in
      stage.setCompanionPresentation(enabled: enabled, form: form,
        suppressed: avatar?.isPresentationSuppressed ?? false)
    }
    try check(stage.availablePacks.count == 4, "Loads original built-in pet packs")
    try record("both off", stage, avatar, desktopCount: 0)
    let pristine = defaults.data(forKey: PetPreferencesStore.defaultKey)
    configure(avatar, "pixelPet")
    try record("companion borrows disabled pet", stage, avatar, desktopCount: 1)
    try check(!stage.preferences.enabled && defaults.data(forKey: PetPreferencesStore.defaultKey) == pristine,
      "Borrowing disabled pet does not persist the switch or any pet preferences")
    let borrowed = stage.panelController
    configure(avatar, "pixelPet")
    try check(stage.panelController === borrowed, "Repeated configuration reuses original pet window")
    avatar.setSuppressed(true)
    try record("borrowed pet suppressed", stage, avatar, desktopCount: 0)
    try check(!stage.isAnimationTaskRunning, "Suppressed shared pet stops animation")
    avatar.setSuppressed(false)
    try record("borrowed pet unsuppressed", stage, avatar, desktopCount: 1)
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    try record("borrowed pet sleeps", stage, avatar, desktopCount: 0)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    try record("system wake waits for screen wake", stage, avatar, desktopCount: 0)
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    try record("borrowed pet wakes", stage, avatar, desktopCount: 1)
    avatar.shutdown()
    try record("borrow release restores independent off", stage, avatar, desktopCount: 0)
    try check(!stage.isRadarWatcherRunning && !stage.isAnimationTaskRunning && !stage.isPanelCreated,
      "Borrow release tears down disabled independent pet")
    try check(defaults.data(forKey: PetPreferencesStore.defaultKey) == pristine,
      "Borrow and shutdown preserve original absent preference bytes")

    var p = stage.preferences
    p.enabled = true
    p.clickThroughWhenIdle = false
    stage.setPreferences(p)
    var saved = defaults.data(forKey: PetPreferencesStore.defaultKey)
    let originalPreferences = stage.preferences
    let independent = stage.panelController
    try record("independent pet only", stage, avatar, desktopCount: 1)
    configure(avatar, "sciFiBreathingOrb")
    try record("orb takes priority", stage, avatar, desktopCount: 1)
    try check(stage.panelController === independent && stage.isRadarWatcherRunning,
      "Orb priority keeps original pet stage and radar alive")
    try check(!stage.isAnimationTaskRunning && stage.panelController?.isBubbleVisible == false,
      "Hidden independent pet has no animation or bubble")
    stage.send(.serviceHealth(unhealthyCount: 0, startingCount: 0, pendingConfirmationCount: 2))
    try check(stage.state.phase == .needsApproval && stage.state.badgeCount == 2,
      "Hidden pet retains service state and confirmation badge")
    try record("hidden pet signal cannot open a second avatar", stage, avatar, desktopCount: 1)
    let menu = avatar.makeContextMenu()
    try perform(menu, "打开伴侣对话…")
    try check(conversationOpens == 1, "Shared avatar opens companion")
    guard let petMenu = menu.items.first(where: { $0.title == "桌宠" })?.submenu else {
      throw Failure(message: "Shared avatar lost pet submenu")
    }
    try perform(petMenu, "查看桌宠状态…")
    try check(navigation.targets.last == .services, "Shared avatar preserves pet status navigation")
    try perform(petMenu, "打开桌宠设置…")
    try check(navigation.settingsCount == 1, "Shared avatar opens pet settings")
    configure(avatar, "nativeMaid3D")
    try record("maid takes priority", stage, avatar, desktopCount: 1)
    configure(avatar, "pixelPet")
    try record("switch to existing pet", stage, avatar, desktopCount: 1)
    try check(stage.panelController === independent && stage.state.badgeCount == 2,
      "Pixel form reuses independent pet without losing state")
    try check(defaults.data(forKey: PetPreferencesStore.defaultKey) == saved,
      "Orb, maid and pixel ownership transitions preserve exact preference bytes")
    try perform(stage.makeContextMenu(), "静音（仅保留角标）")
    try check(stage.preferences.muted && stage.state.isMuted,
      "Shared pet retains mute function")
    p = stage.preferences
    p.muted = false
    stage.setPreferences(p)
    try check(stage.preferences == originalPreferences, "Explicit mute round trip restores original preferences")
    saved = defaults.data(forKey: PetPreferencesStore.defaultKey)
    try perform(stage.panelController!.stageView.makeContextMenu(), "打开伴侣…")
    try check(companionOpens == 1, "Existing pet menu exposes companion entry")
    configure(avatar, "minimalMenuBar")
    try record("menu bar form owns desktop", stage, avatar, desktopCount: 0)
    try check(avatar.state.hasStatusItem, "Menu bar form retains status item")
    avatar.shutdown()
    try record("companion off restores independent pet", stage, avatar, desktopCount: 1)
    try check(stage.panelController === independent && stage.state.badgeCount == 2,
      "Restored independent pet keeps original window and live state")
    try check(defaults.data(forKey: PetPreferencesStore.defaultKey) == saved,
      "All host form and shutdown transitions preserve enabled preference bytes")

    configure(avatar, "pixelPet")
    p = stage.preferences
    p.enabled = false
    stage.setPreferences(p)
    try record("independent switched off while borrowed", stage, avatar, desktopCount: 1)
    avatar.shutdown()
    try record("borrowed off releases to independent off", stage, avatar, desktopCount: 0)
    configure(avatar, "sciFiBreathingOrb")
    p = stage.preferences
    p.enabled = true
    stage.setPreferences(p)
    try record("independent enabled under orb stays hidden", stage, avatar, desktopCount: 1)
    avatar.setSuppressed(true)
    try record("suppressed orb cannot reveal independent pet", stage, avatar, desktopCount: 0)
    try check(!avatar.state.isVisible && stage.panelController?.isVisible == false,
      "Suppression hides both avatar owners")
    avatar.shutdown()
    try record("shutdown of suppressed companion restores pet", stage, avatar, desktopCount: 1)
    for theme in ["midnight", "daylight", "pine", "dusk"] {
      defaults.set(theme, forKey: "devpilot.appearance.v1.theme")
      defaults.set(theme == "daylight" ? "light" : "dark", forKey: "devpilot.appearance.v1.mode")
      configure(avatar, "sciFiBreathingOrb")
      try check(avatar.state.theme == theme && avatar.makeContextMenu().numberOfItems == 2,
        "Native shared menu available in " + theme)
      guard let view = NSApp.windows.compactMap(\.contentView).first(where: {
        $0.accessibilityIdentifier() == "companion.avatar.orb" && $0.window?.isVisible == true
      }), let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw Failure(message: "Missing synthetic avatar capture: " + theme)
      }
      view.cacheDisplay(in: view.bounds, to: bitmap)
      guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw Failure(message: "PNG capture failed: " + theme)
      }
      try png.write(to: output.appendingPathComponent("avatar-" + theme + ".png"))
      try check(view.bounds.size == NSSize(width: 136, height: 136),
        "Original avatar size and accessibility identifier preserved in " + theme)
    }
    avatar.shutdown()
    stage.shutdown()
    try check(!stage.isPanelCreated && !stage.isRadarWatcherRunning && !stage.isAnimationTaskRunning,
      "Final shutdown synchronously releases pet resources")
    stage.setCompanionPresentation(enabled: true, form: "pixelPet")
    try check(!stage.isPanelCreated, "Late host callback cannot restart a terminated stage")

    let corrupt = Data("synthetic-corrupt-pet-preferences".utf8)
    defaults.set(corrupt, forKey: PetPreferencesStore.defaultKey)
    let corruptStage = PetStageCoordinator(store: PetPreferencesStore(defaults: defaults),
      repository: PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: []),
      importer: PetPackImporter(petsDirectory: output.appendingPathComponent("CorruptPets")),
      radarDirectory: output.appendingPathComponent("CorruptRadar"))
    defer { corruptStage.shutdown() }
    corruptStage.setCompanionPresentation(enabled: true, form: "pixelPet")
    corruptStage.setCompanionPresentation(enabled: false, form: "pixelPet")
    try check(defaults.data(forKey: PetPreferencesStore.defaultKey) == corrupt
      && corruptStage.preferencesStorageStatus == .corrupt && !corruptStage.preferences.enabled,
      "Transient host presentation preserves corrupt preference bytes and recovery status")
  }
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    source = root / "Packages/DevPilotPetKit/Sources"
    commands = []

    def run(command, **kwargs):
        result = subprocess.run(command, capture_output=True, text=True, **kwargs)
        commands.append({"argv": command, "exitCode": result.returncode})
        (output / "commands.json").write_text(json.dumps(commands, indent=2))
        with (output / "compile-and-run.log").open("a") as log:
            log.write(result.stdout + result.stderr)
        result.check_returncode()
        return result.stdout

    common = ["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
              "-warnings-as-errors", "-parse-as-library", "-target",
              platform.machine() + "-apple-macos14.0", "-module-cache-path", str(output / "ModuleCache")]
    bundle = output / "DevPilotPetCore.bundle"
    shutil.copytree(source / "DevPilotPetCore/Resources", bundle / "Contents/Resources")
    accessor = output / "resource_bundle_accessor.swift"
    accessor.write_text("import Foundation\nextension Bundle { static let module = Bundle(path: "
                        + json.dumps(str(bundle)) + ")! }\n")
    inputs = []
    input_hashes = {}
    for name in ["DevPilotPetCore", "DevPilotPetUI"]:
        files = sorted((source / name).glob("*.swift"))
        inputs += files
        input_hashes.update({str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
                             for path in files})
        if name == "DevPilotPetCore":
            files.append(accessor)
        links = [] if name == "DevPilotPetCore" else ["-I", str(output), "-L", str(output), "-lDevPilotPetCore"]
        run(common + ["-emit-library", "-emit-module", "-module-name", name,
            "-emit-module-path", str(output / (name + ".swiftmodule")), *links,
            *map(str, files), "-o", str(output / ("lib" + name + ".dylib"))])
    harness = output / "OneAvatarHarness.swift"
    harness.write_text(HARNESS)
    avatar = root / "Apps/MacDevPilot/CompanionAvatar.swift"
    input_hashes[str(avatar.relative_to(root))] = hashlib.sha256(avatar.read_bytes()).hexdigest()
    executable = output / "OneAvatarHarness"
    run(common + ["-I", str(output), "-L", str(output), "-lDevPilotPetCore", "-lDevPilotPetUI",
        "-Xlinker", "-rpath", "-Xlinker", str(output), str(avatar), str(harness), "-o", str(executable)])
    isolated_home = output / "home"
    isolated_home.mkdir()
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": str(isolated_home),
           "CFFIXED_USER_HOME": str(isolated_home), "DYLD_LIBRARY_PATH": str(output)}
    run([str(executable), str(output)], env=env, timeout=60)
    baseline = output / "BaselinePetHarness"
    baseline_source = root / "Tests/NativePetHarness/NativePetHarness.swift"
    input_hashes[str(baseline_source.relative_to(root))] = hashlib.sha256(baseline_source.read_bytes()).hexdigest()
    run(common + ["-I", str(output), "-L", str(output), "-lDevPilotPetCore", "-lDevPilotPetUI",
        "-Xlinker", "-rpath", "-Xlinker", str(output), str(baseline_source), "-o", str(baseline)])
    run([str(baseline), str(output), str(root)], env=env, timeout=60)
    manifest = {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
                for path in [*inputs, avatar, baseline_source]}
    if input_hashes != manifest:
        raise RuntimeError("Production or baseline harness sources changed during verification")
    (output / "provenance.json").write_text(json.dumps({
        "utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "platform": platform.platform(), "swift": run(["xcrun", "swiftc", "--version"]),
        "inputs": manifest, "method": "Direct swiftc; no Xcode or SwiftPM build",
    }, indent=2))
    report = json.loads((output / "transitions.json").read_text())
    baseline_report = json.loads((output / "pet-companion-result.json").read_text())
    print(json.dumps({"result": report["result"], "assertionCount": report["assertionCount"],
        "baselineAssertionCount": baseline_report["assertionCount"],
        "transitions": len(report["transitions"]), "evidence": str(output)}, indent=2))


if __name__ == "__main__":
    main()
