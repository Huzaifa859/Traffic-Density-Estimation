function tests = test_trafficBackend
%TEST_TRAFFICBACKEND Integration tests: trafficBackend and evaluateOffline on a synthetic video.
%   Video: 160x120, 10 fps, 80 frames, a textured road with a bright car
%   moving across. With bootstrap_frames 5 and interval 0.5 s the backend
%   reads 1 start frame + 21 bootstrap frames, leaving 58 to process.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_trafficBackend.m'))"
tests = functiontests(localfunctions);
end

function setupOnce(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
tc.TestData.tmp = tempname;
mkdir(tc.TestData.tmp);
tc.TestData.video = fullfile(tc.TestData.tmp, 'synthetic.avi');
[X, Y] = meshgrid(1:160, 1:120);
road = uint8(90 + 30 * X / 160 + 8 * mod(Y, 5) / 5);
road = cat(3, road, road, road);
vw = VideoWriter(tc.TestData.video, 'Uncompressed AVI');
vw.FrameRate = 10;
open(vw);
for k = 1:80
    f = road;
    c = mod(4 * k, 120) + 10;
    f(60:79, c:c + 29, :) = 240;
    writeVideo(vw, f);
end
close(vw);
end

function teardownOnce(tc)
if isfolder(tc.TestData.tmp)
    rmdir(tc.TestData.tmp, 's');
end
end

function setup(tc)
tc.TestData.dir = tempname(tc.TestData.tmp);
mkdir(tc.TestData.dir);
end

% ---------------------------------------------------------------- helpers
function p = writeCfg(tc, extra)
s = struct( ...
    'source', struct('mode', 'file', 'path', tc.TestData.video, 'loop', false), ...
    'roi', struct('x', [0 1 1 0], 'y', [0.3 0.3 1 1]), ...
    'proc', struct('width', 160, 'frame_step', 1), ...
    'background', struct('bootstrap_frames', 5, 'bootstrap_interval_s', 0.5), ...
    'output', struct('history_every_s', 0.001), ...
    'run', struct('id', 'itest'));
if nargin > 1
    names = fieldnames(extra);
    for i = 1:numel(names)
        s.(names{i}) = extra.(names{i});
    end
end
p = fullfile(tc.TestData.dir, 'config.json');
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
end

function s = readStatus(tc)
s = jsondecode(fileread(fullfile(tc.TestData.dir, 'status.json')));
end

function writeCommand(tc, word)
fid = fopen(fullfile(tc.TestData.dir, 'command.txt'), 'w'); fwrite(fid, word); fclose(fid);
end

% ============================================================== runs
function testRunsToEndAndWritesEverything(tc)
trafficBackend(writeCfg(tc));
s = readStatus(tc);
tc.verifyEqual(s.state, 'ended');
tc.verifyEqual(s.run_id, 'itest');
tc.verifyEqual(s.frame_idx, 58);
for name = {'annotated.jpg', 'mask.jpg', 'background.jpg', 'processed.jpg'}
    img = imread(fullfile(tc.TestData.dir, name{1}));
    tc.verifyEqual([size(img, 1) size(img, 2)], [120 160], name{1});
end
h = readtable(fullfile(tc.TestData.dir, 'history.csv'), 'TextType', 'string');
tc.verifyEqual(h.Properties.VariableNames, ...
    {'timestamp', 'frame_idx', 'occupancy_raw', 'occupancy_smooth', 'label', 'blob_count', 'fps', ...
     'vehicles_counted', 'flow_per_min', 'speed_kmh', 'density_per_km'});
tc.verifyGreaterThan(height(h), 1);
tc.verifyTrue(all(ismember(h.label, ["LOW", "MEDIUM", "HIGH"])));
tc.verifyGreaterThan(max(h.occupancy_raw), 0, 'the moving car is detected');
tc.verifyTrue(all(diff(h.frame_idx) > 0));
d = dir(fullfile(tc.TestData.dir, '*.tmp'));
tc.verifyEmpty(d, 'no temp files left behind');
end

function testCarIsDetectedWhereItIs(tc)
% Last processed frame is video frame 80: car at rows 60:79,
% columns mod(320,120)+10 = 90 .. 119.
trafficBackend(writeCfg(tc));
m = imread(fullfile(tc.TestData.dir, 'mask.jpg')) > 127;
car = false(120, 160); car(60:79, 90:119) = true;
tc.verifyGreaterThan(nnz(m & car) / nnz(car), 0.95, 'car pixels found');
tc.verifyLessThan(nnz(m & ~car), 0.05 * nnz(car), 'little else marked');
end

function testEndedStatusKeepsLastValues(tc)
trafficBackend(writeCfg(tc));
s = readStatus(tc);
tc.verifyEqual(s.state, 'ended');
tc.verifyTrue(any(strcmp(s.label, {'LOW', 'MEDIUM', 'HIGH'})), 'label kept after the run');
tc.verifyGreaterThan(s.occupancy_raw, 0);
tc.verifyGreaterThan(s.blob_count, 0);
tc.verifyEqual(s.fps, 0, 'not processing any more');
h = readtable(fullfile(tc.TestData.dir, 'history.csv'), 'TextType', 'string');
tc.verifyEqual(s.occupancy_raw, h.occupancy_raw(end), 'AbsTol', 0.011);
end

function testStopCommandExitsCleanly(tc)
writeCommand(tc, 'stop');
cfgPath = writeCfg(tc, struct('source', struct('mode', 'file', 'path', tc.TestData.video, 'loop', true)));
trafficBackend(cfgPath);   % looping source: only the stop command ends it
s = readStatus(tc);
tc.verifyEqual(s.state, 'stopped');
tc.verifyFalse(isfile(fullfile(tc.TestData.dir, 'command.txt')), 'command file is deleted');
end

function testRecalibrateCommandIsHandled(tc)
writeCommand(tc, 'recalibrate');
trafficBackend(writeCfg(tc));
s = readStatus(tc);
tc.verifyEqual(s.state, 'ended');
tc.verifyEqual(s.frame_idx, 58 - 21, 'the rebuild consumed another 21 frames');
tc.verifyFalse(isfile(fullfile(tc.TestData.dir, 'command.txt')));
end

function testUnknownCommandIsIgnored(tc)
writeCommand(tc, 'dance');
tc.verifyWarning(@() trafficBackend(writeCfg(tc)), 'traffic:command:unknown');
tc.verifyEqual(readStatus(tc).state, 'ended');
end

% ============================================================ errors
function testBadConfigGivesErrorState(tc)
p = writeCfg(tc, struct('density', struct('low_max', 50, 'high_min', 30)));
tc.verifyError(@() trafficBackend(p), 'traffic:config:badValue');
s = readStatus(tc);
tc.verifyEqual(s.state, 'error');
tc.verifySubstring(s.message, 'density.low_max');
tc.verifyEqual(s.run_id, 'itest', 'run id read from the raw file even though validation failed');
end

function testUnreadableConfigGivesErrorState(tc)
p = fullfile(tc.TestData.dir, 'config.json');
fid = fopen(p, 'w'); fwrite(fid, '{"proc": {'); fclose(fid);
tc.verifyError(@() trafficBackend(p), 'traffic:config:badJson');
s = readStatus(tc);
tc.verifyEqual(s.state, 'error');
tc.verifyEqual(s.run_id, 'unknown');
tc.verifySubstring(s.message, 'not valid JSON');
end

function testMissingVideoGivesErrorState(tc)
p = writeCfg(tc, struct('source', struct('mode', 'file', 'path', 'C:\nowhere\none.mp4', 'loop', false)));
tc.verifyError(@() trafficBackend(p), 'traffic:source:notFound');
s = readStatus(tc);
tc.verifyEqual(s.state, 'error');
tc.verifyEqual(s.run_id, 'itest');
tc.verifySubstring(s.message, 'not found');
end

% ===================================================== evaluateOffline
function testEvaluateOfflineOneRowPerSecond(tc)
out = fullfile(tc.TestData.dir, 'eval.csv');
evaluateOffline(tc.TestData.video, writeCfg(tc), out);
t = readtable(out, 'TextType', 'string');
tc.verifyEqual(t.Properties.VariableNames, {'t_s', 'occupancy_smooth', 'label'});
tc.verifyEqual(t.t_s', 0:7, '8 s of video, rewound to 0 after bootstrap');
tc.verifyTrue(all(ismember(t.label, ["LOW", "MEDIUM", "HIGH"])));
tc.verifyGreaterThan(min(t.occupancy_smooth), 0);
tc.verifyFalse(isfile(fullfile(tc.TestData.dir, 'status.json')), 'no status written');
tc.verifyFalse(isfile(fullfile(tc.TestData.dir, 'annotated.jpg')), 'no images written');
end

% ======================================================== runAblation
function testAblationRunsEveryVariant(tc)
out = fullfile(tc.TestData.dir, 'ablation');
runAblation(tc.TestData.video, writeCfg(tc), out);
names = {'full', 'no_contrast', 'no_shadow', 'fixed_background', 'no_smoothing'};
meta = jsondecode(fileread(fullfile(out, 'ablation.json')));
tc.verifyEqual({meta.variants.name}, names);
prog = jsondecode(fileread(fullfile(out, 'progress.json')));
tc.verifyEqual([prog.done prog.total], [5 5]);
cfgs = struct();
for i = 1:numel(names)
    d = fullfile(out, names{i});
    t = readtable(fullfile(d, 'eval.csv'), 'TextType', 'string');
    tc.verifyEqual(t.t_s', 0:7, names{i});
    cfgs.(names{i}) = loadConfig(fullfile(d, 'config.json'));   % valid config
end
tc.verifyEqual(cfgs.full.preprocess.contrast, 'adapthisteq');
tc.verifyEqual(cfgs.no_contrast.preprocess.contrast, 'none');
tc.verifyFalse(cfgs.no_shadow.foreground.shadow_suppression);
tc.verifyEqual([cfgs.fixed_background.background.alpha, cfgs.fixed_background.background.alpha_slow, ...
    cfgs.fixed_background.background.alpha_fg], [0 0 0]);
tc.verifyEqual(cfgs.no_smoothing.density.smooth_window_s, 0.001);
tc.verifyEqual(cfgs.no_smoothing.roi, cfgs.full.roi, 'everything else unchanged');
end

% ================================================= playback commands
function testSeekJumpsAndReportsVideoPosition(tc)
% Bootstrap ends near 2.2 s; seek 6 skips ahead without a rebuild (< 60 s),
% leaving frames 61..80.
writeCommand(tc, 'seek 6');
trafficBackend(writeCfg(tc));
s = readStatus(tc);
tc.verifyEqual(s.state, 'ended');
tc.verifyEqual(s.frame_idx, 20, 'AbsTol', 1);
tc.verifyEqual(s.video_duration, 8, 'AbsTol', 0.01);
tc.verifyFalse(isfile(fullfile(tc.TestData.dir, 'command.txt')));
end

function testLongSeekRebuildsBackground(tc)
% With seek_rebuild_s 0.5 the jump back to 0 rebuilds the background
% (21 frames read from 0), then plays all 80 frames from the start.
writeCommand(tc, 'seek 0');
trafficBackend(writeCfg(tc, struct('background', struct('bootstrap_frames', 5, ...
    'bootstrap_interval_s', 0.5, 'seek_rebuild_s', 0.5))));
s = readStatus(tc);
tc.verifyEqual(s.state, 'ended');
tc.verifyEqual(s.frame_idx, 80, 'AbsTol', 1);
end

function testOverlayOffWritesPlainFrame(tc)
writeCommand(tc, 'overlay off');
trafficBackend(writeCfg(tc));
s = readStatus(tc);
tc.verifyFalse(s.overlay);
img = imread(fullfile(tc.TestData.dir, 'annotated.jpg'));
yellow = img(:, :, 1) > 200 & img(:, :, 2) > 200 & img(:, :, 3) < 80;
tc.verifyEqual(nnz(yellow), 0, 'no ROI outline');
red = img(:, :, 1) > 200 & img(:, :, 2) < 120;
tc.verifyEqual(nnz(red), 0, 'no red tint');
end

function testPauseSeekWhilePausedAndStop(tc)
% Paused before the first frame: status says paused. A seek while paused
% processes exactly one frame at the new position, then stays paused.
writeCommand(tc, 'pause');
log = containers.Map();
t = timer('Tag', 'test_tb', 'ExecutionMode', 'fixedSpacing', 'Period', 0.1, 'BusyMode', 'drop');
t.TimerFcn = @(~, ~) pauseTick(tc, log);
start(t);
cleanup = onCleanup(@() stopTimer(t));
trafficBackend(writeCfg(tc, struct('source', struct('mode', 'file', 'path', tc.TestData.video, 'loop', true))));
tc.verifyTrue(isKey(log, 'first'), 'a paused status was written');
tc.verifyEqual(log('first').frame_idx, 0, 'nothing processed while paused');
tc.verifyTrue(isKey(log, 'after'), 'one frame after the seek');
after = log('after');
tc.verifyEqual(after.state, 'paused');
tc.verifyEqual(after.frame_idx, 1);
tc.verifyEqual(after.video_t, 5, 'AbsTol', 0.15);
tc.verifyEqual(readStatus(tc).state, 'stopped');
end

function pauseTick(tc, log)
try
    s = readStatus(tc);
catch
    return
end
if ~strcmp(s.state, 'paused')
    return
end
if ~isKey(log, 'first')
    log('first') = s;
    writeCommand(tc, 'seek 5');
elseif ~isKey(log, 'after') && s.frame_idx == 1
    log('after') = s;
    writeCommand(tc, 'stop');
end
end

function stopTimer(t)
stop(t);
delete(t);
end

function testMalformedPlaybackCommandsAreIgnored(tc)
for bad = {'seek', 'seek abc', 'overlay maybe', 'pause now'}
    writeCommand(tc, bad{1});
    tc.verifyWarning(@() trafficBackend(writeCfg(tc)), 'traffic:command:unknown', bad{1});
    tc.verifyEqual(readStatus(tc).state, 'ended');
end
end
