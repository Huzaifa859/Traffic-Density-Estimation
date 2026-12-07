# Real-Time Traffic Density Estimation

A fixed camera looks along a road. For every frame the app measures **road occupancy**,
the share of the marked road area covered by moving vehicles, and labels the traffic
**LOW**, **MEDIUM** or **HIGH**. It works on recorded video and on live streams
(including a phone used as an IP camera). All image processing is in MATLAB (Image
Processing Toolbox only). The user interface is a web app: a React frontend served by a
small Python (FastAPI) server on this computer. The full specification is
[docs/SPEC.md](docs/SPEC.md).

![Live Monitor](docs/screenshots/live_monitor.png)

## Getting started on a new machine

### 1. What you need

| | Notes |
|---|---|
| Windows 10 or 11 | The scripts and paths assume Windows. |
| MATLAB R2019a or newer, with the **Image Processing Toolbox** | A desktop installation with an active licence: the app starts MATLAB with `matlab -batch`, which MATLAB Online cannot do. No other toolbox is used. |
| Python 3.10 or newer (developed on 3.13) | From python.org. Tick **"Add python.exe to PATH"** in the installer. |
| Git (optional) | Only to clone the repository; downloading the ZIP from GitHub also works. |
| A traffic video | A fixed camera looking along a road, in daylight. MP4 or AVI. |

Check MATLAB from a Command Prompt or PowerShell window:

```
matlab -batch "disp(version)"
```

If that prints a version, MATLAB is on PATH. If Windows says `matlab` is not
recognised, that is fine too: step 3 tells the app where it is.

### 2. Get the code

```
git clone https://github.com/Huzaifa859/Traffic-Density-Estimation.git
cd Traffic-Density-Estimation
```

### 3. Tell the app where MATLAB is (only if step 1 did not find it)

The app looks for MATLAB in this order: `matlab_exe` in `frontend/settings.toml`, then
`matlab` on PATH, then `C:\Program Files\MATLAB\R*\bin\matlab.exe` (the newest
release). With a standard installation nothing needs to be set. Otherwise open
`frontend/settings.toml` and set the full path, in single quotes:

```
matlab_exe = 'D:\MATLAB\R2024b\bin\matlab.exe'
```

### 4. Add a video

Copy one or more video files into `data/videos/`. Videos are never committed to git,
so a fresh clone has none. The best footage is taken from a footbridge or a high floor
with a tripod, looking along the road 30 to 60 degrees downward, 720p, in daylight,
without the camera moving (SPEC section 8).

### 5. Start the app

Double-click **`run.bat`** in the project folder. The first time, it creates a Python
virtual environment in `.venv` and installs the packages from `requirements.txt`, which
takes a few minutes; later starts take seconds. The app then opens in your browser at
<http://localhost:8000>. Keep the `run.bat` window open while you use the app; closing
it stops the app. Node.js is not needed: the built website is part of the repository
(`web/dist`).

Starting by hand instead:

```
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
.venv\Scripts\python -m server
```

