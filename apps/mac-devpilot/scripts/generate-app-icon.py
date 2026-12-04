#!/usr/bin/env python3
"""Generate macOS AppIcon assets and visual contact sheet for Mac DevPilot."""

from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


APP_ROOT = Path(__file__).resolve().parents[1]
APPICONSET_DIR = APP_ROOT / "Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset"
DEFAULT_PREVIEW_PATH = Path(
    "/Users/example/.gemini/antigravity-cli/brain/"
    "34ad22cf-956c-4d89-838f-4ec24e0ec490/scratch/appicon-preview.png"
)

ICON_SLOTS = [
    {"filename": "icon_16x16.png", "size": "16x16", "scale": "1x", "pixels": 16, "small": True},
    {"filename": "icon_16x16@2x.png", "size": "16x16", "scale": "2x", "pixels": 32, "small": True},
    {"filename": "icon_32x32.png", "size": "32x32", "scale": "1x", "pixels": 32, "small": True},
    {"filename": "icon_32x32@2x.png", "size": "32x32", "scale": "2x", "pixels": 64, "small": False},
    {"filename": "icon_128x128.png", "size": "128x128", "scale": "1x", "pixels": 128, "small": False},
    {"filename": "icon_128x128@2x.png", "size": "128x128", "scale": "2x", "pixels": 256, "small": False},
    {"filename": "icon_256x256.png", "size": "256x256", "scale": "1x", "pixels": 256, "small": False},
    {"filename": "icon_256x256@2x.png", "size": "256x256", "scale": "2x", "pixels": 512, "small": False},
    {"filename": "icon_512x512.png", "size": "512x512", "scale": "1x", "pixels": 512, "small": False},
    {"filename": "icon_512x512@2x.png", "size": "512x512", "scale": "2x", "pixels": 1024, "small": False},
]


def apple_squircle_path(inset: float = 0.0) -> str:
    """Return Apple's continuous-corner macOS squircle path for an 824x824 tile at (512, 512)."""
    half = 412.0 - inset
    # Exact ratios from SwiftUI RoundedRectangle(cornerRadius: 185.4, style: .continuous).
    scale = half / 412.0
    k0 = 283.4145 * scale
    k1 = 201.8060 * scale
    k2 = 161.0027 * scale
    k3 = 117.0790 * scale
    k4 = 13.8886 * scale
    k5 = 31.3437 * scale
    k6 = 69.1216 * scale

    x0 = 512.0 - half
    x1 = 512.0 + half
    y0 = 512.0 - half
    y1 = 512.0 + half

    return (
        f"M {x1:.4f} 512.0000 "
        f"L {x1:.4f} {y1 - k0:.4f} "
        f"C {x1:.4f} {y1 - k1:.4f} {x1:.4f} {y1 - k2:.4f} {x1 - k4:.4f} {y1 - k3:.4f} "
        f"C {x1 - k5:.4f} {y1 - k6:.4f} {x1 - k6:.4f} {y1 - k5:.4f} {x1 - k3:.4f} {y1 - k4:.4f} "
        f"C {x1 - k2:.4f} {y1:.4f} {x1 - k1:.4f} {y1:.4f} {x1 - k0:.4f} {y1:.4f} "
        f"L {x0 + k0:.4f} {y1:.4f} "
        f"C {x0 + k1:.4f} {y1:.4f} {x0 + k2:.4f} {y1:.4f} {x0 + k3:.4f} {y1 - k4:.4f} "
        f"C {x0 + k6:.4f} {y1 - k5:.4f} {x0 + k5:.4f} {y1 - k6:.4f} {x0 + k4:.4f} {y1 - k3:.4f} "
        f"C {x0:.4f} {y1 - k2:.4f} {x0:.4f} {y1 - k1:.4f} {x0:.4f} {y1 - k0:.4f} "
        f"L {x0:.4f} {y0 + k0:.4f} "
        f"C {x0:.4f} {y0 + k1:.4f} {x0:.4f} {y0 + k2:.4f} {x0 + k4:.4f} {y0 + k3:.4f} "
        f"C {x0 + k5:.4f} {y0 + k6:.4f} {x0 + k6:.4f} {y0 + k5:.4f} {x0 + k3:.4f} {y0 + k4:.4f} "
        f"C {x0 + k2:.4f} {y0:.4f} {x0 + k1:.4f} {y0:.4f} {x0 + k0:.4f} {y0:.4f} "
        f"L {x1 - k0:.4f} {y0:.4f} "
        f"C {x1 - k1:.4f} {y0:.4f} {x1 - k2:.4f} {y0:.4f} {x1 - k3:.4f} {y0 + k4:.4f} "
        f"C {x1 - k6:.4f} {y0 + k5:.4f} {x1 - k5:.4f} {y0 + k6:.4f} {x1 - k4:.4f} {y0 + k3:.4f} "
        f"C {x1:.4f} {y0 + k2:.4f} {x1:.4f} {y0 + k1:.4f} {x1:.4f} {y0 + k0:.4f} "
        "Z"
    )


