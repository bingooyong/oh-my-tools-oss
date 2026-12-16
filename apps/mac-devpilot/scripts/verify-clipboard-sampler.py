#!/usr/bin/env python3
"""Verify the clipboard sampler with a fake board, hotkey, source and isolated defaults."""

import json
from pathlib import Path
import platform
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[1]
    core = root / "Packages/DevPilotCore"
    products = core / ".build/out/Products/Debug"
    if not (products / "libDevPilotCore.a").is_file():
        raise SystemExit(
            "Run DevPilotCore swift test before the clipboard sampler harness."
        )
    headers = core / ".build/checkouts/Yams/Sources/CYaml/include"
    sources = [
        root / "Apps/MacDevPilot" / name
        for name in (
            "ClipboardController.swift",
            "ClipboardHotKey.swift",
            "ClipboardPasteboard.swift",
            "ClipboardPreferences.swift",
        )
    ]
    sources.append(root / "Tests/NativeClipboardHarness/NativeClipboardHarness.swift")
    with tempfile.TemporaryDirectory(prefix="devpilot-clipboard-sampler-") as stage:
        executable = Path(stage) / "ClipboardSampler"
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
        result = subprocess.run(
            [str(executable)], capture_output=True, text=True, timeout=240
        )
        if result.returncode:
            print(result.stdout)
            result.check_returncode()
        report = json.loads(result.stdout)
        if report["result"] != "PASS" or not report["assertions"]:
            raise RuntimeError("Clipboard sampler checks did not pass.")
        print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
