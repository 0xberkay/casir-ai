"""ÇAŞIR-AI terrain: Erzurum-countryside-inspired rolling mountain meadow (synthetic, not a real place).

Produces in blender/terrain.blend:
  Terrain/Terrain_Main      500 x 500 m, 1 m grid, PBR material blended by surface map + slope
  Terrain/Terrain_Backdrop  8 x 8 km low-res mountain ring (horizon)
Exports (Godot contract, 1 unit = 1 m, Y up):
  assets/terrain/heightmap.r32      float32[501*501], row = Godot z (-250..250), col = x
  assets/terrain/surface.rgba8      uint8 RGBA weights per sample: R lush grass, G dry grass, B soil, A gravel
  assets/terrain/terrain_meta.json
  assets/terrain/terrain_chunks.glb 4x4 chunks (with 4 m skirts), no materials (Godot shader)
  assets/terrain/terrain_backdrop.glb
"""
import json
import math
import os
import sys

import bmesh
import bpy
import numpy as np

sys.path.insert(0, "/Users/notroot/casir-ai/blender/scripts")
import importlib
import common
importlib.reload(common)
from common import *  # noqa

OUT = f"{ASSETS}/terrain"
os.makedirs(OUT, exist_ok=True)


# ------------------------------------------------------------------ noise
class Perlin:
    def __init__(self, seed):
        rng = np.random.default_rng(seed)
        p = rng.permutation(256)
        self.p = np.concatenate([p, p])
        ang = rng.random(256) * math.tau
        self.g = np.stack([np.cos(ang), np.sin(ang)], -1)

    def __call__(self, x, y):
        xi, yi = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64)
        xf, yf = x - xi, y - yi
        xi &= 255
        yi &= 255
        p = self.p

        def grad(ix, iy, dx, dy):
            h = p[p[ix] + iy] & 255
            g = self.g[h]
            return g[..., 0] * dx + g[..., 1] * dy

        u = xf * xf * xf * (xf * (xf * 6 - 15) + 10)
        v = yf * yf * yf * (yf * (yf * 6 - 15) + 10)
        n00 = grad(xi, yi, xf, yf)
        n10 = grad(xi + 1, yi, xf - 1, yf)
        n01 = grad(xi, yi + 1, xf, yf - 1)
        n11 = grad(xi + 1, yi + 1, xf - 1, yf - 1)
        a = n00 + u * (n10 - n00)
        b = n01 + u * (n11 - n01)
        return (a + v * (b - a)) * 1.41  # ~[-1, 1]


NOISES = [Perlin(SEED + i) for i in range(12)]


def fbm(x, y, scale, octaves, idx, gain=0.5, lac=2.03):
    out = np.zeros_like(x)
    amp, tot, f = 1.0, 0.0, 1.0 / scale
    for o in range(octaves):
        # rotate each octave slightly to avoid grid alignment
        a = 0.6 * o
        ca, sa = math.cos(a), math.sin(a)
        xr, yr = (x * ca - y * sa) * f + 17.3 * o, (x * sa + y * ca) * f - 9.1 * o
        out += NOISES[(idx + o) % len(NOISES)](xr, yr) * amp
        tot += amp
        amp *= gain
        f *= lac
    return out / tot


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def softabs(f, k):
    return np.sqrt(f * f + k * k) - k


def height_fn(x, y, detail=True):
    """x, y = Blender metres (y north). Returns elevation (m)."""
    # domain warp for organic ridge lines
    wx = fbm(x, y, 260.0, 3, 0) * 45.0
    wy = fbm(x + 400, y - 300, 260.0, 3, 1) * 45.0
    X, Y = x + wx, y + wy
    base = fbm(X, Y, 420.0, 4, 2) * 26.0                     # large soft hills
    r = 1.0 - softabs(fbm(X, Y, 190.0, 3, 3), 0.16) * 1.6     # soft ridges
    ridges = np.clip(r, 0, 1) ** 2 * 9.0
    v = softabs(fbm(x * 0.8 - 120, y * 0.8 + 60, 320.0, 2, 4), 0.06)  # meandering valley
    valley = (1.0 - smoothstep(0.0, 0.16, v)) * 6.5
    tilt = 0.035 * x + 0.02 * y                               # regional rise to NE
    h = base + ridges - valley + tilt
    if detail:
        h += fbm(X, Y, 48.0, 3, 5) * 1.8                      # undulations
        h += fbm(x, y, 11.0, 2, 6) * 0.28                     # hummocks
        h += fbm(x, y, 3.2, 1, 7) * 0.05                      # micro relief
    return h


