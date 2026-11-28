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
[fg, shadow] = removeShadows(fgRaw, rgb, bg, cfg);

if nargout > 1
    info = struct('diff', d, 'T', T, 'otsuT', otsuT, 'fgRaw', fgRaw, 'shadow', shadow);
end
end

% -------------------------------------------------------------------------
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
