function cfg = loadConfig(path)
%LOADCONFIG Read config.json, merge it with the SPEC 4.1 defaults and validate it.
%   cfg = loadConfig(path) returns the merged configuration struct. Fields
%   missing from the file take the defaults from docs/SPEC.md section 4.1.
%   Unknown fields, wrong types and out-of-range values raise an error with
%   an identifier under traffic:config:* and a message naming the field.
%
%   ROI vertex lists are always returned as column vectors (jsondecode
%   already returns columns; (:) also normalizes structs built in code).

if nargin < 1 || ~(ischar(path) || (isstring(path) && isscalar(path)))
    error('traffic:config:badPath', ...
        'loadConfig expects the path of config.json as a character vector or string.');
end
path = char(path);
if ~isfile(path)
    error('traffic:config:notFound', 'Config file not found: %s', path);
end
try
    txt = fileread(path);
catch e
    error('traffic:config:readFailed', 'Could not read config file %s: %s', path, e.message);
end
if isempty(strtrim(txt))
    error('traffic:config:empty', 'Config file %s is empty.', path);
end
try
    user = jsondecode(txt);
catch e
    error('traffic:config:badJson', 'Config file %s is not valid JSON: %s', path, e.message);
end
if ~isstruct(user) || ~isscalar(user)
    error('traffic:config:badJson', ...
        'Config file %s must contain a single JSON object at the top level.', path);
end

cfg = mergeStruct(defaultConfig(), user, '');
cfg = validateConfig(cfg);
end

% -------------------------------------------------------------------------
function d = defaultConfig()
% Defaults as listed in docs/SPEC.md section 4.1, except the default video:
% the SPEC's data/videos/clip1.mp4 was removed from the project (README).
d.source     = struct('mode', 'file', 'path', 'data/videos/Road traffic video for object recognition.mp4', 'loop', true);
d.roi        = struct('x', [0.10; 0.90; 0.80; 0.20], 'y', [0.50; 0.50; 0.95; 0.95]);
d.proc       = struct('width', 640, 'frame_step', 2);
d.preprocess = struct('median_k', 3, 'contrast', 'adapthisteq', 'blur_sigma', 0, ...
    'stabilize', false, ...           % extension (README); false = SPEC behaviour
    'gain_compensation', false, ...   % extension (README); false = SPEC behaviour
    'stabilize_max_px', 8);           % largest shift the extension corrects
d.background = struct('bootstrap_frames', 50, 'bootstrap_interval_s', 0.5, ...
    'alpha', 0.01, 'alpha_slow', 0.002, 'slow_above_occ', 40, ...
    'reset_roi_frac', 0.8, 'reset_after_s', 2, ...
    'alpha_fg', 0, ...   % extension beyond SPEC 4.1 (see README); 0 = SPEC behaviour
    'seek_rebuild_s', 60);  % extension: Live Monitor jumps longer than this rebuild the background
d.foreground = struct('thresh_floor', 25, 'use_otsu', true, ...
    'shadow_suppression', true, 'shadow_v_lo', 0.4, 'shadow_v_hi', 0.95, ...
    'shadow_hs_tol', 0.1, ...
    'hysteresis_threshold', false, ...   % extension (README); false = SPEC behaviour
    'hysteresis_max_px', 4, ...          % growth limit for the extension; 0 = unlimited
    'model', 'global', ...               % extension (README): 'global' = SPEC 5, 'adaptive' or 'color'
    'color_thresh', 12, ...              % color: smallest change of a color channel (vehicleMask)
    'sigma_k', 4, ...                    % adaptive: threshold = sigma_k * per-pixel noise
    'adaptive_floor', 12, ...            % adaptive: lowest threshold (gray levels)
    'edge_cue', false, ...               % extension (README); false = SPEC behaviour
    'edge_thresh', 25, ...               % new-edge strength (gray levels per pixel)
    'shadow_regions', false);            % extension (README, shadowRegions); false = SPEC behaviour
d.morphology = struct('open_radius', 2, 'close_radius', 5, 'fill_holes', true, ...
    'reconstruct_open', false, ...    % extension (README); false = SPEC behaviour
    'distance_scaling', false);       % extension (README); false = SPEC behaviour
