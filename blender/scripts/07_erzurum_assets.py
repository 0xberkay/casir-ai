"""Generate the editable Erzurum library and three external mesh LODs per variant."""
import json
import math
from pathlib import Path
from random import Random

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.noise import noise_vector, turbulence_vector

ROOT = Path(globals().get("PROJECT", Path.home() / "casir-ai"))
OUT = ROOT / "assets/erzurum"
OUT.mkdir(parents=True, exist_ok=True)
UP = Vector((0, 0, 1))
ZERO = Vector((0, 0, 0))
TAU = math.tau

# key, local representative, model count, target max height (m), foliage and bloom sRGB
FLORA = [
    ("astragalus", "Astragalus microcephalus", 4, .29, "74815b", "ba819d"),
    ("thymus", "Thymus fallax", 3, .14, "6f7950", "a46990"),
    ("festuca", "Festuca ovina", 6, .28, "707d50", "a39c78"),
    ("poa", "Poa longifolia", 5, .42, "788a55", "8b8c62"),
    ("artemisia", "Artemisia austriaca", 4, .34, "919c80", "b0a680"),
    ("acantholimon", "Acantholimon spp.", 3, .18, "697b65", "bb8e9e"),
    ("verbascum", "Verbascum speciosum", 3, .94, "8b946c", "dcb349"),
    ("achillea", "Achillea biebersteinii", 3, .47, "677b46", "d2ae4e"),
    ("centaurea", "Centaurea depressa", 3, .32, "7e885c", "7274a6"),
    ("rheum", "Rheum ribes", 3, .67, "717f44", "c4b99a"),
    ("trifolium", "Trifolium ambiguum", 3, .23, "657d47", "cda8bb"),
    ("rosa", "Rosa canina", 2, 1.25, "617344", "cc9eaa"),
    ("wild_dry", "Stipa / Koeleria / forb remnants", 6, .43, "a08b63", "a89472"),
]
DEBRIS = [("rock", "", 12), ("stone", "", 8), ("branch", "", 5), ("dry_tuft", "", 4)]


def rgb(value):
    srgb = [int(value[i:i+2], 16) / 255 for i in (0, 2, 4)]
    return tuple(v / 12.92 if v < .04045 else ((v + .055) / 1.055) ** 2.4 for v in srgb)


def tint(c, gain):
    return tuple(min(1, v * gain) for v in c)


def vel(a, x=1, y=1, z=0):
    return Vector((math.cos(a) * x, math.sin(a) * y, z))


