import { useEffect, useMemo, useRef, useState, type DragEvent } from "react";
import { AnimatePresence, motion } from "motion/react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Ban, Download, FileSpreadsheet, FlaskConical, Grid3X3, Layers, Play, Target, Upload, X } from "lucide-react";
import { toast } from "sonner";
import { api } from "@/lib/api";
import { useLive } from "@/lib/live";
import { fmtRunId, fmtTime, fileName } from "@/lib/format";
import { cn } from "@/lib/utils";
import type { Ablation, Evaluation as EvalResult, Job, Label, RunMeta, Video } from "@/lib/types";
import { Button } from "@/components/ui/button";
import { Badge, Card, CardBody, CardHeader, FieldLabel, Reveal, Skeleton } from "@/components/ui/primitives";
import { Progress, Select, TabPanel, Tabs } from "@/components/ui/controls";
import { Banner, EmptyState, Stat } from "@/components/ui/status";

const LABEL_VAR: Record<Label, string> = { LOW: "var(--low)", MEDIUM: "var(--medium)", HIGH: "var(--high)" };

export default function Evaluation() {
  const [tab, setTab] = useState("evaluate");
  return (
    <Tabs value={tab} onChange={setTab} tabs={[
      { value: "evaluate", label: <span className="flex items-center gap-2"><Target className="size-4" /> Evaluate a run</span> },
      { value: "ablation", label: <span className="flex items-center gap-2"><Layers className="size-4" /> Ablation</span> },
    ]}>
      <TabPanel value="evaluate" className="mt-5 outline-none"><EvaluateTab /></TabPanel>
      <TabPanel value="ablation" className="mt-5 outline-none"><AblationTab /></TabPanel>
    </Tabs>
  );
}

/* ================================================= shared: jobs */
function useVideos() {
  return useQuery({ queryKey: ["videos"], queryFn: () => api.get<{ videos: Video[] }>("/api/videos") });
}

function JobRunner({ kind, title, description, cta, endpoint, onDone }: {
  kind: Job["kind"]; title: string; description: string; cta: string; endpoint: string; onDone: () => void;
}) {
  const { live } = useLive();
  const videos = useVideos();
  const [video, setVideo] = useState<string>();
  const [starting, setStarting] = useState(false);
  useEffect(() => { if (!video && videos.data?.videos.length) setVideo(videos.data.videos[0].path); }, [videos.data, video]);
  const job = live?.job?.kind === kind ? live.job : null;
  const otherJob = live?.job?.running && live.job.kind !== kind;
  const backendBusy = live?.process.running;
  const done = useRef<string | null>(null);
  useEffect(() => {
    if (job && !job.running && done.current !== job.name) {
      done.current = job.name;
      if (job.succeeded) { toast.success(`${kind === "ablation" ? "Ablation" : "Evaluation"} finished`); onDone(); }
    }
  }, [job, kind, onDone]);

  const start = async () => {
    if (!video) return;
    setStarting(true);
    try { await api.post(endpoint, { video }); done.current = null; }
    catch (e) { toast.error((e as Error).message); } finally { setStarting(false); }
  };
  const cancel = () => api.post("/api/jobs/cancel").then(() => toast.message("Cancelled")).catch((e) => toast.error(e.message));
  const v = videos.data?.videos.find((x) => x.path === video);

  return (
    <Card>
      <CardHeader icon={<FlaskConical />} title={title} description={description} />
      <CardBody className="space-y-4">
        <div className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_auto] sm:items-end">
          <div className="space-y-1.5">
            <FieldLabel>Clip</FieldLabel>
            <Select value={video} onChange={setVideo} placeholder={videos.isLoading ? "Loading..." : "No videos in data/videos"}
              options={(videos.data?.videos ?? []).map((x) => ({ value: x.path, label: x.name, description: x.duration_s ? fmtTime(x.duration_s) : undefined }))} />
          </div>
          <Button variant="primary" onClick={start} loading={starting} disabled={!video || !!job?.running || !!otherJob || !!backendBusy}>
            {!starting && <Play className="fill-current" />} {cta}
          </Button>
        </div>
        {backendBusy && <p className="text-[12.5px] text-muted-foreground">Stop the Live Monitor run first; both use MATLAB and would slow each other down.</p>}
        {otherJob && <p className="text-[12.5px] text-muted-foreground">Another MATLAB job is running; start this one when it has finished.</p>}
        {v?.duration_s && !job?.running && (
          <p className="text-[12.5px] text-muted-foreground">
            The whole clip ({fmtTime(v.duration_s)}) is processed{kind === "ablation" ? " once per variant, five times in all" : ""}, faster than real time. Results are saved in shared/runs.
          </p>
        )}
        <AnimatePresence>
          {job && (job.running || job.succeeded === false) && (
            <motion.div initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }}>
              {job.running ? (
                <div className="rounded-xl border bg-surface/50 p-4">
                  <div className="mb-2.5 flex items-center justify-between gap-3 text-[13px]">
                    <span className="min-w-0 truncate font-medium">
                      {job.progress?.current ? `Variant ${(job.progress.done ?? 0) + 1} of ${job.progress.total}: ${job.progress.current.replace(/_/g, " ")}`
                        : kind === "ablation" ? "Starting MATLAB" : `Evaluating ${job.name}`}
                    </span>
                    <span className="flex items-center gap-3">
                      <span className="font-mono tabular text-muted-foreground">{fmtTime(job.elapsed_s)}</span>
                      <Button size="sm" variant="ghost" onClick={cancel}><X /> Cancel</Button>
                    </span>
                  </div>
                  {job.progress?.total ? <Progress value={(job.progress.done ?? 0) / job.progress.total} /> : <Progress indeterminate />}
                </div>
              ) : (
                <Banner tone="error" title={`The job stopped early (exit code ${job.exit_code})`}>
                  {job.log_tail && <pre className="scrollbar-thin mt-2 max-h-40 overflow-auto rounded-lg border bg-surface p-3 font-mono text-[11.5px]">{job.log_tail}</pre>}
                </Banner>
              )}
            </motion.div>
          )}
        </AnimatePresence>
      </CardBody>
    </Card>
  );
}

