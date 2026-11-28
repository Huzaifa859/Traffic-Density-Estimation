# Real-Time Traffic Density Estimation

Implementation Spec: MATLAB backend + Streamlit frontend + live video

Course: Digital Image Processing (BSCS)  |  Author: Muhammad Huzaifa Saboor  |  Purpose: build specification to hand to an AI coding agent (Cursor)

## 0. Instructions for the AI coding agent

Read this whole document before writing code. Follow these rules for every task:

- All image processing is in MATLAB (R2019a or newer, for matlab -batch). Use the Image Processing Toolbox only. No Computer Vision Toolbox, no Deep Learning Toolbox, no YOLO or any learned model.
- Python does I/O and UI only: grabbing frames, writing JPEGs, Streamlit, process control, and post-hoc metrics on labels. No pixel processing in Python (no OpenCV filtering, thresholding, morphology). Decoding, JPEG encoding and an optional downscale to at most 1280 px wide are allowed.
- Target OS is Windows 10/11. Use pathlib, no bash-only commands, and handle file locks (retry on PermissionError).
- All communication between MATLAB, the grabber and Streamlit goes through files in the shared folder, exactly as defined in section 4. Every file write is atomic (write to a temp name, then rename).
- No magic numbers. Every tunable value lives in config.json with the default shown in section 4.1.
- Build milestone by milestone (section 11). Do not start the next milestone until the acceptance check of the current one passes.
- Do not add features that are not in this spec. If something is ambiguous, pick the simplest option and note it in the README.

## 1. What the system does

A fixed camera (live or recorded) is processed frame by frame. The user marks the road area once. For each frame the backend computes road occupancy (percentage of the road area covered by moving vehicles) and classifies traffic as LOW, MEDIUM or HIGH. The Streamlit app shows the live video, intermediate images, occupancy, label, a rolling chart, and saves a log for analysis and evaluation.

Out of scope: vehicle counting by type, speed, plates, moving cameras, night footage, signal control, deep learning.

## 2. Architecture

```
 LIVE SOURCES
 phone IP cam --+
 RTSP / HLS ----+--> ingest/grabber.py --> shared/live/latest.jpg --+
 webcam --------+    (OpenCV, I/O only)                            |
 looped clip ---+                                                  v
                                      backend/trafficBackend.m (MATLAB)
 recorded video file --VideoReader--> resize > ROI > preprocess >
                                      bg-subtract > threshold >
                                      morphology > blobs > occupancy >
                                      smoothing > label
                                             |
      shared/status.json, annotated.jpg, mask.jpg, background.jpg,
      processed.jpg, history.csv
                                             |
                                             v
 frontend/app.py (Streamlit) -- writes --> shared/config.json, command.txt
 Setup | Live Monitor | Analysis | Evaluation
```

- Two source modes. FILE mode: MATLAB reads a video file directly with VideoReader. LIVE mode: grabber.py writes the newest frame to shared/live/latest.jpg and MATLAB polls it.
- Why files instead of the MATLAB Engine API: no Python/MATLAB version matching, no per-frame array conversion, and the UI keeps running if MATLAB crashes.
- Streamlit starts MATLAB with matlab -batch "addpath('backend'); trafficBackend('shared/config.json')". MATLAB takes 10 to 30 seconds to start, so the UI must show a starting state.

## 3. Repository layout

```
traffic-density/
  README.md
  run.bat                      # creates venv, installs deps, starts Streamlit
  requirements.txt             # streamlit>=1.37, opencv-python, yt-dlp,
                               # streamlit-image-coordinates, pandas, pillow,
                               # numpy, scikit-learn
  backend/                     # MATLAB
    trafficBackend.m  loadConfig.m  openSource.m  getFrame.m
    makeRoiMask.m  buildBackground.m  updateBackground.m  preprocess.m
    detectForeground.m  cleanMask.m  filterBlobs.m  computeOccupancy.m
    classifyDensity.m  writeOutputs.m  evaluateOffline.m
    tests/  runAllTests.m  test_occupancy.m  test_classify.m  test_bg.m
  ingest/
    grabber.py
  frontend/
    app.py
    pages/ 1_Setup.py  2_Live_Monitor.py  3_Analysis.py  4_Evaluation.py
    lib/  config.py  io.py  process.py  metrics.py
    settings.toml              # matlab_exe path
  shared/                      # runtime files (git-ignored)
    config.json  command.txt  status.json  ingest_status.json
    annotated.jpg  mask.jpg  background.jpg  processed.jpg  history.csv
    live/latest.jpg  live/latest.json    runs/<run_id>/...
  data/  videos/  groundtruth/
```

