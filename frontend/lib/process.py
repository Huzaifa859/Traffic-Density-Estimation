"""Starting and stopping the MATLAB backend and the live grabber (docs/SPEC.md 7.2).

A ProcessManager is held with st.cache_resource so its Popen handles survive
Streamlit reruns. Process output goes to files in shared/logs/ (not pipes,
which would block a process once the pipe buffer fills).
"""
from __future__ import annotations

import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time
import tomllib
from collections import deque
from pathlib import Path

from . import io, power

SETTINGS_PATH = Path(__file__).resolve().parents[1] / "settings.toml"
LOG_DIR = io.SHARED / "logs"
BACKEND_COMMAND = "addpath('backend'); trafficBackend('shared/config.json')"
# Next to this code, not under TRAFFIC_ROOT (which only relocates data).
GRABBER_SCRIPT = Path(__file__).resolve().parents[2] / "ingest" / "grabber.py"

# SPEC 7.2: write stop, wait up to 5 s, then terminate, then kill.
STOP_WAIT_S = 5
# MATLAB itself takes a few seconds to shut down after the backend has
# written state=stopped; give it this long before forcing it.
EXIT_GRACE_S = 10
FINAL_STATES = ("stopped", "ended", "error")

# Grabber settings (SPEC 6 CLI defaults; not part of config.json).
GRABBER_FPS = 10
GRABBER_MAX_WIDTH = 1280
FIRST_FRAME_TIMEOUT_S = 20      # SPEC 7.1: wait up to 20 s for the first frame
SNAPSHOT_TIMEOUT_S = 10         # Setup page: give up on a snapshot after 10 s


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


def grabber_type(source: str) -> str:
    """Grabber --type for a live source (config.json has no field for it).

    rtsp://... -> rtsp; *.m3u8 -> hls; youtube.com / youtu.be -> youtube;
    a number -> webcam; an existing file -> file; other http(s) -> ipcam.
    """
    s = str(source).strip()
    low = s.lower()
    if low.startswith("rtsp://") or low.startswith("rtsps://"):
        return "rtsp"
    if re.fullmatch(r"\d+", s):
        return "webcam"
    if "youtube.com/" in low or "youtu.be/" in low:
        return "youtube"
    if ".m3u8" in low:
        return "hls"
    if low.startswith("http://") or low.startswith("https://"):
        return "ipcam"
    path = Path(s) if Path(s).is_absolute() else io.ROOT / s
    if path.is_file():
        return "file"
    raise ValueError("Unrecognised live source: use an http(s)/rtsp URL, a webcam number or a video file.")


def _tail(path: Path, n: int) -> str:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return io.mask_url("".join(deque(f, maxlen=n)).strip())
    except FileNotFoundError:
        return ""


# ---------------------------------------------------------------- registry
# shared/processes.json records the processes this app started (pid + exact
# start time), so a restarted Streamlit server can find ones still running
# (SPEC 7.2). The start time guards against Windows reusing a pid.
REGISTRY_PATH = io.SHARED / "processes.json"
KIND_LABELS = {"backend": "MATLAB backend", "grabber": "live grabber", "eval": "offline evaluation or ablation"}
_WIN_EPOCH_OFFSET_S = 11644473600          # FILETIME counts from 1601-01-01


def process_start_time(pid: int) -> int | None:
    """Creation time of a running process (Windows FILETIME), None if it is not running."""
    if sys.platform != "win32":
        try:
            os.kill(pid, 0)
            return 0
        except OSError:
            return None
    import ctypes
    from ctypes import wintypes
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.OpenProcess.restype = wintypes.HANDLE
    k32.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    handle = k32.OpenProcess(0x1000, False, int(pid))        # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return None
    try:
        code = wintypes.DWORD()
        if not k32.GetExitCodeProcess(handle, ctypes.byref(code)) or code.value != 259:   # STILL_ACTIVE
            return None
        times = [wintypes.FILETIME() for _ in range(4)]
        if not k32.GetProcessTimes(handle, *[ctypes.byref(t) for t in times]):
            return None
        return (times[0].dwHighDateTime << 32) | times[0].dwLowDateTime
    finally:
        k32.CloseHandle(handle)


def _read_registry() -> dict:
    return io.read_json(REGISTRY_PATH) or {}


def _register(kind: str, proc: subprocess.Popen, **extra) -> None:
    reg = _read_registry()
    reg[kind] = {"pid": proc.pid, "start": process_start_time(proc.pid),
                 "started_at": time.strftime("%Y-%m-%d %H:%M:%S"), **extra}
    io.write_text_atomic(REGISTRY_PATH, json.dumps(reg, indent=2))


