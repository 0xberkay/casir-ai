"""ÇAŞIR-AI: non-target grassland mushrooms ("other_mushroom" class for YOLO).

Builds 19 procedural models of five species that share Erzurum-type pastures with çaşır
mantarı, each with young / mature / aged (/ damaged) stages, real lamellae and PBR
texture sets (albedo + normal + roughness). The existing çaşır mushroom assets
(assets/mushrooms/mushroom_*.glb, built by 03_assets.py) are NOT touched.

  Melanoleuca cognata   (spring cavalier)      4  cap 5-12 cm, stipe 5-10 x 0.8-1.5 cm
  Lycoperdon pratense   (meadow puffball)      3  2-4.5 cm wide, 1.5-3.5 cm tall
  Entoloma sericeum     (silky pinkgill)       4  cap 2-5 cm, stipe 2-6 x 0.3-0.7 cm
  Hygrocybe conica      (blackening waxcap)    4  cap 2-5 cm, stipe 4-10 x 0.4-1 cm
  Clitocybe rivulosa    (fool's funnel)        4  cap 2-5 cm, stipe 2-4 x 0.4-0.8 cm

Shapes, colours and sizes follow field-guide descriptions and Wikimedia Commons photos.
Each object carries glTF extras: species_id, species_name, class_id (4, project class table),
class_name / yolo_class_id ("other_mushroom" / 1), model_variant, cap_diameter_cm, height_cm.
instance_id is assigned per placed instance in Godot (AnnotationRegistry).

Run via Blender MCP `execute_blender_code_for_cli` on blender/other_mushrooms.blend:
    exec(open('/Users/notroot/casir-ai/blender/scripts/10_other_mushrooms.py').read())
or headless: blender -b blender/other_mushrooms.blend --python blender/scripts/10_other_mushrooms.py
Set RENDER_PREVIEW = True before exec to also render Blender preview sheets.
"""
import math
import os
import random
import sys

import bmesh  # noqa: F401  (kept for interactive tweaking)
import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, "/Users/notroot/casir-ai/blender/scripts")
import importlib
import common
importlib.reload(common)
from common import ROOT, ASSETS, collection, clear_collection, load_image, export_glb, tri_count  # noqa

OUT = f"{ASSETS}/mushrooms/other"
TEX = f"{OUT}/textures"
BLEND_OUT = f"{ROOT}/blender/other_mushrooms.blend"
YOLO_CLASS_ID = 1          # YOLO dataset index ("mushroom" = çaşır stays 0)
YOLO_CLASS = "other_mushroom"
REGISTRY_CLASS_ID = 4      # scripts/ml/annotation_registry.gd CLASS_IDS["other_mushroom"]
TAU = math.tau
SEGS = 40

SPECIES = {
    "melanoleuca_cognata": "Melanoleuca cognata",
    "lycoperdon_pratense": "Lycoperdon pratense",
    "entoloma_sericeum": "Entoloma sericeum",
    "hygrocybe_conica": "Hygrocybe conica",
    "clitocybe_rivulosa": "Clitocybe rivulosa",
}


# ================================================================== textures (numpy)
def _grid_sample(grid, x, y):
    h, w = grid.shape
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = x - x0
    fy = y - y0
    fx = fx * fx * (3 - 2 * fx)
    fy = fy * fy * (3 - 2 * fy)
    x0 %= w
    y0 %= h
    x1 = (x0 + 1) % w
    y1 = (y0 + 1) % h
    a, b, c, d = grid[y0, x0], grid[y0, x1], grid[y1, x0], grid[y1, x1]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(rng, x, y, cx, cy, octaves=4, gain=0.5):
    """Tileable value-noise fbm in [0,1]. x, y in [0,1) wrap at cx / cy cells."""
    tot, amp, norm = 0.0, 1.0, 0.0
    for o in range(octaves):
        k = 2 ** o
        g = rng.random((cy * k, cx * k))
        tot = tot + amp * _grid_sample(g, x * cx * k, y * cy * k)
        norm += amp
        amp *= gain
    return tot / norm


def worley(rng, x, y, cx, cy):
    """Distance (in cell units) to nearest jittered feature point; x wraps."""
    pts = rng.random((cy, cx, 2))
    gx, gy = x * cx, y * cy
    ix, iy = np.floor(gx).astype(np.int64), np.floor(gy).astype(np.int64)
    best = np.full(x.shape, 9.0)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            nx, ny = ix + dx, iy + dy
            p = pts[ny % cy, nx % cx]
            d = np.hypot(nx + p[..., 0] - gx, ny + p[..., 1] - gy)
            best = np.minimum(best, d)
    return best


def uv_grid(n):
    t = (np.arange(n) + 0.5) / n
    return np.meshgrid(t, t)  # u (cols), v (rows); row 0 = v 0 (Blender bottom row)


def polar(n):
    u, v = uv_grid(n)
    du, dv = u - 0.5, v - 0.5
    s = np.hypot(du, dv) / 0.48
    th = np.mod(np.arctan2(dv, du), TAU)
    return s, th


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def lerp(a, b, t):
    a = np.asarray(a, dtype=np.float64)
    b = np.asarray(b, dtype=np.float64)
    t = np.asarray(t, dtype=np.float64)
    if t.ndim >= 2:  # per-pixel weight -> broadcast over RGB
        t = t[..., None]
    return a + (b - a) * t


def angdiff(a, b):
    return (a - b + math.pi) % TAU - math.pi


def normal_from_height(h, k):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * h.shape[1]
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * h.shape[0]
    n = np.dstack((-dx * k, -dy * k, np.ones_like(h)))
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return n * 0.5 + 0.5


def save_png(path, rgb):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    h, w = rgb.shape[:2]
    img = bpy.data.images.new("_tmp_" + os.path.basename(path), w, h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[..., :3] = np.clip(rgb, 0.0, 1.0)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)
    # drop a stale cached copy so materials reload the new pixels
    old = bpy.data.images.get(os.path.basename(path))
    if old is not None:
        old.reload()
    return path


def write_set(name, albedo, height, rough, nstrength):
    a = save_png(f"{TEX}/{name}_albedo.png", albedo)
    nm = save_png(f"{TEX}/{name}_normal.png", normal_from_height(height, nstrength))
    rgh = np.dstack((rough, rough, np.zeros_like(rough)))  # glTF metallicRoughness: G = roughness, B = metal 0
    r = save_png(f"{TEX}/{name}_rough.png", rgh)
    return a, nm, r