## 4. File contracts (shared/)

### 4.1 config.json (written by Streamlit, read by MATLAB)

```
{
 "source": {"mode":"file","path":"data/videos/clip1.mp4","loop":true},
 "roi": {"x":[0.10,0.90,0.80,0.20], "y":[0.50,0.50,0.95,0.95]},
 "proc": {"width":640, "frame_step":2},
 "preprocess": {"median_k":3, "contrast":"adapthisteq", "blur_sigma":0},
 "background": {"bootstrap_frames":50, "bootstrap_interval_s":0.5,
   "alpha":0.01, "alpha_slow":0.002, "slow_above_occ":40,
   "reset_roi_frac":0.8, "reset_after_s":2},
 "foreground": {"thresh_floor":25, "use_otsu":true,
   "shadow_suppression":true, "shadow_v_lo":0.4, "shadow_v_hi":0.95,
   "shadow_hs_tol":0.1},
 "morphology": {"open_radius":2, "close_radius":5, "fill_holes":true},
 "blobs": {"min_area_frac":0.002, "connectivity":8},
 "density": {"low_max":15, "high_min":30, "hysteresis":3,
   "min_dwell_s":3, "smooth_window_s":5},
 "perspective": {"enabled":false, "far_weight":3.0},
 "output": {"jpeg_quality":85, "history_every_s":1},
 "run": {"id":"20261128_143000"}
}
```

- source.mode is file or live. In live mode source.path is ignored and MATLAB reads shared/live/.
- roi holds polygon vertices as fractions 0 to 1 of image width and height (resolution independent).
- contrast is one of none, imadjust_fixed, adapthisteq, histeq. Default is adapthisteq because global histeq shifts the road gray level whenever many dark vehicles are in view.
- density.low_max and density.high_min are percentages. The proposal suggested 20 and 50, but the realistic values are likely lower because of gaps between vehicles; they must be tuned (section 10).
- Hot reload: MATLAB checks the file modification time about once per second. Changes to roi, proc, preprocess or source trigger a background re-bootstrap. Everything else applies immediately.

### 4.2 command.txt (written by Streamlit)

- One word per write: stop (exit cleanly) or recalibrate (rebuild the background). MATLAB reads and deletes the file every loop iteration.

### 4.3 status.json (written by MATLAB, every processed frame)

```
{"run_id":"20261128_143000","state":"running","frame_idx":1234,
 "timestamp":"2026-11-28T14:31:07","fps":8.4,"occupancy_raw":23.1,
 "occupancy_smooth":21.7,"label":"MEDIUM","blob_count":7,
 "bg_age_s":120,"progress":1.0,"message":""}
```

- state is one of starting, bootstrapping (with progress 0 to 1), running, ended (file finished, no loop), stopped, error (with message). trafficBackend wraps everything in try/catch, writes state=error and exits with a non-zero code on failure.

### 4.4 Images (written by MATLAB, JPEG, atomic)

| File | Content |
|---|---|
| annotated.jpg | Original frame, ROI outline in yellow, detected foreground tinted red (blend 60% frame, 40% red). No text drawn; the UI renders the label and occupancy. |
| mask.jpg | Final cleaned binary mask (after blob filtering), full frame size, ROI applied |
| background.jpg | Current background model (color) |
| processed.jpg | Preprocessed grayscale frame (after contrast and median filter) |

- Atomic write in MATLAB: imwrite(img, tmpName); movefile(tmpName, finalName, 'f'); and in Python: write to temp then os.replace with up to 5 retries, 5 ms apart.

### 4.5 history.csv (appended by MATLAB)

```
timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps
```

- One row every history_every_s seconds. On Start, the UI archives the previous status.json, images and history.csv into shared/runs/<run_id>/.

### 4.6 Live frames and ingest status (written by grabber.py)

