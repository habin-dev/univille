"""Builds the univille launcher icons, splash images and the portfolio icon from one master image.

Run from anywhere:  python3 android-app/scripts/make-icons.py   (needs Pillow)

assets/icon-foreground.png is the raccoon behind a brick wall, rendered from the app's own three.js models on a
transparent 108-unit adaptive-icon canvas. Launchers show the middle 72 units, so the bricks run past that area.
"""
from pathlib import Path
from PIL import Image, ImageDraw

APP = Path(__file__).resolve().parent.parent
RES = APP / "android" / "app" / "src" / "main" / "res"
IMAGES = APP.parent / "docs" / "images"
MASTER = Image.open(APP / "assets" / "icon-foreground.png").convert("RGBA")
TOP, BOTTOM = (74, 144, 240), (140, 200, 255)  # background gradient
APP_BG = (242, 245, 249)


def gradient(size: int) -> Image.Image:
    im = Image.new("RGBA", (size, size))
    d = ImageDraw.Draw(im)
    for y in range(size):
        t = y / max(1, size - 1)
        d.line([(0, y), (size, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)) + (255,))
    return im


def icon(size: int, shape: str = "rounded") -> Image.Image:
    """The finished icon as a launcher shows it: the middle 72/108 of the canvas, masked."""
    n = MASTER.size[0]
    c = n // 6
    full = gradient(n - 2 * c)
    full.alpha_composite(MASTER.crop((c, c, n - c, n - c)))
    if shape != "square":
        k = full.size[0] * 2
        mask = Image.new("L", (k, k), 0)
        d = ImageDraw.Draw(mask)
        if shape == "round":
            d.ellipse([0, 0, k - 1, k - 1], fill=255)
        else:
            d.rounded_rectangle([0, 0, k - 1, k - 1], radius=k * 0.22, fill=255)
        full.putalpha(mask.resize(full.size, Image.LANCZOS))
    return full.resize((size, size), Image.LANCZOS)


for name, k in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
    out = RES / f"mipmap-{name}"
    fg, legacy = round(108 * k), round(48 * k)
    MASTER.resize((fg, fg), Image.LANCZOS).save(out / "ic_launcher_foreground.png", optimize=True)
    icon(legacy).save(out / "ic_launcher.png", optimize=True)
    icon(legacy, "round").save(out / "ic_launcher_round.png", optimize=True)

# splash for Android < 12: the icon centered on the app background color (Android 12+ shows the launcher icon itself)
for folder in [p for p in RES.iterdir() if p.name.startswith("drawable") and (p / "splash.png").exists()]:
    w, h = Image.open(folder / "splash.png").size
    im = Image.new("RGBA", (w, h), APP_BG + (255,))
    art = icon(round(min(w, h) * 0.34))
    im.alpha_composite(art, ((w - art.size[0]) // 2, (h - art.size[1]) // 2))
    im.convert("RGB").save(folder / "splash.png", optimize=True)

icon(864).save(IMAGES / "icon.png", optimize=True)             # README, portfolio
icon(512, "square").save(IMAGES / "icon-store-512.png", optimize=True)  # store listings mask it themselves
print("icons and splash written to", RES)
