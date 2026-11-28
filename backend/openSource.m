function src = openSource(cfg)
%OPENSOURCE Open the frame source described by cfg.source.
%   src = openSource(cfg) returns a source struct used by getFrame.
%
%   FILE mode fields:
%     mode      'file'
%     path      absolute path of the video
%     reader    VideoReader (a handle object, so getFrame advances it in place)
%     fps       native frame rate
%     duration  length in seconds
%     width, height  native frame size in pixels
%
%   A relative source.path is resolved against the repository root (the
%   folder that contains backend/), so it does not depend on MATLAB's
%   current folder.
%
%   LIVE mode is added in milestone M5.

switch cfg.source.mode
    case 'file'
        src = openFileSource(cfg);
    case 'live'
        error('traffic:source:notImplemented', ...
            'LIVE mode is not implemented yet (milestone M5). Set source.mode to "file".');
    otherwise
        error('traffic:source:badMode', ...
            'Unknown source.mode "%s". Expected "file" or "live".', cfg.source.mode);
end
end

% -------------------------------------------------------------------------
function src = openFileSource(cfg)
p = resolvePath(cfg.source.path);
if ~isfile(p)
    error('traffic:source:notFound', ...
        'Video file not found: %s (source.path = "%s"; relative paths are resolved against the repository root).', ...
        p, cfg.source.path);
end
try
    reader = VideoReader(p);
catch e
    error('traffic:source:openFailed', ...
        'Could not open video %s: %s. Use a format VideoReader supports on Windows, such as MP4 (H.264) or AVI.', ...
        p, e.message);
end
if ~(reader.FrameRate > 0) || ~hasFrame(reader)
    error('traffic:source:noFrames', 'Video %s contains no readable frames.', p);
end

src = struct( ...
    'mode', 'file', ...
    'path', p, ...
    'reader', reader, ...
    'fps', reader.FrameRate, ...
    'duration', reader.Duration, ...
    'width', reader.Width, ...
    'height', reader.Height);
end

% -------------------------------------------------------------------------
function p = resolvePath(p)
p = char(p);
isAbsolute = ~isempty(regexp(p, '^([A-Za-z]:[\\/]|[\\/]{2}|/)', 'once'));
if ~isAbsolute
    repoRoot = fileparts(fileparts(mfilename('fullpath')));
    p = fullfile(repoRoot, p);
end
end
