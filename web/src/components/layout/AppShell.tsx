import { useState, type ReactNode } from "react";
import { NavLink, useLocation, useOutlet } from "react-router";
import { AnimatePresence, motion } from "motion/react";
import { Activity, ChartSpline, FlaskConical, Moon, Tags, PanelLeftClose, PanelLeftOpen, SlidersHorizontal, Sun, Wifi, WifiOff } from "lucide-react";
import { toast } from "sonner";
import { cn } from "@/lib/utils";
import { useLive, phaseOf } from "@/lib/live";
import { useTheme } from "@/lib/theme";
import { api } from "@/lib/api";
import { fileName } from "@/lib/format";
import { Button } from "@/components/ui/button";
import { Banner, PhasePill } from "@/components/ui/status";
import { Tooltip } from "@/components/ui/primitives";

export const NAV = [
  { to: "/", label: "Live Monitor", icon: Activity, description: "Watch the road and the density estimate in real time" },
  { to: "/setup", label: "Setup", icon: SlidersHorizontal, description: "Source, road area and detection settings" },
  { to: "/analysis", label: "Analysis", icon: ChartSpline, description: "Look back at finished runs" },
  { to: "/evaluation", label: "Evaluation", icon: FlaskConical, description: "Accuracy against labelled windows, threshold sweep and ablation" },
  { to: "/labels", label: "Labels", icon: Tags, description: "Label 5-second windows of a clip as LOW, MEDIUM or HIGH" },
];

export function Logo({ compact }: { compact?: boolean }) {
  return (
    <div className="flex items-center gap-2.5">
      <div className="relative grid size-8 shrink-0 place-items-center rounded-[10px] border border-border-strong bg-card shadow-sm">
        <svg viewBox="0 0 32 32" className="size-5">
          <defs>
            <linearGradient id="lg-brand" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0" stopColor="var(--brand-from)" />
              <stop offset="1" stopColor="var(--brand-to)" />
            </linearGradient>
          </defs>
          <path d="M8 27 L14 5 M24 27 L18 5" stroke="url(#lg-brand)" strokeWidth="3" strokeLinecap="round" fill="none" />
          <path d="M16 27 L16 23 M16 18 L16 15 M16 11 L16 9" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" />
        </svg>
      </div>
      {!compact && (
        <div className="leading-tight">
          <div className="text-[14px] font-semibold tracking-tight">Traffic Density</div>
          <div className="text-[11px] text-muted-foreground">Estimation console</div>
        </div>
      )}
    </div>
  );
}

function Sidebar({ collapsed, onToggle }: { collapsed: boolean; onToggle: () => void }) {
  const { live } = useLive();
  const { theme, toggle } = useTheme();
  const phase = phaseOf(live);
  return (
    <motion.aside
      animate={{ width: collapsed ? 72 : 248 }}
      transition={{ type: "spring", stiffness: 260, damping: 30 }}
      className="sticky top-0 z-30 flex h-screen shrink-0 flex-col border-r bg-card/40 backdrop-blur-xl"
    >
      <div className={cn("flex h-16 items-center px-4", collapsed && "justify-center px-0")}>
        <Logo compact={collapsed} />
      </div>
      <nav className="mt-2 flex flex-col gap-1 px-3">
        {!collapsed && <div className="px-2 pb-1 pt-2 text-[11px] font-medium uppercase tracking-[0.12em] text-muted-foreground/70">Workspace</div>}
        {NAV.map(({ to, label, icon: Icon }) => (
          <NavLink key={to} to={to} end={to === "/"}>
            {({ isActive }) => (
              <Tooltip content={collapsed ? label : null} side="right">
                <div className={cn("relative flex h-9 items-center gap-3 rounded-lg px-2.5 text-[13.5px] font-medium transition-colors",
                  collapsed && "justify-center px-0",
                  isActive ? "text-foreground" : "text-muted-foreground hover:bg-surface/70 hover:text-foreground")}>
                  {isActive && (
                    <motion.span layoutId="nav-active" className="absolute inset-0 rounded-lg border border-border-strong bg-surface shadow-sm"
                      transition={{ type: "spring", bounce: 0.15, duration: 0.5 }} />
                  )}
                  {isActive && <motion.span layoutId="nav-bar" className="absolute -left-3 h-5 w-[3px] rounded-r-full bg-gradient-to-b from-brand-from to-brand-to" />}
                  <Icon className="relative size-[18px] shrink-0" strokeWidth={1.8} />
                  {!collapsed && <span className="relative">{label}</span>}
                </div>
              </Tooltip>
            )}
          </NavLink>
        ))}
      </nav>

      <div className="mt-auto space-y-2 p-3">
        {!collapsed && (
          <div className="rounded-xl border bg-surface/60 p-3">
            <div className="flex items-center justify-between">
              <span className="text-[11px] font-medium uppercase tracking-[0.12em] text-muted-foreground/80">Backend</span>
              <PhasePill phase={phase} className="px-2 py-0.5 text-[11px]" />
            </div>
            <div className="mt-2 truncate text-[12.5px] text-muted-foreground" title={live?.config?.path}>
              {live?.config ? (live.config.mode === "live" ? "Live source" : fileName(live.config.path)) : "No source configured"}
            </div>
          </div>
        )}
        <div className={cn("flex gap-1", collapsed ? "flex-col items-center" : "justify-between")}>
          <Tooltip content={theme === "dark" ? "Light theme" : "Dark theme"} side="right">
            <Button variant="ghost" size="icon-sm" onClick={toggle} aria-label="Toggle theme">
              <AnimatePresence mode="wait" initial={false}>
                <motion.span key={theme} initial={{ rotate: -90, opacity: 0 }} animate={{ rotate: 0, opacity: 1 }} exit={{ rotate: 90, opacity: 0 }} transition={{ duration: 0.2 }}>
                  {theme === "dark" ? <Sun /> : <Moon />}
                </motion.span>
              </AnimatePresence>
            </Button>
          </Tooltip>
          <Tooltip content={collapsed ? "Expand sidebar" : "Collapse sidebar"} side="right">
            <Button variant="ghost" size="icon-sm" onClick={onToggle} aria-label="Toggle sidebar">
              {collapsed ? <PanelLeftOpen /> : <PanelLeftClose />}
            </Button>
          </Tooltip>
        </div>
      </div>
    </motion.aside>
  );
}

