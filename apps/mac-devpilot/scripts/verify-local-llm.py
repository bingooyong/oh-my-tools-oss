#!/usr/bin/env python3
"""Verify LocalLLMPreferencesStore and LocalLLMSettingsView in an isolated harness.

Zero outbound network requests, throw-away UserDefaults suite, isolated temp
HOME/CFFIXED_USER_HOME/TMPDIR. Never touches /Applications/MacDevPilot.app,
~/.config, ~/Library, or live llama-server/Ollama/Homebrew processes.
"""

import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import stat
import subprocess
import sys
import tempfile
import time

HARNESS_SWIFT = r"""
import AppKit
import DevPilotCore
import Foundation
import SwiftUI

private struct ThemeRenderMetrics: Codable {
  let theme: String
  let isLight: Bool
  let fileName: String
  let byteCount: Int
  let pixelWidth: Int
  let pixelHeight: Int
  let meanLuminance: Double
}

private struct HarnessReport: Codable {
  let result: String
  let assertionCount: Int
  let assertions: [String]
  let themes: [ThemeRenderMetrics]
  let lightDarkLuminanceDelta: Double
  let isolatedHome: String
  let networkProbesInvoked: Bool
  let runtimeState: String
}

private enum HarnessError: LocalizedError {
  case assertionFailed(String)
  case renderFailed(String)

  var errorDescription: String? {
    switch self {
    case .assertionFailed(let message), .renderFailed(let message):
      return message
    }
  }
}

private func linearize(_ channel: CGFloat) -> Double {
  let c = max(0.0, min(1.0, Double(channel)))
  return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

private func meanLuminance(of bitmap: NSBitmapImageRep) -> Double {
  let width = bitmap.pixelsWide
  let height = bitmap.pixelsHigh
  guard width > 0, height > 0 else { return 0 }
  let stepX = max(1, width / 64)
  let stepY = max(1, height / 64)
  var total = 0.0
  var count = 0
  var y = 0
  while y < height {
    var x = 0
    while x < width {
      if let rawColor = bitmap.colorAt(x: x, y: y),
        let srgb = rawColor.usingColorSpace(.sRGB)
      {
        let r = linearize(srgb.redComponent)
        let g = linearize(srgb.greenComponent)
        let b = linearize(srgb.blueComponent)
        total += 0.2126 * r + 0.7152 * g + 0.0722 * b
        count += 1
      }
      x += stepX
    }
    y += stepY
  }
  return count > 0 ? total / Double(count) : 0
}

private func require(_ condition: Bool, _ message: String, into assertions: inout [String]) throws {
  guard condition else {
    throw HarnessError.assertionFailed(message)
  }
  assertions.append(message)
}

@main
@MainActor
struct NativeLocalLLMHarness {
  static func main() {
    do {
      try run()
    } catch {
      fputs("FAIL: \(error.localizedDescription)\n", stderr)
      exit(1)
    }
  }

  private static func run() throws {
    let args = CommandLine.arguments
    guard args.count >= 2 else {
      throw HarnessError.assertionFailed("Missing output directory argument.")
    }
    let outputDir = URL(fileURLWithPath: args[1], isDirectory: true)
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    var assertions: [String] = []
    let storageKey = "MacDevPilot.localLLM.preferences.v1"

    // 1. LocalLLMPreferencesStore defaults, JSON round-trip, partial decode, corrupt fallback.
    let suiteName = "com.bingooyong.devpilot.local-llm-verify.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
      throw HarnessError.assertionFailed("Unable to create isolated UserDefaults suite.")
    }
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let defaultStore = LocalLLMPreferencesStore(userDefaults: defaults)
    try require(
      defaultStore.values == LocalLLMPreferences(),
      "preferences.defaultValues",
      into: &assertions
    )
    try require(
      defaultStore.values.backendMode == .managedLlamaServer
        && defaultStore.values.enableOllamaFallback
        && defaultStore.values.activeModelID == nil
        && defaultStore.values.ollamaModelName == "qwen2.5:3b"
        && defaultStore.values.idleTimeoutSeconds == 300
        && !defaultStore.values.preferLocalBot
        && !defaultStore.values.useChinaMirror,
      "preferences.expectedDefaultFields",
      into: &assertions
    )

    defaultStore.values.backendMode = .externalOllama
    defaultStore.values.enableOllamaFallback = false
    defaultStore.values.activeModelID = "synthetic-qwen-3b"
    defaultStore.values.ollamaModelName = "llama3.2:3b"
    defaultStore.values.idleTimeoutSeconds = 600
    defaultStore.values.preferLocalBot = true
    defaultStore.values.useChinaMirror = true

    guard let rawJSON = defaults.data(forKey: storageKey) else {
      throw HarnessError.assertionFailed("Preferences did not persist JSON data.")
    }
    let roundTripped = LocalLLMPreferencesStore(userDefaults: defaults)
    try require(
      roundTripped.values == defaultStore.values,
      "preferences.jsonRoundTrip",
      into: &assertions
    )
    let decodedDirectly = try JSONDecoder().decode(LocalLLMPreferences.self, from: rawJSON)
    try require(
      decodedDirectly == defaultStore.values,
      "preferences.jsonSchemaDecode",
      into: &assertions
    )

    // Partial JSON decode fills defaults for missing keys.
    let partialJSON = Data(#"{"backendMode":"externalOllama","idleTimeoutSeconds":180}"#.utf8)
    defaults.set(partialJSON, forKey: storageKey)
    let partialStore = LocalLLMPreferencesStore(userDefaults: defaults)
    try require(
      partialStore.values.backendMode == .externalOllama
        && partialStore.values.idleTimeoutSeconds == 180
        && partialStore.values.enableOllamaFallback
        && partialStore.values.ollamaModelName == "qwen2.5:3b"
        && !partialStore.values.preferLocalBot
        && !partialStore.values.useChinaMirror,
      "preferences.partialJSONFallbackDefaults",
      into: &assertions
    )

    // Corrupt data falls back cleanly to defaults without throwing.
    defaults.set(Data("{corrupt-json!!!".utf8), forKey: storageKey)
    let corruptStore = LocalLLMPreferencesStore(userDefaults: defaults)
    try require(
      corruptStore.values == LocalLLMPreferences(),
      "preferences.corruptDataFallback",
      into: &assertions
    )

    // Pure in-memory controller bound to isolated defaults (main() stays synchronous, so the
    // queued async refreshAll Task never runs and zero network/brew/ollama probes execute).
    defaults.removeObject(forKey: storageKey)
    let uiStore = LocalLLMPreferencesStore(userDefaults: defaults)
    let controller = LocalLLMController(preferencesStore: uiStore)
    defer { controller.shutdown() }

    try require(
      controller.runtimeState == .unloaded
        && !controller.isInstallingRuntime
        && controller.downloadingModelID == nil
        && !controller.ollamaHealthy
        && controller.installedModels.isEmpty,
      "controller.isolatedInitialStateNoLiveProbes",
      into: &assertions
    )

    let notFoundCopy = LocalLLMController.runtimeErrorMessage(
      GatewayChatError.unsupportedStatus(404)
    )
    try require(
      notFoundCopy.contains("ollama pull"),
      "controller.gateway404ErrorMapping",
      into: &assertions
    )

    // 1b. Zero-network LocalLLMDownloadPolicy assertions.
    let validHTTPS = URL(string: "https://huggingface.co/model/test.gguf")!
    let validMirrorHTTPS = URL(string: "https://hf-mirror.com/model/test.gguf")!
    let insecureHTTP = URL(string: "http://huggingface.co/model/test.gguf")!
    let insecureFile = URL(string: "file:///tmp/model.gguf")!
    let emptyHostHTTPS = URL(string: "https:///model.gguf")!

    try LocalLLMDownloadPolicy.validateDownloadURL(validHTTPS)
    assertions.append("downloadPolicy.acceptsHTTPS")

    var rejectedHTTP = false
    do {
      try LocalLLMDownloadPolicy.validateDownloadURL(insecureHTTP)
    } catch let error as LocalLLMDownloadError {
      if case .insecureURL = error { rejectedHTTP = true }
    }
    try require(rejectedHTTP, "downloadPolicy.rejectsInitialHTTP", into: &assertions)

    var rejectedFile = false
    do {
      try LocalLLMDownloadPolicy.validateDownloadURL(insecureFile)
    } catch let error as LocalLLMDownloadError {
      if case .insecureURL = error { rejectedFile = true }
    }
    try require(rejectedFile, "downloadPolicy.rejectsFileScheme", into: &assertions)

    var rejectedEmptyHost = false
    do {
      try LocalLLMDownloadPolicy.validateDownloadURL(emptyHostHTTPS)
    } catch let error as LocalLLMDownloadError {
      if case .insecureURL = error { rejectedEmptyHost = true }
    }
    try require(rejectedEmptyHost, "downloadPolicy.rejectsEmptyHost", into: &assertions)

    try LocalLLMDownloadPolicy.validateRedirect(
      from: validHTTPS,
      to: validMirrorHTTPS,
      hopCount: LocalLLMDownloadPolicy.maxRedirectHops
    )
    assertions.append("downloadPolicy.allowsRedirectUpToMaxHops")

    var rejectedDowngrade = false
    do {
      try LocalLLMDownloadPolicy.validateRedirect(from: validHTTPS, to: insecureHTTP, hopCount: 1)
    } catch let error as LocalLLMDownloadError {
      if case .insecureURL = error { rejectedDowngrade = true }
    }
    try require(rejectedDowngrade, "downloadPolicy.rejectsHTTPRedirectDowngrade", into: &assertions)

    var rejectedTooManyHops = false
    do {
      try LocalLLMDownloadPolicy.validateRedirect(
        from: validHTTPS,
        to: validMirrorHTTPS,
        hopCount: LocalLLMDownloadPolicy.maxRedirectHops + 1
      )
    } catch let error as LocalLLMDownloadError {
      if case .tooManyRedirects(let maxHops) = error, maxHops == 5 {
        rejectedTooManyHops = true
      }
    }
    try require(rejectedTooManyHops, "downloadPolicy.rejectsRedirectOverHopCap", into: &assertions)

    let smallExpected: Int64 = 100 * 1024 * 1024
    let smallCap = LocalLLMDownloadPolicy.maxAllowedBytes(expectedSizeBytes: smallExpected)
    try require(
      smallCap == smallExpected + 64 * 1024 * 1024,
      "downloadPolicy.smallFileMinHeadroomCap",
      into: &assertions
    )
    let largeExpected: Int64 = 2_000_000_000
    let largeCap = LocalLLMDownloadPolicy.maxAllowedBytes(expectedSizeBytes: largeExpected)
    try require(
      largeCap == largeExpected + largeExpected / 10,
      "downloadPolicy.largeFilePercentHeadroomCap",
      into: &assertions
    )
    let unknownCap = LocalLLMDownloadPolicy.maxAllowedBytes(expectedSizeBytes: 0)
    try require(
      unknownCap == 16 * 1024 * 1024 * 1024,
      "downloadPolicy.unknownSizeFallbackCap",
      into: &assertions
    )

    try LocalLLMDownloadPolicy.validateByteCount(writtenBytes: smallCap, expectedSizeBytes: smallExpected)
    assertions.append("downloadPolicy.allowsExactByteCap")

    var rejectedOverCap = false
    do {
      try LocalLLMDownloadPolicy.validateByteCount(
        writtenBytes: smallCap + 1,
        expectedSizeBytes: smallExpected
      )
    } catch let error as LocalLLMDownloadError {
      if case .sizeLimitExceeded = error { rejectedOverCap = true }
    }
    try require(rejectedOverCap, "downloadPolicy.rejectsOverByteCap", into: &assertions)

    try require(
      LocalLLMDownloadError.insecureURL("http://x").invalidatesResumeData
        && LocalLLMDownloadError.tooManyRedirects(maxHops: 5).invalidatesResumeData
        && LocalLLMDownloadError.sizeLimitExceeded(writtenBytes: 2, maxBytes: 1).invalidatesResumeData
        && LocalLLMDownloadError.invalidHTTPStatus(403).invalidatesResumeData,
      "downloadPolicy.securityErrorsInvalidateResumeData",
      into: &assertions
    )

    // 1c. RuntimeLogCollector bounded multi-line retention & truncation cap assertions.
    let lineCollector = RuntimeLogCollector()
    for i in 1...250 {
      lineCollector.append(Data("brew-line-\(i)\n".utf8))
    }
    lineCollector.finalize()
    let lineLog = lineCollector.fullLog
    let retainedLines = lineLog.split(separator: "\n")
    try require(
      retainedLines.count == RuntimeLogCollector.maxLines
        && lineCollector.isTruncated
        && lineCollector.latestLine == "brew-line-250"
        && lineLog.hasPrefix("brew-line-51\n")
        && lineLog.hasSuffix("brew-line-250"),
      "logCollector.boundedLineCapAndLatestLine",
      into: &assertions
    )

    let byteCollector = RuntimeLogCollector()
    let chunk = String(repeating: "x", count: 1_000)
    for i in 1...60 {
      byteCollector.append(Data("L\(i):\(chunk)\n".utf8))
    }
    byteCollector.finalize()
    let byteLog = byteCollector.fullLog
    try require(
      byteLog.utf8.count <= RuntimeLogCollector.maxBytes
        && byteCollector.isTruncated
        && (byteCollector.latestLine?.hasPrefix("L60:") ?? false)
        && byteLog.contains("L60:")
        && !byteLog.contains("L1:"),
      "logCollector.boundedByteCapDropsOldest",
      into: &assertions
    )

    let partialCollector = RuntimeLogCollector()
    partialCollector.append(Data("partial-start-".utf8))
    partialCollector.append(Data("end".utf8))
    try require(
      partialCollector.latestLine == "partial-start-end"
        && partialCollector.fullLog == "partial-start-end",
      "logCollector.flushesTrailingPartialLine",
      into: &assertions
    )

    // 2. Render LocalLLMSettingsView across all 4 themes at 760x640 without stealing focus.
    let size = NSSize(width: 760, height: 640)
    var renderedThemes: [ThemeRenderMetrics] = []

    for theme in DevPilotTheme.allCases {
      let palette = DevPilotPalette(theme)
      let wrapped = LocalLLMSettingsView(controller: controller)
        .padding(24)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(palette.window)
        .environment(\.devPilotPalette, palette)
        .environment(\.colorScheme, palette.isLight ? .light : .dark)
        .tint(palette.primary)
        .foregroundStyle(palette.text)

      let host = NSHostingView(rootView: wrapped)
      host.frame = NSRect(origin: .zero, size: size)
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
      )
      window.appearance = NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
      window.backgroundColor = NSColor(palette.window)
      window.contentView = host
      host.layoutSubtreeIfNeeded()

      guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        throw HarnessError.renderFailed("Failed to allocate bitmap for theme \(theme.rawValue).")
      }
      host.cacheDisplay(in: host.bounds, to: bitmap)
      window.orderOut(nil)

      guard let png = bitmap.representation(using: .png, properties: [:]), !png.isEmpty else {
        throw HarnessError.renderFailed("Empty PNG output for theme \(theme.rawValue).")
      }

      let fileName = "local-llm-\(theme.rawValue).png"
      try png.write(to: outputDir.appendingPathComponent(fileName))
      let luminance = meanLuminance(of: bitmap)

      renderedThemes.append(
        ThemeRenderMetrics(
          theme: theme.rawValue,
          isLight: palette.isLight,
          fileName: fileName,
          byteCount: png.count,
          pixelWidth: bitmap.pixelsWide,
          pixelHeight: bitmap.pixelsHigh,
          meanLuminance: luminance
        )
      )
      try require(
        bitmap.pixelsWide >= Int(size.width) && bitmap.pixelsHigh >= Int(size.height),
        "render.\(theme.rawValue).dimensions",
        into: &assertions
      )
    }

    // Check light vs dark luminance separation.
    guard let light = renderedThemes.first(where: { $0.isLight }) else {
      throw HarnessError.assertionFailed("Missing daylight render metrics.")
    }
    let darkThemes = renderedThemes.filter { !$0.isLight }
    try require(darkThemes.count == 3, "render.allDarkThemesPresent", into: &assertions)

    let maxDarkLuminance = darkThemes.map(\.meanLuminance).max() ?? 1.0
    let delta = light.meanLuminance - maxDarkLuminance
    try require(light.meanLuminance > 0.55, "render.daylightIsLight", into: &assertions)
    try require(maxDarkLuminance < 0.30, "render.darkThemesAreDark", into: &assertions)
    try require(delta > 0.35, "render.lightDarkLuminanceSeparation", into: &assertions)

    // Ensure controller remained untouched (no network probe ran during render).
    try require(
      !controller.ollamaHealthy && controller.runtimeState == .unloaded,
      "controller.noNetworkActivityDuringRender",
      into: &assertions
    )

    let report = HarnessReport(
      result: "PASS",
      assertionCount: assertions.count,
      assertions: assertions,
      themes: renderedThemes,
      lightDarkLuminanceDelta: delta,
      isolatedHome: ProcessInfo.processInfo.environment["HOME"] ?? "",
      networkProbesInvoked: false,
      runtimeState: "unloaded"
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let reportData = try encoder.encode(report)
    try reportData.write(to: outputDir.appendingPathComponent("local-llm-result.json"))
    if let jsonText = String(data: reportData, encoding: .utf8) {
      print(jsonText)
    }
  }
}
"""


