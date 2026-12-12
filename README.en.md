<div align="center">

<img src="docs/logo.svg" width="170" alt="ÇAŞIR-AI logo"/>

# ÇAŞIR-AI

**Autonomous çaşır mushroom search in high pastures with drones and AI**
*Digital twin · Synthetic data · Three models · Mobile app*

![Godot](https://img.shields.io/badge/Godot-4.7-478CBF?logo=godotengine&logoColor=white)
![Blender](https://img.shields.io/badge/Blender-5.3-E87D0D?logo=blender&logoColor=white)
![YOLO](https://img.shields.io/badge/YOLO26n-MLX-111F68)
![Android](https://img.shields.io/badge/Android-Kotlin%20%7C%20Compose-3DDC84?logo=android&logoColor=white)
![Platform](https://img.shields.io/badge/Apple%20Silicon-MLX%20%2F%20Metal-000000?logo=apple&logoColor=white)

[🇹🇷 Türkçe](README.md) · 🇬🇧 **English**

<img src="docs/rapor/img/previews_erzurum_godot_panorama.jpg" width="100%" alt="Erzurum pasture panorama — Godot digital twin"/>

</div>

| | |
|---|---|
| **0.86 mAP50** — YOLO26n, 2-class mushroom detector | **97.7%** — çaşır / other species separation (test) |
| **97/97** — mushrooms kept inside the targeted scan | **~25 ms** — MLX inference time during flight |

---

## Project summary

ÇAŞIR-AI is an end-to-end system that enables a drone to autonomously find the çaşır mushroom (*Prangos / Ferula* roots) in the high pastures of Eastern Anatolia. Since real field data is scarce and expensive, the project first builds a photorealistic **digital twin**, generates labeled training data inside it, trains the models, and tests the full search mission in simulation.

| | |
|---|---|
| **500 × 500 m** procedural Erzurum pasture | **3 models:** çaşır segmentation · mushroom detector · species classifier |
| **3,300+** pixel-accurate labeled frames | **6 species:** çaşır mushroom + 5 look-alike (non-target) species |

**Problem:** The çaşır mushroom is a valuable seasonal product. It is small (3–20 cm), partially hidden in grass, and grows alongside look-alike species — searching is slow, tiring and luck-dependent.

**Approach — ecological cue:** The mushroom fruits around the drying stems and root remnants of the çaşır plant. The drone first spots çaşır stands from above, then scans **only those areas** at low altitude. The scanned area halves and no mushroom is missed. Pattern: *"narrow down with a cheap cue, verify with an expensive model."*

## System architecture

The system has four layers: clients, the Godot runtime, local AI services, and the offline content/training pipeline. Godot spawns the Python inference processes itself and talks over stdin/stdout. The Android app connects to the mobile bridge over TCP.

<div align="center">
<img src="docs/rapor/diagrams/architecture.svg" width="92%" alt="Layered system architecture diagram"/>
</div>

| Component | Technology | Role |
|---|---|---|
| 3D content | Blender 5.3, Geometry Nodes | Terrain, plant and mushroom models, PBR textures, GLB export |
| Simulation | Godot 4.7 (Forward+, Metal), GDScript, custom shaders | Digital twin, drone physics, mission logic, data generation |
| Detection | Ultralytics YOLO26n → MLX | Mushroom boxes at low altitude (2 classes) |
| Segmentation / classifier | Apple MLX (custom networks) | Overhead çaşır mask; close-range species recognition |
| Mobile | Kotlin, Jetpack Compose, TCP socket | Live camera, map pins, find list |
| Test / QA | Headless Godot tests, NumPy/Pillow checks | Acceptance tests, dataset & model consistency |

## Autonomous search mission

The mission visits the çaşır zones produced by the map generator in order. In each zone a cheap, wide-view model narrows the area; expensive, precise models run only on candidate spots.

<div align="center">
<img src="docs/rapor/diagrams/flight_profile.svg" width="92%" alt="Flight profile in a zone: overhead reconnaissance, targeted low scan, close inspection"/>
</div>

1. **Overhead frame** — 25 m, 70° FOV, north up
2. **Çaşır mask** — MLX segmentation, projected onto terrain
3. **Strip scan** — 1.12 m altitude, 0.9 m spacing
4. **YOLO boxes** — ~25 ms per frame (MLX)
5. **Inspection** — user verifies detections up close
6. **Final report** — map, list, zone table

**Gain of targeted scanning** (`verify_casir_spotting`, 3 seeds / 12 zones): the scan focuses on a 2 m buffer around çaşır stands. **97/97** mushrooms stayed inside the scan; the scanned area dropped to **53%** of the zone and the scan-line length to **60%**. Çaşır spotting took 26–46 ms per zone.

<div align="center">
<img src="docs/rapor/diagrams/targeted_scan.svg" width="92%" alt="Full-zone scan vs. targeted scan comparison"/>
</div>

<div align="center">
<img src="docs/rapor/diagrams/decision.svg" width="78%" alt="Candidate classified as confirmed çaşır, other species, or background"/>
</div>

## Simulation environment

The setting is inspired by the late-May / early-June look of the Erzurum Palandöken pastures; it is not a copy of a real location. Terrain is procedural, vegetation is modeled after local flora taxa, and distributions are seed-deterministic.

| Element | Detail |
|---|---|
| Terrain | 500 × 500 m, 1 m grid. Multi-scale domain-warped noise, 4×4 chunks, 8×8 km distant mountains. Max raycast error 1.5 cm |
| Ecosystem | 13 plant taxa, 77 assets, 231 LOD meshes (*Festuca, Thymus, Astragalus, Rheum ribes*…). 24 m MultiMesh cells |
| Çaşır plant | 5 variants: young rosette, flowering, fruiting, dry stalk, dry root remnant. Elliptical stands |
| Çaşır mushroom | Young, adult, old, irregular, cluster. Cap 3.5–18.7 cm; 0.15–1.1 m around dry stalk/root; ~40% partially grass-covered |
| Non-target species | *Melanoleuca cognata, Lycoperdon pratense, Entoloma sericeum, Hygrocybe conica, Clitocybe rivulosa* — each with its own habitat, 19 model variants |
| Other | 317 m stream, rock outcrops, animal trails, dung; pine, juniper, poplar, willow |

<div align="center">
<img src="docs/rapor/img/previews_erzurum_godot_close_casir.jpg" width="49%" alt="Çaşır mushroom close-up"/>
<img src="docs/rapor/img/previews_godot_drone_chase.jpg" width="49%" alt="Survey drone, chase camera"/>
<br/>
<img src="docs/rapor/img/previews_godot_closeup.jpg" width="49%" alt="Flowering çaşır plant"/>
<img src="docs/rapor/img/previews_other_mushrooms_godot_lineup.jpg" width="49%" alt="5 non-target mushroom species"/>
</div>

## Synthetic data: Dataset Studio

Dataset Studio uses two SubViewports with identical camera settings inside the simulation: one renders the RGB image, the other a lossless instance mask. YOLO boxes are computed from visible mask pixels — a mushroom partly behind grass gets a correct box, a fully occluded one gets no label.

<div align="center">
<img src="docs/rapor/diagrams/data_pipeline.svg" width="92%" alt="Data generation pipeline diagram"/>
<br/>
<img src="docs/rapor/img/datasets_pilot-100_qa_examples.jpg" width="70%" alt="RGB frames with YOLO boxes computed from instance masks"/>
</div>

- Seed-based: the same seed produces the same scene; generation can pause and resume.
- 25% of frames are mushroom-free negatives. Camera height, pitch and plant density are adjustable.
- **1,000 frames in 66.5 s** on an M3 (~15 fps). QA: 1,100 distinct scene seeds, all boxes matched the mask. Occlusion test: 670 visible in the open, 412 behind alpha-cutout occluders, 0 under terrain.

**Datasets**

| Dataset | Purpose | Frames | Classes |
|---|---|---|---|
| pilot-100 | Pipeline verification | 100 | mushroom |
| dataset-1000 | Single-class detector | 1,000 | mushroom (3,981 boxes) |
| dataset-2cls-1000 | Two-class detector | 1,000 | mushroom, other mushroom |
| dataset-2cls-close | Close-range altitude (0.45–1.4 m) | 700 | mushroom, other mushroom |
| dataset-2cls-species | 1–6 non-target species per frame | 400 | mushroom, other mushroom |
| casir-aerial | Overhead çaşır segmentation (12 seeds) | 192 | çaşır mask |

## Model performance

### Detector: YOLO11n → YOLO26n → YOLO26n (2 classes)

<div align="center">
<img src="docs/rapor/charts/yolo_compare.png" width="72%" alt="YOLO model comparison on the test set"/>
</div>

| Model | Precision | Recall | mAP50 | mAP50-95 |
|---|---|---|---|---|
| YOLO11n (single class) | 0.914 | 0.684 | 0.750 | 0.452 |
| YOLO26n (single class) | 0.833 | 0.701 | 0.747 | 0.525 |
| **YOLO26n (2 classes) · çaşır** | **0.917** | **0.824** | **0.865** | **0.733** |
| YOLO26n (2 classes) · other | 0.831 | 0.799 | 0.857 | 0.671 |

<div align="center">
<img src="docs/rapor/charts/train_curves.png" width="72%" alt="Validation mAP50-95 over 16 epochs"/>
</div>

Adding non-target species as a separate class and adding close-range frames lifted çaşır recall from 0.70 → 0.82 and mAP50-95 from 0.53 → 0.73. Converting the PyTorch weights to MLX matched all 103 detections on 24 test frames (score diff ~0, mean center shift 0.12 px).

**Confirmation threshold:** at 0.65, every false positive sat on a çaşır leaf or dry stalk (confidence ≤ 0.86); every true detection was ≥ 0.87. Raising the threshold to 0.87 lifted precision from 29% → 91% with no change in finds.

<div align="center">
<img src="docs/rapor/charts/threshold.png" width="64%" alt="Effect of the confirmation threshold on precision"/>
</div>

### Species classifier (MLX, 64 px crops, 7 classes)

<div align="center">
<img src="docs/rapor/charts/species_recall.png" width="72%" alt="Per-species recall on the test set (936 crops)"/>
</div>

| Metric (test) | Value | | Metric (test) | Value |
|---|---|---|---|---|
| Accuracy | 96.1% | | Çaşır / other separation | 97.7% |
| Balanced accuracy | 97.5% | | Mushroom kept | 99.8% |
| Background rejected | 99.0% | | | |

The classifier runs on close crops of YOLO candidates. The "background" class filters false boxes such as flowers, stones, dung and leaves.

### Çaşır segmentation (MLX, 256 × 256 overhead frames)

| Split | Precision | Recall | F2 | IoU |
|---|---|---|---|---|
| Validation (32 frames) | 0.577 | 0.902 | 0.811 | 0.543 |
| Test (32 frames, new seeds) | 0.525 | 0.915 | 0.797 | 0.500 |

The model is deliberately recall-first (F2): missing a çaşır stand means missing its mushrooms, while an over-marked area only means a slightly longer scan.

### Runtime performance (Apple M3)

<div align="center">
<img src="docs/rapor/charts/latency.png" width="49%" alt="YOLO inference time per frame"/>
<img src="docs/rapor/charts/fps.png" width="49%" alt="Simulation FPS at 1600×900"/>
</div>

The MLX port sped up in-flight inference ~1.9× over the PyTorch CPU path (48.0 → 25.3 ms). In the same integration test, YOLO26n + MLX produced 2 confirmed detections in 128 frames (errors 0.4 cm and 11.6 cm); the old YOLO11n + CPU produced 0. Simulation FPS by preset: ground 51.5 · oblique 54.4 · vista 71.1 · topdown 91.1.

<div align="center">
<img src="docs/rapor/img/yolo_frame.jpg" width="70%" alt="YOLO boxes and species label during flight"/>
</div>

## Mobile app: ÇAŞIR-AI Companion

The Android app (Kotlin + Jetpack Compose) connects to the PC simulation's mobile bridge over TCP, via LAN or USB. Screenshots were taken in the Android emulator during a live autonomous search.

<table>
<tr>
<td align="center"><img src="docs/rapor/img/mobile/kamera_dron.jpg" width="230" alt="Drone camera with YOLO boxes and mission status"/><br/><b>Camera · Drone (AI)</b><br/>Drone camera, YOLO boxes and mission status</td>
<td align="center"><img src="docs/rapor/img/mobile/kamera_godot.jpg" width="230" alt="Godot chase camera and mini-map"/><br/><b>Camera · Godot screen</b><br/>Simulation chase camera and mini-map</td>
</tr>
<tr>
<td align="center"><img src="docs/rapor/img/mobile/harita.jpg" width="230" alt="Terrain map with drone and confirmed mushroom pins"/><br/><b>Map</b><br/>Terrain map, drone and confirmed mushroom pins</td>
<td align="center"><img src="docs/rapor/img/mobile/liste.jpg" width="230" alt="Find list: coordinates, zone, confidence"/><br/><b>List</b><br/>Coordinates, zone, observation count and confidence</td>
</tr>
</table>

Before a mission, the map generator lets you pick the seed, çaşır zone count, zone size and mushroom density.

<div align="center">
<img src="docs/rapor/img/previews_zones_1_setup.jpg" width="49%" alt="Map generator: seed and zone settings"/>
<img src="docs/rapor/img/previews_report_4_report_reviewed.jpg" width="49%" alt="Final mission report after user review"/>
</div>

When the mission ends, the report screen shows confirmed detections, the zone table and flight statistics. The user approaches each detection with the camera and decides *"mushroom / not a mushroom"*; decisions are written to the mission JSON so false positives become hard-negative training data.

## Limitations and roadmap

**Current limitations**
- All models were trained on synthetic data; reported metrics belong to simulation test sets. Performance on real drone imagery is not measured yet — the **sim-to-real gap** is the biggest risk.
- Çaşır and mushroom models are representations; species were not validated against field photos. In-scene cap sizes are not real species sizes, and the ecological distribution is not a scientific estimate.
- Çaşır segmentation precision is moderate (~0.52); recall-first tuning keeps it safe, but the scanned area could be narrowed further.

> ⚠️ **Safety:** The system only predicts species from imagery. It must not be used to decide edibility. Always show collected mushrooms to an expert.

**Next steps**

| # | Step | Expected output |
|---|---|---|
| 1 | Real field flights (3–10 m) | 500–1,000 real frames; synthetic + real mixed training, sim-to-real measurement |
| 2 | Domain randomization & image degradation | More robust models via light, blur and sensor-noise variety |
| 3 | Retraining with human feedback | Hard-negative dataset from "not a mushroom" decisions |
| 4 | Onboard deployment | Models moved to a drone computer (Jetson / mobile NPU) |
| 5 | Real drone integration | Mission planner connected to a MAVLink / PX4 flight controller |
| 6 | 370-species general model | ConvNeXt-Tiny species model as pipeline stage 3 |

## Getting started

**Requirements:** Godot 4.7 · Git LFS (`.blend` files and model weights) · Apple Silicon + Python 3.12/3.13 (for MLX inference) · Blender 5.3 (content generation, optional) · Android Studio (mobile app, optional)

```bash
git clone https://github.com/0xberkay/casir-ai.git
cd casir-ai
git lfs pull
```

**Running the simulation:** Open the project with Godot 4.7 (`project.godot`); main scene is `scenes/Main.tscn`. Command-line arguments:

```bash
godot --path .                       # interactive
godot --path . -- --auto-survey      # start the YOLO drone survey
godot --path . -- --aerial-survey    # start overhead at 25 m, derive the route
godot --path . -- --seed=1907 --zones=5 --rarity=Orta
godot --path . -- --benchmark        # FPS measurement -> docs/perf_results.json
godot --path . -- --capture          # preset screenshots -> previews/
```

**Tests (headless):**

```bash
godot --headless --path . -s tests/verify_phase1.gd
godot --headless --path . -s tests/verify_erzurum.gd
godot --headless --path . -s tests/verify_casir_spotting.gd
godot --headless --path . -s tests/verify_yolo_survey.gd
godot --headless --path . -s tests/verify_zones.gd
godot --headless --path . -s tests/verify_dataset_occlusion.gd
godot --headless --path . -s tests/verify_inspection_flight.gd
godot --headless --path . -s tests/verify_close_classification.gd
godot --headless --path . -s tests/verify_minimap_teleport.gd
```

**Python tools** (`tools/`): YOLO training (`train_mushroom_yolo.py`), MLX conversion (`convert_yolo26_mlx.py`), MLX inference (`serve_mushroom_mlx.py`, auto-started by Godot), species classifier (`train_species_mlx.py`, `species_mlx.py`), çaşır segmentation (`train_casir_mlx.py`, `serve_casir_mlx.py`), dataset verification (`verify_dataset.py`). Inference services are started and stopped by the Godot survey — no manual launching needed.

**Mobile app:**

```bash
cd android-app
./gradlew assembleDebug
./mobile_forward.sh   # USB: exposes the bridge port on the phone via adb reverse
```

## Project structure

```
scenes/      Main scene and sub-scenes (Main, Drone, Environment, DatasetStudio)
scripts/     Mission logic: autonomy/ (survey, detection), drone/, ml/, mobile/, ui/, dataset/
shaders/     Terrain, plant, water and rotor shaders
assets/      GLB models, PBR textures, terrain data, audio (incl. .import files)
blender/     Blender scenes and procedural generation scripts (scripts/)
sources/     Raw PolyHaven sources (CC0)
tools/       Python training/inference tools, texture generation
models/      Trained YOLO and MLX models + metrics (Git LFS)
tests/       Headless acceptance tests and preview scenes
android-app/ Kotlin / Jetpack Compose companion app
docs/        Licences, performance JSONs, project report (rapor/, PDF)
datasets/    Synthetic dataset outputs (not in repo, gitignored)
previews/    Generated screenshots (not in repo, gitignored)
```

## Plant and species gallery

Çaşır plant and pasture flora close-ups; field views of the non-target mushroom species. All images are from the Godot digital twin.

### Çaşır and pasture plants

<table>
<tr>
<td align="center"><img src="docs/rapor/img/previews_erzurum_godot_close_casir.jpg" width="430" alt="Çaşır plant"/><br/><b>Çaşır</b> (<i>Prangos / Ferula</i>) — flowering stand, close-up</td>
<td align="center"><img src="docs/img/achillea.jpg" width="430" alt="Achillea plant"/><br/><b>Achillea</b> (yarrow)</td>
</tr>
<tr>
<td align="center"><img src="docs/img/astragalus.jpg" width="430" alt="Astragalus plant"/><br/><b>Astragalus</b> (milkvetch)</td>
<td align="center"><img src="docs/img/centaurea.jpg" width="430" alt="Centaurea plant"/><br/><b>Centaurea</b> (knapweed)</td>
</tr>
<tr>
<td align="center"><img src="docs/img/rheum.jpg" width="430" alt="Rheum ribes plant"/><br/><b>Rheum ribes</b> (wild rhubarb)</td>
<td align="center"><img src="docs/img/thymus.jpg" width="430" alt="Thymus plant"/><br/><b>Thymus</b> (thyme)</td>
</tr>
<tr>
<td align="center" colspan="2"><img src="docs/img/plant.jpg" width="430" alt="Plant close-up"/><br/><b>Plant close-up</b> — Phase 1 scene</td>
</tr>
</table>

### Non-target mushroom species

<table>
<tr>
<td align="center"><img src="docs/img/melanoleuca_cognata.jpg" width="430" alt="Melanoleuca cognata"/><br/><b><i>Melanoleuca cognata</i></b> — in the field</td>
<td align="center"><img src="docs/img/lycoperdon_pratense.jpg" width="430" alt="Lycoperdon pratense"/><br/><b><i>Lycoperdon pratense</i></b> — in the field</td>
</tr>
<tr>
<td align="center"><img src="docs/img/entoloma_sericeum.jpg" width="430" alt="Entoloma sericeum"/><br/><b><i>Entoloma sericeum</i></b> — in the field</td>
<td align="center"><img src="docs/img/hygrocybe_conica.jpg" width="430" alt="Hygrocybe conica"/><br/><b><i>Hygrocybe conica</i></b> — in the field</td>
</tr>
<tr>
<td align="center" colspan="2"><img src="docs/img/clitocybe_rivulosa.jpg" width="430" alt="Clitocybe rivulosa"/><br/><b><i>Clitocybe rivulosa</i></b> — in the field</td>
</tr>
</table>

## Verification and licences

Headless Godot tests cover every stage: terrain and collision acceptance, zone/scan planning, çaşır spotting coverage, the YOLO flight test, close classification and dataset occlusion. Raw measurements live in `docs/*.json` and `models/*/metrics.json`. Charts are produced by `docs/rapor/make_charts.py`, diagrams by `make_diagrams.py`. All metrics were measured on an Apple M3 (16 GB) on synthetic test sets.

Code licence: **[LICENSE](LICENSE)** (Apache-2.0) and **[NOTICE](NOTICE)**. For asset licences (PolyHaven CC0 and other attributions) see **[docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md)**. Full project report: **[docs/rapor/rapor.html](docs/rapor/rapor.html)** and **[docs/CASIR_AI_Proje_Raporu.pdf](docs/CASIR_AI_Proje_Raporu.pdf)**.
