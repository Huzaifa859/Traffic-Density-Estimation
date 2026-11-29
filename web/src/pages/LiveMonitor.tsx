import { useMemo, useRef, useState, type PointerEvent as RPointerEvent } from "react";
import { Link } from "react-router";
import { AnimatePresence, motion } from "motion/react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Area, AreaChart, CartesianGrid, Line, ReferenceLine, ResponsiveContainer, Tooltip as RTooltip, XAxis, YAxis,
} from "recharts";
import {
  Activity, ArrowDown, ArrowUp, Boxes, Clock, Eye, EyeOff, Film, Gauge, Layers, Pause, Play, Radio, RefreshCw, RotateCcw, RotateCw,
  ScanLine, Square, Timer, Video as VideoIcon, Waves,
} from "lucide-react";
import { toast } from "sonner";
import { api } from "@/lib/api";
import { useLive, phaseOf } from "@/lib/live";
import { useAction, useFrame } from "@/lib/hooks";
import { fmtNum, fmtTime, fileName, niceTicks } from "@/lib/format";
import { cn } from "@/lib/utils";
import type { HistoryRow, LiveState, TrackValue, TrafficValue, Video, ZoneValue } from "@/lib/types";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardHeader, Reveal, Skeleton, Tooltip } from "@/components/ui/primitives";
import { AnimatedNumber, Progress, Select } from "@/components/ui/controls";
import { Banner, DensityLabel, Dot, EmptyState, Stat } from "@/components/ui/status";

const SKIP_S = 10;
const SEEK_PENDING_MS = 2000;

/* ======================================================= page */
export default function LiveMonitor() {
  const { live, history } = useLive();
  const phase = phaseOf(live);
  const active = live?.process.running ?? false;
  const values = live?.values;
  const fileMode = live?.config?.mode !== "live";
  const hasFrames = !!live?.frames["annotated.jpg"];

  return (
    <div className="space-y-5">
      <Reveal><ControlBar live={live} /></Reveal>
      <StateBanners live={live} />

      <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
        <Reveal delay={0.05} className="space-y-5">
          {hasFrames || active ? <VideoStage live={live} fileMode={fileMode} /> : <IdleStage />}
          <ProcessingPanels live={live} />
        </Reveal>
        <Reveal delay={0.1} className="space-y-4">
          <DensityLabel label={values?.label} />
          <ZoneCards zones={values?.zones} />
          <TrafficCard traffic={values?.traffic} />
          <div className="grid grid-cols-2 gap-3">
            <Stat label="Occupancy" icon={<Gauge />} value={<AnimatedNumber value={values?.occupancy_raw} suffix="%" />} hint="This frame" />
            <Stat label="Smoothed" icon={<Waves />} value={<AnimatedNumber value={values?.occupancy_smooth} suffix="%" />} hint="Rolling mean" />
            <Stat label="Processing" icon={<Activity />} value={<AnimatedNumber value={values?.fps} suffix=" fps" />} hint={phase === "paused" ? "Paused" : "Frames per second"} />
            <Stat label="Vehicles" icon={<Boxes />} value={<AnimatedNumber value={values?.blob_count} digits={0} />} hint="Blobs in the road area" />
            <Stat label="Frame" icon={<Film />} value={fmtNum(values?.frame_idx)} hint="Processed" />
            <Stat label="Background" icon={<Layers />} value={values?.bg_age_s != null ? `${fmtNum(values.bg_age_s)} s` : "-"} hint="Model age" />
          </div>
          <IngestCard live={live} />
          <SessionCard live={live} />
        </Reveal>
      </div>

      <Reveal delay={0.15}><HistoryChart rows={history} low={live?.config?.low_max} high={live?.config?.high_min} /></Reveal>
    </div>
  );
}

