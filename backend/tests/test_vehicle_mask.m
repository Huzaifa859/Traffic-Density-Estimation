function tests = test_vehicle_mask
%TEST_VEHICLE_MASK Tests for the color detection method (foreground.model = 'color', vehicleMask).
%   Synthetic frames through processFrame, in the motorway video's colors:
%   dark bluish asphalt, cars with windows and lamps, shadows that keep the
%   road's color, patches of sun.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_vehicle_mask.m'))"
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
function c = ROAD
c = [55 64 82];
end

function cfg = makeCfg(tc, w, foreground)
if nargin < 3, foreground = struct(); end
foreground.model = 'color';
s = struct('preprocess', struct('median_k', 1, 'contrast', 'none', 'blur_sigma', 0), ...
    'proc', struct('width', w, 'frame_step', 1), 'foreground', foreground);
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function img = emptyRoad(h, w)
% Asphalt with a little noise (the same in every call).
rng(1);
img = box(zeros(h, w, 3, 'uint8'), 1:h, 1:w, ROAD);
img = uint8(double(img) + 1.5 * randn(h, w, 3));
end

function img = box(img, rows, cols, rgb)
img(rows, cols, :) = repmat(reshape(uint8(rgb), 1, 1, 3), numel(rows), numel(cols));
end

function img = scaleBy(img, m, k)
% Light: the pixels of m times k (one factor, or one per channel).
for c = 1:3
    ch = img(:, :, c);
    ch(m) = uint8(double(ch(m)) * k(min(c, numel(k))));
    img(:, :, c) = ch;
end
end

function bg = makeBg(road)
[h, w, ~] = size(road);
bg = struct('gray', single(rgb2gray(road)), 'rgb', single(road), 'var', ones(h, w, 'single'), ...
    'nFrames', 1, 'requestedFrames', 1, 'builtAt', 0);
end

function fg = run(tc, road, frame, roi, foreground)
[h, w, ~] = size(road);
if nargin < 4 || isempty(roi), roi = true(h, w); end
if nargin < 5, foreground = struct(); end
cfg = makeCfg(tc, w, foreground);
[~, ~, r] = processFrame(frame, makeBg(road), roi, initState(cfg, roi), cfg, 0);
fg = r.fg;
end

function [img, car] = blackCar(img, r, c)
% A black car seen from behind, 40 rows by 50 columns with its top left
% pixel at (r, c): the roof reflects the sky, the rest is dark, the bumper
% and sides are exactly the road's color in shadow. Harder than the real
% ones, whose panels are never that even.
car = false(size(img, 1), size(img, 2));
car(r:r + 39, c:c + 49) = true;
body = uint8(0.62 * ROAD);
img = box(img, r:r + 39, c:c + 49, body);
img = box(img, r:r + 7, c:c + 49, [120 135 160]);            % roof
img = box(img, r + 8:r + 17, c + 5:c + 44, [14 14 20]);      % rear window
img = box(img, r + 20:r + 25, [c + 1:c + 6, c + 43:c + 48], [190 30 40]);   % lamps
img = box(img, r + 24:r + 28, c + 18:c + 31, [210 180 60]);  % number plate
img = box(img, r + 34:r + 39, [c:c + 7, c + 42:c + 49], [10 10 12]);        % wheels
end

% --------------------------------------------------------------- tests
function testBlackCarIsFoundWhole(tc)
road = emptyRoad(160, 220);
[frame, car] = blackCar(road, 60, 80);
fg = run(tc, road, frame);
tc.verifyGreaterThan(mean(fg(car)), 0.85, 'bumper, sides and window included');
tc.verifyLessThan(nnz(fg & ~imdilate(car, true(5))), 20, 'no road');
end

function testTodaysMaskMissesPartOfIt(tc)
% The reason for the method: the SPEC mask loses the dark parts.
road = emptyRoad(160, 220);
[frame, car] = blackCar(road, 60, 80);
cfg = makeCfg(tc, 220);
cfg.foreground.model = 'global';
roi = true(160, 220);
[~, ~, r] = processFrame(frame, makeBg(road), roi, initState(cfg, roi), cfg, 0);
tc.verifyLessThan(mean(r.fg(car)), 0.7);
end

function testShadowOnTheRoadStaysOut(tc)
road = emptyRoad(160, 240);
shadow = false(160, 240);
shadow(80:108, 30:99) = true;                       % longer than the car, touching it
frame = scaleBy(road, shadow, 0.72);
[frame, car] = blackCar(frame, 60, 100);
shadow = shadow & ~imdilate(car, true(13));
fg = run(tc, road, frame);
tc.verifyLessThan(mean(fg(shadow)), 0.05);
tc.verifyGreaterThan(mean(fg(car)), 0.85);
end

function testShadowStaysWhenSuppressionIsOff(tc)
road = emptyRoad(120, 160);
shadow = false(120, 160);
shadow(40:79, 40:109) = true;
frame = scaleBy(road, shadow, 0.55);
tc.verifyLessThan(mean(reshape(run(tc, road, frame), [], 1)), 0.01);
fg = run(tc, road, frame, [], struct('shadow_suppression', false));
tc.verifyGreaterThan(mean(fg(shadow)), 0.95);
end

function testPatchOfSunIsNotAVehicle(tc)
% Warm light on part of the road, 35% brighter in red and 8% in blue.
road = emptyRoad(120, 200);
patch = false(120, 200);
patch(50:74, 60:129) = true;
soft = imgaussfilt(double(patch), 3);
frame = uint8(double(road) .* (1 + soft .* reshape([0.35 0.19 0.08], 1, 1, 3)));
tc.verifyEqual(nnz(run(tc, road, frame)), 0);
end

