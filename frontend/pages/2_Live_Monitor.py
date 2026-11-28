"""Live Monitor page (docs/SPEC.md 7.1): start/stop the backend and watch its output."""
from __future__ import annotations

from datetime import datetime

import altair as alt
import pandas as pd
import streamlit as st

from lib import config as C
from lib import io
from lib.ui import get_manager, label_badge

REFRESH_S = 0.5            # SPEC 7.1: fragment refreshes every 0.5 s
STALE_AFTER_S = 5          # SPEC 7.1: warn if status.timestamp is older than this
HISTORY_ROWS = 300         # SPEC 7.1: chart shows the last 300 history rows
PANELS = (("annotated.jpg", "Detections (red) and road area (yellow)"),
          ("background.jpg", "Background model"),
          ("mask.jpg", "Foreground mask"),
          ("processed.jpg", "Preprocessed frame"))

st.title("Live Monitor")
pm = get_manager()
cfg, problems = C.load()


def start():
    if not io.CONFIG_PATH.exists():
        st.session_state.monitor_error = "No config saved yet. Open Setup, choose a video and draw the road area."
        return
    if problems:
        st.session_state.monitor_error = "Fix the config in Setup first: " + "; ".join(problems)
        return
    run_cfg = dict(cfg)
    run_cfg["run"] = {"id": C.new_run_id()}
    archived = io.archive_outputs()
    try:
        C.save(run_cfg)
        pm.start()
    except Exception as e:                                   # shown on the page
        st.session_state.monitor_error = str(e)
        return
    st.session_state.monitor_error = None
    st.session_state.run_id = run_cfg["run"]["id"]
    if archived:
        st.toast(f"Previous run archived to shared/runs/{archived.name}")


def stop():
    with st.spinner("Stopping the backend..."):
        how = pm.stop()
    st.toast({"clean": "Backend stopped.",
              "forced": "Backend did not exit in time and was terminated.",
              "not running": "Backend was not running."}[how])


def recalibrate():
    pm.recalibrate()
    st.toast("Rebuilding the background...")


running = pm.is_running()
c1, c2, c3, c4 = st.columns([1, 1, 1.3, 4])
c1.button("Start", type="primary", on_click=start, disabled=running, width="stretch")
c2.button("Stop", on_click=stop, disabled=not running, width="stretch")
c3.button("Recalibrate", on_click=recalibrate, disabled=not running, width="stretch",
          help="Rebuild the background model (for example after a lighting change).")
c4.caption(f"Source: {cfg['source']['path']}  |  run {st.session_state.get('run_id', cfg['run']['id'])}")
if st.session_state.get("monitor_error"):
    st.error(st.session_state.monitor_error)


def age_seconds(status: dict) -> float | None:
    try:
        return (datetime.now() - datetime.fromisoformat(status["timestamp"])).total_seconds()
    except (KeyError, TypeError, ValueError):
        return None


def history_chart(df: pd.DataFrame, low: float, high: float) -> alt.Chart:
    long = df.melt(id_vars="timestamp", value_vars=["occupancy_smooth", "occupancy_raw"],
                   var_name="series", value_name="occupancy")
    long["series"] = long["series"].map({"occupancy_smooth": "smoothed", "occupancy_raw": "raw"})
    lines = alt.Chart(long).mark_line().encode(
        x=alt.X("timestamp:T", title=None),
        y=alt.Y("occupancy:Q", title="Occupancy (%)"),
        color=alt.Color("series:N", title=None,
                        scale=alt.Scale(domain=["smoothed", "raw"], range=["#1565c0", "#90caf9"])),
    )
    names = [f"LOW up to {low:g}%", f"HIGH from {high:g}%"]
    limits = pd.DataFrame({"y": [low, high], "limit": names})
    # Explicit domain: otherwise colors follow alphabetical order and HIGH turns green.
    rules = alt.Chart(limits).mark_rule(strokeDash=[6, 4]).encode(
        y="y:Q", color=alt.Color("limit:N", title=None,
                                 scale=alt.Scale(domain=names, range=["#2e7d32", "#c62828"])))
    return (lines + rules).resolve_scale(color="independent").properties(height=260)


@st.fragment(run_every=REFRESH_S)
def live_view():
    now_running = pm.is_running()
    if now_running != st.session_state.get("was_running", now_running):
        st.session_state.was_running = now_running
        st.rerun(scope="app")                    # refresh the Start/Stop buttons
    st.session_state.was_running = now_running

    status = io.read_json(io.STATUS_PATH)
    state = (status or {}).get("state")

    # ---- state banner
    if now_running and state in (None, "starting"):
        st.info("Starting MATLAB... this takes 10 to 30 seconds.", icon=":material/hourglass_top:")
    elif state == "bootstrapping":
        st.progress(float(status.get("progress", 0)), text="Building the background model...")
    elif state == "error":
        st.error(f"Backend error: {status.get('message', '')}")
        tail = pm.stderr_tail()
        if tail:
            st.code(tail, language=None)
    elif pm.proc is not None and not now_running and state not in ("stopped", "ended", "error"):
        st.error(f"The backend exited unexpectedly (exit code {pm.exit_code()}).")
        tail = pm.stderr_tail()
        if tail:
            st.code(tail, language=None)
    elif state == "ended":
        st.info("The video has ended (looping is off).")
    elif state == "stopped" and not now_running:
        st.caption("Backend stopped. Last values are shown.")
    if state == "running":
        age = age_seconds(status)
        if age is not None and age > STALE_AFTER_S:
            st.warning(f"Backend not responding (last update {age:.0f} s ago).")
    if status and status.get("message") and state != "error":
        st.warning(status["message"])

    if status is None and not now_running:
        st.info("Press **Start** to run the backend on the configured video.")
        return

    # ---- panels and label
    left, right = st.columns([3, 1.2])
    with left:
        for row in (PANELS[:2], PANELS[2:]):
            cols = st.columns(2)
            for col, (name, caption) in zip(cols, row):
                data = io.read_bytes(io.SHARED / name)
                if data:
                    col.image(data, caption=caption, width="stretch")
                else:
                    col.caption(f"{caption}: waiting for the first frame")
    with right:
        s = status or {}
        label_badge(s.get("label", ""))
        m1, m2 = st.columns(2)
        m1.metric("Occupancy", f"{s.get('occupancy_raw', 0):.1f}%")
        m2.metric("Smoothed", f"{s.get('occupancy_smooth', 0):.1f}%")
        m3, m4 = st.columns(2)
        m3.metric("FPS", f"{s.get('fps', 0):.1f}")
        m4.metric("Frame", f"{s.get('frame_idx', 0)}")
        m5, m6 = st.columns(2)
        m5.metric("Blobs", f"{s.get('blob_count', 0)}")
        m6.metric("Background age", f"{s.get('bg_age_s', 0):.0f} s")
        st.caption("Ingest: file mode reads the video directly (live ingest is milestone M5).")

    # ---- history chart
    df = io.read_history(last_n=HISTORY_ROWS)
    if df is not None and len(df) >= 2:
        st.altair_chart(history_chart(df, cfg["density"]["low_max"], cfg["density"]["high_min"]),
                        width="stretch")


live_view()
