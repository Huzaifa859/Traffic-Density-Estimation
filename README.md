# Real-Time Traffic Density Estimation

MATLAB (Image Processing Toolbox) backend, Python + Streamlit frontend. The full
specification is [docs/SPEC.md](docs/SPEC.md). Setup and demo instructions are
written in milestone M8.

## Running the app

Double-click `run.bat`, or from the repository root:

```
.venv\Scripts\streamlit run frontend/app.py
```

1. **Setup**: choose a video from `data/videos`, click the corners of the road area on
   the first frame (Undo / Clear / Reset to saved), adjust parameters, **Save**.
2. **Live Monitor**: pick the **Video** to run (any file in `data/videos`), **Start**
   (MATLAB takes 10 to 30 s to start, then builds the background), watch the panels,
   label and chart, **Stop** when done.

**Each video keeps its own road area.** A road area belongs to one camera view, so
when you save in Setup the ROI is remembered for that video (`shared/roi_presets.json`;
the SPEC's `config.json` holds one ROI only). Switching video on the Live Monitor or in
Setup restores that video's road area; a video that has none yet keeps the previous one
and the page asks you to draw one in Setup. Other settings (thresholds and so on) are
shared by all videos.
3. **Analysis**: pick any run (newest first; earlier runs are archived in
   `shared/runs/`) to see its duration, mean and peak occupancy, time per class, the
   occupancy chart over the LOW / MEDIUM / HIGH bands, and download its CSV.
4. **Evaluation**: run an offline evaluation of a clip (or pick an earlier result),
   choose its ground-truth labels, and get accuracy, per-class precision and recall, a
   confusion matrix and a threshold sweep.

### Ground-truth labels (for the Evaluation page)

One CSV per clip in `data/groundtruth/`, named after the clip (`clip1.csv` for
`clip1.mp4`), with columns `start_s,end_s,label`:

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

MATLAB is found through `frontend/settings.toml` (`matlab_exe`), then `matlab` on
PATH, then `C:\Program Files\MATLAB\R*\bin\matlab.exe`.

The app only accepts connections from this computer (`.streamlit/config.toml`,
`server.address = "localhost"`), because it can start and stop MATLAB and shows
stream URLs. Change it to `"0.0.0.0"` only if you want to open it from another device.

Frontend tests (Python standard library `unittest` and Streamlit's `AppTest`; they use
a temporary folder, never the real `shared/`):

```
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
  `.venv\Scripts\python ingest/grabber.py --type file --source data/videos/clip1.mp4 --loop`

## Running the backend

All commands run from the repository root. Put a clip at `data/videos/clip1.mp4`
and a config at `shared/config.json` (any field left out takes the SPEC 4.1 default).

Run the backend (writes status.json, the four JPEGs and history.csv to `shared/`):

```
matlab -batch "addpath('backend'); trafficBackend('shared/config.json')"
```

Stop it by writing the word `stop` to `shared/command.txt` (`recalibrate` rebuilds the
background). Measure end-to-end FPS over a whole clip (runs in a temp folder):

```
matlab -batch "addpath('backend'); benchmarkFps('data/videos/clip1.mp4', 'shared/config.json')"
```

Batch evaluation output (one row per second of video):

```
matlab -batch "addpath('backend'); evaluateOffline('data/videos/clip1.mp4', 'shared/config.json', 'eval.csv')"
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

## Implementation notes

SPEC section 0 asks for ambiguous points to be resolved with the simplest option
and recorded here.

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
- **Measured on clip1.mp4**: a threshold edit changed the label 1.02 s after the file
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

M4 acceptance (in the browser, on clip1.mp4): chose the video, cleared the ROI,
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

M5 acceptance on clip1.mp4: (1) "Video file as a simulated live stream": snapshot,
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
  uses while playing. On `clip1.mp4` these run to 150.4 s although the file's header
  says 144.1 s (4509 frames at 29.97 fps); OpenCV reports the same frame timestamps.
- M6 acceptance (browser, clip1.mp4): a finished run shown in Analysis; an offline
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
stand-in for the IP Webcam app streaming clip1.mp4 in a loop -> grabber (10 fps) ->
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

### Performance (clip1.mp4, 1280x720 at 30 fps, 640 px processing, frame_step 2)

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

If more speed is needed, the biggest remaining costs are the JPEG writes (the UI only
refreshes every 0.5 s, so images could be written less often than every frame; this
would need a new config field) and `adapthisteq` (SPEC 5.4 allows falling back to
`imadjust_fixed`).

### Detection improvements after M7

- **New setting `background.alpha_fg` (an extension beyond SPEC 4.1 / 5.3, off by
  default).** The SPEC never updates the background under the foreground mask, so a
  false detection that the model gets wrong once (an edge moved by camera sway)
  stays foreground forever. With `alpha_fg > 0` those pixels are updated too, very
  slowly (`bg += (alpha*keep + alpha_fg*~keep) .* (frame - bg)`), so false
  detections fade out. In heavy traffic (`occS > slow_above_occ`) it is not applied,
  so queues are not absorbed. Default 0 reproduces the SPEC exactly; it must not
  exceed `alpha`. Setup: Background model > "Learning rate under detections".
  Measured on clip1 with an ROI that includes the light pole (about 100 s):

  | alpha_fg | pole zone marked foreground (start / middle / end) | occupancy outside the pole (mean / peak) |
  |---|---|---|
  | 0 (SPEC) | 0.4% / 24% / 19% (locked in) | 3.97% / 14.6% |
  | 0.001 | 0.4% / 19% / 0% | 3.67% / 14.4% |
  | 0.002 | 0.4% / 13% / 0% | 3.54% / 14.6% |
  | 0.005 | 0.4% / 0.4% / 0% | 3.45% / 15.0% |

  0.002 is used for clip1: it clears the pole within about a minute while a car
  stopped for 30 s in moderate traffic is only about a third absorbed (0.005 would
  absorb about two thirds). Confirm the value on labelled clips (SPEC 10 ablation).
- **`runAllTests` no longer skips a broken test file silently.** MATLAB's
  `TestSuite.fromFolder` ignores a test file that does not parse; the runner now fails
  if any `test_*.m` contributes no tests.
- **ROI for clip1 (config only):** a U-shaped polygon over both carriageways, from
  just below the overpass to the bottom of the frame, leaving out the light pole and
  the white median wall; the two sides join through a thin strip at the far end
  because a single polygon cannot have a hole. Perspective weighting is on and the
  minimum blob size is 0.0003 of the ROI (about 40 px) so distant cars survive.
  Compared with the previous left-carriageway ROI over the clip: ROI 61% of the frame
  instead of 25%, about 9 blobs per frame instead of 2, mean occupancy 6.0% instead
  of 3.3% (perspective weighting raises it), and the pole no longer appears.
- **Remaining limitation on swaying cameras:** after a (re)build of the background,
  lane markings and other strong edges are slightly smeared in the median background,
  so the first 30 to 40 s show scattered false patches until `alpha_fg` fades them; on
  clip1 the frames from about 50 s on are clean. A steady camera does not have this.

### Known limitations (to check on real footage)

- **Camera sway makes thin static objects look like foreground, and the error locks
  in.** On `clip1.mp4` the camera moves slightly, so the light pole in the middle of
  the road and the edge of the left barrier appear in the background at two offsets
  and are marked as foreground. Because the background is only updated away from
  foreground pixels (SPEC 5.3), those pixels are never corrected; only the automatic
  reset (80% of the ROI) would clear them. Workaround: draw the ROI on one carriageway
  so it excludes the pole; in the M4 run this removed the pole strip, but short
  diagonal strips along high-contrast lane and barrier edges still appear. A real fix
  needs a SPEC change (for example a very slow update of foreground pixels too).

- **Touching vehicles merge.** Closing with radius 5 joins vehicles less than about
  10 px apart into one blob, so `blob_count` undercounts in dense traffic. Occupancy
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
  saturation. Measure this on real clips in the ablation (SPEC 10).
- **Automatic reset during a real jam.** If a jam covers more than 80% of the ROI for
  2 s, the background is rebuilt with stopped vehicles in it. Gaps between vehicles
  usually keep occupancy below that, but this needs checking on heavy-traffic footage.
- **`adapthisteq` is local and content-dependent.** A vehicle entering a tile changes
  the enhanced road values around it, which can add false foreground next to
  vehicles. This is part of the contrast ablation.
