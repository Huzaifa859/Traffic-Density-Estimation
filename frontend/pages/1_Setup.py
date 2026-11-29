"""Setup page (docs/SPEC.md 7.1): source, road area (ROI) and parameters -> config.json."""
from __future__ import annotations

import copy
from io import BytesIO
from pathlib import Path

import cv2
import streamlit as st
from PIL import Image, ImageDraw
from streamlit_image_coordinates import streamlit_image_coordinates

from lib import config as C
from lib import io
from lib.process import grabber_type
from lib.ui import get_manager

DISPLAY_WIDTH = 800        # SPEC 7.1: snapshot shown at a fixed 800 px width
OTHER_PATH = "Other path..."
# label -> (source.mode, grabber --type). The grabber type is not stored in
# config.json; lib.process.grabber_type infers it from source.path.
SOURCES = {
    "Video file": ("file", None),
    "Video file as a simulated live stream": ("live", "file"),
    "Phone IP camera (IP Webcam app)": ("live", "ipcam"),
    "RTSP stream": ("live", "rtsp"),
    "HLS stream (.m3u8)": ("live", "hls"),
    "YouTube live": ("live", "youtube"),
    "Webcam": ("live", "webcam"),
}
URL_HINTS = {
    "ipcam": ("http://192.168.1.20:8080/video", "Phone and laptop on the same Wi-Fi or hotspot."),
    "rtsp": ("rtsp://user:password@192.168.1.30:554/stream1", "Only cameras you are allowed to use."),
    "hls": ("https://example.org/live/camera.m3u8", "Find it with F12 > Network > filter m3u8 (SPEC 8)."),
    "youtube": ("https://www.youtube.com/watch?v=...", "Best effort: YouTube changes can break stream lookup."),
}


@st.cache_data(show_spinner=False, max_entries=8)
def first_frame(path: str, mtime: float) -> Image.Image | None:
    """First frame of a video, decoded with OpenCV (no processing; SPEC 7.1)."""
    cap = cv2.VideoCapture(path)
    try:
        ok, frame = cap.read()
    finally:
        cap.release()
    if not ok or frame is None:
        return None
    return Image.fromarray(frame[:, :, ::-1])        # BGR -> RGB channel order


def resolve(path: str) -> Path:
    p = Path(path)
    return p if p.is_absolute() else io.ROOT / p


def roi_overlay(img: Image.Image, pts: list[tuple[float, float]]) -> Image.Image:
    """Copy of img (display size) with the ROI polygon drawn on it (UI only)."""
    base = img.convert("RGBA")
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    w, h = base.size
    xy = [(x * w, y * h) for x, y in pts]
    if len(xy) >= 3:
        draw.polygon(xy, fill=(255, 235, 59, 60))
    if len(xy) >= 2:
        draw.line(xy + ([xy[0]] if len(xy) >= 3 else []), fill=(255, 235, 59, 255), width=3)
    for i, (x, y) in enumerate(xy):
        r = 6
        draw.ellipse((x - r, y - r, x + r, y + r), fill=(255, 235, 59, 255), outline=(0, 0, 0, 255))
        draw.text((x + 8, y - 8), str(i + 1), fill=(255, 255, 255, 255))
    return Image.alpha_composite(base, layer).convert("RGB")


def roi_from_cfg(cfg: dict) -> list[tuple[float, float]]:
    return [(float(x), float(y)) for x, y in zip(cfg["roi"]["x"], cfg["roi"]["y"])]


# ----------------------------------------------------------------- page
st.title("Setup")
saved, saved_problems = C.load()
if saved_problems:
    st.warning("The saved config has problems (shown below); fix them and save.")

# If config.json was changed elsewhere while this page was open (the Live
# Monitor's video picker, another browser tab), start again from the file
# instead of letting Save write this page's older values back over it.
saved_text = C.to_json(saved)
if st.session_state.get("setup_seen") not in (None, saved_text):
    for key in [k for k in st.session_state if str(k).startswith(("param_", "src_"))]:
        del st.session_state[key]
    for key in ("roi_pts", "setup_base", "roi_notice"):
        st.session_state.pop(key, None)
    st.info("The settings were changed elsewhere, so this page reloaded them.")
st.session_state.setup_seen = saved_text

if "roi_pts" not in st.session_state:
    st.session_state.roi_pts = roi_from_cfg(saved)
    st.session_state.last_click = None
    st.session_state.roi_source = str(saved["source"]["path"])

def saved_label(cfg: dict) -> str:
    if cfg["source"]["mode"] == "file":
        return "Video file"
    try:
        t = grabber_type(cfg["source"]["path"])
    except ValueError:
        t = "ipcam"
    return next(label for label, (m, g) in SOURCES.items() if m == "live" and g == t)


# 1. Source ----------------------------------------------------------------
st.subheader("1. Source")
labels = list(SOURCES)
initial_label = saved_label(saved)
source_label = st.selectbox("Source type", labels, index=labels.index(initial_label), key="src_type")
mode, gtype = SOURCES[source_label]
same_kind = source_label == initial_label
saved_path = str(saved["source"]["path"])
source_problems: list[str] = []
loop = False

