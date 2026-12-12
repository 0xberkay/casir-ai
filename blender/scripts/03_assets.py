"""ÇAŞIR-AI asset builder: çaşır (Prangos/Ferula-like, REPRESENTATIVE) plants, dry remnants,
Pleurotus-like mushrooms (5+ variants, representative sizes), rocks, grass tufts, dry branches.

All geometry is procedural except Poly Haven CC0 grass/dry-branch models (see docs/ASSET_LICENSES.md).
Each asset is exported as its own GLB (Y-up, metres) with glTF extras:
  casir_class (plant|mushroom|rock|grass|debris), casir_variant, representative=True
"""
import math
import os
import random
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, "/Users/notroot/casir-ai/blender/scripts")
import importlib
import common
importlib.reload(common)
from common import *  # noqa

PT = f"{ASSETS}/plants/textures"
MT = f"{ASSETS}/mushrooms/textures"


# ------------------------------------------------------------------ mesh builder
class MB:
    def __init__(self):
        self.v, self.f, self.uv, self.mi = [], [], [], []

    def add_v(self, p):
        self.v.append(tuple(p))
        return len(self.v) - 1

    def face(self, idx, uvs, mat=0):
        self.f.append(list(idx))
        self.uv.append([tuple(u) for u in uvs])
        self.mi.append(mat)

    def grid(self, P, U, mat=0, flip=False):
        """P: [rows][cols] of xyz, U: [rows][cols] of uv. Quads between rows."""
        ids = [[self.add_v(p) for p in row] for row in P]
        for r in range(len(P) - 1):
            for c in range(len(P[0]) - 1):
                q = [ids[r][c], ids[r][c + 1], ids[r + 1][c + 1], ids[r + 1][c]]
                u = [U[r][c], U[r][c + 1], U[r + 1][c + 1], U[r + 1][c]]
                if flip:
                    q, u = q[::-1], u[::-1]
                self.face(q, u, mat)
        return ids

    def build(self, name, materials):
        me = bpy.data.meshes.new(name)
        me.from_pydata(self.v, [], self.f)
        uvl = me.uv_layers.new(name="UVMap")
        k = 0
        for poly, uvs in zip(me.polygons, self.uv):
            for li, uv in zip(poly.loop_indices, uvs):
                uvl.data[li].uv = uv
        for m in materials:
            me.materials.append(m)
        for poly, mi in zip(me.polygons, self.mi):
            poly.material_index = mi
            poly.use_smooth = True
        me.validate()
        me.update()
        return me


# ------------------------------------------------------------------ materials
def pbr(name, albedo=None, normal=None, rough=0.7, alpha=False, color=(0.8, 0.8, 0.8, 1), two_sided=False,
        normal_strength=1.0, spec=0.4):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    b = nt.nodes.new("ShaderNodeBsdfPrincipled")
    b.location = (-300, 0)
    nt.links.new(b.outputs[0], out.inputs[0])
    b.inputs["Roughness"].default_value = rough
    b.inputs["Specular IOR Level"].default_value = spec
    b.inputs["Base Color"].default_value = color
    if albedo:
        t = nt.nodes.new("ShaderNodeTexImage")
        t.location = (-800, 200)
        t.image = load_image(albedo)
        nt.links.new(t.outputs["Color"], b.inputs["Base Color"])
        if alpha:
            rnd = nt.nodes.new("ShaderNodeMath")
            rnd.operation = "GREATER_THAN"  # -> glTF alphaMode MASK, alphaCutoff 0.3
            rnd.inputs[1].default_value = 0.3
            rnd.location = (-500, -100)
            nt.links.new(t.outputs["Alpha"], rnd.inputs[0])
            nt.links.new(rnd.outputs[0], b.inputs["Alpha"])
    if normal:
        tn = nt.nodes.new("ShaderNodeTexImage")
        tn.location = (-800, -300)
        tn.image = load_image(normal, True)
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.location = (-500, -300)
        nm.inputs["Strength"].default_value = normal_strength
        nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs[0], b.inputs["Normal"])
    m.use_backface_culling = not two_sided
    if hasattr(m, "surface_render_method"):
        m.surface_render_method = "DITHERED"
    return m


