function [fg, shadow] = removeShadows(fg, rgb, bg, cfg)
%REMOVESHADOWS Remove cast-shadow pixels from a foreground mask (docs/SPEC.md 5).
%   [fg, shadow] = removeShadows(fg, rgb, bg, cfg) compares the resized
%   color frame rgb (uint8) with the color background bg.rgb in HSV. A
%   foreground pixel is a shadow when, with tol = cfg.foreground.shadow_hs_tol,
%     abs(dH) < tol    hue difference, wrapped so 0.99 and 0.01 differ by 0.02
%     abs(dS) < tol    saturation difference
%     shadow_v_lo <= V_frame ./ V_bg <= shadow_v_hi
%   i.e. the pixel is darker than the road by a bounded factor but keeps
%   the road's color. Shadow pixels are removed from fg. shadow is the
%   logical mask of removed pixels.
%
%   When cfg.foreground.shadow_suppression is false, fg is returned
%   unchanged and shadow is all false.
%
%   Dark vehicles darker than shadow_v_lo times the road are kept. A gray
%   vehicle on a gray road whose brightness ratio falls inside
%   [shadow_v_lo, shadow_v_hi] looks exactly like a shadow to this test
%   and is removed; this is a limitation of the method (see README).

shadow = false(size(fg));
if ~cfg.foreground.shadow_suppression || ~any(fg(:))
    return
end

hsvF = rgb2hsv(single(rgb) / 255);
hsvB = rgb2hsv(bg.rgb / 255);

dH = abs(hsvF(:, :, 1) - hsvB(:, :, 1));
dH = min(dH, 1 - dH);
dS = abs(hsvF(:, :, 2) - hsvB(:, :, 2));
ratio = hsvF(:, :, 3) ./ max(hsvB(:, :, 3), eps('single'));

tol = cfg.foreground.shadow_hs_tol;
shadow = fg & dH < tol & dS < tol ...
    & ratio >= cfg.foreground.shadow_v_lo & ratio <= cfg.foreground.shadow_v_hi;
fg = fg & ~shadow;
end
