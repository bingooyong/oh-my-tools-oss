#!/usr/bin/env python3
"""Generate the four built-in MacDevPilot pixel pet packs and the 8x9 compatibility fixture.

The generator is pure Python 3 standard library: no NumPy, no Pillow, no third-party
packages. Every sprite sheet is encoded by hand and contains exactly three PNG chunks
-- ``IHDR``, ``IDAT`` and ``IEND`` -- so the assets satisfy the byte-strict
``PetPackValidator`` and ``ClipboardImageSanitizer`` rules (no ``tEXt``/``iTXt``/
``zTXt``/``eXIf``/``tIME`` payload ever reaches disk).

All artwork is 100% original: a chunky outlined mascot named Pip plus a minimalist
pixel cat. No third-party sprite bytes, names or trademarks are copied.

Usage:
    python3 apps/mac-devpilot/scripts/generate-pet-packs.py
    python3 apps/mac-devpilot/scripts/generate-pet-packs.py --check
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import struct
import sys
import zlib


# --------------------------------------------------------------------------------------
# Constants
# --------------------------------------------------------------------------------------

OUTLINE = (0x12, 0x13, 0x1A, 0xFF)
CLEAR = (0, 0, 0, 0)
TRANSPARENT = (0, 0, 0, 0)

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"

CELL = 32
COLUMNS = 4
ROWS = 9

APP_ROOT = Path(__file__).resolve().parents[1]
PACK_ROOT = APP_ROOT / "Packages" / "DevPilotPetKit" / "Sources" / "DevPilotPetCore" / "Resources" / "Pets"
FIXTURE_ROOT = APP_ROOT / "Packages" / "DevPilotPetKit" / "Tests" / "DevPilotPetKitTests" / "Fixtures"

LICENSE_TEXT = """MIT License

Copyright (c) 2026 MacDevPilot

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""


# --------------------------------------------------------------------------------------
# Tiny RGBA canvas
# --------------------------------------------------------------------------------------


class Canvas:
    """A minimal RGBA pixel buffer with only the primitives the pixel art needs."""

    __slots__ = ("width", "height", "pixels")

    def __init__(self, width: int, height: int, fill=TRANSPARENT) -> None:
        self.width = width
        self.height = height
        self.pixels = [[fill] * width for _ in range(height)]

    def clone(self) -> "Canvas":
        copy = Canvas(self.width, self.height)
        copy.pixels = [row[:] for row in self.pixels]
        return copy

    def set(self, x: int, y: int, color) -> None:
        if 0 <= x < self.width and 0 <= y < self.height and color is not None:
            self.pixels[y][x] = color

    def get(self, x: int, y: int):
        if 0 <= x < self.width and 0 <= y < self.height:
            return self.pixels[y][x]
        return TRANSPARENT

    def rect(self, x0: int, y0: int, x1: int, y1: int, color) -> None:
        """Fill an inclusive rectangle."""
        for y in range(min(y0, y1), max(y0, y1) + 1):
            for x in range(min(x0, x1), max(x0, x1) + 1):
                self.set(x, y, color)

    def hline(self, x0: int, x1: int, y: int, color) -> None:
        self.rect(x0, y, x1, y, color)

    def vline(self, x: int, y0: int, y1: int, color) -> None:
        self.rect(x, y0, x, y1, color)

    def blit(self, other: "Canvas", ox: int, oy: int) -> None:
        """Copy every opaque pixel of ``other`` onto this canvas at ``(ox, oy)``."""
        for y in range(other.height):
            for x in range(other.width):
                color = other.pixels[y][x]
                if color[3] != 0:
                    self.set(ox + x, oy + y, color)

    def outline(self, color=OUTLINE) -> None:
        """Draw a 1px dark contour around every opaque region (classic chunky pixel look).

        The contour is computed from the pre-outline snapshot so it never grows by more
        than a single pixel, and interior detail (eyes, pockets, badges) stays crisp
        because it is surrounded by opaque pixels.
        """
        snapshot = [row[:] for row in self.pixels]
        for y in range(self.height):
            for x in range(self.width):
                if snapshot[y][x][3] != 0:
                    continue
                neighbors = (
                    snapshot[y - 1][x][3] if y > 0 else 0,
                    snapshot[y + 1][x][3] if y + 1 < self.height else 0,
                    snapshot[y][x - 1][3] if x > 0 else 0,
                    snapshot[y][x + 1][3] if x + 1 < self.width else 0,
                )
                if any(neighbors):
                    self.pixels[y][x] = color

    def has_opaque(self) -> bool:
        for row in self.pixels:
            for color in row:
                if color[3] != 0:
                    return True
        return False

    def opaque_pixels(self) -> int:
        return sum(1 for row in self.pixels for color in row if color[3] != 0)


def block(canvas: Canvas, x0: int, y0: int, x1: int, y1: int, color, corner: int = 0) -> None:
    """Fill a chamfered (octagonal) block -- the 2.5D silhouette building block."""
    for y in range(min(y0, y1), max(y0, y1) + 1):
        for x in range(min(x0, x1), max(x0, x1) + 1):
            dx = min(x - min(x0, x1), max(x0, x1) - x)
            dy = min(y - min(y0, y1), max(y0, y1) - y)
            if dx < corner and dy < corner and (corner - dx) + (corner - dy) > corner:
                continue
            canvas.set(x, y, color)


def mirror_rect(rect_tuple):
    """Mirror a rectangle horizontally inside a 32px wide cell."""
    x0, y0, x1, y1 = rect_tuple
    return (CELL - 1 - x1, y0, CELL - 1 - x0, y1)


def outlined_block(canvas: Canvas, x0: int, y0: int, x1: int, y1: int, color, corner: int = 0) -> None:
    """Fill a chamfered block with a 1px dark contour so parts stay readable."""
    block(canvas, x0 - 1, y0 - 1, x1 + 1, y1 + 1, OUTLINE, corner=corner)
    block(canvas, x0, y0, x1, y1, color, corner=corner)


# --------------------------------------------------------------------------------------
# PNG encoding (IHDR / IDAT / IEND only)
# --------------------------------------------------------------------------------------


def _png_chunk(tag: bytes, payload: bytes) -> bytes:
    return (
        struct.pack(">I", len(payload))
        + tag
        + payload
        + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
    )


def encode_png(canvas: Canvas) -> bytes:
    """Encode an RGBA canvas as a PNG that contains no metadata chunks at all."""
    raw = bytearray()
    for y in range(canvas.height):
        raw.append(0)  # filter type 0 (None)
        for x in range(canvas.width):
            raw.extend(canvas.pixels[y][x])
    header = struct.pack(">IIBBBBB", canvas.width, canvas.height, 8, 6, 0, 0, 0)
    return b"".join(
        [
            PNG_SIGNATURE,
            _png_chunk(b"IHDR", header),
            _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9)),
            _png_chunk(b"IEND", b""),
        ]
    )


def write_png(path: Path, canvas: Canvas) -> int:
    data = encode_png(canvas)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return len(data)


def compose_sheet(
    frames,
    columns: int = COLUMNS,
    rows: int = ROWS,
    cell_width: int = CELL,
    cell_height: int = CELL,
) -> Canvas:
    """Lay frames out in row-major order into a single spritesheet."""
    sheet = Canvas(columns * cell_width, rows * cell_height)
    for index, frame in enumerate(frames):
        column = index % columns
        row = index // columns
        sheet.blit(frame, column * cell_width, row * cell_height)
    return sheet


# --------------------------------------------------------------------------------------
# Palettes
# --------------------------------------------------------------------------------------

PIP_SKIN = {
    "base": (0xF6, 0xA4, 0x3C, 0xFF),
    "hi": (0xFF, 0xC9, 0x6B, 0xFF),
    "lo": (0xD3, 0x76, 0x27, 0xFF),
    "blush": (0xF2, 0x8B, 0x7A, 0xFF),
}

ALOHA = {
    "skin": PIP_SKIN,
    "shirt": (0xF2, 0x6D, 0x8E, 0xFF),
    "shirt_hi": (0xFF, 0x92, 0xAB, 0xFF),
    "shirt_lo": (0xC9, 0x47, 0x6B, 0xFF),
    "tee": (0xFF, 0xF6, 0xF2, 0xFF),
    "leaf": (0x3F, 0xA3, 0x4D, 0xFF),
    "leaf_lo": (0x2C, 0x74, 0x38, 0xFF),
    "denim": (0x3B, 0x5B, 0x8F, 0xFF),
    "denim_lo": (0x2C, 0x45, 0x6E, 0xFF),
    "shoe": (0xFF, 0x6B, 0x4A, 0xFF),
    "shoe_lo": (0xD1, 0x4C, 0x30, 0xFF),
    "accent": (0x38, 0xD6, 0xE0, 0xFF),
}

