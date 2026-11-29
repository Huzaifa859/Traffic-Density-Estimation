"""REST API for the web UI. All logic comes from frontend/lib; this is a thin layer."""
from __future__ import annotations

import copy
import math
import threading
import time
from pathlib import Path

import cv2
import numpy as np
import pandas as pd
from fastapi import APIRouter, HTTPException, Query
from fastapi.responses import FileResponse, Response
from pydantic import BaseModel

from .core import C, M, io, manager, missing_video, rel, resolve, run_lock, source_kind, source_problems
from .live import hub

router = APIRouter(prefix="/api")

SOURCE_KINDS = [
    {"kind": "file", "label": "Video file", "group": "file",
     "hint": "MATLAB reads the video directly."},
    {"kind": "file_live", "label": "Video file as a simulated live stream", "group": "live",
     "hint": "The grabber plays the file in real time like a camera (demo fallback)."},
    {"kind": "ipcam", "label": "Phone IP camera (IP Webcam app)", "group": "live",
     "placeholder": "http://192.168.1.20:8080/video", "hint": "Phone and laptop on the same Wi-Fi or hotspot."},
    {"kind": "rtsp", "label": "RTSP stream", "group": "live",
     "placeholder": "rtsp://user:password@192.168.1.30:554/stream1", "hint": "Only cameras you are allowed to use."},
    {"kind": "hls", "label": "HLS stream (.m3u8)", "group": "live",
     "placeholder": "https://example.org/live/camera.m3u8", "hint": "Find it with F12 > Network > filter m3u8."},
    {"kind": "youtube", "label": "YouTube live", "group": "live",
     "placeholder": "https://www.youtube.com/watch?v=...", "hint": "Best effort: YouTube changes can break stream lookup."},
    {"kind": "webcam", "label": "Webcam", "group": "live",
     "hint": "For pipeline testing only, for example pointed at a screen playing traffic video."},
]
KINDS = {k["kind"] for k in SOURCE_KINDS}
MAX_FRAME_WIDTH = 1280          # SPEC 0: a display downscale to at most 1280 px is allowed
MAX_SERIES_POINTS = 1500        # chart points sent for a run


# ---------------------------------------------------------------- helpers
def plain(obj):
    """JSON-safe copy: numpy scalars to Python, NaN/inf to None, Paths to str."""
    if isinstance(obj, dict):
        return {str(k): plain(v) for k, v in obj.items()}
    if isinstance(obj, (list, tuple)):
        return [plain(v) for v in obj]
    if isinstance(obj, (np.integer,)):
        return int(obj)
    if isinstance(obj, (np.floating, float)):
        v = float(obj)
        return v if math.isfinite(v) else None
    if isinstance(obj, np.bool_):
        return bool(obj)
    if isinstance(obj, Path):
        return str(obj)
    if isinstance(obj, pd.Timestamp):
        return obj.isoformat()
    return obj


def bad(status: int, message: str):
    raise HTTPException(status_code=status, detail=message)


def jpeg(img: np.ndarray, max_width: int = MAX_FRAME_WIDTH, quality: int = 88) -> bytes:
    h, w = img.shape[:2]
    if w > max_width:
        img = cv2.resize(img, (max_width, round(h * max_width / w)), interpolation=cv2.INTER_AREA)
    ok, buf = cv2.imencode(".jpg", img, [cv2.IMWRITE_JPEG_QUALITY, quality])
    return buf.tobytes() if ok else b""


_frame_cache: dict[tuple[str, int, int], bytes] = {}
_video_info_cache: dict[tuple[str, int], dict] = {}


def first_frame_jpeg(path: Path, max_width: int) -> bytes | None:
    """First frame of a video file as JPEG (OpenCV decode only, no processing)."""
    key = (str(path), path.stat().st_mtime_ns, max_width)
    if key not in _frame_cache:
        cap = cv2.VideoCapture(str(path))
        try:
            ok, frame = cap.read()
        finally:
            cap.release()
        if not ok or frame is None:
            return None
        _frame_cache[key] = jpeg(frame, max_width)
    return _frame_cache[key]


