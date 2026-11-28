function tests = test_reload
%TEST_RELOAD Tests for reloadConfigIfChanged (hot reload decisions, SPEC 4.1).
%   The end-to-end check (edit config.json while trafficBackend runs in
%   another process) is part of the M3 acceptance run; MATLAB cannot edit
%   the file from inside a running single-threaded loop in a unit test.
%
%   Run from the repository root:
%     matlab -batch "addpath('backend'); assertSuccess(runtests('backend/tests/test_reload.m'))"
tests = functiontests(localfunctions);
end

function setup(tc)
addpath(fileparts(fileparts(mfilename('fullpath'))));
tc.TestData.dir = tempname;
mkdir(tc.TestData.dir);
tc.TestData.path = fullfile(tc.TestData.dir, 'config.json');
writeJson(tc, struct('run', struct('id', 'run_a')));
tc.TestData.cfg = loadConfig(tc.TestData.path);
[~, ~, tc.TestData.watch] = reloadConfigIfChanged(tc.TestData.cfg, tc.TestData.path, [], 0);
end

function teardown(tc)
if isfolder(tc.TestData.dir)
    rmdir(tc.TestData.dir, 's');
end
end

% ---------------------------------------------------------------- helpers
function writeJson(tc, s)
writeText(tc, jsonencode(s));
end

function writeText(tc, txt)
fid = fopen(tc.TestData.path, 'w');
fwrite(fid, txt);
fclose(fid);
end

function [newCfg, changed, watch] = check(tc, t)
[newCfg, changed, watch] = reloadConfigIfChanged(tc.TestData.cfg, tc.TestData.path, tc.TestData.watch, t);
end

% ================================================================ basics
function testFirstCallTakesFileAsApplied(tc)
[newCfg, changed] = check(tc, 5);
tc.verifyFalse(changed.any);
tc.verifyEqual(newCfg, tc.TestData.cfg);
end

function testCheckedAtMostOncePerSecond(tc)
writeJson(tc, struct('density', struct('low_max', 10), 'run', struct('id', 'run_a')));
[~, changed] = check(tc, 0.9);
tc.verifyFalse(changed.any, 'not checked 0.9 s after the last check');
[~, changed] = check(tc, 1.0);
tc.verifyTrue(changed.any, 'checked once 1 s has passed');
end

function testWhitespaceOnlyEditChangesNothing(tc)
writeText(tc, sprintf('{\n  "run": {"id": "run_a"}\n}\n'));
[newCfg, changed, watch] = check(tc, 2);
tc.verifyFalse(changed.any);
tc.verifyEqual(newCfg, tc.TestData.cfg);
tc.verifyEmpty(watch.message);
end

% ======================================================= classification
function testThresholdChangeAppliesImmediately(tc)
writeJson(tc, struct('density', struct('low_max', 8, 'high_min', 20), 'run', struct('id', 'run_a')));
[newCfg, changed] = check(tc, 2);
tc.verifyTrue(changed.any);
tc.verifyFalse(changed.needsRebootstrap);
tc.verifyFalse(changed.needsReopen);
tc.verifyFalse(changed.needsStateRebuild);
tc.verifyEqual([newCfg.density.low_max newCfg.density.high_min], [8 20]);
end

function testOtherImmediateSections(tc)
edits = {
    struct('background', struct('alpha', 0.02))
    struct('foreground', struct('thresh_floor', 30))
    struct('blobs', struct('min_area_frac', 0.01))
    struct('output', struct('jpeg_quality', 70))
    };
for i = 1:numel(edits)
    s = edits{i};
    s.run = struct('id', 'run_a');
    writeJson(tc, s);
    [~, changed] = check(tc, 2);
    tc.verifyTrue(changed.any, sprintf('edit %d', i));
    tc.verifyFalse(changed.needsRebootstrap, sprintf('edit %d applies without re-bootstrap', i));
    tc.verifyFalse(changed.needsStateRebuild, sprintf('edit %d', i));
end
end

function testRebootstrapSections(tc)
edits = {
    struct('roi', struct('x', [0 1 1 0], 'y', [0.3 0.3 1 1]))
    struct('proc', struct('width', 480))
    struct('preprocess', struct('contrast', 'none'))
    };
