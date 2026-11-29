function s = distanceScale(roi)
%DISTANCESCALE Apparent size of objects at each image row, from the drawn road area.
%   s = distanceScale(roi) returns an H-by-1 vector in (0, 1]: the width of
%   the road area at each row divided by its widest row. The road has the
%   same real width all along, so this ratio follows how much smaller a
%   vehicle looks at that distance (1 at the near edge, about 0.15 near the
%   horizon on a typical motorway view). Rows outside the road area get 1.
%
%   Used by the distance-scaled cleanup (cfg.morphology.distance_scaling,
%   extension beyond docs/SPEC.md, README): the opening and closing radii
%   and the minimum blob area shrink with s, so a distant car a few pixels
%   tall is not erased by a disk sized for near vehicles.
%
%   The row widths are smoothed with a 9-row moving maximum so a thin
%   strip of the polygon (for example where two carriageways are joined)
%   does not read as a far-away row.

if ~islogical(roi) || ~ismatrix(roi) || ~any(roi(:))
    error('traffic:scale:badRoi', 'distanceScale needs a non-empty logical H-by-W ROI mask.');
end
SMOOTH_ROWS = 9;
w = double(sum(roi, 2));
inside = w > 0;
w = movmax(w, SMOOTH_ROWS);
s = ones(size(w));
s(inside) = w(inside) / max(w);
end