def cap_texture(name, rng, n=512, *, centre, body, margin, fib=0.0, fib_freq=160, rings=0.0, ring_freq=7.0,
                hygro=0.0, black=0.0, spots=0.0, bloom=0.0, streak=0.0, rough=(0.5, 0.08), bump=1.0,
                cuts=(), wound=(0.9, 0.87, 0.78), centre_w=0.45, margin_w=0.22, grease=0.0):
    s, th = polar(n)
    x = th / TAU
    col = lerp(centre, body, smooth(0.0, centre_w, s))
    col = lerp(col, margin, smooth(1.0 - margin_w, 1.02, s))
    height = 0.0004 * fbm(rng, x, s, 32, 8, 4)
    fine = fbm(rng, x, s, 64, 16, 4)
    if fib:
        f = fbm(rng, x, s * 0.25, fib_freq, 2, 3) - 0.5
        f2 = fbm(rng, x, s * 0.25, fib_freq * 2, 2, 2) - 0.5
        ff = f + 0.6 * f2
        col = col * (1.0 + fib * 1.6 * ff)[..., None]
        height = height + fib * 0.0012 * ff
    if rings:
        warp = fbm(rng, x, s, 8, 4, 3) - 0.5
        r = 0.5 + 0.5 * np.sin(TAU * (s * ring_freq + warp * 2.6 + 0.35 * (fbm(rng, x, s, 24, 6, 2) - 0.5)))
        band = smooth(0.55, 0.95, r) * smooth(0.12, 0.35, s) * smooth(1.05, 0.85, s)
        col = lerp(col, np.asarray(body) * np.array([0.86, 0.80, 0.76]), band * rings)
        crack = smooth(0.93, 0.99, r) * (fbm(rng, x, s, 90, 12, 2) > 0.45)
        col = lerp(col, np.asarray(body) * 0.72, crack * rings * 0.8)
        height = height - rings * 0.0010 * band - rings * 0.0016 * crack
    if hygro:
        blob = fbm(rng, x, s, 6, 3, 3)
        dry = smooth(0.42, 0.62, blob + 0.25 * (1.0 - s)) * smooth(1.0, 0.75, s)
        col = lerp(col, np.minimum(np.asarray(body) * 1.45 + 0.05, 1.0), dry * hygro)
        # translucent-striate wet margin
        st = 0.5 + 0.5 * np.cos(th * 56)
        col = col * (1.0 - 0.10 * hygro * st * smooth(0.7, 0.98, s) * (1 - dry))[..., None]
    if streak:
        sk = fbm(rng, x, s * 0.2, 90, 2, 3)
        col = col * (1.0 + streak * (sk - 0.5) * 1.2)[..., None]
    if black:
        sk = fbm(rng, x, s * 0.3, 70, 3, 3)
        m = np.clip(black * (1.5 * (1.0 - s) + 0.9 * sk) - 0.55, 0.0, 1.0)
        m = smooth(0.0, 1.0, m)
        col = lerp(col, (0.055, 0.05, 0.045), m)
        rough = (rough[0] + 0.15 * black, rough[1])
    if spots:
        sp = worley(rng, x, s, 24, 6)
        mask = smooth(0.32, 0.18, sp) * (fbm(rng, x, s, 12, 4, 2) > 0.5)
        col = lerp(col, np.asarray(body) * 0.62, mask * spots)
    if bloom:
        bl = fbm(rng, x, s, 96, 24, 3)
        col = lerp(col, (0.96, 0.95, 0.93), smooth(0.45, 0.8, bl) * bloom)
    col = col * (0.93 + 0.14 * fine)[..., None]
    for t0, w, d in cuts:
        sect = smooth(w * 1.15, w * 0.7, np.abs(angdiff(th, t0)))
        edge = smooth(1.0 - d - 0.12, 1.0 - d + 0.02, s)
        col = lerp(col, wound, sect * edge * 0.85)
    rgh = np.clip(rough[0] + rough[1] * (fine - 0.5) * 2.0 - grease * smooth(0.6, 0.0, s) * 0.15, 0.05, 1.0)
    height = height + 0.0003 * fine
    return write_set(name, np.clip(col, 0, 1), height, rgh, bump * 1.0)


def gill_texture(name, rng, n=256, *, colour, edge, lines, black=0.0, cuts=(), wound=(0.9, 0.87, 0.78), rough=0.78):
    s, th = polar(n)
    x = th / TAU
    groove = 0.5 + 0.5 * np.cos(th * lines)
    col = lerp(colour, np.asarray(colour) * 0.62, smooth(0.25, 0.0, groove) * smooth(0.25, 0.6, s))
    col = lerp(col, edge, smooth(0.9, 1.0, s) * 0.6)
    fine = fbm(rng, x, s, 48, 8, 3)
    col = col * (0.92 + 0.16 * fine)[..., None]
    if black:
        sk = fbm(rng, x, s, 40, 4, 3)
        m = smooth(0.0, 1.0, np.clip(black * (0.8 * s + 0.9 * sk) - 0.5, 0.0, 1.0))
        col = lerp(col, (0.07, 0.065, 0.06), m)
    for t0, w, d in cuts:
        sect = smooth(w * 1.15, w * 0.7, np.abs(angdiff(th, t0)))
        col = lerp(col, wound, sect * smooth(1.0 - d - 0.1, 1.0 - d + 0.05, s))
    height = -0.002 * smooth(0.3, 0.0, groove) + 0.0003 * fine
    rgh = np.full(s.shape, rough) + 0.06 * (fine - 0.5)
    return write_set(name, np.clip(col, 0, 1), height, rgh, 0.6)


def stipe_texture(name, rng, n=256, *, top, base, fib_col, fib=0.6, foot=None, foot_w=0.15, black=0.0, twist=0.0,
                  rough=0.65, bloom=0.0):
    u, v = uv_grid(n)
    xu = np.mod(u + twist * v, 1.0)
    col = lerp(base, top, smooth(0.0, 0.85, v))
    if foot is not None:
        col = lerp(col, foot, smooth(foot_w, 0.0, v))
    f = fbm(rng, xu, v * 0.15, 48, 2, 3)
    fibm = smooth(0.52, 0.75, f) * fib
    col = lerp(col, fib_col, fibm)
    if bloom:
        col = lerp(col, (0.96, 0.95, 0.93), smooth(0.5, 0.8, fbm(rng, u, v, 40, 20, 3)) * bloom)
    if black:
        sk = fbm(rng, xu, v * 0.2, 30, 3, 3)
        m = smooth(0.0, 1.0, np.clip(black * (0.9 * v + 0.9 * sk) - 0.55, 0.0, 1.0))
        col = lerp(col, (0.06, 0.055, 0.05), m)
    fine = fbm(rng, u, v, 32, 32, 3)
    col = col * (0.93 + 0.14 * fine)[..., None]
    height = 0.0012 * (f - 0.5) + 0.0003 * fine
    rgh = np.full(u.shape, rough) + 0.08 * (fine - 0.5)
    return write_set(name, np.clip(col, 0, 1), height, rgh, 0.9)


def puff_texture(name, rng, n=512, *, base, spine, spines=1.0, brown=0.0, wrinkle=0.0, top_brown=0.0, rough=0.85):
    u, v = uv_grid(n)
    col = np.zeros(u.shape + (3,)) + np.asarray(base)
    # granular spines / warts (bigger on the upper head)
    d1 = worley(rng, u, v, 96, 48)
    d2 = worley(rng, u, v, 190, 95)
    head = smooth(0.25, 0.55, v)
    w1 = smooth(0.42, 0.0, d1) * head
    w2 = smooth(0.40, 0.0, d2) * (0.4 + 0.6 * head)
    warts = np.maximum(w1, w2 * 0.7) * spines
    col = lerp(col, spine, warts * 0.75)
    # areolate cracking on the upper surface (scar net where spines dropped)
    net = smooth(0.0, 0.08, np.abs(worley(rng, u, v, 30, 15) - 0.45)) if spines else np.ones(u.shape)
    col = lerp(col, np.asarray(base) * 0.88, (1 - net) * head * 0.35)
    # pinched, wrinkled base (subgleba)
    wr = fbm(rng, u, v * 0.4, 40, 3, 3)
    basew = smooth(0.32, 0.05, v)
    col = col * (1.0 - 0.18 * basew * (wr - 0.3))[..., None]
    col = lerp(col, np.asarray(base) * np.array([0.82, 0.76, 0.66]), basew * 0.5)
    if brown:
        bl = fbm(rng, u, v, 10, 6, 4)
        col = lerp(col, (0.48, 0.34, 0.2), np.clip(brown * (0.6 + 0.6 * bl), 0, 1))
    if top_brown:
        col = lerp(col, (0.62, 0.47, 0.30), smooth(0.55, 0.95, v) * top_brown)
    fine = fbm(rng, u, v, 64, 32, 4)
    col = col * (0.94 + 0.12 * fine)[..., None]
    wrinkles = fbm(rng, u, v, 20, 10, 4)
    height = 0.0016 * warts + 0.0005 * fine + wrinkle * 0.004 * (wrinkles - 0.5) + 0.002 * basew * (wr - 0.5)
    rgh = np.full(u.shape, rough) - 0.1 * warts * spines + 0.05 * (fine - 0.5)
    return write_set(name, np.clip(col, 0, 1), height, rgh, 1.2)


