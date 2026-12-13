#!/usr/bin/env python3
"""Verify the standalone desktop pet companion with an isolated native harness.

The harness links the real `DevPilotPetCore` and `DevPilotPetUI` products, runs in a
private temporary directory with a throw-away `UserDefaults` suite and never touches the
user's preferences, the installed application or `~/Library/Application Support`.
"""

import argparse
import json
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile


def build_pet_kit(package: Path) -> Path:
    """Build DevPilotPetKit in Debug and return the products directory."""
    subprocess.run(
        [
            "swift",
            "build",
            "--package-path",
            str(package),
        ],
        check=True,
    )
    products = package / ".build/out/Products/Debug"
    if not (products / "libDevPilotPetCore.a").is_file():
        raise SystemExit("DevPilotPetKit did not produce libDevPilotPetCore.a.")
    if not (products / "libDevPilotPetUI.a").is_file():
        raise SystemExit("DevPilotPetKit did not produce libDevPilotPetUI.a.")
    return products


def compile_harness(root: Path, products: Path, stage: Path) -> Path:
    executable = stage / "PetHarness"
    sources = [root / "Tests/NativePetHarness/NativePetHarness.swift"]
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
    # `Bundle.module` resolves the built-in pet packs from the resource bundle that
    # sits next to the products. Copy it next to the harness so the lookup succeeds.
    bundle = products / "DevPilotPetKit_DevPilotPetCore.bundle"
    if bundle.is_dir():
        shutil.copytree(bundle, stage / bundle.name)
    return executable


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=root / "build/evidence/pet-companion"
    )
    args = parser.parse_args()

    package = root / "Packages/DevPilotPetKit"
    products = build_pet_kit(package)

    with tempfile.TemporaryDirectory(prefix="devpilot-pet-companion-") as raw:
        stage = Path(raw)
        executable = compile_harness(root, products, stage)
        report_directory = stage / "evidence"
        report_directory.mkdir()
        isolated_home = stage / "home"
        isolated_home.mkdir()
        result = subprocess.run(
            [
                str(executable),
                str(report_directory),
                str(root),
            ],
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
            raise RuntimeError("Desktop pet companion checks did not pass.")
        destination = args.output_dir.resolve()
        destination.mkdir(parents=True, exist_ok=True)
        shutil.copy2(
            report_directory / "pet-companion-result.json",
            destination / "pet-companion-result.json",
        )
        print(
            json.dumps(
                {
                    "result": report["result"],
                    "assertionCount": report["assertionCount"],
                    "assertions": report["assertions"],
                    "evidence": report["evidence"],
                    "forbiddenAPIs": report["forbiddenAPIs"],
                    "report": str(destination / "pet-companion-result.json"),
                },
                ensure_ascii=False,
                indent=2,
            )
        )


if __name__ == "__main__":
    main()