HOODIE = {
    "skin": PIP_SKIN,
    "hood": (0x4A, 0x6F, 0xA5, 0xFF),
    "hood_hi": (0x6C, 0x92, 0xC6, 0xFF),
    "hood_lo": (0x35, 0x50, 0x7A, 0xFF),
    "string": (0xE8, 0xF1, 0xFF, 0xFF),
    "accent": (0x38, 0xD6, 0xE0, 0xFF),
    "accent_hi": (0xA8, 0xF4, 0xFA, 0xFF),
    "pants": (0x39, 0x42, 0x57, 0xFF),
    "pants_lo": (0x2A, 0x31, 0x41, 0xFF),
    "shoe": (0x2F, 0x3B, 0x52, 0xFF),
    "shoe_lo": (0x1F, 0x27, 0x38, 0xFF),
}

ASTRO = {
    "skin": PIP_SKIN,
    "helmet": (0xEE, 0xF3, 0xF9, 0xFF),
    "helmet_hi": (0xFF, 0xFF, 0xFF, 0xFF),
    "helmet_lo": (0xBE, 0xC8, 0xD8, 0xFF),
    "visor": (0x1B, 0x22, 0x33, 0xFF),
    "visor_hi": (0x2E, 0x3B, 0x55, 0xFF),
    "glow": (0x58, 0xF0, 0xFF, 0xFF),
    "glow_hi": (0xC8, 0xFA, 0xFF, 0xFF),
    "suit": (0xF5, 0xF7, 0xFB, 0xFF),
    "suit_lo": (0xD3, 0xDA, 0xE6, 0xFF),
    "orange": (0xFF, 0x8A, 0x3D, 0xFF),
    "orange_lo": (0xD1, 0x66, 0x22, 0xFF),
    "panel": (0x2B, 0x33, 0x45, 0xFF),
    "panel_hi": (0x51, 0x5E, 0x76, 0xFF),
}

CAT = {
    "fur": (0xFD, 0xFB, 0xF7, 0xFF),
    "fur_lo": (0xE6, 0xDD, 0xCE, 0xFF),
    "cream": (0xF8, 0xEC, 0xDA, 0xFF),
    "ear": (0xFF, 0x9D, 0xB4, 0xFF),
    "eye": (0x2A, 0x2F, 0x3D, 0xFF),
    "glint": (0xFF, 0xFF, 0xFF, 0xFF),
    "nose": (0xFF, 0x8F, 0xA8, 0xFF),
    "collar": (0xFF, 0x5C, 0x7A, 0xFF),
    "collar_lo": (0xD1, 0x3C, 0x57, 0xFF),
    "bell": (0xFF, 0xD2, 0x4A, 0xFF),
    "bell_lo": (0xD1, 0xA0, 0x1E, 0xFF),
}

# Left arm poses: (sleeve rectangle, hand rectangle) in cell coordinates.
ARMS = {
    "down": ((7, 18, 9, 24), (7, 25, 9, 26)),
    "down_out": ((6, 18, 9, 24), (6, 25, 9, 26)),
    "type_up": ((7, 18, 9, 23), (9, 22, 12, 24)),
    "type_low": ((7, 18, 9, 24), (9, 25, 12, 27)),
    "wave_high": ((4, 12, 7, 19), (3, 8, 6, 12)),
    "wave_mid": ((4, 14, 7, 19), (3, 11, 6, 15)),
    "wave_low": ((4, 16, 7, 19), (4, 13, 7, 17)),
    "stretch": ((3, 11, 7, 18), (2, 7, 6, 11)),
    "front": ((7, 18, 9, 24), (9, 20, 12, 22)),
    "cheer": ((6, 16, 9, 22), (5, 13, 8, 16)),
}


def draw_arm(canvas: Canvas, sleeve, hand, pose: str, left: bool) -> None:
    """Draw one arm, mirroring the left-arm definition for the right side."""
    sleeve_rect, hand_rect = ARMS[pose]
    if not left:
        sleeve_rect = mirror_rect(sleeve_rect)
        hand_rect = mirror_rect(hand_rect)
    outlined_block(canvas, *sleeve_rect, sleeve, corner=1)
    outlined_block(canvas, *hand_rect, hand, corner=1)


# --------------------------------------------------------------------------------------
# Pip -- the MacDevPilot mascot
# --------------------------------------------------------------------------------------


def draw_pip_head(canvas: Canvas, pal) -> None:
    """Draw Pip's chunky 2.5D head with a chamfered silhouette and soft shading."""
    skin = pal["skin"]
    outlined_block(canvas, 8, 4, 23, 17, skin["base"], corner=2)
    canvas.rect(9, 5, 22, 7, skin["hi"])
    canvas.rect(10, 16, 21, 17, skin["lo"])


def draw_pip_face(canvas: Canvas, pal, eyes: str = "open", brow: str = "calm", mouth: str = "smile") -> None:
    """Draw the eyes, eyebrows and mouth of Pip."""
    skin = pal["skin"]
    eye_dark = (0x1B, 0x1D, 0x28, 0xFF)
    eye_white = (0xFF, 0xFD, 0xF8, 0xFF)

    def eye(cx: int, kind: str) -> None:
        if kind in ("open", "glow", "glow_wide"):
            box = (cx - 1, 9, cx + 1, 11)
            if kind == "glow_wide":
                box = (cx - 2, 8, cx + 2, 12)
            canvas.rect(box[0] - 1, box[1] - 1, box[2] + 1, box[3] + 1, eye_dark)
            if kind.startswith("glow"):
                canvas.rect(*box, pal.get("glow", eye_white))
                canvas.rect(cx - 1, 10, cx, 11, pal.get("glow_hi", eye_white))
            else:
                canvas.rect(*box, eye_white)
                canvas.rect(cx - 1, 10, cx + 1, 11, eye_dark)
                canvas.rect(cx - 1, 10, cx - 1, 10, eye_white)
        elif kind == "blink":
            canvas.rect(cx - 1, 10, cx + 1, 10, eye_dark)
            canvas.rect(cx - 2, 11, cx - 1, 11, eye_dark)
            canvas.rect(cx + 1, 11, cx + 2, 11, eye_dark)
        elif kind == "closed":
            canvas.rect(cx - 2, 11, cx + 2, 11, eye_dark)
        elif kind == "wide":
            canvas.rect(cx - 2, 8, cx + 2, 12, eye_dark)
            canvas.rect(cx - 1, 9, cx + 1, 11, eye_white)
            canvas.rect(cx - 1, 10, cx, 11, eye_dark)
            canvas.rect(cx - 1, 9, cx - 1, 9, eye_white)
        elif kind == "startled":
            canvas.rect(cx - 1, 8, cx + 1, 12, eye_dark)
            canvas.rect(cx - 1, 9, cx + 1, 11, eye_white)
            canvas.rect(cx - 1, 10, cx, 11, eye_dark)
        elif kind == "squint":
            canvas.rect(cx - 1, 10, cx + 1, 10, eye_dark)

    eye(11, eyes)
    eye(20, eyes)

    if brow == "calm":
        canvas.rect(10, 6, 12, 6, eye_dark)
        canvas.rect(19, 6, 21, 6, eye_dark)
    elif brow == "raise":
        canvas.rect(10, 4, 12, 4, eye_dark)
        canvas.rect(19, 4, 21, 4, eye_dark)
    elif brow == "angry":
        canvas.rect(9, 6, 11, 6, eye_dark)
        canvas.rect(11, 5, 12, 5, eye_dark)
        canvas.rect(20, 6, 22, 6, eye_dark)
        canvas.rect(19, 5, 20, 5, eye_dark)
    elif brow == "worried":
        canvas.rect(9, 5, 11, 5, eye_dark)
        canvas.rect(10, 6, 12, 6, eye_dark)
        canvas.rect(20, 5, 22, 5, eye_dark)
        canvas.rect(19, 6, 21, 6, eye_dark)

    if mouth == "smile":
        canvas.rect(14, 14, 17, 14, eye_dark)
        canvas.rect(15, 15, 16, 15, eye_dark)
    elif mouth == "open":
        canvas.rect(14, 14, 16, 15, eye_dark)
        canvas.rect(14, 15, 16, 15, pal["skin"]["blush"])
    elif mouth == "flat":
        canvas.rect(14, 14, 17, 14, eye_dark)

    # Soft cheek blush keeps the face warm without muddying the silhouette.
    if brow != "closed":
        canvas.rect(9, 13, 10, 13, skin["blush"])
        canvas.rect(21, 13, 22, 13, skin["blush"])