def gleba_texture(name, rng, n=256):
    u, v = uv_grid(n)
    sp = worley(rng, u, v, 60, 60)
    f = fbm(rng, u, v, 24, 24, 4)
    col = lerp((0.30, 0.25, 0.14), (0.47, 0.40, 0.24), f)
    col = col * (0.75 + 0.35 * smooth(0.0, 0.5, sp))[..., None]
    height = 0.0015 * smooth(0.0, 0.5, sp) + 0.001 * f
    return write_set(name, np.clip(col, 0, 1), height, np.full(u.shape, 0.95), 1.0)


# ================================================================== materials
def pbr(name, maps, two_sided=False, normal_strength=1.0, spec=0.5):
    albedo, normal, rough = maps
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    b = nt.nodes.new("ShaderNodeBsdfPrincipled")
    b.location = (-300, 0)
    nt.links.new(b.outputs[0], out.inputs[0])
    b.inputs["Specular IOR Level"].default_value = spec
    b.inputs["Metallic"].default_value = 0.0
    t = nt.nodes.new("ShaderNodeTexImage")
    t.location = (-900, 300)
    t.image = load_image(albedo)
    t.image.reload()
    nt.links.new(t.outputs["Color"], b.inputs["Base Color"])
    tr = nt.nodes.new("ShaderNodeTexImage")
    tr.location = (-900, 0)
    tr.image = load_image(rough, True)
    tr.image.reload()
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    sep.location = (-600, 0)
    nt.links.new(tr.outputs["Color"], sep.inputs[0])
    nt.links.new(sep.outputs["Green"], b.inputs["Roughness"])
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.location = (-900, -300)
    tn.image = load_image(normal, True)
    tn.image.reload()
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.location = (-600, -300)
    nm.inputs["Strength"].default_value = normal_strength
    nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs[0], b.inputs["Normal"])
    m.use_backface_culling = not two_sided
    return m


# ================================================================== mesh builder
class MB:
    def __init__(self):
        self.v, self.f, self.uv, self.mi, self.hint = [], [], [], [], []

    def add(self, p):
        self.v.append(Vector(p))
        return len(self.v) - 1

    def row(self, pts):
        return [self.add(p) for p in pts]

    def face(self, ids, uvs, mat, hint=None):
        self.f.append(list(ids))
        self.uv.append([tuple(u) for u in uvs])
        self.mi.append(mat)
        self.hint.append(hint)

    def strip(self, a, b, ua, ub, mat, hint=None):
        """a, b: closed rings of vertex ids (len segs, or len 1 for a pole); ua/ub uv lists len segs+1."""
        n = max(len(a), len(b))
        for k in range(n):
            k1 = (k + 1) % n
            hk = hint  # vector, or callable(face_centre) -> outward vector, resolved in build()
            if len(a) == 1:
                self.face([a[0], b[k], b[k1]], [ua[k], ub[k], ub[k + 1]], mat, hk)
            elif len(b) == 1:
                self.face([a[k], b[0], a[k1]], [ua[k], ub[k], ua[k + 1]], mat, hk)
            else:
                self.face([a[k], a[k1], b[k1], b[k]], [ua[k], ua[k + 1], ub[k + 1], ub[k]], mat, hk)

    def open_strip(self, a, b, ua, ub, mat):
        for k in range(len(a) - 1):
            self.face([a[k], a[k + 1], b[k + 1], b[k]], [ua[k], ua[k + 1], ub[k + 1], ub[k]], mat)

    def build(self, name, materials):
        # orient faces against their hint (outward direction) where given
        faces = []
        uvs = []
        for f, uv, h in zip(self.f, self.uv, self.hint):
            if h is not None:
                n = Vector((0, 0, 0))
                for i in range(len(f)):
                    p, q = self.v[f[i]], self.v[f[(i + 1) % len(f)]]
                    n.x += (p.y - q.y) * (p.z + q.z)
                    n.y += (p.z - q.z) * (p.x + q.x)
                    n.z += (p.x - q.x) * (p.y + q.y)
                hv = h(sum((self.v[i] for i in f), Vector()) / len(f)) if callable(h) else Vector(h)
                if n.dot(hv) < 0:
                    f, uv = f[::-1], uv[::-1]
            faces.append(f)
            uvs.append(uv)
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(p) for p in self.v], [], faces)
        uvl = me.uv_layers.new(name="UVMap")
        for poly, puv in zip(me.polygons, uvs):
            for li, u in zip(poly.loop_indices, puv):
                uvl.data[li].uv = u
        for m in materials:
            me.materials.append(m)
        for poly, mi in zip(me.polygons, self.mi):
            poly.material_index = mi
        me.validate(clean_customdata=False)
        me.shade_smooth()
        me.update()
        return me


def polar_uv(s, segs=SEGS):
    return [(0.5 + 0.48 * s * math.cos(k / segs * TAU), 0.5 + 0.48 * s * math.sin(k / segs * TAU)) for k in range(segs + 1)]


def softmin(a, b, k=0.035):
    h = max(k - abs(a - b), 0.0) / k
    return min(a, b) - h * h * k * 0.25


