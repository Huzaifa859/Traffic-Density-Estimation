function state = initState(cfg, roi) %#ok<INUSL> cfg is used by later stages
%INITSTATE Create the mutable per-run state passed between pipeline stages.
%   state = initState(cfg, roi) builds everything that must persist between
%   frames, so the pipeline functions stay free of globals (docs/SPEC.md
%   section 5). Structuring elements are created here once, not per frame.
%
%   Fields so far (later stages add smoothing and classification fields):
%     roiPixels          nnz(roi), the denominator for ROI fractions
%     se.bgDilate        strel used to protect pixels around foreground
%                        from the background update (SPEC 5.3)
%     bg.overSince       time (s) the ROI foreground fraction first went
%                        above background.reset_roi_frac, NaN when below
%     bg.resetRequested  true once that lasted background.reset_after_s
%     bg.resetCount      number of completed recalibrations
%     bg.lastReset       reason of the last recalibration ('', 'manual', 'auto')
%     bg.lastAlpha       learning rate used in the last update

% SPEC 5.3 fixes this radius (strel('disk',3)); it is not in config.json.
BG_UPDATE_DILATE_RADIUS = 3;

if ~islogical(roi) || ~ismatrix(roi) || ~any(roi(:))
    error('traffic:state:badRoi', 'initState needs a non-empty logical H-by-W ROI mask.');
end

state.roiPixels = nnz(roi);
state.se.bgDilate = strel('disk', BG_UPDATE_DILATE_RADIUS);
state.bg = struct( ...
    'overSince', NaN, ...
    'resetRequested', false, ...
    'resetCount', 0, ...
    'lastReset', '', ...
    'lastAlpha', NaN);
end
