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
import time
import uuid


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/settings-window"
    )
    parser.add_argument(
        "--interactive",
        action="store_true",
        help="Keep the synthetic settings window open for up to ten minutes for CUA review.",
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
        root / "Tests/ClipboardFocusTrace.swift",
        root / "Tests/NativeSettingsHarness/NativeSettingsHarness.swift",
    ]
    subprocess.run(
        [
            "xcrun",
            "swiftc",
            "-D", "DEV_PILOT_UI_FIXTURES",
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
    launch = [
        "/usr/bin/open",
        "-n",
        "--stdout",
        str(stdout_path),
        "--stderr",
        str(stderr_path),
        "-a",
        str(app),
        "--args",
        str(run_output),
    ]
    ready_path = run_output / "interactive-ready"
    if args.interactive:
        launch.append("--interactive")
        subprocess.Popen(launch)
        report_path = run_output / "settings-window-result.json"
        deadline = time.monotonic() + 30
        while (
            not report_path.is_file() or not ready_path.is_file()
        ) and time.monotonic() < deadline:
            time.sleep(0.1)
        launcher_result = 0
        launcher_error = ""
    else:
        launch.insert(1, "-W")
        result = subprocess.run(launch, capture_output=True, text=True, timeout=70)
        report_path = run_output / "settings-window-result.json"
        launcher_result = result.returncode
        launcher_error = result.stderr
    if (
        launcher_result
        or not report_path.is_file()
        or (args.interactive and not ready_path.is_file())
    ):
        raise RuntimeError(
            f"Settings harness did not complete; launcher exit {launcher_result}; "
            f"evidence: {stage}\n" + (launcher_error + stderr_path.read_text())[-6000:]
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
    assert report["stopKeyboardVerified"] and report["serviceCount"] == 50
    assert report["independentDraftsVerified"] and report["saveDoesNotExecuteVerified"]
    assert report["configurationConflictVerified"] and report["kindFilterVerified"]
    assert report["httpAuthenticationDiagnosticsVerified"]
    assert report["serviceTargetNavigationVerified"]
    assert report["serviceConflictPortRoundTripVerified"]
    assert report["narrowServiceInspectorNavigationVerified"]
    assert report["disabledPortsServiceReturnVerified"]
    assert report["removedServicePortReturnVerified"]
    assert report["settingsLifecycleActionsVerified"]
    assert report["settingsTrustAndDraftGatesVerified"]
    assert report["confirmationSurfaceIsolationVerified"]
    assert report["browserButtonDispatchVerified"]
    assert report["browserParentDisableVerified"]
    assert report["browserFailureMessagesVerified"]
    assert report["browserConflictReadOnlyAndStaleGatesVerified"]
    assert report["bundledToolboxLifecycleAndBrowserDispatchVerified"]
    assert report["namedClipboardMarkedTextKeysVerified"]
    assert report["namedClipboardActionsVerified"]
    assert report["namedClipboardSameAppFocusReturnVerified"]
    assert report["namedClipboardSessionAndPersistedImagePixelsVerified"]
    assert report["namedClipboardRapidImageSelectionVerified"]
    assert not report["realBrowserActions"]
    assert not report["realServiceActions"] and not report["realLoginActions"]
    if args.interactive:
        clipboard = report["interactiveClipboard"]
        assert clipboard["entryCount"] == 3
        assert clipboard["pasteboardName"] != "NSGeneralPboard"
        assert clipboard["hotKey"]["status"] == "registered"
    for artifact in run_output.iterdir():
        shutil.copy2(artifact, destination / artifact.name)
    if args.interactive:
        print(
            "Interactive synthetic settings window is open; it exits automatically after ten minutes."
        )
    print(
        json.dumps(
            {"result": report, "app": str(app), "previews": str(destination)}, indent=2
        )
    )


if __name__ == "__main__":
    main()