function testRoadBetweenTwoCarsStaysOut(tc)
road = emptyRoad(160, 260);
[frame, carA] = blackCar(road, 60, 60);
[frame, carB] = blackCar(frame, 60, 119);           % 9 columns of empty road between them
gap = false(160, 260);
gap(62:97, 112:116) = true;
fg = run(tc, road, frame);
tc.verifyGreaterThan(mean(fg(carA | carB)), 0.85);
tc.verifyLessThan(mean(fg(gap)), 0.1);
end

function testLaneLineMovedByAPixelIsIgnored(tc)
road = emptyRoad(120, 160);
moved = road;
road = box(road, 1:120, 70:73, [200 205 210]);
moved = box(moved, 1:120, 71:74, [200 205 210]);
tc.verifyEqual(nnz(run(tc, road, moved)), 0);
end

function testWindowTheColorOfTheRoadIsFilled(tc)
% A notch that nothing in the picture tells from road: only the outline does.
road = emptyRoad(160, 220);
frame = box(road, 60:99, 80:129, [215 220 225]);
notch = false(160, 220);
notch(72:83, 80:95) = true;                         % open to the side, so not a hole
frame(repmat(notch, 1, 1, 3)) = road(repmat(notch, 1, 1, 3));
fg = run(tc, road, frame);
tc.verifyGreaterThan(mean(fg(notch)), 0.95);
end

function testWindowCutByTheBottomEdgeIsFilled(tc)
% A car leaving at the bottom: its rear window, the color of the road, is
% open to the edge of the picture.
road = emptyRoad(160, 220);
frame = box(road, 110:160, 80:139, [215 220 225]);
frame = box(frame, 111:116, 84:135, [40 40 50]);
window = false(160, 220);
window(125:160, 90:129) = true;
frame(repmat(window, 1, 1, 3)) = road(repmat(window, 1, 1, 3));
fg = run(tc, road, frame);
tc.verifyGreaterThan(mean(fg(window)), 0.95);
end

function testTwoCarsAtTheBottomEdgeStaySeparate(tc)
road = emptyRoad(160, 260);
[frame, carA] = blackCar(road, 121, 60);
[frame, carB] = blackCar(frame, 121, 140);
fg = run(tc, road, frame);
gap = false(160, 260);
gap(122:160, 114:136) = true;
tc.verifyGreaterThan(mean(fg(carA | carB)), 0.85);
tc.verifyEqual(nnz(fg & gap), 0);
end

function testNothingOutsideTheRoadArea(tc)
road = emptyRoad(160, 220);
frame = blackCar(road, 60, 80);
roi = false(160, 220);
roi(1:80, :) = true;
fg = run(tc, road, frame, roi);
tc.verifyTrue(any(fg(:)));
tc.verifyFalse(any(fg(~roi)));
end

function testEmptyRoadGivesNothing(tc)
road = emptyRoad(120, 160);
rng(2);
noisy = uint8(double(road) + 2 * randn(120, 160, 3));
tc.verifyEqual(nnz(run(tc, road, noisy)), 0);
end

function testHigherThresholdFindsLess(tc)
road = emptyRoad(160, 220);
frame = box(road, 60:99, 80:129, double(ROAD) + [40 5 -20]);   % a dull red box
frame = box(frame, 66:75, 88:121, [14 14 20]);
tc.verifyGreaterThan(nnz(run(tc, road, frame, [], struct('color_thresh', 12))), 1500);
tc.verifyLessThan(nnz(run(tc, road, frame, [], struct('color_thresh', 60))), 1500);
end

function testInfoDescribesTheStages(tc)
road = emptyRoad(160, 240);
shadow = false(160, 240);
shadow(80:108, 30:99) = true;
[frame, car] = blackCar(scaleBy(road, shadow, 0.72), 60, 100);
cfg = makeCfg(tc, 240);
roi = true(160, 240);
[fg, info] = vehicleMask(frame, makeBg(road), roi, initState(cfg, roi), cfg);
tc.verifyClass(fg, 'logical');
tc.verifySize(fg, [160 240]);
tc.verifyClass(info.diff, 'uint8');
tc.verifyEqual(info.T, 12);
tc.verifyFalse(any(info.shadow(:) & ~info.fgRaw(:)), 'light is part of what changed');
tc.verifyGreaterThan(mean(info.shadow(shadow & ~imdilate(car, true(7)))), 0.8);
end

function testOffByDefault(tc)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{}'); fclose(fid);
cfg = loadConfig(p);
tc.verifyEqual(cfg.foreground.model, 'global');
tc.verifyEqual(cfg.foreground.color_thresh, 12);
end

function testBadInputsAreRejected(tc)
road = emptyRoad(40, 60);
cfg = makeCfg(tc, 60);
roi = true(40, 60);
state = initState(cfg, roi);
bg = makeBg(road);
tc.verifyError(@() vehicleMask(road(:, :, 1), bg, roi, state, cfg), 'traffic:foreground:badInput');
tc.verifyError(@() vehicleMask(road, makeBg(road(1:20, :, :)), roi, state, cfg), 'traffic:foreground:badInput');
tc.verifyError(@() vehicleMask(road, bg, false(40, 60), state, cfg), 'traffic:foreground:badInput');
tc.verifyError(@() vehicleMask(road, bg, roi, struct('scale', 1), cfg), 'traffic:foreground:badInput');
end
