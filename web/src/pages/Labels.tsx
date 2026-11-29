import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Link } from "react-router";
import { AnimatePresence, motion } from "motion/react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { ArrowLeft, ArrowRight, CheckCircle2, FastForward, FlaskConical, Info, RotateCcw, SkipForward, Tags, Users } from "lucide-react";
import { toast } from "sonner";
import { api } from "@/lib/api";
import { fmtTime, fileName } from "@/lib/format";
import { cn } from "@/lib/utils";
import type { Label, Video } from "@/lib/types";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardHeader, FieldLabel, Input, Kbd, Reveal, Skeleton } from "@/components/ui/primitives";
import { Segmented, Select } from "@/components/ui/controls";
import { Banner, EmptyState } from "@/components/ui/status";

const WINDOW_S = 5;                       // SPEC 10: 5-second windows
const LABELS: Label[] = ["LOW", "MEDIUM", "HIGH"];
const TONE: Record<Label, { bg: string; text: string; ring: string; cell: string }> = {
  LOW: { bg: "bg-low/12 hover:bg-low/20", text: "text-low", ring: "ring-low", cell: "bg-low" },
  MEDIUM: { bg: "bg-medium/12 hover:bg-medium/20", text: "text-medium", ring: "ring-medium", cell: "bg-medium" },
  HIGH: { bg: "bg-high/12 hover:bg-high/20", text: "text-high", ring: "ring-high", cell: "bg-high" },
};
const GUIDE: Record<Label, string> = {
  LOW: "Free-flowing: clear gaps of several car lengths, vehicles move at full speed, most lanes partly empty.",
  MEDIUM: "Steady stream: vehicles close together in most lanes but still moving freely at speed.",
  HIGH: "Dense: little space between vehicles, slowing or queueing, lanes full.",
};

interface LabelsResponse { file: string; exists: boolean; windows: { start_s: number; end_s: number; label: Label }[]; labellers: string[]; final_exists: boolean }
interface Agreement {
  labellers: string[]; ready: boolean; common?: number; agree?: number; agreement?: number; kappa?: number | null;
  disagreements?: { start_s: number; end_s: number; a: Label; b: Label }[];
  agreed?: { start_s: number; end_s: number; label: Label }[];
}