- shared/live/latest.jpg is written first, then shared/live/latest.json = {"seq":int,"ts":"ISO8601","width":w,"height":h} last. MATLAB treats a changed seq as a new frame and wraps imread in try/catch, retrying on the next loop.
- shared/ingest_status.json = {"state":"connected|reconnecting|ended|error","fps":9.8,"last_frame_ts":"...","message":""}. Never write the source URL or any credentials into this file or into logs.

## 5. MATLAB backend spec

- Every function is pure (no globals). Mutable values (background, smoothing buffer, timers, structuring elements) live in a state struct created once and passed in and out. Create strel objects once, not per frame. No figures or imshow anywhere (the backend runs headless).

| Function | Behavior |
|---|---|
| trafficBackend(cfgPath) | Main loop (see pseudocode below). Handles command.txt, hot reload, onCleanup writing state=stopped, try/catch writing state=error. |
| cfg = loadConfig(path) | jsondecode(fileread(path)), merge with defaults from 4.1, validate ranges (e.g. low_max < high_min). Errors are descriptive. Note jsondecode returns column vectors; reshape ROI vectors with (:). |
| src = openSource(cfg) | FILE: VideoReader plus fps. LIVE: struct with paths in shared/live/ and lastSeq = -1. |
| [frame, ok] = getFrame(src, cfg) | FILE: skip frame_step - 1 frames, then read; at end loop (source.loop) or return ok=false (state ended). LIVE: read latest.json; if seq is new, imread the JPEG; otherwise pause(0.005) and return ok=false. |
| roi = makeRoiMask(cfg, h, w) | poly2mask(x*w, y*h, h, w). Must have at least 3 vertices and non-zero area. |
| [g, rgb] = preprocess(frame, cfg) | imresize(frame, [NaN cfg.proc.width]), rgb2gray, contrast per cfg.preprocess.contrast, medfilt2(g, [k k]), optional imgaussfilt. Returns the processed gray g and the resized color rgb. |
| bg = buildBackground(src, cfg, roi) | Collect bootstrap_frames frames spaced bootstrap_interval_s apart (LIVE: wall-clock spacing; FILE: skip fps*interval frames). Preprocess each, then median(cat(3,...),3) for gray and for color. Writes state=bootstrapping with progress while collecting. Returns bg.gray (uint8) and bg.rgb (single). |
| fg = detectForeground(g, rgb, bg, roi, cfg) | d = imabsdiff(g, bg.gray). Threshold T = max(255*graythresh(d(roi)), thresh_floor) if use_otsu, else thresh_floor. fg = d > T & roi. Why the floor: on an empty road Otsu picks a threshold inside the noise range and marks noise as foreground. Shadow suppression (if enabled): convert rgb and bg.rgb to HSV; a foreground pixel is shadow when abs(dH) and abs(dS) are below shadow_hs_tol (hue wrap-around handled) and V_frame ./ V_bg lies in [shadow_v_lo, shadow_v_hi]; remove those pixels. |
| fg = cleanMask(fg, cfg) | imopen(strel disk open_radius), imclose(strel disk close_radius), imfill(fg, 'holes') if enabled. Intersect with ROI at the end. |
| [fg, blobs] = filterBlobs(fg, roi, cfg) | bwconncomp(fg, connectivity), regionprops(cc, 'Area', 'BoundingBox'). Remove components smaller than min_area_frac * nnz(roi) pixels. Return the filtered mask and blobs.count, blobs.bbox. |
| occ = computeOccupancy(fg, roi, state, cfg) | Without perspective: 100 * nnz(fg & roi) / nnz(roi). With perspective: precomputed row-weight matrix w (weight far_weight at the top row of the ROI bounding box falling linearly to 1 at the bottom), 100 * sum(w(fg & roi)) / sum(w(roi)). |
| [state, occS, label] = classifyDensity(state, occ, tNow, cfg) | See 5.2. |
| [bg, state] = updateBackground(bg, g, rgb, fg, occS, state, cfg) | See 5.3. |
| writeOutputs(...) | Build annotated with the red tint (imoverlay is allowed, or manual blend) and boundarymask(roi) outline. Write the four JPEGs atomically, status.json via jsonencode, and a history.csv row when due. The first write creates the CSV header. |
| evaluateOffline(videoPath, cfgPath, outCsv) | Headless batch run over a whole video (no images written) writing one row per second (t_s, occupancy_smooth, label) for evaluation. |

