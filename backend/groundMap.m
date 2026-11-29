function g = groundMap(cfg, h, w)
%GROUNDMAP Map every pixel of the processed frame onto the road plane (metres).
%   g = groundMap(cfg, h, w) uses cfg.calibration (extension, README): four
%   image points, as fractions of the frame (order near-left, near-right,
%   far-right, far-left), that are the corners of a rectangle on the road
%   surface, width_m across the road and length_m along it. A plane seen
%   through a camera is a projective transform (homography) of the image,
%   so these four correspondences fix it exactly. For the h-by-w frame:
%
%     H      3x3 homography: [U V 1]' ~ H * [px py 1]', where px, py are
%            pixel coordinates (pixel centres at integers, the same mapping
%            as makeRoiMask: px = 0.5 + x*w)
%     U, V   h-by-w road coordinates of each pixel centre in metres: U
%            across the road, V along it, both 0 at the near-left point;
%            V grows away from the camera
%     valid  h-by-w logical, pixels that lie on the road plane in front of
%            the camera. Pixels on or above the horizon line of the plane
%            have no road position and are false.
%     area   h-by-w road area each pixel covers (m^2), |det J| of the map,
%            which for a homography is |det(H)| / |w|^3 (w = third row of
%            H times [px py 1]'). 0 where not valid.
%     mpp    h-by-w metres per pixel along the image row (how large one
%            pixel is across the road at that point). Inf where not valid.
%     cam    the camera, recovered from H assuming square pixels and the
%            optical axis through the image centre (Zhang's method for one
%            plane): ok, f (focal length, pixels), hfov (degrees), height
%            (m above the road), footU, footV (road point below it). ok is
%            false when H is not consistent with such a camera.
%     dist   h-by-w distance along the road surface from the point below
%            the camera (m), NaN where not valid or without a camera
%     footprint  h-by-w share of each pixel's road area that a vehicle
%            seen there stands on: a vehicle of length L and height h at
%            distance d hides h*d/(height - h) of road behind its roof, so
%            its image covers L + h*d/(height - h) of road for L of
%            footprint, giving 1 / (1 + (h/L) * d / (height - h)) with the
%            typical VEHICLE_HEIGHT_M and VEHICLE_HEIGHT_RATIO (h/L). 1
%            without a camera.
%
%   Errors: traffic:calibration:badSize, traffic:calibration:singular.

% A typical vehicle box: height over length (car 1.5/4.5, van 2/5.5, truck
% 4/16, bus 3.2/12) and a car's height. Modelling constants, not tunables.
VEHICLE_HEIGHT_RATIO = 0.3;
VEHICLE_HEIGHT_M = 1.5;

if ~isPositiveInt(h) || ~isPositiveInt(w)
    error('traffic:calibration:badSize', 'groundMap needs positive integer h and w, got %s and %s.', ...
        mat2str(h), mat2str(w));
end
c = cfg.calibration;
px = 0.5 + double(c.x(:)) * w;
py = 0.5 + double(c.y(:)) * h;
W = double(c.width_m);
L = double(c.length_m);
road = [0 0; W 0; W L; 0 L];

H = homography([px py], road);

[X, Y] = meshgrid(1:w, 1:h);
den = H(3, 1) * X + H(3, 2) * Y + H(3, 3);
U = (H(1, 1) * X + H(1, 2) * Y + H(1, 3)) ./ den;
V = (H(2, 1) * X + H(2, 2) * Y + H(2, 3)) ./ den;

% The calibration points are on the road, so their denominator has the sign
% of "in front of the camera"; pixels with the other sign (or ~0) are on or
% beyond the horizon.
side = sign(H(3, :) * [px(1); py(1); 1]);
% Numerical tolerance, not a tunable: |den| this small is the horizon itself.
valid = sign(den) == side & abs(den) > 1e-12 * max(abs(H(3, :)));

area = abs(det(H)) ./ abs(den) .^ 3;
dUdx = (H(1, 1) - U * H(3, 1)) ./ den;
dVdx = (H(2, 1) - V * H(3, 1)) ./ den;
mpp = hypot(dUdx, dVdx);

area(~valid) = 0;
mpp(~valid) = Inf;
U(~valid) = NaN;
V(~valid) = NaN;

cam = cameraFromHomography(H, (w + 1) / 2, (h + 1) / 2, w);
if cam.ok
    dist = hypot(U - cam.footU, V - cam.footV);
    % (a camera lower than about a car roof sees no road behind vehicles)
    footprint = 1 ./ (1 + VEHICLE_HEIGHT_RATIO * dist / max(cam.height - VEHICLE_HEIGHT_M, 0.5));
    footprint(~valid) = 0;
else
    dist = NaN(h, w);
    footprint = double(valid);
end

g = struct('H', H, 'U', U, 'V', V, 'valid', valid, 'area', area, 'mpp', mpp, ...
    'cam', cam, 'dist', dist, 'footprint', footprint);
end

% -------------------------------------------------------------------------
function cam = cameraFromHomography(H, cx, cy, w)
% Zhang (2000), one plane: G = inv(H) maps road to image and equals
% K*[r1 r2 t] up to scale. With square pixels, no skew and the principal
% point at (cx, cy), r1 and r2 orthonormal give two equations in 1/f^2
% (least squares, as either can be degenerate: a camera looking straight
% along the road sees the across-road direction at infinity).
cam = struct('ok', false, 'f', NaN, 'hfov', NaN, 'height', NaN, 'footU', NaN, 'footV', NaN);
g = [1 0 -cx; 0 1 -cy; 0 0 1] * inv(H); %#ok<MINV>
g1 = g(:, 1); g2 = g(:, 2); g3 = g(:, 3);
A = [g1(1) * g2(1) + g1(2) * g2(2); g1(1)^2 + g1(2)^2 - g2(1)^2 - g2(2)^2];
b = -[g1(3) * g2(3); g1(3)^2 - g2(3)^2];
x = A \ b;
if ~(isfinite(x) && x > 0)
    return
end
f = 1 / sqrt(x);
Kinv = diag([1 / f, 1 / f, 1]);
lambda = 1 / norm(Kinv * g1);
r1 = lambda * Kinv * g1;
r2 = lambda * Kinv * g2;
t = lambda * Kinv * g3;
if t(3) < 0                     % the road must be in front of the camera
    r1 = -r1; r2 = -r2; t = -t;
end
C = -[r1, r2, cross(r1, r2)]' * t;
hfov = 2 * atand(w / 2 / f);
% Plausibility, not tunables: |r2| = 1 is the second orthonormality check
% (the least squares can only satisfy both when the assumptions hold), and
% a real traffic camera is 1 to 200 m up with a 5 to 150 degree view.
cam.f = f; cam.hfov = hfov; cam.height = abs(C(3)); cam.footU = C(1); cam.footV = C(2);
cam.ok = all(isfinite(C)) && abs(norm(r2) - 1) < 0.25 ...
    && cam.height >= 1 && cam.height <= 200 && hfov >= 5 && hfov <= 150;
end

% -------------------------------------------------------------------------
function H = homography(img, road)
% Direct linear transform for exactly four point pairs, with h33 = 1. The
% image points are scaled to about unit size first so the 8x8 system is
% well conditioned.
s = max(abs(img(:)));
p = img / s;
A = zeros(8, 8);
b = zeros(8, 1);
for k = 1:4
    x = p(k, 1); y = p(k, 2); u = road(k, 1); v = road(k, 2);
    A(2 * k - 1, :) = [x y 1 0 0 0 -x * u -y * u];
    A(2 * k, :)     = [0 0 0 x y 1 -x * v -y * v];
    b(2 * k - 1) = u;
    b(2 * k) = v;
end
% Numerical tolerance, not a tunable: three collinear points give rcond ~ 1e-17.
if rcond(A) < 1e-12
    error('traffic:calibration:singular', ...
        'The 4 calibration points do not define a road plane (three of them are in a line).');
end
hv = A \ b;
Hn = [hv(1:3)'; hv(4:6)'; hv(7:8)' 1];
H = Hn * diag([1 / s, 1 / s, 1]);
end

function tf = isPositiveInt(v)
tf = isnumeric(v) && isscalar(v) && isreal(v) && isfinite(v) && v >= 1 && v == round(v);
end
