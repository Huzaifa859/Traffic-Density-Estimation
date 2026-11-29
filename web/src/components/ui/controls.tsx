import { useEffect, useRef, type ReactNode } from "react";
import { animate, motion, useMotionValue, useTransform } from "motion/react";
import { Accordion as A, Select as S, Slider as Sl, Switch as Sw, Tabs as Tb } from "radix-ui";
import { Check, ChevronDown } from "lucide-react";
import { cn } from "@/lib/utils";

/* -------------------------------------------------------------- switch */
export function Switch({ checked, onChange, disabled, id }: { checked: boolean; onChange: (v: boolean) => void; disabled?: boolean; id?: string }) {
  return (
    <Sw.Root
      id={id}
      checked={checked}
      onCheckedChange={onChange}
      disabled={disabled}
      className="relative h-5 w-9 shrink-0 rounded-full border border-border-strong bg-surface-2 transition-colors
                 data-[state=checked]:border-transparent data-[state=checked]:bg-primary disabled:opacity-50"
    >
      <Sw.Thumb className="block size-4 translate-x-0.5 rounded-full bg-white shadow-sm transition-transform duration-200 data-[state=checked]:translate-x-[17px]" />
    </Sw.Root>
  );
}

/* -------------------------------------------------------------- slider */
export function Slider({ value, min, max, step, onChange, onCommit, disabled, className }: {
  value: number; min: number; max: number; step: number;
  onChange?: (v: number) => void; onCommit?: (v: number) => void; disabled?: boolean; className?: string;
}) {
  return (
    <Sl.Root
      value={[value]}
      min={min}
      max={max}
      step={step}
      disabled={disabled}
      onValueChange={(v) => onChange?.(v[0])}
      onValueCommit={(v) => onCommit?.(v[0])}
      className={cn("relative flex h-5 w-full touch-none select-none items-center", className)}
    >
      <Sl.Track className="relative h-1.5 grow overflow-hidden rounded-full bg-surface-2">
        <Sl.Range className="absolute h-full rounded-full bg-gradient-to-r from-brand-from to-brand-to" />
      </Sl.Track>
      <Sl.Thumb
        className="block size-4 rounded-full border-2 border-primary bg-white shadow-[0_2px_8px_-2px_var(--primary)]
                   transition-transform hover:scale-110 focus-visible:scale-110 focus-visible:outline-none"
        aria-label="Value"
      />
    </Sl.Root>
  );
}

/* -------------------------------------------------------------- select */
export interface Option { value: string; label: ReactNode; description?: ReactNode }

export function Select({ value, onChange, options, placeholder, disabled, className }: {
  value: string | undefined; onChange: (v: string) => void; options: Option[]; placeholder?: string; disabled?: boolean; className?: string;
}) {
  return (
    <S.Root value={value} onValueChange={onChange} disabled={disabled}>
      <S.Trigger
        className={cn(
          "inline-flex h-9 w-full items-center justify-between gap-2 rounded-lg border bg-surface px-3 text-left text-sm",
          "outline-none transition-colors hover:border-border-strong focus:border-ring disabled:opacity-50 data-[placeholder]:text-muted-foreground",
          className,
        )}
      >
        <span className="min-w-0 truncate"><S.Value placeholder={placeholder} /></span>
        <S.Icon><ChevronDown className="size-4 text-muted-foreground" /></S.Icon>
      </S.Trigger>
      <S.Portal>
        <S.Content position="popper" sideOffset={6}
          className="z-50 max-h-80 min-w-[var(--radix-select-trigger-width)] overflow-hidden rounded-xl border border-border-strong bg-card p-1 shadow-2xl">
          <S.Viewport className="scrollbar-thin">
            {options.map((o) => (
              <S.Item key={o.value} value={o.value}
                className="relative flex cursor-pointer select-none items-start gap-2 rounded-lg py-2 pl-8 pr-3 text-sm outline-none
                           data-[highlighted]:bg-surface-2 data-[state=checked]:text-foreground">
                <S.ItemIndicator className="absolute left-2.5 top-2.5"><Check className="size-3.5 text-primary" /></S.ItemIndicator>
                <div className="min-w-0">
                  <S.ItemText>{o.label}</S.ItemText>
                  {o.description && <div className="mt-0.5 text-xs text-muted-foreground">{o.description}</div>}
                </div>
              </S.Item>
            ))}
          </S.Viewport>
        </S.Content>
      </S.Portal>
    </S.Root>
  );
}