### 5.1 Main loop pseudocode

```
function trafficBackend(cfgPath)
cfg = loadConfig(cfgPath);  src = openSource(cfg);
[f0, ~] = waitForFrame(src, cfg);               % blocks until first frame
[~, rgb0] = preprocess(f0, cfg);
roi = makeRoiMask(cfg, size(rgb0,1), size(rgb0,2));
bg = buildBackground(src, cfg, roi);  state = initState(cfg, roi);
while true
    cmd = readAndClearCommand();
    if cmd == "stop", break, end
    if cmd == "recalibrate", bg = buildBackground(src, cfg, roi); end
    [cfg, changed] = reloadConfigIfChanged(cfg, cfgPath);
    if changed.needsRebootstrap, roi = ...; bg = buildBackground(...); end
    [frame, ok] = getFrame(src, cfg);
    if ~ok, if sourceEnded(src), setState("ended"); break, end, continue, end
    [g, rgb] = preprocess(frame, cfg);
    fg = detectForeground(g, rgb, bg, roi, cfg);
    fg = cleanMask(fg, cfg);
    [fg, blobs] = filterBlobs(fg, roi, cfg);
    occ = computeOccupancy(fg, roi, state, cfg);
    [state, occS, label] = classifyDensity(state, occ, now, cfg);
    [bg, state] = updateBackground(bg, g, rgb, fg, occS, state, cfg);
    writeOutputs(frame, g, bg, fg, roi, occ, occS, label, blobs, state, cfg);
end
```

### 5.2 classifyDensity (smoothing, hysteresis, dwell)

- Smoothing: keep (t, occ) samples for the last smooth_window_s seconds; occS is their mean.
- Hysteresis: with the current label, moving up requires occS > threshold + hysteresis; moving down requires occS < threshold - hysteresis (thresholds are low_max for LOW/MEDIUM and high_min for MEDIUM/HIGH).
- Dwell: the label may not change until min_dwell_s has passed since the last change. The first label after bootstrap uses the plain thresholds with no hysteresis.

### 5.3 updateBackground (selective running average)

- Effective rate a = alpha normally, or alpha_slow when occS > slow_above_occ (stops stopped vehicles from fading into the background during a jam).
- Update only pixels that are not foreground: keep = ~imdilate(fg, strel('disk',3)); bg.gray(keep) = (1-a)*bg.gray(keep) + a*g(keep); same for bg.rgb.
- Reset: if the ROI foreground fraction exceeds reset_roi_frac continuously for reset_after_s seconds (lighting jump or camera bump), rebuild the background with buildBackground.

### 5.4 Performance

- Target at least 5 frames per second end-to-end at 640 px width. Preallocate arrays, create strel once, and keep frame_step at 2 for 30 fps video. If adapthisteq is too slow, fall back to imadjust_fixed and document it.

## 6. Python ingest: grabber.py

```
CLI: python ingest/grabber.py --type {ipcam,rtsp,hls,youtube,webcam,file} --source <url|path|index> --fps 10 --max-width 1280 --loop --out shared/live
```

- Open the source with cv2.VideoCapture. For rtsp, set os.environ["OPENCV_FFMPEG_CAPTURE_OPTIONS"] = "rtsp_transport;tcp" before importing cv2.
- For youtube: resolve the stream URL with the yt_dlp Python API (format="best[height<=480]", extract_info(url, download=False)["url"]). Re-resolve on every reconnect because the URL expires.
- For file: pace frames to real time (sleep 1/native_fps) and loop with --loop. This is the simulated-live mode used as the demo fallback.
- Throttle to --fps by dropping frames. Optionally downscale to --max-width. Encode JPEG at quality 90.
- Write latest.jpg then latest.json atomically (section 4.6), incrementing seq.
- On read failure, reconnect with exponential backoff (1, 2, 4, up to 30 seconds) and set ingest_status.json to reconnecting.
- Stop cleanly when shared/ingest.stop appears or on Ctrl+C. Never log URLs or credentials.

## 7. Streamlit frontend spec

- Requires Streamlit 1.37 or newer (st.fragment(run_every=...)). Use st.navigation or the pages/ folder. All file reads go through lib/io.py, which retries on JSON decode errors and missing files (they happen during atomic swaps).

