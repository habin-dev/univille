"""Draws the 우리캠 launcher icon and splash images (a small brick campus building on a sky tile).

Run from android-app/:  python3 scripts/make-icons.py
Writes into android/app/src/main/res. Replace with designer assets later.
"""
from pathlib import Path
from PIL import Image, ImageDraw

RES = Path(__file__).resolve().parent.parent / "android" / "app" / "src" / "main" / "res"
SKY, SKY_LOW = (173, 222, 248), (143, 205, 240)
NAVY, PAPER, BRICK, BRICK_D, SUN, CORAL, GRASS = (29, 44, 80), (255, 253, 247), (217, 117, 75), (184, 92, 56), (255, 240, 150), (239, 132, 101), (126, 200, 120)


def building(size: int) -> Image.Image:
    """Transparent square with the building drawn inside the adaptive-icon safe zone (center ~60%)."""
    s = size / 108  # design on a 108-unit adaptive-icon grid
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    r = lambda x0, y0, x1, y1: [x0 * s, y0 * s, x1 * s, y1 * s]
    # ground
    d.rounded_rectangle(r(28, 72, 80, 79), radius=3.5 * s, fill=GRASS)
    # body
    d.rounded_rectangle(r(34, 46, 74, 74), radius=4 * s, fill=PAPER, outline=NAVY, width=max(1, round(2.2 * s)))
    # brick courses on the body
    for row, y in enumerate((52, 58, 64)):
        off = 0 if row % 2 == 0 else 5
        for x in range(36 + off, 72, 10):
            d.rounded_rectangle(r(x, y, min(x + 8, 72), y + 4), radius=1.2 * s, fill=BRICK)
    # door
    d.rounded_rectangle(r(48, 60, 60, 74), radius=5 * s, fill=NAVY)
    # roof
    d.polygon([(30 * s, 48 * s), (54 * s, 30 * s), (78 * s, 48 * s)], fill=CORAL, outline=NAVY)
    d.line([(30 * s, 48 * s), (54 * s, 30 * s), (78 * s, 48 * s)], fill=NAVY, width=max(1, round(2.2 * s)), joint="curve")
    # round window in the gable
    d.ellipse(r(50, 37, 58, 45), fill=SUN, outline=NAVY, width=max(1, round(1.6 * s)))
    # flag
    d.line([(54 * s, 30 * s), (54 * s, 20 * s)], fill=NAVY, width=max(1, round(2 * s)))
    d.polygon([(54 * s, 20 * s), (63 * s, 23 * s), (54 * s, 26 * s)], fill=BRICK_D)
    return im


def sky_tile(size: int) -> Image.Image:
    im = Image.new("RGBA", (size, size))
    d = ImageDraw.Draw(im)
    for y in range(size):
        t = y / max(1, size - 1)
        d.line([(0, y), (size, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(SKY, SKY_LOW)))
    # a soft sun
    d.ellipse([size * 0.70, size * 0.12, size * 0.86, size * 0.28], fill=SUN)
    return im


def masked(im: Image.Image, round_mask: bool) -> Image.Image:
    size = im.size[0]
    mask = Image.new("L", (size, size), 0)
    md = ImageDraw.Draw(mask)
    if round_mask:
        md.ellipse([0, 0, size - 1, size - 1], fill=255)
    else:
        md.rounded_rectangle([0, 0, size - 1, size - 1], radius=size * 0.22, fill=255)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(im, (0, 0), mask)
    return out


DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}

for name, k in DENSITIES.items():
    legacy = round(48 * k)
    fg = round(108 * k)
    # adaptive foreground (background is a flat color, see values/ic_launcher_background.xml)
    building(fg).save(RES / f"mipmap-{name}" / "ic_launcher_foreground.png")
    # legacy icons for Android < 8: render big, then downscale for clean edges
    big = 432
    tile = sky_tile(big)
    tile.alpha_composite(building(big))
    for fname, rnd in (("ic_launcher.png", False), ("ic_launcher_round.png", True)):
        masked(tile, rnd).resize((legacy, legacy), Image.LANCZOS).save(RES / f"mipmap-{name}" / fname)

# splash (legacy pre-Android-12 launch background): building centered on the app background color
BG = (242, 245, 249)
for folder in [p for p in RES.iterdir() if p.name.startswith("drawable") and (p / "splash.png").exists()]:
    w, h = Image.open(folder / "splash.png").size
    im = Image.new("RGBA", (w, h), BG + (255,))
    b = min(w, h) * 0.5
    art = building(round(b * 108 / 60))  # building occupies ~60/108 of its canvas
    im.alpha_composite(art, (round((w - art.size[0]) / 2), round((h - art.size[1]) / 2)))
    im.convert("RGB").save(folder / "splash.png")

print("icons and splash written to", RES)
