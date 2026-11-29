function writeAnnotated(sharedDir, rgb, fg, roiEdge, overlay, quality, marks)
%WRITEANNOTATED Write annotated.jpg atomically (docs/SPEC.md 4.4).
%   writeAnnotated(sharedDir, rgb, fg, roiEdge, overlay, quality)
%     overlay true:  the frame with foreground tinted red (60% frame +
%                    40% red) and the ROI outline (roiEdge, a precomputed
%                    boundarymask) in yellow, no text (SPEC 4.4)
%     overlay false: the plain frame, for the Live Monitor's "Show
%                    detections" switch (extension, README)
%   Used by writeOutputs for every frame and by trafficBackend to redraw
%   the last frame when the switch changes while the run is paused.
%
%   writeAnnotated(..., marks) with counting on (extension) also draws, when
%   overlay is true, marks.line (the count line mask) in cyan and the
%   tracked vehicles' boxes marks.boxes ([x y w h] rows) in white, green
%   once marks.counted says they were counted.

if overlay
    img = annotate(rgb, fg, roiEdge);
    if nargin >= 7 && ~isempty(marks)
        img = drawMarks(img, marks);
    end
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

function img = drawMarks(img, marks)
if ~isempty(marks.line)
    img = paint(img, marks.line, [0 230 255]);
end
[h, w, ~] = size(img);
for k = 1:size(marks.boxes, 1)
    b = marks.boxes(k, :);
    x1 = max(1, round(b(1) + 0.5)); y1 = max(1, round(b(2) + 0.5));
    x2 = min(w, round(b(1) + b(3) - 0.5)); y2 = min(h, round(b(2) + b(4) - 0.5));
    if x2 <= x1 || y2 <= y1
        continue
    end
    m = false(h, w);
    m(y1, x1:x2) = true; m(y2, x1:x2) = true;
    m(y1:y2, x1) = true; m(y1:y2, x2) = true;
    if marks.counted(k)
        img = paint(img, m, [60 255 120]);
    else
        img = paint(img, m, [255 255 255]);
    end
end
end

function img = paint(img, m, color)
for c = 1:3
    ch = img(:, :, c);
    ch(m) = color(c);
    img(:, :, c) = ch;
end
end
