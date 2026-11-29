/** mm:ss, or h:mm:ss from one hour. */
export function fmtTime(sec: number | null | undefined): string {
  const s = Math.max(0, Math.round(Number(sec) || 0));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const x = s % 60;
  return h ? `${h}:${String(m).padStart(2, "0")}:${String(x).padStart(2, "0")}` : `${m}:${String(x).padStart(2, "0")}`;
}

export function fmtPct(v: number | null | undefined, digits = 1): string {
  return v == null || Number.isNaN(v) ? "-" : `${v.toFixed(digits)}%`;
}

export function fmtNum(v: number | null | undefined, digits = 0): string {
  return v == null || Number.isNaN(v) ? "-" : v.toLocaleString(undefined, { maximumFractionDigits: digits, minimumFractionDigits: digits });
}

/** "20261129_052655" -> "29 Nov 2026, 05:26" */
export function fmtRunId(id: string): string {
  const m = /^(?:eval_.*_|ablation_.*_)?(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})$/.exec(id);
  if (!m) return id;
  const d = new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]);
  return d.toLocaleString(undefined, { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
}

export function fileName(path: string): string {
  return path.split(/[\/]/).pop() || path;
}

/** Round axis ticks (0, 5, 10... or 0, 10, 20...) covering at least `top`. */
export function niceTicks(top: number): { max: number; ticks: number[] } {
  const t = Math.max(1, top);
  const step = t <= 20 ? 5 : t <= 50 ? 10 : t <= 100 ? 20 : 25;
  const max = Math.ceil(t / step) * step;
  return { max, ticks: Array.from({ length: max / step + 1 }, (_, i) => i * step) };
}
