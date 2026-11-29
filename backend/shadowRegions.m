function [shadow, keepOut] = shadowRegions(fgRaw, hsvShadow, rgb, bg, state, cfg)
%SHADOWREGIONS Shadows as whole regions (extension foreground.shadow_regions).
%   [shadow, keepOut] = shadowRegions(fgRaw, hsvShadow, rgb, bg, state, cfg)
%   takes the raw foreground and the pixels removeShadows flagged and
%   returns the shadow to remove before cleanMask (shadow) and the part of
%   it cleanMask must not fill back in (keepOut). With low sun a vehicle's
%   shadow can be larger than the vehicle; the per-pixel test catches only
%   part of it (about half on the motorway video), and the closing and hole
%   filling then join the rest back to the vehicle. Four steps:
%
%   1. Colourless road. Where the background has saturation below
%      GREY_SAT, hue is noise and the HSV test fails on real shadows (8% of
%      a shadow on the hard shoulder). There a pixel is shadow-coloured when
%      it is the background's colour, darker: brightness ratio in
%      [shadow_v_lo, shadow_v_hi] and chromaticity distortion
%      ||I - a*B|| / ||B|| below CD_MAX (a = I.B / B.B, Horprasert et al.
%      1999). Only regions of at least BIG_FACTOR * minimum blob area (at
%      that distance) count: road shadows are large, a dark bumper is not.
%   2. Solid regions. Shadow masks are speckled and patchy; a closing
%      (disk SOLID_RADIUS), a majority filter and GROW_PX steps of
%      geodesic growth fill them, but only through foreground pixels that
%      are darker than the road and roughly its colour (distortion below
%      NEAR_CD), so they cannot run into bright or colourful vehicle parts.
%   3. Upright vehicles. A shadow-coloured pixel with vehicle pixels both
%      above and below it in its column, at most VEHICLE_HEIGHT_PX * scale
%      apart, is part of the vehicle (the shaded side of a truck between its
%      roof and its wheels, a car's dark windows). A shadow lies flat on the
%      road beside or under the vehicle, with road on one side.
%   4. Large shadow regions (BIG_FACTOR * minimum blob area) are returned as
%      keepOut; smaller ones may still be filled by cleanMask as before.
%
%   state.scale gives the distance scaling (initState).

% Constants (motorway video, low evening sun), not tunables.
GREY_SAT = 0.2;          % background saturation below which hue is unreliable
CD_MAX = 0.15;           % chromaticity distortion of a shadow on grey road
NEAR_CD = 0.25;          % solid regions only grow through pixels this close to the road's colour
SOLID_RADIUS = 2;
GROW_PX = 5;             % shadow regions grow this far through near-shadow pixels
BIG_FACTOR = 10;         % large region: this many minimum blob areas
VEHICLE_HEIGHT_PX = 40;  % how far apart vehicle pixels above and below may be (near rows)

[H, W] = size(fgRaw);
shadow = false(H, W);
keepOut = false(H, W);
rows = find(any(fgRaw, 2));
cols = find(any(fgRaw, 1));
if isempty(rows) || ~any(hsvShadow(:) | fgRaw(:))
    return
end
% Work in the box around the foreground (with a margin for the closing).
m = SOLID_RADIUS + 1;
r0 = max(1, rows(1) - m); r1 = min(H, rows(end) + m);
c0 = max(1, cols(1) - m); c1 = min(W, cols(end) + m);
fgB = fgRaw(r0:r1, c0:c1);
hsvB = hsvShadow(r0:r1, c0:c1) & fgB;
[h, w] = size(fgB);

% colour measures on the foreground pixels only
idx = find(fgB);
pix = (c0 - 1 + floor((idx - 1) / h)) * H + (r0 - 1 + mod(idx - 1, h)) + 1;   % indices in the full frame
N = H * W;
I = double(rgb([pix, pix + N, pix + 2 * N]));
B = double(bg.rgb([pix, pix + N, pix + 2 * N]));
bb = max(sum(B .^ 2, 2), eps);
a = sum(I .* B, 2) ./ bb;
cd = sqrt(sum((I - a .* B) .^ 2, 2) ./ bb);
mx = max(B, [], 2);
bgSat = (mx - min(B, [], 2)) ./ max(mx, eps);
ratio = max(I, [], 2) ./ max(mx, eps);
lo = cfg.foreground.shadow_v_lo;
hi = cfg.foreground.shadow_v_hi;
nearShadow = false(h, w);
nearShadow(idx(a >= 0.8 * lo & ratio <= hi & cd < NEAR_CD)) = true;
greyPx = false(h, w);
greyPx(idx(bgSat < GREY_SAT & ratio >= lo & ratio <= hi & cd < CD_MAX)) = true;

minPx = cfg.blobs.min_area_frac * state.roiPixels;
scale = double(state.scale(r0:r1));

sh = solid(hsvB, nearShadow, SOLID_RADIUS, GROW_PX);
grey = solid(greyPx, nearShadow, SOLID_RADIUS, GROW_PX) & ~sh;
sh = sh | largeParts(grey, minPx * BIG_FACTOR, scale);

body = fgB & ~sh;
body = body & conv2(double(body), ones(3), 'same') >= 3;  % vehicle parts, not leftover speckle
upright = between(body, max(1, round(VEHICLE_HEIGHT_PX * scale)));
shB = sh & ~upright;
shadow(r0:r1, c0:c1) = shB;
keepOut(r0:r1, c0:c1) = largeParts(shB, minPx * BIG_FACTOR, scale);
end

% -------------------------------------------------------------------------
function s = solid(m, allowed, radius, growPx)
persistent se r seGrow g
if isempty(se) || r ~= radius || g ~= growPx
    se = strel('disk', radius);   % built once: strel construction costs about 1 ms
    seGrow = strel('disk', growPx);
    r = radius;
    g = growPx;
end
s = (imclose(m, se) & allowed) | m;
s = (conv2(double(s), ones(3), 'same') >= 5 & allowed) | s;   % majority of the 3x3 neighbourhood
if any(s(:))
    % grow through allowed pixels connected to s, at most growPx away
    s = imreconstruct(s, s | (allowed & imdilate(s, seGrow)));
end
end

function out = largeParts(m, minArea, scale)
% Connected parts of m of at least minArea * scale(row)^2 pixels.
out = false(size(m));
cc = bwconncomp(m, 8);
for k = 1:cc.NumObjects
    idx = cc.PixelIdxList{k};
    r = mod(idx(ceil(end / 2)) - 1, size(m, 1)) + 1;      % a middle pixel's row
    if numel(idx) >= minArea * scale(r) ^ 2
        out(idx) = true;
    end
end
end

function c = between(m, maxGap)
% Pixels with a pixel of m above and below in the same column, the two at
% most maxGap(row) rows apart (gap length counted from the row above).
[h, w] = size(m);
up = inf(h, w);
down = inf(h, w);
last = inf(1, w);
for r = 1:h
    last(m(r, :)) = 0;
    up(r, :) = last;
    last = last + 1;
end
last = inf(1, w);
for r = h:-1:1
    last(m(r, :)) = 0;
    down(r, :) = last;
    last = last + 1;
end
c = m | (up + down <= repmat(maxGap(:), 1, w));
end
