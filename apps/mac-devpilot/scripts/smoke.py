#!/usr/bin/env python3
"""Check the app bundle and helper without launching the service-capable App.

The App now honors saved service auto-start preferences. App launch is therefore
not a safe smoke check; native UI checks use the separate fake-backed harness.
The previous --bundle-only flag remains accepted for existing automation.
"""

import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile


def main():
    arguments = sys.argv[1:]
    if arguments[:1] == ["--bundle-only"]:
        arguments = arguments[1:]
    if len(arguments) != 1 or arguments[0].startswith("--"):
        print("usage: smoke.py [--bundle-only] MacDevPilot.app", file=sys.stderr)
        return 64
    app = Path(arguments[0]).resolve()
    with (app / "Contents/Info.plist").open("rb") as source:
        info = plistlib.load(source)
    if info.get("LSUIElement") not in (True, "1", 1):
        raise RuntimeError("LSUIElement must be enabled")
    if info.get("LSMinimumSystemVersion") != "14.0":
        raise RuntimeError("Expected macOS 14.0 deployment target")
    if info.get("CFBundleIconFile") != "AppIcon":
        raise RuntimeError("CFBundleIconFile must be AppIcon")
    if info.get("CFBundleIconName") != "AppIcon":
        raise RuntimeError("CFBundleIconName must be AppIcon")
    app_icon = app / "Contents/Resources/AppIcon.icns"
    if not app_icon.is_file() or app_icon.stat().st_size == 0:
        raise RuntimeError("Compiled AppIcon.icns is missing or empty")
    if not (app / "Contents/Resources/Assets.car").is_file():
        raise RuntimeError("Compiled Assets.car is missing")
    helper = app / "Contents/Helpers/DevPilotRunner"
    if not os.access(helper, os.X_OK):
        raise RuntimeError("Bundled executable Runner is missing")
    version = subprocess.run(
        [str(helper), "--version"], capture_output=True, text=True, timeout=10
    )
    if version.returncode != 0 or "DevPilotRunner" not in version.stdout:
        raise RuntimeError("Helper version contract failed")
    with tempfile.TemporaryDirectory(prefix="devpilot-smoke-") as directory:
        sentinel = Path(directory) / "untrusted-command-executed"
        for arguments in [["--service-id", "dsh.web"], [f"; $(touch '{sentinel}')"]]:
            rejected = subprocess.run(
                [str(helper), *arguments], capture_output=True, text=True, timeout=10
            )
            if rejected.returncode != 64 or sentinel.exists():
                raise RuntimeError(
                    "Unsupported helper requests must fail closed without executing payloads"
                )
    print(
        json.dumps(
            {
                "bundleChecked": True,
                "appIcon": "AppIcon",
                "helperVersion": version.stdout.strip(),
                "LSUIElement": True,
                "appLaunched": False,
                "serviceActions": "none",
                "uiInteraction": "not tested; use the isolated settings harness",
            }
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
