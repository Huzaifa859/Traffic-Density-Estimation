function tests = test_calibration
%TEST_CALIBRATION Tests for the camera calibration extension (groundMap).
%   A simulated pinhole camera 10 m above a flat road, tilted 15 degrees
%   down, gives exact image positions for road points. The calibration
%   rectangle is one 3.5 m by 9 m lane section 20 m to 29 m in front of it.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_calibration.m'))"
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
function [u, v] = project(X, Z)
% Pixel coordinates (centres at integers) of road point X across, Z along.
[F, cx, cy, hc, th] = camera();
xc = X;
yc = hc * cos(th) - Z * sin(th);
zc = hc * sin(th) + Z * cos(th);
u = cx + F * xc ./ zc;
v = cy + F * yc ./ zc;
end

function [u, v] = project3(X, Y, Z)
% Pixel coordinates of a point Y metres above the road.
[F, cx, cy, hc, th] = camera();
yc = (hc - Y) * cos(th) - Z * sin(th);
zc = (hc - Y) * sin(th) + Z * cos(th);
u = cx + F * X ./ zc;
v = cy + F * yc ./ zc;
end

function m = boxMask(z0)
% Image of a 4.5 m x 1.8 m x 1.5 m vehicle box standing on the road from
% Z = z0 to z0 + 4.5, centred on X = 0.
[X, Y, Z] = ndgrid([-0.9 0.9], [0 1.5], z0 + [0 4.5]);
[u, v] = project3(X(:), Y(:), Z(:));
k = convhull(u, v);
m = poly2mask(u(k), v(k), 360, 640);
end

function [F, cx, cy, hc, th] = camera()
F = 500; cx = 320.5; cy = 180.5; hc = 10; th = deg2rad(15);
end

function [x, y] = frac(u, v)
% Pixel coordinates to the fractions config.json uses (makeRoiMask mapping).
x = (u - 0.5) / 640;
y = (v - 0.5) / 360;
end

function cfg = makeCfg(tc, extra)
% Calibration on the lane section X -1.75..1.75, Z 20..29; road area
% polygon X -7.5..7.5 from the bottom of the frame to Z = 150.
[u, v] = project([-1.75 1.75 1.75 -1.75], [20 20 29 29]);
[cx_, cy_] = frac(u, v);
[ru, rv] = project([-7.5 7.5 7.5 -7.5], [15 15 150 150]);
[rx, ry] = frac(ru, rv);
s = struct( ...
    'roi', struct('x', min(max(rx, 0), 1), 'y', min(max(ry, 0), 1)), ...
    'calibration', struct('enabled', true, 'x', cx_, 'y', cy_, ...
        'width_m', 3.5, 'length_m', 9, 'max_distance_m', 0));
if nargin > 1
    s = mergeInto(s, extra);
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function s = mergeInto(s, extra)
for f = fieldnames(extra)'
    if isstruct(extra.(f{1})) && isfield(s, f{1})
        s.(f{1}) = mergeInto(s.(f{1}), extra.(f{1}));
    else
        s.(f{1}) = extra.(f{1});
    end
end
end

function verifyConfigError(tc, calib, pattern)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(struct('calibration', calib))); fclose(fid);
try
    loadConfig(p);
    tc.verifyFail('loadConfig accepted a bad calibration');
catch e
    tc.verifyEqual(e.identifier, 'traffic:config:badValue');
    tc.verifyNotEmpty(regexp(e.message, pattern, 'once'), e.message);
end
end

