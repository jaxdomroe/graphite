#!/usr/bin/env python3
"""Draws the app icon and writes resources/macos/Graphite.icns.

Three equal cards linked left to right on a dark rounded tile, each with a
category-colored header bar. Requires Pillow and the macOS iconutil tool.
"""

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "resources" / "macos" / "Graphite.icns"
SS = 4  # supersampling factor
SIZE = 1024


def hex_rgb(value, alpha=255):
    return ((value >> 16) & 255, (value >> 8) & 255, value & 255, alpha)


def vertical_gradient(size, top, bottom):
    img = Image.new("RGBA", (1, size))
    for y in range(size):
        t = y / (size - 1)
        img.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(4)))
    return img.resize((size, size))


def layer(canvas, paint):
    """Paints on a transparent layer and blends it over the canvas.

    ImageDraw replaces pixels rather than blending them, so anything
    translucent has to go through a separate layer.
    """
    top = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    paint(ImageDraw.Draw(top))
    canvas.alpha_composite(top)


def cubic(p0, p1, p2, p3, steps=64):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1 - t
        x = u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0]
        y = u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1]
        pts.append((x, y))
    return pts


def draw_icon():
    s = SIZE * SS
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    # Tile: the standard macOS icon grid leaves a margin around an 824px body.
    margin = 100 * SS
    radius = 185 * SS
    tile_box = (margin, margin, s - margin, s - margin)
    shadow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (tile_box[0], tile_box[1] + 14 * SS, tile_box[2], tile_box[3] + 14 * SS), radius, fill=(0, 0, 0, 150))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(22 * SS)))

    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle(tile_box, radius, fill=255)
    tile = vertical_gradient(s, hex_rgb(0x34373F), hex_rgb(0x16171A))
    canvas.paste(tile, (0, 0), mask)

    layer(canvas, lambda d: d.rounded_rectangle(tile_box, radius, outline=(255, 255, 255, 34), width=3 * SS))

    # Dot grid, faint.
    def dots(d):
        step = 56 * SS
        for gx in range(tile_box[0] + step, tile_box[2], step):
            for gy in range(tile_box[1] + step, tile_box[3], step):
                if mask.getpixel((gx, gy)):
                    r = 3 * SS
                    d.ellipse((gx - r, gy - r, gx + r, gy + r), fill=(255, 255, 255, 22))

    layer(canvas, dots)
    d = ImageDraw.Draw(canvas)

    # Cards: same size, staggered like a small dependency graph.
    cw, ch = 250 * SS, 150 * SS
    cards = [
        ((190 * SS, 300 * SS), 0x4C8DFF),  # interface blue
        ((190 * SS, 580 * SS), 0xF2B13C),  # data amber
        ((585 * SS, 440 * SS), 0x2CC9B9),  # logic teal
    ]

    # Links from the left cards to the right card.
    target = cards[2][0]
    for (x, y), color in cards[:2]:
        p0 = (x + cw, y + ch / 2)
        p3 = (target[0], target[1] + ch / 2)
        dx = (p3[0] - p0[0]) * 0.5
        pts = cubic(p0, (p0[0] + dx, p0[1]), (p3[0] - dx, p3[1]), p3)
        layer(canvas, lambda dd, pts=pts, color=color: dd.line(pts, fill=hex_rgb(color, 235), width=14 * SS,
                                                                joint="curve"))
        d = ImageDraw.Draw(canvas)
        r = 15 * SS
        d.ellipse((p3[0] - r, p3[1] - r, p3[0] + r, p3[1] + r), fill=hex_rgb(0xE6E7EA))

    for (x, y), color in cards:
        sh = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle((x, y + 10 * SS, x + cw, y + ch + 10 * SS), 26 * SS, fill=(0, 0, 0, 140))
        canvas.alpha_composite(sh.filter(ImageFilter.GaussianBlur(14 * SS)))
        d = ImageDraw.Draw(canvas)
        d.rounded_rectangle((x, y, x + cw, y + ch), 26 * SS, fill=hex_rgb(0x2A2C32))
        layer(canvas, lambda dd: dd.rounded_rectangle((x, y, x + cw, y + ch), 26 * SS, outline=(255, 255, 255, 40),
                                                      width=3 * SS))
        # Header band in the category color.
        band = Image.new("L", (s, s), 0)
        ImageDraw.Draw(band).rounded_rectangle((x, y, x + cw, y + ch), 26 * SS, fill=255)
        clip = Image.new("L", (s, s), 0)
        ImageDraw.Draw(clip).rectangle((x, y, x + cw, y + 30 * SS), fill=255)
        band = Image.composite(band, Image.new("L", (s, s), 0), clip)
        canvas.paste(Image.new("RGBA", (s, s), hex_rgb(color)), (0, 0), band)
        # Title and body lines.
        def lines(dd, x=x, y=y):
            dd.rounded_rectangle((x + 26 * SS, y + 56 * SS, x + 170 * SS, y + 74 * SS), 9 * SS, fill=(230, 231, 234, 235))
            dd.rounded_rectangle((x + 26 * SS, y + 94 * SS, x + 210 * SS, y + 106 * SS), 6 * SS, fill=(158, 162, 170, 150))
            dd.rounded_rectangle((x + 26 * SS, y + 118 * SS, x + 150 * SS, y + 130 * SS), 6 * SS, fill=(158, 162, 170, 100))

        layer(canvas, lines)

    return canvas.resize((SIZE, SIZE), Image.LANCZOS)


def main():
    if not shutil.which("iconutil"):
        sys.exit("iconutil not found (macOS only)")
    icon = draw_icon()
    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "Graphite.iconset"
        iconset.mkdir()
        for base in (16, 32, 128, 256, 512):
            icon.resize((base, base), Image.LANCZOS).save(iconset / f"icon_{base}x{base}.png")
            icon.resize((base * 2, base * 2), Image.LANCZOS).save(iconset / f"icon_{base}x{base}@2x.png")
        OUT.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(OUT)], check=True)
        icon.save(Path(tmp) / "preview.png")
        shutil.copy(Path(tmp) / "preview.png", ROOT / "build" / "icon-preview.png") if (ROOT / "build").is_dir() else None
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
