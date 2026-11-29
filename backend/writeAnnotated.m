function writeAnnotated(sharedDir, rgb, fg, roiEdge, overlay, quality)
%WRITEANNOTATED Write annotated.jpg atomically (docs/SPEC.md 4.4).
%   writeAnnotated(sharedDir, rgb, fg, roiEdge, overlay, quality)
%     overlay true:  the frame with foreground tinted red (60% frame +
%                    40% red) and the ROI outline (roiEdge, a precomputed
%                    boundarymask) in yellow, no text (SPEC 4.4)
%     overlay false: the plain frame, for the Live Monitor's "Show
%                    detections" switch (extension, README)
%   Used by writeOutputs for every frame and by trafficBackend to redraw
%   the last frame when the switch changes while the run is paused.

if overlay
    img = annotate(rgb, fg, roiEdge);
else
    img = rgb;
end
finalPath = fullfile(sharedDir, 'annotated.jpg');
tmpPath = [finalPath '.tmp'];
imwrite(img, tmpPath, 'jpg', 'Quality', quality);
atomicMove(tmpPath, finalPath);
end

% -------------------------------------------------------------------------
function img = annotate(rgb, fg, edge)
% Blend 60% frame + 40% pure red on foreground pixels, then draw the ROI
% boundary in yellow.
TINT = 0.4;
img = single(rgb);
red = single(reshape([255 0 0], 1, 1, 3));
m = repmat(fg, 1, 1, 3);
tinted = (1 - TINT) * img + TINT * red;
img(m) = tinted(m);
img = uint8(img);

yellow = uint8([255 255 0]);
for c = 1:3
    ch = img(:, :, c);
    ch(edge) = yellow(c);
    img(:, :, c) = ch;
end
end
