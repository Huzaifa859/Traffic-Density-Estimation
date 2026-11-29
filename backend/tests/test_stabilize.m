function tests = test_stabilize
%TEST_STABILIZE Tests for stabilizeFrame (preprocess.stabilize extension).
%   A fixed random textured scene stands in for the road; a "shaken" frame
%   is the same scene moved by a known sub-pixel amount.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_stabilize.m'))"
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
function cfg = makeCfg(tc, pre)
s = struct();
if nargin > 1
    s.preprocess = pre;
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function [g, rgb] = scene()
% Smooth random texture with a few sharp "lane lines" (strong edges).
s = RandStream('mt19937ar', 'Seed', 7);
g = imgaussfilt(rand(s, 180, 320) * 255, 2);
g = (g - min(g(:))) / (max(g(:)) - min(g(:))) * 160 + 40;
g(:, 60:62) = 250; g(:, 200:202) = 250; g(120:122, :) = 20;
g = uint8(imgaussfilt(g, 1));                % lens blur, as in a real camera
rgb = cat(3, g, g, g);
end

function ref = asRef(g, rgb)
ref = struct('gray', single(g), 'rgb', single(rgb));
end

function inner = interior(img)
inner = double(img(12:end - 11, 12:end - 11, :));
end

% ------------------------------------------------------------------ tests
function testOffByDefaultChangesNothing(tc)
cfg = makeCfg(tc);
tc.verifyFalse(cfg.preprocess.stabilize);
[g0, rgb0] = scene();
moved = imtranslate(g0, [3 2]);
[g, rgb, info] = stabilizeFrame(moved, cat(3, moved, moved, moved), asRef(g0, rgb0), cfg);
tc.verifyEqual(g, moved);
tc.verifyEqual(rgb, cat(3, moved, moved, moved));
tc.verifyFalse(info.applied);
tc.verifyEqual(info.shift, [0 0]);
end

function testFindsAndUndoesSubPixelShift(tc)
cfg = makeCfg(tc, struct('stabilize', true));
[g0, rgb0] = scene();
d = [3.4 -2.3];
moved = imtranslate(g0, d, 'linear');
movedRgb = imtranslate(rgb0, d, 'linear');
[g, rgb, info] = stabilizeFrame(moved, movedRgb, asRef(g0, rgb0), cfg);
tc.verifyTrue(info.applied);
tc.verifyEqual(info.shift, d, 'AbsTol', 0.25);
before = mean(abs(interior(moved) - interior(g0)), 'all');
after = mean(abs(interior(g) - interior(g0)), 'all');
tc.verifyLessThan(after, before / 4);
tc.verifyLessThan(mean(abs(interior(rgb) - interior(rgb0)), 'all'), before / 2);   % colour: whole pixels only
tc.verifyClass(g, 'uint8');
tc.verifyClass(rgb, 'uint8');
end

function testBorderComesFromReference(tc)
cfg = makeCfg(tc, struct('stabilize', true));
[g0, rgb0] = scene();
moved = imtranslate(g0, [-5 0]);           % right-hand columns shifted in empty
[g, ~, info] = stabilizeFrame(moved, cat(3, moved, moved, moved), asRef(g0, rgb0), cfg);
tc.verifyTrue(info.applied);
tc.verifyEqual(g(:, 1:4), g0(:, 1:4));     % shifted back: left columns from ref
tc.verifyEqual(g(:, end - 4:end), g0(:, end - 4:end), 'AbsTol', uint8(1));
end

function testShiftAboveLimitIsLeftAlone(tc)
cfg = makeCfg(tc, struct('stabilize', true, 'stabilize_max_px', 3));
[g0, rgb0] = scene();
moved = imtranslate(g0, [6 0]);
[g, ~, info] = stabilizeFrame(moved, cat(3, moved, moved, moved), asRef(g0, rgb0), cfg);
tc.verifyFalse(info.applied);
tc.verifyEqual(info.shift, [6 0], 'AbsTol', 0.25);
tc.verifyEqual(g, moved);
end

function testRemovesFalseForegroundFromShake(tc)
% A shaken empty road: without alignment every lane line is detected.
[g0, rgb0] = scene();
roi = true(size(g0));
bg = asRef(g0, rgb0);
moved = imtranslate(g0, [2.5 1.5], 'linear');
movedRgb = imtranslate(rgb0, [2.5 1.5], 'linear');
off = makeCfg(tc);
on = makeCfg(tc, struct('stabilize', true));
[gOff, rgbOff] = stabilizeFrame(moved, movedRgb, bg, off);
[gOn, rgbOn] = stabilizeFrame(moved, movedRgb, bg, on);
fgOff = detectForeground(gOff, rgbOff, bg, roi, off);
fgOn = detectForeground(gOn, rgbOn, bg, roi, on);
tc.verifyGreaterThan(nnz(fgOff), 1000);
tc.verifyLessThan(nnz(fgOn), nnz(fgOff) / 10);
end

function testProcessFrameReportsShift(tc)
cfg = makeCfg(tc, struct('stabilize', true));
[g0, rgb0] = scene();
roi = true(size(g0));
cfg.proc.width = size(g0, 2);
cfg.preprocess.contrast = 'none';
cfg.preprocess.median_k = 1;
bg = asRef(g0, rgb0);
frame = imtranslate(rgb0, [2 -1]);
[~, ~, r] = processFrame(frame, bg, roi, initState(cfg, roi), cfg, 0);
tc.verifyEqual(r.shift, [2 -1], 'AbsTol', 0.25);
end

function testLastingBigMoveRequestsBackgroundRebuild(tc)
cfg = makeCfg(tc, struct('stabilize', true, 'stabilize_max_px', 3));
cfg.background.reset_after_s = 0.5;
cfg.background.reset_roi_frac = 1.01;          % only the camera-move trigger can fire
[g0, rgb0] = scene();
roi = true(size(g0));
cfg.proc.width = size(g0, 2);
cfg.preprocess.contrast = 'none';
cfg.preprocess.median_k = 1;
bg = asRef(g0, rgb0);
state = initState(cfg, roi);
moved = imtranslate(rgb0, [6 0]);
[~, state] = processFrame(moved, bg, roi, state, cfg, 0);
[~, state] = processFrame(moved, bg, roi, state, cfg, 0.3);
tc.verifyFalse(state.bg.resetRequested, 'not before reset_after_s');
[~, state] = processFrame(moved, bg, roi, state, cfg, 0.6);
tc.verifyTrue(state.bg.resetRequested, 'camera stayed moved: rebuild');
% a small shake clears the timer
state = initState(cfg, roi);
[~, state] = processFrame(moved, bg, roi, state, cfg, 0);
[~, state] = processFrame(imtranslate(rgb0, [1 0]), bg, roi, state, cfg, 0.3);
tc.verifyTrue(isnan(state.stab.movedSince));
[~, state] = processFrame(moved, bg, roi, state, cfg, 0.6);
tc.verifyFalse(state.bg.resetRequested);
end

function testConfigValidation(tc)
tc.verifyError(@() makeCfg(tc, struct('stabilize', 'yes')), 'traffic:config:badType');
tc.verifyError(@() makeCfg(tc, struct('stabilize_max_px', 0)), 'traffic:config:outOfRange');
tc.verifyError(@() makeCfg(tc, struct('stabilize_max_px', 2.5)), 'traffic:config:badValue');
end
