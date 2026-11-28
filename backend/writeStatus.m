function writeStatus(sharedDir, runId, stateName, fields)
%WRITESTATUS Atomically write status.json (docs/SPEC.md 4.3).
%   writeStatus(sharedDir, runId, stateName) writes a status with default
%   values; writeStatus(sharedDir, runId, stateName, fields) overrides them
%   with the fields of the struct fields (for example frame_idx, fps,
%   occupancy_raw, progress, message).
%
%   stateName is one of starting, bootstrapping, running, ended, stopped,
%   error. timestamp is set to the current local time (ISO 8601, seconds).
%   Numbers are rounded to 2 decimals.

STATES = {'starting', 'bootstrapping', 'running', 'ended', 'stopped', 'error'};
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
    'message', '');
names = fieldnames(fields);
for i = 1:numel(names)
    if ~isfield(s, names{i})
        error('traffic:status:badField', 'status.json has no field "%s".', names{i});
    end
    v = fields.(names{i});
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
atomicMove(tmpPath, finalPath);
end
