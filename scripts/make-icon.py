#!/usr/bin/env python3
"""Makes Chloe's app icon from Resources/chloe-full.png (1254 x 1254) into
Resources/AppIcon-1024.png: the scene inside the picture's round frame, cropped so the frame
and its dark corners fall outside, filling the macOS icon shape edge to edge.

The shape is the standard macOS icon grid: an 824 point rounded square centered on a 1024
canvas, so macOS draws it as is and does not set it in a gray frame. The crop is 928 pixels,
so the 824 pixel shape is scaled down and never up. scripts/bundle.sh makes every icon size
from the result. Run it again only when the picture changes.

    python3 scripts/make-icon.py
"""
import math
import os

from PIL import Image, ImageChops, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources")
CANVAS = 1024
SHAPE = 824
# The share of the picture kept. The round frame's inside edge is at about 47% of the width
# from the center, and the shape's corners reach about 61% of its side, so 74% keeps the frame out.
KEEP = 0.74
SUPERSAMPLE = 4


def squircle_mask(size):
    """The macOS icon outline (a superellipse, as the continuous corners are), antialiased."""
    big = size * SUPERSAMPLE
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    half, n = big / 2, 5.0
    points = []
    for i in range(2048):
        t = 2 * math.pi * i / 2048
        c, s = math.cos(t), math.sin(t)
        x = half + half * (abs(c) ** (2 / n)) * (1 if c >= 0 else -1)
        y = half + half * (abs(s) ** (2 / n)) * (1 if s >= 0 else -1)
        points.append((x, y))
    draw.polygon(points, fill=255)
    return mask.resize((size, size), Image.LANCZOS)


def main():
    source = Image.open(os.path.join(ROOT, "chloe-full.png")).convert("RGB")
    side = source.width
    crop = round(side * KEEP)
    left = (side - crop) // 2
    scene = source.crop((left, left, left + crop, left + crop)).resize((SHAPE, SHAPE), Image.LANCZOS)
    shape = Image.new("RGBA", (SHAPE, SHAPE))
    shape.paste(scene, (0, 0))
    shape.putalpha(ImageChops.multiply(shape.getchannel("A"), squircle_mask(SHAPE)))
    icon = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    offset = (CANVAS - SHAPE) // 2
    icon.paste(shape, (offset, offset), shape)
    out = os.path.abspath(os.path.join(ROOT, "AppIcon-1024.png"))
    icon.save(out)
    print(f"{out}: {crop} pixel crop into a {SHAPE} pixel shape on {CANVAS}")


if __name__ == "__main__":
    main()
