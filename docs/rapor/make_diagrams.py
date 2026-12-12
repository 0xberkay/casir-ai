"""ÇAŞIR-AI proje raporu diyagramları (docs/rapor/diagrams/*.svg)."""
import math, os, random

OUT = os.path.join(os.path.dirname(__file__), "diagrams")
os.makedirs(OUT, exist_ok=True)

DARK, BRAND, LIME = "#12261a", "#2f7d32", "#b5e853"
INK, INK2, LINE = "#1b211c", "#5b655d", "#cfd8ce"
BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"
FONT = "Helvetica Neue, Helvetica, Arial, sans-serif"

STYLES = {  # fill, stroke, accent
    "godot": ("#ffffff", "#9db59b", BRAND),
    "ai": ("#f2f7fe", "#9cc2ee", BLUE),
    "client": ("#fff6f0", "#f3b896", ORANGE),
    "off": ("#effaf6", "#98d8c6", AQUA),
}


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def svg(w, h, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" '
            f'font-family="{FONT}">\n<defs>'
            f'<marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
            f'<path d="M0,0 L10,5 L0,10 z" fill="{INK2}"/></marker>'
            f'<marker id="ahg" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
            f'<path d="M0,0 L10,5 L0,10 z" fill="{BRAND}"/></marker>'
            f'<filter id="sh" x="-5%" y="-5%" width="110%" height="120%"><feDropShadow dx="0" dy="1.5" stdDeviation="1.5" flood-color="#000" flood-opacity="0.10"/></filter>'
            f'</defs>\n{body}\n</svg>\n')


def box(x, y, w, h, title, lines=(), style="godot", tsize=13.5, lsize=10.5):
    fill, stroke, acc = STYLES[style]
    out = [f'<g filter="url(#sh)"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="9" fill="{fill}" stroke="{stroke}" stroke-width="1.4"/></g>',
           f'<rect x="{x}" y="{y + 10}" width="4" height="{h - 20}" rx="2" fill="{acc}"/>']
    total = tsize + 4 + len(lines) * (lsize + 3.5)
    ty = y + (h - total) / 2 + tsize
    out.append(f'<text x="{x + 14}" y="{ty:.1f}" font-size="{tsize}" font-weight="700" fill="{INK}">{esc(title)}</text>')
    for i, l in enumerate(lines):
        out.append(f'<text x="{x + 14}" y="{ty + 5 + (i + 1) * (lsize + 3.5):.1f}" font-size="{lsize}" fill="{INK2}">{esc(l)}</text>')
    return "\n".join(out)


def arrow(x1, y1, x2, y2, both=False, color=INK2, dash=False, marker="ah", width=1.6):
    d = ' stroke-dasharray="5 4"' if dash else ""
    ms = f' marker-start="url(#{marker})"' if both else ""
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color}" stroke-width="{width}"{d}{ms} marker-end="url(#{marker})"/>'


def label(x, y, text, size=10.5, color=INK2, anchor="start", weight="400", bg=None):
    t = f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}" text-anchor="{anchor}" font-weight="{weight}">{esc(text)}</text>'
    if bg:
        wv = len(text) * size * 0.56 + 10
        x0 = x - (wv / 2 if anchor == "middle" else (wv - 5 if anchor == "end" else 5))
        t = f'<rect x="{x0:.1f}" y="{y - size - 1}" width="{wv:.1f}" height="{size + 7}" rx="4" fill="{bg}"/>' + t
    return t


