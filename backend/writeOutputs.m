function state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg)
%WRITEOUTPUTS Write the per-frame images, status.json and history.csv (docs/SPEC.md 4.3-4.5).
%   state = writeOutputs(sharedDir, r, bg, roi, info, state, cfg)
%     r     result of processFrame: rgb, g, fg, blobs, occ, occS, label
%     bg    current background model
%     info  runId, frameIdx, fps, tNow (s), optional message (status.json
%           "message", for example a rejected config change)
%
%   Images, all at the processed size and written atomically as JPEG with
%   cfg.output.jpeg_quality:
%     annotated.jpg   frame, foreground tinted red (60% frame + 40% red),
%                     ROI outline in yellow, no text
%     mask.jpg        final foreground mask (white on black)
%     background.jpg  background model, color
%     processed.jpg   preprocessed grayscale frame
%   status.json gets state=running with this frame's values.
%   history.csv gets a row when cfg.output.history_every_s has passed since
%   the last one (the first frame always writes one). The first row of a
%   run creates the file with its header, replacing an older file; the UI
%   archives previous runs before starting (milestone M6).
%
%   The SPEC lists writeOutputs(...) without fixing its arguments; this
%   signature passes the per-frame results as one struct.

q = cfg.output.jpeg_quality;
if ~isequal(size(state.out.roiEdge), size(roi))
    error('traffic:outputs:staleState', 'state.out.roiEdge does not match the ROI size. Rebuild state.');
end
writeJpeg(annotate(r.rgb, r.fg, state.out.roiEdge), fullfile(sharedDir, 'annotated.jpg'), q);
writeJpeg(uint8(r.fg) * 255, fullfile(sharedDir, 'mask.jpg'), q);
writeJpeg(uint8(bg.rgb), fullfile(sharedDir, 'background.jpg'), q);
writeJpeg(r.g, fullfile(sharedDir, 'processed.jpg'), q);

message = '';
if isfield(info, 'message')
    message = info.message;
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
    'message', message));

if info.tNow - state.out.lastHistoryT >= cfg.output.history_every_s
    appendHistory(fullfile(sharedDir, 'history.csv'), ~state.out.historyStarted, info, r);
    state.out.historyStarted = true;
    state.out.lastHistoryT = info.tNow;
end
end

% -------------------------------------------------------------------------
function img = annotate(rgb, fg, edge)
% Blend 60% frame + 40% pure red on foreground pixels, then draw the ROI
% boundary (precomputed boundarymask(roi)) in yellow.
TINT = 0.4;
img = single(rgb);
red = single(reshape([255 0 0], 1, 1, 3));
m = repmat(fg, 1, 1, 3);
tinted = (1 - TINT) * img + TINT * red;
img(m) = tinted(m);
img = uint8(img);

yellow = uint8([255 255 0]);
for c = 1:3
    ch = img(:, :, c);
    ch(edge) = yellow(c);
    img(:, :, c) = ch;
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
    fprintf(fid, 'timestamp,frame_idx,occupancy_raw,occupancy_smooth,label,blob_count,fps\n');
end
fprintf(fid, '%s,%d,%.2f,%.2f,%s,%d,%.2f\n', ...
    char(datetime('now', 'Format', 'yyyy-MM-dd''T''HH:mm:ss')), ...
    info.frameIdx, r.occ, r.occS, r.label, r.blobs.count, info.fps);
end
