"""Smoke tests: the pages render without exceptions (Streamlit AppTest)."""
import json
import unittest

import cv2
import numpy as np
from streamlit.testing.v1 import AppTest

from frontend.tests import FRONTEND, TEST_ROOT
from lib import config as C
from lib import io

SETUP = str(FRONTEND / "pages" / "1_Setup.py")
MONITOR = str(FRONTEND / "pages" / "2_Live_Monitor.py")


def write_video(path, frames=5):
    vw = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), 10, (160, 120))
    for k in range(frames):
        vw.write(np.full((120, 160, 3), 40 * k, np.uint8))
    vw.release()


class SetupPageTest(unittest.TestCase):
    def setUp(self):
        write_video(TEST_ROOT / "data" / "videos" / "test_clip.mp4")
        cfg = C.defaults()
        cfg["source"]["path"] = "data/videos/test_clip.mp4"
        C.save(cfg)

    def tearDown(self):
        io.CONFIG_PATH.unlink(missing_ok=True)

    def test_renders_with_saved_config(self):
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        self.assertFalse(at.exception, at.exception)
        self.assertIn("data/videos/test_clip.mp4", at.selectbox[1].options)
        self.assertEqual(at.selectbox[1].value, "data/videos/test_clip.mp4")
        self.assertEqual(len(at.session_state["roi_pts"]), 4, "ROI loaded from config")
        save = [b for b in at.button if b.label == "Save"][0]
        self.assertTrue(save.disabled, "nothing to save yet")

    def test_clear_roi_blocks_saving(self):
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        [b for b in at.button if b.label == "Clear"][0].click().run()
        self.assertFalse(at.exception)
        self.assertEqual(at.session_state["roi_pts"], [])
        self.assertTrue(any("at least 3" in e.value for e in at.error))

    def test_parameter_change_can_be_saved(self):
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        at.slider(key="param_density_low_max").set_value(12.0).run()
        save = [b for b in at.button if b.label == "Save"][0]
        self.assertFalse(save.disabled)
        save.click().run()
        self.assertFalse(at.exception, at.exception)
        saved = json.loads(io.CONFIG_PATH.read_text(encoding="utf-8"))
        self.assertEqual(saved["density"]["low_max"], 12.0)

    def test_discard_changes(self):
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        at.slider(key="param_density_low_max").set_value(12.0).run()
        [b for b in at.button if b.label == "Clear"][0].click().run()
        discard = [b for b in at.button if b.label == "Discard changes"][0]
        self.assertFalse(discard.disabled)
        discard.click().run()
        self.assertFalse(at.exception, at.exception)
        self.assertEqual(at.slider(key="param_density_low_max").value, 15.0)
        self.assertEqual(len(at.session_state["roi_pts"]), 4, "ROI back to the saved one")
        self.assertTrue([b for b in at.button if b.label == "Save"][0].disabled)

    def test_live_source_inputs(self):
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        at.selectbox[0].set_value("Phone IP camera (IP Webcam app)").run()
        self.assertFalse(at.exception, at.exception)
        url = at.text_input[0]
        self.assertEqual(url.label, "Stream URL")
        url.set_value("ftp://192.168.1.20/video").run()
        self.assertTrue(any("should start with http" in e.value for e in at.error))
        url.set_value("http://192.168.1.20:8080/video").run()
        self.assertFalse(any("should start with" in e.value for e in at.error))
        self.assertTrue(any("Grab a snapshot" in i.value for i in at.info))

        at.selectbox[0].set_value("Webcam").run()
        self.assertFalse(at.exception)
        self.assertEqual(at.number_input[0].label, "Webcam index")

    def test_live_config_round_trip(self):
        cfg = C.defaults()
        cfg["source"] = {"mode": "live", "path": "rtsp://admin:pw@10.0.0.5/s1", "loop": False}
        C.save(cfg)
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        self.assertFalse(at.exception, at.exception)
        self.assertEqual(at.selectbox[0].value, "RTSP stream", "type inferred from the saved URL")
        self.assertEqual(at.text_input[0].value, "rtsp://admin:pw@10.0.0.5/s1")


