"""config.json: SPEC 4.1 defaults, widget ranges and validation.

The MATLAB backend (backend/loadConfig.m) is the authority on what is valid.
The ranges here are the same rules or narrower (sliders need finite limits),
so anything the UI saves passes loadConfig. The backend rejects unknown
keys, so the UI always writes exactly the SPEC 4.1 keys.
"""
from __future__ import annotations

import copy
import json
import math
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from . import io

# Defaults exactly as listed in docs/SPEC.md section 4.1.
DEFAULTS: dict = {
    "source": {"mode": "file", "path": "data/videos/clip1.mp4", "loop": True},
    "roi": {"x": [0.10, 0.90, 0.80, 0.20], "y": [0.50, 0.50, 0.95, 0.95]},
    "proc": {"width": 640, "frame_step": 2},
    "preprocess": {"median_k": 3, "contrast": "adapthisteq", "blur_sigma": 0},
    "background": {"bootstrap_frames": 50, "bootstrap_interval_s": 0.5,
                   "alpha": 0.01, "alpha_slow": 0.002, "slow_above_occ": 40,
                   "reset_roi_frac": 0.8, "reset_after_s": 2,
                   "alpha_fg": 0},
    "foreground": {"thresh_floor": 25, "use_otsu": True,
                   "shadow_suppression": True, "shadow_v_lo": 0.4, "shadow_v_hi": 0.95,
                   "shadow_hs_tol": 0.1},
    "morphology": {"open_radius": 2, "close_radius": 5, "fill_holes": True},
    "blobs": {"min_area_frac": 0.002, "connectivity": 8},
    "density": {"low_max": 15, "high_min": 30, "hysteresis": 3,
                "min_dwell_s": 3, "smooth_window_s": 5},
    "perspective": {"enabled": False, "far_weight": 3.0},
    "output": {"jpeg_quality": 85, "history_every_s": 1},
    "run": {"id": "20261128_143000"},
}

# Settings added beyond the SPEC 4.1 list (README "Implementation notes").
# Their defaults reproduce the SPEC behaviour exactly.
EXTENSIONS = {("background", "alpha_fg"): 0}

CONTRAST_MODES = ("none", "imadjust_fixed", "adapthisteq", "histeq")


@dataclass(frozen=True)
class Param:
    section: str
    key: str
    label: str
    kind: str              # "int", "float", "bool", "choice"
    lo: float = 0
    hi: float = 0
    step: float = 1
    choices: tuple = ()
    help: str = ""


# One entry per tunable in SPEC 4.1 (source and roi are edited separately).
# Group order and labels follow the pipeline.
PARAMS: tuple[Param, ...] = (
    Param("proc", "width", "Processing width (px)", "int", 320, 1280, 32,
          help="Frames are resized to this width before processing."),
    Param("proc", "frame_step", "Frame step", "int", 1, 10, 1,
          help="Process every N-th frame of a video file."),
    Param("preprocess", "contrast", "Contrast enhancement", "choice", choices=CONTRAST_MODES),
    Param("preprocess", "median_k", "Median filter size", "choice", choices=(1, 3, 5, 7),
          help="1 disables the filter."),
    Param("preprocess", "blur_sigma", "Gaussian blur sigma", "float", 0, 5, 0.1,
          help="0 disables the blur."),
    Param("background", "bootstrap_frames", "Bootstrap frames", "int", 5, 200, 1),
    Param("background", "bootstrap_interval_s", "Bootstrap interval (s)", "float", 0, 5, 0.1),
    Param("background", "alpha", "Learning rate", "float", 0.001, 0.2, 0.001),
    Param("background", "alpha_slow", "Learning rate in heavy traffic", "float", 0, 0.05, 0.0005),
    Param("background", "slow_above_occ", "Heavy traffic above occupancy (%)", "float", 0, 100, 1),
    Param("background", "reset_roi_frac", "Auto reset above ROI foreground fraction", "float", 0.05, 1, 0.05),
    Param("background", "reset_after_s", "Auto reset after (s)", "float", 0, 30, 0.5),
    Param("background", "alpha_fg", "Learning rate under detections (0 = off)", "float", 0, 0.01, 0.0005,
          help="Lets false detections that never go away (an edge moved by camera sway) fade out. "
               "0 keeps the SPEC behaviour. Not applied in heavy traffic, so queues are not absorbed."),
    Param("foreground", "thresh_floor", "Threshold floor (gray levels)", "int", 0, 255, 1),
    Param("foreground", "use_otsu", "Use Otsu threshold", "bool"),
    Param("foreground", "shadow_suppression", "Shadow suppression", "bool"),
    Param("foreground", "shadow_v_lo", "Shadow brightness ratio, low", "float", 0, 1, 0.01),
    Param("foreground", "shadow_v_hi", "Shadow brightness ratio, high", "float", 0, 1, 0.01),
    Param("foreground", "shadow_hs_tol", "Shadow hue/saturation tolerance", "float", 0, 1, 0.01),
    Param("morphology", "open_radius", "Opening radius (px)", "int", 0, 10, 1),
    Param("morphology", "close_radius", "Closing radius (px)", "int", 0, 20, 1),
    Param("morphology", "fill_holes", "Fill holes", "bool"),
    Param("blobs", "min_area_frac", "Minimum blob area (fraction of ROI)", "float", 0, 0.05, 0.0001),
    Param("blobs", "connectivity", "Connectivity", "choice", choices=(4, 8)),
    Param("density", "low_max", "LOW up to occupancy (%)", "float", 0, 100, 0.5),
    Param("density", "high_min", "HIGH from occupancy (%)", "float", 0, 100, 0.5),
    Param("density", "hysteresis", "Hysteresis (%)", "float", 0, 20, 0.5),
    Param("density", "min_dwell_s", "Minimum time between label changes (s)", "float", 0, 30, 0.5),
    Param("density", "smooth_window_s", "Smoothing window (s)", "float", 0.5, 60, 0.5),
    Param("perspective", "enabled", "Perspective weighting", "bool"),
    Param("perspective", "far_weight", "Weight of the far edge", "float", 1, 10, 0.1),
    Param("output", "jpeg_quality", "JPEG quality", "int", 10, 100, 1),
    Param("output", "history_every_s", "History row every (s)", "float", 0.1, 10, 0.1),
)