def build_mask_svg() -> str:
    """Return solid white squircle mask SVG for high-precision anti-aliased clipping."""
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'
        f'  <path d="{apple_squircle_path(0.0)}" fill="#FFFFFF"/>\n'
        "</svg>\n"
    )


def build_foreground_svg(small_optical: bool = False) -> str:
    """Return vector rim bevel and hero D + >_ emblem SVG."""
    outer_tile = apple_squircle_path(0.0)
    inner_bevel = apple_squircle_path(1.5)

    # Optically centered rounded D chassis (slight -4px horizontal optical balance).
    d_path = (
        "M 258 356 "
        "A 64 64 0 0 1 322 292 "
        "L 552 292 "
        "A 220 220 0 0 1 552 732 "
        "L 322 732 "
        "A 64 64 0 0 1 258 668 "
        "Z"
    )

    if small_optical:
        emblem_transform = 'transform="translate(512 512) scale(1.08) translate(-512 -512)"'
        d_stroke = 68
        prompt_stroke = 60
        rim_width = 5.0
        outer_rim_width = 3.0
        emblem_shadow_attr = ""
        prompt_glow_layer = ""
    else:
        emblem_transform = ""
        d_stroke = 58
        prompt_stroke = 52
        rim_width = 2.5
        outer_rim_width = 1.5
        emblem_shadow_attr = 'filter="url(#emblemShadow)"'
        prompt_glow_layer = """
    <g filter="url(#promptGlow)" opacity="0.60">
      <path d="M 360 424 L 458 512 L 360 600" fill="none" stroke="#38BDF8" stroke-width="58" stroke-linecap="round" stroke-linejoin="round"/>
      <line x1="494" y1="596" x2="610" y2="596" stroke="#2DD4BF" stroke-width="58" stroke-linecap="round"/>
    </g>"""

    return f"""<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="innerRim" x1="0.5" y1="100" x2="0.5" y2="924" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.34"/>
      <stop offset="45%" stop-color="#94A3B8" stop-opacity="0.11"/>
      <stop offset="100%" stop-color="#FFFFFF" stop-opacity="0.06"/>
    </linearGradient>

    <linearGradient id="dFrameGrad" x1="0.5" y1="260" x2="0.5" y2="760" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFFFFF"/>
      <stop offset="58%" stop-color="#E2ECFA"/>
      <stop offset="100%" stop-color="#BCCCE2"/>
    </linearGradient>

    <linearGradient id="chevronGrad" x1="360" y1="424" x2="458" y2="600" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#7DD3FC"/>
      <stop offset="55%" stop-color="#38BDF8"/>
      <stop offset="100%" stop-color="#2563EB"/>
    </linearGradient>

    <linearGradient id="cursorGrad" x1="494" y1="596" x2="610" y2="596" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#5EEAD4"/>
      <stop offset="55%" stop-color="#2DD4BF"/>
      <stop offset="100%" stop-color="#10B981"/>
    </linearGradient>

    <filter id="emblemShadow" x="-25%" y="-25%" width="150%" height="150%">
      <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000000" flood-opacity="0.46"/>
    </filter>

    <filter id="promptGlow" x="-30%" y="-30%" width="160%" height="160%">
      <feGaussianBlur stdDeviation="12"/>
    </filter>
  </defs>

  <!-- Crisp inner specular bevel and dark outer rim -->
  <path d="{inner_bevel}" fill="none" stroke="url(#innerRim)" stroke-width="{rim_width}"/>
  <path d="{outer_tile}" fill="none" stroke="#0F172A" stroke-opacity="0.55" stroke-width="{outer_rim_width}"/>

  <!-- Hero Emblem: Rounded D Terminal Chassis + >_ Prompt -->
  <g {emblem_transform}>
    <path d="{d_path}" fill="#060A14" fill-opacity="0.52"/>
    {prompt_glow_layer}
    <path d="{d_path}" fill="none" stroke="url(#dFrameGrad)" stroke-width="{d_stroke}" stroke-linejoin="round" stroke-linecap="round" {emblem_shadow_attr}/>
    <path d="M 360 424 L 458 512 L 360 600" fill="none" stroke="url(#chevronGrad)" stroke-width="{prompt_stroke}" stroke-linecap="round" stroke-linejoin="round"/>
    <line x1="494" y1="596" x2="610" y2="596" stroke="url(#cursorGrad)" stroke-width="{prompt_stroke}" stroke-linecap="round"/>
  </g>
</svg>
"""


