import json
import shutil
import unittest

from frontend.tests import TEST_ROOT
from lib import io


class IoTest(unittest.TestCase):
    def setUp(self):
        self.shared = TEST_ROOT / "shared_io"
        self.shared.mkdir(exist_ok=True)

    def tearDown(self):
        shutil.rmtree(self.shared, ignore_errors=True)

    def test_root_points_at_test_folder(self):
        self.assertEqual(io.ROOT, TEST_ROOT)
        self.assertEqual(io.SHARED, TEST_ROOT / "shared")

    def test_read_json(self):
        p = self.shared / "s.json"
        self.assertIsNone(io.read_json(p))
        p.write_text("{not json", encoding="utf-8")
        self.assertIsNone(io.read_json(p))
        p.write_text("[1, 2]", encoding="utf-8")
        self.assertIsNone(io.read_json(p), "only objects")
        p.write_text('{"state": "running"}', encoding="utf-8")
        self.assertEqual(io.read_json(p), {"state": "running"})

    def test_write_text_atomic_replaces(self):
        p = self.shared / "a.txt"
        p.write_text("old", encoding="utf-8")
        io.write_text_atomic(p, "new")
        self.assertEqual(p.read_text(encoding="utf-8"), "new")
        self.assertFalse((self.shared / "a.txt.tmp").exists())

    def test_write_command(self):
        io.write_command("stop")
        self.assertEqual(io.COMMAND_PATH.read_text(encoding="utf-8"), "stop")
        io.COMMAND_PATH.unlink()
        with self.assertRaises(ValueError):
            io.write_command("dance")

    def test_read_history_tail(self):
        p = self.shared / "history.csv"
        rows = ["timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps"]
        rows += [f"2026-11-28T10:00:{i:02d},{i},{i}.0,{i}.5,LOW,1,8.0" for i in range(10)]
        p.write_text("\n".join(rows) + "\n", encoding="utf-8")
        df = io.read_history(p, last_n=3)
        self.assertEqual(list(df["frame_idx"]), [7, 8, 9])
        self.assertTrue(str(df["timestamp"].dtype).startswith("datetime64"))
        self.assertIsNone(io.read_history(self.shared / "missing.csv"))

    def test_read_history_tail_of_long_file(self):
        p = self.shared / "history_long.csv"
        rows = ["timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps"]
        rows += [f"2026-11-28T10:{i // 3600 % 60:02d}:{i % 60:02d},{i},{i % 50}.25,{i % 40}.75,LOW,3,8.12"
                 for i in range(30000)]                         # about 8 hours at one row per second
        p.write_text("\n".join(rows) + "\n", encoding="utf-8")
        df = io.read_history(p, last_n=300)
        self.assertEqual(len(df), 300)
        self.assertEqual(df["frame_idx"].iloc[0], 29700)
        self.assertEqual(df["frame_idx"].iloc[-1], 29999)
        self.assertEqual(list(df.columns)[:3], ["timestamp", "frame_idx", "occupancy_raw"])
        full = io.read_history(p)
        self.assertEqual(len(full), 30000, "without last_n the whole file is read")

    def test_archive_outputs(self):
        self.assertIsNone(io.archive_outputs(self.shared), "nothing to archive")
        (self.shared / "status.json").write_text(json.dumps({"run_id": "run_x"}), encoding="utf-8")
        (self.shared / "history.csv").write_text("h\n", encoding="utf-8")
        (self.shared / "mask.jpg").write_bytes(b"jpg")
        (self.shared / "config.json").write_text("{}", encoding="utf-8")
        dest = io.archive_outputs(self.shared)
        self.assertEqual(dest, self.shared / "runs" / "run_x")
        for name in ("status.json", "history.csv", "mask.jpg", "config.json"):
            self.assertTrue((dest / name).exists(), name)
        self.assertFalse((self.shared / "status.json").exists(), "outputs moved")
        self.assertTrue((self.shared / "config.json").exists(), "config copied, still current")

        (self.shared / "status.json").write_text(json.dumps({"run_id": "run_x"}), encoding="utf-8")
        self.assertEqual(io.archive_outputs(self.shared).name, "run_x_2", "no overwrite")

    def test_list_videos(self):
        folder = self.shared / "vids"
        folder.mkdir()
        for name in ("b.mp4", "a.AVI", "notes.txt", "c.mov"):
            (folder / name).write_bytes(b"")
        self.assertEqual([p.name for p in io.list_videos(folder)], ["a.AVI", "b.mp4", "c.mov"])
        self.assertEqual(io.list_videos(self.shared / "missing"), [])


    def test_playback_commands(self):
        for word in ("pause", "resume", "overlay on", "overlay off", "seek 12.50", "seek 0"):
            io.write_command(word)
            self.assertEqual(io.COMMAND_PATH.read_text(encoding="utf-8"), word)
        for bad in ("seek", "seek -3", "seek soon", "overlay", "jump 10"):
            with self.assertRaises(ValueError, msg=bad):
                io.write_command(bad)
        io.COMMAND_PATH.unlink()

    def test_list_ablations(self):
        run = io.RUNS / "ablation_clip_20261129_120000"
        (run / "full").mkdir(parents=True)
        (run / "full" / "eval.csv").write_text("t_s,occupancy_smooth,label\n0,5,LOW\n", encoding="utf-8")
        (run / "ablation.json").write_text(json.dumps({"video": "data/videos/clip.mp4", "variants": [
            {"name": "full", "description": "All stages"},
            {"name": "no_shadow", "description": "No shadow suppression"}]}), encoding="utf-8")
        (run / "progress.json").write_text(json.dumps({"done": 1, "total": 2, "current": "no_shadow"}),
                                           encoding="utf-8")
        single = io.RUNS / "ablation_other_20261129_110000"     # MATLAB writes a 1-element list as an object
        single.mkdir(parents=True)
        (single / "ablation.json").write_text(json.dumps({"video": "x.mp4", "variants":
                                                          {"name": "full", "description": "All"}}), encoding="utf-8")
        (io.RUNS / "ablation_broken_20261129_100000").mkdir(parents=True)    # no ablation.json: skipped
        found = io.list_ablations()
        self.assertEqual([r["name"] for r in found], [run.name, single.name], "newest first")
        self.assertEqual(found[0]["progress"]["done"], 1)
        self.assertEqual([v["data"] is not None for v in found[0]["variants"]], [True, False])
        self.assertEqual(len(found[1]["variants"]), 1)
        self.assertFalse(any(r["path"].name.startswith("ablation_") for r in io.list_runs()),
                         "ablation folders are not listed as runs")
        shutil.rmtree(run); shutil.rmtree(single); shutil.rmtree(io.RUNS / "ablation_broken_20261129_100000")


if __name__ == "__main__":
    unittest.main()