class Geometry:
    def __init__(self, lod, seed):
        self.lod = lod
        self.r = Random(seed)
        self.vertices, self.colors, self.uvs, self.faces = [], [], [], []

    def point(self, v, c, uv):
        i = len(self.vertices)
        self.vertices.append(tuple(v))
        self.colors.append((*c, 1))
        self.uvs.append(uv)
        return i

    def tube(self, path, radius, color, sides=5, taper=.16):
        if self.lod == 2 and radius < .0022 and (path[-1] - path[0]).length < .045:
            return
        if self.lod == 2 and len(path) > 2:
            path = [path[0], path[-1]]
        sides = max(3, sides - self.lod)
        rings = []
        for i, p in enumerate(path):
            t = i / (len(path) - 1)
            axis = (path[min(i+1, len(path)-1)] - path[max(i-1, 0)]).normalized()
            right = axis.cross(UP if abs(axis.z) < .9 else Vector((0, 1, 0))).normalized()
            other = axis.cross(right)
            rad = radius * (1 - t * (1 - taper))
            ring = [self.point(p + rad * (right * math.cos(j*TAU/sides) + other * math.sin(j*TAU/sides)),
                               tint(color, .79 + .14 * math.cos(j*TAU/sides) + .16*t),
                               (j / sides, t)) for j in range(sides)]
            if rings:
                prev = rings[-1]
                self.faces.extend((prev[j], prev[(j+1)%sides], ring[(j+1)%sides], ring[j]) for j in range(sides))
            rings.append(ring)
        self.faces.extend((tuple(reversed(rings[0])), tuple(rings[-1])))

    def leaf(self, start, direction, length, width, color, bend=.1, form="lance", phase=0.0):
        d = Vector(direction).normalized()
        side = d.cross(UP)
        side = side.normalized() if side.length > .001 else Vector((1, 0, 0))
        top = side.cross(d).normalized()
        side = side * math.cos(phase) + top * math.sin(phase)
        top = side.cross(d).normalized()
        count = {"rheum": 14, "rose": 9, "grass": 5, "petal": 4, "pinnate": 7}.get(form, 5)
        count = max(2, count - 2 * self.lod)
        flat = self.lod >= 1 and width < (.07 if self.lod == 2 else .019)
        rings = []
        for i in range(count+1):
            t = i / count
            w = max(.006, math.sin(math.pi*t)) ** (.63 if form in ("rheum", "petal", "oval") else .92)
            if form == "grass":
                w = (1-t)**.85 * .85 + .012
            if form == "rheum":
                w *= (1.41 - .64*t) * (1 + .16 * math.sin(29*t))
            if form in ("rose", "pinnate"):
                w *= 1.0 if i % 2 == 0 else (.59 if form == "pinnate" else .78)
            p = start + d * (length*t) + top * (length*bend*t*t)
            fold = width * w * (.20 if form != "rheum" else .29)
            wave = math.sin(t * 21 + phase) * width * (.10 if form == "rheum" else .035)
            base = .66 + .31 * math.sqrt(t)
            edge = width * .5 * w
            left = self.point(p - side*edge + top*wave, tint(color, base*.91), (.06, t))
            right = self.point(p + side*edge - top*wave, tint(color, base*.83), (.94, t))
            if flat:
                row = (left,right)
                if rings:
                    q = rings[-1]
                    self.faces.append((q[0],q[1],row[1],row[0]))
            else:
                center = self.point(p + top*fold, tint(color, base*1.12), (.5, t))
                row = (left,center,right)
                if rings:
                    q = rings[-1]
                    self.faces += [(q[0], q[1], row[1], row[0]), (q[1], q[2], row[2], row[1])]
            rings.append(row)
        if form == "rheum" and self.lod == 0:
            for i in range(1, count - 2, 2):
                center = Vector(self.vertices[rings[i][1]]) + top * .0018
                for j in (0, 2):
                    tip = Vector(self.vertices[rings[i+2][j]]) + top * .0006
                    self.tube([center, center.lerp(tip, .55), tip], width * .0047, tint(color, 1.38), 3)

    def flower(self, p, size, color, petals=5, rise=.18, center=None, phase=0):
        if self.lod == 2:
            n = 5
            middle = self.point(p, tint(color,.77), (.5,.5))
            rim = [self.point(p + vel(phase + TAU*i/n, size, size, size*rise), color, (.5,.7))
                   for i in range(n)]
            self.faces.extend((middle, rim[i], rim[(i+1)%n]) for i in range(n))
            return
        for i in range(petals if self.lod == 0 else max(3, petals - self.lod)):
            a = phase + i * TAU / (petals if self.lod == 0 else max(3, petals - self.lod))
            self.leaf(p + vel(a, size*.09, size*.09), vel(a, 1, 1, rise), size,
                      size * (.81 if petals < 6 else .44), tint(color, .88 + .17 * (i % 3)/2),
                      bend=.24 if rise < .5 else -.18, form="petal", phase=.17)
        if center is not None:
            self.tube([p - UP*size*.12, p + UP*size*.16], size * .31, center, 7, .86)

    def make(self, name, material, collection, smooth=True):
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(self.vertices, [], self.faces)
        mesh.update()
        mesh.materials.append(material)
        rgba = mesh.color_attributes.new(name="SurfaceColor", type="FLOAT_COLOR", domain="POINT")
        rgba.data.foreach_set("color", [v for col in self.colors for v in col])
        uvs = mesh.uv_layers.new(name="PBR")
        uvs.uv.foreach_set("vector", [v for loop in mesh.loops for v in self.uvs[loop.vertex_index]])
        for p in mesh.polygons:
            p.use_smooth = smooth
        obj = bpy.data.objects.new(name, mesh)
        collection.objects.link(obj)
        return obj


