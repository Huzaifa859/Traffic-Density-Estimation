"""Live state hub: the only reader of the backend's output files while the server runs.

One background task polls status.json, the four JPEGs, history.csv and
ingest_status.json, keeps the newest of each in memory and pushes changes to
every connected browser over a WebSocket. Browsers never read the files
themselves, so more open tabs do not mean more file reads (on Windows a file
being read cannot be replaced, see backend/writeOutputs.m).
"""
from __future__ import annotations

import asyncio
import contextlib
import time
from datetime import datetime
from pathlib import Path

from fastapi import WebSocket

from .core import C, io, manager

POLL_S = 0.15              # how often the files are checked
HEARTBEAT_S = 1.0          # a message at least this often, so clients can show "connected"
HISTORY_ROWS = 300         # SPEC 7.1: the chart shows the last 300 history rows
HISTORY_MIN_GAP_S = 1.0    # history.csv is re-read at most once a second
STALE_AFTER_S = 5          # SPEC 7.1: "Backend not responding" after this
ACTIVE_STATES = ("starting", "bootstrapping", "running", "paused")
VALUE_KEYS = ("frame_idx", "fps", "occupancy_raw", "occupancy_smooth", "label", "blob_count",
              "bg_age_s", "video_t", "video_duration", "overlay", "zones", "traffic")


def exit_text(code: int | None) -> str:
    """Readable process exit code (Windows reports a killed process as 4294967295)."""
    if code is None:
        return "unknown"
    if code in (4294967295, -1):
        return "-1 (terminated)"
    return str(code)


def _key(path: Path) -> tuple[int, int] | None:
    try:
        s = path.stat()
    except OSError:
        return None
    return s.st_mtime_ns, s.st_size


