function [bg, state, r] = processFrame(frame, bg, roi, state, cfg, tNow)
%PROCESSFRAME Run one frame through the pipeline (docs/SPEC.md 5.1 loop body).
%   [bg, state, r] = processFrame(frame, bg, roi, state, cfg, tNow)
%     preprocess -> detectForeground -> cleanMask -> filterBlobs ->
%     computeOccupancy -> classifyDensity -> updateBackground
%   tNow is the time in seconds (wall clock in trafficBackend, video time
%   in evaluateOffline).
%
%   r fields: rgb, g (processed frame), fg (final mask), blobs, occ, occS,
%   label, T (foreground threshold used).
%
%   Shared by trafficBackend and evaluateOffline so both use exactly the
%   same processing.

[g, rgb] = preprocess(frame, cfg);
[fg, fgInfo] = detectForeground(g, rgb, bg, roi, cfg);
fg = cleanMask(fg, cfg, roi, state);
[fg, blobs] = filterBlobs(fg, roi, cfg);
occ = computeOccupancy(fg, roi, state, cfg);
[state, occS, label] = classifyDensity(state, occ, tNow, cfg);
[bg, state] = updateBackground(bg, g, rgb, fg, occS, state, cfg, tNow);

r = struct('rgb', rgb, 'g', g, 'fg', fg, 'blobs', blobs, ...
    'occ', occ, 'occS', occS, 'label', label, 'T', fgInfo.T);
end
