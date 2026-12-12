#!/usr/bin/env python3
"""Train the close-range species classifier on crops from Dataset Studio (VERSION 2) sets.

Every visible instance whose box is at least --min-px on its short side and mostly unoccluded is
cropped from the RGB frame. Labels: çaşır mantarı (YOLO class 0) or the instance's species_id
(YOLO class 1, other_mushroom). "background" crops come from the same frames away from every
instance, biased to colourful spots (flowers, dung, stones), so the survey can reject YOLO false
positives up close. The datasets' own train/val/test splits keep scene seeds apart.

    .venv-mlx/bin/python tools/train_species_mlx.py \\
        --datasets datasets/dataset-2cls-1000 datasets/dataset-2cls-close
"""
import argparse
import json
from collections import Counter
from pathlib import Path

import mlx.core as mx
import mlx.nn as nn
import mlx.optimizers as optim
from mlx.utils import tree_flatten
import numpy as np
from PIL import Image

from species_mlx import BACKGROUND, CLASSES, SIZE, SpeciesNet, crop, to_tensor

ROOT = Path(__file__).resolve().parents[1]
MARGIN = 8  # train crops are SIZE + MARGIN, randomly cropped back to SIZE


def label_of(instance):
    if int(instance.get("yolo_class_id", 0)) == 0:
        return CLASSES.index("casir_mantari")
    return CLASSES.index(instance["species_id"])


def background_boxes(image, taken, min_px, random, keep=2, tries=8):
    """Boxes clear of every instance; of `tries` random ones keep the most colourful."""
    arr = np.asarray(image, dtype=np.float32)
    height, width = arr.shape[:2]
    found = []
    for _ in range(tries):
        side = float(random.uniform(min_px, 150))
        aspect = float(random.uniform(0.75, 1.33))
        w, h = side * aspect, side / aspect
        x, y = random.uniform(0, width - w), random.uniform(0, height - h)
        pad = 0.25 * max(w, h)
        if any(x - pad < tx + tw and tx < x + w + pad and y - pad < ty + th and ty < y + h + pad
               for tx, ty, tw, th in taken):
            continue
        patch = arr[int(y):int(y + h), int(x):int(x + w)]
        colour = float((patch.max(axis=2) - patch.min(axis=2)).mean() + patch.std())
        found.append((colour, (x, y, x + w, y + h)))
    found.sort(reverse=True)
    return [box for _, box in found[:keep]]


def load_split(roots, split, min_px, min_fill, background=2):
    crops, labels = [], []
    random = np.random.default_rng({"train": 11, "val": 12, "test": 13}[split])
    size = SIZE + MARGIN if split == "train" else SIZE
    for root in roots:
        for meta_path in sorted((root / "samples" / split).glob("*.json")):
            meta = json.loads(meta_path.read_text())
            image = Image.open(root / "images" / split / (meta_path.stem + ".jpg")).convert("RGB")
            taken = []
            for instance in meta["instances"]:
                if "bbox_xywh" not in instance:
                    continue
                x, y, w, h = instance["bbox_xywh"]
                taken.append((x, y, w, h))
                if min(w, h) < min_px or instance["pixels"] < min_fill * w * h:
                    continue
                crops.append(crop(image, (x, y, x + w, y + h), size=size))
                labels.append(label_of(instance))
            for box in background_boxes(image, taken, min_px, random, keep=background):
                crops.append(crop(image, box, size=size))
                labels.append(CLASSES.index(BACKGROUND))
    if not crops:
        raise ValueError(f"No crops in split {split}")
    return np.stack(crops), np.array(labels)


def augment(batch, random):
    out = []
    for img in batch:
        y, x = random.integers(0, MARGIN + 1, 2)
        img = img[y:y + SIZE, x:x + SIZE].astype(np.float32)
        img = np.rot90(img, random.integers(4))
        if random.integers(2):
            img = img[:, ::-1]
        img = img * random.uniform(0.75, 1.25) + random.uniform(-18, 18)
        mean = img.mean()
        img = (img - mean) * random.uniform(0.8, 1.2) + mean
        img = img * random.uniform(0.92, 1.08, 3)  # white balance
        out.append(np.clip(img, 0, 255))
    return np.stack(out)