# ================================================================== agaric (cap + lamellae + stipe)
def agaric(name, sp, mats, seed):
    """sp keys: R, cap_z(s), thick(s), stipe_h, r_top, r_bot, [bulb, flare, bend, ecc, tilt, irregular,
    wave, wave_n, inroll, cuts[(theta, half_width, depth)], gills dict(n, depth, attach, dec)]"""
    rng = random.Random(seed)
    mb = MB()
    R = sp["R"]
    segs = SEGS
    capz, thick = sp["cap_z"], sp["thick"]
    irr = sp.get("irregular", 0.05)
    wave, wave_n = sp.get("wave", 0.0), sp.get("wave_n", 5)
    inroll = sp.get("inroll", 0.0)
    cuts = sp.get("cuts", [])
    lob = [rng.uniform(0, TAU) for _ in range(5)]
    tilt = sp.get("tilt", (0.0, 0.0))
    rot = Matrix.Rotation(tilt[0], 3, "X") @ Matrix.Rotation(tilt[1], 3, "Y")
    up = rot @ Vector((0, 0, 1))
    ecc = Vector((*sp.get("ecc", (0.0, 0.0)), 0.0))
    o = Vector((0, 0, 0))
    cap_base = o + ecc + Vector((0, 0, sp["stipe_h"]))

    def base_r(th):
        return 1.0 + irr * (0.45 * math.sin(2 * th + lob[0]) + 0.3 * math.sin(3 * th + lob[1]) + 0.15 * math.sin(5 * th + lob[2]))

    def cut(th):
        c = 0.0
        for t0, w, d in cuts:
            x = abs(angdiff(th, t0)) / w
            if x < 1.0:
                jag = 0.8 + 0.2 * math.sin(31 * th + lob[3]) * math.sin(13 * th + lob[4])
                c = max(c, d * (1.0 - x * x) ** 0.6 * jag)
        return c

    def surf(s, th, under=False):
        """Point on the top (or gill-bearing underside) surface at radial param s, angle th."""
        se = softmin(s, 1.0 - cut(th)) if cuts else s
        r = R * base_r(th) * se
        z = capz(se)
        if inroll > 0 and se > 0.78:
            k = (se - 0.78) / 0.22
            r -= R * inroll * 0.10 * k * k
            z -= R * inroll * 0.38 * k * k
        z += wave * R * math.sin(wave_n * th + lob[0]) * se ** 3
        if under:
            z -= thick(se)
        return cap_base + rot @ Vector((r * math.cos(th), r * math.sin(th), z))

    ths = [k / segs * TAU for k in range(segs)]
    # ---- cap top: pole + rings
    S_TOP = [0.06, 0.15, 0.26, 0.38, 0.5, 0.62, 0.73, 0.83, 0.91, 0.96, 1.0]
    pole = mb.row([surf(0.0, 0.0)])
    rows = [pole] + [mb.row([surf(s, th) for th in ths]) for s in S_TOP]
    ss = [0.0] + S_TOP
    for i in range(len(rows) - 1):
        mb.strip(rows[i], rows[i + 1], polar_uv(ss[i]), polar_uv(ss[i + 1]), 0, hint=tuple(up))
    # ---- underside (margin -> stipe apex), gill material
    s_st = max(sp["r_top"] / R * 1.08, 0.06)
    S_UND = [1.0, 0.95, 0.88, 0.78, 0.66, 0.53, 0.40, 0.28, 0.17]
    S_UND = [s for s in S_UND if s > s_st + 0.04] + [s_st]
    under = [rows[-1]] + [mb.row([surf(s, th, True) for th in ths]) for s in S_UND[1:]]
    for i in range(len(under) - 1):
        mb.strip(under[i], under[i + 1], polar_uv(S_UND[i]), polar_uv(S_UND[i + 1]), 1, hint=tuple(-up))
    # ---- stipe: ground -> underside apex ring
    bend = Vector((*sp.get("bend", (0.0, 0.0)), 0.0))
    apex = sum((mb.v[i] for i in under[-1]), Vector()) / segs
    n_r = 9
    st_rows, st_t = [], []
    for i in range(n_r):
        t = i / (n_r - 1)
        base_pt = o + Vector((0, 0, -0.006))
        c = base_pt.lerp(apex, t) + bend * math.sin(math.pi * t)
        rr = sp["r_bot"] + (sp["r_top"] - sp["r_bot"]) * t
        rr += sp.get("bulb", 0.0) * math.exp(-((t / 0.14) ** 2))
        rr *= 1.0 + 0.04 * math.sin(3 * t + lob[1])
        if i == n_r - 1:
            st_rows.append(under[-1])
        else:
            ring = []
            for k, th in enumerate(ths):
                wob = 1.0 + 0.03 * math.sin(2 * th + lob[2] + 4 * t)
                ring.append(c + Vector((math.cos(th) * rr * wob, math.sin(th) * rr * wob, 0)))
            st_rows.append(mb.row(ring))
        st_t.append(t)
    for i in range(n_r - 1):
        ua = [(k / segs, st_t[i]) for k in range(segs + 1)]
        ub = [(k / segs, st_t[i + 1]) for k in range(segs + 1)]
        ring_c = [sum((mb.v[j] for j in st_rows[r]), Vector()) / len(st_rows[r]) for r in (i, i + 1)]
        cen = (ring_c[0] + ring_c[1]) * 0.5
        mb.strip(st_rows[i], st_rows[i + 1], ua, ub, 2, hint=(lambda p, cen=cen: Vector((p.x - cen.x, p.y - cen.y, 0.0))))
    # ---- lamellae: real blades hanging from the underside
    g = sp["gills"]
    n1 = g["n"]
    depth = g["depth"]
    attach = g["attach"]

    def gdepth(s):
        """Lamella depth below the flesh at radial param s (rounded at the margin)."""
        e = min(max((0.995 - s) / 0.11, 0.0), 1.0)
        env = math.sqrt(e * (2.0 - e))
        if attach == "sinuate":
            inner = 1.0 - 0.6 * math.exp(-(((s - s_st) / 0.1) ** 2))
        elif attach == "adnexed":
            inner = 0.35 + 0.65 * float(smooth(s_st, s_st + 0.22, s))
        elif attach == "free":
            inner = float(smooth(s_st + 0.08, s_st + 0.28, s))
        else:
            inner = 0.85 + 0.15 * float(smooth(s_st, s_st + 0.2, s))
        return depth * env * inner

    # crowded lamellae read as one gill mass from the side: an envelope slightly above the
    # blade edges fills the gaps, the blades below it give the lamellar edge and shading
    fill = [under[0]]
    for s in S_UND[1:]:
        fill.append(mb.row([surf(s, th, True) - up * gdepth(s) * 0.78 for th in ths]))
    for i in range(len(fill) - 1):
        mb.strip(fill[i], fill[i + 1], polar_uv(S_UND[i]), polar_uv(S_UND[i + 1]), 1, hint=tuple(-up))
    blades = []
    for k in range(n1 * 4):
        th = (k + 0.5) / (n1 * 4) * TAU
        if k % 4 == 0:
            s0 = s_st + 0.015
        elif k % 4 == 2:
            s0 = 0.5
        else:
            s0 = 0.74
        blades.append((th, s0))
    gill_uv = lambda s, th: (0.5 + 0.48 * s * math.cos(th), 0.5 + 0.48 * s * math.sin(th))
    for th, s0 in blades:
        if attach == "free":
            s0 = max(s0, s_st + 0.09)
        npts = 7
        tops, bots, uvt, uvb = [], [], [], []
        if attach == "decurrent" and s0 < s_st + 0.05:
            # running down the stipe apex
            dec = g.get("dec", 0.006)
            apx = mb.v[under[-1][int(th / TAU * segs) % segs]]
            ax = apex - up * dec
            for j in range(3, 0, -1):
                f = j / 3
                p = apx - up * dec * f
                radial = Vector((p.x - ax.x, p.y - ax.y, 0)).normalized()
                tops.append(p)
                bots.append(p + radial * depth * 0.6 * (1 - f) - up * 0.0005)
                uvt.append(gill_uv(s_st, th))
                uvb.append(gill_uv(s_st, th))
        for j in range(npts):
            s = s0 + (0.985 - s0) * j / (npts - 1)
            d = gdepth(s) * (0.97 + 0.06 * rng.random())
            if s0 > s_st + 0.1:  # lamellulae start shallow
                d *= float(smooth(s0 - 0.02, s0 + 0.12, s))
            p = surf(s, th, True)
            tops.append(p)
            bots.append(p - up * d)
            uvt.append(gill_uv(s, th))
            uvb.append(gill_uv(min(s, 0.99), th))
        a, b = mb.row(tops), mb.row(bots)
        mb.open_strip(a, b, uvt, uvb, 1)
    me = mb.build(name, mats)
    return me