SECTION_TITLES = {
    "proc": "Processing", "preprocess": "Preprocessing", "background": "Background model",
    "foreground": "Foreground and shadows", "morphology": "Mask cleaning", "blobs": "Blobs",
    "density": "Density classification", "perspective": "Perspective", "output": "Output",
}


def defaults() -> dict:
    return copy.deepcopy(DEFAULTS)


def merge_defaults(user: dict) -> dict:
    """Defaults overlaid with the known keys of user (unknown keys dropped)."""
    cfg = defaults()
    for section, values in (user or {}).items():
        if section in cfg and isinstance(values, dict):
            for key, value in values.items():
                if key in cfg[section]:
                    cfg[section][key] = value
    return cfg


def load(path: Path = io.CONFIG_PATH) -> tuple[dict, list[str]]:
    """(config merged with defaults, problems). Missing file -> defaults."""
    raw = io.read_json(path)
    if raw is None:
        problems = [] if not Path(path).exists() else [f"{Path(path).name} could not be read; using defaults."]
        return defaults(), problems
    cfg = merge_defaults(raw)
    return cfg, validate(cfg)


def roi_area(xs: list[float], ys: list[float]) -> float:
    """Shoelace polygon area in normalized units."""
    n = len(xs)
    return abs(sum(xs[i] * ys[(i + 1) % n] - xs[(i + 1) % n] * ys[i] for i in range(n))) / 2


def validate(cfg: dict) -> list[str]:
    """Problems that backend/loadConfig.m would reject (empty list = valid)."""
    problems: list[str] = []
    for p in PARAMS:
        v = cfg[p.section][p.key]
        name = f"{p.section}.{p.key}"
        if p.kind == "bool":
            if not isinstance(v, bool):
                problems.append(f"{name} must be true or false.")
        elif p.kind == "choice":
            if v not in p.choices:
                problems.append(f"{name} must be one of {list(p.choices)}.")
        else:
            if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v):
                problems.append(f"{name} must be a number.")
            elif not (p.lo <= v <= p.hi):
                problems.append(f"{name} must be between {p.lo} and {p.hi}.")
            elif p.kind == "int" and v != int(v):
                problems.append(f"{name} must be a whole number.")
    if cfg["source"]["mode"] not in ("file", "live"):
        problems.append('source.mode must be "file" or "live".')
    if not str(cfg["source"]["path"]).strip():
        problems.append("Choose a video file." if cfg["source"]["mode"] == "file"
                        else "Enter the live source (URL, webcam index or file).")
    xs, ys = cfg["roi"]["x"], cfg["roi"]["y"]
    if len(xs) != len(ys) or len(xs) < 3:
        problems.append("The road area (ROI) needs at least 3 points.")
    elif any(not 0 <= v <= 1 for v in list(xs) + list(ys)):
        problems.append("ROI points must lie inside the image.")
    elif roi_area(xs, ys) <= 1e-8:
        problems.append("The ROI has no area (points are on one line).")
    d, b, f = cfg["density"], cfg["background"], cfg["foreground"]
    if _num(d["low_max"]) and _num(d["high_min"]) and d["low_max"] >= d["high_min"]:
        problems.append("LOW limit (low_max) must be below the HIGH limit (high_min).")
    if _num(b["alpha_slow"]) and _num(b["alpha"]) and b["alpha_slow"] > b["alpha"]:
        problems.append("The heavy-traffic learning rate must not exceed the normal learning rate.")
    if _num(b["alpha_fg"]) and _num(b["alpha"]) and b["alpha_fg"] > b["alpha"]:
        problems.append("The learning rate under detections must not exceed the normal learning rate.")
    if _num(f["shadow_v_lo"]) and _num(f["shadow_v_hi"]) and f["shadow_v_lo"] >= f["shadow_v_hi"]:
        problems.append("Shadow brightness ratio low must be below high.")
    return problems


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def clean_number(p: Param, v):
    """Round slider floats to the step's precision (0.1 + 0.2 -> 0.3) and ints to int."""
    if p.kind == "int":
        return int(round(v))
    if p.kind == "float":
        decimals = max(0, -int(math.floor(math.log10(p.step)))) if p.step < 1 else 1
        return round(float(v), decimals + 1)
    return v


