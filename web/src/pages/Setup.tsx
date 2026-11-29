import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AnimatePresence, motion } from "motion/react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Camera, Check, Clapperboard, FolderOpen, Link2, Loader2, Map as MapIcon, Radio, RotateCcw, Ruler, Save, SlidersHorizontal, Undo, Video as VideoIcon } from "lucide-react";
import { toast } from "sonner";
import { api } from "@/lib/api";
import { useLive } from "@/lib/live";
import { fmtTime, fileName } from "@/lib/format";
import { cn } from "@/lib/utils";
import type { Config, Schema, Video } from "@/lib/types";
import { Button } from "@/components/ui/button";
import { Badge, Card, CardBody, CardHeader, FieldLabel, Input, Reveal, Skeleton } from "@/components/ui/primitives";
import { Accordion, AccordionItem, Select, Switch } from "@/components/ui/controls";
import { Banner, EmptyState } from "@/components/ui/status";
import { RoiEditor, type Pt } from "@/components/RoiEditor";
import { ParamField } from "@/components/ParamField";
import { CalibrationEditor, TopDownView, useImageAspect, useRoadGeometry, type Calibration } from "@/components/CalibrationEditor";
import { calibrationProblem, type P2 } from "@/lib/homography";

interface ConfigResponse { config: Config; problems: string[]; kind: string; saved: boolean }

const clone = <T,>(v: T): T => JSON.parse(JSON.stringify(v));
const toPts = (c: Config): Pt[] => c.roi.x.map((x, i) => [x, c.roi.y[i]] as Pt);
const isFileKind = (k: string) => k === "file" || k === "file_live";

