import { useEffect, useMemo, useState } from "react";
import { motion } from "motion/react";
import { useQuery } from "@tanstack/react-query";
import { Area, CartesianGrid, ComposedChart, Line, ReferenceArea, ResponsiveContainer, Tooltip as RTooltip, XAxis, YAxis } from "recharts";
import { CarFront, ChartSpline, Clock, Download, FileVideo, FlaskConical, Gauge, Radio, TrendingUp } from "lucide-react";
import { api } from "@/lib/api";
import { fmtPct, fmtRunId, fmtTime, fileName, niceTicks } from "@/lib/format";
import { cn } from "@/lib/utils";
import type { Label, RunDetail, RunMeta } from "@/lib/types";
import { Button } from "@/components/ui/button";
import { Badge, Card, CardBody, CardHeader, Reveal, Skeleton } from "@/components/ui/primitives";
import { EmptyState, Stat } from "@/components/ui/status";

const LABEL_VAR: Record<Label, string> = { LOW: "var(--low)", MEDIUM: "var(--medium)", HIGH: "var(--high)" };

export function runKind(r: RunMeta) {
  if (r.kind === "eval") return { label: "Offline evaluation", icon: FlaskConical, tone: "brand" as const };
  if (r.mode === "live") return { label: "Live run", icon: Radio, tone: "high" as const };
  return { label: "File run", icon: FileVideo, tone: "neutral" as const };
}

export default function Analysis() {
  const runs = useQuery({ queryKey: ["runs"], queryFn: () => api.get<{ runs: RunMeta[] }>("/api/runs"), refetchInterval: 15_000 });
  const [selected, setSelected] = useState<string | null>(null);
  useEffect(() => {
    if (!selected && runs.data?.runs.length) setSelected(runs.data.runs[0].id);
  }, [runs.data, selected]);

  if (runs.isLoading) return <div className="grid gap-5 lg:grid-cols-[320px_1fr]"><Skeleton className="h-[560px]" /><Skeleton className="h-[560px]" /></div>;
  const list = runs.data?.runs ?? [];
  if (!list.length) {
    return (
      <Card><EmptyState icon={<ChartSpline />} title="No runs yet">
        Start one on the Live Monitor, or run an offline evaluation on the Evaluation page. Every run is archived and appears here.
      </EmptyState></Card>
    );
  }

  return (
    <div className="grid gap-5 lg:grid-cols-[320px_minmax(0,1fr)]">
      <Reveal>
        <Card className="overflow-hidden">
          <CardHeader title="Runs" description={`${list.length} archived, newest first`} />
          <div className="scrollbar-thin mt-3 max-h-[calc(100vh-220px)] space-y-1 overflow-y-auto px-2 pb-2">
            {list.map((r, i) => {
              const k = runKind(r);
              const active = r.id === selected;
              return (
                <motion.button key={r.id} type="button" onClick={() => setSelected(r.id)}
                  initial={{ opacity: 0, x: -6 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: Math.min(i, 12) * 0.025 }}
                  className={cn("relative w-full rounded-xl px-3 py-2.5 text-left transition-colors", active ? "" : "hover:bg-surface/70")}>
                  {active && <motion.span layoutId="run-active" className="absolute inset-0 rounded-xl border border-border-strong bg-surface" transition={{ type: "spring", bounce: 0.15, duration: 0.45 }} />}
                  <div className="relative flex items-start gap-3">
                    <div className={cn("mt-0.5 grid size-8 shrink-0 place-items-center rounded-lg border bg-card",
                      k.tone === "brand" ? "text-primary" : k.tone === "high" ? "text-high" : "text-muted-foreground")}>
                      <k.icon className="size-4" />
                    </div>
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center gap-2">
                        <span className="truncate text-[13px] font-medium">{r.current ? "Current run" : fmtRunId(r.id)}</span>
                        {r.current && <Badge tone="low">Latest</Badge>}
                      </div>
                      <div className="truncate text-[12px] text-muted-foreground">{k.label}  ·  {r.mode === "live" ? "live source" : fileName(r.source)}</div>
                    </div>
                  </div>
                </motion.button>
              );
            })}
          </div>
        </Card>
      </Reveal>
      {selected && <RunView id={selected} />}
    </div>
  );
}

