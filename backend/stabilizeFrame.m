function [g, rgb, info] = stabilizeFrame(g, rgb, ref, cfg)
%STABILIZEFRAME Undo small camera shake by aligning a frame to a reference.
%   [g, rgb, info] = stabilizeFrame(g, rgb, ref, cfg) estimates how far the
%   preprocessed frame g has moved against ref.gray (a translation, found
%   by phase correlation with sub-pixel refinement) and shifts g and rgb
%   back by that amount. ref is the background model (fields gray and rgb,
%   0-255 scale) or, while the background is being built, the first
%   bootstrap sample. Pixels shifted in from outside the frame are taken
%   from ref, so the frame border never shows up as foreground.
%
%   Extension beyond docs/SPEC.md, off by default
%   (cfg.preprocess.stabilize = false). A camera on a pole or a hand-held
%   phone sways by a few pixels; every edge in the scene (lane lines, road
%   edges, kerbs) then differs from the background and is detected as
%   traffic. Aligning first removes those false streaks.
%
%   A shift larger than cfg.preprocess.stabilize_max_px is treated as a
%   real move of the camera (or a failed estimate) and the frame is left
%   unchanged; processFrame then requests a background rebuild if it lasts.
%
%   info fields:
%     shift    [dx dy] in pixels, how far the frame moved against ref
%     applied  true when the frame was shifted back

info = struct('shift', [0 0], 'applied', false);
if ~cfg.preprocess.stabilize
    return
end

d = estimateShift(single(ref.gray), single(g));
info.shift = d;
if max(abs(d)) > cfg.preprocess.stabilize_max_px || max(abs(d)) < 0.05
    return
end

% Undo the shift: out(y, x) = in(y + dy, x + dx). The gray frame, which
% the detection compares, is interpolated bilinearly; the colour frame
% (shadow test and display only) is moved by whole pixels, which is much
% cheaper. Samples outside the frame come from ref.
[h, w] = size(g);
ix = floor(d(1)); fx = single(d(1) - ix);
iy = floor(d(2)); fy = single(d(2) - iy);
cols = min(max((1:w + 1) + ix, 1), w);         % one extra column/row for the
rows = min(max((1:h + 1) + iy, 1), h);         % right/bottom neighbour
G = single(g(rows, cols));
G = G(:, 1:w) + fx * (G(:, 2:w + 1) - G(:, 1:w));
G = G(1:h, :) + fy * (G(2:h + 1, :) - G(1:h, :));
g = uint8(G);                                   % rounds and saturates
rgb = rgb(min(max((1:h) + round(d(2)), 1), h), min(max((1:w) + round(d(1)), 1), w), :);
% the outside part is a band of whole columns and rows
outX = (1:w) + d(1) < 1 | (1:w) + d(1) > w;
outY = (1:h) + d(2) < 1 | (1:h) + d(2) > h;
if any(outX)
    g(:, outX) = uint8(ref.gray(:, outX));
    rgb(:, outX, :) = uint8(ref.rgb(:, outX, :));
end
if any(outY)
    g(outY, :) = uint8(ref.gray(outY, :));
    rgb(outY, :, :) = uint8(ref.rgb(outY, :, :));
end
info.applied = true;
end

% -------------------------------------------------------------------------
function d = estimateShift(ref, img)
% Phase correlation: the normalized cross-power spectrum of ref and img
% peaks at minus the shift of img against ref. A Hann window keeps the
% frame edges from dominating; the peak and its larger neighbour give the
% sub-pixel part (Foroosh et al. 2002).
[h, w] = size(ref);
win = hannWindow(h) * hannWindow(w)';
F = fft2((ref - mean(ref(:))) .* win) .* conj(fft2((img - mean(img(:))) .* win));
c = real(ifft2(F ./ max(abs(F), eps('single'))));
[~, idx] = max(c(:));
[py, px] = ind2sub([h w], idx);
dy = (py - 1) + subPixel(c(mod(py - 2, h) + 1, px), c(py, px), c(mod(py, h) + 1, px));
dx = (px - 1) + subPixel(c(py, mod(px - 2, w) + 1), c(py, px), c(py, mod(px, w) + 1));
% the peak is at minus the shift
% indices past half the size are negative shifts (the spectrum wraps)
if dy > h / 2, dy = dy - h; end
if dx > w / 2, dx = dx - w; end
d = -double([dx dy]);
end

function v = hannWindow(n)
% Hann window column (hann() needs the Signal Processing Toolbox)
v = single(0.5 - 0.5 * cos(2 * pi * (0:n - 1)' / max(n - 1, 1)));
end

function o = subPixel(a, b, c)
% a, b, c: correlation left of, at and right of the peak b
if c >= a
    n = c; side = 1;
else
    n = a; side = -1;
end
if n <= 0 || b <= 0
    o = 0;                                      % no usable neighbour: integer peak
else
    o = side * n / (n + b);
end
end
