function tests = test_outputs
%TEST_OUTPUTS Tests for writeStatus, writeOutputs and atomicMove (docs/SPEC.md 4.3-4.5).
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_outputs.m'))"
tests = functiontests(localfunctions);
end

function setup(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
tc.TestData.dir = tempname;
mkdir(tc.TestData.dir);
end

function teardown(tc)
if isfolder(tc.TestData.dir)
    rmdir(tc.TestData.dir, 's');
end
end

% ---------------------------------------------------------------- helpers
function cfg = makeCfg(tc, output)
s = struct();
if nargin > 1
    s.output = output;
end
p = fullfile(tc.TestData.dir, 'cfg_in.json');
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
delete(p);
end

function [r, bg, roi] = sampleFrame()
h = 60; w = 80;
rgb = repmat(uint8(100), h, w, 3);
fg = false(h, w); fg(21:40, 21:50) = true;
roi = false(h, w); roi(11:55, 6:75) = true;
r = struct('rgb', rgb, 'g', rgb(:, :, 1), 'fg', fg, ...
    'blobs', struct('count', 1, 'bbox', [20.5 20.5 30 20], 'area', 600, 'centroid', [35.5 30.5], 'minArea', 6.3), ...
    'occ', 19.0476, 'occS', 18.5, 'label', 'MEDIUM', 'T', 30);
bg = struct('gray', repmat(single(90), h, w), 'rgb', repmat(single(90), h, w, 3), ...
    'nFrames', 5, 'requestedFrames', 5, 'builtAt', posixtime(datetime('now')) - 12);
end

function info = makeInfo(frameIdx, tNow)
info = struct('runId', 'test_run', 'frameIdx', frameIdx, 'fps', 9.876, 'tNow', tNow);
end

% ======================================================== writeStatus
function testStatusHasExactSpecFields(tc)
writeStatus(tc.TestData.dir, 'run1', 'bootstrapping', struct('progress', 0.4567));
s = jsondecode(fileread(fullfile(tc.TestData.dir, 'status.json')));
tc.verifyEqual(fieldnames(s), {'run_id'; 'state'; 'frame_idx'; 'timestamp'; 'fps'; ...
    'occupancy_raw'; 'occupancy_smooth'; 'label'; 'blob_count'; 'bg_age_s'; 'progress'; 'message'; ...
    'video_t'; 'video_duration'; 'overlay'; 'zones'; 'traffic'});
tc.verifyEqual(s.run_id, 'run1');
tc.verifyEqual(s.state, 'bootstrapping');
tc.verifyEqual(s.progress, 0.46, 'rounded to 2 decimals');
tc.verifyNotEmpty(regexp(s.timestamp, '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$', 'once'), 'ISO 8601 timestamp');
tc.verifyFalse(isfile(fullfile(tc.TestData.dir, 'status.json.tmp')), 'temp file renamed away');
end

function testStatusRejectsBadInput(tc)
tc.verifyError(@() writeStatus(tc.TestData.dir, 'r', 'sleeping'), 'traffic:status:badState');
writeStatus(tc.TestData.dir, 'r', 'paused');      % playback extension: a valid state
s = jsondecode(fileread(fullfile(tc.TestData.dir, 'status.json')));
tc.verifyEqual(s.state, 'paused');
tc.verifyEmpty(s.video_t, 'video_t is null when unknown');
tc.verifyError(@() writeStatus(tc.TestData.dir, 'r', 'running', struct('speed', 1)), 'traffic:status:badField');
end

function testAtomicMoveReplacesFile(tc)
final = fullfile(tc.TestData.dir, 'a.txt');
tmp = fullfile(tc.TestData.dir, 'a.txt.tmp');
fid = fopen(final, 'w'); fwrite(fid, 'old'); fclose(fid);
fid = fopen(tmp, 'w'); fwrite(fid, 'new'); fclose(fid);
atomicMove(tmp, final);
tc.verifyEqual(fileread(final), 'new');
tc.verifyFalse(isfile(tmp));
tc.verifyError(@() atomicMove(fullfile(tc.TestData.dir, 'missing.tmp'), final), 'traffic:io:moveFailed');
end

% ======================================================= writeOutputs
function testWritesFourImagesAtProcessedSize(tc)
cfg = makeCfg(tc, struct('jpeg_quality', 100));
[r, bg, roi] = sampleFrame();
state = initState(cfg, roi);
writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(1, 0), state, cfg);
for name = {'annotated.jpg', 'mask.jpg', 'background.jpg', 'processed.jpg'}
    p = fullfile(tc.TestData.dir, name{1});
    tc.verifyTrue(isfile(p), name{1});
    img = imread(p);
    tc.verifyEqual([size(img, 1) size(img, 2)], [60 80], name{1});
    tc.verifyFalse(isfile([p '.tmp']), [name{1} ' temp file renamed away']);
