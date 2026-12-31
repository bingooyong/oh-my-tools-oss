#!/usr/bin/env python3
"""Build a separate fake-backed menu App; never launch the production bundle.

The report keeps real menu, keyboard and VoiceOver checks distinct from native
button/model assertions. --interactive leaves the bounded fixture open for CUA.
"""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import uuid


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--interactive", action="store_true")
    parser.add_argument("--enable-synthetic-termination", action="store_true")
    parser.add_argument(
        "--output-dir", type=Path, default=root / "docs/evidence/Ports/native"
    )
    args = parser.parse_args()
    if args.enable_synthetic_termination and not args.interactive:
        parser.error("Synthetic termination is only an interactive fixture option.")
    products = root / "Packages/DevPilotCore/.build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        parser.error("Run the Core Debug build first.")
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    run_id = uuid.uuid4().hex
    stage = root / "build" / ("PortsHarness-" + run_id)
    app = stage / "PortsHarness.app"
    executable = app / "Contents/MacOS/PortsHarness"
    executable.parent.mkdir(parents=True)
    info = {
        "CFBundleIdentifier": "com.bingooyong.devpilot.ports-harness." + run_id,
        "CFBundleExecutable": "PortsHarness",
        "CFBundleName": "Ports Verification " + run_id[:6],
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0",
        "LSUIElement": True,
        "LSMinimumSystemVersion": "14.0",
    }
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    sources = [
        root / "Apps/MacDevPilot/DevPilotAppearance.swift",
        root / "Apps/MacDevPilot/ServiceMenuView.swift",
        root / "Apps/MacDevPilot/ClipboardController.swift",
        root / "Apps/MacDevPilot/ClipboardPreferences.swift",
        root / "Apps/MacDevPilot/ClipboardPasteboard.swift",
        root / "Apps/MacDevPilot/ClipboardHotKey.swift",
        root / "Apps/MacDevPilot/ClipboardPanel.swift",
        root / "Apps/MacDevPilot/LocalLLMPreferences.swift",
        root / "Apps/MacDevPilot/LocalLLMDownloadService.swift",
        root / "Apps/MacDevPilot/LocalLLMController.swift",
        root / "Apps/MacDevPilot/LocalLLMSettingsView.swift",
        root / "Apps/MacDevPilot/ClipboardSettingsView.swift",
        root / "Apps/MacDevPilot/ServiceBrowserController.swift",
        root / "Apps/MacDevPilot/SmartBreakController.swift",
        root / "Apps/MacDevPilot/SmartBreakDetectors.swift",
        root / "Apps/MacDevPilot/SmartBreakViews.swift",
        root / "Apps/MacDevPilot/BreakOverlayCoordinator.swift",
        root / "Apps/MacDevPilot/BundledToolbox.swift",
        root / "Apps/MacDevPilot/SettingsWindowController.swift",
        root / "Apps/MacDevPilot/ServicesSettingsView.swift",
        root / "Apps/MacDevPilot/PortsView.swift",
        *sorted((root / "Tests/NativePortsHarness").glob("*.swift")),
    ]
    subprocess.run(
        [
            "xcrun",
            "swiftc",
            "-swift-version",
            "6",
            "-warnings-as-errors",
            "-parse-as-library",
            "-target",
            platform.machine() + "-apple-macos14.0",
            "-I",
            str(products),
            "-L",
            str(products),
            "-lDevPilotCore",
            "-I",
            str(headers),
            "-Xcc",
            "-fmodule-map-file=" + str(headers / "module.modulemap"),
            *map(str, sources),
            "-o",
            str(executable),
        ],
        check=True,
    )
    subprocess.run(
        ["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)], check=True
    )
    # Each run owns a new evidence directory, so a stale success cannot mask a crash.
    run_output = stage / "evidence"
    run_output.mkdir()
    stdout = stage / "stdout.txt"
    stderr = stage / "stderr.txt"
    stdout.touch()
    stderr.touch()
    command = ["/usr/bin/open", "-n"]
    if not args.interactive:
        command.append("-W")
    command += [
        "--stdout",
        str(stdout),
        "--stderr",
        str(stderr),
        "-a",
        str(app),
        "--args",
        "--output",
        str(run_output),
    ]
    if args.interactive:
        command.append("--interactive")
    if args.enable_synthetic_termination:
        command.append("--enable-synthetic-termination")
    subprocess.run(command, check=True, timeout=70)
    artifact = {
        "app": str(app),
        "evidenceDirectory": str(run_output),
        "stderr": str(stderr),
        "interactive": args.interactive,
        "sources": {
            str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sources
        },
    }
    if not args.interactive:
        report = run_output / "ports-native-result.json"
        if not report.is_file():
            raise RuntimeError("Harness failed: " + stderr.read_text()[-6000:])
        artifact["report"] = json.loads(report.read_text())
        if artifact["report"].get("nativeChecksPassed") is not True:
            raise RuntimeError("Native Ports checks incomplete: " + str(run_output))
    destination = args.output_dir.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    if not args.interactive:
        shutil.copytree(run_output, destination, dirs_exist_ok=True)
    (destination / "harness-run.json").write_text(json.dumps(artifact, indent=2) + "\n")
    print(json.dumps(artifact, indent=2))


if __name__ == "__main__":
    main()