# ================================================================== puffball
def puffball(name, sp, mats, seed):
    """sp: a (head radius), b (upper semi-axis), zc (equator height), e, e_low, stem_r, lumps,
    [flatten (0..1 top squash), open dict(phi, jag, cup)]"""
    rng = random.Random(seed)
    mb = MB()
    segs = SEGS
    a, b, zc = sp["a"], sp["b"], sp["zc"]
    lob = [rng.uniform(0, TAU) for _ in range(6)]
    lumps = sp.get("lumps", 0.03)
    flatten = sp.get("flatten", 0.0)
    ths = [k / segs * TAU for k in range(segs)]

    def P(phi, th, inset=0.0):
        c = math.cos(phi)
        if phi >= 0:
            r = a * c ** sp["e"]
            z = zc + b * math.sin(phi) * (1.0 - flatten * math.sin(phi) ** 2)
        else:
            r = a * c ** sp["e_low"]
            z = zc + zc * math.sin(phi)
            r = max(r, sp["stem_r"] * float(smooth(-math.pi / 2, -math.pi / 2 + 0.6, phi)) + 0.0006)
        wob = 1.0 + lumps * (math.sin(2 * th + lob[0]) * 0.6 + math.sin(3 * th + lob[1] + phi * 2) * 0.4
                             + 0.5 * math.sin(5 * th + lob[2]) * max(0.0, -phi))
        # pleats where the head pinches into the base
        if phi < -0.2:
            wob += 0.05 * math.sin(9 * th + lob[3]) * float(smooth(-0.2, -0.9, phi))
        r = (r - inset) * wob
        return Vector((r * math.cos(th), r * math.sin(th), z - (0.004 if phi <= -math.pi / 2 + 1e-6 else 0.0)))

    centre = Vector((0, 0, zc))
    out_hint = lambda p: p - centre
    op = sp.get("open")
    top_phi = math.pi / 2
    phis = list(np.linspace(-math.pi / 2, top_phi, 22))
    v_of = lambda phi: (phi + math.pi / 2) / math.pi

    rows, vs = [], []
    if op:
        jag = [op["phi"] - op["jag"] * (0.5 + 0.5 * math.sin(7 * th + lob[4]) * math.sin(3 * th + lob[5])) for th in ths]
        phis = [p for p in phis if p < min(jag) - 0.02]
        for phi in phis:
            rows.append(mb.row([P(phi, th) for th in ths]))
            vs.append(v_of(phi))
        rim = mb.row([P(j, th) for j, th in zip(jag, ths)])
        rows.append(rim)
        vs.append(v_of(op["phi"]))
    else:
        for phi in phis[:-1]:
            rows.append(mb.row([P(phi, th) for th in ths]))
            vs.append(v_of(phi))
        rows.append(mb.row([P(top_phi, 0.0)]))
        vs.append(1.0)
    for i in range(len(rows) - 1):
        ua = [(k / segs, vs[i]) for k in range(segs + 1)]
        ub = [(k / segs, vs[i + 1]) for k in range(segs + 1)]
        mb.strip(rows[i], rows[i + 1], ua, ub, 0, hint=out_hint)
    if op:
        # thin papery peridium wall + spore mass (gleba) cup inside the torn mouth
        inner = mb.row([P(j, th, inset=0.0012) - Vector((0, 0, 0.0008)) for j, th in zip(jag, ths)])
        ua = [(k / segs, vs[-1]) for k in range(segs + 1)]
        ub = [(k / segs, vs[-1] - 0.02) for k in range(segs + 1)]
        mb.strip(rows[-1], inner, ua, ub, 0, hint=(lambda p: Vector((0, 0, 1))))
        cup_rows = [inner]
        rim_z = sum((mb.v[i].z for i in inner), 0.0) / segs
        ring_r = [Vector((mb.v[i].x, mb.v[i].y, 0)).length for i in inner]
        for f in (0.75, 0.5, 0.25):
            cup_rows.append(mb.row([Vector((ring_r[k] * f * math.cos(th), ring_r[k] * f * math.sin(th),
                                             rim_z - op["cup"] * (1 - f * f) - 0.0006 * math.sin(5 * th)))
                                    for k, th in enumerate(ths)]))
        cup_rows.append(mb.row([Vector((0, 0, rim_z - op["cup"]))]))
        fs = [1.0, 0.75, 0.5, 0.25, 0.0]
        for i in range(len(cup_rows) - 1):
            mb.strip(cup_rows[i], cup_rows[i + 1], polar_uv(fs[i]), polar_uv(fs[i + 1]), 1, hint=(0, 0, 1))
    return mb.build(name, mats)


# ================================================================== species / variants
def g(n, depth, attach, dec=0.0):
    return dict(n=n, depth=depth, attach=attach, dec=dec)


def exp_(x):
    return math.exp(x)


MODELS = {}

# --- Melanoleuca cognata: greasy ochre/grey-brown cap with broad umbo, crowded sinuate cream gills,
#     tall fibrillose ochre stipe with slightly bulbous base.
MODELS["melanoleuca_cognata"] = {
    "young": dict(R=0.023, cap_z=lambda s: 0.013 * (1 - s * s) ** 0.75 + 0.002 * exp_(-(s / 0.3) ** 2),
                  thick=lambda s: 0.008 * (1 - s) ** 0.8 + 0.0015, stipe_h=0.042, r_top=0.0055, r_bot=0.0062, bulb=0.003,
                  inroll=1.0, irregular=0.05, tilt=(0.06, -0.04), gills=g(30, 0.0045, "sinuate")),
    "mature": dict(R=0.040, cap_z=lambda s: 0.006 * (1 - s * s) ** 1.2 + 0.0055 * exp_(-(s / 0.3) ** 2) - 0.002 * s ** 4,
                   thick=lambda s: 0.010 * (1 - s) ** 0.9 + 0.0016, stipe_h=0.068, r_top=0.0068, r_bot=0.0078, bulb=0.0045,
                   inroll=0.15, wave=0.012, irregular=0.06, tilt=(0.1, 0.05), ecc=(0.002, 0.0), bend=(0.004, 0.0),
                   gills=g(40, 0.0065, "sinuate")),
    "aged": dict(R=0.052, cap_z=lambda s: 0.006 * exp_(-(s / 0.24) ** 2) - 0.0045 * exp_(-((s - 0.5) / 0.25) ** 2) + 0.007 * s ** 3,
                 thick=lambda s: 0.008 * (1 - s) ** 0.9 + 0.001, stipe_h=0.078, r_top=0.0075, r_bot=0.0088, bulb=0.004,
                 wave=0.045, wave_n=5, irregular=0.12, tilt=(0.16, -0.08), ecc=(0.004, -0.002), bend=(-0.007, 0.004),
                 cuts=[(2.4, 0.07, 0.10)], gills=g(40, 0.007, "sinuate")),
    "damaged": dict(R=0.041, cap_z=lambda s: 0.006 * (1 - s * s) ** 1.2 + 0.0055 * exp_(-(s / 0.3) ** 2) - 0.002 * s ** 4,
                    thick=lambda s: 0.010 * (1 - s) ** 0.9 + 0.0016, stipe_h=0.06, r_top=0.0068, r_bot=0.0078, bulb=0.004,
                    inroll=0.1, wave=0.02, irregular=0.09, tilt=(0.32, 0.12), ecc=(0.003, 0.002), bend=(0.012, 0.004),
                    cuts=[(1.1, 0.42, 0.30), (3.9, 0.22, 0.17), (5.3, 0.12, 0.09)], gills=g(40, 0.0065, "sinuate")),
}

