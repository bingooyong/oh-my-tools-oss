#!/usr/bin/env python3
"""Compile and run an isolated App that exercises the real settings presenter.

Requires a previously built DevPilotCore debug library. Never instantiates the
production runtime or changes the user's preferences, login item or services.
"""

import argparse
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
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/settings-window"
    )
    args = parser.parse_args()
    products = root / "Packages/DevPilotCore/.build/out/Products/Debug"
    library = products / "libDevPilotCore.a"
    if not library.is_file():
        parser.error("Build DevPilotCore in Debug before running this harness.")
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    stage = root / "build" / ("SettingsHarness-" + uuid.uuid4().hex)
    app = stage / "SettingsHarness.app"
    executable = app / "Contents/MacOS/SettingsHarness"
    executable.parent.mkdir(parents=True)
    info = {
        "CFBundleIdentifier": "com.bingooyong.devpilot.settings-harness",
        "CFBundleExecutable": "SettingsHarness",
        "CFBundleName": "DevPilot Settings Verification",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0",
        "LSUIElement": True,
        "LSMinimumSystemVersion": "14.0",
    }
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    sources = [
        root / "Apps/MacDevPilot/ServiceMenuView.swift",
        root / "Apps/MacDevPilot/SettingsWindowController.swift",
        root / "Tests/NativeSettingsHarness/NativeSettingsHarness.swift",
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
        ["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)],
        check=True,
    )
    destination = args.output_dir.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    # NSApplication.activate() is cooperative on macOS 14+. LaunchServices gives
    # this isolated App the normal foreground launch, unlike direct exec.
    # A fresh per-run directory prevents a prior success report masking failure;
    # open -W waits for exit but does not report the App's exit status.
    run_output = stage / "evidence"
    run_output.mkdir()
    stdout_path = stage / "stdout.txt"
    stderr_path = stage / "stderr.txt"
    stdout_path.touch()
    stderr_path.touch()
    result = subprocess.run(
        [
            "/usr/bin/open",
            "-W",
            "-n",
            "--stdout",
            str(stdout_path),
            "--stderr",
            str(stderr_path),
            "-a",
            str(app),
            "--args",
            str(run_output),
        ],
        capture_output=True,
        text=True,
        timeout=30,
    )
    report_path = run_output / "settings-window-result.json"
    if result.returncode or not report_path.is_file():
        raise RuntimeError(
            f"Settings harness did not complete; launcher exit {result.returncode}; "
            f"evidence: {stage}\n" + (result.stderr + stderr_path.read_text())[-6000:]
        )
    report = json.loads(report_path.read_text())
    assert report["bundleID"] == info["CFBundleIdentifier"]
    assert (
        report["windowVisible"] and report["windowKey"] and report["applicationActive"]
    )
    assert report["windowReusedAfterClose"] and report["preferencesRetained"]
    assert (
        report["stopConfirmationActionVerified"] and report["stopCancellationVerified"]
    )
    assert not report["realServiceActions"] and not report["realLoginActions"]
    for artifact in run_output.iterdir():
        shutil.copy2(artifact, destination / artifact.name)
    print(
        json.dumps(
            {"result": report, "app": str(app), "previews": str(destination)}, indent=2
        )
    )


if __name__ == "__main__":
    main()
