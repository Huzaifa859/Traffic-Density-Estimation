function tests = test_input_preprocess
%TEST_INPUT_PREPROCESS Tests for loadConfig, openSource, getFrame, makeRoiMask, preprocess.
%   Uses a synthetic video written to a temp folder: frame k (1-based) is a
%   uniform image with gray level 10*k, so each returned frame identifies
%   which source frame it is. Synthetic video only checks mechanics; it
%   does not replace the real traffic clip acceptance test.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_input_preprocess.m'))"
tests = functiontests(localfunctions);
end

% ------------------------------------------------------------------ setup
function setupOnce(tc)
backendDir = fileparts(fileparts(mfilename('fullpath')));
addpath(backendDir);
tc.TestData.backendDir = backendDir;
tc.TestData.tmp = tempname;
mkdir(tc.TestData.tmp);

tc.TestData.n = 20;
tc.TestData.W = 320;
tc.TestData.H = 240;
tc.TestData.fps = 10;
tc.TestData.avi = fullfile(tc.TestData.tmp, 'synthetic.avi');
tc.TestData.mp4 = fullfile(tc.TestData.tmp, 'synthetic.mp4');
writeSynthetic(tc.TestData.avi, 'Uncompressed AVI', tc.TestData);
writeSynthetic(tc.TestData.mp4, 'MPEG-4', tc.TestData);
end

function teardownOnce(tc)
if isfolder(tc.TestData.tmp)
    rmdir(tc.TestData.tmp, 's');
end
end

function writeSynthetic(path, profile, d)
vw = VideoWriter(path, profile);
vw.FrameRate = d.fps;
open(vw);
for k = 1:d.n
    writeVideo(vw, repmat(uint8(10 * k), d.H, d.W, 3));
end
close(vw);
end

% ---------------------------------------------------------------- helpers
function p = writeJson(tc, txt)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w');
fwrite(fid, txt);
fclose(fid);
end

function cfg = fileCfg(tc, video, step, loop)
s = struct('source', struct('mode', 'file', 'path', video, 'loop', loop), ...
    'proc', struct('frame_step', step));
cfg = loadConfig(writeJson(tc, jsonencode(s)));
end

function k = frameIndex(frame)
% Recover the source frame index from its gray level (10*k).
k = round(mean(double(frame(:))) / 10);
end

function verifyConfigError(tc, json, id, mentions)
try
    loadConfig(writeJson(tc, json));
    tc.verifyFail(sprintf('Expected error %s for config %s', id, json));
catch e
    tc.verifyEqual(e.identifier, id, sprintf('Config %s: %s', json, e.message));
    tc.verifySubstring(e.message, mentions);
end
end

% ========================================================== 1. defaults
function testEmptyObjectGivesSpecDefaults(tc)
cfg = loadConfig(writeJson(tc, '{}'));
tc.verifyEqual(cfg.source.mode, 'file');
tc.verifyEqual(cfg.source.path, 'data/videos/Road traffic video for object recognition.mp4');
tc.verifyTrue(cfg.source.loop);
tc.verifyEqual(cfg.roi.x, [0.10; 0.90; 0.80; 0.20]);
tc.verifyEqual(cfg.roi.y, [0.50; 0.50; 0.95; 0.95]);
tc.verifyEqual(cfg.proc.width, 640);
tc.verifyEqual(cfg.proc.frame_step, 2);
tc.verifyEqual(cfg.preprocess.contrast, 'adapthisteq');
tc.verifyEqual(cfg.density.low_max, 15);
tc.verifyEqual(cfg.density.high_min, 30);
tc.verifyEqual(cfg.output.jpeg_quality, 85);
end

