function [state, occS, label] = classifyDensity(state, occ, tNow, cfg)
%CLASSIFYDENSITY Smooth occupancy and label it LOW / MEDIUM / HIGH (docs/SPEC.md 5.2).
%   [state, occS, label] = classifyDensity(state, occ, tNow, cfg)
%   occ is this frame's occupancy (%), tNow the time in seconds from the
%   caller's tic/toc clock (not MATLAB's now, which counts days).
%
%   Smoothing: occS is the mean of the samples with t > tNow - smooth_window_s
%   (or their median with density.smooth_method = 'median', an extension:
%   one large vehicle passing then cannot drag the smoothed value, README).
%   Before the window has filled, it is the mean of the samples so far.
%
%   First label: plain thresholds, no hysteresis:
%     occS <= low_max -> LOW,  occS >= high_min -> HIGH,  otherwise MEDIUM.
%
%   Later labels: with h = hysteresis, from the current label
%     moving up a class needs     occS > threshold + h
%     moving down a class needs   occS < threshold - h
%   (threshold = low_max between LOW and MEDIUM, high_min between MEDIUM
%   and HIGH). A jump over MEDIUM is allowed: LOW -> HIGH when
%   occS > high_min + h, HIGH -> LOW when occS < low_max - h.
%
%   Dwell: the label changes only if at least min_dwell_s has passed since
%   the last change. The first label counts as a change.
%
%   Extra state fields: state.cls.candidate is the label hysteresis alone
%   would give (useful to see a change waiting on the dwell time).

if ~isnumeric(occ) || ~isscalar(occ) || ~isreal(occ) || ~isfinite(occ)
    error('traffic:classify:badInput', 'occ must be a finite scalar percentage.');
end
if ~isnumeric(tNow) || ~isscalar(tNow) || ~isreal(tNow) || ~isfinite(tNow)
    error('traffic:classify:badInput', 'tNow must be a finite time in seconds.');
end
if ~isstruct(state) || ~isfield(state, 'cls')
    error('traffic:classify:badState', 'state must come from initState.');
end
c = state.cls;
if ~isempty(c.t) && tNow < c.t(end)
    error('traffic:classify:timeWentBack', ...
        'tNow (%.3f s) is earlier than the previous sample (%.3f s). Use one monotonic clock.', ...
        tNow, c.t(end));
end

% smoothing window
c.t(end + 1, 1) = tNow;
c.occ(end + 1, 1) = occ;
inWindow = c.t > tNow - cfg.density.smooth_window_s;
c.t = c.t(inWindow);
c.occ = c.occ(inWindow);
if strcmp(cfg.density.smooth_method, 'median')
    occS = median(c.occ);
else
    occS = mean(c.occ);
end

lo = cfg.density.low_max;
hi = cfg.density.high_min;
h = cfg.density.hysteresis;

if isempty(c.label)
    label = plainLabel(occS, lo, hi);
    c.candidate = label;
    c.label = label;
    c.lastChange = tNow;
else
    candidate = hysteresisLabel(c.label, occS, lo, hi, h);
    c.candidate = candidate;
    if ~strcmp(candidate, c.label) && tNow - c.lastChange >= cfg.density.min_dwell_s
        c.label = candidate;
        c.lastChange = tNow;
    end
    label = c.label;
end
state.cls = c;
end

% -------------------------------------------------------------------------
function label = plainLabel(x, lo, hi)
if x <= lo
    label = 'LOW';
elseif x >= hi
    label = 'HIGH';
else
    label = 'MEDIUM';
end
end

function label = hysteresisLabel(current, x, lo, hi, h)
switch current
    case 'LOW'
        if x > hi + h
            label = 'HIGH';
        elseif x > lo + h
            label = 'MEDIUM';
        else
            label = 'LOW';
        end
    case 'MEDIUM'
        if x > hi + h
            label = 'HIGH';
        elseif x < lo - h
            label = 'LOW';
        else
            label = 'MEDIUM';
        end
    case 'HIGH'
        if x < lo - h
            label = 'LOW';
        elseif x < hi - h
            label = 'MEDIUM';
        else
            label = 'HIGH';
        end
    otherwise
        error('traffic:classify:badState', 'Unknown current label "%s".', current);
end
end
