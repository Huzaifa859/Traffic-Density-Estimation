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

# Defaults as listed in docs/SPEC.md section 4.1, except the default video
# (the SPEC's data/videos/clip1.mp4 was removed from the project, see README).
DEFAULTS: dict = {
    "source": {"mode": "file", "path": "data/videos/Road traffic video for object recognition.mp4", "loop": True},
    "roi": {"x": [0.10, 0.90, 0.80, 0.20], "y": [0.50, 0.50, 0.95, 0.95]},
    "proc": {"width": 640, "frame_step": 2},
    "preprocess": {"median_k": 3, "contrast": "adapthisteq", "blur_sigma": 0,
                   "stabilize": False, "stabilize_max_px": 8, "gain_compensation": False},
    "background": {"bootstrap_frames": 50, "bootstrap_interval_s": 0.5,
                   "alpha": 0.01, "alpha_slow": 0.002, "slow_above_occ": 40,
                   "reset_roi_frac": 0.8, "reset_after_s": 2,
                   "alpha_fg": 0, "seek_rebuild_s": 60},
    "foreground": {"thresh_floor": 25, "use_otsu": True,
                   "shadow_suppression": True, "shadow_v_lo": 0.4, "shadow_v_hi": 0.95,
                   "shadow_hs_tol": 0.1, "hysteresis_threshold": False,
                   "hysteresis_max_px": 4, "model": "global", "color_thresh": 12, "sigma_k": 4, "adaptive_floor": 12,
                   "edge_cue": False, "edge_thresh": 25, "shadow_regions": False},
    "morphology": {"open_radius": 2, "close_radius": 5, "fill_holes": True, "reconstruct_open": False,
                   "distance_scaling": False},
    "blobs": {"min_area_frac": 0.002, "connectivity": 8},
    "density": {"low_max": 15, "high_min": 30, "hysteresis": 3,
                "min_dwell_s": 3, "smooth_window_s": 5, "smooth_method": "mean"},
    "perspective": {"enabled": False, "far_weight": 3.0},
    "zones": {"enabled": False, "divider_x": [0.5, 0.5], "divider_y": [0.3, 1.0],
              "names": ["Left side", "Right side"]},
    "calibration": {"enabled": False, "x": [0.40, 0.60, 0.55, 0.45], "y": [0.90, 0.90, 0.65, 0.65],
                    "width_m": 3.5, "length_m": 9.0, "max_distance_m": 150, "height_correction": True},
    "counting": {"enabled": False, "line_x": [0.1, 0.9], "line_y": [0.8, 0.8], "split_depth_px": 0},
    "output": {"jpeg_quality": 85, "history_every_s": 1},
    "run": {"id": "20261128_143000"},
}

