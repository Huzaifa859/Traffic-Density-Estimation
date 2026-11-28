function [bg, src] = buildBackground(src, cfg, roi, onProgress)
%BUILDBACKGROUND Initial background model: per-pixel median of sampled frames.
%   [bg, src] = buildBackground(src, cfg, roi) collects
%   cfg.background.bootstrap_frames frames spaced
%   cfg.background.bootstrap_interval_s apart, preprocesses each with
%   preprocess(), and takes the per-pixel median (docs/SPEC.md section 5).
%   Spacing the samples in time means a vehicle covers any given pixel in
%   only a few samples, so the median recovers the empty road.
%
%   [bg, src] = buildBackground(src, cfg, roi, onProgress) also calls
%   onProgress(p) with p from 0 to 1 after each sample. The main loop uses
%   it to write state=bootstrapping with progress to status.json.
%
%   FILE mode spacing: round(fps * bootstrap_interval_s) frames between
%   samples (at least 1). The first sample is the next frame. LIVE mode
%   (wall-clock spacing) is added in milestone M5.
%
%   If the video ends first (source.loop = false), the frames collected so
%   far are used and warning traffic:background:fewFrames is issued. No
%   frames at all is error traffic:background:noFrames.
%
%   bg fields:
%     gray             single H-by-W, 0-255 scale, median of preprocessed gray
%     rgb              single H-by-W-by-3, 0-255 scale, median of resized color
%     nFrames          frames actually used
%     requestedFrames  cfg.background.bootstrap_frames
%     builtAt          POSIX time (s) the model was built, for bg_age_s
%   gray is single rather than the SPEC's uint8 so that the running-average
%   update in updateBackground is not rounded away (see README).

if nargin < 4 || isempty(onProgress)
    onProgress = @(p) [];
end
if ~islogical(roi) || ~ismatrix(roi) || ~any(roi(:))
    error('traffic:background:badRoi', 'buildBackground needs a non-empty logical H-by-W ROI mask.');
end

n = cfg.background.bootstrap_frames;
switch src.mode
    case 'file'
        spacing = max(1, round(src.fps * cfg.background.bootstrap_interval_s));
    otherwise
        error('traffic:source:notImplemented', ...
            'buildBackground does not support source mode "%s" yet (LIVE is milestone M5).', src.mode);
end

firstCfg = cfg;
firstCfg.proc.frame_step = 1;
sampleCfg = cfg;
sampleCfg.proc.frame_step = spacing;

grays = [];
rgbs = [];
count = 0;
onProgress(0);
for i = 1:n
    if i == 1
        [frame, ok, src] = getFrame(src, firstCfg);
    else
        [frame, ok, src] = getFrame(src, sampleCfg);
    end
    if ~ok
        break
    end
    [g, rgb] = preprocess(frame, cfg);
    if i == 1
        if ~isequal(size(g), size(roi))
            error('traffic:background:sizeMismatch', ...
                'Processed frames are %dx%d but the ROI mask is %dx%d. Rebuild the ROI for this source.', ...
                size(g, 2), size(g, 1), size(roi, 2), size(roi, 1));
        end
        grays = zeros([size(g) n], 'uint8');
        rgbs = zeros([size(rgb) n], 'uint8');
    end
    grays(:, :, i) = g;
    rgbs(:, :, :, i) = rgb;
    count = i;
    onProgress(i / n);
end

if count == 0
    error('traffic:background:noFrames', ...
        'Could not read any frame to build the background (the video has ended or cannot be decoded).');
end
if count < n
    warning('traffic:background:fewFrames', ...
        'Background built from %d of %d requested frames because the video ended. It may contain vehicles.', ...
        count, n);
    onProgress(1);
end

bg.gray = single(median(grays(:, :, 1:count), 3));
bg.rgb = single(median(rgbs(:, :, :, 1:count), 4));
bg.nFrames = count;
bg.requestedFrames = n;
bg.builtAt = posixtime(datetime('now'));
end