def materials():
    M = {}
    M["leaf"] = pbr("M_CasirLeaf", f"{PT}/casir_leaf.png", alpha=True, rough=0.6, two_sided=True)
    M["leaf_b"] = pbr("M_CasirLeafB", f"{PT}/casir_leaf_b.png", alpha=True, rough=0.6, two_sided=True)
    M["leaf_dry"] = pbr("M_CasirLeafDry", f"{PT}/casir_leaf_dry.png", alpha=True, rough=0.85, two_sided=True)
    M["stem"] = pbr("M_CasirStem", f"{PT}/stem_albedo.png", f"{PT}/stem_normal.png", rough=0.55)
    M["stem_dry"] = pbr("M_CasirStemDry", f"{PT}/stem_dry_albedo.png", f"{PT}/stem_dry_normal.png", rough=0.8)
    M["flower"] = pbr("M_CasirUmbelFlower", f"{PT}/umbel_flowers.png", alpha=True, rough=0.65, two_sided=True)
    M["fruit"] = pbr("M_CasirUmbelFruit", f"{PT}/umbel_fruits.png", alpha=True, rough=0.7, two_sided=True)
    M["fruit_dry"] = pbr("M_CasirUmbelFruitDry", f"{PT}/umbel_fruits_dry.png", alpha=True, rough=0.85, two_sided=True)
    for c in ("cream", "tan", "brown", "aged"):
        M[f"cap_{c}"] = pbr(f"M_MushCap_{c}", f"{MT}/cap_{c}_albedo.png", f"{MT}/cap_normal.png", rough=0.62, normal_strength=0.6)
    M["gills"] = pbr("M_MushGills", f"{MT}/gills_albedo.png", f"{MT}/gills_normal.png", rough=0.8, two_sided=True)
    M["stipe"] = pbr("M_MushStipe", f"{MT}/stipe_albedo.png", f"{MT}/stipe_normal.png", rough=0.7, normal_strength=0.5)
    rb = f"{ASSETS}/materials/textures/rock_boulder_dry/rock_boulder_dry"
    M["rock"] = pbr("M_Rock", f"{rb}_diff_2k.jpg", f"{rb}_nor_gl_2k.jpg", rough=0.85)
    return M


# ------------------------------------------------------------------ plant parts
def tube(mb, pts, radii, sides, mat, v_scale=1.0, cap_top=False):
    """Tapered tube along polyline pts (Vectors) with per-point radii."""
    rings = []
    n = len(pts)
    ref = Vector((1, 0, 0))
    for i, p in enumerate(pts):
        t = (pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]).normalized()
        a = t.cross(ref)
        if a.length < 1e-3:
            a = t.cross(Vector((0, 1, 0)))
        a.normalize()
        b = t.cross(a)
        ring = []
        for s in range(sides + 1):
            th = s / sides * math.tau
            ring.append(p + (a * math.cos(th) + b * math.sin(th)) * radii[i])
        rings.append(ring)
    length = 0
    U = []
    for i in range(n):
        if i:
            length += (pts[i] - pts[i - 1]).length
        U.append([(s / sides, length * v_scale) for s in range(sides + 1)])
    mb.grid(rings, U, mat, flip=False)
    if cap_top:
        c = mb.add_v(pts[-1])
        last = rings[-1]
        ids = [mb.add_v(p) for p in last]
        for s in range(sides):
            mb.face([ids[s], ids[s + 1], c], [(0, 0), (1, 0), (0.5, 0.5)], mat)


