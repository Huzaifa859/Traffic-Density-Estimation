"""Tests for ingest/grabber.py, run as a real subprocess like the UI runs it.

The network tests use a small local MJPEG-over-HTTP server, the same
protocol as the Android IP Webcam app (http://<phone>:8080/video), so the
connect / lose / reconnect cycle is exercised without a phone.
"""
import json
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import cv2
import numpy as np

REPO = Path(__file__).resolve().parents[2]
GRABBER = REPO / "ingest" / "grabber.py"
sys.path.insert(0, str(REPO / "ingest"))
import grabber  # noqa: E402


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class MjpegServer:
    """Serves numbered JPEG frames as multipart/x-mixed-replace at /video."""

    def __init__(self, port: int):
        self.port = port
        self.httpd = None
        self.running = False

    def start(self):
        owner = self
        frame_period = 1 / 20

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
                self.end_headers()
                k = 0
                try:
                    while owner.running:
                        img = np.full((180, 320, 3), (k * 5) % 255, np.uint8)
                        ok, jpg = cv2.imencode(".jpg", img)
                        body = jpg.tobytes()
                        self.wfile.write(b"--frame\r\nContent-Type: image/jpeg\r\n"
                                         + f"Content-Length: {len(body)}\r\n\r\n".encode() + body + b"\r\n")
                        k += 1
                        time.sleep(frame_period)
                except (ConnectionError, OSError):
                    pass

        ThreadingHTTPServer.allow_reuse_address = True
        self.httpd = ThreadingHTTPServer(("127.0.0.1", self.port), Handler)
        self.httpd.daemon_threads = True
        self.running = True
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def stop(self):
        self.running = False
        if self.httpd:
            self.httpd.shutdown()
            self.httpd.server_close()
            self.httpd = None


class GrabberTestBase(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="grabber_test_"))
        self.out = self.tmp / "shared" / "live"
        self.status_path = self.tmp / "shared" / "ingest_status.json"
        self.stop_path = self.tmp / "shared" / "ingest.stop"
        self.proc = None

    def tearDown(self):
        if self.proc and self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def start(self, *args):
        self.stdout = self.tmp / "out.txt"
        self.stderr = self.tmp / "err.txt"
        with open(self.stdout, "w") as out, open(self.stderr, "w") as err:
            self.proc = subprocess.Popen(
                [sys.executable, str(GRABBER), *args, "--out", str(self.out)], stdout=out, stderr=err)

    def status(self) -> dict:
        try:
            return json.loads(self.status_path.read_text())
        except (OSError, ValueError):
            return {}

    def meta(self) -> dict:
        try:
            return json.loads((self.out / "latest.json").read_text())
        except (OSError, ValueError):
            return {}

    def wait_until(self, cond, timeout=10.0) -> bool:
        end = time.time() + timeout
        while time.time() < end:
            if cond():
                return True
            time.sleep(0.05)
        return False

    def stop_and_wait(self) -> int:
        self.stop_path.write_text("stop")
        return self.proc.wait(timeout=10)


def write_video(path, frames, size, fps):
    vw = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    for k in range(frames):
        vw.write(np.full((size[1], size[0], 3), (k * 7) % 255, np.uint8))
    vw.release()


class UnitTest(unittest.TestCase):
    def test_sanitize(self):
        msg = grabber.sanitize("open failed for rtsp://u:pw@10.0.0.5/s and http://x/y", "rtsp://u:pw@10.0.0.5/s")
        self.assertNotIn("pw", msg)
        self.assertNotIn("http://x/y", msg)

    def test_args(self):
        a = grabber.parse_args(["--type", "file", "--source", "x.mp4", "--loop"])
        self.assertEqual((a.fps, a.max_width, a.loop, a.out), (10.0, 1280, True, "shared/live"))
        with self.assertRaises(SystemExit):
            grabber.parse_args(["--type", "file", "--source", "x", "--fps", "0"])
        with self.assertRaises(SystemExit):
            grabber.parse_args(["--type", "ftp", "--source", "x"])