d.blobs      = struct('min_area_frac', 0.002, 'connectivity', 8);
d.density    = struct('low_max', 15, 'high_min', 30, 'hysteresis', 3, ...
    'min_dwell_s', 3, 'smooth_window_s', 5, ...
    'smooth_method', 'mean');         % extension (README): 'mean' = SPEC 5.2, or 'median'
d.perspective = struct('enabled', false, 'far_weight', 3.0);
% Extension (README): camera calibration. Four image points (fractions,
% order near-left, near-right, far-right, far-left) mark a rectangle on the
% road surface, width_m across and length_m along the road (for example one
% lane between two lane-line dashes). Occupancy is then the share of road
% area in square metres, and road beyond max_distance_m (0 = no limit) is
% left out. Off by default (SPEC behaviour); overrides perspective.
d.calibration = struct('enabled', false, ...
    'x', [0.40; 0.60; 0.55; 0.45], 'y', [0.90; 0.90; 0.65; 0.65], ...
    'width_m', 3.5, 'length_m', 9.0, 'max_distance_m', 150, ...
    'height_correction', true);   % count the road vehicles stand on (groundMap footprint)
% Extension (README): split the road area into two zones (for example the
% two directions) along a divider line, each with its own occupancy and
% label. Off by default (one zone, SPEC behaviour).
d.zones      = struct('enabled', false, 'divider_x', [0.5; 0.5], 'divider_y', [0.3; 1.0], ...
    'names', {{'Left side'; 'Right side'}});
% Extension (README): follow vehicles from frame to frame, count them where
% they cross a line across the road, and with calibration measure their
% speed (km/h) and the density (vehicles per km). Off by default.
d.counting   = struct('enabled', false, 'line_x', [0.1; 0.9], 'line_y', [0.8; 0.8], ...
    'split_depth_px', 0);         % watershed depth for splitting touching vehicles; 0 = off (README)
d.output     = struct('jpeg_quality', 85, 'history_every_s', 1);
d.run        = struct('id', '20261128_143000');
end

% -------------------------------------------------------------------------
function out = mergeStruct(def, user, prefix)
% Recursively overlay user values on the defaults. Unknown keys are errors
% because they are almost always typos that would otherwise be ignored.
out = def;
names = fieldnames(user);
for i = 1:numel(names)
    n = names{i};
    full = joinName(prefix, n);
    if ~isfield(def, n)
        error('traffic:config:unknownField', ...
            'Invalid config: unknown field "%s". Check the spelling against docs/SPEC.md section 4.1.', full);
    end
    if isstruct(def.(n))
        if ~isstruct(user.(n)) || ~isscalar(user.(n))
            error('traffic:config:badType', ...
                'Invalid config: "%s" must be a JSON object, got %s.', full, describe(user.(n)));
        end
        out.(n) = mergeStruct(def.(n), user.(n), full);
    else
        out.(n) = user.(n);
    end
end
end

% -------------------------------------------------------------------------
function cfg = validateConfig(cfg)
% source
mode = strField(cfg, 'source.mode', {'file', 'live'});
cfg.source.mode = mode;
cfg.source.path = strField(cfg, 'source.path', {});
if strcmp(mode, 'file') && isempty(strtrim(cfg.source.path))
    cfgError('badValue', 'source.path', 'must name a video file when source.mode is "file"');
end
boolField(cfg, 'source.loop');

% roi
cfg.roi.x = roiVector(cfg, 'roi.x');
cfg.roi.y = roiVector(cfg, 'roi.y');
if numel(cfg.roi.x) ~= numel(cfg.roi.y)
    cfgError('badValue', 'roi', 'x and y must have the same number of vertices (x has %d, y has %d)', ...
        numel(cfg.roi.x), numel(cfg.roi.y));
end
if numel(cfg.roi.x) < 3
    cfgError('badValue', 'roi', 'needs at least 3 vertices, got %d', numel(cfg.roi.x));
end
% Numerical tolerance, not a tunable: collinear float vertices give ~1e-17.
if polyarea(cfg.roi.x, cfg.roi.y) <= sqrt(eps)
    cfgError('badValue', 'roi', 'polygon has zero area (vertices are repeated or collinear)');
