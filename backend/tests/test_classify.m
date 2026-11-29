function tests = test_classify
%TEST_CLASSIFY Tests for classifyDensity: smoothing, plain first label,
%   hysteresis, dwell time (docs/SPEC.md 5.2 and section 10).
%   Defaults: low_max 15, high_min 30, hysteresis 3, min_dwell_s 3,
%   smooth_window_s 5.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_classify.m'))"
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
function cfg = makeCfg(tc, density)
s = struct();
if nargin > 1
    s.density = density;
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

% ------------------------------------------------- median smoothing (extension)
function testMedianSmoothingIgnoresOneSpike(tc)
% Two quiet samples and one big vehicle: the mean is pulled up, the median not.
expected = struct('mean', 21, 'median', 6);
for method = {'mean', 'median'}
    cfg = makeCfg(tc, struct('smooth_window_s', 10, 'smooth_method', method{1}));
    state = freshState(cfg);
    [state, ~] = classifyDensity(state, 5, 0, cfg);
    [state, ~] = classifyDensity(state, 6, 1, cfg);
    [~, occS] = classifyDensity(state, 52, 2, cfg);
    tc.verifyEqual(occS, expected.(method{1}), 'AbsTol', 1e-9, method{1});
end
tc.verifyError(@() makeCfg(tc, struct('smooth_method', 'mode')), 'traffic:config:badValue');
end

function state = freshState(cfg)
state = initState(cfg, true(4, 4));
end

function cfg = instantCfg(tc, varargin)
% No smoothing (window shorter than any sample gap) and no dwell, so each
% call tests the thresholds and hysteresis alone.
d = struct('smooth_window_s', 1e-6, 'min_dwell_s', 0);
for k = 1:2:numel(varargin)
    d.(varargin{k}) = varargin{k + 1};
end
cfg = makeCfg(tc, d);
end

function labels = runLabels(cfg, occs, times)
state = freshState(cfg);
labels = cell(size(occs));
for i = 1:numel(occs)
    [state, ~, labels{i}] = classifyDensity(state, occs(i), times(i), cfg);
end
end

% ====================================================== first label
function testFirstLabelPlainThresholds(tc)
cfg = instantCfg(tc);
cases = {0, 'LOW'; 14.9, 'LOW'; 15, 'LOW'; 15.1, 'MEDIUM'; 29.9, 'MEDIUM'; 30, 'HIGH'; 80, 'HIGH'};
for i = 1:size(cases, 1)
    [~, occS, label] = classifyDensity(freshState(cfg), cases{i, 1}, 0, cfg);
    tc.verifyEqual(label, cases{i, 2}, sprintf('first label at %g%%', cases{i, 1}));
    tc.verifyEqual(occS, cases{i, 1});
end
end

function testFirstLabelIgnoresHysteresis(tc)
% 16% is inside LOW's hysteresis band (needs > 18 to leave LOW), but the
% first label uses the plain thresholds, so it is MEDIUM.
cfg = instantCfg(tc);
[~, ~, label] = classifyDensity(freshState(cfg), 16, 0, cfg);
tc.verifyEqual(label, 'MEDIUM');
end

% ======================================================= hysteresis
function testUpwardNeedsThresholdPlusHysteresis(tc)
cfg = instantCfg(tc);
tc.verifyEqual(runLabels(cfg, [10 18], [0 1]), {'LOW', 'LOW'}, '18 is not > 15 + 3');
tc.verifyEqual(runLabels(cfg, [10 18.1], [0 1]), {'LOW', 'MEDIUM'});
tc.verifyEqual(runLabels(cfg, [20 33], [0 1]), {'MEDIUM', 'MEDIUM'}, '33 is not > 30 + 3');
tc.verifyEqual(runLabels(cfg, [20 33.1], [0 1]), {'MEDIUM', 'HIGH'});
end

function testDownwardNeedsThresholdMinusHysteresis(tc)
cfg = instantCfg(tc);
tc.verifyEqual(runLabels(cfg, [40 27], [0 1]), {'HIGH', 'HIGH'}, '27 is not < 30 - 3');
tc.verifyEqual(runLabels(cfg, [40 26.9], [0 1]), {'HIGH', 'MEDIUM'});
tc.verifyEqual(runLabels(cfg, [20 12], [0 1]), {'MEDIUM', 'MEDIUM'}, '12 is not < 15 - 3');
tc.verifyEqual(runLabels(cfg, [20 11.9], [0 1]), {'MEDIUM', 'LOW'});
end

function testNoFlickerAroundThreshold(tc)
% Occupancy oscillating 13..17 around low_max = 15 never changes the label.
cfg = instantCfg(tc);
occs = [10 13 17 13 17 14 16 13 17];
labels = runLabels(cfg, occs, 0:numel(occs) - 1);
tc.verifyTrue(all(strcmp(labels, 'LOW')));
end

