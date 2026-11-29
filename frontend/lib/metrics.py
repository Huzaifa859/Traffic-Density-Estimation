"""Evaluation metrics on labels and logged occupancy (docs/SPEC.md 7.1, 10).

pandas, numpy and scikit-learn on labels only; no image processing here.

Predictions come as one row per second of video (t_s, occupancy_smooth,
label), as written by backend/evaluateOffline.m. Ground truth comes as
5-second windows (start_s, end_s, label). Each window's predicted label is
the most common per-second label with start_s <= t_s < end_s; a tie goes to
the label of the window's mean occupancy under the same thresholds.
"""
from __future__ import annotations

from dataclasses import dataclass
from io import BytesIO, StringIO
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.metrics import confusion_matrix, precision_recall_fscore_support

LABELS = ("LOW", "MEDIUM", "HIGH")
LABEL_INDEX = {name: i for i, name in enumerate(LABELS)}
# Default threshold sweep grid (percent): every pair with low_max < high_min.
SWEEP_LOWS = tuple(range(2, 31))
SWEEP_HIGHS = tuple(range(5, 61))


# ------------------------------------------------------------------ input
def read_ground_truth(source) -> tuple[pd.DataFrame | None, list[str]]:
    """(windows sorted by start_s, problems). source: path, bytes or text."""
    try:
        df = _read_csv(source)
    except Exception as e:  # noqa: BLE001 - shown to the user
        return None, [f"Could not read the CSV: {e}"]
    df.columns = [str(c).strip().lower() for c in df.columns]
    missing = [c for c in ("start_s", "end_s", "label") if c not in df.columns]
    if missing:
        return None, [f"Missing column(s): {', '.join(missing)}. Expected start_s,end_s,label."]
    problems: list[str] = []
    df = df[["start_s", "end_s", "label"]].copy()
    df["label"] = df["label"].astype(str).str.strip().str.upper()
    bad = sorted(set(df["label"]) - set(LABELS))
    if bad:
        problems.append(f"Unknown label(s): {', '.join(bad)}. Use LOW, MEDIUM or HIGH.")
    for col in ("start_s", "end_s"):
        df[col] = pd.to_numeric(df[col], errors="coerce")
    if df[["start_s", "end_s"]].isna().any().any():
        problems.append("start_s and end_s must be numbers (seconds).")
        return None, problems
    if (df["end_s"] <= df["start_s"]).any():
        rows = (df.index[df["end_s"] <= df["start_s"]] + 2).tolist()[:5]
        problems.append(f"end_s must be after start_s (CSV line(s) {rows}).")
    if (df["start_s"] < 0).any():
        problems.append("start_s must not be negative.")
    df = df.sort_values("start_s").reset_index(drop=True)
    if (df["start_s"].iloc[1:].to_numpy() < df["end_s"].iloc[:-1].to_numpy()).any():
        problems.append("Windows overlap; each second may belong to one window only.")
    if df.empty:
        problems.append("The file has no windows.")
    return (None if problems else df), problems


def read_predictions(source) -> pd.DataFrame:
    """evaluateOffline output: t_s, occupancy_smooth, label."""
    df = _read_csv(source)
    df["label"] = df["label"].astype(str).str.strip().str.upper()
    return df[["t_s", "occupancy_smooth", "label"]]


def history_as_predictions(history: pd.DataFrame) -> pd.DataFrame:
    """A live run's history.csv as per-second predictions (t_s = seconds since its first row).

    Only meaningful for a live source, where wall-clock time is the video's time;
    the times are approximate.
    """
    t = pd.to_datetime(history["timestamp"], errors="coerce")
    t_s = (t - t.iloc[0]).dt.total_seconds()
    return pd.DataFrame({"t_s": t_s, "occupancy_smooth": history["occupancy_smooth"],
                         "label": history["label"].astype(str).str.upper()})


def _read_csv(source) -> pd.DataFrame:
    if isinstance(source, (bytes, bytearray)):
        return pd.read_csv(BytesIO(source))
    if isinstance(source, str) and "\n" in source:
        return pd.read_csv(StringIO(source))
    return pd.read_csv(Path(source))


