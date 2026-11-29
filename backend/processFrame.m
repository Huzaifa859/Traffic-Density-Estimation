function [bg, state, r] = processFrame(frame, bg, roi, state, cfg, tNow)
%PROCESSFRAME Run one frame through the pipeline (docs/SPEC.md 5.1 loop body).
%   [bg, state, r] = processFrame(frame, bg, roi, state, cfg, tNow)
%     preprocess -> stabilizeFrame -> compensateGain -> detectForeground -> cleanMask -> filterBlobs ->
%     computeOccupancy -> classifyDensity -> updateBackground
%   tNow is the time in seconds (wall clock in trafficBackend, video time
%   in evaluateOffline).
%
%   r fields: rgb, g (processed frame), fg (final mask), blobs, occ, occS,
%   label, T (foreground threshold used), shift ([dx dy] camera shake
%   estimate, [0 0] when stabilization is off), gain (brightness
%   compensation factor, 1 when off), zones (per-zone name, occupancy_raw,
%   occupancy_smooth, label; empty unless cfg.zones.enabled).
%
%   With preprocess.stabilize on, a camera that stays moved by more than
%   preprocess.stabilize_max_px for background.reset_after_s requests an
%   automatic background rebuild (state.bg.resetRequested).
%
%   Shared by trafficBackend and evaluateOffline so both use exactly the
%   same processing.

[g, rgb] = preprocess(frame, cfg);
[g, rgb, stab] = stabilizeFrame(g, rgb, bg, cfg);   % no-op unless preprocess.stabilize
state = watchCameraMove(state, stab, cfg, tNow);
prevFg = [];
if isfield(state, 'prevFg'), prevFg = state.prevFg; end
[g, rgb, gain] = compensateGain(g, rgb, bg, roi, prevFg, cfg);   % no-op unless preprocess.gain_compensation
[fg, fgInfo] = detectForeground(g, rgb, bg, roi, cfg);
fg = cleanMask(fg, cfg, roi, state);
[fg, blobs] = filterBlobs(fg, roi, cfg);
occ = computeOccupancy(fg, roi, state, cfg);
[state, occS, label] = classifyDensity(state, occ, tNow, cfg);
[state, zones] = classifyZones(state, fg, tNow, cfg);
[bg, state] = updateBackground(bg, g, rgb, fg, occS, state, cfg, tNow);
state.prevFg = fg;

r = struct('rgb', rgb, 'g', g, 'fg', fg, 'blobs', blobs, ...
    'occ', occ, 'occS', occS, 'label', label, 'T', fgInfo.T, 'shift', stab.shift, 'gain', gain);
r.zones = zones;
end

% -------------------------------------------------------------------------
function [state, out] = classifyZones(state, fg, tNow, cfg)
% Occupancy and label per zone (extension cfg.zones): the same weights,
% thresholds, smoothing, hysteresis and dwell as the whole road area, with
% each zone's own state. out: 1-by-K struct name, occupancy_raw,
% occupancy_smooth, label (empty when zones are off).
out = struct('name', {}, 'occupancy_raw', {}, 'occupancy_smooth', {}, 'label', {});
if ~isfield(state, 'zones')
    return
end
for k = 1:numel(state.zones)
    z = state.zones(k);
    if state.occ.enabled
        occ = 100 * sum(double(state.occ.weights(fg & z.mask))) / max(z.weightSum, eps);
    else
        occ = 100 * nnz(fg & z.mask) / max(z.weightSum, 1);
    end
    [tmp, occS, label] = classifyDensity(struct('cls', z.cls), occ, tNow, cfg);
    state.zones(k).cls = tmp.cls;
    out(k) = struct('name', z.name, 'occupancy_raw', round(occ, 2), ...
        'occupancy_smooth', round(occS, 2), 'label', label);
end
end

% -------------------------------------------------------------------------
function state = watchCameraMove(state, stab, cfg, tNow)
% With stabilization on, a shift above stabilize_max_px that lasts
% background.reset_after_s means the camera has really moved (bumped,
% re-aimed): request the same automatic background rebuild as SPEC 5.3.
if ~cfg.preprocess.stabilize || max(abs(stab.shift)) <= cfg.preprocess.stabilize_max_px
    state.stab.movedSince = NaN;
    return
end
if isnan(state.stab.movedSince)
    state.stab.movedSince = tNow;
end
if tNow - state.stab.movedSince >= cfg.background.reset_after_s
    state.bg.resetRequested = true;
end
end