### 7.1 Pages

| Page | Contents |
|---|---|
| 1. Setup | Source selector (phone IP camera URL, RTSP URL, HLS URL, YouTube URL, webcam index, video file). Grab snapshot: for live types start grabber.py for a few seconds and show latest.jpg; for files read the first frame with OpenCV (no processing). ROI: show the snapshot at a fixed 800 px width using streamlit-image-coordinates; each click appends a vertex normalized by the returned width and height; draw the polygon on a copy with PIL (UI only); Undo and Clear buttons; require at least 3 points. Parameter widgets for every tunable in 4.1 (sliders and toggles), grouped in expanders. Save writes config.json. Do not use roipoly (opens a MATLAB window) or streamlit-drawable-canvas (compatibility problems with recent Streamlit). |
| 2. Live Monitor | Start, Stop, Recalibrate buttons. Startup sequence: new run_id, archive old outputs, start grabber (live mode), wait up to 20 s for the first frame, start MATLAB, show a spinner until status.state is bootstrapping or running. A fragment refreshing every 0.5 s shows: 2x2 grid (annotated, background, mask, processed) with captions; a large label badge (LOW green, MEDIUM amber, HIGH red); metrics for occupancy raw and smooth, FPS, frame index, blob count, background age; ingest status; a line chart of the last 300 history rows with horizontal lines at low_max and high_min. If status.timestamp is older than 5 s while running, show a warning "Backend not responding"; if state=error, show the message. |
| 3. Analysis | Pick a run from shared/runs/. Show duration, mean and peak occupancy, percentage of time in each class, an occupancy time-series with the class bands, and a CSV download button. |
| 4. Evaluation | Upload ground_truth.csv (start_s,end_s,label), pick a run, compute accuracy, per-class precision and recall, and a confusion matrix (lib/metrics.py, pandas and scikit-learn on labels only). Also a threshold sweep table: for a grid of low_max and high_min, accuracy computed from the logged occupancy_smooth. |

### 7.2 Process management (lib/process.py)

- A ProcessManager held in @st.cache_resource owns the Popen handles for MATLAB and the grabber so they survive Streamlit reruns.
- MATLAB executable comes from frontend/settings.toml (matlab_exe). If unset, try matlab on PATH, then glob C:\Program Files\MATLAB\R*\bin\matlab.exe.
- Stop: write stop to command.txt, wait up to 5 s, then terminate(), then kill(). For the grabber, create shared/ingest.stop, wait, then terminate.
- Detect a dead MATLAB process (poll() is not None) and surface its last stderr lines in the UI.
- On app start, if stale processes from a previous session are running, offer to stop them.

## 8. Live video sources and links

- Pick one primary live source and always keep the looped-clip fallback ready. The links below are real pages that were found while preparing this document, but I could not verify the raw stream URL of each individual camera from here. Most city and DOT pages play the video in a web player. To get a URL the grabber can use: open the camera in your browser, press F12, open the Network tab, filter for m3u8 (also try mjpg or mp4), reload, and copy the request URL. Test it in VLC (Media, Open Network Stream) before pasting it into the app. Check each site's terms of use, and use the footage for coursework only.

| Source | Link | Notes |
|---|---|---|
| Your phone (recommended) | IP Webcam (Android) URL pattern: http://<phone-ip>:8080/video | Truly live and your own road. Phone and laptop on the same Wi-Fi or hotspot. Tripod, landscape, 720p, fixed angle. Use --type ipcam. |
| Looped recorded clip (mandatory fallback) | Your own clips in data/videos/ | --type file --loop. Demo-day insurance if Wi-Fi or the stream fails. |
| Caltrans live camera stream list | cwwp2.dot.ca.gov/vm/streamlist.htm | Table of per-camera links for Caltrans live cameras. Only some cameras offer video; most publish stills. |
| Caltrans camera map | video.dot.ca.gov/camera.html | Map interface for the same network. Use DevTools to find the stream URL. |
| Palm Beach County (Florida) | LIVE Traffic Cams | Regional live cameras (live only, not recorded). Browser player; extract the stream URL. |
| Arlington County (Virginia) | Live Traffic Cameras | Map of intersection cameras, one viewed at a time. |
| Santa Clara (California) | Live Traffic Cameras | Highway ramp and arterial cameras. |
| Armdale Roundabout, Halifax | CamStreamer stream page | Fixed AXIS camera streaming 24/7 to YouTube. It is a roundabout, so draw the ROI on a single approach. Use the YouTube link with --type youtube (yt-dlp). |
| TfL JamCams (London) | API: /Place/Type/JamCam Dataset page | Short looped clips (about 5 to 10 s) refreshed every few minutes, not a continuous stream. Good for quick tests only; too short to bootstrap a background in live mode. |
| Your own CCTV or DVR | rtsp://user:pass@ip:554/<path> | Only with the owner's permission. Use --type rtsp. |
| Laptop webcam | Index 0 | Pipeline testing only (e.g. point it at a screen playing traffic video). |