function testDirectJumpsOverMedium(tc)
cfg = instantCfg(tc);
tc.verifyEqual(runLabels(cfg, [5 50], [0 1]), {'LOW', 'HIGH'});
tc.verifyEqual(runLabels(cfg, [50 5], [0 1]), {'HIGH', 'LOW'});
tc.verifyEqual(runLabels(cfg, [5 25], [0 1]), {'LOW', 'MEDIUM'}, '25 goes only to MEDIUM');
tc.verifyEqual(runLabels(cfg, [50 20], [0 1]), {'HIGH', 'MEDIUM'});
end

function testZeroHysteresis(tc)
cfg = instantCfg(tc, 'hysteresis', 0);
tc.verifyEqual(runLabels(cfg, [10 15.01], [0 1]), {'LOW', 'MEDIUM'});
tc.verifyEqual(runLabels(cfg, [20 14.99], [0 1]), {'MEDIUM', 'LOW'});
end

% ============================================================ dwell
function testDwellBlocksEarlyChange(tc)
cfg = makeCfg(tc, struct('smooth_window_s', 1e-6));    % min_dwell_s 3
state = freshState(cfg);
[state, ~, l0] = classifyDensity(state, 5, 0, cfg);
tc.verifyEqual(l0, 'LOW');
for t = [1 2 2.99]
    [state, ~, l] = classifyDensity(state, 50, t, cfg);
    tc.verifyEqual(l, 'LOW', sprintf('t = %.2f s is within the dwell time', t));
    tc.verifyEqual(state.cls.candidate, 'HIGH', 'the change is pending');
end
[state, ~, l] = classifyDensity(state, 50, 3, cfg);
tc.verifyEqual(l, 'HIGH', 'allowed once 3 s have passed since the first label');
tc.verifyEqual(state.cls.lastChange, 3);

% a second change is again held for 3 s from the last change
[state, ~, l] = classifyDensity(state, 5, 4, cfg);
tc.verifyEqual(l, 'HIGH');
[~, ~, l] = classifyDensity(state, 5, 6, cfg);
tc.verifyEqual(l, 'LOW');
end

function testDwellDoesNotForceChange(tc)
% A spike that is over before the dwell time ends leaves the label alone.
cfg = makeCfg(tc, struct('smooth_window_s', 1e-6));
labels = runLabels(cfg, [5 50 50 5 5 5], [0 1 2 3 4 5]);
tc.verifyTrue(all(strcmp(labels, 'LOW')));
end

% ========================================================= smoothing
function testSmoothingIsWindowMean(tc)
cfg = makeCfg(tc, struct('min_dwell_s', 0));           % window 5 s
state = freshState(cfg);
times = 0:1:9;
occs = 10 * (1:10);                                    % 10, 20, ..., 100
smooth = zeros(size(occs));
for i = 1:numel(occs)
    [state, smooth(i)] = classifyDensity(state, occs(i), times(i), cfg);
end
% partial window first: means of the samples so far
tc.verifyEqual(smooth(1:5), [10 15 20 25 30], 'AbsTol', 1e-12);
% then only samples with t > tNow - 5: at t = 9 that is t = 5..9
tc.verifyEqual(smooth(10), mean(occs(6:10)), 'AbsTol', 1e-12);
tc.verifyEqual(numel(state.cls.t), 5);
end

function testSmoothedValueDrivesLabel(tc)
% One frame at 60% among 5% frames moves the 5 s mean only a little.
cfg = makeCfg(tc, struct('min_dwell_s', 0));
state = freshState(cfg);
for t = 0:0.5:4.5
    [state, ~, label] = classifyDensity(state, 5, t, cfg);
end
[~, occS, label] = classifyDensity(state, 60, 5, cfg);
tc.verifyEqual(occS, (9 * 5 + 60) / 10, 'AbsTol', 1e-12);
tc.verifyEqual(label, 'LOW');
end

% ====================================================== invalid input
function testInvalidInputsAreRejected(tc)
cfg = makeCfg(tc);
state = freshState(cfg);
tc.verifyError(@() classifyDensity(state, NaN, 0, cfg), 'traffic:classify:badInput');
tc.verifyError(@() classifyDensity(state, [1 2], 0, cfg), 'traffic:classify:badInput');
tc.verifyError(@() classifyDensity(state, 10, Inf, cfg), 'traffic:classify:badInput');
tc.verifyError(@() classifyDensity(struct(), 10, 0, cfg), 'traffic:classify:badState');
state = classifyDensity(state, 10, 5, cfg);
tc.verifyError(@() classifyDensity(state, 10, 4, cfg), 'traffic:classify:timeWentBack');
end
