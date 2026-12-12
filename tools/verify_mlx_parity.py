#!/usr/bin/env python3
"""Compare MLX YOLO26 inference against the PyTorch checkpoint.

Modes (run torch and mlx separately, they need different interpreters):
  raw     --backend torch|mlx --weights ... --image IMG --out FILE.npz
  predict --backend torch|mlx --weights ... --images DIR --limit N --out FILE.json
  compare-raw FILE.npz FILE.npz
  compare-predict FILE.json FILE.json
"""
import argparse
import json
import sys
import time
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))


def load_rgb(path):
    from PIL import Image

    return np.asarray(Image.open(path).convert("RGB"))


def torch_raw(weights, image):
    import torch
    from ultralytics import YOLO

    yolo = YOLO(str(weights))
    x = torch.from_numpy(image).float().permute(2, 0, 1)[None] / 255.0
    with torch.no_grad():
        y, preds = yolo.model(x)
        one = preds["one2one"]
        dbox = yolo.model.model[-1]._get_decode_boxes(one)
    return dbox[0].cpu().numpy().T, torch.sigmoid(one["scores"][0]).cpu().numpy().T


def mlx_raw(weights, image):
    import mlx.core as mx

    from mlx_yolo26 import MlxYolo26

    det = MlxYolo26(weights)
    x = mx.array(image).astype(mx.float32)[None] / 255.0
    boxes, scores = det.model(x)
    mx.eval(boxes, scores)
    return np.asarray(boxes[0]), np.asarray(scores[0])


def torch_predict(weights, paths):
    import cv2
    import torch
    from ultralytics import YOLO

    torch.set_num_threads(4)
    model = YOLO(str(weights))
    out = {}
    for p in paths:
        frame = cv2.imread(str(p))
        pred = model.predict(frame, device="cpu", imgsz=640, conf=0.10, max_det=30, verbose=False)[0]
        out[p.name] = {"boxes": pred.boxes.xyxy.tolist(), "scores": pred.boxes.conf.tolist()}
    return out


def mlx_predict(weights, paths, timings):
    from mlx_yolo26 import MlxYolo26

    det = MlxYolo26(weights)
    out = {}
    for p in paths:
        img = load_rgb(p)
        t0 = time.perf_counter()
        boxes, scores = det.predict(img, conf=0.10, max_det=30)
        timings.append((time.perf_counter() - t0) * 1000.0)
        out[p.name] = {"boxes": boxes.tolist(), "scores": scores.tolist()}
    return out


def iou(a, b):
    x1, y1 = max(a[0], b[0]), max(a[1], b[1])
    x2, y2 = min(a[2], b[2]), min(a[3], b[3])
    inter = max(0.0, x2 - x1) * max(0.0, y2 - y1)
    area_a = max(0.0, a[2] - a[0]) * max(0.0, a[3] - a[1])
    area_b = max(0.0, b[2] - b[0]) * max(0.0, b[3] - b[1])
    return inter / max(area_a + area_b - inter, 1e-9)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode", required=True)
    for name in ("raw", "predict"):
        sp = sub.add_parser(name)
        sp.add_argument("--backend", choices=["torch", "mlx"], required=True)
        sp.add_argument("--weights", type=Path, required=True)
        sp.add_argument("--out", type=Path, required=True)
        if name == "raw":
            sp.add_argument("--image", type=Path, required=True)
        else:
            sp.add_argument("--images", type=Path, required=True)
            sp.add_argument("--limit", type=int, default=24)
    for name in ("compare-raw", "compare-predict"):
        sp = sub.add_parser(name)
        sp.add_argument("a", type=Path)
        sp.add_argument("b", type=Path)
    args = parser.parse_args()

    if args.mode == "raw":
        img = load_rgb(args.image)
        boxes, scores = (torch_raw(args.weights, img) if args.backend == "torch"
                         else mlx_raw(args.weights, img))
        np.savez(args.out, boxes=boxes, scores=scores)
        print(f"{args.backend}: boxes {boxes.shape} scores {scores.shape} -> {args.out}")
    elif args.mode == "predict":
        paths = sorted(args.images.glob("*.jpg"))
        if len(paths) > args.limit:
            idx = np.linspace(0, len(paths) - 1, args.limit).astype(int)
            paths = [paths[i] for i in idx]
        timings = []
        t0 = time.perf_counter()
        result = (torch_predict(args.weights, paths) if args.backend == "torch"
                  else mlx_predict(args.weights, paths, timings))
        elapsed = (time.perf_counter() - t0) * 1000.0
        args.out.write_text(json.dumps(result, indent=2) + "\n")
        total_det = sum(len(v["scores"]) for v in result.values())
        print(f"{args.backend}: {len(paths)} images, {total_det} detections, "
              f"wall {elapsed / len(paths):.1f} ms/img"
              + (f", predict mean {np.mean(timings):.1f} ms" if timings else ""))
    elif args.mode == "compare-raw":
        a, b = np.load(args.a), np.load(args.b)
        for key in ("boxes", "scores"):
            d = np.abs(a[key].astype(np.float64) - b[key].astype(np.float64))
            print(f"{key}: max|diff| {d.max():.6f} mean|diff| {d.mean():.6f}")
    else:
        ta = json.loads(args.a.read_text())
        tb = json.loads(args.b.read_text())
        matched = 0
        score_diffs, center_dists = [], []
        only_a = only_b = 0
        for name in sorted(set(ta) | set(tb)):
            A, B = ta.get(name, {"boxes": [], "scores": []}), tb.get(name, {"boxes": [], "scores": []})
            used = set()
            for box_a, score_a in zip(A["boxes"], A["scores"]):
                best_j, best_iou = -1, 0.5
                for j, box_b in enumerate(B["boxes"]):
                    if j in used:
                        continue
                    v = iou(box_a, box_b)
                    if v > best_iou:
                        best_j, best_iou = j, v
                if best_j < 0:
                    only_a += 1
                    continue
                used.add(best_j)
                matched += 1
                score_diffs.append(abs(score_a - B["scores"][best_j]))
                ca = ((box_a[0] + box_a[2]) / 2, (box_a[1] + box_a[3]) / 2)
                bb = B["boxes"][best_j]
                cb = ((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2)
                center_dists.append(((ca[0] - cb[0]) ** 2 + (ca[1] - cb[1]) ** 2) ** 0.5)
            only_b += len(B["boxes"]) - len(used)
        print(f"matched={matched} only_torch={only_a} only_mlx={only_b}")
        if score_diffs:
            print(f"|dscore| mean {np.mean(score_diffs):.4f} max {np.max(score_diffs):.4f} | "
                  f"center dist px mean {np.mean(center_dists):.2f} max {np.max(center_dists):.2f}")


if __name__ == "__main__":
    main()