# Settings added beyond the SPEC 4.1 list (README "Implementation notes").
# Their defaults reproduce the SPEC behaviour exactly.
EXTENSIONS = {("preprocess", "stabilize"): False,
              ("preprocess", "stabilize_max_px"): 8,
              ("preprocess", "gain_compensation"): False,
              ("morphology", "distance_scaling"): False,
              ("density", "smooth_method"): "mean",
              ("zones", "enabled"): False,
              ("zones", "divider_x"): [0.5, 0.5],
              ("zones", "divider_y"): [0.3, 1.0],
              ("zones", "names"): ["Left side", "Right side"],
              ("calibration", "enabled"): False,
              ("calibration", "x"): [0.40, 0.60, 0.55, 0.45],
              ("calibration", "y"): [0.90, 0.90, 0.65, 0.65],
              ("calibration", "width_m"): 3.5,
              ("calibration", "length_m"): 9.0,
              ("calibration", "max_distance_m"): 150,
              ("calibration", "height_correction"): True,
              ("counting", "enabled"): False,
              ("counting", "line_x"): [0.1, 0.9],
              ("counting", "line_y"): [0.8, 0.8],
              ("counting", "split_depth_px"): 0,
              ("background", "alpha_fg"): 0,
              ("background", "seek_rebuild_s"): 60,
              ("foreground", "hysteresis_threshold"): False,
              ("foreground", "hysteresis_max_px"): 4,
              ("foreground", "model"): "global",
              ("foreground", "color_thresh"): 12,
              ("foreground", "sigma_k"): 4,
              ("foreground", "adaptive_floor"): 12,
              ("foreground", "edge_cue"): False,
              ("foreground", "edge_thresh"): 25,
              ("foreground", "shadow_regions"): False,
              ("morphology", "reconstruct_open"): False}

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
    Param("preprocess", "stabilize", "Cancel camera shake", "bool",
          help="Aligns each frame to the background before comparing, so a swaying camera does not "
               "turn lane lines and road edges into detections. A camera that stays moved further than "
               "the limit rebuilds the background instead. Off = SPEC behaviour."),
    Param("preprocess", "stabilize_max_px", "Largest shake corrected (px)", "int", 1, 100, 1,
          help="At the processing width. Bigger shifts count as the camera having moved."),
    Param("preprocess", "gain_compensation", "Compensate brightness changes", "bool",
          help="Scales each frame so the road is as bright as in the background model, measured on road "
               "pixels without traffic. Stops a phone's automatic exposure or a passing cloud from turning "
               "the whole road into detections. Off = SPEC behaviour."),
    Param("background", "bootstrap_frames", "Bootstrap frames", "int", 5, 200, 1),
    Param("background", "bootstrap_interval_s", "Bootstrap interval (s)", "float", 0, 5, 0.1),
    Param("background", "alpha", "Learning rate", "float", 0, 0.2, 0.001,
          help="0 keeps the bootstrap median background fixed (only for the ablation comparison)."),
    Param("background", "alpha_slow", "Learning rate in heavy traffic", "float", 0, 0.05, 0.0005),
    Param("background", "slow_above_occ", "Heavy traffic above occupancy (%)", "float", 0, 100, 1),
    Param("background", "reset_roi_frac", "Auto reset above ROI foreground fraction", "float", 0.05, 1, 0.05),
    Param("background", "reset_after_s", "Auto reset after (s)", "float", 0, 30, 0.5),
    Param("background", "alpha_fg", "Learning rate under detections (0 = off)", "float", 0, 0.01, 0.0005,
          help="Lets false detections that never go away (an edge moved by camera sway) fade out. "
               "0 keeps the SPEC behaviour. Not applied in heavy traffic, so queues are not absorbed."),
    Param("background", "seek_rebuild_s", "Rebuild after a jump longer than (s)", "float", 0, 600, 5,
          help="Live Monitor playback controls: after a jump in the video longer than this, the background "
               "is learned again (about 25 s of video), because the light may have changed. Shorter jumps "
               "keep it; it adapts within seconds."),
    Param("foreground", "model", "Detection method", "choice", choices=("global", "adaptive", "color"),
          help="Color: compares the plain colors with the empty road, tells shadows and sunlight from vehicles, "
               "and fills in each vehicle's outline. Finds dark vehicles whole and marks the least road; the "
               "shadow, growth and Otsu settings below do not apply. Global = SPEC: one threshold on the "
               "contrast-enhanced gray image (Otsu with a floor). Adaptive: the same, but every pixel gets its "
               "own threshold from how much it varies when no vehicle is there."),
    Param("foreground", "color_thresh", "Color: smallest change (0-255)", "int", 4, 60, 1,
          help="How far a color must be from the empty road's to count as changed. Lower finds fainter "
               "vehicles and more noise."),
    Param("foreground", "sigma_k", "Adaptive: threshold in noise units", "float", 1, 10, 0.5,
          help="A pixel is foreground when it differs from the background by more than this many times its own "
               "noise. Lower finds fainter vehicles and more noise."),
    Param("foreground", "adaptive_floor", "Adaptive: lowest threshold (gray levels)", "int", 0, 60, 1,
          help="No pixel's threshold goes below this, however steady it is."),
    Param("foreground", "edge_cue", "Use new edges", "bool",
          help="Edges that the background does not have mark vehicles too, and a shadow-like region with many "
               "of them inside (windows, outline) is kept as a dark vehicle instead of removed as shadow."),
    Param("foreground", "edge_thresh", "New edge strength (gray levels)", "int", 5, 100, 1,
          help="How much stronger than the background's an edge must be to count as new."),
    Param("foreground", "thresh_floor", "Threshold floor (gray levels)", "int", 0, 255, 1),
    Param("foreground", "use_otsu", "Use Otsu threshold", "bool"),
    Param("foreground", "shadow_suppression", "Shadow suppression", "bool"),
    Param("foreground", "shadow_regions", "Remove whole shadow regions", "bool",
          help="For low sun, when shadows are as large as the vehicles. Finds shadows as regions, also on grey "
               "road where the hue test fails, keeps dark parts that sit between parts of a vehicle (a shaded "
               "truck side, windows), and stops the cleanup from filling large shadows back in."),
    Param("foreground", "shadow_v_lo", "Shadow brightness ratio, low", "float", 0, 1, 0.01),
    Param("foreground", "shadow_v_hi", "Shadow brightness ratio, high", "float", 0, 1, 0.01),
    Param("foreground", "shadow_hs_tol", "Shadow hue/saturation tolerance", "float", 0, 1, 0.01),
    Param("foreground", "hysteresis_threshold", "Grow detections into weaker connected pixels", "bool",
          help="Pixels above the threshold seed each detection; connected pixels above the threshold floor "
               "are added. Recovers dark or grey vehicles that only pass in patches. Off = SPEC behaviour."),
    Param("foreground", "hysteresis_max_px", "Growth limit (px, 0 = unlimited)", "int", 0, 20, 1,
          help="How far growth may reach from the strong part. Small values fill vehicles without "
               "spreading into shadows or contrast halos."),
    Param("morphology", "open_radius", "Opening radius (px)", "int", 0, 10, 1),
    Param("morphology", "close_radius", "Closing radius (px)", "int", 0, 20, 1),
    Param("morphology", "fill_holes", "Fill holes", "bool"),
    Param("morphology", "reconstruct_open", "Keep full vehicle shape after the opening", "bool",
          help="Opening by reconstruction: specks are still removed, but surviving vehicles keep their "
               "edges. Off = SPEC behaviour."),
    Param("morphology", "distance_scaling", "Scale cleanup with distance", "bool",
          help="The opening and closing radii and the minimum blob size shrink towards the far end of the "
               "road area, in proportion to its width there. Distant vehicles a few pixels tall are no "
               "longer erased, and fewer of them merge into one blob. Off = SPEC behaviour."),
    Param("blobs", "min_area_frac", "Minimum blob area (fraction of ROI)", "float", 0, 0.05, 0.0001),
    Param("blobs", "connectivity", "Connectivity", "choice", choices=(4, 8)),
    Param("density", "low_max", "LOW up to occupancy (%)", "float", 0, 100, 0.5),
    Param("density", "high_min", "HIGH from occupancy (%)", "float", 0, 100, 0.5),
    Param("density", "hysteresis", "Hysteresis (%)", "float", 0, 20, 0.5),
    Param("density", "min_dwell_s", "Minimum time between label changes (s)", "float", 0, 30, 0.5),
    Param("density", "smooth_window_s", "Smoothing window (s)", "float", 0.5, 60, 0.5),
    Param("density", "smooth_method", "Smoothing statistic", "choice", choices=("mean", "median"),
          help="Median: one large vehicle passing cannot drag the smoothed occupancy up, so the label "
               "flips less often. Mean = SPEC behaviour."),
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
    z = cfg.get("zones") or {}
    if z.get("enabled"):
        xs, ys, names = z.get("divider_x", []), z.get("divider_y", []), z.get("names", [])
        if len(xs) != 2 or len(ys) != 2 or not all(_num(v) and 0 <= v <= 1 for v in list(xs) + list(ys)):
            problems.append("The divider needs two points inside the image.")
        elif math.hypot(xs[1] - xs[0], ys[1] - ys[0]) < 1e-6:
            problems.append("The two divider points must differ.")
        if len(names) != 2 or not all(isinstance(n, str) and n.strip() for n in names):
            problems.append("Give both zones a name.")
    problems += calibration_problems(cfg.get("calibration") or {})
    c = cfg.get("counting") or {}
    xs, ys = list(c.get("line_x", [])), list(c.get("line_y", []))
    if len(xs) != 2 or len(ys) != 2 or not all(_num(v) and 0 <= v <= 1 for v in xs + ys):
        problems.append("The count line needs two points inside the image.")
    elif math.hypot(xs[1] - xs[0], ys[1] - ys[0]) < 1e-6:
        problems.append("The two points of the count line must differ.")
    if not isinstance(c.get("enabled", False), bool):
        problems.append("counting.enabled must be true or false.")
    d = c.get("split_depth_px", 0)
    if not _num(d) or not 0 <= d <= 50:
        problems.append("counting.split_depth_px must be between 0 and 50.")
    return problems


