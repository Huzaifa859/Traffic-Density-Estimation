"""Live Monitor page (docs/SPEC.md 7.1): start/stop the backend and watch its output."""
from __future__ import annotations

from datetime import datetime
from pathlib import Path

import altair as alt
import pandas as pd
import streamlit as st

from lib import config as C
from lib import io
from lib.process import grabber_type
from lib.ui import exit_text, get_manager, label_badge, leftover_banner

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


def missing_video(c: dict) -> str | None:
    """Path of the configured video file if it does not exist (file sources only)."""
    path = str(c["source"]["path"]).strip()
    if c["source"]["mode"] == "live":
        try:
            if grabber_type(path) != "file":
                return None
        except ValueError:
            return path                      # neither a URL nor an existing file
    p = Path(path) if Path(path).is_absolute() else io.ROOT / path
    return None if p.is_file() else str(p)


def show_log(tail: str) -> None:
    if tail:
        with st.expander("Details (last lines of the process output)"):
            st.code(tail, language=None)


def start():
    if not io.CONFIG_PATH.exists():
        st.session_state.monitor_error = "No config saved yet. Open Setup, choose a video and draw the road area."
        return
    if problems:
        st.session_state.monitor_error = "Fix the config in Setup first: " + "; ".join(problems)
        return
    missing = missing_video(cfg)
    if missing:
        # Say so now instead of after MATLAB's 10 to 30 s startup.
        st.session_state.monitor_error = f"Video file not found: {missing}. Choose another one in Setup."
        return
    if pm.grabber_running():
        pm.stop_grabber()        # left over from a run whose backend died
    run_cfg = dict(cfg)
    run_cfg["run"] = {"id": C.new_run_id()}
    archived = io.archive_outputs()
    try:
        C.save(run_cfg)
        if run_cfg["source"]["mode"] == "live":
            # SPEC 7.1: start the grabber, wait up to 20 s for the first frame,
            # and only then start MATLAB.
            pm.start_grabber(run_cfg["source"]["path"], bool(run_cfg["source"]["loop"]))
            with st.spinner("Connecting to the live source (up to 20 s)..."):
                got_frame = pm.wait_for_frame()
            if not got_frame:
                problem = pm.ingest_problem()
                pm.stop_grabber()
                st.session_state.monitor_error = f"No frame from the live source within 20 s: {problem}"
                return
        pm.start()
    except Exception as e:                                   # shown on the page
        if pm.grabber_running() and not pm.is_running():
            pm.stop_grabber()
        st.session_state.monitor_error = io.mask_url(str(e))
        return
    st.session_state.monitor_error = None
    st.session_state.run_id = run_cfg["run"]["id"]
    if archived:
        st.toast(f"Previous run archived to shared/runs/{archived.name}")


def stop():
    with st.spinner("Stopping..."):
        how = pm.stop()
        pm.stop_grabber()                 # after MATLAB, so it is not left without frames mid-run
    st.toast({"clean": "Backend stopped.",
              "forced": "Backend did not exit in time and was terminated.",
              "not running": "Backend was not running."}[how])


def recalibrate():
    pm.recalibrate()
    st.toast("Rebuilding the background...")


pending_leftovers = leftover_banner(pm)
running = pm.is_running()


def video_picker() -> None:
    """Choose which video to run (file source), with that video's own road area."""
    videos = [p.relative_to(io.ROOT).as_posix() if p.is_relative_to(io.ROOT) else str(p)
              for p in io.list_videos()]
    if not videos:
        return
    current = str(cfg["source"]["path"])
    live = cfg["source"]["mode"] == "live"
    options = ([LIVE_OPTION] if live else []) + videos
    if not live and current not in videos:
        options = [current] + videos                     # a file chosen in Setup outside data/videos
    choice = st.selectbox(
        "Video", options, index=0 if live else options.index(current),
        disabled=running or pm.grabber_running(),
        help="Videos in data/videos. Each video keeps the road area last saved for it; "
             "live sources are set up in Setup. Stop the run to switch.")
    if choice in (LIVE_OPTION, current):
        return
    new, found = C.switch_video(cfg, choice)
    C.save(new)
    st.session_state.video_notice = (
        None if found else
        f"No road area has been saved for {Path(choice).name} yet, so the previous one is used and "
        "probably does not fit this camera view. Open Setup to draw one.")
    st.rerun()


LIVE_OPTION = "Live source (set in Setup)"
video_picker()
if st.session_state.get("video_notice") and cfg["source"]["mode"] == "file" \
        and C.roi_for(cfg["source"]["path"]) is None:
    st.warning(st.session_state.video_notice)
