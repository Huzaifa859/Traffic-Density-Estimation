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
