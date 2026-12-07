function trafficBackend(cfgPath)
%TRAFFICBACKEND Headless main loop of the traffic density backend (docs/SPEC.md 5.1).
%   trafficBackend(cfgPath) reads the config, opens the source, builds the
%   background, then processes frames until stopped. All runtime files are
%   written to the folder that contains cfgPath (shared/ in normal use):
%   status.json, the four JPEGs and history.csv.
%
%   Started by the UI as
%     matlab -batch "addpath('backend'); trafficBackend('shared/config.json')"
%
%   status.json states: starting -> bootstrapping (progress 0..1) ->
%   running (or paused) -> stopped (command), ended (file finished,
%   source.loop false) or error (message set; the error is rethrown so
%   matlab -batch exits with a non-zero code). stopped and ended keep the
%   last frame's values.
%
%   Commands (command.txt in the same folder, read and deleted every loop):
%     stop          exit cleanly, state=stopped
%     recalibrate   rebuild the background (recalibrateBackground)
%   Playback commands for the Live Monitor (extension beyond SPEC 4.2,
%   README):
%     pause         stop reading frames; the outputs keep the last frame
%                   and status.json says state=paused (rewritten about
%                   twice a second, so the UI can tell it from a dead
%                   backend). Commands and config edits are still handled.
%     resume        continue reading frames
%     seek <s>      file mode: jump to <s> seconds of video (clamped to
%                   the video). Smoothing, hysteresis and dwell restart;
%                   a jump longer than background.seek_rebuild_s also
%                   rebuilds the background (the light may differ), then
%                   playback continues from <s>. While paused, one frame
%                   is processed so the panels show the new moment. A live
%                   source cannot seek (the status message says so).
%     overlay on|off  draw the detections and ROI on annotated.jpg or not
%                   (the frame is redrawn at once when paused)
%   Automatic background resets requested by updateBackground are handled
%   here too. After any recalibration the label restarts from the plain
%   thresholds, like the first label after bootstrap.
%
%   Hot reload (SPEC 4.1): the config file is checked about once per second
%   (reloadConfigIfChanged).
%     source changed                      reopen the source, re-bootstrap
%     roi, proc or preprocess changed     re-bootstrap (new ROI mask,
%                                         background and state)
%     morphology or perspective changed   rebuild structuring elements /
%                                         perspective weights
%     anything else                       applies from the next frame
%   An invalid config at startup is an error (state=error, exit). An invalid
%   edit while running is not applied: the backend keeps the last good
%   config and status.json "message" explains why until the file is fixed.
%
%   LIVE mode (frames from ingest/grabber.py in <shared>/live): the backend
%   waits for the first frame (state=starting with a message), never ends by
%   itself, and while no new frame arrives for 2 s it keeps writing
%   state=running with the last values and "No new frames from the live
%   source for N s." so the UI can tell a stalled source from a dead backend.

% Live source: after this long without a new frame, status.json says so
% (refreshed every HEARTBEAT_S). Display behaviour, not tunables.
LIVE_STALL_S = 2;
HEARTBEAT_S = 1;
% While paused: status.json is rewritten every PAUSE_BEAT_S and commands
% are checked every PAUSE_POLL_S. Display behaviour, not tunables.
PAUSE_BEAT_S = 0.5;
PAUSE_POLL_S = 0.05;

cfgPath = absolutePath(char(cfgPath));
sharedDir = fileparts(cfgPath);
runId = runIdFromRawConfig(cfgPath);
cleaner = onCleanup(@() markStoppedIfInterrupted(sharedDir));

