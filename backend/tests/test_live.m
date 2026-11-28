function tests = test_live
%TEST_LIVE Tests for LIVE mode: openSource, getFrame, buildBackground and
%   trafficBackend reading <shared>/live/latest.jpg + latest.json (SPEC 4.6).
%   Frames are written by the test itself or by a MATLAB timer, which runs
%   while the backend waits in getFrame's pause() between polls.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_live.m'))"
tests = functiontests(localfunctions);
end

function setupOnce(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
end

function setup(tc)
tc.TestData.shared = tempname;
mkdir(fullfile(tc.TestData.shared, 'live'));
end

function teardown(tc)
t = timerfindall('Tag', 'test_live');
if ~isempty(t)
    stop(t);
    delete(t);
end
if isfolder(tc.TestData.shared)
    rmdir(tc.TestData.shared, 's');
end
end

% ---------------------------------------------------------------- helpers
function cfg = liveCfg(tc, extra)
s = struct( ...
    'source', struct('mode', 'live', 'path', 'http://example/video', 'loop', false), ...
    'roi', struct('x', [0 1 1 0], 'y', [0.3 0.3 1 1]), ...
    'proc', struct('width', 160), ...
    'background', struct('bootstrap_frames', 3, 'bootstrap_interval_s', 0.05), ...
    'output', struct('history_every_s', 0.001), ...
    'run', struct('id', 'live_test'));
if nargin > 1
    names = fieldnames(extra);
    for i = 1:numel(names)
        s.(names{i}) = extra.(names{i});
    end
end
p = fullfile(tc.TestData.shared, 'config.json');
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function writeFrame(shared, seq, img)
% Same order and atomic renames as ingest/grabber.py: JPEG first, then JSON.
% Never throws: an error inside a timer callback would stop the timer for
% good and leave the backend waiting forever.
d = fullfile(shared, 'live');
try
    imwrite(img, fullfile(d, 'latest.jpg.tmp'), 'jpg', 'Quality', 95);
    atomicMove(fullfile(d, 'latest.jpg.tmp'), fullfile(d, 'latest.jpg'));
    meta = struct('seq', seq, 'ts', char(datetime('now', 'Format', 'yyyy-MM-dd''T''HH:mm:ss')), ...
        'width', size(img, 2), 'height', size(img, 1));
    fid = fopen(fullfile(d, 'latest.json.tmp'), 'w'); fwrite(fid, jsonencode(meta)); fclose(fid);
    atomicMove(fullfile(d, 'latest.json.tmp'), fullfile(d, 'latest.json'));
catch
end
end

function img = roadFrame(k)
% Road with a bright car whose position depends on k.
[X, Y] = meshgrid(1:160, 1:120);
road = uint8(90 + 30 * X / 160 + 8 * mod(Y, 5) / 5);
img = cat(3, road, road, road);
c = mod(12 * k, 120) + 10;
img(60:79, c:c + 29, :) = 240;
end

function t = feedTimer(shared, period, nFrames, afterFn)
% Writes frames seq 1..nFrames every period seconds, then calls afterFn(shared).
t = timer('Tag', 'test_live', 'ExecutionMode', 'fixedSpacing', 'Period', period, ...
    'TasksToExecute', nFrames + 1, 'BusyMode', 'queue');
t.UserData = 0;
t.TimerFcn = @(obj, ~) tick(obj, shared, nFrames, afterFn);
end

function tick(obj, shared, nFrames, afterFn)
k = obj.UserData + 1;
obj.UserData = k;
if k <= nFrames
    writeFrame(shared, k, roadFrame(k));
elseif ~isempty(afterFn)
    afterFn(shared);
end
end

function writeStop(shared)
try
    fid = fopen(fullfile(shared, 'command.txt'), 'w'); fwrite(fid, 'stop'); fclose(fid);
catch
end
end

% ======================================================== openSource
function testOpenLiveSource(tc)
src = openSource(liveCfg(tc), tc.TestData.shared);
tc.verifyEqual(src.mode, 'live');
tc.verifyEqual(src.dir, fullfile(tc.TestData.shared, 'live'));
tc.verifyEqual(src.lastSeq, -1);
tc.verifyTrue(isnan(src.width));
end

% ========================================================== getFrame
function testGetFrameNewSeqOnly(tc)
cfg = liveCfg(tc);
src = openSource(cfg, tc.TestData.shared);
[f, ok, src] = getFrame(src, cfg);
tc.verifyFalse(ok, 'no frame yet');
tc.verifyEmpty(f);

writeFrame(tc.TestData.shared, 7, roadFrame(1));
[f, ok, src] = getFrame(src, cfg);
tc.verifyTrue(ok);
tc.verifySize(f, [120 160 3]);
tc.verifyEqual(src.lastSeq, 7);
tc.verifyEqual([src.height src.width], [120 160]);

[~, ok, src] = getFrame(src, cfg);
tc.verifyFalse(ok, 'same seq is not a new frame');

writeFrame(tc.TestData.shared, 8, roadFrame(2));
[~, ok, src] = getFrame(src, cfg);
tc.verifyTrue(ok);
tc.verifyEqual(src.lastSeq, 8);

writeFrame(tc.TestData.shared, 0, roadFrame(3));     % grabber restarted: seq changed
[~, ok] = getFrame(src, cfg);
tc.verifyTrue(ok, 'any change of seq counts as a new frame');
end

function testMidSwapFilesAreRetried(tc)
cfg = liveCfg(tc);
src = openSource(cfg, tc.TestData.shared);
d = fullfile(tc.TestData.shared, 'live');
fid = fopen(fullfile(d, 'latest.json'), 'w'); fwrite(fid, '{"seq": 3'); fclose(fid);   % truncated
[~, ok, src] = getFrame(src, cfg);
tc.verifyFalse(ok);
fid = fopen(fullfile(d, 'latest.json'), 'w'); fwrite(fid, '{"seq": 3}'); fclose(fid);
fid = fopen(fullfile(d, 'latest.jpg'), 'w'); fwrite(fid, 'not a jpeg'); fclose(fid);
[~, ok, src] = getFrame(src, cfg);
tc.verifyFalse(ok, 'unreadable JPEG');
tc.verifyEqual(src.lastSeq, -1, 'seq not consumed, so it is retried');
writeFrame(tc.TestData.shared, 3, roadFrame(1));
[~, ok, src] = getFrame(src, cfg);
tc.verifyTrue(ok);
tc.verifyEqual(src.lastSeq, 3);
end

% =================================================== buildBackground
function testBackgroundUsesWallClockSpacing(tc)
% Plain gray processing: adapthisteq is content-dependent, so a road frame
% without the car would not process like the median of frames with it.
cfg = liveCfg(tc, struct('background', struct('bootstrap_frames', 3, 'bootstrap_interval_s', 0.4), ...
    'preprocess', struct('contrast', 'none', 'median_k', 1)));
src = openSource(cfg, tc.TestData.shared);
roi = true(120, 160);
t = feedTimer(tc.TestData.shared, 0.05, 60, []);
start(t);
tic;
[bg, src] = buildBackground(src, cfg, roi);
elapsed = toc;
stop(t);
tc.verifyEqual(bg.nFrames, 3);
tc.verifyGreaterThanOrEqual(elapsed, 0.8, 'samples are at least 0.4 s apart');
tc.verifyGreaterThan(src.lastSeq, 8, 'frames in between were skipped');
road = roadFrame(0); road(60:79, :, :) = road(80:99, :, :);   % car rows replaced by road
expected = preprocess(road, cfg);                              % same processing as the samples
tc.verifyEqual(bg.gray(90:110, :), single(expected(90:110, :)), 'AbsTol', single(4), ...
    'rows the car never covers match the processed road');
end

% ===================================================== trafficBackend
function testBackendRunsOnLiveFramesAndStops(tc)
liveCfg(tc);
t = feedTimer(tc.TestData.shared, 0.05, 40, @writeStop);
start(t);
trafficBackend(fullfile(tc.TestData.shared, 'config.json'));
stop(t);
s = jsondecode(fileread(fullfile(tc.TestData.shared, 'status.json')));
tc.verifyEqual(s.state, 'stopped');
tc.verifyGreaterThan(s.frame_idx, 10, 'live frames were processed');
tc.verifyLessThanOrEqual(s.frame_idx, 40, 'each frame processed at most once');
h = readtable(fullfile(tc.TestData.shared, 'history.csv'), 'TextType', 'string');
tc.verifyGreaterThan(max(h.occupancy_raw), 0, 'the moving car is detected');
end

function testStallIsReportedAndRecovers(tc)
% 30 frames, then nothing for ~3.5 s, then 15 more frames, then stop.
liveCfg(tc);
shared = tc.TestData.shared;
log = containers.Map('KeyType', 'double', 'ValueType', 'any');
t = timer('Tag', 'test_live', 'ExecutionMode', 'fixedSpacing', 'Period', 0.05, 'BusyMode', 'queue');
t.UserData = 0;
t.TimerFcn = @(obj, ~) stallTick(obj, shared, log);
start(t);
trafficBackend(fullfile(shared, 'config.json'));
stop(t);
msgs = values(log);
stallMsgs = msgs(cellfun(@(m) contains(m, 'No new frames from the live source'), msgs));
tc.verifyNotEmpty(stallMsgs, 'stall reported in status.json while frames stopped');
s = jsondecode(fileread(fullfile(shared, 'status.json')));
tc.verifyEqual(s.state, 'stopped');
tc.verifyGreaterThan(s.frame_idx, 30, 'frames after the stall were processed too');
end

function stallTick(obj, shared, log)
k = obj.UserData + 1;
obj.UserData = k;
if k <= 30 || (k > 100 && k <= 115)          % ticks 31..100: ~3.5 s without frames
    writeFrame(shared, k, roadFrame(k));
elseif k > 115
    writeStop(shared);
end
if k > 31 && k <= 100
    try
        s = jsondecode(fileread(fullfile(shared, 'status.json')));
        log(k) = s.message;
    catch
    end
end
end

function testStopWhileWaitingForFirstFrame(tc)
% No frames ever arrive; a stop command must still end the run cleanly.
liveCfg(tc);
shared = tc.TestData.shared;
t = timer('Tag', 'test_live', 'StartDelay', 1.5, 'TimerFcn', @(~, ~) writeStop(shared));
start(t);
tic;
trafficBackend(fullfile(shared, 'config.json'));
tc.verifyLessThan(toc, 10);
s = jsondecode(fileread(fullfile(shared, 'status.json')));
tc.verifyEqual(s.state, 'stopped');
tc.verifyEqual(s.frame_idx, 0);
end

function testStopDuringLiveBootstrap(tc)
% Two frames arrive, then nothing: the background needs 3, so the backend
% is stuck in buildBackground when the stop command comes.
liveCfg(tc);
shared = tc.TestData.shared;
t = timer('Tag', 'test_live', 'ExecutionMode', 'fixedSpacing', 'Period', 0.3, 'TasksToExecute', 8, ...
    'BusyMode', 'queue');
t.UserData = 0;
t.TimerFcn = @(obj, ~) bootstrapTick(obj, shared);
start(t);
trafficBackend(fullfile(shared, 'config.json'));
s = jsondecode(fileread(fullfile(shared, 'status.json')));
tc.verifyEqual(s.state, 'stopped');
end

function bootstrapTick(obj, shared)
k = obj.UserData + 1;
obj.UserData = k;
if k <= 2
    writeFrame(shared, k, roadFrame(k));
elseif k == 8
    writeStop(shared);
end
end

function testWaitsForFirstFrame(tc)
% No frame for ~1.5 s: status says it is waiting; then frames arrive.
liveCfg(tc);
shared = tc.TestData.shared;
log = containers.Map('KeyType', 'double', 'ValueType', 'any');
t = timer('Tag', 'test_live', 'ExecutionMode', 'fixedSpacing', 'Period', 0.05, 'BusyMode', 'queue');
t.UserData = 0;
t.TimerFcn = @(obj, ~) firstFrameTick(obj, shared, log);
start(t);
trafficBackend(fullfile(shared, 'config.json'));
stop(t);
msgs = values(log);
tc.verifyTrue(any(cellfun(@(m) contains(m, 'Waiting for the first frame'), msgs)));
s = jsondecode(fileread(fullfile(shared, 'status.json')));
tc.verifyEqual(s.state, 'stopped');
tc.verifyGreaterThan(s.frame_idx, 0);
end

function firstFrameTick(obj, shared, log)
k = obj.UserData + 1;
obj.UserData = k;
if k <= 30
    try
        s = jsondecode(fileread(fullfile(shared, 'status.json')));
        log(k) = s.message;
    catch
    end
elseif k <= 70
    writeFrame(shared, k, roadFrame(k));
else
    writeStop(shared);
end
end