% --------------------------------------------------------------- tests
function testCalibrationCornersMapToTheRectangle(tc)
cfg = makeCfg(tc);
g = groundMap(cfg, 360, 640);
px = 0.5 + cfg.calibration.x * 640;
py = 0.5 + cfg.calibration.y * 360;
q = g.H * [px'; py'; ones(1, 4)];
q = q(1:2, :) ./ q(3, :);
tc.verifyEqual(q', [0 0; 3.5 0; 3.5 9; 0 9], 'AbsTol', 1e-9);
end

function testEveryRoadPixelGetsItsTrueRoadPosition(tc)
cfg = makeCfg(tc);
g = groundMap(cfg, 360, 640);
% Road points spread over the visible road, far beyond the rectangle too.
[X, Z] = meshgrid(-6:3:6, [16 25 40 80 140]);
[u, v] = project(X, Z);
q = g.H * [u(:)'; v(:)'; ones(1, numel(u))];
q = q(1:2, :) ./ q(3, :);
tc.verifyEqual(q(1, :)', X(:) + 1.75, 'AbsTol', 1e-6);
tc.verifyEqual(q(2, :)', Z(:) - 20, 'AbsTol', 1e-6);
% The per-pixel grids agree with H at pixel centres.
tc.verifyEqual(g.V(300, 100), [0 1 0] * g.H * [100; 300; 1] / ([0 0 1] * g.H * [100; 300; 1]), 'AbsTol', 1e-9);
end

function testHorizonPixelsAreNotRoad(tc)
cfg = makeCfg(tc);
g = groundMap(cfg, 360, 640);
[F, ~, cy, ~, th] = camera();
horizon = cy - F * tan(th);                 % about row 46.5
tc.verifyFalse(any(g.valid(1:floor(horizon), :), 'all'));
tc.verifyTrue(all(g.valid(ceil(horizon) + 1:end, :), 'all'));
tc.verifyTrue(all(g.area(~g.valid) == 0));
tc.verifyTrue(all(isinf(g.mpp(~g.valid))));
end

function testSameRoadAreaGetsTheSameWeightNearAndFar(tc)
cfg = makeCfg(tc);
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
tc.verifyEqual(state.occ.mode, 'ground');
% A 3 m x 6 m patch near (Z 20..26) and far (Z 50..56): the pixel counts
% differ almost ten times, the road areas must not.
areas = zeros(1, 2);
pixels = zeros(1, 2);
for k = 1:2
    z0 = [20 50];
    [u, v] = project([-1.5 1.5 1.5 -1.5], z0(k) + [0 0 6 6]);
    m = poly2mask(u, v, 360, 640) & roi;
    areas(k) = sum(state.ground.area(m));
    pixels(k) = nnz(m);
end
tc.verifyGreaterThan(pixels(1) / pixels(2), 8);        % about 9.7 times
tc.verifyEqual(areas, [18 18], 'RelTol', 0.08);   % rasterising a 10-row patch
% Occupancy is that area over the road area of the ROI in m^2.
[u, v] = project([-1.5 1.5 1.5 -1.5], [20 20 26 26]);
fg = poly2mask(u, v, 360, 640);
occ = computeOccupancy(fg, roi, state, cfg);
tc.verifyEqual(occ, 100 * sum(double(state.occ.weights(fg & roi))) / state.occ.weightSum, 'RelTol', 1e-6);
end

function testCameraIsRecoveredFromTheCalibration(tc)
cfg = makeCfg(tc);
g = groundMap(cfg, 360, 640);
tc.verifyTrue(g.cam.ok);
tc.verifyEqual(g.cam.f, 500, 'RelTol', 1e-4);
tc.verifyEqual(g.cam.height, 10, 'RelTol', 1e-4);
tc.verifyEqual([g.cam.footU g.cam.footV], [1.75 -20], 'AbsTol', 1e-3, 'road point X = 0, Z = 0');
tc.verifyEqual(g.cam.hfov, 2 * atand(320 / 500), 'RelTol', 1e-4);
[~, v] = project(0, 40);
tc.verifyEqual(g.dist(round(v), 321), 40, 'RelTol', 0.02);
end

function testBoxVehicleCountsAsItsFootprintNearAndFar(tc)
% The image of a 3D vehicle covers more road than it stands on, the more
% so the farther it is. With the footprint correction it counts as about
% its 8.1 m^2 footprint near and far; plain road area overcounts far away.
cfg = makeCfg(tc);
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
near = boxMask(20) & roi;
far = boxMask(70) & roi;
corrected = [sum(double(state.occ.weights(near))), sum(double(state.occ.weights(far)))];
plain = [sum(state.ground.area(near)), sum(state.ground.area(far))];
tc.verifyEqual(corrected, [8.1 8.1], 'RelTol', 0.25);
tc.verifyEqual(corrected(2) / corrected(1), 1, 'RelTol', 0.2);
tc.verifyGreaterThan(plain(2) / plain(1), 1.8);
off = makeCfg(tc, struct('calibration', struct('height_correction', false)));
s2 = initState(off, roi);
tc.verifyEqual(s2.occ.weights, single(s2.ground.area));
tc.verifyEqual(s2.occ.weightSum, state.occ.weightSum, 'the road area is the same either way');
end

function testRoadAreaOfTheRoiIsInSquareMetres(tc)
cfg = makeCfg(tc);
[ru, rv] = project([-7.5 7.5 7.5 -7.5], [20 20 60 60]);
[cfg.roi.x, cfg.roi.y] = frac(ru(:), rv(:));
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
tc.verifyEqual(state.occ.weightSum, 15 * 40, 'RelTol', 0.03);
end

function testDistanceLimitCutsTheFarRoad(tc)
cfg = makeCfg(tc, struct('calibration', struct('max_distance_m', 50)));
roi = makeRoiMask(cfg, 360, 640);
g = groundMap(cfg, 360, 640);
near = min(g.V(roi));
tc.verifyLessThanOrEqual(max(g.V(roi)), near + 50);
tc.verifyGreaterThan(max(g.V(roi)), near + 49);
none = makeCfg(tc);
tc.verifyGreaterThan(nnz(makeRoiMask(none, 360, 640)), nnz(roi));
end

function testRoadAreaAboveTheHorizonIsAnError(tc)
cfg = makeCfg(tc);
cfg.roi.x = [0.1; 0.9; 0.9; 0.1];
cfg.roi.y = [0.02; 0.02; 0.1; 0.1];          % rows 7..36, all above row 46.5
tc.verifyError(@() makeRoiMask(cfg, 360, 640), 'traffic:roi:empty');
end

function testCalibratedScaleShrinksWithDistance(tc)
cfg = makeCfg(tc, struct('morphology', struct('distance_scaling', true)));
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
rows = find(any(roi, 2));
s = state.scale(rows);
tc.verifyEqual(max(s), 1, 'AbsTol', 1e-12);
tc.verifyEqual(s(end), 1, 'AbsTol', 1e-12, 'the nearest (lowest) road row is the reference');
tc.verifyTrue(all(diff(s) >= -1e-12), 'apparent size grows towards the camera');
% A pinhole camera: apparent size is inversely proportional to depth.
[~, vNear] = project(0, 15);
[~, vFar] = project(0, 60);
[~, ~, ~, hc, th] = camera();
depth = @(Z) hc * sin(th) + Z * cos(th);
tc.verifyEqual(state.scale(round(vFar)) / state.scale(round(vNear)), depth(15) / depth(60), 'RelTol', 0.05);
end

function testCalibrationWinsOverLinearPerspective(tc)
cfg = makeCfg(tc, struct('perspective', struct('enabled', true)));
state = initState(cfg, makeRoiMask(cfg, 360, 640));
tc.verifyEqual(state.occ.mode, 'ground');
tc.verifyEqual(occupancyMode(cfg), 'ground');
end

function testChangedCalibrationIsAStaleState(tc)
cfg = makeCfg(tc);
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
other = cfg;
other.calibration.width_m = 3.7;
tc.verifyError(@() computeOccupancy(false(360, 640), roi, state, other), 'traffic:occupancy:staleState');
off = cfg;
off.calibration.enabled = false;
tc.verifyError(@() computeOccupancy(false(360, 640), roi, state, off), 'traffic:occupancy:staleState');
end

function testBadCalibrationPointsAreRejected(tc)
base = struct('enabled', true, 'x', [0.4 0.6 0.55 0.45], 'y', [0.9 0.9 0.65 0.65]);
crossed = base; crossed.x = [0.4 0.6 0.45 0.55];
verifyConfigError(tc, crossed, 'in order');
upside = base; upside.y = [0.65 0.65 0.9 0.9];
verifyConfigError(tc, upside, 'near edge');
flat = base; flat.y = [0.9 0.9 0.9 0.9];
verifyConfigError(tc, flat, 'no area');
three = base; three.x = [0.4 0.6 0.55];
verifyConfigError(tc, three, 'exactly 4 points');
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{"calibration":{"width_m":0}}'); fclose(fid);
tc.verifyError(@() loadConfig(p), 'traffic:config:outOfRange');
end

function testOffByDefault(tc)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{}'); fclose(fid);
cfg = loadConfig(p);
tc.verifyFalse(cfg.calibration.enabled);
state = initState(cfg, makeRoiMask(cfg, 360, 640));
tc.verifyEqual(state.occ.mode, 'none');
tc.verifyEmpty(state.ground);
end
