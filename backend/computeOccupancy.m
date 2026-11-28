function occ = computeOccupancy(fg, roi, state, cfg)
%COMPUTEOCCUPANCY Percentage of the road area covered by foreground (docs/SPEC.md 5).
%   occ = computeOccupancy(fg, roi, state, cfg) returns a value in [0, 100]:
%     perspective disabled:  100 * nnz(fg & roi) / nnz(roi)
%     perspective enabled:   100 * sum(w(fg & roi)) / sum(w(roi))
%   where w is the row-weight matrix precomputed in initState (far_weight at
%   the top of the ROI bounding box, falling linearly to 1 at the bottom),
%   so distant vehicles, which look smaller, count more per pixel.
%
%   state.occ must match the current perspective settings; if the config
%   changed without rebuilding it, error traffic:occupancy:staleState is
%   raised instead of using the old weights.

if ~islogical(fg) || ~ismatrix(fg) || isempty(fg)
    error('traffic:occupancy:badInput', 'fg must be a non-empty logical H-by-W mask, got %s %s.', ...
        class(fg), mat2str(size(fg)));
end
if ~islogical(roi) || ~isequal(size(roi), size(fg)) || ~any(roi(:))
    error('traffic:occupancy:badInput', 'roi must be a non-empty logical mask the size of fg (%dx%d).', ...
        size(fg, 2), size(fg, 1));
end
if ~isstruct(state) || ~isfield(state, 'occ')
    error('traffic:occupancy:badState', 'state must come from initState.');
end
if state.occ.enabled ~= cfg.perspective.enabled ...
        || (cfg.perspective.enabled && state.occ.farWeight ~= cfg.perspective.far_weight)
    error('traffic:occupancy:staleState', ...
        'state.occ was built for different perspective settings than the config. Rebuild it after a config change.');
end

if cfg.perspective.enabled
    if ~isequal(size(state.occ.weights), size(roi))
        error('traffic:occupancy:staleState', ...
            'Perspective weights are %s but the frame is %s. Rebuild state for the current ROI.', ...
            mat2str(size(state.occ.weights)), mat2str(size(roi)));
    end
    occ = 100 * sum(double(state.occ.weights(fg & roi))) / state.occ.weightSum;
else
    occ = 100 * nnz(fg & roi) / nnz(roi);
end
end