def compound(g, p, direction, length, width, color, pairs=4, form="oval"):
    d = Vector(direction).normalized()
    s = d.cross(UP).normalized()
    if g.lod == 2:
        g.leaf(p,d,length + width*.48,width*1.28,color,bend=-.12,form="pinnate")
        return
    g.tube([p, p + d * length], width*.032, tint(color, .75), 3)
    for i in range(pairs):
        t = (i + 1) / (pairs + 1)
        for sign in (-1, 1):
            g.leaf(p + d*length*t, d*.62 + s*sign + UP*.19, width * (1.1 - .45*t),
                   width*.45, color, bend=-.16, form=form, phase=.28*sign)
    g.leaf(p + d * length*.88, d, width*.77, width*.39, color, form=form)


def grasses(g, kind, variant, h, color, panicle):
    r = g.r
    dry = kind in ("wild_dry", "dry_tuft")
    poa = kind == "poa"
    n = 32 + variant * 4 if kind == "festuca" else 21 + variant * 3
    breadth = (.0029 if kind == "festuca" else .010 if poa else .006)
    inner = vel(r.random()*TAU, .026, .035, -.012)
    for i in range(n):
        a, height, arch = r.random()*TAU, r.uniform(.20, .91), r.uniform(.36, 1.6)
        p = inner + vel(a, r.uniform(.009, .075), r.uniform(.009, .082))
        c = tint(rgb("a99b75") if not dry and r.random() < .22+variant*.035 else color, r.uniform(.68, 1.18))
        if i % (1, 2, 5)[g.lod]:
            continue
        d = vel(a, arch, arch*.83, 1.5)
        g.leaf(p, d, h*height, breadth*r.uniform(.70, 1.3), c, bend=r.uniform(-.57,-.18),
               form="grass", phase=r.uniform(-.8,.8))
    n_stems = (4 + variant) if kind != "dry_tuft" else 2 + variant
    for i in range(max(1, n_stems - g.lod*2)):
        a = r.random()*TAU
        p = inner + vel(a, .025, .035)
        q = p + vel(a, h*.27, h*.32, h*r.uniform(.68, 1.0))
        g.tube([p, p.lerp(q, .53) - vel(a, h*.035, h*.032), q], .0012 if not dry else .00155,
               tint(color, 1.2), 4)
        for k in range(2):
            g.leaf(p.lerp(q, .26 + .31*k), vel(a + k*2.1, .8,.8, 1),
                   h*.34, breadth*.85, color, bend=-.29, form="grass")
        if kind == "festuca" and variant == 0:
            continue
        for j in range(max(2, (6 if poa else 5)-g.lod)):
            t = j / 6
            base = p.lerp(q, .72 + .25*t)
            for branch in range(3 if poa and g.lod == 0 else 2):
                a += 2.39
                tip = base + vel(a, h*(.16 if poa else .044)*(1-t), h*(.14 if poa else .041)*(1-t), h*.055)
                g.tube([base, tip], .00066, panicle, 3)
                for k in range(2 if g.lod == 0 else 1):
                    g.leaf(tip.lerp(base, k*.19), vel(a+k, .24, .28, 1), h*.043, .0034,
                           tint(panicle, 1.08 - k*.18), form="oval")


