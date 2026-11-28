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
%   with a non-zero code).
%
%   Commands (command.txt in the same folder, read and deleted every loop):
%     stop          exit cleanly, state=stopped
%     recalibrate   rebuild the background (recalibrateBackground)
%   Automatic background resets requested by updateBackground are handled
%   here too. After any recalibration the label restarts from the plain
%   thresholds, like the first label after bootstrap.
%
%   Not yet implemented (milestone M3): config hot reload.

cfgPath = absolutePath(char(cfgPath));
sharedDir = fileparts(cfgPath);
runId = 'unknown';
cleaner = onCleanup(@() markStoppedIfInterrupted(sharedDir));

try
    writeStatus(sharedDir, runId, 'starting');
    cfg = loadConfig(cfgPath);
    runId = cfg.run.id;
    writeStatus(sharedDir, runId, 'starting');

    runClock = tic;
    src = openSource(cfg);
    first = cfg;
    first.proc.frame_step = 1;
    [f0, ok, src] = getFrame(src, first);
    if ~ok
        error('traffic:source:noFrames', 'The source returned no frame to start with.');
    end
    [~, rgb0] = preprocess(f0, cfg);
    roi = makeRoiMask(cfg, size(rgb0, 1), size(rgb0, 2));
    [bg, src] = buildBackground(src, cfg, roi, bootstrapProgress(sharedDir, runId));
    state = initState(cfg, roi);

    frameIdx = 0;
    frameTimes = zeros(0, 1);
    finalState = 'stopped';
    while true
        switch readAndClearCommand(sharedDir)
            case 'stop'
                break
            case 'recalibrate'
                [bg, src, state] = recalibrate(bg, src, cfg, roi, state, 'manual', sharedDir, runId);
        end
        if state.bg.resetRequested
            [bg, src, state] = recalibrate(bg, src, cfg, roi, state, 'auto', sharedDir, runId);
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
        info = struct('runId', runId, 'frameIdx', frameIdx, 'fps', fps, 'tNow', tNow);
        state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg);
    end
    writeStatus(sharedDir, runId, finalState, struct('frame_idx', frameIdx, 'progress', 1));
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
function p = absolutePath(p)
if isempty(regexp(p, '^([A-Za-z]:[\\/]|[\\/]{2}|/)', 'once'))
    p = fullfile(pwd, p);
end
end

function fn = bootstrapProgress(sharedDir, runId)
fn = @(p) writeStatus(sharedDir, runId, 'bootstrapping', struct('progress', p));
end

function [bg, src, state] = recalibrate(bg, src, cfg, roi, state, reason, sharedDir, runId)
[bg, src, state, info] = recalibrateBackground(bg, src, cfg, roi, state, reason, ...
    bootstrapProgress(sharedDir, runId));
if info.ok
    fresh = initState(cfg, roi);
    state.cls = fresh.cls;     % next label uses the plain thresholds again
else
    warning('traffic:background:recalibrateFailed', 'Recalibration (%s) failed: %s', reason, info.message);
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
% backend is still active; never overwrite ended, stopped or error.
try
    s = jsondecode(fileread(fullfile(sharedDir, 'status.json')));
    if any(strcmp(s.state, {'starting', 'bootstrapping', 'running'}))
        writeStatus(sharedDir, s.run_id, 'stopped', struct('frame_idx', s.frame_idx, ...
            'message', 'Backend exited without a stop command.'));
    end
catch
end
end
