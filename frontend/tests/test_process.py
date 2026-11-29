"""ProcessManager tests with a fake MATLAB (a .cmd launching a Python child, like matlab.exe)."""
import json
import os
import sys
import textwrap
import time
import unittest
from unittest import mock

from frontend.tests import TEST_ROOT
from lib import io, process

FAKE_BACKEND = textwrap.dedent(r'''
    import json, os, sys, time
    shared = os.path.join(os.getcwd(), "shared")
    ignore_stop = os.environ.get("FAKE_IGNORE_STOP") == "1"
    def status(state):
        tmp = os.path.join(shared, "status.json.tmp")
        with open(tmp, "w") as f:
            json.dump({"run_id": "fake", "state": state}, f)
        os.replace(tmp, os.path.join(shared, "status.json"))
    status("running")
    print("fake backend args:", sys.argv[1:], flush=True)
    sys.stderr.write("fake stderr line\n"); sys.stderr.flush()
    cmd = os.path.join(shared, "command.txt")
    while True:
        if os.path.exists(cmd) and not ignore_stop:
            os.remove(cmd)
            status("stopped")
            sys.exit(0)
        time.sleep(0.05)
''')


@unittest.skipUnless(sys.platform == "win32", "uses a .cmd launcher")
class ProcessManagerTest(unittest.TestCase):
    def setUp(self):
        self.dir = TEST_ROOT / "fake_matlab"
        self.dir.mkdir(exist_ok=True)
        (self.dir / "fake_backend.py").write_text(FAKE_BACKEND, encoding="utf-8")
        self.exe = self.dir / "matlab.cmd"
        self.exe.write_text(f'@"{sys.executable}" -I "{self.dir / "fake_backend.py"}" %*\n', encoding="utf-8")
        for name in ("status.json", "command.txt"):
            (io.SHARED / name).unlink(missing_ok=True)
        self.pm = process.ProcessManager(str(self.exe))

    def tearDown(self):
        if self.pm.is_running():
            self.pm._kill_tree()
        self.pm._close_logs()

    def wait_state(self, state, timeout=10):
        end = time.time() + timeout
        while time.time() < end:
            s = io.read_json(io.STATUS_PATH) or {}
            if s.get("state") == state:
                return True
            time.sleep(0.05)
        return False

    def test_start_passes_batch_command_and_logs(self):
        self.pm.start()
        self.assertTrue(self.wait_state("running"))
        self.assertTrue(self.pm.is_running())
        with self.assertRaises(RuntimeError):
            self.pm.start()
        time.sleep(0.3)
        out = (process.LOG_DIR / "backend_stdout.txt").read_text(encoding="utf-8")
        self.assertIn("-batch", out)
        self.assertIn("trafficBackend('shared/config.json')", out)
        self.assertIn("fake stderr line", self.pm.stderr_tail())
        self.assertEqual(self.pm.stop(), "clean")

    def test_start_ablation_uses_the_evaluation_slot(self):
        video = io.ROOT / "data" / "videos" / "abl clip.mp4"
        video.write_bytes(b"fake")
        cfg = json.loads(json.dumps(__import__("lib.config", fromlist=["x"]).defaults()))
        run_dir = self.pm.start_ablation("data/videos/abl clip.mp4", cfg)
        try:
            self.assertTrue(run_dir.name.startswith("ablation_abl_clip_"))
            self.assertTrue(self.pm.eval_running())
            self.assertTrue(self.pm.eval_is_ablation())
            self.assertEqual(json.loads((run_dir / "meta.json").read_text())["kind"], "ablation")
            self.assertEqual(json.loads((run_dir / "config.json").read_text())["source"]["loop"], False)
            with self.assertRaises(RuntimeError):
                self.pm.start_eval("data/videos/abl clip.mp4", cfg)
            time.sleep(0.5)
            out = (process.LOG_DIR / "eval_stdout.txt").read_text(encoding="utf-8")
            self.assertIn("runAblation(", out)
            self.assertFalse(self.pm.eval_succeeded(), "no progress.json yet")
            (run_dir / "progress.json").write_text('{"done": 5, "total": 5, "current": ""}')
            self.assertTrue(self.pm.eval_succeeded())
        finally:
            self.pm.cancel_eval()
            video.unlink()
        self.assertFalse(self.pm.eval_running())

    def test_clean_stop(self):
        self.pm.start()
        self.assertTrue(self.wait_state("running"))
        self.assertEqual(self.pm.stop(), "clean")
        self.assertFalse(self.pm.is_running())
        self.assertEqual(io.read_json(io.STATUS_PATH)["state"], "stopped")
        self.assertEqual(self.pm.stop(), "not running")

    def test_forced_stop_kills_whole_tree(self):
        with mock.patch.dict("os.environ", {"FAKE_IGNORE_STOP": "1"}), \
                mock.patch.object(process, "STOP_WAIT_S", 0.5), \
                mock.patch.object(process, "EXIT_GRACE_S", 0.5):
            self.pm.start()
            self.assertTrue(self.wait_state("running"))
            self.assertEqual(self.pm.stop(), "forced")
        self.assertFalse(self.pm.is_running())

    def test_leftover_backend_found_by_a_new_manager_and_adopted(self):
        # Server 1 starts the backend; server 2 (a restart) finds it and keeps it.
        self.pm.start()
        self.assertTrue(self.wait_state("running"))
        reg = io.read_json(process.REGISTRY_PATH)
        self.assertEqual(reg["backend"]["pid"], self.pm.proc.pid)
        restarted = process.ProcessManager(str(self.exe))
        self.assertIn("backend", restarted.leftovers)
        self.assertIn("MATLAB backend", restarted.leftover_summary()[0])
        self.assertFalse(restarted.is_running(), "not managed until adopted")
        restarted.adopt_leftovers()
        self.assertTrue(restarted.is_running())
        self.assertIsNone(restarted.exit_code(), "exit code of an adopted process is unknown")
        self.assertEqual(restarted.stop(), "clean")
        self.assertFalse(self.pm.is_running(), "the same process really stopped")
        self.assertNotIn("backend", io.read_json(process.REGISTRY_PATH) or {})
        self.assertEqual(process.ProcessManager(str(self.exe)).leftovers, {}, "nothing left over")

    def test_stop_leftovers_forces_unresponsive_backend(self):
        with mock.patch.dict("os.environ", {"FAKE_IGNORE_STOP": "1"}):
            self.pm.start()
        self.assertTrue(self.wait_state("running"))
        restarted = process.ProcessManager(str(self.exe))
        with mock.patch.object(process, "STOP_WAIT_S", 0.5), mock.patch.object(process, "EXIT_GRACE_S", 0.5):
            restarted.stop_leftovers()
        self.assertFalse(self.pm.is_running(), "killed although it ignored the stop command")
        self.assertEqual(restarted.leftovers, {})

    def test_reused_pid_is_not_a_leftover(self):
        # A registry entry whose pid now belongs to another process (different start time).
        me = process.process_start_time(os.getpid())
        io.write_text_atomic(process.REGISTRY_PATH, json.dumps(
            {"backend": {"pid": os.getpid(), "start": me - 1, "started_at": "x"}}))
        pm = process.ProcessManager(str(self.exe))
        self.assertEqual(pm.leftovers, {})
        self.assertNotIn("backend", io.read_json(process.REGISTRY_PATH) or {}, "stale entry removed")

    def test_recalibrate_needs_running_backend(self):
        with self.assertRaises(RuntimeError):
            self.pm.recalibrate()


