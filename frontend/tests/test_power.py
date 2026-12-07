"""Full-speed setting for MATLAB processes (frontend/lib/power.py)."""
import subprocess
import sys
import time
import unittest

from frontend.lib import power

PARENT = ("import subprocess, sys, time\n"
          "subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(20)'])\n"
          "time.sleep(20)\n")


@unittest.skipUnless(sys.platform == "win32", "Windows power throttling only")
class FullSpeedTest(unittest.TestCase):
    def setUp(self):
        # like matlab.exe: a launcher that starts the real process as a child
        self.p = subprocess.Popen([sys.executable, "-c", PARENT], creationflags=subprocess.CREATE_NO_WINDOW)

    def tearDown(self):
        subprocess.run(["taskkill", "/PID", str(self.p.pid), "/T", "/F"], capture_output=True, check=False)
        self.p.wait(timeout=10)

    def wait_for_child(self):
        end = time.time() + 10
        while time.time() < end:
            kids = power.descendants(self.p.pid)
            if kids:
                return kids
            time.sleep(0.2)
        self.fail("the child process did not appear")

    def test_child_processes_are_found(self):
        kids = self.wait_for_child()
        self.assertNotIn(self.p.pid, kids)

    def test_launcher_and_child_are_set_to_full_speed(self):
        self.assertFalse(power.is_full_speed(self.p.pid), "Windows decides until asked")
        power.keep_full_speed(self.p.pid, seconds=6).join(timeout=15)
        kids = self.wait_for_child()
        self.assertTrue(power.is_full_speed(self.p.pid))
        for kid in kids:
            self.assertTrue(power.is_full_speed(kid), "the real process is started later")

    def test_a_process_that_is_gone_is_not_an_error(self):
        self.assertFalse(power.full_speed(2 ** 22 + 1))
        self.assertEqual(power.descendants(2 ** 22 + 1), set())


if __name__ == "__main__":
    unittest.main()