def leaf_card(mb, base, direction, up, length, width, droop, mat, segs=6, fold=0.25):
    """Arching leaf card: 3 columns (V-fold along rachis), UV v=0 base -> 1 tip."""
    d = direction.normalized()
    side = d.cross(up).normalized()
    nrm = side.cross(d).normalized()
    P, U = [], []
    for i in range(segs + 1):
        t = i / segs
        # arch: rises then droops
        pos = base + d * (length * t) + nrm * (length * (0.35 * t - droop * t * t))
        w = width * (0.35 + 0.65 * math.sin(math.pi * min(1.0, t * 0.85 + 0.15)))
        row = [pos - side * w * 0.5 + nrm * (w * fold), pos, pos + side * w * 0.5 + nrm * (w * fold)]
        P.append(row)
        U.append([(0.5 - 0.5 * w / width, t), (0.5, t), (0.5 + 0.5 * w / width, t)])
    mb.grid(P, U, mat)


def disc(mb, center, normal, radius, mat, segs=8, dome=0.3):
    n = normal.normalized()
    a = n.cross(Vector((0, 0, 1)) if abs(n.z) < 0.95 else Vector((1, 0, 0))).normalized()
    b = n.cross(a)
    c = mb.add_v(center + n * radius * dome)
    ring = []
    for s in range(segs):
        th = s / segs * math.tau
        ring.append(mb.add_v(center + (a * math.cos(th) + b * math.sin(th)) * radius))
    for s in range(segs):
        s2 = (s + 1) % segs
        th0, th1 = s / segs * math.tau, (s + 1) / segs * math.tau
        mb.face([c, ring[s], ring[s2]], [(0.5, 0.5), (0.5 + 0.5 * math.cos(th0), 0.5 + 0.5 * math.sin(th0)),
                                         (0.5 + 0.5 * math.cos(th1), 0.5 + 0.5 * math.sin(th1))], mat)


def umbel(mb, top, axis, rays, ray_len, ray_mat, head_mat, head_r, rng, broken=0.0, spread=(0.45, 1.05)):
    axis = axis.normalized()
    a = axis.cross(Vector((1, 0, 0))).normalized()
    b = axis.cross(a)
    for k in range(rays):
        th = k / rays * math.tau + rng.uniform(-0.15, 0.15)
        el = rng.uniform(*spread)  # angle from axis
        d = (axis * math.cos(el) + (a * math.cos(th) + b * math.sin(th)) * math.sin(el)).normalized()
        L = ray_len * rng.uniform(0.8, 1.15)
        if rng.random() < broken:
            L *= rng.uniform(0.25, 0.6)
            end = top + d * L
            tube(mb, [top, end], [0.0025, 0.0018], 3, ray_mat)
            continue
        mid = top + d * L * 0.55 + axis * L * 0.08
        end = top + d * L + axis * L * 0.12
        tube(mb, [top, mid, end], [0.003, 0.0025, 0.002], 3, ray_mat)
        hn = (d * 0.5 + axis).normalized()
        disc(mb, end + hn * 0.004, hn, head_r * rng.uniform(0.85, 1.15), head_mat, 8, 0.35)
        disc(mb, end - hn * 0.002, hn, head_r * 0.75, head_mat, 6, 0.5)


def rosette(mb, rng, n, length, width, mats, droop=0.55, z=0.01):
    for k in range(n):
        th = k / n * math.tau + rng.uniform(-0.3, 0.3)
        el = rng.uniform(0.35, 0.75)  # elevation of leaf start
        d = Vector((math.cos(th) * math.cos(el), math.sin(th) * math.cos(el), math.sin(el)))
        L = length * rng.uniform(0.75, 1.15)
        leaf_card(mb, Vector((0, 0, z)), d, Vector((0, 0, 1)), L, width * rng.uniform(0.85, 1.1),
                  droop * rng.uniform(0.8, 1.3), rng.choice(mats))


def stem_path(rng, height, lean=0.06, n=8, base=Vector((0, 0, 0))):
    pts = []
    lx, ly = rng.uniform(-lean, lean), rng.uniform(-lean, lean)
    for i in range(n + 1):
        t = i / n
        pts.append(base + Vector((lx * height * t * t, ly * height * t * t, height * t)))
    return pts