export default function Labels() {
  const qc = useQueryClient();
  const videos = useQuery({ queryKey: ["videos"], queryFn: () => api.get<{ videos: Video[] }>("/api/videos") });
  const [video, setVideo] = useState<string>();
  const [mode, setMode] = useState<"final" | "labeller">("final");
  const [name, setName] = useState(() => localStorage.getItem("labeller") ?? "");
  const labeller = mode === "labeller" && name.trim() ? name.trim() : null;
  useEffect(() => { if (!video && videos.data?.videos.length) setVideo(videos.data.videos[0].path); }, [videos.data, video]);
  useEffect(() => { localStorage.setItem("labeller", name); }, [name]);

  const meta = videos.data?.videos.find((v) => v.path === video);
  const [duration, setDuration] = useState<number | null>(null);
  useEffect(() => { setDuration(meta?.duration_s ?? null); }, [meta]);
  const count = duration ? Math.floor(duration / WINDOW_S) : 0;

  const [labels, setLabels] = useState<Map<number, Label>>(new Map());
  const [index, setIndex] = useState(0);
  const [loaded, setLoaded] = useState<string | null>(null);
  const [saveState, setSaveState] = useState<"idle" | "saving" | "saved" | "error">("idle");
  const loadKey = `${video}|${labeller ?? ""}`;

  // load existing labels for this clip / labeller
  useEffect(() => {
    if (!video || (mode === "labeller" && !labeller)) return;
    let cancelled = false;
    api.get<LabelsResponse>(`/api/labels?video=${encodeURIComponent(video)}${labeller ? `&labeller=${encodeURIComponent(labeller)}` : ""}`)
      .then((r) => {
        if (cancelled) return;
        const m = new Map<number, Label>();
        r.windows.forEach((w) => m.set(Math.round(w.start_s / WINDOW_S), w.label));
        setLabels(m);
        const firstOpen = [...Array(Math.max(count, 1)).keys()].find((i) => !m.has(i));
        setIndex(firstOpen ?? 0);
        setLoaded(loadKey);
        setSaveState("idle");
      })
      .catch((e) => toast.error(e.message));
    return () => { cancelled = true; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [loadKey, count]);

  // autosave shortly after each change
  const dirty = useRef(false);
  useEffect(() => {
    if (!dirty.current || loaded !== loadKey || !video) return;
    setSaveState("saving");
    const t = window.setTimeout(() => {
      const windows = [...labels.entries()].sort((a, b) => a[0] - b[0])
        .map(([i, label]) => ({ start_s: i * WINDOW_S, end_s: (i + 1) * WINDOW_S, label }));
      api.put("/api/labels", { video, labeller, windows })
        .then(() => { setSaveState("saved"); dirty.current = false; qc.invalidateQueries({ queryKey: ["groundtruth"] }); qc.invalidateQueries({ queryKey: ["agreement"] }); })
        .catch((e) => { setSaveState("error"); toast.error(e.message); });
    }, 500);
    return () => window.clearTimeout(t);
  }, [labels, loaded, loadKey, video, labeller, qc]);

  const [autoAdvance, setAutoAdvance] = useState(true);
  const setLabel = useCallback((lab: Label) => {
    dirty.current = true;
    setLabels((m) => { const n = new Map(m); n.set(index, lab); return n; });
    if (autoAdvance) setIndex((i) => Math.min(count - 1, i + 1));
  }, [index, autoAdvance, count]);
  const nextOpen = useCallback(() => {
    for (let k = 1; k <= count; k++) {
      const i = (index + k) % count;
      if (!labels.has(i)) { setIndex(i); return; }
    }
    toast.success("Every window is labelled.");
  }, [index, count, labels]);

  const videoRef = useRef<HTMLVideoElement>(null);
  const [rate, setRate] = useState<"1" | "2">("1");
  const replay = useCallback(() => {
    const v = videoRef.current;
    if (!v) return;
    v.currentTime = index * WINDOW_S;
    v.play().catch(() => {});
  }, [index]);
  useEffect(() => { replay(); }, [index, video, replay]);
  useEffect(() => { if (videoRef.current) videoRef.current.playbackRate = Number(rate); }, [rate]);

  // keyboard: 1/2/3 label, arrows move, N next unlabelled, space replays
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement || e.ctrlKey || e.metaKey || e.altKey) return;
      if (e.key === "1" || e.key === "2" || e.key === "3") { e.preventDefault(); setLabel(LABELS[Number(e.key) - 1]); }
      else if (e.key === "ArrowRight") { e.preventDefault(); setIndex((i) => Math.min(count - 1, i + 1)); }
      else if (e.key === "ArrowLeft") { e.preventDefault(); setIndex((i) => Math.max(0, i - 1)); }
      else if (e.key.toLowerCase() === "n") { e.preventDefault(); nextOpen(); }
      else if (e.key === " ") { e.preventDefault(); replay(); }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [setLabel, count, nextOpen, replay]);

  const done = labels.size;
  const dist = useMemo(() => LABELS.map((l) => [...labels.values()].filter((x) => x === l).length), [labels]);
  const current = labels.get(index);

  if (videos.isLoading) return <Skeleton className="h-[600px]" />;
  if (!videos.data?.videos.length) {
    return <Card><EmptyState icon={<Tags />} title="No videos to label">Copy traffic videos into <span className="font-mono text-foreground">data/videos</span> first.</EmptyState></Card>;
  }

  return (
    <div className="space-y-5">
      <Reveal>
        <Card className="flex flex-wrap items-end gap-4 p-4">
          <div className="min-w-[260px] flex-1 space-y-1.5">
            <FieldLabel>Clip</FieldLabel>
            <Select value={video} onChange={(v) => setVideo(v)}
              options={videos.data.videos.map((v) => ({ value: v.path, label: v.name, description: v.duration_s ? `${fmtTime(v.duration_s)}  ·  ${Math.floor(v.duration_s / WINDOW_S)} windows` : undefined }))} />
          </div>
          <div className="space-y-1.5">
            <FieldLabel hint="The spec suggests two people label the same clip separately, then settle the windows where they disagree. Use 'As a labeller' with your name for that; otherwise label the final file directly.">Labelling</FieldLabel>
            <Segmented layoutId="label-mode" value={mode} onChange={setMode}
              options={[{ value: "final", label: "Final labels" }, { value: "labeller", label: "As a labeller" }]} />
          </div>
          {mode === "labeller" && (
            <div className="w-48 space-y-1.5">
              <FieldLabel>Your name</FieldLabel>
              <Input value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. Ali" maxLength={30} />
            </div>
          )}
        </Card>
      </Reveal>

      {mode === "labeller" && !labeller ? (
        <Banner tone="info">Enter your name to start; your labels are saved as your own file.</Banner>
      ) : (
        <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
          <Reveal delay={0.05} className="space-y-5">
            <Card className="overflow-hidden p-0">
              <div className="relative aspect-video bg-black">
                {video && (
                  <video ref={videoRef} key={video} src={`/api/videos/file?path=${encodeURIComponent(video)}`} muted playsInline
                    className="absolute inset-0 size-full object-contain"
                    onLoadedMetadata={(e) => { const d = e.currentTarget.duration; if (Number.isFinite(d)) setDuration(d); replay(); }}
                    onTimeUpdate={(e) => { const v = e.currentTarget; if (v.currentTime >= (index + 1) * WINDOW_S - 0.04 || v.currentTime < index * WINDOW_S - 0.5) { v.currentTime = index * WINDOW_S; } }}
                    onError={() => toast.error("The browser cannot play this video file. MP4 (H.264) and WebM play everywhere.")} />
                )}
                <div className="pointer-events-none absolute inset-x-0 top-0 flex items-center justify-between bg-gradient-to-b from-black/60 to-transparent p-3">
                  <span className="rounded-full bg-black/50 px-2.5 py-1 font-mono text-[12px] text-white backdrop-blur-md">
                    Window {index + 1} of {count || "-"}  ·  {fmtTime(index * WINDOW_S)}-{fmtTime((index + 1) * WINDOW_S)}
                  </span>
                  <AnimatePresence mode="wait">
                    {current && (
                      <motion.span key={current} initial={{ opacity: 0, y: -4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }}
                        className={cn("rounded-full bg-black/60 px-2.5 py-1 text-[12px] font-semibold backdrop-blur-md", TONE[current].text)}>
                        {current}
                      </motion.span>
                    )}
                  </AnimatePresence>
                </div>
              </div>
              <div className="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
                <div className="flex items-center gap-1.5">
                  <Button size="sm" variant="secondary" onClick={() => setIndex((i) => Math.max(0, i - 1))} disabled={index === 0}><ArrowLeft /> Previous</Button>
                  <Button size="sm" variant="secondary" onClick={() => setIndex((i) => Math.min(count - 1, i + 1))} disabled={index >= count - 1}>Next <ArrowRight /></Button>
                  <Button size="sm" variant="ghost" onClick={nextOpen}><SkipForward /> Next unlabelled</Button>
                  <Button size="sm" variant="ghost" onClick={replay}><RotateCcw /> Replay</Button>
                </div>
                <div className="flex items-center gap-3">
                  <label className="flex items-center gap-2 text-[12.5px] text-muted-foreground">
                    <input type="checkbox" checked={autoAdvance} onChange={(e) => setAutoAdvance(e.target.checked)} className="accent-[var(--primary)]" />
                    Move on after labelling
                  </label>
                  <Segmented layoutId="rate" value={rate} onChange={setRate} options={[{ value: "1", label: "1x" }, { value: "2", label: <span className="flex items-center gap-1"><FastForward className="size-3.5" />2x</span> }]} />
                </div>
              </div>
            </Card>

            <div className="grid grid-cols-3 gap-3">
              {LABELS.map((l, i) => (
                <motion.button key={l} type="button" whileTap={{ scale: 0.97 }} onClick={() => setLabel(l)}
                  className={cn("group rounded-2xl border p-4 text-left transition-colors", TONE[l].bg, current === l && `ring-2 ${TONE[l].ring}`)}>
                  <div className="flex items-center justify-between">
                    <span className={cn("text-xl font-semibold tracking-tight", TONE[l].text)}>{l}</span>
                    <Kbd>{i + 1}</Kbd>
                  </div>
                  <p className="mt-1.5 text-[12.5px] leading-relaxed text-muted-foreground">{GUIDE[l]}</p>
                </motion.button>
              ))}
            </div>

            <Card>
              <CardHeader title="Timeline" description="Every 5-second window of the clip. Click one to jump to it." />
              <CardBody className="pt-3">
                <div className="flex flex-wrap gap-[3px]">
                  {Array.from({ length: count }, (_, i) => {
                    const l = labels.get(i);
                    return (
                      <button key={i} type="button" onClick={() => setIndex(i)} title={`${fmtTime(i * WINDOW_S)}${l ? `  ${l}` : ""}`}
                        className={cn("h-4 w-[10px] rounded-[2px] transition-transform hover:scale-125", l ? TONE[l].cell : "bg-surface-2",
                          i === index && "outline outline-2 outline-offset-1 outline-foreground")} />
                    );
                  })}
                </div>
              </CardBody>
            </Card>
          </Reveal>

          <Reveal delay={0.1} className="space-y-4">
            <Card className="p-5">
              <div className="flex items-baseline justify-between">
                <div className="text-[13px] font-medium text-muted-foreground">Progress</div>
                <SaveBadge state={saveState} />
              </div>
              <div className="mt-2 text-3xl font-semibold tracking-tight tabular">{done}<span className="text-lg text-muted-foreground"> / {count}</span></div>
              <div className="mt-3 flex h-2.5 overflow-hidden rounded-full bg-surface-2">
                {LABELS.map((l, i) => (
                  <motion.div key={l} className={TONE[l].cell} initial={false} animate={{ width: count ? `${(dist[i] / count) * 100}%` : 0 }} transition={{ duration: 0.4 }} />
                ))}
              </div>
              <div className="mt-3 grid grid-cols-3 gap-2 text-center text-[12px]">
                {LABELS.map((l, i) => (
                  <div key={l} className="rounded-lg border bg-surface/50 py-2">
                    <div className={cn("font-semibold tabular", TONE[l].text)}>{dist[i]}</div>
                    <div className="text-muted-foreground">{l}</div>
                  </div>
                ))}
              </div>
              <p className="mt-3 text-[12px] leading-relaxed text-muted-foreground">
                Saved to <span className="font-mono text-foreground">data/groundtruth/{video ? fileName(video).replace(/\.[^.]+$/, "") : ""}{labeller ? `__${labeller}` : ""}.csv</span> as you go.
                The spec asks for at least 150 windows across clips, roughly balanced between the three classes.
              </p>
              {mode === "final" && done > 0 && (
                <Link to="/evaluation"><Button variant="secondary" className="mt-3 w-full"><FlaskConical /> Score against these labels</Button></Link>
              )}
            </Card>

            <Card className="p-5">
              <div className="mb-2 flex items-center gap-2 text-[13px] font-medium"><Info className="size-4 text-muted-foreground" /> Keyboard</div>
              <div className="space-y-1.5 text-[12.5px] text-muted-foreground">
                <div className="flex justify-between"><span>Label LOW / MEDIUM / HIGH</span><span className="flex gap-1"><Kbd>1</Kbd><Kbd>2</Kbd><Kbd>3</Kbd></span></div>
                <div className="flex justify-between"><span>Previous / next window</span><span className="flex gap-1"><Kbd>{"←"}</Kbd><Kbd>{"→"}</Kbd></span></div>
                <div className="flex justify-between"><span>Next unlabelled window</span><Kbd>N</Kbd></div>
                <div className="flex justify-between"><span>Replay this window</span><Kbd>Space</Kbd></div>
              </div>
              <p className="mt-3 text-[12px] leading-relaxed text-muted-foreground">
                Judge the traffic you see in the whole road area over the 5 seconds, not a single moment. Skip windows
                where the view is blocked or not traffic (for example an end card).
              </p>
            </Card>

            {video && <AgreementCard video={video} onJump={(s) => setIndex(Math.round(s / WINDOW_S))} />}
          </Reveal>
        </div>
      )}
    </div>
  );
}

