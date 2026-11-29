function tests = test_foreground_model
%TEST_FOREGROUND_MODEL Tests for the adaptive (per-pixel noise) threshold and
%   the new-edge cue in detectForeground, and the per-pixel variance that
%   buildBackground and updateBackground keep for them.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_foreground_model.m'))"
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
base = struct('preprocess', struct('median_k', 1, 'contrast', 'none', 'blur_sigma', 0));
for f = fieldnames(s)'
    base.(f{1}) = s.(f{1});
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(base)); fclose(fid);
cfg = loadConfig(p);
end

function bg = makeBg(img, var)
bg = struct('gray', single(rgb2gray(img)), 'rgb', single(img), 'var', single(var), ...
    'nFrames', 1, 'requestedFrames', 1, 'builtAt', 0);
end

function img = gray3(level, h, w)
img = repmat(uint8(level), h, w, 3);
end

function img = darkCar(img, r, c, body, glass)
% A dark grey 30x50 "vehicle" with a darker windscreen and rear window:
% grey like the road, so it passes the hue/saturation shadow test.
img(r:r + 29, c:c + 49, :) = body;
img(r + 4:r + 11, c + 8:c + 41, :) = glass;
img(r + 19:r + 25, c + 10:c + 39, :) = glass;
end

% -------------------------------------------------- per-pixel variance
function testBootstrapVarianceIsPerPixelAndRobust(tc)
% Left half: Gaussian noise, sd 6. Right half: constant. A bright vehicle
% crosses the whole frame once; the MAD-based variance ignores it.
h = 60; w = 80; n = 25;
rng(7);
frames = cell(1, n);
for k = 1:n
    f = 100 * ones(h, w);
    f(:, 1:40) = f(:, 1:40) + 6 * randn(h, 40);
    if k == 12
        f(20:40, :) = 250;
    end
    frames{k} = repmat(uint8(f), 1, 1, 3);
end
video = fullfile(tc.TestData.tmp, 'noise.avi');
vw = VideoWriter(video, 'Uncompressed AVI'); vw.FrameRate = 10; open(vw);
for k = 1:n, writeVideo(vw, frames{k}); end
close(vw);
cfg = makeCfg(tc, struct('source', struct('mode', 'file', 'path', video, 'loop', false), ...
    'proc', struct('width', w, 'frame_step', 1), ...
    'background', struct('bootstrap_frames', n, 'bootstrap_interval_s', 0.1)));
bg = buildBackground(openSource(cfg), cfg, true(h, w));
tc.verifySize(bg.var, [h w]);
tc.verifyEqual(double(median(sqrt(bg.var(:, 1:40)), 'all')), 6, 'RelTol', 0.2);
tc.verifyEqual(bg.var(:, 41:end), ones(h, 40, 'single'), 'a constant pixel gets the minimum variance');
end

function testVarianceIsLearntOnBackgroundPixelsOnly(tc)
cfg = makeCfg(tc, struct('background', struct('alpha', 0.1, 'alpha_slow', 0.01)));
h = 40; w = 40;
roi = true(h, w);
state = initState(cfg, roi);
bg = makeBg(gray3(100, h, w), ones(h, w));
g = repmat(uint8(110), h, w);                 % every pixel 10 levels off
fg = false(h, w); fg(1:10, 1:10) = true;      % a vehicle top-left
bg2 = updateBackground(bg, g, repmat(g, 1, 1, 3), fg, 0, state, cfg);
far = bg2.var(30:40, 30:40);
tc.verifyEqual(double(far), ones(size(far)) + 0.1 * (100 - 1), 'AbsTol', 1e-4);
tc.verifyEqual(bg2.var(1:10, 1:10), ones(10, 'single'), 'under the vehicle the noise is not learnt');
tc.verifyEqual(double(bg2.gray(30, 30)), 101, 'AbsTol', 1e-4, 'the mean is learnt as before');
end

