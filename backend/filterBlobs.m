function [fg, blobs] = filterBlobs(fg, roi, cfg)
%FILTERBLOBS Connected components of the mask, small ones removed (docs/SPEC.md 5).
%   [fg, blobs] = filterBlobs(fg, roi, cfg) labels fg with bwconncomp
%   (cfg.blobs.connectivity, 4 or 8), measures each component with
%   regionprops, and removes components whose area is smaller than
%     minArea = cfg.blobs.min_area_frac * nnz(roi)    pixels
%   so the size limit scales with the drawn road area. A component of
%   exactly minArea pixels is kept. The returned fg contains only the kept
%   components. The SPEC defines no maximum area, so none is applied.
%
%   blobs fields (K kept components, in bwconncomp label order):
%     count     K
%     bbox      K-by-4 double, regionprops BoundingBox [x y width height];
%               x, y are the top-left pixel's left/top edge (column - 0.5,
%               row - 0.5)
%     area      K-by-1 double, pixels
%     centroid  K-by-2 double, [x y] = [column row]
%     minArea   the area limit used, pixels
%   With no components left: count 0 and empty 0-by-4, 0-by-1, 0-by-2 arrays.

checkInputs(fg, roi);

minArea = cfg.blobs.min_area_frac * nnz(roi);
cc = bwconncomp(fg, cfg.blobs.connectivity);
props = regionprops(cc, 'Area', 'BoundingBox', 'Centroid');

area = reshape([props.Area], [], 1);
keep = area >= minArea;

fg = false(size(fg));
fg(vertcat(cc.PixelIdxList{keep})) = true;

kept = props(keep);
blobs.count = numel(kept);
blobs.bbox = reshape([kept.BoundingBox], 4, []).';
blobs.area = reshape(area(keep), [], 1);   % stays 0-by-1 when a single component is removed
blobs.centroid = reshape([kept.Centroid], 2, []).';
blobs.minArea = minArea;
end

% -------------------------------------------------------------------------
function checkInputs(fg, roi)
if ~islogical(fg) || ~ismatrix(fg) || isempty(fg)
    error('traffic:blobs:badInput', 'fg must be a non-empty logical H-by-W mask, got %s %s.', ...
        class(fg), mat2str(size(fg)));
end
if ~islogical(roi) || ~isequal(size(roi), size(fg)) || ~any(roi(:))
    error('traffic:blobs:badInput', 'roi must be a non-empty logical mask the size of fg (%dx%d).', ...
        size(fg, 2), size(fg, 1));
end
end
