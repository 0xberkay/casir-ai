#!/usr/bin/env python3
"""Audit Dataset Studio exports and optionally draw YOLO boxes on every RGB frame.

Requires Pillow and NumPy. Run from the project root with the dataset directory.
"""
import argparse
import json
from collections import Counter
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageOps


SPLITS = ("train", "val", "test")
ARTIFACTS = {"images": ".jpg", "labels": ".txt", "masks": ".png", "samples": ".json"}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def audit_frame(root, split, stem, expected_size, annotate):
    def path(folder):
        return root / folder / split / (stem + ARTIFACTS[folder])

    meta = json.loads(path("samples").read_text())
    check(meta["split"] == split and int(stem) == meta["index"], "Metadata path does not match")
    rgb = Image.open(path("images")).convert("RGB")
    mask_image = Image.open(path("masks"))
    check(rgb.size == mask_image.size == expected_size == tuple(meta["resolution"]), "Wrong dimensions")
    mask = np.asarray(mask_image.convert("RGB"), dtype=np.uint32)
    # Extract visible pixels and determine their positions independently of Godot.
    codes = mask[:, :, 0] | (mask[:, :, 1] << 8) | (mask[:, :, 2] << 16)
    ys, xs = np.nonzero(codes)
    visible_codes = codes[ys, xs]
    unknown = set(np.unique(visible_codes))
    declared = set()
    frames = []
    areas = []
    pixels = []
    labels = path("labels").read_text().splitlines()
    draw = ImageDraw.Draw(rgb) if annotate else None
    for instance in meta["instances"]:
        red, green, blue = instance["mask_rgb"]
        code = red | (green << 8) | (blue << 16)
        check(code and code not in declared, "Mask ID reused in frame")
        declared.add(code)
        if code not in unknown:
            check("bbox_xywh" not in instance and instance["pixels"] == 0, "Hidden object labeled")
            continue
        unknown.remove(code)
        selected = visible_codes == code
        vx, vy = xs[selected], ys[selected]
        x, y = int(vx.min()), int(vy.min())
        w, h = int(vx.max()) - x + 1, int(vy.max()) - y + 1
        box = (x, y, w, h)
        check(tuple(instance["bbox_xywh"]) == box and instance["pixels"] == len(vx), "Mask and metadata disagree")
        check(len(frames) < len(labels), "Missing YOLO row")
        cls, *yolo = labels[len(frames)].split()
        values = np.array(yolo, dtype=float)
        width, height = rgb.size
        expected = [(x + w / 2) / width, (y + h / 2) / height, w / width, h / height]
        check(cls == str(instance.get("yolo_class_id", 0)) and len(values) == 4 and np.allclose(values, expected, rtol=0, atol=1e-8),
              "YOLO box does not fit visible pixels")
        if draw:
            cx, cy, bw, bh = values * [width, height, width, height]
            draw.rectangle((round(cx - bw / 2), round(cy - bh / 2),
                            round(cx + bw / 2) - 1, round(cy + bh / 2) - 1),
                           outline=(183, 255, 84) if cls == "0" else (255, 140, 40), width=2)
        frames.append((int(cls), instance["variant"] if cls == "0" else f'{instance["species_id"]}_{instance["variant"]}'))
        areas.append(w * h)
        pixels.append(len(vx))
    check(not unknown and len(labels) == len(frames), "Undeclared pixels or extra YOLO rows")
    targets = [f for f in frames if f[0] == 0]
    check(meta["negative"] == (not targets), "Incorrect positive/negative classification")
    check(not meta["negative"] or all(i.get("yolo_class_id", 0) == 1 for i in meta["instances"]),
          "A negative scene contains spawned çaşır mushrooms")
    if annotate:
        output = root / "qa" / "overlays" / split / (stem + ".jpg")
        output.parent.mkdir(parents=True, exist_ok=True)
        rgb.save(output, quality=94)
    return meta, frames, areas, pixels