def render_svg(svg_path: Path, png_path: Path, pixels: int) -> None:
    """Render an exact square PNG from SVG using rsvg-convert."""
    subprocess.run(
        [
            "rsvg-convert",
            "-w",
            str(pixels),
            "-h",
            str(pixels),
            "-o",
            str(png_path),
            str(svg_path),
        ],
        check=True,
    )


def build_dithered_tile_base(mask_1024: Image.Image) -> Image.Image:
    """Build the 1024x1024 banding-free slate tile with two-stage macOS outer shadow."""
    size = 1024
    mask_alpha = np.asarray(mask_1024.getchannel("A"), dtype=np.float32) / 255.0

    # Two-stage macOS outer drop shadow, kept cleanly inside [60..964].
    mask_img = Image.fromarray(np.clip(mask_alpha * 255.0, 0, 255).astype(np.uint8), mode="L")
    wide_shift = Image.new("L", (size, size), 0)
    wide_shift.paste(mask_img, (0, 12))
    wide_blur = np.asarray(wide_shift.filter(ImageFilter.GaussianBlur(radius=11.0)), dtype=np.float32) / 255.0

    tight_shift = Image.new("L", (size, size), 0)
    tight_shift.paste(mask_img, (0, 4))
    tight_blur = np.asarray(tight_shift.filter(ImageFilter.GaussianBlur(radius=3.5)), dtype=np.float32) / 255.0

    shadow_alpha = 1.0 - (1.0 - 0.28 * wide_blur) * (1.0 - 0.18 * tight_blur)

    # Interior gradients in float32 [0..255] with smooth interpolation + TPDF dithering.
    ys, xs = np.mgrid[0:size, 0:size].astype(np.float32)
    t = np.clip((ys - 100.0) / 824.0, 0.0, 1.0)

    c0 = np.array([30.0, 41.0, 59.0], dtype=np.float32)    # #1E293B
    c1 = np.array([17.0, 24.0, 39.0], dtype=np.float32)    # #111827
    c2 = np.array([9.0, 14.0, 26.0], dtype=np.float32)     # #090E1A

    rgb = np.empty((size, size, 3), dtype=np.float32)
    upper = t <= 0.52
    t_up = np.where(upper, t / 0.52, 0.0)[..., None]
    t_lo = np.where(~upper, (t - 0.52) / 0.48, 0.0)[..., None]
    rgb[upper] = ((1.0 - t_up) * c0 + t_up * c1)[upper]
    rgb[~upper] = ((1.0 - t_lo) * c1 + t_lo * c2)[~upper]

    # Upper-center cobalt cockpit glow at (512, 230), radius 560.
    dist_cockpit = np.hypot(xs - 512.0, ys - 230.0) / 560.0
    r_c = np.clip(dist_cockpit, 0.0, 1.0)
    cockpit_alpha = np.where(
        r_c <= 0.48,
        0.38 - (0.38 - 0.12) * (r_c / 0.48),
        0.12 * (1.0 - (r_c - 0.48) / 0.52),
    )
    cockpit_alpha = np.clip(cockpit_alpha, 0.0, 1.0)[..., None]
    cobalt = np.array([37.0, 99.0, 235.0], dtype=np.float32)
    sky = np.array([14.0, 165.0, 233.0], dtype=np.float32)
    w_sky = np.clip(r_c / 0.48, 0.0, 1.0)[..., None]
    cockpit_rgb = (1.0 - w_sky) * cobalt + w_sky * sky
    rgb = (1.0 - cockpit_alpha) * rgb + cockpit_alpha * cockpit_rgb

    # Lower-right teal accent bounce glow at (740, 770), radius 360.
    dist_teal = np.clip(np.hypot(xs - 740.0, ys - 770.0) / 360.0, 0.0, 1.0)
    teal_alpha = (0.18 * (1.0 - dist_teal) ** 1.35)[..., None]
    teal_rgb = np.array([20.0, 184.0, 166.0], dtype=np.float32)
    rgb = (1.0 - teal_alpha) * rgb + teal_alpha * teal_rgb

    # Upper specular glass sheen over y in [100, 430].
    sheen_t = np.clip((ys - 100.0) / 330.0, 0.0, 1.0)
    sheen_alpha = (0.11 * (1.0 - sheen_t))[..., None]
    rgb = (1.0 - sheen_alpha) * rgb + sheen_alpha * 255.0

    # Deterministic TPDF dithering eliminates 8-bit horizontal gradient banding.
    rng = np.random.default_rng(20261204)
    dither = (rng.uniform(-0.5, 0.5, size=(size, size, 1)) + rng.uniform(-0.5, 0.5, size=(size, size, 1))).astype(
        np.float32
    )
    rgb = np.clip(rgb + dither, 0.0, 255.0)

    # Porter-Duff "over": tile surface over pure black shadow canvas (premultiplied -> straight RGBA).
    tile_a = mask_alpha[..., None]
    shad_a = shadow_alpha[..., None]
    out_a = tile_a + shad_a * (1.0 - tile_a)
    premult_rgb = rgb * tile_a  # Shadow RGB is (0, 0, 0).

    out_rgb = np.zeros_like(premult_rgb)
    non_zero = out_a[..., 0] > 1e-6
    out_rgb[non_zero] = premult_rgb[non_zero] / out_a[non_zero]

    rgba = np.empty((size, size, 4), dtype=np.uint8)
    rgba[..., :3] = np.clip(np.rint(out_rgb), 0, 255).astype(np.uint8)
    rgba[..., 3] = np.clip(np.rint(out_a[..., 0] * 255.0), 0, 255).astype(np.uint8)
    return Image.fromarray(rgba, mode="RGBA")