export default function Setup() {
  const qc = useQueryClient();
  const { live } = useLive();
  const schema = useQuery({ queryKey: ["schema"], queryFn: () => api.get<Schema>("/api/schema"), staleTime: Infinity });
  const videos = useQuery({ queryKey: ["videos"], queryFn: () => api.get<{ videos: Video[] }>("/api/videos") });

  const [saved, setSaved] = useState<Config | null>(null);
  const [draft, setDraft] = useState<Config | null>(null);
  const [kind, setKind] = useState("file");
  const [savedKind, setSavedKind] = useState("file");
  const [problems, setProblems] = useState<string[]>([]);
  const [saving, setSaving] = useState(false);
  const [snapshot, setSnapshot] = useState<string | null>(null);
  const [grabbing, setGrabbing] = useState(false);

  const load = useCallback(async () => {
    const r = await api.get<ConfigResponse>("/api/config");
    setSaved(r.config); setDraft(clone(r.config)); setKind(r.kind); setSavedKind(r.kind);
  }, []);
  useEffect(() => { load().catch((e) => toast.error(e.message)); }, [load]);

  const dirty = useMemo(() => !!draft && !!saved && (JSON.stringify(draft) !== JSON.stringify(saved) || kind !== savedKind),
    [draft, saved, kind, savedKind]);

  // config.json changed elsewhere (the Live Monitor's video picker, a new run): reload when nothing is pending
  const externalKey = `${live?.config?.path}|${live?.config?.run_id}`;
  const lastExternal = useRef(externalKey);
  useEffect(() => {
    if (externalKey === lastExternal.current) return;
    lastExternal.current = externalKey;
    if (!dirty) load().catch(() => {});
  }, [externalKey, dirty, load]);

  // live validation
  useEffect(() => {
    if (!draft) return;
    const t = window.setTimeout(() => {
      api.post<{ problems: string[] }>("/api/config/validate", { config: draft, kind })
        .then((r) => setProblems(r.problems)).catch(() => {});
    }, 300);
    return () => window.clearTimeout(t);
  }, [draft, kind]);

  const update = (fn: (c: Config) => void) => setDraft((d) => { if (!d) return d; const n = clone(d); fn(n); return n; });

  /** Switch the source and load the settings saved for it, if any. */
  const chooseSource = async (path: string, nextKind = kind) => {
    if (!draft) return;
    setSnapshot(null);
    const loop = draft.source.loop;
    try {
      const r = await api.post<{ config: Config; found_settings: boolean; found_roi: boolean }>("/api/config/for-source", { path });
      setDraft((d) => {
        if (!d) return d;
        const n = r.found_settings ? clone(r.config) : clone(d);
        if (!r.found_settings && r.found_roi) n.roi = r.config.roi;
        n.source = { mode: nextKind === "file" ? "file" : "live", path, loop };
        n.run = d.run;
        return n;
      });
      if (path && path !== saved?.source.path) {
        if (r.found_settings) toast.success(`Loaded the road area and settings saved for ${fileName(path)}`);
        else if (r.found_roi) toast.message(`Loaded the road area saved for ${fileName(path)}`);
        else toast.warning("Nothing saved for this source yet. The current road area and settings are kept.");
      }
    } catch (e) { toast.error((e as Error).message); }
  };

  const changeKind = (k: string) => {
    setKind(k);
    setSnapshot(null);
    if (isFileKind(k) && !isFileKind(kind)) {
      const first = videos.data?.videos[0]?.path ?? "";
      chooseSource(first, k);
    } else if (!isFileKind(k)) {
      update((c) => { c.source.path = ""; c.source.mode = "live"; });
    } else {
      update((c) => { c.source.mode = k === "file" ? "file" : "live"; });
    }
  };

  const save = async () => {
    if (!draft) return;
    setSaving(true);
    try {
      const r = await api.put<{ config: Config; kind: string }>("/api/config", { config: draft, kind });
      setSaved(r.config); setDraft(clone(r.config)); setSavedKind(r.kind);
      qc.invalidateQueries({ queryKey: ["videos"] });
      toast.success("Settings saved", { description: "Stored for this source, used by the next run." });
    } catch (e) { toast.error((e as Error).message); } finally { setSaving(false); }
  };

  const discard = () => { if (saved) { setDraft(clone(saved)); setKind(savedKind); setSnapshot(null); } };

  const grab = async () => {
    if (!draft) return;
    setGrabbing(true);
    try {
      const r = await api.post<{ url: string }>("/api/sources/snapshot", { kind, path: draft.source.path, loop: draft.source.loop });
      setSnapshot(r.url);
    } catch (e) { toast.error((e as Error).message); } finally { setGrabbing(false); }
  };

  if (!draft || !saved || !schema.data) {
    return <div className="grid gap-5 xl:grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)]"><Skeleton className="h-[640px]" /><Skeleton className="h-[640px]" /></div>;
  }

  const path = draft.source.path;
  const image = isFileKind(kind) ? (path ? `/api/sources/frame?path=${encodeURIComponent(path)}` : null) : snapshot;
  const sourceProblems = problems.filter((p) => /file not found|url|webcam|youtube/i.test(p));
  const otherProblems = problems.filter((p) => !sourceProblems.includes(p));

  return (
    <div className="space-y-5 pb-24">
      <div className="grid gap-5 xl:grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)]">
        <div className="space-y-5">
          <Reveal>
            <Card>
              <CardHeader icon={<Clapperboard />} title="Source" description="Where the frames come from. Each source keeps its own road area and settings." />
              <CardBody className="space-y-4">
                <div className="grid gap-4 sm:grid-cols-[minmax(0,1fr)_auto] sm:items-end">
                  <div className="space-y-1.5">
                    <FieldLabel>Source type</FieldLabel>
                    <Select value={kind} onChange={changeKind}
                      options={schema.data.sources.map((s) => ({ value: s.kind, label: s.label, description: s.hint }))} />
                  </div>
                  {isFileKind(kind) && (
                    <div className="flex h-9 items-center gap-2.5 rounded-lg border bg-surface px-3">
                      <Switch id="loop" checked={draft.source.loop} onChange={(v) => update((c) => { c.source.loop = v; })} />
                      <label htmlFor="loop" className="text-[13px]">Loop video</label>
                    </div>
                  )}
                </div>

                {isFileKind(kind) ? (
                  <VideoGallery videos={videos.data?.videos} loading={videos.isLoading} value={path} onChoose={(p) => chooseSource(p)} />
                ) : (
                  <LiveSource kind={kind} schema={schema.data} value={path} grabbing={grabbing}
                    onChange={(v) => update((c) => { c.source.path = v; })} onCommit={(v) => chooseSource(v)} onGrab={grab}
                    disabled={sourceProblems.length > 0 || !path} />
                )}
                <AnimatePresence>{sourceProblems.map((p) => <Banner key={p} tone="error">{p}</Banner>)}</AnimatePresence>
              </CardBody>
            </Card>
          </Reveal>

          <Reveal delay={0.06}>
            <Card>
              <CardHeader icon={<MapIcon />} title="Road area"
                description="Click the corners of the road, in order. Leave out verges, the central reservation and anything that is not road." />
              <CardBody>
                <RoiEditor image={image} points={toPts(draft)} loading={isFileKind(kind) && !!path}
                  error={isFileKind(kind) ? "Choose a video above." : "Press Grab snapshot to get a frame from the live source."}
                  onChange={(pts) => update((c) => { c.roi = { x: pts.map((p) => p[0]), y: pts.map((p) => p[1]) }; })}
                  onReset={() => update((c) => { c.roi = clone(saved.roi); })}
                  divider={draft.zones?.enabled ? draft.zones.divider_x.map((x: number, i: number) => [x, draft.zones.divider_y[i]] as Pt) : null}
                  onDividerChange={(pts) => update((c) => { c.zones.divider_x = pts.map((p) => p[0]); c.zones.divider_y = pts.map((p) => p[1]); })}
                  zoneNames={draft.zones?.names}
                  lines={draft.counting?.enabled ? [{
                    key: "count", label: "Count line", color: "var(--brand-to)",
                    points: draft.counting.line_x.map((x: number, i: number) => [x, draft.counting.line_y[i]] as Pt),
                    onChange: (pts) => update((c) => { c.counting.line_x = pts.map((p) => p[0]); c.counting.line_y = pts.map((p) => p[1]); }),
                  }] : []} />
                <ZonesPanel draft={draft} update={update} />
                <CountingPanel draft={draft} update={update} />
              </CardBody>
            </Card>
          </Reveal>

          <Reveal delay={0.08}>
            <CalibrationPanel draft={draft} update={update} image={image} loading={isFileKind(kind) && !!path}
              error={isFileKind(kind) ? "Choose a video above." : "Press Grab snapshot to get a frame from the live source."} />
          </Reveal>
        </div>

        <Reveal delay={0.1}>
          <Card className="overflow-hidden">
            <CardHeader icon={<SlidersHorizontal />} title="Detection settings"
              description="Grouped by pipeline stage. Hover the i for what each one does. A dot marks a change that is not saved yet." />
            <div className="mt-4 border-t">
              <Accordion defaultValue={["density"]}>
                {schema.data.sections.map((sec) => {
                  const changes = sec.params.filter((p) => JSON.stringify(draft[p.section]?.[p.key]) !== JSON.stringify(saved[p.section]?.[p.key])).length;
                  return (
                    <AccordionItem key={sec.key} value={sec.key} title={sec.title}
                      meta={changes > 0 ? <Badge tone="brand">{changes} changed</Badge> : <span className="text-xs text-muted-foreground">{sec.params.length}</span>}>
                      <div className="divide-y divide-border/70">
                        {sec.params.map((p) => (
                          <ParamField key={p.key} param={p} value={draft[p.section]?.[p.key]} saved={saved[p.section]?.[p.key]}
                            onChange={(v) => update((c) => { c[p.section][p.key] = v; })} />
                        ))}
                      </div>
                    </AccordionItem>
                  );
                })}
              </Accordion>
            </div>
          </Card>
        </Reveal>
      </div>

      <SaveBar show={dirty} problems={otherProblems.concat(sourceProblems)} saving={saving} onSave={save} onDiscard={discard} />
    </div>
  );
}