function Topbar() {
  const { pathname } = useLocation();
  const { live, connected } = useLive();
  const page = NAV.find((n) => (n.to === "/" ? pathname === "/" : pathname.startsWith(n.to))) ?? NAV[0];
  return (
    <header className="glass sticky top-0 z-20 flex h-16 items-center justify-between gap-4 border-b px-6">
      <div className="min-w-0">
        <AnimatePresence mode="wait" initial={false}>
          <motion.div key={page.to} initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }} transition={{ duration: 0.2 }}>
            <h1 className="truncate text-[17px] font-semibold tracking-tight">{page.label}</h1>
            <p className="truncate text-[12.5px] text-muted-foreground">{page.description}</p>
          </motion.div>
        </AnimatePresence>
      </div>
      <div className="flex items-center gap-2">
        <Tooltip content={connected ? "Receiving live updates from the server" : "Connection to the server lost; retrying"}>
          <span className={cn("inline-flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-xs font-medium",
            connected ? "text-muted-foreground" : "border-high/30 bg-high/10 text-high")}>
            {connected ? <Wifi className="size-3.5" /> : <WifiOff className="size-3.5" />}
            {connected ? "Connected" : "Reconnecting"}
          </span>
        </Tooltip>
        <PhasePill phase={phaseOf(live)} />
      </div>
    </header>
  );
}

function LeftoverBanner() {
  const { live } = useLive();
  const [busy, setBusy] = useState(false);
  if (!live?.leftovers?.length) return null;
  const act = async (action: "keep" | "stop") => {
    setBusy(true);
    try {
      await api.post(`/api/leftovers/${action}`);
      toast.success(action === "keep" ? "Now watching the earlier processes." : "Earlier processes stopped.");
    } catch (e) { toast.error((e as Error).message); } finally { setBusy(false); }
  };
  return (
    <div className="px-6 pt-5">
      <Banner tone="warning" title="Processes from an earlier session are still running"
        action={<div className="flex gap-2">
          <Button size="sm" variant="primary" onClick={() => act("keep")} loading={busy}>Keep watching</Button>
          <Button size="sm" onClick={() => act("stop")} disabled={busy}>Stop them</Button>
        </div>}>
        {live.leftovers.join("; ")}.
      </Banner>
    </div>
  );
}

export function AppShell() {
  const location = useLocation();
  const outlet = useOutlet();
  const [collapsed, setCollapsed] = useState(() => localStorage.getItem("sidebar") === "collapsed");
  const toggle = () => setCollapsed((c) => { localStorage.setItem("sidebar", c ? "open" : "collapsed"); return !c; });
  return (
    <div className="relative flex min-h-screen">
      <div className="pointer-events-none fixed inset-0 app-backdrop" />
      <div className="pointer-events-none fixed inset-0 dot-grid" />
      <Sidebar collapsed={collapsed} onToggle={toggle} />
      <div className="relative flex min-w-0 flex-1 flex-col">
        <Topbar />
        <LeftoverBanner />
        <main className="mx-auto w-full max-w-[1480px] flex-1 px-6 pb-16 pt-6">
          <AnimatePresence mode="wait">
            <motion.div key={location.pathname}
              initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }}
              transition={{ duration: 0.28, ease: [0.22, 1, 0.36, 1] }}>
              {outlet}
            </motion.div>
          </AnimatePresence>
        </main>
      </div>
    </div>
  );
}

export function PageSection({ children, className }: { children: ReactNode; className?: string }) {
  return <section className={cn("space-y-5", className)}>{children}</section>;
}