% ----------------------------------------------------- adaptive threshold
function testAdaptiveFindsFaintVehicleOnSteadyRoad(tc)
h = 60; w = 80;
img = gray3(100, h, w);
frame = img; frame(20:39, 20:49, :) = 118;    % 18 levels above the road
[g, rgb] = deal(rgb2gray(frame), frame);
noShadow = struct('shadow_suppression', false);
global_ = makeCfg(tc, struct('foreground', noShadow));
fgG = detectForeground(g, rgb, makeBg(img, ones(h, w)), true(h, w), global_);
tc.verifyFalse(any(fgG(:)), 'the global floor of 25 misses it');
adaptive = makeCfg(tc, struct('foreground', struct('shadow_suppression', false, 'model', 'adaptive')));
[fgA, info] = detectForeground(g, rgb, makeBg(img, ones(h, w)), true(h, w), adaptive);
tc.verifyEqual(nnz(fgA), 20 * 30);
tc.verifyEqual(double(info.T), 12, 'steady pixels sit at adaptive_floor');
end

function testAdaptiveIgnoresChangesWithinAPixelsOwnNoise(tc)
h = 60; w = 80;
img = gray3(100, h, w);
var = ones(h, w); var(:, 1:40) = 8 ^ 2;       % left half flickers, sd 8
frame = img; frame(20:39, :, :) = 125;          % +25 across both halves
cfg = makeCfg(tc, struct('foreground', struct('shadow_suppression', false, 'model', 'adaptive')));
fg = detectForeground(rgb2gray(frame), frame, makeBg(img, var), true(h, w), cfg);
tc.verifyFalse(any(fg(:, 1:40), 'all'), '25 < 4 * 8 on the flickering half');
tc.verifyTrue(all(fg(20:39, 41:end), 'all'));
end

function testAdaptiveNeedsTheVariance(tc)
img = gray3(100, 20, 20);
bg = rmfield(makeBg(img, ones(20)), 'var');
cfg = makeCfg(tc, struct('foreground', struct('model', 'adaptive')));
tc.verifyError(@() detectForeground(rgb2gray(img), img, bg, true(20), cfg), 'traffic:foreground:noVariance');
end

% ------------------------------------------------------------ edge cue
function testTexturedDarkVehicleIsNotRemovedAsShadow(tc)
h = 80; w = 120;
road = gray3(120, h, w);
frame = darkCar(road, 25, 35, 80, 40);         % body V ratio 0.67: shadow-like
bg = makeBg(road, ones(h, w));
plain = makeCfg(tc, struct());
fg0 = detectForeground(rgb2gray(frame), frame, bg, true(h, w), plain);
tc.verifyLessThan(nnz(fg0(25:54, 35:84)), 0.35 * 1500, 'without the cue only the windows (32%) stay');
cue = makeCfg(tc, struct('foreground', struct('edge_cue', true)));
[fg1, info] = detectForeground(rgb2gray(frame), frame, bg, true(h, w), cue);
tc.verifyGreaterThan(nnz(fg1(25:54, 35:84)), 0.9 * 1500);
tc.verifyTrue(any(info.edges(:)));
end

function testSmoothShadowIsStillRemoved(tc)
h = 80; w = 120;
road = gray3(120, h, w);
frame = road; frame(25:54, 35:84, :) = 80;     % same darkening, no texture
cue = makeCfg(tc, struct('foreground', struct('edge_cue', true)));
fg = detectForeground(rgb2gray(frame), frame, makeBg(road, ones(h, w)), true(h, w), cue);
tc.verifyLessThan(nnz(fg), 0.15 * 1500, 'only the rim can stay; cleanMask opens it away');
end

function testCameraJitterOfBackgroundEdgesIsNotNew(tc)
% A lane line shifted by one pixel: not a new edge.
h = 60; w = 80;
road = gray3(100, h, w); road(:, 40:42, :) = 230;
moved = gray3(100, h, w); moved(:, 41:43, :) = 230;
cfg = makeCfg(tc, struct('foreground', struct('edge_cue', true, 'shadow_suppression', false, 'use_otsu', false)));
[~, info] = detectForeground(rgb2gray(moved), moved, makeBg(road, ones(h, w)), true(h, w), cfg);
tc.verifyFalse(any(info.edges(:)));
end

function testDefaultsAreTheSpecModel(tc)
cfg = makeCfg(tc, struct());
tc.verifyEqual(cfg.foreground.model, 'global');
tc.verifyFalse(cfg.foreground.edge_cue);
img = gray3(100, 20, 20);
[~, info] = detectForeground(rgb2gray(img), img, makeBg(img, ones(20)), true(20), cfg);
tc.verifyEmpty(info.edges);
end
