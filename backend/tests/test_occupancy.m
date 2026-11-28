function tests = test_occupancy
%TEST_OCCUPANCY Tests for computeOccupancy and the perspective weights in initState.
%   Includes the SPEC section 10 check: synthetic frames with rectangles of
%   known area, run through the detection pipeline, give occupancy within
%   1% of the true value.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_occupancy.m'))"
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

function cfg = makeCfg(tc, s)
if nargin < 2
    s = struct();
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

% ============================================== plain (no perspective)
function testKnownRectangleExact(tc)
cfg = makeCfg(tc);
roi = false(100, 200); roi(21:80, 21:180) = true;    % 60 x 160 = 9600 px
fg = false(100, 200); fg(31:50, 41:88) = true;       % 20 x 48 = 960 px
occ = computeOccupancy(fg, roi, initState(cfg, roi), cfg);
tc.verifyEqual(occ, 10, 'AbsTol', 1e-12);
end

function testOnlyPixelsInsideRoiCount(tc)
cfg = makeCfg(tc);
roi = false(50, 50); roi(:, 1:25) = true;
fg = true(50, 50);                                   % half of it outside the ROI
state = initState(cfg, roi);
tc.verifyEqual(computeOccupancy(fg, roi, state, cfg), 100, 'AbsTol', 1e-12);
tc.verifyEqual(computeOccupancy(false(50, 50), roi, state, cfg), 0);
end

function testRectanglesThroughPipelineWithinOnePercent(tc)
% Synthetic road and frames with known rectangles go through
% detectForeground -> cleanMask -> filterBlobs -> computeOccupancy.
cfg = makeCfg(tc, struct('preprocess', struct('contrast', 'none', 'median_k', 1)));
h = 360; w = 640;
roi = false(h, w); roi(101:340, 41:600) = true;      % 240 x 560 = 134400 px
road = repmat(uint8(110), h, w, 3);
bg = struct('gray', single(rgb2gray(road)), 'rgb', single(road));
state = initState(cfg, roi);

layouts = {
    [121 160 61 140]                                  % one vehicle
    [121 160 61 140; 201 250 301 400; 261 330 451 560] % three vehicles
    [101 340 41 320]                                   % half the ROI covered
    };
for i = 1:numel(layouts)
    frame = road;
    truth = false(h, w);
    for k = 1:size(layouts{i}, 1)
        r = layouts{i}(k, :);
        frame(r(1):r(2), r(3):r(4), :) = 230;
        truth(r(1):r(2), r(3):r(4)) = true;
    end
    [g, rgb] = preprocess(frame, cfg);
    fg = detectForeground(g, rgb, bg, roi, cfg);
    fg = cleanMask(fg, cfg, roi, state);
    fg = filterBlobs(fg, roi, cfg);
    occ = computeOccupancy(fg, roi, state, cfg);
    trueOcc = 100 * nnz(truth & roi) / nnz(roi);
    tc.verifyEqual(occ, trueOcc, 'RelTol', 0.01, sprintf('layout %d: true %.2f%%', i, trueOcc));
end
end

% ================================================== perspective weights
function testPerspectiveWeightsProfile(tc)
cfg = makeCfg(tc, struct('perspective', struct('enabled', true, 'far_weight', 3)));
roi = false(100, 50); roi(21:81, 11:40) = true;     % bounding box rows 21..81
state = initState(cfg, roi);
w = state.occ.weights;
tc.verifySize(w, [100 50]);
tc.verifyEqual(w(21, 20), single(3), 'top row of the ROI box gets far_weight');
tc.verifyEqual(w(81, 20), single(1), 'bottom row gets 1');
tc.verifyEqual(w(51, 20), single(2), 'AbsTol', single(1e-6), 'linear: halfway is 2');
tc.verifyTrue(all(diff(w(21:81, 20)) < 0), 'weights fall monotonically');
tc.verifyEqual(w(:, 1), w(:, 50), 'same weight across a row');
tc.verifyEqual(state.occ.weightSum, sum(double(w(roi))), 'RelTol', 1e-12);
end

function testPerspectiveTrapezoidUsesBoundingBox(tc)
% Default trapezoid ROI: the weight profile spans its bounding box rows.
cfg = makeCfg(tc, struct('perspective', struct('enabled', true)));
roi = makeRoiMask(cfg, 360, 640);
state = initState(cfg, roi);
rows = find(any(roi, 2));
tc.verifyEqual(state.occ.weights(rows(1), 320), single(3));
tc.verifyEqual(state.occ.weights(rows(end), 320), single(1));
end

function testPerspectiveOccupancy(tc)
cfg = makeCfg(tc, struct('perspective', struct('enabled', true, 'far_weight', 3)));
h = 101; w = 10;
roi = true(h, w);                                     % weights 3 (row 1) .. 1 (row 101)
state = initState(cfg, roi);
far = false(h, w); far(1:10, :) = true;               % 10 rows near the top
near = false(h, w); near(92:101, :) = true;           % 10 rows near the bottom
occFar = computeOccupancy(far, roi, state, cfg);
occNear = computeOccupancy(near, roi, state, cfg);
tc.verifyGreaterThan(occFar, 2.5 * occNear, 'the same pixel count far away counts more');
tc.verifyEqual(computeOccupancy(true(h, w), roi, state, cfg), 100, 'AbsTol', 1e-9);
tc.verifyEqual(computeOccupancy(false(h, w), roi, state, cfg), 0);

% expected values from the definition
wts = double(state.occ.weights);
tc.verifyEqual(occFar, 100 * sum(wts(far)) / sum(wts(:)), 'RelTol', 1e-9);

plainCfg = makeCfg(tc);
tc.verifyEqual(computeOccupancy(far, roi, initState(plainCfg, roi), plainCfg), ...
    100 * nnz(far) / numel(far), 'AbsTol', 1e-12);
end

function testOneRowRoiGetsUnitWeights(tc)
cfg = makeCfg(tc, struct('perspective', struct('enabled', true)));
roi = false(20, 20); roi(10, 5:15) = true;
state = initState(cfg, roi);
tc.verifyTrue(all(state.occ.weights(:) == 1));
end

% ==================================================== state and inputs
function testStaleStateIsRejected(tc)
cfg = makeCfg(tc);
roi = true(20, 20);
state = initState(cfg, roi);
on = cfg; on.perspective.enabled = true;
tc.verifyError(@() computeOccupancy(false(20, 20), roi, state, on), 'traffic:occupancy:staleState');

pcfg = makeCfg(tc, struct('perspective', struct('enabled', true)));
pstate = initState(pcfg, roi);
changed = pcfg; changed.perspective.far_weight = 2;
tc.verifyError(@() computeOccupancy(false(20, 20), roi, pstate, changed), 'traffic:occupancy:staleState');
bigRoi = true(30, 30);
tc.verifyError(@() computeOccupancy(false(30, 30), bigRoi, pstate, pcfg), 'traffic:occupancy:staleState');
end

function testInvalidInputsAreRejected(tc)
cfg = makeCfg(tc);
roi = true(20, 20);
state = initState(cfg, roi);
id = 'traffic:occupancy:badInput';
tc.verifyError(@() computeOccupancy(double(roi), roi, state, cfg), id);
tc.verifyError(@() computeOccupancy(false(20, 10), roi, state, cfg), id);
tc.verifyError(@() computeOccupancy(false(20, 20), false(20, 20), state, cfg), id);
tc.verifyError(@() computeOccupancy(false(20, 20), roi, struct(), cfg), 'traffic:occupancy:badState');
end
