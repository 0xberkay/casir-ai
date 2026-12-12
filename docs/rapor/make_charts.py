"""ÇAŞIR-AI proje raporu grafikleri (docs/rapor/charts/*.png)."""
import csv, json, os
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(os.path.dirname(__file__), "charts")
S1, S2, S3 = "#257de0", "#f47230", "#00b894"
TXT, TXT2, GRID = "#191919", "#666666", "#e6e6e6"
plt.rcParams.update({"font.family": "Helvetica", "font.size": 10, "axes.edgecolor": GRID,
    "axes.labelcolor": TXT2, "xtick.color": TXT2, "ytick.color": TXT2, "axes.spines.top": False,
    "axes.spines.right": False, "axes.grid": True, "grid.color": GRID, "grid.linewidth": 0.8,
    "axes.axisbelow": True, "legend.frameon": False, "figure.dpi": 200})

def save(fig, name):
    fig.tight_layout(); fig.savefig(os.path.join(OUT, name), bbox_inches="tight"); plt.close(fig)

def jl(p): return json.load(open(os.path.join(ROOT, p)))

# 1) YOLO karşılaştırma (test seti)
y26 = jl("models/mushroom-yolo26/test_metrics.json"); y2c = jl("models/mushroom-yolo26-2cls/test_metrics.json")
models = [("YOLO11n (tek sınıf)", [0.914, 0.684, 0.750, 0.452], S1),
          ("YOLO26n (tek sınıf)", [y26["precision"], y26["recall"], y26["map50"], y26["map50_95"]], S2),
          ("YOLO26n (2 sınıf)", [y2c["precision"], y2c["recall"], y2c["map50"], y2c["map50_95"]], S3)]
labels = ["Precision", "Recall", "mAP50", "mAP50-95"]
x = np.arange(4); w = 0.26
fig, ax = plt.subplots(figsize=(7.2, 3.3))
for i, (n, v, c) in enumerate(models):
    b = ax.bar(x + (i - 1) * w, v, w - 0.03, label=n, color=c)
    for r, val in zip(b, v):
        ax.text(r.get_x() + r.get_width() / 2, val + 0.015, f"{val:.2f}", ha="center", fontsize=7.5, color=TXT)
ax.set_xticks(x, labels); ax.set_ylim(0, 1.05); ax.grid(axis="x", visible=False)
ax.legend(loc="upper center", bbox_to_anchor=(0.5, -0.1), ncol=3, fontsize=8.5)
save(fig, "yolo_compare.png")

# 2) Eğitim eğrileri: doğrulama mAP50-95
fig, ax = plt.subplots(figsize=(7.2, 3.0))
for path, n, c in [("models/mushroom-yolo/results.csv", "YOLO11n (416 px)", S1),
                   ("models/mushroom-yolo26/results.csv", "YOLO26n", S2),
                   ("models/mushroom-yolo26-2cls/results.csv", "YOLO26n 2 sınıf", S3)]:
    rows = list(csv.DictReader(open(os.path.join(ROOT, path))))
    ep = [int(r["epoch"]) for r in rows]; m = [float(r["metrics/mAP50-95(B)"]) for r in rows]
    ax.plot(ep, m, color=c, lw=2, label=n); ax.plot(ep[-1], m[-1], "o", color=c, ms=5)
    ax.annotate(f"{m[-1]:.2f}", (ep[-1], m[-1]), xytext=(6, -3), textcoords="offset points", fontsize=8, color=TXT)
ax.set_xlabel("Epoch"); ax.set_ylabel("Doğrulama mAP50-95"); ax.set_ylim(0, 0.75)
ax.legend(loc="lower right", fontsize=8.5)
save(fig, "train_curves.png")

# 3) Tür sınıflandırıcı – test recall
sp = jl("models/species-mlx/metrics.json")
names = {"casir_mantari": "Çaşır mantarı", "melanoleuca_cognata": "Melanoleuca cognata",
         "lycoperdon_pratense": "Lycoperdon pratense", "entoloma_sericeum": "Entoloma sericeum",
         "hygrocybe_conica": "Hygrocybe conica", "clitocybe_rivulosa": "Clitocybe rivulosa", "background": "Arka plan"}
rec = sp["test"]["per_class_recall"]
ks = list(rec.keys())[::-1]
fig, ax = plt.subplots(figsize=(7.2, 2.9))
b = ax.barh([names[k] for k in ks], [rec[k] for k in ks], color=S1, height=0.6)
for r, k in zip(b, ks):
    ax.text(r.get_width() - 0.01, r.get_y() + r.get_height() / 2, f"%{rec[k]*100:.1f}", va="center", ha="right", color="white", fontsize=8.5, fontweight="bold")
ax.set_xlim(0, 1.0); ax.grid(axis="y", visible=False); ax.set_xlabel("Test recall (sınıf başına)")
save(fig, "species_recall.png")

# 4) Çıkarım süresi
fig, ax = plt.subplots(figsize=(4.6, 2.5))
lab = ["MLX (GPU boşta)", "MLX (uçuş sırasında)", "PyTorch CPU (uçuş)"]; v = [15.0, 25.3, 48.0]
b = ax.barh(lab[::-1], v[::-1], color=[S2, S1, S1][::-1] if False else [S2, S1, S1], height=0.55)
for r, val in zip(b, v[::-1]):
    ax.text(val + 1, r.get_y() + r.get_height() / 2, f"{val:.1f} ms", va="center", fontsize=8.5, color=TXT)
ax.set_xlim(0, 60); ax.grid(axis="y", visible=False); ax.set_xlabel("Kare başına ortalama süre (ms)")
save(fig, "latency.png")

# 5) Simülasyon FPS
pr = jl("docs/perf_results.json")["presets"]
fig, ax = plt.subplots(figsize=(4.6, 2.5))
ks = ["ground", "oblique", "vista", "topdown"]; tr = {"ground": "Yer (0,35 m)", "oblique": "Eğik (24 m)", "vista": "Manzara (14 m)", "topdown": "Dik üst (45 m)"}
v = [pr[k]["avg_fps"] for k in ks]
b = ax.bar([tr[k] for k in ks], v, color=S3, width=0.6)
for r, val in zip(b, v):
    ax.text(r.get_x() + r.get_width() / 2, val + 1.5, f"{val:.0f}", ha="center", fontsize=8.5, color=TXT)
ax.axhline(30, color=TXT2, lw=1, ls="--"); ax.text(-0.45, 25, "30 FPS hedef", ha="left", fontsize=7.5, color=TXT2)
ax.set_ylabel("Ortalama FPS"); ax.grid(axis="x", visible=False); ax.tick_params(axis="x", labelsize=7.5)
save(fig, "fps.png")

# 6) Onay eşiği etkisi
fig, ax = plt.subplots(figsize=(4.6, 2.5))
th = ["Eşik 0,65", "Eşik 0,87"]; tp = [10, 10]; fp = [24, 1]
ax.bar(th, tp, color=S1, width=0.5, label="Doğru tespit")
ax.bar(th, fp, bottom=tp, color=S2, width=0.5, label="Yanlış pozitif", edgecolor="white", linewidth=2)
for i in range(2):
    ax.text(i, tp[i] + fp[i] + 0.8, f"kesinlik %{tp[i]/(tp[i]+fp[i])*100:.0f}", ha="center", fontsize=8.5, color=TXT)
ax.set_ylim(0, 40); ax.set_ylabel("Onaylı tespit"); ax.grid(axis="x", visible=False)
ax.legend(fontsize=8, loc="upper right")
save(fig, "threshold.png")
print("ok")