MAT_ORDER = ["leaf", "leaf_b", "leaf_dry", "stem", "stem_dry", "flower", "fruit", "fruit_dry"]


def plant(name, kind, seed, M):
    rng = random.Random(seed)
    mb = MB()
    mi = {k: i for i, k in enumerate(MAT_ORDER)}
    if kind == "young":
        rosette(mb, rng, 7, 0.42, 0.30, [mi["leaf"], mi["leaf_b"]], droop=0.5)
    elif kind in ("flowering", "fruiting"):
        H = rng.uniform(0.95, 1.25)
        rosette(mb, rng, 6, 0.5, 0.34, [mi["leaf"], mi["leaf_b"]] if kind == "flowering" else [mi["leaf_b"], mi["leaf_dry"]], droop=0.6)
        pts = stem_path(rng, H)
        tube(mb, pts, [0.018 - 0.011 * i / (len(pts) - 1) for i in range(len(pts))], 8, mi["stem"], 0.8)
        # cauline leaves with sheath
        for k, t in enumerate((0.3, 0.55)):
            p = pts[int(t * (len(pts) - 1))]
            th = rng.uniform(0, math.tau)
            d = Vector((math.cos(th), math.sin(th), 0.9))
            leaf_card(mb, p, d, Vector((0, 0, 1)), 0.22 - 0.06 * k, 0.16, 0.35, mi["leaf"] if kind == "flowering" else mi["leaf_b"])
        head = mi["flower"] if kind == "flowering" else mi["fruit"]
        top = pts[-1]
        axis = (pts[-1] - pts[-2]).normalized()
        umbel(mb, top, axis, 18, 0.13, mi["stem"], head, 0.032, rng)
        # two lateral umbels on branches
        for k in range(2):
            p = pts[int((0.62 + 0.12 * k) * (len(pts) - 1))]
            th = rng.uniform(0, math.tau)
            bd = Vector((math.cos(th) * 0.7, math.sin(th) * 0.7, 1.0)).normalized()
            bl = rng.uniform(0.16, 0.24)
            bend = p + bd * bl
            tube(mb, [p, p + bd * bl * 0.5, bend], [0.007, 0.006, 0.005], 6, mi["stem"])
            umbel(mb, bend, bd, 12, 0.09, mi["stem"], head, 0.024, rng)
    elif kind == "dry_stalk":
        H = rng.uniform(0.6, 0.95)
        pts = stem_path(rng, H, lean=0.3)
        tube(mb, pts, [0.011 - 0.007 * i / (len(pts) - 1) for i in range(len(pts))], 6, mi["stem_dry"], 0.8)
        umbel(mb, pts[-1], (pts[-1] - pts[-2]).normalized(), 16, 0.12, mi["stem_dry"], mi["fruit_dry"], 0.028, rng, broken=0.35)
        p = pts[int(0.65 * (len(pts) - 1))]
        bd = Vector((0.6, -0.3, 1.0)).normalized()
        tube(mb, [p, p + bd * 0.18], [0.006, 0.004], 5, mi["stem_dry"])
        umbel(mb, p + bd * 0.18, bd, 9, 0.06, mi["stem_dry"], mi["fruit_dry"], 0.015, rng, broken=0.5)
        # withered basal leaves lying low
        for k in range(4):
            th = rng.uniform(0, math.tau)
            d = Vector((math.cos(th), math.sin(th), 0.12))
            leaf_card(mb, Vector((0, 0, 0.01)), d, Vector((0, 0, 1)), rng.uniform(0.3, 0.45), 0.26, 0.2, mi["leaf_dry"])
    elif kind == "dry_root":
        # old root crown: broken stem stubs + one fallen stalk + flat dead leaves (mushroom habitat)
        for k in range(rng.randint(3, 5)):
            off = Vector((rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06), -0.02))
            h = rng.uniform(0.05, 0.18)
            lean = Vector((rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), 1)).normalized()
            r = rng.uniform(0.011, 0.018)
            tube(mb, [off, off + lean * h * 0.5, off + lean * h], [r * 1.25, r, r * 0.9], 7, mi["stem_dry"], 1.0, cap_top=True)
        th = rng.uniform(0, math.tau)
        d = Vector((math.cos(th), math.sin(th), 0.0))
        L = rng.uniform(0.8, 1.1)
        fallen = [Vector((0, 0, 0.012)) + d * (L * t) + Vector((0, 0, 0.02 * math.sin(math.pi * t))) for t in np.linspace(0, 1, 7)]
        tube(mb, fallen, [0.012 - 0.006 * i / 6 for i in range(7)], 6, mi["stem_dry"], 0.8)
        umbel(mb, fallen[-1], (d + Vector((0, 0, 0.6))).normalized(), 9, 0.08, mi["stem_dry"], mi["fruit_dry"], 0.018, rng, broken=0.6)
        for k in range(3):
            th = rng.uniform(0, math.tau)
            leaf_card(mb, Vector((0, 0, 0.005)), Vector((math.cos(th), math.sin(th), 0.02)), Vector((0, 0, 1)),
                      rng.uniform(0.3, 0.42), 0.26, 0.05, mi["leaf_dry"], fold=0.05)
    me = mb.build(name, [M[k] for k in MAT_ORDER])
    # drop unused material slots so the GLB stays lean
    used = sorted({p.material_index for p in me.polygons})
    remap = {old: new for new, old in enumerate(used)}
    mats = [me.materials[i] for i in used]
    for p in me.polygons:
        p.material_index = remap[p.material_index]
    me.materials.clear()
    for m in mats:
        me.materials.append(m)
    return me


