function [fg, info] = detectForeground(g, rgb, bg, roi, cfg)
%DETECTFOREGROUND Foreground mask from background difference (docs/SPEC.md 5).
%   fg = detectForeground(g, rgb, bg, roi, cfg)
%     d = |g - bg.gray|                     (rounded to uint8)
%     T = max(255*graythresh(d(roi)), thresh_floor)   if use_otsu
%     T = thresh_floor                                otherwise
%     fg = d > T & roi
%   then removeShadows when cfg.foreground.shadow_suppression is true.
%   The floor matters on an empty road: Otsu then splits the noise itself
%   and would mark noise as foreground.
%
%   Extension (README, off by default): cfg.foreground.hysteresis_threshold
%   = true keeps the pixels above T as seeds and grows them through
%   connected pixels above thresh_floor (morphological reconstruction):
%     fg = imreconstruct(d > T & roi, d > thresh_floor & roi)
%   When bright vehicles push Otsu's T high, dark or grey vehicles on dark
%   asphalt only pass in patches; their weaker body pixels are recovered if
%   they touch a strong part, while isolated weak pixels (noise) stay out.
%   cfg.foreground.hysteresis_max_px limits how far (in pixels) the growth
%   may reach from the strong part; 0 means no limit.
%
%   Extension (README, off by default): cfg.foreground.model = 'adaptive'
%   replaces the one global threshold by one per pixel,
%     T(x) = max(sigma_k * sqrt(bg.var(x)), adaptive_floor)
%   where bg.var is each pixel's own noise (buildBackground, updated in
%   updateBackground). Steady asphalt gets a low threshold, so dark or grey
%   vehicles show up; pixels that flicker anyway (lane-line edges under
%   camera sway, swaying verges) get a high one. hysteresis_threshold then
%   grows from these seeds through pixels above adaptive_floor.
%
%   Extension (README, off by default): cfg.foreground.edge_cue = true uses
%   edges the background does not have (gradient magnitude, Sobel, at least
%   edge_thresh gray levels per pixel above the background's, which is
%   dilated by one pixel so camera jitter does not count). They add
%   foreground where the difference is above the floor, and they veto the
%   shadow test: a shadow is smooth inside, a dark vehicle is not (windows,
%   outline, lights), so a shadow-like region with many new edges inside is
%   kept as a vehicle.
%
%   [fg, info] = detectForeground(...) also returns intermediate results
%   for visualization and debugging:
%     diff    uint8 absolute difference image
%     T       threshold used (gray levels)
%     otsuT   Otsu threshold before the floor (NaN when use_otsu is false)
%     fgRaw   mask before shadow removal
%     shadow  pixels removed as shadow
%     edges   new edges (edge_cue), [] when off

checkInputs(g, rgb, bg, roi);

d = uint8(abs(single(g) - bg.gray));

otsuT = NaN;
if strcmp(cfg.foreground.model, 'adaptive')
    if ~isfield(bg, 'var') || ~isequal(size(bg.var), size(g))
        error('traffic:foreground:noVariance', ...
            'The adaptive foreground model needs a background with per-pixel variance. Rebuild the background.');
    end
    floorT = cfg.foreground.adaptive_floor;
    Tmap = max(cfg.foreground.sigma_k * sqrt(bg.var), floorT);
    fgRaw = single(d) > Tmap & roi;
    T = median(Tmap(roi));                 % for display and logs
    grow = true;
else
    floorT = cfg.foreground.thresh_floor;
    if cfg.foreground.use_otsu
        otsuT = 255 * graythresh(d(roi));
        T = max(otsuT, floorT);
    else
        T = floorT;
    end
    fgRaw = d > T & roi;
    grow = T > floorT;
end
if cfg.foreground.hysteresis_threshold && grow
    fgRaw = growFromSeeds(fgRaw, d > floorT & roi, cfg.foreground.hysteresis_max_px);
end
edges = [];
if cfg.foreground.edge_cue
    edges = newEdges(g, bg, roi, cfg.foreground.edge_thresh);
    fgRaw = fgRaw | (edges & d > floorT);