# ---------------------------------------------------------------- 1) Mimari
def architecture():
    W, H = 1000, 640
    b = [f'<rect width="{W}" height="{H}" rx="14" fill="#f7f9f5"/>']
    bands = [(20, "İstemciler", "kullanıcı arayüzü", 120), (172, "Godot 4.7", "çalışma zamanı · Metal", 132),
             (342, "Yapay zekâ", "Python · Apple MLX", 120), (500, "Çevrim dışı", "içerik · veri · eğitim", 120)]
    for y, t, s, h in bands:
        b.append(f'<rect x="16" y="{y}" width="{W - 32}" height="{h}" rx="12" fill="#ffffff" stroke="{LINE}"/>')
        b.append(f'<rect x="16" y="{y}" width="138" height="{h}" rx="12" fill="{DARK}"/>')
        b.append(f'<rect x="140" y="{y}" width="14" height="{h}" fill="{DARK}"/>')
        b.append(label(30, y + h / 2 - 2, t, 15, "#ffffff", weight="700"))
        b.append(label(30, y + h / 2 + 16, s, 10, "#9fb6a3"))
    # bant 1
    b.append(box(170, 34, 250, 92, "Harita oluşturucu", ["seed · bölge sayısı · mantar sıklığı", "kuşbakışı bölge önizlemesi"], "client"))
    b.append(box(450, 34, 250, 92, "Görev raporu + inceleme", ["onaylı tespit, harita, bölge tablosu", "kullanıcı: mantar / değil"], "client"))
    b.append(box(730, 34, 250, 92, "Android Companion", ["Kotlin · Jetpack Compose", "Kamera · Harita · Liste"], "client"))
    # bant 2
    xs = [170, 336, 502, 668, 834]
    t2 = [("Dünya", ["arazi · dere · orman", "77 bitki varlığı"]), ("Survey dronu", ["uçuş fiziği", "stabilize kamera"]),
          ("Görev planlayıcı", ["bölge · şerit", "yakın inceleme"]), ("YOLO worker", ["640 px kare", "araziye izdüşüm"]),
          ("Mobil köprü", ["TCP sunucu", "JPEG + JSON"])]
    for x, (t, l) in zip(xs, t2):
        b.append(box(x, 186, 146, 104, t, l, "godot", 13, 10))
    for i in range(4):
        b.append(arrow(xs[i] + 148, 238, xs[i + 1] - 2, 238, both=(i in (1, 2))))
    # bant 3
    t3 = [("Çaşır segmentasyonu", ["MLX · 256×256 üstten kare", "yedek: renk eşiği yöntemi"]),
          ("Mantar dedektörü", ["YOLO26n · 2 sınıf", "PyTorch → MLX (parity ✓)"]),
          ("Tür sınıflandırıcı", ["MLX · 64 px kırpıntı", "7 sınıf · yakın bakışta"])]
    for x, (t, l) in zip([336, 558, 780], t3):
        b.append(box(x, 356, 200, 92, t, l, "ai"))
    # bant 4
    t4 = [("Blender 5.3", ["MCP · Geometry Nodes", "GLB · PBR dokular"]), ("Dataset Studio", ["RGB + instance maske", "YOLO etiketi · seed"]),
          ("Eğitim", ["Ultralytics (MPS)", "MLX eğitim betikleri"]), ("Ağırlıklar", ["best.npz", "best.safetensors"])]
    x4 = [170, 380, 590, 800]
    for x, (t, l) in zip(x4, t4):
        b.append(box(x, 514, 180, 92, t, l, "off"))
    for i in range(3):
        b.append(arrow(x4[i] + 182, 560, x4[i + 1] - 2, 560))
    # bantlar arası
    b.append(arrow(243, 126, 243, 184, color=ORANGE, marker="ah"))
    b.append(label(250, 160, "yeni dünya", 10, INK2))
    b.append(arrow(575, 184, 575, 128))
    b.append(label(583, 160, "görev JSON", 10, INK2))
    b.append(arrow(907, 184, 907, 128, both=True))
    b.append(label(915, 160, "TCP :4242", 10, INK2))
    b.append(arrow(741, 292, 741, 354, both=True))
    b.append(label(749, 328, "stdin/stdout", 10, INK2))
    b.append(arrow(262, 512, 262, 292, color=AQUA, marker="ah"))
    b.append(label(270, 470, "GLB", 10, INK2))
    b.append(label(270, 484, "varlıklar", 10, INK2))
    b.append(arrow(890, 512, 890, 450, color=INK2))
    b.append(label(898, 486, "model dosyaları", 10, INK2))
    return svg(W, H, "\n".join(b))