def video_info(path: Path) -> dict:
    key = (str(path), path.stat().st_mtime_ns)
    if key not in _video_info_cache:
        cap = cv2.VideoCapture(str(path))
        try:
            fps = cap.get(cv2.CAP_PROP_FPS) or 0
            n = cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0
            w, h = cap.get(cv2.CAP_PROP_FRAME_WIDTH), cap.get(cv2.CAP_PROP_FRAME_HEIGHT)
        finally:
            cap.release()
        _video_info_cache[key] = {"duration_s": round(n / fps, 1) if fps else None,
                                  "fps": round(fps, 2) if fps else None,
                                  "width": int(w) or None, "height": int(h) or None}
    return _video_info_cache[key]


def find_run(run_id: str) -> dict:
    for r in io.list_runs():
        if (r["current"] and run_id == "current") or (not r["current"] and r["path"].name == run_id):
            return r
    bad(404, f"Run {run_id} not found.")


def run_meta(r: dict) -> dict:
    cfg = C.merge_defaults(r["config"])
    return {"id": "current" if r["current"] else r["path"].name, "name": r["name"], "kind": r["kind"],
            "mode": r["mode"] or "file", "current": r["current"], "mtime": r["mtime"],
            "source": io.mask_url(str(cfg["source"]["path"])),
            "low_max": cfg["density"]["low_max"], "high_min": cfg["density"]["high_min"]}


def run_frame(r: dict) -> tuple[pd.DataFrame | None, str]:
    if r["kind"] == "eval":
        return M.read_predictions(r["data"]), "t_s"
    return io.read_history(r["data"]), "timestamp"


def ground_truth(name: str | None, csv_text: str | None):
    if csv_text:
        gt, problems = M.read_ground_truth(csv_text.encode("utf-8"))
        label = "uploaded file"
    elif name:
        files = {p.name: p for p in io.list_ground_truth()}
        if name not in files:
            bad(404, f"Label file {name} not found in data/groundtruth.")
        gt, problems = M.read_ground_truth(files[name])
        label = name
    else:
        return None, None
    if problems:
        bad(400, " ".join(problems))
    return gt, label


# ------------------------------------------------------------- live / run
class SeekBody(BaseModel):
    seconds: float


class OverlayBody(BaseModel):
    on: bool


def command(action, *args) -> dict:
    try:
        action(*args)
    except RuntimeError as e:
        bad(409, str(e))
    return {"ok": True}


@router.get("/frames/{name}")
def frame(name: str):
    if name not in io.IMAGE_NAMES:
        bad(404, "Unknown image.")
    data = hub.frame(name)
    if not data:
        bad(404, "No image yet.")
    return Response(data, media_type="image/jpeg", headers={"Cache-Control": "no-store"})


@router.get("/history")
def history():
    return {"rows": hub.history, "version": hub.history_version}


@router.post("/run/start")
def run_start():
    with run_lock:
        pm = manager()
        if pm.is_running():
            bad(409, "A run is already going.")
        if pm.leftovers:
            bad(409, "Processes from an earlier session are still running. Keep or stop them first.")
        if not io.CONFIG_PATH.exists():
            bad(400, "No settings saved yet. Open Setup, choose a video and draw the road area.")
        cfg, problems = C.load()
        if problems:
            bad(400, "Fix the settings in Setup first: " + "; ".join(problems))
        missing = missing_video(cfg)
        if missing:
            bad(400, f"Video file not found: {missing}. Choose another one in Setup.")
        if pm.grabber_running():
            pm.stop_grabber()
        run_cfg = copy.deepcopy(cfg)
        run_cfg["run"] = {"id": C.new_run_id()}
        archived = io.archive_outputs()
        try:
            C.save(run_cfg)
            if run_cfg["source"]["mode"] == "live":
                pm.start_grabber(run_cfg["source"]["path"], bool(run_cfg["source"]["loop"]))
                if not pm.wait_for_frame():
                    problem = pm.ingest_problem()
                    pm.stop_grabber()
                    bad(502, f"No frame from the live source within 20 s: {problem}")
            pm.start()
        except HTTPException:
            raise
        except Exception as e:  # noqa: BLE001 - reported to the UI
            if pm.grabber_running() and not pm.is_running():
                pm.stop_grabber()
            bad(500, io.mask_url(str(e)))
        return {"run_id": run_cfg["run"]["id"], "archived": archived.name if archived else None}


@router.post("/run/stop")
def run_stop():
    with run_lock:
        pm = manager()
        how = pm.stop()
        pm.stop_grabber()
        return {"result": how}


