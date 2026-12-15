#!/usr/bin/env python3
"""Capture isolated SwiftUI views at the supplied V2.1 content sizes."""

import argparse
import csv
from datetime import datetime, timezone
import hashlib
import json
import platform
import plistlib
from pathlib import Path
import shutil
import subprocess
import sys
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


def utc_now():
    return datetime.now(timezone.utc).isoformat()


def file_record(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return {"path": str(path.resolve()), "sha256": digest.hexdigest(), "bytes": path.stat().st_size}


def input_records(paths):
    records = {}
    for label, path in sorted(paths.items()):
        if path.is_dir():
            records[label] = {
                "path": str(path.resolve()),
                "files": {
                    str(child.relative_to(path)): file_record(child)
                    for child in sorted(path.rglob("*")) if child.is_file()
                },
            }
        else:
            records[label] = file_record(path)
    return records


def save_provenance(captures, provenance):
    path = captures.parent / "provenance.json"
    pending = path.with_suffix(".json.tmp")
    pending.write_text(json.dumps(provenance, indent=2, ensure_ascii=False) + "\n")
    pending.replace(path)


def verify_inputs(paths, expected):
    changed = []
    for label, path in sorted(paths.items()):
        try:
            current = input_records({label: path})[label]
        except OSError:
            changed.append(label)
            continue
        if current != expected[label]:
            changed.append(label)
    if changed:
        raise ValueError("Visual capture inputs changed during verification: " + ", ".join(changed))


def record_inputs(paths, captures, provenance):
    recorded = {label: path for label, path in paths.items() if label in provenance["inputs"]}
    verify_inputs(recorded, provenance["inputs"])
    provenance["inputs"].update(input_records({
        label: path for label, path in paths.items() if label not in provenance["inputs"]
    }))
    save_provenance(captures, provenance)


def run_recorded(name, command, captures, provenance, **kwargs):
    record = {"name": name, "argv": list(map(str, command)), "started_utc": utc_now()}
    provenance["commands"].append(record)
    save_provenance(captures, provenance)
    try:
        result = subprocess.run(command, check=True, **kwargs)
        record["exit_code"] = result.returncode
        return result
    except subprocess.CalledProcessError as error:
        record["exit_code"] = error.returncode
        raise
    except subprocess.TimeoutExpired:
        record["timed_out"] = True
        raise
    finally:
        record["finished_utc"] = utc_now()
        save_provenance(captures, provenance)


def build_and_run(stage, bundle, groups, sizes, captures, provenance, inputs):
    app = stage / "DevPilotVisualVerification.app"
    executable = app / "Contents/MacOS/DevPilotVisualVerification"
    executable.parent.mkdir(parents=True)
    resources = app / "Contents/Resources"
    resources.mkdir()
    inputs["resources/original/Assets.car"] = bundle / "Contents/Resources/Assets.car"
    package_bundles = sorted((bundle / "Contents/Resources").glob("*.bundle"))
    for package_bundle in package_bundles:
        inputs[f"resources/original/{package_bundle.name}"] = package_bundle
    record_inputs(inputs, captures, provenance)
    shutil.copyfile(bundle / "Contents/Resources/Assets.car", resources / "Assets.car")
    for package_bundle in package_bundles:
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
        inputs[f"sources/original/{source.relative_to(ROOT)}"] = source
    record_inputs(inputs, captures, provenance)
    for source in sources:
        destination = staged_sources / source.name
        shutil.copyfile(source, destination)
        app_sources.append(destination)
    inputs["sources/staged"] = staged_sources
    inputs["sources/Entry.swift"] = entry
    inputs["resources/staged"] = resources
    inputs["generated/Info.plist"] = app / "Contents/Info.plist"
    core = ROOT / "Packages/DevPilotCore/.build/out/Products/Debug"
    pet = ROOT / "Packages/DevPilotPetKit/.build/out/Products/Debug"
    cyaml = ROOT / "Packages/DevPilotCore/.build/checkouts/Yams/Sources/CYaml/include"
    for directory, libraries in ((core, ("DevPilotCore",)), (pet, ("DevPilotPetCore", "DevPilotPetUI"))):
        for library in libraries:
            inputs[f"libraries/{library}"] = directory / f"lib{library}.a"
        for module in sorted(directory.glob("*.swiftmodule")):
            if not module.name.endswith("Tests.swiftmodule"):
                inputs[f"modules/{module.name}"] = module
    inputs["modules/CYaml"] = cyaml
    dimensions = stage / "sizes.json"
    dimensions.write_text(json.dumps(sizes))
    inputs["generated/sizes.json"] = dimensions
    # Keep the generated input readable after the temporary staging directory is removed.
    provenance["generated"] = {"Entry.swift": entry.read_text(), "sizes": sizes}
    record_inputs(inputs, captures, provenance)
    provenance["inputs_recorded_utc"] = utc_now()
    save_provenance(captures, provenance)
    for name, command in (
        ("swift_version", ["xcrun", "swiftc", "--version"]),
        ("swift_path", ["xcrun", "--find", "swiftc"]),
        ("sdk_path", ["xcrun", "--show-sdk-path"]),
        ("xcode_version", ["xcodebuild", "-version"]),
    ):
        result = run_recorded(name, command, captures, provenance, capture_output=True, text=True)
        provenance["toolchain"][name] = result.stdout.strip()
    compiler = [
        "xcrun", "swiftc", "-D", "DEV_PILOT_UI_FIXTURES", "-swift-version", "6", "-strict-concurrency=complete",
        "-warnings-as-errors", "-parse-as-library", "-target",
        platform.machine() + "-apple-macos14.0",
        "-I", str(core), str(core / "libDevPilotCore.a"),
        "-I", str(pet), str(pet / "libDevPilotPetCore.a"), str(pet / "libDevPilotPetUI.a"),
        "-I", str(cyaml), "-Xcc", "-fmodule-map-file=" + str(cyaml / "module.modulemap"),
        *map(str, app_sources),
        str(entry), "-o", str(executable),
    ]
    run_recorded("compile", compiler, captures, provenance)
    run_recorded("codesign", ["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)],
                 captures, provenance)
    provenance["executable"] = file_record(executable)
    inputs["generated/executable"] = executable
    record_inputs(inputs, captures, provenance)
    provenance["capture_started_utc"] = utc_now()
    scratch = stage / "scratch"
    scratch.mkdir(mode=0o700)
    run_recorded("capture", [executable, dimensions, captures, scratch], captures, provenance, timeout=180)
    verify_inputs(inputs, provenance["inputs"])
    provenance["inputs_verified_utc"] = utc_now()
    save_provenance(captures, provenance)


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
    if not args.compare_only and not args.app:
        parser.error("--app is required to capture the compiled asset catalog")
    if not args.compare_only and captures.exists() and any(captures.iterdir()):
        parser.error("Use a fresh output directory for each capture run.")
    captures.mkdir(exist_ok=True)
    inputs = {"manifest": args.manifest, "verifier": Path(__file__)}
    provenance = {
        "schema_version": 1,
        "started_utc": utc_now(),
        "status": "in-progress",
        "visual_approval": "review-pending",
        "invocation": {"argv": [sys.executable, *sys.argv], "cwd": str(Path.cwd())},
        "platform": {"system": platform.platform(), "machine": platform.machine(),
                     "macos": platform.mac_ver()[0], "python": platform.python_version()},
        "groups": list(args.group or GROUPS),
        "inputs": {},
        "commands": [],
        "toolchain": {},
    }
    try:
        manifest = args.manifest
        if not args.compare_only:
            record_inputs(inputs, captures, provenance)
            manifest = output / "capture-manifest.csv"
            if args.manifest.resolve() != manifest.resolve():
                shutil.copyfile(args.manifest, manifest)
            inputs["manifest/captured"] = manifest
            record_inputs(inputs, captures, provenance)
            if provenance["inputs"]["manifest"]["sha256"] != provenance["inputs"]["manifest/captured"]["sha256"]:
                raise ValueError("The copied capture manifest differs from the original input.")
        with manifest.open(newline="") as stream:
            rows = list(csv.DictReader(stream))
        sizes = {
            row["id"]: {"width": int(row["width_px"]), "height": int(row["height_px"])}
            for row in rows
        }
        for supplements in SUPPLEMENTS.values():
            sizes.update({name: sizes[reference] for name, reference in supplements.items()})
        for supplements in SUPPLEMENT_SIZES.values():
            sizes.update(supplements)
        if args.compare_only:
            compare(args.design, output, rows)
            return
        for row in rows:
            inputs[f"design/{row['reference_png']}"] = args.design / row["reference_png"]
        record_inputs(inputs, captures, provenance)
        provenance["manifest_rows"] = rows
        with tempfile.TemporaryDirectory(prefix="devpilot-visual-") as raw:
            build_and_run(Path(raw), args.app, args.group or GROUPS, sizes, captures, provenance, inputs)
            results = compare(args.design, output, rows)
            fixture_report = captures / "fixture-failures.json"
            if not fixture_report.is_file():
                raise ValueError("The native capture did not write its fixture report.")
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
            provenance["validation"] = {"fixture_failures": failures, "missing_or_wrong_size": missing}
            if failures or missing:
                raise ValueError(json.dumps(provenance["validation"], ensure_ascii=False))
            verify_inputs(inputs, provenance["inputs"])
            provenance["inputs_verified_utc"] = utc_now()
            provenance["status"] = "capture-and-dimensions-verified"
    except BaseException as error:
        provenance["status"] = "failed"
        provenance["error"] = {"type": type(error).__name__, "message": str(error)}
        raise
    finally:
        if not args.compare_only:
            provenance["finished_utc"] = utc_now()
            provenance["outputs"] = input_records({
                name: output / name for name in
                ("actual", "reference", "comparison", "comparison.json", "capture-manifest.csv")
                if (output / name).exists()
            })
            save_provenance(captures, provenance)


if __name__ == "__main__":
    main()