function RunView({ id }: { id: string }) {
  const q = useQuery({ queryKey: ["run", id], queryFn: () => api.get<RunDetail>(`/api/runs/${id}`) });
  if (q.isLoading || !q.data) return <Skeleton className="h-[560px]" />;
  const { run, summary, series, time } = q.data;
  const k = runKind(run);
  return (
    <motion.div key={id} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.3 }} className="space-y-5">
      <Card>
        <CardBody className="flex flex-wrap items-center justify-between gap-4">
          <div className="min-w-0">
            <div className="flex items-center gap-2">
              <h2 className="truncate text-lg font-semibold tracking-tight">{run.current ? "Current run" : fmtRunId(run.id)}</h2>
              <Badge tone={k.tone}><k.icon className="size-3" /> {k.label}</Badge>
            </div>
            <p className="mt-1 truncate text-[13px] text-muted-foreground">
              {run.source}  ·  LOW up to {run.low_max}%, HIGH from {run.high_min}%{summary ? `  ·  ${summary.rows.toLocaleString()} samples` : ""}
            </p>
          </div>
          <a href={`/api/runs/${encodeURIComponent(run.id)}/csv`} download>
            <Button variant="secondary"><Download /> Download CSV</Button>
          </a>
        </CardBody>
      </Card>

      {!summary ? (
        <Card><EmptyState icon={<Clock />} title="No data rows yet">This run has not written any history.</EmptyState></Card>
      ) : (
        <>
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
            <Stat label="Duration" icon={<Clock />} value={fmtTime(summary.duration_s)} />
            <Stat label="Mean occupancy" icon={<Gauge />} value={fmtPct(summary.mean_occupancy)} />
            <Stat label="Peak occupancy" icon={<TrendingUp />} value={fmtPct(summary.peak_occupancy)} />
            <Stat label="Dominant class" icon={<ChartSpline />}
              value={(() => { const top = (Object.entries(summary.share) as [Label, number][]).sort((a, b) => b[1] - a[1])[0]; return <span style={{ color: LABEL_VAR[top[0]] }}>{top[0]}</span>; })()} />
          </div>
          <ShareBar share={summary.share} />
          <Card>
            <CardHeader icon={<ChartSpline />} title="Occupancy over time"
              description="Shaded bands are this run's LOW, MEDIUM and HIGH ranges. The label also uses hysteresis and the minimum time between changes." />
            <CardBody className="pt-3"><RunChart series={series} time={time} low={run.low_max} high={run.high_min} /></CardBody>
          </Card>
          {summary.traffic && (
            <>
              <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
                <Stat label="Vehicles counted" icon={<CarFront />} value={summary.traffic.counted.toLocaleString()} />
                <Stat label="Peak flow" icon={<TrendingUp />} value={summary.traffic.peak_flow != null ? `${Math.round(summary.traffic.peak_flow)} /min` : "-"} />
                <Stat label="Mean speed" icon={<Gauge />} value={summary.traffic.mean_speed != null ? `${Math.round(summary.traffic.mean_speed)} km/h` : "-"}
                  hint={summary.traffic.mean_speed == null ? "Needs the camera calibration" : undefined} />
                <Stat label="Mean density" icon={<ChartSpline />} value={summary.traffic.mean_density != null ? `${Math.round(summary.traffic.mean_density)} /km` : "-"}
                  hint={summary.traffic.mean_density == null ? "Needs the camera calibration" : undefined} />
              </div>
              <Card>
                <CardHeader icon={<CarFront />} title="Flow and speed over time"
                  description="Vehicles crossing the count line per minute (last minute), and the mean speed of those crossings." />
                <CardBody className="pt-3"><TrafficChart series={series} time={time} /></CardBody>
              </Card>
            </>
          )}
        </>
      )}
    </motion.div>
  );
}