class MonitorPageTest(unittest.TestCase):
    def setUp(self):
        for name in io.RUN_FILES:
            (io.SHARED / name).unlink(missing_ok=True)

    def test_idle_without_outputs(self):
        at = AppTest.from_file(MONITOR, default_timeout=30).run()
        self.assertFalse(at.exception, at.exception)
        start = [b for b in at.button if b.label == "Start"][0]
        self.assertFalse(start.disabled)
        self.assertTrue([b for b in at.button if b.label == "Stop"][0].disabled)
        self.assertTrue(any("Start" in i.value for i in at.info))

    def test_shows_last_run_outputs(self):
        status = {"run_id": "r1", "state": "stopped", "frame_idx": 321, "timestamp": "2026-11-28T10:00:00",
                  "fps": 0, "occupancy_raw": 22.5, "occupancy_smooth": 21.0, "label": "MEDIUM",
                  "blob_count": 4, "bg_age_s": 60, "progress": 1, "message": ""}
        io.STATUS_PATH.write_text(json.dumps(status), encoding="utf-8")
        ok, jpg = cv2.imencode(".jpg", np.zeros((90, 160, 3), np.uint8))
        for name in io.IMAGE_NAMES:
            (io.SHARED / name).write_bytes(jpg.tobytes())
        rows = ["timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps"]
        rows += [f"2026-11-28T10:00:{i:02d},{i},{i}.0,{i}.0,LOW,1,8.0" for i in range(20)]
        io.HISTORY_PATH.write_text("\n".join(rows) + "\n", encoding="utf-8")

        at = AppTest.from_file(MONITOR, default_timeout=30).run()
        self.assertFalse(at.exception, at.exception)
        metrics = {m.label: m.value for m in at.metric}
        self.assertEqual(metrics["Occupancy"], "22.5%")
        self.assertEqual(metrics["Smoothed"], "21.0%")
        self.assertEqual(metrics["Frame"], "321")
        self.assertEqual(metrics["Blobs"], "4")
        self.assertTrue(any("MEDIUM" in m.value for m in at.markdown), "label badge")

    def test_start_refuses_missing_video_without_launching_matlab(self):
        cfg = C.defaults()
        cfg["source"]["path"] = "data/videos/gone.mp4"
        C.save(cfg)
        try:
            at = AppTest.from_file(MONITOR, default_timeout=30).run()
            [b for b in at.button if b.label == "Start"][0].click().run()
            self.assertFalse(at.exception, at.exception)
            self.assertTrue(any("Video file not found" in e.value for e in at.error))
            self.assertFalse([b for b in at.button if b.label == "Start"][0].disabled, "nothing started")
        finally:
            io.CONFIG_PATH.unlink(missing_ok=True)

    def test_exit_code_text(self):
        from lib.ui import exit_text
        self.assertEqual(exit_text(4294967295), "-1, it was killed or crashed")
        self.assertEqual(exit_text(1), "1")
        self.assertEqual(exit_text(None), "unknown")

    def test_leftover_active_status_is_not_shown_as_live(self):
        # A status.json left by a run that was killed, seen by a fresh server.
        status = {"run_id": "old", "state": "bootstrapping", "progress": 0.4,
                  "timestamp": "2026-11-28T10:00:00", "message": ""}
        io.STATUS_PATH.write_text(json.dumps(status), encoding="utf-8")
        at = AppTest.from_file(MONITOR, default_timeout=30).run()
        self.assertFalse(at.exception, at.exception)
        self.assertEqual(len(at.get("progress")), 0, "no live progress bar")
        self.assertTrue(any("did not finish cleanly" in c.value for c in at.caption))
        self.assertFalse(any("not responding" in w.value for w in at.warning))

    def test_error_state_is_shown(self):
        status = {"run_id": "r1", "state": "error", "message": "Video file not found: x.mp4",
                  "timestamp": "2026-11-28T10:00:00"}
        io.STATUS_PATH.write_text(json.dumps(status), encoding="utf-8")
        at = AppTest.from_file(MONITOR, default_timeout=30).run()
        self.assertFalse(at.exception)
        self.assertTrue(any("Video file not found" in e.value for e in at.error))


if __name__ == "__main__":
    unittest.main()