def draw_pip_legs(canvas: Canvas, pants, shoe, shoe_lo) -> None:
    """Denim / trouser legs plus chunky shoes."""
    canvas.rect(11, 24, 15, 28, pants)
    canvas.rect(16, 24, 19, 28, pants)
    canvas.rect(15, 24, 15, 28, OUTLINE)
    outlined_block(canvas, 10, 29, 14, 30, shoe, corner=1)
    outlined_block(canvas, 16, 29, 20, 30, shoe, corner=1)
    canvas.rect(10, 30, 14, 30, shoe_lo)
    canvas.rect(16, 30, 20, 30, shoe_lo)


def draw_pip_torso(canvas: Canvas, color) -> None:
    """Bare torso block shared by the Pip costumes."""
    outlined_block(canvas, 10, 18, 21, 25, color, corner=1)


def draw_antenna(canvas: Canvas, pal) -> None:
    """Cyan status antenna nub on top of Pip's head (keeps >=2px top headroom for bounce)."""
    canvas.rect(15, 2, 16, 3, pal["accent"])
    canvas.rect(15, 2, 15, 2, (0xA8, 0xF4, 0xFA, 0xFF))
    canvas.rect(15, 4, 16, 4, OUTLINE)


def paint_aloha(canvas: Canvas, pose: dict) -> None:
    """Pip wearing a pink tropical shirt with tiny palm leaves."""
    pal = ALOHA
    draw_pip_torso(canvas, pal["shirt"])
    draw_pip_legs(canvas, pal["denim"], pal["shoe"], pal["shoe_lo"])
    # White tee underneath the open shirt.
    canvas.rect(14, 18, 17, 21, pal["tee"])
    canvas.rect(14, 18, 17, 18, pal["shirt_lo"])
    # Tiny palm leaves printed on the shirt.
    canvas.rect(11, 20, 12, 21, pal["leaf"])
    canvas.rect(12, 19, 13, 19, pal["leaf"])
    canvas.rect(12, 22, 13, 22, pal["leaf_lo"])
    canvas.rect(19, 20, 20, 21, pal["leaf"])
    canvas.rect(18, 19, 19, 19, pal["leaf"])
    canvas.rect(18, 22, 19, 22, pal["leaf_lo"])
    draw_arm(canvas, pal["shirt"], pal["skin"]["base"], pose["arm_l"], True)
    draw_arm(canvas, pal["shirt"], pal["skin"]["base"], pose["arm_r"], False)
    draw_pip_head(canvas, pal)
    draw_antenna(canvas, pal)
    draw_pip_face(canvas, pal, pose["eyes"], pose["brow"], pose["mouth"])


def paint_hoodie(canvas: Canvas, pose: dict) -> None:
    """Pip wearing a slate-blue developer hoodie."""
    pal = HOODIE
    draw_pip_torso(canvas, pal["hood"])
    draw_pip_legs(canvas, pal["pants"], pal["shoe"], pal["shoe_lo"])
    # Kangaroo pocket.
    canvas.rect(13, 22, 18, 24, pal["hood_lo"])
    canvas.rect(13, 22, 18, 22, pal["hood"])
    # Cyan chest badge.
    canvas.rect(16, 19, 18, 20, pal["accent"])
    canvas.rect(17, 19, 17, 19, pal["accent_hi"])
    # Hood drawn behind the head with >=2px top headroom so y_off=-1 never clips the outline.
    outlined_block(canvas, 8, 2, 23, 5, pal["hood"], corner=3)
    canvas.rect(10, 3, 21, 3, pal["hood_hi"])
    draw_arm(canvas, pal["hood"], pal["skin"]["base"], pose["arm_l"], True)
    draw_arm(canvas, pal["hood"], pal["skin"]["base"], pose["arm_r"], False)
    draw_pip_head(canvas, pal)
    draw_pip_face(canvas, pal, pose["eyes"], pose["brow"], pose["mouth"])
    # Drawstrings hang from the hood.
    canvas.rect(14, 18, 14, 20, pal["string"])
    canvas.rect(17, 18, 17, 20, pal["string"])


def paint_astro(canvas: Canvas, pose: dict) -> None:
    """Pip inside a silver space helmet with a dark glass visor."""
    pal = ASTRO
    # Torso suit.
    draw_pip_torso(canvas, pal["suit"])
    # Space suit legs.
    canvas.rect(11, 24, 15, 28, pal["suit"])
    canvas.rect(16, 24, 19, 28, pal["suit"])
    canvas.rect(15, 24, 15, 28, OUTLINE)
    canvas.rect(11, 27, 14, 27, pal["orange"])
    canvas.rect(16, 27, 19, 27, pal["orange"])
    outlined_block(canvas, 10, 29, 14, 30, pal["suit_lo"], corner=1)
    outlined_block(canvas, 16, 29, 20, 30, pal["suit_lo"], corner=1)
    canvas.rect(10, 24, 21, 25, pal["suit_lo"])
    canvas.rect(10, 20, 10, 22, pal["orange"])
    canvas.rect(21, 20, 21, 22, pal["orange"])
    # Chest control panel.
    canvas.rect(13, 19, 18, 22, pal["panel"])
    canvas.rect(14, 20, 15, 21, pal["glow"])
    canvas.rect(16, 20, 17, 20, pal["orange"])
    canvas.rect(16, 21, 17, 21, pal["panel_hi"])
    draw_arm(canvas, pal["suit"], pal["suit_lo"], pose["arm_l"], True)
    draw_arm(canvas, pal["suit"], pal["suit_lo"], pose["arm_r"], False)
    # Helmet (starts at y=2 so y_off=-1 bounce leaves the complete 1px dark outline at y=0).
    outlined_block(canvas, 7, 2, 23, 16, pal["helmet"], corner=3)
    canvas.rect(9, 3, 21, 4, pal["helmet_hi"])
    canvas.rect(7, 14, 23, 15, pal["helmet_lo"])
    # Visor.
    outlined_block(canvas, 9, 6, 21, 13, pal["visor"], corner=2)
    canvas.rect(10, 7, 14, 7, pal["visor_hi"])
    canvas.rect(19, 7, 20, 7, pal["visor_hi"])
    # Life support chin unit.
    canvas.rect(13, 14, 18, 15, pal["helmet_lo"])
    canvas.rect(14, 14, 15, 14, pal["glow"])
    # Glowing visor eyes.
    canvas.rect(11, 9, 13, 12, pal["glow"])
    canvas.rect(18, 9, 20, 12, pal["glow"])
    canvas.rect(12, 10, 12, 12, pal["glow_hi"])
    canvas.rect(19, 10, 19, 12, pal["glow_hi"])


# --------------------------------------------------------------------------------------
# Floating props (notification badges, sparkles, hearts, shield)
# --------------------------------------------------------------------------------------

QUESTION_GLYPH = [
    ".##.",
    "..#.",
    ".#..",
    "....",
    ".#..",
]

BANG_GLYPH = [
    ".#.",
    ".#.",
    ".#.",
    "...",
    ".#.",
]

SUN_GLYPH = [
    "..#..",
    "#.#.#",
    ".###.",
    "#.#.#",
    "..#..",
]

HEART_GLYPH = [
    ".#.#.",
    "#####",
    "#####",
    ".###.",
    "..#..",
]

STAR_GLYPH = [
    "..#..",
    ".###.",
    "#####",
    ".###.",
    "..#..",
]

Z_GLYPH = [
    "###",
    "..#",
    ".#.",
    "#..",
    "###",
]


def _glyph(canvas: Canvas, glyph, x: int, y: int, color) -> None:
    for row_index, row in enumerate(glyph):
        for column_index, character in enumerate(row):
            if character == "#":
                canvas.set(x + column_index, y + row_index, color)


def prop_badge(canvas: Canvas, glyph, x: int, y: int, base, edge, hot) -> None:
    """Draw a small glowing sign plate (used for the ? and ! notification badges)."""
    block(canvas, x, y, x + 5, y + 6, edge, corner=1)
    block(canvas, x + 1, y + 1, x + 4, y + 5, base, corner=1)
    canvas.rect(x + 1, y + 1, x + 4, y + 1, hot)
    _glyph(canvas, glyph, x + 1, y + 1, OUTLINE)


def prop_spark(canvas: Canvas, x: int, y: int, color, hot) -> None:
    """A four point code spark."""
    canvas.set(x, y, color)
    canvas.set(x - 1, y, hot)
    canvas.set(x + 1, y, hot)
    canvas.set(x, y - 1, hot)
    canvas.set(x, y + 1, hot)


def prop_hearts(canvas: Canvas, x: int, y: int, color, hot) -> None:
    _glyph(canvas, HEART_GLYPH, x, y, color)
    canvas.set(x + 1, y + 1, hot)
    canvas.set(x + 3, y + 1, hot)


def prop_star(canvas: Canvas, x: int, y: int, color, hot) -> None:
    _glyph(canvas, STAR_GLYPH, x, y, color)
    canvas.set(x + 2, y + 1, hot)