function TrafficChart({ series, time }: { series: RunDetail["series"]; time: RunDetail["time"] }) {
  const data = useMemo(() => series.map((p) => ({ ...p, x: time === "t_s" ? Number(p.t) : new Date(String(p.t)).getTime() })), [series, time]);
  const hasSpeed = data.some((d) => d.speed != null);
  const fmtX = (v: number) => time === "t_s" ? fmtTime(v) : new Date(v).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" });
  return (
    <div className="space-y-2">
    <div className="flex gap-4 text-[12px] text-muted-foreground">
      <span className="flex items-center gap-1.5"><span className="h-0.5 w-4 rounded-full bg-brand-from" />Flow (vehicles per minute)</span>
      {hasSpeed && <span className="flex items-center gap-1.5"><span className="h-0.5 w-4 rounded-full bg-brand-to" />Speed (km/h)</span>}
    </div>
    <div className="h-[280px]">
      <ResponsiveContainer width="100%" height="100%">
        <ComposedChart data={data} margin={{ top: 8, right: hasSpeed ? 4 : 12, left: -12, bottom: 0 }}>
          <CartesianGrid stroke="var(--border)" vertical={false} />
          <XAxis dataKey="x" type="number" domain={["dataMin", "dataMax"]} tickLine={false} axisLine={false} minTickGap={70}
            tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} tickFormatter={fmtX} />
          <YAxis yAxisId="flow" tickLine={false} axisLine={false} width={44} tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} tickFormatter={(v) => `${v}`} />
          {hasSpeed && <YAxis yAxisId="speed" orientation="right" tickLine={false} axisLine={false} width={64}
            tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} tickFormatter={(v) => `${v} km/h`} />}
          <RTooltip cursor={{ stroke: "var(--border-strong)" }} content={({ active, payload }) => {
            if (!active || !payload?.length) return null;
            const p = payload[0].payload as (typeof data)[number];
            return (
              <div className="rounded-lg border border-border-strong bg-card px-3 py-2 text-[12px] shadow-xl">
                <div className="text-muted-foreground">{time === "t_s" ? `Video ${fmtTime(p.x)}` : new Date(p.x).toLocaleTimeString()}</div>
                <div className="mt-1">Flow <b className="tabular">{p.flow != null ? `${Math.round(p.flow)} /min` : "-"}</b></div>
                {hasSpeed && <div>Speed <b className="tabular">{p.speed != null ? `${Math.round(p.speed)} km/h` : "-"}</b></div>}
              </div>
            );
          }} />
          <Line yAxisId="flow" type="monotone" dataKey="flow" stroke="var(--brand-from)" strokeWidth={2} dot={false} connectNulls isAnimationActive={false} />
          {hasSpeed && <Line yAxisId="speed" type="monotone" dataKey="speed" stroke="var(--brand-to)" strokeWidth={2} dot={false} connectNulls isAnimationActive={false} />}
        </ComposedChart>
      </ResponsiveContainer>
    </div>
    </div>
  );
}

function ShareBar({ share }: { share: Record<Label, number> }) {
  const labels: Label[] = ["LOW", "MEDIUM", "HIGH"];
  return (
    <Card className="p-5">
      <div className="mb-3 flex items-center justify-between text-[13px]">
        <span className="font-medium">Time in each class</span>
        <div className="flex gap-4 text-muted-foreground">
          {labels.map((l) => (
            <span key={l} className="flex items-center gap-1.5"><span className="size-2 rounded-full" style={{ background: LABEL_VAR[l] }} />{l} <b className="tabular text-foreground">{Math.round(share[l])}%</b></span>
          ))}
        </div>
      </div>
      <div className="flex h-3 overflow-hidden rounded-full bg-surface-2">
        {labels.map((l, i) => (
          <motion.div key={l} initial={{ width: 0 }} animate={{ width: `${share[l]}%` }} transition={{ duration: 0.8, delay: 0.1 + i * 0.08, ease: [0.22, 1, 0.36, 1] }}
            style={{ background: LABEL_VAR[l] }} className="h-full first:rounded-l-full last:rounded-r-full" />
        ))}
      </div>
    </Card>
  );
}