if gtype in (None, "file"):
    videos = [p.relative_to(io.ROOT).as_posix() if p.is_relative_to(io.ROOT) else str(p)
              for p in io.list_videos()]
    options = videos + [OTHER_PATH]
    current = saved_path if same_kind else (videos[0] if videos else "")
    index = options.index(current) if current in options else len(options) - 1
    col_video, col_loop = st.columns([4, 1])
    choice = col_video.selectbox("Video", options, index=index, key="src_video",
                                 help="Files in data/videos, or any other path.")
    source_path = (col_video.text_input("Path to a video file", value=current if current not in videos else "", key="src_path")
                   if choice == OTHER_PATH else choice)
    loop = col_loop.toggle("Loop", value=bool(saved["source"]["loop"]) if same_kind else True, key="src_loop",
                           help="Start again at the end of the video.")
    if gtype == "file":
        st.caption("The grabber plays the file in real time like a camera (demo fallback, SPEC 8).")
    if not videos:
        st.caption("Tip: put traffic videos in data/videos to list them here.")
    if source_path and not resolve(source_path).is_file():
        source_problems.append(f"File not found: {resolve(source_path)}")
elif gtype == "webcam":
    start_index = int(saved_path) if same_kind and saved_path.isdigit() else 0
    source_path = str(int(st.number_input("Webcam index", 0, 9, start_index, key="src_webcam",
                                          help="0 is usually the built-in camera.")))
    st.caption("For pipeline testing only, for example pointed at a screen playing traffic video.")
else:
    placeholder, note = URL_HINTS[gtype]
    source_path = st.text_input("Stream URL", value=saved_path if same_kind else "", placeholder=placeholder, key="src_url",
                                type="password" if gtype == "rtsp" else "default", help=note).strip()
    st.caption(note + " The URL is stored only in shared/config.json (not in logs or archives).")
    if source_path:
        scheme_ok = {"ipcam": ("http://", "https://"), "hls": ("http://", "https://"),
                     "youtube": ("http://", "https://"), "rtsp": ("rtsp://", "rtsps://")}[gtype]
        if not source_path.lower().startswith(scheme_ok):
            source_problems.append(f"The URL should start with {' or '.join(scheme_ok)}.")
        elif gtype == "youtube" and not any(s in source_path.lower() for s in ("youtube.com/", "youtu.be/")):
            source_problems.append("That does not look like a YouTube link.")
for msg in source_problems:
    st.error(msg)

# Each video keeps its own road area and detection settings: switching the
# source loads the ones saved for it (the parameter widgets below restart
# from them).
if st.session_state.get("roi_source") != source_path:
    if "roi_source" in st.session_state and source_path:
        applied, found_settings, found_roi = C.apply_settings(saved, source_path)
        if found_roi:
            st.session_state.roi_pts = list(zip(applied["roi"]["x"], applied["roi"]["y"]))
        if found_settings:
            for key in [k for k in st.session_state if str(k).startswith("param_")]:
                del st.session_state[key]
            st.session_state.setup_base = (source_path, applied)
        if found_settings:
            st.session_state.roi_notice = ("info", "Loaded the road area and settings saved for this source.")
        elif found_roi:
            st.session_state.roi_notice = ("info", "Loaded the road area saved for this source.")
        else:
            st.session_state.roi_notice = ("warning", "Nothing has been saved for this source yet. The current "
                                           "road area and settings are kept; adjust them below if they do not fit.")
    st.session_state.roi_source = source_path
setup_base = st.session_state.get("setup_base")
base = setup_base[1] if setup_base and setup_base[0] == source_path else saved

snapshot = None
if mode == "file":
    if source_path and resolve(source_path).is_file():
        abs_path = resolve(source_path)
        snapshot = first_frame(str(abs_path), abs_path.stat().st_mtime)
        if snapshot is None:
            st.error(f"Could not read a frame from {source_path}.")
else:
    if st.button("Grab snapshot", disabled=not source_path or bool(source_problems),
                 help="Runs the grabber for a few seconds and shows its newest frame."):
        with st.spinner("Connecting to the live source (up to 10 s)..."):
            try:
                data, problem = get_manager().snapshot(source_path, loop)
            except ValueError as e:
                data, problem = None, str(e)
        if data:
            st.session_state.live_snapshot = (source_path, data)
        else:
            st.error(f"No frame from the live source: {problem}")
    snap = st.session_state.get("live_snapshot")
    if snap and snap[0] == source_path:
        snapshot = Image.open(BytesIO(snap[1])).convert("RGB")

# 2. Road area -------------------------------------------------------------
st.subheader("2. Road area (ROI)")
st.caption("Click the corners of the road area on the image, in order. "
           "At least 3 points. The polygon closes automatically. Each video keeps its own road area "
           "and settings (saved with Save).")
notice = st.session_state.get("roi_notice")
if notice:
    (st.info if notice[0] == "info" else st.warning)(notice[1])


def undo():
    if st.session_state.roi_pts:
        st.session_state.roi_pts.pop()


