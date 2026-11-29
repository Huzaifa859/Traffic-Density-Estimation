import { useEffect, useMemo, useRef, useState, type PointerEvent as RPointerEvent } from "react";
import { motion } from "motion/react";
import { ImageOff } from "lucide-react";
import { cn } from "@/lib/utils";
import { Skeleton } from "@/components/ui/primitives";
import { apply, pointInPolygon, roadGeometry, roadSegment, type P2, type RoadGeometry } from "@/lib/homography";

export interface Calibration {
  enabled: boolean;
  x: number[];
  y: number[];
  width_m: number;
  length_m: number;
  max_distance_m: number;
  height_correction: boolean;
}

const CORNERS = ["Near left", "Near right", "Far right", "Far left"];

/** Round tick spacing for a road of this length (m). */
function tickStep(len: number) {
  for (const s of [5, 10, 20, 25, 50, 100, 200]) if (len / s <= 8) return s;
  return 500;
}

export function useRoadGeometry(calib: Calibration, roi: P2[], aspect: number) {
  return useMemo(() => {
    const pts = calib.x.map((x, i) => [x, calib.y[i]] as P2);
    return roadGeometry(pts, calib.width_m, calib.length_m, calib.max_distance_m, roi, aspect);
  }, [calib.x, calib.y, calib.width_m, calib.length_m, calib.max_distance_m, roi, aspect]);
}

/** Width over height of an image, once it has loaded. */
export function useImageAspect(src: string | null) {
  const [aspect, setAspect] = useState(16 / 9);
  useEffect(() => {
    if (!src) return;
    const im = new Image();
    im.onload = () => { if (im.naturalWidth) setAspect(im.naturalWidth / im.naturalHeight); };
    im.src = src;
  }, [src]);
  return aspect;
}

/**
 * Drag the 4 corners of a road rectangle of known size onto the frame. The
 * grid shows that rectangle repeated over the road (it should follow the
 * lane lines), the red line is the distance limit.
 */
