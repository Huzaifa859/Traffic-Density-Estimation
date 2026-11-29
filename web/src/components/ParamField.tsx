import { useEffect, useState } from "react";
import { motion } from "motion/react";
import { cn } from "@/lib/utils";
import type { Param } from "@/lib/types";
import { InfoTip } from "@/components/ui/primitives";
import { Segmented, Select, Slider, Switch } from "@/components/ui/controls";

function decimals(step: number) {
  const s = String(step);
  return s.includes(".") ? s.split(".")[1].length : 0;
}

/** One tunable from the schema: slider + exact number, switch or choice. */
export function ParamField({ param, value, saved, onChange }: {
  param: Param; value: unknown; saved: unknown; onChange: (v: unknown) => void;
}) {
  const changed = JSON.stringify(value) !== JSON.stringify(saved);
  const id = `p-${param.section}-${param.key}`;
  return (
    <div className="group relative grid grid-cols-1 items-center gap-x-6 gap-y-2 py-3 sm:grid-cols-[minmax(0,1fr)_minmax(0,1.15fr)]">
      <div className="flex min-w-0 items-center gap-2">
        {changed && <motion.span layoutId={undefined} initial={{ scale: 0 }} animate={{ scale: 1 }} className="size-1.5 shrink-0 rounded-full bg-primary" title="Changed, not saved yet" />}
        <label htmlFor={id} className="text-[13px] leading-snug text-foreground/90">{param.label}</label>
        {param.help && <InfoTip text={param.help} />}
        {param.extension && (
          <span className="shrink-0 rounded-md border border-primary/25 bg-primary/10 px-1.5 py-px text-[10px] font-medium uppercase tracking-wide text-primary">Extension</span>
        )}
      </div>
      <div className="flex min-w-0 items-center justify-end">
        <Control id={id} param={param} value={value} onChange={onChange} />
      </div>
    </div>
  );
}

function Control({ id, param, value, onChange }: { id: string; param: Param; value: unknown; onChange: (v: unknown) => void }) {
  if (param.kind === "bool") return <Switch id={id} checked={!!value} onChange={onChange} />;
  if (param.kind === "choice") {
    const opts = param.choices.map((c) => ({ value: String(c), label: String(c) }));
    const set = (v: string) => onChange(typeof param.choices[0] === "number" ? Number(v) : v);
    return opts.length <= 4
      ? <Segmented layoutId={`seg-${id}`} value={String(value)} onChange={set} options={opts} />
      : <Select value={String(value)} onChange={set} options={opts} className="w-48" />;
  }
  return <NumberControl id={id} param={param} value={Number(value)} onChange={onChange} />;
}

function NumberControl({ id, param, value, onChange }: { id: string; param: Param; value: number; onChange: (v: unknown) => void }) {
  const digits = decimals(param.step);
  const [text, setText] = useState(String(value));
  useEffect(() => setText(String(value)), [value]);
  const clamp = (v: number) => {
    const r = Math.round(v / param.step) * param.step;
    return Number(Math.max(param.min, Math.min(param.max, r)).toFixed(digits));
  };
  const commitText = (raw: string) => {          // the field's own value, not the last render's
    const v = Number(raw);
    if (raw.trim() === "" || Number.isNaN(v)) { setText(String(value)); return; }
    const c = clamp(v);
    setText(String(c));
    if (c !== value) onChange(param.kind === "int" ? Math.round(c) : c);
  };
  return (
    <div className="flex w-full max-w-[340px] items-center gap-3">
      <Slider value={Number.isFinite(value) ? value : param.min} min={param.min} max={param.max} step={param.step}
        onChange={(v) => onChange(param.kind === "int" ? Math.round(v) : Number(v.toFixed(digits)))} />
      <input id={id} inputMode="decimal" value={text} onChange={(e) => setText(e.target.value)} onBlur={(e) => commitText(e.currentTarget.value)}
        onKeyDown={(e) => { if (e.key === "Enter") (e.target as HTMLInputElement).blur(); }}
        className={cn("h-8 w-20 shrink-0 rounded-md border bg-surface px-2 text-right font-mono text-[12.5px] tabular outline-none",
          "focus:border-ring focus:shadow-[0_0_0_3px_color-mix(in_oklch,var(--ring)_22%,transparent)]")} />
    </div>
  );
}