function RunChart({ series, time, low, high }: { series: RunDetail["series"]; time: RunDetail["time"]; low: number; high: number }) {
  const data = useMemo(() => series.map((p) => ({ ...p, x: time === "t_s" ? Number(p.t) : new Date(String(p.t)).getTime() })), [series, time]);
  const axis = niceTicks(Math.max(high, ...data.map((d) => d.raw ?? d.smooth)) * 1.1);
  const top = axis.max;
  const span = data.length > 1 ? data[data.length - 1].x - data[0].x : 0;
  const withSeconds = time !== "t_s" && span < 30 * 60 * 1000;   // short clock runs: show seconds
  const fmtX = (v: number) => time === "t_s" ? fmtTime(v)
    : new Date(v).toLocaleTimeString([], withSeconds ? { hour: "2-digit", minute: "2-digit", second: "2-digit" } : { hour: "2-digit", minute: "2-digit" });
  return (
    <div className="h-[340px]">
      <ResponsiveContainer width="100%" height="100%">
        <ComposedChart data={data} margin={{ top: 8, right: 12, left: -12, bottom: 0 }}>
          <defs>
            <linearGradient id="run-fill" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stopColor="var(--brand-from)" stopOpacity={0.3} />
              <stop offset="100%" stopColor="var(--brand-from)" stopOpacity={0} />
            </linearGradient>
          </defs>
          <ReferenceArea y1={0} y2={low} fill="var(--low)" fillOpacity={0.07} />
          <ReferenceArea y1={low} y2={high} fill="var(--medium)" fillOpacity={0.07} />
          <ReferenceArea y1={high} y2={top} fill="var(--high)" fillOpacity={0.07} />
          <CartesianGrid stroke="var(--border)" vertical={false} />
          <XAxis dataKey="x" type="number" domain={["dataMin", "dataMax"]} tickLine={false} axisLine={false} minTickGap={70}
            tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} tickFormatter={fmtX} />
          <YAxis domain={[0, top]} ticks={axis.ticks} tickLine={false} axisLine={false} width={44} tick={{ fill: "var(--muted-foreground)", fontSize: 11 }} tickFormatter={(v) => `${v}%`} />
          <RTooltip cursor={{ stroke: "var(--border-strong)" }} content={({ active, payload }) => {
            if (!active || !payload?.length) return null;
            const p = payload[0].payload as (typeof data)[number];
            return (
              <div className="rounded-lg border border-border-strong bg-card px-3 py-2 text-[12px] shadow-xl">
                <div className="text-muted-foreground">{time === "t_s" ? `Video ${fmtTime(p.x)}` : new Date(p.x).toLocaleTimeString()}</div>
                <div className="mt-1">Smoothed <b className="tabular">{p.smooth.toFixed(1)}%</b>{p.raw != null && <span className="ml-2 text-muted-foreground">Raw {p.raw.toFixed(1)}%</span>}</div>
                <div className="mt-0.5 font-medium" style={{ color: LABEL_VAR[p.label] }}>{p.label}</div>
              </div>
            );
          }} />
          {data.some((d) => d.raw != null) && <Line type="monotone" dataKey="raw" stroke="var(--muted-foreground)" strokeOpacity={0.35} strokeWidth={1} dot={false} isAnimationActive={false} />}
          <Area type="monotone" dataKey="smooth" stroke="var(--brand-from)" strokeWidth={2} fill="url(#run-fill)" animationDuration={900} />
        </ComposedChart>
      </ResponsiveContainer>
    </div>
  );
}
