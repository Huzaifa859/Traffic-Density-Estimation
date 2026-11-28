"""Starting and stopping the MATLAB backend (docs/SPEC.md section 7.2).

A ProcessManager is held with st.cache_resource so its Popen handle survives
Streamlit reruns. MATLAB's stdout/stderr go to files in shared/logs/ (not
pipes, which would block MATLAB once the pipe buffer fills).
"""
from __future__ import annotations

import glob
import shutil
import subprocess
import sys
import time
import tomllib
from collections import deque
from pathlib import Path

from . import io

SETTINGS_PATH = Path(__file__).resolve().parents[1] / "settings.toml"
LOG_DIR = io.SHARED / "logs"
BACKEND_COMMAND = "addpath('backend'); trafficBackend('shared/config.json')"

# SPEC 7.2: write stop, wait up to 5 s, then terminate, then kill.
STOP_WAIT_S = 5
# MATLAB itself takes a few seconds to shut down after the backend has
# written state=stopped; give it this long before forcing it.
EXIT_GRACE_S = 10
FINAL_STATES = ("stopped", "ended", "error")


def find_matlab(settings_path: Path = SETTINGS_PATH) -> str | None:
    """settings.toml matlab_exe, else matlab on PATH, else the newest standard install."""
    try:
        with open(settings_path, "rb") as f:
            configured = str(tomllib.load(f).get("matlab_exe", "")).strip()
    except (FileNotFoundError, tomllib.TOMLDecodeError):
        configured = ""
    if configured:
        return configured if Path(configured).is_file() else None
    on_path = shutil.which("matlab")
    if on_path:
        return on_path
    installs = sorted(glob.glob(r"C:\Program Files\MATLAB\R*\bin\matlab.exe"))
    return installs[-1] if installs else None


class ProcessManager:
    """Owns the MATLAB backend process for this Streamlit server."""

    def __init__(self, matlab_exe: str | None = None):
        self.matlab_exe = matlab_exe
        self.proc: subprocess.Popen | None = None
        self._logs: list = []
        self.started_at: float | None = None

    # ------------------------------------------------------------- state
    def is_running(self) -> bool:
        return self.proc is not None and self.proc.poll() is None

    def exit_code(self) -> int | None:
        return None if self.proc is None else self.proc.poll()

    def stderr_tail(self, n: int = 15) -> str:
        path = LOG_DIR / "backend_stderr.txt"
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                return "".join(deque(f, maxlen=n)).strip()
        except FileNotFoundError:
            return ""

    # ------------------------------------------------------------ control
    def start(self) -> None:
        if self.is_running():
            raise RuntimeError("The backend is already running.")
        exe = self.matlab_exe or find_matlab()
        if not exe:
            raise RuntimeError(
                "MATLAB was not found. Set matlab_exe in frontend/settings.toml "
                "to the full path of matlab.exe.")
        self.matlab_exe = exe
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        self._close_logs()
        out = open(LOG_DIR / "backend_stdout.txt", "w", encoding="utf-8")
        err = open(LOG_DIR / "backend_stderr.txt", "w", encoding="utf-8")
        self._logs = [out, err]
        flags = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0
        self.proc = subprocess.Popen(
            [exe, "-batch", BACKEND_COMMAND],
            cwd=str(io.ROOT), stdout=out, stderr=err, stdin=subprocess.DEVNULL,
            creationflags=flags)
        self.started_at = time.time()

    def stop(self) -> str:
        """Stop the backend; returns how it ended ('clean', 'forced' or 'not running')."""
        if not self.is_running():
            self._close_logs()
            return "not running"
        io.write_command("stop")
        deadline = time.time() + STOP_WAIT_S
        while time.time() < deadline and self.is_running():
            status = io.read_json(io.STATUS_PATH) or {}
            if status.get("state") in FINAL_STATES:
                break
            time.sleep(0.1)
        if self.is_running():
            try:
                self.proc.wait(timeout=EXIT_GRACE_S)
            except subprocess.TimeoutExpired:
                pass
        how = "clean"
        if self.is_running():
            how = "forced"
            self._kill_tree()
        self._close_logs()
        return how

    def recalibrate(self) -> None:
        if not self.is_running():
            raise RuntimeError("The backend is not running.")
        io.write_command("recalibrate")

    # ----------------------------------------------------------- helpers
    def _kill_tree(self) -> None:
        # matlab.exe is a launcher with child processes; kill the whole tree.
        if sys.platform == "win32":
            subprocess.run(["taskkill", "/PID", str(self.proc.pid), "/T", "/F"],
                           capture_output=True, check=False)
        else:
            self.proc.kill()
        try:
            self.proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass

    def _close_logs(self) -> None:
        for f in self._logs:
            try:
                f.close()
            except OSError:
                pass
        self._logs = []