/* ====================================================== zones panel */
function defaultDivider(c: Config): { x: number[]; y: number[] } {
  // vertical through the middle of the road area, from its top to its bottom
  const xs = c.roi.x, ys = c.roi.y;
  const mid = (Math.min(...xs) + Math.max(...xs)) / 2;
  return { x: [mid, mid], y: [Math.min(...ys), Math.max(...ys)] };
}

function ZonesPanel({ draft, update }: { draft: Config; update: (fn: (c: Config) => void) => void }) {
  const z = draft.zones;
  if (!z) return null;
  return (
    <div className="mt-4 rounded-xl border bg-surface/40 p-4">
      <div className="flex items-start justify-between gap-4">
        <div className="min-w-0">
          <div className="text-[13.5px] font-medium">Separate zones</div>
          <p className="mt-0.5 text-[12.5px] leading-relaxed text-muted-foreground">
            Split the road area along a line, for example the two directions of a road, and get an occupancy and
            label for each side as well as for the whole road. Drag the two amber squares onto the median.
          </p>
        </div>
        <Switch checked={!!z.enabled} onChange={(on) => update((c) => {
          c.zones.enabled = on;
          const factory = JSON.stringify([c.zones.divider_x, c.zones.divider_y]) === JSON.stringify([[0.5, 0.5], [0.3, 1.0]]);
          if (on && factory) {   // keep a line the user already placed
            const d = defaultDivider(c);
            c.zones.divider_x = d.x; c.zones.divider_y = d.y;
          }
        })} />
      </div>
      <AnimatePresence initial={false}>
        {z.enabled && (
          <motion.div initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }}
            className="overflow-hidden">
            <div className="grid gap-3 pt-4 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
              {[0, 1].map((i) => (
                <div key={i} className="space-y-1.5">
                  <FieldLabel>{i === 0 ? "Left zone name" : "Right zone name"}</FieldLabel>
                  <Input value={z.names?.[i] ?? ""} maxLength={40}
                    onChange={(e) => { const v = e.target.value; update((c) => { c.zones.names[i] = v; }); }} />
                </div>
              ))}
              <Button variant="ghost" onClick={() => update((c) => { const d = defaultDivider(c); c.zones.divider_x = d.x; c.zones.divider_y = d.y; })}>
                <RotateCcw /> Reset line
              </Button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

/* =================================================== counting panel */
function defaultCountLine(c: Config): { x: number[]; y: number[] } {
  // across the road area, low down where vehicles are large and apart
  const xs = c.roi.x, ys = c.roi.y;
  const y = Math.round((Math.min(...ys) + 0.8 * (Math.max(...ys) - Math.min(...ys))) * 10000) / 10000;
  return { x: [Math.min(...xs), Math.max(...xs)], y: [y, y] };
}

function CountingPanel({ draft, update }: { draft: Config; update: (fn: (c: Config) => void) => void }) {
  const c = draft.counting;
  if (!c) return null;
  const calibrated = !!draft.calibration?.enabled;
  return (
    <div className="mt-3 rounded-xl border bg-surface/40 p-4">
      <div className="flex items-start justify-between gap-4">
        <div className="min-w-0">
          <div className="text-[13.5px] font-medium">Count vehicles</div>
          <p className="mt-0.5 text-[12.5px] leading-relaxed text-muted-foreground">
            Follow each vehicle and count it where it crosses the cyan line, towards and away from the camera, with the
            flow per minute. {calibrated ? "With the camera calibration below it also measures speed (km/h) and density (vehicles per km)."
              : "Turn on the camera calibration below to also get speed (km/h) and density (vehicles per km)."}{" "}
            Put the line across the road low in the picture, where vehicles are large and clearly apart.
          </p>
        </div>
        <Switch checked={!!c.enabled} onChange={(on) => update((d) => {
          d.counting.enabled = on;
          const factory = JSON.stringify([d.counting.line_x, d.counting.line_y]) === JSON.stringify([[0.1, 0.9], [0.8, 0.8]]);
          if (on && factory) { const l = defaultCountLine(d); d.counting.line_x = l.x; d.counting.line_y = l.y; }
        })} />
      </div>
      <AnimatePresence initial={false}>
        {c.enabled && (
          <motion.div initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }}
            className="overflow-hidden">
            <div className="flex justify-end pt-3">
              <Button variant="ghost" onClick={() => update((d) => { const l = defaultCountLine(d); d.counting.line_x = l.x; d.counting.line_y = l.y; })}>
                <RotateCcw /> Reset line
              </Button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

/* ================================================ calibration panel */
const FACTORY_CALIB = { x: [0.4, 0.6, 0.55, 0.45], y: [0.9, 0.9, 0.65, 0.65] };

function defaultRectangle(c: Config): { x: number[]; y: number[] } {
  // a small trapezoid in the middle of the road area, near edge low down
  const xs = c.roi.x, ys = c.roi.y;
  const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
  const mid = (x0 + x1) / 2, span = x1 - x0;
  const r = (v: number) => Math.round(v * 10000) / 10000;
  const near = y0 + 0.85 * (y1 - y0), far = y0 + 0.6 * (y1 - y0);
  return { x: [mid - 0.09 * span, mid + 0.09 * span, mid + 0.06 * span, mid - 0.06 * span].map(r), y: [near, near, far, far].map(r) };
}

function MetresField({ label, hint, value, min, onChange }: {
  label: string; hint: string; value: number; min: number; onChange: (v: number) => void;
}) {
  const [text, setText] = useState(String(value));
  useEffect(() => { if (Number(text) !== value) setText(String(value)); }, [value]);
  return (
    <div className="space-y-1.5">
      <FieldLabel hint={hint}>{label}</FieldLabel>
      <div className="relative">
        <Input type="number" inputMode="decimal" min={min} step={0.1} value={text} className="pr-8 tabular"
          onChange={(e) => { setText(e.target.value); const v = Number(e.target.value); if (e.target.value.trim() !== "" && Number.isFinite(v)) onChange(v); }} />
        <span className="pointer-events-none absolute right-3 top-1/2 -translate-y-1/2 text-[12px] text-muted-foreground">m</span>
      </div>
    </div>
  );
}

const NO_CALIB: Calibration = { enabled: false, x: [], y: [], width_m: 1, length_m: 1, max_distance_m: 0, height_correction: true };

function CalibrationPanel({ draft, update, image, loading, error }: {
  draft: Config; update: (fn: (c: Config) => void) => void; image: string | null; loading: boolean; error: string;
}) {
  const c = draft.calibration as Calibration | undefined;
  const roi = useMemo(() => toPts(draft), [draft]);
  const aspect = useImageAspect(image);
  const geometry = useRoadGeometry(c ?? NO_CALIB, roi, aspect);
  if (!c) return null;
  const pts = c.x.map((x, i) => [x, c.y[i]] as P2);
  const problem = calibrationProblem(pts);
  const fmt = (v: number) => v.toLocaleString(undefined, { maximumFractionDigits: 0 });
  return (
    <Card>
      <CardHeader icon={<Ruler />} title="Camera calibration"
        description="Optional. Tell the app how big the road is, so near and far traffic count by real road area."
        action={<Switch checked={!!c.enabled} onChange={(on) => update((d) => {
          d.calibration.enabled = on;
          const factory = JSON.stringify([d.calibration.x, d.calibration.y]) === JSON.stringify([FACTORY_CALIB.x, FACTORY_CALIB.y]);
          if (on && factory) { const r = defaultRectangle(d); d.calibration.x = r.x; d.calibration.y = r.y; }
        })} />} />
      <AnimatePresence initial={false}>
        {c.enabled ? (
          <motion.div key="on" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }} className="overflow-hidden">
            <CardBody className="space-y-4">
              <p className="text-[12.5px] leading-relaxed text-muted-foreground">
                Drag the 4 cyan points onto the corners of a rectangle on the road whose size you know, for example one lane
                from the start of one lane-line dash to the start of the next. <span className="text-foreground/90">1</span> and{" "}
                <span className="text-foreground/90">2</span> are the edge nearer the camera. The white grid repeats that
                rectangle over the road: when the calibration is right it runs along the lane lines, and the lane lines in the
                top-down view are straight and parallel.
              </p>
              <CalibrationEditor image={image} roi={roi} calib={c} geometry={geometry} loading={loading} error={error}
                onChange={(p) => update((d) => { d.calibration.x = p.map((q) => q[0]); d.calibration.y = p.map((q) => q[1]); })} />
              <div className="grid gap-3 sm:grid-cols-[1fr_1fr_1fr_auto] sm:items-end">
                <MetresField label="Width" min={0.1} value={c.width_m} onChange={(v) => update((d) => { d.calibration.width_m = v; })}
                  hint="Across the road, from point 1 to point 2. Motorway lanes are usually 3.5 to 3.75 m wide." />
                <MetresField label="Length" min={0.1} value={c.length_m} onChange={(v) => update((d) => { d.calibration.length_m = v; })}
                  hint="Along the road, from point 2 to point 3. Lane-line dashes and gaps have fixed lengths for each road type; you can also measure on an online map." />
                <MetresField label="Distance limit" min={0} value={c.max_distance_m} onChange={(v) => update((d) => { d.calibration.max_distance_m = v; })}
                  hint="Road farther than this from the nearest part of the road area is left out (0 = no limit). Far away one pixel covers a lot of road, so a little noise there would swing the occupancy." />
                <Button variant="ghost" onClick={() => update((d) => { const r = defaultRectangle(d); d.calibration.x = r.x; d.calibration.y = r.y; })}>
                  <RotateCcw /> Reset points
                </Button>
              </div>
              {problem ? <Banner tone="error">{problem}</Banner> : geometry && (
                <>
                  <div className="flex flex-wrap gap-2 text-[12px]">
                    <Badge tone="brand">Road area {fmt(geometry.areaM2)} m²</Badge>
                    <Badge>Measured length {fmt(geometry.vMax - geometry.vMin)} m</Badge>
                    <Badge>Width {fmt(geometry.uMax - geometry.uMin)} m</Badge>
                    {geometry.vFar > geometry.vMax + 1 && <Badge tone="high">{fmt(geometry.vFar - geometry.vMax)} m beyond the limit left out</Badge>}
                    {geometry.camera
                      ? <Badge tone="low">Camera about {geometry.camera.heightM.toFixed(1)} m up, {Math.round(geometry.camera.hfovDeg)}° view</Badge>
                      : <Badge tone="medium">No ordinary camera fits these points</Badge>}
                  </div>
                  {!geometry.camera && (
                    <Banner tone="warning">
                      These 4 points do not match a normal camera (square pixels, centred lens), so the camera height is unknown and
                      the height correction is off. Usually a point is slightly off its corner.
                    </Banner>
                  )}
                  <div className="flex items-start justify-between gap-4 rounded-xl border bg-surface/40 p-3.5">
                    <div className="min-w-0">
                      <div className="text-[13px] font-medium">Count only the road vehicles stand on</div>
                      <p className="mt-0.5 text-[12px] leading-relaxed text-muted-foreground">
                        A vehicle hides road behind it, more the farther it is, so on the road plane a far car looks several
                        times longer than it is. This scales each part of the road by how much of it a vehicle seen there really
                        stands on, using the camera height above. Off: every square metre the vehicles cover counts.
                      </p>
                    </div>
                    <Switch checked={!!c.height_correction} onChange={(on) => update((d) => { d.calibration.height_correction = on; })} />
                  </div>
                  {geometry.aboveHorizon && (
                    <Banner tone="warning">Part of the road area is above the horizon of this calibration, so it is left out. Check the 4 points, or end the road area lower.</Banner>
                  )}
                  <div className="space-y-1.5">
                    <div className="text-[12.5px] font-medium">Top-down view <span className="font-normal text-muted-foreground">(near on the left, to scale)</span></div>
                    <TopDownView image={image} roi={roi} calib={c} geometry={geometry} />
                  </div>
                  <p className="text-[12px] leading-relaxed text-muted-foreground">
                    Occupancy becomes the share of the road surface taken by vehicles, in square metres, and overrides{" "}
                    <i>Perspective weighting</i>. Its values change (even a jam is well under 100%), so check the LOW and HIGH
                    limits on the Evaluation page afterwards.
                  </p>
                </>
              )}
            </CardBody>
          </motion.div>
        ) : <div key="off" className="h-5" />}
      </AnimatePresence>
    </Card>
  );
}

/* ================================================== video gallery */
function VideoGallery({ videos, loading, value, onChoose }: {
  videos?: Video[]; loading: boolean; value: string; onChoose: (p: string) => void;
}) {
  const [other, setOther] = useState("");
  if (loading) return <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{[0, 1, 2].map((i) => <Skeleton key={i} className="aspect-[4/3]" />)}</div>;
  const list = videos ?? [];
  const known = list.some((v) => v.path === value);
  return (
    <div className="space-y-3">
      {list.length === 0 ? (
        <EmptyState icon={<FolderOpen />} title="No videos yet" className="rounded-xl border border-dashed py-10">
          Copy traffic videos into <span className="font-mono text-foreground">data/videos</span> and they appear here.
        </EmptyState>
      ) : (
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
          {list.map((v, i) => {
            const active = v.path === value;
            return (
              <motion.button key={v.path} type="button" onClick={() => onChoose(v.path)}
                initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: i * 0.04 }}
                whileHover={{ y: -2 }}
                className={cn("group relative overflow-hidden rounded-xl border text-left transition-[border-color,box-shadow]",
                  active ? "border-primary/60 shadow-[0_0_0_3px_color-mix(in_oklch,var(--primary)_20%,transparent)]" : "hover:border-border-strong")}>
                <div className="relative aspect-video bg-black">
                  <img src={`/api/sources/frame?path=${encodeURIComponent(v.path)}&max_width=480`} alt="" loading="lazy"
                    className="absolute inset-0 size-full object-cover opacity-90 transition-transform duration-500 group-hover:scale-[1.03]" />
                  {v.duration_s && <span className="absolute bottom-2 right-2 rounded-md bg-black/70 px-1.5 py-0.5 font-mono text-[11px] text-white">{fmtTime(v.duration_s)}</span>}
                  <span className={cn("absolute right-2 top-2 rounded-md px-1.5 py-0.5 text-[10.5px] font-medium backdrop-blur-md",
                    v.has_settings ? "bg-low/85 text-white" : "bg-black/60 text-white/85")}>
                    {v.has_settings ? "Settings saved" : "New"}
                  </span>
                  <AnimatePresence>
                    {active && (
                      <motion.span initial={{ scale: 0 }} animate={{ scale: 1 }} exit={{ scale: 0 }}
                        className="absolute left-2 top-2 grid size-6 place-items-center rounded-full bg-primary text-white shadow-lg">
                        <Check className="size-3.5" strokeWidth={3} />
                      </motion.span>
                    )}
                  </AnimatePresence>
                </div>
                <div className="space-y-1 px-3 py-2.5">
                  <div className="truncate text-[13px] font-medium" title={v.name}>{v.name}</div>
                  <div className="truncate text-[11.5px] text-muted-foreground">
                    {[v.width ? `${v.width}x${v.height}` : null, v.fps ? `${Math.round(v.fps)} fps` : null, `${v.size_mb} MB`].filter(Boolean).join("  ·  ")}
                  </div>
                </div>
              </motion.button>
            );
          })}
        </div>
      )}
      <div className="flex items-center gap-2">
        <Input placeholder={known || !value ? "Or a path to another video file" : value} value={other} onChange={(e) => setOther(e.target.value)}
          onKeyDown={(e) => { if (e.key === "Enter" && other.trim()) onChoose(other.trim()); }} />
        <Button variant="secondary" disabled={!other.trim()} onClick={() => onChoose(other.trim())}><FolderOpen /> Use</Button>
      </div>
    </div>
  );
}