function testSpecExampleEqualsDefaults(tc)
% The full example from SPEC 4.1 must decode to exactly the defaults (with the
% default video, which replaced the SPEC's removed clip1.mp4).
spec = ['{"source":{"mode":"file","path":"data/videos/Road traffic video for object recognition.mp4","loop":true},' ...
    '"roi":{"x":[0.10,0.90,0.80,0.20],"y":[0.50,0.50,0.95,0.95]},' ...
    '"proc":{"width":640,"frame_step":2},' ...
    '"preprocess":{"median_k":3,"contrast":"adapthisteq","blur_sigma":0},' ...
    '"background":{"bootstrap_frames":50,"bootstrap_interval_s":0.5,"alpha":0.01,' ...
    '"alpha_slow":0.002,"slow_above_occ":40,"reset_roi_frac":0.8,"reset_after_s":2},' ...
    '"foreground":{"thresh_floor":25,"use_otsu":true,"shadow_suppression":true,' ...
    '"shadow_v_lo":0.4,"shadow_v_hi":0.95,"shadow_hs_tol":0.1},' ...
    '"morphology":{"open_radius":2,"close_radius":5,"fill_holes":true},' ...
    '"blobs":{"min_area_frac":0.002,"connectivity":8},' ...
    '"density":{"low_max":15,"high_min":30,"hysteresis":3,"min_dwell_s":3,"smooth_window_s":5},' ...
    '"perspective":{"enabled":false,"far_weight":3.0},' ...
    '"output":{"jpeg_quality":85,"history_every_s":1},' ...
    '"run":{"id":"20261128_143000"}}'];
tc.verifyEqual(loadConfig(writeJson(tc, spec)), loadConfig(writeJson(tc, '{}')));
end

function testPartialOverrideKeepsOtherDefaults(tc)
cfg = loadConfig(writeJson(tc, '{"density":{"low_max":10},"proc":{"width":320}}'));
tc.verifyEqual(cfg.density.low_max, 10);
tc.verifyEqual(cfg.density.high_min, 30);
tc.verifyEqual(cfg.proc.width, 320);
tc.verifyEqual(cfg.proc.frame_step, 2);
end

function testRoiAlwaysColumnVectors(tc)
cfg = loadConfig(writeJson(tc, '{"roi":{"x":[0,1,0.5],"y":[1,1,0]}}'));
tc.verifySize(cfg.roi.x, [3 1]);
tc.verifySize(cfg.roi.y, [3 1]);
end

% ===================================================== 2. invalid config
function testInvalidConfigsAreRejected(tc)
cases = {
    '{"density":{"low_max":30,"high_min":30}}',      'traffic:config:badValue',     'density.low_max'
    '{"density":{"high_min":120}}',                  'traffic:config:outOfRange',   'density.high_min'
    '{"roi":{"x":[0.1,0.9],"y":[0.5,0.5]}}',         'traffic:config:badValue',     'at least 3 vertices'
    '{"roi":{"x":[0.1,0.9,1.5],"y":[0.5,0.5,0.9]}}', 'traffic:config:outOfRange',   'roi.x'
    '{"roi":{"x":[0.1,0.9,0.5],"y":[0.5,0.5]}}',     'traffic:config:badValue',     'same number of vertices'
    '{"roi":{"x":[0.1,0.5,0.9],"y":[0.1,0.5,0.9]}}', 'traffic:config:badValue',     'zero area'
    '{"roi":{"x":"left","y":[0.1,0.5,0.9]}}',        'traffic:config:badType',      'roi.x'
    '{"proc":{"width":-640}}',                       'traffic:config:outOfRange',   'proc.width'
    '{"proc":{"width":"640"}}',                      'traffic:config:badType',      'proc.width'
    '{"proc":{"frame_step":0}}',                     'traffic:config:outOfRange',   'proc.frame_step'
    '{"proc":{"frame_step":1.5}}',                   'traffic:config:badValue',     'proc.frame_step'
    '{"preprocess":{"median_k":4}}',                 'traffic:config:badValue',     'odd'
    '{"preprocess":{"contrast":"clahe"}}',           'traffic:config:badValue',     'preprocess.contrast'
    '{"preprocess":{"blur_sigma":-1}}',              'traffic:config:outOfRange',   'preprocess.blur_sigma'
    '{"source":{"mode":"stream"}}',                  'traffic:config:badValue',     'source.mode'
    '{"source":{"loop":1}}',                         'traffic:config:badType',      'source.loop'
    '{"source":{"path":""}}',                        'traffic:config:badValue',     'source.path'
    '{"background":{"alpha":0.001,"alpha_slow":0.01}}', 'traffic:config:badValue',  'background.alpha_slow'
    '{"background":{"alpha":0.01,"alpha_fg":0.02}}', 'traffic:config:badValue',     'background.alpha_fg'
    '{"background":{"alpha_fg":-0.001}}',            'traffic:config:outOfRange',   'background.alpha_fg'
    '{"background":{"seek_rebuild_s":-1}}',          'traffic:config:outOfRange',   'background.seek_rebuild_s'
    '{"foreground":{"hysteresis_threshold":1}}',     'traffic:config:badType',      'foreground.hysteresis_threshold'
    '{"morphology":{"reconstruct_open":"yes"}}',     'traffic:config:badType',      'morphology.reconstruct_open'
    '{"foreground":{"hysteresis_max_px":2.5}}',      'traffic:config:badValue',     'foreground.hysteresis_max_px'
    '{"foreground":{"shadow_v_lo":0.9,"shadow_v_hi":0.5}}', 'traffic:config:badValue', 'foreground.shadow_v_lo'
    '{"blobs":{"connectivity":6}}',                  'traffic:config:badValue',     'blobs.connectivity'
    '{"output":{"jpeg_quality":101}}',               'traffic:config:outOfRange',   'output.jpeg_quality'
    '{"run":{"id":"../evil"}}',                      'traffic:config:badValue',     'run.id'
    '{"densty":{"low_max":10}}',                     'traffic:config:unknownField', 'densty'
    '{"density":{"lowmax":10}}',                     'traffic:config:unknownField', 'density.lowmax'
    '{"density":5}',                                 'traffic:config:badType',      'density'
    '{"proc":{"width":640,}',                        'traffic:config:badJson',      'not valid JSON'
    '[1,2,3]',                                       'traffic:config:badJson',      'JSON object'
    };
for i = 1:size(cases, 1)
    verifyConfigError(tc, cases{i, 1}, cases{i, 2}, cases{i, 3});
end
end

function testMissingAndEmptyConfigFiles(tc)
tc.verifyError(@() loadConfig(fullfile(tc.TestData.tmp, 'nope.json')), 'traffic:config:notFound');
tc.verifyError(@() loadConfig(writeJson(tc, '   ')), 'traffic:config:empty');
end

% =========================================================== 3. openSource
function testOpenSourceReadsVideoProperties(tc)
for video = {tc.TestData.avi, tc.TestData.mp4}
    src = openSource(fileCfg(tc, video{1}, 1, false));
    tc.verifyEqual(src.mode, 'file');
    tc.verifyClass(src.reader, 'VideoReader');
    tc.verifyEqual(src.fps, tc.TestData.fps, 'AbsTol', 1e-6);
    tc.verifyEqual(src.width, tc.TestData.W);
    tc.verifyEqual(src.height, tc.TestData.H);
    tc.verifyEqual(src.duration, tc.TestData.n / tc.TestData.fps, 'AbsTol', 0.15);
end
end

function testOpenSourceErrors(tc)
cfg = fileCfg(tc, tc.TestData.avi, 1, false);

cfg.source.path = fullfile(tc.TestData.tmp, 'missing.mp4');
tc.verifyError(@() openSource(cfg), 'traffic:source:notFound');

cfg.source.path = 'data/videos/does_not_exist.mp4';   % relative: resolved against repo root
try
    openSource(cfg);
    tc.verifyFail('Expected traffic:source:notFound');
catch e
    tc.verifyEqual(e.identifier, 'traffic:source:notFound');
    repoRoot = fileparts(tc.TestData.backendDir);
    tc.verifySubstring(e.message, fullfile(repoRoot, 'data', 'videos'));
end

bad = fullfile(tc.TestData.tmp, 'not_a_video.mp4');
fid = fopen(bad, 'w'); fwrite(fid, 'this is not a video'); fclose(fid);
cfg.source.path = bad;
tc.verifyError(@() openSource(cfg), 'traffic:source:openFailed');

cfg.source.mode = 'stream';
tc.verifyError(@() openSource(cfg), 'traffic:source:badMode');
end

% ============================================================ 4-6. getFrame
function testFrameHasNativeSize(tc)
cfg = fileCfg(tc, tc.TestData.mp4, 1, false);
src = openSource(cfg);
[f, ok] = getFrame(src, cfg);
tc.verifyTrue(ok);
tc.verifyClass(f, 'uint8');
tc.verifySize(f, [tc.TestData.H tc.TestData.W 3]);
end

function testFrameStepSkipsFrames(tc)
for step = [1 2 3]
    cfg = fileCfg(tc, tc.TestData.avi, step, false);
    src = openSource(cfg);
    got = zeros(1, 4);
    for i = 1:4
        [f, ok] = getFrame(src, cfg);
        tc.assertTrue(ok);
        got(i) = frameIndex(f);
    end
    tc.verifyEqual(got, step * (1:4), sprintf('frame_step = %d', step));
end
end

function testLoopRestartsFromFirstFrame(tc)
% 20 frames, step 3: frames 3,6,...,18, then 19,20 are skipped, wrap, return frame 1.
cfg = fileCfg(tc, tc.TestData.avi, 3, true);
src = openSource(cfg);
got = zeros(1, 9);
for i = 1:9
    [f, ok] = getFrame(src, cfg);
    tc.assertTrue(ok, sprintf('call %d', i));
    got(i) = frameIndex(f);
end
tc.verifyEqual(got, [3 6 9 12 15 18 1 4 7]);
end

function testNoLoopEndsWithOkFalse(tc)
cfg = fileCfg(tc, tc.TestData.avi, 3, false);
src = openSource(cfg);
for i = 1:6
    [~, ok] = getFrame(src, cfg);
    tc.assertTrue(ok);
end
[f, ok] = getFrame(src, cfg);
tc.verifyFalse(ok);
tc.verifyEmpty(f);
[~, ok] = getFrame(src, cfg);
tc.verifyFalse(ok, 'stays ended on later calls');
end

function testLoopCanBeSwitchedOnAfterEnd(tc)
% getFrame reads cfg.source.loop on every call, so a changed config applies.
cfg = fileCfg(tc, tc.TestData.avi, 5, false);
src = openSource(cfg);
for i = 1:4, getFrame(src, cfg); end
[~, ok] = getFrame(src, cfg);
tc.verifyFalse(ok);
cfg.source.loop = true;
[f, ok] = getFrame(src, cfg);
tc.verifyTrue(ok);
tc.verifyEqual(frameIndex(f), 5);
end

function testGetFrameReturnsSourceAsThirdOutput(tc)
% FILE mode returns src unchanged; the caller-updates-src pattern keeps working.
cfg = fileCfg(tc, tc.TestData.avi, 2, false);
src = openSource(cfg);
[f, ok, src2] = getFrame(src, cfg);
tc.verifyTrue(ok);
tc.verifyEqual(frameIndex(f), 2);
tc.verifyEqual(src2, src);
[f, ok, src2] = getFrame(src2, cfg);
tc.verifyTrue(ok);
tc.verifyEqual(frameIndex(f), 4);
end

% ========================================================= 7. makeRoiMask
function testRoiMaskSizeAndArea(tc)
cfg = loadConfig(writeJson(tc, '{}'));
h = 180; w = 320;

cfg.roi.x = [0; 1; 1; 0]; cfg.roi.y = [0; 0; 1; 1];
roi = makeRoiMask(cfg, h, w);
tc.verifyClass(roi, 'logical');
tc.verifySize(roi, [h w]);
tc.verifyTrue(all(roi(:)), 'full-frame ROI covers every pixel');

cfg.roi.x = [0.25; 0.75; 0.75; 0.25]; cfg.roi.y = [0.5; 0.5; 1; 1];
roi = makeRoiMask(cfg, h, w);
tc.verifyEqual(nnz(roi), 0.5 * w * 0.5 * h, 'RelTol', 0.01);
tc.verifyTrue(roi(round(0.75 * h), round(0.5 * w)), 'center of rectangle is inside');
tc.verifyFalse(roi(round(0.25 * h), round(0.5 * w)), 'above the rectangle is outside');
tc.verifyFalse(roi(round(0.75 * h), round(0.1 * w)), 'left of the rectangle is outside');

% default trapezoid: area from polyarea within 1%
cfg = loadConfig(writeJson(tc, '{}'));
roi = makeRoiMask(cfg, h, w);
tc.verifyEqual(nnz(roi), polyarea(cfg.roi.x * w, cfg.roi.y * h), 'RelTol', 0.01);
end

function testRoiMaskRejectsBadInput(tc)
cfg = loadConfig(writeJson(tc, '{}'));
bad = cfg; bad.roi.x = [0.1; 0.9]; bad.roi.y = [0.5; 0.5];
tc.verifyError(@() makeRoiMask(bad, 100, 100), 'traffic:roi:invalid');
bad = cfg; bad.roi.x = [0.1; 0.5; 0.9]; bad.roi.y = [0.1; 0.5; 0.9];
tc.verifyError(@() makeRoiMask(bad, 100, 100), 'traffic:roi:invalid');
bad = cfg; bad.roi.x = [0.5; 0.501; 0.5]; bad.roi.y = [0.5; 0.5; 0.501];
tc.verifyError(@() makeRoiMask(bad, 20, 20), 'traffic:roi:empty');
tc.verifyError(@() makeRoiMask(cfg, 0, 100), 'traffic:roi:badSize');
tc.verifyError(@() makeRoiMask(cfg, 10.5, 100), 'traffic:roi:badSize');
end

% ========================================================= 8-9. preprocess
function img = syntheticImage()
% 480x640 color test image: horizontal gradient plus dark and bright boxes.
[X, ~] = meshgrid(1:640, 1:480);
r = uint8(40 + 150 * X / 640);
img = cat(3, r, r, r);
img(100:200, 100:250, :) = 20;
img(300:400, 400:550, 1) = 230;
end

function testPreprocessShapesAndTypes(tc)
cfg = loadConfig(writeJson(tc, '{"proc":{"width":320}}'));
[g, rgb] = preprocess(syntheticImage(), cfg);
tc.verifyClass(g, 'uint8');
tc.verifyClass(rgb, 'uint8');
tc.verifySize(g, [240 320]);
tc.verifySize(rgb, [240 320 3]);

% aspect ratio kept for 16:9 input
cfg.proc.width = 640;
[g, rgb] = preprocess(zeros(720, 1280, 3, 'uint8'), cfg);
tc.verifySize(g, [360 640]);
tc.verifySize(rgb, [360 640 3]);

% ROI built from the processed size matches it
roi = makeRoiMask(cfg, size(rgb, 1), size(rgb, 2));
tc.verifySize(roi, size(g));
end

function testAllContrastModesRun(tc)
cfg = loadConfig(writeJson(tc, '{"proc":{"width":320}}'));
img = syntheticImage();
modes = {'none', 'imadjust_fixed', 'adapthisteq', 'histeq'};
out = cell(size(modes));
for i = 1:numel(modes)
    cfg.preprocess.contrast = modes{i};
    [g, rgb] = preprocess(img, cfg);
    tc.verifyClass(g, 'uint8', modes{i});
    tc.verifySize(g, [240 320], modes{i});
    tc.verifySize(rgb, [240 320 3], modes{i});
    out{i} = g;
end
for i = 2:numel(modes)
    tc.verifyNotEqual(out{i}, out{1}, sprintf('%s changes the image', modes{i}));
end
end

function testNoneModeIsPlainGray(tc)
cfg = loadConfig(writeJson(tc, '{"proc":{"width":320},"preprocess":{"contrast":"none","median_k":1,"blur_sigma":0}}'));
img = syntheticImage();
[g, rgb] = preprocess(img, cfg);
expected = imresize(img, [NaN 320]);
tc.verifyEqual(rgb, expected);
tc.verifyEqual(g, rgb2gray(expected));
end

function testMedianRemovesSaltNoise(tc)
cfg = loadConfig(writeJson(tc, '{"proc":{"width":320},"preprocess":{"contrast":"none","median_k":3}}'));
img = repmat(uint8(100), 240, 320, 3);
img(50, 50, :) = 255;   % isolated impulse; no resize because width already 320
g = preprocess(img, cfg);
tc.verifyEqual(g(50, 50), uint8(100));
tc.verifyEqual(g(1, 1), uint8(100), 'symmetric padding keeps borders unchanged');
end

function testGaussianBlurApplied(tc)
cfg = loadConfig(writeJson(tc, '{"proc":{"width":320},"preprocess":{"contrast":"none","median_k":1}}'));
img = syntheticImage();
g0 = preprocess(img, cfg);
cfg.preprocess.blur_sigma = 2;
g1 = preprocess(img, cfg);
tc.verifyLessThan(std(double(diff(g1, 1, 2)), 0, 'all'), std(double(diff(g0, 1, 2)), 0, 'all'));
end

function testGrayscaleAndVideoFrames(tc)
cfg = loadConfig(writeJson(tc, '{"proc":{"width":160}}'));
[g, rgb] = preprocess(uint8(magic(64)), cfg);
tc.verifySize(g, [160 160]);
tc.verifySize(rgb, [160 160 3]);

vcfg = fileCfg(tc, tc.TestData.mp4, 1, false);
vcfg.proc.width = 160;
src = openSource(vcfg);
f = getFrame(src, vcfg);
[g, rgb] = preprocess(f, vcfg);
tc.verifySize(g, [120 160]);
tc.verifySize(rgb, [120 160 3]);
tc.verifyError(@() preprocess([], vcfg), 'traffic:preprocess:badFrame');
end

% ======================================================= toolbox guard
function testOnlyMatlabAndImageProcessingToolbox(tc)
% SPEC section 0: Image Processing Toolbox only. Fails if any backend file
% pulls in another product (Computer Vision, Deep Learning, ...).
files = dir(fullfile(tc.TestData.backendDir, '*.m'));
paths = fullfile({files.folder}, {files.name});
[~, products] = matlab.codetools.requiredFilesAndProducts(paths);
names = {products.Name};
allowed = {'MATLAB', 'Image Processing Toolbox'};
tc.verifyEmpty(setdiff(names, allowed), ...
    sprintf('Backend uses products outside the allowed set: %s', strjoin(setdiff(names, allowed), ', ')));
end