/* ================================================= control bar */
function ControlBar({ live }: { live: LiveState | null }) {
  const qc = useQueryClient();
  const { busy, run } = useAction();
  const running = live?.process.running ?? false;
  const grabber = live?.process.grabber_running ?? false;
  const blocked = (live?.leftovers?.length ?? 0) > 0;
  const videos = useQuery({ queryKey: ["videos"], queryFn: () => api.get<{ videos: Video[] }>("/api/videos") });
  const isLive = live?.config?.mode === "live";
  const current = live?.config?.path;

  const options = useMemo(() => {
    const list = videos.data?.videos ?? [];
    const opts = list.map((v) => ({
      value: v.path, label: v.name,
      description: [v.duration_s ? fmtTime(v.duration_s) : null, v.width ? `${v.width}x${v.height}` : null,
        v.has_settings ? "settings saved" : "no settings yet"].filter(Boolean).join("  ·  "),
    }));
    if (isLive) opts.unshift({ value: "__live__", label: "Live source (set in Setup)", description: current ?? "" });
    else if (current && !list.some((v) => v.path === current)) opts.unshift({ value: current, label: fileName(current), description: "outside data/videos" });
    return opts;
  }, [videos.data, isLive, current]);

  const choose = (path: string) => {
    if (path === "__live__" || path === current) return;
    run("select", async () => {
      const r = await api.post<{ roi_found: boolean }>("/api/videos/select", { path });
      qc.invalidateQueries({ queryKey: ["config"] });
      if (!r.roi_found) toast.warning(`No road area saved for ${fileName(path)} yet. Draw one in Setup.`);
      else toast.success(`Switched to ${fileName(path)}`);
    });
  };

  return (
    <Card className="flex flex-wrap items-center gap-3 p-3 pl-4">
      <div className="flex min-w-[260px] flex-1 items-center gap-3">
        <div className="grid size-9 shrink-0 place-items-center rounded-lg border bg-surface text-muted-foreground">
          {isLive ? <Radio className="size-4" /> : <VideoIcon className="size-4" />}
        </div>
        <div className="min-w-0 flex-1">
          <Select value={isLive ? "__live__" : current} onChange={choose} options={options}
            placeholder={videos.isLoading ? "Loading videos..." : "Choose a video"} disabled={running || grabber || busy === "select"} />
        </div>
      </div>
      <div className="flex items-center gap-2">
        <Button variant="primary" onClick={() => run("start", () => api.post("/api/run/start"))} loading={busy === "start"}
          disabled={running || blocked}>
          <Play className="fill-current" /> Start
        </Button>
        <Button onClick={() => run("stop", () => api.post("/api/run/stop"), "Backend stopped.")} loading={busy === "stop"}
          disabled={!(running || grabber)}>
          <Square className="fill-current" /> Stop
        </Button>
        <Tooltip content="Rebuild the background model, for example after a lighting change.">
          <Button variant="ghost" onClick={() => run("recal", () => api.post("/api/run/recalibrate"), "Rebuilding the background...")}
            disabled={!running}>
            <RefreshCw /> Recalibrate
          </Button>
        </Tooltip>
      </div>
    </Card>
  );
}

/* ============================================== state banners */
function StateBanners({ live }: { live: LiveState | null }) {
  if (!live) return null;
  const s = live.status;
  const p = live.process;
  const phase = phaseOf(live);
  const items: React.ReactNode[] = [];
  if (p.died) items.push(<Banner key="died" tone="error" title={`The backend exited unexpectedly (exit code ${p.exit_code})`}>
    The last values are shown. Press Start to run it again.<Log text={p.log_tail} /></Banner>);
  else if (phase === "error") items.push(<Banner key="err" tone="error" title="Backend error">{s?.message}<Log text={p.log_tail} /></Banner>);
  if (phase === "starting") items.push(<Banner key="start" tone="info" title="Starting MATLAB">This takes 10 to 30 seconds.</Banner>);
  if (phase === "bootstrapping") items.push(
    <Card key="boot" className="p-4">
      <div className="mb-2.5 flex items-center justify-between text-[13px]">
        <span className="font-medium">Learning the empty road</span>
        <span className="tabular text-muted-foreground">{Math.round((s?.progress ?? 0) * 100)}%</span>
      </div>
      <Progress value={s?.progress ?? 0} />
    </Card>);
  if (phase === "ended") items.push(<Banner key="end" tone="info">The video has ended (looping is off).</Banner>);
  if (p.stale_s != null) items.push(<Banner key="stale" tone="warning" title="Backend not responding">Last update {Math.round(p.stale_s)} s ago.</Banner>);
  if (s?.message && phase !== "error" && !p.died && !p.leftover_status) items.push(<Banner key="msg" tone="warning">{s.message}</Banner>);
  if (p.leftover_status) items.push(<Banner key="left" tone="info">The previous run did not finish cleanly. Its last outputs are shown; press Start for a new run.</Banner>);
  if (live.config == null) items.push(<Banner key="nocfg" tone="info" title="No settings yet"
    action={<Link to="/setup"><Button size="sm" variant="primary">Open Setup</Button></Link>}>Choose a video and draw the road area first.</Banner>);
  return <AnimatePresence initial={false}>{items.length > 0 && <motion.div layout className="space-y-3">{items}</motion.div>}</AnimatePresence>;
}

