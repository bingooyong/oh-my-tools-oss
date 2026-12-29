#!/usr/bin/env python3
"""Verify MacDevPilot Window Management in an isolated native harness.

Uses a Fake AX backend, Fake Carbon HotKey backend, Fake system-app provider, and
throw-away `UserDefaults` suite. Never mutates real desktop windows, user prefs,
`/Applications/MacDevPilot.app`, or live services.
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
    executable = stage / "WindowLayoutHarness"
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    sources = [
        root / "Apps/MacDevPilot/DevPilotAppearance.swift",
        root / "Apps/MacDevPilot/ClipboardHotKey.swift",
        root / "Apps/MacDevPilot/SmartBreakDetectors.swift",
        root / "Apps/MacDevPilot/GlobalHotKeyRegistry.swift",
        root / "Apps/MacDevPilot/WindowLayoutAXEngine.swift",
        root / "Apps/MacDevPilot/WindowLayoutCoordinator.swift",
        root / "Apps/MacDevPilot/WindowLayoutPickerPanel.swift",
        root / "Apps/MacDevPilot/WindowLayoutSettingsView.swift",
        root / "Tests/NativeWindowLayoutHarness/NativeWindowLayoutHarness.swift",
    ]
    subprocess.run(
        [
            "xcrun",
            "swiftc",
            "-D",
            "WINDOW_LAYOUT_SETTINGS_VIEW",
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
        "--output-dir", type=Path, default=root / "build/evidence/window-layout"
    )
    args = parser.parse_args()

    products = build_core_if_needed(root)
    with tempfile.TemporaryDirectory(prefix="devpilot-window-layout-") as raw:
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
        report_file = report_dir / "window-layout-result.json"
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
            raise RuntimeError("Window layout verification checks did not pass.")


if __name__ == "__main__":
    main()
