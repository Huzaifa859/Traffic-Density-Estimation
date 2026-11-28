function results = runAllTests(testFolder)
%RUNALLTESTS Run every backend test file and fail if any test fails (docs/SPEC.md M2).
%   runAllTests() runs all test_*.m files in backend/tests, prints a
%   per-file summary and the details of any failure, and raises an error if
%   anything failed or did not complete, so that
%     matlab -batch "addpath('backend/tests'); runAllTests"
%   exits with a non-zero code on failure and 0 when everything passes.
%
%   results = runAllTests() also returns the matlab.unittest results.
%   runAllTests(testFolder) runs the tests in another folder.
%
%   SPEC section 10 unit tests and where they are:
%     occupancy within 1% for rectangles of known area
%         test_occupancy/testRectanglesThroughPipelineWithinOnePercent
%     hysteresis and dwell behave as specified
%         test_classify (hysteresis, dwell and first-label tests)
%     background stops absorbing a stationary rectangle above slow_above_occ
%         test_bg/testStationaryVehicleAbsorbedSlowerInJam

import matlab.unittest.TestRunner
import matlab.unittest.TestSuite

testsDir = fileparts(mfilename('fullpath'));
if nargin < 1
    testFolder = testsDir;
end
addpath(fileparts(testsDir));   % backend/

suite = TestSuite.fromFolder(testFolder);
if isempty(suite)
    error('traffic:tests:none', 'No tests found in %s.', testFolder);
end
% TestSuite.fromFolder silently skips a test file that does not parse, so
% check that every test_*.m file contributed at least one test.
files = dir(fullfile(testFolder, 'test_*.m'));
expected = erase(string({files.name}), '.m');
found = unique(extractBefore(string({suite.Name}), '/'));
missing = setdiff(expected, found);
if ~isempty(missing)
    for m = missing
        try
            checkcode(fullfile(testFolder, m + ".m"));      % prints the syntax problem
        catch
        end
    end
    error('traffic:tests:unloadable', ...
        'These test files produced no tests (syntax error?): %s', strjoin(missing, ', '));
end
runner = TestRunner.withTextOutput('OutputDetail', matlab.unittest.Verbosity.Terse);
t = tic;
results = runner.run(suite);
elapsed = toc(t);

% per-file summary
files = arrayfun(@(r) extractBefore(string(r.Name), '/'), results);
[names, ~, idx] = unique(files);
fprintf('\n%-24s %7s %7s %11s %9s\n', 'Test file', 'Passed', 'Failed', 'Incomplete', 'Time (s)');
for k = 1:numel(names)
    r = results(idx == k);
    fprintf('%-24s %7d %7d %11d %9.1f\n', names(k), nnz([r.Passed]), nnz([r.Failed]), ...
        nnz([r.Incomplete]), sum([r.Duration]));
end
nFailed = nnz([results.Failed]);
nIncomplete = nnz([results.Incomplete]);
fprintf('%-24s %7d %7d %11d %9.1f\n', 'TOTAL', nnz([results.Passed]), nFailed, nIncomplete, elapsed);

if nFailed + nIncomplete > 0
    bad = results([results.Failed] | [results.Incomplete]);
    fprintf('\nNot passed:\n');
    fprintf('  %s\n', bad.Name);
    error('traffic:tests:failed', '%d test(s) failed and %d did not complete.', nFailed, nIncomplete);
end
fprintf('\nAll %d tests passed.\n', numel(results));
if nargout == 0
    clear results   % do not print the results array when called as a command
end
end