def cushions(g, kind, variant, h, color, bloom):
    r = g.r
    count = {"astragalus": 42, "thymus": 41, "acantholimon": 67}[kind]
    width = h * {"astragalus": 1.38, "thymus": 1.58, "acantholimon": 1.63}[kind]
    for i in range(count + variant*5):
        a = i * 2.39996 + r.uniform(-.21,.21)
        t = math.sqrt((i+.5)/(count+variant*5))
        peak = vel(a, width*t, width*t*.87, h*(.33+.58*math.sqrt(1-t*t))*r.uniform(.66, 1.0))
        root = vel(a+.3, width*t*.14, width*t*.17, -.018)
        mid = root.lerp(peak,.56) - UP*h*.10
        is_flower = r.random() < ((.04,.18,.39,.24)[variant] if kind != "acantholimon" else (.0,.03,.18)[variant])
        c = tint(color, r.uniform(.67,1.24))
        if i % (1, 2, 5)[g.lod]:
            continue
        g.tube([root, mid, peak], h*(.012 if kind == "astragalus" else .008), rgb("82735a"), 4)
        for k in range(5 - g.lod):
            b = a + k*2.39
            at = mid.lerp(peak, (k+.4)/5)
            if kind == "astragalus":
                compound(g, at, vel(b,1,1,.59), h*.20, h*.105, c, 4-g.lod)
            elif kind == "acantholimon":
                for m in range((5, 3, 2)[g.lod]):
                    g.leaf(at, vel(b+m*1.28, 1,.9,r.uniform(.05,.94)), h*r.uniform(.28,.50),
                           h*.015, c, bend=.21)
            else:
                for m in range(2):
                    g.leaf(at, vel(b+m*math.pi, .85,.8,.25), h*.13, h*.054, c, form="oval")
        if is_flower:
            top = peak + UP*h*.19
            g.tube([peak, top], h*.009, c, 3)
            for k in range(3-g.lod):
                if kind == "astragalus":
                    # Banner, paired wings and keel on the pea blossom.
                    p = top + vel(a+k*2.39,h*.045,h*.045,k*h*.024)
                    g.leaf(p, vel(a+k, .55,.55, 1), h*.085, h*.06, bloom, form="petal")
                    for shift in (-.6, .6):
                        g.leaf(p, vel(a+k+shift,1,1,.19), h*.082,h*.031,tint(bloom,.81),form="petal")
                else:
                    g.flower(top + vel(a+k*2.39,h*.041,h*.041,k*h*.043), h*.043, bloom, phase=a)


def rosette(g, kind, variant, h, color, bloom):
    r = g.r
    broad = kind == "rheum"
    count = (7 + variant if broad else 10 + variant*2) - 2*g.lod
    stem = rgb("865744") if broad else tint(color,.83)
    for i in range(count):
        a = i*2.40 + r.uniform(-.12,.12)
        s = r.uniform(.72, 1.18)
        p = vel(a, h*(.22 if broad else .087)*s,h*(.20 if broad else .087)*s,h*(.20 if broad else .07)*s)
        g.tube([ZERO - UP*.02, p*.48 + UP*h*.022, p], h*(.013 if broad else .006)*s, stem, 6, .52)
        g.leaf(p, vel(a,1,1,r.uniform(.10,.43)), h*(.50 if broad else .39)*s,
               h*(.55 if broad else .13)*s, tint(color,r.uniform(.7,1.22)),
               bend=r.uniform(-.29,-.14), form="rheum" if broad else "lance", phase=r.uniform(-.32,.32))
    if variant == 0:
        return
    top = vel(r.random()*TAU, h*.13,h*.11,h)
    g.tube([ZERO-UP*.019, top*.38 - UP*.028, top*.76, top], h*(.026 if broad else .016), stem, 8)
    for i in range((11 if broad else 13) - 3*g.lod):
        t = .53 + i*.43/max(1, ((11 if broad else 13) - 3*g.lod)-1)
        a = i*2.39
        p = top*t
        if broad:
            q = p + vel(a, h*.26*(1-t),h*.27*(1-t),h*.10)
            g.tube([p,p.lerp(q,.6),q],h*.006,stem,4)
            if variant == 2:
                for k in range(4-g.lod):
                    g.flower(q + vel(a+k*2.4,h*.021,h*.024,h*.013*k),h*.014,bloom,3,rise=.8)
        else:
            q = p + vel(a,h*.037,h*.037,h*.018)
            g.leaf(p, vel(a,1,1,.27),h*.074*(1-t+.38),h*.022,color,form="oval")
            if variant == 2 and i % 3 != 0:
                g.flower(q,h*.031,bloom,5,.65,rgb("b37d37"),a)
            else:
                g.leaf(q,vel(a,.5,.5,1),h*.026,h*.013,tint(bloom,.66),form="oval")


