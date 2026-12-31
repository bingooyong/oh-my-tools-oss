#!/usr/bin/env python3
"""Verify production Smart Break in a separate native app and isolated preferences.

No real service runtime, user App, login item, capture session or permission prompt is used.
Real API observations and injected decisions are reported separately.
"""

import argparse
import json
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import time
import uuid


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/smart-break"
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--interactive", action="store_true")
    mode.add_argument(
        "--full-durations",
        action="store_true",
        help="Also wait for real 60/180-second native breaks to finish (about 4 minutes).",
    )
    args = parser.parse_args()
    products = root / "Packages/DevPilotCore/.build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        parser.error("Run DevPilotCore swift test before this native harness.")
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    stage = root / "build" / ("SmartBreakHarness-" + uuid.uuid4().hex)
    app = stage / "SmartBreakHarness.app"
    executable = app / "Contents/MacOS/SmartBreakHarness"
    executable.parent.mkdir(parents=True)
    info = {
        "CFBundleIdentifier": "com.bingooyong.devpilot.smartbreak-harness",
        "CFBundleExecutable": "SmartBreakHarness",
        "CFBundleName": "DevPilot Smart Break Verification",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "LSUIElement": True,
        "LSMinimumSystemVersion": "14.0",
    }
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    sources = [
        root / "Apps/MacDevPilot" / name
        for name in (
            "SmartBreakController.swift",
            "SmartBreakDetectors.swift",
            "SmartBreakViews.swift",
            "BreakOverlayCoordinator.swift",
            "DevPilotAppearance.swift",
            "ServiceMenuView.swift",
            "ClipboardController.swift",
            "ClipboardPreferences.swift",
            "ClipboardPasteboard.swift",
            "ClipboardHotKey.swift",
            "ClipboardPanel.swift",
            "LocalLLMPreferences.swift",
            "LocalLLMDownloadService.swift",
            "LocalLLMController.swift",
            "LocalLLMSettingsView.swift",
            "ClipboardSettingsView.swift",
            "ServiceBrowserController.swift",
            "BundledToolbox.swift",
            "SettingsWindowController.swift",
            "ServicesSettingsView.swift",
            "PortsView.swift",
        )
    ]
    sources.append(root / "Tests/NativeSmartBreakHarness/NativeSmartBreakHarness.swift")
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
    evidence = stage / "evidence"
    evidence.mkdir()
    stdout = stage / "stdout.txt"
    stderr = stage / "stderr.txt"
    stdout.touch()
    stderr.touch()
    command = [
        "/usr/bin/open",
        "-n",
        "--stdout",
        str(stdout),
        "--stderr",
        str(stderr),
        "-a",
        str(app),
        "--args",
        str(evidence),
    ]
    if args.interactive:
        command.append("--interactive")
        subprocess.run(command, check=True)
        deadline = time.monotonic() + 90
        while (
            not (evidence / "interactive-ready").is_file()
            and time.monotonic() < deadline
        ):
            if (evidence / "result.json").is_file():
                if (
                    json.loads((evidence / "result.json").read_text()).get("result")
                    == "FAIL"
                ):
                    break
            time.sleep(0.2)
        if not (evidence / "interactive-ready").is_file():
            raise RuntimeError(
                "Native harness did not become ready for interaction; evidence: "
                + str(evidence)
            )
    else:
        if args.full_durations:
            command.append("--full-durations")
        command.insert(1, "-W")
        subprocess.run(command, check=True, timeout=390 if args.full_durations else 150)
    report_file = evidence / "result.json"
    if not report_file.is_file():
        raise RuntimeError(
            "Native harness did not write a report: " + stderr.read_text()[-3000:]
        )
    report = json.loads(report_file.read_text())
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for artifact in evidence.iterdir():
        if artifact.is_file():
            shutil.copy2(artifact, args.output_dir / artifact.name)
    print(json.dumps({"result": report, "app": str(app)}, ensure_ascii=False, indent=2))
    if report.get("result") != "PASS":
        raise SystemExit(1)
    if not args.interactive and not all(
        report.get(key)
        for key in (
            "terminationClosedWindows",
            "terminationStoppedScheduler",
            "terminationRemovedObservers",
        )
    ):
        raise SystemExit("Native application termination cleanup failed")


if __name__ == "__main__":
    main()