end

% proc
numField(cfg, 'proc.width', 'integer', true, 'min', 32);
numField(cfg, 'proc.frame_step', 'integer', true, 'min', 1);

% preprocess
k = numField(cfg, 'preprocess.median_k', 'integer', true, 'min', 1);
if mod(k, 2) ~= 1
    cfgError('badValue', 'preprocess.median_k', 'must be an odd integer (1 disables the filter), got %g', k);
end
cfg.preprocess.contrast = strField(cfg, 'preprocess.contrast', ...
    {'none', 'imadjust_fixed', 'adapthisteq', 'histeq'});
boolField(cfg, 'preprocess.gain_compensation');
numField(cfg, 'preprocess.blur_sigma', 'min', 0);
boolField(cfg, 'preprocess.stabilize');
numField(cfg, 'preprocess.stabilize_max_px', 'integer', true, 'min', 1, 'max', 100);

% background
numField(cfg, 'background.bootstrap_frames', 'integer', true, 'min', 1);
numField(cfg, 'background.bootstrap_interval_s', 'min', 0);
% alpha = 0 is allowed: a fixed median background, for the SPEC 10 ablation (README)
a = numField(cfg, 'background.alpha', 'min', 0, 'max', 1);
as = numField(cfg, 'background.alpha_slow', 'min', 0, 'max', 1);
if as > a
    cfgError('badValue', 'background.alpha_slow', ...
        'must not be larger than background.alpha (%g), got %g', a, as);
end
af = numField(cfg, 'background.alpha_fg', 'min', 0, 'max', 1);
if af > a
    cfgError('badValue', 'background.alpha_fg', ...
        'must not be larger than background.alpha (%g), got %g', a, af);
end
numField(cfg, 'background.slow_above_occ', 'min', 0, 'max', 100);
numField(cfg, 'background.seek_rebuild_s', 'min', 0);
numField(cfg, 'background.reset_roi_frac', 'min', 0, 'minOpen', true, 'max', 1);
numField(cfg, 'background.reset_after_s', 'min', 0);

% foreground
numField(cfg, 'foreground.thresh_floor', 'min', 0, 'max', 255);
boolField(cfg, 'foreground.use_otsu');
boolField(cfg, 'foreground.shadow_suppression');
boolField(cfg, 'foreground.hysteresis_threshold');
numField(cfg, 'foreground.hysteresis_max_px', 'integer', true, 'min', 0, 'max', 100);
lo = numField(cfg, 'foreground.shadow_v_lo', 'min', 0, 'max', 1);
hi = numField(cfg, 'foreground.shadow_v_hi', 'min', 0, 'max', 1);
if lo >= hi
    cfgError('badValue', 'foreground.shadow_v_lo', ...
        'must be smaller than foreground.shadow_v_hi (%g), got %g', hi, lo);
end
numField(cfg, 'foreground.shadow_hs_tol', 'min', 0, 'max', 1);
cfg.foreground.model = strField(cfg, 'foreground.model', {'global', 'adaptive', 'color'});
numField(cfg, 'foreground.color_thresh', 'min', 1, 'max', 255);
numField(cfg, 'foreground.sigma_k', 'min', 0.5, 'max', 20);
numField(cfg, 'foreground.adaptive_floor', 'min', 0, 'max', 255);
boolField(cfg, 'foreground.edge_cue');
boolField(cfg, 'foreground.shadow_regions');
numField(cfg, 'foreground.edge_thresh', 'min', 1, 'max', 255);

% morphology
numField(cfg, 'morphology.open_radius', 'integer', true, 'min', 0);
numField(cfg, 'morphology.close_radius', 'integer', true, 'min', 0);
boolField(cfg, 'morphology.fill_holes');
boolField(cfg, 'morphology.reconstruct_open');
boolField(cfg, 'morphology.distance_scaling');

% blobs
numField(cfg, 'blobs.min_area_frac', 'min', 0, 'max', 1, 'maxOpen', true);
c = numField(cfg, 'blobs.connectivity', 'integer', true);
if ~ismember(c, [4 8])
    cfgError('badValue', 'blobs.connectivity', 'must be 4 or 8, got %g', c);