/* ============================================ ground-truth picker */
function LabelPicker({ value, onChange, allowNone }: {
  value: { file?: string; csv?: string; name?: string } | null; onChange: (v: { file?: string; csv?: string; name?: string } | null) => void; allowNone?: boolean;
}) {
  const files = useQuery({ queryKey: ["groundtruth"], queryFn: () => api.get<{ files: string[] }>("/api/groundtruth") });
  const [over, setOver] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  const readFile = async (f: File) => onChange({ csv: await f.text(), name: f.name });
  const onDrop = (e: DragEvent) => { e.preventDefault(); setOver(false); const f = e.dataTransfer.files[0]; if (f) readFile(f); };
  const options = [...(allowNone ? [{ value: "__none__", label: "None", description: "Occupancy and label statistics only" }] : []),
    ...(files.data?.files ?? []).map((f) => ({ value: f, label: f, description: "data/groundtruth" }))];
  return (
    <div className="space-y-2">
      <FieldLabel hint="A CSV with columns start_s,end_s,label (seconds of video; LOW, MEDIUM or HIGH), for example 5-second windows labelled by two people.">Ground-truth labels</FieldLabel>
      {value?.csv ? (
        <div className="flex items-center justify-between gap-3 rounded-lg border bg-surface px-3 py-2 text-[13px]">
          <span className="flex min-w-0 items-center gap-2"><FileSpreadsheet className="size-4 shrink-0 text-primary" /><span className="truncate">{value.name}</span><Badge>uploaded</Badge></span>
          <Button size="icon-sm" variant="ghost" onClick={() => onChange(null)} aria-label="Remove"><X /></Button>
        </div>
      ) : (
        <div className="grid gap-2 sm:grid-cols-[minmax(0,1fr)_auto]">
          <Select value={value?.file ?? (allowNone ? "__none__" : undefined)} onChange={(v) => onChange(v === "__none__" ? null : { file: v })}
            options={options} placeholder={files.data?.files.length ? "Choose a label file" : "No files in data/groundtruth"} />
          <div onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={onDrop}
            className={cn("rounded-lg border border-dashed transition-colors", over && "border-primary bg-primary/8")}>
            <Button variant="ghost" className="w-full" onClick={() => input.current?.click()}><Upload /> Upload CSV</Button>
            <input ref={input} type="file" accept=".csv,text/csv" hidden onChange={(e) => { const f = e.target.files?.[0]; if (f) readFile(f); e.target.value = ""; }} />
          </div>
        </div>
      )}
    </div>
  );
}

