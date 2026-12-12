#!/usr/bin/env python3
"""Train and tune çaşır segmentation using independent Godot map seeds."""
import argparse
import json
from pathlib import Path

import mlx.core as mx
import mlx.nn as nn
import mlx.optimizers as optim
from mlx.utils import tree_flatten
import numpy as np
from PIL import Image

from casir_mlx import CasirSegmenter, probabilities, rgb_pixels, rgb_tensor

ROOT = Path(__file__).resolve().parents[1]
PATCH = 80
BATCH = 12


def load_split(root, split):
    paths = sorted((root / split).glob("*.jpg"))
    if not paths:
        raise ValueError(f"No images in {root / split}")
    images, masks = [], []
    for path in paths:
        with Image.open(path) as image:
            images.append(rgb_pixels(image))
        with Image.open(path.with_name(f"{path.stem}_mask.png")) as image:
            mask = np.array(image.convert("L")) > 127
        if mask.shape != images[-1].shape[:2]:
            raise ValueError(f"Misaligned mask for {path.name}")
        masks.append(mask)
    return np.stack(images), np.stack(masks), {path.stem.split("_")[0] for path in paths}


def batches(images, masks, random, steps):
    labels = [(i, np.argwhere(mask)) for i, mask in enumerate(masks) if mask.any()]
    last = images.shape[1] - PATCH
    for _ in range(steps):
        crops, targets = [], []
        for j in range(BATCH):
            if j < BATCH * 2 // 3:
                i, points = labels[random.integers(len(labels))]
                center = points[random.integers(len(points))]
                y, x = np.clip(center - random.integers(15, PATCH - 15, 2), 0, last)
            else:
                i = random.integers(len(images))
                y, x = random.integers(0, last + 1, 2)
            crop = images[i, y:y + PATCH, x:x + PATCH]
            mask = masks[i, y:y + PATCH, x:x + PATCH]
            if random.integers(2):
                crop, mask = crop[:, ::-1], mask[:, ::-1]
            if random.integers(2):
                crop, mask = crop[::-1], mask[::-1]
            crops.append(crop)
            targets.append(mask)
        yield rgb_tensor(np.stack(crops)), mx.array(np.stack(targets), dtype=mx.float32)


def metrics(scores, labels, threshold):
    predicted = scores >= threshold
    true_positive = int(np.count_nonzero(predicted & labels))
    precision = true_positive / max(int(predicted.sum()), 1)
    recall = true_positive / max(int(labels.sum()), 1)
    return {
        "precision": precision,
        "recall": recall,
        "f2": 5 * precision * recall / max(4 * precision + recall, 1e-9),
        "iou": true_positive / max(int(np.count_nonzero(predicted | labels)), 1),
    }


def predict_split(model, images):
    return np.concatenate([probabilities(model, images[i:i + 4]) for i in range(0, len(images), 4)])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset", type=Path, default=ROOT / "datasets/casir-aerial")
    parser.add_argument("--output", type=Path, default=ROOT / "models/casir-mlx/best.safetensors")
    parser.add_argument("--epochs", type=int, default=36)
    parser.add_argument("--steps", type=int, default=48)
    args = parser.parse_args()
    if args.epochs < 1 or args.steps < 1 or args.output.suffix != ".safetensors":
        parser.error("epochs and steps must be positive and output must end in .safetensors")

    train, train_masks, train_seeds = load_split(args.dataset, "train")
    val, val_masks, val_seeds = load_split(args.dataset, "val")
    test, test_masks, test_seeds = load_split(args.dataset, "test")
    if len(train_seeds | val_seeds | test_seeds) != sum(map(len, (train_seeds, val_seeds, test_seeds))):
        raise ValueError("Map seed shared by dataset splits")
    if not all(mask.any() for mask in (train_masks, val_masks, test_masks)):
        raise ValueError("Every split must contain positive labels")

    mx.set_default_device(mx.gpu)
    mx.random.seed(1907)
    random = np.random.default_rng(1907)
    model = CasirSegmenter()
    optimizer = optim.AdamW(learning_rate=0.001)

    def loss_fn(net, rgb, target):
        logits = net(rgb)
        loss = nn.losses.binary_cross_entropy(logits, target, with_logits=True)
        return (loss * (1.0 + 15.0 * target)).mean()

    loss_and_grad = nn.value_and_grad(model, loss_fn)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    best_f2 = -1.0
    best_weights = None
    threshold = 0.5
    for epoch in range(args.epochs):
        model.train()
        epoch_loss = []
        for rgb, target in batches(train, train_masks, random, args.steps):
            loss, grads = loss_and_grad(model, rgb, target)
            optimizer.update(model, grads)
            mx.eval(model.parameters(), optimizer.state, loss)
            epoch_loss.append(loss.item())
        model.eval()
        scores = predict_split(model, val)
        candidates = [(metrics(scores, val_masks, float(t)), float(t)) for t in np.arange(0.15, 0.91, 0.05)]
        result, candidate = max(candidates, key=lambda pair: pair[0]["f2"])
        if result["f2"] > best_f2:
            best_f2, threshold = result["f2"], candidate
            best_weights = tree_flatten(model.parameters())
        print(f"{epoch + 1:02d}/{args.epochs} loss={np.mean(epoch_loss):.4f} "
              f"val F2={result['f2']:.3f} threshold={candidate:.2f}", flush=True)

    model.load_weights(best_weights)
    val_scores = predict_split(model, val)
    test_scores = predict_split(model, test)
    summary = {
        "size": list(train.shape[1:3]),
        "threshold": threshold,
        "frames": {"train": len(train), "val": len(val), "test": len(test)},
        "seeds": {"train": sorted(train_seeds), "val": sorted(val_seeds), "test": sorted(test_seeds)},
        "validation": metrics(val_scores, val_masks, threshold),
        "test": metrics(test_scores, test_masks, threshold),
    }
    temporary = args.output.with_name(f".{args.output.stem}.safetensors")
    mx.save_safetensors(temporary, dict(best_weights), metadata={"threshold": str(threshold)})
    temporary.replace(args.output)
    args.output.with_name("metrics.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    main()
