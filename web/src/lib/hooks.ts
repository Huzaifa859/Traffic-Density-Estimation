import { useCallback, useEffect, useRef, useState } from "react";
import { toast } from "sonner";

/**
 * URL of the newest frame that has finished loading. A new version is
 * preloaded off-screen and only then swapped in, so the picture never
 * flashes empty between updates.
 */
export function useFrame(name: string, version: number | undefined): string | null {
  const [src, setSrc] = useState<string | null>(null);
  const loading = useRef<number | null>(null);
  useEffect(() => {
    if (version == null || loading.current === version) return;
    loading.current = version;
    const url = `/api/frames/${name}?v=${version}`;
    const img = new Image();
    img.onload = () => { if (loading.current === version) setSrc(url); };
    img.src = url;
  }, [name, version]);
  return version == null ? null : src;
}

/** Run an async action with a busy flag and an error toast. */
export function useAction() {
  const [busy, setBusy] = useState<string | null>(null);
  const run = useCallback(async <T,>(key: string, fn: () => Promise<T>, success?: string): Promise<T | undefined> => {
    setBusy(key);
    try {
      const r = await fn();
      if (success) toast.success(success);
      return r;
    } catch (e) {
      toast.error((e as Error).message);
      return undefined;
    } finally {
      setBusy(null);
    }
  }, []);
  return { busy, run };
}
