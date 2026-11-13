#!/usr/bin/env python3
"""Erzeugt das App-Icon (PNG in mehreren Größen) für die NanoSipeed IDE.
Motiv: ein FPGA-Chip mit Logikzellen-Raster, passend zum App-Theme.
Benötigt nur Pillow (PIL). Aufruf: python3 build/make-icon.py
"""
import os
from PIL import Image, ImageDraw

SS = 4                      # Supersampling für weiche Kanten
OUT_DIR = os.path.dirname(os.path.abspath(__file__))

BG_BODY   = (27, 35, 48, 255)
BG_DIE    = (16, 20, 27, 255)
ACCENT    = (45, 108, 223, 255)      # #2d6cdf
PIN       = (139, 151, 168, 255)     # #8b97a8
GREEN     = (88, 211, 155, 255)      # #58d39b
GRID      = (45, 108, 223, 130)


def render(target):
    S = target * SS
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    m = S * 0.165                      # Rand des Chip-Körpers
    body = [m, m, S - m, S - m]
    r = S * 0.11

    # Pins (je 4 pro Seite), ragen aus dem Körper heraus
    pin_len = S * 0.055
    pin_w = S * 0.045
    pr = pin_w * 0.4
    span = (S - 2 * m)
    for i in range(4):
        c = m + span * (i + 1) / 5.0
        # oben / unten
        d.rounded_rectangle([c - pin_w / 2, m - pin_len, c + pin_w / 2, m + S * 0.01],
                            radius=pr, fill=PIN)
        d.rounded_rectangle([c - pin_w / 2, S - m - S * 0.01, c + pin_w / 2, S - m + pin_len],
                            radius=pr, fill=PIN)
        # links / rechts
        d.rounded_rectangle([m - pin_len, c - pin_w / 2, m + S * 0.01, c + pin_w / 2],
                            radius=pr, fill=PIN)
        d.rounded_rectangle([S - m - S * 0.01, c - pin_w / 2, S - m + pin_len, c + pin_w / 2],
                            radius=pr, fill=PIN)

    # Chip-Körper
    d.rounded_rectangle(body, radius=r, fill=BG_BODY, outline=ACCENT, width=int(S * 0.013))

    # Markierungs-Punkt (Pin-1-Kennung) oben links
    dot_r = S * 0.028
    dc = m + S * 0.075
    d.ellipse([dc - dot_r, dc - dot_r, dc + dot_r, dc + dot_r], fill=ACCENT)

    # Die (innerer Bereich)
    dm = S * 0.325
    die = [dm, dm, S - dm, S - dm]
    d.rounded_rectangle(die, radius=S * 0.03, fill=BG_DIE,
                        outline=ACCENT, width=int(S * 0.009))

    # Logikzellen-Raster im Die
    x0, y0, x1, y1 = die
    n = 3
    for i in range(1, n):
        x = x0 + (x1 - x0) * i / n
        d.line([x, y0, x, y1], fill=GRID, width=max(1, int(S * 0.004)))
        y = y0 + (y1 - y0) * i / n
        d.line([x0, y, x1, y], fill=GRID, width=max(1, int(S * 0.004)))

    # ein paar "aktive" Zellen (grün) als Leuchten
    cw = (x1 - x0) / n
    lit = [(0, 0), (1, 2), (2, 1)]
    pad = cw * 0.26
    for (cx, cy) in lit:
        ax = x0 + cx * cw + pad
        ay = y0 + cy * cw + pad
        d.rounded_rectangle([ax, ay, ax + cw - 2 * pad, ay + cw - 2 * pad],
                            radius=cw * 0.14, fill=GREEN)

    return img.resize((target, target), Image.LANCZOS)


def main():
    for size in (512, 256, 128, 64):
        im = render(size)
        im.save(os.path.join(OUT_DIR, f"icon-{size}.png"))
    # Haupt-Icon für electron-builder
    render(512).save(os.path.join(OUT_DIR, "icon.png"))
    print("Icons erzeugt:", OUT_DIR)


if __name__ == "__main__":
    main()
