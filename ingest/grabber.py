"""Live frame grabber (docs/SPEC.md section 6). I/O only: decode, optional downscale, JPEG encode.

    python ingest/grabber.py --type {ipcam,rtsp,hls,youtube,webcam,file} --source <url|path|index>
                             [--fps 10] [--max-width 1280] [--loop] [--out shared/live]

Writes the newest frame to <out>/latest.jpg and then <out>/latest.json
({"seq", "ts", "width", "height"}), both atomically (SPEC 4.6), and its own
state to <out>/../ingest_status.json ({"state", "fps", "last_frame_ts",
"message"} with state connected | reconnecting | ended | error).

On a read failure it reconnects with exponential backoff (1, 2, 4, ... up to
30 s). For youtube the stream URL is resolved again on every reconnect
because it expires. Stops cleanly when <out>/../ingest.stop appears or on
Ctrl+C. The source URL and any credentials are never written to the status
file or printed.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
from datetime import datetime
from pathlib import Path

TYPES = ("ipcam", "rtsp", "hls", "youtube", "webcam", "file")
JPEG_QUALITY = 90               # SPEC 6: encode JPEG at quality 90
BACKOFF_START_S = 1             # SPEC 6: reconnect after 1, 2, 4, ... seconds
BACKOFF_MAX_S = 30
FPS_WINDOW_S = 2                # window for the reported fps (display only)
STATUS_EVERY_S = 1              # refresh ingest_status.json this often while connected
NET_TIMEOUT_MS = 5000           # give up opening / reading a network stream after 5 s
WRITE_RETRIES = 5               # SPEC 4.4: retry a locked file 5 times, 5 ms apart
WRITE_RETRY_S = 0.005
YOUTUBE_FORMAT = "best[height<=480]"
URL_RE = re.compile(r"[a-zA-Z][a-zA-Z0-9+.-]*://\S+")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--type", required=True, choices=TYPES)
    p.add_argument("--source", required=True, help="URL, file path or webcam index")
    p.add_argument("--fps", type=float, default=10.0, help="maximum frames written per second")
    p.add_argument("--max-width", type=int, default=1280, help="downscale wider frames to this width")
    p.add_argument("--loop", action="store_true", help="file: start again at the end")
    p.add_argument("--out", default="shared/live", help="folder for latest.jpg / latest.json")
    a = p.parse_args(argv)
    if a.fps <= 0:
        p.error("--fps must be positive")
    if a.max_width < 16:
        p.error("--max-width must be at least 16")
    return a


def sanitize(text: str, source: str) -> str:
    """Remove the source and any URL from a message (they may hold credentials)."""
    text = str(text).replace(source, "<source>") if source else str(text)
    return URL_RE.sub("<url>", text)


def now_iso() -> str:
    return datetime.now().isoformat(timespec="seconds")


def write_atomic(path: Path, data: bytes) -> bool:
    """Write to a temp file and os.replace it; False if the target stays locked."""
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_bytes(data)
    for _ in range(WRITE_RETRIES):
        try:
            os.replace(tmp, path)
            return True
        except PermissionError:          # the backend is reading it right now
            time.sleep(WRITE_RETRY_S)
    return False


class Grabber:
    def __init__(self, args: argparse.Namespace):
        self.args = args
        self.out = Path(args.out)
        self.out.mkdir(parents=True, exist_ok=True)
        self.status_path = self.out.parent / "ingest_status.json"
        self.stop_path = self.out.parent / "ingest.stop"
        self.seq = self._previous_seq() + 1
        self.emit_times: list[float] = []
        self.last_frame_ts = ""
        self.cv2 = None

    # ------------------------------------------------------------- status
    def _previous_seq(self) -> int:
        # Continue after the last seq so the backend never sees a repeat.
        try:
            return int(json.loads((self.out / "latest.json").read_text())["seq"])
        except (OSError, ValueError, KeyError, TypeError):
            return -1

    def fps(self) -> float:
        if len(self.emit_times) < 2:
            return 0.0
        return (len(self.emit_times) - 1) / (self.emit_times[-1] - self.emit_times[0])

    def status(self, state: str, message: str = "") -> None:
        body = {"state": state, "fps": round(self.fps(), 2), "last_frame_ts": self.last_frame_ts,
                "message": sanitize(message, self.args.source)}
        write_atomic(self.status_path, json.dumps(body).encode("utf-8"))

    def stop_requested(self) -> bool:
        return self.stop_path.exists()

    # ------------------------------------------------------------ capture
    def open(self):
        cv2 = self.cv2
        t, src = self.args.type, self.args.source
        # Network sources: FFmpeg with explicit timeouts. Without a read timeout
        # a camera that goes silent (phone off Wi-Fi) could block read() forever.
        net_params = [cv2.CAP_PROP_OPEN_TIMEOUT_MSEC, NET_TIMEOUT_MS,
                      cv2.CAP_PROP_READ_TIMEOUT_MSEC, NET_TIMEOUT_MS]
        if t == "webcam":
            backend = cv2.CAP_DSHOW if sys.platform == "win32" else cv2.CAP_ANY
            cap = cv2.VideoCapture(int(src), backend)
        elif t == "file":
            cap = cv2.VideoCapture(src)
        elif t == "youtube":
            import yt_dlp
            opts = {"format": YOUTUBE_FORMAT, "quiet": True, "no_warnings": True, "noprogress": True}
            with yt_dlp.YoutubeDL(opts) as ydl:
                url = ydl.extract_info(src, download=False)["url"]
            cap = cv2.VideoCapture(url, cv2.CAP_FFMPEG, net_params)
        else:
            cap = cv2.VideoCapture(src, cv2.CAP_FFMPEG, net_params)
        if not cap.isOpened():
            cap.release()
            raise ConnectionError("could not open the source")
        return cap

    def emit(self, frame) -> None:
        cv2 = self.cv2
        h, w = frame.shape[:2]
        if w > self.args.max_width:
            nh = max(1, round(h * self.args.max_width / w))
            frame = cv2.resize(frame, (self.args.max_width, nh), interpolation=cv2.INTER_AREA)
            h, w = frame.shape[:2]
        ok, jpg = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, JPEG_QUALITY])
        if not ok:
            return
        if not write_atomic(self.out / "latest.jpg", jpg.tobytes()):
            return                      # skip this frame rather than publish a mismatched seq
        self.last_frame_ts = now_iso()
        meta = {"seq": self.seq, "ts": self.last_frame_ts, "width": int(w), "height": int(h)}
        if write_atomic(self.out / "latest.json", json.dumps(meta).encode("utf-8")):
            self.seq += 1
            t = time.monotonic()
            self.emit_times = [x for x in self.emit_times if x > t - FPS_WINDOW_S] + [t]

    # --------------------------------------------------------------- loop
    def run(self) -> int:
        if self.args.type == "rtsp":
            # SPEC 6: must be set before cv2 is imported.
            os.environ["OPENCV_FFMPEG_CAPTURE_OPTIONS"] = "rtsp_transport;tcp"
        # Keep OpenCV/FFmpeg quiet: their own error lines can contain the URL.
        os.environ.setdefault("OPENCV_LOG_LEVEL", "SILENT")
        os.environ.setdefault("OPENCV_FFMPEG_LOGLEVEL", "-8")
        import cv2
        self.cv2 = cv2
        self.stop_path.unlink(missing_ok=True)

        backoff = BACKOFF_START_S
        min_interval = 1.0 / self.args.fps
        while not self.stop_requested():
            try:
                cap = self.open()
            except Exception as e:  # noqa: BLE001 - any open failure means retry
                self.status("reconnecting", f"Cannot open the source ({type(e).__name__}: {e}); "
                                            f"retrying in {backoff} s")
                if self._sleep(backoff):
                    break
                backoff = min(backoff * 2, BACKOFF_MAX_S)
                continue

            is_file = self.args.type == "file"
            native_fps = cap.get(cv2.CAP_PROP_FPS) if is_file else 0
            frame_period = 1.0 / native_fps if native_fps and native_fps > 0 else 0
            next_frame_t = time.monotonic()
            last_emit = -1e9
            last_status = time.monotonic()
            self.status("connected")
            failed = False
            while not self.stop_requested():
                if frame_period:        # file: pace reading to real time
                    delay = next_frame_t - time.monotonic()
                    if delay > 0:
                        time.sleep(delay)
                    next_frame_t = max(next_frame_t + frame_period, time.monotonic() - frame_period)
                ok, frame = cap.read()
                if not ok or frame is None:
                    if is_file and self.args.loop:
                        cap.set(cv2.CAP_PROP_POS_FRAMES, 0)
                        ok, frame = cap.read()
                    if not ok or frame is None:
                        failed = True
                        break
                backoff = BACKOFF_START_S
                t = time.monotonic()
                if t - last_emit >= min_interval:
                    last_emit = t
                    self.emit(frame)
                    if t - last_status >= STATUS_EVERY_S:
                        last_status = t
                        self.status("connected")
            cap.release()
            if not failed:
                break                   # stop requested
            if is_file and not self.args.loop:
                self.status("ended", "End of the video file.")
                return 0
            self.status("reconnecting", f"Lost the source; retrying in {backoff} s")
            if self._sleep(backoff):
                break
            backoff = min(backoff * 2, BACKOFF_MAX_S)

        self.stop_path.unlink(missing_ok=True)
        self.status("ended", "Stopped.")
        return 0

    def _sleep(self, seconds: float) -> bool:
        """Sleep, but wake early (and return True) if a stop is requested."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if self.stop_requested():
                return True
            time.sleep(0.1)
        return False


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    grabber = Grabber(args)
    try:
        return grabber.run()
    except KeyboardInterrupt:
        grabber.status("ended", "Stopped (Ctrl+C).")
        return 0
    except Exception as e:  # noqa: BLE001 - report, never with the URL
        grabber.status("error", f"{type(e).__name__}: {e}")
        print(sanitize(f"grabber error: {type(e).__name__}: {e}", args.source), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