def forbs(g, kind, variant, h, color, bloom):
    r = g.r
    count = {"artemisia": 20, "achillea": 7, "centaurea": 6, "trifolium": 17, "rosa": 9}[kind]
    wood = rgb("75614a") if kind == "rosa" else tint(color,.74)
    for i in range(count + variant):
        a = i*2.39996 + r.uniform(-.38,.38)
        spread = h * r.uniform(.17,.69)
        peak = vel(a, spread, spread*.84, h*r.uniform(.41,1.0))
        root = vel(a,h*.075,h*.077,-.022)
        mid = root.lerp(peak,.49) + UP*h*(.06 if kind == "rosa" else .015)
        if i % (1, 2, 4)[g.lod]:
            continue
        g.tube([root,mid,peak], h*(.012 if kind == "rosa" else .006),wood,6)
        for k in range(7-g.lod):
            t = (k+.4)/7
            b = a+k*2.42
            p = root.lerp(mid,t*2) if t < .5 else mid.lerp(peak, t*2-1)
            leaf_size = h*(1.0-.62*t)
            c = tint(color, r.uniform(.71,1.18))
            if kind in ("artemisia", "achillea", "rosa"):
                if kind == "rosa" and k % 2 == 0:
                    g.leaf(p, vel(b,.85,.82,-.34),h*.036,h*.016,wood, bend=-.5)
                compound(g,p,vel(b,1,1,.48),leaf_size*(.23 if kind=="achillea" else .16),
                         leaf_size*(.031 if kind=="achillea" else .076),c,max(2,(6 if kind=="achillea" else 4)-g.lod),
                         "rose" if kind=="rosa" else "lance")
            elif kind == "trifolium":
                q = p + vel(b,leaf_size*.18,leaf_size*.18,leaf_size*.18)
                g.tube([p, q], h*.004, wood, 3)
                for shift in (-.88,0,.88):
                    g.leaf(q,vel(b+shift,1,1,.35),leaf_size*.137,leaf_size*.079,c,form="oval")
            else:
                g.leaf(p,vel(b,1,1,.39),leaf_size*.28,leaf_size*.058,c,bend=-.29)
        if kind == "artemisia":
            continue
        if kind == "achillea":
            if variant == 0 and i % 3:
                continue
            for k in range(8-g.lod*2):
                p = peak + vel(a+k*2.399, h*.12*math.sqrt((k+.25)/8),h*.12*math.sqrt((k+.25)/8),h*.08)
                g.tube([peak-UP*h*.12,p],h*.0025,wood,3)
                for j in range(3-g.lod):
                    g.flower(p+vel(a+j*2.4,h*.014,h*.014),h*.012,bloom,5,.24,tint(bloom,.75))
        elif kind == "centaurea":
            for k in range(7-g.lod):
                g.leaf(peak-UP*h*.025,vel(a+k*.89,.51,.51,1),h*.042,h*.012,tint(color,.75),form="oval")
            if variant or i % 2 == 0:
                g.flower(peak,h*.056,bloom,9,1.1,tint(bloom,.47),a)
        elif kind == "trifolium":
            if i % (3 if variant==0 else 2) == 0:
                for k in range(10-g.lod*3):
                    b = a+k*2.4
                    g.leaf(peak+vel(b,h*.033,h*.033,h*.008*(k%4)),vel(b,1,1,r.uniform(.35,1.5)),
                           h*.055,h*.017,tint(bloom,1.0-(k%3)*.14),bend=.34,form="petal")
        elif i % 3 == 0:
            if variant == 1:
                g.flower(peak,h*.035,bloom,5,.21,rgb("c6a362"),a)
            else:
                g.leaf(peak,vel(a,.28,.27,1),h*.035,h*.018,tint(bloom,.81),form="oval")