function Log({ text }: { text: string }) {
  if (!text) return null;
  return (
    <details className="mt-2">
      <summary className="cursor-pointer text-xs text-muted-foreground hover:text-foreground">Details</summary>
      <pre className="scrollbar-thin mt-2 max-h-48 overflow-auto rounded-lg border bg-surface p-3 font-mono text-[11.5px] leading-relaxed">{text}</pre>
    </details>
  );
}

/* ================================================ video stage */
function IdleStage() {
  return (
    <Card className="grid aspect-video place-items-center overflow-hidden">
      <EmptyState icon={<ScanLine />} title="Ready when you are"
        action={<div className="text-xs text-muted-foreground">Press <span className="font-medium text-foreground">Start</span> above</div>}>
        Choose a video and press Start. MATLAB learns the empty road for about 25 seconds of video, then the
        detections, the density label and the chart update live.
      </EmptyState>
    </Card>
  );
}

function VideoStage({ live, fileMode }: { live: LiveState | null; fileMode: boolean }) {
  const src = useFrame("annotated.jpg", live?.frames["annotated.jpg"]);
  const { run } = useAction();
  const phase = phaseOf(live);
  const values = live?.values;
  const active = phase === "running" || phase === "paused";
  const paused = phase === "paused";
  const overlay = values?.overlay ?? true;
  const t = values?.video_t ?? null;
  const d = values?.video_duration ?? null;
  const pending = useRef<{ t: number; at: number } | null>(null);
  const [aspect, setAspect] = useState(16 / 9);

  const seek = (target: number) => {
    const clamped = Math.max(0, d ? Math.min(target, d - 1) : target);
    pending.current = { t: clamped, at: Date.now() };
    run("seek", () => api.post("/api/run/seek", { seconds: clamped }));
  };
  const skip = (delta: number) => {
    const p = pending.current;
    const base = p && Date.now() - p.at < SEEK_PENDING_MS ? p.t : (t ?? 0);
    seek(base + delta);
  };

  return (
    <Card className="group relative overflow-hidden p-0">
      <div className="relative aspect-video w-full bg-black">
        {src ? (
          <img src={src} alt="Current frame" className="absolute inset-0 size-full object-contain" draggable={false}
            onLoad={(e) => { const im = e.currentTarget; if (im.naturalWidth) setAspect(im.naturalWidth / im.naturalHeight); }} />
        ) : (
          <Skeleton className="absolute inset-0 rounded-none" />
        )}

        {overlay && values?.traffic?.tracks?.length ? <TrackLabels tracks={values.traffic.tracks} aspect={aspect} /> : null}

        {/* top chips */}
        <div className="pointer-events-none absolute inset-x-0 top-0 flex items-start justify-between bg-gradient-to-b from-black/55 to-transparent p-3">
          <div className="flex items-center gap-2">
            <span className="inline-flex items-center gap-1.5 rounded-full bg-black/45 px-2.5 py-1 text-[11px] font-semibold uppercase tracking-wider text-white backdrop-blur-md">
              <Dot color={paused ? "bg-primary" : active ? "bg-high" : "bg-white/50"} pulse={active && !paused} />
              {paused ? "Paused" : active ? (fileMode ? "Processing" : "Live") : "Last frame"}
            </span>
            <span className="hidden rounded-full bg-black/45 px-2.5 py-1 text-[11px] font-medium text-white/85 backdrop-blur-md sm:inline">
              {overlay ? "Detections and road area" : "Original frame"}
            </span>
          </div>
          {values?.fps != null && active && (
            <span className="rounded-full bg-black/45 px-2.5 py-1 font-mono text-[11px] text-white/85 backdrop-blur-md">
              {values.fps.toFixed(1)} fps
            </span>
          )}
        </div>

        {/* player controls */}
        <div className="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/80 via-black/45 to-transparent px-4 pb-3 pt-14">
          {fileMode && d ? <Scrubber t={t} d={d} disabled={!active} onSeek={seek} /> : null}
          <div className="mt-2 flex items-center justify-between gap-3">
            <div className="flex items-center gap-1.5">
              <Tooltip content={paused ? "Resume" : "Pause"}>
                <Button variant="glass" size="icon" disabled={!active} aria-label={paused ? "Resume" : "Pause"}
                  onClick={() => run("pp", () => api.post(paused ? "/api/run/resume" : "/api/run/pause"))}>
                  <AnimatePresence mode="wait" initial={false}>
                    <motion.span key={paused ? "play" : "pause"} initial={{ scale: 0.6, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} exit={{ scale: 0.6, opacity: 0 }} transition={{ duration: 0.15 }}>
                      {paused ? <Play className="fill-current" /> : <Pause className="fill-current" />}
                    </motion.span>
                  </AnimatePresence>
                </Button>
              </Tooltip>
              {fileMode && (
                <>
                  <Tooltip content={`Back ${SKIP_S} s`}>
                    <Button variant="glass" size="icon" disabled={!active} onClick={() => skip(-SKIP_S)} aria-label={`Back ${SKIP_S} seconds`}><RotateCcw /></Button>
                  </Tooltip>
                  <Tooltip content={`Forward ${SKIP_S} s`}>
                    <Button variant="glass" size="icon" disabled={!active} onClick={() => skip(SKIP_S)} aria-label={`Forward ${SKIP_S} seconds`}><RotateCw /></Button>
                  </Tooltip>
                </>
              )}
              {fileMode && t != null && d ? (
                <span className="ml-2 font-mono text-[12.5px] tabular text-white/90">
                  {fmtTime(t)} <span className="text-white/45">/ {fmtTime(d)}</span>
                </span>
              ) : null}
            </div>
            <Tooltip content="Switch between the frame with detections and the original frame. Everything else keeps working.">
              <Button variant="glass" size="sm" disabled={!active}
                onClick={() => run("ov", () => api.post("/api/run/overlay", { on: !overlay }))}>
                {overlay ? <EyeOff /> : <Eye />} {overlay ? "Hide detections" : "Show detections"}
              </Button>
            </Tooltip>
          </div>
        </div>
      </div>
    </Card>
  );
}

function Scrubber({ t, d, disabled, onSeek }: { t: number | null; d: number; disabled: boolean; onSeek: (s: number) => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const [drag, setDrag] = useState<number | null>(null);
  const [hover, setHover] = useState<number | null>(null);
  const frac = (e: RPointerEvent) => {
    const r = ref.current!.getBoundingClientRect();
    return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
  };
  const shown = drag ?? (t != null ? t / d : 0);
  return (
    <div
      ref={ref}
      className={cn("group/scrub relative h-5 cursor-pointer touch-none", disabled && "pointer-events-none opacity-50")}
      onPointerDown={(e) => { (e.target as HTMLElement).setPointerCapture(e.pointerId); setDrag(frac(e)); }}
      onPointerMove={(e) => { setHover(frac(e)); if (drag != null) setDrag(frac(e)); }}
      onPointerLeave={() => setHover(null)}
      onPointerUp={(e) => { if (drag != null) { onSeek(frac(e) * d); setDrag(null); } }}
      role="slider" aria-label="Video position" aria-valuemin={0} aria-valuemax={d} aria-valuenow={t ?? 0}
    >
      <div className="absolute inset-x-0 top-1/2 h-1 -translate-y-1/2 rounded-full bg-white/20 transition-[height] group-hover/scrub:h-1.5">
        {hover != null && <div className="absolute inset-y-0 left-0 rounded-full bg-white/20" style={{ width: `${hover * 100}%` }} />}
        <motion.div className="absolute inset-y-0 left-0 rounded-full bg-gradient-to-r from-brand-from to-brand-to"
          animate={{ width: `${shown * 100}%` }} transition={drag != null ? { duration: 0 } : { type: "tween", duration: 0.45, ease: "linear" }} />
      </div>
      <motion.div className="absolute top-1/2 size-3.5 -translate-x-1/2 -translate-y-1/2 rounded-full bg-white shadow-[0_0_0_4px_rgb(255_255_255/0.15)]"
        animate={{ left: `${shown * 100}%`, scale: drag != null ? 1.25 : 1 }} transition={drag != null ? { duration: 0 } : { type: "tween", duration: 0.45, ease: "linear" }} />
      {(hover != null || drag != null) && (
        <div className="pointer-events-none absolute -top-8 -translate-x-1/2 rounded-md bg-black/80 px-2 py-1 font-mono text-[11px] text-white"
          style={{ left: `${(drag ?? hover ?? 0) * 100}%` }}>
          {fmtTime((drag ?? hover ?? 0) * d)}
        </div>
      )}
    </div>
  );
}

/* =========================================== processing panels */
const PANELS = [
  { name: "background.jpg", title: "Background model", hint: "The empty road the frames are compared with" },
  { name: "mask.jpg", title: "Foreground mask", hint: "Pixels detected as vehicles after cleaning" },
  { name: "processed.jpg", title: "Preprocessed frame", hint: "Gray, contrast enhanced and denoised" },
];

function ProcessingPanels({ live }: { live: LiveState | null }) {
  return (
    <div className="grid gap-4 sm:grid-cols-3">
      {PANELS.map((p) => <Panel key={p.name} {...p} version={live?.frames[p.name]} />)}
    </div>
  );
}

function Panel({ name, title, hint, version }: { name: string; title: string; hint: string; version?: number }) {
  const src = useFrame(name, version);
  return (
    <Card className="overflow-hidden p-0">
      <div className="relative aspect-video bg-black/90">
        {src ? <img src={src} alt={title} className="absolute inset-0 size-full object-contain" draggable={false} />
          : version == null ? <div className="absolute inset-0 grid place-items-center text-xs text-muted-foreground">No frame yet</div>
          : <Skeleton className="absolute inset-0 rounded-none" />}
      </div>
      <div className="px-3.5 py-2.5">
        <Tooltip content={hint}><div className="truncate text-[12.5px] font-medium">{title}</div></Tooltip>
      </div>
    </Card>
  );
}

/* ================================================= zone cards */
const ZONE_TONE: Record<string, string> = { LOW: "text-low", MEDIUM: "text-medium", HIGH: "text-high" };

/** Speed tags above the tracked vehicles, placed over the letterboxed frame. */
function TrackLabels({ tracks, aspect }: { tracks: TrackValue[]; aspect: number }) {
  const box = 16 / 9;   // the stage is aspect-video
  const w = aspect >= box ? 100 : (aspect / box) * 100;
  const h = aspect >= box ? (box / aspect) * 100 : 100;
  return (
    <div className="pointer-events-none absolute" style={{ left: `${(100 - w) / 2}%`, top: `${(100 - h) / 2}%`, width: `${w}%`, height: `${h}%` }}>
      {tracks.filter((t) => t.kmh != null).map((t) => (
        <span key={t.id} className={cn("absolute -translate-y-full whitespace-nowrap rounded px-1 py-px font-mono text-[10px] font-semibold leading-tight",
          t.counted ? "bg-low/85 text-white" : "bg-black/60 text-white/90")}
          style={{ left: `${t.x * 100}%`, top: `${t.y * 100}%` }}>
          {t.kmh} km/h
        </span>
      ))}
    </div>
  );
}

function TrafficCard({ traffic }: { traffic?: TrafficValue | null }) {
  if (!traffic) return null;
  const rows: [string, React.ReactNode, string][] = [
    ["Flow", <AnimatedNumber value={traffic.flow_per_min} digits={0} suffix=" /min" />, "Vehicles counted in the last minute"],
    ["Speed", traffic.speed_kmh != null ? <AnimatedNumber value={traffic.speed_kmh} digits={0} suffix=" km/h" /> : "-",
      traffic.speed_kmh != null ? "Mean of the last minute's crossings" : "Needs the camera calibration"],
    ["Density", traffic.density_per_km != null ? <AnimatedNumber value={traffic.density_per_km} digits={0} suffix=" /km" /> : "-",
      traffic.density_per_km != null ? `${traffic.in_view} vehicles in view` : "Needs the camera calibration"],
  ];
  return (
    <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} className="rounded-xl border bg-surface/50 p-3.5">
      <div className="flex items-baseline justify-between gap-3">
        <div className="text-[12px] font-medium text-muted-foreground">Vehicles counted</div>
        <div className="text-2xl font-semibold tracking-tight tabular"><AnimatedNumber value={traffic.counted} digits={0} /></div>
      </div>
      <div className="mt-1 flex gap-3 text-[12px] text-muted-foreground">
        <span className="inline-flex items-center gap-1"><ArrowDown className="size-3.5" /> towards <span className="tabular text-foreground">{traffic.towards}</span></span>
        <span className="inline-flex items-center gap-1"><ArrowUp className="size-3.5" /> away <span className="tabular text-foreground">{traffic.away}</span></span>
      </div>
      <dl className="mt-3 grid grid-cols-3 gap-2 border-t pt-3">
        {rows.map(([k, v, hint]) => (
          <div key={k} title={hint} className="min-w-0">
            <dt className="text-[11px] text-muted-foreground">{k}</dt>
            <dd className="truncate text-[14px] font-semibold tabular">{v}</dd>
          </div>
        ))}
      </dl>
    </motion.div>
  );
}

function ZoneCards({ zones }: { zones?: ZoneValue[] | null }) {
  if (!zones || zones.length === 0) return null;
  return (
    <div className="grid grid-cols-2 gap-3">
      {zones.map((z) => (
        <motion.div key={z.name} layout initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }}
          className="rounded-xl border bg-surface/50 p-3.5">
          <div className="truncate text-[12px] font-medium text-muted-foreground" title={z.name}>{z.name}</div>
          <AnimatePresence mode="wait" initial={false}>
            <motion.div key={z.label} initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }}
              transition={{ duration: 0.25 }} className={cn("mt-1 text-lg font-semibold tracking-tight", ZONE_TONE[z.label] ?? "text-muted-foreground")}>
              {z.label || "-"}
            </motion.div>
          </AnimatePresence>
          <div className="mt-0.5 text-[12px] text-muted-foreground">
            <AnimatedNumber value={z.occupancy_smooth} suffix="%" className="text-foreground" /> smoothed
          </div>
        </motion.div>
      ))}
    </div>
  );
}

