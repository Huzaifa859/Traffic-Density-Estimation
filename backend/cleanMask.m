function fg = cleanMask(fg, cfg, roi, state)
%CLEANMASK Morphological cleanup of the foreground mask (docs/SPEC.md section 5).
%   fg = cleanMask(fg, cfg, roi, state) applies, in this order:
%     1. imopen(fg, state.se.open)    disk, morphology.open_radius:
%                                     removes specks and thin noise
%     2. imclose(fg, state.se.close)  disk, morphology.close_radius:
%                                     joins vehicle fragments, closes gaps
%     3. imfill(fg, 'holes')          only if morphology.fill_holes
%     4. fg & roi                     nothing outside the road area remains
%   A radius of 0 skips that step.
%
%   Extension (README, off by default): cfg.morphology.reconstruct_open =
%   true makes step 1 an opening by reconstruction,
%     fg = imreconstruct(imopen(fg, se), fg)
%   which still removes every component the disk does not fit into, but
%   gives each surviving component back its full original shape instead
%   of trimming its edges.
%
%   Extension (README, off by default): cfg.morphology.distance_scaling =
%   true scales both radii with distance: at each row the radius is
%   round(radius * state.scale(row)), where state.scale comes from
%   distanceScale (the road area's width at that row over its widest row).
%   Distant vehicles a few pixels tall then survive the opening, and the
%   closing joins fewer of them into one blob. Each radius is applied to
%   its own band of rows.

%   The SPEC signature is cleanMask(fg, cfg). roi and state were added
%   because the SPEC also requires the ROI intersection and strel objects
%   created once (in initState) rather than per frame; see README.
%
%   state.se must have been built for the current morphology radii.
%   If cfg changed without rebuilding it, error traffic:mask:staleState
%   is raised instead of using the old structuring elements.

checkInputs(fg, cfg, roi, state);

% state from before the extension has no distanceScaled field: off
scaled = isfield(state.se, 'distanceScaled') && state.se.distanceScaled;
if scaled
    if state.se.openRadius > 0
        opened = banded(fg, state.se.openRadii, state.se.disks, @imopen);
        fg = reconstructOrNot(opened, fg, cfg);
    end
    if state.se.closeRadius > 0
        fg = banded(fg, state.se.closeRadii, state.se.disks, @imclose);
    end
else
    if ~isempty(state.se.open)
        fg = reconstructOrNot(imopen(fg, state.se.open), fg, cfg);
    end
    if ~isempty(state.se.close)
        fg = imclose(fg, state.se.close);
    end
end
if cfg.morphology.fill_holes
    fg = imfill(fg, 'holes');
end
fg = fg & roi;
end

% -------------------------------------------------------------------------
function out = reconstructOrNot(opened, fg, cfg)
if cfg.morphology.reconstruct_open
    out = imreconstruct(opened, fg);
else
    out = opened;
end
end

function out = banded(fg, radii, disks, op)
% Apply op with disk radii(row) to every row; radius 0 leaves rows unchanged.
% Each radius only needs its own band of rows, plus a margin further than
% the operation can reach (opening and closing are two passes of the disk,
% which is at most 2k+1 rows tall), so the result is the same as on the
% whole frame for a fraction of the work.
out = fg;
h = size(fg, 1);
for k = reshape(unique(radii(radii > 0)), 1, [])
    rows = find(radii == k);
    margin = 2 * (2 * k + 1);
    r0 = max(1, rows(1) - margin);
    r1 = min(h, rows(end) + margin);
    part = op(fg(r0:r1, :), disks{k});
    out(rows, :) = part(rows - r0 + 1, :);
end
end

% -------------------------------------------------------------------------
function checkInputs(fg, cfg, roi, state)
if ~islogical(fg) || ~ismatrix(fg) || isempty(fg)
    error('traffic:mask:badInput', 'fg must be a non-empty logical H-by-W mask, got %s %s.', ...
        class(fg), mat2str(size(fg)));
end
if ~islogical(roi) || ~isequal(size(roi), size(fg))
    error('traffic:mask:badInput', 'roi must be a logical mask the size of fg (%dx%d), got %s %s.', ...
        size(fg, 2), size(fg, 1), class(roi), mat2str(size(roi)));
end
if ~isstruct(state) || ~isfield(state, 'se') || ~all(isfield(state.se, ...
        {'open', 'close', 'openRadius', 'closeRadius'}))
    error('traffic:mask:badState', 'state must come from initState (it holds the structuring elements).');
end
if state.se.openRadius ~= cfg.morphology.open_radius || state.se.closeRadius ~= cfg.morphology.close_radius ...
        || (isfield(state.se, 'distanceScaled') && state.se.distanceScaled) ~= cfg.morphology.distance_scaling
    error('traffic:mask:staleState', ...
        ['state.se was built for open/close radius %d/%d (or another distance_scaling) but the config now says %d/%d. ' ...
        'Rebuild the structuring elements after a config change.'], ...
        state.se.openRadius, state.se.closeRadius, ...
        cfg.morphology.open_radius, cfg.morphology.close_radius);
end
end
