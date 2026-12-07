function [fg, info] = vehicleMask(rgb, bg, roi, state, cfg)
%VEHICLEMASK Vehicle mask from the color difference (extension foreground.model = 'color').
%   [fg, info] = vehicleMask(rgb, bg, roi, state, cfg) replaces
%   detectForeground, shadowRegions and cleanMask when
%   cfg.foreground.model is 'color'; filterBlobs follows as usual. The
%   SPEC 5 mask compares contrast-enhanced gray images. The enhancement
%   (CLAHE) is done tile by tile on every frame, so a vehicle also changes
%   the road around it: that road turns into false detections, and the
%   threshold needed to hide them misses dark vehicles. This one compares
%   the plain colors, in four steps:
%
%   1. Difference. A pixel has changed when a color channel is more than
%      T = foreground.color_thresh outside the range of the background's
%      3x3 neighbourhood. Using the range means a lane line or barrier edge
%      moved a pixel by camera sway is not a change, so T can be low. Weaker
%      changes (2/3 T outside the range, or 3/2 T from the pixel's own
%      background) are kept aside: they only count next to a vehicle.
%
%   2. Light (only with foreground.shadow_suppression). A change that is
%      only light keeps the road's color. With a = I.B/B.B (brightness
%      ratio) and cd = ||I - a*B||/||B|| (color distortion, Horprasert et
%      al. 1999), a pixel is light when
%        - cd < SAME_COLOR and SHADOW_MIN < a < SHADOW_MAX (shadow), or
%        - it is a little further from the road's color (cd < NEAR_COLOR)
%          but a varies little in its 5x5 neighbourhood (deviation below
%          NEAR_EVEN), as in a shadow tinted by the vehicle beside it, or
%        - a hardly varies there (below EVEN), cd < EVEN_COLOR and EVEN_MIN <
%          a < EVEN_MAX: shadows and patches of sun are even, a vehicle has
%          windows, lamps and edges.
%      The limits are tighter than removeShadows', which takes bumpers,
%      wheels and the sides of black cars for shadow.
%
%   3. Shape. Seeds are changed pixels that are not light. Specks are
%      removed (opening by reconstruction); small pieces near a kept one (a
%      wheel, a number plate) come back. A wide closing
%      (morphology.close_radius) joins the parts of a vehicle, but only
%      through pixels that did change, so empty road between two vehicles
%      stays out. A vehicle's outline is roughly convex, so a part that
%      nearly fills its convex hull (area / hull area = solidity) becomes
%      the hull, and one that fills most of it gets the changed pixels in
%      the hull. That returns bumpers, dark sides and windows lost as
%      shadow, while the shadow on the road, outside the hull, stays out. A
%      small closing and hole filling finish; a vehicle cut off by the edge
%      of the picture counts as closed there, so its windows are holes too.
%
%   4. Even regions. A region whose brightness ratio varies less than
%      REGION_EVEN is a patch of light, not a vehicle, unless it is far
%      brighter or darker than light makes the road.
%
%   Radii are for the nearest rows and shrink with state.scale when
%   morphology.distance_scaling is on. The gray image, its contrast setting,
%   open_radius, reconstruct_open and the other foreground settings are not
%   used.
%
%   info (like detectForeground): diff (uint8, distance outside the
%   background's range), T, otsuT (NaN), fgRaw (changed pixels), shadow
%   (changed pixels judged to be light), edges ([]).

% Found on 13 hand-outlined motorway frames and checked on others (README).
WEAK = 2 / 3;            % weaker change outside the range, times T
WEAK_OWN = 3 / 2;        % weaker change from the pixel's own background, times T
SAME_COLOR = 0.05; SHADOW_MIN = 0.45; SHADOW_MAX = 1.03;
NEAR_COLOR = 0.08; NEAR_EVEN = 0.20;
EVEN = 0.10; EVEN_COLOR = 0.20; EVEN_MIN = 0.40; EVEN_MAX = 1.50;
OPEN_RADIUS = 1;         % specks (0 or 1 pixel after scaling)
PART_RADIUS = 8;         % pieces this near a kept part belong to it
SMALL_CLOSE = 2;         % gaps closed even where nothing changed
HULL_FULL = 0.80;        % solidity from which a part becomes its convex hull
HULL_MIN = 0.60;         % solidity from which its changed pixels in the hull are added
HULL_REACH = 4;          % light pixels are only added this close to the part
HULL_MIN_PX = 12;        % smaller parts have no meaningful outline
EDGE_GAP = 60;           % widest window (px) closed along the edge of the picture
REGION_EVEN = 0.25; REGION_MIN = 0.45; REGION_MAX = 1.70;

checkInputs(rgb, bg, roi, state);
T = cfg.foreground.color_thresh;
sz = size(roi);
fg = false(sz);
info = struct('diff', zeros(sz, 'uint8'), 'T', T, 'otsuT', NaN, 'fgRaw', fg, 'shadow', fg, 'edges', []);

% Only the rows of the road area are processed (2 more for neighbourhoods).
rows = find(any(roi, 2));
r = max(1, rows(1) - 2):min(sz(1), rows(end) + 2);
full = roi;
roi = full(r, :);
I8 = rgb(r, :, :);
B = bg.rgb(r, :, :);
if cfg.morphology.distance_scaling
    scale = state.scale(r);
else
    scale = ones(numel(r), 1);
end

% ---- 1. difference (uint8 arithmetic stops at 0, which is what we want)
B8 = uint8(B);
[lo, hi] = range3x3(B8);
d = max(max(I8 - hi, lo - I8), [], 3);
dOwn = max(imabsdiff(I8, B8), [], 3);
changed = d > T & roi;
weak = changed | ((d > WEAK * T | dOwn > WEAK_OWN * T) & roi);
info.diff(r, :) = d;
info.fgRaw(r, :) = changed;
if ~any(changed(:))
    return
end

% ---- 2. light
light = false(size(roi));
ratio = [];
if cfg.foreground.shadow_suppression
    I = single(I8);
    bb = max(sum(B .* B, 3), 1);
    ratio = sum(I .* B, 3) ./ bb;
    cd2 = max(sum(I .* I, 3) ./ bb - ratio .* ratio, 0);   % cd^2, since I - a*B is perpendicular to B
    m = imboxfilt(ratio, 5);
    var5 = imboxfilt(ratio .* ratio, 5) - m .* m;
    sameColor = cd2 < SAME_COLOR ^ 2 | (cd2 < NEAR_COLOR ^ 2 & var5 < NEAR_EVEN ^ 2);
    light = weak & ((sameColor & ratio > SHADOW_MIN & ratio < SHADOW_MAX) ...
        | (var5 < EVEN ^ 2 & cd2 < EVEN_COLOR ^ 2 & ratio > EVEN_MIN & ratio < EVEN_MAX));
    info.shadow(r, :) = changed & light;
end

% ---- 3. shape
found = changed & ~light;
seeds = imreconstruct(openSpecks(found, round(OPEN_RADIUS * scale)), found);
if ~any(seeds(:))
    return
end
pieces = found & bwdist(seeds) <= PART_RADIUS * scale;
pieces = pieces & conv2(single(pieces), ones(3, 'single'), 'same') >= 3;
m = seeds | pieces;
m = m | (closing(m, cfg.morphology.close_radius * scale) & weak);
m = fillHoles(m, cfg) & roi;
m = outline(m, weak & (~light | bwdist(m) <= HULL_REACH * scale), HULL_MIN, HULL_FULL, HULL_MIN_PX);
m = m | closing(m, max(1, SMALL_CLOSE * scale));   % after outline: it may bridge two vehicles
m = closeAtEdges(m, roi, EDGE_GAP);
m = fillHoles(m, cfg) & roi;

% ---- 4. even regions are light
if cfg.foreground.shadow_suppression
    cc = bwconncomp(m, 8);
    for k = 1:cc.NumObjects
        x = ratio(cc.PixelIdxList{k});
        if std(x) < REGION_EVEN
            mid = median(x);
            if mid >= REGION_MIN && mid <= REGION_MAX
                m(cc.PixelIdxList{k}) = false;
            end
        end
    end
end
fg(r, :) = m;
end

% -------------------------------------------------------------------------
function [lo, hi] = range3x3(b)
% Smallest and largest value of each pixel's 3x3 neighbourhood, per channel
% (imerode and imdilate with true(3), but several times faster on uint8).
up = b([1, 1:end - 1], :, :);
dn = b([2:end, end], :, :);
hi = max(max(b, up), dn);
lo = min(min(b, up), dn);
hi = max(max(hi, hi(:, [1, 1:end - 1], :)), hi(:, [2:end, end], :));
lo = min(min(lo, lo(:, [1, 1:end - 1], :)), lo(:, [2:end, end], :));
end

function fg = fillHoles(fg, cfg)
if cfg.morphology.fill_holes
    fg = imfill(fg, 'holes');
end
end

function m = closeAtEdges(m, roi, maxGap)
% Along the road area's last row and the picture's left and right columns,
% fill gaps of at most maxGap pixels between two pixels of the same part.
L = [];
last = find(any(roi, 2), 1, 'last');
edges = {last, ':'; ':', 1; ':', size(m, 2)};
for e = 1:size(edges, 1)
    at = find(m(edges{e, :}));
    if numel(at) < 2 || all(diff(at) == 1)
        continue
    end
    if isempty(L)
        L = bwlabel(m, 8);
    end
    id = L(edges{e, :});
    line = m(edges{e, :});
    for i = find(diff(at(:)') > 1 & diff(at(:)') <= maxGap)
        if id(at(i)) == id(at(i + 1))
            line(at(i):at(i + 1)) = true;
        end
    end
    m(edges{e, :}) = line;
end
end

function fg = outline(fg, weak, minSolidity, fullSolidity, minPx)
% Convex hull of every part that is nearly convex already (see 3 above).
% The left side of a convex outline is a convex function of the row and the
% right side a concave one, so the hull is the envelope of each row's first
% and last pixel. Much faster than regionprops' ConvexImage.
h = size(fg, 1);
cc = bwconncomp(fg, 8);
for k = 1:cc.NumObjects
    idx = cc.PixelIdxList{k};
    if numel(idx) < minPx
        continue
    end
    col = ceil(idx / h);                    % ascending: pixel indices run down the columns
    row = idx - (col - 1) * h;
    r0 = min(row);
    n = max(row) - r0 + 1;
    c0 = col(1);
    nc = col(end) - c0 + 1;
    if n < 3 || nc < 3
        continue
    end
    first = NaN(n, 1);
    last = NaN(n, 1);
    last(row - r0 + 1) = col;               % the last one written is the rightmost
    first(row(end:-1:1) - r0 + 1) = col(end:-1:1);
    y = find(~isnan(first));
    left = lowerEnvelope(y, first(y), n);
    right = -lowerEnvelope(y, -last(y), n);
    x = c0:c0 + nc - 1;
    hull = x >= left - 0.5 & x <= right + 0.5;
    solidity = numel(idx) / nnz(hull);
    if solidity < minSolidity
        continue
    end
    r = r0:r0 + n - 1;
    if solidity < fullSolidity
        hull = hull & weak(r, x);
    end
    fg(r, x) = fg(r, x) | hull;
end
end

function e = lowerEnvelope(y, v, h)
% Largest convex function of the row below the points (y, v), at rows 1..h.
n = numel(y);
hy = zeros(n, 1);
hv = zeros(n, 1);
k = 0;
for i = 1:n
    while k >= 2 && (hv(k) - hv(k - 1)) * (y(i) - hy(k - 1)) >= (v(i) - hv(k - 1)) * (hy(k) - hy(k - 1))
        k = k - 1;
    end
    k = k + 1;
    hy(k) = y(i);
    hv(k) = v(i);
end
e = interp1(hy(1:k), hv(1:k), (1:h)', 'linear', 'extrap');
end

function c = closing(m, radius)
% Closing with a disk of radius(row). Dilation and erosion are thresholds on
% the distance transform, so the radius can follow the distance row by row.
grown = bwdist(m) <= radius;
c = bwdist(~grown) > radius;
end

function out = openSpecks(fg, radii)
% Opening with a disk of radii(row), 0 or 1: rows with radius 0 unchanged.
out = fg;
rows = find(radii > 0);
if ~isempty(rows)
    r0 = max(1, rows(1) - 2);
    r1 = min(size(fg, 1), rows(end) + 2);
    part = imopen(fg(r0:r1, :), [0 1 0; 1 1 1; 0 1 0]);
    out(rows, :) = part(rows - r0 + 1, :);
end
end

% -------------------------------------------------------------------------
function checkInputs(rgb, bg, roi, state)
if ~islogical(roi) || ~ismatrix(roi) || ~any(roi(:))
    error('traffic:foreground:badInput', 'roi must be a non-empty logical H-by-W mask.');
end
sz = size(roi);
if ~isa(rgb, 'uint8') || ~isequal(size(rgb), [sz 3])
    error('traffic:foreground:badInput', 'rgb must be a uint8 %dx%dx3 image, got %s %s.', ...
        sz(1), sz(2), class(rgb), mat2str(size(rgb)));
end
if ~isstruct(bg) || ~isfield(bg, 'rgb') || ~isequal(size(bg.rgb), [sz 3])
    error('traffic:foreground:badInput', ...
        'bg must be a background model the size of the frame (%dx%d). Recalibrate after changing the ROI or width.', ...
        sz(2), sz(1));
end
if ~isstruct(state) || ~isfield(state, 'scale') || numel(state.scale) ~= sz(1)
    error('traffic:foreground:badInput', 'state must come from initState for this road area.');
end
end