def build_grid():
    i = np.arange(RES, dtype=np.float64)
    gx = -HALF + i                       # Godot x == Blender x
    gz = -HALF + i                       # Godot z == -Blender y
    X, Z = np.meshgrid(gx, gz)           # [j, i]
    H = height_fn(X, -Z)
    # gentle overall floor so lowest point ~ 0
    H -= H.min()
    return X, Z, H


def slope_deg(H):
    dz, dx = np.gradient(H, 1.0)
    return np.degrees(np.arctan(np.sqrt(dx * dx + dz * dz)))


def grid_normals(H):
    """Blender-space unit normals per sample from the full heightmap (seamless across chunks)."""
    dz, dx = np.gradient(H, 1.0)          # axis0 = Godot z, axis1 = x
    n = np.stack([-dx, dz, np.ones_like(H)], -1)  # Blender y = -z
    return n / np.linalg.norm(n, axis=-1, keepdims=True)


def box_blur(a, r):
    k = 2 * r + 1
    pad = np.pad(a, r, mode="edge")
    c = np.cumsum(np.cumsum(pad, 0), 1)
    c = np.pad(c, ((1, 0), (1, 0)))
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def surface_weights(X, Z, H):
    s = slope_deg(H)
    conc = box_blur(H, 12) - H                 # >0 hollow (wetter), <0 convex
    aspect_s = np.gradient(H, axis=0)          # dH/dz ; z+ is south -> sun-facing
    n1 = fbm(X, -Z, 34.0, 3, 8) * 0.5 + 0.5
    n2 = fbm(X, -Z, 9.0, 2, 9) * 0.5 + 0.5
    n3 = fbm(X, -Z, 70.0, 2, 10) * 0.5 + 0.5
    lush = np.clip(0.55 + conc * 0.35 + (n1 - 0.5) * 0.9 - smoothstep(14, 26, s) * 0.6, 0, 1)
    dry = np.clip(0.45 - conc * 0.25 + (n3 - 0.5) * 1.0 + np.clip(-aspect_s, 0, 1) * 0.6, 0, 1)
    soil = np.clip(smoothstep(0.50, 0.64, n2 * 0.6 + n1 * 0.4) * 1.0 + smoothstep(18, 28, s) * 0.5, 0, 1)
    gravel = np.clip(smoothstep(0.56, 0.70, n3 * 0.5 + n2 * 0.5) * 0.85 + np.clip(-conc, 0, 2) * 0.25
                     + smoothstep(16, 24, s) * 0.4, 0, 1)
    W = np.stack([lush, dry, soil, gravel], -1) ** 1.7  # mild sharpen
    W /= W.sum(-1, keepdims=True) + 1e-6
    W = np.stack([box_blur(W[..., k], 2) for k in range(4)], -1)  # soft transitions
    return W, s


