import type { ReactNode } from "react";
import { AnimatePresence, motion } from "motion/react";
import { AlertTriangle, CheckCircle2, Info, XCircle } from "lucide-react";
import { cn } from "@/lib/utils";
import type { Phase } from "@/lib/live";

/* ------------------------------------------------------ traffic label */
const LABEL_STYLE: Record<string, { text: string; ring: string; bg: string; caption: string }> = {
  LOW: { text: "text-low", ring: "ring-low/30", bg: "from-low/22 to-low/5", caption: "Free-flowing traffic" },
  MEDIUM: { text: "text-medium", ring: "ring-medium/30", bg: "from-medium/22 to-medium/5", caption: "Moderate traffic" },
  HIGH: { text: "text-high", ring: "ring-high/30", bg: "from-high/22 to-high/5", caption: "Heavy traffic" },
};

export function DensityLabel({ label, size = "lg" }: { label: string | null | undefined; size?: "lg" | "sm" }) {
  const style = label ? LABEL_STYLE[label] : undefined;
  return (
    <div className={cn("relative overflow-hidden rounded-2xl border ring-1 ring-inset transition-colors duration-500",
      style ? style.ring : "ring-transparent", size === "lg" ? "p-5" : "p-3")}>
      <div className={cn("absolute inset-0 bg-gradient-to-br transition-opacity duration-500", style ? style.bg : "from-surface to-transparent")} />
      <div className="relative">
        <div className="text-[11px] font-medium uppercase tracking-[0.14em] text-muted-foreground">Traffic density</div>
        <div className={cn("relative mt-1", size === "lg" ? "h-12" : "h-8")}>
          <AnimatePresence mode="popLayout" initial={false}>
            <motion.div key={label || "none"}
              initial={{ y: 18, opacity: 0, filter: "blur(6px)" }}
              animate={{ y: 0, opacity: 1, filter: "blur(0px)" }}
              exit={{ y: -18, opacity: 0, filter: "blur(6px)" }}
              transition={{ duration: 0.4, ease: [0.22, 1, 0.36, 1] }}
              className={cn("font-semibold tracking-tight", size === "lg" ? "text-[40px] leading-[48px]" : "text-2xl",
                style ? style.text : "text-muted-foreground")}>
              {label || "-"}
            </motion.div>
          </AnimatePresence>
        </div>
        {size === "lg" && <div className="mt-1 text-[13px] text-muted-foreground">{style ? style.caption : "Waiting for the first frame"}</div>}
      </div>
    </div>
  );
}

/* --------------------------------------------------------- run status */
const PHASE: Record<Phase, { label: string; color: string; pulse: boolean }> = {
  idle: { label: "Idle", color: "bg-muted-foreground/50", pulse: false },
  starting: { label: "Starting", color: "bg-medium", pulse: true },
  bootstrapping: { label: "Learning background", color: "bg-medium", pulse: true },
  running: { label: "Live", color: "bg-low", pulse: true },
  paused: { label: "Paused", color: "bg-primary", pulse: false },
  ended: { label: "Ended", color: "bg-muted-foreground/60", pulse: false },
  stopped: { label: "Stopped", color: "bg-muted-foreground/60", pulse: false },
  error: { label: "Error", color: "bg-high", pulse: false },
  died: { label: "Backend exited", color: "bg-high", pulse: false },
};

export function Dot({ color, pulse }: { color: string; pulse?: boolean }) {
  return (
    <span className="relative inline-flex size-2">
      {pulse && <span className={cn("absolute inset-0 rounded-full animate-ping-slow", color)} />}
      <span className={cn("relative inline-flex size-2 rounded-full", color)} />
    </span>
  );
}

export function PhasePill({ phase, className }: { phase: Phase; className?: string }) {
  const p = PHASE[phase];
  return (
    <motion.span layout className={cn("inline-flex items-center gap-2 rounded-full border bg-surface px-2.5 py-1 text-xs font-medium", className)}>
      <Dot color={p.color} pulse={p.pulse} />
      <AnimatePresence mode="wait" initial={false}>
        <motion.span key={p.label} initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -4 }} transition={{ duration: 0.18 }}>
          {p.label}
        </motion.span>
      </AnimatePresence>
    </motion.span>
  );
}

/* ----------------------------------------------------------- stat tile */
export function Stat({ label, value, hint, icon, className, accent }: {
  label: string; value: ReactNode; hint?: ReactNode; icon?: ReactNode; className?: string; accent?: string;
}) {
  return (
    <div className={cn("group relative overflow-hidden rounded-xl border bg-surface/50 p-4 transition-colors hover:border-border-strong", className)}>
      <div className="flex items-center justify-between text-[12px] font-medium text-muted-foreground">
        <span>{label}</span>
        {icon && <span className="opacity-70 [&_svg]:size-3.5">{icon}</span>}
      </div>
      <div className={cn("mt-2 text-2xl font-semibold tracking-tight tabular", accent)}>{value}</div>
      {hint && <div className="mt-1 text-[12px] text-muted-foreground">{hint}</div>}
    </div>
  );
}

/* --------------------------------------------------------------- banner */
const BANNER = {
  info: { icon: Info, cls: "border-primary/25 bg-primary/8 text-foreground [&_.ic]:text-primary" },
  success: { icon: CheckCircle2, cls: "border-low/25 bg-low/8 text-foreground [&_.ic]:text-low" },
  warning: { icon: AlertTriangle, cls: "border-medium/30 bg-medium/8 text-foreground [&_.ic]:text-medium" },
  error: { icon: XCircle, cls: "border-high/30 bg-high/8 text-foreground [&_.ic]:text-high" },
};

export function Banner({ tone = "info", title, children, action, className }: {
  tone?: keyof typeof BANNER; title?: ReactNode; children?: ReactNode; action?: ReactNode; className?: string;
}) {
  const B = BANNER[tone];
  return (
    <motion.div layout initial={{ opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }}
      className={cn("flex items-start gap-3 rounded-xl border px-4 py-3 text-[13.5px]", B.cls, className)}>
      <B.icon className="ic mt-0.5 size-4 shrink-0" />
      <div className="min-w-0 flex-1">
        {title && <div className="font-medium">{title}</div>}
        {children && <div className={cn("text-muted-foreground", title && "mt-0.5")}>{children}</div>}
      </div>
      {action && <div className="shrink-0">{action}</div>}
    </motion.div>
  );
}

/* ---------------------------------------------------------- empty state */
export function EmptyState({ icon, title, children, action, className }: {
  icon: ReactNode; title: ReactNode; children?: ReactNode; action?: ReactNode; className?: string;
}) {
  return (
    <div className={cn("flex flex-col items-center justify-center px-6 py-14 text-center", className)}>
      <div className="relative mb-4">
        <div className="absolute inset-0 -z-10 rounded-2xl bg-gradient-to-br from-brand-from/30 to-brand-to/20 blur-xl" />
        <div className="grid size-12 place-items-center rounded-2xl border bg-card text-muted-foreground [&_svg]:size-5">{icon}</div>
      </div>
      <div className="text-[15px] font-semibold tracking-tight">{title}</div>
      {children && <div className="mt-1.5 max-w-md text-[13.5px] leading-relaxed text-muted-foreground">{children}</div>}
      {action && <div className="mt-5">{action}</div>}
    </div>
  );
}
