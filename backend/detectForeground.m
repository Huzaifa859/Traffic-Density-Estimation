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
%   [fg, info] = detectForeground(...) also returns intermediate results
%   for visualization and debugging:
%     diff    uint8 absolute difference image
%     T       threshold used (gray levels)
%     otsuT   Otsu threshold before the floor (NaN when use_otsu is false)
%     fgRaw   mask before shadow removal
%     shadow  pixels removed as shadow

checkInputs(g, rgb, bg, roi);

d = uint8(abs(single(g) - bg.gray));

floorT = cfg.foreground.thresh_floor;
if cfg.foreground.use_otsu
    otsuT = 255 * graythresh(d(roi));
    T = max(otsuT, floorT);
else
    otsuT = NaN;
    T = floorT;
end

fgRaw = d > T & roi;
if cfg.foreground.hysteresis_threshold && T > floorT
    fgRaw = growFromSeeds(fgRaw, d > floorT & roi, cfg.foreground.hysteresis_max_px);
end
[fg, shadow] = removeShadows(fgRaw, rgb, bg, cfg);

if nargout > 1
    info = struct('diff', d, 'T', T, 'otsuT', otsuT, 'fgRaw', fgRaw, 'shadow', shadow);
end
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
