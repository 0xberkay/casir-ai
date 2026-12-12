#!/usr/bin/env python3
"""Local MLX YOLO26 inference worker started and stopped by the Godot survey.

Same HTTP contract as serve_mushroom_yolo.py (POST /detect with a 640x640
JPEG, JSON detections back), but inference runs on Apple MLX/Metal instead
of PyTorch CPU. Weights are the .npz produced by convert_yolo26_mlx.py.

Each detection carries its YOLO class ("cls", "class_name": mushroom = çaşır, other_mushroom).
With --species, boxes that are large enough in the frame (the drone is close) are also cropped
and classified by the close-range species model ("species", "species_score").
"""
import argparse
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))


def publish(path, payload):
    partial = path.with_suffix(".part")
    partial.write_text(json.dumps(payload))
    partial.replace(path)


def parent_alive(pid):
    if pid == 0:
        return True  # --parent 0: standalone mode (phone server), never self-exit
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True  # exists, owned by another user
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--weights", type=Path, required=True)
    parser.add_argument("--ready", type=Path, required=True)
    parser.add_argument("--parent", type=int, required=True)
    parser.add_argument("--species", type=Path, default=None, help="species_mlx classifier weights")
    parser.add_argument("--host", default="127.0.0.1", help="bind host (phone mode: keep 127.0.0.1 + adb reverse)")
    parser.add_argument("--port", type=int, default=0, help="bind port; 0 = ephemeral (Godot mode)")
    args = parser.parse_args()
    # Load before publishing readiness. A survey stays on the ground until ready.
    try:
        import numpy as np
        from PIL import Image, ImageFile

        from mlx_yolo26 import MlxYolo26

        ImageFile.LOAD_TRUNCATED_IMAGES = False
        detector = MlxYolo26(args.weights)
        # 1-class (mushroom) or 2-class (mushroom, other_mushroom) models; only çaşır (0) is served
        names = list(detector.names.values())
        if names not in (["mushroom"], ["mushroom", "other_mushroom"]):
            raise ValueError("Expected a YOLO model trained for the mushroom class")
        detector.predict(np.zeros((640, 640, 3), dtype=np.uint8), conf=0.10, max_det=30)
        classifier = None
        if args.species is not None and args.species.is_file():
            from species_mlx import Classifier

            classifier = Classifier(args.species)
            classifier.classify(Image.new("RGB", (640, 640)), [[300, 300, 340, 340]])
    except Exception as error:
        publish(args.ready, {"error": f"{type(error).__name__}: {error}"})
        return 1

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            if self.path != "/detect":
                self.send_error(404)
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self.send_error(400)
                return
            if not 0 < length <= 2_000_000:
                self.send_error(413)
                return
            self.connection.settimeout(5.0)
            try:
                import io

                frame = Image.open(io.BytesIO(self.rfile.read(length))).convert("RGB")
                if frame.size != (640, 640):
                    self.send_error(400, "Expected a 640x640 JPEG")
                    return
                arr = np.asarray(frame)
                t0 = time.perf_counter()
                boxes, scores, classes = detector.detect(arr, conf=0.10, max_det=30)
                detections = [{"bbox": [float(v) for v in box], "score": float(score), "cls": int(c),
                               "class_name": names[int(c)]}
                              for box, score, c in zip(boxes.tolist(), scores.tolist(), classes.tolist())]
                if classifier is not None:
                    close = [d for d in detections
                             if min(d["bbox"][2] - d["bbox"][0], d["bbox"][3] - d["bbox"][1]) >= classifier.min_px]
                    for d, (species, prob) in zip(close, classifier.classify(frame, [d["bbox"] for d in close])):
                        d["species"] = species
                        d["species_score"] = prob
                inference_ms = (time.perf_counter() - t0) * 1000.0
                payload = json.dumps({"detections": detections,
                                      "inference_ms": inference_ms}).encode()
            except Exception as error:
                self.send_error(500, f"Inference error: {type(error).__name__}")
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, _format, *_args):
            pass

    with HTTPServer((args.host, args.port), Handler) as server:
        server.timeout = 1.0
        publish(args.ready, {"port": server.server_port, "backend": "mlx", "names": names,
                             "species": classifier.classes if classifier is not None else []})
        while parent_alive(args.parent):
            server.handle_request()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