def _shield_shape(canvas: Canvas, x: int, y: int, width: int, height: int, color) -> None:
    """Fill a tapered shield silhouette."""
    canvas.rect(x, y, x + width - 1, y + height - 3, color)
    canvas.rect(x + 1, y + height - 2, x + width - 2, y + height - 2, color)
    canvas.rect(x + 2, y + height - 1, x + width - 3, y + height - 1, color)


def prop_shield(canvas: Canvas, x: int = 12, y: int = 19, width: int = 8, height: int = 9) -> None:
    """An emerald guard shield with a bright glint."""
    _shield_shape(canvas, x - 1, y - 1, width + 2, height + 2, OUTLINE)
    _shield_shape(canvas, x, y, width, height, (0x18, 0x9A, 0x62, 0xFF))
    canvas.rect(x + 2, y + 2, x + width - 3, y + 2, (0x4F, 0xE0, 0xA4, 0xFF))
    canvas.rect(x + 2, y + 3, x + 3, y + 3, (0x4F, 0xE0, 0xA4, 0xFF))
    canvas.rect(x + 2, y + 4, x + width - 3, y + height - 4, (0x11, 0x74, 0x49, 0xFF))
    canvas.rect(x + 3, y + height - 3, x + width - 4, y + height - 3, (0x11, 0x74, 0x49, 0xFF))


def prop_glint(canvas: Canvas, x: int, y: int) -> None:
    """A four point sparkle used on the shield and on the celebration frames."""
    canvas.set(x, y, (0xFF, 0xFF, 0xFF, 0xFF))
    canvas.set(x - 1, y, (0xE8, 0xFF, 0xF4, 0xFF))
    canvas.set(x + 1, y, (0xE8, 0xFF, 0xF4, 0xFF))
    canvas.set(x, y - 1, (0xE8, 0xFF, 0xF4, 0xFF))
    canvas.set(x, y + 1, (0xE8, 0xFF, 0xF4, 0xFF))


def prop_sun(canvas: Canvas, x: int = 24, y: int = 0) -> None:
    """A warm golden sun icon used by the break warning state."""
    base = (0xF7, 0xB3, 0x2E, 0xFF)
    hot = (0xFF, 0xE1, 0x8A, 0xFF)
    edge = (0xC4, 0x86, 0x14, 0xFF)
    block(canvas, x, y, x + 5, y + 5, edge, corner=1)
    block(canvas, x + 1, y + 1, x + 4, y + 4, base, corner=1)
    _glyph(canvas, SUN_GLYPH, x, y, hot)


def prop_zzz(canvas: Canvas, x: int = 23, y: int = 0) -> None:
    """Floating Zzz glyphs."""
    color = (0xA9, 0xC4, 0xE8, 0xFF)
    hot = (0xE6, 0xF0, 0xFF, 0xFF)
    _glyph(canvas, Z_GLYPH, x + 3, y, color)
    _glyph(canvas, Z_GLYPH, x + 1, y + 4, hot)
    canvas.rect(x, y + 9, x, y + 9, color)
    canvas.rect(x - 1, y + 10, x, y + 10, color)


def prop_tea(canvas: Canvas, x: int = 24, y: int = 0) -> None:
    """A warm golden tea cup icon used by the break warning state."""
    base = (0xF7, 0xB3, 0x2E, 0xFF)
    hot = (0xFF, 0xE6, 0xA8, 0xFF)
    edge = (0xC4, 0x86, 0x14, 0xFF)
    block(canvas, x, y, x + 5, y + 5, edge, corner=1)
    block(canvas, x + 1, y + 1, x + 4, y + 4, base, corner=1)
    canvas.rect(x + 1, y + 1, x + 4, y + 1, hot)
    canvas.rect(x + 2, y + 2, x + 3, y + 3, edge)
    canvas.rect(x + 4, y + 2, x + 4, y + 3, hot)


# --------------------------------------------------------------------------------------
# NyanBit -- the minimalist pixel cat
# --------------------------------------------------------------------------------------


def draw_cat_head(canvas: Canvas, eyes: str = "open", y_off: int = 0) -> None:
    """Chunky white cat head with pink inner ears."""
    pal = CAT
    # Ears first so the head overlaps their base.
    outlined_block(canvas, 10, 3 + y_off, 12, 7 + y_off, pal["fur"], corner=1)
    outlined_block(canvas, 19, 3 + y_off, 21, 7 + y_off, pal["fur"], corner=1)
    canvas.rect(11, 5 + y_off, 12, 6 + y_off, pal["ear"])
    canvas.rect(19, 5 + y_off, 20, 6 + y_off, pal["ear"])
    # Head.
    outlined_block(canvas, 9, 7 + y_off, 22, 18 + y_off, pal["fur"], corner=3)
    canvas.rect(10, 8 + y_off, 21, 8 + y_off, (0xFF, 0xFF, 0xFF, 0xFF))
    canvas.rect(9, 17 + y_off, 22, 18 + y_off, pal["fur_lo"])

    def eye(cx: int) -> None:
        if eyes == "open":
            canvas.rect(cx - 1, 12 + y_off, cx, 15 + y_off, pal["eye"])
            canvas.set(cx - 1, 12 + y_off, pal["glint"])
        elif eyes == "blink":
            canvas.rect(cx - 1, 13 + y_off, cx, 13 + y_off, pal["eye"])
        elif eyes == "closed":
            canvas.rect(cx - 2, 13 + y_off, cx + 1, 13 + y_off, pal["eye"])
        elif eyes == "wide":
            canvas.rect(cx - 1, 11 + y_off, cx, 15 + y_off, pal["eye"])
            canvas.rect(cx - 1, 11 + y_off, cx - 1, 12 + y_off, pal["glint"])
        elif eyes == "happy":
            canvas.rect(cx - 1, 13 + y_off, cx, 13 + y_off, pal["eye"])
            canvas.rect(cx - 2, 14 + y_off, cx - 1, 14 + y_off, pal["eye"])
            canvas.rect(cx + 1, 14 + y_off, cx + 2, 14 + y_off, pal["eye"])

    eye(11)
    eye(20)

    # Nose and mouth.
    canvas.rect(15, 16 + y_off, 16, 16 + y_off, pal["nose"])
    canvas.rect(14, 17 + y_off, 14, 17 + y_off, pal["eye"])
    canvas.rect(17, 17 + y_off, 17, 17 + y_off, pal["eye"])
    # Whiskers.
    canvas.rect(10, 16 + y_off, 11, 16 + y_off, pal["fur_lo"])
    canvas.rect(20, 16 + y_off, 21, 16 + y_off, pal["fur_lo"])


def draw_cat_body(canvas: Canvas, y_off: int = 0, tail: str = "still", stretch: bool = False) -> None:
    """Sitting cat body with a wagging tail."""
    pal = CAT
    if tail == "up":
        outlined_block(canvas, 21, 21 + y_off, 24, 24 + y_off, pal["fur"], corner=1)
        outlined_block(canvas, 23, 18 + y_off, 25, 22 + y_off, pal["fur"], corner=1)
        canvas.rect(24, 18 + y_off, 25, 19 + y_off, pal["cream"])
    elif tail == "left":
        outlined_block(canvas, 20, 22 + y_off, 24, 25 + y_off, pal["fur"], corner=1)
        canvas.rect(23, 22 + y_off, 24, 23 + y_off, pal["cream"])
    else:
        outlined_block(canvas, 21, 24 + y_off, 24, 27 + y_off, pal["fur"], corner=1)
        canvas.rect(23, 26 + y_off, 24, 27 + y_off, pal["cream"])
    top = 20 + y_off
    bottom = 28 + y_off if not stretch else 29 + y_off
    outlined_block(canvas, 11, top, 20, bottom, pal["fur"], corner=2)
    block(canvas, 13, top + 3, 18, bottom, pal["cream"], corner=2)
    # Collar and bell.
    canvas.rect(11, top, 20, top, pal["collar"])
    canvas.rect(11, top + 1, 11, top + 1, pal["collar_lo"])
    canvas.rect(15, top + 1, 16, top + 2, pal["bell"])
    canvas.rect(15, top + 2, 15, top + 2, pal["bell_lo"])
    # Front paws.
    outlined_block(canvas, 11, bottom + 1, 14, bottom + 2, pal["cream"], corner=1)
    outlined_block(canvas, 17, bottom + 1, 20, bottom + 2, pal["cream"], corner=1)