def calibration_problems(c: dict) -> list[str]:
    """The rules of backend/loadConfig.m for the calibration section (checked even when off)."""
    xs, ys = list(c.get("x", [])), list(c.get("y", []))
    if len(xs) != 4 or len(ys) != 4 or not all(_num(v) and 0 <= v <= 1 for v in xs + ys):
        return ["Calibration needs 4 points inside the image."]
    problems = [] if isinstance(c.get("height_correction", True), bool) else ["height_correction must be true or false."]
    for key, label, lo, lo_open, hi in (("width_m", "Rectangle width", 0, True, 1000),
                                        ("length_m", "Rectangle length", 0, True, 1000),
                                        ("max_distance_m", "Distance limit", 0, False, 10000)):
        v = c.get(key)
        if not _num(v) or not math.isfinite(v) or v < lo or (lo_open and v == lo) or v > hi:
            problems.append(f"{label} must be {'above' if lo_open else 'at least'} {lo} and at most {hi} m.")
    if roi_area(xs, ys) <= 1e-6:
        problems.append("The 4 calibration points have no area: drag them to the corners of a road rectangle.")
        return problems
    ex = [xs[(i + 1) % 4] - xs[i] for i in range(4)]
    ey = [ys[(i + 1) % 4] - ys[i] for i in range(4)]
    z = [ex[i] * ey[(i + 1) % 4] - ey[i] * ex[(i + 1) % 4] for i in range(4)]
    if not (all(v > 0 for v in z) or all(v < 0 for v in z)):
        problems.append("The calibration points must be the rectangle's corners in order "
                        "(near-left, near-right, far-right, far-left) without crossing edges.")
    elif (ys[0] + ys[1]) / 2 <= (ys[2] + ys[3]) / 2:
        problems.append("Calibration points 1 and 2 are the near edge and must be lower in the image than 3 and 4.")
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

    remember=True also stores the road area and all detection settings as
    this source's own (settings_for); Setup does that when the user saves."""
    problems = validate(cfg)
    if problems:
        raise ValueError("; ".join(problems))
    io.write_text_atomic(path, to_json(cfg))
    if remember:
        remember_settings(cfg)