# ------------------------------------------------------------------ meshes
def grid_mesh(name, X, Z, H, i0, i1, j0, j1, skirt=0.0, uv_full=True, NRM=None):
    """Mesh for sample range [i0..i1] x [j0..j1] (inclusive). Blender coords."""
    ni, nj = i1 - i0 + 1, j1 - j0 + 1
    xs = X[j0:j1 + 1, i0:i1 + 1]
    zs = Z[j0:j1 + 1, i0:i1 + 1]
    hs = H[j0:j1 + 1, i0:i1 + 1]
    verts = np.stack([xs, -zs, hs], -1).reshape(-1, 3)
    idx = np.arange(ni * nj).reshape(nj, ni)
    a, b, c, d = idx[:-1, :-1], idx[1:, :-1], idx[1:, 1:], idx[:-1, 1:]
    # order (i,j)->(i,j+1)->(i+1,j+1)->(i+1,j) is CCW seen from +Z
    faces = np.stack([a, b, c, d], -1).reshape(-1, 4)
    uvs_v = np.stack([(xs + HALF + 0.5) / RES, 1.0 - (zs + HALF + 0.5) / RES], -1).reshape(-1, 2)
    vn = None
    if NRM is not None:
        vn = NRM[j0:j1 + 1, i0:i1 + 1].reshape(-1, 3).tolist()
    verts = list(map(tuple, verts))
    faces = faces.tolist()
    uvs_v = uvs_v.tolist()
    if skirt > 0:
        # skirt uses its OWN top vertices so it never bends the surface normals
        border = list(idx[0, :]) + list(idx[1:, -1]) + list(idx[-1, -2::-1]) + list(idx[-2:0:-1, 0])
        n = len(border)
        top0 = len(verts)
        for vi in border:
            verts.append(verts[vi])
            uvs_v.append(uvs_v[vi])
            if vn is not None:
                vn.append(vn[vi])
        bot0 = len(verts)
        for vi in border:
            x, y, z = verts[vi]
            verts.append((x, y, z - skirt))
            uvs_v.append(uvs_v[vi])
            if vn is not None:
                vn.append(vn[vi])
        for k in range(n):
            t0, t1 = top0 + k, top0 + (k + 1) % n
            s0, s1 = bot0 + k, bot0 + (k + 1) % n
            faces.append([t1, t0, s0, s1])
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    uv = me.uv_layers.new(name="UVMap")
    loops_v = np.zeros(len(me.loops), np.int64)
    me.loops.foreach_get("vertex_index", loops_v)
    uv_arr = np.array(uvs_v, np.float32)[loops_v]
    uv.data.foreach_set("uv", uv_arr.ravel())
    for p in me.polygons:
        p.use_smooth = True
    me.validate()
    me.update()
    if vn is not None:
        me.normals_split_custom_set_from_vertices(vn)
    return me


def backdrop_mesh(name):
    ext, step = 4000.0, 25.0
    n = int(ext * 2 / step) + 1
    c = np.linspace(-ext, ext, n)
    BX, BY = np.meshgrid(c, c)
    d = np.sqrt(BX ** 2 + BY ** 2)
    h = height_fn(BX, BY, detail=False)
    # distant ranges (Palandöken-like scale, not a replica): ridged peaks grow with distance
    rid = np.clip(1.0 - softabs(fbm(BX, BY, 1100.0, 5, 11, gain=0.5), 0.12) * 1.4, 0, 1)
    mount = rid ** 1.8 * 430.0 + (fbm(BX, BY, 1800.0, 2, 3) * 0.5 + 0.5) * 260.0
    mount += fbm(BX, BY, 260.0, 3, 6) * 25.0
    h = h + mount * smoothstep(550.0, 2300.0, d)
    return BX, BY, h, n


def make_backdrop(Hmin):
    BX, BY, h, n = backdrop_mesh("Terrain_Backdrop")
    h = h - Hmin
    edge = np.maximum(np.abs(BX), np.abs(BY))
    h = h - 3.0 * (1.0 - smoothstep(250.0, 420.0, edge))   # tuck under detailed terrain
    verts = np.stack([BX, BY, h], -1).reshape(-1, 3)
    idx = np.arange(n * n).reshape(n, n)
    faces = []
    for j in range(n - 1):
        for i in range(n - 1):
            cx = (BX[j, i] + BX[j, i + 1]) / 2
            cy = (BY[j, i] + BY[j + 1, i]) / 2
            if abs(cx) < 225 and abs(cy) < 225:
                continue  # hole under detailed terrain
            faces.append((idx[j, i], idx[j, i + 1], idx[j + 1, i + 1], idx[j + 1, i]))
    me = bpy.data.meshes.new("Terrain_Backdrop")
    me.from_pydata(list(map(tuple, verts)), [], faces)
    uv = me.uv_layers.new(name="UVMap")
    lv = np.zeros(len(me.loops), np.int64)
    me.loops.foreach_get("vertex_index", lv)
    uvv = (verts[:, :2] / 8.0)[lv].astype(np.float32)
    uv.data.foreach_set("uv", uvv.ravel())
    for p in me.polygons:
        p.use_smooth = True
    me.update()
    return me


# ------------------------------------------------------------------ material (Blender renders)
# Blender preview material uses 5 of the 6 Godot layers (straw variant is Godot-only)
LAYERS = ["sparse_grass", "grass_ground", "brown_mud_dry", "rocky_trail_02", "rock_boulder_dry"]
TILE_M = [3.0, 3.5, 3.0, 3.0, 5.0]  # metres per texture repeat


