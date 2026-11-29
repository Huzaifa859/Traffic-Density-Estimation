function writeStatus(sharedDir, runId, stateName, fields)
%WRITESTATUS Atomically write status.json (docs/SPEC.md 4.3).
%   writeStatus(sharedDir, runId, stateName) writes a status with default
%   values; writeStatus(sharedDir, runId, stateName, fields) overrides them
%   with the fields of the struct fields (for example frame_idx, fps,
%   occupancy_raw, progress, message).
%
%   stateName is one of starting, bootstrapping, running, paused, ended,
%   stopped, error. timestamp is set to the current local time (ISO 8601,
%   seconds). Numbers are rounded to 2 decimals.
%
%   Extensions beyond SPEC 4.3 (README): state paused (the Live Monitor's
%   Pause; the backend keeps writing this status about once a second),
%   video_t and video_duration (file mode: position and length of the
%   video in seconds, null for a live source) and overlay (whether
%   annotated.jpg shows the detections) and zones (per-zone occupancy and
%   label when cfg.zones is enabled, [] otherwise).
%
%   If status.json cannot be replaced because the UI is reading it at that
%   moment, a starting / bootstrapping / running / paused status is skipped
%   with warning traffic:io:statusSkipped (the next one follows within a
%   second); a final state (ended, stopped, error) is tried once more after
%   0.2 s, and an error is raised if that fails too.

STATES = {'starting', 'bootstrapping', 'running', 'paused', 'ended', 'stopped', 'error'};
if ~any(strcmp(stateName, STATES))
    error('traffic:status:badState', 'Unknown status state "%s".', stateName);
end
if nargin < 4
    fields = struct();
end

s = struct( ...
    'run_id', runId, ...
    'state', stateName, ...
    'frame_idx', 0, ...
    'timestamp', char(datetime('now', 'Format', 'yyyy-MM-dd''T''HH:mm:ss')), ...
    'fps', 0, ...
    'occupancy_raw', 0, ...
    'occupancy_smooth', 0, ...
    'label', '', ...
    'blob_count', 0, ...
    'bg_age_s', 0, ...
    'progress', 0, ...
    'message', '', ...
    'video_t', NaN, ...           % NaN is written as null
    'video_duration', NaN, ...
    'overlay', true, ...
    'zones', [], ...              % [{name, occupancy_raw, occupancy_smooth, label}] with cfg.zones
    'traffic', []);               % trafficStatus with cfg.counting
names = fieldnames(fields);
for i = 1:numel(names)
    if ~isfield(s, names{i})
        error('traffic:status:badField', 'status.json has no field "%s".', names{i});
    end
    v = fields.(names{i});
    if isnumeric(v) && isempty(v)
        v = NaN;                  % a null read back from status.json
    end
    if isnumeric(v) && isscalar(v)
        v = round(double(v), 2);
    end
    s.(names{i}) = v;
end

finalPath = fullfile(sharedDir, 'status.json');
tmpPath = [finalPath '.tmp'];
fid = fopen(tmpPath, 'w');
if fid < 0
    error('traffic:io:writeFailed', 'Could not write %s.', tmpPath);
end
fwrite(fid, jsonencode(s), 'char');
fclose(fid);
try
    atomicMove(tmpPath, finalPath);
catch e
    if ~strcmp(e.identifier, 'traffic:io:moveFailed')
        rethrow(e);
    end
    if any(strcmp(stateName, {'ended', 'stopped', 'error'}))
        pause(0.2);
        atomicMove(tmpPath, finalPath);
        return
    end
    if isfile(tmpPath)
        delete(tmpPath);
    end
    warning('traffic:io:statusSkipped', 'status.json was busy; this update was skipped.');
end
end
