#!/usr/bin/env python3
"""Generate the app's icons for Android, iOS and macOS from the square master.

Run from app/:  python3 tool/make_app_icons.py

Needs rsvg-convert (Homebrew librsvg) and Pillow. The master is
assets/icon/tagtracker_review_icon.svg: full square, navy background, the R in
the bottom-right corner.

- Android: legacy mipmaps (the full square) plus an adaptive icon whose
  foreground is the whole square scaled down on a navy background. The safe
  zone is a 66 dp circle, not a square: the R's far corner sits 0.564 of the
  icon's side from its centre, so the square is drawn 56 dp wide (R reaches
  31.6 dp of the 33 dp radius) and no launcher mask can clip it.
- iOS: every size in AppIcon.appiconset, full square, alpha removed.
- macOS: Apple's template, art inset to 824/1024 with rounded corners, a soft
  shadow and a transparent margin.
"""
import json
import re
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

APP = Path(__file__).resolve().parent.parent
MASTER_SVG = APP / "assets/icon/tagtracker_review_icon.svg"
NAVY = "#1B1F3B"
NAVY_RGB = (0x1B, 0x1F, 0x3B)
RENDER = 2048


def render_master() -> Image.Image:
    svg = MASTER_SVG.read_text()
    # The content-credentials manifest is not drawing; leave it out of the render.
    svg = re.sub(r"<metadata>.*?</metadata>", "", svg, flags=re.S)
    with tempfile.TemporaryDirectory() as d:
        src, out = Path(d, "m.svg"), Path(d, "m.png")
        src.write_text(svg)
        subprocess.run(["rsvg-convert", "-w", str(RENDER), "-h", str(RENDER),
                        "-o", str(out), str(src)], check=True)
        return Image.open(out).convert("RGBA")


def sized(img: Image.Image, px: int) -> Image.Image:
    return img.resize((px, px), Image.LANCZOS)


def opaque(img: Image.Image) -> Image.Image:
    bg = Image.new("RGB", img.size, NAVY_RGB)
    bg.paste(img, mask=img.getchannel("A"))
    return bg


def android(master: Image.Image) -> None:
    res = APP / "android/app/src/main/res"
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for density, px in legacy.items():
        opaque(sized(master, px)).save(res / f"mipmap-{density}/ic_launcher.png")
        # Adaptive foreground: a 108 dp canvas with the icon 56 dp wide in the middle.
        canvas = px * 108 // 48
        inner = round(canvas * 56 / 108)
        fg = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
        off = (canvas - inner) // 2
        fg.paste(sized(master, inner), (off, off))
        fg.save(res / f"mipmap-{density}/ic_launcher_foreground.png")
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n')
    values = res / "values"
    values.mkdir(exist_ok=True)
    (values / "ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<resources>\n'
        f'    <color name="ic_launcher_background">{NAVY}</color>\n'
        '</resources>\n')


def _scale(scale: str) -> int:
    return int(scale.rstrip("x"))


def ios(master: Image.Image) -> None:
    d = APP / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for img in json.loads((d / "Contents.json").read_text())["images"]:
        pt = float(img["size"].split("x")[0])
        px = round(pt * _scale(img["scale"]))
        opaque(sized(master, px)).save(d / img["filename"])


def macos_art(master: Image.Image) -> Image.Image:
    # Apple's macOS icon grid at 1024: 824 px rounded rect, radius ~185,
    # centred horizontally, nudged up to leave room for the shadow.
    s = RENDER / 1024
    size, radius = round(824 * s), round(185.4 * s)
    left, top = (RENDER - size) // 2, round(100 * s)
    art = sized(master, size)
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), radius, fill=255)
    art.putalpha(ImageChops.multiply(art.getchannel("A"), mask))

    out = Image.new("RGBA", (RENDER, RENDER), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (RENDER, RENDER), (0, 0, 0, 0))
    smask = Image.new("L", (RENDER, RENDER), 0)
    ImageDraw.Draw(smask).rounded_rectangle(
        (left, top + round(12 * s), left + size - 1, top + size - 1 + round(12 * s)),
        radius, fill=90)
    shadow.putalpha(smask.filter(ImageFilter.GaussianBlur(round(14 * s))))
    out.alpha_composite(shadow)
    out.alpha_composite(art, (left, top))
    return out


def macos(master: Image.Image) -> None:
    d = APP / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    art = macos_art(master)
    for px in (16, 32, 64, 128, 256, 512, 1024):
        sized(art, px).save(d / f"app_icon_{px}.png")


if __name__ == "__main__":
    m = render_master()
    android(m)
    ios(m)
    macos(m)
    print("icons written")
