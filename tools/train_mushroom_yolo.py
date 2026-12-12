#!/usr/bin/env python3
"""Fine-tune YOLO26n (default) or YOLO11n and evaluate its best checkpoint on the held-out test split.

Two-class data (0 mushroom = çaşır, 1 other_mushroom), e.g. a VERSION 2 Dataset Studio set:
    python tools/train_mushroom_yolo.py --data datasets/dataset-2cls-1000/dataset.yaml \
        --init models/mushroom-yolo26/weights/best.pt --output models/mushroom-yolo26-2cls
--init starts from an existing checkpoint (its backbone transfers; a head with a different
class count is rebuilt by Ultralytics)."""
import argparse
import hashlib
import json
import os
from pathlib import Path
from urllib.request import urlretrieve

os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
os.environ.setdefault("YOLO_OFFLINE", "true")

import torch
from ultralytics import YOLO

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=ROOT / "datasets/dataset-1000/dataset.yaml")
    parser.add_argument("--arch", choices=["yolo26n", "yolo11n"], default="yolo26n")
    parser.add_argument("--output", type=Path, default=None)
    parser.add_argument("--epochs", type=int, default=16)
    parser.add_argument("--size", type=int, default=416)
    parser.add_argument("--batch", type=int, default=16)
    parser.add_argument("--eval-size", type=int, default=640)
    parser.add_argument("--device", default="mps" if torch.backends.mps.is_available() else "cpu")
    parser.add_argument("--init", type=Path, default=None, help="checkpoint to fine-tune instead of the COCO weights")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--resume", action="store_true")
    mode.add_argument("--evaluate-only", action="store_true")
    args = parser.parse_args()
    if args.output is None:
        args.output = ROOT / ("models/mushroom-yolo26" if args.arch == "yolo26n" else "models/mushroom-yolo")
    output = args.output.resolve()
    data = args.data.resolve()
    if not data.is_file():
        parser.error(f"Dataset YAML missing: {data}")
    if args.resume:
        YOLO(str(output / "weights/last.pt")).train(resume=True, device=args.device)
    elif not args.evaluate_only:
        if output.exists():
            parser.error(f"Training directory already exists: {output}. Use --resume or a new --output.")
        pretrained = args.init.resolve() if args.init else output.parent / f"{args.arch}.pt"
        if args.init and not pretrained.is_file():
            parser.error(f"--init checkpoint missing: {pretrained}")
        if not pretrained.is_file():
            pretrained.parent.mkdir(parents=True, exist_ok=True)
            partial = pretrained.with_suffix(".pt.part")
            urlretrieve(f"https://github.com/ultralytics/assets/releases/download/v8.4.0/{args.arch}.pt", partial)
            partial.replace(pretrained)
        YOLO(str(pretrained)).train(
            data=str(data), project=str(output.parent), name=output.name, device=args.device,
            epochs=args.epochs, imgsz=args.size, batch=args.batch, workers=0, cache="ram",
            seed=261211, amp=False, mosaic=0.3, close_mosaic=6, mixup=0.0, degrees=12.0,
            scale=0.25, flipud=0.25, plots=False,
        )
    checkpoint = output / "weights/best.pt"
    if not checkpoint.is_file():
        parser.error(f"Checkpoint missing: {checkpoint}")
    model = YOLO(str(checkpoint))
    # CPU evaluation keeps the report independent of MPS device behavior.
    result = model.val(data=str(data), split="test", imgsz=args.eval_size, batch=args.batch,
                       device="cpu", workers=0, plots=True,
                       project=str(output), name="test", exist_ok=True)
    summary = {
        "weights": str(checkpoint), "sha256": hashlib.sha256(checkpoint.read_bytes()).hexdigest(),
        "split": "test", "imgsz": args.eval_size,
        "precision": result.box.mp, "recall": result.box.mr,
        "map50": result.box.map50, "map50_95": result.box.map,
        "per_class": {model.names[int(c)]: {"precision": float(result.box.p[i]), "recall": float(result.box.r[i]),
                                            "map50": float(result.box.ap50[i]), "map50_95": float(result.box.ap[i])}
                      for i, c in enumerate(result.box.ap_class_index)},
    }
    (output / "test_metrics.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    main()