def debris(g, variant):
    r = g.r
    h = r.uniform(.21,.57)
    for i in range((6 + variant) - 2*g.lod):
        a = r.random()*TAU
        p = vel(a, r.uniform(.01,.16),r.uniform(.02,.15),r.uniform(-.013,.024))
        q = p + vel(a,h*r.uniform(.36,1.1),h*r.uniform(.33,1.1),h*r.uniform(.06,.28))
        mid = p.lerp(q,.5) + UP*r.uniform(.006,.036)
        c = tint(rgb("806d53"),r.uniform(.72,1.23))
        g.tube([p,mid,q],r.uniform(.003,.011),c,7)
        for j in range(3-g.lod):
            b = mid.lerp(q,(j+1)/4)
            tip = b + vel(a+(-1)**j*.75,h*.31,h*.32,h*r.uniform(.05,.42))
            g.tube([b,b.lerp(tip,.54)+UP*.013,tip],.0047,c,5)
            g.leaf(tip,vel(a+1.3,1,.85,-.44),h*.19,h*.023,rgb("a28c65"),bend=-.66)


def rock(g, variant, pebble):
    """Convex fracture envelope with planar clusters, broken edges and layered micro-relief."""
    r = g.r
    sx = r.uniform(.49, 1.44) if not pebble else r.uniform(.027,.104)
    sy = sx*r.uniform(.51,1.06)
    sz = sx*r.uniform(.25,1.12)
    offset = Vector((variant*3.71 + (50 if pebble else 0), 7.5, 12.2))
    bm = bmesh.new()
    for i in range(48 if not pebble else 28):
        a = i * 2.39996
        z = 1 - 2 * (i+.5) / (48 if not pebble else 28)
        rad = math.sqrt(1-z*z)
        p = vel(a,rad,rad,z)
        p *= .80 + r.random()*.42
        p.x = max(-.78, min(.89, p.x + p.z*.24))
        p.y = max(-.86,min(.79,p.y + p.x*.12))
        p.z = max(-.29,min(.77,p.z + p.x*(.20 if variant%3 else -.38)))
        bm.verts.new(p)
    bmesh.ops.convex_hull(bm, input=list(bm.verts))
    bm.normal_update()
    for v in list(bm.verts):
        if not v.link_faces:
            bm.verts.remove(v)
    tone = rgb(("918778","77766d","a29a89","7d7565","9b8a74","747671")[variant%6])
    cuts = ((8,4,1) if not pebble else (4,2,1))[g.lod]
    for f in bm.faces:
        if len(f.verts) != 3:
            continue
        n = f.normal
        a,b,c = (v.co.copy() for v in f.verts)
        # Small triangles share their edge positions across original facets.
        rows = []
        for i in range(cuts+1):
            row = []
            for j in range(cuts-i+1):
                p = a+(b-a)*(i/cuts)+(c-a)*(j/cuts)
                grain = noise_vector(offset+p*14.0)
                ridge = math.sin((p.z+p.x*.21+grain.z*.011)*53 + variant)
                lichen = turbulence_vector(p*5+offset, 3, False).x
                displace = grain * (.023 if not pebble else .029) + p.normalized()*ridge*.009
                v = p+displace
                pos = Vector((v.x*sx,v.y*sy,v.z*sz))
                col = tint(tone, .81+.17*grain.x+.10*ridge+max(0,p.z)*.15)
                if n.z > .08 and lichen > .35 and variant%3 != 0:
                    spot = rgb("85846a" if lichen>.52 else "777956")
                    blend = min(.78,max(0,lichen-.35)*4)
                    col = tuple(x*(1-blend)+y*blend for x,y in zip(col,spot))
                uv = (p.x*.83+p.y*.44+.54, p.z*.69+p.y*.63+.47)
                row.append(g.point(pos,col,uv))
            rows.append(row)
        for i in range(cuts):
            for j in range(cuts-i):
                g.faces.append((rows[i][j], rows[i+1][j], rows[i][j+1]))
                if j < cuts-i-1:
                    g.faces.append((rows[i+1][j], rows[i+1][j+1], rows[i][j+1]))
    bm.free()