# ------------------------------------------------------------------ mushrooms (Pleurotus-like)
def mushroom_part(mb, rng, R, cap_h, stipe_h, stipe_r, origin, tilt, ecc, irregular, depress, inroll, wave,
                  cap_mat, segs=22):
    """One fruit body. Units metres. Cap built in local frame then tilted; stipe connects ground->cap."""
    o = Vector(origin)
    lobes = [rng.uniform(0, math.tau) for _ in range(3)]

    def Rtheta(th):
        r = 1.0 + irregular * (0.35 * math.sin(2 * th + lobes[0]) + 0.25 * math.sin(3 * th + lobes[1])
                               + 0.15 * math.sin(5 * th + lobes[2]))
        return R * r

    rot = Matrix.Rotation(tilt[0], 4, "X") @ Matrix.Rotation(tilt[1], 4, "Y")
    cap_base = o + Vector((ecc[0], ecc[1], stipe_h))

    def capP(local):
        return cap_base + (rot @ Vector(local))

    def top(s, th):
        Rt = Rtheta(th)
        dome = 1 - s ** 2
        sm = min(max((s - 0.88) / 0.12, 0.0), 1.0)
        funnel = 0.85 * s ** 1.4 - 0.35 * sm * sm * (3 - 2 * sm)
        z = cap_h * ((1 - depress) * dome + depress * funnel)
        r = Rt * s
        if s > 0.8 and inroll > 0:
            k_ = (s - 0.8) / 0.2
            r -= Rt * inroll * 0.10 * k_ * k_
            z -= cap_h * inroll * 0.7 * k_ * k_
        z += wave * R * math.sin(6 * th + lobes[0]) * s ** 3
        return Rt, r, z + cap_h * 0.35

    # top surface: s 0..1 from centre to margin
    S_TOP = [0.0, 0.12, 0.26, 0.42, 0.58, 0.72, 0.84, 0.93, 1.0]
    P, U = [], []
    for s in S_TOP:
        row, urow = [], []
        for k in range(segs + 1):
            th = k / segs * math.tau
            Rt, r, z = top(s, th)
            row.append(capP((r * math.cos(th), r * math.sin(th), z)))
            urow.append((0.5 + 0.5 * s * math.cos(th) * Rt / R / 1.4, 0.5 + 0.5 * s * math.sin(th) * Rt / R / 1.4))
        P.append(row)
        U.append(urow)
    mb.grid(P, U, cap_mat, flip=True)
    # underside (gills): follows the top minus flesh thickness, decurrent into the stipe
    S_UND = [1.0, 0.86, 0.68, 0.5, 0.34]
    P2, U2 = [P[-1]], [[(0.5 + 0.5 * math.cos(k / segs * math.tau), 0.5 + 0.5 * math.sin(k / segs * math.tau)) for k in range(segs + 1)]]
    for j, s in enumerate(S_UND[1:], 1):
        row, urow = [], []
        for k in range(segs + 1):
            th = k / segs * math.tau
            Rt, r, z = top(s, th)
            r = max(r, stipe_r * 1.2)
            z -= cap_h * (0.12 + 0.55 * (1 - s) ** 1.2) + cap_h * 0.35 * max(0.0, (0.5 - s) / 0.5) ** 2
            row.append(capP((r * math.cos(th), r * math.sin(th), z)))
            urow.append((0.5 + 0.5 * s * math.cos(th), 0.5 + 0.5 * s * math.sin(th)))
        P2.append(row)
        U2.append(urow)
    mb.grid(P2, U2, 1, flip=True)  # gills slot = 1
    # stipe: from ground (slightly buried) to underside centre ring, tapering, eccentric
    top_ring = P2[-1]
    ssegs = 12
    rings, Us = [], []
    n_r = 6
    for i in range(n_r + 1):
        t = i / n_r
        c = o + Vector((ecc[0] * t * t, ecc[1] * t * t, -0.006 + (stipe_h + 0.006) * t))
        rr = stipe_r * (0.75 + 0.25 * t + 0.25 * math.sin(math.pi * t) * 0.6)
        ring = []
        for k in range(ssegs + 1):
            th = k / ssegs * math.tau
            ring.append(c + Vector((math.cos(th) * rr, math.sin(th) * rr, 0)))
        if i == n_r:  # blend into underside
            ring = [top_ring[int(round(k / ssegs * segs)) % segs].lerp(ring[k], 0.6) for k in range(ssegs + 1)]
        rings.append(ring)
        Us.append([(k / ssegs, 1 - t) for k in range(ssegs + 1)])
    mb.grid(rings, Us, 2, flip=False)  # stipe slot = 2


