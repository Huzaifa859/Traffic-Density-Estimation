function roi = makeRoiMask(cfg, h, w)
%MAKEROIMASK Binary road mask of size h-by-w from the normalized ROI polygon.
%   roi = makeRoiMask(cfg, h, w) converts cfg.roi.x and cfg.roi.y (fractions
%   0 to 1 of the image width and height) to pixel coordinates and rasterizes
%   the polygon with poly2mask. h and w are the processed frame size.
%
%   Pixel mapping: px = 0.5 + x*w, py = 0.5 + y*h. In poly2mask pixel
%   centers are at integers, so the image spans 0.5 to w+0.5. This maps
%   fraction 0 to the left/top image edge and 1 to the right/bottom edge,
%   so a full-frame ROI covers every pixel. (The SPEC writes x*w, which is
%   the same mapping shifted by half a pixel.)
%
%   With cfg.calibration.enabled (extension, README) the mask also leaves
%   out pixels that are not on the road plane (on or above its horizon,
%   groundMap) and, when calibration.max_distance_m > 0, road farther than
%   that from the nearest road point of the polygon: far away a pixel
%   covers so much road that a few noisy pixels would swing the occupancy.

if ~isPositiveInt(h) || ~isPositiveInt(w)
    error('traffic:roi:badSize', 'makeRoiMask needs positive integer h and w, got h = %s, w = %s.', ...
        mat2str(h), mat2str(w));
end
x = double(cfg.roi.x(:));
y = double(cfg.roi.y(:));
if numel(x) ~= numel(y)
    error('traffic:roi:invalid', 'ROI x and y must have the same number of vertices (x has %d, y has %d).', ...
        numel(x), numel(y));
end
if numel(x) < 3
    error('traffic:roi:invalid', 'ROI needs at least 3 vertices, got %d.', numel(x));
end
if any(~isfinite([x; y])) || any([x; y] < 0) || any([x; y] > 1)
    error('traffic:roi:invalid', 'ROI coordinates must be fractions in [0, 1].');
end
% Numerical tolerance, not a tunable: collinear float vertices give ~1e-17.
if polyarea(x, y) <= sqrt(eps)
    error('traffic:roi:invalid', 'ROI polygon has zero area (vertices are repeated or collinear).');
end

roi = poly2mask(0.5 + x * w, 0.5 + y * h, h, w);

if ~any(roi(:))
    error('traffic:roi:empty', ...
        'ROI polygon covers no pixels at %dx%d. Draw a larger road area.', w, h);
end

if isfield(cfg, 'calibration') && cfg.calibration.enabled
    g = groundMap(cfg, h, w);
    roi = roi & g.valid;
    if ~any(roi(:))
        error('traffic:roi:empty', ...
            'The road area is entirely above the horizon of the calibration. Check the 4 calibration points.');
    end
    if cfg.calibration.max_distance_m > 0
        roi = roi & g.V <= min(g.V(roi)) + cfg.calibration.max_distance_m;
    end
end
end

function tf = isPositiveInt(v)
tf = isnumeric(v) && isscalar(v) && isreal(v) && isfinite(v) && v >= 1 && v == round(v);
end