/* =============================================== session card */
function SessionCard({ live }: { live: LiveState | null }) {
  const c = live?.config;
  if (!c) return null;
  const rows: [string, React.ReactNode][] = [
    ["Source", <span className="truncate" title={c.path}>{c.mode === "live" ? c.path : fileName(c.path)}</span>],
    ["Mode", c.mode === "live" ? "Live stream" : c.loop ? "Video file, looping" : "Video file"],
    ["Run", <span className="font-mono text-[12px]">{live?.status?.run_id ?? c.run_id}</span>],
    ["Thresholds", <span className="tabular"><span className="text-low">LOW</span> {"≤"} {c.low_max}%  ·  <span className="text-high">HIGH</span> {"≥"} {c.high_min}%</span>],
  ];
  return (
    <div className="rounded-xl border bg-surface/40 px-3.5 py-3">
      <div className="mb-2 text-[11px] font-medium uppercase tracking-[0.12em] text-muted-foreground/80">Session</div>
      <dl className="space-y-1.5 text-[12.5px]">
        {rows.map(([k, v]) => (
          <div key={k} className="flex items-center justify-between gap-3">
            <dt className="shrink-0 text-muted-foreground">{k}</dt>
            <dd className="min-w-0 truncate text-right">{v}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

/* ================================================ ingest card */
function IngestCard({ live }: { live: LiveState | null }) {
  if (!live?.config) return null;
  if (live.config.mode !== "live") {
    return (
      <div className="flex items-center gap-2.5 rounded-xl border bg-surface/40 px-3.5 py-3 text-[12.5px] text-muted-foreground">
        <Clock className="size-3.5" /> File mode: MATLAB reads the video directly.
      </div>
    );
  }
  const ing = live.ingest ?? {};
  const tone = ing.grabber_exited ? "text-high" : ing.state === "connected" ? "text-low" : ing.state === "reconnecting" ? "text-medium" : "text-muted-foreground";
  const text = ing.grabber_exited ? `Grabber stopped (exit code ${ing.grabber_exited})`
    : ing.state === "connected" ? `Connected, ${(ing.fps ?? 0).toFixed(1)} fps`
    : ing.state === "reconnecting" ? "Reconnecting" : ing.state === "error" ? "Ingest error" : ing.state === "ended" ? "Ended" : "Not started";
  return (
    <div className="rounded-xl border bg-surface/40 px-3.5 py-3 text-[12.5px]">
      <div className={cn("flex items-center gap-2 font-medium", tone)}><Radio className="size-3.5" /> {text}</div>
      {ing.message && <div className="mt-1 text-muted-foreground">{ing.message}</div>}
    </div>
  );
}

/* ============================================== history chart */
function HistoryChart({ rows, low, high }: { rows: HistoryRow[]; low?: number; high?: number }) {
  const data = useMemo(() => rows.map((r) => ({ ...r, ts: new Date(r.t).getTime() })), [rows]);
  const axis = niceTicks(Math.max(high ?? 0, ...data.map((d) => d.raw)) * 1.1 || 40);
  return (
    <Card>
      <CardHeader icon={<Timer />} title="Occupancy over time" description="Last 300 samples, one per second. Dashed lines are the LOW and HIGH thresholds." />
      <CardBody className="pt-3">
        {data.length < 2 ? (
          <div className="grid h-[260px] place-items-center text-[13px] text-muted-foreground">The chart fills in once the run produces data.</div>
        ) : (
          <div className="h-[260px]">
            <ResponsiveContainer width="100%" height="100%">
              <AreaChart data={data} margin={{ top: 8, right: 12, left: -12, bottom: 0 }}>
                <defs>
                  <linearGradient id="occ-fill" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="0%" stopColor="var(--brand-from)" stopOpacity={0.35} />
                    <stop offset="100%" stopColor="var(--brand-from)" stopOpacity={0} />
                  </linearGradient>
                </defs>
                <CartesianGrid stroke="var(--border)" vertical={false} />
                <XAxis dataKey="ts" type="number" domain={["dataMin", "dataMax"]} scale="time" tickLine={false} axisLine={false}
                  tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} minTickGap={60}
                  tickFormatter={(v) => new Date(v).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" })} />
                <YAxis domain={[0, axis.max]} ticks={axis.ticks} tickLine={false} axisLine={false} width={44}
                  tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} tickFormatter={(v) => `${v}%`} />
                <RTooltip content={<ChartTip />} cursor={{ stroke: "var(--border-strong)" }} />
                {low != null && <ReferenceLine y={low} stroke="var(--low)" strokeDasharray="5 5" strokeOpacity={0.8}
                  label={{ value: `LOW ${low}%`, position: "insideTopRight", fill: "var(--low)", fontSize: 11 }} />}
                {high != null && <ReferenceLine y={high} stroke="var(--high)" strokeDasharray="5 5" strokeOpacity={0.8}
                  label={{ value: `HIGH ${high}%`, position: "insideTopRight", fill: "var(--high)", fontSize: 11 }} />}
                <Line type="monotone" dataKey="raw" stroke="var(--muted-foreground)" strokeOpacity={0.45} strokeWidth={1} dot={false} isAnimationActive={false} />
                <Area type="monotone" dataKey="smooth" stroke="var(--brand-from)" strokeWidth={2} fill="url(#occ-fill)" isAnimationActive={false} />
              </AreaChart>
            </ResponsiveContainer>
          </div>
        )}
      </CardBody>
    </Card>
  );
}

function ChartTip({ active, payload }: { active?: boolean; payload?: { payload: HistoryRow & { ts: number } }[] }) {
  if (!active || !payload?.length) return null;
  const r = payload[0].payload;
  const tone = r.label === "HIGH" ? "text-high" : r.label === "MEDIUM" ? "text-medium" : "text-low";
  return (
    <div className="rounded-lg border border-border-strong bg-card px-3 py-2 text-[12px] shadow-xl">
      <div className="text-muted-foreground">{new Date(r.ts).toLocaleTimeString()}</div>
      <div className="mt-1 flex items-center gap-3">
        <span>Smoothed <b className="tabular">{r.smooth.toFixed(1)}%</b></span>
        <span className="text-muted-foreground">Raw {r.raw.toFixed(1)}%</span>
      </div>
      <div className={cn("mt-0.5 font-medium", tone)}>{r.label}</div>
    </div>
  );
}