c1, c2, c3, c4 = st.columns([1, 1, 1.3, 4])
c1.button("Start", type="primary", on_click=start, disabled=running or pending_leftovers, width="stretch")
c2.button("Stop", on_click=stop, disabled=not (running or pm.grabber_running()), width="stretch")
c3.button("Recalibrate", on_click=recalibrate, disabled=not running, width="stretch",
          help="Rebuild the background model (for example after a lighting change).")
kind = "live" if cfg["source"]["mode"] == "live" else "file"
c4.caption(f"Source ({kind}): {io.mask_url(str(cfg['source']['path']))}  |  "
           f"run {st.session_state.get('run_id', cfg['run']['id'])}")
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
        x=alt.X("timestamp:T", title=None, axis=alt.Axis(format="%H:%M:%S")),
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


def ingest_panel():
    """Grabber state from ingest_status.json (SPEC 4.6)."""
    if cfg["source"]["mode"] != "live":
        st.caption("Ingest: file mode, MATLAB reads the video directly.")
        return
    ing = io.read_json(io.INGEST_STATUS_PATH) or {}
    state = ing.get("state")
    if pm.grabber is not None and not pm.grabber_running() and state not in ("ended",):
        st.error(f"The grabber stopped (exit code {exit_text(pm.grabber_exit_code())}). "
                 f"{ing.get('message', '')}")
        show_log(pm.grabber_stderr_tail())
    elif state == "connected":
        st.success(f"Ingest: connected, {ing.get('fps', 0):.1f} fps", icon=":material/videocam:")
    elif state == "reconnecting":
        st.warning(f"Ingest: reconnecting. {ing.get('message', '')}", icon=":material/sync:")
    elif state == "error":
        st.error(f"Ingest error: {ing.get('message', '')}")
    elif state == "ended":
        st.caption(f"Ingest: ended. {ing.get('message', '')}")
    else:
        st.caption("Ingest: not started.")


@st.fragment(run_every=REFRESH_S)
def live_view():
    now_running = pm.is_running()
    procs = (now_running, pm.grabber_running())
    if procs != st.session_state.get("was_running", procs):
        st.session_state.was_running = procs
        st.rerun(scope="app")                    # refresh the Start/Stop buttons
    st.session_state.was_running = procs

    status = io.read_json(io.STATUS_PATH)
    state = (status or {}).get("state")

    active_states = ("starting", "bootstrapping", "running")
    died = pm.proc is not None and not now_running and state not in ("stopped", "ended", "error")
    # status.json says a run is active but no backend is running and this server
    # never started one (for example after a Streamlit restart): a stale file.
    leftover = pm.proc is None and not now_running and state in active_states and not pm.leftovers
    if pm.proc is not None and not now_running and pm.grabber_running():
        pm.stop_grabber()        # nothing reads the frames any more; would also block the next Start

    # ---- state banner (a dead process first: status.json may still say bootstrapping/running)
    if died:
        st.error(f"The backend exited unexpectedly (exit code {exit_text(pm.exit_code())}). "
                 "The last values are shown; press Start to run it again.")
        show_log(pm.stderr_tail())
    elif leftover:
        st.caption(f"The previous run did not finish cleanly (its status still says \"{state}\"). "
                   "Its last outputs are shown; press Start for a new run.")
    elif now_running and state in (None, "starting"):
        st.info("Starting MATLAB... this takes 10 to 30 seconds.", icon=":material/hourglass_top:")
    elif now_running and state == "bootstrapping":
        st.progress(float(status.get("progress", 0)), text="Building the background model...")
    elif state == "error":
        st.error(f"Backend error: {status.get('message', '')}")
        show_log(pm.stderr_tail())
    elif state == "ended":
        st.info("The video has ended (looping is off).")
    elif state == "stopped" and not now_running:
        st.caption("Backend stopped. Last values are shown.")
    if state == "running" and now_running:          # a dead process is reported above instead
        age = age_seconds(status)
        if age is not None and age > STALE_AFTER_S:
            st.warning(f"Backend not responding (last update {age:.0f} s ago).")
    if status and status.get("message") and state != "error" and not (died or leftover):
        st.warning(status["message"])

    if status is None and not now_running:
        st.info("Press **Start** to run the backend on the configured source.")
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
        if state == "running":
            st.session_state.last_running_status = s
        elif state in ("bootstrapping", "starting") or died:
            # A recalibration or re-bootstrap writes a status without values;
            # keep showing this run's last values instead of zeros.
            last = st.session_state.get("last_running_status") or {}
            if last.get("run_id") == s.get("run_id"):
                s = last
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
        ingest_panel()

    # ---- history chart
    df = io.read_history(last_n=HISTORY_ROWS)
    if df is not None and len(df) >= 2:
        st.altair_chart(history_chart(df, cfg["density"]["low_max"], cfg["density"]["high_min"]),
                        width="stretch")


live_view()
