function [trk, out] = trackVehicles(trk, L, scale, minArea, t)
%TRACKVEHICLES Follow vehicles between frames and count those crossing the line.
%   [trk, out] = trackVehicles(trk, L, scale, minArea, t) takes the vehicle
%   labels of this frame (splitVehicles), state.scale, the blob minimum
%   area (filterBlobs) and the frame's time in seconds. Use the source's own
%   time (video time for a file) so speeds are right however fast frames
%   are processed. A jump back in time or a gap above MAX_GAP_S (seek,
%   loop, pause) starts the tracks afresh; counts are kept.
%
%   Each vehicle is a point, the bottom centre of its box, where it meets
%   the road. Tracks predict that point with constant velocity, and
%   detections are assigned to them by minimum total cost (matchpairs, the
%   Hungarian method):
%     cost = distance from the prediction / min(track size, detection size)
%            + SIZE_COST * |log(detection area / track area)|
%   with size = sqrt(width * height) of the box, so a vehicle may move about
%   its own size per frame anywhere in the image (GATE), and a track does
%   not jump onto a much larger blob of merged vehicles or a fragment.
%
%   A track is confirmed after CONFIRM_HITS matches. A confirmed track is
%   counted once, towards the camera (moving down the image) or away, when
%   it is now on the other side of the count line than where it was first
%   seen, it has moved at least MIN_TRAVEL of its size since, and it moves
%   the way it crossed (a box whose bottom jumps over the line as it
%   merges with a neighbour or a shadow is not a crossing).
%   With calibration (trk.H) the points are also mapped to the road in
%   metres and the speed is the least-squares slope of position over the
%   last HIST_S seconds.
%
%   out: counted, towards, away (totals), flow_per_min (crossings in the
%   last FLOW_WINDOW_S, per minute; NaN for the first MIN_FLOW_SPAN_S),
%   speed_kmh (mean speed of those crossings, NaN without calibration),
%   in_view (confirmed vehicles seen this frame), density_per_km (in_view
%   over the road length, NaN without calibration), tracks (struct array
%   id, bbox [x y w h] pixels, kmh, counted for the vehicles in view).

% Tracking constants (frames at 5 to 25 fps), not tunables.
CONFIRM_HITS = 4;       % matches before a track counts as a vehicle
SIZE_COST = 0.5;        % weight of a change in box area in the cost
MIN_TRAVEL = 0.5;       % movement since first seen, in vehicle sizes
MAX_MISSES = 4;         % frames a track may go unseen (occlusion, merge)
GATE = 1.0;             % largest cost of an assignment (vehicle sizes)
HIST_S = 2;             % positions kept for the speed fit
SPEED_MIN_SPAN_S = 0.4; % shortest history that gives a speed
MAX_GAP_S = 1.5;        % longer gaps reset the tracks
FLOW_WINDOW_S = 60;
MIN_FLOW_SPAN_S = 10;
MIN_PART_FRAC = 0.3;    % split parts smaller than this share of minArea are dropped

if isnan(trk.lastT) || t <= trk.lastT || t - trk.lastT > MAX_GAP_S
    trk.tracks = trk.tracks([]);
    trk.startT = t;
    dt = 0;
else
    dt = t - trk.lastT;
end
trk.lastT = t;

% detections: bottom-centre points and boxes
props = regionprops(L, 'BoundingBox', 'Area');
bbox = reshape([props.BoundingBox], 4, []).';
area = reshape([props.Area], [], 1);
if isempty(bbox)
    bbox = zeros(0, 4);
end
pts = [bbox(:, 1) + bbox(:, 3) / 2, bbox(:, 2) + bbox(:, 4)];
if ~isempty(scale)
    rows = min(max(round(pts(:, 2)), 1), numel(scale));
    s = double(scale(rows));
else
    s = ones(size(area));
end
keep = area >= MIN_PART_FRAC * minArea * s(:) .^ 2 & area > 0;
bbox = bbox(keep, :);
pts = pts(keep, :);
nd = size(pts, 1);
areaDet = bbox(:, 3) .* bbox(:, 4);
sizeDet = sqrt(areaDet);

