function tests = test_cleanMask
%TEST_CLEANMASK Tests for cleanMask and the structuring elements in initState.
%   Deterministic synthetic masks. Defaults: open_radius 2, close_radius 5,
%   fill_holes true.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_cleanMask.m'))"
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

% ---------------------------------------------------------------- helpers
function cfg = makeCfg(tc, morph)
s = struct();
if nargin > 1
    s.morphology = morph;
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function out = clean(cfg, fg, roi)
out = cleanMask(fg, cfg, roi, initState(cfg, roi));
end

function n = components(mask)
cc = bwconncomp(mask, 8);
n = cc.NumObjects;
end

% ============================================= structuring elements in state
function testInitStateBuildsElementsOnce(tc)
cfg = makeCfg(tc);
state = initState(cfg, true(10, 10));
tc.verifyClass(state.se.open, 'strel');
tc.verifyClass(state.se.close, 'strel');
tc.verifyEqual(state.se.open.Neighborhood, strel('disk', 2).Neighborhood);
tc.verifyEqual(state.se.close.Neighborhood, strel('disk', 5).Neighborhood);
tc.verifyEqual([state.se.openRadius state.se.closeRadius], [2 5]);
end

function testUsesElementsFromState(tc)
% Replace the opening element with an identity element: specks that the
% real disk would remove now survive, so cleanMask must be using state.se.
cfg = makeCfg(tc, struct('close_radius', 0, 'fill_holes', false));
roi = true(40, 40);
fg = false(40, 40); fg(10, 10) = true; fg(30, 30) = true;
state = initState(cfg, roi);
tc.verifyFalse(any(cleanMask(fg, cfg, roi, state), 'all'), 'real disk removes the specks');
state.se.open = strel('square', 1);
tc.verifyEqual(cleanMask(fg, cfg, roi, state), fg, 'identity element from state keeps them');
end

function testStaleElementsAreRejected(tc)
cfg = makeCfg(tc);
roi = true(20, 20);
state = initState(cfg, roi);
cfg.morphology.close_radius = 7;   % config changed, state not rebuilt
tc.verifyError(@() cleanMask(false(20, 20), cfg, roi, state), 'traffic:mask:staleState');
end

% ================================================== opening and closing
function testOpeningRemovesSmallNoise(tc)
cfg = makeCfg(tc);
roi = true(80, 80);
fg = false(80, 80);
fg(5, 5) = true;                 % single pixel
fg(10:11, 60:61) = true;         % 2x2
fg(70:73, 10:13) = true;         % 4x4: the radius-2 disk (5 px wide) does not fit
fg(40, 20:70) = true;            % 1 px thick line
out = clean(cfg, fg, roi);
tc.verifyFalse(any(out(:)));
end

function testValidObjectIsPreserved(tc)
cfg = makeCfg(tc);
roi = true(100, 100);
fg = false(100, 100);
fg(31:60, 21:60) = true;         % 30x40 vehicle
out = clean(cfg, fg, roi);
tc.verifyFalse(any(out & ~fg, 'all'), 'nothing is added to a solid rectangle');
tc.verifyGreaterThanOrEqual(nnz(out), 0.98 * nnz(fg), 'only corner pixels may be lost');
inner = imerode(fg, strel('square', 5));
tc.verifyTrue(all(out(inner)), 'the interior is untouched');
end

function testClosingJoinsFragments(tc)
cfg = makeCfg(tc, struct('fill_holes', false));
roi = true(60, 120);
near = false(60, 120); near(21:40, 21:40) = true; near(21:40, 45:64) = true;   % 4 px gap
far = false(60, 120);  far(21:40, 21:40) = true;  far(21:40, 56:75) = true;    % 15 px gap
tc.verifyEqual(components(clean(cfg, near, roi)), 1, 'a 4 px gap is closed');
tc.verifyEqual(components(clean(cfg, far, roi)), 2, 'a 15 px gap stays open');
end

function testClosingFillsSmallHolesOnly(tc)
cfg = makeCfg(tc, struct('fill_holes', false));
roi = true(100, 100);
fg = false(100, 100); fg(21:80, 21:80) = true;
small = fg; small(49:52, 49:52) = false;          % 4x4 hole
big = fg;   big(36:65, 36:65) = false;            % 30x30 hole
outSmall = clean(cfg, small, roi);
outBig = clean(cfg, big, roi);
tc.verifyTrue(all(outSmall(49:52, 49:52), 'all'), 'closing fills a 4x4 hole');
tc.verifyFalse(any(outBig(45:55, 45:55), 'all'), 'closing alone cannot fill 30x30');
end

function testFillHolesOption(tc)
roi = true(100, 100);
fg = false(100, 100); fg(21:80, 21:80) = true; fg(36:65, 36:65) = false;
on = clean(makeCfg(tc, struct('fill_holes', true)), fg, roi);
off = clean(makeCfg(tc, struct('fill_holes', false)), fg, roi);
tc.verifyTrue(all(on(36:65, 36:65), 'all'));
tc.verifyFalse(any(off(40:60, 40:60), 'all'));
end

