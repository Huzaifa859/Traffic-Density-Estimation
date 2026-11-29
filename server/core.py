"""Shared state for the web server: the existing Python logic, one process manager.

The server reuses frontend/lib (config rules, file contract, process
management, evaluation metrics) unchanged, so the web UI and the Streamlit
UI behave the same while both exist. MATLAB and the file contract in
docs/SPEC.md section 4 are not touched.
"""
from __future__ import annotations

import sys
import threading
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
_LIB_PARENT = REPO / "frontend"
if str(_LIB_PARENT) not in sys.path:
    sys.path.insert(0, str(_LIB_PARENT))

from lib import config as C  # noqa: E402
from lib import io  # noqa: E402
from lib import metrics as M  # noqa: E402
from lib import process  # noqa: E402
from lib.process import ProcessManager, grabber_type  # noqa: E402

__all__ = ["C", "io", "M", "process", "manager", "ProcessManager", "grabber_type", "REPO",
           "resolve", "rel", "source_problems", "missing_video", "run_lock"]

_manager: ProcessManager | None = None
_manager_lock = threading.Lock()
# Start/stop and similar actions are serialized: two browser tabs pressing
# Start at the same moment must not launch two MATLAB processes.
run_lock = threading.Lock()


def manager() -> ProcessManager:
    """The one ProcessManager of this server (Streamlit kept it in st.cache_resource)."""
    global _manager
    with _manager_lock:
        if _manager is None:
            _manager = ProcessManager()
        return _manager


def resolve(path: str) -> Path:
    p = Path(path)
    return p if p.is_absolute() else io.ROOT / p


def rel(p: Path) -> str:
    """Project-relative path with forward slashes when possible (as config.json stores it)."""
    try:
        return p.relative_to(io.ROOT).as_posix()
    except ValueError:
        return str(p)


URL_SCHEMES = {"ipcam": ("http://", "https://"), "hls": ("http://", "https://"),
               "youtube": ("http://", "https://"), "rtsp": ("rtsp://", "rtsps://")}


def source_problems(kind: str, path: str) -> list[str]:
    """Problems with a source before saving (Setup page rules).

    kind: "file" (MATLAB reads a video), "file_live" (a video played through
    the grabber), "webcam", "ipcam", "rtsp", "hls" or "youtube".
    """
    path = str(path or "").strip()
    if not path:
        return []
    if kind in ("file", "file_live"):
        return [] if resolve(path).is_file() else [f"File not found: {resolve(path)}"]
    if kind == "webcam":
        return [] if path.isdigit() else ["The webcam index must be a whole number."]
    schemes = URL_SCHEMES.get(kind)
    if schemes is None:
        return [f"Unknown source type {kind!r}."]
    if not path.lower().startswith(schemes):
        return [f"The URL should start with {' or '.join(schemes)}."]
    if kind == "youtube" and not any(s in path.lower() for s in ("youtube.com/", "youtu.be/")):
        return ["That does not look like a YouTube link."]
    return []


def source_kind(cfg: dict) -> str:
    """The Setup source type of a config (config.json stores only mode and path)."""
    path = str(cfg["source"]["path"]).strip()
    if cfg["source"]["mode"] == "file":
        return "file"
    try:
        t = grabber_type(path)
    except ValueError:
        return "ipcam"
    return "file_live" if t == "file" else t


def missing_video(cfg: dict) -> str | None:
    """Path of the configured video file if it does not exist (file sources only)."""
    path = str(cfg["source"]["path"]).strip()
    if cfg["source"]["mode"] == "live":
        try:
            if grabber_type(path) != "file":
                return None
        except ValueError:
            return path
    p = resolve(path)
    return None if p.is_file() else str(p)