# ------------------------------------------------- settings per video
# A road area and the detection settings that work belong to one camera
# view (road surface, shadows, camera sway, how large vehicles look), so the
# UI keeps them per source in shared/video_settings.json: every config
# section except source and run. The SPEC's config.json holds one set only;
# switching video copies that video's set into it. shared/roi_presets.json
# (road areas only, from an earlier version) is still read as a fallback.
VIDEO_SETTINGS_PATH = io.SHARED / "video_settings.json"
ROI_PRESETS_PATH = io.SHARED / "roi_presets.json"
PER_VIDEO_SECTIONS = tuple(s for s in DEFAULTS if s not in ("source", "run"))


def _source_key(source_path: str) -> str:
    return str(source_path).strip().replace("\\", "/")


def _valid_roi(roi) -> bool:
    return (isinstance(roi, dict) and len(roi.get("x", [])) >= 3
            and len(roi.get("x", [])) == len(roi.get("y", [])))


def settings_for(source_path: str) -> dict | None:
    """The detection settings saved for this source (sections incl. roi), or None.

    Only known keys are kept; a saved set from before a new setting existed
    simply lacks it, and the current value is used for it.
    """
    saved = (io.read_json(VIDEO_SETTINGS_PATH) or {}).get(_source_key(source_path))
    if not isinstance(saved, dict):
        return None
    out = {}
    for section in PER_VIDEO_SECTIONS:
        values = saved.get(section)
        if section == "roi":
            if _valid_roi(values):
                out["roi"] = {"x": list(values["x"]), "y": list(values["y"])}
        elif isinstance(values, dict):
            out[section] = {k: v for k, v in values.items() if k in DEFAULTS[section]}
    return out or None