def paint_cat(canvas: Canvas, pose: dict) -> None:
    """Render one cat frame; ``pose`` drives body, tail and expression."""
    pal = CAT
    y_off = pose.get("y_off", 0)
    if pose.get("sleeping"):
        # Curled up: a round bundle with the head tucked in.
        outlined_block(canvas, 12, 18, 26, 28, pal["fur"], corner=4)
        block(canvas, 15, 22, 22, 28, pal["cream"], corner=3)
        outlined_block(canvas, 6, 12, 20, 24, pal["fur"], corner=4)
        canvas.rect(7, 13, 19, 15, (0xFF, 0xFF, 0xFF, 0xFF))
        outlined_block(canvas, 7, 7, 10, 11, pal["fur"], corner=1)
        outlined_block(canvas, 16, 7, 19, 11, pal["fur"], corner=1)
        canvas.rect(8, 9, 9, 10, pal["ear"])
        canvas.rect(17, 9, 18, 10, pal["ear"])
        canvas.rect(10, 17, 12, 18, pal["eye"])
        canvas.rect(15, 17, 17, 18, pal["eye"])
        canvas.rect(13, 19, 14, 19, pal["nose"])
        canvas.rect(12, 20, 12, 20, pal["eye"])
        canvas.rect(15, 20, 15, 20, pal["eye"])
        outlined_block(canvas, 20, 22, 25, 26, pal["fur"], corner=2)
        canvas.rect(23, 24, 24, 25, pal["cream"])
        prop_zzz(canvas, 24, 1)
        return

    if pose.get("edge_peek"):
        paint_cat_edge_peek(canvas, pose.get("wave_step", 0))
        return

    draw_cat_body(canvas, y_off, pose.get("tail", "still"), pose.get("stretch", False))
    draw_cat_head(canvas, pose.get("eyes", "open"), y_off)

    if pose.get("paw") == "wave":
        outlined_block(canvas, 4, 12 + y_off, 7, 15 + y_off, pal["fur"], corner=2)
    elif pose.get("paw") == "type":
        outlined_block(canvas, 6, 22 + y_off, 9, 24 + y_off, pal["fur"], corner=2)
    elif pose.get("paw") == "shield":
        outlined_block(canvas, 8, 21 + y_off, 11, 24 + y_off, pal["fur"], corner=2)
        outlined_block(canvas, 20, 21 + y_off, 23, 24 + y_off, pal["fur"], corner=2)
    elif pose.get("paw") == "stretch":
        outlined_block(canvas, 4, 13 + y_off, 8, 17 + y_off, pal["fur"], corner=2)
    elif pose.get("paw") == "cheer":
        outlined_block(canvas, 5, 14 + y_off, 8, 17 + y_off, pal["fur"], corner=2)

    if pose.get("shield"):
        prop_shield(canvas, 12, 19 + y_off)
    if pose.get("badge") == "question":
        prop_badge(
            canvas,
            QUESTION_GLYPH,
            24,
            1,
            (0xFF, 0xB0, 0x2E, 0xFF),
            (0xC4, 0x86, 0x14, 0xFF),
            (0xFF, 0xD8, 0x7A, 0xFF),
        )
    elif pose.get("badge") == "bang":
        prop_badge(
            canvas,
            BANG_GLYPH,
            24,
            1,
            (0xFF, 0x6B, 0x5E, 0xFF),
            (0xC4, 0x33, 0x2A, 0xFF),
            (0xFF, 0xA8, 0x9E, 0xFF),
        )
    if pose.get("sun"):
        prop_sun(canvas, 24, 1)
    if pose.get("hearts"):
        prop_hearts(canvas, 1, 1, (0xFF, 0x6B, 0x8F, 0xFF), (0xFF, 0xB8, 0xCB, 0xFF))
    if pose.get("stars"):
        prop_star(canvas, 26, 3, (0xFF, 0xD2, 0x4A, 0xFF), (0xFF, 0xF2, 0xB0, 0xFF))
    if pose.get("sparks"):
        prop_spark(canvas, 5, 18, (0x38, 0xD6, 0xE0, 0xFF), (0xA8, 0xF4, 0xFA, 0xFF))
        prop_spark(canvas, 26, 18, (0xF7, 0xB3, 0x2E, 0xFF), (0xFF, 0xE1, 0x8A, 0xFF))
    if pose.get("glint"):
        prop_glint(canvas, 14, 17)


def paint_pip_sleeping(canvas: Canvas, costume: str) -> None:
    """Pip curled up asleep, breathing slowly."""
    palettes = {"aloha": ALOHA, "hoodie": HOODIE, "astro": ASTRO}
    pal = palettes[costume]
    body_color = {
        "aloha": ALOHA["shirt"],
        "hoodie": HOODIE["hood"],
        "astro": ASTRO["suit"],
    }[costume]
    body_lo = {
        "aloha": ALOHA["shirt_lo"],
        "hoodie": HOODIE["hood_lo"],
        "astro": ASTRO["suit_lo"],
    }[costume]
    # Curled body bundle on the right.
    outlined_block(canvas, 16, 19, 25, 27, body_color, corner=3)
    canvas.rect(16, 26, 25, 27, body_lo)
    # Head tucked onto the paws.
    if costume == "astro":
        outlined_block(canvas, 6, 11, 20, 24, pal["helmet"], corner=4)
        canvas.rect(6, 22, 20, 23, pal["helmet_lo"])
        outlined_block(canvas, 9, 15, 17, 20, pal["visor"], corner=2)
        canvas.rect(11, 17, 13, 18, pal["glow"])
        canvas.rect(15, 17, 17, 18, pal["glow"])
    else:
        outlined_block(canvas, 6, 11, 20, 24, pal["skin"]["base"], corner=4)
        canvas.rect(8, 12, 18, 14, pal["skin"]["hi"])
        canvas.rect(10, 17, 12, 18, OUTLINE)
        canvas.rect(15, 17, 17, 18, OUTLINE)
        canvas.rect(9, 20, 10, 20, pal["skin"]["blush"])
        canvas.rect(16, 20, 17, 20, pal["skin"]["blush"])
        canvas.rect(13, 20, 14, 20, OUTLINE)
    prop_zzz(canvas, 24, 1)


def paint_pip_edge_peek(canvas: Canvas, costume: str, step: int) -> None:
    """Pip peeking out sideways from the right screen bezel and waving hello (x=1..16)."""
    palettes = {"aloha": ALOHA, "hoodie": HOODIE, "astro": ASTRO}
    pal = palettes[costume]
    body_color = {
        "aloha": ALOHA["shirt"],
        "hoodie": HOODIE["hood"],
        "astro": ASTRO["suit"],
    }[costume]
    body_lo = {
        "aloha": ALOHA["shirt_lo"],
        "hoodie": HOODIE["hood_lo"],
        "astro": ASTRO["suit_lo"],
    }[costume]
    hand_color = ASTRO["suit_lo"] if costume == "astro" else pal["skin"]["base"]

    # Torso tucked flush against x=16 (screen bezel line).
    outlined_block(canvas, 10, 18, 16, 28, body_color, corner=2)
    canvas.rect(10, 26, 16, 28, body_lo)
    if costume == "aloha":
        canvas.rect(11, 20, 12, 21, pal["leaf"])
        canvas.rect(12, 22, 13, 22, pal["leaf_lo"])
        canvas.rect(14, 18, 16, 21, pal["tee"])
    elif costume == "hoodie":
        canvas.rect(12, 19, 14, 20, pal["accent"])
        canvas.rect(13, 19, 13, 19, pal["accent_hi"])
        canvas.rect(11, 23, 15, 25, pal["hood_lo"])
    elif costume == "astro":
        canvas.rect(11, 20, 15, 22, pal["panel"])
        canvas.rect(12, 20, 13, 21, pal["glow"])
        canvas.rect(14, 20, 15, 20, pal["orange"])

    # Peeking head (steady height, no vertical bounce, looking left toward user).
    if costume == "astro":
        outlined_block(canvas, 5, 5, 16, 17, pal["helmet"], corner=3)
        canvas.rect(7, 6, 15, 7, pal["helmet_hi"])
        canvas.rect(5, 15, 16, 16, pal["helmet_lo"])
        outlined_block(canvas, 6, 8, 14, 14, pal["visor"], corner=2)
        canvas.rect(7, 9, 10, 9, pal["visor_hi"])
        if step == 2:
            canvas.rect(7, 11, 9, 11, pal["glow"])
            canvas.rect(11, 11, 13, 11, pal["glow"])
        else:
            canvas.rect(7, 10, 9, 12, pal["glow"])
            canvas.rect(11, 10, 13, 12, pal["glow"])
            canvas.rect(8, 10, 8, 11, pal["glow_hi"])
            canvas.rect(12, 10, 12, 11, pal["glow_hi"])
    else:
        if costume == "hoodie":
            outlined_block(canvas, 5, 4, 16, 8, pal["hood"], corner=2)
            canvas.rect(7, 5, 15, 5, pal["hood_hi"])
        skin = pal["skin"]
        outlined_block(canvas, 6, 6, 16, 17, skin["base"], corner=2)
        canvas.rect(7, 7, 15, 8, skin["hi"])
        canvas.rect(6, 15, 16, 16, skin["lo"])
        if costume == "aloha":
            canvas.rect(11, 3, 12, 4, pal["accent"])
            canvas.rect(11, 3, 11, 3, (0xA8, 0xF4, 0xFA, 0xFF))
            canvas.rect(11, 5, 12, 5, OUTLINE)
        canvas.rect(7, 8, 9, 8, OUTLINE)
        canvas.rect(12, 8, 14, 8, OUTLINE)
        if step == 2:
            canvas.rect(7, 11, 9, 11, OUTLINE)
            canvas.rect(12, 11, 14, 11, OUTLINE)
        else:
            canvas.rect(7, 10, 9, 12, (0xFF, 0xFF, 0xFF, 0xFF))
            canvas.rect(12, 10, 14, 12, (0xFF, 0xFF, 0xFF, 0xFF))
            canvas.rect(7, 10, 8, 12, OUTLINE)
            canvas.rect(12, 10, 13, 12, OUTLINE)
            canvas.set(7, 10, (0xFF, 0xFF, 0xFF, 0xFF))
            canvas.set(12, 10, (0xFF, 0xFF, 0xFF, 0xFF))
        canvas.rect(7, 14, 8, 14, skin["blush"])
        canvas.rect(9, 14, 12, 14, OUTLINE)
        canvas.rect(10, 15, 11, 15, OUTLINE)

    # Waving left arm & hand extending out on the left (x=1..9).
    if step in (0, 2):
        canvas.rect(6, 18, 9, 21, body_color)
        outlined_block(canvas, 3, 13, 6, 18, body_color, corner=1)
        outlined_block(canvas, 2, 10, 5, 13, hand_color, corner=1)
        canvas.set(1, 9, (0xFF, 0xD2, 0x4A, 0xFF))
    elif step == 1:
        canvas.rect(6, 18, 9, 21, body_color)
        outlined_block(canvas, 2, 15, 6, 19, body_color, corner=1)
        outlined_block(canvas, 1, 12, 4, 15, hand_color, corner=1)
        canvas.set(2, 10, (0x38, 0xD6, 0xE0, 0xFF))
    else:
        canvas.rect(6, 18, 9, 21, body_color)
        outlined_block(canvas, 4, 15, 7, 19, body_color, corner=1)
        outlined_block(canvas, 3, 12, 6, 15, hand_color, corner=1)


