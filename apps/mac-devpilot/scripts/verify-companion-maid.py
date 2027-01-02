#!/usr/bin/env python3
"""Render and read back a local Mandarin TTS clip using the production SceneKit and lip pipeline."""
import argparse
import datetime
import hashlib
import json
import platform
import subprocess
import sys
import tempfile
from pathlib import Path


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    root = Path(__file__).resolve().parents[1]
    app = root / "Apps/MacDevPilot"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, help="Fresh evidence directory (default: temporary).")
    parser.add_argument("--portrait", type=Path, default=app / "Assets.xcassets/Xingli.imageset/Xingli.png",
                        help="Override with a rendered Xingli asset extracted from a bundle.")
    args = parser.parse_args()
    output = args.output_dir or Path(tempfile.mkdtemp(prefix="companion-maid-"))
    output.mkdir(parents=True, exist_ok=True)
    names = ["Xingli.mov", "timeline.csv", "closed.png", "open.png", "round.png", "spread.png", "stopped.png",
             "left.png", "right.png", "reset.png"]
    if any((output / name).exists() for name in names + ["receipt.json", "run.log"]):
        parser.error("Choose a fresh output directory to preserve previous evidence.")
    voice = app / "CompanionDuplexVoice.swift"
    view = app / "CompanionMaidView.swift"
    studio = app / "CompanionStudio.swift"
    probe = root / "Tests/CompanionMaidMovie.swift"
    inputs = [voice, view, studio, probe, Path(__file__), args.portrait]
    hashes = {str(path): digest(path) for path in inputs}
    report = dict(startedUTC=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                  platform=platform.platform(), command=sys.argv, inputs=hashes, exitCode=1,
                  scope="Offline synthesis, SceneKit rendering, movie timestamps and exact PCM readback",
                  swift=subprocess.check_output(["xcrun", "swiftc", "--version"], text=True).strip())
    print(output, flush=True)
    try:
        with tempfile.TemporaryDirectory(prefix="maid-swift-") as work:
            source = Path(work) / "Movie.swift"
            source.write_text(voice.read_text() + "\n" + probe.read_text())
            executable = source.with_suffix("")
            command = ["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                       "-warnings-as-errors", "-parse-as-library", "-target", f"{platform.machine()}-apple-macos14.0",
                       str(source), str(view), str(studio), "-o", str(executable)]
            report["compile"] = command
            subprocess.run(command, check=True, timeout=120)
            result = subprocess.run([executable, output, args.portrait], timeout=120, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            (output / "run.log").write_text(result.stdout)
            print(result.stdout, end="")
            result.check_returncode()
            if hashes != {str(path): digest(path) for path in inputs}:
                raise RuntimeError("Inputs changed during verification. Rerun with stable sources.")
            report["outputs"] = {name: digest(output / name) for name in names}
            report["exitCode"] = 0
    finally:
        (output / "receipt.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
