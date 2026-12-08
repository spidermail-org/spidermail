#!/usr/bin/env python3
"""Draws the disk image's window background: design/dmg/background.tiff (1x and 2x in one file).

The window is 660 x 400 points. The app icon sits at (170, 180) and the Applications folder at
(490, 180) (see dev/make-dmg.sh); the arrow is drawn between them. The colour is a mid-tone of the
app's violet on purpose: Finder draws icon names black in light mode and white in dark mode, and
both must be readable on it. Needs Pillow; the result is committed, so a release does not.
"""
import os, subprocess, tempfile
from PIL import Image, ImageDraw, ImageFont

W, H = 660, 400
TOP, BOTTOM = (0x8E, 0x76, 0xF0), (0x6B, 0x4E, 0xE6)   # Theme.accent at the bottom

def font(size):
    for path in ("/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/Helvetica.ttc"):
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            pass
    return ImageFont.load_default()

def draw(scale):
    w, h = W * scale, H * scale
    img = Image.new("RGB", (w, h))
    px = img.load()
    for y in range(h):
        t = y / (h - 1)
        c = tuple(round(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3))
        for x in range(w):
            px[x, y] = c
    d = ImageDraw.Draw(img, "RGBA")
    white = (255, 255, 255, 235)
    # Arrow from the app towards Applications, centred between the two icons.
    y, x0, x1, t, head = 180 * scale, 272 * scale, 388 * scale, 7 * scale, 22 * scale
    d.line([(x0, y), (x1 - t, y)], fill=white, width=t)
    d.line([(x1 - head, y - head), (x1, y), (x1 - head, y + head)], fill=white, width=t, joint="curve")
    for cx, cy in ((x0, y), (x1 - head, y - head), (x1 - head, y + head), (x1, y)):
        d.ellipse([cx - t / 2, cy - t / 2, cx + t / 2, cy + t / 2], fill=white)
    text = "Drag Spider Mail to Applications"
    f = font(15 * scale)
    tw = d.textlength(text, font=f)
    d.text(((w - tw) / 2, 318 * scale), text, font=f, fill=(255, 255, 255, 215))
    return img

here = os.path.dirname(os.path.abspath(__file__))
with tempfile.TemporaryDirectory() as tmp:
    one, two = os.path.join(tmp, "bg.png"), os.path.join(tmp, "bg@2x.png")
    draw(1).save(one, dpi=(72, 72))
    draw(2).save(two, dpi=(144, 144))
    draw(2).save(os.path.join(here, "preview.png"))
    subprocess.run(["tiffutil", "-cathidpicheck", one, two, "-out", os.path.join(here, "background.tiff")], check=True)
print("wrote design/dmg/background.tiff")
