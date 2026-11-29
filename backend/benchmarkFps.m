function benchmarkFps(videoPath, cfgPath, maxSeconds)
%BENCHMARKFPS Run trafficBackend over a video once and print the average FPS.
%   benchmarkFps() uses the default video (data/videos/Road traffic video for object recognition.mp4,
%   34 minutes, so a full pass takes a long time) and the default config.
%   benchmarkFps(videoPath) uses another video.
%   benchmarkFps(videoPath, cfgPath) takes the other settings (ROI,
%   thresholds) from cfgPath ([] for the defaults).
%   benchmarkFps(videoPath, cfgPath, maxSeconds) stops the run after
%   maxSeconds of wall-clock time, for long videos: a background Windows
%   command writes stop to the run's command.txt (a MATLAB timer cannot,
%   because the file-mode loop never yields to timers). Run it on mains power: a laptop on battery throttles.
%
%   The run happens in a temporary folder with source.loop = false, so it
%   ends by itself and does not touch shared/. FPS is end-to-end: reading,
%   processing and writing all outputs, as in normal operation.
%
%   From the repository root:
%     matlab -batch "addpath('backend'); benchmarkFps"
%     matlab -batch "addpath('backend'); benchmarkFps([], 'shared/config.json', 180)"

repoRoot = fileparts(fileparts(mfilename('fullpath')));
if nargin < 1 || isempty(videoPath)
    videoPath = fullfile(repoRoot, 'data', 'videos', 'Road traffic video for object recognition.mp4');
end

work = tempname;
mkdir(work);
cleaner = onCleanup(@() rmdir(work, 's'));

if nargin >= 2 && ~isempty(cfgPath)
    s = jsondecode(fileread(cfgPath));
else
    s = struct();
end
s.source = struct('mode', 'file', 'path', char(videoPath), 'loop', false);
s.run = struct('id', 'benchmark');
cfgFile = fullfile(work, 'config.json');
fid = fopen(cfgFile, 'w'); fwrite(fid, jsonencode(s), 'char'); fclose(fid);

if nargin >= 3 && ~isempty(maxSeconds)
    % ping waits about 1 s per echo request; timeout.exe refuses to run
    % without a console.
    system(sprintf('start "" /b cmd /c "ping -n %d 127.0.0.1 >nul & echo stop>"%s""', ...
        round(maxSeconds) + 1, fullfile(work, 'command.txt')));
end
t = tic;
trafficBackend(cfgFile);
total = toc(t);

status = jsondecode(fileread(fullfile(work, 'status.json')));
h = readtable(fullfile(work, 'history.csv'), 'TextType', 'string');
fprintf('Video:              %s\n', char(videoPath));
fprintf('Final state:        %s\n', status.state);
fprintf('Frames processed:   %d\n', status.frame_idx);
fprintf('Wall time:          %.1f s (including MATLAB-side startup and bootstrap)\n', total);
f = h.fps(h.fps > 0);
fprintf('Average FPS:        %.1f (mean of history.csv, one sample per second)\n', mean(f));
fprintf('Median FPS:         %.1f\n', median(f));
fprintf('Minimum FPS:        %.1f\n', min(f));
fprintf('Seconds below 5 FPS: %d of %d\n', nnz(f < 5), numel(f));
end