/* ------------------------------------------------------ segmented control */
export function Segmented<T extends string>({ value, onChange, options, layoutId }: {
  value: T; onChange: (v: T) => void; options: { value: T; label: ReactNode }[]; layoutId: string;
}) {
  return (
    <div className="inline-flex rounded-lg border bg-surface p-0.5">
      {options.map((o) => (
        <button key={o.value} type="button" onClick={() => onChange(o.value)}
          className={cn("relative rounded-md px-3 py-1.5 text-[13px] font-medium transition-colors",
            value === o.value ? "text-foreground" : "text-muted-foreground hover:text-foreground")}>
          {value === o.value && (
            <motion.span layoutId={layoutId} className="absolute inset-0 rounded-md border border-border-strong bg-card shadow-sm"
              transition={{ type: "spring", bounce: 0.18, duration: 0.45 }} />
          )}
          <span className="relative">{o.label}</span>
        </button>
      ))}
    </div>
  );
}

/* ---------------------------------------------------------------- tabs */
export function Tabs({ value, onChange, tabs, children }: {
  value: string; onChange: (v: string) => void; tabs: { value: string; label: ReactNode }[]; children: ReactNode;
}) {
  return (
    <Tb.Root value={value} onValueChange={onChange}>
      <Tb.List className="relative flex gap-1 border-b">
        {tabs.map((t) => (
          <Tb.Trigger key={t.value} value={t.value}
            className="relative px-3 pb-3 pt-1 text-sm font-medium text-muted-foreground transition-colors hover:text-foreground data-[state=active]:text-foreground">
            {t.label}
            {value === t.value && (
              <motion.span layoutId="tab-underline" className="absolute inset-x-1 -bottom-px h-0.5 rounded-full bg-gradient-to-r from-brand-from to-brand-to"
                transition={{ type: "spring", bounce: 0.15, duration: 0.45 }} />
            )}
          </Tb.Trigger>
        ))}
      </Tb.List>
      {children}
    </Tb.Root>
  );
}
export const TabPanel = Tb.Content;

/* ----------------------------------------------------------- accordion */
export function Accordion({ children, defaultValue }: { children: ReactNode; defaultValue?: string[] }) {
  return <A.Root type="multiple" defaultValue={defaultValue} className="divide-y divide-border">{children}</A.Root>;
}

export function AccordionItem({ value, title, meta, children }: { value: string; title: ReactNode; meta?: ReactNode; children: ReactNode }) {
  return (
    <A.Item value={value} className="group">
      <A.Header>
        <A.Trigger className="flex w-full items-center justify-between gap-3 px-5 py-4 text-left transition-colors hover:bg-surface/60">
          <span className="text-sm font-medium">{title}</span>
          <span className="flex items-center gap-3">
            {meta}
            <ChevronDown className="size-4 text-muted-foreground transition-transform duration-300 group-data-[state=open]:rotate-180" />
          </span>
        </A.Trigger>
      </A.Header>
      <A.Content className="overflow-hidden data-[state=closed]:animate-[collapse_0.25s_ease] data-[state=open]:animate-[expand_0.3s_ease]">
        <div className="px-5 pb-5 pt-1">{children}</div>
      </A.Content>
    </A.Item>
  );
}

/* ------------------------------------------------------------ progress */
export function Progress({ value, className, indeterminate }: { value?: number; className?: string; indeterminate?: boolean }) {
  return (
    <div className={cn("relative h-1.5 w-full overflow-hidden rounded-full bg-surface-2", className)}>
      {indeterminate ? (
        <motion.div className="absolute inset-y-0 w-1/3 rounded-full bg-gradient-to-r from-brand-from to-brand-to"
          animate={{ x: ["-100%", "300%"] }} transition={{ repeat: Infinity, duration: 1.4, ease: "easeInOut" }} />
      ) : (
        <motion.div className="h-full rounded-full bg-gradient-to-r from-brand-from to-brand-to"
          initial={false} animate={{ width: `${Math.max(0, Math.min(1, value ?? 0)) * 100}%` }}
          transition={{ type: "spring", stiffness: 120, damping: 24 }} />
      )}
    </div>
  );
}

/* ------------------------------------------------------ animated number */
export function AnimatedNumber({ value, digits = 1, suffix = "", className }: { value: number | null | undefined; digits?: number; suffix?: string; className?: string }) {
  const mv = useMotionValue(value ?? 0);
  const text = useTransform(mv, (v) => `${v.toFixed(digits)}${suffix}`);
  const first = useRef(true);
  useEffect(() => {
    if (value == null) return;
    if (first.current) { mv.set(value); first.current = false; return; }
    const c = animate(mv, value, { duration: 0.6, ease: [0.22, 1, 0.36, 1] });
    return () => c.stop();
  }, [value, mv]);
  if (value == null) return <span className={className}>-</span>;
  return <motion.span className={cn("tabular", className)}>{text}</motion.span>;
}
