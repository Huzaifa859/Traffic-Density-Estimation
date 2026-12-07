function state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg)
%WRITEOUTPUTS Write the per-frame images, status.json and history.csv (docs/SPEC.md 4.3-4.5).
%   state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg)
%     r     result of processFrame: rgb, g, fg, blobs, occ, occS, label
%     bg    current background model
%     info  runId, frameIdx, fps, tNow (s), optional message (status.json
%           "message", for example a rejected config change), optional
%           overlay (default true; false writes annotated.jpg without the
%           red tint and ROI outline), optional videoT / videoDuration
%           (file mode: position and length of the video in seconds, for
%           status.json video_t / video_duration)
%
%   Images, all at the processed size and written atomically as JPEG with
%   cfg.output.jpeg_quality:
%     annotated.jpg   frame, foreground tinted red (60% frame + 40% red),
%                     ROI outline in yellow, no text (writeAnnotated)
%     mask.jpg        final foreground mask (white on black)
%     background.jpg  background model, color
%     processed.jpg   preprocessed grayscale frame
%   Writing the images costs more than any processing step, and the app
%   reads them at most every 0.15 s, so annotated.jpg is written at most
%   every MAIN_EVERY_S and the other three at most every SIDE_EVERY_S. The
%   first frame, and one with info.force (a single frame shown while the
%   run is paused), writes all four.
%   status.json gets state=running with this frame's values.
%   If an image cannot be replaced because the UI is reading it at that
%   moment (Windows locks an open file; atomicMove retries a few times),
%   that image is skipped for this frame and state.out.skippedWrites is
%   increased: the next frame writes it again, so the run goes on.
%   history.csv gets a row when cfg.output.history_every_s has passed since
%   the last one (the first frame always writes one). The first row of a
%   run creates the file with its header, replacing an older file; the UI
%   archives previous runs before starting (milestone M6).
%
%   The SPEC lists writeOutputs(...) without fixing its arguments; this
%   signature passes the per-frame results as one struct.

% Display rates, not tunables: the web app polls every 0.15 s and shows the
% side panels small.
MAIN_EVERY_S = 0.15;
SIDE_EVERY_S = 0.5;

q = cfg.output.jpeg_quality;
if ~isequal(size(state.out.roiEdge), size(roi))
    error('traffic:outputs:staleState', 'state.out.roiEdge does not match the ROI size. Rebuild state.');
end
overlay = ~isfield(info, 'overlay') || info.overlay;
skipped = 0;
force = isfield(info, 'force') && info.force;
if ~isfield(state.out, 'lastMainT')       % state from before these fields
    state.out.lastMainT = -Inf;
    state.out.lastSideT = -Inf;
end
% small tolerance: frame times land just under the interval now and then
writeMain = force || info.tNow - state.out.lastMainT >= MAIN_EVERY_S - 0.01;
writeSide = force || info.tNow - state.out.lastSideT >= SIDE_EVERY_S - 0.01;
marks = struct('line', [], 'boxes', zeros(0, 4), 'counted', false(0, 1));
if isfield(r, 'traffic') && ~isempty(r.traffic) && isfield(state, 'trk')
    marks.line = state.trk.lineMask;
    if ~isempty(r.traffic.tracks)
        marks.boxes = vertcat(r.traffic.tracks.bbox);
        marks.counted = [r.traffic.tracks.counted]';
    end
end
if writeMain
    skipped = skipped + skipIfLocked(@() writeAnnotated(sharedDir, r.rgb, r.fg, state.out.roiEdge, overlay, q, marks), ...
        fullfile(sharedDir, 'annotated.jpg'));
    state.out.lastMainT = info.tNow;