# --- Lycoperdon pratense: white subglobose -> pear / top-shaped puffball with fine granular spines,
#     pinched pleated base; old fruit bodies brown and papery, torn open at the apex.
MODELS["lycoperdon_pratense"] = {
    "young": dict(kind="puff", a=0.0125, b=0.0105, zc=0.0105, e=0.85, e_low=0.9, stem_r=0.0045, lumps=0.035),
    "mature": dict(kind="puff", a=0.018, b=0.0135, zc=0.0165, e=0.78, e_low=1.7, stem_r=0.0075, lumps=0.04, flatten=0.12),
    "aged": dict(kind="puff", a=0.0195, b=0.0095, zc=0.0145, e=0.7, e_low=1.6, stem_r=0.0075, lumps=0.07, flatten=0.3,
                 open=dict(phi=1.2, jag=0.3, cup=0.005)),
}

# --- Entoloma sericeum: dark grey-brown, hygrophanous, silky-shining cap with small umbo,
#     adnexed grey -> pink gills, slender grey-brown fibrillose stipe with white base.
MODELS["entoloma_sericeum"] = {
    "young": dict(R=0.011, cap_z=lambda s: 0.0075 * (1 - s * s) ** 0.7 + 0.0015 * exp_(-(s / 0.25) ** 2),
                  thick=lambda s: 0.003 * (1 - s) + 0.0006, stipe_h=0.028, r_top=0.0022, r_bot=0.0026,
                  inroll=0.5, irregular=0.05, tilt=(0.05, 0.08), bend=(0.002, 0.0), gills=g(24, 0.0026, "adnexed")),
    "mature": dict(R=0.018, cap_z=lambda s: 0.004 * (1 - s * s) + 0.0035 * exp_(-(s / 0.24) ** 2),
                   thick=lambda s: 0.0035 * (1 - s) + 0.0006, stipe_h=0.042, r_top=0.0028, r_bot=0.0032,
                   wave=0.02, irregular=0.07, tilt=(0.1, -0.06), bend=(0.004, 0.002), gills=g(28, 0.0034, "adnexed")),
    "aged": dict(R=0.022, cap_z=lambda s: 0.003 * exp_(-(s / 0.2) ** 2) - 0.002 * exp_(-((s - 0.45) / 0.22) ** 2) + 0.0045 * s ** 3,
                 thick=lambda s: 0.003 * (1 - s) + 0.0005, stipe_h=0.048, r_top=0.003, r_bot=0.0035,
                 wave=0.05, wave_n=6, irregular=0.14, tilt=(0.14, 0.1), bend=(-0.006, 0.003),
                 cuts=[(0.7, 0.05, 0.22), (3.4, 0.04, 0.16)], gills=g(28, 0.0036, "adnexed")),
    "damaged": dict(R=0.017, cap_z=lambda s: 0.004 * (1 - s * s) + 0.0035 * exp_(-(s / 0.24) ** 2),
                    thick=lambda s: 0.0035 * (1 - s) + 0.0006, stipe_h=0.036, r_top=0.0028, r_bot=0.0032,
                    wave=0.03, irregular=0.1, tilt=(0.45, -0.15), bend=(0.011, -0.003),
                    cuts=[(2.0, 0.5, 0.34), (5.0, 0.18, 0.15)], gills=g(28, 0.0034, "adnexed")),
}

# --- Hygrocybe conica: acutely conical waxy orange-red/yellow cap, often split/lobed, blackening
#     with age or bruising; free/narrowly adnexed pale yellow gills; yellow fibrous-striate stipe.
MODELS["hygrocybe_conica"] = {
    "young": dict(R=0.0125, cap_z=lambda s: 0.021 * (1 - s) ** 0.85, thick=lambda s: 0.0022 * (1 - s) + 0.0006,
                  stipe_h=0.046, r_top=0.0034, r_bot=0.003, irregular=0.06, tilt=(0.05, -0.05), bend=(0.003, 0.0),
                  gills=g(18, 0.0036, "free")),
    "mature": dict(R=0.02, cap_z=lambda s: 0.022 * (1 - s) ** 1.1 + 0.0018 * float(smooth(0.8, 1.0, s)),
                   thick=lambda s: 0.0025 * (1 - s) + 0.0006, stipe_h=0.066, r_top=0.0044, r_bot=0.0040,
                   irregular=0.14, wave=0.03, wave_n=4, tilt=(0.08, 0.06), bend=(0.006, -0.002),
                   cuts=[(0.4, 0.05, 0.22), (2.5, 0.05, 0.28), (4.4, 0.04, 0.18)], gills=g(20, 0.0046, "free")),
    "aged": dict(R=0.021, cap_z=lambda s: 0.021 * (1 - s) ** 1.15 + 0.0022 * float(smooth(0.75, 1.0, s)),
                 thick=lambda s: 0.0024 * (1 - s) + 0.0005, stipe_h=0.07, r_top=0.0045, r_bot=0.0041,
                 irregular=0.18, wave=0.05, wave_n=4, tilt=(0.12, -0.1), bend=(-0.008, 0.004),
                 cuts=[(0.9, 0.05, 0.3), (2.0, 0.04, 0.2), (3.3, 0.06, 0.34), (5.1, 0.05, 0.25)], gills=g(20, 0.0046, "free")),
    "damaged": dict(R=0.019, cap_z=lambda s: 0.02 * (1 - s) ** 1.1 + 0.0015 * float(smooth(0.8, 1.0, s)),
                    thick=lambda s: 0.0024 * (1 - s) + 0.0005, stipe_h=0.058, r_top=0.0043, r_bot=0.004,
                    irregular=0.2, wave=0.04, tilt=(0.38, 0.12), bend=(0.014, 0.005),
                    cuts=[(1.5, 0.32, 0.3), (3.0, 0.05, 0.32), (4.6, 0.05, 0.26)], gills=g(20, 0.0044, "free")),
}

