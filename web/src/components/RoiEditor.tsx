import { useCallback, useEffect, useRef, useState, type PointerEvent as RPointerEvent } from "react";
import { AnimatePresence, motion } from "motion/react";
import { Eraser, ImageOff, MousePointerClick, RotateCcw, Undo2 } from "lucide-react";
import { cn } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Kbd, Skeleton, Tooltip } from "@/components/ui/primitives";

export type Pt = [number, number];

interface Props {
  image: string | null;
  points: Pt[];
  onChange: (pts: Pt[]) => void;
  onReset?: () => void;
  loading?: boolean;
  error?: string | null;
  /** Optional zone divider: two points of a line splitting the road area in two. */
  divider?: Pt[] | null;
  onDividerChange?: (pts: Pt[]) => void;
  zoneNames?: string[];
  /** More lines with two draggable ends, e.g. the count line. */
  lines?: EditLine[];
}

export interface EditLine { key: string; points: Pt[]; color: string; label: string; onChange: (pts: Pt[]) => void }

/** The infinite line through a and b clipped to the unit square, or null. */
function clipLine(a: Pt, b: Pt): [Pt, Pt] | null {
  const dx = b[0] - a[0], dy = b[1] - a[1];
  const hits: Pt[] = [];
  const add = (t: number) => {
    const x = a[0] + t * dx, y = a[1] + t * dy;
    if (x >= -1e-9 && x <= 1 + 1e-9 && y >= -1e-9 && y <= 1 + 1e-9) hits.push([x, y]);
  };
  if (Math.abs(dx) > 1e-9) { add(-a[0] / dx); add((1 - a[0]) / dx); }
  if (Math.abs(dy) > 1e-9) { add(-a[1] / dy); add((1 - a[1]) / dy); }
  if (hits.length < 2) return null;
  hits.sort((p, q) => (p[0] - q[0]) * dx + (p[1] - q[1]) * dy);
  return [hits[0], hits[hits.length - 1]];
}

/**
 * Road-area polygon editor on top of a frame. Coordinates are fractions of
 * the image (0..1), as config.json stores them. Click to add a corner, drag
 * to move, click a "+" between two corners to insert one, double-click or
 * right-click a corner to delete it, Ctrl+Z to undo.
 */