def evaluate(model, crops, labels):
    model.eval()
    preds = []
    for i in range(0, len(crops), 256):
        preds.append(np.array(model(to_tensor(crops[i:i + 256])).argmax(axis=-1)))
    preds = np.concatenate(preds)
    confusion = np.zeros((len(CLASSES), len(CLASSES)), dtype=int)
    for t, p in zip(labels, preds):
        confusion[t, p] += 1
    per_class = {CLASSES[c]: float(confusion[c, c] / max(confusion[c].sum(), 1)) for c in range(len(CLASSES))}
    # çaşır vs other: what the survey decision needs
    casir = CLASSES.index("casir_mantari")
    binary = float(np.mean((preds == casir) == (labels == casir)))
    back = CLASSES.index(BACKGROUND)
    real = labels != back
    return {"accuracy": float(np.mean(preds == labels)), "balanced_accuracy": float(np.mean(list(per_class.values()))),
            "casir_vs_other_accuracy": binary,
            # a real mushroom called background is lost; background called a mushroom is a false find
            "mushroom_kept": float(np.mean(preds[real] != back)),
            "background_rejected": float(np.mean(preds[~real] == back)),
            "per_class_recall": per_class, "confusion": confusion.tolist()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--datasets", type=Path, nargs="+", required=True)
    parser.add_argument("--output", type=Path, default=ROOT / "models/species-mlx/best.safetensors")
    parser.add_argument("--extra", type=Path, nargs="*", default=[],
                        help="crop archives from mine_survey_crops.py (survey-world frames, hard negatives)")
    parser.add_argument("--min-px", type=int, default=22)
    parser.add_argument("--min-fill", type=float, default=0.18)
    parser.add_argument("--epochs", type=int, default=30)
    parser.add_argument("--steps", type=int, default=80)
    parser.add_argument("--batch", type=int, default=64)
    args = parser.parse_args()
    roots = [p.resolve() for p in args.datasets]

    train, train_labels = load_split(roots, "train", args.min_px, args.min_fill)
    val, val_labels = load_split(roots, "val", args.min_px, args.min_fill)
    test, test_labels = load_split(roots, "test", args.min_px, args.min_fill)
    for archive in args.extra:
        data = np.load(archive)
        train = np.concatenate([train, data["train_x"]])
        train_labels = np.concatenate([train_labels, data["train_y"]])
        val = np.concatenate([val, data["val_x"]])
        val_labels = np.concatenate([val_labels, data["val_y"]])
        test = np.concatenate([test, data["test_x"]])
        test_labels = np.concatenate([test_labels, data["test_y"]])
    counts = {split: {CLASSES[k]: v for k, v in sorted(Counter(labels.tolist()).items())}
              for split, labels in (("train", train_labels), ("val", val_labels), ("test", test_labels))}
    print("crops:", json.dumps(counts), flush=True)
    missing = [c for c in range(len(CLASSES)) if c not in set(train_labels.tolist())]
    if missing:
        raise ValueError(f"No training crops for {[CLASSES[c] for c in missing]}")

    mx.set_default_device(mx.gpu)
    mx.random.seed(1907)
    random = np.random.default_rng(1907)
    model = SpeciesNet()
    total = args.epochs * args.steps
    schedule = optim.cosine_decay(2e-3, total, 5e-5)
    optimizer = optim.AdamW(learning_rate=schedule, weight_decay=1e-4)
    by_class = [np.flatnonzero(train_labels == c) for c in range(len(CLASSES))]

    def loss_fn(net, x, y):
        return nn.losses.cross_entropy(net(x), y, label_smoothing=0.05).mean()

    loss_and_grad = nn.value_and_grad(model, loss_fn)
    best, best_weights = -1.0, None
    for epoch in range(args.epochs):
        model.train()
        losses = []
        for _ in range(args.steps):
            # class-balanced batches: çaşır crops outnumber each species
            cls = random.integers(len(CLASSES), size=args.batch)
            idx = np.array([random.choice(by_class[c]) for c in cls])
            x = to_tensor(augment(train[idx], random))
            loss, grads = loss_and_grad(model, x, mx.array(train_labels[idx]))
            optimizer.update(model, grads)
            mx.eval(model.parameters(), optimizer.state, loss)
            losses.append(loss.item())
        result = evaluate(model, val, val_labels)
        if result["balanced_accuracy"] > best:
            best = result["balanced_accuracy"]
            best_weights = tree_flatten(model.parameters())
        print(f"{epoch + 1:02d}/{args.epochs} loss={np.mean(losses):.3f} val acc={result['accuracy']:.3f} "
              f"balanced={result['balanced_accuracy']:.3f}", flush=True)

    model.load_weights(best_weights)
    summary = {"classes": CLASSES, "size": SIZE, "min_px": args.min_px, "crops": counts,
               "validation": evaluate(model, val, val_labels), "test": evaluate(model, test, test_labels),
               "datasets": [str(r) for r in roots], "extra": [str(p) for p in args.extra]}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    temporary = args.output.with_name(f".{args.output.stem}.safetensors")
    mx.save_safetensors(str(temporary), dict(best_weights),
                        metadata={"classes": json.dumps(CLASSES), "min_px": str(args.min_px)})
    temporary.replace(args.output)
    args.output.with_name("metrics.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps({k: summary[k] for k in ("validation", "test")}, indent=2), flush=True)


if __name__ == "__main__":
    main()