try
    writeStatus(sharedDir, runId, 'starting');
    cfg = loadConfig(cfgPath);
    runId = cfg.run.id;
    writeStatus(sharedDir, runId, 'starting');

    runClock = tic;
    progress = bootstrapProgress(sharedDir, runId);
    waiting = waitingBeat(sharedDir, runId);
    src = openSource(cfg, sharedDir);
    [roi, bg, src, state] = bootstrap(src, cfg, progress, waiting);
    [~, ~, watch] = reloadConfigIfChanged(cfg, cfgPath, [], toc(runClock));
    lastFrameT = toc(runClock);         % for the live-source stall message
    lastBeatT = 0;

    frameIdx = 0;
    frameTimes = zeros(0, 1);
    finalState = 'stopped';
    lastValues = struct('frame_idx', 0, 'progress', 1);
    notice = '';            % runtime message (failed recalibration or reload)
    paused = false;         % Live Monitor playback (pause / resume / seek)
    stepOnce = false;       % process one frame while paused (after a seek)
    overlay = true;         % annotated.jpg with detections and ROI outline
    lastR = [];             % last processFrame result, to redraw annotated.jpg
    lastOut = [];           % last frame written (r, info), for the images it skipped
    lastPauseBeat = -Inf;
    while true
        [cmd, arg] = readAndClearCommand(sharedDir);
        switch cmd
            case 'stop'
                break
            case 'recalibrate'
                [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, 'manual', progress);
            case 'pause'
                paused = true;
                lastPauseBeat = -Inf;
                state = flushImages(sharedDir, lastOut, bg, roi, state, cfg);
            case 'resume'
                paused = false;
                frameTimes = zeros(0, 1);          % FPS restarts after the pause
                lastFrameT = toc(runClock);        % a live source did not stall
            case 'overlay'
                overlay = arg;
                lastValues.overlay = overlay;
                if ~isempty(lastR) && isequal(size(lastR.fg), size(state.out.roiEdge))
                    try
                        writeAnnotated(sharedDir, lastR.rgb, lastR.fg, state.out.roiEdge, overlay, ...
                            cfg.output.jpeg_quality);
                    catch e
                        if ~strcmp(e.identifier, 'traffic:io:moveFailed')
                            rethrow(e);
                        end                          % busy file: the next frame redraws it
                    end
                end
                lastPauseBeat = -Inf;
            case 'seek'
                [src, bg, state, notice, moved] = seekTo(arg, src, bg, cfg, roi, state, progress);
                stepOnce = moved && paused;
                lastFrameT = toc(runClock);
        end
        if state.bg.resetRequested
            [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, 'auto', progress);
        end

        [newCfg, changed, watch] = reloadConfigIfChanged(cfg, cfgPath, watch, toc(runClock));
        if changed.any
            try
                [src, roi, bg, state] = applyConfig(newCfg, changed, src, roi, bg, state, ...
                    progress, waiting, sharedDir);
                lastFrameT = toc(runClock);
                cfg = newCfg;
                notice = '';
            catch e
                notice = ['Config change could not be applied: ' e.message];
            end
        end

        if paused && ~stepOnce
            if toc(runClock) - lastPauseBeat >= PAUSE_BEAT_S
                v = lastValues;
                v.fps = 0;
                v.message = firstNonEmpty(watch.message, notice);
                v.overlay = overlay;
                writeStatus(sharedDir, runId, 'paused', v);
                lastPauseBeat = toc(runClock);
            end
            pause(PAUSE_POLL_S);
            continue
        end

        [frame, ok, src] = getFrame(src, cfg);
        if ~ok
            if sourceEnded(src, cfg)
                finalState = 'ended';
                break
            end
            if strcmp(src.mode, 'live')
                % No new frame yet. Keep status.json fresh and say why, so the
                % UI can tell a stalled camera from a dead backend.
                idle = toc(runClock) - lastFrameT;
                if idle >= LIVE_STALL_S && toc(runClock) - lastBeatT >= HEARTBEAT_S
                    v = lastValues;
                    v.fps = 0;
                    v.message = sprintf('No new frames from the live source for %.0f s.', idle);
                    writeStatus(sharedDir, runId, 'running', v);
                    lastBeatT = toc(runClock);
                end
                continue
            end
            error('traffic:source:readFailed', 'Could not read the next video frame.');
        end
        lastFrameT = toc(runClock);

        tNow = toc(runClock);
        tMedia = videoPosition(src);     % video time for files, NaN (wall clock) live
        [bg, state, r] = processFrame(frame, bg, roi, state, cfg, tNow, tMedia);
        lastR = struct('rgb', r.rgb, 'fg', r.fg);

        frameIdx = frameIdx + 1;
        [fps, frameTimes] = recentFps(frameTimes, toc(runClock));
        showOnce = stepOnce;               % paused: this frame must reach every panel
        if stepOnce
            fps = 0;                       % a single frame shown while paused
            stepOnce = false;
            lastPauseBeat = -Inf;          % say "paused" again right away
        end
        info = struct('runId', runId, 'frameIdx', frameIdx, 'fps', fps, 'tNow', tNow, 'force', showOnce, ...
            'message', firstNonEmpty(watch.message, notice), 'overlay', overlay);
        [videoT, videoDuration] = videoPosition(src);
        if ~isnan(videoT)
            info.videoT = videoT;
            info.videoDuration = videoDuration;
        end
        state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg);
        lastOut = struct('r', r, 'info', info);
        lastValues = struct('frame_idx', frameIdx, 'occupancy_raw', r.occ, ...
            'occupancy_smooth', r.occS, 'label', r.label, 'blob_count', r.blobs.count, ...
            'bg_age_s', posixtime(datetime('now')) - bg.builtAt, 'progress', 1, ...
            'video_t', videoT, 'video_duration', videoDuration, 'overlay', overlay, ...
            'zones', {zoneCells(r)}, 'traffic', trafficStatus(r, size(r.fg)));
    end
    flushImages(sharedDir, lastOut, bg, roi, state, cfg);
    writeStatus(sharedDir, runId, finalState, lastValues);