end
[fg, shadow] = removeShadows(fgRaw, rgb, bg, cfg);
if cfg.foreground.edge_cue && any(shadow(:))
    [fg, shadow] = keepTexturedShadows(fg, shadow, edges);
end

if nargout > 1
    info = struct('diff', d, 'T', T, 'otsuT', otsuT, 'fgRaw', fgRaw, 'shadow', shadow, 'edges', edges);
end
end

% -------------------------------------------------------------------------
function e = newEdges(g, bg, roi, thresh)
% Edges in the frame that the background does not have. Sobel magnitude
% divided by 4, so a sharp step of h gray levels gives about h.
[gx, gy] = imgradientxy(single(g), 'sobel');
[bx, by] = imgradientxy(bg.gray, 'sobel');
gm = hypot(gx, gy) / 4;
bm = imdilate(hypot(bx, by) / 4, true(3));
e = (gm - bm) > thresh & roi;
end

function [fg, shadow] = keepTexturedShadows(fg, shadow, edges)
% Shadow regions with new edges inside are vehicles: restore them. Holes
% are filled first (a dark car's windows can be too dark for the shadow
% test, and the edges around them are the texture), then the outer rim
% (2 px) is left out of the count: a real shadow has an edge there, where
% it meets the road or the vehicle casting it.
TEXTURE_FRAC = 0.08;     % share of inner pixels on a new edge
MIN_INNER_PX = 12;       % smaller regions: too few pixels to judge
filled = imfill(shadow, 'holes');
[L, n] = bwlabel(filled, 8);
inner = imerode(filled, strel('disk', 2));
if n == 0 || ~any(inner(:))
    return
end
nIn = accumarray(L(inner), 1, [n 1]);
nEdge = accumarray(L(inner), double(edges(inner)), [n 1]);
textured = find(nIn >= MIN_INNER_PX & nEdge ./ max(nIn, 1) > TEXTURE_FRAC);
if isempty(textured)
    return
end
back = shadow & ismember(L, textured);
fg = fg | back;
shadow = shadow & ~back;
end

% -------------------------------------------------------------------------
function fg = growFromSeeds(seeds, weak, maxPx)
% Morphological reconstruction of weak from seeds. maxPx > 0 bounds it to
% maxPx steps of 3x3 geodesic dilation, so growth fills the missing body of
% a vehicle but cannot flood far along connected weak regions (contrast
% halos around vehicles, edges smeared by camera sway). maxPx = 0: no limit.
if maxPx == 0
    fg = imreconstruct(seeds, weak);
    return
end
fg = seeds;
for i = 1:maxPx
    grown = imdilate(fg, true(3)) & weak;
    if isequal(grown, fg)
        break
    end
    fg = grown;
end
end

function checkInputs(g, rgb, bg, roi)
if ~isa(g, 'uint8') || ~ismatrix(g) || isempty(g)
    error('traffic:foreground:badInput', 'g must be a non-empty uint8 grayscale image, got %s %s.', ...
        class(g), mat2str(size(g)));
end
sz = size(g);
if ~isa(rgb, 'uint8') || ~isequal(size(rgb), [sz 3])
    error('traffic:foreground:badInput', 'rgb must be a uint8 %dx%dx3 image, got %s %s.', ...
        sz(1), sz(2), class(rgb), mat2str(size(rgb)));
end
if ~isstruct(bg) || ~isfield(bg, 'gray') || ~isfield(bg, 'rgb') ...
        || ~isequal(size(bg.gray), sz) || ~isequal(size(bg.rgb), [sz 3])
    error('traffic:foreground:badInput', ...
        'bg must be a background model the size of the frame (%dx%d). Recalibrate after changing the ROI or width.', ...
        sz(2), sz(1));
end
if ~islogical(roi) || ~isequal(size(roi), sz) || ~any(roi(:))
    error('traffic:foreground:badInput', 'roi must be a non-empty logical mask the size of the frame (%dx%d).', ...
        sz(2), sz(1));
end
end