# ---------------------------------------------------------------- labels
def plain_labels(occ, low: float, high: float) -> np.ndarray:
    """Label indices with the plain thresholds: <= low LOW, >= high HIGH, else MEDIUM."""
    occ = np.asarray(occ, dtype=float)
    return np.where(occ <= low, 0, np.where(occ >= high, 2, 1))


def _window_ids(t_s: np.ndarray, starts: np.ndarray, ends: np.ndarray) -> np.ndarray:
    """Window index of each second, or -1 when it is in no window."""
    idx = np.searchsorted(starts, t_s, side="right") - 1
    inside = (idx >= 0) & (t_s < ends[np.clip(idx, 0, None)])
    return np.where(inside, idx, -1)


def _vote(win: np.ndarray, labels: np.ndarray, occ: np.ndarray, n_windows: int,
          low: float, high: float) -> np.ndarray:
    """Majority label per window; ties go to the label of the window's mean occupancy;
    windows without any second get -1."""
    counts = np.zeros((n_windows, 3), dtype=int)
    np.add.at(counts, (win, labels), 1)
    sums = np.bincount(win, weights=occ, minlength=n_windows)
    n = counts.sum(axis=1)
    best = counts.max(axis=1)
    tied = (counts == best[:, None]).sum(axis=1) > 1
    pred = counts.argmax(axis=1)
    mean_occ = np.divide(sums, n, out=np.zeros(n_windows), where=n > 0)
    pred = np.where(tied, plain_labels(mean_occ, low, high), pred)
    return np.where(n > 0, pred, -1)


def window_table(pred: pd.DataFrame, gt: pd.DataFrame, low: float, high: float) -> pd.DataFrame:
    """One row per ground-truth window: start_s, end_s, truth, predicted, seconds, mean occupancy.

    The per-second labels from pred are used as logged (they include the live
    classifier's hysteresis and dwell); low/high only break ties.
    """
    starts, ends = gt["start_s"].to_numpy(float), gt["end_s"].to_numpy(float)
    t = pred["t_s"].to_numpy(float)
    win = _window_ids(t, starts, ends)
    keep = win >= 0
    labels = pred["label"].map(LABEL_INDEX).to_numpy()
    keep &= ~pd.isna(labels)
    occ = pred["occupancy_smooth"].to_numpy(float)
    w, lab, o = win[keep], labels[keep].astype(int), occ[keep]
    voted = _vote(w, lab, o, len(gt), low, high)
    n = np.bincount(w, minlength=len(gt))
    mean = np.divide(np.bincount(w, weights=o, minlength=len(gt)), n, out=np.full(len(gt), np.nan), where=n > 0)
    return pd.DataFrame({
        "start_s": starts, "end_s": ends, "truth": gt["label"].to_numpy(),
        "predicted": [LABELS[v] if v >= 0 else None for v in voted],
        "seconds": n, "mean_occupancy": np.round(mean, 2),
    })


# --------------------------------------------------------------- metrics
@dataclass
class Scores:
    accuracy: float
    per_class: pd.DataFrame        # label, precision, recall, support
    confusion: pd.DataFrame        # rows = truth, columns = predicted (LOW, MEDIUM, HIGH)
    windows_used: int
    windows_skipped: int           # ground-truth windows with no prediction rows


def score(windows: pd.DataFrame) -> Scores:
    used = windows.dropna(subset=["predicted"])
    y_true, y_pred = used["truth"].tolist(), used["predicted"].tolist()
    acc = float(np.mean(np.array(y_true) == np.array(y_pred))) if len(used) else float("nan")
    p, r, _, s = precision_recall_fscore_support(y_true, y_pred, labels=list(LABELS), zero_division=0) \
        if len(used) else (np.zeros(3), np.zeros(3), None, np.zeros(3, int))
    per_class = pd.DataFrame({"label": LABELS, "precision": np.round(p, 3),
                              "recall": np.round(r, 3), "support": s})
    cm = confusion_matrix(y_true, y_pred, labels=list(LABELS)) if len(used) else np.zeros((3, 3), int)
    confusion = pd.DataFrame(cm, index=pd.Index(LABELS, name="truth"),
                             columns=pd.Index(LABELS, name="predicted"))
    return Scores(acc, per_class, confusion, len(used), len(windows) - len(used))