/* ===================================================== evaluate tab */
function EvaluateTab() {
  const qc = useQueryClient();
  const results = useQuery({ queryKey: ["eval-results"], queryFn: () => api.get<{ results: RunMeta[]; file_runs_skipped: number }>("/api/evaluation/results") });
  const [run, setRun] = useState<string>();
  const [labels, setLabels] = useState<{ file?: string; csv?: string; name?: string } | null>(null);
  useEffect(() => { if (!run && results.data?.results.length) setRun(results.data.results[0].id); }, [results.data, run]);

  const files = useQuery({ queryKey: ["groundtruth"], queryFn: () => api.get<{ files: string[] }>("/api/groundtruth") });
  const selected = results.data?.results.find((r) => r.id === run);
  useEffect(() => {   // preselect the label file named after the clip
    if (labels || !selected || !files.data) return;
    const stem = fileName(selected.source).replace(/\.[^.]+$/, "");
    const match = files.data.files.find((f) => f.replace(/\.csv$/i, "") === stem);
    if (match) setLabels({ file: match });
  }, [selected, files.data, labels]);

  const score = useQuery({
    queryKey: ["evaluate", run, labels?.file, labels?.csv],
    enabled: !!run && !!labels,
    queryFn: () => api.post<EvalResult>("/api/evaluate", { run, groundtruth: labels?.file, csv: labels?.csv }),
    retry: false,
  });

  return (
    <div className="space-y-5">
      <div className="grid gap-5 xl:grid-cols-2">
        <Reveal>
          <JobRunner kind="evaluation" title="Run an offline evaluation" endpoint="/api/jobs/evaluation" cta="Run evaluation"
            description="Processes a whole clip with the current Setup settings and logs one label per second of video."
            onDone={() => qc.invalidateQueries({ queryKey: ["eval-results"] })} />
        </Reveal>
        <Reveal delay={0.05}>
          <Card className="h-full">
            <CardHeader icon={<Target />} title="Score a result" description="Compare a result with labelled windows." />
            <CardBody className="space-y-4">
              <div className="space-y-1.5">
                <FieldLabel>Result</FieldLabel>
                <Select value={run} onChange={(v) => { setRun(v); setLabels(null); }}
                  placeholder={results.isLoading ? "Loading..." : "No offline evaluation results yet"}
                  options={(results.data?.results ?? []).map((r) => ({
                    value: r.id, label: r.kind === "eval" ? `${fileName(r.source)}  ·  ${fmtRunId(r.id)}` : `Live run  ·  ${fmtRunId(r.id)}`,
                    description: r.kind === "eval" ? "Offline evaluation" : "Live run, approximate times",
                  }))} />
                {!!results.data?.file_runs_skipped && (
                  <p className="text-[12px] text-muted-foreground">{results.data.file_runs_skipped} file-mode Live Monitor runs are not listed: they use wall-clock time, which cannot be matched to video time.</p>
                )}
              </div>
              <LabelPicker value={labels} onChange={setLabels} />
            </CardBody>
          </Card>
        </Reveal>
      </div>

      {!labels ? (
        <Card><EmptyState icon={<FileSpreadsheet />} title="Choose ground-truth labels">
          Put one CSV per clip in <span className="font-mono text-foreground">data/groundtruth</span> (named after the clip), or upload one. The scores, confusion matrix and threshold sweep appear here.
        </EmptyState></Card>
      ) : score.isLoading ? (
        <div className="grid gap-5 lg:grid-cols-3"><Skeleton className="h-64" /><Skeleton className="h-64" /><Skeleton className="h-64" /></div>
      ) : score.error ? (
        <Banner tone="error" title="Could not score this result">{(score.error as Error).message}</Banner>
      ) : score.data ? <Results data={score.data} /> : null}
    </div>
  );
}