### 8.1 Practical notes for Lahore

- Time zones: California daylight is roughly 20:00 to 06:00 Lahore time, so during a daytime viva in Lahore a US camera will be dark. For a daytime demo use your phone camera or the looped clip. Check local daylight before relying on any foreign stream.
- No public live feed from Lahore found: the Punjab Safe Cities cameras are watched from a control room and I did not find a public stream. Record your own footage instead.
- Recording your own footage: use a footbridge or high floor, a tripod, and a fixed angle looking along the road, about 30 to 60 degrees downward. 720p at 25 to 30 fps, daytime, no direct sun glare. Record 10+ minutes each of light, moderate and heavy traffic. Avoid restricted or security-sensitive areas.
- Camera must be fixed: skip any stream that pans, tilts or zooms.

### 8.2 Recorded test footage and datasets

| Dataset | Link | Notes |
|---|---|---|
| CDnet 2014 (baseline/highway, shadow categories) | changedetection.net | Frame sequences (JPEG). Convert to video: ffmpeg -framerate 25 -i in%06d.jpg out.mp4. Good for testing background subtraction and shadows. |
| UA-DETRAC | detrac-db.rit.albany.edu | Road-traffic videos with annotations. Link not re-checked while writing; verify before relying on it. |
| visiontraffic.avi | Ships with the MATLAB Computer Vision Toolbox (toolbox/vision/visiondata/) | Low resolution; use only as a first sanity check if the file exists on your install. |
| Your own clips | data/videos/ | Primary test set. Name them light_01.mp4, moderate_01.mp4, heavy_01.mp4. |

Tools: yt-dlp for resolving YouTube live URLs.

## 9. Known pitfalls (Windows and MATLAB)

- matlab -batch needs a desktop MATLAB install and license; MATLAB Online cannot be launched this way.
- jsondecode returns numeric arrays as column vectors and nested structs; do not assume row vectors.
- poly2mask(x, y, h, w) takes x as column coordinate and y as row coordinate in pixels.
- movefile(src, dst, 'f') is needed to overwrite on Windows; wrap in a retry because Streamlit may be reading the file.
- imresize(frame, [NaN w]) keeps the aspect ratio.
- Do not use insertText or insertShape (Computer Vision Toolbox). Do not create figures in -batch.
- Global histeq per frame causes brightness flicker; keep adapthisteq or fixed imadjust as default and ablate (section 10).
- Never commit shared/ runtime files or videos; add them to .gitignore.

## 10. Evaluation plan (for the report)

- Ground truth: two people label every 5-second window of each test clip as LOW, MEDIUM or HIGH, then resolve disagreements. At least 150 windows across clips, roughly balanced. Save as data/groundtruth/<clip>.csv with columns start_s,end_s,label.
- Tune and test separately: choose low_max and high_min on tuning clips using the threshold sweep, then report accuracy on different test clips.
- Metrics: accuracy, per-class precision and recall, confusion matrix, and an occupancy-versus-time plot per clip.
- Ablation table: with and without contrast enhancement, shadow suppression, adaptive background (versus a fixed median background) and smoothing.
- Unit tests (backend/tests folder): synthetic frames with rectangles of known area must give occupancy within 1% of the true value; hysteresis and dwell behave as specified; the background stops absorbing a stationary rectangle when occS > slow_above_occ.
- Acceptance targets: at least 80% three-class accuracy on test clips; at least 5 fps end-to-end; 30 minutes of continuous running without a crash; automatic recovery after a stream drop.

## 11. Build order and acceptance checks

