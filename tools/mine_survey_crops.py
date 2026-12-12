#!/usr/bin/env python3
"""Turn survey-world frames (tools/capture_survey_frames.gd) into species-classifier crops.

The two-class detector runs on every frame the way the drone sees it. Each box is matched to the
registry mushrooms projected into that frame:
  * centre within ~1.8 cap radii of a mushroom -> that mushroom's label (casir_mantari / species)
  * far from every mushroom                    -> "background" (a false positive: flower, stone, ...)
  * anything in between is ambiguous and skipped.
Seed 1907 frames are training crops; other seeds are split between validation and test.

    .venv-mlx/bin/python tools/mine_survey_crops.py --frames datasets/survey-frames \\
        --output datasets/survey-crops.npz
"""
import argparse
import json
from collections import Counter
from pathlib import Path

import numpy as np
from PIL import Image

from mlx_yolo26 import MlxYolo26
from species_mlx import BACKGROUND, CLASSES, SIZE, crop

ROOT = Path(__file__).resolve().parents[1]
MARGIN = 8  # must match train_species_mlx.py


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--frames", type=Path, default=ROOT / "datasets/survey-frames")
    parser.add_argument("--weights", type=Path, default=ROOT / "models/mushroom-yolo26-2cls/weights/best.npz")
    parser.add_argument("--output", type=Path, default=ROOT / "datasets/survey-crops.npz")
    parser.add_argument("--train-seed", type=int, default=1907)
    parser.add_argument("--min-px", type=int, default=22)
    parser.add_argument("--conf", type=float, default=0.10)
    args = parser.parse_args()

    detector = MlxYolo26(args.weights)
    out = {"train": ([], []), "val": ([], []), "test": ([], [])}
    stats = Counter()
    for meta_path in sorted(args.frames.glob("*.json")):
        meta = json.loads(meta_path.read_text())
        image = Image.open(meta_path.with_suffix(".jpg")).convert("RGB")
        index = int(meta_path.stem.split("_")[-1])
        split = "train" if int(meta["seed"]) == args.train_seed else ("val" if index % 2 == 0 else "test")
        size = SIZE + MARGIN if split == "train" else SIZE
        boxes, scores, _ = detector.detect(np.asarray(image), conf=args.conf, max_det=30)
        for box in boxes.tolist():
            x0, y0, x1, y1 = box
            if min(x1 - x0, y1 - y0) < args.min_px:
                continue
            cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
            label, ambiguous = None, False
            for m in meta["mushrooms"]:
                gap = float(np.hypot(cx - m["uv"][0], cy - m["uv"][1]))
                near = max(m["radius_px"] * 1.8, 14.0)
                if gap <= near:
                    label = m["species"]
                    break
                if gap <= max(m["radius_px"] * 3.0, 0.6 * max(x1 - x0, y1 - y0)) + 20.0:
                    ambiguous = True
            if label is None:
                if ambiguous:
                    stats["ambiguous"] += 1
                    continue
                label = BACKGROUND
            if label not in CLASSES:
                continue
            out[split][0].append(crop(image, box, size=size))
            out[split][1].append(CLASSES.index(label))
            stats[f"{split}:{label}"] += 1
    arrays = {}
    for split, (crops, labels) in out.items():
        arrays[f"{split}_x"] = np.stack(crops) if crops else np.zeros((0, SIZE, SIZE, 3), np.uint8)
        arrays[f"{split}_y"] = np.array(labels, dtype=np.int64)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(args.output, **arrays)
    print(json.dumps(dict(sorted(stats.items())), indent=1))


if __name__ == "__main__":
    main()
