function tests = test_bg
%TEST_BG Tests for initState, buildBackground, updateBackground, recalibrateBackground.
%   Synthetic videos and frames only; they check the algorithms' mechanics,
%   not accuracy on real traffic footage.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_bg.m'))"
tests = functiontests(localfunctions);
end

% ------------------------------------------------------------------ setup
function setupOnce(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
tc.TestData.tmp = tempname;
mkdir(tc.TestData.tmp);
tc.TestData.W = 160;
tc.TestData.H = 120;
tc.TestData.fps = 10;

% Video A: frame k is uniform gray 4*k (k = 1..60). Identifies sampled frames.
tc.TestData.levels = fullfile(tc.TestData.tmp, 'levels.avi');
writeVideoFrames(tc.TestData.levels, tc.TestData.fps, ...
    arrayfun(@(k) repmat(uint8(4 * k), tc.TestData.H, tc.TestData.W, 3), 1:60, 'UniformOutput', false));

% Video B: fixed textured road with a bright 30x30 "vehicle" that moves
% 6 px per frame. No pixel is covered in more than a few frames.
road = roadImage(tc.TestData.H, tc.TestData.W);
frames = cell(1, 60);
for k = 1:60
    f = road;
    c = mod(6 * (k - 1), tc.TestData.W - 30) + 1;
    f(40:69, c:c + 29, :) = 250;
    frames{k} = f;
end
tc.TestData.road = road;
tc.TestData.moving = fullfile(tc.TestData.tmp, 'moving.avi');
writeVideoFrames(tc.TestData.moving, tc.TestData.fps, frames);
end

function teardownOnce(tc)
if isfolder(tc.TestData.tmp)
    rmdir(tc.TestData.tmp, 's');
end
end

function writeVideoFrames(path, fps, frames)
vw = VideoWriter(path, 'Uncompressed AVI');
vw.FrameRate = fps;
open(vw);
for k = 1:numel(frames)
    writeVideo(vw, frames{k});
end
close(vw);
end

function img = roadImage(h, w)
[X, Y] = meshgrid(1:w, 1:h);
r = uint8(90 + 40 * X / w + 10 * mod(Y, 7) / 7);
img = cat(3, r, r + 5, r + 10);
end

% ---------------------------------------------------------------- helpers
function cfg = makeCfg(tc, video, loop, nFrames)
% Plain gray processing so expected values are easy to compute.
s = struct( ...
    'source', struct('mode', 'file', 'path', video, 'loop', loop), ...
    'proc', struct('width', tc.TestData.W, 'frame_step', 1), ...
    'preprocess', struct('median_k', 1, 'contrast', 'none', 'blur_sigma', 0), ...
    'background', struct('bootstrap_frames', nFrames, 'bootstrap_interval_s', 0.5));
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function roi = fullRoi(tc)
roi = true(tc.TestData.H, tc.TestData.W);
end

function bg = flatBg(h, w, level)
bg = struct('gray', repmat(single(level), h, w), 'rgb', repmat(single(level), h, w, 3), ...
    'nFrames', 1, 'requestedFrames', 1, 'builtAt', 0);
end

% ====================================================== 1-3. buildBackground
function testSamplesAreSpacedNotConsecutive(tc)
% fps 10, interval 0.5 s -> 5 frames apart: samples 1, 6, 11, 16, 21.
% Median is frame 11 (level 44). Consecutive frames 1..5 would give 12.
cfg = makeCfg(tc, tc.TestData.levels, false, 5);
src = openSource(cfg);
bg = buildBackground(src, cfg, fullRoi(tc));
tc.verifyEqual(bg.gray(1), single(44));
tc.verifyEqual(bg.nFrames, 5);
tc.verifyEqual(bg.requestedFrames, 5);
end

function testMedianRemovesMovingVehicle(tc)
cfg = makeCfg(tc, tc.TestData.moving, false, 9);
src = openSource(cfg);
bg = buildBackground(src, cfg, fullRoi(tc));
expectedGray = single(rgb2gray(tc.TestData.road));
tc.verifyEqual(bg.gray, expectedGray, 'AbsTol', single(1));
tc.verifyEqual(bg.rgb, single(tc.TestData.road), 'AbsTol', single(1));
end

function testBackgroundTypesAndSize(tc)
cfg = makeCfg(tc, tc.TestData.moving, false, 5);
cfg.proc.width = 80;   % processed size differs from native size
src = openSource(cfg);
roi = true(60, 80);
bg = buildBackground(src, cfg, roi);
tc.verifyClass(bg.gray, 'single');
tc.verifyClass(bg.rgb, 'single');
tc.verifySize(bg.gray, [60 80]);
tc.verifySize(bg.rgb, [60 80 3]);
tc.verifyGreaterThanOrEqual(min(bg.gray(:)), single(0));
tc.verifyLessThanOrEqual(max(bg.gray(:)), single(255));
tc.verifyGreaterThan(bg.builtAt, 0);
end

function testProgressCallbackReachesOne(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 4);
src = openSource(cfg);
seen = [];
    function record(p)
        seen(end + 1) = p; %#ok<AGROW>
    end
buildBackground(src, cfg, fullRoi(tc), @record);
tc.verifyEqual(seen(1), 0);
tc.verifyEqual(seen(end), 1);
tc.verifyTrue(all(diff(seen) >= 0), 'progress never goes backwards');
end

function testTooFewFramesUsesWhatExists(tc)
% 60 frames, 5 apart: samples 1, 6, ..., 56 = 12 frames, then the video ends.
cfg = makeCfg(tc, tc.TestData.levels, false, 20);
src = openSource(cfg);
bg = tc.verifyWarning(@() buildBackground(src, cfg, fullRoi(tc)), 'traffic:background:fewFrames');
tc.verifyEqual(bg.nFrames, 12);
tc.verifyEqual(bg.requestedFrames, 20);
end

function testLoopingVideoFillsAllSamples(tc)
cfg = makeCfg(tc, tc.TestData.levels, true, 20);
src = openSource(cfg);
bg = tc.verifyWarningFree(@() buildBackground(src, cfg, fullRoi(tc)));
tc.verifyEqual(bg.nFrames, 20);
end

function testNoFramesIsAnError(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 5);
src = openSource(cfg);
while hasFrame(src.reader), readFrame(src.reader); end
tc.verifyError(@() buildBackground(src, cfg, fullRoi(tc)), 'traffic:background:noFrames');
end

function testBuildRejectsBadRoi(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
src = openSource(cfg);
tc.verifyError(@() buildBackground(src, cfg, true(10, 10)), 'traffic:background:sizeMismatch');
tc.verifyError(@() buildBackground(src, cfg, false(tc.TestData.H, tc.TestData.W)), 'traffic:background:badRoi');
tc.verifyError(@() buildBackground(src, cfg, ones(tc.TestData.H, tc.TestData.W)), 'traffic:background:badRoi');
end

% ===================================================== 4-6. updateBackground
function testUpdateBlendsAtAlpha(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 50; w = 60;
state = initState(cfg, true(h, w));
bg = flatBg(h, w, 100);
g = repmat(uint8(200), h, w);
rgb = repmat(uint8(200), h, w, 3);
[bg, state] = updateBackground(bg, g, rgb, false(h, w), 0, state, cfg);
% (1 - 0.01) * 100 + 0.01 * 200 = 101
tc.verifyEqual(bg.gray, repmat(single(101), h, w), 'AbsTol', single(1e-4));
tc.verifyEqual(bg.rgb, repmat(single(101), h, w, 3), 'AbsTol', single(1e-4));
tc.verifyEqual(state.bg.lastAlpha, cfg.background.alpha);
end

function testAlphaZeroKeepsBackgroundFixed(tc)
% alpha = 0 (with alpha_slow = 0) is the fixed median background used in
% the SPEC 10 ablation: nothing is ever blended in.
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{"background":{"alpha":0,"alpha_slow":0}}'); fclose(fid);
cfg = loadConfig(p);                          % accepted by the validation
tc.verifyEqual(cfg.background.alpha, 0);
h = 50; w = 60;
state = initState(cfg, true(h, w));
bg0 = flatBg(h, w, 100);
bg = bg0;
for occS = [0 90]
    [bg, state] = updateBackground(bg, repmat(uint8(200), h, w), repmat(uint8(200), h, w, 3), ...
        false(h, w), occS, state, cfg);
end
tc.verifyEqual(bg.gray, bg0.gray);
tc.verifyEqual(bg.rgb, bg0.rgb);
end

function testForegroundAndRingAreNotUpdated(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 60; w = 60;
state = initState(cfg, true(h, w));
bg = flatBg(h, w, 100);
g = repmat(uint8(200), h, w);
rgb = repmat(uint8(200), h, w, 3);
fg = false(h, w);
fg(26:35, 26:35) = true;                      % 10x10 vehicle
bg = updateBackground(bg, g, rgb, fg, 0, state, cfg);
protected = imdilate(fg, strel('disk', 3));
tc.verifyTrue(all(bg.gray(protected) == 100), 'vehicle and its 3 px ring keep the old background');
tc.verifyTrue(all(abs(bg.gray(~protected) - 101) < 1e-4), 'all other pixels are updated');
tc.verifyTrue(all(bg.rgb(repmat(protected, 1, 1, 3)) == 100));
tc.verifyFalse(protected(26, 21), 'a pixel 5 px left of the vehicle is outside the ring');
end

function testForegroundRateExtension(tc)
% background.alpha_fg (off by default) updates protected pixels slowly,
% except in heavy traffic.
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
tc.verifyEqual(cfg.background.alpha_fg, 0, 'off by default: SPEC behaviour');
cfg.background.alpha_fg = 0.002;
h = 40; w = 40;
state = initState(cfg, true(h, w));
g = repmat(uint8(200), h, w); rgb = repmat(g, 1, 1, 3);
fg = false(h, w); fg(16:25, 16:25) = true;
protected = imdilate(fg, strel('disk', 3));

bg = updateBackground(flatBg(h, w, 100), g, rgb, fg, 10, state, cfg);       % normal traffic
tc.verifyEqual(bg.gray(20, 20), single(100.2), 'AbsTol', single(1e-4), 'foreground moves at alpha_fg');
tc.verifyEqual(bg.gray(1, 1), single(101), 'AbsTol', single(1e-4), 'background still at alpha');
tc.verifyTrue(all(abs(bg.rgb(repmat(protected, 1, 1, 3)) - 100.2) < 1e-4));

bg = updateBackground(flatBg(h, w, 100), g, rgb, fg, 60, state, cfg);       % heavy traffic
tc.verifyEqual(bg.gray(20, 20), single(100), 'queued vehicles are not absorbed');
tc.verifyEqual(bg.gray(1, 1), single(100.2), 'AbsTol', single(1e-4), 'background at alpha_slow');
end

function testFalseForegroundFadesWithExtension(tc)
% A static edge the background model has wrong stays foreground forever
% with the SPEC update, but fades with alpha_fg > 0.
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 30; w = 30;
roi = true(h, w);
g = repmat(uint8(100), h, w);
g(:, 14:16) = 160;                          % a pole the background does not have
rgb = repmat(g, 1, 1, 3);
results = zeros(1, 2);
rates = [0 0.01];
for k = 1:2
    c = cfg;
    c.background.alpha_fg = rates(k);
    state = initState(c, roi);
    bg = flatBg(h, w, 100);
    for i = 1:400
        fg = detectForeground(g, rgb, bg, roi, c);
        bg = updateBackground(bg, g, rgb, fg, 5, state, c);
    end
    results(k) = nnz(detectForeground(g, rgb, bg, roi, c));
end
tc.verifyEqual(results(1), 3 * h, 'SPEC update: the false strip never goes away');
tc.verifyEqual(results(2), 0, 'with alpha_fg the strip fades out');
end

function testHeavyTrafficUsesSlowRate(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 20; w = 20;
state = initState(cfg, true(h, w));
g = repmat(uint8(200), h, w);
rgb = repmat(uint8(200), h, w, 3);
none = false(h, w);

[bgN, sN] = updateBackground(flatBg(h, w, 100), g, rgb, none, 40, state, cfg);   % at the limit: normal
[bgS, sS] = updateBackground(flatBg(h, w, 100), g, rgb, none, 40.1, state, cfg); % above: slow
tc.verifyEqual(sN.bg.lastAlpha, 0.01);
tc.verifyEqual(sS.bg.lastAlpha, 0.002);
tc.verifyEqual(bgN.gray(1), single(101), 'AbsTol', single(1e-4));
tc.verifyEqual(bgS.gray(1), single(100.2), 'AbsTol', single(1e-4));
end

function testStationaryVehicleAbsorbedSlowerInJam(tc)
% A stopped vehicle the detector missed (not in fg) is absorbed by the
% running average. Above slow_above_occ it must be absorbed far more slowly.
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 40; w = 40;
state = initState(cfg, true(h, w));
g = repmat(uint8(100), h, w);
g(11:30, 11:30) = 220;
rgb = repmat(g, 1, 1, 3);
none = false(h, w);
bgNormal = flatBg(h, w, 100);
bgJam = flatBg(h, w, 100);
for i = 1:100
    bgNormal = updateBackground(bgNormal, g, rgb, none, 10, state, cfg);
    bgJam = updateBackground(bgJam, g, rgb, none, 60, state, cfg);
end
absorbedNormal = (bgNormal.gray(20, 20) - 100) / 120;
absorbedJam = (bgJam.gray(20, 20) - 100) / 120;
tc.verifyEqual(absorbedNormal, single(1 - 0.99^100), 'AbsTol', single(1e-3));
tc.verifyEqual(absorbedJam, single(1 - 0.998^100), 'AbsTol', single(1e-3));
tc.verifyLessThan(absorbedJam, absorbedNormal / 3);
end

function testSmallUpdatesAccumulate(tc)
% With uint8 storage a 0.2-level step would round to 0 and never move.
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 10; w = 10;
state = initState(cfg, true(h, w));
bg = flatBg(h, w, 100);
g = repmat(uint8(200), h, w);
rgb = repmat(g, 1, 1, 3);
for i = 1:10
    bg = updateBackground(bg, g, rgb, false(h, w), 90, state, cfg);   % alpha_slow
end
tc.verifyGreaterThan(bg.gray(1), single(101.5));
end

% ======================================= 11-12. recalibration and its trigger
function testAutoResetNeedsSustainedHighFraction(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);   % reset_roi_frac 0.8, reset_after_s 2
h = 20; w = 20;
state = initState(cfg, true(h, w));
bg = flatBg(h, w, 100);
g = repmat(uint8(100), h, w); rgb = repmat(g, 1, 1, 3);
high = true(h, w); high(1:2, :) = false;          % 90% of the ROI
for t = [0 1 1.9]
    [bg, state] = updateBackground(bg, g, rgb, high, 90, state, cfg, t);
    tc.verifyFalse(state.bg.resetRequested, sprintf('not yet at t = %.1f', t));
end
tc.verifyEqual(state.bg.overSince, 0);
[~, state] = updateBackground(bg, g, rgb, high, 90, state, cfg, 2.0);
tc.verifyTrue(state.bg.resetRequested, 'requested after 2 s above 0.8');
end

function testAutoResetIgnoresInterruptedOrNormalTraffic(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 20; w = 20;
state = initState(cfg, true(h, w));
bg = flatBg(h, w, 100);
g = repmat(uint8(100), h, w); rgb = repmat(g, 1, 1, 3);
high = true(h, w); high(1:2, :) = false;          % 90%
heavy = false(h, w); heavy(1:14, :) = true;        % 70%: heavy but below 0.8

% interrupted: 1.5 s above, one frame below, then 1.5 s above again
for t = [0 1 1.5]
    [~, state] = updateBackground(bg, g, rgb, high, 90, state, cfg, t);
end
[~, state] = updateBackground(bg, g, rgb, heavy, 70, state, cfg, 1.6);
tc.verifyTrue(isnan(state.bg.overSince), 'timer restarts when the fraction drops');
for t = [1.7 2.5 3.2]
    [~, state] = updateBackground(bg, g, rgb, high, 90, state, cfg, t);
end
tc.verifyFalse(state.bg.resetRequested);

% heavy traffic for a long time never triggers
state = initState(cfg, true(h, w));
for t = 0:0.5:30
    [~, state] = updateBackground(bg, g, rgb, heavy, 70, state, cfg, t);
end
tc.verifyFalse(state.bg.resetRequested);

% exactly at the fraction is not "exceeds"
atLimit = false(h, w); atLimit(1:16, :) = true;    % 80%
state = initState(cfg, true(h, w));
for t = 0:1:5
    [~, state] = updateBackground(bg, g, rgb, atLimit, 80, state, cfg, t);
end
tc.verifyFalse(state.bg.resetRequested);

% without tNow the check is skipped
state = initState(cfg, true(h, w));
[~, state] = updateBackground(bg, g, rgb, high, 90, state, cfg);
tc.verifyTrue(isnan(state.bg.overSince));
end

function testManualRecalibrationReplacesModel(tc)
cfg = makeCfg(tc, tc.TestData.moving, false, 5);
src = openSource(cfg);
roi = fullRoi(tc);
state = initState(cfg, roi);
old = flatBg(tc.TestData.H, tc.TestData.W, 0);
[bg, ~, state, info] = recalibrateBackground(old, src, cfg, roi, state, 'manual');
tc.verifyTrue(info.ok);
tc.verifyEqual(info.reason, 'manual');
tc.verifyEqual(info.nFrames, 5);
tc.verifyEqual(state.bg.resetCount, 1);
tc.verifyEqual(state.bg.lastReset, 'manual');
tc.verifyEqual(bg.gray, single(rgb2gray(tc.TestData.road)), 'AbsTol', single(1));
end

function testAutoRecalibrationClearsTrigger(tc)
cfg = makeCfg(tc, tc.TestData.moving, false, 3);
src = openSource(cfg);
roi = fullRoi(tc);
state = initState(cfg, roi);
state.bg.overSince = 4;
state.bg.resetRequested = true;
[~, ~, state, info] = recalibrateBackground(flatBg(tc.TestData.H, tc.TestData.W, 0), ...
    src, cfg, roi, state, 'auto');
tc.verifyTrue(info.ok);
tc.verifyFalse(state.bg.resetRequested);
tc.verifyTrue(isnan(state.bg.overSince));
tc.verifyEqual(state.bg.lastReset, 'auto');
end

function testFailedRecalibrationKeepsOldModel(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 5);
src = openSource(cfg);
while hasFrame(src.reader), readFrame(src.reader); end   % video has ended
roi = fullRoi(tc);
state = initState(cfg, roi);
state.bg.resetRequested = true;
old = flatBg(tc.TestData.H, tc.TestData.W, 77);
[bg, ~, state, info] = recalibrateBackground(old, src, cfg, roi, state, 'auto');
tc.verifyFalse(info.ok);
tc.verifyNotEmpty(info.message);
tc.verifyEqual(bg, old, 'old background is untouched');
tc.verifyEqual(state.bg.resetCount, 0);
tc.verifyFalse(state.bg.resetRequested, 'no retry on every frame');
end

% ================================================== 13. invalid input
function testInvalidInputsAreRejected(tc)
cfg = makeCfg(tc, tc.TestData.levels, false, 3);
h = 20; w = 20;
state = initState(cfg, true(h, w));
bg = flatBg(h, w, 100);
g = repmat(uint8(100), h, w); rgb = repmat(g, 1, 1, 3); fg = false(h, w);

tc.verifyError(@() updateBackground(bg, g(1:10, :), rgb, fg, 0, state, cfg), 'traffic:background:badInput');
tc.verifyError(@() updateBackground(bg, single(g), rgb, fg, 0, state, cfg), 'traffic:background:badInput');
tc.verifyError(@() updateBackground(bg, g, rgb(:, :, 1), fg, 0, state, cfg), 'traffic:background:badInput');
tc.verifyError(@() updateBackground(bg, g, rgb, double(fg), 0, state, cfg), 'traffic:background:badInput');
tc.verifyError(@() updateBackground(bg, g, rgb, fg, NaN, state, cfg), 'traffic:background:badInput');
tc.verifyError(@() updateBackground(struct('x', 1), g, rgb, fg, 0, state, cfg), 'traffic:background:badModel');
tc.verifyError(@() updateBackground(bg, g, rgb, fg, 0, struct(), cfg), 'traffic:background:badState');
tc.verifyError(@() initState(cfg, false(h, w)), 'traffic:state:badRoi');

src = openSource(makeCfg(tc, tc.TestData.levels, false, 3));
tc.verifyError(@() recalibrateBackground(bg, src, cfg, true(h, w), state, 'sometimes'), ...
    'traffic:background:badReason');
end