function Results({ data }: { data: EvalResult }) {
  return (
    <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} className="space-y-5">
      {!data.label_file_matches && <Banner tone="warning">The label file is {data.label_file} but the result is for {fileName(data.run.source)}. Check they belong together.</Banner>}
      {data.live_run && <Banner tone="info">Live run: seconds are counted from its first history row, so they only line up with the labels if labelling started at the same moment.</Banner>}
      <div className="grid gap-5 lg:grid-cols-[300px_minmax(0,1fr)_minmax(0,1fr)]">
        <Card className="flex flex-col items-center justify-center p-6">
          <AccuracyRing value={data.accuracy} />
          <div className="mt-4 grid w-full grid-cols-2 gap-2">
            <Stat label="Windows" value={data.windows_used} className="p-3" />
            <Stat label="No data" value={data.windows_skipped} className="p-3" />
          </div>
          <p className="mt-3 text-center text-[12px] text-muted-foreground">Target: at least 80% on test clips. Thresholds LOW {"≤"} {data.thresholds.low_max}%, HIGH {"≥"} {data.thresholds.high_min}%.</p>
        </Card>
        <Card>
          <CardHeader icon={<Grid3X3 />} title="Confusion matrix" description="Rows: truth. Columns: predicted." />
          <CardBody><Confusion labels={data.confusion.labels} matrix={data.confusion.matrix} /></CardBody>
        </Card>
        <Card>
          <CardHeader icon={<Target />} title="Per class" description="Precision: of the windows predicted as this class, how many were. Recall: of the true ones, how many were found." />
          <CardBody className="space-y-4">
            {data.per_class.map((c) => (
              <div key={c.label} className="space-y-1.5">
                <div className="flex items-center justify-between text-[13px]">
                  <span className="font-medium" style={{ color: LABEL_VAR[c.label] }}>{c.label}</span>
                  <span className="text-muted-foreground">{c.support} windows</span>
                </div>
                <Bar label="Precision" value={c.precision} color={LABEL_VAR[c.label]} />
                <Bar label="Recall" value={c.recall} color={LABEL_VAR[c.label]} />
              </div>
            ))}
          </CardBody>
        </Card>
      </div>
      <Sweep data={data} />
      <WindowsTable data={data} />
    </motion.div>
  );
}

function AccuracyRing({ value }: { value: number }) {
  const r = 58, c = 2 * Math.PI * r;
  const color = value >= 0.8 ? "var(--low)" : value >= 0.6 ? "var(--medium)" : "var(--high)";
  return (
    <div className="relative size-40">
      <svg viewBox="0 0 140 140" className="size-full -rotate-90">
        <circle cx="70" cy="70" r={r} fill="none" stroke="var(--surface-2)" strokeWidth="10" />
        <motion.circle cx="70" cy="70" r={r} fill="none" stroke={color} strokeWidth="10" strokeLinecap="round"
          strokeDasharray={c} initial={{ strokeDashoffset: c }} animate={{ strokeDashoffset: c * (1 - value) }}
          transition={{ duration: 1.1, ease: [0.22, 1, 0.36, 1] }} />
      </svg>
      <div className="absolute inset-0 grid place-items-center text-center">
        <div>
          <div className="text-3xl font-semibold tracking-tight tabular">{(value * 100).toFixed(1)}%</div>
          <div className="text-[12px] text-muted-foreground">accuracy</div>
        </div>
      </div>
    </div>
  );
}

function Bar({ label, value, color }: { label: string; value: number; color: string }) {
  return (
    <div className="flex items-center gap-3 text-[12px]">
      <span className="w-16 text-muted-foreground">{label}</span>
      <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-surface-2">
        <motion.div className="h-full rounded-full" style={{ background: color }} initial={{ width: 0 }} animate={{ width: `${value * 100}%` }} transition={{ duration: 0.8, ease: [0.22, 1, 0.36, 1] }} />
      </div>
      <span className="w-10 text-right tabular">{(value * 100).toFixed(0)}%</span>
    </div>
  );
}

function Confusion({ labels, matrix }: { labels: Label[]; matrix: number[][] }) {
  const max = Math.max(1, ...matrix.flat());
  return (
    <div className="grid grid-cols-[auto_repeat(3,minmax(0,1fr))] gap-1.5 text-[12px]">
      <div />
      {labels.map((l) => <div key={l} className="pb-1 text-center font-medium" style={{ color: LABEL_VAR[l] }}>{l}</div>)}
      {matrix.map((row, i) => [
        <div key={`r${i}`} className="flex items-center pr-2 font-medium" style={{ color: LABEL_VAR[labels[i]] }}>{labels[i]}</div>,
        ...row.map((v, j) => (
          <motion.div key={`${i}-${j}`} initial={{ opacity: 0, scale: 0.9 }} animate={{ opacity: 1, scale: 1 }} transition={{ delay: (i * 3 + j) * 0.03 }}
            className={cn("grid aspect-[4/3] place-items-center rounded-lg border text-base font-semibold tabular", i === j && "ring-1 ring-inset ring-primary/30")}
            style={{ background: `color-mix(in oklch, ${i === j ? "var(--primary)" : "var(--high)"} ${Math.round((v / max) * (i === j ? 55 : 40))}%, var(--surface))` }}>
            {v}
          </motion.div>
        )),
      ])}
    </div>
  );
}

