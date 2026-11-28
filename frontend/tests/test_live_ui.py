"""Live-source support in the frontend: type inference, URL masking, archive
redaction and the grabber process (run for real on a synthetic video)."""
import json
import time
import unittest

import cv2
import numpy as np

from frontend.tests import TEST_ROOT
from lib import io, process


def write_video(path, frames=40, size=(320, 240)):
    vw = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), 20, size)
    for k in range(frames):
        vw.write(np.full((size[1], size[0], 3), (k * 6) % 255, np.uint8))
    vw.release()


class GrabberTypeTest(unittest.TestCase):
    def test_inference(self):
        video = TEST_ROOT / "data" / "videos" / "infer.mp4"
        video.write_bytes(b"x")
        cases = {
            "rtsp://user:pw@10.0.0.5:554/s1": "rtsp",
            "http://192.168.1.20:8080/video": "ipcam",
            "https://cam.example.org/live/index.m3u8?token=1": "hls",
            "https://www.youtube.com/watch?v=abc": "youtube",
            "https://youtu.be/abc": "youtube",
            "0": "webcam",
            "2": "webcam",
            "data/videos/infer.mp4": "file",
            str(video): "file",
        }
        for source, expected in cases.items():
            self.assertEqual(process.grabber_type(source), expected, source)
        with self.assertRaises(ValueError):
            process.grabber_type("not a source")


class MaskUrlTest(unittest.TestCase):
    def test_mask(self):
        self.assertEqual(io.mask_url("rtsp://admin:s3cret@10.0.0.5:554/s1"), "rtsp://admin:***@10.0.0.5:554/s1")
        self.assertEqual(io.mask_url("see rtsp://admin@cam/x now"), "see rtsp://admin:***@cam/x now")
        self.assertEqual(io.mask_url("http://192.168.1.20:8080/video"), "http://192.168.1.20:8080/video")
        self.assertNotIn("s3cret", io.mask_url("error opening rtsp://u:s3cret@h/p: timeout"))


class ArchiveRedactionTest(unittest.TestCase):
    def setUp(self):
        self.shared = TEST_ROOT / "shared_redact"
        self.shared.mkdir(exist_ok=True)

    def test_live_url_password_not_archived(self):
        cfg = {"source": {"mode": "live", "path": "rtsp://admin:s3cret@10.0.0.5/s1", "loop": False}}
        (self.shared / "config.json").write_text(json.dumps(cfg), encoding="utf-8")
        (self.shared / "status.json").write_text(json.dumps({"run_id": "live_run"}), encoding="utf-8")
        dest = io.archive_outputs(self.shared)
        archived = (dest / "config.json").read_text(encoding="utf-8")
        self.assertNotIn("s3cret", archived)
        self.assertIn("admin:***@10.0.0.5", archived)
        self.assertIn("s3cret", (self.shared / "config.json").read_text(encoding="utf-8"),
                      "the live config itself is unchanged")


class GrabberProcessTest(unittest.TestCase):
    """ProcessManager driving the real ingest/grabber.py on a looping video file."""

    @classmethod
    def setUpClass(cls):
        cls.video = TEST_ROOT / "data" / "videos" / "live_sim.mp4"
        write_video(cls.video)

    def setUp(self):
        self.pm = process.ProcessManager()

    def tearDown(self):
        self.pm.stop_grabber()

    def test_start_wait_stop(self):
        old = io.LIVE_DIR / "latest.json"
        old.parent.mkdir(parents=True, exist_ok=True)
        old.write_text('{"seq": 99}', encoding="utf-8")
        self.pm.start_grabber("data/videos/live_sim.mp4", loop=True)
        self.assertFalse(old.exists() and json.loads(old.read_text())["seq"] == 99,
                         "stale frames are removed before starting")
        self.assertTrue(self.pm.wait_for_frame(10))
        self.assertTrue(self.pm.grabber_running())
        time.sleep(1.5)
        meta = io.read_json(io.LIVE_DIR / "latest.json")
        self.assertGreater(meta["seq"], 3, "frames keep coming")
        self.assertEqual((meta["width"], meta["height"]), (320, 240))
        ingest = io.read_json(io.INGEST_STATUS_PATH)
        self.assertEqual(ingest["state"], "connected")
        self.assertEqual(self.pm.stop_grabber(), "clean")
        self.assertFalse(self.pm.grabber_running())
        self.assertEqual(io.read_json(io.INGEST_STATUS_PATH)["state"], "ended")
        self.assertFalse(io.INGEST_STOP_PATH.exists())

    def test_snapshot_runs_grabber_briefly(self):
        data, problem = self.pm.snapshot("data/videos/live_sim.mp4")
        self.assertEqual(problem, "")
        img = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
        self.assertEqual(img.shape[:2], (240, 320))
        self.assertFalse(self.pm.grabber_running(), "snapshot leaves no grabber running")

    def test_unreachable_source_reports_without_password(self):
        with unittest.mock.patch.object(process, "SNAPSHOT_TIMEOUT_S", 3):
            data, problem = self.pm.snapshot("http://user:s3cret@127.0.0.1:9/video")
        self.assertIsNone(data)
        self.assertNotIn("s3cret", problem)
        self.assertFalse(self.pm.grabber_running())

    def test_unknown_source_is_rejected(self):
        with self.assertRaises(ValueError):
            self.pm.start_grabber("nonsense")


import unittest.mock  # noqa: E402  (used above via unittest.mock.patch)

if __name__ == "__main__":
    unittest.main()