class LiveHub:
    def __init__(self) -> None:
        self.clients: set[WebSocket] = set()
        self.frames: dict[str, tuple[int, bytes]] = {}
        self._frame_keys: dict[str, tuple[int, int] | None] = {}
        self._frame_version = 0
        self.history: list[dict] = []
        self.history_version = 0
        self._history_key: tuple[int, int] | None = None
        self._history_read_at = 0.0
        self._cfg_key: tuple[int, int] | None = None
        self._cfg: dict | None = None
        self._last_values: dict = {}
        self.live: dict = {}
        self._task: asyncio.Task | None = None

    # ------------------------------------------------------------ lifecycle
    def start(self) -> None:
        if self._task is None:
            self._task = asyncio.create_task(self._run())

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._task
            self._task = None

    async def _run(self) -> None:
        last_sent, last_payload, last_history = 0.0, None, -1
        while True:
            try:
                payload = await asyncio.to_thread(self.poll)
                self.live = payload
                now = time.monotonic()
                if payload != last_payload or now - last_sent >= HEARTBEAT_S:
                    await self.broadcast({"type": "live", **payload, "server_time": time.time()})
                    last_sent, last_payload = now, payload
                if self.history_version != last_history:
                    await self.broadcast({"type": "history", "rows": self.history,
                                          "version": self.history_version})
                    last_history = self.history_version
            except asyncio.CancelledError:
                raise
            except Exception as e:  # noqa: BLE001 - keep the hub alive; report to clients
                await self.broadcast({"type": "error", "message": f"Live update failed: {e}"})
            await asyncio.sleep(POLL_S)

    # ------------------------------------------------------------- clients
    async def connect(self, ws: WebSocket) -> None:
        await ws.accept()
        # The current state first, then join the broadcasts (an older broadcast
        # must not arrive before this snapshot).
        snapshot = await asyncio.to_thread(self.poll)
        await ws.send_json({"type": "live", **snapshot, "server_time": time.time()})
        await ws.send_json({"type": "history", "rows": self.history, "version": self.history_version})
        self.clients.add(ws)

    def disconnect(self, ws: WebSocket) -> None:
        self.clients.discard(ws)

    async def broadcast(self, msg: dict) -> None:
        dead = []
        for ws in list(self.clients):
            try:
                await ws.send_json(msg)
            except Exception:  # noqa: BLE001 - a closed tab
                dead.append(ws)
        for ws in dead:
            self.clients.discard(ws)

    def frame(self, name: str) -> bytes | None:
        item = self.frames.get(name)
        if item is None:                       # not polled yet (no client connected): read once
            data = io.read_bytes(io.SHARED / name)
            return data
        return item[1]

    # ----------------------------------------------------------------- poll
    def poll(self) -> dict:
        pm = manager()
        status = io.read_json(io.STATUS_PATH)
        self._poll_frames()
        self._poll_history()
        cfg = self._config()

        running = pm.is_running()
        grabber = pm.grabber_running()
        state = (status or {}).get("state")
        died = pm.proc is not None and not running and state not in ("stopped", "ended", "error")
        leftover = pm.proc is None and not running and state in ACTIVE_STATES and not pm.leftovers
        if pm.proc is not None and not running and grabber:
            pm.stop_grabber()                  # nothing reads the frames any more
            grabber = False

        age = None
        if status and status.get("timestamp"):
            try:
                age = (datetime.now() - datetime.fromisoformat(status["timestamp"])).total_seconds()
            except (TypeError, ValueError):
                age = None
        values = self._values(status, state, died)

        ingest = None
        if cfg and cfg["source"]["mode"] == "live":
            ingest = io.read_json(io.INGEST_STATUS_PATH) or {}
            ingest = {k: ingest.get(k) for k in ("state", "fps", "last_frame_ts", "message")}
            if pm.grabber is not None and not grabber and ingest.get("state") != "ended":
                ingest["grabber_exited"] = exit_text(pm.grabber_exit_code())

        return {
            "status": status,
            "values": values,
            "process": {
                "running": running,
                "grabber_running": grabber,
                "died": died,
                "leftover_status": leftover,
                "stale_s": round(age, 1) if (age is not None and running and state in ("running", "paused")
                                             and age > STALE_AFTER_S) else None,
                "exit_code": exit_text(pm.exit_code()) if died else None,
                "log_tail": pm.stderr_tail() if (died or state == "error") else "",
            },
            "leftovers": pm.leftover_summary(),
            "frames": {name: v for name, (v, _) in self.frames.items()},
            "history_version": self.history_version,
            "config": self._config_summary(cfg),
            "ingest": ingest,
            "job": self._job(),
        }

    def _poll_frames(self) -> None:
        for name in io.IMAGE_NAMES:
            path = io.SHARED / name
            key = _key(path)
            if key == self._frame_keys.get(name):
                continue
            self._frame_keys[name] = key
            if key is None:
                self.frames.pop(name, None)
                continue
            data = io.read_bytes(path)
            if data:
                self._frame_version += 1
                self.frames[name] = (self._frame_version, data)
            else:
                self._frame_keys[name] = None  # mid-swap: try again next poll

    def _poll_history(self) -> None:
        key = _key(io.HISTORY_PATH)
        now = time.monotonic()
        if key == self._history_key or now - self._history_read_at < HISTORY_MIN_GAP_S:
            return
        self._history_read_at = now
        self._history_key = key
        df = io.read_history(last_n=HISTORY_ROWS) if key else None
        rows = [] if df is None else [
            {"t": r.timestamp.isoformat() if hasattr(r.timestamp, "isoformat") else str(r.timestamp),
             "raw": float(r.occupancy_raw), "smooth": float(r.occupancy_smooth), "label": str(r.label)}
            for r in df.itertuples(index=False)]
        if rows != self.history:
            self.history = rows
            self.history_version += 1

    def _config(self) -> dict | None:
        key = _key(io.CONFIG_PATH)
        if key != self._cfg_key:
            self._cfg_key = key
            self._cfg = C.load()[0] if key else None
        return self._cfg

    @staticmethod
    def _config_summary(cfg: dict | None) -> dict | None:
        if cfg is None:
            return None
        return {"mode": cfg["source"]["mode"], "path": io.mask_url(str(cfg["source"]["path"])),
                "loop": bool(cfg["source"]["loop"]), "run_id": cfg["run"]["id"],
                "low_max": cfg["density"]["low_max"], "high_min": cfg["density"]["high_min"]}

    def _values(self, status: dict | None, state: str | None, died: bool) -> dict:
        """Numbers to show: during a recalibration or re-bootstrap the status has no
        values, so this run's last ones are kept instead of zeros."""
        s = status or {}
        if state in ("running", "paused"):
            self._last_values = {"run_id": s.get("run_id"), **{k: s.get(k) for k in VALUE_KEYS}}
        elif (state in ("bootstrapping", "starting") or died) and \
                self._last_values.get("run_id") == s.get("run_id"):
            return {k: self._last_values.get(k) for k in VALUE_KEYS}
        return {k: s.get(k) for k in VALUE_KEYS}

    @staticmethod
    def _job() -> dict | None:
        pm = manager()
        if pm.eval_proc is None or pm.eval_dir is None:
            return None
        running = pm.eval_running()
        info = {"kind": "ablation" if pm.eval_is_ablation() else "evaluation",
                "name": pm.eval_dir.name, "running": running,
                "elapsed_s": int(time.time() - (pm.eval_started or time.time())),
                "progress": None, "succeeded": None, "exit_code": None, "log_tail": ""}
        if pm.eval_is_ablation():
            info["progress"] = io.read_json(pm.eval_dir / "progress.json")
        if not running:
            info["succeeded"] = pm.eval_succeeded()
            if not info["succeeded"]:
                info["exit_code"] = exit_text(pm.eval_exit_code())
                info["log_tail"] = pm.eval_stderr_tail()
        return info


hub = LiveHub()