def terrain_material(surface_img):
    mat = bpy.data.materials.get("M_Terrain") or bpy.data.materials.new("M_Terrain")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    N, L = nt.nodes, nt.links
    out = N.new("ShaderNodeOutputMaterial"); out.location = (1800, 0)
    bsdf = N.new("ShaderNodeBsdfPrincipled"); bsdf.location = (1500, 0)
    bsdf.inputs["Specular IOR Level"].default_value = 0.35
    L.new(bsdf.outputs[0], out.inputs[0])
    geo = N.new("ShaderNodeNewGeometry"); geo.location = (-1600, 400)
    sep = N.new("ShaderNodeSeparateXYZ"); sep.location = (-1400, 400)
    L.new(geo.outputs["Position"], sep.inputs[0])
    uvn = N.new("ShaderNodeUVMap"); uvn.uv_map = "UVMap"; uvn.location = (-1600, -400)
    surf = N.new("ShaderNodeTexImage"); surf.image = surface_img; surf.location = (-1400, -400)
    surf.interpolation = "Cubic"; surf.extension = "EXTEND"
    L.new(uvn.outputs[0], surf.inputs[0])
    sep_s = N.new("ShaderNodeSeparateColor"); sep_s.location = (-1150, -400)
    L.new(surf.outputs["Color"], sep_s.inputs[0])
    # noise to break up blend borders
    noise = N.new("ShaderNodeTexNoise"); noise.location = (-1150, -700)
    noise.inputs["Scale"].default_value = 0.35
    noise.inputs["Detail"].default_value = 6
    L.new(geo.outputs["Position"], noise.inputs["Vector"])
    # slope -> rock weight
    nz = N.new("ShaderNodeSeparateXYZ"); nz.location = (-1400, 150)
    L.new(geo.outputs["Normal"], nz.inputs[0])
    rock_ramp = N.new("ShaderNodeMapRange"); rock_ramp.location = (-1150, 150)
    rock_ramp.inputs["From Min"].default_value = 0.92   # cos(23 deg)
    rock_ramp.inputs["From Max"].default_value = 0.85   # cos(32 deg)
    L.new(nz.outputs["Z"], rock_ramp.inputs["Value"])

    weights = [sep_s.outputs[0], sep_s.outputs[1], sep_s.outputs[2], None, rock_ramp.outputs[0]]
    # gravel weight = alpha of surface image
    weights[3] = surf.outputs["Alpha"]
    surf.image.alpha_mode = "CHANNEL_PACKED"

    col_prev = nor_prev = rough_prev = None
    y = 1200
    for k, name in enumerate(LAYERS):
        base = f"{ASSETS}/materials/textures/{name}/{name}"
        comb = N.new("ShaderNodeCombineXYZ"); comb.location = (-1150, y)
        div = N.new("ShaderNodeVectorMath"); div.operation = "SCALE"; div.location = (-950, y)
        L.new(sep.outputs["X"], comb.inputs["X"]); L.new(sep.outputs["Y"], comb.inputs["Y"])
        L.new(comb.outputs[0], div.inputs[0]); div.inputs["Scale"].default_value = 1.0 / TILE_M[k]
        tc = N.new("ShaderNodeTexImage"); tc.location = (-700, y)
        tc.image = load_image(f"{base}_diff_2k.jpg")
        tn = N.new("ShaderNodeTexImage"); tn.location = (-700, y - 260)
        tn.image = load_image(f"{base}_nor_gl_2k.jpg", True)
        tr = N.new("ShaderNodeTexImage"); tr.location = (-700, y - 520)
        tr.image = load_image(f"{base}_rough_2k.jpg", True)
        for t in (tc, tn, tr):
            L.new(div.outputs[0], t.inputs[0])
        if col_prev is None:
            col_prev, nor_prev, rough_prev = tc.outputs[0], tn.outputs[0], tr.outputs[0]
        else:
            w = weights[k]
            # perturb weight with noise for natural edges
            wm = N.new("ShaderNodeMath"); wm.operation = "MULTIPLY_ADD"; wm.location = (-450, y + 100)
            L.new(noise.outputs["Fac"], wm.inputs[0]); wm.inputs[1].default_value = 0.5
            L.new(w, wm.inputs[2])
            wr = N.new("ShaderNodeMapRange"); wr.location = (-250, y + 100)
            wr.inputs["From Min"].default_value = 0.45 if k < 4 else 0.25
            wr.inputs["From Max"].default_value = 0.75 if k < 4 else 0.55
            L.new(wm.outputs[0], wr.inputs["Value"])
            fac = wr.outputs[0]
            mc = N.new("ShaderNodeMix"); mc.data_type = "RGBA"; mc.location = (200, y)
            L.new(fac, mc.inputs["Factor"]); L.new(col_prev, mc.inputs[6]); L.new(tc.outputs[0], mc.inputs[7])
            mn = N.new("ShaderNodeMix"); mn.data_type = "RGBA"; mn.location = (200, y - 260)
            L.new(fac, mn.inputs["Factor"]); L.new(nor_prev, mn.inputs[6]); L.new(tn.outputs[0], mn.inputs[7])
            mr = N.new("ShaderNodeMix"); mr.data_type = "FLOAT"; mr.location = (200, y - 520)
            L.new(fac, mr.inputs["Factor"]); L.new(rough_prev, mr.inputs[2]); L.new(tr.outputs[0], mr.inputs[3])
            col_prev, nor_prev, rough_prev = mc.outputs[2], mn.outputs[2], mr.outputs[0]
        y -= 800
    # macro colour variation (reduces visible tiling from distance)
    macro = N.new("ShaderNodeTexNoise"); macro.location = (700, 500)
    macro.inputs["Scale"].default_value = 0.02
    L.new(geo.outputs["Position"], macro.inputs["Vector"])
    hsv = N.new("ShaderNodeHueSaturation"); hsv.location = (1000, 300)
    mv = N.new("ShaderNodeMapRange"); mv.location = (850, 500)
    mv.inputs["To Min"].default_value = 0.8; mv.inputs["To Max"].default_value = 1.15
    L.new(macro.outputs["Fac"], mv.inputs["Value"])
    L.new(mv.outputs[0], hsv.inputs["Value"])
    L.new(col_prev, hsv.inputs["Color"])
    L.new(hsv.outputs[0], bsdf.inputs["Base Color"])
    nm = N.new("ShaderNodeNormalMap"); nm.location = (1200, -300)
    L.new(nor_prev, nm.inputs["Color"])
    L.new(nm.outputs[0], bsdf.inputs["Normal"])
    L.new(rough_prev, bsdf.inputs["Roughness"])
    return mat


