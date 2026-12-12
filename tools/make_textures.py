"""Build derived textures for ÇAŞIR-AI (run with system python3: needs numpy + Pillow).

1. Packs the Poly Haven CC0 terrain maps into three vertical-strip images that Godot
   imports as Texture2DArray (albedo / normal / rough-ao-disp).
2. Procedurally paints plant (çaşır leaf, umbel flower/seed) and mushroom
   (cap, gills, stipe) textures. Fully procedural -> no license constraints.
Deterministic: fixed seeds.
"""
import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEX = f"{ROOT}/assets/materials/textures"
OUT_TERRAIN = f"{ROOT}/assets/materials/terrain"
OUT_PLANT = f"{ROOT}/assets/plants/textures"
OUT_MUSH = f"{ROOT}/assets/mushrooms/textures"
for d in (OUT_TERRAIN, OUT_PLANT, OUT_MUSH):
    os.makedirs(d, exist_ok=True)

# Terrain layer order is a contract with terrain.gdshader and surface map.
LAYERS = ["sparse_grass", "grass_ground", "brown_mud_dry", "rocky_trail_02", "rock_boulder_dry", "withered_grass"]
SIZE = 2048


def write_array_import(png_path, slices, normal=False):
    rel = "res://" + os.path.relpath(png_path, ROOT)
    txt = f"""[remap]

importer="2d_array_texture"
type="CompressedTexture2DArray"

[deps]

source_file="{rel}"

[params]

compress/mode=2
compress/high_quality={'true' if normal else 'false'}
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
slices/horizontal=1
slices/vertical={slices}
"""
    with open(png_path + ".import", "w") as f:
        f.write(txt)


def load(name, kind):
    p = f"{TEX}/{name}/{name}_{kind}_2k.jpg"
    im = Image.open(p)
    if im.size != (SIZE, SIZE):
        im = im.resize((SIZE, SIZE), Image.LANCZOS)
    return im


def pack_terrain():
    alb = Image.new("RGB", (SIZE, SIZE * len(LAYERS)))
    nor = Image.new("RGB", (SIZE, SIZE * len(LAYERS)))
    rad = Image.new("RGB", (SIZE, SIZE * len(LAYERS)))
    for i, n in enumerate(LAYERS):
        alb.paste(load(n, "diff").convert("RGB"), (0, i * SIZE))
        nor.paste(load(n, "nor_gl").convert("RGB"), (0, i * SIZE))
        r = load(n, "rough").convert("L")
        a = load(n, "ao").convert("L")
        d = load(n, "disp").convert("L")
        rad.paste(Image.merge("RGB", (r, a, d)), (0, i * SIZE))
    for im, nm, isn in ((alb, "terrain_albedo_array", False), (nor, "terrain_normal_array", True), (rad, "terrain_rad_array", False)):
        p = f"{OUT_TERRAIN}/{nm}.png"
        im.save(p, optimize=False, compress_level=6)
        write_array_import(p, len(LAYERS), isn)
        print("wrote", p)


# ---------------------------------------------------------------- helpers
def bleed_rgb(img_rgba, passes=6):
    """Fill transparent RGB with nearby colours so mipmaps don't fringe dark."""
    arr = np.asarray(img_rgba).astype(np.float32)
    rgb, a = arr[..., :3], arr[..., 3:4] / 255.0
    acc = rgb * a
    w = a.copy()
    for _ in range(passes):
        acc_i = Image.fromarray(np.clip(acc, 0, 255).astype(np.uint8))
        # cheap blur via PIL on premultiplied colour + weight
        acc = np.asarray(Image.fromarray(np.clip(acc, 0, 255).astype(np.uint8)).filter(ImageFilter.BoxBlur(4))).astype(np.float32)
        w = np.asarray(Image.fromarray((np.clip(w[..., 0], 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.BoxBlur(4))).astype(np.float32)[..., None] / 255.0
        del acc_i
    fill = acc / np.maximum(w, 1e-3)
    out = np.where(a > 0.02, rgb, fill)
    res = np.concatenate([np.clip(out, 0, 255), arr[..., 3:4]], axis=-1).astype(np.uint8)
    return Image.fromarray(res, "RGBA")


def jitter(c, rng, amt=14):
    return tuple(int(max(0, min(255, v + rng.randint(-amt, amt)))) for v in c)


def height_to_normal(h, strength=2.0):
    """h: float array 0..1 -> OpenGL normal map image."""
    gy, gx = np.gradient(h.astype(np.float32))
    nx, ny, nz = -gx * strength, gy * strength, np.ones_like(h)
    l = np.sqrt(nx * nx + ny * ny + nz * nz)
    n = np.stack([nx / l, ny / l, nz / l], -1)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8), "RGB")