for i = 1:numel(edits)
    s = edits{i};
    s.run = struct('id', 'run_a');
    writeJson(tc, s);
    [~, changed] = check(tc, 2);
    tc.verifyTrue(changed.needsRebootstrap, sprintf('edit %d', i));
    tc.verifyFalse(changed.needsReopen, sprintf('edit %d keeps the source open', i));
end
end

function testSourceChangeReopens(tc)
writeJson(tc, struct('source', struct('path', 'data/videos/other.mp4'), 'run', struct('id', 'run_a')));
[newCfg, changed] = check(tc, 2);
tc.verifyTrue(changed.needsReopen);
tc.verifyTrue(changed.needsRebootstrap);
tc.verifyEqual(newCfg.source.path, 'data/videos/other.mp4');
end

function testMorphologyAndPerspectiveRebuildState(tc)
for s = {struct('morphology', struct('close_radius', 7)), ...
        struct('perspective', struct('enabled', true))}
    e = s{1};
    e.run = struct('id', 'run_a');
    writeJson(tc, e);
    [~, changed] = check(tc, 2);
    tc.verifyTrue(changed.needsStateRebuild);
    tc.verifyFalse(changed.needsRebootstrap);
end
end

function testRunIdIsKept(tc)
writeJson(tc, struct('run', struct('id', 'run_b')));
[newCfg, changed] = check(tc, 2);
tc.verifyFalse(changed.any, 'a run id change alone changes nothing');
tc.verifyEqual(newCfg.run.id, 'run_a');

writeJson(tc, struct('density', struct('low_max', 9), 'run', struct('id', 'run_b')));
[newCfg, ~] = check(tc, 4);
tc.verifyEqual(newCfg.run.id, 'run_a');
end

% ====================================================== invalid content
function testInvalidEditIsRejectedAndReported(tc)
writeJson(tc, struct('density', struct('low_max', 40, 'high_min', 30), 'run', struct('id', 'run_a')));
[newCfg, changed, watch] = check(tc, 2);
tc.verifyFalse(changed.any);
tc.verifyEqual(newCfg, tc.TestData.cfg, 'keeps running on the last good config');
tc.verifySubstring(changed.error, 'density.low_max');
tc.verifySubstring(watch.message, 'Config change not applied');

% unchanged bad file: not reported again, message stays
tc.TestData.watch = watch;
[~, changed, watch] = check(tc, 4);
tc.verifyEmpty(changed.error);
tc.verifyNotEmpty(watch.message);

% fixed file: applied, message cleared
tc.TestData.watch = watch;
writeJson(tc, struct('density', struct('low_max', 12), 'run', struct('id', 'run_a')));
[newCfg, changed, watch] = check(tc, 6);
tc.verifyTrue(changed.any);
tc.verifyEqual(newCfg.density.low_max, 12);
tc.verifyEmpty(watch.message);
end

function testRevertClearsMessage(tc)
original = fileread(tc.TestData.path);
writeJson(tc, struct('proc', struct('width', -5)));
[~, ~, watch] = check(tc, 2);
tc.verifyNotEmpty(watch.message);
tc.TestData.watch = watch;
writeText(tc, original);
[~, changed, watch] = check(tc, 4);
tc.verifyFalse(changed.any);
tc.verifyEmpty(watch.message);
end

function testHalfWrittenFileIsRetriedOnce(tc)
writeText(tc, '{"density": {"low_max": 1');            % truncated JSON
[~, changed, watch] = check(tc, 2);
tc.verifyEmpty(changed.error, 'first sight: assume mid-write, no report');
tc.verifyEmpty(watch.message);

tc.TestData.watch = watch;
[~, changed, watch] = check(tc, 3);                     % still broken a second later
tc.verifyNotEmpty(changed.error);
tc.verifySubstring(watch.message, 'not valid JSON');

tc.TestData.watch = watch;                              % then completed
writeJson(tc, struct('density', struct('low_max', 11), 'run', struct('id', 'run_a')));
[newCfg, changed] = check(tc, 4);
tc.verifyTrue(changed.any);
tc.verifyEqual(newCfg.density.low_max, 11);
end

function testMissingFileIsIgnored(tc)
delete(tc.TestData.path);
[newCfg, changed, watch] = check(tc, 2);
tc.verifyFalse(changed.any);
tc.verifyEmpty(changed.error);
tc.verifyEmpty(watch.message);
tc.verifyEqual(newCfg, tc.TestData.cfg);
end