function testMatchesReferencePipelineExactly(tc)
% Same input through the documented steps by hand: open(2), close(5),
% fill holes, AND roi.
cfg = makeCfg(tc);
rng(7);
fg = rand(120, 160) > 0.97;                       % salt noise
fg(30:60, 40:90) = true;                          % vehicle
fg(40:50, 55:70) = false;                         % hole in it
fg(80:100, 100:104) = true;                       % thin 5 px wide object
roi = false(120, 160); roi(20:110, 30:150) = true;
ref = imfill(imclose(imopen(fg, strel('disk', 2)), strel('disk', 5)), 'holes') & roi;
tc.verifyEqual(clean(cfg, fg, roi), ref);
end

function testOpeningHappensBeforeClosing(tc)
% Four 4x4 specks 2 px apart. Open first: each speck is too small for the
% disk and is removed. Close first would merge them into a 10x10 block
% that then survives the opening.
cfg = makeCfg(tc, struct('fill_holes', false));
roi = true(40, 40);
fg = false(40, 40);
for r = [11 17]
    for c = [11 17]
        fg(r:r + 3, c:c + 3) = true;
    end
end
closeFirst = imopen(imclose(fg, strel('disk', 5)), strel('disk', 2));
tc.verifyTrue(any(closeFirst(:)), 'the wrong order keeps a block');
tc.verifyFalse(any(clean(cfg, fg, roi), 'all'), 'cleanMask opens first');
end

function testOpeningByReconstructionKeepsShape(tc)
% Extension: specks are still removed, but a surviving object keeps every
% pixel, including a thin part the plain opening would trim away.
cfg = makeCfg(tc, struct('close_radius', 0, 'fill_holes', false));
tc.verifyFalse(cfg.morphology.reconstruct_open, 'off by default');
roi = true(60, 60);
fg = false(60, 60);
fg(21:40, 21:40) = true;          % vehicle body
fg(29:31, 41:52) = true;          % thin attached part (3 px, mirror / trailer bar)
fg(5, 5) = true;                  % speck
plain = clean(cfg, fg, roi);
tc.verifyFalse(any(plain(29:31, 45:52), 'all'), 'plain opening trims the thin part');
cfg.morphology.reconstruct_open = true;
rec = clean(cfg, fg, roi);
expected = fg;
expected(5, 5) = false;
tc.verifyEqual(rec, expected, 'full shape kept, speck removed');
end

function testZeroRadiusSkipsStep(tc)
roi = true(40, 40);
fg = false(40, 40); fg(20, 20) = true;
cfg = makeCfg(tc, struct('open_radius', 0, 'close_radius', 0, 'fill_holes', false));
state = initState(cfg, roi);
tc.verifyEmpty(state.se.open);
tc.verifyEmpty(state.se.close);
tc.verifyEqual(cleanMask(fg, cfg, roi, state), fg);
end

% ==================================================== ROI enforcement
function testNothingOutsideRoi(tc)
cfg = makeCfg(tc);
roi = false(80, 80); roi(:, 1:40) = true;
fg = false(80, 80); fg(21:50, 21:60) = true;      % straddles the ROI edge
out = clean(cfg, fg, roi);
tc.verifyFalse(any(out(~roi)));
tc.verifyTrue(all(out(25:45, 25:40), 'all'), 'the part inside is kept up to the edge');
end

function testObjectTouchingRoiEdgeIsNotEroded(tc)
% Cleaning runs on the full frame and the ROI is applied last, so an
% object that ends exactly at the ROI edge keeps its edge column.
cfg = makeCfg(tc);
roi = false(60, 60); roi(:, 1:30) = true;
fg = false(60, 60); fg(21:40, 11:30) = true;
out = clean(cfg, fg, roi);
tc.verifyTrue(all(out(23:38, 30)));
end

function testClosingBridgeOutsideRoiIsRemoved(tc)
% Two objects inside the ROI either side of a 4 px excluded strip: closing
% bridges them, but the bridge lies outside the ROI and is cut.
cfg = makeCfg(tc, struct('fill_holes', false));
roi = true(60, 80); roi(:, 39:42) = false;
fg = false(60, 80); fg(21:40, 19:38) = true; fg(21:40, 43:62) = true;
out = clean(cfg, fg, roi);
tc.verifyFalse(any(out(:, 39:42), 'all'));
tc.verifyEqual(components(out), 2);
end

% ====================================================== edge cases
function testEmptyMaskAndOutputType(tc)
cfg = makeCfg(tc);
roi = true(30, 50);
out = clean(cfg, false(30, 50), roi);
tc.verifyClass(out, 'logical');
tc.verifySize(out, [30 50]);
tc.verifyFalse(any(out(:)));

full = clean(cfg, true(30, 50), roi);
tc.verifyTrue(all(full(:)), 'a full mask stays full');
end

function testInvalidInputsAreRejected(tc)
cfg = makeCfg(tc);
roi = true(20, 20);
state = initState(cfg, roi);
fg = false(20, 20);
tc.verifyError(@() cleanMask(double(fg), cfg, roi, state), 'traffic:mask:badInput');
tc.verifyError(@() cleanMask(false(0, 0), cfg, roi, state), 'traffic:mask:badInput');
tc.verifyError(@() cleanMask(fg, cfg, true(10, 20), state), 'traffic:mask:badInput');
tc.verifyError(@() cleanMask(fg, cfg, double(roi), state), 'traffic:mask:badInput');
tc.verifyError(@() cleanMask(fg, cfg, roi, struct()), 'traffic:mask:badState');
tc.verifyError(@() cleanMask(fg, cfg, roi, struct('se', struct('bgDilate', 1))), 'traffic:mask:badState');
end