end
tc.verifyEqual(size(imread(fullfile(tc.TestData.dir, 'annotated.jpg')), 3), 3);
tc.verifyEqual(size(imread(fullfile(tc.TestData.dir, 'background.jpg')), 3), 3, 'background is color');
end

function testAnnotatedTintAndOutline(tc)
cfg = makeCfg(tc, struct('jpeg_quality', 100));
[r, bg, roi] = sampleFrame();
writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(1, 0), initState(cfg, roi), cfg);
a = double(imread(fullfile(tc.TestData.dir, 'annotated.jpg')));
% foreground: 0.6*100 + 0.4*[255 0 0] = [162 60 60]
tc.verifyEqual(squeeze(a(30, 35, :))', [162 60 60], 'AbsTol', 4);
% plain frame outside the foreground and away from the outline
tc.verifyEqual(squeeze(a(48, 60, :))', [100 100 100], 'AbsTol', 4);
% ROI top edge (around row 11) is yellow; a thin line is softened by JPEG
% chroma subsampling, so check "clearly yellow" rather than exact values
edgeCol = squeeze(max(a(10:12, 40, :), [], 1))';
tc.verifyGreaterThan(edgeCol(1:2), [180 180]);
tc.verifyLessThan(min(a(10:12, 40, 3)), 120);
end

function testMaskImageMatchesForeground(tc)
cfg = makeCfg(tc, struct('jpeg_quality', 100));
[r, bg, roi] = sampleFrame();
writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(1, 0), initState(cfg, roi), cfg);
m = imread(fullfile(tc.TestData.dir, 'mask.jpg')) > 127;
tc.verifyEqual(m, r.fg);
end

function testImagesAreWrittenAtDisplayRate(tc)
% The app reads the images every 0.15 s and shows the side panels small:
% annotated.jpg at most every 0.15 s, the other three every 0.5 s, all four
% for a frame with info.force. status.json still follows every frame.
cfg = makeCfg(tc, struct('jpeg_quality', 100));
[r, bg, roi] = sampleFrame();
empty = r; empty.fg = false(size(r.fg));
state = initState(cfg, roi);
img = @(name) double(imread(fullfile(tc.TestData.dir, name)));
tinted = @() img('annotated.jpg');
state = writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(1, 0), state, cfg);
state = writeOutputs(tc.TestData.dir, empty, bg, roi, makeInfo(2, 0.05), state, cfg);
a = tinted();
tc.verifyEqual(squeeze(a(30, 35, :))', [162 60 60], 'AbsTol', 4, '0.05 s: nothing rewritten');
tc.verifyTrue(any(img('mask.jpg') > 127, 'all'));
s = jsondecode(fileread(fullfile(tc.TestData.dir, 'status.json')));
tc.verifyEqual(s.frame_idx, 2, 'status every frame');
state = writeOutputs(tc.TestData.dir, empty, bg, roi, makeInfo(3, 0.2), state, cfg);
a = tinted();
tc.verifyEqual(squeeze(a(30, 35, :))', [100 100 100], 'AbsTol', 4, '0.2 s: annotated rewritten');
tc.verifyTrue(any(img('mask.jpg') > 127, 'all'), '0.2 s: side panels not yet');
state = writeOutputs(tc.TestData.dir, empty, bg, roi, makeInfo(4, 0.6), state, cfg);
tc.verifyFalse(any(img('mask.jpg') > 127, 'all'), '0.6 s: side panels rewritten');
info = makeInfo(5, 0.61);
info.force = true;
writeOutputs(tc.TestData.dir, r, bg, roi, info, state, cfg);
tc.verifyTrue(any(img('mask.jpg') > 127, 'all'), 'a forced frame writes all four');
end

function testStatusDuringRunning(tc)
cfg = makeCfg(tc);
[r, bg, roi] = sampleFrame();
writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(42, 3), initState(cfg, roi), cfg);
s = jsondecode(fileread(fullfile(tc.TestData.dir, 'status.json')));
tc.verifyEqual(s.state, 'running');
tc.verifyEqual(s.run_id, 'test_run');
tc.verifyEqual(s.frame_idx, 42);
tc.verifyEqual(s.fps, 9.88);
tc.verifyEqual(s.occupancy_raw, 19.05);
tc.verifyEqual(s.occupancy_smooth, 18.5);
tc.verifyEqual(s.label, 'MEDIUM');
tc.verifyEqual(s.blob_count, 1);
tc.verifyEqual(s.bg_age_s, 12, 'AbsTol', 2);
end

function testHistoryRowsAtConfiguredInterval(tc)
cfg = makeCfg(tc);                              % history_every_s = 1
[r, bg, roi] = sampleFrame();
state = initState(cfg, roi);
for k = 1:8
    t = (k - 1) * 0.4;                          % 0, 0.4, ..., 2.8
    state = writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(k, t), state, cfg);
