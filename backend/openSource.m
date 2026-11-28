function src = openSource(cfg, sharedDir)
%OPENSOURCE Open the frame source described by cfg.source.
%   src = openSource(cfg) returns a source struct used by getFrame.
%   src = openSource(cfg, sharedDir) sets the shared folder whose live/
%   subfolder LIVE mode reads (default: <repository>/shared). trafficBackend
%   passes the folder that holds its config file.
%
%   FILE mode fields:
%     mode      'file'
%     path      absolute path of the video
%     reader    VideoReader (a handle object, so getFrame advances it in place)
%     fps       native frame rate
%     duration  length in seconds
%     width, height  native frame size in pixels
%   A relative source.path is resolved against the repository root (the
%   folder that contains backend/), so it does not depend on MATLAB's
%   current folder.
%
%   LIVE mode fields (frames come from ingest/grabber.py, SPEC 4.6):
%     mode      'live'
%     dir       <sharedDir>/live
%     jpgPath   <dir>/latest.jpg
%     jsonPath  <dir>/latest.json
%     lastSeq   seq of the last frame returned, -1 before the first
%     width, height  size of the last frame, NaN before the first
%   source.path is not used by the backend in LIVE mode (the grabber reads
%   the stream). Opening never fails just because no frame has arrived yet.

if nargin < 2 || isempty(sharedDir)
    sharedDir = fullfile(fileparts(fileparts(mfilename('fullpath'))), 'shared');
end

switch cfg.source.mode
    case 'file'
        src = openFileSource(cfg);
    case 'live'
        liveDir = fullfile(char(sharedDir), 'live');
        src = struct( ...
            'mode', 'live', ...
            'dir', liveDir, ...
            'jpgPath', fullfile(liveDir, 'latest.jpg'), ...
            'jsonPath', fullfile(liveDir, 'latest.json'), ...
            'lastSeq', -1, ...
            'width', NaN, ...
            'height', NaN);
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