class FileSourceTest(GrabberTestBase):
    def test_loop_downscale_throttle_and_stop(self):
        video = self.tmp / "clip.mp4"
        write_video(video, frames=30, size=(640, 480), fps=30)
        self.start("--type", "file", "--source", str(video), "--loop", "--fps", "5", "--max-width", "320")
        self.assertTrue(self.wait_until(lambda: self.meta().get("seq", -1) >= 0))
        first = self.meta()["seq"]
        time.sleep(3)                                 # 3 s; the 1 s clip loops 3 times
        m = self.meta()
        frames = m["seq"] - first
        self.assertTrue(10 <= frames <= 17, f"about 5 fps, got {frames} frames in 3 s")
        self.assertEqual((m["width"], m["height"]), (320, 240), "downscaled to --max-width")
        img = cv2.imread(str(self.out / "latest.jpg"))
        self.assertEqual(img.shape[:2], (240, 320))
        self.assertEqual(self.status()["state"], "connected")
        self.assertGreater(self.status()["fps"], 3)
        self.assertEqual(self.stop_and_wait(), 0)
        self.assertEqual(self.status()["state"], "ended")
        self.assertFalse(self.stop_path.exists(), "stop file removed")
        self.assertFalse(list(self.out.glob("*.tmp")), "no temp files left")

    def test_without_loop_ends_by_itself(self):
        video = self.tmp / "short.mp4"
        write_video(video, frames=10, size=(160, 120), fps=20)
        self.start("--type", "file", "--source", str(video), "--fps", "50")
        self.assertEqual(self.proc.wait(timeout=10), 0)
        self.assertEqual(self.status()["state"], "ended")
        self.assertIn("End of the video", self.status()["message"])

    def test_seq_continues_after_restart(self):
        video = self.tmp / "clip.mp4"
        write_video(video, frames=20, size=(160, 120), fps=20)
        self.start("--type", "file", "--source", str(video), "--loop", "--fps", "20")
        self.assertTrue(self.wait_until(lambda: self.meta().get("seq", -1) >= 5))
        self.stop_and_wait()
        last = self.meta()["seq"]
        self.start("--type", "file", "--source", str(video), "--loop", "--fps", "20")
        self.assertTrue(self.wait_until(lambda: self.meta().get("seq", -1) > last))
        self.assertEqual(self.meta()["seq"], last + 1, "first new frame follows the old one")
        self.stop_and_wait()


class NetworkSourceTest(GrabberTestBase):
    def test_unreachable_source_reconnects_and_hides_credentials(self):
        url = f"http://admin:s3cret@127.0.0.1:{free_port()}/video"
        self.start("--type", "ipcam", "--source", url)
        self.assertTrue(self.wait_until(lambda: self.status().get("state") == "reconnecting", 15))
        status_text = self.status_path.read_text()
        self.assertNotIn("s3cret", status_text)
        self.assertNotIn("127.0.0.1", status_text)
        self.assertEqual(self.stop_and_wait(), 0)
        logs = self.stdout.read_text() + self.stderr.read_text()
        self.assertNotIn("s3cret", logs)

    def test_ipcam_connect_lose_and_recover(self):
        port = free_port()
        server = MjpegServer(port)
        server.start()
        try:
            self.start("--type", "ipcam", "--source", f"http://127.0.0.1:{port}/video", "--fps", "10")
            self.assertTrue(self.wait_until(lambda: self.meta().get("seq", -1) >= 3, 20), "frames arrive")
            self.assertEqual(self.status()["state"], "connected")
            self.assertEqual((self.meta()["width"], self.meta()["height"]), (320, 180))

            server.stop()                                       # "unplug" the camera
            self.assertTrue(self.wait_until(lambda: self.status().get("state") == "reconnecting", 20),
                            "loss detected")
            seq_at_loss = self.meta()["seq"]

            server = MjpegServer(port)                          # camera comes back
            server.start()
            self.assertTrue(self.wait_until(lambda: self.status().get("state") == "connected"
                                            and self.meta().get("seq", -1) > seq_at_loss + 3, 30),
                            "reconnected and frames flow again")
            self.assertEqual(self.stop_and_wait(), 0)
        finally:
            server.stop()


if __name__ == "__main__":
    unittest.main()