function SaveBadge({ state }: { state: "idle" | "saving" | "saved" | "error" }) {
  const text = { idle: "", saving: "Saving...", saved: "Saved", error: "Not saved" }[state];
  return (
    <AnimatePresence mode="wait">
      {text && (
        <motion.span key={state} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}
          className={cn("flex items-center gap-1 text-[12px]", state === "error" ? "text-high" : state === "saved" ? "text-low" : "text-muted-foreground")}>
          {state === "saved" && <CheckCircle2 className="size-3.5" />}{text}
        </motion.span>
      )}
    </AnimatePresence>
  );
}

function AgreementCard({ video, onJump }: { video: string; onJump: (start_s: number) => void }) {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["agreement", video], queryFn: () => api.get<Agreement>(`/api/labels/agreement?video=${encodeURIComponent(video)}`) });
  const [resolved, setResolved] = useState<Record<number, Label>>({});
  const [saving, setSaving] = useState(false);
  useEffect(() => { setResolved({}); }, [video]);
  const a = q.data;
  if (!a || !a.ready) {
    return (
      <Card className="p-5">
        <div className="flex items-center gap-2 text-[13px] font-medium"><Users className="size-4 text-muted-foreground" /> Two labellers</div>
        <p className="mt-1.5 text-[12.5px] leading-relaxed text-muted-foreground">
          {a?.labellers.length === 1 ? `${a.labellers[0]} has labelled this clip. ` : ""}When two people have labelled the clip with
          "As a labeller", their agreement and the windows they disagree on appear here.
        </p>
      </Card>
    );
  }
  const dis = a.disagreements ?? [];
  const allResolved = dis.every((d) => resolved[d.start_s]);
  const saveFinal = async () => {
    setSaving(true);
    try {
      const windows = [...(a.agreed ?? []), ...dis.map((d) => ({ start_s: d.start_s, end_s: d.end_s, label: resolved[d.start_s] }))]
        .sort((x, y) => x.start_s - y.start_s);
      await api.put("/api/labels", { video, labeller: null, windows });
      toast.success("Final labels saved", { description: `${windows.length} windows; the Evaluation page uses them.` });
      qc.invalidateQueries({ queryKey: ["groundtruth"] });
    } catch (e) { toast.error((e as Error).message); } finally { setSaving(false); }
  };
  const kappa = a.kappa ?? 0;
  const kappaText = kappa >= 0.8 ? "almost perfect" : kappa >= 0.6 ? "substantial" : kappa >= 0.4 ? "moderate" : "weak";
  return (
    <Card className="p-5">
      <div className="flex items-center gap-2 text-[13px] font-medium"><Users className="size-4 text-muted-foreground" /> {a.labellers[0]} and {a.labellers[1]}</div>
      <div className="mt-3 grid grid-cols-2 gap-2">
        <div className="rounded-lg border bg-surface/50 p-3"><div className="text-xl font-semibold tabular">{((a.agreement ?? 0) * 100).toFixed(0)}%</div><div className="text-[12px] text-muted-foreground">agree ({a.common} windows)</div></div>
        <div className="rounded-lg border bg-surface/50 p-3"><div className="text-xl font-semibold tabular">{kappa.toFixed(2)}</div><div className="text-[12px] text-muted-foreground">Cohen's kappa, {kappaText}</div></div>
      </div>
      {dis.length > 0 ? (
        <>
          <div className="mt-4 text-[12px] font-medium uppercase tracking-[0.12em] text-muted-foreground">Settle {dis.length} disagreements</div>
          <div className="scrollbar-thin mt-2 max-h-72 space-y-1.5 overflow-y-auto pr-1">
            {dis.map((d) => (
              <div key={d.start_s} className="flex items-center justify-between gap-2 rounded-lg border bg-surface/40 px-2.5 py-1.5 text-[12px]">
                <button type="button" onClick={() => onJump(d.start_s)} className="font-mono text-muted-foreground hover:text-foreground">{fmtTime(d.start_s)}</button>
                <div className="flex gap-1">
                  {LABELS.map((l) => (
                    <button key={l} type="button" onClick={() => setResolved((r) => ({ ...r, [d.start_s]: l }))}
                      className={cn("rounded-md border px-1.5 py-0.5 text-[11px] font-medium", TONE[l].text,
                        resolved[d.start_s] === l ? `ring-1 ${TONE[l].ring} ${TONE[l].bg}` : "opacity-70 hover:opacity-100",
                        (l === d.a || l === d.b) ? "" : "border-dashed")}>
                      {l[0]}{l === d.a ? "¹" : ""}{l === d.b ? "²" : ""}
                    </button>
                  ))}
                </div>
              </div>
            ))}
          </div>
          <p className="mt-2 text-[11.5px] text-muted-foreground">Superscripts: <sup>1</sup> {a.labellers[0]}, <sup>2</sup> {a.labellers[1]}. Click the time to watch the window.</p>
        </>
      ) : <p className="mt-3 text-[12.5px] text-low">No disagreements.</p>}
      <Button variant="primary" className="mt-3 w-full" onClick={saveFinal} loading={saving} disabled={!allResolved}>Save final labels</Button>
    </Card>
  );
}
