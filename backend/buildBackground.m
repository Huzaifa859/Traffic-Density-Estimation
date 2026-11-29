function [bg, src] = buildBackground(src, cfg, roi, onProgress)
%BUILDBACKGROUND Initial background model: per-pixel median of sampled frames.
%   [bg, src] = buildBackground(src, cfg, roi) collects
%   cfg.background.bootstrap_frames frames spaced
%   cfg.background.bootstrap_interval_s apart, preprocesses each with
%   preprocess(), and takes the per-pixel median (docs/SPEC.md section 5).
%   With preprocess.stabilize on, every sample is first aligned to the
%   first one (stabilizeFrame), so camera shake does not blur the median.
%   Spacing the samples in time means a vehicle covers any given pixel in
%   only a few samples, so the median recovers the empty road.
%
%   [bg, src] = buildBackground(src, cfg, roi, onProgress) also calls
%   onProgress(p) with p from 0 to 1 after each sample. The main loop uses
%   it to write state=bootstrapping with progress to status.json.
%
%   FILE mode spacing: round(fps * bootstrap_interval_s) frames between
%   samples (at least 1). The first sample is the next frame.
%   LIVE mode spacing: wall clock. Each sample is the first new frame that
%   arrives at least bootstrap_interval_s after the previous sample. While
%   waiting, onProgress is called about once a second with the unchanged
%   progress so status.json stays fresh. A live source that stops sending
%   frames makes the build wait (the grabber reports its own state).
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

% Smallest per-pixel variance (gray levels^2): JPEG-quantized, median-
% filtered pixels can have a MAD of 0, and a zero variance would make every
% change foreground. Not a tunable: adaptive_floor bounds the threshold too.
MIN_VAR = 1;

if nargin < 4 || isempty(onProgress)
    onProgress = @(p) [];
end
if ~islogical(roi) || ~ismatrix(roi) || ~any(roi(:))
    error('traffic:background:badRoi', 'buildBackground needs a non-empty logical H-by-W ROI mask.');
end

n = cfg.background.bootstrap_frames;
firstCfg = cfg;
firstCfg.proc.frame_step = 1;
sampleCfg = cfg;
switch src.mode
    case 'file'
        sampleCfg.proc.frame_step = max(1, round(src.fps * cfg.background.bootstrap_interval_s));
    case 'live'
        % wall-clock spacing, see liveSample below
    otherwise
        error('traffic:source:badMode', 'buildBackground does not support source mode "%s".', src.mode);
end

grays = [];
rgbs = [];
count = 0;
sampleClock = tic;
lastSampleT = -Inf;
onProgress(0);
for i = 1:n
    if strcmp(src.mode, 'live')
        [frame, ok, src, lastSampleT] = liveSample(src, cfg, sampleClock, lastSampleT, ...
            @() onProgress((i - 1) / n));
    elseif i == 1
        [frame, ok, src] = getFrame(src, firstCfg);
    else
        [frame, ok, src] = getFrame(src, sampleCfg);
    end
    if ~ok
        break
    end
    [g, rgb] = preprocess(frame, cfg);
    if i == 1
        ref = struct('gray', single(g), 'rgb', single(rgb));
    else
        [g, rgb] = stabilizeFrame(g, rgb, ref, cfg);   % no-op unless preprocess.stabilize
    end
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
% Per-pixel noise (extension foreground.model = 'adaptive', README): a
% robust variance from the median absolute deviation of the samples, so the
% vehicles that passed during the bootstrap do not inflate it. 1.4826 makes
% the MAD estimate a standard deviation for Gaussian noise.
mad = median(abs(single(grays(:, :, 1:count)) - bg.gray), 3);
bg.var = max((1.4826 * mad) .^ 2, MIN_VAR);
bg.nFrames = count;
bg.requestedFrames = n;
bg.builtAt = posixtime(datetime('now'));
end

% -------------------------------------------------------------------------
function [frame, ok, src, sampleT] = liveSample(src, cfg, sampleClock, lastSampleT, beat)
% Wait for the first new frame at least bootstrap_interval_s after the
% previous sample (wall clock). Calls beat() about once a second meanwhile.
HEARTBEAT_S = 1;
lastBeat = toc(sampleClock);
while true
    [frame, ok, src] = getFrame(src, cfg);
    t = toc(sampleClock);
    if ok && t - lastSampleT >= cfg.background.bootstrap_interval_s
        sampleT = t;
        return
    end
    if t - lastBeat >= HEARTBEAT_S
        beat();
        lastBeat = t;
    end
end
end
