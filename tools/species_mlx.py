"""Close-range mushroom species classifier (MLX) for the survey's inspection step.

When the drone hovers low over a candidate, each YOLO box that is big enough in the frame
(>= min_px on its short side) is cropped and classified as çaşır mantarı or one of the five
non-target grassland species (YOLO class "other_mushroom"). Trained by train_species_mlx.py.
"""
import json

import mlx.core as mx
import mlx.nn as nn
import numpy as np
from PIL import Image

CLASSES = ["casir_mantari", "melanoleuca_cognata", "lycoperdon_pratense", "entoloma_sericeum",
           "hygrocybe_conica", "clitocybe_rivulosa", "background"]
## "background": not a mushroom (flowers, stones, dung, leaves) - lets the survey drop YOLO false positives
BACKGROUND = "background"
SIZE = 64
PAD = 0.2  # context around the box, fraction of its long side on each side


def _block(cin, cout):
    return [nn.Conv2d(cin, cout, 3, padding=1), nn.BatchNorm(cout), nn.ReLU(),
            nn.Conv2d(cout, cout, 3, padding=1), nn.BatchNorm(cout), nn.ReLU(), nn.MaxPool2d(2, 2)]


class SpeciesNet(nn.Module):
    def __init__(self, classes=len(CLASSES)):
        super().__init__()
        self.features = nn.Sequential(*_block(3, 24), *_block(24, 48), *_block(48, 96), *_block(96, 128))
        self.dropout = nn.Dropout(0.25)
        self.head = nn.Linear(128, classes)

    def __call__(self, x):
        h = self.features(x).mean(axis=(1, 2))
        return self.head(self.dropout(h))


def crop(image, box, size=SIZE, pad=PAD):
    """Square crop around box (x0, y0, x1, y1) with context, resized to size x size (uint8 RGB)."""
    x0, y0, x1, y1 = [float(v) for v in box]
    side = max(x1 - x0, y1 - y0) * (1.0 + 2.0 * pad)
    cx, cy = (x0 + x1) * 0.5, (y0 + y1) * 0.5
    region = (round(cx - side / 2), round(cy - side / 2), round(cx + side / 2), round(cy + side / 2))
    return np.asarray(image.convert("RGB").crop(region).resize((size, size), Image.Resampling.BILINEAR),
                      dtype=np.uint8)


def to_tensor(pixels):
    return mx.array(pixels).astype(mx.float32) / 127.5 - 1.0


class Classifier:
    def __init__(self, weights):
        arrays, metadata = mx.load(str(weights), return_metadata=True)
        self.classes = json.loads(metadata.get("classes", json.dumps(CLASSES)))
        self.min_px = float(metadata.get("min_px", 24))
        self.model = SpeciesNet(len(self.classes))
        self.model.load_weights(list(arrays.items()))
        self.model.eval()

    def classify(self, image, boxes):
        """Returns [(class_name, probability)] for each box (xyxy in image pixels)."""
        if len(boxes) == 0:
            return []
        batch = np.stack([crop(image, b) for b in boxes])
        probs = np.array(mx.softmax(self.model(to_tensor(batch)), axis=-1))
        best = probs.argmax(axis=1)
        return [(self.classes[int(i)], float(probs[k, i])) for k, i in enumerate(best)]
