function runAblation(videoPath, cfgPath, outDir)
%RUNABLATION Offline evaluation of one clip with each pipeline stage switched off (docs/SPEC.md 10).
%   runAblation(videoPath, cfgPath, outDir) runs evaluateOffline on the
%   video once per variant below, starting from the settings in cfgPath.
%   Each variant gets a folder outDir/<name>/ with the config.json it used
%   and its eval.csv (t_s,occupancy_smooth,label, one row per second).
%
%   Variants (the SPEC 10 ablation table):
%     full             the settings as given
%     no_contrast      preprocess.contrast = 'none'
%     no_shadow        foreground.shadow_suppression = false
%     fixed_background background.alpha = alpha_slow = alpha_fg = 0: the
%                      bootstrap median is never updated (the automatic
%                      rebuild after a lighting jump still applies)
%     no_smoothing     density.smooth_window_s = 0.001 s: occS is the
%                      current frame's occupancy (hysteresis and the
%                      minimum time between label changes stay)
%
%   outDir/progress.json ({"done":k,"total":n,"current":"name"}) is
%   rewritten before each variant and when all are done, and
%   outDir/ablation.json lists the variants with a description. Both are
%   written atomically. The accuracy table itself is computed by the
%   Evaluation page from the eval.csv files and ground-truth labels.

variants = { ...
    'full',             'All stages as configured'; ...
    'no_contrast',      'No contrast enhancement'; ...
    'no_shadow',        'No shadow suppression'; ...
    'fixed_background', 'Fixed median background (no adaptive update)'; ...
    'no_smoothing',     'No temporal smoothing of occupancy'};
n = size(variants, 1);

base = loadConfig(cfgPath);
if ~isfolder(outDir)
    mkdir(outDir);
end
list = struct('name', variants(:, 1), 'description', variants(:, 2));
writeJson(fullfile(outDir, 'ablation.json'), struct('video', char(videoPath), 'variants', list));

for k = 1:n
    name = variants{k, 1};
    writeJson(fullfile(outDir, 'progress.json'), struct('done', k - 1, 'total', n, 'current', name));
    cfg = variantConfig(base, name);
    vdir = fullfile(outDir, name);
    if ~isfolder(vdir)
        mkdir(vdir);
    end
    p = fullfile(vdir, 'config.json');
    writeJson(p, cfg);
    evaluateOffline(videoPath, p, fullfile(vdir, 'eval.csv'));
end
writeJson(fullfile(outDir, 'progress.json'), struct('done', n, 'total', n, 'current', ''));
end

% -------------------------------------------------------------------------
function cfg = variantConfig(cfg, name)
switch name
    case 'full'
    case 'no_contrast'
        cfg.preprocess.contrast = 'none';
    case 'no_shadow'
        cfg.foreground.shadow_suppression = false;
    case 'fixed_background'
        cfg.background.alpha = 0;
        cfg.background.alpha_slow = 0;
        cfg.background.alpha_fg = 0;
    case 'no_smoothing'
        cfg.density.smooth_window_s = 0.001;
    otherwise
        error('traffic:ablation:badVariant', 'Unknown ablation variant "%s".', name);
end
end

function writeJson(path, value)
tmp = [path '.tmp'];
fid = fopen(tmp, 'w');
if fid < 0
    error('traffic:io:writeFailed', 'Could not write %s.', tmp);
end
fwrite(fid, jsonencode(value), 'char');
fclose(fid);
atomicMove(tmp, path);
end
