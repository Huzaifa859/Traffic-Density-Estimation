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
}

/**
 * Road-area polygon editor on top of a frame. Coordinates are fractions of
 * the image (0..1), as config.json stores them. Click to add a corner, drag
 * to move, click a "+" between two corners to insert one, double-click or
 * right-click a corner to delete it, Ctrl+Z to undo.
 */
export function RoiEditor({ image, points, onChange, onReset, loading, error }: Props) {
  const box = useRef<HTMLDivElement>(null);
  const [ratio, setRatio] = useState(16 / 9);
  const [drag, setDrag] = useState<number | null>(null);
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
    if (drag == null) return;
    const next = points.slice();
    next[drag] = toFrac(e);
    onChange(next);
  };
  const endDrag = () => setDrag(null);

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
