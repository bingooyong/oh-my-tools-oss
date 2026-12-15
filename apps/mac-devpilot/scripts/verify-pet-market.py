#!/usr/bin/env python3
"""Verify the App-layer Pet Market controller and Settings UI in an isolated sandbox."""

import argparse
import json
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile


def build_pet_kit(package: Path) -> Path:
    subprocess.run(["swift", "build", "--package-path", str(package)], check=True)
    products = package / ".build/out/Products/Debug"
    if not (products / "libDevPilotPetCore.a").is_file():
        raise SystemExit("DevPilotPetKit did not produce libDevPilotPetCore.a.")
    if not (products / "libDevPilotPetUI.a").is_file():
        raise SystemExit("DevPilotPetKit did not produce libDevPilotPetUI.a.")
    return products


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/pet-market"
    )
    args = parser.parse_args()

    package = root / "Packages/DevPilotPetKit"
    products = build_pet_kit(package)

    with tempfile.TemporaryDirectory(prefix="devpilot-pet-market-") as raw:
        stage = Path(raw)
        executable = stage / "PetMarketHarness"
        sources = [
            root / "Apps/MacDevPilot/DevPilotAppearance.swift",
            root / "Apps/MacDevPilot/PetMarketController.swift",
            root / "Apps/MacDevPilot/PetSettingsView.swift",
            root / "Tests/NativePetMarketHarness/NativePetMarketHarness.swift",
        ]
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
                "-lDevPilotPetCore",
                "-lDevPilotPetUI",
                *map(str, sources),
                "-o",
                str(executable),
            ],
            check=True,
        )
        bundle = products / "DevPilotPetKit_DevPilotPetCore.bundle"
        if bundle.is_dir():
            shutil.copytree(bundle, stage / bundle.name)

        report_dir = stage / "evidence"
        report_dir.mkdir()
        isolated_home = stage / "home"
        isolated_home.mkdir()
        result = subprocess.run(
            [str(executable), str(report_dir)],
            check=True,
            capture_output=True,
            text=True,
            timeout=120,
            env={
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME": str(isolated_home),
                "PACKAGE_RESOURCE_BUNDLE_PATH": str(products),
            },
        )
        report = json.loads(result.stdout)
        if report["result"] != "PASS" or not report["assertions"]:
            raise RuntimeError("Pet Market harness checks did not pass.")

        destination = args.output_dir.resolve()
        destination.mkdir(parents=True, exist_ok=True)
        for name in [
            "pet-market-result.json",
            "pet-tab-installed.png",
            "pet-tab-market.png",
            "pet-tab-sources.png",
        ]:
            src = report_dir / name
            if src.is_file():
                shutil.copy2(src, destination / name)
        print(
            json.dumps(
                {
                    "result": report["result"],
                    "assertionCount": report["assertionCount"],
                    "assertions": report["assertions"],
                    "maxThumbnailConcurrency": report["maxThumbnailConcurrency"],
                    "installedPackCount": report["installedPackCount"],
                    "outputDir": str(destination),
                },
                ensure_ascii=False,
                indent=2,
            )
        )


if __name__ == "__main__":
    main()
