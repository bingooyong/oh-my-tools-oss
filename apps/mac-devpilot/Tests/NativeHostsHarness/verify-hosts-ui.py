#!/usr/bin/env python3
"""Build the real Hosts views in isolation and exercise synthetic drafts only."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path)
    parser.add_argument("--core-products", type=Path)
    parser.add_argument("--languages", nargs="+", default=["zh-Hans", "en"])
    args = parser.parse_args()
    output = (args.output_dir or Path(tempfile.mkdtemp(
        prefix="hosts-ui-", dir=root / "build/evidence"))).resolve()
    output.mkdir(parents=True, exist_ok=True)
    products = (args.core_products or root / "Packages/DevPilotCore/.build/out/Products/Debug").resolve()
    library = products / "libDevPilotCore.a"
    if not library.is_file() and not (products / "DevPilotCore.o").is_file():
        parser.error("Build the Debug DevPilotCore static library first")
    copied = output / "core-products"
    shutil.copytree(products, copied, ignore=shutil.ignore_patterns(
        "*.app", "MacDevPilot*", "DevPilotRunner*", "DevPilotPet*", "PackageFrameworks"))
    headers = root / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    inputs = [root / "Apps/MacDevPilot" / name for name in (
        "DevPilotAppearance.swift", "HostsManagerController.swift", "HostsManagerViews.swift",
        "QuickCommandPanel.swift", "AlfredCommandCoordinator.swift", "FileSearchMonitor.swift",
        "AlfredSettingsViews.swift", "AlfredWorkflowEditorView.swift", "SmartBreakController.swift",
        "SmartBreakDetectors.swift", "SmartBreakViews.swift", "BreakOverlayCoordinator.swift",
        "ServiceMenuView.swift", "ClipboardController.swift", "ClipboardPreferences.swift",
        "ClipboardPasteboard.swift", "ClipboardHotKey.swift", "ClipboardPanel.swift",
        "LocalLLMPreferences.swift", "LocalLLMDownloadService.swift", "LocalLLMController.swift",
        "LocalLLMSettingsView.swift", "ClipboardSettingsView.swift", "ServiceBrowserController.swift",
        "BundledToolbox.swift", "SettingsWindowController.swift", "ServicesSettingsView.swift", "PortsView.swift")]
    inputs.append(root / "Tests/ClipboardFocusTrace.swift")
    inputs.append(Path(__file__).with_name("NativeHostsHarness.swift"))
    inputs.append(Path(__file__).with_name("HostsDiscoveryChecks.swift"))
    stage = output / "sources"
    stage.mkdir()
    for source in inputs:
        shutil.copy2(source, stage / source.name)
    link_inputs = (["-lDevPilotCore"] if library.is_file() else
                   [str(copied / name) for name in ("DevPilotCore.o", "Yams.o", "CYaml.o")])
    linked_files = ([copied / "libDevPilotCore.a"] if library.is_file() else
                    [copied / name for name in ("DevPilotCore.o", "Yams.o", "CYaml.o")])
    provenance = {
        "utc": datetime.now(timezone.utc).isoformat(),
        "platform": platform.platform(),
        "inputs": {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in inputs},
        "coreLibrarySHA256": {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in linked_files},
        "coreBoundary": "Debug products copied as immutable dependencies; UI and routing compiled from staged source",
        "commands": [],
    }
    commands = [
        ["xcrun", "swiftc", "--version"],
        ["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
         "-warnings-as-errors", "-parse-as-library", "-target", platform.machine() + "-apple-macos14.0",
         "-I", str(copied), "-L", str(copied), *link_inputs, "-I", str(headers),
         "-Xcc", "-fmodule-map-file=" + str(headers / "module.modulemap"),
         *map(str, sorted(stage.glob("*.swift"))), "-o", str(output / "HostsHarness")],
    ]
    for language in args.languages:
        localized_output = output / language
        localized_output.mkdir()
        commands.append([str(output / "HostsHarness"), str(localized_output),
                         "-AppleLanguages", f"({language})"])
    for index, command in enumerate(commands):
        result = subprocess.run(command, capture_output=True, text=True, timeout=300)
        (output / f"{index}.stdout.log").write_text(result.stdout)
        (output / f"{index}.stderr.log").write_text(result.stderr)
        provenance["commands"].append({"argv": command, "exitCode": result.returncode})
        (output / "provenance.json").write_text(json.dumps(provenance, indent=2))
        if result.returncode:
            raise SystemExit(f"Failed: {command[0]}, exit {result.returncode}; evidence {output}\n{result.stderr[-6000:]}")
        print(result.stdout.strip())
    print(output)


if __name__ == "__main__":
    main()