def paint_cat_edge_peek(canvas: Canvas, step: int) -> None:
    """NyanBit peeking out from the right screen bezel and waving a paw hello (x=1..16)."""
    pal = CAT
    outlined_block(canvas, 10, 19, 16, 28, pal["fur"], corner=2)
    block(canvas, 11, 22, 15, 28, pal["cream"], corner=1)
    canvas.rect(10, 19, 16, 19, pal["collar"])
    canvas.rect(11, 20, 12, 21, pal["bell"])
    canvas.set(11, 21, pal["bell_lo"])

    outlined_block(canvas, 6, 4, 8, 8, pal["fur"], corner=1)
    outlined_block(canvas, 13, 4, 15, 8, pal["fur"], corner=1)
    canvas.rect(7, 6, 8, 7, pal["ear"])
    canvas.rect(13, 6, 14, 7, pal["ear"])

    outlined_block(canvas, 5, 8, 16, 18, pal["fur"], corner=3)
    canvas.rect(6, 9, 15, 9, (0xFF, 0xFF, 0xFF, 0xFF))
    canvas.rect(5, 17, 16, 18, pal["fur_lo"])

    if step == 2:
        canvas.rect(7, 13, 8, 13, pal["eye"])
        canvas.rect(12, 13, 13, 13, pal["eye"])
    else:
        canvas.rect(7, 12, 8, 15, pal["eye"])
        canvas.rect(12, 12, 13, 15, pal["eye"])
        canvas.set(7, 12, pal["glint"])
        canvas.set(12, 12, pal["glint"])
    canvas.rect(9, 16, 10, 16, pal["nose"])
    canvas.set(8, 17, pal["eye"])
    canvas.set(11, 17, pal["eye"])
    canvas.rect(6, 16, 7, 16, pal["fur_lo"])

    if step in (0, 2):
        outlined_block(canvas, 4, 17, 9, 21, pal["fur"], corner=1)
        outlined_block(canvas, 2, 12, 5, 17, pal["fur"], corner=2)
        canvas.rect(3, 13, 4, 14, pal["ear"])
        canvas.set(1, 11, (0xFF, 0xB0, 0x2E, 0xFF))
    elif step == 1:
        outlined_block(canvas, 4, 18, 9, 21, pal["fur"], corner=1)
        outlined_block(canvas, 1, 14, 5, 18, pal["fur"], corner=2)
        canvas.rect(2, 15, 3, 16, pal["ear"])
        canvas.set(2, 12, (0x38, 0xD6, 0xE0, 0xFF))
    else:
        outlined_block(canvas, 5, 18, 9, 21, pal["fur"], corner=1)
        outlined_block(canvas, 3, 15, 6, 19, pal["fur"], corner=2)
        canvas.rect(4, 16, 5, 17, pal["ear"])


# --------------------------------------------------------------------------------------
# Frame tables -- one entry per spritesheet cell, row major
# --------------------------------------------------------------------------------------

PIP_PAINTERS = {
    "aloha": paint_aloha,
    "hoodie": paint_hoodie,
    "astro": paint_astro,
}

_IDLE_POSE = {"arm_l": "down", "arm_r": "down", "eyes": "open", "brow": "calm", "mouth": "smile"}

PIP_POSES = [
    # Row 0 -- idle (subtle 2 fps breathing bounce, blink, and gentle hand sway).
    dict(_IDLE_POSE),
    dict(_IDLE_POSE, y_off=-1, brow="raise"),
    dict(_IDLE_POSE, eyes="blink"),
    dict(_IDLE_POSE, arm_r="wave_low", y_off=-1),
    # Row 1 -- working (typing, blinking, alternating code sparks).
    dict(_IDLE_POSE, arm_l="type_up", arm_r="type_low", mouth="flat", sparks=True),
    dict(_IDLE_POSE, arm_l="type_low", arm_r="type_up", mouth="flat", sparks=True),
    dict(_IDLE_POSE, arm_l="type_up", arm_r="type_low", eyes="blink", mouth="flat", sparks=True),
    dict(_IDLE_POSE, arm_l="type_low", arm_r="type_up", brow="raise", sparks=True),
    # Row 2 -- needs approval (waving paw plus a pulsing question badge).
    dict(_IDLE_POSE, arm_r="wave_high", brow="raise", mouth="open", badge="question"),
    dict(_IDLE_POSE, arm_r="wave_mid", brow="raise", mouth="open", badge="question"),
    dict(_IDLE_POSE, arm_r="wave_high", eyes="blink", brow="raise", mouth="open", badge="question"),
    dict(_IDLE_POSE, arm_r="wave_low", brow="worried", mouth="open", badge="question"),
    # Row 3 -- error / unhealthy (startled eyes, alert bounce, plus a coral alert badge).
    dict(_IDLE_POSE, arm_l="down_out", arm_r="down_out", eyes="startled", brow="worried", mouth="open", badge="bang"),
    dict(_IDLE_POSE, eyes="wide", brow="worried", mouth="open", badge="bang", y_off=-1),
    dict(_IDLE_POSE, arm_l="down_out", arm_r="down_out", eyes="wide", brow="worried", mouth="flat", badge="bang"),
    dict(_IDLE_POSE, eyes="startled", brow="worried", mouth="open", badge="bang", y_off=-1),
    # Row 4 -- secret blocked (emerald guard shield).
    dict(_IDLE_POSE, arm_l="front", arm_r="front", eyes="squint", mouth="flat", shield=True),
    dict(_IDLE_POSE, arm_l="front", arm_r="front", eyes="squint", mouth="flat", shield=True, glint=True),
    dict(_IDLE_POSE, arm_l="front", arm_r="front", mouth="flat", shield=True),
    dict(_IDLE_POSE, arm_l="front", arm_r="front", mouth="flat", shield=True, glint=True),
    # Row 5 -- break warning (stretching under a warm golden sun).
    dict(_IDLE_POSE, arm_l="stretch", arm_r="stretch", eyes="closed", sun=True),
    dict(_IDLE_POSE, arm_l="stretch", arm_r="stretch", sun=True),
    dict(_IDLE_POSE, arm_l="stretch", arm_r="stretch", eyes="blink", mouth="open", sun=True),
    dict(_IDLE_POSE, arm_l="stretch", arm_r="stretch"),
    # Row 6 -- celebrating (jump, hearts and stars).
    dict(_IDLE_POSE, arm_l="cheer", arm_r="cheer", eyes="squint", brow="raise", mouth="open", hearts=True, stars=True),
    dict(_IDLE_POSE, arm_l="cheer", arm_r="cheer", eyes="squint", brow="raise", mouth="open", hearts=True, stars=True, y_off=-1),
    dict(_IDLE_POSE, arm_l="cheer", arm_r="cheer", eyes="open", brow="raise", mouth="open", hearts=True, stars=True, y_off=-1),
    dict(_IDLE_POSE, arm_l="cheer", arm_r="cheer", eyes="squint", brow="raise", mouth="open", hearts=True, stars=True),
    # Row 7 -- sleeping.
    {"sleeping": True},
    {"sleeping": True},
    {"sleeping": True},
    {"sleeping": True},
    # Row 8 -- edgePeek (peeking sideways from screen edge and waving hello).
    {"edge_peek": True, "wave_step": 0},
    {"edge_peek": True, "wave_step": 1},
    {"edge_peek": True, "wave_step": 2},
    {"edge_peek": True, "wave_step": 3},
]