def validate_png(png_path: Path, expected_pixels: int) -> tuple[int, int, int, int]:
    """Ensure exact size, RGBA mode, transparent corners, and unclipped edges."""
    with Image.open(png_path) as image:
        if image.mode != "RGBA":
            raise ValueError(f"{png_path.name} expected RGBA mode, got {image.mode}")
        if image.size != (expected_pixels, expected_pixels):
            raise ValueError(
                f"{png_path.name} expected {(expected_pixels, expected_pixels)}, got {image.size}"
            )
        bbox = image.getbbox()
        if bbox is None:
            raise ValueError(f"{png_path.name} is completely transparent")
        for corner in [
            (0, 0),
            (expected_pixels - 1, 0),
            (0, expected_pixels - 1),
            (expected_pixels - 1, expected_pixels - 1),
        ]:
            if image.getpixel(corner)[3] != 0:
                raise ValueError(f"{png_path.name} corner {corner} is non-transparent")
        if expected_pixels == 1024:
            left, top, right, bottom = bbox
            if left < 60 or top < 60 or right > 964 or bottom > 964:
                raise ValueError(f"{png_path.name} bbox {bbox} extends outside safe macOS shadow margin (60..964)")
        return bbox


def build_contents_json() -> dict:
    """Create Contents.json for macOS AppIcon.appiconset."""
    return {
        "images": [
            {
                "filename": slot["filename"],
                "idiom": "mac",
                "scale": slot["scale"],
                "size": slot["size"],
            }
            for slot in ICON_SLOTS
        ],
        "info": {
            "author": "xcode",
            "version": 1,
        },
    }


