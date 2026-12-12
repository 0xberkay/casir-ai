#!/usr/bin/env python3
"""Local YOLO inference worker started and stopped by the Godot survey."""
import argparse
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def publish(path, payload):
    partial = path.with_suffix(".part")
    partial.write_text(json.dumps(payload))
    partial.replace(path)


def parent_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--weights", type=Path, required=True)
    parser.add_argument("--ready", type=Path, required=True)
    parser.add_argument("--parent", type=int, required=True)
    args = parser.parse_args()
    # Load before publishing readiness. A survey stays on the ground until ready.
    try:
        from ultralytics import YOLO
        import cv2
        import numpy as np
        import torch

        torch.set_num_threads(4)
        model = YOLO(str(args.weights))
        # 1-class (mushroom) or 2-class (mushroom, other_mushroom) models; only çaşır (0) is served
        names = list(model.names.values())
        if names not in (["mushroom"], ["mushroom", "other_mushroom"]):
            raise ValueError("Expected a YOLO model trained for the mushroom class")
        model.predict(np.zeros((640, 640, 3), dtype=np.uint8),
                      device="cpu", imgsz=640, verbose=False)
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
                frame = cv2.imdecode(np.frombuffer(self.rfile.read(length), dtype=np.uint8), cv2.IMREAD_COLOR)
                if frame is None or frame.shape[:2] != (640, 640):
                    self.send_error(400, "Expected a 640x640 JPEG")
                    return
                prediction = model.predict(frame, device="cpu", imgsz=640, conf=0.10,
                                           iou=0.5, max_det=30, verbose=False)[0]
                detections = [{"bbox": box, "score": float(score), "cls": int(c), "class_name": names[int(c)]}
                              for box, score, c in zip(prediction.boxes.xyxy.tolist(), prediction.boxes.conf.tolist(),
                                                       prediction.boxes.cls.tolist())]
                payload = json.dumps({"detections": detections,
                                      "inference_ms": prediction.speed["inference"]}).encode()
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

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        server.timeout = 1.0
        publish(args.ready, {"port": server.server_port})
        while parent_alive(args.parent):
            server.handle_request()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