# ------------------------------------------------------- 2) Uçuş profili
def flight_profile():
    W, H = 1000, 360
    b = [f'<rect width="{W}" height="{H}" rx="14" fill="#f7f9f5"/>']
    X0, X1, YG = 90, 970, 300

    def ya(alt):  # kırık eksen: 0–2 m geniş, 2–25 m sıkışık
        return YG - alt * 50 if alt <= 2 else YG - 100 - (alt - 2) * (130 / 23)

    for alt, txt in [(0, "0 m"), (0.72, "0,72 m"), (1.12, "1,12 m"), (1.6, "1,6 m"), (25, "25 m")]:
        y = ya(alt)
        b.append(f'<line x1="{X0}" y1="{y:.1f}" x2="{X1}" y2="{y:.1f}" stroke="#e1e7df" stroke-width="1"/>')
        b.append(label(X0 - 10, y + 4, txt, 10.5, INK2, "end"))
    b.append(f'<path d="M{X0 - 6},{ya(2) + 4} l12,-4 M{X0 - 6},{ya(2) + 10} l12,-4" stroke="{INK2}" stroke-width="1.2"/>')
    b.append(f'<rect x="{X0}" y="{YG}" width="{X1 - X0}" height="14" fill="#c9b48b" opacity="0.55"/>')
    # profil
    pts = [(100, 0), (130, 25), (230, 25), (262, 1.12)]
    x = 262
    for k in range(6):  # şerit taraması, inceleme ve engel
        x += 40
        pts.append((x, 1.12))
        if k == 1:
            pts += [(x + 10, 0.72), (x + 40, 0.72), (x + 50, 1.12)]; x += 50
        if k == 3:
            pts += [(x + 10, 1.6), (x + 40, 1.6), (x + 50, 1.12)]; x += 50
    pts += [(x + 30, 25), (x + 90, 25), (x + 120, 1.12), (x + 210, 1.12), (x + 240, 25), (x + 300, 25), (x + 330, 0)]
    d = "M " + " L ".join(f"{px},{ya(a):.1f}" for px, a in pts)
    b.append(f'<path d="{d}" fill="none" stroke="{BRAND}" stroke-width="3" stroke-linejoin="round"/>')
    # aşama etiketleri
    def tag(x, y, n, t1, t2, col=BRAND):
        return (f'<circle cx="{x}" cy="{y}" r="11" fill="{col}"/>'
                f'<text x="{x}" y="{y + 4}" font-size="11" font-weight="700" fill="#fff" text-anchor="middle">{n}</text>'
                + label(x + 17, y - 1, t1, 12, INK, weight="700") + label(x + 17, y + 13, t2, 10, INK2))
    b.append(tag(140, ya(25) - 30, "1", "Üstten keşif", "25 m · 1024 px kare"))
    b.append(tag(292, ya(25) + 28, "2", "Çaşır maskesi", "MLX segmentasyon → hedef"))
    b.append(tag(300, ya(1.12) - 70, "3", "Şerit tarama", "1,12 m · 0,9 m aralık · YOLO"))
    b.append(tag(345, ya(0.72) + 44, "4", "Yakın inceleme", "0,72 m · 1,3 s · tür oyu", ORANGE))
    b.append(tag(470, ya(1.6) - 62, "5", "Engel aşma", "kayaya takılırsa +1,6 m", INK2))
    b.append(tag(640, ya(25) - 30, "6", "Sonraki bölge", "kuzeyden güneye sıra"))
    b.append(tag(845, ya(25) - 30, "7", "Dönüş ve iniş", "kalkış noktasına"))
    for (px, a) in [(100, 0), (pts[-1][0], 0)]:
        b.append(f'<circle cx="{px}" cy="{ya(a):.1f}" r="5" fill="{DARK}"/>')
    b.append(label(X1, H - 14, "zaman →  (ölçeksiz şema; irtifa ekseni 2 m üstünde sıkıştırılmıştır)", 10, INK2, "end"))
    return svg(W, H, "\n".join(b))


