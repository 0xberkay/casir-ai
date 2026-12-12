"""Procedural tree textures for ÇAŞIR-AI (system python3: numpy + Pillow). Deterministic.

Writes assets/trees/textures/:
  bark_<kind>_albedo.png / bark_<kind>_normal.png   tileable, 512 x 1024 (u around trunk, v up)
      kinds: pine_lower (sarıçam, thick grey-brown plates), pine_upper (thin orange flakes),
             poplar (servi kavak, grey deep vertical fissures), willow (söğüt, criss-cross ridges)
  foliage_<species>.png   RGBA 1024 x 512 atlas: left half = single twig/spray card,
                          right half = dense clump card (for LOD1/LOD2 crowns)
      species: pine, poplar, willow, juniper
Fully procedural -> no license constraints.
"""
import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = f"{ROOT}/assets/trees/textures"
os.makedirs(OUT, exist_ok=True)


# ------------------------------------------------------------------ noise helpers
def tile_noise(w, h, gx, gy, rng):
    """Seamless value noise: random gx*gy grid, tiled 3x3, bicubic-upsampled, centre crop."""
    g = rng.random((gy, gx)).astype(np.float32)
    big = np.tile(g, (3, 3))
    img = Image.fromarray(big).resize((w * 3, h * 3), Image.BICUBIC)
    a = np.asarray(img)[h:2 * h, w:2 * w]
    return a


def fbm(w, h, gx, gy, rng, octaves=4, gain=0.5):
    out = np.zeros((h, w), np.float32)
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        out += tile_noise(w, h, gx * 2 ** o, gy * 2 ** o, rng) * amp
        tot += amp
        amp *= gain
    return out / tot


def normal_from_height(hgt, strength):
    dx = (np.roll(hgt, -1, 1) - np.roll(hgt, 1, 1)) * strength
    dy = (np.roll(hgt, -1, 0) - np.roll(hgt, 1, 0)) * strength
    n = np.stack([-dx, dy, np.ones_like(hgt)], -1)  # OpenGL convention (+Y up)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return ((n * 0.5 + 0.5) * 255).astype(np.uint8)


def save_rgb(a, name):
    Image.fromarray(np.clip(a * 255, 0, 255).astype(np.uint8)).save(f"{OUT}/{name}")
    print("ok", name)


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


# ------------------------------------------------------------------ bark
W, H = 512, 1024


