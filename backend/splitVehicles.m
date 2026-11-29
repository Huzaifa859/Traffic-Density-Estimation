function [L, n] = splitVehicles(fg, scale, depthPx, minArea)
%SPLITVEHICLES Label the vehicles in a foreground mask, splitting touching ones.
%   [L, n] = splitVehicles(fg, scale, depthPx) returns a label matrix with
%   one label per vehicle (0 = background) and the number of labels. Two
%   vehicles that touch in the image make one blob; this cuts it where it
%   narrows, by a marker-controlled watershed on the distance transform:
%
%     D = distance of each foreground pixel to the background, divided by
%         scale(row) (how large objects look on that row, from initState)
%         so far and near vehicles are judged alike
%     markers = regional maxima of D at least depthPx deep (imextendedmax),
%         one per body wider than its neck to the next by depthPx
%     L = watershed of -D with only those minima
%
%   A blob with one marker stays whole (a long truck has a ridge, not two
%   peaks). depthPx = 0 skips the splitting: L = bwlabel(fg, 8).
%   scale is H-by-1 (state.scale); [] means 1 on every row.
%
%   [L, n] = splitVehicles(fg, scale, depthPx, minArea) only tries blobs of
%   at least 2 * minArea * scale^2 pixels: smaller ones cannot hold two
%   vehicles. Each blob is processed in its own bounding box, so the cost
%   follows the traffic, not the frame size.

if nargin < 4
    minArea = 0;
end
cc = bwconncomp(fg, 8);
L = zeros(size(fg));
n = 0;
if depthPx <= 0 || cc.NumObjects == 0
    L = labelmatrix(cc);
    L = double(L);
    n = cc.NumObjects;
    return
end
[h, w] = size(fg);
if isempty(scale)
    scale = ones(h, 1);
end
s = max(double(scale(:)), 0.05);          % per row; floor keeps far rows finite
for k = 1:cc.NumObjects
    idx = cc.PixelIdxList{k};
    [r, c] = ind2sub([h w], idx);
    rowScale = s(round(median(r)));
    if numel(idx) < 2 * minArea * rowScale ^ 2
        n = n + 1;
        L(idx) = n;
        continue
    end
    % the blob's box with a 1-px empty margin all round, so the distance
    % transform sees background on every side
    r0 = min(r) - 2; c0 = min(c) - 2;
    bh = max(r) - r0 + 1; bw = max(c) - c0 + 1;
    blob = false(bh, bw);
    blob(sub2ind([bh bw], r - r0, c - c0)) = true;
    D = bwdist(~blob) ./ s(min(max((r0 + 1:r0 + bh)', 1), h));
    markers = imextendedmax(D, depthPx) & blob;
    m = bwconncomp(markers, 8);
    if m.NumObjects <= 1
        n = n + 1;
        L(idx) = n;
        continue
    end
    W = watershed(imimposemin(-D, markers), 8);
    lab = W(sub2ind(size(W), r - r0, c - c0));
    parts = unique(lab(lab > 0));
    for j = parts'
        n = n + 1;
        L(idx(lab == j)) = n;
    end
end
end