(`--port 8001` picks another port, `--no-browser` skips opening the browser.) The
original Streamlit interface still works through `run_streamlit.bat`
(<http://localhost:8501>); run one or the other, not both at once.

### 6. First run

1. **Setup**: choose **Video file** and your video. Click the corners of the road area
   on the frame, in order (at least 3 points; the polygon closes by itself). Leave out
   areas that are not road, such as verges, a central reservation or a lamp post. Drag
   a corner to move it, click the **+** between two corners to insert one, double-click
   a corner to delete it, and press Ctrl+Z to undo. The detection settings on the right
   are grouped by pipeline stage, and each has a help tooltip; the defaults are a
   reasonable start. A bar with **Save** appears as soon as something changes; problems
   (for example fewer than 3 corners) are listed there and block saving. Each video
   keeps its own road area and settings.

   ![Setup](docs/screenshots/setup.png)

2. **Live Monitor**: press **Start**. MATLAB takes 10 to 30 s to start, then spends
   about 25 s of video learning the empty road (the background), and the panels start
   updating: a large frame with detections (red) and the road area (yellow), the
   background model, the foreground mask and the preprocessed frame, the
   LOW / MEDIUM / HIGH label, occupancy, FPS, and a chart of the last few minutes
   against the two thresholds. **Stop** ends the run; **Recalibrate** relearns the
   background (for example after the light changes). The video picker next to the
   buttons switches video quickly.

   While a video file runs you can move around in it, and every panel, number and the
   chart follow, because the player controls on the frame drive MATLAB itself:
   - **Pause / Resume**: processing stops on the current frame and continues from it.
   - **Back 10 s / Forward 10 s** and the position bar (click or drag, the time shows
     while you hover): jump in the video.
     The label's smoothing restarts at the new position; a jump longer than a minute
     (Setup > Background model > "Rebuild after a jump longer than") first relearns the
     background, about 25 s of video, because the light may have changed. A jump while
     paused shows that one frame and stays paused.
   - **Hide detections / Show detections**: the large panel shows the original frame or
     the frame with detections; nothing else changes.

   With a live source (phone, stream) only Pause and the detections button are
   available: a live stream cannot jump. A run's history mixes the parts of the video
   you watched, so use an offline evaluation (Evaluation page) for accuracy numbers.

3. **Analysis**: pick any run (the newest is selected; older runs are archived in
   `shared/runs/`) for its duration, mean and peak occupancy, the time spent in each
   class, the occupancy chart over the class bands, and a CSV download.

   ![Analysis](docs/screenshots/analysis.png)

4. **Evaluation**: scores an offline evaluation of a clip (the whole clip, processed
   faster than real time) against labelled windows (see "Ground-truth labels" below):
   accuracy, per-class precision and recall, a confusion matrix, and a threshold sweep
   showing which LOW / HIGH thresholds fit the labels best. Its **Ablation** tab runs
   the same clip with each processing stage switched off, for the comparison table in
   SPEC section 10. (The screenshot uses synthetic labels made from the clip's own
   predictions with every seventh window changed, only to show the page.)

   ![Evaluation](docs/screenshots/evaluation.png)

Thresholds: what counts as LOW, MEDIUM or HIGH depends on the camera (how much road is
visible, perspective, number of lanes), so tune **LOW up to** and **HIGH from** in
Setup > Density classification for each video, ideally with the Evaluation page's
threshold sweep on labelled windows.

### 7. A phone as the live camera

1. Install **IP Webcam** (by Pavel Khlebovich) from the Google Play store on an
   Android phone.
2. Put the phone and the laptop on the same network: the same Wi-Fi, or connect the
   laptop to the phone's hotspot. Public or university Wi-Fi often stops devices from
   reaching each other; a phone hotspot avoids that.
3. In IP Webcam set **Video resolution** to 1280x720 (under Video preferences), then
   tap **Start server**. The phone shows an address such as `http://192.168.1.20:8080`.
4. Check it on the laptop: open that address in a browser; the IP Webcam page should
   load. The stream the app needs is that address followed by `/video`, for example
   `http://192.168.1.20:8080/video`.
5. Mount the phone on a tripod in landscape, looking along the road (see step 4),
   plugged into a power bank, and leave it still: the camera must not move.
6. In **Setup** choose **Phone IP camera (IP Webcam app)**, paste the `/video` URL,
   press **Grab snapshot**, draw the road area on the snapshot and **Save**.
7. On the **Live Monitor** press **Start**. The app starts the frame grabber first
   (it waits up to 20 s for the first frame), then MATLAB. If the stream drops, the
   ingest status shows *Reconnecting* and the run carries on when the phone is back.

Demo fallback: **Video file as a simulated live stream** plays a recorded clip through
the same live path in real time, so live mode can be shown without any network.

### 8. Troubleshooting

| Problem | What to do |
|---|---|
| The browser shows `{"detail":"The web frontend is not built yet..."}` | `web/dist` is missing (for example after deleting it). With Node.js installed: `cd web`, `npm install`, `npm run build`. |
| "MATLAB was not found" | Set `matlab_exe` in `frontend/settings.toml` (step 3). |
| The Live Monitor stays on "starting" for a long time | The first MATLAB start after booting can take up to a minute. If the run fails, the page shows MATLAB's last error lines. |
| "Backend not responding" | MATLAB has not written its status for over 5 s, usually because the computer is overloaded. Stop and start again. |
| Low FPS | Run on mains power: Windows throttles the CPU on battery (on the development laptop the rate fell from 18 to under 6 fps at low battery). Close other heavy programs. The target is at least 5 fps. |
| Many false detections on the road surface | Draw the road area more tightly and check that the camera does not move. For a swaying camera try Setup > Preprocessing > **Cancel camera shake**. Press **Recalibrate** after a sudden lighting change. |
| The Pause / jump buttons do nothing | The backend was started before this feature existed: press **Stop**, then **Start**. Jumping only works for video files. |
| The phone stream does not connect | Same network? Does `http://<phone-ip>:8080` open in the laptop's browser? Try the phone's hotspot instead of public Wi-Fi. Allow Python through the Windows firewall if asked. |
| A banner about processes from an earlier session | The app was closed while MATLAB or the grabber was still running. **Keep watching** takes them over; **Stop them** ends them. |
| The browser shows "This site can't be reached" | `run.bat` is not running or stopped with an error (read its window), or port 8000 is used by another program (start with `python -m server --port 8001`). |

## Using the app

**Each video keeps its own road area and detection settings.** What works depends on
the camera view (road surface, shadows, camera sway, how large vehicles look), so when
you save in Setup the road area and every setting (thresholds, shadow limits,
cleanup, growth, perspective and so on) are stored for that video in
`shared/video_settings.json`. The SPEC's `config.json` holds one set only; switching
video on the Live Monitor or in Setup copies that video's set into it. A video with
nothing saved yet keeps the current road area and settings, and the page asks you to
check them in Setup. (`shared/roi_presets.json`, road areas only, from an earlier
version, is still read.) If `config.json` changes while Setup is open, for example
through the Live Monitor's video picker, Setup reloads it instead of letting Save write
its older values back.

Settings saved for the test video (`Road traffic video for object recognition.mp4`,
a 34-minute motorway clip, moderate traffic, asphalt, steady camera):

| Setting | Value |
|---|---|
| Road area | both carriageways, all lanes, median left out; zones: left and right carriageway |
| Cleanup scaled with distance / smoothing statistic | on / median (see "Image processing improvements after the web app") |
| Growth into weaker pixels | on, 4 px |
| Cancel camera shake (`preprocess.stabilize`) | off (steady camera) |
| LOW up to / HIGH from | 11.5% / 17% |
| Smoothing window / minimum time between label changes / hysteresis | 15 s / 5 s / 1.5 |

It also uses opening by reconstruction, `alpha_fg` 0.002, perspective weighting and
minimum blob 0.0003. The density settings come from an offline evaluation of the whole
34 minutes (the last 8 s, a black end card that reads up to 63%, left out): smoothed
occupancy 10th / 25th / 50th / 75th / 90th percentile 9.2 / 11.0 / 13.1 / 16.0 / 19.0%,
max 31%. The earlier 14% / 24% with 5 s smoothing had been judged on the first 3
minutes, the busiest part: over the whole clip they gave LOW 58%, MEDIUM 41%, HIGH 2%
and about 3.4 label changes a minute. Simulating the backend's classifier on the
logged occupancy, the new values give LOW 21%, MEDIUM 66%, HIGH 13% and about 1.5
changes a minute (the queue at 2 min and the busy stretch at 34 min read HIGH, the
light traffic at 13 min MEDIUM). They are chosen from the spread of occupancy, not
from labels; confirm them with labelled windows and the Evaluation sweep. When the
Live Monitor loops this video, the end card gives a short false HIGH every 34 minutes.

### Ground-truth labels (for the Evaluation page)

One CSV per clip in `data/groundtruth/`, named after the clip (`motorway.csv` for
`motorway.mp4`), with columns `start_s,end_s,label`:

```
start_s,end_s,label
0,5,LOW
5,10,MEDIUM
10,15,HIGH
```

Times are seconds of the video as a player shows them while it plays. Use 5-second
windows, LOW / MEDIUM / HIGH, labelled by two people with disagreements resolved; at
least 150 windows across clips, roughly balanced (SPEC section 10). Choose thresholds
on tuning clips with the sweep, then report accuracy on different test clips.

The **Labels** page writes these files. Pick a clip; it plays one 5-second window at a
time on a loop (1x or 2x), and you press 1, 2 or 3 for LOW, MEDIUM or HIGH (arrow keys
move, N jumps to the next unlabelled window, Space replays). Every label is saved at
once. As a labeller, each person saves their own file (`<clip>__<name>.csv`); with two
labellers the page shows their agreement and Cohen's kappa, lists the windows they
disagree on to settle, and saves the agreed result as `<clip>.csv`, the file the
Evaluation page reads.

MATLAB is found through `frontend/settings.toml` (`matlab_exe`), then `matlab` on
PATH, then `C:\Program Files\MATLAB\R*\bin\matlab.exe`.

The app only accepts connections from this computer (the web server binds to
127.0.0.1; the Streamlit UI has `server.address = "localhost"` in
`.streamlit/config.toml`), because it can start and stop MATLAB and shows stream URLs.

Web server tests and the tests of the shared Python logic and the Streamlit UI (Python
standard library `unittest`, FastAPI's TestClient and Streamlit's `AppTest`; they use a
temporary folder, never the real `shared/`):

```
.venv\Scripts\python -m unittest discover -s server/tests -t .
.venv\Scripts\python -m unittest discover -s frontend/tests -t .
```

Grabber tests (run the real `ingest/grabber.py`, including a local MJPEG camera
stand-in that is taken down and brought back to test reconnecting):

```
.venv\Scripts\python -m unittest discover -s ingest/tests -t .
```

### Live sources

In Setup choose a live source type, enter its URL (or webcam index), press **Grab
snapshot** to draw the ROI on a live frame, and Save. Live Monitor's Start then
launches `ingest/grabber.py`, waits up to 20 s for the first frame, and starts MATLAB.

- **Phone (recommended)**: Android app *IP Webcam*, phone and laptop on the same
  Wi-Fi or hotspot, URL `http://<phone-ip>:8080/video`. Tripod, landscape, fixed angle.
- **Demo fallback**: "Video file as a simulated live stream" plays a clip through the
  grabber in real time, so the whole live path is exercised without a network.
- The grabber can also be run by hand, for example:
  `.venv\Scripts\python ingest/grabber.py --type file --source "data/videos/Road traffic video for object recognition.mp4" --loop`

## Running the backend

All commands run from the repository root. Put a clip in `data/videos/`
and a config at `shared/config.json` (any field left out takes the SPEC 4.1 default;
the default video is `data/videos/Road traffic video for object recognition.mp4`, replacing the SPEC's
`clip1.mp4`, which was removed from the project).

Run the backend (writes status.json, the four JPEGs and history.csv to `shared/`):

```
matlab -batch "addpath('backend'); trafficBackend('shared/config.json')"
```

Stop it by writing the word `stop` to `shared/command.txt` (`recalibrate` rebuilds the
background). Measure end-to-end FPS (runs in a temp folder; the optional third
argument stops it after that many seconds, useful for long videos; run on mains power):

```
matlab -batch "addpath('backend'); benchmarkFps('data/videos/your_clip.mp4', 'shared/config.json', 180)"
```

Batch evaluation output (one row per second of video):

```
matlab -batch "addpath('backend'); evaluateOffline('data/videos/your_clip.mp4', 'shared/config.json', 'eval.csv')"
```

Ablation (SPEC 10; the Evaluation page's Ablation tab runs the same and builds the
table): one offline evaluation per variant into `out/<variant>/eval.csv`:

```
matlab -batch "addpath('backend'); runAblation('data/videos/your_clip.mp4', 'shared/config.json', 'out')"
```

Unit and integration tests (prints a per-file summary; exits with a non-zero code if
any test fails):

```
matlab -batch "addpath('backend/tests'); runAllTests"
```

All tests use synthetic videos and frames generated on the fly; none needs a real
clip. The SPEC section 10 unit tests are:

| SPEC 10 requirement | Test |
|---|---|
| Rectangles of known area give occupancy within 1% | `test_occupancy/testRectanglesThroughPipelineWithinOnePercent` |
| Hysteresis and dwell behave as specified | `test_classify` (first label, hysteresis, dwell tests) |
| Background stops absorbing a stationary rectangle when `occS > slow_above_occ` | `test_bg/testStationaryVehicleAbsorbedSlowerInJam` |

## Web app architecture

```
browser  <-- REST + WebSocket -->  server/ (FastAPI, Python)  <-- files in shared/ -->  backend/ (MATLAB)
  web/ (React)                       reuses frontend/lib                               unchanged
```

- **`server/`** is a thin FastAPI layer over the Python code the Streamlit UI used
  (`frontend/lib`: config rules, the file contract, process management, metrics), so
  both behave the same. MATLAB and the files in `shared/` are exactly as in SPEC
  section 4 plus the documented extensions. It listens on 127.0.0.1 only.
- **One reader of MATLAB's files.** A background task (`server/live.py`) polls
  `status.json`, the four JPEGs, `history.csv` and `ingest_status.json`, keeps the
  newest of each in memory and pushes changes to every open browser tab over a
  WebSocket (`/api/live`). Browsers never read the files, so more tabs do not add file
  reads (Windows cannot replace a file while it is being read).
- **REST endpoints** (`server/api.py`, documented at <http://localhost:8000/api/docs>):
  run control (`/api/run/start`, `stop`, `recalibrate`, `pause`, `resume`, `seek`,
  `overlay`), Setup (`/api/schema`, `/api/config`, `/api/config/validate`,
  `/api/config/for-source`, `/api/videos`, `/api/sources/frame`, `/api/sources/snapshot`),
  runs (`/api/runs`, CSV download), evaluation (`/api/evaluate`, `/api/jobs/evaluation`,
  `/api/jobs/ablation`, `/api/ablations`).
- **`web/`** is React 19 + TypeScript, built with Vite: Tailwind CSS 4 with
  Radix UI primitives (accessible selects, sliders, tabs, tooltips), Motion for
  animation, Recharts for charts, TanStack Query for data fetching, Lucide icons, the
  Geist typeface (bundled, no internet needed). Dark theme by default, light theme in
  the sidebar.
- **Changing the frontend** needs Node.js: `cd web`, `npm install`, then `npm run dev`
  (a development server on <http://localhost:5173> that forwards `/api` to the Python
  server, which must be running) or `npm run build` (writes `web/dist`, which the
  Python server serves). `web/dist` is committed so that running the app needs only
  Python.
- **Tests:** `.venv\Scripts\python -m unittest discover -s server/tests -t .` runs the
  API tests (FastAPI's TestClient on a temporary project root, no MATLAB).

## Implementation notes

SPEC section 0 asks for ambiguous points to be resolved with the simplest option
and recorded here.

Measurements marked "earlier test clip" were made on `clip1.mp4` (2.5 minutes,
1280x720, concrete road, light traffic, swaying camera), which has since been removed
from the project; the motorway video is the test video now.

- **`imadjust_fixed`**: the SPEC does not define the "fixed" limits and config.json
  has no field for them. It is implemented as `imadjust(g)` with MATLAB's default
  limits (`stretchlim`, 1% saturation), computed per frame.
- **ROI pixel mapping**: `makeRoiMask` uses `poly2mask(0.5 + x*w, 0.5 + y*h, h, w)`
  instead of `x*w`. In `poly2mask` the image spans 0.5 to w+0.5, so this maps the
  fractions 0 and 1 exactly to the image edges and a full-frame ROI covers every
  pixel. The difference is half a pixel.
- **Relative `source.path`** is resolved against the repository root (the folder
  that contains `backend/`), not MATLAB's current folder.
- **Median filter padding**: `medfilt2` uses `'symmetric'` padding so frame borders
  are not darkened by zero padding.
- **Unknown config fields are errors**, so a misspelled key cannot be silently
  ignored.
- **Extra validation rules** beyond the SPEC's examples: `median_k` must be odd,
  `alpha_slow <= alpha`, `shadow_v_lo < shadow_v_hi`, `far_weight >= 1`,
  `connectivity` is 4 or 8, and `run.id` may contain only letters, digits, `_` and
  `-` because it names a folder.
- **Frame skipping across the end of a looped video**: the skip count carries over
  the wrap. With 20 frames and `frame_step = 3`, the call after frame 18 returns
  frame 1.
- **`getFrame` returns the source as a third output**: `[frame, ok, src] = getFrame(src, cfg)`.
  The SPEC signature `[frame, ok] = getFrame(src, cfg)` cannot carry LIVE mode's
  `lastSeq` between calls, because MATLAB structs are passed by value. Callers
  always write `[frame, ok, src] = getFrame(src, cfg)`. Two-output calls still work.
- **A frame decode error** in FILE mode returns `ok = false` and issues warning
  `traffic:source:readFailed`.

### Background and foreground

- **`bg.gray` is `single` (0-255 scale), not the SPEC's `uint8`.** With `uint8` the
  running average `(1-a)*bg + a*g` rounds back to the old value unless
  `|g - bg| >= 0.5/a`: 50 gray levels at `alpha = 0.01` and 250 at `alpha_slow = 0.002`.
  The background would then never adapt. `bg.rgb` is `single` on the same 0-255 scale.
- **`buildBackground` returns `[bg, src]` and takes an optional `onProgress(p)`
  callback.** It returns `src` for the same reason as `getFrame`. The SPEC says it
  writes `state=bootstrapping` to `status.json`; the status writer comes later, so
  the main loop will pass a callback that writes it.
- **Bootstrap sampling (FILE mode)**: the first sample is the next frame, then one
  sample every `round(fps * bootstrap_interval_s)` frames. If a non-looping video ends
  first, the frames collected so far are used and warning
  `traffic:background:fewFrames` is issued. No minimum count is defined in the SPEC,
  so the build fails only when no frame could be read.
- **Automatic reset is split in two.** SPEC 5.3 puts the reset in `updateBackground`,
  but that function has no access to the video source. `updateBackground` only
  detects the condition (ROI foreground fraction `> reset_roi_frac` for at least
  `reset_after_s`) and sets `state.bg.resetRequested`. `recalibrateBackground` does
  the rebuild, both for that flag and for the `recalibrate` command. It builds the
  new model separately and only swaps it in on success, and it clears the trigger
  either way so a failed rebuild is not retried on every frame.
- **`updateBackground` takes an optional 8th argument `tNow`** (seconds), which the
  reset timer needs. Without it the reset check is skipped.
- **The update protection radius is fixed at 3 px**, as SPEC 5.3 writes it
  (`strel('disk',3)`). It is a named constant in `initState.m`, not a config field.
- **Shadow suppression lives in `removeShadows.m`**, called from `detectForeground`
  as SPEC 5 describes, so it can be tested on its own. "Below `shadow_hs_tol`" is
  implemented as strict `<`; the V ratio bounds are inclusive.
- **`detectForeground` returns `[fg, info]`.** `info` holds the difference image, the
  threshold used, the Otsu value before the floor, the mask before shadow removal and
  the shadow mask, for debugging.

### Mask cleaning and blobs

- **`cleanMask(fg, cfg, roi, state)` instead of the SPEC's `cleanMask(fg, cfg)`.**
  The SPEC also requires strel objects created once (not per frame) and a final
  intersection with the ROI, and the two-argument signature can do neither.
  `initState` builds `state.se.open` and `state.se.close`; reusing them saves about
  2 ms per frame at 640 px.
- **Operation order**: `imopen` (disk `open_radius`) → `imclose` (disk `close_radius`)
  → `imfill(..., 'holes')` if `fill_holes` → `& roi`. The disks use MATLAB's default
  `strel('disk', r)`, which is a close approximation of a disk. A radius of 0 skips
  that step. No other operations are applied.
- **Stale structuring elements are an error.** `state.se` records the radii it was
  built with. If the config's radii differ, `cleanMask` raises
  `traffic:mask:staleState` instead of silently using the old elements. Morphology
  changes apply immediately on hot reload (SPEC 4.1), so the main loop must rebuild
  them (M3).
- **Area filter**: components with area `< min_area_frac * nnz(roi)` are removed; a
  component of exactly that size is kept. The SPEC has no maximum-area setting, so
  none is applied.
- **`blobs` also has `area`, `centroid` and `minArea`** besides the SPEC's `count` and
  `bbox`. `bbox` follows the `regionprops` convention `[x y width height]`, with x, y
  at the top-left pixel's outer edge.

### Occupancy and classification

- **Perspective weights are computed once in `initState`** (`state.occ.weights`):
  `far_weight` on the top row of the ROI bounding box, falling linearly to 1 on its
  bottom row, the same for every column. A one-row ROI gets weight 1. Like the
  structuring elements, `state.occ` records the settings it was built for, and
  `computeOccupancy` raises `traffic:occupancy:staleState` if the config differs.
- **Time is seconds from one monotonic clock** (`tic`/`toc` in the main loop), not
  MATLAB's `now`, which counts days. `classifyDensity` raises
  `traffic:classify:timeWentBack` if `tNow` decreases.
- **Smoothing window**: `occS` is the mean of the samples with
  `t > tNow - smooth_window_s`. Before the window has filled, it is the mean of the
  samples so far.
- **Exact threshold values (first label)**: `occS <= low_max` is LOW,
  `occS >= high_min` is HIGH, anything between is MEDIUM.
- **Hysteresis may jump over MEDIUM**: LOW goes straight to HIGH when
  `occS > high_min + hysteresis`, and HIGH straight to LOW when
  `occS < low_max - hysteresis`. Otherwise a sudden jam would need two dwell
  periods to show.
- **Dwell starts at the first label**: the first label counts as a change, so the
  next change can happen `min_dwell_s` after it. `state.cls.candidate` shows a change
  that is waiting for the dwell time.

### Main loop and outputs

- **Output folder** is the folder that contains the config file (`shared/` in normal
  use), so tests and `benchmarkFps` can run in a temp folder without touching
  `shared/`.
- **`processFrame.m`** holds the per-frame pipeline (preprocess through
  updateBackground) so `trafficBackend` and `evaluateOffline` run identical code.
- **`writeOutputs(sharedDir, r, bg, roi, info, state, cfg)`**: the SPEC leaves the
  arguments open (`writeOutputs(...)`); the per-frame results are passed as one struct.
- **Images are written at the processed size** (640 px wide by default), so the mask
  lines up with the frame. `annotated.jpg` is therefore the resized frame, not the
  native-resolution one.
- **`frame_idx`** counts processed frames in this run, not source frame numbers.
- **`fps`** is processed frames per second over the last 2 s (display only).
- **history.csv**: the first row of a run replaces any older file. Archiving previous
  runs is the UI's job (M6), so running the backend twice by hand overwrites the first
  run's history.
- **Commands**: `stop` and `recalibrate` are handled. Unknown words are ignored with a
  warning.
- **After any recalibration** (manual or automatic) the label restarts from the plain
  thresholds, as for the first label after bootstrap.
- **Error and exit states**: any error writes `state=error` with the message and is
  rethrown, so `matlab -batch` exits with a non-zero code (verified: 1 on error, 0
  after `stop`). If MATLAB exits while the state still says
  starting/bootstrapping/running (for example Ctrl+C), an `onCleanup` handler writes
  `state=stopped`. The final `stopped` / `ended` status keeps the last frame's values
  (label, occupancy, blob count) with `fps` 0, so the UI can keep showing them.
- **`run_id` on a config error**: read from the raw JSON before validation, so an
  invalid config still reports the run it belongs to (`unknown` only if the file
  cannot be parsed at all).

### Hot reload (M3)

- **`reloadConfigIfChanged`** (the SPEC pseudocode's name) checks the config at most
  once per second. It compares the file's **content** with the last applied content
  instead of the modification time (just as cheap for a small file, and two edits in
  the same second are not missed).
- **What each change rebuilds**:

  | Changed section | Action |
  |---|---|
  | `source` | reopen the source, then as below |
  | `roi`, `proc`, `preprocess` | re-bootstrap: new ROI mask, background and state (label restarts from plain thresholds) |
  | `morphology`, `perspective` | rebuild the structuring elements / perspective weights |
  | everything else | applies from the next frame |
  | `run.id` | ignored while running (it names this run) |

  The new objects are built first and only swapped in if that succeeds;
  `history.csv` continues across a re-bootstrap.
- **Invalid config while running is not applied.** At startup an invalid config is an
  error (`state=error`, exit). During a run the backend keeps the last good config,
  stays `running`, and `status.json` `message` says
  `Config change not applied: <reason>` until the file is fixed or reverted. A file
  that fails to parse is retried once a second later before being reported, in case
  it was caught mid-write.
- **Measured on the earlier test clip**: a threshold edit changed the label 1.02 s after the file
  was written; an invalid edit was reported in 1.05 s; an ROI edit started
  re-bootstrapping after 1.2 s and was running again 4.1 s later.
- **`evaluateOffline`** uses video time (frame timestamps) instead of the wall clock,
  so smoothing and dwell behave as at real-time speed. After bootstrapping it rewinds
  to t = 0 so its rows line up with ground truth labelled from the start of the clip.

### Streamlit frontend (M4)

- **Pages**: `frontend/app.py` uses `st.navigation` with Setup and Live Monitor
  (Analysis and Evaluation come in M6).
- **Run archiving is done in M4**: Start moves the previous run's status.json,
  history.csv and images into `shared/runs/<run_id>/` (and copies config.json there),
  as the SPEC 7.1 startup sequence says, so a new run never overwrites the last one.
  The Analysis page that reads these archives is M6.
- **Stale processes from an earlier Streamlit session** (SPEC 7.2) are left to M7. The
  ProcessManager (held in `st.cache_resource`) starts MATLAB, stops it (write `stop`,
  wait 5 s for a final state, give MATLAB up to 10 s more to exit because its own
  shutdown takes about 5 s, then kill the whole process tree), detects a dead process
  and shows its last stderr lines. MATLAB output goes to `shared/logs/`.
- **Live source types are shown but disabled** until M5; only "Video file" works.
- **config.json is always written complete**: every SPEC 4.1 key, nothing else
  (the backend rejects unknown keys), atomically. Widget ranges equal the backend's
  rules or are narrower, and cross-field rules (low_max < high_min, alpha_slow <=
  alpha, shadow low < high, ROI >= 3 points with area) are checked before Save is
  enabled. A test checks the UI defaults against the SPEC 4.1 example, which the
  MATLAB tests also check, so both sides share the same defaults.
- **ROI clicks**: the first frame is shown 800 px wide; each click is divided by the
  displayed width/height, so the ROI is stored as fractions. The click component
  returns its last click on every rerun; its `unix_time` field tells new clicks apart.
- **Saving while running** applies through hot reload (M3); the page says so.
- **Python tests use `unittest`**, not pytest, so no new dependency was added.

M4 acceptance (in the browser, on the earlier test clip): chose the video, cleared the ROI,
clicked a 5-point ROI around the left carriageway, saved, pressed Start (previous run
archived, "Starting MATLAB", then live panels, label, metrics and chart updating at
about 12 to 16 fps), pressed Stop (state stopped, last values kept, MATLAB exited, no
stderr output).

### Live ingest (M5)

- **Grabber type is inferred from `source.path`** (config.json has no field for it and
  the backend rejects unknown keys): `rtsp://` -> rtsp, `.m3u8` -> hls, youtube.com /
  youtu.be -> youtube, a number -> webcam, an existing file -> file, other http(s) ->
  ipcam. A saved HLS URL without `.m3u8` reloads as "Phone IP camera"; both open the
  URL the same way.
- **Network sources** open through OpenCV's FFmpeg backend with 5 s open and read
  timeouts. Without a read timeout a camera that goes silent (phone off Wi-Fi) could
  block forever; with it the loss is noticed and the backoff (1, 2, 4 ... 30 s) starts.
- **Where the stream URL lives**: only in `shared/config.json` (`source.path`, ignored
  by MATLAB in live mode; git-ignored). The run archive gets a copy with the password
  masked, the UI shows it masked, the grabber never prints it and keeps OpenCV/FFmpeg
  logging silent (their error lines can contain it), and error messages are sanitized.
- **MATLAB live folder** is `<folder of the config>/live`, so `openSource` takes an
  optional second argument (the shared folder). `frame_step` does not apply in live
  mode; the grabber's `--fps` (10) limits the rate.
- **Live bootstrap** samples one frame every `bootstrap_interval_s` of wall-clock time
  (25 s with the defaults) and keeps status.json fresh while it waits.
- **Stall reporting**: when no new frame arrives for 2 s the backend keeps writing
  `state=running` with the last values and `No new frames from the live source for N s`,
  so the UI shows a stalled source rather than "Backend not responding".
- **Stop during startup**: a `stop` command is now honoured while the backend waits for
  the first live frame or for bootstrap frames (previously only in the main loop).
- **Start / Stop order**: Start runs the grabber, waits up to 20 s for a frame (else
  stops it and shows why), then MATLAB. Stop stops MATLAB, then the grabber
  (`ingest.stop`, then terminate). Saving a new source while running restarts the
  grabber on it; the backend follows by hot reload.
- **Setup snapshot** for a live source runs the grabber for up to 10 s (or uses the
  running session's newest frame).

M5 acceptance on the earlier test clip: (1) "Video file as a simulated live stream": snapshot,
Start, bootstrap, live panels at about 7 fps (grabber limit 10 fps), clean Stop.
(2) A local MJPEG stand-in for the IP Webcam app: connected; camera killed ->
"reconnecting" within 1 s and the backend's "No new frames..." message from 2 s;
camera restarted -> connected and processing again 2 s later; clean Stop; the URL
appeared in no log or status file. Not yet tested with a real phone.

### Analysis and Evaluation (M6)

- **Run archiving** was already done in M4; M6 adds the pages and `lib/metrics.py`
  (pandas, numpy and scikit-learn on labels only).
- **Evaluation uses offline evaluations, not Live Monitor histories.** Ground truth is
  in video time, but a file-mode run's `history.csv` has wall-clock timestamps (it
  starts after the bootstrap, runs faster or slower than real time and loops), so it
  cannot be lined up with labels. The Evaluation page runs `evaluateOffline` on a clip
  with the current Setup settings and stores the result as `shared/runs/eval_<clip>_<time>/`
  (`eval.csv`, `config.json`, `meta.json`). Live runs can still be picked, with a
  warning that their times are counted from the first history row.
- **Window labels**: each ground-truth window gets the most common per-second label in
  it (`start_s <= t < end_s`); a tie goes to the label of the window's mean occupancy.
  Windows with no prediction rows are counted separately, not as errors.
- **Threshold sweep**: plain thresholds (`<= low_max` LOW, `>= high_min` HIGH) on the
  logged smoothed occupancy, without hysteresis or dwell, for low_max 2-30% and
  high_min 5-60% in steps of 1 (pairs with low_max < high_min). Shown as a heatmap, a
  top-20 table and a CSV download. Because hysteresis and dwell are left out, the
  sweep's value for the current thresholds can differ slightly from the main result.
- **Video time** in `eval.csv` follows the frames' own timestamps, the clock a player
  uses while playing. On the earlier test clip these ran to 150.4 s although the file's header
  says 144.1 s (4509 frames at 29.97 fps); OpenCV reports the same frame timestamps.
- M6 acceptance (browser, earlier test clip): a finished run shown in Analysis; an offline
  evaluation started from the page finished in about a minute and was selected; with a
  temporary made-up label file (deleted afterwards) the page gave accuracy, per-class
  scores, the confusion matrix and the sweep, and the sweep's best pair (6% / 9%) was
  exactly the rule used to make those labels. No real ground truth exists yet.

### Robustness (M7)

- **Background reset, stale-backend warning, killed-MATLAB error and restart** were
  already in place (M1, M4 and the end-to-end check).
- **Leftover processes after a Streamlit restart** (SPEC 7.2): every process the app
  starts (MATLAB backend, grabber, offline evaluation) is recorded in
  `shared/processes.json` with its PID and exact start time. A restarted server
  checks those entries; a process is only treated as a leftover if it is still
  running with the same start time (Windows reuses PIDs), and stale entries are
  removed. The Live Monitor and Evaluation pages then show the leftovers with two
  buttons: **Keep watching** (the app takes them over: Stop, Recalibrate and the crash
  check work as before; their exit code is unknown) or **Stop them** (backend stopped
  cleanly first, then the grabber; forced if they do not exit). Start is disabled until
  one is chosen, so a second MATLAB is never started next to the first.
- **history.csv is read from its end.** The Live Monitor needs the last 300 rows twice
  a second; it now reads only about the last 36 KB instead of the whole file, which
  grows by one row per second.

**M7 acceptance.** Soak test, 30 minutes on the full live path: a local MJPEG
stand-in for the IP Webcam app streaming the earlier test clip in a loop -> grabber (10 fps) ->
MATLAB LIVE mode, with the Live Monitor open in the browser throughout, sampled
every 10 s. The camera was taken down twice (20 s at minute 10, 60 s at minute 20).

| Measure | Result |
|---|---|
| Backend state | `running` in all 180 samples; 11,359 frames; MATLAB never exited |
| FPS (end to end, excluding the outages) | median 6.8, minimum 5.1, never below 5 |
| status.json freshness | at most 1.2 s old, including during the outages |
| Memory | MATLAB 1.33-1.40 GB, flat (slightly lower at the end); Python about 320 MB, flat |
| Stream drops | "reconnecting" plus "No new frames..." during each outage, then back to connected and processing on its own |

After the 60 s outage, frames resumed up to about 30 s after the camera came back:
the grabber's reconnect wait doubles (1, 2, 4 ... s) up to the SPEC's 30 s cap, so a
long outage means a slower return. Lowering the cap would be a SPEC change.

Restart test: Streamlit was started as its own process, a live run was started from
the browser, then only Streamlit was killed. MATLAB and the grabber kept running (the
backend kept processing). A new server showed the leftover banner (both processes with
PID and start time, Start disabled); **Keep watching** took the run over, and **Stop**
then ended both cleanly (state stopped, ingest ended, registry empty, no processes left).
Note: stopping the server from the Claude preview pane kills its whole process tree,
so leftovers cannot happen there; they can when Streamlit itself crashes or its
`run.bat` window is closed, which is what this test reproduced.

### Live Monitor playback controls (extension after M8)

Asked for after M8: watch the original video at the top and move around in it while
everything else follows. A separate browser video player would play on its own clock
and show a different moment from the one being analysed, so the controls drive the
backend instead. Changes beyond the SPEC:

- **`command.txt` (SPEC 4.2)** also accepts `pause`, `resume`, `seek <seconds>` and
  `overlay on` / `overlay off` (still one command per write; malformed text is ignored
  with a warning, like an unknown word).
- **`status.json` (SPEC 4.3)** has a new state `paused`, rewritten about twice a second
  while paused so the UI can tell it from a dead backend, and three new fields:
  `video_t` and `video_duration` (file mode: position and length in seconds; `null` for
  a live source) and `overlay`.
- **`annotated.jpg` (SPEC 4.4)** is the plain frame while the detections are hidden.
- **New setting `background.seek_rebuild_s`** (default 60 s): a jump longer than this
  rebuilds the background from the new position, then playback continues from there.
  Shorter jumps keep the background, which adapts within seconds.
- After a jump the smoothing window, hysteresis and minimum dwell restart, so the label
  does not carry values from the old position. While paused, a jump processes one frame
  so the panels show the new moment. Live sources ignore `seek` and say so in the status
  message.
- **Live Monitor layout:** a large frame at the top with the label and numbers beside
  it, the background, mask and preprocessed frame in a row below, then the chart. The
  images and numbers still refresh every 0.5 s (SPEC 7.1); the chart refreshes every
  second because it is the heaviest part. Every button label comes from `status.json`,
  so the buttons always show the backend's real state: an on/off switch kept its own
  state and, after the backend restarted, once sent a change nobody made; the "Jump to"
  slider stays visible for the whole run for the same reason (a slider that disappeared
  during a background rebuild came back at 0:00 and that was taken as a jump).
- **A busy file no longer stops the run.** Trying the controls with two browser sessions
  open, the backend once stopped with an error: Windows cannot replace a file while a
  reader has it open, and the SPEC's 5 retries 5 ms apart ran out. Now an image that
  cannot be replaced is skipped for that frame (the next frame writes it again) and
  counted in `state.out.skippedWrites`; a running / paused status that cannot be
  replaced is skipped with a warning; a final state (ended, stopped, error) gets one
  more attempt after 0.2 s and still raises an error if that fails. In a stress test
  with two sessions polling, six status updates in a minute were skipped and the run
  carried on.

Tested end to end on the motorway video in a separate copy of the app: pause (frame
count frozen, status refreshed), +10 s while paused (one frame at the new time, still
paused, smoothing restarted), hiding the detections while paused (the frame redrawn at
once), a jump from 0:41 to 17:25 (one background rebuild, playback from 17:25), and
-10 s (no rebuild).

### End-to-end check before M6

The whole app was exercised in the browser (Setup validation, Start/Stop in file and
live mode, Recalibrate, threshold and source changes while running, MATLAB killed
mid-run, a missing video, `run.bat`). Fixes from that pass:

- If MATLAB died while bootstrapping, the page kept showing "Building the background
  model"; a dead process is now reported first. Its exit code is shown readably
  (Windows reports a killed process as 4294967295).
- A grabber left running after MATLAB died blocked the next Start ("already
  running"); it is now stopped automatically, and Start clears any leftover one.
- "Backend not responding" no longer appears next to "exited unexpectedly".
- During a recalibration or re-bootstrap the metrics keep this run's last values
  instead of dropping to zero.
- Start checks that the video file exists before launching MATLAB (instant message
  instead of an error after 10 to 30 s).
- MATLAB / grabber output is shown in a collapsible "Details" box under the error.
- Setup has a **Discard changes** button.
- The app listens on localhost only (it was reachable from the local network).

### Performance

**Current settings, motorway video** (854x480 at 25 fps, 640 px processing,
frame_step 2, so real time needs 12.5 processed frames per second; growth, opening by
reconstruction and perspective weighting on): `benchmarkFps` over 3 minutes on mains
power gave **mean 13.2 fps, median 13.1, minimum 8.3**, no second below 5 fps, while a
Live Monitor run on the same machine was using the CPU at the same time. With nothing
else running, the Live Monitor's own history showed 16 to 19 fps (a 60 s benchmark:
mean 18.1).

**On battery** a Live Monitor run fell to about 3-7 fps. The cause is Windows power
throttling (EcoQoS): on battery, Windows 11 runs programs without a window in an
efficiency mode, and MATLAB is started with `-batch`, so it has none. Opting the running
MATLAB process out took the same run from 3.5 to about 10.5 fps. The app now does that
for every MATLAB it starts (`frontend/lib/power.py`: live runs, evaluations and runs it
reattaches to); it changes only those processes and nothing on mains power. Battery still
costs clock speed, so plug in for demos.

**Images at display rate.** Writing four JPEGs per frame cost about 38 ms of an 88 ms
frame, while the web app reads them at most every 0.15 s. `writeOutputs` now writes
annotated.jpg at most every 0.15 s and the mask, background and processed images every
0.5 s; the first frame, a frame shown while paused, and the last frame of a run write all
four, and status.json is still written every frame. `cleanMask` applies each distance-
scaled radius to its own band of rows (checked to give identical masks). Together, on
battery and with another run using the CPU, the full loop went from 11.4 to about 16 fps.

**Earlier test clip** (1280x720 at 30 fps, 640 px processing, frame_step 2, before the
detection extensions):

Measured end to end (decode, processing, writing all outputs) on the development
laptop: **mean 7.9 fps, median 6.5, minimum 5.4** over a 150 s run (no second below
the 5 fps target). Per-frame costs: decode 8 ms, preprocess ~32 ms (adapthisteq
19 ms, imresize 12 ms), foreground and shadows ~8 ms, cleanMask 9 ms, filterBlobs
5 ms, writing four JPEGs and status.json ~50 ms. Three optimizations that do not
change any result were applied after profiling:

- `medfilt2` with symmetric padding is ~5 ms; padding with `padarray` first and using
  `medfilt2`'s default padding gives an identical result in ~1 ms.
- Shadow suppression converts only foreground pixels to HSV, not two full frames.
- `atomicMove` uses `java.nio.file.Files.move` (REPLACE_EXISTING, ATOMIC_MOVE) from
  MATLAB's bundled Java runtime, ~2.5 ms per file against ~6 ms for `movefile`. It
  falls back to `movefile` when MATLAB runs without Java.

If more speed is needed, the remaining cost is spread over `cleanMask`, the shadow
regions and `adapthisteq` (about 10 ms each; SPEC 5.4 allows falling back to
`imadjust_fixed`), or process every 3rd frame (`proc.frame_step`).

### Detection improvements after M7

- **New setting `background.alpha_fg` (an extension beyond SPEC 4.1 / 5.3, off by
  default).** The SPEC never updates the background under the foreground mask, so a
  false detection that the model gets wrong once (an edge moved by camera sway)
  stays foreground forever. With `alpha_fg > 0` those pixels are updated too, very
  slowly (`bg += (alpha*keep + alpha_fg*~keep) .* (frame - bg)`), so false
  detections fade out. In heavy traffic (`occS > slow_above_occ`) it is not applied,
  so queues are not absorbed. Default 0 reproduces the SPEC exactly; it must not
  exceed `alpha`. Setup: Background model > "Learning rate under detections".
  Measured on the earlier test clip (swaying camera, light pole in the ROI, about 100 s):

  | alpha_fg | pole zone marked foreground (start / middle / end) | occupancy outside the pole (mean / peak) |
  |---|---|---|
  | 0 (SPEC) | 0.4% / 24% / 19% (locked in) | 3.97% / 14.6% |
  | 0.001 | 0.4% / 19% / 0% | 3.67% / 14.4% |
  | 0.002 | 0.4% / 13% / 0% | 3.54% / 14.6% |
  | 0.005 | 0.4% / 0.4% / 0% | 3.45% / 15.0% |

  0.002 cleared the pole within about a minute while a car
  stopped for 30 s in moderate traffic is only about a third absorbed (0.005 would
  absorb about two thirds). Confirm the value on labelled clips (SPEC 10 ablation).
- **Two more optional settings against partly missing vehicles (extensions, off by
  default).** A diagnosis on the motorway clip showed that the main loss is the
  threshold: bright vehicles push Otsu to about 47 grey levels, so dark and grey
  vehicles on dark asphalt (difference 25-45) only pass in patches; the cleanup trimmed
  about a fifth more and the shadow test about a tenth (mostly real shadows).
  - `foreground.hysteresis_threshold` + `foreground.hysteresis_max_px` (default 4):
    pixels above the threshold are seeds; connected pixels above `thresh_floor` are
    added, but only within `hysteresis_max_px` steps of geodesic dilation (0 = full
    `imreconstruct`). Unlimited growth flooded contrast halos and sway-smeared edges.
  - `morphology.reconstruct_open`: opening by reconstruction
    (`imreconstruct(imopen(fg, se), fg)`) still removes specks but keeps the full shape
    of surviving vehicles.

  Occupancy on the same frames (motorway 90 s / earlier test clip 100 s): current
  8.7% / 5.0%, reconstruction only 12.6% / 6.1%, growth 4 px + reconstruction
  19.5% / 8.9%. On the motorway (dark asphalt) the growth fills dark vehicles completely
  with no halos; on bright concrete with a low sun it mainly adds car shadows darker
  than `shadow_v_lo`, so it suits some cameras and not others. Both are enabled for the
  motorway video. Both settings raise occupancy, so the LOW / HIGH thresholds have to
  be re-checked after changing them.
- **`runAllTests` no longer skips a broken test file silently.** MATLAB's
  `TestSuite.fromFolder` ignores a test file that does not parse; the runner now fails
  if any `test_*.m` contributes no tests.
- **New setting `preprocess.stabilize` + `preprocess.stabilize_max_px` (extension, off
  by default; default limit 8 px).** Measured camera motion: the motorway camera is
  steady (under 0.2 px over the clip); the earlier test clip's camera moved about 0.5 px
  between samples half a second apart (often 2 px), and its view tilted up by about
  70 px during the first 55 s. Every strong edge (road edges, lane lines, rumble strips, drain
  covers) then differs from the background and shows up as long false streaks.
  `stabilizeFrame` estimates the shift of each preprocessed frame against the
  background by phase correlation (Hann window, sub-pixel peak after Foroosh et al.,
  within 0.08 px on synthetic shifts) and shifts the frame back: bilinear for the gray
  frame the detection compares, whole pixels for the colour frame (shadow test and
  display only), with the uncovered border taken from the background. During the
  bootstrap every sample is aligned to the first one. A shift above the limit is not
  corrected; if it lasts `background.reset_after_s` the camera has really moved, and
  the automatic background rebuild (SPEC 5.3) is requested. The limit has to stay
  small: the background is the reference, so with a 16 px limit the tilting clip kept
  being pulled about 14 px back towards its starting view and the road area no longer sat on
  the road. Cost 8.7 ms per frame at 640 px; base MATLAB only (`fft2`, indexing).

  On the earlier test clip the streaks disappeared while the camera was settling, but
  once it had settled the result looked no better than without alignment, so the
  setting is off for the motorway video (steady camera) and stays available for
  swaying cameras.
- **Road area widened to the outer lanes (config only).** The saved road area cut off
  the outermost lane on each side, so vehicles there were missed or cut in half. The
  polygon now reaches the left and right image edges at the bottom (from 73% / 76% of
  the height down to 99.5%). Over the
  first 150 s a truck in the right outer lane and a dark car in the left one are now
  detected, occupancy is unchanged (21.0% to 20.7% after 60 s, the outer lanes add to
  both sides of the ratio) and nothing on the shoulders is detected.
- **Ablation runner (SPEC 10).** `backend/runAblation.m` runs `evaluateOffline` on one
  clip five times: as configured, without contrast enhancement (`contrast = none`),
  without shadow suppression, with a fixed median background (`alpha`, `alpha_slow`
  and `alpha_fg` all 0; the automatic rebuild after a lighting jump still applies), and
  without temporal smoothing (`smooth_window_s` 0.001 s, so occS is the current
  frame's occupancy; hysteresis and the minimum time between label changes stay).
  Each variant's config and `eval.csv` go into a sub-folder of
  `shared/runs/ablation_<clip>_<time>/`, with `progress.json` for the UI. The
  Evaluation page's Ablation tab starts it (it shares the offline evaluation's job
  slot, so only one MATLAB job runs at a time) and builds the table: mean occupancy,
  time per label and label changes per minute for each variant, plus, with a
  ground-truth file, accuracy with the run's thresholds and the best accuracy of the
  threshold sweep (switching a stage off shifts occupancy, so fixed thresholds alone
  would understate it). To allow the fixed background, `background.alpha` may now be 0
  (it had to be above 0); the default is unchanged.
- **Remaining limitations:** after a (re)build of the background on a swaying camera,
  lane markings are slightly smeared in the median background until `alpha_fg` fades
  them. White and silver vehicles on a bright concrete road differ from the road by
  less than the threshold and are often found only in parts or not at all at a
  distance; that needs colour information in the foreground test (not in the SPEC).

### Image processing improvements after the web app

A 10-minute session on the motorway video (1:04-7:40, 20:05-21:31, 30:05-31:31, frames
and masks saved every 15 s) showed where the pipeline loses accuracy: the far third
of the road area was 18% of its pixels but 42% of the occupancy (distant vehicles
merge into one blob); the largest single blob was on average 39% of a frame's
occupancy (one near truck took it from 9% to 23%); and three distant dark cars at
20:22 passed the threshold (142 px) but the 2-pixel opening removed all of them.
Four extensions, all off by default, and one measured decision followed.

- **`morphology.distance_scaling`.** `distanceScale(roi)` gives the apparent size of
  objects at each row: the road area's width there over its widest row (the road has
  the same real width everywhere; about 0.17 at the far edge of the motorway view, so
  far vehicles are about 6 times smaller than near ones, not the 3 that
  `perspective.far_weight` assumes for area). With the option on, the opening and
  closing radii at each row are `round(radius * scale)`, applied band by band, and the
  minimum blob area for each blob is `min_area * scale(centroid row)^2` (at least
  4 px). At 20:22 the distant cars now keep 116 of their 142 pixels instead of none.
- **`density.smooth_method`: `mean` (SPEC 5.2) or `median`** over the smoothing window,
  so one large vehicle passing cannot drag the smoothed occupancy up.
- **`zones`**: a divider line (two points, drawn in Setup on the road-area frame)
  splits the road area into two named zones, for example the two directions. Each gets
  its own occupancy, smoothing, hysteresis, dwell and label (`zoneMasks`,
  `classifyZones` in `processFrame`), reported in `status.json` as `zones` and shown on
  the Live Monitor next to the overall label. Changing the zones rebuilds the state;
  recalibration and jumps reset the zone labels too.
- **`preprocess.gain_compensation`** (`compensateGain`): each frame is scaled so the
  median of the road pixels without traffic in the previous frame matches the
  background (gain limited to 0.5-2, skipped within 1% of 1 or when less than 10% of
  the road is free). A phone's automatic exposure or a passing cloud otherwise turns
  the whole road into detections until the background adapts. The motorway camera is
  steady, so it stays off there; turn it on for phone footage.
- **Contrast enhancement stays on.** Full-length offline runs with `adapthisteq` and
  with `none`: without it occupancy is about 42% lower (mean 8.0% against 13.7%,
  correlation 0.95), but the masks at the truck frames (1:52, 5:56) show why: dark
  vehicles become hollow outlines or disappear (the dark van beside the blue truck,
  much of the truck itself). CLAHE costs time but recovers dark vehicles on dark
  asphalt; the lower occupancy without it is lost vehicles, not removed halos. (This holds
  for the `global` method; the later `color` method does without it.)

The same 7 minutes (1:00-8:00) with the motorway settings:

| Variant | Vehicles found per frame | Label changes | Time HIGH | Smoothed occupancy spread |
|---|---|---|---|---|
| As before | 9.3 | 8 | 32% | 3.85 |
| + distance scaling | 16.3 | 10 | 28% | 3.64 |
| + median smoothing | 9.3 | 8 | 21% | 3.76 |
| Both | 16.3 | 6 | 14% | 3.54 |

Distance scaling finds 75% more separate vehicles (the distant ones were erased or
merged) with almost the same occupancy (15.7% against 16.0%); the median removes most
of the truck-driven HIGH readings. Both are now on for the motorway video, with the two
carriageways as zones (in the first test the left carriageway read HIGH at 32% while
the right read LOW at 12% and the whole road MEDIUM). The LOW / HIGH thresholds were
not retuned; the median runs slightly below the mean, so check them on labelled windows.

### Camera calibration, vehicle counting and speed (extensions)

Three questions the pixel occupancy cannot answer: how much road is really covered (a
far pixel is many square metres, a near one a few square centimetres), how many
vehicles pass, and how fast. All three extensions are off by default.

**Camera calibration (`calibration`).** In Setup, under Camera calibration, drag four
points onto the corners of a rectangle on the road whose size you know (for example one
lane, from the start of one lane-line dash to the start of the next) and enter its width
and length. `groundMap` fits the homography from image to road plane (direct linear
transform on the four points) and derives:

- each pixel's road position in metres, the road area it covers (|det J| of the map,
  which for a homography is |det H| / |w|^3) and the horizon (pixels on or beyond it are
  left out of the road area);
- the camera, by Zhang's method for one plane, assuming square pixels and the optical
  axis through the image centre: its height, field of view and the road point below it.
  On the motorway video: 9.3 m up, 63 degree view, above the central reservation. Setup
  shows these with the road area in square metres and a top-down view of the road
  (lane lines there must come out straight and parallel), so a misplaced point shows;
- `calibration.max_distance_m` (default 150 m, 0 = no limit): road farther than that
  from the nearest part of the road area is left out.

Occupancy then becomes the share of the road surface taken by vehicles: the sum over
foreground pixels of road area times footprint share, over the road area of the ROI in
m^2. The footprint share corrects for height: a vehicle of length L and height h at
distance d hides h*d/(H - h) of road behind its roof (H the camera height), so its image
covers L + h*d/(H - h) of road for L of footprint; `groundMap` uses
1 / (1 + (h/L) * d / (H - h)) for a typical vehicle box (h/L = 0.3, h = 1.5 m)
(`calibration.height_correction`, on by default). Calibration replaces `perspective`,
whose linear `far_weight` approximates the same correction, and distance scaling then
uses the calibrated size (metres per pixel across the road) instead of the road area's
width.

Measured on 1:00-8:00 of the motorway, calibrated on one lane (3.65 m) and one lane-line
cycle (9 m), the usual values for a UK motorway, not measured on site:

| Weighting | Far third of the ROI rows: share of road | Share of occupancy | Mean occupancy | Correlation with pixel occupancy |
|---|---|---|---|---|
| Pixels (SPEC) | 18% (of pixels) | 35% | 14.2% | 1 |
| Linear, `far_weight` 3 | 26% (weighted) | 45% | 15.7% | 0.99 |
| Road area, 150 m limit | 78% | 88% | 24.4% | 0.74 |
| Footprint, 150 m limit | 78% | 80% | 6.3% | 0.83 |
| Footprint, 80 m limit | 72% | 77% | 6.8% | 0.91 |

Plain road area lets the far road dominate, where vehicles look several times longer on
the road plane than they are. With the footprint correction the far third's share of
the occupancy follows its share of the road. The values are now physical (even a jam is
well under 100%), so the LOW / HIGH limits have to be set again from labelled windows;
the motorway settings stay uncalibrated until then. In `test_calibration` a simulated
camera 10 m up is recovered exactly (focal length, height, position), a flat 3 m x 6 m
patch weighs 18 m^2 within 8% near and far although its pixel counts differ ten times,
and a 4.5 x 1.8 x 1.5 m box counts within 25% of its 8.1 m^2 footprint, near and far
within 20% of each other.

**Vehicle counting (`counting`).** In Setup, under the road area, switch on Count
vehicles and drag the cyan count line across the road, low in the picture.
`trackVehicles` follows each vehicle as the bottom centre of its box, where it meets the
road: constant-velocity prediction, then assignment by minimum total cost with
`matchpairs` (the Hungarian method), cost = distance to the prediction over the smaller
of the two box sizes + 0.5 * |log(area ratio)|, at most 1. A track confirmed by 4
matches is counted once, towards the camera (down the image) or away, when it is on the
other side of the line than where it was first seen, has moved at least half its size,
and moves the way it crossed (a box whose bottom jumps over the line as it merges with a
neighbour does not count). With calibration the point is also mapped to the road and the
speed is the least-squares slope of its position over the last 2 s. Tracking runs on
video time for files, so speeds stay right when processing is slower than real time.

The Live Monitor tags each tracked vehicle with its speed and shows the counts, the flow
(crossings in the last minute), the mean speed of those crossings and the density
(vehicles in view per km of road); `history.csv` gains `vehicles_counted`,
`flow_per_min`, `speed_kmh` and `density_per_km`, and the Analysis page plots flow and
speed for the run. Counting adds about 3 ms per frame (14.7 fps in a live run on the
motorway).

Accuracy from line-scan ground truth: the pixel row under the count line, taken from
every frame and stacked over time, shows each crossing vehicle as one streak to count by
eye, with the counted crossings marked on it.

| Stretch | Visible crossings (away / towards) | Counted |
|---|---|---|
| 1:40-2:00 | 39 (16 / 23) | 39 (16 / 23) |
| 4:50-5:20 | 76 (42 / 34) | 73 (42, one of them twice / 31) |

The misses were cars passing side by side. Speeds read 80-110 km/h on the free-flowing
carriageway and 10-30 km/h in the queue on the other, which matches the video.
`counting.split_depth_px` (default 0, off) cuts touching vehicles apart with a
marker-controlled watershed on the distance transform (`splitVehicles`, per blob, scaled
with distance). With depth 3 the first stretch counted 51 instead of 39: it cut buses,
trucks and some cars into pieces that each crossed the line. It stays off.

**Foreground models (measured, not used for the motorway).**

- `foreground.model = "adaptive"`: each pixel gets its own threshold,
  max(`sigma_k` * sigma, `adaptive_floor`), from its noise (a robust variance from the
  median absolute deviation of the bootstrap frames, then learnt with the background).
  On the motorway it made the masks worse: CLAHE changes the road around every vehicle,
  so the low thresholds grow halos (occupancy 13.6% -> 18.8% at 5:02 and 6.3% -> 14.8%
  at 20:57, with no vehicle more), and the busy lanes get a high noise estimate from
  the bootstrap, so the body of the blue truck at 5:02 was lost. It suits footage without local contrast enhancement and a quiet,
  steady background.
- `foreground.edge_cue`: edges the background does not have (Sobel, `edge_thresh` above
  the background's, which is dilated by a pixel so camera jitter does not count) add
  foreground and veto the shadow test for regions with texture inside: a shadow is
  smooth, a dark car has windows and an outline. In the tests a grey car that the
  shadow test cut down to its windows (32%) is kept at over 90%, while a smooth shadow is
  still removed. On eight motorway frames the change was small (occupancy within 6%).

### Shadows from low sun (`foreground.shadow_regions`)

Four minutes of a live run on the motorway (3:49-7:44, frames, masks and background
saved every 8 s) showed shadows detected as vehicles: the evening sun is low behind the
camera on the right, so every vehicle casts a shadow to its left about as large as
itself, and trucks drag long shadows over the hard shoulder. Why the SPEC 5 HSV test
misses them, measured on hand-marked shadow and vehicle areas at 4:36 and 5:01:

- On the lanes it catches about half of a shadow (49% under the truck at 5:01). The
  sunlit road is warm (saturation 0.38) while the shadow is lit by the blue sky, and 46%
  of shadow pixels change saturation by more than `shadow_hs_tol`. A one-sided
  saturation test does not help: these shadows become more saturated, not less.
- On the hard shoulder it catches 8%: that asphalt is nearly colourless (saturation
  0.12), so hue is noise and 53% of shadow pixels fail the hue test.
- The cleanup then puts much of it back. At 5:01 the raw foreground had 11,475 pixels
  and the shadow test removed 2,107, yet the final mask had 12,624: the leftover
  shadow pixels are joined to the vehicle by the closing and the hole filling.
- Two alternatives fail here. A colour-direction test everywhere (the pixel is the
  road's colour, darker; Horprasert et al. 1999) catches 82% of both shadows but also
  20-35% of dark vehicle pixels and removed the shaded side of a blue truck. Texture
  agreement between frame and background (local correlation) cannot separate them:
  the asphalt varies by only 1-2 grey levels.

`shadowRegions` (called from `processFrame` when `foreground.shadow_regions` is on,
Setup: "Remove whole shadow regions") treats shadows as regions in four steps: the
colour-direction test only where the road is nearly colourless (saturation below 0.2)
and only for regions at least ten minimum blob areas large; shadow regions made solid
(closing, majority filter, up to 5 px of growth) through pixels that are darker than
the road and roughly its colour; shadow-coloured pixels with vehicle pixels both above
and below in their column (at most 40 px apart near the camera, scaled with distance)
kept as vehicle, which keeps a truck's shaded side between its roof and wheels and a
car's dark windows; and large shadow regions kept out of the mask after `cleanMask`.

On twelve motorway frames (2:00-7:35 and 20:30) occupancy falls by 10-20% (15.0% to
12.5% at 4:36, 17.3% to 14.7% at 5:01), all of it shadow: the long shadow on the hard
shoulder at 4:36 shrinks to a small piece, the truck at 5:01 ends at its wheels, and
cars lose the shadow on their left. Vehicle counting is unchanged (39 of 39 crossings
on 1:40-2:00). It costs about 9 ms a frame. What it does not do: a dark car can lose
part of its lower edge where it touches its own shadow, and shadows on the grass verge
stay (grass in shade changes hue), so keep the road area on the asphalt. With it on,
check the LOW / HIGH limits again; occupancy reads lower.

### Color detection (`foreground.model = "color"`)

The mask above still missed parts of vehicles (dark sides, bumpers, wheels, the whole
side of a blue truck) and marked pieces of empty road. Two causes, measured on the
motorway video:

- **The contrast enhancement.** CLAHE works tile by tile on every frame, so a vehicle
  also changes the enhanced road around it. On empty road the enhanced gray image
  differs from the background by up to 24-44 levels (99.9th percentile), the plain colors
  by 12-23, while vehicles differ by 61 and 44 (typical). The threshold needed to hide the
  road noise (Otsu picks 42-53) then misses dark vehicles.
- **The shadow tests.** They accept anything from 0.4 to 0.95 of the road's brightness and
  roughly its color, which fits a bumper, a wheel or the side of a black car as well as
  a shadow. And the rule that keeps dark parts with vehicle pixels above and below also
  painted vertical strips of shadow.

`vehicleMask` replaces `detectForeground`, `shadowRegions` and `cleanMask` when
Setup > Foreground and shadows > "Detection method" is `color` (default `global`, the
SPEC's method). It compares plain colors, in four steps:

1. **Difference.** A pixel has changed when a color channel is more than `color_thresh`
   (12) outside the range of the background's 3x3 neighbourhood, so a lane line moved a
   pixel by camera sway is not a change.
2. **Light.** A change is only light (shadow or sun) when the pixel keeps the road's color
   (color distortion below 5%, Horprasert et al. 1999; below 8% if brightness varies little
   around it), or when brightness hardly varies around it: shadows are even, vehicles have
   windows, lamps and edges.
3. **Shape.** Opening by reconstruction, a closing that only passes through changed pixels
   (so road between two cars stays out), then the convex hull of every part that nearly
   fills it already. The hull brings back bumpers, dark sides and windows; the shadow
   beside the vehicle lies outside it. A window cut off by the edge of the picture counts
   as a hole.
4. **Even regions.** A region that is evenly brighter or darker is a patch of light.

![Old mask (left) and color detection (right)](docs/screenshots/mask_before_after.jpg)

Checked against vehicles outlined by hand, pixel by pixel (rows above 165 of 360, where
vehicles are a few pixels tall, left out; one pixel along each outline not counted). All
ten frames come from runs over the whole video:

| | Old mask | Color |
|---|---|---|
| Vehicle area missed | 18.4% | **2.2%** |
| Vehicles less than 80% covered | 34 of 91 | **5 of 91** |
| False road, in % of the vehicle area | 6.7% | **4.9%** |
| ... of it more than 3 px from any vehicle | 4.6% | **1.6%** |
| ... of it more than 8 px from any vehicle | 2.6% | **0.2%** |

Seven of the ten also helped choose the settings (with six others). The last three did
not: 21.2% missed against 1.3% (3.7% before the step for windows at the edge of the
picture, which was added after seeing them), and false road 3.5% against 4.1%. So the new
mask draws slightly generous outlines but hardly any red patches on open road.

Agreement with the labels (408 windows) at the same limits, 11.5 / 17, rises from 47% to
57%, because occupancy rises (mean 12.2% to 14.3%). Always answering MEDIUM also
scores 57%, so this is no reason to trust the labels more. One frame takes about 33 ms
against 34 ms, and 28 ms with the contrast step off, which the color method does not use.

What it does not do: a large, evenly colored part of a vehicle about as bright as the road
(a plain gray truck back, a dark roof) can stay unmarked if it is open to the edge of the
road area; two vehicles that touch may share one outline, with some road between them;
and a strip of the dark contact shadow under a vehicle is marked.

### Known limitations (to check on real footage)

- **Camera sway makes thin static objects look like foreground, and the error locks
  in.** On the earlier test clip the camera moved slightly, so the light pole in the middle of
  the road and the edge of the left barrier appear in the background at two offsets
  and are marked as foreground. Because the background is only updated away from
  foreground pixels (SPEC 5.3), those pixels are never corrected; only the automatic
  reset (80% of the ROI) would clear them. Workaround: draw the ROI on one carriageway
  so it excludes the pole; in the M4 run this removed the pole strip, but short
  diagonal strips along high-contrast lane and barrier edges still appear. Fixed since
  by two extensions: `background.alpha_fg` (foreground pixels fade into the background
  very slowly) and `preprocess.stabilize` (frames are aligned to the background before
  comparing); see "Detection improvements after M7".

- **Touching vehicles merge.** Closing with radius 5 joins vehicles less than about
  10 px apart into one blob, so `blob_count` undercounts in dense traffic (the count
  line is not affected as much: vehicles are counted one by one where they are large
  and apart, see "Camera calibration, vehicle counting and speed"). Occupancy
  (pixel area) is not affected by the merge itself, but closing also fills the gaps
  between vehicles, which raises occupancy slightly in queues.
- **Fixed pixel radii.** `open_radius` and `close_radius` are in processed pixels, so
  their effect depends on `proc.width` and on how large vehicles appear. Distant
  vehicles near the top of the ROI can be small enough for the opening to remove
  them. `min_area_frac` has the same issue, since it is one limit for the whole ROI.

- **Gray vehicles can be removed as shadows.** On a gray road, a gray vehicle whose
  brightness is between `shadow_v_lo` and `shadow_v_hi` of the road has the same hue
  and saturation as a shadow, so the HSV test cannot tell them apart. Vehicles darker
  than `shadow_v_lo` (0.4) times the road are kept. Hue is also unreliable at low
  saturation. Measure this on real clips in the ablation (SPEC 10). The
  `foreground.edge_cue` extension keeps shadow-like regions with texture inside.
- **Automatic reset during a real jam.** If a jam covers more than 80% of the ROI for
  2 s, the background is rebuilt with stopped vehicles in it. Gaps between vehicles
  usually keep occupancy below that, but this needs checking on heavy-traffic footage.
- **`adapthisteq` is local and content-dependent.** A vehicle entering a tile changes
  the enhanced road values around it, which can add false foreground next to
  vehicles. This is part of the contrast ablation. The `color` detection method does
  not use it.