def roi_for(source_path: str) -> dict | None:
    """The road area saved for this source, or None."""
    s = settings_for(source_path)
    if s and "roi" in s:
        return s["roi"]
    legacy = (io.read_json(ROI_PRESETS_PATH) or {}).get(_source_key(source_path))
    return {"x": list(legacy["x"]), "y": list(legacy["y"])} if _valid_roi(legacy) else None


def remember_settings(cfg: dict) -> None:
    """Store cfg's road area and detection settings as its source's own."""
    key = _source_key(cfg["source"]["path"])
    if not key:
        return
    store = io.read_json(VIDEO_SETTINGS_PATH) or {}
    store[key] = {s: copy.deepcopy(cfg[s]) for s in PER_VIDEO_SECTIONS}
    io.write_text_atomic(VIDEO_SETTINGS_PATH, json.dumps(store, indent=2))


def remember_roi(source_path: str, roi: dict) -> None:
    """Store only a road area for a source (its other settings, if any, stay)."""
    key = _source_key(source_path)
    if not key:
        return
    store = io.read_json(VIDEO_SETTINGS_PATH) or {}
    entry = store.get(key) if isinstance(store.get(key), dict) else {}
    entry["roi"] = {"x": list(roi["x"]), "y": list(roi["y"])}
    store[key] = entry
    io.write_text_atomic(VIDEO_SETTINGS_PATH, json.dumps(store, indent=2))


def apply_settings(cfg: dict, source_path: str) -> tuple[dict, bool, bool]:
    """(cfg with the source's saved settings applied, settings_found, roi_found)."""
    new = copy.deepcopy(cfg)
    saved = settings_for(source_path) or {}
    for section, values in saved.items():
        if section == "roi":
            new["roi"] = values
        else:
            new[section].update(values)
    roi = roi_for(source_path)
    if roi:
        new["roi"] = roi
    return new, any(s != "roi" for s in saved), roi is not None


def switch_video(cfg: dict, video_path: str) -> tuple[dict, bool]:
    """cfg with a video file as the source and that video's own settings.

    Returns (new cfg, roi_found). A video with nothing saved keeps the current
    road area and settings (the road area may not fit its camera view). The
    current source's settings are stored first if it has none yet, so
    switching back restores them.
    """
    if cfg["source"]["path"] and settings_for(cfg["source"]["path"]) is None:
        remember_settings(cfg)
    loop = bool(cfg["source"]["loop"]) if cfg["source"]["mode"] == "file" else True
    new, _, roi_found = apply_settings(cfg, video_path)
    new["source"] = {"mode": "file", "path": video_path, "loop": loop}
    return new, roi_found