def new_run_id() -> str:
    """Run ids name folders under shared/runs, e.g. 20261128_143000."""
    return datetime.now().strftime("%Y%m%d_%H%M%S")


def _spec_keys(cfg: dict) -> dict:
    return {s: {k: cfg[s][k] for k in DEFAULTS[s]} for s in DEFAULTS}


def same(a: dict, b: dict) -> bool:
    """Equal settings (15 and 15.0 count as equal; extra keys are ignored)."""
    return _spec_keys(a) == _spec_keys(b)


def to_json(cfg: dict) -> str:
    """Exactly the SPEC 4.1 keys, in SPEC order."""
    return json.dumps(_spec_keys(cfg), indent=2)


def save(cfg: dict, path: Path = io.CONFIG_PATH, remember: bool = False) -> None:
    """Validate, then write config.json atomically. Raises ValueError if invalid.

    remember=True also records the ROI as this source's road area (roi_for);
    Setup does that when the user saves a road area they drew."""
    problems = validate(cfg)
    if problems:
        raise ValueError("; ".join(problems))
    io.write_text_atomic(path, to_json(cfg))
    if remember:
        remember_roi(cfg["source"]["path"], cfg["roi"])


# ------------------------------------------------------- ROI per video
# A road area belongs to one camera view, so the UI remembers the last ROI
# saved for each source in shared/roi_presets.json (a UI-only file; the
# SPEC's config.json has room for one ROI only).
ROI_PRESETS_PATH = io.SHARED / "roi_presets.json"


def _source_key(source_path: str) -> str:
    return str(source_path).strip().replace("\\", "/")


def roi_for(source_path: str) -> dict | None:
    """The ROI last saved for this source, or None."""
    roi = (io.read_json(ROI_PRESETS_PATH) or {}).get(_source_key(source_path))
    if isinstance(roi, dict) and len(roi.get("x", [])) >= 3 and len(roi.get("x", [])) == len(roi.get("y", [])):
        return {"x": list(roi["x"]), "y": list(roi["y"])}
    return None


def remember_roi(source_path: str, roi: dict) -> None:
    key = _source_key(source_path)
    if not key:
        return
    presets = io.read_json(ROI_PRESETS_PATH) or {}
    presets[key] = {"x": list(roi["x"]), "y": list(roi["y"])}
    io.write_text_atomic(ROI_PRESETS_PATH, json.dumps(presets, indent=2))


def switch_video(cfg: dict, video_path: str) -> tuple[dict, bool]:
    """cfg with a video file as the source and that video's remembered ROI.

    Returns (new cfg, roi_found). Without a remembered ROI the current one is
    kept (it may not fit the new camera view). The current ROI is remembered
    for the current source first, so switching back restores it.
    """
    if cfg["source"]["path"] and roi_for(cfg["source"]["path"]) is None:
        remember_roi(cfg["source"]["path"], cfg["roi"])
    new = copy.deepcopy(cfg)
    loop = bool(cfg["source"]["loop"]) if cfg["source"]["mode"] == "file" else True
    new["source"] = {"mode": "file", "path": video_path, "loop": loop}
    roi = roi_for(video_path)
    if roi:
        new["roi"] = roi
    return new, roi is not None
