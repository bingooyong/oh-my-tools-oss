"""Render the design review, without touching product assets or running an App.

Needs preinstalled Pillow and rsvg-convert. No downloads or package installation.
"""
from __future__ import annotations

import io
import shutil
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
RENDERER = shutil.which("rsvg-convert")
if not RENDERER:
    raise SystemExit("Use the preinstalled rsvg-convert renderer")
FONT = "/System/Library/Fonts/Supplemental/Arial Unicode.ttf"
BOLD = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"


def icon(size: int, *, white: bool = False, optical: int = 18) -> Image.Image:
    name = "devpilot-menubar-16.svg" if optical == 16 else "devpilot-menubar.svg"
    svg = (HERE / name).read_text()
    if white:
        svg = svg.replace("#000000", "#FFFFFF")
    rendered = subprocess.run(
        [RENDERER, "--width", str(size), "--height", str(size)],
        input=svg.encode(), capture_output=True, check=True,
    ).stdout
    return Image.open(io.BytesIO(rendered)).convert("RGBA")


def label(draw: ImageDraw.ImageDraw, xy: tuple[int, int], value: str,
          size: int = 18, color: str = "#727C88", bold: bool = False) -> None:
    draw.text(xy, value, fill=color, font=ImageFont.truetype(BOLD if bold else FONT, size))


def paste_center(board: Image.Image, mark: Image.Image, x: int, y: int) -> None:
    board.alpha_composite(mark, (x - mark.width // 2, y - mark.height // 2))


for optical in [18, 16]:
    for scale in [1, 2]:
        for white in [False, True]:
            name = f"devpilot-{optical}pt-{'white' if white else 'black'}@{scale}x.png"
            icon(optical * scale, white=white, optical=optical).save(HERE / name)

board = Image.new("RGBA", (1280, 960), "#F8F9FB")
d = ImageDraw.Draw(board)
label(d, (64, 44), "DEVPILOT  /  MENU BAR", 15, "#677485", True)
label(d, (64, 83), "D 形控制台", 37, "#172332")
label(d, (64, 140), "单色轮廓，把开发工具收进一个清楚的小符号。", 20)

# Large primary mark; no app-tile container or extra decoration.
paste_center(board, icon(228), 194, 315)
label(d, (368, 239), "D", 30, "#24364C", True)
label(d, (412, 245), "DevPilot 的首字母轮廓", 21, "#465467")
label(d, (368, 299), ">_", 27, "#24364C", True)
label(d, (422, 304), "终端提示符，表达本机服务控制", 21, "#465467")
label(d, (368, 367), "18 pt 主版本  ·  1.5 pt 圆头线  ·  透明背景", 18)
d.line((64, 453, 1216, 453), fill="#DDE2E8", width=1)

label(d, (64, 479), "实际尺寸与反色", 23, "#172332")
label(d, (64, 517), "上方放大 4 倍查看细节；下方为 18 pt / 16 pt 原始像素。", 17)
for index, (name, color, white) in enumerate([
    ("蓝色菜单栏", "#2E7EB5", True),
    ("深色菜单栏", "#1F252D", True),
    ("浅色菜单栏", "#EEF1F4", False),
]):
    x = 64 + index * 392
    d.rounded_rectangle((x, 560, x + 368, 735), radius=14, fill=color)
    paste_center(board, icon(72, white=white), x + 184, 615)
    paste_center(board, icon(18, white=white), x + 164, 686)
    paste_center(board, icon(16, white=white, optical=16), x + 204, 686)
    label(d, (x + 16, 747), name, 17)

# Keep the contextual comparison tightly cropped to neighboring menu icons.
source = HERE / "context-before.png"
if source.exists():
    before = Image.open(source).convert("RGBA")
    after = before.copy()
    # The highlighted hammer occupies original x=195..215, y=6..26.
    # The cropped strip starts at original x=132. Restore only that glyph box
    # from the empty highlighted background at x=217, leaving neighbors intact.
    for y in range(6, 26):
        background = before.getpixel((217 - 132, y))
        for x in range(195 - 132, 215 - 132):
            after.putpixel((x, y), background)
    after.alpha_composite(icon(18, white=True), (197 - 132, 6))
    after.save(HERE / "context-simulated.png")
    label(d, (64, 816), "你的菜单栏 · 模拟替换", 22, "#172332")
    label(d, (64, 857), "仅替换高亮锤子位置，邻近图标保持原样。", 16)
    board.alpha_composite(after.resize((596, 62), Image.Resampling.NEAREST), (620, 819))
    label(d, (620, 896), "截图局部放大 2 倍；设计预览，尚未接入 App。", 15)

board.convert("RGB").save(HERE / "devpilot-icon-review.png")
print(HERE / "devpilot-icon-review.png")
