function mode = occupancyMode(cfg)
%OCCUPANCYMODE Which per-pixel weights the occupancy uses for this config.
%   'ground' with calibration.enabled (road area in m^2, extension),
%   'linear' with perspective.enabled (SPEC 5 row weights), else 'none'.
%   Calibration wins: it measures what the linear weights approximate.
if isfield(cfg, 'calibration') && cfg.calibration.enabled
    mode = 'ground';
elseif cfg.perspective.enabled
    mode = 'linear';
else
    mode = 'none';
end
end
