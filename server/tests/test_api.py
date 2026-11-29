"""API tests with FastAPI's TestClient on a temporary project root (no MATLAB)."""
import json
import os
import shutil
import time
import unittest
from unittest import mock

import cv2
import numpy as np

from server.tests import TEST_ROOT
from server.core import C, io, manager, process
from fastapi.testclient import TestClient
from server.app import app

VIDEO = "data/videos/road.mp4"


def write_video(path, frames=20, size=(160, 120)):
    vw = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), 10, size)
    for k in range(frames):
        vw.write(np.full((size[1], size[0], 3), 10 * k % 255, np.uint8))
    vw.release()


def jpg() -> bytes:
    return cv2.imencode(".jpg", np.zeros((90, 160, 3), np.uint8))[1].tobytes()


class ApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        write_video(TEST_ROOT / VIDEO)
        cls.client = TestClient(app)
        cls.client.__enter__()

    @classmethod
    def tearDownClass(cls):
        cls.client.__exit__(None, None, None)

    def setUp(self):
        for name in io.RUN_FILES + ("command.txt",):
            (io.SHARED / name).unlink(missing_ok=True)
        for p in (C.VIDEO_SETTINGS_PATH, C.ROI_PRESETS_PATH):
            p.unlink(missing_ok=True)
        shutil.rmtree(io.RUNS, ignore_errors=True)
        io.RUNS.mkdir(parents=True)

    def save_config(self, **source):
        cfg = C.defaults()
        cfg["source"] = {"mode": "file", "path": VIDEO, "loop": True, **source}
        C.save(cfg)
        return cfg

    # ------------------------------------------------------------- setup
    def test_schema_lists_every_parameter_and_source(self):
        s = self.client.get("/api/schema").json()
        keys = {(p["section"], p["key"]) for sec in s["sections"] for p in sec["params"]}
        self.assertEqual(keys, {(p.section, p.key) for p in C.PARAMS})
        self.assertIn("ipcam", [k["kind"] for k in s["sources"]])
        stab = next(p for sec in s["sections"] for p in sec["params"] if p["key"] == "stabilize")
        self.assertTrue(stab["extension"])

    def test_config_defaults_then_save_and_remember(self):
        r = self.client.get("/api/config").json()
        self.assertFalse(r["saved"])
        cfg = r["config"]
        cfg["source"]["path"] = VIDEO
        cfg["density"]["low_max"] = 11.5
        r = self.client.put("/api/config", json={"config": cfg, "kind": "file"})
        self.assertEqual(r.status_code, 200, r.text)
        saved, problems = C.load()
        self.assertEqual(saved["density"]["low_max"], 11.5)
        self.assertEqual(problems, [])
        self.assertEqual(C.settings_for(VIDEO)["density"]["low_max"], 11.5, "remembered for this video")

    def test_invalid_config_is_rejected_with_reasons(self):
        cfg = C.defaults()
        cfg["source"]["path"] = "data/videos/missing.mp4"
        cfg["roi"] = {"x": [0.1, 0.2], "y": [0.1, 0.2]}
        r = self.client.put("/api/config", json={"config": cfg, "kind": "file"})
        self.assertEqual(r.status_code, 400)
        self.assertIn("File not found", r.json()["detail"])
        self.assertIn("at least 3 points", r.json()["detail"])
        v = self.client.post("/api/config/validate", json={"config": cfg, "kind": "rtsp"}).json()
        self.assertTrue(any("rtsp://" in p for p in v["problems"]))

    def test_settings_follow_the_source(self):
        cfg = self.save_config()
        cfg["density"]["low_max"] = 9.0
        C.remember_settings(cfg)
        r = self.client.post("/api/config/for-source", json={"path": VIDEO}).json()
        self.assertTrue(r["found_settings"])
        self.assertEqual(r["config"]["density"]["low_max"], 9.0)
        r = self.client.post("/api/config/for-source", json={"path": "data/videos/other.mp4"}).json()
        self.assertFalse(r["found_settings"])

    def test_videos_frame_and_select(self):
        vids = self.client.get("/api/videos").json()["videos"]
        self.assertEqual([v["path"] for v in vids], [VIDEO])
        self.assertAlmostEqual(vids[0]["duration_s"], 2.0, delta=0.2)
        self.assertEqual((vids[0]["width"], vids[0]["height"]), (160, 120))
        f = self.client.get("/api/sources/frame", params={"path": VIDEO})
        self.assertEqual(f.headers["content-type"], "image/jpeg")
        self.assertEqual(cv2.imdecode(np.frombuffer(f.content, np.uint8), cv2.IMREAD_COLOR).shape, (120, 160, 3))
        self.assertEqual(self.client.get("/api/sources/frame", params={"path": "nope.mp4"}).status_code, 404)
        cfg = self.save_config()
        cfg["source"]["path"] = "data/videos/elsewhere.mp4"
        C.save(cfg)
        r = self.client.post("/api/videos/select", json={"path": VIDEO})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(C.load()[0]["source"]["path"], VIDEO)

    def test_live_snapshot_rejects_bad_url(self):
        r = self.client.post("/api/sources/snapshot", json={"kind": "rtsp", "path": "http://x", "loop": True})
        self.assertEqual(r.status_code, 400)

    # --------------------------------------------------------------- run
    def test_start_refuses_without_config_or_video(self):
        r = self.client.post("/api/run/start")
        self.assertEqual(r.status_code, 400)
        self.assertIn("Setup", r.json()["detail"])
        self.save_config(path="data/videos/gone.mp4")
        r = self.client.post("/api/run/start")
        self.assertEqual(r.status_code, 400)
        self.assertIn("Video file not found", r.json()["detail"])

    def test_start_launches_backend_with_a_new_run_id(self):
        self.save_config()
        io.STATUS_PATH.write_text(json.dumps({"run_id": "old", "state": "stopped"}), encoding="utf-8")
        io.HISTORY_PATH.write_text("timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps\n"
                                   "2026-11-28T10:00:00,1,5,5,LOW,1,8\n", encoding="utf-8")
        with mock.patch.object(process.ProcessManager, "start") as start, \
                mock.patch.object(process.ProcessManager, "is_running", return_value=False):
            r = self.client.post("/api/run/start")
        self.assertEqual(r.status_code, 200, r.text)
        start.assert_called_once()
        self.assertEqual(r.json()["archived"], "old", "previous run archived")
        self.assertEqual(C.load()[0]["run"]["id"], r.json()["run_id"])

    def test_commands_need_a_running_backend(self):
        for path, body in (("/api/run/pause", None), ("/api/run/resume", None),
                           ("/api/run/seek", {"seconds": 5}), ("/api/run/overlay", {"on": False}),
                           ("/api/run/recalibrate", None)):
            r = self.client.post(path, json=body) if body else self.client.post(path)
            self.assertEqual(r.status_code, 409, path)
        with mock.patch.object(process.ProcessManager, "is_running", return_value=True):
            self.assertEqual(self.client.post("/api/run/seek", json={"seconds": 12.5}).status_code, 200)
            self.assertEqual(io.COMMAND_PATH.read_text(), "seek 12.50")
            self.client.post("/api/run/overlay", json={"on": False})
            self.assertEqual(io.COMMAND_PATH.read_text(), "overlay off")
        self.assertEqual(self.client.post("/api/run/seek", json={"seconds": -1}).status_code, 400)

    def test_frames_come_from_the_hub(self):
        self.assertEqual(self.client.get("/api/frames/mask.jpg").status_code, 404)
        (io.SHARED / "mask.jpg").write_bytes(jpg())
        r = self.client.get("/api/frames/mask.jpg")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.headers["cache-control"], "no-store")
        self.assertEqual(self.client.get("/api/frames/secret.txt").status_code, 404)

    def test_live_websocket_sends_state_and_history(self):
        self.save_config()
        io.STATUS_PATH.write_text(json.dumps({"run_id": "r9", "state": "stopped", "frame_idx": 7,
                                              "label": "LOW", "video_t": 3.0}), encoding="utf-8")
        with self.client.websocket_connect("/api/live") as ws:
            msgs = [ws.receive_json(), ws.receive_json()]
        live = next(m for m in msgs if m["type"] == "live")
        self.assertEqual(live["status"]["run_id"], "r9")
        self.assertEqual(live["values"]["frame_idx"], 7)
        self.assertFalse(live["process"]["running"])
        self.assertEqual(live["config"]["path"], VIDEO)
        self.assertIn("history", [m["type"] for m in msgs])

    # ------------------------------------------------------ runs, scoring
    def add_eval_run(self, name="eval_road_20261128_110000"):
        ev = io.RUNS / name
        ev.mkdir(parents=True)
        occ = [5] * 10 + [20] * 5 + [40] * 5
        labs = ["LOW"] * 10 + ["MEDIUM"] * 5 + ["HIGH"] * 5
        (ev / "eval.csv").write_text("t_s,occupancy_smooth,label\n" + "".join(
            f"{t},{o},{l}\n" for t, (o, l) in enumerate(zip(occ, labs))), encoding="utf-8")
        cfg = C.defaults()
        cfg["source"] = {"mode": "file", "path": VIDEO, "loop": False}
        (ev / "config.json").write_text(json.dumps(cfg), encoding="utf-8")
        (TEST_ROOT / "data" / "groundtruth" / "road.csv").write_text(
            "start_s,end_s,label\n0,5,LOW\n5,10,LOW\n10,15,MEDIUM\n15,20,HIGH\n", encoding="utf-8")
        return name

    def test_runs_list_detail_and_csv(self):
        name = self.add_eval_run()
        runs = self.client.get("/api/runs").json()["runs"]
        self.assertEqual([r["id"] for r in runs], [name])
        d = self.client.get(f"/api/runs/{name}").json()
        self.assertEqual(d["summary"]["share"]["LOW"], 50.0)
        self.assertEqual(len(d["series"]), 20)
        self.assertEqual(d["time"], "t_s")
        csv = self.client.get(f"/api/runs/{name}/csv")
        self.assertTrue(csv.text.startswith("t_s,"))
        self.assertEqual(self.client.get("/api/runs/nope").status_code, 404)

    def test_evaluate_scores_and_sweep(self):
        name = self.add_eval_run()
        self.assertEqual(self.client.get("/api/groundtruth").json()["files"], ["road.csv"])
        r = self.client.post("/api/evaluate", json={"run": name, "groundtruth": "road.csv"})
        self.assertEqual(r.status_code, 200, r.text)
        e = r.json()
        self.assertEqual(e["accuracy"], 1.0)
        self.assertEqual(e["windows_used"], 4)
        self.assertEqual(e["confusion"]["matrix"], [[2, 0, 0], [0, 1, 0], [0, 0, 1]])
        self.assertTrue(e["label_file_matches"])
        self.assertEqual(e["sweep"]["best"]["accuracy"], 1.0)
        bad = self.client.post("/api/evaluate", json={"run": name, "csv": "start_s,end_s,label\n0,5,JAM\n"})
        self.assertEqual(bad.status_code, 400)
        self.assertIn("Unknown label", bad.json()["detail"])

    def test_ablation_list_and_table(self):
        self.add_eval_run()
        abl = io.RUNS / "ablation_road_20261129_120000"
        (abl / "full").mkdir(parents=True)
        shutil.copy(io.RUNS / "eval_road_20261128_110000" / "eval.csv", abl / "full" / "eval.csv")
        (abl / "config.json").write_text(json.dumps(C.defaults()), encoding="utf-8")
        (abl / "ablation.json").write_text(json.dumps({"video": VIDEO, "variants": [
            {"name": "full", "description": "All stages"}, {"name": "no_shadow", "description": "No shadows"}]}))
        (abl / "progress.json").write_text('{"done": 1, "total": 2, "current": "no_shadow"}')
        lst = self.client.get("/api/ablations").json()["ablations"]
        self.assertEqual([v["done"] for v in lst[0]["variants"]], [True, False])
        t = self.client.post(f"/api/ablations/{abl.name}/table", json={"groundtruth": "road.csv"}).json()
        self.assertEqual(t["rows"][0]["accuracy (%)"], 100.0)
        t = self.client.post(f"/api/ablations/{abl.name}/table", json={}).json()
        self.assertNotIn("accuracy (%)", t["columns"])

    def test_jobs_refuse_while_backend_runs(self):
        with mock.patch.object(process.ProcessManager, "is_running", return_value=True):
            r = self.client.post("/api/jobs/evaluation", json={"video": VIDEO})
        self.assertEqual(r.status_code, 409)

    def test_unknown_api_path_is_404_json(self):
        r = self.client.get("/api/nothing-here")
        self.assertEqual(r.status_code, 404)
        self.assertIn(self.client.get("/setup").status_code, (200, 503))


if __name__ == "__main__":
    unittest.main()
