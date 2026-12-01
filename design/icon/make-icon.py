#!/usr/bin/env python3
"""Writes the Spider Mail icon as SVG. One source for the app icon, the site icon and the mark.

    python3 design/icon/make-icon.py        # writes the SVGs next to this file and web/app/icon.svg
    design/icon/build.sh                    # the same, then renders the app icon set (PNG) from them

Geometry is on a 1024 grid: the tile is 824 wide with 100 of margin, as macOS icons are drawn.
The web's hub is the tip of the flap; its threads run from there to the top edge, and the
connecting threads sag toward the hub, which is what makes a web read as a web.
"""
import math, pathlib

TOP, BOTTOM = "#6B4EE6", "#4B33C4"     # tile gradient; TOP is the app's accent colour
A = (512.0, 596.0)                     # hub: the tip of the flap

def web(radials, rows, sag=0.14):
    """Threads from the hub to `radials` (outer ends), joined at each distance in `rows`."""
    units = []
    for x, y in radials:
        dx, dy = x - A[0], y - A[1]
        n = math.hypot(dx, dy)
        units.append((dx / n, dy / n))
    out = []
    for d in rows:
        pts = [(A[0] + ux * d, A[1] + uy * d) for ux, uy in units]
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            mx, my = (x1 + x2) / 2, (y1 + y2) / 2
            cx, cy = mx + (A[0] - mx) * sag, my + (A[1] - my) * sag
            out.append(f"M{x1:.1f} {y1:.1f} Q{cx:.1f} {cy:.1f} {x2:.1f} {y2:.1f}")
    return out

def symbol(body, thread, inner, rows):
    """The envelope and its web. `inner` = x offsets of the threads between the flap lines."""
    left, right, top = (270.0, 392.0), (754.0, 392.0), 337.0
    flap = f"M{left[0]} {left[1]} L{A[0]} {A[1]} L{right[0]} {right[1]}"
    ends = [left] + [(512.0 + dx, top) for dx in inner] + [right]
    threads = [f"M{x:.1f} {y:.1f} L{A[0]} {A[1]}" for x, y in ends[1:-1]]
    # Every element carries its own fill and stroke: some renderers (AppKit's) do not inherit them from a group.
    pen = 'fill="none" stroke="#FFFFFF" stroke-linecap="round" stroke-linejoin="round"'
    lines = [f'    <rect x="257" y="337" width="510" height="350" rx="72" {pen} stroke-width="{body}"/>',
             f'    <path d="{flap}" {pen} stroke-width="{body}"/>']
    if thread:
        lines += [f'    <path d="{d}" {pen} stroke-width="{thread}"/>' for d in threads + web(ends, rows)]
    return "  <g>\n" + "\n".join(lines) + "\n  </g>"

def tile(inner_svg):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="tile" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{TOP}"/><stop offset="1" stop-color="{BOTTOM}"/>
    </linearGradient>
    <linearGradient id="edge" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.28"/><stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/>
    </linearGradient>
  </defs>
  <rect x="100" y="100" width="824" height="824" rx="186" fill="url(#tile)"/>
  <rect x="103" y="103" width="818" height="818" rx="183" fill="none" stroke="url(#edge)" stroke-width="6"/>
{inner_svg}
</svg>
'''

here = pathlib.Path(__file__).parent
# Full size: three threads, two rows.
full = symbol(body=38, thread=20, inner=[-140, 0, 140], rows=[128, 218])
# 16 and 32 px: one thread and one row, drawn as heavy as the envelope, or nothing survives.
small = symbol(body=54, thread=38, inner=[0], rows=[170])
# 16 px: there is room for the envelope only.
tiny = symbol(body=70, thread=0, inner=[], rows=[])
(here / "icon-tiny.svg").write_text(tile(tiny))
(here / "icon.svg").write_text(tile(full))
(here / "icon-small.svg").write_text(tile(small))
# The mark alone, in the accent colour, for the site header and anywhere without a tile.
mark = full.replace('stroke="#FFFFFF"', f'stroke="{TOP}"')
(here / "mark.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="220 300 584 424">\n{mark}\n</svg>\n')
# The site's icon: the small drawing, cropped to the tile (browsers show it at 16 to 32 px).
site = here.parent.parent / "web" / "app" / "icon.svg"
site.write_text(tile(small).replace('viewBox="0 0 1024 1024" width="1024" height="1024"', 'viewBox="100 100 824 824"'))
print("wrote icon.svg, icon-small.svg, icon-tiny.svg, mark.svg and web/app/icon.svg")
