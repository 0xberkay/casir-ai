#!/usr/bin/env python3
"""YOLO26 (end-to-end Detect head) inference in Apple MLX.

Built from an architecture spec + fused Conv/BN weights produced by
tools/convert_yolo26_mlx.py from an Ultralytics checkpoint. Layout is NHWC
(MLX native); every module mirrors the forward math of the corresponding
Ultralytics block (Conv, Bottleneck, C3k2/C3k, SPPF, C2PSA, Detect).
Input: (640, 640, 3) uint8 RGB. Output of the head: boxes in pixels
(x1, y1, x2, y2) and sigmoid scores for the one2one branch.
"""
import json

import mlx.core as mx
import mlx.nn as nn
import numpy as np


class FusedConv(nn.Module):
    def __init__(self, weight, bias, stride=1, groups=1, padding=0, act="silu"):
        super().__init__()
        out_c, kh, kw, in_per_g = weight.shape
        assert kh == kw, "MLX runtime supports square kernels only"
        self.conv = nn.Conv2d(in_per_g * groups, out_c, kh, stride=stride,
                              padding=padding, bias=True, groups=groups)
        self.conv.weight = mx.array(weight)
        self.conv.bias = mx.array(bias)
        self.act_name = act

    def __call__(self, x):
        y = self.conv(x)
        return nn.silu(y) if self.act_name == "silu" else y


class Seq(nn.Module):
    def __init__(self, mods):
        super().__init__()
        for i, m in enumerate(mods):
            setattr(self, f"m{i}", m)
        self.n = len(mods)

    def __call__(self, x):
        for i in range(self.n):
            x = getattr(self, f"m{i}")(x)
        return x


class Bottleneck(nn.Module):
    def __init__(self, cv1, cv2, add):
        super().__init__()
        self.cv1, self.cv2, self.add = cv1, cv2, bool(add)

    def __call__(self, x):
        y = self.cv2(self.cv1(x))
        return x + y if self.add else y


class C3k2(nn.Module):
    """C2f forward: cv1 -> chunk(2) -> sequential m on last -> cv2(cat)."""

    def __init__(self, cv1, cv2, m):
        super().__init__()
        self.cv1, self.cv2 = cv1, cv2
        for i, mod in enumerate(m):
            setattr(self, f"m{i}", mod)
        self.n = len(m)

    def __call__(self, x):
        a, b = mx.split(self.cv1(x), 2, axis=-1)
        y = [a, b]
        for i in range(self.n):
            y.append(getattr(self, f"m{i}")(y[-1]))
        return self.cv2(mx.concatenate(y, axis=-1))


class C3k(nn.Module):
    def __init__(self, cv1, cv2, cv3, m):
        super().__init__()
        self.cv1, self.cv2, self.cv3, self.m = cv1, cv2, cv3, m

    def __call__(self, x):
        return self.cv3(mx.concatenate([self.m(self.cv1(x)), self.cv2(x)], axis=-1))


