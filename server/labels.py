"""Ground-truth labelling: stream a clip, save 5-second window labels, compare two labellers.

Files live in data/groundtruth/ (SPEC section 10), one CSV per clip with
columns start_s,end_s,label:
  <clip>.csv              the final labels the Evaluation page uses
  <clip>__<labeller>.csv  one person's labels when two people label the clip
"""
from __future__ import annotations

import re
from pathlib import Path

import pandas as pd
from fastapi import APIRouter, HTTPException, Query
from fastapi.responses import FileResponse
from pydantic import BaseModel
from sklearn.metrics import cohen_kappa_score

from .core import M, io, resolve

router = APIRouter(prefix="/api")

GT_DIR = io.ROOT / "data" / "groundtruth"
VIDEO_TYPES = {".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime", ".webm": "video/webm",
               ".avi": "video/x-msvideo", ".mkv": "video/x-matroska"}
NAME_RE = re.compile(r"^[A-Za-z0-9 _-]{1,30}$")


class Window(BaseModel):
    start_s: float
    end_s: float
    label: str


class LabelsBody(BaseModel):
    video: str
    labeller: str | None = None
    windows: list[Window]


def _bad(status: int, message: str):
    raise HTTPException(status_code=status, detail=message)


def _video(path: str) -> Path:
    p = resolve(path)
    if not p.is_file():
        _bad(404, f"Video file not found: {path}")
    return p


def label_path(video: str, labeller: str | None = None) -> Path:
    stem = Path(video).stem
    if labeller:
        labeller = labeller.strip()
        if not NAME_RE.match(labeller):
            _bad(400, "The labeller name may use letters, digits, spaces, '-' and '_' (up to 30).")
        return GT_DIR / f"{stem}__{labeller}.csv"
    return GT_DIR / f"{stem}.csv"


def _read(path: Path) -> list[dict]:
    if not path.is_file():
        return []
    df, problems = M.read_ground_truth(path)
    if df is None:
        _bad(422, f"{path.name}: " + " ".join(problems))
    return [{"start_s": float(r.start_s), "end_s": float(r.end_s), "label": str(r.label)} for r in df.itertuples()]


def _labellers(video: str) -> list[str]:
    stem = Path(video).stem
    prefix = f"{stem}__"
    return sorted(p.stem[len(prefix):] for p in GT_DIR.glob(f"{glob_escape(stem)}__*.csv"))


def glob_escape(s: str) -> str:
    return re.sub(r"([*?\[\]])", r"[\1]", s)


@router.get("/videos/file")
def video_file(path: str = Query(...)):
    """The clip itself for the browser's video player (supports Range requests)."""
    p = _video(path)
    return FileResponse(p, media_type=VIDEO_TYPES.get(p.suffix.lower(), "application/octet-stream"))


@router.get("/labels")
def get_labels(video: str = Query(...), labeller: str | None = Query(None)):
    _video(video)
    path = label_path(video, labeller)
    return {"file": path.name, "exists": path.is_file(), "windows": _read(path),
            "labellers": _labellers(video), "final_exists": label_path(video).is_file()}


@router.put("/labels")
def put_labels(body: LabelsBody):
    _video(body.video)
    rows = []
    for w in sorted(body.windows, key=lambda w: w.start_s):
        lab = w.label.strip().upper()
        if lab not in M.LABELS:
            _bad(400, f"Unknown label {w.label!r}. Use LOW, MEDIUM or HIGH.")
        if w.end_s <= w.start_s or w.start_s < 0:
            _bad(400, f"Window {w.start_s}-{w.end_s} s is not valid.")
        rows.append((round(w.start_s, 3), round(w.end_s, 3), lab))
    for a, b in zip(rows, rows[1:]):
        if b[0] < a[1]:
            _bad(400, f"Windows {a[0]}-{a[1]} s and {b[0]}-{b[1]} s overlap.")
    path = label_path(body.video, body.labeller)
    GT_DIR.mkdir(parents=True, exist_ok=True)
    text = "start_s,end_s,label\n" + "".join(f"{s:g},{e:g},{lab}\n" for s, e, lab in rows)
    io.write_text_atomic(path, text)
    return {"file": path.name, "count": len(rows)}


@router.get("/labels/agreement")
def agreement(video: str = Query(...)):
    """Compare the first two labellers of a clip: agreement, Cohen's kappa, disagreements."""
    _video(video)
    names = _labellers(video)
    if len(names) < 2:
        return {"labellers": names, "ready": False}
    a, b = names[0], names[1]
    da = {round(w["start_s"], 3): w for w in _read(label_path(video, a))}
    db = {round(w["start_s"], 3): w for w in _read(label_path(video, b))}
    common = sorted(set(da) & set(db))
    if not common:
        return {"labellers": [a, b], "ready": True, "common": 0}
    la = [da[s]["label"] for s in common]
    lb = [db[s]["label"] for s in common]
    agree = sum(x == y for x, y in zip(la, lb))
    kappa = cohen_kappa_score(la, lb, labels=list(M.LABELS)) if len(set(la) | set(lb)) > 1 else 1.0
    disagreements = [{"start_s": s, "end_s": da[s]["end_s"], "a": da[s]["label"], "b": db[s]["label"]}
                     for s in common if da[s]["label"] != db[s]["label"]]
    return {"labellers": [a, b], "ready": True, "common": len(common), "agree": agree,
            "agreement": agree / len(common), "kappa": None if pd.isna(kappa) else float(kappa),
            "disagreements": disagreements,
            "agreed": [{"start_s": s, "end_s": da[s]["end_s"], "label": da[s]["label"]}
                       for s in common if da[s]["label"] == db[s]["label"]]}
