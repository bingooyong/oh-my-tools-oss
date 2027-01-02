#!/usr/bin/env python3
"""Exercise the production voice pipeline without a microphone or audio output."""
import argparse
import platform
import subprocess
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--synthesize", action="store_true", help="Also synthesize in memory with an installed Apple Mandarin voice.")
    parser.add_argument("--whisper", action="store_true", help="Run the installed offline Kokoro and Whisper packs using synthetic Mandarin.")
    parser.add_argument("--qwen", action="store_true", help="Render two local Qwen replies through the offline player and lip timeline.")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    source = (root / "Apps/MacDevPilot/CompanionDuplexVoice.swift").read_text()
    probes = ["CompanionVoiceHarness"]
    if args.synthesize:
        probes.append("CompanionSynthesisProbe")
    if args.whisper:
        probes.append("CompanionWhisperProbe")
    if args.qwen:
        probes.append("CompanionQwenProbe")
    with tempfile.TemporaryDirectory(prefix="companion-voice-") as work:
        for name in probes:
            # Compile the fixture alongside file-private types without exposing production internals.
            swift = Path(work) / f"{name}.swift"
            swift.write_text(source + "\n" + (root / "Tests" / swift.name).read_text())
            output = swift.with_suffix("")
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                "-warnings-as-errors", "-parse-as-library", "-target", f"{platform.machine()}-apple-macos14.0",
                swift, "-o", output,
            ], check=True, timeout=120)
            fixtures = []
            if name == "CompanionWhisperProbe":
                folder = Path.home() / "Library/Application Support/MacDevPilot/Voice/Kokoro-v1"
                for index, phrase in enumerate(("你好", "现在几点了", "小智小智")):
                    fixture = Path(work) / f"turn-{index}.pcm"
                    with fixture.open("wb") as stream:
                        subprocess.run([folder / "bin/python", "-I", "-B", folder / "speak.py", "3", "0.97"],
                                       input=phrase.encode(), stdout=stream, timeout=30, check=True)
                    fixtures.append(fixture)
            subprocess.run([output, *fixtures], check=True, timeout=150 if name == "CompanionQwenProbe" else 80)


if __name__ == "__main__":
    main()
