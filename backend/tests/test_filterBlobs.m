function tests = test_filterBlobs
%TEST_FILTERBLOBS Tests for filterBlobs (connected components and area filter).
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_filterBlobs.m'))"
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

function cfg = makeCfg(tc, blobs)
s = struct();
if nargin > 1
    s.blobs = blobs;
end
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

% ======================================================= properties
function testCountBoxesAreasCentroids(tc)
cfg = makeCfg(tc, struct('min_area_frac', 0));
roi = true(100, 150);
fg = false(100, 150);
fg(11:20, 31:50) = true;      % A: 10 rows x 20 cols
fg(51:80, 11:25) = true;      % B: 30 x 15
fg(61:65, 101:140) = true;    % C: 5 x 40
[out, b] = filterBlobs(fg, roi, cfg);
tc.verifyEqual(b.count, 3);
tc.verifyEqual(out, fg, 'nothing removed with min_area_frac 0');

% bwconncomp labels in column-major order of first pixel: B (col 11), A (col 31), C (col 101)
tc.verifyEqual(b.area, [450; 200; 200]);
tc.verifyEqual(b.bbox, [10.5 50.5 15 30; 30.5 10.5 20 10; 100.5 60.5 40 5]);
tc.verifyEqual(b.centroid, [18 65.5; 40.5 15.5; 120.5 63], 'AbsTol', 1e-12);
tc.verifyClass(b.bbox, 'double');
tc.verifySize(b.area, [3 1]);
end

function testIrregularShapeCentroidAndArea(tc)
% L shape: 10x10 square plus 10x5 bar under its left half.
cfg = makeCfg(tc, struct('min_area_frac', 0));
fg = false(40, 40);
fg(11:20, 11:20) = true;
fg(21:30, 11:15) = true;
[~, b] = filterBlobs(fg, true(40, 40), cfg);
[r, c] = find(fg);
tc.verifyEqual(b.area, 150);
tc.verifyEqual(b.centroid, [mean(c) mean(r)], 'AbsTol', 1e-12);
tc.verifyEqual(b.bbox, [10.5 10.5 10 20]);
end

function testConnectivitySetting(tc)
fg = false(20, 20);
fg(5:9, 5:9) = true;
fg(10:14, 10:14) = true;      % touches the first block only at a corner
roi = true(20, 20);
[~, b8] = filterBlobs(fg, roi, makeCfg(tc, struct('min_area_frac', 0, 'connectivity', 8)));
[~, b4] = filterBlobs(fg, roi, makeCfg(tc, struct('min_area_frac', 0, 'connectivity', 4)));
tc.verifyEqual(b8.count, 1);
tc.verifyEqual(b4.count, 2);
end

% ======================================================= area filter
function testMinAreaScalesWithRoiAndKeepsBoundary(tc)
% ROI of 10000 px and default min_area_frac 0.002 -> minimum 20 px.
cfg = makeCfg(tc);
roi = true(100, 100);
fg = false(100, 100);
fg(10, 10:28) = true;          % 19 px: removed
fg(30:33, 30:34) = true;       % 20 px: kept (not smaller than the limit)
fg(60:69, 60:69) = true;       % 100 px: kept
[out, b] = filterBlobs(fg, roi, cfg);
tc.verifyEqual(b.minArea, 20, 'AbsTol', 1e-9);
tc.verifyEqual(b.count, 2);
tc.verifyEqual(sort(b.area), [20; 100]);
tc.verifyFalse(any(out(10, 10:28)));
tc.verifyTrue(all(out(30:33, 30:34), 'all'));

% same blobs, smaller ROI (2500 px) -> limit 5 px, so the 19 px line stays
roi = false(100, 100); roi(1:50, 1:50) = true;
[~, b] = filterBlobs(fg, roi, cfg);
tc.verifyEqual(b.minArea, 5, 'AbsTol', 1e-9);
tc.verifyEqual(b.count, 3);
end

function testAllComponentsRemoved(tc)
cfg = makeCfg(tc, struct('min_area_frac', 0.5));
fg = false(50, 50); fg(10:20, 10:20) = true;
[out, b] = filterBlobs(fg, true(50, 50), cfg);
tc.verifyFalse(any(out(:)));
tc.verifyEqual(b.count, 0);
tc.verifySize(b.bbox, [0 4]);
tc.verifySize(b.area, [0 1]);
tc.verifySize(b.centroid, [0 2]);
end

function testEmptyMask(tc)
cfg = makeCfg(tc);
[out, b] = filterBlobs(false(30, 40), true(30, 40), cfg);
tc.verifyClass(out, 'logical');
tc.verifySize(out, [30 40]);
tc.verifyFalse(any(out(:)));
tc.verifyEqual(b.count, 0);
tc.verifySize(b.bbox, [0 4]);
tc.verifySize(b.area, [0 1]);
tc.verifySize(b.centroid, [0 2]);
end

% ===================================================== invalid input
function testInvalidInputsAreRejected(tc)
cfg = makeCfg(tc);
fg = false(20, 20);
roi = true(20, 20);
id = 'traffic:blobs:badInput';
tc.verifyError(@() filterBlobs(double(fg), roi, cfg), id);
tc.verifyError(@() filterBlobs(false(0, 0), roi, cfg), id);
tc.verifyError(@() filterBlobs(fg, true(20, 10), cfg), id);
tc.verifyError(@() filterBlobs(fg, double(roi), cfg), id);
tc.verifyError(@() filterBlobs(fg, false(20, 20), cfg), id);
tc.verifyError(@() filterBlobs(false(20, 20, 2), roi, cfg), id);
end
