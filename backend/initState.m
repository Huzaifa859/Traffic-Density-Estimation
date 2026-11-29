function state = initState(cfg, roi)
%INITSTATE Create the mutable per-run state passed between pipeline stages.
%   state = initState(cfg, roi) builds everything that must persist between
%   frames, so the pipeline functions stay free of globals (docs/SPEC.md
%   section 5). Structuring elements are created here once, not per frame.
%
%   Fields so far (later stages add smoothing and classification fields):
%     roiPixels          nnz(roi), the denominator for ROI fractions
%     se.bgDilate        strel used to protect pixels around foreground
%                        from the background update (SPEC 5.3)
%     se.open            strel('disk', morphology.open_radius), [] when 0
%     se.close           strel('disk', morphology.close_radius), [] when 0
%     se.openRadius      radius se.open was built with
%     se.closeRadius     radius se.close was built with
%                        (cleanMask checks these against cfg so a changed
%                        config cannot silently use stale elements)
%     bg.overSince       time (s) the ROI foreground fraction first went
%                        above background.reset_roi_frac, NaN when below
%     bg.resetRequested  true once that lasted background.reset_after_s
%     bg.resetCount      number of completed recalibrations
%     bg.lastReset       reason of the last recalibration ('', 'manual', 'auto')
%     bg.lastAlpha       learning rate used in the last update
%     stab.movedSince    time (s) the camera shift first went above
%                        preprocess.stabilize_max_px, NaN when below
%     occ.enabled        perspective.enabled the weights were built for
%     occ.farWeight      perspective.far_weight the weights were built for
%     occ.weights        H-by-W row weights (single), [] when disabled:
%                        far_weight on the top row of the ROI bounding box,
%                        falling linearly to 1 on its bottom row (SPEC 5)
%     occ.weightSum      sum(weights(roi)), the weighted ROI area
%     cls.t, cls.occ     (time s, occupancy %) samples in the smoothing window
%     cls.label          current label, '' before the first one
%     cls.candidate      label hysteresis alone would give this frame
%     cls.lastChange     time (s) of the last label change, NaN before the first
%     out.historyStarted true once history.csv has been created for this run
%     out.lastHistoryT   time (s) of the last history.csv row
%     out.roiEdge        boundarymask(roi), the yellow outline in annotated.jpg
%     out.skippedWrites  images skipped because a reader held the file

% SPEC 5.3 fixes this radius (strel('disk',3)); it is not in config.json.
BG_UPDATE_DILATE_RADIUS = 3;

if ~islogical(roi) || ~ismatrix(roi) || ~any(roi(:))
    error('traffic:state:badRoi', 'initState needs a non-empty logical H-by-W ROI mask.');
end

state.roiPixels = nnz(roi);
state.se.bgDilate = strel('disk', BG_UPDATE_DILATE_RADIUS);
state.se.openRadius = cfg.morphology.open_radius;
state.se.closeRadius = cfg.morphology.close_radius;
state.se.open = diskOrEmpty(state.se.openRadius);
state.se.close = diskOrEmpty(state.se.closeRadius);
state.bg = struct( ...
    'overSince', NaN, ...
    'resetRequested', false, ...
    'resetCount', 0, ...
    'lastReset', '', ...
    'lastAlpha', NaN);

state.stab = struct('movedSince', NaN);

state.occ.enabled = cfg.perspective.enabled;
state.occ.farWeight = cfg.perspective.far_weight;
if state.occ.enabled
    state.occ.weights = perspectiveWeights(roi, state.occ.farWeight);
    state.occ.weightSum = sum(double(state.occ.weights(roi)));
else
    state.occ.weights = [];
    state.occ.weightSum = state.roiPixels;
end

state.cls = struct('t', zeros(0, 1), 'occ', zeros(0, 1), 'label', '', 'candidate', '', 'lastChange', NaN);

state.out = struct('historyStarted', false, 'lastHistoryT', -Inf, 'roiEdge', boundarymask(roi), ...
    'skippedWrites', 0);
end

function w = perspectiveWeights(roi, farWeight)
% Row weight far_weight at the top row of the ROI bounding box, 1 at the
% bottom row, linear in between. Rows above/below the box are clamped
% (they are outside the ROI and never counted). A one-row ROI gets 1.
rows = find(any(roi, 2));
top = rows(1);
bottom = rows(end);
r = (1:size(roi, 1))';
if bottom > top
    frac = min(max((r - top) / (bottom - top), 0), 1);   % 0 at top, 1 at bottom
    colWeights = farWeight + (1 - farWeight) * frac;
else
    colWeights = ones(size(r));
end
w = repmat(single(colWeights), 1, size(roi, 2));
end

function se = diskOrEmpty(r)
% Radius 0 means "skip this operation" (config allows open/close radius 0).
if r > 0
    se = strel('disk', r);
else
    se = [];
end
end
