#!/usr/bin/env python3
"""Verify MacDevPilot Alfred Quick Command HUD, File Search, Micro-Tools, Workflows, and Settings panes."""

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
        "--output-dir", type=Path, default=root / "build/evidence/alfred-assistant"
    )
    parser.add_argument(
        "--alfred-packages",
        type=Path,
        nargs=3,
        metavar=("BASE64", "UUID", "PASSWORD"),
        help="Exercise import and execution using the three upstream workflow archives.",
    )
    parser.add_argument(
        "--file-search-only",
        action="store_true",
        help="Exercise file routing, roots, type filters, Settings, picker and focus in isolation.",
    )
    parser.add_argument(
        "--workflow-window-only",
        action="store_true",
        help="Exercise Settings and workflow window layout, fullscreen, and draft handoff.",
    )
    parser.add_argument(
        "--clipboard-handoff-only",
        action="store_true",
        help="Run isolated clipboard Workflow and Bot checks without activating the app.",
    )
    parser.add_argument(
        "--workflow-approval-only",
        action="store_true",
        help="Verify local workflow approvals and revocation without activating the app.",
    )
    args = parser.parse_args()
    focused = args.clipboard_handoff_only or args.workflow_approval_only
    if args.file_search_only and (focused or args.workflow_window_only or args.alfred_packages):
        parser.error("Run the file search check separately.")
    if focused and (
        args.alfred_packages
        or args.workflow_window_only
        or (args.clipboard_handoff_only and args.workflow_approval_only)
    ):
        parser.error("Run each headless check separately from interactive Workflow checks.")

    products = root / "Packages/DevPilotCore/.build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        parser.error("Run DevPilotCore swift test before this native harness.")
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    stage = root / "build" / ("AlfredHarness-" + uuid.uuid4().hex)
    app = stage / "AlfredHarness.app"
    executable = app / "Contents/MacOS/AlfredHarness"
    executable.parent.mkdir(parents=True)
    info = {
        "CFBundleIdentifier": "com.bingooyong.devpilot.alfred-harness",
        "CFBundleExecutable": "AlfredHarness",
        "CFBundleName": "DevPilot Alfred Verification",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "LSUIElement": True,
        "LSMinimumSystemVersion": "14.0",
    }
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))

    sources = [
        root / "Apps/MacDevPilot" / name
        for name in (
            "QuickCommandPanel.swift",
            "AlfredCommandCoordinator.swift",
            "FileSearchMonitor.swift",
            "AlfredSettingsViews.swift",
            "AlfredWorkflowEditorView.swift",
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
    sources.append(root / "Tests/ClipboardFocusTrace.swift")
    sources.append(root / "Tests/NativeAlfredHarness/NativeAlfredHarness.swift")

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
    if focused:
        mode = "--workflow-approval-only" if args.workflow_approval_only else "--clipboard-handoff-only"
        subprocess.run(
            [str(executable), str(evidence), mode],
            check=True,
            timeout=120,
        )
        return publish_report(evidence, args.output_dir)

    focus_app = stage / "FocusFixture.app"
    focus_executable = focus_app / "Contents/MacOS/AlfredHarness"
    focus_executable.parent.mkdir(parents=True)
    shutil.copy2(executable, focus_executable)
    focus_info = {
        **info,
        "CFBundleIdentifier": "com.bingooyong.devpilot.alfred-focus-fixture",
        "CFBundleName": "DevPilot Focus Fixture",
        "LSUIElement": False,
    }
    (focus_app / "Contents/Info.plist").write_bytes(plistlib.dumps(focus_info))
    subprocess.run(
        ["codesign", "--force", "--sign", "-", "--timestamp=none", str(focus_app)],
        check=True,
    )

    stdout = stage / "stdout.txt"
    stderr = stage / "stderr.txt"
    stdout.touch()
    stderr.touch()

    subprocess.run(
        [
            "/usr/bin/open",
            "-W",
            "-n",
            "--stdout",
            str(stdout),
            "--stderr",
            str(stderr),
            "-a",
            str(app),
            "--args",
            str(evidence),
            *(["--file-search-only"] if args.file_search_only else []),
            *(["--workflow-window-only"] if args.workflow_window_only else []),
            *[str(path.resolve(strict=True)) for path in (args.alfred_packages or [])],
        ],
        check=True,
        timeout=120,
    )

    report_file = evidence / "result.json"
    if not report_file.is_file():
        raise RuntimeError(
            "Native Alfred harness did not write a report: "
            + stderr.read_text()[-3000:]
        )
    publish_report(evidence, args.output_dir)


def publish_report(evidence, output_dir):
    report = json.loads((evidence / "result.json").read_text())
    output_dir.mkdir(parents=True, exist_ok=True)
    for artifact in evidence.iterdir():
        if artifact.is_file():
            shutil.copy2(artifact, output_dir / artifact.name)
    print(
        json.dumps(
            {"result": report, "outputDir": str(output_dir)},
            ensure_ascii=False,
            indent=2,
        )
    )
    if report.get("result") != "PASS":
        raise SystemExit(1)


if __name__ == "__main__":
    main()