catch e
    if strcmp(e.identifier, 'traffic:stopRequested')
        writeStatus(sharedDir, runId, 'stopped', struct('message', 'Stopped during startup.'));
        return
    end
    try
        writeStatus(sharedDir, runId, 'error', struct('message', e.message));
    catch
        % status.json itself could not be written; the rethrow below still
        % reports the original error on stderr.
    end
    rethrow(e);
end
end

% -------------------------------------------------------------------------
function state = flushImages(sharedDir, last, bg, roi, state, cfg)
% writeOutputs writes the images at the app's display rate. When the run is
% paused or ends, write the last frame's images it skipped, so every panel
% shows the same, final frame.
if isempty(last) || ~isequal(size(last.r.fg), size(state.out.roiEdge)) ...
        || (state.out.lastMainT >= last.info.tNow && state.out.lastSideT >= last.info.tNow)
    return
end
last.info.force = true;
state = writeOutputs(sharedDir, last.r, bg, roi, last.info, state, cfg);
end

% -------------------------------------------------------------------------
function [roi, bg, src, state] = bootstrap(src, cfg, progress, waiting)
% First frame -> processed size -> ROI mask -> background -> fresh state.
% A live source may not have a frame yet: wait for one, calling waiting()
% about once a second so status.json shows why.
HEARTBEAT_S = 1;
first = cfg;
first.proc.frame_step = 1;
[f0, ok, src] = getFrame(src, first);
if strcmp(src.mode, 'live')
    t = tic;
    lastBeat = -Inf;
    while ~ok
        if toc(t) - lastBeat >= HEARTBEAT_S
            waiting(toc(t));
            lastBeat = toc(t);
        end
        [f0, ok, src] = getFrame(src, first);
    end
end
if ~ok
    error('traffic:source:noFrames', 'The source returned no frame to start with.');
end
[~, rgb0] = preprocess(f0, cfg);
roi = makeRoiMask(cfg, size(rgb0, 1), size(rgb0, 2));
[bg, src] = buildBackground(src, cfg, roi, progress);
state = initState(cfg, roi);
end

function [src, roi, bg, state] = applyConfig(newCfg, changed, src, roi, bg, state, progress, waiting, sharedDir)
% Build everything the change needs into new variables; the caller only
% switches to them if this returns without error.
if changed.needsRebootstrap
    if changed.needsReopen
        src = openSource(newCfg, sharedDir);
    end
    out = state.out;                              % keep history.csv continuity
    [roi, bg, src, state] = bootstrap(src, newCfg, progress, waiting);
    state.out.historyStarted = out.historyStarted;
    state.out.lastHistoryT = out.lastHistoryT;
elseif changed.needsStateRebuild
    fresh = initState(newCfg, roi);
    state.se = fresh.se;
    state.occ = fresh.occ;
    state.scale = fresh.scale;
    state.ground = fresh.ground;
    state.zones = fresh.zones;
    state.trk = fresh.trk;
end
end

function runId = runIdFromRawConfig(cfgPath)
% Best effort, so an invalid config still reports its run id in the error.
runId = 'unknown';
try
    raw = jsondecode(fileread(cfgPath));
    id = raw.run.id;
    if ischar(id) && ~isempty(regexp(id, '^[A-Za-z0-9_-]+$', 'once'))
        runId = id;
    end
catch
end
end

function p = absolutePath(p)
if isempty(regexp(p, '^([A-Za-z]:[\\/]|[\\/]{2}|/)', 'once'))
    p = fullfile(pwd, p);
end
end

function fn = bootstrapProgress(sharedDir, runId)
% Also called about once a second while a live bootstrap waits for frames,
% so a stop command is honoured there too.
fn = @(p) progressBeat(sharedDir, runId, p);
end

function progressBeat(sharedDir, runId, p)
stopIfRequested(sharedDir);
writeStatus(sharedDir, runId, 'bootstrapping', struct('progress', p));
end

function fn = waitingBeat(sharedDir, runId)
fn = @(s) waitBeat(sharedDir, runId, s);
end

function waitBeat(sharedDir, runId, s)
stopIfRequested(sharedDir);
writeStatus(sharedDir, runId, 'starting', struct('message', ...
    sprintf('Waiting for the first frame from the live source (%.0f s).', s)));
end

function stopIfRequested(sharedDir)
% During startup and bootstrap the main loop is not reading command.txt;
% a stop there unwinds to trafficBackend, which exits with state=stopped.
path = fullfile(sharedDir, 'command.txt');
if ~isfile(path)
    return