class SPPF(nn.Module):
    def __init__(self, cv1, cv2, k, n, add):
        super().__init__()
        self.cv1, self.cv2, self.n, self.add = cv1, cv2, int(n), bool(add)
        self.pool = nn.MaxPool2d(int(k), stride=1, padding=int(k) // 2)

    def __call__(self, x):
        y = [self.cv1(x)]
        for _ in range(self.n):
            y.append(self.pool(y[-1]))
        out = self.cv2(mx.concatenate(y, axis=-1))
        return out + x if self.add else out


class Attention(nn.Module):
    def __init__(self, qkv, proj, pe, num_heads, key_dim, head_dim):
        super().__init__()
        self.qkv, self.proj, self.pe = qkv, proj, pe
        self.num_heads, self.key_dim, self.head_dim = int(num_heads), int(key_dim), int(head_dim)
        self.scale = self.key_dim ** -0.5

    def __call__(self, x):
        b, h, w, c = x.shape
        n = h * w
        qkv = mx.transpose(self.qkv(x), (0, 3, 1, 2)).reshape(
            b, self.num_heads, 2 * self.key_dim + self.head_dim, n)
        q = qkv[:, :, :self.key_dim, :] * self.scale
        k = qkv[:, :, self.key_dim:2 * self.key_dim, :]
        v = qkv[:, :, 2 * self.key_dim:, :]
        attn = mx.softmax(mx.transpose(q, (0, 1, 3, 2)) @ k, axis=-1)
        out = (v @ mx.transpose(attn, (0, 1, 3, 2))).reshape(b, c, h, w)
        x = mx.transpose(out, (0, 2, 3, 1)) + self.pe(mx.transpose(v.reshape(b, c, h, w), (0, 2, 3, 1)))
        return self.proj(x)


class PSABlock(nn.Module):
    def __init__(self, attn, ffn, add=True):
        super().__init__()
        self.attn, self.ffn, self.add = attn, ffn, bool(add)

    def __call__(self, x):
        x = x + self.attn(x) if self.add else self.attn(x)
        x = x + self.ffn(x) if self.add else self.ffn(x)
        return x


class C2PSA(nn.Module):
    def __init__(self, cv1, cv2, m):
        super().__init__()
        self.cv1, self.cv2, self.m = cv1, cv2, m

    def __call__(self, x):
        a, b = mx.split(self.cv1(x), 2, axis=-1)
        return self.cv2(mx.concatenate([a, self.m(b)], axis=-1))


class Upsample(nn.Module):
    def __init__(self, scale=2):
        super().__init__()
        self.scale = int(scale)

    def __call__(self, x):
        return mx.repeat(mx.repeat(x, self.scale, axis=1), self.scale, axis=2)


class Concat(nn.Module):
    def __call__(self, x):
        return mx.concatenate(list(x), axis=-1)


class DetectHead(nn.Module):
    """one2one branch only (inference path of the end-to-end head)."""

    def __init__(self, box_head, cls_head, strides, nc):
        super().__init__()
        for i, m in enumerate(box_head):
            setattr(self, f"box{i}", m)
        for i, m in enumerate(cls_head):
            setattr(self, f"cls{i}", m)
        self.nl = len(box_head)
        self.strides = [float(s) for s in strides]
        self.nc = int(nc)
        self._anchors = None
        self._stride_t = None

    def _make_anchors(self, feats):
        anchors, strides = [], []
        for i, f in enumerate(feats):
            _, h, w, _ = f.shape
            sx = mx.arange(w, dtype=mx.float32) + 0.5
            sy = mx.arange(h, dtype=mx.float32) + 0.5
            gx = mx.broadcast_to(sx, (h, w))
            gy = mx.broadcast_to(sy.reshape(h, 1), (h, w))
            pts = mx.stack([gx, gy], axis=-1).reshape(-1, 2)
            anchors.append(pts)
            strides.append(mx.full((h * w, 1), self.strides[i], dtype=mx.float32))
        self._anchors = mx.concatenate(anchors, axis=0)
        self._stride_t = mx.concatenate(strides, axis=0)

    def __call__(self, feats):
        if self._anchors is None:
            self._make_anchors(feats)
        boxes, scores = [], []
        for i in range(self.nl):
            b = getattr(self, f"box{i}")(feats[i])
            boxes.append(b.reshape(b.shape[0], -1, b.shape[-1]))
            s = getattr(self, f"cls{i}")(feats[i])
            scores.append(s.reshape(s.shape[0], -1, s.shape[-1]))
        boxes = mx.concatenate(boxes, axis=1)
        scores = mx.concatenate(scores, axis=1)
        lt, rb = boxes[:, :, :2], boxes[:, :, 2:]
        dbox = mx.concatenate([self._anchors - lt, self._anchors + rb], axis=-1) * self._stride_t
        return dbox, mx.sigmoid(scores)


class Yolo26Model(nn.Module):
    def __init__(self, layers):
        super().__init__()
        self.layers = layers  # list of (f, module)
        for i, (_, m) in enumerate(layers):
            setattr(self, f"l{i}", m)

    def __call__(self, x):
        y = []
        for i, (f, _) in enumerate(self.layers):
            m = getattr(self, f"l{i}")
            if f != -1:
                if isinstance(f, list):
                    x = [x if j == -1 else y[j] for j in f]
                else:
                    x = y[f]
            x = m(x)
            y.append(x)
        return x


def _build(node, weights):
    kind = node["kind"]
    if kind == "conv":
        w = weights[node["key"] + ".weight"]
        b = weights[node["key"] + ".bias"]
        return FusedConv(w, b, stride=node["stride"], groups=node["groups"],
                         padding=node["padding"], act=node["act"])
    if kind == "seq":
        return Seq([_build(c, weights) for c in node["items"]])
    if kind == "bottleneck":
        return Bottleneck(_build(node["cv1"], weights), _build(node["cv2"], weights), node["add"])
    if kind == "c3k2":
        return C3k2(_build(node["cv1"], weights), _build(node["cv2"], weights),
                    [_build(c, weights) for c in node["m"]])
    if kind == "c3k":
        return C3k(_build(node["cv1"], weights), _build(node["cv2"], weights),
                   _build(node["cv3"], weights), _build(node["m"], weights))
    if kind == "sppf":
        return SPPF(_build(node["cv1"], weights), _build(node["cv2"], weights),
                    node["k"], node["n"], node["add"])
    if kind == "attention":
        return Attention(_build(node["qkv"], weights), _build(node["proj"], weights),
                         _build(node["pe"], weights), node["num_heads"], node["key_dim"], node["head_dim"])
    if kind == "psablock":
        return PSABlock(_build(node["attn"], weights), _build(node["ffn"], weights), node["add"])
    if kind == "c2psa":
        return C2PSA(_build(node["cv1"], weights), _build(node["cv2"], weights),
                     _build(node["m"], weights))
    if kind == "upsample":
        return Upsample(node["scale"])
    if kind == "concat":
        return Concat()
    if kind == "detect":
        return DetectHead([_build(h, weights) for h in node["box_head"]],
                          [_build(h, weights) for h in node["cls_head"]],
                          node["strides"], node["nc"])
    raise ValueError(f"unknown node kind {kind!r}")


class MlxYolo26:
    def __init__(self, npz_path):
        data = np.load(npz_path)
        spec = json.loads(bytes(data["_spec"]).decode("utf-8"))
        weights = {k: data[k] for k in data.files if k != "_spec"}
        self.names = spec["names"]
        self.nc = int(spec["nc"])
        layers = [(layer["f"], _build(layer["node"], weights)) for layer in spec["layers"]]
        self.model = Yolo26Model(layers)
        mx.eval(self.model.parameters())
        # Materialize Detect anchors with one plain forward, then JIT-compile
        # the fixed-shape (640x640) forward for lower launch overhead.
        warm = mx.zeros((1, 640, 640, 3), dtype=mx.float32)
        warm_boxes, warm_scores = self.model(warm)
        mx.eval(warm_boxes, warm_scores)
        self._forward = mx.compile(self.model.__call__)

    def predict(self, image_rgb, conf=0.10, max_det=30, classes=None):
        """image_rgb: (H, W, 3) uint8 numpy RGB at model input size.
        classes: optional class indices to keep (a box keeps its best class).
        Returns (boxes_xyxy float32 (n,4), scores float32 (n,)) desc by score."""
        boxes, scores, _ = self.detect(image_rgb, conf, max_det, classes)
        return boxes, scores

    def detect(self, image_rgb, conf=0.10, max_det=30, classes=None):
        """Like predict() but also returns each box's class index (int64 (n,))."""
        x = mx.array(image_rgb).astype(mx.float32) / 255.0
        x = x[None]
        boxes, scores = self._forward(x)
        mx.eval(boxes, scores)
        sc = np.asarray(scores[0])  # (N, nc)
        bx = np.asarray(boxes[0])
        if self.nc == 1:
            vals = sc[:, 0]
            cls_idx = np.zeros(len(vals), dtype=np.int64)
        else:
            cls_idx = sc.argmax(axis=1)
            vals = sc[np.arange(len(sc)), cls_idx]
        if classes is not None:
            vals = np.where(np.isin(cls_idx, classes), vals, -1.0)
        k = min(max_det, len(vals))
        top = np.argpartition(-vals, k - 1)[:k]
        top = top[np.argsort(-vals[top])]
        keep = [i for i in top if vals[i] >= conf]
        if not keep:
            return np.empty((0, 4), np.float32), np.empty((0,), np.float32), np.empty((0,), np.int64)
        keep = np.asarray(keep)
        return bx[keep].astype(np.float32), vals[keep].astype(np.float32), cls_idx[keep].astype(np.int64)
