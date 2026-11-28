function [frame, ok, src] = getFrame(src, cfg)
%GETFRAME Return the next frame to process from src.
%   [frame, ok] = getFrame(src, cfg) returns the native-size frame and
%   ok = true, or frame = [] and ok = false when no frame is available.
%
%   [frame, ok, src] = getFrame(src, cfg) also returns the updated source.
%   Callers must keep it (src = ... ) because MATLAB structs are values:
%   LIVE mode (M5) records the last seen frame sequence number in src.
%   FILE mode returns src unchanged (its VideoReader is a handle object and
%   advances in place).
%
%   FILE mode: skips cfg.proc.frame_step - 1 frames, then returns the next
%   one. At the end of the video it restarts from the beginning when
%   cfg.source.loop is true (the skip count carries across the wrap);
%   otherwise it returns ok = false from then on. A decode error also
%   returns ok = false and issues warning traffic:source:readFailed.
%
%   LIVE mode: reads latest.json; if its seq differs from src.lastSeq, reads
%   latest.jpg and returns it (src.lastSeq updated). Otherwise it pauses
%   5 ms and returns ok = false. A JSON or JPEG caught mid-swap also gives
%   ok = false and is retried on the next call (SPEC 4.6). frame_step does
%   not apply: the grabber already limits the frame rate (--fps).

switch src.mode
    case 'file'
        [frame, ok] = fileFrame(src.reader, cfg);
    case 'live'
        [frame, ok, src] = liveFrame(src);
    otherwise
        error('traffic:source:badMode', 'getFrame does not support source mode "%s".', src.mode);
end
end

% -------------------------------------------------------------------------
function [frame, ok, src] = liveFrame(src)
% SPEC 5: "otherwise pause(0.005) and return ok=false".
POLL_PAUSE_S = 0.005;
frame = [];
ok = false;
try
    meta = jsondecode(fileread(src.jsonPath));
    seq = meta.seq;
catch
    pause(POLL_PAUSE_S);       % no frame yet, or latest.json mid-swap
    return
end
if isequal(seq, src.lastSeq)
    pause(POLL_PAUSE_S);
    return
end
try
    frame = imread(src.jpgPath);
catch
    frame = [];                % latest.jpg mid-swap: try again next call
    return
end
src.lastSeq = seq;
src.height = size(frame, 1);
src.width = size(frame, 2);
ok = true;
end

% -------------------------------------------------------------------------
function [frame, ok] = fileFrame(reader, cfg)
frame = [];
ok = false;
for i = 1:cfg.proc.frame_step
    if ~hasFrame(reader)
        if ~cfg.source.loop
            return
        end
        reader.CurrentTime = 0;
        if ~hasFrame(reader)
            return
        end
    end
    try
        f = readFrame(reader);
    catch e
        warning('traffic:source:readFailed', ...
            'Could not read a video frame near t = %.2f s: %s', reader.CurrentTime, e.message);
        return
    end
end
frame = f;
ok = true;
end