@router.post("/run/recalibrate")
def run_recalibrate():
    return command(manager().recalibrate)


@router.post("/run/pause")
def run_pause():
    return command(manager().pause)


@router.post("/run/resume")
def run_resume():
    return command(manager().resume)


@router.post("/run/seek")
def run_seek(body: SeekBody):
    if body.seconds < 0:
        bad(400, "Seconds must not be negative.")
    return command(manager().seek, body.seconds)


@router.post("/run/overlay")
def run_overlay(body: OverlayBody):
    return command(manager().set_overlay, body.on)


@router.post("/leftovers/{action}")
def leftovers(action: str):
    pm = manager()
    if action == "keep":
        pm.adopt_leftovers()
    elif action == "stop":
        pm.stop_leftovers()
    else:
        bad(404, "Unknown action.")
    return {"ok": True}


# ------------------------------------------------------------------ setup
class SourceBody(BaseModel):
    kind: str
    path: str
    loop: bool = True


class ConfigBody(BaseModel):
    config: dict
    kind: str


class PathBody(BaseModel):
    path: str


@router.get("/schema")
def schema():
    sections: dict[str, dict] = {}
    for p in C.PARAMS:
        sec = sections.setdefault(p.section, {"key": p.section, "title": C.SECTION_TITLES.get(p.section, p.section),
                                              "params": []})
        sec["params"].append({"section": p.section, "key": p.key, "label": p.label, "kind": p.kind,
                              "min": p.lo, "max": p.hi, "step": p.step, "choices": list(p.choices),
                              "help": p.help, "extension": (p.section, p.key) in C.EXTENSIONS,
                              "default": C.DEFAULTS[p.section][p.key]})
    return {"sections": list(sections.values()), "sources": SOURCE_KINDS}


@router.get("/config")
def get_config():
    if not io.CONFIG_PATH.exists():
        cfg, problems = C.defaults(), []
    else:
        cfg, problems = C.load()
    return {"config": cfg, "problems": problems, "kind": source_kind(cfg), "saved": io.CONFIG_PATH.exists()}


@router.post("/config/for-source")
def config_for_source(body: PathBody):
    """The settings saved for a source (Setup loads them when the source changes)."""
    saved = get_config()["config"]
    applied, found_settings, found_roi = C.apply_settings(saved, body.path)
    return {"config": applied, "found_settings": found_settings, "found_roi": found_roi}


def _prepared(body: ConfigBody) -> tuple[dict, list[str]]:
    if body.kind not in KINDS:
        bad(400, f"Unknown source type {body.kind!r}.")
    cfg = C.merge_defaults(body.config)
    cfg["source"]["mode"] = "file" if body.kind == "file" else "live"
    if body.kind != "file":
        cfg["source"]["loop"] = bool(cfg["source"].get("loop", True)) if body.kind == "file_live" else True
    current = get_config()["config"]
    cfg["run"] = current["run"]
    problems = source_problems(body.kind, cfg["source"]["path"]) + C.validate(cfg)
    return cfg, problems


@router.post("/config/validate")
def validate_config(body: ConfigBody):
    return {"problems": _prepared(body)[1]}


@router.put("/config")
def save_config(body: ConfigBody):
    cfg, problems = _prepared(body)
    if problems:
        bad(400, " ".join(problems))
    C.save(cfg, remember=True)
    return {"config": cfg, "kind": body.kind}


@router.get("/videos")
def videos():
    out = []
    for p in io.list_videos():
        item = {"path": rel(p), "name": p.name, "size_mb": round(p.stat().st_size / 1e6, 1),
                "has_settings": C.settings_for(rel(p)) is not None}
        item.update(video_info(p))
        out.append(item)
    return {"videos": out}


@router.post("/videos/select")
def select_video(body: PathBody):
    """Switch the configured source to a video file, with that video's own settings."""
    with run_lock:
        pm = manager()
        if pm.is_running() or pm.grabber_running():
            bad(409, "Stop the run before switching video.")
        if not resolve(body.path).is_file():
            bad(404, f"Video file not found: {body.path}")
        cfg = get_config()["config"]
        new, found = C.switch_video(cfg, body.path)
        C.save(new)
        return {"roi_found": found, "config": new}


