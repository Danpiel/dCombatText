"""Draws the addon icon (Media/icon.tga, 64x64) and the project logo (.github/logo.png, 400x400).

An icon in the manner of the game's own: a full square, painted light from the upper left, a dark
outline round the subject. The golden number of a critical hit bursts out in front of two crossed
swords (the ones the addon shows as a fight begins), with the green cross of a heal beside it.
Nothing is taken from the game's art or from a font. Run from the repository root with Pillow and
numpy installed:
    python3 tools/make_icon.py [root] [preview.png]
"""

import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = sys.argv[1] if len(sys.argv) > 1 else "."
PREVIEW = sys.argv[2] if len(sys.argv) > 2 else None
N = 1024  # drawing size; scaled down at the end
RNG = np.random.default_rng(16001)

Y, X = np.mgrid[0:N, 0:N].astype(np.float32) / (N - 1)

# Light comes from the upper left: 1 there, 0 at the lower right.
LIGHT = np.clip(1.15 - (X * 0.55 + Y * 0.75), 0, 1)


def as_field(img):
    return np.asarray(img, dtype=np.float32) / 255


def as_image(field):
    return Image.fromarray(np.clip(field * 255, 0, 255).astype(np.uint8))


def polygon(points, holes=()):
    img = Image.new("L", (N, N), 0)
    draw = ImageDraw.Draw(img)
    draw.polygon([(x * N, y * N) for x, y in points], fill=255)
    for hole in holes:
        draw.polygon([(x * N, y * N) for x, y in hole], fill=0)
    return as_field(img)


def grow(mask, width):
    """The mask, wider by width (of the picture's size) on every side, with round corners."""
    img = as_image(mask)
    left = int(width * N)
    while left > 0:
        step = min(left, 4)
        img = img.filter(ImageFilter.MaxFilter(step * 2 + 1))
        left -= step
    return np.clip((blur(as_field(img), width * N * 0.35) - 0.5) * 12 + 0.5, 0, 1)


def blur(field, radius):
    return as_field(as_image(field).filter(ImageFilter.GaussianBlur(radius)))


def noise(scale, amount):
    """Smooth noise in [-amount, amount]: random cells blown up."""
    cells = max(2, int(N / scale))
    small = as_image(RNG.random((cells, cells)).astype(np.float32))
    return (as_field(small.resize((N, N), Image.BICUBIC)) - 0.5) * 2 * amount


def over(base, color, alpha):
    """Paints color (an RGB triple or an N x N x 3 field) over base where alpha says."""
    a = np.clip(alpha, 0, 1)[..., None]
    return base * (1 - a) + np.asarray(color, dtype=np.float32) * a


def ramp(t, *colors):
    """The colour at t (0..1) of a row of colours."""
    stops = np.linspace(0, 1, len(colors))
    t = np.clip(t, 0, 1)
    return np.stack([np.interp(t, stops, [c[i] for c in colors]) for i in range(3)], axis=-1).astype(np.float32)


def bevel(mask, size):
    """How much each point of a raised shape faces the light: about -1 to 1."""
    height = blur(mask, size)
    dy, dx = np.gradient(height)
    return np.clip((dx * 0.6 + dy * 0.8) * size * 3.2, -1, 1) * mask


def background():
    r = np.sqrt((X - 0.5) ** 2 + (Y - 0.47) ** 2)
    img = ramp(np.clip(1 - r / 0.72, 0, 1) ** 1.3, (10, 5, 8), (62, 14, 14), (150, 42, 16))
    img = img + noise(140, 12)[..., None] + noise(14, 4)[..., None]
    # Brushed streaks, as painted backgrounds have.
    img += ((blur(RNG.random((N, N)).astype(np.float32), 6) - 0.5) * 28)[..., None]
    return img


