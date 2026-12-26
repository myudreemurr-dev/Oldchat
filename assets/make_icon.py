#!/usr/bin/env python3
"""Draws the app icon (original art, iOS 6 style). Needs Pillow. Run from anywhere."""
import os
from PIL import Image, ImageDraw, ImageFilter

S = 1024
os.chdir(os.path.dirname(os.path.abspath(__file__)))

def gradient(top, bottom, y0=0, y1=S):
    g = Image.new("RGBA", (S, S))
    d = ImageDraw.Draw(g)
    for y in range(S):
        t = min(max((y - y0) / (y1 - y0), 0), 1)
        d.line([(0, y), (S, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)) + (255,))
    return g

def bubble(box, tail):
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    d.ellipse(box, fill=255)
    d.polygon(tail, fill=255)
    return m

def put(base, mask, fill, shadow=26, offset=22):
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    moved = Image.new("L", (S, S), 0)
    moved.paste(mask, (0, offset))
    sh.putalpha(moved.filter(ImageFilter.GaussianBlur(shadow)).point(lambda v: v * 55 // 100))
    base.alpha_composite(sh)
    layer = fill.copy()
    layer.putalpha(mask)
    base.alpha_composite(layer)
    # thin light edge at the top, like a glass bead
    lower = Image.new("L", (S, S), 0)
    lower.paste(mask, (0, 9))
    edge = Image.new("L", (S, S), 0)
    edge.paste(mask, (0, 0))
    edge.paste(0, (0, 0), lower)
    light = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    light.putalpha(edge.point(lambda v: v * 8 // 10))
    base.alpha_composite(light)

icon = gradient((105, 180, 250), (8, 60, 150))
# pinstripes
stripes = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(stripes)
for x in range(0, S, 36):
    d.rectangle([x, 0, x + 17, S], fill=(255, 255, 255, 14))
icon.alpha_composite(stripes)

# green bubble behind, white bubble in front
put(icon, bubble([400, 150, 930, 600], [(800, 520), (900, 660), (680, 580)]),
    gradient((190, 245, 110), (70, 170, 30), 150, 640))
front = bubble([90, 310, 750, 830], [(230, 740), (130, 935), (420, 815)])
put(icon, front, gradient((255, 255, 255), (206, 214, 228), 310, 900))
d = ImageDraw.Draw(icon)
for x in (265, 420, 575):  # typing dots
    d.ellipse([x - 52, 518, x + 52, 622], fill=(92, 108, 135, 255))
    d.ellipse([x - 40, 532, x + 40, 618], fill=(118, 136, 166, 255))

# the classic glossy highlight on the top half
shine = Image.new("L", (S, S), 0)
ImageDraw.Draw(shine).ellipse([-420, -900, S + 420, 500], fill=255)
fade = gradient((150,) * 3, (38,) * 3, 0, 500).convert("L")
alpha = Image.new("L", (S, S), 0)
alpha.paste(fade, (0, 0), shine)
white = Image.new("RGBA", (S, S), (255, 255, 255, 0))
white.putalpha(alpha)
icon.alpha_composite(white)

flat = icon.convert("RGB")
flat.save("icon-1024.png")
for name, size in (("Icon.png", 57), ("Icon@2x.png", 114), ("Icon-60@2x.png", 120)):
    flat.resize((size, size), Image.LANCZOS).save(name)

# preview with the rounded corners iOS adds
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=180, fill=255)
preview = flat.convert("RGBA")
preview.putalpha(mask)
preview.resize((512, 512), Image.LANCZOS).save("preview.png")
