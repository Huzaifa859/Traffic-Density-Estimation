function trk = initTracker(cfg, roi, ground)
%INITTRACKER State for vehicle tracking and counting (extension cfg.counting).
%   trk = initTracker(cfg, roi, ground) with ground the groundMap result
%   ([] without calibration). Fields:
%     enabled     cfg.counting.enabled
%     tracks      struct array of vehicles being followed (trackVehicles)
%     nextId      id for the next new track
%     lastT       time (s) of the last tracked frame, NaN before the first
%     startT      time of the first tracked frame since the last reset
%     counts      [towards the camera, away from it] since the run started
%     events      K-by-3 [t, direction (1 towards, 2 away), km/h or NaN],
%                 the crossings of the last minute (flow and mean speed)
%     line        2-by-2 count line in pixels [x1 y1; x2 y2]
%     lineMask    H-by-W the line inside the road area, 2 px wide (drawing)
%     H           3x3 image-to-road homography, [] without calibration
%     roadKm      length of road in the road area (km), NaN without
%                 calibration: the density's denominator
trk.enabled = cfg.counting.enabled;
trk.tracks = emptyTracks();
trk.nextId = 1;
trk.lastT = NaN;
trk.startT = NaN;
trk.counts = [0 0];
trk.events = zeros(0, 3);
[h, w] = size(roi);
px = 0.5 + double(cfg.counting.line_x(:)) * w;
py = 0.5 + double(cfg.counting.line_y(:)) * h;
trk.line = [px py];
trk.lineMask = lineMask(trk.line, roi);
trk.H = [];
trk.roadKm = NaN;
if ~isempty(ground)
    trk.H = ground.H;
    v = ground.V(roi & ground.valid);
    if ~isempty(v)
        trk.roadKm = (max(v) - min(v)) / 1000;
    end
end
end

function t = emptyTracks()
t = struct('id', {}, 'p', {}, 'p0', {}, 'v', {}, 'bbox', {}, 'hits', {}, 'misses', {}, ...
    'firstSide', {}, 'counted', {}, 'hist', {}, 'kmh', {});
end

function m = lineMask(line, roi)
% The infinite line through the two points, where it crosses the road area.
[h, w] = size(roi);
a = line(1, :); b = line(2, :);
d = b - a;
n = ceil(4 * max(h, w));
s = linspace(-2, 3, n);           % well beyond both points
x = round(a(1) + s * d(1));
y = round(a(2) + s * d(2));
ok = x >= 1 & x <= w & y >= 1 & y <= h;
m = false(h, w);
m(sub2ind([h w], y(ok), x(ok))) = true;
m = imdilate(m, true(2)) & roi;
end