def sword(img, angle):
    """A sword through the middle, its point up, leaning by angle degrees."""
    a = math.radians(angle)
    c, s = math.cos(a), math.sin(a)

    def place(points):  # (along: up the blade from the middle, across) to the picture
        return [(0.5 + across * c + along * s, 0.5 + across * s - along * c) for along, across in points]

    across = (X - 0.5) * c + (Y - 0.5) * s
    along = (X - 0.5) * s - (Y - 0.5) * c

    blade = polygon(place([(-0.36, -0.040), (0.47, -0.040), (0.60, 0.0), (0.47, 0.040), (-0.36, 0.040)]))
    guard = polygon(place([(-0.385, -0.150), (-0.325, -0.165), (-0.335, 0.0), (-0.325, 0.165), (-0.385, 0.150), (-0.400, 0.0)]))
    grip = polygon(place([(-0.390, -0.024), (-0.390, 0.024), (-0.530, 0.024), (-0.530, -0.024)]))
    pommel = polygon(place([(-0.520 + 0.042 * math.sin(k * math.pi / 8), 0.042 * math.cos(k * math.pi / 8)) for k in range(16)]))

    whole = np.maximum.reduce([blade, guard, grip, pommel])
    img = over(img, (8, 4, 6), blur(grow(whole, 0.016), 3) * 0.96)

    # Two faces along the ridge: the one toward the light is bright.
    toward = across * (1 if c * 0.6 + s * 0.8 < 0 else -1) > 0
    t = np.where(toward, 0.80, 0.40) + LIGHT * 0.22 - 0.1 + noise(24, 0.05) + np.sin(along * 60) * 0.02
    ridge = np.clip(1 - np.abs(across) / 0.005, 0, 1)
    img = over(img, ramp(t + ridge * 0.25, (34, 38, 52), (112, 122, 142), (196, 206, 220), (252, 254, 255)), blade)
    leather = 0.45 + 0.35 * np.sin(along * 210) + LIGHT * 0.2
    img = over(img, ramp(leather, (26, 12, 8), (96, 48, 26), (150, 92, 52)), grip)
    metal = np.clip(guard + pommel, 0, 1)
    img = over(img, ramp(0.45 + bevel(metal, 9) * 0.5 + LIGHT * 0.2, (70, 38, 8), (176, 118, 34), (240, 194, 88), (255, 244, 190)), metal)
    return img


def burst(img):
    """The blow: rays of fire and a hot middle."""
    points = []
    spikes = 14
    for k in range(spikes * 2):
        a = math.pi * k / spikes - 0.35
        r = (0.47 if k % 4 == 0 else 0.36) if k % 2 == 0 else 0.20
        points.append((0.5 + r * math.cos(a) * 1.05, 0.5 + r * math.sin(a) * 0.92))
    star = polygon(points)
    r = np.sqrt(((X - 0.5) / 1.05) ** 2 + ((Y - 0.5) / 0.92) ** 2)
    img = img + np.array([255, 96, 20], np.float32) * (blur(star, 46) * 0.75)[..., None]
    fire = ramp(1 - r / 0.46 + noise(50, 0.06), (176, 26, 8), (240, 92, 14), (255, 176, 40), (255, 236, 150))
    return over(img, fire, blur(star, 5) * 0.94)


FOUR = ([(0.50, 0.0), (0.86, 0.0), (0.86, 0.60), (1.0, 0.60), (1.0, 0.82), (0.86, 0.82), (0.86, 1.0), (0.56, 1.0),
         (0.56, 0.82), (0.0, 0.82), (0.0, 0.62)],
        [[(0.56, 0.60), (0.56, 0.30), (0.29, 0.60)]])
TWO = ([(0.02, 0.36), (0.02, 0.26), (0.09, 0.10), (0.26, 0.0), (0.72, 0.0), (0.91, 0.10), (0.98, 0.27), (0.94, 0.44),
        (0.82, 0.55), (0.50, 0.77), (0.99, 0.77), (0.99, 1.0), (0.02, 1.0), (0.02, 0.79), (0.58, 0.42), (0.66, 0.31),
        (0.61, 0.23), (0.40, 0.23), (0.33, 0.29), (0.33, 0.36)],
       [])