def _unregister(kind: str) -> None:
    reg = _read_registry()
    if kind in reg:
        del reg[kind]
        io.write_text_atomic(REGISTRY_PATH, json.dumps(reg, indent=2))


class AdoptedProcess:
    """A process started by an earlier server, found through the registry.

    Has the parts of the Popen interface the manager uses (pid, poll, wait),
    so stop / kill work the same way. Its exit code is unknown.
    """
    adopted = True

    def __init__(self, pid: int, start: int):
        self.pid = pid
        self.start = start

    def poll(self):
        return None if process_start_time(self.pid) == self.start else -999

    def wait(self, timeout: float | None = None):
        end = None if timeout is None else time.time() + timeout
        while self.poll() is None:
            if end is not None and time.time() > end:
                raise subprocess.TimeoutExpired("adopted process", timeout)
            time.sleep(0.1)
        return self.poll()


def _kill_tree(proc: subprocess.Popen) -> None:
    # matlab.exe is a launcher with child processes; kill the whole tree.
    if sys.platform == "win32":
        subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True, check=False)
    else:
        proc.kill()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass


class ProcessManager:
    """Owns the MATLAB backend process and the grabber process for this server."""

    def __init__(self, matlab_exe: str | None = None):
        self.matlab_exe = matlab_exe
        self.proc: subprocess.Popen | None = None
        self.grabber: subprocess.Popen | None = None
        self.eval_proc: subprocess.Popen | None = None
        self.eval_dir: Path | None = None
        self.eval_started: float | None = None
        self._logs: list = []
        self._grabber_logs: list = []
        self._eval_logs: list = []
        self.started_at: float | None = None
        self.leftovers = self._find_leftovers()

    # ========================================================== leftovers
    def _find_leftovers(self) -> dict:
        """Registered processes from an earlier server that are still running.

        Entries whose process has ended (or whose pid now belongs to another
        process) are removed from the registry.
        """
        found, reg = {}, _read_registry()
        for kind, info in list(reg.items()):
            start = info.get("start")
            if start is not None and process_start_time(int(info.get("pid", 0))) == start:
                found[kind] = info
            else:
                _unregister(kind)
        return found

    def leftover_summary(self) -> list[str]:
        return [f"{KIND_LABELS.get(k, k)} (PID {v['pid']}, started {v.get('started_at', '?')})"
                for k, v in self.leftovers.items()]

    def adopt_leftovers(self) -> None:
        """Keep the leftover processes and manage them as if this server had started them."""
        for kind, info in self.leftovers.items():
            p = AdoptedProcess(int(info["pid"]), info["start"])
            if kind in ("backend", "eval"):
                power.keep_full_speed(p.pid)
            if kind == "backend":
                self.proc = p
            elif kind == "grabber":
                self.grabber = p
            elif kind == "eval":
                self.eval_proc = p
                self.eval_dir = Path(info["dir"]) if info.get("dir") else None
                self.eval_started = time.time()
        self.leftovers = {}

    def stop_leftovers(self) -> None:
        """Stop the leftover processes (backend cleanly first, then the grabber)."""
        self.adopt_leftovers()
        self.stop()
        self.stop_grabber()
        self.cancel_eval()

    # ============================================================ backend
    def is_running(self) -> bool:
        return self.proc is not None and self.proc.poll() is None

    def exit_code(self) -> int | None:
        if self.proc is None or getattr(self.proc, "adopted", False):
            return None
        return self.proc.poll()

    def stderr_tail(self, n: int = 15) -> str:
        return _tail(LOG_DIR / "backend_stderr.txt", n)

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
        self._close(self._logs)
        out = open(LOG_DIR / "backend_stdout.txt", "w", encoding="utf-8")
        err = open(LOG_DIR / "backend_stderr.txt", "w", encoding="utf-8")
        self._logs = [out, err]
        self.proc = subprocess.Popen(
            [exe, "-batch", BACKEND_COMMAND],
            cwd=str(io.ROOT), stdout=out, stderr=err, stdin=subprocess.DEVNULL,
            creationflags=self._flags())
        power.keep_full_speed(self.proc.pid)      # battery: Windows would slow windowless MATLAB down
        self.started_at = time.time()
        _register("backend", self.proc)

    def stop(self) -> str:
        """Stop the backend; returns how it ended ('clean', 'forced' or 'not running')."""
        if not self.is_running():
            self._close(self._logs)
            _unregister("backend")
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
            _kill_tree(self.proc)
        self._close(self._logs)
        _unregister("backend")
        return how

    def recalibrate(self) -> None:
        self._command("recalibrate")

    # Playback (Live Monitor extension, README): the backend pauses, resumes,
    # jumps in a video file, or draws annotated.jpg without detections.
    def pause(self) -> None:
        self._command("pause")

    def resume(self) -> None:
        self._command("resume")

    def seek(self, seconds: float) -> None:
        self._command(f"seek {max(0.0, float(seconds)):.2f}")

    def set_overlay(self, on: bool) -> None:
        self._command("overlay on" if on else "overlay off")

    def _command(self, word: str) -> None:
        if not self.is_running():
            raise RuntimeError("The backend is not running.")
        io.write_command(word)

    # ============================================================ grabber
    def grabber_running(self) -> bool:
        return self.grabber is not None and self.grabber.poll() is None

    def grabber_exit_code(self) -> int | None:
        if self.grabber is None or getattr(self.grabber, "adopted", False):
            return None
        return self.grabber.poll()

    def grabber_stderr_tail(self, n: int = 10) -> str:
        return _tail(LOG_DIR / "grabber_stderr.txt", n)

    def start_grabber(self, source: str, loop: bool = True) -> None:
        """Start ingest/grabber.py for a live source (old live frames are removed first)."""
        if self.grabber_running():
            raise RuntimeError("The grabber is already running.")
        gtype = grabber_type(source)
        src = str(source).strip()
        if gtype == "file" and not Path(src).is_absolute():
            src = str(io.ROOT / src)
        io.LIVE_DIR.mkdir(parents=True, exist_ok=True)
        for p in (io.LIVE_DIR / "latest.jpg", io.LIVE_DIR / "latest.json",
                  io.INGEST_STATUS_PATH, io.INGEST_STOP_PATH):
            p.unlink(missing_ok=True)
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        self._close(self._grabber_logs)
        out = open(LOG_DIR / "grabber_stdout.txt", "w", encoding="utf-8")
        err = open(LOG_DIR / "grabber_stderr.txt", "w", encoding="utf-8")
        self._grabber_logs = [out, err]
        cmd = [sys.executable, str(GRABBER_SCRIPT), "--type", gtype, "--source", src,
               "--fps", str(GRABBER_FPS), "--max-width", str(GRABBER_MAX_WIDTH),
               "--out", str(io.LIVE_DIR)]
        if loop and gtype == "file":
            cmd.append("--loop")
        env = dict(os.environ, OPENCV_LOG_LEVEL="SILENT", OPENCV_FFMPEG_LOGLEVEL="-8")
        self.grabber = subprocess.Popen(cmd, cwd=str(io.ROOT), stdout=out, stderr=err,
                                        stdin=subprocess.DEVNULL, env=env, creationflags=self._flags())
        _register("grabber", self.grabber)

    def wait_for_frame(self, timeout: float = FIRST_FRAME_TIMEOUT_S) -> bool:
        """True once the grabber has published a frame (latest.json exists), within timeout."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            if io.read_json(io.LIVE_DIR / "latest.json") is not None:
                return True
            if not self.grabber_running():
                return False
            time.sleep(0.1)
        return False

    def stop_grabber(self) -> str:
        """Ask the grabber to stop (ingest.stop), then terminate it if needed."""
        if not self.grabber_running():
            self._close(self._grabber_logs)
            _unregister("grabber")
            return "not running"
        io.INGEST_STOP_PATH.parent.mkdir(parents=True, exist_ok=True)
        io.INGEST_STOP_PATH.write_text("stop", encoding="utf-8")
        try:
            self.grabber.wait(timeout=STOP_WAIT_S)
            how = "clean"
        except subprocess.TimeoutExpired:
            how = "forced"
            _kill_tree(self.grabber)
        io.INGEST_STOP_PATH.unlink(missing_ok=True)
        self._close(self._grabber_logs)
        _unregister("grabber")
        return how

    def ingest_problem(self) -> str:
        """Why no frame arrived: the grabber's own status message or stderr."""
        status = io.read_json(io.INGEST_STATUS_PATH) or {}
        msg = status.get("message") or self.grabber_stderr_tail()
        return msg or "The live source sent no frame."

    def snapshot(self, source: str, loop: bool = True) -> tuple[bytes | None, str]:
        """(JPEG bytes, problem) of one live frame for the Setup page.

        If a live session is already running, its newest frame is used.
        Otherwise the grabber runs just long enough to get one frame.
        """
        if self.grabber_running():
            data = io.read_bytes(io.LIVE_DIR / "latest.jpg")
            return data, "" if data else self.ingest_problem()
        self.start_grabber(source, loop)
        try:
            if self.wait_for_frame(SNAPSHOT_TIMEOUT_S):
                data = io.read_bytes(io.LIVE_DIR / "latest.jpg")
                if data:
                    return data, ""
            return None, self.ingest_problem()
        finally:
            self.stop_grabber()

    # ================================================= offline evaluation
    def eval_running(self) -> bool:
        return self.eval_proc is not None and self.eval_proc.poll() is None

    def eval_exit_code(self) -> int | None:
        return None if self.eval_proc is None else self.eval_proc.poll()

    def eval_stderr_tail(self, n: int = 15) -> str:
        return _tail(LOG_DIR / "eval_stderr.txt", n)

    def start_eval(self, video: str, cfg: dict) -> Path:
        """Run backend/evaluateOffline on a video with the given settings.

        Creates shared/runs/eval_<clip>_<time>/ with config.json (source set
        to the video, so no stream URL is stored) and meta.json; MATLAB writes
        eval.csv there when it finishes. Returns the run folder.
        """
        return self._start_job("eval", "offline evaluation", video, cfg,
                               lambda v, d: f"evaluateOffline('{v}', '{d}/config.json', '{d}/eval.csv')")

    def start_ablation(self, video: str, cfg: dict) -> Path:
        """Run backend/runAblation (SPEC 10 ablation) on a video with the given settings.

        Creates shared/runs/ablation_<clip>_<time>/ with the base config.json
        and meta.json; MATLAB adds one sub-folder per variant (config.json,
        eval.csv), ablation.json and progress.json. It uses the same job slot
        as an offline evaluation, so only one of them runs at a time.
        """
        return self._start_job("ablation", "ablation", video, cfg,
                               lambda v, d: f"runAblation('{v}', '{d}/config.json', '{d}')")

    def _start_job(self, prefix: str, kind: str, video: str, cfg: dict, matlab_call) -> Path:
        if self.eval_running():
            raise RuntimeError("An evaluation or ablation is already running.")
        exe = self.matlab_exe or find_matlab()
        if not exe:
            raise RuntimeError("MATLAB was not found. Set matlab_exe in frontend/settings.toml.")
        self.matlab_exe = exe
        video_path = Path(video) if Path(video).is_absolute() else io.ROOT / video
        if not video_path.is_file():
            raise FileNotFoundError(f"Video file not found: {video_path}")
        stamp = time.strftime("%Y%m%d_%H%M%S")
        run_dir = io.RUNS / f"{prefix}_{re.sub(r'[^A-Za-z0-9_-]', '_', video_path.stem)}_{stamp}"
        run_dir.mkdir(parents=True)
        run_cfg = {s: dict(v) for s, v in cfg.items()}
        run_cfg["source"] = {"mode": "file", "path": str(video), "loop": False}
        (run_dir / "config.json").write_text(json.dumps(run_cfg, indent=2), encoding="utf-8")
        (run_dir / "meta.json").write_text(json.dumps(
            {"kind": kind, "video": str(video), "started": stamp}), encoding="utf-8")
        q = lambda p: str(p).replace("'", "''")           # MATLAB single-quoted string
        command = "addpath('backend'); " + matlab_call(q(video_path), q(run_dir.as_posix()))
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        self._close(self._eval_logs)
        out = open(LOG_DIR / "eval_stdout.txt", "w", encoding="utf-8")
        err = open(LOG_DIR / "eval_stderr.txt", "w", encoding="utf-8")
        self._eval_logs = [out, err]
        self.eval_proc = subprocess.Popen([exe, "-batch", command], cwd=str(io.ROOT), stdout=out,
                                          stderr=err, stdin=subprocess.DEVNULL, creationflags=self._flags())
        power.keep_full_speed(self.eval_proc.pid)
        self.eval_dir = run_dir
        self.eval_started = time.time()
        _register("eval", self.eval_proc, dir=str(run_dir))
        return run_dir

    def eval_is_ablation(self) -> bool:
        return self.eval_dir is not None and self.eval_dir.name.startswith("ablation_")

    def eval_succeeded(self) -> bool:
        """The finished job wrote its result (eval.csv, or every ablation variant)."""
        if self.eval_dir is None:
            return False
        if self.eval_is_ablation():
            prog = io.read_json(self.eval_dir / "progress.json") or {}
            return bool(prog.get("total")) and prog.get("done") == prog.get("total")
        return (self.eval_dir / "eval.csv").is_file()

    def cancel_eval(self) -> None:
        if self.eval_running():
            _kill_tree(self.eval_proc)
        self._close(self._eval_logs)
        _unregister("eval")

    # ============================================================ helpers
    @staticmethod
    def _flags() -> int:
        return subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0

    def _kill_tree(self) -> None:          # kept for the existing tests
        _kill_tree(self.proc)

    @staticmethod
    def _close(files: list) -> None:
        for f in files:
            try:
                f.close()
            except OSError:
                pass
        files.clear()

    def _close_logs(self) -> None:
        self._close(self._logs)
        self._close(self._grabber_logs)
        self._close(self._eval_logs)
