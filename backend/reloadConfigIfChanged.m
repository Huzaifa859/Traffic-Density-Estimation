function [newCfg, changed, watch] = reloadConfigIfChanged(cfg, cfgPath, watch, tNow)
%RELOADCONFIGIFCHANGED Hot reload check for config.json (docs/SPEC.md 4.1, 5.1).
%   [newCfg, changed, watch] = reloadConfigIfChanged(cfg, cfgPath, watch, tNow)
%   looks at cfgPath at most once per second (tNow in seconds). When its
%   content differs from the last applied content it is loaded and
%   validated with loadConfig and compared with cfg, section by section.
%
%   Pass watch = [] on the first call: the current file content is taken
%   as already applied and nothing changes.
%
%   newCfg   the new config when changed.any, otherwise cfg. run.id is kept
%            from cfg: it identifies this backend run and does not change.
%   changed  fields:
%     any                any setting differs
%     needsReopen        source changed: reopen the source and re-bootstrap
%     needsRebootstrap   source, roi, proc, preprocess or calibration changed:
%                        rebuild the ROI mask, background and state (SPEC 4.1)
%     needsStateRebuild  morphology, perspective, zones or counting changed:
%                        rebuild the structuring elements / perspective
%                        weights / zone masks / tracker
%     error              message when the new content was rejected, else ''
%   Every other section (thresholds, background rates, foreground, blobs,
%   density, output) applies immediately through newCfg.
%
%   Invalid content is not applied: the backend keeps running on cfg and
%   watch.message holds "Config change not applied: ..." for status.json
%   until the file changes again (or is reverted to the applied content).
%   Content that fails to parse may be a file caught mid-write, so it is
%   retried once on the next check before being reported.
%
%   Change detection compares file content rather than the modification
%   time, so two edits within the same second are not missed.

% SPEC 4.1: "checks the file modification time about once per second".
CHECK_INTERVAL_S = 1;
TRANSIENT_IDS = {'traffic:config:badJson', 'traffic:config:empty', ...
    'traffic:config:readFailed', 'traffic:config:notFound'};

newCfg = cfg;
changed = struct('any', false, 'needsReopen', false, 'needsRebootstrap', false, ...
    'needsStateRebuild', false, 'error', '');

if isempty(watch)
    watch = struct('lastCheckT', tNow, 'appliedText', readText(cfgPath), ...
        'pendingText', '', 'rejectedText', '', 'message', '');
    return
end
if tNow - watch.lastCheckT < CHECK_INTERVAL_S
    return
end
watch.lastCheckT = tNow;

txt = readText(cfgPath);
if isempty(txt) && ~isfile(cfgPath)
    return                      % file is being replaced right now
end
if strcmp(txt, watch.appliedText)
    watch.pendingText = '';     % reverted to what is running: clear any notice
    watch.rejectedText = '';
    watch.message = '';
    return
end
if strcmp(txt, watch.rejectedText)
    return                      % already reported, unchanged since
end

try
    candidate = loadConfig(cfgPath);
catch e
    if any(strcmp(e.identifier, TRANSIENT_IDS)) && ~strcmp(txt, watch.pendingText)
        watch.pendingText = txt;    % maybe caught mid-write: retry next check
        return
    end
    watch.pendingText = '';
    watch.rejectedText = txt;
    watch.message = ['Config change not applied: ' e.message];
    changed.error = e.message;
    return
end

candidate.run = cfg.run;
changed.needsReopen = ~isequal(candidate.source, cfg.source);
changed.needsRebootstrap = changed.needsReopen || ~isequal(candidate.roi, cfg.roi) ...
    || ~isequal(candidate.proc, cfg.proc) || ~isequal(candidate.preprocess, cfg.preprocess) ...
    || ~isequal(candidate.calibration, cfg.calibration);   % it changes the road mask
changed.needsStateRebuild = ~isequal(candidate.morphology, cfg.morphology) ...
    || ~isequal(candidate.perspective, cfg.perspective) ...
    || ~isequal(candidate.zones, cfg.zones) ...
    || ~isequal(candidate.counting, cfg.counting);
changed.any = ~isequal(candidate, cfg);

watch.appliedText = txt;
watch.pendingText = '';
watch.rejectedText = '';
watch.message = '';
newCfg = candidate;
end

function txt = readText(path)
try
    txt = fileread(path);
catch
    txt = '';
end
end
