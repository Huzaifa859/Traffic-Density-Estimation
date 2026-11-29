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
%   The SPEC signature is cleanMask(fg, cfg). roi and state were added
%   because the SPEC also requires the ROI intersection and strel objects
%   created once (in initState) rather than per frame; see README.
%
%   state.se must have been built for the current morphology radii.
%   If cfg changed without rebuilding it, error traffic:mask:staleState
%   is raised instead of using the old structuring elements.

checkInputs(fg, cfg, roi, state);

if ~isempty(state.se.open)
    opened = imopen(fg, state.se.open);
    if cfg.morphology.reconstruct_open
        fg = imreconstruct(opened, fg);
    else
        fg = opened;
    end
end
if ~isempty(state.se.close)
    fg = imclose(fg, state.se.close);
end
if cfg.morphology.fill_holes
    fg = imfill(fg, 'holes');
end
fg = fg & roi;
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
if state.se.openRadius ~= cfg.morphology.open_radius || state.se.closeRadius ~= cfg.morphology.close_radius
    error('traffic:mask:staleState', ...
        ['state.se was built for open/close radius %d/%d but the config now says %d/%d. ' ...
        'Rebuild the structuring elements after a config change.'], ...
        state.se.openRadius, state.se.closeRadius, ...
        cfg.morphology.open_radius, cfg.morphology.close_radius);
end
end