def build_core_if_needed(root: Path) -> Path:
    package = root / "Packages/DevPilotCore"
    products = package / ".build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        subprocess.run(
            [
                "swift",
                "build",
                "--build-system",
                "swiftbuild",
                "--package-path",
                str(package),
            ],
            check=True,
        )
    if not (products / "libDevPilotCore.a").is_file():
        raise SystemExit("DevPilotCore did not produce libDevPilotCore.a.")
    return products


def verify_png_header(path: Path) -> None:
    data = path.read_bytes()
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError(f"Invalid PNG artifact: {path} ({len(data)} bytes)")


def main() -> None:
    started = time.monotonic()
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=root / "build/evidence/local-llm-verify",
    )
    args = parser.parse_args()

    products = build_core_if_needed(root)
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    if not (headers / "module.modulemap").is_file():
        raise SystemExit(f"Missing CYaml modulemap at {headers}")

    with tempfile.TemporaryDirectory(prefix="devpilot-local-llm-verify-") as raw:
        stage = Path(raw)
        harness_src = stage / "NativeLocalLLMHarness.swift"
        harness_src.write_text(HARNESS_SWIFT, encoding="utf-8")
        executable = stage / "LocalLLMHarness"

        sources = [
            root / "Apps/MacDevPilot/DevPilotAppearance.swift",
            root / "Apps/MacDevPilot/LocalLLMPreferences.swift",
            root / "Apps/MacDevPilot/LocalLLMDownloadService.swift",
            root / "Apps/MacDevPilot/LocalLLMController.swift",
            root / "Apps/MacDevPilot/LocalLLMSettingsView.swift",
            harness_src,
        ]

        subprocess.run(
            [
                "xcrun",
                "swiftc",
                "-swift-version",
                "6",
                "-strict-concurrency=complete",
                "-warnings-as-errors",
                "-parse-as-library",
                "-target",
                f"{platform.machine()}-apple-macos14.0",
                "-I",
                str(products),
                "-L",
                str(products),
                "-lDevPilotCore",
                "-I",
                str(headers),
                "-Xcc",
                f"-fmodule-map-file={headers / 'module.modulemap'}",
                *map(str, sources),
                "-o",
                str(executable),
            ],
            check=True,
        )

        # Confirm compiled artifact is executable even under strict umask.
        executable.chmod(executable.stat().st_mode | stat.S_IXUSR)

        report_dir = stage / "evidence"
        report_dir.mkdir()
        isolated_home = stage / "home"
        isolated_tmp = stage / "tmp"
        isolated_home.mkdir()
        isolated_tmp.mkdir()

        env = {
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": str(isolated_home),
            "CFFIXED_USER_HOME": str(isolated_home),
            "TMPDIR": str(isolated_tmp),
        }
        if "DEVELOPER_DIR" in os.environ:
            env["DEVELOPER_DIR"] = os.environ["DEVELOPER_DIR"]

        result = subprocess.run(
            [str(executable), str(report_dir)],
            capture_output=True,
            text=True,
            timeout=30,
            env=env,
        )
        if result.stderr.strip():
            print(result.stderr.strip(), file=sys.stderr)
        if result.returncode != 0:
            raise SystemExit(result.returncode)

        report_file = report_dir / "local-llm-result.json"
        if not report_file.is_file():
            raise RuntimeError("LocalLLM harness did not emit local-llm-result.json")
        report = json.loads(report_file.read_text(encoding="utf-8"))
        if report.get("result") != "PASS":
            raise RuntimeError(f"LocalLLM harness reported failure: {report}")

        expected_pngs = [
            f"local-llm-{name}.png"
            for name in ("midnight", "daylight", "pine", "dusk")
        ]
        destination = args.output_dir.resolve()
        destination.mkdir(parents=True, exist_ok=True)
        for name in expected_pngs:
            src = report_dir / name
            verify_png_header(src)
            shutil.copy2(src, destination / name)
        shutil.copy2(report_file, destination / "local-llm-result.json")

        elapsed = round(time.monotonic() - started, 2)
        summary = {
            "result": report["result"],
            "assertionCount": report["assertionCount"],
            "lightDarkLuminanceDelta": round(report["lightDarkLuminanceDelta"], 4),
            "themes": [
                {
                    "theme": t["theme"],
                    "bytes": t["byteCount"],
                    "size": f"{t['pixelWidth']}x{t['pixelHeight']}",
                    "meanLuminance": round(t["meanLuminance"], 4),
                }
                for t in report["themes"]
            ],
            "elapsedSeconds": elapsed,
            "outputDir": str(destination),
        }
        print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