MUSH = {
    # name: list of fruit bodies (R cap radius m, cap_h, stipe_h, stipe_r, origin, tilt, ecc, irregular, depress, inroll, wave), cap colour
    "mushroom_young": ([dict(R=0.022, cap_h=0.016, stipe_h=0.028, stipe_r=0.008, origin=(0, 0, 0), tilt=(0.08, -0.05),
                             ecc=(0.002, 0), irregular=0.08, depress=0.0, inroll=1.0, wave=0.0)], "cream"),
    "mushroom_adult": ([dict(R=0.048, cap_h=0.018, stipe_h=0.045, stipe_r=0.011, origin=(0, 0, 0), tilt=(0.12, 0.1),
                             ecc=(0.008, 0.004), irregular=0.12, depress=0.25, inroll=0.35, wave=0.02)], "tan"),
    "mushroom_old": ([dict(R=0.075, cap_h=0.016, stipe_h=0.055, stipe_r=0.014, origin=(0, 0, 0), tilt=(0.18, -0.1),
                           ecc=(0.015, -0.006), irregular=0.18, depress=0.9, inroll=0.0, wave=0.06)], "aged"),
    "mushroom_irregular": ([dict(R=0.042, cap_h=0.014, stipe_h=0.036, stipe_r=0.012, origin=(0, 0, 0), tilt=(0.35, 0.2),
                                 ecc=(0.018, 0.01), irregular=0.42, depress=0.35, inroll=0.2, wave=0.05)], "brown"),
    "mushroom_cluster": ([
        dict(R=0.050, cap_h=0.017, stipe_h=0.05, stipe_r=0.011, origin=(0, 0, 0), tilt=(0.25, 0.1), ecc=(0.012, 0.0), irregular=0.15, depress=0.35, inroll=0.3, wave=0.03),
        dict(R=0.036, cap_h=0.015, stipe_h=0.038, stipe_r=0.009, origin=(-0.018, 0.012, 0), tilt=(-0.35, -0.2), ecc=(-0.02, 0.015), irregular=0.2, depress=0.2, inroll=0.5, wave=0.02),
        dict(R=0.026, cap_h=0.015, stipe_h=0.026, stipe_r=0.008, origin=(0.012, -0.016, 0), tilt=(0.4, -0.35), ecc=(0.01, -0.02), irregular=0.12, depress=0.05, inroll=0.9, wave=0.0),
        dict(R=0.016, cap_h=0.011, stipe_h=0.016, stipe_r=0.006, origin=(0.004, 0.02, 0), tilt=(-0.3, 0.4), ecc=(0.0, 0.012), irregular=0.1, depress=0.0, inroll=1.0, wave=0.0),
    ], "tan"),
}