# ------------------------------------------------------- 3) Karar akışı
def decision():
    W, H = 1000, 330
    b = [f'<rect width="{W}" height="{H}" rx="14" fill="#f7f9f5"/>']
    steps = [("Kamera karesi", ["640×640 · ~25 ms", "YOLO26n (MLX)"], "godot"),
             ("Aday", ["skor ≥ 0,35", "araziye izdüşüm"], "ai"),
             ("Yakın bakış", ["0,72 m'ye iner", "≤ 14 inceleme/bölge"], "godot"),
             ("Tür oyu", ["7 sınıf · 64 px", "kutu ≥ 22 px ise"], "ai")]
    x = 24
    for i, (t, l, s) in enumerate(steps):
        b.append(box(x, 40, 168, 88, t, l, s))
        if i < len(steps) - 1:
            b.append(arrow(x + 170, 84, x + 194, 84))
        x += 196
    # karar elmas
    cx, cy = 880, 84
    b.append(arrow(x - 26, 84, cx - 78, 84))
    b.append(f'<polygon points="{cx},{cy - 58} {cx + 82},{cy} {cx},{cy + 58} {cx - 82},{cy}" fill="#fff" stroke="{BRAND}" stroke-width="1.6"/>')
    b.append(label(cx, cy - 6, "Sınıf?", 13, INK, "middle", "700"))
    b.append(label(cx, cy + 10, "+ gözlem sayısı", 10, INK2, "middle"))
    # sonuçlar
    outs = [(130, "Onaylı çaşır mantarı", "2 gözlem + skor ≥ 0,87 → harita pini, bip", BRAND),
            (480, "Diğer: <tür>", "turuncu etiket · haritada turuncu nokta", ORANGE),
            (800, "Arka plan → düşür", "çiçek, taş, tezek, yaprak", INK2)]
    for ox, t, s, c in outs:
        b.append(f'<rect x="{ox - 120}" y="224" width="300" height="66" rx="10" fill="#fff" stroke="{c}" stroke-width="1.8"/>')
        b.append(label(ox + 30, 252, t, 13.5, c if c != INK2 else INK, "middle", "700"))
        b.append(label(ox + 30, 272, s, 10.5, INK2, "middle"))
    b.append(f'<path d="M {cx} {cy + 58} L {cx} 180 L 160 180" fill="none" stroke="{INK2}" stroke-width="1.6"/>')
    b.append(f'<path d="M 160 180 L 160 220" fill="none" stroke="{BRAND}" stroke-width="1.8" marker-end="url(#ahg)"/>')
    b.append(f'<path d="M 510 180 L 510 220" fill="none" stroke="{ORANGE}" stroke-width="1.6" marker-end="url(#ah)"/>')
    b.append(f'<path d="M {cx - 50} 180 L {cx - 50} 220" fill="none" stroke="{INK2}" stroke-width="1.6" marker-end="url(#ah)"/>')
    b.append(label(168, 205, "çaşır", 10, BRAND, weight="700"))
    b.append(label(518, 205, "diğer tür", 10, ORANGE, weight="700"))
    b.append(label(cx - 42, 205, "arka plan", 10, INK2, weight="700"))
    b.append(label(24, 24, "Uzaktan çaşır sanılıp yakında başka tür çıkan bulgunun onayı geri alınır. Tür oyu yoksa YOLO sınıf oylarına dönülür.", 10.5, INK2))
    return svg(W, H, "\n".join(b))