def threshold_sweep(pred: pd.DataFrame, gt: pd.DataFrame, lows=SWEEP_LOWS, highs=SWEEP_HIGHS) -> pd.DataFrame:
    """Accuracy for each (low_max, high_min) with low_max < high_min.

    Per-second labels are recomputed from occupancy_smooth with the plain
    thresholds (no hysteresis or dwell), then voted per window as above.
    Sorted best first.
    """
    starts, ends = gt["start_s"].to_numpy(float), gt["end_s"].to_numpy(float)
    win = _window_ids(pred["t_s"].to_numpy(float), starts, ends)
    keep = win >= 0
    w = win[keep]
    occ = pred["occupancy_smooth"].to_numpy(float)[keep]
    truth = gt["label"].map(LABEL_INDEX).to_numpy()
    has_data = np.bincount(w, minlength=len(gt)) > 0
    rows = []
    for low in lows:
        for high in highs:
            if low >= high:
                continue
            voted = _vote(w, plain_labels(occ, low, high), occ, len(gt), low, high)
            ok = voted[has_data] == truth[has_data]
            rows.append((low, high, float(ok.mean()) if ok.size else float("nan")))
    out = pd.DataFrame(rows, columns=["low_max", "high_min", "accuracy"])
    return out.sort_values(["accuracy", "low_max", "high_min"], ascending=[False, True, True]).reset_index(drop=True)


# --------------------------------------------------------------- summary
def summarize(df: pd.DataFrame, time_col: str) -> dict:
    """Duration, mean/peak occupancy and share of time per class for a run.

    df has occupancy_smooth and label plus time_col: "timestamp" (history.csv)
    or "t_s" (evaluateOffline). Rows are evenly spaced, so the share of rows
    is the share of time.
    """
    if df is None or df.empty:
        return {"rows": 0}
    if time_col == "timestamp":
        t = pd.to_datetime(df["timestamp"], errors="coerce")
        duration = float((t.iloc[-1] - t.iloc[0]).total_seconds())
    else:
        duration = float(df["t_s"].iloc[-1] - df["t_s"].iloc[0])
    labels = df["label"].astype(str).str.upper()
    share = {name: float((labels == name).mean() * 100) for name in LABELS}
    occ = df["occupancy_smooth"].astype(float)
    return {"rows": int(len(df)), "duration_s": duration, "mean_occupancy": float(occ.mean()),
            "peak_occupancy": float(occ.max()), "share": share}


# --------------------------------------------------------------- ablation
def label_changes_per_min(pred: pd.DataFrame) -> float:
    lab = pred["label"].to_numpy()
    minutes = len(pred) / 60
    return float((lab[1:] != lab[:-1]).sum() / minutes) if minutes > 0 else float("nan")


def ablation_table(variants: list[dict], gt: pd.DataFrame | None, low: float, high: float) -> pd.DataFrame:
    """One row per finished ablation variant (SPEC 10 ablation table).

    variants: dicts with name, description and data (eval.csv path or None).
    Always: mean occupancy, share of time per label and label changes per
    minute. With ground truth also: accuracy as logged (thresholds of the
    run), and the best accuracy of the threshold sweep with its thresholds,
    because switching a stage off moves occupancy, so fixed thresholds alone
    would understate a variant.
    """
    rows = []
    for v in variants:
        if v.get("data") is None:
            continue
        pred = read_predictions(v["data"])
        share = pred["label"].value_counts(normalize=True)
        row = {"variant": v["description"] or v["name"],
               "mean occupancy (%)": round(float(pred["occupancy_smooth"].mean()), 1),
               **{f"{lab} (% of time)": round(float(share.get(lab, 0)) * 100, 1) for lab in LABELS},
               "label changes / min": round(label_changes_per_min(pred), 2)}
        if gt is not None:
            s = score(window_table(pred, gt, low, high))
            sweep = threshold_sweep(pred, gt)
            row["accuracy (%)"] = round(s.accuracy * 100, 1)
            row["best sweep accuracy (%)"] = round(float(sweep.iloc[0].accuracy) * 100, 1)
            row["at low_max / high_min"] = f"{sweep.iloc[0].low_max:g} / {sweep.iloc[0].high_min:g}"
        rows.append(row)
    return pd.DataFrame(rows)
