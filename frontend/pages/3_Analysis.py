"""Analysis page (docs/SPEC.md 7.1): look back at a finished run."""
from __future__ import annotations

import altair as alt
import pandas as pd
import streamlit as st

from lib import config as C
from lib import io
from lib import metrics as M

BAND_COLORS = {"LOW": "#2e7d32", "MEDIUM": "#f9a825", "HIGH": "#c62828"}

st.title("Analysis")
runs = io.list_runs()
if not runs:
    st.info("No runs yet. Start one on the Live Monitor page, or run an offline evaluation "
            "on the Evaluation page.")
    st.stop()


def describe(run: dict) -> str:
    kind = "offline evaluation" if run["kind"] == "eval" else f"{run['mode'] or 'file'} run"
    return f"{run['name']}  ·  {kind}"


run = st.selectbox("Run", runs, format_func=describe,
                   help="Newest first. Runs are archived in shared/runs when a new one starts.")
cfg = C.merge_defaults(run["config"])
low, high = cfg["density"]["low_max"], cfg["density"]["high_min"]

if run["kind"] == "eval":
    df = M.read_predictions(run["data"])
    time_col, x_title = "t_s", "Video time (s)"
else:
    df = io.read_history(run["data"])
    time_col, x_title = "timestamp", None
if df is None or df.empty:
    st.warning("This run has no data rows yet.")
    st.stop()

summary = M.summarize(df, time_col)
st.caption(f"Source ({cfg['source']['mode']}): {io.mask_url(str(cfg['source']['path']))}  |  "
           f"thresholds LOW up to {low:g}%, HIGH from {high:g}%  |  {summary['rows']} samples")

m1, m2, m3, m4, m5, m6 = st.columns(6)
minutes, seconds = divmod(int(round(summary["duration_s"])), 60)
m1.metric("Duration", f"{minutes}:{seconds:02d}")
m2.metric("Mean occupancy", f"{summary['mean_occupancy']:.1f}%")
m3.metric("Peak occupancy", f"{summary['peak_occupancy']:.1f}%")
for col, name in zip((m4, m5, m6), M.LABELS):
    col.metric(f"Time {name}", f"{summary['share'][name]:.0f}%")

# ---- occupancy over time with the class bands
x_enc = (alt.X("t_s:Q", title=x_title) if time_col == "t_s"
         else alt.X("timestamp:T", title=None, axis=alt.Axis(format="%H:%M:%S")))
top = max(float(df["occupancy_smooth"].max()), high) * 1.15
bands = pd.DataFrame({"label": list(M.LABELS), "y0": [0, low, high], "y1": [low, high, top]})
band_layer = alt.Chart(bands).mark_rect(opacity=0.12).encode(
    y=alt.Y("y0:Q", title="Occupancy (%)", scale=alt.Scale(domain=[0, top])), y2="y1:Q",
    color=alt.Color("label:N", title=None, scale=alt.Scale(domain=list(M.LABELS),
                                                         range=[BAND_COLORS[n] for n in M.LABELS])))
series = ["occupancy_smooth"] + (["occupancy_raw"] if "occupancy_raw" in df.columns else [])
long = df.melt(id_vars=time_col, value_vars=series, var_name="series", value_name="occupancy")
long["series"] = long["series"].map({"occupancy_smooth": "smoothed", "occupancy_raw": "raw"})
line_layer = alt.Chart(long).mark_line().encode(
    x=x_enc, y="occupancy:Q",
    strokeDash=alt.StrokeDash("series:N", title=None,
                              scale=alt.Scale(domain=["smoothed", "raw"], range=[[1, 0], [3, 3]])))
st.altair_chart((band_layer + line_layer.encode(color=alt.value("#1565c0")))
                .properties(height=320), width="stretch")
st.caption("Shaded bands: the run's LOW / MEDIUM / HIGH occupancy ranges. "
           "The label line in the data also includes hysteresis and the minimum time between changes.")

st.download_button("Download CSV", data=run["data"].read_bytes(),
                   file_name=f"{run['path'].name if not run['current'] else 'current_run'}_{run['data'].name}",
                   mime="text/csv")