end
if writeSide
    skipped = skipped + skipIfLocked(@() writeJpeg(uint8(r.fg) * 255, fullfile(sharedDir, 'mask.jpg'), q), ...
        fullfile(sharedDir, 'mask.jpg'));
    skipped = skipped + skipIfLocked(@() writeJpeg(uint8(bg.rgb), fullfile(sharedDir, 'background.jpg'), q), ...
        fullfile(sharedDir, 'background.jpg'));
    skipped = skipped + skipIfLocked(@() writeJpeg(r.g, fullfile(sharedDir, 'processed.jpg'), q), ...
        fullfile(sharedDir, 'processed.jpg'));
    state.out.lastSideT = info.tNow;
end
state.out.skippedWrites = state.out.skippedWrites + skipped;

message = '';
if isfield(info, 'message')
    message = info.message;
end
video = struct('video_t', NaN, 'video_duration', NaN);
if isfield(info, 'videoT')
    video = struct('video_t', info.videoT, 'video_duration', info.videoDuration);
end
writeStatus(sharedDir, info.runId, 'running', struct( ...
    'frame_idx', info.frameIdx, ...
    'fps', info.fps, ...
    'occupancy_raw', r.occ, ...
    'occupancy_smooth', r.occS, ...
    'label', r.label, ...
    'blob_count', r.blobs.count, ...
    'bg_age_s', posixtime(datetime('now')) - bg.builtAt, ...
    'progress', 1, ...
    'message', message, ...
    'video_t', video.video_t, ...
    'video_duration', video.video_duration, ...
    'overlay', overlay, ...
    'zones', {zoneList(r)}, ...   % braces: struct() would otherwise make one struct per zone
    'traffic', trafficStatus(r, size(r.fg))));

if info.tNow - state.out.lastHistoryT >= cfg.output.history_every_s
    appendHistory(fullfile(sharedDir, 'history.csv'), ~state.out.historyStarted, info, r);
    state.out.historyStarted = true;
    state.out.lastHistoryT = info.tNow;
end
end

% -------------------------------------------------------------------------
function z = zoneList(r)
% status.json "zones": a list even with one zone (jsonencode would write a
% 1-by-1 struct as an object), [] without zones.
if ~isfield(r, 'zones') || isempty(r.zones)
    z = [];
else
    z = num2cell(r.zones);
end
end

function s = num(v, digits)
% A number for the CSV, empty for NaN (pandas reads it as missing).
if isnan(v)
    s = '';
else
    s = sprintf('%.*f', digits, v);
end
end

function n = skipIfLocked(writeFn, finalPath)
% 1 if the file could not be replaced (held open by a reader), else 0.
n = 0;
try
    writeFn();
catch e
    if ~strcmp(e.identifier, 'traffic:io:moveFailed')
        rethrow(e);
    end
    tmp = [finalPath '.tmp'];
    if isfile(tmp)
        delete(tmp);
    end
    n = 1;
end
end

function writeJpeg(img, finalPath, quality)
tmpPath = [finalPath '.tmp'];
imwrite(img, tmpPath, 'jpg', 'Quality', quality);
atomicMove(tmpPath, finalPath);
end

function appendHistory(path, startNew, info, r)
if startNew
    fid = fopen(path, 'w');
else
    fid = fopen(path, 'a');
end
if fid < 0
    error('traffic:io:writeFailed', 'Could not open %s for writing.', path);
end
closer = onCleanup(@() fclose(fid));
if startNew
    fprintf(fid, ['timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps,' ...
        'vehicles_counted,flow_per_min,speed_kmh,density_per_km\n']);
end
t = struct('counted', NaN, 'flow_per_min', NaN, 'speed_kmh', NaN, 'density_per_km', NaN);
if isfield(r, 'traffic') && ~isempty(r.traffic)
    t = r.traffic;
end
fprintf(fid, '%s,%d,%.2f,%.2f,%s,%d,%.2f,%s,%s,%s,%s\n', ...
    char(datetime('now', 'Format', 'yyyy-MM-dd''T''HH:mm:ss')), ...
    info.frameIdx, r.occ, r.occS, r.label, r.blobs.count, info.fps, ...
    num(t.counted, 0), num(t.flow_per_min, 1), num(t.speed_kmh, 1), num(t.density_per_km, 1));
end