CAT_POSES = [
    # Row 0 -- idle (subtle 2 fps breathing bounce, tail wag, and cute blink).
    {"eyes": "open", "tail": "still"},
    {"eyes": "open", "tail": "up", "y_off": -1},
    {"eyes": "blink", "tail": "still"},
    {"eyes": "open", "tail": "left"},
    # Row 1 -- working (pawing at the keyboard with code sparks).
    {"eyes": "open", "tail": "still", "paw": "type", "sparks": True},
    {"eyes": "open", "tail": "up", "paw": "type", "sparks": True},
    {"eyes": "blink", "tail": "still", "paw": "type", "sparks": True},
    {"eyes": "open", "tail": "left", "paw": "type", "sparks": True},
    # Row 2 -- needs approval.
    {"eyes": "open", "tail": "up", "paw": "wave", "badge": "question"},
    {"eyes": "open", "tail": "still", "paw": "wave", "badge": "question"},
    {"eyes": "blink", "tail": "up", "paw": "wave", "badge": "question"},
    {"eyes": "open", "tail": "left", "paw": "wave", "badge": "question"},
    # Row 3 -- error / unhealthy (alert bounce + tail flick + coral bang badge).
    {"eyes": "wide", "tail": "up", "badge": "bang"},
    {"eyes": "wide", "tail": "still", "badge": "bang", "y_off": -1},
    {"eyes": "wide", "tail": "left", "badge": "bang"},
    {"eyes": "wide", "tail": "up", "badge": "bang", "y_off": -1},
    # Row 4 -- secret blocked.
    {"eyes": "open", "tail": "still", "paw": "shield", "shield": True},
    {"eyes": "open", "tail": "up", "paw": "shield", "shield": True, "glint": True},
    {"eyes": "open", "tail": "still", "paw": "shield", "shield": True},
    {"eyes": "open", "tail": "up", "paw": "shield", "shield": True, "glint": True},
    # Row 5 -- break warning.
    {"eyes": "closed", "tail": "up", "paw": "stretch", "sun": True},
    {"eyes": "open", "tail": "still", "paw": "stretch", "sun": True},
    {"eyes": "blink", "tail": "up", "paw": "stretch", "sun": True},
    {"eyes": "open", "tail": "still", "paw": "stretch"},
    # Row 6 -- celebrating.
    {"eyes": "happy", "tail": "up", "paw": "cheer", "hearts": True, "stars": True},
    {"eyes": "happy", "tail": "up", "paw": "cheer", "hearts": True, "stars": True, "y_off": -1},
    {"eyes": "open", "tail": "up", "paw": "cheer", "hearts": True, "stars": True, "y_off": -1},
    {"eyes": "happy", "tail": "up", "paw": "cheer", "hearts": True, "stars": True},
    # Row 7 -- sleeping.
    {"sleeping": True},
    {"sleeping": True},
    {"sleeping": True},
    {"sleeping": True},
    # Row 8 -- edgePeek (peeking sideways from screen edge and waving paw hello).
    {"edge_peek": True, "wave_step": 0},
    {"edge_peek": True, "wave_step": 1},
    {"edge_peek": True, "wave_step": 2},
    {"edge_peek": True, "wave_step": 3},
]


def apply_pip_props(canvas: Canvas, pose: dict) -> None:
    """Draw the floating state props that belong to a Pip frame."""
    if pose.get("badge") == "question":
        prop_badge(
            canvas,
            QUESTION_GLYPH,
            24,
            1,
            (0xFF, 0xB0, 0x2E, 0xFF),
            (0xC4, 0x86, 0x14, 0xFF),
            (0xFF, 0xD8, 0x7A, 0xFF),
        )
    elif pose.get("badge") == "bang":
        prop_badge(
            canvas,
            BANG_GLYPH,
            24,
            1,
            (0xFF, 0x6B, 0x5E, 0xFF),
            (0xC4, 0x33, 0x2A, 0xFF),
            (0xFF, 0xA8, 0x9E, 0xFF),
        )
    if pose.get("sun"):
        prop_sun(canvas, 24, 1)
    if pose.get("hearts"):
        prop_hearts(canvas, 1, 1, (0xFF, 0x6B, 0x8F, 0xFF), (0xFF, 0xB8, 0xCB, 0xFF))
    if pose.get("stars"):
        prop_star(canvas, 26, 3, (0xFF, 0xD2, 0x4A, 0xFF), (0xFF, 0xF2, 0xB0, 0xFF))
    if pose.get("sparks"):
        prop_spark(canvas, 4, 17, (0x38, 0xD6, 0xE0, 0xFF), (0xA8, 0xF4, 0xFA, 0xFF))
        prop_spark(canvas, 27, 17, (0xF7, 0xB3, 0x2E, 0xFF), (0xFF, 0xE1, 0x8A, 0xFF))
    if pose.get("shield"):
        prop_shield(canvas, 12, 19)
    if pose.get("glint"):
        prop_glint(canvas, 17, 24)


def build_pip_frames(costume: str):
    """Render the 36 frames of one Pip costume."""
    painter = PIP_PAINTERS[costume]
    frames = []
    for pose in PIP_POSES:
        inner = Canvas(CELL, CELL)
        if pose.get("sleeping"):
            paint_pip_sleeping(inner, costume)
        elif pose.get("edge_peek"):
            paint_pip_edge_peek(inner, costume, pose.get("wave_step", 0))
        else:
            painter(inner, pose)
        frame = Canvas(CELL, CELL)
        frame.blit(inner, 0, pose.get("y_off", 0))
        apply_pip_props(frame, pose)
        frame.outline()
        frames.append(frame)
    return frames


def build_cat_frames():
    """Render the 32 frames of the NyanBit cat."""
    frames = []
    for pose in CAT_POSES:
        frame = Canvas(CELL, CELL)
        paint_cat(frame, pose)
        frame.outline()
        frames.append(frame)
    return frames


# --------------------------------------------------------------------------------------
# 8x9 open-format compatibility creature
# --------------------------------------------------------------------------------------

MINI_SHELL = (0x4A, 0x6F, 0xA5, 0xFF)
MINI_SHELL_HI = (0x6C, 0x92, 0xC6, 0xFF)
MINI_SHELL_LO = (0x35, 0x50, 0x7A, 0xFF)
MINI_EYE = (0x1B, 0x1D, 0x28, 0xFF)
MINI_ACCENT = (0x38, 0xD6, 0xE0, 0xFF)
MINI_AMBER = (0xFF, 0xB0, 0x2E, 0xFF)
MINI_RED = (0xFF, 0x6B, 0x5E, 0xFF)
MINI_GREEN = (0x4F, 0xE0, 0xA4, 0xFF)