end

% density
lm = numField(cfg, 'density.low_max', 'min', 0, 'max', 100);
hm = numField(cfg, 'density.high_min', 'min', 0, 'max', 100);
if lm >= hm
    cfgError('badValue', 'density.low_max', ...
        'must be smaller than density.high_min (%g), got %g', hm, lm);
end
numField(cfg, 'density.hysteresis', 'min', 0);
numField(cfg, 'density.min_dwell_s', 'min', 0);
numField(cfg, 'density.smooth_window_s', 'min', 0, 'minOpen', true);
cfg.density.smooth_method = strField(cfg, 'density.smooth_method', {'mean', 'median'});

% perspective
boolField(cfg, 'perspective.enabled');
numField(cfg, 'perspective.far_weight', 'min', 1);

% calibration
boolField(cfg, 'calibration.enabled');
cfg.calibration.x = roiVector(cfg, 'calibration.x');
cfg.calibration.y = roiVector(cfg, 'calibration.y');
if numel(cfg.calibration.x) ~= 4 || numel(cfg.calibration.y) ~= 4
    cfgError('badValue', 'calibration', 'needs exactly 4 points (x and y with 4 values each)');
end
numField(cfg, 'calibration.width_m', 'min', 0, 'minOpen', true, 'max', 1000);
numField(cfg, 'calibration.length_m', 'min', 0, 'minOpen', true, 'max', 1000);
numField(cfg, 'calibration.max_distance_m', 'min', 0, 'max', 10000);
boolField(cfg, 'calibration.height_correction');
problem = calibrationProblem(cfg.calibration.x, cfg.calibration.y);
if ~isempty(problem)
    cfgError('badValue', 'calibration', '%s', problem);
end

% zones
boolField(cfg, 'zones.enabled');
cfg.zones.divider_x = roiVector(cfg, 'zones.divider_x');
cfg.zones.divider_y = roiVector(cfg, 'zones.divider_y');
if numel(cfg.zones.divider_x) ~= 2 || numel(cfg.zones.divider_y) ~= 2
    cfgError('badValue', 'zones', 'the divider is a line: divider_x and divider_y need exactly 2 values each');
end
% Numerical tolerance, not a tunable.
if hypot(diff(cfg.zones.divider_x), diff(cfg.zones.divider_y)) <= sqrt(eps)
    cfgError('badValue', 'zones', 'the two divider points must differ');
end
names = fieldValue(cfg, 'zones.names');
if isstring(names), names = cellstr(names); end
if ~iscellstr(names) || numel(names) ~= 2 || any(cellfun(@(n) isempty(strtrim(n)), names))
    cfgError('badValue', 'zones.names', 'must be two non-empty names');
end
cfg.zones.names = reshape(names, [], 1);

% counting
boolField(cfg, 'counting.enabled');
cfg.counting.line_x = roiVector(cfg, 'counting.line_x');
cfg.counting.line_y = roiVector(cfg, 'counting.line_y');
if numel(cfg.counting.line_x) ~= 2 || numel(cfg.counting.line_y) ~= 2
    cfgError('badValue', 'counting', 'the count line needs exactly 2 points (line_x and line_y with 2 values each)');
end
% Numerical tolerance, not a tunable.
if hypot(diff(cfg.counting.line_x), diff(cfg.counting.line_y)) <= sqrt(eps)
    cfgError('badValue', 'counting', 'the two points of the count line must differ');
end
numField(cfg, 'counting.split_depth_px', 'min', 0, 'max', 50);

% output
numField(cfg, 'output.jpeg_quality', 'integer', true, 'min', 0, 'max', 100);
numField(cfg, 'output.history_every_s', 'min', 0, 'minOpen', true);

% run
id = strField(cfg, 'run.id', {});
if isempty(regexp(id, '^[A-Za-z0-9_-]+$', 'once'))
    cfgError('badValue', 'run.id', ...
        'must be non-empty and use only letters, digits, "_" and "-" (it names a folder), got "%s"', id);
end
cfg.run.id = id;
end