def fbm_noise(size, seed, octaves=5, base=8):
    rng = np.random.default_rng(seed)
    out = np.zeros((size, size), np.float32)
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        res = base * (2 ** o)
        g = rng.random((res + 1, res + 1)).astype(np.float32)
        im = Image.fromarray((g * 255).astype(np.uint8)).resize((size, size), Image.BICUBIC)
        out += np.asarray(im).astype(np.float32) / 255.0 * amp
        tot += amp
        amp *= 0.5
    return out / tot


# ---------------------------------------------------------------- çaşır leaf
def draw_leaf(dry=False, seed=1):
    """Prangos/Ferula-like 3-pinnate leaf with linear-filiform lobes (representative)."""
    S = 4096  # supersample, final 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    dr = ImageDraw.Draw(img)
    rng = random.Random(seed)
    if dry:
        base_c, lobe_c = (112, 94, 66), (132, 112, 80)
    else:
        base_c, lobe_c = (78, 104, 46), (96, 128, 52)

    def seg(p0, p1, w, c):
        dr.line([p0, p1], fill=c + (255,), width=max(1, int(w)))

    def branch(x, y, ang, length, width, depth, col):
        # rachis subdivided so it can curve slightly
        n = 6
        pts = [(x, y)]
        a = ang
        for i in range(n):
            a += rng.uniform(-0.05, 0.05) + (0.03 if depth == 0 else 0.0)
            x += math.cos(a) * length / n
            y -= math.sin(a) * length / n
            pts.append((x, y))
        for i in range(n):
            w = width * (1 - 0.6 * i / n)
            seg(pts[i], pts[i + 1], w, jitter(col, rng, 6))
        if depth >= 3:
            return
        # pinnae along rachis, alternating sides
        k = [7, 6, 5][depth]
        for j in range(k):
            t = 0.12 + 0.85 * j / k
            idx = min(n - 1, int(t * n))
            fx = pts[idx][0] + (pts[idx + 1][0] - pts[idx][0]) * (t * n - idx)
            fy = pts[idx][1] + (pts[idx + 1][1] - pts[idx][1]) * (t * n - idx)
            for side in (-1, 1):
                if depth == 2 and rng.random() < 0.15:
                    continue
                da = side * rng.uniform(0.55, 0.95)
                sub_len = length * (0.45 if depth == 0 else 0.42) * (1.0 - 0.55 * t) * rng.uniform(0.85, 1.1)
                c = lobe_c if depth >= 1 else base_c
                branch(fx, fy, ang + da, sub_len, max(9.0, width * 0.62), depth + 1, c)
        # terminal lobe
        seg(pts[-1], (pts[-1][0] + math.cos(ang) * length * 0.15, pts[-1][1] - math.sin(ang) * length * 0.15), width * 0.5, lobe_c)

    branch(S * 0.5, S * 0.99, math.pi / 2, S * 0.95, 36, 0, base_c)
    img = img.resize((1024, 1024), Image.LANCZOS)
    return bleed_rgb(img)