# --- Clitocybe rivulosa: whitish to pale pinkish-buff, frosted cap, flat -> depressed/funnel with
#     concentric rivulose zones and cracks, inrolled margin when young; crowded decurrent gills.
MODELS["clitocybe_rivulosa"] = {
    "young": dict(R=0.011, cap_z=lambda s: 0.005 * (1 - s * s) ** 0.8, thick=lambda s: 0.003 * (1 - s) + 0.0008,
                  stipe_h=0.021, r_top=0.0028, r_bot=0.0024, inroll=1.0, irregular=0.05, tilt=(0.04, 0.05),
                  gills=g(34, 0.0016, "decurrent", 0.004)),
    "mature": dict(R=0.018, cap_z=lambda s: 0.003 * (1 - s * s) - 0.0026 * exp_(-(s / 0.35) ** 2) + 0.0012,
                   thick=lambda s: 0.0035 * (1 - s) + 0.0008, stipe_h=0.028, r_top=0.0035, r_bot=0.003, inroll=0.3,
                   irregular=0.08, wave=0.02, tilt=(0.06, -0.05), bend=(0.003, 0.0), gills=g(40, 0.0019, "decurrent", 0.006)),
    "aged": dict(R=0.023, cap_z=lambda s: 0.0048 * s ** 1.6 - 0.001, thick=lambda s: 0.003 * (1 - s) + 0.0007,
                 stipe_h=0.033, r_top=0.0038, r_bot=0.0032, irregular=0.17, wave=0.06, wave_n=5,
                 tilt=(0.1, 0.08), bend=(-0.004, 0.003), cuts=[(1.8, 0.05, 0.14)], gills=g(40, 0.002, "decurrent", 0.007)),
    "damaged": dict(R=0.018, cap_z=lambda s: 0.003 * (1 - s * s) - 0.0026 * exp_(-(s / 0.35) ** 2) + 0.0012,
                    thick=lambda s: 0.0035 * (1 - s) + 0.0008, stipe_h=0.025, r_top=0.0035, r_bot=0.003,
                    irregular=0.12, wave=0.03, tilt=(0.42, 0.1), bend=(0.009, 0.002),
                    cuts=[(0.6, 0.45, 0.32), (3.6, 0.2, 0.14)], gills=g(40, 0.0019, "decurrent", 0.006)),
}


def textures_for(species, variant, sp, rng):
    """Return {slot: (albedo, normal, rough)} for one model (written to TEX)."""
    key = f"{species}_{variant}"
    cuts = sp.get("cuts", [])
    gl = sp["gills"]["n"] * 2 if "gills" in sp else 0
    T = {}
    if species == "melanoleuca_cognata":
        cap = {
            "young": dict(centre=(0.27, 0.21, 0.15), body=(0.40, 0.32, 0.24), margin=(0.45, 0.37, 0.29)),
            "mature": dict(centre=(0.31, 0.24, 0.17), body=(0.47, 0.39, 0.30), margin=(0.53, 0.46, 0.37)),
            "aged": dict(centre=(0.38, 0.30, 0.21), body=(0.56, 0.48, 0.38), margin=(0.62, 0.55, 0.45), spots=0.25),
            "damaged": dict(centre=(0.30, 0.23, 0.16), body=(0.46, 0.38, 0.29), margin=(0.52, 0.45, 0.36), spots=0.15),
        }[variant]
        T["cap"] = cap_texture(key + "_cap", rng, fib=0.12, fib_freq=200, rough=(0.42, 0.08), grease=1.0, cuts=cuts,
                               wound=(0.88, 0.84, 0.74), **cap)
        gc = {"young": (0.93, 0.90, 0.80), "mature": (0.90, 0.85, 0.72), "aged": (0.86, 0.77, 0.63), "damaged": (0.89, 0.84, 0.71)}[variant]
        T["gills"] = gill_texture(key + "_gills", rng, colour=gc, edge=np.asarray(gc) * 0.97, lines=gl, cuts=cuts)
        T["stipe"] = stipe_texture(key + "_stipe", rng, top=(0.86, 0.80, 0.68), base=(0.66, 0.56, 0.43),
                                   fib_col=(0.48, 0.39, 0.29), fib=0.75 if variant != "young" else 0.5)
    elif species == "entoloma_sericeum":
        cap = {
            "young": dict(centre=(0.22, 0.17, 0.13), body=(0.30, 0.24, 0.18), margin=(0.33, 0.27, 0.21), hygro=0.2),
            "mature": dict(centre=(0.27, 0.21, 0.16), body=(0.40, 0.34, 0.27), margin=(0.37, 0.31, 0.25), hygro=0.7),
            "aged": dict(centre=(0.33, 0.27, 0.21), body=(0.47, 0.41, 0.34), margin=(0.44, 0.38, 0.31), hygro=0.55),
            "damaged": dict(centre=(0.28, 0.22, 0.17), body=(0.42, 0.36, 0.29), margin=(0.39, 0.33, 0.27), hygro=0.6),
        }[variant]
        T["cap"] = cap_texture(key + "_cap", rng, fib=0.13, fib_freq=240, rough=(0.33, 0.06), cuts=cuts,
                               wound=(0.78, 0.74, 0.68), centre_w=0.3, **cap)
        gc = {"young": (0.72, 0.69, 0.66), "mature": (0.80, 0.67, 0.61), "aged": (0.80, 0.60, 0.53), "damaged": (0.79, 0.66, 0.60)}[variant]
        T["gills"] = gill_texture(key + "_gills", rng, colour=gc, edge=np.asarray(gc) * 0.95, lines=gl, cuts=cuts)
        T["stipe"] = stipe_texture(key + "_stipe", rng, top=(0.52, 0.47, 0.41), base=(0.44, 0.38, 0.32),
                                   fib_col=(0.62, 0.58, 0.54), fib=0.35, foot=(0.88, 0.87, 0.84), foot_w=0.12, twist=0.15,
                                   rough=0.45)
    elif species == "hygrocybe_conica":
        black = {"young": 0.0, "mature": 0.22, "aged": 0.75, "damaged": 1.35}[variant]
        cap = {
            "young": dict(centre=(0.80, 0.16, 0.05), body=(0.90, 0.30, 0.07), margin=(0.96, 0.62, 0.12)),
            "mature": dict(centre=(0.78, 0.20, 0.05), body=(0.92, 0.42, 0.09), margin=(0.95, 0.70, 0.16)),
            "aged": dict(centre=(0.66, 0.24, 0.07), body=(0.86, 0.46, 0.12), margin=(0.90, 0.72, 0.22)),
            "damaged": dict(centre=(0.40, 0.30, 0.10), body=(0.62, 0.48, 0.18), margin=(0.70, 0.62, 0.26)),
        }[variant]
        T["cap"] = cap_texture(key + "_cap", rng, fib=0.10, fib_freq=120, streak=0.35, black=black,
                               rough=(0.2, 0.05), cuts=cuts, wound=(0.95, 0.85, 0.45), centre_w=0.35, margin_w=0.35, **cap)
        gc = {"young": (0.95, 0.88, 0.52), "mature": (0.90, 0.86, 0.55), "aged": (0.78, 0.78, 0.55), "damaged": (0.62, 0.62, 0.48)}[variant]
        T["gills"] = gill_texture(key + "_gills", rng, colour=gc, edge=np.asarray(gc) * 0.95, lines=gl,
                                  black=black * 0.8, cuts=cuts, wound=(0.95, 0.85, 0.45), rough=0.5)
        T["stipe"] = stipe_texture(key + "_stipe", rng, top=(0.95, 0.66, 0.16), base=(0.96, 0.78, 0.28),
                                   fib_col=(0.88, 0.42, 0.10), fib=0.55, foot=(0.93, 0.90, 0.78), foot_w=0.08,
                                   black=black * 0.85, twist=0.3, rough=0.35)
    elif species == "clitocybe_rivulosa":
        cap = {
            "young": dict(centre=(0.90, 0.88, 0.84), body=(0.92, 0.90, 0.86), margin=(0.93, 0.92, 0.89), rings=0.0, bloom=0.7),
            "mature": dict(centre=(0.82, 0.76, 0.69), body=(0.88, 0.83, 0.76), margin=(0.91, 0.88, 0.83), rings=0.38, bloom=0.5),
            "aged": dict(centre=(0.74, 0.66, 0.57), body=(0.82, 0.75, 0.66), margin=(0.86, 0.80, 0.72), rings=0.5, bloom=0.3, spots=0.15),
            "damaged": dict(centre=(0.80, 0.74, 0.66), body=(0.87, 0.81, 0.74), margin=(0.90, 0.86, 0.80), rings=0.38, bloom=0.4),
        }[variant]
        T["cap"] = cap_texture(key + "_cap", rng, rough=(0.78, 0.07), ring_freq=5.0, cuts=cuts, wound=(0.95, 0.93, 0.88), **cap)
        gc = {"young": (0.94, 0.92, 0.86), "mature": (0.92, 0.88, 0.80), "aged": (0.88, 0.82, 0.72), "damaged": (0.91, 0.87, 0.79)}[variant]
        T["gills"] = gill_texture(key + "_gills", rng, colour=gc, edge=np.asarray(gc) * 0.98, lines=gl, cuts=cuts, wound=(0.97, 0.96, 0.92))
        T["stipe"] = stipe_texture(key + "_stipe", rng, top=(0.90, 0.87, 0.81), base=(0.84, 0.78, 0.69),
                                   fib_col=(0.95, 0.94, 0.91), fib=0.4, bloom=0.35, rough=0.75)
    elif species == "lycoperdon_pratense":
        p = {
            "young": dict(base=(0.95, 0.94, 0.90), spine=(0.99, 0.99, 0.97), spines=1.0),
            "mature": dict(base=(0.90, 0.85, 0.73), spine=(0.80, 0.70, 0.55), spines=0.9, top_brown=0.35),
            "aged": dict(base=(0.66, 0.52, 0.35), spine=(0.55, 0.42, 0.28), spines=0.25, brown=0.45, wrinkle=0.9, rough=0.9),
        }[variant]
        T["cap"] = puff_texture(key + "_peridium", rng, **p)
        T["gills"] = gleba_texture(key + "_gleba", rng)
    return T


