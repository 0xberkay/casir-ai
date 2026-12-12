"""Download CC0 assets from Poly Haven (https://polyhaven.com, license CC0 1.0).
Textures -> assets/materials/textures/<id>/ ; models/hdri -> sources/polyhaven/<id>/ (.gdignore'd)."""
import json, os, sys, urllib.request
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEX = ["sparse_grass", "grass_ground", "brown_mud_dry", "rocky_trail_02", "rock_boulder_dry", "withered_grass"]
MODELS = ["grass_medium_01", "grass_medium_02", "dry_branches_medium_01"]
HDRI = ["kloofendal_48d_partly_cloudy_puresky"]
MAPS = {"Diffuse": "diff", "nor_gl": "nor_gl", "Rough": "rough", "AO": "ao", "Displacement": "disp"}
UA = {"User-Agent": "casir-ai-asset-fetch/1.0"}

def get(url, dst):
    if os.path.exists(dst):
        return
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA)) as r, open(dst, "wb") as f:
        f.write(r.read())
    print("ok", os.path.relpath(dst, ROOT))

def files(aid):
    with urllib.request.urlopen(urllib.request.Request("https://api.polyhaven.com/files/" + aid, headers=UA)) as r:
        return json.load(r)

for a in TEX:
    f = files(a)
    for k, short in MAPS.items():
        if k in f:
            get(f[k]["2k"]["jpg"]["url"], f"{ROOT}/assets/materials/textures/{a}/{a}_{short}_2k.jpg")
for a in MODELS:
    g = files(a)["gltf"]["1k"]["gltf"]
    d = f"{ROOT}/sources/polyhaven/{a}"
    get(g["url"], f"{d}/{a}_1k.gltf")
    for rel, inc in g["include"].items():
        get(inc["url"], f"{d}/{rel}")
for a in HDRI:
    get(files(a)["hdri"]["2k"]["hdr"]["url"], f"{ROOT}/assets/materials/sky/{a}_2k.hdr")
for a in ["grass_medium_01", "grass_medium_02"]:  # dry-grass variant albedo used by Godot scatter
    get(files(a)["dry_diff"]["1k"]["jpg"]["url"], f"{ROOT}/assets/plants/textures/{a}_dry_diff_1k.jpg")
    get(files(a)["Alpha"]["1k"]["jpg"]["url"], f"{ROOT}/assets/plants/textures/{a}_alpha_1k.jpg")
open(f"{ROOT}/sources/.gdignore", "w").close()
