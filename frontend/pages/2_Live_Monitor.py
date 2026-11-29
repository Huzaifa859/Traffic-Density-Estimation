"""Live Monitor page (docs/SPEC.md 7.1): start/stop the backend and watch its output."""
from __future__ import annotations

import time
from datetime import datetime
from pathlib import Path

import altair as alt
import pandas as pd
import streamlit as st

from lib import config as C
from lib import io
from lib.process import grabber_type
from lib.ui import exit_text, get_manager, label_badge, leftover_banner

REFRESH_S = 0.5            # SPEC 7.1: images and numbers refresh every 0.5 s
CHART_REFRESH_S = 1.0      # the chart, which is heavier to draw, refreshes less often
STALE_AFTER_S = 5          # SPEC 7.1: warn if status.timestamp is older than this
HISTORY_ROWS = 300         # SPEC 7.1: chart shows the last 300 history rows
SKIP_S = 10                # the -10 s / +10 s buttons
JUMP_STEP_S = 5            # resolution of the "Jump to" slider
SEEK_PENDING_S = 2.0       # a jump this recent is the base for the next -10 / +10 (status may lag)
MAIN_CAPTIONS = {True: "Detections (red) and road area (yellow)", False: "Original frame"}
SMALL_PANELS = (("background.jpg", "Background model"),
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
    st.session_state.pop("seek_target", None)
    st.session_state.pop("jump_to", None)
    st.session_state.pop("video_duration", None)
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


# ------------------------------------------------------------ playback
# Pause / resume / jump drive the backend itself (command.txt), so every
# panel, number and the chart always show the same moment (README).
def fmt_time(sec) -> str:
    sec = max(0, int(round(float(sec or 0))))
    h, m, x = sec // 3600, sec % 3600 // 60, sec % 60
    return f"{h}:{m:02d}:{x:02d}" if h else f"{m}:{x:02d}"


def number(v) -> float | None:
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def send(action, *args) -> None:
    try:
        action(*args)
    except RuntimeError as e:                     # the backend stopped meanwhile
        st.session_state.monitor_error = str(e)


def seek_to(seconds: float) -> None:
    send(pm.seek, seconds)
    st.session_state.seek_target = (max(0.0, float(seconds)), time.time())


def skip(delta: float) -> None:
    status = io.read_json(io.STATUS_PATH) or {}
    base = number(status.get("video_t")) or 0.0
    target = st.session_state.get("seek_target")
    if target and time.time() - target[1] < SEEK_PENDING_S:
        base = target[0]                          # the last jump has not shown up in status.json yet
    duration = number(status.get("video_duration"))
    new = base + delta
    if duration:
        new = min(new, max(0.0, duration - 1))
    seek_to(max(0.0, new))


def jump_changed() -> None:
    seek_to(st.session_state.jump_to)


first_status = io.read_json(io.STATUS_PATH) or {}
# The video's length is missing from status.json while the background is
# rebuilt; keep the last known value for this run so the "Jump to" slider
# never disappears mid-run (a slider that comes back resets to 0:00, and the
# browser reports that as a jump).
if running and number(first_status.get("video_duration")):
    st.session_state.video_duration = number(first_status.get("video_duration"))
duration = st.session_state.get("video_duration") if running else None
if running and cfg["source"]["mode"] == "file" and duration:
    options = list(range(0, int(duration) + 1, JUMP_STEP_S))
    if st.session_state.get("jump_to") not in options:
        st.session_state.pop("jump_to", None)
    st.select_slider("Jump to", options=options, key="jump_to", format_func=fmt_time,
                     on_change=jump_changed,
                     help="Drag and let go to jump there. A jump longer than the setting "
                          "'Rebuild after a jump longer than' (Setup > Background model) relearns "
                          "the background first, which takes about 25 s of video.")
st.session_state.had_duration = bool(duration)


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

    active_states = ("starting", "bootstrapping", "running", "paused")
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
    elif now_running and state == "paused":
        t = number(status.get("video_t"))
        st.info("Paused" + (f" at {fmt_time(t)}" if t is not None else "") + ". Press Resume to continue.",
                icon=":material/pause:")
    elif state == "error":
        st.error(f"Backend error: {status.get('message', '')}")
        show_log(pm.stderr_tail())
    elif state == "ended":
        st.info("The video has ended (looping is off).")
    elif state == "stopped" and not now_running:
        st.caption("Backend stopped. Last values are shown.")
    if state in ("running", "paused") and now_running:   # a dead process is reported above instead
        age = age_seconds(status)
        if age is not None and age > STALE_AFTER_S:
            st.warning(f"Backend not responding (last update {age:.0f} s ago).")
    if status and status.get("message") and state != "error" and not (died or leftover):
        st.warning(status["message"])

    if status is None and not now_running:
        st.info("Press **Start** to run the backend on the configured source.")
        return

    # A file video's length appears in status.json after the first frame:
    # rerun the page once so the "Jump to" slider shows up.
    if now_running and number((status or {}).get("video_duration")) and not st.session_state.get("had_duration"):
        st.rerun(scope="app")

    # ---- playback buttons and position
    if now_running:
        playback_bar(status or {}, state)

    # ---- panels and label
    left, right = st.columns([3, 1.2])
    with left:
        caption = MAIN_CAPTIONS[bool((status or {}).get("overlay", True))]
        data = io.read_bytes(io.SHARED / "annotated.jpg")
        if data:
            st.image(data, caption=caption, width="stretch")
        else:
            st.caption(f"{caption}: waiting for the first frame")
    with right:
        s = status or {}
        if state in ("running", "paused"):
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
    cols = st.columns(3)
    for col, (name, caption) in zip(cols, SMALL_PANELS):
        data = io.read_bytes(io.SHARED / name)
        if data:
            col.image(data, caption=caption, width="stretch")
        else:
            col.caption(f"{caption}: waiting for the first frame")


def playback_bar(status: dict, state: str | None) -> None:
    """Pause / Resume, -10 s / +10 s, detections on/off and the position in the video.

    Every label comes from status.json, so the buttons always show what the
    backend is doing (no widget state of their own that could drift).
    """
    active = state in ("running", "paused")
    paused = state == "paused"
    overlay = bool(status.get("overlay", True))
    file_src = cfg["source"]["mode"] == "file"
    b1, b2, b3, b4, pos = st.columns([1.1, 0.8, 0.8, 1.6, 3.2], vertical_alignment="center")
    b1.button("Resume" if paused else "Pause", key="play_pause", width="stretch", disabled=not active,
              icon=":material/play_arrow:" if paused else ":material/pause:",
              on_click=send, args=(pm.resume if paused else pm.pause,))
    b4.button("Hide detections" if overlay else "Show detections", key="overlay", width="stretch",
              disabled=not active, icon=":material/visibility_off:" if overlay else ":material/visibility:",
              on_click=send, args=(pm.set_overlay, not overlay),
              help="Switch the large panel between the frame with detections and the original frame. "
                   "Everything else keeps working.")
    if not file_src:
        pos.caption("Live source: pausing stops processing; jumping is only possible in a video file.")
        return
    b2.button(f"-{SKIP_S} s", key="back", width="stretch", disabled=not active, on_click=skip, args=(-SKIP_S,))
    b3.button(f"+{SKIP_S} s", key="forward", width="stretch", disabled=not active, on_click=skip, args=(SKIP_S,))
    t, d = number(status.get("video_t")), number(status.get("video_duration"))
    if t is not None and d:
        pos.progress(min(1.0, t / d), text=f"{fmt_time(t)} / {fmt_time(d)}")


@st.fragment(run_every=CHART_REFRESH_S)
def history_view():
    df = io.read_history(last_n=HISTORY_ROWS)
    if df is not None and len(df) >= 2:
        st.altair_chart(history_chart(df, cfg["density"]["low_max"], cfg["density"]["high_min"]),
                        width="stretch")


live_view()
history_view()