export function CalibrationEditor({ image, roi, calib, geometry, onChange, loading, error }: {
  image: string | null;
  roi: P2[];
  calib: Calibration;
  geometry: RoadGeometry | null;
  onChange: (pts: P2[]) => void;
  loading?: boolean;
  error?: string | null;
}) {
  const box = useRef<HTMLDivElement>(null);
  const [ratio, setRatio] = useState(16 / 9);
  const [drag, setDrag] = useState<number | null>(null);
  const pts = calib.x.map((x, i) => [x, calib.y[i]] as P2);

  const toFrac = (e: { clientX: number; clientY: number }): P2 => {
    const r = box.current!.getBoundingClientRect();
    const x = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
    const y = Math.max(0, Math.min(1, (e.clientY - r.top) / r.height));
    return [Math.round(x * 10000) / 10000, Math.round(y * 10000) / 10000];
  };
  const start = (i: number) => (e: RPointerEvent) => {
    e.stopPropagation();
    if (e.button !== 0) return;
    (e.target as Element).setPointerCapture(e.pointerId);
    setDrag(i);
  };
  const move = (e: RPointerEvent) => {
    if (drag == null) return;
    const next = pts.slice();
    next[drag] = toFrac(e);
    onChange(next);
  };

  // grid lines of the calibration rectangle repeated over the road, and the limit line
  const lines = useMemo(() => {
    if (!geometry) return { grid: [] as [P2, P2][], limit: null as [P2, P2] | null };
    const g = geometry;
    const grid: [P2, P2][] = [];
    const { width_m: W, length_m: L } = calib;
    const pad = 2 * W;
    const u0 = Math.floor((g.uMin - pad) / W) * W, u1 = Math.ceil((g.uMax + pad) / W) * W;
    const v0 = Math.floor(g.vMin / L) * L, v1 = g.vMax;
    for (let u = u0; u <= u1 + 1e-9 && grid.length < 200; u += W) {
      const s = roadSegment(g, [u, v0], [u, v1]);
      if (s) grid.push(s);
    }
    for (let v = v0; v <= v1 + 1e-9 && grid.length < 400; v += L) {
      const s = roadSegment(g, [u0, v], [u1, v]);
      if (s) grid.push(s);
    }
    const limit = calib.max_distance_m > 0 && g.vFar > g.vMax + 1e-6
      ? roadSegment(g, [u0 - 50, g.vMin + calib.max_distance_m], [u1 + 50, g.vMin + calib.max_distance_m]) : null;
    return { grid, limit };
  }, [geometry, calib]);

  const roiPath = roi.map((p) => `${p[0]},${p[1]}`).join(" ");
  const quad = pts.map((p) => `${p[0]},${p[1]}`).join(" ");

  return (
    <div ref={box} className="relative w-full select-none" style={{ aspectRatio: ratio }}
      onPointerMove={move} onPointerUp={() => setDrag(null)}>
      <div className="absolute inset-0 overflow-hidden rounded-xl border bg-black">
        {image ? (
          <img src={image} alt="Frame for the camera calibration" draggable={false}
            onLoad={(e) => { const im = e.currentTarget; if (im.naturalWidth) setRatio(im.naturalWidth / im.naturalHeight); }}
            className="absolute inset-0 size-full object-fill" />
        ) : loading ? <Skeleton className="absolute inset-0 rounded-none" /> : (
          <div className="absolute inset-0 grid place-items-center text-center text-[13px] text-muted-foreground">
            <div className="flex flex-col items-center gap-2"><ImageOff className="size-5" />{error ?? "No frame yet."}</div>
          </div>
        )}
        {image && (
          <svg className="pointer-events-none absolute inset-0 size-full" viewBox="0 0 1 1" preserveAspectRatio="none">
            <defs>
              <clipPath id="calib-roi"><polygon points={roiPath} /></clipPath>
            </defs>
            {roi.length >= 3 && <polygon points={roiPath} fill="none" stroke="white" strokeOpacity={0.55} strokeWidth={1.2}
              strokeDasharray="4 4" vectorEffect="non-scaling-stroke" />}
            <g clipPath="url(#calib-roi)">
              {lines.grid.map(([a, b], i) => (
                <line key={i} x1={a[0]} y1={a[1]} x2={b[0]} y2={b[1]} stroke="white" strokeOpacity={0.4} strokeWidth={1}
                  vectorEffect="non-scaling-stroke" />
              ))}
              {lines.limit && (
                <line x1={lines.limit[0][0]} y1={lines.limit[0][1]} x2={lines.limit[1][0]} y2={lines.limit[1][1]}
                  stroke="var(--high)" strokeWidth={2.5} strokeDasharray="8 5" vectorEffect="non-scaling-stroke" />
              )}
            </g>
            <polygon points={quad} fill="var(--brand-to)" fillOpacity={0.22} stroke="var(--brand-to)" strokeWidth={2}
              vectorEffect="non-scaling-stroke" strokeLinejoin="round" />
          </svg>
        )}
      </div>
      {image && lines.limit && (() => {
        const [a, b] = lines.limit;
        const y = Math.max(0.04, Math.min(0.96, (a[1] + b[1]) / 2));
        return (
          <span className="pointer-events-none absolute right-2 z-10 -translate-y-1/2 rounded-md bg-high/90 px-1.5 py-0.5 text-[10.5px] font-medium text-white"
            style={{ top: `${y * 100}%` }}>{calib.max_distance_m} m limit</span>
        );
      })()}
      {image && pts.map((p, i) => (
        <motion.button key={i} type="button" initial={{ scale: 0 }} animate={{ scale: drag === i ? 1.25 : 1 }}
          transition={{ type: "spring", stiffness: 500, damping: 28 }}
          onPointerDown={start(i)} title={`${i + 1}: ${CORNERS[i]} corner of the rectangle`}
          aria-label={`Calibration point ${i + 1} (${CORNERS[i].toLowerCase()})`}
          className="group absolute z-20 grid size-6 -translate-x-1/2 -translate-y-1/2 cursor-grab place-items-center rounded-full border-2 border-white bg-brand-to text-[10px] font-bold text-black shadow-[0_2px_10px_rgb(0_0_0/0.5)] active:cursor-grabbing"
          style={{ left: `${p[0] * 100}%`, top: `${p[1] * 100}%` }}>
          {i + 1}
          <span className={cn("pointer-events-none absolute left-1/2 top-full mt-1.5 -translate-x-1/2 whitespace-nowrap rounded-md bg-black/80 px-2 py-0.5 text-[10.5px] font-medium text-white",
            drag === i ? "opacity-100" : "opacity-0 group-hover:opacity-100")}>{CORNERS[i]}</span>
        </motion.button>
      ))}
    </div>
  );
}

