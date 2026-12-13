#!/usr/bin/env python3
"""Tests for devpilot-pet-emit.py and for the generated MacDevPilot pixel pet packs.

The suite is pure Python 3 standard library. It never touches the real
``~/Library/Application Support/MacDevPilot`` directory, never starts a network
connection and never modifies an agent configuration; every emitter test writes
into a throwaway temporary directory.

Run from the repository root:

    python3 -m unittest apps/mac-devpilot/scripts/test_devpilot_pet_emit.py -v
"""

from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib


SCRIPTS = Path(__file__).resolve().parent
APP_ROOT = SCRIPTS.parent
EMITTER = SCRIPTS / "devpilot-pet-emit.py"
GENERATOR = SCRIPTS / "generate-pet-packs.py"
PACK_ROOT = (
    APP_ROOT
    / "Packages"
    / "DevPilotPetKit"
    / "Sources"
    / "DevPilotPetCore"
    / "Resources"
    / "Pets"
)
FIXTURE_ROOT = (
    APP_ROOT / "Packages" / "DevPilotPetKit" / "Tests" / "DevPilotPetKitTests" / "Fixtures"
)

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
MAX_BYTES = 65_536

BUILTIN_PACKS = [
    "devpilot.pip.aloha",
    "devpilot.pip.hoodie",
    "devpilot.pip.astro",
    "devpilot.nyan.bit",
]
COMPAT_PACK = "devpilot.compat.8x9"
EXPECTED_STATES = {
    "idle",
    "working",
    "needsApproval",
    "errorUnhealthy",
    "secretBlocked",
    "breakWarning",
    "celebrating",
    "sleeping",
    "edgePeek",
}
COMPAT_STATES = {"idle", "running", "waiting", "failed", "success", "sleeping"}
EXPECTED_FRAMES = {
    "idle": [0, 1, 2, 3],
    "working": [4, 5, 6, 7],
    "needsApproval": [8, 9, 10, 11],
    "errorUnhealthy": [12, 13, 14, 15],
    "secretBlocked": [16, 17, 18, 19],
    "breakWarning": [20, 21, 22, 23],
    "celebrating": [24, 25, 26, 27],
    "sleeping": [28],
    "edgePeek": [32, 33, 34, 35],
}


def _load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


emitter = _load_module("devpilot_pet_emit", EMITTER)
generator = _load_module("devpilot_generate_pet_packs", GENERATOR)


# --------------------------------------------------------------------------------------
# Minimal PNG reader used by the pack tests
# --------------------------------------------------------------------------------------


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png(data: bytes):
    """Decode an 8-bit RGBA PNG and return ``(width, height, rows, chunk_types)``."""
    if data[:8] != PNG_SIGNATURE:
        raise AssertionError("not a PNG file")
    offset = 8
    width = height = 0
    chunk_types = []
    compressed = bytearray()
    while offset < len(data):
        length = int.from_bytes(data[offset : offset + 4], "big")
        tag = data[offset + 4 : offset + 8]
        payload = data[offset + 8 : offset + 8 + length]
        crc = int.from_bytes(data[offset + 8 + length : offset + 12 + length], "big")
        if zlib.crc32(tag + payload) & 0xFFFFFFFF != crc:
            raise AssertionError(f"bad CRC for chunk {tag!r}")
        chunk_types.append(tag.decode("ascii"))
        if tag == b"IHDR":
            width, height, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", payload)
            if (depth, color, interlace) != (8, 6, 0):
                raise AssertionError("expected a non-interlaced 8-bit RGBA PNG")
        elif tag == b"IDAT":
            compressed += payload
        offset += 12 + length
    raw = zlib.decompress(bytes(compressed))
    stride = width * 4
    rows = []
    previous = bytearray(stride)
    position = 0
    for _ in range(height):
        filter_type = raw[position]
        position += 1
        line = bytearray(raw[position : position + stride])
        position += stride
        for index in range(stride):
            left = line[index - 4] if index >= 4 else 0
            up = previous[index]
            upper_left = previous[index - 4] if index >= 4 else 0
            value = line[index]
            if filter_type == 1:
                value += left
            elif filter_type == 2:
                value += up
            elif filter_type == 3:
                value += (left + up) // 2
            elif filter_type == 4:
                value += _paeth(left, up, upper_left)
            line[index] = value & 0xFF
        rows.append(bytes(line))
        previous = line
    return width, height, rows, chunk_types