def draw_mini_cell(state: str, variant: int) -> Canvas:
    """Draw one 8x9 cell of the open-format compatibility creature."""
    cell = Canvas(8, 9)
    top = 2
    cell.set(4, top - 2, MINI_ACCENT)
    cell.rect(1, top, 6, top + 1, MINI_SHELL)
    cell.rect(1, top, 6, top, MINI_SHELL_HI)
    cell.rect(1, top + 1, 6, top + 1, MINI_SHELL_LO)
    cell.rect(1, top + 2, 6, top + 5, MINI_SHELL)
    cell.rect(1, top + 5, 6, top + 5, MINI_SHELL_LO)

    if state == "running":
        if variant % 2 == 0:
            cell.rect(1, top + 6, 2, top + 6, MINI_SHELL_LO)
            cell.rect(5, top + 6, 6, top + 6, MINI_SHELL)
        else:
            cell.rect(1, top + 6, 2, top + 6, MINI_SHELL)
            cell.rect(5, top + 6, 6, top + 6, MINI_SHELL_LO)
    else:
        cell.rect(1, top + 6, 3, top + 6, MINI_SHELL_LO)
        cell.rect(4, top + 6, 6, top + 6, MINI_SHELL_LO)

    if state == "failed":
        cell.set(2, top, MINI_EYE)
        cell.set(3, top + 1, MINI_EYE)
        cell.set(5, top, MINI_EYE)
        cell.set(4, top + 1, MINI_EYE)
        cell.set(7, 0, MINI_RED)
        cell.set(7, 1, MINI_RED)
    elif state == "sleeping":
        cell.rect(2, top + 1, 3, top + 1, MINI_EYE)
        cell.rect(4, top + 1, 5, top + 1, MINI_EYE)
        cell.set(6, 0, MINI_ACCENT)
        cell.set(7, 1, MINI_ACCENT)
    elif state == "waiting":
        cell.set(2, top, MINI_EYE)
        cell.set(5, top, MINI_EYE)
        cell.set(7, 0, MINI_AMBER)
        cell.set(7, 1, MINI_AMBER)
    elif state == "success":
        cell.set(2, top, MINI_EYE)
        cell.set(5, top, MINI_EYE)
        cell.set(7, 0, MINI_GREEN)
        cell.set(6, 1, MINI_GREEN)
    else:
        cell.set(2, top, MINI_EYE)
        cell.set(5, top, MINI_EYE)
    return cell


MINI_STATES = ["idle", "running", "waiting", "failed", "success", "sleeping"]


def build_mini_frames():
    """Render the 24 frames (4 columns x 6 rows) of the 8x9 compatibility pack."""
    frames = []
    for row, state in enumerate(MINI_STATES):
        for column in range(4):
            frames.append(draw_mini_cell(state, column))
    return frames


# --------------------------------------------------------------------------------------
# Pack writing
# --------------------------------------------------------------------------------------

BUILTIN_STATES = {
    "idle": {"frames": [0, 1, 2, 3], "fps": 2},
    "working": {"frames": [4, 5, 6, 7], "fps": 6},
    "needsApproval": {"frames": [8, 9, 10, 11], "fps": 6},
    "errorUnhealthy": {"frames": [12, 13, 14, 15], "fps": 6},
    "secretBlocked": {"frames": [16, 17, 18, 19], "fps": 8},
    "breakWarning": {"frames": [20, 21, 22, 23], "fps": 6},
    "celebrating": {"frames": [24, 25, 26, 27], "fps": 8},
    "sleeping": {"frames": [28], "fps": 0},
    "edgePeek": {"frames": [32, 33, 34, 35], "fps": 3},
}

COMPAT_STATES = {
    "idle": {"frames": [0], "fps": 0},
    "running": {"frames": [4, 5, 6, 7], "fps": 6},
    "waiting": {"frames": [8, 9, 10, 11], "fps": 6},
    "failed": {"frames": [12, 13], "fps": 6},
    "success": {"frames": [16, 17], "fps": 8},
    "sleeping": {"frames": [20], "fps": 0},
}

BUILTIN_PACKS = [
    {
        "id": "devpilot.pip.aloha",
        "displayName": "Pip · 热带花衬衫",
        "author": "MacDevPilot",
        "license": "MIT",
        "costume": "aloha",
    },
    {
        "id": "devpilot.pip.hoodie",
        "displayName": "Pip · 极客蓝卫衣",
        "author": "MacDevPilot",
        "license": "MIT",
        "costume": "hoodie",
    },
    {
        "id": "devpilot.pip.astro",
        "displayName": "Pip · 宇航头盔",
        "author": "MacDevPilot",
        "license": "MIT",
        "costume": "astro",
    },
    {
        "id": "devpilot.nyan.bit",
        "displayName": "NyanBit · 极简像素猫",
        "author": "MacDevPilot",
        "license": "MIT",
        "costume": "cat",
    },
]


def build_builtin_manifest(pack: dict) -> dict:
    """Return the pet.json v1 manifest of one built-in pack."""
    return {
        "schemaVersion": 1,
        "id": pack["id"],
        "displayName": pack["displayName"],
        "author": pack["author"],
        "license": pack["license"],
        "sourceSize": {"width": CELL, "height": CELL},
        "defaultScale": 3,
        "spritesheet": {"file": "sprites.png", "columns": COLUMNS, "rows": ROWS},
        "states": {key: dict(value) for key, value in BUILTIN_STATES.items()},
    }


def build_compat_manifest() -> dict:
    """Return the pet.json v1 manifest of the open-format 8x9 compatibility pack."""
    return {
        "schemaVersion": 1,
        "id": "devpilot.compat.8x9",
        "displayName": "Compat 8×9 Demo",
        "author": "MacDevPilot",
        "license": "MIT",
        "sourceSize": {"width": 8, "height": 9},
        "defaultScale": 4,
        "spritesheet": {"file": "sprites.png", "columns": 4, "rows": 6},
        "states": {key: dict(value) for key, value in COMPAT_STATES.items()},
    }


def render_manifest(manifest: dict) -> str:
    return json.dumps(manifest, indent=2, ensure_ascii=False, sort_keys=False) + "\n"


def pack_payload(
    manifest: dict,
    frames,
    preview,
    columns: int,
    rows: int,
    cell_width: int,
    cell_height: int,
) -> dict:
    """Return the exact bytes of every file that makes up one pack."""
    sheet = compose_sheet(frames, columns, rows, cell_width, cell_height)
    return {
        "sprites.png": encode_png(sheet),
        "preview.png": encode_png(preview),
        "pet.json": render_manifest(manifest).encode("utf-8"),
        "LICENSE": LICENSE_TEXT.encode("utf-8"),
    }


def assert_zero_outline_clipping(pack_id: str, frames) -> None:
    """Fail closed if any frame clips a non-outline pixel against the 32x32 cell boundary."""
    violations = []
    for idx, f in enumerate(frames):
        top = [x for x in range(f.width) if f.pixels[0][x][3] > 0 and f.pixels[0][x] != OUTLINE]
        bot = [x for x in range(f.width) if f.pixels[f.height - 1][x][3] > 0 and f.pixels[f.height - 1][x] != OUTLINE]
        left = [y for y in range(f.height) if f.pixels[y][0][3] > 0 and f.pixels[y][0] != OUTLINE]
        right = [y for y in range(f.height) if f.pixels[y][f.width - 1][3] > 0 and f.pixels[y][f.width - 1] != OUTLINE]
        if top or bot or left or right:
            violations.append(f"frame {idx}: top={len(top)} bot={len(bot)} left={len(left)} right={len(right)}")
    if violations:
        raise SystemExit(f"Outline clipping detected in {pack_id}: " + "; ".join(violations))


def generate(check_only: bool = False) -> int:
    """Generate (or verify) every built-in pack plus the compatibility fixture."""
    written = []

    for pack in BUILTIN_PACKS:
        if pack["costume"] == "cat":
            frames = build_cat_frames()
        else:
            frames = build_pip_frames(pack["costume"])
        assert_zero_outline_clipping(pack["id"], frames)
        manifest = build_builtin_manifest(pack)
        directory = PACK_ROOT / f"{pack['id']}.petpack"
        written.append((pack["id"], directory, manifest, frames, COLUMNS, ROWS, CELL, CELL))

    compat_frames = build_mini_frames()
    compat_manifest = build_compat_manifest()
    compat_directory = FIXTURE_ROOT / "compat-8x9.petpack"
    written.append(("compat-8x9", compat_directory, compat_manifest, compat_frames, 4, 6, 8, 9))

    failures = 0
    for identifier, directory, manifest, frames, columns, rows, cell_width, cell_height in written:
        payload = pack_payload(manifest, frames, frames[0], columns, rows, cell_width, cell_height)
        sheet_width = columns * cell_width
        sheet_height = rows * cell_height
        if check_only:
            for name, data in payload.items():
                path = directory / name
                if not path.exists() or path.read_bytes() != data:
                    print(f"MISMATCH {path}")
                    failures += 1
            continue
        directory.mkdir(parents=True, exist_ok=True)
        for name, data in payload.items():
            (directory / name).write_bytes(data)
        print(
            f"wrote {identifier}: sprites {sheet_width}x{sheet_height} "
            f"({len(payload['sprites.png'])} bytes), {len(frames)} frames -> {directory}"
        )
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate the MacDevPilot pixel pet packs.")
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify that the committed packs match the generator output (no writes)",
    )
    args = parser.parse_args()
    failures = generate(check_only=args.check)
    if failures:
        print(f"{failures} file(s) differ from the generator output", file=sys.stderr)
        return 1
    if args.check:
        print("all pet packs match the generator output")
    return 0


if __name__ == "__main__":
    sys.exit(main())