/**
 * The road area seen from above: every output pixel is a road position in
 * metres, mapped back into the frame. Near is on the left, far on the right,
 * to the same scale both ways. Straight, parallel lane lines here mean the
 * calibration is right.
 */
export function TopDownView({ image, roi, calib, geometry }: {
  image: string | null; roi: P2[]; calib: Calibration; geometry: RoadGeometry | null;
}) {
  const wrap = useRef<HTMLDivElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const [width, setWidth] = useState(600);
  const [pixels, setPixels] = useState<ImageData | null>(null);

  useEffect(() => {
    const el = wrap.current;
    if (!el) return;
    const ro = new ResizeObserver(() => setWidth(el.clientWidth));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  useEffect(() => {
    setPixels(null);
    if (!image) return;
    const im = new Image();
    im.onload = () => {
      const c = document.createElement("canvas");
      c.width = im.naturalWidth; c.height = im.naturalHeight;
      const ctx = c.getContext("2d", { willReadFrequently: true });
      if (!ctx) return;
      ctx.drawImage(im, 0, 0);
      setPixels(ctx.getImageData(0, 0, c.width, c.height));
    };
    im.src = image;
  }, [image]);

  const g = geometry;
  const uPad = g ? Math.max(1, 0.08 * (g.uMax - g.uMin)) : 0;
  const uLo = g ? g.uMin - uPad : 0, uHi = g ? g.uMax + uPad : 1;
  const vLen = g ? Math.max(1, g.vMax - g.vMin) : 1;
  const scale = width / vLen;                                 // CSS px per metre
  const height = Math.max(48, Math.min(320, Math.round((uHi - uLo) * scale)));

  useEffect(() => {
    const cv = canvas.current;
    if (!cv || !g || !pixels) return;
    const id = requestAnimationFrame(() => {
      const dpr = Math.min(2, window.devicePixelRatio || 1);
      const W = Math.round(width * dpr), Hh = Math.round(height * dpr);
      cv.width = W; cv.height = Hh;
      const ctx = cv.getContext("2d");
      if (!ctx) return;
      const out = ctx.createImageData(W, Hh);
      const s = scale * dpr;                                  // device px per metre
      const uMid = (uLo + uHi) / 2;
      const { width: iw, height: ih, data } = pixels;
      for (let oy = 0; oy < Hh; oy++) {
        const u = uMid + (oy + 0.5 - Hh / 2) / s;
        for (let ox = 0; ox < W; ox++) {
          const v = g.vMin + (ox + 0.5) / s;
          const p = apply(g.Hinv, [u, v]);
          const k = (oy * W + ox) * 4;
          if (!(p[0] >= 0 && p[0] < 1 && p[1] >= 0 && p[1] < 1)) { out.data[k + 3] = 0; continue; }
          const sx = Math.min(iw - 1, Math.floor(p[0] * iw)), sy = Math.min(ih - 1, Math.floor(p[1] * ih));
          const j = (sy * iw + sx) * 4;
          const dim = pointInPolygon(p, roi) ? 1 : 0.3;
          out.data[k] = data[j] * dim; out.data[k + 1] = data[j + 1] * dim; out.data[k + 2] = data[j + 2] * dim;
          out.data[k + 3] = 255;
        }
      }
      ctx.putImageData(out, 0, 0);
      // the calibration rectangle, which must look like a true rectangle here
      ctx.strokeStyle = getComputedStyle(cv).getPropertyValue("--brand-to") || "#38bdf8";
      ctx.lineWidth = 2 * dpr;
      ctx.strokeRect((0 - g.vMin) * s, Hh / 2 + (0 - uMid) * s, calib.length_m * s, calib.width_m * s);
    });
    return () => cancelAnimationFrame(id);
  }, [g, pixels, width, height, scale, uLo, uHi, roi, calib.length_m, calib.width_m]);

  if (!g) return null;
  const step = tickStep(vLen);
  const ticks: number[] = [];
  for (let t = 0; t <= vLen + 1e-9; t += step) ticks.push(t);
  return (
    <div ref={wrap} className="space-y-1">
      <canvas ref={canvas} className="block w-full rounded-lg bg-black/80" style={{ height }} />
      <div className="relative h-4 text-[10.5px] tabular text-muted-foreground">
        {ticks.map((t) => (
          <span key={t} className="absolute -translate-x-1/2" style={{ left: `${Math.min(97, Math.max(2, (t / vLen) * 100))}%` }}>{t} m</span>
        ))}
      </div>
    </div>
  );
}
