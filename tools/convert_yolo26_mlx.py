#!/usr/bin/env python3
"""Convert an Ultralytics YOLO26 checkpoint (.pt) to MLX weights (.npz).

Fuses every Conv+BatchNorm pair into a single bias-fused convolution and
records the layer graph (types, wiring, strides) as JSON inside the .npz,
which tools/mlx_yolo26.py rebuilds at inference time. Training-only
branches (one2many head) are dropped; only the one2one inference head is kept.
"""
import argparse
import json
import os
from pathlib import Path

os.environ.setdefault("YOLO_OFFLINE", "true")

import numpy as np
import torch
from ultralytics import YOLO
from ultralytics.nn.modules.block import (
    Attention,
    Bottleneck,
    C2PSA,
    C3k,
    C3k2,
    Conv,
    PSABlock,
    SPPF,
)
from ultralytics.nn.modules.conv import Concat
from ultralytics.nn.modules.head import Detect


def _pair(v):
    return v[0] if isinstance(v, (tuple, list)) else v


class Converter:
    def __init__(self):
        self.weights = {}
        self.conv_count = 0

    def _store(self, path, weight_torch, bias_np, node):
        w = weight_torch.detach().float().cpu().numpy()
        assert w.shape[2] == w.shape[3], f"{path}: non-square kernel {w.shape}"
        self.weights[path + ".weight"] = np.ascontiguousarray(
            np.transpose(w, (0, 2, 3, 1)), dtype=np.float32)
        self.weights[path + ".bias"] = np.asarray(bias_np, dtype=np.float32)
        self.conv_count += 1
        return node

    def encode_conv(self, mod, path):
        conv = mod.conv
        bn = getattr(mod, "bn", None)  # deleted when Ultralytics fuses the model
        if isinstance(bn, torch.nn.BatchNorm2d):
            gamma = bn.weight.detach().float().cpu().numpy()
            beta = bn.bias.detach().float().cpu().numpy()
            mean = bn.running_mean.detach().float().cpu().numpy()
            var = bn.running_var.detach().float().cpu().numpy()
            scale = gamma / np.sqrt(var + bn.eps)
            w = conv.weight.detach().float().cpu().numpy() * scale[:, None, None, None]
            bias = beta - mean * scale
            if conv.bias is not None:
                bias = bias + conv.bias.detach().float().cpu().numpy() * scale
        else:
            w = conv.weight.detach().float().cpu().numpy()
            bias = (conv.bias.detach().float().cpu().numpy() if conv.bias is not None
                    else np.zeros(w.shape[0], dtype=np.float32))
        act = "silu" if isinstance(mod.act, torch.nn.SiLU) else "identity"
        return self._store(path, torch.as_tensor(w), bias, {
            "kind": "conv", "key": path, "stride": int(_pair(conv.stride)),
            "groups": int(conv.groups), "padding": int(_pair(conv.padding)), "act": act})

    def encode_plain_conv(self, mod, path):
        bias = (mod.bias.detach().float().cpu().numpy() if mod.bias is not None
                else np.zeros(mod.out_channels, dtype=np.float32))
        return self._store(path, mod.weight, bias, {
            "kind": "conv", "key": path, "stride": int(_pair(mod.stride)),
            "groups": int(mod.groups), "padding": int(_pair(mod.padding)), "act": "identity"})

    def encode(self, mod, path):
        if isinstance(mod, Conv):
            return self.encode_conv(mod, path)
        if isinstance(mod, torch.nn.Conv2d):
            return self.encode_plain_conv(mod, path)
        if isinstance(mod, Bottleneck):
            return {"kind": "bottleneck", "add": bool(mod.add),
                    "cv1": self.encode(mod.cv1, path + ".cv1"),
                    "cv2": self.encode(mod.cv2, path + ".cv2")}
        if isinstance(mod, C3k2):
            return {"kind": "c3k2",
                    "cv1": self.encode(mod.cv1, path + ".cv1"),
                    "cv2": self.encode(mod.cv2, path + ".cv2"),
                    "m": [self.encode(m, f"{path}.m.{j}") for j, m in enumerate(mod.m)]}
        if isinstance(mod, C3k):
            return {"kind": "c3k",
                    "cv1": self.encode(mod.cv1, path + ".cv1"),
                    "cv2": self.encode(mod.cv2, path + ".cv2"),
                    "cv3": self.encode(mod.cv3, path + ".cv3"),
                    "m": self.encode(mod.m, path + ".m")}
        if isinstance(mod, SPPF):
            k = mod.m.kernel_size
            return {"kind": "sppf", "k": int(_pair(k)), "n": int(mod.n), "add": bool(mod.add),
                    "cv1": self.encode(mod.cv1, path + ".cv1"),
                    "cv2": self.encode(mod.cv2, path + ".cv2")}
        if isinstance(mod, Attention):
            return {"kind": "attention", "num_heads": int(mod.num_heads),
                    "key_dim": int(mod.key_dim), "head_dim": int(mod.head_dim),
                    "qkv": self.encode(mod.qkv, path + ".qkv"),
                    "proj": self.encode(mod.proj, path + ".proj"),
                    "pe": self.encode(mod.pe, path + ".pe")}
        if isinstance(mod, PSABlock):
            return {"kind": "psablock", "add": bool(mod.add),
                    "attn": self.encode(mod.attn, path + ".attn"),
                    "ffn": self.encode(mod.ffn, path + ".ffn")}
        if isinstance(mod, C2PSA):
            return {"kind": "c2psa",
                    "cv1": self.encode(mod.cv1, path + ".cv1"),
                    "cv2": self.encode(mod.cv2, path + ".cv2"),
                    "m": self.encode(mod.m, path + ".m")}
        if isinstance(mod, torch.nn.Sequential):
            return {"kind": "seq",
                    "items": [self.encode(m, f"{path}.{j}") for j, m in enumerate(mod)]}
        if isinstance(mod, torch.nn.Upsample):
            return {"kind": "upsample", "scale": int(_pair(mod.scale_factor))}
        if isinstance(mod, Concat):
            return {"kind": "concat"}
        if isinstance(mod, Detect):
            # newer ultralytics makes end2end a property that reads False on a saved dual-head model;
            # the one-to-one head is what the MLX runtime needs
            if getattr(mod, "one2one_cv2", None) is None or int(mod.reg_max) != 1:
                raise ValueError("MLX runtime supports only YOLO26 end-to-end Detect (reg_max=1)")
            return {"kind": "detect", "nc": int(mod.nc),
                    "strides": [float(s) for s in mod.stride.tolist()],
                    "box_head": [self.encode(h, f"{path}.one2one_cv2.{j}")
                                 for j, h in enumerate(mod.one2one_cv2)],
                    "cls_head": [self.encode(h, f"{path}.one2one_cv3.{j}")
                                 for j, h in enumerate(mod.one2one_cv3)]}
        raise TypeError(f"unsupported module at {path}: {type(mod).__name__}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--weights", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    yolo = YOLO(str(args.weights))
    # One dummy forward so Detect.stride/anchors are materialized.
    yolo.predict(np.zeros((640, 640, 3), dtype=np.uint8), device="cpu", imgsz=640, verbose=False)
    model = yolo.model
    conv = Converter()
    layers = []
    for i, mod in enumerate(model.model):
        node = conv.encode(mod, str(i))
        f = mod.f
        layers.append({"f": f, "node": node})
    spec = {
        "names": {str(k): v for k, v in model.names.items()},
        "nc": len(model.names),
        "layers": layers,
    }
    payload = dict(conv.weights)
    payload["_spec"] = np.frombuffer(json.dumps(spec).encode("utf-8"), dtype=np.uint8)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    np.savez(args.output, **payload)
    print(f"wrote {args.output} ({len(conv.weights) // 2} fused convs, "
          f"{sum(v.size for v in conv.weights.values())} params)")


if __name__ == "__main__":
    main()
