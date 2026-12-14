#!/usr/bin/env python3
"""Verify standalone clipboard and shared Carbon registrations with fixture-only keys.

Uses a temporary app identity without windows, production preferences, or
pasteboard access. Callback checks deliver synthetic Carbon events directly to
the app event target and do not claim a physical global key press.
"""

import argparse
import datetime
import hashlib
import json
from pathlib import Path
import platform
import plistlib
import subprocess
import tempfile
import time
import uuid


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path)
    args = parser.parse_args()
    core = root / "Packages/DevPilotCore"
    products = core / ".build/out/Products/Debug"
    headers = core / ".build/checkouts/Yams/Sources/CYaml/include"
    sources = [
        root / "Apps/MacDevPilot/ClipboardHotKey.swift",
        root / "Apps/MacDevPilot/GlobalHotKeyRegistry.swift",
        root / "Apps/MacDevPilot/SmartBreakDetectors.swift",
        root / "Tests/NativeClipboardHotKeyHarness/NativeClipboardHotKeyHarness.swift",
    ]
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    clock = time.monotonic()
    if args.output_dir:
        args.output_dir.mkdir(parents=True, exist_ok=True)
        # A failed compile/run must not leave the preceding run's PASS in place.
        (args.output_dir / "clipboard-hotkey-result.json").write_text(
            json.dumps({"result": "RUNNING", "startedAtUTC": started}) + "\n"
        )
    if not (products / "libDevPilotCore.a").is_file():
        parser.error("Run DevPilotCore swift test before this native harness.")
    with tempfile.TemporaryDirectory(prefix="devpilot-carbon-") as temporary:
        app = Path(temporary) / "ClipboardHotKeyHarness.app"
        executable = app / "Contents/MacOS/ClipboardHotKeyHarness"
        executable.parent.mkdir(parents=True)
        bundle_id = "com.bingooyong.devpilot.carbon-fixture." + uuid.uuid4().hex
        info = {
            "CFBundleIdentifier": bundle_id,
            "CFBundleExecutable": executable.name,
            "CFBundleName": "DevPilot Carbon Shortcut Verification",
            "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1",
            "LSBackgroundOnly": True,
            "LSMinimumSystemVersion": "14.0",
        }
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        compile_command = [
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
        ]
        subprocess.run(compile_command, check=True, timeout=60)
        subprocess.run(
            ["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)],
            check=True,
            capture_output=True,
            text=True,
            timeout=20,
        )
        result = subprocess.run(
            [str(executable)], capture_output=True, text=True, timeout=20
        )
        if result.returncode:
            raise RuntimeError(
                f"Carbon fixture exited {result.returncode}\n"
                + result.stdout
                + result.stderr
            )
        report = json.loads(result.stdout)
        if report["result"] != "PASS" or not report["assertions"]:
            raise RuntimeError("Carbon fixture did not pass its assertions")
        if report["bundleID"] != bundle_id:
            raise RuntimeError("Carbon fixture did not use its isolated app identity")
    report.update(
        {
            "startedAtUTC": started,
            "durationSeconds": round(time.monotonic() - clock, 3),
            "architecture": platform.machine(),
            "compileCommand": compile_command,
            "exitCode": result.returncode,
            "sourceSHA256": {
                str(source.relative_to(root)): hashlib.sha256(
                    source.read_bytes()
                ).hexdigest()
                for source in sources
            },
        }
    )
    output = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    if args.output_dir:
        (args.output_dir / "clipboard-hotkey-result.json").write_text(output)
    print(output, end="")


if __name__ == "__main__":
    main()