def backdrop_material():
    """Distant ranges: steppe grass / straw with rock on steep and high ground, large repeats."""
    m = bpy.data.materials.get("M_Backdrop") or bpy.data.materials.new("M_Backdrop")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    N, L = nt.nodes, nt.links
    out = N.new("ShaderNodeOutputMaterial")
    b = N.new("ShaderNodeBsdfPrincipled")
    b.inputs["Roughness"].default_value = 0.95
    L.new(b.outputs[0], out.inputs[0])
    tc = N.new("ShaderNodeTexCoord")
    mp = N.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (1 / 18.0, 1 / 18.0, 1 / 18.0)
    L.new(tc.outputs["Object"], mp.inputs[0])
    tg = N.new("ShaderNodeTexImage"); tg.image = load_image(f"{ASSETS}/materials/textures/grass_ground/grass_ground_diff_2k.jpg")
    tr = N.new("ShaderNodeTexImage"); tr.image = load_image(f"{ASSETS}/materials/textures/rock_boulder_dry/rock_boulder_dry_diff_2k.jpg")
    for t in (tg, tr):
        L.new(mp.outputs[0], t.inputs[0])
    geo = N.new("ShaderNodeNewGeometry")
    sep = N.new("ShaderNodeSeparateXYZ")
    L.new(geo.outputs["Normal"], sep.inputs[0])
    slope = N.new("ShaderNodeMapRange")
    slope.inputs["From Min"].default_value = 0.82
    slope.inputs["From Max"].default_value = 0.62
    L.new(sep.outputs["Z"], slope.inputs["Value"])
    pos = N.new("ShaderNodeSeparateXYZ")
    L.new(geo.outputs["Position"], pos.inputs[0])
    alt = N.new("ShaderNodeMapRange")
    alt.inputs["From Min"].default_value = 420.0
    alt.inputs["From Max"].default_value = 750.0
    alt.inputs["To Max"].default_value = 0.4
    L.new(pos.outputs["Z"], alt.inputs["Value"])
    add = N.new("ShaderNodeMath"); add.operation = "ADD"; add.use_clamp = True
    L.new(slope.outputs[0], add.inputs[0]); L.new(alt.outputs[0], add.inputs[1])
    mix = N.new("ShaderNodeMix"); mix.data_type = "RGBA"
    L.new(add.outputs[0], mix.inputs["Factor"])
    L.new(tg.outputs["Color"], mix.inputs[6]); L.new(tr.outputs["Color"], mix.inputs[7])
    L.new(mix.outputs[2], b.inputs["Base Color"])
    return m