# ------------------------------------------------- 4) Hedefli tarama (üstten)
def targeted_scan():
    W, H = 1000, 420
    rnd = random.Random(7)
    b = [f'<rect width="{W}" height="{H}" rx="14" fill="#f7f9f5"/>']

    def panel(ox, title, targeted):
        cx, cy, rx, ry = ox + 230, 210, 205, 140
        out = [label(ox + 30, 40, title, 14, INK, weight="700")]
        out.append(f'<ellipse cx="{cx}" cy="{cy}" rx="{rx}" ry="{ry}" fill="#e9e2cf" stroke="#bfae84" stroke-width="1.5" stroke-dasharray="6 4"/>')
        stands = [(cx - 110, cy - 50), (cx - 40, cy + 40), (cx + 70, cy - 30), (cx + 120, cy + 60), (cx - 130, cy + 70), (cx + 20, cy - 85)]
        R = 34
        for sx, sy in stands:
            out.append(f'<circle cx="{sx}" cy="{sy}" r="{R}" fill="{LIME}" opacity="0.28"/>')
        inside_buf = lambda x, y: any((x - sx) ** 2 + (y - sy) ** 2 <= R * R for sx, sy in stands)
        inside_el = lambda x, y: ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1
        for ly in range(cy - ry + 12, cy + ry, 14):
            segs, cur = [], None
            for xx in range(cx - rx, cx + rx + 1, 2):
                ok = inside_el(xx, ly) and (inside_buf(xx, ly) if targeted else True)
                if ok and cur is None:
                    cur = xx
                if not ok and cur is not None:
                    segs.append((cur, xx)); cur = None
            if cur is not None:
                segs.append((cur, cx + rx))
            for a, c in segs:
                out.append(f'<line x1="{a}" y1="{ly}" x2="{c}" y2="{ly}" stroke="{BLUE}" stroke-width="2" stroke-linecap="round" opacity="0.85"/>')
        for sx, sy in stands:
            for _ in range(6):
                px, py = sx + rnd.uniform(-14, 14), sy + rnd.uniform(-14, 14)
                out.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="3.2" fill="{BRAND}"/>')
            for _ in range(2):
                ang, dist = rnd.uniform(0, 6.28), rnd.uniform(12, 26)
                mx, my = sx + dist * math.cos(ang), sy + dist * math.sin(ang)
                out.append(f'<circle cx="{mx:.1f}" cy="{my:.1f}" r="4.5" fill="#fff" stroke="{ORANGE}" stroke-width="2"/>')
        return "\n".join(out)

    b.append(panel(20, "Tam bölge taraması", False))
    b.append(panel(500, "Hedefli tarama (çaşır + 2 m tampon)", True))
    # lejant
    ly = 395
    items = [(BLUE, "line", "tarama şeridi (0,9 m)"), (BRAND, "dot", "çaşır öbeği"), (LIME, "buf", "2 m tampon"), (ORANGE, "ring", "mantar")]
    x = 40
    for c, kind, t in items:
        if kind == "line":
            b.append(f'<line x1="{x}" y1="{ly - 4}" x2="{x + 22}" y2="{ly - 4}" stroke="{c}" stroke-width="2.5"/>')
        elif kind == "dot":
            b.append(f'<circle cx="{x + 10}" cy="{ly - 4}" r="4" fill="{c}"/>')
        elif kind == "buf":
            b.append(f'<circle cx="{x + 10}" cy="{ly - 4}" r="8" fill="{c}" opacity="0.45"/>')
        else:
            b.append(f'<circle cx="{x + 10}" cy="{ly - 4}" r="5" fill="#fff" stroke="{c}" stroke-width="2"/>')
        b.append(label(x + 30, ly, t, 11, INK2))
        x += 150
    # sonuç rozetleri
    for i, (v, t) in enumerate([("%53", "taranan alan"), ("%60", "tarama hattı"), ("97/97", "mantar kapsandı")]):
        bx, by = 640 + i * 116, 366
        b.append(f'<rect x="{bx}" y="{by}" width="108" height="44" rx="8" fill="{DARK}"/>')
        b.append(label(bx + 54, by + 21, v, 16, LIME, "middle", "700"))
        b.append(label(bx + 54, by + 36, t, 9.5, "#cfe8c4", "middle"))
    return svg(W, H, "\n".join(b))


# ------------------------------------------------------ 5) Veri üretim hattı
def data_pipeline():
    W, H = 1000, 210
    b = [f'<rect width="{W}" height="{H}" rx="14" fill="#f7f9f5"/>']
    steps = [("Sahne seed", ["veri seti seed + sıra", "kamera, ışık, yoğunluk"], "off"),
             ("RGB SubViewport", ["640×640 JPEG", "rüzgâr/su zamanı sabit"], "godot"),
             ("Maske SubViewport", ["kayıpsız instance PNG", "mantar başına tek renk"], "godot"),
             ("Kutu hesabı", ["görünür piksellerden", "örtülen → etiket yok"], "ai"),
             ("QA denetimi", ["verify_dataset.py", "kutu ↔ maske eşleşmesi"], "client")]
    x = 22
    for i, (t, l, s) in enumerate(steps):
        b.append(box(x, 34, 170, 92, t, l, s, 13, 10))
        if i < len(steps) - 1:
            b.append(arrow(x + 172, 80, x + 194, 80))
        x += 196
    outs = ["images/*.jpg", "masks/*.png", "labels/*.txt (YOLO)", "samples/*.json (meta)", "dataset.yaml"]
    x = 22
    for o in outs:
        b.append(f'<rect x="{x}" y="150" width="170" height="30" rx="6" fill="#fff" stroke="{LINE}"/>')
        b.append(label(x + 85, 170, o, 10.5, INK, "middle"))
        x += 196
    b.append(label(22, 200, "Çıktı dosyaları · 1.000 kare M3'te 66,5 sn · %25 negatif kare · tekrarlanabilir (aynı seed → aynı kare)", 10, INK2))
    return svg(W, H, "\n".join(b))


for name, fn in [("architecture", architecture), ("flight_profile", flight_profile), ("decision", decision),
                 ("targeted_scan", targeted_scan), ("data_pipeline", data_pipeline)]:
    open(os.path.join(OUT, name + ".svg"), "w").write(fn())
print("ok")
