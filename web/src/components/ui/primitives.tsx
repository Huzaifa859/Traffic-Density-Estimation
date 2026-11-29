import { forwardRef, type HTMLAttributes, type InputHTMLAttributes, type ReactNode } from "react";
import { motion } from "motion/react";
import { Tooltip as T } from "radix-ui";
import { cn } from "@/lib/utils";

/* ------------------------------------------------------------------ card */
export function Card({ className, ...props }: HTMLAttributes<HTMLDivElement>) {
  return <div className={cn("card-surface rounded-2xl", className)} {...props} />;
}

export function CardHeader({ title, description, action, icon, className }: {
  title: ReactNode; description?: ReactNode; action?: ReactNode; icon?: ReactNode; className?: string;
}) {
  return (
    <div className={cn("flex items-start justify-between gap-4 px-5 pt-5", className)}>
      <div className="flex min-w-0 items-start gap-3">
        {icon && (
          <div className="mt-0.5 grid size-8 shrink-0 place-items-center rounded-lg border bg-surface text-muted-foreground [&_svg]:size-4">
            {icon}
          </div>
        )}
        <div className="min-w-0">
          <h3 className="text-[15px] font-semibold tracking-tight">{title}</h3>
          {description && <p className="mt-0.5 text-[13px] leading-relaxed text-muted-foreground">{description}</p>}
        </div>
      </div>
      {action && <div className="shrink-0">{action}</div>}
    </div>
  );
}

export function CardBody({ className, ...props }: HTMLAttributes<HTMLDivElement>) {
  return <div className={cn("p-5", className)} {...props} />;
}

/* ------------------------------------------------------------- reveal-in */
export function Reveal({ children, delay = 0, className }: { children: ReactNode; delay?: number; className?: string }) {
  return (
    <motion.div
      className={className}
      initial={{ opacity: 0, y: 10, filter: "blur(4px)" }}
      animate={{ opacity: 1, y: 0, filter: "blur(0px)" }}
      transition={{ duration: 0.45, delay, ease: [0.22, 1, 0.36, 1] }}
    >
      {children}
    </motion.div>
  );
}

/* --------------------------------------------------------------- badge */
const BADGE_TONES = {
  neutral: "bg-surface text-muted-foreground border-border",
  brand: "bg-primary/12 text-primary border-primary/25",
  low: "bg-low/12 text-low border-low/25",
  medium: "bg-medium/12 text-medium border-medium/25",
  high: "bg-high/12 text-high border-high/25",
} as const;

export function Badge({ tone = "neutral", className, children }: {
  tone?: keyof typeof BADGE_TONES; className?: string; children: ReactNode;
}) {
  return (
    <span className={cn("inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-[11.5px] font-medium", BADGE_TONES[tone], className)}>
      {children}
    </span>
  );
}

/* ------------------------------------------------------------ skeleton */
export function Skeleton({ className }: { className?: string }) {
  return <div className={cn("skeleton rounded-lg", className)} />;
}

/* -------------------------------------------------------- label, input */
export function FieldLabel({ children, hint, htmlFor, className }: {
  children: ReactNode; hint?: string; htmlFor?: string; className?: string;
}) {
  return (
    <label htmlFor={htmlFor} className={cn("flex items-center gap-1.5 text-[13px] font-medium text-foreground/90", className)}>
      {children}
      {hint && <InfoTip text={hint} />}
    </label>
  );
}

export const Input = forwardRef<HTMLInputElement, InputHTMLAttributes<HTMLInputElement>>(({ className, ...props }, ref) => (
  <input
    ref={ref}
    className={cn(
      "h-9 w-full rounded-lg border bg-surface px-3 text-sm text-foreground placeholder:text-muted-foreground/60",
      "outline-none transition-[border-color,box-shadow] focus:border-ring focus:shadow-[0_0_0_3px_color-mix(in_oklch,var(--ring)_22%,transparent)]",
      className,
    )}
    {...props}
  />
));
Input.displayName = "Input";

/* -------------------------------------------------------------- tooltip */
export function Tooltip({ content, children, side = "top" }: { content: ReactNode; children: ReactNode; side?: "top" | "bottom" | "left" | "right" }) {
  if (!content) return <>{children}</>;
  return (
    <T.Root delayDuration={250}>
      <T.Trigger asChild>{children}</T.Trigger>
      <T.Portal>
        <T.Content
          side={side}
          sideOffset={6}
          className="z-50 max-w-72 rounded-lg border border-border-strong bg-card px-3 py-2 text-[12.5px] leading-relaxed text-foreground shadow-xl
                     data-[state=delayed-open]:animate-in data-[state=closed]:animate-out"
        >
          {content}
          <T.Arrow className="fill-card" />
        </T.Content>
      </T.Portal>
    </T.Root>
  );
}

export function InfoTip({ text }: { text: string }) {
  return (
    <Tooltip content={text}>
      <span tabIndex={0} className="inline-grid size-4 cursor-help place-items-center rounded-full border border-border-strong text-[10px] font-semibold leading-none text-muted-foreground hover:text-foreground">
        i
      </span>
    </Tooltip>
  );
}

/* ------------------------------------------------------------- divider */
export function Divider({ className }: { className?: string }) {
  return <div className={cn("h-px w-full bg-border", className)} />;
}

export function Kbd({ children }: { children: ReactNode }) {
  return <kbd className="rounded border border-border-strong bg-surface px-1.5 py-0.5 font-mono text-[11px] text-muted-foreground">{children}</kbd>;
}