def mushroom(name, M, seed):
    rng = random.Random(seed)
    parts, col = MUSH[name]
    mb = MB()
    for p in parts:
        mushroom_part(mb, rng, cap_mat=0, **p)
    return mb.build(name, [M[f"cap_{col}"], M["gills"], M["stipe"]])


# ------------------------------------------------------------------ rocks
def rock(name, seed, size, flat, M):
    rng = np.random.default_rng(seed)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=4, radius=1.0)
    o = bpy.context.active_object
    o.name = name
    me = o.data
    me.name = name
    sys.path.insert(0, "/Users/notroot/casir-ai/blender/scripts")
    co = np.zeros(len(me.vertices) * 3)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    from mathutils import noise
    off = Vector(rng.random(3) * 100)
    out = []
    for p in co:
        v = Vector(p)
        n = noise.fractal(v * 1.3 + off, 0.6, 2.0, 4) * 0.22 + noise.noise(v * 3.5 + off) * 0.05
        q = v * (1 + n)
        # faceted planes for a weathered boulder look
        q.z = q.z * flat
        if q.z < -0.15 * flat:
            q.z = -0.15 * flat + (q.z + 0.15 * flat) * 0.25  # flattened buried base
        out.append(q * size)
    me.vertices.foreach_set("co", np.array(out).ravel())
    me.update()
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.02)
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in me.polygons:
        p.use_smooth = True
    me.materials.append(M["rock"])
    # bury ~20 % of height
    o.location = (0, 0, 0)
    return o


# ------------------------------------------------------------------ Poly Haven grass / branches
def import_ph(asset, keep, decimate=None):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=f"{ROOT}/sources/polyhaven/{asset}/{asset}_1k.gltf")
    new = [o for o in bpy.data.objects if o not in before]
    res = []
    for o in new:
        if o.type != "MESH" or not any(o.name.startswith(k) for k in keep):
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        o.parent = None
        o.location = (0, 0, 0)
        if decimate:
            m = o.modifiers.new("Decimate", "DECIMATE")
            m.ratio = decimate
        res.append(o)
    return res


def grass_alpha(objs):
    """Poly Haven's glTF omits the separate Alpha map -> seed-head cards render opaque. Re-attach it."""
    done = set()
    for o in objs:
        for m in o.data.materials:
            if m is None or m.name in done:
                continue
            done.add(m.name)
            key = "grass_medium_02" if "grass_medium_02" in m.name else "grass_medium_01"
            nt = m.node_tree
            b = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = load_image(f"{ASSETS}/plants/textures/{key}_alpha_1k.jpg", True)
            uv = next((n for n in nt.nodes if n.type == "TEX_IMAGE" and n.image and "diff" in n.image.name), None)
            if uv and uv.inputs[0].links:
                nt.links.new(uv.inputs[0].links[0].from_socket, t.inputs[0])
            gt = nt.nodes.new("ShaderNodeMath")
            gt.operation = "GREATER_THAN"
            gt.inputs[1].default_value = 0.4
            nt.links.new(t.outputs["Color"], gt.inputs[0])
            nt.links.new(gt.outputs[0], b.inputs["Alpha"])
            m.use_backface_culling = False
            if hasattr(m, "surface_render_method"):
                m.surface_render_method = "DITHERED"


