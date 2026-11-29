function [g, rgb, gain] = compensateGain(g, rgb, bg, roi, prevFg, cfg)
%COMPENSATEGAIN Match the frame's overall brightness to the background model.
%   [g, rgb, gain] = compensateGain(g, rgb, bg, roi, prevFg, cfg) scales the
%   preprocessed gray frame g and the color frame rgb by
%     gain = median(bg.gray(sel)) / median(g(sel))
%   where sel is the road area without the previous frame's foreground
%   (dilated by 3 px), i.e. road pixels that should look like the
%   background. A phone camera's automatic exposure, or a cloud passing in
%   front of the sun, brightens or darkens the whole frame at once; without
%   this, every road pixel then differs from the background and is detected
%   as traffic until the background adapts or is rebuilt.
%
%   Extension beyond docs/SPEC.md, off by default
%   (cfg.preprocess.gain_compensation = false: gain = 1, nothing changes).
%   The gain is limited to [GAIN_MIN, GAIN_MAX]; it is not applied when it
%   is within GAIN_DEADBAND of 1 (noise) or when fewer than MIN_FREE_FRAC
%   of the road pixels are free of traffic (a queue covering the road would
%   bias the estimate).

GAIN_MIN = 0.5;
GAIN_MAX = 2;
GAIN_DEADBAND = 0.01;
MIN_FREE_FRAC = 0.1;
PROTECT_RADIUS = 3;

gain = 1;
if ~cfg.preprocess.gain_compensation
    return
end
sel = roi;
if ~isempty(prevFg) && isequal(size(prevFg), size(roi))
    sel = roi & ~imdilate(prevFg, strel('disk', PROTECT_RADIUS));
end
if nnz(sel) < MIN_FREE_FRAC * nnz(roi)
    return
end
mFrame = median(single(g(sel)));
mBg = median(bg.gray(sel));
if mFrame < 1
    return
end
gain = min(max(double(mBg / mFrame), GAIN_MIN), GAIN_MAX);
if abs(gain - 1) < GAIN_DEADBAND
    gain = 1;
    return
end
g = uint8(single(g) * gain);
rgb = uint8(single(rgb) * gain);
end
