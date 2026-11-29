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
ANALYSIS = str(FRONTEND / "pages" / "3_Analysis.py")
EVALUATION = str(FRONTEND / "pages" / "4_Evaluation.py")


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

    def test_reloads_when_config_changed_elsewhere(self):
        at = AppTest.from_file(SETUP, default_timeout=30).run()
        self.assertEqual(at.slider(key="param_density_low_max").value, 15.0)
        changed = C.load()[0]
        changed["density"]["low_max"] = 6.0
        C.save(changed)                                  # e.g. the Live Monitor's video picker
        at.run()
        self.assertFalse(at.exception, at.exception)
        self.assertEqual(at.slider(key="param_density_low_max").value, 6.0, "fresh value, not the stale one")
        self.assertTrue(any("changed elsewhere" in i.value for i in at.info))
        self.assertTrue([b for b in at.button if b.label == "Save"][0].disabled, "nothing stale to save back")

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

    def paused_run(self, overlay=False):
        """A file run paused at 2:05 of a 34:08 video, with the backend 'running'."""
        cfg = C.defaults()
        cfg["source"] = {"mode": "file", "path": "data/videos/play.mp4", "loop": True}
        C.save(cfg)
        status = {"run_id": "r2", "state": "paused", "frame_idx": 50,
                  "timestamp": __import__("datetime").datetime.now().isoformat(timespec="seconds"),
                  "fps": 0, "occupancy_raw": 12.0, "occupancy_smooth": 11.0, "label": "LOW",
                  "blob_count": 3, "bg_age_s": 30, "progress": 1, "message": "",
                  "video_t": 125.0, "video_duration": 2048.0, "overlay": overlay}
        io.STATUS_PATH.write_text(json.dumps(status), encoding="utf-8")
        ok, jpg = cv2.imencode(".jpg", np.zeros((90, 160, 3), np.uint8))
        for name in io.IMAGE_NAMES:
            (io.SHARED / name).write_bytes(jpg.tobytes())
        io.COMMAND_PATH.unlink(missing_ok=True)

    def test_playback_controls_when_paused(self):
        from unittest import mock
        from lib import process
        self.paused_run(overlay=False)
        try:
            with mock.patch.object(process.ProcessManager, "is_running", return_value=True):
                at = AppTest.from_file(MONITOR, default_timeout=30).run()
                self.assertFalse(at.exception, at.exception)
                self.assertTrue(any("Paused at 2:05" in i.value for i in at.info))
                labels = [b.label for b in at.button]
                self.assertIn("Resume", labels)
                self.assertIn("-10 s", labels)
                self.assertIn("+10 s", labels)
                self.assertTrue(any(i.proto.imgs[0].caption == "Original frame" for i in at.get("image")),
                                "overlay off: the large panel is the original frame")
                self.assertIn("Show detections", labels, "overlay off: the button offers to show them")
                self.assertEqual(at.select_slider(key="jump_to").options[-1], "34:05")

                [b for b in at.button if b.label == "+10 s"][0].click().run()
                self.assertEqual(io.COMMAND_PATH.read_text(), "seek 135.00")
                [b for b in at.button if b.label == "-10 s"][0].click().run()
                self.assertEqual(io.COMMAND_PATH.read_text(), "seek 125.00",
                                 "based on the pending +10 jump, not the stale status")
                [b for b in at.button if b.label == "Resume"][0].click().run()
                self.assertEqual(io.COMMAND_PATH.read_text(), "resume")
                [b for b in at.button if b.label == "Show detections"][0].click().run()
                self.assertEqual(io.COMMAND_PATH.read_text(), "overlay on")
                at.select_slider(key="jump_to").set_value(600).run()               # shown as 10:00
                self.assertEqual(io.COMMAND_PATH.read_text(), "seek 600.00")
                self.assertFalse(at.exception, at.exception)
        finally:
            io.CONFIG_PATH.unlink(missing_ok=True)
            io.COMMAND_PATH.unlink(missing_ok=True)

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

    def test_video_picker_switches_source_and_roi(self):
        videos = TEST_ROOT / "data" / "videos"
        write_video(videos / "first.mp4")
        write_video(videos / "second clip.mp4")
        C.ROI_PRESETS_PATH.unlink(missing_ok=True); C.VIDEO_SETTINGS_PATH.unlink(missing_ok=True)
        cfg = C.defaults()
        cfg["source"]["path"] = "data/videos/first.mp4"
        C.save(cfg, remember=True)
        C.remember_roi("data/videos/second clip.mp4", {"x": [0.1, 0.9, 0.5], "y": [0.2, 0.2, 0.9]})
        try:
            at = AppTest.from_file(MONITOR, default_timeout=30).run()
            picker = [s for s in at.selectbox if s.label == "Video"][0]
            self.assertEqual(picker.value, "data/videos/first.mp4")
            picker.set_value("data/videos/second clip.mp4").run()
            self.assertFalse(at.exception, at.exception)
            saved = json.loads(io.CONFIG_PATH.read_text(encoding="utf-8"))
            self.assertEqual(saved["source"]["path"], "data/videos/second clip.mp4")
            self.assertEqual(saved["roi"]["x"], [0.1, 0.9, 0.5], "that video's own road area")
            self.assertFalse(any("No road area" in w.value for w in at.warning))
        finally:
            io.CONFIG_PATH.unlink(missing_ok=True)
            C.ROI_PRESETS_PATH.unlink(missing_ok=True); C.VIDEO_SETTINGS_PATH.unlink(missing_ok=True)

    def test_video_without_road_area_warns(self):
        videos = TEST_ROOT / "data" / "videos"
        write_video(videos / "first.mp4")
        write_video(videos / "unseen.mp4")
        C.ROI_PRESETS_PATH.unlink(missing_ok=True); C.VIDEO_SETTINGS_PATH.unlink(missing_ok=True)
        cfg = C.defaults()
        cfg["source"]["path"] = "data/videos/first.mp4"
        C.save(cfg, remember=True)
        try:
            at = AppTest.from_file(MONITOR, default_timeout=30).run()
            [s for s in at.selectbox if s.label == "Video"][0].set_value("data/videos/unseen.mp4").run()
            self.assertFalse(at.exception, at.exception)
            self.assertTrue(any("No road area has been saved for unseen.mp4" in w.value for w in at.warning))
        finally:
            io.CONFIG_PATH.unlink(missing_ok=True)
            C.ROI_PRESETS_PATH.unlink(missing_ok=True); C.VIDEO_SETTINGS_PATH.unlink(missing_ok=True)

    def test_error_state_is_shown(self):
        status = {"run_id": "r1", "state": "error", "message": "Video file not found: x.mp4",
                  "timestamp": "2026-11-28T10:00:00"}
        io.STATUS_PATH.write_text(json.dumps(status), encoding="utf-8")
        at = AppTest.from_file(MONITOR, default_timeout=30).run()
        self.assertFalse(at.exception)
        self.assertTrue(any("Video file not found" in e.value for e in at.error))


