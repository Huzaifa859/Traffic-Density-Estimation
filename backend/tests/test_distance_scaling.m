function tests = test_distance_scaling
%TEST_DISTANCE_SCALING Distance-scaled cleanup (morphology.distance_scaling extension).
%   A trapezoid road area (narrow at the top, as a road seen in perspective):
%   a small blob near the top is a distant vehicle, the same blob near the
%   bottom is noise next to near vehicles.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_distance_scaling.m'))"
tests = functiontests(localfunctions);
end

function setupOnce(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
tc.TestData.tmp = tempname;
mkdir(tc.TestData.tmp);
end

function teardownOnce(tc)
if isfolder(tc.TestData.tmp)
    rmdir(tc.TestData.tmp, 's');
end
end

function cfg = makeCfg(tc, scaled)
s = struct('morphology', struct('open_radius', 2, 'close_radius', 5, 'distance_scaling', scaled, ...
    'reconstruct_open', false), 'blobs', struct('min_area_frac', 0.002));
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function roi = trapezoid()
% 200x300 frame, road 30 px wide at row 20, 280 px wide at row 199
roi = poly2mask([135 165 290 10], [20 20 199 199], 200, 300);
end

% ------------------------------------------------------------------ tests
function testScaleFollowsRoadWidth(tc)
roi = trapezoid();
s = distanceScale(roi);
tc.verifyEqual(s(199), 1, 'AbsTol', 0.02, 'widest row');
tc.verifyLessThan(s(25), 0.2, 'far rows look small');
tc.verifyTrue(all(diff(s(30:190)) >= 0), 'grows towards the camera');
tc.verifyEqual(s(5), 1, 'outside the road area');
tc.verifyError(@() distanceScale(false(5)), 'traffic:scale:badRoi');
end

function testDistantVehicleSurvivesTheOpening(tc)
roi = trapezoid();
fg = false(200, 300);
fg(24:26, 148:152) = true;          % 3x5 px distant car near the top
fg(150:175, 100:150) = true;        % near car
plainCfg = makeCfg(tc, false);
plain = cleanMask(fg, plainCfg, roi, initState(plainCfg, roi));
scaledCfg = makeCfg(tc, true);
scaled = cleanMask(fg, scaledCfg, roi, initState(scaledCfg, roi));
tc.verifyFalse(any(plain(24:26, 148:152), 'all'), 'a radius-2 disk erases the distant car');
tc.verifyTrue(all(scaled(24:26, 148:152), 'all'), 'distance scaling keeps it');
tc.verifyEqual(nnz(scaled(150:175, 100:150)), nnz(plain(150:175, 100:150)), 'near car treated as before');
end

function testCloseRadiusShrinksWithDistance(tc)
% Two distant cars 4 px apart stay separate; two near ones 4 px apart join.
roi = trapezoid();
fg = false(200, 300);
fg(28:32, 140:144) = true; fg(28:32, 149:153) = true;
fg(160:175, 60:90) = true; fg(160:175, 95:125) = true;
cfg = makeCfg(tc, true);
out = cleanMask(fg, cfg, roi, initState(cfg, roi));
far = bwconncomp(out(20:40, :));
near = bwconncomp(out(150:185, :));
tc.verifyEqual(far.NumObjects, 2, 'distant cars not merged');
tc.verifyEqual(near.NumObjects, 1, 'near gap closed as before');
end

function testMinBlobAreaScales(tc)
roi = trapezoid();
fg = false(200, 300);
fg(24:27, 148:151) = true;          % 16 px far away: a vehicle there
fg(180:183, 148:151) = true;        % 16 px close by: noise
[plain, b1] = filterBlobs(fg, roi, makeCfg(tc, false));
[scaled, b2] = filterBlobs(fg, roi, makeCfg(tc, true));
tc.verifyEqual(b1.count, 0, 'one limit for the whole road removes both');
tc.verifyEqual(b2.count, 1);
tc.verifyTrue(all(scaled(24:27, 148:151), 'all'), 'the distant one is kept');
tc.verifyFalse(any(scaled(180:183, :), 'all'));
tc.verifyFalse(any(plain(:)));
end

function testStaleStateIsRejected(tc)
roi = trapezoid();
state = initState(makeCfg(tc, false), roi);
tc.verifyError(@() cleanMask(false(200, 300), makeCfg(tc, true), roi, state), 'traffic:mask:staleState');
end

function testBandedCleaningMatchesWholeFrameOperations(tc)
% cleanMask works on each distance band with a margin; the result must be
% exactly that of applying every radius to the whole frame.
cfg = makeCfg(tc, true);
roi = trapezoid();
[h, w] = size(roi);
rng(11);
for k = 0:5
    cfg.morphology.reconstruct_open = mod(k, 2) == 1;      % both opening variants
    state = initState(cfg, roi);
    tc.verifyGreaterThan(numel(unique(state.se.closeRadii(state.se.closeRadii > 0))), 2, 'several bands to test');
    field = imgaussfilt(rand(h, w), 1.5);
    fg = field > quantile(field(roi), 1 - [0.05 0.2 0.4] * [k < 2; k == 2 || k == 3; k > 3]) & roi;
    fg(round(h * 0.6):round(h * 0.6) + 10, round(w * 0.3):round(w * 0.45)) = true;
    fg = fg & roi;
    want = wholeFrame(fg, state.se.openRadii, state.se.disks, @imopen);
    want = imreconstructIf(cfg, want, fg);
    want = wholeFrame(want, state.se.closeRadii, state.se.disks, @imclose);
    if cfg.morphology.fill_holes, want = imfill(want, 'holes'); end
    want = want & roi;
    tc.verifyEqual(cleanMask(fg, cfg, roi, state), want);
end
end

function out = wholeFrame(fg, radii, disks, op)
out = fg;
for k = reshape(unique(radii(radii > 0)), 1, [])
    part = op(fg, disks{k});
    out(radii == k, :) = part(radii == k, :);
end
end

function out = imreconstructIf(cfg, opened, fg)
out = opened;
if cfg.morphology.reconstruct_open
    out = imreconstruct(opened, fg);
end
end
