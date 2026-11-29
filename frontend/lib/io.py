"""Reading and writing the shared/ folder files (docs/SPEC.md section 4).

The backend replaces its output files atomically, but on Windows a read can
still hit the instant of a swap (file briefly missing or locked). A stress
test on the real backend saw this on about 0.2% of reads, so every read here
retries a few times and returns None instead of raising.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import time
from datetime import datetime
from pathlib import Path

import pandas as pd

# Repository root. TRAFFIC_ROOT overrides it (used by the tests).
ROOT = Path(os.environ.get("TRAFFIC_ROOT", Path(__file__).resolve().parents[2]))
SHARED = ROOT / "shared"
VIDEOS = ROOT / "data" / "videos"
CONFIG_PATH = SHARED / "config.json"
STATUS_PATH = SHARED / "status.json"
HISTORY_PATH = SHARED / "history.csv"
COMMAND_PATH = SHARED / "command.txt"
RUNS = SHARED / "runs"
LIVE_DIR = SHARED / "live"
INGEST_STATUS_PATH = SHARED / "ingest_status.json"
INGEST_STOP_PATH = SHARED / "ingest.stop"
IMAGE_NAMES = ("annotated.jpg", "background.jpg", "mask.jpg", "processed.jpg")
RUN_FILES = ("status.json", "history.csv", "config.json") + IMAGE_NAMES

# SPEC 4.4: retry a swap-in-progress file up to 5 times, 5 ms apart.
RETRIES = 5
RETRY_DELAY_S = 0.005


def read_bytes(path: Path) -> bytes | None:
    """File content, or None if it stays missing/locked through the retries."""
    for _ in range(RETRIES):
        try:
            return Path(path).read_bytes()
        except (FileNotFoundError, PermissionError):
            time.sleep(RETRY_DELAY_S)
    return None


def read_json(path: Path) -> dict | None:
    """Parsed JSON object, or None if missing, locked or not valid JSON."""
    for _ in range(RETRIES):
        data = read_bytes(path)
        if data is None:
            return None
        try:
            value = json.loads(data.decode("utf-8"))
            return value if isinstance(value, dict) else None
        except (json.JSONDecodeError, UnicodeDecodeError):
            time.sleep(RETRY_DELAY_S)
    return None


TAIL_BYTES_PER_ROW = 120      # history.csv rows are about 60 bytes; read generously


def _read_tail(path: Path, last_n: int) -> bytes | None:
    """Header line plus roughly the last last_n lines, without reading the whole file.

    The Live Monitor asks for the last 300 rows twice a second; on a long run
    history.csv keeps growing, so only its end is read.
    """
    want = (last_n + 2) * TAIL_BYTES_PER_ROW
    for _ in range(RETRIES):
        try:
            with open(path, "rb") as f:
                header = f.readline()
                size = f.seek(0, os.SEEK_END)
                if size <= len(header) + want:
                    f.seek(0)
                    return f.read()
                f.seek(size - want)
                chunk = f.read()
            parts = chunk.split(b"\n", 1)                      # drop the partial first line
            return header + (parts[1] if len(parts) == 2 else b"")
        except (FileNotFoundError, PermissionError):
            time.sleep(RETRY_DELAY_S)
    return None


def read_history(path: Path = HISTORY_PATH, last_n: int | None = None) -> pd.DataFrame | None:
    """history.csv as a DataFrame (optionally only the last rows), or None."""
    for _ in range(RETRIES):
        data = _read_tail(path, last_n) if last_n else read_bytes(path)
        if data is None:
            return None
        try:
            from io import BytesIO

            df = pd.read_csv(BytesIO(data))
            df["timestamp"] = pd.to_datetime(df["timestamp"], errors="coerce")
            return df.tail(last_n).reset_index(drop=True) if last_n else df
        except (pd.errors.ParserError, pd.errors.EmptyDataError, KeyError, UnicodeDecodeError):
            time.sleep(RETRY_DELAY_S)
    return None


def write_text_atomic(path: Path, text: str) -> None:
    """Write to a temp file, then os.replace it over path (retrying while locked)."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    last_error: Exception | None = None
    for _ in range(RETRIES):
        try:
            os.replace(tmp, path)
            return
        except PermissionError as e:  # the backend is reading it right now
            last_error = e
            time.sleep(RETRY_DELAY_S)
    raise OSError(f"Could not replace {path}: {last_error}")


PLAIN_COMMANDS = ("stop", "recalibrate", "pause", "resume", "overlay on", "overlay off")


def write_command(word: str) -> None:
    """command.txt holds one command per write (SPEC 4.2).

    stop and recalibrate are the SPEC's; pause, resume, overlay on/off and
    "seek <seconds>" are the Live Monitor's playback extension (README).
    """
    parts = word.split()
    ok = word in PLAIN_COMMANDS or (len(parts) == 2 and parts[0] == "seek" and _is_seconds(parts[1]))
    if not ok:
        raise ValueError(f"Unknown command {word!r}")
    write_text_atomic(COMMAND_PATH, word)