% -------------------------------------------------------------------------
function msg = calibrationProblem(x, y)
% The four points are a road rectangle seen in perspective: a convex
% quadrilateral, corners in order, with the near edge (points 1-2) lower
% in the image than the far edge (points 3-4). '' when they are usable.
msg = '';
% Numerical tolerance, not a tunable.
if polyarea(x, y) <= 1e-6
    msg = 'the 4 points have (almost) no area; drag them to the corners of a road rectangle';
    return
end
e = [x([2 3 4 1]) - x, y([2 3 4 1]) - y];             % edge vectors
z = e(:, 1) .* e([2 3 4 1], 2) - e(:, 2) .* e([2 3 4 1], 1);
if ~(all(z > 0) || all(z < 0))
    msg = ['the 4 points must be the corners of the rectangle in order ' ...
        '(near-left, near-right, far-right, far-left) without crossing edges'];
    return
end
if mean(y(1:2)) <= mean(y(3:4))
    msg = 'points 1 and 2 are the near edge and must be lower in the image than points 3 and 4';
end
end

% -------------------------------------------------------------------------
function v = numField(cfg, name, varargin)
opts = struct('integer', false, 'min', -Inf, 'max', Inf, 'minOpen', false, 'maxOpen', false);
for k = 1:2:numel(varargin)
    opts.(varargin{k}) = varargin{k + 1};
end
v = fieldValue(cfg, name);
if ~isnumeric(v) || ~isscalar(v) || ~isreal(v) || ~isfinite(v)
    cfgError('badType', name, 'must be a finite number, got %s', describe(v));
end
v = double(v);
if opts.integer && v ~= round(v)
    cfgError('badValue', name, 'must be an integer, got %g', v);
end
tooLow  = v < opts.min || (opts.minOpen && v == opts.min);
tooHigh = v > opts.max || (opts.maxOpen && v == opts.max);
if tooLow || tooHigh
    lb = '['; if opts.minOpen, lb = '('; end
    rb = ']'; if opts.maxOpen, rb = ')'; end
    cfgError('outOfRange', name, 'must be in %s%g, %g%s, got %g', lb, opts.min, opts.max, rb, v);
end
end

function v = boolField(cfg, name)
v = fieldValue(cfg, name);
if ~islogical(v) || ~isscalar(v)
    cfgError('badType', name, 'must be true or false, got %s', describe(v));
end
end

function v = strField(cfg, name, allowed)
v = fieldValue(cfg, name);
if isstring(v) && isscalar(v)
    v = char(v);
end
if ~ischar(v) || (~isempty(v) && ~isrow(v))
    cfgError('badType', name, 'must be a string, got %s', describe(v));
end
if ~isempty(allowed) && ~any(strcmp(v, allowed))
    cfgError('badValue', name, 'must be one of %s, got "%s"', strjoin(strcat('"', allowed, '"'), ', '), v);
end
end

function v = roiVector(cfg, name)
v = fieldValue(cfg, name);
if ~isnumeric(v) || ~isreal(v) || isempty(v) || ~isvector(v)
    cfgError('badType', name, 'must be a list of numbers, got %s', describe(v));
end
v = double(v(:));
if any(~isfinite(v)) || any(v < 0) || any(v > 1)
    cfgError('outOfRange', name, ...
        'values are fractions of the image size and must be in [0, 1], got %s', mat2str(v', 4));
end
end

function v = fieldValue(cfg, name)
parts = strsplit(name, '.');
v = cfg;
for i = 1:numel(parts)
    v = v.(parts{i});
end
end

function cfgError(id, name, fmt, varargin)
error(['traffic:config:' id], ['Invalid config: "%s" ' fmt '.'], name, varargin{:});
end

function s = joinName(prefix, n)
if isempty(prefix)
    s = n;
else
    s = [prefix '.' n];
end
end

function s = describe(v)
if ischar(v)
    s = sprintf('"%s"', v);
elseif isnumeric(v) || islogical(v)
    if isempty(v)
        s = 'an empty list';
    else
        s = mat2str(v', 4);
    end
elseif isstruct(v)
    s = 'an object';
elseif iscell(v)
    s = 'a mixed list';
else
    s = class(v);
end
end
