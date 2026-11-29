function evaluateOffline(videoPath, cfgPath, outCsv)
%EVALUATEOFFLINE Headless batch run over a whole video for evaluation (docs/SPEC.md 5, 10).
%   evaluateOffline(videoPath, cfgPath, outCsv) processes the video with the
%   settings in cfgPath (its source settings are replaced: this video, no
%   looping) and writes outCsv with one row per second of video:
%     t_s,occupancy_smooth,label
%   No images or status files are written.
%
%   Time is the video's own time (frame timestamps), not the wall clock, so
%   smoothing and dwell behave as they would at real-time speed however
%   fast the machine is.
%
%   The background is built from samples spread over the start of the
%   video, then the video is rewound to t = 0 so the output covers the
%   whole clip and lines up with ground truth labelled from 0 s.
%   If an automatic background reset happens, its rebuild consumes video
%   and those seconds have no rows.

cfg = loadConfig(cfgPath);
cfg.source.mode = 'file';
cfg.source.path = char(videoPath);
cfg.source.loop = false;

src = openSource(cfg);
first = cfg;
first.proc.frame_step = 1;
[f0, ok, src] = getFrame(src, first);
if ~ok
    error('traffic:source:noFrames', 'Video %s has no frames.', src.path);
end
[~, rgb0] = preprocess(f0, cfg);
roi = makeRoiMask(cfg, size(rgb0, 1), size(rgb0, 2));
[bg, src] = buildBackground(src, cfg, roi);
state = initState(cfg, roi);
src.reader.CurrentTime = 0;

rows = zeros(0, 2);
labels = {};
nextSecond = 0;
while true
    if state.bg.resetRequested
        [bg, src, state, info] = recalibrateBackground(bg, src, cfg, roi, state, 'auto');
        if info.ok
            fresh = initState(cfg, roi);
            state.cls = fresh.cls;
            state.zones = fresh.zones;
        end
    end
    [frame, ok, src] = getFrame(src, cfg);
    if ~ok
        break
    end
    t = max(0, src.reader.CurrentTime - 1 / src.fps);   % time of the frame just read
    [bg, state, r] = processFrame(frame, bg, roi, state, cfg, t);
    if t >= nextSecond
        rows(end + 1, :) = [floor(t), r.occS]; %#ok<AGROW>
        labels{end + 1, 1} = r.label; %#ok<AGROW>
        nextSecond = floor(t) + 1;
    end
end

tmpPath = [char(outCsv) '.tmp'];
fid = fopen(tmpPath, 'w');
if fid < 0
    error('traffic:io:writeFailed', 'Could not write %s.', tmpPath);
end
fprintf(fid, 't_s,occupancy_smooth,label\n');
for i = 1:size(rows, 1)
    fprintf(fid, '%d,%.2f,%s\n', rows(i, 1), rows(i, 2), labels{i});
end
fclose(fid);
atomicMove(tmpPath, char(outCsv));
end