/* ===================================================== live source */
function LiveSource({ kind, schema, value, grabbing, disabled, onChange, onCommit, onGrab }: {
  kind: string; schema: Schema; value: string; grabbing: boolean; disabled: boolean;
  onChange: (v: string) => void; onCommit: (v: string) => void; onGrab: () => void;
}) {
  const info = schema.sources.find((s) => s.kind === kind);
  const webcam = kind === "webcam";
  return (
    <div className="space-y-3">
      <div className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_auto] sm:items-end">
        <div className="space-y-1.5">
          <FieldLabel hint={info?.hint}>{webcam ? "Webcam index" : "Stream URL"}</FieldLabel>
          <div className="relative">
            {webcam ? <Camera className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
              : <Link2 className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />}
            <Input className="pl-9 font-mono text-[13px]" value={value} placeholder={webcam ? "0" : info?.placeholder}
              type={kind === "rtsp" ? "password" : "text"} inputMode={webcam ? "numeric" : undefined}
              onChange={(e) => onChange(e.target.value.trim())} onBlur={(e) => onCommit(e.target.value.trim())} />
          </div>
        </div>
        <Button variant="primary" onClick={onGrab} loading={grabbing} disabled={disabled}>
          {!grabbing && <Radio />} Grab snapshot
        </Button>
      </div>
      <p className="flex items-center gap-2 text-[12.5px] text-muted-foreground">
        {grabbing ? <><Loader2 className="size-3.5 animate-spin" /> Connecting to the source (up to 10 s)...</>
          : <><VideoIcon className="size-3.5" /> The URL is stored only in shared/config.json, never in logs or archives.</>}
      </p>
    </div>
  );
}