def _is_seconds(text: str) -> bool:
    try:
        return float(text) >= 0
    except ValueError:
        return False


def archive_outputs(shared: Path = SHARED) -> Path | None:
    """Move the previous run's files into shared/runs/<run_id>/ (SPEC 4.5).

    The run id comes from the old status.json; without one a timestamp is
    used. config.json is copied (not moved) so its settings are kept with
    the run and remain the current config. Returns the archive folder, or
    None if there was nothing to archive.
    """
    shared = Path(shared)
    present = [n for n in RUN_FILES if (shared / n).exists() and n != "config.json"]
    if not present:
        return None
    status = read_json(shared / "status.json") or {}
    run_id = str(status.get("run_id") or "") or datetime.now().strftime("previous_%Y%m%d_%H%M%S")
    if run_id == "unknown":
        run_id = datetime.now().strftime("unknown_%Y%m%d_%H%M%S")
    dest = shared / "runs" / run_id
    suffix = 1
    while dest.exists():
        suffix += 1
        dest = shared / "runs" / f"{run_id}_{suffix}"
    dest.mkdir(parents=True)
    for name in present:
        for _ in range(RETRIES):
            try:
                shutil.move(str(shared / name), str(dest / name))
                break
            except PermissionError:
                time.sleep(RETRY_DELAY_S)
    if (shared / "config.json").exists():
        cfg = read_json(shared / "config.json")
        if cfg and cfg.get("source", {}).get("mode") == "live":
            # A stream URL may hold a password: archive a masked copy.
            cfg["source"]["path"] = mask_url(str(cfg["source"].get("path", "")))
            (dest / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        else:
            shutil.copy2(shared / "config.json", dest / "config.json")
    return dest


def mask_url(text: str) -> str:
    """Hide the password in scheme://user:password@host (and a bare user@host's user)."""
    return re.sub(r"(?P<scheme>[a-zA-Z][a-zA-Z0-9+.-]*://)(?P<user>[^/@:\s]+)(:[^/@\s]*)?@",
                  lambda m: f"{m.group('scheme')}{m.group('user')}:***@", text)


def list_runs(shared: Path = SHARED) -> list[dict]:
    """Runs with data, newest first.

    Each item: name (shown to the user), path (folder), kind ("history" for a
    backend run, "eval" for an offline evaluation), data (CSV path), config
    (dict or {}), mode ("file"/"live"/""), current (True for the not yet
    archived outputs in shared/).
    """
    shared = Path(shared)
    found = []
    candidates = [(shared, True)] + [(p, False) for p in sorted((shared / "runs").glob("*")) if p.is_dir()]
    for folder, current in candidates:
        if (folder / "eval.csv").is_file():
            kind, data = "eval", folder / "eval.csv"
        elif (folder / "history.csv").is_file():
            kind, data = "history", folder / "history.csv"
        else:
            continue
        cfg = read_json(folder / "config.json") or {}
        status = read_json(folder / "status.json") or {}
        name = f"{status.get('run_id', folder.name)} (current run)" if current else folder.name
        found.append({"name": name, "path": folder, "kind": kind, "data": data, "config": cfg,
                      "mode": cfg.get("source", {}).get("mode", ""), "current": current,
                      "mtime": data.stat().st_mtime})
    return sorted(found, key=lambda r: r["mtime"], reverse=True)


def list_ground_truth(folder: Path = ROOT / "data" / "groundtruth") -> list[Path]:
    return sorted(Path(folder).glob("*.csv")) if Path(folder).is_dir() else []


def list_videos(folder: Path = VIDEOS) -> list[Path]:
    """Video files in data/videos, sorted by name."""
    exts = {".mp4", ".avi", ".mov", ".mkv", ".m4v", ".wmv"}
    if not Path(folder).is_dir():
        return []
    return sorted(p for p in Path(folder).iterdir() if p.suffix.lower() in exts)


def list_ablations(shared: Path = SHARED) -> list[dict]:
    """Ablation runs (backend/runAblation), newest first.

    Each item: name, path, video, progress ({"done", "total", "current"}),
    variants (list of {"name", "description", "data"}) where data is the
    variant's eval.csv path or None while it has not finished.
    """
    found = []
    folders = (Path(shared) / "runs").glob("ablation_*")
    for folder in sorted(folders, key=lambda f: f.name[-15:], reverse=True):   # ..._YYYYMMDD_HHMMSS
        meta = read_json(folder / "ablation.json")
        if not folder.is_dir() or not meta:
            continue
        variants = meta.get("variants") or []
        if isinstance(variants, dict):              # MATLAB encodes a 1-element array as an object
            variants = [variants]
        items = []
        for v in variants:
            csv = folder / str(v.get("name", "")) / "eval.csv"
            items.append({"name": v.get("name", ""), "description": v.get("description", ""),
                          "data": csv if csv.is_file() else None})
        found.append({"name": folder.name, "path": folder, "video": meta.get("video", ""),
                      "progress": read_json(folder / "progress.json") or {}, "variants": items})
    return found
