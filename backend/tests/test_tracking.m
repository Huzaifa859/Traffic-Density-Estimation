function tests = test_tracking
%TEST_TRACKING Tests for splitVehicles, initTracker and trackVehicles (counting extension).
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_tracking.m'))"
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
function cfg = makeCfg(tc, s)
if nargin < 2, s = struct(); end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function L = boxes(h, w, rects)
% Label image with one label per [x y w h] rectangle (pixel units, 1-based).
L = zeros(h, w);
for k = 1:size(rects, 1)
    r = round(rects(k, :));
    L(max(1, r(2)):min(h, r(2) + r(4) - 1), max(1, r(1)):min(w, r(1) + r(3) - 1)) = k;
end
end

function trk = plainTracker(tc, lineY)
% Full-frame 200x300 road, horizontal count line at row lineY, no calibration.
cfg = makeCfg(tc, struct('counting', struct('enabled', true, 'line_x', [0 1], 'line_y', [lineY lineY] / 200)));
trk = initTracker(cfg, true(200, 300), []);
end

function [u, v] = project(X, Z)
% The camera of test_calibration: 10 m up, 15 degrees down, f = 500 px.
F = 500; cx = 320.5; cy = 180.5; hc = 10; th = deg2rad(15);
yc = hc * cos(th) - Z * sin(th);
zc = hc * sin(th) + Z * cos(th);
u = cx + F * X ./ zc;
v = cy + F * yc ./ zc;
end

function cfg = calibratedCfg(tc)
[u, v] = project([-1.75 1.75 1.75 -1.75], [20 20 29 29]);
[ru, rv] = project([-7.5 7.5 7.5 -7.5], [15 15 60 60]);
s = struct('roi', struct('x', (ru - 0.5) / 640, 'y', (rv - 0.5) / 360), ...
    'calibration', struct('enabled', true, 'x', (u - 0.5) / 640, 'y', (v - 0.5) / 360, ...
        'width_m', 3.5, 'length_m', 9, 'max_distance_m', 0), ...
    'counting', struct('enabled', true, 'line_x', [0 1], 'line_y', [0.6 0.6]));
cfg = makeCfg(tc, s);
end

% ------------------------------------------------------------ splitting
function testTouchingVehiclesAreSplit(tc)
[X, Y] = meshgrid(1:120, 1:60);
fg = hypot(X - 35, Y - 30) <= 14 | hypot(X - 75, Y - 30) <= 14;
fg(27:33, 35:75) = true;                       % a narrow neck joins them
tc.verifyEqual(max(bwlabel(fg), [], 'all'), 1);
[L, n] = splitVehicles(fg, [], 3);
tc.verifyEqual(n, 2);
tc.verifyNotEqual(L(30, 35), L(30, 75));
tc.verifyEqual(nnz(L), nnz(fg), 'AbsTol', 60, 'only the watershed ridge is lost');
end

function testLongTruckStaysWhole(tc)
fg = false(60, 160); fg(20:41, 20:139) = true;   % 120 x 22, one ridge
[~, n] = splitVehicles(fg, [], 3);
tc.verifyEqual(n, 1);
end

function testDepthZeroOnlyLabels(tc)
fg = false(40, 40); fg(5:15, 5:15) = true; fg(25:35, 25:35) = true;
[L, n] = splitVehicles(fg, [], 0);
tc.verifyEqual(n, 2);
tc.verifyEqual(L, bwlabel(fg, 8));
end

% ------------------------------------------------------------ tracking
function testVehicleCrossingTheLineIsCountedOnce(tc)
trk = plainTracker(tc, 100);
for k = 0:19                                    % 8 px per frame downwards
    L = boxes(200, 300, [140, 20 + 8 * k, 24, 16]);
    [trk, out] = trackVehicles(trk, L, [], 50, 0.1 * k);
end
tc.verifyEqual([out.towards, out.away], [1 0]);
tc.verifyEqual(trk.tracks(1).id, 1, 'one track all the way');
tc.verifyEqual(out.in_view, 1);
tc.verifyTrue(out.tracks(1).counted);
end