def bark_plates(seed, base, furrow, gx, gy, sharp, ridge_w):
    rng = np.random.default_rng(seed)
    n = fbm(W, H, gx, gy, rng, 4)
    cross = fbm(W, H, gx * 2, max(gy // 2, 1), rng, 3)
    ridged = 1.0 - np.abs(n * 2 - 1)            # 1 on ridges of the noise
    fiss = smooth(1.0 - ridge_w, 1.0, ridged)    # thin dark fissures
    plate = 1.0 - fiss
    hgt = plate * (0.7 + 0.3 * cross) + fbm(W, H, 16, 32, rng, 3) * 0.15
    detail = fbm(W, H, 32, 64, rng, 3)
    col = np.array(base)[None, None] * (0.8 + 0.4 * detail[..., None]) * (0.85 + 0.3 * cross[..., None])
    col = col * plate[..., None] + np.array(furrow)[None, None] * fiss[..., None]
    return col, hgt * sharp


def make_bark():
    # sarıçam lower trunk: thick grey-brown plates with reddish edges, deep furrows
    col, hgt = bark_plates(11, (0.40, 0.33, 0.28), (0.10, 0.07, 0.055), 5, 3, 6.0, 0.22)
    rng = np.random.default_rng(12)
    red = smooth(0.55, 0.8, fbm(W, H, 6, 6, rng, 3))[..., None]
    col = col * (1 - red * 0.35) + red * 0.35 * np.array([0.55, 0.32, 0.22])
    save_rgb(col, "bark_pine_lower_albedo.png")
    Image.fromarray(normal_from_height(hgt, 2.5)).save(f"{OUT}/bark_pine_lower_normal.png")
    # sarıçam upper trunk: thin papery orange flakes, mostly horizontal tears
    rng = np.random.default_rng(21)
    flakes = fbm(W, H, 12, 40, rng, 4)
    tears = smooth(0.6, 0.75, fbm(W, H, 4, 60, rng, 2))
    base = np.array([0.70, 0.46, 0.31])
    light = np.array([0.82, 0.63, 0.48])
    col = base[None, None] * (0.85 + 0.25 * flakes[..., None])
    col = col * (1 - tears[..., None] * 0.6) + light * tears[..., None] * 0.6
    col *= (0.92 + 0.12 * fbm(W, H, 40, 80, rng, 2))[..., None]
    save_rgb(col, "bark_pine_upper_albedo.png")
    Image.fromarray(normal_from_height(flakes * 1.5 + tears * 0.8, 2.0)).save(f"{OUT}/bark_pine_upper_normal.png")
    # kavak, trunk base: dark grey, deep narrow vertical fissures
    col, hgt = bark_plates(31, (0.34, 0.33, 0.31), (0.07, 0.065, 0.06), 9, 2, 5.0, 0.30)
    save_rgb(col, "bark_poplar_lower_albedo.png")
    Image.fromarray(normal_from_height(hgt, 2.5)).save(f"{OUT}/bark_poplar_lower_normal.png")
    make_white_poplar()
    # ak söğüt: brown-grey, interlacing (criss-cross) ridges
    col, hgt = bark_plates(41, (0.38, 0.34, 0.29), (0.09, 0.075, 0.06), 7, 4, 6.0, 0.30)
    save_rgb(col, "bark_willow_albedo.png")
    Image.fromarray(normal_from_height(hgt, 2.8)).save(f"{OUT}/bark_willow_normal.png")


def make_white_poplar():
    """Ak kavak style bark: chalky white-grey, black diamond-shaped marks (branch scars),
    rows of short dark horizontal lenticels, faint greenish-grey mottling."""
    rng = np.random.default_rng(51)
    r = random.Random(51)
    mott = fbm(W, H, 6, 10, rng, 4)
    base = np.array([0.80, 0.80, 0.76])[None, None] * (0.86 + 0.2 * mott[..., None])
    green = smooth(0.55, 0.8, fbm(W, H, 5, 8, rng, 3))[..., None]
    base = base * (1 - green * 0.25) + np.array([0.62, 0.66, 0.58]) * green * 0.25
    img = Image.fromarray((np.clip(base, 0, 1) * 255).astype(np.uint8))
    hm = Image.new("L", (W, H), 128)
    d = ImageDraw.Draw(img)
    dh = ImageDraw.Draw(hm)

    def wrap_draw(fn, x, *args):
        for ox in (-W, 0, W):  # draw wrapped copies so the texture tiles around the trunk
            fn(x + ox, *args)

    # lenticels: short dark horizontal dashes
    for i in range(900):
        x, y = r.uniform(0, W), r.uniform(0, H)
        ln, th = r.uniform(4, 16), r.choice((1, 2, 2, 3))
        c = int(r.uniform(35, 80))
        wrap_draw(lambda xx, yy=y: (d.line([(xx, yy), (xx + ln, yy + r.uniform(-1, 1))], fill=(c, c, c - 3), width=th),
                                    dh.line([(xx, yy), (xx + ln, yy)], fill=70, width=th)), x)
    # black diamond scars, some with a chevron "eyebrow" above
    for i in range(26):
        x, y = r.uniform(0, W), r.uniform(0, H)
        w, h = r.uniform(14, 46), r.uniform(18, 60)
        c = int(r.uniform(12, 40))
        def diamond(xx, yy=y, w=w, h=h, c=c):
            pts = [(xx, yy - h / 2), (xx + w / 2, yy), (xx, yy + h / 2), (xx - w / 2, yy)]
            pts = [(px + r.uniform(-3, 3), py + r.uniform(-3, 3)) for px, py in pts]
            d.polygon(pts, fill=(c, c, c))
            dh.polygon(pts, fill=40)
            if r.random() < 0.5:
                d.line([(xx - w * 0.9, yy - h * 0.25), (xx, yy - h * 0.75), (xx + w * 0.9, yy - h * 0.25)], fill=(c + 15, c + 15, c + 12), width=3)
        wrap_draw(diamond, x)
    # a few rough dark crack patches
    for i in range(10):
        x, y = r.uniform(0, W), r.uniform(0, H)
        def crack(xx, yy=y):
            pts = [(xx, yy)]
            for k in range(6):
                pts.append((pts[-1][0] + r.uniform(-4, 4), pts[-1][1] + r.uniform(8, 20)))
            d.line(pts, fill=(45, 44, 42), width=r.choice((2, 3, 4)))
            dh.line(pts, fill=50, width=3)
        wrap_draw(crack, x)
    img = img.filter(ImageFilter.GaussianBlur(0.6))
    img.save(f"{OUT}/bark_poplar_albedo.png")
    print("ok bark_poplar_albedo.png")
    h = np.asarray(hm.filter(ImageFilter.GaussianBlur(1.5))).astype(np.float32) / 255.0 + mott * 0.25
    Image.fromarray(normal_from_height(h, 3.0)).save(f"{OUT}/bark_poplar_normal.png")


# ------------------------------------------------------------------ foliage
S = 1024  # supersampled card size, downsampled to 512


def jitter(c, r, amt):
    return tuple(int(np.clip((ch + r.uniform(-amt, amt)) * 255, 0, 255)) for ch in c) + (255,)


def draw_pine_twig(d, r, ox, oy, sc, ang):
    """Scots pine shoot: woody twig with paired needles (4-7 cm) all round it."""
    L = 0.85 * S * sc
    pts = []
    for i in range(30):
        t = i / 29
        a = ang + math.sin(t * 2.5) * 0.08
        pts.append((ox + math.sin(a) * L * t, oy - math.cos(a) * L * t))
    d.line(pts, fill=(70, 48, 30, 255), width=max(2, int(7 * sc)))
    for i in range(110):
        t = r.uniform(0.04, 1.0)
        x, y = pts[int(t * 29)]
        side = r.choice((-1, 1))
        a = ang + side * r.uniform(0.35, 1.1) - 0.15 * (1 - t)
        nl = S * sc * r.uniform(0.17, 0.26) * (0.6 + 0.4 * math.sin(math.pi * min(t * 1.2, 1)))
        for k in (0, 1):  # needle pairs
            aa = a + k * r.uniform(0.05, 0.15) * side
            ex, ey = x + math.sin(aa) * nl, y - math.cos(aa) * nl
            col = jitter((0.16, 0.27, 0.18), r, 0.045)
            d.line([(x, y), (ex, ey)], fill=col, width=max(2, int(4 * sc)))


def leaf_poly(cx, cy, length, width, ang, shape):
    pts = []
    for i in range(14):
        t = i / 13
        if shape == "delta":   # Populus nigra: broad base, acuminate tip
            w = width * (math.sin(math.pi * t) ** 0.6) * (1.25 - t)
        elif shape == "lance":  # Salix alba: narrow lanceolate
            w = width * math.sin(math.pi * t) ** 0.9
        else:
            w = width * math.sin(math.pi * t)
        pts.append((t * length, w))
    outline = pts + [(x, -y) for x, y in reversed(pts)]
    ca, sa = math.cos(ang), math.sin(ang)
    return [(cx + x * sa - y * ca * 0, cy - x * ca) if False else
            (cx + x * sa + y * ca, cy - x * ca + y * sa) for x, y in outline]


def draw_leafy_spray(d, r, ox, oy, sc, ang, kind):
    L = 0.85 * S * sc
    pts = [(ox + math.sin(ang + math.sin(t * 2) * 0.1) * L * t, oy - math.cos(ang) * L * t)
           for t in np.linspace(0, 1, 24)]
    d.line(pts, fill=(80, 70, 50, 255), width=max(2, int(5 * sc)))
    n = 26 if kind == "poplar" else 34
    for i in range(n):
        t = r.uniform(0.1, 1.0)
        x, y = pts[int(t * 23)]
        side = r.choice((-1, 1))
        a = ang + side * r.uniform(0.4, 1.2)
        if kind == "poplar":
            ln, wd, shape = S * sc * r.uniform(0.13, 0.18), S * sc * r.uniform(0.06, 0.085), "delta"
            col = jitter((0.27, 0.42, 0.13) if r.random() < 0.6 else (0.38, 0.50, 0.20), r, 0.05)
            px, py = x + math.sin(a) * S * sc * 0.04, y - math.cos(a) * S * sc * 0.04  # petiole
            d.line([(x, y), (px, py)], fill=(90, 110, 50, 255), width=max(1, int(3 * sc)))
            x, y = px, py
        else:
            ln, wd, shape = S * sc * r.uniform(0.16, 0.24), S * sc * r.uniform(0.018, 0.026), "lance"
            col = jitter((0.40, 0.48, 0.34) if r.random() < 0.5 else (0.28, 0.38, 0.22), r, 0.04)
        poly = leaf_poly(x, y, ln, wd, a, shape)
        d.polygon(poly, fill=col)
        # midrib
        d.line([(x, y), (x + math.sin(a) * ln * 0.9, y - math.cos(a) * ln * 0.9)],
               fill=tuple(int(c * 1.15) for c in col[:3]) + (255,), width=max(1, int(2 * sc)))


def draw_juniper(d, r, ox, oy, sc, ang):
    """Juniperus: stiff spiny sprigs in whorls of three, blue-green, a few dark blue berries."""
    L = 0.8 * S * sc
    pts = [(ox + math.sin(ang) * L * t, oy - math.cos(ang) * L * t) for t in np.linspace(0, 1, 20)]
    d.line(pts, fill=(85, 60, 45, 255), width=max(2, int(6 * sc)))
    for i in range(26):
        t = r.uniform(0.05, 0.97)
        x, y = pts[int(t * 19)]
        a = ang + r.choice((-1, 1)) * r.uniform(0.4, 1.0)
        bl = S * sc * r.uniform(0.15, 0.3)
        bx, by = x + math.sin(a) * bl, y - math.cos(a) * bl
        d.line([(x, y), (bx, by)], fill=(70, 70, 50, 255), width=max(1, int(3 * sc)))
        for k in range(38):
            u = r.uniform(0, 1)
            sx, sy = x + (bx - x) * u, y + (by - y) * u
            aa = a + r.choice((-1, 1)) * r.uniform(0.5, 0.9)
            nl = S * sc * r.uniform(0.04, 0.075)
            col = jitter((0.24, 0.36, 0.30), r, 0.05)
            d.line([(sx, sy), (sx + math.sin(aa) * nl, sy - math.cos(aa) * nl)], fill=col, width=max(1, int(3 * sc)))
        if r.random() < 0.3:
            br = S * sc * 0.018
            d.ellipse([bx - br, by - br, bx + br, by + br], fill=(52, 66, 96, 255))


def bleed(img):
    """Spread leaf colour into transparent texels so mipmaps don't get dark fringes."""
    a = np.asarray(img).astype(np.float32) / 255.0
    rgb, al = a[..., :3], a[..., 3:4]
    acc, wacc = rgb * al, al.copy()
    for rad in (2, 6, 16, 40):
        blur = lambda x: np.asarray(Image.fromarray((x * 255).astype(np.uint8) if x.shape[-1] != 1 else (x[..., 0] * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(rad))).astype(np.float32) / 255.0
        b_rgb = np.stack([blur(acc[..., i:i + 1]) for i in range(3)], -1)
        b_w = blur(wacc)[..., None]
        fill = (wacc < 0.5)[..., 0]
        safe = np.maximum(b_w, 1e-4)
        acc[fill] = (b_rgb / safe)[fill] * 1.0
        wacc[fill] = np.where(b_w[fill] > 1e-3, 1.0, 0.0)
        acc = np.where(wacc > 0, acc if True else acc, acc)
    out_rgb = np.where(al > 0.5, rgb, acc)
    out = np.concatenate([out_rgb, al], -1)
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8))


def card(kind, seed, clump):
    r = random.Random(seed)
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if not clump:
        sprays = [(S * 0.5, S * 0.97, 1.0, 0.0)]
        if kind in ("pine", "juniper"):
            sprays += [(S * 0.5, S * 0.75, 0.6, -0.7), (S * 0.5, S * 0.7, 0.6, 0.75)]
    else:
        sprays = []
        for i in range(16):
            a = r.uniform(-1.3, 1.3)
            rad = r.uniform(0.05, 0.25) * S
            sprays.append((S * 0.5 + math.sin(a) * rad * 0.6, S * 0.82 - r.uniform(0, 0.35) * S, r.uniform(0.38, 0.55), a))
    for (ox, oy, sc, ang) in sprays:
        if kind == "pine":
            draw_pine_twig(d, r, ox, oy, sc, ang)
        elif kind == "juniper":
            draw_juniper(d, r, ox, oy, sc, ang)
        else:
            draw_leafy_spray(d, r, ox, oy, sc, ang, kind)
    img = img.resize((S // 2, S // 2), Image.LANCZOS)
    return img


def make_foliage():
    for i, kind in enumerate(["pine", "poplar", "willow", "juniper"]):
        atlas = Image.new("RGBA", (S, S // 2), (0, 0, 0, 0))
        atlas.paste(card(kind, 100 + i, False), (0, 0))
        atlas.paste(card(kind, 200 + i, True), (S // 2, 0))
        bleed(atlas).save(f"{OUT}/foliage_{kind}.png")
        print("ok", f"foliage_{kind}.png")


if __name__ == "__main__":
    make_bark()
    make_foliage()
