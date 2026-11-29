function [bg, src, state, info] = recalibrateBackground(bg, src, cfg, roi, state, reason, onProgress)
%RECALIBRATEBACKGROUND Rebuild the background model safely.
%   [bg, src, state, info] = recalibrateBackground(bg, src, cfg, roi, state, reason)
%   rebuilds the background with buildBackground, using the configured
%   bootstrap settings. reason is 'manual' (the recalibrate command,
%   SPEC 4.2) or 'auto' (state.bg.resetRequested set by updateBackground,
%   SPEC 5.3).
%
%   The new model is built into a separate variable and only replaces bg
%   when the build succeeds, so a failed rebuild (for example the video
%   ended) leaves the old background intact.
%
%   Either way the reset triggers are cleared (overSince = NaN,
%   stab.movedSince = NaN, resetRequested = false), so a failure does not retry on every frame:
%   the condition must again hold for reset_after_s before the next
%   automatic attempt. On success state.bg.resetCount increases and
%   state.bg.lastReset records the reason.
%
%   [...] = recalibrateBackground(..., onProgress) passes the progress
%   callback through to buildBackground.
%
%   info fields: ok (logical), reason, message (error text on failure),
%   nFrames (frames in the new model, 0 on failure).

if nargin < 7
    onProgress = [];
end
if ~(ischar(reason) || (isstring(reason) && isscalar(reason))) || ~any(strcmp(reason, {'manual', 'auto'}))
    error('traffic:background:badReason', 'reason must be ''manual'' or ''auto''.');
end
reason = char(reason);

info = struct('ok', false, 'reason', reason, 'message', '', 'nFrames', 0);
try
    [newBg, src] = buildBackground(src, cfg, roi, onProgress);
    bg = newBg;
    info.ok = true;
    info.nFrames = newBg.nFrames;
    state.bg.resetCount = state.bg.resetCount + 1;
    state.bg.lastReset = reason;
catch e
    info.message = e.message;
end
state.bg.overSince = NaN;
state.bg.resetRequested = false;
state.stab.movedSince = NaN;
end