| Milestone | Build | Acceptance check |
|---|---|---|
| M0 Environment | Repo skeleton, .gitignore, venv, requirements.txt, run.bat, settings.toml. | matlab -batch "disp(version)" runs from a terminal. streamlit hello runs. |
| M1 MATLAB core (FILE mode) | All functions in section 5 with source.mode = file, config.json defaults, atomic outputs. | On a 2 minute clip: history.csv fills, the four JPEGs update, status.json valid, at least 5 fps, clean exit with stop. |
| M2 Tests | backend/tests and runAllTests.m. | All unit tests pass (section 10). |
| M3 Contract and hot reload | command.txt, hot reload, recalibrate, error states. | Editing a threshold while running changes the output within about 1 s. A bad config produces state=error with a readable message. |
| M4 Streamlit (FILE mode) | Setup page with ROI clicks, Live Monitor with process manager. | Full flow from the browser: pick a video, draw ROI, Start, see live panels and chart, Stop. |
| M5 Live ingest | grabber.py, LIVE mode in MATLAB, ingest status in the UI. | Works with --type file --loop first, then the phone IP camera. Unplugging the source shows Reconnecting, then recovers. |
| M6 Analysis and Evaluation | Run archiving, Analysis and Evaluation pages, metrics.py. | A finished run appears in Analysis. Uploading a ground-truth CSV gives a confusion matrix and the threshold sweep. |
| M7 Robustness | Background reset, stale-backend warning, process cleanup. | 30 minute soak test; killing MATLAB shows an error in the UI; restart works. |
| M8 Docs and demo | README (setup, MATLAB path, phone setup), screenshots, demo video. | A new machine can follow the README to a working demo. |

## 12. Suggested Cursor prompts (one per milestone)

```
Tip: Cursor reads Markdown more reliably than .docx. Paste this document into docs/SPEC.md and reference it with @docs/SPEC.md in every prompt.
M1: Read @docs/SPEC.md sections 0, 4, 5. Implement the MATLAB backend in
backend/ for FILE mode only. Follow the function table and pseudocode exactly.
Do not touch frontend/ or ingest/. Add a tiny script that runs it on
data/videos/clip1.mp4 and prints average FPS.
```

```
M2: Read @docs/SPEC.md sections 5 and 10. Write MATLAB unit tests in
backend/tests (synthetic rectangles, hysteresis/dwell, background freeze).
Add runAllTests.m. Fix any bugs the tests expose in backend/.
```

```
M3: Implement command.txt handling, config hot reload, recalibrate and
error states from @docs/SPEC.md sections 4.2 and 4.3 in trafficBackend.m.
```

```
M4: Read @docs/SPEC.md sections 4 and 7. Build the Streamlit Setup and Live
Monitor pages plus lib/config.py, lib/io.py, lib/process.py. FILE mode only.
Use streamlit-image-coordinates for the ROI. Follow section 7 exactly.
```

```
M5: Read @docs/SPEC.md sections 4.6, 6 and 8. Implement ingest/grabber.py and
LIVE mode in openSource.m/getFrame.m, and wire ingest status into the UI.
Test with --type file --loop before any network source.
```

```
M6: Implement run archiving, the Analysis and Evaluation pages and
lib/metrics.py per @docs/SPEC.md sections 7.1 and 10.
```

```
M7/M8: Add background reset, stale-backend warnings, process cleanup, then
write README.md and run.bat per @docs/SPEC.md sections 5.3, 7.2 and 9.
```

## 13. Revised 15-week schedule

| Weeks | Work |
|---|---|
| 1-2 | Setup (M0), record and collect clips, read video in MATLAB |
| 3-5 | Offline prototype: ROI, preprocessing, background subtraction, thresholding |
| 6-7 | Morphology, connected components, occupancy, shadow suppression (M1) |
| 8 | Adaptive background, smoothing, classification, unit tests (M2) |
| 9 | File contract, hot reload, headless run (M3) |
| 10-11 | Streamlit pages (M4) |
| 12 | Live ingest, phone IP camera, reconnect, looped-clip fallback (M5) |
| 13-14 | Ground truth, threshold tuning, ablation, Analysis and Evaluation pages (M6, M7) |
| 15 | Report, demo video, presentation, README (M8) |