def tag(o, species, variant, sp):
    o["species_id"] = species
    o["species_name"] = SPECIES[species]
    o["class_id"] = REGISTRY_CLASS_ID
    o["class_name"] = YOLO_CLASS
    o["yolo_class_id"] = YOLO_CLASS_ID
    o["model_variant"] = variant
    o["casir_class"] = YOLO_CLASS
    o["representative"] = True
    dims = o.dimensions
    o["cap_diameter_cm"] = round(max(dims.x, dims.y) * 100.0, 1)
    o["height_cm"] = round(dims.z * 100.0, 1)


def build_all(export=True):
    col = collection("Assets_OtherMushrooms")
    clear_collection("Assets_OtherMushrooms")
    report = {}
    seed = 4000
    for si, (species, variants) in enumerate(MODELS.items()):
        for vi, (variant, sp) in enumerate(variants.items()):
            seed += 1
            name = f"{species}_{variant}"
            rng = np.random.default_rng(seed)
            T = textures_for(species, variant, sp, rng)
            if sp.get("kind") == "puff":
                mats = [pbr(f"M_{name}_peridium", T["cap"], normal_strength=1.0),
                        pbr(f"M_{name}_gleba", T["gills"], two_sided=True)]
                me = puffball(name, sp, mats, seed)
            else:
                mats = [pbr(f"M_{name}_cap", T["cap"], normal_strength=0.8),
                        pbr(f"M_{name}_gills", T["gills"], two_sided=True, normal_strength=0.6),
                        pbr(f"M_{name}_stipe", T["stipe"], normal_strength=0.7)]
                me = agaric(name, sp, mats, seed)
            old = bpy.data.objects.get(name)
            if old:
                bpy.data.objects.remove(old, do_unlink=True)
            o = bpy.data.objects.new(name, me)
            col.objects.link(o)
            bpy.context.view_layer.update()
            tag(o, species, variant, sp)
            if export:
                export_glb([o], f"{OUT}/{name}.glb")
            o.location = (vi * 0.14, si * 0.16, 0)
            report[name] = {"tris": tri_count(o), "cap_cm": o["cap_diameter_cm"], "h_cm": o["height_cm"]}
    return report


# ================================================================== preview render
def render_previews(out_dir=f"{ROOT}/previews"):
    sc = bpy.context.scene
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
        try:
            sc.render.engine = eng
            break
        except TypeError:
            continue
    sc.render.resolution_x, sc.render.resolution_y = 1600, 700
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "AgX" if "AgX" in [i.identifier for i in sc.view_settings.bl_rna.properties["view_transform"].enum_items] else "Filmic"
    world = bpy.data.worlds.get("PreviewWorld") or bpy.data.worlds.new("PreviewWorld")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    bg.inputs[0].default_value = (0.55, 0.62, 0.72, 1)
    bg.inputs[1].default_value = 0.7
    sc.world = world
    pc = collection("OtherMushroom_Preview")
    clear_collection("OtherMushroom_Preview")
    sun_data = bpy.data.lights.get("PreviewSun") or bpy.data.lights.new("PreviewSun", "SUN")
    sun_data.energy = 3.2
    sun_data.angle = math.radians(3)
    sun = bpy.data.objects.new("PreviewSun", sun_data)
    sun.rotation_euler = (math.radians(50), math.radians(10), math.radians(35))
    pc.objects.link(sun)
    gm = bpy.data.materials.get("M_PreviewSoil") or bpy.data.materials.new("M_PreviewSoil")
    gm.use_nodes = True
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.20, 0.17, 0.12, 1)
    gm.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.95
    bpy.ops.mesh.primitive_plane_add(size=6)
    ground = bpy.context.active_object
    ground.name = "PreviewGround"
    for c in ground.users_collection:
        c.objects.unlink(ground)
    pc.objects.link(ground)
    ground.data.materials.append(gm)
    cam_data = bpy.data.cameras.get("PreviewCam") or bpy.data.cameras.new("PreviewCam")
    cam = bpy.data.objects.new("PreviewCam", cam_data)
    pc.objects.link(cam)
    sc.camera = cam
    objs = [o for o in bpy.data.collections["Assets_OtherMushrooms"].objects]
    paths = []
    for species in MODELS:
        row = [o for o in objs if o["species_id"] == species]
        for o in objs:
            o.hide_render = o not in row
        # lay the row out left -> right with gaps proportional to size
        x = 0.0
        for o in row:
            w = max(o.dimensions.x, o.dimensions.y)
            o.location = (x + w * 0.5, 0.0, 0.0)
            o.rotation_euler = (0, 0, 0.6)
            x += w + 0.012
        bpy.context.view_layer.update()
        width = x
        hmax = max(o.dimensions.z for o in row)
        ctr = Vector((width * 0.5, 0, hmax * 0.45))
        cam_data.lens = 70
        dist = max(width * 2.35, hmax * 6.0)
        cam.location = ctr + Vector((0, -dist * 0.94, dist * 0.34))
        cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
        ground.location = (width * 0.5, 0, 0)
        sc.render.filepath = f"{out_dir}/other_mushrooms_{species}.png"
        bpy.ops.render.render(write_still=True)
        paths.append(sc.render.filepath)
    for o in objs:
        o.hide_render = False
    return paths


result = {"models": build_all(export=globals().get("EXPORT", True))}
if globals().get("RENDER_PREVIEW", False):
    result["previews"] = render_previews()
bpy.ops.wm.save_as_mainfile(filepath=BLEND_OUT)
