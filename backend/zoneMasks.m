function masks = zoneMasks(cfg, roi)
%ZONEMASKS The road area split into two zones along the divider line.
%   masks = zoneMasks(cfg, roi) returns a 1-by-2 cell of logical masks
%   (the parts of roi on each side of the line through the two divider
%   points, cfg.zones.divider_x/_y as fractions of the image) when
%   cfg.zones.enabled, otherwise {}. Pixels on the line itself go to the
%   first zone. The first zone is the side that contains the image's left
%   edge, so names{1} = "Left side" matches what the user sees.
%
%   Extension beyond docs/SPEC.md (README): the two directions of a road
%   often carry very different traffic, and one label for the whole road
%   area can hide a jam in one of them.

masks = {};
if ~cfg.zones.enabled
    return
end
[h, w] = size(roi);
x = cfg.zones.divider_x * w;
y = cfg.zones.divider_y * h;
[X, Y] = meshgrid(1:w, 1:h);
side = (x(2) - x(1)) * (Y - y(1)) - (y(2) - y(1)) * (X - x(1));
% which sign is the left: test a point at the left image edge on the line's mid height
leftSign = sign((x(2) - x(1)) * (mean(y) - y(1)) - (y(2) - y(1)) * (0 - x(1)));
if leftSign == 0
    leftSign = -1;
end
first = side * leftSign >= 0;
masks = {roi & first, roi & ~first};
end
