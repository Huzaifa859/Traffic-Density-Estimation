"""Evaluation page (docs/SPEC.md 7.1, 10): compare predictions with ground-truth labels."""
from __future__ import annotations

import time
from pathlib import Path

import altair as alt
import pandas as pd
import streamlit as st

from lib import config as C
from lib import io
from lib import metrics as M
from lib.ui import exit_text, get_manager, leftover_banner

st.title("Evaluation")
pm = get_manager()
pending_leftovers = leftover_banner(pm)
current_cfg, cfg_problems = C.load()

st.markdown(
    "Ground truth is a CSV of windows with columns `start_s,end_s,label` (seconds of video, "
    "label LOW, MEDIUM or HIGH), for example 5-second windows labelled by two people "
    "(SPEC section 10). Predictions are one label per second of video from an offline evaluation.")

# =========================================================== 1. predictions
st.subheader("1. Predictions")
mode = st.radio("Prediction source", ["Run an offline evaluation", "Use an existing result"],
                horizontal=True, key="eval_source")

if mode == "Run an offline evaluation":
    videos = [p.relative_to(io.ROOT).as_posix() if p.is_relative_to(io.ROOT) else str(p)
              for p in io.list_videos()]
    if not videos:
        st.info("Put clips in data/videos to evaluate them.")
    else:
        video = st.selectbox("Clip", videos, key="eval_video")
        st.caption("Runs backend/evaluateOffline with the current Setup settings (ROI, thresholds, "
                   "everything except the source). It processes the whole clip and takes about "
                   "as long as the clip plays, plus MATLAB startup. Results are saved in shared/runs.")
        busy = pm.eval_running() or pm.is_running() or pending_leftovers
        if pm.is_running():
            st.caption("Stop the Live Monitor run first; both use MATLAB and would slow each other down.")
        if st.button("Run evaluation", type="primary", disabled=busy or bool(cfg_problems)):
            try:
                run_dir = pm.start_eval(video, current_cfg)
                st.session_state.eval_pick = run_dir.name
            except Exception as e:  # noqa: BLE001 - shown on the page
                st.error(str(e))

    @st.fragment(run_every=1.0)
    def eval_progress():
        if pm.eval_proc is None:
            return
        if pm.eval_running():
            elapsed = int(time.time() - (pm.eval_started or time.time()))
            st.info(f"Evaluating {pm.eval_dir.name}... {elapsed // 60}:{elapsed % 60:02d} elapsed.",
                    icon=":material/hourglass_top:")
            if st.button("Cancel evaluation"):
                pm.cancel_eval()
                st.rerun(scope="app")
        elif st.session_state.get("eval_done_for") != pm.eval_dir.name:
            st.session_state.eval_done_for = pm.eval_dir.name
            st.session_state.pop("eval_run", None)    # so the new result gets selected
            st.rerun(scope="app")                 # refresh the list of results
        elif (pm.eval_dir / "eval.csv").is_file():
            st.success(f"Evaluation finished: {pm.eval_dir.name}. It is selected below.")
        else:
            st.error(f"The evaluation failed (exit code {exit_text(pm.eval_exit_code())}).")
            tail = pm.eval_stderr_tail()
            if tail:
                with st.expander("Details (last lines of the MATLAB output)"):
                    st.code(tail, language=None)

    eval_progress()

# Results to choose from: offline evaluations, plus live runs (approximate times).
runs = [r for r in io.list_runs() if r["kind"] == "eval" or r["mode"] == "live"]
file_runs = [r for r in io.list_runs() if r["kind"] == "history" and r["mode"] != "live"]
if not runs:
    st.info("No offline evaluation results yet. Run one above.")
    st.stop()


def describe(run: dict) -> str:
    return run["name"] + ("  ·  live run, approximate times" if run["kind"] == "history" else "")


names = [r["path"].name for r in runs]
pick = st.session_state.get("eval_pick")
index = names.index(pick) if pick in names else 0
run = st.selectbox("Result to evaluate", runs, index=index, format_func=describe, key="eval_run")
if file_runs:
    st.caption(f"{len(file_runs)} file-mode Live Monitor run(s) are not listed: their history uses "
               "wall-clock time, which cannot be matched to video time. Use an offline evaluation.")

run_cfg = C.merge_defaults(run["config"])
low, high = run_cfg["density"]["low_max"], run_cfg["density"]["high_min"]
if run["kind"] == "eval":
    pred = M.read_predictions(run["data"])
else:
    st.warning("Live run: seconds are counted from its first history row, so they only line up "
               "with the labels if labelling started at the same moment.")
    pred = M.history_as_predictions(io.read_history(run["data"]))
clip_stem = Path(str(run_cfg["source"]["path"])).stem

# ========================================================== 2. ground truth
st.subheader("2. Ground truth")
gt_files = io.list_ground_truth()
gt_mode = st.radio("Labels", ["From data/groundtruth", "Upload a CSV"], horizontal=True, key="gt_mode",
                   index=0 if gt_files else 1)