end
try
    cmd = lower(strtrim(fileread(path)));
catch
    return
end
if strcmp(cmd, 'stop')
    delete(path);
    error('traffic:stopRequested', 'Stop requested during startup.');
end
end

function [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, reason, progress)
[bg, src, state, info] = recalibrateBackground(bg, src, cfg, roi, state, reason, progress);
if info.ok
    fresh = initState(cfg, roi);
    state.cls = fresh.cls;     % next label uses the plain thresholds again
    state.zones = fresh.zones;
    notice = '';
else
    notice = sprintf('Recalibration (%s) failed, previous background kept: %s', reason, info.message);
    warning('traffic:background:recalibrateFailed', '%s', notice);
end
end

function [cmd, arg] = readAndClearCommand(sharedDir)
% One command per write (SPEC 4.2, plus the playback commands in the
% header). Returns cmd '' when there is none; unknown text is ignored with
% a warning. arg: seconds for seek, true/false for overlay, else [].
cmd = '';
arg = [];
path = fullfile(sharedDir, 'command.txt');
if ~isfile(path)
    return
end
try
    text = lower(strtrim(fileread(path)));
    delete(path);
catch
    return               % file being written right now; read it next loop
end
parts = strsplit(text);
switch parts{1}
    case {'stop', 'recalibrate', 'pause', 'resume'}
        if numel(parts) == 1
            cmd = parts{1};
        end
    case 'overlay'
        if numel(parts) == 2 && any(strcmp(parts{2}, {'on', 'off'}))
            cmd = 'overlay';
            arg = strcmp(parts{2}, 'on');
        end
    case 'seek'
        if numel(parts) == 2
            v = str2double(parts{2});
            if isfinite(v)
                cmd = 'seek';
                arg = v;
            end
        end
end
if isempty(cmd)
    warning('traffic:command:unknown', 'Ignoring unknown command "%s".', text);
end
end

function [src, bg, state, notice, moved] = seekTo(t, src, bg, cfg, roi, state, progress)
% Jump to t seconds of a video file (see the header). moved is false for a
% live source, which cannot seek.
notice = '';
moved = false;
if ~strcmp(src.mode, 'file')
    notice = 'Jumping is only possible when the source is a video file.';
    return
end
t = min(max(t, 0), max(0, src.reader.Duration - 1 / src.fps));
from = src.reader.CurrentTime;
src.reader.CurrentTime = t;
if abs(t - from) > cfg.background.seek_rebuild_s
    [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, 'manual', progress);
    src.reader.CurrentTime = t;          % the rebuild read ahead; play from t
else
    fresh = initState(cfg, roi);
    state.cls = fresh.cls;               % smoothing, hysteresis and dwell restart
    state.zones = fresh.zones;
end
moved = true;
end

function [t, duration] = videoPosition(src)
% Time of the frame just read and the video's length (file mode), else NaN.
if strcmp(src.mode, 'file')
    t = max(0, src.reader.CurrentTime - 1 / src.fps);
    duration = src.reader.Duration;
else
    t = NaN;
    duration = NaN;
end
end

function z = zoneCells(r)
% Same shape as writeOutputs puts in status.json (kept for paused heartbeats).
if isempty(r.zones)
    z = [];
else
    z = num2cell(r.zones);
end
end

function s = firstNonEmpty(a, b)
if isempty(a)
    s = b;
else
    s = a;
end
end

function tf = sourceEnded(src, cfg)
tf = strcmp(src.mode, 'file') && ~cfg.source.loop && ~hasFrame(src.reader);
end

function [fps, times] = recentFps(times, tNow)
% Processed frames per second over the last FPS_WINDOW_S seconds (display
% value only, not a tunable).
FPS_WINDOW_S = 2;
times(end + 1, 1) = tNow;
times = times(times > tNow - FPS_WINDOW_S);
if numel(times) >= 2
    fps = (numel(times) - 1) / (times(end) - times(1));
else
    fps = 0;
end
end

function markStoppedIfInterrupted(sharedDir)
% Runs on any exit, including Ctrl+C. Only overwrite a state that says the
% backend is still active; never overwrite ended, stopped or error. Keeps
% the last values.
try
    s = jsondecode(fileread(fullfile(sharedDir, 'status.json')));
    if any(strcmp(s.state, {'starting', 'bootstrapping', 'running', 'paused'}))
        keep = rmfield(s, {'run_id', 'state', 'timestamp'});
        keep.fps = 0;
        keep.message = 'Backend exited without a stop command.';
        writeStatus(sharedDir, s.run_id, 'stopped', keep);
    end
catch
end
end
