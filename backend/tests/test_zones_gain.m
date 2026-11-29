function tests = test_zones_gain
%TEST_ZONES_GAIN Per-zone results (zones) and brightness compensation (preprocess.gain_compensation).
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_zones_gain.m'))"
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

function cfg = makeCfg(tc, s)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, jsonencode(s)); fclose(fid);
cfg = loadConfig(p);
end

function cfg = plainCfg(tc, extra)
% Gray processing without filters so expected values are easy to compute.
s = struct('proc', struct('width', 160, 'frame_step', 1), ...
    'preprocess', struct('median_k', 1, 'contrast', 'none'), ...
    'density', struct('low_max', 10, 'high_min', 20, 'smooth_window_s', 1e-6, 'min_dwell_s', 0, 'hysteresis', 0), ...
    'blobs', struct('min_area_frac', 0.001));
names = fieldnames(extra);
for i = 1:numel(names)
    s.(names{i}) = extra.(names{i});
end
cfg = makeCfg(tc, s);
end

function [bg, road] = flatScene()
road = repmat(uint8(100), 120, 160);
bg = struct('gray', single(road), 'rgb', single(repmat(road, 1, 1, 3)), 'builtAt', 0);
end

function z = halves(enabled)
z = struct('enabled', enabled, 'divider_x', [0.5 0.5], 'divider_y', [0 1]);
end

% ------------------------------------------------------------------ zones
function testZoneMasksSplitAlongTheDivider(tc)
z = halves(true);
z.names = {'Towards city'; 'Away'};
cfg = plainCfg(tc, struct('zones', z));
roi = true(120, 160);
m = zoneMasks(cfg, roi);
tc.verifyEqual(numel(m), 2);
tc.verifyTrue(all(m{1}(:, 1:79), 'all'), 'first zone is the left side');
tc.verifyTrue(all(m{2}(:, 82:end), 'all'));
tc.verifyFalse(any(m{1} & m{2}, 'all'));
tc.verifyEqual(nnz(m{1}) + nnz(m{2}), nnz(roi));
tc.verifyEqual(cfg.zones.names{1}, 'Towards city');
tc.verifyEmpty(zoneMasks(plainCfg(tc, struct()), roi), 'zones are off by default');
end

function testEachZoneGetsItsOwnOccupancyAndLabel(tc)
cfg = plainCfg(tc, struct('zones', halves(true)));
roi = true(120, 160);
[bg, road] = flatScene();
frame = road;
frame(20:80, 20:60) = 220;              % a big vehicle in the left half only
[~, state, r] = processFrame(cat(3, frame, frame, frame), bg, roi, initState(cfg, roi), cfg, 0);
tc.verifyEqual({r.zones.name}, {'Left side', 'Right side'});
tc.verifyGreaterThan(r.zones(1).occupancy_raw, 20);
tc.verifyEqual(r.zones(2).occupancy_raw, 0);
tc.verifyEqual(r.zones(1).label, 'HIGH');
tc.verifyEqual(r.zones(2).label, 'LOW');
tc.verifyEqual(r.occ, (r.zones(1).occupancy_raw + r.zones(2).occupancy_raw) / 2, 'AbsTol', 0.02, ...
    'equal halves: the whole road is their mean');
tc.verifyEqual(numel(state.zones), 2);
end

function testStatusListsTheZones(tc)
d = tempname(tc.TestData.tmp);
mkdir(d);
cfg = plainCfg(tc, struct('zones', halves(true)));
roi = true(120, 160);
[bg, road] = flatScene();
[~, state, r] = processFrame(cat(3, road, road, road), bg, roi, initState(cfg, roi), cfg, 0);
writeOutputs(d, r, bg, roi, struct('runId', 'z', 'frameIdx', 1, 'fps', 1, 'tNow', 0), state, cfg);
s = jsondecode(fileread(fullfile(d, 'status.json')));
tc.verifyEqual(numel(s.zones), 2);
tc.verifyEqual(s.zones(2).name, 'Right side');
end

function testZoneConfigValidation(tc)
z = struct('names', {{'only one'}});
tc.verifyError(@() makeCfg(tc, struct('zones', z)), 'traffic:config:badValue');
tc.verifyError(@() makeCfg(tc, struct('zones', struct('divider_x', [0.5 0.5], 'divider_y', [0.5 0.5]))), ...
    'traffic:config:badValue');
tc.verifyError(@() makeCfg(tc, struct('zones', struct('divider_x', [0.5 1.5]))), 'traffic:config:outOfRange');
end

function testZoneChangeRebuildsState(tc)
p = [tempname(tc.TestData.tmp) '.json'];
fid = fopen(p, 'w'); fwrite(fid, '{}'); fclose(fid);
cfg = loadConfig(p);
[~, ~, w] = reloadConfigIfChanged(cfg, p, [], 0);
pause(1.1);
fid = fopen(p, 'w'); fwrite(fid, '{"zones":{"enabled":true}}'); fclose(fid);
[~, changed] = reloadConfigIfChanged(cfg, p, w, 5);
tc.verifyTrue(changed.needsStateRebuild);
tc.verifyFalse(changed.needsRebootstrap);
end

% ------------------------------------------------------------------- gain
function testGainCompensationCancelsAnExposureChange(tc)
roi = true(120, 160);
[bg, road] = flatScene();
dark = uint8(double(road) * 0.7);       % the whole frame 30% darker (auto exposure)
dark(30:60, 30:70) = 230;               % and one real vehicle
% Fixed threshold (no Otsu): a 30-level shift then exceeds the 25-level floor
% everywhere, as with a strong exposure jump.
fixed = struct('use_otsu', false, 'shadow_suppression', false);
off = plainCfg(tc, struct('foreground', fixed));
on = plainCfg(tc, struct('foreground', fixed, ...
    'preprocess', struct('median_k', 1, 'contrast', 'none', 'gain_compensation', true)));
[~, ~, rOff] = processFrame(cat(3, dark, dark, dark), bg, roi, initState(off, roi), off, 0);
[~, ~, rOn] = processFrame(cat(3, dark, dark, dark), bg, roi, initState(on, roi), on, 0);
tc.verifyGreaterThan(rOff.occ, 90, 'without it the whole road looks like traffic');
tc.verifyEqual(rOn.gain, 100 / 70, 'AbsTol', 0.02);
tc.verifyLessThan(rOn.occ, 10, 'with it only the vehicle remains');
tc.verifyGreaterThan(rOn.occ, 5);
tc.verifyEqual(rOff.gain, 1);
end

function testGainIsNotEstimatedFromTraffic(tc)
% Previous frame: the whole road covered, so the gain stays 1.
roi = true(120, 160);
[bg, road] = flatScene();
cfg = plainCfg(tc, struct('preprocess', struct('median_k', 1, 'contrast', 'none', 'gain_compensation', true)));
[~, ~, gain] = compensateGain(uint8(double(road) * 0.7), repmat(road, 1, 1, 3), bg, roi, true(120, 160), cfg);
tc.verifyEqual(gain, 1);
end