/** Sequential colour for t in 0..1 (low accuracy dark, best bright), from the brand colours. */
function heat(t: number): string {
  const x = Math.max(0, Math.min(1, t));
  if (x < 0.5) return `color-mix(in oklch, var(--brand-from) ${Math.round(x * 2 * 100)}%, var(--surface-2))`;
  return `color-mix(in oklch, var(--brand-to) ${Math.round((x - 0.5) * 2 * 100)}%, var(--brand-from))`;
}

function Sweep({ data }: { data: EvalResult }) {
  const { cells, best, current_plain } = data.sweep;
  const lows = useMemo(() => [...new Set(cells.map((c) => c.low_max))].sort((a, b) => a - b), [cells]);
  const highs = useMemo(() => [...new Set(cells.map((c) => c.high_min))].sort((a, b) => b - a), [cells]);
  const map = useMemo(() => new Map(cells.map((c) => [`${c.low_max}|${c.high_min}`, c.accuracy])), [cells]);
  const [hover, setHover] = useState<{ low: number; high: number; acc: number } | null>(null);
  const curLow = Math.round(data.thresholds.low_max), curHigh = Math.round(data.thresholds.high_min);
  const top = useMemo(() => cells.slice(0, 10), [cells]);
  const range = useMemo(() => ({ min: Math.min(...cells.map((c) => c.accuracy)), max: Math.max(...cells.map((c) => c.accuracy)) }), [cells]);
  const download = () => {
    const csv = "low_max,high_min,accuracy\n" + cells.map((c) => `${c.low_max},${c.high_min},${c.accuracy}`).join("\n");
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" }));
    a.download = `${data.run.id}_sweep.csv`; a.click();
  };
  return (
    <Card>
      <CardHeader icon={<Grid3X3 />} title="Threshold sweep"
        description="Accuracy if the thresholds were different (plain thresholds, without hysteresis or the minimum time between changes). Tune on some clips, report on others."
        action={<Button size="sm" variant="secondary" onClick={download}><Download /> CSV</Button>} />
      <CardBody className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_300px]">
        <div>
          <div className="mb-3 flex flex-wrap items-center gap-4 text-[12.5px]">
            <span>Best <b className="tabular">{(best.accuracy * 100).toFixed(1)}%</b> at LOW {best.low_max}% / HIGH {best.high_min}%{best.ties > 1 ? ` (${best.ties} pairs tie)` : ""}</span>
            {current_plain != null && <span className="text-muted-foreground">Current thresholds: <b className="tabular text-foreground">{(current_plain * 100).toFixed(1)}%</b></span>}
            <span className="ml-auto h-5 text-muted-foreground">{hover && <>LOW {hover.low}% / HIGH {hover.high}%: <b className="tabular text-foreground">{(hover.acc * 100).toFixed(1)}%</b></>}</span>
          </div>
          <div className="grid gap-[2px]" style={{ gridTemplateColumns: `30px repeat(${lows.length}, minmax(0, 1fr))` }}
            onPointerLeave={() => setHover(null)}>
            {highs.map((h) => [
              <div key={`h${h}`} className="h-[7px] overflow-visible pr-1.5 text-right font-mono text-[10px] leading-[7px] text-muted-foreground">{h % 10 === 0 ? h : ""}</div>,
              ...lows.map((l) => {
                const acc = map.get(`${l}|${h}`);
                if (acc == null) return <div key={`${l}|${h}`} className="h-[7px]" />;
                const isBest = l === best.low_max && h === best.high_min;
                const isCur = l === curLow && h === curHigh;
                return (
                  <div key={`${l}|${h}`} onPointerEnter={() => setHover({ low: l, high: h, acc })}
                    className={cn("relative h-[7px] rounded-[1.5px] hover:z-10 hover:outline hover:outline-2 hover:outline-white",
                      isBest && "z-10 outline outline-2 outline-white", isCur && "z-10 outline outline-2 outline-primary")}
                    style={{ background: heat((acc - range.min) / (range.max - range.min || 1)) }} />
                );
              }),
            ])}
            <div />
            {lows.map((l) => <div key={`l${l}`} className="pt-1.5 text-center font-mono text-[10px] text-muted-foreground">{l % 5 === 0 ? l : ""}</div>)}
          </div>
          <div className="mt-3 flex flex-wrap items-center justify-between gap-3 text-[11.5px] text-muted-foreground">
            <span>Rows: HIGH from (%)  ·  Columns: LOW up to (%)</span>
            <span className="flex items-center gap-2">
              <span className="tabular">{(range.min * 100).toFixed(0)}%</span>
              <span className="h-2 w-28 rounded-full" style={{ background: `linear-gradient(90deg, ${heat(0)}, ${heat(0.5)}, ${heat(1)})` }} />
              <span className="tabular">{(range.max * 100).toFixed(0)}%</span>
              <span className="ml-2 inline-flex items-center gap-1"><span className="size-2.5 rounded-[2px] outline outline-2 outline-white" /> best</span>
              <span className="inline-flex items-center gap-1"><span className="size-2.5 rounded-[2px] outline outline-2 outline-primary" /> current</span>
            </span>
          </div>
        </div>
        <div>
          <div className="mb-2 text-[12px] font-medium uppercase tracking-[0.12em] text-muted-foreground">Top 10</div>
          <div className="overflow-hidden rounded-xl border">
            <table className="w-full text-[12.5px]">
              <thead className="bg-surface text-muted-foreground"><tr><th className="px-3 py-2 text-left font-medium">LOW</th><th className="px-3 py-2 text-left font-medium">HIGH</th><th className="px-3 py-2 text-right font-medium">Accuracy</th></tr></thead>
              <tbody>
                {top.map((c, i) => (
                  <tr key={i} className="border-t"><td className="px-3 py-1.5 tabular">{c.low_max}%</td><td className="px-3 py-1.5 tabular">{c.high_min}%</td><td className="px-3 py-1.5 text-right tabular">{(c.accuracy * 100).toFixed(1)}%</td></tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      </CardBody>
    </Card>
  );
}

function WindowsTable({ data }: { data: EvalResult }) {
  const [open, setOpen] = useState(false);
  const download = () => {
    const csv = "start_s,end_s,truth,predicted,seconds,mean_occupancy\n" + data.windows.map((w) => [w.start_s, w.end_s, w.truth, w.predicted ?? "", w.seconds, w.mean_occupancy ?? ""].join(",")).join("\n");
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" })); a.download = `${data.run.id}_windows.csv`; a.click();
  };
  const wrong = data.windows.filter((w) => w.predicted && w.predicted !== w.truth).length;
  return (
    <Card>
      <CardHeader icon={<FileSpreadsheet />} title="Window by window" description={`${data.windows.length} labelled windows, ${wrong} predicted wrong.`}
        action={<div className="flex gap-2"><Button size="sm" variant="secondary" onClick={download}><Download /> CSV</Button>
          <Button size="sm" variant="ghost" onClick={() => setOpen((o) => !o)}>{open ? "Hide" : "Show"}</Button></div>} />
      <AnimatePresence initial={false}>
        {open && (
          <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
            <div className="scrollbar-thin m-5 mt-4 max-h-96 overflow-auto rounded-xl border">
              <table className="w-full text-[12.5px]">
                <thead className="sticky top-0 bg-surface text-muted-foreground"><tr>
                  {["Window", "Truth", "Predicted", "Seconds", "Mean occupancy"].map((h) => <th key={h} className="px-3 py-2 text-left font-medium">{h}</th>)}
                </tr></thead>
                <tbody>
                  {data.windows.map((w, i) => (
                    <tr key={i} className={cn("border-t", w.predicted && w.predicted !== w.truth && "bg-high/6")}>
                      <td className="px-3 py-1.5 font-mono tabular">{fmtTime(w.start_s)}-{fmtTime(w.end_s)}</td>
                      <td className="px-3 py-1.5 font-medium" style={{ color: LABEL_VAR[w.truth] }}>{w.truth}</td>
                      <td className="px-3 py-1.5 font-medium" style={{ color: w.predicted ? LABEL_VAR[w.predicted] : undefined }}>{w.predicted ?? "no data"}</td>
                      <td className="px-3 py-1.5 tabular">{w.seconds}</td>
                      <td className="px-3 py-1.5 tabular">{w.mean_occupancy != null ? `${w.mean_occupancy.toFixed(1)}%` : "-"}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </Card>
  );
}

/* ===================================================== ablation tab */
function AblationTab() {
  const qc = useQueryClient();
  const list = useQuery({ queryKey: ["ablations"], queryFn: () => api.get<{ ablations: Ablation[] }>("/api/ablations"), refetchInterval: 10_000 });
  const [name, setName] = useState<string>();
  const [labels, setLabels] = useState<{ file?: string } | null>(null);
  useEffect(() => { if (!name && list.data?.ablations.length) setName(list.data.ablations[0].name); }, [list.data, name]);
  const sel = list.data?.ablations.find((a) => a.name === name);
  const done = sel?.variants.filter((v) => v.done).length ?? 0;
  const table = useQuery({
    queryKey: ["ablation-table", name, labels?.file, done],
    enabled: !!name && done > 0,
    queryFn: () => api.post<{ rows: Record<string, unknown>[]; columns: string[]; thresholds: { low_max: number; high_min: number } }>(`/api/ablations/${name}/table`, { groundtruth: labels?.file }),
  });

  return (
    <div className="space-y-5">
      <div className="grid gap-5 xl:grid-cols-2">
        <Reveal>
          <JobRunner kind="ablation" title="Run an ablation" endpoint="/api/jobs/ablation" cta="Run ablation"
            description="The same clip five times: as configured, then without contrast enhancement, shadow suppression, the adaptive background and smoothing."
            onDone={() => { qc.invalidateQueries({ queryKey: ["ablations"] }); setName(undefined); }} />
        </Reveal>
        <Reveal delay={0.05}>
          <Card className="h-full">
            <CardHeader icon={<Layers />} title="Results" description="Pick an ablation and, optionally, labels for the accuracy columns." />
            <CardBody className="space-y-4">
              <div className="space-y-1.5">
                <FieldLabel>Ablation</FieldLabel>
                <Select value={name} onChange={(v) => setName(v)} placeholder={list.isLoading ? "Loading..." : "No ablation results yet"}
                  options={(list.data?.ablations ?? []).map((a) => ({ value: a.name, label: `${fileName(a.video)}  ·  ${fmtRunId(a.name)}`,
                    description: `${a.variants.filter((v) => v.done).length} of ${a.variants.length} variants finished` }))} />
              </div>
              <LabelPicker value={labels} onChange={(v) => setLabels(v?.file ? { file: v.file } : null)} allowNone />
            </CardBody>
          </Card>
        </Reveal>
      </div>

      {!sel ? (
        <Card><EmptyState icon={<Layers />} title="No ablation results yet">Run one above. It takes about five times as long as one offline evaluation.</EmptyState></Card>
      ) : table.isLoading ? <Skeleton className="h-72" /> : table.data ? (
        <Card>
          <CardHeader icon={<Layers />} title="Ablation table"
            description={`Thresholds of this run: LOW up to ${table.data.thresholds.low_max}%, HIGH from ${table.data.thresholds.high_min}%. ${labels?.file ? "Best sweep accuracy re-tunes the thresholds per variant, because switching a stage off shifts occupancy." : "Choose labels to add accuracy columns."}`} />
          <CardBody>
            <div className="scrollbar-thin overflow-x-auto rounded-xl border">
              <table className="w-full text-[12.5px]">
                <thead className="bg-surface text-muted-foreground"><tr>
                  {table.data.columns.map((c) => <th key={c} className="whitespace-nowrap px-3 py-2 text-left font-medium first-letter:uppercase">{c}</th>)}
                </tr></thead>
                <tbody>
                  {table.data.rows.map((r, i) => (
                    <motion.tr key={i} initial={{ opacity: 0, x: -6 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: i * 0.05 }} className={cn("border-t", i === 0 && "bg-primary/5")}>
                      {table.data!.columns.map((c) => <td key={c} className={cn("whitespace-nowrap px-3 py-2 tabular", c === "variant" && "font-medium")}>{String(r[c] ?? "-")}</td>)}
                    </motion.tr>
                  ))}
                </tbody>
              </table>
            </div>
            {done < sel.variants.length && (
              <p className="mt-3 flex items-center gap-2 text-[12.5px] text-muted-foreground"><Ban className="size-3.5" /> {sel.variants.length - done} variants not finished yet.</p>
            )}
          </CardBody>
        </Card>
      ) : null}
    </div>
  );
}