# ------------------------------------------------------------------ main
def main():
    X, Z, H = build_grid()
    W, S = surface_weights(X, Z, H)
    stats = {"h_min": float(H.min()), "h_max": float(H.max()), "slope_max_deg": float(S.max()),
             "slope_p95_deg": float(np.percentile(S, 95)), "slope_mean_deg": float(S.mean())}
    # exports for Godot
    H.astype("<f4").tofile(f"{OUT}/heightmap.r32")
    surf8 = np.clip(W * 255 + 0.5, 0, 255).astype(np.uint8)
    surf8.tofile(f"{OUT}/surface.rgba8")
    meta = {"width": RES, "depth": RES, "spacing_m": 1.0, "origin_xz": [-HALF, -HALF], "seed": SEED,
            "layers_surface": ["lush_grass", "dry_grass", "soil", "gravel"], "rock": "slope>~25deg (derived)",
            "coord": "Godot: x=col, z=row, y=height", **stats}
    json.dump(meta, open(f"{OUT}/terrain_meta.json", "w"), indent=2)

    # surface image in Blender (bottom-up rows)
    img = bpy.data.images.get("surface_map") or bpy.data.images.new("surface_map", RES, RES, alpha=True)
    if img.size[0] != RES:
        img.scale(RES, RES)
    img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set((W[::-1].astype(np.float32)).ravel())
    img.filepath_raw = f"{OUT}/surface_preview.png"
    img.file_format = "PNG"
    img.save()
    img.pack()

    col = collection("Terrain")
    clear_collection("Terrain")
    NRM = grid_normals(H)
    me = grid_mesh("Terrain_Main", X, Z, H, 0, RES - 1, 0, RES - 1, NRM=NRM)
    main_obj = bpy.data.objects.new("Terrain_Main", me)
    col.objects.link(main_obj)
    mat = terrain_material(img)
    me.materials.append(mat)
    # backdrop must use the same vertical offset as H (build_grid subtracts the raw minimum)
    raw_min = float(height_fn(X, -Z).min())
    bme = make_backdrop(raw_min)
    bobj = bpy.data.objects.new("Terrain_Backdrop", bme)
    col.objects.link(bobj)
    bme.materials.append(backdrop_material())

    # chunked export (temporary objects)
    step = (RES - 1) // CHUNKS
    chunk_objs = []
    for cj in range(CHUNKS):
        for ci in range(CHUNKS):
            i0, j0 = ci * step, cj * step
            cme = grid_mesh(f"chunk_{ci}_{cj}", X, Z, H, i0, i0 + step, j0, j0 + step, skirt=4.0, NRM=NRM)
            o = bpy.data.objects.new(f"TerrainChunk_{ci}_{cj}", cme)
            col.objects.link(o)
            chunk_objs.append(o)
    export_glb(chunk_objs, f"{OUT}/terrain_chunks.glb", materials="NONE")
    export_glb([bobj], f"{OUT}/terrain_backdrop.glb", materials="NONE")
    for o in chunk_objs:
        m = o.data
        bpy.data.objects.remove(o)
        bpy.data.meshes.remove(m)
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)
    return {**stats, "tris_main": len(me.polygons) * 2, "backdrop_faces": len(bme.polygons),
            "surface_mean": [float(v) for v in W.reshape(-1, 4).mean(0)]}


result = main()
