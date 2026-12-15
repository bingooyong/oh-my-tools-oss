#!/usr/bin/env python3
"""Capture isolated SwiftUI views at the supplied V2.1 content sizes."""

import argparse
import csv
import hashlib
import json
import platform
import plistlib
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageChops


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "Tests/VisualV21Harness"
GROUPS = {
    "Settings": "K03 K04 K05 S09 S10",
    "Services": "M01 M02 M04 M05 M08 S01 S02 S11 S12 S13 T11 T12 T21 T22 T31 T32 "
    "W400-Ports W400-Services W540-Ports W540-Services",
    "Workflow": "S03 S04 S06 S14 S15",
    "Clipboard": "C01 C02 C03 C04 C05 C06 C07 K01 K02 K06 S05",
    "Rest": "M03 M06 M07 R01 R02 R03 S07 S08 S16 T13 T23 T33 W400-SmartBreak W540-SmartBreak",
}
SUPPLEMENTS = {"Workflow": {"S03-keyword": "S03", "S04-youdao": "S04"}}
SUPPLEMENT_SIZES = {"Rest": {"R02-portrait": {"width": 720, "height": 1280}}}


def build_and_run(stage, bundle, groups, sizes, captures):
    app = stage / "DevPilotVisualVerification.app"
    executable = app / "Contents/MacOS/DevPilotVisualVerification"
    executable.parent.mkdir(parents=True)
    resources = app / "Contents/Resources"
    resources.mkdir()
    shutil.copyfile(bundle / "Contents/Resources/Assets.car", resources / "Assets.car")
    for package_bundle in (bundle / "Contents/Resources").glob("*.bundle"):
        shutil.copytree(package_bundle, resources / package_bundle.name)
    (app / "Contents/Info.plist").write_bytes(
        plistlib.dumps(
            {
                "CFBundleIdentifier": "com.bingooyong.devpilot.visual-verification",
                "CFBundleExecutable": executable.name,
                "CFBundleName": "DevPilot Visual Verification",
                "CFBundlePackageType": "APPL",
                "CFBundleVersion": "1",
                "LSUIElement": True,
            }
        )
    )
    entry = stage / "Entry.swift"
    calls = "\n".join(
        f"""    do {{
      try await V21{group}Fixtures.capture(snapshot, scratch: scratch)
    }} catch {{
      failures["{group}"] = String(describing: error)
    }}"""
        for group in groups
    )
    entry.write_text(
        f"""import AppKit
@main struct VisualV21Harness {{
  @MainActor static func main() async throws {{
    NSApplication.shared.setActivationPolicy(.accessory)
    let args = CommandLine.arguments
    let suite = "devpilot.visual." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {{ defaults.removePersistentDomain(forName: suite) }}
    let scratch = URL(fileURLWithPath: args[3], isDirectory: true)
    let sizes = try JSONDecoder().decode(
      [String: VisualV21Snapshot.Size].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
    let snapshot = VisualV21Snapshot(
      destination: URL(fileURLWithPath: args[2], isDirectory: true), sizes: sizes, defaults: defaults)
    var failures: [String: String] = [:]
{calls}
    try JSONEncoder().encode(failures).write(
      to: snapshot.destination.appendingPathComponent("fixture-failures.json"))
  }}
}}
"""
    )
    source_dir = ROOT / "Apps/MacDevPilot"
    sources = sorted(
        source for source in source_dir.glob("*.swift") if source.name != "MacDevPilotApp.swift"
    )
    sources.append(FIXTURES / "VisualV21Snapshot.swift")
    sources.extend(FIXTURES / f"V21{group}Fixtures.swift" for group in groups)
    staged_sources = stage / "Sources"
    staged_sources.mkdir()
    app_sources = []
    for source in sources:
        destination = staged_sources / source.name
        shutil.copyfile(source, destination)
        app_sources.append(destination)
    core = ROOT / "Packages/DevPilotCore/.build/out/Products/Debug"
    pet = ROOT / "Packages/DevPilotPetKit/.build/out/Products/Debug"
    cyaml = ROOT / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    subprocess.run(
        [
            "xcrun", "swiftc", "-D", "DEV_PILOT_UI_FIXTURES", "-swift-version", "6", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library", "-target",
            platform.machine() + "-apple-macos14.0",
            "-I", str(core), "-L", str(core), "-lDevPilotCore",
            "-I", str(pet), "-L", str(pet), "-lDevPilotPetCore", "-lDevPilotPetUI",
            "-I", str(cyaml), "-Xcc", "-fmodule-map-file=" + str(cyaml / "module.modulemap"),
            *map(str, app_sources),
            str(entry), "-o", str(executable),
        ],
        check=True,
    )
    subprocess.run(
        ["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)], check=True
    )
    dimensions = stage / "sizes.json"
    dimensions.write_text(json.dumps(sizes))
    scratch = stage / "scratch"
    scratch.mkdir(mode=0o700)
    subprocess.run([executable, dimensions, captures, scratch], check=True, timeout=180)


def compare(design, output, rows):
    targets = output / "reference"
    comparisons = output / "comparison"
    targets.mkdir(exist_ok=True)
    comparisons.mkdir(exist_ok=True)
    results = []
    for row in rows:
        screen = row["id"]
        width, height = int(row["width_px"]), int(row["height_px"])
        x, y = int(row["x_px"]), int(row["y_px"])
        package_file = design / row["reference_png"]
        if hashlib.sha256(package_file.read_bytes()).hexdigest() != row["png_sha256"]:
            raise ValueError(f"{screen} reference hash differs from the Trellis manifest")
        with Image.open(package_file) as image:
            if x + width > image.width or y + height > image.height:
                raise ValueError(f"{screen} content crop exceeds the reference bounds")
            reference = image.crop((x, y, x + width, y + height)).convert("RGB")
        reference.save(targets / f"{screen}.png")
        actual = output / "actual" / f"{screen}.png"
        result = {"id": screen, "reference": f"reference/{screen}.png", "status": "not-run"}
        if actual.is_file():
            native = Image.open(actual).convert("RGB")
            result.update(actual=f"actual/{screen}.png", actual_pixels=list(native.size))
            if native.size != reference.size:
                result["status"] = "bounds-differ"
            else:
                difference = ImageChops.difference(reference, native)
                triptych = Image.new("RGB", (width * 3, height))
                triptych.paste(reference, (0, 0))
                triptych.paste(native, (width, 0))
                triptych.paste(difference, (width * 2, 0))
                triptych.save(comparisons / f"{screen}.png")
                result.update(comparison=f"comparison/{screen}.png", status="review-pending")
        results.append(result)
    (output / "comparison.json").write_text(json.dumps(results, indent=2) + "\n")
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--design", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--group", choices=GROUPS, action="append")
    parser.add_argument("--compare-only", action="store_true")
    args = parser.parse_args()
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=True)
    captures = output / "actual"
    if not args.compare_only and captures.exists() and any(captures.iterdir()):
        parser.error("Use a fresh output directory for each capture run.")
    captures.mkdir(exist_ok=True)
    with args.manifest.open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    sizes = {
        row["id"]: {"width": int(row["width_px"]), "height": int(row["height_px"])}
        for row in rows
    }
    for supplements in SUPPLEMENTS.values():
        sizes.update({name: sizes[reference] for name, reference in supplements.items()})
    for supplements in SUPPLEMENT_SIZES.values():
        sizes.update(supplements)
    if not args.compare_only:
        if not args.app:
            parser.error("--app is required to capture the compiled asset catalog")
        with tempfile.TemporaryDirectory(prefix="devpilot-visual-") as raw:
            build_and_run(Path(raw), args.app, args.group or GROUPS, sizes, captures)
    results = compare(args.design, output, rows)
    fixture_report = captures / "fixture-failures.json"
    if not args.compare_only:
        if not fixture_report.is_file():
            parser.exit(1, "The native capture did not write its fixture report.\n")
        groups = args.group or GROUPS
        failures = json.loads(fixture_report.read_text())
        expected = set().union(*(GROUPS[group].split() for group in groups))
        captured = {row["id"] for row in results if row["status"] == "review-pending"}
        for group in groups:
            for supplement in (*SUPPLEMENTS.get(group, {}), *SUPPLEMENT_SIZES.get(group, {})):
                expected.add(supplement)
                path = captures / f"{supplement}.png"
                if path.is_file():
                    with Image.open(path) as image:
                        if image.size == (sizes[supplement]["width"], sizes[supplement]["height"]):
                            captured.add(supplement)
        missing = sorted(expected - captured)
        if failures or missing:
            parser.exit(
                1, json.dumps({"fixture_failures": failures, "missing_or_wrong_size": missing},
                              ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
