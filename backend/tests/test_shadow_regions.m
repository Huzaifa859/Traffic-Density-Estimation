function tests = test_shadow_regions
%TEST_SHADOW_REGIONS Tests for the foreground.shadow_regions extension (shadowRegions).
%   Synthetic frames through processFrame: a car with a long, speckled
%   shadow (part of it fails the per-pixel test, as real evening shadows
%   do), a truck whose shaded side is shadow-coloured, and shadows on grey
%   road where the hue test cannot work.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_shadow_regions.m'))"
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

% ------------------------------------------------------------- helpers
function cfg = makeCfg(tc, on, width)
if nargin < 3, width = 640; end
s = struct('preprocess', struct('median_k', 1, 'contrast', 'none', 'blur_sigma', 0), ...
    'proc', struct('width', width, 'frame_step', 1), ...
    'foreground', struct('shadow_regions', on, 'use_otsu', false));   % fixed floor: shadows are raw foreground, as on video
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function img = fill(img, rows, cols, rgb)
img(rows, cols, :) = repmat(reshape(uint8(rgb), 1, 1, 3), numel(rows), numel(cols));
end

function fg = run(tc, road, frame, on)
% One frame through processFrame against a background of the empty road.
[h, w, ~] = size(road);
cfg = makeCfg(tc, on, w);
roi = true(h, w);
g = rgb2gray(road);
bg = struct('gray', single(g), 'rgb', single(road), 'var', ones(h, w, 'single'), ...
    'nFrames', 1, 'requestedFrames', 1, 'builtAt', 0);
state = initState(cfg, roi);
[~, ~, r] = processFrame(frame, bg, roi, state, cfg, 0);
fg = r.fg;
end

function [road, frame, car, shadow] = carWithShadow(roadRgb, shadowA, shadowB)
% A white car (dark windows) and a long shadow to its left; 40% of the
% shadow pixels have colour shadowB instead of shadowA, in fixed random
% patches.
h = 120; w = 200;
road = fill(zeros(h, w, 3, 'uint8'), 1:h, 1:w, roadRgb);
frame = road;
shadow = false(h, w); shadow(50:79, 20:85) = true;
rng(3);
field = imgaussfilt(rand(h, w), 3);                 % patches a few pixels across, as on video
speckle = shadow & field > quantile(field(shadow), 0.6);
frame = paint(frame, shadow & ~speckle, shadowA);
frame = paint(frame, speckle, shadowB);
car = false(h, w); car(40:69, 80:129) = true;
frame = fill(frame, 40:69, 80:129, [230 230 230]);
frame = fill(frame, 44:50, 88:121, [40 40 45]);
frame = fill(frame, 60:65, 90:119, [40 40 45]);
shadow = shadow & ~car;
end

function img = paint(img, m, rgb)
for k = 1:3
    ch = img(:, :, k);
    ch(m) = rgb(k);
    img(:, :, k) = ch;
end
end

% --------------------------------------------------------------- tests
function testSpeckledShadowIsRemovedAndNotRefilled(tc)
% Warm road (saturation 0.31); shadowA passes the HSV test, shadowB (a
% bluish shadow, as under skylight) fails it on hue.
[road, frame, car, shadow] = carWithShadow([130 110 90], [78 66 54], [60 58 62]);
before = run(tc, road, frame, false);
after = run(tc, road, frame, true);
tc.verifyGreaterThan(mean(before(shadow)), 0.3, 'per-pixel test plus cleanup leave much of the shadow');
tc.verifyLessThan(mean(after(shadow)), 0.05, 'whole shadow region removed');
tc.verifyGreaterThan(mean(after(car)), 0.95, 'the car stays, windows included');
end

function testShadeSideBetweenRoofAndWheelsIsKept(tc)
% A truck seen from the side: white roof strip, side panel in the road's
% colour darkened (exactly what the shadow test flags), black chassis.
h = 120; w = 220;
road = fill(zeros(h, w, 3, 'uint8'), 1:h, 1:w, [130 110 90]);
frame = road;
frame = fill(frame, 20:27, 60:160, [235 235 235]);
frame = fill(frame, 28:55, 60:160, [78 66 54]);
frame = fill(frame, 56:62, 60:160, [20 20 20]);
truck = false(h, w); truck(20:62, 60:160) = true;
fg = run(tc, road, frame, true);
tc.verifyGreaterThan(mean(fg(truck)), 0.9);
end

function testShadowOnGreyRoadIsRemoved(tc)
% Grey road: hue means nothing, the HSV test misses a bluish shadow, the
% colour-direction test finds it.
h = 120; w = 200;
road = fill(zeros(h, w, 3, 'uint8'), 1:h, 1:w, [120 120 122]);
frame = road;
frame = fill(frame, 40:79, 30:89, [60 62 72]);
frame = fill(frame, 40:69, 90:139, [230 230 230]);
shadow = false(h, w); shadow(40:79, 30:89) = true;
before = run(tc, road, frame, false);
after = run(tc, road, frame, true);
tc.verifyGreaterThan(mean(before(shadow)), 0.8);
tc.verifyLessThan(mean(after(shadow)), 0.05);
car = false(h, w); car(40:69, 90:139) = true;
tc.verifyGreaterThan(mean(after(car)), 0.95);
end

function testSmallGreyPatchIsNotTakenForShadow(tc)
% A dark bumper-sized patch of the same colour on grey road stays: road
% shadows are large.
h = 120; w = 200;
road = fill(zeros(h, w, 3, 'uint8'), 1:h, 1:w, [120 120 122]);
frame = road;
frame = fill(frame, 40:69, 90:139, [230 230 230]);
frame = fill(frame, 70:75, 100:129, [60 62 72]);
patch = false(h, w); patch(70:75, 100:129) = true;
fg = run(tc, road, frame, true);
tc.verifyGreaterThan(mean(fg(patch)), 0.9);
end

function testOffByDefault(tc)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{}'); fclose(fid);
cfg = loadConfig(p);
tc.verifyFalse(cfg.foreground.shadow_regions);
end

function testNothingToDoOnAnEmptyMask(tc)
cfg = makeCfg(tc, true, 60);
roi = true(40, 60);
state = initState(cfg, roi);
img = zeros(40, 60, 3, 'uint8');
bg = struct('gray', zeros(40, 60, 'single'), 'rgb', zeros(40, 60, 3, 'single'));
[sh, keep] = shadowRegions(false(40, 60), false(40, 60), img, bg, state, cfg);
tc.verifyFalse(any(sh(:)) || any(keep(:)));
end
