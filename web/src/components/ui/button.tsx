import { forwardRef, type ButtonHTMLAttributes } from "react";
import { cva, type VariantProps } from "class-variance-authority";
import { Loader2 } from "lucide-react";
import { cn } from "@/lib/utils";

const buttonVariants = cva(
  "relative inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-lg text-sm font-medium " +
    "transition-[background-color,border-color,color,box-shadow,transform,opacity] duration-150 " +
    "active:scale-[0.98] disabled:opacity-45 disabled:active:scale-100 select-none " +
    "[&_svg]:size-4 [&_svg]:shrink-0",
  {
    variants: {
      variant: {
        primary:
          "text-primary-foreground bg-primary shadow-[0_1px_0_0_rgb(255_255_255/0.2)_inset,0_6px_16px_-6px_var(--primary)] " +
          "hover:brightness-110 border border-transparent",
        secondary: "bg-surface text-foreground border border-border hover:bg-surface-2 hover:border-border-strong",
        outline: "bg-transparent text-foreground border border-border-strong hover:bg-surface",
        ghost: "bg-transparent text-muted-foreground hover:text-foreground hover:bg-surface border border-transparent",
        danger: "bg-high/12 text-high border border-high/25 hover:bg-high/18",
        glass:
          "text-white bg-white/10 border border-white/15 backdrop-blur-md hover:bg-white/18 shadow-[0_4px_12px_-4px_rgb(0_0_0/0.5)]",
      },
      size: {
        sm: "h-8 px-3 text-[13px]",
        md: "h-9 px-4",
        lg: "h-11 px-5 text-[15px]",
        icon: "size-9 p-0",
        "icon-sm": "size-8 p-0",
      },
    },
    defaultVariants: { variant: "secondary", size: "md" },
  },
);

export interface ButtonProps extends ButtonHTMLAttributes<HTMLButtonElement>, VariantProps<typeof buttonVariants> {
  loading?: boolean;
}

export const Button = forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, loading, children, disabled, ...props }, ref) => (
    <button ref={ref} className={cn(buttonVariants({ variant, size }), className)} disabled={disabled || loading} {...props}>
      {loading && <Loader2 className="animate-spin" />}
      {children}
    </button>
  ),
);
Button.displayName = "Button";