% assignment
nt = numel(trk.tracks);
matchedT = false(nt, 1);
matchedD = false(nd, 1);
if nt > 0 && nd > 0 && dt > 0
    P = reshape([trk.tracks.p], 2, []).' + reshape([trk.tracks.v], 2, []).' * dt;
    B = reshape([trk.tracks.bbox], 4, []).';
    areaTrk = B(:, 3) .* B(:, 4);
    C = hypot(P(:, 1) - pts(:, 1).', P(:, 2) - pts(:, 2).') ./ min(sqrt(areaTrk), sizeDet.') ...
        + SIZE_COST * abs(log(areaDet.' ./ areaTrk));
    C(C > GATE) = 1e3;
    pairs = matchpairs(C, GATE / 2);
    for k = 1:size(pairs, 1)
        i = pairs(k, 1); j = pairs(k, 2);
        tr = trk.tracks(i);
        vNew = (pts(j, :) - tr.p) / dt;
        if tr.hits >= 2
            tr.v = 0.5 * tr.v + 0.5 * vNew;
        else
            tr.v = vNew;
        end
        tr.p = pts(j, :);
        tr.bbox = bbox(j, :);
        tr.hits = tr.hits + 1;
        tr.misses = 0;
        tr = addPosition(tr, t, trk.H, HIST_S);
        tr.kmh = speedOf(tr.hist, SPEED_MIN_SPAN_S);
        side = lineSide(trk.line, tr.p);
        if tr.firstSide == 0
            tr.firstSide = side;
        end
        if ~tr.counted && tr.hits >= CONFIRM_HITS && side ~= 0 && tr.firstSide ~= 0 && side ~= tr.firstSide ...
                && norm(tr.p - tr.p0) >= MIN_TRAVEL * sizeDet(j) ...
                && motionSide(trk.line, tr.v) == side
            tr.counted = true;
            dir = 2 - (tr.v(2) > 0);          % 1 towards the camera, 2 away
            trk.counts(dir) = trk.counts(dir) + 1;
            trk.events(end + 1, :) = [t, dir, tr.kmh];
        end
        trk.tracks(i) = tr;
        matchedT(i) = true;
        matchedD(j) = true;
    end
end

% unseen tracks coast on their prediction, then are dropped
for i = find(~matchedT)'
    trk.tracks(i).misses = trk.tracks(i).misses + 1;
    trk.tracks(i).p = trk.tracks(i).p + trk.tracks(i).v * dt;
end
if nt > 0
    trk.tracks = trk.tracks([trk.tracks.misses] <= MAX_MISSES);
end

% new tracks
for j = find(~matchedD)'
    tr = struct('id', trk.nextId, 'p', pts(j, :), 'p0', pts(j, :), 'v', [0 0], 'bbox', bbox(j, :), 'hits', 1, ...
        'misses', 0, 'firstSide', lineSide(trk.line, pts(j, :)), 'counted', false, ...
        'hist', zeros(0, 3), 'kmh', NaN);
    tr = addPosition(tr, t, trk.H, HIST_S);
    trk.tracks(end + 1) = tr;
    trk.nextId = trk.nextId + 1;
end

% summary
trk.events = trk.events(trk.events(:, 1) > t - FLOW_WINDOW_S, :);
span = min(FLOW_WINDOW_S, t - trk.startT);
flow = NaN;
if span >= MIN_FLOW_SPAN_S
    flow = size(trk.events, 1) / (span / 60);
end
speed = NaN;
if any(~isnan(trk.events(:, 3)))
    speed = mean(trk.events(:, 3), 'omitnan');
end
inView = trk.tracks([]);
if ~isempty(trk.tracks)
    inView = trk.tracks([trk.tracks.hits] >= CONFIRM_HITS & [trk.tracks.misses] == 0);
end
density = NaN;
if ~isnan(trk.roadKm) && trk.roadKm > 0
    density = numel(inView) / trk.roadKm;
end
out = struct('counted', sum(trk.counts), 'towards', trk.counts(1), 'away', trk.counts(2), ...
    'flow_per_min', flow, 'speed_kmh', speed, 'in_view', numel(inView), ...
    'density_per_km', density, ...
    'tracks', struct('id', {inView.id}, 'bbox', {inView.bbox}, 'kmh', {inView.kmh}, ...
        'counted', {inView.counted}));
end

% -------------------------------------------------------------------------
function tr = addPosition(tr, t, H, histS)
if isempty(H)
    return
end
q = H * [tr.p(:); 1];
tr.hist(end + 1, :) = [t, q(1) / q(3), q(2) / q(3)];
tr.hist = tr.hist(tr.hist(:, 1) >= t - histS, :);
end

function kmh = speedOf(hist, minSpan)
% Least-squares slope of road position over time, in km/h.
kmh = NaN;
if size(hist, 1) < 3 || hist(end, 1) - hist(1, 1) < minSpan
    return
end
tt = hist(:, 1) - mean(hist(:, 1));
den = sum(tt .^ 2);
vu = sum(tt .* (hist(:, 2) - mean(hist(:, 2)))) / den;
vv = sum(tt .* (hist(:, 3) - mean(hist(:, 3)))) / den;
kmh = 3.6 * hypot(vu, vv);
end

function s = motionSide(line, v)
% The side of the line that velocity v points to (+1 or -1, 0 along it).
d = line(2, :) - line(1, :);
s = sign(d(1) * v(2) - d(2) * v(1));
end

function s = lineSide(line, p)
% +1 or -1 for the two sides of the line through line(1,:) and line(2,:).
d = line(2, :) - line(1, :);
s = sign(d(1) * (p(2) - line(1, 2)) - d(2) * (p(1) - line(1, 1)));
end