def number(img):
    """The number of a critical hit: chiselled gold with a heavy outline, leaning and rising to the right."""
    a = math.radians(-7)

    def place(points, left, width):
        out = []
        for x, y in points:
            x, y = left + x * width, (y - 0.5) * 0.50
            x -= y * 0.16  # (italic)
            out.append((0.485 + x * math.cos(a) - y * math.sin(a), 0.475 + x * math.sin(a) + y * math.cos(a)))
        return out

    mask = np.zeros((N, N), np.float32)
    for (outline, holes), left in ((FOUR, -0.385), (TWO, 0.030)):
        mask = np.maximum(mask, polygon(place(outline, left, 0.375), [place(h, left, 0.375) for h in holes]))

    edge = grow(mask, 0.030)
    img = over(img, (0, 0, 0), np.roll(blur(edge, 16), (16, 12), (0, 1)) * 0.65)
    img = over(img, (30, 8, 4), edge)
    img = over(img, (132, 30, 8), grow(mask, 0.012))
    top = np.clip((Y - 0.20) / 0.55, 0, 1)
    face = ramp(1 - top, (232, 104, 10), (255, 176, 24), (255, 222, 60), (255, 246, 150))
    face = face + (bevel(mask, 12) * 80)[..., None] + noise(18, 7)[..., None]
    return over(img, np.clip(face, 0, 255), mask)


def heal(img):
    """The green cross of a heal, low on the right."""
    cx, cy, arm, half = 0.800, 0.800, 0.125, 0.044
    cross = polygon([(cx - half, cy - arm), (cx + half, cy - arm), (cx + half, cy - half), (cx + arm, cy - half),
                     (cx + arm, cy + half), (cx + half, cy + half), (cx + half, cy + arm), (cx - half, cy + arm),
                     (cx - half, cy + half), (cx - arm, cy + half), (cx - arm, cy - half), (cx - half, cy - half)])
    img = img + np.array([40, 220, 70], np.float32) * (blur(cross, 34) * 0.7)[..., None]
    img = over(img, (3, 22, 8), grow(cross, 0.026))
    t = np.clip((cy + arm - Y) / (2 * arm), 0, 1)
    face = ramp(t, (22, 140, 40), (62, 214, 74), (176, 255, 150)) + (bevel(cross, 10) * 70)[..., None]
    return over(img, np.clip(face, 0, 255), cross)


def draw():
    img = background()
    img = sword(img, -45)
    img = sword(img, 45)
    img = burst(img)
    img = number(img)
    img = heal(img)

    # Vignette and a darker rim, like the game's icons.
    r = np.sqrt((X - 0.5) ** 2 + (Y - 0.5) ** 2)
    img = img * np.clip(1.10 - r ** 2 * 0.7, 0.35, 1)[..., None]
    rim = np.minimum(np.minimum(X, 1 - X), np.minimum(Y, 1 - Y))
    img = img * np.clip(0.55 + rim * 12, 0.55, 1)[..., None]
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))


def main():
    art = draw()
    icon = art.resize((64, 64), Image.LANCZOS).filter(ImageFilter.UnsharpMask(radius=1, percent=60, threshold=1))
    icon.convert("RGBA").save(os.path.join(ROOT, "Media", "icon.tga"))
    logo = art.resize((400, 400), Image.LANCZOS)
    logo.save(os.path.join(ROOT, ".github", "logo.png"), optimize=True)
    if PREVIEW:
        # The sizes the game shows it at: the addon list, the minimap button, the addon menu.
        sheet = Image.new("RGB", (720, 400), (30, 30, 30))
        sheet.paste(logo, (0, 0))
        x = 416
        for size in (128, 64, 32, 16):
            sheet.paste(icon.resize((size, size), Image.LANCZOS if size < 64 else Image.NEAREST), (x, 0))
            x += size + 16
        sheet.save(PREVIEW)


if __name__ == "__main__":
    main()