def draw_umbellet(seed=3, seeds=False, dry=False):
    """Cluster of tiny five-petal yellow florets (or ribbed winged fruits)."""
    S = 2048
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    dr = ImageDraw.Draw(img)
    rng = random.Random(seed)
    cx = cy = S / 2
    for k in range(110 if seeds else 260):
        r = (rng.random() ** 0.6) * S * 0.44
        a = rng.random() * math.tau
        x, y = cx + math.cos(a) * r, cy + math.sin(a) * r
        if not seeds:
            col = jitter((222, 186, 38), rng, 18)
            pr = rng.uniform(22, 30)
            for p in range(5):
                pa = a + p * math.tau / 5
                px, py = x + math.cos(pa) * pr * 0.7, y + math.sin(pa) * pr * 0.7
                dr.ellipse([px - pr * 0.55, py - pr * 0.55, px + pr * 0.55, py + pr * 0.55], fill=col + (255,))
            dr.ellipse([x - pr * 0.35, y - pr * 0.35, x + pr * 0.35, y + pr * 0.35], fill=(196, 150, 30, 255))
        else:
            col = (150, 118, 70) if dry else (138, 140, 72)
            col = jitter(col, rng, 14)
            L, W = rng.uniform(70, 95), rng.uniform(34, 44)
            ca, sa = math.cos(a), math.sin(a)
            poly = []
            for t in range(16):
                th = t / 16 * math.tau
                ex, ey = math.cos(th) * L, math.sin(th) * W
                poly.append((x + ex * ca - ey * sa, y + ex * sa + ey * ca))
            dr.polygon(poly, fill=col + (255,))
            # ribs
            for rr in (-0.35, 0.0, 0.35):
                dr.line([(x - L * 0.8 * ca - rr * W * -sa, y - L * 0.8 * sa - rr * W * ca),
                         (x + L * 0.8 * ca - rr * W * -sa, y + L * 0.8 * sa - rr * W * ca)],
                        fill=tuple(int(v * 0.78) for v in col) + (255,), width=5)
    img = img.resize((512, 512), Image.LANCZOS)
    return bleed_rgb(img)


def stem_texture(dry=False, seed=5):
    """Ribbed (striate) stem bark, u around, v along."""
    W, H = 256, 1024
    rng = np.random.default_rng(seed)
    u = np.linspace(0, 1, W)[None, :]
    ribs = 0.5 + 0.5 * np.cos(u * math.tau * 14)
    n = fbm_noise(H, seed, 4, 4)[:, :W] if W <= H else None
    v_streak = fbm_noise(H, seed + 1, 3, 2)
    v_streak = np.asarray(Image.fromarray((v_streak * 255).astype(np.uint8)).resize((W, H))) / 255.0
    base = np.array((140, 122, 92) if dry else (116, 132, 84), np.float32)
    dark = np.array((96, 82, 62) if dry else (82, 100, 60), np.float32)
    t = (0.55 * ribs + 0.45 * v_streak)[..., None]
    col = dark + (base - dark) * t
    col += rng.normal(0, 4, col.shape)
    return Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB"), height_to_normal(ribs.repeat(H, 0) * 0.6, 3.0)