class ProcessStartTimeTest(unittest.TestCase):
    def test_running_and_dead(self):
        self.assertIsNotNone(process.process_start_time(os.getpid()))
        p = __import__("subprocess").Popen([sys.executable, "-c", "pass"])
        p.wait()
        self.assertIsNone(process.process_start_time(p.pid))


class FindMatlabTest(unittest.TestCase):
    def setUp(self):
        self.settings = TEST_ROOT / "settings_test.toml"

    def tearDown(self):
        self.settings.unlink(missing_ok=True)

    def test_configured_path(self):
        exe = TEST_ROOT / "my_matlab.exe"
        exe.write_bytes(b"")
        self.settings.write_text(f"matlab_exe = '{exe}'\n", encoding="utf-8")
        self.assertEqual(process.find_matlab(self.settings), str(exe))
        exe.unlink()
        self.assertIsNone(process.find_matlab(self.settings), "configured but missing")

    def test_falls_back_to_path_then_install_folder(self):
        self.settings.write_text("matlab_exe = ''\n", encoding="utf-8")
        with mock.patch("shutil.which", return_value=r"C:\x\matlab.exe"):
            self.assertEqual(process.find_matlab(self.settings), r"C:\x\matlab.exe")
        with mock.patch("shutil.which", return_value=None), \
                mock.patch("glob.glob", return_value=[r"C:\Program Files\MATLAB\R2023a\bin\matlab.exe",
                                                      r"C:\Program Files\MATLAB\R2024b\bin\matlab.exe"]):
            self.assertEqual(process.find_matlab(self.settings), r"C:\Program Files\MATLAB\R2024b\bin\matlab.exe")
        with mock.patch("shutil.which", return_value=None), mock.patch("glob.glob", return_value=[]):
            self.assertIsNone(process.find_matlab(self.settings))

    def test_missing_matlab_gives_clear_error(self):
        pm = process.ProcessManager()
        with mock.patch.object(process, "find_matlab", return_value=None):
            with self.assertRaises(RuntimeError) as ctx:
                pm.start()
        self.assertIn("settings.toml", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
