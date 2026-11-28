"""Setup page (docs/SPEC.md 7.1): source, road area (ROI) and parameters -> config.json."""
from __future__ import annotations

import copy
from pathlib import Path

import cv2
import streamlit as st
from PIL import Image, ImageDraw
from streamlit_image_coordinates import streamlit_image_coordinates

from lib import config as C
from lib import io
from lib.ui import get_manager

DISPLAY_WIDTH = 800        # SPEC 7.1: snapshot shown at a fixed 800 px width
OTHER_PATH = "Other path..."
SOURCE_TYPES = {
    "Video file": "file",
    "Phone IP camera (milestone M5)": None,
    "RTSP stream (milestone M5)": None,
    "HLS stream (milestone M5)": None,
    "YouTube live (milestone M5)": None,
    "Webcam (milestone M5)": None,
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

if "roi_pts" not in st.session_state:
    st.session_state.roi_pts = roi_from_cfg(saved)
    st.session_state.last_click = None

# 1. Source ----------------------------------------------------------------
st.subheader("1. Source")
source_label = st.selectbox("Source type", list(SOURCE_TYPES))
if SOURCE_TYPES[source_label] is None:
    st.info("Live sources (phone camera, RTSP, HLS, YouTube, webcam) are added in "
            "milestone M5. Choose **Video file** for now.")
    st.stop()

videos = [p.relative_to(io.ROOT).as_posix() if p.is_relative_to(io.ROOT) else str(p)
          for p in io.list_videos()]
options = videos + [OTHER_PATH]
current = saved["source"]["path"]
index = options.index(current) if current in options else len(options) - 1
col_video, col_loop = st.columns([4, 1])
choice = col_video.selectbox("Video", options, index=index,
                             help="Files in data/videos, or any other path.")
video_path = (col_video.text_input("Path to a video file", value=current if current not in videos else "")
              if choice == OTHER_PATH else choice)
loop = col_loop.toggle("Loop", value=bool(saved["source"]["loop"]),
                       help="Start again at the end of the video.")

snapshot = None
if video_path:
    abs_path = resolve(video_path)
    if abs_path.is_file():
        snapshot = first_frame(str(abs_path), abs_path.stat().st_mtime)
        if snapshot is None:
            st.error(f"Could not read a frame from {video_path}.")
    else:
        st.error(f"File not found: {abs_path}")
if not videos:
    st.caption("Tip: put traffic videos in data/videos to list them here.")

# 2. Road area -------------------------------------------------------------
st.subheader("2. Road area (ROI)")
st.caption("Click the corners of the road area on the image, in order. "
           "At least 3 points. The polygon closes automatically.")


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
else:
    st.info("Choose a readable video to draw the road area.")

# 3. Parameters ------------------------------------------------------------
st.subheader("3. Parameters")
new = copy.deepcopy(saved)
for section in C.SECTION_TITLES:
    with st.expander(C.SECTION_TITLES[section]):
        for p in (q for q in C.PARAMS if q.section == section):
            key = f"param_{p.section}_{p.key}"
            value = saved[p.section][p.key]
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

new["source"] = {"mode": "file", "path": video_path or "", "loop": bool(loop)}
new["roi"] = {"x": [x for x, _ in st.session_state.roi_pts], "y": [y for _, y in st.session_state.roi_pts]}
new["run"] = saved["run"]

# Save ---------------------------------------------------------------------
st.divider()
problems = C.validate(new)
unsaved = not C.same(new, saved)
for msg in problems:
    st.error(msg)
col_save, col_note = st.columns([1, 4])
if col_save.button("Save", type="primary", disabled=bool(problems) or not unsaved, width="stretch"):
    C.save(new)
    st.session_state.setup_flash = (
        "Saved. The running backend applies it within about 1 s; source, ROI and "
        "processing changes rebuild the background first." if get_manager().is_running()
        else "Saved shared/config.json.")
    st.rerun()
if "setup_flash" in st.session_state:
    st.success(st.session_state.pop("setup_flash"))
col_note.caption("Unsaved changes." if unsaved else "Saved settings are shown.")