def alpha_pixels(rows):
    """Return the number of pixels with a non-zero alpha per row."""
    return [sum(1 for index in range(3, len(row), 4) if row[index]) for row in rows]


# --------------------------------------------------------------------------------------
# Emitter tests
# --------------------------------------------------------------------------------------


class EmitterCommandTests(unittest.TestCase):
    """Exercise the emitter CLI end to end in a throwaway directory."""

    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="devpilot-pet-emit-")
        self.root = Path(self.temporary.name)
        self.target = self.root / "status" / "radar.v1.json"

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def emit(self, *arguments):
        """Run the emitter and return the completed process."""
        return subprocess.run(
            [sys.executable, str(EMITTER), "--path", str(self.target), *arguments],
            capture_output=True,
            text=True,
            check=False,
        )

    def payload(self):
        """Return the currently published payload."""
        return json.loads(self.target.read_text(encoding="utf-8"))

    def test_writes_valid_snapshot(self) -> None:
        result = self.emit("--agent", "codex", "--task", "task_1", "--state", "working")
        self.assertEqual(result.returncode, 0, result.stderr)
        payload = self.payload()
        self.assertEqual(payload["schemaVersion"], 1)
        self.assertEqual(payload["ttlSeconds"], 120)
        self.assertEqual(payload["agents"], [{"id": "task_1", "kind": "codex", "state": "working"}])
        self.assertEqual(
            payload["totals"],
            {"working": 1, "waitingOnHuman": 0, "succeeded": 0, "failed": 0},
        )
        self.assertIsInstance(payload["updatedAtUnix"], float)

    def test_every_state_is_accepted(self) -> None:
        for index, state in enumerate(
            ["idle", "working", "waitingOnHuman", "succeeded", "failed"]
        ):
            result = self.emit("--agent", "claude", "--task", f"t{index}", "--state", state)
            self.assertEqual(result.returncode, 0, result.stderr)
        payload = self.payload()
        self.assertEqual(len(payload["agents"]), 5)
        self.assertEqual(payload["totals"]["working"], 1)
        self.assertEqual(payload["totals"]["waitingOnHuman"], 1)
        self.assertEqual(payload["totals"]["succeeded"], 1)
        self.assertEqual(payload["totals"]["failed"], 1)

    def test_totals_follow_the_agents(self) -> None:
        self.emit("--agent", "codex", "--task", "a", "--state", "working")
        self.emit("--agent", "orca", "--task", "b", "--state", "waitingOnHuman")
        self.emit("--agent", "gemini", "--task", "c", "--state", "succeeded")
        payload = self.payload()
        self.assertEqual(payload["totals"]["working"], 1)
        self.assertEqual(payload["totals"]["waitingOnHuman"], 1)
        self.assertEqual(payload["totals"]["succeeded"], 1)
        self.assertEqual(payload["totals"]["failed"], 0)

    def test_aggregate_overrides(self) -> None:
        result = self.emit(
            "--agent",
            "codex",
            "--state",
            "working",
            "--working",
            "4",
            "--waiting",
            "2",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        totals = self.payload()["totals"]
        self.assertEqual(totals["working"], 4)
        self.assertEqual(totals["waitingOnHuman"], 2)
        self.assertEqual(totals["failed"], 0)

    def test_clear_publishes_an_empty_snapshot(self) -> None:
        self.emit("--agent", "codex", "--task", "a", "--state", "working")
        result = self.emit("--clear")
        self.assertEqual(result.returncode, 0, result.stderr)
        payload = self.payload()
        self.assertEqual(payload["agents"], [])
        self.assertEqual(
            payload["totals"],
            {"working": 0, "waitingOnHuman": 0, "succeeded": 0, "failed": 0},
        )

    def test_invalid_agent_is_rejected(self) -> None:
        result = self.emit("--agent", "Bad Agent!", "--state", "working")
        self.assertEqual(result.returncode, 64)
        self.assertFalse(self.target.exists())

    def test_invalid_state_is_rejected(self) -> None:
        result = self.emit("--agent", "codex", "--state", "exploding")
        self.assertEqual(result.returncode, 64)
        self.assertFalse(self.target.exists())

    def test_invalid_task_is_rejected(self) -> None:
        result = self.emit("--agent", "codex", "--task", "bad task id", "--state", "working")
        self.assertEqual(result.returncode, 64)
        self.assertFalse(self.target.exists())

    def test_missing_state_is_rejected(self) -> None:
        result = self.emit("--agent", "codex")
        self.assertEqual(result.returncode, 64)

    def test_ttl_is_clamped(self) -> None:
        self.emit("--agent", "codex", "--state", "idle", "--ttl", "9999")
        self.assertEqual(self.payload()["ttlSeconds"], 600)
        self.emit("--agent", "codex", "--state", "idle", "--ttl", "0")
        self.assertEqual(self.payload()["ttlSeconds"], 1)

    def test_directory_and_file_permissions(self) -> None:
        self.emit("--agent", "codex", "--state", "working")
        self.assertEqual(self.target.parent.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.target.stat().st_mode & 0o777, 0o600)

    def test_symlinked_target_is_refused(self) -> None:
        self.target.parent.mkdir(parents=True, exist_ok=True)
        original = self.root / "original.json"
        original.write_text("{}", encoding="utf-8")
        self.target.symlink_to(original)
        result = self.emit("--agent", "codex", "--state", "working")
        self.assertEqual(result.returncode, 65)
        self.assertTrue(self.target.is_symlink())
        self.assertEqual(original.read_text(encoding="utf-8"), "{}")

    def test_symlinked_parent_is_refused(self) -> None:
        real = self.root / "real"
        real.mkdir()
        link = self.root / "link"
        link.symlink_to(real)
        result = subprocess.run(
            [
                sys.executable,
                str(EMITTER),
                "--path",
                str(link / "radar.v1.json"),
                "--agent",
                "codex",
                "--state",
                "working",
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 65)
        self.assertFalse((real / "radar.v1.json").exists())

    def test_replacement_is_atomic_and_leaves_no_temporary_files(self) -> None:
        self.emit("--agent", "codex", "--task", "a", "--state", "working")
        self.emit("--agent", "codex", "--task", "a", "--state", "failed")
        payload = self.payload()
        self.assertEqual(len(payload["agents"]), 1)
        self.assertEqual(payload["agents"][0]["state"], "failed")
        leftovers = [item.name for item in self.target.parent.iterdir() if item.name != "radar.v1.json"]
        self.assertEqual(leftovers, [])

    def test_payload_never_exceeds_the_byte_ceiling(self) -> None:
        self.emit("--agent", "codex", "--task", "a", "--state", "working")
        self.assertLessEqual(self.target.stat().st_size, MAX_BYTES)
        oversized = {
            "schemaVersion": 1,
            "updatedAtUnix": 0.0,
            "ttlSeconds": 120,
            "agents": [],
            "totals": {"working": 0, "waitingOnHuman": 0, "succeeded": 0, "failed": 0},
            "padding": "x" * MAX_BYTES,
        }
        with self.assertRaises(emitter.Refusal):
            emitter.encode_payload(oversized)

    def test_default_path_lives_in_application_support(self) -> None:
        self.assertEqual(
            emitter.default_path(),
            Path.home() / "Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json",
        )

    def test_stale_snapshot_entries_are_dropped(self) -> None:
        self.emit("--agent", "codex", "--task", "a", "--state", "working")
        payload = self.payload()
        payload["updatedAtUnix"] = 0.0
        self.target.write_text(json.dumps(payload), encoding="utf-8")
        result = self.emit("--agent", "codex", "--task", "b", "--state", "idle")
        self.assertEqual(result.returncode, 0, result.stderr)
        agents = self.payload()["agents"]
        self.assertEqual(len(agents), 1)
        self.assertEqual(agents[0]["id"], "b")

    def test_stored_short_ttl_prevents_resurrection(self) -> None:
        self.emit("--agent", "codex", "--task", "old", "--state", "working", "--ttl", "1")
        payload = self.payload()
        payload["updatedAtUnix"] = payload["updatedAtUnix"] - 10.0
        payload["ttlSeconds"] = 1
        self.target.write_text(json.dumps(payload), encoding="utf-8")
        result = self.emit("--agent", "claude", "--task", "fresh", "--state", "working", "--ttl", "120")
        self.assertEqual(result.returncode, 0, result.stderr)
        agents = self.payload()["agents"]
        self.assertEqual([entry["id"] for entry in agents], ["fresh"])


# --------------------------------------------------------------------------------------
# Pet pack tests
# --------------------------------------------------------------------------------------


class PetPackTests(unittest.TestCase):
    """Verify every generated pack against the PetPack v1 contract."""

    def pack_directories(self):
        """Return every pack directory that must exist."""
        directories = [(name, PACK_ROOT / f"{name}.petpack") for name in BUILTIN_PACKS]
        directories.append((COMPAT_PACK, FIXTURE_ROOT / "compat-8x9.petpack"))
        return directories

    def test_every_pack_exists_with_four_files(self) -> None:
        for name, directory in self.pack_directories():
            with self.subTest(pack=name):
                self.assertTrue(directory.is_dir(), f"missing pack directory {directory}")
                for filename in ("pet.json", "sprites.png", "preview.png", "LICENSE"):
                    self.assertTrue((directory / filename).is_file(), f"missing {filename}")

    def test_manifest_matches_the_schema(self) -> None:
        for name, directory in self.pack_directories():
            with self.subTest(pack=name):
                manifest = json.loads((directory / "pet.json").read_text(encoding="utf-8"))
                self.assertEqual(manifest["schemaVersion"], 1)
                self.assertEqual(manifest["id"], name)
                self.assertIsInstance(manifest["displayName"], str)
                self.assertTrue(manifest["displayName"])
                self.assertEqual(manifest["author"], "MacDevPilot")
                self.assertEqual(manifest["license"], "MIT")
                self.assertEqual(set(manifest["sourceSize"]), {"width", "height"})
                self.assertGreaterEqual(manifest["sourceSize"]["width"], 1)
                self.assertGreaterEqual(manifest["sourceSize"]["height"], 1)
                self.assertGreaterEqual(manifest["defaultScale"], 1)
                self.assertEqual(manifest["spritesheet"]["file"], "sprites.png")
                expected_states = COMPAT_STATES if name == COMPAT_PACK else EXPECTED_STATES
                self.assertEqual(set(manifest["states"]), expected_states)
                total_frames = manifest["spritesheet"]["columns"] * manifest["spritesheet"]["rows"]
                for state, definition in manifest["states"].items():
                    self.assertIn("frames", definition)
                    self.assertIn("fps", definition)
                    self.assertGreaterEqual(definition["fps"], 0)
                    self.assertTrue(definition["frames"], f"state {state} has no frames")
                    for frame in definition["frames"]:
                        self.assertGreaterEqual(frame, 0)
                        self.assertLess(frame, total_frames)

    def test_builtin_frame_indices_match_the_plan(self) -> None:
        for name in BUILTIN_PACKS:
            with self.subTest(pack=name):
                manifest = json.loads(
                    (PACK_ROOT / f"{name}.petpack" / "pet.json").read_text(encoding="utf-8")
                )
                self.assertEqual(manifest["spritesheet"], {"file": "sprites.png", "columns": 4, "rows": 9})
                self.assertEqual(manifest["sourceSize"], {"width": 32, "height": 32})
                self.assertEqual(manifest["defaultScale"], 3)
                for state, frames in EXPECTED_FRAMES.items():
                    self.assertEqual(manifest["states"][state]["frames"], frames, state)

    def test_compatibility_pack_uses_the_open_alias_states(self) -> None:
        manifest = json.loads(
            (FIXTURE_ROOT / "compat-8x9.petpack" / "pet.json").read_text(encoding="utf-8")
        )
        self.assertEqual(manifest["sourceSize"], {"width": 8, "height": 9})
        self.assertEqual(manifest["spritesheet"], {"file": "sprites.png", "columns": 4, "rows": 6})
        self.assertEqual(
            set(manifest["states"]), {"idle", "running", "waiting", "failed", "success", "sleeping"}
        )

    def test_png_files_only_contain_ihdr_idat_and_iend(self) -> None:
        for name, directory in self.pack_directories():
            for filename in ("sprites.png", "preview.png"):
                with self.subTest(pack=name, file=filename):
                    data = (directory / filename).read_bytes()
                    self.assertEqual(data[:8], PNG_SIGNATURE)
                    _, _, _, chunk_types = decode_png(data)
                    self.assertEqual(chunk_types, ["IHDR", "IDAT", "IEND"])
                    for forbidden in ("tEXt", "iTXt", "zTXt", "eXIf", "tIME", "pHYs"):
                        self.assertNotIn(forbidden, chunk_types)

    def test_spritesheet_dimensions_match_the_manifest(self) -> None:
        for name, directory in self.pack_directories():
            with self.subTest(pack=name):
                manifest = json.loads((directory / "pet.json").read_text(encoding="utf-8"))
                width, height, _, _ = decode_png((directory / "sprites.png").read_bytes())
                self.assertEqual(
                    width,
                    manifest["spritesheet"]["columns"] * manifest["sourceSize"]["width"],
                )
                self.assertEqual(
                    height,
                    manifest["spritesheet"]["rows"] * manifest["sourceSize"]["height"],
                )

    def test_preview_is_the_first_frame(self) -> None:
        for name, directory in self.pack_directories():
            with self.subTest(pack=name):
                manifest = json.loads((directory / "pet.json").read_text(encoding="utf-8"))
                cell_width = manifest["sourceSize"]["width"]
                cell_height = manifest["sourceSize"]["height"]
                sheet_width, _, sheet_rows, _ = decode_png((directory / "sprites.png").read_bytes())
                preview_width, preview_height, preview_rows, _ = decode_png(
                    (directory / "preview.png").read_bytes()
                )
                self.assertEqual((preview_width, preview_height), (cell_width, cell_height))
                first_row = sheet_rows[0][: cell_width * 4]
                self.assertEqual(preview_rows[0], first_row)

    def test_every_frame_row_is_rendered(self) -> None:
        for name, directory in self.pack_directories():
            with self.subTest(pack=name):
                manifest = json.loads((directory / "pet.json").read_text(encoding="utf-8"))
                cell_width = manifest["sourceSize"]["width"]
                cell_height = manifest["sourceSize"]["height"]
                columns = manifest["spritesheet"]["columns"]
                rows = manifest["spritesheet"]["rows"]
                _, _, sheet_rows, _ = decode_png((directory / "sprites.png").read_bytes())
                counts = alpha_pixels(sheet_rows)
                for row in range(rows):
                    band = counts[row * cell_height : (row + 1) * cell_height]
                    self.assertGreater(sum(band), 0, f"row {row} of {name} is blank")
                for index in range(columns * rows):
                    left = (index % columns) * cell_width * 4
                    top = (index // columns) * cell_height
                    window = []
                    for row in sheet_rows[top : top + cell_height]:
                        window.extend(row[left : left + cell_width * 4][3::4])
                    self.assertGreater(sum(1 for value in window if value), 0, f"frame {index} blank")

    def test_committed_assets_match_the_generator(self) -> None:
        self.assertEqual(generator.generate(check_only=True), 0)


if __name__ == "__main__":
    unittest.main()