def image(name, data, space):
    pixels = np.ones((*data.shape[:2],4),np.float32)
    pixels[:,:,:data.shape[2]] = data
    im = bpy.data.images.new(name, width=data.shape[1], height=data.shape[0], alpha=True)
    im.colorspace_settings.name = space
    im.pixels.foreach_set(pixels.ravel())
    im.update()
    im.filepath_raw = str(OUT / (name + ".png"))
    im.file_format = "PNG"
    im.save()
    im.pack()
    return im


def materials():
    rng = np.random.default_rng(481)
    u,v = np.meshgrid(np.linspace(0,1,256,endpoint=False),np.linspace(0,1,256,endpoint=False))
    ribs = .53 + .15 * np.cos((u-.5)*45 + v*10) + .07 * np.cos(u*167+v*3) + rng.normal(0,.035,u.shape)
    x,y = np.gradient(ribs*.21)
    alpha = np.ones_like(u)
    for _ in range(23):
        px,py = rng.uniform(.10,.9),rng.uniform(.16,.87)
        alpha[((u-px)/.0039)**2+((v-py)/.009)**2<1] = 0
    grey = np.clip(.76 + ribs*.23,0,1)
    albedo = image("leaf_albedo_mask", np.stack((grey,grey,grey*.98,alpha),axis=-1), "sRGB")
    normal = image("leaf_normal", np.stack((.5-y*2,.5-x*2,np.ones_like(u)),axis=-1), "Non-Color")
    rough = image("leaf_roughness", (.67+ribs*.18)[...,None].repeat(3,axis=2), "Non-Color")

    def make(name, images, strength, mask=False):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        nt = mat.node_tree
        bs = nt.nodes.get("Principled BSDF")
        attr = nt.nodes.new("ShaderNodeVertexColor")
        attr.layer_name = "SurfaceColor"
        maps = []
        for im in images:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = im
            maps.append(tex)
        # Vertex-color tint is applied by glTF COLOR_0. The Blender graph mirrors that output.
        mix = nt.nodes.new("ShaderNodeMixRGB")
        mix.blend_type = "MULTIPLY"
        mix.inputs[0].default_value = 1.0
        nt.links.new(maps[0].outputs["Color"],mix.inputs[1])
        nt.links.new(attr.outputs["Color"],mix.inputs[2])
        nt.links.new(mix.outputs[0],bs.inputs["Base Color"])
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.inputs[0].default_value = strength
        nt.links.new(maps[1].outputs["Color"],nm.inputs["Color"])
        nt.links.new(nm.outputs[0],bs.inputs["Normal"])
        bs.inputs["Metallic"].default_value = 0
        if maps[2]:
            sep = nt.nodes.new("ShaderNodeSeparateColor")
            nt.links.new(maps[2].outputs["Color"],sep.inputs[0])
            nt.links.new(sep.outputs["Green"],bs.inputs["Roughness"])
        if mask:
            greater = nt.nodes.new("ShaderNodeMath")
            greater.operation = "GREATER_THAN"
            greater.inputs[1].default_value = .48
            nt.links.new(maps[0].outputs["Alpha"],greater.inputs[0])
            nt.links.new(greater.outputs[0],bs.inputs["Alpha"])
        return mat

    # Use the project's CC0 dry-boulder textures; tint and lichen are baked vertex color.
    stone_maps = [bpy.data.images.load(str(ROOT / "assets/terrain" / f"rocks_rock_boulder_dry_{kind}_2k.jpg"),check_existing=True)
                  for kind in ("diff", "nor_gl")]
    stone_maps[1].colorspace_settings.name = "Non-Color"
    for im in stone_maps:
        im.pack()
    return make("Erzurum Leaf and Bark", [albedo,normal,rough], .38, True), make("Erzurum Fractured Rock", [*stone_maps,rough], .71)


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    foliage, mineral = materials()
    reference = {"assets": {}, "groups": {}}
    for lod in range(3):
        lib = bpy.data.collections.new(f"Erzurum LOD{lod}")
        bpy.context.scene.collection.children.link(lib)
        for name, taxon, variants, *recipe in FLORA + DEBRIS:
            group = []
            for variant in range(variants):
                key = f"{name}_{variant+1:02d}"
                seed = 9179 + variant*1063 + sum(ord(v)*13 for v in name)
                g = Geometry(lod, seed)
                stony = name in ("rock", "stone")
                if recipe:
                    h, leaf, flower = recipe
                    h *= g.r.uniform(.72,1.17)
                    palette = tint(rgb(leaf),g.r.uniform(.82,1.15))
                    args = (g, name, variant, h, palette, rgb(flower))
                    if name in ("festuca","poa","wild_dry"):
                        grasses(*args)
                    elif name in ("astragalus","thymus","acantholimon"):
                        cushions(*args)
                    elif name in ("verbascum","rheum"):
                        rosette(*args)
                    else:
                        forbs(*args)
                elif stony:
                    rock(g, variant, name == "stone")
                elif name == "dry_tuft":
                    grasses(g,name,variant,.21+variant*.028,rgb("ab956b"),rgb("938063"))
                else:
                    debris(g,variant)
                obj = g.make(f"{key}_LOD{lod}", mineral if stony else foliage, lib)
                obj["species"] = taxon or name
                obj["variant"] = variant+1
                obj["lod"] = lod
                if lod == 0:
                    obj.asset_mark()
                    obj.asset_data.description = f"{taxon or name} – Erzurum rangeland, metres"
                    reference["assets"][key] = {"group":name,"taxon":taxon,
                        "width":round(max(obj.dimensions.x,obj.dimensions.y),3),
                        "height":round(max(v.co.z for v in obj.data.vertices),3)}
                group.append(key)
            reference["groups"][name] = group

    # For glTF use the exporter's supported single image inputs and COLOR_0.
    # Save the richer editable shader graphs first.
    for lib in bpy.context.scene.collection.children:
        lod = int(lib.name[-1])
        for index, obj in enumerate(lib.objects):
            obj.location = ((index % 11) * 3.7,(index // 11) * 3.7, lod * -8)
        if lod != 0:
            lib.hide_viewport = True
            lib.hide_render = True
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(ROOT / "blender/erzurum_library.blend"))

    for mat in (foliage, mineral):
        nt = mat.node_tree
        bs = nt.nodes.get("Principled BSDF")
        mix = next(n for n in nt.nodes if n.type == "MIX_RGB")
        tex = mix.inputs[1].links[0].from_node
        nt.links.new(tex.outputs["Color"],bs.inputs["Base Color"])
    for lod in range(3):
        lib = bpy.data.collections[f"Erzurum LOD{lod}"]
        lib.hide_viewport = False
        bpy.ops.object.select_all(action="DESELECT")
        for obj in lib.objects:
            obj.location = ZERO
            obj.select_set(True)
        bpy.ops.export_scene.gltf(filepath=str(OUT / f"erzurum_lod{lod}.glb"),
            export_format="GLB",use_selection=True,export_vertex_color="ACTIVE",
            export_all_vertex_colors=False,export_tangents=True)
    (OUT / "catalog.json").write_text(json.dumps(reference,indent=2,ensure_ascii=False))
    return {"variants":len(reference["assets"]), "mesh_lods":len(bpy.data.meshes)}


result = build()