/* ======================================================== save bar */
function SaveBar({ show, problems, saving, onSave, onDiscard }: {
  show: boolean; problems: string[]; saving: boolean; onSave: () => void; onDiscard: () => void;
}) {
  return (
    <AnimatePresence>
      {show && (
        <motion.div initial={{ y: 80, opacity: 0 }} animate={{ y: 0, opacity: 1 }} exit={{ y: 80, opacity: 0 }}
          transition={{ type: "spring", stiffness: 320, damping: 30 }}
          className="fixed bottom-5 left-1/2 z-40 w-[min(760px,calc(100vw-2rem))] -translate-x-1/2">
          <div className="glass flex items-center gap-4 rounded-2xl border border-border-strong px-4 py-3 shadow-[0_20px_50px_-12px_rgb(0_0_0/0.5)]">
            <div className="min-w-0 flex-1">
              <div className="text-[13.5px] font-medium">Unsaved changes</div>
              <div className={cn("truncate text-[12.5px]", problems.length ? "text-high" : "text-muted-foreground")} title={problems.join("\n")}>
                {problems.length ? `${problems.length} ${problems.length === 1 ? "problem" : "problems"}: ${problems[0]}` : "Saved settings apply to this source and the next run."}
              </div>
            </div>
            <Button variant="ghost" onClick={onDiscard} disabled={saving}><Undo /> Discard</Button>
            <Button variant="primary" onClick={onSave} loading={saving} disabled={problems.length > 0}><Save /> Save</Button>
          </div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
