function [bg, state] = updateBackground(bg, g, rgb, fg, occS, state, cfg, tNow)
%UPDATEBACKGROUND Selective running-average background update (docs/SPEC.md 5.3).
%   [bg, state] = updateBackground(bg, g, rgb, fg, occS, state, cfg)
%   blends the current frame into the background at rate a:
%     a = cfg.background.alpha        normally
%     a = cfg.background.alpha_slow   when occS > cfg.background.slow_above_occ
%   The slow rate keeps vehicles stopped in a jam from fading into the
%   background. Only pixels away from the foreground are updated:
%     keep = ~imdilate(fg, state.se.bgDilate)
%     bg = bg + a*keep.*(frame - bg)         (gray and color)
%   which equals (1-a)*bg + a*frame on kept pixels and leaves the rest.
%
%   [bg, state] = updateBackground(..., tNow) also checks the automatic
%   reset condition with tNow in seconds: if the fraction of ROI pixels in
%   fg stays above cfg.background.reset_roi_frac for at least
%   cfg.background.reset_after_s, state.bg.resetRequested becomes true.
%   updateBackground has no access to the video source, so the caller
%   performs the rebuild with recalibrateBackground. Without tNow the reset
%   check is skipped. fg must already be restricted to the ROI (as
%   detectForeground returns it).

checkInputs(bg, g, rgb, fg, occS, state);

if occS > cfg.background.slow_above_occ
    a = cfg.background.alpha_slow;
else
    a = cfg.background.alpha;
end

w = a * single(~imdilate(fg, state.se.bgDilate));
bg.gray = bg.gray + w .* (single(g) - bg.gray);
bg.rgb = bg.rgb + w .* (single(rgb) - bg.rgb);
state.bg.lastAlpha = a;

if nargin >= 8 && ~isempty(tNow)
    frac = nnz(fg) / state.roiPixels;
    if frac > cfg.background.reset_roi_frac
        if isnan(state.bg.overSince)
            state.bg.overSince = tNow;
        end
        if tNow - state.bg.overSince >= cfg.background.reset_after_s
            state.bg.resetRequested = true;
        end
    else
        state.bg.overSince = NaN;
    end
end
end

% -------------------------------------------------------------------------
function checkInputs(bg, g, rgb, fg, occS, state)
if ~isstruct(bg) || ~isfield(bg, 'gray') || ~isfield(bg, 'rgb')
    error('traffic:background:badModel', 'bg must be a background model from buildBackground.');
end
sz = size(bg.gray);
if ~isa(g, 'uint8') || ~isequal(size(g), sz)
    error('traffic:background:badInput', ...
        'g must be a uint8 image the size of the background (%dx%d), got %s %s.', ...
        sz(2), sz(1), class(g), mat2str(size(g)));
end
if ~isa(rgb, 'uint8') || ~isequal(size(rgb), [sz 3]) || ~isequal(size(bg.rgb), [sz 3])
    error('traffic:background:badInput', ...
        'rgb and bg.rgb must be %dx%dx3 (uint8 frame), got %s and %s.', ...
        sz(1), sz(2), mat2str(size(rgb)), mat2str(size(bg.rgb)));
end
if ~islogical(fg) || ~isequal(size(fg), sz)
    error('traffic:background:badInput', 'fg must be a logical mask the size of the background (%dx%d).', ...
        sz(2), sz(1));
end
if ~isnumeric(occS) || ~isscalar(occS) || ~isfinite(occS)
    error('traffic:background:badInput', 'occS must be a finite scalar (percent).');
end
if ~isfield(state, 'se') || ~isfield(state, 'bg')
    error('traffic:background:badState', 'state must come from initState.');
end
end