# ------------------------------------------------------------------ main
def tag(o, cls, variant, **kw):
    o["casir_class"] = cls
    o["casir_variant"] = variant
    o["representative"] = True
    for k, v in kw.items():
        o[k] = v


def link(o, col):
    for c in o.users_collection:
        c.objects.unlink(o)
    col.objects.link(o)


def main():
    M = materials()
    report = {}
    cols = {k: collection(k) for k in ("Assets_Plants", "Assets_Mushrooms", "Assets_Rocks", "Assets_Grass", "Assets_Debris")}
    for k in cols:
        clear_collection(k)
    # plants
    plants = [("casir_young_rosette", "young", 11), ("casir_flowering", "flowering", 12), ("casir_fruiting", "fruiting", 13),
              ("casir_dry_stalk", "dry_stalk", 14), ("casir_dry_root_remnant", "dry_root", 15)]
    for i, (n, kind, seed) in enumerate(plants):
        o = bpy.data.objects.new(n, plant(n, kind, seed, M))
        cols["Assets_Plants"].objects.link(o)
        tag(o, "plant", kind, taxon="Prangos/Ferula (çaşır) — representative, not species-verified")
        export_glb([o], f"{ASSETS}/plants/{n}.glb")
        o.location = (i * 1.2, 4, 0)
        report[n] = tri_count(o)
    # mushrooms
    for i, n in enumerate(MUSH):
        o = bpy.data.objects.new(n, mushroom(n, M, 100 + i))
        cols["Assets_Mushrooms"].objects.link(o)
        tag(o, "mushroom", n.replace("mushroom_", ""), taxon="Pleurotus-like (çaşır mantarı) — representative sizes")
        export_glb([o], f"{ASSETS}/mushrooms/{n}.glb")
        o.location = (i * 0.25, 2, 0)
        report[n] = tri_count(o)
    # rocks (one GLB with variants, shared texture)
    rocks = []
    for i, (size, flat) in enumerate([(0.12, 0.6), (0.25, 0.55), (0.45, 0.5), (0.9, 0.45), (0.06, 0.7)]):
        o = rock(f"rock_{i}", 300 + i, size, flat, M)
        link(o, cols["Assets_Rocks"])
        tag(o, "rock", f"r{i}")
        rocks.append(o)
    export_glb(rocks, f"{ASSETS}/terrain/rocks.glb")
    for i, o in enumerate(rocks):
        o.location = (i * 2.0, 7, 0)
        report[o.name] = tri_count(o)
    # grass tufts + dry branches (Poly Haven CC0)
    gr = import_ph("grass_medium_01", ["grass_medium_01_tall_a", "grass_medium_01_tall_b", "grass_medium_01_tall_c",
                                       "grass_medium_01_mid_b", "grass_medium_01_small_b"])
    gr += import_ph("grass_medium_02", ["grass_medium_02_a", "grass_medium_02_c"], decimate=0.6)
    for o in gr:
        link(o, cols["Assets_Grass"])
        tag(o, "grass", o.name)
    grass_alpha(gr)
    export_glb(gr, f"{ASSETS}/plants/grass_tufts.glb")
    br = import_ph("dry_branches_medium_01", ["dry_branches_medium_01_a", "dry_branches_medium_01_b"], decimate=0.2)
    for o in br:
        link(o, cols["Assets_Debris"])
        tag(o, "debris", o.name)
    export_glb(br, f"{ASSETS}/plants/dry_branches.glb")
    for i, o in enumerate(gr + br):
        o.location = (i * 0.6, 10, 0)
        report[o.name] = tri_count(o)
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)
    return report


result = main()