# ---------------------------------------------------------------- mushrooms
def mushroom_textures():
    S = 1024
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    cx = cy = (S - 1) / 2
    dx, dy = (xx - cx) / cx, (yy - cy) / cy
    r = np.sqrt(dx * dx + dy * dy)
    th = np.arctan2(dy, dx)
    variants = {
        # pale cream, light tan, mid brown, aged/dark (Pleurotus-like eryngii/ferulae tones)
        "cap_cream": ((214, 196, 166), (176, 150, 112)),
        "cap_tan": ((196, 168, 128), (140, 108, 72)),
        "cap_brown": ((164, 128, 90), (104, 76, 50)),
        "cap_aged": ((150, 124, 96), (92, 72, 54)),
    }
    for i, (name, (light, dark)) in enumerate(variants.items()):
        n1 = fbm_noise(S, 10 + i, 5, 4)
        n2 = fbm_noise(S, 20 + i, 4, 16)
        fib = 0.5 + 0.5 * np.sin(th * 180 + n1 * 18)  # radial fibrils
        center = np.clip(1.0 - r * 1.25, 0, 1) ** 1.5      # darker centre
        rim = np.clip((r - 0.82) / 0.18, 0, 1)            # lighter rim
        t = 0.55 + 0.25 * (n1 - 0.5) * 2 + 0.12 * (fib - 0.5) - 0.45 * center + 0.25 * rim
        t += 0.12 * (n2 - 0.5)
        if name == "cap_aged":  # cracked squamules
            cr = np.abs(np.sin(n2 * 40)) < 0.06
            t = np.where(cr & (r > 0.3), t + 0.35, t)
        t = np.clip(t, 0, 1)[..., None]
        col = np.array(dark, np.float32) + (np.array(light, np.float32) - np.array(dark, np.float32)) * t
        Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").save(f"{OUT_MUSH}/{name}_albedo.png")
    hcap = fbm_noise(S, 31, 5, 8) * 0.6 + 0.4 * (0.5 + 0.5 * np.sin(th * 180 + fbm_noise(S, 32, 3, 4) * 18))
    height_to_normal(hcap * 0.4, 4.0).save(f"{OUT_MUSH}/cap_normal.png")
    # gills: dense radial lamellae, decurrent; slightly forked
    n = fbm_noise(S, 40, 3, 8)
    lam = 0.5 + 0.5 * np.cos(th * 220 + n * 3)
    lam2 = 0.5 + 0.5 * np.cos(th * 110 + n * 3)
    g = np.where(r > 0.45, lam, lam2)
    col = np.array((172, 160, 136), np.float32) + (np.array((236, 226, 204), np.float32) - np.array((172, 160, 136), np.float32)) * g[..., None]
    Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").save(f"{OUT_MUSH}/gills_albedo.png")
    height_to_normal(g * 0.5, 6.0).save(f"{OUT_MUSH}/gills_normal.png")
    # stipe: off-white with longitudinal fibres and soil at base (v=0 bottom -> image bottom)
    W, H = 512, 1024
    f = fbm_noise(H, 50, 4, 4)
    f = np.asarray(Image.fromarray((f * 255).astype(np.uint8)).resize((W, H))) / 255.0
    stre = np.asarray(Image.fromarray((fbm_noise(H, 51, 3, 64) * 255).astype(np.uint8)).resize((W, H)).resize((W, H))) / 255.0
    stre = np.asarray(Image.fromarray((stre * 255).astype(np.uint8)).resize((W // 16, H)).resize((W, H), Image.BICUBIC)) / 255.0
    vv = np.linspace(0, 1, H)[:, None]  # 0 top of image
    soil = np.clip((vv - 0.82) / 0.18, 0, 1) * (0.6 + 0.4 * f)
    base = np.array((214, 202, 180), np.float32) * (0.86 + 0.14 * stre[..., None]) * (0.92 + 0.08 * (1 - vv))
    col = base * (1 - soil[..., None]) + np.array((120, 98, 72), np.float32) * soil[..., None]
    Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").save(f"{OUT_MUSH}/stipe_albedo.png")
    height_to_normal(stre * 0.3, 3.0).save(f"{OUT_MUSH}/stipe_normal.png")


if __name__ == "__main__":
    import sys
    what = sys.argv[1:] or ["terrain", "plants", "mushrooms"]
    if "terrain" in what:
        pack_terrain()
    if "plants" in what:
        draw_leaf(False, 1).save(f"{OUT_PLANT}/casir_leaf.png")
        draw_leaf(False, 2).save(f"{OUT_PLANT}/casir_leaf_b.png")
        draw_leaf(True, 1).save(f"{OUT_PLANT}/casir_leaf_dry.png")
        draw_umbellet(3).save(f"{OUT_PLANT}/umbel_flowers.png")
        draw_umbellet(4, seeds=True).save(f"{OUT_PLANT}/umbel_fruits.png")
        draw_umbellet(5, seeds=True, dry=True).save(f"{OUT_PLANT}/umbel_fruits_dry.png")
        for dry in (False, True):
            c, n = stem_texture(dry)
            sfx = "_dry" if dry else ""
            c.save(f"{OUT_PLANT}/stem{sfx}_albedo.png")
            n.save(f"{OUT_PLANT}/stem{sfx}_normal.png")
        print("plants ok")
    if "mushrooms" in what:
        mushroom_textures()
        print("mushrooms ok")
