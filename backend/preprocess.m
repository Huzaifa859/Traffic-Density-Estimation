function [g, rgb] = preprocess(frame, cfg)
%PREPROCESS Resize, convert to gray, enhance contrast and denoise a frame.
%   [g, rgb] = preprocess(frame, cfg) returns
%     rgb  the frame resized to cfg.proc.width (aspect ratio kept), uint8 H-by-W-by-3
%     g    the processed grayscale frame, uint8 H-by-W
%
%   Steps (docs/SPEC.md section 5):
%     1. imresize(frame, [NaN cfg.proc.width])
%     2. rgb2gray
%     3. contrast per cfg.preprocess.contrast:
%          none            no change
%          imadjust_fixed  imadjust(g) with its default limits (stretchlim,
%                          1% saturation); see README "Implementation notes"
%          adapthisteq     CLAHE with default parameters
%          histeq          global histogram equalization
%     4. medfilt2 with a median_k-by-median_k window and symmetric padding
%        (median_k = 1 skips it)
%     5. imgaussfilt with blur_sigma (0 skips it)
%
%   A grayscale input frame is accepted; rgb then repeats it in 3 channels.

if isempty(frame) || ~(ismatrix(frame) || (ndims(frame) == 3 && size(frame, 3) == 3))
    error('traffic:preprocess:badFrame', ...
        'preprocess expects an H-by-W grayscale or H-by-W-by-3 color frame, got size %s.', ...
        mat2str(size(frame)));
end
if ~isa(frame, 'uint8')
    frame = im2uint8(frame);
end

rgb = imresize(frame, [NaN cfg.proc.width]);
if ismatrix(rgb)
    g = rgb;
    rgb = cat(3, rgb, rgb, rgb);
else
    g = rgb2gray(rgb);
end

switch cfg.preprocess.contrast
    case 'none'
        % no contrast change
    case 'imadjust_fixed'
        g = imadjust(g);
    case 'adapthisteq'
        g = adapthisteq(g);
    case 'histeq'
        g = histeq(g);
    otherwise
        error('traffic:preprocess:badContrast', ...
            'Unknown preprocess.contrast "%s". Expected none, imadjust_fixed, adapthisteq or histeq.', ...
            cfg.preprocess.contrast);
end

k = cfg.preprocess.median_k;
if k > 1
    % Same result as medfilt2(g, [k k], 'symmetric'), but medfilt2's
    % default (zero) padding has a much faster code path: pad by the
    % half-window symmetrically, filter, crop. ~1 ms instead of ~5 ms at 640 px.
    p = (k - 1) / 2;
    g = medfilt2(padarray(g, [p p], 'symmetric'), [k k]);
    g = g(p + 1:end - p, p + 1:end - p);
end

if cfg.preprocess.blur_sigma > 0
    g = imgaussfilt(g, cfg.preprocess.blur_sigma);
end
end
