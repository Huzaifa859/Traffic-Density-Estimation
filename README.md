# Real-Time Traffic Density Estimation

MATLAB (Image Processing Toolbox) backend, Python + Streamlit frontend. The full
specification is [docs/SPEC.md](docs/SPEC.md). Setup and demo instructions are
written in milestone M8.

## Running the backend tests

From the repository root:

```
matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests'))"
```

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

### Known limitations (to check on real footage)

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
