function atomicMove(tmpPath, finalPath)
%ATOMICMOVE Replace finalPath with tmpPath, retrying while a reader holds it.
%   atomicMove(tmpPath, finalPath) renames tmpPath over finalPath
%   (docs/SPEC.md 4.4 and 9). On Windows the rename fails while another
%   process (Streamlit) has the file open, so it is retried a few times
%   before giving up with error traffic:io:moveFailed.
%
%   When MATLAB's bundled Java runtime is available it uses
%   java.nio.file.Files.move with REPLACE_EXISTING and ATOMIC_MOVE, which
%   is about 2.5 ms per file against about 6 ms for movefile(..., 'f')
%   (five files are replaced per frame). Without Java (matlab -nojvm) it
%   falls back to movefile.

% Retry policy for a file briefly held open by a reader (SPEC 4.4 uses the
% same numbers on the Python side). Not a tunable.
MAX_TRIES = 5;
RETRY_PAUSE_S = 0.005;

useJava = usejava('jvm');
msg = '';
for k = 1:MAX_TRIES
    if useJava
        try
            java.nio.file.Files.move(java.io.File(tmpPath).toPath(), ...
                java.io.File(finalPath).toPath(), moveOptions());
            return
        catch e
            msg = e.message;
        end
    else
        [ok, msg] = movefile(tmpPath, finalPath, 'f');
        if ok
            return
        end
    end
    pause(RETRY_PAUSE_S);
end
error('traffic:io:moveFailed', 'Could not replace %s after %d tries: %s', finalPath, MAX_TRIES, msg);
end

function opts = moveOptions()
persistent cached
if isempty(cached)
    cached = javaArray('java.nio.file.CopyOption', 2);
    cached(1) = java.nio.file.StandardCopyOption.REPLACE_EXISTING;
    cached(2) = java.nio.file.StandardCopyOption.ATOMIC_MOVE;
end
opts = cached;
end