end
lines = strsplit(strtrim(fileread(fullfile(tc.TestData.dir, 'history.csv'))), newline);
tc.verifyEqual(strtrim(lines{1}), ['timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps,' ...
    'vehicles_counted,flow_per_min,speed_kmh,density_per_km']);
tc.verifyNumElements(lines, 1 + 3, 'rows at t = 0, 1.2 and 2.4 s (each at least 1 s after the last)');
h = readtable(fullfile(tc.TestData.dir, 'history.csv'), 'TextType', 'string');
tc.verifyEqual(h.frame_idx', [1 4 7]);
tc.verifyEqual(h.label(1), "MEDIUM");
tc.verifyEqual(h.occupancy_raw(1), 19.05);
end

function testNewRunReplacesOldHistory(tc)
cfg = makeCfg(tc);
[r, bg, roi] = sampleFrame();
old = fullfile(tc.TestData.dir, 'history.csv');
fid = fopen(old, 'w'); fwrite(fid, sprintf('old,data\n1,2\n')); fclose(fid);
writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(1, 0), initState(cfg, roi), cfg);
lines = strsplit(strtrim(fileread(old)), newline);
tc.verifyNumElements(lines, 2);
tc.verifySubstring(lines{1}, 'timestamp,frame_idx');
end

% ============================================ a reader holding a file
function testBusyImageIsSkippedNotFatal(tc)
% A Java FileInputStream opens without FILE_SHARE_DELETE, like a Windows
% reader that blocks the rename: that one image is skipped for the frame.
cfg = makeCfg(tc);
[r, bg, roi] = sampleFrame();
state = initState(cfg, roi);
state = writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(1, 0), state, cfg);
maskPath = fullfile(tc.TestData.dir, 'mask.jpg');
before = dir(maskPath);
held = java.io.FileInputStream(maskPath);
closer = onCleanup(@() held.close());
r.fg(:) = false;
state = writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(2, 1), state, cfg);
tc.verifyEqual(state.out.skippedWrites, 1, 'only the held image was skipped');
after = dir(maskPath);
tc.verifyEqual(after.bytes, before.bytes, 'the old mask stays until the next frame');
tc.verifyFalse(isfile([maskPath '.tmp']), 'no temp file left behind');
s = jsondecode(fileread(fullfile(tc.TestData.dir, 'status.json')));
tc.verifyEqual(s.frame_idx, 2, 'status still written');
clear closer
state = writeOutputs(tc.TestData.dir, r, bg, roi, makeInfo(3, 2), state, cfg);
tc.verifyEqual(state.out.skippedWrites, 1, 'written again once the reader is gone');
end

function testBusyStatusIsSkippedWhileRunning(tc)
writeStatus(tc.TestData.dir, 'r', 'running', struct('frame_idx', 1));
p = fullfile(tc.TestData.dir, 'status.json');
held = java.io.FileInputStream(p);
closer = onCleanup(@() held.close());
tc.verifyWarning(@() writeStatus(tc.TestData.dir, 'r', 'running', struct('frame_idx', 2)), ...
    'traffic:io:statusSkipped');
tc.verifyFalse(isfile([p '.tmp']));
tc.verifyError(@() writeStatus(tc.TestData.dir, 'r', 'stopped'), 'traffic:io:moveFailed', ...
    'a final state is not silently dropped');
clear closer
writeStatus(tc.TestData.dir, 'r', 'stopped');
s = jsondecode(fileread(p));
tc.verifyEqual(s.state, 'stopped');
end
