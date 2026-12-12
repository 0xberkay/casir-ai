#!/usr/bin/env python3
"""Serve the MLX çaşır mask through the survey's local inference transport."""
import argparse
from base64 import b64encode
from http.server import BaseHTTPRequestHandler, HTTPServer
from io import BytesIO
import json
from pathlib import Path
from time import perf_counter

from serve_mushroom_mlx import parent_alive, publish


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--weights", type=Path, required=True)
    parser.add_argument("--ready", type=Path, required=True)
    parser.add_argument("--parent", type=int, required=True)
    args = parser.parse_args()
    try:
        from PIL import Image

        from casir_mlx import Detector

        detector = Detector(args.weights)
        detector.mask(Image.new("RGB", (1024, 1024)))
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
                if not 0 < length <= 2_000_000:
                    self.send_error(413)
                    return
                self.connection.settimeout(5.0)
                with Image.open(BytesIO(self.rfile.read(length))) as frame:
                    if frame.size != (1024, 1024):
                        self.send_error(400, "Expected a 1024x1024 frame")
                        return
                    started = perf_counter()
                    mask = detector.mask(frame)
                    elapsed = (perf_counter() - started) * 1000.0
                png = BytesIO()
                mask.save(png, format="PNG")
                payload = json.dumps({
                    "detections": [{"mask_png": b64encode(png.getvalue()).decode("ascii")}],
                    "inference_ms": elapsed,
                }).encode()
            except (ValueError, OSError, RuntimeError) as error:
                self.send_error(500, type(error).__name__)
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, *_args):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        server.timeout = 1.0
        publish(args.ready, {"port": server.server_port, "backend": "casir-mlx"})
        while parent_alive(args.parent):
            server.handle_request()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
