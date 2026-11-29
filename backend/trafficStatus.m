function t = trafficStatus(r, frameSize)
%TRAFFICSTATUS The counting results of a frame as status.json shows them.
%   t = trafficStatus(r, frameSize) returns [] when counting is off, else a
%   struct: counted, towards, away, flow_per_min, speed_kmh,
%   density_per_km, in_view, and tracks, a cell list of {id, x, y, w, h
%   (box as fractions of the frame), kmh, counted} for the vehicles in view
%   (NaN becomes null in JSON). frameSize is [H W] of the processed frame.
t = [];
if ~isfield(r, 'traffic') || isempty(r.traffic)
    return
end
a = r.traffic;
h = frameSize(1); w = frameSize(2);
tracks = cell(1, numel(a.tracks));
for k = 1:numel(a.tracks)
    b = a.tracks(k).bbox;
    tracks{k} = struct('id', a.tracks(k).id, ...
        'x', round((b(1) - 0.5) / w, 4), 'y', round((b(2) - 0.5) / h, 4), ...
        'w', round(b(3) / w, 4), 'h', round(b(4) / h, 4), ...
        'kmh', round(a.tracks(k).kmh), 'counted', a.tracks(k).counted);
end
t = struct('counted', a.counted, 'towards', a.towards, 'away', a.away, ...
    'flow_per_min', round(a.flow_per_min, 1), 'speed_kmh', round(a.speed_kmh, 1), ...
    'density_per_km', round(a.density_per_km, 1), 'in_view', a.in_view, ...
    'tracks', {tracks});
end