class AnalysisEvaluationPagesTest(unittest.TestCase):
    """Analysis and Evaluation pages on an archived live run and an offline evaluation."""

    def setUp(self):
        import shutil
        shutil.rmtree(io.RUNS, ignore_errors=True)
        for name in io.RUN_FILES:
            (io.SHARED / name).unlink(missing_ok=True)
        cfg = C.defaults()
        # live run archive: history + config (masked URL)
        live = io.RUNS / "20261128_100000"
        live.mkdir(parents=True)
        rows = ["timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps"]
        rows += [f"2026-11-28T10:00:{i:02d},{i},{v},{v},{lab},1,8.0"
                 for i, (v, lab) in enumerate([(5, "LOW")] * 6 + [(20, "MEDIUM")] * 3 + [(40, "HIGH")])]
        (live / "history.csv").write_text("\n".join(rows) + "\n", encoding="utf-8")
        live_cfg = json.loads(json.dumps(cfg))
        live_cfg["source"] = {"mode": "live", "path": "rtsp://admin:***@10.0.0.5/s1", "loop": False}
        (live / "config.json").write_text(json.dumps(live_cfg), encoding="utf-8")
        # offline evaluation of "evalclip": 20 s, LOW / MEDIUM / HIGH blocks
        ev = io.RUNS / "eval_evalclip_20261128_110000"
        ev.mkdir(parents=True)
        occ = [5] * 10 + [20] * 5 + [40] * 5
        labs = ["LOW"] * 10 + ["MEDIUM"] * 5 + ["HIGH"] * 5
        (ev / "eval.csv").write_text("t_s,occupancy_smooth,label\n" + "".join(
            f"{t},{o},{l}\n" for t, (o, l) in enumerate(zip(occ, labs))), encoding="utf-8")
        ev_cfg = json.loads(json.dumps(cfg))
        ev_cfg["source"] = {"mode": "file", "path": "data/videos/evalclip.mp4", "loop": False}
        (ev / "config.json").write_text(json.dumps(ev_cfg), encoding="utf-8")
        import os, time
        os.utime(ev / "eval.csv", (time.time() + 5, time.time() + 5))     # newest
        gt_dir = TEST_ROOT / "data" / "groundtruth"
        gt_dir.mkdir(parents=True, exist_ok=True)
        # 4 windows: LOW LOW MEDIUM HIGH (all correct) -> 100%
        (gt_dir / "evalclip.csv").write_text("start_s,end_s,label\n0,5,LOW\n5,10,LOW\n10,15,MEDIUM\n15,20,HIGH\n",
                                             encoding="utf-8")

    def test_analysis_shows_summary(self):
        at = AppTest.from_file(ANALYSIS, default_timeout=30).run()
        self.assertFalse(at.exception, at.exception)
        metrics = {m.label: m.value for m in at.metric}
        self.assertEqual(metrics["Duration"], "0:19", "newest run (the evaluation) selected")
        self.assertEqual(metrics["Time LOW"], "50%")
        at.selectbox[0].set_value(at.selectbox[0].options and
                                  [o for o in at.selectbox[0].options if "20261128_100000" in o][0]).run()
        self.assertFalse(at.exception, at.exception)
        metrics = {m.label: m.value for m in at.metric}
        self.assertEqual(metrics["Peak occupancy"], "40.0%")
        self.assertEqual(metrics["Time MEDIUM"], "30%")
        self.assertTrue(any("***" in c.value for c in at.caption), "stream password stays masked")
        self.assertEqual(len(at.get("download_button")), 1)

    def test_evaluation_scores_and_sweep(self):
        at = AppTest.from_file(EVALUATION, default_timeout=60).run()
        self.assertFalse(at.exception, at.exception)
        at.radio(key="eval_source").set_value("Use an existing result").run()
        self.assertFalse(at.exception, at.exception)
        metrics = {m.label: m.value for m in at.metric}
        self.assertEqual(metrics["Accuracy"], "100.0%")
        self.assertEqual(metrics["Windows evaluated"], "4")
        self.assertEqual(metrics["Best accuracy"], "100.0%")
        self.assertIn("Current thresholds (plain)", metrics)
        self.assertGreaterEqual(len(at.dataframe), 2, "per-class table and sweep table")

    def test_ablation_tab_table(self):
        abl = io.RUNS / "ablation_evalclip_20261129_120000"
        variants = [("full", "All stages as configured"), ("no_shadow", "No shadow suppression")]
        for name, _ in variants:
            (abl / name).mkdir(parents=True)
        occ = [5] * 10 + [20] * 5 + [40] * 5
        labs = ["LOW"] * 10 + ["MEDIUM"] * 5 + ["HIGH"] * 5
        (abl / "full" / "eval.csv").write_text("t_s,occupancy_smooth,label\n" + "".join(
            f"{t},{o},{l}\n" for t, (o, l) in enumerate(zip(occ, labs))), encoding="utf-8")
        (abl / "no_shadow" / "eval.csv").write_text("t_s,occupancy_smooth,label\n" + "".join(
            f"{t},20,MEDIUM\n" for t in range(20)), encoding="utf-8")
        (abl / "config.json").write_text(json.dumps(C.defaults()), encoding="utf-8")
        (abl / "ablation.json").write_text(json.dumps({"video": "data/videos/evalclip.mp4", "variants": [
            {"name": n, "description": d} for n, d in variants]}), encoding="utf-8")
        (abl / "progress.json").write_text('{"done": 2, "total": 2, "current": ""}', encoding="utf-8")
        at = AppTest.from_file(EVALUATION, default_timeout=60).run()
        self.assertFalse(at.exception, at.exception)
        self.assertEqual(at.selectbox(key="abl_gt").value.name, "evalclip.csv", "labels matched by clip name")
        table = at.tabs[1].dataframe[0].value                  # the Ablation tab
        self.assertEqual(list(table["variant"]), ["All stages as configured", "No shadow suppression"])
        self.assertEqual(list(table["accuracy (%)"]), [100.0, 25.0])
        at.selectbox(key="abl_gt").select_index(0).run()        # "None"
        self.assertFalse(at.exception, at.exception)
        self.assertNotIn("accuracy (%)", at.tabs[1].dataframe[0].value.columns)

    def test_evaluation_rejects_bad_labels(self):
        (TEST_ROOT / "data" / "groundtruth" / "evalclip.csv").write_text("start_s,end_s,label\n0,5,JAM\n",
                                                                         encoding="utf-8")
        at = AppTest.from_file(EVALUATION, default_timeout=60).run()
        at.radio(key="eval_source").set_value("Use an existing result").run()
        self.assertFalse(at.exception, at.exception)
        self.assertTrue(any("Unknown label" in e.value for e in at.error))

if __name__ == "__main__":
    unittest.main()