@router.get("/sources/frame")
def source_frame(path: str = Query(...), max_width: int = Query(MAX_FRAME_WIDTH, ge=64, le=MAX_FRAME_WIDTH)):
    p = resolve(path)
    if not p.is_file():
        bad(404, f"File not found: {p}")
    data = first_frame_jpeg(p, max_width)
    if not data:
        bad(422, f"Could not read a frame from {path}.")
    return Response(data, media_type="image/jpeg", headers={"Cache-Control": "max-age=3600"})


_snapshots: dict[str, bytes] = {}
_snapshot_lock = threading.Lock()


@router.post("/sources/snapshot")
def source_snapshot(body: SourceBody):
    if body.kind in ("file", "file_live"):
        bad(400, "Video files need no snapshot; their first frame is used.")
    problems = source_problems(body.kind, body.path)
    if problems:
        bad(400, " ".join(problems))
    with _snapshot_lock:
        try:
            data, problem = manager().snapshot(body.path, body.loop)
        except ValueError as e:
            data, problem = None, str(e)
        if not data:
            bad(502, f"No frame from the live source: {io.mask_url(problem)}")
        _snapshots["latest"] = data
    return {"url": f"/api/sources/snapshot.jpg?v={time.time_ns()}"}


@router.get("/sources/snapshot.jpg")
def snapshot_image():
    data = _snapshots.get("latest")
    if not data:
        bad(404, "No snapshot yet.")
    return Response(data, media_type="image/jpeg", headers={"Cache-Control": "no-store"})


# ------------------------------------------------------------------- runs
@router.get("/runs")
def runs():
    return {"runs": [run_meta(r) for r in io.list_runs()]}


@router.get("/runs/{run_id}")
def run_detail(run_id: str):
    r = find_run(run_id)
    df, time_col = run_frame(r)
    if df is None or df.empty:
        return {"run": run_meta(r), "summary": None, "series": [], "time": time_col}
    summary = M.summarize(df, time_col)
    step = max(1, math.ceil(len(df) / MAX_SERIES_POINTS))
    part = df.iloc[::step]
    col = lambda name: part[name] if name in part.columns else pd.Series([None] * len(part), index=part.index)
    series = [{"t": (t.isoformat() if hasattr(t, "isoformat") else t), "smooth": s, "raw": raw, "label": lab,
               "flow": flow, "speed": speed, "density": dens}
              for t, s, raw, lab, flow, speed, dens in zip(
                  part[time_col], part["occupancy_smooth"], col("occupancy_raw"), part["label"],
                  col("flow_per_min"), col("speed_kmh"), col("density_per_km"))]
    summary["traffic"] = traffic_summary(df)
    return plain({"run": run_meta(r), "summary": summary, "series": series, "time": time_col})


def traffic_summary(df: pd.DataFrame) -> dict | None:
    """Vehicle counting results of a run (counting extension), None when it was off."""
    if "vehicles_counted" not in df.columns or df["vehicles_counted"].notna().sum() == 0:
        return None
    num = lambda c: pd.to_numeric(df[c], errors="coerce") if c in df.columns else pd.Series(dtype=float)
    counted = num("vehicles_counted").dropna()
    return {"counted": int(counted.max() - counted.min()) if len(counted) > 1 else int(counted.iloc[-1]),
            "peak_flow": num("flow_per_min").max(), "mean_speed": num("speed_kmh").mean(),
            "mean_density": num("density_per_km").mean()}


@router.get("/runs/{run_id}/csv")
def run_csv(run_id: str):
    r = find_run(run_id)
    name = f"{'current_run' if r['current'] else r['path'].name}_{r['data'].name}"
    return FileResponse(r["data"], media_type="text/csv", filename=name)


# ------------------------------------------------------------- evaluation
class EvaluateBody(BaseModel):
    run: str
    groundtruth: str | None = None
    csv: str | None = None


class VideoBody(BaseModel):
    video: str


class TableBody(BaseModel):
    groundtruth: str | None = None


@router.get("/groundtruth")
def groundtruth():
    return {"files": [p.name for p in io.list_ground_truth()]}


@router.get("/evaluation/results")
def evaluation_results():
    """Results that can be scored: offline evaluations and live runs (approximate times)."""
    all_runs = io.list_runs()
    usable = [run_meta(r) for r in all_runs if r["kind"] == "eval" or r["mode"] == "live"]
    skipped = sum(1 for r in all_runs if r["kind"] == "history" and r["mode"] != "live")
    return {"results": usable, "file_runs_skipped": skipped}