export function RoiEditor({ image, points, onChange, onReset, loading, error, divider, onDividerChange, zoneNames, lines }: Props) {
  const box = useRef<HTMLDivElement>(null);
  const [ratio, setRatio] = useState(16 / 9);
  const [drag, setDrag] = useState<number | null>(null);
  const [dragDiv, setDragDiv] = useState<number | null>(null);
  const [dragLine, setDragLine] = useState<{ key: string; i: number } | null>(null);
  const [hover, setHover] = useState<number | null>(null);
  const undo = useRef<Pt[][]>([]);

  const commit = useCallback((next: Pt[]) => {
    undo.current.push(points);
    if (undo.current.length > 100) undo.current.shift();
    onChange(next);
  }, [points, onChange]);

  const undoLast = useCallback(() => {
    const prev = undo.current.pop();
    if (prev) onChange(prev);
  }, [onChange]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "z" && !(e.target instanceof HTMLInputElement)) {
        e.preventDefault();
        undoLast();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [undoLast]);

  const toFrac = (e: { clientX: number; clientY: number }): Pt => {
    const r = box.current!.getBoundingClientRect();
    const x = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
    const y = Math.max(0, Math.min(1, (e.clientY - r.top) / r.height));
    return [Math.round(x * 10000) / 10000, Math.round(y * 10000) / 10000];
  };

  const onSurfaceDown = (e: RPointerEvent) => {
    if (e.button !== 0 || drag != null) return;
    commit([...points, toFrac(e)]);
  };

  const startDrag = (i: number) => (e: RPointerEvent) => {
    e.stopPropagation();
    if (e.button !== 0) return;
    (e.target as Element).setPointerCapture(e.pointerId);
    undo.current.push(points);
    setDrag(i);
  };
  const onMove = (e: RPointerEvent) => {
    if (dragLine) {
      const l = lines?.find((x) => x.key === dragLine.key);
      if (l) { const next = l.points.slice(); next[dragLine.i] = toFrac(e); l.onChange(next); }
      return;
    }
    if (dragDiv != null && divider && onDividerChange) {
      const next = divider.slice();
      next[dragDiv] = toFrac(e);
      onDividerChange(next);
      return;
    }
    if (drag == null) return;
    const next = points.slice();
    next[drag] = toFrac(e);
    onChange(next);
  };
  const endDrag = () => { setDrag(null); setDragDiv(null); setDragLine(null); };
  const startLineDrag = (key: string, i: number) => (e: RPointerEvent) => {
    e.stopPropagation();
    if (e.button !== 0) return;
    (e.target as Element).setPointerCapture(e.pointerId);
    setDragLine({ key, i });
  };
  const startDividerDrag = (i: number) => (e: RPointerEvent) => {
    e.stopPropagation();
    if (e.button !== 0) return;
    (e.target as Element).setPointerCapture(e.pointerId);
    setDragDiv(i);
  };
  const divLine = divider && divider.length === 2 ? clipLine(divider[0], divider[1]) : null;
  // label positions: a little to each side of the divider's midpoint, perpendicular to it
  const zoneLabels = (() => {
    if (!divider || divider.length !== 2 || !zoneNames) return [];
    const [a, b] = divider;
    const mx = (a[0] + b[0]) / 2, my = (a[1] + b[1]) / 2;
    let nx = -(b[1] - a[1]), ny = b[0] - a[0];
    const len = Math.hypot(nx, ny) || 1;
    nx /= len; ny /= len;
    if (nx > 0) { nx = -nx; ny = -ny; }              // first label on the left
    const off = 0.14;
    return [
      { name: zoneNames[0], x: mx + nx * off, y: my + ny * off },
      { name: zoneNames[1], x: mx - nx * off, y: my - ny * off },
    ].map((l) => ({ ...l, x: Math.max(0.06, Math.min(0.94, l.x)), y: Math.max(0.06, Math.min(0.94, l.y)) }));
  })();

  const remove = (i: number) => commit(points.filter((_, k) => k !== i));
  const insert = (i: number) => {
    const a = points[i], b = points[(i + 1) % points.length];
    const next = points.slice();
    next.splice(i + 1, 0, [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]);
    commit(next);
  };

  const closed = points.length >= 3;
  const path = points.map((p) => `${p[0]},${p[1]}`).join(" ");

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-1.5">
          <Button size="sm" variant="secondary" onClick={undoLast} disabled={!undo.current.length}><Undo2 /> Undo</Button>
          <Button size="sm" variant="secondary" onClick={() => commit([])} disabled={!points.length}><Eraser /> Clear</Button>
          {onReset && <Button size="sm" variant="ghost" onClick={() => { undo.current.push(points); onReset(); }}><RotateCcw /> Reset to saved</Button>}
        </div>
        <div className="flex items-center gap-3 text-[12px] text-muted-foreground">
          <span className={cn("rounded-full border px-2 py-0.5 tabular font-medium", closed ? "border-low/30 text-low" : "text-medium border-medium/30")}>
            {points.length} {points.length === 1 ? "point" : "points"}
          </span>
          <span className="hidden items-center gap-1 lg:flex"><Kbd>Ctrl</Kbd>+<Kbd>Z</Kbd> undo</span>
        </div>
      </div>

      <div ref={box} className="relative w-full" style={{ aspectRatio: ratio }}
        onPointerMove={onMove} onPointerUp={endDrag} onContextMenu={(e) => e.preventDefault()}>
        {/* the frame and polygon are clipped to the rounded box; the handles are not, so corners on the edge stay whole */}
        <div className="absolute inset-0 overflow-hidden rounded-xl border bg-black">
        {image ? (
          <img src={image} alt="Frame for drawing the road area" draggable={false}
            onLoad={(e) => { const im = e.currentTarget; if (im.naturalWidth) setRatio(im.naturalWidth / im.naturalHeight); }}
            className="absolute inset-0 size-full select-none object-fill" />
        ) : loading ? <Skeleton className="absolute inset-0 rounded-none" /> : (
          <div className="absolute inset-0 grid place-items-center text-center text-[13px] text-muted-foreground">
            <div className="flex flex-col items-center gap-2"><ImageOff className="size-5" />{error ?? "No frame to draw on yet."}</div>
          </div>
        )}

        {image && (
          <svg className="absolute inset-0 size-full cursor-crosshair" viewBox="0 0 1 1" preserveAspectRatio="none" onPointerDown={onSurfaceDown}>
            <defs>
              <linearGradient id="roi-fill" x1="0" y1="0" x2="1" y2="1">
                <stop offset="0" stopColor="var(--brand-from)" stopOpacity="0.28" />
                <stop offset="1" stopColor="var(--brand-to)" stopOpacity="0.16" />
              </linearGradient>
            </defs>
            {closed && <polygon points={path} fill="url(#roi-fill)" />}
            {points.length >= 2 && (
              <polyline points={closed ? `${path} ${points[0][0]},${points[0][1]}` : path} fill="none"
                stroke="var(--brand-to)" strokeWidth={2} vectorEffect="non-scaling-stroke" strokeLinejoin="round" />
            )}
          </svg>
        )}
        </div>

        {/* handles in pixel space so they stay round on any aspect ratio */}
        {image && closed && drag == null && points.map((p, i) => {
          const q = points[(i + 1) % points.length];
          return (
            <Tooltip key={`m${i}`} content="Insert a corner here">
              <button type="button" onPointerDown={(e) => { e.stopPropagation(); insert(i); }}
                className="absolute z-10 grid size-5 -translate-x-1/2 -translate-y-1/2 place-items-center rounded-full border border-white/40 bg-black/50 text-[13px] leading-none text-white opacity-0 backdrop-blur transition-opacity hover:opacity-100 focus-visible:opacity-100 [div:hover>&]:opacity-60"
                style={{ left: `${((p[0] + q[0]) / 2) * 100}%`, top: `${((p[1] + q[1]) / 2) * 100}%` }} aria-label="Insert a corner">
                +
              </button>
            </Tooltip>
          );
        })}
        <AnimatePresence>
          {image && points.map((p, i) => (
            <motion.button key={i} type="button"
              initial={{ scale: 0 }} animate={{ scale: drag === i ? 1.25 : 1 }} exit={{ scale: 0 }}
              transition={{ type: "spring", stiffness: 500, damping: 28 }}
              onPointerDown={startDrag(i)} onDoubleClick={(e) => { e.stopPropagation(); remove(i); }}
              onContextMenu={(e) => { e.preventDefault(); e.stopPropagation(); remove(i); }}
              onPointerEnter={() => setHover(i)} onPointerLeave={() => setHover(null)}
              className="absolute z-20 grid size-6 -translate-x-1/2 -translate-y-1/2 cursor-grab place-items-center rounded-full border-2 border-white bg-gradient-to-br from-brand-from to-brand-to text-[10px] font-bold text-white shadow-[0_2px_10px_rgb(0_0_0/0.5)] active:cursor-grabbing"
              style={{ left: `${p[0] * 100}%`, top: `${p[1] * 100}%` }}
              aria-label={`Corner ${i + 1}`}>
              {i + 1}
              {hover === i && drag == null && (
                <span className="pointer-events-none absolute left-1/2 top-full mt-1.5 -translate-x-1/2 whitespace-nowrap rounded-md bg-black/80 px-2 py-1 text-[10.5px] font-medium">
                  Drag to move, double-click to delete
                </span>
              )}
            </motion.button>
          ))}
        </AnimatePresence>

        {image && divLine && (
          <svg className="pointer-events-none absolute inset-0 z-[15] size-full" viewBox="0 0 1 1" preserveAspectRatio="none">
            <line x1={divLine[0][0]} y1={divLine[0][1]} x2={divLine[1][0]} y2={divLine[1][1]}
              stroke="var(--medium)" strokeWidth={2} strokeDasharray="7 5" vectorEffect="non-scaling-stroke" />
          </svg>
        )}
        {image && divider && divider.length === 2 && zoneLabels.map((l, i) => (
          <span key={`zl${i}`} className="pointer-events-none absolute z-[16] -translate-x-1/2 -translate-y-1/2 rounded-full bg-black/65 px-2.5 py-1 text-[11px] font-medium text-white backdrop-blur-md"
            style={{ left: `${l.x * 100}%`, top: `${l.y * 100}%` }}>{l.name}</span>
        ))}
        {image && divider && divider.length === 2 && divider.map((p, i) => (
          <motion.button key={`d${i}`} type="button" initial={{ scale: 0 }} animate={{ scale: dragDiv === i ? 1.25 : 1 }}
            onPointerDown={startDividerDrag(i)}
            className="absolute z-30 size-5 -translate-x-1/2 -translate-y-1/2 cursor-grab rounded-[5px] border-2 border-white bg-medium shadow-[0_2px_10px_rgb(0_0_0/0.5)] active:cursor-grabbing"
            style={{ left: `${p[0] * 100}%`, top: `${p[1] * 100}%` }} aria-label={`Divider point ${i + 1}`} />
        ))}

        {image && lines?.map((l) => {
          const seg = l.points.length === 2 ? clipLine(l.points[0], l.points[1]) : null;
          const mid = l.points.length === 2 ? [(l.points[0][0] + l.points[1][0]) / 2, (l.points[0][1] + l.points[1][1]) / 2] : null;
          return (
            <div key={l.key}>
              {seg && (
                <svg className="pointer-events-none absolute inset-0 z-[15] size-full" viewBox="0 0 1 1" preserveAspectRatio="none">
                  <line x1={seg[0][0]} y1={seg[0][1]} x2={seg[1][0]} y2={seg[1][1]} stroke={l.color} strokeWidth={2.5}
                    strokeDasharray="10 5" vectorEffect="non-scaling-stroke" />
                </svg>
              )}
              {mid && (
                <span className="pointer-events-none absolute z-[16] -translate-x-1/2 -translate-y-[160%] rounded-full bg-black/65 px-2.5 py-1 text-[11px] font-medium text-white backdrop-blur-md"
                  style={{ left: `${mid[0] * 100}%`, top: `${mid[1] * 100}%` }}>{l.label}</span>
              )}
              {l.points.map((p, i) => (
                <motion.button key={i} type="button" initial={{ scale: 0 }}
                  animate={{ scale: dragLine?.key === l.key && dragLine.i === i ? 1.25 : 1 }}
                  onPointerDown={startLineDrag(l.key, i)}
                  className="absolute z-30 size-[18px] -translate-x-1/2 -translate-y-1/2 cursor-grab rounded-full border-[3px] bg-white shadow-[0_2px_10px_rgb(0_0_0/0.5)] active:cursor-grabbing"
                  style={{ left: `${p[0] * 100}%`, top: `${p[1] * 100}%`, borderColor: l.color }}
                  aria-label={`${l.label} point ${i + 1}`} />
              ))}
            </div>
          );
        })}

        {image && points.length === 0 && (
          <div className="pointer-events-none absolute inset-0 grid place-items-center">
            <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }}
              className="flex items-center gap-2 rounded-full bg-black/60 px-4 py-2 text-[13px] text-white backdrop-blur-md">
              <MousePointerClick className="size-4" /> Click the corners of the road, in order
            </motion.div>
          </div>
        )}
      </div>
      {!closed && image && points.length > 0 && (
        <p className="text-[12.5px] text-medium">Add at least {3 - points.length} more {3 - points.length === 1 ? "corner" : "corners"} to close the road area.</p>
      )}
    </div>
  );
}
