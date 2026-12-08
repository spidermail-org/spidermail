#!/usr/bin/env python3
"""Draws the disk image's window background: design/dmg/background.tiff (1x and 2x in one file).

The window is 660 x 320 points. The app icon sits at (175, 135) and the Applications folder at
(485, 135) (see dev/make-dmg.sh, which must use the same numbers); the arrow is drawn between
them and the line of text below. Near-white with soft violet waves along the bottom, in the app's
accent hue. Needs Pillow; the result is committed, so a release does not.

Known limit: Finder draws icon names white when the Mac is in dark mode, whatever the picture,
so on this light background they are faint there.
"""
import math, os, subprocess, tempfile
from PIL import Image, ImageDraw, ImageFont

W, H = 660, 320
PAPER = (0xFB, 0xFA, 0xFE)
VIOLET = (0x6B, 0x4E, 0xE6)      # Theme.accent
ARROW = (0x9A, 0x9A, 0xA6)
TEXT = (0x8E, 0x8E, 0x98)
SS = 3                           # drawn larger, then scaled down, for smooth edges

def font(size):
    for path in ("/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/Helvetica.ttc"):
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            pass
    return ImageFont.load_default()

def wave(img, k, base, amp, period, phase, alpha):
    """One translucent hill along the bottom edge. Units are points; k is pixels per point."""
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    pts = [(x * k, (base - amp * math.sin(2 * math.pi * x / period + phase)) * k) for x in range(0, W + 1, 4)]
    ImageDraw.Draw(layer).polygon(pts + [(W * k, H * k), (0, H * k)], fill=VIOLET + (alpha,))
    return Image.alpha_composite(img, layer)

def draw(scale):
    k = scale * SS
    img = Image.new("RGBA", (W * k, H * k), PAPER + (255,))
    img = wave(img, k, 282, 18, 760, 0.4, 16)
    img = wave(img, k, 296, 13, 520, 2.6, 18)
    img = wave(img, k, 308, 8, 900, 4.4, 14)

    # Arrow from the app towards Applications: the tail fades in from nothing.
    y, x0, x1, t, head = 135, 282, 372, 7, 20
    shape = Image.new("L", img.size, 0)
    d = ImageDraw.Draw(shape)
    d.line([(x0 * k, y * k), ((x1 - t / 2) * k, y * k)], fill=255, width=t * k)
    d.line([((x1 - head) * k, (y - head) * k), (x1 * k, y * k), ((x1 - head) * k, (y + head) * k)], fill=255, width=t * k, joint="curve")
    for cx, cy in ((x1 - head, y - head), (x1 - head, y + head), (x1, y)):
        d.ellipse([(cx - t / 2) * k, (cy - t / 2) * k, (cx + t / 2) * k, (cy + t / 2) * k], fill=255)
    fade = Image.new("L", img.size, 255)
    fd = ImageDraw.Draw(fade)
    span = (x1 - head - x0) * k
    for i in range(span):
        fd.line([(x0 * k + i, 0), (x0 * k + i, H * k)], fill=round(255 * i / span))
    fd.rectangle([0, 0, x0 * k, H * k], fill=0)
    from PIL import ImageChops
    img.paste(Image.new("RGBA", img.size, ARROW + (255,)), (0, 0), ImageChops.multiply(shape, fade))

    d = ImageDraw.Draw(img)
    text = "Drag Spider Mail to Applications"
    f = font(15 * k)
    d.text(((W * k - d.textlength(text, font=f)) / 2, 236 * k), text, font=f, fill=TEXT + (255,))
    return img.resize((W * scale, H * scale), Image.LANCZOS).convert("RGB")

here = os.path.dirname(os.path.abspath(__file__))
with tempfile.TemporaryDirectory() as tmp:
    one, two = os.path.join(tmp, "bg.png"), os.path.join(tmp, "bg@2x.png")
    draw(1).save(one, dpi=(72, 72))
    big = draw(2)
    big.save(two, dpi=(144, 144))
    big.save(os.path.join(here, "preview.png"))
    subprocess.run(["tiffutil", "-cathidpicheck", one, two, "-out", os.path.join(here, "background.tiff")], check=True)
print("wrote design/dmg/background.tiff")
