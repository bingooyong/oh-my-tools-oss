#!/usr/bin/env python3
"""Verify the clipboard preview cache or the filter UI with synthetic data.

The optional filter suite renders transparent, non-key panels with an isolated
store and fake pasteboard. The default preview suite runs without windows.
"""

import argparse
import datetime
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path)
    parser.add_argument(
        "--filters", action="store_true", help="Check clipboard filters in an inactive panel."
    )
    args = parser.parse_args()
    core = root / "Packages/DevPilotCore"
    products = core / ".build/out/Products/Debug"
    library = products / "libDevPilotCore.a"
    if not library.is_file():
        parser.error("Build DevPilotCore in Debug before running this harness.")
    headers = core / ".build/checkouts/Yams/Sources/CYaml/include"
    sources = [
        root / "Apps/MacDevPilot" / name
        for name in (
            "ClipboardController.swift",
            "ClipboardHotKey.swift",
            "ClipboardPasteboard.swift",
            "ClipboardPreferences.swift",
            "DevPilotAppearance.swift",
            "ClipboardPanel.swift",
            "LocalLLMPreferences.swift",
            "LocalLLMDownloadService.swift",
            "LocalLLMController.swift",
            "LocalLLMSettingsView.swift",
        )
    ]
    harness = "ClipboardFilterHarness.swift" if args.filters else "NativeClipboardPreviewHarness.swift"
    sources.append(root / "Tests/NativeClipboardPreviewHarness" / harness)
    report_name = "clipboard-filters-result.json" if args.filters else "clipboard-preview-result.json"
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    if args.output_dir:
        args.output_dir.mkdir(parents=True, exist_ok=True)
        (args.output_dir / report_name).write_text(
            json.dumps({"result": "RUNNING", "startedAtUTC": started}) + "\n"
        )
    with tempfile.TemporaryDirectory(prefix="devpilot-preview-") as temporary:
        executable = Path(temporary) / "ClipboardPreviewHarness"
        subprocess.run(
            [
                "xcrun",
                "swiftc",
                "-swift-version",
                "6",
                "-strict-concurrency=complete",
                "-warnings-as-errors",
                "-parse-as-library",
                *(["-D", "DEV_PILOT_UI_FIXTURES"] if args.filters else ["-O"]),
                "-target",
                platform.machine() + "-apple-macos14.0",
                "-I",
                str(products),
                "-L",
                str(products),
                "-lDevPilotCore",
                "-lsqlite3",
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
        command = [str(executable)]
        if args.filters:
            command.append(str(args.output_dir or temporary))
        result = subprocess.run(
            command, capture_output=True, text=True, timeout=60 if args.filters else 30
        )
        if result.returncode:
            raise RuntimeError(
                f"Clipboard preview harness exited {result.returncode}\n"
                + (result.stdout + result.stderr)[-6000:]
            )
        report = json.loads(result.stdout)
        if report["result"] != "PASS" or not report["assertions"]:
            raise RuntimeError("Clipboard preview checks did not pass.")
        report.update(
            startedAtUTC=started,
            os=platform.mac_ver()[0],
            arch=platform.machine(),
            sourceSHA256={
                str(source.relative_to(root)): hashlib.sha256(
                    source.read_bytes()
                ).hexdigest()
                for source in sources
            },
        )
        if args.output_dir:
            (args.output_dir / report_name).write_text(
                json.dumps(report, ensure_ascii=False, indent=2) + "\n"
            )
        print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