def clear():
    st.session_state.roi_pts = []


def reset():
    st.session_state.roi_pts = roi_from_cfg(saved)


b1, b2, b3, b4 = st.columns([1, 1, 1.4, 4])
b1.button("Undo", on_click=undo, disabled=not st.session_state.roi_pts, width="stretch")
b2.button("Clear", on_click=clear, disabled=not st.session_state.roi_pts, width="stretch")
b3.button("Reset to saved", on_click=reset, width="stretch")
n_pts = len(st.session_state.roi_pts)
b4.markdown(f"**{n_pts} point{'s' if n_pts != 1 else ''}**"
            + ("" if n_pts >= 3 else " (need at least 3)"))

if snapshot is not None:
    shown = snapshot.resize((DISPLAY_WIDTH, round(snapshot.height * DISPLAY_WIDTH / snapshot.width)))
    click = streamlit_image_coordinates(roi_overlay(shown, st.session_state.roi_pts),
                                        width=DISPLAY_WIDTH, key="roi_click", cursor="crosshair")
    # The component returns its last click on every rerun; unix_time tells new clicks apart.
    if click and click.get("unix_time") != st.session_state.last_click:
        st.session_state.last_click = click.get("unix_time")
        fx = min(max(click["x"] / click["width"], 0.0), 1.0)
        fy = min(max(click["y"] / click["height"], 0.0), 1.0)
        st.session_state.roi_pts.append((round(fx, 4), round(fy, 4)))
        st.rerun()
elif mode == "live":
    st.info("Grab a snapshot from the live source to draw the road area.")
else:
    st.info("Choose a readable video to draw the road area.")

# 3. Parameters ------------------------------------------------------------
st.subheader("3. Parameters")
new = copy.deepcopy(base)
for section in C.SECTION_TITLES:
    with st.expander(C.SECTION_TITLES[section]):
        for p in (q for q in C.PARAMS if q.section == section):
            key = f"param_{p.section}_{p.key}"
            value = base[p.section][p.key]
            if p.kind == "bool":
                v = st.toggle(p.label, value=bool(value), key=key, help=p.help or None)
            elif p.kind == "choice":
                idx = p.choices.index(value) if value in p.choices else 0
                v = st.selectbox(p.label, p.choices, index=idx, key=key, help=p.help or None)
            else:
                lo, hi = p.lo, p.hi
                num = value if isinstance(value, (int, float)) and not isinstance(value, bool) else lo
                num = min(max(num, lo), hi)
                if p.kind == "int":
                    v = st.slider(p.label, int(lo), int(hi), int(round(num)), int(p.step),
                                  key=key, help=p.help or None)
                else:
                    fmt = "%.4f" if p.step < 0.01 else "%.2f" if p.step < 1 else "%.1f"
                    v = st.slider(p.label, float(lo), float(hi), float(num), float(p.step),
                                  format=fmt, key=key, help=p.help or None)
            new[p.section][p.key] = C.clean_number(p, v)

new["source"] = {"mode": mode, "path": source_path or "", "loop": bool(loop)}
new["roi"] = {"x": [x for x, _ in st.session_state.roi_pts], "y": [y for _, y in st.session_state.roi_pts]}
new["run"] = saved["run"]

# Save ---------------------------------------------------------------------
st.divider()
problems = source_problems + C.validate(new)
unsaved = not C.same(new, saved)
for msg in C.validate(new):
    st.error(msg)
def discard():
    """Back to the saved config: drop every widget's edited value and the ROI edits."""
    for key in [k for k in st.session_state if str(k).startswith(("param_", "src_"))]:
        del st.session_state[key]
    st.session_state.roi_pts = roi_from_cfg(saved)
    st.session_state.roi_source = str(saved["source"]["path"])
    st.session_state.pop("roi_notice", None)
    st.session_state.pop("setup_base", None)


col_save, col_discard, col_note = st.columns([1, 1.4, 3.6])
col_discard.button("Discard changes", on_click=discard, disabled=not unsaved, width="stretch",
                   help="Undo all unsaved edits on this page.")
if col_save.button("Save", type="primary", disabled=bool(problems) or not unsaved, width="stretch"):
    C.save(new, remember=True)
    st.session_state.setup_seen = C.to_json(new)     # our own change, not an outside one
    st.session_state.pop("roi_notice", None)
    st.session_state.pop("setup_base", None)
    pm = get_manager()
    if pm.is_running() and new["source"] != saved["source"]:
        # The backend reopens the source by hot reload; the grabber feeding
        # it must follow the new source too.
        if pm.grabber_running():
            pm.stop_grabber()
        if mode == "live":
            pm.start_grabber(source_path, loop)
    st.session_state.setup_flash = (
        "Saved. The running backend applies it within about 1 s; source, ROI and "
        "processing changes rebuild the background first." if pm.is_running()
        else "Saved shared/config.json.")
    st.rerun()
if "setup_flash" in st.session_state:
    st.success(st.session_state.pop("setup_flash"))
col_note.caption("Unsaved changes." if unsaved else "Saved settings are shown.")