@router.post("/evaluate")
def evaluate(body: EvaluateBody):
    r = find_run(body.run)
    gt, label = ground_truth(body.groundtruth, body.csv)
    if gt is None:
        bad(400, "Choose a label file or upload one.")
    cfg = C.merge_defaults(r["config"])
    low, high = cfg["density"]["low_max"], cfg["density"]["high_min"]
    pred = M.read_predictions(r["data"]) if r["kind"] == "eval" else \
        M.history_as_predictions(io.read_history(r["data"]))
    windows = M.window_table(pred, gt, low, high)
    scores = M.score(windows)
    if scores.windows_used == 0:
        bad(422, "None of the labelled windows overlap the predictions. Are the times in seconds of this clip?")
    sweep = M.threshold_sweep(pred, gt)
    best = sweep.iloc[0]
    current = sweep[(sweep.low_max == round(low)) & (sweep.high_min == round(high))]
    clip = Path(str(cfg["source"]["path"])).stem
    return plain({
        "run": run_meta(r), "label_file": label, "thresholds": {"low_max": low, "high_min": high},
        "label_file_matches": label == "uploaded file" or Path(label).stem == clip,
        "accuracy": scores.accuracy, "windows_used": scores.windows_used, "windows_skipped": scores.windows_skipped,
        "per_class": scores.per_class.to_dict("records"),
        "confusion": {"labels": list(M.LABELS), "matrix": scores.confusion.values.tolist()},
        "windows": windows.to_dict("records"),
        "sweep": {"cells": sweep.to_dict("records"),
                  "best": {"low_max": best.low_max, "high_min": best.high_min, "accuracy": best.accuracy,
                           "ties": int((sweep.accuracy == best.accuracy).sum())},
                  "current_plain": None if current.empty else current.iloc[0].accuracy},
        "live_run": r["kind"] != "eval",
    })


def _job_guard() -> None:
    pm = manager()
    if pm.eval_running():
        bad(409, "An evaluation or ablation is already running.")
    if pm.is_running():
        bad(409, "Stop the Live Monitor run first; both use MATLAB and would slow each other down.")
    if pm.leftovers:
        bad(409, "Processes from an earlier session are still running. Keep or stop them first.")


def _job_config() -> dict:
    cfg, problems = C.load()
    if problems:
        bad(400, "Fix the settings in Setup first: " + "; ".join(problems))
    return cfg


@router.post("/jobs/evaluation")
def start_evaluation(body: VideoBody):
    _job_guard()
    try:
        run_dir = manager().start_eval(body.video, _job_config())
    except (RuntimeError, FileNotFoundError) as e:
        bad(400, str(e))
    return {"name": run_dir.name}


@router.post("/jobs/ablation")
def start_ablation(body: VideoBody):
    _job_guard()
    try:
        run_dir = manager().start_ablation(body.video, _job_config())
    except (RuntimeError, FileNotFoundError) as e:
        bad(400, str(e))
    return {"name": run_dir.name}


@router.post("/jobs/cancel")
def cancel_job():
    manager().cancel_eval()
    return {"ok": True}


@router.get("/ablations")
def ablations():
    out = []
    for a in io.list_ablations():
        out.append({"name": a["name"], "video": a["video"], "progress": a["progress"],
                    "variants": [{"name": v["name"], "description": v["description"],
                                  "done": v["data"] is not None} for v in a["variants"]]})
    return {"ablations": out}


@router.post("/ablations/{name}/table")
def ablation_table(name: str, body: TableBody):
    found = next((a for a in io.list_ablations() if a["name"] == name), None)
    if found is None:
        bad(404, f"Ablation {name} not found.")
    base = C.merge_defaults(io.read_json(found["path"] / "config.json") or {})
    low, high = base["density"]["low_max"], base["density"]["high_min"]
    gt, label = ground_truth(body.groundtruth, None)
    table = M.ablation_table(found["variants"], gt, low, high)
    return plain({"rows": table.to_dict("records"), "columns": list(table.columns),
                  "thresholds": {"low_max": low, "high_min": high}, "label_file": label})


@router.get("/info")
def info():
    from .core import process
    return {"matlab": process.find_matlab(), "root": str(io.ROOT)}