function testDirectionsAndParkedVehicle(tc)
trk = plainTracker(tc, 100);
for k = 0:19
    L = boxes(200, 300, [40, 170 - 8 * k, 24, 16; ...    % up the image: away
                         240, 60, 24, 16]);              % parked across nothing
    [trk, out] = trackVehicles(trk, L, [], 50, 0.1 * k);
end
tc.verifyEqual([out.towards, out.away], [0 1]);
tc.verifyEqual(out.counted, 1);
tc.verifyTrue(isnan(out.speed_kmh), 'no calibration, no speed');
tc.verifyTrue(isnan(out.density_per_km));
end

function testNeighboursKeepTheirIds(tc)
trk = plainTracker(tc, 190);
for k = 0:9
    L = boxes(200, 300, [100, 20 + 6 * k, 30, 20; 136, 26 + 6 * k, 30, 20]);
    [trk, ~] = trackVehicles(trk, L, [], 50, 0.1 * k);
end
x = arrayfun(@(t) t.p(1), trk.tracks);
[~, order] = sort(x);
tc.verifyEqual([trk.tracks(order).id], [1 2]);
tc.verifyEqual([trk.tracks.hits], [10 10]);
end

function testShortGapIsBridgedAndJumpResets(tc)
trk = plainTracker(tc, 150);
for k = [0:4, 7:9]                              % unseen for two frames
    L = boxes(200, 300, [140, 20 + 8 * k, 24, 16]);
    [trk, ~] = trackVehicles(trk, L, [], 50, 0.1 * k);
end
tc.verifyEqual(numel(trk.tracks), 1);
tc.verifyEqual(trk.tracks(1).id, 1);
trk.counts = [5 2];
[trk, out] = trackVehicles(trk, boxes(200, 300, [140, 20, 24, 16]), [], 50, 0.2);   % back in time
tc.verifyEqual(trk.tracks(1).id, 2, 'tracks start afresh');
tc.verifyEqual(out.counted, 7, 'counts are kept');
end

function testFlowPerMinute(tc)
trk = plainTracker(tc, 100);
t = 0;
for car = 1:4                                   % one car every 3 s for 12 s
    for k = 0:29
        L = boxes(200, 300, [140, 10 + 6 * k, 24, 16]);
        if k > 25, L = zeros(200, 300); end
        [trk, out] = trackVehicles(trk, L, [], 50, t);
        t = t + 0.1;
    end
end
tc.verifyEqual(out.counted, 4);
tc.verifyEqual(out.flow_per_min, 4 / (t - 0.1) * 60, 'RelTol', 1e-9);
end

function testSpeedAndDensityWithCalibration(tc)
cfg = calibratedCfg(tc);
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
trk = state.trk;
tc.verifyEqual(trk.roadKm, 0.045, 'RelTol', 0.03, 'the road area spans Z 15..60 m');
dt = 1 / 12.5;
for k = 0:30                                    % 25 m/s = 90 km/h away from the camera
    Z = 18 + 25 * k * dt;
    [u, v] = project(0, Z);
    [~, vTop] = project(0, Z + 4.5);
    wpx = 500 * 1.8 / (10 * sin(deg2rad(15)) + Z * cos(deg2rad(15)));
    L = boxes(360, 640, [u - wpx / 2 + 0.5, vTop + 0.5, wpx, v - vTop]);
    [trk, out] = trackVehicles(trk, L, state.scale, 30, k * dt);
end
tc.verifyEqual(out.away, 1);
tc.verifyEqual(out.speed_kmh, 90, 'RelTol', 0.04);
tc.verifyEqual(out.tracks(1).kmh, 90, 'RelTol', 0.04);
tc.verifyEqual(out.density_per_km, 1 / trk.roadKm, 'RelTol', 1e-9);
end

function testCountingOffByDefault(tc)
cfg = makeCfg(tc);
tc.verifyFalse(cfg.counting.enabled);
state = initState(cfg, makeRoiMask(cfg, 120, 160));
tc.verifyFalse(state.trk.enabled);
end

function testBadCountLineIsRejected(tc)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{"counting":{"line_x":[0.5,0.5],"line_y":[0.5,0.5]}}'); fclose(fid);
tc.verifyError(@() loadConfig(p), 'traffic:config:badValue');
end