def contact_sheets(root, reviewed):
    for start in range(0, len(reviewed), 25):
        sheet = Image.new("RGB", (1200, 1280), "#192026")
        draw = ImageDraw.Draw(sheet)
        for i, sample in enumerate(reviewed[start:start + 25]):
            x, y = (i % 5) * 240, (i // 5) * 256
            path = root / "qa" / "overlays" / sample["split"] / f'{sample["index"]:06}.jpg'
            thumb = ImageOps.contain(Image.open(path), (236, 234), Image.Resampling.LANCZOS)
            sheet.paste(thumb, (x + (240 - thumb.width) // 2, y))
            draw.text((x + 6, y + 237), f'{sample["index"]:03}  {sample["split"]}'
                      + ("  /  negative" if sample["negative"] else ""), fill="#d6e5d5")
        sheet.save(root / "qa" / f"contact-{1 + start // 25:02}.jpg", quality=92)


def audit(root, annotate):
    config = json.loads((root / "generation.json").read_text())
    yaml = (root / "dataset.yaml").read_text()
    check(all(f"{split}: images/{split}" in yaml for split in SPLITS), "dataset.yaml paths missing")
    check("0: mushroom" in yaml, "dataset.yaml class missing")
    counts, negative_counts, variants = Counter(), Counter(), Counter()
    seeds, ids, indexes = set(), set(), set()
    reviewed, areas, pixels = [], [], []
    hidden, retries = 0, 0
    for split in SPLITS:
        stems = {p.stem for p in (root / "samples" / split).glob("*.json")}
        for folder, extension in ARTIFACTS.items():
            filenames = {p.name for p in (root / folder / split).iterdir()}
            check(filenames == {stem + extension for stem in stems}, f"Orphan or missing file in {folder}/{split}")
        for stem in sorted(stems):
            try:
                meta, visible, frame_areas, frame_pixels = audit_frame(
                    root, split, stem, (config["width"], config["height"]), annotate)
            except ValueError as error:
                raise ValueError(f"{split}/{stem}: {error}") from error
            for field, low, high in (("height_m", "height_min", "height_max"),
                                     ("angle_deg", "tilt_min", "tilt_max"),
                                     ("plant_density", "density_min", "density_max")):
                check(config[low] - 1e-3 <= meta[field] <= config[high] + 1e-3,
                      f"{split}/{stem}: {field} outside settings")
            seed, index = meta["scene_seed"], meta["index"]
            check(seed not in seeds and index not in indexes, f"Scene repeated across exports: {seed}")
            seeds.add(seed)
            indexes.add(index)
            for instance in meta["instances"]:
                check(instance["id"].startswith(seed + ":") and instance["id"] not in ids, "Instance ID repeated")
                ids.add(instance["id"])
            counts[split] += 1
            negative_counts[split] += int(meta["negative"])
            variants.update(("other_mushroom/" if cls else "") + name for cls, name in visible)
            hidden += len(meta["instances"]) - len(visible)
            retries += meta["attempt"]
            areas.extend(frame_areas)
            pixels.extend(frame_pixels)
            reviewed.append(meta)
    total = sum(counts.values())
    check(total == config["count"] and indexes == set(range(total)), "Dataset incomplete")
    check(sum(negative_counts.values()) == (total + 2) // 4, "Wrong negative count")
    if total % 20 == 0:
        check([counts[split] for split in SPLITS] == [total * 8 // 10, total // 10, total // 10],
              "Wrong split counts")
    if annotate:
        contact_sheets(root, sorted(reviewed, key=lambda meta: meta["index"]))
    summary = {
        "images": total, "resolution": [config["width"], config["height"]], "seed": config["seed"],
        "splits": {split: counts[split] for split in SPLITS},
        "negatives": {split: negative_counts[split] for split in SPLITS},
        "negative_total": sum(negative_counts.values()), "unique_scene_seeds": len(seeds),
        "unique_instance_ids": len(ids), "visible_boxes": sum(variants.values()),
        "fully_hidden_or_out_of_frame": hidden, "visible_by_variant": dict(sorted(variants.items())),
        "retry_count": retries, "smallest_visible_mask_pixels": min(pixels, default=0),
        "median_bbox_area_px": float(np.median(areas)) if areas else 0,
        "camera_height_m": [min(m["height_m"] for m in reviewed), max(m["height_m"] for m in reviewed)],
        "camera_angle_deg": [min(m["angle_deg"] for m in reviewed), max(m["angle_deg"] for m in reviewed)],
        "plant_density": [min(m["plant_density"] for m in reviewed), max(m["plant_density"] for m in reviewed)],
    }
    qa = root / "qa"
    qa.mkdir(exist_ok=True)
    (qa / "audit.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dataset", type=Path)
    parser.add_argument("--overlays", action="store_true")
    options = parser.parse_args()
    audit(options.dataset, options.overlays)
