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
%     se.distanceScaled  morphology.distance_scaling the fields below were built for
%     se.openRadii       H-by-1 opening radius per row (distance scaling), [] when off
%     se.closeRadii      H-by-1 closing radius per row (distance scaling), [] when off
%     se.disks           disks{k} = strel('disk', k) for every radius used
%     scale              H-by-1 apparent object size per row, 1 at the nearest
%                        road row: distanceScale(roi) from the road area's width,
%                        or with calibration the metres per pixel of the nearest
%                        row over those of each row (calibratedScale)
%                        (cleanMask checks these against cfg so a changed
%                        config cannot silently use stale elements)
%     bg.overSince       time (s) the ROI foreground fraction first went
%                        above background.reset_roi_frac, NaN when below
%     bg.resetRequested  true once that lasted background.reset_after_s
%     bg.resetCount      number of completed recalibrations
%     bg.lastReset       reason of the last recalibration ('', 'manual', 'auto')
%     bg.lastAlpha       learning rate used in the last update
%     prevFg             previous frame's final mask ([] before the first),
%                        for the brightness compensation (compensateGain)
%     stab.movedSince    time (s) the camera shift first went above
%                        preprocess.stabilize_max_px, NaN when below
%     occ.mode           'none', 'linear' (perspective.enabled, SPEC 5) or
%                        'ground' (calibration.enabled, extension; wins over
%                        perspective)
%     occ.enabled        true when weights are used (mode is not 'none')
%     occ.farWeight      perspective.far_weight the weights were built for
%     occ.calibration    cfg.calibration the weights were built for
%     occ.weights        H-by-W per-pixel weights of foreground (single), []
%                        for 'none': 'linear': far_weight on the top row of
%                        the ROI bounding box, falling linearly to 1 on its
%                        bottom row; 'ground': road area each pixel covers in
%                        m^2, times groundMap's footprint share when
%                        calibration.height_correction is on
%     occ.denom          H-by-W weights of the road area (single), [] for
%                        'none': the same as weights for 'linear', the road
%                        area in m^2 for 'ground'
%     occ.weightSum      sum(denom(roi)), the weighted ROI area (m^2 of road
%                        for 'ground'), the occupancy's denominator
%     ground             groundMap result with calibration ([] without):
%                        H, U, V, valid, area, mpp
%     cls.t, cls.occ     (time s, occupancy %) samples in the smoothing window
%     cls.label          current label, '' before the first one
%     cls.candidate      label hysteresis alone would give this frame
%     cls.lastChange     time (s) of the last label change, NaN before the first
%     zones              1-by-K struct (K = 0 or 2, extension cfg.zones):
%                        name, mask (part of the ROI), weightSum, cls
%                        (smoothing/label state like state.cls)
%     trk                tracking and counting state (initTracker, extension
%                        cfg.counting)
%     out.historyStarted true once history.csv has been created for this run
%     out.lastHistoryT   time (s) of the last history.csv row
%     out.roiEdge        boundarymask(roi), the yellow outline in annotated.jpg
%     out.skippedWrites  images skipped because a reader held the file
%     out.lastMainT      time (s) annotated.jpg was last written
%     out.lastSideT      time (s) mask, background and processed.jpg were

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
% Distance-scaled cleanup (extension, README): the radius at each row is
% the configured radius times how large objects look there.
state.ground = [];
if isfield(cfg, 'calibration') && cfg.calibration.enabled
    state.ground = groundMap(cfg, size(roi, 1), size(roi, 2));
    state.scale = calibratedScale(state.ground, roi);
else
    state.scale = distanceScale(roi);
end
state.se.distanceScaled = cfg.morphology.distance_scaling;
state.se.openRadii = [];
state.se.closeRadii = [];
state.se.disks = {};
if state.se.distanceScaled
    state.se.openRadii = round(state.se.openRadius * state.scale);
    state.se.closeRadii = round(state.se.closeRadius * state.scale);
    kmax = max([state.se.openRadius, state.se.closeRadius, 1]);
    state.se.disks = arrayfun(@(k) strel('disk', k), 1:kmax, 'UniformOutput', false);
end
state.bg = struct( ...
    'overSince', NaN, ...
    'resetRequested', false, ...
    'resetCount', 0, ...
    'lastReset', '', ...
    'lastAlpha', NaN);

state.stab = struct('movedSince', NaN);
state.prevFg = [];

state.occ.mode = occupancyMode(cfg);
state.occ.enabled = ~strcmp(state.occ.mode, 'none');
state.occ.farWeight = cfg.perspective.far_weight;
state.occ.calibration = [];
switch state.occ.mode
    case 'ground'
        state.occ.calibration = cfg.calibration;
        state.occ.denom = single(state.ground.area);
        if cfg.calibration.height_correction
            state.occ.weights = single(state.ground.area .* state.ground.footprint);
        else
            state.occ.weights = state.occ.denom;
        end
        state.occ.weightSum = sum(double(state.occ.denom(roi)));
    case 'linear'
        state.occ.weights = perspectiveWeights(roi, state.occ.farWeight);
        state.occ.denom = state.occ.weights;
        state.occ.weightSum = sum(double(state.occ.weights(roi)));
    otherwise
        state.occ.weights = [];
        state.occ.denom = [];
        state.occ.weightSum = state.roiPixels;
end

state.cls = struct('t', zeros(0, 1), 'occ', zeros(0, 1), 'label', '', 'candidate', '', 'lastChange', NaN);

masks = zoneMasks(cfg, roi);
state.zones = struct('name', {}, 'mask', {}, 'weightSum', {}, 'cls', {});
for k = 1:numel(masks)
    if state.occ.enabled
        ws = sum(double(state.occ.denom(masks{k})));
    else
        ws = nnz(masks{k});
    end
    state.zones(k) = struct('name', cfg.zones.names{k}, 'mask', masks{k}, 'weightSum', ws, 'cls', state.cls);
end

state.trk = initTracker(cfg, roi, state.ground);

state.out = struct('historyStarted', false, 'lastHistoryT', -Inf, 'roiEdge', boundarymask(roi), ...
    'skippedWrites', 0, 'lastMainT', -Inf, 'lastSideT', -Inf);
end

function s = calibratedScale(g, roi)
% How large an object looks on each row relative to the nearest road row:
% the median metres per pixel (across the road) on the nearest row over
% that on each row. Rows without road pixels get 1, like distanceScale.
h = size(roi, 1);
m = NaN(h, 1);
for r = find(any(roi, 2))'
    m(r) = median(g.mpp(r, roi(r, :)));
end
s = ones(h, 1);
ok = isfinite(m) & m > 0;
s(ok) = min(m(ok)) ./ m(ok);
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
