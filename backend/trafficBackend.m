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
%   running -> stopped (command), ended (file finished, source.loop false)
%   or error (message set; the error is rethrown so matlab -batch exits
%   with a non-zero code). stopped and ended keep the last frame's values.
%
%   Commands (command.txt in the same folder, read and deleted every loop):
%     stop          exit cleanly, state=stopped
%     recalibrate   rebuild the background (recalibrateBackground)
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
    src = openSource(cfg);
    [roi, bg, src, state] = bootstrap(src, cfg, progress);
    [~, ~, watch] = reloadConfigIfChanged(cfg, cfgPath, [], toc(runClock));

    frameIdx = 0;
    frameTimes = zeros(0, 1);
    finalState = 'stopped';
    lastValues = struct('frame_idx', 0, 'progress', 1);
    notice = '';            % runtime message (failed recalibration or reload)
    while true
        switch readAndClearCommand(sharedDir)
            case 'stop'
                break
            case 'recalibrate'
                [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, 'manual', progress);
        end
        if state.bg.resetRequested
            [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, 'auto', progress);
        end

        [newCfg, changed, watch] = reloadConfigIfChanged(cfg, cfgPath, watch, toc(runClock));
        if changed.any
            try
                [src, roi, bg, state] = applyConfig(newCfg, changed, cfg, src, roi, bg, state, progress);
                cfg = newCfg;
                notice = '';
            catch e
                notice = ['Config change could not be applied: ' e.message];
            end
        end

        [frame, ok, src] = getFrame(src, cfg);
        if ~ok
            if sourceEnded(src, cfg)
                finalState = 'ended';
                break
            end
            error('traffic:source:readFailed', 'Could not read the next video frame.');
        end

        tNow = toc(runClock);
        [bg, state, r] = processFrame(frame, bg, roi, state, cfg, tNow);

        frameIdx = frameIdx + 1;
        [fps, frameTimes] = recentFps(frameTimes, toc(runClock));
        message = watch.message;
        if isempty(message)
            message = notice;
        end
        info = struct('runId', runId, 'frameIdx', frameIdx, 'fps', fps, 'tNow', tNow, ...
            'message', message);
        state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg);
        lastValues = struct('frame_idx', frameIdx, 'occupancy_raw', r.occ, ...
            'occupancy_smooth', r.occS, 'label', r.label, 'blob_count', r.blobs.count, ...
            'bg_age_s', posixtime(datetime('now')) - bg.builtAt, 'progress', 1);
    end
    writeStatus(sharedDir, runId, finalState, lastValues);
catch e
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
function [roi, bg, src, state] = bootstrap(src, cfg, progress)
% First frame -> processed size -> ROI mask -> background -> fresh state.
first = cfg;
first.proc.frame_step = 1;
[f0, ok, src] = getFrame(src, first);
if ~ok
    error('traffic:source:noFrames', 'The source returned no frame to start with.');
end
[~, rgb0] = preprocess(f0, cfg);
roi = makeRoiMask(cfg, size(rgb0, 1), size(rgb0, 2));
[bg, src] = buildBackground(src, cfg, roi, progress);
state = initState(cfg, roi);
end

function [src, roi, bg, state] = applyConfig(newCfg, changed, oldCfg, src, roi, bg, state, progress) %#ok<INUSL>
% Build everything the change needs into new variables; the caller only
% switches to them if this returns without error.
if changed.needsRebootstrap
    if changed.needsReopen
        src = openSource(newCfg);
    end
    out = state.out;                              % keep history.csv continuity
    [roi, bg, src, state] = bootstrap(src, newCfg, progress);
    state.out.historyStarted = out.historyStarted;
    state.out.lastHistoryT = out.lastHistoryT;
elseif changed.needsStateRebuild
    fresh = initState(newCfg, roi);
    state.se = fresh.se;
    state.occ = fresh.occ;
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
fn = @(p) writeStatus(sharedDir, runId, 'bootstrapping', struct('progress', p));
end

function [bg, src, state, notice] = recalibrate(bg, src, cfg, roi, state, reason, progress)
[bg, src, state, info] = recalibrateBackground(bg, src, cfg, roi, state, reason, progress);
if info.ok
    fresh = initState(cfg, roi);
    state.cls = fresh.cls;     % next label uses the plain thresholds again
    notice = '';
else
    notice = sprintf('Recalibration (%s) failed, previous background kept: %s', reason, info.message);
    warning('traffic:background:recalibrateFailed', '%s', notice);
end
end

function cmd = readAndClearCommand(sharedDir)
% One word per write (SPEC 4.2). Unknown words are ignored with a warning.
cmd = '';
path = fullfile(sharedDir, 'command.txt');
if ~isfile(path)
    return
end
try
    cmd = lower(strtrim(fileread(path)));
    delete(path);
catch
    cmd = '';            % file being written right now; read it next loop
    return
end
if ~any(strcmp(cmd, {'stop', 'recalibrate'}))
    warning('traffic:command:unknown', 'Ignoring unknown command "%s".', cmd);
    cmd = '';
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
    if any(strcmp(s.state, {'starting', 'bootstrapping', 'running'}))
        keep = rmfield(s, {'run_id', 'state', 'timestamp'});
        keep.fps = 0;
        keep.message = 'Backend exited without a stop command.';
        writeStatus(sharedDir, s.run_id, 'stopped', keep);
    end
catch
end
end