def write_preview_sheet(output_dir: Path, preview_path: Path) -> None:
    """Create a side-by-side preview sheet on light and dark Finder backgrounds."""
    sizes = [
        ("512px", "icon_512x512.png", 256),
        ("128px", "icon_128x128.png", 128),
        ("64px", "icon_32x32@2x.png", 64),
        ("32px", "icon_32x32.png", 32),
        ("16px", "icon_16x16.png", 16),
    ]
    padding = 28
    gap = 24
    panel_width = padding * 2 + sum(w for _, _, w in sizes) + gap * (len(sizes) - 1)
    panel_height = 330
    sheet = Image.new("RGBA", (panel_width * 2, panel_height), (0, 0, 0, 255))
    draw = ImageDraw.Draw(sheet)

    panels = [
        (0, (245, 245, 247, 255), (40, 40, 45, 255), "macOS Light Finder"),
        (panel_width, (28, 28, 30, 255), (235, 235, 240, 255), "macOS Dark Finder"),
    ]
    for offset_x, bg_color, fg_color, title in panels:
        draw.rectangle([offset_x, 0, offset_x + panel_width, panel_height], fill=bg_color)
        draw.text((offset_x + padding, 18), title, fill=fg_color)
        cursor_x = offset_x + padding
        baseline_y = 286
        for label, filename, display_size in sizes:
            with Image.open(output_dir / filename) as icon:
                rendered = icon.convert("RGBA")
                if rendered.size != (display_size, display_size):
                    rendered = rendered.resize((display_size, display_size), Image.Resampling.LANCZOS)
            y = baseline_y - display_size
            sheet.alpha_composite(rendered, (cursor_x, y))
            draw.text((cursor_x, baseline_y + 10), label, fill=fg_color)
            cursor_x += display_size + gap

    preview_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(preview_path)


def main() -> int:
    APPICONSET_DIR.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="devpilot-icon-") as temp_dir:
        temp_root = Path(temp_dir)
        mask_svg = temp_root / "mask.svg"
        standard_fg_svg = temp_root / "fg-standard.svg"
        small_fg_svg = temp_root / "fg-small.svg"
        mask_png_path = temp_root / "mask-1024.png"

        mask_svg.write_text(build_mask_svg(), encoding="utf-8")
        standard_fg_svg.write_text(build_foreground_svg(small_optical=False), encoding="utf-8")
        small_fg_svg.write_text(build_foreground_svg(small_optical=True), encoding="utf-8")

        render_svg(mask_svg, mask_png_path, 1024)
        with Image.open(mask_png_path) as mask_img:
            tile_base_1024 = build_dithered_tile_base(mask_img.convert("RGBA"))

        for slot in ICON_SLOTS:
            pixels = slot["pixels"]
            fg_svg = small_fg_svg if slot["small"] else standard_fg_svg
            fg_png = temp_root / f"fg-{pixels}.png"
            render_svg(fg_svg, fg_png, pixels)

            base = (
                tile_base_1024
                if pixels == 1024
                else tile_base_1024.resize((pixels, pixels), Image.Resampling.LANCZOS)
            )
            with Image.open(fg_png) as fg_img:
                composed = Image.alpha_composite(base, fg_img.convert("RGBA"))

            out_png = APPICONSET_DIR / slot["filename"]
            composed.save(out_png)
            bbox = validate_png(out_png, pixels)
            print(f"Generated {slot['filename']} ({pixels}x{pixels}) bbox={bbox}")

    contents_path = APPICONSET_DIR / "Contents.json"
    contents_path.write_text(json.dumps(build_contents_json(), indent=2) + "\n", encoding="utf-8")
    write_preview_sheet(APPICONSET_DIR, DEFAULT_PREVIEW_PATH)
    print(f"Wrote {contents_path}")
    print(f"Wrote preview contact sheet to {DEFAULT_PREVIEW_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
