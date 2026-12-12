"""Small, fully convolutional çaşır segmentation model for nadir RGB frames."""
import mlx.core as mx
import mlx.nn as nn
import numpy as np
from PIL import Image

SIZE = 256


class CasirSegmenter(nn.Module):
    def __init__(self):
        super().__init__()
        self.layers = nn.Sequential(
            nn.Conv2d(3, 16, 3, padding=1),
            nn.ReLU(),
            nn.Conv2d(16, 24, 3, padding=1),
            nn.ReLU(),
            nn.Conv2d(24, 24, 3, padding=1),
            nn.ReLU(),
            nn.Conv2d(24, 16, 3, padding=1),
            nn.ReLU(),
            nn.Conv2d(16, 1, 1),
        )

    def __call__(self, rgb):
        return self.layers(rgb)[..., 0]


def rgb_pixels(image):
    resized = image.convert("RGB").resize((SIZE, SIZE), Image.Resampling.BOX)
    return np.asarray(resized, dtype=np.uint8)


def rgb_tensor(pixels):
    return mx.array(pixels).astype(mx.float32) / 127.5 - 1.0


def probabilities(model, pixels):
    return np.array(mx.sigmoid(model(rgb_tensor(pixels))))


class Detector:
    def __init__(self, weights):
        self.model = CasirSegmenter()
        arrays, metadata = mx.load(weights, return_metadata=True)
        self.model.load_weights(list(arrays.items()))
        self.model.eval()
        self.threshold = float(metadata["threshold"])

    def mask(self, image):
        scores = probabilities(self.model, rgb_pixels(image)[None])[0]
        return Image.fromarray((scores >= self.threshold).astype(np.uint8) * 255)