gt, gt_problems, gt_name = None, [], ""
if gt_mode == "From data/groundtruth":
    if not gt_files:
        st.info("No CSV files in data/groundtruth yet. Name them after the clip, e.g. motorway.csv for motorway.mp4.")
    else:
        stems = [p.stem for p in gt_files]
        default = stems.index(clip_stem) if clip_stem in stems else 0
        chosen = st.selectbox("Label file", gt_files, index=default, format_func=lambda p: p.name, key="gt_file")
        gt, gt_problems = M.read_ground_truth(chosen)
        gt_name = chosen.name
else:
    upload = st.file_uploader("Ground-truth CSV (start_s,end_s,label)", type=["csv"], key="gt_upload")
    if upload is not None:
        gt, gt_problems = M.read_ground_truth(upload.getvalue())
        gt_name = upload.name
for msg in gt_problems:
    st.error(msg)
if gt is None:
    st.stop()
if gt_name and Path(gt_name).stem != clip_stem:
    st.warning(f"The label file is {gt_name} but the result is for {clip_stem}. Check they belong together.")

# ================================================================ 3. scores
st.subheader("3. Results")
windows = M.window_table(pred, gt, low, high)
scores = M.score(windows)
if scores.windows_used == 0:
    st.error("None of the labelled windows overlap the predictions. Are the times in seconds of this clip?")
    st.stop()

c1, c2, c3 = st.columns(3)
c1.metric("Accuracy", f"{scores.accuracy * 100:.1f}%", help="Share of labelled windows predicted correctly.")
c2.metric("Windows evaluated", scores.windows_used)
c3.metric("Windows without predictions", scores.windows_skipped)
st.caption("Each window's prediction is the most common per-second label in it (ties: the label of the "
           f"window's mean occupancy). Thresholds of this result: LOW up to {low:g}%, HIGH from {high:g}%. "
           "SPEC 10 target: at least 80% on test clips.")

left, right = st.columns([1.1, 1])
with left:
    st.markdown("**Confusion matrix** (rows: truth, columns: predicted)")
    cm = scores.confusion.reset_index().melt(id_vars="truth", var_name="predicted", value_name="windows")
    base = alt.Chart(cm).encode(
        x=alt.X("predicted:N", sort=list(M.LABELS), title="Predicted", axis=alt.Axis(labelAngle=0)),
        y=alt.Y("truth:N", sort=list(M.LABELS), title="Truth"))
    heat = base.mark_rect().encode(color=alt.Color("windows:Q", scale=alt.Scale(scheme="blues"), legend=None))
    text = base.mark_text(fontSize=16).encode(
        text="windows:Q",
        color=alt.condition(alt.datum.windows > cm["windows"].max() / 2, alt.value("white"), alt.value("black")))
    st.altair_chart((heat + text).properties(height=240), width="stretch")
with right:
    st.markdown("**Per class**")
    st.dataframe(scores.per_class.set_index("label"), width="stretch")

with st.expander("Window by window"):
    st.dataframe(windows, width="stretch", hide_index=True)
    st.download_button("Download windows CSV", windows.to_csv(index=False).encode("utf-8"),
                       file_name=f"{run['path'].name}_windows.csv", mime="text/csv")

# ========================================================= 4. threshold sweep
st.subheader("4. Threshold sweep")
st.caption(f"Accuracy if the thresholds were different, for low_max {M.SWEEP_LOWS[0]}–{M.SWEEP_LOWS[-1]}% and "
           f"high_min {M.SWEEP_HIGHS[0]}–{M.SWEEP_HIGHS[-1]}% (steps of 1). Labels are recomputed from the "
           "logged smoothed occupancy with plain thresholds, without hysteresis or the minimum time between "
           "changes, so the current thresholds' sweep accuracy can differ slightly from the result above. "
           "Choose thresholds on tuning clips and report accuracy on different test clips (SPEC 10).")
sweep = M.threshold_sweep(pred, gt)
best = sweep.iloc[0]
current = sweep[(sweep.low_max == round(low)) & (sweep.high_min == round(high))]
s1, s2 = st.columns(2)
s1.metric("Best accuracy", f"{best.accuracy * 100:.1f}%", help=f"low_max {best.low_max:g}%, high_min {best.high_min:g}%")
s1.caption(f"at low_max {best.low_max:g}% and high_min {best.high_min:g}%"
           + (f" ({(sweep.accuracy == best.accuracy).sum()} pairs tie)" if (sweep.accuracy == best.accuracy).sum() > 1 else ""))
if not current.empty:
    s2.metric("Current thresholds (plain)", f"{current.iloc[0].accuracy * 100:.1f}%")

heat = alt.Chart(sweep).mark_rect().encode(
    x=alt.X("low_max:O", title="low_max (%)"),
    y=alt.Y("high_min:O", title="high_min (%)", sort="descending"),
    color=alt.Color("accuracy:Q", scale=alt.Scale(scheme="viridis", domain=[0, 1]), title="Accuracy"),
    tooltip=["low_max", "high_min", alt.Tooltip("accuracy:Q", format=".1%")])
st.altair_chart(heat.properties(height=420), width="stretch")
top = sweep.head(20).copy()
top["accuracy"] = (top["accuracy"] * 100).round(1)
st.dataframe(top.rename(columns={"accuracy": "accuracy (%)"}), width="stretch", hide_index=True)
st.download_button("Download sweep CSV", sweep.to_csv(index=False).encode("utf-8"),
                   file_name=f"{run['path'].name}_sweep.csv", mime="text/csv")
