function tests = test_foreground
%TEST_FOREGROUND Tests for detectForeground and removeShadows.
%   Synthetic frames only, with known background, vehicle and shadow pixels.
%   Passing these does not show that shadow suppression works on real
%   traffic footage; that needs the evaluation in docs/SPEC.md section 10.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_foreground.m'))"
tests = functiontests(localfunctions);
end

function setupOnce(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
tc.TestData.tmp = tempname;
mkdir(tc.TestData.tmp);
end

function teardownOnce(tc)
if isfolder(tc.TestData.tmp)
    rmdir(tc.TestData.tmp, 's');
end
end

% ---------------------------------------------------------------- helpers
function cfg = makeCfg(tc, fgOverrides)
s = struct('preprocess', struct('median_k', 1, 'contrast', 'none', 'blur_sigma', 0));
if nargin > 1
    s.foreground = fgOverrides;
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function bg = bgFromImage(img)
bg = struct('gray', single(rgb2gray(img)), 'rgb', single(img), ...
    'nFrames', 1, 'requestedFrames', 1, 'builtAt', 0);
end

function img = colorImage(h, w, c)
img = repmat(reshape(uint8(c), 1, 1, 3), h, w);
end

function [g, rgb] = asFrame(img)
rgb = img;
g = rgb2gray(img);
end

% ========================================== 7. known synthetic differences
function testDetectsKnownRectangle(tc)
cfg = makeCfg(tc, struct('shadow_suppression', false));
h = 80; w = 100;
road = colorImage(h, w, [100 100 100]);
bg = bgFromImage(road);
frame = road;
rng(1);
noise = uint8(randi([0 8], h, w));                 % sensor noise below the floor
frame = frame + repmat(noise, 1, 1, 3);
frame(21:40, 31:60, :) = 180;                      % vehicle, diff 80
[g, rgb] = asFrame(frame);
truth = false(h, w); truth(21:40, 31:60) = true;

[fg, info] = detectForeground(g, rgb, bg, true(h, w), cfg);
tc.verifyClass(fg, 'logical');
tc.verifySize(fg, [h w]);
tc.verifyEqual(fg, truth);
tc.verifyClass(info.diff, 'uint8');
tc.verifySize(info.diff, [h w]);
tc.verifyGreaterThanOrEqual(info.T, cfg.foreground.thresh_floor);
tc.verifyEqual(info.fgRaw, fg);
tc.verifyFalse(any(info.shadow(:)));
end

function testOutsideRoiIsNeverForeground(tc)
cfg = makeCfg(tc, struct('shadow_suppression', false));
h = 40; w = 40;
road = colorImage(h, w, [100 100 100]);
frame = road; frame(:, :, :) = 200;               % everything changed
[g, rgb] = asFrame(frame);
roi = false(h, w); roi(:, 1:20) = true;
fg = detectForeground(g, rgb, bgFromImage(road), roi, cfg);
tc.verifyTrue(all(fg(roi)));
tc.verifyFalse(any(fg(~roi)));
end

% ========================================================= 8. threshold floor
function testFloorWithoutOtsu(tc)
h = 40; w = 40;
road = colorImage(h, w, [100 100 100]);
frame = road; frame(11:20, 11:20, :) = 120;       % diff 20
[g, rgb] = asFrame(frame);
bg = bgFromImage(road);

cfg = makeCfg(tc, struct('use_otsu', false, 'thresh_floor', 25, 'shadow_suppression', false));
[fg, info] = detectForeground(g, rgb, bg, true(h, w), cfg);
tc.verifyFalse(any(fg(:)), 'diff 20 is below floor 25');
tc.verifyEqual(info.T, 25);
tc.verifyTrue(isnan(info.otsuT));

cfg.foreground.thresh_floor = 15;
fg = detectForeground(g, rgb, bg, true(h, w), cfg);
tc.verifyEqual(nnz(fg), 100, 'diff 20 is above floor 15');
end

function testFloorStopsOtsuOnEmptyRoad(tc)
% Only noise: Otsu alone would split the noise and mark about half of it.
h = 60; w = 60;
road = colorImage(h, w, [100 100 100]);
rng(2);
frame = road + repmat(uint8(randi([0 12], h, w)), 1, 1, 3);
[g, rgb] = asFrame(frame);
cfg = makeCfg(tc, struct('use_otsu', true, 'thresh_floor', 25, 'shadow_suppression', false));
[fg, info] = detectForeground(g, rgb, bgFromImage(road), true(h, w), cfg);
tc.verifyLessThan(info.otsuT, 25, 'Otsu picks a threshold inside the noise');
tc.verifyEqual(info.T, 25);
tc.verifyFalse(any(fg(:)));
end

function testOtsuRaisesThresholdAboveFloor(tc)
% A strong, clean vehicle: Otsu lands between noise and vehicle, above the floor.
h = 60; w = 60;
road = colorImage(h, w, [60 60 60]);
frame = road; frame(1:30, :, :) = 250;            % diff 190 on half the ROI
[g, rgb] = asFrame(frame);
cfg = makeCfg(tc, struct('use_otsu', true, 'thresh_floor', 25, 'shadow_suppression', false));
[fg, info] = detectForeground(g, rgb, bgFromImage(road), true(h, w), cfg);
tc.verifyGreaterThan(info.T, 25);
tc.verifyEqual(nnz(fg), 30 * 60);
end

function testHysteresisThresholdGrowsWeakParts(tc)
% Extension: a bright vehicle pushes Otsu's threshold high, so a dark
% vehicle on dark asphalt only passes where it is strongest. With
% hysteresis_threshold its weaker body, connected to that strong part, is
% kept; an isolated weak patch (noise) is not.
h = 80; w = 100;
road = colorImage(h, w, [60 60 60]);
frame = road;
frame(5:30, 5:40, :) = 250;                 % bright vehicle: diff 190 -> Otsu goes high
frame(45:70, 10:40, :) = 95;                % dark vehicle body: diff 35
frame(55:60, 20:30, :) = 160;               % its bright part (lights / windscreen): diff 100
frame(45:55, 70:90, :) = 95;                % isolated weak patch, same diff 35, no strong part
[g, rgb] = asFrame(frame);
bg = bgFromImage(road);
roi = true(h, w);
cfg = makeCfg(tc, struct('shadow_suppression', false));
tc.verifyFalse(cfg.foreground.hysteresis_threshold, 'off by default');
[plain, info] = detectForeground(g, rgb, bg, roi, cfg);
tc.verifyGreaterThan(info.T, 35, 'Otsu threshold above the dark body');
tc.verifyFalse(any(plain(45:54, 10:40), 'all'), 'SPEC: the dark body is missed');
cfg.foreground.hysteresis_threshold = true;
cfg.foreground.hysteresis_max_px = 0;          % unlimited for this case
grown = detectForeground(g, rgb, bg, roi, cfg);
tc.verifyTrue(all(grown(45:70, 10:40), 'all'), 'whole dark vehicle recovered');
tc.verifyFalse(any(grown(45:55, 70:90), 'all'), 'isolated weak patch stays out');
tc.verifyTrue(all(grown(5:30, 5:40), 'all'));
end

function testHysteresisGrowthLimit(tc)
% hysteresis_max_px bounds how far growth reaches from the strong part.
h = 40; w = 80;
road = colorImage(h, w, [60 60 60]);
frame = road;
frame(5:15, 5:20, :) = 250;                 % strong seed (also pushes Otsu up)
frame(18:22, 5:75, :) = 95;                 % long weak band, diff 35
frame(16:17, 5:20, :) = 95;                 % links the seed to the band
[g, rgb] = asFrame(frame);
bg = bgFromImage(road);
roi = true(h, w);
cfg = makeCfg(tc, struct('shadow_suppression', false, 'hysteresis_threshold', true));
tc.verifyEqual(cfg.foreground.hysteresis_max_px, 4, 'default limit');
cfg.foreground.hysteresis_max_px = 0;
unlimited = detectForeground(g, rgb, bg, roi, cfg);
tc.verifyTrue(all(unlimited(18:22, 5:75), 'all'), 'no limit: the whole band floods in');
cfg.foreground.hysteresis_max_px = 4;
limited = detectForeground(g, rgb, bg, roi, cfg);
tc.verifyTrue(all(limited(16:19, 5:20), 'all'), 'pixels next to the seed are added');
tc.verifyFalse(any(limited(18:22, 40:75), 'all'), 'growth stops about 4 px away');
end

% ===================================================== 9-10. shadows
function [g, rgb, bg, vehicle, shadowArea, dark] = shadowScene()
% Slightly warm road, a red vehicle, its cast shadow (same color, 60% as
% bright) and a very dark vehicle (about 15% of the road brightness).
h = 80; w = 120;
road = colorImage(h, w, [130 120 110]);
frame = road;
vehicle = false(h, w); vehicle(11:30, 11:40) = true;
shadowArea = false(h, w); shadowArea(31:45, 11:40) = true;
dark = false(h, w); dark(51:70, 71:100) = true;
frame(repmat(vehicle, 1, 1, 3)) = repmat(reshape(uint8([200 30 30]), 1, 1, 3), 20, 30);
frame(repmat(shadowArea, 1, 1, 3)) = round(0.6 * double(road(repmat(shadowArea, 1, 1, 3))));
frame(repmat(dark, 1, 1, 3)) = 20;
bg = bgFromImage(road);
[g, rgb] = asFrame(frame);
end

function testShadowSuppressionEnabled(tc)
[g, rgb, bg, vehicle, shadowArea, dark] = shadowScene();
cfg = makeCfg(tc, struct('shadow_suppression', true));
[fg, info] = detectForeground(g, rgb, bg, true(size(g)), cfg);
tc.verifyTrue(all(info.fgRaw(shadowArea)), 'shadow differs enough to be raw foreground');
tc.verifyTrue(all(info.shadow(shadowArea)), 'shadow pixels are flagged');
tc.verifyFalse(any(fg(shadowArea)), 'and removed');
tc.verifyTrue(all(fg(vehicle)), 'colored vehicle kept');
tc.verifyTrue(all(fg(dark)), 'dark vehicle kept');
end

function testShadowSuppressionDisabled(tc)
[g, rgb, bg, vehicle, shadowArea, dark] = shadowScene();
cfg = makeCfg(tc, struct('shadow_suppression', false));
[fg, info] = detectForeground(g, rgb, bg, true(size(g)), cfg);
tc.verifyTrue(all(fg(shadowArea)), 'shadow stays foreground when disabled');
tc.verifyTrue(all(fg(vehicle)));
tc.verifyTrue(all(fg(dark)));
tc.verifyFalse(any(info.shadow(:)));
end

function testDarkVehicleBoundary(tc)
% Gray vehicles on a gray road: below shadow_v_lo is kept; inside the
% [shadow_v_lo, shadow_v_hi] band it is indistinguishable from a shadow.
h = 40; w = 40;
road = colorImage(h, w, [120 120 120]);
bg = bgFromImage(road);
cfg = makeCfg(tc, struct('shadow_suppression', true));
box = false(h, w); box(11:30, 11:30) = true;
for c = [{36, true}; {60, false}]'   % ratio 0.30 kept, ratio 0.50 removed
    frame = road;
    frame(repmat(box, 1, 1, 3)) = c{1};
    [g, rgb] = asFrame(frame);
    fg = detectForeground(g, rgb, bg, true(h, w), cfg);
    tc.verifyEqual(all(fg(box)), c{2}, sprintf('gray vehicle at level %d', c{1}));
end
end

function testHueWrapAround(tc)
% Background hue near 1 (red-magenta), frame hue near 0 (red): the true
% hue difference is small, so a darker pixel is still a shadow.
h = 10; w = 10;
bgImg = im2uint8(hsv2rgb(repmat(reshape([0.99 0.5 0.8], 1, 1, 3), h, w)));
frImg = im2uint8(hsv2rgb(repmat(reshape([0.01 0.5 0.48], 1, 1, 3), h, w)));
bg = bgFromImage(bgImg);
cfg = makeCfg(tc, struct('shadow_suppression', true));
[fg, shadow] = removeShadows(true(h, w), frImg, bg, cfg);
tc.verifyTrue(all(shadow(:)));
tc.verifyFalse(any(fg(:)));
end

function testShadowOnlyAffectsForeground(tc)
[~, rgb, bg] = shadowScene();
cfg = makeCfg(tc, struct('shadow_suppression', true));
fgIn = false(size(rgb, 1), size(rgb, 2));
[fg, shadow] = removeShadows(fgIn, rgb, bg, cfg);
tc.verifyFalse(any(fg(:)));
tc.verifyFalse(any(shadow(:)), 'pixels not in fg are never flagged');
end

% ================================================== 13. invalid input
function testInvalidInputsAreRejected(tc)
cfg = makeCfg(tc);
h = 20; w = 20;
road = colorImage(h, w, [100 100 100]);
bg = bgFromImage(road);
[g, rgb] = asFrame(road);
roi = true(h, w);
id = 'traffic:foreground:badInput';
tc.verifyError(@() detectForeground(single(g), rgb, bg, roi, cfg), id);
tc.verifyError(@() detectForeground(g, rgb(1:10, :, :), bg, roi, cfg), id);
tc.verifyError(@() detectForeground(g, rgb, bgFromImage(road(1:10, :, :)), roi, cfg), id);
tc.verifyError(@() detectForeground(g, rgb, bg, double(roi), cfg), id);
tc.verifyError(@() detectForeground(g, rgb, bg, false(h, w), cfg), id);
tc.verifyError(@() detectForeground(g, rgb, struct('gray', 1), roi, cfg), id);
end
