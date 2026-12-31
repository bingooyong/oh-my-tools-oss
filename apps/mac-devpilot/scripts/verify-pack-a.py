#!/usr/bin/env python3
"""Verify MacDevPilot Pack A (Keep Awake, Clipboard Auto-Clear, URL Cleaner, Unified Shortcuts)
and Window Repeat-Cycle / Minimal 7-Key Preset in an isolated native harness.

Uses Fake IOKit assertions, Fake power monitor, Fake pasteboard, Fake notification centers,
Fake AX / HotKey backends, and throw-away `UserDefaults` suites. Never touches real power
assertions, user preferences, `/Applications/MacDevPilot.app`, or live services.
"""

import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile


def build_core_if_needed(root: Path) -> Path:
    package = root / "Packages/DevPilotCore"
    products = package / ".build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        subprocess.run(
            ["swift", "build", "--package-path", str(package), "-Xswiftc", "-warnings-as-errors"],
            check=True,
        )
    if not (products / "libDevPilotCore.a").is_file():
        raise SystemExit("DevPilotCore did not produce libDevPilotCore.a.")
    return products


def compile_harness(root: Path, products: Path, stage: Path) -> Path:
    executable = stage / "PackAHarness"
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    sources = [
        root / "Apps/MacDevPilot" / name
        for name in (
            "DevPilotAppearance.swift",
            "DevPilotShortcutSettings.swift",
            "QuickCommandPanel.swift",
            "AlfredCommandCoordinator.swift",
            "FileSearchMonitor.swift",
            "AlfredSettingsViews.swift",
            "AlfredWorkflowEditorView.swift",
            "SmartBreakController.swift",
            "SmartBreakDetectors.swift",
            "SmartBreakViews.swift",
            "BreakOverlayCoordinator.swift",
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
            "GlobalHotKeyRegistry.swift",
            "KeepAwakeController.swift",
            "KeepAwakeViews.swift",
            "WindowLayoutAXEngine.swift",
            "WindowLayoutCoordinator.swift",
            "WindowLayoutPickerPanel.swift",
            "WindowLayoutSettingsView.swift",
        )
    ]
    sources.append(root / "Tests/NativePackAHarness/NativePackAHarness.swift")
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
    return executable


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/pack-a"
    )
    args = parser.parse_args()

    products = build_core_if_needed(root)
    with tempfile.TemporaryDirectory(prefix="devpilot-pack-a-") as raw:
        stage = Path(raw)
        executable = compile_harness(root, products, stage)
        report_dir = stage / "evidence"
        report_dir.mkdir()
        isolated_home = stage / "home"
        isolated_home.mkdir()
        env = {
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": str(isolated_home),
        }
        if "DEVELOPER_DIR" in os.environ:
            env["DEVELOPER_DIR"] = os.environ["DEVELOPER_DIR"]
        result = subprocess.run(
            [str(executable), str(report_dir), str(root)],
            capture_output=True,
            text=True,
            timeout=120,
            env=env,
        )
        if result.stdout.strip():
            print(result.stdout.strip())
        if result.stderr.strip():
            print(result.stderr.strip())
        report_file = report_dir / "pack-a-result.json"
        if report_file.is_file():
            destination = args.output_dir.resolve()
            destination.mkdir(parents=True, exist_ok=True)
            for artifact in report_dir.iterdir():
                if artifact.is_file():
                    shutil.copy2(artifact, destination / artifact.name)
        if result.returncode != 0:
            raise SystemExit(result.returncode)
        report = json.loads(report_file.read_text())
        if report.get("result") != "PASS" or not report.get("assertions"):
            raise RuntimeError("Pack A verification checks did not pass.")


if __name__ == "__main__":
    main()
